import Foundation
import os

/// スレッドの読み込みとストリーミングを担当し、ThreadStoreのエントリー一覧をタイムライン画面（`TimelineDisplay`）へ通知する。
///
/// 選択した投稿のみを表示して開き、会話の読み込み後に選択した投稿のスクロール位置を保ったまま、親投稿を上に、返信を下に挿入する。
/// 表示中は、ホームのストリームに届いた投稿から、スレッドへの返信およびスレッド内の投稿の編集・削除を取り込む。
@MainActor
public final class ThreadModel {
    /// 結果を伝えるタイムライン画面。
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    private let presenter = TimelinePresenter()
    /// スレッドに適用するサーバーのフィルター。画面の警告の折りたたみにも同じものを使う。
    public let filtering: StatusFiltering?
    /// 画面遷移の最中なら、遷移完了後に`work`を実行する。遷移の途中で行を追加すると、メインスレッドがブロックされてアニメーションがカクつくため、呼び出し元が画面遷移に合わせて渡す。
    public var afterTransition: (_ work: @escaping @MainActor () -> Void) -> Void = { $0() }
    /// 初回の会話の読み込み結果を反映し終えたときに呼ぶ。展開アニメーションのために空けていた余白を戻すなど、画面側の後処理に使う。
    public var onFirstLoadShown: (() -> Void)?
    private let store: ThreadStore
    private let client: MastodonClient
    private let streamingHub: StreamingHub
    private var streamingSubscription: StreamingHub.Subscription?
    private var isInForeground = true
    /// 会話を一度読み込み終えたかどうか。再読み込み時は、選択した投稿自体も再取得して編集内容を反映する。
    private var hasLoaded = false
    public private(set) var loadTask: Task<Void, Never>?
    /// 会話の読み込み中かどうか。接続時やポーリング時に重複して読み込まないために使う。
    private var isLoading = false
    /// 会話の読み込み状態。フッターに表示する。
    public var footerState: TimelineFooterState { presenter.footerState }
    /// ログアウトされていて読めない理由。トークンが無効と分かっていなければnil。
    private var loginRequired: ErrorPresentation?
    private var hasStarted = false
    private let logger = SciaLog.logger(category: "thread")
    /// この画面で開始したタスクのスコープ（所有者）。セッションの`TaskScope`の子であり、セッション終了時や画面を閉じてこのモデルが破棄されたときに閉じる。
    private let tasks: TaskScope

    /// - Parameter focus: 選択した投稿。ブーストなら、ブーストされた投稿を中心にする。中心の投稿のIDは`focusID`で読む。
    public init(focus: Status, client: MastodonClient, streamingHub: StreamingHub, tasks: TaskScope) {
        self.tasks = tasks
        let filtering = StatusFiltering(context: .thread, myAccountID: client.credential.accountID)
        self.filtering = filtering
        store = ThreadStore(focus: focus.displayed, filtering: filtering)
        self.client = client
        self.streamingHub = streamingHub
        tasks.onClose { [weak self] in
            self?.streamingSubscription?.cancel()
            self?.streamingSubscription = nil
        }
    }

    /// 実行中のタスク数。クローズ後に処理が走らないことをテストで確認するために使う。
    public var runningTaskCount: Int { tasks.runningCount }

    public var focusID: Status.ID { store.focusID }

