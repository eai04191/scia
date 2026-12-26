import Foundation
import Observation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// リストに足す人を探す決まり。docs/lists.mdの「メンバー」にある。
@Suite(.scratch)
@MainActor
struct ListMemberSearchModelTests {
    /// リスト9のメンバーに11、12を返し、検索には語ごとに決めた人を返すサーバー。
    private final class Server: HTTPTransport {
        private struct State {
            var found: [String: [String]] = [:]
            var gates: [String: Gate] = [:]
            var refusesSearch = false
            var changeGate = Gate(isOpen: true)
            var changeStatusCode = 200
            var searched: [String] = []
            var changes: [String] = []
        }

        private let state: Mutex<State>

        /// - Parameter found: 語ごとの、見つかる人。ない語では誰も見つからない。
        init(_ found: [String: [String]] = [:]) {
            state = Mutex(State(found: found))
        }

        /// 探すのを頼まれた語。
        var searched: [String] { state.withLock { $0.searched } }
        /// 受け取ったメンバーの変更の、メソッド。
        var changes: [String] { state.withLock { $0.changes } }

        /// 検索に失敗を返すか。
        func refuseSearch(_ refuses: Bool) {
            state.withLock { $0.refusesSearch = refuses }
        }

        /// `query`の応答を、返した門を開くまで返さない。待っている間に取り消されても、門が開いたら応答を返す。
        func hold(_ query: String) -> Gate {
            let gate = Gate()
            state.withLock { $0.gates[query] = gate }
            return gate
        }

