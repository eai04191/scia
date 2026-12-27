import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 「フォロー中のハッシュタグ」をいつ読み、何を出すか。決まりはdocs/tabs.mdの「フォロー中のハッシュタグ」にある。
@Suite(.scratch)
@MainActor
struct FollowedTagsModelTests {
    /// フォローしているハッシュタグを持つサーバー。
    private final class Server: HTTPTransport {
        private struct State {
            var tags: [String]
            var gate: Gate?
            var isFailing = false
            var purposes: [RequestPurpose?] = []
        }

        private let state: Mutex<State>

        init(_ tags: [String]) {
            state = Mutex(State(tags: tags))
        }

        /// リストを読んだリクエストが名乗った目的。
        var reads: [RequestPurpose?] { state.withLock { $0.purposes } }

        /// これから読むリストを替える。応答は`gate`が開くまで返さない。
        func answer(_ tags: [String], after gate: Gate? = nil) {
            state.withLock { state in
                state.tags = tags
                state.gate = gate
                state.isFailing = false
            }
        }

        /// これから読むリストを、`MastodonClient`が自分では再送しない失敗にする。
        func fail() {
            state.withLock { $0.isFailing = true }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = try #require(request.url)
            guard url.path() == "/api/v1/followed_tags" else { return try respond(url, Self.tag("swift")) }
            let state = state.withLock { state in
                state.purposes.append(RequestPurpose.current)
                return state
            }
            try await state.gate?.wait()
            if state.isFailing { return try respond(url, #"{"error":"This action is not allowed"}"#, statusCode: 403) }
            return try respond(url, "[\(state.tags.map(Self.tag).joined(separator: ","))]")
        }

        private static func tag(_ name: String) -> String {
            #"{"name":"\#(name)","url":"https://example.social/tags/\#(name)"}"#
        }

        private func respond(_ url: URL, _ body: String, statusCode: Int = 200) throws -> (Data, HTTPURLResponse) {
            (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)))
        }
    }

    @MainActor
    private struct Opened {
        let server: Server
        let session: AccountSession
        let model: FollowedTagsModel
        let display = RecordingTimelineDisplay()

        init(_ tags: [String]) {
            server = Server(tags)
            session = AccountSession.testing(transport: server)
            model = FollowedTagsModel(session: session)
            model.display = display
        }

        /// 並んでいるハッシュタグの名前。
        var names: [String] {
            display.entries.compactMap { entry in
                guard case .search(.hashtag(let tag)) = entry else { return nil }
                return tag.name
            }
        }

        func waitForNames(_ expected: [String]) async throws {
            try await waitUntil { names == expected && display.contentState == .loaded }
        }

        func waitForFailure() async throws {
            try await waitUntil { display.contentState.failure != nil }
        }
    }

    /// タブを選ぶたびに再読み込みし、読み終えるまで前のハッシュタグを出しておく。選んでいる途中と、選んだままもう一度伝えられたときは、重ねて読まない。
    @Test func selectingTabReadsAgain() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.model.setTabSelected(true)
        opened.model.setTabSelected(true)
        opened.model.startIfNeeded()
        #expect(opened.display.contentState == .loading)
        try await opened.waitForNames(["dog"])
        #expect(opened.display.footerState == .reachedEnd)
        #expect(opened.server.reads == [.action])

