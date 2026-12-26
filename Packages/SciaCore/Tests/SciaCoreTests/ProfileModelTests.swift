import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// プロフィールのモデルが、棚と並びを一緒に出すこと、タブの切り替え、見せている間の新着、ヘッダーの再読み込み。
/// どの一覧にも共通の決まり（最新、続き、失敗、ログアウト）は、`TestedList`を使うテストで確かめる。
@Suite(.serialized, .scratch)
@MainActor
struct ProfileModelTests {
    /// 開いたプロフィール。
    @MainActor
    private final class Opened {
        let server: ProfileServer
        let model: ProfileModel
        let display = RecordingTimelineDisplay()
        let clock = TestClock()
        let settings: AppSettings
        let relationships: AccountRelationships
        /// モデルの親の所有者。
        let tasks = TaskScope()

        /// - Parameter relation: 開く前にキャッシュしていた関係。
        init(_ server: ProfileServer, of accountID: String = "2", relation: Relationship? = nil, readsNewWhileShown: Bool = false, settings configure: (AppSettings) -> Void = { _ in }) {
            self.server = server
            settings = AppSettings(defaults: TestScratch.defaults("ProfileModelTests"))
            configure(settings)
            let client = MastodonClient(credential: TimelineModelFixtures.credential(), transport: server)
            relationships = AccountRelationships(api: AccountRelationships.API(client: client), tasks: tasks)
            if let relation { relationships.receive(relation) }
            model = ProfileModel(
                account: ProfileServer.account(accountID), myAccountID: "1", api: ProfileStore.API(client: client), relationships: relationships,
                settings: settings, tuning: TuningStore(defaults: nil), clock: clock, readsNewWhileShown: readsNewWhileShown, tasks: tasks
            )
            model.display = display
        }

        /// 開き、読み終えて並ぶまで待つ。
        func load() async throws {
            model.startIfNeeded()
            try await settle()
        }

        /// 走っている処理が終わるまで待つ。
        func settle() async throws {
            try await waitUntil { tasks.runningCount == 0 }
        }
    }

    // MARK: - 開いたとき

    /// 投稿が届いても、棚が揃うまでは何も出さない。揃ったら、棚とタブを出すことを伝えてから、並びを渡す。
    @Test func rowsAppearTogetherWithShelves() async throws {
        let server = ProfileServer { $0.posts = [10, 9]; $0.pinned = [5]; $0.tags = ["scia"]; $0.endorsed = ["3"] }
        let gate = server.hold(.endorsements)
        let opened = Opened(server)
        let model = opened.model
        var log: [String] = []
        model.onHeaderChange = { [unowned model, display = opened.display] in log.append("ヘッダー（棚\(model.shelves.pinned.count)件、並び\(display.entries.count)件）") }
        model.onFirstShown = { [display = opened.display] in log.append("最初の並び（\(display.entries.count)件）") }
        model.startIfNeeded()
        #expect(opened.display.contentState == .loading)
        try await waitUntil { opened.clock.sleeperCount(remaining: ResponseWait.limit) == 1 }
        #expect(opened.display.entries.isEmpty)
        #expect(model.shelves == ProfileModel.Shelves())
        #expect(!model.showsTabs)

        gate.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10", "9"])
        #expect(opened.display.contentState == .loaded)
        #expect(model.shelves.pinned.map(\.id) == ["5"])
        #expect(model.shelves.featuredTags.map(\.name) == ["scia"])
        #expect(model.shelves.endorsements.map(\.id) == ["3"])
        #expect(model.showsTabs)
        #expect(log.suffix(2) == ["ヘッダー（棚1件、並び0件）", "最初の並び（2件）"])
        // 棚を待つのをやめる長さを待つ処理を残さない。
        #expect(opened.clock.sleeperCount == 0)
    }

    /// 棚を待つのは、頼んでから`ResponseWait.limit`まで。投稿が遅れて届いたら、残りだけ待つ。あとから届いた棚は、届いたときに出す。
    /// 固定された投稿を棚に分けない設定では、届いたときに並びの先頭へ加える。
    @Test(arguments: [true, false])
    func rowsAppearWithoutShelvesAfterLimit(separatesPinned: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        let pinned = server.hold(.pinned), posts = server.hold(.posts)
        let opened = Opened(server) { $0.separatesProfilePinned = separatesPinned }
        opened.model.startIfNeeded()
        try await waitUntil { pinned.waiterCount == 1 && posts.waiterCount == 1 }
        opened.clock.advance(by: .seconds(4))
        posts.open()
        let rest = ResponseWait.limit - .seconds(4)
        try await waitUntil { opened.clock.sleeperCount(remaining: rest) == 1 }
        #expect(opened.display.entries.isEmpty)

        try await opened.clock.advance(afterSleeping: rest)
        try await waitUntil { opened.display.statusIDs == ["10"] }
        #expect(opened.model.shelves.pinned.isEmpty)

        pinned.open()
        let rows: [TimelineEntry.ID] = separatesPinned ? [.status("10")] : [.pinned("5"), .status("10")]
        try await waitUntil { opened.model.shelves.pinned.map(\.id) == (separatesPinned ? ["5"] : []) && opened.display.entries.map(\.id) == rows }
    }

    /// 棚を読めなくても、投稿は待たせずに出す。
    @Test func failedShelvesDoNotDelayRows() async throws {
        let server = ProfileServer { $0.posts = [10] }
        server.refuse(.pinned, .featuredTags, .endorsements)
        let opened = Opened(server)
        try await opened.load()
        #expect(opened.display.statusIDs == ["10"])
        #expect(opened.model.shelves == ProfileModel.Shelves())
    }

