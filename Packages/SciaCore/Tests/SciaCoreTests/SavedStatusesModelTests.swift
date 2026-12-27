import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

@MainActor
@Suite(.serialized)
struct SavedStatusesModelTests {
    /// ブックマークを、呼ばれた順に`pages`のページで返す。足りなければ最後のページを返す。
    private static func transport(_ pages: [[Status]], failsFirst: Bool = false) -> RoutedTransport {
        let index = Mutex(failsFirst ? -1 : 0)
        return RoutedTransport { _ in
            let page = index.withLock { index in
                defer { index += 1 }
                return index
            }
            guard page >= 0 else { return (422, Data(#"{"error":"Unprocessable"}"#.utf8)) }
            return (200, try TimelineModelFixtures.body(pages[min(page, pages.count - 1)]))
        }
    }

    private static func saved(_ ids: [Int]) throws -> [Status] {
        try ids.map { try TimelineModelFixtures.status($0).settingBookmarked(true) }
    }

    private func makeModel(transport: RoutedTransport) -> (SavedStatusesModel, RecordingTimelineDisplay) {
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        return (model, display)
    }

    /// タブを選んだら最新のページを読み、先頭に足しても、表示領域の上端にかかっている行の位置を保つ。
    @Test func showingReadsNewestKeepingCurrentAnchor() async throws {
        let (model, display) = makeModel(transport: Self.transport([try Self.saved([2, 1]), try Self.saved([3, 2, 1])]))
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        #expect(display.statusIDs == ["2", "1"])
        display.anchorID = .status("2")

        model.setTabSelected(true)
        try await waitUntil { display.statusIDs == ["3", "2", "1"] }
        #expect(display.entriesCalls.last?.anchorID == .status("2"))
        #expect(display.footerState == model.footerState)
    }

    /// タブを選ぶたびに最新のページを読むが、最初のページか、前に頼んだ最新のページをまだ読んでいれば、重ねて頼まない。
    @Test func showingRepeatedlyReadsNewestOnce() async throws {
        let gate = Gate()
        let server = ListServer(.bookmarks) { _ in
            try await gate.wait()
            return .page
        }
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: server), tasks: TaskScope())
        defer { model.stop() }
        model.startIfNeeded()
        model.setTabSelected(true)
        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(server.requestCount(.newest) == 1)

        let newest = Gate()
        server.answer { _ in
            try await newest.wait()
            return .page
        }
        [false, true, false, true].forEach(model.setTabSelected)
        newest.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(server.requestCount(.newest) == 2)
    }

    /// 続きを読めなかったまま、そのタブを選び直したら、最新のページを読み、続きも再読み込みする。続きをまた読めなくても、最新のページの分は足す。
    @Test(arguments: [true, false])
    func returningToAppReadsNewestAndRetriesOlder(olderRecovers: Bool) async throws {
        let server = ListServer(.bookmarks, maxPageSize: 2) { $0.position == .older ? .refused : .page }
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: server), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.startIfNeeded()
        model.setTabSelected(true)
        try await waitUntil { display.statusIDs == ["1000", "999"] && model.runningTaskCount == 0 }
        model.approachEnd()
        try await waitUntil { display.footerState.isFailed && model.runningTaskCount == 0 }

        server.grow(to: 1001)
        if olderRecovers {
            server.answer { _ in .page }
        }
        model.enterForeground()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(display.statusIDs == ["1001", "1000", "999"] + (olderRecovers ? ["998", "997"] : []))
        #expect(display.footerState.isFailed == !olderRecovers)
    }

    /// 0件まで読めたあとの再読み込みに失敗したまま、アプリに戻るか、ほかのタブから戻ったら、最初のページを1回だけ読む。
    /// アプリに戻ったときは、ほかのタブを選んでいても読み、読み込み中の表示に替える。
    @Test(arguments: [(true, true), (true, false), (false, false)])
    func returningReadsFailedReloadOnce(toApp: Bool, isTabSelected: Bool) async throws {
        let server = ListServer(.bookmarks) { $0.ordinal == 1 ? .lastPage([]) : .refused }
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: server), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.setTabSelected(isTabSelected)
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.retry()
        try await waitUntil { display.contentState.failure != nil && model.runningTaskCount == 0 }

