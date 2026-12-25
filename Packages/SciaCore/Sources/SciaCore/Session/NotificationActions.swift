import os

/// 通知への操作（フォローリクエストの承認と却下、通知の削除）を送る。`AccountSession.notificationActions`に1つある。決まりはdocs/menus.mdの「メニューの単位」にある。
///
/// 済んだら、`SessionStatuses`に登録した通知の一覧から、その通知を除く。承認して変わった相手との関係は、`AccountRelationships`から開いているプロフィールに伝わる。
@MainActor
public final class NotificationActions {
    /// APIの呼び出し処理。テストでは差し替える。
    struct API {
        /// 相手のIDの人からのフォローリクエストに答え、変わったあとの関係を返す。
        var answer: @MainActor (FollowRequestDecision, String) async throws -> Relationship
        /// グループのキーの通知を削除する。
        var dismiss: @MainActor (String) async throws -> Void
    }

    private let api: API
    private let relationships: AccountRelationships
    private let statuses: SessionStatuses
    private let tasks: TaskScope
    private let logger = SciaLog.logger(category: "notificationActions")

    init(api: API, relationships: AccountRelationships, statuses: SessionStatuses, tasks: TaskScope) {
        self.api = api
        self.relationships = relationships
        self.statuses = statuses
        self.tasks = tasks
    }

    /// フォローリクエストに答え、結果を待つ。済んだら、サーバーと同じく、その人からのリクエストの通知を一覧から除く。
    /// 失敗の見出しは`FollowRequestDecision.failureTitle`。
    /// - Returns: 送ったか。同じ人への答えの応答を待っている間は、承認のあとに却下を選んでも、送らずにfalseを返す。
    @discardableResult
    public func answer(_ decision: FollowRequestDecision, to request: MastodonNotification) async throws -> Bool {
        let accountID = request.account.id
        return try await send(key: "followRequest:\(accountID)", name: "follow request \(decision)") { [self] in
            relationships.receive(try await api.answer(decision, accountID))
        } settled: { [statuses] in
            statuses.removeFollowRequests(answering: request)
        }
    }

    /// 通知を削除し、結果を待つ。済んだら一覧から除く。失敗の見出しは`SessionTexts.Failure.dismissNotification`。
    /// - Returns: 送ったか。同じ通知の削除の応答を待っている間は、送らずにfalseを返す。
    @discardableResult
    public func dismiss(_ notification: MastodonNotification) async throws -> Bool {
        try await send(key: "dismiss:\(notification.groupKey)", name: "dismiss notification") { [api] in
            try await api.dismiss(notification.groupKey)
        } settled: { [statuses] in
            statuses.removeNotification(notification)
        }
    }

    /// 404は、承認を待っているリクエストや通知がもうないこと（相手が取り消した、ほかの端末で片づけたなど）なので、済んだものとする。
    private func send(
        key: String,
        name: String,
        _ operation: @escaping @MainActor () async throws -> Void,
        settled: @escaping @MainActor () -> Void
    ) async throws -> Bool {
        let sending = try tasks.startSending(key: key, closedReason: CancellationError()) { [logger] in
            do {
                try await operation()
            } catch let error as MastodonAPIError where error.statusCode == 404 {
                logger.info("\(name, privacy: .public) not found")
            } catch {
                logger.error("\(name, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
                throw error
            }
            settled()
        }
        guard let sending else { return false }
        try await sending.value()
        return true
    }
}

extension NotificationActions {
    convenience init(client: MastodonClient, relationships: AccountRelationships, statuses: SessionStatuses, tasks: TaskScope) {
        self.init(
            api: API(answer: { decision, accountID in
                switch decision {
                case .authorize: try await client.authorizeFollowRequest(from: accountID)
                case .reject: try await client.rejectFollowRequest(from: accountID)
                }
            }, dismiss: { try await client.dismissNotificationGroup($0) }),
            relationships: relationships, statuses: statuses, tasks: tasks
        )
    }
}
