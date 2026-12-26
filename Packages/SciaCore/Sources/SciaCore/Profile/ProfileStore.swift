import Foundation
public import Observation

/// プロフィール画面のタイムラインの切り替え。
public enum ProfileTab: String, CaseIterable, Sendable {
    case posts
    case media
}

/// プロフィール画面の「投稿」に、何を混ぜるか。
public struct ProfilePostsFilter: Sendable, Equatable {
    public var showsReplies: Bool
    public var showsBoosts: Bool

    public init(showsReplies: Bool, showsBoosts: Bool) {
        self.showsReplies = showsReplies
        self.showsBoosts = showsBoosts
    }

    /// 既定の絞り込み。これと違えば、絞り込みのボタンで分かるようにする。
    public static let standard = ProfilePostsFilter(showsReplies: false, showsBoosts: true)
}

/// フォローのボタンに出す状態。プロフィールのほかの場所（人のリストなど）にボタンを出すときも、`init(account:relationship:isMyself:relationshipFailed:)`で決める。
public enum FollowState: Equatable, Sendable {
    /// 自分のアカウント。ボタンを出さない。
    case myself
    /// 関係をまだ読んでいない。
    case unknown
    /// 関係を読めなかった。フォローのボタンの場所で、読めなかったことと再試行を示す。
    case loadFailed
    case notFollowing(locked: Bool)
    /// フォローの承認を待っている。
    case requested
    case following
    /// ブロックしている、またはされている。フォローできない。
    case blocked
    /// 別のアカウントへ引っ越していて、フォローもリクエストもしていない。Mastodonは引っ越したアカウントへのフォローを断るので、ボタンを出さない。
    /// 関係を読む前もこの状態にし、場所取りのボタンを出さない。
    case moved

    /// - Parameters:
    ///   - relationship: 相手との関係。読めていなければnil。
    ///   - isMyself: 自分のアカウントか。
    ///   - relationshipFailed: 関係を読めなかったか。前に読んだ関係があれば、そちらで決める。
    public init(account: Account, relationship: Relationship?, isMyself: Bool, relationshipFailed: Bool) {
        self = if isMyself {
            .myself
        } else if let relationship {
            if relationship.blocking || relationship.blockedBy {
                .blocked
            } else if relationship.following {
                .following
            } else if relationship.requested {
                .requested
            } else if account.moved != nil {
                .moved
            } else {
                .notFollowing(locked: account.locked)
            }
        } else if relationshipFailed {
            .loadFailed
        } else {
            account.moved == nil ? .unknown : .moved
        }
    }
}

/// プロフィールのヘッダーに出すもののうち、別々のAPIで読むもの。
enum ProfilePart: String, CaseIterable, Sendable {
    case account
    case relationship
    /// 固定された投稿。
    case pinned
    /// 注目のハッシュタグ。
    case featuredTags
    /// 紹介しているユーザー。
    case endorsements

    /// 横に並べる棚に出すもの。
    static let shelves: Set<ProfilePart> = [.pinned, .featuredTags, .endorsements]
}

/// プロフィール画面の状態。表示した時点で分かっているアカウントから始め、届いたものから差し替える。
/// 読み込みと変更は`ProfileModel`が行う。UIは、ヘッダーに出すものを読むだけにする。
@MainActor
@Observable
public final class ProfileStore {
    /// 通信の口。テストでは差し替える。
    struct API: Sendable {
        var account: @Sendable (String) async throws -> Account
        var statuses: @Sendable (String, AccountStatusFilter, TimelineQuery) async throws -> TimelinePage
        /// アカウントがプロフィールに載せているハッシュタグ。
        var featuredTags: @Sendable (String) async throws -> [FeaturedTag]
        /// アカウントがプロフィールで紹介している人の、最初のページ。
        var endorsements: @Sendable (String, Int) async throws -> AccountListPage

