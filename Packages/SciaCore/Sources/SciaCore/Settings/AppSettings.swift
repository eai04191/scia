public import Foundation
internal import SwiftProtobuf
public import Observation

/// 使う人が設定画面で選ぶ値。変更はObservationで購読できる。
/// プリセットに含める値は、`target`が指すプリセットから読み、そこへ書く。含めない値は、端末に1つの`SettingsStore`に読み書きする（docs/preset.md）。
/// 同じ`SettingsStore`を共有する`AppSettings`を、アプリ（`AppDependencies.settings`）と、ウィンドウに開いたアカウントごと（`forAccount(_:)`）に作る。
@MainActor
@Observable
public final class AppSettings {
    /// 値を読み書きするプリセットを、どう決めるか。
    public enum Target: Hashable, Sendable {
        /// アプリかアカウントが使うプリセット。組み込みのプリセットを使っているときに値を変えると、それを親にしたプリセットを作って切り替える。
        case scope(PresetScope)
        /// プリセットを選ぶ画面から開いた、決まったプリセット。
        case preset(PresetID)
    }

    @ObservationIgnored public let store: SettingsStore
    @ObservationIgnored public let userDisplays: UserDisplayStore
    @ObservationIgnored public let target: Target
    /// 組み込みのプリセットを使っているときに値を変え、それを親にしたプリセットを作って切り替えたときに、作ったプリセットを渡す（docs/preset.md）。
    @ObservationIgnored public var onPresetCreated: (@MainActor (PresetID) -> Void)?

    /// - Parameter keepsComposeBarOpenByDefault: 使う人が選んでいないときの`keepsComposeBarOpen`。端末で決まるので、アプリが渡す。
    /// - Parameter settingsStorage: branchごとの保存先の名前。Scia Tryで、`.proto`か設定のキーの一覧がmainと違うbranchのビルドだけが渡す（docs/settings-storage.md）。
    public convenience init(defaults: UserDefaults, keepsComposeBarOpenByDefault: Bool = false, settingsStorage: String? = nil) {
        self.init(store: SettingsStore(defaults: defaults, keepsComposeBarOpenByDefault: keepsComposeBarOpenByDefault, settingsStorage: settingsStorage), target: .scope(.app))
        LegacySettingsMigration.migrate(into: self, defaults: defaults)
    }

    public init(store: SettingsStore, target: Target) {
        self.store = store
        userDisplays = store.sharedUserDisplays()
        self.target = target
        if case .scope(.account(let handle)) = target { account = handle }
    }

    /// 保存先が読めず、変えた値を保存しない（docs/settings-storage.md）。元のデータを上書きしないため。
    public var isSavingDisabled: Bool {
        store.isDocumentReadOnly
    }

    /// 同じ保存先を共有し、アカウントが使うプリセットを読み書きする設定。
    public func forAccount(_ handle: String) -> AppSettings {
        AppSettings(store: store, target: .scope(.account(handle)))
    }

    /// 同じ保存先を共有し、決まったプリセットを読み書きする設定。サーバーの設定に従う値は、この設定と同じアカウントのものを読む。
    public func editing(_ preset: PresetID) -> AppSettings {
        let editing = AppSettings(store: store, target: .preset(preset))
        editing.account = account
        return editing
    }

    /// 値を読むプリセット。
    public var presetID: PresetID {
        switch target {
        case .scope(let scope):
            store.trackSelection()
            return store.library.preset(for: scope)
        case .preset(let id):
            return id
        }
    }

    /// 変えた項目を戻したときに従う、親のプリセットの名前。組み込みのプリセットは親を持たないので、そのプリセットの名前。
    public var parentPresetName: String {
        let library = store.observedLibrary
        let preset = presetID
        let parent = library.ancestors(of: preset).first ?? preset
        return library.name(of: parent) ?? ""
    }

    /// サーバーの設定に従う値を読むアカウント。アカウントの設定と、そこから作った決まったプリセットの設定で持つ。アプリの設定ではnil。
    @ObservationIgnored private var account: String?
    var userDisplayScope: String? { account }

    // MARK: プリセットに含める値

    /// モバイル通信とインターネット共有でも、タイムラインのサムネイルに元の画像を読む。
    /// オフなら、サーバーが縮めたプレビュー画像を読む。
    public var usesOriginalThumbnailsOnExpensiveNetwork: Bool {
        get { bool(Keys.usesOriginalThumbnailsOnExpensiveNetwork, default: true) }
        set { write(.bool(newValue), Keys.usesOriginalThumbnailsOnExpensiveNetwork) }
    }

    /// 「undefined」や「Screenshot」のような、説明にならない代替テキストを付いていないものとして扱う。
    public var ignoresUselessAltText: Bool {
        get { bool(Keys.ignoresUselessAltText, default: true) }
        set { write(.bool(newValue), Keys.ignoresUselessAltText) }
    }

    /// プロフィールの自己紹介を、折りたたむか、最初から全文を出すか。
    public var profileNoteLength: ProfileNoteLength {
        get { choice(Keys.profileNoteLength, default: .collapsed) }
        set { write(.text(newValue.rawValue), Keys.profileNoteLength) }
    }

    /// プロフィールの固定された投稿を、タイムラインの上の棚に分けて出す。オフなら、投稿のタイムラインの先頭に並べる。
    public var separatesProfilePinned: Bool {
        get { bool(Keys.separatesProfilePinned, default: true) }
        set { write(.bool(newValue), Keys.separatesProfilePinned) }
    }

    /// プロフィールに、注目のハッシュタグの棚を出す。オフなら読み込まない。
    public var showsProfileFeaturedTags: Bool {
        get { bool(Keys.showsProfileFeaturedTags, default: true) }
        set { write(.bool(newValue), Keys.showsProfileFeaturedTags) }
    }

    /// プロフィールに、紹介しているユーザーの棚を出す。オフなら読み込まない。
    public var showsProfileEndorsements: Bool {
        get { bool(Keys.showsProfileEndorsements, default: true) }
        set { write(.bool(newValue), Keys.showsProfileEndorsements) }
    }

    /// プロフィールの補足情報のカード、固定された投稿のカード、フォローのボタン、画面のティントカラーを、アバターから取った色で塗る。
    /// オフなら、システムの色とアプリのアクセントカラーのままにする。
    public var usesDynamicProfileAccent: Bool {
        get { bool(Keys.usesDynamicProfileAccent, default: true) }
        set { write(.bool(newValue), Keys.usesDynamicProfileAccent) }
    }

    /// Xの投稿へのリンクを、fxtwitterから読んだ作者、本文、添付ファイルのカードで出す。
    /// 表示しただけでSciaと関係のないfxtwitterとXに通信するので、既定はオフにし、使う人がオンにしたときだけ通信する（docs/link-card.md）。
    /// 組み込みのプリセットはこの値を持たない（docs/preset.md）。
    public var expandsXPosts: Bool {
        get { bool(Keys.expandsXPosts, default: false) }
        set { write(.bool(newValue), Keys.expandsXPosts) }
    }

    /// タイムラインの本文を自動で訳す（docs/auto-translation.md）。
    public var isAutoTranslationEnabled: Bool {
        get { bool(Keys.isAutoTranslationEnabled, default: false) }
        set { write(.bool(newValue), Keys.isAutoTranslationEnabled) }
    }

    /// 自動翻訳がオンなら、訳す投稿の言語。オフなら空。
    public var effectiveAutoTranslationLanguages: [String] {
        isAutoTranslationEnabled ? autoTranslationLanguages : []
    }

    /// 翻訳の言語モデルが入るたびに増える。増えたら、モデルがなくて訳せなかった投稿を訳し直す。保存しない。
    public var autoTranslationModelRevision: Int { store.autoTranslationModelRevision }

    public func noteAutoTranslationModelInstalled() {
        store.autoTranslationModelRevision += 1
    }

    /// タイムラインの本文を自動で訳す投稿の言語。空なら訳さない（docs/auto-translation.md）。
    /// プリセットに含めない。言語のモデルが入っているものだけ選べ、端末の状態で選べるものが変わるため（docs/preset.md）。
    public var autoTranslationLanguages: [String] {
        get { store.autoTranslationLanguages }
        set { store.autoTranslationLanguages = newValue }
    }

    /// 自動翻訳の対象外にした人のハンドル（`username@domain`）。対象外にした順（docs/auto-translation.md）。
    /// プリセットに含めない。値が設定ではなく、溜めたデータのため（docs/preset.md）。
    public var autoTranslationExcludedHandles: [String] {
        get { store.autoTranslationExcludedHandles }
        set { store.autoTranslationExcludedHandles = newValue }
    }

    /// 同じサーバーの人は、ログインしたアドレスのサーバー名を補ったハンドルで比べる。どのアカウントから見ても同じ人を同じハンドルで指すため。
    /// ユーザーのIDにアドレスと別のドメイン（`LOCAL_DOMAIN`）を使うサーバーでは、そのサーバーのアカウントで対象外にした同じサーバーの人が、ほかのサーバーのアカウントから見たハンドルと一致せず、そちらでは訳される。
    /// そろえるには`api/v2/instance`の`domain`を持ち回る必要があり、`Credential.handle(ofAcct:)`と同じく読んでいない。
    /// - Parameter localServer: ログインしているサーバーの名前。`acct`にサーバー名がないときに補う。
    public func isExcludedFromAutoTranslation(acct: String, localServer: String) -> Bool {
        let handle = UserHandle(acct: acct, localServer: localServer).fullAcct.lowercased()
        return autoTranslationExcludedHandles.contains { $0.lowercased() == handle }
    }

    public func setExcludedFromAutoTranslation(_ isExcluded: Bool, acct: String, localServer: String) {
        let handle = UserHandle(acct: acct, localServer: localServer).fullAcct
        autoTranslationExcludedHandles.removeAll { $0.lowercased() == handle.lowercased() }
        if isExcluded { autoTranslationExcludedHandles.append(handle) }
    }

    // MARK: 絵文字ごとの描き方

    /// 既定から描き方を変えたカスタム絵文字。変えた順（docs/animated-custom-emoji.mdの「絵文字ごとの描き方」）。
    /// プリセットに含めない。値が設定ではなく、溜めたデータのため（docs/preset.md）。
    public var customEmojiDisplayRules: [CustomEmojiDisplayRule] {
        get { store.customEmojiDisplayRules }
        set { store.customEmojiDisplayRules = newValue }
    }

    /// 文字を描くときに引く、絵文字ごとの描き方。サーバーの付いていない絵文字は、この設定のアカウントのサーバーの絵文字として引く。
    /// アカウントのない設定は、最後に表示を始めたアカウントのサーバーで引く。
    public var customEmojiDisplays: CustomEmojiDisplays {
        store.customEmojiDisplays(localServer: emojiLocalServer)
    }

    public func customEmojiDisplay(of emoji: CustomEmoji) -> CustomEmojiDisplay {
        customEmojiDisplays.display(of: emoji)
    }

    /// `emoji`の描き方を変える。既定（`plays`）にしたら、一覧から外す。ほかの描き方から変えたときは、一覧の位置を変えない。
    /// 新しいバージョンが足した描き方を選んだカスタム絵文字。一覧と詳細の画面で「このバージョンでは使えない値」として出し、選び直せるようにする（docs/settings-storage.md）。
    public var unavailableCustomEmojiDisplays: [CustomEmoji] {
        store.unavailableCustomEmojiDisplays
    }

    public func setCustomEmojiDisplay(_ display: CustomEmojiDisplay, of emoji: CustomEmoji) {
        guard let domain = emoji.domain ?? emojiLocalServer else { return }
        let id = CustomEmojiID(shortcode: emoji.shortcode, domain: domain)
        var rules = customEmojiDisplayRules
        if display == .plays {
            rules.removeAll { $0.id == id }
            // このバージョンが知らない描き方を選び直したときは、既定の描き方でもルールを外す（docs/settings-storage.md）。
            store.removeUnavailableCustomEmojiDisplay(of: id)
        } else if let index = rules.firstIndex(where: { $0.id == id }) {
            rules[index].display = display
            rules[index].url = emoji.url
            rules[index].staticUrl = emoji.staticUrl
        } else {
            rules.append(CustomEmojiDisplayRule(id: id, display: display, url: emoji.url, staticUrl: emoji.staticUrl))
        }
        guard rules != customEmojiDisplayRules else { return }
        customEmojiDisplayRules = rules
    }

