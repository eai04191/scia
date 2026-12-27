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
            me = try .testing("me")
            other = try .testing("other")
            let registry = try AccountRegistry(storage: CredentialsInMemory([me, other]), defaults: TestScratch.defaults("SignedInAccountsTests"))
            self.registry = registry
            settings = AppSettings(defaults: TestScratch.defaults("SignedInAccountsTests.settings"))
            accounts = SignedInAccounts(settings: settings, registry: { registry }, transport: server)
        }

        /// `other`にログインし直し、トークンを替える。
        @MainActor
        func logInAgain() throws {
            try registry.renew(.testing("other", token: "new"))
        }
    }

    private static let alice = Account(id: "alice", username: "alice", acct: "alice@remote.example", displayName: "Alice", avatar: nil, url: URL(string: "https://remote.example/@alice"))
    private static let status = makeStatus(favourited: false)

    private static func makeStatus(favourited: Bool) -> Status {
        Status(id: "100", createdAt: Date(timeIntervalSince1970: 0), account: alice, content: "", spoilerText: "", uri: "https://remote.example/statuses/1", url: nil, favourited: favourited)
    }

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
                _ = try await account.relationships.send(.block, to: "alice")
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

    /// 確認のアラートやシートを出したままログインし直したら、前に渡したオブジェクトのまま、新しいトークンで送る。
    @Test(.requestPurpose(.action)) func usesNewTokenAfterLoggingInAgain() async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)
        try await signedIn.account.delete(Self.status)

        let renewed = try Credential.testing("other", token: "new")
        try fixture.registry.renew(renewed)
        try await signedIn.account.delete(Self.status)
        #expect(try await signedIn.hashtags.send(.follow, to: "swift"))

        #expect(fixture.server.requests.prefix(3).map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer token", "Bearer new", "Bearer new"])
        #expect(fixture.accounts.account(renewed) === signedIn)
        #expect(!signedIn.tasks.isClosed)
    }

    /// 人との関係を変える確認のアラートと、投稿欄の補完は、ログインし直す前に渡された関係とハッシュタグの状態を持ち続ける。ほかのメニューがログインし直したあとの状態を読み始めても、そのまま新しいトークンで送り、読む。
    @Test(.requestPurpose(.action)) func stateHeldFromBeforeLoggingInAgainUsesNewToken() async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)
        let blocked = Relationship(id: "alice", blocking: true)
        fixture.server.reply(to: "/api/v1/accounts/alice/block", try .json(blocked))
        let relationships = signedIn.account.relationships
        let completion = CompletionModel.Sources(client: signedIn.client).sharingFeaturedTags(with: signedIn.hashtags)

        try fixture.logInAgain()
        _ = await signedIn.account.relationships.load(["alice"], purpose: .action)
        _ = try await signedIn.hashtags.reloadFollowed()

        #expect(try await relationships.send(.block, to: "alice") == .sent(blocked))
        #expect(try await completion.featuredTags().isEmpty)
        #expect(fixture.server.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer new" })
    }

    /// 投稿欄の補完は、ログインし直す前のハッシュタグの状態を持ち続ける。注目のハッシュタグを変えたことは、それと、ログインし直したあとのものと、そのアカウントのウィンドウのどれで変えても、すべてに伝わる。
    @Test(.requestPurpose(.action)) func featuredChangeReachesStateHeldFromBeforeLoggingInAgain() async throws {
        let fixture = try Fixture()
        let signedIn = fixture.accounts.account(fixture.other)
        let writing = signedIn.hashtags
        try fixture.logInAgain()
        let window = AccountSession.testing(credential: try .testing("other", token: "new"), transport: fixture.server, signedInAccounts: fixture.accounts)
        defer { window.close() }
        let all = [writing, signedIn.hashtags, window.hashtags]
        let changes = all.map { FeaturedChanges($0) }

        for (index, hashtags) in all.enumerated() {
            hashtags.featuredDidChange()
            #expect(changes.map(\.count) == [index + 1, index + 1, index + 1])
        }
    }

    /// 注目のハッシュタグが変わったと伝わった回数。
    @MainActor
    private final class FeaturedChanges {
        private(set) var count = 0

        init(_ hashtags: AccountHashtags) {
            hashtags.addListener(owner: self) { [weak self] event in
                if case .featuredChanged = event { self?.count += 1 }
            }
        }
    }

    /// 一時的な失敗のあとの再送でも確かめる。再送を待つ間にログアウトしたら、2回目は送らない。
    @Test(.requestPurpose(.action)) func checksBeforeEveryAttempt() async throws {
        let server = AccountServer()
        server.statusCode = 502
        let other = try Credential.testing("other")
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

    /// ログインし直したら、投稿欄の上限と既定値は、次に書き始めるときに読む。サーバーの設定で変わった上限と、ほかの端末やWebで変えた既定を、ログインし直してから書く投稿に使うため。
    @Test(.requestPurpose(.action)) func loggingInAgainReadsComposeDefaultsAgain() async throws {
        let fixture = try Fixture()
        fixture.server.defaultVisibility = .public
        fixture.server.reply(to: "/api/v2/instance", .maxCharacters(500))
        let signedIn = fixture.accounts.account(fixture.other)
        let me = fixture.accounts.account(fixture.me)
        for account in [signedIn, me] {
            let loaded = await account.composeDefaults()
            #expect(loaded.preferences?.defaultVisibility == .public)
            #expect(loaded.configuration?.maxCharacters == 500)
        }

        fixture.server.defaultVisibility = .private
        fixture.server.reply(to: "/api/v2/instance", .maxCharacters(5_000))
        try fixture.logInAgain()

        let reloaded = await signedIn.composeDefaults()
        #expect(reloaded.preferences?.defaultVisibility == .private)
        #expect(reloaded.configuration?.maxCharacters == 5_000)
        let kept = await me.composeDefaults()
        #expect(kept.preferences?.defaultVisibility == .public)
        #expect(kept.configuration?.maxCharacters == 500)
    }

    /// v2の`instance`がなく、v1で上限を読んだサーバーでも、ログインし直したら再読み込みする。サーバーの更新でv2が増えていたら、v2で読む。
    @Test(.requestPurpose(.action), arguments: [false, true])
    func loggingInAgainReadsInstanceV1Again(addsV2: Bool) async throws {
        let fixture = try Fixture()
        fixture.server.reply(to: "/api/v2/instance", .init(statusCode: 404))
        fixture.server.reply(to: "/api/v1/instance", .maxCharacters(500))
        let signedIn = fixture.accounts.account(fixture.other)
        #expect(await signedIn.composeDefaults().configuration?.maxCharacters == 500)

        fixture.server.reply(to: addsV2 ? "/api/v2/instance" : "/api/v1/instance", .maxCharacters(5_000))
        try fixture.logInAgain()

        #expect(await signedIn.composeDefaults().configuration?.maxCharacters == 5_000)
    }

    /// ログインし直す前のトークンで始めた`instance`の読み込みを待つ呼び出しは、届いた応答で終える。あとから届いても、ログインし直したあとの値には使わない。
    @Test(.requestPurpose(.action)) func lateInstanceOfPreviousTokenIsNotReused() async throws {
        let fixture = try Fixture()
        let gate = Gate()
        defer { gate.open() }
        fixture.server.reply(to: "/api/v2/instance", .maxCharacters(500, gate: gate))
        let client = fixture.accounts.account(fixture.other).client
        let previous = Task { try await client.instanceConfiguration().maxCharacters }
        try await waitUntil { gate.waiterCount == 1 }

        fixture.server.reply(to: "/api/v2/instance", .maxCharacters(5_000))
        try fixture.logInAgain()
        let latest = Task { try await client.instanceConfiguration().maxCharacters }
        try await waitUntil { fixture.server.requests.count >= 2 }
        #expect(try await latest.value == 5_000)
        gate.open()

        #expect(try await previous.value == 500)
        #expect(try await client.instanceConfiguration().maxCharacters == 5_000)
        #expect(fixture.server.requests.count == 2)
    }

    /// ログインし直したら、そのアカウントのサーバーの機能も再読み込みする。サーバーの更新で増えた機能を、アプリを起動し直さなくても使えるようにするため。
    @Test(.requestPurpose(.action)) func loggingInAgainReadsCapabilitiesAgain() async throws {
        let fixture = try Fixture()
        let account = fixture.accounts.account(fixture.other).account
        let previous = try await account.loadedCapabilities()
        #expect(previous.emojiReactions == nil)
        #expect(previous.quotes == .mastodon)
        #expect(previous.customVisibilities.choices.isEmpty)
        #expect(!previous.supportsLocalOnly)

        fixture.server.reply(to: "/api/v2/instance", .instance(#"{"fedibird_capabilities":["emoji_reaction","visibility_mutual"],"feature_quote":true,"api_versions":{"glitch":1}}"#))
        try fixture.logInAgain()

        let latest = try await account.loadedCapabilities()
        #expect(latest.emojiReactions == .fedibird)
        #expect(latest.quotes == .fedibird)
        #expect(latest.customVisibilities.choices == [.mutual])
        #expect(latest.supportsLocalOnly)
        #expect(account.capabilities == latest)
    }

    /// ログインし直したら、メニューのアカウントの行に出すアバターも再読み込みする。読み終えたら開いているメニューのまま差し替わるよう、それまでは、まだ読めていないときと同じにする。
    @Test(.requestPurpose(.action)) func loggingInAgainReadsProfileAgain() async throws {
        let fixture = try Fixture()
        let account = fixture.accounts.account(fixture.other).account
        fixture.server.reply(to: "/api/v1/accounts/other", try .profile(avatar: "old.png"))
        #expect(await account.loadedProfile()?.avatar?.lastPathComponent == "old.png")

        fixture.server.reply(to: "/api/v1/accounts/other", try .profile(avatar: "new.png"))
        try fixture.logInAgain()

        #expect(account.profile == nil)
        #expect(await account.loadedProfile()?.avatar?.lastPathComponent == "new.png")
    }

    /// ログインし直したあとの再読み込みに失敗しても、前に読めたアバターと機能を残す。次に使うときに、また再読み込みする。
    @Test(.requestPurpose(.action)) func failedReloadAfterLoggingInAgainKeepsPreviousValues() async throws {
        let fixture = try Fixture()
        let account = fixture.accounts.account(fixture.other).account
        fixture.server.reply(to: "/api/v1/accounts/other", try .profile(avatar: "old.png"))
        fixture.server.reply(to: "/api/v2/instance", .instance(#"{"fedibird_capabilities":["emoji_reaction"]}"#))
        #expect(await account.loadedProfile()?.avatar?.lastPathComponent == "old.png")
        #expect(try await account.loadedCapabilities().supportsEmojiReactions)

        fixture.server.reply(to: "/api/v1/accounts/other", .init(statusCode: 500))
        fixture.server.reply(to: "/api/v2/instance", .init(statusCode: 500))
        try fixture.logInAgain()

        #expect(account.capabilities.supportsEmojiReactions)
        #expect(await account.loadedProfile()?.avatar?.lastPathComponent == "old.png")
        await #expect(throws: MastodonAPIError.self) { _ = try await account.loadedCapabilities() }
        #expect(account.profile?.avatar?.lastPathComponent == "old.png")
        #expect(account.capabilities.supportsEmojiReactions)

        fixture.server.reply(to: "/api/v1/accounts/other", try .profile(avatar: "new.png"))
        fixture.server.reply(to: "/api/v2/instance", .init())
        #expect(await account.loadedProfile()?.avatar?.lastPathComponent == "new.png")
        #expect(try await !account.loadedCapabilities().supportsEmojiReactions)
    }

    /// ログインし直したら、「別のアカウントで」で前に見つけた投稿と人、その人との関係、ハッシュタグの状態を使わずに、サーバーで探し直す。
    @Test(.requestPurpose(.action)) func loggingInAgainForgetsWhatWasFound() async throws {
        let fixture = try Fixture()
        let account = fixture.accounts.account(fixture.other).account
        let url = try #require(Self.alice.url)
        fixture.server.reply(to: "/api/v2/search", try .found(Self.status, by: Self.alice))
        fixture.server.reply(to: "/api/v1/accounts/relationships", try .json([Relationship(id: "alice")]))
        _ = await account.lookup(Self.status)
        _ = await account.lookUpPerson(at: url)
        _ = try await account.relationships.relationship("alice")
        _ = try await account.hashtags.reloadFollowed()
        #expect(account.known(Self.status)?.favourited == false)
        #expect(account.person(at: url)?.id == "alice")
        #expect(account.relationships["alice"]?.following == false)
        #expect(account.hashtagActions.follow?.known("swift") == false)

        fixture.server.reply(to: "/api/v2/search", try .found(Self.makeStatus(favourited: true), by: Self.alice))
        fixture.server.reply(to: "/api/v1/accounts/relationships", try .json([Relationship(id: "alice", following: true)]))
        try fixture.logInAgain()

        #expect(account.known(Self.status) == nil)
        #expect(account.person(at: url) == nil)
        #expect(account.needsResolving(Self.alice))
        #expect(account.relationships["alice"] == nil)
        #expect(account.hashtagActions.follow?.known("swift") == nil)
        _ = await account.lookup(Self.status)
        #expect(account.known(Self.status)?.favourited == true)
        #expect(try await account.relationships.relationship("alice")?.following == true)
    }

    /// ほかのアカウントのサーバーから読むもの。
    enum Reading: CaseIterable, Sendable {
        case status, person, profile, capabilities

        var path: String {
            switch self {
            case .status, .person: "/api/v2/search"
            case .profile: "/api/v1/accounts/other"
            case .capabilities: "/api/v2/instance"
            }
        }

        @MainActor
        fileprivate func reply() throws -> AccountServer.Reply {
            switch self {
            case .status, .person: try .found(SignedInAccountsTests.status, by: SignedInAccountsTests.alice)
            case .profile: try .profile(avatar: "new.png")
            case .capabilities: .init()
            }
        }

        /// 読み終えるのを待ち、読めたかを返す。
        @MainActor
        func finish(as account: OtherAccount) async throws -> Bool {
            switch self {
            case .status:
                guard case .found = await account.lookup(SignedInAccountsTests.status) else { return false }
                return true
            case .person:
                guard case .found = await account.lookUpPerson(at: try #require(SignedInAccountsTests.alice.url)) else { return false }
                return true
            case .profile:
                return await account.loadedProfile() != nil
            case .capabilities:
                return (try? await account.loadedCapabilities()) != nil
            }
        }
    }

    /// 読んでいる途中にログインし直したら、前のトークンで断られたことを結果にせず、新しいトークンで読んだものを返す。
    @Test(.requestPurpose(.action), arguments: Reading.allCases)
    func loggingInAgainWhileReadingReturnsNewValue(reading: Reading) async throws {
        let fixture = try Fixture()
        let account = fixture.accounts.account(fixture.other).account
        let gate = Gate()
        defer { gate.open() }
        fixture.server.reply(to: reading.path, .init(statusCode: 401, gate: gate))
        let result = Task { try await reading.finish(as: account) }
        try await waitUntil { gate.waiterCount == 1 }

        fixture.server.reply(to: reading.path, try reading.reply())
        try fixture.logInAgain()
        gate.open()

        #expect(try await result.value)
    }

    /// サーバーにないと分かって送るのを止めた機能も、ログインし直したらまた送る。
    @Test(.requestPurpose(.action)) func loggingInAgainSendsUnavailableFeatureAgain() async throws {
        let fixture = try Fixture()
        let client = fixture.accounts.account(fixture.other).client
        fixture.server.reply(to: "/api/v1/accounts", .init(statusCode: 404))
        await #expect(throws: FeatureUnavailable.self) { _ = try await client.accounts(["alice"]) }
        fixture.server.reply(to: "/api/v1/accounts", try .json([Self.alice]))
        await #expect(throws: FeatureUnavailable.self) { _ = try await client.accounts(["alice"]) }

        try fixture.logInAgain()

        #expect(try await client.accounts(["alice"]).map(\.id) == ["alice"])
    }

    /// 429を受けて控えていた自動の通信も、ログインし直したら、再開の時刻を待たずに送る。
    @Test(.requestPurpose(.display)) func loggingInAgainResumesAutomaticRequests() async throws {
        let fixture = try Fixture()
        let client = fixture.accounts.account(fixture.other).client
        fixture.server.reply(to: "/api/v1/accounts/other", .init(statusCode: 429, headers: ["Retry-After": "3600"]))
        await #expect(throws: MastodonAPIError.self) { _ = try await client.account("other") }
        fixture.server.reply(to: "/api/v1/accounts/other", try .profile(avatar: "new.png"))
        await #expect(throws: AutomaticRequestsPaused.self) { _ = try await client.account("other") }

        try fixture.logInAgain()

        #expect(try await client.account("other").id == "other")
    }

    /// そのアカウントのウィンドウが前に読んだ設定があっても、そのアカウントとして初めて書くときは、サーバーから読む。ウィンドウが読んだあとに、ほかの端末やWebで変えた既定を使うため。
    @Test(.requestPurpose(.action)) func firstComposeDefaultsAreReadFromServer() async throws {
        let fixture = try Fixture()
        fixture.server.defaultVisibility = .public
        let signedIn = fixture.accounts.account(fixture.other)
        let session = AccountSession.testing(credential: fixture.other, transport: fixture.server, signedInAccounts: fixture.accounts)
        defer { session.close() }
        #expect(await session.loadPreferences()?.defaultVisibility == .public)

        fixture.server.defaultVisibility = .private

        #expect(await signedIn.composeDefaults().preferences?.defaultVisibility == .private)
    }

    /// 画面一式がアカウントの設定を新しくする方法。
    enum PreferencesUpdate: CaseIterable, Sendable {
        /// ウィンドウをそのアカウントに切り替える。
        case load
        /// 「投稿のデフォルト」を開く。
        case reload
        /// 「投稿のデフォルト」を保存する。
        case save
    }

    /// そのアカウントのウィンドウで設定を新しくしたら、ほかのアカウントのウィンドウからそのアカウントとして書くときも、再読み込みせずに新しい既定値で始める。
    @Test(.requestPurpose(.action), arguments: PreferencesUpdate.allCases)
    func windowUpdatesComposeDefaults(by update: PreferencesUpdate) async throws {
        let fixture = try Fixture()
        fixture.server.defaultVisibility = .public
        let signedIn = fixture.accounts.account(fixture.other)
        let me = fixture.accounts.account(fixture.me)
        #expect(await signedIn.composeDefaults().preferences?.defaultVisibility == .public)
        #expect(await me.composeDefaults().preferences?.defaultVisibility == .public)

        fixture.server.defaultVisibility = .private
        let session = AccountSession.testing(credential: fixture.other, transport: fixture.server, signedInAccounts: fixture.accounts)
        defer { session.close() }
        switch update {
        case .load: await session.loadPreferences()
        case .reload: _ = try await session.reloadPreferences()
        case .save: _ = try await session.updatePostingDefault(.visibility(.private))
        }

        let count = fixture.server.requests.count
        #expect(await signedIn.composeDefaults().preferences?.defaultVisibility == .private)
        #expect(await me.composeDefaults().preferences?.defaultVisibility == .public)
        #expect(fixture.server.requests.count == count)
    }

    /// 書き始めたときの読み込みが、保存した既定値より遅れて届いても、前の値に戻さない。
    @Test(.requestPurpose(.action)) func lateLoadDoesNotUndoSavedComposeDefaults() async throws {
        let fixture = try Fixture()
        fixture.server.defaultVisibility = .public
        let gate = Gate()
        fixture.server.preferencesGate = gate
        let signedIn = fixture.accounts.account(fixture.other)
        let loading = Task { await signedIn.composeDefaults() }
        try await waitUntil { gate.waiterCount == 1 }

        fixture.server.preferencesGate = nil
        fixture.server.defaultVisibility = .private
        let session = AccountSession.testing(credential: fixture.other, transport: fixture.server, signedInAccounts: fixture.accounts)
        defer { session.close() }
        _ = try await session.updatePostingDefault(.visibility(.private))
        gate.open()

        #expect(await loading.value.preferences?.defaultVisibility == .private)
        #expect(await signedIn.composeDefaults().preferences?.defaultVisibility == .private)
    }

    /// 同じアカウントのウィンドウが2つあるとき、片方が保存の前に読み始めた設定が遅れて届いても、もう片方で保存した既定値を前の値に戻さない。保存したあとに書き始めたときも同じ。
    @Test(.requestPurpose(.action), arguments: [true, false])
    func lateLoadInAnotherWindowDoesNotUndoSavedComposeDefaults(wroteBeforeSaving: Bool) async throws {
        let fixture = try Fixture()
        fixture.server.defaultVisibility = .public
        if wroteBeforeSaving {
            #expect(await fixture.accounts.account(fixture.other).composeDefaults().preferences?.defaultVisibility == .public)
        }
        let gate = Gate()
        fixture.server.preferencesGate = gate
        let reading = AccountSession.testing(credential: fixture.other, transport: fixture.server, signedInAccounts: fixture.accounts)
        let saving = AccountSession.testing(credential: fixture.other, transport: fixture.server, signedInAccounts: fixture.accounts)
        defer {
            reading.close()
            saving.close()
        }
        let loading = Task { await reading.loadPreferences() }
        try await waitUntil { gate.waiterCount == 1 }

        fixture.server.preferencesGate = nil
        fixture.server.defaultVisibility = .private
        _ = try await saving.updatePostingDefault(.visibility(.private))
        let signedIn = fixture.accounts.account(fixture.other)
        #expect(await signedIn.composeDefaults().preferences?.defaultVisibility == .private)
        gate.open()
        _ = await loading.value

        #expect(await signedIn.composeDefaults().preferences?.defaultVisibility == .private)
    }

    /// 書き始めたときの読み込みを待つ間にログインし直されたら、新しいトークンで読んだ値を返す。ほかのウィンドウの書き始めが先に再読み込みを始めていたら、それを待つ。
    @Test(.requestPurpose(.action), arguments: [true, false])
    func loggingInAgainWhileLoadingReturnsNewComposeDefaults(startsAnother: Bool) async throws {
        let fixture = try Fixture()
        fixture.server.defaultVisibility = .public
        let old = Gate(), new = Gate()
        fixture.server.preferencesGate = old
        let signedIn = fixture.accounts.account(fixture.other)
        let first = Task { await signedIn.composeDefaults() }
        try await waitUntil { old.waiterCount == 1 }

        fixture.server.preferencesGate = new
        fixture.server.defaultVisibility = .private
        try fixture.registry.renew(Credential.testing("other", token: "new"))
        if startsAnother {
            let second = Task { await signedIn.composeDefaults() }
            try await waitUntil { new.waiterCount == 1 }
            let running = signedIn.tasks.runningCount
            old.open()
            try await waitUntil { signedIn.tasks.runningCount < running }
            new.open()
            #expect(await second.value.preferences?.defaultVisibility == .private)
        } else {
            old.open()
            new.open()
        }

        #expect(await first.value.preferences?.defaultVisibility == .private)
        #expect(fixture.server.requests.filter { $0.url?.path() == "/api/v1/preferences" }.count == 2)
    }
}

/// 受け取ったリクエストを記録し、パスに合わせて答える。
private final class AccountServer: HTTPTransport {
    /// パスに決めておく応答。
    struct Reply: Sendable {
        var body = Data("{}".utf8)
        var statusCode = 200
        var headers: [String: String] = [:]
        /// 開くまで返さない。
        var gate: Gate?

        static func json(_ value: some Encodable) throws -> Reply {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            encoder.dateEncodingStrategy = .iso8601
            return Reply(body: try encoder.encode(value))
        }

        static func instance(_ json: String) -> Reply {
            Reply(body: Data(json.utf8))
        }

        /// 投稿の文字数の上限だけを返す`instance`。
        static func maxCharacters(_ count: Int, gate: Gate? = nil) -> Reply {
            Reply(body: Data(#"{"configuration":{"statuses":{"max_characters":\#(count)}}}"#.utf8), gate: gate)
        }

        /// `other`自身のアカウント。
        static func profile(avatar: String) throws -> Reply {
            try json(Account(id: "other", username: "other", acct: "other", displayName: "", avatar: URL(string: "https://other.example/\(avatar)")))
        }

        /// 投稿を探しても人を探しても、1件だけ見つかる検索の結果。
        static func found(_ status: Status, by account: Account) throws -> Reply {
            struct Results: Encodable {
                let accounts: [Account]
                let hashtags: [String] = []
                let statuses: [Status]
            }
            return try json(Results(accounts: [account], statuses: [status]))
        }
    }

    private struct State {
        var requests: [URLRequest] = []
        var replies: [String: Reply] = [:]
        var statusCode = 200
        var displayName = "Alice"
        var defaultVisibility = Status.Visibility.private
        var preferencesGate: Gate?
    }

    private let state = Mutex(State())

    var requests: [URLRequest] { state.withLock { $0.requests } }

    /// `path`への応答を決める。決めなければ、パスに合わせた値を返す。待たせている間に替えても、リクエストを受けたときに決めてあったものを返す。
    func reply(to path: String, _ reply: Reply) {
        state.withLock { $0.replies[path] = reply }
    }

    var statusCode: Int {
        get { state.withLock { $0.statusCode } }
        set { state.withLock { $0.statusCode = newValue } }
    }

    /// aliceの名前。
    var displayName: String {
        get { state.withLock { $0.displayName } }
        set { state.withLock { $0.displayName = newValue } }
    }

    /// 「投稿のデフォルト」の公開範囲。
    var defaultVisibility: Status.Visibility {
        get { state.withLock { $0.defaultVisibility } }
        set { state.withLock { $0.defaultVisibility = newValue } }
    }

    /// 開くまで、アカウントの設定を返さない。返す値は、リクエストを受けたときのもの。
    var preferencesGate: Gate? {
        get { state.withLock { $0.preferencesGate } }
        set { state.withLock { $0.preferencesGate = newValue } }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let received = state.withLock { state in
            state.requests.append(request)
            return state
        }
        if let reply = received.replies[url.path()] {
            try await reply.gate?.wait()
            return (reply.body, try #require(HTTPURLResponse(url: url, statusCode: reply.statusCode, httpVersion: nil, headerFields: reply.headers)))
        }
        let (statusCode, name) = (received.statusCode, received.displayName)
        if url.path() == "/api/v1/preferences" {
            try await received.preferencesGate?.wait()
        }
        let body = switch url.path() {
        case "/api/v1/accounts/alice": try Reply.json(Account(id: "alice", username: "alice", acct: "alice@remote.example", displayName: name, avatar: nil)).body
        case "/api/v1/tags/swift/follow": Data(#"{"name":"swift","url":"https://other.example/tags/swift","history":[]}"#.utf8)
        case "/api/v1/preferences": Data(#"{"posting:default:visibility":"\#(received.defaultVisibility.rawValue)","posting:default:sensitive":false,"posting:default:language":null}"#.utf8)
        case "/api/v1/followed_tags", "/api/v1/featured_tags", "/api/v2/filters": Data("[]".utf8)
        default: Data("{}".utf8)
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil))
        return (body, response)
    }
}
