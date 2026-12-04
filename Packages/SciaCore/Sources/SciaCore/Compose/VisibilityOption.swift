/// 公開範囲の選択肢の名前とアイコン。
public struct VisibilityOption: Hashable, Sendable {
    public let visibility: Status.Visibility
    public let title: String
    public let symbolName: String

    /// glitch-socとHometownのローカル限定のアイコン。公開範囲のアイコンの後ろに付け、投稿欄のオン・オフにも使う。
    public static let localOnlySymbolName = "network.slash"

    /// サーバー独自の公開範囲は、ログイン先サーバーの実装におけるweb UIの日本語名で表示する（docs/custom-visibility.md）。
    /// ほかのサーバーの投稿も、ログインしているサーバーが返した値で届くため。
    /// - Parameters:
    ///   - limitedScope: kmyblueの限定投稿の中身（`Status.limitedScope`）。
    ///   - dialect: ログインしているサーバーの実装。
    public init(_ visibility: Status.Visibility, limitedScope: Status.LimitedScope? = nil, dialect: VisibilityDialect = .mastodon) {
        self.visibility = visibility
        (title, symbolName) = switch visibility {
        case .public: ("公開", "globe")
        case .unlisted: ("ひかえめな公開", "moon")
        case .private: ("フォロワーのみ", "lock")
        case .direct: ("メンションした相手のみ", "at")
        case .custom(let custom): Self.custom(custom, limitedScope: limitedScope, dialect: dialect)
        case .unknown(let rawValue): (rawValue, "questionmark.circle")
        }
    }

    init(visibility: Status.Visibility, title: String, symbolName: String) {
        self.visibility = visibility
        self.title = title
        self.symbolName = symbolName
    }

    public init(_ choice: CustomVisibilityChoice, dialect: VisibilityDialect) {
        self.init(choice.visibility(in: dialect), dialect: dialect)
    }

    private static func custom(_ custom: Status.CustomVisibility, limitedScope: Status.LimitedScope?, dialect: VisibilityDialect) -> (String, String) {
        switch custom {
        case .publicUnlisted: ("ローカル公開", "cloud")
        case .login: ("ログインユーザーのみ", "key")
        case .mutual: (dialect == .kmyblue ? "相互 (投稿時点)" : "相互フォロー限定", "arrow.left.arrow.right")
        case .circle: circle(dialect)
        case .limited:
            switch limitedScope {
            case .mutual: Self.custom(.mutual, limitedScope: nil, dialect: dialect)
            case .circle: circle(dialect)
            case .reply: ("限定投稿への返信", "arrowshape.turn.up.left")
            case .personal: ("自分限定", "book")
            case .unknown, nil: dialect == .kmyblue ? ("限定投稿", "shield") : circle(dialect)
            }
        case .personal: ("自分限定", "book")
        case .external: ("外部コンテンツ（自分専用）", "book")
        case .unleakable: ("限定公開", "eye.slash")
        case .local: (dialect == .akkoma ? "ローカル" : "連合なし", "person.2")
        case .list: ("リスト", "list.bullet")
        }
    }

    private static func circle(_ dialect: VisibilityDialect) -> (String, String) {
        (dialect == .kmyblue ? "サークル (投稿時点)" : "サークル", "person.crop.circle")
    }

    public static let choices: [VisibilityOption] = [.public, .unlisted, .private, .direct].map { VisibilityOption($0) }
}
