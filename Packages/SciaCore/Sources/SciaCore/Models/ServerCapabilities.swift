/// 投稿への絵文字のリアクションの、サーバーごとのAPIの形（docs/emoji-reaction.mdの「対象のサーバー」）。
public enum EmojiReactionStyle: Hashable, Sendable {
    /// FedibirdとkmyblueのAPI。
    case fedibird
    /// Chuckya（glitch-socの絵文字のリアクション）のAPI。`react/:name`と`unreact/:name`で付け外しし、投稿の`reactions`を読む。
    case chuckya
    /// Firefishから分かれたサーバー（Sharkey、Catodon、Iceshrimp）のAPI。経路と読む値はChuckyaと同じで、カスタム絵文字の名前の書き方が違う。
    case firefish
    /// PleromaとAkkomaのAPI。`pleroma/statuses/:id/reactions/:emoji`で付け外しし、投稿の`pleroma.emoji_reactions`を読む。
    case pleroma

    /// その絵文字でリアクションした人を読めるか。
    public var listsReactedAccounts: Bool { self == .fedibird || self == .pleroma }

    /// お気に入りとリアクションの結果を、応答の投稿のリアクションの列とお気に入りの数と状態から丸ごと取り込むか。
    /// ChuckyaとFirefishの形では、サーバーによって、お気に入りがリアクションとして保存されたり、付けたリアクションが前のものと置き換わったり、上限で断られたりする。
    /// どれになるかを手元で決めず、応答に任せる。
    public var settlesFromResponse: Bool { self == .chuckya || self == .firefish }

    /// ほかのサーバーのカスタム絵文字でリアクションできないか。Firefishの形のサーバーは、ログインしているサーバーにない絵文字を既定の絵文字に替えて付ける。
    public var refusesRemoteEmojis: Bool { self == .firefish }

    /// ログインしているサーバーのカスタム絵文字のリアクションに、画像のURLが付かないことがあるか。
    public var omitsLocalEmojiImages: Bool { self == .firefish }
}

/// Fedibirdの拡張の`fedibird_capabilities`のうち、Sciaが使う宣言。Fedibirdとkmyblueが返す。
/// Sciaが使わない宣言は、読むところで捨てる。
public enum FedibirdCapability: String, Hashable, Sendable {
    case emojiReaction = "emoji_reaction"
    case timelineNoLocal = "timeline_no_local"
    case personalEmojiSets = "personal_emoji_sets"
    case visibilityMutual = "visibility_mutual"
    case visibilityLimited = "visibility_limited"
    case visibilityPersonal = "visibility_personal"
    case kmyblueLimitedScope = "kmyblue_limited_scope"
    case kmyblueVisibilityPublicUnlisted = "kmyblue_visibility_public_unlisted"
    case kmyblueVisibilityLogin = "kmyblue_visibility_login"
    case kmyblueCircleHistory = "kmyblue_circle_history"

    /// サーバーが返した宣言のうち、Sciaが使うもの。
    static func parse(_ rawValues: [String]) -> Set<Self> {
        Set(rawValues.compactMap(Self.init(rawValue:)))
    }
}

/// Pleromaの`pleroma.metadata.features`のうち、Sciaが使う宣言。AkkomaとPleromaが返す。
/// Sciaが使わない宣言は、読むところで捨てる。
public enum PleromaFeature: String, Hashable, Sendable {
    case pleromaAPI = "pleroma_api"
    case akkomaAPI = "akkoma_api"
    case pleromaEmojiReactions = "pleroma_emoji_reactions"
    case quotePosting = "quote_posting"

    /// サーバーが返した宣言のうち、Sciaが使うもの。
    static func parse(_ rawValues: [String]) -> Set<Self> {
        Set(rawValues.compactMap(Self.init(rawValue:)))
    }
}