        init(
            account: @escaping @Sendable (String) async throws -> Account,
            statuses: @escaping @Sendable (String, AccountStatusFilter, TimelineQuery) async throws -> TimelinePage,
            featuredTags: @escaping @Sendable (String) async throws -> [FeaturedTag] = { _ in [] },
            endorsements: @escaping @Sendable (String, Int) async throws -> AccountListPage = { _, _ in AccountListPage(accounts: [], nextMaxID: nil) }
        ) {
            self.account = account
            self.statuses = statuses
            self.featuredTags = featuredTags
            self.endorsements = endorsements
        }

        init(client: MastodonClient) {
            self.init(
                account: { try await client.account($0) },
                statuses: { try await client.accountStatuses($0, filter: $1, query: $2) },
                featuredTags: { try await client.featuredTags(of: $0) },
                endorsements: { try await client.accounts(in: .endorsements(accountID: $0), maxID: nil, limit: $1) }
            )
        }
    }

    public private(set) var account: Account
    /// 相手との関係。読み込む前は、前に読んだ関係。ほかの画面で変えたものも、メニューを開いたときの再読み込みで分かったものも、`AccountRelationships`から届いて変わる。
    /// ドメインのブロックを変えて関係を忘れたときは、再読み込みできるまで前のものを残す。
    public private(set) var relationship: Relationship?
    /// 固定された投稿。ヘッダーの下に棚として並べる。フィルターで出さない投稿は除く。
    var pinned: [Status] {
        let now = now()
        return loadedPinned.filter { !filtering.verdict(for: $0, now: now).isHidden }
    }
    /// 読んだ固定された投稿。編集でフィルターに一致しなくなったら出せるよう、隠す投稿も持つ。
    private var loadedPinned: [Status] = []
    /// プロフィールに載せているハッシュタグ。サーバーが返した順。読めなければ空。
    private(set) var featuredTags: [FeaturedTag] = []
    /// プロフィールで紹介している人の、最初のページ。読めなければ空。
    private(set) var endorsements: [Account] = []
    /// 紹介している人に、最初のページより後の続きがある。
    private(set) var hasMoreEndorsements = false
    /// 読む棚。設定で隠した棚は読まない。
    private(set) var featuredShelves: FeaturedShelves
    /// 読み終えたもの。読めなかったものも含む。
    private var settledParts: Set<ProfilePart> = []
    /// 一度でも読めたもの。
    private var loadedParts: Set<ProfilePart> = []
    /// まだ一度も読めておらず、最後に読んだときに読めなかったもの。
    private(set) var failedParts: Set<ProfilePart> = []
    /// ヘッダーの棚（固定された投稿、注目のハッシュタグ、紹介している人）を読み終えた。読めなかったときも含み、読めなかったものを再読み込みしている間は含まない。
    /// 読まない棚は待たない。読んでいる途中で読まなくした棚も待たない。
    var isShelvesSettled: Bool {
        settledParts.isSuperset(of: ProfilePart.shelves.subtracting(featuredShelves.hiddenParts))
    }
    /// 読めなかった関係を再読み込みしている途中。
    public private(set) var isReloadingRelationship = false
    /// フォローのボタンで選択した変更（フォロー、フォローの解除、リクエストの取り消し）の応答を待っている途中。
    /// ユーザーのメニューなどで先に選択した同じ変更を待っているときは、ボタンを選択したあとだけtrueになる。
    public private(set) var isChangingFollow = false
    public private(set) var tab: ProfileTab
    public private(set) var postsFilter: ProfilePostsFilter
    /// 今のタイムライン。切り替えるたびに作り直す。
    @ObservationIgnored private(set) var timeline: TimelineStore

