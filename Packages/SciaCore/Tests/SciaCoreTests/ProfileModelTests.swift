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

        /// 「メディア」か、「投稿」の別の絞り込みへ切り替える。
        func switchTimeline(toMedia: Bool) {
            if toMedia {
                model.select(.media)
            } else {
                model.setPostsFilter(ProfilePostsFilter(showsReplies: true, showsBoosts: true))
            }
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

    /// 最初の並びのアバターを待っている間にタブを替え、替えた先が先に届いたら、替える前のタブの投稿は出さない。
    @Test func switchingTabWhileWaitingForAvatarsShowsOnlyNewTab() async throws {
        let opened = Opened(ProfileServer { $0.posts = [10]; $0.media = [8] })
        let gate = Gate()
        opened.display.avatarGate = gate
        opened.model.startIfNeeded()
        try await waitUntil { gate.waiterCount == 1 }

        opened.model.select(.media)
        try await waitUntil { opened.display.avatarWaits.last == [.status("8")] }
        gate.open()
        try await opened.settle()
        #expect(opened.display.entriesCalls.filter { !$0.entries.isEmpty }.map { $0.entries.map(\.id) } == [[.status("8")]])
    }

    /// 届いた投稿を並べるのを待っている間にタブか絞り込みを替えても、替えた先が届くまでは、届いていた投稿を並べる。替えた先の読み込み中と失敗は、末尾に出す。
    /// - Parameters:
    ///   - waitsForShelf: 棚の応答を待っている間に替えるか。falseなら、アバターを待っている間に替える。
    ///   - fails: 替えた先を読めないか。
    @Test(arguments: [true, false], [true, false])
    func arrivedRowsAppearWhileSwitchedTabIsNotShown(waitsForShelf: Bool, fails: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8] }
        server.refuse(.posts)
        let pinned = server.hold(.pinned), avatars = Gate()
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { opened.display.contentState.failure != nil && pinned.waiterCount == 1 }
        if !waitsForShelf {
            pinned.open()
            try await opened.settle()
            opened.display.avatarGate = avatars
        }
        if fails { server.refuse(.media, temporarily: true) } else { server.accept() }
        let media = server.hold(.media)
        opened.model.retry()
        try await waitUntil { waitsForShelf ? opened.clock.sleeperCount(remaining: ResponseWait.limit) == 1 : avatars.waiterCount == 1 }

        opened.model.select(.media)
        try await waitUntil { media.waiterCount == 1 }
        if fails {
            media.open()
            try await waitUntil { opened.display.contentState.failure != nil }
            // 並ぶのを待っている投稿があるので、電波が戻っても、替えた先は自動で読まない。
            opened.model.recover()
        }
        #expect(opened.display.entries.isEmpty)
        if waitsForShelf { pinned.open() } else { avatars.open() }
        try await waitUntil { opened.display.statusIDs == ["10"] }
        #expect(opened.display.contentState == .loaded)
        #expect(fails ? opened.display.footerState.isFailed : opened.display.footerState == .loading)
        #expect(opened.model.showsTabs)

        server.accept()
        if fails { opened.model.retry() } else { media.open() }
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
        #expect(server.requests(.media).count == (fails ? 2 : 1))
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

    /// 新しい投稿は、ヘッダーの応答を待たずに、届いたところで並べる。ヘッダーも読み終えるまで戻らず、戻るときにもう一度並べ直す。
    @Test(arguments: [true, false])
    func refreshShowsNewestBeforeHeaderArrives(waitsForShelf: Bool) async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server)
        try await opened.load()
        let pinned = waitsForShelf ? [5] : []
        server.change { $0.posts = [11, 10]; $0.pinned = pinned; $0.followersCount = 7 }
        let gate = server.hold(waitsForShelf ? .pinned : .relationship)

        var hasRefreshed = false
        let refresh = Task { _ = await opened.model.refresh(); hasRefreshed = true }
        try await waitUntil { gate.waiterCount == 1 && opened.display.statusIDs == ["11", "10"] }
        #expect(!hasRefreshed)
        let shown = opened.display.entriesCalls.count

        gate.open()
        await refresh.value
        #expect(opened.display.entriesCalls.count > shown)
        #expect(opened.model.store.account.followersCount == 7)
        #expect(opened.model.shelves.pinned.map(\.id) == pinned.map(String.init))
    }

    /// 新しい投稿がなければ、ヘッダーを読み終えるまで並べ直さない。並べ直すと、引いて離したあとの戻る動きが、そこで速くなる。
    @Test func refreshWithoutNewStatusesShowsRowsOnceAtEnd() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server)
        try await opened.load()
        let gate = server.hold(.pinned)
        let shown = opened.display.entriesCalls.count
        let sent = server.requests(.posts).count

        let refresh = Task { await opened.model.refresh()?.reason }
        try await waitUntil { gate.waiterCount == 1 && server.requests(.posts).count > sent && opened.tasks.runningCount <= 1 }
        #expect(opened.display.entriesCalls.count == shown)

        gate.open()
        #expect(await refresh.value == nil)
        #expect(opened.display.entriesCalls.count == shown + 1)
    }

    /// ヘッダーを読み終えたあとに新しい投稿が届いたら、並べて、そのまま戻る。
    @Test func refreshEndsRightAfterShowingNewest() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server)
        try await opened.load()
        server.change { $0.posts = [11, 10] }
        let posts = server.hold(.posts)
        var hasEnded = false
        Task.immediate { _ = await opened.model.refresh(); hasEnded = true }
        try await waitUntil { posts.waiterCount == 1 && opened.tasks.runningCount <= 1 }

        var hadEndedByNextJob: Bool?
        opened.display.onceWhenShowingEntries = { Task { hadEndedByNextJob = hasEnded } }
        posts.open()
        try await waitUntil { hadEndedByNextJob != nil }
        #expect(hadEndedByNextJob == true)
        #expect(opened.display.statusIDs == ["11", "10"])
    }

    /// 引いてヘッダーの応答を待つ間も、見せている間の新着を読む。
    @Test func newStatusesAreReadWhileRefreshWaitsForHeader() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        opened.model.setVisible(true)
        try await waitUntil { opened.clock.sleeperCount(remaining: pollingInterval) == 1 }
        let account = server.hold(.account)
        let refresh = Task { _ = await opened.model.refresh() }
        try await waitUntil { account.waiterCount >= 1 && server.requests(.posts).count >= 3 }

        server.change { $0.posts = [11, 10] }
        opened.clock.advance(by: pollingInterval)
        try await waitUntil { opened.display.statusIDs == ["11", "10"] }
        account.open()
        await refresh.value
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

    /// 最初の並びを出す前に引いたら、何も頼まずにすぐ戻る。読み込みは引かなかったときと同じく続き、読めなければ、そこで失敗を出す。
    /// - Parameter isRetrying: 開いたときの読み込みに失敗して、「再試行」で再読み込みしている途中か。
    @Test(arguments: [true, false], [true, false])
    func refreshBeforeRowsAppearEndsAtOnce(isRetrying: Bool, fails: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        server.refuse(isRetrying || fails ? .posts : .endorsements)
        let opened = Opened(server)
        if isRetrying {
            try await opened.load()
            if !fails { server.accept() }
        }
        let posts = server.hold(.posts)
        if isRetrying { opened.model.retry() } else { opened.model.startIfNeeded() }
        try await waitUntil { posts.waiterCount == 1 && opened.model.store.isShelvesSettled }

        var hasRefreshed = false
        Task.immediate { _ = await opened.model.refresh(); hasRefreshed = true }
        #expect(hasRefreshed)
        posts.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == (fails ? [] : ["10"]))
        #expect((opened.display.contentState.failure != nil) == fails)
        #expect(server.requests(.posts).count == (isRetrying ? 2 : 1))
        let parts = server.requests.map(\.part).filter { $0 != .posts }
        #expect(Set(parts).count == parts.count)
    }

    /// 最初の並びを出したあとに「メディア」か絞り込みへ切り替えてすぐ引いたら、ヘッダーを読み、切り替えた先は、もう頼んだ読み込みの結果だけを待つ。読めなければ、そこで失敗を出して戻る。
    /// - Parameter previous: 切り替える前に並んでいた投稿。
    @Test(arguments: [(toMedia: true, previous: [10]), (toMedia: false, previous: [10]), (toMedia: true, previous: [])], [true, false])
    func refreshAfterSwitchingReadsFirstPageOnce(_ switching: (toMedia: Bool, previous: [Int]), fails: Bool) async throws {
        let server = ProfileServer { $0.posts = switching.previous }
        let opened = Opened(server)
        try await opened.load()
        let part = switching.toMedia ? ProfileServer.Part.media : .posts
        if fails { server.refuse(part) }
        server.change { $0.posts = [8]; $0.media = [8] }
        let first = server.hold(part)
        opened.switchTimeline(toMedia: switching.toMedia)
        try await waitUntil { first.waiterCount == 1 }
        // もう一度頼まれたら読める。
        server.accept()
        server.release(part)
        let sent = server.requests(part).count

        var hasRefreshed = false
        Task { _ = await opened.model.refresh(); hasRefreshed = true }
        try await waitUntil { server.requests(.account).count >= 2 }
        #expect(!hasRefreshed)
        first.open()
        try await waitUntil { hasRefreshed }
        #expect(opened.display.statusIDs == (fails ? switching.previous.map(String.init) : ["8"]))
        // 前の並びが残っていれば末尾に、なければ中央に出す。
        #expect(opened.display.footerState.isFailed == (fails && !switching.previous.isEmpty))
        #expect((opened.display.contentState.failure != nil) == (fails && switching.previous.isEmpty))
        try await opened.settle()
        #expect(server.requests(part).count == sent)
    }

    /// 投稿を読めないままのプロフィールを引いたら、名前や数、フォローの関係、読めなかった棚も頼むが、投稿はそれらを待たずに出し、pull to refreshもそこで終わる。
    /// 並べるまでに届いた棚は一緒に出し、届かなかった棚は次に引くまで出さない。あとから現れると、投稿が下がるため。
    @Test func refreshAfterFailureShowsRowsWithoutWaitingForHeader() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5]; $0.tags = ["scia"]; $0.relationship = Relationship(id: "2", following: true) }
        server.refuse()
        let opened = Opened(server)
        try await opened.load()
        #expect(opened.display.contentState.failure != nil)
        #expect(opened.model.store.followState == .loadFailed)
        // 読めなくても、ほかのタブへ切り替えられる。
        #expect(opened.model.showsTabs)

        server.accept()
        server.change { $0.followersCount = 7 }
        let posts = server.hold(.posts), pinned = server.hold(.pinned), account = server.hold(.account)
        var hasRefreshed = false
        Task { _ = await opened.model.refresh(); hasRefreshed = true }
        try await waitUntil { posts.waiterCount == 1 && pinned.waiterCount == 1 && account.waiterCount == 1 && opened.model.store.featuredTags.map(\.name) == ["scia"] }
        #expect(opened.display.contentState == .loading)
        posts.open()
        try await waitUntil { hasRefreshed && opened.display.statusIDs == ["10"] }
        #expect(opened.model.shelves.featuredTags.map(\.name) == ["scia"])
        #expect(opened.model.shelves.pinned.isEmpty)

        pinned.open()
        account.open()
        try await opened.settle()
        #expect(opened.model.store.account.followersCount == 7)
        #expect(opened.model.store.followState == .following)
        #expect(opened.model.shelves.pinned.isEmpty)

        _ = await opened.model.refresh()
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
    }

    /// 切り替えた先を読めず、前の並びが残っているときに引いても、切り替えた先が並ぶか読めないと分かったところで戻る。フォローの関係などの応答は待たない。
    @Test(arguments: [true, false])
    func refreshAfterFailedSwitchEndsWhenFirstPageArrives(failsAgain: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8] }
        let opened = Opened(server)
        try await opened.load()
        server.refuse(.media)
        opened.model.select(.media)
        try await opened.settle()
        if !failsAgain { server.accept() }
        let relationship = server.hold(.relationship)

        var hasRefreshed = false
        Task { _ = await opened.model.refresh(); hasRefreshed = true }
        try await waitUntil { relationship.waiterCount == 1 && hasRefreshed }
        #expect(opened.display.statusIDs == (failsAgain ? ["10"] : ["8"]))
        #expect(opened.display.footerState.isFailed == failsAgain)
        relationship.open()
        try await opened.settle()
    }

    /// 引いている途中にタブを替え、替えた先を読めなければ、残った前の並びに、引いて読んだ新しい投稿を足す。替えた先を待つ間は出さない。
    /// - Parameter arrivesFirst: 引いて読んだ投稿が、替えた先を読めないと分かる前に届くか。
    @Test(arguments: [true, false])
    func refreshedRowsAppearWhenSwitchedTabFails(arrivesFirst: Bool) async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server)
        try await opened.load()
        server.change { $0.posts = [11, 10] }
        let posts = server.hold(.posts), timeline = opened.model.store.timeline
        let refresh = Task { await opened.model.refresh()?.reason }
        try await waitUntil { posts.waiterCount == 1 }
        server.refuse(.media)
        let media = server.hold(.media)
        opened.model.select(.media)
        // 替える前のタブの投稿は待たずに戻る。
        #expect(await refresh.value == nil)

        if arrivesFirst {
            posts.open()
            try await waitUntil { timeline.entries.count >= 2 && opened.tasks.runningCount <= 1 }
            #expect(opened.display.statusIDs == ["10"])
            media.open()
        } else {
            media.open()
            try await waitUntil { opened.display.footerState.isFailed }
            posts.open()
        }
        try await opened.settle()
        #expect(opened.display.statusIDs == ["11", "10"])
        #expect(opened.display.footerState.isFailed)
    }

    // MARK: - ヘッダーの読み込みが重なったとき

    /// 投稿を読めなかったあとに引いても、開いたときに頼んだまま届いていない棚は頼み直さず、開いてから`ResponseWait.limit`まで待つ。過ぎていれば待たずに投稿を出し、届いたときに棚を出す。
    /// pull to refreshは、棚を待たずに、投稿が届いたところで終わる。
    @Test(arguments: [Duration.seconds(3), ResponseWait.limit])
    func refreshAfterFailureWaitsForPendingShelf(after elapsed: Duration) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        server.refuse(.posts)
        let pinned = server.hold(.pinned)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { opened.display.contentState.failure != nil && pinned.waiterCount == 1 }
        opened.clock.advance(by: elapsed)
        server.accept()

        var hasRefreshed = false
        Task { _ = await opened.model.refresh(); hasRefreshed = true }
        if elapsed < ResponseWait.limit {
            try await waitUntil { hasRefreshed && opened.clock.sleeperCount(remaining: ResponseWait.limit - elapsed) == 1 }
            #expect(opened.display.entries.isEmpty)
            #expect(opened.display.contentState == .loading)
            pinned.open()
        }
        try await waitUntil { hasRefreshed && opened.display.statusIDs == ["10"] }
        #expect(opened.model.shelves.pinned.map(\.id) == (elapsed < ResponseWait.limit ? ["5"] : []))

        pinned.open()
        try await waitUntil { opened.model.shelves.pinned.map(\.id) == ["5"] }
        #expect(server.requests(.pinned).count == 1)
    }

    /// 固定を変えた直後に自分のプロフィールを開いたら、変える前に頼んだ応答が届いたところで投稿を出す。変えたあとの応答は待たず、届いたときに棚を出す。
    @Test func rowsDoNotWaitForShelfRequestedAfterChange() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        let before = server.hold(.pinned)
        let opened = Opened(server, of: "1")
        opened.model.startIfNeeded()
        try await waitUntil { before.waiterCount == 1 }
        server.change { $0.pinned = [6] }
        let after = server.hold(.pinned)
        opened.model.statusDidSettle(.pin, try TimelineModelFixtures.status(6))
        try await waitUntil { after.waiterCount == 1 }

        before.open()
        try await waitUntil { opened.display.statusIDs == ["10"] }
        #expect(opened.model.shelves.pinned.isEmpty)
        after.open()
        try await waitUntil { opened.model.shelves.pinned.map(\.id) == ["6"] }
    }

    /// 投稿の応答を待つ間に、読めなかった棚を設定で隠してまた出しても、頼み直した棚の応答は待たない。
    @Test func rowsDoNotWaitForShelfShownAgainInSettings() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.tags = ["scia"] }
        server.refuse(.featuredTags)
        let posts = server.hold(.posts)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { posts.waiterCount == 1 && opened.model.store.isShelvesSettled }
        server.accept()
        let tags = server.hold(.featuredTags)
        opened.settings.showsProfileFeaturedTags = false
        try await waitUntil { !opened.model.store.featuredShelves.tags }
        opened.settings.showsProfileFeaturedTags = true
        try await waitUntil { tags.waiterCount == 1 }

        posts.open()
        try await waitUntil { opened.display.statusIDs == ["10"] }
        tags.open()
        try await waitUntil { opened.model.shelves.featuredTags.map(\.name) == ["scia"] }
    }

    /// 関係の応答を待つ間に引いて、読み込みが重なっても、先に頼んだほうを読めなければ、読めなかったことをすぐ出す。あとの応答で読めたら、ボタンに替える。
    @Test func relationshipFailureIsShownWhileReadingAgain() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.relationship = Relationship(id: "2", following: true) }
        server.refuse(.relationship)
        let first = server.hold(.relationship)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { first.waiterCount == 1 && opened.display.statusIDs == ["10"] }
        server.accept()
        let second = server.hold(.relationship)
        let refresh = Task { _ = await opened.model.refresh() }
        try await waitUntil { second.waiterCount == 1 }
        #expect(opened.model.store.followState == .unknown)

        first.open()
        try await waitUntil { opened.model.store.followState == .loadFailed }
        second.open()
        await refresh.value
        #expect(opened.model.store.followState == .following)
    }

    /// 棚を待っている間に、設定で出す棚を増やして頼み直しても、待つ長さは延ばさず、先に頼んでから`ResponseWait.limit`までにする。過ぎたあとに増やしたときは、投稿が届いたらすぐ出す。
    @Test(arguments: [Duration.seconds(3), ResponseWait.limit])
    func addingShelfWhileOpeningDoesNotExtendWait(after elapsed: Duration) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5]; $0.tags = ["scia"] }
        let posts = server.hold(.posts), pinned = server.hold(.pinned), tags = server.hold(.featuredTags)
        let opened = Opened(server) { $0.showsProfileFeaturedTags = false }
        opened.model.startIfNeeded()
        try await waitUntil { posts.waiterCount == 1 && pinned.waiterCount == 1 }
        opened.clock.advance(by: elapsed)
        opened.settings.showsProfileFeaturedTags = true
        try await waitUntil { tags.waiterCount == 1 }

        posts.open()
        if elapsed < ResponseWait.limit {
            try await opened.clock.advance(afterSleeping: ResponseWait.limit - elapsed)
        }
        try await waitUntil { opened.display.statusIDs == ["10"] }
        #expect(opened.model.shelves == ProfileModel.Shelves())
        pinned.open()
        tags.open()
        try await waitUntil { opened.model.shelves.pinned.map(\.id) == ["5"] && opened.model.shelves.featuredTags.map(\.name) == ["scia"] }
    }

    /// 読み込みが重なって、片方で棚を読めなくても、もう片方で読めた中身を持つ。読めたあとに読めなくても、読めなかったことにはしない。
    @Test(.requestPurpose(.action), arguments: [true, false], [true, false])
    func shelfIsKeptWhenOtherLoadFails(earlierFails: Bool, failsFirst: Bool) async throws {
        let server = ProfileServer { $0.pinned = [5] }
        let store = Opened(server).model.store
        func load(fails: Bool) async throws -> (gate: Gate, task: Task<Void, Never>) {
            if fails { server.refuse(.pinned) } else { server.accept() }
            let gate = server.hold(.pinned)
            let task = Task { _ = await store.loadProfile() }
            try await waitUntil { gate.waiterCount == 1 }
            return (gate, task)
        }
        let earlier = try await load(fails: earlierFails), later = try await load(fails: !earlierFails)
        let (failing, succeeding) = earlierFails ? (earlier, later) : (later, earlier)
        for (gate, task) in failsFirst ? [failing, succeeding] : [succeeding, failing] {
            gate.open()
            await task.value
        }
        #expect(store.pinned.map(\.id) == ["5"])
        #expect(store.failures[.pinned] == nil)
    }

    /// 応答を待っている間に、固定や注目のハッシュタグを外したら、外す前に頼んだ応答では棚を出さない。引いて頼み直すか、続けて変えて、外す前の応答を2つ待っていても同じ。
    /// - Parameter earlierLoads: 外す前に頼んだ読み込みが、それぞれ、中身を変えたあとのものか。
    @Test(.requestPurpose(.action), arguments: [true, false], [[false], [false, false], [false, true]])
    func shelfRequestedBeforeRemovalIsNotShown(removesPinned: Bool, earlierLoads: [Bool]) async throws {
        let server = ProfileServer { $0.pinned = [5]; $0.tags = ["scia"] }
        let part = removesPinned ? ProfileServer.Part.pinned : .featuredTags
        let before = server.hold(part)
        let store = Opened(server, of: "1").model.store
        var isShown: Bool { removesPinned ? !store.pinned.isEmpty : !store.featuredTags.isEmpty }
        let earlier = earlierLoads.map { afterChange in Task { await store.loadProfile(afterChange: afterChange) } }
        try await waitUntil { before.waiterCount >= earlierLoads.count }
        server.change { $0.pinned = []; $0.tags = [] }
        let after = server.hold(part)
        let reload = Task {
            if removesPinned { try await store.reloadPinned() } else { _ = await store.loadProfile([.featuredTags], afterChange: true) }
        }
        try await waitUntil { after.waiterCount == 1 }

        before.open()
        for load in earlier { _ = await load.value }
        #expect(!isShown)
        after.open()
        try await reload.value
        #expect(!isShown)
    }

    /// 固定を変えたあとの応答を読めなくても、投稿は待たせずに出す。変える前に頼んだ応答では出さない。
    @Test func failedPinnedReloadDoesNotDelayRows() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        let before = server.hold(.pinned)
        let opened = Opened(server, of: "1")
        opened.model.startIfNeeded()
        try await waitUntil { before.waiterCount == 1 }
        server.refuse(.pinned)
        server.release(.pinned)
        opened.model.statusDidSettle(.pin, try TimelineModelFixtures.status(5))
        try await waitUntil { server.requests(.pinned).count >= 2 }

        before.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10"])
        #expect(opened.model.shelves.pinned.isEmpty)
        #expect(opened.clock.sleeperCount == 0)
    }

    /// 自分のプロフィールに載せるものを変えたら、注目のハッシュタグと紹介しているユーザーの両方が届いてから、一度に替える。
    @Test(.requestPurpose(.action), arguments: [true, false])
    func changedShelvesAreReplacedTogether(tagsArriveFirst: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.tags = ["scia"]; $0.endorsed = ["3"] }
        let opened = Opened(server, of: "1"), model = opened.model
        try await opened.load()
        var shown: [[String]] = []
        model.onHeaderChange = { [unowned model] in
            let names = model.shelves.featuredTags.map(\.name) + model.shelves.endorsements.map(\.id)
            if shown.last != names { shown.append(names) }
        }
        server.change { $0.tags = ["swift"]; $0.endorsed = ["4"] }
        let late = server.hold(tagsArriveFirst ? .endorsements : .featuredTags)
        _ = try await opened.relationships.send(.endorse(true), to: "4")
        try await waitUntil { late.waiterCount == 1 }
        // 先に届いたほうを受け取り終えるよう、ほかの読み込みを何度か往復させる。
        for _ in 0..<10 { _ = await model.store.loadProfile([.account]) }

        late.open()
        try await opened.settle()
        #expect(shown == [["scia", "3"], ["swift", "4"]])
    }

    /// 載せるものを変えたあと、片方の棚を読めなければ、その棚を前のまま残し、読めたほうだけを替える。
    @Test(.requestPurpose(.action)) func changedShelfIsReplacedWhenOtherFails() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.tags = ["scia"]; $0.endorsed = ["3"] }
        let opened = Opened(server, of: "1")
        try await opened.load()
        server.change { $0.tags = ["swift"]; $0.endorsed = ["4"] }
        server.refuse(.endorsements)
        _ = try await opened.relationships.send(.endorse(true), to: "4")
        try await opened.settle()
        #expect(opened.model.shelves.featuredTags.map(\.name) == ["swift"])
        #expect(opened.model.shelves.endorsements.map(\.id) == ["3"])
    }

    /// 設定で2つの棚を出すようにしたら、両方が届いてから一緒に出す。1つずつ続けて出すようにしたときも、先に頼んだ応答だけでは出さない。
    @Test(arguments: [true, false])
    func shelvesAddedInSettingsAppearTogether(atOnce: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.tags = ["scia"]; $0.endorsed = ["3"] }
        let opened = Opened(server) { settings in
            settings.showsProfileFeaturedTags = false
            settings.showsProfileEndorsements = false
        }
        let model = opened.model
        try await opened.load()
        let tags = server.hold(.featuredTags), late = server.hold(.endorsements)
        opened.settings.showsProfileFeaturedTags = true
        if !atOnce { try await waitUntil { tags.waiterCount == 1 } }
        opened.settings.showsProfileEndorsements = true
        try await waitUntil { late.waiterCount == 1 }
        tags.open()
        // 先に届いたほうを受け取り終えるよう、ほかの読み込みを何度か往復させる。
        for _ in 0..<10 { _ = await model.store.loadProfile([.account]) }
        #expect(model.shelves.featuredTags.isEmpty)

        late.open()
        try await waitUntil { model.shelves.endorsements.map(\.id) == ["3"] }
        #expect(model.shelves.featuredTags.map(\.name) == ["scia"])
    }

    /// 設定で片方の棚を出すようにしたら、もう片方も再読み込みする。読めていなかった棚も、一緒に出る。
    @Test func addingShelfInSettingsReadsFailedShelfAgain() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.tags = ["scia"]; $0.endorsed = ["3"] }
        server.refuse(.featuredTags)
        let opened = Opened(server) { $0.showsProfileEndorsements = false }
        try await opened.load()
        #expect(opened.model.shelves == ProfileModel.Shelves())
        server.accept()

        opened.settings.showsProfileEndorsements = true
        try await waitUntil { opened.model.shelves.endorsements.map(\.id) == ["3"] }
        #expect(opened.model.shelves.featuredTags.map(\.name) == ["scia"])
    }

    // MARK: - 自動の読み込み

    /// 電波が戻ったら、読めなかった関係と続きだけを読む。読めている並びは読まない。読めなかった棚も、あとから現れて並んでいる投稿を押し下げるので読まない。
    @Test(arguments: [false, true])
    func recoveryReadsOnlyWhatFailed(olderFailed: Bool) async throws {
        let server = ProfileServer {
            $0.posts = Array((1...80).reversed())
            $0.pinned = [5]
            $0.tags = ["scia"]
            $0.endorsed = ["3"]
            $0.relationship = Relationship(id: "2", following: true)
        }
        server.refuse(.relationship, .pinned, .featuredTags, .endorsements, temporarily: true)
        let opened = Opened(server)
        try await opened.load()
        #expect(opened.model.store.followState == .loadFailed)
        if olderFailed {
            server.refuse(.posts, temporarily: true)
            opened.model.approachEnd()
            try await waitUntil { opened.display.footerState.failure != nil }
        }
        server.accept()
        let sent = server.requests.count

        opened.model.recover()
        try await opened.settle()
        let relationship = ProfileServer.Request(part: .relationship, purpose: .display), older = ProfileServer.Request(part: .posts, purpose: .display)
        #expect(Set(server.requests.dropFirst(sent)) == (olderFailed ? [relationship, older] : [relationship]))
        #expect(opened.model.store.followState == .following)
        #expect(opened.display.statusIDs.last == (olderFailed ? "1" : "41"))
        #expect(opened.model.shelves == ProfileModel.Shelves())
    }

    /// 「メディア」か絞り込みへ切り替えた先を読めず、前の並びが残っていれば、電波が戻っても切り替えた先を読まず、並びと末尾の失敗を残す。読むと、使う人の操作によらずに並びが入れ替わる。「再試行」を選択したら読む。
    /// 前の並びが0件なら、電波が戻ったときに読む。読めなかった関係は、どちらでも読む。
    /// - Parameter previous: 切り替える前に並んでいた投稿。
    @Test(arguments: [true, false], [[10], []])
    func recoveryAfterFailedSwitchKeepsPreviousRows(toMedia: Bool, previous: [Int]) async throws {
        let server = ProfileServer { $0.posts = previous; $0.relationship = Relationship(id: "2", following: true) }
        server.refuse(.relationship, temporarily: true)
        let opened = Opened(server)
        try await opened.load()
        let part = toMedia ? ProfileServer.Part.media : .posts
        server.refuse(part, temporarily: true)
        opened.switchTimeline(toMedia: toMedia)
        try await opened.settle()
        server.accept()
        server.change { $0.posts = [8]; $0.media = [8] }
        let sent = server.requests.count

        opened.model.recover()
        try await opened.settle()
        let relationship = ProfileServer.Request(part: .relationship, purpose: .display), switched = ProfileServer.Request(part: part, purpose: .display)
        #expect(Set(server.requests.dropFirst(sent)) == (previous.isEmpty ? [relationship, switched] : [relationship]))
        #expect(opened.model.store.followState == .following)
        #expect(opened.display.statusIDs == (previous.isEmpty ? ["8"] : ["10"]))
        #expect(opened.display.footerState.isFailed == !previous.isEmpty)

        opened.model.retry()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["8"])
    }

    /// 最初の投稿を待っている間に電波が戻っても、読めなかった棚は頼み直さず、関係だけを読む。
    @Test func recoveryWhileWaitingForRowsDoesNotReadShelves() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5]; $0.relationship = Relationship(id: "2", following: true) }
        server.refuse(.relationship, .pinned, .featuredTags, .endorsements, temporarily: true)
        let posts = server.hold(.posts)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        // ヘッダーを読み終えて、投稿の応答だけを待つ。
        try await waitUntil { posts.waiterCount == 1 && opened.tasks.runningCount == 1 }
        #expect(opened.model.store.followState == .loadFailed)
        server.accept()
        let pinned = server.hold(.pinned)
        let sent = server.requests.count

        opened.model.recover()
        try await waitUntil { opened.model.store.followState == .following }
        posts.open()
        try await waitUntil { !opened.display.entries.isEmpty || opened.clock.sleeperCount(remaining: ResponseWait.limit) == 1 }
        #expect(opened.display.statusIDs == ["10"])
        #expect(server.requests.dropFirst(sent).map(\.part) == [.relationship])
        pinned.open()
    }

    /// 何も読めなかったあとに電波が続けて2度戻っても、棚は1度だけ頼み直し、最初の並びは棚と一緒に出す。
    @Test func repeatedRecoveryShowsShelvesWithFirstRows() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        server.refuse(temporarily: true)
        let opened = Opened(server)
        try await opened.load()
        server.accept()
        let posts = server.hold(.posts), pinned = server.hold(.pinned)
        var firstShelves: ProfileModel.Shelves?
        opened.model.onFirstShown = { [unowned model = opened.model] in firstShelves = model.shelves }
        opened.model.recover()
        try await waitUntil { posts.waiterCount == 1 && pinned.waiterCount == 1 }

        opened.model.recover()
        pinned.open()
        try await waitUntil { !opened.model.store.pinned.isEmpty }
        posts.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10"])
        #expect(firstShelves?.pinned.map(\.id) == ["5"])
        #expect(server.requests(.pinned).count == 2)
    }

    /// 一度読めたヘッダーは、pull to refreshに失敗しても、電波が戻ったときに読まない。読めた分を自動で新しくはしない。
    @Test func loadedHeaderIsNotReadOnRecovery() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        let opened = Opened(server)
        try await opened.load()
        server.refuse(temporarily: true)
        _ = await opened.model.refresh()
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
        server.accept()
        let sent = server.requests.count

        opened.model.recover()
        try await opened.settle()
        #expect(server.requests.count == sent)
    }

    /// 投稿も棚も読めなかったあとに、電波が戻って自動で読むときも、引いて読むときも、投稿は棚の応答を待たずに出す。先に届いた棚は一緒に出す。
    /// 間に合わなかった棚は応答が届いても、タブか絞り込みを替えても出さず、並べ直しもしない。読んでいる投稿も、選択したタブも、下がるため。次に引いたときに出す。
    /// - Parameter toMedia: タブを替えるか。falseなら絞り込みを替える。
    @Test(arguments: [true, false], [true, false])
    func lateShelfAppearsOnlyWhenPulled(recovers: Bool, toMedia: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8]; $0.pinned = [5]; $0.tags = ["scia"] }
        server.refuse(temporarily: true)
        let opened = Opened(server)
        try await opened.load()
        opened.clock.advance(by: ResponseWait.limit)
        server.accept()
        let pinned = server.hold(.pinned), posts = server.hold(.posts)

        if recovers { opened.model.recover() } else { Task { _ = await opened.model.refresh() } }
        try await waitUntil { pinned.waiterCount == 1 && posts.waiterCount == 1 && !opened.model.store.featuredTags.isEmpty }
        posts.open()
        try await waitUntil { opened.display.statusIDs == ["10"] }
        #expect(opened.model.shelves.featuredTags.map(\.name) == ["scia"])
        #expect(opened.model.shelves.pinned.isEmpty)

        let showCount = opened.display.entriesCalls.count
        pinned.open()
        try await opened.settle()
        #expect(opened.model.shelves.pinned.isEmpty)
        #expect(opened.display.entriesCalls.count == showCount)
        opened.switchTimeline(toMedia: toMedia)
        try await opened.settle()
        #expect(opened.model.shelves.pinned.isEmpty)

        _ = await opened.model.refresh()
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
    }

    /// 間に合わなかった棚も引けば再読み込みし、名前や数などのほかの応答を待たず、棚の応答が届いたところで出す。引いている間にタブを替えても同じ。
    @Test(arguments: [true, false])
    func pulledShelfAppearsWhenItArrives(switches: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.media = [8]; $0.pinned = [5] }
        server.refuse(temporarily: true)
        let opened = Opened(server)
        try await opened.load()
        opened.clock.advance(by: ResponseWait.limit)
        server.accept()
        let late = server.hold(.pinned)
        opened.model.recover()
        try await waitUntil { opened.display.statusIDs == ["10"] }
        late.open()
        try await opened.settle()

        let pinned = server.hold(.pinned), account = server.hold(.account)
        Task { _ = await opened.model.refresh() }
        try await waitUntil { pinned.waiterCount == 1 && account.waiterCount == 1 }
        if switches {
            opened.model.select(.media)
            try await waitUntil { opened.display.statusIDs == ["8"] }
        }
        pinned.open()
        try await waitUntil { opened.model.shelves.pinned.map(\.id) == ["5"] }
        #expect(account.waiterCount == 1)
        account.open()
        try await opened.settle()
        #expect(opened.model.shelves.pinned.map(\.id) == ["5"])
    }

    /// 固定された投稿を棚に分けない設定でも、間に合わなかった分は、読んでいる投稿の上には足さず、絞り込みを替えても出さない。次に引いたときに先頭へ出す。
    @Test func latePinnedPostsAppearInTimelineOnlyWhenPulled() async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5] }
        server.refuse(temporarily: true)
        let opened = Opened(server) { $0.separatesProfilePinned = false }
        try await opened.load()
        opened.clock.advance(by: ResponseWait.limit)
        server.accept()
        let pinned = server.hold(.pinned)
        opened.model.recover()
        try await waitUntil { opened.display.statusIDs == ["10"] }

        pinned.open()
        try await opened.settle()
        #expect(opened.display.entries.map(\.id) == [.status("10")])
        opened.switchTimeline(toMedia: false)
        try await opened.settle()
        #expect(opened.display.entries.map(\.id) == [.status("10")])
        _ = await opened.model.refresh()
        #expect(opened.display.entries.map(\.id) == [.pinned("5"), .status("10")])
    }

    /// 投稿が並ぶのに間に合わなかった棚も、使う人が設定で出し直すか、自分の投稿の固定を変えたら、その応答が届いたところで出す。
    @Test(arguments: [true, false])
    func changingLateShelfShowsIt(inSettings: Bool) async throws {
        let server = ProfileServer { $0.posts = [10]; $0.pinned = [5]; $0.tags = ["scia"] }
        server.refuse()
        let opened = Opened(server, of: "1")
        try await opened.load()
        server.accept()
        let late = server.hold(inSettings ? .featuredTags : .pinned)
        Task { _ = await opened.model.refresh() }
        try await waitUntil { opened.display.statusIDs == ["10"] }
        late.open()
        try await opened.settle()
        #expect(inSettings ? opened.model.shelves.featuredTags.isEmpty : opened.model.shelves.pinned.isEmpty)

        if inSettings {
            opened.settings.showsProfileFeaturedTags = false
            try await waitUntil { !opened.model.store.featuredShelves.tags }
            opened.settings.showsProfileFeaturedTags = true
            try await waitUntil { opened.model.shelves.featuredTags.map(\.name) == ["scia"] }
        } else {
            server.change { $0.pinned = [6, 5] }
            opened.model.statusDidSettle(.pin, try TimelineModelFixtures.status(6))
            try await waitUntil { opened.model.shelves.pinned.map(\.id) == ["6", "5"] }
        }
    }

    /// 存在しない人のように、待っても直らない失敗なら、電波が戻っても読まない。読むたびに、失敗の表示が読み込み中と入れ替わる。
    @Test func permanentFailureIsNotReadOnRecovery() async throws {
        let server = ProfileServer()
        server.refuse()
        let opened = Opened(server)
        try await opened.load()
        let sent = server.requests.count

        opened.model.recover()
        #expect(opened.display.contentState.failure != nil)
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

    private var loggedOut: RequestAccount { RequestAccount(TimelineModelFixtures.credential(), isOtherAccount: false) }

    /// 応答を待っている途中に、ほかの応答でログアウトが分かったら、タブと理由を出し、待っていた応答は届いたところで出す。関係を読めなければ、フォローのボタンの場所を空けたままにせず、読めなかったことを出す。
    @Test(arguments: [true, false])
    func responsesArrivingAfterLogoutAreShown(relationshipFails: Bool) async throws {
        let server = ProfileServer { $0.posts = [10] }
        if relationshipFails { server.refuse(.relationship) }
        let relationship = server.hold(.relationship), posts = server.hold(.posts)
        let opened = Opened(server)
        var toldTabs = false
        opened.model.onHeaderChange = { [unowned model = opened.model] in toldTabs = model.showsTabs }
        opened.model.startIfNeeded()
        try await waitUntil { relationship.waiterCount == 1 && posts.waiterCount == 1 }
        #expect(!opened.model.showsTabs)

        opened.model.stopUntilLogin(as: loggedOut)
        #expect(toldTabs)
        #expect(opened.display.contentState == .failed(.loginRequired(loggedOut)))
        relationship.open()
        posts.open()
        try await opened.settle()
        #expect(opened.display.statusIDs == ["10"])
        #expect(opened.display.contentState == .loaded)
        #expect(opened.display.footerState == .failed(.loginRequired(loggedOut)))
        #expect(opened.model.store.followState == (relationshipFails ? .loadFailed : .notFollowing(locked: false)))
    }

    /// 引いて読んでいる途中にログアウトが分かっても、届いた新しい投稿は並べる。見せている間の新着は、もう読まない。
    @Test func newestArrivingAfterLogoutIsShown() async throws {
        let server = ProfileServer { $0.posts = [10] }
        let opened = Opened(server, readsNewWhileShown: true)
        try await opened.load()
        opened.model.setVisible(true)
        try await waitUntil { opened.clock.sleeperCount(remaining: pollingInterval) == 1 }
        server.change { $0.posts = [11, 10] }
        let posts = server.hold(.posts)
        let refresh = Task { await opened.model.refresh()?.reason }
        try await waitUntil { posts.waiterCount == 1 }

        opened.model.stopUntilLogin(as: loggedOut)
        posts.open()
        #expect(await refresh.value == nil)
        #expect(opened.display.statusIDs == ["11", "10"])
        try await opened.settle()
        let sent = server.requests.count
        opened.clock.advance(by: pollingInterval)
        #expect(opened.tasks.runningCount == 0)
        #expect(server.requests.count == sent)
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
        #expect(model.store.followState == .loadFailed)
    }

    /// 止まったあとにフォローを選択しても、できなかったことを伝える。
    @Test func followFailureIsReportedAfterStopping() async throws {
        let opened = Opened(ProfileServer { $0.posts = [10]; $0.relationship = Relationship(id: "2") })
        try await opened.load()
        var failures: [ActionFailure] = []
        opened.model.onFollowFailure = { failures.append($0) }
        opened.model.stopUntilLogin(as: loggedOut)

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

    /// 関係が届いたあとは、棚の応答が長引いてもそろっても、ヘッダーに出すものは変わらない。再描画すると、並んだばかりの行までレイアウトし直す。
    @Test func slowShelfDoesNotRedrawHeaderAfterRelationshipArrives() async throws {
        let server = ProfileServer { $0.relationship = Relationship(id: "2", following: true) }
        let pinned = server.hold(.pinned)
        let opened = Opened(server)
        opened.model.startIfNeeded()
        try await waitUntil { pinned.waiterCount == 1 && opened.model.store.pendingParts == [.pinned] }
        let changes = Mutex(0)
        withObservationTracking { _ = opened.model.isRelationshipSlow } onChange: { changes.withLock { $0 += 1 } }

        try await opened.clock.advance(by: slowDelay, afterSleeping: slowDelay)
        pinned.open()
        try await opened.settle()
        #expect(changes.withLock { $0 } == 0)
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

    /// 隠した棚は読まず、待ちもしない。開いているプロフィールで出すようにしたら、読んで出す。隠したら消す。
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
        /// 断るものと、断るときのステータス。
        var refused: [Part: Int] = [:]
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
    /// - Parameter temporarily: 待てば直る失敗にするか。`MastodonClient`が自分では再送しない500を返す。
    func refuse(_ parts: Part..., temporarily: Bool = false) {
        state.withLock { $0.refused = Dictionary(uniqueKeysWithValues: (parts.isEmpty ? Part.allCases : parts).map { ($0, temporarily ? 500 : 403) }) }
    }

    func accept() { state.withLock { $0.refused = [:] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let received = Request(part: Self.part(url.path(), items), query: Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }, purpose: RequestPurpose.current)
        let (gate, disconnects, refusal, contents) = state.withLock { state in
            state.requests.append(received)
            return (state.gates[received.part], state.disconnecting.contains(received.part), state.refused[received.part], state.contents)
        }
        if disconnects {
            // 別のタスクで待つと、呼び出し元の取り消しが届かない。
            try await Task { try await gate?.wait() }.value
            throw Disconnected()
        }
        try await gate?.wait()
        let body = refusal != nil ? Data(#"{"error":"This action is not allowed"}"#.utf8) : try Self.body(received, contents, accountID: url.pathComponents.dropFirst(4).first ?? "2")
        var headers = ["Content-Type": "application/json"]
        if received.part == .endorsements, contents.hasMoreEndorsed { headers["Link"] = #"<https://example.social/api/v1/accounts/1/endorsements?max_id=1>; rel="next""# }
        return (body, try #require(HTTPURLResponse(url: url, statusCode: refusal ?? 200, httpVersion: nil, headerFields: headers)))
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
