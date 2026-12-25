import Foundation
@testable import SciaCore
import SciaTesting
import Testing

/// まとめてブーストを続けて始めたとき、失敗したとき、中止したとき。仕様はdocs/batch-actions.mdの「ブースト」にある。
@MainActor
struct BatchReblogTests {
    /// ブーストの付け外しを受けた順に記録するサーバー。
    @MainActor
    private final class Server {
        private(set) var log: [String] = []
        private(set) var visibilities: [ReblogVisibility] = []
        /// ブーストの応答を、開くまで返さない投稿。
        var gates: [Status.ID: Gate] = [:]
        /// ブーストを断る投稿。
        var refused: Set<Status.ID> = []
        /// 前のブーストの応答を返す前に、次のブーストが届いた。
        private(set) var receivedAtOnce = false
        private var isReblogging = false

        func reblog(_ id: Status.ID, visibility: ReblogVisibility) async throws -> Status {
            log.append("reblog \(id)")
            visibilities.append(visibility)
            receivedAtOnce = receivedAtOnce || isReblogging
            isReblogging = true
            defer { isReblogging = false }
            try await gates[id]?.wait()
            guard !refused.contains(id) else { throw MastodonAPIError(statusCode: 403, message: "This action is not allowed") }
            return BatchReblogTests.status(id).settingReblogged(true)
        }

        func unreblog(_ id: Status.ID) -> Status {
            log.append("unreblog \(id)")
            return BatchReblogTests.status(id)
        }
    }

    /// 組み立てたコンポーネントと、伝えられた進捗と失敗。
    @MainActor
    private final class Opened {
        let server = Server()
        let clock = TestClock()
        let tasks = TaskScope()
        var visibility = ReblogVisibility.accountDefault
        private(set) var shown: [BatchReblog.Progress?] = []
        private(set) var failures: [BatchReblog.Failure] = []

        private(set) lazy var interactions = StatusInteractions(operations: StatusInteractions.Operations(
            favourite: { BatchReblogTests.status($0) },
            unfavourite: { BatchReblogTests.status($0) },
            reblog: { [server] in try await server.reblog($0, visibility: $1) },
            unreblog: { [server] in await server.unreblog($0) },
            bookmark: { BatchReblogTests.status($0) },
            unbookmark: { BatchReblogTests.status($0) },
            muteConversation: { BatchReblogTests.status($0) },
            unmuteConversation: { BatchReblogTests.status($0) },
            pin: { BatchReblogTests.status($0) },
            unpin: { BatchReblogTests.status($0) }
        )) { _, _ in }

        private(set) lazy var batch = {
            let batch = BatchReblog(interactions: interactions, myAccountID: "9", visibility: { [unowned self] in visibility }, interval: { .seconds(1) }, clock: clock, tasks: tasks)
            batch.onProgressChange = { [unowned self] in shown.append($0) }
            batch.onFailure = { [unowned self] in failures.append($0) }
            return batch
        }()

        func start(_ ids: Status.ID...) {
            batch.start(ids.map { BatchReblogTests.status($0) })
        }

        /// 1件ごとの間隔を進めながら、終わるまで待つ。2件を同時に送っていないことも確かめる。
        /// - Parameter intervals: 残りの間隔の数。
        func finish(intervals: Int) async throws {
            for _ in 0..<intervals {
                try await clock.advance(afterSleeping: .seconds(1))
            }
            try await waitUntil { batch.progress == nil }
            #expect(!server.receivedAtOnce, "前の投稿の応答を待たずに、次を送りました")
        }
    }

    private nonisolated static func status(_ id: Status.ID) -> Status {
        Status(
            id: id,
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: "<p>本文</p>",
            spoilerText: "",
            url: nil
        )
    }

    enum Moment: CaseIterable, Sendable {
        /// 前の分の1件目の応答を待っている。
        case sending
        /// 前の分の2件目までの間隔を待っている。
        case waiting
    }

    /// 送っている途中で次を始めたら、前の分のあとに並べて最後まで送る。1件ずつ間隔をあけ、件数は合わせて数える。
    @Test(arguments: Moment.allCases)
    func nextBatchFollowsCurrentOne(moment: Moment) async throws {
        let opened = Opened()
        let gate = Gate(isOpen: moment == .waiting)
        opened.server.gates["1"] = gate

        opened.start("1", "2")
        switch moment {
        case .sending: try await waitUntil { gate.waiterCount >= 1 }
        case .waiting: try await waitUntil { opened.clock.sleeperCount(remaining: .seconds(1)) >= 1 }
        }
        opened.start("3")
        #expect(opened.batch.progress == BatchReblog.Progress(completed: moment == .sending ? 0 : 1, total: 3))
        #expect(opened.server.log == ["reblog 1"], "前の分の応答か間隔を待たずに送りました")

        gate.open()
        try await opened.finish(intervals: 2)
        #expect(opened.server.log == ["reblog 1", "reblog 2", "reblog 3"])
        #expect(opened.failures.isEmpty)
    }

