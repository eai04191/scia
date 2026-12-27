import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 予約投稿のタイムラインの読み込みと操作。決まりはdocs/tabs.mdの「予約投稿」にある。
@MainActor
@Suite(.serialized, .scratch)
struct ScheduledStatusesModelTests {
    /// モデルが始める処理の親。手放すと閉じるので、テストの間は持っておく。
    private let tasks = TaskScope()

    /// 予約投稿のタイムラインの画面の偽物。送られた並びと状態を記録する。
    private final class RecordingDisplay: ScheduledStatusesDisplay {
        var account: Account?
        private(set) var statusesCalls: [(ids: [String], animatingChanges: Bool)] = []
        private(set) var contentState = ScheduledStatusesContentState.loading
        var ids: [String] { statusesCalls.last?.ids ?? [] }

        func setStatuses(_ statuses: [ScheduledStatus], animatingChanges: Bool) {
            statusesCalls.append((statuses.map(\.id), animatingChanges))
        }

        func setContentState(_ state: ScheduledStatusesContentState) {
            contentState = state
        }
    }

    nonisolated private static func body(_ ids: [String]) -> Data {
        let items = ids.map { #"{"id":"\#($0)","scheduled_at":"2026-10-28T00:00:00.000Z","params":{"text":"予約\#($0)"},"media_attachments":[]}"# }
        return Data("[\(items.joined(separator: ","))]".utf8)
    }

    private static let account = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil)

    private func makeModel(transport: RoutedTransport) -> (ScheduledStatusesModel, RecordingDisplay) {
        let model = ScheduledStatusesModel(client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: tasks, myAccount: { _ in Self.account })
        let display = RecordingDisplay()
        model.display = display
        return (model, display)
    }

    /// 読んでいる間に予約できたら、その前に送った読み込みの古い応答で、予約した行を消さない。再読み込みして、新しい応答を使う。
    @Test func localChangeDuringLoadIsNotOverwritten() async throws {
        let gate = Gate()
        let calls = Mutex(0)
        let transport = RoutedTransport { _ in
            let call = calls.withLock { calls in
                defer { calls += 1 }
                return calls
            }
            switch call {
            case 0: return (200, Self.body(["60"]))
            case 1:
                try await gate.wait()
                return (200, Self.body(["60"]))
            default: return (200, Self.body(["60", "70"]))
            }
        }
        let (model, display) = makeModel(transport: transport)
        _ = await model.refresh()
        #expect(display.ids == ["60"])
        #expect(display.account == Self.account)
        #expect(display.contentState == .loaded)

        model.appear()
        try await waitUntil { gate.waiterCount == 1 }
        model.didSchedule(ScheduledStatus(id: "70", scheduledAt: Date(timeIntervalSince1970: 1_900_000_000), params: ScheduledStatus.Params(text: "予約70")))
        #expect(display.ids == ["60", "70"])
        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(Set(display.ids) == ["60", "70"])
        #expect(calls.withLock { $0 } == 3)
    }

    /// 読み始めたあとにつないだ画面にも、今の予約と状態を伝える。始める前につないだだけでは、何も伝えない。
    @Test func displayConnectedAfterStartShowsCurrentState() async throws {
        let gate = Gate()
        let (model, first) = makeModel(transport: RoutedTransport { _ in
            try await gate.wait()
            return (200, Self.body(["60", "70"]))
        })
        #expect(first.statusesCalls.isEmpty)
        model.startIfNeeded()
        try await waitUntil { gate.waiterCount >= 1 }

        let loading = RecordingDisplay()
        model.display = loading
        #expect(loading.contentState == .loading)
        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(loading.contentState == .loaded)

        let loaded = RecordingDisplay()
        model.display = loaded
        #expect(loaded.ids == ["60", "70"])
        #expect(loaded.account == Self.account)
        #expect(loaded.contentState == .loaded)
    }

    // MARK: - 電波の回復とログアウト

