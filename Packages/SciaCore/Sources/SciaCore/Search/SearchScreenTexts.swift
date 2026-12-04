/// 検索タブに表示する文言。
public enum SearchScreenTexts {
    /// 検索欄のプレースホルダー。
    public static let placeholder = TextLists.plain(["ユーザー", "ハッシュタグ", "投稿", "URL"])
    /// 種類ごとの結果の末尾に置く、その種類の結果をすべて表示する行。
    public static let showAll = "すべて見る"
    /// 最近の検索の見出しと、すべて消去するボタン。
    public static let recentsHeading = "最近の検索"
    public static let clearRecents = "消去"
    /// 最近の検索の行をスワイプして消すボタン。
    public static let removeRecent = "削除"
}
