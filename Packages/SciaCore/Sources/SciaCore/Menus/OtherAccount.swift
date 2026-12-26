public import Foundation

/// 投稿のメニューの「別のアカウントで」で、ログインしているほかのアカウント1つとして、投稿と、投稿に出る人を操作する。決まりはdocs/other-accounts.mdにある。
///
/// 投稿のIDはサーバーごとに違うため、そのアカウントのサーバーで、投稿のURIを探して引き直す。見つけた投稿はURIごとにキャッシュし、
/// 操作の結果もその投稿に反映する。人は、見つけた投稿の投稿者とメンションの、そのサーバーでのIDで扱い、関係はこのアカウントでキャッシュする。
/// 今のアカウントのタイムラインの投稿や、キャッシュした関係は変えない。
@MainActor
public final class OtherAccount {
    /// APIの呼び出し処理。テストでは差し替える。
    public struct Operations: Sendable {
        /// `resolve=true`で投稿を探す。
        public var search: @Sendable (String) async throws -> [Status]
        public var interactions: StatusInteractions.Operations
        /// そのアカウント自身のプロフィール。アカウントの行のアバターに使う。
        public var profile: @Sendable () async throws -> Account
        /// そのアカウントと相手たちの関係をまとめて読む。
        public var relationships: @Sendable ([String]) async throws -> [Relationship]
        /// 関係の変更を、そのサーバーでのIDの相手へ送る。
        public var changeRelation: @Sendable (UserRelationChange, String) async throws -> Relationship
        /// プロフィールのURLで人を探す。そのサーバーが知らない人も、相手のサーバーに問い合わせて探す。見つからなければnil。
        public var resolveAccount: @Sendable (URL) async throws -> Account?
        /// `user@domain`の形のハンドルで人を探す。そのサーバーが知らない人も、相手のサーバーに問い合わせて探す。見つからなければnil。
        public var resolveHandle: @Sendable (String) async throws -> Account?
        /// そのアカウントのサーバーの、ハンドルのサーバー名（`MastodonClient.accountDomain()`）。ログインに使ったサーバーの名前と違うことがある。
        public var accountDomain: @Sendable () async throws -> String
        /// そのアカウントの投稿を、添付ごと削除する。
        public var deleteStatus: @Sendable (Status.ID) async throws -> Void
        /// そのアカウントのサーバーの、Mastodonにない機能の有無。
        public var capabilities: @Sendable () async throws -> ServerCapabilities

        public init(
            search: @escaping @Sendable (String) async throws -> [Status],
            interactions: StatusInteractions.Operations,
            profile: @escaping @Sendable () async throws -> Account,
            relationships: @escaping @Sendable ([String]) async throws -> [Relationship],
            changeRelation: @escaping @Sendable (UserRelationChange, String) async throws -> Relationship,
            resolveAccount: @escaping @Sendable (URL) async throws -> Account?,
            deleteStatus: @escaping @Sendable (Status.ID) async throws -> Void,
            capabilities: @escaping @Sendable () async throws -> ServerCapabilities,
            resolveHandle: @escaping @Sendable (String) async throws -> Account?,
            accountDomain: @escaping @Sendable () async throws -> String
        ) {
            self.search = search
            self.interactions = interactions
            self.profile = profile
            self.relationships = relationships
            self.changeRelation = changeRelation
            self.resolveAccount = resolveAccount
            self.resolveHandle = resolveHandle
            self.accountDomain = accountDomain
            self.deleteStatus = deleteStatus
            self.capabilities = capabilities
        }

        public init(client: MastodonClient) {
            let accountID = client.credential.accountID
            self.init(
                search: { try await client.search($0, category: .statuses, resolve: true, limit: 5).statuses },
                interactions: StatusInteractions.Operations(client: client),
                profile: { try await client.account(accountID) },
                relationships: { try await client.relationships($0) },
                changeRelation: { try await client.send($0, to: $1) },
                resolveAccount: { try await client.resolveAccount(at: $0) },
                // web UIと同じく、添付もすぐ消す。今のアカウントで削除するときと同じ。
                deleteStatus: { try await client.deleteStatus($0, deleteMedia: true) },
                capabilities: { try await client.serverCapabilities() },
                resolveHandle: { try await client.resolveAccount($0) },
                accountDomain: { try await client.accountDomain() }
            )
        }
    }

