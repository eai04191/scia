import Foundation

/// 通報のシートに出す文言。理由の種類の名前と説明は`ReportCategory.title`と`detail`、補足の文字数は`ProfileTexts.characterCount(_:)`にある。
public enum ReportTexts {
    public static let title = String(localized: "通報", bundle: .module)
    public static let cancel = String(localized: "キャンセル", bundle: .module)
    public static let submit = String(localized: "送信", bundle: .module)
    public static let includesStatus = String(localized: "この投稿を添える", bundle: .module, comment: "投稿からメニューを開いて、投稿を書いた人を通報するときの、その投稿を添えるスイッチ。")
    public static let categorySection = String(localized: "理由", bundle: .module)
    public static let commentSection = String(localized: "補足", bundle: .module)
    /// 理由の前に置く文。画面では`ReportDraft.submitFailureLead`を使う。
    static let submitFailure = String(localized: "通報できませんでした。", bundle: .module, comment: "通報を送れなかったことを示す文。続けて理由を示す。")
    public static let forward = String(localized: "相手のサーバーにも送る", bundle: .module)

    public static func forwardDetail(domain: String) -> String {
        String(localized: "\(domain)の管理者にもこの通報を転送します。", bundle: .module, comment: "転送のスイッチの下に出す説明。")
    }

    /// 違反したルールのセクション。
    public enum Rules {
        public static let section = String(localized: "違反したルール", bundle: .module)
        public static let loadFailure = String(localized: "ルールを読み込めませんでした", bundle: .module)
        public static let retry = String(localized: "再試行", bundle: .module)
        public static let empty = String(localized: "このサーバーにはルールがありません", bundle: .module)
    }
}
