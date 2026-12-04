import Foundation

/// 設定値を画面操作を経由せずキー指定で読み書きする。デバッグ版の`scia-debug://settings`で使用する（docs/debug-urls.md）。
/// 対象となるキーは、設定画面ごとのプリセットキー（`AppSettings.keys(of:)`）およびタブ画面等のプリセット対象外の値。
public struct SettingsDirectEntry: Hashable, Sendable {
    public let key: String
    /// 設定画面上の階層と項目名（「メディア > 高画質のサムネイル」）。
    public let place: String
    /// 現在の値。未設定（アプリの既定値を使用中）ならnil。
    public let value: PresetValue?
}

public enum SettingsDirectAccessError: Error, Equatable, Sendable {
    case unknownKey(String)
    /// JSONの真偽値、数値、文字列、文字列配列、nullのいずれでもない。
    case unreadableValue(String)
    /// アプリがその値を解釈できない（型不一致、未知の選択肢、範囲外など）。読み込み側が既定値へフォールバックし、書き込みが反映されないため。
    case unreadable(key: String, value: PresetValue)
    /// タブの並び項目に未知の名前が含まれている。
    case unknownTabItems([String])
}

extension PresetValue {
    /// JSON文字列から生成する。nullは`.null`になる。
    public init(json: String) throws(SettingsDirectAccessError) {
        let decoder = JSONDecoder()
        let data = Data(json.utf8)
        if let value = try? decoder.decode(Bool.self, from: data) {
            self = .bool(value)
        } else if let value = try? decoder.decode(Double.self, from: data) {
            self = .number(value)
        } else if let value = try? decoder.decode(String.self, from: data) {
            self = .text(value)
        } else if let value = try? decoder.decode([String].self, from: data) {
            self = .list(value)
        } else if (try? decoder.decode(JSONNull.self, from: data)) != nil {
            self = .null
        } else {
            throw .unreadableValue(json)
        }
    }

    /// JSONシリアライズ表現。
    public var json: String {
        let object: Any = switch self {
        case .bool(let value): value
        case .number(let value): value
        case .text(let value): value
        case .list(let value): value
        case .null: NSNull()
        }
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

private struct JSONNull: Decodable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard container.decodeNil() else {
            throw DecodingError.typeMismatch(JSONNull.self, .init(codingPath: [], debugDescription: "not null"))
        }
    }
}

extension AppSettings {
    /// `account`アカウントにおけるタブの並び順。
    public static let tabLayoutDirectKey = "tabLayout"
    /// タブ切り替えメニューに「カスタマイズ」を表示するか。アプリ全体で1つの設定。
    public static let showsTabMenuCustomizeDirectKey = "showsTabMenuCustomize"
    /// 自動翻訳の対象言語、翻訳モード、除外ユーザーのハンドル。プリセットに含まれない値。
    public static let autoTranslationLanguagesDirectKey = "autoTranslationLanguages"
    public static let autoTranslationStrategyDirectKey = "autoTranslationStrategy"
    public static let autoTranslationExcludedHandlesDirectKey = "autoTranslationExcludedHandles"

    /// 参照中のプリセット値と`account`のタブ設定を、設定画面の並び順で列挙する。
    public func directEntries(account: String) -> [SettingsDirectEntry] {
        let presetEntries = Self.directPlaces.map { key, place in
            SettingsDirectEntry(key: key, place: place, value: value(key))
        }
        let tabs = Self.pagePath(.tabs).joined(separator: " > ")
        let translation = Self.pagePath(.autoTranslation).joined(separator: " > ")
        return presetEntries + [
            SettingsDirectEntry(key: Self.tabLayoutDirectKey, place: tabs, value: .list(tabLayout(for: account).tokens)),
            SettingsDirectEntry(key: Self.showsTabMenuCustomizeDirectKey, place: tabs, value: .bool(showsTabMenuCustomize)),
            SettingsDirectEntry(key: Self.autoTranslationLanguagesDirectKey, place: translation, value: .list(autoTranslationLanguages)),
            SettingsDirectEntry(key: Self.autoTranslationStrategyDirectKey, place: translation, value: .text(autoTranslationStrategy.rawValue)),
            SettingsDirectEntry(key: Self.autoTranslationExcludedHandlesDirectKey, place: translation, value: .list(autoTranslationExcludedHandles)),
        ]
    }

