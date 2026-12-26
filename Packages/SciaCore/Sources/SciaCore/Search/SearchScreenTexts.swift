import Foundation

/// 検索タブに表示する文言。
public enum SearchScreenTexts {
    /// 検索欄のプレースホルダー。
    public static let placeholder = TextLists.plain([String(localized: "ユーザー", bundle: .module), String(localized: "ハッシュタグ", bundle: .module), String(localized: "投稿", bundle: .module), "URL"])
    public static let showAll = String(localized: "すべて見る", bundle: .module, comment: "種類ごとの結果の末尾に置く、その種類の結果をすべて表示する行。")
    public static let recentsHeading = String(localized: "最近の検索", bundle: .module, comment: "最近の検索の見出し。")
    public static let clearRecents = String(localized: "消去", bundle: .module, comment: "最近の検索をすべて消すボタン。")
    public static let removeRecent = String(localized: "削除", bundle: .module, comment: "最近の検索の行をスワイプして消すボタン。")
}
