import AVFoundation
public import Foundation
import ImageIO
import MemoryCache
import os
import UniformTypeIdentifiers

/// 添付ファイルの画像を読み込み、メモリに保持する。`Image`は描画側の画像の型で、iOSでは`UIImage`にする。
///
/// 絵文字と違って1枚が大きく、スクロールし続けると際限なく増えるため、上限付きのキャッシュに入れる。
/// 描画のたびにメインスレッドでデコードしないよう、表示サイズまで縮小してデコードしたものを保持する。
@MainActor
public final class MediaImageStore<Image: AnyObject & Sendable> {
    /// URLのファイルを読み込む。範囲を渡したら、その部分だけを読み込む（ファイルの終端を越えた分は返さない）。
    public typealias Fetch = @Sendable (URL, Range<Int>?) async throws -> Data

    private let fetch: Fetch
    private let maker: PlatformImageMaker<Image>
    /// 同じURLでも縮小サイズごとに分けて保持する。サーバーによってはプレビューと元画像が同じURLのため。
    /// 4096px四方の画像が4枚ほど入るサイズ。何をいつ破棄するかはdocs/image-loading.mdの「メモリに持つ画像」に従う。
    private var cache = MemoryCache<String, Image>(totalCostLimit: 256 * 1_024 * 1_024)
    private var inFlight: [Key: Task<Loaded, any Error>] = [:]
    /// 元ファイルを保存するディスクキャッシュ。共有や保存で縮小せずに元の形式のまま渡すために残し、ビューアで開き直すときは通信せずにここから読み込む。
    private let files: MediaFileCache
    /// プリフェッチした元画像の保存先。ビューアで開いたら`files`へ移す。nilならプリフェッチしない。
    private let prefetchedFiles: MediaFileCache?
    /// 先頭から最初のフレームを作れなかった動画。サーバーのプレビューを表示し、再読み込みしない。通信エラーや429、5xxは、待てば取得できるため含めない。
    private var failedVideoFrames: Set<URL> = []
    /// 読み込めなかった画像と動画の最初のフレームを、タイムラインに描画したときにいつ再読み込みするか。
    private var retry: RetrySchedule
    /// 画面に描画している画像を再読み込みするまで待つ時計。
    private let clock: any Clock<Duration>
    private let logger = SciaLog.logger(category: "media")

    public init(
        files: MediaFileCache,
        prefetchedFiles: MediaFileCache?,
        clock: any Clock<Duration>,
        retryPolicy: @escaping @MainActor () -> RetrySchedule.Policy,
        maker: PlatformImageMaker<Image>,
        fetch: @escaping Fetch
    ) {
        self.fetch = fetch
        self.maker = maker
        self.files = files
        self.prefetchedFiles = prefetchedFiles
        self.clock = clock
        retry = RetrySchedule(policy: retryPolicy, clock: clock)
    }

    /// 展開した画像と、それが使うメモリのバイト数。
    private struct Decoded: Sendable {
        let image: Image
        let cost: Int
    }

    private struct Loaded: Sendable {
        let decoded: Decoded
        let keptOriginal: Bool

        var image: Image { decoded.image }
    }

    private struct Key: Hashable {
        let url: URL
        let maxPixelSize: Int
        /// 動画の先頭から作った最初のフレーム。
        var isVideoFrame = false
        /// 送信してよい回線。キャッシュのキーには含めず、読み込みの待ち合わせだけを分ける。
        /// Wi-Fiで始めた元画像の読み込みをモバイル通信でOSが拒否すると、同じURLをプレビューとして読み込む処理までその失敗を受けてしまうため。
        /// 異なる回線の読み込みも`joinRestricted(of:)`で待つが、OSが拒否したときは失敗を引き継がない。
        var networkAccess = RequestPurpose.display.networkAccess

        var cacheKey: String { "\(isVideoFrame ? "frame " : "")\(maxPixelSize) \(url.absoluteString)" }
    }

    /// 使用していない画像をすべて解放する。描画中の画像は残す。メモリ警告を受けたときに呼ぶ（docs/image-loading.mdの「メモリに持つ画像」）。
    public func releaseUnusedMemory() {
        cache.releaseUnused()
    }

    public func cachedImage(for url: URL, maxPixelSize: Int) -> Image? {
        cache.value(forKey: Key(url: url, maxPixelSize: maxPixelSize).cacheKey)
    }