    /// サーバーの付いていない絵文字を持つサーバー。アカウントのハンドル（`@username@server`）のサーバー。
    var emojiLocalServer: String? {
        guard let handle = account ?? store.lastPreferenceAccount, let at = handle.lastIndex(of: "@") else { return nil }
        let server = handle[handle.index(after: at)...]
        return server.isEmpty ? nil : String(server)
    }

    /// 自動翻訳の翻訳先の言語の識別子。nilならデバイスの言語（docs/auto-translation.md）。
    public var autoTranslationTarget: String? {
        get {
            switch value(Keys.autoTranslationTarget) {
            case .text(let identifier): return identifier
            case nil, .null: return nil
            default:
                noteUnreadable(Keys.autoTranslationTarget)
                return nil
            }
        }
        set { write(newValue.map(PresetValue.text) ?? .null, Keys.autoTranslationTarget) }
    }

    /// 自動翻訳の翻訳の方式（docs/auto-translation.md）。
    /// プリセットに含めない。Apple Intelligenceを使える端末だけ選べ、端末の状態で選べるものが変わるため（docs/preset.md）。
    public var autoTranslationStrategy: TranslationStrategy {
        get { store.autoTranslationStrategy }
        set { store.autoTranslationStrategy = newValue }
    }

    /// 届いた通知を、ステータスバーの場所に流す。
    public var showsStatusBarTicker: Bool {
        get { bool(Keys.showsStatusBarTicker, default: true) }
        set { write(.bool(newValue), Keys.showsStatusBarTicker) }
    }

    /// 最上部で新着に追従しているとき、新着を足してから最上部へ動かして見せるか。最上部より下で読んでいるときは、読んでいる位置を保つため動かさない。
    public var insertionMotion: InsertionMotion {
        get { choice(Keys.insertionMotion, default: .followsSystem) }
        set { write(.text(newValue.rawValue), Keys.insertionMotion) }
    }

    /// ボタンやリンクに付けるアクセントカラー。
    public var accentColor: AccentColorChoice {
        get { choice(Keys.accentColor, default: .blue) }
        set { write(.text(newValue.rawValue), Keys.accentColor) }
    }

    /// プロフィール画面の「投稿」に、返信とブーストを混ぜるか。どのアカウントのプロフィールにも効かせる。
    /// プリセットに含めない。設定の画面の外で、使っているうちに変わるため（docs/preset.md）。
    public var profilePostsFilter: ProfilePostsFilter {
        get { store.profilePostsFilter }
        set { store.profilePostsFilter = newValue }
    }

    /// 本文のURLのリンクを、既定のブラウザとアプリ内のSafariのどちらで開くか。
    public var linkBrowser: LinkBrowser {
        get { choice(Keys.linkBrowser, default: .inApp) }
        set { write(.text(newValue.rawValue), Keys.linkBrowser) }
    }

    /// 絵文字のパレットと補完で、肌の色を変えられる絵文字に付ける既定の肌の色。決まりはdocs/compose.mdの「絵文字の肌の色」にある。
    /// プリセットに含めない。設定の画面の外で、使っているうちに変わるため（docs/preset.md）。
    public var emojiSkinTone: EmojiSkinTone {
        get { store.emojiSkinTone }
        set { store.emojiSkinTone = newValue }
    }

    /// アプリ内のSafariを中くらいの高さで出すときのシートの高さ。
    /// 数でない値（NaNや無限大）は刻みに寄せられないので、持っていないときと同じく標準にする。
    public var inAppBrowserHeight: InAppBrowserHeight {
        get {
            guard let space = number(Keys.inAppBrowserSpaceAbove), space.isFinite else { return .standard }
            return InAppBrowserHeight(spaceAbove: space)
        }
        set { write(.number(newValue.spaceAbove), Keys.inAppBrowserSpaceAbove) }
    }

    /// アプリ内のSafariを最初から全画面で開くか。オフなら`inAppBrowserHeight`の高さで開く。
    public var opensInAppBrowserFullScreen: Bool {
        get { bool(Keys.opensInAppBrowserFullScreen, default: false) }
        set { write(.bool(newValue), Keys.opensInAppBrowserFullScreen) }
    }

    /// メニューの「ブースト」でブーストするときの公開範囲。
    public var reblogVisibility: ReblogVisibility {
        get { choice(Keys.reblogVisibility, default: .accountDefault) }
        set { write(.text(newValue.rawValue), Keys.reblogVisibility) }
    }

    /// 「外観」の「投稿」の選択肢。選択肢ごとに、プリセットの別々の値として持つ。
    public var appearance: AppearanceChoices {
        get { store.resolvedAppearance(in: presetID) }
        set {
            let current = AppearanceStorage.fields(of: appearance)
            for (field, value) in AppearanceStorage.fields(of: newValue) where current[field] != value {
                write(value, AppearanceStorage.key(field))
            }
        }
    }

    /// 「外観」の「投稿」の選択肢の今の値を、親から受け継いだ値と同じでも、読んでいるプリセットの値として書く。
    func pinAppearanceChoice(_ field: String) {
        write(AppearanceStorage.fields(of: appearance)[field] ?? .null, AppearanceStorage.key(field))
    }

    /// 「外観」の「投稿」と「外観」の「通知」の数値。キーは`AppearanceValue.id`。購読のために読む。
    public var appearanceValues: [String: Double] {
        Dictionary(uniqueKeysWithValues: Self.appearanceItems.map { ($0.id, value(of: $0)) })
    }

    private static let appearanceItems = AppearanceCatalog.values + NotificationAppearanceCatalog.values

    /// 範囲の外の値は、持っていないときと同じく既定値にする。
    public func value(of item: AppearanceValue) -> Double {
        guard let stored = number(Self.appearanceKey(item)) else { return item.defaultValue }
        guard item.range.contains(stored) else {
            noteUnreadable(Self.appearanceKey(item))
            return item.defaultValue
        }
        return stored
    }

    /// 範囲外の値は範囲内に丸めて保存する。数でない値（NaNや無限）は、行数などを整数に直すところで落ちるため、保存しない。
    public func setValue(_ value: Double, for item: AppearanceValue) {
        guard value.isFinite else { return }
        let clamped = min(max(Self.snapped(value, toMultipleOf: item.step), item.range.lowerBound), item.range.upperBound)
        write(.number(clamped), Self.appearanceKey(item))
    }

    /// 刻みの倍数との差が計算の誤差ほどしかない値を、その倍数にする。＋−（`Stepper`）は今の値に刻みを足すので、
    /// 0.1のように2進数で表せない刻みでは誤差が溜まり、既定値まで戻しても既定値と一致しなくなるため。打って入れた、倍数から離れた値は変えない。
    /// 小数の刻みは逆数（0.1なら10）で割って作る。刻みを掛けると、掛け算でも誤差が出るため。
    static func snapped(_ value: Double, toMultipleOf step: Double) -> Double {
        let steps = value / step
        let nearest = steps.rounded()
        guard abs(steps - nearest) < 1e-9 else { return value }
        return step < 1 ? nearest / (1 / step).rounded() : nearest * step
    }

    /// 読んでいるプリセットが変えた項目か。値が親と同じでも、変えた項目として扱う（docs/preset.md）。
    public func isModified(_ item: AppearanceValue) -> Bool {
        isModified(key: Self.appearanceKey(item))
    }

    public func isModified(_ choice: AppearanceChoice) -> Bool {
        isModified(key: AppearanceStorage.key(choice.field))
    }

    /// 変えたことを取り消し、親のプリセットの値に従わせる。
    public func reset(_ choice: AppearanceChoice) {
        reset(keys: [AppearanceStorage.key(choice.field)])
    }

    /// 「外観」の「投稿」の画面の、数値か選択肢のどれかを、読んでいるプリセットが変えたか。
    public func isModified(_ page: AppearancePage) -> Bool {
        page.values.contains(where: isModified) || page.choices.contains(where: isModified)
    }

    /// 「外観」の「投稿」の画面の数値と選択肢を、まとめて親のプリセットの値に従わせる。
    public func reset(_ page: AppearancePage) {
        reset(page.values)
        reset(keys: page.choices.map { AppearanceStorage.key($0.field) })
    }

    /// 「外観」の「投稿」の分類の、数値か選択肢のどれかを、読んでいるプリセットが変えたか。
    public func isAppearanceGroupModified(_ group: AppearanceGroup) -> Bool {
        group.values.contains(where: isModified) || AppearanceChoice.choices(inGroup: group.id).contains(where: isModified)
    }

    /// 分類の外に置く「スレッドで開いた投稿はすべて表示」を、読んでいるプリセットが変えたか。
    public var isRevealsAllPartsInThreadModified: Bool {
        isModified(key: AppearanceStorage.key(AppearanceStorage.revealsAllPartsInThread))
    }

    public func resetRevealsAllPartsInThread() {
        reset(keys: [AppearanceStorage.key(AppearanceStorage.revealsAllPartsInThread)])
    }

    public var isAppearanceModified: Bool {
        Self.postAppearanceKeys.contains { isModified(key: $0) } || isPostLayoutModified
    }

    /// 「外観」の「投稿」の数値と選択肢とレイアウトを、すべて親のプリセットの値に従わせる。「外観」の「引用」に並べる項目は変えない。
    public func resetAppearance() {
        reset(keys: Self.postAppearanceKeys + [Keys.postLayout])
    }

    /// 「外観」の「投稿」に並べる数値と選択肢の保存の名前。「外観」の「引用」と「外観」の「通知」に並べる項目は除く。
    static var postAppearanceKeys: [String] {
        let otherKeys = Set(quoteAppearanceKeys + notificationChoiceKeys + globalAppearanceKeys)
        return (AppearanceCatalog.values.map(appearanceKey) + AppearanceStorage.fieldNames.map(AppearanceStorage.key)).filter { !otherKeys.contains($0) }
    }

    /// 「外観」の「通知」に並べる選択肢の保存の名前。
    static var notificationChoiceKeys: [String] {
        NotificationAppearancePage.all.flatMap(\.choices).map { AppearanceStorage.key($0.field) }
    }

    /// 「全体」に並べる数値と選択肢の保存の名前。
    static var globalAppearanceKeys: [String] {
        AppearancePage.global.values.map(appearanceKey) + AppearancePage.global.choices.map { AppearanceStorage.key($0.field) }
    }

    /// 「外観」の「引用」に並べる数値と選択肢の保存の名前。
    static var quoteAppearanceKeys: [String] {
        AppearancePage.quoteValues.map(appearanceKey) + AppearancePage.quoteChoices.map { AppearanceStorage.key($0.field) }
    }

    /// 「外観」の「引用」の数値と選択肢とレイアウトのどれかを、読んでいるプリセットが変えたか。
    public var isQuoteAppearanceModified: Bool {
        Self.quoteAppearanceKeys.contains { isModified(key: $0) } || isQuoteLayoutModified
    }

    /// 「外観」の「引用」の数値と選択肢とレイアウトを、すべて親のプリセットの値に従わせる。
    public func resetQuoteAppearance() {
        reset(keys: Self.quoteAppearanceKeys + [Keys.quoteLayout])
    }

    /// 投稿のレイアウトを、読んでいるプリセットが変えたか。
    public var isPostLayoutModified: Bool {
        isModified(key: Keys.postLayout)
    }

    /// 投稿のレイアウトを、親のプリセットの値に従わせる。
    public func resetPostLayout() {
        reset(keys: [Keys.postLayout])
    }

    /// 「外観」の「通知」の数値と選択肢のどれかを、読んでいるプリセットが変えたか。
    public var isNotificationAppearanceModified: Bool {
        NotificationAppearanceCatalog.values.contains(where: isModified) || Self.notificationChoiceKeys.contains { isModified(key: $0) } || isNotificationLayoutModified
    }

    /// 「外観」の「通知」の数値と選択肢とレイアウトを、すべて親のプリセットの値に従わせる。
    public func resetNotificationAppearance() {
        reset(NotificationAppearanceCatalog.values)
        reset(keys: Self.notificationChoiceKeys + [Keys.notificationLayout])
    }

    /// 「外観」の「通知」の画面の数値と選択肢を、親のプリセットの値に従わせる。
    public func reset(_ page: NotificationAppearancePage) {
        reset(page.values)
        reset(keys: page.choices.map { AppearanceStorage.key($0.field) })
    }

