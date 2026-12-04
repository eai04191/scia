import Foundation
import Synchronization
import Testing
@testable import SciaCore

@Suite(.requestPurpose(.action))
struct MastodonClientTests {
    private func makeClient(_ transport: StubTransport, receivedAccounts: ReceivedAccounts? = nil) throws -> MastodonClient {
        MastodonClient(
            credential: Credential(
                instance: try #require(URL(string: "https://example.social")),
                accessToken: "token",
                clientID: "client-id",
                clientSecret: "client-secret",
                accountID: "1",
                username: "alice"
            ),
            transport: transport,
            receivedAccounts: receivedAccounts
        )
    }

    /// 投稿・予約・編集リクエストの本文。キー順を固定してシリアライズするため、文字列のまま比較する。
    static func jsonBody(of request: URLRequest) throws -> String {
        String(decoding: try #require(request.httpBody), as: UTF8.self)
    }

    @Test func accountDomainUsesWebFingerDomain() async throws {
        let client = try makeClient(StubTransport([try .fixture("instance_account_domain")]))
        #expect(try await client.accountDomain() == "example.com")
    }

    /// v2の`instance`がないサーバーでは、v1の`uri`を読む。
    @Test func accountDomainFallsBackToV1WhenV2IsMissing() async throws {
        let transport = StubTransport([.json("<html>Not Found</html>", statusCode: 404), .json(#"{"uri":"EXAMPLE.COM"}"#, statusCode: 200)])
        #expect(try await makeClient(transport).accountDomain() == "example.com")
        #expect(await transport.requests.map(\.url?.path) == ["/api/v2/instance", "/api/v1/instance"])
    }

    @Test(arguments: ["", "https://example.com", "example.com/path", "a@example.com", "example.com?q=a", "example com"])
    func accountDomainRejectsMalformedValues(_ domain: String) async throws {
        let body = try JSONEncoder().encode(["domain": domain])
        let client = try makeClient(StubTransport([.json(String(decoding: body, as: UTF8.self), statusCode: 200)]))
        await #expect(throws: DecodingError.self) { try await client.accountDomain() }
    }

    /// レスポンス内で読み込んだアカウント（ブーストしたアカウントと元投稿の投稿者の両方）をすべて記録し、リクエスト送信前に取得した番号のものより新しい情報として上書きする。
    @Test func remembersAccountsReadInResponse() async throws {
        let received = ReceivedAccounts()
        let client = try makeClient(StubTransport([try .fixture("home_timeline")]), receivedAccounts: received)
        received.remember([Account(id: "2", username: "bob", acct: "bob", displayName: "Earlier", avatar: nil)], order: received.nextOrder())

        _ = try await client.homeTimeline(TimelineQuery(limit: 40))

        #expect(received.account("1")?.username == "alice")
        #expect(received.account("2")?.displayName == "Bob")
        #expect(received.account("3")?.username == "carol")
    }

    /// ハッシュタグのページURLは自サーバーの`/tags/<名前>`とし、タグ名の`/`や`..`はパス区切りにせずパーセントエンコーディングする。
    @Test func tagPageURLEncodesNameAsOneComponent() throws {
        let client = try makeClient(StubTransport([]))

        #expect(client.tagPageURL("猫").absoluteString == "https://example.social/tags/%E7%8C%AB")
        #expect(client.tagPageURL("../api").absoluteString == "https://example.social/tags/..%2Fapi")
    }

    @Test func homeTimelineDecodesStatusesAndReblogs() async throws {
        let transport = StubTransport([try .fixture("home_timeline")])

        let page = try await makeClient(transport).homeTimeline(TimelineQuery(limit: 40))

        #expect(!page.isRegenerating)
        #expect(page.statuses.map(\.id) == ["113000000000000003", "113000000000000002"])
        let boost = try #require(page.statuses.first)
        #expect(boost.account.username == "bob")
        #expect(boost.reblog?.id == "113000000000000001")
        let original = try #require(boost.reblog)
        #expect(original.mentions.map(\.acct) == ["bob@remote.example"])
        #expect(original.tags.map(\.name) == ["scia"])
        #expect(original.emojis.map(\.shortcode) == ["blobcat"])
        #expect(original.account.emojis.map(\.staticUrl.lastPathComponent) == ["blobcat.png"])
        #expect(RichText.status(original).plainText == "@bob ブーストされた投稿 :blobcat: #scia")
        #expect(page.statuses[1].reblog == nil)
        #expect(page.statuses[1].displayed.id == "113000000000000002")
    }

    /// デコードできない投稿があっても、同じページの他の投稿は読み込む。IDを読み取れた投稿については、読み込み失敗項目として位置を残す。
    @Test func homeTimelineKeepsUnreadableStatusesApart() async throws {
        let url = try #require(Bundle.module.url(forResource: "status", withExtension: "json", subdirectory: "Fixtures"))
        let readable = try String(contentsOf: url, encoding: .utf8)
        let body = "[" + [
            readable,
            #"{"id":"112999999999999999","url":"https://example.social/@alice/112999999999999999","content":42}"#,
            #"{"content":"IDのない投稿"}"#,
        ].joined(separator: ",") + "]"
        let transport = StubTransport([.json(body, statusCode: 200)])

        let page = try await makeClient(transport).homeTimeline(TimelineQuery(limit: 40))

        #expect(page.statuses.map(\.id) == ["113000000000000001"])
        #expect(page.unreadable == [
            UnreadableItem(id: "112999999999999999", url: URL(string: "https://example.social/@alice/112999999999999999")),
        ])
    }

    /// デコードできない通知は、対象投稿のURLを開けるように情報を残す。グループ自体が読めなくても、最新の通知IDが読めれば残す。
    @Test func notificationsKeepUnreadableNotificationsApart() async throws {
        let body = #"""
        {"accounts":[],"statuses":[{"id":"1","url":"https://example.social/@alice/1"}],"notification_groups":[
          {"group_key":"ungrouped-9","notifications_count":1,"type":"mention","most_recent_notification_id":9,"page_min_id":"9","page_max_id":"9","latest_page_notification_at":"2026-10-13T03:25:00.000Z","sample_account_ids":["2"],"status_id":"1"},
          {"group_key":"favourite-1-489000","most_recent_notification_id":8}
        ]}
        """#
        let transport = StubTransport([.json(body, statusCode: 200)])

        let page = try await makeClient(transport).notifications(TimelineQuery(limit: 40))

        #expect(page.notifications.isEmpty)
        #expect(page.unreadable == [
            UnreadableItem(id: "9", url: URL(string: "https://example.social/@alice/1"), pageMinID: "9"),
            UnreadableItem(id: "8", url: nil),
        ])
    }

    @Test func homeTimelineSendsPagingQueryAndToken() async throws {
        let transport = StubTransport([.json("[]", statusCode: 200)])

        _ = try await makeClient(transport).homeTimeline(TimelineQuery(maxID: "113000000000000002", sinceID: "113000000000000000", minID: "113000000000000001", limit: 40))

        let request = try #require(await transport.requests.first)
        let url = try #require(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(url.path() == "/api/v1/timelines/home")
        #expect(query.contains(URLQueryItem(name: "max_id", value: "113000000000000002")))
        #expect(query.contains(URLQueryItem(name: "since_id", value: "113000000000000000")))
        #expect(query.contains(URLQueryItem(name: "min_id", value: "113000000000000001")))
        #expect(query.contains(URLQueryItem(name: "limit", value: "40")))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }

    @Test func homeTimelineOmitsMaxIDForLatestPage() async throws {
        let transport = StubTransport([.json("[]", statusCode: 200)])

        _ = try await makeClient(transport).homeTimeline(TimelineQuery(limit: 40))

        let url = try #require(await transport.requests.first?.url)
        let names = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map(\.name)
        #expect(names == ["limit"])
    }

    @Test func partialContentMeansRegenerating() async throws {
        let transport = StubTransport([.json("[]", statusCode: 206)])

        let page = try await makeClient(transport).homeTimeline(TimelineQuery(limit: 40))

        #expect(page.isRegenerating)
        #expect(page.statuses.isEmpty)
    }

    @Test func unauthorizedIsReported() async throws {
        let transport = StubTransport([.json(#"{"error":"The access token is invalid"}"#, statusCode: 401)])

        let error = await #expect(throws: MastodonAPIError.self) {
            _ = try await makeClient(transport).homeTimeline(TimelineQuery(limit: 40))
        }
        #expect(error?.isUnauthorized == true)
        #expect(error?.message == "The access token is invalid")
        // どのアカウントの通信で拒否されたかを保持し、そのアカウントで再ログインするボタンを表示できるようにする。
        #expect(error?.account == RequestAccount(id: "https://example.social#1", handle: "@alice@example.social"))
    }

    /// 「別のアカウントで」機能で使う別アカウントのクライアントでは、エラー時のアカウント情報に`isOtherAccount`を付与する。エラーメッセージにハンドルを表示するため。
    @Test func otherAccountClientMarksFailures() async throws {
        let transport = StubTransport([.json(#"{"error":"The access token is invalid"}"#, statusCode: 401)])
        let client = MastodonClient(credential: Credential(instance: try #require(URL(string: "https://example.social")), accessToken: "token", clientID: "client-id", clientSecret: "client-secret", accountID: "1", username: "alice"), transport: transport, isOtherAccount: true)

        let error = await #expect(throws: MastodonAPIError.self) {
            _ = try await client.homeTimeline(TimelineQuery(limit: 40))
        }
        #expect(error?.account?.isOtherAccount == true)
    }

    /// アカウントの他のフィールドがデコードできないサーバーでも検証できるよう、IDだけを読み込む。
    @Test func verifyCredentialsReadsOnlyID() async throws {
        let transport = StubTransport([.json(#"{"id":"1","avatar":""}"#, statusCode: 200)])

        try await makeClient(transport).verifyCredentials()
        #expect(await transport.requests.first?.url?.path() == "/api/v1/accounts/verify_credentials")
    }

    @Test func notificationsDecodeKnownAndUnknownTypes() async throws {
        let transport = StubTransport([try .fixture("grouped_notifications")])

        let notifications = try await makeClient(transport).notifications(TimelineQuery(maxID: "34975870", limit: 40)).notifications

        #expect(notifications.map(\.id) == ["34975864", "34975863", "34975862", "34975861"])
        #expect(notifications.map(\.type) == [.other("admin.sign_up"), .mention, .follow, .favourite])
        #expect(notifications[0].account.displayNameOrUsername == "dave")
        #expect(notifications[1].status?.mentions.map(\.acct) == ["alice"])
        #expect(notifications[2].status == nil)
        #expect(notifications[2].account.emojis.map(\.shortcode) == ["blobcat"])
        #expect(notifications[3].status?.id == "113000000000000001")
        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v2/notifications")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.contains(URLQueryItem(name: "max_id", value: "34975870")))
        #expect(query.contains(URLQueryItem(name: "limit", value: "40")))
        #expect(query.filter { $0.name == "grouped_types[]" }.map(\.value) == ["favourite", "reblog", "follow"])
    }

    /// 通知グループは、最新のアカウントと対象投稿を引いて組み立て、通知数とサンプルアカウントを添える。
    /// `most_recent_notification_id`はMastodonが数値で返すが、ページングのIDには`page_max_id`を使う。
    @Test func groupedNotificationsCarryCountAndSampleAccounts() async throws {
        let transport = StubTransport([try .fixture("grouped_notifications")])

        let favourite = try #require(try await makeClient(transport).notifications(TimelineQuery(limit: 40)).notifications.last)

        #expect(favourite.groupKey == "favourite-113000000000000001-489000")
        #expect(favourite.notificationsCount == 5)
        #expect(favourite.isGroup)
        #expect(favourite.sampleAccounts.map(\.id) == ["2", "3", "4"])
        #expect(favourite.account.id == "2")
        #expect(favourite.pageMinID == "34975801")
    }

    @Test func notificationsMarkerUsesNotificationsTimeline() async throws {
        let transport = StubTransport([
            .json(#"{"notifications":{"last_read_id":"34975862","version":1,"updated_at":"2026-10-13T03:21:45.123Z"}}"#, statusCode: 200),
            .json(#"{"notifications":{"last_read_id":"34975864","version":2,"updated_at":"2026-10-13T03:21:45.123Z"}}"#, statusCode: 200),
        ])
        let client = try makeClient(transport)

        #expect(try await client.marker(for: .notifications) == "34975862")
        try await client.saveMarker(for: .notifications, lastReadID: "34975864")

        let requests = await transport.requests
        #expect(requests.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } == [URLQueryItem(name: "timeline[]", value: "notifications")])
        #expect(requests.last?.httpBody.map { String(decoding: $0, as: UTF8.self) } == "notifications%5Blast_read_id%5D=34975864")
    }

    private static let interactedStatus = #"{"id":"113000000000000001","created_at":"2026-10-13T03:21:45.123Z","spoiler_text":"","url":null,"content":"<p>Hello</p>","visibility":"unlisted","in_reply_to_id":null,"favourited":true,"reblogged":false,"favourites_count":2,"reblogs_count":1,"replies_count":0,"account":{"id":"1","username":"alice","acct":"alice","display_name":"Alice","avatar":"https://example.social/avatars/alice.png","avatar_static":"https://example.social/avatars/alice.png","header":"https://example.social/headers/original/missing.png","header_static":"https://example.social/headers/original/missing.png","note":"","url":"https://example.social/@alice","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]},"mentions":[],"tags":[],"emojis":[],"media_attachments":[],"sensitive":false}"#

    @Test func favouritePostsAndDecodesInteractionState() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])

        let status = try await makeClient(transport).favourite("113000000000000001")

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/statuses/113000000000000001/favourite")
        #expect(status.favourited)
        #expect(status.favouritesCount == 2)
        #expect(status.reblogsCount == 1)
        #expect(status.visibility == .unlisted)
    }

    @Test func votePostsChoicesAndDecodesPoll() async throws {
        let transport = StubTransport([try .fixture("poll_voted")])

        let poll = try await makeClient(transport).vote("34830", choices: [0, 1])

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/polls/34830/votes")
        #expect(request.httpBody.map { String(decoding: $0, as: UTF8.self) } == "choices%5B%5D=0&choices%5B%5D=1")
        #expect(poll.voted)
        #expect(poll.ownVotes == [0, 1])
        #expect(poll.votersCount == 6)
        #expect(poll.emojis.map(\.shortcode) == ["blobcat"])
    }

    @Test func pollGetsItsPath() async throws {
        let transport = StubTransport([try .fixture("poll_voted")])

        let poll = try await makeClient(transport).poll("34830")

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path() == "/api/v1/polls/34830")
        #expect(poll.options.map(\.votesCount) == [6, 4])
    }

    @Test func bookmarkAndUnbookmarkPostToTheirPaths() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200), .json(Self.interactedStatus, statusCode: 200)])
        let client = try makeClient(transport)

        _ = try await client.bookmark("113000000000000001")
        _ = try await client.unbookmark("113000000000000001")

        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "POST"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/statuses/113000000000000001/bookmark", "/api/v1/statuses/113000000000000001/unbookmark"])
    }

    @Test func muteAndUnmuteConversationPostToTheirPathsAndDecodeMuted() async throws {
        let muted = Self.interactedStatus.replacingOccurrences(of: #""favourited":true"#, with: #""favourited":true,"muted":true"#)
        let transport = StubTransport([.json(muted, statusCode: 200), .json(Self.interactedStatus, statusCode: 200)])
        let client = try makeClient(transport)

        #expect(try await client.muteConversation("113000000000000001").muted)
        #expect(try await !client.unmuteConversation("113000000000000001").muted)

        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "POST"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/statuses/113000000000000001/mute", "/api/v1/statuses/113000000000000001/unmute"])
    }

    @Test func pinAndUnpinPostToTheirPathsAndDecodePinned() async throws {
        let pinned = Self.interactedStatus.replacingOccurrences(of: #""favourited":true"#, with: #""favourited":true,"pinned":true"#)
        let transport = StubTransport([.json(pinned, statusCode: 200), .json(Self.interactedStatus, statusCode: 200)])
        let client = try makeClient(transport)

        #expect(try await client.pin("113000000000000001").pinned)
        // ピン留めできない投稿では`pinned`が返らないため、フィールドがない場合は未固定として扱う。
        #expect(try await !client.unpin("113000000000000001").pinned)

        let requests = await transport.requests
        #expect(requests.map { $0.url?.path() } == ["/api/v1/statuses/113000000000000001/pin", "/api/v1/statuses/113000000000000001/unpin"])
    }

    @Test func dismissNotificationGroupPostsToItsPath() async throws {
        let transport = StubTransport([.json("{}", statusCode: 200)])

        try await makeClient(transport).dismissNotificationGroup("favourite-113000000000000001-489000")

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v2/notifications/favourite-113000000000000001-489000/dismiss")
    }

    /// 絵文字リアクションしたユーザー一覧は、Fedibirdの`emoji_reactioned_by`を取得し、指定の絵文字名のものだけに絞り込む。
    /// 絞り込んだページに該当ユーザーがいない場合は、見つかるまで次ページを続けて読み込み、見つかったページの`max_id`を次のカーソルにする。
    @Test func emojiReactionedByFiltersByNameAndSkipsEmptyPages() async throws {
        func account(_ id: String) -> String {
            #"{"id":"\#(id)","username":"u\#(id)","acct":"u\#(id)","display_name":"","avatar":"https://example.social/a.png","avatar_static":"https://example.social/a.png","header":"https://example.social/h.png","header_static":"https://example.social/h.png","note":"","url":"https://example.social/@u\#(id)","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}"#
        }
        func link(_ maxID: String) -> [String: String] {
            ["Link": "<https://example.social/api/v1/statuses/1/emoji_reactioned_by?max_id=\(maxID)>; rel=\"next\""]
        }
        let transport = StubTransport([
            .json(#"[{"name":"🎉","account":\#(account("1"))}]"#, statusCode: 200, headers: link("50")),
            .json(#"[{"name":"👍","account":\#(account("2"))},{"name":"🎉","account":\#(account("3"))},{"name":"👍","account":\#(account("4"))}]"#, statusCode: 200, headers: link("40")),
            .json("[]", statusCode: 200),
        ])
        let client = try makeClient(transport)

        let first = try await client.accounts(in: .emojiReactionedBy("1", name: "👍"), maxID: nil, limit: 40)
        let last = try await client.accounts(in: .emojiReactionedBy("1", name: "👍"), maxID: first.nextMaxID, limit: 40)

        #expect(first.accounts.map(\.id) == ["2", "4"])
        #expect(first.nextMaxID == "40")
        #expect(last.accounts.isEmpty)
        #expect(last.nextMaxID == nil)
        let requests = await transport.requests
        #expect(requests.map { $0.url?.path() } == Array(repeating: "/api/v1/statuses/1/emoji_reactioned_by", count: 3))
        #expect(requests.map { request in request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "max_id" }?.value } == [nil, "50", "40"])
    }

    /// 絞り込んだページが空のまま`max_id`が循環しても、無限ループせず終了する。
    /// PleromaとAkkomaでは全絵文字のリアクション一覧を取得し、投稿に含まれる名前（他サーバーのカスタム絵文字は`shortcode@host`）で抽出する。
    @Test func pleromaReactedByReadsAccountsOfEmoji() async throws {
        func account(_ id: String) -> String {
            #"{"id":"\#(id)","username":"u\#(id)","acct":"u\#(id)","display_name":"","avatar":"https://example.social/a.png","avatar_static":"https://example.social/a.png","header":"https://example.social/h.png","header_static":"https://example.social/h.png","note":"","url":"https://example.social/@u\#(id)","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}"#
        }
        let transport = StubTransport([.json(#"[{"name":"🎉","accounts":[\#(account("1"))]},{"name":"neofox@misskey.example","accounts":[\#(account("2"))]}]"#, statusCode: 200)])
        let client = try makeClient(transport)

        let page = try await client.accounts(in: .emojiReactionedBy("1", name: "neofox@misskey.example"), maxID: nil, limit: 40, emojiReactionStyle: .pleroma)

        #expect(page.accounts.map(\.acct) == ["u2"])
        #expect(page.nextMaxID == nil)
        #expect(await transport.requests.map(\.url?.path) == ["/api/v1/pleroma/statuses/1/reactions"])
    }

    @Test func emojiReactionedByStopsOnCyclingCursor() async throws {
        func page(next: String) -> StubTransport.Response {
            .json(#"[{"name":"🎉","account":{"id":"1","username":"u","acct":"u","display_name":"","avatar":"https://example.social/a.png","avatar_static":"https://example.social/a.png","header":"https://example.social/h.png","header_static":"https://example.social/h.png","note":"","url":"https://example.social/@u","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}}]"#, statusCode: 200, headers: ["Link": "<https://example.social/api/v1/statuses/1/emoji_reactioned_by?max_id=\(next)>; rel=\"next\""])
        }
        let transport = StubTransport([page(next: "50"), page(next: "40"), page(next: "50"), page(next: "40")])
        let client = try makeClient(transport)

        let result = try await client.accounts(in: .emojiReactionedBy("1", name: "👍"), maxID: nil, limit: 40)

        #expect(result.accounts.isEmpty)
        #expect(result.nextMaxID == nil)
        #expect(await transport.requests.count == 3)
    }

    /// アカウントリストは種別ごとのパスから取得し、次ページを`Link`ヘッダーの`max_id`で取得する。
    @Test func accountListsUseTheirPathsAndLinkHeader() async throws {
        let account = #"{"id":"3","username":"carol","acct":"carol@remote.example","display_name":"Carol","avatar":"https://example.social/avatars/carol.png","avatar_static":"https://example.social/avatars/carol.png","header":"https://example.social/headers/original/missing.png","header_static":"https://example.social/headers/original/missing.png","note":"","url":"https://remote.example/@carol","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}"#
        let transport = StubTransport([
            .json("[\(account)]", statusCode: 200, headers: ["Link": #"<https://example.social/api/v1/statuses/1/favourited_by?max_id=777>; rel="next", <https://example.social/api/v1/statuses/1/favourited_by?since_id=900>; rel="prev""#]),
            .json("[]", statusCode: 200),
            .json("[]", statusCode: 200),
            .json("[]", statusCode: 200),
            .json("[]", statusCode: 200),
        ])
        let client = try makeClient(transport)

        let page = try await client.accounts(in: .favouritedBy("1"), maxID: nil, limit: 40)
        let last = try await client.accounts(in: .rebloggedBy("1"), maxID: "777", limit: 40)
        _ = try await client.accounts(in: .followers(accountID: "9"), maxID: nil, limit: 40)
        _ = try await client.accounts(in: .following(accountID: "9"), maxID: nil, limit: 40)
        _ = try await client.accounts(in: .endorsements(accountID: "9"), maxID: nil, limit: 40)

        #expect(page.accounts.map(\.acct) == ["carol@remote.example"])
        #expect(page.nextMaxID == "777")
        #expect(last.nextMaxID == nil)
        let requests = await transport.requests
        #expect(requests.map { $0.url?.path() } == [
            "/api/v1/statuses/1/favourited_by",
            "/api/v1/statuses/1/reblogged_by",
            "/api/v1/accounts/9/followers",
            "/api/v1/accounts/9/following",
            "/api/v1/accounts/9/endorsements",
        ])
        #expect(requests[1].url?.query()?.contains("max_id=777") == true)
    }

    /// 公開範囲を選んだときだけ`visibility`を送る。選ばなければ、サーバーがアカウントの既定の公開範囲でブーストする。
    @Test func reblogSendsVisibilityOnlyWhenChosen() async throws {
        let boost = #"{"id":"113000000000000099","created_at":"2026-10-13T03:22:00.000Z","spoiler_text":"","url":null,"content":"","account":{"id":"1","username":"alice","acct":"alice","display_name":"Alice","avatar":"https://example.social/avatars/alice.png","avatar_static":"https://example.social/avatars/alice.png","header":"https://example.social/headers/original/missing.png","header_static":"https://example.social/headers/original/missing.png","note":"","url":"https://example.social/@alice","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]},"mentions":[],"tags":[],"emojis":[],"media_attachments":[],"sensitive":false,"reblog":"# + Self.interactedStatus + "}"
        let transport = StubTransport([.json(boost, statusCode: 200), .json(boost, statusCode: 200)])
        let client = try makeClient(transport)

        _ = try await client.reblog("113000000000000001", visibility: .private)
        _ = try await client.reblog("113000000000000001")

        let bodies = await transport.requests.map { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } }
        #expect(bodies == ["visibility=private", ""])
    }

    /// ブーストAPIはブースト投稿自体を返すため、内包された元の投稿を返す。
    @Test func reblogReturnsOriginalStatus() async throws {
        let boost = #"{"id":"113000000000000099","created_at":"2026-10-13T03:22:00.000Z","spoiler_text":"","url":null,"content":"","account":{"id":"1","username":"alice","acct":"alice","display_name":"Alice","avatar":"https://example.social/avatars/alice.png","avatar_static":"https://example.social/avatars/alice.png","header":"https://example.social/headers/original/missing.png","header_static":"https://example.social/headers/original/missing.png","note":"","url":"https://example.social/@alice","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]},"mentions":[],"tags":[],"emojis":[],"media_attachments":[],"sensitive":false,"reblog":"# + Self.interactedStatus + "}"
        let transport = StubTransport([.json(boost, statusCode: 200)])

        let status = try await makeClient(transport).reblog("113000000000000001")

        #expect(await transport.requests.first?.url?.path() == "/api/v1/statuses/113000000000000001/reblog")
        #expect(status.id == "113000000000000001")
    }

    @Test func postStatusSendsJSONWithIdempotencyKey() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])
        let draft = StatusDraft(text: "@bob こんにちは + テスト", spoilerText: "注意", visibility: .private, inReplyToID: "113000000000000000", idempotencyKey: "key-1")

        _ = try await makeClient(transport).postStatus(draft)

        let request = try #require(await transport.requests.first)
        #expect(request.url?.path() == "/api/v1/statuses")
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == "key-1")
        #expect(try Self.jsonBody(of: request) == #"{"in_reply_to_id":"113000000000000000","sensitive":false,"spoiler_text":"注意","status":"@bob こんにちは + テスト","visibility":"private"}"#)
    }

    /// サークルは`circle_id`、Pleromaのリストは`list:<ID>`、ローカル限定は`local_only`で送る（docs/custom-visibility.md）。
    @Test func postStatusSendsAudienceExtensions() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200), .json(Self.interactedStatus, statusCode: 200)])
        let client = try makeClient(transport)

        _ = try await client.postStatus(StatusDraft(text: "a", visibility: .custom(.circle), destination: AudienceDestination(kind: .circle, id: "5"), localOnly: true, idempotencyKey: "key-1"))
        _ = try await client.postStatus(StatusDraft(text: "b", visibility: .custom(.list), destination: AudienceDestination(kind: .list, id: "7"), idempotencyKey: "key-2"))

        let requests = await transport.requests
        #expect(try Self.jsonBody(of: requests[0]) == #"{"circle_id":"5","local_only":true,"sensitive":false,"status":"a","visibility":"circle"}"#)
        #expect(try Self.jsonBody(of: requests[1]) == #"{"sensitive":false,"status":"b","visibility":"list:7"}"#)
    }

    @Test func readsCirclesAsDestinations() async throws {
        let transport = StubTransport([.json(#"[{"id":"1","title":"友達"},{"id":"2","title":"仕事"}]"#, statusCode: 200)])

        let circles = try await makeClient(transport).audienceDestinations(.circle)

        #expect(await transport.requests.first?.url?.path() == "/api/v1/circles")
        #expect(circles == [AudienceDestination(kind: .circle, id: "1", name: "友達"), AudienceDestination(kind: .circle, id: "2", name: "仕事")])
    }

    /// 言語を選んでいれば送り、選んでいなければ送らずにサーバーに任せる。
    @Test(arguments: [("en", #"{"language":"en","sensitive":false,"status":"hello","visibility":"public"}"#), (nil, #"{"sensitive":false,"status":"hello","visibility":"public"}"#)] as [(String?, String)])
    func postStatusSendsLanguageOnlyWhenChosen(language: String?, expected: String) async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])

        _ = try await makeClient(transport).postStatus(StatusDraft(text: "hello", idempotencyKey: "key-1", language: language))

        #expect(try Self.jsonBody(of: try #require(await transport.requests.first)) == expected)
    }

    @Test func readsPostingLanguages() async throws {
        let transport = StubTransport([.json(#"[{"code":"ja","name":"Japanese"},{"code":"zh-TW","name":"Chinese (Taiwan)"}]"#, statusCode: 200)])

        #expect(try await makeClient(transport).postingLanguages() == [PostingLanguage(code: "ja", name: "Japanese"), PostingLanguage(code: "zh-TW", name: "Chinese (Taiwan)")])
        #expect(await transport.requests.first?.url?.path() == "/api/v1/instance/languages")
    }

    /// 引用元のIDは、Mastodon形式では`quoted_status_id`として送信する。
    @Test func postStatusSendsQuotedStatusID() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])

        _ = try await makeClient(transport).postStatus(StatusDraft(text: "見て", quotedStatusID: "113000000000000000", idempotencyKey: "key-1"))

        #expect(try Self.jsonBody(of: try #require(await transport.requests.first)) == #"{"quoted_status_id":"113000000000000000","sensitive":false,"status":"見て","visibility":"public"}"#)
    }

    /// Fedibird形式では`quote_id`として送信する。`quoted_status_id`では引用なしの投稿として処理されてしまうため。
    @Test func postStatusSendsQuoteIDToFedibird() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])

        _ = try await makeClient(transport).postStatus(StatusDraft(text: "見て", quotedStatusID: "113000000000000000", idempotencyKey: "key-1"), quotes: .fedibird)

        #expect(try Self.jsonBody(of: try #require(await transport.requests.first)) == #"{"quote_id":"113000000000000000","sensitive":false,"status":"見て","visibility":"public"}"#)
    }

    @Test func readsQuoteRulesFromInstance() async throws {
        let fedibird = StubTransport([.json(#"{"feature_quote":true,"fedibird_capabilities":["emoji_reaction"]}"#, statusCode: 200)])
        #expect(try await makeClient(fedibird).serverCapabilities() == ServerCapabilities(supportsEmojiReactions: true, hasLocalTimeline: true, quotes: .fedibird))

        let akkoma = StubTransport([.json(#"{"pleroma":{"metadata":{"features":["pleroma_api","akkoma_api","quote_posting"]}}}"#, statusCode: 200)])
        #expect(try await makeClient(akkoma).serverCapabilities().quotes == .pleroma)
        let pleroma = StubTransport([.json(#"{"pleroma":{"metadata":{"features":["pleroma_api","quote_posting"]}}}"#, statusCode: 200)])
        #expect(try await makeClient(pleroma).serverCapabilities().quotes == .pleroma)

        let mastodon = StubTransport([.json(#"{"version":"4.5.0"}"#, statusCode: 200)])
        #expect(try await makeClient(mastodon).serverCapabilities() == .mastodon)
    }

    /// `configuration.reactions`を返すサーバーでは、`api_versions`にChuckyaの宣言があるかでリアクション方式を判定する。
    /// v2の`instance`がないサーバーのみv1にフォールバックし、宣言なしとして扱う。
    @Test func readsReactionStyleFromInstance() async throws {
        let chuckya = StubTransport([.json(#"{"configuration":{"reactions":{"max_reactions":1}},"api_versions":{"mastodon":12,"glitch":1,"chuckya":5}}"#, statusCode: 200)])
        #expect(try await makeClient(chuckya).serverCapabilities().emojiReactions == .chuckya)
        #expect(await chuckya.requests.map(\.url?.path) == ["/api/v2/instance"])

        let firefish = StubTransport([.json(#"{"configuration":{"reactions":{"max_reactions":1}},"api_versions":{"mastodon":7}}"#, statusCode: 200)])
        #expect(try await makeClient(firefish).serverCapabilities().emojiReactions == .firefish)

        let reactions = #"{"configuration":{"reactions":{"max_reactions":1}}}"#
        let withoutVersions = StubTransport([.json(reactions, statusCode: 200)])
        #expect(try await makeClient(withoutVersions).serverCapabilities().emojiReactions == .firefish)

        // SharkeyとIceshrimpには`api/v2/instance`がない。
        let withoutV2 = StubTransport([.json(#"{"error":"Unknown API endpoint."}"#, statusCode: 404), .json(reactions, statusCode: 200)])
        #expect(try await makeClient(withoutV2).serverCapabilities().emojiReactions == .firefish)
        #expect(await withoutV2.requests.map(\.url?.path) == ["/api/v2/instance", "/api/v1/instance"])

        let pleroma = StubTransport([.json(#"{"pleroma":{"metadata":{"features":["pleroma_api","pleroma_emoji_reactions"]}}}"#, statusCode: 200)])
        #expect(try await makeClient(pleroma).serverCapabilities().emojiReactions == .pleroma)
        #expect(await pleroma.requests.count == 1)

        let mastodon = StubTransport([.json(#"{"configuration":{"statuses":{}}}"#, statusCode: 200)])
        #expect(try await makeClient(mastodon).serverCapabilities().emojiReactions == nil)
        #expect(await mastodon.requests.count == 1)
    }

    /// リアクションの追加・削除は、サーバー方式ごとのエンドポイントと絵文字名で送信する。
    @Test func sendsEmojiReactionInServerStyle() async throws {
        let blobcat = ReactionEmoji(name: "blobcat", url: URL(string: "https://example.social/blobcat.png"))
        var sent: [String] = []
        for style in [EmojiReactionStyle.fedibird, .chuckya, .firefish, .pleroma] {
            let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200), .json(Self.interactedStatus, statusCode: 200)])
            let client = try makeClient(transport)
            _ = try await client.addEmojiReaction("1", emoji: blobcat, style: style)
            _ = try await client.removeEmojiReaction("1", emoji: blobcat, style: style)
            sent += await transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        }
        #expect(sent == [
            "PUT /api/v1/statuses/1/emoji_reactions/blobcat", "DELETE /api/v1/statuses/1/emoji_reactions/blobcat",
            "POST /api/v1/statuses/1/react/blobcat", "POST /api/v1/statuses/1/unreact/blobcat",
            "POST /api/v1/statuses/1/react/:blobcat:", "POST /api/v1/statuses/1/unreact/:blobcat:",
            "PUT /api/v1/pleroma/statuses/1/reactions/blobcat", "DELETE /api/v1/pleroma/statuses/1/reactions/blobcat",
        ])
    }

    /// サーバーのバージョン、投稿欄の上限、機能の有無は、v2の`instance`を1回だけ取得して同じレスポンスを共有する。
    /// 1つの項目がデコードできなくても、ほかの項目は同じレスポンスから読み取る。
    @Test func instanceReadersShareOneResponse() async throws {
        let transport = StubTransport([.json(#"{"version":"4.5.0","configuration":{"statuses":{"max_characters":1000}}}"#, statusCode: 200)])
        let client = try makeClient(transport)

        async let version = client.serverVersion()
        async let configuration = client.instanceConfiguration()
        async let capabilities = client.serverCapabilities()
        #expect(try await version == "4.5.0")
        #expect(try await configuration.maxCharacters == 1000)
        #expect(try await capabilities == .mastodon)
        await #expect(throws: DecodingError.self) { try await client.accountDomain() }
        #expect(await transport.requests.map(\.url?.path) == ["/api/v2/instance"])
    }

    /// 失敗したレスポンスはキャッシュせず、次の呼び出しで再取得する。
    @Test func instanceIsReadAgainAfterFailure() async throws {
        let transport = StubTransport([.json("<html>Bad Gateway</html>", statusCode: 502), .json(#"{"configuration":{}}"#, statusCode: 200)])
        let client = MastodonClient(credential: try makeClient(transport).credential, transport: transport, retry: RetryPolicy(maxRetries: 0, initialDelay: .zero))

        await #expect(throws: MastodonAPIError.self) { try await client.instanceConfiguration() }
        #expect(try await client.instanceConfiguration().maxCharacters == 500)
        #expect(try await client.serverCapabilities() == .mastodon)
        #expect(await transport.requests.count == 2)
    }

    /// 200でもJSONオブジェクトとしてパースできないレスポンスはキャッシュせず、次の呼び出しで再取得する。
    @Test(arguments: ["", "<html>Maintenance</html>", "[]"])
    func instanceIsReadAgainAfterUnreadableResponse(_ body: String) async throws {
        let transport = StubTransport([.json(body, statusCode: 200), .json(#"{"configuration":{"statuses":{"max_characters":1000}}}"#, statusCode: 200)])
        let client = try makeClient(transport)

        await #expect(throws: DecodingError.self) { try await client.instanceConfiguration() }
        #expect(try await client.instanceConfiguration().maxCharacters == 1000)
        #expect(await transport.requests.count == 2)
    }

    @Test func readsPersonalEmojiSetSupportFromInstance() async throws {
        let fedibird = StubTransport([.json(#"{"fedibird_capabilities":["personal_emoji_sets"]}"#, statusCode: 200)])
        #expect(try await makeClient(fedibird).serverCapabilities().supportsPersonalEmojiSets)
        #expect(!ServerCapabilities.mastodon.supportsPersonalEmojiSets)
    }

    /// サーバーが返す名前から独自の公開範囲の対応状況を読み取る。Sciaが使わない宣言は無視する。
    @Test func readsCustomVisibilityDeclarationsFromInstance() async throws {
        let kmyblue = StubTransport([.json(#"{"fedibird_capabilities":["kmyblue_limited_scope","kmyblue_visibility_public_unlisted","kmyblue_visibility_login","visibility_mutual","kmyblue_circle_history","kmyblue_unknown_extension"]}"#, statusCode: 200)])
        #expect(try await makeClient(kmyblue).serverCapabilities().customVisibilities.choices == [.localPublic, .loginOnly, .mutual, .circle])
        let fedibird = StubTransport([.json(#"{"fedibird_capabilities":["visibility_mutual","visibility_limited","visibility_personal"]}"#, statusCode: 200)])
        #expect(try await makeClient(fedibird).serverCapabilities().customVisibilities.choices == [.mutual, .circle, .personal])
        let akkoma = StubTransport([.json(#"{"pleroma":{"metadata":{"features":["pleroma_api","akkoma_api","mastodon_api"]}}}"#, statusCode: 200)])
        #expect(try await makeClient(akkoma).serverCapabilities().customVisibilities.dialect == .akkoma)
    }

    /// ローカル限定投稿の対応状況は、glitch-socを`api_versions`の`glitch`で、Hometownをバージョン文字列の`+hometown-`で判定する。
    @Test(arguments: [
        (#"{"version":"4.5.0","api_versions":{"mastodon":6,"glitch":1}}"#, true),
        (#"{"version":"4.4.0+hometown-1.4.0","api_versions":{"mastodon":6}}"#, true),
        (#"{"version":"4.5.0","api_versions":{"mastodon":6}}"#, false),
    ])
    func readsLocalOnlySupportFromInstance(instance: String, supportsLocalOnly: Bool) async throws {
        let transport = StubTransport([.json(instance, statusCode: 200)])
        #expect(try await makeClient(transport).serverCapabilities().supportsLocalOnly == supportsLocalOnly)
    }

    /// Hometownで`posting:default:federation`がfalseなら、既定でローカル限定にする。
    @Test func readsDefaultLocalOnly() async throws {
        let transport = StubTransport([.json(#"{"posting:default:federation":false}"#, statusCode: 200), .json(#"{"posting:default:federation":true}"#, statusCode: 200), .json("{}", statusCode: 200)])
        let client = try makeClient(transport)

        #expect(try await client.preferences().defaultLocalOnly)
        #expect(try await !client.preferences().defaultLocalOnly)
        #expect(try await !client.preferences().defaultLocalOnly)
    }

    private func form(of request: URLRequest) throws -> [URLQueryItem] {
        var components = URLComponents()
        components.percentEncodedQuery = String(decoding: try #require(request.httpBody), as: UTF8.self)
        return components.queryItems ?? []
    }

    /// 引用許可範囲は、選択されていれば送信する。サーバーが常に「自分のみ」に固定する公開範囲では`nobody`を送り、未選択なら送信しない。
    @Test func postStatusSendsQuotePolicy() async throws {
        let transport = StubTransport(Array(repeating: .json(Self.interactedStatus, statusCode: 200), count: 3))
        let client = try makeClient(transport)

        _ = try await client.postStatus(StatusDraft(text: "a", quotePolicy: .followers))
        _ = try await client.postStatus(StatusDraft(text: "b", visibility: .private, quotePolicy: .public))
        _ = try await client.postStatus(StatusDraft(text: "c"))

        #expect(try await transport.requests.map { try Self.jsonBody(of: $0) } == [
            #"{"quote_approval_policy":"followers","sensitive":false,"status":"a","visibility":"public"}"#,
            #"{"quote_approval_policy":"nobody","sensitive":false,"status":"b","visibility":"private"}"#,
            #"{"sensitive":false,"status":"c","visibility":"public"}"#,
        ])
    }

    @Test func setQuotePolicyPutsInteractionPolicy() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])

        _ = try await makeClient(transport).setQuotePolicy(.nobody, of: "113")

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.path() == "/api/v1/statuses/113/interaction_policy")
        #expect(try form(of: request) == [URLQueryItem(name: "quote_approval_policy", value: "nobody")])
    }

    @Test func revokeQuotePostsToQuotedStatus() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])

        _ = try await makeClient(transport).revokeQuote(of: "113", by: "200")

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/statuses/113/quotes/200/revoke")
    }

    /// 引用投稿のリストは、次ページの位置を`Link`ヘッダーから読み取る。
    @Test func quotesReadsNextPositionFromLinkHeader() async throws {
        let link = #"<https://example.social/api/v1/statuses/113/quotes?max_id=77>; rel="next""#
        let transport = StubTransport([.json("[\(Self.interactedStatus)]", statusCode: 200, headers: ["Link": link])])

        let page = try await makeClient(transport).quotes(of: "113", maxID: "99", limit: 40)

        #expect(page.statuses.map(\.id) == ["113000000000000001"])
        #expect(page.nextMaxID == "77")
        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v1/statuses/113/quotes")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "limit", value: "40"), URLQueryItem(name: "max_id", value: "99")])
    }

    @Test(arguments: [
        (PostingDefaultChange.visibility(.unlisted), "source[privacy]", "unlisted"),
        (.sensitive(true), "source[sensitive]", "true"),
        (.language("en"), "source[language]", "en"),
        (.language(nil), "source[language]", ""),
        (.quotePolicy(.nobody), "source[quote_policy]", "nobody"),
    ])
    func updatePostingDefaultPatchesSource(change: PostingDefaultChange, name: String, value: String) async throws {
        let transport = StubTransport([.json("{}", statusCode: 200)])

        try await makeClient(transport).updatePostingDefault(change)

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.path() == "/api/v1/accounts/update_credentials")
        #expect(try form(of: request) == [URLQueryItem(name: name, value: value)])
    }

    /// 既定の引用許可範囲は、引用機能に対応していないサーバーでは返らない。
    @Test func readsDefaultQuotePolicy() async throws {
        let transport = StubTransport([.json(#"{"posting:default:quote_policy":"followers"}"#, statusCode: 200), .json("{}", statusCode: 200)])
        let client = try makeClient(transport)

        #expect(try await client.preferences().defaultQuotePolicy == .followers)
        #expect(try await client.preferences().defaultQuotePolicy == nil)
    }

    /// メディア表示設定は、値が返らないか解釈できない場合、Mastodonの既定と同じく閲覧注意のみを隠す。
    @Test(arguments: [
        (#"{"reading:expand:media":"show_all"}"#, MediaDisplay.showsAll),
        (#"{"reading:expand:media":"hide_all"}"#, .hidesAll),
        (#"{"reading:expand:media":"default"}"#, .hidesSensitive),
        (#"{"reading:expand:media":"blur"}"#, .hidesSensitive),
        ("{}", .hidesSensitive),
    ])
    func readsMediaDisplay(json: String, expected: MediaDisplay) async throws {
        let transport = StubTransport([.json(json, statusCode: 200)])

        #expect(try await makeClient(transport).preferences().mediaDisplay == expected)
    }

    @Test func postStatusSendsPoll() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])
        let poll = PollDraft(options: [" 朝 ", "", "夜"], multiple: true, hidesTotals: true, expiresIn: 3_600)

        _ = try await makeClient(transport).postStatus(StatusDraft(text: "どっち", poll: poll, idempotencyKey: "key-1"))

        let request = try #require(await transport.requests.first)
        #expect(try Self.jsonBody(of: request) == #"{"poll":{"expires_in":3600,"hide_totals":true,"multiple":true,"options":["朝","夜"]},"sensitive":false,"status":"どっち","visibility":"public"}"#)
    }

    @Test func postStatusSendsMediaIDsInOrder() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])
        let attachments = ["113000000000000102", "113000000000000100"].map { id in
            DraftAttachment(state: .uploaded(MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/\(id).png"), previewUrl: nil)))
        }

        _ = try await makeClient(transport).postStatus(StatusDraft(attachments: attachments, idempotencyKey: "key-1"))

        let request = try #require(await transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(try Self.jsonBody(of: request) == #"{"media_ids":["113000000000000102","113000000000000100"],"sensitive":false,"status":"","visibility":"public"}"#)
    }

    /// 注意書き欄を表示したまま空でメディア付き投稿を送ると、注意書きなし・閲覧注意ありとして送信する。
    @Test func postStatusMarksMediaSensitiveWithEmptySpoiler() async throws {
        let transport = StubTransport([.json(Self.interactedStatus, statusCode: 200)])
        let attachment = DraftAttachment(state: .uploaded(MediaAttachment(id: "113000000000000102", type: .image, url: URL(string: "https://example.social/a.png"), previewUrl: nil)))

        _ = try await makeClient(transport).postStatus(StatusDraft(hasSpoiler: true, attachments: [attachment], idempotencyKey: "key-1"))

        let request = try #require(await transport.requests.first)
        #expect(try Self.jsonBody(of: request) == #"{"media_ids":["113000000000000102"],"sensitive":true,"status":"","visibility":"public"}"#)
    }

    @Test func postStatusRefusesPendingAttachmentsWithoutSending() async throws {
        let transport = StubTransport([])
        let draft = StatusDraft(text: "見て", attachments: [DraftAttachment(state: .processing(serverID: "113000000000000101"))])

        await #expect(throws: StatusPostError.attachmentsNotReady) {
            _ = try await makeClient(transport).postStatus(draft)
        }
        #expect(await transport.requests.isEmpty)
    }

    @Test func rejectedPostIsReported() async throws {
        let message = "Validation failed: Cannot attach files that have not finished processing. Try again in a moment!"
        let transport = StubTransport([.json(#"{"error":"\#(message)"}"#, statusCode: 422)])

        await #expect(throws: MastodonAPIError(statusCode: 422, message: message, serverMessage: message, account: RequestAccount(id: "https://example.social#1", handle: "@alice@example.social"))) {
            _ = try await makeClient(transport).postStatus(StatusDraft(text: "見て"))
        }
    }

    @Test func readsPreferences() async throws {
        let transport = StubTransport([.json(#"{"posting:default:visibility":"unlisted","posting:default:sensitive":true,"posting:default:language":null,"reading:expand:media":"default","reading:expand:spoilers":true,"reading:autoplay:gifs":true}"#, statusCode: 200)])

        #expect(try await makeClient(transport).preferences() == ServerPreferences(defaultVisibility: .unlisted, defaultSensitive: true, expandsSpoilers: true, autoplaysAnimations: true))
        #expect(await transport.requests.first?.url?.path() == "/api/v1/preferences")
    }

    @Test func readsDefaultLanguage() async throws {
        let transport = StubTransport([.json(#"{"posting:default:visibility":"public","posting:default:language":"en"}"#, statusCode: 200)])

        #expect(try await makeClient(transport).preferences().defaultLanguage == "en")
    }

    /// 既定の言語を設定していないアカウントでは、空文字列を返すサーバーもある。
    @Test func emptyDefaultLanguageIsNone() async throws {
        let transport = StubTransport([.json(#"{"posting:default:language":""}"#, statusCode: 200)])

        #expect(try await makeClient(transport).preferences().defaultLanguage == nil)
    }

    /// 省略された項目にはMastodonの既定値を使う。
    @Test func missingPreferencesUseMastodonDefaults() async throws {
        let transport = StubTransport([.json("{}", statusCode: 200)])

        #expect(try await makeClient(transport).preferences() == ServerPreferences(defaultVisibility: .public, defaultSensitive: false, expandsSpoilers: false, autoplaysAnimations: false))
    }

    @Test func instanceConfigurationReadsStatusLimits() async throws {
        let transport = StubTransport([try .fixture("instance_v2")])

        let configuration = try await makeClient(transport).instanceConfiguration()

        #expect(configuration.maxCharacters == 500)
        #expect(configuration.charactersReservedPerURL == 23)
        #expect(configuration.maxMediaAttachments == 6)
        #expect(configuration.mediaDescriptionLimit == 1500)
        #expect(configuration.supportedMediaTypes?.contains("image/heic") == true)
        #expect(configuration.mediaLimits == MediaLimits(
            imageSizeLimit: 16_777_216,
            imageMatrixLimit: 33_177_600,
            videoSizeLimit: 103_809_024,
            videoMatrixLimit: 8_294_400,
            videoFrameRateLimit: 120
        ))
        #expect(configuration.pollLimits == PollLimits(maxOptions: 5, maxCharactersPerOption: 100, expirationRange: 600...2_629_746))
    }

    @Test func instanceConfigurationFallsBackWithoutStatusLimits() async throws {
        let transport = StubTransport([.json(#"{"configuration":{"urls":{"streaming":"wss://example.social"}}}"#, statusCode: 200)])

        let configuration = try await makeClient(transport).instanceConfiguration()

        #expect(configuration.maxCharacters == 500)
        #expect(configuration.maxMediaAttachments == 4)
        #expect(configuration.mediaDescriptionLimit == 1500)
        #expect(configuration.supportedMediaTypes == nil)
        // 上限を返さないサーバーでは、Mastodonの既定値で補完せず不明のままにする。
        #expect(configuration.mediaLimits == MediaLimits(imageSizeLimit: nil, imageMatrixLimit: nil, videoSizeLimit: nil, videoMatrixLimit: nil, videoFrameRateLimit: nil))
        // 投票の上限は、Mastodonの既定値で補う。Mastodonは投票の上限を定数で持ち、運営者が変更できないため。
        #expect(configuration.pollLimits == .mastodonDefault)
    }

    /// ストリーミングの接続先を返さないサーバー（Hollo）でも、投稿の上限を読む。
    @Test func instanceConfigurationReadsLimitsWithoutStreamingURL() async throws {
        let transport = StubTransport([.json(#"{"configuration":{"statuses":{"max_characters":10000,"max_media_attachments":8}}}"#, statusCode: 200)])

        let configuration = try await makeClient(transport).instanceConfiguration()

        #expect(configuration.maxCharacters == 10000)
        #expect(configuration.maxMediaAttachments == 8)
    }

    /// 任意のファイル（`application/octet-stream`）を受け付けると返すサーバー（Pleroma）では、形式の制限なしとして扱う。
    /// そのまま一覧として解釈するとどの画像形式も許可されないことになり、送信前の再エンコード先がなくなるため。
    @Test(arguments: [["application/octet-stream"], ["image/png", "image/heic", "application/octet-stream"]])
    func instanceConfigurationReadsOctetStreamAsAnyType(_ types: [String]) async throws {
        let body = try JSONEncoder().encode(["configuration": ["media_attachments": ["supported_mime_types": types]]])
        let transport = StubTransport([.json(String(decoding: body, as: UTF8.self), statusCode: 200)])

        #expect(try await makeClient(transport).instanceConfiguration().supportedMediaTypes == nil)
    }

    /// v2の`instance`がないサーバー（Sharkey）では、v1の`configuration`から上限を読む。
    @Test func instanceConfigurationFallsBackToV1() async throws {
        let v1 = #"""
        {"uri":"example.social","version":"3.0.0 (compatible; Sharkey 2025.4.7)","configuration":{"statuses":{"max_characters":3000,"max_media_attachments":16},"media_attachments":{"supported_mime_types":["image/png","image/jpeg"],"image_size_limit":10485760}}}
        """#
        let transport = StubTransport([.json(#"{"error":"Unknown API endpoint."}"#, statusCode: 404), .json(v1, statusCode: 200)])

        let configuration = try await makeClient(transport).instanceConfiguration()

        #expect(configuration.maxCharacters == 3000)
        #expect(configuration.maxMediaAttachments == 16)
        #expect(configuration.supportedMediaTypes == ["image/png", "image/jpeg"])
        #expect(configuration.mediaLimits.imageSizeLimit == 10_485_760)
        #expect(await transport.requests.map(\.url?.path) == ["/api/v2/instance", "/api/v1/instance"])
    }

    /// `configuration`を返さないPleroma系サーバー（Akkoma）では、`instance`のトップレベルにあるPleroma固有フィールドから上限を読む。
    @Test func instanceConfigurationReadsPleromaLimitsWithoutConfiguration() async throws {
        let v1 = #"""
        {"uri":"example.social","version":"2.7.2 (compatible; Akkoma 3.20.1)","max_toot_chars":5000,"description_limit":5000,"upload_limit":16000000,"poll_limits":{"max_options":20,"max_option_chars":200,"min_expiration":0,"max_expiration":31536000}}
        """#
        let transport = StubTransport([.json(#"{"error":"Not implemented"}"#, statusCode: 404), .json(v1, statusCode: 200)])

        let configuration = try await makeClient(transport).instanceConfiguration()

        #expect(configuration.maxCharacters == 5000)
        #expect(configuration.mediaDescriptionLimit == 5000)
        #expect(configuration.maxMediaAttachments == 4)
        #expect(configuration.supportedMediaTypes == nil)
        #expect(configuration.mediaLimits == MediaLimits(imageSizeLimit: 16_000_000, imageMatrixLimit: nil, videoSizeLimit: 16_000_000, videoMatrixLimit: nil, videoFrameRateLimit: nil))
        // 0の下限は無効な値として扱い、既定値にフォールバックする。
        #expect(configuration.pollLimits == PollLimits(maxOptions: 20, maxCharactersPerOption: 200, expirationRange: PollLimits.mastodonDefault.expirationRange.lowerBound...31_536_000))
    }

    /// v2の`instance`がないサーバーでも、バージョン、ドメイン、投稿上限、機能対応状況、ストリーミングURLは、v1を1回だけ取得して同じレスポンスを共有する。
    @Test func instanceReadersShareOneV1Response() async throws {
        let v1 = #"""
        {"uri":"example.social","version":"2.7.2 (compatible; Akkoma 3.20.1)","urls":{"streaming_api":"wss://example.social"},"max_toot_chars":5000,"pleroma":{"metadata":{"features":["pleroma_emoji_reactions"]}}}
        """#
        let transport = StubTransport([.json(#"{"error":"Not implemented"}"#, statusCode: 404), .json(v1, statusCode: 200)])
        let client = try makeClient(transport)

        async let version = client.serverVersion()
        async let domain = client.accountDomain()
        async let configuration = client.instanceConfiguration()
        async let capabilities = client.serverCapabilities()
        async let streaming = client.streamingURL()
        #expect(try await version == "2.7.2 (compatible; Akkoma 3.20.1)")
        #expect(try await domain == "example.social")
        #expect(try await configuration.maxCharacters == 5000)
        #expect(try await capabilities.emojiReactions == .pleroma)
        #expect(try await streaming.absoluteString == "wss://example.social")
        #expect(await transport.requests.map(\.url?.path) == ["/api/v2/instance", "/api/v1/instance"])
    }

    /// 下限が上限を超える不正な値の場合は、既定値にフォールバックする。
    @Test func pollLimitsFallBackOnInvertedExpiration() {
        #expect(MastodonClient.pollLimits((maxOptions: 6, maxCharactersPerOption: nil, minExpiration: 9_000, maxExpiration: 300)).expirationRange == PollLimits.mastodonDefault.expirationRange)
        #expect(MastodonClient.pollLimits((maxOptions: 6, maxCharactersPerOption: nil, minExpiration: nil, maxExpiration: nil)).maxOptions == 6)
    }

    @Test func instanceConfigurationReadsProfileLimits() async throws {
        let json = #"""
        {"configuration":{"urls":{"streaming":"wss://example.social"},"accounts":{"max_display_name_length":40,"max_note_length":1000,"max_profile_fields":6,"profile_field_name_limit":100,"profile_field_value_limit":2000,"max_featured_tags":20}}}
        """#
        let transport = StubTransport([.json(json, statusCode: 200)])

        let configuration = try await makeClient(transport).instanceConfiguration()

        #expect(configuration.profileLimits == ProfileLimits(displayName: 40, note: 1000, fields: 6, fieldName: 100, fieldValue: 2000, featuredTags: 20))
    }

    /// 4.6.0未満のMastodonはプロフィール上限を返さないが、サーバー側で固定値による検証を行っている。注目のハッシュタグの上限は4.0から返却される。
    @Test func instanceConfigurationUsesFixedProfileLimitsBeforeMastodon46() async throws {
        let transport = StubTransport([try .fixture("instance_v2")])

        let configuration = try await makeClient(transport).instanceConfiguration()

        #expect(configuration.profileLimits == ProfileLimits(displayName: 30, note: 500, fields: 4, fieldName: 255, fieldValue: 255, featuredTags: 10))
    }

    @Test func homeMarkerReadsLastReadID() async throws {
        let transport = StubTransport([.json(#"{"home":{"last_read_id":"113000000000000002","version":3,"updated_at":"2026-10-13T03:21:45.123Z"}}"#, statusCode: 200)])

        #expect(try await makeClient(transport).marker(for: .home) == "113000000000000002")
        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v1/markers")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "timeline[]", value: "home")])
    }

    @Test func homeMarkerIsNilWhenNeverSaved() async throws {
        let transport = StubTransport([.json("{}", statusCode: 200)])

        #expect(try await makeClient(transport).marker(for: .home) == nil)
    }

    @Test func saveHomeMarkerPostsForm() async throws {
        let transport = StubTransport([.json(#"{"home":{"last_read_id":"113000000000000003","version":4,"updated_at":"2026-10-13T03:21:45.123Z"}}"#, statusCode: 200)])

        try await makeClient(transport).saveMarker(for: .home, lastReadID: "113000000000000003")

        let request = try #require(await transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/v1/markers")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer token")
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(body == "home%5Blast_read_id%5D=113000000000000003")
    }

    @Test func conflictingMarkerSaveIsReported() async throws {
        let transport = StubTransport([.json(#"{"error":"Conflict during update, please try again"}"#, statusCode: 409)])

        let error = await #expect(throws: MastodonAPIError.self) {
            try await makeClient(transport).saveMarker(for: .home, lastReadID: "1")
        }
        #expect(error?.statusCode == 409)
    }

    @Test func accountStatusesSendsFilterAndPage() async throws {
        let transport = StubTransport([try .fixture("home_timeline")])

        let statuses = try await makeClient(transport).accountStatuses(
            "2",
            filter: AccountStatusFilter(excludesReplies: true, excludesReblogs: false, onlyMedia: true),
            query: TimelineQuery(maxID: "100", limit: 20)
        )

        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v1/accounts/2/statuses")
        let query = Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
        // falseのフィルター条件は送信しない。
        #expect(query == [
            URLQueryItem(name: "exclude_replies", value: "true"),
            URLQueryItem(name: "only_media", value: "true"),
            URLQueryItem(name: "max_id", value: "100"),
            URLQueryItem(name: "limit", value: "20"),
        ])
        #expect(!statuses.isEmpty)
    }

    /// 補完候補に出す自分のタグは、ブーストを除いた自分の投稿をこのAPIの上限である40件まで取得する。
    @Test func recentStatusTagsReadsOwnPosts() async throws {
        let transport = StubTransport([try .fixture("home_timeline")])

        _ = try await makeClient(transport).recentStatusTags(of: "2")

        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v1/accounts/2/statuses")
        #expect(Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []) == [
            URLQueryItem(name: "exclude_reblogs", value: "true"),
            URLQueryItem(name: "limit", value: "40"),
        ])
    }

    /// クライアントから生成する補完ソースは、そのクライアントのアカウントの最近の投稿からタグも取得する。別アカウントでの投稿作成時に使う。
    @Test func completionSourcesReadStatusTagsOfClientAccount() async throws {
        let transport = StubTransport([try .fixture("home_timeline")])
        let client = try makeClient(transport)

        _ = try await CompletionModel.Sources(client: client).statusTags()

        #expect(await transport.requests.first?.url?.path() == "/api/v1/accounts/\(client.credential.accountID)/statuses")
    }

    @Test func relationshipPicksRequestedAccount() async throws {
        let transport = StubTransport([try .fixture("relationships")])

        let relationship = try await makeClient(transport).relationship(with: "2")

        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v1/accounts/relationships")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "id[]", value: "2")])
        #expect(relationship == Relationship(id: "2", showingReblogs: false, followedBy: true, requested: true))
    }

    /// 複数アカウントの関係はIDを並べて1回のリクエストで取得する。
    @Test func relationshipsRequestAllAccountsAtOnce() async throws {
        let transport = StubTransport([try .fixture("relationships")])

        let relationships = try await makeClient(transport).relationships(["2", "3"])

        let requests = await transport.requests
        #expect(requests.count == 1)
        let url = try #require(requests.first?.url)
        #expect(url.path() == "/api/v1/accounts/relationships")
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
            URLQueryItem(name: "id[]", value: "2"),
            URLQueryItem(name: "id[]", value: "3"),
        ])
        #expect(relationships.map(\.id) == ["2"])
    }

    @Test func followAndUnfollowPostToAccount() async throws {
        let relationship = #"{"id":"2","following":true,"showing_reblogs":true,"notifying":false,"followed_by":false,"requested":false,"blocking":false,"blocked_by":false,"muting":false,"muting_notifications":false,"domain_blocking":false,"endorsed":false,"note":""}"#
        let transport = StubTransport([.json(relationship, statusCode: 200), .json(relationship, statusCode: 200)])
        let client = try makeClient(transport)

        #expect(try await client.follow("2").following)
        _ = try await client.unfollow("2")

        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "POST"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/accounts/2/follow", "/api/v1/accounts/2/unfollow"])
    }

    /// フォローの設定は渡したものだけを送り、渡さなければサーバーの既定に任せる。
    @Test func followSendsOnlyGivenSettings() async throws {
        let relationship = #"{"id":"2","following":true,"showing_reblogs":false,"notifying":true,"followed_by":false,"requested":false,"blocking":false,"blocked_by":false,"muting":false,"muting_notifications":false,"domain_blocking":false,"endorsed":false,"note":""}"#
        let transport = StubTransport([.json(relationship, statusCode: 200), .json(relationship, statusCode: 200), .json(relationship, statusCode: 200)])
        let client = try makeClient(transport)

        let changed = try await client.follow("2", reblogs: false, notify: true)
        _ = try await client.follow("2", notify: false)
        _ = try await client.follow("2")

        #expect(!changed.showingReblogs)
        #expect(changed.notifying)
        let bodies = await transport.requests.map { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }
        #expect(bodies == ["reblogs=false&notify=true", "notify=false", ""])
    }

    /// ミュート期間は秒数で送り、無期限の場合は送信しない（サーバー既定の0が無期限）。ミュート・ブロックおよびそれらの解除は、それぞれのパスにPOSTする。
    @Test func muteBlockAndTheirUndoPostToAccount() async throws {
        let relationship = #"{"id":"2","following":false,"showing_reblogs":true,"notifying":false,"followed_by":false,"requested":false,"blocking":false,"blocked_by":false,"muting":true,"muting_notifications":true,"domain_blocking":false,"endorsed":false,"note":""}"#
        let transport = StubTransport(Array(repeating: .json(relationship, statusCode: 200), count: 5))
        let client = try makeClient(transport)

        #expect(try await client.mute("2", duration: .seconds(3_600)).mutingNotifications)
        _ = try await client.mute("2", duration: nil)
        _ = try await client.unmute("2")
        _ = try await client.block("2")
        _ = try await client.unblock("2")

        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == Array(repeating: "POST", count: 5))
        #expect(requests.map { $0.url?.path() } == ["/api/v1/accounts/2/mute", "/api/v1/accounts/2/mute", "/api/v1/accounts/2/unmute", "/api/v1/accounts/2/block", "/api/v1/accounts/2/unblock"])
        #expect(requests.map { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" } == ["duration=3600", "", "", "", ""])
    }

    /// 通報では、対象の投稿IDとルールIDを配列で送信する。ルールIDはカテゴリが違反のときだけ送信する。
    @Test func reportPostsFormToReports() async throws {
        let transport = StubTransport([.json("{}", statusCode: 200), .json("{}", statusCode: 200)])
        let client = try makeClient(transport)

        try await client.report(ReportRequest(accountID: "2", statusIDs: ["100"], comment: "理由", forward: true, category: .violation, ruleIDs: ["1", "3"]))
        try await client.report(ReportRequest(accountID: "2", category: .spam, ruleIDs: ["1"]))

        let requests = await transport.requests
        #expect(requests.map { $0.url?.path() } == ["/api/v1/reports", "/api/v1/reports"])
        let forms = try requests.map { request in
            var components = URLComponents()
            components.percentEncodedQuery = String(decoding: try #require(request.httpBody), as: UTF8.self)
            return components.queryItems ?? []
        }
        #expect(forms[0] == [
            URLQueryItem(name: "account_id", value: "2"),
            URLQueryItem(name: "comment", value: "理由"),
            URLQueryItem(name: "forward", value: "true"),
            URLQueryItem(name: "category", value: "violation"),
            URLQueryItem(name: "status_ids[]", value: "100"),
            URLQueryItem(name: "rule_ids[]", value: "1"),
            URLQueryItem(name: "rule_ids[]", value: "3"),
        ])
        #expect(!forms[1].contains { $0.name == "rule_ids[]" })
    }

    /// 通報が重複送信されないよう、一時的なエラーでもリトライしない。
    @Test func reportIsNotRetried() async throws {
        let transport = StubTransport([.json("", statusCode: 503), .json("{}", statusCode: 200)])
        let client = try makeClient(transport)

        await #expect(throws: (any Error).self) { try await client.report(ReportRequest(accountID: "2", category: .other)) }
        #expect(await transport.requests.count == 1)
    }

    @Test func instanceRulesReadsRules() async throws {
        let transport = StubTransport([.json(#"[{"id":"1","text":"スパム禁止","hint":""},{"id":"2","text":"差別禁止"}]"#, statusCode: 200)])

        let rules = try await makeClient(transport).instanceRules()

        #expect(await transport.requests.first?.url?.path() == "/api/v1/instance/rules")
        #expect(rules == [InstanceRule(id: "1", text: "スパム禁止", hint: ""), InstanceRule(id: "2", text: "差別禁止")])
    }

    /// ユーザーメモは`comment`で送信し、削除する場合は空の`comment`を送る。レスポンスのRelationshipからメモを読み取る。
    @Test func setNotePostsCommentAndDecodesNote() async throws {
        let written = #"{"id":"2","following":false,"showing_reblogs":true,"notifying":false,"followed_by":false,"requested":false,"blocking":false,"blocked_by":false,"muting":false,"muting_notifications":false,"domain_blocking":false,"endorsed":false,"note":"前に会った & 話した"}"#
        let cleared = #"{"id":"2","following":false,"showing_reblogs":true,"notifying":false,"followed_by":false,"requested":false,"blocking":false,"blocked_by":false,"muting":false,"muting_notifications":false,"domain_blocking":false,"endorsed":false,"note":""}"#
        let transport = StubTransport([.json(written, statusCode: 200), .json(cleared, statusCode: 200)])
        let client = try makeClient(transport)

        #expect(try await client.setNote("2", comment: "前に会った & 話した").note == "前に会った & 話した")
        #expect(try await client.setNote("2", comment: "").note == "")

        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "POST"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/accounts/2/note", "/api/v1/accounts/2/note"])
        let comments = try requests.map { request in
            var components = URLComponents()
            components.percentEncodedQuery = String(decoding: try #require(request.httpBody), as: UTF8.self)
            return components.queryItems ?? []
        }
        #expect(comments == [[URLQueryItem(name: "comment", value: "前に会った & 話した")], [URLQueryItem(name: "comment", value: "")]])
    }

    @Test func authorizeAndRejectFollowRequestPostToFollowRequests() async throws {
        let relationship = #"{"id":"2","following":false,"showing_reblogs":true,"notifying":false,"followed_by":true,"requested":false,"blocking":false,"blocked_by":false,"muting":false,"muting_notifications":false,"domain_blocking":false,"endorsed":false,"note":""}"#
        let transport = StubTransport([.json(relationship, statusCode: 200), .json(relationship, statusCode: 200)])
        let client = try makeClient(transport)

        #expect(try await client.authorizeFollowRequest(from: "2").followedBy)
        _ = try await client.rejectFollowRequest(from: "3")

        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "POST"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/follow_requests/2/authorize", "/api/v1/follow_requests/3/reject"])
    }

    @Test func resolveAccountSearchesRemoteAccounts() async throws {
        let account = try String(contentsOf: #require(Bundle.module.url(forResource: "account", withExtension: "json", subdirectory: "Fixtures")), encoding: .utf8)
        let transport = StubTransport([.json(#"{"accounts":["# + account + #"],"statuses":[],"hashtags":[]}"#, statusCode: 200)])

        let resolved = try await makeClient(transport).resolveAccount("bob@remote.example")

        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v2/search")
        #expect(Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []) == [
            URLQueryItem(name: "q", value: "bob@remote.example"),
            URLQueryItem(name: "type", value: "accounts"),
            URLQueryItem(name: "resolve", value: "true"),
            URLQueryItem(name: "limit", value: "1"),
        ])
        #expect(resolved?.acct == "bob@remote.example")
    }

    /// Mastodonはスキームが小文字のhttpまたはhttpsのときだけ、検索クエリをURLとしてリモートサーバーに照会する。大文字のスキームを含むURLも小文字に正規化して送る。
    @Test func resolveAccountAtURLLowercasesTheScheme() async throws {
        let transport = StubTransport([.json(#"{"accounts":[],"statuses":[],"hashtags":[]}"#, statusCode: 200)])
        let url = try #require(URL(string: "HTTPS://Pixelfed.example/Bob"))

        _ = try await makeClient(transport).resolveAccount(at: url)

        let sent = try #require(await transport.requests.first?.url)
        #expect(URLComponents(url: sent, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value == "https://Pixelfed.example/Bob")
    }

    // MARK: - 補完

    @Test func searchAccountsForCompletionDoesNotResolveRemoteAccounts() async throws {
        let transport = StubTransport([try .fixture("accounts_search")])

        let accounts = try await makeClient(transport).searchAccountsForCompletion("ca", limit: 5)

        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v1/accounts/search")
        #expect(Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []) == [
            URLQueryItem(name: "q", value: "ca"),
            URLQueryItem(name: "resolve", value: "false"),
            URLQueryItem(name: "limit", value: "5"),
        ])
        // デコードできないアカウントが含まれていても、読めた分は候補として返す。
        #expect(accounts.map(\.acct) == ["carol", "bob@remote.example"])
    }

    /// フォローしている人だけから探すときは、`following=true`を付ける。
    @Test func searchAccountsForCompletionCanLimitToFollowing() async throws {
        let transport = StubTransport([try .fixture("accounts_search")])

        _ = try await makeClient(transport).searchAccountsForCompletion("ca", limit: 5, following: true)

        let url = try #require(await transport.requests.first?.url)
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(URLQueryItem(name: "following", value: "true")) == true)
    }

    /// 入力中の補完検索は、一時的なエラーでもリトライしない。
    @Test func completionSearchDoesNotRetry() async throws {
        let transport = StubTransport([try .fixture("error_502", withExtension: "html", statusCode: 502)])

        await #expect(throws: MastodonAPIError.self) {
            try await makeClient(transport).searchAccountsForCompletion("ca", limit: 5)
        }
        #expect(await transport.requests.count == 1)
    }

    /// リンクカードの再取得では、一定間隔あたり1回のリクエストに抑えるため、一時的なエラーでもリトライしない。
    @Test func multipleStatusesDoesNotRetry() async throws {
        let transport = StubTransport([try .fixture("error_502", withExtension: "html", statusCode: 502)])

        await #expect(throws: MastodonAPIError.self) {
            try await makeClient(transport).statuses(["1"])
        }
        #expect(await transport.requests.count == 1)
    }

    /// アカウント情報はIDを並べて1回で取得する。メニューを閉じれば不要になるため、一時的なエラーでもリトライしない。
    @Test func multipleAccountsAreReadAtOnceWithoutRetry() async throws {
        let url = try #require(Bundle.module.url(forResource: "account", withExtension: "json", subdirectory: "Fixtures"))
        let account = try String(contentsOf: url, encoding: .utf8)
        let transport = StubTransport([.json("[\(account)]", statusCode: 200), try .fixture("error_502", withExtension: "html", statusCode: 502)])
        let client = try makeClient(transport)

        let accounts = try await client.accounts(["1", "2"])

        let requested = try #require(await transport.requests.first?.url)
        #expect(requested.path() == "/api/v1/accounts")
        #expect(URLComponents(url: requested, resolvingAgainstBaseURL: false)?.queryItems == [
            URLQueryItem(name: "id[]", value: "1"),
            URLQueryItem(name: "id[]", value: "2"),
        ])
        #expect(accounts.count == 1)
        await #expect(throws: MastodonAPIError.self) {
            try await client.accounts(["3"])
        }
        #expect(await transport.requests.count == 2)
    }

    @Test func searchHashtagsForCompletion() async throws {
        let transport = StubTransport([try .fixture("search_hashtags")])

        let hashtags = try await makeClient(transport).searchHashtagsForCompletion("猫", limit: 4)

        let url = try #require(await transport.requests.first?.url)
        #expect(url.path() == "/api/v2/search")
        #expect(Set(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []) == [
            URLQueryItem(name: "q", value: "猫"),
            URLQueryItem(name: "type", value: "hashtags"),
            URLQueryItem(name: "resolve", value: "false"),
            URLQueryItem(name: "limit", value: "4"),
        ])
        #expect(hashtags.map(\.name) == ["猫", "猫のいる暮らし", "猫写真"])
        // 使用数は文字列で届く。履歴のないタグは0として扱う。
        #expect(hashtags.map(\.recentUses) == [73, 0, 0])
    }

    @Test func customEmojis() async throws {
        let transport = StubTransport([try .fixture("custom_emojis")])

        let emojis = try await makeClient(transport).customEmojis()

        #expect(await transport.requests.first?.url?.path() == "/api/v1/custom_emojis")
        #expect(emojis.count == 7)
        #expect(emojis.first { $0.shortcode == "hidden_blob" }?.visibleInPicker == false)
        #expect(emojis.first { $0.shortcode == "blobcat" }?.category == "Blobs")
        // ピッカーに表示するかのフラグがない絵文字は、表示するものとして扱う。
        #expect(emojis.first { $0.shortcode == "no_picker_flag" }?.visibleInPicker == true)
    }

    /// Fedibirdの個人用絵文字セットを読み込む。不正な絵文字と、同一カテゴリー内の重複絵文字は除外する。
    @Test func personalEmojiSet() async throws {
        let transport = StubTransport([try .fixture("personal_emoji_set_stock")])

        let set = try await makeClient(transport).personalEmojiSet()

        #expect(await transport.requests.first?.url?.path() == "/api/v1/emoji_sets/personal/stock")
        #expect(set.categories.map(\.name) == ["よく選ぶ", "空", "ねこ"])
        #expect(set.categories.map { $0.entries.map(\.emoji.recentKey) } == [["👍🏽", "wide_emoji"], [], ["🐈", "hidden_blob"]])
        guard case .custom(let wide) = set.categories[0].entries[1].emoji, case .custom(let hidden) = set.categories[2].entries[1].emoji else {
            Issue.record("カスタム絵文字として読めていない")
            return
        }
        #expect(wide.url.lastPathComponent == "wide.gif")
        #expect(wide.staticUrl.lastPathComponent == "wide_static.png")
        #expect(wide.aspectRatio == 10)
        #expect(hidden.aspectRatio == nil)
        #expect(set.categories[0].entries[1].searchTerms == ["wide_emoji", "横長", "よこなが"])
        // 見出しは、絵文字の指定があればカテゴリーの中のその絵文字、なければ名前の先頭の1文字。
        #expect(set.categories.map(\.heading) == [.emoji(set.categories[0].entries[0].emoji), .text("空"), .emoji(.custom(hidden))])
    }

    /// Fedibirdが返す画像の幅と高さからアスペクト比を計算する。幅または高さが0のものやサイズ未設定のものはnilとする。
    @Test func customEmojisReadFedibirdSize() async throws {
        let transport = StubTransport([try .fixture("custom_emojis_fedibird")])

        let emojis = try await makeClient(transport).customEmojis()

        #expect(emojis.first { $0.shortcode == "wide_word" }?.aspectRatio == 1426.0 / 256.0)
        #expect(emojis.first { $0.shortcode == "zero_height" }?.aspectRatio == nil)
        #expect(emojis.first { $0.shortcode == "no_size" }?.aspectRatio == nil)
    }

    /// Fedibirdが返すエイリアスから前後の空白を除去して読み取る。空文字列は除外し、未設定の絵文字では空配列とする。
    @Test func customEmojisReadFedibirdAliases() async throws {
        let transport = StubTransport([try .fixture("custom_emojis_fedibird")])

        let emojis = try await makeClient(transport).customEmojis()

        #expect(emojis.first { $0.shortcode == "wide_word" }?.aliases == ["くぅー疲れましたw", "くぅーつかれました"])
        #expect(emojis.first { $0.shortcode == "no_size" }?.aliases == [])
    }

    /// 重複したショートコードの絵文字を返すサーバーでは、Mastodon Webと同様に後着の1件だけを残す。
    /// 重複したまま残すと、絵文字ピッカーが同一項目を2つ並べようとしてクラッシュするため。
    @Test func customEmojisKeepLastOfSameShortcode() async throws {
        let transport = StubTransport([try .fixture("custom_emojis_duplicate_shortcode")])

        let emojis = try await makeClient(transport).customEmojis()

        #expect(emojis.map(\.shortcode) == ["blobcat", "naruhodo"])
        #expect(emojis.last?.url.lastPathComponent == "naruhodo_old.png")
    }

    /// 投稿数は、ドキュメントどおりの文字列形式でもMastodonが返す数値形式でもデコードできる。
    @Test func featuredTags() async throws {
        let transport = StubTransport([try .fixture("featured_tags")])

        let tags = try await makeClient(transport).featuredTags()

        #expect(await transport.requests.first?.url?.path() == "/api/v1/featured_tags")
        #expect(tags.map(\.id) == ["627", "628"])
        #expect(tags.map(\.name) == ["nowplaying", "猫写真"])
        #expect(tags.map(\.statusesCount) == [70, 312])
        // 選択時に開く遷移先URLとして読み取る。
        #expect(tags.first?.url?.absoluteString == "https://example.social/@alice/tagged/nowplaying")
    }

    @Test func featuredTagsOfAccount() async throws {
        let transport = StubTransport([try .fixture("featured_tags")])

        let tags = try await makeClient(transport).featuredTags(of: "9")

        #expect(await transport.requests.first?.url?.path() == "/api/v1/accounts/9/featured_tags")
        #expect(tags.map(\.name) == ["nowplaying", "猫写真"])
    }

    /// 注目のハッシュタグに追加するときはタグ名を送信し、外すときは登録IDを指定して削除する。重複追加でエラーにならないよう、追加リクエストはリトライしない。
    @Test func featureAndUnfeatureTag() async throws {
        let tag = #"{"id":"13174","name":"猫写真","url":"https://example.social/@alice/tagged/猫写真","statuses_count":23,"last_status_at":"2026-10-22"}"#
        let transport = StubTransport([.json("", statusCode: 503), .json(tag, statusCode: 200), .json("{}", statusCode: 200)])
        let client = try makeClient(transport)

        await #expect(throws: (any Error).self) { try await client.featureTag("猫写真") }
        let featured = try await client.featureTag("猫写真")
        try await client.unfeatureTag("13174")

        #expect(featured.id == "13174")
        #expect(featured.statusesCount == 23)
        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "POST", "DELETE"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/featured_tags", "/api/v1/featured_tags", "/api/v1/featured_tags/13174"])
        #expect(requests[0].httpBody.map { String(decoding: $0, as: UTF8.self) } == "name=%E7%8C%AB%E5%86%99%E7%9C%9F")
    }

    /// 紹介しているアカウント一覧は、`Link`ヘッダーの`max_id`を辿って最後まで読み込む。
    @Test func endorsementsReadAllPages() async throws {
        let account = #"{"id":"3","username":"carol","acct":"carol@remote.example","display_name":"Carol","avatar":"https://example.social/avatars/carol.png","avatar_static":"https://example.social/avatars/carol.png","header":"https://example.social/headers/original/missing.png","header_static":"https://example.social/headers/original/missing.png","note":"","url":"https://remote.example/@carol","fields":[],"locked":false,"bot":false,"followers_count":0,"following_count":0,"statuses_count":0,"emojis":[]}"#
        let transport = StubTransport([
            .json("[\(account)]", statusCode: 200, headers: ["Link": #"<https://example.social/api/v1/endorsements?max_id=777>; rel="next""#]),
            .json("[\(account.replacingOccurrences(of: #""id":"3""#, with: #""id":"4""#))]", statusCode: 200),
        ])

        let accounts = try await makeClient(transport).endorsements()

        #expect(accounts.map(\.id) == ["3", "4"])
        let requests = await transport.requests
        #expect(requests.map { $0.url?.path() } == ["/api/v1/endorsements", "/api/v1/endorsements"])
        #expect(requests[1].url?.query()?.contains("max_id=777") == true)
    }

    /// アカウントの紹介・解除は、Mastodon 4.4より前のサーバーにも対応する`pin`と`unpin`エンドポイントで送信し、レスポンスのRelationshipから紹介状態を読み取る。
    @Test func endorseAndUnendorsePostToPinPaths() async throws {
        let endorsed = #"{"id":"2","following":true,"showing_reblogs":true,"notifying":false,"followed_by":false,"requested":false,"blocking":false,"blocked_by":false,"muting":false,"muting_notifications":false,"domain_blocking":false,"endorsed":true,"note":""}"#
        let transport = StubTransport([.json(endorsed, statusCode: 200), .json(endorsed.replacingOccurrences(of: #""endorsed":true"#, with: #""endorsed":false"#), statusCode: 200)])
        let client = try makeClient(transport)

        let afterEndorse = try await client.endorse("2")
        let afterUnendorse = try await client.unendorse("2")

        #expect(afterEndorse.endorsed)
        #expect(!afterUnendorse.endorsed)
        #expect(await transport.requests.map { $0.url?.path() } == ["/api/v1/accounts/2/pin", "/api/v1/accounts/2/unpin"])
    }

    @Test func featuredTagSuggestions() async throws {
        let transport = StubTransport([try .fixture("featured_tags_suggestions")])

        let tags = try await makeClient(transport).featuredTagSuggestions()

        #expect(await transport.requests.first?.url?.path() == "/api/v1/featured_tags/suggestions")
        #expect(tags.map(\.name) == ["猫", "mastodev"])
    }
}
