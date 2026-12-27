import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 続きとギャップを読んでいる間と、読めなかったあとに、画面へ渡す状態。どの一覧のモデルにも同じ決まりを当てはめる。
@Suite(.serialized, .scratch)
@MainActor
struct ListLoadingStateTests {
    /// 続きを頼んでも手元と同じ行しか返さないサーバーでは、1回読んだところで終わりにし、末尾が近づくたびに頼み続けない。
    @Test(arguments: [TestedList.home, .notifications, .accountNotifications, .profile])
    func listEndsWhenServerRepeatsThePage(list: TestedList) async throws {
        let server = ListServer(list) { _ in .lastPage([1000, 999]) }
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        #expect(model.display.footerState == .idle)

        for _ in 0..<3 {
            model.approachEnd()
            try await waitUntil { model.tasks.runningCount == 0 }
        }

        #expect(server.requestCount(.older) == 1)
        #expect(model.display.footerState == .reachedEnd)
        #expect(model.display.entries.count == 2)
    }

    // MARK: - ギャップ

    /// 続けて2つのギャップを読み始めたら、どちらも、頼んだときから応答が届くまで読み込み中にする。
    /// 画面は、近づいたギャップの数だけ続けて頼む（`TimelineViewController.reportApproachingGaps()`）。
    @Test(arguments: TestedList.withGaps)
    func gapsRequestedTogetherAreBothLoading(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        // 手元の一番新しい行との間が、続けて読むページ数より大きく空くまで増やすたびに、ギャップが1つできる。
        while model.display.gapIDs.count < 2 {
            server.grow(to: server.newest + 400)
            await model.refresh()
        }
        let gaps = model.display.gapIDs
        let gate = Gate()
        server.answer { _ in
            try await gate.wait()
            return .page
        }

        gaps.forEach(model.approachGap)
        #expect(model.display.loadingGapIDs == Set(gaps), "頼んだ直後")
        try await waitUntil { gate.waiterCount == 2 }
        #expect(model.display.loadingGapIDs == Set(gaps), "応答を待っている間")

        gate.open()
        try await waitUntil { model.display.loadingGapIDs.isEmpty }
    }

    /// 読めなかったギャップを選択し直したら、読んでいる間は前の失敗を出さない。
    @Test(arguments: TestedList.withGaps)
    func failedGapStopsShowingFailureWhileLoading(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        server.grow(to: server.newest + 400)
        await model.refresh()
        let gap = try #require(model.display.gapIDs.first)
        server.answer { _ in .refused }
        model.selectGap(gap)
        try await waitUntil { model.display.gapFailures[gap] != nil }
        #expect(model.display.loadingGapIDs.isEmpty)

        let gate = Gate()
        server.answer { _ in
            try await gate.wait()
            return .page
        }
        model.selectGap(gap)
        #expect(model.display.loadingGapIDs == [gap])
        #expect(model.display.gapFailures.isEmpty)
        gate.open()
        try await waitUntil { model.display.loadingGapIDs.isEmpty }
    }

    /// ギャップを読んだら、選択した向きの隣の行を動かさずに並べる。
    @Test(arguments: TestedList.withGaps, [TimelineStore.GapDirection.fromOlder, .fromNewer])
    func readingGapKeepsNeighbor(list: TestedList, direction: TimelineStore.GapDirection) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        server.grow(to: server.newest + 400)
        await model.refresh()
        let gap = try #require(model.display.gapIDs.first)
        let entries = model.display.entries
        let index = try #require(entries.firstIndex { $0.id == .gap(gap) })
        let shown = model.display.entriesCalls.count

        model.model.selectGap(gap, from: direction)
        try await waitUntil { model.display.entries.count > entries.count && model.tasks.runningCount == 0 }
        #expect(model.display.entriesCalls.dropFirst(shown).first?.anchorID == entries[direction == .fromOlder ? index + 1 : index - 1].id)
    }

    // MARK: - 末尾

    /// 並びを渡している間に画面が次の続きを頼んだら、その続きを読み終えるまで、末尾を読み込み中にしておく。
    /// 1ページで増える行が少ないと、画面は並びを渡された中で末尾に近い行を描き、すぐ次の続きを頼む。
    @Test(arguments: TestedList.allCases, [ListServer.Request.Position.newest, .older])
    func footerStaysLoadingWhileFollowingPageLoads(list: TestedList, page: ListServer.Request.Position) async throws {
        let gate = Gate()
        let server = ListServer(list, maxPageSize: 2)
        let model = list.makeModel(server)
        defer { model.stop() }
        if page == .older {
            try await model.load()
        }
        // `page`を並べる中で頼んだ、その次のページを止める。
        let heldOrdinal = page == .older ? 2 : 1
        server.answer { request in
            if request.position == .older, request.ordinal >= heldOrdinal {
                try await gate.wait()
            }
            return .page
        }
        model.display.onceWhenShowingEntries = { model.approachEnd() }
        if page == .older {
            model.approachEnd()
        } else {
            model.start()
        }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(model.display.footerState == .loading)

        let count = model.display.entries.count
        gate.open()
        try await waitUntil { model.display.footerState == .idle && model.display.entries.count > count }
    }

    /// 続きを読めなかったあとに、切れていた間の新しい行を先頭に足しても、続きを読めなかったことを残す。
    /// 残しておけば、電波が戻ったときに続きを再読み込みする。
    @Test(arguments: TestedList.withGaps)
    func addingNewRowsKeepsOlderFailure(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        server.answer { $0.position == .older ? .unavailable : .page }
        model.approachEnd()
        try await waitUntil { model.display.footerState.isFailed }

        let count = model.display.entries.count
        server.grow(to: server.newest + 1)
        await model.refresh()
        #expect(model.display.entries.count == count + 1)
        #expect(model.display.footerState.isFailed)

        server.answer { _ in .page }
        model.recover()
        try await waitUntil { model.display.footerState == .idle }
        #expect(model.display.entries.count > count + 1)
    }
}

extension TimelineFooterState {
    var isFailed: Bool {
        if case .failed = self { true } else { false }
    }
}
