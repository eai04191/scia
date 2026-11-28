public import Foundation
import os

/// 通知の読み込み、ストリーミング、既読位置、補完、新着の挿入の予約を受け持ち、結果を通知のタイムラインの画面（`TimelineDisplay`）へ命令として伝える。
@MainActor
public final class NotificationsModel {
    /// 1回に読む件数。ホームと揃える。
    private static let pageSize = 40

    /// 結果を伝えるタイムラインの画面。
    public weak var display: (any TimelineDisplay)?
    /// タイムラインを最上部からpull to refreshしたときに見せる、ストリーミングの状態の表示。
    public weak var streamingStatus: (any StreamingStatusDisplay)?
    /// 未読の数が変わったときに呼ぶ。タブのバッジに出す。2つめの値は、実際はもっと多いかもしれないこと。
    public var onUnreadCountChange: ((Int, Bool) -> Void)?
    /// ストリーミングで新しい通知が届いたときに呼ぶ。ステータスバーに流す。2つめの値は、通知の投稿に当てたサーバーのフィルターの判定。
    public var onArrival: ((MastodonNotification, FilterVerdict) -> Void)?
    /// タイムラインを最初から読み込んだとき、pull to refreshしたときに呼ぶ。保留中の通知の人数を再読み込みするのに使う。
    public var onReload: () -> Void = {}
    /// 通知の投稿に当てるサーバーのフィルター。ステータスバーに流す通知にも、タイムラインと同じく当てる。
    public let filtering: StatusFiltering
    private let store: NotificationStore
    private let client: MastodonClient
    private let streamingHub: StreamingHub
    private let tuning: TuningStore
    private let backgroundTime: @MainActor (String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void
    private let logger = SciaLog.logger(category: "notifications")
    /// このタイムラインが始めた処理の持ち主。セッションの持ち主の子で、セッションを閉じたときにも閉じる。
    private let tasks: TaskScope
    private var isStopped: Bool { tasks.isClosed }
    /// 走り終えていない処理の数。止めたあとに何も起きないことを、テストが確かめるのに使う。
    public var runningTaskCount: Int { tasks.runningCount }
    /// タイムライン全体の状態。失敗したままなら、電波の回復やpull to refreshでやり直す。
    public private(set) var contentState = TimelineContentState.loaded
    /// 末尾の読み込みの状態。失敗したままなら、電波の回復でやり直す。
    public private(set) var footerState = TimelineFooterState.idle
    /// 設定で無効にしている。購読せず、有効に戻したら再接続して、無効だった間を補う。
    private var isDisabled = false
    /// `user`ストリームの購読。読み込みが済んでから申し込み、止めるときやバックグラウンドではやめる。
    private var streamingSubscription: StreamingHub.Subscription?
    /// 切れていた間の通知を読む補完の状態。ストリーミングの状態と並べて、pull to refreshしたときに見せる。
    private var catchUp = CatchUpStatus()
    /// ストリーミングで届いた通知の流れの速さ。pull to refreshしたときに見せる。
    private var arrivalRate = ArrivalRate()
    private var hasLoadedInitial = false
    private var isInForeground = true
    private var readPosition: ReadPositionSaver?
    private var isWaitingForInteractionToSettle = false
    #if DEBUG
    /// 新着の挿入を保留しているか。デバッグURL（`scia-debug://arrivals/hold`）で切り替える。
    public var isHoldingArrivals: @MainActor () -> Bool = { false }
    /// 新着の挿入を保留している間に、補完を見送った。保留を解いたときに補完する。
    private var isFillHeld = false
    #endif
    /// 保留中の通知を受け入れ、サーバーが取り込み終えたのをまだ見ていない。
    private var awaitsMerge = false
    /// 取り込みが済んだが、ほかの読み込みの途中だったので、再読み込みするのを待っている。読み込みが終わったら再読み込みする。
    private var needsMergeReload = false
    /// 受け入れた保留中の通知が取り込まれるのを、問い合わせて待っている。ストリーミングにつながっていないときだけ待つ。
    private var mergeWait: Task<Void, Never>?
    /// 取り込みを問い合わせる間隔。だんだん延ばし、尽きたら待つのをやめる。
    private static let mergeCheckDelays: [Duration] = [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(32)]
    /// 走っている補完の数と、すべて終わるのを待っているpull to refresh。
    private var activeFills = 0
    /// バックグラウンドから戻ってから、切れていた間の補完を終えるまで。最上部にいても追従せず、一番上に見えていた行の位置を保つ。
    /// 戻ってから始めた補完があり、走っている補完がすべて終わり、その間に届いた新着も挿入し終えたら解く。決まりはdocs/vision.mdの「タイムラインの動き」にある。
    private var keepsPositionAfterResume = false
    private var hasStartedFillAfterResume = false
    private var fillWaiters: [CheckedContinuation<Void, Never>] = []
    /// 走っている補完が終わるのを待っている、pull to refreshの数。テストで、待ち始めたことを時間を待たずに確かめる。
    public var fillWaiterCount: Int { fillWaiters.count }

    /// 新着をまとめて挿入する間隔を待つ時計。テストでは手で進める時計に替える。
    private let clock: any Clock<Duration>
    /// 補完を終えた日時と、通知の届いた日時に使う今の日付。
    private let now: () -> Date

    /// - Parameter backgroundTime: バックグラウンドで既読位置を保存し終えるまで、アプリを止めないよう頼む。頼んで、終えるときに呼ぶものを返す。OSが与えた時間が尽きたら、頼みを終えて`onExpire`を呼ぶ。
    ///   OSがバックグラウンドでアプリを止めるUI（iOS）が渡す。止めないUI（macOS）では省き、頼まない。
    public init(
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
        let filtering = StatusFiltering(context: .notifications, myAccountID: client.credential.accountID)
        self.filtering = filtering
        store = NotificationStore(pageSize: Self.pageSize, filtering: filtering) { query in
            try await client.notifications(query)
        }
        self.client = client
        self.streamingHub = streamingHub
        self.tuning = tuning
        self.backgroundTime = backgroundTime
        readPosition = ReadPositionSaver(
            name: "notifications",
            tasks: tasks,
            clock: clock,
            tuning: tuning,
            backgroundTime: backgroundTime,
            readIDToSave: { [weak self] in self?.store.readIDToSave },
            save: { id in try await client.saveMarker(for: .notifications, lastReadID: id) },
            markSaved: { [weak self] id in self?.store.markSaved(id) },
            isUserInteracting: { [weak self] in self?.display?.isUserInteracting == true },
            onFailure: { [weak self] error in self?.handle(error, during: "marker save") { _ in } }
        )
        tasks.onClose { [weak self] in self?.stopStreaming() }
    }

    /// - Parameter purpose: 使う人が開いたり再試行を選択したりしたときは`.action`。電波の回復などでやり直すときは`.display`。レート制限で止められている間は送らない。
    public func start(purpose: RequestPurpose) {
        guard !isStopped else { return }
        hasStarted = true
        setContentState(.loading)
        run(purpose) { await $0.loadInitial() }
    }

    private var hasStarted = false

    /// まだ始めていなければ始める。無効にしていて起動のときに始めなかった通知を、有効にしたときに始めるのに使う。
    public func startIfNeeded() {
        guard !hasStarted else { return }
        start(purpose: .action)
    }

    /// 設定で有効か無効かを切り替える。無効にしたら購読をやめ、有効に戻したら、読み込み済みなら再接続する。
    public func setEnabled(_ isEnabled: Bool) {
        guard isDisabled == isEnabled else { return }
        isDisabled = !isEnabled
        if isDisabled {
            stopStreaming()
        } else {
            // 無効の間は、失敗した読み込みのやり直しを見送っているので、ここでやり直す。
            retryFailedLoads()
            if hasLoadedInitial {
                startStreaming()
            }
        }
    }

    /// 読み込みを打ち切り、以後の結果を捨てる。セッションを閉じたときは、呼ばなくても持ち主が閉じて止まる。
    public func stop() {
        tasks.close()
    }

    /// バックグラウンドに入るときに呼ぶ。接続を切り、既読位置を保存する。
    /// OSがバックグラウンドで接続を止めるUI（iOS）が呼ぶ。止めないUI（macOS）では呼ばなくてよい。既読位置は、読み進めてから決まった時間が経てば保存する。
    public func enterBackground() {
        isInForeground = false
        stopStreaming()
        readPosition?.cancelWaiting()
        readPosition?.saveNow(inBackground: true)
    }

    /// バックグラウンドから戻ったときに呼ぶ。再接続して切れていた間の通知を補い、他の端末で読み進めた位置を取り込む。
    public func enterForeground() {
        isInForeground = true
        guard !isStopped else { return }
        // バックグラウンドにいる間に電波が戻ったり、レート制限が明けたりしても、その通知では読み込まない。戻ったここでやり直す。
        retryFailedLoads()
        guard hasLoadedInitial else { return }
        keepsPositionAfterResume = true
        hasStartedFillAfterResume = false
        startStreaming()
        syncReadPosition()
    }

    /// - Parameter purpose: 自動の読み込みなら`.display`。レート制限で止められている間は送らずに失敗させる。
    @discardableResult
    private func run(_ purpose: RequestPurpose, _ operation: @escaping @MainActor (NotificationsModel) async -> Void) -> Task<Void, Never>? {
        tasks.run(purpose) { [weak self] in
            guard let self else { return }
            await operation(self)
            // 取り込みの通知が読み込みの途中に届いていたら、終わったここで再読み込みする。
            if needsMergeReload, !store.isLoading {
                reloadAfterMerge()
            }
        }
    }

    private func setContentState(_ state: TimelineContentState) {
        contentState = state
        display?.setContentState(state)
    }

    private func setFooterState(_ state: TimelineFooterState) {
        footerState = state
        display?.setFooterState(state)
    }

    /// pull to refreshしたときに、最新の通知を読んで上に足す。足すのは一番新しい通知より新しいものだけで、読んでいる位置は動かさない。
    /// 最初の読み込みに失敗したままなら、それをやり直す。溜めている新着は、間隔を待たずに入れる。
    public func refresh() async {
        guard !isStopped, hasStarted, !isDisabled else { return }
        logger.info("notifications refresh")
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
        onReload()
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

    /// 失敗の表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        if store.isEmpty {
            start(purpose: .action)
        } else {
            loadOlder(purpose: .action)
        }
    }

