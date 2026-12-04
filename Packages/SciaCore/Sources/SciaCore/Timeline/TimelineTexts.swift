/// タイムライン画面ごとの文言。
public struct TimelineTexts: Sendable {
    /// 違和感レポートの状態ダンプに使う名前。
    public let dumpName: String
    public let title: String
    /// タイトルの下に表示するサブタイトル。ストリーミング切断を通知するときは、その前に並べる。
    public var subtitle: String?
    /// 1件もないとき。
    public let empty: String
    /// 1件もないときに、`empty`の下に小さく添える説明。
    public let emptyDetail: String?
    /// これより古いものがないとき。
    public let reachedEnd: String
    /// サーバーから受信したがデコードできなかった要素の行。
    public let unreadable: String
    /// サーバーがこのタイムラインの取得を許可していないとき（docs/tabs.md）。
    public let unavailable: String

    public init(dumpName: String, title: String, subtitle: String? = nil, empty: String, emptyDetail: String? = nil, reachedEnd: String, unreadable: String, unavailable: String = "このサーバーではこのタイムラインを読めません") {
        self.dumpName = dumpName
        self.title = title
        self.subtitle = subtitle
        self.empty = empty
        self.emptyDetail = emptyDetail
        self.reachedEnd = reachedEnd
        self.unreadable = unreadable
        self.unavailable = unavailable
    }

    public static let home = TimelineTexts(dumpName: "timeline", title: "ホーム", empty: "投稿がありません", reachedEnd: "これより前の投稿はありません", unreadable: "表示できない投稿")
    public static let local = TimelineTexts(dumpName: "local", title: "ローカル", empty: "投稿がありません", reachedEnd: "これより前の投稿はありません", unreadable: "表示できない投稿", unavailable: "ローカルのタイムラインはありません")
    public static let federated = TimelineTexts(dumpName: "federated", title: "連合", empty: "投稿がありません", reachedEnd: "これより前の投稿はありません", unreadable: "表示できない投稿")
    public static let bookmarks = TimelineTexts(dumpName: "bookmarks", title: "ブックマーク", empty: "ブックマークした投稿はありません", reachedEnd: "これより前にブックマークした投稿はありません", unreadable: "表示できない投稿")
    public static let favourites = TimelineTexts(dumpName: "favourites", title: "お気に入り", empty: "お気に入りした投稿はありません", reachedEnd: "これより前にお気に入りした投稿はありません", unreadable: "表示できない投稿")
    /// ある投稿を引用した投稿。
    public static let quotes = TimelineTexts(dumpName: "quotes", title: "引用した投稿", empty: "引用した投稿はありません", reachedEnd: "これより前に引用した投稿はありません", unreadable: "表示できない投稿")
    public static func list(title: String) -> TimelineTexts {
        TimelineTexts(dumpName: "list", title: title, empty: "投稿がありません", reachedEnd: "これより前の投稿はありません", unreadable: "表示できない投稿")
    }
    public static func hashtag(name: String) -> TimelineTexts {
        TimelineTexts(dumpName: "hashtag", title: "#\(name)", empty: "投稿がありません", reachedEnd: "これより前の投稿はありません", unreadable: "表示できない投稿")
    }
    /// `acct`のユーザーの、ハッシュタグの付いた投稿。タイトルに収まるよう、ハンドルはタイトルの下に出す。
    public static func accountHashtag(name: String, acct: String) -> TimelineTexts {
        TimelineTexts(dumpName: "accountHashtag", title: "#\(name)", subtitle: "@\(acct)", empty: "投稿がありません", reachedEnd: "これより前の投稿はありません", unreadable: "表示できない投稿")
    }
    public static let followedTags = TimelineTexts(dumpName: "followedTags", title: "フォロー中のハッシュタグ", empty: "フォローしているハッシュタグはありません", reachedEnd: "", unreadable: "表示できないハッシュタグ")
    public static let notificationRequests = TimelineTexts(dumpName: "notificationRequests", title: "保留中の通知", empty: "保留中の通知はありません", reachedEnd: "", unreadable: "表示できないアカウント")
    /// 保留中の通知で選択した1人分の通知一覧。
    public static func accountNotifications(name: String) -> TimelineTexts {
        TimelineTexts(dumpName: "accountNotifications", title: "\(name)からの通知", empty: "通知はありません", reachedEnd: "これより前の通知はありません", unreadable: "表示できない通知")
    }
    /// 検索画面と検索結果。3種類をまとめて表示する画面では入力途中の候補も並べるため検索語を渡さない。1種類のみの画面ではタイトルにカテゴリ名、サブタイトルに検索語を表示する。
    public static func search(_ scope: SearchModel.Scope, query: String) -> TimelineTexts {
        switch scope {
        case .all:
            // 0件のカテゴリは見出しごと非表示にするため、投稿が0件のときに全文検索非対応サーバーでは投稿を検索できないことをここで伝える。
            TimelineTexts(dumpName: "search", title: "検索", empty: "見つかりませんでした", emptyDetail: "投稿は全文検索に対応したサーバーでだけ探せます。", reachedEnd: "", unreadable: "表示できない投稿")
        case .only(let category):
            TimelineTexts(dumpName: "search", title: category.title, subtitle: query, empty: "見つかりませんでした", reachedEnd: "", unreadable: "表示できない投稿")
        }
    }
    public static let notifications = TimelineTexts(dumpName: "notifications", title: "通知", empty: "通知はありません", reachedEnd: "これより前の通知はありません", unreadable: "表示できない通知")
    public static let profile = TimelineTexts(dumpName: "profile", title: "", empty: "投稿がありません", reachedEnd: "これより前の投稿はありません", unreadable: "表示できない投稿")
    public static let thread = TimelineTexts(dumpName: "thread", title: "スレッド", empty: "投稿がありません", reachedEnd: "", unreadable: "表示できない投稿")
    /// 絵文字の名前をタイトルに入れる形式。カスタム絵文字のショートコードは`:`で囲む。
    private static func reactionTitle(_ name: String) -> String {
        ReactionEmoji(name: name).isCustom ? ":\(name):" : name
    }

    public static func accountList(_ kind: AccountListKind) -> TimelineTexts {
        let (title, empty) = switch kind {
        case .favouritedBy: ("お気に入りした人", "お気に入りした人はいません")
        case .rebloggedBy: ("ブーストした人", "ブーストした人はいません")
        case .emojiReactionedBy(_, let name): ("\(Self.reactionTitle(name))でリアクションした人", "リアクションした人はいません")
        case .followers: ("フォロワー", "フォロワーはいません")
        case .following: ("フォロー", "フォローしている人はいません")
        case .listMembers: ("メンバー", "メンバーはいません")
        case .endorsements: ("紹介しているユーザー", "紹介しているユーザーはいません")
        case .mutes: (ModerationTexts.mutedAccounts, "ミュートしているユーザーはいません")
        case .blocks: (ModerationTexts.blockedAccounts, "ブロックしているユーザーはいません")
        }
        return TimelineTexts(dumpName: "accountList", title: title, empty: empty, reachedEnd: "", unreadable: "表示できないアカウント")
    }
}