    /// 引用のレイアウトを、読んでいるプリセットが変えたか。
    public var isQuoteLayoutModified: Bool {
        isModified(key: Keys.quoteLayout)
    }

    /// 引用のレイアウトを、親のプリセットの値に従わせる。
    public func resetQuoteLayout() {
        reset(keys: [Keys.quoteLayout])
    }

    /// 通知のレイアウトを、読んでいるプリセットが変えたか。
    public var isNotificationLayoutModified: Bool {
        isModified(key: Keys.notificationLayout)
    }

    /// 通知のレイアウトを、親のプリセットの値に従わせる。
    public func resetNotificationLayout() {
        reset(keys: [Keys.notificationLayout])
    }

    /// 項目を、親のプリセットの値に従わせる。
    public func reset(_ items: [AppearanceValue]) {
        reset(keys: items.map(Self.appearanceKey))
    }

    // MARK: タブ（プリセットに含めない。アカウントに固有のため）

    /// アカウントごとのタブの並び。キーはアカウントのハンドル。保存していないアカウントは既定の並びを使う。
    public var tabLayouts: [String: MenuLayout<TabItem>] { store.tabLayouts }

    /// - Parameter account: アカウントのハンドル（`Credential.handle`）。
    public func tabLayout(for account: String) -> MenuLayout<TabItem> {
        store.tabLayouts[account] ?? TabItem.defaultLayout
    }

    public func setTabLayout(_ layout: MenuLayout<TabItem>, for account: String) {
        store.setTabLayout(layout, for: account)
    }

    public func switchTabItem(for account: String) -> TabItem? {
        store.switchTabItems[account]
    }

    public func setSwitchTabItem(_ item: TabItem, for account: String) {
        store.setSwitchTabItem(item, for: account)
    }

    public func shownTabItem(for account: String) -> TabItem? {
        store.shownTabItems[account]
    }

    public func setShownTabItem(_ item: TabItem, for account: String) {
        store.setShownTabItem(item, for: account)
    }

    // MARK: アニメーション

    /// アバターのアニメーションを再生するか。「アカウント設定に従う」（nil）なら、表示しているアカウントのサーバーの設定（`serverAutoplaysAnimations`）に従う。
    public var animatesAvatars: Bool {
        get { appearance.animatesAvatars ?? serverAutoplaysAnimations }
        set { appearance.animatesAvatars = newValue }
    }

    /// カスタム絵文字のアニメーションを再生するか。「アカウント設定に従う」（nil）なら、表示しているアカウントのサーバーの設定（`serverAutoplaysAnimations`）に従う。
    public var animatesCustomEmojis: Bool {
        get { appearance.animatesCustomEmojis ?? serverAutoplaysAnimations }
        set { appearance.animatesCustomEmojis = newValue }
    }

    /// 表示しているアカウントの、サーバーの設定「アニメーションGIFを自動再生する」（`reading:autoplay:gifs`）。
    /// アカウントの設定は、そのアカウントのキャッシュした値を読む。アプリの設定は、最後に表示を始めたアカウントの値を読む。
    /// 読めた値をキャッシュしていないアカウントでは、Mastodonの既定と同じくfalseにする。
    public var serverAutoplaysAnimations: Bool {
        guard let account else { return store.lastServerAutoplaysAnimations }
        return store.serverAnimationAutoplays[account] ?? false
    }

    // MARK: メディアの表示

    /// 添付ファイルを、開く前にぼかすか。「アカウント設定に従う」（nil）なら、表示しているアカウントのサーバーの設定（`serverMediaDisplay`）に従う。
    public var mediaDisplay: MediaDisplay {
        get { appearance.mediaDisplay ?? serverMediaDisplay }
        set { appearance.mediaDisplay = newValue }
    }

    /// 表示しているアカウントの、サーバーの設定「メディアの表示」（`reading:expand:media`）。読み方は`serverAutoplaysAnimations`と同じ。
    /// 読めた値をキャッシュしていないアカウントでは、Mastodonの既定と同じく閲覧注意だけ隠す。
    public var serverMediaDisplay: MediaDisplay {
        guard let account else { return store.lastServerMediaDisplay }
        return store.serverMediaDisplays[account] ?? .hidesSensitive
    }

    /// 読めたサーバーの値をキャッシュする。表示しているアカウントの値なら、すぐ従う。
    public func rememberServerMediaDisplay(_ display: MediaDisplay, of account: String) {
        store.rememberServerMediaDisplay(display, of: account)
    }

    /// 表示を始めるアカウントの、キャッシュしたサーバーの値に従う。
    public func followServerPreferences(of account: String) {
        store.followServerPreferences(of: account)
    }

    /// 読めたサーバーの値をキャッシュする。表示しているアカウントの値なら、すぐ従う。
    public func rememberServerAnimations(_ autoplays: Bool, of account: String) {
        store.rememberServerAnimations(autoplays, of: account)
    }

    /// ログアウトしたアカウントの並び、最後に開いた項目、キャッシュしたサーバーの値、プリセットの割り当てを忘れる。保存したキーは`AccountScopedDefaults.removeData`が消す。
    func forgetAccount(_ account: String) {
        store.forgetAccount(account)
    }

    // MARK: 操作

    /// 投稿を長押しして出すメニューの並び。通知のメニューもこれで組む。
    public var statusMenuLayout: MenuLayout<StatusMenuItem> {
        get { layout(Keys.statusMenuLayout, default: StatusMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.statusMenuLayout) }
    }

    /// 投稿のメニューの中に、ユーザーごとのサブメニューとして出すメニューの並び。
    public var userMenuLayout: MenuLayout<UserMenuItem> {
        get { layout(Keys.userMenuLayout, default: UserMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.userMenuLayout) }
    }

    /// 本文のURLのリンクを長押しして出すメニューの並び。メンションはユーザーのメニューで出す。
    public var linkMenuLayout: MenuLayout<LinkMenuItem> {
        get { layout(Keys.linkMenuLayout, default: LinkMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.linkMenuLayout) }
    }

    /// ほかのサービスの投稿（Xの投稿のカードなど）を長押しして出すメニューの並び。
    public var externalPostMenuLayout: MenuLayout<ExternalPostMenuItem> {
        get { layout(Keys.externalPostMenuLayout, default: ExternalPostMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.externalPostMenuLayout) }
    }

    /// プロフィールの表示名、自己紹介、補足情報の行を長押しして出すメニューの並び。
    public var profileTextMenuLayout: MenuLayout<ProfileTextMenuItem> {
        get { layout(Keys.profileTextMenuLayout, default: ProfileTextMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.profileTextMenuLayout) }
    }

    public var customEmojiMenuLayout: MenuLayout<CustomEmojiMenuItem> {
        get { layout(Keys.customEmojiMenuLayout, default: CustomEmojiMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.customEmojiMenuLayout) }
    }

    /// 本文のハッシュタグを長押しして出すメニューの並び。
    public var hashtagMenuLayout: MenuLayout<HashtagMenuItem> {
        get { layout(Keys.hashtagMenuLayout, default: HashtagMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.hashtagMenuLayout) }
    }

    /// 投稿の絵文字のリアクションのボタンを長押しして出すメニューの並び。
    public var reactionMenuLayout: MenuLayout<ReactionMenuItem> {
        get { layout(Keys.reactionMenuLayout, default: ReactionMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.reactionMenuLayout) }
    }

    /// メディアを長押ししたときと、ビューアのメニューの並び。
    public var mediaMenuLayout: MenuLayout<MediaMenuItem> {
        get { layout(Keys.mediaMenuLayout, default: MediaMenuItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.mediaMenuLayout) }
    }

    /// 投稿の行をタップ、長押ししたときの操作。決まりはdocs/object-actions.mdにある。
    public var statusActions: ObjectActions<StatusMenuItem> {
        get { actions(Keys.statusActions) }
        set { writeActions(newValue, Keys.statusActions) }
    }

    /// 引用のカードをタップ、長押ししたときの操作。項目は投稿のメニューから選ぶ。
    public var quotedStatusActions: ObjectActions<StatusMenuItem> {
        get { actions(Keys.quotedStatusActions) }
        set { writeActions(newValue, Keys.quotedStatusActions) }
    }

    /// 通知の行をタップ、長押ししたときの操作。項目は投稿のメニューから選ぶ。
    public var notificationActions: ObjectActions<StatusMenuItem> {
        get { actions(Keys.notificationActions) }
        set { writeActions(newValue, Keys.notificationActions) }
    }

    /// アバター、「〜がブースト」の行、人のリストの行、メンションをタップ、長押ししたときの操作。
    public var userActions: ObjectActions<UserMenuItem> {
        get { actions(Keys.userActions) }
        set { writeActions(newValue, Keys.userActions) }
    }

    /// URLのリンク、リンクカードをタップ、長押ししたときの操作。
    public var linkActions: ObjectActions<LinkMenuItem> {
        get { actions(Keys.linkActions) }
        set { writeActions(newValue, Keys.linkActions) }
    }

    /// ほかのサービスの投稿（Xの投稿のカードなど）をタップ、長押ししたときの操作。
    public var externalPostActions: ObjectActions<ExternalPostMenuItem> {
        get { actions(Keys.externalPostActions) }
        set { writeActions(newValue, Keys.externalPostActions) }
    }

    /// ハッシュタグをタップ、長押ししたときの操作。
    public var hashtagActions: ObjectActions<HashtagMenuItem> {
        get { actions(Keys.hashtagActions) }
        set { writeActions(newValue, Keys.hashtagActions) }
    }

    /// 投稿の絵文字のリアクションのボタンをタップ、長押ししたときの操作。
    public var reactionActions: ObjectActions<ReactionMenuItem> {
        get { actions(Keys.reactionActions) }
        set { writeActions(newValue, Keys.reactionActions) }
    }

    /// サムネイル、リンクカードの画像、プロフィールの画像をタップ、長押ししたときの操作。ビューアの中は含めない。
    public var mediaActions: ObjectActions<MediaMenuItem> {
        get { actions(Keys.mediaActions) }
        set { writeActions(newValue, Keys.mediaActions) }
    }

    /// アクションバーに並べるボタンの並び。決まりはdocs/post-action-bar.mdにある。
    /// 投稿の行のレイアウト。プリセットが持つ設定の値の1つ（docs/post-layout.mdの「プリセットとの関係」）。
    /// 持っていなければ、親の組み込みのプリセットのレイアウト（標準なら`PostLayout.standard`）。読めない値は、持っていないときと同じにする。
    public var postLayout: PostLayout {
        get {
            let (layout, parsed) = storedLayout(Keys.postLayout, parsed: parsedPostLayout, default: .standard)
            parsedPostLayout = parsed
            return layout
        }
        set { replaceLayout(newValue) }
    }

    /// 通知の行のレイアウト。プリセットが持つ設定の値の1つ（docs/notification-layout.mdの「プリセットとの関係」）。
    /// 持っていなければ、組み込みのレイアウト。読めない値は、持っていないときと同じにする。
    public var notificationLayout: NotificationLayout {
        get {
            let (layout, parsed) = storedLayout(Keys.notificationLayout, parsed: parsedNotificationLayout, default: .standard)
            parsedNotificationLayout = parsed
            return layout
        }
        set { replaceLayout(newValue) }
    }

    /// 引用のカードとXの投稿のカードのレイアウト。プリセットが持つ設定の値の1つ（docs/quote-layout.mdの「プリセットとの関係」）。
    /// 持っていなければ、組み込みのレイアウト。読めない値は、持っていないときと同じにする。
    public var quoteLayout: QuoteLayout {
        get {
            let (layout, parsed) = storedLayout(Keys.quoteLayout, parsed: parsedQuoteLayout, default: .standard)
            parsedQuoteLayout = parsed
            return layout
        }
        set { replaceLayout(newValue) }
    }

    /// 最後に読んだレイアウトの文字列と、読んだ結果。行を組むたびに読むので、同じ文字列はもう一度読まない。
    /// 編集画面で値を変えるたびに文字列が変わるので、前に読んだものは残さない。
    @ObservationIgnored private var parsedPostLayout: (json: String, layout: PostLayout)?
    @ObservationIgnored private var parsedNotificationLayout: (json: String, layout: NotificationLayout)?
    @ObservationIgnored private var parsedQuoteLayout: (json: String, layout: QuoteLayout)?

