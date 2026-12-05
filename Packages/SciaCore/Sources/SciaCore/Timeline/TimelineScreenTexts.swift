import Foundation

/// タイムラインの画面に出す文言のうち、タイムラインの種類によらないもの。種類ごとに変わる文言は`TimelineTexts`、行の文言は`PostTexts`にある。
public enum TimelineScreenTexts {
    public static let focusInlineCompose = String(localized: "投稿欄に書く", bundle: .module, comment: "投稿欄に触れられないときの入口のボタンと、キーコマンドの名前。")

    /// - Parameter isLowerBound: 読み込んでいない新着があり、件数がそれ以上になる。
    public static func newArrivals(count: Int, isLowerBound: Bool) -> String {
        isLowerBound ? String(localized: "\(count)件以上の新着", bundle: .module, comment: "新着のボタンの読み上げ。") : String(localized: "\(count)件の新着", bundle: .module, comment: "新着のボタンの読み上げ。")
    }

    public static let reload = String(localized: "再読み込み", bundle: .module, comment: "1件もないときの表示のボタン。")
    public static let retry = String(localized: "再試行", bundle: .module, comment: "読み込めなかったときの表示のボタン。")
    public static let loadFailure = String(localized: "読み込めませんでした", bundle: .module, comment: "1件もないまま読み込めなかったときの見出し。")
    public static let regeneratingTitle = String(localized: "ホームを準備しています", bundle: .module, comment: "サーバーがホームを作り直しているときの見出しと説明。")
    public static let regeneratingDetail = String(localized: "しばらく使っていなかったため、サーバーがホームを作り直しています。少し待ってから再読み込みしてください。", bundle: .module)

    public static func footerFailure(reason: String) -> String {
        String(localized: "読み込めませんでした: \(reason)", bundle: .module, comment: "タイムラインの末尾に出す、続きを読み込めなかった文。理由の文言を埋める。")
    }

    /// - Parameter isCrashQuarantined: 表示中にアプリが終了したため隠している。
    /// - Parameter opensInBrowser: 選択するとブラウザで開ける。
    public static func unreadableDetail(isCrashQuarantined: Bool, opensInBrowser: Bool) -> String {
        if isCrashQuarantined {
            String(localized: "表示中に\(AppName.display)が終了したため隠しています。タップすると詳細を表示します。", bundle: .module, comment: "読めなかった投稿や通知の行で、なぜ読めなかったかと、選択すると何が起きるか。")
        } else if opensInBrowser {
            String(localized: "サーバーから届いた内容を読めませんでした。タップするとブラウザで開きます。", bundle: .module, comment: "読めなかった投稿や通知の行で、なぜ読めなかったかと、選択すると何が起きるか。")
        } else {
            String(localized: "サーバーから届いた内容を読めませんでした。", bundle: .module, comment: "読めなかった投稿や通知の行で、なぜ読めなかったかと、選択すると何が起きるか。")
        }
    }

    public static let loadFailureTapToRetry = String(localized: "読み込めませんでした。タップして再試行", bundle: .module, comment: "選択すると再読み込みする行で、読み込めなかったとき。読み込んでいない投稿の行と、検索の結果の行に出す。")
    public static let loading = String(localized: "読み込み中", bundle: .module, comment: "読み込んでいない投稿の行で、読み込んでいる間。")
    public static let loadGap = String(localized: "読み込んでいない投稿を読み込む", bundle: .module, comment: "読み込んでいない投稿の行。")

    public static let removeAccount = String(localized: "外す", bundle: .module, comment: "人の行を左へスワイプして外すボタン。リストのメンバーの画面でだけ出す。")

    public static let swipeMenu = String(localized: "メニュー", bundle: .module, comment: "投稿をスワイプして出すメニューのボタン。")
    public static let closeActionBar = String(localized: "アクションバーを閉じる", bundle: .module, comment: "投稿をスワイプして出す、開いているアクションバーを閉じるボタン。")

