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
    /// - Parameter keepingRows: 先頭のページで置き換える一覧でも、手元の行を残すか。続きを読んでいる途中に頼むとtrueになる。読み終えるまでに、その続きの行まで進んで読んでいることがあるため。
    func loadNewest(keepingRows: Bool) async throws -> NewestChange
    /// 続きを読み、並びの最後に足す。順番を待つ間に続きがなくなっていれば、読まずに戻る。
    func loadOlderPage() async throws
    /// 今の並びを画面に渡す。
    func show(cause: TimelineChangeCause, footer: TimelineFooterState?)
}

extension PagedList {
    /// 続きのない一覧では、先頭のページを読んで置き換える。
    func loadNewest(keepingRows: Bool) async throws -> NewestChange {
        try await loadFirstPage()
        return .replaced
    }
}

/// 新しい分だけを先頭に足せない一覧で、読んだ先頭のページと手元の行をどうつなぐか。
enum HeadPageJoin {
    /// ページの後ろに、手元の行を`start`番目から残す。末尾の続きの位置は変わらない。
    case following(start: Int)
    /// ページで置き換える。ページが手元の行を全部含むか、間が空いていて、一番上を見ている。
    case replacing
    /// 間が空いていて、一番上より下を見ている。手元の行のままにする。
    case keeping