    /// タイムラインのサムネイルを、読み込み済みならすぐ返す。
    public func cachedThumbnail(for request: MediaThumbnailRequest) -> Image? {
        switch request.source {
        case .image:
            return cachedImage(for: request.url, maxPixelSize: request.maxPixelSize)
        case .videoFrame(let fallback):
            let key = Key(url: request.url, maxPixelSize: request.maxPixelSize, isVideoFrame: true)
            if let frame = cache.value(forKey: key.cacheKey) {
                return frame
            }
            return failedVideoFrames.contains(request.url) ? cachedImage(for: fallback, maxPixelSize: request.maxPixelSize) : nil
        }
    }

    /// ビューアで開く元画像を、デコードせずにプリフェッチの保存先へダウンロードする。保存済みのもの、ビューアで開いたもの、前回読み込めなかったものは読み込まない。
    /// デコードしないのは、1枚で数十MBのメモリを使うため。デコードはビューアで開いたときに行う。
    /// プリフェッチの途中にビューアで同じ画像を開くと、ビューアはプリフェッチを待たずに自分で読み込み、同じ画像を2回読み込む。Wi-Fiでだけ起き、
    /// 待ち合わせのためにプリフェッチの保存先とビューアの読み込みを結ぶ手間に見合わないため、そのままにしている（docs/image-loading.md）。
    /// Wi-Fiではタイムラインのサムネイルにも元画像を読み込むことがあるので、同じ画像をサムネイルとして読み込み中なら、それを待つ。
    /// サムネイルで読み込んだ元画像もプリフェッチの保存先に置くため、同じファイルを2回読み込まずに済む。
    public func prefetchOriginal(_ url: URL, purpose: RequestPurpose) async {
        guard let prefetchedFiles else { return }
        for task in inFlight.filter({ $0.key.url == url && !$0.key.isVideoFrame }).values {
            _ = try? await task.value
        }
        guard retry.allowsAutomaticLoad(of: url), !retry.hasFailed(url),
              await !files.contains(url), await !prefetchedFiles.contains(url)
        else { return }
        let generation = await prefetchedFiles.generation
        let fetch = fetch
        do {
            let data = try await RequestPurpose.$current.withValue(purpose) {
                try await fetch(url, nil)
            }
            guard let name = await Self.originalFileName(of: data, for: url) else {
                throw DecodeError()
            }
            _ = try await prefetchedFiles.store(data, named: name, for: url, generation: generation)
            logger.debug("media prefetched host=\(SciaLog.host(of: url), privacy: .public) bytes=\(data.count, privacy: .public)")
        } catch {
            guard HTTPFailure(error) != nil else { return }
            logger.info("media prefetch failed host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash)): \(SciaLog.describe(error), privacy: .public)")
            retry.recordFailure(error, for: url)
        }
    }

    /// タイムラインのサムネイルを読み込む。動画の最初のフレームを作れなければ、サーバーのプレビューを読み込む。
    /// 前回読み込めなかったものは、再読み込み可能になるまで読み込まない（`image(for:maxPixelSize:keepsOriginal:retriesNow:)`）。
    public func thumbnail(for request: MediaThumbnailRequest) async throws -> Image {
        switch request.source {
        case .image:
            return try await image(for: request.url, maxPixelSize: request.maxPixelSize, purpose: request.purpose, sharesWithPrefetch: request.isOriginal)
        case .videoFrame(let fallback):
            // 通信エラーで作れなかった間は、再読み込み可能になるまでサーバーのプレビューで描画する。プリフェッチでは、前回読み込めなかったものを読み込まない。
            if !failedVideoFrames.contains(request.url), retry.allowsAutomaticLoad(of: request.url),
               request.purpose != .prefetch || !retry.hasFailed(request.url) {
                do {
                    let frame = try await videoFrame(for: request.url, maxPixelSize: request.maxPixelSize, purpose: request.purpose)
                    retry.recordSuccess(for: request.url)
                    return frame
                } catch {
                    // 通信エラーやサーバーの一時的な障害は、待てば取得できるため、間隔をおいて再試行する。
                    // Rangeリクエストに応じないサーバーや、先頭から作れない動画は、再試行しても同じなので記録する。
                    // 回線条件で控えたものは、回線が変わって再描画したときに選び直すので記録しない。
                    switch HTTPFailure(error) {
                    case .temporary: retry.recordFailure(error, for: request.url)
                    case .permanent, .unauthorized: failedVideoFrames.insert(request.url)
                    case nil, .unavailableOnNetwork: break
                    }
                }
            }
            // ぼかしている間のプリフェッチなら、代わりのプレビューもプリフェッチとして読み込み、モバイル通信や低データモードでは読み込まない。
            return try await image(for: fallback, maxPixelSize: request.maxPixelSize, purpose: request.purpose == .prefetch ? .prefetch : .display)
        }
    }

