public import Foundation
import ImageIO
import MemoryCache
import os

/// アバターの画像を読み込み、メモリに保持する。`Image`は描画側の画像の型で、iOSでは`UIImage`にする。
///
/// 絵文字と違って、スクロールし続けるとアカウント数だけ増えるため、上限付きのキャッシュに入れる。
/// 描画のたびにメインスレッドでデコードしないよう、表示サイズまで縮小してデコードしたものを保持する。
@MainActor
public final class AvatarImageStore<Image: AnyObject & Sendable> {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    /// アニメーションするアバターで、展開するフレーム数の上限。これより長いものはアニメーションさせず、先頭のフレームで止める。
    /// 1フレーム120ピクセル四方で60KBほどのため、上限まで展開しても1つ数MBに収まる。
    public nonisolated static var maxFrameCount: Int { 100 }

    private let fetch: Fetch
    private let maker: PlatformImageMaker<Image>
    /// 120ピクセル四方の静止画なら500枚ほど入るサイズ。何をいつ破棄するかはdocs/image-loading.mdの「メモリに持つ画像」に従う。
    private var cache = MemoryCache<AvatarImageKey, Image>(totalCostLimit: 32 * 1_024 * 1_024)
    private var inFlight: [AvatarImageKey: Task<Decoded, any Error>] = [:]
    /// 読み込めなかった画像。プリフェッチと新着挿入前の待ちでは再読み込みせず、読み込めないアバターのために通信を増やしたり挿入を遅らせたりしない。
    /// 行に描画するときは、間隔をおいてから再読み込みする。読み込めたら記録をクリアする。
    private var retry: RetrySchedule
    private var listeners: [Listener] = []
    private let logger = SciaLog.logger(category: "avatar")
    /// 読み込みのタイムアウトを測る時計。テストでは手動で進められる時計に差し替える。
    public let clock: any Clock<Duration>

    public init(
        clock: any Clock<Duration>,
        retryPolicy: @escaping @MainActor () -> RetrySchedule.Policy,
        maker: PlatformImageMaker<Image>,
        fetch: @escaping Fetch
    ) {
        self.clock = clock
        self.fetch = fetch
        self.maker = maker
        retry = RetrySchedule(policy: retryPolicy, clock: clock)
    }

    /// 展開した画像と、それが使うメモリのバイト数。
    private struct Decoded: Sendable {
        let image: Image
        let cost: Int
    }

    private struct Listener {
        weak var owner: AnyObject?
        let onLoad: @MainActor (AvatarImageKey) -> Void
    }

    /// 使用していないアバターをすべて解放する。描画中のアバターは残す。メモリ警告を受けたときに呼ぶ（docs/image-loading.mdの「メモリに持つ画像」）。
    public func releaseUnusedMemory() {
        cache.releaseUnused()
    }

    public func cachedImage(for key: AvatarImageKey) -> Image? {
        cache.value(forKey: key)
    }

    /// 読み込み済みなら画像を返す。まだなら読み込みを開始してnilを返し、完了したら`addListener(owner:onLoad:)`で通知する。
    /// テキスト内に差し込むアバターなど、読み込み完了時に再描画する側が直接画像を受け取れない場合に使う。
    public func requestImage(for key: AvatarImageKey) -> Image? {
        if let image = cachedImage(for: key) {
            return image
        }
        if retry.allowsAutomaticLoad(of: key.url) {
            Task { _ = try? await image(for: key) }
        }
        return nil
    }

    /// 行を表示する前に読み込みを開始する。読み込み済みと、前回読み込めなかった画像は読まない。
    public func prefetch(_ keys: some Sequence<AvatarImageKey>) {
        for key in keys where cachedImage(for: key) == nil && !retry.hasFailed(key.url) {
            Task { _ = try? await image(for: key) }
        }
    }

