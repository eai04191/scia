import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 1から`newestID`までのIDの行を、APIの決まりどおりに1ページずつ返す偽のサーバー。どの一覧のモデルも、同じ手順で確かめるのに使う。
///
/// 続きは`max_id`、`min_id`、`since_id`、`offset`のどれで頼まれても答え、次の位置を`Link`ヘッダーにも入れる。
final class ListServer: HTTPTransport {
    /// リクエストへの答え方。
    enum Answer: Sendable {
        /// 頼まれた位置の行を1ページ返す。
        case page
        /// 決めた行だけを返し、その先はないことにする。
        case lastPage([Int])
        /// 待っても直らない失敗（403）を返す。
        case refused
        /// 待てば直る失敗を返す。`MastodonClient`が自分では再送しない500にする。
        case unavailable
        /// トークンが無効だと答える。
        case loggedOut
    }

    /// 一覧のAPIへの1回のリクエスト。
    struct Request: Sendable {
        /// どこを読むリクエストか。
        enum Position: Sendable {
            /// 最新のページ。
            case newest
            /// 末尾の続き。
            case older
            /// 手元の一番新しい行より新しい分、またはギャップの中。
            case bounded
        }

        let position: Position
        /// 同じ位置を読む、何回目のリクエストか。
        fileprivate(set) var ordinal = 0
        fileprivate let limit: Int
        fileprivate let maxID: Int?
        fileprivate let minID: Int?
        fileprivate let sinceID: Int?
        fileprivate let offset: Int

        fileprivate init(_ url: URL) {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func number(_ name: String) -> Int? { items.first { $0.name == name }?.value.flatMap(Int.init) }
            limit = number("limit") ?? 40
            maxID = number("max_id")
            minID = number("min_id")
            sinceID = number("since_id")
            offset = number("offset") ?? 0
            position = if minID != nil || sinceID != nil {
                .bounded
            } else if maxID != nil || offset > 0 {
                .older
            } else {
                .newest
            }
        }
    }

    /// `.refused`の応答の中身。
    static let refusal = Data(#"{"error":"This action is not allowed"}"#.utf8)

    private let list: TestedList
    private let maxPageSize: Int
    private let newestID: Mutex<Int>
    private let answer: Mutex<@Sendable (Request) async throws -> Answer>
    private let received = Mutex<[Request]>([])

    /// - Parameter maxPageSize: 頼まれた件数によらず、1ページに返す件数の上限。
    init(_ list: TestedList, newestID: Int = 1000, maxPageSize: Int = 40, answer: @escaping @Sendable (Request) async throws -> Answer = { _ in .page }) {
        self.list = list
        self.maxPageSize = maxPageSize
        self.newestID = Mutex(newestID)
        self.answer = Mutex(answer)
    }

    /// 一覧のAPIへの、`position`を読むリクエストの数。
    func requestCount(_ position: Request.Position) -> Int {
        received.withLock { $0.count { $0.position == position } }
    }

    /// サーバーにある一番新しい行のID。
    var newest: Int { newestID.withLock { $0 } }

    /// 新しい行が増えたことにする。
    func grow(to id: Int) {
        newestID.withLock { $0 = id }
    }

    /// これから届くリクエストへの答え方を替える。
    func answer(_ answer: @escaping @Sendable (Request) async throws -> Answer) {
        self.answer.withLock { $0 = answer }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        var headers = ["Content-Type": "application/json"]
        func respond(_ statusCode: Int, _ body: Data) throws -> (Data, HTTPURLResponse) {
            (body, try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: headers)))
        }
        // 固定された投稿は、プロフィールの投稿と同じパスで読む。
        guard url.path() == list.path, url.query()?.contains("pinned=true") != true, request.httpMethod ?? "GET" == "GET" else {
            return try respond(200, Data("{}".utf8))
        }
        let page = received.withLock { received in
            var page = Request(url)
            page.ordinal = received.count { $0.position == page.position } + 1
            received.append(page)
            return page
        }
        let ids: [Int]
        switch try await answer.withLock({ $0 })(page) {
        case .page:
            ids = self.ids(of: page)
            if let oldest = ids.last {
                headers["Link"] = "<https://example.social\(url.path())?max_id=\(oldest)>; rel=\"next\""
            }
        case .lastPage(let rows):
            ids = rows
        case .refused:
            return try respond(403, Self.refusal)
        case .unavailable:
            return try respond(500, Data())
        case .loggedOut:
            return try respond(401, Data(#"{"error":"The access token was revoked"}"#.utf8))
        }
        return try respond(200, try list.body(ids))
    }

    /// 新しい順の1ページ分のID。`min_id`があれば古い側から、なければ新しい側から選ぶ。
    private func ids(of page: Request) -> [Int] {
        let limit = min(page.limit, maxPageSize)
        let upper = (page.maxID.map { $0 - 1 } ?? newestID.withLock { $0 }) - page.offset
        let lower = max(page.minID ?? page.sinceID ?? 0, 0) + 1
        guard lower <= upper else { return [] }
        let range = page.minID != nil ? lower...min(upper, lower + limit - 1) : max(lower, upper - limit + 1)...upper
        return range.reversed()
    }
}

/// 同じ手順で確かめる、一覧のモデル。プロフィールは設定を`TestScratch`に置くので、使うスイートに`.scratch`を付ける。
enum TestedList: CaseIterable, CustomTestStringConvertible {
    case home, notifications, bookmarks, search, notificationRequests, accountNotifications, followers, profile