    /// タイムラインに描画するサムネイルを読み込む。待てば回復する失敗なら、`isWanted`の間、表示中であれば再読み込み可能になった時刻に再読み込みする（`RetrySchedule.loadWhileShown`）。
    public func shownThumbnail(for request: MediaThumbnailRequest, while isWanted: @MainActor () -> Bool, visible isVisible: @MainActor () -> Bool) async -> Image? {
        // 動画の最初のフレームを作れなくてもプレビューで描画するため、失敗として返るのはプレビューが読み込めなかったときだけ。
        let failing = switch request.source {
        case .image: request.url
        case .videoFrame(let fallback): fallback
        }
        return await RetrySchedule.loadWhileShown(
            clock: clock, isWanted: isWanted, isVisible: isVisible, recheck: { retry.hiddenRecheckInterval }, delay: { retry.delayUntilAutomaticLoad(of: failing) }
        ) {
            try await thumbnail(for: request)
        }
    }

    /// 画面に描画する画像（リンクカード、プロフィールのヘッダー画像など）を読み込む。再読み込みは`shownThumbnail`と同じ。
    public func shownImage(
        for url: URL,
        maxPixelSize: Int,
        purpose: RequestPurpose = .display,
        while isWanted: @MainActor () -> Bool,
        visible isVisible: @MainActor () -> Bool
    ) async -> Image? {
        await RetrySchedule.loadWhileShown(
            clock: clock, isWanted: isWanted, isVisible: isVisible, recheck: { retry.hiddenRecheckInterval }, delay: { retry.delayUntilAutomaticLoad(of: url) }
        ) {
            try await image(for: url, maxPixelSize: maxPixelSize, purpose: purpose)
        }
    }

