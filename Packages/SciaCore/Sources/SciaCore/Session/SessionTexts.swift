import Foundation

/// アカウントの画面一式（タブ、メニュー、操作の結果）に出す文言のうち、値の型に結び付かないもの。
/// どのUIも同じ文言で出すため、画面を組む側では書かない。
public enum SessionTexts {
    public static let accountButton = String(localized: "アカウント", bundle: .module, comment: "アカウントのボタン（左上）の名前。")
    public static let announcements = String(localized: "サーバーのお知らせ", bundle: .module, comment: "アカウントのメニューの、サーバーのお知らせを開く項目。")

    public static func unreadAnnouncements(count: Int) -> String {
        String(localized: "未読\(count)件", bundle: .module, comment: "アカウントのメニューの、サーバーのお知らせを開く項目に添える未読の数。")
    }

    public static func unreadAnnouncementsHint(count: Int) -> String {
        String(localized: "未読のお知らせが\(count)件あります。", bundle: .module, comment: "未読のお知らせがあるときの、アカウントのボタンのヒント。")
    }

    /// 保留中の通知を開くボタンのバッジ。保留している人がいなければnil。
    /// - Parameter count: 保留中の通知を送った人の数。サーバーは100で止めるので、100なら「100+」にする。
    public static func pendingRequestsBadge(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count >= NotificationPolicy.pendingRequestsCap ? "\(count)+" : "\(count)"
    }

    /// - Parameter count: 保留中の通知を送った人の数。バッジと同じ書き方で読み上げる。
    public static func pendingRequests(count: Int) -> String {
        guard let countText = pendingRequestsBadge(count: count) else { return String(localized: "保留中の通知", bundle: .module, comment: "通知のタブの、保留中の通知を開くボタンの名前と、人数がいないときの読み上げ。") }
        return String(localized: "保留中の通知、\(countText)人", bundle: .module, comment: "通知のタブの、保留中の通知を開くボタンの読み上げ。")
    }

    public static let statusBarTickerDemo = String(localized: "通知はここに流れます", bundle: .module, comment: "ステータスバーの通知のデモで流す文。")

    /// - Parameter date: 予約した日時を短く書いたもの（`ScheduleDateText.shortTitle`）。
    public static func scheduled(at date: String) -> String {
        String(localized: "\(date)に予約しました", bundle: .module, comment: "予約できたことのチップ。")
    }

    public static let scheduledHint = String(localized: "予約投稿を表示します。", bundle: .module, comment: "予約できたことのチップのヒント。")

    /// 予約の再投稿を送れたが、元の予約を取り消せなかったときのアラート。
    public enum RewrittenSchedule {
        public static let cancelFailure = String(localized: "元の予約を取り消せませんでした", bundle: .module)
        public static let reasonLead = String(localized: "再投稿は送りましたが、元の予約が残っています。両方投稿されないよう、予約投稿の画面から取り消してください。", bundle: .module, comment: "理由の前に添える文。")
        public static let openScheduled = String(localized: "予約投稿を開く", bundle: .module)
        public static let close = String(localized: "閉じる", bundle: .module)
    }

    /// - Parameter policy: 変えた先の名前（`QuotePolicy.title`）。
    static func quotePolicyChanged(to policy: String) -> String {
        String(localized: "引用できる人を“\(policy)”に変更しました", bundle: .module, comment: "引用できる人を変えられたことのチップ。")
    }

    static let quotePolicyFailure = String(localized: "引用できる人を変更できませんでした", bundle: .module)
    static let quoteRevoked = String(localized: "引用を取り消しました", bundle: .module)
    static let quoteRevokeFailure = String(localized: "引用を取り消せませんでした", bundle: .module)

    public static func autoTranslation(handle: String, isExcluded: Bool) -> String {
        isExcluded ? String(localized: "\(handle)を自動翻訳しません", bundle: .module, comment: "ユーザーのメニューで、その人を自動翻訳の対象から外したか戻したかのチップ。") : String(localized: "\(handle)を自動翻訳します", bundle: .module, comment: "ユーザーのメニューで、その人を自動翻訳の対象から外したか戻したかのチップ。")
    }

    public static let noteSaved = String(localized: "メモを保存しました", bundle: .module)
    public static let noteDeleted = String(localized: "メモを削除しました", bundle: .module)
    public static let reported = String(localized: "通報しました", bundle: .module)

    public static let linkTitleLoading = String(localized: "タイトルを読み込み中", bundle: .module, comment: "投稿欄でリンクのタイトルを読んでいる間、「操作の状況」の進行中に並べる名前。")
    public static let linkPageUnreadable = String(localized: "リンク先のページを読み込めませんでした。", bundle: .module, comment: "リンクのタイトルを付けられなかった理由。ページを読めなかった。")
    public static let linkPageNoTitle = String(localized: "リンク先のページにタイトルがありませんでした。", bundle: .module, comment: "リンクのタイトルを付けられなかった理由。ページにタイトルがなかった。")

