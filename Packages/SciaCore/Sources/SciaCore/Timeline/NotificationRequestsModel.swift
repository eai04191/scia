import Foundation
import os

/// 保留中の通知リクエスト一覧の読み込みと、受け入れ・無視のAPI通信を担当し、結果を画面（`TimelineDisplay`）へ通知する。仕様はdocs/notification-filter.mdにある。
///
/// ストリームがないため購読せず、画面を開いたときとpull to refresh時に読み込む。
@MainActor
public final class NotificationRequestsModel {
    /// 1回に読む件数。APIの上限は80件。
    private static let pageSize = 40

    /// 結果を通知する画面。
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    private let loader: PagedListLoader
    private var presenter: TimelinePresenter { loader.presenter }
    /// 受け入れまたは無視に失敗したときに呼ぶ。エラーの伝え方は呼び出し元が決める。
    public var onFailure: (NotificationRequestDecision, ErrorPresentation) -> Void = { _, _ in }
    /// 受け入れまたは無視が完了したときに呼ぶ。
    var onAnswered: (NotificationRequestDecision) -> Void = { _ in }
    /// サーバーから返された順。
    public private(set) var requests: [NotificationRequest] = []
    private(set) var reachedEnd = false
    private var nextMaxID: String?
    /// 回答を送信中のリクエストID。重複送信を防ぐ。
    private var answeringIDs: Set<String> = []
    /// 回答済みのリクエストID。回答前に送信した読み込みのレスポンスに含まれていても、一覧に戻さない。
    private var answeredIDs: Set<String> = []
    private let client: MastodonClient
    /// 読み込みの所有者。このモデルが解放されたときにも止まる。
    private let tasks: TaskScope
    /// 受け入れと無視を送る処理の所有者。トークンが無効と分かって読み込みを止めても閉じず、送れなかったことを伝える。
    private let sending: TaskScope
    private let logger = SciaLog.logger(category: "notificationRequests")
    /// 実行中のタスク数。停止後に処理が走らないことをテストで確認するために使う。
    var runningTaskCount: Int { tasks.runningCount + sending.runningCount }

    /// `session`の部品で作り、`session`に登録する。電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から受け取る。
    /// - Parameters:
    ///   - policy: 受け入れか無視が済んだら、保留している人数を再読み込みする。
    ///   - notifications: 通知のタブの一覧。受け入れたら、サーバーが取り込み終えるのを待って再読み込みする。
    public convenience init(policy: NotificationPolicyModel, notifications: NotificationsModel, session: AccountSession) {
        self.init(client: session.client, tasks: session.tasks)
        onAnswered = { [weak policy, weak notifications] decision in
            policy?.requestsDidChange()
            if decision == .accept {
                notifications?.didAcceptRequest()
            }
        }
        session.register(self)
    }

    /// - Parameter tasks: このモデルが始める処理の、親の所有者。
    init(client: MastodonClient, tasks: TaskScope) {
        self.client = client
        self.tasks = tasks.child()
        sending = tasks.child()
        loader = PagedListLoader(name: "notificationRequests", logger: logger, tasks: self.tasks)
        loader.list = self
    }

    public func startIfNeeded() {
        loader.startIfNeeded()
    }

    /// pull to refreshしたときに、先頭ページから再読み込みして置き換える。続きを読んでいる途中なら、手元の続きは残す。取得に失敗した場合は前のリストをそのまま残す。
    public func refresh() async -> ActionFailure? {
        await loader.refresh(showsLoading: requests.isEmpty)
    }

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。
    public func approachEnd() {
        loader.approachEnd()
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        loader.retry()
    }

    /// 同じカーソルを返し続けるサーバーで同じページを無限ループしないよう、次ページの位置が進まなければ終端とみなす。
    private func apply(_ page: NotificationRequestPage, after maxID: String?) {
        var seen = Set(requests.map(\.id)).union(answeredIDs)
        requests += page.requests.filter { seen.insert($0.id).inserted }
        nextMaxID = page.nextMaxID
        reachedEnd = page.nextMaxID == nil || page.nextMaxID == maxID || page.requests.isEmpty
    }

    // MARK: - 回答