    /// 最初の読み込みに失敗したままなら、電波が戻ったときに、選択されなくても読む。読めている一覧と、待っても直らない失敗の一覧は読まない。
    @Test(arguments: [true, false])
    func failedListIsReadWhenNetworkReturns(isTemporary: Bool) async throws {
        let fails = Mutex(true)
        let transport = RoutedTransport { _ in
            fails.withLock { $0 } ? (isTemporary ? 500 : 403, Data(#"{"error":"だめ"}"#.utf8)) : (200, Self.body(["60"]))
        }
        let purposes = Mutex<[RequestPurpose]>([])
        let model = ScheduledStatusesModel(client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: tasks, myAccount: { purpose in
            purposes.withLock { $0.append(purpose) }
            return Self.account
        })
        let display = RecordingDisplay()
        model.display = display
        model.recover()
        #expect(model.runningTaskCount == 0)
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        guard case .failed = display.contentState else {
            Issue.record("失敗を伝えていません: \(display.contentState)")
            return
        }

        fails.withLock { $0 = false }
        model.recover()
        guard isTemporary else {
            #expect(model.runningTaskCount == 0)
            return
        }
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.ids == ["60"])
        #expect(display.contentState == .loaded)
        #expect(purposes.withLock { $0 } == [.action, .display])

        model.recover()
        #expect(model.runningTaskCount == 0)
    }

    /// トークンが無効と分かって止まったら、読めた予約は残し、1件もなければ、ログインし直すと読めることを出す。止まったあとにつないだ画面にも出す。
    @Test(arguments: [["60"], [], nil])
    func loggedOutListShowsReason(ids: [String]?) async throws {
        let session = AccountSession.testing(transport: RoutedTransport { request in
            guard request.url?.path() == "/api/v1/scheduled_statuses", let ids else { return (401, Data(#"{"error":"The access token was revoked"}"#.utf8)) }
            return (200, Self.body(ids))
        })
        defer { session.close() }
        let model = ScheduledStatusesModel(session: session, myAccount: { _ in Self.account })
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        // 予約投稿そのものは読めたなら、ほかの読み込みで無効と分かる。
        _ = try? await RequestPurpose.$current.withValue(.action) { try await session.client.bookmarks(maxID: nil, limit: 1) }
        #expect(session.authorization.state == .invalid)

        let reason = ErrorPresentation.loginRequired(RequestAccount(session.credential, isOtherAccount: false))
        for model in [model, ScheduledStatusesModel(session: session, myAccount: { _ in Self.account })] {
            let display = RecordingDisplay()
            model.display = display
            #expect(display.contentState == (display.ids.isEmpty ? .failed(reason) : .loaded))
        }
        #expect(model.statuses.map(\.id) == ids ?? [])
    }

    /// 読んでいる途中に、ほかの応答でトークンが無効と分かっても、届いた予約は並べる。1件もなければ、ログインし直すと読めることを出したままにする。並べたあとに引いたら、もう読めないので、その理由を引いた側へ渡す。
    @Test(arguments: [["60"], []], [true, false])
    func schedulesArrivingAfterLogoutAreShown(ids: [String], isFirst: Bool) async throws {
        let account = RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false)
        let held = Mutex<Gate?>(nil)
        let (model, display) = makeModel(transport: RoutedTransport { _ in
            guard let gate = held.withLock({ $0 }) else { return (200, Self.body([])) }
            try await gate.wait()
            return (200, Self.body(ids))
        })
        if !isFirst { _ = await model.refresh() }
        let gate = Gate()
        held.withLock { $0 = gate }
        let refreshing = Task { await model.refresh()?.reason }
        try await waitUntil { gate.waiterCount == 1 }

        model.stopUntilLogin(as: account)
        #expect(display.contentState == .failed(.loginRequired(account)))
        gate.open()
        #expect(await refreshing.value == nil)
        #expect(display.ids == ids)
        #expect(display.contentState == (ids.isEmpty ? .failed(.loginRequired(account)) : .loaded))
        #expect(model.runningTaskCount == 0)
        #expect(await model.refresh()?.reason == (ids.isEmpty ? nil : .loginRequired(account)))
    }

    /// 変更を送ってはじめてトークンが無効と分かり、読み込みが止まっても、送れなかったことを伝える。
    @Test func changeRejectedByRevokedTokenIsReported() async throws {
        let session = AccountSession.testing(transport: RoutedTransport { request in
            request.httpMethod == "GET" ? (200, Self.body(["60"])) : (401, Data(#"{"error":"The access token was revoked"}"#.utf8))
        })
        defer { session.close() }
        let model = ScheduledStatusesModel(session: session, myAccount: { _ in Self.account })
        var failures: [ScheduledStatusesModel.Operation] = []
        model.onFailure = { operation, _ in failures.append(operation) }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        let schedule = try #require(model.statuses.first)

        model.cancel(schedule)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(session.authorization.state == .invalid)
        #expect(failures == [.cancel])
        #expect(model.statuses.map(\.id) == ["60"])
    }

    /// 取り消しの応答を待つ間に止まり、応答が届いて予約がなくなったら、「予約した投稿はありません」ではなく、ログインし直すと読めることを出す。
    @Test func cancelFinishedAfterLoggingOutShowsReason() async throws {
        let account = RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false)
        let gate = Gate()
        let (model, display) = makeModel(transport: RoutedTransport { request in
            if request.httpMethod == "DELETE" { try await gate.wait() }
            return (200, request.httpMethod == "DELETE" ? Data("{}".utf8) : Self.body(["60"]))
        })
        _ = await model.refresh()
        model.cancel(try #require(model.statuses.first))
        try await waitUntil { gate.waiterCount == 1 }
        model.stopUntilLogin(as: account)
        #expect(display.contentState == .loaded)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.ids.isEmpty)
        #expect(display.contentState == .failed(.loginRequired(account)))
        #expect(await model.refresh() == nil)
    }

    // MARK: - 操作

    /// 取り消そうとした予約がもうなければ、投稿されないことは変わらないので、行を動かして消す。
    @Test func cancellingMissingScheduleRemovesRow() async throws {
        let transport = RoutedTransport { request in
            if request.httpMethod == "DELETE" {
                return (404, Data(#"{"error":"Record not found"}"#.utf8))
            }
            return (200, Self.body(["60", "70"]))
        }
        let (model, display) = makeModel(transport: transport)
        var failures: [ScheduledStatusesModel.Operation] = []
        model.onFailure = { operation, _ in failures.append(operation) }
        _ = await model.refresh()

        model.cancel(ScheduledStatus(id: "60", scheduledAt: Date(timeIntervalSince1970: 1_900_000_000), params: ScheduledStatus.Params(text: "予約60")))
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(display.ids == ["70"])
        #expect(display.statusesCalls.last?.animatingChanges == true)
        #expect(failures.isEmpty)
    }

    /// 日時を変えられなかったら、行はそのままにして、作る側に失敗を知らせる。
    @Test func failedRescheduleReportsFailure() async throws {
        let transport = RoutedTransport { request in
            if request.httpMethod == "PUT" {
                return (422, Data(#"{"error":"Scheduled at must be at least 5 minutes in the future"}"#.utf8))
            }
            return (200, Self.body(["60"]))
        }
        let (model, display) = makeModel(transport: transport)
        var failures: [ScheduledStatusesModel.Operation] = []
        model.onFailure = { operation, _ in failures.append(operation) }
        _ = await model.refresh()
        let callsBefore = display.statusesCalls.count

        model.reschedule(ScheduledStatus(id: "60", scheduledAt: Date(timeIntervalSince1970: 1_900_000_000), params: ScheduledStatus.Params(text: "予約60")), to: Date(timeIntervalSince1970: 1_900_003_600))
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(failures == [.reschedule])
        #expect(display.statusesCalls.count == callsBefore)
    }

    /// 読めた予約投稿は、再読み込みに失敗しても消さず、pull to refreshした側へ理由を渡す。まだ何も読めていなければ、理由をタイムラインの場所に出し、渡さない。
    @Test func reloadFailureKeepsLoadedList() async throws {
        let fails = Mutex(true)
        let transport = RoutedTransport { _ in
            if fails.withLock({ $0 }) {
                return (422, Data(#"{"error":"Unprocessable"}"#.utf8))
            }
            return (200, Self.body(["60"]))
        }
        let (model, display) = makeModel(transport: transport)

        #expect(await model.refresh() == nil)
        guard case .failed(let reason) = display.contentState else {
            Issue.record("読めなかったことを出していません: \(display.contentState)")
            return
        }

        fails.withLock { $0 = false }
        #expect(await model.refresh() == nil)
        #expect(display.contentState == .loaded)

        fails.withLock { $0 = true }
        // 画面に出たときの読み込みが終わっていなければ、その結果に任せる。
        model.appear()
        #expect(await model.refresh()?.reason == reason)
        #expect(transport.requests.count == 3)
        #expect(display.contentState == .loaded)
        #expect(display.ids == ["60"])

        fails.withLock { $0 = false }
        #expect(await model.refresh() == nil)
    }

    /// ログアウトされて止まったら、その前に読めなかったことがあっても、予約が並んでいれば、ログインし直すと読めることをpull to refreshした側へ渡す。並んでいなければ、同じ理由がタイムラインの場所に出ている。
    @Test(arguments: [["60"], []], [true, false])
    func loggedOutListReturnsLoginRequired(ids: [String], isReading: Bool) async throws {
        let account = RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false)
        let held = Mutex<Gate?>(nil)
        let refuses = Mutex(false)
        let (model, display) = makeModel(transport: RoutedTransport { _ in
            try await held.withLock { $0 }?.wait()
            return refuses.withLock { $0 } ? (403, Data(#"{"error":"だめ"}"#.utf8)) : (200, Self.body(ids))
        })
        _ = await model.refresh()
        refuses.withLock { $0 = true }
        #expect(await model.refresh() != nil)
        let expected: ErrorPresentation? = ids.isEmpty ? nil : .loginRequired(account)
        if isReading {
            let gate = Gate()
            held.withLock { $0 = gate }
            let refreshing = Task { await model.refresh()?.reason }
            try await waitUntil { gate.waiterCount == 1 }
            model.stopUntilLogin(as: account)
            gate.open()
            #expect(await refreshing.value == expected)
        } else {
            model.stopUntilLogin(as: account)
        }
        #expect(await model.refresh()?.reason == expected)
        #expect(display.contentState == (ids.isEmpty ? .failed(.loginRequired(account)) : .loaded))
    }

    /// 頼んだ読み込みが走り出す前にログアウトされたと分かり、何も送らずに終わったときも、予約が並んでいれば、読めない理由をpull to refreshした側へ渡す。終わった読み込みが、引いて頼んだものでも、画面を開いたときのものを引いて待ったものでも、そのあとにまた引いても同じ。
    @Test(arguments: [["60"], []], [true, false])
    func readDroppedByLogoutReturnsLoginRequired(ids: [String], isPulled: Bool) async throws {
        let account = RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false)
        let transport = RoutedTransport { _ in (200, Self.body(ids)) }
        let (model, display) = makeModel(transport: transport)
        _ = await model.refresh()
        let sent = transport.requests.count
        let expected: ErrorPresentation? = ids.isEmpty ? nil : .loginRequired(account)

        if isPulled {
            // 呼んだその場で頼むところまで走る。頼んだ読み込みは、このテストが待つまで走り出さない。
            let refreshing = Task.immediate { await model.refresh()?.reason }
            model.stopUntilLogin(as: account)
            #expect(await refreshing.value == expected)
        } else {
            model.appear()
            model.stopUntilLogin(as: account)
        }
        #expect(await model.refresh()?.reason == expected)
        #expect(await model.refresh()?.reason == expected)
        #expect(transport.requests.count == sent)
        #expect(display.ids == ids)
        #expect(display.contentState == (ids.isEmpty ? .failed(.loginRequired(account)) : .loaded))
        #expect(model.runningTaskCount == 0)
    }
}