    /// それぞれを読み始めた回数。固定と解除を続けて選択したときのように読み込みが重なったら、遅れて届いた古い応答を捨てる。
    /// アカウントは、編集したものを反映したときも数える。保存した編集より前に頼んだ読み込みが遅れて届いても、古い内容で戻さない。
    private var loadCounts: [ProfilePart: Int] = [:]
    /// 削除した投稿のID。削除の前に読み始めた固定された投稿の応答で、戻さないようにする。
    private var deletedIDs: Set<Status.ID> = []
    /// 自分のプロフィールか。
    public let isMyself: Bool
    /// プロフィールのタイムラインに当てるサーバーのフィルター。
    public let filtering: StatusFiltering
    private let api: API
    private let pageSize: Int
    @ObservationIgnored private let relationships: AccountRelationships
    /// フィルターの期限と比べる今の日付。
    @ObservationIgnored private let now: @MainActor () -> Date

    /// - Parameter relationships: 相手との関係の読み込みと変更。ウィンドウのアカウントの`AccountSession.relationships`を渡す。
    init(
        account: Account,
        myAccountID: String?,
        tab: ProfileTab = .posts,
        postsFilter: ProfilePostsFilter = .standard,
        pageSize: Int = 40,
        relationships: AccountRelationships,
        featuredShelves: FeaturedShelves = FeaturedShelves(),
        now: @escaping @MainActor () -> Date = SystemTime.now,
        api: API
    ) {
        self.now = now
        self.featuredShelves = featuredShelves
        self.account = account
        isMyself = account.id == myAccountID
        self.relationships = relationships
        relationship = relationships[account.id]
        filtering = StatusFiltering(context: .account, myAccountID: myAccountID)
        self.tab = tab
        self.postsFilter = postsFilter
        self.pageSize = pageSize
        self.api = api
        timeline = Self.makeTimeline(accountID: account.id, filter: Self.statusFilter(tab: tab, postsFilter: postsFilter), filtering: filtering, pageSize: pageSize, api: api)
        relationships.addListener(owner: self) { [weak self] event in
            guard case .updated(let relationship) = event else { return }
            self?.relationshipDidUpdate(relationship)
        }
    }

    private func relationshipDidUpdate(_ updated: Relationship) {
        guard updated.id == account.id else { return }
        // 関係はメニューを開くたびに再読み込みするので、同じなら入れない。入れるとヘッダーを再描画する。
        if relationship != updated { relationship = updated }
        setFailed(.relationship, false)
    }

    public var followState: FollowState {
        FollowState(account: account, relationship: relationship, isMyself: isMyself, relationshipFailed: failedParts.contains(.relationship))
    }

    /// 読み始めたことを数え、応答が届いたときに一番新しい読み込みのものかを見分ける番号を返す。
    private func beginLoading(_ part: ProfilePart) -> Int {
        loadCounts[part, default: 0] += 1
        return loadCounts[part, default: 0]
    }

