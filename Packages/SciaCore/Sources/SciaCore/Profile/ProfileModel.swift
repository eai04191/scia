import Foundation
public import Observation
import os

/// プロフィールの画面のモデル。アカウント、ヘッダーの棚、投稿のタイムラインを読み、ヘッダーに出すものと、その下の並びを画面へ渡す。
/// 決まりはdocs/profile.mdと、docs/tabs.mdの「プロフィール」にある。
///
/// 並びと状態は`display`へ渡す。ヘッダーには、`store`の値（名前、数、フォローのボタンなど）と、`shelves`と`showsTabs`を出す。
/// - 最初の並びは棚と、先頭の行のアバターが届くのを待って、棚とタブと一緒に出す。別々に出すと、投稿が2回に分けて現れたり、棚があとから並びを押し下げたりするため。読めずに頼み直した棚は待たない。間に合わなかった分は取り消し、次にpull to refreshするまで出さない
/// - タブか絞り込みを替えても、新しいタイムラインが届くまで前の並びを残す。読めなければ、前の並びに、替える前に頼んだ分を足す
/// - 最初か続きの読み込みに失敗したままか、ヘッダーに読めなかったものがあれば、電波が戻ったときとレート制限が明けたときに、待てば直る失敗の分だけを読む。棚は最初の並びも読めなかったときだけ読む。タブか絞り込みを替えた先は、前の並びが残っていれば読まない。読むと、使う人の操作によらずに並びが入れ替わるため
/// - 変わったフォロー、固定、注目のハッシュタグ、紹介しているユーザーと、編集した自分のプロフィールは、ほかの画面で変えたものも自分で反映する
@MainActor
@Observable
public final class ProfileModel {
    /// ヘッダーの下に並べる棚。どれも、空なら見出しごと出さない。
    public struct Shelves: Equatable, Sendable {
        /// 固定された投稿。設定で棚に分けないときは空で、「投稿」の並びの先頭に入る。
        public fileprivate(set) var pinned: [Status] = []
        /// 注目のハッシュタグ。
        public fileprivate(set) var featuredTags: [FeaturedTag] = []
        /// 紹介しているユーザーの、最初のページ。
        public fileprivate(set) var endorsements: [Account] = []
        /// 紹介しているユーザーに、`endorsements`より後の続きがある。
        public fileprivate(set) var hasMoreEndorsements = false
    }

    /// 名前、数、フォローのボタンなど、ヘッダーに出す値。
    public let store: ProfileStore
    /// 今の並びと一緒に出す棚。最初の並びを出すまでは空。
    public private(set) var shelves = Shelves()
    /// 「投稿」と「メディア」のタブを出すか。最初の並びを出したときと、読めなかったときにtrueになり、そのあとは戻らない。
    public private(set) var showsTabs = false
    /// 開いてからフォローの関係がなかなか届かない。フォローのボタンの中に、待っていることを出す。
    /// 関係が分かっていれば`isOpeningSlow`を読まない。読むと、棚の応答が長引いたときやそろったときにもヘッダーを再描画し、並んだばかりの行までレイアウトし直す。
    public var isRelationshipSlow: Bool { store.followState == .unknown && isOpeningSlow }
    /// 開いたときのヘッダーの読み込みが長引いている。
    private var isOpeningSlow = false
    /// 並びと状態を渡す画面。
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    /// ヘッダーを今の`shelves`と`showsTabs`に合わせるところで呼ぶ。つないだときと、どちらかが替わったときと、並びを渡す直前。並びと同じコマで替えられる。
    /// 並びを渡す直前には、棚の中身が同じでも呼ぶ。固定された投稿に出すフィルターの警告は、期限が切れると変わるため。
    @ObservationIgnored public var onHeaderChange: (() -> Void)? {
        didSet { onHeaderChange?() }
    }
    /// 最初の並びを渡した直後に呼ぶ。現れる動きを付けるのに使う。
    @ObservationIgnored public var onFirstShown: (() -> Void)?
    /// フォローのボタンで選択した変更を送れなかったときに呼ぶ。
    @ObservationIgnored public var onFollowFailure: ((ActionFailure) -> Void)?
    /// 画面遷移の最中なら、終わってから`work`を実行する。遷移の途中に行を作ると、メインスレッドが止まって動きが跳ぶため、UIが画面遷移に合わせて入れる。
    /// 並びはこれを待って渡すので、どんなときも`work`を必ず1度実行する。
    @ObservationIgnored public var afterTransition: (_ work: @escaping @MainActor () -> Void) -> Void = { $0() }