    private func loadInitial() async {
        logger.info("notifications loadInitial start")
        do {
            // 既読位置は最初のページを読むのに使わないので、並行に読む。
            async let marker = loadMarker()
            guard let notifications = try await store.loadInitial(), !isStopped else { return }
            let markerID = try await marker
            // 既読位置を待つ間に止められていたら、何も出さない。
            guard !isStopped else { return }
            if let markerID {
                store.applySavedMarker(markerID)
            }
            showEntries(cause: .background)
            hasLoadedInitial = true
            updateCatchUp { $0.finish(at: now()) }
            setContentState(.loaded)
            setFooterState(store.reachedEnd ? .reachedEnd : .idle)
            logger.info("notifications loadInitial done count=\(notifications.count, privacy: .public)")
            startStreaming()
            onReload()
        } catch {
            handle(error, during: "loadInitial") { setContentState(.failed($0)) }
        }
    }

    /// 末尾が近づいたときに呼ぶ（どこまで近づいたらかは`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。古い通知を自動で読む。
    public func approachEnd() {
        loadOlder(purpose: .display)
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !isStopped, !store.isLoading, !store.reachedEnd, !store.isEmpty else { return }
        setFooterState(.loading)
        run(purpose) { model in
            do {
                guard let added = try await model.store.loadOlder(), !model.isStopped else { return }
                model.showEntries(cause: .background)
                model.setFooterState(model.store.reachedEnd ? .reachedEnd : .idle)
                model.logger.info("notifications loadOlder done added=\(added.count, privacy: .public)")
            } catch {
                model.handle(error, during: "loadOlder") { model.setFooterState(.failed($0)) }
            }
        }
    }