    /// 新しい分だけを先頭に足し、間が空いたらギャップを置く一覧。
    static let withGaps: [TestedList] = [.home, .notifications, .bookmarks, .profile]
    /// 先頭のページで置き換える一覧と、間が空いてもギャップを置かない一覧。
    static let withoutGaps: [TestedList] = [.search] + keepingFollowingRows
    /// そのうち、続きを読んでいる途中に引いたときは、手元の続きを残すもの。検索の結果は`offset`で続きを読み、残すと次に読む位置がずれることがあるので、いつでも置き換える。
    static let keepingFollowingRows: [TestedList] = [.notificationRequests, .accountNotifications, .followers]
    /// 電波が戻ったときに、待てば直る失敗だけを再読み込みする一覧。ほかの一覧は、理由によらず再読み込みする。
    static let retryingOnlyTemporaryFailures: [TestedList] = withoutGaps + [.profile]
    /// ログアウトが分かっても、走っている読み込みを続ける一覧。ほかの一覧は、すぐ取り消す。
    static let finishingLoadsAfterLogout: [TestedList] = [.bookmarks] + withoutGaps + [.profile]

    var path: String {
        switch self {
        case .home: "/api/v1/timelines/home"
        case .notifications: "/api/v2/notifications"
        case .accountNotifications: "/api/v1/notifications"
        case .bookmarks: "/api/v1/bookmarks"
        case .search: "/api/v2/search"
        case .notificationRequests: "/api/v1/notifications/requests"
        case .followers: "/api/v1/accounts/2/followers"
        case .profile: "/api/v1/accounts/2/statuses"
        }
    }

    var testDescription: String {
        switch self {
        case .home: "ホーム"
        case .notifications: "通知"
        case .bookmarks: "ブックマーク"
        case .search: "検索"
        case .notificationRequests: "保留中の通知"
        case .accountNotifications: "1人からの通知"
        case .followers: "フォロワー"
        case .profile: "プロフィール"
        }
    }

    /// `ListServer`が`id`のIDで返した行の、並びの中でのID。
    func entryID(_ id: Int) -> TimelineEntry.ID {
        switch self {
        case .home, .bookmarks, .search, .profile: .status("\(id)")
        case .notifications, .accountNotifications: .notification("\(id)")
        case .notificationRequests: .notificationRequest("\(id)")
        case .followers: .account("\(id)")
        }
    }