    private let settings: AppSettings
    private let tuning: TuningStore
    private let clock: any Clock<Duration>
    private let readsNewWhileShown: Bool
    private let presenter = TimelinePresenter()
    /// 読み込みの所有者。このモデルが解放されたときにも止まる。
    private let tasks: TaskScope
    /// フォローの変更と、読めなかった関係の再試行の所有者。トークンが無効と分かって読み込みを止めても閉じず、できなかったことを伝える。
    private let actions: TaskScope
    /// 選んでいるタイムライン。
    @ObservationIgnored private var selected: Feed
    /// 並べているタイムライン。タブか絞り込みを替えたら、新しいタイムラインが届くまで前のものを並べておく。最初の並びを出すまではnil。
    @ObservationIgnored private var shown: Feed?
    /// 最初のページが届き、最初の並びとして出すのを待っているタイムライン。待っている間にタブか絞り込みを替えても、替えた先が届くまでは、これを出す。
    @ObservationIgnored private var arrived: Feed?
    @ObservationIgnored private var hasStarted = false
    /// 開いてから経った長さ。
    @ObservationIgnored private var timeSinceOpening: () -> Duration = { .zero }
    /// 読めなかった棚を頼み直す処理の所有者。最初の並びを出したら閉じ、まだ届いていないものは取り消す。あとから現れると、投稿が下がるため。
    private let shelfRetries: TaskScope
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var isInForeground = true
    /// 見せている間、間隔をおいて新着を頼むタスク。
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    private let logger = SciaLog.logger(category: "profile")

    /// 並べているタイムラインに届いた分を、画面に足してよいか。替えた先を読んでいる間は、これから入れ替わるので足さない。替えた先を読めなければ、残った並びに足す。
    private var updatesShownRows: Bool { shown === selected || selected.firstPage == .failed }

    /// 見せている間に頼んだ新着の読み込みのキー。
    private static let pollKey = "poll"

    /// タイムライン1つ分。タブか絞り込みを替えるたびに作る。
    @MainActor
    private final class Feed {
        enum FirstPage {
            case loading
            case failed
            /// 読めて、並べた。
            case shown
        }

        let tab: ProfileTab
        let store: TimelineStore
        /// 読み込みの所有者。並べる見込みがなくなったら閉じ、遅れて届いた応答で並びを替えない。
        let tasks: TaskScope
        /// 最初のページと最新の読み込みを、頼まれた順に1つずつ走らせる。続きとギャップは通さない。新着を読んでいる間に末尾へ進んでも、続きを読むため。
        let loads: LoadQueue
        var firstPage = FirstPage.loading
        /// 最初のページの、最後に頼んだ読み込み。
        var firstPageLoad: Task<Void, Never>?
        /// タブと絞り込みが、このタイムラインを選んでいるか。
        private(set) var isSelected = true
        /// 読み込みを待っているpull to refreshを終わらせるもの。
        private var waits: [Int: AsyncStream<Void>.Continuation] = [:]
        private var lastWait = 0

        init(tab: ProfileTab, store: TimelineStore, tasks: TaskScope) {
            self.tab = tab
            self.store = store
            self.tasks = tasks
            loads = LoadQueue(tasks: tasks)
        }

        /// `load`が終わるまで待つ。その前に`endWaits()`を呼んだら、そこで待つのをやめる。
        func wait(for load: Task<Void, Never>?) async {
            guard isSelected, let load else { return }
            let (untilEnded, end) = AsyncStream.makeStream(of: Void.self)
            lastWait += 1
            let id = lastWait
            waits[id] = end
            Task(.withoutRequests) {
                await load.value
                end.finish()
            }
            for await _ in untilEnded {}
            waits[id] = nil
        }

        /// 読み込みを待っているpull to refreshを、そこで終わらせる。
        func endWaits() {
            for wait in waits.values { wait.finish() }
        }

        /// ほかのタイムラインに替えたときに呼ぶ。
        func deselect() {
            isSelected = false
            endWaits()
        }
    }

