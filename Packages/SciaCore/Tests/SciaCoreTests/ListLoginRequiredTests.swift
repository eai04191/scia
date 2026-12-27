import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// トークンが無効と分かって止まった一覧が、読めた行を残し、読めなかったところに、ログインし直すと読めることを出すこと。どの一覧のモデルにも同じ決まりを当てはめる。
@Suite(.serialized, .scratch)
@MainActor
struct ListLoginRequiredTests {
    private let account = RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false)
    private var reason: ErrorPresentation { .loginRequired(account) }

    // MARK: - 中央と末尾

    /// 最初のページを読んでいる途中に止まっても、読み込み中のまま残さない。走っている読み込みを続ける一覧では、届いたところで並べ、末尾に理由を出す。
    @Test(arguments: TestedList.allCases)
    func stoppingWhileLoadingShowsReason(list: TestedList) async throws {
        let gate = Gate()
        let server = ListServer(list) { _ in
            try await gate.wait()
            return .page
        }
        let model = list.makeModel(server)
        model.start()
        try await waitUntil { gate.waiterCount >= 1 }

        model.stopUntilLogin(as: account)
        #expect(model.display.contentState == .failed(reason))
        #expect(model.display.footerState == .idle)
        gate.open()
        try await waitUntil { model.tasks.runningCount == 0 }
        let isShown = TestedList.finishingLoadsAfterLogout.contains(list)
        #expect(model.display.entries.isEmpty == !isShown)
        #expect(model.display.contentState == (isShown ? .loaded : .failed(reason)))
        #expect(model.display.footerState == (isShown ? .failed(reason) : .idle))
    }

    /// 一度も開いていない一覧でも、開いたときにつないだ画面に理由が出る。
    @Test(arguments: TestedList.allCases)
    func unopenedListShowsReason(list: TestedList) {
        let server = ListServer(list)
        let model = list.makeModel(server)
        model.stopUntilLogin(as: account)

        let opened = RecordingTimelineDisplay()
        model.model.display = opened
        model.start()
        #expect(opened.contentState == .failed(reason))
        #expect(server.requestCount(.newest) == 0)
    }

    /// 0件まで読み終えた一覧でも、もう新しい行を読めないので、行がないことの代わりに理由を出す。
    @Test(arguments: TestedList.allCases)
    func emptyListShowsReason(list: TestedList) async throws {
        let model = list.makeModel(ListServer(list) { _ in .lastPage([]) })
        model.start()
        try await waitUntil { model.display.contentState == .loaded && model.tasks.runningCount == 0 }

        model.stopUntilLogin(as: account)
        #expect(model.display.contentState == .failed(reason))
    }

    /// 続きを読んでいる途中に止まったら、読めた行を残し、末尾に理由を出す。走っている読み込みを続ける一覧では、届いたところで足す。
    /// - Parameter hasSent: 続きのリクエストを送ってから止まるか。送る前に止まったら、頼んだ処理は始まらずに終わる。
    @Test(arguments: TestedList.allCases, [true, false])
    func stoppingWhileLoadingOlderShowsReasonAtEnd(list: TestedList, hasSent: Bool) async throws {
        let gate = Gate()
        let server = ListServer(list)
        let model = list.makeModel(server)
        try await model.load()
        let rows = model.display.entries
        server.answer { _ in
            try await gate.wait()
            return .page
        }
        model.approachEnd()
        if hasSent {
            try await waitUntil { gate.waiterCount >= 1 }
        }

        model.stopUntilLogin(as: account)
        #expect(model.display.footerState == .failed(reason))
        gate.open()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(model.display.footerState == .failed(reason))
        #expect(model.display.contentState == .loaded)
        #expect(Array(model.display.entries.prefix(rows.count)) == rows)
        #expect((model.display.entries.count > rows.count) == (hasSent && TestedList.finishingLoadsAfterLogout.contains(list)))

        // 再試行しても、もう読まない。
        let sent = server.requestCount(.older)
        model.model.retry()
        model.approachEnd()
        await model.refresh()
        #expect(model.display.footerState == .failed(reason))
        #expect(server.requestCount(.older) == sent)
        #expect(server.requestCount(.newest) == 1)
    }

    /// 続きがあるまま止まったら、続きを頼んでいなくても、末尾に理由を出す。
    @Test(arguments: TestedList.allCases)
    func listWithOlderRowsShowsReasonAtEnd(list: TestedList) async throws {
        let model = list.makeModel(ListServer(list))
        try await model.load()
        model.stopUntilLogin(as: account)
        #expect(model.display.footerState == .failed(reason))
        #expect(model.display.contentState == .loaded)
    }

    /// 並びの終わりまで読んだ末尾は、ログインし直しても続きがないので、そのままにする。
    @Test(arguments: [TestedList.home, .notifications, .notificationRequests, .accountNotifications, .followers, .profile])
    func reachedEndStays(list: TestedList) async throws {
        let model = list.makeModel(ListServer(list) { $0.position == .newest ? .lastPage([2, 1]) : .lastPage([]) })
        try await model.load()
        model.approachEnd()
        try await waitUntil { model.display.footerState == .reachedEnd && model.tasks.runningCount == 0 }

        model.stopUntilLogin(as: account)
        #expect(model.display.footerState == .reachedEnd)
        #expect(model.display.contentState == .loaded)
    }

    /// 画面を外して止めた一覧には、そのあとログアウトされたと分かっても、末尾へ近づいても、何も伝えない。
    @Test(arguments: TestedList.allCases)
    func closedListIsNotTold(list: TestedList) async throws {
        let model = list.makeModel(ListServer(list))
        try await model.load()
        model.stop()
        let count = model.display.commandCount

        model.stopUntilLogin(as: account)
        model.selectGap("999")
        model.approachEnd()
        #expect(model.display.commandCount == count)
    }

    // MARK: - ギャップ

    private func loadWithTwoGaps(_ list: TestedList) async throws -> (ListModelDriver, ListServer) {
        let server = ListServer(list)
        let model = list.makeModel(server)
        try await model.load()
        while model.display.gapIDs.count < 2 {
            server.grow(to: server.newest + 400)
            await model.refresh()
        }
        return (model, server)
    }

    /// 止まったあとにギャップの行を選択したら、その行にだけ理由を出す。選択していない行は変えない。
    @Test(arguments: TestedList.withGaps)
    func selectedGapShowsReason(list: TestedList) async throws {
        let (model, server) = try await loadWithTwoGaps(list)
        let sent = server.requestCount(.bounded)
        let gaps = model.display.gapIDs
        model.stopUntilLogin(as: account)
        #expect(model.display.gapFailures.isEmpty)

        model.selectGap(gaps[0])
        #expect(model.display.gapFailures == [gaps[0]: reason])
        #expect(model.display.loadingGapIDs.isEmpty)
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(server.requestCount(.bounded) == sent)

        model.selectGap(gaps[1])
        #expect(model.display.gapFailures == [gaps[0]: reason, gaps[1]: reason])
    }

    /// ギャップを読んでいる途中に止まったら、読み込み中のまま残さず、選択する前の行に戻す。走っている読み込みを続ける一覧では、届いたところで足す。
    @Test(arguments: TestedList.withGaps)
    func gapStopsLoading(list: TestedList) async throws {
        let (model, server) = try await loadWithTwoGaps(list)
        let gap = model.display.gapIDs[0]
        let gate = Gate()
        server.answer { _ in
            try await gate.wait()
            return .page
        }
        model.selectGap(gap)
        try await waitUntil { gate.waiterCount >= 1 }
        try #require(model.display.loadingGapIDs == [gap])

        let count = model.display.entries.count
        model.stopUntilLogin(as: account)
        #expect(model.display.loadingGapIDs.isEmpty)
        gate.open()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(model.display.loadingGapIDs.isEmpty)
        #expect(model.display.gapFailures.isEmpty)
        #expect((model.display.entries.count > count) == TestedList.finishingLoadsAfterLogout.contains(list))
    }

    // MARK: - 401で断られた読み込み

    /// 読み込みそのものが401で断られたときも、401の文と番号ではなく、ログインし直すと読めることを出す。
    @Test(arguments: TestedList.allCases)
    func rejectedLoadShowsReason(list: TestedList) async throws {
        let server = ListServer(list) { _ in .loggedOut }
        let model = list.makeModel(server)
        defer { model.stop() }
        model.start()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(model.display.contentState == .failed(reason))

        server.answer { _ in .page }
        model.model.retry()
        try await waitUntil { model.display.contentState == .loaded && model.tasks.runningCount == 0 }
        server.answer { _ in .loggedOut }
        model.approachEnd()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(model.display.footerState == .failed(reason))
    }

    /// ギャップの読み込みが401で断られた行も同じ。
    @Test(arguments: TestedList.withGaps)
    func rejectedGapShowsReason(list: TestedList) async throws {
        let (model, server) = try await loadWithTwoGaps(list)
        defer { model.stop() }
        let gap = model.display.gapIDs[0]
        server.answer { _ in .loggedOut }
        model.selectGap(gap)
        try await waitUntil { model.display.gapFailures[gap] != nil }
        #expect(model.display.gapFailures == [gap: reason])
    }

    /// サーバーが401で断ったら、セッションに登録した一覧は、断られた一覧も、読んでいた一覧も、まだ開いていない一覧も、あとから作った一覧も、理由を出す。
    @Test func everyListOfSessionShowsReason() async throws {
        let gate = Gate()
        let transport = RoutedTransport { request in
            if request.url?.path() != "/api/v1/timelines/home" { try await gate.wait() }
            return (401, Data(#"{"error":"The access token was revoked"}"#.utf8))
        }
        let session = AccountSession.testing(transport: transport)
        defer { session.close() }
        let now = { Date(timeIntervalSince1970: 1_800_000_000) }
        let policy = NotificationPolicyModel(client: session.client, tasks: session.tasks)
        func makeLists() -> [any TimelineModel] {
            let notifications = NotificationsModel(session: session, tuning: TuningStore(defaults: nil), clock: TestClock(), now: now)
            return [
                FeedTimelineModel(feed: .home, session: session, tuning: TuningStore(defaults: nil), clock: TestClock(), now: now),
                notifications,
                SavedStatusesModel(kind: .bookmarks, session: session),
                FollowedTagsModel(session: session),
                AccountListModel(kind: .followers(accountID: "2"), session: session),
                SearchModel(input: .text("猫"), category: .statuses, session: session),
                NotificationRequestsModel(policy: policy, notifications: notifications, session: session),
                AccountNotificationsModel(accountID: "2", session: session),
                ProfileModel(account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil), session: session, readsNewWhileShown: false),
            ]
        }
        let loading = makeLists(), unopened = makeLists()
        let displays = loading.map { model in
            let display = RecordingTimelineDisplay()
            model.display = display
            return display
        }
        for model in loading.dropFirst() {
            model.startIfNeeded()
        }
        try await waitUntil { gate.waiterCount >= loading.count - 1 }
        loading[0].startIfNeeded()
        try await waitUntil { session.authorization.state == .invalid }

        for (model, display) in zip(loading, displays) {
            #expect(display.contentState == .failed(reason), "\(type(of: model))")
        }
        for model in unopened + makeLists() {
            let display = RecordingTimelineDisplay()
            model.display = display
            #expect(display.contentState == .failed(reason), "\(type(of: model))")
        }
    }

    // MARK: - 画面への渡し方

    /// 止まったあとに最後の行が除かれたら、理由を末尾から中央へ移す。
    @Test func reasonMovesToCenterWhenLastRowIsRemoved() throws {
        let presenter = TimelinePresenter()
        let display = RecordingTimelineDisplay()
        presenter.display = display
        presenter.show([.status(try TimelineModelFixtures.status(1))], cause: .background, footer: .idle)
        presenter.setContentState(.loaded)
        presenter.showLoginRequired(for: account)
        try #require(display.footerState == .failed(reason) && display.contentState == .loaded)

        presenter.show([], cause: .userAction)
        #expect(display.contentState == .failed(reason))
        #expect(display.footerState == .idle)
    }

    /// サーバーが読ませない一覧は、ログインし直しても読めないので、そのままにする。
    @Test func unavailableListStaysUnavailable() {
        let presenter = TimelinePresenter()
        let display = RecordingTimelineDisplay()
        presenter.display = display
        presenter.setContentState(.unavailable)
        presenter.setFooterState(.idle)

        presenter.showLoginRequired(for: account)
        #expect(display.contentState == .unavailable)
        #expect(display.footerState == .idle)
    }

    /// 再試行のボタンは「ログインし直す」に、選択すると再試行する行の文は、再試行すると書かないものに替わる。
    @Test func textsDoNotOfferRetry() {
        let other = ErrorPresentation(URLError(.notConnectedToInternet))
        #expect(TimelineScreenTexts.recovery(from: reason) == NoticeTexts.logIn)
        #expect(TimelineScreenTexts.recovery(from: other) == TimelineScreenTexts.retry)
        #expect(TimelineScreenTexts.rowFailure(reason) == TimelineScreenTexts.loadFailure)
        #expect(TimelineScreenTexts.rowFailure(other) != TimelineScreenTexts.loadFailure)
    }
}