    /// `key`に持つレイアウトと、次に読むときに使う読んだ結果。
    private func storedLayout<Part>(_ key: String, parsed: (json: String, layout: PartLayout<Part>)?, default fallback: PartLayout<Part>) -> (PartLayout<Part>, (json: String, layout: PartLayout<Part>)?) {
        switch value(key) {
        case .text(let json):
            if let parsed, parsed.json == json { return (parsed.layout, parsed) }
            guard case .success(let read) = PostLayoutFile.read(Data(json.utf8), as: Part.self) else {
                noteUnreadable(key)
                return (fallback, parsed)
            }
            let layout = read.withoutKeys
            return (layout, (json, layout))
        case nil: return (fallback, parsed)
        default:
            noteUnreadable(key)
            return (fallback, parsed)
        }
    }

    // MARK: レイアウトの子ごとの値（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）

    /// 読んでいるプリセットのレイアウトの、保存した値。コンテナと空白のIDも含む。編集画面は、これが変わったらツリーを再読み込みする（`PartLayoutTree.refreshed(to:)`）。
    public func layoutStoredValue<Part: LayoutPart>(_: Part.Type) -> PresetValue? {
        value(Part.presetKey)
    }

    /// 編集画面で直す、読んでいるプリセットのレイアウトのツリー。コンテナと空白は、プリセットに保存したIDを持つ。
    public func layoutTree<Part: LayoutPart>(_: Part.Type) -> PartLayoutTree<Part> {
        LayeredLayoutValue.tree(value(Part.presetKey), as: Part.self)
    }

    /// 編集画面で直したツリーを保存する。親から変わった値を、このプリセットが変えた値にする。
    /// - Returns: IDのなかったコンテナと空白に、保存したIDを振ったツリー。編集画面は、このツリーで続けて直す。
    @discardableResult
    public func setLayoutTree<Part: LayoutPart>(_ tree: PartLayoutTree<Part>) -> PartLayoutTree<Part> {
        var saved = tree
        writeLayout(Part.self) { id, library in
            let (own, parent) = Self.layoutLayers(Part.self, in: id, library: library)
            let old = own?.resolved(over: parent) ?? parent
            let keyed = tree.assigningKeys(prefix: Self.layoutKeyPrefix(of: id), used: Self.lastLayoutKeyNumber(Part.self, of: id, in: library))
            saved = keyed
            let stored = PartLayoutTree(keyed.layout)
            let refs = stored.refs
            let changed = old.changedValues(to: keyed)
            let modified = (own?.modified ?? []).union(changed).filter { refs.contains($0.node) }
            var value = LayoutStoredValue(tree: stored, modified: modified)
            // 読めない値は、使う人が変えたものを外し、残った子の分を持ち続ける。
            value.unavailableValues = (own?.unavailableValues ?? .init()).removing(changed).keeping(nodes: refs)
            return value
        }
        return saved
    }

    /// レイアウトを丸ごと置き換える。値は、すべてこのプリセットが変えた値にする。置き換えたレイアウトを、親の値に替えずに出すため。
    private func replaceLayout<Part: LayoutPart>(_ layout: PartLayout<Part>) {
        writeLayout(Part.self) { id, library in
            let tree = PartLayoutTree(layout.withoutKeys).assigningKeys(prefix: Self.layoutKeyPrefix(of: id), used: Self.lastLayoutKeyNumber(Part.self, of: id, in: library))
            return LayoutStoredValue(tree: tree, modified: tree.values { _ in true })
        }
    }

    /// 保存の形の文字列（`LayoutStoredValue`）を、読んでいるプリセットのレイアウトにする。書いてある値がこのプリセットの変えた値になり、書いていない値は親のプリセットに従う。
    /// IDのないコンテナと空白には、このプリセットのIDを振るので、親のプリセットのコンテナには従わない。読めなければfalseを返し、何も変えない。
    /// 保存する形と、親の値で埋めた読む形は、書いた文字列より大きくなることがある（インデント、ID、親から埋めた値など）。どちらかが上限を超えて読み戻せなければ標準に戻ってしまうので、そのときも書かない。
    func setLayoutText<Part: LayoutPart>(_ text: String, as _: Part.Type) -> Bool {
        writeLayout(Part.self) { id, library throws(PresetError) in
            guard let stored = LayoutStoredValue<Part>(text: text, keyPrefix: Self.layoutKeyPrefix(of: id), usedKeyNumber: Self.lastLayoutKeyNumber(Part.self, of: id, in: library)),
                  LayoutStoredValue<Part>(text: stored.text) != nil else { throw .invalidValue }
            let resolved = stored.resolved(over: Self.layoutLayers(Part.self, in: id, library: library).parent)
            guard case .success = PostLayoutFile.read(PostLayoutFile.write(resolved.layout), as: Part.self) else { throw .invalidValue }
            return stored
        }
    }

    /// 読んでいるプリセットが変えたレイアウトの値。
    public func layoutValueModifications<Part: LayoutPart>(_: Part.Type) -> LayoutValueModifications<Part> {
        let preset = presetID
        store.track(Part.presetKey, in: preset)
        let library = store.library
        guard case .user = preset else { return .none }
        let (own, parent) = Self.layoutLayers(Part.self, in: preset, library: library)
        let inherited = parent.values { _ in true }
        guard let own else { return LayoutValueModifications(modified: [], inherited: inherited, modifiedNodes: []) }
        let present = own.tree.refs
        let inheritedNodes = Set(inherited.map(\.node))
        return LayoutValueModifications(
            modified: own.modified.filter { inherited.contains($0) && present.contains($0.node) },
            inherited: inherited,
            modifiedNodes: Set(own.modified.map(\.node).filter { inheritedNodes.contains($0) && present.contains($0) })
        )
    }

    /// 読んでいるプリセットのレイアウトの、このバージョンが読めない値（docs/settings-storage.md）。編集画面は、その値を「このバージョンでは使えない値」として出す。
    public func layoutUnavailableValues<Part: LayoutPart>(_: Part.Type) -> Set<LayoutValueRef<Part>> {
        let preset = presetID
        store.track(Part.presetKey, in: preset)
        return Self.unavailableLayoutValues(Part.self, in: preset, library: store.library)
    }

    /// `id`のプリセットが読むレイアウトの、このバージョンが読めない値。親のプリセットの読めない値も、近いプリセットが変えていなければ受け継ぐ。
    private static func unavailableLayoutValues<Part: LayoutPart>(_: Part.Type, in id: PresetID, library: PresetLibrary) -> Set<LayoutValueRef<Part>> {
        var unavailable: Set<LayoutValueRef<Part>> = []
        var overridden: Set<LayoutValueRef<Part>> = []
        for preset in [id] + library.ancestors(of: id) {
            guard case .user(let number) = preset, case .text(let text)? = library.userPreset(number)?.values[Part.presetKey],
                  let stored = LayoutStoredValue<Part>(text: text) else { continue }
            unavailable.formUnion(stored.unavailableValues.refs.subtracting(overridden))
            overridden.formUnion(stored.modified.union(stored.unavailableValues.refs))
        }
        return unavailable
    }

    /// このバージョンが読めない値を、使う人が選び直した今のツリーの値にする。`setLayoutTree`で選んだ値を保存したあとに呼ぶ。
    /// 選んだ値が親の値と同じだと、`setLayoutTree`は変えた値と見ないので、読めない値が残ってしまう。ここで変えた値にして書く。親のプリセットから受け継いだ読めない値も、このプリセットの変えた値にして上書きする。
    public func replaceUnavailableLayoutValues<Part: LayoutPart>(_ values: Set<LayoutValueRef<Part>>) {
        let preset = presetID
        let library = store.library
        let (own, parent) = Self.layoutLayers(Part.self, in: preset, library: library)
        guard !values.isEmpty, let own, !Self.unavailableLayoutValues(Part.self, in: preset, library: library).isDisjoint(with: values) else { return }
        // 保存したツリーは、書いていない値が既定のままなので、親に従わせて画面に出していた値にしてから書く。
        let tree = own.resolved(over: parent)
        var value = LayoutStoredValue(tree: tree, modified: own.modified.union(values).filter(tree.holds))
        value.unavailableValues = own.unavailableValues.removing(values)
        write(.text(value.text), Part.presetKey)
    }

    /// レイアウトの値を、親のプリセットのレイアウトの同じ子の値に従わせる。変えた値がなくなり、ツリーの形も親と同じなら、レイアウトを変えていない状態に戻す。
    public func resetLayoutValues<Part: LayoutPart>(_ values: Set<LayoutValueRef<Part>>) {
        let preset = presetID
        guard case .user = preset, !values.isEmpty else { return }
        let (own, parent) = Self.layoutLayers(Part.self, in: preset, library: store.library)
        guard let own else { return }
        // 保存したツリーは、書いていない値（種類など）が既定のままなので、親に従わせてから戻す。既定の種類のまま戻すと、値をコピーするときに種類に合わせて直され、ほかの変えた値まで変わるため。
        let tree = own.resolved(over: parent).resetting(values, to: parent)
        // 種類を戻してグリッドでなくなったコンテナの列のように、持たなくなった値は書けないので、変えた値から外す。
        let modified = own.modified.subtracting(values).filter(tree.holds)
        let unavailable = own.unavailableValues.removing(values).keeping(nodes: tree.refs)
        if modified.isEmpty, unavailable.isEmpty, tree.hasSameShape(as: parent) {
            reset(keys: [Part.presetKey])
        } else {
            var value = LayoutStoredValue(tree: tree, modified: modified)
            value.unavailableValues = unavailable
            write(.text(value.text), Part.presetKey)
        }
    }

    /// `nodes`の子の、変えたレイアウトの値をすべて親のプリセットに従わせる。部品の行やコンテナの行の長押しで戻すときに使う。
    /// 親のレイアウトに同じ子があれば、画面で点を出す値（`layoutValueModifications`）ではなく、その子の保存した変えた値のすべてを戻す。親の同じ子が持たない値（グリッドにしたコンテナの列など）もフラグを消さないと、親と同じ形に戻ってもレイアウトを変えたままになるため。
    /// 親のレイアウトにない子（親が置いていない部品など）の値は戻さない。戻す先がなく、フラグだけが消えて、あとで親が同じコンポーネントを置くと親の値に替わってしまうため。
    public func resetLayoutValues<Part: LayoutPart>(of nodes: Set<LayoutNodeRef<Part>>) {
        let modifications = layoutValueModifications(Part.self)
        guard case .user = presetID, let own = Self.layoutLayers(Part.self, in: presetID, library: store.library).own else { return }
        resetLayoutValues(own.modified.filter { nodes.contains($0.node) && modifications.canFollowParent($0.node) })
    }

    /// `id`のプリセットが保存したレイアウトと、親のプリセットの読むレイアウトのツリー。
    private static func layoutLayers<Part: LayoutPart>(_: Part.Type, in id: PresetID, library: PresetLibrary) -> (own: LayoutStoredValue<Part>?, parent: PartLayoutTree<Part>) {
        guard case .user(let number) = id, let preset = library.userPreset(number) else {
            return (nil, LayeredLayoutValue.tree(library.value(forKey: Part.presetKey, in: id), as: Part.self))
        }
        let parent = LayeredLayoutValue.tree(library.value(forKey: Part.presetKey, in: preset.parent), as: Part.self)
        guard case .text(let text)? = preset.values[Part.presetKey] else { return (nil, parent) }
        return (LayoutStoredValue(text: text), parent)
    }

    /// マイプリセットに保存したレイアウトのどれかが持つ、`id`のプリセットで作ったIDの番号の最大。
    /// 子のプリセットは親で作ったコンテナのIDを持ち続けるので、親がそのコンテナを消しても、番号を使い回すと子が関係のないコンテナに従う。
    private static func lastLayoutKeyNumber<Part: LayoutPart>(_: Part.Type, of id: PresetID, in library: PresetLibrary) -> Int {
        let prefix = layoutKeyPrefix(of: id)
        return library.userPresets.compactMap { preset -> Int? in
            guard case .text(let text)? = preset.values[Part.presetKey] else { return nil }
            return LayoutStoredValue<Part>(text: text)?.tree.lastKeyNumber(prefix: prefix)
        }.max() ?? 0
    }

    /// `id`のプリセットで作ったコンテナと空白のIDの頭。親のプリセットがあとから作るコンテナのIDと重ならないよう、プリセットの番号を入れる。
    private static func layoutKeyPrefix(of id: PresetID) -> String {
        switch id {
        case .user(let number): "\(number)."
        case .builtIn(let builtIn): "\(builtIn.rawValue)."
        }
    }

