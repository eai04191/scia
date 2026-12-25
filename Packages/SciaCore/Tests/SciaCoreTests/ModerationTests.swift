import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// ミュートしたユーザー、ブロックしたユーザー、ブロックしたドメインの読み書き。
@MainActor
@Suite(.requestPurpose(.action))
struct ModerationTests {
    private func client(_ transport: StubTransport) -> MastodonClient {
        MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport)
    }

    private static let relationship = #"{"id":"2","following":true,"showing_reblogs":true,"notifying":false,"followed_by":false,"requested":false,"blocking":false,"blocked_by":false,"muting":false,"muting_notifications":false,"domain_blocking":true,"endorsed":false,"note":""}"#

    // MARK: - 通信

    /// ミュート・ブロック中のアカウント一覧はそれぞれのパスから取得し、次ページを`Link`ヘッダーの`max_id`で読み込む。
    @Test func mutesAndBlocksUseTheirPaths() async throws {
        let transport = StubTransport([
            .json("[]", statusCode: 200, headers: ["Link": #"<https://example.social/api/v1/mutes?max_id=55>; rel="next""#]),
            .json("[]", statusCode: 200),
        ])
        let client = client(transport)

        let mutes = try await client.accounts(in: .mutes, maxID: nil, limit: 40)
        _ = try await client.accounts(in: .blocks, maxID: "55", limit: 40)

        #expect(mutes.nextMaxID == "55")
        let requests = await transport.requests
        #expect(requests.map { $0.url?.path() } == ["/api/v1/mutes", "/api/v1/blocks"])
        #expect(requests[1].url?.query()?.contains("max_id=55") == true)
    }

    /// ブロック中のドメイン一覧は文字列配列で返り、次ページを`Link`ヘッダーで読み込む。追加はPOST、解除はDELETEで、どちらもドメインをフォームパラメータで送信する。
    @Test func domainBlocksReadAddAndRemove() async throws {
        let transport = StubTransport([
            .json(#"["a.example","b.example"]"#, statusCode: 200, headers: ["Link": #"<https://example.social/api/v1/domain_blocks?max_id=16194>; rel="next", <https://example.social/api/v1/domain_blocks?since_id=16337>; rel="prev""#]),
            .json("{}", statusCode: 200),
            .json("{}", statusCode: 200),
        ])
        let client = client(transport)

        let page = try await client.domainBlocks(maxID: nil, limit: 100)
        try await client.blockDomain("c.example")
        try await client.unblockDomain("a.example")

        #expect(page == DomainBlockPage(domains: ["a.example", "b.example"], nextMaxID: "16194"))
        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["GET", "POST", "DELETE"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/domain_blocks", "/api/v1/domain_blocks", "/api/v1/domain_blocks"])
        #expect(requests.dropFirst().map { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } } == ["domain=c.example", "domain=a.example"])
    }

    /// ユーザーメニューからのドメインブロックはAPIレスポンスが空のため、送信後に相手とのRelationshipを再取得して返す。
    @Test func domainBlockFromMenuReadsRelationshipBack() async throws {
        let transport = StubTransport([.json("{}", statusCode: 200), .json("[\(Self.relationship)]", statusCode: 200)])

        let relationship = try await client(transport).send(.blockDomain("remote.example"), to: "2")

        #expect(relationship.domainBlocking)
        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["POST", "GET"])
        #expect(requests.map { $0.url?.path() } == ["/api/v1/domain_blocks", "/api/v1/accounts/relationships"])
    }

    /// ドメインブロックの送信には成功したものの、その後のRelationshipの再取得だけが失敗した場合は、ブロック自体は完了したことが分かるエラーにする。送信失敗と同じエラーにすると、成功したのに失敗と表示されてしまうため。
    @Test func domainBlockAppliedEvenIfRelationshipReloadFails() async throws {
        let transport = StubTransport([.json("{}", statusCode: 200), .json("{}", statusCode: 500)])

        await #expect(throws: RelationChangeAppliedError.self) {
            try await client(transport).send(.blockDomain("remote.example"), to: "2")
        }
        #expect(await transport.requests.first?.httpMethod == "POST")
    }

    // MARK: - 人のリスト

    /// ミュート・ブロックの一覧では、解除したユーザーの行をリストから削除する。他の種類のリストではRelationshipによって行の削除を行わない。
    @Test func accountListsDropUnmutedAndUnblocked() {
        #expect(AccountListKind.mutes.contains(Relationship(id: "2", muting: true)) == true)
        #expect(AccountListKind.mutes.contains(Relationship(id: "2", blocking: true)) == false)
        #expect(AccountListKind.blocks.contains(Relationship(id: "2", blocking: true)) == true)
        #expect(AccountListKind.blocks.contains(Relationship(id: "2", muting: true)) == false)
        #expect(AccountListKind.followers(accountID: "1").contains(Relationship(id: "2")) == nil)
        #expect(AccountListKind.mutes.removalChange == .unmute)
        #expect(AccountListKind.blocks.removalChange == .unblock)
        #expect(AccountListKind.listMembers(listID: "1").removalChange == nil)
    }

    /// Mastodonではドメインをブロックするとそのドメインのユーザーへのフォローも解除されるため、フォロー状態を変える操作として相手のフォロワー数を再取得する。ブロック解除時にはフォローは戻らない。
    @Test func domainBlockChangesFollow() {
        #expect(UserRelationChange.blockDomain("remote.example").changesFollow)
        #expect(!UserRelationChange.unblockDomain("remote.example").changesFollow)
    }

    // MARK: - ブロックしたドメインのモデル

    private final class Server: Sendable {
        let pages: Mutex<[String?: DomainBlockPage]>
        let blocked = Mutex<[String]>([])
        let unblocked = Mutex<[String]>([])
        let fails = Mutex(false)
        /// 読み込みを止めるGate。読み込みごとに差し替えられる。
        let loadGate = Mutex(Gate(isOpen: true))

        init(pages: [String?: DomainBlockPage]) {
            self.pages = Mutex(pages)
        }

        var api: DomainBlocksModel.API {
            DomainBlocksModel.API(
                load: { maxID in
                    try await self.loadGate.withLock { $0 }.wait()
                    if self.fails.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
                    return try #require(self.pages.withLock { $0[maxID] })
                },
                block: { domain in
                    if self.fails.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
                    self.blocked.withLock { $0.append(domain) }
                },
                unblock: { domain in
                    if self.fails.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
                    self.unblocked.withLock { $0.append(domain) }
                }
            )
        }
    }

    /// 次ページの結果は末尾に追加し、重複したドメインは1回だけ並べる。終端に達したらそれ以上読み込まない。
    @Test func loadsPagesUntilEnd() async {
        let server = Server(pages: [
            nil: DomainBlockPage(domains: ["a.example", "b.example"], nextMaxID: "10"),
            "10": DomainBlockPage(domains: ["b.example", "c.example"], nextMaxID: nil),
        ])
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope())

        await model.reload(purpose: .action)?.value
        #expect(model.domains == ["a.example", "b.example"])
        #expect(!model.reachedEnd)
        await model.loadMore(purpose: .display)?.value

        #expect(model.domains == ["a.example", "b.example", "c.example"])
        #expect(model.reachedEnd)
        #expect(model.loadMore(purpose: .display) == nil)
    }

    /// 入力文字列をドメイン形式に正規化して送信し、成功したら先頭に追加する。解除が成功したらリストから削除する。
    @Test func blockNormalizesAndUnblockRemoves() async {
        let server = Server(pages: [nil: DomainBlockPage(domains: ["a.example"], nextMaxID: nil)])
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope())
        await model.reload(purpose: .action)?.value

        var results: [ErrorPresentation?] = []
        await model.block(" https://Remote.Example/@bob ") { results.append($0) }?.value
        await model.unblock("a.example") { results.append($0) }?.value

        #expect(server.blocked.withLock { $0 } == ["remote.example"])
        #expect(server.unblocked.withLock { $0 } == ["a.example"])
        #expect(model.domains == ["remote.example"])
        #expect(results == [nil, nil])
        #expect(model.block("  ") { _ in } == nil)
    }

    /// 送信に失敗した場合はエラー情報を返し、リストは変更しない。
    @Test func failedChangeKeepsList() async {
        let server = Server(pages: [nil: DomainBlockPage(domains: ["a.example"], nextMaxID: nil)])
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope())
        await model.reload(purpose: .action)?.value
        server.fails.withLock { $0 = true }

        var results: [ErrorPresentation?] = []
        await model.block("b.example") { results.append($0) }?.value
        await model.unblock("a.example") { results.append($0) }?.value
        await model.reload(purpose: .action)?.value

        #expect(results.count == 2)
        #expect(results.allSatisfy { $0 != nil })
        #expect(model.domains == ["a.example"])
        #expect(model.loadFailure == nil)
    }

    /// 再読み込みの途中でドメインを追加した場合、それより前に送信された読み込みのレスポンスで、追加したドメインが消えたリストに上書きされないようにする。
    @Test func changeDuringLoadIsNotOverwritten() async throws {
        let server = Server(pages: [nil: DomainBlockPage(domains: ["a.example"], nextMaxID: nil)])
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope())
        await model.reload(purpose: .action)?.value
        let gate = Gate()
        server.loadGate.withLock { $0 = gate }

        let load = model.reload(purpose: .display)
        try await waitUntil { gate.waiterCount == 1 }
        await model.block("b.example") { _ in }?.value
        gate.open()
        await load?.value

        #expect(model.domains == ["b.example", "a.example"])
    }
}

