import Foundation
import os

/// 最新を読んだあとに、並びがどう変わったか。
public enum NewestChange: Equatable, Sendable {
    /// 変わらなかった。
    case none
    /// 手元の行に足した。末尾の続きの位置は変わらない。
    case merged
    /// 読んだページで置き換えた。末尾の続きの位置も、そのページの続きに替わる。
    case replaced
}

/// 先頭のページを読み、末尾に近づいたら続きを読み足す一覧。何を読むかと、並びを画面にどう渡すかを決める。
/// いつ読むか、失敗をどこに出すかは、どの一覧でも`PagedListLoader`が決める。
@MainActor
protocol PagedList: AnyObject {
    /// 並べている行の数。
    var count: Int { get }
    /// これより古いものはない。
    var reachedEnd: Bool { get }
    /// 先頭のページを読み、前の並びと置き換える。読めなければ投げ、前の並びを残す。
    func loadFirstPage() async throws
    /// 新しい分を読む。読めなければ投げ、前の並びを残す。
    func loadNewest() async throws -> NewestChange
    /// 続きを読み、並びの最後に足す。順番を待つ間に続きがなくなっていれば、読まずに戻る。
    func loadOlderPage() async throws
    /// 今の並びを画面に渡す。
    func show(cause: TimelineChangeCause, footer: TimelineFooterState?)
}

extension PagedList {
    /// 新しい分だけを先頭に足せない一覧では、先頭のページを読んで置き換える。
    func loadNewest() async throws -> NewestChange {
        try await loadFirstPage()
        return .replaced
    }
}

/// `PagedList`の読み込みを受け持ち、結果と失敗を画面（`TimelinePresenter`）へ渡す。
@MainActor
final class PagedListLoader {
    weak var list: (any PagedList)?
    let presenter = TimelinePresenter()
    /// 最初のページを読めたか。
    private(set) var hasLoaded = false
    private var hasStarted = false
    /// 応答を待っているか。前の読み込みが終わるのを待っている間は含めない。
    private var isReading = false
    private let name: String
    private let logger: Logger
    private let tasks: TaskScope
    private let loads: LoadQueue

    /// - Parameter name: ログに書く、一覧の名前。
    init(name: String, logger: Logger, tasks: TaskScope) {
        self.name = name
        self.logger = logger
        self.tasks = tasks
        loads = LoadQueue(tasks: tasks)
    }

    /// まだ始めていなければ、最初のページを読む。
    func startIfNeeded() {
        guard !hasStarted else { return }
        start(purpose: .action)
    }

    #if DEBUG
    /// 始めている一覧だけ、再読み込みする。行が並んでいれば、残したまま最新を読む。
    /// 行があるのに最初から読むと、読めなかったときに、行の奥で最初の読み込みに失敗したままになる。使う人の操作ではそうならず、pull to refreshの失敗も出なくなる。
    func reloadIfStarted() {
        guard hasStarted else { return }
        if presenter.isEmpty {
            start(purpose: .action)
        } else {
            load(.action) { await $0.readAndShowNewest(of: $1) }
        }
    }
    #endif

    /// 最初のページを、読み込み中の表示を出して読む。
    /// - Parameter purpose: ユーザーが画面を開いたときや再試行を選択したときは`.action`。通信回復などで再試行するときは`.display`（レート制限中の一時停止時は送信しない）。
    @discardableResult
    func start(purpose: RequestPurpose) -> Task<Void, Never>? {
        guard !tasks.isClosed else { return nil }
        hasStarted = true
        presenter.setContentState(.loading)
        return load(purpose) { await $0.readFirstPage(of: $1) }
    }

