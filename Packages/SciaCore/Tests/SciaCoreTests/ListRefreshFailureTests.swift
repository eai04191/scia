import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// pull to refreshで読めなかったことを、どの一覧も同じ形でUIへ渡す。決まりはdocs/pull-status.mdの「pull to refresh」にある。
@Suite(.serialized, .scratch)
@MainActor
struct ListRefreshFailureTests {
    /// 読めなかったことを、`refresh()`の戻り値で渡す一覧。
    nonisolated static let reporting: [TestedList] = [.bookmarks, .search, .notificationRequests, .accountNotifications, .followers, .profile]

    private let account = RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false)

    /// 並んでいる行を残したまま、読めなかった理由を渡す。次に読めたら渡さない。
    @Test(arguments: reporting)
    func failureIsReturnedAndRowsStay(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        let rows = model.display.entries
        server.answer { _ in .refused }

        let failure = try #require(await model.refresh())
        #expect(failure.reason == ErrorPresentation(MastodonAPIError.from(statusCode: 403, body: ListServer.refusal)))
        #expect(failure.style == .chip(recording: .init(subject: nil)))
        #expect(model.display.entries == rows)
        #expect(model.display.contentState == .loaded)
        #expect(model.display.footerState == .idle)

        server.answer { _ in .page }
        #expect(await model.refresh() == nil)
    }

    #if DEBUG
    /// 障害を起こすデバッグURLが、行の並んでいる一覧を再読み込みさせて読めなかったあとも、同じように渡す。
    @Test func failureAfterDebugReloadIsReturned() async throws {
        let server = ListServer(.bookmarks)
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: server), tasks: TaskScope())
        defer { model.stop() }
        let display = RecordingTimelineDisplay()
        model.display = display
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        server.answer { _ in .refused }
        model.reloadIfStarted()
        try await waitUntil { model.runningTaskCount == 0 }

        let failure = try #require(await model.refresh())
        #expect(failure.reason == ErrorPresentation(MastodonAPIError.from(statusCode: 403, body: ListServer.refusal)))
    }
    #endif

    /// 最初の読み込みの途中に頼み、最初のページは並んで、続けて読む分だけ読めなかったときも、行を残したまま理由を渡す。失敗したままの扱いにはしないので、あとで通信が戻っても、続きを読み足した並びを先頭のページに戻さない。
    /// プロフィールは、並ぶ前に引いても続けて読まないので除く（`ProfileModelTests`）。
    @Test(arguments: reporting.filter { $0 != .profile })
    func failureAfterFirstPageArrivesIsReturned(list: TestedList) async throws {
        let first = Gate()
        let server = ListServer(list) { request in
            if request.position == .older { return .page }
            guard request.position == .newest, request.ordinal == 1 else { return .refused }
            try await first.wait()
            return .page
        }
        let model = list.makeModel(server)
        defer { model.stop() }
        model.start()
        try await waitUntil { first.waiterCount == 1 }
        let refreshing = Task.immediate { await model.refresh()?.reason }
        first.open()

        #expect(await refreshing.value != nil)
        #expect(model.display.contentState == .loaded)
        let rows = model.display.entries.count
        #expect(rows > 0)

        model.approachEnd()
        try await waitUntil { model.tasks.runningCount == 0 }
        let extended = model.display.entries.count
        #expect(extended > rows)
        server.answer { _ in .page }
        model.recover()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(model.display.entries.count == extended)
    }

    /// 最初から読めていなければ、理由は中央に出ているので渡さない。
    @Test(arguments: TestedList.allCases)
    func failureInCenterIsNotReturned(list: TestedList) async throws {
        let model = list.makeModel(ListServer(list) { _ in .refused })
        defer { model.stop() }
        model.start()
        try await waitUntil { model.display.contentState.failure != nil && model.tasks.runningCount == 0 }

        #expect(await model.refresh() == nil)
        #expect(model.display.contentState.failure != nil)
    }

    /// 0件まで読めていた一覧で読めなかったら、中央に理由を出すか、渡すかの、どちらか片方だけにする。
    @Test(arguments: reporting)
    func failureOfEmptyListIsShownOnce(list: TestedList) async throws {
        let server = ListServer(list) { _ in .lastPage([]) }
        let model = list.makeModel(server)
        defer { model.stop() }
        model.start()
        try await waitUntil { model.display.contentState == .loaded && model.tasks.runningCount == 0 }
        server.answer { _ in .refused }

        let failure = await model.refresh()
        #expect((failure == nil) == (model.display.contentState.failure != nil))
    }

    /// オーバースクロールしたときに失敗が見える一覧では、二重に知らせないよう渡さない。
    @Test(arguments: [TestedList.home, .notifications])
    func failureShownOnOverscrollIsNotReturned(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        server.answer { _ in .refused }
        #expect(await model.refresh() == nil)
    }

    /// 先に頼んだ続きを読めなくても、頼んだ最新が読めたら渡さない。続きの失敗は末尾に出ている。
    @Test(arguments: reporting)
    func failureOfOlderPageIsNotReturned(list: TestedList) async throws {
        let gate = Gate()
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        server.answer { request in
            guard request.position == .older else { return .page }
            try await gate.wait()
            return .refused
        }
        model.approachEnd()
        try await waitUntil { gate.waiterCount == 1 }

        let refreshing = Task { await model.refresh()?.reason }
        gate.open()
        #expect(await refreshing.value == nil)
    }

    /// 読んでいる途中にログアウトされたと分かって止まり、その応答も401なら、ログインし直すと読めることを渡す。読めていれば、並べて何も渡さない。止まったあとにpull to refreshしたら、読まずに理由を渡す。
    @Test(arguments: reporting, [true, false])
    func loggedOutListReturnsLoginRequired(list: TestedList, isRejected: Bool) async throws {
        let gate = Gate()
        let server = ListServer(list)
        let model = list.makeModel(server)
        try await model.load()
        server.grow(to: server.newest + 1)
        server.answer { _ in
            try await gate.wait()
            return isRejected ? .loggedOut : .page
        }
        let refreshing = Task { await model.refresh()?.reason }
        try await waitUntil { gate.waiterCount >= 1 }

        model.stopUntilLogin(as: account)
        gate.open()
        #expect(await refreshing.value == (isRejected ? .loginRequired(account) : nil))
        #expect((model.display.entries.first?.id == list.entryID(server.newest)) == !isRejected)
        #expect(await model.refresh()?.reason == .loginRequired(account))
    }

    /// 行がないままログアウトされたと分かったら、理由は中央に出ているので渡さない。
    @Test(arguments: TestedList.allCases)
    func loggedOutListWithoutRowsReturnsNothing(list: TestedList) async throws {
        let model = list.makeModel(ListServer(list) { _ in .lastPage([]) })
        model.start()
        try await waitUntil { model.display.contentState == .loaded && model.tasks.runningCount == 0 }
        model.stopUntilLogin(as: account)

        #expect(await model.refresh() == nil)
        #expect(model.display.contentState == .failed(.loginRequired(account)))
    }

    /// 待つ間に画面を外して止めたら、もう知らせる相手がないので渡さない。
    @Test(arguments: TestedList.allCases)
    func closedListReturnsNothing(list: TestedList) async throws {
        let gate = Gate()
        let server = ListServer(list)
        let model = list.makeModel(server)
        try await model.load()
        server.answer { _ in
            try await gate.wait()
            return .page
        }
        let refreshing = Task { await model.refresh()?.reason }
        try await waitUntil { gate.waiterCount >= 1 }

        model.stop()
        #expect(await refreshing.value == nil)
        #expect(await model.refresh() == nil)
    }
}
