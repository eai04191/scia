import Foundation

/// 「外観」の「投稿」の、数値ではなく選んで決める項目。どのグループの画面に、どの順で、どんな名前で並べるかと、見本のどこを示すかを持つ。
/// 数値の項目は`AppearanceCatalog.groups`にあり、グループの画面では、選んで決める項目を数値の項目より上に並べる。
public enum AppearanceChoice: Hashable, CaseIterable, Sendable {
    case favouriteSymbol
    case contextNameStyle
    case showsAvatarBorder
    case showsMediaBadges
    case showsSeparators
    case showsReplyLabel
    case showsReplyLines
    case showsLinkCardImage
    case showsLinkCardSite
    case animatesAvatars
    case timeStyle
    case glyphLanguage
    case emojiStyle
    case animatesCustomEmojis
    case linkCardThumbnailSide
    case mediaArrangement
    case embedMediaArrangement
    case tiltsStackedPhotos
    case drawsReactionGlowInHDR
    case reactionGlowIcons
    case reactionGlowFillsWidthWhenAlone
    case reactionGlowLightFavouriteColor
    case showsActionBarCounts
    case mediaDisplay
    case showsReactionGlow
    /// 公開範囲ごとに、公開範囲のアイコンを出すか。
    case showsVisibilitySymbol(VisibilitySymbolSwitch)
    /// 編集済みのアイコンを、文字とアイコンのどちらで描くか。
    case editedMarkStyle
    /// 編集済みのアイコンの文字。文字を選んでいるときだけ並べる。
    case editedMarkText
    /// 編集済みの表示に使うアイコン。アイコンを選んでいるときだけ並べる。
    case editedMarkSymbol
    /// テキストのカスタム絵文字を表示するか。引数は`AppearanceText.id`。テキストの宣言から作る（`AppearanceText.emojiChoices`）。
    case showsTextCustomEmojis(String)
    /// テキストのアニメーションするカスタム絵文字を動かすか。
    case animatesTextCustomEmojis(String)

    public static let allCases: [AppearanceChoice] = [
        .contextNameStyle, .showsAvatarBorder, .showsMediaBadges, .showsSeparators, .showsReplyLabel, .showsReplyLines, .showsLinkCardImage, .showsLinkCardSite,
        .animatesAvatars, .timeStyle, .glyphLanguage, .emojiStyle, .animatesCustomEmojis, .linkCardThumbnailSide, .mediaArrangement, .embedMediaArrangement,
        .tiltsStackedPhotos, .drawsReactionGlowInHDR, .reactionGlowIcons, .reactionGlowFillsWidthWhenAlone, .reactionGlowLightFavouriteColor, .showsActionBarCounts,
        .mediaDisplay, .showsReactionGlow, .favouriteSymbol,
    ] + editedMarkChoices + visibilitySymbolChoices + AppearanceTexts.all.flatMap(\.emojiChoices)

    /// 公開範囲のアイコンを出すかの選択肢。選べる公開範囲の順に並べる。
    public static let visibilitySymbolChoices: [AppearanceChoice] = VisibilitySymbolSwitch.allCases.map { .showsVisibilitySymbol($0) }

    /// 編集済みのアイコンの選択肢。種類と、文字とアイコンの中身。
    public static let editedMarkChoices: [AppearanceChoice] = [.editedMarkStyle, .editedMarkText, .editedMarkSymbol]

    /// `group`のグループの画面に並べる項目。上から並べる順。選んで決める項目のない分類では空。
    /// 白より明るく描けない画面のUIは、`drawsReactionGlowInHDR`を除く。
    public static func choices(inGroup group: AppearanceGroup.ID) -> [AppearanceChoice] {
        switch group {
        case "row": [.showsSeparators]
        case "context": [.contextNameStyle, .showsReplyLabel]
        case "avatar": [.showsReplyLines]
        case "name": [.timeStyle]
        case "media": [.mediaDisplay, .mediaArrangement, .tiltsStackedPhotos, .showsMediaBadges]
        case "linkCard": [.showsLinkCardImage, .linkCardThumbnailSide, .showsLinkCardSite]
        case AppearanceCatalog.xPostGroupID: [.embedMediaArrangement]
        case AppearanceCatalog.actionBarGroupID: [.showsActionBarCounts]
        // HDRのメディアの明るさの設定はメディアに対するものなので、光はそれに従わせず、ここで別に選ぶ。
        case AppearanceCatalog.appGroupID: [.glyphLanguage, .emojiStyle, .animatesCustomEmojis, .animatesAvatars, .showsAvatarBorder, .favouriteSymbol]
        case "reactionGlow": [.showsReactionGlow, .drawsReactionGlowInHDR, .reactionGlowIcons, .reactionGlowFillsWidthWhenAlone, .reactionGlowLightFavouriteColor]
        default: []
        }
    }

