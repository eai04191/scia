import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// ほかの人との関係の変更を送り、開いている画面すべてに伝える手順。決まりはdocs/menus.mdの「ユーザーのメニュー」とdocs/moderation-lists.mdにある。
@MainActor
struct AccountRelationshipsTests {
    /// 届いたことを記録する画面。
    @MainActor
    private final class Screen {
        /// `sendingChanged`が届いた時点の、送っている途中の変更と、キャッシュした関係。
        struct Sending: Equatable {
            let changes: [UserRelationChange]
            let relationship: Relationship?
        }

        private(set) var events: [String] = []
        private(set) var sendings: [Sending] = []
        /// 最後に届いた、相手ごとの関係。
        private(set) var relationships: [String: Relationship] = [:]
        /// 出している人のID。
        var shownIDs: [String]
        private let source: AccountRelationships

        init(_ relationships: AccountRelationships, showing shownIDs: String...) {
            source = relationships
            self.shownIDs = shownIDs
            relationships.addListener(owner: self, showing: { [weak self] in self?.shownIDs ?? [] }) { [weak self] event in
                self?.receive(event)
            }
        }

        private func receive(_ event: AccountRelationships.Event) {
            switch event {
            case .updated(let relationship):
                relationships[relationship.id] = relationship
                events.append("関係 \(relationship.id)")
            case .sendingChanged(let id): sendings.append(Sending(changes: source.changesBeingSent(to: id), relationship: source[id]))
            case .followChanged(let id): events.append("フォロー \(id)")
            case .settled(let relationship, let byUser): events.append("変更後 \(relationship.id) 隠す=\(relationship.hidesStatuses) 操作=\(byUser)")
            case .endorsementsChanged: events.append("紹介")
            case .domainChanged(let domain): events.append("ドメイン \(domain)")
            }
        }
    }

    /// 除くよう伝えられた人を記録する一覧。
    private final class ExcludingList: SessionStatusList {
        private(set) var changes: [String] = []
        func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {}
        func removeStatus(_ id: Status.ID) {}
        func setAccount(_ relationship: Relationship) { changes.append("\(relationship.id) \(relationship.hidesStatuses)") }
    }

    private struct ClosedReason: Error {}

    private func make(
        _ server: RelationshipServer,
        tasks: TaskScope = TaskScope(),
        statuses: SessionStatuses? = nil,
        clock: TestClock = TestClock(),
        accts: [String: String] = [:]
    ) -> AccountRelationships {
        AccountRelationships(api: server.api, tasks: tasks, closedReason: ClosedReason(), statuses: statuses, clock: clock) { accts[$0] }
    }

    // MARK: - 送る順

    /// 応答を待つ間に、別の画面から同じ変更を頼んでも、重ねて送らない。
    @Test(arguments: [UserRelationChange.follow, .unfollow, .mute(nil), .block, .endorse(true), .blockDomain("remote.example")])
    func sameChangeIsSentOnceWhileWaiting(change: UserRelationChange) async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.hold(change, gate)
        let relationships = make(server)