    /// 画面をプッシュする前に呼ぶ。選択した投稿のみを表示し、会話の読み込みを開始する。
    public func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        presenter.show(store.entries, cause: .background)
        load(purpose: .action)
        startStreaming()
    }

    /// タイムラインをpull to refreshしたときに、会話と選択した投稿を再読み込みする。スレッドは時系列で上に新着が追加される構造ではないため、全体を再取得する。
    public func refresh() async -> ActionFailure? {
        logger.info("thread refresh")
        load(purpose: .action)
        await loadTask?.value
        return nil
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        load(purpose: .action)
    }

    /// 会話はまとめて届くので、読む続きはない。
    public func approachEnd() {}

    /// 会話を読み込む。取得結果は、選択した投稿の位置を保ったまま配置する。
    /// - Parameter purpose: 画面を開いたときやpull to refresh時は`.action`。接続時やポーリング時は`.display`。
    private func load(purpose: RequestPurpose) {
        guard !tasks.isClosed else { return }
        presenter.setFooterState(.loading)
        loadTask?.cancel()
        store.beginLoading()
        isLoading = true
        let reloadsFocus = hasLoaded
        loadTask = tasks.run(purpose) { [weak self] in
            guard let self else { return }
            // キャンセルされた読み込みは、次の読み込みの途中で終了することがあるため、読み込み中フラグを解除しない。
            defer {
                if !Task.isCancelled { isLoading = false }
            }
            do {
                // 再読み込みでは、切断中に発生した選択中の投稿への編集も取り込む（会話APIのレスポンスには選択中の投稿自体が含まれないため）。
                async let focus = reloadsFocus ? client.status(store.focusID) : nil
                let context = try await client.statusContext(store.focusID)
                let updatedFocus = try await focus
                guard !Task.isCancelled else { return }
                store.apply(context, focus: updatedFocus)
                let isFirstLoad = !hasLoaded
                hasLoaded = true
                afterTransition { [weak self] in
                    self?.showLoaded(isFirstLoad: isFirstLoad)
                }
            } catch {
                guard !Task.isCancelled else { return }
                logger.error("thread context failed: \(SciaLog.describe(error), privacy: .public)")
                presenter.setFooterState(.failed(loginRequired ?? ErrorPresentation(error)))
            }
        }
    }

    private func showLoaded(isFirstLoad: Bool) {
        let focus = TimelineEntry.ID.status(store.focusID)
        // 再読み込み時は、現在のスクロール位置を保つ。
        presenter.show(store.entries, keeping: isFirstLoad ? focus : nil, cause: .background, footer: .idle)
        guard isFirstLoad else { return }
        onFirstLoadShown?()
    }

    /// 投稿への操作結果を反映する。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard store.updateStatus(id, transform) else { return }
        presenter.show(store.entries, cause: .background)
    }

    /// 削除された投稿を除外する。ユーザー操作による結果なので、閉じるアニメーション付きで削除する。
    public func removeStatus(_ id: Status.ID) {
        guard store.removeStatus(id) else { return }
        presenter.show(store.entries, cause: .userAction)
    }

    /// 投稿欄から送信した投稿を、ストリーミングの受信を待たずに追加する。スレッドへの返信でなければ何もしない。
    public func receivePosted(_ status: Status) {
        guard store.receive(.update(status)) else { return }
        presenter.show(store.entries, cause: .background)
    }

    // MARK: - ストリーミング

    /// バックグラウンドでは接続が切断されるため、ホームと同様に購読を解除する。
    public func enterBackground() {
        isInForeground = false
        streamingSubscription?.cancel()
        streamingSubscription = nil
    }

    /// フォアグラウンドに復帰したら再購読する。接続完了時に、切断中の返信を再読み込みする。
    public func enterForeground() {
        isInForeground = true
        startStreaming()
    }

    private func startStreaming() {
        guard isInForeground, !tasks.isClosed, streamingSubscription == nil else { return }
        streamingSubscription = streamingHub.subscribe(.user) { [weak self] activity in
            self?.streamingDidChange(activity)
        }
    }

    private func streamingDidChange(_ activity: StreamingHub.Activity) {
        switch activity {
        case .connected, .poll:
            // 読み込み中であればその結果で補完される。初回の読み込みに失敗していれば、ここで再試行する。
            guard !isLoading else { return }
            load(purpose: .display)
        case .event(let event):
            // ユーザー操作によらない変更なので、削除時もアニメーションを付けず、閲覧中の行を動かさない。
            guard store.receive(event) else { return }
            presenter.show(store.entries, cause: .background)
        case .outage:
            break
        }
    }
}

extension ThreadModel: SessionStatusList {}

extension ThreadModel: SessionList {
    /// ストリーミングが再接続したときに再読み込みするので、ここでは何もしない。
    public func recover() {}

    /// 会話は1回で全部読むので、走っている読み込みは止めず、読めたら並べる。読み終えていれば、ログインし直しても続きはないので、末尾を変えない。
    public func stopUntilLogin(as account: RequestAccount) {
        let reason = ErrorPresentation.loginRequired(account)
        loginRequired = reason
        switch footerState {
        case .loading, .failed: presenter.setFooterState(.failed(reason))
        case .idle, .reachedEnd: break
        }
    }
}

extension ThreadModel: TimelineModel {}