    public var title: String {
        switch self {
        case .favouriteSymbol: String(localized: "お気に入りのアイコン", bundle: .module)
        case .showsSeparators: String(localized: "投稿のあいだに区切り線を引く", bundle: .module)
        case .contextNameStyle: String(localized: "ブーストした人の表記", bundle: .module)
        case .showsReplyLabel: String(localized: "返信のラベルを表示", bundle: .module)
        case .showsAvatarBorder: String(localized: "アバターの縁取りを表示", bundle: .module)
        case .animatesAvatars: String(localized: "アバターのアニメーションを再生する", bundle: .module)
        case .showsReplyLines: String(localized: "返信をつなぐ線を表示", bundle: .module)
        case .timeStyle: String(localized: "時刻の表記", bundle: .module)
        case .glyphLanguage: String(localized: "漢字の字形", bundle: .module)
        case .emojiStyle: String(localized: "絵文字", bundle: .module)
        case .animatesCustomEmojis: String(localized: "カスタム絵文字のアニメーションを再生する", bundle: .module)
        case .mediaArrangement: String(localized: "並べ方", bundle: .module)
        case .embedMediaArrangement: String(localized: "並べ方", bundle: .module)
        case .tiltsStackedPhotos: String(localized: "写真を傾ける", bundle: .module)
        case .showsMediaBadges: String(localized: "ALTやGIFのバッジを表示", bundle: .module)
        case .showsLinkCardImage: String(localized: "画像を表示", bundle: .module)
        case .linkCardThumbnailSide: String(localized: "画像の位置", bundle: .module)
        case .showsLinkCardSite: String(localized: "サイト名を表示", bundle: .module)
        case .showsActionBarCounts: String(localized: "件数を表示", bundle: .module)
        case .drawsReactionGlowInHDR: String(localized: "HDRに対応した画面では白より明るく光らせる", bundle: .module)
        case .reactionGlowIcons: String(localized: "アイコン", bundle: .module)
        case .reactionGlowFillsWidthWhenAlone: String(localized: "片方だけのときは全幅を光らせる", bundle: .module)
        case .reactionGlowLightFavouriteColor: String(localized: "ライトモードのお気に入りの色", bundle: .module)
        case .mediaDisplay: String(localized: "表示", bundle: .module)
        case .showsReactionGlow: String(localized: "光を表示", bundle: .module)
        case .showsVisibilitySymbol(let visibility): VisibilityOption(visibility.visibility).title
        case .editedMarkStyle: String(localized: "種類", bundle: .module)
        case .editedMarkText: String(localized: "文字", bundle: .module)
        case .editedMarkSymbol: String(localized: "アイコン", bundle: .module)
        case .showsTextCustomEmojis: String(localized: "カスタム絵文字を表示", bundle: .module)
        case .animatesTextCustomEmojis: String(localized: "カスタム絵文字のアニメーションを再生する", bundle: .module)
        }
    }

    /// テキストの宣言から作った選択肢なら、そのテキスト。
    public var text: AppearanceText? {
        switch self {
        case .showsTextCustomEmojis(let id), .animatesTextCustomEmojis(let id): AppearanceTexts.text(id: id)
        default: nil
        }
    }

    /// 今の選択で、この項目を画面に並べるか。文字とアイコンの中身は、選んでいる種類のほうだけを並べる。
    public func isShown(in appearance: AppearanceChoices) -> Bool {
        switch self {
        case .editedMarkText: appearance.editedMarkStyle == .text
        case .editedMarkSymbol: appearance.editedMarkStyle == .symbol
        default: true
        }
    }

    /// ライトモードでだけ効く項目か。見本をライトモードで描いて見せる。
    public var appliesOnlyInLightAppearance: Bool {
        self == .reactionGlowLightFavouriteColor
    }
}

