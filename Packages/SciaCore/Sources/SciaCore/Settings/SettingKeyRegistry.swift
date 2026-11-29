import Foundation

/// プリセットに保存する設定のキーと、その値の種類と選べる値（docs/settings-storage.md）。
/// 画面の構成（`AppSettings.keys(of:)`）とは別に持つ。画面を整理しただけで、キーが消えたことにならないようにするため。
/// ここから書き出した一覧（`Tests/SciaCoreTests/Fixtures/setting-keys.json`）をmainと比べ、キーや選べる値を消したり、種類を変えたりした変更を落とす。
struct SettingKeySpec: Equatable, Sendable {
    enum Kind: String, CaseIterable, Comparable, Sendable {
        case bool, number, text, tokens, layout, none

        static func < (lhs: Kind, rhs: Kind) -> Bool {
            (allCases.firstIndex(of: lhs) ?? 0) < (allCases.firstIndex(of: rhs) ?? 0)
        }
    }

    let kinds: Set<Kind>
    /// 選べる値。文字列なら選択肢、トークンの並びならトークン、レイアウトなら部品と値の名前。nilなら自由に持てる。
    let values: Set<String>?
    /// トークンの並びの、どのプリセットも値を持たないときの並び。
    var defaultTokens: [String]?

    static let bool = SettingKeySpec(kinds: [.bool], values: nil)
    static let number = SettingKeySpec(kinds: [.number], values: nil)

    static func choice<Value: CaseIterable & RawRepresentable<String>>(_: Value.Type) -> SettingKeySpec {
        SettingKeySpec(kinds: [.text], values: Set(Value.allCases.map(\.rawValue)))
    }

    static func menu<Item: MenuItemKind>(_: Item.Type) -> SettingKeySpec {
        SettingKeySpec(kinds: [.tokens], values: Set(MenuLayout<Item>.vocabulary), defaultTokens: Item.defaultLayout.tokens)
    }

    static func action<Item: MenuItemKind>(_: Item.Type) -> SettingKeySpec {
        SettingKeySpec(kinds: [.text], values: Set(ObjectAction<Item>.vocabulary))
    }

    static func layout<Part: LayoutPart>(_: Part.Type) -> SettingKeySpec {
        SettingKeySpec(kinds: [.layout], values: Set(PostLayoutFile.vocabulary(of: Part.self)))
    }

    /// 保存した値を、このバージョンが種類と選べる値のとおりに読めるか。
    func accepts(_ value: PresetValue) -> Bool {
        switch value {
        case .bool: kinds.contains(.bool)
        case .number: kinds.contains(.number)
        case .null: kinds.contains(.none)
        case .text(let text):
            if kinds.contains(.layout) { true } else { kinds.contains(.text) && (values?.contains(text) ?? true) }
        case .list(let tokens): kinds.contains(.tokens) && tokens.allSatisfy { values?.contains($0) ?? true }
        }
    }
}

@MainActor
enum SettingKeyRegistry {
    static func spec(_ key: String) -> SettingKeySpec? {
        specs[key]
    }

    static func isRegistered(_ key: String) -> Bool {
        specs[key] != nil
    }

