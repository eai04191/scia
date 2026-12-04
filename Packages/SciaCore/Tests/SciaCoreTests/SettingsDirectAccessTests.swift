import Foundation
import Testing
import SciaTesting
@testable import SciaCore

/// 設定の値を、画面をたどらずにキーで読み書きする（`scia-debug://settings`）。
@Suite(.scratch)
@MainActor
struct SettingsDirectAccessTests {
    private func makeSettings() -> AppSettings {
        AppSettings(defaults: TestScratch.defaults("SettingsDirectAccessTests")).forAccount("me@example.com")
    }

    /// 書き込んだ値は画面から変更したときと同じ設定値として読み取れる。
    @Test func writesThroughThePreset() throws {
        let settings = makeSettings()
        try settings.setDirectly(PresetValue(json: "false"), forKey: AppSettings.Keys.usesOriginalThumbnailsOnExpensiveNetwork, account: "me@example.com")
        #expect(!settings.usesOriginalThumbnailsOnExpensiveNetwork)

        try settings.setDirectly(PresetValue(json: "\"right\""), forKey: AppearanceStorage.key(AppearanceChoice.linkCardThumbnailSide.field), account: "me@example.com")
        #expect(settings.appearance.linkCardThumbnailSide == .right)

        try settings.setDirectly(.text("item:openThread"), forKey: "objectActions.status.longPress", account: "me@example.com")
        #expect(settings.statusActions.longPress == .item(.openThread))

        let tokens = Array(settings.postActionBarLayout.tokens.reversed())
        try settings.setDirectly(.list(tokens), forKey: AppSettings.Keys.postActionBarLayout, account: "me@example.com")
        #expect(settings.postActionBarLayout.tokens == tokens)

        try settings.setDirectly(.number(30), forKey: AppSettings.appearanceKey(AppearanceCatalog.rowPaddingTop), account: "me@example.com")
        #expect(settings.value(of: AppearanceCatalog.rowPaddingTop) == 30)
    }

    /// 設定画面の行に対応するキーは、階層と行名を付けて並び、設定中の値が一覧に出力される。
    @Test func listsItemsWithTheirPlace() throws {
        let settings = makeSettings()
        let key = AppSettings.Keys.usesOriginalThumbnailsOnExpensiveNetwork
        try settings.setDirectly(.bool(false), forKey: key, account: "me@example.com")

        let entry = try #require(settings.directEntries(account: "me@example.com").first { $0.key == key })
        #expect(entry.place == "表示 > メディア > 高画質のサムネイル")
        #expect(entry.value == .bool(false))
    }

    /// 「外観」の「投稿」「引用」「通知」にあるテキスト項目は、対象画面とテキスト名で場所を示す。
    /// 画面上は「大きさ」のように表示されるため、テキスト名がないと同じ画面内のテキスト項目を区別できない。
    @Test func textItemsNameTheirPageAndText() throws {
        let entries = makeSettings().directEntries(account: "me@example.com")
        for text in AppearanceTexts.all {
            for value in text.values {
                let entry = try #require(entries.first { $0.key == "appearanceValue.\(value.id)" }, "\(value.id)")
                #expect(entry.place.hasSuffix(" > \(text.qualifiedTitle(value.title))"), "\(entry.place)")
            }
        }
    }

    /// 対象操作の画面にあるすべてのキーが、一覧に1回ずつ含まれる。
    @Test func listsEachKeyOnce() {
        let keys = makeSettings().directEntries(account: "me@example.com").map(\.key)
        #expect(Set(keys).count == keys.count)
        #expect(keys.contains("objectActions.status.tap"))
        #expect(keys.contains(AppSettings.Keys.postActionBarLayout))
    }

