import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 投稿欄で書いているアカウントを替える手順。決まりはdocs/compose.mdの「アカウントを変えるとき」にある。
@Suite(.scratch)
@MainActor
struct WritingAccountSwitcherTests {
    /// 同じ投稿を、`a.example`では`a10`のように、サーバーごとに違うIDで持つサーバー。
    private final class Server: HTTPTransport {
        private struct State {
            var gates: [String: Gate] = [:]
            var missing: Set<String> = []
            var unquotable: Set<String> = []
            var broken: Set<String> = []
        }

        private let state = Mutex(State())

        /// `username`のサーバーで投稿を読むか探すリクエストを、`gate`が開くまで止める。
        func hold(_ username: String, with gate: Gate) { state.withLock { $0.gates[username] = gate } }
        /// `username`のサーバーに、投稿がないことにする。
        func remove(from username: String) { state.withLock { _ = $0.missing.insert(username) } }
        /// `username`では、投稿を引用できないことにする。
        func denyQuote(on username: String) { state.withLock { _ = $0.unquotable.insert(username) } }
        /// `username`のサーバーの機能を読めないことにする。
        func breakInstance(of username: String) { state.withLock { _ = $0.broken.insert(username) } }

        nonisolated static func post(on username: String, canQuote: Bool = true) -> Status {
            Status(
                id: "\(username)10", createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "bob", username: "bob", acct: "bob@remote.example", displayName: "Bob", avatar: nil),
                content: "", spoilerText: "", uri: "https://remote.example/statuses/10", url: nil, quoteApproval: QuoteApproval(currentUser: canQuote ? "automatic" : "denied")
            )
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = try #require(request.url)
            let username = try #require(url.host()?.split(separator: ".").first.map(String.init))
            let path = url.path()
            let isSearch = path == "/api/v2/search"
            let isPost = path.hasPrefix("/api/v1/statuses/")
            if isSearch || isPost {
                try await state.withLock { $0.gates[username] }?.wait()
            }
            let state = state.withLock { $0 }
            let isMissing = state.missing.contains(username)
            let post = Self.post(on: username, canQuote: !state.unquotable.contains(username))
            var status = 200
            var body = Data("{}".utf8)
            if isSearch {
                body = Data(#"{"accounts":[],"hashtags":[],"statuses":"#.utf8) + (try TimelineModelFixtures.body(isMissing ? [] : [post])) + Data("}".utf8)
            } else if isPost, !isMissing, path.hasSuffix(post.id) {
                body = try TimelineModelFixtures.body(post)
            } else if isPost || (path.hasSuffix("/instance") && state.broken.contains(username)) {
                status = 404
            }
            return (body, try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
        }
    }

    /// `a`のウィンドウと、ウィンドウが持つ下書き。`a`、`b`、`c`でログインしている。
    @MainActor
    private final class Fixture {
        let server = Server()
        let clock = TestClock()
        let a: Credential
        let b: Credential
        let c: Credential
        let registry: AccountRegistry
        let composer: ComposeModel
        private let accounts: SignedInAccounts
        private(set) var session: AccountSession
        private(set) var switcher: WritingAccountSwitcher<Never>
        private(set) var failures: [String] = []

        init() throws {
            a = try .testing("a")
            b = try .testing("b")
            c = try .testing("c")
            let registry = try AccountRegistry(storage: CredentialsInMemory([a, b, c]), defaults: TestScratch.defaults("WritingAccountSwitcherTests"))
            self.registry = registry
            accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("WritingAccountSwitcherTests.settings")), registry: { registry }, transport: server)
            composer = ComposeModel(tasks: TaskScope(), home: Self.account(a))
            session = .testing(credential: a, transport: server)
            switcher = WritingAccountSwitcher(composer: composer, session: session, home: Self.account(a), accounts: accounts, makeAccount: { Self.account($0.credential) }, tasks: session.tasks, slowAfter: { .seconds(1) }, onFailure: { _ in })
            showWindow(of: a)
        }

        private static func account(_ credential: Credential) -> ComposeAccount<Never> {
            ComposeAccount(id: credential.id, myAccountID: credential.accountID, media: .unavailable) { .stub(for: $0) }
        }

