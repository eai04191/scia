public import Foundation
import os

/// 通知の読み込み、ストリーミング、既読位置、補完、新着の挿入スケジュールを担当し、結果を通知タイムライン画面（`TimelineDisplay`）へ通知する。
@MainActor
public final class NotificationsModel {
    /// 1回に読む件数。ホームと揃える。
    private static let pageSize = 40

    /// 結果を通知するタイムライン画面。
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    private let presenter = TimelinePresenter()
    /// タイムラインをオーバースクロールしたときに見せる、新着が届く経路の状態の表示先。弱く持つ。いつつないでも、今の状態を伝える。
    public var streamingStatus: (any StreamingStatusDisplay)? {
        get { arrivalPath.display }
        set { arrivalPath.display = newValue }
    }
    private let arrivalPath = StreamingStatusPresenter()
    /// 未読数が変化したときに呼ぶ（タブのバッジ表示用）。第2引数は実際の未読数がより多い可能性があるかどうか。
    public var onUnreadCountChange: ((Int, Bool) -> Void)?
    /// ストリーミングで新しい通知を受信したときに呼ぶ（ステータスバー通知用）。第2引数は通知内の投稿に適用したサーバーフィルターの判定結果。
    public var onArrival: ((MastodonNotification, FilterVerdict) -> Void)?
    /// タイムラインの初回読み込み時およびpull to refresh時に呼ぶ。保留中の通知リクエスト件数の再取得に使う。
    public var onReload: () -> Void = {}
    /// 通知内の投稿に適用するサーバーのフィルター。ステータスバーへ流す通知にもタイムラインと同様に適用する。
    public let filtering: StatusFiltering?
    private let store: NotificationStore
    private let client: MastodonClient
    private let streamingHub: StreamingHub
    private let tuning: TuningStore
    private let backgroundTime: @MainActor (String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void
    private let logger = SciaLog.logger(category: "notifications")
    /// このタイムラインで開始したタスクのスコープ。セッションの`TaskScope`の子であり、セッション終了時にも閉じる。
    private let tasks: TaskScope
    private var isStopped: Bool { tasks.isClosed }
    /// 実行中のタスク数。停止後に処理が走らないことをテストで確認するために使う。
    public var runningTaskCount: Int { tasks.runningCount }
    /// タイムライン全体の状態。失敗状態のままなら、通信回復やpull to refreshで再試行する。
    public var contentState: TimelineContentState { presenter.contentState }
    /// 末尾の読み込み状態。失敗状態のままなら、通信回復で再試行する。
    public var footerState: TimelineFooterState { presenter.footerState }
    /// 設定で無効化されているかどうか。購読せず、有効に戻したら再接続して無効期間を補完する。
    private var isDisabled = false
    /// `user`ストリームの購読。初回読み込み完了後に購読し、停止時やバックグラウンド移行時には解除する。
    private var streamingSubscription: StreamingHub.Subscription?
    private var hasLoadedInitial = false
    private var isInForeground = true
    private var readPosition: ReadPositionSaver?
    private var isWaitingForInteractionToSettle = false
    #if DEBUG
    /// 新着の挿入を保留しているか。デバッグURL（`scia-debug://arrivals/hold`）で切り替える。
    public var isHoldingArrivals: @MainActor () -> Bool = { false }
    /// 新着の挿入を保留している間に補完を見送ったかどうか。保留解除時に補完を実行する。
    private var isFillHeld = false
    #endif
    /// 保留中の通知リクエストを受け入れたあと、サーバー側のマージ完了をまだ確認できていない状態。
    private var awaitsMerge = false
    /// マージは完了したが他の読み込みが実行中だったため、再読み込みを待機している状態。完了後に再読み込みする。
    private var needsMergeReload = false
    /// 受け入れた保留通知のマージ完了をポーリングで待っているタスク。ストリーミング未接続時のみ実行する。
    private var mergeWait: Task<Void, Never>?
    /// マージ完了を確認するポーリング間隔（段階的に延長し、配列の末尾まで到達したら終了する）。
    private static let mergeCheckDelays: [Duration] = [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(32)]
    /// 実行中の補完数と、すべての完了を待っているpull to refreshの継続。
    private var activeFills = 0
    /// バックグラウンドから復帰後、切断中の補完が完了するまでのフラグ。最上部にいても自動追従せず、先頭に見えていた行の位置を保つ。
    /// 復帰後に開始した補完があり、実行中の補完がすべて終わり、その間に届いた新着も挿入し終えたら解除する。仕様はdocs/vision.mdの「タイムラインの動き」にある。
    private var keepsPositionAfterResume = false
    private var hasStartedFillAfterResume = false
    private var fillWaiters: [CheckedContinuation<Void, Never>] = []
    /// 実行中の補完の完了を待っているpull to refreshの数。待機開始を待たずにテストで検証するために使う。
    public var fillWaiterCount: Int { fillWaiters.count }

    /// 新着のバッチ挿入間隔の待機に使う`Clock`。テスト時は手動で進められる`Clock`に差し替える。
    private let clock: any Clock<Duration>
    /// 補完完了日時と通知受信日時に使う現在日時のプロバイダ。
    private let now: () -> Date

    /// - Parameter backgroundTime: バックグラウンドで既読位置を保存し終えるまで、OSにバックグラウンド実行延長を要求するクロージャ。終了時に呼ぶ完了ハンドラーを返し、OSの許可時間が尽きたら延長を終了して`onExpire`を呼ぶ。
    ///   バックグラウンドでアプリを一時停止するプラットフォーム（iOS）で渡し、停止しないプラットフォーム（macOS）では省略する。
    init(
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
        tasks.onClose { [weak self] in
            self?.stopStreaming()
            self?.resumeFillWaiters()
        }
    }

    /// - Parameter purpose: ユーザーが画面を開いたときや再試行を選択したときは`.action`。通信回復などで再試行するときは`.display`（レート制限中の一時停止時は送信しない）。
    private func start(purpose: RequestPurpose) {
        guard !isStopped else { return }
        hasStarted = true
        presenter.setContentState(.loading)
        run(purpose) { await $0.loadInitial() }
    }

    private var hasStarted = false

    /// 未開始であれば開始する。起動したときに読むなら起動したときに、開くまで読まないなら画面に出るたびに呼ぶ。
    public func startIfNeeded() {
        guard !hasStarted else { return }
        start(purpose: .action)
    }

    #if DEBUG
    /// 開始済みであれば、最初から再読み込みする。障害テスト用のデバッグURLで使う。
    public func reloadIfStarted() {
        guard hasStarted else { return }
        start(purpose: .action)
    }
    #endif

    /// 設定の有効・無効を切り替える。無効時は購読を解除し、有効に戻した際は読み込み済みであれば再接続する。
    public func setEnabled(_ isEnabled: Bool) {
        guard isDisabled == isEnabled else { return }
        isDisabled = !isEnabled
        if isDisabled {
            stopStreaming()
        } else {
            // 無効中は失敗した読み込みの再試行を見送っているため、有効化時に再試行する。
            retryFailedLoads()
            if hasLoadedInitial {
                startStreaming()
            }
        }
    }

    /// 読み込みを中断し、以後の結果を破棄する。セッション終了時は、これを呼ばなくても親の`TaskScope`が閉じることで停止する。
    public func stop() {
        tasks.close()
    }

    /// トークンが無効と分かったときに、セッションが呼ぶ。`stop()`で画面を外したあとなら何もしない。
    public func stopUntilLogin(as account: RequestAccount) {
        guard !isStopped else { return }
        stop()
        presenter.showLoginRequired(for: account)
    }

    /// バックグラウンド移行時に呼ぶ。接続を切断し、既読位置を保存する。
    /// バックグラウンドで接続を停止するプラットフォーム（iOS）から呼び、停止しないプラットフォーム（macOS）では呼ばなくてよい。既読位置は読み進めてから一定時間経過後に保存される。
    public func enterBackground() {
        isInForeground = false
        stopStreaming()
        readPosition?.cancelWaiting()
        readPosition?.saveNow(inBackground: true)
    }

    /// フォアグラウンドに復帰したときに呼ぶ。再接続して切断中の通知を補完し、他の端末で読み進めた既読位置を同期する。
    public func enterForeground() {
        isInForeground = true
        guard !isStopped else { return }
        // バックグラウンド中に通信が回復したりレート制限が解除されたりしても、その通知では読み込まない。復帰時のここで再試行する。
        retryFailedLoads()
        guard hasLoadedInitial else { return }
        keepsPositionAfterResume = true
        hasStartedFillAfterResume = false
        startStreaming()
        syncReadPosition()
    }

    /// - Parameter purpose: 自動読み込みなら`.display`。レート制限による一時停止中は送信せず失敗させる。
    @discardableResult
    private func run(_ purpose: RequestPurpose, _ operation: @escaping @MainActor (NotificationsModel) async -> Void) -> Task<Void, Never>? {
        tasks.run(purpose) { [weak self] in
            guard let self else { return }
            await operation(self)
            // マージ完了通知が読み込み中に届いていた場合は、読み込み終了後のここで再読み込みする。
            if needsMergeReload, !store.isLoading {
                reloadAfterMerge()
            }
        }
    }

    /// pull to refreshしたときに、最新の通知を取得して上に追加する。追加するのは先頭の通知より新しいもののみで、スクロール位置は維持する。
    /// 初回読み込みが失敗状態のままなら再試行する。保留中の新着は待機間隔を待たずに挿入する。
    public func refresh() async -> ActionFailure? {
        guard !isStopped, hasStarted, !isDisabled else { return nil }
        logger.info("notifications refresh")
        if !hasLoadedInitial {
            if case .failed = contentState {
                presenter.setContentState(.loading)
                await run(.action) { await $0.loadInitial() }?.value
            }
            return nil
        }
        // 補完実行中であれば、ストアはその補完の後に続けて読み込む。続きを読み終えるまでリフレッシュを完了させないよう、実行中の補完もすべて待つ。
        fillFromLatest(purpose: .action)
        if activeFills > 0 {
            await withCheckedContinuation { fillWaiters.append($0) }
        }
        guard !isStopped else { return nil }
        insertPending()
        onReload()
        return nil
    }

    /// 復帰後に開始した補完がすべて終わり、その間に受信した新着も挿入し終えたら、最上部での自動追従に戻す。
    private func endResumeIfSettled() {
        guard hasStartedFillAfterResume, activeFills == 0, store.pending.isEmpty else { return }
        keepsPositionAfterResume = false
        hasStartedFillAfterResume = false
    }

    /// 復帰後の補完が完了するまでは、最上部にいても自動追従しないよう、表示領域の上端にかかっている行を位置維持のアンカーとして渡す。
    private var resumeAnchorID: TimelineEntry.ID? {
        keepsPositionAfterResume ? display?.currentAnchorID() : nil
    }

    private func endFill() {
        activeFills -= 1
        guard activeFills == 0 else { return }
        endResumeIfSettled()
        resumeFillWaiters()
    }

    /// 補完を待っているpull to refreshを終わらせる。始まる前に止まった補完は本体が走らず、`endFill()`を呼ばないので、止まったときにも呼ぶ。
    private func resumeFillWaiters() {
        let waiters = fillWaiters
        fillWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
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
            // 既読位置は先頭ページの取得には使わないため、並行して取得する。
            async let marker = loadMarker()
            guard let notifications = try await store.loadInitial(), !isStopped else { return }
            let markerID = try await marker
            // 既読位置の待機中に停止されていた場合は、何も表示しない。
            guard !isStopped else { return }
            if let markerID {
                store.applySavedMarker(markerID)
            }
            showEntries(cause: .background, footer: .loaded(reachedEnd: store.reachedEnd))
            hasLoadedInitial = true
            arrivalPath.updateCatchUp { $0.finish(at: now()) }
            presenter.setContentState(.loaded)
            logger.info("notifications loadInitial done count=\(notifications.count, privacy: .public)")
            startStreaming()
            onReload()
        } catch {
            handle(error, during: "loadInitial") { presenter.setContentState(.failed($0)) }
        }
    }

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。古い通知を自動で読み込む。
    public func approachEnd() {
        loadOlder(purpose: .display)
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !isStopped, !presenter.isLoadingOlder, !store.isLoading, !store.reachedEnd, !store.isEmpty else { return }
        presenter.requestOlder()
        run(purpose) { model in
            do {
                let added = try await model.presenter.loadRequestedOlder { try await model.store.loadOlder() }
                guard !model.isStopped else { return }
                guard let added else {
                    // 頼んだあとに行がすべて消えて、続きがなくなった。ほかの読み込みが先に始まっていたときは、末尾はその結果に任せる。
                    if !model.store.isLoading { model.presenter.setFooterState(.loaded(reachedEnd: model.store.reachedEnd)) }
                    return
                }
                model.showEntries(cause: .background, footer: .loaded(reachedEnd: model.store.reachedEnd))
                model.logger.info("notifications loadOlder done added=\(added.count, privacy: .public)")
            } catch {
                model.handle(error, during: "loadOlder") { model.presenter.setFooterState(.failed($0)) }
            }
        }
    }