    /// pull to refreshしたときに、最新を読む。読み終えたら並べ、そのまま戻る。最初の読み込みに失敗したままなら、それをやり直す。
    /// - Parameter showsLoading: 全体を読み込み中の表示に替えて、最初のページから読むか。省くと、最初の読み込みに失敗したままのときだけ替える。順番を待つ間に前の読み込みで並んだら、その行を残したまま最新を読む。前の読み込みに失敗したら、渡した値によらず替える。
    /// - Returns: 並んでいる行を残したまま読めなかったときの失敗。中央に出した失敗は渡さない。
    func refresh(showsLoading: Bool? = nil) async -> ActionFailure? {
        guard hasStarted else { return nil }
        var change = NewestChange.none
        var failure: ErrorPresentation?
        if !tasks.isClosed {
            logger.info("\(self.name, privacy: .public) refresh")
            if showsLoading ?? (presenter.contentState.failure != nil) {
                presenter.setContentState(.loading)
            }
            let keepsFailure = presenter.contentState.failure != nil
            await loads.run(.action) { [weak self] in
                guard let self, let list else { return }
                (change, failure) = await readNewest(of: list, keepsFailure: keepsFailure)
            } beforeNext: {
                showNewest(change)
            }
        }
        return (failure ?? presenter.refreshFailureAfterLogout).map(ActionFailure.refresh)
    }

    /// 見せ始めたときとアプリに戻ったときに、最新を読む。前に頼んだ分が終わっていなければ、重ねて頼まない。
    /// 最初のページをまだ読めていなければ、その読み込みに任せる。
    func refreshWhileShown(purpose: RequestPurpose) {
        guard hasLoaded else { return }
        let keepsFailure = presenter.contentState.failure != nil
        load(key: "refreshWhileShown", purpose) { await $0.readAndShowNewest(of: $1, keepsFailure: keepsFailure) }
    }

    /// エラー表示の再試行が選択されたときに、失敗した読み込みをやり直す。読んでいる途中なら、その結果に任せる。
    func retry() {
        guard !isReading, let list else { return }
        if list.count == 0 {
            start(purpose: .action)
        } else {
            loadOlder(purpose: .action)
        }
    }

    /// 末尾に近づいたときに、続きを読む。読んでいる途中なら、その結果に任せる。
    func approachEnd() {
        guard !isReading else { return }
        loadOlder(purpose: .display)
    }

    /// 失敗したままの読み込みをやり直す。読めている一覧は読まない。
    /// - Parameter purpose: 使う人がタブを選んだときのように、操作の結果としてやり直すなら`.action`。
    func retryFailedLoads(purpose: RequestPurpose = .display) {
        if presenter.contentState.failure != nil {
            start(purpose: purpose)
        } else if presenter.footerState.failure != nil {
            loadOlder(purpose: purpose)
        }
    }

    /// 最新を読み、失敗したままの読み込みもやり直す。最初のページに失敗したままなら、やり直すだけにする。最新を読むのも最初のページからになるので、両方を頼むと、続けて2回読む。
    func refreshAndRetryFailedLoads(purpose: RequestPurpose) {
        if presenter.contentState.failure == nil {
            refreshWhileShown(purpose: purpose)
        }
        retryFailedLoads(purpose: purpose)
    }

    /// トークンが無効と分かったので止め、読めなかったところに、ログインし直すと読めることを出す。画面を外して止めたあとなら何もしない。
    func stopUntilLogin(as account: RequestAccount) {
        guard !tasks.isClosed else { return }
        tasks.close()
        presenter.showLoginRequired(for: account)
    }

    /// 一覧が、ここを通さずに受け取った先頭のページを、読めたときと同じく画面に渡す。
    func showReceivedPage() {
        guard !tasks.isClosed, let list else { return }
        hasStarted = true
        showFirstPage(of: list)
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !tasks.isClosed, hasLoaded, !presenter.isLoadingOlder, let list, !list.reachedEnd else { return }
        presenter.requestOlder()
        load(purpose) { loader, list in
            do {
                try await loader.presenter.loadRequestedOlder { try await loader.reading(list.loadOlderPage) }
                guard !loader.tasks.isClosed else { return }
                list.show(cause: .background, footer: .loaded(reachedEnd: list.reachedEnd))
                loader.logger.info("\(loader.name, privacy: .public) loadOlder done count=\(list.count, privacy: .public) reachedEnd=\(list.reachedEnd, privacy: .public)")
            } catch {
                loader.handle(error, during: "loadOlder") { loader.presenter.setFooterState(.failed($0)) }
            }
        }
    }