    /// そのアカウントで投稿を探した結果。
    public enum Lookup: Sendable {
        /// そのアカウントから見た投稿。
        case found(Status)
        /// 探せたが、そのアカウントからは見られない。
        case notFound
        /// 探せなかった。
        case failed(any Error)
    }

    public let credential: Credential
    private let operations: Operations
    private let tasks: TaskScope
    /// URIごとの、そのアカウントから見た投稿。
    private var statuses: [String: Status] = [:]
    /// URIごとの、最後に探せなかった理由。探せたら消す。
    private var failures: [String: any Error] = [:]
    /// URIごとの、操作で投稿を変えた回数。探している間に操作で変わったら、探す前の状態の結果で上書きしないために使う。
    private var revisions: [String: Int] = [:]
    /// URIごとの、走っている検索。同じ投稿を探しているときは、再送せずに待つ。
    private var searches: [String: Task<Void, Never>] = [:]
    private lazy var interactions = StatusInteractions(operations: operations.interactions) { [weak self] id, transform in
        self?.update(id, transform)
    }
    /// そのアカウントと、そのサーバーでのIDの相手との関係と、それを変える手順。今のアカウントの画面には伝わらない。
    /// ログアウトしたあとに変えようとすると、送らずに`RemovedAccount`の失敗になる。
    public private(set) lazy var relationships = AccountRelationships(
        api: AccountRelationships.API(load: operations.relationships, send: operations.changeRelation),
        tasks: tasks.child(),
        closedReason: RemovedAccount(handle: credential.handle)
    ) { [weak self] id in
        self?.people.values.first { $0.id == id }?.acct
    }
    /// そのアカウントのハッシュタグの状態と、それを変える手順。
    public let hashtags: AccountHashtags
    /// ハンドルが同じ人を指すかの、このアカウントのサーバーでの比べ方。
    private lazy var handles = HandleMatcher(server: credential.server, knownDomain: { [weak self] in self?.domain }, loadDomain: { [weak self] in
        guard let self else { throw CancellationError() }
        return try await loadDomain()
    })
    /// 読めた、そのアカウントのサーバーの、ハンドルのサーバー名。読めなければ、次に要るときに再読み込みする。
    private var domain: String?
    /// プロフィールのURLごとの、そのサーバーで見つけた人。見つからなかった人は入れない。
    private var people: [AccountLookup: Account] = [:]
    /// 探せたが見つからなかった人のプロフィールのURL。開いたメニューで探すのを待たないために使う。探し直しは続け、見つかったら除く。
    private var peopleNotFound: Set<AccountLookup> = []
    /// プロフィールのURLごとの、最後に探せなかった理由。探せたら消す。
    private var peopleFailures: [AccountLookup: any Error] = [:]
    /// プロフィールのURLごとの、走っている人の検索。同じ人を探しているときは、再送せずに待つ。
    private var peopleSearches: [AccountLookup: Task<Void, Never>] = [:]
    /// 確認のタイトルの先頭に「〜で」と入れる、このアカウントの名前（`@username`）。メニューの行と同じくサーバー名を省く。ハンドルの全体を入れると、長いサーバー名の途中で折り返して読みにくいため。
    public var actor: String { "@\(credential.username)" }
    /// そのアカウント自身のプロフィール。読めるまでnil。このオブジェクトは`@Observable`でなく、読めても知らせないので、読み終えたら使うところは`loadedProfile()`で待つ。
    public private(set) var profile: Account?
    private var profileLoad: Task<Void, Never>?

    /// - Parameter tasks: 検索を始める所有者。そのアカウントからログアウトしたら閉じる。閉じたあとに頼まれた検索は、送らずに`RemovedAccount`の失敗にする。
    public init(credential: Credential, operations: Operations, hashtags: AccountHashtags, tasks: TaskScope) {
        self.credential = credential
        self.operations = operations
        self.hashtags = hashtags
        self.tasks = tasks
    }

    /// そのアカウント自身のプロフィールを、まだ読んでいなければ読む。読めなければ、次に呼ばれたときに再読み込みする。読み終えるのを待つなら`loadedProfile()`を使う。
    public func loadProfile() {
        guard profile == nil, profileLoad == nil else { return }
        profileLoad = tasks.run(.display) { [weak self, operations] in
            let loaded = try? await operations.profile()
            self?.profile = loaded
            self?.profileLoad = nil
        }
    }

