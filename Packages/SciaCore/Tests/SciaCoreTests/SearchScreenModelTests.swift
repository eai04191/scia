import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 検索の画面で、候補と結果のどちらを並べ、確定したときに何を残すか。決まりはdocs/search.mdにある。
@Suite(.scratch)
@MainActor
struct SearchScreenModelTests {
    /// 語`q`の候補には`c-q`、結果には`r-q`のユーザーを1人返すサーバー。ハッシュタグは候補でも結果でも`q`、投稿は結果に1件。
    private final class Server: HTTPTransport {
        private struct State {
            var gates: [String: Gate] = [:]
            var refused: Set<String> = []
            var searches: [String] = []
            var cancelledCount = 0
        }

        private let state = Mutex(State())
        /// 候補を探すときに頼まれる件数。結果のハッシュタグとは、これだけが違う。
        private let completionLimit: Int

        @MainActor init() {
            completionLimit = SearchScreenModelTests.completion.limit
        }

        /// 結果を頼まれた語と種類。
        var searches: [String] { state.withLock { $0.searches } }
        /// 応答を待っている間に取り消された結果の数。
        var cancelledCount: Int { state.withLock { $0.cancelledCount } }

        /// 失敗を返す結果の種類。
        func refuse(_ types: String...) {
            state.withLock { $0.refused = Set(types) }
        }