    /// レイアウトの値を、編集するプリセットに保存する。組み込みのプリセットを使っていれば、ほかの値と同じく、それを親にしたプリセットを作って切り替える。
    /// `make`は、保存するプリセットと、作ったあとのライブラリから、保存する値を作る。IDの頭と、変えた値を決めるのに、保存するプリセットが要るため。
    /// - Returns: 書いたか。`make`が投げたら、プリセットを作ることも含めて何も変えない。
    @discardableResult
    private func writeLayout<Part: LayoutPart>(_: Part.Type, _ make: (PresetID, PresetLibrary) throws(PresetError) -> LayoutStoredValue<Part>) -> Bool {
        var created: PresetID?
        var written = false
        store.updateLibrary { library throws(PresetError) in
            let id: PresetID
            switch target {
            case .scope(let scope):
                let before = library.preset(for: scope)
                id = try library.editableTarget(for: scope)
                created = id == before ? nil : id
            case .preset(let preset):
                id = preset
            }
            try library.setValue(.text(make(id, library).text), forKey: Part.presetKey, in: id)
            written = true
        }
        if written, let created { onPresetCreated?(created) }
        return written
    }

    /// プリセットに持つ、レイアウトの文字列。
    nonisolated static func storedText<Part>(of layout: PartLayout<Part>) -> String {
        String(decoding: PostLayoutFile.write(layout), as: UTF8.self)
    }

    /// レイアウトの間隔の段の長さ。プリセットの親をたどった先の組み込みのプリセットの段に従う（docs/post-layout.md）。
    public func layoutSpacing(_ level: SpacingScale.Level) -> Double {
        let preset = presetID
        let root = store.library.ancestors(of: preset).last ?? preset
        guard case .builtIn(let builtIn) = root else { return level.value() }
        return builtIn.spacing?[level] ?? level.value()
    }

    public var postActionBarLayout: MenuLayout<PostActionBarItem> {
        get { layout(Keys.postActionBarLayout, default: PostActionBarItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.postActionBarLayout) }
    }

    /// 投稿を右にスワイプして出すボタンの並び（行の先頭の側）。決まりはdocs/object-actions.mdの「投稿のスワイプ」にある。
    public var postLeadingSwipeLayout: MenuLayout<PostSwipeItem> {
        get { layout(Keys.postLeadingSwipeLayout, default: PostSwipeItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.postLeadingSwipeLayout) }
    }

    /// 投稿を左にスワイプして出すボタンの並び（行の末尾の側）。
    public var postTrailingSwipeLayout: MenuLayout<PostSwipeItem> {
        get { layout(Keys.postTrailingSwipeLayout, default: PostSwipeItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.postTrailingSwipeLayout) }
    }

    /// 投稿のタップ、長押し、スワイプのどれかに「アクションバーを開く」を割り当てているか。
    public var opensActionBarByGesture: Bool {
        statusActions.tap == .actionBar || statusActions.longPress == .actionBar
            || postLeadingSwipeLayout.swipeItems.contains(.actionBar) || postTrailingSwipeLayout.swipeItems.contains(.actionBar)
    }

    /// アクションバーを出している投稿のメニューに、アクションバーに並べた項目も出すか。決まりはdocs/post-action-bar.mdにある。
    public var showsActionBarItemsInMenu: Bool {
        get { bool(Keys.showsActionBarItemsInMenu, default: false) }
        set { write(.bool(newValue), Keys.showsActionBarItemsInMenu) }
    }

    /// アクションバーを出している投稿のメニューに、アクションバーのボタンの長押しで出す項目も出すか。
    public var showsActionBarLongPressItemsInMenu: Bool {
        get { bool(Keys.showsActionBarLongPressItemsInMenu, default: false) }
        set { write(.bool(newValue), Keys.showsActionBarLongPressItemsInMenu) }
    }

    /// 投稿欄の部品を足す項目の並び。どれをツールバーに常に出し、どれを＋のメニューに入れるか。
    public var composeToolLayout: MenuLayout<ComposeToolItem> {
        get { layout(Keys.composeToolLayout, default: ComposeToolItem.defaultLayout) }
        set { write(.list(newValue.tokens), Keys.composeToolLayout) }
    }

    /// 切り替えタブのメニューに、タブの設定の画面を開く「カスタマイズ」を出す。タブの並びの項目はどれもタブになるため、並びに載せず、ここで出すかを決める。
    /// 決まりはdocs/tabs.mdにある。プリセットに含めない。「タブ」の画面に置くため（docs/preset.md）。
    public var showsTabMenuCustomize: Bool {
        get { store.showsTabMenuCustomize }
        set { store.showsTabMenuCustomize = newValue }
    }

    /// 「外観」の「投稿」の見本で、基本の投稿に足す要素。プリセットに含めず、アプリ全体で1つ保存する（docs/appearance.mdの「見本の選び方」）。
    public var appearanceSampleElements: Set<AppearanceSampleElement> {
        get { store.appearanceSampleElements }
        set { store.appearanceSampleElements = newValue }
    }

    /// 書いていないときに、空の投稿欄を隠す。書くときは、タイムラインの右上のボタンで出す。
    /// 下書きや返信先があるときは、残っていると分かるよう隠さない。
    public var hidesEmptyComposeBar: Bool {
        get { bool(Keys.hidesEmptyComposeBar, default: false) }
        set { write(.bool(newValue), Keys.hidesEmptyComposeBar) }
    }

    /// 書いていないときも投稿欄を細いカプセルに折りたたまず、書いているときの形で出しておく。
    /// 折りたたむのはタイムラインを広く使うためで、画面の広いMacやiPadでは、選択した投稿欄が広がって、選択した位置にボタンが来てしまうのを避けたいため。
    /// 既定は初期化子で渡す。Macでは、書き始めても欄がその場で広がるので、既定で折りたたまない。
    public var keepsComposeBarOpen: Bool {
        get { bool(Keys.keepsComposeBarOpen, default: store.keepsComposeBarOpenByDefault) }
        set { write(.bool(newValue), Keys.keepsComposeBarOpen) }
    }

    /// 送る前に画像を縮める大きさ。選んだ大きさに収まる画像は元のまま送る。
    /// iPhoneの標準の写真（4032×3024）と動画（1080p）はそのまま送られ、それより大きな写真と4Kの動画だけが縮む。
    public var imageUploadSize: ImageUploadSize {
        get { choice(Keys.imageUploadSize, default: .long4096) }
        set { write(.text(newValue.rawValue), Keys.imageUploadSize) }
    }

    /// 送る前に動画を縮める大きさ。選んだ大きさに収まる動画は元のまま送る。
    public var videoUploadSize: VideoUploadSize {
        get { choice(Keys.videoUploadSize, default: .p1080) }
        set { write(.text(newValue.rawValue), Keys.videoUploadSize) }
    }

    /// ビューアの外（タイムライン、プロフィール、リンクカード、投稿欄のサムネイルなど）で、HDRのメディアを描く明るさ。
    public var mediaDynamicRange: MediaDynamicRange {
        get { choice(Keys.mediaDynamicRange, default: .standard) }
        set { write(.text(newValue.rawValue), Keys.mediaDynamicRange) }
    }

    /// ビューアで、HDRのメディアを描く明るさ。
    public var viewerMediaDynamicRange: MediaDynamicRange {
        get { choice(Keys.viewerMediaDynamicRange, default: .constrainedHigh) }
        set { write(.text(newValue.rawValue), Keys.viewerMediaDynamicRange) }
    }

    // MARK: 読み書き

    func value(_ key: String) -> PresetValue? {
        assert(SettingKeyRegistry.isRegistered(key), "設定のキーを登録していない（SettingKeyRegistry）: \(key)")
        if let readProbe, readProbe.key == key { return readProbe.value }
        let entry = reads[key] ?? {
            let entry = store.readEntry(key, for: target)
            reads[key] = entry
            return entry
        }()
        return store.read(entry)
    }

    /// キーだけで読み取り先を引く。選び直しはストアがこの読み取り先へ知らせるので、値を読むたびにプリセットを選び直して購読する必要がない。
    @ObservationIgnored private var reads: [String: SettingsStore.ReadEntry] = [:]

    /// `canRead(_:forKey:by:)`で、保存していない値を読ませている間だけ持つ。
    @ObservationIgnored private var readProbe: (key: String, value: PresetValue, isUnreadable: Bool)?

    /// 読めない値を、持っていないときと同じく既定値にしたことを、`canRead(_:forKey:by:)`に伝える。
    private func noteUnreadable(_ key: String) {
        if readProbe?.key == key { readProbe?.isUnreadable = true }
    }

    /// `value`を`key`の値として保存したら、アプリがそれを読めるか。保存はしない。`read`で、そのキーを読む設定の値を読む。
    /// 読めない値は読む側が黙って既定値に戻すので、書いたのに効かないことを、書く前に見つけるため。
    func canRead(_ value: PresetValue, forKey key: String, by read: () -> Void) -> Bool {
        readProbe = (key, value, false)
        defer { readProbe = nil }
        read()
        return readProbe?.isUnreadable == false
    }

    private func bool(_ key: String, default defaultValue: Bool) -> Bool {
        switch value(key) {
        case .bool(let value): return value
        case nil: return defaultValue
        default:
            noteUnreadable(key)
            return defaultValue
        }
    }

    private func number(_ key: String) -> Double? {
        switch value(key) {
        case .number(let value): return value
        case nil: return nil
        default:
            noteUnreadable(key)
            return nil
        }
    }

    private func list(_ key: String) -> [String]? {
        switch value(key) {
        case .list(let value): return value
        case nil: return nil
        default:
            noteUnreadable(key)
            return nil
        }
    }

    /// 読めない値（名前を変えた選択肢など）は、持っていないときと同じく既定値にする。
    private func choice<Value: RawRepresentable<String>>(_ key: String, default defaultValue: Value) -> Value {
        switch value(key) {
        case .text(let raw):
            guard let value = Value(rawValue: raw) else {
                noteUnreadable(key)
                return defaultValue
            }
            return value
        case nil: return defaultValue
        default:
            noteUnreadable(key)
            return defaultValue
        }
    }

    private func layout<Item>(_ key: String, default defaultValue: MenuLayout<Item>) -> MenuLayout<Item> {
        guard let tokens = list(key) else { return defaultValue }
        let layout = MenuLayout<Item>(tokens: tokens)
        let read = Set(layout.tokens)
        if tokens.contains(where: { !read.contains($0) }) { noteUnreadable(key) }
        return layout
    }

    /// タップと長押しは、別々の値として持つ（docs/preset.md）。読めない操作（なくなった項目など）は、その操作だけ既定に戻す。
    private func actions<Item: ObjectActionItem>(_ key: String) -> ObjectActions<Item> {
        func token(_ suffix: String) -> String {
            let fullKey = "\(key).\(suffix)"
            switch value(fullKey) {
            case .text(let token):
                if ObjectAction<Item>(token: token) == nil { noteUnreadable(fullKey) }
                return token
            case nil: return ""
            default:
                noteUnreadable(fullKey)
                return ""
            }
        }
        return ObjectActions(tokens: [token("tap"), token("longPress")], default: .standard)
    }

    /// 変わった操作だけを書く。片方だけを変えたとき、もう片方を変えた項目にしないため。
    private func writeActions<Item: ObjectActionItem>(_ actions: ObjectActions<Item>, _ key: String) {
        let current: ObjectActions<Item> = self.actions(key)
        if actions.tap != current.tap { write(.text(actions.tap.token), "\(key).tap") }
        if actions.longPress != current.longPress { write(.text(actions.longPress.token), "\(key).longPress") }
    }

    /// 読んでいるプリセットへ書く。組み込みのプリセットを使っていれば、それを親にしたプリセットを作って切り替える。
    /// 書く先のプリセットが消えていたら（開いていた編集の画面のプリセットを、ほかで消したときなど）、書く先がないので書かない。
    func write(_ value: PresetValue, _ key: String) {
        assert(SettingKeyRegistry.isRegistered(key), "設定のキーを登録していない（SettingKeyRegistry）: \(key)")
        var created: PresetID?
        store.updateLibrary { library throws(PresetError) in
            switch target {
            case .scope(let scope):
                let before = library.preset(for: scope)
                let written = try library.setValue(value, forKey: key, for: scope)
                created = written == before ? nil : written
            case .preset(let id): try library.setValue(value, forKey: key, in: id)
            }
        }
        if let created { onPresetCreated?(created) }
    }