    /// 選択したギャップを1ページ分読む。読んでいる側に続く行を基準にして、その位置を保つ。
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {
        guard !isStopped, !store.loadingGapIDs.contains(id) else { return }
        let entries = store.entries
        guard let index = entries.firstIndex(where: { $0.id == .gap(id) }) else { return }
        let neighborIndex = direction == .fromOlder ? entries.index(after: index) : entries.index(before: index)
        let anchorID = entries.indices.contains(neighborIndex) ? entries[neighborIndex].id : nil
        display?.setGapStates(loading: store.loadingGapIDs.union([id]), failures: store.gapFailures.filter { $0.key != id })
        run(.action) { model in
            do {
                let added = try await model.store.loadGap(id, from: direction)
                guard !model.isStopped else { return }
                model.showGapStates()
                guard let added else { return }
                model.display?.show(model.store.entries, keeping: anchorID, cause: .background)
                model.updateUnreadCount()
                model.logger.info("notifications loadGap done added=\(added.count, privacy: .public)")
            } catch {
                model.showGapStates()
                model.handle(error, during: "loadGap") { _ in }
            }
        }
    }

    private func showGapStates() {
        display?.setGapStates(loading: store.loadingGapIDs, failures: store.gapFailures)
    }

    // MARK: - ストリーミング

