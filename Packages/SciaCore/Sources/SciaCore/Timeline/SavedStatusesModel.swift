import Foundation
import os

/// ブックマークやお気に入りのタイムラインの読み込みを担当し、結果をタイムライン画面（`TimelineDisplay`）へ通知する。仕様はdocs/tabs.mdの「ブックマークとお気に入り」にある。
///
/// ストリームがないため購読せず、タブを開くたび、および開いた状態でフォアグラウンドに復帰したときに最新ページを読み込んで先頭に追加する。
@MainActor
public final class SavedStatusesModel {
    /// 1回に読む件数。APIの上限が40件。
    private static let pageSize = 40

    public let kind: SavedStatusesKind
    /// 結果を通知するタイムライン画面。
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    private let presenter = TimelinePresenter()
    /// このタイムラインに適用するサーバーのフィルター。公式Webクライアントと同様にホーム文脈のフィルターを適用し、「隠す」に一致した投稿も隠さず警告付きで折りたたむ（ユーザー自身が保存した投稿であるため）。
    public let filtering: StatusFiltering
    private let store: SavedStatusesStore
    private let logger = SciaLog.logger(category: "timeline")
    /// このタイムラインで開始したタスクのスコープ。セッションの`TaskScope`の子であり、セッション終了時にも閉じる。
    private let tasks: TaskScope
    private let loads: LoadQueue
    private var isStopped: Bool { tasks.isClosed }
    /// 実行中のタスク数。停止後に処理が走らないことをテストで確認するために使う。
    public var runningTaskCount: Int { tasks.runningCount }
    /// タイムライン全体の状態。失敗状態のままなら、通信回復やpull to refreshで再試行する。
    public var contentState: TimelineContentState { presenter.contentState }
    /// 末尾の読み込み状態。失敗状態のままなら、通信回復で再試行する。
    public var footerState: TimelineFooterState { presenter.footerState }
    private var hasStarted = false
    /// タブを開いて表示中かどうか。表示開始時に最新ページを読み込み、非表示になったときに解除済みの行を削除する。
    private var isShown = false

    public init(kind: SavedStatusesKind, client: MastodonClient, tasks: TaskScope) {
        self.tasks = tasks
        loads = LoadQueue(tasks: tasks)
        let pageSize = Self.pageSize
        store = SavedStatusesStore(kind: kind) { maxID in
            switch kind {
            case .bookmarks: try await client.bookmarks(maxID: maxID, limit: pageSize)
            case .favourites: try await client.favourites(maxID: maxID, limit: pageSize)
            case .quotes(let statusID): try await client.quotes(of: statusID, maxID: maxID, limit: pageSize)
            }
        }
        self.kind = kind
        filtering = StatusFiltering(context: kind.filter.context, myAccountID: client.credential.accountID, hidesMatches: kind.filter.hidesMatches)
    }

    private var name: String { kind.name }

    /// 未開始であれば開始する。開くまで読み込まない（開いたことのないタイムラインのために起動時毎回通信するのを防ぐため）。
    public func startIfNeeded() {
        guard !hasStarted else { return }
        start(purpose: .action)
    }

    /// - Parameter purpose: ユーザーが画面を開いたときや再試行を選択したときは`.action`。通信回復などで再試行するときは`.display`（レート制限中の一時停止時は送信しない）。
    @discardableResult
    private func start(purpose: RequestPurpose) -> Task<Void, Never>? {
        guard !isStopped else { return nil }
        hasStarted = true
        presenter.setContentState(.loading)
        return load(purpose) { model in
            model.logger.info("\(model.name, privacy: .public) loadInitial start")
            do {
                guard try await model.store.loadInitial(), !model.isStopped else { return }
                model.presenter.show(model.store.entries, cause: .background, footer: .loaded(reachedEnd: model.store.reachedEnd))
                model.presenter.setContentState(.loaded)
                model.logger.info("\(model.name, privacy: .public) loadInitial done count=\(model.store.entries.count, privacy: .public)")
            } catch {
                model.handle(error, during: "loadInitial") { model.presenter.setContentState(.failed($0)) }
            }
        }
    }

    #if DEBUG
    /// 開始済みのタイムラインのみ再読み込みする。障害テスト用のデバッグURLで、未表示のタイムラインまで読み込み始めないようにする。
    public func reloadIfStarted() {
        guard hasStarted else { return }
        start(purpose: .action)
    }
    #endif

