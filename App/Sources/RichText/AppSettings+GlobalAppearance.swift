import Foundation
import SciaCore

extension AppSettings {
    /// 投稿の外にも効く項目（アバターの形、漢字の字形、絵文字など）。設定の画面を持たないコンポーネントは、これを読む（docs/appearance.mdの「設定の画面の作り方」）。
    var global: GlobalAppearance {
        GlobalAppearance(AppearanceSource(settings: self))
    }
}

extension GlobalAppearance {
    /// 文字列の`.languageIdentifier`に付ける言語。漢字とかなの書体は、これで選ばれる。
    /// - Parameter textLanguage: 投稿に付いた言語。名前やアプリの文言など、言語の分からない文字ではnil。
    func glyphLanguageIdentifier(for textLanguage: String? = nil) -> String {
        glyphLanguage.identifier(textLanguage: textLanguage, preferredLanguages: Locale.preferredLanguages)
    }
}