    /// 画面遷移の途中に届いたら、終わるまで並びを渡さない。最初の並びも、タブを替えたあとの並びも同じ。
    @Test func rowsWaitForTransition() async throws {
        let opened = Opened(ProfileServer { $0.posts = [10]; $0.media = [8] })
        var waiting: [@MainActor () -> Void] = []
        var isInTransition = true
        opened.model.afterTransition = { work in
            if isInTransition { waiting.append(work) } else { work() }
        }
        func finishTransition() {
            isInTransition = false
            let works = waiting
            waiting = []
            works.forEach { $0() }
        }
        opened.model.startIfNeeded()
        try await waitUntil { !waiting.isEmpty }
        #expect(opened.display.entries.isEmpty)
        finishTransition()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10"])

        isInTransition = true
        opened.model.select(.media)
        try await waitUntil { !waiting.isEmpty }
        #expect(opened.display.statusIDs == ["10"])
        finishTransition()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
    }

    /// 最初の並びは、1画面に収まる分より多めの行のアバターを待ってから出す。待つ間に始まった画面遷移も、終わるまで待つ。
    @Test func firstRowsWaitForAvatars() async throws {
        let opened = Opened(ProfileServer { $0.posts = Array((1...20).reversed()) })
        let gate = Gate()
        opened.display.avatarGate = gate
        var waiting: [@MainActor () -> Void] = []
        opened.model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.display.entries.isEmpty)
        #expect(opened.display.avatarWaits == [(9...20).reversed().map { .status(String($0)) }])