    /// `session`の部品で作り、`session`に登録する。
    /// - Parameters:
    ///   - account: 開くアカウント。読み終えるまでは、これまでに受け取ったもののうち一番新しいものを出す（docs/profile.mdの「開いたときに出すアカウント」）。
    ///   - readsNewWhileShown: 画面に出ている間、間隔をおいて新着を読むか。タブに置いたプロフィールではtrue、プッシュして開いたプロフィールではfalseにする。
    public convenience init(account: Account, session: AccountSession, readsNewWhileShown: Bool) {
        self.init(
            account: session.accounts.latest(of: account),
            myAccountID: session.credential.accountID,
            api: ProfileStore.API(client: session.client),
            relationships: session.relationships,
            settings: session.settings,
            tuning: session.tuning,
            clock: session.clock,
            readsNewWhileShown: readsNewWhileShown,
            tasks: session.tasks
        )
        session.register(self)
        session.statuses.register(self)
        session.hashtags.addListener(owner: self) { [weak self] event in
            guard let self, case .featuredChanged = event, store.isMyself else { return }
            loadHeader(.action, store.featuredShelves.parts, afterChange: true)
        }
    }

    /// - Parameter tasks: このモデルが始める処理の、親の所有者。
    init(
        account: Account,
        myAccountID: String,
        api: ProfileStore.API,
        relationships: AccountRelationships,
        settings: AppSettings,
        tuning: TuningStore,
        clock: any Clock<Duration>,
        readsNewWhileShown: Bool,
        tasks: TaskScope
    ) {
        store = ProfileStore(account: account, myAccountID: myAccountID, relationships: relationships, featuredShelves: Self.featuredShelves(in: settings), api: api)
        self.settings = settings
        self.tuning = tuning
        self.clock = clock
        self.readsNewWhileShown = readsNewWhileShown
        self.tasks = tasks.child()
        shelfRetries = self.tasks.child()
        actions = tasks.child()
        selected = Feed(tab: store.tab, store: store.timeline, tasks: self.tasks.child())
        relationships.addListener(owner: self, showing: { [account.id] }) { [weak self] event in
            self?.relationshipsDidChange(event)
        }
    }

    /// 画面を外したときに呼ぶ。読み込みを止め、以後の結果を捨てる。このモデルを手放しても止まる。
    public func stop() {
        tasks.close()
    }

    // MARK: - ヘッダー

    /// ヘッダーに出すものを読む。読めなかったものは、開いた時点の内容のまま残し、ログだけに残す。関係だけは、読めなかったことがフォローのボタンの場所に出る（docs/notices.md）。
    /// - Parameter afterChange: 中身か、設定で出す棚を変えたあとの読み込みか。変える前に頼んだ応答は使わず、`parts`の全部が届いてから一度に替える。
    @discardableResult
    private func loadHeader(_ purpose: RequestPurpose, _ parts: Set<ProfilePart> = Set(ProfilePart.allCases), afterChange: Bool = false) -> Task<Void, Never>? {
        tasks.run(purpose) { [weak self] in await self?.readHeader(parts, afterChange: afterChange) }
    }

    private func readHeader(_ parts: Set<ProfilePart>, afterChange: Bool = false) async {
        for (part, error) in await store.loadProfile(parts, afterChange: afterChange) where HTTPFailure(error) != nil {
            logger.error("profile \(part.rawValue, privacy: .public) load failed: \(SciaLog.describe(error), privacy: .public)")
        }
    }

    /// 最初の並びを読めなかったあとに、読めなかった棚を頼み直す。最初の並びは応答を待たず、出すまでに届いた分を一緒に出す。
    private func retryShelves(_ purpose: RequestPurpose, _ parts: Set<ProfilePart>) {
        let parts = parts.intersection(ProfilePart.shelves)
        guard !parts.isEmpty else { return }
        shelfRetries.run(purpose) { [weak self] in await self?.readHeader(parts) }
    }

    /// 開いたときのヘッダーの読み込みが長引いているかを見る。
    /// 相手がサーバーの応答に入らなかった（凍結や削除の予定で、Mastodonが返さない）ときは、関係は分からないまま残る。待っていることを出し続けないよう、読み込みが終わるまでを数える。
    private func watchOpening(_ header: Task<Void, Never>?) {
        // 一度読んだ関係はキャッシュしているので、開き直したときは待たない。
        guard store.followState == .unknown else { return }
        let activity = SlowActivity(clock: clock) { [tuning] in .seconds(tuning.value(of: TuningCatalog.profileRelationshipActivityDelay)) }
        activity.onSlowChange = { [weak self] in self?.isOpeningSlow = $0 }
        tasks.run(.display) { await activity.track { await header?.value } }
    }

    /// 棚とタブを、今の並びに合わせる。
    private func updateHeader() {
        let shelves = shown == nil ? Shelves() : loadedShelves
        if shelves != self.shelves { self.shelves = shelves }
        if !showsTabs, shown != nil || selected.firstPage == .failed || !tasks.isAccepting { showsTabs = true }
        onHeaderChange?()
    }