/// 選んで決める項目の部品。スイッチか、名前の付いた選択肢から1つを選ぶ。
@MainActor
public enum AppearanceChoiceControl {
    /// スイッチ。設定の場所を持つ。
    case toggle(ReferenceWritableKeyPath<AppSettings, Bool>)
    case options(AppearanceChoiceOptions)
    /// 文字を入れる欄。
    case text(ReferenceWritableKeyPath<AppSettings, String>)
    /// アイコンのピッカー（docs/symbol-picker.md）でアイコンを選ぶ行。アイコンの名前を持つ。
    case symbol(ReferenceWritableKeyPath<AppSettings, String>)
}

/// 名前の付いた選択肢。値の型は項目ごとに違うので、並びの番号で読み書きする。
@MainActor
public struct AppearanceChoiceOptions {
    /// 選択肢の名前。並べる順。
    public let titles: [String]
    /// 選択肢の名前の下に添える文。`titles`と同じ順で、添えない選択肢はnil。「アカウント設定に従う」に、今のアカウントの値を添える。
    public let subtitles: (AppSettings) -> [String?]
    /// 今選んでいる選択肢の番号。
    public let selectedIndex: (AppSettings) -> Int
    /// `titles`の番号の選択肢を選ぶ。
    public let select: (Int, AppSettings) -> Void

    private init(titles: [String], subtitles: @escaping (AppSettings) -> [String?], selectedIndex: @escaping (AppSettings) -> Int, select: @escaping (Int, AppSettings) -> Void) {
        self.titles = titles
        self.subtitles = subtitles
        self.selectedIndex = selectedIndex
        self.select = select
    }

    /// 選んだあとに、選んだ値を`field`の選択肢としてプリセットに書く。
    func pinning(_ field: String) -> Self {
        let select = select
        return Self(titles: titles, subtitles: subtitles, selectedIndex: selectedIndex) { index, settings in
            select(index, settings)
            settings.pinAppearanceChoice(field)
        }
    }

    init<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppSettings, Value>, _ options: [(value: Value, title: String)], subtitle: @escaping (Value, AppSettings) -> String?) {
        titles = options.map(\.title)
        subtitles = { settings in options.map { subtitle($0.value, settings) } }
        selectedIndex = { settings in options.firstIndex { $0.value == settings[keyPath: keyPath] } ?? 0 }
        select = { index, settings in
            guard options.indices.contains(index) else { return }
            settings[keyPath: keyPath] = options[index].value
        }
    }
}

/// 選んで決める項目の、部品と保存先。保存先は`AppearanceChoices`のプロパティで、既定の値はその初期値。
@MainActor
struct AppearanceChoiceDefinition {
    let control: AppearanceChoiceControl
    /// 保存先。
    let stored: AnyKeyPath
    let isModified: (AppearanceChoices) -> Bool
    let reset: (inout AppearanceChoices) -> Void

    private init<Stored: Equatable>(control: AppearanceChoiceControl, stored: WritableKeyPath<AppearanceChoices, Stored>) {
        self.control = control
        self.stored = stored
        isModified = { $0[keyPath: stored] != AppearanceChoices()[keyPath: stored] }
        reset = { $0[keyPath: stored] = AppearanceChoices()[keyPath: stored] }
    }

    static func toggle(_ stored: WritableKeyPath<AppearanceChoices, Bool>) -> Self {
        Self(control: .toggle(settingsKeyPath(stored)), stored: stored)
    }

    static func text(_ stored: WritableKeyPath<AppearanceChoices, String>) -> Self {
        Self(control: .text(settingsKeyPath(stored)), stored: stored)
    }

    static func symbol(_ stored: WritableKeyPath<AppearanceChoices, String>) -> Self {
        Self(control: .symbol(settingsKeyPath(stored)), stored: stored)
    }

    /// - Parameter subtitle: 選択肢の名前の下に添える文。添えなければnilを返す。
    static func options<Value: Equatable>(
        _ stored: WritableKeyPath<AppearanceChoices, Value>,
        _ options: [(value: Value, title: String)],
        subtitle: @escaping @MainActor (Value, AppSettings) -> String? = { _, _ in nil }
    ) -> Self {
        Self(control: .options(AppearanceChoiceOptions(settingsKeyPath(stored), options, subtitle: subtitle)), stored: stored)
    }

    private static func settingsKeyPath<Value>(_ stored: WritableKeyPath<AppearanceChoices, Value>) -> ReferenceWritableKeyPath<AppSettings, Value> {
        // ファイルの名前ではなく、キーパスをつなげている。
        // swiftlint:disable:next unsafe_file_name
        (\AppSettings.appearance).appending(path: stored)
    }
}

