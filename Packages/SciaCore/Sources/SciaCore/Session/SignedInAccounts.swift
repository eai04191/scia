import Foundation
import Observation

/// ログインしているアカウントごとの、「別のアカウントで」と投稿欄が使うコンポーネントの表。アプリに1つ置き、ウィンドウをまたいで共有する。決まりはdocs/other-accounts.mdにある。
///
/// アカウントのオブジェクト（`SignedInAccount`）は、使われたアカウントの分だけ作り、ログアウトしたら閉じて捨てる。ログインし直してトークンが替わっても、同じものを使い続け、サーバーから読んだものだけを、次に使うときに再読み込みする（`PerToken`）。
/// ここで作るクライアントは、送るたびにまだログインしているかを確かめ、今のトークンで送る。ログアウトしていれば何も送らずに`RemovedAccount`を投げるので、
/// UIは、確認のアラートやシートを出している間にログアウトされたかを確かめなくてよい。
/// そのアカウントのウィンドウのセッションとは別に作るため、レート制限のGateや使えない機能の記録は共有しない。
@MainActor
public final class SignedInAccounts {
    private let settings: AppSettings
    private let registry: @MainActor () -> AccountRegistry?
    private let transport: any HTTPTransport
    private let tasks = TaskScope()
    private var accounts: [Credential.ID: SignedInAccount] = [:]
    /// 開いているウィンドウのアカウントのものと、「別のアカウントで」のもの。
    private var hashtags: [WeakHashtags] = []
    /// アカウントごとの、投稿の既定を保存した回数。同じアカウントのウィンドウが2つあると、片方で保存したことをもう片方のセッションは知らないので、ここで数える。
    private var preferenceSaves: [Credential.ID: Int] = [:]
    private var observing = false

    /// - Parameters:
    ///   - settings: アプリの設定。アカウントごとの設定はここから作る。
    ///   - registry: ログインしているアカウント。読めなければnilを返す。
    ///   - transport: REST APIの通信。
    public init(settings: AppSettings, registry: @escaping @MainActor () -> AccountRegistry?, transport: any HTTPTransport) {
        self.settings = settings
        self.registry = registry
        self.transport = transport
    }

    /// ログインしているアカウントのうち、`id`のほかのもの。アカウントの切り替えのメニューと同じ順に並べる。
    /// ログインとログアウトがすぐ入るよう、使うたびに呼ぶ。
    public func others(than id: Credential.ID) -> [SignedInAccount] {
        (registry()?.accounts ?? []).filter { $0.id != id }.map(account)
    }

    /// `credential`のアカウントのオブジェクト。なければ作る。
    /// ログアウトしたアカウントには、表に残さずに使い捨てのものを返す。それで行う操作は、送らずに`RemovedAccount`の失敗になる。
    public func account(_ credential: Credential) -> SignedInAccount {
        observeRegistry()
        if let account = accounts[credential.id] { return account }
        let account = SignedInAccount(credential: credential, settings: settings.forAccount(credential.handle), tasks: tasks.child(), accessToken: { [weak self] in
            self?.signedIn(credential.id)?.accessToken
        }, didMakeHashtags: { [weak self] hashtags in
            guard let self, isSignedIn(credential.id) else { return }
            connect(hashtags, of: credential.id)
        }) { client(credential, received: $0) }
        if isSignedIn(credential.id) {
            accounts[credential.id] = account
        }
        return account
    }

    /// 同じアカウントの`AccountHashtags`どうしを、自分の注目のハッシュタグを変えたことが伝わるようにつなぐ。弱く持つので、外す必要はない。
    func connect(_ hashtags: AccountHashtags, of id: Credential.ID) {
        self.hashtags.removeAll { $0.hashtags == nil }
        self.hashtags.append(WeakHashtags(id: id, hashtags: hashtags))
        hashtags.others = { [weak self, weak hashtags] in
            self?.hashtags.filter { $0.id == id && $0.hashtags !== hashtags }.compactMap(\.hashtags) ?? []
        }
    }