    /// `parts`を並行して読み、届いたものから差し替える。どれかが失敗しても、ほかの結果は反映する。読まない棚は、`parts`に入っていても読まない。
    /// - Returns: 失敗したものと、その理由。
    func loadProfile(_ parts: Set<ProfilePart> = Set(ProfilePart.allCases)) async -> [ProfilePart: any Error] {
        enum Loaded: Sendable {
            case account(Account)
            case relationship(Relationship?)
            case pinned([Status])
            case featuredTags([FeaturedTag])
            case endorsements(AccountListPage)
        }
        let id = account.id
        let api = api
        let relationships = relationships
        let pageSize = pageSize
        let started = ProfilePart.allCases
            .filter { parts.contains($0) && !featuredShelves.hiddenParts.contains($0) }
            .map { (part: $0, count: beginLoading($0)) }
        settledParts.subtract(failedParts.intersection(started.map(\.part)))
        return await withTaskGroup(of: (ProfilePart, Int, Result<Loaded, any Error>).self) { group -> [ProfilePart: any Error] in
            for (part, count) in started {
                group.addTask {
                    let result: Result<Loaded, any Error> = await Result {
                        switch part {
                        case .account: .account(try await api.account(id))
                        // 自分のプロフィールでも読む。自分に書いたメモが関係に入って返るため。
                        case .relationship: .relationship(try await relationships.reloadRelationship(of: id))
                        // 固定された投稿はタイムラインの補足なので、読めなかったものは並べない。読めなかったことはデコードの記録に残る。
                        case .pinned: .pinned(try await api.statuses(id, AccountStatusFilter(pinned: true), TimelineQuery(limit: pageSize)).statuses)
                        case .featuredTags: .featuredTags(try await api.featuredTags(id))
                        // 4.4より前のサーバーは、ほかの人の紹介している人を返さない。読めなかったものとして、棚を出さない。
                        case .endorsements: .endorsements(try await api.endorsements(id, Self.endorsementsPageSize))
                        }
                    }
                    return (part, count, result)
                }
            }
            var failures: [ProfilePart: any Error] = [:]
            for await (part, count, result) in group {
                // あとから読み始めた再読み込みがあれば、その結果に任せる。タイムラインを出すのは待たせない。
                settledParts.insert(part)
                if case .failure(let error) = result { failures[part] = error }
                guard count == loadCounts[part] else { continue }
                switch result {
                case .success(let loaded):
                    setFailed(part, false)
                    loadedParts.insert(part)
                    switch loaded {
                    case .account(let account):
                        self.account = account
                    case .relationship(let relationship):
                        didLoadRelationship(relationship)
                    case .pinned(let pinned):
                        loadedPinned = pinned.filter { !deletedIDs.contains($0.id) }
                    case .featuredTags(let tags):
                        featuredTags = tags
                    case .endorsements(let page):
                        endorsements = page.accounts
                        hasMoreEndorsements = page.nextMaxID != nil
                    }
                case .failure:
                    setFailed(part, !loadedParts.contains(part))
                }
            }
            return failures
        }
    }

    /// `isShelvesSettled`になるまで待つ。棚が後から現れてタイムラインを押し下げないよう、最初の並びはこれを待って出す。
    func waitForShelves() async {
        for await isSettled in Observations({ self.isShelvesSettled }) where isSettled { return }
    }

