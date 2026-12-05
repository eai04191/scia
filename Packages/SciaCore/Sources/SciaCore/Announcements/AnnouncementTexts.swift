import Foundation

/// サーバーのお知らせのシートに出す文言。
public enum AnnouncementTexts {
    public static let title = String(localized: "サーバーのお知らせ", bundle: .module)
    public static let unreadable = String(localized: "読めなかったお知らせ", bundle: .module, comment: "読めなかったお知らせの行。")
    public static let loadFailure = String(localized: "お知らせを読み込めませんでした", bundle: .module, comment: "読み込み失敗時の見出し。お知らせリストの上の行と、1件もないときの表示に使う。")
    public static let retry = String(localized: "再試行", bundle: .module)
    public static let empty = String(localized: "お知らせはありません", bundle: .module)

    public static func dateAccessibilityLabel(date: String, isUnread: Bool) -> String {
        isUnread ? String(localized: "\(date)、未読", bundle: .module, comment: "日付の読み上げ。未読のお知らせは、未読であることを添える。") : date
    }
}
