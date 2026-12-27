import Foundation
import Synchronization
import SciaTesting
import Testing
@testable import SciaCore

@Suite(.requestPurpose(.action))
@MainActor
struct ProfileStoreTests {
    /// 呼ばれた絞り込みを記録する。
    private actor Calls {
        var filters: [AccountStatusFilter] = []

        func record(_ filter: AccountStatusFilter) { filters.append(filter) }
    }

    private struct Failure: Error {}

    /// サーバーで固定されている投稿。固定したあとに再読み込みする応答を変えるのに使う。
    private actor PinnedOnServer {
        var statuses: [Status] = []
        func set(_ statuses: [Status]) { self.statuses = statuses }
    }

    private func account(locked: Bool = false, statusesCount: Int = 0) throws -> Account {
        let avatar = try #require(URL(string: "https://example.social/avatars/bob.png"))
        return Account(
            id: "2",
            username: "bob",
            acct: "bob@remote.example",
            displayName: "Bob",
            avatar: avatar,
            locked: locked,
            statusesCount: statusesCount
        )
    }

    private func pinnedStatus() throws -> Status {
        Status(id: "10", createdAt: Date(timeIntervalSince1970: 0), account: try account(), content: "<p>固定</p>", spoilerText: "", url: nil)
    }

    private func makeAPI(
        calls: Calls = Calls(),
        account: Account,
        failsAccount: Bool = false,
        failsPinned: Bool = false,
        pinned: [Status] = []
    ) -> ProfileStore.API {
        ProfileStore.API(
            account: { _ in
                if failsAccount { throw Failure() }
                return account
            },
            statuses: { _, filter, _ in
                await calls.record(filter)
                if failsPinned, filter.pinned { throw Failure() }
                return TimelinePage(statuses: filter.pinned ? pinned : [], isRegenerating: false)
            }
        )
    }

    /// `server`に送る、自分とほかの人との関係。
    private func relationships(_ server: RelationshipServer = RelationshipServer()) -> AccountRelationships {
        AccountRelationships(api: server.api, tasks: TaskScope())
    }

    @Test func showsKnownAccountBeforeLoading() throws {
        let known = try account()
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: makeAPI(account: known))