    /// 送り始める前に続けて始めても、どちらも送る。
    @Test func batchesStartedAtOnceAreBothSent() async throws {
        let opened = Opened()

        opened.start("1")
        opened.start("2")
        try await opened.finish(intervals: 1)

        #expect(opened.server.log == ["reblog 1", "reblog 2"])
        #expect(opened.shown == [.init(completed: 0, total: 1), .init(completed: 0, total: 2), .init(completed: 1, total: 2), .init(completed: 2, total: 2), nil])
    }

    /// 前の分を送り終えたところで次を始めても、送られずに残らない。
    @Test func batchStartedAsPreviousFinishesIsSent() async throws {
        let opened = Opened()
        opened.batch.onProgressChange = { progress in
            guard progress == .init(completed: 1, total: 1), opened.server.log == ["reblog 1"] else { return }
            opened.start("2")
        }

        opened.start("1")
        try await waitUntil { opened.server.log.count >= 2 && opened.batch.progress == nil }

        #expect(opened.server.log == ["reblog 1", "reblog 2"])
    }

    /// 応答を待っている投稿を含めて選び直しても、順番が来てから、取り消して付け直す。
    @Test func samePostIsRebloggedAgainInOrder() async throws {
        let opened = Opened()
        let gate = Gate()
        opened.server.gates["1"] = gate

        opened.start("1", "2")
        try await waitUntil { gate.waiterCount >= 1 }
        opened.start("1", "3")
        gate.open()
        try await opened.finish(intervals: 3)

        #expect(opened.server.log == ["reblog 1", "reblog 2", "unreblog 1", "reblog 1", "reblog 3"])
        #expect(opened.failures.isEmpty)
    }

    /// 失敗したら、続けて始めた分も止まる。何件目かは合わせて数え、続きからは続けた分まで全部送る。
    @Test func failureStopsFollowingPostsUntilResumed() async throws {
        let opened = Opened()
        opened.server.refused = ["2"]

        opened.start("1", "2")
        opened.start("3")
        try await opened.finish(intervals: 1)

        #expect(opened.server.log == ["reblog 1", "reblog 2"])
        let failure = try #require(opened.failures.first)
        #expect(opened.failures.count == 1)
        #expect(failure.title == Notice.batchReblogFailureTitle(index: 1))
        #expect(failure.subject.displayedID == "2")
        #expect(opened.batch.canResume(failure))

        opened.server.refused = []
        opened.batch.resume(failure)
        #expect(opened.batch.progress == .init(completed: 1, total: 3))
        try await opened.finish(intervals: 1)

        #expect(opened.server.log == ["reblog 1", "reblog 2", "reblog 2", "reblog 3"])
        #expect(!opened.batch.canResume(failure))
    }

    /// 失敗のチップを続けて選択しても、送るのは1回分だけにし、中止すればそこで止まる。
    @Test func resumingTwiceStopsAtOnce() async throws {
        let opened = Opened()
        opened.server.refused = ["1"]
        opened.start("1", "2")
        try await waitUntil { opened.failures.count >= 1 }
        let failure = try #require(opened.failures.first)
        let gate = Gate()
        opened.server.refused = []
        opened.server.gates["1"] = gate

        opened.batch.resume(failure)
        opened.batch.resume(failure)
        try await waitUntil { gate.waiterCount >= 1 }
        opened.batch.stop()
        gate.open()
        try await opened.finish(intervals: 0)
        await opened.tasks.waitForRunning()

        #expect(opened.server.log == ["reblog 1", "reblog 1"])
    }

    /// 失敗して止まっているときに次を始めたら、新しい分に替え、前の分の残りは送らない。
    @Test func batchStartedAfterFailureReplacesRest() async throws {
        let opened = Opened()
        opened.server.refused = ["1"]
        opened.start("1", "2")
        try await waitUntil { opened.failures.count >= 1 }
        let failure = try #require(opened.failures.first)

        opened.start("3")
        #expect(opened.batch.progress == .init(completed: 0, total: 1))
        #expect(!opened.batch.canResume(failure))
        opened.batch.resume(failure)
        try await opened.finish(intervals: 0)

        #expect(opened.server.log == ["reblog 1", "reblog 3"])
        #expect(opened.failures.count == 1)
    }

    /// 中止したら、続けて始めた分も送らない。
    @Test func stopAlsoDropsFollowingPosts() async throws {
        let opened = Opened()
        let gate = Gate()
        opened.server.gates["1"] = gate

        opened.start("1", "2")
        try await waitUntil { gate.waiterCount >= 1 }
        opened.start("3")
        opened.batch.stop()
        gate.open()
        try await opened.finish(intervals: 0)
        await opened.tasks.waitForRunning()

        #expect(opened.server.log == ["reblog 1"])
        #expect(opened.failures.isEmpty)
    }

    /// 送り始める前に中止したら、1件も送らない。
    @Test func stopBeforeSendingSendsNothing() async throws {
        let opened = Opened()

        opened.start("1")
        opened.batch.stop()
        try await opened.finish(intervals: 0)
        await opened.tasks.waitForRunning()

        #expect(opened.server.log.isEmpty)
    }