        opened.model.afterTransition = { waiting.append($0) }
        gate.open()
        try await waitUntil { !waiting.isEmpty }
        #expect(opened.display.entries.isEmpty)
        waiting.forEach { $0() }
        try await opened.settle()
        #expect(opened.display.entries.count == 20)
    }

    /// 最初の並びのアバターを待っている間にタブを替えたら、替える前のタブの投稿は出さない。
    @Test func switchingTabWhileWaitingForAvatarsShowsOnlyNewTab() async throws {
        let opened = Opened(ProfileServer { $0.posts = [10]; $0.media = [8] })
        let gate = Gate()
        opened.display.avatarGate = gate
        opened.model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 }

        opened.model.select(.media)
        gate.open()
        try await opened.settle()
        #expect(opened.display.entriesCalls.filter { !$0.entries.isEmpty }.map { $0.entries.map(\.id) } == [[.status("8")]])
    }

    // MARK: - タブと絞り込み

    /// タブを替えても、新しいタイムラインが届くまで前の並びを残し、届いたら置き換える。
    @Test func previousRowsStayUntilNewTimelineArrives() async throws {
        let server = ProfileServer { $0.posts = [10, 9]; $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        let gate = server.hold(.media)

        opened.model.select(.media)
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.display.statusIDs == ["10", "9"])
        #expect(opened.display.footerState == .loading)
        #expect(opened.display.contentState == .loaded)

        gate.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
        // タブを選択した位置に残し、その下だけを替える。
        #expect(opened.display.entriesCalls.last?.keepsOffset == true)
    }

    /// 替える前のタブの応答が遅れて届いても、並べない。最初の並びを出す前に替えたときも同じ。
    @Test func responseOfPreviousTabIsDiscarded() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8] }
        let posts = server.hold(.posts)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { posts.waiterCount == 1 }

        opened.model.select(.media)
        posts.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
        #expect(opened.display.entriesCalls.count { !$0.entries.isEmpty } == 1)
    }

    /// 前のタブの続きを読んでいる途中に替えても、新しいタブの続きを読める。前のタブの続きの応答は待たない。頼んだだけで、まだ送っていないときも同じ。
    @Test(arguments: [true, false])
    func olderPageOfPreviousTabDoesNotBlockNewTab(hasSent: Bool) async throws {
        let server = ProfileServer { $0.posts = Array((1...80).reversed()); $0.media = Array((101...180).reversed()) }
        let opened = Opened(server)
        try await opened.load()
        let posts = server.hold(.posts)
        opened.model.approachEnd()
        if hasSent { try await waitUntil { posts.waiterCount == 1 } }

        opened.model.select(.media)
        try await waitUntil { opened.display.statusIDs.first == "180" && opened.display.footerState == .idle }
        opened.model.approachEnd()
        try await waitUntil { opened.display.statusIDs.last == "101" }
        #expect(opened.display.entries.count == 80)
    }

    /// ギャップを読んでいる途中に替えたら、新しいタブが届くまで残る前の並びで、そのギャップを読み込み中のまま残さない。
    @Test func gapOfPreviousTabStopsLoading() async throws {
        let server = ProfileServer { $0.posts = Array((1...40).reversed()); $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        server.change { $0.posts = Array((1...440).reversed()) }
        _ = await opened.model.refresh()
        let gap = try #require(opened.display.gapIDs.first)
        _ = server.hold(.posts)
        let media = server.hold(.media)
        opened.model.selectGap(gap, from: .fromNewer)
        #expect(opened.display.loadingGapIDs == [gap])

        opened.model.select(.media)
        #expect(opened.display.gapIDs == [gap])
        #expect(opened.display.loadingGapIDs.isEmpty)
        media.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
    }

    /// 替えるのと入れ違いに前のタブの続きを読めなかったと分かっても、新しいタブの読み込み中を失敗に替えない。
    @Test func failureOfPreviousTabIsDiscarded() async throws {
        let server = ProfileServer { $0.posts = Array((1...80).reversed()); $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        let older = server.holdThenDisconnect(.posts)
        opened.model.approachEnd()
        try await waitUntil { older.waiterCount == 1 }

        let media = server.hold(.media)
        opened.model.select(.media)
        try await waitUntil { media.waiterCount == 1 }
        older.open()
        try await waitUntil { opened.tasks.runningCount == 1 }
        #expect(opened.display.footerState == .loading)

        media.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
    }

    /// 新しいタブの投稿が届いてから、画面遷移が終わるのを待って並べるまでの間に、前のタブの末尾へ近づいても、まだ見せていない新しいタブの続きは読まない。
    @Test func olderPageIsNotReadBeforeRowsAppear() async throws {
        let server = ProfileServer { $0.posts = Array((1...80).reversed()); $0.media = Array((101...180).reversed()) }
        let opened = Opened(server)
        try await opened.load()
        var waiting: [@MainActor () -> Void] = []
        opened.model.afterTransition = { waiting.append($0) }
        opened.model.select(.media)
        try await waitUntil { !waiting.isEmpty }

        opened.model.approachEnd()
        opened.model.afterTransition = { $0() }
        waiting.forEach { $0() }
        try await opened.settle()
        #expect(opened.display.statusIDs == (141...180).reversed().map(String.init))
        #expect(server.requests(.media).count == 1)
    }

    /// ヘッダーを一覧の行として並べるUIでは、並びを受け取る前にヘッダーの行が画面に出て、末尾に近づいたと伝わる。まだ渡していない並びの続きは読まない。
    @Test(arguments: [ProfileTab.posts, .media])
    func olderPageIsNotReadWhenHeaderIsShownBeforeRows(of tab: ProfileTab) async throws {
        let server = ProfileServer { $0.posts = Array((1...80).reversed()); $0.media = Array((101...180).reversed()) }
        let opened = Opened(server)
        if tab == .media { try await opened.load() }
        let rows = (tab == .posts ? 41...80 : 141...180).reversed().map(String.init)
        opened.model.onHeaderChange = { [unowned opened] in
            if opened.display.statusIDs != rows { opened.model.approachEnd() }
        }

        opened.model.startIfNeeded()
        opened.model.select(tab)
        try await opened.settle()
        #expect(opened.display.statusIDs == rows)
        #expect(server.requests(tab == .posts ? .posts : .media).count == 1)
    }

    /// 新しいタブを読めなければ、前の並びを残して末尾に失敗を出す。再試行すると、そのタブの最初から読む。
    @Test func failedTabKeepsPreviousRowsAndIsReadOnRetry() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        server.refuse(.media)
        opened.model.select(.media)
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10"])
        #expect(opened.display.contentState == .loaded)
        #expect(opened.display.footerState.isFailed)
        #expect(opened.model.store.tab == .media)

        server.accept()
        opened.model.retry()
        #expect(opened.display.footerState == .loading)
        // 続けて選択しても、重ねて読まない。
        opened.model.retry()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
        #expect(server.requests(.media).count == 2)
    }

    /// 投稿がないまま読み終えていても、再読み込みを選択したら最初から読む。
    @Test func emptyTimelineIsReadAgainOnRetry() async throws {
        let server = ProfileServer()
        let opened = Opened(server)
        try await opened.load()
        #expect(opened.display.contentState == .loaded)
        server.change { $0.posts = [10] }
        opened.model.retry()
        #expect(opened.display.contentState == .loading)
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10"])
    }

    /// 絞り込みを替えたら、「投稿」を読む。「メディア」を見ている間に替えても、並びは変わらない。
    @Test func postsFilterReadsPostsAgain() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        opened.model.setPostsFilter(ProfilePostsFilter(showsReplies: true, showsBoosts: true))
        try await opened.settle()
        #expect(server.requests(.posts).map { $0.query["exclude_replies"] } == ["true", nil])

        opened.model.select(.media)
        try await opened.settle()
        opened.model.setPostsFilter(ProfilePostsFilter(showsReplies: true, showsBoosts: false))
        try await opened.settle()
        #expect(server.requests(.posts).count == 2)
        #expect(server.requests(.media).count == 1)
    }

    // MARK: - 見せている間の新着

    private var pollingInterval: Duration { .seconds(TuningStore(defaults: nil).value(of: TuningCatalog.shownFeedPollingInterval)) }

    /// 見せている間は、間隔をおいて一番新しい投稿より後を読んで足す。使う人の操作によらず送るので、レート制限で止められている間は送らない目的で送る。
    @Test func readsNewWhileShown() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        opened.model.setVisible(true)
        try await waitUntil { opened.clock.sleeperCount(remaining: pollingInterval) == 1 }
        #expect(server.requests(.posts).dropFirst() == [ProfileServer.Request(part: .posts, sinceID: "10", purpose: .display)])

        // 画面が続けて同じことを伝えても、読む間隔を縮めない。
        opened.model.setVisible(true)
        #expect(opened.clock.sleeperCount(remaining: pollingInterval) == 1)
        server.change { $0.posts = [11, 10] }
        try await opened.clock.advance(afterSleeping: pollingInterval)
        try await waitUntil { opened.display.statusIDs == ["11", "10"] }
        // 読んでいる行の位置を保って足す。
        #expect(opened.display.entriesCalls.last?.animatesRemoval == false)
        #expect(server.requests(.posts).count { $0.query["max_id"] == nil } == 3)
        #expect(server.requests(.account).count == 1)
    }

    /// 投稿のなかったタイムラインも読み、最初の投稿が届いたら出す。
    @Test func readsFirstPostIntoEmptyTimelineWhileShown() async throws {
        let server = ProfileServer { $0.posts = [] }
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        opened.model.setVisible(true)
        server.change { $0.posts = [10] }
        try await opened.clock.advance(afterSleeping: pollingInterval)
        try await waitUntil { opened.display.statusIDs == ["10"] }
        #expect(opened.display.footerState == .reachedEnd || opened.display.footerState == .idle)
    }

    /// 見えなくなるか、アプリがバックグラウンドにある間は読まない。戻ったら、間隔を待たずに読む。
    @Test(arguments: [true, false])
    func readsOnReturnWithoutWaitingForInterval(hides: Bool) async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        opened.model.setVisible(true)
        try await waitUntil { opened.clock.sleeperCount(remaining: pollingInterval) == 1 }

        if hides { opened.model.setVisible(false) } else { opened.model.enterBackground() }
        try await opened.settle()
        let sent = server.requests(.posts).count
        opened.clock.advance(by: pollingInterval)
        #expect(opened.clock.sleeperCount == 0)
        #expect(server.requests(.posts).count == sent)

        server.change { $0.posts = [11, 10] }
        if hides { opened.model.setVisible(true) } else { opened.model.enterForeground() }
        try await waitUntil { opened.display.statusIDs == ["11", "10"] }
    }

    /// 新着の応答を待っている間に見えなくなったら、待つのをやめる。すぐ戻ったら、止めた分の応答を待たずに、もう一度読む。
    @Test func hidingStopsReadingNew() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        let reading = server.hold(.posts)
        opened.model.setVisible(true)
        try await waitUntil { reading.waiterCount == 1 }
        server.release(.posts)
        server.change { $0.posts = [11, 10] }

        opened.model.setVisible(false)
        opened.model.setVisible(true)
        try await waitUntil { opened.display.statusIDs == ["11", "10"] }
        #expect(reading.waiterCount == 0)
    }

    /// 最初のページを読めていなければ、見せている間も新着を読まず、失敗の表示の再試行に任せる。
    @Test func doesNotReadNewWithoutFirstPage() async throws {
        let server = ProfileServer { $0.posts = [10] }
        server.refuse(.posts)
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        opened.model.setVisible(true)
        try await waitUntil { opened.clock.sleeperCount(remaining: pollingInterval) == 1 }
        #expect(server.requests(.posts).count == 1)
        #expect(opened.display.contentState.failure != nil)
    }

    /// プッシュして開いたプロフィールは、見せていても、アプリに戻っても、自分からは読まない。
    @Test func pushedProfileIsNotReadWhileShown() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server)
        try await opened.load()
        opened.model.setVisible(true)
        opened.model.enterBackground()
        opened.model.enterForeground()
        #expect(opened.tasks.runningCount == 0)
        #expect(server.requests(.posts).count == 1)
    }

    /// 新着の応答を待っている間に末尾へ近づいたら、待たずに続きを読む。待つ間にpull to refreshしたら、もう一度最新を読み終えるまで戻らない。
    @Test func olderPageAndRefreshAreReadWhileReadingNew() async throws {
        let server = ProfileServer { $0.posts = Array((1...80).reversed()) }
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        let reading = server.hold(.posts)
        opened.model.setVisible(true)
        try await waitUntil { reading.waiterCount == 1 }
        server.release(.posts)

        opened.model.approachEnd()
        try await waitUntil { opened.display.statusIDs.last == "1" }

        var hasRefreshed = false
        let refresh = Task { _ = await opened.model.refresh(); hasRefreshed = true }
        try await waitUntil { server.requests(.account).count >= 2 }
        server.change { $0.posts.insert(81, at: 0) }
        #expect(!hasRefreshed)
        reading.open()
        await refresh.value
        #expect(opened.display.statusIDs.first == "81")
    }

    // MARK: - pull to refresh

    /// ヘッダーと一番新しい投稿より後を、両方読み終えるまで戻らない。
    @Test func refreshReadsHeaderAndNewest() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server)
        try await opened.load()
        server.change { $0.posts = [11, 10]; $0.pinned = [5]; $0.followersCount = 7 }
        let gate = server.hold(.pinned)

        var hasRefreshed = false
        let refresh = Task { _ = await opened.model.refresh(); hasRefreshed = true }
        try await waitUntil { gate.waiterCount == 1 && opened.model.store.timeline.entries.count >= 2 }
        #expect(!hasRefreshed)
        // 新しい投稿は、棚と一緒に出す。
        #expect(opened.display.statusIDs == ["10"])
        gate.open()
        await refresh.value
        #expect(opened.display.statusIDs == ["11", "10"])
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
        #expect(opened.model.store.account.followersCount == 7)
    }

    /// 投稿を読めたら、ヘッダーを読めなくても渡さない。投稿を読めなければ、並んでいる行を残して理由を渡す。
    @Test func onlyRowFailureIsReturned() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        let opened = Opened(server)
        try await opened.load()
        server.refuse(.account, .pinned)
        #expect(await opened.model.refresh() == nil)
        server.refuse(.posts)
        #expect(await opened.model.refresh() != nil)
        #expect(opened.display.statusIDs == ["10"])
        #expect(opened.display.contentState == .loaded)
    }

    /// 引いたあとにタブを替えたら、替える前のタブを読めなくても渡さない。
    @Test func refreshFailureOfPreviousTabIsNotReturned() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        let posts = server.holdThenDisconnect(.posts)
        let refresh = Task { await opened.model.refresh()?.reason }
        try await waitUntil { posts.waiterCount == 1 }

        opened.model.select(.media)
        posts.open()
        #expect(await refresh.value == nil)
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
    }

    /// 投稿を読めなかったあと、ヘッダーを待つ間にタブを替えても渡さない。
    @Test func refreshFailureBeforeSwitchingTabIsNotReturned() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        server.refuse(.posts)
        let header = server.hold(.account)
        let refresh = Task { await opened.model.refresh()?.reason }
        let posts = opened.model.store.timeline
        try await waitUntil { header.waiterCount == 1 && server.requests(.posts).count >= 2 && !posts.state.isFilling }

        opened.model.select(.media)
        header.open()
        #expect(await refresh.value == nil)
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
    }

    /// 最初の読み込みの途中に引いても、読み終えるまで戻らない。
    @Test func refreshWhileOpeningWaitsForRows() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let gate = server.hold(.posts)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 }

        let refresh = Task { _ = await opened.model.refresh() }
        try await waitUntil { server.requests(.account).count >= 2 }
        gate.open()
        await refresh.value
        #expect(opened.display.statusIDs == ["10"])
    }

    /// 最初の読み込みの途中に引いて、その読み込みに失敗したら、もう一度最初から読む。
    @Test func refreshReadsFirstPageAgainWhenItFails() async throws {
        let server = ProfileServer { $0.posts = [10] }
        server.refuse(.posts)
        let gate = server.hold(.posts)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 }
        server.accept()
        server.release(.posts)

        let refresh = Task { _ = await opened.model.refresh() }
        try await waitUntil { server.requests(.account).count >= 2 }
        gate.open()
        await refresh.value
        #expect(opened.display.statusIDs == ["10"])
    }

    /// 何も読めないままのプロフィールを引いたら、ヘッダーも一緒に最初から読む。棚が揃うのを待って、並びと一緒に出し、ほかのヘッダーも読み終えるまで戻らない。
    @Test func refreshAfterEverythingFailedReadsHeaderToo() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5]; $0.relationship = Relationship(id: "2", following: true) }
        server.refuse()
        let opened = Opened(server)
        try await opened.load()
        #expect(opened.display.contentState.failure != nil)
        #expect(opened.model.store.followState == .loadFailed)
        // 読めなくても、ほかのタブへ切り替えられる。
        #expect(opened.model.showsTabs)

        // 開いてから時間がたっていても、頼み直した棚を待つ。
        opened.clock.advance(by: ResponseWait.limit)
        server.accept()
        server.change { $0.followersCount = 7 }
        let gate = server.hold(.pinned), account = server.hold(.account)
        let refresh = Task {
            _ = await opened.model.refresh()
            return opened.model.store.account.followersCount
        }
        try await waitUntil { opened.clock.sleeperCount(remaining: ResponseWait.limit) == 1 }
        #expect(opened.display.entries.isEmpty)
        #expect(opened.display.contentState == .loading)
        gate.open()
        try await waitUntil { opened.display.statusIDs == ["10"] }
        account.open()
        #expect(await refresh.value == 7)
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
        #expect(opened.model.store.followState == .following)
    }

    // MARK: - 自動の読み込み

    /// 電波が戻ったら、読めなかったヘッダーだけを読む。読めている並びは読まない。
    @Test func recoveryReadsOnlyWhatFailed() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5]; $0.relationship = Relationship(id: "2", following: true) }
        server.refuse(.relationship, .pinned)
        let opened = Opened(server)
        try await opened.load()
        #expect(opened.model.store.followState == .loadFailed)
        server.accept()
        let sent = server.requests

        opened.model.recover()
        try await opened.settle()
        #expect(Set(server.requests.dropFirst(sent.count)) == [
            ProfileServer.Request(part: .relationship, purpose: .display), ProfileServer.Request(part: .pinned, purpose: .display),
        ])
        #expect(opened.model.store.followState == .following)
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
    }

    /// 一度読めたヘッダーは、pull to refreshに失敗しても、電波が戻ったときに読まない。読めた分を自動で新しくはしない。
    @Test func loadedHeaderIsNotReadOnRecovery() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        let opened = Opened(server)
        try await opened.load()
        server.refuse()
        _ = await opened.model.refresh()
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
        server.accept()
        let sent = server.requests.count

        opened.model.recover()
        try await opened.settle()
        #expect(server.requests.count == sent)
    }

    /// 末尾の「再試行」では、ヘッダーを読まない。
    @Test func retryReadsOnlyRows() async throws {
        let server = ProfileServer { $0.posts = [10] }
        server.refuse()
        let opened = Opened(server)
        try await opened.load()
        server.accept()

        opened.model.retry()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10"])
        #expect(server.requests(.account).count == 1)
        #expect(server.requests(.posts).map(\.purpose) == [.action, .action])
    }

    // MARK: - ログアウトされたとき

    /// 関係と投稿を読めないまま止まったら、フォローのボタンの場所を空けたままにせず、読めなかったことを出す。タブも出す。
    @Test func stoppingBeforeResponsesShowsRelationshipFailureAndTabs() async throws {
        let server = ProfileServer()
        let relationship = server.hold(.relationship)
        let posts = server.hold(.posts)
        let opened = Opened(server)
        var toldTabs = false
        opened.model.onHeaderChange = { [unowned model = opened.model] in toldTabs = model.showsTabs }
        opened.model.startIfNeeded()
        try await waitUntil { relationship.waiterCount == 1 && posts.waiterCount == 1 }
        #expect(!opened.model.showsTabs)

        opened.model.stopUntilLogin(as: RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false))
        #expect(opened.model.store.followState == .loadFailed)
        #expect(toldTabs)
        // 関係の読み込みはほかの画面とも共有するので、止まったあとも応答を待っている。
        relationship.open()
        try await opened.settle()
    }

    /// ログアウトされたと分かったあとに開くと、モデルを作ったところで止まる。ヘッダーをつなぐのがそのあとでも、出すと決めたタブが届く。
    @Test func headerConnectedAfterStoppingGetsTabs() async throws {
        let session = AccountSession.testing(transport: ProfileServer())
        defer { session.close() }
        session.reportUnauthorized()
        try await waitUntil { session.authorization.state == .invalid }
        let model = ProfileModel(account: ProfileServer.account("2"), session: session, readsNewWhileShown: false)

        var showsTabs = false
        model.onHeaderChange = { [weak model] in showsTabs = model?.showsTabs == true }
        #expect(showsTabs)
    }

    /// 止まったあとにフォローを選択しても、できなかったことを伝える。
    @Test func followFailureIsReportedAfterStopping() async throws {
        let opened = Opened(ProfileServer { $0.posts = [10]; $0.relationship = Relationship(id: "2") })
        try await opened.load()
        var failures: [ActionFailure] = []
        opened.model.onFollowFailure = { failures.append($0) }
        opened.model.stopUntilLogin(as: RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false))

        opened.server.refuse(.follow)
        opened.model.toggleFollow()
        try await waitUntil { !failures.isEmpty }
        #expect(failures.map(\.title) == [UserRelationChange.follow.failureTitle])
        #expect(failures.map(\.style) == [.alert])
        #expect(opened.model.store.followState == .notFollowing(locked: false))
    }

    // MARK: - フォローの関係

    private var slowDelay: Duration { .seconds(TuningStore(defaults: nil).value(of: TuningCatalog.profileRelationshipActivityDelay)) }

    /// 関係がすぐ届いたときに一瞬だけ回らないよう、少し待っても届かないときだけ、待っていることを出す。届いたら、ほかの読み込みを待たずに消す。
    /// 相手がサーバーの応答に入らない（凍結や削除の予定）ときは、関係は分からないままなので、読み込みを終えたら消す。
    @Test(arguments: [true, false])
    func showsWaitingForRelationshipOnlyAfterDelay(isReturned: Bool) async throws {
        let server = ProfileServer { $0.relationship = isReturned ? Relationship(id: "2", following: true) : nil }
        let gate = server.hold(.relationship), account = server.hold(.account)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 && account.waiterCount == 1 }

        try await opened.clock.advance(by: slowDelay - .milliseconds(1), afterSleeping: slowDelay)
        #expect(!opened.model.isRelationshipSlow)
        opened.clock.advance(by: .milliseconds(1))
        try await waitUntil { opened.model.isRelationshipSlow }

        gate.open()
        if isReturned { try await waitUntil { !opened.model.isRelationshipSlow } }
        account.open()
        try await opened.settle()
        #expect(!opened.model.isRelationshipSlow)
        #expect(opened.model.store.followState == (isReturned ? .following : .unknown))
    }

    /// 関係をキャッシュしていれば、すぐにボタンを出すので、待たない。
    @Test func cachedRelationshipIsNotWaited() async throws {
        let server = ProfileServer()
        let gate = server.hold(.relationship)
        let opened = Opened(server, relation: Relationship(id: "2", following: true))
        opened.model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 }
        #expect(opened.model.store.followState == .following)
        #expect(opened.clock.sleeperCount(remaining: slowDelay) == 0)
        gate.open()
        try await opened.settle()
    }

    /// フォローしたら、応答に入らないフォロワー数のために、アカウントだけを読む。ほかの人との関係を変えたときは読まない。
    @Test func followingReadsFollowersCount() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.followersCount = 3; $0.relationship = Relationship(id: "2") }
        let opened = Opened(server)
        try await opened.load()
        server.change { $0.followersCount = 4 }
        opened.model.toggleFollow()
        try await opened.settle()
        #expect(opened.model.store.followState == .following)
        #expect(opened.model.store.account.followersCount == 4)
        #expect(server.requests(.account).count == 2)
        #expect(server.requests(.pinned).count == 1)

        opened.relationships.receive(Relationship(id: "3", following: true), changesFollow: true)
        #expect(opened.tasks.runningCount == 0)
    }

    // MARK: - 自分のプロフィール

    /// セッションから作った、自分のプロフィール。ほかの画面で変えたことが、伝えなくても届く。
    private func openMine(_ server: ProfileServer) async throws -> (AccountSession, ProfileModel, RecordingTimelineDisplay) {
        let session = AccountSession.testing(transport: server)
        let model = ProfileModel(account: ProfileServer.account("1"), session: session, readsNewWhileShown: false)
        let display = RecordingTimelineDisplay()
        model.display = display
        model.startIfNeeded()
        try await waitUntil { !display.entries.isEmpty }
        return (session, model, display)
    }

    /// メニューで固定したら固定された投稿を、注目のハッシュタグを変えたらその棚を読む。並びは読まない。
    @Test(.requestPurpose(.action)) func changesOnMyProfileReloadShelves() async throws {
        let server = ProfileServer { $0.posts = [10, 5]; $0.relationship = Relationship(id: "1") }
        let (session, model, _) = try await openMine(server)
        defer { session.close() }

        server.change { $0.pinned = [5] }
        try await StatusInteractions(session: session).toggle(.pin, on: TimelineModelFixtures.status(5))
        try await waitUntil { model.shelves.pinned.map(\.id) == ["5"] }

        server.change { $0.tags = ["scia"] }
        session.hashtags.featuredDidChange()
        try await waitUntil { model.shelves.featuredTags.map(\.name) == ["scia"] }
        #expect(server.requests(.posts).count == 1)
    }

    /// 固定を外した投稿は、使う人の操作の結果なので、閉じる動きで消す。
    @Test func unpinnedStatusIsRemovedWithAnimation() async throws {
        let server = ProfileServer { $0.posts = [10, 5]; $0.pinned = [5] }
        let opened = Opened(server, of: "1") { $0.separatesProfilePinned = false }
        try await opened.load()
        #expect(opened.display.entries.map(\.id) == [.pinned("5"), .status("10"), .status("5")])

        server.change { $0.pinned = [] }
        opened.model.statusDidSettle(.pin, try TimelineModelFixtures.status(5))
        try await opened.settle()
        #expect(opened.display.entries.map(\.id) == [.status("10"), .status("5")])
        #expect(opened.display.entriesCalls.first { $0.entries.count == 2 }?.animatesRemoval == true)
    }

    /// 削除した投稿も、使う人の操作の結果なので、閉じる動きで消す。
    @Test func deletedStatusIsRemovedWithAnimation() async throws {
        let opened = Opened(ProfileServer { $0.posts = [10, 5] }, of: "1")
        try await opened.load()
        opened.model.removeStatus("5")
        #expect(opened.display.statusIDs == ["10"])
        #expect(opened.display.entriesCalls.last?.animatesRemoval == true)
    }

    /// ほかの人のプロフィールは、自分の固定や紹介や注目のハッシュタグを変えても読まない。お気に入りなどでは、自分のプロフィールも読まない。
    @Test(.requestPurpose(.action), arguments: ["1", "2"])
    func unrelatedChangesReadNothing(accountID: String) async throws {
        let opened = Opened(ProfileServer { $0.posts = [10] }, of: accountID)
        try await opened.load()
        opened.model.statusDidSettle(.favourite, try TimelineModelFixtures.status(10))
        #expect(opened.tasks.runningCount == 0)
        guard accountID != "1" else { return }
        opened.model.accountWasEdited(ProfileServer.account("1"))
        #expect(opened.model.store.account.id == accountID)
        opened.model.statusDidSettle(.pin, try TimelineModelFixtures.status(10))
        #expect(opened.tasks.runningCount == 0)
        let sent = opened.server.requests(.endorsements).count
        _ = try await opened.relationships.send(.endorse(true), to: "3")
        try await opened.settle()
        #expect(opened.server.requests(.endorsements).count == sent)
    }

    /// 自分のプロフィールを開いたまま、だれかをプロフィールで紹介したら、紹介しているユーザーを読む。
    @Test(.requestPurpose(.action)) func endorsingReloadsMyEndorsements() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server, of: "1")
        try await opened.load()
        server.change { $0.endorsed = ["3"] }
        _ = try await opened.relationships.send(.endorse(true), to: "3")
        try await opened.settle()
        #expect(opened.model.shelves.endorsements.map(\.id) == ["3"])
        #expect(server.requests(.pinned).count == 1)
    }

    /// 紹介しているユーザーを増やしても、棚に並ぶ人が同じままなら、続きがあることだけが変わる。「すべて見る」を出せるよう、それも渡す。
    @Test(.requestPurpose(.action)) func endorsingPastShelfShowsThereAreMore() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.endorsed = ["3"] }
        let opened = Opened(server, of: "1")
        try await opened.load()
        try await waitUntil { opened.model.shelves.endorsements.map(\.id) == ["3"] }
        #expect(!opened.model.shelves.hasMoreEndorsements)
        server.change { $0.hasMoreEndorsed = true }
        _ = try await opened.relationships.send(.endorse(true), to: "4")
        try await opened.settle()
        #expect(server.requests(.endorsements).count == 2)
        #expect(opened.model.shelves.hasMoreEndorsements)
    }

    /// 編集して保存した自分のプロフィールは、保存の応答で反映する。UIが保存を受け取る関数を入れても反映する。
    @Test(.requestPurpose(.action)) func savedProfileAppearsOnMyProfile() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let (session, model, _) = try await openMine(server)
        defer { session.close() }
        let editor = ProfileEditor(session: session)
        var saved: [String] = []
        editor.onProfileSaved = { saved.append($0.account.displayName) }
        await editor.loadAll()
        let sent = server.requests(.account).count

        server.change { $0.displayName = "編集したAlice" }
        editor.draft?.displayName = "編集したAlice"
        _ = try await editor.save()
        #expect(model.store.account.displayName == "編集したAlice")
        #expect(saved == ["編集したAlice"])
        #expect(server.requests(.account).count == sent + 1)
    }

    // MARK: - 設定

    /// 棚に分けないときは、固定された投稿を「投稿」の先頭に並べる。「メディア」には並べない。分けるように戻したら棚に出す。
    @Test func pinnedPostsMoveBetweenShelfAndTimeline() async throws {
        let server = ProfileServer { $0.posts = [10, 5]; $0.media = [8]; $0.pinned = [5] }
        let opened = Opened(server) { $0.separatesProfilePinned = false }
        try await opened.load()
        #expect(opened.display.entries.map(\.id) == [.pinned("5"), .status("10"), .status("5")])
        #expect(opened.model.shelves.pinned.isEmpty)

        opened.model.select(.media)
        try await opened.settle()
        #expect(opened.display.entries.map(\.id) == [.status("8")])
        #expect(opened.model.shelves.pinned.isEmpty)
        opened.model.select(.posts)
        try await opened.settle()

        opened.settings.separatesProfilePinned = true
        try await waitUntil { opened.display.entries.map(\.id) == [.status("10"), .status("5")] }
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
    }

    /// 固定された投稿に出すフィルターの警告は、期限が切れたら変わる。棚の中身が同じでも、並びを渡すたびに、渡す直前にヘッダーへ伝えて判定し直させる。
    @Test func headerIsToldBeforeEveryChangeOfRows() async throws {
        let opened = Opened(ProfileServer { $0.posts = [10]; $0.pinned = [5] })
        try await opened.load()
        let shelves = opened.model.shelves
        var rowsBefore: [Int] = []
        opened.model.onHeaderChange = { [display = opened.display] in rowsBefore.append(display.entriesCalls.count) }
        rowsBefore = []
        let shown = opened.display.entriesCalls.count

        opened.model.updateStatus("10") { $0.settingReblogged(true) }
        #expect(rowsBefore == [shown])
        #expect(opened.display.entriesCalls.count == shown + 1)
        #expect(opened.model.shelves == shelves)
    }

    /// 隠した棚は読まず、待ちもしない。開いているプロフィールで出すようにしたら、その棚だけを読んで出す。隠したら消す。
    @Test func shelvesFollowSettings() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.tags = ["scia"]; $0.endorsed = ["3"] }
        let opened = Opened(server) { settings in
            settings.showsProfileFeaturedTags = false
            settings.showsProfileEndorsements = false
        }
        try await opened.load()
        #expect(opened.model.shelves == ProfileModel.Shelves())
        #expect(server.requests(.featuredTags).isEmpty && server.requests(.endorsements).isEmpty)

        opened.settings.showsProfileFeaturedTags = true
        try await waitUntil { opened.model.shelves.featuredTags.map(\.name) == ["scia"] }
        #expect(server.requests(.endorsements).isEmpty)
        opened.settings.showsProfileEndorsements = true
        try await waitUntil { opened.model.shelves.endorsements.map(\.id) == ["3"] }
        #expect(server.requests(.featuredTags).count == 1)

        opened.settings.showsProfileFeaturedTags = false
        try await waitUntil { opened.model.shelves.featuredTags.isEmpty }
    }
}

