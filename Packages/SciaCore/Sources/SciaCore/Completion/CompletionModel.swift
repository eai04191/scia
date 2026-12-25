import Foundation
public import Observation
import os

/// 補完の候補1つ。
public enum CompletionCandidate: Hashable, Sendable, Identifiable {
    case account(Account)
    case hashtag(Hashtag)
    /// プロフィールに載せているタグか、最近使ったタグ。サーバーの検索結果と同じタグなら、こちらだけを出す。
    case ownHashtag(OwnHashtag)
    /// 返信先の人か、補完で選んだことのある人。サーバーの検索結果と同じ人なら、こちらだけを出す。
    case localAccount(LocalMention, LocalMentionSource)
    case emoji(ServerEmoji)
    /// ショートコードではなくエイリアスが語に合ったカスタム絵文字。なぜ出てきたかが分かるよう、合ったエイリアスを行に出す。
    case aliasEmoji(ServerEmoji, alias: String)
    case standardEmoji(StandardEmoji)

    public var id: String {
        switch self {
        case .account(let account): "account:\(account.id)"
        case .localAccount(let mention, _): "account:\(mention.id)"
        // サーバーが同じタグとして扱う表記は、同じ候補とみなす。
        case .hashtag(let hashtag): "hashtag:\(Hashtag.normalizedName(hashtag.name))"
        case .ownHashtag(let hashtag): "hashtag:\(Hashtag.normalizedName(hashtag.name))"
        case .emoji(let emoji), .aliasEmoji(let emoji, _): "emoji:\(emoji.shortcode)"
        case .standardEmoji(let emoji): "standardEmoji:\(emoji.emoji)"
        }
    }

    /// 選んだときに本文へ入れる文字。メンションは自分のサーバーから見たacctで、リモートのアカウントなら`@user@domain`になる。
    public var completion: String {
        switch self {
        case .account(let account): "@\(account.acct)"
        case .localAccount(let mention, _): "@\(mention.acct)"
        case .hashtag(let hashtag): "#\(hashtag.name)"
        case .ownHashtag(let hashtag): "#\(hashtag.name)"
        case .emoji(let emoji), .aliasEmoji(let emoji, _): ":\(emoji.shortcode):"
        case .standardEmoji(let emoji): emoji.emoji
        }
    }

    /// 選んだときに、語と置き換えて本文へ入れるもの。Unicodeの絵文字は文字そのものなので、サーバーが読むための空白を足さない。
    public func insertion(replacing token: CompletionToken, in text: String) -> CompletionInsertion {
        guard case .standardEmoji(let emoji) = self else {
            return CompletionTokenizer.insertion(of: completion, replacing: token, in: text)
        }
        return CompletionInsertion(range: token.range, text: emoji.emoji, cursor: token.range.lowerBound + emoji.emoji.utf16.count)
    }
}

/// ローカルのメンション候補を、どこから出したか。
public enum LocalMentionSource: Hashable, Sendable {
    case reply
    case recent
}

/// カスタム絵文字とUnicodeの絵文字のリストから、打った語に合うものを選ぶ。
public enum EmojiCompletion {
    /// カスタム絵文字とUnicodeの絵文字を、合ったところの強さで混ぜて並べる。
    /// ショートコードと一致するカスタム絵文字、名前と一致するUnicodeの絵文字、語で始まるカスタム絵文字、言葉と一致するか名前か言葉が語で始まるUnicodeの絵文字、
    /// 語を含むカスタム絵文字、語を含むか単語をつなげたものと合うUnicodeの絵文字の順にする。
    /// カスタム絵文字の「語で始まる」と「語を含む」は、それぞれショートコードで合ったものの後に、エイリアスで合ったものを並べる。
    /// カスタム絵文字を全部先にすると、`cat1`、`cat2`のように語で始まるものが多いサーバーでは、🐈のような名前と一致する絵文字が候補の数から押し出されるため。
    /// 名前と一致するものより下は、カスタム絵文字を先にする。サーバーにしかない絵文字を探しに来ることが多いため。
    public static func candidates(matching query: String, custom: [ServerEmoji], standard groups: [StandardEmojiGroup], limit: Int) -> [CompletionCandidate] {
        let customQuery = query.precomposedStringWithCompatibilityMapping.lowercased()
        let customMatches = matches(matching: customQuery, in: custom)
        let exactCustom = customMatches.prefixed.filter { $0.shortcode.lowercased() == customQuery }
        let prefixedCustom = customMatches.prefixed.filter { $0.shortcode.lowercased() != customQuery }.map(CompletionCandidate.emoji)
            + customMatches.aliasPrefixed.map(CompletionCandidate.aliasEmoji)
        let containedCustom = customMatches.contained.map(CompletionCandidate.emoji) + customMatches.aliasContained.map(CompletionCandidate.aliasEmoji)
        let standard = StandardEmojiSearch.matches(matching: query, in: groups)
        let standardNamed = standard.filter { $0.kind == .nameExact }.map(\.emoji)
        let standardContained = standard.filter { $0.kind >= .contained }.map(\.emoji)
        let standardRest = standard.filter { $0.kind != .nameExact && $0.kind < .contained }.map(\.emoji)
        let ordered: [CompletionCandidate] = exactCustom.map(CompletionCandidate.emoji)
            + standardNamed.map(CompletionCandidate.standardEmoji)
            + prefixedCustom
            + standardRest.map(CompletionCandidate.standardEmoji)
            + containedCustom
            + standardContained.map(CompletionCandidate.standardEmoji)
        return Array(ordered.prefix(max(limit, 0)))
    }