        /// `query`の結果を、返した門を開くまで返さない。
        func hold(_ query: String) -> Gate {
            let gate = Gate()
            state.withLock { $0.gates[query] = gate }
            return gate
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = try #require(request.url)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let query = items.first { $0.name == "q" }?.value ?? ""
            let type = items.first { $0.name == "type" }?.value
            func respond(_ body: String, statusCode: Int = 200) throws -> (Data, HTTPURLResponse) {
                (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)))
            }
            if url.path() == "/api/v1/accounts/search" {
                return try respond("[\(try Self.account("c-\(query)", acct: query))]")
            }
            let hashtags = #"{"name":"\#(query)","url":"https://example.social/tags/x","history":[]}"#
            if type == "hashtags", items.first(where: { $0.name == "limit" })?.value == "\(completionLimit)" {
                return try respond(#"{"accounts":[],"statuses":[],"hashtags":[\#(hashtags)]}"#)
            }
            let (gate, isRefused) = state.withLock { state in
                state.searches.append("\(query) \(type ?? "すべて")")
                return (state.gates[query], state.refused.contains(type ?? "すべて"))
            }
            do {
                try await gate?.wait()
            } catch {
                state.withLock { $0.cancelledCount += 1 }
                throw error
            }
            guard !isRefused else { return try respond(#"{"error":"だめ"}"#, statusCode: 403) }
            let accounts = try ["accounts", nil].contains(type) ? Self.account("r-\(query)", acct: query) : ""
            let statuses = try type == "statuses" ? String(decoding: TimelineModelFixtures.body([1]), as: UTF8.self) : "[]"
            return try respond(#"{"accounts":[\#(accounts)],"statuses":\#(statuses),"hashtags":[\#(type == "hashtags" ? hashtags : "")]}"#)
        }

        private static func account(_ id: String, acct: String) throws -> String {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            return String(decoding: try encoder.encode(Account(id: id, username: "u", acct: acct, displayName: "", avatar: nil)), as: UTF8.self)
        }
    }

    private static let completion = TuningCatalog.completionSettings(in: TuningStore(defaults: nil))

    @MainActor
    private final class Opened {
        let server: Server
        let recents = RecentSearches(defaults: TestScratch.defaults("SearchScreenModelTests"), account: "@alice@example.social")
        private(set) var model: SearchScreenModel?
        let display = RecordingTimelineDisplay()
        /// `onSubmit`、`onLeaveResults`、`onShowsListChange`、`onFound`で届いたこと。
        private(set) var events: [String] = []
        let clock = TestClock()
        private let session: AccountSession

        init(_ server: Server) {
            self.server = server
            session = AccountSession.testing(transport: server, clock: clock)
            let model = SearchScreenModel(recents: recents, session: session)
            self.model = model
            model.onSubmit = { [weak self] in self?.events.append("確定 \($0)") }
            model.onLeaveResults = { [weak self] in self?.events.append("結果を離れる \(self?.rows.joined(separator: " ") ?? "")") }
            model.onShowsListChange = { [weak self] in self?.events.append($0 ? "出す" : "隠す") }
            model.onFound = { [weak self] found in
                if case .account(let account) = found { self?.events.append("見つかった \(account.id)") }
            }
            model.display = display
            model.startIfNeeded()
        }

        var rows: [String] {
            display.entries.map { entry in
                switch entry {
                case .account(let account): "@\(account.id)"
                case .status(let status): "s\(status.id)"
                case .search(.heading(let category)): "[\(category.rawValue)]"
                case .search(.hashtag(let hashtag)): "#\(hashtag.name)"
                case .search(.showAll(let category)): "all-\(category.rawValue)"
                case .search(.failed(let category, _)): "failed-\(category.rawValue)"
                case .search(.action(.search(let text))): "search-\(text)"
                case .search(.action): "open"
                case .search(.recentsHeading): "[recents]"
                case .search(.recent(let query)): "recent-\(query)"
                default: "?"
                }
            }
        }

        /// 語を打ち、その語の候補が並ぶまで待つ。
        func type(_ text: String) async throws {
            model?.update(text, isComposing: false)
            try await clock.advance(afterSleeping: completion.debounce)
            try await waitUntil { rows.contains("@c-\(text)") && isIdle }
        }

        var isIdle: Bool { model?.runningTaskCount == 0 }

        /// 画面を手放す。
        func release() {
            model = nil
        }

        func close() {
            session.close()
        }
    }

    private static func candidates(_ word: String) -> [String] { ["[accounts]", "@c-\(word)", "[hashtags]", "#\(word)"] }
    private static func results(_ word: String) -> [String] { ["[accounts]", "@r-\(word)", "[hashtags]", "#\(word)", "[statuses]", "s1"] }

    // MARK: - 確定

    /// 打った語を確定したら、候補のユーザーとハッシュタグを、結果が届くまで残す。その語の候補が届く前に確定したら、並んでいる前の語の候補を残す。
    @Test(arguments: ["cat", "cats"])
    func candidatesStayUntilResultsOfTypedWordArrive(confirmed: String) async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        try await opened.type("cat")
        #expect(opened.rows == ["search-cat"] + Self.candidates("cat"))

        let gate = server.hold(confirmed)
        model.update(confirmed, isComposing: false)
        model.submit(confirmed)
        #expect(model.isShowingResults)
        #expect(opened.rows == Self.candidates("cat"))
        #expect(opened.recents.queries == [confirmed])

        gate.open()
        try await waitUntil { opened.isIdle }
        #expect(opened.rows == Self.results(confirmed))
        #expect(server.searches.count == 3)
    }

    /// URLで渡された語のように、打った語と違う語を確定したら、前に打った語の候補と結果を、結果が届くまでの間も、また候補を出したときも並べない。
    @Test(arguments: [false, true])
    func candidatesOfAnotherWordAreDropped(fromResults: Bool) async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        try await opened.type("cat")
        if fromResults {
            model.submit("cat")
            try await waitUntil { opened.isIdle }
        }

        let gate = server.hold("dog")
        model.submit("dog")
        #expect(opened.rows == [])
        #expect(opened.display.contentState == .loading)
        #expect(!opened.events.contains("隠す"))
        gate.open()
        try await waitUntil { opened.isIdle }
        #expect(opened.rows == Self.results("dog"))

        model.beginEditing("dog")
        #expect(opened.rows == ["search-dog"])
    }

    /// 結果は一番上から見せる。あとから届いた分では位置を変えない。候補に替えたときも一番上から見せ、結果に戻したときは、画面が記録した位置に置き直せるよう動かさない。
    @Test func resultsStartFromTop() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        try await opened.type("cat")

        var shown = opened.display.entriesCalls.count
        model.submit("cat")
        try await waitUntil { opened.isIdle }
        let submitted = opened.display.entriesCalls.dropFirst(shown)
        #expect(submitted.allSatisfy { $0.isTransition })
        #expect(submitted.map(\.isFromTop) == [true, false, false, false])