    /// 中止したあとに次を始めたら、送っている途中の1件の応答を待たずに送る。中止した分の残りは送らず、件数にも入れない。
    /// 送っていた1件が失敗したら、次を始めていても伝え、次の分の進捗は消さない。
    @Test(arguments: [true, false])
    func batchStartedAfterStopDoesNotWaitForCurrentPost(currentPostFails: Bool) async throws {
        let opened = Opened()
        let (gate, next) = (Gate(), Gate())
        opened.server.gates = ["1": gate, "3": next]
        opened.server.refused = currentPostFails ? ["1"] : []

        opened.start("1", "2")
        try await waitUntil { gate.waiterCount >= 1 }
        opened.batch.stop()
        opened.start("3")
        #expect(opened.batch.progress == .init(completed: 0, total: 1))
        try await waitUntil { next.waiterCount >= 1 }
        #expect(opened.server.log == ["reblog 1", "reblog 3"])

        gate.open()
        try await waitUntil { opened.tasks.runningCount <= 1 }
        #expect(opened.batch.progress == .init(completed: 0, total: 1))
        #expect(opened.failures.map(\.subject.displayedID) == (currentPostFails ? ["1"] : []))
        #expect(opened.failures.allSatisfy { !opened.batch.canResume($0) })

        next.open()
        try await waitUntil { opened.batch.progress == nil }
        #expect(opened.shown.last == .some(nil))
        #expect(opened.server.log == ["reblog 1", "reblog 3"])
    }

    /// 中止した分が送っている途中の投稿を次の分でも選んでいたら、その投稿の番で応答を待ち、付け直す。ほかの投稿は待たない。
    /// 続けて中止して始めたら、直前の分だけでなく、まだ終わっていない前の分の全部と比べる。
    @Test func samePostAsStoppedBatchesIsRebloggedAfterTheirResults() async throws {
        let opened = Opened()
        let (first, second) = (Gate(), Gate())
        opened.server.gates = ["1": first, "2": second]

        opened.start("1")
        try await waitUntil { first.waiterCount >= 1 }
        opened.batch.stop()
        opened.start("2")
        try await waitUntil { second.waiterCount >= 1 }
        opened.batch.stop()
        opened.start("3", "1", "2")
        try await opened.clock.advance(afterSleeping: .seconds(1))
        first.open()
        try await opened.clock.advance(afterSleeping: .seconds(1))
        second.open()
        try await waitUntil { opened.batch.progress == nil }

        #expect(opened.server.log == ["reblog 1", "reblog 2", "reblog 3", "unreblog 1", "reblog 1", "unreblog 2", "reblog 2"])
        #expect(opened.failures.isEmpty)
    }

    /// 中止した分の応答を待っている分も中止したら、応答を待たずに終わり、進捗を消す。
    @Test func stoppingBatchWaitingForStoppedOneEndsAtOnce() async throws {
        let opened = Opened()
        let gate = Gate()
        opened.server.gates["1"] = gate

        opened.start("1")
        try await waitUntil { gate.waiterCount >= 1 }
        opened.batch.stop()
        opened.start("1")
        opened.batch.stop()
        try await waitUntil { opened.batch.progress == nil }
        #expect(gate.waiterCount == 1)

        gate.open()
        await opened.tasks.waitForRunning()
        #expect(opened.server.log == ["reblog 1"])
        #expect(opened.failures.isEmpty)
    }

    /// 公開範囲は、それぞれを始めたときの設定で送る。
    @Test func eachBatchKeepsVisibilityChosenAtStart() async throws {
        let opened = Opened()
        opened.visibility = .unlisted
        opened.start("1", "2")
        opened.visibility = .private
        opened.start("3")
        opened.visibility = .public
        try await opened.finish(intervals: 2)

        #expect(opened.server.visibilities == [.unlisted, .unlisted, .private])
    }

    /// 同じ投稿の、ふだんのブーストの結果を待っている間は送れないので、理由を伝えて止まる。結果が届いたあとの続きは、付け直しになる。
    @Test func postWaitingForAnotherResultStopsWithReason() async throws {
        let opened = Opened()
        let gate = Gate()
        opened.server.gates["1"] = gate
        let toggling = Task { try await opened.interactions.toggle(.reblog, on: Self.status("1")) }
        try await waitUntil { gate.waiterCount >= 1 }

        opened.start("1")
        try await waitUntil { opened.failures.count >= 1 }
        let failure = try #require(opened.failures.first)
        #expect(failure.error.localizedDescription == BatchActionTexts.busy)
        #expect(opened.batch.progress == nil)

        gate.open()
        _ = try await toggling.value
        opened.batch.resume(failure)
        try await opened.finish(intervals: 0)
        #expect(opened.server.log == ["reblog 1", "unreblog 1", "reblog 1"])
    }

    /// セッションを閉じたら残りを送らず、そのあとは始められない。
    @Test func closedSessionStops() async throws {
        let opened = Opened()
        opened.start("1", "2")
        try await waitUntil { opened.clock.sleeperCount(remaining: .seconds(1)) >= 1 }

        opened.tasks.close()
        try await waitUntil { opened.batch.progress == nil }
        opened.start("3")

        #expect(opened.batch.progress == nil)
        #expect(opened.server.log == ["reblog 1"])
    }
}