        server.answer { _ in .page }
        if toApp { model.enterForeground() } else { model.setTabSelected(true) }
        #expect((display.contentState == .loading) == toApp)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState == .loaded)
        #expect(!display.statusIDs.isEmpty)
        #expect(server.requestCount(.newest) == 3)
    }

    /// 引いている間にアプリに戻っても、引いて読んだ分を並べられた画面が頼んだ続きは読む。
    @Test func followingPageIsReadAfterReturningDuringRefresh() async throws {
        let server = ListServer(.bookmarks, maxPageSize: 2) { _ in .lastPage([]) }
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: server), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.setTabSelected(true)
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }

        server.answer { _ in .page }
        display.onceWhenShowingEntries = { model.approachEnd() }
        let refresh = Task.immediate { _ = await model.refresh() }
        model.enterForeground()
        await refresh.value
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.statusIDs == ["1000", "999", "998", "997"])
    }

    /// 見ていない間に外したら、すぐタイムラインから消す。見ている間は、付け直せるよう残す。
    @Test func unsavingPrunesOnlyWhileHidden() async throws {
        let (model, display) = makeModel(transport: Self.transport([try Self.saved([2, 1])]))
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }

        model.setTabSelected(true)
        try await waitUntil { model.runningTaskCount == 0 }
        // 選択したときにブックマークを外し、サーバーが受け付けたら知らせる。StatusInteractionsと同じ順に送る。
        model.updateStatus("2") { $0.settingBookmarked(false) }
        model.statusDidSettle(.bookmark, try TimelineModelFixtures.status(2).settingBookmarked(false))
        #expect(display.statusIDs == ["2", "1"], "見ている間に外した行を消しました")

        model.setTabSelected(false)
        #expect(display.statusIDs == ["1"])

        model.updateStatus("1") { $0.settingBookmarked(false) }
        model.statusDidSettle(.bookmark, try TimelineModelFixtures.status(1).settingBookmarked(false))
        #expect(display.statusIDs.isEmpty)
    }

    /// ハッシュタグをミュートしても、保存した投稿は並んだままにする。
    @Test func mutingTagKeepsSavedStatuses() async throws {
        let status = Status(
            id: "1",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: "<p>#scia</p>",
            spoilerText: "",
            url: nil,
            tags: [Tag(name: "scia", url: nil)]
        )
        let (model, display) = makeModel(transport: Self.transport([[status.settingBookmarked(true)]]))
        defer { model.stop() }
        let statuses = SessionStatuses()
        statuses.register(model)
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }

        statuses.setTag("scia", excluded: true)

        #expect(display.statusIDs == ["1"])
    }

    /// 最初の読み込みに失敗したら、モデルが失敗を保持していて、pull to refreshでやり直す。
    @Test func refreshRetriesFailedInitialLoad() async throws {
        let (model, display) = makeModel(transport: Self.transport([try Self.saved([1])], failsFirst: true))
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        guard case .failed = display.contentState else {
            Issue.record("最初の読み込みの失敗を伝えていません: \(display.contentState)")
            return
        }

        _ = await model.refresh()
        #expect(display.contentState == .loaded)
        #expect(display.statusIDs == ["1"])
    }

    /// 1件もないときの「再読み込み」は、最初から再読み込みする。ほかの端末で付けた分を、タブを開き直さずに読めるようにする。
    @Test func retryReloadsWhenEmpty() async throws {
        let (model, display) = makeModel(transport: Self.transport([[], try Self.saved([1])]))
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        #expect(display.statusIDs.isEmpty)

        model.retry()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState == .loaded)
        #expect(display.statusIDs == ["1"])
    }

    /// タブを選んだときの読み込みの最中に「再読み込み」を選択したら、その読み込みに任せて重ねて読まない。読み込み中の表示のまま残さない。
    @Test func retryDuringRefreshDoesNotLeaveLoading() async throws {
        let refreshing = Gate()
        let calls = Mutex(0)
        let later = try TimelineModelFixtures.body(try Self.saved([1]))
        let transport = RoutedTransport { _ in
            let call = calls.withLock { count in
                defer { count += 1 }
                return count
            }
            guard call > 0 else { return (200, try TimelineModelFixtures.body([Status]())) }
            try await refreshing.wait()
            return (200, later)
        }
        let (model, display) = makeModel(transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        model.setTabSelected(true)
        try await waitUntil { refreshing.waiterCount == 1 }

        model.retry()
        refreshing.open()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(display.contentState == .loaded)
        #expect(display.statusIDs == ["1"])
        #expect(calls.withLock { $0 } == 2)
    }

    /// 一覧を読んでいる途中に、ほかのタブから戻るかアプリに戻る。
    private func comeBack(to model: SavedStatusesModel, app: Bool) {
        if app {
            model.enterForeground()
        } else {
            model.setTabSelected(false)
            model.setTabSelected(true)
        }
    }

    private func makeSelectedModel(_ server: ListServer) -> (SavedStatusesModel, RecordingTimelineDisplay) {
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: server), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        model.startIfNeeded()
        model.setTabSelected(true)
        return (model, display)
    }

    /// 0件の一覧を再読み込みしている途中に、ほかのタブから戻るかアプリに戻っても、重ねて読まず、再読み込みの結果に任せる。読めなければ、そこで理由を出す。
    @Test(arguments: [true, false], [true, false])
    func returningWhileReloadingDoesNotReadTwice(toApp: Bool, fails: Bool) async throws {
        let server = ListServer(.bookmarks) { _ in .lastPage([]) }
        let (model, display) = makeSelectedModel(server)
        defer { model.stop() }
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        let reload = Gate(), sent = server.requestCount(.newest)
        server.answer { _ in
            try await reload.wait()
            return fails ? .refused : .page
        }
        model.retry()
        try await waitUntil { reload.waiterCount == 1 }

        comeBack(to: model, app: toApp)
        #expect(display.contentState == .loading)
        reload.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect((display.contentState.failure != nil) == fails)
        #expect(display.statusIDs.isEmpty == fails)
        #expect(server.requestCount(.newest) == sent + 1)
    }

    /// 引いている途中に、ほかのタブから戻るかアプリに戻っても、最新を重ねて読まない。
    @Test(arguments: [true, false])
    func returningDuringRefreshDoesNotReadTwice(toApp: Bool) async throws {
        let server = ListServer(.bookmarks)
        let (model, display) = makeSelectedModel(server)
        defer { model.stop() }
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        let newest = Gate(), sent = server.requestCount(.newest)
        server.grow(to: server.newest + 1)
        server.answer { _ in
            try await newest.wait()
            return .page
        }
        let refresh = Task { _ = await model.refresh() }
        try await waitUntil { newest.waiterCount == 1 }

        comeBack(to: model, app: toApp)
        newest.open()
        await refresh.value
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.statusIDs.first == "1001")
        #expect(server.requestCount(.newest) == sent + 1)
    }

    /// 再読み込みに失敗したままほかのタブから戻ると、失敗を残したまま読む。読み終える前にアプリに戻るか電波が戻るか「再読み込み」を選択しても、重ねて読まず、読み込み中の表示に替える。0件でも、読めたら読み込み中のまま残さない。
    /// 電波が戻る前に送った分は、戻ったあとに失敗することがある。電波が戻ったときに任せた分だけは、読めなければもう一度読む。
    @Test(arguments: [0, 1, 2], [true, false])
    func retryingWhileReadingDoesNotReadTwice(trigger: Int, fails: Bool) async throws {
        let server = ListServer(.bookmarks) { $0.ordinal == 1 ? .lastPage([]) : .refused }
        let model = SavedStatusesModel(kind: .bookmarks, client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: server), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded && model.runningTaskCount == 0 }
        model.retry()
        try await waitUntil { display.contentState.failure != nil && model.runningTaskCount == 0 }
        let newest = Gate(), sent = server.requestCount(.newest)
        server.answer { request in
            try await newest.wait()
            return fails && request.ordinal == sent + 1 ? .refused : .lastPage([])
        }
        model.setTabSelected(true)
        try await waitUntil { newest.waiterCount == 1 }
        #expect(display.contentState.failure != nil)

        let readsAgain = trigger == 1 && fails
        switch trigger {
        case 0: model.enterForeground()
        case 1: model.recover()
        default: model.retry()
        }
        #expect(display.contentState == .loading)
        newest.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect((display.contentState.failure != nil) == (fails && !readsAgain))
        #expect((display.contentState == .loaded) == (!fails || readsAgain))
        #expect(server.requestCount(.newest) == sent + (readsAgain ? 2 : 1))
    }

    /// 続きを読めなかったままアプリに戻ったら、続きを先に読む。続きをまた読めず、最新の応答を待つ間に「再試行」を選択しても、最新を待たずに続きを読み、最新はそのあとにもう一度読む。
    @Test(arguments: [true, false])
    func olderPageIsReadBeforeNewestOnReturning(retries: Bool) async throws {
        let server = ListServer(.bookmarks, maxPageSize: 2) { $0.position == .older ? .refused : .page }
        let (model, display) = makeSelectedModel(server)
        defer { model.stop() }
        try await waitUntil { display.statusIDs == ["1000", "999"] && model.runningTaskCount == 0 }
        model.approachEnd()
        try await waitUntil { display.footerState.isFailed && model.runningTaskCount == 0 }

        server.grow(to: 1001)
        let newest = Gate()
        server.answer { request in
            if request.position == .older { return retries && request.ordinal == 2 ? .refused : .page }
            try await newest.wait()
            return .page
        }
        model.enterForeground()
        if retries {
            try await waitUntil { newest.waiterCount == 1 && display.footerState.isFailed }
            model.retry()
            #expect(display.footerState == .loading)
        }
        try await waitUntil { display.statusIDs == ["1000", "999", "998", "997"] }

        newest.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.statusIDs == ["1001", "1000", "999", "998", "997"])
        #expect(display.footerState == .idle)
    }

    /// 引用した投稿のタイムラインでは、引用を取り消した行を、見ている間でも、閉じる動きで消す。取り消しは戻せないため。
    @Test func revokedQuoteIsRemovedWhileShown() async throws {
        let quoted = try TimelineModelFixtures.status(1)
        let quoting = try [3, 2].map { try TimelineModelFixtures.status($0).replacingQuote(Quote(state: "accepted", quotedStatus: quoted)) }
        let transport = Self.transport([quoting])
        let model = SavedStatusesModel(kind: .quotes(of: "1"), client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        model.setTabSelected(true)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(transport.requests.first?.url?.path() == "/api/v1/statuses/1/quotes")

        model.updateStatus("3") { $0.replacingQuote(Quote(state: "revoked")) }
        model.quoteWasRevoked(by: "3")

        #expect(display.statusIDs == ["2"])
        #expect(display.entriesCalls.last?.animatesRemoval == true)
    }

    /// 再読み込みしている間に引用を取り消したら、取り消す前の中身で遅れて届いたページから、その行を戻さない。
    @Test func refreshInFlightDoesNotRestoreRevokedQuote() async throws {
        let quoted = try TimelineModelFixtures.status(1)
        let quoting = try TimelineModelFixtures.status(2).replacingQuote(Quote(state: "accepted", quotedStatus: quoted))
        let staleResponse = Gate()
        let reads = Mutex(0)
        let transport = RoutedTransport { _ in
            let count = reads.withLock { count in
                count += 1
                return count
            }
            if count == 2 { try await staleResponse.wait() }
            return (200, try TimelineModelFixtures.body([quoting]))
        }
        let model = SavedStatusesModel(kind: .quotes(of: "1"), client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }
        model.setTabSelected(true)
        try await waitUntil { staleResponse.waiterCount == 1 }

        model.updateStatus("2") { $0.replacingQuote(Quote(state: "revoked")) }
        model.quoteWasRevoked(by: "2")
        #expect(display.statusIDs.isEmpty)
        staleResponse.open()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(display.statusIDs.isEmpty)
    }

    /// 最初の読み込みの間に、まだ読んでいない引用を取り消したら、遅れて届いたページから、その投稿を出さない。
    @Test func revokingBeforeFirstPageArrivesKeepsQuoteOut() async throws {
        let quoted = try TimelineModelFixtures.status(1)
        let quoting = try [3, 2].map { try TimelineModelFixtures.status($0).replacingQuote(Quote(state: "accepted", quotedStatus: quoted)) }
        let firstResponse = Gate()
        let transport = RoutedTransport { _ in
            try await firstResponse.wait()
            return (200, try TimelineModelFixtures.body(quoting))
        }
        let model = SavedStatusesModel(kind: .quotes(of: "1"), client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { firstResponse.waiterCount == 1 }

        model.quoteWasRevoked(by: "3")
        firstResponse.open()
        try await waitUntil { display.contentState == .loaded }

        #expect(display.statusIDs == ["2"])
    }

    /// 引用元の人をミュートしていると、サーバーは認められた引用にも`muted_account`を返す。その投稿は、お気に入りなどで中身を変えても、タイムラインに残す。
    @Test func quoteOfMutedAccountStaysAfterUpdate() async throws {
        let muted = try [3, 2].map { try TimelineModelFixtures.status($0).replacingQuote(Quote(state: "muted_account", quotedStatusID: "1")) }
        let model = SavedStatusesModel(kind: .quotes(of: "1"), client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: Self.transport([muted])), tasks: TaskScope())
        let display = RecordingTimelineDisplay()
        model.display = display
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { display.contentState == .loaded }

        model.updateStatus("3") { $0.settingFavourited(true) }

        #expect(display.statusIDs == ["3", "2"])
    }
}