    fileprivate func body(_ ids: [Int]) throws -> Data {
        switch self {
        case .home, .profile:
            return try TimelineModelFixtures.body(ids)
        case .bookmarks:
            return try TimelineModelFixtures.body(ids.map { try TimelineModelFixtures.status($0).settingBookmarked(true) })
        case .search:
            return Data(#"{"accounts":[],"hashtags":[],"statuses":\#(String(decoding: try TimelineModelFixtures.body(ids), as: UTF8.self))}"#.utf8)
        case .accountNotifications:
            return try JSONSerialization.data(withJSONObject: ids.map { id in
                ["id": "\(id)", "type": "follow", "created_at": "2026-12-01T00:00:00.000Z", "account": Self.account]
            })
        case .notifications:
            let groups: [[String: Any]] = ids.map { id in
                [
                    "group_key": "ungrouped-\(id)", "notifications_count": 1, "type": "follow", "most_recent_notification_id": id,
                    "page_min_id": "\(id)", "page_max_id": "\(id)", "latest_page_notification_at": "2026-12-01T00:00:00.000Z", "sample_account_ids": ["2"],
                ]
            }
            return try JSONSerialization.data(withJSONObject: ["accounts": [Self.account], "statuses": [Any](), "notification_groups": groups])
        case .notificationRequests:
            return try JSONSerialization.data(withJSONObject: ids.map { id in
                ["id": "\(id)", "created_at": "2026-12-01T00:00:00.000Z", "updated_at": "2026-12-01T00:00:00.000Z", "notifications_count": "2", "account": Self.account]
            })
        case .followers:
            return try JSONSerialization.data(withJSONObject: ids.map { id in Self.account.merging(["id": "\(id)"]) { $1 } })
        }
    }

    private static var account: [String: Any] {
        [
            "id": "2", "username": "bob", "acct": "bob", "display_name": "Bob", "avatar": "https://example.social/avatars/bob.png",
            "avatar_static": "https://example.social/avatars/bob.png", "header": "https://example.social/headers/missing.png",
            "header_static": "https://example.social/headers/missing.png", "locked": false, "bot": false, "note": "", "url": "https://example.social/@bob",
            "fields": [Any](), "followers_count": 0, "following_count": 0, "statuses_count": 0, "emojis": [Any](),
        ]
    }
}

/// 一覧のモデルを、種類によらず同じ手順で動かす。
@MainActor
struct ListModelDriver {
    let list: TestedList
    let model: any TimelineModel
    let display = RecordingTimelineDisplay()
    let tasks: TaskScope
    /// 投稿の変化やミュートを受け取る一覧。受け取らない一覧ではnil。
    var statusList: (any SessionStatusList)? { model as? any SessionStatusList }

    fileprivate init(list: TestedList, model: any TimelineModel, tasks: TaskScope) {
        self.list = list
        self.model = model
        self.tasks = tasks
        model.display = display
    }

    func start() {
        model.startIfNeeded()
    }

    @discardableResult
    func refresh() async -> ActionFailure? {
        await model.refresh()
    }

    func approachEnd() {
        model.approachEnd()
    }

    /// ギャップが画面に近づいたことを伝える。近づいただけで読むのは、ホームなどの投稿のタイムラインだけ。ほかは選択したときと同じにする。
    func approachGap(_ id: String) {
        if list == .home {
            model.approachGap(id, from: .fromNewer)
        } else {
            selectGap(id)
        }
    }

    func selectGap(_ id: String) {
        model.selectGap(id, from: .fromNewer)
    }

    func recover() {
        (model as? any SessionList)?.recover()
    }

    func stop() {
        tasks.close()
    }

    /// トークンが無効と分かったときに、セッションが止めるのと同じく止める。
    func stopUntilLogin(as account: RequestAccount) {
        (model as? any SessionList)?.stopUntilLogin(as: account)
    }

    /// 最初の読み込みを始め、行が並ぶまで待つ。
    func load() async throws {
        start()
        try await waitUntil { display.contentState == .loaded && !display.entries.isEmpty && tasks.runningCount == 0 }
    }
}

extension TestedList {
    @MainActor
    func makeModel(_ server: ListServer) -> ListModelDriver {
        let client = MastodonClient(credential: TimelineModelFixtures.credential(), transport: server)
        let tasks = TaskScope()
        let now = { Date(timeIntervalSince1970: 1_800_000_000) }
        let model: any TimelineModel = switch self {
        case .home:
            FeedTimelineModel(feed: .home, client: client, streamingHub: TimelineModelFixtures.hub(), tuning: TuningStore(defaults: nil), clock: TestClock(), now: now, tasks: tasks)
        case .notifications:
            NotificationsModel(client: client, streamingHub: TimelineModelFixtures.hub(), tuning: TuningStore(defaults: nil), clock: TestClock(), now: now, tasks: tasks)
        case .bookmarks:
            SavedStatusesModel(kind: .bookmarks, client: client, tasks: tasks)
        case .search:
            SearchModel(input: .text("猫"), scope: .only(.statuses), handles: TimelineModelFixtures.handles(), client: client, tasks: tasks)
        case .notificationRequests:
            NotificationRequestsModel(client: client, tasks: tasks)
        case .accountNotifications:
            AccountNotificationsModel(accountID: "2", client: client, tasks: tasks)
        case .followers:
            AccountListModel(kind: .followers(accountID: "2"), client: client, tasks: tasks) { .fedibird }
        case .profile:
            ProfileModel(
                account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil), myAccountID: "1", api: ProfileStore.API(client: client),
                relationships: AccountRelationships(api: AccountRelationships.API(client: client), tasks: tasks), settings: AppSettings(defaults: TestScratch.defaults("TestedList")),
                tuning: TuningStore(defaults: nil), clock: TestClock(), readsNewWhileShown: false, tasks: tasks
            )
        }
        return ListModelDriver(list: self, model: model, tasks: tasks)
    }
}
