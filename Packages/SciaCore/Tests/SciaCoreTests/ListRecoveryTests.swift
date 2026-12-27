import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 電波が戻ったときとレート制限が明けたときに、読めなかったままの一覧を、選択されなくても読むこと。どの一覧のモデルにも同じ決まりを当てはめる。
@Suite(.serialized, .scratch)
@MainActor
struct ListRecoveryTests {
    /// 答えるたびに、リクエストの目的を記録する。
    private final class PurposeRecorder: Sendable {
        private let recorded = Mutex<[RequestPurpose?]>([])
        var purposes: [RequestPurpose?] { recorded.withLock { $0 } }

        func record() {
            recorded.withLock { $0.append(RequestPurpose.current) }
        }
    }

    /// 再読み込みする失敗。待てば直る失敗だけを再読み込みする一覧のほかは、待っても直らない失敗でも再読み込みする。
    private func failure(of list: TestedList) -> ListServer.Answer {
        TestedList.retryingOnlyTemporaryFailures.contains(list) ? .unavailable : .refused
    }

    /// 最初の読み込みに失敗したままなら読む。使う人の操作ではないので、レート制限で止められている間は送らない目的にする。
    @Test(arguments: TestedList.allCases)
    func failedListIsRead(list: TestedList) async throws {
        let failure = failure(of: list)
        let server = ListServer(list) { _ in failure }
        let model = list.makeModel(server)
        defer { model.stop() }
        model.start()
        try await waitUntil { model.display.contentState.failure != nil && model.tasks.runningCount == 0 }

        let recorder = PurposeRecorder()
        server.answer { _ in
            recorder.record()
            return .page
        }
        model.recover()
        #expect(model.display.contentState == .loading)
        try await waitUntil { model.display.contentState == .loaded && model.tasks.runningCount == 0 }
        #expect(!model.display.entries.isEmpty)
        #expect(!recorder.purposes.isEmpty)
        #expect(recorder.purposes.allSatisfy { $0 == .display })
    }

    /// 続きの読み込みに失敗したままでも同じ。
    @Test(arguments: TestedList.allCases)
    func failedOlderRowsAreRead(list: TestedList) async throws {
        let failure = failure(of: list)
        let server = ListServer(list) { $0.position == .older ? failure : .page }
        let model = list.makeModel(server)
        defer { model.stop() }
        try await model.load()
        model.approachEnd()
        try await waitUntil { model.display.footerState.isFailed && model.tasks.runningCount == 0 }

        let count = model.display.entries.count
        let recorder = PurposeRecorder()
        server.answer { _ in
            recorder.record()
            return .page
        }
        model.recover()
        try await waitUntil { model.display.footerState == .idle && model.tasks.runningCount == 0 }
        #expect(model.display.entries.count > count)
        #expect(!recorder.purposes.isEmpty)
        #expect(recorder.purposes.allSatisfy { $0 == .display })
    }

    /// 待っても直らない失敗なら、最初のページも続きも読まない。読むたびに、失敗の表示が読み込み中と入れ替わる。
    @Test(arguments: TestedList.retryingOnlyTemporaryFailures, [true, false])
    func permanentFailureIsNotRead(list: TestedList, isOlder: Bool) async throws {
        let server = ListServer(list) { isOlder && $0.position == .newest ? .page : .refused }
        let model = list.makeModel(server)
        defer { model.stop() }
        model.start()
        if isOlder {
            try await waitUntil { !model.display.entries.isEmpty && model.tasks.runningCount == 0 }
            model.approachEnd()
        }
        try await waitUntil { (isOlder ? model.display.footerState.isFailed : model.display.contentState.failure != nil) && model.tasks.runningCount == 0 }

        model.recover()
        #expect(isOlder ? model.display.footerState.isFailed : model.display.contentState.failure != nil)
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(server.requestCount(.newest) == 1)
        #expect(server.requestCount(.older) == (isOlder ? 1 : 0))
    }

    /// まだ始めていない一覧と、読めている一覧は読まない。
    @Test(arguments: TestedList.allCases)
    func unstartedAndLoadedListsAreNotRead(list: TestedList) async throws {
        let server = ListServer(list)
        let model = list.makeModel(server)
        defer { model.stop() }
        model.recover()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(server.requestCount(.newest) == 0)

        try await model.load()
        model.recover()
        try await waitUntil { model.tasks.runningCount == 0 }
        #expect(server.requestCount(.newest) == 1)
        #expect(server.requestCount(.older) == 0)
    }

    /// `session`から作った一覧は、作っただけで、投稿と人の変化を受け取り、セッションが閉じると止まる。
    @Test(.scratch) func listsMadeFromSessionReceiveChanges() async throws {
        let session = AccountSession.testing(transport: RoutedTransport { request in
            guard request.url?.path() == "/api/v2/search" else { return (200, Data(#"[{"id":"20","type":"follow","created_at":"2026-10-13T03:20:00.000Z","account":\#(Self.account)}]"#.utf8)) }
            return (200, Data(#"{"accounts":[],"hashtags":[],"statuses":\#(String(decoding: try TimelineModelFixtures.body([2, 1]), as: UTF8.self))}"#.utf8))
        })
        defer { session.close() }
        func show(_ model: some TimelineModel) async throws -> RecordingTimelineDisplay {
            let display = RecordingTimelineDisplay()
            model.display = display
            model.startIfNeeded()
            try await waitUntil { display.contentState == .loaded && !display.entries.isEmpty }
            return display
        }
        let search = SearchModel(input: .text("猫"), category: .statuses, session: session)
        let notifications = AccountNotificationsModel(accountID: "2", session: session)
        let results = try await show(search), fromAccount = try await show(notifications)

        session.statuses.removeStatus("2")
        #expect(results.statusIDs == ["1"])
        session.statuses.setAccount(Relationship(id: "2", blocking: true))
        #expect(fromAccount.entries.isEmpty)
    }

    nonisolated private static let account = #"{"id":"2","username":"bob","acct":"bob","display_name":"Bob","avatar":"https://example.social/bob.png","avatar_static":"https://example.social/bob.png","header":"https://example.social/h.png","header_static":"https://example.social/h.png","note":"","url":"https://example.social/@bob","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}"#
}
