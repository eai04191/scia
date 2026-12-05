import Foundation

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

    public init(dumpName: String, title: String, subtitle: String? = nil, empty: String, emptyDetail: String? = nil, reachedEnd: String, unreadable: String, unavailable: String? = nil) {
        self.dumpName = dumpName
        self.title = title
        self.subtitle = subtitle
        self.empty = empty
        self.emptyDetail = emptyDetail
        self.reachedEnd = reachedEnd
        self.unreadable = unreadable
        self.unavailable = unavailable ?? String(localized: "このサーバーではこのタイムラインを読めません", bundle: .module)
    }

    public static let home = TimelineTexts(dumpName: "timeline", title: String(localized: "ホーム", bundle: .module), empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: String(localized: "これより前の投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    public static let local = TimelineTexts(dumpName: "local", title: String(localized: "ローカル", bundle: .module), empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: String(localized: "これより前の投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module), unavailable: String(localized: "ローカルのタイムラインはありません", bundle: .module))
    public static let federated = TimelineTexts(dumpName: "federated", title: String(localized: "連合", bundle: .module), empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: String(localized: "これより前の投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    public static let bookmarks = TimelineTexts(dumpName: "bookmarks", title: String(localized: "ブックマーク", bundle: .module), empty: String(localized: "ブックマークした投稿はありません", bundle: .module), reachedEnd: String(localized: "これより前にブックマークした投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    public static let favourites = TimelineTexts(dumpName: "favourites", title: String(localized: "お気に入り", bundle: .module), empty: String(localized: "お気に入りした投稿はありません", bundle: .module), reachedEnd: String(localized: "これより前にお気に入りした投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    /// ある投稿を引用した投稿。
    public static let quotes = TimelineTexts(dumpName: "quotes", title: String(localized: "引用した投稿", bundle: .module), empty: String(localized: "引用した投稿はありません", bundle: .module), reachedEnd: String(localized: "これより前に引用した投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    public static func list(title: String) -> TimelineTexts {
        TimelineTexts(dumpName: "list", title: title, empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: String(localized: "これより前の投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    }
    public static func hashtag(name: String) -> TimelineTexts {
        TimelineTexts(dumpName: "hashtag", title: "#\(name)", empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: String(localized: "これより前の投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    }
    /// `acct`のユーザーの、ハッシュタグの付いた投稿。タイトルに収まるよう、ハンドルはタイトルの下に出す。
    public static func accountHashtag(name: String, acct: String) -> TimelineTexts {
        TimelineTexts(dumpName: "accountHashtag", title: "#\(name)", subtitle: "@\(acct)", empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: String(localized: "これより前の投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    }
    public static let followedTags = TimelineTexts(dumpName: "followedTags", title: String(localized: "フォロー中のハッシュタグ", bundle: .module), empty: String(localized: "フォローしているハッシュタグはありません", bundle: .module), reachedEnd: "", unreadable: String(localized: "表示できないハッシュタグ", bundle: .module))
    public static let notificationRequests = TimelineTexts(dumpName: "notificationRequests", title: String(localized: "保留中の通知", bundle: .module), empty: String(localized: "保留中の通知はありません", bundle: .module), reachedEnd: "", unreadable: String(localized: "表示できないアカウント", bundle: .module))
    /// 保留中の通知で選択した1人分の通知一覧。
    public static func accountNotifications(name: String) -> TimelineTexts {
        TimelineTexts(dumpName: "accountNotifications", title: String(localized: "\(name)からの通知", bundle: .module), empty: String(localized: "通知はありません", bundle: .module), reachedEnd: String(localized: "これより前の通知はありません", bundle: .module), unreadable: String(localized: "表示できない通知", bundle: .module))
    }
    /// 検索画面と検索結果。3種類をまとめて表示する画面では入力途中の候補も並べるため検索語を渡さない。1種類のみの画面ではタイトルにカテゴリ名、サブタイトルに検索語を表示する。
    public static func search(_ scope: SearchModel.Scope, query: String) -> TimelineTexts {
        switch scope {
        case .all:
            // 0件のカテゴリは見出しごと非表示にするため、投稿が0件のときに全文検索非対応サーバーでは投稿を検索できないことをここで伝える。
            TimelineTexts(dumpName: "search", title: String(localized: "検索", bundle: .module), empty: String(localized: "見つかりませんでした", bundle: .module), emptyDetail: String(localized: "投稿は全文検索に対応したサーバーでだけ探せます。", bundle: .module), reachedEnd: "", unreadable: String(localized: "表示できない投稿", bundle: .module))
        case .only(let category):
            TimelineTexts(dumpName: "search", title: category.title, subtitle: query, empty: String(localized: "見つかりませんでした", bundle: .module), reachedEnd: "", unreadable: String(localized: "表示できない投稿", bundle: .module))
        }
    }
    public static let notifications = TimelineTexts(dumpName: "notifications", title: String(localized: "通知", bundle: .module), empty: String(localized: "通知はありません", bundle: .module), reachedEnd: String(localized: "これより前の通知はありません", bundle: .module), unreadable: String(localized: "表示できない通知", bundle: .module))
    public static let profile = TimelineTexts(dumpName: "profile", title: "", empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: String(localized: "これより前の投稿はありません", bundle: .module), unreadable: String(localized: "表示できない投稿", bundle: .module))
    public static let thread = TimelineTexts(dumpName: "thread", title: String(localized: "スレッド", bundle: .module), empty: String(localized: "投稿がありません", bundle: .module), reachedEnd: "", unreadable: String(localized: "表示できない投稿", bundle: .module))
    /// 絵文字の名前をタイトルに入れる形式。カスタム絵文字のショートコードは`:`で囲む。
    private static func reactionTitle(_ name: String) -> String {
        ReactionEmoji(name: name).isCustom ? ":\(name):" : name
    }

    public static func accountList(_ kind: AccountListKind) -> TimelineTexts {
        let (title, empty) = switch kind {
        case .favouritedBy: (String(localized: "お気に入りした人", bundle: .module), String(localized: "お気に入りした人はいません", bundle: .module))
        case .rebloggedBy: (String(localized: "ブーストした人", bundle: .module), String(localized: "ブーストした人はいません", bundle: .module))
        case .emojiReactionedBy(_, let name): (String(localized: "\(Self.reactionTitle(name))でリアクションした人", bundle: .module), String(localized: "リアクションした人はいません", bundle: .module))
        case .followers: (String(localized: "フォロワー", bundle: .module), String(localized: "フォロワーはいません", bundle: .module))
        case .following: (String(localized: "フォロー", bundle: .module), String(localized: "フォローしている人はいません", bundle: .module))
        case .listMembers: (String(localized: "メンバー", bundle: .module), String(localized: "メンバーはいません", bundle: .module))
        case .endorsements: (String(localized: "紹介しているユーザー", bundle: .module), String(localized: "紹介しているユーザーはいません", bundle: .module))
        case .mutes: (ModerationTexts.mutedAccounts, String(localized: "ミュートしているユーザーはいません", bundle: .module))
        case .blocks: (ModerationTexts.blockedAccounts, String(localized: "ブロックしているユーザーはいません", bundle: .module))
        }
        return TimelineTexts(dumpName: "accountList", title: title, empty: empty, reachedEnd: "", unreadable: String(localized: "表示できないアカウント", bundle: .module))
    }
}
