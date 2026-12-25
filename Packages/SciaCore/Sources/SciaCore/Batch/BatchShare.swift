public import Foundation

/// 選んだ投稿の本文とメディアを、共有のシートに1回で渡せるように用意する。選んだタイムラインを離れても続けるので、画面ではなくセッションに1つ持つ。
/// 決まりはdocs/batch-actions.mdの「共有」にある。
@MainActor
public final class BatchShare {
    /// 共有のシートに渡すもの。
    public struct Items: Equatable, Sendable {
        /// 選んだ順の本文をつないだ文章。本文のある投稿がなければnil。
        public let text: String?
        /// ダウンロードしたメディアのファイル。選んだ順。
        public let files: [URL]
    }

    /// メディアのダウンロードの進捗。
    public struct Progress: Equatable, Sendable {
        /// ダウンロードし終えたメディアの数。
        public let completed: Int
        public let total: Int
        /// 0から1。ダウンロードしている途中のメディアの割合も足す。始まるまではnil。
        public let fraction: Double?
    }

    /// 共有を始めた結果。
    public enum Outcome: Sendable {
        case ready(Items)
        /// ダウンロードの途中で、設定のストレージでキャッシュを消すか、ほかのアカウントからログアウトしたため、共有を中止した。失敗ではないので、中止したことだけを知らせる。
        case stopped
        /// ダウンロードできないメディアがあった。
        case failed(any Error)
    }

    /// ダウンロードしている間の進捗。していなければnil。
    public private(set) var progress: Progress? {
        didSet {
            guard progress != oldValue else { return }
            onProgressChange?(progress)
        }
    }

    /// `progress`が変わった。
    public var onProgressChange: (@MainActor (Progress?) -> Void)?
    /// 共有できるようになったか、できずに終わった。`stop()`か次の`start(_:)`で止めた分では呼ばない。`progress`は、呼ぶ前にnilにしてある。
    public var onFinish: (@MainActor (Outcome) -> Void)?

    private let fetch: MediaTransfers.Fetch
    private let tasks: TaskScope
    private var download: Task<Void, Never>?
    /// 今の共有の世代。止めるか終わるたびに進め、そのあとに届いた進捗と結果を捨てる。
    private var generation = 0

    /// - Parameters:
    ///   - tasks: ダウンロードする処理の所有者。セッションの所有者の子を渡す。
    ///   - fetch: メディアのファイルを用意する。1件だけの共有（`MediaTransfers`）と同じものを渡す。
    public init(tasks: TaskScope, fetch: @escaping MediaTransfers.Fetch) {
        self.tasks = tasks
        self.fetch = fetch
    }

    /// 選んだ順の投稿を共有できるように用意する。メディアがなければ、呼び出しから戻る前に`onFinish`を呼ぶ。
    /// 共有は1つだけにし、前の分をダウンロードしている途中なら止める。
    public func start(_ statuses: [Status]) {
        stop()
        let payload = BatchSharePayload(statuses: statuses)
        guard !payload.media.isEmpty else {
            onFinish?(.ready(Items(text: payload.text, files: [])))
            return
        }
        let (generation, total) = (generation, payload.media.count)
        progress = Progress(completed: 0, total: total, fraction: nil)
        download = tasks.run(.action) { [weak self, fetch] in
            let outcome: Outcome
            do {
                let files = try await BatchShareDownload.fetchAll(payload.media, fetch: fetch) { completed, fraction in
                    guard let self, self.generation == generation else { return }
                    self.progress = Progress(completed: completed, total: total, fraction: fraction)
                }
                outcome = .ready(Items(text: payload.text, files: files))
            } catch is CancellationError {
                // キャッシュを消すと、前に始めたダウンロードは、このタスクを止めなくても`CancellationError`になる（`MediaFileCache.store`）。
                outcome = .stopped
            } catch {
                outcome = .failed(error)
            }
            guard let self, self.generation == generation, !Task.isCancelled else { return }
            endDownload()
            onFinish?(outcome)
        }
    }

    /// ダウンロードを止める。止めた分は、進捗も結果も伝えない。
    public func stop() {
        download?.cancel()
        endDownload()
    }

    private func endDownload() {
        generation += 1
        download = nil
        progress = nil
    }
}

/// まとめて共有するときに、共有のシートへ渡すもの。
struct BatchSharePayload: Sendable, Equatable {
    /// 選んだ順に、各投稿の本文を空行でつないだ文章。本文のある投稿がなければnil。
    let text: String?
    /// 選んだ順に、投稿ごとに添付ファイルの順で並べたメディアの元のファイル。サーバーが処理中でURLのないものは除く。
    let media: [MediaTransfers.Target]

    /// - Parameter statuses: 選んだ順の投稿。同じ投稿（ブーストなら元の投稿）は、先に選んだほうの順番で1度だけ渡す。
    @MainActor
    init(statuses: [Status]) {
        let shown = BatchTargets.unique(statuses).map(\.displayed)
        let texts = shown.compactMap(StatusMenuTree.plainText(of:))
        text = texts.isEmpty ? nil : texts.joined(separator: "\n\n")
        media = shown.flatMap { status in
            status.mediaAttachments.compactMap { attachment in
                attachment.url.map { MediaTransfers.Target(url: $0, kind: attachment.type, subject: OperationStatus.Subject(status)) }
            }
        }
    }
}

/// まとめて共有するメディアを、選んだ順に1つずつダウンロードする。
@MainActor
enum BatchShareDownload {
    /// `targets`のファイルを順に用意し、同じ順で返す。進捗は、ダウンロード完了数とダウンロード中のものの割合を足して、全体の数で割った0から1で渡す。
    /// 1つでもダウンロードできなければ、そこでエラーを投げる。呼び出し側のタスクがキャンセルされたら、通信も停止する。
    static func fetchAll(_ targets: [MediaTransfers.Target], fetch: MediaTransfers.Fetch, onProgress: @escaping @MainActor (_ completed: Int, _ fraction: Double) -> Void) async throws -> [URL] {
        var files: [URL] = []
        let total = Double(max(targets.count, 1))
        for (index, target) in targets.enumerated() {
            try Task.checkCancellation()
            let file = try await fetch(target.url) { fraction in
                onProgress(index, (Double(index) + min(max(fraction, 0), 1)) / total)
            }
            files.append(file)
            onProgress(index + 1, Double(index + 1) / total)
        }
        return files
    }
}