    /// 大文字小文字を区別せず、ショートコードが語で始まるもの、エイリアスが語で始まるもの、ショートコードが語を含むもの、エイリアスが語を含むものの順に並べる。
    /// それぞれ短い順、同じ長さなら名前の順。ピッカーに出さない絵文字は除く。
    public static func candidates(matching query: String, in emojis: [ServerEmoji], limit: Int) -> [ServerEmoji] {
        let matches = matches(matching: query, in: emojis)
        return Array((matches.prefixed + matches.aliasPrefixed.map(\.0) + matches.contained + matches.aliasContained.map(\.0)).prefix(max(limit, 0)))
    }

    /// 語に合ったカスタム絵文字を、合ったところごとに分ける。ショートコードが合った絵文字は、エイリアスの方には入れない。
    /// エイリアスは、ひらがなとカタカナ、全角と半角も区別しない（`StandardEmojiSearch.normalize`）。エイリアスで合ったものには、合ったエイリアスを添える。
    private static func matches(matching query: String, in emojis: [ServerEmoji]) -> (prefixed: [ServerEmoji], aliasPrefixed: [(ServerEmoji, alias: String)], contained: [ServerEmoji], aliasContained: [(ServerEmoji, alias: String)]) {
        let query = query.lowercased()
        let aliasQuery = StandardEmojiSearch.normalize(query)
        var prefixed: [ServerEmoji] = []
        var aliasPrefixed: [(ServerEmoji, alias: String)] = []
        var contained: [ServerEmoji] = []
        var aliasContained: [(ServerEmoji, alias: String)] = []
        for emoji in emojis where emoji.visibleInPicker {
            let shortcode = emoji.shortcode.lowercased()
            if shortcode.hasPrefix(query) {
                prefixed.append(emoji)
            } else if shortcode.contains(query) {
                contained.append(emoji)
            } else if aliasQuery.isEmpty {
                continue
            } else if let index = emoji.normalizedAliases.firstIndex(where: { $0.hasPrefix(aliasQuery) }) {
                aliasPrefixed.append((emoji, emoji.aliases[index]))
            } else if let index = emoji.normalizedAliases.firstIndex(where: { $0.contains(aliasQuery) }) {
                aliasContained.append((emoji, emoji.aliases[index]))
            }
        }
        let order: (ServerEmoji, ServerEmoji) -> Bool = { lhs, rhs in
            lhs.shortcode.count != rhs.shortcode.count ? lhs.shortcode.count < rhs.shortcode.count : lhs.shortcode.lowercased() < rhs.shortcode.lowercased()
        }
        return (prefixed.sorted(by: order), aliasPrefixed.sorted { order($0.0, $1.0) }, contained.sorted(by: order), aliasContained.sorted { order($0.0, $1.0) })
    }
}

/// 入力欄の補完の状態。打った語から候補を探し、出すものを決める。
///
/// メンションとハッシュタグは、打つのが止まるまで少し待ってから問い合わせ、語が変わったら前の問い合わせを取り消す。
/// 取り消しが間に合わず届いた古い応答は捨てる。一度引いた語はキャッシュしておき、消して打ち直したときに問い合わせ直さない。
/// カスタム絵文字はリストをまとめて一度だけ取得し、ローカルで絞り込む。
/// ハッシュタグは、プロフィールに載せているタグと最近使ったタグも一度だけ取り、打った語に合うものを検索結果より上に出す。
/// 最近使ったタグは、投稿や編集で使ったタグ、最近の投稿のタグ、よく使うタグの順に並べる。投稿で使ったタグは、再読み込みせずに応答から足す。
/// メンションは、返信先の人と補完で選んだことのある人を、同じく検索結果より上に出す。
/// サーバーの検索は自分が使ったかを見ず、名前の短い順やサーバー全体の人気で並べるため、よく使うタグや人が候補から押し出されることがある。
/// 打った文字数がサーバーで探す文字数に届くまでは、問い合わせずにローカルの候補だけを出す。記号だけの時点から出せるようにするため。
/// 失敗しても、打つのは止めない。候補の場所で知らせ、選択すると問い合わせ直す。
@MainActor
@Observable
public final class CompletionModel {
    /// 候補を探すデータソース。テストでは差し替える。
    public struct Sources: Sendable {
        public var searchAccounts: @Sendable (String, Int) async throws -> [Account]
        public var searchHashtags: @Sendable (String, Int) async throws -> [Hashtag]
        public var customEmojis: @Sendable () async throws -> [ServerEmoji]
        public var featuredTags: @Sendable () async throws -> [FeaturedTag]
        public var recentTags: @Sendable () async throws -> [Hashtag]
        /// 自分の最近の投稿に付いていたタグ。新しい投稿のものから並ぶ。
        public var statusTags: @Sendable () async throws -> [Hashtag]
        /// アカウントをIDでまとめて読む。返信先でメンションされた人のように、アバターと表示名が手元にない人に使う。読めなかった人は返さない。
        public var accounts: @Sendable ([String]) async throws -> [Account]
        /// 端末かこの起動で前に読んで残しているカスタム絵文字のリスト。リストを残す場所がなければnil。`remembering(customEmojisIn:)`で渡す。
        public var cachedCustomEmojis: @MainActor @Sendable () -> CustomEmojiCache.Snapshot? = { nil }
        /// 自分の絵文字の個人セット。サーバーが対応していなければnil（docs/personal-emoji-set.md）。
        public var personalEmojiSet: @Sendable () async throws -> PersonalEmojiSet? = { nil }
        /// プロフィールに載せているタグの変化を伝えるもの。`sharingFeaturedTags(with:)`で渡す。
        var hashtags: AccountHashtags?

        public init(
            searchAccounts: @escaping @Sendable (String, Int) async throws -> [Account],
            searchHashtags: @escaping @Sendable (String, Int) async throws -> [Hashtag],
            customEmojis: @escaping @Sendable () async throws -> [ServerEmoji],
            featuredTags: @escaping @Sendable () async throws -> [FeaturedTag] = { [] },
            recentTags: @escaping @Sendable () async throws -> [Hashtag] = { [] },
            statusTags: @escaping @Sendable () async throws -> [Hashtag] = { [] },
            accounts: @escaping @Sendable ([String]) async throws -> [Account] = { _ in [] }
        ) {
            self.searchAccounts = searchAccounts
            self.searchHashtags = searchHashtags
            self.customEmojis = customEmojis
            self.featuredTags = featuredTags
            self.recentTags = recentTags
            self.statusTags = statusTags
            self.accounts = accounts
        }