    /// 未知のキーとアプリが解釈できない値は、書き込まずにエラーにする。値の選択肢を持たないキーでも、範囲外の数値や未知の選択肢でも同様とする。
    @Test func rejectsUnknownKeyAndUnreadableValues() throws {
        let settings = makeSettings()
        let account = "me@example.com"
        #expect(throws: SettingsDirectAccessError.unknownKey("nope")) {
            try settings.setDirectly(.bool(true), forKey: "nope", account: account)
        }
        let thumbnails = AppSettings.Keys.usesOriginalThumbnailsOnExpensiveNetwork
        #expect(throws: SettingsDirectAccessError.unreadable(key: thumbnails, value: .text("off"))) {
            try settings.setDirectly(.text("off"), forKey: thumbnails, account: account)
        }
        let thumbnailSide = AppearanceStorage.key(AppearanceChoice.linkCardThumbnailSide.field)
        #expect(throws: SettingsDirectAccessError.unreadable(key: thumbnailSide, value: .text("not-a-side"))) {
            try settings.setDirectly(.text("not-a-side"), forKey: thumbnailSide, account: account)
        }
        let padding = AppSettings.appearanceKey(AppearanceCatalog.rowPaddingTop)
        #expect(throws: SettingsDirectAccessError.unreadable(key: padding, value: .number(1000))) {
            try settings.setDirectly(.number(1000), forKey: padding, account: account)
        }
        #expect(throws: SettingsDirectAccessError.unreadable(key: "objectActions.status.tap", value: .text("item:nope"))) {
            try settings.setDirectly(.text("item:nope"), forKey: "objectActions.status.tap", account: account)
        }
        #expect(settings.usesOriginalThumbnailsOnExpensiveNetwork)
        #expect(settings.value(of: AppearanceCatalog.rowPaddingTop) == AppearanceCatalog.rowPaddingTop.defaultValue)
    }

    /// 一覧に含まれるすべてのキーは、アプリが解釈できない値を拒否する。解釈できないキーを検証せずに書き込まないようにするため。
    @Test func everyListedKeyRejectsUnreadableValue() {
        let settings = makeSettings()
        // 翻訳対象言語と翻訳除外ハンドルは任意の文字列配列を受け付けるため、型の異なる値で検証する。
        let freeLists = [AppSettings.autoTranslationLanguagesDirectKey, AppSettings.autoTranslationExcludedHandlesDirectKey]
        for entry in settings.directEntries(account: "me@example.com") {
            let unreadable: PresetValue = freeLists.contains(entry.key) ? .text("\u{1}") : .list(["\u{1}"])
            #expect(throws: SettingsDirectAccessError.self, "\(entry.key)") {
                try settings.setDirectly(unreadable, forKey: entry.key, account: "me@example.com")
            }
        }
    }

    /// 「アカウント設定に従う」を選べる真偽値設定は、真偽値とnullを相互に切り替えられる。
    @Test func switchesOptionalBoolAndNull() throws {
        let settings = makeSettings()
        let key = AppearanceStorage.key(AppearanceChoice.animatesAvatars.field)
        try settings.setDirectly(.bool(false), forKey: key, account: "me@example.com")
        #expect(settings.appearance.animatesAvatars == false)
        try settings.setDirectly(.null, forKey: key, account: "me@example.com")
        #expect(settings.appearance.animatesAvatars == nil)
    }

    /// タブの並びは対象アカウントの設定に書き込み、未知の項目が含まれる場合は書き込まない。
    @Test func writesTabLayoutOfTheAccount() throws {
        let settings = makeSettings()
        let tokens = ["item:home", "more", "item:notifications", "hidden:search"]
        try settings.setDirectly(.list(tokens), forKey: AppSettings.tabLayoutDirectKey, account: "me@example.com")
        #expect(Array(settings.tabLayout(for: "me@example.com").tokens.prefix(4)) == tokens)
        #expect(settings.tabLayout(for: "other@example.com") == TabItem.defaultLayout)

        #expect(throws: SettingsDirectAccessError.unknownTabItems(["item:nope"])) {
            try settings.setDirectly(.list(["item:home", "item:nope"]), forKey: AppSettings.tabLayoutDirectKey, account: "me@example.com")
        }
    }

    /// 自動翻訳画面のプリセット対象外の値も書き込めるが、未知の翻訳モードは拒否する。
    @Test func writesAutoTranslationValuesOutsidePresets() throws {
        let settings = makeSettings()
        let account = "me@example.com"
        try settings.setDirectly(.list(["en", "ko"]), forKey: AppSettings.autoTranslationLanguagesDirectKey, account: account)
        try settings.setDirectly(.text("highFidelity"), forKey: AppSettings.autoTranslationStrategyDirectKey, account: account)
        #expect(settings.autoTranslationLanguages == ["en", "ko"])
        #expect(settings.autoTranslationStrategy == .highFidelity)
        #expect(throws: SettingsDirectAccessError.unreadable(key: AppSettings.autoTranslationStrategyDirectKey, value: .text("fast"))) {
            try settings.setDirectly(.text("fast"), forKey: AppSettings.autoTranslationStrategyDirectKey, account: account)
        }
    }

    /// JSONの値は真偽値、数値、文字列、文字列配列、nullのみ解釈し、それ以外は拒否する。
    @Test func readsJSONValues() throws {
        #expect(try PresetValue(json: "true") == .bool(true))
        #expect(try PresetValue(json: "1.5") == .number(1.5))
        #expect(try PresetValue(json: "\"a\"") == .text("a"))
        #expect(try PresetValue(json: "[\"a\",\"b\"]") == .list(["a", "b"]))
        #expect(try PresetValue(json: "null") == .null)
        #expect(throws: SettingsDirectAccessError.unreadableValue("{}")) { try PresetValue(json: "{}") }
    }
}