    /// 動画の先頭だけを読み、最初のフレームを作る。読む長さは`VideoFirstFrame`が動画の目次から決める。
    private func videoFrame(for url: URL, maxPixelSize: Int, purpose: RequestPurpose) async throws -> Image {
        let key = Key(url: url, maxPixelSize: maxPixelSize, isVideoFrame: true, networkAccess: purpose.networkAccess)
        if let image = cache.value(forKey: key.cacheKey) {
            return image
        }
        if let task = inFlight[key] {
            return try await task.value.image
        }
        if let image = try await joinRestricted(of: key) {
            return image
        }
        // 待っている間に、同じ目的のほかの呼び出しが読み始めたり読み終えたりしていれば、それを使う。
        if let image = cache.value(forKey: key.cacheKey) {
            return image
        }
        if let task = inFlight[key] {
            return try await task.value.image
        }
        let fetch = fetch
        let maker = maker
        // タイムラインに描画するための読み込みなので、呼び出し側の目的（品質を上げる通信）で送り、停止されている間と許可されない回線では送信しない（docs/network.md）。
        let task = RequestPurpose.$current.withValue(purpose) {
            Task<Loaded, any Error> {
                let prefix = try await VideoFirstFrame.readPrefix { range in try await fetch(url, range) }
                return Loaded(decoded: try await Self.makeVideoFrame(from: prefix, maxPixelSize: maxPixelSize, maker: maker), keptOriginal: false)
            }
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        do {
            let loaded = try await task.value
            cache.setValue(loaded.image, forKey: key.cacheKey, cost: loaded.decoded.cost)
            return loaded.image
        } catch {
            logger.info("video frame failed host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash)): \(SciaLog.describe(error), privacy: .public)")
            throw error
        }
    }

    /// 同じ画像を、回線制限の異なる目的で読み込み中なら、その結果を待つ。ぼかしている間にプリフェッチしていた画像を、解除したときに再読み込みしないため。
    /// 制限の厳しい読み込みをOSが拒否したら、その失敗は引き継がずにnilを返し、呼び出し側が自身の目的で読み込む。
    private func joinRestricted(of key: Key) async throws -> Image? {
        guard let task = inFlight.first(where: {
            $0.key.url == key.url && $0.key.maxPixelSize == key.maxPixelSize && $0.key.isVideoFrame == key.isVideoFrame
        })?.value else { return nil }
        do {
            return try await task.value.image
        } catch {
            guard HTTPFailure(error) == .unavailableOnNetwork else { throw error }
            return nil
        }
    }

    /// キャッシュに保存した元ファイルの場所。保存していなければnil。メディア情報画面でファイルの中身を読むのに使う。
    public func originalFile(for url: URL) async -> URL? {
        await files.file(for: url)
    }

    /// 元ファイルをキャッシュに保存してあるか。`keepsOriginal`を付けて読み込み終えるまでと、整理で削除されたあとはfalse。
    public func hasOriginal(for url: URL) async -> Bool {
        await files.contains(url)
    }

    /// 画像を読み込む。同じURLを読み込み中なら、その結果を待つ。
    /// 呼び出し側のタスクをキャンセルしても、読み込みは止めずにキャッシュへ入れる。同じ画像がすぐまた求められることが多いため。
    /// - Parameter keepsOriginal: 元ファイルをキャッシュに保存し、`hasOriginal(for:)`で確認できるようにする。
    ///   同じURLを残さずに読み込み中だった場合は、その結果を待つため残らない。元ファイルを求めるのはビューアだけで、
    ///   ビューアは常に残すよう求めるため、この組み合わせは起きない。
    /// 前回読み込めなかった画像は、再読み込み可能になるまで`ImageLoadDeferred`を投げる。
    /// - Parameter retriesNow: ユーザー自身の操作（ビューアを開く、長押しするなど）により、待機間隔を待たずに再読み込みする。
    /// - Parameter purpose: `retriesNow`でないときに送る目的。タイムラインのサムネイルの元画像は、品質を上げる通信として送る。
    /// - Parameter sharesWithPrefetch: ビューアで開くのと同じ元画像を、タイムラインのサムネイルとして読み込む。読み込んだファイルをプリフェッチの保存先にも置く。
    public func image(
        for url: URL,
        maxPixelSize: Int,
        keepsOriginal: Bool = false,
        retriesNow: Bool = false,
        purpose: RequestPurpose,
        sharesWithPrefetch: Bool = false
    ) async throws -> Image {
        let purpose = retriesNow ? .action : purpose
        let key = Key(url: url, maxPixelSize: maxPixelSize, networkAccess: purpose.networkAccess)
        if let image = cache.value(forKey: key.cacheKey) {
            if !keepsOriginal {
                return image
            }
            if await files.contains(url) {
                return image
            }
        }
        if let task = inFlight[key] {
            return try await task.value.image
        }
        // 元のファイルを残す読み込みは、残さない読み込みの結果では済まないので待ち合わせない。
        if !keepsOriginal {
            if let image = try await joinRestricted(of: key) {
                return image
            }
            // 待っている間に、同じ目的のほかの呼び出しが読み始めたり読み終えたりしていれば、それを使う。
            if let image = cache.value(forKey: key.cacheKey) {
                return image
            }
            if let task = inFlight[key] {
                return try await task.value.image
            }
        }
        guard retriesNow || retry.allowsAutomaticLoad(of: url) else {
            throw ImageLoadDeferred()
        }
        // プリフェッチでは、前に読めなかった画像を読まない（docs/image-loading.md）。
        if purpose == .prefetch, retry.hasFailed(url) {
            throw ImageLoadDeferred()
        }
        let fetch = fetch
        let maker = maker
        let files = keepsOriginal ? files : nil
        let prefetchedForViewer = keepsOriginal ? prefetchedFiles : nil
        // サムネイルに読み込んだ元画像は、ビューアで開く画像と同じなので、プリフェッチの保存先にも置く。プリフェッチで同じファイルを再読み込みしないため。
        let prefetchedFromThumbnail = sharesWithPrefetch && !keepsOriginal ? prefetchedFiles : nil
        // タイムラインに描画するための読み込みは自動通信として送り、停止されている間は送信しない（docs/network.md）。
        let task = RequestPurpose.$current.withValue(purpose) { Task<Loaded, any Error> {
            let generation = await files?.generation
            let thumbnailGeneration = await prefetchedFromThumbnail?.generation
            // ビューアで開く画像は、元ファイルがキャッシュにあれば通信せずに使う。破損していてデコードできなければ、通信で取り直して保存し直す。
            if let files, let cached = await files.data(for: url), let image = await Self.decode(cached, maxPixelSize: maxPixelSize, maker: maker) {
                return Loaded(decoded: image, keptOriginal: true)
            }
            // プリフェッチしてあれば通信せずに使い、メディアのキャッシュへ移す。開いていない画像と開いた画像の保存先を分けているため（docs/image-loading.md）。
            if let files, let generation, let prefetchedFiles = prefetchedForViewer, let prefetched = await prefetchedFiles.data(for: url),
               let image = await Self.decode(prefetched, maxPixelSize: maxPixelSize, maker: maker) {
                var keptOriginal = false
                if let name = await Self.originalFileName(of: prefetched, for: url) {
                    keptOriginal = (try? await files.store(prefetched, named: name, for: url, generation: generation)) != nil
                }
                await prefetchedFiles.remove(url)
                return Loaded(decoded: image, keptOriginal: keptOriginal)
            }
            let data = try await fetch(url, nil)
            guard let image = await Self.decode(data, maxPixelSize: maxPixelSize, maker: maker) else {
                throw DecodeError()
            }
            // 置けなくても画像は見せる。共有と保存だけが選べなくなる。
            var keptOriginal = false
            if let files, let generation, let name = await Self.originalFileName(of: data, for: url) {
                keptOriginal = (try? await files.store(data, named: name, for: url, generation: generation)) != nil
            }
            if let prefetchedFromThumbnail, let thumbnailGeneration, let name = await Self.originalFileName(of: data, for: url) {
                _ = try? await prefetchedFromThumbnail.store(data, named: name, for: url, generation: thumbnailGeneration)
            }
            return Loaded(decoded: image, keptOriginal: keptOriginal)
        } }
        // 待ち合わせた呼び出しにも、成否を記録してから結果を返す。記録する前に返すと、待ち合わせた側が再読み込み可能になるまでの待機時間を問い合わせて、
        // まだ失敗を記録していない0を受け取り、描画中の再読み込みをやめてしまうため。
        let settled = Task<Loaded, any Error> { @MainActor in
            defer { inFlight[key] = nil }
            do {
                let loaded = try await task.value
                cache.setValue(loaded.image, forKey: key.cacheKey, cost: loaded.decoded.cost)
                retry.recordSuccess(for: url)
                if keepsOriginal, !loaded.keptOriginal {
                    logger.error("media original write failed host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash))")
                }
                return loaded
            } catch {
                logger.error("media load failed host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash)): \(SciaLog.describe(error), privacy: .public)")
                retry.recordFailure(error, for: url)
                throw error
            }
        }
        inFlight[key] = settled
        return try await settled.value.image
    }

    /// blurhashを、`aspectRatio`（幅÷高さ）の小さな画像に展開する。表示するときに拡大してぼかしとして見せるため、
    /// 長い辺を32ピクセルにする。文字列が仕様どおりでなければnil。
    public func placeholder(for blurhash: String, aspectRatio: Double?) -> Image? {
        let longSide = 32
        let ratio = aspectRatio ?? 1
        let width = ratio >= 1 ? longSide : max(Int((Double(longSide) * ratio).rounded()), 1)
        let height = ratio >= 1 ? max(Int((Double(longSide) / ratio).rounded()), 1) : longSide
        let key = "blurhash \(width)x\(height) \(blurhash)"
        if let image = cache.value(forKey: key) {
            return image
        }
        guard let image = BlurHash(blurhash).flatMap({ Self.makeImage(rgba: $0.rgba(width: width, height: height), width: width, height: height) }) else {
            logger.error("blurhash decode failed hash=\(blurhash, privacy: .private(mask: .hash))")
            return nil
        }
        let made = maker.still(image)
        cache.setValue(made, forKey: key, cost: PlatformImageMaker<Image>.cost(of: image))
        return made
    }

    private static func makeImage(rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else { return nil }
        return image
    }

    public struct DecodeError: Error {}

    /// `maxPixelSize`まで縮小し、描画できる状態までデコードする。重い処理のため、メインスレッドの外で行う。
    /// HDR写真はゲインマップを使ってHDRのままデコードする。指定しないとSDRにデコードされ、HDR描画の設定にしても明るくならない。
    /// どの程度の明るさで描画するかは、画面ごとのtraitで決める（`MediaDynamicRangeTraits`）。そのため、設定を選び直しても再読み込みせずに済む。
    @concurrent
    private static func decode(_ data: Data, maxPixelSize: Int, maker: PlatformImageMaker<Image>) async -> Decoded? {
        await ImageDecoder.thumbnail(of: data, maxPixelSize: maxPixelSize, dynamicRange: .high).map { Decoded(image: maker.still($0), cost: PlatformImageMaker<Image>.cost(of: $0)) }
    }

    /// 動画の先頭部分から、0秒目のフレームを`maxPixelSize`まで縮小して作成する。AVFoundationはファイルから読み込むため、一時ファイルに書き出す。
    @concurrent
    private static func makeVideoFrame(from prefix: Data, maxPixelSize: Int, maker: PlatformImageMaker<Image>) async throws -> Decoded {
        let file = URL.temporaryDirectory.appending(path: "VideoFrame-\(UUID().uuidString).mp4")
        try prefix.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator.appliesPreferredTrackTransform = true
        // 既定ではSDRに変換される。HDRの動画のフレームもHDRのまま作成し、描画時の明るさは画面ごとのtraitで決める。
        generator.dynamicRangePolicy = .matchSource
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        // 先頭にあるのは最初のキーフレームだけなので、0秒より後ろのフレームも受け取る。
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .positiveInfinity
        let frame = try await generator.image(at: .zero).image
        return Decoded(image: maker.still(frame), cost: PlatformImageMaker<Image>.cost(of: frame))
    }

    /// 元のファイルの名前。共有先でファイル名として見えるため、URLの名前を残し、拡張子は中身の形式に合わせる。
    /// URLの拡張子は付いていなかったり実際の形式と違ったりするため使わない。画像でなければnil。
    @concurrent
    private static func originalFileName(of data: Data, for url: URL) async -> String? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { MediaOriginalFileName.name(of: $0, for: url) }
    }
}