        public init(client: MastodonClient) {
            self.init(
                searchAccounts: { try await client.searchAccountsForCompletion($0, limit: $1) },
                searchHashtags: { try await client.searchHashtagsForCompletion($0, limit: $1) },
                customEmojis: { try await client.customEmojis() },
                featuredTags: { try await client.featuredTags() },
                recentTags: { try await client.featuredTagSuggestions() },
                statusTags: { try await client.recentStatusTags(of: client.credential.accountID) },
                accounts: { try await client.accounts($0) }
            )
        }

        /// プロフィールに載せているタグを、ハッシュタグのメニューと同じものから読ませる。書いているアカウントのもの（`AccountSession.hashtags`か`SignedInAccount.hashtags`）を渡す。
        /// アプリのどこかで変えるか、メニューを開いたときの再読み込みで変わったと分かると、候補も変わる。渡さないと、外したタグが候補に残る。
        public func sharingFeaturedTags(with hashtags: AccountHashtags) -> Self {
            var sources = self
            sources.hashtags = hashtags
            sources.featuredTags = { try await hashtags.featuredForCompletion() }
            return sources
        }

        /// サーバーが対応していれば、個人セットを読ませる。
        /// - Parameter capabilities: そのサーバーの機能の有無を返すもの。読めなければ投げる。
        public func readingPersonalEmojiSet(with client: MastodonClient, capabilities: @escaping @Sendable () async throws -> ServerCapabilities) -> Self {
            var sources = self
            sources.personalEmojiSet = {
                guard try await capabilities().supportsPersonalEmojiSets else { return nil }
                return try await client.personalEmojiSet()
            }
            return sources
        }

        /// 補完を使わない画面とテストで使う。
        public static var unavailable: Sources {
            Sources(searchAccounts: { _, _ in [] }, searchHashtags: { _, _ in [] }, customEmojis: { [] })
        }
    }

    /// 好みで決まる値。チューニングから渡す。
    public struct Settings: Equatable, Sendable {
        /// 打つのが止まってから問い合わせるまでの時間。
        public var debounce: Duration
        /// 出す候補の数。
        public var limit: Int
        /// メンションとハッシュタグで、記号のあとに何文字打ったらサーバーで探すか。英数字以外は1文字を2文字と数える。
        /// 届くまではローカルの候補だけを出す。
        public var minimumSearchQueryLength: Int

        public init(debounce: Duration, limit: Int, minimumSearchQueryLength: Int = 1) {
            self.debounce = debounce
            self.limit = limit
            self.minimumSearchQueryLength = minimumSearchQueryLength
        }
    }

    /// 候補の場所に出すもの。
    public enum Content: Equatable, Sendable {
        case candidates([CompletionCandidate])
        /// まだ1つも候補がなく、探している。
        case loading
        /// 探したが、合うものがなかった。
        case empty
        /// 探せなかった。理由の文言を持つ。選択すると問い合わせ直す。
        case failed(ErrorPresentation)
        /// 検索は失敗したが、合う自分のタグは出せる。自分のタグの下に失敗を出す。
        case candidatesWithFailure([CompletionCandidate], ErrorPresentation)
    }

    /// 今の語。閉じていても持ち、語が変わったかを見分けるのに使う。
    public private(set) var token: CompletionToken?
    /// Escで閉じた。語が変わるまで出さない。
    public private(set) var isDismissed = false
    public private(set) var candidates: [CompletionCandidate] = []
    public private(set) var isLoading = false
    private var failure: ErrorPresentation?
    /// ハードウェアキーボードで選んでいる候補。
    private var storedSelectedIndex = 0
    /// 出す候補の中での位置。出さない候補を除いた数に収める。
    public var selectedIndex: Int {
        min(storedSelectedIndex, max(selectableCandidates.count - 1, 0))
    }
    public var settings: Settings
    /// 出さない候補。プロフィールの編集の追加の行で、すでに足したタグや人を候補から除くのに使う。
    @ObservationIgnored public var hidesCandidate: (CompletionCandidate) -> Bool = { _ in false }

    /// 出すもの。出さないならnil。
    public var content: Content? {
        guard let token, !isDismissed else { return nil }
        let candidates = candidates.filter { !hidesCandidate($0) }
        // 出さない候補しかなければ、「一致しない」と出さずに閉じておく。すでに足したものを打ったときに、ないように見せないため。
        // 失敗と読み込み中は、選択して再読み込みできるよう、候補の場所で知らせ続ける。
        if candidates.isEmpty, !self.candidates.isEmpty, failure == nil, !isLoading { return nil }
        // ローカルの候補だけを出す間は、合うものがなければ何も出さない。「一致しない」と出すと、記号を打つたびに候補のリストが出るため。
        // 日本語の文の`：`かもしれない語も、合うものがなければ、読み込み中や失敗も含めて何も出さない。文を書くたびに候補のリストが出るため。
        if !searchesServer(token) || token.mayBeProse, candidates.isEmpty { return nil }
        if let failure {
            return candidates.isEmpty ? .failed(failure) : .candidatesWithFailure(candidates, failure)
        }
        if !candidates.isEmpty { return .candidates(candidates) }
        return isLoading ? .loading : .empty
    }

    /// Tab・Returnで確定する候補。候補を出していなければnil。
    public var selectedCandidate: CompletionCandidate? {
        let candidates = selectableCandidates
        guard candidates.indices.contains(selectedIndex) else { return nil }
        return candidates[selectedIndex]
    }

