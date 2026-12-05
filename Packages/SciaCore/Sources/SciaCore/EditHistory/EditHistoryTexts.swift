import Foundation

/// 編集履歴の画面に出す文言。
public enum EditHistoryTexts {
    public static let title = String(localized: "編集履歴", bundle: .module)
    public static let loadFailure = String(localized: "編集履歴を読み込めませんでした", bundle: .module)
    public static let retry = String(localized: "再試行", bundle: .module)
    public static let pollOptionsTitle = String(localized: "投票の選択肢", bundle: .module, comment: "各バージョンの投票の選択肢の上に出す見出し。")

    /// 各バージョンの注意書きの読み上げ。
    public static func spoilerAccessibilityLabel(_ text: String) -> String {
        TextLists.joined([PostTexts.contentWarningLabel, text])
    }

    public static func insertedAccessibilityText(_ text: String) -> String {
        String(localized: "追加：\(text)", bundle: .module, comment: "差分の読み上げで、足した部分。色と線は読み上げられないため、言葉で示す。")
    }

    public static func removedAccessibilityText(_ text: String) -> String {
        String(localized: "削除：\(text)", bundle: .module, comment: "差分の読み上げで、消した部分。")
    }

    public static let insertedParagraphBreak = String(localized: "追加：段落の区切り", bundle: .module, comment: "差分の読み上げで、文字を変えずに段落を分けた位置。")
}
