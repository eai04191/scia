import Foundation
public import Observation

/// 自分のプロフィールの編集画面の状態。元の値を読み、編集を受け、保存する。
@MainActor
@Observable
public final class ProfileEditor {
    /// 通信インターフェース。テストとカタログでは差し替える。
    public struct API: Sendable {
        public var source: @Sendable () async throws -> ProfileSource
        public var save: @Sendable (ProfileDraft) async throws -> ProfileSource
        /// 自分の注目のハッシュタグ。
        public var featuredTags: @Sendable () async throws -> [FeaturedTag]
        public var featureTag: @Sendable (String) async throws -> FeaturedTag
        /// `FeaturedTag`のIDで外す。
        public var unfeatureTag: @Sendable (String) async throws -> Void
        /// 自分が紹介しているアカウント。最後まで読んだもの。
        public var endorsements: @Sendable () async throws -> [Account]
        /// 紹介し、変わったあとの相手との関係を返す。
        public var endorse: @Sendable (String) async throws -> Relationship
        /// 紹介から外し、変わったあとの相手との関係を返す。
        public var unendorse: @Sendable (String) async throws -> Relationship

        public init(
            source: @escaping @Sendable () async throws -> ProfileSource,
            save: @escaping @Sendable (ProfileDraft) async throws -> ProfileSource,
            featuredTags: @escaping @Sendable () async throws -> [FeaturedTag] = { [] },
            featureTag: @escaping @Sendable (String) async throws -> FeaturedTag = { _ in throw CancellationError() },
            unfeatureTag: @escaping @Sendable (String) async throws -> Void = { _ in throw CancellationError() },
            endorsements: @escaping @Sendable () async throws -> [Account] = { [] },
            endorse: @escaping @Sendable (String) async throws -> Relationship = { _ in throw CancellationError() },
            unendorse: @escaping @Sendable (String) async throws -> Relationship = { _ in throw CancellationError() }
        ) {
            self.source = source
            self.save = save
            self.featuredTags = featuredTags
            self.featureTag = featureTag
            self.unfeatureTag = unfeatureTag
            self.endorsements = endorsements
            self.endorse = endorse
            self.unendorse = unendorse
        }

        public init(client: MastodonClient) {
            self.init(
                source: { try await client.profileSource() },
                save: { try await client.updateProfile($0) },
                featuredTags: { try await client.featuredTags() },
                featureTag: { try await client.featureTag($0) },
                unfeatureTag: { try await client.unfeatureTag($0) },
                endorsements: { try await client.endorsements() },
                endorse: { try await client.endorse($0) },
                unendorse: { try await client.unendorse($0) }
            )
        }
    }

    /// 注目のハッシュタグと紹介しているユーザーのセクションの、元の値の読み込み。読めるまで、そのセクションは変更できない。
    public enum SectionSource<Value> {
        case loading
        case loaded(Value)
        case failed(any Error)

        public var value: Value? {
            if case .loaded(let value) = self { value } else { nil }
        }
    }

    /// 元の値の読み込み。
    public enum Source {
        case loading
        case loaded(ProfileSource)
        case failed(any Error)
    }