    /// 選択したギャップを1ページ分読み込む。閲覧側に隣接する行をアンカーにしてスクロール位置を保つ。ログアウトされて止まっていれば、その行に理由を出す。
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {
        guard !isStopped else {
            presenter.showLoginRequired(forGap: id)
            return
        }
        guard !presenter.isLoadingGap(id), !store.loadingGapIDs.contains(id) else { return }
        let entries = store.entries
        guard let index = entries.firstIndex(where: { $0.id == .gap(id) }) else { return }
        let neighborIndex = direction == .fromOlder ? entries.index(after: index) : entries.index(before: index)
        let anchorID = entries.indices.contains(neighborIndex) ? entries[neighborIndex].id : nil
        presenter.requestGap(id)
        showGapStates()
        run(.action) { model in
            do {
                let added = try await model.presenter.loadRequestedGap(id) { try await model.store.loadGap(id, from: direction) }
                guard !model.isStopped else { return }
                model.showGapStates()
                guard let added else { return }
                model.presenter.show(model.store.entries, keeping: anchorID, cause: .background)
                model.updateUnreadCount()
                model.logger.info("notifications loadGap done added=\(added.count, privacy: .public)")
            } catch {
                model.showGapStates()
                model.handle(error, during: "loadGap") { _ in }
            }
        }
    }

