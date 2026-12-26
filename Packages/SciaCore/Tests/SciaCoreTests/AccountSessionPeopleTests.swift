import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// ハンドルやリンクから人を探すことと、ユーザーのメニューの相手を決めること。決まりはdocs/profile.mdとdocs/menus.mdにある。
@MainActor
@Suite(.scratch)
struct AccountSessionPeopleTests {
    /// 検索が決まった順に人を返し、サーバーのドメインを答えるサーバー。
    private struct Server {
        /// 検索の応答。1つずつ返し、最後のものは続けて返す。
        var found: [Account?]
        /// nilなら読めない。
        var domain: String? = "example.com"
        /// ドメインの読み込みを、続けて断る回数。
        var failingDomainReads = 0
        /// ハンドルが完全に一致する人を聞かれたときの答え（`accounts/lookup`）。載っていないハンドルの人はいないと答える。nilなら聞かれても答えられない。
        var exact: [String: Account]?
        /// 検索の応答を止める門。
        var searchGate: Gate?

        func transport() throws -> RoutedTransport {
            let bodies = try found.map { account in
                let account = try account.map { String(decoding: try AccountSessionPeopleTests.body($0), as: UTF8.self) } ?? ""
                return Data(#"{"accounts":[\#(account)],"statuses":[],"hashtags":[]}"#.utf8)
            }
            let exactBodies = try exact?.mapValues { try AccountSessionPeopleTests.body($0) }
            let searches = Mutex(0)
            let domainReads = Mutex(0)
            return RoutedTransport { [domain, failingDomainReads, searchGate] request in
                switch request.url?.path() {
                case "/api/v2/search":
                    try await searchGate?.wait()
                    let index = searches.withLock { count in
                        defer { count += 1 }
                        return min(count, bodies.count - 1)
                    }
                    return (200, bodies[index])
                case "/api/v2/instance":
                    let reads = domainReads.withLock { count in
                        defer { count += 1 }
                        return count
                    }
                    guard let domain, reads >= failingDomainReads else { return (500, Data()) }
                    return (200, Data(#"{"domain":"\#(domain)"}"#.utf8))
                case "/api/v1/accounts/lookup":
                    guard let exactBodies else { return (500, Data()) }
                    let acct = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "acct" }?.value
                    guard let body = acct.flatMap({ exactBodies[$0] }) else { return (404, Data(#"{"error":"Record not found"}"#.utf8)) }
                    return (200, body)
                default:
                    return (200, Data("[]".utf8))
                }
            }
        }
    }

    private nonisolated static func person(_ id: String, _ acct: String, displayName: String = "") -> Account {
        Account(id: id, username: String(acct.prefix { $0 != "@" }), acct: acct, displayName: displayName, avatar: nil)
    }

    private nonisolated static func body(_ account: Account) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(account)
    }

    private func open(_ transport: RoutedTransport, host: String = "example.com") throws -> AccountSession {
        let credential = Credential(instance: try #require(URL(string: "https://\(host)")), accessToken: "token", clientID: "id", clientSecret: "secret", accountID: "50", username: "me")
        let settings = AppSettings(defaults: TestScratch.defaults("people")).forAccount(credential.handle)
        return .testing(credential: credential, transport: transport, settings: settings)
    }

    // MARK: - ハンドルから探す

    /// 似た名前の人が返ったら、見つからなかったものとし、次に求められたらもう一度探す。頼んだ人が見つかったら、次は探さない。
    @Test(.requestPurpose(.action)) func handleFindsOnlyWrittenPerson() async throws {
        let transport = try Server(found: [Self.person("66", "alice_2@example.org"), nil, Self.person("10", "Alice@example.net")]).transport()
        let session = try open(transport)
        defer { session.close() }

        await #expect(throws: ProfileNotFound.self) { try await session.account(handle: "alice@example.net") }
        await #expect(throws: ProfileNotFound.self) { try await session.account(handle: "alice@example.net") }
        #expect(try await session.account(handle: "@alice@example.net").id == "10")
        #expect(try await session.account(handle: "alice@example.net").id == "10")
        #expect(transport.requests(to: "/api/v2/search").count == 3)
        #expect(transport.requests(to: "/api/v2/instance").isEmpty, "ほかのサーバーの人では、サーバーのドメインを読まなくてよい")
    }

    /// ハンドルのサーバー名（example.com）と、つなぐ先のサーバーの名前（social.example.com）が違うサーバーでは、どちらで書いてあっても、同じサーバーの人が見つかる。
    @Test(.requestPurpose(.action), arguments: ["alice@example.com", "alice@social.example.com"])
    func handleFindsLocalPersonByEitherServerName(handle: String) async throws {
        let transport = try Server(found: [Self.person("7", "alice")]).transport()
        let session = try open(transport, host: "social.example.com")
        defer { session.close() }

        #expect(try await session.account(handle: handle).id == "7")
        #expect(transport.requests(to: "/api/v2/instance").count == (handle == "alice@example.com" ? 1 : 0), "ログインに使った名前で分かるときは、ドメインを読まない")
    }

    /// サーバーのドメインを読めなくても、ログインに使った名前で書かれた人は見つかり、似た名前の人は見つからなかったものとする。
    /// ハンドルのサーバー名で書かれていて同じ人か決められなければ、見つからなかったことにせず、読めなかった理由を投げる。
    @Test(.requestPurpose(.action)) func unavailableDomainIsReportedAsFailure() async throws {
        let session = try open(try Server(found: [Self.person("7", "alice")], domain: nil).transport(), host: "social.example.com")
        defer { session.close() }

        #expect(try await session.account(handle: "alice@social.example.com").id == "7")
        await #expect(throws: ProfileNotFound.self) { try await session.account(handle: "alice_2@example.com") }
        let failure = try await #require(throws: MastodonAPIError.self) { try await session.account(handle: "alice@example.com") }
        #expect(failure.statusCode == 500)
    }

    /// サーバーのドメインを読めていなくても、書かれたハンドルの人をサーバーに聞いて、探して見つかった人と同じだと分かれば見つかる。ドメインの応答は待たず、開き直しても、もう一度は聞かない。
    @Test(.requestPurpose(.action)) func unknownDomainIsSettledByAskingServer() async throws {
        let alice = Self.person("7", "alice")
        let transport = try Server(found: [alice], domain: nil, exact: ["alice@example.com": alice]).transport()
        let session = try open(transport, host: "social.example.com")
        defer { session.close() }

        #expect(try await session.account(handle: "alice@example.com").id == "7")
        #expect(try await session.account(handle: "@Alice@example.com").id == "7")
        #expect(transport.requests(to: "/api/v1/accounts/lookup").count == 1)
        #expect(transport.requests(to: "/api/v2/instance").isEmpty)
    }

    /// サーバーのドメインを読めていなければ、書かれたハンドルの人を、探すのと並べて聞く。見つけてから聞くと、開くのがその応答の分だけ遅れる。ログインに使ったサーバーの名前で書かれていれば聞かない。
    @Test(.requestPurpose(.action), arguments: [("alice@example.com", 1), ("alice@social.example.com", 0)])
    func exactPersonIsAskedWhileSearching(handle: String, count: Int) async throws {
        let alice = Self.person("7", "alice")
        let search = Gate()
        let transport = try Server(found: [alice], domain: nil, exact: [handle: alice], searchGate: search).transport()
        let session = try open(transport, host: "social.example.com")
        defer { session.close() }

        let opening = Task { try await session.account(handle: handle).id }
        try await waitUntil { search.waiterCount >= 1 && transport.requests(to: "/api/v1/accounts/lookup").count >= count }
        search.open()
        #expect(try await opening.value == "7")
        #expect(transport.requests(to: "/api/v1/accounts/lookup").count == count)
    }

    /// 書かれたハンドルの人が、探して見つかった人と別にいるか、サーバーにいなければ、見つからなかったものとする。
    /// 探し終える前に答えが届いていれば、見つかった人と比べるときに聞き直さない。いないと答えたハンドルだけ、次に探すときに聞き直す。
    @Test(.requestPurpose(.action), arguments: [(Self.person("8", "alice@other.example"), 1), (nil, 2)] as [(Account?, Int)])
    func differentPersonIsRejectedByAskingServer(exact: Account?, countAfterReopening: Int) async throws {
        let handle = "alice@other.example"
        let search = Gate()
        let transport = try Server(found: [Self.person("7", "alice")], domain: nil, exact: exact.map { [handle: $0] } ?? [:], searchGate: search).transport()
        let session = try open(transport, host: "social.example.com")
        defer { session.close() }
        func count() -> Int { transport.requests(to: "/api/v1/accounts/lookup").count }

        let opening = Task { try await session.account(handle: handle) }
        try await waitUntil { search.waiterCount >= 1 && count() >= 1 }
        let answer = try await session.accounts.exactID(handle: handle) {
            Issue.record("並べて聞いた答えを使わずに、もう一度聞いた")
            return nil
        }
        #expect(answer == exact?.id)
        search.open()

        await #expect(throws: ProfileNotFound.self) { try await opening.value }
        #expect(count() == 1)
        await #expect(throws: ProfileNotFound.self) { try await session.account(handle: handle) }
        #expect(count() == countAfterReopening)
    }

    /// 「表示をカスタマイズ」で、見つけた人のサーバーのドメインを読めずに失敗したら、選び直したときは人を探さず、ドメインから読む。
    @Test(.requestPurpose(.action)) func userDisplayRetryDoesNotSearchAgain() async throws {
        let transport = try Server(found: [Self.person("7", "alice")], failingDomainReads: 1).transport()
        let session = try open(transport, host: "social.example.com")
        defer { session.close() }

        await #expect(throws: UserDisplayError.self) { try await session.resolveUserDisplayAccount(acct: "alice@example.com") }
        #expect(try await session.resolveUserDisplayAccount(acct: "alice@example.com").id == "7")
        #expect(transport.requests(to: "/api/v2/search").count == 1)
    }

    /// つなぐ先のサーバーの名前で見つけた人をキャッシュしていても、表示のカスタマイズでは、ハンドルのサーバー名で書いたときだけ開く。
    @Test(.requestPurpose(.action)) func userDisplayKeepsItsOwnRule() async throws {
        let session = try open(try Server(found: [Self.person("7", "alice")]).transport(), host: "social.example.com")
        defer { session.close() }

        #expect(try await session.account(handle: "alice@social.example.com").id == "7")
        await #expect(throws: ProfileNotFound.self) { try await session.resolveUserDisplayAccount(acct: "alice@social.example.com") }
        #expect(try await session.resolveUserDisplayAccount(acct: "alice@example.com").id == "7")
    }

    // MARK: - ユーザーのメニューの相手

    /// IDが分かっている相手は探さない。リンクの相手はプロフィールのURLかハンドルで探し、見つからなければ、書かれたハンドルを添えて失敗にする。
    @Test(.requestPurpose(.action)) func identityIsFoundOnlyWhenNeeded() async throws {
        let transport = try Server(found: [Self.person("7", "alice@example.net"), nil]).transport()
        let session = try open(transport)
        defer { session.close() }
        let url = try #require(URL(string: "https://example.net/@alice"))

        #expect(try await session.identity(of: .account(id: "3", acct: "bob")).id == "3")
        #expect(transport.requests(to: "/api/v2/search").isEmpty)
        #expect(try await session.identity(of: .profileURL(url, shownAcct: "alice")).acct == "alice@example.net")
        let missing = try await #require(throws: ProfileNotFound.self) { try await session.identity(of: .handle("carol@example.net")) }
        #expect(missing.acct == "carol@example.net")
    }

    /// リンクの相手はメニューを開いたときにはIDが分からないので、関係の項目を組むときに再読み込みする。IDが分かっている相手は、メニューを開いたときにまとめて再読み込みするので、重ねて読まない。
    @Test(.requestPurpose(.action)) func relationOfLinkedPersonIsReloaded() async throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let relationships = try encoder.encode([Relationship(id: "7", following: true)])
        let transport = RoutedTransport { _ in (200, relationships) }
        let session = try open(transport)
        defer { session.close() }
        let bob = UserIdentity(id: "7", acct: "bob@example.net")

        #expect(try await session.relation(of: .account(id: bob.id, acct: bob.acct), identity: bob).relationship.following)
        _ = try await session.relation(of: .account(id: bob.id, acct: bob.acct), identity: bob)
        #expect(transport.requests(to: "/api/v1/accounts/relationships").count == 1)
        _ = try await session.relation(of: .handle(bob.acct), identity: bob)
        #expect(transport.requests(to: "/api/v1/accounts/relationships").count == 2)
    }

    private struct EchoTranslator: StatusTranslating {
        func translate(_ parts: [TranslationPart], from source: String, to target: String, strategy: TranslationStrategy) async throws -> [TranslationPart] { parts }
    }

    /// ユーザーのメニューは、相手との関係、自動翻訳の対象外かどうか、ログインしているほかのアカウントを、`AccountSession`から読む。
    @Test func userMenuReadsFromSession() async throws {
        let bob = Account(id: "2", username: "bob", acct: "bob@remote.example", displayName: "", avatar: nil, url: URL(string: "https://remote.example/@bob"))
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let relationships = try encoder.encode([Relationship(id: bob.id, following: true)])
        let transport = RoutedTransport { request in
            (200, request.url?.path() == "/api/v1/accounts/relationships" ? relationships : Data("[]".utf8))
        }
        let me = try Credential.testing("me")
        let registry = try AccountRegistry(storage: CredentialsInMemory([me, try .testing("other")]), defaults: TestScratch.defaults("people.accounts"))
        let settings = AppSettings(defaults: TestScratch.defaults("people.menu"))
        settings.isAutoTranslationEnabled = true
        let accounts = SignedInAccounts(settings: settings, registry: { registry }, transport: transport)
        let session = AccountSession.testing(
            credential: me, transport: transport, settings: settings.forAccount(me.handle), signedInAccounts: accounts,
            translation: StatusTranslationSetup(translator: EchoTranslator(), targetLanguage: { "ja" }, strategy: { .lowLatency })
        )
        defer { session.close() }
        let actions = UserMenuActions(
            session: session, mention: { _ in }, copy: { _, _, _ in }, changeRelation: { _, _ in }, editNote: { _ in }, report: { _, _, _ in }, addToList: { _ in },
            editDisplay: { _ in }, excludeFromAutoTranslation: { _, _ in }, performAsOtherAccount: { _, _ in }, logIn: { _ in }, findProfileURL: { _, _ in }
        )
        let groups = MenuLayout<UserMenuItem>.Groups(main: [.init([.follow, .autoTranslation, .otherAccounts])], more: [])
        func open() -> String {
            let tree = UserMenuTree(subject: UserMenuSubject(.account(bob)), actions: actions, linkBrowser: .inApp)
            return MenuNodeTests.describe(tree.open(groups: groups, avatar: nil)?.children ?? [])
        }

        _ = open()
        try await waitUntil { session.knownRelation(of: .account(id: bob.id, acct: bob.acct)) != nil }
        #expect(transport.requests(to: "/api/v1/accounts/relationships").count == 1)
        _ = session.excludeFromAutoTranslation(true, acct: bob.acct)

        #expect(open() == "フォローを外す,自動翻訳,@otherで[…]")
    }

    private func identify(_ lookup: LatestLookup, _ target: UserMenuTarget, after gate: Gate? = nil, into chosen: Chosen) {
        lookup.identify(target, finding: {
            try await gate?.wait()
            return UserIdentity(id: "found", acct: "found@example.net")
        }, completion: { result in
            if case .success(let identity) = result { chosen.ids.append(identity.id) }
        })
    }

    @MainActor
    private final class Chosen {
        var ids: [String] = []
    }

    /// 探している途中に選び直したら、後から選んだものだけを使う。IDが分かっている相手を選んだときは、その場で使い、前の待ちも止める。
    @Test func laterChoiceReplacesWaitingOne() async throws {
        let lookup = LatestLookup(clock: TestClock(), slowAfter: { nil })
        let chosen = Chosen()
        let gate = Gate()
        identify(lookup, .handle("alice@example.net"), after: gate, into: chosen)
        try await waitUntil { gate.waiterCount >= 1 }

        identify(lookup, .account(id: "3", acct: "bob"), into: chosen)
        #expect(chosen.ids == ["3"])
        #expect(!lookup.isWaiting)

        identify(lookup, .handle("carol@example.net"), into: chosen)
        gate.open()
        try await waitUntil { !lookup.isWaiting }
        #expect(chosen.ids == ["3", "found"])
    }

    // MARK: - 誰のリストか

    /// 自分のリストと、受け取ってある人のリストは、読まずに分かる。まだ受け取っていない人のリストは読む。誰のものでもないリストには出さない。
    @Test(.requestPurpose(.action)) func listOwnerIsKnownOrLoaded() async throws {
        let bob = try Self.body(Self.person("2", "bob@remote.example"))
        let transport = RoutedTransport { request in
            (200, request.url?.path() == "/api/v1/accounts" ? Data("[".utf8) + bob + Data("]".utf8) : Data("[]".utf8))
        }
        let session = try open(transport)
        defer { session.close() }

        #expect(session.ownerHandle(of: .followers(accountID: "50")) == "@me")
        #expect(await session.loadOwnerHandle(of: .followers(accountID: "50")) == "@me")
        #expect(transport.requests(to: "/api/v1/accounts").isEmpty)
        #expect(session.ownerHandle(of: .following(accountID: "2")) == nil)
        #expect(await session.loadOwnerHandle(of: .following(accountID: "2")) == "@bob@remote.example")
        #expect(session.ownerHandle(of: .endorsements(accountID: "2")) == "@bob@remote.example")
        #expect(await session.loadOwnerHandle(of: .favouritedBy("100")) == nil)
        #expect(await session.loadOwnerHandle(of: .followers(accountID: "404")) == nil)
    }
}