    public private(set) var source: Source = .loading
    /// 読み込むまでは空のまま。読み込んだら、元の値から始める。
    public var draft: ProfileDraft?
    public private(set) var isSaving = false
    /// 自分の注目のハッシュタグの元の値。保存で送れたものは、そのつど取り込む。
    public private(set) var featuredTagsSource: SectionSource<[FeaturedTag]> = .loading
    /// 編集中の注目のハッシュタグの名前。`#`を除く。読み込むまでは空。
    public private(set) var featuredTagNames: [String] = []
    /// 自分が紹介しているアカウントの元の値。保存で送れたものは、そのつど取り込む。
    public private(set) var endorsementsSource: SectionSource<[Account]> = .loading
    /// 編集中の紹介しているアカウント。読み込むまでは空。
    public private(set) var endorsedAccounts: [Account] = []
    /// 保存で、注目のハッシュタグか紹介しているアカウントを1つでも送れたときに呼ぶ。途中で送れなくなったときも呼ぶ。
    /// 開いている自分のプロフィールの棚と、キャッシュしている自分のタグを再読み込みするのに使う。`init(session:)`で作れば、`AccountSession.hashtags`に伝わる。
    @ObservationIgnored public var onFeaturedChange: (@MainActor () -> Void)?
    /// 保存で、紹介するか外すのを1人送れるたびに、変わったあとの相手との関係で呼ぶ。
    /// ユーザーのメニューの項目が、キャッシュした前の関係で組まれないようにするのに使う。`init(session:)`で作れば、`AccountSession.relationships`に伝わる。
    @ObservationIgnored public var onRelationshipChange: (@MainActor (Relationship) -> Void)?
    /// 保存で、プロフィールの項目を送れたときに呼ぶ。サーバーにはもう保存されているので、そのあとに注目のハッシュタグや紹介しているアカウントを送れなくても呼ぶ。
    /// 開いている自分のプロフィールには、`init(session:)`で作れば自分で反映するので、UIがキャッシュしている自分のアカウントを替えるのに使う。
    @ObservationIgnored public var onProfileSaved: (@MainActor (ProfileSource) -> Void)?
    /// 保存した自分のプロフィールを、開いている画面に反映する。UIが`onProfileSaved`を入れても外れないよう、別に持つ。
    @ObservationIgnored private var showSavedAccount: ((Account) -> Void)?
    /// 上限。サーバーの設定を読めなければ、4.6.0より前のMastodonの値のまま使う。超えた分はサーバーが422で拒む。
    public var limits: ProfileLimits
    public var charactersReservedPerURL: Int
    private let api: API

    public init(limits: ProfileLimits = .beforeMastodon46, charactersReservedPerURL: Int = 23, api: API) {
        self.limits = limits
        self.charactersReservedPerURL = charactersReservedPerURL
        self.api = api
    }

    /// `session`のアカウントのプロフィールの編集。変えた注目のハッシュタグと紹介しているユーザーは`session`の`hashtags`と`relationships`に、保存したプロフィールは開いている自分のプロフィール（`ProfileModel`）に伝わる。
    public convenience init(session: AccountSession) {
        self.init(api: API(client: session.client))
        onFeaturedChange = { [hashtags = session.hashtags] in hashtags.featuredDidChange() }
        onRelationshipChange = { [relationships = session.relationships] in relationships.receive($0) }
        showSavedAccount = { [statuses = session.statuses] in statuses.accountWasEdited($0) }
    }

    /// プロフィールの項目と、注目のハッシュタグと、紹介しているアカウントを並べて読む。どれかが読めなくても、ほかは編集できる。
    public func loadAll() async {
        async let profile: Void = load()
        async let tags: Void = loadFeaturedTags()
        async let endorsements: Void = loadEndorsements()
        _ = await (profile, tags, endorsements)
    }

    /// 注目のハッシュタグの元の値を読む。読めていれば読まない。読めたら、編集中の名前を元の値から始める。
    public func loadFeaturedTags() async {
        if case .loaded = featuredTagsSource { return }
        featuredTagsSource = .loading
        do {
            let tags = try await api.featuredTags()
            featuredTagsSource = .loaded(tags)
            featuredTagNames = tags.map(\.name)
        } catch {
            featuredTagsSource = .failed(error)
        }
    }

    /// 紹介しているアカウントの元の値を読む。読めていれば読まない。読めたら、編集中の並びを元の値から始める。
    public func loadEndorsements() async {
        if case .loaded = endorsementsSource { return }
        endorsementsSource = .loading
        do {
            let accounts = try await api.endorsements()
            endorsementsSource = .loaded(accounts)
            endorsedAccounts = accounts
        } catch {
            endorsementsSource = .failed(error)
        }
    }

    /// 注目のハッシュタグを足す。前の`#`と空白を除き、空の名前と、サーバーと同じ決まりでそろえた名前が同じタグは足さない。足したらtrue。
    @discardableResult
    public func addFeaturedTag(_ raw: String) -> Bool {
        guard featuredTagsSource.value != nil else { return false }
        let name = Self.featuredTagName(raw)
        let normalized = Hashtag.normalizedName(name)
        guard !name.isEmpty, !featuredTagNames.contains(where: { Hashtag.normalizedName($0) == normalized }) else { return false }
        featuredTagNames.append(name)
        return true
    }