/// プロフィールのAPIに答えるサーバー。どのアカウントのプロフィールも、同じ中身で返す。
private final class ProfileServer: HTTPTransport {
    enum Part: Hashable, CaseIterable {
        case account, relationship, pinned, featuredTags, endorsements, posts, media, follow, other
    }

    struct Request: Hashable, CustomTestStringConvertible {
        let part: Part
        var query: [String: String] = [:]
        let purpose: RequestPurpose?

        var testDescription: String { "\(part) \(query) \(String(describing: purpose))" }

        static func == (lhs: Request, rhs: Request) -> Bool {
            lhs.part == rhs.part && lhs.purpose == rhs.purpose && lhs.query["since_id"] == rhs.query["since_id"]
        }

        func hash(into hasher: inout Hasher) { hasher.combine(part) }
    }

    /// サーバーにあるもの。投稿は新しい順のID。
    struct Contents {
        var posts: [Int] = []
        var media: [Int] = []
        var pinned: [Int] = []
        var tags: [String] = []
        var endorsed: [String] = []
        /// `endorsed`のほかにも紹介している人がいる。
        var hasMoreEndorsed = false
        var followersCount = 0
        var displayName: String?
        /// nilなら、関係を返さない。
        var relationship: Relationship? = Relationship(id: "2")
    }

