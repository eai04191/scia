import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 人のリストの種類ごとの決まり。どの一覧にも共通の読み込みは`ListRefreshTests`などで確かめる。決まりはdocs/account-list.md、docs/moderation-lists.md、docs/lists.mdの「メンバー」にある。
@Suite(.scratch)
@MainActor
struct AccountListModelTests {
    /// 人のリストのAPIに11、12、13の3人を返すサーバー。関係の変更は、そのとおりに変わったものとして返す。
    private final class Server: HTTPTransport {
        private let requests = Mutex<[URLRequest]>([])
        private let listGate: Gate
        private let olderGate: Gate?
        private let changeStatusCode: Int
        private let isPleroma: Bool

        /// - Parameters:
        ///   - listGate: 人のリストの応答を、開くまで返さない。
        ///   - olderGate: 渡すと、人のリストに続きがあると答え、続きの応答（403）を、開くまで返さない。
        ///   - changeStatusCode: リストのメンバーの変更への応答。
        init(listGate: Gate = Gate(isOpen: true), olderGate: Gate? = nil, changeStatusCode: Int = 200, isPleroma: Bool = false) {
            self.listGate = listGate
            self.olderGate = olderGate
            self.changeStatusCode = changeStatusCode
            self.isPleroma = isPleroma
        }

