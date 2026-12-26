import Foundation
public import Observation
import os

/// プロフィールの画面のモデル。アカウント、ヘッダーの棚、投稿のタイムラインを読み、ヘッダーに出すものと、その下の並びを画面へ渡す。
/// 決まりはdocs/profile.mdと、docs/tabs.mdの「プロフィール」にある。
///
/// 並びと状態は`display`へ渡す。ヘッダーには、`store`の値（名前、数、フォローのボタンなど）と、`shelves`と`showsTabs`を出す。
/// - 最初の並びは、棚と、先頭の行のアバターが届くのを待って、棚とタブと一緒に出す。別々に出すと、投稿が2回に分けて現れたり、棚があとから並びを押し下げたりするため
/// - タブか絞り込みを替えても、新しいタイムラインが届くまで前の並びを残す
/// - 最初か続きの読み込みに失敗したままか、ヘッダーに読めなかったものがあれば、電波が戻ったときとレート制限が明けたときに、その分だけを読む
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
    public var isRelationshipSlow: Bool { isOpeningSlow && store.followState == .unknown }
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
    @ObservationIgnored private var hasStarted = false
    /// ヘッダーの棚を最後に頼んでから経った長さ。
    @ObservationIgnored private var timeSinceShelvesRequest: () -> Duration = { .zero }
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var isInForeground = true
    /// 見せている間、間隔をおいて新着を頼むタスク。
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    private let logger = SciaLog.logger(category: "profile")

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
        /// 読み込みの所有者。ほかのタイムラインに替えたら閉じ、遅れて届いた応答で並びを替えない。
        let tasks: TaskScope
        /// 最初のページと最新の読み込みを、頼まれた順に1つずつ走らせる。続きとギャップは通さない。新着を読んでいる間に末尾へ進んでも、続きを読むため。
        let loads: LoadQueue
        var firstPage = FirstPage.loading

        init(tab: ProfileTab, store: TimelineStore, tasks: TaskScope) {
            self.tab = tab
            self.store = store
            self.tasks = tasks
            loads = LoadQueue(tasks: tasks)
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
            loadHeader(.action, store.featuredShelves.parts)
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
    @discardableResult
    private func loadHeader(_ purpose: RequestPurpose, _ parts: Set<ProfilePart> = Set(ProfilePart.allCases)) -> Task<Void, Never>? {
        if !parts.isDisjoint(with: ProfilePart.shelves) { timeSinceShelvesRequest = stopwatch(on: clock) }
        return tasks.run(purpose) { [weak self] in
            guard let self else { return }
            for (part, error) in await store.loadProfile(parts) {
                logger.error("profile \(part.rawValue, privacy: .public) load failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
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
        if !showsTabs, shown != nil || selected.firstPage == .failed || tasks.isClosed { showsTabs = true }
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

    /// 設定の「プロフィール」の項目と、あとから届いた棚を、開いているプロフィールにも反映する。設定で出すようにした棚は、ここで読む。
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
                    let added = store.setFeaturedShelves(Self.featuredShelves(in: settings))
                    if !added.isEmpty { loadHeader(.display, added) }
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
            loadHeader(.action, [.account])
        case .endorsementsChanged where store.isMyself:
            loadHeader(.action, store.featuredShelves.parts)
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

    private func showGapStates() {
        guard let shown else { return }
        presenter.showGapStates(loading: shown.store.loadingGapIDs, failures: shown.store.gapFailures)
    }

    // MARK: - 最初のページ

    /// 選んでいるタイムラインの最初のページを読む。読み込み中と失敗は、前の並びが残っていれば末尾に、なければ中央に出す。
    @discardableResult
    private func loadFirstPage(_ purpose: RequestPurpose) -> Task<Void, Never>? {
        let feed = selected
        feed.firstPage = .loading
        if presenter.isEmpty {
            presenter.setContentState(.loading)
            presenter.setFooterState(.idle)
        } else {
            presenter.setFooterState(.loading)
        }
        return feed.loads.add(purpose) { [weak self] in await self?.readFirstPage(of: feed) }
    }

    private func readFirstPage(of feed: Feed) async {
        do {
            _ = try await feed.store.loadInitial()
            await finishTransition()
            if shown == nil {
                await waitForShelves()
                await waitForAvatars(of: feed)
                await finishTransition()
            }
            guard !feed.tasks.isClosed else { return }
            show(feed)
        } catch {
            handle(error, during: "loadInitial", of: feed) { failure in
                feed.firstPage = .failed
                if presenter.isEmpty {
                    presenter.setContentState(.failed(failure))
                } else {
                    presenter.setFooterState(.failed(failure))
                }
                // 読めなくても、ほかのタブへ切り替えられるようにする。
                updateHeader()
            }
        }
    }

    private func show(_ feed: Feed) {
        let isFirst = shown == nil
        shown = feed
        updateHeader()
        // 続きの読み込みを受け付けるのは、並びを渡すところからにする。ヘッダーを一覧の行として並べるUIでは、棚とタブだけを出した時点で、末尾に近づいたと伝わるため。
        feed.firstPage = .shown
        showRows(keeping: nil, keepsOffset: true, cause: .background, footer: .loaded(reachedEnd: feed.store.reachedEnd))
        presenter.setContentState(.loaded)
        logger.info("profile loadInitial done tab=\(feed.tab.rawValue, privacy: .public) count=\(feed.store.entries.count, privacy: .public)")
        if isFirst { onFirstShown?() }
    }

    private func finishTransition() async {
        await withCheckedContinuation { continuation in
            afterTransition { continuation.resume() }
        }
    }

    /// ヘッダーの棚を読み終えるまで待つ。頼んでから`ResponseWait.limit`がたったら、棚のどれかの応答が遅いだけで届いている投稿まで出せなくならないよう、待つのをやめる。あとから届いた棚は、並びを押し下げて現れる。
    private func waitForShelves() async {
        let limit = ResponseWait.limit - timeSinceShelvesRequest()
        guard limit > .zero, !store.isShelvesSettled else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [clock] in try? await clock.sleep(for: limit) }
            group.addTask { [store] in await store.waitForShelves() }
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
        selected.tasks.close()
        selected = Feed(tab: store.tab, store: timeline, tasks: tasks.child())
        presenter.startOver()
        loadFirstPage(.action)
    }

    // MARK: - 最新

    /// 一番新しい投稿より後の投稿を読んで足す。空のタイムラインなら、最新のページを読む。読めなければ、前の並びを残す。
    /// - Parameter header: 一緒に頼んだヘッダーの読み込み。読み終えてから並べる。
    /// - Returns: 投稿を読めなかった理由。
    private func readNewest(of feed: Feed, with header: Task<Void, Never>? = nil) async -> ErrorPresentation? {
        var failure: ErrorPresentation?
        do {
            let maxPages = Int(tuning.value(of: TuningCatalog.fillPageLimit))
            let added = try await feed.store.fillFromLatest(maxPages: maxPages) ?? []
            logger.info("profile read newest added=\(added.count, privacy: .public) gaps=\(feed.store.gaps.count, privacy: .public)")
        } catch {
            handle(error, during: "read newest", of: feed) { failure = $0 }
        }
        await header?.value
        guard !feed.tasks.isClosed else { return nil }
        showEntries(cause: .background, footer: presenter.footerKeepingOlderLoad(.loaded(reachedEnd: feed.store.reachedEnd)))
        return failure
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
        pollingTask?.cancel()
        pollingTask = nil
        selected.tasks.cancel(key: Self.pollKey)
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

    /// 最初のページを並べていなければ、その読み込みか、失敗の表示の再試行に任せる。
    private func readNewestWhileShown() -> Task<Void, Never>? {
        let feed = selected
        guard feed.firstPage == .shown else { return nil }
        return feed.loads.add(key: Self.pollKey, .display) { [weak self] in _ = await self?.readNewest(of: feed) }
    }

    // MARK: - 続き

    private func loadOlder(_ purpose: RequestPurpose) {
        let feed = selected
        guard feed.firstPage == .shown, !feed.tasks.isClosed, !presenter.isLoadingOlder, !feed.store.reachedEnd, !feed.store.isEmpty else { return }
        presenter.requestOlder()
        feed.tasks.run(purpose) { [weak self] in
            guard let self else { return }
            do {
                _ = try await presenter.loadRequestedOlder { try await feed.store.loadOlder() }
                guard !feed.tasks.isClosed else { return }
                showEntries(cause: .background, footer: .loaded(reachedEnd: feed.store.reachedEnd))
            } catch {
                handle(error, during: "loadOlder", of: feed) { presenter.setFooterState(.failed($0)) }
            }
        }
    }

    /// 失敗をログに残し、`show`で画面に出す。ほかのタイムラインに替えたあとか、止まったあとに届いたものは、もう画面に関係しない。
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
        watchOpening(loadHeader(.action))
        loadFirstPage(.action)
    }

    /// ヘッダーと最新の投稿を、両方読み終えるまで戻らない。最初の読み込みに失敗したままなら、ヘッダーと一緒に最初のページから読む。
    public func refresh() async -> ActionFailure? {
        guard hasStarted else { return nil }
        guard !tasks.isClosed else { return presenter.refreshFailureAfterLogout.map(ActionFailure.refresh) }
        logger.info("profile refresh")
        var failure: ErrorPresentation?
        let header = loadHeader(.action)
        let feed = selected
        let newest = feed.firstPage == .failed ? loadFirstPage(.action) : feed.loads.add(.action) { [weak self] in
            guard let self else { return }
            // 前に頼んだ最初のページを読めずに順番が来たら、最初のページから読む。
            if feed.firstPage == .shown {
                failure = await readNewest(of: feed, with: header)
            } else {
                await readFirstPage(of: feed)
            }
        }
        await newest?.value
        await header?.value
        return (failure ?? presenter.refreshFailureAfterLogout).map(ActionFailure.refresh)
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
        guard !feed.tasks.isClosed else {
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
            guard let self else { return }
            do {
                let added = try await presenter.loadRequestedGap(id) { try await feed.store.loadGap(id, from: direction) }
                guard !feed.tasks.isClosed else { return }
                showGapStates()
                guard added != nil else { return }
                showEntries(keeping: anchorID, cause: .background)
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
        if !store.failedParts.isEmpty { loadHeader(.display, store.failedParts) }
        if selected.firstPage == .failed {
            loadFirstPage(.display)
        } else if presenter.footerState.failure != nil {
            loadOlder(.display)
        }
    }

    public func stopUntilLogin(as account: RequestAccount) {
        guard !tasks.isClosed else { return }
        tasks.close()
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
