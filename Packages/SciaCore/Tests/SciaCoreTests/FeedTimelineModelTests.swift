import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

@MainActor
@Suite(.serialized)
struct FeedTimelineModelTests {
    private func makeModel(
        feed: TimelineFeed = .home,
        transport: RoutedTransport,
        hub: StreamingHub = TimelineModelFixtures.hub(),
        tuning: TuningStore = TuningStore(defaults: nil),
        clock: TestClock = TestClock(),
        backgroundTime: BackgroundTimeRecorder = BackgroundTimeRecorder(),
        tasks: TaskScope = TaskScope()
    ) -> (FeedTimelineModel, RecordingTimelineDisplay) {
        let client = MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport)
        let model = FeedTimelineModel(
            feed: feed,
            client: client,
            streamingHub: hub,
            tuning: tuning,
            clock: clock,
            now: { Date(timeIntervalSince1970: 1_800_000_000) },
            backgroundTime: backgroundTime.request,
            tasks: tasks
        )
        let display = RecordingTimelineDisplay()
        model.display = display
        model.streamingStatus = display
        return (model, display)
    }

    #if DEBUG
    @Test func preloadsOlderPagesBeforeStartingMeasurement() async throws {
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/home" else { return (200, Data("{}".utf8)) }
            let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            if query.contains(where: { $0.name == "min_id" || $0.name == "since_id" }) {
                return (200, try TimelineModelFixtures.body([Int]()))
            }
            let oldest = query.first { $0.name == "max_id" }?.value.flatMap(Int.init) ?? 121
            return (200, try TimelineModelFixtures.body(Array(max(oldest - 40, 1)..<oldest).reversed()))
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        var completed = false
        model.debugPreload(100) { success in
            #expect(success)
            completed = true
        }
        try await waitUntil { completed }
        #expect(display.statusIDs.count >= 100)
        #expect(display.statusIDs.first == "120")
        #expect(display.statusIDs.last == "1")
    }
    @Test(arguments: [false, true])
    func preloadTracksUnreadablePageProgress(repeatsPage: Bool) async throws {
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/home" else { return (200, Data("{}".utf8)) }
            let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            if query.contains(where: { $0.name == "min_id" || $0.name == "since_id" }) {
                return (200, try TimelineModelFixtures.body([Int]()))
            }
            switch query.first(where: { $0.name == "max_id" })?.value {
            case nil: return (200, try TimelineModelFixtures.body([100]))
            case "100": return (200, Data(#"[{"id":"90","content":17}]"#.utf8))
            case "90":
                return repeatsPage ? (200, Data(#"[{"id":"90","content":17}]"#.utf8)) : (200, try TimelineModelFixtures.body([80, 70]))
            default: return (200, try TimelineModelFixtures.body([Int]()))
            }
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        var outcome: Bool?
        model.debugPreload(3) { outcome = $0 }
        try await waitUntil { outcome != nil }
        #expect(outcome == !repeatsPage)
        #expect(display.statusIDs == (repeatsPage ? ["100"] : ["100", "80", "70"]))
    }

    @Test(arguments: [false, true])
    func preloadDoesNotSucceedWithoutRequestedPosts(failsRequest: Bool) async throws {
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/home" else { return (200, Data("{}".utf8)) }
            let query = request.url?.query() ?? ""
            if query.contains("max_id") {
                return failsRequest ? (500, Data("{}".utf8)) : (200, try TimelineModelFixtures.body([Int]()))
            }
            return (200, try TimelineModelFixtures.body(query.contains("min_id") || query.contains("since_id") ? [] : Array((81...120).reversed())))
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        var outcome: Bool?
        model.debugPreload(100) { outcome = $0 }
        try await waitUntil { outcome != nil }
        #expect(outcome == false)
    }
    #endif

    /// 最初の読み込みは、ホームの投稿を読み、既読位置を取り込む。補完など、それより新しい投稿を読む読み込みには何も返さない。
    private static func homeTransport(_ ids: [Int], marker: String? = nil) -> RoutedTransport {
        RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v1/markers" where request.httpMethod == "POST":
                return (200, Data(#"{"home":{"last_read_id":"1"}}"#.utf8))
            case "/api/v1/markers":
                return (200, Data((marker.map { #"{"home":{"last_read_id":"\#($0)"}}"# } ?? "{}").utf8))
            case "/api/v1/timelines/home":
                let query = request.url?.query() ?? ""
                return (200, try TimelineModelFixtures.body(query.contains("min_id") || query.contains("since_id") ? [] : ids))
            default:
                return (404, Data(#"{"error":"Not found"}"#.utf8))
            }
        }
    }

    /// 最初の読み込みで、既読位置の投稿を最上部に置き、読み込みの状態を画面に伝える。
    @Test func initialLoadPlacesMarkerAtTop() async throws {
        let (model, display) = makeModel(transport: Self.homeTransport([3, 2, 1], marker: "2"))
        defer { model.stop() }

        model.startIfNeeded()
        #expect(display.contentState == .loading)
        try await waitUntil { display.contentState == .loaded }

        #expect(display.statusIDs == ["3", "2", "1"])
        #expect(display.entriesCalls.first?.topID == .status("2"))
        #expect(display.unreadCount == 1)
        #expect(model.contentState == .loaded)
        #expect(display.footerState == model.footerState)
    }

    /// 読み終えたあとにつないだ画面でも、既読位置の投稿を最上部に置く。そのあとにつないだ画面では、位置を指定しない。
    @Test func displayConnectedAfterInitialLoadStartsAtMarker() async throws {
        let (model, _) = makeModel(transport: Self.homeTransport([3, 2, 1], marker: "2"))
        defer { model.stop() }
        model.display = nil
        model.startIfNeeded()
        try await waitUntil { model.contentState == .loaded && model.runningTaskCount == 0 }

        let first = RecordingTimelineDisplay()
        model.display = first
        #expect(first.statusIDs == ["3", "2", "1"])
        #expect(first.entriesCalls.last?.topID == .status("2"))
        #expect(first.unreadCount == 1)

        let second = RecordingTimelineDisplay()
        model.display = second
        #expect(second.statusIDs == ["3", "2", "1"])
        #expect(second.entriesCalls.last?.topID == nil)
        #expect(second.entriesCalls.last?.keepsOffset == true)
    }

    /// 既読位置の応答を待たずに、最新のページを読み始める。届いたら、既読位置の投稿を最上部に置く。
    @Test func initialLoadReadsLatestPageWhileMarkerIsPending() async throws {
        let markerGate = Gate()
        let transport = RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v1/markers":
                try await markerGate.wait()
                return (200, Data(#"{"home":{"last_read_id":"2"}}"#.utf8))
            case "/api/v1/timelines/home":
                let query = request.url?.query() ?? ""
                return (200, try TimelineModelFixtures.body(query.contains("min_id") || query.contains("since_id") ? [] : [3, 2, 1]))
            default:
                return (404, Data(#"{"error":"Not found"}"#.utf8))
            }
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { markerGate.waiterCount >= 1 && !transport.requests(to: "/api/v1/timelines/home").isEmpty }
        #expect(display.contentState == .loading)

        markerGate.open()
        try await waitUntil { display.contentState == .loaded }
        #expect(display.entriesCalls.first?.topID == .status("2"))
    }

    /// 既読位置の周りのページを読めなくても、最新のページを表示する。
    @Test func initialLoadShowsLatestPageWhenPagesAroundMarkerFail() async throws {
        let transport = RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v1/markers":
                return (200, Data(#"{"home":{"last_read_id":"3"}}"#.utf8))
            case "/api/v1/timelines/home":
                let query = request.url?.query() ?? ""
                if query.contains("min_id") { return (500, Data(#"{"error":"Internal Server Error"}"#.utf8)) }
                return (200, try TimelineModelFixtures.body(query.contains("since_id") ? [] : [9, 8, 7]))
            default:
                return (404, Data(#"{"error":"Not found"}"#.utf8))
            }
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }

        #expect(display.statusIDs == ["9", "8", "7"])
        #expect(display.entries.last?.id == .gap(TimelineGap(newerID: "7", olderID: "3").id))
        #expect(display.entriesCalls.first?.topID == nil)
    }

    /// ホームは、最初の最新のページだけを20件で読む。ほかのタイムラインは、ほかの読み込みと同じ40件で読む。
    @Test(arguments: [(TimelineFeed.home, "/api/v1/timelines/home", "limit=20"), (.local, "/api/v1/timelines/public", "limit=40&local=true")])
    func initialLatestPageSize(feed: TimelineFeed, path: String, query: String) async throws {
        let transport = feed == .home ? Self.homeTransport([3, 2, 1]) : Self.localTransport {}
        let (model, _) = makeModel(feed: feed, transport: transport)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(transport.requests(to: path).first?.url?.query() == query)
    }

    /// 最初の読み込みを終えたら、表示したあとに1回だけ知らせる。起動したときに、ほかの読み込みをホームを出すまで待たせるため。
    @Test func initialLoadFinishedIsCalledOnceAfterShowing() async throws {
        let (model, display) = makeModel(transport: Self.homeTransport([3, 2, 1], marker: "2"))
        defer { model.stop() }
        var finishedStates: [TimelineContentState] = []
        model.onInitialLoadFinished = { finishedStates.append(display.contentState) }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 && !finishedStates.isEmpty }
        #expect(finishedStates == [.loaded])

        _ = await model.refresh()
        #expect(finishedStates == [.loaded])
    }

    /// 最初の読み込みの途中でもう一度始めても、見送った読み込みでは知らせず、走っている読み込みを終えてから知らせる。
    /// 画面が出たときの`startIfNeeded()`と起動の`start()`が重なると、ホームを出す前に、待たせているほかの読み込みが始まってしまうため。
    @Test func initialLoadFinishedWaitsForRunningLoadWhenStartedAgain() async throws {
        let gate = Gate()
        let transport = RoutedTransport { request in
            if request.url?.path() == "/api/v1/timelines/home" {
                try await gate.wait()
                return (200, try TimelineModelFixtures.body([3, 2, 1]))
            }
            return (200, Data("{}".utf8))
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { gate.waiterCount >= 1 }
        var finishedStates: [TimelineContentState] = []
        model.onInitialLoadFinished = { finishedStates.append(display.contentState) }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 1 }
        #expect(finishedStates.isEmpty)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 && !finishedStates.isEmpty }
        #expect(finishedStates == [.loaded])
    }

    /// 最初の読み込みに失敗しても知らせる。待たせているほかの読み込みが、始まらないままにならないため。
    @Test func initialLoadFinishedIsCalledWhenLoadFails() async throws {
        let transport = RoutedTransport { request in
            request.url?.path() == "/api/v1/timelines/home" ? (422, Data(#"{"error":"Unprocessable"}"#.utf8)) : (200, Data("{}".utf8))
        }
        let (model, _) = makeModel(transport: transport)
        defer { model.stop() }
        var finishedCount = 0
        model.onInitialLoadFinished = { finishedCount += 1 }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 && finishedCount >= 1 }
        #expect(finishedCount == 1)
    }

    /// 最初の読み込みに失敗したら、画面ではなくモデルが失敗を保持していて、電波の回復でやり直す。
    @Test func recoverRetriesFailedInitialLoad() async throws {
        let failsTimeline = Mutex(true)
        let transport = RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v1/timelines/home":
                if failsTimeline.withLock({ $0 }) {
                    return (422, Data(#"{"error":"Unprocessable"}"#.utf8))
                }
                return (200, try TimelineModelFixtures.body([1]))
            default:
                return (200, Data("{}".utf8))
            }
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        guard case .failed = model.contentState else {
            Issue.record("最初の読み込みの失敗を保持していません: \(model.contentState)")
            return
        }
        #expect(display.contentState == model.contentState)

        failsTimeline.withLock { $0 = false }
        model.recover()
        try await waitUntil { display.contentState == .loaded }
        #expect(display.statusIDs == ["1"])
    }

    /// 無効にしたタイムラインは、最初の読み込みに失敗していても、電波の回復や前面に戻ったときにやり直さない。使わないタイムラインへの通信になるため。
    /// 有効に戻したら、やり直す。
    @Test func disabledFeedDoesNotRetryFailedInitialLoad() async throws {
        let failsTimeline = Mutex(true)
        let timelineRequests = Mutex(0)
        let transport = RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v1/timelines/home":
                timelineRequests.withLock { $0 += 1 }
                if failsTimeline.withLock({ $0 }) {
                    return (422, Data(#"{"error":"Unprocessable"}"#.utf8))
                }
                return (200, try TimelineModelFixtures.body([1]))
            default:
                return (200, Data("{}".utf8))
            }
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        guard case .failed = model.contentState else {
            Issue.record("最初の読み込みが失敗していません: \(model.contentState)")
            return
        }
        failsTimeline.withLock { $0 = false }
        model.setEnabled(false)

        model.recover()
        model.enterForeground()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(timelineRequests.withLock { $0 } == 1, "無効にしたタイムラインの読み込みをやり直しました")

        model.setEnabled(true)
        try await waitUntil { display.contentState == .loaded }
    }

    /// ローカルのタイムラインの読み込みを数える。返すのは空。
    private static func localTransport(gate: Gate? = nil, onRequest: @escaping @Sendable () -> Void) -> RoutedTransport {
        RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/public" else { return (200, Data("{}".utf8)) }
            onRequest()
            try await gate?.wait()
            return (200, Data("[]".utf8))
        }
    }

    /// サーバーが読ませないタイムラインは、読めないと伝え、購読をやめ、pull to refresh、電波の回復、前面に戻ったとき、再試行でも読まない。
    /// Fedibirdは、ローカルのタイムラインを空で返し、購読を断るため（docs/tabs.md）。
    @Test func unavailableFeedStopsLoadingAndStreaming() async throws {
        let requests = Mutex(0)
        let (model, display) = makeModel(feed: .local, transport: Self.localTransport { requests.withLock { $0 += 1 } })
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.isSubscribedToStreaming }
        // つながったときの補完が走っていれば、それが終わってから数え始める。
        try await waitUntil { model.runningTaskCount == 0 }
        let before = requests.withLock { $0 }

        model.streamingStateDidChange(.connected)
        #expect(display.streamingState == .connected)

        model.markUnavailableOnServer()

        #expect(display.contentState == .unavailable)
        #expect(display.streamingState == .some(nil))
        #expect(!model.isSubscribedToStreaming)
        model.streamingStateDidChange(.connected)
        #expect(display.streamingState == .some(nil), "購読していないのに、接続中と伝えました")
        _ = await model.refresh()
        model.recover()
        model.enterForeground()
        model.retry()
        model.setEnabled(false)
        model.setEnabled(true)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(requests.withLock { $0 } == before, "読めないタイムラインを再読み込みしました")
        #expect(!model.isSubscribedToStreaming)
        #expect(display.contentState == .unavailable)
    }

    /// 始める前に読めないと分かったタイムラインは、開いても読まない。
    @Test func unavailableFeedDoesNotStart() async throws {
        let requests = Mutex(0)
        let (model, display) = makeModel(feed: .local, transport: Self.localTransport { requests.withLock { $0 += 1 } })
        defer { model.stop() }

        model.markUnavailableOnServer()
        model.startIfNeeded()

        try await waitUntil { model.runningTaskCount == 0 }
        #expect(requests.withLock { $0 } == 0)
        #expect(display.contentState == .unavailable)
        #expect(!model.isSubscribedToStreaming)
    }

    /// 最初の読み込みの途中で読めないと分かったら、読み終えても、読み込み済みと出さず、購読もしない。
    @Test func unavailableDuringInitialLoadKeepsUnavailable() async throws {
        let requests = Mutex(0)
        let gate = Gate()
        let (model, display) = makeModel(feed: .local, transport: Self.localTransport(gate: gate) { requests.withLock { $0 += 1 } })
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 }

        model.markUnavailableOnServer()
        gate.open()

        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState == .unavailable)
        #expect(!model.isSubscribedToStreaming)
    }

    /// 作り直し中で投稿のないホームは、作り直し中と伝える。
    @Test func emptyRegeneratingHomeShowsRegenerating() async throws {
        let transport = RoutedTransport { _ in (206, Data("[]".utf8)) }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState != .loading }

        #expect(display.contentState == .regenerating)
    }

    /// 空のホームの補完で最新のページを読めたら、続けて読む補完が失敗しても、読めた投稿を画面に出す。
    @Test func latestPageIsShownWhenFollowingFillFails() async throws {
        let latestGate = Gate()
        let latestCount = Mutex(0)
        let sinceFails = FailOnce()
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/home" else { return (200, Data("{}".utf8)) }
            if request.url?.query()?.contains("since_id") == true {
                return sinceFails.shouldFail() ? (500, Data("{}".utf8)) : (200, Data("[]".utf8))
            }
            guard latestCount.withLock({ count in count += 1; return count }) > 1 else { return (200, Data("[]".utf8)) }
            try await latestGate.wait()
            return (200, try TimelineModelFixtures.body([2, 1]))
        }
        // 最新のページを読む補完は、つながったときの補完。
        let (model, display) = makeModel(transport: transport, hub: TimelineModelFixtures.hub(ScriptedConnector([])))
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { latestGate.waiterCount == 1 }
        // 最新のページを読んでいる間に補完を求め、読み終えたあと続けて読ませる。
        let refresh = Task { _ = await model.refresh() }
        try await waitUntil { model.fillWaiterCount == 1 && model.runningTaskCount == 1 }
        latestGate.open()
        await refresh.value

        #expect(display.statusIDs == ["2", "1"])
    }

    /// 届いた新着は、間隔をおいて挿入する。指で操作している間は、操作が終わるまで待つ。
    @Test func arrivalWaitsForInteractionToSettle() async throws {
        let firstMessage = Gate()
        let connector = ScriptedConnector([.init(messages: [try TimelineModelFixtures.updateMessage(2)], firstMessageGate: firstMessage)])
        let clock = TestClock()
        let tuning = TuningStore(defaults: nil)
        tuning.setValue(2, for: TuningCatalog.insertionInterval)
        let (model, display) = makeModel(transport: Self.homeTransport([1]), hub: TimelineModelFixtures.hub(connector), tuning: tuning, clock: clock)
        defer { model.stop() }

        model.startIfNeeded()
        // つながったときの補完まで終える。
        try await waitUntil { display.contentState == .loaded && model.isSubscribedToStreaming && display.catchUp?.attempt == 1 && display.catchUp?.phase == .idle && model.runningTaskCount == 0 }
        display.isUserInteracting = true
        firstMessage.open()
        try await waitUntil { clock.sleeperCount(remaining: .seconds(2)) >= 1 }
        #expect(display.statusIDs == ["1"], "間隔を待たずに挿入されました")

        clock.advance(by: .seconds(2))
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.statusIDs == ["1"], "操作の途中に挿入されました")

        display.isUserInteracting = false
        model.interactionDidSettle()
        #expect(display.statusIDs == ["2", "1"])
        #expect(display.entriesCalls.last?.base != nil, "挿入では、残る行の中身を変えていないと伝えます")
    }

    /// バックグラウンドから戻ったときは、切れていた間の補完を終えるまで、最上部にいても追従せず、一番上に見えていた行の位置を保つ。
    /// 補完を終えたあとに届いた新着は、また最上部で追従する。
    @Test func resumeFillKeepsTopRowUntilFillEnds() async throws {
        let fillIDs = Mutex<[Int]>([])
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/home" else { return (200, Data("{}".utf8)) }
            let query = request.url?.query() ?? ""
            let ids = query.contains("min_id") || query.contains("since_id") ? fillIDs.withLock { $0 } : [2, 1]
            return (200, try TimelineModelFixtures.body(ids))
        }
        let laterMessage = Gate()
        let connector = ScriptedConnector([.init(), .init(messages: [try TimelineModelFixtures.updateMessage(4)], firstMessageGate: laterMessage)])
        let clock = TestClock()
        let tuning = TuningStore(defaults: nil)
        tuning.setValue(2, for: TuningCatalog.insertionInterval)
        let (model, display) = makeModel(transport: transport, hub: TimelineModelFixtures.hub(connector), tuning: tuning, clock: clock)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && display.catchUp?.attempt == 1 && display.catchUp?.phase == .idle && model.runningTaskCount == 0 }
        display.anchorID = .status("2")
        model.enterBackground()
        fillIDs.withLock { $0 = [3] }
        model.enterForeground()
        try await waitUntil { display.statusIDs == ["3", "2", "1"] && model.runningTaskCount == 0 }
        #expect(display.entriesCalls.last?.anchorID == .status("2"), "補完で最上部に追従しました")

        laterMessage.open()
        try await clock.advance(afterSleeping: .seconds(2))
        try await waitUntil { display.statusIDs == ["4", "3", "2", "1"] }
        #expect(display.entriesCalls.last?.anchorID == nil, "補完を終えたあとも位置を保ち続けました")
    }

    /// 補完の最中に届いた新着の挿入が、補完を終えたあとになっても、位置を保って挿入する。
    @Test func arrivalDuringResumeFillInsertedAfterFillEndsKeepsTopRow() async throws {
        let fillGate = Gate()
        let fillCount = Mutex(0)
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/home" else { return (200, Data("{}".utf8)) }
            let query = request.url?.query() ?? ""
            guard query.contains("min_id") || query.contains("since_id") else { return (200, try TimelineModelFixtures.body([2, 1])) }
            if fillCount.withLock({ count in count += 1; return count }) > 1 {
                try await fillGate.wait()
            }
            return (200, Data("[]".utf8))
        }
        let connector = ScriptedConnector([.init(), .init(messages: [try TimelineModelFixtures.updateMessage(3)])])
        let clock = TestClock()
        let tuning = TuningStore(defaults: nil)
        tuning.setValue(2, for: TuningCatalog.insertionInterval)
        let (model, display) = makeModel(transport: transport, hub: TimelineModelFixtures.hub(connector), tuning: tuning, clock: clock)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && display.catchUp?.attempt == 1 && display.catchUp?.phase == .idle && model.runningTaskCount == 0 }
        display.anchorID = .status("2")
        model.enterBackground()
        model.enterForeground()
        try await waitUntil { fillGate.waiterCount == 1 && clock.sleeperCount == 1 }
        fillGate.open()
        try await waitUntil { display.catchUp?.attempt == 2 && display.catchUp?.phase == .idle && model.runningTaskCount == 1 }
        clock.advance(by: .seconds(2))
        try await waitUntil { display.statusIDs == ["3", "2", "1"] && model.runningTaskCount == 0 }

        #expect(display.entriesCalls.last?.anchorID == .status("2"), "補完を終えたあとの挿入で、最上部へ追従しました")
    }

    /// 戻る前から古い投稿を読んでいて、補完の途中で読み終えても、補完で入った新着に追従しない。
    @Test func olderLoadDuringResumeFillKeepsTopRow() async throws {
        let gapGate = Gate()
        let olderGate = Gate()
        let fillCount = Mutex(0)
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/timelines/home" else { return (200, Data("{}".utf8)) }
            let query = request.url?.query() ?? ""
            if query.contains("max_id") {
                // since_idの付いたものは補完がギャップを読む読み込み、付かないものは古い投稿の読み込み。
                try await (query.contains("since_id") ? gapGate : olderGate).wait()
                return (200, Data("[]".utf8))
            }
            if query.contains("since_id") {
                let count = fillCount.withLock { count in count += 1; return count }
                return (200, try TimelineModelFixtures.body(count == 1 ? [] : [3]))
            }
            return (200, try TimelineModelFixtures.body([2, 1]))
        }
        let (model, display) = makeModel(transport: transport, hub: TimelineModelFixtures.hub(ScriptedConnector([.init(), .init()])))
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && display.catchUp?.attempt == 1 && display.catchUp?.phase == .idle && model.runningTaskCount == 0 }
        display.anchorID = .status("2")
        model.approachEnd()
        try await waitUntil { olderGate.waiterCount == 1 }
        model.enterBackground()
        model.enterForeground()
        try await waitUntil { gapGate.waiterCount == 1 }
        olderGate.open()
        try await waitUntil { display.statusIDs == ["3", "2", "1"] }

        #expect(display.entriesCalls.last?.anchorID == .status("2"), "古い投稿の読み込みで、補完で入った新着に追従しました")
        gapGate.open()
        try await waitUntil { model.runningTaskCount == 0 }
    }

    /// 止めたあとに届いた失敗は、画面に何も伝えない。401をセッションへ知らせるのはクライアントで、閉じたセッションは受けない（`AccountSessionTests`）。
    @Test func stoppedModelIgnoresLateResults() async throws {
        let gate = Gate()
        let transport = RoutedTransport { _ in
            try await gate.wait()
            return (401, Data(#"{"error":"The access token is invalid"}"#.utf8))
        }
        let (model, display) = makeModel(transport: transport)

        model.startIfNeeded()
        // 既読位置と最新のページを並行に読むので、どちらも止まってから止める。
        try await waitUntil { gate.waiterCount >= 2 }
        let commandsBeforeStop = display.commandCount
        model.stop()
        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(display.commandCount == commandsBeforeStop)
    }

    /// バックグラウンドに入ったら、読み進めた既読位置を保存し、保存し終えるまでアプリを止めないよう頼む。
    @Test func enteringBackgroundSavesReadPositionWithBackgroundTime() async throws {
        let transport = Self.homeTransport([2, 1])
        let backgroundTime = BackgroundTimeRecorder()
        let (model, display) = makeModel(transport: transport, backgroundTime: backgroundTime)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.markRead([.status("2")])
        #expect(display.unreadCount == 0)
        model.enterBackground()
        #expect(backgroundTime.requestedNames == ["save home marker"])
        try await waitUntil { model.runningTaskCount == 0 }

        let saves = transport.requests(to: "/api/v1/markers").filter { $0.httpMethod == "POST" }
        #expect(saves.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) } == ["home%5Blast_read_id%5D=2"])
        #expect(backgroundTime.heldCount == 0)
        #expect(!model.isSubscribedToStreaming)
    }

    /// 保存している途中で頼んだ時間が尽きたら、次にバックグラウンドへ入ったときに頼み直す。
    @Test func expiredBackgroundTimeIsRequestedAgain() async throws {
        let gate = Gate()
        let home = Self.homeTransport([2, 1])
        let transport = RoutedTransport { request in
            if request.url?.path() == "/api/v1/markers", request.httpMethod == "POST" {
                try await gate.wait()
            }
            let response = try await home.send(request)
            return (response.1.statusCode, response.0)
        }
        let backgroundTime = BackgroundTimeRecorder()
        let (model, display) = makeModel(transport: transport, backgroundTime: backgroundTime)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.markRead([.status("2")])
        model.enterBackground()
        try await waitUntil { gate.waiterCount == 1 }
        backgroundTime.expireAll()
        model.enterForeground()
        model.enterBackground()

        #expect(backgroundTime.requestedNames == ["save home marker", "save home marker"])
        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(backgroundTime.heldCount == 0)
    }

    private static func markerSaves(_ transport: RoutedTransport) -> [String] {
        transport.requests(to: "/api/v1/markers").filter { $0.httpMethod == "POST" }.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
    }

    /// 操作の終わりを知らされなくても（マウスのホイールや新着のボタンで読み進めたとき）、読み進めなくなって決まった時間が経てば既読位置を保存する。
    /// 読み進めている間は待ち直し、まとめて1回だけ保存する。
    @Test func readPositionIsSavedAfterDelayWithoutSettle() async throws {
        let transport = Self.homeTransport([3, 2, 1])
        let clock = TestClock()
        let (model, display) = makeModel(transport: transport, clock: clock)
        defer { model.stop() }
        let delay = Duration.seconds(TuningCatalog.readPositionSaveDelay.defaultValue)

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.markRead([.status("1")])
        try await clock.advance(by: delay / 2, afterSleeping: delay)
        model.markRead([.status("2")])
        clock.advance(by: delay / 2)
        // 2つめに読み進めてからは、まだ決まった時間が経っていない。
        try await waitUntil { clock.sleeperCount(remaining: delay / 2) >= 1 }
        #expect(Self.markerSaves(transport).isEmpty, "読み進めている途中に保存しました")

        clock.advance(by: delay / 2)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.markerSaves(transport) == ["home%5Blast_read_id%5D=2"])
    }

    /// 遅れて届いた古い投稿が一番上にあり、その下のより新しい投稿を読んだときは、画面の既読の位置は進まないが、保存する既読位置は進む。
    /// そのときも、操作の終わりを知らされなくても、決まった時間が経てば保存する。
    @Test func readPositionIsSavedWhenOnlySavedIDAdvances() async throws {
        let transport = Self.homeTransport([14, 12, 10])
        let clock = TestClock()
        let (model, display) = makeModel(transport: transport, clock: clock)
        defer { model.stop() }
        let delay = Duration.seconds(TuningCatalog.readPositionSaveDelay.defaultValue)

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.receivePosted(try TimelineModelFixtures.status(11))
        try await waitUntil { display.statusIDs == ["11", "14", "12", "10"] && model.runningTaskCount == 0 }
        model.markRead([.status("11")])
        try await clock.advance(afterSleeping: delay)
        try await waitUntil { Self.markerSaves(transport).count >= 1 && model.runningTaskCount == 0 }
        #expect(Self.markerSaves(transport).count == 1)

        model.markRead([.status("14")])
        try await clock.advance(afterSleeping: delay)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.markerSaves(transport) == ["home%5Blast_read_id%5D=11", "home%5Blast_read_id%5D=14"])
    }

    /// 指のスクロールが止まったと知らされたら、待たずに保存し、待っていた保存はもう送らない。
    @Test func settleSavesWithoutWaitingAndOnlyOnce() async throws {
        let transport = Self.homeTransport([2, 1])
        let clock = TestClock()
        let (model, display) = makeModel(transport: transport, clock: clock)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.markRead([.status("2")])
        model.interactionDidSettle()
        try await waitUntil { Self.markerSaves(transport).count >= 1 && clock.sleeperCount(remaining: .seconds(TuningCatalog.readPositionSaveDelay.defaultValue)) >= 1 }
        #expect(Self.markerSaves(transport).count == 1)
        clock.advance(by: .seconds(TuningCatalog.readPositionSaveDelay.defaultValue))
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(Self.markerSaves(transport) == ["home%5Blast_read_id%5D=2"])
    }

    /// `saveReadPosition()`は待たずに保存を始め、送り終えるまで返らない。ストリーミングは切らない。
    @Test func saveReadPositionWaitsUntilSaved() async throws {
        let gate = Gate()
        let home = Self.homeTransport([2, 1])
        let transport = RoutedTransport { request in
            if request.url?.path() == "/api/v1/markers", request.httpMethod == "POST" {
                try await gate.wait()
            }
            let response = try await home.send(request)
            return (response.1.statusCode, response.0)
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.markRead([.status("2")])

        let finished = Mutex(false)
        let saving = Task {
            await model.saveReadPosition()
            finished.withLock { $0 = true }
        }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(!finished.withLock { $0 }, "送り終える前に返りました")
        gate.open()
        await saving.value

        #expect(Self.markerSaves(transport) == ["home%5Blast_read_id%5D=2"])
        #expect(model.isSubscribedToStreaming)
    }

    /// ストリーミングで新着を受け取るタイムラインでは、`setShown`を呼んでも間隔をおいて再読み込みしない。
    @Test func setShownDoesNotPollStreamedFeeds() async throws {
        let transport = Self.homeTransport([2, 1])
        let clock = TestClock()
        let (model, display) = makeModel(transport: transport, clock: clock)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        let loads = transport.requests(to: "/api/v1/timelines/home").count

        model.setVisible(true)

        #expect(model.runningTaskCount == 0)
        #expect(clock.sleeperCount == 0)
        #expect(transport.requests(to: "/api/v1/timelines/home").count == loads)
    }

    /// ミュートしたハッシュタグとユーザーの投稿は、タイムラインから除く。ユーザーのハッシュタグのタイムラインはその人の投稿だけを並べるので、どちらをミュートしても除かない。
    @Test(arguments: [TimelineFeed.home, .hashtag(name: "scia"), .accountHashtag(accountID: "2", name: "scia")], [true, false])
    func mutingKeepsAccountHashtag(feed: TimelineFeed, mutesAuthor: Bool) async throws {
        let status = Status(
            id: "1",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: "<p>#scia</p>",
            spoilerText: "",
            url: nil,
            tags: [Tag(name: "scia", url: nil)]
        )
        let page = try TimelineModelFixtures.body([status])
        let transport = RoutedTransport { request in
            let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            return (200, query.contains { ["max_id", "min_id", "since_id"].contains($0.name) } ? Data("[]".utf8) : page)
        }
        let (model, display) = makeModel(feed: feed, transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.statusIDs == ["1"] }

        if mutesAuthor {
            model.setAccount(Relationship(id: "2", muting: true))
        } else {
            model.setTag("Scia", excluded: true)
        }

        #expect(display.statusIDs == (feed.isAccountHashtag ? ["1"] : []))
    }

    /// ユーザーのハッシュタグのタイムラインは、画面に出たら新着を読み、出ている間は間隔をおいて再読み込みする。見えなくなったらやめる。
    @Test func setShownPollsAccountHashtag() async throws {
        let transport = RoutedTransport { request in
            guard request.url?.path() == "/api/v1/accounts/2/statuses" else { return (404, Data(#"{"error":"Not found"}"#.utf8)) }
            return (200, Data("[]".utf8))
        }
        let clock = TestClock()
        let (model, display) = makeModel(feed: .accountHashtag(accountID: "2", name: "scia"), transport: transport, clock: clock)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        let loads = transport.requests(to: "/api/v1/accounts/2/statuses").count

        model.setVisible(true)
        try await waitUntil { transport.requests(to: "/api/v1/accounts/2/statuses").count >= loads + 1 && clock.sleeperCount(remaining: .seconds(TuningCatalog.shownFeedPollingInterval.defaultValue)) >= 1 }
        #expect(transport.requests(to: "/api/v1/accounts/2/statuses").count == loads + 1)
        clock.advance(by: .seconds(TuningCatalog.shownFeedPollingInterval.defaultValue))
        try await waitUntil { transport.requests(to: "/api/v1/accounts/2/statuses").count >= loads + 2 }
        #expect(transport.requests(to: "/api/v1/accounts/2/statuses").count == loads + 2)

        model.setVisible(false)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(clock.sleeperCount == 0)
    }
}
