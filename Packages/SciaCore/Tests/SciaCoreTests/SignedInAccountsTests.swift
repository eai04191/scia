import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// ログインしているアカウントごとのコンポーネントの表が、ログアウトしたアカウントとしては何も送らず、ログインし直したら新しいトークンで送ることを確かめる。決まりはdocs/other-accounts.mdの「共通」にある。
@Suite(.scratch)
@MainActor
struct SignedInAccountsTests {
    /// 表と、それが使うサーバーとログインしているアカウント。
    private struct Fixture {
        let server = AccountServer()
        let settings: AppSettings
        let registry: AccountRegistry
        let accounts: SignedInAccounts
        let me: Credential
        let other: Credential

        @MainActor
        init() throws {
            me = try SignedInAccountsTests.credential("me")
            other = try SignedInAccountsTests.credential("other")
            let registry = try AccountRegistry(storage: CredentialsInMemory([me, other]), defaults: TestScratch.defaults("SignedInAccountsTests"))
            self.registry = registry
            settings = AppSettings(defaults: TestScratch.defaults("SignedInAccountsTests.settings"))
            accounts = SignedInAccounts(settings: settings, registry: { registry }, transport: server)
        }
    }

    private static func credential(_ username: String, token: String = "token") throws -> Credential {
        Credential(instance: try #require(URL(string: "https://\(username).example")), accessToken: token, clientID: "client", clientSecret: "secret", accountID: username, username: username)
    }

    private static let status = Status(
        id: "100", createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "alice", username: "alice", acct: "alice@remote.example", displayName: "Alice", avatar: nil),
        content: "", spoilerText: "", uri: "https://remote.example/statuses/1", url: nil
    )

    /// そのアカウントとして送る操作と読み込み。
    enum Operation: String, CaseIterable, Sendable {
        case favourite, reblog, bookmark, muteConversation, pin, react, delete, changeRelation, readStatus, lookUpStatus, lookUpPerson

        @MainActor
        func run(as signedIn: SignedInAccount) async throws {
            let account = signedIn.account
            switch self {
            case .favourite: try await account.toggle(.favourite, on: SignedInAccountsTests.status)
            case .reblog: try await account.toggle(.reblog, on: SignedInAccountsTests.status)
            case .bookmark: try await account.toggle(.bookmark, on: SignedInAccountsTests.status)
            case .muteConversation: try await account.toggle(.muteConversation, on: SignedInAccountsTests.status)
            case .pin: try await account.toggle(.pin, on: SignedInAccountsTests.status)
            case .react: _ = try await account.react(with: ReactionEmoji(name: "🤔"), on: SignedInAccountsTests.status)
            case .delete: try await account.delete(SignedInAccountsTests.status)
            case .changeRelation:
                _ = try await account.change(.block, of: UserRelation(accountID: "alice", acct: "alice@remote.example", relationship: Relationship(id: "alice")))
            case .readStatus: _ = try await signedIn.client.status("100")
            case .lookUpStatus:
                if case .failed(let error) = await account.lookup(SignedInAccountsTests.status) { throw error }
            case .lookUpPerson:
                if case .failed(let error) = await account.lookUpPerson(at: try #require(URL(string: "https://remote.example/@alice"))) { throw error }
            }
        }
    }

    /// 確認のアラートや絵文字ピッカーを出したまま、ほかのウィンドウでログアウトしても、選択したときに何も送らない。ログアウトはサーバーのトークンを取り消さないので、送れば通ってしまう。
    /// 表がログアウトに気づいて閉じる前に選択しても、閉じたあとに選択しても同じ。
    @Test(.requestPurpose(.action), arguments: Operation.allCases, [false, true])
    func loggedOutAccountSendsNothing(operation: Operation, isClosed: Bool) async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)

        try fixture.registry.remove(fixture.other.id)
        if isClosed {
            try await waitUntil { signedIn.tasks.isClosed }
        }

