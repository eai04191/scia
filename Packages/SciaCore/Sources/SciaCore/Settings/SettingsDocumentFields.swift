import Foundation
internal import SwiftProtobuf

/// 保存先のドキュメントのフィールドと、`SettingsStore`が持つ値を行き来する（docs/settings-storage.md）。
/// 保存の形に書くときは、前に保存していたもののうち、このバージョンが知らないフィールドと読めなかった値を残す。
enum SettingsDocumentFields {
    // MARK: カスタム絵文字の表示のルール

    /// 知らない描き方のルールと、URLとして読めないルールは読まない。
    static func customEmojiDisplayRules(_ stored: [Scia_Settings_V1_CustomEmojiDisplayRule]) -> [CustomEmojiDisplayRule] {
        stored.compactMap { rule in
            guard let display = CustomEmojiDisplay(rawValue: rule.display), let url = URL(string: rule.url), let staticURL = URL(string: rule.staticURL) else { return nil }
            return CustomEmojiDisplayRule(id: CustomEmojiID(shortcode: rule.shortcode, domain: rule.domain), display: display, url: url, staticUrl: staticURL)
        }
    }

    /// 知らない描き方のルールの絵文字。URLとして読めないルールは出さない。
    static func unavailableCustomEmojis(_ stored: [Scia_Settings_V1_CustomEmojiDisplayRule]) -> [CustomEmoji] {
        stored.compactMap { rule in
            guard CustomEmojiDisplay(rawValue: rule.display) == nil, let url = URL(string: rule.url), let staticURL = URL(string: rule.staticURL) else { return nil }
            return CustomEmoji(shortcode: rule.shortcode, url: url, staticUrl: staticURL, domain: rule.domain)
        }
    }

    /// 読まなかったルールは、同じ絵文字のルールを選び直していなければ残す。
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

    /// 知らないフィールドだけを残したルール（`stored(_:previous:)`）は、知っている値がないので読まない。
    static func userDisplayRules(_ stored: [String: Scia_Settings_V1_UserDisplayRule]) -> [String: UserDisplayRule] {
        stored.compactMapValues { rule in
            let read = UserDisplayRule(name: rule.hasName ? rule.name : nil, avatarFile: rule.hasAvatarFile ? rule.avatarFile : nil, stopsAnimation: rule.stopsAnimation)
            return read.isEmpty ? nil : read
        }
    }

    /// ルールを外しても、このバージョンが知らないフィールドを持つルールは、知っているフィールドだけを消して残す。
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

    // MARK: 前の版の保存先

    /// 保存先のドキュメントを持たない端末の、前の版が保存したキーから作る。保存するのは、どれかの値を変えたとき。
    /// 前の版のキーは消さない。このドキュメントを読まない、さらに前のビルドに戻したときに読めるため。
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

    /// 前の版が保存したキー。
    enum LegacyKeys {
        static let presets = "settings.presets"
        static let userDisplayRules = "settings.userDisplayRules"
        static let autoTranslationExcludedHandles = "settings.autoTranslationExcludedHandles"
        static let autoTranslationLanguages = "settings.autoTranslationLanguages"
        static let autoTranslationStrategy = "settings.autoTranslationStrategy"
        static let customEmojiDisplayRules = "settings.customEmojiDisplayRules"
        static let emojiSkinTone = "settings.emojiSkinTone"
        static let showsTabMenuCustomize = "settings.showsTabMenuCustomize"
        /// `AccountScopedDefaults`で、アカウントごとのキーにする名前。
        static let tabLayout = "tabLayout"
    }
}