    /// 登録したキーのすべて。
    static let specs: [String: SettingKeySpec] = {
        typealias Keys = AppSettings.Keys
        var specs: [String: SettingKeySpec] = [
            Keys.usesOriginalThumbnailsOnExpensiveNetwork: .bool,
            Keys.showsStatusBarTicker: .bool,
            Keys.expandsXPosts: .bool,
            Keys.profileNoteLength: .choice(ProfileNoteLength.self),
            Keys.separatesProfilePinned: .bool,
            Keys.showsProfileFeaturedTags: .bool,
            Keys.showsProfileEndorsements: .bool,
            Keys.usesDynamicProfileAccent: .bool,
            Keys.isAutoTranslationEnabled: .bool,
            Keys.ignoresUselessAltText: .bool,
            Keys.loadsUnfetchedMediaFromOrigin: .bool,
            // 言語の識別子。選べる言語は端末で変わるので、選べる値を決めない。
            Keys.autoTranslationTarget: SettingKeySpec(kinds: [.text, .none], values: nil),
            Keys.insertionMotion: .choice(InsertionMotion.self),
            Keys.accentColor: .choice(AccentColorChoice.self),
            Keys.linkBrowser: .choice(LinkBrowser.self),
            Keys.inAppBrowserSpaceAbove: .number,
            Keys.opensInAppBrowserFullScreen: .bool,
            Keys.reblogVisibility: .choice(ReblogVisibility.self),
            Keys.statusMenuLayout: .menu(StatusMenuItem.self),
            Keys.userMenuLayout: .menu(UserMenuItem.self),
            Keys.linkMenuLayout: .menu(LinkMenuItem.self),
            Keys.externalPostMenuLayout: .menu(ExternalPostMenuItem.self),
            Keys.profileTextMenuLayout: .menu(ProfileTextMenuItem.self),
            Keys.customEmojiMenuLayout: .menu(CustomEmojiMenuItem.self),
            Keys.hashtagMenuLayout: .menu(HashtagMenuItem.self),
            Keys.reactionMenuLayout: .menu(ReactionMenuItem.self),
            Keys.mediaMenuLayout: .menu(MediaMenuItem.self),
            Keys.composeToolLayout: .menu(ComposeToolItem.self),
            Keys.postActionBarLayout: .menu(PostActionBarItem.self),
            Keys.postLeadingSwipeLayout: .menu(PostSwipeItem.self),
            Keys.postTrailingSwipeLayout: .menu(PostSwipeItem.self),
            Keys.postLayout: .layout(PostLayoutPart.self),
            Keys.notificationLayout: .layout(NotificationLayoutPart.self),
            Keys.quoteLayout: .layout(QuoteLayoutPart.self),
            Keys.showsActionBarItemsInMenu: .bool,
            Keys.showsActionBarLongPressItemsInMenu: .bool,
            Keys.hidesEmptyComposeBar: .bool,
            Keys.keepsComposeBarOpen: .bool,
            Keys.imageUploadSize: .choice(ImageUploadSize.self),
            Keys.videoUploadSize: .choice(VideoUploadSize.self),
            Keys.mediaDynamicRange: .choice(MediaDynamicRange.self),
            Keys.viewerMediaDynamicRange: .choice(MediaDynamicRange.self),
        ]
        let actions: [(String, SettingKeySpec)] = [
            (Keys.statusActions, .action(StatusMenuItem.self)),
            (Keys.quotedStatusActions, .action(StatusMenuItem.self)),
            (Keys.notificationActions, .action(StatusMenuItem.self)),
            (Keys.userActions, .action(UserMenuItem.self)),
            (Keys.linkActions, .action(LinkMenuItem.self)),
            (Keys.externalPostActions, .action(ExternalPostMenuItem.self)),
            (Keys.hashtagActions, .action(HashtagMenuItem.self)),
            (Keys.reactionActions, .action(ReactionMenuItem.self)),
            (Keys.mediaActions, .action(MediaMenuItem.self)),
        ]
        for (key, spec) in actions {
            specs[AppSettings.key(of: .tap, in: key)] = spec
            specs[AppSettings.key(of: .longPress, in: key)] = spec
        }
        for item in AppearanceCatalog.values + NotificationAppearanceCatalog.values {
            specs[item.presetKey] = .number
        }
        let fields = AppearanceStorage.fields(of: AppearanceChoices())
        let mirror = Dictionary(Mirror(reflecting: AppearanceChoices()).children.compactMap { child in child.label.map { ($0, child.value) } }, uniquingKeysWith: { first, _ in first })
        for (name, value) in fields {
            // 文字ごとのカスタム絵文字の選択は、`AppearanceChoices`のプロパティではなく、真偽を名前ごとに分けて持つ（`AppearanceStorage`）。
            let field = mirror[name] ?? (value == .null ? Bool?.none as Any : nil)
            specs[AppearanceStorage.key(name)] = appearanceSpec(default: value, field: field)
        }
        return specs
    }()

    /// 「外観」の「投稿」の選択肢の、種類と選べる値。既定の値と、`AppearanceChoices`のプロパティの型から決める。
    /// 既定がnilのプロパティは、なしも選べる。
    private static func appearanceSpec(default value: PresetValue, field: Any?) -> SettingKeySpec {
        let type = field.map { Swift.type(of: $0) }
        let wrapped = (type as? any OptionalWrapping.Type)?.wrappedType ?? type
        let optional = type is any OptionalWrapping.Type || value == .null
        var kinds: Set<SettingKeySpec.Kind>
        switch value {
        case .bool: kinds = [.bool]
        case .number: kinds = [.number]
        case .text: kinds = [.text]
        case .list: kinds = [.tokens]
        case .null: kinds = wrapped == Bool.self ? [.bool] : [.text]
        }
        if optional { kinds.insert(.none) }
        let values = wrapped.flatMap(rawValues(of:)).map(Set.init)
        return SettingKeySpec(kinds: kinds, values: kinds.contains(.text) ? values : nil)
    }