/// ビューアで拡大して見る画像の大きさ。
public enum MediaImagePixelSize {
    /// 展開する最大の辺の長さ（ピクセル）。これより大きい画像は縮めて持つ。
    public static let full = 4_096
}

/// 添付ファイルの元ファイルに付ける名前。
public enum MediaOriginalFileName {
    /// ダウンロードしたファイルが画像なら、`MediaImageStore`が元ファイルを保存するときと同じく、中身の形式に合わせた名前。整理で削除された元ファイルを再ダウンロードしたときに使う。
    @concurrent
    public static func name(ofFileAt file: URL, for url: URL) async -> String? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { name(of: $0, for: url) }
    }

    static func name(of source: CGImageSource, for url: URL) -> String? {
        guard let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              let pathExtension = type.preferredFilenameExtension
        else { return nil }
        return URL(filePath: url.deletingPathExtension().lastPathComponent).appendingPathExtension(pathExtension).lastPathComponent
    }
}

/// 添付ファイルを、範囲指定で読み込む。`MediaImageStore`の読み込みに渡す。
public enum MediaRangeDownload {
    /// Rangeリクエストに対応しないサーバー。
    public struct RangeNotSupported: Error {}

    /// URLのファイルを読み込む。範囲を渡したら、その部分だけを読み込む。
    @concurrent
    public static func data(from url: URL, range: Range<Int>?, remoteFetch: RemoteFetch, http: HTTPClient) async throws -> Data {
        guard let range else {
            return try await remoteFetch.data(from: url)
        }
        var request = URLRequest(url: url)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        // 2xx以外は、429や5xxを待てば再試行できる失敗として、`HTTPStatusError`で返る。
        let (body, response) = try await http.open(request, limit: range.count, scope: .host)
        // Rangeリクエストに対応しないサーバーはファイル全体を返すため、読み始める前に中断する。本文を読まずに破棄すると通信も止まる。
        guard response.statusCode == 206 else {
            throw RangeNotSupported()
        }
        var data = Data()
        data.reserveCapacity(range.count)
        for try await chunk in body {
            data.append(chunk)
            if data.count >= range.count {
                break
            }
        }
        // キャンセルされると、ストリームは失敗せずに終了する。途中までのデータから最初のフレームを作らない。
        try Task.checkCancellation()
        return Data(data.prefix(range.count))
    }
}