    /// - Parameters:
    ///   - page: 読んだページの行のID。
    ///   - rows: 手元の行のID。
    ///   - isAtTop: 一番上を見ているか。間が空いているときだけ呼ぶ。
    static func of<ID: Hashable>(_ page: [ID], before rows: [ID], isAtTop: () -> Bool) -> Self {
        let page = Set(page)
        guard let last = rows.lastIndex(where: page.contains) else { return isAtTop() ? .replacing : .keeping }
        return last + 1 < rows.count ? .following(start: last + 1) : .replacing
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
    /// 先頭を読む処理のうち、頼んだが、まだ並べ終えていないもの。頼んだ順。
    private var headReads: [HeadRead] = []
    private let name: String
    private let logger: Logger
    private let tasks: TaskScope
    private let loads: LoadQueue

    /// 先頭のページか最新を読む1回分。どちらを読むかは始めるときに、どう並べるかは読み終えたときに、画面の状態から決める。頼んでから並べるまでに、操作やほかの読み込みで状態が替わるため。
    private final class HeadRead {
        enum Outcome {
            case loaded(NewestChange)
            case failed(ErrorPresentation)
        }

        let purpose: RequestPurpose
        /// 見せ始めたときかアプリに戻ったときに、操作によらず頼んだものか。
        let isAutomatic: Bool
        /// 最初のページから読む間、出ている失敗を残すか。頼む前から出ていた失敗だけを残す。
        let keepsFailure: Bool
        /// `PagedList.loadNewest(keepingRows:)`に渡す値。
        let keepsRows: Bool
        var task: Task<Void, Never>?
        /// 読んだ結果。まだ読み終えていないか、取り消されたらnil。
        var outcome: Outcome?
        /// pull to refreshが、この結果を待っているか。待っていれば、待っている側が並べて、そのまま戻る。
        var isAwaitedByRefresh = false
        /// 読めなければ、もう一度読むか。
        var isRepeatedOnFailure = false

        init(purpose: RequestPurpose, isAutomatic: Bool, keepsFailure: Bool, keepsRows: Bool) {
            self.purpose = purpose
            self.isAutomatic = isAutomatic
            self.keepsFailure = keepsFailure
            self.keepsRows = keepsRows
        }
    }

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
            requestHead(purpose: .action, isAutomatic: false)
        }
    }
    #endif

    /// 最初のページを、読み込み中の表示を出して読む。先頭を読んでいる途中なら、表示だけを替え、その結果に任せる。
    /// - Parameter purpose: ユーザーが画面を開いたときや再試行を選択したときは`.action`。通信回復などで再試行するときは`.display`（レート制限中の一時停止時は送信しない）。
    private func start(purpose: RequestPurpose) {
        guard tasks.isAccepting else { return }
        hasStarted = true
        presenter.setContentState(.loading)
        if headReads.isEmpty {
            requestHead(purpose: purpose, isAutomatic: false)
        }
    }

    /// pull to refreshしたときに、最新を読む。読み終えたら並べ、そのまま戻る。最初の読み込みに失敗したままなら、それをやり直す。
    /// - Parameters:
    ///   - showsLoading: 全体を読み込み中の表示に替えて、最初のページから読むか。省くと、最初の読み込みに失敗したままのときだけ替える。順番を待つ間に前の読み込みで並んだら、その行を残したまま最新を読む。前の読み込みに失敗したら、渡した値によらず替える。
    ///   - usesCurrentRead: 先頭を読んでいる途中なら、もう一度は読まずに、その結果を並べるか。全部のページを読み切る一覧で使う。
    /// - Returns: 並んでいる行を残したまま読めなかったときの失敗。中央に出した失敗は渡さない。
    func refresh(showsLoading: Bool? = nil, usesCurrentRead: Bool = false) async -> ActionFailure? {
        guard hasStarted else { return nil }
        guard tasks.isAccepting else { return presenter.refreshFailureAfterLogout.map(ActionFailure.refresh) }
        logger.info("\(self.name, privacy: .public) refresh")
        let read: HeadRead
        var failure: ErrorPresentation?
        if usesCurrentRead, let current = headReads.last, let task = current.task {
            read = current
            read.isAwaitedByRefresh = true
            await task.value
            failure = finish(read)
        } else {
            if showsLoading ?? (presenter.contentState.failure != nil) {
                presenter.setContentState(.loading)
            }
            read = makeHeadRead(purpose: .action, isAutomatic: false)
            headReads.append(read)
            await loads.run(.action) { [weak self] in
                await self?.perform(read)
            } beforeNext: {
                failure = finish(read)
            }
        }
        if case .loaded = read.outcome { return nil }
        return (presenter.refreshFailureAfterLogout ?? failure).map(ActionFailure.refresh)
    }

    /// 見せ始めたときとアプリに戻ったときに、最新を読む。先頭を読んでいる途中なら、その結果に任せる。
    /// 最初のページをまだ読めていなければ、その読み込みに任せる。
    func refreshWhileShown(purpose: RequestPurpose) {
        guard hasLoaded, headReads.isEmpty else { return }
        requestHead(purpose: purpose, isAutomatic: true)
    }

    /// エラー表示の再試行が選択されたときに、失敗した読み込みをやり直す。
    func retry() {
        guard let list else { return }
        guard list.count > 0 else {
            start(purpose: .action)
            return
        }
        guard canLoadOlder else { return }
        // 操作によらず頼んだ最新の応答を待つ間なら、続きを先に読み、最新はそのあとにもう一度読む。並べて待たせると、選択した「再試行」が、頼んでいない読み込みの分だけ遅れる。
        let interrupted = headReads.filter { $0.isAutomatic && !$0.isAwaitedByRefresh }
        for read in interrupted {
            read.task?.cancel()
            headReads.removeAll { $0 === read }
        }
        loadOlder(purpose: .action)
        if let purpose = interrupted.last?.purpose {
            refreshWhileShown(purpose: purpose)
        }
    }

    /// 末尾に近づいたときに、続きを読む。読んでいる途中なら、その結果に任せる。
    func approachEnd() {
        guard !isReading else { return }
        loadOlder(purpose: .display)
    }

    /// 電波が戻ったときとレート制限が明けたときに、失敗したままの読み込みをやり直す。読めている一覧は読まない。
    /// - Parameter onlyTemporary: 待てば直る失敗だけをやり直すか。待っても直らない失敗をやり直すと、失敗の表示が、そのたびに読み込み中と入れ替わる。
    func recover(onlyTemporary: Bool = false) {
        guard let failure = presenter.contentState.failure ?? presenter.footerState.failure, failure.isTemporary || !onlyTemporary else { return }
        if presenter.contentState.failure != nil {
            // 失敗を残したまま先頭を読んでいる途中なら、その結果に任せる。ただし、電波が戻る前に送っているので、戻ったあとに失敗することがある。
            headReads.last?.isRepeatedOnFailure = true
        }
        retryFailedLoads(purpose: .display)
    }

    /// 失敗したままの読み込みをやり直す。読めている一覧は読まない。
    /// - Parameter purpose: 使う人がタブを選んだときのように、操作の結果としてやり直すなら`.action`。
    func retryFailedLoads(purpose: RequestPurpose) {
        if presenter.contentState.failure != nil {
            start(purpose: purpose)
        } else if presenter.footerState.failure != nil {
            loadOlder(purpose: purpose)
        }
    }

    /// 失敗したままの読み込みをやり直し、最新も読む。続きを読めなかったままなら、続きを先に読む。最新を先に読むと、読み込みに失敗した表示が、最新の応答の分だけ長く残る。
    func refreshAndRetryFailedLoads(purpose: RequestPurpose) {
        retryFailedLoads(purpose: purpose)
        refreshWhileShown(purpose: purpose)
    }

    /// トークンが無効と分かったので新しく読むのをやめ、読めなかったところに、ログインし直すと読めることを出す。走っている読み込みは続け、読めたら並べる。画面を外して止めたあとなら何もしない。
    func stopUntilLogin(as account: RequestAccount) {
        guard tasks.isAccepting else { return }
        tasks.stopAccepting()
        presenter.showLoginRequired(for: account)
    }

    /// 一覧が、ここを通さずに受け取った先頭のページを、読めたときと同じく画面に渡す。
    func showReceivedPage() {
        guard !tasks.isClosed, let list else { return }
        hasStarted = true
        showFirstPage(of: list)
    }

    // MARK: - 続き

    private var canLoadOlder: Bool {
        tasks.isAccepting && hasLoaded && !presenter.isLoadingOlder && list?.reachedEnd == false
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard canLoadOlder else { return }
        presenter.requestOlder()
        loads.add(purpose) { [weak self] in
            guard let self, let list else { return }
            do {
                try await presenter.loadRequestedOlder { try await self.reading(list.loadOlderPage) }
                guard !tasks.isClosed else { return }
                list.show(cause: .background, footer: .loaded(reachedEnd: list.reachedEnd))
                logger.info("\(self.name, privacy: .public) loadOlder done count=\(list.count, privacy: .public) reachedEnd=\(list.reachedEnd, privacy: .public)")
            } catch {
                handle(error, during: "loadOlder") { presenter.setFooterState(.failed($0)) }
            }
        }
    }

    // MARK: - 先頭

    private func makeHeadRead(purpose: RequestPurpose, isAutomatic: Bool) -> HeadRead {
        HeadRead(purpose: purpose, isAutomatic: isAutomatic, keepsFailure: presenter.contentState.failure != nil, keepsRows: presenter.isLoadingOlder)
    }

    private func requestHead(purpose: RequestPurpose, isAutomatic: Bool) {
        let read = makeHeadRead(purpose: purpose, isAutomatic: isAutomatic)
        read.task = loads.add(purpose) { [weak self] in
            guard let self else { return }
            await perform(read)
            if !read.isAwaitedByRefresh { finish(read) }
        }
        if read.task != nil { headReads.append(read) }
    }

    /// 先頭を読む。読んだ分は並べない。読めなければ、前の並びを残す。
    private func perform(_ read: HeadRead) async {
        guard let list else { return }
        // 頼んだあとに出た失敗は、順番を待つ間に終わった前の読み込みのもの。出したまま読むと、もう一度読んでいることが分からない。
        if !read.keepsFailure, presenter.contentState.failure != nil {
            presenter.setContentState(.loading)
        }
        // 最初の読み込みに失敗したままか、全体を読み込み中の表示に替えたままなら、最初のページから読む。
        let readsNewest = hasLoaded && presenter.contentState == .loaded
        if !readsNewest { logger.info("\(self.name, privacy: .public) loadInitial start") }
        do {
            read.outcome = .loaded(try await reading {
                if readsNewest { return try await list.loadNewest(keepingRows: read.keepsRows) }
                try await list.loadFirstPage()
                return .replaced
            })
        } catch {
            handle(error, during: readsNewest ? "refresh" : "loadInitial") { read.outcome = .failed($0) }
        }
    }

    /// 先頭を読んだ結果を画面に渡す。
    /// - Returns: 並んでいる行を残したまま読めなかった理由。画面のどこにも出していない。
    @discardableResult
    private func finish(_ read: HeadRead) -> ErrorPresentation? {
        headReads.removeAll { $0 === read }
        read.task = nil
        guard !tasks.isClosed, let list else { return nil }
        let hasRowsShown = hasLoaded && presenter.contentState == .loaded
        switch read.outcome {
        case .loaded(let change) where hasRowsShown:
            showNewest(change, of: list)
        case .loaded:
            showFirstPage(of: list)
        case .failed(let reason) where hasRowsShown:
            return reason
        case .failed where read.isRepeatedOnFailure:
            start(purpose: .display)
        case .failed(let reason):
            presenter.setContentState(.failed(reason))
        case nil:
            break
        }
        return nil
    }

    private func showFirstPage(of list: any PagedList) {
        hasLoaded = true
        list.show(cause: .background, footer: .loaded(reachedEnd: list.reachedEnd))
        presenter.setContentState(.loaded)
        logger.info("\(self.name, privacy: .public) loadInitial done count=\(list.count, privacy: .public)")
    }

    private func showNewest(_ change: NewestChange, of list: any PagedList) {
        guard change != .none else { return }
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

    /// 失敗をログに残し、`show`で画面に出す。一覧が自分で行う通信（ギャップの読み込みなど）の失敗にも使う。
    func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        // 停止後に届いた結果や停止に伴うキャンセルは、すでに画面に無関係なため無視する。
        guard !tasks.isClosed, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        logger.error("\(self.name, privacy: .public) \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}