    private func startStreaming() {
        guard !isStopped, !isDisabled, isInForeground, streamingSubscription == nil else { return }
        streamingSubscription = streamingHub.subscribe(.user) { [weak self] activity in
            self?.streamingDidChange(activity)
        }
    }

    /// 電波が戻ったときや、レート制限が明けたときに呼ぶ。失敗したままの読み込みと、切れているストリーミングをすぐやり直す。
    public func recover() {
        guard !isStopped, isInForeground else { return }
        // 切れていれば、セッションが再接続させ、つながったところで切れていた間を補う。
        if hasLoadedInitial, !isDisabled, streamingHub.isConnected {
            // つながったときの補完が、止められている間や電波のない間に失敗していることがある。
            fillFromLatest(purpose: .display)
        }
        retryFailedLoads()
    }

    /// 失敗したままの最初の読み込みか、末尾の読み込みをやり直す。最初の読み込みが済めば、そこでつなぐ。
    /// 無効にした通知は、使わないタイムラインへの通信になるので読まない。有効に戻したときに`setEnabled`でやり直す。
    private func retryFailedLoads() {
        guard !isDisabled else { return }
        if case .failed = contentState {
            start(purpose: .display)
        } else if case .failed = footerState {
            loadOlder(purpose: .display)
        }
    }

    // MARK: - 受け入れた保留中の通知の取り込み

    /// 保留中の通知を受け入れた。サーバーが取り込み終えたらタイムラインを再読み込みする。決まりはdocs/notification-filter.mdの「受け入れた通知の取り込み」にある。
    /// つながっていれば`notifications_merged`を待ち、つながっていなければ間をあけて問い合わせる。待つ間に切れて再接続したときも、イベントを逃したかもしれないので問い合わせる。
    public func didAcceptRequest() {
        guard !isStopped, hasLoadedInitial else { return }
        awaitsMerge = true
        guard !streamingHub.isConnected else { return }
        startMergeChecks()
    }

    /// つながっていない間、取り込みを間をあけて問い合わせる。問い合わせ尽きても待つのはやめず、次につながったときに問い合わせる。
    private func startMergeChecks() {
        guard awaitsMerge, mergeWait == nil, !streamingHub.isConnected else { return }
        mergeWait = run(.display) { model in
            defer { model.mergeWait = nil }
            for delay in Self.mergeCheckDelays {
                try? await model.clock.sleep(for: delay)
                // 待つ間につながったら、つながったときの問い合わせに任せる。
                guard !model.isStopped, !Task.isCancelled, model.awaitsMerge, !model.streamingHub.isConnected else { return }
                if await model.checkMerged() { return }
            }
        }
    }

    /// 取り込みが済んだかを1回問い合わせ、済んでいれば再読み込みする。済んだらtrue。
    private func checkMerged() async -> Bool {
        do {
            guard try await client.notificationRequestsMerged(), !isStopped, awaitsMerge else { return false }
        } catch {
            logger.error("notifications merged check failed: \(SciaLog.describe(error), privacy: .public)")
            return false
        }
        logger.info("notifications merged by check")
        mergeDidFinish()
        return true
    }

    /// つながったとき。待っている間にイベントを逃したかもしれないので、1回問い合わせる。
    private func checkMergedAfterConnecting() {
        guard awaitsMerge else { return }
        mergeWait?.cancel()
        mergeWait = nil
        run(.display) { _ = await $0.checkMerged() }
    }

    private func mergeDidFinish() {
        awaitsMerge = false
        mergeWait?.cancel()
        mergeWait = nil
        reloadAfterMerge()
    }

