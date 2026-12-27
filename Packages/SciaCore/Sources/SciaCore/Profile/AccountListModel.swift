import Foundation
public import Observation
import os

/// 人のリスト（投稿に反応した人、フォロー、フォロワー、紹介しているユーザー、リストのメンバー、ミュート、ブロック）の読み込みを受け持ち、結果を画面（`TimelineDisplay`）へ渡す。
/// 決まりはdocs/account-list.mdにある。
///
/// - ミュートとブロックのリストからは、どの画面で解除しても、解除した人の行を除く（docs/moderation-lists.md）。解除を送るのは`ServerActions.change(_:of:as:)`で、行のスワイプから送るときの変更は`AccountListKind.removalChange`
/// - リストのメンバーは、`changeMember(_:adds:)`で足したり外したりする。足す人は`ListMemberSearchModel`で探す（docs/lists.mdの「メンバー」）
@MainActor
@Observable
public final class AccountListModel {
    /// 1回に読む人数。APIの上限は80人。
    private static let pageSize = 40

    public let kind: AccountListKind
    /// 並びと状態を渡す画面。
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    /// 最初のページを読めたか。リストのメンバーの画面では、読めるまで足す人を探せないようにする。先に開くと、もう入っている人を入っていないと見せ、選択したときに重ねて足してしまうため。
    public private(set) var isLoaded = false {
        didSet {
            guard isLoaded != oldValue else { return }
            onLoadedChange?(isLoaded)
        }
    }
    @ObservationIgnored public var onLoadedChange: ((Bool) -> Void)?
    /// リストのメンバーを足せなかったか、外せなかったときに呼ぶ。
    @ObservationIgnored public var onMemberFailure: ((ListMembershipModel.Operation, ErrorPresentation) -> Void)?
    /// 並んでいる人のID。
    private(set) var accountIDs: Set<String> = []
    /// リストに足すか外すのを送っている途中の人のID。
    private(set) var changingAccountIDs: Set<String> = []

    private let store: AccountListStore
    private let loader: PagedListLoader
    private var presenter: TimelinePresenter { loader.presenter }
    private let client: MastodonClient
    /// 読み込みの所有者。このモデルが解放されたときにも止まる。
    private let tasks: TaskScope
    /// メンバーの変更を送る処理の所有者。トークンが無効と分かって読み込みを止めても閉じず、送れなかったことを伝える。
    private let sending: TaskScope
    private let logger = SciaLog.logger(category: "accountList")

    /// `session`の部品で作り、`session`に登録する。電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から受け取る。
    public convenience init(kind: AccountListKind, session: AccountSession) {
        self.init(kind: kind, client: session.client, tasks: session.tasks) {
            try await session.loadedCapabilities().emojiReactions ?? .fedibird
        }
        session.register(self)
        session.relationships.addListener(owner: self) { [weak self] event in
            guard case .settled(let relationship, let byUser) = event else { return }
            self?.removeIfUnlisted(relationship, byUser: byUser)
        }
    }

    /// - Parameters:
    ///   - tasks: このモデルが始める処理の、親の所有者。
    ///   - emojiReactionStyle: リアクションした人を読むときの、サーバーのAPIの形。読むたびに呼ぶ。URLから直接開いたときは、作る時点ではサーバーの機能がまだ読めていないため。ほかのリストでは呼ばず、待たせない。
    init(kind: AccountListKind, client: MastodonClient, tasks: TaskScope, emojiReactionStyle: @escaping @MainActor @Sendable () async throws -> EmojiReactionStyle) {
        self.kind = kind
        self.client = client
        self.tasks = tasks.child()
        sending = tasks.child()
        loader = PagedListLoader(name: "accountList", logger: logger, tasks: self.tasks)
        // リストのメンバーは、足す人を探す画面でもう入っている人を見分けられるよう、全員を一度に読む（`limit=0`）。
        let limit = if case .listMembers = kind { 0 } else { Self.pageSize }
        store = AccountListStore(kind: kind) { maxID in
            guard case .emojiReactionedBy = kind else { return try await client.accounts(in: kind, maxID: maxID, limit: limit) }
            return try await client.accounts(in: kind, maxID: maxID, limit: limit, emojiReactionStyle: emojiReactionStyle())
        }
        loader.list = self
    }