    func isModified(key: String) -> Bool {
        let preset = presetID
        store.track(key, in: preset)
        return store.library.isModified(key, in: preset)
    }

    /// 組み込みのプリセットを読んでいるときは、変えた項目がないので何もしない。
    func reset(keys: [String]) {
        let id = presetID
        guard case .user = id else { return }
        store.updateLibrary { library throws(PresetError) in
            for key in keys {
                if let kept = Self.parentTokensKeepingUnavailable(forKey: key, in: id, library: library) {
                    try library.setValue(.list(kept), forKey: key, in: id)
                } else if let kept = Self.parentLayoutKeepingUnavailable(forKey: key, in: id, library: library) {
                    try library.setValue(kept, forKey: key, in: id)
                } else {
                    try library.resetValue(forKey: key, in: id)
                }
            }
        }
    }

    /// 知らないノードを含むレイアウトを戻すときの、親のレイアウトに知らないノードを残した値。戻すと知らないノードが消えるため（docs/settings-storage.md）。
    /// 知らないノードがなければnil。
    private static func parentLayoutKeepingUnavailable(forKey key: String, in id: PresetID, library: PresetLibrary) -> PresetValue? {
        guard let layered = LayeredLayoutValue.of(key), let own = library.ownValue(forKey: key, in: id),
              case .user(let number) = id, let preset = library.userPreset(number) else { return nil }
        let parent = library.value(forKey: key, in: preset.parent)
        if let kept = layered.keepingUnavailable(own, parent) { return kept }
        // 知っているノードの中の知らないフィールドは、親と同じレイアウトを保存して、対応するノードに移して残す（SettingsValueCoding）。
        return library.ownLayoutHasUnknownFields(forKey: key, in: id) ? layered.followingParent(parent) : nil
    }

    /// 知らないトークンを含む並びを戻すときの、親の並びに知らないトークンを残した並び。戻すと知らないトークンが消えるため（docs/settings-storage.md）。
    /// 知らないトークンがなければnil。
    private static func parentTokensKeepingUnavailable(forKey key: String, in id: PresetID, library: PresetLibrary) -> [String]? {
        guard case .list(let tokens)? = library.ownValue(forKey: key, in: id), let spec = SettingKeyRegistry.spec(key), let known = spec.values,
              tokens.contains(where: { !known.contains($0) }), case .user(let number) = id, let preset = library.userPreset(number) else { return nil }
        let parent: [String]? = if case .list(let parentTokens)? = library.value(forKey: key, in: preset.parent) { parentTokens } else { spec.defaultTokens }
        guard let parent else { return nil }
        return UnavailableTokens.keeping(tokens, in: parent, isKnown: known.contains)
    }

    static func appearanceKey(_ item: AppearanceValue) -> String {
        item.presetKey
    }

    /// プリセットに持つ値のキー。
    enum Keys {
        static let usesOriginalThumbnailsOnExpensiveNetwork = "usesOriginalThumbnailsOnExpensiveNetwork"
        static let showsStatusBarTicker = "showsStatusBarTicker"
        static let expandsXPosts = "expandsXPosts"
        static let profileNoteLength = "profileNoteLength"
        static let separatesProfilePinned = "separatesProfilePinned"
        static let showsProfileFeaturedTags = "showsProfileFeaturedTags"
        static let showsProfileEndorsements = "showsProfileEndorsements"
        static let usesDynamicProfileAccent = "usesDynamicProfileAccent"
        static let isAutoTranslationEnabled = "isAutoTranslationEnabled"
        static let ignoresUselessAltText = "ignoresUselessAltText"
        static let autoTranslationTarget = "autoTranslationTarget"
        static let insertionMotion = "insertionMotion"
        static let accentColor = "accentColor"
        static let linkBrowser = "linkBrowser"
        static let inAppBrowserSpaceAbove = "inAppBrowserSpaceAbove"
        static let opensInAppBrowserFullScreen = "opensInAppBrowserFullScreen"
        static let reblogVisibility = "reblogVisibility"
        static let statusMenuLayout = "statusMenuLayout"
        static let userMenuLayout = "userMenuLayout"
        static let linkMenuLayout = "linkMenuLayout"
        static let externalPostMenuLayout = "externalPostMenuLayout"
        static let profileTextMenuLayout = "profileTextMenuLayout"
        static let customEmojiMenuLayout = "customEmojiMenuLayout"
        static let hashtagMenuLayout = "hashtagMenuLayout"
        static let reactionMenuLayout = "reactionMenuLayout"
        static let mediaMenuLayout = "mediaMenuLayout"
        static let composeToolLayout = "composeToolLayout"
        static let postActionBarLayout = "postActionBarLayout"
        static let postLayout = "postLayout"
        static let notificationLayout = "notificationLayout"
        static let quoteLayout = "quoteLayout"
        static let postLeadingSwipeLayout = "postLeadingSwipeLayout"
        static let postTrailingSwipeLayout = "postTrailingSwipeLayout"
        static let showsActionBarItemsInMenu = "showsActionBarItemsInMenu"
        static let showsActionBarLongPressItemsInMenu = "showsActionBarLongPressItemsInMenu"
        static let statusActions = "objectActions.status"
        static let quotedStatusActions = "objectActions.quotedStatus"
        static let notificationActions = "objectActions.notification"
        static let userActions = "objectActions.user"
        static let linkActions = "objectActions.link"
        static let externalPostActions = "objectActions.externalPost"
        static let hashtagActions = "objectActions.hashtag"
        static let reactionActions = "objectActions.reaction"
        static let mediaActions = "objectActions.media"
        static let hidesEmptyComposeBar = "hidesEmptyComposeBar"
        static let keepsComposeBarOpen = "keepsComposeBarOpen"
        static let imageUploadSize = "imageUploadSize"
        static let videoUploadSize = "videoUploadSize"
        static let mediaDynamicRange = "mediaDynamicRange"
        static let viewerMediaDynamicRange = "viewerMediaDynamicRange"
    }
}

/// 端末に1つの設定の保存先。プリセットと、プリセットに含めない値を持つ。
@MainActor
@Observable
public final class SettingsStore {
    @ObservationIgnored private weak var displayStore: UserDisplayStore?

    func sharedUserDisplays() -> UserDisplayStore {
        if let displayStore { return displayStore }
        let displayStore = UserDisplayStore(store: self)
        self.displayStore = displayStore
        return displayStore
    }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let keepsComposeBarOpenByDefault: Bool

    /// プリセット。読んでも購読にならない。値は`AppSettings`から読み、プリセットの一覧を出す画面は`observedLibrary`を読む。
    /// 1つのプロパティとして購読させると、どの値を変えても、すべての値の購読が反応するため（翻訳の言語の購読が、アクセントカラーを変えただけで翻訳をやり直すなど）。
    @ObservationIgnored public private(set) var library: PresetLibrary {
        didSet {
            appearanceCache = [:]
            for entry in reads.values { entry.value = nil }
            document.presets = library.message
            saveDocument()
            notifyChanges(from: oldValue)
        }
    }

    /// プリセットを購読して読む。プリセットのどれかが変わると届く。
    public var observedLibrary: PresetLibrary {
        _ = anyChange.revision
        return library
    }

    /// 読むプリセットと値のキーごとの購読。読まれたものだけ作る。
    /// プリセットごとに分けるのは、使っていないプリセットを直しても、同じキーをほかのプリセットで読む画面に届かないようにするため。
    /// 読むプリセットごとに1つにするのは、行を描くたびに数十の値を読むので、読むたびに親をたどって購読を重ねると重いため。親の値が変わったときは、`notifyChanges`が子の購読にも知らせる。
    @ObservationIgnored private var keyChanges: [ValueKey: ChangeSignal] = [:]

    /// 読む対象とキーごとの値と購読。同じ対象を開く`AppSettings`同士で共有し、各設定も参照を持ってキーだけで引く。
    /// 値の変更だけでなく、対象の選び直しも同じ購読へ知らせ、読み取り時の購読を1つにする。
    @ObservationIgnored private var reads: [ReadKey: ReadEntry] = [:]

    @MainActor
    fileprivate final class ReadEntry {
        let target: AppSettings.Target
        let key: String
        let signal = ChangeSignal()
        var value: PresetValue??

        init(target: AppSettings.Target, key: String) {
            self.target = target
            self.key = key
        }

        func preset(in library: PresetLibrary) -> PresetID {
            switch target {
            case .scope(let scope): library.preset(for: scope)
            case .preset(let id): id
            }
        }
    }

    private struct ReadKey: Hashable {
        let target: AppSettings.Target
        let key: String
    }

    private struct ValueKey: Hashable {
        let preset: PresetID
        let key: String
    }

    /// 「外観」の「投稿」の選択肢を、まとめて購読するためのキー。選択肢は行を描くたびにすべて読むので、選択肢ごとに購読しない。
    private static let appearanceChoicesKey = "appearanceChoice"
    /// アプリとアカウントが使うプリセットの選び直し。
    private let selectionChange = ChangeSignal()
    private let anyChange = ChangeSignal()

    /// プリセットごとの、解決した「外観」の「投稿」の選択肢。行を描くたびに読むので、プリセットが変わるまでキャッシュする。
    @ObservationIgnored private var appearanceCache: [PresetID: AppearanceChoices] = [:]

    public let userDisplayImageDirectory: URL
    var userDisplayDomains: [String: String] {
        didSet { defaults.set(userDisplayDomains, forKey: "settings.userDisplayDomains") }
    }
    var userDisplayRules: [String: UserDisplayRule] {
        didSet {
            document.synced.userDisplayRules = SettingsDocumentFields.stored(userDisplayRules, previous: document.synced.userDisplayRules)
            saveDocument()
        }
    }

    var autoTranslationExcludedHandles: [String] {
        didSet {
            document.synced.autoTranslationExcludedHandles = autoTranslationExcludedHandles
            saveDocument()
        }
    }

    var autoTranslationLanguages: [String] {
        didSet {
            document.device.autoTranslationLanguages = autoTranslationLanguages
            saveDocument()
        }
    }

    var customEmojiDisplayRules: [CustomEmojiDisplayRule] {
        didSet {
            customEmojiDisplays = [:]
            document.synced.customEmojiDisplayRules = SettingsDocumentFields.stored(customEmojiDisplayRules, previous: document.synced.customEmojiDisplayRules)
            saveDocument()
        }
    }

    /// 新しいバージョンが足した描き方のルールの絵文字。ルールを変えると変わるので、`customEmojiDisplayRules`を読んで購読させる。
    var unavailableCustomEmojiDisplays: [CustomEmoji] {
        _ = customEmojiDisplayRules
        return SettingsDocumentFields.unavailableCustomEmojis(document.synced.customEmojiDisplayRules)
    }

    func removeUnavailableCustomEmojiDisplay(of id: CustomEmojiID) {
        let rules = document.synced.customEmojiDisplayRules
        let kept = rules.filter { CustomEmojiID(shortcode: $0.shortcode, domain: $0.domain) != id || CustomEmojiDisplay(rawValue: $0.display) != nil }
        guard kept.count != rules.count else { return }
        document.synced.customEmojiDisplayRules = kept
        saveDocument()
        // 読んでいるルールは変わらないが、知らないルールの一覧を読む側に変化を知らせる。
        customEmojiDisplayRules = customEmojiDisplayRules
    }

    /// サーバーごとの、`customEmojiDisplayRules`から作った描き方。文字を描くたびに引くので、決まりが変わるまでキャッシュする。
    @ObservationIgnored private var customEmojiDisplays: [String: CustomEmojiDisplays] = [:]

    func customEmojiDisplays(localServer: String?) -> CustomEmojiDisplays {
        // キャッシュした描き方を返すときも、読んだ側が決まりの変化を購読できるよう、決まりを読む。
        let rules = customEmojiDisplayRules
        let key = localServer ?? ""
        if let displays = customEmojiDisplays[key] { return displays }
        let displays = CustomEmojiDisplays(rules: rules, localServer: localServer)
        customEmojiDisplays[key] = displays
        return displays
    }

    /// 最後に表示を始めたアカウント。アカウントのない設定が、ログインしているサーバーを決めるのに使う。
    var lastPreferenceAccount: String? { preferenceAccount }