        let first = Task { try await relationships.send(change, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(try await relationships.send(change, to: "2") == .alreadySending)
        gate.open()

        guard case .sent = try await first.value else {
            Issue.record("先に頼んだ変更を送っていません")
            return
        }
        #expect(server.sent.count == 1)
        // 応答が届いたあとは、また送れる。
        guard case .sent = try await relationships.send(change, to: "2") else {
            Issue.record("応答が届いたあとの変更を送っていません")
            return
        }
        #expect(server.sent.count == 2)
    }

    /// 応答を待つ間に頼まれた種類の違う変更は、捨てずに、選ばれた順に1つずつ送る。前の変更に失敗しても、あとの変更は送る。
    @Test(arguments: [false, true])
    func differentChangesAreSentInOrder(firstFails: Bool) async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.hold(.follow, gate)
        if firstFails { server.refuse(.follow) }
        let relationships = make(server)
        let screen = Screen(relationships)

        let follow = Task { try await relationships.send(.follow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        let mute = Task { try await relationships.send(.mute(nil), to: "2") }
        try await waitUntil { relationships.changesBeingSent(to: "2").count >= 2 }
        let block = Task { try await relationships.send(.block, to: "2") }
        try await waitUntil { relationships.changesBeingSent(to: "2").count >= 3 }
        #expect(server.log == ["→follow 2"])
        gate.open()

        let isFollowed = (try? await follow.value) != nil
        #expect(isFollowed == !firstFails)
        _ = try await mute.value
        _ = try await block.value
        #expect(server.sent == ["→follow 2", "→mute(nil) 2", "→block 2"])
        #expect(server.log.last == "←block 2")
        #expect(screen.relationships["2"]?.muting == true)
        #expect(screen.relationships["2"]?.blocking == true)
        #expect(relationships.changesBeingSent(to: "2").isEmpty)
    }

    /// 同じものを続けて変えたら、最後に選んだものと比べる。ミュートの期間を選び直したら、選び直した期間も送る。
    @Test func latestChoiceOfSameKindIsSent() async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.hold(.mute(nil), gate)
        let relationships = make(server)

        let first = Task { try await relationships.send(.mute(nil), to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        let second = Task { try await relationships.send(.mute(.seconds(300)), to: "2") }
        try await waitUntil { relationships.changesBeingSent(to: "2").count >= 2 }
        #expect(try await relationships.send(.mute(.seconds(300)), to: "2") == .alreadySending)
        gate.open()
        _ = try await first.value
        _ = try await second.value

        #expect(server.sent.count == 2)
    }

    /// 違う相手への変更は、待たずに送る。
    @Test func otherPeopleDoNotWait() async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.hold(.follow, gate)
        let relationships = make(server)

        let first = Task { try await relationships.send(.follow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        _ = try await relationships.send(.mute(nil), to: "3")
        #expect(server.log == ["→follow 2", "→mute(nil) 3", "←mute(nil) 3"])
        gate.open()
        _ = try await first.value
    }

    /// 送り始めたことと送り終えたことを、どの画面にも伝える。前の変更の応答を待つ変更は、頼まれたときに伝える。重ねて送らなかった分は伝えない。
    /// 送り終えたと伝えるときは、途中の変更から外れていて、変わったあとの関係が入っている。
    @Test func tellsStartAndEndOfSending() async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.hold(.follow, gate)
        let relationships = make(server)
        let screen = Screen(relationships)

        let follow = Task { try await relationships.send(.follow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        let mute = Task { try await relationships.send(.mute(nil), to: "2") }
        try await waitUntil { relationships.changesBeingSent(to: "2").count >= 2 }
        #expect(try await relationships.send(.mute(nil), to: "2") == .alreadySending)
        gate.open()
        _ = try await follow.value
        _ = try await mute.value

        #expect(screen.sendings == [
            Screen.Sending(changes: [.follow], relationship: nil),
            Screen.Sending(changes: [.follow, .mute(nil)], relationship: nil),
            Screen.Sending(changes: [.mute(nil)], relationship: Relationship(id: "2", following: true)),
            Screen.Sending(changes: [], relationship: Relationship(id: "2", following: true, muting: true, mutingNotifications: true)),
        ])
    }

    /// 閉じたら、待っている変更は送らない。閉じたあとに頼んだ変更も送らず、どちらも閉じた理由の失敗になる。
    @Test func closedScopeSendsNothingMore() async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.hold(.follow, gate)
        let tasks = TaskScope()
        let relationships = make(server, tasks: tasks)

        let follow = Task { try await relationships.send(.follow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        let block = Task { try await relationships.send(.block, to: "2") }
        try await waitUntil { relationships.changesBeingSent(to: "2").count >= 2 }
        tasks.close()

        await #expect(throws: ClosedReason.self) { _ = try await follow.value }
        await #expect(throws: ClosedReason.self) { _ = try await block.value }
        await #expect(throws: ClosedReason.self) { _ = try await relationships.send(.mute(nil), to: "3") }
        #expect(server.sent == ["→follow 2"])
    }

    /// 頼まれてから送り始めるまでの間に閉じても、送っている途中の変更は残らない。
    @Test func closingLeavesNoChangeBeingSent() async throws {
        let server = RelationshipServer()
        let tasks = TaskScope()
        let relationships = make(server, tasks: tasks)
        let screen = NSObject()
        relationships.addListener(owner: screen) { event in
            if case .sendingChanged = event { tasks.close() }
        }

        await #expect(throws: ClosedReason.self) { _ = try await relationships.send(.follow, to: "2") }

        #expect(server.sent.isEmpty)
        #expect(relationships.changesBeingSent(to: "2").isEmpty)
        withExtendedLifetime(screen) {}
    }

    // MARK: - 再読み込みと変更の前後

    /// 変える前に作られた再読み込みの応答が、変えたあとに届いても、前の関係に戻さない。
    @Test func lateReloadDoesNotUndoChange() async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.holdLoads(gate)
        let relationships = make(server)
        let screen = Screen(relationships)

        let loading = Task { await relationships.load(["2"], purpose: .action) }
        try await waitUntil { gate.waiterCount == 1 }
        _ = try await relationships.send(.follow, to: "2")
        gate.open()
        let loaded = await loading.value

        #expect(loaded.relationships["2"]?.following == true)
        #expect(relationships["2"]?.following == true)
        #expect(screen.relationships["2"]?.following == true)
    }

    /// 変更の応答を待つ間に、メニューを開いたときの再読み込みが届いても、あとから届いた変更の応答を捨てない。
    @Test func reloadWhileSendingDoesNotDropResponse() async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.hold(.follow, gate)
        let relationships = make(server)
        let screen = Screen(relationships)

        let follow = Task { try await relationships.send(.follow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        // サーバーが変える前に作った応答。
        server.relate(Relationship(id: "2"))
        _ = await relationships.load(["2"], purpose: .action)
        #expect(screen.relationships["2"]?.following == false)
        gate.open()
        _ = try await follow.value

        #expect(relationships["2"]?.following == true)
        #expect(screen.relationships["2"]?.following == true)
    }

    /// 前に始めた読み込みの応答が遅れていても、あとから開いた画面は自分の読み込みで関係を出せる。
    /// 遅れて届いた応答は、あとから始めた読み込みより前の関係なので使わない。
    @Test func laterLoadNeitherWaitsForNorLosesToSlowOne() async throws {
        let server = RelationshipServer()
        let gate = Gate()
        server.holdLoads(gate)
        let relationships = make(server)
        let screen = Screen(relationships)
        let slow = Task { await relationships.load(["2"], purpose: .action) }
        try await waitUntil { gate.waiterCount == 1 }

        server.holdLoads(nil)
        // ほかの端末でフォローした。
        server.relate(Relationship(id: "2", following: true))
        let later = await relationships.load(["2"], purpose: .action)
        #expect(later.relationships["2"]?.following == true)

        gate.open()
        #expect(await slow.value.relationships["2"]?.following == true)
        #expect(relationships["2"]?.following == true)
        #expect(screen.relationships["2"]?.following == true)
    }

    // MARK: - まとめて読む

    /// 何人分でも1回で読み、サーバーが返さなかった人が分かる。待つために1人ずつ求めないので、返らなかった人の分のリクエストは増えない。
    @Test func loadsEveryoneAtOnceAndReportsMissing() async throws {
        let server = RelationshipServer()
        server.relate(Relationship(id: "1", following: true))
        server.hide("3")
        let relationships = make(server)

        let loaded = await relationships.load(["1", "2", "3"], purpose: .action)

        #expect(loaded.relationships.keys.sorted() == ["1", "2"])
        #expect(loaded.relationships["1"]?.following == true)
        #expect(loaded.missing == ["3"])
        #expect(loaded.failures.isEmpty)
        #expect(server.loads == ["読む 1,2,3"])
    }

    /// 読めなかったら、求めた人それぞれの理由を返し、キャッシュした関係は残す。
    @Test func loadReportsFailures() async throws {
        let server = RelationshipServer()
        let relationships = make(server)
        relationships.receive(Relationship(id: "1", following: true))
        server.failLoads()

        let loaded = await relationships.load(["1", "2"], purpose: .action)

        #expect(loaded.failures.keys.sorted() == ["1", "2"])
        #expect(loaded.relationships.isEmpty)
        #expect(relationships["1"]?.following == true)
        await #expect(throws: RelationshipServer.Failure.self) {
            try await RequestPurpose.$current.withValue(.action) { try await relationships.reloadRelationship(of: "1") }
        }
    }

    /// 閉じたあとは読まずに、読めなかったものとして返す。
    @Test func loadAfterCloseFails() async throws {
        let server = RelationshipServer()
        let tasks = TaskScope()
        let relationships = make(server, tasks: tasks)
        tasks.close()

        let loaded = await relationships.load(["1"], purpose: .action)

        #expect(loaded.failures.keys.sorted() == ["1"])
        #expect(server.log.isEmpty)
    }

    // MARK: - 伝えること

    /// 変えたものごとに、画面が再読み込みするものを伝える。紹介は、サーバーがフォローと一緒に外す変更でも伝える。
    @Test(arguments: [
        (UserRelationChange.follow, ["関係 2", "フォロー 2", "変更後 2 隠す=false 操作=true"]),
        (.unfollow, ["関係 2", "フォロー 2", "変更後 2 隠す=false 操作=true", "紹介"]),
        (.cancelFollowRequest, ["関係 2", "フォロー 2", "変更後 2 隠す=false 操作=true"]),
        (.showReblogs(false), ["関係 2", "変更後 2 隠す=false 操作=true"]),
        (.notify(true), ["関係 2", "変更後 2 隠す=false 操作=true"]),
        (.endorse(true), ["関係 2", "変更後 2 隠す=false 操作=true", "紹介"]),
        (.endorse(false), ["関係 2", "変更後 2 隠す=false 操作=true", "紹介"]),
        (.mute(nil), ["関係 2", "変更後 2 隠す=true 操作=true"]),
        (.unmute, ["関係 2", "変更後 2 隠す=false 操作=true"]),
        (.block, ["関係 2", "フォロー 2", "変更後 2 隠す=true 操作=true", "紹介"]),
        (.unblock, ["関係 2", "変更後 2 隠す=false 操作=true"]),
        (.blockDomain("remote.example"), ["ドメイン remote.example", "関係 2", "フォロー 2", "変更後 2 隠す=false 操作=true", "紹介"]),
        (.unblockDomain("remote.example"), ["ドメイン remote.example", "関係 2", "フォロー 2", "変更後 2 隠す=false 操作=true"]),
    ])
    func tellsWhatToReload(change: UserRelationChange, expected: [String]) async throws {
        let relationships = make(RelationshipServer())
        let screens = [Screen(relationships), Screen(relationships, showing: "2")]

        _ = try await relationships.send(change, to: "2")

        #expect(screens.map(\.events) == [expected, expected])
    }

    /// 紹介していないと分かっている相手のフォローを外したときは、紹介が変わったことを伝えない。紹介していたか、関係をまだ読んでいなければ伝える。
    @Test(arguments: [(false, false), (true, true), (nil, true)] as [(Bool?, Bool)])
    func unfollowTellsEndorsementsUnlessKnownNotEndorsed(wasEndorsed: Bool?, tells: Bool) async throws {
        let relationships = make(RelationshipServer())
        if let wasEndorsed {
            relationships.receive(Relationship(id: "2", following: true, endorsed: wasEndorsed))
        }
        let screen = Screen(relationships)

        _ = try await relationships.send(.unfollow, to: "2")

        #expect(screen.events.contains("紹介") == tells)
    }

    /// 応答を待つ間に関係を再読み込みし、サーバーがもう紹介を消していたことが先に分かっても、紹介が変わったことを伝える。
    @Test func unfollowTellsEndorsementsWhenReloadedWhileWaiting() async throws {
        let server = RelationshipServer(Relationship(id: "2", following: true, endorsed: true))
        let gate = Gate()
        server.hold(.unfollow, gate)
        let relationships = make(server)
        _ = await relationships.load(["2"], purpose: .action)
        let screen = Screen(relationships)

        let unfollow = Task { try await relationships.send(.unfollow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        _ = await relationships.load(["2"], purpose: .action)
        #expect(relationships["2"]?.endorsed == false)
        gate.open()
        _ = try await unfollow.value

        #expect(screen.events.contains("紹介"))
    }

    /// 失敗した変更は、送り終えたことだけを伝える。関係は変わっていないので、ほかには何も伝えない。
    @Test func failureTellsOnlyEndOfSending() async throws {
        let server = RelationshipServer()
        server.refuse(.block)
        let statuses = SessionStatuses()
        let list = ExcludingList()
        statuses.register(list)
        let relationships = make(server, statuses: statuses)
        let screen = Screen(relationships)

        await #expect(throws: RelationshipServer.Failure.self) { _ = try await relationships.send(.block, to: "2") }

        #expect(screen.sendings == [Screen.Sending(changes: [.block], relationship: nil), Screen.Sending(changes: [], relationship: nil)])
        #expect(screen.events.isEmpty)
        #expect(list.changes.isEmpty)
        #expect(relationships["2"] == nil)
    }

    /// 直接送った変更の応答も、開いている画面に伝える。フォローを変えたときだけ、フォロワー数を再読み込みさせる。
    @Test(arguments: [false, true])
    func receivedRelationshipReachesScreens(changesFollow: Bool) {
        let relationships = make(RelationshipServer())
        let screen = Screen(relationships)

        relationships.receive(Relationship(id: "2", following: true, note: "メモ"), changesFollow: changesFollow)

        #expect(relationships["2"]?.note == "メモ")
        #expect(screen.events == (changesFollow ? ["関係 2", "フォロー 2"] : ["関係 2"]))
    }

    /// 受け取る側はいくつあっても全部に届き、1つがなくなっても、残りに届く。
    @Test func everyListenerReceivesUntilReleased() {
        let relationships = make(RelationshipServer())
        let remaining = Screen(relationships)
        var released: Screen? = Screen(relationships)

        relationships.receive(Relationship(id: "2"))
        #expect(released?.events == ["関係 2"])
        released = nil
        relationships.receive(Relationship(id: "3"))

        #expect(remaining.events == ["関係 2", "関係 3"])
    }

    // MARK: - ミュートとブロック

    /// ミュートかブロックをした人を、どの一覧にも伝え、引用元のカードも隠す。解除したら戻す。
    @Test func hidingReachesListsAndQuotes() async throws {
        let statuses = SessionStatuses()
        let lists = [ExcludingList(), ExcludingList()]
        lists.forEach(statuses.register)
        var quoteChanges: [QuoteSourceChange] = []
        statuses.onQuoteSourcesChange = { _, change in quoteChanges.append(change) }
        let relationships = make(RelationshipServer(), statuses: statuses)

        _ = try await relationships.send(.mute(nil), to: "2")
        _ = try await relationships.send(.block, to: "2")
        _ = try await relationships.send(.unmute, to: "2")
        _ = try await relationships.send(.unblock, to: "2")

        #expect(lists.map(\.changes) == Array(repeating: ["2 true", "2 true", "2 true", "2 false"], count: 2))
        // ミュートからブロックに変わったときと、両方を解除したときに変わる。ブロックしたままミュートだけを解除しても、出し方は変わらない。
        #expect(quoteChanges == Array(repeating: .account("2"), count: 3))
    }

    /// ドメインのブロックでは、一覧から除かない。
    @Test func domainBlockDoesNotHide() async throws {
        let statuses = SessionStatuses()
        let list = ExcludingList()
        statuses.register(list)
        let relationships = make(RelationshipServer(), statuses: statuses)

        _ = try await relationships.send(.blockDomain("remote.example"), to: "2")

        #expect(list.changes.isEmpty)
    }

    /// 期間を決めたミュートは、期限から1分おいて関係を再読み込みし、明けていれば一覧にまた足して、画面に伝える。使う人の操作の結果ではないことも伝える。
    /// 別の端末で期間を延ばしていれば、除いたままにする。
    @Test(arguments: [true, false])
    func mutedPersonReturnsAfterMuteExpires(hasExpired: Bool) async throws {
        let server = RelationshipServer()
        let clock = TestClock()
        let statuses = SessionStatuses()
        let list = ExcludingList()
        statuses.register(list)
        let relationships = make(server, statuses: statuses, clock: clock)
        let screen = Screen(relationships)
        _ = try await relationships.send(.mute(.seconds(300)), to: "2")
        if hasExpired { server.relate(Relationship(id: "2")) }

        try await clock.advance(afterSleeping: .seconds(360))
        try await waitUntil { screen.events.count >= (hasExpired ? 4 : 3) }

        #expect(server.loads == ["読む 2"])
        #expect(relationships["2"]?.muting == !hasExpired)
        #expect(list.changes == (hasExpired ? ["2 true", "2 false"] : ["2 true"]))
        #expect(screen.events == ["関係 2", "変更後 2 隠す=true 操作=true", "関係 2"] + (hasExpired ? ["変更後 2 隠す=false 操作=false"] : []))
    }

    /// 解除するか、期間を決めずにミュートし直したら、前の期限はもう待たない。
    @Test(arguments: [UserRelationChange.unmute, .mute(nil)])
    func laterChangeStopsWaitingForExpiry(change: UserRelationChange) async throws {
        let clock = TestClock()
        let relationships = make(RelationshipServer(), statuses: SessionStatuses(), clock: clock)
        _ = try await relationships.send(.mute(.seconds(300)), to: "2")
        try await waitUntil { clock.sleeperCount(remaining: .seconds(360)) >= 1 }

        _ = try await relationships.send(change, to: "2")
        try await waitUntil { clock.sleeperCount == 0 }
    }

    /// 期間を選び直したら、前の期限では再読み込みしない。
    @Test func mutingAgainReplacesExpiry() async throws {
        let server = RelationshipServer()
        let clock = TestClock()
        let relationships = make(server, statuses: SessionStatuses(), clock: clock)
        _ = try await relationships.send(.mute(.seconds(300)), to: "2")
        try await waitUntil { clock.sleeperCount(remaining: .seconds(360)) >= 1 }
        _ = try await relationships.send(.mute(.seconds(3_600)), to: "2")

        try await clock.advance(afterSleeping: .seconds(3_660))
        try await waitUntil { !server.loads.isEmpty }

        #expect(server.loads == ["読む 2"])
    }

    /// 「別のアカウントで」では、今のアカウントの一覧を変えないので、期限を待たない。
    @Test func muteWithoutListsDoesNotWaitForExpiry() async throws {
        let server = RelationshipServer()
        let tasks = TaskScope()
        let relationships = make(server, tasks: tasks)

        _ = try await relationships.send(.mute(.seconds(300)), to: "2")

        #expect(tasks.runningCount == 0)
    }

    // MARK: - ドメインのブロック

    /// ドメインのブロックをどこで変えたか。
    enum DomainOrigin: CaseIterable, Sendable {
        /// ユーザーのメニュー。相手は、そのドメインの2番の人。
        case menu
        /// ユーザーのメニューで変えたが、そのあとの関係の読み込みに失敗した。
        case menuWithoutReadingBack
        /// 「ブロックしたドメイン」の画面。
        case screen
    }

    /// ドメインをブロックしたら、そのドメインの人の関係を忘れ、画面に出している人の分は、まとめて1回で再読み込みして伝える。
    /// ブロックでは紹介が消えるので、関係を読めなくても伝える。ほかのドメインの人と、出していない人は、再読み込みしない。
    @Test(arguments: DomainOrigin.allCases)
    func domainBlockReloadsShownPeople(origin: DomainOrigin) async throws {
        let server = RelationshipServer()
        let accts = ["2": "bob@remote.example", "3": "carol@remote.example", "4": "dave@remote.example", "5": "erin@other.example", "6": "frank"]
        let relationships = make(server, accts: accts)
        for id in accts.keys {
            relationships.receive(Relationship(id: id, following: true))
        }
        let shown = Dictionary(uniqueKeysWithValues: ["2", "3", "4", "5", "6"].filter { $0 != "4" }.map { ($0, Screen(relationships, showing: $0)) })
        let bystander = Screen(relationships)

        switch origin {
        case .menu:
            #expect(try await relationships.send(.blockDomain("remote.example"), to: "2") == .sent(Relationship(id: "2", domainBlocking: true)))
        case .menuWithoutReadingBack:
            server.failReadingBack()
            #expect(try await relationships.send(.blockDomain("remote.example"), to: "2") == .sent(nil))
        case .screen:
            relationships.domainDidChange("remote.example", blocks: true)
        }
        #expect(relationships["4"] == nil)
        let expectedLoad = switch origin {
        case .menu: "読む 3"
        case .menuWithoutReadingBack: "読む 3,2"
        case .screen: "読む 2,3"
        }
        try await waitUntil { relationships["2"] != nil && relationships["3"] != nil }

        #expect(server.loads.map { $0.dropFirst(3).split(separator: ",").sorted() } == [expectedLoad.dropFirst(3).split(separator: ",").sorted()])
        #expect(shown["2"]?.events.filter { $0 == "フォロー 2" }.count == 1)
        #expect(shown["3"]?.events.filter { $0 == "フォロー 3" }.count == 1)
        #expect(bystander.events.filter { $0.hasPrefix("フォロー") }.sorted() == ["フォロー 2", "フォロー 3"])
        #expect(bystander.events.filter { $0 == "紹介" }.count == 1)
        #expect(bystander.events.contains("ドメイン remote.example") == (origin != .screen))
        #expect(relationships["5"]?.following == true)
        #expect(relationships["6"]?.following == true)
    }

    /// 人のリストのように何人も出している画面には、ドメインのブロックを変えた時点で出している全員の分を、まとめて1回で再読み込みして伝える。受け取り始めたあとに、続きを読んで増えた人も入る。
    @Test func domainBlockReloadsEveryoneOnScreen() async throws {
        let server = RelationshipServer()
        let relationships = make(server, accts: ["2": "bob@remote.example", "3": "carol@remote.example", "4": "dave@remote.example", "5": "erin@other.example"])
        let list = Screen(relationships, showing: "2", "5")
        list.shownIDs.append("3")

        relationships.domainDidChange("remote.example", blocks: true)
        try await waitUntil { list.relationships.count >= 2 }

        #expect(list.relationships.keys.sorted() == ["2", "3"])
        #expect(server.loads == ["読む 2,3"])
    }

    /// 解除したときは、紹介は変わらない。
    @Test func domainUnblockKeepsEndorsements() {
        let relationships = make(RelationshipServer())
        let screen = Screen(relationships)

        relationships.domainDidChange("remote.example", blocks: false)

        #expect(screen.events.isEmpty)
    }
}