    /// `id`のアカウントの画面一式が読んだ設定を、ほかのアカウントとして書くときの既定値にも使う。
    /// そのアカウントとしてまだ書いていなければ、書き始めるときに読むので、何もしない。
    /// - Parameter version: 読み始めたときの`preferencesVersion(of:)`。そのあとにどれかのウィンドウで既定を保存していたら、読んだのは保存する前の値なので使わない。
    func adoptPreferences(_ preferences: ServerPreferences, of id: Credential.ID, readAt version: Int) {
        guard preferencesVersion(of: id) == version else { return }
        accounts[id]?.adopt(preferences)
    }

    /// `id`のアカウントの設定が、保存で何回変わったか。
    func preferencesVersion(of id: Credential.ID) -> Int {
        preferenceSaves[id, default: 0]
    }

    /// `id`のアカウントの投稿の既定を保存できたときに、変えた設定を渡す前に呼ぶ。
    func didSavePreferences(of id: Credential.ID) {
        preferenceSaves[id, default: 0] += 1
    }

    /// 「アカウントを管理」の画面で、そのアカウント自身を読むもの。コンポーネントを作らずに読む。
    public func ownAccount(of credential: Credential) -> @Sendable () async throws -> Account {
        let client = client(credential, received: ReceivedAccounts())
        return { try await client.ownAccount() }
    }

    func isSignedIn(_ id: Credential.ID) -> Bool {
        signedIn(id) != nil
    }

    /// `id`のアカウントのオブジェクト。ログアウトしていればnil。
    func signedInAccount(_ id: Credential.ID) -> SignedInAccount? {
        signedIn(id).map(account)
    }

    /// ログインしているアカウント。読めなければnil。
    var signedInIDs: Set<Credential.ID>? {
        registry().map { Set($0.accounts.map(\.id)) }
    }

    private func signedIn(_ id: Credential.ID) -> Credential? {
        registry()?.accounts.first { $0.id == id }
    }

    /// `credential`のアカウントのクライアント。ほかの作り方をすると、ログアウトしたあとも送ってしまう。
    private func client(_ credential: Credential, received: ReceivedAccounts) -> MastodonClient {
        let current: @MainActor @Sendable (Credential.ID) -> Credential? = { [registry] id in registry()?.accounts.first { $0.id == id } }
        let transport = SignedInTransport(account: credential, base: transport, current: current)
        let sessionState = PerToken(accessToken: { current(credential.id)?.accessToken }) { _ in MastodonClient.SessionState() }
        return MastodonClient(credential: credential, transport: transport, sessionState: { await sessionState.current }, isOtherAccount: true, receivedAccounts: received)
    }

    private func observeRegistry() {
        guard !observing, let registry = registry() else { return }
        observing = true
        tasks.run(.display) { [weak self] in
            for await ids in Observations({ Set(registry.accounts.map(\.id)) }) {
                self?.keep(ids)
            }
        }
    }

    /// ログアウトしたアカウントのものを閉じて捨てる。
    private func keep(_ ids: Set<Credential.ID>) {
        for (id, account) in accounts where !ids.contains(id) {
            account.tasks.close()
            accounts[id] = nil
        }
    }
}

@MainActor
private struct WeakHashtags {
    let id: Credential.ID
    weak var hashtags: AccountHashtags?
}

/// ログインしているアカウント1つ分の、ウィンドウをまたいで共有するコンポーネント。ログアウトするまで持つ。
/// 「別のアカウントで」で見つけた投稿や人、ハッシュタグの状態、投稿欄の上限と既定値を、どのウィンドウからも同じものとして読む。
@MainActor
public final class SignedInAccount {
    /// 1つのアクセストークンで読んだ、投稿欄の上限と既定値。
    @MainActor
    private final class ComposeDefaults {
        var configuration: InstanceConfiguration?
        var preferences: ServerPreferences?
        /// 走っている読み込み。書き始めたときと投稿するアカウントを替えたときに重ねて呼ばれても、再送せずに待つ。
        var load: Task<Void, Never>?
    }