    /// 固定された投稿だけを再読み込みする。自分の投稿をプロフィールに固定したり外したりしたあとに呼ぶ。
    /// 固定した順にどう並ぶかはサーバーが決めるため、クライアント側で差し込まずに再読み込みする。
    /// どの投稿をどの順に並べるかだけを応答に合わせ、前から並べていた投稿はローカルのものを残す。待つ間に`updateStatus`で反映したお気に入りなどを、読み始めた時点の応答で戻さないため。
    /// あとから読み始めた再読み込みがあれば、この応答は捨てる。
    func reloadPinned() async throws {
        let count = beginLoading(.pinned)
        let pinned = try await api.statuses(account.id, AccountStatusFilter(pinned: true), TimelineQuery(limit: pageSize)).statuses
        guard count == loadCounts[.pinned] else { return }
        let current = Dictionary(loadedPinned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        loadedPinned = pinned.filter { !deletedIDs.contains($0.id) }.map { current[$0.id] ?? $0 }
        settledParts.insert(.pinned)
        setFailed(.pinned, false)
        loadedParts.insert(.pinned)
    }

    /// 読む棚を変える。読まなくした棚の中身は消さない。出すかどうかは、設定で決める。
    /// - Returns: 読むようにした棚。続けて`loadProfile(_:)`に渡して読む。
    func setFeaturedShelves(_ shelves: FeaturedShelves) -> Set<ProfilePart> {
        guard shelves != featuredShelves else { return [] }
        let added = shelves.parts.subtracting(featuredShelves.parts)
        featuredShelves = shelves
        return added
    }

    /// プロフィールのヘッダーの、注目のハッシュタグと紹介している人の棚のうち、読むもの。
    struct FeaturedShelves: Hashable, Sendable {
        var tags: Bool
        var endorsements: Bool

        init(tags: Bool = true, endorsements: Bool = true) {
            self.tags = tags
            self.endorsements = endorsements
        }

        var parts: Set<ProfilePart> {
            Set([tags ? ProfilePart.featuredTags : nil, endorsements ? .endorsements : nil].compactMap(\.self))
        }

        var hiddenParts: Set<ProfilePart> {
            Set([.featuredTags, .endorsements]).subtracting(parts)
        }
    }

    /// 紹介している人の棚に並べる数。続きは人のリストで読む。
    static let endorsementsPageSize = 40

    /// 読めなかった関係を再読み込みする。再読み込みしている途中なら何もしない。
    /// - Returns: 読めなければ、その理由。
    func reloadRelationship() async -> (any Error)? {
        guard !isReloadingRelationship else { return nil }
        isReloadingRelationship = true
        defer { isReloadingRelationship = false }
        return await loadProfile([.relationship])[.relationship]
    }

    /// 読めた関係は、読めたときに`AccountRelationships`から届いているので、ここでは入れない。入れると、そのあとに届いた変更を、読んだ時点の関係に戻すことがある。
    /// サーバーが返さなかったときだけは届かないので、前の関係をなくす。関係は分からないままなので、次に読めなかったら、そのことを出す。
    private func didLoadRelationship(_ loaded: Relationship?) {
        if loaded == nil, relationships[account.id] == nil {
            relationship = nil
            loadedParts.remove(.relationship)
        }
    }

    /// 変わったときだけ書き換える。同じ値でも書き換えると、`followState`を出しているヘッダーが再描画される。
    private func setFailed(_ part: ProfilePart, _ failed: Bool) {
        guard failedParts.contains(part) != failed else { return }
        if failed { failedParts.insert(part) } else { failedParts.remove(part) }
    }

    /// 読み込みをやめたときに呼ぶ。まだ読めていない関係は、読めなかったことにする。フォローのボタンの場所を、読み込む前のまま残さないため。読めている関係は、そのまま出る。
    func stopLoading() {
        setFailed(.relationship, true)
    }

    /// タイムラインを切り替え、新しいタイムラインを返す。同じなら作り直さずnilを返す。
    func select(_ tab: ProfileTab) -> TimelineStore? {
        guard tab != self.tab else { return nil }
        self.tab = tab
        return rebuildTimeline()
    }

    /// 「投稿」の絞り込みを変え、新しいタイムラインを返す。同じなら作り直さずnilを返す。
    func setPostsFilter(_ filter: ProfilePostsFilter) -> TimelineStore? {
        guard filter != postsFilter else { return nil }
        postsFilter = filter
        return tab == .posts ? rebuildTimeline() : nil
    }

    /// フォローしていなければフォローし、フォロー中かリクエスト中なら外す。外すときと取り消すときは、呼ぶ前に`Confirmation.relationChange`で確かめる。
    /// ボタンのない状態か、前に選択した変更の応答を待っている途中なら、何もせずfalseを返す。
    /// ユーザーのメニューなどで同じ変更を送っている途中なら、重ねて送らず、その応答が届くまで`isChangingFollow`をtrueに保ってからfalseを返す。すぐに戻すと、選択しても何も起きなかったように見えるため。その変更に失敗しても投げない。失敗は、先に選択した側が知らせる。
    /// 変わった関係は、開いているほかの画面にも伝わる。フォローのAPIは関係だけを返し、フォロワー数は古いままなので、`AccountRelationships.Event.followChanged`を受け取ったらアカウントを再読み込みする。
    @discardableResult
    func toggleFollow() async throws -> Bool {
        guard !isChangingFollow, let change = followState.toggleChange else { return false }
        isChangingFollow = true
        defer { isChangingFollow = false }
        switch try await relationships.send(change, to: account.id) {
        case .sent:
            return true
        case .alreadySending:
            await relationships.waitForResponse(to: change, sentTo: account.id)
            return false
        }
    }

    /// 編集して保存した自分のプロフィールを反映する。ほかのアカウントのものなら何もしない。
    func apply(edited account: Account) {
        guard account.id == self.account.id else { return }
        self.account = account
        _ = beginLoading(.account)
    }

    /// 固定された投稿と今のタイムラインの、IDが一致する投稿を書き換える。タイムラインのブーストは、中の元の投稿のIDでも一致させる。
    /// 固定できるのは本人の投稿だけで、ブーストは固定されないため、固定された投稿はIDだけで比べる。書き換えたものがあればtrue。
    @discardableResult
    func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) -> Bool {
        var changed = timeline.updateStatus(id, transform)
        loadedPinned = loadedPinned.map { status in
            let updated = TimelineStore.updating(id, in: status, transform)
            if updated != status { changed = true }
            return updated
        }
        return changed
    }