extension AppearanceChoice {
    @MainActor
    /// メニューで選んだ選択肢は、読んでいるプリセットの値として持つ。親から受け継いだ値と同じでも持つので、あとで親を変えても選んだ値のまま残る（docs/preset.md）。
    public var control: AppearanceChoiceControl {
        switch definition.control {
        case .toggle(let keyPath): .toggle(keyPath)
        case .options(let options): .options(options.pinning(field))
        case .text(let keyPath): .text(keyPath)
        case .symbol(let keyPath): .symbol(keyPath)
        }
    }

    /// 保存先（`AppearanceChoices`のプロパティ）から、その項目。
    @MainActor
    static func stored(at keyPath: AnyKeyPath) -> AppearanceChoice? {
        storedChoices[keyPath]
    }

    @MainActor
    private static let storedChoices: [AnyKeyPath: AppearanceChoice] = Dictionary(allCases.map { ($0.definition.stored, $0) }, uniquingKeysWith: { first, _ in first })

    /// 既定の値から変わっているか。
    @MainActor
    public func isModified(in appearance: AppearanceChoices) -> Bool {
        definition.isModified(appearance)
    }

    /// 今の値を、親から受け継いだ値と同じでも、読んでいるプリセットの値として書く（docs/preset.md）。文字とアイコンの欄で、選び直したときに呼ぶ。
    @MainActor
    public func pin(in settings: AppSettings) {
        settings.pinAppearanceChoice(field)
    }

    /// 既定の値へ戻す。
    @MainActor
    public func reset(in appearance: inout AppearanceChoices) {
        definition.reset(&appearance)
    }

    @MainActor
    private var definition: AppearanceChoiceDefinition {
        switch self {
        case .showsSeparators: .toggle(\.showsSeparators)
        case .contextNameStyle: .options(\.contextNameStyle, Self.nameStyles)
        case .showsReplyLabel: .toggle(\.showsReplyLabel)
        case .showsAvatarBorder: .toggle(\.showsAvatarBorder)
        // 選ぶまではサーバーの設定に従うので、今の値は`AppSettings`から読む。
        case .animatesAvatars: .options(\.animatesAvatars, Self.animationChoices, subtitle: Self.serverAnimationSubtitle)
        case .showsReplyLines: .toggle(\.showsReplyLines)
        case .timeStyle: .options(\.statusTimeStyle, [(.relative, String(localized: "相対時刻", bundle: .module)), (.absolute, String(localized: "日時", bundle: .module))])
        case .glyphLanguage:
            .options(\.glyphLanguage, [
                (.automatic, String(localized: "自動", bundle: .module)), (.japanese, String(localized: "日本語", bundle: .module)), (.simplifiedChinese, String(localized: "簡体字中国語", bundle: .module)), (.traditionalChinese, String(localized: "繁体字中国語", bundle: .module)), (.korean, String(localized: "韓国語", bundle: .module)),
            ])
        case .emojiStyle: .options(\.emojiStyle, [(.system, "Apple"), (.twemoji, "Twemoji")])
        case .animatesCustomEmojis: .options(\.animatesCustomEmojis, Self.animationChoices, subtitle: Self.serverAnimationSubtitle)
        // 選ぶまではサーバーの設定に従うので、今の値は`AppSettings`から読む。
        case .mediaDisplay:
            .options(\.mediaDisplay, [(nil, Self.followsAccountTitle)] + MediaDisplay.allCases.map { ($0, $0.title) }) { value, settings in
                value == nil ? settings.serverMediaDisplay.title : nil
            }
        case .mediaArrangement: .options(\.mediaArrangement, [(.belowBody, String(localized: "本文の下に大きく", bundle: .module)), (.besideBody, String(localized: "本文の右に小さく", bundle: .module))])
        case .embedMediaArrangement:
            .options(\.embedMediaArrangement, [(.sameAsPost, String(localized: "投稿と同じ", bundle: .module)), (.besideBody, String(localized: "本文の右に小さく", bundle: .module)), (.belowBody, String(localized: "本文の下に大きく", bundle: .module))])
        case .tiltsStackedPhotos: .toggle(\.tiltsStackedPhotos)
        case .showsMediaBadges: .toggle(\.showsMediaBadges)
        case .showsLinkCardImage: .toggle(\.showsLinkCardImage)
        case .linkCardThumbnailSide: .options(\.linkCardThumbnailSide, [(.left, String(localized: "左", bundle: .module)), (.right, String(localized: "右", bundle: .module))])
        case .showsLinkCardSite: .toggle(\.showsLinkCardSite)
        case .showsActionBarCounts: .toggle(\.showsActionBarCounts)
        case .drawsReactionGlowInHDR: .toggle(\.drawsReactionGlowInHDR)
        case .reactionGlowIcons:
            .options(\.reactionGlowIcons, [(.none, String(localized: "表示しない", bundle: .module)), (.atBottom, String(localized: "下の端に1つずつ", bundle: .module)), (.scattered, String(localized: "散らす", bundle: .module))])
        case .reactionGlowFillsWidthWhenAlone: .toggle(\.reactionGlowFillsWidthWhenAlone)
        case .reactionGlowLightFavouriteColor: .options(\.reactionGlowLightFavouriteColor, [(.orange, String(localized: "橙", bundle: .module)), (.yellow, String(localized: "黄色", bundle: .module))])
        case .showsReactionGlow: .toggle(\.showsReactionGlow)
        case .showsVisibilitySymbol(let visibility): .toggle(\.[showsVisibilitySymbol: visibility])
        case .editedMarkStyle: .options(\.editedMarkStyle, [(.text, String(localized: "文字", bundle: .module)), (.symbol, String(localized: "アイコン", bundle: .module))])
        case .editedMarkText: .text(\.editedMarkText)
        case .favouriteSymbol: .symbol(\.favouriteSymbol)
        case .editedMarkSymbol: .symbol(\.editedMarkSymbol)
        case .showsTextCustomEmojis(let text): .toggle(\.[showsCustomEmojis: text])
        case .animatesTextCustomEmojis(let text): .options(\.[animatesCustomEmojis: text], Self.animationChoices, subtitle: Self.serverAnimationSubtitle)
        }
    }