    /// 画像を読み込み終える（失敗した場合も含む）か、`timeout`が経過するまで待つ。まだ読み込んでいなければ読み込みを開始する。
    /// 前回読み込めなかった画像は、再読み込みせず待たない。`timeout`で戻っても、読み込みは中断せずキャッシュへ入れる。
    public func load(_ keys: Set<AvatarImageKey>, within timeout: Duration) async {
        let missing = keys.filter { cachedImage(for: $0) == nil && !retry.hasFailed($0.url) }
        guard !missing.isEmpty, timeout > .zero else { return }
        let clock = clock
        // 待つ処理が動き出すまでに遅れても、呼ばれた時点から`timeout`で戻るよう、呼ばれた時点から測る。
        let elapsed = stopwatch(on: clock)
        let loads = missing.map { key in Task { _ = try? await image(for: key) } }
        // 読み込みTaskの結果を直接待つ（`value`）と、待機側がキャンセルされても読み込みが終わるまで戻らないため、
        // 先に終わったほうが続きを再開させる。
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumer = Resumer(continuation)
            let timer = Task {
                let remaining = timeout - elapsed()
                if remaining > .zero {
                    try? await clock.sleep(for: remaining)
                }
                resumer.resume()
            }
            Task {
                for load in loads {
                    await load.value
                }
                timer.cancel()
                resumer.resume()
            }
        }
    }

    /// 続きを一度だけ再開させる。
    private final class Resumer {
        private var continuation: CheckedContinuation<Void, Never>?

        init(_ continuation: CheckedContinuation<Void, Never>) {
            self.continuation = continuation
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }
    }

    /// 画像が届いたときに呼ぶ処理を登録する。`owner`が解放されると呼ばれなくなる。
    public func addListener(owner: AnyObject, onLoad: @escaping @MainActor (AvatarImageKey) -> Void) {
        listeners.append(Listener(owner: owner, onLoad: onLoad))
    }

    /// 画像を読み込む。同じ画像を読み込み中なら、その結果を待つ。
    /// 呼び出し側のタスクをキャンセルしても、読み込みは止めずにキャッシュへ入れる。同じアカウントの投稿が続けて並ぶことが多いため。
    /// 前回読み込めなかった画像は、再読み込み可能になるまで`ImageLoadDeferred`を投げる。
    /// - Parameter retriesNow: ユーザー自身の操作（投稿メニューを開くなど）により、待機間隔を待たずに再読み込みする。
    public func image(for key: AvatarImageKey, retriesNow: Bool = false) async throws -> Image {
        if let image = cachedImage(for: key) {
            return image
        }
        if let task = inFlight[key] {
            return try await task.value.image
        }
        guard retriesNow || retry.allowsAutomaticLoad(of: key.url) else {
            throw ImageLoadDeferred()
        }
        let fetch = fetch
        let maker = maker
        // 行に描画するための読み込みは自動通信として送り、停止されている間は送信しない（docs/network.md）。
        let task = RequestPurpose.$current.withValue(retriesNow ? .action : .display) {
            Task<Decoded, any Error> {
                let data = try await fetch(key.url)
                guard let decoded = await Self.decode(data, maxPixelSize: key.maxPixelSize, animates: key.animates, maker: maker) else {
                    throw DecodeError()
                }
                return decoded
            }
        }
        // 待ち合わせた呼び出しにも、成否を記録してから結果を返す。記録する前に返すと、待ち合わせた側が再読み込み可能になるまでの待機時間を問い合わせて、
        // まだ失敗を記録していない0を受け取り、描画中の再読み込みをやめてしまうため。
        let settled = Task<Decoded, any Error> { @MainActor in
            defer { inFlight[key] = nil }
            do {
                let decoded = try await task.value
                cache.setValue(decoded.image, forKey: key, cost: decoded.cost)
                retry.recordSuccess(for: key.url)
                listeners.removeAll { $0.owner == nil }
                for listener in listeners {
                    listener.onLoad(key)
                }
                return decoded
            } catch {
                logger.error("avatar load failed host=\(SciaLog.host(of: key.url), privacy: .public) url=\(key.url.absoluteString, privacy: .private(mask: .hash)): \(SciaLog.describe(error), privacy: .public)")
                retry.recordFailure(error, for: key.url)
                throw error
            }
        }
        inFlight[key] = settled
        return try await settled.value.image
    }

    /// 行に描画するアバターを読み込む。待てば回復する失敗なら、`isWanted`の間、表示中であれば再読み込み可能になった時刻に再読み込みする（`RetrySchedule.loadWhileShown`）。
    public func shownImage(for key: AvatarImageKey, while isWanted: @MainActor () -> Bool, visible isVisible: @MainActor () -> Bool) async -> Image? {
        await RetrySchedule.loadWhileShown(
            clock: clock, isWanted: isWanted, isVisible: isVisible, recheck: { retry.hiddenRecheckInterval }, delay: { retry.delayUntilAutomaticLoad(of: key.url) }
        ) {
            try await image(for: key)
        }
    }

    public struct DecodeError: Error {}

    /// `maxPixelSize`まで縮小してデコードする。`animates`がtrueなら、GIF・APNG・WebPのフレームをそれぞれの表示時間に合わせて並べる。
    /// デコードは`ImageDecoder.run`の専用キューで行う。
    @concurrent
    private static func decode(_ data: Data, maxPixelSize: Int, animates: Bool, maker: PlatformImageMaker<Image>) async -> Decoded? {
        await ImageDecoder.run { decodeOnDecodeQueue(data, maxPixelSize: maxPixelSize, animates: animates, maker: maker) }
    }

    private nonisolated static func decodeOnDecodeQueue(_ data: Data, maxPixelSize: Int, animates: Bool, maker: PlatformImageMaker<Image>) -> Decoded? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // HDR画像はHDRのまま展開し、描画時の明るさは画面ごとのtraitで決める。`MediaImageStore`と同じ。
        let frame = { (index: Int) in ImageDecoder.thumbnail(of: source, at: index, maxPixelSize: maxPixelSize, dynamicRange: .high) }
        let still = { (index: Int) in frame(index).map { Decoded(image: maker.still($0), cost: PlatformImageMaker<Image>.cost(of: $0)) } }
        let count = CGImageSourceGetCount(source)
        guard animates, count > 1, count <= maxFrameCount else {
            return still(0)
        }
        // 描画側のアニメーション画像はフレームを均等な間隔で流すため、表示時間の最大公約数を1フレームの長さにして、長いフレームを繰り返して並べる。
        let centiseconds = (0..<count).map { index in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            return max(Int((AnimatedImage.frameDuration(properties) * 100).rounded()), 1)
        }
        let unit = centiseconds.reduce(0, gcd)
        let repeats = centiseconds.map { $0 / unit }
        guard repeats.reduce(0, +) <= maxExpandedFrameCount else {
            return still(0)
        }
        var frames: [CGImage] = []
        for index in 0..<count {
            guard let frame = frame(index) else { return nil }
            frames += Array(repeating: frame, count: repeats[index])
        }
        let cost = frames.reduce(0) { $0 + PlatformImageMaker<Image>.cost(of: $1) }
        return maker.animated(frames, TimeInterval(centiseconds.reduce(0, +)) / 100).map { Decoded(image: $0, cost: cost) }
    }

    /// 表示時間を揃えるためにフレームを繰り返したあとの、総フレーム数の上限。同じ画像を指すため、メモリは増えない。
    /// これより多くなる組み合わせ（表示時間が細かく不揃いなもの）は、アニメーションさせずに先頭のフレームで止める。
    public nonisolated static var maxExpandedFrameCount: Int { 1_000 }

    private nonisolated static func gcd(_ a: Int, _ b: Int) -> Int {
        b == 0 ? a : gcd(b, a % b)
    }
}

/// アバターを読み込んでキャッシュする際のキー。同じURLでも、縮小サイズとアニメーションの有無ごとに分けて保持する。
public struct AvatarImageKey: Hashable, Sendable {
    public let url: URL
    public let maxPixelSize: Int
    /// 全フレームを展開するか。falseなら先頭のフレームのみにする。
    public let animates: Bool

    public init(url: URL, maxPixelSize: Int, animates: Bool) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        self.animates = animates
    }
}