    private struct State {
        var contents = Contents()
        var requests: [Request] = []
        var gates: [Part: Gate] = [:]
        /// 門が開いたら、応答を返さずに切るもの。
        var disconnecting: Set<Part> = []
        var refused: Set<Part> = []
    }

    private struct Disconnected: Error {}

    private let state = Mutex(State())

    init(_ change: (inout Contents) -> Void = { _ in }) {
        self.change(change)
    }

    var requests: [Request] { state.withLock { $0.requests } }

    func requests(_ part: Part) -> [Request] { requests.filter { $0.part == part } }

    func change(_ change: (inout Contents) -> Void) { state.withLock { change(&$0.contents) } }

    /// `part`の応答を、返した門を開くまで返さない。
    func hold(_ part: Part) -> Gate {
        let gate = Gate()
        state.withLock { $0.gates[part] = gate }
        return gate
    }

    /// `part`の応答を返さず、返した門を開いたら接続を切る。待っている間に取り消されても待つので、取り消しと入れ違いに起きた失敗の代わりになる。
    func holdThenDisconnect(_ part: Part) -> Gate {
        state.withLock { _ = $0.disconnecting.insert(part) }
        return hold(part)
    }

    /// これから届くリクエストは止めない。
    func release(_ part: Part) { state.withLock { $0.gates[part] = nil } }