        let error = await #expect(throws: RemovedAccount.self) { try await operation.run(as: signedIn) }
        #expect(error?.handle == fixture.other.handle)
        #expect(fixture.server.requests.isEmpty)
    }

    /// 出したままのメニューからハッシュタグの項目を選択したときも、送らずに同じ理由の失敗にする。
    @Test(.requestPurpose(.action), arguments: [HashtagChange.follow, .unfollow, .feature, .unfeature, .mute(nil), .unmute], [false, true])
    func loggedOutAccountChangesNoHashtag(change: HashtagChange, isClosed: Bool) async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)

        try fixture.registry.remove(fixture.other.id)
        if isClosed {
            try await waitUntil { signedIn.tasks.isClosed }
        }

        await #expect(throws: RemovedAccount.self) { _ = try await signedIn.hashtags.send(change, to: "swift") }
        #expect(fixture.server.requests.isEmpty)
    }

    /// ログアウトしたあとに、持っていた認証情報で頼まれたとき（開いたままのメニューから選択したときなど）も、何も送らない。表には残さない。
    @Test(.requestPurpose(.action)) func objectsMadeAfterLoggingOutSendNothing() async throws {
        let fixture = try Fixture()
        try fixture.registry.remove(fixture.other.id)

        await #expect(throws: RemovedAccount.self) { _ = try await fixture.accounts.account(fixture.other).hashtags.send(.follow, to: "swift") }
        await #expect(throws: RemovedAccount.self) { try await fixture.accounts.account(fixture.other).account.delete(Self.status) }
        #expect(fixture.server.requests.isEmpty)
        #expect(fixture.accounts.others(than: fixture.me.id).isEmpty)
        #expect(fixture.accounts.account(fixture.other) !== fixture.accounts.account(fixture.other))
    }

    /// 端末から消したアカウントはログインし直しても戻さないので、送らなかった理由に、ログインし直すボタンを付けない。
    @Test func reasonDoesNotOfferLoggingInAgain() {
        #expect(ErrorPresentation(RemovedAccount(handle: "@other@other.example")).loggedOutAccount == nil)
    }

    /// 確認のアラートやシートを出したままログインし直したら、前に渡したオブジェクトのまま、新しいトークンで送る。見つけた投稿なども、再読み込みせずに使い続ける。
    @Test(.requestPurpose(.action)) func usesNewTokenAfterLoggingInAgain() async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)
        try await signedIn.account.delete(Self.status)

        let renewed = try Self.credential("other", token: "new")
        try fixture.registry.renew(renewed)
        try await signedIn.account.delete(Self.status)
        #expect(try await signedIn.hashtags.send(.follow, to: "swift"))

        #expect(fixture.server.requests.prefix(3).map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer token", "Bearer new", "Bearer new"])
        #expect(fixture.accounts.account(renewed) === signedIn)
        #expect(!signedIn.tasks.isClosed)
    }

    /// 一時的な失敗のあとの再送でも確かめる。再送を待つ間にログアウトしたら、2回目は送らない。
    @Test(.requestPurpose(.action)) func checksBeforeEveryAttempt() async throws {
        let server = AccountServer()
        server.statusCode = 502
        let other = try Self.credential("other")
        let current = Mutex<Credential?>(other)
        let clock = TestClock()
        let client = HTTPClient(transport: SignedInTransport(account: other, base: server) { _ in current.withLock { $0 } }, retry: RetryPolicy(maxRetries: 1, initialDelay: .seconds(1)), clock: clock)
        let request = URLRequest(url: other.instance.appending(path: "api/v1/statuses/100"))

        let response = Task { try await client.response(for: request, limit: 100, scope: .host) }
        try await waitUntil { server.requests.count >= 1 }
        current.withLock { $0 = nil }
        try await clock.advance(afterSleeping: .seconds(1))

        await #expect(throws: RemovedAccount.self) { _ = try await response.value }
        #expect(server.requests.count == 1)
    }

    /// 並ぶのは、ログインしているアカウントのうち、渡したアカウントのほか。ログアウトは、再読み込みしなくてもすぐ入る。
    @Test func listsOtherAccounts() throws {
        let fixture = try Fixture()
        #expect(fixture.accounts.others(than: fixture.me.id).map(\.credential.id) == [fixture.other.id])
        #expect(fixture.accounts.others(than: fixture.other.id).map(\.credential.id) == [fixture.me.id])

        try fixture.registry.remove(fixture.other.id)

        #expect(fixture.accounts.others(than: fixture.me.id).isEmpty)
    }

    /// どのウィンドウからも同じオブジェクトを使い、見つけた投稿やクライアントを重ねて持たない。
    @Test func sharesOneObjectPerAccount() throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)

        #expect(fixture.accounts.others(than: fixture.me.id).first === signedIn)
        #expect(fixture.accounts.account(fixture.other) === signedIn)
        #expect(fixture.accounts.account(fixture.me) !== signedIn)
    }

    /// ログアウトしたら、ウィンドウを開いたままでも閉じ、そのアカウントで始めた処理を止める。もう一度ログインしたら、前に見つけた投稿などを引き継がずに作り直す。
    @Test func loggingOutClosesAccount() async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)

        try fixture.registry.remove(fixture.other.id)
        try await waitUntil { signedIn.tasks.isClosed }
        try fixture.registry.add(fixture.other)

        let again = fixture.accounts.account(fixture.other)
        #expect(again !== signedIn)
        #expect(!again.tasks.isClosed)
    }

    /// ほかのアカウントで読んだ人も、端末で1つの表示の差し替えにつなぎ、受け取るたびに新しくする。2つ目のウィンドウが同じアカウントを使い始めても、1つ目のウィンドウで描いた人の表示が更新され続ける。
    @Test(.requestPurpose(.display)) func displaysKeepUpdatingAfterUsedAgain() async throws {
        let fixture = try Fixture()
        let first = fixture.accounts.account(fixture.other)
        let context = first.displaySettings
        fixture.server.displayName = "Alice 1"
        let display = context.userDisplays.display(of: try await first.client.account("alice"), in: context)
        #expect(context.userDisplays === fixture.settings.userDisplays)
        #expect(display.name == "Alice 1")

        fixture.server.displayName = "Alice 2"
        _ = try await fixture.accounts.account(fixture.other).client.account("alice")

        try await waitUntil { display.name == "Alice 2" }
    }

    /// 投稿欄の上限と既定値は、一度読めたら使い回す。ログアウトしたあとは読まない。
    @Test(.requestPurpose(.action)) func composeDefaultsAreReadOnce() async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)

        let loaded = await signedIn.composeDefaults()
        #expect(loaded.preferences?.defaultVisibility == .private)
        let count = fixture.server.requests.count
        _ = await signedIn.composeDefaults()
        #expect(fixture.server.requests.count == count)

        let me = fixture.accounts.account(fixture.me)
        try fixture.registry.remove(fixture.me.id)
        #expect(await me.composeDefaults().preferences == nil)
        #expect(fixture.server.requests.count == count)
    }
}

