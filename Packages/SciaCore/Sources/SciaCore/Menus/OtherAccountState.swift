import Foundation

/// `OtherAccount`が、1つのアクセストークンの間だけ持つもの。見つけた投稿と人、関係、ハッシュタグの状態、プロフィール、サーバーの機能の有無。
/// 走っている読み込みの結果は、始めたときのものに入れる。ログインし直したあとに、前のトークンで始めた読み込みの結果が届いても、使わない。
@MainActor
final class OtherAccountState {
    private let credential: Credential
    private let operations: OtherAccount.Operations
    private let tasks: TaskScope
    let hashtags: AccountHashtags
    /// URIごとの、そのアカウントから見た投稿。
    private var statuses: [String: Status] = [:]
    /// URIごとの、最後に探せなかった理由。探せたら消す。
    private var failures: [String: any Error] = [:]
    /// URIごとの、操作で投稿を変えた回数。探している間に操作で変わったら、探す前の状態の結果で上書きしないために使う。
    private var revisions: [String: Int] = [:]
    /// URIごとの、走っている検索。同じ投稿を探しているときは、再送せずに待つ。
    private var searches: [String: Task<Void, Never>] = [:]
    private(set) lazy var interactions: StatusInteractions = {
        let interactions = StatusInteractions(operations: operations.interactions) { [weak self] id, transform in
            self?.update(id, transform)
        }
        setEmojiReactionStyle(of: interactions)
        return interactions
    }()
    private(set) lazy var relationships = AccountRelationships(
        api: AccountRelationships.API(load: operations.relationships, send: operations.changeRelation),
        tasks: tasks.child(),
        closedReason: RemovedAccount(handle: credential.handle)
    ) { [weak self] id in
        self?.people.values.first { $0.id == id }?.acct
    }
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
    private(set) var profile: Account?
    private var hasLoadedProfile = false
    private var profileLoad: Task<Void, Never>?
    /// ログインし直す前に読めたプロフィール。
    private let previousProfile: Account?
    /// 読めるまでと読めなかったときは、ログインし直す前に読めたもの。それもなければMastodonと同じ。
    private(set) var capabilities: ServerCapabilities {
        didSet { setEmojiReactionStyle(of: interactions) }
    }
    private var capabilitiesState = CapabilitiesState.unknown
    private enum CapabilitiesState { case unknown, loading, loaded }
    private var capabilitiesLoad: Task<Void, Never>?

    /// - Parameter previous: ログインし直す前のもの。
    init(credential: Credential, operations: OtherAccount.Operations, hashtags: AccountHashtags, tasks: TaskScope, previous: OtherAccountState?) {
        self.credential = credential
        self.operations = operations
        self.hashtags = hashtags
        self.tasks = tasks
        previousProfile = previous.flatMap { $0.profile ?? $0.previousProfile }
        capabilities = previous?.capabilities ?? .mastodon
    }

    // MARK: - プロフィールとサーバーの機能

    func loadProfile() {
        guard !hasLoadedProfile, profileLoad == nil else { return }
        profileLoad = tasks.run(.display) { [weak self, operations] in
            let loaded = try? await operations.profile()
            guard let self else { return }
            hasLoadedProfile = loaded != nil
            // 読めなくても、前に出していたアバターを消さない。
            profile = loaded ?? previousProfile
            profileLoad = nil
        }
    }

    func loadedProfile() async -> Account? {
        loadProfile()
        await profileLoad?.value
        return profile
    }

    var isLoadingCapabilities: Bool { capabilitiesState == .loading }

    func loadCapabilities() {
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

    func loadedCapabilities() async throws -> ServerCapabilities {
        loadCapabilities()
        await capabilitiesLoad?.value
        if capabilitiesState == .loaded { return capabilities }
        let loaded = try await operations.capabilities()
        capabilities = loaded
        capabilitiesState = .loaded
        return loaded
    }

    private func setEmojiReactionStyle(of interactions: StatusInteractions) {
        if let style = capabilities.emojiReactions {
            interactions.emojiReactionStyle = style
        }
    }

    // MARK: - 投稿

    func known(_ status: Status) -> Status? {
        status.displayed.uri.flatMap { statuses[$0] }
    }

    func lookup(_ status: Status) async -> OtherAccount.Lookup {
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

    /// 消えた投稿を、キャッシュから除く。
    func didDelete(_ id: Status.ID) {
        for (uri, known) in statuses where known.id == id {
            statuses[uri] = nil
            revisions[uri, default: 0] += 1
        }
    }

    func update(_ id: Status.ID, _ transform: (Status) -> Status) {
        for (uri, status) in statuses where status.id == id {
            statuses[uri] = transform(status)
            revisions[uri, default: 0] += 1
        }
    }

    // MARK: - 人

    func person(_ lookup: AccountLookup) -> Account? {
        people[lookup.normalized]
    }

    func lookUpPerson(_ lookup: AccountLookup) async -> OtherAccount.PersonLookup {
        let lookup = lookup.normalized
        await resolve([lookup])
        if let found = people[lookup] { return .found(found) }
        if tasks.isClosed { return .failed(RemovedAccount(handle: credential.handle)) }
        if let failure = peopleFailures[lookup] { return .failed(failure) }
        return .notFound
    }

    /// まだ探していないか。探せなかった人も含む。見つからなかった人は含まない。
    func needsResolving(_ lookup: AccountLookup) -> Bool {
        people[lookup] == nil && !peopleNotFound.contains(lookup)
    }

    func resolve(_ lookups: Set<AccountLookup>) async {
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
}
