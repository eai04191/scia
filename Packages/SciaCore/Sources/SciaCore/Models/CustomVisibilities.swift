/// サーバー独自の公開範囲を持つ実装（docs/custom-visibility.md）。名前とアイコン、送る形を、実装ごとに決める。
public enum VisibilityDialect: Hashable, Sendable {
    case mastodon
    case kmyblue
    case fedibird
    case hexadon
    case akkoma
    case pleroma
}

/// 投稿欄で選べる、サーバー独自の公開範囲。
public enum CustomVisibilityChoice: Hashable, Sendable {
    /// kmyblueのローカル公開。
    case localPublic
    /// kmyblueのログインユーザーのみ。
    case loginOnly
    /// kmyblueとFedibirdの相互フォロー。
    case mutual
    /// kmyblueとFedibirdのサークル。送り先のサークルを選ぶ。
    case circle
    /// Fedibirdの自分限定。
    case personal
    /// hexadonの限定公開。
    case unleakable
    /// AkkomaとPleromaのローカル。
    case local
    /// Pleromaのリスト宛て。送り先のリストを選ぶ。
    case list
}

/// サーバーで使える独自の公開範囲。
public struct CustomVisibilities: Equatable, Sendable {
    public let dialect: VisibilityDialect
    /// 新しい投稿で選べるもの。投稿欄のメニューに、この順で並べる。
    public let choices: [CustomVisibilityChoice]
    /// アカウントの既定の公開範囲にできるもの。
    public let defaultChoices: [CustomVisibilityChoice]

    public static let none = CustomVisibilities(dialect: .mastodon, choices: [], defaultChoices: [])

    public init(dialect: VisibilityDialect, choices: [CustomVisibilityChoice], defaultChoices: [CustomVisibilityChoice]) {
        self.dialect = dialect
        self.choices = choices
        self.defaultChoices = defaultChoices
    }

    /// `api/v1/instance`の宣言から決める。宣言は、宣言の一覧があるかではなく項目ごとに見る。
    /// - Parameters:
    ///   - fedibirdCapabilities: `fedibird_capabilities`。kmyblueのローカル公開は、サーバーの設定で有効なときだけ入る。
    ///   - pleromaFeatures: `pleroma.metadata.features`。AkkomaもPleromaも`pleroma_api`を返し、Akkomaだけが`akkoma_api`を返す。
    ///   - host: サーバーのホスト名。hexadonは宣言を返さないので、ホスト名で見分ける。
    public init(fedibirdCapabilities: [String], pleromaFeatures: [String], host: String) {
        let capabilities = Set(fedibirdCapabilities)
        if capabilities.contains("kmyblue_limited_scope") {
            var choices: [CustomVisibilityChoice] = []
            if capabilities.contains("kmyblue_visibility_public_unlisted") { choices.append(.localPublic) }
            if capabilities.contains("kmyblue_visibility_login") { choices.append(.loginOnly) }
            let defaults = choices
            if capabilities.contains("visibility_mutual") { choices.append(.mutual) }
            if capabilities.contains("kmyblue_circle_history") { choices.append(.circle) }
            self.init(dialect: .kmyblue, choices: choices, defaultChoices: defaults)
        } else if !capabilities.isDisjoint(with: ["visibility_mutual", "visibility_limited", "visibility_personal"]) {
            var choices: [CustomVisibilityChoice] = []
            if capabilities.contains("visibility_mutual") { choices.append(.mutual) }
            if capabilities.contains("visibility_limited") { choices.append(.circle) }
            if capabilities.contains("visibility_personal") { choices.append(.personal) }
            self.init(dialect: .fedibird, choices: choices, defaultChoices: choices.filter { $0 != .circle })
        } else if host.lowercased() == "hexadon.net" {
            self.init(dialect: .hexadon, choices: [.unleakable], defaultChoices: [])
        } else if pleromaFeatures.contains("akkoma_api") {
            self.init(dialect: .akkoma, choices: [.local], defaultChoices: [])
        } else if pleromaFeatures.contains("pleroma_api") {
            self.init(dialect: .pleroma, choices: [.local, .list], defaultChoices: [])
        } else {
            self = .none
        }
    }
}

extension CustomVisibilityChoice {
    /// 下書きに持つ公開範囲。送る`visibility`の値にする。
    /// サークルはkmyblueが`circle`、Fedibirdが`limited`で受け付ける。Pleromaのリストは、送るときに`list:<ID>`にする。
    public func visibility(in dialect: VisibilityDialect) -> Status.Visibility {
        switch self {
        case .localPublic: .other("public_unlisted")
        case .loginOnly: .other("login")
        case .mutual: .other("mutual")
        case .circle: .other(dialect == .kmyblue ? "circle" : "limited")
        case .personal: .other("personal")
        case .unleakable: .other("unleakable")
        case .local: .other("local")
        case .list: .other("list")
        }
    }

    /// 送り先を選ぶ公開範囲なら、その種類。
    public var destinationKind: AudienceDestination.Kind? {
        switch self {
        case .circle: .circle
        case .list: .list
        default: nil
        }
    }
}

/// サークルやリストのように、公開範囲に付けて選ぶ送り先。
public struct AudienceDestination: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case circle
        case list
    }

    public let kind: Kind
    /// 選んだサークルやリストのID。まだ選んでいなければnilで、選ぶまで送れない。
    public var id: String?
    /// 選んだサークルやリストの名前。名前を読めていなければnil。
    public var name: String?

    public init(kind: Kind, id: String? = nil, name: String? = nil) {
        self.kind = kind
        self.id = id
        self.name = name
    }
}
