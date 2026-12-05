import Foundation

/// 絵文字のパレット。
public enum EmojiPaletteTexts {
    public static let retry = String(localized: "再試行", bundle: .module)
    public static let delete = String(localized: "削除", bundle: .module)
    public static let noEmojis = String(localized: "並べる絵文字がありません", bundle: .module)
    public static let noResults = String(localized: "見つかりません", bundle: .module)
    public static let search = String(localized: "絵文字を検索", bundle: .module)
    public static let loadingCustomEmojis = String(localized: "カスタム絵文字を読み込んでいます", bundle: .module)
    public static let defaultSkinTone = String(localized: "絵文字の肌の色", bundle: .module, comment: "検索欄の隣の、既定の肌の色を選ぶボタンの読み上げ。")
    public static let firstPersonSkinTone = String(localized: "左の人", bundle: .module, comment: "2人の絵文字の長押しのメニューで、2人それぞれの肌の色を選ぶ段の見出し。")
    public static let secondPersonSkinTone = String(localized: "右の人", bundle: .module)
    public static let insertEmoji = String(localized: "入力", bundle: .module, comment: "2人の絵文字の長押しのメニューで、選んだ肌の色の絵文字を入れる。")
}

extension StandardEmojiGroup {
    /// グループの名前（`Tools/internal/emojidata/emoji.go`の`groupTitles`）と、グループのボタンのSF Symbolsの名前。
    private static let symbolNames: [String: String] = [
        "顔と感情": "face.smiling",
        "人と体": "hand.raised",
        "動物と自然": "pawprint",
        "食べ物と飲み物": "fork.knife",
        "旅行と場所": "car",
        "活動": "soccerball",
        "物": "lightbulb",
        "記号": "number",
        "旗": "flag",
    ]

    /// グループのボタンのSF Symbolsの名前。表にない名前ならnil。
    public static func symbolName(forTitle title: String) -> String? {
        symbolNames[title]
    }
}