    static let reauthenticationListMessage = String(localized: "ログインし直すと読み込めます。", bundle: .module, comment: "ログアウトされたアカウントのリストの、読み込めない理由。")
    public static let linkProfileNotFound = String(localized: "リンク先のプロフィールが見つかりませんでした。", bundle: .module, comment: "リンクのメニューの「プロフィールとして開く」で、リンク先がプロフィールとして見つからなかった理由。")
    /// `scia://tab/list`と`scia://list-members`で渡されたIDのリストが、自分のリストの中にない理由。画面は開かず、開けなかったことと一緒に出す。
    public static let listNotFound = String(localized: "リストが見つかりませんでした。", bundle: .module, comment: "`scia://list-members`で開いたリストが、自分のリストの中に見つからなかった。")
    public static let filterNotFound = String(localized: "フィルターが見つかりませんでした。", bundle: .module, comment: "`scia://filter-editor?id=`で開こうとしたフィルターが、自分のフィルターにない。")

    public static func cannotQuote(username: String) -> String {
        String(localized: "@\(username)では引用元の投稿を引用できません。", bundle: .module, comment: "投稿欄で投稿するアカウントを替えたときか、入れた下書きの引用元を読み込んだときに、そのアカウントで引用元を引用できない理由。")
    }

    public static func cannotSee(username: String, isReply: Bool) -> String {
        isReply
            ? String(localized: "@\(username)からは返信先の投稿を表示できません。", bundle: .module, comment: "投稿欄で投稿するアカウントを替えたとき、替えた先のアカウントから返信先が見えない理由。")
            : String(localized: "@\(username)からは引用元の投稿を表示できません。", bundle: .module, comment: "投稿欄で投稿するアカウントを替えたとき、替えた先のアカウントから引用元が見えない理由。")
    }

    /// 操作の失敗の見出し。
    public enum Failure {
        public static let postingDefaults = String(localized: "投稿のデフォルトを変更できませんでした", bundle: .module)
        public static let openProfile = String(localized: "プロフィールを開けませんでした", bundle: .module)
        public static let loadProfile = String(localized: "プロフィールを読み込めませんでした", bundle: .module)
        public static let notificationPolicy = String(localized: "通知のフィルタリングを変更できませんでした", bundle: .module)
        public static let openStatus = String(localized: "投稿を開けませんでした", bundle: .module)
        public static let switchWritingAccount = String(localized: "投稿するアカウントを切り替えられませんでした", bundle: .module)
        public static func droppedTarget(isReply: Bool) -> String {
            isReply ? String(localized: "返信先を外しました", bundle: .module, comment: "書いていたアカウントからログアウトして投稿欄を今のアカウントに戻したときか、入れた下書きの返信先か引用元を読み込んだときに、返信先か引用元を付けられなかった。") : String(localized: "引用元を外しました", bundle: .module, comment: "書いていたアカウントからログアウトして投稿欄を今のアカウントに戻したときか、入れた下書きの返信先か引用元を読み込んだときに、返信先か引用元を付けられなかった。")
        }
        public static let mention = String(localized: "メンションできませんでした", bundle: .module)
        public static let profileLink = String(localized: "リンクを取得できませんでした", bundle: .module)
        public static let startReply = String(localized: "返信を始められませんでした", bundle: .module, comment: "ログアウトしたアカウントとして返信を始めようとしたときの見出し。")
        public static let startQuote = String(localized: "引用を始められませんでした", bundle: .module)
        public static let startEditing = String(localized: "編集を始められませんでした", bundle: .module)
        public static let startRedrafting = String(localized: "再投稿を始められませんでした", bundle: .module)
        public static let dismissNotification = String(localized: "通知を削除できませんでした", bundle: .module)
        public static let vote = String(localized: "投票できませんでした", bundle: .module)
        public static let refreshPoll = String(localized: "投票の結果を更新できませんでした", bundle: .module)
        public static let open = String(localized: "開けませんでした", bundle: .module)
        static let refresh = String(localized: "再読み込みできませんでした", bundle: .module, comment: "ブックマークやプロフィールなどの一覧でpull to refreshして、読めなかったときの見出し。並んでいるものは残っている。")
        public static let announcementReaction = String(localized: "リアクションを変更できませんでした", bundle: .module, comment: "お知らせのリアクション。投稿のリアクションの失敗（`StatusInteractions.Action.failureTitle`）と同じ文言。")
    }
}

extension NotificationRequestDecision {
    public var failureTitle: String {
        switch self {
        case .accept: String(localized: "通知を受け入れられませんでした", bundle: .module, comment: "保留中の通知に答えられなかったときの見出し。")
        case .dismiss: String(localized: "通知を無視できませんでした", bundle: .module, comment: "保留中の通知に答えられなかったときの見出し。")
        }
    }
}