    /// そのアカウントのサーバーの、Mastodonにない機能の有無。読めないうちと、読めなかったときはMastodonと同じ。`profile`と同じく、読めても知らせないので、読めた値が要るところは`loadedCapabilities()`で待つ。
    public private(set) var capabilities = ServerCapabilities.mastodon {
        didSet {
            if let style = capabilities.emojiReactions {
                interactions.emojiReactionStyle = style
            }
        }
    }
    private var capabilitiesState = CapabilitiesState.unknown
    private enum CapabilitiesState { case unknown, loading, loaded }
    private var capabilitiesLoad: Task<Void, Never>?
    /// サーバーの機能の有無を読んでいる途中か。
    public var isLoadingCapabilities: Bool { capabilitiesState == .loading }

    /// そのアカウントのサーバーの機能の有無を読む。読めたら再読み込みせず、読めなかったら次に呼ばれたときに再読み込みする。読み終えるのを待つなら`loadedCapabilities()`を使う。
    public func loadCapabilities() {
        guard capabilitiesState == .unknown else { return }
        let load = tasks.run(.display) { [weak self, operations] in
            let loaded = try? await operations.capabilities()
            guard let self, capabilitiesState == .loading else { return }
            if let loaded {
                capabilities = loaded
                capabilitiesState = .loaded
            } else {
                capabilitiesState = .unknown
            }
        }
        guard let load else { return }
        capabilitiesLoad = load
        capabilitiesState = .loading
    }

    /// 読めた、そのアカウントのサーバーの機能の有無。読めていればそれを返し、読んでいる途中なら終わるのを待つ。それでも読めていなければ読み、読めなければ投げる。
    /// Mastodonと同じとみなして進むと取り違えるところ（引用できるか、引用を送るパラメーターの名前）で使う。
    public func loadedCapabilities() async throws -> ServerCapabilities {
        loadCapabilities()
        await capabilitiesLoad?.value
        if capabilitiesState == .loaded { return capabilities }
        let loaded = try await operations.capabilities()
        capabilities = loaded
        capabilitiesState = .loaded
        return loaded
    }

    /// そのアカウント自身のプロフィール。まだ読んでいなければ読み、読み終えるのを待つ。読めなければnil。
    public func loadedProfile() async -> Account? {
        loadProfile()
        await profileLoad?.value
        return profile
    }

    /// キャッシュしている、そのアカウントから見た`status`（ブーストなら元の投稿）。探していなければnil。
    public func known(_ status: Status) -> Status? {
        status.displayed.uri.flatMap { statuses[$0] }
    }

    /// そのアカウントのサーバーで、`status`（ブーストなら元の投稿）をURIで探す。見つけたらキャッシュする。
    /// URIが同じ投稿だけを使う。検索はURIに近いほかの投稿を返すことがあり、違う投稿を操作しないため。
    /// 前に見つけた投稿を探せなかったときは、キャッシュした投稿を返す。
    public func lookup(_ status: Status) async -> Lookup {
        guard let uri = status.displayed.uri else { return .notFound }
        let search: Task<Void, Never>
        if let running = searches[uri] {
            search = running
        } else {
            let revision = revisions[uri, default: 0]
            guard let started = tasks.run(.action, { [weak self] in await self?.search(uri, since: revision) }) else {
                return .failed(RemovedAccount(handle: credential.handle))
            }
            search = started
            searches[uri] = started
        }
        await search.value
        if searches[uri] == search {
            searches[uri] = nil
        }
        if let found = statuses[uri] { return .found(found) }
        // ログアウトで止めた検索は、見つからなかったのとは分ける。
        if tasks.isClosed { return .failed(RemovedAccount(handle: credential.handle)) }
        if let failure = failures[uri] { return .failed(failure) }
        return .notFound
    }

    private func search(_ uri: String, since revision: Int) async {
        do {
            let results = try await operations.search(uri)
            failures[uri] = nil
            // 探している間に操作したら、探す前の状態の結果で、操作の結果を戻さない。
            guard revisions[uri, default: 0] == revision else { return }
            // 前に見つけた投稿も、見つからなければ、消されたり見られなくなったりしたので忘れる。
            statuses[uri] = results.map(\.displayed).first { $0.uri == uri }
        } catch {
            failures[uri] = error
        }
    }

