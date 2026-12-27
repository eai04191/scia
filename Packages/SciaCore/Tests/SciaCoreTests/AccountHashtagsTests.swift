import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// ハッシュタグのフォロー、注目のハッシュタグ、ミュートを変える手順。決まりはdocs/menus.mdの「ハッシュタグのメニュー」にある。
@Suite(.scratch)
@MainActor
struct AccountHashtagsTests {
    /// 状態を変えるリクエストに、サーバーがどう応えるか。
    enum Outcome: CaseIterable, Sendable {
        case delivered
        /// 受け付けるが、応答が届かない。
        case responseLost
        case refused
    }

    /// ハッシュタグの状態を持つサーバー。どのアカウントも同じ状態を見る。
    private final class Server: HTTPTransport {
        struct State {
            var followed: [String] = []
            var featured: [String] = []
            var muted: [String] = []
            var outcome = Outcome.delivered
            var requests: [URLRequest] = []
            var gate: Gate?
            /// 状態の読み込みの応答を止める門。
            var readGate: Gate?
            /// 状態の読み込みを断る。
            var refusesReading = false
        }

        private let state: Mutex<State>

        init(_ prepare: (inout State) -> Void = { _ in }) {
            var state = State()
            prepare(&state)
            self.state = Mutex(state)
        }

        func change(_ transform: (inout State) -> Void) { state.withLock { transform(&$0) } }

        func count(_ method: String, _ path: String) -> Int {
            state.withLock { $0.requests.filter { $0.httpMethod == method && $0.url?.path() == path }.count }
        }

