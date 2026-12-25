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
    private let presenter = TimelinePresenter()
    /// 受け入れまたは無視に失敗したときに呼ぶ。エラーの伝え方は呼び出し元が決める。
    public var onFailure: (NotificationRequestDecision, ErrorPresentation) -> Void = { _, _ in }
    /// 受け入れまたは無視が完了したときに呼ぶ。保留人数の再読み込みと、受け入れた通知の取り込み待ちに使う。
    public var onAnswered: (NotificationRequestDecision) -> Void = { _ in }
    /// サーバーから返された順。
    public private(set) var requests: [NotificationRequest] = []
    private var reachedEnd = false
    /// 先頭のページを読んでいる途中か。続きを読んでいる途中かは`presenter`が持つ。
    private var isLoadingFirstPage = false
    private var nextMaxID: String?
    /// 回答を送信中のリクエストID。重複送信を防ぐ。
    private var answeringIDs: Set<String> = []
    /// 回答済みのリクエストID。回答前に送信した読み込みのレスポンスに含まれていても、一覧に戻さない。
    private var answeredIDs: Set<String> = []
    private let client: MastodonClient
    /// この一覧で開始したタスクのスコープ。セッションの`TaskScope`の子であり、セッション終了時にも閉じる。
    private let tasks: TaskScope
    private let loads: LoadQueue
    private let logger = SciaLog.logger(category: "notificationRequests")
    /// 実行中のタスク数。停止後に処理が走らないことをテストで確認するために使う。
    public var runningTaskCount: Int { tasks.runningCount }

    public init(client: MastodonClient, tasks: TaskScope) {
        self.client = client
        self.tasks = tasks
        loads = LoadQueue(tasks: tasks)
    }

    /// - Parameter purpose: ユーザーが画面を開いたときや再試行を選択したときは`.action`。
    @discardableResult
    public func start(purpose: RequestPurpose) -> Task<Void, Never>? {
        presenter.setContentState(.loading)
        return loads.add(purpose) { [weak self] in
            guard let self else { return }
            do {
                guard try await loadFirstPage() else { return }
                presenter.setContentState(.loaded)
            } catch {
                handle(error, during: "loadInitial") { self.presenter.setContentState(.failed($0)) }
            }
        }
    }

    /// pull to refreshしたときに、先頭ページから再読み込みして置き換える。取得に失敗した場合は前のリストをそのまま残す。
    public func refresh() async {
        if requests.isEmpty {
            await start(purpose: .action)?.value
            return
        }
        await loads.add(.action) { [weak self] in
            guard let self else { return }
            do {
                _ = try await loadFirstPage()
            } catch {
                handle(error, during: "refresh") { _ in }
            }
        }?.value
    }

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。
    public func approachEnd() {
        loadOlder(purpose: .display)
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        if requests.isEmpty {
            start(purpose: .action)
        } else {
            loadOlder(purpose: .action)
        }
    }

    /// 先頭ページで置き換える。停止後に結果が届いた場合は、置き換えずfalseを返す。
    private func loadFirstPage() async throws -> Bool {
        let page = try await fetchFirstPage()
        guard !tasks.isClosed else { return false }
        requests = []
        apply(page, after: nil)
        logger.info("notificationRequests load done count=\(self.requests.count, privacy: .public)")
        return true
    }

    /// 並びを渡す前に読み込み中の記録を外し、並びを渡された画面が続きを頼み返せるようにする。
    private func fetchFirstPage() async throws -> NotificationRequestPage {
        isLoadingFirstPage = true
        defer { isLoadingFirstPage = false }
        return try await client.notificationRequests(maxID: nil, limit: Self.pageSize)
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !isLoadingFirstPage, !presenter.isLoadingOlder, !reachedEnd, !requests.isEmpty else { return }
        presenter.requestOlder()
        loads.add(purpose) { [weak self] in
            guard let self else { return }
            do {
                let older = try await presenter.loadRequestedOlder { try await self.fetchOlderPage() }
                guard !tasks.isClosed else { return }
                guard let older else {
                    presenter.setFooterState(.loaded(reachedEnd: reachedEnd))
                    return
                }
                apply(older.page, after: older.maxID)
            } catch {
                handle(error, during: "loadOlder") { self.presenter.setFooterState(.failed($0)) }
            }
        }
    }

    /// 続きを読む。順番を待つ間に先頭から置き換えて続きがなくなっていれば、読まずにnilを返す。
    private func fetchOlderPage() async throws -> (page: NotificationRequestPage, maxID: String)? {
        guard !reachedEnd, let maxID = nextMaxID else { return nil }
        return (try await client.notificationRequests(maxID: maxID, limit: Self.pageSize), maxID)
    }

    /// 同じカーソルを返し続けるサーバーで同じページを無限ループしないよう、次ページの位置が進まなければ終端とみなす。
    private func apply(_ page: NotificationRequestPage, after maxID: String?) {
        var seen = Set(requests.map(\.id)).union(answeredIDs)
        requests += page.requests.filter { seen.insert($0.id).inserted }
        nextMaxID = page.nextMaxID
        reachedEnd = page.nextMaxID == nil || page.nextMaxID == maxID || page.requests.isEmpty
        // 読み込みによる行の追加はユーザー操作によらない変化のため、アニメーションさせない。
        show(cause: .background, footer: .loaded(reachedEnd: reachedEnd))
    }

    private func show(cause: TimelineChangeCause, footer: TimelineFooterState? = nil) {
        presenter.show(requests.map(TimelineEntry.notificationRequest), cause: cause, footer: footer)
    }

    // MARK: - 回答

    /// 受け入れまたは無視を送信する。確認なしで即座に送信し、完了後に行を削除する。完了したかは`isAnswered(_:)`で確認できる。
    /// 送信中のリクエストに対しては重複送信せずnilを返す。
    @discardableResult
    public func answer(_ request: NotificationRequest, _ decision: NotificationRequestDecision) -> Task<Void, Never>? {
        guard !answeringIDs.contains(request.id), !answeredIDs.contains(request.id) else { return nil }
        logger.info("notificationRequests answer start decision=\(String(describing: decision), privacy: .public)")
        // 送り終える前に画面を閉じても、最後まで送るよう、送り終えるまでモデルを手放さない。
        let task = tasks.run(.action) { [self] in
            defer { answeringIDs.remove(request.id) }
            do {
                try await client.answerNotificationRequest(request.id, decision)
            } catch let error as MastodonAPIError where error.statusCode == 404 {
                // すでに存在しない（他端末で処理済み等）。保留リストからなくなる点は同じなので、成功時と同様に削除する。
                logger.info("notificationRequests answer found nothing")
            } catch {
                handle(error, during: "answer") { self.onFailure(decision, $0) }
                return
            }
            guard !tasks.isClosed else { return }
            logger.info("notificationRequests answer done")
            answeredIDs.insert(request.id)
            requests.removeAll { $0.id == request.id }
            // ユーザー操作で消える行のため、閉じるアニメーション付きで削除する。
            show(cause: .userAction)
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

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled, !tasks.isClosed else { return }
        logger.error("notificationRequests \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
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
    private let presenter = TimelinePresenter()
    public let filtering: StatusFiltering
    private let store: NotificationStore
    private let tasks: TaskScope
    private let loads: LoadQueue
    private let logger = SciaLog.logger(category: "accountNotifications")
    public var runningTaskCount: Int { tasks.runningCount }

    public init(accountID: String, client: MastodonClient, tasks: TaskScope) {
        let filtering = StatusFiltering(context: .notifications, myAccountID: client.credential.accountID)
        self.filtering = filtering
        store = NotificationStore(pageSize: Self.pageSize, filtering: filtering) { query in
            try await client.notifications(query, from: accountID)
        }
        self.tasks = tasks
        loads = LoadQueue(tasks: tasks)
    }

    @discardableResult
    public func start(purpose: RequestPurpose) -> Task<Void, Never>? {
        presenter.setContentState(.loading)
        return loads.add(purpose) { [weak self] in
            guard let self else { return }
            do {
                guard try await loadFirstPage() else { return }
                presenter.setContentState(.loaded)
            } catch {
                handle(error, during: "loadInitial") { self.presenter.setContentState(.failed($0)) }
            }
        }
    }

    /// pull to refreshしたときに、最新ページから再読み込みして置き換える。取得に失敗した場合は前の通知リストをそのまま残す。
    public func refresh() async {
        if store.isEmpty {
            await start(purpose: .action)?.value
            return
        }
        await loads.add(.action) { [weak self] in
            guard let self else { return }
            do {
                _ = try await loadFirstPage()
            } catch {
                handle(error, during: "refresh") { _ in }
            }
        }?.value
    }

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。
    public func approachEnd() {
        loadOlder(purpose: .display)
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        if store.isEmpty {
            start(purpose: .action)
        } else {
            loadOlder(purpose: .action)
        }
    }

    /// 最新ページで置き換える。停止後に結果が届いた場合は、置き換えずfalseを返す。
    private func loadFirstPage() async throws -> Bool {
        guard let notifications = try await store.loadInitial(), !tasks.isClosed else { return false }
        show(cause: .background, footer: .loaded(reachedEnd: store.reachedEnd))
        logger.info("accountNotifications load done count=\(notifications.count, privacy: .public)")
        return true
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !presenter.isLoadingOlder, !store.isLoading, !store.reachedEnd, !store.isEmpty else { return }
        presenter.requestOlder()
        loads.add(purpose) { [weak self] in
            guard let self else { return }
            do {
                // 頼んだあとに行がすべて消えたか、先頭から置き換えたかで続きがなくなっていれば、読まない。末尾は読んだときと同じく替える。
                _ = try await presenter.loadRequestedOlder { try await self.store.loadOlder() }
                guard !tasks.isClosed else { return }
                show(cause: .background, footer: .loaded(reachedEnd: store.reachedEnd))
            } catch {
                handle(error, during: "loadOlder") { self.presenter.setFooterState(.failed($0)) }
            }
        }
    }

    private func show(cause: TimelineChangeCause, footer: TimelineFooterState? = nil) {
        presenter.show(store.entries, cause: cause, footer: footer)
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

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled, !tasks.isClosed else { return }
        logger.error("accountNotifications \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

extension AccountNotificationsModel: SessionStatusList {}