    private func showGapStates() {
        presenter.showGapStates(loading: store.loadingGapIDs, failures: store.gapFailures)
    }

    // MARK: - ストリーミング

    private func startStreaming() {
        guard !isStopped, !isDisabled, isInForeground, streamingSubscription == nil else { return }
        streamingSubscription = streamingHub.subscribe(.user) { [weak self] activity in
            self?.streamingDidChange(activity)
        }
    }

    /// 通信が回復したときやレート制限が解除されたときに呼ぶ。失敗状態の読み込みと切断中のストリーミングを即座に再試行する。
    public func recover() {
        guard !isStopped, isInForeground else { return }
        // 切断中であればセッションが再接続し、接続完了時に切断期間を補完する。
        if hasLoadedInitial, !isDisabled, streamingHub.isConnected {
            // 接続時の補完が、レート制限中やオフライン中に失敗していることがある。
            fillFromLatest(purpose: .display)
        }
        retryFailedLoads()
    }

    /// 失敗状態の初回読み込みまたは末尾の読み込みを再試行する。初回読み込みが完了すれば、その時点でストリーミングに接続する。
    /// 無効化中の通知は不要な通信を防ぐため読み込まず、有効に戻したときに`setEnabled`で再試行する。
    private func retryFailedLoads() {
        guard !isDisabled else { return }
        if case .failed = contentState {
            start(purpose: .display)
        } else if case .failed = footerState {
            loadOlder(purpose: .display)
        }
    }

