import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// いつpull to refreshしても最新を読み、読み終えるまで終わらないこと。どの一覧のモデルにも同じ決まりを当てはめる。決まりはdocs/pull-status.mdの「pull to refresh」にある。
@Suite(.serialized, .scratch)
@MainActor
struct ListRefreshTests {
    /// 続きを読んでいる途中のpull to refreshは、最新を読み終えるまで終わらない。
    @Test(arguments: TestedList.allCases)
    func refreshWhileLoadingOlderReadsNewest(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        let older = Gate(), newest = Gate()
        server.answer { request in
            try await (request.position == .older ? older : newest).wait()
            return .page
        }
        model.approachEnd()
        try await waitUntil { older.waiterCount == 1 }
        server.grow(to: server.newest + 1)

        let refresh = RefreshInProgress(model)
        older.open()
        try await waitUntil { newest.waiterCount >= 1 || refresh.hasEnded }
        #expect(!refresh.hasEnded, "最新を読む前に終わりました")

        newest.open()
        try await waitUntil { refresh.hasEnded }
        #expect(model.display.entries.first?.id == list.entryID(server.newest))
    }

    /// 続きを読み終えて並べた中で画面がその先を頼んでも、待っていたpull to refreshは最新を読む。その先は、読み終えるまで末尾を読み込み中にしておく。
    @Test(arguments: TestedList.allCases)
    func refreshReadsNewestAfterFollowingPageIsRequested(list: TestedList) async throws {
        let server = ListServer(list, maxPageSize: 2)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        let older = Gate(), newest = Gate(), following = Gate()
        server.answer { request in
            switch (request.position, request.ordinal) {
            case (.older, 1): try await older.wait()
            case (.older, _): try await following.wait()
            case (.newest, _), (.bounded, _): try await newest.wait()
            }
            return .page
        }
        model.approachEnd()
        try await waitUntil { older.waiterCount == 1 }
        server.grow(to: server.newest + 1)
        model.display.onceWhenShowingEntries = {
            model.approachEnd()
            newest.open()
        }

        let refresh = RefreshInProgress(model)
        older.open()
        try await waitUntil { refresh.hasEnded }
        #expect(model.display.entries.first?.id == list.entryID(server.newest))
        #expect(model.display.footerState == .loading)

        following.open()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(server.requestCount(.older) == 2)
        #expect(model.display.footerState == .idle)
    }

    /// 順番を待っていた続きは、先頭から置き換えて続きがなくなったら読まない。末尾は、読み込み中のまま残さない。
    @Test(arguments: [TestedList.bookmarks, .search, .notificationRequests, .accountNotifications, .followers])
    func followingPageIsNotReadAfterRefreshFindsNothing(list: TestedList) async throws {
        let server = ListServer(list, maxPageSize: 2)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        let older = Gate()
        server.answer { request in
            guard request.position == .older else { return .lastPage([]) }
            try await older.wait()
            return .page
        }
        model.approachEnd()
        try await waitUntil { older.waiterCount == 1 }
        model.display.onceWhenShowingEntries = { model.approachEnd() }

        let refresh = RefreshInProgress(model)
        older.open()
        try await waitUntil { refresh.hasEnded && model.tasks.runningCount == 0 }

        #expect(model.display.entries.isEmpty)
        #expect(server.requestCount(.older) == 1)
        #expect(model.display.footerState != .loading)
    }

    /// 最初のページを読んでいる途中に引き、そのページを読めなかったら、失敗を出したままにせず、読み込み中の表示に替えて、最初のページから読む。
    @Test(arguments: [TestedList.bookmarks, .notificationRequests, .accountNotifications, .followers])
    func refreshShowsLoadingAfterFirstPageFails(list: TestedList) async throws {
        let first = Gate(), again = Gate()
        let server = ListServer(list) { request in
            guard request.ordinal > 1 else {
                try await first.wait()
                return .refused
            }
            try await again.wait()
            return .page
        }
        let model = list.makeModel(server)
        defer { model.stop() }
        model.start()
        try await waitUntil { first.waiterCount == 1 }

        let refresh = RefreshInProgress(model)
        first.open()
        try await waitUntil { again.waiterCount == 1 || refresh.hasEnded }
        #expect(model.display.contentState == .loading)

        again.open()
        try await waitUntil { refresh.hasEnded }
        #expect(model.display.contentState == .loaded)
        #expect(model.display.entries.first?.id == list.entryID(server.newest))
    }

    /// 並べたら、ほかの処理を待たずに終わる。更新コントロールを閉じるまでに間が空くと、画面が一番上まで戻らずに止まることがある（`RefreshableModel.refresh()`）。
    /// ホーム、通知、検索は、並べたあとに読み込みの処理が終わるのを待ってから終わるので、含めない。
    @Test(arguments: [TestedList.bookmarks, .notificationRequests, .accountNotifications, .followers, .profile])
    func refreshEndsRightAfterShowingNewest(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        server.grow(to: server.newest + 1)

        let refresh = RefreshInProgress(model)
        var hadEndedByNextJob: Bool?
        model.display.onceWhenShowingEntries = { Task { hadEndedByNextJob = refresh.hasEnded } }
        try await waitUntil { hadEndedByNextJob != nil }
        #expect(hadEndedByNextJob == true)
        #expect(model.display.entries.first?.id == list.entryID(server.newest))
    }

    /// pull to refreshしたあとに止まったら、読み込みが始まる前でも、読んでいる途中でも、そこで終わる。
    @Test(arguments: TestedList.allCases, [true, false])
    func refreshEndsWhenStopped(list: TestedList, beforeLoading: Bool) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        let gate = Gate()
        server.answer { _ in
            try await gate.wait()
            return .page
        }

        let refresh = RefreshInProgress(model)
        if !beforeLoading {
            try await waitUntil { gate.waiterCount >= 1 }
        }
        model.stop()

        try await waitUntil { refresh.hasEnded }
    }
}

/// 始めたpull to refresh。始めた側と同じ区間で待ち始めるので、読み込みのタスクが走り始める前のことも確かめられる。
@MainActor
private final class RefreshInProgress {
    private(set) var hasEnded = false

    init(_ model: ListModelDriver) {
        Task.immediate {
            await model.refresh()
            self.hasEnded = true
        }
    }
}