    /// 前に見つけた`status`を探し直し、見つかった投稿でメニューに出る人の関係も再読み込みする。「別のアカウントで」を出したメニューを開くときに呼び、次に開いたときから使う。
    /// メニューを出したウィンドウを閉じても、探し終えるまで続ける。見つけた投稿は、ほかのウィンドウのメニューでも使うため。
    /// - Parameters:
    ///   - people: 投稿のほかにメニューに出る人（ブーストした人、通知した人）。まだ見つけていない人を探す。
    ///   - relationIDs: 見つかった投稿で、関係の項目を出す人のID。組んだメニューの`otherAccountRelationIDs`を渡す。
    func startRefreshing(_ status: Status, people: [Account], relationIDs: @escaping @MainActor (_ found: Status, OtherAccount) -> [String]) {
        tasks.run(.action) { [weak self] in await self?.refresh(status, people: people, relationIDs: relationIDs) }
    }

    func refresh(_ status: Status, people: [Account], relationIDs: @MainActor (_ found: Status, OtherAccount) -> [String]) async {
        async let lookedUp = lookup(status)
        await resolve(people)
        guard case .found(let found) = await lookedUp else { return }
        reloadRelations(relationIDs(found, self))
    }

    /// キャッシュしている、そのサーバーで見つけた`account`と同じ人。プロフィールのURLで探す。まだ探していないか、見つからなければnil。
    public func person(_ account: Account) -> Account? {
        account.url.flatMap(person(at:))
    }

    /// キャッシュしている、そのサーバーで見つけた、プロフィールのURLが`url`の人。まだ探していないか、見つからなければnil。
    public func person(at url: URL) -> Account? {
        person(.profileURL(url))
    }

    /// キャッシュしている、そのサーバーで`lookup`で見つけた人。まだ探していないか、見つからなければnil。
    public func person(_ lookup: AccountLookup) -> Account? {
        people[lookup.normalized]
    }

    /// そのアカウントで人を探した結果。
    public enum PersonLookup: Sendable {
        /// そのサーバーでの、その人。
        case found(Account)
        /// 探せたが、そのサーバーでは見つからない。
        case notFound
        /// 探せなかった。
        case failed(any Error)
    }

    /// そのアカウントのサーバーで、プロフィールのURLが`url`の人を探す。見つけた人はキャッシュし、キャッシュにあればそのまま返す。
    /// ユーザーのメニューの「別のアカウントで」で使う。
    public func lookUpPerson(at url: URL) async -> PersonLookup {
        await lookUpPerson(.profileURL(url))
    }

    /// そのアカウントのサーバーで、`lookup`の人を探す。ハンドルで探すときは、書かれたハンドルと同じ人だけを使う。見つけた人はキャッシュし、キャッシュにあればそのまま返す。
    public func lookUpPerson(_ lookup: AccountLookup) async -> PersonLookup {
        let lookup = lookup.normalized
        await resolve(lookups: [lookup])
        if let found = people[lookup] { return .found(found) }
        if tasks.isClosed { return .failed(RemovedAccount(handle: credential.handle)) }
        if let failure = peopleFailures[lookup] { return .failed(failure) }
        return .notFound
    }

    /// `account`を、まだそのサーバーで探していないか。探せなかった人も含む。見つからなかった人は含まない。
    public func needsResolving(_ account: Account) -> Bool {
        guard let url = account.url else { return false }
        return people[.profileURL(url)] == nil && !peopleNotFound.contains(.profileURL(url))
    }

    /// `accounts`のうちまだ見つけていない人を、そのサーバーでプロフィールのURLで探してキャッシュする。
    /// 人のIDはサーバーごとに違い、見つけた投稿には投稿者とメンション以外の人のIDが含まれていないため。
    /// URLが同じ人だけを使う。違う人を操作しないため。見つからない、探せない人は、次に呼ばれたときに探し直す。
    public func resolve(_ accounts: [Account]) async {
        await resolve(lookups: Set(accounts.compactMap(\.url).map(AccountLookup.profileURL)))
    }

    private func resolve(lookups: Set<AccountLookup>) async {
        let lookups = lookups.filter { people[$0] == nil }
        let searches = lookups.compactMap { lookup -> Task<Void, Never>? in
            if let running = peopleSearches[lookup] { return running }
            // 始めた検索は、このあとの代入を終えてから走るので、走り終えたときに自分で除ける。
            let started = tasks.run(.action) { [weak self, operations] in
                defer { self?.peopleSearches[lookup] = nil }
                let resolved: Account?
                do {
                    resolved = switch lookup {
                    case .profileURL(let url): try await operations.resolveAccount(url)
                    case .acct(let handle): try await operations.resolveHandle(handle)
                    }
                } catch {
                    // 探せなかったときは、見つからなかったとは決めずに、次に開いたメニューでも待って探す。
                    self?.peopleFailures[lookup] = error
                    return
                }
                guard let self else { return }
                peopleFailures[lookup] = nil
                if let resolved, await isRequested(resolved, by: lookup) {
                    people[lookup] = resolved
                    peopleNotFound.remove(lookup)
                } else {
                    peopleNotFound.insert(lookup)
                }
            }
            peopleSearches[lookup] = started
            return started
        }
        for running in searches {
            await running.value
        }
    }