        /// ウィンドウのアカウントを替えるか、ログインし直して、画面一式を作り直す。
        func showWindow(of credential: Credential) {
            session.close()
            session = .testing(credential: credential, transport: server)
            switcher = WritingAccountSwitcher(
                composer: composer, session: session, home: Self.account(credential), accounts: accounts, makeAccount: { Self.account($0.credential) }, tasks: session.tasks, clock: clock,
                slowAfter: { .seconds(1) }, onFailure: { [unowned self] in failures.append($0.title) }
            )
            switcher.rebind()
        }

        var target: String? { (composer.replyTo ?? composer.quoteTarget)?.id }

        /// 替えるのも探すのも終わった。
        var isSettled: Bool { composer.pendingAccountSwitch == nil && composer.pendingRetarget == nil && composer.pendingInsertedTarget == nil }
    }

    /// `a`で書いている下書きの、返信先か引用元の状態。
    enum State: String, CaseIterable, Sendable {
        /// 付いている。
        case attached
        /// `b`で書いていて`b`からログアウトしたので、`a`のサーバーで探している。
        case lookingUp
        /// IDだけの返信先か引用元を入れて、`a`のサーバーで投稿を読んでいる。
        case loading
    }

    /// `c`に替える方法。
    enum Way: String, CaseIterable, Sendable {
        /// 「投稿するアカウント」で選択する。
        case choice
        /// ウィンドウのアカウントを切り替える。
        case window
    }

    /// 下書きを`state`にする。探しているか読んでいるなら、`gate`が開くまで終わらない。
    private func fixture(_ state: State, isReply: Bool, gate: Gate) async throws -> Fixture {
        let fixture = try Fixture()
        func attach(on username: String) {
            isReply ? fixture.composer.setReplyTarget(Server.post(on: username)) : fixture.composer.setQuoteTarget(Server.post(on: username))
        }
        switch state {
        case .attached:
            attach(on: "a")
        case .lookingUp:
            fixture.switcher.choose(fixture.b.id)
            try await waitUntil { fixture.composer.writingAccountID == fixture.b.id }
            attach(on: "b")
            fixture.server.hold("a", with: gate)
            try fixture.registry.remove(fixture.b.id)
            try await waitUntil { fixture.composer.pendingRetarget != nil && gate.waiterCount == 1 }
        case .loading:
            fixture.server.hold("a", with: gate)
            #expect(fixture.composer.insert(isReply ? StatusDraft(text: "入れた文", inReplyToID: "a10") : StatusDraft(text: "入れた文", quotedStatusID: "a10"), replacing: false))
            try await waitUntil { gate.waiterCount == 1 }
        }
        #expect(!fixture.composer.canPost)
        return fixture
    }

    private func switchToC(_ fixture: Fixture, by way: Way) {
        switch way {
        case .choice: fixture.switcher.choose(fixture.c.id)
        case .window: fixture.showWindow(of: fixture.c)
        }
    }

    /// 返信先か引用元が付いていても、探している途中でも、IDから読んでいる途中でも、替えた先のサーバーで見つけた投稿を付けて替える。
    @Test(arguments: State.allCases, Way.allCases)
    func movesTargetToNewServer(state: State, way: Way) async throws {
        for isReply in [true, false] {
            let gate = Gate()
            let fixture = try await fixture(state, isReply: isReply, gate: gate)

            switchToC(fixture, by: way)
            #expect(!fixture.composer.canPost)
            gate.open()
            try await waitUntil { fixture.isSettled }

            #expect(fixture.composer.writingAccountID == fixture.c.id)
            #expect((isReply ? fixture.composer.replyTo : fixture.composer.quoteTarget)?.id == "c10")
            #expect(fixture.failures.isEmpty)
        }
    }

    /// 替え終えたとき、付け直し終えたとき、入れた下書きの返信先を読み終えたときは、下書きを変えた処理の中で知らせる。
    /// 次の処理で知らせると、その前に打った文字と一緒に、入力欄に残っている前の宛先が下書きへ書き戻される。
    @Test(arguments: State.allCases)
    func tellsThatTargetIsResolvedBeforeNextInput(state: State) async throws {
        @MainActor final class Log {
            var targets: [String?] = []
            var targetsBeforeNextInput: [String?]?
        }
        let gate = Gate()
        let fixture = try await fixture(state, isReply: true, gate: gate)
        let log = Log()
        fixture.composer.onTargetResolved = { [unowned fixture] in log.targets.append(fixture.target) }
        withObservationTracking { _ = fixture.composer.replyTo } onChange: {
            Task { @MainActor in log.targetsBeforeNextInput = log.targets }
        }

        if state == .attached { fixture.switcher.choose(fixture.c.id) }
        gate.open()
        try await waitUntil { log.targetsBeforeNextInput != nil }

        #expect(log.targetsBeforeNextInput == [state == .attached ? "c10" : "a10"])
    }

    /// 替えた先で見つからないか引用できなければ、元のアカウントのまま残して伝える。探すか読んでいる途中だったものは、元のアカウントのサーバーで続ける。
    /// 替えるために止めたままにすると、投稿できなくなる。
    @Test(arguments: State.allCases, Way.allCases)
    func staysWithTargetWhenNewServerCannotUseIt(state: State, way: Way) async throws {
        for isReply in [true, false] {
            let gate = Gate()
            let fixture = try await fixture(state, isReply: isReply, gate: gate)
            isReply ? fixture.server.remove(from: "c") : fixture.server.denyQuote(on: "c")

            switchToC(fixture, by: way)
            gate.open()
            try await waitUntil { !fixture.failures.isEmpty && fixture.isSettled }

            #expect(fixture.composer.writingAccountID == fixture.a.id)
            #expect((isReply ? fixture.composer.replyTo : fixture.composer.quoteTarget)?.id == "a10")
            #expect(fixture.failures == [SessionTexts.Failure.switchWritingAccount])
        }
    }

    /// 探しているか読んでいる途中で、ウィンドウのアカウントにログインし直したら、新しい画面一式で続ける。前の画面一式と一緒に止まったままだと、投稿できなくなる。
    @Test(arguments: [State.lookingUp, .loading])
    func continuesAfterLoggingInAgain(state: State) async throws {
        let gate = Gate()
        let fixture = try await fixture(state, isReply: true, gate: gate)

        fixture.showWindow(of: fixture.a)
        gate.open()
        try await waitUntil { fixture.isSettled }

        #expect(fixture.target == "a10")
        #expect(fixture.failures.isEmpty)
    }

    /// 書いているアカウントからログアウトしたら、付いているか探している返信先を、次のウィンドウのアカウントのサーバーで探す。
    @Test(arguments: [State.attached, .lookingUp])
    func findsTargetOnNextWindowAccountAfterLoggingOut(state: State) async throws {
        let gate = Gate()
        let fixture = try await fixture(state, isReply: true, gate: gate)

        try fixture.registry.remove(fixture.a.id)
        fixture.showWindow(of: fixture.c)
        #expect(!fixture.composer.canPost)
        try await waitUntil { fixture.isSettled }

        #expect(fixture.composer.writingAccountID == fixture.c.id)
        #expect(fixture.target == "c10")
        #expect(fixture.failures.isEmpty)
    }

    /// 入れた下書きの返信先を読んでいる間にログアウトしたら、IDのほかに分かるものがなく、もう読めないので、外して伝える。入れた公開範囲は広げない。
    @Test func tellsWhenLoadingTargetIsLostByLoggingOut() async throws {
        let gate = Gate()
        let fixture = try Fixture()
        fixture.server.hold("a", with: gate)
        #expect(fixture.composer.insert(StatusDraft(text: "入れた文", visibility: .direct, inReplyToID: "a10"), replacing: false))
        try await waitUntil { gate.waiterCount == 1 }

        try fixture.registry.remove(fixture.a.id)
        fixture.showWindow(of: fixture.c)

        #expect(fixture.isSettled)
        #expect(fixture.failures == [SessionTexts.Failure.droppedTarget(isReply: true)])
        #expect(!fixture.composer.isReplying)
        #expect(fixture.composer.text == "入れた文")
        #expect(fixture.composer.visibility == .direct)
    }

    /// 書いているアカウントのサーバーで見つからないか引用できなければ、外して伝え、投稿できるようにする。
    @Test(arguments: [State.lookingUp, .loading], [true, false])
    func tellsWhenTargetIsDropped(state: State, isReply: Bool) async throws {
        let gate = Gate()
        let fixture = try await fixture(state, isReply: isReply, gate: gate)
        isReply ? fixture.server.remove(from: "a") : fixture.server.denyQuote(on: "a")

        gate.open()
        try await waitUntil { fixture.isSettled }

        #expect(fixture.target == nil)
        #expect(!fixture.composer.isReplying && !fixture.composer.isQuoting)
        #expect(fixture.failures == [SessionTexts.Failure.droppedTarget(isReply: isReply)])
    }

    /// 替えた先の応答を待つ間に選択し直したら、後から選択したアカウントだけに替える。
    @Test func lastChoiceWins() async throws {
        let gate = Gate()
        let fixture = try await fixture(.attached, isReply: true, gate: Gate())
        fixture.server.hold("b", with: gate)
        fixture.switcher.choose(fixture.b.id)
        try await waitUntil { gate.waiterCount == 1 }

        fixture.switcher.choose(fixture.c.id)
        try await waitUntil { fixture.isSettled }
        gate.open()

        #expect(fixture.composer.writingAccountID == fixture.c.id)
        #expect(fixture.target == "c10")
        #expect(fixture.failures.isEmpty)
    }

    /// 待つ間に、替えるのをやめることになったとき。
    enum Abandonment: CaseIterable, Sendable {
        /// 返信先を外した。
        case clearedReply
        /// 選択したアカウントからログアウトした。
        case loggedOut
    }

    /// 待つ間に返信先を替えるか、選択したアカウントからログアウトしたら、替えずに、投稿できるようにする。
    @Test(arguments: Abandonment.allCases)
    func abandonsSwitch(abandonment: Abandonment) async throws {
        let gate = Gate()
        let fixture = try await fixture(.attached, isReply: true, gate: Gate())
        fixture.server.hold("c", with: gate)
        fixture.switcher.choose(fixture.c.id)
        try await waitUntil { gate.waiterCount == 1 }

        switch abandonment {
        case .clearedReply: fixture.composer.setReplyTarget(nil)
        case .loggedOut: try fixture.registry.remove(fixture.c.id)
        }
        gate.open()
        try await waitUntil { fixture.isSettled }

        #expect(fixture.composer.writingAccountID == fixture.a.id)
        #expect(fixture.target == (abandonment == .clearedReply ? nil : "a10"))
        #expect(fixture.failures.isEmpty)
    }

    /// 返信先を探している間にアカウントを選択し、待つ間に文を入れて替えるのをやめたときも、元のアカウントのサーバーで探すのを続ける。
    @Test func continuesLookupWhenSwitchIsAbandonedByInsertion() async throws {
        let gate = Gate()
        let fixture = try await fixture(.lookingUp, isReply: true, gate: gate)
        let destination = Gate()
        fixture.server.hold("c", with: destination)
        fixture.switcher.choose(fixture.c.id)
        try await waitUntil { destination.waiterCount == 1 }

        #expect(fixture.composer.insert(StatusDraft(text: "共有した文"), replacing: false))
        gate.open()
        destination.open()
        try await waitUntil { fixture.isSettled }

        #expect(fixture.composer.writingAccountID == fixture.a.id)
        #expect(fixture.target == "a10")
        #expect(fixture.composer.text.contains("共有した文"))
        #expect(fixture.failures.isEmpty)
    }

    /// 替えた先のサーバーの機能を読めなければ、使える公開範囲が分からないので、替えずに伝える。
    @Test func staysWhenCapabilitiesAreUnreadable() async throws {
        let fixture = try Fixture()
        fixture.server.breakInstance(of: "c")

        fixture.switcher.choose(fixture.c.id)
        try await waitUntil { fixture.isSettled }

        #expect(fixture.composer.writingAccountID == fixture.a.id)
        #expect(fixture.failures == [SessionTexts.Failure.switchWritingAccount])
    }

    /// メニューを出している間にログアウトしたアカウントを選択しても、替えず、投稿できないままにもしない。
    @Test func choosingLoggedOutAccountDoesNothing() throws {
        let fixture = try Fixture()
        try fixture.registry.remove(fixture.c.id)

        fixture.switcher.choose(fixture.c.id)

        #expect(fixture.isSettled)
        #expect(fixture.composer.writingAccountID == fixture.a.id)
    }

    /// 探すのが長引いたら伝える。替えるのと探し直すのが続く間は伝えたままにし、終わったら引っ込める。
    @Test func tellsWhenLookupIsSlow() async throws {
        let gate = Gate()
        let fixture = try await fixture(.lookingUp, isReply: true, gate: gate)
        var changes: [Bool] = []
        fixture.switcher.onSlowChange = { changes.append($0) }
        try await fixture.clock.advance(afterSleeping: .seconds(1))
        try await waitUntil { fixture.switcher.isSlow }

        gate.open()
        try await waitUntil { fixture.isSettled }

        #expect(changes == [true, false])
    }
}