    public func removeFeaturedTag(at index: Int) {
        guard featuredTagNames.indices.contains(index) else { return }
        featuredTagNames.remove(at: index)
    }

    /// 紹介するアカウントを足す。すでにあれば足さない。足したらtrue。
    @discardableResult
    public func addEndorsement(_ account: Account) -> Bool {
        guard endorsementsSource.value != nil, !endorsedAccounts.contains(where: { $0.id == account.id }) else { return false }
        endorsedAccounts.append(account)
        return true
    }

    public func removeEndorsement(at index: Int) {
        guard endorsedAccounts.indices.contains(index) else { return }
        endorsedAccounts.remove(at: index)
    }

    /// 入力した語から、サーバーに送るタグの名前を作る。補完で選んでも、打って確定しても、前に`#`が付くことがあるため除く。
    static func featuredTagName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix("#") || name.hasPrefix("＃") {
            name.removeFirst()
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 注目のハッシュタグを、元の値から変えた。サーバーに並べ替えのAPIがないので、並びは比べない。
    public var featuredTagsChanged: Bool {
        guard let original = featuredTagsSource.value else { return false }
        return Set(original.map { Hashtag.normalizedName($0.name) }) != Set(featuredTagNames.map(Hashtag.normalizedName))
    }

    /// 紹介しているアカウントを、元の値から変えた。並びは比べない。
    public var endorsementsChanged: Bool {
        guard let original = endorsementsSource.value else { return false }
        return Set(original.map(\.id)) != Set(endorsedAccounts.map(\.id))
    }

    /// 注目のハッシュタグがサーバーの上限を超えている。上限が分からなければ止めない。
    public var hasTooManyFeaturedTags: Bool {
        guard let limit = limits.featuredTags else { return false }
        return featuredTagNames.count > limit
    }

    /// 元の値を読む。読み込み中なら何もしない。再読み込みしたときも、書きかけの下書きは残す。
    public func load() async {
        if case .loaded = source, draft != nil { return }
        source = .loading
        do {
            let loaded = try await api.source()
            source = .loaded(loaded)
            if draft == nil {
                draft = ProfileDraft(source: loaded)
            }
        } catch {
            source = .failed(error)
        }
    }

    /// 走っている保存で、注目のハッシュタグか紹介しているユーザーを1件でも送れた。
    private var changedFeaturedWhileSaving = false

    public var hasChanges: Bool {
        profileChanged || featuredTagsChanged || endorsementsChanged
    }

    private var profileChanged: Bool {
        guard case .loaded(let loaded) = source, let draft else { return false }
        return draft.hasChanges(from: loaded)
    }

    public var problems: [ProfileDraftProblem] {
        draft?.problems(limits: limits, charactersReservedPerURL: charactersReservedPerURL) ?? []
    }

    public var canSave: Bool {
        hasChanges && problems.isEmpty && !hasTooManyFeaturedTags && !isSaving
    }

    /// 保存し、保存したあとのプロフィールを返す。決まりはdocs/profile.mdの「注目のハッシュタグと紹介しているユーザーの編集」にある。
    /// プロフィールの項目、注目のハッシュタグ、紹介しているユーザーは、互いによらないので並行に送る。応答の遅いサーバーで、待つ時間が足し合わさらないようにするため。
    /// 送れないものがあっても、ほかは送り終えてから投げる。送れた分は元の値に取り込み、再送するときは残りだけを送る。書きかけの下書きは残す。
    public func save() async throws -> ProfileSource {
        guard case .loaded(let original) = source, let draft, !isSaving else { throw CancellationError() }
        isSaving = true
        changedFeaturedWhileSaving = false
        defer {
            isSaving = false
            if changedFeaturedWhileSaving { onFeaturedChange?() }
        }
        let savesTags = featuredTagsChanged
        let savesEndorsements = endorsementsChanged
        async let profile = Result { try await saveProfile(draft, from: original) }
        async let tags = Result { if savesTags { try await saveFeaturedTags() } }
        async let endorsements = Result { if savesEndorsements { try await saveEndorsements() } }
        let (savedProfile, savedTags, savedEndorsements) = await (profile, tags, endorsements)
        let saved = try savedProfile.get()
        try savedTags.get()
        try savedEndorsements.get()
        return saved
    }

    private func saveProfile(_ draft: ProfileDraft, from original: ProfileSource) async throws -> ProfileSource {
        guard draft.hasChanges(from: original) else { return original }
        let saved = try await api.save(draft)
        source = .loaded(saved)
        self.draft = ProfileDraft(source: saved)
        showSavedAccount?(saved.account)
        onProfileSaved?(saved)
        return saved
    }

    /// 送る前に今の注目のハッシュタグを再読み込みし、それと比べて外すものと足すものを決める。同じタグを2度足すとサーバーが断り、
    /// 外したタグを2度外すと見つからないと返すので、前の保存が届いたのに応答を失ったときや、別の端末やwebで変えたときに、再送が断られ続けないようにするため。
    /// 上限まで載せているときに入れ替えられるよう、外し終えてから足す。外すもの同士、足すもの同士は並行に送る。
    private func saveFeaturedTags() async throws {
        var current = try await api.featuredTags()
        featuredTagsSource = .loaded(current)
        let wanted = Set(featuredTagNames.map(Hashtag.normalizedName))
        let removing = current.filter { !wanted.contains(Hashtag.normalizedName($0.name)) }
        let removed = await Self.sendAll(removing.map(\.id), api.unfeatureTag)
        for (tag, result) in zip(removing, removed) where result.isSuccess {
            current.removeAll { $0.id == tag.id }
            changedFeaturedWhileSaving = true
        }
        featuredTagsSource = .loaded(current)
        try Self.throwFirstFailure(of: removed)

        let adding = featuredTagNames.filter { current.first(named: $0) == nil }
        let added = await Self.sendAll(adding, api.featureTag)
        for case .success(let tag) in added {
            current.append(tag)
            changedFeaturedWhileSaving = true
        }
        featuredTagsSource = .loaded(current)
        try Self.throwFirstFailure(of: added)
    }

    /// 紹介は何度送っても同じ結果になるので、再読み込みせずに元の値と比べて送る。外すものと足すものは、互いによらないので並行に送る。
    private func saveEndorsements() async throws {
        guard var current = endorsementsSource.value else { return }
        let wanted = Set(endorsedAccounts.map(\.id))
        let removing = current.filter { !wanted.contains($0.id) }
        let adding = endorsedAccounts.filter { account in !current.contains { $0.id == account.id } }
        async let removal = Self.sendAll(removing.map(\.id), api.unendorse)
        async let addition = Self.sendAll(adding.map(\.id), api.endorse)
        let (removed, added) = await (removal, addition)
        for (account, result) in zip(removing, removed) where result.isSuccess {
            current.removeAll { $0.id == account.id }
        }
        for (account, result) in zip(adding, added) where result.isSuccess {
            current.append(account)
        }
        for case .success(let relationship) in removed + added {
            changedFeaturedWhileSaving = true
            onRelationshipChange?(relationship)
        }
        endorsementsSource = .loaded(current)
        try Self.throwFirstFailure(of: removed)
        try Self.throwFirstFailure(of: added)
    }

    /// `inputs`を並行に送り、結果を`inputs`の順に返す。送れないものがあっても、ほかは送り終える。
    nonisolated private static func sendAll<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        _ send: @escaping @Sendable (Input) async throws -> Output
    ) async -> [Result<Output, any Error>] {
        await withTaskGroup(of: (Int, Result<Output, any Error>).self) { group in
            for (index, input) in inputs.enumerated() {
                group.addTask { (index, await Result { try await send(input) }) }
            }
            var results: [Int: Result<Output, any Error>] = [:]
            for await (index, result) in group {
                results[index] = result
            }
            return inputs.indices.compactMap { results[$0] }
        }
    }

    nonisolated private static func throwFirstFailure<Output>(of results: [Result<Output, any Error>]) throws {
        for result in results {
            _ = try result.get()
        }
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { true } else { false }
    }
}