    /// 取り込まれた通知は古い日時のものもあり、タイムラインの途中に入るため、一番上から再読み込みして置き換え、一番上に置く。読んでいた位置は保たない。
    /// ほかの読み込みの途中なら、それが終わってから再読み込みする。
    private func reloadAfterMerge() {
        guard !isStopped, hasLoadedInitial else { return }
        guard !store.isLoading else {
            needsMergeReload = true
            return
        }
        needsMergeReload = false
        run(.display) { model in
            do {
                guard try await model.store.loadInitial() != nil else {
                    // 始めるまでのあいだに、ほかの読み込みが始まった。
                    model.needsMergeReload = true
                    return
                }
                guard !model.isStopped else { return }
                model.showEntries(cause: .background, placingAtTop: model.store.entries.first?.id)
                model.setFooterState(model.store.reachedEnd ? .reachedEnd : .idle)
                model.onReload()
            } catch {
                // 読めなければ今のタイムラインを残す。次にpull to refreshしたときや起動し直したときに出る。
                model.handle(error, during: "reloadAfterMerge") { _ in }
            }
        }
    }

    /// ストリーミングの接続の状態を、pull to refreshしたときに見せる表示へ伝える。
    public func showStreamingState(_ state: ConnectionDiagnostics.StreamingState?) {
        streamingStatus?.setState(state)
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
        logger.info("notifications streaming unsubscribe")
        streamingSubscription.cancel()
        self.streamingSubscription = nil
        // 購読をやめた後はイベントが届かないので、出していた表示を消す。
        display?.setOutageNotice(false)
    }

    private func streamingDidChange(_ activity: StreamingHub.Activity) {
        guard !isStopped else { return }
        switch activity {
        case .connected:
            logger.info("notifications streaming connected")
            fillFromLatest(purpose: .display)
            checkMergedAfterConnecting()
        case .event(.notification(let notification)):
            receive(notification)
        case .event(.notificationsMerged):
            logger.info("notifications merged")
            mergeDidFinish()
        case .event(.statusUpdate(let edited)):
            guard store.updateStatus(edited.id, { _ in edited }) else { return }
            showEntries(cause: .background)
        case .event(.delete(let id)):
            // 使う人の操作によらない削除なので、閉じる動きは付けない。
            guard store.removeStatus(id) else { return }
            showEntries(cause: .background)
        case .event:
            break
        case .poll:
            logger.info("notifications poll")
            fillFromLatest(purpose: .display)
            startMergeChecks()
        case .outage(let isOngoing):
            display?.setOutageNotice(isOngoing)
        }
    }

    private func receive(_ notification: MastodonNotification) {
        arrivalRate.record(at: now())
        streamingStatus?.setArrivalRate(arrivalRate)
        // receiveの戻り値は、保留が空から1件になったかで、受け取ったかではない。挿入を待つ間に続けて届いた通知も流すよう、保留が増えたかで見る。
        let pendingCount = store.pending.count
        if store.receive(notification) {
            scheduleInsertion()
        }
        if store.pending.count > pendingCount {
            onArrival?(notification, notification.status.map { filtering.verdict(for: $0) } ?? .none)
        }
        // 挿入までに読み終えられるよう、届いたらすぐアバターを読み始める。
        display?.prefetchAvatars(of: store.pending.map(TimelineEntry.notification))
    }

    #if DEBUG
    /// `scia-debug://inject/notifications`で読んだ通知を、ストリーミングで届いた通知と同じ経路で流す。サーバーにない通知なので、既読位置と補完の基準には使わない。
    public func inject(_ notifications: [MastodonNotification]) {
        guard !isStopped else { return }
        logger.info("debug inject notifications count=\(notifications.count, privacy: .public)")
        for notification in notifications {
            store.debugLocalOnlyIDs.insert(notification.id)
            receive(notification)
        }
    }
    #endif