        /// 受け取ったリクエストの、メソッドとパスとクエリ。
        var sent: [String] {
            requests.withLock { $0.map { "\($0.httpMethod ?? "GET") \($0.url?.path() ?? "")\($0.url?.query().map { "?\($0)" } ?? "")" } }
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = try #require(request.url)
            requests.withLock { $0.append(request) }
            func respond(_ body: String, statusCode: Int = 200, headers: [String: String]? = nil) throws -> (Data, HTTPURLResponse) {
                (Data(body.utf8), try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: headers)))
            }
            let path = url.path()
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if request.httpMethod == "POST" || request.httpMethod == "DELETE" {
                if path.hasSuffix("/accounts") { return try respond("{}", statusCode: changeStatusCode) }
                let action = url.lastPathComponent
                return try respond(Self.json(Relationship(id: url.deletingLastPathComponent().lastPathComponent, blocking: action == "block", muting: action == "mute")))
            }
            switch path {
            case "/api/v1/mutes" where query.contains { $0.name == "max_id" }:
                try await olderGate?.wait()
                return try respond(#"{"error":"This action is not allowed"}"#, statusCode: 403)
            case "/api/v1/mutes", "/api/v1/blocks", "/api/v1/lists/9/accounts":
                try await listGate.wait()
                let next = olderGate.map { _ in ["Link": #"<https://example.social\#(path)?max_id=5>; rel="next""#] }
                return try respond(Self.json(["11", "12", "13"].map(AccountListModelTests.account)), headers: next)
            case "/api/v1/accounts/relationships":
                return try respond(Self.json(query.compactMap(\.value).map { Relationship(id: $0) }))
            case "/api/v1/instance" where isPleroma:
                return try respond(#"{"version":"2.7.2 (compatible; Akkoma 3.10.4)","pleroma":{"metadata":{"features":["pleroma_emoji_reactions"]}}}"#)
            case "/api/v1/pleroma/statuses/7/reactions" where isPleroma:
                return try respond(#"[{"name":"party","count":1,"accounts":\#(Self.json([AccountListModelTests.account("11")]))}]"#)
            default:
                return try respond("{}", statusCode: 404)
            }
        }

        private static func json(_ value: some Encodable) throws -> String {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            return String(decoding: try encoder.encode(value), as: UTF8.self)
        }
    }

    @MainActor
    private struct Opened {
        let session: AccountSession
        let model: AccountListModel
        let display = RecordingTimelineDisplay()

        init(_ kind: AccountListKind, server: Server, clock: TestClock = TestClock()) {
            session = AccountSession.testing(transport: server, clock: clock)
            model = AccountListModel(kind: kind, session: session)
            model.display = display
            model.startIfNeeded()
        }

        var ids: [String] {
            display.entries.compactMap { entry in
                guard case .account(let account) = entry else { return nil }
                return account.id
            }
        }

        func waitUntilLoaded() async throws {
            try await waitUntil { display.contentState == .loaded && !ids.isEmpty }
        }

        /// メンバーの変更を送り終えるまで待つ。
        func waitUntilChanged(_ id: String) async throws {
            #expect(model.changingAccountIDs.contains(id))
            try await waitUntil { !model.changingAccountIDs.contains(id) }
        }
    }

    private nonisolated static func account(_ id: String) -> Account {
        Account(id: id, username: "u\(id)", acct: "u\(id)@remote.example", displayName: "", avatar: nil)
    }

    // MARK: - ミュートとブロック

    /// どの画面で解除しても、その人の行を閉じる動きで除く。まだミュートしている人の行は残す。
    @Test(.requestPurpose(.action)) func unmutedPersonLeavesList() async throws {
        let opened = Opened(.mutes, server: Server())
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()

        _ = try await opened.session.relationships.send(.mute(nil), to: "12")
        #expect(opened.ids == ["11", "12", "13"])

        _ = try await opened.session.relationships.send(.unmute, to: "12")
        #expect(opened.ids == ["11", "13"])
        #expect(opened.display.entriesCalls.last?.animatesRemoval == true)
    }

    /// 別の端末で先に解除してあった人は、ユーザーのメニューから何を変えても、応答で分かったときに、閉じる動きで除く。メニューを開いたときの再読み込みで分かっただけでは、行を動かさない。
    @Test(.requestPurpose(.action), arguments: [AccountListKind.mutes, .blocks], [UserRelationChange.follow, .unfollow, .showReblogs(false), .notify(true), .endorse(true)])
    func personReleasedElsewhereLeavesListOnAnyChange(kind: AccountListKind, change: UserRelationChange) async throws {
        let opened = Opened(kind, server: Server())
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()

        _ = try await opened.session.relationships.reloadRelationship(of: "12")
        #expect(opened.ids == ["11", "12", "13"])

        _ = try await opened.session.relationships.send(change, to: "12")
        #expect(opened.ids == ["11", "13"])
        #expect(opened.display.entriesCalls.last?.animatesRemoval == true)
    }

    /// 期間を決めたミュートが明けた人の行は、使う人の操作の結果ではないので、閉じる動きを付けずに除く。
    @Test(.requestPurpose(.action)) func expiredMuteLeavesListWithoutAnimation() async throws {
        let clock = TestClock()
        let opened = Opened(.mutes, server: Server(), clock: clock)
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()

        _ = try await opened.session.relationships.send(.mute(.seconds(3600)), to: "12")
        // 期限のちょうどではサーバーがまだ消していないことがあるので、1分おいてから読む。
        try await clock.advance(afterSleeping: .seconds(3660))

        try await waitUntil { opened.ids == ["11", "13"] }
        #expect(opened.display.entriesCalls.last?.animatesRemoval == false)
    }

    /// 並べていない人の関係が変わっても、並びを渡し直さない。
    @Test(.requestPurpose(.action)) func unmutingUnlistedPersonSendsNothingToScreen() async throws {
        let opened = Opened(.mutes, server: Server())
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()
        let count = opened.display.commandCount

        _ = try await opened.session.relationships.send(.unmute, to: "99")

        #expect(opened.display.commandCount == count)
    }

    /// 続きを読んでいる途中と、続きを読めなかったあとに行を除いても、末尾の表示は変えない。
    @Test(.requestPurpose(.action)) func removingRowKeepsFooterOfOlderLoad() async throws {
        let older = Gate()
        let opened = Opened(.mutes, server: Server(olderGate: older))
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()
        opened.model.approachEnd()
        try await waitUntil { older.waiterCount == 1 }

        _ = try await opened.session.relationships.send(.unmute, to: "12")
        #expect(opened.ids == ["11", "13"])
        #expect(opened.display.footerState == .loading)

        older.open()
        try await waitUntil { opened.display.footerState.isFailed }
        _ = try await opened.session.relationships.send(.unmute, to: "11")
        #expect(opened.ids == ["13"])
        #expect(opened.display.footerState.isFailed)
    }

    /// ミュートを解除しても、ブロックのリストからは除かない。
    @Test(.requestPurpose(.action)) func unmutingDoesNotChangeBlocks() async throws {
        let opened = Opened(.blocks, server: Server())
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()

        opened.session.relationships.receive(Relationship(id: "12", blocking: true), changesFollow: false)
        #expect(opened.ids == ["11", "12", "13"])

        _ = try await opened.session.relationships.send(.unblock, to: "12")
        #expect(opened.ids == ["11", "13"])
    }

    /// 読んでいる途中に解除した人は、届いた応答に入っていても並べない。
    @Test(.requestPurpose(.action)) func unmutedWhileReadingIsNotListed() async throws {
        let gate = Gate()
        let opened = Opened(.mutes, server: Server(listGate: gate))
        defer { opened.session.close() }
        try await waitUntil { gate.waiterCount == 1 }

        _ = try await opened.session.relationships.send(.unmute, to: "12")
        gate.open()

        try await opened.waitUntilLoaded()
        #expect(opened.ids == ["11", "13"])
    }

    // MARK: - リストのメンバー

    /// メンバーは全員を1回で読み、読めたことを伝える。続きは読まない。
    @Test func membersAreReadAtOnce() async throws {
        let gate = Gate()
        let server = Server(listGate: gate)
        let opened = Opened(.listMembers(listID: "9"), server: server)
        defer { opened.session.close() }
        var changes: [Bool] = []
        opened.model.onLoadedChange = { changes.append($0) }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(!opened.model.isLoaded)

        gate.open()
        try await opened.waitUntilLoaded()
        opened.model.approachEnd()
        _ = await opened.model.refresh()

        #expect(opened.model.isLoaded)
        #expect(changes == [true])
        #expect(opened.model.accountIDs == ["11", "12", "13"])
        #expect(server.sent.filter { $0.hasPrefix("GET /api/v1/lists/") } == Array(repeating: "GET /api/v1/lists/9/accounts?limit=0", count: 2))
    }

    /// 足した人は先頭に入れ、外した人の行は閉じる動きで除く。どちらも、サーバーが受け付けてから並びを変える。
    @Test func changingMembersChangesRows() async throws {
        let server = Server()
        let opened = Opened(.listMembers(listID: "9"), server: server)
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()

        opened.model.changeMember(Self.account("20"), adds: true)
        #expect(opened.ids == ["11", "12", "13"])
        try await opened.waitUntilChanged("20")
        #expect(opened.ids == ["20", "11", "12", "13"])
        #expect(opened.display.entriesCalls.last?.animatesRemoval == false)

        opened.model.changeMember(Self.account("12"), adds: false)
        try await opened.waitUntilChanged("12")
        #expect(opened.ids == ["20", "11", "13"])
        #expect(opened.display.entriesCalls.last?.animatesRemoval == true)
        #expect(server.sent.suffix(2) == ["POST /api/v1/lists/9/accounts", "DELETE /api/v1/lists/9/accounts"])
    }

    /// 足せないか外せなければ、並びを変えずに、どちらの失敗かと理由を伝える。トークンが無効と分かったあとも、選択したことが黙って消えないよう伝える。
    @Test(arguments: [true, false], [422, 401])
    func failedMemberChangeKeepsRows(adds: Bool, statusCode: Int) async throws {
        let opened = Opened(.listMembers(listID: "9"), server: Server(changeStatusCode: statusCode))
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()
        var failures: [(ListMembershipModel.Operation, ErrorPresentation)] = []
        opened.model.onMemberFailure = { failures.append(($0, $1)) }

        for count in 1...2 {
            opened.model.changeMember(Self.account(adds ? "20" : "12"), adds: adds)
            try await opened.waitUntilChanged(adds ? "20" : "12")
            #expect(failures.count == count)
        }

        #expect(opened.ids == ["11", "12", "13"])
        #expect(failures.allSatisfy { $0.0 == (adds ? .add : .remove) })
        #expect(failures.allSatisfy { ($0.1.loggedOutAccount != nil) == (statusCode == 401) })
    }

    // MARK: - リアクションした人

    /// サーバーの機能を読んでから、そのサーバーのAPIの形で読む。ほかのリストは、機能を読むのを待たない。
    @Test func reactedPeopleAreReadInServerStyle() async throws {
        let server = Server(isPleroma: true)
        let opened = Opened(.emojiReactionedBy("7", name: "party"), server: server)
        defer { opened.session.close() }
        try await opened.waitUntilLoaded()
        #expect(opened.ids == ["11"])

        let other = Server()
        let mutes = Opened(.mutes, server: other)
        defer { mutes.session.close() }
        try await mutes.waitUntilLoaded()
        #expect(other.sent == ["GET /api/v1/mutes?limit=40"])
    }
}