    /// 画面操作時と同様に、参照中のプリセットへ書き込む。タブ設定は`account`のアカウントに対して書き込む。
    /// 将来のバージョンが保存した値を模擬するため、現バージョンで解釈できない値も検証せずプリセットに書き込む。旧バージョンで未知の値を表示・編集・保持できるか検証する用途（docs/settings-storage.md）。
    /// キーは登録済みのプリセットキーに限る。
    public func setAsNewerVersion(_ value: PresetValue, forKey key: String) throws(SettingsDirectAccessError) {
        guard SettingKeyRegistry.isRegistered(key) else { throw .unknownKey(key) }
        guard value.isStorable else { throw .unreadable(key: key, value: value) }
        write(value, key)
    }

    public func setDirectly(_ value: PresetValue, forKey key: String, account: String) throws(SettingsDirectAccessError) {
        switch key {
        case PostLayoutPart.presetKey: try setLayoutDirectly(value, forKey: key, as: PostLayoutPart.self)
        case QuoteLayoutPart.presetKey: try setLayoutDirectly(value, forKey: key, as: QuoteLayoutPart.self)
        case NotificationLayoutPart.presetKey: try setLayoutDirectly(value, forKey: key, as: NotificationLayoutPart.self)
        case Self.tabLayoutDirectKey:
            guard case .list(let tokens) = value else { throw .unreadable(key: key, value: value) }
            // タブにはリストやハッシュタグなど可変名を含む項目があり固定語彙のリストでは判定できないため、パーサー結果で判定する。
            let unknown = tokens.filter { if case .unavailable = MenuLayout<TabItem>.element(from: $0) { true } else { false } }
            guard unknown.isEmpty else { throw .unknownTabItems(unknown) }
            setTabLayout(MenuLayout<TabItem>(tokens: tokens), for: account)
        case Self.showsTabMenuCustomizeDirectKey:
            guard case .bool(let isOn) = value else { throw .unreadable(key: key, value: value) }
            showsTabMenuCustomize = isOn
        case Self.autoTranslationLanguagesDirectKey:
            guard case .list(let languages) = value else { throw .unreadable(key: key, value: value) }
            autoTranslationLanguages = languages
        case Self.autoTranslationStrategyDirectKey:
            guard case .text(let raw) = value, let strategy = TranslationStrategy(rawValue: raw) else { throw .unreadable(key: key, value: value) }
            autoTranslationStrategy = strategy
        case Self.autoTranslationExcludedHandlesDirectKey:
            guard case .list(let handles) = value else { throw .unreadable(key: key, value: value) }
            autoTranslationExcludedHandles = handles
        default:
            guard Self.directPlaces.contains(where: { $0.key == key }) else { throw .unknownKey(key) }
            // レイアウト並びは未知のトークンも将来のバージョンで追加されたものとして読み込めるため、登録済みの許容値定義でも検証する。
            guard SettingKeyRegistry.spec(key)?.accepts(value) == true, canReadDirectly(value, forKey: key) else { throw .unreadable(key: key, value: value) }
            write(value, key)
        }
    }

    /// レイアウトは、記述した値のみがこのプリセットのオーバーライド値となり、未記述の値は親プリセットに従う（`setLayoutText`）。
    private func setLayoutDirectly<Part: LayoutPart>(_ value: PresetValue, forKey key: String, as part: Part.Type) throws(SettingsDirectAccessError) {
        guard case .text(let text) = value, setLayoutText(text, as: part) else { throw .unreadable(key: key, value: value) }
    }