        /// メンバーの変更の応答を、返した門を開くまで返さない。
        func holdChanges(statusCode: Int = 200) -> Gate {
            let gate = Gate()
            state.withLock { state in
                state.changeGate = gate
                state.changeStatusCode = statusCode
            }
            return gate
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = try #require(request.url)
            func respond(_ accounts: [String], statusCode: Int = 200) throws -> (Data, HTTPURLResponse) {
                let encoder = JSONEncoder()
                encoder.keyEncodingStrategy = .convertToSnakeCase
                let body = statusCode == 200 ? try encoder.encode(accounts.map(ListMemberSearchModelTests.account)) : Data(#"{"error":"だめ"}"#.utf8)
                return (body, try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)))
            }
            guard url.path() == "/api/v1/accounts/search" else {
                guard let method = request.httpMethod, method != "GET" else { return try respond(["11", "12"]) }
                let (gate, statusCode) = state.withLock { state in
                    state.changes.append(method)
                    return (state.changeGate, state.changeStatusCode)
                }
                try await gate.wait()
                return try respond([], statusCode: statusCode)
            }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(items.contains(URLQueryItem(name: "following", value: "true")))
            let query = items.first { $0.name == "q" }?.value ?? ""
            let (gate, refuses, found) = state.withLock { state in
                state.searched.append(query)
                return (state.gates[query], state.refusesSearch, state.found[query] ?? [])
            }
            // 別のタスクで待つと、呼び出し元の取り消しが届かない。
            try await Task { try await gate?.wait() }.value
            return try respond(found, statusCode: refuses ? 500 : 200)
        }
    }

    @MainActor
    private struct Opened {
        private static let debounce = Duration.milliseconds(150)

        let server: Server
        let members: AccountListModel
        let model: ListMemberSearchModel
        let tasks = TaskScope()
        private let session: AccountSession
        private let clock = TestClock()

        /// メンバーを読み終えたところで開く。
        init(_ server: Server) async throws {
            self.server = server
            session = AccountSession.testing(transport: server, clock: clock)
            members = AccountListModel(kind: .listMembers(listID: "9"), session: session)
            model = ListMemberSearchModel(members: members, client: session.client, debounce: Self.debounce, clock: clock, tasks: tasks)
            members.startIfNeeded()
            try await waitUntil { [members] in members.isLoaded }
        }

        /// 見つかった人のID。見つかった人を出していなければnil。
        var foundIDs: [String]? {
            guard case .found(let accounts) = model.content else { return nil }
            return accounts.map(\.id)
        }

        var hasFailed: Bool {
            guard case .failed = model.content else { return false }
            return true
        }

        /// 変換を終えた文字として`text`を打つ。
        func type(_ text: String) {
            model.update(text, isComposing: false)
        }

        /// 打つのが止まってから探し始めるまでの待ちを過ごす。
        func passDebounce() async throws {
            try await clock.advance(afterSleeping: Self.debounce)
        }

        /// 探し終えるまで待つ。取り消したものも終わるまで待つ。
        func settle() async throws {
            try await waitUntil { tasks.runningCount == 0 }
        }

        func close() {
            session.close()
        }
    }

    private nonisolated static func account(_ id: String) -> Account {
        Account(id: id, username: "u\(id)", acct: "u\(id)", displayName: "", avatar: nil)
    }

    // MARK: - 探す

    /// 見つからなかったと言うのは、探し終えた語だけ。最初の応答を待つ間は何も出さず、打ち足したら、次の応答が届くまで前に探した語のまま残す。空にしてから打ったら残さない。
    @Test func waitingIsNotTakenAsNotFound() async throws {
        let server = Server()
        let opened = try await Opened(server)
        defer { opened.close() }
        #expect(opened.model.content == .hint)

        let steps: [(text: String, contentWhileWaiting: ListMemberSearchModel.Content)] = [
            ("ねこ", .waiting), ("ねこみ", .notFound(query: "ねこ")), ("", .hint), ("ねこみ", .waiting),
        ]
        for (text, contentWhileWaiting) in steps {
            opened.type(text)
            #expect(opened.model.content == contentWhileWaiting)
            guard !text.isEmpty else {
                #expect(!opened.model.isSearching)
                continue
            }
            let gate = server.hold(text)
            try await opened.passDebounce()
            try await waitUntil { gate.waiterCount == 1 }
            #expect(opened.model.content == contentWhileWaiting)
            #expect(opened.model.isSearching)

            gate.open()
            try await opened.settle()
            #expect(opened.model.content == .notFound(query: text))
            #expect(opened.model.query == text)
            #expect(!opened.model.isSearching)
        }
        #expect(server.searched == ["ねこ", "ねこみ", "ねこみ"])
    }

    /// 打ち直しても、次の応答が届くまでは前の語で見つかった人を残す。空にしてから打ったら残さない。
    @Test func previousPeopleStayUntilNextAnswer() async throws {
        let server = Server(["ねこ": ["21", "22"], "ねこみ": ["23"]])
        let opened = try await Opened(server)
        defer { opened.close() }
        opened.type("ねこ")
        try await opened.passDebounce()
        try await opened.settle()
        #expect(opened.foundIDs == ["21", "22"])

        let gate = server.hold("ねこみ")
        opened.type("ねこみ")
        try await opened.passDebounce()
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.foundIDs == ["21", "22"])
        #expect(opened.model.isSearching)

        gate.open()
        try await opened.settle()
        #expect(opened.foundIDs == ["23"])

        opened.type("")
        opened.type("いぬ")
        #expect(opened.model.content == .waiting)
    }

    /// 打っている間は探さず、止まってから最後の語だけで探す。前後の空白だけが変わっても探さない。
    @Test func searchesOnceAfterTypingStops() async throws {
        let server = Server(["ねこ": ["21"]])
        let opened = try await Opened(server)
        defer { opened.close() }
        opened.type("ね")
        opened.type("ねこ")
        try await opened.passDebounce()
        try await opened.settle()
        #expect(server.searched == ["ねこ"])

        opened.type(" ねこ　")
        #expect(!opened.model.isSearching)
        opened.type("  ")
        #expect(opened.model.content == .hint)
        try await opened.settle()
        #expect(server.searched == ["ねこ"])
    }

    /// 変換の途中の文字では探さず、出しているものも変えない。確定したら、変換の途中と同じ文字でも探す。
    @Test func composingTextIsNotSearched() async throws {
        let server = Server(["猫": ["21"], "猫背": ["22"]])
        let opened = try await Opened(server)
        defer { opened.close() }
        opened.model.update("ね", isComposing: true)
        opened.model.update("猫", isComposing: true)
        #expect(opened.model.content == .hint)
        #expect(opened.tasks.runningCount == 0)

        opened.type("猫")
        try await opened.passDebounce()
        try await opened.settle()
        #expect(opened.foundIDs == ["21"])

        opened.model.update("猫背", isComposing: true)
        #expect(opened.foundIDs == ["21"])
        #expect(opened.model.query == "猫")
        #expect(opened.tasks.runningCount == 0)
        opened.type("猫背")
        try await opened.passDebounce()
        try await opened.settle()
        #expect(opened.foundIDs == ["22"])
        #expect(server.searched == ["猫", "猫背"])
    }

    /// 探せなかったら、語を変えなくてもすぐに探し直せる。探し直している間も理由を残し、重ねて頼まれても1度だけ探す。
    @Test func failedWordIsSearchedAgain() async throws {
        let server = Server(["ねこ": ["21"]])
        server.refuseSearch(true)
        let opened = try await Opened(server)
        defer { opened.close() }
        opened.type("ねこ")
        try await opened.passDebounce()
        try await opened.settle()
        #expect(opened.hasFailed)
        #expect(!opened.model.isSearching)

        server.refuseSearch(false)
        let gate = server.hold("ねこ")
        opened.model.retry()
        try await waitUntil { gate.waiterCount == 1 }
        opened.model.retry()
        #expect(opened.hasFailed)
        #expect(opened.model.isSearching)

        gate.open()
        try await opened.settle()
        #expect(opened.foundIDs == ["21"])
        #expect(server.searched == ["ねこ", "ねこ"])

        // 探せているときは、頼まれても探さない。
        opened.model.retry()
        #expect(!opened.model.isSearching)
    }

    /// 探せなかったあとに打ち直したら、次の応答が届くまで理由を残し、届いたら替える。見つからなかったあとに探せなかったときも、理由に替える。
    @Test func failureStaysUntilNextAnswer() async throws {
        let server = Server()
        server.refuseSearch(true)
        let opened = try await Opened(server)
        defer { opened.close() }
        opened.type("ねこ")
        try await opened.passDebounce()
        try await opened.settle()

        server.refuseSearch(false)
        opened.type("ねこみ")
        #expect(opened.hasFailed)
        #expect(opened.model.isSearching)
        try await opened.passDebounce()
        try await opened.settle()
        #expect(opened.model.content == .notFound(query: "ねこみ"))

        server.refuseSearch(true)
        opened.type("ね")
        try await opened.passDebounce()
        try await opened.settle()
        #expect(opened.hasFailed)
        opened.type("")
        #expect(opened.model.content == .hint)
        opened.type("ねこ")
        #expect(opened.model.content == .waiting)
    }

    /// 打ち直すか空にしたあとに届いた、前の語の応答と失敗は捨てる。
    @Test(arguments: ["いぬ", ""], [true, false])
    func answerToPreviousWordIsDiscarded(next: String, refuses: Bool) async throws {
        let server = Server(["ねこ": ["21"], "いぬ": ["31"]])
        let opened = try await Opened(server)
        defer { opened.close() }
        let gate = server.hold("ねこ")
        server.refuseSearch(refuses)
        opened.type("ねこ")
        try await opened.passDebounce()
        try await waitUntil { gate.waiterCount == 1 }

        server.refuseSearch(false)
        opened.type(next)
        if !next.isEmpty {
            try await opened.passDebounce()
            try await waitUntil { opened.foundIDs == ["31"] }
        }
        gate.open()
        try await opened.settle()
        #expect(!opened.model.isSearching)
        if next.isEmpty {
            #expect(opened.model.content == .hint)
            opened.type("いぬ")
            #expect(opened.model.content == .waiting)
        } else {
            #expect(opened.foundIDs == ["31"])
        }
    }

    // MARK: - 足す、外す

    /// 入っている人は外し、入っていない人は足す。サーバーが受け付けてから変え、送っている途中にもう一度選択しても重ねて送らない。
    @Test(arguments: [("11", "DELETE"), ("21", "POST")])
    func togglingChangesMembershipOnceAccepted(id: String, method: String) async throws {
        let server = Server()
        let opened = try await Opened(server)
        defer { opened.close() }
        let account = Self.account(id)
        let wasMember = method == "DELETE"
        #expect(opened.model.isMember(account) == wasMember)

        let gate = server.holdChanges()
        opened.model.toggle(account)
        opened.model.toggle(account)
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.model.isChanging(account))
        #expect(!opened.model.isChanging(Self.account("12")))
        #expect(opened.model.isMember(account) == wasMember)

        gate.open()
        try await waitUntil { !opened.model.isChanging(account) }
        #expect(opened.model.isMember(account) == !wasMember)
        #expect(server.changes == [method])
    }

    /// 受け付けられなければ、入っているかを変えずに、メンバーの画面のモデルから理由を伝える。
    @Test func refusedToggleKeepsMembership() async throws {
        let server = Server()
        let opened = try await Opened(server)
        defer { opened.close() }
        var failures: [ListMembershipModel.Operation] = []
        opened.members.onMemberFailure = { operation, _ in failures.append(operation) }
        let account = Self.account("21")
        server.holdChanges(statusCode: 422).open()

        opened.model.toggle(account)
        try await waitUntil { !opened.model.isChanging(account) }
        #expect(!opened.model.isMember(account))
        #expect(failures == [.add])
    }

    /// メンバーの画面で外している途中の人と、外し終えた人も、探した結果にそのまま出る。
    @Test func changesMadeInMembersAreShown() async throws {
        let server = Server()
        let opened = try await Opened(server)
        defer { opened.close() }
        let account = Self.account("11")
        var states = Observations { [model = opened.model] in "\(model.isMember(account)) \(model.isChanging(account))" }.makeAsyncIterator()
        #expect(await states.next() == "true false")

        let gate = server.holdChanges()
        opened.members.changeMember(account, adds: false)
        #expect(await states.next() == "true true")
        gate.open()
        #expect(await states.next() == "false false")
    }
}