extension FollowRequestDecision {
    public var failureTitle: String {
        switch self {
        case .authorize: String(localized: "フォローリクエストを承認できませんでした", bundle: .module, comment: "フォローリクエストに返事できなかったときの見出し。")
        case .reject: String(localized: "フォローリクエストを却下できませんでした", bundle: .module, comment: "フォローリクエストに返事できなかったときの見出し。")
        }
    }
}

extension UserHandlePart {
    public var copyFailureTitle: String {
        switch self {
        case .handle: String(localized: "ハンドルをコピーできませんでした", bundle: .module, comment: "ユーザーのメニューで、ハンドルのこの部分をコピーできなかったときの見出し。")
        case .username: String(localized: "ユーザー名をコピーできませんでした", bundle: .module, comment: "ユーザーのメニューで、ハンドルのこの部分をコピーできなかったときの見出し。")
        case .server: String(localized: "サーバーをコピーできませんでした", bundle: .module, comment: "ユーザーのメニューで、ハンドルのこの部分をコピーできなかったときの見出し。")
        }
    }
}

/// ハッシュタグのフォロー、プロフィールでの紹介、ミュートを変えたときの文言。今のアカウントでも、ほかのアカウントでも同じ文言を使う。
public enum HashtagChangeTexts {
    /// - Parameter name: `#`を除いた名前。
    public static func followed(_ name: String) -> String {
        String(localized: "#\(name)をフォローしました", bundle: .module)
    }

    public static func unfollowed(_ name: String) -> String {
        String(localized: "#\(name)のフォローを外しました", bundle: .module)
    }

    public static func featured(_ name: String) -> String {
        String(localized: "#\(name)をプロフィールで紹介しました", bundle: .module)
    }

    public static func unfeatured(_ name: String) -> String {
        String(localized: "#\(name)をプロフィールから外しました", bundle: .module)
    }

    public static func muted(_ name: String) -> String {
        String(localized: "#\(name)をミュートしました", bundle: .module)
    }

    public static func unmuted(_ name: String) -> String {
        String(localized: "#\(name)のミュートを解除しました", bundle: .module)
    }

    public static let followFailure = String(localized: "ハッシュタグをフォローできませんでした", bundle: .module)
    public static let unfollowFailure = String(localized: "ハッシュタグのフォローを外せませんでした", bundle: .module)
    public static let featureFailure = String(localized: "プロフィールでの紹介を変更できませんでした", bundle: .module)
    public static let muteFailure = String(localized: "ミュートを変更できませんでした", bundle: .module)
}

extension HashtagChange {
    /// 済んだことを知らせる文。
    /// - Parameter name: `#`を除いた名前。
    func doneTitle(_ name: String) -> String {
        switch self {
        case .follow: HashtagChangeTexts.followed(name)
        case .unfollow: HashtagChangeTexts.unfollowed(name)
        case .feature: HashtagChangeTexts.featured(name)
        case .unfeature: HashtagChangeTexts.unfeatured(name)
        case .mute: HashtagChangeTexts.muted(name)
        case .unmute: HashtagChangeTexts.unmuted(name)
        }
    }

    /// 失敗の見出し。
    var failureTitle: String {
        switch self {
        case .follow: HashtagChangeTexts.followFailure
        case .unfollow: HashtagChangeTexts.unfollowFailure
        case .feature, .unfeature: HashtagChangeTexts.featureFailure
        case .mute, .unmute: HashtagChangeTexts.muteFailure
        }
    }
}

/// タイムラインの「タブ」ボタンのメニューと、タブの名前を変えるアラート、タブを選ぶメニューの文言。
public enum TabMenuTexts {
    public static let button = String(localized: "タブ", bundle: .module, comment: "右上の「タブ」ボタン。入り切らずにまとめられたときにも出る名前。")
    public static let rename = String(localized: "名前を変える", bundle: .module)
    public static let remove = String(localized: "タブから外す", bundle: .module)
    public static let removed = String(localized: "タブから外しました", bundle: .module)
    public static let add = String(localized: "タブに追加", bundle: .module)
    public static let addSubtitle = String(localized: "切り替えタブに入ります", bundle: .module)
    public static let added = String(localized: "タブに追加しました", bundle: .module)
    public static let customize = String(localized: "カスタマイズ", bundle: .module, comment: "タブを選ぶメニューの、並びの設定を開く項目。")

    /// タブの名前を変えるアラート。
    public enum Rename {
        public static let title = String(localized: "タブの名前", bundle: .module)

        /// - Parameter defaultTitle: 空にしたときに出す既定の名前。
        public static func message(defaultTitle: String) -> String {
            String(localized: "空にすると“\(defaultTitle)”に戻ります", bundle: .module)
        }

        public static let cancel = String(localized: "キャンセル", bundle: .module)
        public static let save = String(localized: "保存", bundle: .module)
    }
}