    /// 受け入れまたは無視を送信する。確認なしで即座に送信し、完了後に行を削除する。完了したかは`isAnswered(_:)`で確認できる。
    /// 送信中のリクエストに対しては重複送信せずnilを返す。
    @discardableResult
    public func answer(_ request: NotificationRequest, _ decision: NotificationRequestDecision) -> Task<Void, Never>? {
        guard !answeringIDs.contains(request.id), !answeredIDs.contains(request.id) else { return nil }
        logger.info("notificationRequests answer start decision=\(String(describing: decision), privacy: .public)")
        // 送り終える前に画面を閉じても、最後まで送るよう、送り終えるまでモデルを手放さない。
        let task = sending.run(.action) { [self] in
            defer { answeringIDs.remove(request.id) }
            do {
                try await client.answerNotificationRequest(request.id, decision)
            } catch let error as MastodonAPIError where error.statusCode == 404 {
                // すでに存在しない（他端末で処理済み等）。保留リストからなくなる点は同じなので、成功時と同様に削除する。
                logger.info("notificationRequests answer found nothing")
            } catch {
                guard !sending.isClosed, !(error is CancellationError) else { return }
                logger.error("notificationRequests answer failed: \(SciaLog.describe(error), privacy: .public)")
                onFailure(decision, ErrorPresentation(error))
                return
            }
            guard !sending.isClosed else { return }
            logger.info("notificationRequests answer done")
            answeredIDs.insert(request.id)
            requests.removeAll { $0.id == request.id }
            // ユーザー操作で消える行のため、閉じるアニメーション付きで削除する。
            show(cause: .userAction, footer: nil)
            onAnswered(decision)
        }
        if task != nil {
            answeringIDs.insert(request.id)
        }
        return task
    }

    /// 受け入れまたは無視済みのリクエストかどうか。
    public func isAnswered(_ id: NotificationRequest.ID) -> Bool {
        answeredIDs.contains(id)
    }

}

extension NotificationRequestsModel: PagedList {
    var count: Int { requests.count }

    func loadFirstPage() async throws {
        replace(with: try await client.notificationRequests(maxID: nil, limit: Self.pageSize))
    }

    func loadNewest(keepingRows: Bool) async throws -> NewestChange {
        let page = try await client.notificationRequests(maxID: nil, limit: Self.pageSize)
        let join = keepingRows ? HeadPageJoin.of(page.requests.map(\.id), before: requests.map(\.id)) { presenter.isShowingTop } : .replacing
        switch join {
        case .following(let start):
            let rest = requests[start...], position = (nextMaxID, reachedEnd)
            replace(with: page)
            requests += rest
            (nextMaxID, reachedEnd) = position
        case .replacing:
            replace(with: page)
            return .replaced
        case .keeping:
            break
        }
        return .merged
    }

    private func replace(with page: NotificationRequestPage) {
        requests = []
        apply(page, after: nil)
    }

    func loadOlderPage() async throws {
        guard !reachedEnd, let maxID = nextMaxID else { return }
        apply(try await client.notificationRequests(maxID: maxID, limit: Self.pageSize), after: maxID)
    }

    func show(cause: TimelineChangeCause, footer: TimelineFooterState?) {
        presenter.show(requests.map(TimelineEntry.notificationRequest), cause: cause, footer: footer)
    }
}

extension NotificationRequestsModel: TimelineModel {}

extension NotificationRequestsModel: SessionList {
    public func recover() {
        loader.recover(onlyTemporary: true)
    }

    public func stopUntilLogin(as account: RequestAccount) {
        loader.stopUntilLogin(as: account)
    }
}

/// 保留中の通知リクエスト対象ユーザー1人分の通知タイムライン。通知タブと同じグルーピング方式で、保留外の通知も含めて表示する。仕様はdocs/notification-filter.mdにある。
/// ストリーミング、既読位置、未読数は持たない。
@MainActor
public final class AccountNotificationsModel {
    private static let pageSize = 40

    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    private let loader: PagedListLoader
    private var presenter: TimelinePresenter { loader.presenter }
    public let filtering: StatusFiltering?
    private let store: NotificationStore
    /// この一覧が始めた処理の所有者。このモデルが解放されたときにも止まる。
    private let tasks: TaskScope
    private let logger = SciaLog.logger(category: "accountNotifications")
    var runningTaskCount: Int { tasks.runningCount }

