import Foundation
@testable import SciaCore
import SciaTesting
import Testing

/// フォローリクエストの承認と却下、通知の削除と、済んだ通知をセッションの一覧から除くこと。決まりはdocs/menus.mdにある。
@MainActor
struct NotificationActionsTests {
    /// 除くよう伝えられた通知を記録する一覧。
    private final class RecordingList: SessionStatusList {
        private(set) var removed: [MastodonNotification.ID] = []
        private(set) var answered: [MastodonNotification.ID] = []

        func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {}
        func removeStatus(_ id: Status.ID) {}
        func removeNotification(_ notification: MastodonNotification) { removed.append(notification.id) }
        func removeFollowRequests(answering request: MastodonNotification) { answered.append(request.id) }
    }

    /// 送られたものを記録し、届いたときの`gate`が開くまで応答を返さないサーバー。
    @MainActor
    private final class Server {
        private(set) var sent: [String] = []
        var gate = Gate(isOpen: true)
        var failure: (any Error)?

        func respond(to request: String) async throws {
            sent.append(request)
            try await gate.wait()
            if let failure { throw failure }
        }
    }

    private struct Opened {
        let actions: NotificationActions
        let relationships: AccountRelationships
        let lists: [RecordingList]
        let server: Server
        let tasks: TaskScope
    }

    private func open() -> Opened {
        let server = Server()
        let tasks = TaskScope()
        let statuses = SessionStatuses()
        let lists = [RecordingList(), RecordingList()]
        lists.forEach(statuses.register)
        let relationships = AccountRelationships(api: RelationshipServer().api, tasks: TaskScope())
        let actions = NotificationActions(
            api: NotificationActions.API(answer: { decision, accountID in
                try await server.respond(to: "\(decision) \(accountID)")
                return Relationship(id: accountID, followedBy: decision == .authorize)
            }, dismiss: { try await server.respond(to: "dismiss \($0)") }),
            relationships: relationships, statuses: statuses, tasks: tasks
        )
        return Opened(actions: actions, relationships: relationships, lists: lists, server: server, tasks: tasks)
    }

    private func followRequest(_ id: String = "93", from accountID: String = "3") -> MastodonNotification {
        MastodonNotification(id: id, type: .followRequest, createdAt: Date(timeIntervalSince1970: 0), account: Account(id: accountID, username: "carol", acct: "carol", displayName: "Carol", avatar: nil))
    }

    /// 済んだら、登録したどの一覧からも除き、変わった関係を、開いているその人のプロフィールに伝える。
    @Test(arguments: [FollowRequestDecision.authorize, .reject])
    func answeringUpdatesListsAndRelationship(decision: FollowRequestDecision) async throws {
        let opened = open()

        #expect(try await opened.actions.answer(decision, to: followRequest()))

        #expect(opened.server.sent == ["\(decision) 3"])
        #expect(opened.lists.map(\.answered) == [["93"], ["93"]])
        #expect(opened.relationships["3"]?.followedBy == (decision == .authorize))
    }

    /// 応答を待つ間に答え直しても、先に選んだほうだけを送る。ほかの人のリクエストには答えられる。
    @Test func firstAnswerWins() async throws {
        let opened = open()
        let gate = Gate()
        opened.server.gate = gate

        let first = Task { try await opened.actions.answer(.authorize, to: followRequest()) }
        try await waitUntil { gate.waiterCount >= 1 }
        opened.server.gate = Gate(isOpen: true)
        #expect(try await opened.actions.answer(.reject, to: followRequest()) == false)
        // 同じ人からの、別の通知。
        #expect(try await opened.actions.answer(.reject, to: followRequest("94")) == false)
        #expect(try await opened.actions.answer(.reject, to: followRequest("95", from: "4")))
        gate.open()

        #expect(try await first.value)
        #expect(opened.server.sent == ["authorize 3", "reject 4"])
        #expect(opened.relationships["3"]?.followedBy == true)
    }

    /// 通知の削除も、応答を待つ間は重ねて送らない。
    @Test func dismissesOnce() async throws {
        let opened = open()
        let gate = Gate()
        opened.server.gate = gate
        let notification = followRequest()

        let first = Task { try await opened.actions.dismiss(notification) }
        try await waitUntil { gate.waiterCount >= 1 }
        opened.server.gate = Gate(isOpen: true)
        #expect(try await opened.actions.dismiss(notification) == false)
        gate.open()

        #expect(try await first.value)
        #expect(opened.server.sent == ["dismiss \(notification.groupKey)"])
        #expect(opened.lists.map(\.removed) == [["93"], ["93"]])
    }

    enum Operation: CaseIterable, Sendable {
        case answer, dismiss
    }

    private func run(_ operation: Operation, in opened: Opened) async throws {
        switch operation {
        case .answer: try await opened.actions.answer(.authorize, to: followRequest())
        case .dismiss: try await opened.actions.dismiss(followRequest())
        }
    }

    private func removed(_ operation: Operation, in opened: Opened) -> [[MastodonNotification.ID]] {
        opened.lists.map { operation == .answer ? $0.answered : $0.removed }
    }

    /// 404はもう片づいているということなので、失敗にせずに除く。関係は応答にないので変えない。
    @Test(arguments: Operation.allCases)
    func notFoundCountsAsSettled(operation: Operation) async throws {
        let opened = open()
        opened.server.failure = MastodonAPIError(statusCode: 404, message: "Record not found")

        try await run(operation, in: opened)

        #expect(removed(operation, in: opened) == [["93"], ["93"]])
        #expect(opened.relationships["3"] == nil)
    }

    /// 送れなかったら、一覧に残して失敗を渡す。もう一度選択すれば送れる。
    @Test(arguments: Operation.allCases)
    func failureKeepsNotification(operation: Operation) async throws {
        let opened = open()
        opened.server.failure = MastodonAPIError(statusCode: 500, message: "")

        await #expect(throws: MastodonAPIError.self) { try await run(operation, in: opened) }
        #expect(removed(operation, in: opened) == [[], []])

        opened.server.failure = nil
        try await run(operation, in: opened)
        #expect(removed(operation, in: opened) == [["93"], ["93"]])
    }

    /// 応答を待つ間にセッションを閉じたら、一覧に触れず、取り消しとして終わる。閉じたあとは送らない。
    @Test(arguments: Operation.allCases)
    func closedScopeStops(operation: Operation) async throws {
        let opened = open()
        let gate = Gate()
        opened.server.gate = gate

        let sending = Task { try await run(operation, in: opened) }
        try await waitUntil { gate.waiterCount >= 1 }
        opened.tasks.close()

        await #expect(throws: CancellationError.self) { try await sending.value }
        await #expect(throws: CancellationError.self) { try await run(operation, in: opened) }
        #expect(opened.server.sent.count == 1)
        #expect(removed(operation, in: opened) == [[], []])
    }
}