    /// つながるたびと、つながらない間のポーリングで、切れていた間の通知を読む。
    /// - Parameter purpose: pull to refreshしたときは`.action`。つながったときやポーリングは`.display`。
    private func fillFromLatest(purpose: RequestPurpose) {
        #if DEBUG
        // 補完で読んだ新着はストアへ直接合流し、insertPendingの保留を通らないため、保留中は補完を始めない。
        // 保留を送る前に始まった補完は止めない。その結果は、保留中でもタイムラインに入る。
        if isHoldingArrivals() {
            isFillHeld = true
            logger.info("notifications fill held")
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
                model.logger.info("notifications fill start")
                // 呼んだ時点ではなく読み始める直前に変える。呼んでから読み始めるまでに前の補完が終わると、その終わりで戻ってしまうため。
                // 補完の最中ならストアはnilを返し、今の補完が続けて読むので、その終わりで状態を戻す。
                model.updateCatchUp { $0.begin() }
                guard let added = try await model.store.fillFromLatest(maxPages: maxPages, progress: { count in
                    model.updateCatchUp { $0.progress(readCount: count) }
                }), !model.isStopped else { return }
                model.updateCatchUp { $0.finish(at: model.now()) }
                model.showPauseAfterFill()
                model.logger.info("notifications fill done added=\(added.count, privacy: .public)")
                model.showFilledEntries(since: before)
            } catch {
                // 失敗しても、次につながったときに同じ基準から再読み込みする。
                model.updateCatchUp { $0.fail(error) }
                model.showPauseAfterFill()
                model.handle(error, during: "fill") { _ in }
                // 補完の最中に頼まれた補完を続けて読んで失敗しても、先に読めた通知は、失敗する前にストアへ入っている。
                if !model.isStopped {
                    model.showFilledEntries(since: before)
                }
            }
        }
    }

    /// 補完でタイムラインが変わっていれば画面に出す。
    private func showFilledEntries(since before: [TimelineEntry]) {
        // 待っている間に同じ通知がストリーミングで挿入されていても、ギャップを置いていることがある。
        // 読めなかった通知だけが増えたときも再描画するよう、表示する並びで比べる。
        guard store.entries != before else { return }
        showEntries(cause: .background)
        setFooterState(store.reachedEnd ? .reachedEnd : .idle)
    }

    /// 最初の通知が届いてから間隔をおいて、溜まった通知をまとめて挿入する。ホームと同じ間隔を使う。
    /// 挿入する前に、ホームと同じく、通知のアバターが読み込み終わるのを上限まで待つ。
    private func scheduleInsertion() {
        let interval = tuning.value(of: TuningCatalog.insertionInterval)
        run(.display) { model in
            try? await model.clock.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            let wait = Duration.seconds(model.tuning.value(of: TuningCatalog.arrivalAvatarWait))
            await model.display?.waitForAvatars(of: { model.store.pending.map(TimelineEntry.notification) }, within: wait)
            guard !Task.isCancelled else { return }
            if model.display?.isUserInteracting == true {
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

    /// 通知の対象の投稿の中身を変え、表示に関わる変化があれば再描画する。お気に入りなどの操作の結果を反映する。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard !isStopped, store.updateStatus(id, transform) else { return }
        showEntries(cause: .background)
    }

    /// 削除した投稿についての通知を除く。
    public func removeStatus(_ id: Status.ID) {
        guard !isStopped, store.removeStatus(id) else { return }
        showEntries(cause: .userAction)
    }

    /// ミュートしたハッシュタグの付いた投稿の通知を除き、あとから届いても足さない。使う人の操作の結果なので、閉じる動きで消す。
    public func setTag(_ name: String, excluded: Bool) {
        guard !isStopped else { return }
        guard excluded else {
            store.includeTag(name)
            return
        }
        guard store.excludeTag(name) else { return }
        showEntries(cause: .userAction)
    }

    /// 通知を隠すミュートか、ブロックをした相手からの通知を除き、あとから届いても足さない。使う人の操作の結果なので、閉じる動きで消す。
    /// 解除したら、また足すようにする。除いた通知は、再読み込みするまで戻さない。
    public func setAccount(_ id: String, excluded: Bool) {
        guard !isStopped else { return }
        guard excluded else {
            store.includeAccount(id)
            return
        }
        guard store.excludeAccount(id) else { return }
        showEntries(cause: .userAction)
    }

    /// 使う人が削除した通知を除く。グループなら、キーでグループごと除く。
    public func removeNotification(_ notification: MastodonNotification) {
        guard !isStopped, store.removeNotification(notification.id, groupKey: notification.groupKey) else { return }
        showEntries(cause: .userAction)
    }

    /// 片づけたフォローリクエストの通知と、同じユーザーからのリクエストの通知を除く。承認か却下が済んだときに呼ぶ。
    public func removeFollowRequests(answering request: MastodonNotification) {
        guard !isStopped, store.removeFollowRequests(answering: request) else { return }
        showEntries(cause: .userAction)
    }

    private func insertPending() {
        guard !isStopped else { return }
        #if DEBUG
        // 保留を解いたときに、releaseHeldArrivalsから挿入する。
        guard !isHoldingArrivals() else {
            logger.info("notifications insert pending held")
            return
        }
        #endif
        let added = store.flushPending()
        // 挿入した新着を描いてから、追従に戻す。
        defer { endResumeIfSettled() }
        logger.info("notifications insert pending added=\(added.count, privacy: .public)")
        guard !added.isEmpty else { return }
        showEntries(cause: .background)
    }

    // MARK: - 既読位置

    /// 既読位置は未読を数える助けで、読めなくても通知は表示できるため、トークンの失効以外の失敗では位置なしで進める。
    private func loadMarker() async throws -> String? {
        do {
            return try await client.marker(for: .notifications)
        } catch let error as MastodonAPIError where error.isUnauthorized {
            throw error
        } catch is FeatureUnavailable {
            return nil
        } catch {
            logger.error("notifications marker load failed: \(SciaLog.describe(error), privacy: .public)")
            return nil
        }
    }

    private func syncReadPosition() {
        run(.display) { model in
            do {
                guard let markerID = try await model.client.marker(for: .notifications), !model.isStopped else { return }
                model.store.applySavedMarker(markerID)
                model.updateUnreadCount()
            } catch {
                model.handle(error, during: "marker sync") { _ in }
            }
        }
    }

    /// 画面に表示されている通知が変わったときに呼ぶ。どんな読み進め方でも呼ぶ。
    /// どの行を渡すかと、どんな間は呼ばないかは`ReadVisibility`で決める。
    /// 通知はタブを開いて見るだけのことが多いため、一覧を操作していなければ（`TimelineDisplay.isUserInteracting`）、待たずに既読位置を保存する。
    /// 操作の最中は、`interactionDidSettle()`で保存するか、操作が止まってから`TuningCatalog.readPositionSaveDelay`が経ったら保存する。
    public func markRead(_ ids: [MastodonNotification.ID]) {
        store.markRead(ids)
        updateUnreadCount()
        if display?.isUserInteracting == true {
            readPosition?.didAdvance()
        } else {
            readPosition?.saveNow()
        }
    }

    /// 既読位置を待たずに保存し、保存し終えるまで待つ。保存している途中なら、その分と続けて読み進めた分を保存し終えるまで待つ。
    /// アプリを終了する前など、保存を待ってから進みたいときに呼ぶ。ストリーミングは切らない。保存するものがなければすぐ返る。
    /// 失敗しても投げない。失敗は表示に出さず、次に読み進めたときに保存し直す。バックグラウンドに入るときは、`enterBackground()`が保存する。
    public func saveReadPosition() async {
        await readPosition?.saveAndWait()
    }

    /// - Parameter cause: 並びを変える原因。使う人の操作の結果なら、消える行を閉じる動きで消す。
    private func showEntries(cause: TimelineChangeCause, placingAtTop topID: TimelineEntry.ID? = nil) {
        showGapStates()
        display?.show(store.entries, keeping: resumeAnchorID, placingAtTop: topID, cause: cause)
        updateUnreadCount()
    }

    private func updateUnreadCount() {
        display?.setUnreadCount(store.unreadCount, isLowerBound: store.hasUnloadedUnread)
        onUnreadCountChange?(store.unreadCount, store.hasUnloadedUnread)
    }

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        guard !isStopped, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        // 既読位置の保存など、このサーバーでは使えないと分かって止めた機能。止めたことは記録してあり、使う人に見せることもない。
        guard !(error is FeatureUnavailable) else { return }
        logger.error("notifications \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

extension NotificationsModel: SessionList {
    /// `session`の部品で作り、`session`と`session.statuses`に登録する。401は`session`へ流し、電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から受け取る。
    public convenience init(
        session: AccountSession,
        tuning: TuningStore,
        clock: any Clock<Duration>,
        now: @escaping () -> Date,
        backgroundTime: @escaping @MainActor (String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void = { _, _ in {} }
    ) {
        self.init(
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

extension NotificationsModel: SessionStatusList {}