    /// 選べる候補。出していなければ空。
    private var selectableCandidates: [CompletionCandidate] {
        switch content {
        case .candidates(let candidates), .candidatesWithFailure(let candidates, _): candidates
        case .loading, .empty, .failed, nil: []
        }
    }

    /// ハッシュタグの補完で、サーバーに頼む検索結果の数。並べ直してから候補の数で切るので、v2の検索の上限で頼む。
    /// https://docs.joinmastodon.org/methods/search/#v2
    public static let hashtagSearchLimit = 40

    @ObservationIgnored private var sources: Sources
    /// 探すサーバーを替えた回数。替える前に読み始めた絵文字や人の応答で、替えた先の候補を上書きしないため。
    @ObservationIgnored private var serverGeneration = 0
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var emojiTask: Task<Void, Never>?
    /// 候補に出す絵文字。読み終えるまではnil。絵文字のパレットも、このリストを並べる。
    /// 端末に残したリストを渡されたときは、再読み込みするまでそのリストを出す。
    public private(set) var emojis: [ServerEmoji]?
    /// `emojis`を、この起動のうちにサーバーから読んだか。端末に残したリストなら再読み込みする。
    @ObservationIgnored private var emojisAreFresh = false
    /// 最後に見た、残しているリストを消した回数（`CustomEmojiCache.Snapshot.generation`）。変わっていれば、設定のストレージで消したので、持っているリストも捨てて再読み込みする。
    @ObservationIgnored private var cachedEmojisGeneration: Int?
    /// 探すサーバーを替えた回数。絵文字のパレットが、開いた時点のリストを並べ続けるか、替えた先のリストに並べ直すかを決めるのに使う。
    public private(set) var emojiSourceGeneration = 0
    @ObservationIgnored private var personalEmojiSetTask: Task<Void, Never>?
    /// 絵文字のパレットに並べる個人セット。読み終えるまでと、サーバーが対応していないときはnil。再読み込みできなかったときは、前に読んだものを残す。
    public private(set) var personalEmojiSet: PersonalEmojiSet?
    /// 絵文字のリストを読めなかった理由の文言。パレットに出す。再読み込みを始めたらnilに戻す。
    public private(set) var emojiFailure: ErrorPresentation?
    /// プロフィールに載せているタグ、よく使うタグ、最近の投稿のタグ。読めるまではnilで、次に書き始めたときに再読み込みする。
    @ObservationIgnored private var featuredTags: [FeaturedTag]?
    @ObservationIgnored private var recentTags: [Hashtag]?
    @ObservationIgnored private var statusTags: [Hashtag]?
    /// 持っているプロフィールのタグと、よく使うタグが古い。次に書き始めたときに再読み込みし、読めるまでは持っているものを出す。
    @ObservationIgnored private var featuredTagsAreStale = false
    @ObservationIgnored private var recentTagsAreStale = false
    /// `sources.hashtags`から受け取る間だけ持つ。替えると、前のアカウントの変化は届かなくなる。
    @ObservationIgnored private var hashtagsListener: HashtagsListener?
    /// 起動してから投稿や編集で使ったタグ。新しく使ったものから並ぶ。投稿のたびに最近の投稿を再読み込みせずに済ませるため、応答のタグをここに足す。
    @ObservationIgnored private var usedTags: [Hashtag] = []
    @ObservationIgnored private var ownTagsTask: Task<Void, Never>?
    /// 自分のタグを読んでいる間はtrue。テストで、読み終えて候補に混ぜ直すまで待つ。
    var isLoadingOwnTags: Bool { ownTagsTask != nil }
    /// 始めた検索のうち、取り消されたものも含めて終えた数。テストで、取り消した検索が終わるまで待つ。
    @ObservationIgnored private(set) var finishedSearchCount = 0
    /// 補完に出すUnicodeの絵文字。端末で描けるものは設定の絵文字グリフで変わるので、候補を出すたびに読む。
    @ObservationIgnored public var standardEmojiGroups: () -> [StandardEmojiGroup] = { [] }
    /// 返信先の人。書いている途中で返信先が変わることがあるので、候補を出すたびに読む。返信でなければ空。
    @ObservationIgnored public var replyParticipants: () -> [LocalMention] = { [] }
    @ObservationIgnored private var recentMentions: RecentMentions?
    /// 返信先でメンションされた人のうち、読んだアカウント。
    @ObservationIgnored private var participantAccounts: [String: Account] = [:]
    /// 読み始めた人。失敗しても再読み込みしない。アバターと表示名がなくても、ハンドルで選べるため。
    @ObservationIgnored private var requestedParticipantIDs: Set<String> = []
    /// 返信先の人を読み始めた回数。テストで、再読み込みしていないことを確かめる。
    @ObservationIgnored private(set) var replyParticipantLoadCount = 0
    @ObservationIgnored private var cache: [SearchKey: [CompletionCandidate]] = [:]
    @ObservationIgnored private let logger = SciaLog.logger(category: "compose")
    /// キャッシュする語の数。超えたら全部忘れる。
    private static let cacheLimit = 64

    private struct SearchKey: Hashable {
        let kind: CompletionKind
        let query: String
        let limit: Int

        init(_ token: CompletionToken, limit: Int) {
            kind = token.kind
            // サーバーの検索は大文字小文字を区別しない。
            query = token.query.lowercased()
            self.limit = limit
        }
    }