@MainActor
@Suite(.requestPurpose(.action))
struct DomainBlocksRaceTests {
    private final class Server: Sendable {
        let pages: Mutex<[String?: DomainBlockPage]>
        let loadGate = Mutex(Gate(isOpen: true))
        let loads = Mutex(0)

        init(pages: [String?: DomainBlockPage]) {
            self.pages = Mutex(pages)
        }

        var api: DomainBlocksModel.API {
            DomainBlocksModel.API(
                load: { maxID in
                    self.loads.withLock { $0 += 1 }
                    let page = try #require(self.pages.withLock { $0[maxID] })
                    try await self.loadGate.withLock { $0 }.wait()
                    return page
                },
                block: { _ in },
                unblock: { _ in }
            )
        }
    }

    /// 次ページの読み込み中に解除したドメインが、重複を含むページレスポンスによってリストに復活しないようにする。
    @Test func unblockDuringLoadMoreIsKept() async throws {
        let server = Server(pages: [
            nil: DomainBlockPage(domains: ["a.example", "b.example"], nextMaxID: "10"),
            "10": DomainBlockPage(domains: ["b.example", "c.example"], nextMaxID: nil),
        ])
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope())
        await model.reload(purpose: .action)?.value
        let gate = Gate()
        server.loadGate.withLock { $0 = gate }

