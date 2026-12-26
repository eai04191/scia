public import Foundation
import os
import Synchronization

/// ホームや公開タイムラインの読み込み、ストリーミング、既読位置、ポーリング、補完、新着の挿入スケジュールを担当し、結果をタイムライン画面（`TimelineDisplay`）へ通知する。
/// タブのタイムラインのほか、ナビゲーションにプッシュするハッシュタグのタイムラインにも使う。
@MainActor
public final class FeedTimelineModel {
    /// 1回に読む件数。APIの上限が40件。
    public static let pageSize = 40

    public let feed: TimelineFeed
    /// このタイムラインに適用するサーバーのフィルター。画面の警告の折りたたみにも同じものを使う。
    public let filtering: StatusFiltering?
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
    private let store: TimelineStore
    private let client: MastodonClient
    private let streamingHub: StreamingHub
    private let tuning: TuningStore
    private let backgroundTime: @MainActor (String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void
    private let logger = SciaLog.logger(category: "timeline")
    /// このタイムラインで開始したタスクのスコープ。セッションの`TaskScope`の子であり、セッション終了時にも閉じる。
    private let tasks: TaskScope
    /// 実行中の読み込みなどのタスク数。キャンセルしたものも、終了までカウントする。停止後に処理が走らないことをテストで確認するために使う。
    public var runningTaskCount: Int { tasks.runningCount }
    /// 新着のバッチ挿入間隔、ポーリング、再生成中のリトライ待機に使う`Clock`。テスト時は手動で進められる`Clock`に差し替える。
    public let clock: any Clock<Duration>
    /// 補完完了日時、新着受信日時、ダミー投稿の日時に使う現在日時のプロバイダ。テスト時は固定の日時に差し替える。
    public let now: () -> Date
    public var isStopped: Bool { tasks.isClosed }
    /// タイムライン全体の状態。失敗状態のままなら、通信回復やpull to refreshで再試行する。
    public var contentState: TimelineContentState { presenter.contentState }
    /// 末尾の読み込み状態。失敗状態のままなら、通信回復で再試行する。
    public var footerState: TimelineFooterState { presenter.footerState }
    /// 設定で無効化されているか、サーバーが読み取りを許可していない状態。購読せず、有効に戻したら再接続して無効期間を補完する。
    private var isDisabled: Bool { isDisabledInSettings || isUnavailable }
    private var isDisabledInSettings = false
    /// サーバーがこのタイムラインの取得を許可していない。取得も購読も行わず、利用不可として表示する（docs/tabs.md）。
    private var isUnavailable = false
    private var hasStarted = false
    /// タイムラインのストリーム購読。初回読み込み完了後に購読し、停止時やバックグラウンド移行時には解除する。
    private var streamingSubscription: StreamingHub.Subscription?
    public var isSubscribedToStreaming: Bool { streamingSubscription != nil }
    /// 初回読み込みが完了したかどうか。空のホームでも、読み込み完了後であればストリーミングに接続する。
    private var hasLoadedInitial = false
    /// 初回読み込みの完了時に、成功・失敗を問わず1回だけ呼ばれるコールバック。起動時に、他の通信をホーム表示まで待機させるために使う。
    public var onInitialLoadFinished: (@MainActor () -> Void)?
    /// バックグラウンド状態では接続しない。初回読み込み中にバックグラウンドへ移行しても、読み込み完了後に接続しないようにする。
    private var isInForeground = true
    /// スクロール接近による自動読み込みに失敗した、または進展しなかったギャップ。リトライを繰り返さないよう、タップされるまで自動では読み込まない。
    private var autoLoadFailedGapIDs: Set<String> = []
    /// 既読位置を保存するハンドラー。既読位置を持たないタイムラインではnil。
    private var readPosition: ReadPositionSaver?
    /// 新着を挿入するタイミングに達したが、スクロール等の操作中のため完了を待っている状態。
    private var isWaitingForInteractionToSettle = false
    #if DEBUG
    /// 新着の挿入を保留しているか。デバッグURL（`scia-debug://arrivals/hold`）で切り替える。
    public var isHoldingArrivals: @MainActor () -> Bool = { false }
    /// 新着の挿入を保留している間に補完を見送ったかどうか。保留解除時に補完を実行する。
    private var isFillHeld = false
    #endif
    /// サーバーがホームを再生成中だったため、時間をおいて補完を再試行するタスク。再試行が完了するまで次の予約は行わない。
    private var regeneratingRetryTask: Task<Void, Never>?
    /// 画面が前面に表示されているかどうか。ストリームで完結しないタイムラインでは、表示中のみ定期的に新着を再読み込みする。
    private var isVisible = false
    /// 画面表示中に新着を定期再読み込みするポーリングタスク。
    private var pollingTask: Task<Void, Never>?
    /// 実行中の補完数と、すべての完了を待っているpull to refreshの継続。
    private var activeFills = 0
    /// バックグラウンドから復帰後、切断中の補完が完了するまでのフラグ。最上部にいても自動追従せず、先頭に見えていた行の位置を保つ。
    /// 復帰後に開始した補完があり、実行中の補完がすべて終わり、その間に届いた新着も挿入し終えたら解除する。仕様はdocs/vision.mdの「タイムラインの動き」にある。
    private var keepsPositionAfterResume = false
    private var hasStartedFillAfterResume = false
    private var fillWaiters: [CheckedContinuation<Void, Never>] = []
    /// 実行中の補完の完了を待っているpull to refreshの数。待機開始を待たずにテストで検証するために使う。
    public var fillWaiterCount: Int { fillWaiters.count }

    /// - Parameter backgroundTime: バックグラウンドで既読位置を保存し終えるまで、OSにバックグラウンド実行延長を要求するクロージャ。終了時に呼ぶ完了ハンドラーを返し、OSの許可時間が尽きたら延長を終了して`onExpire`を呼ぶ。
    ///   バックグラウンドでアプリを一時停止するプラットフォーム（iOS）で渡し、停止しないプラットフォーム（macOS）では省略する。
    init(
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

    /// - Parameter purpose: ユーザーが画面を開いたときや再試行を選択したときは`.action`。通信回復などで再試行するときは`.display`（レート制限中の一時停止時は送信しない）。
    private func start(purpose: RequestPurpose) {
        guard !isStopped else { return }
        hasStarted = true
        guard !isUnavailable else {
            setContentState(.unavailable)
            return
        }
        setContentState(.loading)
        // 起動時は、画面の構築完了でメインスレッドが空くのを待たずに読み込みを開始する。表示までの待ち時間が構築時間と通信時間の合計にならないようにするため。
        tasks.runImmediately(purpose) { [weak self] in await self?.loadInitial() }
    }

    /// 未開始であれば開始する。起動したときに読むタイムラインでは起動したときに、開くまで読み込まないタイムラインでは画面に出るたびに呼ぶ。
    public func startIfNeeded() {
        guard !hasStarted else { return }
        start(purpose: .action)
    }

    #if DEBUG
    /// 開始済みのタイムラインのみ再読み込みする。障害テスト用のデバッグURLで、未表示のタイムラインまで読み込み始めないようにする。
    public func reloadIfStarted() {
        guard hasStarted else { return }
        start(purpose: .action)
    }
    #endif

    /// 設定の有効・無効を切り替える。無効時は購読を解除し、有効に戻した際は読み込み済みであれば再接続する。
    public func setEnabled(_ isEnabled: Bool) {
        guard isDisabledInSettings == isEnabled else { return }
        isDisabledInSettings = !isEnabled
        if isDisabled {
            stopReading()
        } else {
            // 無効中は失敗した読み込みの再試行を見送っているため、有効化時に再試行する。
            retryFailedLoads()
            if hasLoadedInitial {
                startStreaming()
                startPolling()
            }
        }
    }

    /// サーバーがこのタイムラインの取得を許可していないと判明したときに呼ぶ。購読を解除し、以後は読み込まず利用不可として表示する（元には戻さない）。
    /// 実行中の読み込みは中断しないが、完了しても読み込み済みにはせず、購読も行わない。
    public func markUnavailableOnServer() {
        guard !isUnavailable else { return }
        isUnavailable = true
        logger.info("\(self.feed.name, privacy: .public) unavailable on server")
        stopReading()
        arrivalPath.setConnection(nil)
        setContentState(.unavailable)
        presenter.setFooterState(.idle)
    }

    /// ストリーム購読と、遅延再読み込み・ポーリングを停止する。
    private func stopReading() {
        stopStreaming()
        // 再生成中のリトライも、使わないタイムラインへの通信になるため停止する。有効に戻したら接続時に補完する。
        cancelRegeneratingRetry()
        stopPolling()
    }

    /// 読み込みを中断し、以後の結果を破棄する。ログアウト等で画面を破棄するときや、プッシュしたタイムラインがナビゲーションからポップされたときに呼ぶ。
    /// セッション終了時は、これを呼ばなくても親の`TaskScope`が閉じることで停止する。
    public func stop() {
        tasks.close()
    }

    /// トークンが無効と分かったときに、セッションが呼ぶ。`stop()`で画面を外したあとなら何もしない。
    public func stopUntilLogin(as account: RequestAccount) {
        guard !isStopped else { return }
        stop()
        presenter.showLoginRequired(for: account)
    }

    /// 停止時（`stop()`またはセッション終了時）に呼ぶコールバックを追加する。購読解除後に追加順で実行される。
    public func onStop(_ action: @escaping @MainActor () -> Void) {
        tasks.onClose(action)
    }

    /// `TaskScope`が閉じたときに呼ばれる。実行中のタスクは`TaskScope`側でキャンセルされるため、ここでは`Task`以外のリソースを停止する。
    private func didStop() {
        stopStreaming()
        regeneratingRetryTask = nil
        pollingTask = nil
        resumeFillWaiters()
    }

    /// バックグラウンド移行時に呼ぶ。バックグラウンドでは接続が切断されるため自ら切断し、既読位置を保存する。
    /// バックグラウンドで接続を停止するプラットフォーム（iOS）から呼び、停止しないプラットフォーム（macOS）では呼ばなくてよい。既読位置は読み進めてから一定時間経過後に保存される。
    public func enterBackground() {
        isInForeground = false
        stopStreaming()
        // 復帰時は、再接続完了時に補完する。
        cancelRegeneratingRetry()
        stopPolling()
        readPosition?.cancelWaiting()
        readPosition?.saveNow(inBackground: true)
    }

    /// フォアグラウンドに復帰したときに呼ぶ。再接続して切断中の投稿を補完し、他の端末で読み進めた既読位置を同期する。
    /// 初回読み込みが未完了の場合は、完了時に接続するため何もしない。
    public func enterForeground() {
        isInForeground = true
        guard !isStopped else { return }
        // バックグラウンド中に通信が回復したりレート制限が解除されたりしても、その通知では読み込まない。復帰時のここで再試行する。
        retryFailedLoads()
        guard hasLoadedInitial else { return }
        keepsPositionAfterResume = true
        hasStartedFillAfterResume = false
        startStreaming()
        // ストリームに接続できない環境でも、表示中のタイムラインはすぐ読み込む。接続時の補完と重複した場合はストア側で1つにまとめられる。
        if feed.readsWhileShown, isVisible, !isDisabled {
            fillFromLatest(purpose: .display)
        }
        startPolling()
        syncReadPosition()
    }

    // MARK: - 表示中の定期再読み込み

    /// 画面に表示されたか、非表示になったかを通知する。どのタイムラインに対して何度呼んでもよい。
    /// ポーリングが必要なタイムライン（`TimelineFeed.readsWhileShown`：ユーザーのハッシュタグ）のみ、表示時に非表示中の新着を取得し、
    /// 表示中は一定間隔で再読み込みして、非表示になったら停止する。非表示中は取得せず、通信を表示中の1タイムライン分に抑える。
    /// 他のタイムラインはストリーミングで新着を受信するため、呼んでも取得しない。
    public func setVisible(_ isVisible: Bool) {
        guard feed.readsWhileShown, self.isVisible != isVisible else { return }
        self.isVisible = isVisible
        guard isVisible else {
            stopPolling()
            return
        }
        if !isStopped, !isDisabled, isInForeground {
            // 非表示中に見送っていた失敗済み読み込みの再試行。
            retryFailedLoads()
            if hasLoadedInitial {
                fillFromLatest(purpose: .display)
            }
        }
        startPolling()
    }

    /// ストリーム由来の補完トリガー（接続時、切断中のポーリング、投稿受信時）で読み込む。
    /// ユーザーのハッシュタグは非表示中には読み込まない。表示されたときに`setVisible`で読み込むため、非表示中の新着も取りこぼさない。
    private func fillFromLatestIfShownWhenNeeded() {
        guard !feed.readsWhileShown || isVisible else { return }
        fillFromLatest(purpose: .display)
    }

    private func startPolling() {
        guard isVisible, !isStopped, !isDisabled, isInForeground, pollingTask == nil else { return }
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

    /// 通信が回復したときやレート制限が解除されたときに呼ぶ。失敗状態の読み込みと切断中のストリーミングを即座に再試行する。
    public func recover() {
        guard !isStopped, isInForeground else { return }
        autoLoadFailedGapIDs.removeAll()
        // 切断中であればセッションが再接続し、接続完了時に切断期間を補完する。
        if hasLoadedInitial, !isDisabled, streamingHub.isConnected {
            // 接続時の補完が、レート制限中やオフライン中に失敗していることがある。
            fillFromLatestIfShownWhenNeeded()
        }
        retryFailedLoads()
    }

    /// 失敗状態の初回読み込みまたは末尾の読み込みを再試行する。初回読み込みが完了すれば、その時点でストリーミングに接続する。
    /// ユーザーのハッシュタグは非表示中には読み込まず、表示されたときに`setVisible`で再試行する。
    /// 無効化中のタイムラインも不要な通信を防ぐため読み込まず、有効に戻したときに`setEnabled`で再試行する。
    private func retryFailedLoads() {
        guard !isDisabled, !feed.readsWhileShown || isVisible else { return }
        if case .failed = contentState {
            start(purpose: .display)
        } else if case .failed = footerState {
            loadOlder(purpose: .display)
        }
    }

    public func streamingStateDidChange(_ state: ConnectionDiagnostics.StreamingState?) {
        // 利用不可のタイムラインは購読しないため、接続中であっても未接続として表示する。
        arrivalPath.setConnection(isUnavailable ? nil : state)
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
        logger.info("\(self.feed.name, privacy: .public) streaming unsubscribe")
        streamingSubscription.cancel()
        self.streamingSubscription = nil
        // 購読解除後はイベントが届かないため、障害通知の表示を消す。
        presenter.setOutageNotice(false)
    }

    private func setContentState(_ state: TimelineContentState) {
        // 利用不可と判明したあとに完了した読み込みは、読み込み済みや失敗として扱わない。
        presenter.setContentState(isUnavailable ? .unavailable : state)
    }

    /// - Parameter purpose: 自動読み込みなら`.display`。レート制限による一時停止中は送信せず失敗させる。
    @discardableResult
    private func run(_ purpose: RequestPurpose, _ operation: @escaping @MainActor (FeedTimelineModel) async -> Void) -> Task<Void, Never>? {
        tasks.run(purpose) { [weak self] in
            guard let self else { return }
            await operation(self)
        }
    }

    /// タイムラインをpull to refreshしたときに、最新の投稿を取得して上に追加する。追加するのは先頭の投稿より新しいもののみで、スクロール位置は維持する。
    /// 初回読み込みが失敗状態のままなら再試行する。保留中の新着は待機間隔を待たずに挿入する。
    public func refresh() async -> ActionFailure? {
        guard !isStopped, hasStarted, !isDisabled else { return nil }
        logger.info("\(self.feed.name, privacy: .public) refresh")
        if !hasLoadedInitial {
            if case .failed = contentState {
                setContentState(.loading)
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
        return nil
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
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
            // 既読位置もメインスレッドが空くのを待たず、最新ページと並行して取得する。
            let loadedMarker = Mutex<String?>(nil)
            let loaded = try await store.loadInitial { [marker = feed.marker, client, feedName = feed.name, logger] in
                let id = try await Self.loadMarker(marker, client: client, feedName: feedName, logger: logger)
                loadedMarker.withLock { $0 = id }
                return id
            }
            let markerID = loadedMarker.withLock { $0 }
            // 読み込み中の重複によりスキップされた場合は、実行中の読み込み完了時にコールバックを呼ぶ。
            guard let statuses = loaded else { return }
            defer { finishInitialLoad() }
            guard !isStopped else { return }
            // 前回読んだ箇所から続きを読めるよう、既読位置の投稿を最上部に配置する。新着投稿はその上に並ぶ。
            let topID = markerID.flatMap { id in store.statuses.contains { $0.id == id } ? TimelineEntry.ID.status(id) : nil }
            presenter.show(store.entries, placingAtTop: topID, cause: .background, footer: .loaded(reachedEnd: store.reachedEnd))
            updateUnreadCount()
            hasLoadedInitial = true
            arrivalPath.updateCatchUp { $0.finish(at: now(), isRegenerating: store.isRegenerating) }
            setContentState(store.isEmpty && store.isRegenerating ? .regenerating : .loaded)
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

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。古い投稿を自動で読み込む。
    public func approachEnd() {
        loadOlder(purpose: .display)
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !isStopped, !isUnavailable, !presenter.isLoadingOlder, !store.isLoading, !store.reachedEnd, !store.isEmpty else { return }
        presenter.requestOlder()
        run(purpose) { model in
            model.logger.info("\(model.feed.name, privacy: .public) loadOlder start")
            do {
                let added = try await model.presenter.loadRequestedOlder { try await model.store.loadOlder() }
                guard !model.isStopped else { return }
                guard let added else {
                    // 頼んだあとに行がすべて消えて、続きがなくなった。ほかの読み込みが先に始まっていたときは、末尾はその結果に任せる。
                    if !model.store.isLoading { model.presenter.setFooterState(.loaded(reachedEnd: model.store.reachedEnd)) }
                    return
                }
                model.presenter.show(model.store.entries, keeping: model.resumeAnchorID, cause: .background, footer: .loaded(reachedEnd: model.store.reachedEnd))
                // 再構築すると期限切れフィルターの投稿が復帰して未読数が変わることがある。既読通知は位置が進まないと再計算しないため、ここで更新する。
                model.updateUnreadCount()
                model.logger.info("\(model.feed.name, privacy: .public) loadOlder done added=\(added.count, privacy: .public) reachedEnd=\(model.store.reachedEnd, privacy: .public)")
            } catch {
                model.handle(error, during: "loadOlder") { model.presenter.setFooterState(.failed($0)) }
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
            presenter.setOutageNotice(isOngoing)
        }
    }

    /// 接続時および非接続時のポーリングで、切断中の投稿を補完する。1ページに収まらなければギャップを配置する。
    /// - Parameter purpose: pull to refresh時は`.action`。接続時やポーリング時は`.display`。
    private func fillFromLatest(purpose: RequestPurpose) {
        #if DEBUG
        // 補完で取得した新着はストアへ直接マージされ、`insertPending`の保留を経由しないため、新着挿入の保留中は補完を開始しない。
        // 保留開始前に走り始めた補完は中断せず、その結果は保留中でもタイムラインに反映する。
        if isHoldingArrivals() {
            isFillHeld = true
            logger.info("\(self.feed.name, privacy: .public) fill held")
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
                model.logger.info("\(model.feed.name, privacy: .public) fill start")
                // メソッド呼び出し時ではなく読み込み開始直前に状態を更新する。開始待ちの間に前の補完が終わると、状態がリセットされてしまうため。
                // 補完実行中ならストアはnilを返し、現在の補完が継続して読み込むため、その完了時に状態を戻す。
                model.arrivalPath.updateCatchUp { $0.begin() }
                guard let added = try await model.store.fillFromLatest(maxPages: maxPages, progress: { count in
                    model.arrivalPath.updateCatchUp { $0.progress(readCount: count) }
                }), !model.isStopped else { return }
                // 再生成中かどうかは、下の再試行予約と同じくストアの直近の読み込み状態で判定する。補完が206を受けて残りを読んでいる間に
                // 末尾の読み込みが200で終わると、補完結果は揃っていないのに再生成中でない扱いになり、再試行が予約されず時刻も進んでしまう。
                // 発生するのは再生成中に補完と末尾読み込みが競合したときのみであり、補完ごとの結果を返すようストアを変更する必要があるためスコープ外としている。
                // 状態表示と再試行予約が食い違わないよう、同じ値を参照する。
                model.arrivalPath.updateCatchUp { $0.finish(at: model.now(), isRegenerating: model.store.isRegenerating) }
                model.showPauseAfterFill()
                model.logger.info("\(model.feed.name, privacy: .public) fill done added=\(added.count, privacy: .public) gaps=\(model.store.gaps.count, privacy: .public) regenerating=\(model.store.isRegenerating, privacy: .public)")
                if model.store.isRegenerating {
                    model.scheduleRegeneratingRetry()
                }
                model.showFilledEntries(since: before)
            } catch {
                // 失敗しても、次回接続時に同じ基準位置から再試行する。
                model.arrivalPath.updateCatchUp { $0.fail(error) }
                model.showPauseAfterFill()
                model.handle(error, during: "fill") { _ in }
                // エラー前に取得できたページは、すでにストアへ反映されている。
                if !model.isStopped {
                    model.showFilledEntries(since: before)
                }
                // 再生成中の再試行が失敗した場合、接続維持中は次のトリガーが来ないため、リトライスケジュールを継続する。
                if model.store.isRegenerating {
                    model.scheduleRegeneratingRetry()
                }
            }
        }
    }

    /// 補完によってタイムラインに変更があれば画面へ反映する。
    private func showFilledEntries(since before: [TimelineEntry]) {
        // 待機中に同じ投稿がストリーミングで挿入済みでも、ギャップだけが追加されていることがある。
        guard store.entries != before else { return }
        // 空のホームに最新ページを読み込んだときは、その先に古い投稿が残っている可能性がある。
        showEntries(cause: .background, footer: presenter.footerKeepingOlderLoad(.loaded(reachedEnd: store.reachedEnd)))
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

    /// サーバーがホームを再生成中で結果が揃っていなかったため、一定時間後に補完を再試行する。
    /// 接続が安定していると次の補完トリガーが発生せず、再生成完了後の投稿を取得できないため。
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

    /// ギャップがタップされたときに呼ぶ。失敗して自動読み込み対象外になったギャップも読み込む。ログアウトされて止まっていれば、その行に理由を出す。
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {
        guard !isStopped else {
            presenter.showLoginRequired(forGap: id)
            return
        }
        loadGap(id, from: direction, isAutomatic: false)
    }

    /// 読み込み中でないギャップが表示領域に近づいたときに呼ぶ。スクロールごとに呼ばれることがある。
    /// 発火距離と読み込み方向は`TimelineLoadTrigger.approachingGaps(_:in:scrollDirection:tuning:)`で決める。
    public func approachGap(_ id: String, from direction: TimelineStore.GapDirection) {
        loadGap(id, from: direction, isAutomatic: true)
    }

    /// ギャップを1ページ分読み込む。閲覧側に隣接する要素をアンカーにしてスクロール位置を保つ。
    /// - Parameter isAutomatic: スクロール接近による自動読み込みかどうか。失敗したギャップはタップされるまで自動では読み込まない。
    private func loadGap(_ id: String, from direction: TimelineStore.GapDirection, isAutomatic: Bool) {
        if isAutomatic {
            guard !autoLoadFailedGapIDs.contains(id) else { return }
        } else {
            autoLoadFailedGapIDs.remove(id)
        }
        guard !isStopped, !presenter.isLoadingGap(id), !store.loadingGapIDs.contains(id), let index = store.entries.firstIndex(where: { $0.id == .gap(id) }) else { return }
        let neighborIndex = direction == .fromOlder ? store.entries.index(after: index) : store.entries.index(before: index)
        let anchorID = store.entries.indices.contains(neighborIndex) ? store.entries[neighborIndex].id : nil
        presenter.requestGap(id)
        showGapStates()
        let gapBefore = store.gaps.first { $0.id == id }
        run(isAutomatic ? .display : .action) { model in
            model.logger.info("\(model.feed.name, privacy: .public) loadGap start id=\(id, privacy: .public) direction=\(String(describing: direction), privacy: .public) automatic=\(isAutomatic, privacy: .public)")
            do {
                let added = try await model.presenter.loadRequestedGap(id) { try await model.store.loadGap(id, from: direction) }
                guard !model.isStopped else { return }
                // 再生成中の空レスポンス等でギャップが縮まらなかった場合、再描画後に即座に同じギャップを再読み込みしてしまうため、
                // エラー時と同様にタップされるまで自動では読み込まない。
                if isAutomatic, added?.isEmpty == true, model.store.gaps.contains(where: { $0 == gapBefore }) {
                    model.autoLoadFailedGapIDs.insert(id)
                }
                model.showGapStates()
                guard let added else { return }
                model.presenter.show(model.store.entries, keeping: anchorID, cause: .background)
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

    /// 投稿APIのレスポンスで返った自分の投稿を、ストリーミングの受信を待たずに新着と同じ経路で反映する。
    /// ホーム以外では何もしない（ストリーミングでの受信を待つ）。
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
            arrivalPath.recordArrival(at: now())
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
        // 挿入までに読み込みを終えられるよう、受信直後にアバター画像のプリフェッチを開始する。
        display?.prefetchAvatars(of: store.pending.map(TimelineEntry.status))
    }

    /// 最初の新着を受信してから一定間隔をおいて、溜まった新着をバッチ挿入する。
    /// 挿入前に新着のアバター画像の読み込み完了を上限時間まで待ち、セル表示時点でアバターが描画されているようにする。
    private func scheduleInsertion() {
        let interval = tuning.value(of: TuningCatalog.insertionInterval)
        run(.display) { model in
            try? await model.clock.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { return }
            let wait = Duration.seconds(model.tuning.value(of: TuningCatalog.arrivalAvatarWait))
            await model.display?.waitForAvatars(of: { model.store.pending.map(TimelineEntry.status) }, within: wait)
            guard !Task.isCancelled else { return }
            if model.display?.isUserInteracting == true {
                // ユーザー操作と無関係に画面が動かないよう、スクロール等の操作が落ち着いてから挿入する。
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

    // MARK: - 既読位置

    /// 既読位置は閲覧補助であり、取得できなくてもタイムライン自体は表示できるため、認証失効以外のエラーでは既読位置なしで続行する。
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

    /// 投稿とそれをブーストした投稿を更新し、表示に関わる変更があれば再描画する。お気に入り等の操作結果を反映する。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard !isStopped, store.updateStatus(id, transform) else { return }
        showEntries(cause: .background)
    }

    /// 削除された投稿とそれをブーストした投稿を除外する。ストリーミングの削除イベントを待たずに削除する。
    /// 削除される行は閉じるアニメーションで消す。ストリーミングの削除イベントがRESTのレスポンスより先に届いた場合は、アニメーションなしで消え、ここでは何もしない。
    /// Mastodonは削除イベントをレスポンス後の別ジョブで配信するため、まれな競合として、削除中投稿を記録してイベントを区別する仕組みは持たない。
    public func removeStatus(_ id: Status.ID) {
        guard !isStopped, store.removeStatus(id) else { return }
        showEntries(cause: .userAction)
    }

    /// ミュートしたハッシュタグ付きの投稿とブーストを除外し、以後届いても追加しない。ユーザー操作による結果なので、閉じるアニメーション付きで削除する。
    /// ユーザーのハッシュタグのタイムラインでは、プロフィール画面のタイムラインと同じく除外しない（docs/tabs.md）。
    public func setTag(_ name: String, excluded: Bool) {
        guard !isStopped, !feed.isAccountHashtag else { return }
        guard excluded else {
            store.includeTag(name)
            return
        }
        guard store.excludeTag(name) else { return }
        showEntries(cause: .userAction)
    }

    /// ミュートまたはブロックした相手の投稿とブーストを除外し、以後届いても追加しない。ユーザー操作による結果なので、閉じるアニメーション付きで削除する。
    /// 解除したら再び追加する。除外済みの投稿は、再読み込みするまで復元しない。
    /// ユーザーのハッシュタグのタイムラインはその人の投稿だけを並べるので、プロフィール画面のタイムラインと同じく除外しない（docs/tabs.md）。
    public func setAccount(_ relationship: Relationship) {
        guard !isStopped, !feed.isAccountHashtag else { return }
        guard relationship.hidesStatuses else {
            store.includeAccount(relationship.id)
            return
        }
        guard store.excludeAccount(relationship.id) else { return }
        showEntries(cause: .userAction)
    }

    private func insertPending() {
        guard !isStopped else { return }
        #if DEBUG
        // 保留解除時にreleaseHeldArrivalsから挿入する。
        guard !isHoldingArrivals() else {
            logger.info("\(self.feed.name, privacy: .public) insert pending held")
            return
        }
        #endif
        let before = store.entries
        let added = store.flushPending()
        // 挿入した新着を描画してから、自動追従に戻す。
        defer { endResumeIfSettled() }
        logger.info("\(self.feed.name, privacy: .public) insert pending added=\(added.count, privacy: .public)")
        // フィルターで非表示にする投稿は追加されないが、同一IDの読み取り不可行は削除されるため、エントリー配列の変化で判定する。
        guard store.entries != before else { return }
        // バッチ挿入は行の追加・削除のみで、既存行の内容は変更しない。
        showEntries(cause: .background, keepingRowContentsOf: before)
    }

    /// 自動補完中にギャップを読み込めなかったときも、エントリー一覧と一緒にエラー状態を表示する。
    /// - Parameter cause: 変更の原因。ユーザー操作による結果なら、削除行を閉じるアニメーション付きで消す。
    /// - Parameter base: タイムラインがこの配列から行の追加・削除のみを行っており、既存行の内容を変更していない場合の比較元。
    /// - Parameter footer: 変更に合わせて替わる末尾の状態。
    private func showEntries(cause: TimelineChangeCause, keepingRowContentsOf base: [TimelineEntry]? = nil, footer: TimelineFooterState? = nil) {
        showGapStates()
        presenter.show(store.entries, keeping: resumeAnchorID, cause: cause, keepingRowContentsOf: base, footer: footer)
        updateUnreadCount()
    }

    private func showGapStates() {
        presenter.showGapStates(loading: store.loadingGapIDs, failures: store.gapFailures)
    }

    /// 画面に表示されている行が変わったときに呼ぶ。スクロールの毎フレームで呼ばれるため、既読位置が進んだときだけ未読数を再計算する。
    /// 対象となる行と呼び出しを抑制する条件は`ReadVisibility`で決める。
    /// 読み進め方（スクロール、新着ボタンで先頭へ戻る等）を問わず呼ぶ。進んだ既読位置は、更新が止まって`TuningCatalog.readPositionSaveDelay`が経過し、
    /// かつ一覧を操作中でなければ（`TimelineDisplay.isUserInteracting`）サーバーに保存する。
    public func markRead(_ rows: [TimelineEntry.ID]) {
        let ids = rows.compactMap { if case .status(let id) = $0 { id } else { nil } }
        let readIDToSave = store.readIDToSave
        if store.markRead(ids) {
            updateUnreadCount()
        }
        // サーバーに保存する既読位置は、表示上の既読位置とは別に進む（遅延配信された古い投稿が先頭に挿入され、その下のより新しい投稿を読んだ場合など）。
        if store.readIDToSave != readIDToSave {
            readPosition?.didAdvance()
        }
    }

    /// 既読位置を遅延なく即座に保存し、完了まで待機する。保存中であれば、その保存と後続の進行分の保存が完了するまで待つ。
    /// アプリ終了前など、保存完了を待ってから次へ進みたいときに呼ぶ。ストリーミングは切断せず、保存対象がなければ即座に返る。
    /// 失敗してもエラーを投げず表示にも出さず、次回読み進めたときに再保存する。バックグラウンド移行時は`enterBackground()`が保存する。
    public func saveReadPosition() async {
        await readPosition?.saveAndWait()
    }

    private func updateUnreadCount() {
        presenter.setUnreadCount(store.unreadCount, isLowerBound: store.hasUnloadedUnread)
    }

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        // 停止後に届いた結果や停止に伴うキャンセルは、すでに画面に無関係なため無視する。
        guard !isStopped, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        // 既読位置の保存など、このサーバーで非対応と判明して停止した機能。停止済みであることは記録されており、ユーザーには表示しない。
        guard !(error is FeatureUnavailable) else { return }
        logger.error("\(self.feed.name, privacy: .public) \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

#if DEBUG
// MARK: - 検証用

extension FeedTimelineModel {
    /// デバッグ用の投稿作成などで、読み込み済み投稿やストアの検証用操作を参照する。
    public var debugStore: TimelineStore { store }

    /// ストリーミングで受信したイベントと同じ経路で処理する。
    public func debugReceive(_ event: StreamingEvent) {
        receive(event)
    }

    /// このタイムラインの`TaskScope`内で、ユーザー操作として実行する。
    @discardableResult
    public func debugRun(_ operation: @escaping @MainActor (FeedTimelineModel) async -> Void) -> Task<Void, Never>? {
        run(.action, operation)
    }

    /// デバッグ用操作のエラーを、通常の読み込み失敗と同様にログ記録する。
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

    /// 最新の投稿を`count`件破棄してから再接続し、実データで補完とギャップを発生させる。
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
    /// `session`の構成要素から初期化し、`session`と`session.statuses`に登録する。401は`session`へ通知し、通信回復時の再試行やトークン無効時の停止を`session`から受け取る。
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

extension FeedTimelineModel: TimelineModel {}
