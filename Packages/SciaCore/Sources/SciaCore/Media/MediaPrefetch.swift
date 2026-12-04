public import Foundation

/// ビューアで開く画像のプリフェッチ（docs/image-loading.mdの「ビューアで開く画像のプリフェッチ」）。
public enum MediaPrefetch {
    /// ビューアで画像を開いたときに読む元の画像のURL。自分のサーバーが持っていなければ、他のサーバーの元の画像を読む。
    public static func viewerImageURL(of attachment: MediaAttachment) -> URL? {
        attachment.url ?? attachment.remoteUrl
    }

    /// プリフェッチする1枚。
    public struct Item: Hashable, Sendable {
        public let url: URL
        /// 自分のサーバーにない画像を何も聞かずに元のサーバーから開くときの、読み込みを打ち切る大きさ。ビューアと同じ大きさで打ち切る。
        public let readLimit: Int?
    }

    /// プリフェッチする画像を、並んでいる順に重複なく並べる。画像以外の種類は、ビューアが開いてから少しずつ読み込むため含めない。
    /// 自分のサーバーにない添付ファイルは、読めた先を記録していればその先で読む（docs/unfetched-media.md）。
    /// - Parameter asksOrigin: 設定の「投稿元から自動で読み込む」。オフなら、自分のサーバーの`url`がない画像を他のサーバーから読まない。
    @MainActor
    public static func items(of attachments: some Sequence<MediaAttachment>, memory: UnfetchedMediaMemory, asksOrigin: Bool) -> [Item] {
        var seen: Set<URL> = []
        return attachments.compactMap { attachment -> Item? in
            let resolved = memory.resolving(attachment, asksOrigin: asksOrigin)
            guard resolved.type == .image, let url = resolved.url ?? (asksOrigin ? resolved.remoteUrl : nil), seen.insert(url).inserted else { return nil }
            return Item(url: url, readLimit: memory.readLimit(for: attachment, asksOrigin: asksOrigin))
        }
    }
}

/// プリフェッチ対象やタイムラインに表示された添付ファイルの問い合わせを、並べた順に1つずつ読み込む。並びを差し替えると、並びから外れたものの読み込みを停止し、残りを先頭から読み込む。
/// まとめて読み込むと、サーバーの制限（Mastodonの`/media_proxy`はIPごと）に当たり、タイムラインに描画する画像まで止まってしまうため、同時には1つしか読み込まない。
/// 読み込み処理は所有者（`TaskScope`）で開始し、所有者を閉じたら読み込み中のものも残りも読み込まない。
@MainActor
public final class PrefetchQueue<Item: Hashable & Sendable> {
    private let scope: TaskScope
    private let purpose: RequestPurpose
    private let load: @MainActor (Item) async -> Void
    private var pending: [Item] = []
    private var current: (item: Item, token: Int, task: Task<Void, Never>)?
    private var nextToken = 0

    /// - Parameters:
    ///   - scope: 読み込み処理の所有者。ログアウトしたら閉じ、そのアカウントで見た画像を読み込まないようにする。
    ///   - purpose: 読み込み処理の通信目的。
    ///   - load: 1つを読み込む。`purpose`を指定して呼ぶ。キャンセルされたら読み込みを中止して戻る。読み込めなくてもエラーを投げずに戻る。
    public init(scope: TaskScope, purpose: RequestPurpose, load: @escaping @MainActor (Item) async -> Void) {
        self.scope = scope
        self.purpose = purpose
        self.load = load
        // 開始前に閉じたタスクは中身を実行せず、読み込み完了を通知しないため、閉じたときに空にする。
        scope.onClose { [weak self] in
            self?.current = nil
            self?.pending = []
        }
    }

    /// 読み込み中のものがあるか。停止後に何も残っていないことをテストで確認するのに使う。
    public var isLoading: Bool { current != nil }

    /// 読み込みリストを差し替える。読み込み中のものが新しい並びにあれば、止めずに読み終えてから残りを読み込む。
    public func replace(with items: [Item]) {
        if let current, !items.contains(current.item) {
            current.task.cancel()
            self.current = nil
        }
        pending = items.filter { $0 != current?.item }
        startNext()
    }

    private func startNext() {
        guard current == nil, !pending.isEmpty else { return }
        let item = pending.removeFirst()
        let token = nextToken
        nextToken += 1
        let load = load
        guard let task = scope.run(purpose, { [weak self] in
            await load(item)
            self?.finish(token)
        }) else {
            pending = []
            return
        }
        current = (item, token, task)
    }

    /// キャンセル後に完了した古い処理が、差し替えたあとの読み込みを完了扱いにしないよう、開始時のトークン番号で判定する。
    private func finish(_ token: Int) {
        guard current?.token == token else { return }
        current = nil
        startNext()
    }
}
