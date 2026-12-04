public import Foundation
import os

/// `api/v1/custom_emojis`の応答を読んだあと、自分のサーバーの絵文字の画像を、プリフェッチ（`prefetch`）としてバックグラウンドで取得する
/// （docs/animated-custom-emoji.mdの「自分のサーバーの絵文字のプリフェッチ」）。
/// 初回起動後、絵文字ピッカーを初めてスクロールするときから枠が空かないようにするため。
///
/// 取得するのは、元の画像がAにない絵文字のうち、次のもの。
/// - 絵文字ピッカーのサムネイルがないもの。取得した画像からサムネイルを作る。
/// - サムネイルはあるが、必須でない用途の空き容量が足りるもの。足りないときは、保持せず破棄する元画像を応答の読み込みのたびに再取得しないよう、取得しない。
/// 元画像は、必須でない用途の空きが残りの取得量の見積もりに足りるときだけAとして保持し、足りなければサムネイルを作ったあと破棄する。
public struct EmojiPrefetch: Sendable {
    /// 取得前に見積もる、画像1つのサイズ。fedibird.comの絵文字の元画像の、150個サンプリングした平均（約20KB）。取得後は、取得した画像の平均を使う。
    static let estimatedImageSize = 20 * 1_024

    /// プリフェッチを送信できない（回線、低データモード、レート制限）。残りは取得せずに終了する。送らなかった分は、その絵文字を描画するときに取得する。
    public struct NotAllowed: Error, Sendable {
        public init() {}
    }

    /// この画像はプリフェッチしない（前回読み込めなかった、再読み込み待ち）。カウントせずに次へ進む。
    public struct Skipped: Error, Sendable {
        public init() {}
    }

    /// 完了時の件数。
    public struct Result: Equatable, Sendable {
        public var fetched = 0
        public var keptOriginals = 0
        public var failed = 0
        /// 送信できずに残りを取得せず終了したか。
        public var stopped = false
    }

    private let files: EmojiImageFiles
    private let fetch: @Sendable (URL) async throws -> Data
    private let hasThumbnail: @Sendable (URL) -> Bool
    private let makeThumbnail: @Sendable (URL, Data) async -> Void
    private let logger = SciaLog.logger(category: "emoji")

    /// - Parameters:
    ///   - fetch: プリフェッチとして取得する。送信できなければ`NotAllowed`か`AutomaticRequestsPaused`を、この画像をプリフェッチしないなら`Skipped`を投げる。
    ///   - hasThumbnail: 絵文字ピッカーのサムネイルがあるか。
    ///   - makeThumbnail: 取得した画像からサムネイルを作成して追加する。
    public init(
        files: EmojiImageFiles,
        fetch: @escaping @Sendable (URL) async throws -> Data,
        hasThumbnail: @escaping @Sendable (URL) -> Bool,
        makeThumbnail: @escaping @Sendable (URL, Data) async -> Void
    ) {
        self.files = files
        self.fetch = fetch
        self.hasThumbnail = hasThumbnail
        self.makeThumbnail = makeThumbnail
    }

    /// `urls`（絵文字ピッカーで描画する画像のURL）を取得する。キャンセルされたら（`Task.isCancelled`）、途中で終了する。
    public func run(_ urls: [URL]) async -> Result {
        var withoutThumbnail: [URL] = []
        var withThumbnail: [URL] = []
        var seen = Set<URL>()
        for url in urls where seen.insert(url).inserted {
            guard await !files.containsListed(url) else { continue }
            if hasThumbnail(url) {
                withThumbnail.append(url)
            } else {
                withoutThumbnail.append(url)
            }
        }
        var result = Result()
        guard !withoutThumbnail.isEmpty || !withThumbnail.isEmpty else { return result }
        var fetchedBytes = 0
        func remaining(_ count: Int) -> Int {
            count * (result.fetched > 0 ? fetchedBytes / result.fetched : Self.estimatedImageSize)
        }
        // 空白を防ぐため、サムネイルのないものを先に取得する。
        var keepsOriginals = await files.hasRoom(for: remaining(withoutThumbnail.count + withThumbnail.count), rereading: true)
        var queue = withoutThumbnail + (keepsOriginals ? withThumbnail : [])
        var index = 0
        while index < queue.count, !result.stopped {
            guard !Task.isCancelled else { break }
            let batch = Array(queue[index..<min(index + Self.concurrentFetches, queue.count)])
            index += batch.count
            let fetched = await fetchAll(batch)
            for (url, outcome) in zip(batch, fetched) {
                let data: Data
                switch outcome {
                case .success(let fetchedData):
                    data = fetchedData
                case .failure(let error) where error is Skipped:
                    continue
                case .failure(let error) where error is NotAllowed || error is AutomaticRequestsPaused || error is CancellationError:
                    result.stopped = true
                    continue
                case .failure(let error):
                    result.failed += 1
                    logger.error("emoji prefetch failed: \(SciaLog.describe(error), privacy: .public)")
                    continue
                }
                result.fetched += 1
                fetchedBytes += data.count
                if !hasThumbnail(url) {
                    await makeThumbnail(url, data)
                }
                guard keepsOriginals else { continue }
                do {
                    if try await files.storeListed(data, named: url.lastPathComponent, for: url, remaining: remaining(queue.count - index + 1)) {
                        result.keptOriginals += 1
                    } else {
                        // 足りなくなったら、それ以降の元画像は保持しない。サムネイルがあって元画像のためだけに取得するものは取得しない。
                        keepsOriginals = false
                        let rest = queue[index...].filter { !hasThumbnail($0) }
                        queue = Array(queue[..<index]) + rest
                    }
                } catch {
                    logger.error("emoji prefetch store failed: \(SciaLog.describe(error), privacy: .public)")
                }
            }
        }
        logger.info("emoji prefetch fetched=\(result.fetched, privacy: .public) kept=\(result.keptOriginals, privacy: .public) failed=\(result.failed, privacy: .public) stopped=\(result.stopped, privacy: .public)")
        return result
    }

    /// 同時に取得する数。1つずつでは、fedibird.comの6000個ほどを取得し終えるまで1往復の所要時間の6000倍かかるため。
    static let concurrentFetches = 4

    /// `urls`を同時に取得し、結果を`urls`の順に返す。`urls`に同じURLは含めない。
    /// 子タスクは、結果を`Result`にまとめてからタプルにして返す。`do { return (key, .success(try await …)) } catch { return (key, .failure(error)) }`の形で返すと、
    /// Swift 6.4.2の最適化ビルドでは、成功時にタプルの1つ目が書き込まれない（swiftlang/swift#92698）。
    /// インデックスを1つ目にしていたとき、取得した画像がどれも先頭URLの結果になり、先頭URLの画像として別の絵文字の画像を端末に保存していた。
    /// 1つ目が書き込まれなくても別のURLの結果にならないよう、結果は取得したURLで引く。
    private func fetchAll(_ urls: [URL]) async -> [Swift.Result<Data, any Error>] {
        await withTaskGroup(of: (URL, Swift.Result<Data, any Error>).self) { group in
            for url in urls {
                group.addTask { [fetch] in (url, await Swift.Result { try await fetch(url) }) }
            }
            var results: [URL: Swift.Result<Data, any Error>] = [:]
            for await (url, result) in group {
                results[url] = result
            }
            return urls.map { results[$0] ?? .failure(CancellationError()) }
        }
    }
}
