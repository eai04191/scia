public import Foundation
import os
import Synchronization

/// ホームや公開タイムラインの読み込み、ストリーミング、既読位置、ポーリング、補完、新着の挿入の予約を受け持ち、結果をタイムラインの画面（`TimelineDisplay`）へ命令として伝える。
/// タブのタイムラインのほか、開いたタイムラインにプッシュするハッシュタグのタイムラインにも使う。
@MainActor
public final class FeedTimelineModel {
    /// 1回に読む件数。APIの上限が40件。
    public static let pageSize = 40

    public let feed: TimelineFeed
    /// このタイムラインで当てるサーバーのフィルター。画面の警告の折りたたみにも同じものを使う。
    public let filtering: StatusFiltering
    /// 結果を伝えるタイムラインの画面。
    public weak var display: (any TimelineDisplay)?
    /// タイムラインでpull to refreshしたときに見せる、ストリーミングの状態の表示。
    public weak var streamingStatus: (any StreamingStatusDisplay)?
    private let store: TimelineStore
    private let client: MastodonClient
    private let streamingHub: StreamingHub
    private let tuning: TuningStore
    private let backgroundTime: @MainActor (String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void
    private let logger = SciaLog.logger(category: "timeline")
    /// このタイムラインが始めた処理の持ち主。セッションの持ち主の子で、セッションを閉じたときにも閉じる。
    private let tasks: TaskScope
    /// 走り終えていない読み込みなどの処理の数。止めたものも、取り消しを受けて戻り切るまで数える。止めたあとに何も起きないことを、テストが確かめるのに使う。
    public var runningTaskCount: Int { tasks.runningCount }
    /// 新着をまとめて挿入する間隔、ポーリング、作り直しの再読み込みを待つ時計。テストでは手で進める時計に替える。
    public let clock: any Clock<Duration>
    /// 補完を終えた日時、新着の届いた日時、ダミーの投稿の日時に使う今の日付。テストでは決まった日付に替える。
    public let now: () -> Date
    public var isStopped: Bool { tasks.isClosed }
    /// タイムライン全体の状態。失敗したままなら、電波の回復やpull to refreshでやり直す。
    public private(set) var contentState = TimelineContentState.loaded
    /// 末尾の読み込みの状態。失敗したままなら、電波の回復でやり直す。
    public private(set) var footerState = TimelineFooterState.idle
    /// 設定で無効にしているか、サーバーが読ませない。購読せず、有効に戻したら再接続して、無効だった間を補う。
    private var isDisabled: Bool { isDisabledInSettings || isUnavailable }
    private var isDisabledInSettings = false
    /// サーバーがこのタイムラインを読ませない。読まず、購読もせず、読めないと出す（docs/tabs.md）。
    private var isUnavailable = false
    private var hasStarted = false
    /// タイムラインのストリームの購読。読み込みが済んでから申し込み、止めるときやバックグラウンドではやめる。
    private var streamingSubscription: StreamingHub.Subscription?
    public var isSubscribedToStreaming: Bool { streamingSubscription != nil }
    /// 切れていた間の投稿を読む補完の状態。ストリーミングの状態と並べて、pull to refreshしたときに見せる。
    private var catchUp = CatchUpStatus()
    /// ストリーミングで届いた新着の流れの速さ。pull to refreshしたときに見せる。
    private var arrivalRate = ArrivalRate()
    /// 最初の読み込みが済んだ。空のホームでも、済んでいればつなぐ。
    private var hasLoadedInitial = false
    /// 最初の読み込みを終えたときに、成功しても失敗しても1回だけ呼ぶ。起動したときに、ほかの通信をホームを出すまで待たせるのに使う。
    public var onInitialLoadFinished: (@MainActor () -> Void)?
    /// バックグラウンドでは接続しない。最初の読み込みの途中でバックグラウンドへ入っても、読み込み後につながないようにする。
    private var isInForeground = true
    /// 近づいたときの自動の読み込みに失敗した、または進まなかったギャップ。再読み込みし続けないよう、タップされるまで自動では読まない。
    private var autoLoadFailedGapIDs: Set<String> = []
    /// 既読位置を保存する。既読位置のないタイムラインではnil。
    private var readPosition: ReadPositionSaver?
    /// 新着を挿入するタイミングが来たが、スクロールなどの操作中なので、終わるのを待っている。
    private var isWaitingForInteractionToSettle = false
    #if DEBUG
    /// 新着の挿入を保留しているか。デバッグURL（`scia-debug://arrivals/hold`）で切り替える。
    public var isHoldingArrivals: @MainActor () -> Bool = { false }
    /// 新着の挿入を保留している間に、補完を見送った。保留を解いたときに補完する。
    private var isFillHeld = false
    #endif
    /// サーバーがホームを作り直している最中だったので、時間をおいて補完を再読み込みする。再読み込みするまで次は予約しない。
    private var regeneratingRetryTask: Task<Void, Never>?
    /// 画面が前に出ている。ストリームでは足りないタイムラインは、前に出ている間だけ新着を再読み込みする。
    private var isShown = false
    /// 前に出ている間に新着を再読み込みする繰り返し。
    private var pollingTask: Task<Void, Never>?
    /// 走っている補完の数と、すべて終わるのを待っているpull to refresh。
    private var activeFills = 0
    /// バックグラウンドから戻ってから、切れていた間の補完を終えるまで。最上部にいても追従せず、一番上に見えていた行の位置を保つ。
    /// 戻ってから始めた補完があり、走っている補完がすべて終わり、その間に届いた新着も挿入し終えたら解く。決まりはdocs/vision.mdの「タイムラインの動き」にある。
    private var keepsPositionAfterResume = false
    private var hasStartedFillAfterResume = false
    private var fillWaiters: [CheckedContinuation<Void, Never>] = []
    /// 走っている補完が終わるのを待っている、pull to refreshの数。テストで、待ち始めたことを時間を待たずに確かめる。
    public var fillWaiterCount: Int { fillWaiters.count }

    /// - Parameter backgroundTime: バックグラウンドで既読位置を保存し終えるまで、アプリを止めないよう頼む。頼んで、終えるときに呼ぶものを返す。OSが与えた時間が尽きたら、頼みを終えて`onExpire`を呼ぶ。
    ///   OSがバックグラウンドでアプリを止めるUI（iOS）が渡す。止めないUI（macOS）では省き、頼まない。
    public init(
        feed: TimelineFeed,
        client: MastodonClient,
        streamingHub: StreamingHub,
        tuning: TuningStore,
        clock: any Clock<Duration>,
        now: @escaping () -> Date,
        backgroundTime: @escaping @MainActor (String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void = { _, _ in {} },
        tasks: TaskScope
    ) {
        self.tasks = tasks
        self.clock = clock
        self.now = now
        let filtering = StatusFiltering(context: feed.filterContext, myAccountID: client.credential.accountID)
        self.filtering = filtering
        store = TimelineStore(pageSize: Self.pageSize, initialPageSize: feed.initialPageSize, filtering: filtering) { query in
            try await feed.page(query, from: client)
        }
        self.feed = feed
        self.client = client
        self.streamingHub = streamingHub
        self.tuning = tuning
        self.backgroundTime = backgroundTime
        readPosition = feed.marker.map { marker in
            ReadPositionSaver(
                name: marker.rawValue,
                tasks: tasks,
                clock: clock,
                tuning: tuning,
                backgroundTime: backgroundTime,
                readIDToSave: { [weak self] in self?.store.readIDToSave },
                save: { id in try await client.saveMarker(for: marker, lastReadID: id) },
                markSaved: { [weak self] id in self?.store.markSaved(id) },
                isUserInteracting: { [weak self] in self?.display?.isUserInteracting == true },
                onFailure: { [weak self] error in self?.handle(error, during: "marker save") { _ in } }
            )
        }
        tasks.onClose { [weak self] in self?.didStop() }
    }

    /// - Parameter purpose: 使う人が開いたり再試行を選択したりしたときは`.action`。電波の回復などでやり直すときは`.display`。レート制限で止められている間は送らない。
    public func start(purpose: RequestPurpose) {
        guard !isStopped else { return }
        hasStarted = true
        guard !isUnavailable else {
            setContentState(.unavailable)
            return
        }
        setContentState(.loading)
        // 起動したときは、画面を組み立ててメインスレッドが空くのを待たずに読み始める。表示までの待ちが、組み立てと通信の和にならないようにするため。
        tasks.runImmediately(purpose) { [weak self] in await self?.loadInitial() }
    }

    /// まだ始めていなければ始める。開くまで読まないタイムラインを、初めて開いたときに始めるのに使う。
    public func startIfNeeded() {
        guard !hasStarted else { return }
        start(purpose: .action)
    }

    #if DEBUG
    /// 始めているタイムラインだけ再読み込みする。障害を起こすデバッグURLで、開いたことのないタイムラインまで読み始めないようにする。
    public func reloadIfStarted() {
        guard hasStarted else { return }
        start(purpose: .action)
    }
    #endif

    /// 設定で有効か無効かを切り替える。無効にしたら購読をやめ、有効に戻したら、読み込み済みなら再接続する。
    public func setEnabled(_ isEnabled: Bool) {
        guard isDisabledInSettings == isEnabled else { return }
        isDisabledInSettings = !isEnabled
        if isDisabled {
            stopReading()
        } else {
            // 無効の間は、失敗した読み込みのやり直しを見送っているので、ここでやり直す。
            retryFailedLoads()
            if hasLoadedInitial {
                startStreaming()
                startPolling()
            }
        }
    }

    /// サーバーがこのタイムラインを読ませないと分かったときに呼ぶ。購読をやめ、以後は読まず、読めないと出す。戻すことはない。
    /// 走っている読み込みは止めないが、終わっても読み込み済みとは出さず、購読もしない。
    public func markUnavailableOnServer() {
        guard !isUnavailable else { return }
        isUnavailable = true
        logger.info("\(self.feed.name, privacy: .public) unavailable on server")
        stopReading()
        streamingStatus?.setState(nil)
        setContentState(.unavailable)
        setFooterState(.idle)
    }

    /// 購読と、時間をおいた再読み込みをやめる。
    private func stopReading() {
        stopStreaming()
        // 作り直し中の再読み込みも、使わないタイムラインへの通信なのでやめる。有効に戻したら、つないだところで補完する。
        cancelRegeneratingRetry()
        stopPolling()
    }

    /// 読み込みを打ち切り、以後の結果を捨てる。ログアウトなどで画面を捨てるときと、プッシュしたタイムラインがナビゲーションから外されたときに呼ぶ。
    /// セッションを閉じたときは、呼ばなくても持ち主が閉じて止まる。
    public func stop() {
        tasks.close()
    }

    /// 止めたとき（`stop()`か、セッションを閉じたとき）に呼ぶ処理を足す。足した順に、購読をやめたあとに呼ぶ。
    public func onStop(_ action: @escaping @MainActor () -> Void) {
        tasks.onClose(action)
    }

    /// 持ち主が閉じたときに呼ぶ。走っている処理は持ち主が取り消すので、ここではTaskでないものを止める。
    private func didStop() {
        stopStreaming()
        regeneratingRetryTask = nil
        pollingTask = nil
    }

    /// バックグラウンドに入るときに呼ぶ。バックグラウンドでは接続が止められるため自分から切り、既読位置を保存する。
    /// OSがバックグラウンドで接続を止めるUI（iOS）が呼ぶ。止めないUI（macOS）では呼ばなくてよい。既読位置は、読み進めてから決まった時間が経てば保存する。
    public func enterBackground() {
        isInForeground = false
        stopStreaming()
        // 戻ったときは、再接続したところで補完する。
        cancelRegeneratingRetry()
        stopPolling()
        readPosition?.cancelWaiting()
        readPosition?.saveNow(inBackground: true)
    }

    /// バックグラウンドから戻ったときに呼ぶ。再接続して切れていた間の投稿を補い、他の端末で読み進めた位置を取り込む。
    /// 最初の読み込みが済んでいなければ、済んだ時点でつなぐので何もしない。
    public func enterForeground() {
        isInForeground = true
        guard !isStopped else { return }
        // バックグラウンドにいる間に電波が戻ったり、レート制限が明けたりしても、その通知では読み込まない。戻ったここでやり直す。
        retryFailedLoads()
        guard hasLoadedInitial else { return }
        keepsPositionAfterResume = true
        hasStartedFillAfterResume = false
        startStreaming()
        // ストリームにつながらない環境でも、見ているタイムラインはすぐ読む。つながったときの補完と重なれば、ストアが1つにまとめる。
        if feed.readsWhileShown, isShown, !isDisabled {
            fillFromLatest(purpose: .display)
        }
        startPolling()
        syncReadPosition()
    }

    // MARK: - 前に出ている間の再読み込み

    /// 画面に出たか、見えなくなったかを伝える。どのタイムラインで、何度呼んでもよい。
    /// 再読み込みが要るタイムライン（`TimelineFeed.readsWhileShown`。ユーザーのハッシュタグ）だけが、画面に出たら見ていなかった間の新着を読み、
    /// 出ている間は間隔をおいて再読み込み、見えなくなったらやめる。見ていない間は読まず、通信を前に出ている1つのタイムラインの分に抑える。
    /// ほかのタイムラインはストリーミングで新着を受け取るので、呼んでも読まない。
    public func setShown(_ isShown: Bool) {
        guard feed.readsWhileShown, self.isShown != isShown else { return }
        self.isShown = isShown
        guard isShown else {
            stopPolling()
            return
        }
        if !isStopped, !isDisabled, isInForeground {
            // 見ていない間に見送った、失敗した読み込みのやり直し。
            retryFailedLoads()
            if hasLoadedInitial {
                fillFromLatest(purpose: .display)
            }
        }
        startPolling()
    }

    /// ストリームから来る補完のきっかけ（つながったとき、切れている間のポーリング、届いた投稿）で読む。
    /// ユーザーのハッシュタグは、見ていない間は読まない。見えたときに`setShown`で読むので、見ていない間の新着は取りこぼさない。
    private func fillFromLatestIfShownWhenNeeded() {
        guard !feed.readsWhileShown || isShown else { return }
        fillFromLatest(purpose: .display)
    }

    private func startPolling() {
        guard isShown, !isStopped, !isDisabled, isInForeground, pollingTask == nil else { return }
        pollingTask = tasks.run(.display) { [weak self, clock] in
            while let interval = self?.tuning.value(of: TuningCatalog.shownFeedPollingInterval) {
                try? await clock.sleep(for: .seconds(interval))
                guard !Task.isCancelled, let self else { return }
                guard self.hasLoadedInitial else { continue }
                self.logger.info("\(self.feed.name, privacy: .public) poll while shown")
                self.fillFromLatest(purpose: .display)
            }
        }
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    /// 電波が戻ったときや、レート制限が明けたときに呼ぶ。失敗したままの読み込みと、切れているストリーミングをすぐやり直す。
    public func recover() {
        guard !isStopped, isInForeground else { return }
        autoLoadFailedGapIDs.removeAll()
        // 切れていれば、セッションが再接続させ、つながったところで切れていた間を補う。
        if hasLoadedInitial, !isDisabled, streamingHub.isConnected {
            // つながったときの補完が、止められている間や電波のない間に失敗していることがある。
            fillFromLatestIfShownWhenNeeded()
        }
        retryFailedLoads()
    }

    /// 失敗したままの最初の読み込みか、末尾の読み込みをやり直す。最初の読み込みが済めば、そこでつなぐ。
    /// ユーザーのハッシュタグは、見ていない間は読まない。見えたときに`setShown`でやり直す。
    /// 無効にしたタイムラインも、使わないタイムラインへの通信になるので読まない。有効に戻したときに`setEnabled`でやり直す。
    private func retryFailedLoads() {
        guard !isDisabled, !feed.readsWhileShown || isShown else { return }
        if case .failed = contentState {
            start(purpose: .display)
        } else if case .failed = footerState {
            loadOlder(purpose: .display)
        }
    }

    /// ストリーミングの接続の状態を、pull to refreshで見せる表示へ伝える。
    public func showStreamingState(_ state: ConnectionDiagnostics.StreamingState?) {
        // 読めないタイムラインは購読しないので、つながっていても未接続と出す。
        streamingStatus?.setState(isUnavailable ? nil : state)
    }

    /// 補完で429や503を受けて止められていたら、待機中と出す。補完の終わりの反映を待たせないよう、別に確かめる。
    private func showPauseAfterFill() {
        let attempt = catchUp.attempt
        run(.display) { model in
            guard let until = await model.client.automaticRequestsPausedUntil() else { return }
            model.updateCatchUp { $0.pause(after: attempt, until: until) }
        }
    }

    private func updateCatchUp(_ change: (inout CatchUpStatus) -> Void) {
        change(&catchUp)
        streamingStatus?.setCatchUp(catchUp)
    }

    private func stopStreaming() {
        guard let streamingSubscription else { return }
        logger.info("\(self.feed.name, privacy: .public) streaming unsubscribe")
        streamingSubscription.cancel()
        self.streamingSubscription = nil
        // 購読をやめた後はイベントが届かないので、出していた表示を消す。
        display?.setOutageNotice(false)
    }

    private func setContentState(_ state: TimelineContentState) {
        // 読めないと分かったあとに終わった読み込みは、読み込み済みや失敗と出さない。
        contentState = isUnavailable ? .unavailable : state
        display?.setContentState(contentState)
    }

    private func setFooterState(_ state: TimelineFooterState) {
        footerState = state
        display?.setFooterState(state)
    }

    /// - Parameter purpose: 自動の読み込みなら`.display`。レート制限で止められている間は送らずに失敗させる。
    @discardableResult
    private func run(_ purpose: RequestPurpose, _ operation: @escaping @MainActor (FeedTimelineModel) async -> Void) -> Task<Void, Never>? {
        tasks.run(purpose) { [weak self] in
            guard let self else { return }
            await operation(self)
        }
    }

    /// タイムラインをpull to refreshしたときに、最新の投稿を読んで上に足す。足すのは一番新しい投稿より新しいものだけで、読んでいる位置は動かさない。
    /// 最初の読み込みに失敗したままなら、それをやり直す。溜めている新着は、間隔を待たずに入れる。
    public func refresh() async {
        guard !isStopped, hasStarted, !isDisabled else { return }
        logger.info("\(self.feed.name, privacy: .public) refresh")
        if !hasLoadedInitial {
            if case .failed = contentState {
                setContentState(.loading)
                await run(.action) { await $0.loadInitial() }?.value
            }
            return
        }
        // 補完の最中なら、ストアはその補完の後に続けて読む。続きを読み終えるまで閉じないよう、走っている補完もすべて待つ。
        fillFromLatest(purpose: .action)
        if activeFills > 0 {
            await withCheckedContinuation { fillWaiters.append($0) }
        }
        guard !isStopped else { return }
        insertPending()
    }

    /// 失敗の表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        guard !isUnavailable else { return }
        if store.isEmpty {
            start(purpose: .action)
        } else {
            loadOlder(purpose: .action)
        }
    }

    private func loadInitial() async {
        logger.info("\(self.feed.name, privacy: .public) loadInitial start")
        do {
            // 既読位置も、メインスレッドが空くのを待たずに最新のページと並行に読む。
            let loadedMarker = Mutex<String?>(nil)
            let loaded = try await store.loadInitial { [marker = feed.marker, client, feedName = feed.name, logger] in
                let id = try await Self.loadMarker(marker, client: client, feedName: feedName, logger: logger)
                loadedMarker.withLock { $0 = id }
                return id
            }
            let markerID = loadedMarker.withLock { $0 }
            // 読み込みの途中で見送ったときは、走っている読み込みが終えたときに知らせる。
            guard let statuses = loaded else { return }
            defer { finishInitialLoad() }
            guard !isStopped else { return }
            // 前回読んだところから続きを読めるよう、既読位置の投稿を最上部に置く。新しい投稿はその上にある。
            let topID = markerID.flatMap { id in store.statuses.contains { $0.id == id } ? TimelineEntry.ID.status(id) : nil }
            display?.show(store.entries, placingAtTop: topID, cause: .background)
            updateUnreadCount()
            hasLoadedInitial = true
            updateCatchUp { $0.finish(at: now(), isRegenerating: store.isRegenerating) }
            setContentState(store.isEmpty && store.isRegenerating ? .regenerating : .loaded)
            setFooterState(store.reachedEnd ? .reachedEnd : .idle)
            logger.info("\(self.feed.name, privacy: .public) loadInitial done count=\(statuses.count, privacy: .public) regenerating=\(self.store.isRegenerating, privacy: .public)")
            startStreaming()
        } catch {
            defer { finishInitialLoad() }
            handle(error, during: "loadInitial") { setContentState(.failed($0)) }
        }
    }

    private func finishInitialLoad() {
        let finished = onInitialLoadFinished
        onInitialLoadFinished = nil
        finished?()
    }

    /// 末尾が近づいたときに呼ぶ（どこまで近づいたらかは`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。古い投稿を自動で読む。
    public func approachEnd() {
        loadOlder(purpose: .display)
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !isStopped, !isUnavailable, !store.isLoading, !store.reachedEnd, !store.isEmpty else { return }
        setFooterState(.loading)
        run(purpose) { model in
            model.logger.info("\(model.feed.name, privacy: .public) loadOlder start")
            do {
                guard let added = try await model.store.loadOlder(), !model.isStopped else { return }
                model.display?.show(model.store.entries, keeping: model.resumeAnchorID, cause: .background)
                // 並べ直すとフィルターの期限が切れた投稿が戻り、未読の数が変わることがある。既読の報告は位置が進まないと数え直さない。
                model.updateUnreadCount()
                model.setFooterState(model.store.reachedEnd ? .reachedEnd : .idle)
                model.logger.info("\(model.feed.name, privacy: .public) loadOlder done added=\(added.count, privacy: .public) reachedEnd=\(model.store.reachedEnd, privacy: .public)")
            } catch {
                model.handle(error, during: "loadOlder") { model.setFooterState(.failed($0)) }
            }
        }
    }

    // MARK: - ストリーミング

    private func startStreaming() {
        guard !isStopped, !isDisabled, isInForeground, streamingSubscription == nil else { return }
        streamingSubscription = streamingHub.subscribe(feed.subscription) { [weak self] activity in
            self?.streamingDidChange(activity)
        }
    }

    private func streamingDidChange(_ activity: StreamingHub.Activity) {
        guard !isStopped else { return }
        switch activity {
        case .connected:
            logger.info("\(self.feed.name, privacy: .public) streaming connected")
            fillFromLatestIfShownWhenNeeded()
        case .event(let event):
            receive(event)
        case .poll:
            logger.info("\(self.feed.name, privacy: .public) poll")
            fillFromLatestIfShownWhenNeeded()
        case .outage(let isOngoing):
            display?.setOutageNotice(isOngoing)
        }
    }

    /// つながるたびと、つながらない間のポーリングで、切れていた間の投稿を読む。1ページに収まらなければギャップを置く。
    /// - Parameter purpose: pull to refreshしたときは`.action`。つながったときやポーリングは`.display`。
    private func fillFromLatest(purpose: RequestPurpose) {
        #if DEBUG
        // 補完で読んだ新着はストアへ直接合流し、insertPendingの保留を通らないため、保留中は補完を始めない。
        // 保留を送る前に始まった補完は止めない。その結果は、保留中でもタイムラインに入る。
        if isHoldingArrivals() {
            isFillHeld = true
            logger.info("\(self.feed.name, privacy: .public) fill held")
            return
        }
        #endif
        // 読み始める前に数える。走り始める前にpull to refreshが待ち始めても、この補完を待つため。
        activeFills += 1
        if keepsPositionAfterResume {
            hasStartedFillAfterResume = true
        }
        run(purpose) { model in
            defer { model.endFill() }
            let before = model.store.entries
            do {
                let maxPages = Int(model.tuning.value(of: TuningCatalog.fillPageLimit))
                model.logger.info("\(model.feed.name, privacy: .public) fill start")
                // 呼んだ時点ではなく読み始める直前に変える。呼んでから読み始めるまでに前の補完が終わると、その終わりで戻ってしまうため。
                // 補完の最中ならストアはnilを返し、今の補完が続けて読むので、その終わりで状態を戻す。
                model.updateCatchUp { $0.begin() }
                guard let added = try await model.store.fillFromLatest(maxPages: maxPages, progress: { count in
                    model.updateCatchUp { $0.progress(readCount: count) }
                }), !model.isStopped else { return }
                // 作り直し中かは、下の再読み込みの予約と同じくストアの直近の読み込みで見る。補完が206を受けて残りを読んでいる間に、
                // 末尾の読み込みが200で終わると、補完の結果は揃っていないのに作り直し中でないことになり、再読み込みを予約せず、時刻も進む。
                // 起きるのは、作り直し中に補完と末尾の読み込みが重なったときだけ。補完ごとの結果を返すようストアを変える必要があり、この表示の範囲を超えるので直していない。
                // 表示を予約と食い違わせないよう、同じ値を使う。
                model.updateCatchUp { $0.finish(at: model.now(), isRegenerating: model.store.isRegenerating) }
                model.showPauseAfterFill()
                model.logger.info("\(model.feed.name, privacy: .public) fill done added=\(added.count, privacy: .public) gaps=\(model.store.gaps.count, privacy: .public) regenerating=\(model.store.isRegenerating, privacy: .public)")
                if model.store.isRegenerating {
                    model.scheduleRegeneratingRetry()
                }
                model.showFilledEntries(since: before)
            } catch {
                // 失敗しても、次につながったときに同じ基準から再読み込みする。
                model.updateCatchUp { $0.fail(error) }
                model.showPauseAfterFill()
                model.handle(error, during: "fill") { _ in }
                // 先に読めたページは、失敗する前にストアへ入っている。
                if !model.isStopped {
                    model.showFilledEntries(since: before)
                }
                // 作り直し中の再読み込みが失敗したら、つながったままでは次のきっかけが来ないので、再読み込みを続ける。
                if model.store.isRegenerating {
                    model.scheduleRegeneratingRetry()
                }
            }
        }
    }

    /// 補完でタイムラインが変わっていれば画面に出す。
    private func showFilledEntries(since before: [TimelineEntry]) {
        // 待っている間に同じ投稿がストリーミングで挿入されていても、ギャップだけが増えていることがある。
        guard store.entries != before else { return }
        showEntries(cause: .background)
        if before.isEmpty {
            // 空のホームへ最新のページを読んだ。その先に古い投稿が残っているかもしれない。
            setFooterState(store.reachedEnd ? .reachedEnd : .idle)
        }
    }

    /// 戻ってから始めた補完がすべて終わり、その間に届いた新着も挿入し終えたら、最上部での追従に戻す。
    private func endResumeIfSettled() {
        guard hasStartedFillAfterResume, activeFills == 0, store.pending.isEmpty else { return }
        keepsPositionAfterResume = false
        hasStartedFillAfterResume = false
    }

    /// 戻ってから補完を終えるまでは、最上部にいても追従しないよう、表示領域の上端にかかっている行を保つ行として渡す。
    private var resumeAnchorID: TimelineEntry.ID? {
        keepsPositionAfterResume ? display?.currentAnchorID() : nil
    }

    private func endFill() {
        activeFills -= 1
        guard activeFills == 0 else { return }
        endResumeIfSettled()
        let waiters = fillWaiters
        fillWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    /// サーバーがホームを作り直している最中で結果が揃っていなかったので、時間をおいて補完を再読み込みする。
    /// つながりが安定していると、次に補完するきっかけが来ず、作り直しの後に揃った投稿が届かないため。
    private func scheduleRegeneratingRetry() {
        guard regeneratingRetryTask == nil, !isStopped, !isDisabled, isInForeground else { return }
        let interval = tuning.value(of: TuningCatalog.regeneratingRetryInterval)
        logger.info("\(self.feed.name, privacy: .public) regenerating retry scheduled after=\(interval, privacy: .public)")
        regeneratingRetryTask = tasks.run(.display) { [weak self, clock] in
            try? await clock.sleep(for: .seconds(interval))
            guard !Task.isCancelled, let self else { return }
            regeneratingRetryTask = nil
            guard !isStopped, !isDisabled, isInForeground else { return }
            fillFromLatest(purpose: .display)
        }
    }

    private func cancelRegeneratingRetry() {
        regeneratingRetryTask?.cancel()
        regeneratingRetryTask = nil
    }

    /// ギャップがタップされたときに呼ぶ。失敗して自動では読まなくなったギャップも読む。
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {
        loadGap(id, from: direction, isAutomatic: false)
    }

    /// 読み込み中でないギャップが表示領域に近づいたときに呼ぶ。スクロールするたびに呼ばれることがある。
    /// どこまで近づいたらと、どちらの端から読むかは`TimelineLoadTrigger.approachingGaps(_:in:scrollDirection:tuning:)`で決める。
    public func approachGap(_ id: String, from direction: TimelineStore.GapDirection) {
        loadGap(id, from: direction, isAutomatic: true)
    }

    /// ギャップを1ページ分読む。読んでいる側に続く要素を基準にして、その位置を保つ。
    /// - Parameter isAutomatic: 近づいたことによる読み込み。失敗したギャップは、タップされるまで自動では読まない。
    private func loadGap(_ id: String, from direction: TimelineStore.GapDirection, isAutomatic: Bool) {
        if isAutomatic {
            guard !autoLoadFailedGapIDs.contains(id) else { return }
        } else {
            autoLoadFailedGapIDs.remove(id)
        }
        guard !isStopped, !store.loadingGapIDs.contains(id), let index = store.entries.firstIndex(where: { $0.id == .gap(id) }) else { return }
        let neighborIndex = direction == .fromOlder ? store.entries.index(after: index) : store.entries.index(before: index)
        let anchorID = store.entries.indices.contains(neighborIndex) ? store.entries[neighborIndex].id : nil
        display?.setGapStates(loading: store.loadingGapIDs.union([id]), failures: store.gapFailures.filter { $0.key != id })
        let gapBefore = store.gaps.first { $0.id == id }
        run(isAutomatic ? .display : .action) { model in
            model.logger.info("\(model.feed.name, privacy: .public) loadGap start id=\(id, privacy: .public) direction=\(String(describing: direction), privacy: .public) automatic=\(isAutomatic, privacy: .public)")
            do {
                let added = try await model.store.loadGap(id, from: direction)
                guard !model.isStopped else { return }
                // 再生成中の空の結果などでギャップが縮まなければ、再描画の後にすぐ同じギャップを再読み込みしてしまうため、
                // 失敗と同じくタップされるまで自動では読まない。
                if isAutomatic, added?.isEmpty == true, model.store.gaps.contains(where: { $0 == gapBefore }) {
                    model.autoLoadFailedGapIDs.insert(id)
                }
                model.showGapStates()
                guard let added else { return }
                model.display?.show(model.store.entries, keeping: anchorID, cause: .background)
                model.updateUnreadCount()
                model.logger.info("\(model.feed.name, privacy: .public) loadGap done added=\(added.count, privacy: .public)")
            } catch {
                if isAutomatic {
                    model.autoLoadFailedGapIDs.insert(id)
                }
                model.showGapStates()
                model.handle(error, during: "loadGap") { _ in }
            }
        }
    }

    /// 投稿の応答で返った自分の投稿を、ストリーミングで届くのを待たずに新着と同じ経路で流す。
    /// ホームのほかは何もせず、ストリーミングで届くのを待つ。
    public func receivePosted(_ status: Status) {
        guard !isStopped, feed == .home else { return }
        logger.info("\(self.feed.name, privacy: .public) posted status=\(status.id, privacy: .public)")
        apply(store.receivePosted(status))
    }

    private func receive(_ event: StreamingEvent) {
        guard !isStopped else { return }
        if case .update(let status) = event {
            switch feed.handling(ofStreamed: status) {
            case .insert: break
            case .ignore: return
            case .fetchLatest:
                fillFromLatestIfShownWhenNeeded()
                return
            }
        }
        if case .update = event {
            arrivalRate.record(at: now())
            streamingStatus?.setArrivalRate(arrivalRate)
        }
        apply(store.receive(event))
    }

    private func apply(_ result: TimelineStore.EventResult) {
        switch result {
        case .none:
            break
        case .pendingStarted:
            scheduleInsertion()
        case .entriesChanged:
            showEntries(cause: .background)
        }
        // 挿入までに読み終えられるよう、届いたらすぐアバターを読み始める。
        display?.prefetchAvatars(of: store.pending.map(TimelineEntry.status))
    }

    /// 最初の新着が届いてから間隔をおいて、溜まった新着をまとめて挿入する。
    /// 挿入する前に、新着のアバターが読み込み終わるのを上限まで待ち、行が出た時点でアバターを描けているようにする。
    private func scheduleInsertion() {
        let interval = tuning.value(of: TuningCatalog.insertionInterval)
        run(.display) { model in
            try? await model.clock.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            let wait = Duration.seconds(model.tuning.value(of: TuningCatalog.arrivalAvatarWait))
            await model.display?.waitForAvatars(of: { model.store.pending.map(TimelineEntry.status) }, within: wait)
            guard !Task.isCancelled else { return }
            if model.display?.isUserInteracting == true {
                // 指の動きと関係なく画面が動かないよう、スクロールなどの操作が終わってから挿入する。
                model.isWaitingForInteractionToSettle = true
            } else {
                model.insertPending()
            }
        }
    }

    #if DEBUG
    /// `scia-debug://arrivals/release`で保留を解いたとき、見送った補完を始め、溜まった新着を挿入する。指で操作している最中なら、操作が終わってから挿入する。
    public func releaseHeldArrivals() {
        if isFillHeld {
            isFillHeld = false
            fillFromLatest(purpose: .display)
        }
        if display?.isUserInteracting == true {
            isWaitingForInteractionToSettle = true
        } else {
            insertPending()
        }
    }
    #endif

    /// 指によるスクロールが止まったとき、または行を選び終えたときに呼ぶ。待っている新着を挿入し、既読位置を待たずに保存する。
    /// 呼ばなくても、既読位置は読み進めてから決まった時間が経てば保存する（`markRead(_:)`）。
    public func interactionDidSettle() {
        readPosition?.saveNow()
        guard isWaitingForInteractionToSettle else { return }
        isWaitingForInteractionToSettle = false
        insertPending()
    }

    // MARK: - 既読位置

    /// 既読位置はタイムラインを読む助けで、読めなくてもタイムラインは表示できるため、トークンの失効以外の失敗では位置なしで進める。
    private nonisolated static func loadMarker(_ marker: MarkerTimeline?, client: MastodonClient, feedName: String, logger: Logger) async throws -> String? {
        guard let marker else { return nil }
        do {
            return try await client.marker(for: marker)
        } catch let error as MastodonAPIError where error.isUnauthorized {
            throw error
        } catch is FeatureUnavailable {
            return nil
        } catch {
            logger.error("\(feedName, privacy: .public) marker load failed: \(SciaLog.describe(error), privacy: .public)")
            return nil
        }
    }

    private func syncReadPosition() {
        guard let marker = feed.marker else { return }
        run(.display) { model in
            do {
                guard let markerID = try await model.client.marker(for: marker), !model.isStopped else { return }
                model.store.applySavedMarker(markerID)
                model.updateUnreadCount()
                model.logger.info("\(model.feed.name, privacy: .public) marker synced id=\(markerID, privacy: .public)")
            } catch {
                model.handle(error, during: "marker sync") { _ in }
            }
        }
    }

    /// 投稿とそれをブーストした投稿の中身を変え、表示に関わる変化があれば再描画する。お気に入りなどの操作の結果を反映する。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard !isStopped, store.updateStatus(id, transform) else { return }
        showEntries(cause: .background)
    }

    /// 削除した投稿と、それをブーストした投稿を除く。ストリーミングの削除のイベントを待たずに消す。
    /// 消える行は閉じる動きで消す。ストリーミングの削除のイベントがRESTの応答より先に届くと、そちらで動かさずに消え、ここでは何もしない。
    /// Mastodonは削除のイベントを応答の後に別のジョブで配るので、まれな競合として、削除中の投稿を記録してイベントを見分ける仕組みは足さない。
    public func removeStatus(_ id: Status.ID) {
        guard !isStopped, store.removeStatus(id) else { return }
        showEntries(cause: .userAction)
    }

    /// ミュートしたハッシュタグの付いた投稿とブーストを除き、あとから届いても足さない。使う人の操作の結果なので、閉じる動きで消す。
    public func setTag(_ name: String, excluded: Bool) {
        guard !isStopped else { return }
        guard excluded else {
            store.includeTag(name)
            return
        }
        guard store.excludeTag(name) else { return }
        showEntries(cause: .userAction)
    }

    /// ミュートかブロックした相手の投稿とブーストを除き、あとから届いても足さない。使う人の操作の結果なので、閉じる動きで消す。
    /// 解除したら、また足すようにする。除いた投稿は、再読み込みするまで戻さない。
    public func setAccount(_ id: String, excluded: Bool) {
        guard !isStopped else { return }
        guard excluded else {
            store.includeAccount(id)
            return
        }
        guard store.excludeAccount(id) else { return }
        showEntries(cause: .userAction)
    }

    private func insertPending() {
        guard !isStopped else { return }
        #if DEBUG
        // 保留を解いたときに、releaseHeldArrivalsから挿入する。
        guard !isHoldingArrivals() else {
            logger.info("\(self.feed.name, privacy: .public) insert pending held")
            return
        }
        #endif
        let before = store.entries
        let added = store.flushPending()
        // 挿入した新着を描いてから、追従に戻す。
        defer { endResumeIfSettled() }
        logger.info("\(self.feed.name, privacy: .public) insert pending added=\(added.count, privacy: .public)")
        // フィルターで隠す投稿は足さないが、同じIDの読めなかった行は消えるため、並びの変化で見る。
        guard store.entries != before else { return }
        // 挿入は行を足すか除くだけで、残る行の中身は変えない。
        showEntries(cause: .background, keepingRowContentsOf: before)
    }

    /// 自動の補完の中でギャップを読めなかったときも、並びと一緒に読めなかった表示にする。
    /// - Parameter cause: 並びを変える原因。使う人の操作の結果なら、消える行を閉じる動きで消す。
    /// - Parameter base: タイムラインはこの並びに行を足すか除くかしただけで、残る行の中身を変えていない。
    private func showEntries(cause: TimelineChangeCause, keepingRowContentsOf base: [TimelineEntry]? = nil) {
        showGapStates()
        display?.show(store.entries, keeping: resumeAnchorID, cause: cause, keepingRowContentsOf: base)
        updateUnreadCount()
    }

    private func showGapStates() {
        display?.setGapStates(loading: store.loadingGapIDs, failures: store.gapFailures)
    }

    /// 画面に表示されている投稿が変わったときに呼ぶ。スクロールの毎コマで呼ばれるため、既読の位置が進んだときだけ未読を数え直す。
    /// どの行を渡すかと、どんな間は呼ばないかは`ReadVisibility`で決める。
    /// どんな読み進め方（スクロール、新着のボタンで先頭へ戻るなど）でも呼ぶ。進んだ既読位置は、進まなくなって`TuningCatalog.readPositionSaveDelay`が経ち、
    /// 一覧を操作していなければ（`TimelineDisplay.isUserInteracting`）サーバーに保存する。
    public func markRead(_ ids: [Status.ID]) {
        let readIDToSave = store.readIDToSave
        if store.markRead(ids) {
            updateUnreadCount()
        }
        // 保存する既読位置は、画面の既読の位置と別に進む。遅れて届いた古い投稿が一番上にあり、その下のより新しい投稿を読んだときなど。
        if store.readIDToSave != readIDToSave {
            readPosition?.didAdvance()
        }
    }

    /// 既読位置を待たずに保存し、保存し終えるまで待つ。保存している途中なら、その分と続けて読み進めた分を保存し終えるまで待つ。
    /// アプリを終了する前など、保存を待ってから進みたいときに呼ぶ。ストリーミングは切らない。保存するものがなければすぐ返る。
    /// 失敗しても投げない。失敗は表示に出さず、次に読み進めたときに保存し直す。バックグラウンドに入るときは、`enterBackground()`が保存する。
    public func saveReadPosition() async {
        await readPosition?.saveAndWait()
    }

    private func updateUnreadCount() {
        display?.setUnreadCount(store.unreadCount, isLowerBound: store.hasUnloadedUnread)
    }

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        // 止めた後に届いた結果や、止めたことによる取り消しは、もう画面に関係しない。
        guard !isStopped, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        // 既読位置の保存など、このサーバーでは使えないと分かって止めた機能。止めたことは記録してあり、使う人に見せることもない。
        guard !(error is FeatureUnavailable) else { return }
        logger.error("\(self.feed.name, privacy: .public) \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

#if DEBUG
// MARK: - 検証用

extension FeedTimelineModel {
    /// 検証用の投稿を作るのに、読み込んだ投稿やストアの検証用の操作を使う。
    public var debugStore: TimelineStore { store }

    /// ストリーミングで届いたのと同じ経路で流す。
    public func debugReceive(_ event: StreamingEvent) {
        receive(event)
    }

    /// このタイムラインの処理の持ち主の中で、使う人の操作として走らせる。
    @discardableResult
    public func debugRun(_ operation: @escaping @MainActor (FeedTimelineModel) async -> Void) -> Task<Void, Never>? {
        run(.action, operation)
    }

    /// 検証用の操作の失敗を、ほかの読み込みの失敗と同じく記録する。
    public func debugReport(_ error: any Error, during operation: String) {
        handle(error, during: operation) { _ in }
    }

    /// 古い投稿を指定件数まで読み込む。通信の失敗や末尾への到達で件数を満たさなければfalseを返し、計測を始めない。
    public func debugPreload(_ count: Int, completion: @escaping @MainActor (Bool) -> Void) {
        run(.action) { model in
            do {
                while model.store.statuses.count < count, !model.store.reachedEnd {
                    if model.store.isLoading {
                        try await model.clock.sleep(for: .milliseconds(50))
                        continue
                    }
                    let oldest = model.store.state.oldestLoadedID
                    guard try await model.store.loadOlder() != nil else { break }
                    guard model.store.state.oldestLoadedID != oldest else { break }
                }
            } catch {
                guard !Task.isCancelled, !model.isStopped else { return }
                model.handle(error, during: "debug preload") { _ in }
                completion(false)
                return
            }
            guard !Task.isCancelled, !model.isStopped else { return }
            model.showEntries(cause: .background)
            model.logger.info("debug preload done count=\(model.store.statuses.count, privacy: .public)")
            completion(count > 0 && model.store.statuses.count >= count)
        }
    }

    /// 最新の投稿を`count`件忘れてから再接続し、実データで補完とギャップを起こす。
    public func debugForgetNewestAndReconnect(_ count: Int) {
        logger.info("debug forget newest count=\(count, privacy: .public)")
        stopStreaming()
        store.debugForgetNewest(count)
        showEntries(cause: .background)
        startStreaming()
    }
}
#endif

extension FeedTimelineModel: SessionList {
    /// `session`の部品で作り、`session`と`session.statuses`に登録する。401は`session`へ流し、電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から受け取る。
    public convenience init(
        feed: TimelineFeed,
        session: AccountSession,
        tuning: TuningStore,
        clock: any Clock<Duration>,
        now: @escaping () -> Date,
        backgroundTime: @escaping @MainActor (String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void = { _, _ in {} }
    ) {
        self.init(
            feed: feed,
            client: session.client,
            streamingHub: session.streamingHub,
            tuning: tuning,
            clock: clock,
            now: now,
            backgroundTime: backgroundTime,
            tasks: session.tasks.child()
        )
        session.register(self)
        session.statuses.register(self)
    }
}

extension FeedTimelineModel: SessionStatusList {}