    /// 文字列の`rawValue`を持つ列挙の、すべての値。
    private static func rawValues(of type: Any.Type) -> [String]? {
        guard let caseIterable = type as? any CaseIterable.Type else { return nil }
        func cases<T: CaseIterable>(_: T.Type) -> [Any] { Array(T.allCases) }
        let all = cases(caseIterable)
        let raws = all.compactMap { ($0 as? any RawRepresentable<String>)?.rawValue }
        return raws.count == all.count ? raws : nil
    }
}

/// `Optional`の中の型を取り出す。
private protocol OptionalWrapping {
    static var wrappedType: Any.Type { get }
}

extension Optional: OptionalWrapping {
    fileprivate static var wrappedType: Any.Type { Wrapped.self }
}

extension MenuLayout {
    /// 並びに保存するトークンのすべて。
    static var vocabulary: [String] {
        ["separator", "row", "more"] + MenuRowSize.allCases.map { "row:\($0.rawValue)" }
            + Item.allCases.flatMap { ["item:\($0.rawValue)", "hidden:\($0.rawValue)"] }
    }
}

extension ObjectAction {
    /// 操作に保存するトークンのすべて。
    static var vocabulary: [String] {
        ["menu", "actionBar"] + Item.allCases.map { "item:\($0.rawValue)" }
    }
}

extension PostLayoutFile {
    /// レイアウトのファイルに書く、部品と値の名前のすべて。`<JSONのキー>:<値>`の形。
    static func vocabulary<Part: LayoutPart>(of _: Part.Type) -> [String] {
        typealias Layout = PartLayout<Part>
        let parts = Part.allCases.map { "part:\($0.rawValue)" }
        let axes = Layout.Axis.allCases.map { "axis:\($0.rawValue)" }
        let alignments = Layout.Alignment.allCases.map { "alignment:\($0.rawValue)" }
        let justifications = Layout.Justification.allCases.map { "justify:\($0.rawValue)" }
        let visibilities = Layout.Visibility.allCases.map { "visibility:\($0.rawValue)" }
        let endings = LayoutTextEnding.allCases.flatMap { ["ending:\($0.rawValue)", "characterEnding:\($0.rawValue)"] }
        let lengths = ["fill", "fit"].map { "length:\($0)" }
        let spacings = ["spacing:none"] + SpacingScale.Level.allCases.map { "level:\($0.rawValue)" }
        let overflows = ["standard", "clip", "visible"].map { "overflow:\($0)" }
        return parts + axes + alignments + justifications + visibilities + endings + lengths + spacings + overflows
    }
}

/// 知らないトークンを含む並びを、ほかの並びに戻すときに、知らないトークンを残す（docs/settings-storage.md）。
enum UnavailableTokens {
    /// `base`に、`tokens`の知らないトークンを入れた並び。知らないトークンは、`tokens`でその前にある一番近い項目か「その他」の後ろに、元の順のまま入れる。
    /// その項目が`base`になければ、並びの先頭に入れる。`base`にすでにある知らないトークンは入れない。
    static func keeping(_ tokens: [String], in base: [String], isKnown: (String) -> Bool) -> [String] {
        var runs: [(anchor: String?, tokens: [String])] = []
        var anchor: String?
        for token in tokens {
            if isKnown(token) {
                if let identity = identity(of: token) { anchor = identity }
                continue
            }
            guard !base.contains(token) else { continue }
            if let last = runs.last, last.anchor == anchor {
                runs[runs.count - 1].tokens.append(token)
            } else {
                runs.append((anchor, [token]))
            }
        }
        var result = base
        for run in runs.reversed() {
            let index = run.anchor.flatMap { anchor in result.firstIndex { identity(of: $0) == anchor } }.map { $0 + 1 } ?? 0
            result.insert(contentsOf: run.tokens, at: index)
        }
        return result
    }

    /// 並びの中で同じものを指すトークンの見分け方。表示と非表示の項目は同じ項目。区切り線は並びに何本もあるので見分けない。
    private static func identity(of token: String) -> String? {
        if token == "more" { return token }
        let parts = token.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0] == "item" || parts[0] == "hidden" else { return nil }
        return "item:\(parts[1])"
    }
}