    private func readFirstPage(of list: any PagedList) async {
        logger.info("\(self.name, privacy: .public) loadInitial start")
        do {
            try await reading(list.loadFirstPage)
            guard !tasks.isClosed else { return }
            showFirstPage(of: list)
            logger.info("\(self.name, privacy: .public) loadInitial done count=\(list.count, privacy: .public)")
        } catch {
            handle(error, during: "loadInitial") { presenter.setContentState(.failed($0)) }
        }
    }

    private func showFirstPage(of list: any PagedList) {
        hasLoaded = true
        list.show(cause: .background, footer: .loaded(reachedEnd: list.reachedEnd))
        presenter.setContentState(.loaded)
    }

    private func readAndShowNewest(of list: any PagedList, keepsFailure: Bool = false) async {
        showNewest(await readNewest(of: list, keepsFailure: keepsFailure).change)
    }

    /// 最新を読む。読んだ分は並べずに返す。最初のページから読むときだけ、この中で並べる。失敗しても、前の並びを残す。
    /// - Parameter keepsFailure: 最初のページから読む間、出ている失敗を残すか。頼む前から出ていた失敗だけを残す。
    /// - Returns: `showNewest(_:)`で並べる変化と、前の並びを残したまま読めなかった理由。
    private func readNewest(of list: any PagedList, keepsFailure: Bool = false) async -> (change: NewestChange, failure: ErrorPresentation?) {
        // 最初の読み込みに失敗したままか、全体を読み込み中の表示に替えたままなら、最初のページから読む。
        guard hasLoaded, presenter.contentState == .loaded else {
            // 頼んだあとに出た失敗は、順番を待つ間に終わった前の読み込みのもの。出したまま読むと、もう一度読んでいることが分からない。
            if !keepsFailure, presenter.contentState.failure != nil {
                presenter.setContentState(.loading)
            }
            await readFirstPage(of: list)
            return (.none, nil)
        }
        do {
            return (try await reading(list.loadNewest), nil)
        } catch {
            var failure: ErrorPresentation?
            handle(error, during: "refresh") { failure = $0 }
            return (.none, failure)
        }
    }

    private func showNewest(_ change: NewestChange) {
        guard change != .none, !tasks.isClosed, let list else { return }
        let footer = TimelineFooterState.loaded(reachedEnd: list.reachedEnd)
        list.show(cause: .background, footer: change == .replaced ? footer : presenter.footerKeepingOlderLoad(footer))
        logger.info("\(self.name, privacy: .public) refresh done count=\(list.count, privacy: .public)")
    }

    /// 応答を待っている間だけ、読んでいる途中とみなす。並びを渡す前に外れるので、並びを渡された画面が続きを頼み返せる。
    private func reading<Value>(_ read: () async throws -> Value) async rethrows -> Value {
        isReading = true
        defer { isReading = false }
        return try await read()
    }

    /// - Parameter key: 付けると、同じキーの読み込みが終わるまでは、重ねて頼まない。
    @discardableResult
    private func load(key: String? = nil, _ purpose: RequestPurpose, _ operation: @escaping @MainActor (PagedListLoader, any PagedList) async -> Void) -> Task<Void, Never>? {
        loads.add(key: key, purpose) { [weak self] in
            guard let self, let list else { return }
            await operation(self, list)
        }
    }

    /// 失敗をログに残し、`show`で画面に出す。一覧が自分で行う通信（ギャップの読み込みなど）の失敗にも使う。
    func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        // 停止後に届いた結果や停止に伴うキャンセルは、すでに画面に無関係なため無視する。
        guard !tasks.isClosed, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        logger.error("\(self.name, privacy: .public) \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}