/// サーバーの、Mastodonにない機能の有無。Fedibirdの拡張の`fedibird_capabilities`と`feature_quote`、`configuration.reactions`、Chuckyaの`api_versions`、Pleromaの`pleroma.metadata.features`から決める。
public struct ServerCapabilities: Equatable, Sendable {
    /// 投稿への絵文字のリアクションのAPIの形。対応していなければnil（docs/emoji-reaction.md）。
    public var emojiReactions: EmojiReactionStyle?
    /// 投稿への絵文字のリアクションに対応しているか。trueを入れると、形が決まっていなければFedibirdの形にする。
    public var supportsEmojiReactions: Bool {
        get { emojiReactions != nil }
        set { emojiReactions = newValue ? emojiReactions ?? .fedibird : nil }
    }
    /// ローカルのタイムラインを読めるか。Fedibirdは`timeline_no_local`を返し、ローカルのタイムラインをRESTでは空で返し、ストリーミングでは購読を断る（docs/tabs.md）。
    public var hasLocalTimeline: Bool
    /// 引用の決まり（docs/quote.md）。
    public var quotes: QuoteRules
    /// 絵文字の個人セットを読めるか（docs/personal-emoji-set.md）。
    public var supportsPersonalEmojiSets: Bool
    /// サーバー独自の公開範囲（docs/custom-visibility.md）。
    public var customVisibilities: CustomVisibilities = .none
    /// 新しい投稿をローカル限定（`local_only`）にできるか。glitch-socとHometown（docs/custom-visibility.md）。
    public var supportsLocalOnly = false

    /// Mastodonと同じ。読めていないうちと、読めなかったときに使う。
    public static let mastodon = ServerCapabilities(supportsEmojiReactions: false, hasLocalTimeline: true)

    public init(supportsEmojiReactions: Bool, hasLocalTimeline: Bool, quotes: QuoteRules = .mastodon, supportsPersonalEmojiSets: Bool = false) {
        self.init(emojiReactions: supportsEmojiReactions ? .fedibird : nil, hasLocalTimeline: hasLocalTimeline, quotes: quotes, supportsPersonalEmojiSets: supportsPersonalEmojiSets)
    }

    public init(emojiReactions: EmojiReactionStyle?, hasLocalTimeline: Bool, quotes: QuoteRules = .mastodon, supportsPersonalEmojiSets: Bool = false) {
        self.emojiReactions = emojiReactions
        self.hasLocalTimeline = hasLocalTimeline
        self.quotes = quotes
        self.supportsPersonalEmojiSets = supportsPersonalEmojiSets
    }

    /// - Parameters:
    ///   - featureQuote: `api/v1/instance`の`feature_quote`。Fedibirdの形の引用に対応しているサーバーがtrueを返す。
    ///   - pleromaFeatures: `api/v1/instance`の`pleroma.metadata.features`。`pleroma_emoji_reactions`があればPleromaの形。`pleroma_api`と`quote_posting`があれば、引用はPleromaとAkkomaの形。
    ///     Iceshrimp.NETはこの値も`configuration.reactions`も返す。実物で確かめてある`react/:name`の形を優先する。
    ///   - reactEndpoints: `react/:name`と`unreact/:name`で付け外しするサーバーなら、その形。`api/v1/instance`に`configuration.reactions`があるサーバーで、
    ///     `api/v2/instance`の`api_versions`に`chuckya`があればChuckya、なければFirefishの形。Fedibirdは`configuration.emoji_reactions`で返すので、ここには入らない。
    ///   - host: サーバーのホスト名。独自の公開範囲を宣言しないサーバーを見分けるのに使う。
    ///   - supportsLocalOnly: ローカル限定を受け付けるか。`api/v2/instance`の`api_versions`に`glitch`があるか（glitch-soc）、版に`+hometown-`が付く（Hometown）とき。
    public init(fedibirdCapabilities: Set<FedibirdCapability>, featureQuote: Bool = false, reactEndpoints: EmojiReactionStyle? = nil, pleromaFeatures: Set<PleromaFeature> = [], host: String = "", supportsLocalOnly: Bool = false) {
        let emojiReactions: EmojiReactionStyle? = if fedibirdCapabilities.contains(.emojiReaction) {
            .fedibird
        } else if let reactEndpoints {
            reactEndpoints
        } else if pleromaFeatures.contains(.pleromaEmojiReactions) {
            .pleroma
        } else {
            nil
        }
        self.init(
            emojiReactions: emojiReactions,
            hasLocalTimeline: !fedibirdCapabilities.contains(.timelineNoLocal),
            quotes: Self.quoteRules(featureQuote: featureQuote, pleromaFeatures: pleromaFeatures),
            supportsPersonalEmojiSets: fedibirdCapabilities.contains(.personalEmojiSets)
        )
        customVisibilities = CustomVisibilities(fedibirdCapabilities: fedibirdCapabilities, pleromaFeatures: pleromaFeatures, host: host)
        self.supportsLocalOnly = supportsLocalOnly
    }

    private static func quoteRules(featureQuote: Bool, pleromaFeatures: Set<PleromaFeature>) -> QuoteRules {
        if featureQuote { return .fedibird }
        if pleromaFeatures.isSuperset(of: [.pleromaAPI, .quotePosting]) { return .pleroma }
        return .mastodon
    }
}