        let more = model.loadMore(purpose: .display)
        try await waitUntil { gate.waiterCount == 1 }
        await model.unblock("b.example") { _ in }?.value
        gate.open()
        await more?.value

        #expect(model.domains == ["a.example", "c.example"])
    }

    /// 読み込み中に別の画面（ユーザーメニュー）からドメインブロックが変更された場合、進行中のレスポンスを破棄し、完了後に再読み込みする。
    @Test func outsideChangeDuringLoadReloadsAfterward() async throws {
        let server = Server(pages: [nil: DomainBlockPage(domains: ["a.example"], nextMaxID: nil)])
        let relationships = AccountRelationships(api: RelationshipServer().api, tasks: TaskScope())
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope(), relationships: relationships)
        await model.reload(purpose: .action)?.value
        let gate = Gate()
        server.loadGate.withLock { $0 = gate }

        let load = model.reload(purpose: .display)
        try await waitUntil { gate.waiterCount == 1 }
        server.pages.withLock { $0[nil] = DomainBlockPage(domains: ["new.example", "a.example"], nextMaxID: nil) }
        _ = try await relationships.send(.blockDomain("new.example"), to: "2")
        gate.open()
        await load?.value
        try await waitUntil { model.domains == ["new.example", "a.example"] && model.runningTaskCount == 0 }

        #expect(server.loads.withLock { $0 } == 3)
    }

    /// 初回読み込み中に外部で変更された場合でも、そのレスポンスを破棄し、読み込み完了後に再読み込みする。
    @Test func outsideChangeDuringFirstLoadReloadsAfterward() async throws {
        let server = Server(pages: [nil: DomainBlockPage(domains: ["a.example"], nextMaxID: nil)])
        let relationships = AccountRelationships(api: RelationshipServer().api, tasks: TaskScope())
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope(), relationships: relationships)
        let gate = Gate()
        server.loadGate.withLock { $0 = gate }

        let load = model.reload(purpose: .display)
        try await waitUntil { gate.waiterCount == 1 }
        server.pages.withLock { $0[nil] = DomainBlockPage(domains: ["new.example", "a.example"], nextMaxID: nil) }
        _ = try await relationships.send(.blockDomain("new.example"), to: "2")
        gate.open()
        await load?.value
        try await waitUntil { model.domains == ["new.example", "a.example"] && model.runningTaskCount == 0 }

        #expect(server.loads.withLock { $0 } == 2)
    }

    /// この画面で変えたら、そのドメインの人との関係を忘れさせ、出しているプロフィールの分を再読み込みさせる。自分が変えたことで、自分を再読み込みしない。
    @Test(arguments: [true, false])
    func changeForgetsRelationsOnDomain(blocks: Bool) async throws {
        let server = Server(pages: [nil: DomainBlockPage(domains: blocks ? [] : ["remote.example"], nextMaxID: nil)])
        let people = RelationshipServer(Relationship(id: "2", domainBlocking: blocks), Relationship(id: "3"))
        let accts = ["2": "bob@remote.example", "3": "carol@other.example"]
        let relationships = AccountRelationships(api: people.api, tasks: TaskScope()) { accts[$0] }
        relationships.receive(Relationship(id: "2", following: true))
        relationships.receive(Relationship(id: "3", following: true))
        let profile = NSObject()
        var shown: [Relationship] = []
        relationships.addListener(owner: profile, showing: "2") { event in
            if case .updated(let relationship) = event { shown.append(relationship) }
        }
        let model = DomainBlocksModel(api: server.api, tasks: TaskScope(), relationships: relationships)
        await model.reload(purpose: .action)?.value

        if blocks {
            await model.block("remote.example") { _ in }?.value
        } else {
            await model.unblock("remote.example") { _ in }?.value
        }
        try await waitUntil { shown == [Relationship(id: "2", domainBlocking: blocks)] }

        #expect(relationships["3"]?.following == true)
        #expect(people.loads == ["読む 2"])
        #expect(server.loads.withLock { $0 } == 1)
        #expect(model.domains == (blocks ? ["remote.example"] : []))
        withExtendedLifetime(profile) {}
    }
}