        /// `change`をしたあとの状態に、もうなっているか。
        func isOn(_ subject: HashtagChange.Subject, _ name: String) -> Bool {
            state.withLock { state in
                switch subject {
                case .follow: state.followed.contains(name)
                case .feature: state.featured.contains(name)
                case .mute: state.muted.contains(name)
                }
            }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = try #require(request.url)
            let path = url.path()
            let method = try #require(request.httpMethod)
            let gate = state.withLock { state in
                state.requests.append(request)
                return method == "GET" ? state.readGate : state.gate
            }
            try await gate?.wait()
            let (status, body) = try state.withLock { state in
                if method == "GET" {
                    return state.refusesReading ? (500, #"{"error":"Internal Server Error"}"#) : (200, Self.read(path, in: state))
                }
                guard state.outcome != .refused else { return (422, #"{"error":"Validation failed"}"#) }
                Self.apply(method, path, to: &state)
                if state.outcome == .responseLost { throw URLError(.networkConnectionLost) }
                return (200, path == "/api/v1/featured_tags" ? #"{"id":"f-swift","name":"swift"}"# : path == "/api/v2/filters" ? Self.filter("swift") : #"{"name":"swift","url":"https://example.social/tags/swift"}"#)
            }
            return (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
        }

        private static func filter(_ name: String) -> String {
            ##"{"id":"m-\##(name)","title":"#\##(name)","context":["home"],"expires_at":null,"filter_action":"hide","keywords":[{"id":"k-\##(name)","keyword":"#\##(name)","whole_word":true}],"statuses":[]}"##
        }

        private static func read(_ path: String, in state: State) -> String {
            let rows: [String] = switch path {
            case "/api/v1/followed_tags": state.followed.map { #"{"name":"\#($0)","url":"https://example.social/tags/\#($0)"}"# }
            case "/api/v1/featured_tags": state.featured.map { #"{"id":"f-\#($0)","name":"\#($0)","statuses_count":3}"# }
            case "/api/v2/filters": state.muted.map(filter)
            default: []
            }
            return "[\(rows.joined(separator: ","))]"
        }

        /// テストで変えるハッシュタグは`swift`だけ。
        private static func apply(_ method: String, _ path: String, to state: inout State) {
            switch (method, path) {
            case ("POST", "/api/v1/tags/swift/follow"): state.followed.append("swift")
            case ("POST", "/api/v1/tags/swift/unfollow"): state.followed.removeAll { $0 == "swift" }
            case ("POST", "/api/v1/featured_tags"): state.featured.append("swift")
            case ("DELETE", "/api/v1/featured_tags/f-swift"): state.featured.removeAll { $0 == "swift" }
            case ("POST", "/api/v2/filters"): state.muted.append("swift")
            case ("DELETE", "/api/v2/filters/m-swift"): state.muted.removeAll { $0 == "swift" }
            default: Issue.record("知らないリクエスト: \(method) \(path)")
            }
        }
    }

    /// 除くよう伝えられたハッシュタグを記録する一覧。
    private final class ExcludingList: SessionStatusList {
        private(set) var changes: [String] = []
        func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {}
        func removeStatus(_ id: Status.ID) {}
        func setTag(_ name: String, excluded: Bool) { changes.append("\(name) \(excluded)") }
    }

    /// 届いたことを記録する、受け取る側。
    @MainActor
    private final class Recorder {
        private(set) var featuredChanges = 0
        private(set) var featured: [String]?

        init(_ hashtags: AccountHashtags) {
            hashtags.addListener(owner: self) { [weak self] event in
                switch event {
                case .featuredChanged: self?.featuredChanges += 1
                case .featuredLoaded(let tags): self?.featured = tags.map(\.name)
                case .changed, .followedLoaded: break
                }
            }
        }
    }

    private nonisolated static let changes: [HashtagChange] = [.follow, .unfollow, .feature, .unfeature, .mute(nil), .unmute]

    /// メニューが出す、`swift`の今の状態。
    private func known(_ subject: HashtagChange.Subject, in hashtags: AccountHashtags) -> Bool? {
        let actions = hashtags.menuActions { _, _ in }
        return switch subject {
        case .follow: actions.follow?.known("swift")
        case .feature: actions.feature?.known("swift")
        case .mute: actions.mute?.known("swift")
        }
    }

    /// 変えたあとに開いたメニューは、サーバーの今の状態で出る。サーバーが受け付けたのに応答だけが届かず、失敗になったときも同じ。
    @Test(.requestPurpose(.action), arguments: Self.changes, Outcome.allCases)
    func menuFollowsServer(change: HashtagChange, outcome: Outcome) async throws {
        let server = Server { state in
            (state.followed, state.featured, state.muted) = switch change {
            case .follow, .feature, .mute: ([], [], [])
            case .unfollow, .unfeature, .unmute: (["swift"], ["swift"], ["swift"])
            }
        }
        let session = AccountSession.testing(transport: server)
        defer { session.close() }
        let hashtags = session.hashtags
        let wasOn = server.isOn(change.subject, "swift")
        let actions = hashtags.menuActions { _, _ in }
        actions.follow?.refresh()
        actions.feature?.refresh()
        actions.mute?.refresh()
        try await waitUntil { known(change.subject, in: hashtags) == wasOn }
        server.change { $0.outcome = outcome }

        let failure: (any Error)?
        do {
            #expect(try await hashtags.send(change, to: "swift"))
            failure = nil
        } catch {
            failure = error
        }

        #expect((failure == nil) == (outcome == .delivered))
        let isOn = server.isOn(change.subject, "swift")
        #expect(isOn == (outcome == .refused ? wasOn : !wasOn))
        try await waitUntil { known(change.subject, in: hashtags) == isOn }
    }

    /// 解除しようとしたミュートがもうなければ、サーバーでは何も変わっていないので、探すために読んだフィルターをもう一度は読まない。一覧には、そのハッシュタグの付いた投稿をまた足す。
    @Test(.requestPurpose(.action)) func unmutingNothingReadsFiltersOnce() async throws {
        let server = Server()
        let session = AccountSession.testing(transport: server)
        defer { session.close() }
        let list = ExcludingList()
        session.statuses.register(list)
        let actions = session.hashtags.menuActions { _, _ in }

        #expect(try await session.hashtags.send(.unmute, to: "swift"))

        // 再読み込みを始めていれば、読み終えるまで待つ。
        #expect(try await actions.mute?.load("swift") == false)
        #expect(server.count("GET", "/api/v2/filters") == 1)
        #expect(list.changes == ["swift false"])
    }

    /// 解除する前にフィルターを読めなかったら、まだ何も変えていないので、もう一度は読まない。
    @Test(.requestPurpose(.action)) func failingToReadBeforeUnmutingDoesNotReadAgain() async throws {
        let server = Server { state in
            state.muted = ["swift"]
            state.refusesReading = true
        }
        let session = AccountSession.testing(transport: server)
        defer { session.close() }
        let actions = session.hashtags.menuActions { _, _ in }

        await #expect(throws: MastodonAPIError.self) { _ = try await session.hashtags.send(.unmute, to: "swift") }

        // 再読み込みを始めていれば、読み終えるまで待つ。
        await #expect(throws: MastodonAPIError.self) { _ = try await actions.mute?.load("swift") }
        #expect(server.count("GET", "/api/v2/filters") == 1)
    }

    /// 送った結果を待つ間に、開き直したメニューから同じものを選択しても、重ねて送らない。
    @Test(.requestPurpose(.action)) func doesNotSendTwice() async throws {
        let server = Server()
        let gate = Gate()
        server.change { $0.gate = gate }
        let session = AccountSession.testing(transport: server)
        defer { session.close() }

        let first = session.tasks.run(.action) { _ = try? await session.hashtags.send(.follow, to: "swift") }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(try await session.hashtags.send(.follow, to: "swift") == false)
        gate.open()
        await first?.value

        #expect(server.count("POST", "/api/v1/tags/swift/follow") == 1)
    }

    /// ウィンドウのアカウントでミュートしたら一覧から除き、解除したらまた足す。失敗したら除かない。
    @Test(.requestPurpose(.action)) func mutingExcludesFromLists() async throws {
        let server = Server()
        let session = AccountSession.testing(transport: server)
        defer { session.close() }
        let list = ExcludingList()
        session.statuses.register(list)

        server.change { $0.outcome = .refused }
        await #expect(throws: (any Error).self) { _ = try await session.hashtags.send(.mute(nil), to: "swift") }
        #expect(list.changes.isEmpty)
        server.change { $0.outcome = .delivered }
        #expect(try await session.hashtags.send(.mute(nil), to: "swift"))
        #expect(list.changes == ["swift true"])
        #expect(try await session.hashtags.send(.unmute, to: "swift"))
        #expect(list.changes == ["swift true", "swift false"])
    }

    /// 期限を付けたミュートは、期限から1分おいてフィルターを再読み込みし、ミュートが切れていれば、一覧にまた足す。別の端末で期限を延ばしていれば、除いたままにする。
    @Test(.requestPurpose(.action), arguments: [true, false])
    func includesAgainAfterMuteExpires(hasExpired: Bool) async throws {
        let server = Server()
        let clock = TestClock()
        let session = AccountSession.testing(transport: server, clock: clock)
        defer { session.close() }
        let list = ExcludingList()
        session.statuses.register(list)
        #expect(try await session.hashtags.send(.mute(.seconds(300)), to: "swift"))
        try await waitUntil { known(.mute, in: session.hashtags) == true }
        let reads = server.count("GET", "/api/v2/filters")
        if hasExpired { server.change { $0.muted = [] } }

        try await clock.advance(afterSleeping: .seconds(360))
        try await waitUntil { server.count("GET", "/api/v2/filters") > reads && known(.mute, in: session.hashtags) == !hasExpired }

        if hasExpired {
            try await waitUntil { list.changes == ["swift true", "swift false"] }
        } else {
            #expect(list.changes == ["swift true"])
        }
    }

    /// 自分の注目のハッシュタグを変えるところ。
    enum Origin: CaseIterable, Sendable {
        /// 1つ目のウィンドウの、ハッシュタグのメニュー。
        case window
        /// 1つ目のウィンドウの、プロフィールの編集。
        case profileEditor
        /// ほかのアカウントのウィンドウの「別のアカウントで」。
        case otherAccounts
    }

    /// 自分の注目のハッシュタグをどこで変えても、そのアカウントを開いているウィンドウ全部と「別のアカウントで」が、変えたあとの状態になる。読むのは変えたところの1回だけで、ほかは同じ結果を受け取る。ほかのアカウントには伝えない。
    @Test(.requestPurpose(.action), arguments: Origin.allCases)
    func featuredChangeReachesSameAccount(origin: Origin) async throws {
        let server = Server { $0.featured = ["swift", "ios"] }
        let me = try Credential.testing("me")
        let other = try Credential.testing("other")
        let registry = try AccountRegistry(storage: CredentialsInMemory([me, other]), defaults: TestScratch.defaults("AccountHashtagsTests"))
        let accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("AccountHashtagsTests.settings")), registry: { registry }, transport: server)
        let windows = [me, me, other].map { AccountSession.testing(credential: $0, transport: server, signedInAccounts: accounts) }
        defer { windows.forEach { $0.close() } }
        let shared = accounts.account(me).hashtags
        let recorders = (windows.prefix(2).map(\.hashtags) + [shared]).map(Recorder.init)
        let others = [windows[2].hashtags, accounts.account(other).hashtags].map(Recorder.init)

        switch origin {
        case .window:
            #expect(try await windows[0].hashtags.send(.unfeature, to: "swift"))
        case .profileEditor:
            server.change { $0.featured = ["ios"] }
            windows[0].hashtags.featuredDidChange()
        case .otherAccounts:
            #expect(try await shared.send(.unfeature, to: "swift"))
        }

        try await waitUntil { recorders.allSatisfy { $0.featured == ["ios"] } }
        #expect(recorders.map(\.featuredChanges) == [1, 1, 1])
        #expect(others.allSatisfy { $0.featuredChanges == 0 && $0.featured == nil })
        // メニューから外すときは、外すIDを決めるためにもう1回読む。
        #expect(server.count("GET", "/api/v1/featured_tags") == (origin == .profileEditor ? 1 : 2))
    }

    /// 変えたウィンドウが、変えたあとの状態を読み終える前に閉じても、ほかのウィンドウは変えたあとの状態になる。
    @Test(.requestPurpose(.action)) func featuredChangeReachesOthersAfterChangedWindowCloses() async throws {
        let server = Server { $0.featured = ["ios"] }
        let me = try Credential.testing("me")
        let registry = try AccountRegistry(storage: CredentialsInMemory([me]), defaults: TestScratch.defaults("AccountHashtagsTests"))
        let accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("AccountHashtagsTests.settings")), registry: { registry }, transport: server)
        let changed = AccountSession.testing(credential: me, transport: server, signedInAccounts: accounts)
        let window = AccountSession.testing(credential: me, transport: server, signedInAccounts: accounts)
        defer { window.close() }
        let recorder = Recorder(window.hashtags)
        let gate = Gate()
        server.change { $0.readGate = gate }

        changed.hashtags.featuredDidChange()
        try await waitUntil { gate.waiterCount >= 1 }
        changed.close()
        gate.open()

        try await waitUntil { recorder.featured == ["ios"] }
    }

    /// 閉じたウィンドウは、変化が伝わっても再読み込みしない。
    @Test(.requestPurpose(.action)) func closedWindowDoesNotReload() async throws {
        let server = Server()
        let me = try Credential.testing("me")
        let registry = try AccountRegistry(storage: CredentialsInMemory([me]), defaults: TestScratch.defaults("AccountHashtagsTests"))
        let accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("AccountHashtagsTests.settings")), registry: { registry }, transport: server)
        let closed = AccountSession.testing(credential: me, transport: server, signedInAccounts: accounts)
        let window = AccountSession.testing(credential: me, transport: server, signedInAccounts: accounts)
        defer { window.close() }
        let recorder = Recorder(window.hashtags)
        closed.close()

        #expect(try await window.hashtags.send(.feature, to: "swift"))
        try await waitUntil { recorder.featured == ["swift"] }

        #expect(server.count("GET", "/api/v1/featured_tags") == 1)
    }

    /// 受け取る側はいくつあっても全部に届き、1つがなくなっても、残りに届く。
    @Test(.requestPurpose(.action)) func everyListenerReceivesUntilReleased() async throws {
        let server = Server()
        let session = AccountSession.testing(transport: server)
        defer { session.close() }
        let remaining = Recorder(session.hashtags)
        var released: Recorder? = Recorder(session.hashtags)

        session.hashtags.featuredDidChange()
        #expect(released?.featuredChanges == 1)
        released = nil
        session.hashtags.featuredDidChange()

        #expect(remaining.featuredChanges == 2)
    }
}
