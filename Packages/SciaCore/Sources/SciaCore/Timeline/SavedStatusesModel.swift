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
    private let loader: PagedListLoader
    private var presenter: TimelinePresenter { loader.presenter }
    /// このタイムラインに適用するサーバーのフィルター。公式Webクライアントと同様にホーム文脈のフィルターを適用し、「隠す」に一致した投稿も隠さず警告付きで折りたたむ（ユーザー自身が保存した投稿であるため）。
    public let filtering: StatusFiltering?
    private let store: SavedStatusesStore
    private let logger = SciaLog.logger(category: "timeline")
    /// このタイムラインで開始したタスクのスコープ。セッションの`TaskScope`の子であり、セッション終了時にも閉じる。
    private let tasks: TaskScope
    private var isStopped: Bool { tasks.isClosed }
    /// 実行中のタスク数。停止後に処理が走らないことをテストで確認するために使う。
    public var runningTaskCount: Int { tasks.runningCount }
    /// タイムライン全体の状態。失敗状態のままなら、通信回復やpull to refreshで再試行する。
    public var contentState: TimelineContentState { presenter.contentState }
    /// 末尾の読み込み状態。失敗状態のままなら、通信回復で再試行する。
    public var footerState: TimelineFooterState { presenter.footerState }
    /// この一覧のあるタブを選択しているかどうか（`setTabSelected(_:)`）。
    private var isTabSelected = false

    init(kind: SavedStatusesKind, client: MastodonClient, tasks: TaskScope) {
        self.tasks = tasks
        loader = PagedListLoader(name: kind.name, logger: logger, tasks: tasks)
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
        loader.list = self
    }

    private var name: String { kind.name }

    /// 未開始であれば開始する。開くまで読み込まない（開いたことのないタイムラインのために起動時毎回通信するのを防ぐため）。
    public func startIfNeeded() {
        loader.startIfNeeded()
    }

    #if DEBUG
    /// 開始済みのタイムラインのみ再読み込みする。障害テスト用のデバッグURLで、未表示のタイムラインまで読み込み始めないようにする。
    public func reloadIfStarted() {
        loader.reloadIfStarted()
    }
    #endif

    /// この一覧のあるタブを選択しているかどうかが変わったときに呼ぶ。画面に表示されているか（`TimelineModel.setVisible(_:)`）とは違い、
    /// スレッドやビューアを上に重ねても、タブを選択している間はtrueのままにする。閉じて戻る途中の画面で行が消えないようにするため（docs/tabs.md）。
    /// タブを選択したときは、他端末やWebで追加された分を取り込むため最新ページを読み込む。
    /// ほかのタブへ移ったときは、解除済みだが表示上残していた行のうち、サーバー側で受理されたものを削除する（見えない間の削除なのでアニメーションは付けない）。
    public func setTabSelected(_ isSelected: Bool) {
        guard isSelected != isTabSelected else { return }
        isTabSelected = isSelected
        if isSelected {
            loader.refreshWhileShown(purpose: .display)
        } else if !isStopped, store.pruneUnsaved() {
            logger.info("\(self.name, privacy: .public) pruned unsaved")
            showEntries(cause: .background)
        }
    }

    /// フォアグラウンドに復帰したときに呼ぶ。表示中のままなら、離れていた間に追加された分を取得する。
    public func enterForeground() {
        guard !isStopped else { return }
        if isTabSelected {
            loader.refreshAndRetryFailedLoads(purpose: .display)
        } else {
            loader.retryFailedLoads(purpose: .display)
        }
    }

    /// 通信が回復したときやレート制限が解除されたときに呼ぶ。失敗状態の読み込みを即座に再試行する。
    public func recover() {
        loader.recover()
    }

    /// 読み込みを中断し、以後の結果を破棄する。セッション終了時は、これを呼ばなくても親の`TaskScope`が閉じることで停止する。
    public func stop() {
        tasks.close()
    }

    /// トークンが無効と分かったときに、セッションが呼ぶ。`stop()`で画面を外したあとなら何もしない。
    public func stopUntilLogin(as account: RequestAccount) {
        loader.stopUntilLogin(as: account)
    }

    /// タイムラインをpull to refreshしたときに、最新ページを読み込んで先頭の投稿より新しく追加された分を上に挿入する。
    /// 初回読み込みが失敗状態のままなら再試行する。
    public func refresh() async -> ActionFailure? {
        await loader.refresh()
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        loader.retry()
    }

    /// 末尾に近づいたときに呼ぶ（しきい値は`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。古い投稿を自動で読み込む。
    public func approachEnd() {
        loader.approachEnd()
    }

    /// 選択したギャップを1ページ分読み込む。選択した方向に隣接する行をアンカーにしてスクロール位置を保つ。
    /// このエンドポイントの仕様上、ギャップ間は上からしか読み込めないため、方向に応じて変えるのは位置維持用のアンカー行のみとする。
    /// ログアウトされて止まっていれば、その行に理由を出す。
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {
        guard tasks.isAccepting else {
            presenter.showLoginRequired(forGap: id)
            return
        }
        guard !presenter.isLoadingGap(id), let index = store.entries.firstIndex(where: { $0.id == .gap(id) }) else { return }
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
                loader.handle(error, during: "loadGap") { _ in }
            }
        }
    }

    private func showGapStates() {
        presenter.showGapStates(loading: store.loadingGapIDs, failures: store.gapFailures)
    }

    /// アプリ内で行った登録・解除の操作がサーバーに受理されたときに呼ぶ。登録した投稿は先頭に追加する。
    /// 解除した投稿は、この一覧のあるタブを選択していればやり直せるよう残し、ほかのタブにいれば即座に削除する（他タブで解除した行を次回表示時に残さないため）。
    public func statusDidSettle(_ action: StatusInteractions.Action, _ status: Status) {
        guard !isStopped, action == kind.action else { return }
        if kind.isSaved(status.displayed) {
            guard store.insertSaved(status) else { return }
            logger.info("\(self.name, privacy: .public) inserted saved status=\(status.displayed.id, privacy: .public)")
            showEntries(cause: .background)
        } else {
            store.markUnsaved(status)
            guard !isTabSelected, store.pruneUnsaved() else { return }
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

    /// 一覧を再描画する。フッターの文言は行の有無で変わるため、末尾の状態は今のままでももう一度渡す。
    /// - Parameter cause: 変更の原因。ユーザー操作による結果なら、削除行を閉じるアニメーション付きで消す。
    private func showEntries(cause: TimelineChangeCause) {
        show(cause: cause, footer: footerState)
    }
}

extension SavedStatusesModel: PagedList {
    var count: Int { store.entries.count }

    var reachedEnd: Bool { store.reachedEnd }

    func loadFirstPage() async throws {
        try await store.loadInitial()
    }

    /// 新しい分だけを先頭に足すので、いつも手元の行を残す。
    func loadNewest(keepingRows _: Bool) async throws -> NewestChange {
        try await store.refreshNewest()
    }

    func loadOlderPage() async throws {
        try await store.loadOlder()
    }

    /// 先頭に追加した際は、最上部にいても新着時のように自動追従せず、表示領域の上端にかかっている行の位置を保つ
    /// （自身が保存した投稿や他端末で保存した投稿は、閲覧中の行をずらしてまで見せるものではないため）。
    func show(cause: TimelineChangeCause, footer: TimelineFooterState?) {
        showGapStates()
        presenter.show(store.entries, keeping: cause.animatesRemoval ? nil : display?.currentAnchorID(), cause: cause, footer: footer)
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

extension SavedStatusesModel: TimelineModel {}
