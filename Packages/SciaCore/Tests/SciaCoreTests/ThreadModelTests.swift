import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

@MainActor
@Suite(.serialized)
struct ThreadModelTests {
    /// 選択した投稿は2で、その祖先は1。`failsContext`がtrueを返す間は、会話の読み込みを422で断る。
    private static func transport(failsContext: @escaping @Sendable () -> Bool = { false }) -> RoutedTransport {
        RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v1/statuses/2/context":
                if failsContext() {
                    return (422, Data(#"{"error":"Unprocessable"}"#.utf8))
                }
                let ancestors = String(decoding: try TimelineModelFixtures.body([1]), as: UTF8.self)
                return (200, Data(#"{"ancestors":\#(ancestors),"descendants":[]}"#.utf8))
            default:
                return (200, Data("{}".utf8))
            }
        }
    }

    private func makeModel(focus: Status? = nil, transport: RoutedTransport) throws -> (ThreadModel, RecordingTimelineDisplay) {
        let model = ThreadModel(
            focus: try focus ?? TimelineModelFixtures.status(2),
            client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport),
            // つながったときの再読み込みが、確かめる読み込みと重ならないよう、つながらないハブにする。再接続は時計を進めない限り起きない。
            streamingHub: TimelineModelFixtures.hub(ScriptedConnector([.init(handshake: .fail(URLError(.notConnectedToInternet)))])),
            tasks: TaskScope()
        )
        let display = RecordingTimelineDisplay()
        model.display = display
        return (model, display)
    }

    /// 選択した投稿だけを並べて開き、会話は画面遷移を終えてから、選択した投稿の位置を保って並べる。
    @Test func showsContextAfterTransitionKeepingFocus() async throws {
        let (model, display) = try makeModel(transport: Self.transport())
        var deferred: [@MainActor () -> Void] = []
        model.afterTransition = { deferred.append($0) }
        var firstLoadShownCount = 0
        model.onFirstLoadShown = { firstLoadShownCount += 1 }

        model.startIfNeeded()
        #expect(display.statusIDs == ["2"])
        #expect(display.footerState == .loading)
        try await waitUntil { deferred.count >= 1 }
        #expect(deferred.count == 1)
        #expect(display.statusIDs == ["2"], "画面遷移を終える前に並べました")

        deferred.removeFirst()()
        #expect(display.statusIDs == ["1", "2"])
        #expect(display.entriesCalls.last?.anchorID == .status("2"))
        #expect(display.footerState == .idle)
        #expect(firstLoadShownCount == 1)
    }

    /// ブーストを渡したら、ブーストされた投稿を中心に、その投稿の会話を読む。
    @Test func boostOpensThreadOfOriginalPost() async throws {
        let boosted = try TimelineModelFixtures.status(2)
        let boost = Status(id: "9", createdAt: boosted.createdAt, account: boosted.account, content: "", spoilerText: "", url: nil, reblog: boosted)
        let transport = Self.transport()
        let (model, display) = try makeModel(focus: boost, transport: transport)
        #expect(model.focusID == "2")
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.statusIDs == ["1", "2"])
    }

    /// 会話が届いたあとにつないだ画面にも、会話を並べ、選択した投稿を最上部に置く。
    @Test func displayConnectedAfterLoadingStartsAtFocus() async throws {
        let (model, _) = try makeModel(transport: Self.transport())
        model.display = nil
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        let display = RecordingTimelineDisplay()
        model.display = display
        #expect(display.statusIDs == ["1", "2"])
        #expect(display.entriesCalls.last?.topID == .status("2"))
        #expect(display.footerState == .idle)
    }

    /// もう一度始めても、再読み込みしない。
    @Test func startingAgainDoesNotReload() async throws {
        let transport = Self.transport()
        let (model, _) = try makeModel(transport: transport)
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(transport.requests(to: "/api/v1/statuses/2/context").count == 1)
    }

    /// 会話を読めなかったら、フッターに失敗を出し、再試行で再読み込みする。
    @Test func retryReloadsAfterFailure() async throws {
        let failsContext = Mutex(true)
        let (model, display) = try makeModel(transport: Self.transport { failsContext.withLock { $0 } })

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        guard case .failed = display.footerState else {
            Issue.record("失敗を伝えていません: \(display.footerState)")
            return
        }

        failsContext.withLock { $0 = false }
        model.retry()
        try await waitUntil { display.footerState == .idle }
        #expect(display.statusIDs == ["1", "2"])
    }

    /// 読み終えたスレッドは、ログアウトされたと分かっても末尾を変えない。あとで並びを渡し直しても変えず、電波が戻っても再読み込みしない。
    @Test func finishedThreadStaysAsItIsAfterLogout() async throws {
        let transport = Self.transport()
        let (model, display) = try makeModel(transport: transport)
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        let shownCount = display.entriesCalls.count

        model.stopUntilLogin(as: RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false))
        model.updateStatus("1") { $0.settingFavourited(true) }
        model.recover()

        #expect(display.entriesCalls.count == shownCount + 1)
        #expect(display.footerState == .idle)
        #expect(model.runningTaskCount == 0)
        #expect(transport.requests(to: "/api/v1/statuses/2/context").count == 1)
    }
}
