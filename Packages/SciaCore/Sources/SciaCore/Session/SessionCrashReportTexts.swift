import Foundation

/// クラッシュした投稿の隔離（docs/crash-quarantine.md）の、チップと報告画面の文言。
public enum CrashReportTexts {
    /// 開発者に送る内容に書く、アプリのバージョン、デバイス、OSバージョン。
    public static func environment(version: String, build: String, device: String, systemVersion: String) -> String {
        TextLists.plain(["\(AppName.display) \(version) (\(build))", device, "iOS \(systemVersion)"])
    }

    public static let quarantinedChip = String(localized: "表示できない投稿がありました", bundle: .module, comment: "表示できない投稿があったことを伝えるチップ。")
    public static let quarantinedChipHint = String(localized: "隠した投稿の詳細を表示します。", bundle: .module)

    public static let mailSubject = String(localized: "\(AppName.display) クラッシュレポート", bundle: .module, comment: "報告のメールの件名。")

    /// 報告画面。
    public enum Screen {
        public static let title = String(localized: "表示できない投稿", bundle: .module)
        public static let close = String(localized: "閉じる", bundle: .module)
        public static let apology = String(localized: "以前この投稿を読み込んだ際に問題が発生したため表示を中止しました。ご不便をおかけして申し訳ありません。", bundle: .module)
        public static let request = String(localized: "この投稿には\(AppName.display)が想定していないデータが含まれている可能性があります。原因を特定して修正するために開発者に情報を提供していただけませんか？", bundle: .module)
        public static let loadFailureLead = String(localized: "報告する内容を読み込めませんでした。", bundle: .module, comment: "報告する内容を読めなかった理由の前に添える文。")
        public static let retry = String(localized: "再試行", bundle: .module)
        public static let contentHeader = String(localized: "開発者に報告する内容", bundle: .module)
        public static let includesDetail = String(localized: "詳しいデータも送る", bundle: .module)
        public static let detailNote = String(localized: "本文の文字を置き換えたデータです。長いためメールでのみ送れます。", bundle: .module)
        public static let sendByMail = String(localized: "メールで報告", bundle: .module)
        public static let sendByMastodon = String(localized: "Mastodonのダイレクトで報告", bundle: .module)
        public static let openInBrowser = String(localized: "ブラウザで開く", bundle: .module)
    }

    /// 報告を送り始められなかったときのアラート。
    public enum SendFailure {
        public static let mailTitle = String(localized: "メールを開けませんでした", bundle: .module)
        public static let mailMessage = String(localized: "メールアプリを設定するかMastodonで報告してください。", bundle: .module)
    }
}