    var autoTranslationStrategy: TranslationStrategy {
        didSet {
            document.device.autoTranslationStrategy = autoTranslationStrategy.rawValue
            saveDocument()
        }
    }

    var autoTranslationModelRevision = 0

    var profilePostsFilter: ProfilePostsFilter {
        didSet {
            defaults.set(profilePostsFilter.showsReplies, forKey: Keys.profileShowsReplies)
            defaults.set(profilePostsFilter.showsBoosts, forKey: Keys.profileShowsBoosts)
        }
    }

    var emojiSkinTone: EmojiSkinTone {
        didSet {
            document.synced.emojiSkinTone = Int32(emojiSkinTone.rawValue)
            saveDocument()
        }
    }

    var showsTabMenuCustomize: Bool {
        didSet {
            document.synced.showsTabMenuCustomize = showsTabMenuCustomize
            saveDocument()
        }
    }

    var appearanceSampleElements: Set<AppearanceSampleElement> {
        didSet { defaults.set(appearanceSampleElements.map(\.rawValue).sorted(), forKey: Keys.appearanceSampleElements) }
    }

    /// キーはアカウントのハンドル。ログアウトで`forgetAccount(_:)`が消す。
    private(set) var tabLayouts: [String: MenuLayout<TabItem>]

    /// アカウントごとの、切り替えタブで最後に開いた項目。開くたびに書くので、ほかの設定と違って変更を購読させない。
    @ObservationIgnored private(set) var switchTabItems: [String: TabItem]

    /// アカウントごとの、最後に見ていたタブの項目。切り替えタブの中なら、開いていた項目。起動したときに、この項目を開く。タブを移るたびに書くので、変更を購読させない。
    @ObservationIgnored private(set) var shownTabItems: [String: TabItem]

    /// アカウントごとにキャッシュした、サーバーの「アニメーションGIFを自動再生する」。キーはアカウントのハンドル。
    /// 起動のたびに既定から始めて、読めたところで動き出さないよう、読めた値をキャッシュしておき、表示を始めるときに使う。
    private(set) var serverAnimationAutoplays: [String: Bool]

    /// アプリの設定（`AppDependencies.settings`）が読む、最後に表示を始めたアカウントのサーバーの値。
    private(set) var lastServerAutoplaysAnimations = false
    /// アカウントごとにキャッシュした、サーバーの「メディアの表示」。キーはアカウントのハンドル。キャッシュする理由は`serverAnimationAutoplays`と同じ。
    private(set) var serverMediaDisplays: [String: MediaDisplay]

    /// アプリの設定が読む、最後に表示を始めたアカウントのサーバーの「メディアの表示」。
    private(set) var lastServerMediaDisplay = MediaDisplay.hidesSensitive
    @ObservationIgnored private var preferenceAccount: String?

    /// 保存先に書く設定（docs/settings-storage.md）。読んだものを元にし、変えた値のフィールドだけを書き換えて保存する。
    /// このバージョンが知らないフィールドを、保存し直しても残すため。
    @ObservationIgnored private var document: Scia_Settings_V1_SettingsDocument
    /// 保存先が読めなかった。元のデータを上書きしないよう、保存しない。
    @ObservationIgnored let isDocumentReadOnly: Bool

    /// アバターの画像を、この保存先のほかの保存先（共有の保存先、ほかのbranchの保存先、前の版のキー）のルールが使っているか。
    /// 画像はどの保存先も同じフォルダーに置くので、使っていない画像を消すときに、ほかの保存先の設定を壊さないために確かめる。
    func isAvatarReferencedByOtherStorages(_ file: String) -> Bool {
        let documents = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix(SettingsDocumentStorage.key) && $0.key != documentKey }
        for case let data as Data in documents.values {
            guard let document = try? Scia_Settings_V1_SettingsDocument(serializedBytes: data) else { continue }
            if document.synced.userDisplayRules.values.contains(where: { $0.hasAvatarFile && $0.avatarFile == file }) { return true }
        }
        let legacy = defaults.data(forKey: SettingsDocumentFields.LegacyKeys.userDisplayRules).flatMap { try? JSONDecoder().decode([String: UserDisplayRule].self, from: $0) } ?? [:]
        return legacy.values.contains { $0.avatarFile == file }
    }

    /// 保存先のキー（`SettingsDocumentStorage.key(storage:)`）。
    @ObservationIgnored private let documentKey: String

    private func saveDocument() {
        guard !isDocumentReadOnly else { return }
        SettingsDocumentStorage.save(document, to: defaults, key: documentKey)
    }

    public init(defaults: UserDefaults, keepsComposeBarOpenByDefault: Bool = false, userDisplayImageDirectory: URL = .applicationSupportDirectory.appending(path: "UserDisplayImages"), settingsStorage: String? = nil) {
        self.userDisplayImageDirectory = userDisplayImageDirectory
        userDisplayDomains = defaults.dictionary(forKey: "settings.userDisplayDomains") as? [String: String] ?? [:]
        self.defaults = defaults
        self.keepsComposeBarOpenByDefault = keepsComposeBarOpenByDefault
        documentKey = SettingsDocumentStorage.key(storage: settingsStorage)
        SettingsDocumentStorage.prepare(storage: settingsStorage, in: defaults)
        let document: Scia_Settings_V1_SettingsDocument
        switch SettingsDocumentStorage.load(from: defaults, key: documentKey) {
        case .document(let stored, let storedLibrary):
            document = stored
            library = storedLibrary
            isDocumentReadOnly = false
        case .absent:
            document = SettingsDocumentFields.legacyDocument(in: defaults)
            library = PresetLibrary(message: document.presets) ?? PresetLibrary()
            isDocumentReadOnly = false
        case .unreadable:
            document = Scia_Settings_V1_SettingsDocument()
            library = PresetLibrary()
            isDocumentReadOnly = true
        }
        self.document = document
        userDisplayRules = SettingsDocumentFields.userDisplayRules(document.synced.userDisplayRules)
        autoTranslationExcludedHandles = document.synced.autoTranslationExcludedHandles
        autoTranslationLanguages = document.device.autoTranslationLanguages
        // このバージョンが知らない描き方のルールは読まずに、保存先には残す（SettingsDocumentFields）。
        customEmojiDisplayRules = SettingsDocumentFields.customEmojiDisplayRules(document.synced.customEmojiDisplayRules)
        // 知らない方式は、持っていないときと同じく既定値で読む。保存先の値は、方式を選び直すまで変えない。
        autoTranslationStrategy = (document.device.hasAutoTranslationStrategy ? TranslationStrategy(rawValue: document.device.autoTranslationStrategy) : nil) ?? .lowLatency
        profilePostsFilter = ProfilePostsFilter(
            showsReplies: defaults.object(forKey: Keys.profileShowsReplies) as? Bool ?? ProfilePostsFilter.standard.showsReplies,
            showsBoosts: defaults.object(forKey: Keys.profileShowsBoosts) as? Bool ?? ProfilePostsFilter.standard.showsBoosts
        )
        emojiSkinTone = (document.synced.hasEmojiSkinTone ? EmojiSkinTone(rawValue: Int(document.synced.emojiSkinTone)) : nil) ?? .none
        showsTabMenuCustomize = document.synced.hasShowsTabMenuCustomize ? document.synced.showsTabMenuCustomize : true
        appearanceSampleElements = defaults.stringArray(forKey: Keys.appearanceSampleElements).map { Set($0.compactMap(AppearanceSampleElement.init(rawValue:))) } ?? AppearanceSampleElement.defaultSelection
        tabLayouts = document.synced.tabLayouts.mapValues { MenuLayout(tokens: $0.tokens).keepingVisibleTab }
        switchTabItems = AccountScopedDefaults.accountValues(named: Keys.switchTabItem, in: defaults).compactMapValues { ($0 as? String).flatMap(TabItem.init(rawValue:)) }
        shownTabItems = AccountScopedDefaults.accountValues(named: Keys.shownTabItem, in: defaults).compactMapValues { ($0 as? String).flatMap(TabItem.init(rawValue:)) }
        serverAnimationAutoplays = AccountScopedDefaults.accountValues(named: Keys.serverAutoplaysAnimations, in: defaults).compactMapValues { $0 as? Bool }
        serverMediaDisplays = AccountScopedDefaults.accountValues(named: Keys.serverMediaDisplay, in: defaults).compactMapValues { ($0 as? String).flatMap(MediaDisplay.init(rawValue:)) }
    }

    /// プリセットを変える。変えられなかったとき（消えたプリセットを指したなど）は、何も変えない。
    public func updateLibrary(_ change: (inout PresetLibrary) throws(PresetError) -> Void) {
        var updated = library
        do {
            try change(&updated)
        } catch {
            return
        }
        guard updated != library else { return }
        library = updated
    }

    /// プリセットを変え、変えられなかった理由を返す。ショートカットのように、失敗を使う人へ返す操作で使う。
    public func tryUpdateLibrary(_ change: (inout PresetLibrary) throws(PresetError) -> Void) throws(PresetError) {
        var updated = library
        try change(&updated)
        guard updated != library else { return }
        library = updated
    }

    /// アカウントに割り当てたプリセットが使う「絵文字」の種類のうち、アプリのプリセットと違うもの。
    /// 絵文字ピッカーのために、アプリのプリセットの絵に加えて、端末に置く画像を先に作る絵（docs/preset.md）。
    public var accountEmojiStyles: Set<EmojiStyle> {
        let library = observedLibrary
        let appStyle = resolvedAppearance(in: library.appPreset).emojiStyle
        return Set(library.accountPresets.values.map { resolvedAppearance(in: $0).emojiStyle }).subtracting([appStyle])
    }

    /// どれかのプリセット（組み込みのプリセットを含む）が使う「絵文字」の種類。プリセットのどれかが変わると購読に届く。
    /// 絵文字ピッカーのために端末に置いた画像のうち、どのプリセットでも使わない種類のものだけを消すのに使う。
    public var emojiStylesInPresets: Set<EmojiStyle> {
        let library = observedLibrary
        let ids = BuiltInPreset.allCases.map(PresetID.builtIn) + library.userPresets.map { PresetID.user($0.id) }
        return Set(ids.map { resolvedAppearance(in: $0).emojiStyle })
    }

    /// ショートカットから、アプリのプリセットを選ぶか、アカウントにプリセットを割り当てる。アカウントに`nil`を渡すと、割り当てを外す。
    /// 消えたプリセットやログアウトしたアカウントを指したら、何も変えずに失敗する（docs/preset.md）。
    /// - Parameter signedInAccounts: ログインしているアカウントのハンドル。
    public func applyShortcut(selecting id: PresetID?, for scope: PresetScope, signedInAccounts: [String]) throws(PresetError) {
        if case .account(let handle) = scope, !signedInAccounts.contains(handle) {
            throw .accountNotFound
        }
        try tryUpdateLibrary { library throws(PresetError) in
            switch (id, scope) {
            case (let id?, _): try library.select(id, for: scope)
            case (nil, .account(let handle)): library.unassign(account: handle)
            case (nil, .app): throw .presetNotFound
            }
        }
    }

    func resolvedAppearance(in preset: PresetID) -> AppearanceChoices {
        track(Self.appearanceChoicesKey, in: preset)
        if let cached = appearanceCache[preset] { return cached }
        var values: [String: PresetValue] = [:]
        for field in AppearanceStorage.fieldNames {
            if let value = library.value(forKey: AppearanceStorage.key(field), in: preset) {
                values[field] = value
            }
        }
        let resolved = AppearanceStorage.choices(from: values)
        appearanceCache[preset] = resolved
        return resolved
    }

    /// `preset`で読む`key`の値の変化を購読する。値を受け継ぐ先祖のプリセットの変化も、`notifyChanges`がこの購読に知らせる。
    func track(_ key: String, in preset: PresetID) {
        _ = signal(for: ValueKey(preset: preset, key: key)).revision
    }

    fileprivate func readEntry(_ key: String, for target: AppSettings.Target) -> ReadEntry {
        let readKey = ReadKey(target: target, key: key)
        if let entry = reads[readKey] { return entry }
        let entry = ReadEntry(target: target, key: key)
        reads[readKey] = entry
        return entry
    }

    /// 対象とキーの読み取り先を再利用し、値が無効になったときだけプリセットと継承先をたどる。値がない場合もキャッシュする。
    fileprivate func read(_ entry: ReadEntry) -> PresetValue? {
        _ = entry.signal.revision
        if let cached = entry.value { return cached }
        let resolved = library.value(forKey: entry.key, in: entry.preset(in: library))
        entry.value = .some(resolved)
        return resolved
    }

    private func signal(for valueKey: ValueKey) -> ChangeSignal {
        if let signal = keyChanges[valueKey] { return signal }
        let created = ChangeSignal()
        keyChanges[valueKey] = created
        return created
    }

    /// アプリとアカウントが使うプリセットの選び直しを購読する。
    func trackSelection() {
        _ = selectionChange.revision
    }

    /// 前のプリセットと比べ、変わったものの購読だけに通知する。プリセットを作っただけでは、ほかのプリセットの値は変わらないので通知しない。
    private func notifyChanges(from old: PresetLibrary) {
        anyChange.revision += 1
        let selectionChanged = old.appPreset != library.appPreset || old.accountPresets != library.accountPresets
        if selectionChanged {
            selectionChange.revision += 1
        }
        let oldPresets = Dictionary(uniqueKeysWithValues: old.userPresets.map { ($0.id, $0) })
        let newPresets = Dictionary(uniqueKeysWithValues: library.userPresets.map { ($0.id, $0) })
        let structureChanged = oldPresets.contains { id, preset in newPresets[id]?.parent != preset.parent }
        // 親の付け替えと削除では、値をたどる道が変わり、どの値も変わりうるので、すべての購読に知らせる。
        // 値を読むたびに付け替えの購読も重ねると、行を描くたびに数十の値を読むので重いため、読む側では購読しない。
        if structureChanged {
            selectionChange.revision += 1
            for signal in keyChanges.values { signal.revision += 1 }
            for entry in reads.values { entry.signal.revision += 1 }
            return
        }
        var changed: Set<ValueKey> = []
        for (id, preset) in newPresets {
            let before = oldPresets[id]?.values ?? [:]
            for key in Set(before.keys).union(preset.values.keys) where before[key] != preset.values[key] {
                changed.insert(ValueKey(preset: .user(id), key: key))
                if key.hasPrefix(Self.appearanceChoicesKey + ".") {
                    changed.insert(ValueKey(preset: .user(id), key: Self.appearanceChoicesKey))
                }
            }
        }
        notifyReads(changed: changed, selectionChanged: selectionChanged)
        guard !changed.isEmpty else { return }
        // 読むプリセットか、その先祖のプリセットの値が変わった購読に知らせる。
        for (valueKey, signal) in keyChanges {
            let chain = [valueKey.preset] + library.ancestors(of: valueKey.preset)
            if chain.contains(where: { changed.contains(ValueKey(preset: $0, key: valueKey.key)) }) {
                signal.revision += 1
            }
        }
    }

    private func notifyReads(changed: Set<ValueKey>, selectionChanged: Bool) {
        for entry in reads.values {
            // 従来の選択の購読と同じく、どの割り当ての変更でもscopeの読者へ知らせる。固定プリセットの読者は選び直しに反応しない。
            if selectionChanged, case .scope = entry.target {
                entry.signal.revision += 1
                continue
            }
            guard !changed.isEmpty else { continue }
            let preset = entry.preset(in: library)
            let chain = [preset] + library.ancestors(of: preset)
            if chain.contains(where: { changed.contains(ValueKey(preset: $0, key: entry.key)) }) {
                entry.signal.revision += 1
            }
        }
    }

    func setTabLayout(_ layout: MenuLayout<TabItem>, for account: String) {
        var layout = layout.keepingVisibleTab
        // 最初の並びに戻すときのように、知らないタブを持たない並びを書くときも、保存していた知らないタブを残す（docs/settings-storage.md）。
        let previous = document.synced.tabLayouts[account] ?? Scia_Settings_V1_TokenList()
        let isKnown = { (token: String) in
            if case .unavailable = MenuLayout<TabItem>.element(from: token) { false } else { true }
        }
        if previous.tokens.contains(where: { !isKnown($0) }) {
            layout = MenuLayout(tokens: UnavailableTokens.keeping(previous.tokens, in: layout.tokens, isKnown: isKnown))
        }
        tabLayouts[account] = layout
        var tokens = previous
        tokens.tokens = layout.tokens
        document.synced.tabLayouts[account] = tokens
        saveDocument()
    }

    func setSwitchTabItem(_ item: TabItem, for account: String) {
        guard switchTabItems[account] != item else { return }
        switchTabItems[account] = item
        defaults.set(item.rawValue, forKey: AccountScopedDefaults.key(Keys.switchTabItem, account: account))
    }

    func setShownTabItem(_ item: TabItem, for account: String) {
        guard shownTabItems[account] != item else { return }
        shownTabItems[account] = item
        defaults.set(item.rawValue, forKey: AccountScopedDefaults.key(Keys.shownTabItem, account: account))
    }

    func followServerPreferences(of account: String) {
        preferenceAccount = account
        let autoplays = serverAnimationAutoplays[account] ?? false
        if lastServerAutoplaysAnimations != autoplays {
            lastServerAutoplaysAnimations = autoplays
        }
        let mediaDisplay = serverMediaDisplays[account] ?? .hidesSensitive
        if lastServerMediaDisplay != mediaDisplay {
            lastServerMediaDisplay = mediaDisplay
        }
    }

    func rememberServerMediaDisplay(_ display: MediaDisplay, of account: String) {
        if serverMediaDisplays[account] != display {
            serverMediaDisplays[account] = display
            defaults.set(display.rawValue, forKey: AccountScopedDefaults.key(Keys.serverMediaDisplay, account: account))
        }
        if preferenceAccount == account, lastServerMediaDisplay != display {
            lastServerMediaDisplay = display
        }
    }

    func rememberServerAnimations(_ autoplays: Bool, of account: String) {
        if serverAnimationAutoplays[account] != autoplays {
            serverAnimationAutoplays[account] = autoplays
            defaults.set(autoplays, forKey: AccountScopedDefaults.key(Keys.serverAutoplaysAnimations, account: account))
        }
        if preferenceAccount == account, lastServerAutoplaysAnimations != autoplays {
            lastServerAutoplaysAnimations = autoplays
        }
    }

    func forgetAccount(_ account: String) {
        tabLayouts[account] = nil
        if document.synced.tabLayouts.removeValue(forKey: account) != nil {
            saveDocument()
        }
        switchTabItems[account] = nil
        shownTabItems[account] = nil
        serverAnimationAutoplays[account] = nil
        serverMediaDisplays[account] = nil
        if preferenceAccount == account {
            lastServerAutoplaysAnimations = false
            lastServerMediaDisplay = .hidesSensitive
        }
        updateLibrary { $0.forgetAccount(account) }
    }

    private enum Keys {
        static let profileShowsReplies = "settings.profileShowsReplies"
        static let profileShowsBoosts = "settings.profileShowsBoosts"
        static let appearanceSampleElements = "settings.appearanceSampleElements"
        /// `AccountScopedDefaults`で、アカウントごとのキーにする名前。
        static let switchTabItem = "switchTabItem"
        static let shownTabItem = "shownTabItem"
        static let serverAutoplaysAnimations = "serverAutoplaysAnimations"
        static let serverMediaDisplay = "serverMediaDisplay"
    }
}