    /// `parts`を断る。省くと全部を断る。
    func refuse(_ parts: Part...) { state.withLock { $0.refused = Set(parts.isEmpty ? Part.allCases : parts) } }

    func accept() { state.withLock { $0.refused = [] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let received = Request(part: Self.part(url.path(), items), query: Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }, purpose: RequestPurpose.current)
        let (gate, disconnects, isRefused, contents) = state.withLock { state in
            state.requests.append(received)
            return (state.gates[received.part], state.disconnecting.contains(received.part), state.refused.contains(received.part), state.contents)
        }
        if disconnects {
            // 別のタスクで待つと、呼び出し元の取り消しが届かない。
            try await Task { try await gate?.wait() }.value
            throw Disconnected()
        }
        try await gate?.wait()
        let body = isRefused ? Data(#"{"error":"This action is not allowed"}"#.utf8) : try Self.body(received, contents, accountID: url.pathComponents.dropFirst(4).first ?? "2")
        var headers = ["Content-Type": "application/json"]
        if received.part == .endorsements, contents.hasMoreEndorsed { headers["Link"] = #"<https://example.social/api/v1/accounts/1/endorsements?max_id=1>; rel="next""# }
        return (body, try #require(HTTPURLResponse(url: url, statusCode: isRefused ? 403 : 200, httpVersion: nil, headerFields: headers)))
    }

    private static func part(_ path: String, _ items: [URLQueryItem]) -> Part {
        guard path.hasPrefix("/api/v1/accounts/") else { return .other }
        func has(_ name: String) -> Bool { items.contains { $0.name == name && $0.value == "true" } }
        return switch path.split(separator: "/").dropFirst(3).last {
        case "relationships": .relationship
        case "featured_tags": .featuredTags
        case "endorsements": .endorsements
        case "statuses": has("pinned") ? .pinned : has("only_media") ? .media : .posts
        case "follow": .follow
        case "pin": .other
        default: .account
        }
    }

    private static func body(_ request: Request, _ contents: Contents, accountID: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        switch request.part {
        case .account:
            // 自分のアカウントを読むか保存するAPIは、アカウントに編集用の元の文を付けて返す。
            let isMine = ["verify_credentials", "update_credentials"].contains(accountID)
            let encoded = try encoder.encode(account(isMine ? "1" : accountID, displayName: contents.displayName, followersCount: contents.followersCount))
            guard isMine, let mine = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return encoded }
            return try JSONSerialization.data(withJSONObject: mine.merging(["source": ["note": ""]]) { $1 })
        case .relationship: return try encoder.encode([contents.relationship].compactMap(\.self))
        case .follow: return try encoder.encode(Relationship(id: accountID, following: true))
        case .pinned: return try TimelineModelFixtures.body(contents.pinned)
        case .featuredTags:
            return try JSONSerialization.data(withJSONObject: contents.tags.map { ["id": $0, "name": $0, "statuses_count": "1", "url": "https://example.social/@bob/tagged/\($0)"] })
        case .endorsements: return try encoder.encode(contents.endorsed.map { account($0) })
        case .posts: return try TimelineModelFixtures.body(page(of: contents.posts, request.query))
        case .media: return try TimelineModelFixtures.body(page(of: contents.media, request.query))
        case .other:
            // 自分の投稿の固定か、ほかの人の紹介の変更。どちらの応答にも読める中身を返す。
            let status = try JSONSerialization.jsonObject(with: TimelineModelFixtures.body(TimelineModelFixtures.status(5).settingPinned(true)))
            let relationship = try JSONSerialization.jsonObject(with: encoder.encode(Relationship(id: "3", following: true, endorsed: true)))
            let merged = (relationship as? [String: Any] ?? [:]).merging(status as? [String: Any] ?? [:]) { relation, _ in relation }
            return try JSONSerialization.data(withJSONObject: merged)
        }
    }

    private static func page(of ids: [Int], _ query: [String: String]) -> [Int] {
        func bound(_ name: String) -> Int? { query[name].flatMap { Int($0) } }
        let limit = bound("limit") ?? 40
        let older = ids.filter { $0 < bound("max_id") ?? .max }
        if let minID = bound("min_id") { return older.filter { $0 > minID }.suffix(limit) }
        return Array(older.filter { $0 > bound("since_id") ?? 0 }.prefix(limit))
    }

    static func account(_ id: String, displayName: String? = nil, followersCount: Int = 0) -> Account {
        let name = switch id {
        case "1": "alice"
        case "2": "bob"
        default: "user\(id)"
        }
        return Account(id: id, username: name, acct: name, displayName: displayName ?? name.capitalized, avatar: URL(string: "https://example.social/avatars/\(name).png"), followersCount: followersCount)
    }
}

extension ProfileServer.Request {
    /// 一番新しい投稿より後を読むリクエスト。
    fileprivate init(part: ProfileServer.Part, sinceID: String, purpose: RequestPurpose?) {
        self.init(part: part, query: ["since_id": sinceID], purpose: purpose)
    }
}