    /// 削除された投稿を、固定された投稿と今のタイムラインから除く。除いたものがあればtrue。
    @discardableResult
    func removeStatus(_ id: Status.ID) -> Bool {
        deletedIDs.insert(id)
        var changed = timeline.removeStatus(id)
        if loadedPinned.contains(where: { $0.id == id }) {
            loadedPinned.removeAll { $0.id == id }
            changed = true
        }
        return changed
    }

    private func rebuildTimeline() -> TimelineStore {
        timeline = Self.makeTimeline(accountID: account.id, filter: Self.statusFilter(tab: tab, postsFilter: postsFilter), filtering: filtering, pageSize: pageSize, api: api)
        return timeline
    }

    static func statusFilter(tab: ProfileTab, postsFilter: ProfilePostsFilter) -> AccountStatusFilter {
        switch tab {
        case .posts: AccountStatusFilter(excludesReplies: !postsFilter.showsReplies, excludesReblogs: !postsFilter.showsBoosts)
        case .media: AccountStatusFilter(onlyMedia: true)
        }
    }

    private static func makeTimeline(accountID: String, filter: AccountStatusFilter, filtering: StatusFiltering, pageSize: Int, api: API) -> TimelineStore {
        TimelineStore(pageSize: pageSize, filtering: filtering) { query in
            try await api.statuses(accountID, filter, query)
        }
    }
}

extension FollowState {
    public var buttonTitle: String? {
        switch self {
        case .myself: String(localized: "プロフィールを編集", bundle: .module, comment: "プロフィールのフォローのボタンの文言。ボタンを出さない状態ではnil。関係を読む前（`unknown`）は、届いたときに場所が動かないよう、フォローする前と同じ文言で場所を取る。")
        case .loadFailed, .blocked, .moved: nil
        case .unknown: String(localized: "フォローする", bundle: .module, comment: "プロフィールのフォローのボタンの文言。ボタンを出さない状態ではnil。関係を読む前（`unknown`）は、届いたときに場所が動かないよう、フォローする前と同じ文言で場所を取る。")
        case .notFollowing(let locked): locked ? String(localized: "フォローをリクエスト", bundle: .module, comment: "プロフィールのフォローのボタンの文言。ボタンを出さない状態ではnil。関係を読む前（`unknown`）は、届いたときに場所が動かないよう、フォローする前と同じ文言で場所を取る。") : String(localized: "フォローする", bundle: .module, comment: "プロフィールのフォローのボタンの文言。ボタンを出さない状態ではnil。関係を読む前（`unknown`）は、届いたときに場所が動かないよう、フォローする前と同じ文言で場所を取る。")
        case .requested: String(localized: "リクエスト中", bundle: .module, comment: "プロフィールのフォローのボタンの文言。ボタンを出さない状態ではnil。関係を読む前（`unknown`）は、届いたときに場所が動かないよう、フォローする前と同じ文言で場所を取る。")
        case .following: String(localized: "フォロー中", bundle: .module, comment: "プロフィールのフォローのボタンの文言。ボタンを出さない状態ではnil。関係を読む前（`unknown`）は、届いたときに場所が動かないよう、フォローする前と同じ文言で場所を取る。")
        }
    }
}