    private func isRequested(_ found: Account, by lookup: AccountLookup) async -> Bool {
        switch lookup {
        case .profileURL(let url): found.url == url
        // サーバーのドメインを読めず、書かれた人か確かめられなければ、別の人かもしれないので使わない。
        case .acct(let handle): (try? await handles.matches(found.acct, handle)) == true
        }
    }

    private func loadDomain() async throws -> String {
        let loaded = try await operations.accountDomain()
        domain = loaded
        return loaded
    }

    /// そのアカウントと`ids`の人の関係を、まとめて1回で再読み込みする。
    public func reloadRelations(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        relationships.reload(ids, purpose: .action)
    }

    /// そのアカウントとしてのユーザーのメニューの、関係の項目を組むもの。
    /// 関係の項目のほか（メンション、コピー、メモ、通報、リストに追加）は、組む並びから除くので呼ばれない。選択した変更は、メニューの命令として返す。
    public var userActions: UserMenuActions {
        UserMenuActions(
            mention: { _ in },
            copy: { _, _, _ in },
            localServer: credential.server,
            resolveTarget: { target in
                // 見つけた投稿の人だけを出すので、IDは分かっている。
                guard case .account(let id, let acct) = target else { throw CancellationError() }
                return UserIdentity(id: id, acct: acct)
            },
            loadRelation: { [weak self] _, identity in
                guard let self, let relationship = try await relationships.relationship(identity.id) else { return nil }
                return UserRelation(accountID: identity.id, acct: identity.acct, relationship: relationship)
            },
            knownRelation: { [weak self] target in
                guard let self else { return nil }
                return relationships.known(target, myID: credential.accountID)
            },
            reloadRelations: { [weak self] ids in
                self?.relationships.reload(ids, purpose: .action)
            },
            changeRelation: { _, _ in },
            editNote: { _ in },
            report: { _, _, _ in },
            addToList: { _ in },
            editDisplay: { _ in },
            accounts: accounts
        )
    }

    /// そのアカウントとしてのハッシュタグのメニューを組むもの。選択した変更は、メニューの命令として返すので、ここでは受け取らない。
    var hashtagActions: HashtagMenuActions {
        hashtags.menuActions { _, _ in }
    }

    /// そのアカウントとして読む人。`UserMenuActions`が求めるので持つが、アバターは今のアカウントで探すため使わない。
    private lazy var accounts = AccountCache { _ in [] }

    /// そのアカウントから見た投稿`status`の状態を反転する。同じ操作の結果を待っている間は何もせずfalseを返す。
    @discardableResult
    func toggle(_ action: StatusInteractions.Action, on status: Status, reblogVisibility: ReblogVisibility = .accountDefault) async throws -> Bool {
        try await interactions.toggle(action, on: status, reblogVisibility: reblogVisibility)
    }

    /// そのアカウントとして、`status`に`emoji`でリアクションする。すでに付けている絵文字なら、付けたままにする（docs/emoji-reaction.md）。
    /// - Returns: 送ったか。同じ操作の結果を待っている間はfalse。
    func react(with emoji: ReactionEmoji, on status: Status) async throws -> Bool {
        try await interactions.set(.emojiReaction(emoji), to: true, on: status)
    }

    /// そのアカウントの投稿`status`を削除し、キャッシュした投稿からも除く。
    func delete(_ status: Status) async throws {
        try await operations.deleteStatus(status.id)
        didDelete(status.id)
    }

    /// そのアカウントの投稿が消えたので、キャッシュした投稿から除く。削除して再投稿する元の投稿を投稿欄が消したときにも呼ぶ。
    /// 探している途中の検索の結果で、消えた投稿を戻さない。
    public func didDelete(_ id: Status.ID) {
        for (uri, known) in statuses where known.id == id {
            statuses[uri] = nil
            revisions[uri, default: 0] += 1
        }
    }

    /// そのアカウントで編集した投稿を、サーバーが返した編集のあとの投稿でキャッシュし直す。
    /// 次に開いたメニューの編集を、編集の前の添付で始めず、探している途中の検索の結果でも戻さない。
    public func didEdit(_ edited: Status) {
        update(edited.id) { _ in edited }
    }

