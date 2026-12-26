import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 画面と一緒に手放したモデルは、ストリーミングの購読をやめ、選んだ変更は最後まで送る。
/// `TaskScope`は手放すと閉じて実行中の処理を取り消すので、送る処理がモデルを持っていないと、選んだ変更が失敗も出ずに消える。
@MainActor
@Suite(.serialized, .scratch)
struct ReleasedModelTests {
    private func client(_ transport: RoutedTransport) -> MastodonClient {
        MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport)
    }

    // MARK: - 購読

    /// ストリーミングを購読するモデル。
    enum Subscriber: CaseIterable {
        case timeline, notifications, thread, announcements
    }

    private func startSubscriber(_ subscriber: Subscriber, hub: StreamingHub, tasks: TaskScope) throws -> AnyObject {
        let client = client(RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v1/timelines/home": (200, try TimelineModelFixtures.body([3, 2, 1]))
            case "/api/v2/notifications": (200, Data(#"{"accounts":[],"statuses":[],"notification_groups":[]}"#.utf8))
            case "/api/v1/statuses/3": (200, try TimelineModelFixtures.body(try TimelineModelFixtures.status(3)))
            case "/api/v1/statuses/3/context": (200, Data(#"{"ancestors":[],"descendants":[]}"#.utf8))
            case "/api/v1/announcements": (200, Data("[]".utf8))
            default: (200, Data("{}".utf8))
            }
        })
        switch subscriber {
        case .timeline:
            let model = FeedTimelineModel(
                feed: .home, client: client, streamingHub: hub, tuning: TuningStore(defaults: nil), clock: TestClock(), now: SystemTime.now, tasks: tasks
            )
            model.startIfNeeded()
            return model
        case .notifications:
            let model = NotificationsModel(
                client: client, streamingHub: hub, tuning: TuningStore(defaults: nil), clock: TestClock(), now: SystemTime.now, tasks: tasks
            )
            model.startIfNeeded()
            return model
        case .thread:
            let model = ThreadModel(focus: try TimelineModelFixtures.status(3), client: client, streamingHub: hub, tasks: tasks)
            model.startIfNeeded()
            return model
        case .announcements:
            let model = AnnouncementsModel(operations: .init(client: client), streamingHub: hub, tasks: tasks)
            model.start()
            return model
        }
    }

    @Test(arguments: Subscriber.allCases)
    func releasingTheModelUnsubscribes(_ subscriber: Subscriber) async throws {
        let session = TaskScope()
        let hub = TimelineModelFixtures.hub()
        var model: AnyObject? = try startSubscriber(subscriber, hub: hub, tasks: session.child())
        try await waitUntil { hub.subscriptions == [.user] && session.runningCount == 0 }

        let isReleased = { [weak model] in model == nil }
        model = nil
        try await waitUntil { isReleased() }

        #expect(hub.subscriptions == [])
        #expect(hub.state == .stopped)
    }

    // MARK: - 選んだ変更

    /// 選んだらすぐ送る変更。
    enum Change: CaseIterable {
        case postingDefault, notificationPolicy, savingFilter, deletingFilter, blockingDomain, unblockingDomain, answeringNotificationRequest
        case rescheduling, cancelingSchedule, readingAnnouncement, reactingToAnnouncement, deletingStatus, quotePolicy, revokingQuote, following

        /// 送るはずのリクエスト。
        var request: String {
            switch self {
            case .postingDefault: "PATCH /api/v1/accounts/update_credentials"
            case .notificationPolicy: "PATCH /api/v2/notifications/policy"
            case .savingFilter: "POST /api/v2/filters"
            case .deletingFilter: "DELETE /api/v2/filters/1"
            case .blockingDomain: "POST /api/v1/domain_blocks"
            case .unblockingDomain: "DELETE /api/v1/domain_blocks"
            case .answeringNotificationRequest: "POST /api/v1/notifications/requests/10/accept"
            case .rescheduling: "PUT /api/v1/scheduled_statuses/60"
            case .cancelingSchedule: "DELETE /api/v1/scheduled_statuses/60"
            case .readingAnnouncement: "POST /api/v1/announcements/8/dismiss"
            case .reactingToAnnouncement: "PUT /api/v1/announcements/8/reactions/cat"
            case .deletingStatus: "DELETE /api/v1/statuses/3"
            case .quotePolicy: "PUT /api/v1/statuses/3/interaction_policy"
            case .revokingQuote: "POST /api/v1/statuses/3/quotes/4/revoke"
            case .following: "POST /api/v1/accounts/2/follow"
            }
        }
    }

    /// 変更を受け付けるサーバー。`gate`が閉じている間は変更の応答を待たせ、応答し終えたものだけを記録する。
    private final class Server: Sendable {
        let gate: Gate
        private let answered = Mutex<[String]>([])

        init(isOpen: Bool) {
            gate = Gate(isOpen: isOpen)
        }

        /// 取り消されずに応答した変更。
        var answeredChanges: [String] { answered.withLock { $0 } }

        func respond(to request: URLRequest) async throws -> (Int, Data) {
            let method = request.httpMethod ?? "GET"
            let path = request.url?.path() ?? ""
            if method != "GET" {
                try await gate.wait()
                answered.withLock { $0.append("\(method) \(path)") }
            }
            return (200, try Self.body(method, path))
        }

        private static let schedule = #"{"id":"60","scheduled_at":"2026-12-28T00:00:00.000Z","params":{"text":"予約60"},"media_attachments":[]}"#
        private static let filter = #"{"id":"1","title":"猫","context":["home"],"filter_action":"warn","expires_at":null,"keywords":[],"statuses":[]}"#

        private static func body(_ method: String, _ path: String) throws -> Data {
            switch path {
            case "/api/v2/notifications/policy":
                Data(#"{"for_not_following":"accept","for_not_followers":"accept","for_new_accounts":"accept","for_private_mentions":"filter","for_limited_accounts":"filter","summary":{"pending_requests_count":0,"pending_notifications_count":0}}"#.utf8)
            case "/api/v2/filters": Data((method == "GET" ? "[\(filter)]" : filter).utf8)
            case "/api/v1/domain_blocks": Data((method == "GET" ? #"["example.com"]"# : "{}").utf8)
            case "/api/v1/notifications/requests":
                try JSONSerialization.data(withJSONObject: [[
                    "id": "10", "created_at": "2026-12-01T00:00:00.000Z", "updated_at": "2026-12-01T00:00:00.000Z", "notifications_count": "2",
                    "account": JSONSerialization.jsonObject(with: Data(account.utf8)),
                ]])
            case "/api/v1/scheduled_statuses": Data("[\(schedule)]".utf8)
            case "/api/v1/scheduled_statuses/60": Data(schedule.utf8)
            case "/api/v1/announcements":
                Data(#"[{"id":"8","content":"<p>お知らせ</p>","starts_at":null,"ends_at":null,"all_day":false,"published_at":"2026-12-01T00:00:00.000Z","updated_at":"2026-12-01T00:00:00.000Z","read":false,"mentions":[],"statuses":[],"tags":[],"emojis":[],"reactions":[]}]"#.utf8)
            case "/api/v1/statuses/3", "/api/v1/statuses/3/interaction_policy", "/api/v1/statuses/3/quotes/4/revoke":
                try TimelineModelFixtures.body(try TimelineModelFixtures.status(3))
            default: Data("{}".utf8)
            }
        }

        private static let account = #"{"id":"2","username":"bob","acct":"bob","display_name":"Bob","avatar":"https://example.social/avatars/bob.png","avatar_static":"https://example.social/avatars/bob.png","header":"https://example.social/headers/missing.png","header_static":"https://example.social/headers/missing.png","note":"","url":"https://example.social/@bob","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}"#
    }

    /// 変更を選び、それを送るオブジェクトを返す。返したものを手放すと、画面と一緒に手放したことになる。
    /// - Parameter session: セッションの所有者。オブジェクトより長く持つ。
    private func select(_ change: Change, transport: RoutedTransport, session: TaskScope) async throws -> AnyObject {
        let client = client(transport)
        let tasks = session.child()
        switch change {
        case .postingDefault:
            let initial = ServerPreferences(defaultVisibility: .public, defaultSensitive: false, expandsSpoilers: false, defaultLanguage: "ja", defaultQuotePolicy: .public)
            let model = PostingDefaultsModel(api: .init(load: { initial }, save: { change in
                try await client.updatePostingDefault(change)
                return nil
            }), initial: initial, tasks: tasks)
            model.select(.visibility(.unlisted))
            return model
        case .notificationPolicy:
            let model = NotificationPolicyModel(client: client, tasks: tasks)
            await model.reload(purpose: .action)?.value
            model.select(.filter, for: .newAccounts)
            return model
        case .savingFilter:
            let model = FiltersModel(api: .init(client: client), tasks: tasks)
            var draft = FilterDraft()
            draft.title = "犬"
            draft.contexts = [.home]
            model.save(draft) { _ in }
            return model
        case .deletingFilter:
            let model = FiltersModel(api: .init(client: client), tasks: tasks)
            model.delete("1") { _ in }
            return model
        case .blockingDomain:
            let model = DomainBlocksModel(api: .init(client: client), tasks: tasks)
            model.block("example.com") { _ in }
            return model
        case .unblockingDomain:
            let model = DomainBlocksModel(api: .init(client: client), tasks: tasks)
            model.unblock("example.com") { _ in }
            return model
        case .answeringNotificationRequest:
            let model = NotificationRequestsModel(client: client, tasks: session)
            model.startIfNeeded()
            try await waitUntil { model.runningTaskCount == 0 }
            model.answer(try #require(model.requests.first), .accept)
            return model
        case .rescheduling, .cancelingSchedule:
            let model = ScheduledStatusesModel(client: client, tasks: session, myAccount: { _ in throw CancellationError() })
            let schedule = ScheduledStatus(id: "60", scheduledAt: Date(timeIntervalSince1970: 1_900_000_000), params: ScheduledStatus.Params(text: "予約60"))
            if change == .rescheduling {
                model.reschedule(schedule, to: Date(timeIntervalSince1970: 1_900_100_000))
            } else {
                model.cancel(schedule)
            }
            return model
        case .readingAnnouncement, .reactingToAnnouncement:
            let model = AnnouncementsModel(operations: .init(client: client), streamingHub: nil, tasks: tasks)
            await model.refresh()?.value
            if change == .readingAnnouncement {
                model.didShow("8")
            } else {
                model.addReaction("cat", customEmoji: nil, to: "8")
            }
            return model
        case .deletingStatus: return try send(.delete, on: TimelineModelFixtures.status(3), transport: transport, tasks: tasks)
        case .quotePolicy: return try send(.setQuotePolicy(.nobody), on: TimelineModelFixtures.status(3), transport: transport, tasks: tasks)
        case .revokingQuote:
            let quoting = try TimelineModelFixtures.status(4).replacingQuote(Quote(state: Quote.State.accepted.rawValue, quotedStatusID: "3"))
            return try send(.revokeQuote, on: quoting, transport: transport, tasks: tasks)
        case .following:
            let relationships = AccountRelationships(api: AccountRelationships.API(client: client), tasks: session)
            relationships.receive(Relationship(id: "2"))
            let model = ProfileModel(
                account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil), myAccountID: "1", api: ProfileStore.API(client: client), relationships: relationships,
                settings: AppSettings(defaults: TestScratch.defaults("ReleasedModelTests")), tuning: TuningStore(defaults: nil), clock: TestClock(), readsNewWhileShown: false, tasks: session
            )
            model.toggleFollow()
            return model
        }
    }

    /// メニューで選択した操作を送る。
    private func send(_ action: StatusAction, on status: Status, transport: RoutedTransport, tasks: TaskScope) throws -> ServerActions {
        let session = AccountSession.testing(transport: transport)
        let actions = ServerActions(session: session, interactions: StatusInteractions(operations: .init(client: session.client)) { _, _ in }, tasks: tasks) { _, _ in }
        guard case .send(let step) = actions.step(for: action, on: status, as: .current) else {
            Issue.record("送る操作ではない")
            return actions
        }
        step.send { _ in }
        return actions
    }

    /// 選んだ直後、送り始める前に手放しても、送る。
    @Test(arguments: Change.allCases)
    func changeSelectedJustBeforeReleaseIsSent(_ change: Change) async throws {
        let server = Server(isOpen: true)
        let session = TaskScope()
        var owner: AnyObject? = try await select(change, transport: RoutedTransport(server.respond), session: session)
        withExtendedLifetime(owner) {}
        owner = nil
        try await waitUntil { session.runningCount == 0 }

        #expect(server.answeredChanges == [change.request])
    }

    /// 応答を待っている途中で手放しても、取り消さない。
    @Test(arguments: Change.allCases)
    func changeBeingSentSurvivesRelease(_ change: Change) async throws {
        let server = Server(isOpen: false)
        let session = TaskScope()
        var owner: AnyObject? = try await select(change, transport: RoutedTransport(server.respond), session: session)
        try await waitUntil { server.gate.waiterCount == 1 }
        withExtendedLifetime(owner) {}
        owner = nil
        server.gate.open()
        try await waitUntil { session.runningCount == 0 }

        #expect(server.answeredChanges == [change.request])
    }

    /// 1つ目の応答を待っている間に選んだ2つ目も、手放したあとで順に送る。
    @Test func changeWaitingForThePreviousOneIsSentAfterRelease() async throws {
        let server = Server(isOpen: false)
        let transport = RoutedTransport(server.respond)
        let session = TaskScope()
        var model: NotificationPolicyModel? = NotificationPolicyModel(client: client(transport), tasks: session.child())
        await model?.reload(purpose: .action)?.value
        model?.select(.filter, for: .newAccounts)
        try await waitUntil { server.gate.waiterCount == 1 }
        model?.select(.filter, for: .notFollowing)
        model = nil
        server.gate.open()
        try await waitUntil { session.runningCount == 0 }

        let bodies = transport.requests.filter { $0.httpMethod == "PATCH" }.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
        #expect(bodies == ["for_new_accounts=filter", "for_not_following=filter"])
    }
}
