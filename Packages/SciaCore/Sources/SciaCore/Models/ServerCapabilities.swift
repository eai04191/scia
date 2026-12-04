/// 投稿への絵文字リアクションにおける、サーバーごとのAPI形式（docs/emoji-reaction.mdの「対象のサーバー」）。
public enum EmojiReactionStyle: Hashable, Sendable {
    /// FedibirdとkmyblueのAPI。
    case fedibird
    /// Chuckya（glitch-socの絵文字リアクション）のAPI。`react/:name`と`unreact/:name`で付け外しし、投稿の`reactions`を参照する。
    case chuckya
    /// Firefish系のフォークサーバー（Sharkey、Catodon、Iceshrimp）のAPI。エンドポイントと参照するフィールドはChuckyaと同じで、カスタム絵文字の指定形式が異なる。
    case firefish
    /// PleromaとAkkomaのAPI。`pleroma/statuses/:id/reactions/:emoji`で付け外しし、投稿の`pleroma.emoji_reactions`を参照する。
    case pleroma

    /// その絵文字でリアクションしたアカウント一覧を取得できるか。
    public var listsReactedAccounts: Bool { self == .fedibird || self == .pleroma }

    /// お気に入りとリアクションの結果を、レスポンスに含まれる投稿のリアクション一覧とお気に入り数・状態で丸ごと上書きするか。
    /// ChuckyaやFirefish形式では、サーバーによってお気に入りがリアクションとして保存されたり、付けたリアクションが前のものと置き換わったり、上限で拒否されたりする。
    /// どちらになるかをクライアント側で推測せず、サーバーの応答を正とする。
    public var settlesFromResponse: Bool { self == .chuckya || self == .firefish }

    /// ほかのサーバーのカスタム絵文字でリアクションできないか。Firefish系のサーバーでは、ログイン中のサーバーにない絵文字を指定すると既定の絵文字に置き換わる。
    public var refusesRemoteEmojis: Bool { self == .firefish }

    /// ログイン中のサーバーのカスタム絵文字のリアクションに、画像のURLが付かないことがあるか。
    public var omitsLocalEmojiImages: Bool { self == .firefish }
}

/// Fedibirdの拡張の`fedibird_capabilities`のうち、Sciaが使う宣言。Fedibirdとkmyblueが返す。
/// Sciaが使わない宣言はデコード時に無視する。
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
/// Sciaが使わない宣言はデコード時に無視する。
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

/// Mastodon標準にはないサーバー拡張機能の対応状況。Fedibirdの拡張の`fedibird_capabilities`と`feature_quote`、`configuration.reactions`、Chuckyaの`api_versions`、Pleromaの`pleroma.metadata.features`から判定する。
public struct ServerCapabilities: Equatable, Sendable {
    /// 投稿への絵文字リアクションのAPI形式。対応していなければnil（docs/emoji-reaction.md）。
    public var emojiReactions: EmojiReactionStyle?
    /// 投稿への絵文字リアクションに対応しているか。trueを設定すると、形式が未指定ならFedibird形式にする。
    public var supportsEmojiReactions: Bool {
        get { emojiReactions != nil }
        set { emojiReactions = newValue ? emojiReactions ?? .fedibird : nil }
    }
    /// ローカルタイムラインを取得できるか。Fedibirdは`timeline_no_local`を返し、ローカルタイムラインをRESTでは空で返し、ストリーミングでは購読を拒否する（docs/tabs.md）。
    public var hasLocalTimeline: Bool
    /// 引用の仕様（docs/quote.md）。
    public var quotes: QuoteRules
    /// 絵文字の個人セットを取得できるか（docs/personal-emoji-set.md）。
    public var supportsPersonalEmojiSets: Bool
    /// サーバー独自の公開範囲（docs/custom-visibility.md）。
    public var customVisibilities: CustomVisibilities = .none
    /// 新しい投稿をローカル限定（`local_only`）にできるか。glitch-socとHometown（docs/custom-visibility.md）。
    public var supportsLocalOnly = false

    /// Mastodon標準と同じ機能セット。サーバー情報の取得前や取得失敗時に使う。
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
    ///   - featureQuote: `api/v1/instance`の`feature_quote`。Fedibird形式の引用に対応しているサーバーがtrueを返す。
    ///   - pleromaFeatures: `api/v1/instance`の`pleroma.metadata.features`。`pleroma_emoji_reactions`があればPleroma形式。`pleroma_api`と`quote_posting`があれば、引用はPleromaとAkkomaの形式。
    ///     Iceshrimp.NETはこの値も`configuration.reactions`も返す。実物で確認済みの`react/:name`形式を優先する。
    ///   - reactEndpoints: `react/:name`と`unreact/:name`で付け外しするサーバーなら、その形式。`api/v1/instance`に`configuration.reactions`があるサーバーで、
    ///     `api/v2/instance`の`api_versions`に`chuckya`があればChuckya、なければFirefish形式。Fedibirdは`configuration.emoji_reactions`で返すので、ここには入らない。
    ///   - host: サーバーのホスト名。独自の公開範囲を宣言しないサーバーを判別するのに使う。
    ///   - supportsLocalOnly: ローカル限定を受け付けるか。`api/v2/instance`の`api_versions`に`glitch`がある（glitch-soc）か、バージョン文字列に`+hometown-`が含まれる（Hometown）とき。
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