    private func update(_ id: Status.ID, _ transform: (Status) -> Status) {
        for (uri, status) in statuses where status.id == id {
            statuses[uri] = transform(status)
            revisions[uri, default: 0] += 1
        }
    }
}

// MARK: - メニュー

extension OtherAccount {
    /// 「別のアカウントで」のサブメニュー。ほかのアカウントが1つなら「@usernameで」を直に置き、2つ以上なら`title`の中にアカウントごとの`@username`のサブメニューを並べる。ほかのアカウントがなければnil。
    /// サーバー名は、ユーザーのメニューの見出しと同じくサブタイトルに出す。名前に`@username@server`をそのまま置くと、長いサーバー名で途中から折り返されて読みにくいため。
    /// アカウントの行には、そのアカウント自身のアバターを付ける。
    /// - Parameter children: そのアカウントとしての中身。
    static func accountsMenu<Command>(_ accounts: [OtherAccount], title: String, symbolName: String, children: (OtherAccount) -> [MenuNode<Command>]) -> MenuNode<Command>? {
        guard !accounts.isEmpty else { return nil }
        if accounts.count == 1, let account = accounts.first {
            let credential = account.credential
            return .submenu(String(localized: "@\(credential.username)で", bundle: .module), subtitle: credential.server, icon: .avatar(.otherAccount(account), fallbackSymbol: symbolName), children(account))
        }
        return .submenu(title, icon: .symbol(symbolName), accounts.map { account in
            let credential = account.credential
            return .submenu("@\(credential.username)", subtitle: credential.server, icon: .avatar(.otherAccount(account), fallbackSymbol: "person.crop.circle"), children(account))
        })
    }

    /// そのアカウントのサーバーで探せなかったことを、理由を添えて出す無効の行。
    /// メニューの行には理由の文字しか置けないので、ログアウトされていれば、ログインし直す項目を続けて置く。失敗の理由を出す部品と同じく、どこで失敗してもその場でログインし直せるようにするため。
    static func lookupFailureNodes<Command>(title: String, error: any Error, logIn: (RequestAccount) -> Command) -> [MenuNode<Command>] {
        let reason = ErrorPresentation(error)
        let logInNode = reason.loggedOutAccount.map { [MenuNode<Command>.action(String(localized: "ログインし直す", bundle: .module), icon: .symbol("person.crop.circle.badge.exclamationmark"), logIn($0))] } ?? []
        return [.action(title, subtitle: reason.text, nil)] + logInNode
    }
}

/// 「別のアカウントで」の、ほかのアカウントとしての人への操作。相手のIDと`acct`は、そのアカウントのサーバーのもの。
public enum OtherAccountUserAction: Sendable {
    /// 関係の変更。
    case relation(UserRelationChange, UserRelation)
    /// 自分にしか見えないメモのシートを開く。
    case note(UserRelation)
    /// 通報のシートを開く。添える投稿のIDも、そのアカウントのサーバーのもの。
    case report(accountID: String, acct: String, statusID: String?)
    /// そのアカウントのリストに入れるシートを開く。
    case addToList(accountID: String, acct: String)
    /// 投稿欄をそのアカウントに切り替えて、`@acct`を入れる。
    case mention(acct: String)

    /// そのアカウントとして組んだユーザーのメニューの命令を、ほかのアカウントとしての操作にする。ほかのアカウントでは行わない命令はnil。
    /// - Parameters:
    ///   - id: メニューを組んだ相手の、そのアカウントのサーバーでのID。
    ///   - acct: メニューを組んだ相手の、そのアカウントのサーバーから見た`acct`。
    init?(_ command: UserMenuCommand, id: String, acct: String) {
        switch command {
        case .changeRelation(let change, let relation): self = .relation(change, relation)
        case .editNote(let relation): self = .note(relation)
        case .report(let accountID, let acct, let statusID): self = .report(accountID: accountID, acct: acct, statusID: statusID)
        case .addToList: self = .addToList(accountID: id, acct: acct)
        case .mention: self = .mention(acct: acct)
        // 「別のアカウントで」の中には、どのアカウントでも同じ結果になる項目を組まない。
        case .url, .urlAfterFinding, .openProfile, .copy, .editDisplay, .excludeFromAutoTranslation, .otherAccount, .logIn, .customize: return nil
        }
    }
}