/// 購読させるためのシグナル。値が変わったことだけを知らせる。
@MainActor
@Observable
final class ChangeSignal {
    var revision = 0
}

/// 「外観」の「投稿」の選択肢を、選択肢ごとのプリセットの値に分けて持つ形。
enum AppearanceStorage {
    static let revealsAllPartsInThread = "revealsAllPartsInThread"

    /// 選択肢の名前。既定ではnilの項目は既定の値のJSONに出ないので、プロパティの名前で決める。
    /// テキストごとのカスタム絵文字の選択（`textCustomEmojis`）は、テキストと選択肢ごとの名前に分ける（`textFields`）。
    static let fieldNames: [String] = Mirror(reflecting: AppearanceChoices()).children.compactMap(\.label).filter { $0 != textCustomEmojisField } + textFields.map(\.name)

    private static let textCustomEmojisField = "textCustomEmojis"

    /// テキストごとのカスタム絵文字の選択の名前と、`AppearanceChoices`の中の値の読み書き。
    private struct TextField: Sendable {
        let name: String
        let read: @Sendable (AppearanceChoices) -> PresetValue
        let write: @Sendable (inout AppearanceChoices, PresetValue) -> Void
    }

    private static let textFields: [TextField] = AppearanceTexts.all.flatMap { text in
        text.emojiChoices.map { choice in
            switch choice {
            case .showsTextCustomEmojis:
                TextField(name: showsField(text.id), read: { .bool($0[showsCustomEmojis: text.id]) }, write: { choices, value in
                    if case .bool(let shows) = value { choices[showsCustomEmojis: text.id] = shows }
                })
            default:
                TextField(name: animatesField(text.id), read: { $0[animatesCustomEmojis: text.id].map(PresetValue.bool) ?? .null }, write: { choices, value in
                    if case .bool(let animates) = value { choices[animatesCustomEmojis: text.id] = animates }
                })
            }
        }
    }

    static func showsField(_ text: String) -> String { "text.\(text).showsCustomEmojis" }
    static func animatesField(_ text: String) -> String { "text.\(text).animatesCustomEmojis" }

    static func key(_ field: String) -> String {
        "appearanceChoice.\(field)"
    }

    /// 選択肢ごとの値。nilの項目は`.null`にする。
    static func fields(of choices: AppearanceChoices) -> [String: PresetValue] {
        let encoded = (try? JSONSerialization.jsonObject(with: choices.storedData)) as? [String: Any] ?? [:]
        var fields: [String: PresetValue] = [:]
        for name in fieldNames {
            fields[name] = encoded[name].flatMap(presetValue) ?? .null
        }
        for field in textFields {
            fields[field.name] = field.read(choices)
        }
        return fields
    }

    /// 持っていない項目は既定値に、読めない値の項目も既定値にする（`AppearanceChoices(stored:)`）。
    static func choices(from values: [String: PresetValue]) -> AppearanceChoices {
        let names = Set(textFields.map(\.name))
        let object = values.filter { !names.contains($0.key) }.mapValues(jsonValue)
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return AppearanceChoices() }
        var choices = AppearanceChoices(stored: data)
        for field in textFields {
            if let value = values[field.name] {
                field.write(&choices, value)
            }
        }
        return choices
    }

    private static func presetValue(_ value: Any) -> PresetValue? {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): .bool(number.boolValue)
        case let number as NSNumber: .number(number.doubleValue)
        case let text as String: .text(text)
        case is NSNull: .null
        default: nil
        }
    }

    private static func jsonValue(_ value: PresetValue) -> Any {
        switch value {
        case .bool(let bool): bool
        case .number(let number): number
        case .text(let text): text
        case .list(let list): list
        case .null: NSNull()
        }
    }
}

extension AppearanceChoice {
    /// `AppearanceChoices`の中の、この選択肢のプロパティの名前。
    var field: String {
        switch self {
        case .timeStyle: "statusTimeStyle"
        case .showsVisibilitySymbol(let visibility): visibility.field
        case .showsTextCustomEmojis(let text): AppearanceStorage.showsField(text)
        case .animatesTextCustomEmojis(let text): AppearanceStorage.animatesField(text)
        default: "\(self)"
        }
    }
}

private enum AppearanceDefaults {
    static let statusTimeStyle: StatusTimeStyle = .relative
    static let contextNameStyle: StatusNameStyle = .nameOnly
    static let glyphLanguage: GlyphLanguage = .automatic
    static let emojiStyle: EmojiStyle = .system
    static let linkCardThumbnailSide: LinkCardThumbnailSide = .left
    static let mediaArrangement: MediaArrangement = .belowBody
    static let tiltsStackedPhotos = true
    static let showsLinkCardSite = true
    static let showsAvatarBorder = true
    static let showsMediaBadges = true
    static let showsSeparators = true
    static let showsReplyLabel = true
    static let showsReplyLines = true
    static let showsLinkCardImage = true
    static let drawsReactionGlowInHDR = true
    static let reactionGlowIcons: ReactionGlowIcons = .none
    static let reactionGlowFillsWidthWhenAlone = false
    static let reactionGlowLightFavouriteColor: ReactionGlowLightFavouriteColor = .orange
}