    public static let moreMenu = String(localized: "その他", bundle: .module, comment: "メニューの境目より下の項目を入れるサブメニュー。")

    public static let hashtagMenu = String(localized: "ハッシュタグ", bundle: .module, comment: "ハッシュタグのタイムラインの右上の、ハッシュタグのメニューを出すボタンの名前。")

    public static let notificationPolicy = String(localized: "通知のフィルタリング", bundle: .module, comment: "保留中の通知の画面の右上の、通知のフィルタリングの設定を開くボタンの読み上げ。")

    /// 投稿を選んでまとめて操作する間の、タイトルとツールバー。
    public enum PostSelection {
        public static func title(count: Int) -> String {
            count == 0 ? String(localized: "投稿を選択", bundle: .module) : String(localized: "\(count)件を選択", bundle: .module)
        }

        public static let reblog = String(localized: "ブースト", bundle: .module)
        public static let share = String(localized: "共有", bundle: .module)
    }
}

extension TimelineTexts {
    /// タイトルの下に添える文字。ストリーミングにつながらない状態が続いていれば、そのことを後ろに並べる。どちらもなければnil。
    public func subtitle(showsStreamingOutage: Bool) -> String? {
        let parts = [subtitle, showsStreamingOutage ? String(localized: "ストリーミング未接続", bundle: .module) : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joinedAsAttributes
    }
}

extension NotificationRequestDecision {
    public var title: String {
        switch self {
        case .accept: String(localized: "受け入れる", bundle: .module, comment: "保留中の通知の行のスワイプと、画面の右上のボタンの名前。")
        case .dismiss: String(localized: "無視", bundle: .module, comment: "保留中の通知の行のスワイプと、画面の右上のボタンの名前。")
        }
    }
}

extension BatchReblogPlan {
    public var startTitle: String {
        String(localized: "選んだ順にブースト（\(steps.count)件）", bundle: .module, comment: "まとめてブーストを始める項目の名前。")
    }

    /// どちらもなければnil。
    public var startSubtitle: String? {
        switch (reblogAgainCount, skippedCount) {
        case (0, 0): nil
        case (let again, 0): String(localized: "ブースト済みの\(again)件は付け直します", bundle: .module, comment: "まとめてブーストを始める項目に添える、付け直す投稿の数。")
        case (0, let skipped): String(localized: "ブーストできない\(skipped)件は飛ばします", bundle: .module, comment: "まとめてブーストを始める項目に添える、飛ばす投稿の数。")
        case (let again, let skipped): String(localized: "ブースト済みの\(again)件は付け直します。ブーストできない\(skipped)件は飛ばします", bundle: .module, comment: "まとめてブーストを始める項目に添える、付け直す投稿と飛ばす投稿の数。")
        }
    }
}

/// 選んだ投稿をまとめてブーストや共有をする間の、進捗と確認の文言。ダウンロードを止めるかの確認は`MediaViewerTexts.Transfer`と同じ。
public enum BatchActionTexts {
    public static let busy = String(localized: "この投稿へのほかの操作の結果を待っています。", bundle: .module, comment: "同じ投稿へのほかの操作の結果を待っていたので、送らなかった理由。")
    public static let reblogging = String(localized: "ブースト中", bundle: .module, comment: "「操作の状況」の進行中の行。")
    public static let downloading = String(localized: "ダウンロード中", bundle: .module)
    public static let resumeReblog = String(localized: "続きからブースト", bundle: .module, comment: "失敗の理由に並べる、失敗したところから続けるボタン。")
    public static let close = String(localized: "閉じる", bundle: .module)
    public static let stopReblogTitle = String(localized: "まとめてブーストを中止しますか？", bundle: .module)
    public static let stopReblogMessage = String(localized: "ブーストし終えた投稿はそのまま残ります。", bundle: .module)
}