    // MARK: - 受け入れた保留通知のマージ

    /// 保留中の通知リクエストを受け入れた。サーバー側のマージが完了したらタイムラインを再読み込みする。仕様はdocs/notification-filter.mdの「受け入れた通知の取り込み」にある。
    /// ストリーミング接続中であれば`notifications_merged`イベントを待ち、未接続なら一定間隔でポーリング確認する。待機中に切断して再接続した際も、イベントを取りこぼした可能性があるため確認する。
    func didAcceptRequest() {
        guard !isStopped, hasLoadedInitial else { return }
        awaitsMerge = true
        guard !streamingHub.isConnected else { return }
        startMergeChecks()
    }

    /// 未接続の間、マージ完了を一定間隔で問い合わせる。規定回数確認し終えても待機状態は維持し、次回接続時に確認する。
    private func startMergeChecks() {
        guard awaitsMerge, mergeWait == nil, !streamingHub.isConnected else { return }
        mergeWait = run(.display) { model in
            defer { model.mergeWait = nil }
            for delay in Self.mergeCheckDelays {
                try? await model.clock.sleep(for: delay)
                // 待機中に接続された場合は、接続時の確認処理に任せる。
                guard !model.isStopped, !Task.isCancelled, model.awaitsMerge, !model.streamingHub.isConnected else { return }
                if await model.checkMerged() { return }
            }
        }
    }