    /// `session`の部品で作り、`session`に登録する。電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から、
    /// 削除、編集、ミュート、ブロックなどの変化を`session.statuses`から受け取る。
    public convenience init(accountID: String, session: AccountSession) {
        self.init(accountID: accountID, client: session.client, tasks: session.tasks)
        session.register(self)
        session.statuses.register(self)
    }

    /// - Parameter tasks: このモデルが始める処理の、親の所有者。
    init(accountID: String, client: MastodonClient, tasks: TaskScope) {
        let filtering = StatusFiltering(context: .notifications, myAccountID: client.credential.accountID)
        self.filtering = filtering
        store = NotificationStore(pageSize: Self.pageSize, filtering: filtering) { query in
            try await client.notifications(query, from: accountID)
        }
        self.tasks = tasks.child()
        loader = PagedListLoader(name: "accountNotifications", logger: logger, tasks: self.tasks)
        loader.list = self
    }

    public func startIfNeeded() {
        loader.startIfNeeded()
    }

    /// pull to refreshしたときに、最新ページから再読み込みして置き換える。続きを読んでいる途中なら、手元の続きは残す。取得に失敗した場合は前の通知リストをそのまま残す。
    public func refresh() async -> ActionFailure? {
        await loader.refresh(showsLoading: store.isEmpty)
    }

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。
    public func approachEnd() {
        loader.approachEnd()
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        loader.retry()
    }

    private func show(cause: TimelineChangeCause) {
        show(cause: cause, footer: nil)
    }

    /// 投稿への操作（お気に入り等）の結果を、表示中の通知に含まれる投稿に反映する。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard store.updateStatus(id, transform) else { return }
        show(cause: .background)
    }

    /// 削除された投稿に関する通知を除外する。
    public func removeStatus(_ id: Status.ID) {
        guard store.removeStatus(id) else { return }
        show(cause: .userAction)
    }

    /// ミュートしたハッシュタグ付きの投稿の通知を除外する。通知タイムラインと同様に、解除しても再読み込みするまで復元しない。
    public func setTag(_ name: String, excluded: Bool) {
        guard excluded else {
            store.includeTag(name)
            return
        }
        guard store.excludeTag(name) else { return }
        show(cause: .userAction)
    }

    /// 通知を非表示にするミュート、またはブロックした相手からの通知を除外する。通知タイムラインと同様に、解除しても再読み込みするまで復元しない。
    public func setAccount(_ relationship: Relationship) {
        guard relationship.hidesNotifications else {
            store.includeAccount(relationship.id)
            return
        }
        guard store.excludeAccount(relationship.id) else { return }
        show(cause: .userAction)
    }

    /// 処理済みのフォローリクエスト通知と、同一ユーザーからの他のフォローリクエスト通知を除外する。
    public func removeFollowRequests(answering request: MastodonNotification) {
        guard store.removeFollowRequests(answering: request) else { return }
        show(cause: .userAction)
    }

    /// 通知メニューから削除された通知を除外する。
    public func removeNotification(_ notification: MastodonNotification) {
        guard store.removeNotification(notification.id, groupKey: notification.groupKey) else { return }
        show(cause: .userAction)
    }
}

extension AccountNotificationsModel: PagedList {
    var count: Int { store.entries.count }

    var reachedEnd: Bool { store.reachedEnd }

    func loadFirstPage() async throws {
        _ = try await store.loadInitial()
    }

    func loadNewest(keepingRows: Bool) async throws -> NewestChange {
        guard keepingRows else {
            try await loadFirstPage()
            return .replaced
        }
        return try await store.loadNewestPage { presenter.isShowingTop }
    }

    func loadOlderPage() async throws {
        _ = try await store.loadOlder()
    }

    func show(cause: TimelineChangeCause, footer: TimelineFooterState?) {
        presenter.show(store.entries, cause: cause, footer: footer)
    }
}

extension AccountNotificationsModel: SessionStatusList {}

extension AccountNotificationsModel: TimelineModel {}

extension AccountNotificationsModel: SessionList {
    public func recover() {
        loader.recover(onlyTemporary: true)
    }

    public func stopUntilLogin(as account: RequestAccount) {
        loader.stopUntilLogin(as: account)
    }
}
