import Foundation
internal import SwiftProtobuf

/// 永続化ドキュメントのフィールドと`SettingsStore`の値を相互変換する（docs/settings-storage.md）。
/// 保存形式へシリアライズする際は、前回の保存データのうち現バージョンで未知のフィールドや読み込めなかった値を保持する。
enum SettingsDocumentFields {
    // MARK: カスタム絵文字の表示のルール

    /// 未知の表示方法を持つルールと、URLとしてパースできないルールは読み込まない。
    static func customEmojiDisplayRules(_ stored: [Scia_Settings_V1_CustomEmojiDisplayRule]) -> [CustomEmojiDisplayRule] {
        stored.compactMap { rule in
            guard let display = CustomEmojiDisplay(rawValue: rule.display), let url = URL(string: rule.url), let staticURL = URL(string: rule.staticURL) else { return nil }
            return CustomEmojiDisplayRule(id: CustomEmojiID(shortcode: rule.shortcode, domain: rule.domain), display: display, url: url, staticUrl: staticURL)
        }
    }

    /// 未知の表示方法を持つルールの絵文字一覧。URLとしてパースできないルールは含めない。
    static func unavailableCustomEmojis(_ stored: [Scia_Settings_V1_CustomEmojiDisplayRule]) -> [CustomEmoji] {
        stored.compactMap { rule in
            guard CustomEmojiDisplay(rawValue: rule.display) == nil, let url = URL(string: rule.url), let staticURL = URL(string: rule.staticURL) else { return nil }
            return CustomEmoji(shortcode: rule.shortcode, url: url, staticUrl: staticURL, domain: rule.domain)
        }
    }

    /// 読み込めなかったルールは、同一絵文字のルールが再設定されていない限り保持する。
    static func stored(_ rules: [CustomEmojiDisplayRule], previous: [Scia_Settings_V1_CustomEmojiDisplayRule]) -> [Scia_Settings_V1_CustomEmojiDisplayRule] {
        func id(_ rule: Scia_Settings_V1_CustomEmojiDisplayRule) -> CustomEmojiID {
            CustomEmojiID(shortcode: rule.shortcode, domain: rule.domain)
        }
        let previousByID = Dictionary(previous.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let written = rules.map { rule in
            var stored = previousByID[rule.id] ?? Scia_Settings_V1_CustomEmojiDisplayRule()
            stored.shortcode = rule.id.shortcode
            stored.domain = rule.id.domain
            stored.display = rule.display.rawValue
            stored.url = rule.url.absoluteString
            stored.staticURL = rule.staticUrl.absoluteString
            return stored
        }
        let read = Set(customEmojiDisplayRules(previous).map(\.id))
        let ids = Set(rules.map(\.id))
        let unread = previous.filter { !read.contains(id($0)) && !ids.contains(id($0)) }
        return written + unread
    }

    // MARK: ユーザーの表示のルール

    /// 未知のフィールドのみを残したルール（`stored(_:previous:)`）は、解釈可能な値がないため読み込まない。
    static func userDisplayRules(_ stored: [String: Scia_Settings_V1_UserDisplayRule]) -> [String: UserDisplayRule] {
        stored.compactMapValues { rule in
            let read = UserDisplayRule(name: rule.hasName ? rule.name : nil, avatarFile: rule.hasAvatarFile ? rule.avatarFile : nil, stopsAnimation: rule.stopsAnimation)
            return read.isEmpty ? nil : read
        }
    }

    /// ルールを削除しても、現バージョンで未知のフィールドを含む場合は、既知のフィールドのみをクリアして残す。
    static func stored(_ rules: [String: UserDisplayRule], previous: [String: Scia_Settings_V1_UserDisplayRule]) -> [String: Scia_Settings_V1_UserDisplayRule] {
        let removed = previous.filter { rules[$0.key] == nil && !$0.value.unknownFields.data.isEmpty }.mapValues { rule in
            var cleared = rule
            cleared.clearName()
            cleared.clearAvatarFile()
            cleared.stopsAnimation = false
            return cleared
        }
        return rules.reduce(into: removed) { stored, entry in
            var rule = previous[entry.key] ?? Scia_Settings_V1_UserDisplayRule()
            if let name = entry.value.name { rule.name = name } else { rule.clearName() }
            if let file = entry.value.avatarFile { rule.avatarFile = file } else { rule.clearAvatarFile() }
            rule.stopsAnimation = entry.value.stopsAnimation
            stored[entry.key] = rule
        }
    }

    // MARK: 旧バージョンの保存先

    /// 永続化ドキュメントを持たない端末向けに、旧バージョンが保存したキーからドキュメントを構築する。実際に保存されるのはいずれかの値が変更されたとき。
    /// 旧バージョンのキーは削除しない（このドキュメント形式に対応していないさらに古いビルドへダウングレードした際にも読み込めるようにするため）。
    static func legacyDocument(in defaults: UserDefaults) -> Scia_Settings_V1_SettingsDocument {
        var document = Scia_Settings_V1_SettingsDocument()
        document.presets = (defaults.data(forKey: LegacyKeys.presets).flatMap(PresetLibrary.init(legacyJSON:)) ?? PresetLibrary()).message
        let userDisplayRules = defaults.data(forKey: LegacyKeys.userDisplayRules).flatMap { try? JSONDecoder().decode([String: UserDisplayRule].self, from: $0) } ?? [:]
        document.synced.userDisplayRules = stored(userDisplayRules, previous: [:])
        document.synced.autoTranslationExcludedHandles = defaults.stringArray(forKey: LegacyKeys.autoTranslationExcludedHandles) ?? []
        let customEmojiDisplayRules = defaults.data(forKey: LegacyKeys.customEmojiDisplayRules).flatMap { try? JSONDecoder().decode([CustomEmojiDisplayRule].self, from: $0) } ?? []
        document.synced.customEmojiDisplayRules = stored(customEmojiDisplayRules, previous: [])
        if let tone = defaults.object(forKey: LegacyKeys.emojiSkinTone) as? Int {
            document.synced.emojiSkinTone = Int32(tone)
        }
        if let shows = defaults.object(forKey: LegacyKeys.showsTabMenuCustomize) as? Bool {
            document.synced.showsTabMenuCustomize = shows
        }
        for (account, value) in AccountScopedDefaults.accountValues(named: LegacyKeys.tabLayout, in: defaults) {
            guard let tokens = value as? [String] else { continue }
            document.synced.tabLayouts[account] = Scia_Settings_V1_TokenList.with { $0.tokens = tokens }
        }
        document.device.autoTranslationLanguages = defaults.stringArray(forKey: LegacyKeys.autoTranslationLanguages) ?? []
        if let strategy = defaults.string(forKey: LegacyKeys.autoTranslationStrategy) {
            document.device.autoTranslationStrategy = strategy
        }
        return document
    }

    /// 旧バージョンが保存していたキー。
    enum LegacyKeys {
        static let presets = "settings.presets"
        static let userDisplayRules = "settings.userDisplayRules"
        static let autoTranslationExcludedHandles = "settings.autoTranslationExcludedHandles"
        static let autoTranslationLanguages = "settings.autoTranslationLanguages"
        static let autoTranslationStrategy = "settings.autoTranslationStrategy"
        static let customEmojiDisplayRules = "settings.customEmojiDisplayRules"
        static let emojiSkinTone = "settings.emojiSkinTone"
        static let showsTabMenuCustomize = "settings.showsTabMenuCustomize"
        /// `AccountScopedDefaults`でアカウント別キーの生成に使うベース名。
        static let tabLayout = "tabLayout"
    }
}