    /// マージが完了したかを1回問い合わせ、完了していれば再読み込みする。完了時はtrueを返す。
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

    /// ストリーミング接続時に呼ぶ。待機中にイベントを取りこぼした可能性があるため1回問い合わせる。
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

    /// マージされた通知には過去日時のものも含まれタイムラインの途中に入るため、先頭から再読み込みして置き換え、最上部に移動する（スクロール位置は維持しない）。
    /// 他の読み込みが実行中であれば、その完了後に再読み込みする。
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
                    // 開始までの間に他の読み込みが始まっていた。
                    model.needsMergeReload = true
                    return
                }
                guard !model.isStopped else { return }
                model.showEntries(cause: .background, placingAtTop: model.store.entries.first?.id, footer: .loaded(reachedEnd: model.store.reachedEnd))
                model.onReload()
            } catch {
                // 取得に失敗した場合は現在のタイムラインを維持する。次回のpull to refreshやアプリ再起動時に反映される。
                model.handle(error, during: "reloadAfterMerge") { _ in
                    // 再読み込みを頼んでから走り出すまでに頼まれた続きは、末尾をこの結果に任せて、読まれずに終わっている（`loadOlder(purpose:)`）。
                    guard model.footerState == .loading, !model.presenter.isLoadingOlder else { return }
                    model.presenter.setFooterState(.loaded(reachedEnd: model.store.reachedEnd))
                }
            }
        }
    }

    public func streamingStateDidChange(_ state: ConnectionDiagnostics.StreamingState?) {
        arrivalPath.setConnection(state)
    }

    /// 補完で429や503により制限されていた場合は一時停止中として表示する。補完結果の反映をブロックしないよう別タスクで確認する。
    private func showPauseAfterFill() {
        let attempt = arrivalPath.catchUp.attempt
        run(.display) { model in
            guard let until = await model.client.automaticRequestsPausedUntil() else { return }
            model.arrivalPath.updateCatchUp { $0.pause(after: attempt, until: until) }
        }
    }

    private func stopStreaming() {
        guard let streamingSubscription else { return }
        logger.info("notifications streaming unsubscribe")
        streamingSubscription.cancel()
        self.streamingSubscription = nil
        // 購読解除後はイベントが届かないため、障害通知の表示を消す。
        presenter.setOutageNotice(false)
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
            // ユーザー操作によらない削除のため、閉じるアニメーションは付けない。
            guard store.removeStatus(id) else { return }
            showEntries(cause: .background)
        case .event:
            break
        case .poll:
            logger.info("notifications poll")
            fillFromLatest(purpose: .display)
            startMergeChecks()
        case .outage(let isOngoing):
            presenter.setOutageNotice(isOngoing)
        }
    }

    private func receive(_ notification: MastodonNotification) {
        arrivalPath.recordArrival(at: now())
        // receiveの戻り値は保留キューが空から1件になったかどうかであり、受け入れたかではない。挿入待ち中に続けて届いた通知も流すため、保留数の増加で判定する。
        let pendingCount = store.pending.count
        if store.receive(notification) {
            scheduleInsertion()
        }
        if store.pending.count > pendingCount {
            onArrival?(notification, notification.status.flatMap { filtering?.verdict(for: $0) } ?? .none)
        }
        // 挿入までに読み込みを終えられるよう、受信直後にアバター画像のプリフェッチを開始する。
        display?.prefetchAvatars(of: store.pending.map(TimelineEntry.notification))
    }

    #if DEBUG
    /// `scia-debug://inject/notifications`で読み込んだ通知を、ストリーミング受信と同じ経路で流す。サーバーに存在しない通知のため、既読位置や補完の基準には使わない。
    public func inject(_ notifications: [MastodonNotification]) {
        guard !isStopped else { return }
        logger.info("debug inject notifications count=\(notifications.count, privacy: .public)")
        for notification in notifications {
            store.debugLocalOnlyIDs.insert(notification.id)
            receive(notification)
        }
    }
    #endif

    /// 接続時および非接続時のポーリングで、切断中の通知を補完する。
    /// - Parameter purpose: pull to refresh時は`.action`。接続時やポーリング時は`.display`。
    private func fillFromLatest(purpose: RequestPurpose) {
        #if DEBUG
        // 補完で取得した新着はストアへ直接マージされ、`insertPending`の保留を経由しないため、新着挿入の保留中は補完を開始しない。
        // 保留開始前に走り始めた補完は中断せず、その結果は保留中でもタイムラインに反映する。
        if isHoldingArrivals() {
            isFillHeld = true
            logger.info("notifications fill held")
            return
        }
        #endif
        // 実行開始前にカウントする。タスク起動前にpull to refreshが待機に入っても、この補完を待てるようにするため。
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
                // メソッド呼び出し時ではなく読み込み開始直前に状態を更新する。開始待ちの間に前の補完が終わると、状態がリセットされてしまうため。
                // 補完実行中ならストアはnilを返し、現在の補完が継続して読み込むため、その完了時に状態を戻す。
                model.arrivalPath.updateCatchUp { $0.begin() }
                guard let added = try await model.store.fillFromLatest(maxPages: maxPages, progress: { count in
                    model.arrivalPath.updateCatchUp { $0.progress(readCount: count) }
                }), !model.isStopped else { return }
                model.arrivalPath.updateCatchUp { $0.finish(at: model.now()) }
                model.showPauseAfterFill()
                model.logger.info("notifications fill done added=\(added.count, privacy: .public)")
                model.showFilledEntries(since: before)
            } catch {
                // 失敗しても、次回接続時に同じ基準位置から再試行する。
                model.arrivalPath.updateCatchUp { $0.fail(error) }
                model.showPauseAfterFill()
                model.handle(error, during: "fill") { _ in }
                // 補完中に追加で要求された補完の途中で失敗しても、先行して取得できた通知はエラー前にストアへ反映されている。
                if !model.isStopped {
                    model.showFilledEntries(since: before)
                }
            }
        }
    }

    /// 補完によってタイムラインに変更があれば画面へ反映する。
    private func showFilledEntries(since before: [TimelineEntry]) {
        // 待機中に同じ通知がストリーミングで挿入済みでも、ギャップが配置されていることがある。
        // 読み取り不可通知だけが増えた場合も再描画されるよう、表示用のエントリー配列で比較する。
        guard store.entries != before else { return }
        // 0件の状態から最新ページを読み込んだときは、その先に古い通知が残っている可能性がある。
        showEntries(cause: .background, footer: presenter.footerKeepingOlderLoad(.loaded(reachedEnd: store.reachedEnd)))
    }

    /// 最初の通知を受信してから一定間隔をおいて、溜まった通知をバッチ挿入する（ホームと同じ間隔を使用）。
    /// 挿入前に、ホームと同様にアバター画像の読み込み完了を上限時間まで待つ。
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
    /// `scia-debug://arrivals/release`で保留を解除したとき、見送っていた補完を開始し、溜まった新着を挿入する。操作中であれば操作完了後に挿入する。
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

    /// スクロールが停止したとき、または行の選択操作が終わったときに呼ぶ。待機中の新着を挿入し、既読位置を即座に保存する。
    /// 操作中かは確かめないので、次の間は呼ばない。
    /// - 行を選んでいる間。スクロールが停止しても呼ばず、選ぶのをやめたときに呼ぶ。新着で行がずれると、選択しようとした行を選択し損なうため（docs/batch-actions.md）
    /// - 選択操作が終わっても、スクロールが続いている間。停止したときに呼ぶ
    ///
    /// UIKitは、指を止めて離したことを伝える時点では`isTracking`にまだtrueを返すので、ここで`TimelineDisplay.isUserInteracting`を見ると、停止しても新着が挿入されない。
    /// 呼ばれなくても、既読位置は読み進めてから一定時間経過後に保存される（`markRead(_:)`）。
    public func interactionDidSettle() {
        readPosition?.saveNow()
        guard isWaitingForInteractionToSettle else { return }
        isWaitingForInteractionToSettle = false
        insertPending()
    }

    /// 通知に含まれる投稿を更新し、表示に関わる変更があれば再描画する。お気に入り等の操作結果を反映する。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard !isStopped, store.updateStatus(id, transform) else { return }
        showEntries(cause: .background)
    }

    /// 削除された投稿に関する通知を除外する。
    public func removeStatus(_ id: Status.ID) {
        guard !isStopped, store.removeStatus(id) else { return }
        showEntries(cause: .userAction)
    }

    /// ミュートしたハッシュタグ付きの投稿の通知を除外し、以後届いても追加しない。ユーザー操作による結果なので、閉じるアニメーション付きで削除する。
    public func setTag(_ name: String, excluded: Bool) {
        guard !isStopped else { return }
        guard excluded else {
            store.includeTag(name)
            return
        }
        guard store.excludeTag(name) else { return }
        showEntries(cause: .userAction)
    }

    /// 通知を非表示にするミュート、またはブロックした相手からの通知を除外し、以後届いても追加しない。ユーザー操作による結果なので、閉じるアニメーション付きで削除する。
    /// 解除したら再び追加する。除外済みの通知は、再読み込みするまで復元しない。
    public func setAccount(_ relationship: Relationship) {
        guard !isStopped else { return }
        guard relationship.hidesNotifications else {
            store.includeAccount(relationship.id)
            return
        }
        guard store.excludeAccount(relationship.id) else { return }
        showEntries(cause: .userAction)
    }

    /// ユーザーが削除した通知を除外する。グループの場合はキーでグループごと除外する。`SessionStatuses`から呼ばれる。
    public func removeNotification(_ notification: MastodonNotification) {
        guard !isStopped, store.removeNotification(notification.id, groupKey: notification.groupKey) else { return }
        showEntries(cause: .userAction)
    }

    /// 処理済みのフォローリクエスト通知と、同一ユーザーからの他のフォローリクエスト通知を除外する。承認か却下が済んだときに`SessionStatuses`から呼ばれる。
    public func removeFollowRequests(answering request: MastodonNotification) {
        guard !isStopped, store.removeFollowRequests(answering: request) else { return }
        showEntries(cause: .userAction)
    }

    private func insertPending() {
        guard !isStopped else { return }
        #if DEBUG
        // 保留解除時にreleaseHeldArrivalsから挿入する。
        guard !isHoldingArrivals() else {
            logger.info("notifications insert pending held")
            return
        }
        #endif
        let added = store.flushPending()
        // 挿入した新着を描画してから、自動追従に戻す。
        defer { endResumeIfSettled() }
        logger.info("notifications insert pending added=\(added.count, privacy: .public)")
        guard !added.isEmpty else { return }
        showEntries(cause: .background)
    }

    // MARK: - 既読位置

    /// 既読位置は未読カウントの補助であり、取得できなくても通知自体は表示できるため、認証失効以外のエラーでは既読位置なしで続行する。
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

    /// 画面に表示されている行が変わったときに呼ぶ。読み進め方を問わず呼ぶ。
    /// 対象となる行と呼び出しを抑制する条件は`ReadVisibility`で決める。
    /// 通知はタブを開いて閲覧するだけのことが多いため、一覧を操作中でなければ（`TimelineDisplay.isUserInteracting`）待機せず即座に既読位置を保存する。
    /// 操作中の場合は、`interactionDidSettle()`で保存するか、操作終了から`TuningCatalog.readPositionSaveDelay`経過後に保存する。
    public func markRead(_ rows: [TimelineEntry.ID]) {
        let ids = rows.compactMap { if case .notification(let id) = $0 { id } else { nil } }
        guard !ids.isEmpty else { return }
        store.markRead(ids)
        updateUnreadCount()
        if display?.isUserInteracting == true {
            readPosition?.didAdvance()
        } else {
            readPosition?.saveNow()
        }
    }

    /// 既読位置を遅延なく即座に保存し、完了まで待機する。保存中であれば、その保存と後続の進行分の保存が完了するまで待つ。
    /// アプリ終了前など、保存完了を待ってから次へ進みたいときに呼ぶ。ストリーミングは切断せず、保存対象がなければ即座に返る。
    /// 失敗してもエラーを投げず表示にも出さず、次回読み進めたときに再保存する。バックグラウンド移行時は`enterBackground()`が保存する。
    public func saveReadPosition() async {
        await readPosition?.saveAndWait()
    }

    /// - Parameter cause: 変更の原因。ユーザー操作による結果なら、削除行を閉じるアニメーション付きで消す。
    /// - Parameter footer: 変更に合わせて替わる末尾の状態。
    private func showEntries(cause: TimelineChangeCause, placingAtTop topID: TimelineEntry.ID? = nil, footer: TimelineFooterState? = nil) {
        showGapStates()
        presenter.show(store.entries, keeping: resumeAnchorID, placingAtTop: topID, cause: cause, footer: footer)
        updateUnreadCount()
    }

    private func updateUnreadCount() {
        presenter.setUnreadCount(store.unreadCount, isLowerBound: store.hasUnloadedUnread)
        onUnreadCountChange?(store.unreadCount, store.hasUnloadedUnread)
    }

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        guard !isStopped, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        // 既読位置の保存など、このサーバーで非対応と判明して停止した機能。停止済みであることは記録されており、ユーザーには表示しない。
        guard !(error is FeatureUnavailable) else { return }
        logger.error("notifications \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

extension NotificationsModel: SessionList {
    /// `session`の構成要素から初期化し、`session`と`session.statuses`に登録する。401は`session`へ通知し、通信回復時の再試行やトークン無効時の停止を`session`から受け取る。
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

extension NotificationsModel: TimelineModel {}