    /// 「外観」の「投稿」の選択項目は個別ではなく`AppearanceChoices`として一括読み込みするため、往復変換で元に戻るかで検証する。
    /// それ以外の値は、プリセット比較画面と同じ読み込み経路でそのキーを参照する設定値を評価して検証する。
    private func canReadDirectly(_ value: PresetValue, forKey key: String) -> Bool {
        if let field = AppearanceStorage.fieldNames.first(where: { AppearanceStorage.key($0) == key }) {
            return AppearanceStorage.fields(of: AppearanceStorage.choices(from: [field: value]))[field] == value
        }
        let reads = Self.comparisonEntries.filter { $0.keys.contains(key) }.map(\.read)
        guard !reads.isEmpty else { return false }
        return canRead(value, forKey: key) {
            for read in reads { _ = read(self) }
        }
    }

    private static let comparisonEntries = PresetComparison.catalog(languageName: { $0 }, deviceLanguageName: "").flatMap(\.entries)

    /// プリセットのキーと設定画面上の階層パス。そのキーを含む画面のうち、保持キー数が最少の画面を所属場所とする（親カテゴリの画面は配下画面のキーも含むため）。
    private static let directPlaces: [(key: String, place: String)] = {
        let pages = SettingsPage.allCases.map { (page: $0, keys: keys(of: $0)) }
        var seen: Set<String> = []
        var places: [(key: String, place: String)] = []
        for (_, keys) in pages {
            for key in keys where seen.insert(key).inserted {
                let page = pages.filter { $0.keys.contains(key) }.min { $0.keys.count < $1.keys.count }?.page
                let path = (page.map { pagePath($0) } ?? []) + [itemTitles[key]].compactMap(\.self)
                places.append((key, path.joined(separator: " > ")))
            }
        }
        return places
    }()

    /// トップ画面から`page`までの画面タイトル列。同名画面（表示の「投稿」と操作の「投稿」）を区別するため。
    private static func pagePath(_ page: SettingsPage) -> [String] {
        var path = [page.title()]
        var current = page
        while let parent = parentPages[current] {
            path.insert(parent.title(), at: 0)
            current = parent
        }
        return path
    }

    /// 各画面と、その画面への遷移行を持つ親画面の対応表。
    private static let parentPages: [SettingsPage: SettingsPage] = {
        var parents: [SettingsPage: SettingsPage] = [:]
        for page in SettingsPage.allCases {
            for case .page(let child) in (page.sections ?? []).flatMap(\.rows) { parents[child] = page }
            if let screen = ObjectActionsScreen(page) {
                for child in [screen.menu, screen.actionBar].compactMap(\.self) + screen.swipes.map(\.page) { parents[child] = page }
            }
        }
        return parents
    }()

    /// 画面内で各キーに対応する行のタイトル。外観項目にはカテゴリ名を先頭に付ける。
    private static let itemTitles: [String: String] = {
        var titles: [String: String] = [:]
        for item in SettingsItem.allCases {
            for key in keys(of: item) { titles[key] = item.title }
        }
        for choice in AppearanceChoice.allCases {
            titles[AppearanceStorage.key(choice.field)] = choice.title
        }
        // テキスト項目は画面内ではセクション見出しで区別するため、テキスト名も付与する。
        func valueTitle(_ value: AppearanceValue) -> String { AppearanceTexts.text(of: value).map { $0.qualifiedTitle(value.title) } ?? value.title }
        func choiceTitle(_ choice: AppearanceChoice) -> String { choice.text.map { $0.qualifiedTitle(choice.title) } ?? choice.title }
        let pages = (AppearancePage.all + AppearancePage.quoteAll).map { ($0.title, $0.values, $0.choices) } + NotificationAppearancePage.all.map { ($0.title, $0.values, $0.choices) }
        for (title, values, choices) in pages {
            for value in values { titles[appearanceKey(value)] = "\(title) > \(valueTitle(value))" }
            for choice in choices {
                titles[AppearanceStorage.key(choice.field)] = "\(title) > \(choiceTitle(choice))"
            }
        }
        for page in SettingsPage.allCases {
            guard let actionsKey = actionsKey(of: page) else { continue }
            titles[key(of: .tap, in: actionsKey)] = "tap"
            titles[key(of: .longPress, in: actionsKey)] = "longPress"
        }
        return titles
    }()
}