/// 保存先の代わり。
private final class CredentialsInMemory: CredentialStorage {
    private let items: Mutex<[Credential]>

    init(_ credentials: [Credential]) {
        items = Mutex(credentials)
    }

    func loadAll() throws -> [Credential] { items.withLock { $0 } }

    func save(_ credential: Credential) throws {
        items.withLock { items in
            items.removeAll { $0.id == credential.id }
            items.append(credential)
        }
    }

    func delete(id: Credential.ID) throws {
        items.withLock { $0.removeAll { $0.id == id } }
    }
}

/// 受け取ったリクエストを記録し、パスに合わせて答える。
private final class AccountServer: HTTPTransport {
    private struct State {
        var requests: [URLRequest] = []
        var statusCode = 200
        var displayName = "Alice"
    }

    private let state = Mutex(State())

    var requests: [URLRequest] { state.withLock { $0.requests } }

    var statusCode: Int {
        get { state.withLock { $0.statusCode } }
        set { state.withLock { $0.statusCode = newValue } }
    }

    /// aliceの名前。
    var displayName: String {
        get { state.withLock { $0.displayName } }
        set { state.withLock { $0.displayName = newValue } }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let (statusCode, name) = state.withLock { state in
            state.requests.append(request)
            return (state.statusCode, state.displayName)
        }
        let body = switch url.path() {
        case "/api/v1/accounts/alice": try Self.json(Account(id: "alice", username: "alice", acct: "alice@remote.example", displayName: name, avatar: nil))
        case "/api/v1/tags/swift/follow": Data(#"{"name":"swift","url":"https://other.example/tags/swift","history":[]}"#.utf8)
        case "/api/v1/preferences": Data(#"{"posting:default:visibility":"private","posting:default:sensitive":false,"posting:default:language":null}"#.utf8)
        case "/api/v1/followed_tags", "/api/v1/featured_tags", "/api/v2/filters": Data("[]".utf8)
        default: Data("{}".utf8)
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil))
        return (body, response)
    }

    private static func json(_ account: Account) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(account)
    }
}