    /// - Parameter recentMentions: 補完で選んだアカウントを保存する場所。なければ保存せず、出さない。
    /// カスタム絵文字のリストは、`sources`が残しているリスト（`Sources.cachedCustomEmojis`）があれば、それを持って始める。
    /// 絵文字のパレットを開いたときに読み込み中の段を挟まずに並べるため。
    public init(sources: Sources, settings: Settings, recentMentions: RecentMentions? = nil, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await SystemTime.clock.sleep(for: $0) }) {
        self.sources = sources
        self.settings = settings
        self.recentMentions = recentMentions
        self.sleep = sleep
        adoptCachedEmojis()
        listenToHashtags()
    }

    /// 本文が変わったら、カーソルの位置の語を渡す。語が変われば、閉じていても出し直す。
    /// 変換中の文字があるときは語がnilになり、閉じる。確定したら改めて語を取り出して出す。
    public func textDidChange(_ new: CompletionToken?) {
        guard let new else {
            clear()
            return
        }
        let previous = token
        token = new
        if let previous, previous.kind == new.kind, previous.query == new.query {
            return
        }
        isDismissed = false
        storedSelectedIndex = 0
        if previous?.kind != new.kind {
            candidates = []
        }
        load()
    }

    /// カーソルだけが動いたら、カーソルの位置の語を渡す。同じ語の中なら今のままにし、語の外へ出たら閉じる。
    /// 打たずにカーソルで語に入っただけでは出さない。
    ///
    /// UIKitは打った文字を入れたとき、本文が変わったコールバックより先にカーソルが動いたコールバックを送る。
    /// そのため語の中身は比べず、どこから始まる語かだけを見て、語が伸びたことは本文が変わったコールバックで扱う。
    /// ただし、日本語の文の`：`かもしれない語かどうかが変わったら閉じる。`:cat|です`からカーソルを後ろへ動かすと、語は`catです`になり、
    /// 出したままの`cat`の候補をReturnで確定すると、置き換える範囲はいまのカーソルで決め直すので「です」まで消すため。
    public func selectionDidChange(_ new: CompletionToken?) {
        guard let token else { return }
        guard let new, new.kind == token.kind, new.range.lowerBound == token.range.lowerBound, new.mayBeProse == token.mayBeProse else {
            clear()
            return
        }
    }

    /// Escで閉じる。語が変わるまで出さない。
    public func dismiss() {
        guard token != nil, !isDismissed else { return }
        isDismissed = true
    }

    /// 候補を選んで本文に入れたら呼ぶ。入れた後のカーソルは語の外なので閉じる。アカウントなら保存し、次からローカルの候補に出す。
    public func didComplete(_ candidate: CompletionCandidate? = nil) {
        switch candidate {
        case .account(let account): recentMentions?.record(LocalMention(account: account))
        case .localAccount(let mention, _): recentMentions?.record(mention)
        case .hashtag, .ownHashtag, .emoji, .aliasEmoji, .standardEmoji, nil: break
        }
        clear()
    }

    /// ハードウェアキーボードの↑↓で、選ぶ候補を移す。端では止める。
    public func moveSelection(by offset: Int) {
        let candidates = selectableCandidates
        guard !candidates.isEmpty else { return }
        storedSelectedIndex = min(max(selectedIndex + offset, 0), candidates.count - 1)
    }

    /// 失敗の表示を選択したら、問い合わせ直す。
    public func retry() {
        guard token != nil else { return }
        failure = nil
        load()
    }

    /// 書き始めたときに、絵文字のリストと自分のタグを先に読んでおく。打ったときに待たずに出せるようにするため。
    /// 絵文字のリストが読めなかったら、絵文字の語を打ったときに再読み込みする。
    /// 自分のタグは補助なので、読めなくても知らせず、次に書き始めたときに再読み込みする。
    public func prefetch() {
        loadEmojisIfNeeded()
        loadParticipantAccounts()
        loadOwnTags()
    }

    /// 投稿や編集の応答の投稿に付いていたタグを、最近使ったタグの先頭に足す。
    public func didUse(_ tags: [Tag]) {
        usedTags = Hashtag.unique(tags.map { Hashtag(name: $0.name, url: $0.url) } + usedTags)
    }

    private final class HashtagsListener {}

    private func listenToHashtags() {
        let listener = HashtagsListener()
        hashtagsListener = listener
        sources.hashtags?.addListener(owner: listener) { [weak self] event in
            switch event {
            case .featuredChanged: self?.featuredTagsDidChange()
            case .featuredLoaded(let tags): self?.receiveFeaturedTags(tags)
            case .changed, .followedLoaded: break
            }
        }
    }

    /// プロフィールに載せるタグを変えたら、次に書き始めたときに再読み込みする。書いている途中に候補から消さないよう、読めるまでは持っているものを出す。
    /// よく使うタグも再読み込みするのは、サーバーがプロフィールに載せているタグを除いて返すため。
    /// 最近の投稿のタグと投稿で使ったタグは、プロフィールのタグに左右されないので再読み込みしない。
    private func featuredTagsDidChange() {
        featuredTagsAreStale = true
        recentTagsAreStale = true
    }

    /// ハッシュタグのメニューなどが再読み込みしたタグに替える。まだ1度も読めていなければ、書き始めたときに読む。
    private func receiveFeaturedTags(_ tags: [FeaturedTag]) {
        guard let known = featuredTags else { return }
        featuredTagsAreStale = false
        guard tags != known else { return }
        featuredTags = tags
        if Set(tags.map(\.id)) != Set(known.map(\.id)) {
            recentTagsAreStale = true
        }
        mergeOwnTags()
    }

    /// 投稿欄で投稿するアカウントを替えたときに、替えた先のサーバーで探すようにする。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
    /// 前のサーバーで読んだ絵文字、自分のタグ、返信先の人、検索の結果は、そのサーバーのものなので捨て、読んでいる途中の応答も使わない。
    /// - Parameter recentMentions: そのアカウントで補完で選んだアカウントを保存する場所。
    public func switchSources(_ sources: Sources, recentMentions: RecentMentions?) {
        self.sources = sources
        self.recentMentions = recentMentions
        serverGeneration += 1
        clear()
        emojiTask?.cancel()
        emojiTask = nil
        emojis = nil
        emojisAreFresh = false
        cachedEmojisGeneration = nil
        emojiSourceGeneration += 1
        emojiFailure = nil
        personalEmojiSetTask?.cancel()
        personalEmojiSetTask = nil
        personalEmojiSet = nil
        adoptCachedEmojis()
        ownTagsTask = nil
        featuredTags = nil
        recentTags = nil
        statusTags = nil
        usedTags = []
        listenToHashtags()
        participantAccounts = [:]
        requestedParticipantIDs = []
        cache = [:]
    }

    private func clear() {
        searchTask?.cancel()
        searchTask = nil
        token = nil
        isDismissed = false
        candidates = []
        isLoading = false
        failure = nil
        storedSelectedIndex = 0
    }

    private func load() {
        guard let token else { return }
        searchTask?.cancel()
        searchTask = nil
        failure = nil
        switch token.kind {
        case .emoji:
            // カスタム絵文字のリストを読む間も、Unicodeの絵文字はローカルにあるので先に出す。
            show(emojiCandidates(for: token))
            if emojis == nil {
                isLoading = true
                loadEmojis()
            }
        case .mention, .hashtag:
            if token.kind == .mention {
                // 書いている途中で返信先が変わることがあるので、書き始めたときに読んでいなければここで読む。
                loadParticipantAccounts()
            }
            guard searchesServer(token) else {
                show(Array(localCandidates().prefix(settings.limit)))
                return
            }
            let key = SearchKey(token, limit: settings.limit)
            if let cached = cache[key] {
                show(merged(cached))
                return
            }
            // 合うローカルの候補があれば、検索を待たずに出す。なければ前の語の候補を、届くまで出したままにする。
            // 打つたびに候補のリストが消えて出る点滅を避けるため。
            showWhileLoading(localCandidates())
            isLoading = true
            searchTask = Task { [weak self, sources, sleep, settings] in
                defer { self?.finishedSearchCount += 1 }
                do {
                    try await sleep(settings.debounce)
                    let candidates = try await RequestPurpose.$current.withValue(.display) {
                        try await Self.search(key, sources: sources)
                    }
                    guard !Task.isCancelled else { return }
                    self?.receive(candidates, for: key)
                } catch {
                    guard !Task.isCancelled, !Self.isCancellation(error) else { return }
                    self?.fail(error, for: key)
                }
            }
        }
    }

    private nonisolated static func search(_ key: SearchKey, sources: Sources) async throws -> [CompletionCandidate] {
        switch key.kind {
        case .mention:
            try await sources.searchAccounts(key.query, key.limit).prefix(key.limit).map(CompletionCandidate.account)
        case .hashtag:
            // サーバーの並びでは最近使われたタグが押し出されるので、多めに頼んで並べ直し、候補の数で切る。
            try await Hashtag.orderedByRecentUse(sources.searchHashtags(key.query, hashtagSearchLimit), query: key.query)
                .prefix(key.limit).map(CompletionCandidate.hashtag)
        case .emoji:
            []
        }
    }

    /// 読めていればカスタム絵文字も混ぜた、語に合う絵文字。
    private func emojiCandidates(for token: CompletionToken) -> [CompletionCandidate] {
        EmojiCompletion.candidates(matching: token.query, custom: emojis ?? [], standard: standardEmojiGroups(), limit: settings.limit)
    }

    /// 語の文字数が、サーバーで探す文字数に届いているか。絵文字はローカルのリストで絞り込むので、いつも届いている扱いにする。
    private func searchesServer(_ token: CompletionToken) -> Bool {
        token.kind == .emoji || CompletionTokenizer.queryLength(token.query) >= settings.minimumSearchQueryLength
    }

    /// 今の語に合うローカルの候補。ハッシュタグなら自分のタグ、メンションなら返信先の人と補完で選んだことのある人。
    private func localCandidates() -> [CompletionCandidate] {
        switch token?.kind {
        case .hashtag: ownCandidates()
        case .mention: localMentionCandidates()
        case .emoji, nil: []
        }
    }

    private func ownCandidates() -> [CompletionCandidate] {
        guard let token else { return [] }
        let tags = OwnHashtag.list(featured: featuredTags ?? [], recent: usedTags + (statusTags ?? []) + (recentTags ?? []))
        return OwnHashtag.matching(token.query, in: tags).map(CompletionCandidate.ownHashtag)
    }

    /// 返信先の人を先に、補完で選んだことのある人を新しい順に後に並べる。同じ人は先に出る方だけを残す。
    /// 返信先でメンションされた人は表示名とアバターを持たないので、保持している同じ人がいればその情報で出し、表示名でも探せるようにする。
    private func localMentionCandidates() -> [CompletionCandidate] {
        guard let token else { return [] }
        let recent = recentMentions?.mentions ?? []
        let remembered = Dictionary(recent.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let participants = replyParticipants().map { participant in
            if participant.hasProfile { return participant }
            return participantAccounts[participant.id].map(LocalMention.init(account:)) ?? remembered[participant.id] ?? participant
        }
        var seen = Set<String>()
        let all = participants.map { ($0, LocalMentionSource.reply) } + recent.map { ($0, LocalMentionSource.recent) }
        let unique = all.filter { seen.insert($0.0.id).inserted }
        let sources = Dictionary(uniqueKeysWithValues: unique.map { ($0.0.id, $0.1) })
        return LocalMention.matching(token.query, in: unique.map(\.0)).compactMap { mention in
            sources[mention.id].map { CompletionCandidate.localAccount(mention, $0) }
        }
    }

    /// ローカルの候補を先に、サーバーの検索結果を後に並べ、同じタグや人はローカルの方だけを残して、候補の数で切る。
    private func merged(_ searched: [CompletionCandidate]) -> [CompletionCandidate] {
        let own = localCandidates()
        let ids = Set(own.map(\.id))
        return Array((own + searched.filter { !ids.contains($0.id) }).prefix(settings.limit))
    }

    private func show(_ candidates: [CompletionCandidate]) {
        self.candidates = candidates
        isLoading = false
        storedSelectedIndex = min(selectedIndex, max(candidates.count - 1, 0))
    }

    /// 届いた応答が今の語のものなら出す。語が変わっていれば、キャッシュするだけで出さない。
    private func receive(_ candidates: [CompletionCandidate], for key: SearchKey) {
        if cache.count >= Self.cacheLimit {
            cache.removeAll()
        }
        cache[key] = candidates
        guard let token, SearchKey(token, limit: settings.limit) == key else { return }
        searchTask = nil
        show(merged(candidates))
    }

    private func fail(_ error: any Error, for key: SearchKey) {
        logger.info("completion: \(key.kind.rawValue, privacy: .public) search failed: \(ErrorPresentation(error).code ?? "unknown", privacy: .public)")
        guard let token, SearchKey(token, limit: settings.limit) == key else { return }
        searchTask = nil
        // 合うローカルの候補は、検索が失敗しても選べるまま残す。
        candidates = Array(localCandidates().prefix(settings.limit))
        storedSelectedIndex = min(selectedIndex, max(candidates.count - 1, 0))
        isLoading = false
        failure = Self.failure(for: error)
    }

    /// 候補の場所に出す、失敗の理由。止められている間の文言は、補完では自動で再読み込みしないため、選択すれば読み込めることを伝える。
    public nonisolated static func failure(for error: any Error) -> ErrorPresentation {
        if let paused = error as? AutomaticRequestsPaused {
            return ErrorPresentation(message: String(localized: "短い間にリクエストが多すぎたため、サーバーに一時的に止められています。\(paused.until.formatted(date: .omitted, time: .shortened))を過ぎたらタップして再読み込みできます。", bundle: .module), code: nil)
        }
        return ErrorPresentation(error)
    }

    /// 絵文字のパレットを開いたときに呼ぶ。この起動のうちにまだ読めていなければ読む。失敗していたら再読み込みする。
    /// 端末に残したリストがあれば、再読み込みする間もそれを出す。ほかの画面がこの起動のうちに読めていれば、読まずにそのリストにする。
    public func loadEmojisIfNeeded() {
        loadPersonalEmojiSet()
        adoptCachedEmojis()
        guard !emojisAreFresh else { return }
        loadEmojis()
    }

    /// 絵文字のパレットに並べるリスト。`emojis`の縦横比を、画像から分かったもので埋める。まだリストがなければnil。
    public func emojisForPalette() -> [ServerEmoji]? {
        guard let emojis else { return nil }
        guard let learned = sources.cachedCustomEmojis()?.learnedAspectRatios, !learned.isEmpty else { return emojis }
        return emojis.map { emoji in
            guard emoji.aspectRatio == nil, let aspectRatio = learned[emoji.staticUrl] else { return emoji }
            return emoji.withAspectRatio(aspectRatio)
        }
    }

    /// 残しているリストのほうが新しければ、それにする。サーバーから読んだリストを、端末に残した古いリストで戻さない。
    private func adoptCachedEmojis() {
        guard let cached = sources.cachedCustomEmojis() else { return }
        if let seen = cachedEmojisGeneration, seen != cached.generation {
            emojis = nil
            emojisAreFresh = false
        }
        cachedEmojisGeneration = cached.generation
        guard !emojisAreFresh, let cachedEmojis = cached.emojis, emojis == nil || cached.isFresh else { return }
        emojis = cachedEmojis.filter(\.visibleInPicker)
        emojisAreFresh = cached.isFresh
    }

    private func loadEmojis() {
        guard emojiTask == nil else { return }
        emojiFailure = nil
        let generation = serverGeneration
        emojiTask = Task { [weak self, sources] in
            do {
                let emojis = try await RequestPurpose.$current.withValue(.display) {
                    try await sources.customEmojis()
                }
                guard let self, generation == serverGeneration else { return }
                didLoadEmojis(emojis)
            } catch {
                guard let self, generation == serverGeneration else { return }
                didFailEmojis(error)
            }
        }
    }

    /// 個人セットは、ほかの端末やwebで並べ替えられるので、呼ばれるたびに再読み込みする。読めなくても、絵文字を選ぶのは止めない。
    private func loadPersonalEmojiSet() {
        guard personalEmojiSetTask == nil else { return }
        let generation = serverGeneration
        personalEmojiSetTask = Task { [weak self, sources] in
            do {
                let loaded = try await RequestPurpose.$current.withValue(.display) {
                    try await sources.personalEmojiSet()
                }
                guard let self, generation == serverGeneration else { return }
                personalEmojiSetTask = nil
                logger.info("completion: loaded personal emoji set categories=\(loaded?.categories.count ?? -1, privacy: .public) emojis=\(loaded?.categories.reduce(0) { $0 + $1.entries.count } ?? 0, privacy: .public)")
                if personalEmojiSet != loaded {
                    personalEmojiSet = loaded
                }
            } catch {
                guard let self, generation == serverGeneration else { return }
                personalEmojiSetTask = nil
                logger.info("completion: personal emoji set failed: \(ErrorPresentation(error).code ?? "unknown", privacy: .public)")
            }
        }
    }

    private func didLoadEmojis(_ loaded: [ServerEmoji]) {
        emojiTask = nil
        emojis = loaded.filter(\.visibleInPicker)
        emojisAreFresh = true
        logger.info("completion: loaded \(loaded.count, privacy: .public) custom emojis")
        guard token?.kind == .emoji, failure == nil else { return }
        load()
    }

    private func didFailEmojis(_ error: any Error) {
        emojiTask = nil
        logger.info("completion: custom emojis failed: \(ErrorPresentation(error).code ?? "unknown", privacy: .public)")
        emojiFailure = Self.failure(for: error)
        // 読み始めたときに端末のリストを読み終えていなくても、読み終えていれば、失敗の代わりにそのリストを出す。
        adoptCachedEmojis()
        guard let token, token.kind == .emoji else { return }
        // Unicodeの絵文字の候補は、失敗の上に残して選べるようにする。
        candidates = emojiCandidates(for: token)
        storedSelectedIndex = min(selectedIndex, max(candidates.count - 1, 0))
        isLoading = false
        failure = Self.failure(for: error)
    }

    /// まだ持っていないものと古いものを並べて読み、届いたものから持って候補に混ぜる。最近の投稿のタグは投稿を読むので遅く、ほかを待たせないため。
    /// 読めなかったものはログに残し、次に書き始めたときに再読み込みする。
    private func loadOwnTags() {
        guard ownTagsTask == nil else { return }
        let loadsFeatured = featuredTags == nil || featuredTagsAreStale
        let loadsRecent = recentTags == nil || recentTagsAreStale
        let loadsStatus = statusTags == nil
        guard loadsFeatured || loadsRecent || loadsStatus else { return }
        // 読んでいる間にまた変わったら、読み終えても古いままにして、その次に書き始めたときに再読み込みする。
        if loadsFeatured { featuredTagsAreStale = false }
        if loadsRecent { recentTagsAreStale = false }
        let generation = serverGeneration
        ownTagsTask = Task { [weak self, sources] in
            await RequestPurpose.$current.withValue(.display) {
                await withTaskGroup(of: OwnTagsResult.self) { group in
                    if loadsFeatured {
                        group.addTask { .featured(await Self.result(sources.featuredTags)) }
                    }
                    if loadsRecent {
                        group.addTask { .recent(await Self.result(sources.recentTags)) }
                    }
                    if loadsStatus {
                        group.addTask { .status(await Self.result(sources.statusTags)) }
                    }
                    for await result in group {
                        guard let self, generation == self.serverGeneration else { continue }
                        self.didLoadOwnTags(result)
                    }
                }
            }
            guard let self, generation == serverGeneration else { return }
            ownTagsTask = nil
            logger.info("completion: own tags featured=\(self.featuredTags?.count ?? -1, privacy: .public) recent=\(self.recentTags?.count ?? -1, privacy: .public) status=\(self.statusTags?.count ?? -1, privacy: .public)")
        }
    }

    private enum OwnTagsResult: Sendable {
        case featured(Result<[FeaturedTag], any Error>)
        case recent(Result<[Hashtag], any Error>)
        case status(Result<[Hashtag], any Error>)
    }

    private nonisolated static func result<T: Sendable>(_ load: @Sendable () async throws -> [T]) async -> Result<[T], any Error> {
        do {
            return .success(try await load())
        } catch {
            return .failure(error)
        }
    }

    private func didLoadOwnTags(_ result: OwnTagsResult) {
        switch result {
        case .featured(.success(let tags)): featuredTags = tags
        case .featured(.failure(let error)):
            featuredTagsAreStale = true
            logger.info("completion: featured tags failed: \(ErrorPresentation(error).code ?? "unknown", privacy: .public)")
        case .recent(.success(let tags)): recentTags = tags
        case .recent(.failure(let error)):
            recentTagsAreStale = true
            logger.info("completion: recent tags failed: \(ErrorPresentation(error).code ?? "unknown", privacy: .public)")
        case .status(.success(let tags)): statusTags = tags
        case .status(.failure(let error)): logger.info("completion: status tags failed: \(ErrorPresentation(error).code ?? "unknown", privacy: .public)")
        }
        mergeOwnTags()
    }

    /// 打っているタグの候補に、今の自分のタグを混ぜ直す。
    private func mergeOwnTags() {
        guard let token, token.kind == .hashtag else { return }
        if failure != nil {
            showWhileLoading(ownCandidates())
        } else if let cached = cache[SearchKey(token, limit: settings.limit)] {
            show(merged(cached))
        } else {
            showWhileLoading(ownCandidates())
        }
    }

    /// 返信先でメンションされた人のアカウントを、まだ読んでいなければまとめて読む。届いたら、出しているメンションの候補を再描画する。
    private func loadParticipantAccounts() {
        let ids = replyParticipants().filter { !$0.hasProfile && !requestedParticipantIDs.contains($0.id) }.map(\.id)
        guard !ids.isEmpty else { return }
        requestedParticipantIDs.formUnion(ids)
        replyParticipantLoadCount += 1
        let generation = serverGeneration
        Task { [weak self, sources] in
            do {
                let accounts = try await RequestPurpose.$current.withValue(.display) {
                    try await sources.accounts(ids)
                }
                guard let self, generation == serverGeneration else { return }
                didLoadParticipants(accounts)
            } catch {
                self?.logger.info("completion: reply participants failed: \(ErrorPresentation(error).code ?? "unknown", privacy: .public)")
            }
        }
    }

    private func didLoadParticipants(_ accounts: [Account]) {
        guard !accounts.isEmpty else { return }
        for account in accounts {
            participantAccounts[account.id] = account
        }
        guard let token, token.kind == .mention, !isDismissed else { return }
        if !searchesServer(token) {
            show(Array(localCandidates().prefix(settings.limit)))
        } else if failure == nil, let cached = cache[SearchKey(token, limit: settings.limit)] {
            show(merged(cached))
        } else {
            showWhileLoading(localCandidates())
        }
    }

    /// 検索を待つ間に、合う自分のタグを出す。なければ前の語の候補を出したままにする。
    /// 前の語の候補で下の方を選んでいても、選んでいる位置を新しい候補の中に収める。
    private func showWhileLoading(_ own: [CompletionCandidate]) {
        guard !own.isEmpty else { return }
        candidates = Array(own.prefix(settings.limit))
        storedSelectedIndex = min(selectedIndex, candidates.count - 1)
    }

    private nonisolated static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