    /// 読めた棚のうち、設定で出すもの。
    private var loadedShelves: Shelves {
        var shelves = Shelves()
        if settings.separatesProfilePinned {
            shelves.pinned = store.pinned
        }
        if settings.showsProfileFeaturedTags {
            shelves.featuredTags = store.featuredTags
        }
        if settings.showsProfileEndorsements {
            shelves.endorsements = store.endorsements
            shelves.hasMoreEndorsements = store.hasMoreEndorsements
        }
        return shelves
    }

    private static func featuredShelves(in settings: AppSettings) -> ProfileStore.FeaturedShelves {
        ProfileStore.FeaturedShelves(tags: settings.showsProfileFeaturedTags, endorsements: settings.showsProfileEndorsements)
    }

    /// 設定の「プロフィール」の項目と、あとから届いた棚を、開いているプロフィールにも反映する。
    /// 設定で棚を出すようにしたら、出す棚をここで全部再読み込みする。続けて2つを出すようにしたときに、棚が1つずつ入って、投稿を何度も押し下げないようにするため。
    private func observeShelves() {
        withObservationTracking {
            _ = loadedShelves
            // 棚に分けない設定では、並びの先頭に出す。
            _ = store.pinned
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                self?.afterTransition { [weak self] in
                    guard let self else { return }
                    observeShelves()
                    let parts = store.setFeaturedShelves(Self.featuredShelves(in: settings))
                    if !parts.isEmpty { loadHeader(.display, parts, afterChange: true) }
                    showEntries(cause: .background)
                }
            }
        }
    }

    /// 関係の応答に入らないものを再読み込みする。フォローのボタンは、`store`が受け取って変える。
    private func relationshipsDidChange(_ event: AccountRelationships.Event) {
        switch event {
        case .followChanged(store.account.id):
            // フォローのAPIは関係だけを返すので、フォロワー数のためにアカウントを読む。
            loadHeader(.action, [.account], afterChange: true)
        case .endorsementsChanged where store.isMyself:
            loadHeader(.action, store.featuredShelves.parts, afterChange: true)
        case .updated, .sendingChanged, .followChanged, .settled, .endorsementsChanged, .domainChanged:
            break
        }
    }

    /// フォローのボタンを選択したときに呼ぶ。外すときと取り消すときは、先に`Confirmation.relationChange(_:acct:endorsed:)`で確かめる。変更は`FollowState.toggleChange`。
    public func toggleFollow() {
        // 送り終える前に画面を閉じても、最後まで送るよう、送り終えるまでモデルを手放さない。
        actions.run(.action) { [self] in
            do {
                try await store.toggleFollow()
            } catch is CancellationError {
                return
            } catch {
                onFollowFailure?(ActionFailure(title: UserRelationChange.follow.failureTitle, reason: ErrorPresentation(error), style: .alert))
            }
        }
    }

    /// 関係を読めなかったとき（`FollowState.loadFailed`）の、フォローのボタンの場所の再試行。また読めなければ、読めなかった表示のまま残る。
    public func reloadRelationship() {
        actions.run(.action) { [weak self] in
            guard let self, let error = await store.reloadRelationship() else { return }
            logger.error("profile relationship reload failed: \(SciaLog.describe(error), privacy: .public)")
        }
    }

    // MARK: - 並び

    private func entries(of feed: Feed) -> [TimelineEntry] {
        // 固定された投稿は下にも並ぶので、IDの違う行にする。
        let pinned = feed.tab == .posts && !settings.separatesProfilePinned ? store.pinned : []
        return pinned.map(TimelineEntry.pinned) + feed.store.entries
    }

    /// 今の並びを、棚とタブと一緒に渡す。最初の並びを出すまでは、何も渡さない。
    private func showEntries(keeping anchorID: TimelineEntry.ID? = nil, keepsOffset: Bool = false, cause: TimelineChangeCause, footer: TimelineFooterState? = nil) {
        updateHeader()
        showRows(keeping: anchorID, keepsOffset: keepsOffset, cause: cause, footer: footer)
    }

    private func showRows(keeping anchorID: TimelineEntry.ID?, keepsOffset: Bool, cause: TimelineChangeCause, footer: TimelineFooterState?) {
        guard let shown else { return }
        showGapStates()
        presenter.show(entries(of: shown), keeping: anchorID, keepsOffset: keepsOffset, cause: cause, footer: footer)
    }

    /// 替えた先を読んでいる間は、残っている前の並びのギャップを、どれも選択する前の表示にする。
    private func showGapStates() {
        guard let shown else { return }
        presenter.showGapStates(loading: updatesShownRows ? shown.store.loadingGapIDs : [], failures: updatesShownRows ? shown.store.gapFailures : [:])
    }

    // MARK: - 最初のページ

    /// 選んでいるタイムラインの最初のページを読む。読み込み中と失敗は、前の並びが残っていれば末尾に、なければ中央に出す。
    private func loadFirstPage(_ purpose: RequestPurpose) {
        let feed = selected
        feed.firstPage = .loading
        if presenter.isEmpty {
            presenter.setContentState(.loading)
            presenter.setFooterState(.idle)
        } else {
            presenter.setFooterState(.loading)
        }
        feed.firstPageLoad = feed.loads.add(purpose) { [weak self] in await self?.readFirstPage(of: feed) }
        // ログアウトされて止まったあとは、頼めない。
        if feed.firstPageLoad == nil { feed.firstPage = .failed }
    }

    private func readFirstPage(of feed: Feed) async {
        do {
            _ = try await feed.store.loadInitial()
            await finishTransition()
            guard !feed.tasks.isClosed else { return }
            if shown == nil {
                if arrived !== feed { arrived?.tasks.close() }
                arrived = feed
                // 並べるまでは中央に読み込み中と出したままにするので、pull to refreshはここで終わらせる。
                feed.endWaits()
                await waitForShelves()
                await waitForAvatars(of: feed)
                await finishTransition()
            }
            guard !feed.tasks.isClosed else { return }
            show(feed)
        } catch {
            handle(error, during: "loadInitial", of: feed) { failure in
                feed.firstPage = .failed
                // 替えた先を読んでいる間に、残っている前のタイムラインに届いていた分を並べる。
                if shown != nil { showEntries(cause: .background) }
                if presenter.isEmpty {
                    presenter.setContentState(.failed(failure))
                } else {
                    presenter.setContentState(.loaded)
                    presenter.setFooterState(.failed(failure))
                }
                // 読めなくても、ほかのタブへ切り替えられるようにする。
                updateHeader()
            }
        }
    }

    private func show(_ feed: Feed) {
        let isFirst = shown == nil
        // 並べるのを待っている間に替えていたら、中央に出していた替えた先の状態を、末尾に移す。
        let footer: TimelineFooterState = if feed.isSelected {
            .loaded(reachedEnd: feed.store.reachedEnd)
        } else if let failure = presenter.contentState.failure {
            .failed(failure)
        } else {
            .loading
        }
        if shown !== feed { shown?.tasks.close() }
        shown = feed
        arrived = nil
        shelfRetries.close()
        updateHeader()
        // 続きの読み込みを受け付けるのは、並びを渡すところからにする。ヘッダーを一覧の行として並べるUIでは、棚とタブだけを出した時点で、末尾に近づいたと伝わるため。
        feed.firstPage = .shown
        showRows(keeping: nil, keepsOffset: true, cause: .background, footer: footer)
        presenter.setContentState(.loaded)
        logger.info("profile loadInitial done tab=\(feed.tab.rawValue, privacy: .public) count=\(feed.store.entries.count, privacy: .public)")
        if isFirst { onFirstShown?() }
    }

    private func finishTransition() async {
        await withCheckedContinuation { continuation in
            afterTransition { continuation.resume() }
        }
    }

    /// 最初の並びと一緒に出す棚を待つ。開いてから`ResponseWait.limit`がたったら、棚のどれかの応答が遅いだけで届いている投稿まで出せなくならないよう、待つのをやめる。
    /// 開いたときに頼んで、あとから届いた棚は、並びを押し下げて現れる。読めずに頼み直した棚は待たない。
    private func waitForShelves() async {
        await wait(within: ResponseWait.limit - timeSinceOpening()) { [store] in store.isShelvesSettled }
    }

    /// `condition`がtrueになるまで、`limit`を上限に待つ。
    private func wait(within limit: Duration, until condition: @escaping @MainActor @Sendable () -> Bool) async {
        guard limit > .zero, !condition() else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [clock] in try? await clock.sleep(for: limit) }
            group.addTask { for await isMet in Observations(condition) where isMet { return } }
            await group.next()
            group.cancelAll()
        }
    }

    /// 先頭の行のアバターを、上限まで待つ。1画面に収まる行の数より多めにする。全部を待つと、画面の外の行のアバターまで待たされる。
    private func waitForAvatars(of feed: Feed) async {
        let limit = Duration.seconds(tuning.value(of: TuningCatalog.profileAvatarWait))
        await display?.waitForAvatars(of: { Array(entries(of: feed).prefix(12)) }, within: limit)
    }

    // MARK: - タイムラインの切り替え

    /// タブを選択したときに呼ぶ。今のタブなら何もしない。
    public func select(_ tab: ProfileTab) {
        replaceTimeline(with: store.select(tab))
    }

    /// 「投稿」の絞り込みを選択したときに呼ぶ。
    public func setPostsFilter(_ filter: ProfilePostsFilter) {
        replaceTimeline(with: store.setPostsFilter(filter))
    }

    private func replaceTimeline(with timeline: TimelineStore?) {
        guard let timeline else { return }
        selected.deselect()
        // 並べているタイムラインの読み込みは続ける。替えた先を読めなければ、残った並びに足す。
        if selected !== shown, selected !== arrived { selected.tasks.close() }
        selected = Feed(tab: store.tab, store: timeline, tasks: tasks.child())
        presenter.startOver()
        loadFirstPage(.action)
    }

    // MARK: - 最新

    /// 一番新しい投稿より後の投稿を読む。空のタイムラインなら、最新のページを読む。読んだ分は`showNewest(of:)`で並べる。
    /// - Returns: 足した投稿の数と、投稿を読めなかった理由。
    private func readNewest(of feed: Feed) async -> (addedCount: Int, failure: ErrorPresentation?) {
        var failure: ErrorPresentation?
        var addedCount = 0
        do {
            let maxPages = Int(tuning.value(of: TuningCatalog.fillPageLimit))
            addedCount = try await feed.store.fillFromLatest(maxPages: maxPages)?.count ?? 0
            logger.info("profile read newest added=\(addedCount, privacy: .public) gaps=\(feed.store.gaps.count, privacy: .public)")
        } catch {
            handle(error, during: "read newest", of: feed) { failure = $0 }
        }
        return (addedCount, failure)
    }

    /// 読んだ新しい投稿を足して並べる。読めなかったときも、前の並びのまま渡す。
    private func showNewest(of feed: Feed) {
        showLoaded(in: feed, footer: presenter.footerKeepingOlderLoad(.loaded(reachedEnd: feed.store.reachedEnd)))
    }

    /// `feed`に届いた分を並べる。ほかのタイムラインに替えたあとなら、末尾は替えた先のものなので変えない。
    private func showLoaded(in feed: Feed, keeping anchorID: TimelineEntry.ID? = nil, footer: TimelineFooterState? = nil) {
        guard feed === shown, updatesShownRows, !feed.tasks.isClosed else { return }
        showEntries(keeping: anchorID, cause: .background, footer: feed.isSelected ? footer : nil)
    }

    /// アプリがバックグラウンドに入ったときに呼ぶ。戻るまで、新着を読まない。
    /// OSがバックグラウンドでアプリを止めるプラットフォーム（iOS）だけが呼び、止めないプラットフォーム（macOS）では呼ばない。呼ばなければ、見せている間は読み続ける。
    public func enterBackground() {
        isInForeground = false
        restartPolling()
    }

    /// アプリに戻ったときに呼ぶ。見せているままなら、離れていた間の新着を読む。`enterBackground()`を呼んだUIだけが呼ぶ。
    public func enterForeground() {
        isInForeground = true
        restartPolling()
    }

    /// 見せていればすぐ新着を読み、そのあとは間隔をおいて読む。見せていなければ、読んでいる途中のものも止める。
    private func restartPolling() {
        stopPolling()
        selected.tasks.cancel(key: Self.pollKey)
        shown?.tasks.cancel(key: Self.pollKey)
        guard readsNewWhileShown, isVisible, isInForeground else { return }
        // 使う人の操作によらず送るので、レート制限で止められている間は送らない。
        pollingTask = tasks.run(.display) { [weak self, clock, tuning] in
            while !Task.isCancelled {
                let reading = self?.readNewestWhileShown()
                await reading?.value
                guard (try? await clock.sleep(for: .seconds(tuning.value(of: TuningCatalog.shownFeedPollingInterval)))) != nil else { return }
            }
        }
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    /// 最初のページを並べていなければ、その読み込みか、失敗の表示の再試行に任せる。
    private func readNewestWhileShown() -> Task<Void, Never>? {
        let feed = selected
        guard feed.firstPage == .shown else { return nil }
        return feed.loads.add(key: Self.pollKey, .display) { [weak self] in
            _ = await self?.readNewest(of: feed)
            self?.showNewest(of: feed)
        }
    }

    // MARK: - 続き

    private func loadOlder(_ purpose: RequestPurpose) {
        let feed = selected
        guard feed.firstPage == .shown, feed.tasks.isAccepting, !presenter.isLoadingOlder, !feed.store.reachedEnd, !feed.store.isEmpty else { return }
        presenter.requestOlder()
        feed.tasks.run(purpose) { [weak self] in
            // 走り出す前に替えたら、読まない。
            guard let self, feed.isSelected else { return }
            do {
                _ = try await presenter.loadRequestedOlder { try await feed.store.loadOlder() }
                showLoaded(in: feed, footer: .loaded(reachedEnd: feed.store.reachedEnd))
            } catch {
                handle(error, during: "loadOlder", of: feed) {
                    if feed.isSelected { presenter.setFooterState(.failed($0)) }
                }
            }
        }
    }

    /// 失敗をログに残し、`show`で画面に出す。並べる見込みのなくなったタイムラインのものと、止まったあとに届いたものは、もう画面に関係しない。
    private func handle(_ error: any Error, during operation: String, of feed: Feed, show: (ErrorPresentation) -> Void) {
        guard !feed.tasks.isClosed, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        logger.error("profile \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

extension ProfileModel: TimelineModel {
    public var filtering: StatusFiltering? { store.filtering }

    public func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        observeShelves()
        timeSinceOpening = stopwatch(on: clock)
        watchOpening(loadHeader(.action))
        loadFirstPage(.action)
    }

    /// 最新の投稿とヘッダーを読む。新しい投稿は、ヘッダーを待たずに、届いたところで並べる。両方読み終えたら戻る。
    /// - 最初の並びを出す前なら、何も頼まずにすぐ戻る。頼んだ読み込みは続き、並ぶか、読めなかったことが出る
    /// - 最初のページを読めなかったままなら、投稿が届くか、また読めないと分かったところで戻る。ヘッダーの応答は待たない。棚が届くまで投稿を並べないときも、その間は中央に読み込み中と出ているので、待たずに戻る
    /// - 途中でタイムラインを替えたら、投稿を待つのをやめ、読めなかったことも渡さない
    public func refresh() async -> ActionFailure? {
        guard hasStarted else { return nil }
        guard tasks.isAccepting else { return presenter.refreshFailureAfterLogout.map(ActionFailure.refresh) }
        logger.info("profile refresh")
        let feed = selected
        switch feed.firstPage {
        case .loading where shown == nil:
            return nil
        case .failed:
            let parts = Set(ProfilePart.allCases).subtracting(store.pendingParts)
            loadHeader(.action, parts.intersection([.account, .relationship]))
            if shown == nil { retryShelves(.action, parts.intersection(store.failures.keys)) }
            loadFirstPage(.action)
            await feed.wait(for: feed.firstPageLoad)
            return feed.firstPage == .shown ? nil : presenter.refreshFailureAfterLogout.map(ActionFailure.refresh)
        case .loading, .shown:
            break
        }

        var hasReadHeader = false
        let header = tasks.run(.action) { [weak self] in
            await self?.readHeader(Set(ProfilePart.allCases))
            hasReadHeader = true
        }
        var failure: ErrorPresentation?
        var hasReadNewest = false
        var showsNewestAtEnd = false
        if feed.firstPage == .loading {
            await feed.wait(for: feed.firstPageLoad)
            hasReadNewest = feed.firstPage == .shown
        } else {
            var hasNewRows = false
            let newest = feed.loads.add(.action) { [weak self] in
                guard let self else { return }
                let result = await readNewest(of: feed)
                failure = result.failure
                hasReadNewest = failure == nil
                hasNewRows = result.addedCount > 0
                // 待っている間に替えたら、もう待っていないので、ここで並べる。
                if !feed.isSelected { showNewest(of: feed) }
            }
            await feed.wait(for: newest)
            // 並べると、引いて離したあとの戻る動きがそこで速くなるので、新しい投稿がなければ、閉じるときまで並べ直さない。
            if feed.isSelected, hasNewRows { showNewest(of: feed) }
            // 並べてから間が空いたら、閉じるときにもう一度並べ直す。並べ直して始まる一番上への短い動きで、更新コントロールも閉じる。
            showsNewestAtEnd = !hasNewRows || !hasReadHeader
        }
        // ヘッダーも読み終えていれば、待つ処理を挟まずに戻る。並べてから更新コントロールを閉じるまでに、間を空けないため。
        if !hasReadHeader { await header?.value }
        if showsNewestAtEnd, feed.isSelected { showNewest(of: feed) }
        if hasReadNewest { return nil }
        return (presenter.refreshFailureAfterLogout ?? (feed.isSelected ? failure : nil)).map(ActionFailure.refresh)
    }

    public func retry() {
        guard selected.firstPage != .loading else { return }
        if selected.firstPage == .failed || selected.store.isEmpty {
            loadFirstPage(.action)
        } else {
            loadOlder(.action)
        }
    }

    /// 前に続きを読めなくても、末尾に近い行がまた画面に出たら読む。
    public func approachEnd() {
        loadOlder(.display)
    }

    /// 1回で読めなかった分のギャップを、選択したときだけ読む。ログアウトされて止まっていれば、その行に理由を出す。
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {
        let feed = selected
        guard feed.tasks.isAccepting else {
            presenter.showLoginRequired(forGap: id)
            return
        }
        let entries = entries(of: feed)
        guard feed.firstPage == .shown, !presenter.isLoadingGap(id), let index = entries.firstIndex(where: { $0.id == .gap(id) }) else { return }
        let neighborIndex = direction == .fromOlder ? entries.index(after: index) : entries.index(before: index)
        let anchorID = entries.indices.contains(neighborIndex) ? entries[neighborIndex].id : nil
        presenter.requestGap(id)
        showGapStates()
        feed.tasks.run(.action) { [weak self] in
            // 走り出す前に替えたら、読まない。
            guard let self, feed.isSelected else { return }
            do {
                let added = try await presenter.loadRequestedGap(id) { try await feed.store.loadGap(id, from: direction) }
                guard !feed.tasks.isClosed else { return }
                showGapStates()
                guard added != nil else { return }
                showLoaded(in: feed, keeping: anchorID)
            } catch {
                handle(error, during: "loadGap", of: feed) { _ in showGapStates() }
            }
        }
    }

    public func setVisible(_ isVisible: Bool) {
        guard self.isVisible != isVisible else { return }
        self.isVisible = isVisible
        restartPolling()
    }
}

extension ProfileModel: SessionList {
    public func recover() {
        let parts = Set(store.failures.filter(\.value.isTemporary).keys).subtracting(store.pendingParts)
        let header = parts.subtracting(ProfilePart.shelves)
        if !header.isEmpty { loadHeader(.display, header) }
        if selected.firstPage == .failed {
            // 前の並びが残っているか、これから出るときに読むと、使う人の操作によらずに、読んでいる並びが入れ替わる。
            guard presenter.isEmpty, arrived == nil, presenter.contentState.failure?.isTemporary == true else { return }
            // 棚は最初の並びも読めなかったときだけ、一緒に読む。並んだあとに読むと、使う人の操作によらずに棚が現れて、読んでいる行を押し下げる。
            if shown == nil { retryShelves(.display, parts) }
            loadFirstPage(.display)
        } else if presenter.footerState.failure?.isTemporary == true {
            loadOlder(.display)
        }
    }

    public func stopUntilLogin(as account: RequestAccount) {
        guard tasks.isAccepting else { return }
        tasks.stopAccepting()
        stopPolling()
        store.stopLoading()
        updateHeader()
        presenter.showLoginRequired(for: account)
    }
}

extension ProfileModel: SessionStatusList {
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard store.updateStatus(id, transform) else { return }
        showEntries(cause: .background)
    }

    public func removeStatus(_ id: Status.ID) {
        guard store.removeStatus(id) else { return }
        showEntries(cause: .userAction)
    }

    /// 固定したか外したら、固定された投稿を再読み込みする。外した投稿は、使う人の操作の結果なので、閉じる動きで消す。
    /// 読めなければ、前の固定された投稿を残す。固定の操作はできているので、失敗を出さない。
    public func statusDidSettle(_ action: StatusInteractions.Action, _ status: Status) {
        guard action == .pin, store.isMyself else { return }
        tasks.run(.action) { [weak self] in
            guard let self else { return }
            do {
                try await store.reloadPinned()
                afterTransition { [weak self] in self?.showEntries(cause: .userAction) }
            } catch {
                logger.error("profile pinned reload failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    public func accountWasEdited(_ account: Account) {
        store.apply(edited: account)
    }
}