        #expect(store.account == known)
        #expect(store.followState == .unknown)
    }

    /// 引っ越したアカウントは、フォローもリクエストもしていなければ、関係を読む前からボタンを出さず、フォローも送らない。
    /// フォロー中とリクエスト中は、外せるようにボタンを出す。
    @Test func movedAccountHidesFollowUnlessFollowing() async throws {
        let target = try account()
        let moved = Account(id: "2", username: "bob", acct: "bob@old.example", displayName: "Bob", avatar: target.avatar, moved: Account(id: "3", username: "bob", acct: "bob@new.example", displayName: "Bob", avatar: target.avatar))
        let server = RelationshipServer()
        let relationships = relationships(server)
        let store = ProfileStore(account: moved, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: moved))
        #expect(store.followState == .moved)
        #expect(store.followState.buttonTitle == nil)

        _ = await store.loadProfile()
        #expect(store.followState == .moved)
        #expect(try await store.toggleFollow() == false)
        #expect(server.sent.isEmpty)

        relationships.receive(Relationship(id: "2", following: true))
        #expect(store.followState == .following)
        relationships.receive(Relationship(id: "2", requested: true))
        #expect(store.followState == .requested)
    }

    @Test func editedAccountReplacesOnlySameAccount() throws {
        let known = try account()
        let store = ProfileStore(account: known, myAccountID: "2", postsFilter: .standard, relationships: relationships(), api: makeAPI(account: known))
        let edited = Account(id: "2", username: "bob", acct: "bob", displayName: "編集したBob", avatar: known.avatar)
        let other = Account(id: "3", username: "carol", acct: "carol", displayName: "Carol", avatar: known.avatar)

        store.apply(edited: other)
        #expect(store.account == known)

        store.apply(edited: edited)
        #expect(store.account == edited)
    }

    @Test func loadProfileReplacesAccountRelationshipAndPinned() async throws {
        let fresh = try account(statusesCount: 42)
        let pinned = try pinnedStatus()
        let store = ProfileStore(
            account: try account(),
            myAccountID: "1",
            postsFilter: .standard,
            relationships: relationships(RelationshipServer(Relationship(id: "2", following: true))),
            api: makeAPI(account: fresh, pinned: [pinned])
        )

        let failures = await store.loadProfile()

        #expect(failures.isEmpty)
        #expect(store.account.statusesCount == 42)
        #expect(store.followState == .following)
        #expect(store.pinned == [pinned])
    }

    /// 自分のプロフィールでも関係を読み、自分に書いたメモを出せるようにする。フォローのボタンは出さないまま。メモを書いたあとの関係も反映する。
    @Test func myselfLoadsRelationshipForNote() async throws {
        let known = try account()
        let relationships = relationships(RelationshipServer(Relationship(id: "2", note: "TODO")))
        let store = ProfileStore(account: known, myAccountID: "2", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))

        let failures = await store.loadProfile()

        #expect(failures.isEmpty)
        #expect(store.followState == .myself)
        #expect(store.relationship?.note == "TODO")
        #expect(relationships[known.id]?.note == "TODO")

        relationships.receive(Relationship(id: "2", note: "済んだ"))
        #expect(store.relationship?.note == "済んだ")
        #expect(store.followState == .myself)
    }

    /// 同じ相手を開き直したら、読み込む前から前に読んだ関係で始める。読んだら新しい関係で置き換える。
    @Test func reopenedProfileStartsFromCachedRelationship() async throws {
        let known = try account()
        let server = RelationshipServer(Relationship(id: "2", following: true, followedBy: true))
        let relationships = relationships(server)
        let first = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))
        _ = await first.loadProfile()
        server.relate(Relationship(id: "2"))

        let reopened = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))
        #expect(reopened.followState == .following)
        #expect(reopened.relationship?.followedBy == true)

        _ = await reopened.loadProfile()
        #expect(reopened.followState == .notFollowing(locked: false))
        #expect(relationships[known.id] == Relationship(id: "2"))
    }

    /// フォローを変えたら、開き直したときも変えたあとの関係で始める。
    @Test func followChangeIsCachedForReopening() async throws {
        let known = try account()
        let relationships = relationships()
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))
        _ = await store.loadProfile()

        try await store.toggleFollow()

        #expect(relationships[known.id]?.following == true)
    }

    /// 読み込みのアカウントの応答を止め、再読み込みのアカウントの応答はすぐ返すAPI。止めた方は、届いた時点で古い。
    private func makeAPIWithGatedFirstAccount(old: Account, new: Account, gate: Gate) -> ProfileStore.API {
        let calls = Mutex(0)
        return ProfileStore.API(
            account: { _ in
                let call = calls.withLock { calls in
                    defer { calls += 1 }
                    return calls
                }
                guard call == 0 else { return new }
                await gate.enter()
                return old
            },
            statuses: { _, _, _ in TimelinePage(statuses: [], isRegenerating: false) }
        )
    }

    /// フォローしたあとの再読み込みのように、あとから頼んだアカウントの再読み込みが先に届いたら、前に頼んだ読み込みの応答が後から届いても、古い数で戻さない。
    @Test func accountRequestedEarlierDoesNotOverwriteLaterReload() async throws {
        let old = try account(statusesCount: 1)
        let new = try account(statusesCount: 2)
        let gate = Gate()
        let store = ProfileStore(account: old, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: makeAPIWithGatedFirstAccount(old: old, new: new, gate: gate))

        let load = Task { await store.loadProfile() }
        try await waitUntil { await gate.isEntered }
        _ = await store.loadProfile([.account])
        #expect(store.account.statusesCount == 2)
        await gate.open()
        _ = await load.value

        #expect(store.account.statusesCount == 2)
    }

    /// 編集して保存したプロフィールは、保存する前に頼んだ読み込みの応答が後から届いても、編集する前に戻さない。
    @Test func editedAccountWinsOverEarlierLoad() async throws {
        let old = try account(statusesCount: 1)
        let edited = try account(statusesCount: 3)
        let gate = Gate()
        let store = ProfileStore(account: old, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: makeAPIWithGatedFirstAccount(old: old, new: old, gate: gate))

        let load = Task { await store.loadProfile() }
        try await waitUntil { await gate.isEntered }
        store.apply(edited: edited)
        await gate.open()
        _ = await load.value

        #expect(store.account.statusesCount == 3)
    }

    /// 応答を、開けるまで止める。
    private actor Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var isEntered = false

        func enter() async {
            isEntered = true
            await withCheckedContinuation { continuation = $0 }
        }

        func open() {
            continuation?.resume()
            continuation = nil
        }
    }

    /// 前に読んだ関係から始めると、再読み込みが終わる前にフォローを送れる。フォローより前に頼んだ再読み込みの応答が後から届いても、フォローの結果を古い関係で戻さない。
    @Test func relationshipRequestedBeforeFollowDoesNotOverwriteFollowResult() async throws {
        let known = try account()
        let server = RelationshipServer()
        let gate = SciaTesting.Gate()
        server.holdLoads(gate)
        let relationships = relationships(server)
        relationships.receive(Relationship(id: "2"))
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))

        let load = Task { await store.loadProfile() }
        try await waitUntil { gate.waiterCount == 1 }
        try await store.toggleFollow()
        gate.open()
        _ = await load.value

        #expect(store.followState == .following)
        #expect(relationships[known.id]?.following == true)
    }

    /// ユーザーのメニューで変えた関係を出し、変える前に頼んだ関係の読み込みが後から届いても戻さない。
    @Test func menuChangeWinsOverEarlierLoad() async throws {
        let known = try account()
        let server = RelationshipServer()
        let gate = SciaTesting.Gate()
        server.holdLoads(gate)
        let relationships = relationships(server)
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))

        let load = Task { await store.loadProfile() }
        try await waitUntil { gate.waiterCount == 1 }
        _ = try await relationships.send(.block, to: "2")
        gate.open()
        _ = await load.value

        #expect(store.followState == .blocked)
        #expect(relationships[known.id]?.blocking == true)
    }

    /// フォローのボタンの応答を待つ間に、ユーザーのメニューでブロックを選択したら、フォローの応答が届いてからブロックを送り、ブロックした状態で終わる。
    @Test func menuChangeIsSentAfterFollowResponse() async throws {
        let known = try account()
        let server = RelationshipServer()
        let gate = SciaTesting.Gate()
        server.hold(.follow, gate)
        let relationships = relationships(server)
        relationships.receive(Relationship(id: "2"))
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))

        let follow = Task { try await store.toggleFollow() }
        try await waitUntil { gate.waiterCount == 1 }
        let block = Task { try await relationships.send(.block, to: "2") }
        try await waitUntil { relationships.changesBeingSent(to: "2").count >= 2 }
        #expect(server.sent == ["→follow 2"])
        gate.open()
        #expect(try await follow.value)
        _ = try await block.value

        #expect(server.sent == ["→follow 2", "→block 2"])
        #expect(store.followState == .blocked)
    }

    /// 同じ人のプロフィールを2つ開いているとき、片方のボタンで変えた関係が、もう片方にも出る。
    @Test func followReachesOtherOpenProfile() async throws {
        let known = try account()
        let relationships = relationships()
        let stores = [1, 2].map { _ in ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known)) }
        for store in stores {
            _ = await store.loadProfile()
        }

        try await stores[0].toggleFollow()
        #expect(stores.map(\.followState) == [.following, .following])

        try await stores[1].toggleFollow()
        #expect(stores.map(\.followState) == [.notFollowing(locked: false), .notFollowing(locked: false)])
    }

    /// ユーザーのメニューから同じ変更を送っている途中にボタンを選択したら、重ねて送らずに、その応答が届くまで、フォローを変えている途中にする。選択するまでは、途中にしない。
    /// メニューの変更に失敗したら、選択する前に戻り、ボタンからは失敗を伝えない。理由は、メニューの側が1回だけ伝える。
    @Test(arguments: [false, true])
    func buttonWaitsForSameChangeFromMenu(menuFails: Bool) async throws {
        let known = try account()
        let server = RelationshipServer()
        let gate = SciaTesting.Gate()
        server.hold(.follow, gate)
        if menuFails { server.refuse(.follow) }
        let relationships = relationships(server)
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))
        _ = await store.loadProfile()

        let menu = Task { try await relationships.send(.follow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(!store.isChangingFollow)
        let button = Task { try await store.toggleFollow() }
        try await waitUntil { store.isChangingFollow }
        gate.open()
        let isSent = (try? await menu.value) != nil
        #expect(isSent == !menuFails)
        #expect(try await button.value == false)

        #expect(server.sent == ["→follow 2"])
        #expect(!store.isChangingFollow)
        #expect(store.followState == (menuFails ? .notFollowing(locked: false) : .following))
    }

    /// メニューを開いたときの再読み込みで分かった関係も、開いているプロフィールに出る。同じ関係が届いただけなら、画面を更新しない。
    @Test func menuReloadReachesOpenProfile() async throws {
        let known = try account()
        let server = RelationshipServer(Relationship(id: "2", following: true))
        let relationships = relationships(server)
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))
        _ = await store.loadProfile()
        let updates = Mutex(0)
        withObservationTracking { _ = store.followState } onChange: { updates.withLock { $0 += 1 } }

        _ = await relationships.load(["2"], purpose: .action)
        #expect(updates.withLock { $0 } == 0)

        // Webで外した。
        server.relate(Relationship(id: "2"))
        _ = await relationships.load(["2"], purpose: .action)
        #expect(store.followState == .notFollowing(locked: false))
        #expect(updates.withLock { $0 } == 1)
    }

    /// ドメインのブロックで関係を忘れても、再読み込みできるまで、前のボタンを出し続ける。
    @Test func domainBlockKeepsButtonUntilReloaded() async throws {
        let known = try account()
        let server = RelationshipServer(Relationship(id: "2", following: true))
        let relationships = AccountRelationships(api: server.api, tasks: TaskScope()) { _ in "bob@remote.example" }
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))
        _ = await store.loadProfile()

        relationships.domainDidChange("remote.example", blocks: true)

        #expect(relationships["2"] == nil)
        #expect(store.followState == .following)
    }

    /// サーバーが関係を返さなくなったら、前の関係を残さない。関係は分からないままなので、次に読めなかったら、読めなかったことを示す。
    @Test func missingRelationshipClearsPreviousOne() async throws {
        let known = try account()
        let server = RelationshipServer(Relationship(id: "2", following: true))
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(server), api: makeAPI(account: known))
        _ = await store.loadProfile()
        #expect(store.followState == .following)
        server.hide("2")

        #expect(await store.reloadRelationship() == nil)

        #expect(store.followState == .unknown)

        server.failLoads()
        _ = await store.reloadRelationship()
        #expect(store.followState == .loadFailed)
    }

    /// 再読み込みに失敗しても、前に読んだ関係があれば、読めなかった表示にせずそのまま出す。
    @Test func cachedRelationshipStaysWhenReloadFails() async throws {
        let known = try account()
        let server = RelationshipServer()
        server.failLoads()
        let relationships = relationships(server)
        relationships.receive(Relationship(id: "2", following: true))
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships, api: makeAPI(account: known))

        let failures = await store.loadProfile()

        #expect(failures[.relationship] is RelationshipServer.Failure)
        #expect(store.followState == .following)
    }

    /// 固定された投稿を読み終えたかは、読めたときも読めなかったときも分かる。タイムラインは、これを待ってから固定された投稿と一緒に出す。
    @Test(arguments: [false, true])
    func pinnedSettlesWhetherLoadedOrFailed(failsPinned: Bool) async throws {
        let known = try account()
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: makeAPI(account: known, failsPinned: failsPinned))
        #expect(!store.isShelvesSettled)

        _ = await store.loadProfile()

        #expect(store.isShelvesSettled)
    }

    /// 注目のハッシュタグと紹介している人を、固定された投稿と一緒に読む。紹介している人に続きがあるかも分かる。
    @Test func loadProfileReadsFeaturedTagsAndEndorsements() async throws {
        let known = try account()
        let tag = FeaturedTag(id: "7", name: "猫写真", statusesCount: 3)
        let endorsed = try account(statusesCount: 1)
        let pageSizes = Mutex<[Int]>([])
        var api = makeAPI(account: known)
        api.featuredTags = { id in
            #expect(id == "2")
            return [tag]
        }
        api.endorsements = { id, limit in
            #expect(id == "2")
            pageSizes.withLock { $0.append(limit) }
            return AccountListPage(accounts: [endorsed], nextMaxID: "100")
        }
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: api)

        let failures = await store.loadProfile()

        #expect(failures.isEmpty)
        #expect(store.featuredTags == [tag])
        #expect(store.endorsements == [endorsed])
        #expect(store.hasMoreEndorsements)
        #expect(pageSizes.withLock { $0 } == [ProfileStore.endorsementsPageSize])
    }

    /// 注目のハッシュタグや紹介している人を読めなくても、棚を出さずにタイムラインを出せるよう、読み終えたことにする。
    /// 4.4より前のサーバーでは、ほかの人の紹介している人を読めない。
    @Test(arguments: [(true, false), (false, true), (true, true)])
    func shelvesSettleWhenFeaturedFails(failsTags: Bool, failsEndorsements: Bool) async throws {
        let known = try account()
        var api = makeAPI(account: known)
        api.featuredTags = { _ in
            if failsTags { throw Failure() }
            return [FeaturedTag(id: "7", name: "猫写真", statusesCount: 3)]
        }
        api.endorsements = { _, _ in
            if failsEndorsements { throw Failure() }
            return AccountListPage(accounts: [known], nextMaxID: nil)
        }
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: api)

        let failures = await store.loadProfile()

        #expect(store.isShelvesSettled)
        #expect((failures[.featuredTags] != nil) == failsTags)
        #expect((failures[.endorsements] != nil) == failsEndorsements)
        #expect(store.featuredTags.isEmpty == failsTags)
        #expect(store.endorsements.isEmpty == failsEndorsements)
        #expect(failures.count == (failsTags ? 1 : 0) + (failsEndorsements ? 1 : 0))
    }

    /// 設定で隠した棚は読まず、読まなくてもタイムラインを待たせない。読むようにしたら、読む棚を全部再読み込みする。
    @Test func readsOnlyShownFeaturedShelvesAndReadsAllAfterAdding() async throws {
        let known = try account()
        let tag = FeaturedTag(id: "7", name: "猫写真", statusesCount: 3)
        let tagReads = Mutex(0)
        let endorsementReads = Mutex(0)
        var api = makeAPI(account: known)
        api.featuredTags = { _ in
            tagReads.withLock { $0 += 1 }
            return [tag]
        }
        api.endorsements = { _, _ in
            endorsementReads.withLock { $0 += 1 }
            return AccountListPage(accounts: [known], nextMaxID: nil)
        }
        let store = ProfileStore(
            account: known,
            myAccountID: "1",
            postsFilter: .standard,
            relationships: relationships(),
            featuredShelves: ProfileStore.FeaturedShelves(tags: false, endorsements: false),
            api: api
        )

        _ = await store.loadProfile()

        #expect(store.isShelvesSettled)
        #expect(tagReads.withLock { $0 } == 0)
        #expect(endorsementReads.withLock { $0 } == 0)

        let parts = store.setFeaturedShelves(ProfileStore.FeaturedShelves(tags: true, endorsements: false))
        #expect(parts == [.featuredTags])
        _ = await store.loadProfile(parts)

        #expect(store.featuredTags == [tag])
        #expect(tagReads.withLock { $0 } == 1)
        #expect(endorsementReads.withLock { $0 } == 0)

        #expect(store.setFeaturedShelves(ProfileStore.FeaturedShelves(tags: true, endorsements: true)) == [.featuredTags, .endorsements])
        // 読まなくするだけなら、読むものはない。
        #expect(store.setFeaturedShelves(ProfileStore.FeaturedShelves(tags: false, endorsements: false)).isEmpty)
        _ = await store.loadProfile([.featuredTags, .endorsements])
        #expect(tagReads.withLock { $0 } == 1)
        #expect(endorsementReads.withLock { $0 } == 0)
    }

    /// 読んでいる途中の棚を読まなくしたら、その棚の応答を待たずに、読み終えたことにする。
    @Test(arguments: [false, true])
    func turningOffPendingShelfStopsWaitingForIt(turnsOffBoth: Bool) async throws {
        let known = try account()
        let gate = SciaTesting.Gate()
        var api = makeAPI(account: known)
        api.featuredTags = { _ in
            try await gate.wait()
            return []
        }
        api.endorsements = { _, _ in AccountListPage(accounts: [known], nextMaxID: nil) }
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: api)
        let load = Task { await store.loadProfile() }
        try await waitUntil { gate.waiterCount == 1 && store.endorsements == [known] }
        #expect(!store.isShelvesSettled)

        _ = store.setFeaturedShelves(ProfileStore.FeaturedShelves(tags: false, endorsements: !turnsOffBoth))

        #expect(store.isShelvesSettled)
        gate.open()
        _ = await load.value
    }

    /// 自分のプロフィールで載せるものを変えたあとのように、注目のハッシュタグと紹介している人だけを再読み込みできる。読めなかったほうは、前のまま残す。
    @Test func reloadingShelvesReplacesWhatWasRead() async throws {
        let known = try account()
        let before = FeaturedTag(id: "7", name: "猫写真", statusesCount: 3)
        let after = FeaturedTag(id: "8", name: "犬写真", statusesCount: 1)
        let reads = Mutex(0)
        var api = makeAPI(account: known)
        api.featuredTags = { _ in
            let read = reads.withLock { count in
                count += 1
                return count
            }
            return read == 1 ? [before] : [before, after]
        }
        let endorsementReads = Mutex(0)
        api.endorsements = { _, _ in
            let read = endorsementReads.withLock { count in
                count += 1
                return count
            }
            if read > 1 { throw Failure() }
            return AccountListPage(accounts: [known], nextMaxID: nil)
        }
        let store = ProfileStore(account: known, myAccountID: "2", postsFilter: .standard, relationships: relationships(), api: api)
        _ = await store.loadProfile()

        let failures = await store.loadProfile([.featuredTags, .endorsements])

        #expect(failures[.featuredTags] == nil)
        #expect(failures[.endorsements] is Failure)
        #expect(store.featuredTags == [before, after])
        #expect(store.endorsements == [known])
    }

    /// 続けて再読み込みしたとき、先に読み始めた再読み込みの応答が遅れて届いても、あとの再読み込みの結果を戻さない。
    @Test func olderShelfReloadDoesNotOverwriteNewerOne() async throws {
        let known = try account()
        let old = FeaturedTag(id: "7", name: "猫写真", statusesCount: 3)
        let gate = Gate()
        let calls = Mutex(0)
        var api = makeAPI(account: known)
        api.featuredTags = { _ in
            // 1回目は最初の読み込み、2回目は止めておく再読み込み、3回目はあとの再読み込み。
            let call = calls.withLock { count in
                count += 1
                return count
            }
            if call == 2 {
                await gate.enter()
                return [old]
            }
            return []
        }
        let store = ProfileStore(account: known, myAccountID: "2", postsFilter: .standard, relationships: relationships(), api: api)
        _ = await store.loadProfile()
        let earlier = Task { await store.loadProfile([.featuredTags]) }
        try await waitUntil { await gate.isEntered }

        _ = await store.loadProfile([.featuredTags])
        await gate.open()
        _ = await earlier.value

        #expect(store.featuredTags.isEmpty)
    }

    /// プロフィールの場所で隠すフィルターに一致した固定された投稿は出さない。編集で一致しなくなれば出す。
    @Test func hidesFilteredPinnedStatus() async throws {
        let known = try account()
        let hide = FilterResult(filter: FilterResult.Filter(id: "1", title: "x", context: [.account], filterAction: .hide))
        let hidden = Status(id: "10", createdAt: Date(timeIntervalSince1970: 0), account: known, content: "<p>固定</p>", spoilerText: "", url: nil, filtered: [hide])
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: makeAPI(account: known, pinned: [hidden]))
        _ = await store.loadProfile()
        #expect(store.pinned.isEmpty)

        let edited = try pinnedStatus()
        store.updateStatus("10") { _ in edited }
        #expect(store.pinned.map(\.id) == ["10"])
    }

    @Test func removesDeletedPinnedStatus() async throws {
        let known = try account()
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: makeAPI(account: known, pinned: [try pinnedStatus()]))
        _ = await store.loadProfile()

        #expect(store.removeStatus("10"))
        #expect(store.pinned.isEmpty)
        #expect(!store.removeStatus("10"))
    }

    /// 固定したり外したりしたあとに、固定された投稿だけを再読み込みする。
    @Test func reloadPinnedReplacesPinnedStatuses() async throws {
        let known = try account()
        let pinned = try pinnedStatus()
        let server = PinnedOnServer()
        let api = ProfileStore.API(
            account: { _ in known },
            statuses: { _, filter, _ in TimelinePage(statuses: filter.pinned ? await server.statuses : [], isRegenerating: false) }
        )
        let store = ProfileStore(account: known, myAccountID: "2", postsFilter: .standard, relationships: relationships(), api: api)
        _ = await store.loadProfile()
        #expect(store.pinned.isEmpty)

        await server.set([pinned])
        try await store.reloadPinned()

        #expect(store.pinned == [pinned])
    }

    /// 固定と解除を続けて選択し、先に読み始めた再読み込みの応答が遅れて届いても、あとの再読み込みの結果を戻さない。
    @Test func olderPinnedReloadDoesNotOverwriteNewerOne() async throws {
        let known = try account()
        let pinned = try pinnedStatus()
        let gate = PageGate(TimelinePage(statuses: [pinned], isRegenerating: false))
        let server = PinnedOnServer()
        let calls = Mutex(0)
        let api = ProfileStore.API(
            account: { _ in known },
            statuses: { _, filter, _ in
                guard filter.pinned else { return TimelinePage(statuses: [], isRegenerating: false) }
                // 1回目は最初の読み込み、2回目は固定したあとの再読み込みで、止めておく。3回目は外したあとの再読み込み。
                let call = calls.withLock { count in
                    count += 1
                    return count
                }
                return call == 2 ? await gate.fetch() : TimelinePage(statuses: await server.statuses, isRegenerating: false)
            }
        )
        let store = ProfileStore(account: known, myAccountID: "2", postsFilter: .standard, relationships: relationships(), api: api)
        _ = await store.loadProfile()
        await gate.hold()
        let afterPin = Task { try await store.reloadPinned() }
        await gate.waitForRequest()

        try await store.reloadPinned()
        await gate.release()
        try await afterPin.value

        #expect(store.pinned.isEmpty)
    }

    /// 再読み込みを待つ間に反映したお気に入りを、読み始めた時点の応答で戻さない。
    @Test func pinnedReloadKeepsUpdatesMadeWhileWaiting() async throws {
        let known = try account()
        let pinned = try pinnedStatus()
        let gate = PageGate(TimelinePage(statuses: [pinned], isRegenerating: false))
        let api = ProfileStore.API(
            account: { _ in known },
            statuses: { _, filter, _ in filter.pinned ? await gate.fetch() : TimelinePage(statuses: [], isRegenerating: false) }
        )
        let store = ProfileStore(account: known, myAccountID: "2", postsFilter: .standard, relationships: relationships(), api: api)
        _ = await store.loadProfile()
        await gate.hold()
        let reload = Task { try await store.reloadPinned() }
        await gate.waitForRequest()

        store.updateStatus("10") { $0.settingFavourited(true) }
        await gate.release()
        try await reload.value

        #expect(store.pinned.map(\.favourited) == [true])
    }

    /// 削除の前に読み始めた固定された投稿の応答が、削除のあとに届いても、削除した投稿を戻さない。
    @Test func deletedPinnedStatusDoesNotReturnFromReadStartedBefore() async throws {
        let known = try account()
        let pinned = try pinnedStatus()
        let gate = PageGate(TimelinePage(statuses: [pinned], isRegenerating: false))
        let api = ProfileStore.API(
            account: { _ in known },
            statuses: { _, filter, _ in filter.pinned ? await gate.fetch() : TimelinePage(statuses: [], isRegenerating: false) }
        )
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: api)
        await gate.hold()
        let read = Task { await store.loadProfile() }
        await gate.waitForRequest()

        store.removeStatus("10")
        await gate.release()
        _ = await read.value

        #expect(store.pinned.isEmpty)
    }

    /// アカウントの再読み込みに失敗しても、関係と固定された投稿は反映する。失敗はアカウントの分だけ返す。
    @Test func loadProfileKeepsOtherResultsWhenOneFails() async throws {
        let known = try account()
        let pinned = try pinnedStatus()
        let store = ProfileStore(
            account: known,
            myAccountID: "1",
            postsFilter: .standard,
            relationships: relationships(RelationshipServer(Relationship(id: "2", requested: true))),
            api: makeAPI(account: known, failsAccount: true, pinned: [pinned])
        )

        let failures = await store.loadProfile()

        #expect(failures[.account] is Failure)
        #expect(failures[.relationship] == nil)
        #expect(failures[.pinned] == nil)
        #expect(store.account == known)
        #expect(store.followState == .requested)
        #expect(store.pinned == [pinned])
    }

    /// 固定された投稿を読めなくても、フォローのボタンには関係しない。
    @Test func pinnedFailureIsReportedSeparately() async throws {
        let known = try account()
        let store = ProfileStore(
            account: known,
            myAccountID: "1",
            postsFilter: .standard,
            relationships: relationships(RelationshipServer(Relationship(id: "2", following: true))),
            api: makeAPI(account: known, failsPinned: true)
        )

        let failures = await store.loadProfile()

        #expect(failures[.pinned] is Failure)
        #expect(failures[.account] == nil)
        #expect(failures[.relationship] == nil)
        #expect(store.followState == .following)
    }

    /// 関係を読めなかったら、フォローのボタンを黙って消さず、読めなかったことを示す。再読み込みできたら、ボタンに戻す。
    @Test func relationshipFailureCanBeRetried() async throws {
        let known = try account()
        let server = RelationshipServer(Relationship(id: "2", following: true))
        server.failLoads(times: 2)
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(server), api: makeAPI(account: known))

        let failures = await store.loadProfile()
        #expect(failures[.relationship] is RelationshipServer.Failure)
        #expect(failures[.account] == nil)
        #expect(store.followState == .loadFailed)

        // 再読み込みにも失敗したら、読めなかったままにする。
        #expect(await store.reloadRelationship() is RelationshipServer.Failure)
        #expect(store.followState == .loadFailed)
        #expect(!store.isReloadingRelationship)

        #expect(await store.reloadRelationship() == nil)
        #expect(store.followState == .following)
    }

    /// 読めなかった関係を、フォローやフォローの解除で上書きしない。
    @Test func toggleFollowDoesNothingWhileRelationshipIsUnreadable() async throws {
        let known = try account()
        let server = RelationshipServer()
        server.failLoads()
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(server), api: makeAPI(account: known))
        _ = await store.loadProfile()

        #expect(try await store.toggleFollow() == false)
        #expect(server.sent.isEmpty)
    }

    @Test func myselfHasNoFollowButtonAndSkipsRelationship() async throws {
        let known = try account()
        let server = RelationshipServer()
        server.hide("2")
        let store = ProfileStore(account: known, myAccountID: known.id, postsFilter: .standard, relationships: relationships(server), api: makeAPI(account: known))

        _ = await store.loadProfile()

        #expect(store.followState == .myself)
    }

    @Test func lockedAccountAsksForRequest() async throws {
        let locked = try account(locked: true)
        let server = RelationshipServer()
        server.lock("2")
        let store = ProfileStore(account: locked, myAccountID: "1", postsFilter: .standard, relationships: relationships(server), api: makeAPI(account: locked))
        _ = await store.loadProfile()
        #expect(store.followState == .notFollowing(locked: true))

        try await store.toggleFollow()
        #expect(store.followState == .requested)

        // リクエスト中に選択すると、リクエストを取り消す。
        try await store.toggleFollow()
        #expect(store.followState == .notFollowing(locked: true))
        #expect(server.sent == ["→follow 2", "→cancelFollowRequest 2"])
    }

    /// フォローのAPIは関係だけを返すので、フォロワー数はアカウントを再読み込みして変える。
    @Test func reloadingAccountReflectsFollowersCountAfterFollow() async throws {
        let known = try account()
        let followedAccount = Account(id: known.id, username: known.username, acct: known.acct, displayName: known.displayName, avatar: known.avatar, followersCount: 1)
        let server = RelationshipServer()
        var api = makeAPI(account: known)
        api.account = { _ in server.sent.isEmpty ? known : followedAccount }
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(server), api: api)
        _ = await store.loadProfile()
        #expect(store.account.followersCount == 0)

        #expect(try await store.toggleFollow())
        _ = await store.loadProfile([.account])

        #expect(store.followState == .following)
        #expect(store.account.followersCount == 1)
    }

    /// 自分のアカウントでは何も送らないので、再読み込みも要らない。
    @Test func toggleFollowReportsNothingSentForMyself() async throws {
        let known = try account()
        let server = RelationshipServer()
        let store = ProfileStore(account: known, myAccountID: known.id, postsFilter: .standard, relationships: relationships(server), api: makeAPI(account: known))

        #expect(try await store.toggleFollow() == false)
        #expect(server.sent.isEmpty)
    }

    @Test func postsFilterChangesQueryOnlyOnPostsTab() async throws {
        let known = try account()
        let calls = Calls()
        let store = ProfileStore(account: known, myAccountID: "1", postsFilter: .standard, relationships: relationships(), api: makeAPI(calls: calls, account: known))

        _ = try await store.timeline.loadInitial()
        let withReplies = try #require(store.setPostsFilter(ProfilePostsFilter(showsReplies: true, showsBoosts: false)))
        _ = try await withReplies.loadInitial()
        let media = try #require(store.select(.media))
        _ = try await media.loadInitial()
        // メディアのタイムラインでは、投稿の絞り込みを変えても再読み込みしない。
        #expect(store.setPostsFilter(.standard) == nil)
        #expect(store.select(.media) == nil)

        #expect(await calls.filters == [
            AccountStatusFilter(excludesReplies: true, excludesReblogs: false),
            AccountStatusFilter(excludesReplies: false, excludesReblogs: true),
            AccountStatusFilter(onlyMedia: true),
        ])
    }
}