    public let credential: Credential
    /// このアカウントのオブジェクトが始める処理の所有者。ログアウトで閉じる。
    let tasks: TaskScope
    /// このアカウントとしてAPIを呼ぶクライアント。送るたびに、まだログインしているかを確かめ、今のトークンで送る。
    public let client: MastodonClient
    /// このアカウントで読んだ人を描く設定。ユーザーの表示の差し替えは端末に1つなので、どのウィンドウからも同じものを使う。
    public let displaySettings: AppSettings
    public let account: OtherAccount
    /// 今のアクセストークンでの、ハッシュタグの状態。ログインし直す前に渡したものも、ログアウトするまで使える。
    public var hashtags: AccountHashtags { account.hashtags }
    /// 今のアクセストークン。ログアウトしていればnil。ログインし直したら、このアカウントのサーバーから読んだものを再読み込みするために、読んだときのものと比べる。
    public var accessToken: String? { readAccessToken() }
    private let readAccessToken: @MainActor () -> String?
    /// このクライアントで読んだアカウント。表示側からの参照は弱参照のため、ここで保持する。
    private let accounts: AccountCache
    private let defaults: PerToken<ComposeDefaults>

    /// - Parameters:
    ///   - accessToken: 今のアクセストークン。ログアウトしていればnil。
    ///   - didMakeHashtags: ハッシュタグの状態を作るたびに呼ぶ。ログインし直したあとは、作り直す。
    init(
        credential: Credential,
        settings: AppSettings,
        tasks: TaskScope,
        accessToken: @escaping @MainActor () -> String?,
        didMakeHashtags: @escaping @MainActor (AccountHashtags) -> Void,
        makeClient: (ReceivedAccounts) -> MastodonClient
    ) {
        self.credential = credential
        self.tasks = tasks
        readAccessToken = accessToken
        displaySettings = settings
        let received = ReceivedAccounts()
        let client = makeClient(received)
        self.client = client
        let accounts = AccountCache(received: received) { ids in try await client.accounts(ids) }
        self.accounts = accounts
        // `ReceivedAccounts`の変化を読むのは1か所だけなので、ここで一度だけつなぐ。
        settings.userDisplays.connect(accounts: accounts, settings: settings, received: received, tasks: tasks)
        defaults = PerToken(accessToken: accessToken) { _ in ComposeDefaults() }
        account = OtherAccount(credential: credential, operations: .init(client: client), tasks: tasks, accessToken: accessToken) {
            // 同じタグへの変更を重ねて送らない仕組みが、ほかの処理まで止めないよう、子で始める。
            let hashtags = AccountHashtags(client: client, tasks: tasks.child(), closedReason: RemovedAccount(handle: credential.handle))
            didMakeHashtags(hashtags)
            return hashtags
        }
    }

    /// 投稿欄で使うサーバーの上限とアカウントの設定。読めたものをキャッシュし、読めなかったものは次に呼ばれたときに再読み込みする。
    /// ログインし直してトークンが替わったら、どちらも再読み込みする。読んでいる途中に替わったときも、新しいトークンで読んだものを返す。
    public func composeDefaults() async -> (configuration: InstanceConfiguration?, preferences: ServerPreferences?) {
        await defaults.reading { defaults in
            if defaults.configuration == nil || defaults.preferences == nil {
                let load = defaults.load ?? startLoading(defaults)
                await load?.value
            }
            return (configuration: defaults.configuration, preferences: defaults.preferences)
        }
    }

    private func startLoading(_ defaults: ComposeDefaults) -> Task<Void, Never>? {
        let client = client
        let needsConfiguration = defaults.configuration == nil
        let needsPreferences = defaults.preferences == nil
        // 開始した読み込みは、このあとの代入を終えてから走るため、完了時に自分でクリアできる。
        let load = tasks.run(.action) {
            async let fetchedConfiguration = needsConfiguration ? try? client.instanceConfiguration() : nil
            async let fetchedPreferences = needsPreferences ? try? client.preferences() : nil
            let (loadedConfiguration, loadedPreferences) = await (fetchedConfiguration, fetchedPreferences)
            if let loadedConfiguration { defaults.configuration = loadedConfiguration }
            // 読んでいる間に画面一式から受け取った設定（`adopt(_:)`）を、前の値に戻さない。
            defaults.preferences = defaults.preferences ?? loadedPreferences
            defaults.load = nil
        }
        defaults.load = load
        return load
    }

    /// 画面一式が読んだ設定を、既定値にも使う。今のトークンでまだ書いていなければ、書き始めるときに読むので、何もしない。
    fileprivate func adopt(_ preferences: ServerPreferences) {
        defaults.existing?.preferences = preferences
    }
}