        shown = opened.display.entriesCalls.count
        model.beginEditing("cat")
        #expect(opened.display.entriesCalls.dropFirst(shown).map(\.topID) == [.search("action-search(\"cat\")")])

        shown = opened.display.entriesCalls.count
        model.returnToResults()
        let returned = try #require(opened.display.entriesCalls.last)
        #expect(opened.display.entriesCalls.count == shown + 1)
        #expect(returned.keepsOffset && returned.topID == nil && !returned.isFromTop)
    }

    /// 最近の検索が並んでいるときに確定したら、その語を打ったときと同じ行にその場で替えてから、閉じる動きで消す。最近の検索を全部閉じる動きで消すと、薄くなっていく行に、中央の読み込み中が重なって見えるため。
    @Test func recentsAreReplacedByActionRowBeforeClosing() throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        opened.recents.record("cat")
        opened.recents.record("dog")
        model.startIfNeeded()
        #expect(opened.rows == ["[recents]", "recent-dog", "recent-cat"])

        let shown = opened.display.entriesCalls.count
        #expect(model.select(.recent("cat")) == nil)
        let calls = opened.display.entriesCalls.dropFirst(shown)
        #expect(calls.map { $0.entries.map(\.id) } == [[.search("action-search(\"cat\")")], []])
        #expect(calls.map(\.isTransition) == [false, true])
        #expect(opened.display.contentState == .loading)
    }

    /// 空の語は確定しない。
    @Test func emptyWordIsNotSubmitted() throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)

        model.submit(" 　")
        #expect(!model.isShowingResults)
        #expect(opened.events.isEmpty)
        #expect(opened.recents.queries.isEmpty)
    }

    /// 別の語を確定したら、前の語の検索はやめる。遅れて届いても並べない。
    @Test func previousSearchStops() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        let gate = server.hold("cat")
        model.submit("cat")
        try await waitUntil { gate.waiterCount == 3 }

        model.submit("dog")
        try await waitUntil { opened.isIdle }
        gate.open()
        #expect(opened.rows == Self.results("dog"))
    }

    // MARK: - 打ち直しと、結果に戻す

    /// 検索欄にフォーカスを入れたら候補に替え、閉じたら確定した語の結果に戻す。候補を並べている間に届いた結果は、戻したときに並べる。
    @Test func resultsReturnAfterEditing() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        try await opened.type("cat")
        #expect(model.returnToResults() == nil)

        let gate = server.hold("cat")
        model.submit("cat")
        #expect(model.returnToResults() == nil)
        try await waitUntil { gate.waiterCount == 3 }
        model.beginEditing("cat")
        #expect(!model.isShowingResults)
        #expect(opened.rows == ["search-cat"] + Self.candidates("cat"))
        model.update("", isComposing: false)
        #expect(opened.rows == ["[recents]", "recent-cat"])

        gate.open()
        try await waitUntil { opened.isIdle }
        #expect(opened.rows == ["[recents]", "recent-cat"])
        #expect(opened.display.contentState == .loaded)

        #expect(model.returnToResults() == "cat")
        #expect(model.isShowingResults)
        #expect(opened.rows == Self.results("cat"))
        #expect(opened.events == ["出す", "確定 cat", "結果を離れる \(Self.candidates("cat").joined(separator: " "))"])
    }

    /// 結果がそろう前に打ち直しをやめて結果へ戻したら、確定した操作の続きとして、候補からその時点の結果へ動きで置き換える。そろったあとに戻したら、動かさずに置き換える。
    @Test(arguments: [false, true])
    func returningTransitionsOnlyUntilResultsSettle(hasSettled: Bool) async throws {
        let server = Server()
        let gate = server.hold("cat")
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        model.submit("cat")
        try await waitUntil { server.searches.count >= 3 }
        if hasSettled {
            gate.open()
            try await waitUntil { opened.rows == Self.results("cat") }
        }
        model.beginEditing("cat")
        try await waitUntil { opened.rows.contains("search-cat") }
        let shown = opened.display.entriesCalls.count

        #expect(model.returnToResults() == "cat")

        let calls = opened.display.entriesCalls.dropFirst(shown)
        #expect(calls.map(\.isTransition) == [!hasSettled])
        #expect(calls.allSatisfy { $0.keepsOffset && !$0.isFromTop })
        #expect(opened.rows == (hasSettled ? Self.results("cat") : []))
        #expect(opened.display.contentState == (hasSettled ? .loaded : .loading))
    }

    /// 結果を並べている間は、画面が欄の語を替えても結果のまま。変換の途中の文字では候補を変えず、確定したら、同じ文字でも探す。
    @Test func onlyConfirmedTextWhileTypingChangesCandidates() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        model.update("cat", isComposing: true)
        #expect(opened.rows == [])
        try await opened.type("cat")

        model.submit("cat")
        try await waitUntil { opened.isIdle }
        model.update("", isComposing: false)
        model.update("dog", isComposing: false)
        #expect(model.isShowingResults)
        #expect(opened.rows == Self.results("cat"))
        #expect(opened.isIdle)
    }

    /// 確定したハンドルの人が見つかったら伝える。打ち直している間に見つかったら、検索欄の語と違う人が開くので伝えない。
    @Test(arguments: [false, true])
    func foundPersonIsReportedOnlyWhileShowingResults(isEditing: Bool) async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        let gate = server.hold("bob@remote.example")
        model.submit("@bob@remote.example")
        try await waitUntil { gate.waiterCount == 3 }
        if isEditing {
            model.beginEditing("")
        }

        gate.open()
        try await waitUntil { opened.isIdle }
        #expect(opened.events.contains("見つかった r-bob@remote.example") == !isEditing)
    }

    // MARK: - リスト

    /// 候補も最近の検索もなければリストを隠し、結果を並べている間は、届く前も隠さない。
    @Test func listIsHiddenOnlyWithoutCandidates() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        #expect(!model.showsList)

        try await opened.type("cat")
        model.update("", isComposing: false)
        #expect(opened.events == ["出す", "隠す"])

        let gate = server.hold("cat")
        model.submit("cat")
        #expect(opened.rows == [])
        #expect(model.showsList)
        gate.open()
        try await waitUntil { opened.isIdle }
        model.beginEditing("")
        #expect(opened.rows == ["[recents]", "recent-cat"])
        model.removeAllRecents()
        #expect(!model.showsList)
        model.returnToResults()
        #expect(model.showsList)
    }

    /// pull to refresh、再試行、末尾への接近は、結果を並べている間だけ効く。
    @Test func reloadingNeedsResults() async throws {
        let server = Server()
        server.refuse("accounts")
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        model.submit("cat")
        try await waitUntil { opened.isIdle }
        #expect(server.searches.count == 3)

        model.beginEditing("")
        #expect(await model.refresh() == nil)
        model.retry()
        model.approachEnd()
        #expect(opened.isIdle)
        #expect(server.searches.count == 3)

        model.returnToResults()
        model.retry()
        try await waitUntil { opened.isIdle }
        #expect(server.searches.last == "cat accounts")
        model.approachEnd()
        try await waitUntil { opened.isIdle }
        #expect(server.searches.last == "cat statuses")
        #expect(server.searches.count == 5)
        server.refuse("hashtags")
        #expect(await model.refresh() != nil)
        #expect(server.searches.count == 8)
    }

    /// あとからつないだリストにも、今並べているものを渡す。
    @Test(arguments: [false, true])
    func laterListGetsShownRows(isShowingResults: Bool) async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        try await opened.type("cat")
        if isShowingResults {
            model.submit("cat")
            try await waitUntil { opened.isIdle }
        }

        let other = RecordingTimelineDisplay()
        model.display = other
        #expect(other.entries == opened.display.entries)
        #expect(!other.entries.isEmpty)
    }

    /// 手放したら、結果も候補も探すのをやめる。
    @Test func releasedScreenStopsSearching() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let gate = server.hold("cat")
        opened.model?.submit("cat")
        opened.model?.beginEditing("cats")
        try await waitUntil { gate.waiterCount == 3 && opened.clock.sleeperCount(dueWithin: Self.completion.debounce) == 1 }

        opened.release()
        try await waitUntil { server.cancelledCount == 3 && opened.clock.sleeperCount(dueWithin: Self.completion.debounce) == 0 }
    }

    // MARK: - 行

    /// 語を確定する行、開くだけの行、最近の検索に残す行は、種類で決まる。
    struct RowCase: Sendable, CustomTestStringConvertible {
        let typed: String
        let row: SearchRow
        var submitted: String?
        var opens: SearchScreenModel.Destination?
        var recents: [String] = []
        var testDescription: String { row.id }

        static let all: [RowCase] = [
            RowCase(typed: "cat", row: .action(.search("cat")), submitted: "cat", recents: ["cat"]),
            RowCase(typed: "bob@remote.example", row: .action(.openHandle(acct: "bob@remote.example")), submitted: "@bob@remote.example", recents: ["@bob@remote.example"]),
            RowCase(typed: "#cat", row: .action(.openHashtag(name: "cat")), opens: .hashtag(name: "cat"), recents: ["#cat"]),
            RowCase(typed: "", row: .recent("cat"), submitted: "cat", recents: ["cat"]),
            RowCase(typed: "cat", row: .heading(.accounts)),
            RowCase(typed: "", row: .recentsHeading),
        ]
    }

    @Test(arguments: RowCase.all)
    func selectingRow(_ row: RowCase) throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        model.update(row.typed, isComposing: false)

        #expect(model.select(row.row) == row.opens)
        #expect(opened.events.filter { $0.hasPrefix("確定") } == (row.submitted.map { ["確定 \($0)"] } ?? []))
        #expect(model.isShowingResults == (row.submitted != nil))
        #expect(opened.recents.queries == row.recents)
    }

    /// URLを開く行は確定する。候補と結果のハッシュタグは開くだけで、最近の検索に残さない。
    @Test func selectingURLAndHashtagRows() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        let hashtag = try MastodonDecoder.make().decode(Hashtag.self, from: Data(#"{"name":"neko","url":"https://example.social/tags/neko","history":[]}"#.utf8))
        #expect(model.select(.hashtag(hashtag)) == .hashtag(name: "neko"))
        #expect(opened.recents.queries.isEmpty)

        let url = try #require(URL(string: "https://remote.example/@bob"))
        model.update("https://remote.example/@bob", isComposing: false)
        #expect(model.select(.action(.openURL(url))) == nil)
        try await waitUntil { opened.isIdle }
        #expect(server.searches == ["https://remote.example/@bob すべて"])
        #expect(opened.events.last == "見つかった r-https://remote.example/@bob")
    }

    /// 「すべて見る」では、確定した語のその種類を開く。読めなかった種類の行では、その種類だけを探し直す。
    @Test func selectingRowsOfResults() async throws {
        let server = Server()
        server.refuse("accounts", "hashtags")
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        #expect(model.select(.showAll(.accounts)) == nil)
        model.submit("cat")
        try await waitUntil { opened.isIdle }
        #expect(model.select(.showAll(.hashtags)) == .results(.text("cat"), .hashtags))
        #expect(opened.rows == ["[accounts]", "failed-accounts", "[hashtags]", "failed-hashtags", "[statuses]", "s1"])

        #expect(model.select(.failed(.accounts, ErrorPresentation(message: "だめ", code: nil))) == nil)
        try await waitUntil { opened.isIdle }
        #expect(server.searches.count == 4)
        #expect(server.searches.last == "cat accounts")
    }

    /// 最近の検索は、消すとその場で並びから消え、ほかのウィンドウで確定した語は、また開いたときに並ぶ。打っている間は並びを変えない。
    @Test func recentSearchesFollowChanges() async throws {
        let server = Server()
        let opened = Opened(server)
        defer { opened.close() }
        let model = try #require(opened.model)
        opened.recents.record("cat")
        opened.recents.record("dog")
        model.startIfNeeded()
        #expect(opened.rows == ["[recents]", "recent-dog", "recent-cat"])
        model.removeRecent("dog")
        #expect(opened.rows == ["[recents]", "recent-cat"])

        model.update("fox", isComposing: false)
        model.startIfNeeded()
        #expect(opened.rows == ["search-fox"])
    }
}
