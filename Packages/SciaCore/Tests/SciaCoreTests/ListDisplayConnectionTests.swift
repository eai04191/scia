import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 一覧のモデルに、いつ画面をつないでも、今の並びと状態が出ること。どの一覧のモデルにも同じ決まりを当てはめる。
@Suite(.serialized, .scratch)
@MainActor
struct ListDisplayConnectionTests {
    /// 読み終えたあとにつないだ画面にも、並びと状態を伝える。
    @Test(arguments: TestedList.allCases)
    func displayConnectedAfterLoadingShowsCurrentState(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        server.answer { _ in .refused }
        model.approachEnd()
        try await waitUntil { model.display.footerState.failure != nil }

        let later = RecordingTimelineDisplay()
        model.model.display = later

        #expect(later.entries == model.display.entries)
        #expect(!later.entries.isEmpty)
        #expect(later.entriesCalls.last?.keepsOffset == true)
        #expect(later.contentState == .loaded)
        #expect(later.footerState == model.display.footerState)
    }

    /// 読んでいる途中と、読めなかったあとにつないだ画面にも、その状態を伝える。
    @Test(arguments: TestedList.allCases)
    func displayConnectedBeforeLoadedShowsState(list: TestedList) async throws {
        let gate = Gate()
        let server = ListServer(list) { _ in
            try await gate.wait()
            return .refused
        }
        let model = list.makeModel(server)
        defer { model.stop() }
        model.start()

        let loading = RecordingTimelineDisplay()
        model.model.display = loading
        #expect(loading.contentState == .loading)
        gate.open()
        try await waitUntil { model.tasks.runningCount == 0 }

        let failed = RecordingTimelineDisplay()
        model.model.display = failed
        #expect(failed.contentState.failure != nil)
    }

    /// 始める前につないだだけでは、何も伝えない。候補が並んでいる画面に検索をつなぐときに、候補を消さないため。
    @Test(arguments: TestedList.allCases)
    func connectingBeforeStartDoesNotTouchDisplay(list: TestedList) {
        let model = list.makeModel(ListServer(list))
        defer { model.stop() }
        #expect(model.display.commandCount == 0)
    }

    /// 画面に出るたびに始めても、読むのは1回だけ。
    @Test(arguments: TestedList.allCases)
    func startingAgainDoesNotReload(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()

        model.start()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(server.requestCount(.newest) == 1)
    }

    /// つないだ画面には、それまでに渡した状態を1つも欠かさず伝える。
    @Test func connectedDisplayReceivesEveryState() throws {
        let presenter = TimelinePresenter()
        let row = TimelineEntry.status(try TimelineModelFixtures.status(1))
        let failure = ErrorPresentation(message: "だめ", code: nil)
        presenter.show([row], cause: .background, footer: .reachedEnd)
        presenter.setContentState(.regenerating)
        presenter.showGapStates(loading: ["a"], failures: ["b": failure])
        presenter.setUnreadCount(3, isLowerBound: true)
        presenter.setOutageNotice(true)

        let display = RecordingTimelineDisplay()
        presenter.display = display
        #expect(display.entries == [row])
        #expect(display.contentState == .regenerating)
        #expect(display.footerState == .reachedEnd)
        #expect(display.loadingGapIDs == ["a"])
        #expect(display.gapFailures == ["b": failure])
        #expect(display.unreadCount == 3)
        #expect(display.isOutageNoticeShown)
    }

    /// 新着が届く経路の状態の表示先も、いつつないでも、今の状態を1つも欠かさず受け取る。
    @Test func connectedStreamingStatusReceivesEveryState() {
        let presenter = StreamingStatusPresenter()
        presenter.setConnection(.polling)
        presenter.updateCatchUp { $0.begin() }
        presenter.recordArrival(at: Date(timeIntervalSince1970: 1_800_000_000))

        let display = RecordingTimelineDisplay()
        presenter.display = display
        #expect(display.streamingState == .polling)
        #expect(display.catchUp?.phase == .loading(readCount: 0))
        #expect(display.arrivalRate?.perMinute(at: Date(timeIntervalSince1970: 1_800_000_001)) == 1)
    }

    /// 画面がない間に決めた位置の行が、つなぐ前に消えていたら、位置を指定しない。
    @Test func removedRowIsNotUsedAsPosition() throws {
        let presenter = TimelinePresenter()
        let rows = try [3, 2, 1].map { TimelineEntry.status(try TimelineModelFixtures.status($0)) }
        presenter.show(rows, placingAtTop: .status("2"), cause: .background)
        presenter.show([rows[0], rows[2]], cause: .userAction)

        let display = RecordingTimelineDisplay()
        presenter.display = display
        #expect(display.statusIDs == ["3", "1"])
        #expect(display.entriesCalls.last?.topID == nil)
        #expect(display.entriesCalls.last?.keepsOffset == true)
    }

    /// つないだ画面が、並びを渡された中で続きを頼み返しても、末尾は読み込み中のままにする。
    @Test func footerStaysLoadingWhenConnectedDisplayRequestsOlder() async throws {
        let server = ListServer(.home)
        let model = TestedList.home.makeModel(server)
        defer { model.stop() }
        try await model.load()

        let later = RecordingTimelineDisplay()
        later.onceWhenShowingEntries = { model.approachEnd() }
        model.model.display = later
        #expect(later.footerState == .loading)

        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(later.entries.count > model.display.entries.count)
        #expect(later.footerState == .idle)
    }
}