    /// タブの表示・非表示を通知する。
    /// 表示開始時は、他端末やWebで追加された分を取り込むため最新ページを読み込む。
    /// 非表示になったときは、解除済みだが表示上残していた行のうち、サーバー側で受理されたものを削除する（非表示中の削除なのでアニメーションは付けない）。
    public func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown {
            refreshWhileShown()
        } else if !isStopped, store.pruneUnsaved() {
            logger.info("\(self.name, privacy: .public) pruned unsaved")
            showEntries(cause: .background)
        }
    }

    /// フォアグラウンドに復帰したときに呼ぶ。表示中のままなら、離れていた間に追加された分を取得する。
    public func enterForeground() {
        guard !isStopped else { return }
        if isShown {
            refreshWhileShown()
        }
        retryFailedLoads()
    }

    /// 通信が回復したときやレート制限が解除されたときに呼ぶ。失敗状態の読み込みを即座に再試行する。
    public func recover() {
        guard !isStopped else { return }
        retryFailedLoads()
    }

    private func retryFailedLoads() {
        if case .failed = contentState {
            start(purpose: .display)
        } else if case .failed = footerState {
            loadOlder(purpose: .display)
        }
    }

    /// 読み込みを中断し、以後の結果を破棄する。セッション終了時は、これを呼ばなくても親の`TaskScope`が閉じることで停止する。
    public func stop() {
        tasks.close()
    }

    /// タイムライン全体か末尾の読み込みを頼む。ギャップは、ほかの読み込みと並行に読むので通さない。
    /// - Parameter key: 付けると、同じキーの読み込みが終わるまでは、重ねて頼まない。
    @discardableResult
    private func load(key: String? = nil, _ purpose: RequestPurpose, _ operation: @escaping @MainActor (SavedStatusesModel) async -> Void) -> Task<Void, Never>? {
        loads.add(key: key, purpose) { [weak self] in
            guard let self else { return }
            await operation(self)
        }
    }

    /// タイムラインをpull to refreshしたときに、最新ページを読み込んで先頭の投稿より新しく追加された分を上に挿入する。
    /// 初回読み込みが失敗状態のままなら再試行する。
    public func refresh() async {
        guard !isStopped, hasStarted else { return }
        logger.info("\(self.name, privacy: .public) refresh")
        if case .failed = contentState {
            await start(purpose: .action)?.value
            return
        }
        await load(.action) { await $0.refreshNewest() }?.value
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        // 読み込み実行中ならその結果を待つ。
        guard !store.isLoading else { return }
        if store.isEmpty {
            start(purpose: .action)
        } else {
            loadOlder(purpose: .action)
        }
    }

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。古い投稿を自動で読み込む。
    public func approachEnd() {
        guard !store.isLoading else { return }
        loadOlder(purpose: .display)
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !isStopped, !presenter.isLoadingOlder, store.isLoaded, !store.reachedEnd else { return }
        presenter.requestOlder()
        load(purpose) { model in
            do {
                let added = try await model.presenter.loadRequestedOlder { try await model.store.loadOlder() }
                guard !model.isStopped else { return }
                model.showEntries(cause: .background, footer: .loaded(reachedEnd: model.store.reachedEnd))
                model.logger.info("\(model.name, privacy: .public) loadOlder done added=\(added, privacy: .public) reachedEnd=\(model.store.reachedEnd, privacy: .public)")
            } catch {
                model.handle(error, during: "loadOlder") { model.presenter.setFooterState(.failed($0)) }
            }
        }
    }

    /// 表示開始時とアプリ復帰時に、最新ページを読み込む。前に頼んだ分が終わっていなければ、重ねて頼まない。
    /// 初回読み込みが済んでいなければ、その読み込みに任せる。
    private func refreshWhileShown() {
        guard store.isLoaded else { return }
        load(key: "refreshWhileShown", .display) { await $0.refreshNewest() }
    }

    /// 最新ページを読み込み、ローカルより新しい分を先頭に追加する。失敗しても現在のタイムライン表示は維持し、次回表示時に再読み込みする。
    private func refreshNewest() async {
        do {
            let change = try await store.refreshNewest()
            guard change != .none, !isStopped else { return }
            let footer = TimelineFooterState.loaded(reachedEnd: store.reachedEnd)
            showEntries(cause: .background, footer: change == .replaced ? footer : presenter.footerKeepingOlderLoad(footer))
            logger.info("\(self.name, privacy: .public) refresh done count=\(self.store.entries.count, privacy: .public)")
        } catch {
            handle(error, during: "refresh") { _ in }
        }
    }

    /// 選択したギャップを1ページ分読み込む。選択した方向に隣接する行をアンカーにしてスクロール位置を保つ。
    /// このエンドポイントの仕様上、ギャップ間は上からしか読み込めないため、方向に応じて変えるのは位置維持用のアンカー行のみとする。
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {
        guard !isStopped, !presenter.isLoadingGap(id), let index = store.entries.firstIndex(where: { $0.id == .gap(id) }) else { return }
        let neighborIndex = direction == .fromOlder ? store.entries.index(after: index) : store.entries.index(before: index)
        let anchorID = store.entries.indices.contains(neighborIndex) ? store.entries[neighborIndex].id : nil
        presenter.requestGap(id)
        showGapStates()
        tasks.run(.action) { [weak self] in
            guard let self else { return }
            do {
                let changed = try await presenter.loadRequestedGap(id) { try await self.store.loadGap(id) }
                guard !isStopped else { return }
                showGapStates()
                guard changed != nil else { return }
                presenter.show(store.entries, keeping: anchorID, cause: .background)
                logger.info("\(self.name, privacy: .public) loadGap done count=\(self.store.entries.count, privacy: .public)")
            } catch {
                showGapStates()
                handle(error, during: "loadGap") { _ in }
            }
        }
    }

    private func showGapStates() {
        presenter.showGapStates(loading: store.loadingGapIDs, failures: store.gapFailures)
    }

    /// アプリ内で行った登録・解除の操作がサーバーに受理されたときに呼ぶ。登録した投稿は先頭に追加する。
    /// 解除した投稿は、画面表示中ならやり直せるよう残し、非表示なら即座に削除する（他タブで解除した行を次回表示時に残さないため）。
    public func statusDidSettle(_ action: StatusInteractions.Action, _ status: Status) {
        guard !isStopped, action == kind.action else { return }
        if kind.isSaved(status.displayed) {
            guard store.insertSaved(status) else { return }
            logger.info("\(self.name, privacy: .public) inserted saved status=\(status.displayed.id, privacy: .public)")
            showEntries(cause: .background)
        } else {
            store.markUnsaved(status)
            guard !isShown, store.pruneUnsaved() else { return }
            logger.info("\(self.name, privacy: .public) pruned unsaved while hidden")
            showEntries(cause: .background)
        }
    }

    /// 投稿内容を更新する。ブックマークやお気に入りを解除しても行は残し、サーバーで解除が受理された状態でタイムラインを離れたときに削除する。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard !isStopped, store.updateStatus(id, transform) else { return }
        showEntries(cause: .background)
    }

    /// `quotingID`の投稿による引用が取り消されたときに呼ぶ。引用一覧のタイムラインから、ユーザー操作の結果として閉じるアニメーション付きで除外する。
    /// 未読み込みの投稿であってもIDを記録しておき、取り消し前に開始したページ取得が遅れて届いても表示しない。取り消しは元に戻せないため、ブックマークのように行を残さない。
    public func quoteWasRevoked(by quotingID: Status.ID) {
        guard !isStopped, case .quotes = kind else { return }
        guard store.removeStatus(quotingID) else { return }
        logger.info("\(self.name, privacy: .public) removed revoked quote")
        showEntries(cause: .userAction)
    }

    /// 削除された投稿を除外する。ユーザー操作による結果なので、閉じるアニメーション付きで削除する。
    public func removeStatus(_ id: Status.ID) {
        guard !isStopped, store.removeStatus(id) else { return }
        showEntries(cause: .userAction)
    }

    /// ミュートまたはブロックした相手の投稿を除外し、以後読み込んでも追加しない。ユーザー操作による結果なので、閉じるアニメーション付きで削除する。
    public func setAccount(_ relationship: Relationship) {
        guard !isStopped else { return }
        guard relationship.hidesStatuses else {
            store.includeAccount(relationship.id)
            return
        }
        guard store.excludeAccount(relationship.id) else { return }
        showEntries(cause: .userAction)
    }

    /// 一覧を再描画する。フッターの文言は行の有無で変わるため、あわせて更新する。
    ///
    /// 先頭に追加した際は、最上部にいても新着時のように自動追従せず、表示領域の上端にかかっている行の位置を保つ
    /// （自身が保存した投稿や他端末で保存した投稿は、閲覧中の行をずらしてまで見せるものではないため）。
    /// - Parameter cause: 変更の原因。ユーザー操作による結果なら、削除行を閉じるアニメーション付きで消す。
    /// - Parameter footer: 変更に合わせて替わる末尾の状態。省けば今の状態のままにする。
    private func showEntries(cause: TimelineChangeCause, footer: TimelineFooterState? = nil) {
        showGapStates()
        presenter.show(store.entries, keeping: cause.animatesRemoval ? nil : display?.currentAnchorID(), cause: cause, footer: footer ?? footerState)
    }

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        // 停止後に届いた結果や停止に伴うキャンセルは、すでに画面に無関係なため無視する。
        guard !isStopped, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        logger.error("\(self.name, privacy: .public) \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

extension SavedStatusesModel: SessionList {
    /// `session`の構成要素から初期化し、`session`と`session.statuses`に登録する。401は`session`へ通知し、通信回復時の再試行やトークン無効時の停止を`session`から受け取る。
    public convenience init(kind: SavedStatusesKind, session: AccountSession) {
        self.init(kind: kind, client: session.client, tasks: session.tasks.child())
        session.register(self)
        session.statuses.register(self)
    }
}

extension SavedStatusesModel: SessionStatusList {}
