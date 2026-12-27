import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

@MainActor
@Suite(.serialized)
struct SearchModelTests {
    /// モデルが始める処理の親。手放すと閉じるので、テストの間は持っておく。
    private let tasks = TaskScope()

    /// 検索の1回の問い合わせ。
    struct Query: Sendable {
        let type: String?
        let resolve: String?
        let limit: Int
        let offset: Int

        init(_ request: URLRequest) {
            let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            type = value("type")
            resolve = value("resolve")
            limit = value("limit").flatMap(Int.init) ?? 0
            offset = value("offset").flatMap(Int.init) ?? 0
        }
    }

    /// 問い合わせごとに`respond`の結果を返す。nilなら、待てば直る失敗を返す。`MastodonClient`が自分では再送しない500にする。
    nonisolated private static func transport(_ respond: @escaping @Sendable (Query) throws -> Data?) -> RoutedTransport {
        RoutedTransport { request in
            guard let body = try respond(Query(request)) else { return (500, Data()) }
            return (200, body)
        }
    }

    /// - Parameter accts: `accounts`と同じ順の、ユーザーの`acct`。省くと、番号ごとに違うほかのサーバーの人にする。
    nonisolated private static func body(accounts: [Int] = [], accts: [String]? = nil, statuses: [Int] = [], hashtags: [String] = []) throws -> Data {
        let statusesJSON = String(decoding: try TimelineModelFixtures.body(statuses), as: UTF8.self)
        let url = try #require(Bundle.module.url(forResource: "account", withExtension: "json", subdirectory: "Fixtures"))
        let template = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let accountsJSON = try zip(accounts, accts ?? accounts.map { "user\($0)@remote.example" }).map { number, acct in
            var account = template
            account["id"] = "a\(number)"
            account["username"] = String(acct.prefix { $0 != "@" })
            account["acct"] = acct
            return String(decoding: try JSONSerialization.data(withJSONObject: account), as: UTF8.self)
        }
        let hashtagsJSON = hashtags.map { #"{"name":"\#($0)","url":"https://example.social/tags/x","history":[]}"# }
        return Data(#"{"accounts":[\#(accountsJSON.joined(separator: ","))],"statuses":\#(statusesJSON),"hashtags":[\#(hashtagsJSON.joined(separator: ","))]}"#.utf8)
    }

    private func makeModel(_ text: String, scope: SearchModel.Scope = .all, carriedAccounts: [Account] = [], carriedHashtags: [Hashtag] = [], handles: HandleMatcher? = nil, transport: RoutedTransport) throws -> (SearchModel, RecordingTimelineDisplay) {
        let input = try #require(SearchInput(text))
        let model = SearchModel(input: input, scope: scope, carriedAccounts: carriedAccounts, carriedHashtags: carriedHashtags, handles: handles ?? TimelineModelFixtures.handles(), client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: tasks)
        let display = RecordingTimelineDisplay()
        model.display = display
        return (model, display)
    }

    private static func rows(_ display: RecordingTimelineDisplay) -> [String] {
        display.entries.map { entry in
            switch entry {
            case .account(let account): "@\(account.id)"
            case .status(let status): "s\(status.id)"
            case .search(.heading(let category)): "[\(category.rawValue)]"
            case .search(.hashtag(let hashtag)): "#\(hashtag.name)"
            case .search(.showAll(let category)): "all-\(category.rawValue)"
            case .search(.failed(let category, _)): "failed-\(category.rawValue)"
            default: "?"
            }
        }
    }

    /// 種類を分けて並行に読み、ユーザー、ハッシュタグ、投稿の順に見出しを付けて並べる。ユーザーとハッシュタグは5件までにし、多ければ「すべて見る」を出す。
    @Test func allScopeOrdersSectionsAndLimitsPreviews() async throws {
        let transport = Self.transport { query in
            switch query.type {
            case "accounts": try Self.body(accounts: Array(1...6))
            case "hashtags": try Self.body(hashtags: ["a", "b"])
            case "statuses": try Self.body(statuses: [3, 2, 1])
            default: nil
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(Self.rows(display) == ["[accounts]", "@a1", "@a2", "@a3", "@a4", "@a5", "all-accounts", "[hashtags]", "#a", "#b", "[statuses]", "s3", "s2", "s1"])
        #expect(display.contentState == .loaded)
        let queries = transport.requests.map(Query.init)
        #expect(Set(queries.compactMap(\.type)) == ["accounts", "hashtags", "statuses"])
        // 知らない相手のサーバーのユーザーを探すのは、ユーザーだけ。
        #expect(queries.first { $0.type == "accounts" }?.resolve == "true")
        #expect(queries.first { $0.type == "hashtags" }?.resolve == "false")
        #expect(queries.first { $0.type == "accounts" }?.limit == SearchModel.previewCount + 1)
    }

    /// 投稿の続きは、読めた件数ではなく頼んだ件数を足した`offset`で読む。重なった投稿は除き、0件が返るまで続きがあるとする。
    @Test func statusesPageByRequestedOffset() async throws {
        let transport = Self.transport { query in
            guard query.type == "statuses" else { return try Self.body() }
            return switch query.offset {
            // サーバーがミュートした人の投稿を除いて、頼んだ件数より少なく返す。
            case 0: try Self.body(statuses: [10, 9])
            case query.limit: try Self.body(statuses: [9, 8])
            default: try Self.body()
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.footerState == .idle)

        model.approachEnd()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[statuses]", "s10", "s9", "s8"])
        #expect(display.footerState == .idle)

        model.approachEnd()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.footerState == .reachedEnd)
        let offsets = transport.requests.map(Query.init).filter { $0.type == "statuses" }.map(\.offset)
        #expect(offsets == [0, 20, 40])
    }

    /// 0件の種類は見出しごと出さない。全文検索のないサーバーで、毎回空の投稿の見出しを出さないため。
    @Test func emptyCategoriesAreHidden() async throws {
        let transport = Self.transport { query in
            query.type == "accounts" ? try Self.body(accounts: [1]) : try Self.body()
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(Self.rows(display) == ["[accounts]", "@a1"])
        #expect(display.footerState == .reachedEnd)
    }

    /// 3つとも0件なら、行のない結果を読み終えた状態にし、見つからなかったことを出す。
    @Test func nothingFound() async throws {
        let (model, display) = try makeModel("猫", transport: Self.transport { _ in try Self.body() })
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(display.entries.isEmpty)
        #expect(display.contentState == .loaded)
        // 全面に出す見つからなかった文と、フッターの終わりの文を重ねない。
        #expect(display.footerState == .idle)
    }

    /// 1つの種類が失敗しても、ほかの結果は見せ、失敗した種類の見出しの下に失敗の行を出す。選択するとその種類だけ再読み込みする。
    @Test func failedCategoryShowsRowAndRetries() async throws {
        let failsAccounts = Mutex(true)
        let transport = Self.transport { query in
            switch query.type {
            case "accounts": failsAccounts.withLock { $0 } ? nil : try Self.body(accounts: [1])
            case "statuses": try Self.body(statuses: [1])
            default: try Self.body()
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "failed-accounts", "[statuses]", "s1"])

        failsAccounts.withLock { $0 = false }
        model.retry(.accounts)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "@a1", "[statuses]", "s1"])
        #expect(transport.requests.map(Query.init).filter { $0.type == "statuses" }.count == 1, "失敗していない種類まで再読み込みしました")
    }

    /// URLは、種類を分けずに1回で読み込ませ、投稿が1つに決まれば知らせる。続きは読まない。
    @Test func urlResolvesOnceAndReportsUniqueStatus() async throws {
        let transport = Self.transport { query in
            query.type == nil && query.resolve == "true" ? try Self.body(statuses: [7]) : nil
        }
        let (model, display) = try makeModel("https://remote.example/@bob/7", transport: transport)
        defer { model.stop() }
        var found: [SearchModel.Found] = []
        model.onFound = { found.append($0) }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(transport.requests.count == 1)
        #expect(found == [.status(try TimelineModelFixtures.status(7))])
        #expect(Self.rows(display) == ["[statuses]", "s7"])
        #expect(display.footerState == .reachedEnd)

        // pull to refreshしても、もう一度は開かない。
        _ = await model.refresh()
        #expect(found.count == 1)
    }

    /// ハンドルは、名前の一致するユーザーが結果にあれば`onFound`で渡す。前方一致しただけのユーザーでは渡さない。
    @Test func handleReportsMatchingAccount() async throws {
        let transport = Self.transport { query in
            query.type == "accounts" ? try Self.body(accounts: [12, 1]) : try Self.body()
        }
        let (model, _) = try makeModel("@user1@remote.example", transport: transport)
        defer { model.stop() }
        var found: [String] = []
        model.onFound = { if case .account(let account) = $0 { found.append(account.id) } }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(found == ["a1"])
    }

    /// ハンドルのサーバー名が、つなぐ先のサーバーの名前と違っていても、同じサーバーの人なら渡す。ドメインを読めなければ、別の人かもしれないので渡さない。
    @Test(arguments: ["example.com", nil])
    func handleReportsLocalAccountByServerDomain(domain: String?) async throws {
        let transport = Self.transport { query in
            query.type == "accounts" ? try Self.body(accounts: [1], accts: ["user1"]) : try Self.body()
        }
        let (model, _) = try makeModel("@user1@example.com", handles: TimelineModelFixtures.handles(domain: domain), transport: transport)
        defer { model.stop() }
        var found: [String] = []
        model.onFound = { if case .account(let account) = $0 { found.append(account.id) } }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(found == (domain == nil ? [] : ["a1"]))
    }

    /// 書いたとおりの人が結果にいれば、自分のサーバーの同じユーザー名の人が前に並んでいても、サーバーのドメインを読まずに渡す。読むと、その応答が届くまでプロフィールが開かないため。
    @Test func handleReportsExactAccountWithoutReadingDomain() async throws {
        let transport = Self.transport { query in
            query.type == "accounts" ? try Self.body(accounts: [1, 2], accts: ["user1", "user1@remote.example"]) : try Self.body()
        }
        let domainReads = Mutex(0)
        let handles = HandleMatcher(server: TimelineModelFixtures.credential().server, knownDomain: { nil }, loadDomain: {
            domainReads.withLock { $0 += 1 }
            throw URLError(.notConnectedToInternet)
        })
        let (model, _) = try makeModel("@user1@remote.example", handles: handles, transport: transport)
        defer { model.stop() }
        var found: [String] = []
        model.onFound = { if case .account(let account) = $0 { found.append(account.id) } }

        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(found == ["a2"])
        #expect(domainReads.withLock { $0 } == 0)
    }

    /// サーバーのドメインを読んでいる間も、pull to refreshはその応答を待たずに探し直して終わる。ドメインが分かったら、同じサーバーの人を渡す。
    @Test func refreshDoesNotWaitForServerDomain() async throws {
        let transport = Self.transport { query in
            query.type == "accounts" ? try Self.body(accounts: [1], accts: ["user1"]) : try Self.body()
        }
        let gate = Gate()
        let handles = HandleMatcher(server: TimelineModelFixtures.credential().server, knownDomain: { nil }, loadDomain: {
            try await gate.wait()
            return "example.com"
        })
        let (model, _) = try makeModel("@user1@example.com", handles: handles, transport: transport)
        defer { model.stop() }
        var found: [String] = []
        model.onFound = { if case .account(let account) = $0 { found.append(account.id) } }
        model.startIfNeeded()
        try await waitUntil { gate.waiterCount >= 1 }

        var isRefreshed = false
        Task {
            _ = await model.refresh()
            isRefreshed = true
        }
        try await waitUntil { isRefreshed }
        #expect(transport.requests.map(Query.init).filter { $0.type == "accounts" }.count == 2)
        #expect(found.isEmpty)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(found == ["a1"])
    }

    /// サーバーのドメインを読む間に探すのを止めたら、同じサーバーの人だと分かっても渡さない。
    @Test func localAccountFoundAfterStopIsNotReported() async throws {
        let transport = Self.transport { query in
            query.type == "accounts" ? try Self.body(accounts: [1], accts: ["user1"]) : try Self.body()
        }
        let gate = Gate()
        let compared = Mutex(false)
        let handles = HandleMatcher(server: TimelineModelFixtures.credential().server, knownDomain: { nil }, loadDomain: {
            // 止めたことで待ちが取り消されても、ドメインは分かったことにする。
            try? await gate.wait()
            compared.withLock { $0 = true }
            return "example.com"
        })
        let (model, _) = try makeModel("@user1@example.com", handles: handles, transport: transport)
        var found: [String] = []
        model.onFound = { if case .account(let account) = $0 { found.append(account.id) } }

        model.startIfNeeded()
        try await waitUntil { gate.waiterCount >= 1 }
        model.stop()
        gate.open()
        try await waitUntil { compared.withLock { $0 } && model.runningTaskCount == 0 }
        #expect(found.isEmpty)
    }

    /// 「すべて見る」の画面は、見出しを付けずにその種類だけを並べ、続きを読む。
    @Test func onlyScopeListsOneCategory() async throws {
        let transport = Self.transport { query in
            guard query.type == "hashtags" else { return nil }
            return query.offset == 0 ? try Self.body(hashtags: ["a", "b"]) : try Self.body()
        }
        let (model, display) = try makeModel("猫", scope: .only(.hashtags), transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["#a", "#b"])
        #expect(transport.requests.map(Query.init).map(\.limit) == [40])

        model.approachEnd()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.footerState == .reachedEnd)
    }

    /// 読み終えるまでは、行がなくても読み込み中にする。見つからなかったと出さない。
    @Test func loadingUntilResultsArrive() async throws {
        let gate = Gate()
        let transport = RoutedTransport { _ in
            try await gate.wait()
            return (200, try Self.body(statuses: [1]))
        }
        let (model, display) = try makeModel("https://remote.example/@bob/1", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { transport.requests.count >= 1 }
        #expect(transport.requests.count == 1)
        #expect(display.contentState == .loading)
        // フッターの終わりの文は、行がなければ見つからなかったことを出すため、読み終えるまで出さない。
        #expect(display.footerState == .idle)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState == .loaded)
    }

    /// 行が1つもない間は、読み込み中も失敗も全面だけに出し、末尾には出さない。1つの種類だけのリストでも同じ。
    @Test(arguments: [SearchModel.Scope.all, .only(.accounts), .only(.hashtags), .only(.statuses)])
    func emptyListShowsStateOnlyInCenter(scope: SearchModel.Scope) async throws {
        let gate = Gate()
        let failing: String = if case .only(let category) = scope { category.rawValue } else { "statuses" }
        let transport = RoutedTransport { request in
            try await gate.wait()
            return Query(request).type == failing ? (422, Data(#"{"error":"Unprocessable"}"#.utf8)) : (200, try Self.body())
        }
        let (model, display) = try makeModel("猫", scope: scope, transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        #expect(display.contentState == .loading)
        #expect(display.footerState == .idle)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.entries.isEmpty)
        #expect(display.contentState.failure != nil)
        #expect(display.footerState == .idle)
    }

    /// ほかの種類の結果が並んだあとは、投稿を読んでいることと、読めなかったことを末尾に出す。
    @Test func footerShowsStatusesStateBelowOtherResults() async throws {
        let gate = Gate()
        let transport = RoutedTransport { request in
            switch Query(request).type {
            case "accounts": return (200, try Self.body(accounts: [1]))
            case "hashtags": return (200, try Self.body())
            default:
                try await gate.wait()
                return (422, Data(#"{"error":"Unprocessable"}"#.utf8))
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 && model.runningTaskCount == 1 }
        #expect(Self.rows(display) == ["[accounts]", "@a1"])
        #expect(display.contentState == .loaded)
        #expect(display.footerState == .loading)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState == .loaded)
        #expect(display.footerState.isFailed)
    }

    /// 0件の結果をpull to refreshしている間は、見つからなかったことを全面に残し、末尾には何も出さない。
    @Test func refreshingEmptyListKeepsNotFound() async throws {
        let gate = Gate(), holdsStatuses = Mutex(false)
        let transport = RoutedTransport { request in
            if Query(request).type == "statuses", holdsStatuses.withLock({ $0 }) { try await gate.wait() }
            return (200, try Self.body())
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        holdsStatuses.withLock { $0 = true }
        let refresh = Task { _ = await model.refresh() }
        try await waitUntil { gate.waiterCount == 1 && model.runningTaskCount == 1 }
        #expect(display.contentState == .loaded)
        #expect(display.footerState == .idle)

        gate.open()
        await refresh.value
        #expect(display.contentState == .loaded)
        #expect(display.footerState == .idle)
    }

    /// 並んでいた投稿を全部消したら、読んでいた続きの読み込み中と失敗も全面に出す。「再試行」で続きを読める。
    @Test func removingLastRowMovesOlderLoadToCenter() async throws {
        let gate = Gate(), fails = Mutex(true)
        let transport = RoutedTransport { request in
            let query = Query(request)
            guard query.type == "statuses" else { return (200, try Self.body()) }
            guard query.offset > 0 else { return (200, try Self.body(statuses: [2])) }
            try await gate.wait()
            return fails.withLock { $0 } ? (422, Data(#"{"error":"Unprocessable"}"#.utf8)) : (200, try Self.body(statuses: [1]))
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        model.approachEnd()
        try await waitUntil { gate.waiterCount == 1 }
        #expect(display.footerState == .loading)

        model.removeStatus("2")
        #expect(display.entries.isEmpty)
        #expect(display.contentState == .loading)
        #expect(display.footerState == .idle)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState.failure != nil)
        #expect(display.footerState == .idle)

        fails.withLock { $0 = false }
        model.retry()
        #expect(display.contentState == .loading)
        #expect(display.footerState == .idle)
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[statuses]", "s1"])
        #expect(display.contentState == .loaded)
    }

    /// 最初の読み込みの途中にpull to refreshしても、読み込み中のまま止まらない。
    @Test func refreshWhileLoadingFinishes() async throws {
        let gate = Gate()
        let transport = RoutedTransport { request in
            try await gate.wait()
            return (200, Query(request).type == "statuses" ? try Self.body(statuses: [1]) : try Self.body())
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { transport.requests.count >= 3 }
        #expect(transport.requests.count == 3)

        let refreshing = Task { _ = await model.refresh() }
        gate.open()
        await refreshing.value
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState == .loaded)
        #expect(display.statusIDs == ["1"])
    }

    /// URLの読み込みに失敗したら、再試行もURLとして読み込ませる。種類ごとの検索では、投稿のURLを読み込まないため。
    @Test func retryingURLResolvesAgain() async throws {
        let fails = Mutex(true)
        let transport = Self.transport { query in
            guard query.type == nil, query.resolve == "true", !fails.withLock({ $0 }) else { return nil }
            return try Self.body(statuses: [7])
        }
        let (model, display) = try makeModel("https://remote.example/@bob/7", transport: transport)
        defer { model.stop() }
        var found = 0
        model.onFound = { _ in found += 1 }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        guard case .failed = display.contentState else {
            Issue.record("失敗を伝えていません: \(display.contentState)")
            return
        }

        fails.withLock { $0 = false }
        model.retry()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.statusIDs == ["7"])
        #expect(found == 1)
        #expect(transport.requests.map(Query.init).allSatisfy { $0.type == nil })
    }

    /// 失敗したあとに電波が戻って自動で読んだときは、URLが1つの投稿に決まっても開かない。使う人は、確定してから時間が経って、ほかのことをしているかもしれないため。
    @Test func recoveredURLIsNotReported() async throws {
        let fails = Mutex(true)
        let transport = Self.transport { query in
            fails.withLock { $0 } ? nil : try Self.body(statuses: query.type == nil ? [7] : [])
        }
        let (model, display) = try makeModel("https://remote.example/@bob/7", transport: transport)
        defer { model.stop() }
        var found = 0
        model.onFound = { _ in found += 1 }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.contentState.failure != nil)

        fails.withLock { $0 = false }
        model.recover()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(display.statusIDs == ["7"])
        #expect(found == 0)
        #expect(transport.requests.map(Query.init).allSatisfy { $0.type == nil })
    }

    /// 電波が戻ったら、読めなかった種類だけを読む。ハンドルが1人に決まっても開かない。
    @Test func recoveryReadsOnlyFailedCategory() async throws {
        let fails = Mutex(true)
        let transport = Self.transport { query in
            switch query.type {
            case "accounts": fails.withLock { $0 } ? nil : try Self.body(accounts: [1])
            case "statuses": try Self.body(statuses: [1])
            default: try Self.body()
            }
        }
        let (model, display) = try makeModel("@user1@remote.example", transport: transport)
        defer { model.stop() }
        var found = 0
        model.onFound = { _ in found += 1 }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "failed-accounts", "[statuses]", "s1"])

        fails.withLock { $0 = false }
        model.recover()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "@a1", "[statuses]", "s1"])
        #expect(found == 0)
        #expect(transport.requests.map(Query.init).filter { $0.type == "statuses" }.count == 1)
    }

    /// ユーザーの最初の読み込みと、投稿の続きの両方を読めていなければ、電波が戻ったときに両方を読む。
    @Test func recoveryReadsFailedCategoryAndFailedNextPage() async throws {
        let fails = Mutex(true)
        let transport = Self.transport { query in
            let isRefused = fails.withLock { $0 }
            return switch query.type {
            case "accounts": isRefused ? nil : try Self.body(accounts: [1])
            case "statuses": query.offset == 0 ? try Self.body(statuses: [3, 2]) : isRefused ? nil : try Self.body(statuses: [1])
            default: try Self.body()
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        model.approachEnd()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "failed-accounts", "[statuses]", "s3", "s2"])
        #expect(display.footerState.isFailed)

        fails.withLock { $0 = false }
        model.recover()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "@a1", "[statuses]", "s3", "s2", "s1"])
        #expect(!display.footerState.isFailed)
    }

    /// 待っても直らない失敗の種類は、電波が戻っても読まず、読めなかったことの行を残す。ほかの種類は読む。
    @Test func recoverySkipsPermanentFailure() async throws {
        let isDown = Mutex(true)
        let transport = RoutedTransport { request in
            switch Query(request).type {
            case "accounts": (403, ListServer.refusal)
            case "hashtags": isDown.withLock { $0 } ? (500, Data()) : (200, try Self.body(hashtags: ["a"]))
            default: (200, try Self.body(statuses: [1]))
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "failed-accounts", "[hashtags]", "failed-hashtags", "[statuses]", "s1"])

        isDown.withLock { $0 = false }
        model.recover()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "failed-accounts", "[hashtags]", "#a", "[statuses]", "s1"])
        #expect(transport.requests.dropFirst(3).map { Query($0).type } == ["hashtags"])
    }

    private static let loggedOut = RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false)

    /// 3つの種類を並べている途中に、トークンが無効と分かって止まったら、届いた結果を残し、届いていない種類の見出しの下と末尾に理由を出す。走っている読み込みは続け、届いたら結果に替える。読めなければ、出している理由を替えない。
    @Test(arguments: [true, false])
    func stoppingShowsReasonUnderUnreadCategory(arrives: Bool) async throws {
        let gate = Gate()
        let transport = RoutedTransport { request in
            let query = Query(request)
            if query.type == "accounts" {
                try await gate.wait()
                guard arrives else { return (500, Data()) }
            }
            return (200, try Self.body(accounts: query.type == "accounts" ? [1] : [], statuses: query.type == "statuses" ? [2, 1] : []))
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { gate.waiterCount >= 1 && Self.rows(display) == ["[statuses]", "s2", "s1"] }

        model.stopUntilLogin(as: Self.loggedOut)
        #expect(Self.rows(display) == ["[accounts]", "failed-accounts", "[statuses]", "s2", "s1"])
        let reason = TimelineEntry.search(.failed(.accounts, .loginRequired(Self.loggedOut)))
        #expect(display.entries.dropFirst().first == reason)
        #expect(display.contentState == .loaded)
        #expect(display.footerState == .failed(.loginRequired(Self.loggedOut)))

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", arrives ? "@a1" : "failed-accounts", "[statuses]", "s2", "s1"])
        #expect((display.entries.dropFirst().first == reason) == !arrives)
        #expect(display.footerState == .failed(.loginRequired(Self.loggedOut)))
    }

    /// どの種類も読めずに止まったら、種類ごとに同じ理由を並べず、全体の失敗にする。サーバーが3つとも401で断ったときも同じ。引き継いだ候補も残さない。
    @Test(arguments: [true, false])
    func loggedOutSearchFailsAsWhole(isStopped: Bool) async throws {
        let gate = Gate(isOpen: !isStopped)
        let transport = RoutedTransport { _ in
            try await gate.wait()
            return (401, Data(#"{"error":"The access token was revoked"}"#.utf8))
        }
        let hashtag = try MastodonDecoder.make().decode(Hashtag.self, from: Data(#"{"name":"neko","url":"https://example.social/tags/neko","history":[]}"#.utf8))
        let (model, display) = try makeModel("猫", carriedHashtags: [hashtag], transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        #expect(Self.rows(display) == ["[hashtags]", "#neko"])
        if isStopped {
            try await waitUntil { gate.waiterCount >= 3 }
            model.stopUntilLogin(as: Self.loggedOut)
        } else {
            try await waitUntil { model.runningTaskCount == 0 }
        }
        #expect(display.entries.isEmpty)
        #expect(display.contentState == .failed(.loginRequired(Self.loggedOut)))
        #expect(display.footerState == .idle)
    }

    /// 続きの読み込みに失敗したあとでも、再読み込みできたら失敗の表示を消す。
    @Test func refreshClearsPagingFailure() async throws {
        let failsNext = Mutex(true)
        let transport = Self.transport { query in
            guard query.type == "statuses" else { return try Self.body() }
            if query.offset > 0 { return failsNext.withLock { $0 } ? nil : try Self.body() }
            return try Self.body(statuses: [2, 1])
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        model.approachEnd()
        try await waitUntil { model.runningTaskCount == 0 }
        guard case .failed = display.footerState else {
            Issue.record("続きの失敗を伝えていません: \(display.footerState)")
            return
        }

        _ = await model.refresh()
        #expect(display.footerState == .idle)
    }

    /// pull to refreshで読めなかった種類は、前の結果を残し、理由を渡す。前から読めていない種類の失敗は、その種類の行に出ているので渡さない。
    @Test func refreshFailureKeepsResults() async throws {
        let refused = Mutex<Set<String>>(["accounts"])
        let transport = Self.transport { query in
            guard let type = query.type, !refused.withLock({ $0.contains(type) }) else { return nil }
            return switch type {
            case "accounts": try Self.body(accounts: [1])
            case "hashtags": try Self.body(hashtags: ["a"])
            default: try Self.body(statuses: [2])
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        let rows = ["[accounts]", "failed-accounts", "[hashtags]", "#a", "[statuses]", "s2"]
        #expect(Self.rows(display) == rows)
        #expect(await model.refresh() == nil)
        #expect(Self.rows(display) == rows)

        refused.withLock { $0 = ["accounts", "hashtags"] }
        #expect(await model.refresh() != nil)
        #expect(Self.rows(display) == rows)

        refused.withLock { $0 = [] }
        #expect(await model.refresh() == nil)
        #expect(Self.rows(display) == ["[accounts]", "@a1", "[hashtags]", "#a", "[statuses]", "s2"])
    }

    /// URLの結果も、pull to refreshで読めなければ残し、理由を渡す。最初から読めていなければ、理由は中央に出ているので渡さない。
    @Test func refreshFailureKeepsResolvedURL() async throws {
        let isRefused = Mutex(true)
        let transport = Self.transport { _ in isRefused.withLock { $0 } ? nil : try Self.body(statuses: [7]) }
        let (model, display) = try makeModel("https://remote.example/@bob/7", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(await model.refresh() == nil)
        #expect(display.contentState.failure != nil)

        isRefused.withLock { $0 = false }
        #expect(await model.refresh() == nil)
        isRefused.withLock { $0 = true }
        #expect(await model.refresh() != nil)
        #expect(Self.rows(display) == ["[statuses]", "s7"])
    }

    /// 確定してから最初の結果がそろうまでは、確定した操作の結果として動きで見せる。そろったあとに再読み込みして届いた結果は、動かさずに、行を基準にせずスクロール位置を保つ。
    /// 先に届いた種類の上にあとから届いた種類が入っても、最上部の行が画面の外へ出ないようにするため。
    @Test func firstArrivalsTransitionAndLaterArrivalsKeepOffset() async throws {
        let transport = Self.transport { query in
            query.type == "hashtags" ? try Self.body(hashtags: ["a"]) : try Self.body(accounts: query.type == "accounts" ? [1] : [])
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        display.anchorID = .search("heading-hashtags")
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(Self.rows(display) == ["[accounts]", "@a1", "[hashtags]", "#a"])
        #expect(display.entriesCalls.allSatisfy { $0.isTransition })

        let settled = display.entriesCalls.count
        _ = await model.refresh()
        let later = display.entriesCalls.dropFirst(settled)
        #expect(!later.isEmpty)
        #expect(later.allSatisfy { !$0.isTransition && $0.anchorID == nil && $0.keepsOffset })
    }

    /// 投稿を読んでいる途中に、読めなかった種類を再読み込みしたとき。使う人が再試行したなら、上に入った結果が見えるよう、スクロール位置をそのまま保つ。
    /// 電波が戻って自動で読んだなら、応答が届くまで失敗の行を残し、結果が入るときも、また読めなかったときも、読んでいる行を基準に位置を保つ（最上部にいるときだけ、上に入った結果を見せる）。
    @Test(arguments: [false, true], [false, true])
    func onlyRequestedRetryMovesReadingRow(isAutomatic: Bool, failsAgain: Bool) async throws {
        let fails = Mutex(true)
        let transport = Self.transport { query in
            switch query.type {
            case "accounts": fails.withLock { $0 } ? nil : try Self.body(accounts: Array(1...6))
            case "statuses": try Self.body(statuses: Array((1...20).reversed()))
            default: try Self.body()
            }
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display).starts(with: ["[accounts]", "failed-accounts", "[statuses]", "s20"]))
        display.anchorID = .status("10")
        let shown = display.entriesCalls.count

        fails.withLock { $0 = failsAgain }
        if isAutomatic {
            model.recover()
        } else {
            model.retry(.accounts)
        }
        try await waitUntil { model.runningTaskCount == 0 }

        let calls = display.entriesCalls.dropFirst(shown)
        #expect(calls.map(\.entries.count) == (isAutomatic ? [] : [21]) + [failsAgain ? 23 : 28])
        #expect(calls.allSatisfy { !$0.isTransition && !$0.animatesRemoval && $0.anchorID == nil && $0.topID == nil && $0.keepsOffset == !isAutomatic })
    }

    /// ユーザーもハッシュタグも読めなかったあとに電波が戻ったら、下のハッシュタグから順に、読めなかったことの行を届いた結果と入れ替える。
    /// 途中でまた電波が戻っても、重ねて読まない。
    @Test func recoveryReplacesFailureRowsFromBottom() async throws {
        let isDown = Mutex(true)
        let gates = ["accounts": Gate(), "hashtags": Gate()]
        let transport = RoutedTransport { request in
            let query = Query(request)
            guard query.type != "statuses" else { return (200, try Self.body(statuses: [1])) }
            guard !isDown.withLock({ $0 }) else { return (500, Data()) }
            try await gates[query.type ?? ""]?.wait()
            return (200, query.type == "accounts" ? try Self.body(accounts: [1]) : try Self.body(hashtags: ["a"]))
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        let failed = ["[accounts]", "failed-accounts", "[hashtags]", "failed-hashtags", "[statuses]", "s1"]
        #expect(Self.rows(display) == failed)

        isDown.withLock { $0 = false }
        model.recover()
        try await waitUntil { gates["hashtags"]?.waiterCount ?? 0 >= 1 }
        model.recover()
        #expect(Self.rows(display) == failed)

        gates["hashtags"]?.open()
        try await waitUntil { gates["accounts"]?.waiterCount ?? 0 >= 1 }
        #expect(Self.rows(display) == ["[accounts]", "failed-accounts", "[hashtags]", "#a", "[statuses]", "s1"])

        gates["accounts"]?.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "@a1", "[hashtags]", "#a", "[statuses]", "s1"])
        let types = transport.requests.map { Query($0).type }
        #expect(types.dropFirst(3) == ["hashtags", "accounts"])
    }

    /// 自動で読んでいるか順番を待っている種類は、また電波が戻っても、使う人が再試行しても、あとで重ねて読まない。先の読み込みも失敗したときに、同じ要求を続けて送らないため。
    @Test(arguments: [true, false])
    func failingRecoveryIsNotRepeated(isRetried: Bool) async throws {
        let isRecovering = Mutex(false)
        let gate = Gate()
        let transport = RoutedTransport { request in
            let query = Query(request)
            guard query.type != "statuses" else { return (200, try Self.body(statuses: [1])) }
            if query.type == "hashtags", isRecovering.withLock({ $0 }) { try await gate.wait() }
            return (500, Data())
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        let failed = ["[accounts]", "failed-accounts", "[hashtags]", "failed-hashtags", "[statuses]", "s1"]
        #expect(Self.rows(display) == failed)
        let sent = transport.requests.count

        isRecovering.withLock { $0 = true }
        model.recover()
        try await waitUntil { gate.waiterCount >= 1 }
        if isRetried {
            model.retry(.accounts)
            #expect(Self.rows(display) != failed)
            try await waitUntil { Self.rows(display) == failed }
        } else {
            for _ in 0..<3 { model.recover() }
        }
        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(transport.requests.dropFirst(sent).map { Query($0).type } == ["hashtags", "accounts"])

        // 終わったあとに電波が戻ったら、改めて読む。
        model.recover()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(transport.requests.dropFirst(sent + 2).map { Query($0).type } == ["hashtags", "accounts"])
    }

    /// 順番を待つ間にpull to refreshで読めた種類は、あとで自動では読まない。
    @Test func recoverySkipsCategoryReadByRefresh() async throws {
        let isRecovering = Mutex(false)
        let gate = Gate()
        let transport = RoutedTransport { request in
            let query = Query(request)
            guard query.type != "statuses" else { return (200, try Self.body(statuses: [1])) }
            guard isRecovering.withLock({ $0 }) else { return (500, Data()) }
            if query.type == "hashtags" { try await gate.wait() }
            return (200, query.type == "accounts" ? try Self.body(accounts: [1]) : try Self.body(hashtags: ["a"]))
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        let sent = transport.requests.count

        isRecovering.withLock { $0 = true }
        model.recover()
        try await waitUntil { gate.waiterCount >= 1 }
        let refreshing = Task { _ = await model.refresh() }
        try await waitUntil { Self.rows(display).contains("@a1") }
        gate.open()
        await refreshing.value
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "@a1", "[hashtags]", "#a", "[statuses]", "s1"])
        #expect(transport.requests.dropFirst(sent).filter { Query($0).type == "accounts" }.count == 1)
    }

    /// pull to refreshで読めた結果は、並んで待っていた自動の読み込みや再試行が、そのあとで失敗しても消さない。URLの結果も同じ。
    @Test(arguments: ["accounts", "hashtags", "statuses", "url"], [true, false])
    func refreshedResultSurvivesFailureOfWaitingLoad(type: String, isAutomatic: Bool) async throws {
        let count = Mutex(0)
        let gate = Gate()
        let transport = RoutedTransport { request in
            let query = Query(request)
            let body = try Self.body(accounts: query.type == "accounts" ? [1] : [], statuses: query.type == nil || query.type == "statuses" ? [2] : [], hashtags: query.type == "hashtags" ? ["a"] : [])
            guard (query.type ?? "url") == type else { return (200, body) }
            // 最初と、並んで待っていた分は読めず、pull to refreshの分だけ読める。
            let number = count.withLock { count in
                count += 1
                return count
            }
            guard number == 2 else { return (500, Data()) }
            try await gate.wait()
            return (200, body)
        }
        let (model, display) = try makeModel(type == "url" ? "https://remote.example/@bob/7" : "猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        var failure: ActionFailure?
        let refreshing = Task { failure = await model.refresh() }
        try await waitUntil { gate.waiterCount >= 1 }
        if isAutomatic { model.recover() } else { model.retry() }
        gate.open()
        await refreshing.value
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(failure == nil)
        #expect(count.withLock { $0 } == 3)
        #expect(Self.rows(display) == (type == "url" ? ["[statuses]", "s2"] : ["[accounts]", "@a1", "[hashtags]", "#a", "[statuses]", "s2"]))
        #expect(display.contentState == .loaded)
        #expect(!display.footerState.isFailed)
    }

    /// 自動で読んでいる途中に、残っている読めなかったことの行を選択したら、頼んだときと同じに見せる。失敗の行をすぐに外し、上に入った結果が見えるようスクロール位置をそのまま保ち、ハンドルが1人に決まれば開く。
    @Test func retryWhileRecoveringShowsResultAsRequested() async throws {
        let isDown = Mutex(true)
        let gate = Gate()
        let transport = RoutedTransport { request in
            let query = Query(request)
            guard query.type == "accounts" else { return (200, try Self.body(statuses: query.type == "statuses" ? [1] : [])) }
            guard !isDown.withLock({ $0 }) else { return (500, Data()) }
            try await gate.wait()
            return (200, try Self.body(accounts: [1]))
        }
        let (model, display) = try makeModel("@user1@remote.example", transport: transport)
        defer { model.stop() }
        var found = 0
        model.onFound = { _ in found += 1 }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }
        isDown.withLock { $0 = false }
        model.recover()
        try await waitUntil { gate.waiterCount >= 1 }
        let shown = display.entriesCalls.count

        model.retry(.accounts)
        #expect(Self.rows(display) == ["[statuses]", "s1"])
        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(Self.rows(display) == ["[accounts]", "@a1", "[statuses]", "s1"])
        #expect(found == 1)
        let calls = display.entriesCalls.dropFirst(shown).filter { $0.entries.count == 4 }
        #expect(calls.allSatisfy { $0.keepsOffset })
        #expect(!calls.isEmpty)
    }

    /// 確定した直後は、打っている途中の候補のユーザーとハッシュタグを、その種類の結果が届くまで見出しの下に出す。
    /// 候補のリストに残っていた行のうち、引き継がない行（「“語”を検索」など）は閉じる動きで消す。
    @Test func carriedRowsStayUntilTheirCategoryArrives() async throws {
        let gate = Gate()
        let transport = RoutedTransport { request in
            let query = Query(request)
            if query.type == "accounts" { try await gate.wait() }
            return (200, query.type == "accounts" ? try Self.body(accounts: [1]) : try Self.body())
        }
        let url = try #require(Bundle.module.url(forResource: "account", withExtension: "json", subdirectory: "Fixtures"))
        let account = try MastodonDecoder.make().decode(Account.self, from: Data(contentsOf: url))
        let hashtag = try MastodonDecoder.make().decode(Hashtag.self, from: Data(#"{"name":"neko","url":"https://example.social/tags/neko","history":[]}"#.utf8))
        let (model, display) = try makeModel("猫", carriedAccounts: [account], carriedHashtags: [hashtag], transport: transport)
        defer { model.stop() }
        model.startIfNeeded()

        #expect(Self.rows(display) == ["[accounts]", "@\(account.id)", "[hashtags]", "#neko"])
        #expect(display.entriesCalls.first?.isTransition == true)
        #expect(display.contentState == .loaded)
        // ハッシュタグは0件で届いたので、引き継いだ行も見出しごと消す。ユーザーは届くまで残す。
        try await waitUntil { transport.requests.count >= 3 && Self.rows(display) == ["[accounts]", "@\(account.id)"] }
        #expect(transport.requests.count == 3)

        gate.open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(Self.rows(display) == ["[accounts]", "@a1"])
    }

    /// 画面を付け替えたら、今の結果をその画面に並べ直す。
    @Test func attachRendersCurrentResults() async throws {
        let transport = Self.transport { query in
            query.type == "statuses" ? try Self.body(statuses: [2, 1]) : try Self.body()
        }
        let (model, _) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        let other = RecordingTimelineDisplay()
        model.display = nil
        model.display = other
        #expect(other.statusIDs == ["2", "1"])
        #expect(other.contentState == .loaded)
    }

    /// 削除した投稿とミュートした人の投稿は、閉じる動きで除く。
    @Test func removalsAnimate() async throws {
        let transport = Self.transport { query in
            query.type == "statuses" ? try Self.body(statuses: [2, 1]) : try Self.body()
        }
        let (model, display) = try makeModel("猫", transport: transport)
        defer { model.stop() }
        model.startIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        model.removeStatus("2")
        #expect(display.statusIDs == ["1"])
        #expect(display.entriesCalls.last?.animatesRemoval == true)
        model.setAccount(Relationship(id: "2", muting: true))
        #expect(display.statusIDs.isEmpty)
    }
}