    /// 関係が変わって、もうこのリストに入らない人の行を除く。使う人の操作（スワイプかユーザーのメニュー）なら閉じる動きで消し、期限を付けたミュートが明けたときは見ている位置を動かさない。
    /// まだ並べていない人も、読んでいる途中の応答に入っていれば除けるよう、ストアには伝える。
    private func removeIfUnlisted(_ relationship: Relationship, byUser: Bool) {
        guard kind.contains(relationship) == false else { return }
        let isListed = store.accounts.contains { $0.id == relationship.id }
        store.remove(accountID: relationship.id)
        guard isListed else { return }
        showChange(cause: byUser ? .userAction : .background)
        logger.info("accountList removed by relation change")
    }

    /// メンバーをリストに足すか、外す。サーバーが受け付けたら、足した人は先頭に入れ、外した人の行は閉じる動きで消す。失敗したら並びを変えず、`onMemberFailure`に伝える。
    /// その人の前の変更を送っている途中なら、何もしない。
    public func changeMember(_ account: Account, adds: Bool) {
        guard case .listMembers(let listID) = kind, changingAccountIDs.insert(account.id).inserted else { return }
        // 送り終える前に画面を閉じても、選択した変更は最後まで送るよう、送り終えるまでモデルを手放さない。
        sending.run(.action) { [self] in
            defer { changingAccountIDs.remove(account.id) }
            do {
                if adds {
                    try await client.addAccounts([account.id], toList: listID)
                    store.prepend(account)
                    showChange(cause: .background)
                } else {
                    try await client.removeAccounts([account.id], fromList: listID)
                    store.remove(accountID: account.id)
                    showChange(cause: .userAction)
                }
                logger.info("accountList member \(adds ? "added" : "removed", privacy: .public) list=\(listID, privacy: .public)")
            } catch {
                guard !(error is CancellationError) else { return }
                logger.error("accountList member change failed: \(SciaLog.describe(error), privacy: .public)")
                onMemberFailure?(adds ? .add : .remove, ErrorPresentation(error))
            }
        }
    }

    private func showChange(cause: TimelineChangeCause) {
        show(cause: cause, footer: presenter.footerKeepingOlderLoad(.loaded(reachedEnd: store.reachedEnd)))
    }
}

/// 人のリストは新しい人が先頭に並ぶとは限らず、先頭に足せないので、最新を読むときも先頭のページで置き換える。続きを読んでいる途中に頼まれたときだけ、手元の続きの人を残す。
extension AccountListModel: PagedList {
    var count: Int { store.accounts.count }

    var reachedEnd: Bool { store.reachedEnd }

    func loadFirstPage() async throws {
        _ = try await store.loadInitial()
    }

    func loadNewest(keepingRows: Bool) async throws -> NewestChange {
        guard !keepingRows else { return try await store.loadNewest { presenter.isShowingTop } }
        try await loadFirstPage()
        return .replaced
    }

    func loadOlderPage() async throws {
        _ = try await store.loadOlder()
    }

    /// 最初のページを読めてから呼ばれる。
    func show(cause: TimelineChangeCause, footer: TimelineFooterState?) {
        presenter.show(store.accounts.map(TimelineEntry.account), cause: cause, footer: footer)
        accountIDs = Set(store.accounts.map(\.id))
        isLoaded = true
    }
}

extension AccountListModel: TimelineModel {
    public func startIfNeeded() {
        loader.startIfNeeded()
    }

    public func refresh() async -> ActionFailure? {
        await loader.refresh()
    }

    public func retry() {
        loader.retry()
    }

    public func approachEnd() {
        loader.approachEnd()
    }
}

extension AccountListModel: SessionList {
    public func recover() {
        loader.recover(onlyTemporary: true)
    }

    public func stopUntilLogin(as account: RequestAccount) {
        loader.stopUntilLogin(as: account)
    }
}