    static let followsAccountTitle = String(localized: "アカウント設定に従う", bundle: .module, comment: "アニメーションを再生するか。「アカウント設定に従う」はサーバーのアカウントの設定に従い、親のプリセットがオンやオフを持っていても選べる（docs/preset.md）。サーバーのアカウント設定に従う選択肢の名前。")

    @MainActor private static func serverAnimationSubtitle(_ value: Bool?, _ settings: AppSettings) -> String? {
        guard value == nil else { return nil }
        return settings.serverAutoplaysAnimations ? String(localized: "オン", bundle: .module, comment: "「アカウント設定に従う」に添える、今のアカウントの値。") : String(localized: "オフ", bundle: .module, comment: "「アカウント設定に従う」に添える、今のアカウントの値。")
    }

    @MainActor private static let animationChoices: [(value: Bool?, title: String)] = [
        (nil, followsAccountTitle),
        (true, String(localized: "オン", bundle: .module)),
        (false, String(localized: "オフ", bundle: .module)),
    ]

    @MainActor private static let nameStyles: [(value: StatusNameStyle, title: String)] = [
        (.nameAndAcct, String(localized: "名前、ハンドル", bundle: .module)),
        (.nameOnly, String(localized: "名前", bundle: .module)),
        (.acctOnly, String(localized: "ハンドル", bundle: .module)),
        (.acctAndName, String(localized: "ハンドル、名前", bundle: .module)),
        (.none, String(localized: "表示しない", bundle: .module)),
    ]
}

extension AppearanceCatalog {
    public static func resetAllTitle(parentName: String) -> String {
        String(localized: "すべて“\(parentName)”に従う", bundle: .module, comment: "「外観」の「投稿」の、分類を並べる画面の文言。すべての項目を、親のプリセット（`parentName`）の値に従わせる。")
    }

    public static func resetAllConfirmation(parentName: String) -> String {
        String(localized: "投稿の外観をすべて“\(parentName)”に従わせますか？", bundle: .module)
    }

    public static func resetTitle(parentName: String) -> String {
        SettingsTexts.Appearance.followParent(name: parentName)
    }
}

extension NotificationAppearanceCatalog {
    public static func resetAllConfirmation(parentName: String) -> String {
        String(localized: "通知の外観をすべて“\(parentName)”に従わせますか？", bundle: .module)
    }
}
