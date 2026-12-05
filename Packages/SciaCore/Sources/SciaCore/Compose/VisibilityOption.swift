import Foundation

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
        case .public: (String(localized: "公開", bundle: .module), "globe")
        case .unlisted: (String(localized: "ひかえめな公開", bundle: .module), "moon")
        case .private: (String(localized: "フォロワーのみ", bundle: .module), "lock")
        case .direct: (String(localized: "メンションした相手のみ", bundle: .module), "at")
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
        case .publicUnlisted: (String(localized: "ローカル公開", bundle: .module), "cloud")
        case .login: (String(localized: "ログインユーザーのみ", bundle: .module), "key")
        case .mutual: (dialect == .kmyblue ? String(localized: "相互 (投稿時点)", bundle: .module) : String(localized: "相互フォロー限定", bundle: .module), "arrow.left.arrow.right")
        case .circle: circle(dialect)
        case .limited:
            switch limitedScope {
            case .mutual: Self.custom(.mutual, limitedScope: nil, dialect: dialect)
            case .circle: circle(dialect)
            case .reply: (String(localized: "限定投稿への返信", bundle: .module), "arrowshape.turn.up.left")
            case .personal: (String(localized: "自分限定", bundle: .module), "book")
            case .unknown, nil: dialect == .kmyblue ? (String(localized: "限定投稿", bundle: .module), "shield") : circle(dialect)
            }
        case .personal: (String(localized: "自分限定", bundle: .module), "book")
        case .external: (String(localized: "外部コンテンツ（自分専用）", bundle: .module), "book")
        case .unleakable: (String(localized: "限定公開", bundle: .module), "eye.slash")
        case .local: (dialect == .akkoma ? String(localized: "ローカル", bundle: .module) : String(localized: "連合なし", bundle: .module), "person.2")
        case .list: (String(localized: "リスト", bundle: .module), "list.bullet")
        }
    }

    private static func circle(_ dialect: VisibilityDialect) -> (String, String) {
        (dialect == .kmyblue ? String(localized: "サークル (投稿時点)", bundle: .module) : String(localized: "サークル", bundle: .module), "person.crop.circle")
    }

    public static let choices: [VisibilityOption] = [.public, .unlisted, .private, .direct].map { VisibilityOption($0) }
}