        opened.model.setTabSelected(false)
        #expect(opened.server.reads.count == 1)
        let gate = Gate()
        opened.server.answer(["cat", "dog"], after: gate)
        opened.model.setTabSelected(true)
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.names == ["dog"])
        #expect(opened.display.contentState == .loaded)

        gate.open()
        try await opened.waitForNames(["cat", "dog"])
        #expect(opened.server.reads == [.action, .action])
    }

    /// 最初の読み込みを待つ間にタブを選び直しても、重ねて読まない。
    @Test func selectingAgainWhileReadingDoesNotReadTwice() async throws {
        let opened = Opened([])
        defer { opened.session.close() }
        let gate = Gate()
        opened.server.answer(["dog"], after: gate)
        opened.model.setTabSelected(true)
        try await waitUntil { gate.waiterCount == 1 }
        opened.model.setTabSelected(false)
        opened.model.setTabSelected(true)
        gate.open()

        // 読み込みは頼まれた順に走るので、これが終われば、先に頼んだ分も残っていない。
        _ = await opened.model.refresh()
        #expect(opened.names == ["dog"])
        #expect(opened.server.reads.count == 2)
    }

    /// 読めなければ理由を出し、タブを選び直すとやり直す。
    @Test func selectingAgainRetriesFailure() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.server.fail()
        opened.model.setTabSelected(true)
        try await opened.waitForFailure()

        opened.server.answer(["dog"])
        opened.model.setTabSelected(false)
        opened.model.setTabSelected(true)

        #expect(opened.display.contentState == .loading)
        try await opened.waitForNames(["dog"])
        #expect(opened.server.reads == [.action, .action])
    }

    /// アプリに戻ったら、タブを選んだままのときだけ、表示のための読み込みとして再読み込みする。
    @Test(arguments: [true, false])
    func returningToAppReadsSelectedTab(isSelected: Bool) async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.model.setTabSelected(true)
        try await opened.waitForNames(["dog"])
        opened.model.setTabSelected(isSelected)

        opened.model.enterForeground()

        _ = await opened.model.refresh()
        #expect(opened.server.reads == (isSelected ? [.action, .display, .action] : [.action, .action]))
    }

    /// 読めないままアプリに戻ったら、タブを選んだままならやり直す。
    @Test func returningToAppRetriesFailure() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.server.fail()
        opened.model.setTabSelected(true)
        try await opened.waitForFailure()
        opened.server.answer(["dog"])

        opened.model.enterForeground()

        try await opened.waitForNames(["dog"])
        #expect(opened.server.reads == [.action, .display])
    }

    /// 0件まで読めたあとの再読み込みに失敗したまま、アプリに戻るか、タブを選び直したら、読み込み中の表示に替えて、1回だけ読む。
    @Test(arguments: [true, false])
    func returningReadsFailedReloadOnce(toApp: Bool) async throws {
        let opened = Opened([])
        defer { opened.session.close() }
        opened.model.setTabSelected(true)
        try await opened.waitForNames([])
        opened.server.fail()
        opened.model.retry()
        try await opened.waitForFailure()
        opened.server.answer(["dog"])

        if toApp { opened.model.enterForeground() } else { [false, true].forEach(opened.model.setTabSelected) }
        #expect(opened.display.contentState == .loading)
        _ = await opened.model.refresh()
        #expect(opened.names == ["dog"])
        #expect(opened.server.reads == [.action, .action, toApp ? .display : .action, .action])
    }

    /// 別の読み込みの途中のpull to refreshも、そのあとの分を読み終えるまで終わらない。
    @Test func refreshDuringAnotherReadWaitsForNewest() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.model.setTabSelected(true)
        try await opened.waitForNames(["dog"])
        let first = Gate(), second = Gate()
        opened.server.answer(["dog"], after: first)
        opened.model.enterForeground()
        try await waitUntil { first.waiterCount == 1 }
        opened.server.answer(["cat", "dog"], after: second)

        var hasEnded = false
        Task.immediate {
            _ = await opened.model.refresh()
            hasEnded = true
        }
        first.open()
        try await waitUntil { second.waiterCount == 1 || hasEnded }
        #expect(!hasEnded, "あとから頼んだ分を読む前に終わりました")

        second.open()
        try await waitUntil { hasEnded }
        #expect(opened.names == ["cat", "dog"])
    }

    /// 読めないままの一覧をpull to refreshしたら、失敗の表示を残したまま読む。
    @Test func refreshAfterFailureKeepsReason() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.server.fail()
        opened.model.setTabSelected(true)
        try await opened.waitForFailure()
        let gate = Gate()
        opened.server.answer(["dog"], after: gate)

        let refreshing = Task { _ = await opened.model.refresh() }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.display.contentState.failure != nil)

        gate.open()
        await refreshing.value
        #expect(opened.names == ["dog"])
        #expect(opened.display.contentState == .loaded)
    }

    /// 最初の読み込みを待つ間に引き、その読み込みに失敗したら、失敗を出したままにせず、読み込み中の表示に替えてもう一度読む。
    @Test func refreshShowsLoadingAfterFirstReadFails() async throws {
        let opened = Opened([])
        defer { opened.session.close() }
        let first = Gate(), again = Gate()
        opened.server.answer([], after: first)
        opened.server.fail()
        opened.model.setTabSelected(true)
        try await waitUntil { first.waiterCount == 1 }
        opened.server.answer(["dog"], after: again)

        let refreshing = Task.immediate { _ = await opened.model.refresh() }
        first.open()
        try await waitUntil { again.waiterCount == 1 }
        #expect(opened.display.contentState == .loading)

        again.open()
        await refreshing.value
        #expect(opened.names == ["dog"])
        #expect(opened.display.contentState == .loaded)
    }

    /// 読めている一覧をpull to refreshして読めなかったら、並んでいるタグを残したまま理由を渡す。読めないままの一覧では、理由は中央に出ているので渡さない。
    @Test(arguments: [true, false])
    func refreshFailureIsReturnedWhenTagsAreShown(isLoaded: Bool) async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        if !isLoaded { opened.server.fail() }
        opened.model.setTabSelected(true)
        try await (isLoaded ? opened.waitForNames(["dog"]) : opened.waitForFailure())
        opened.server.fail()

        let failure = await opened.model.refresh()
        #expect((failure != nil) == isLoaded)
        #expect((opened.display.contentState.failure != nil) == !isLoaded)
        #expect(opened.names == (isLoaded ? ["dog"] : []))
    }

    /// 電波が戻ったら、読めないままのときだけ、表示のための読み込みとしてやり直す。
    @Test(arguments: [true, false])
    func recoveryRetriesOnlyFailure(isFailed: Bool) async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        if isFailed { opened.server.fail() }
        opened.model.setTabSelected(true)
        try await (isFailed ? opened.waitForFailure() : opened.waitForNames(["dog"]))
        opened.server.answer(["dog"])

        opened.model.recover()

        _ = await opened.model.refresh()
        #expect(opened.names == ["dog"])
        #expect(opened.server.reads == (isFailed ? [.action, .display, .action] : [.action, .action]))
    }

    /// アプリの中でフォローしたタグは先頭に入れ、外したタグは使う人の操作として除く。どちらも、再読み込みの応答を待たない。
    @Test(.requestPurpose(.action)) func followingInAppChangesRowsAtOnce() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.model.setTabSelected(true)
        try await opened.waitForNames(["dog"])
        // 変えたあとに自分で始める再読み込みの応答は、テストが終わるまで届かせない。
        let gate = Gate()
        opened.server.answer(["dog"], after: gate)

        #expect(try await opened.session.hashtags.send(.follow, to: "swift"))
        #expect(opened.names == ["swift", "dog"])
        #expect(opened.display.entriesCalls.last?.animatesRemoval == false)

        #expect(try await opened.session.hashtags.send(.unfollow, to: "swift"))
        #expect(opened.names == ["dog"])
        #expect(opened.display.entriesCalls.last?.animatesRemoval == true)
        #expect(opened.display.footerState == .reachedEnd)
    }

    /// 読めないままの間にフォローしたタグだけを、読めた並びのように出さない。再試行すると、最初から読む。
    @Test(.requestPurpose(.action)) func followingWhileFailedDoesNotLookLoaded() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        opened.server.fail()
        opened.model.setTabSelected(true)
        try await opened.waitForFailure()

        #expect(try await opened.session.hashtags.send(.follow, to: "swift"))
        #expect(opened.names.isEmpty)
        #expect(opened.display.contentState.failure != nil)

        opened.server.answer(["swift", "dog"])
        opened.model.retry()
        try await opened.waitForNames(["swift", "dog"])
    }

    /// ハッシュタグのメニューを開いたときに再読み込みしたものも出す。そのあとにタブを選んだら、並べたまま再読み込みする。
    @Test(.requestPurpose(.action)) func tagsReadByMenuAreShown() async throws {
        let opened = Opened(["dog"])
        defer { opened.session.close() }
        _ = try await opened.session.hashtags.reloadFollowed()
        #expect(opened.names == ["dog"])
        #expect(opened.display.contentState == .loaded)
        #expect(opened.display.footerState == .reachedEnd)

        let gate = Gate()
        opened.server.answer(["cat"], after: gate)
        opened.model.setTabSelected(true)
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.names == ["dog"])
        #expect(opened.display.contentState == .loaded)

        gate.open()
        try await opened.waitForNames(["cat"])
    }
}
