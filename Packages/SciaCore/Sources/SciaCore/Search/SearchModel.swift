import Foundation
import os

/// 確定した語で探し、結果を並べる画面（`TimelineDisplay`）へ伝える。決まりはdocs/search.mdにある。
///
/// 3つの種類を並行に読み、届いたものから見せる。ストリームも既読位置もない。
/// 3つを並べる検索の画面は`SearchScreenModel`で作る。UIがこのモデルを作るのは、「すべて見る」で開く1つの種類だけのリストのとき。
@MainActor
public final class SearchModel {
    /// 何を並べるか。
    public enum Scope: Hashable, Sendable {
        /// 3つの種類を、ユーザー、ハッシュタグ、投稿の順に見出しを付けて並べる。
        case all
        /// 1つの種類だけを、見出しなしで並べ、スクロールで続きを読む。「すべて見る」で開く画面。
        case only(SearchCategory)
    }

    /// URLやハンドルが1つに決まったもの。結果のリストの上に開く。
    public enum Found: Equatable, Sendable {
        case status(Status)
        case account(Account)
    }

    /// 3つの種類を並べるときに、ユーザーとハッシュタグを出す件数。これより多ければ「すべて見る」を出す。
    public static let previewCount = 5
    /// 投稿を1回に読む件数。
    private static let statusPageSize = 20
    /// 1つの種類だけの画面で、ユーザーとハッシュタグを1回に読む件数。APIの上限が40件。
    private static let listPageSize = 40

    public let input: SearchInput
    public let scope: Scope
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    private let presenter = TimelinePresenter()
    /// URLやハンドルが1つに決まったときに呼ぶ。確定したときと再試行を選択したときだけ呼び、pull to refreshしたときと、失敗したあとに自動で読んだときは呼ばない。
    var onFound: ((Found) -> Void)?
    private let handles: HandleMatcher
    private let client: MastodonClient
    private let pagers: [SearchCategory: SearchPager]
    private var states: [SearchCategory: SectionState] = [:]
    private var hasStarted = false
    /// 確定してから、最初の結果がそろうまでの間か。この間に届いた結果は、確定した操作の結果として動きで見せる。確定から間をおかずに届くため、動かさずに入れると、確定の動きの途中で行が跳ねて見えるため。
    private var isSettlingSubmission: Bool {
        get { presenter.isTransitioning }
        set { presenter.isTransitioning = newValue }
    }
    /// 打っている途中の候補から引き継いだ行。その種類の結果が届くまで、見出しの下に出す。確定した直後にリストが空にならず、同じ行がその場に残るようにするため。
    private var carried: [SearchCategory: [TimelineEntry]] = [:]
    private let logger = SciaLog.logger(category: "search")
    /// この検索が始めた処理の所有者。セッションの所有者の子で、セッションを閉じたときと、画面を閉じたときに閉じる。
    private let tasks: TaskScope
    /// 種類ごとの読み込み。種類どうしは並行に読む。
    private let loads: [SearchCategory: LoadQueue]
    /// URLを1回の問い合わせで読み込ませる読み込み。
    private let urlLoads: LoadQueue
    /// 見出しの下に読めなかったことを出している種類の、自動の再読み込み。1つずつ読む。
    private let recoveries: LoadQueue
    private var isStopped: Bool { tasks.isClosed }
    /// 走り終えていない処理の数。止めたあとに何も起きないことを、テストが確かめるのに使う。
    var runningTaskCount: Int { tasks.runningCount }

    private enum SectionState: Equatable {
        case loading
        case loaded
        case failed(ErrorPresentation)

        /// 読めなかったなら、その理由。
        var failure: ErrorPresentation? {
            if case .failed(let presentation) = self { presentation } else { nil }
        }
    }

    /// 1つの種類だけを並べる。`session`の部品で作り、`session`に登録する。電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から、
    /// 削除、編集、ミュート、ブロックなどの変化を`session.statuses`から受け取る。
    public convenience init(input: SearchInput, category: SearchCategory, session: AccountSession) {
        self.init(input: input, scope: .only(category), handles: session.handles, client: session.client, tasks: session.tasks)
        register(in: session)
    }

    /// 3つの種類を並べ、`session`に登録する。
    /// - Parameters:
    ///   - carriedAccounts: 候補に並んでいるユーザー。ユーザーの結果が届くまで残す。
    ///   - carriedHashtags: 候補に並んでいるハッシュタグ。ハッシュタグの結果が届くまで残す。
    ///   - tasks: この検索が始める処理の、親の所有者。
    convenience init(input: SearchInput, carriedAccounts: [Account], carriedHashtags: [Hashtag], session: AccountSession, tasks: TaskScope) {
        self.init(input: input, scope: .all, carriedAccounts: carriedAccounts, carriedHashtags: carriedHashtags, handles: session.handles, client: session.client, tasks: tasks)
        register(in: session)
    }

    private func register(in session: AccountSession) {
        session.register(self)
        session.statuses.register(self)
    }

    /// - Parameters:
    ///   - handles: ハンドルを確定したときに、結果からその人を見分ける比べ方。
    ///   - tasks: この検索が始める処理の、親の所有者。
    init(input: SearchInput, scope: Scope = .all, carriedAccounts: [Account] = [], carriedHashtags: [Hashtag] = [], handles: HandleMatcher, client: MastodonClient, tasks: TaskScope) {
        self.input = input
        self.scope = scope
        self.handles = handles
        self.client = client
        let tasks = tasks.child()
        self.tasks = tasks
        loads = Dictionary(uniqueKeysWithValues: Self.categories(of: scope).map { ($0, LoadQueue(tasks: tasks)) })
        urlLoads = LoadQueue(tasks: tasks)
        recoveries = LoadQueue(tasks: tasks)
        let query = input.query
        var pagers: [SearchCategory: SearchPager] = [:]
        for category in Self.categories(of: scope) {
            let pageSize = switch (scope, category) {
            case (_, .statuses): Self.statusPageSize
            // 「すべて見る」を出すかを決めるため、出す件数より1件多く読む。
            case (.all, _): Self.previewCount + 1
            case (.only, _): Self.listPageSize
            }
            // 知らない相手のサーバーのユーザーも探す。ハッシュタグと投稿では意味がないため、送らない。
            let resolve = category == .accounts
            pagers[category] = SearchPager(category: category, pageSize: pageSize) { offset, limit in
                try await client.search(query, category: category, resolve: resolve, limit: limit, offset: offset)
            }
        }
        self.pagers = pagers
        if scope == .all {
            carried[.accounts] = carriedAccounts.prefix(Self.previewCount).map(TimelineEntry.account)
            carried[.hashtags] = carriedHashtags.prefix(Self.previewCount).map { .search(.hashtag($0)) }
        }
    }

    private static func categories(of scope: Scope) -> [SearchCategory] {
        switch scope {
        case .all: SearchCategory.allCases
        case .only(let category): [category]
        }
    }

    private var categories: [SearchCategory] { Self.categories(of: scope) }

    /// まだ始めていなければ、探し始める。画面に並んでいた候補を最初の結果に置き換えるまでを、確定した操作の結果として動きで見せ、結果は一番上から見せる。
    public func startIfNeeded() {
        guard tasks.isAccepting, !hasStarted else { return }
        hasStarted = true
        isSettlingSubmission = true
        presenter.setContentState(.loading)
        load(fromTop: true, purpose: .action)
    }

    /// 結果のリストでpull to refreshしたときに、同じ語でもう一度探す。読めるまでは、前の結果を残す。
    public func refresh() async -> ActionFailure? {
        let refresh = Refresh(unread: Set(categories))
        if tasks.isAccepting {
            logger.info("refresh")
            for task in load(refresh, purpose: .action) {
                await task.value
            }
        }
        guard !refresh.unread.isEmpty else { return nil }
        return (presenter.refreshFailureAfterLogout ?? refresh.failure).map(ActionFailure.refresh)
    }

    /// pull to refreshの1回分。
    private final class Refresh {
        /// まだ読めていない種類。
        var unread: Set<SearchCategory>
        /// 前の結果を残したまま読めなかった理由。
        var failure: ErrorPresentation?

        init(unread: Set<SearchCategory>) {
            self.unread = unread
        }
    }

    /// 読めなかった種類を再読み込みする。失敗の行を選択したときに、その種類を渡して呼ぶ。
    /// - Parameter category: 再読み込みする種類。nilなら、最初の読み込みに失敗した種類をすべて再読み込みし、1つもなければ、読めなかった続きを読む。
    public func retry(_ category: SearchCategory?) {
        guard !retryInitial(category.map { [$0] } ?? categories, purpose: .action) else { return }
        loadNext(purpose: .action)
    }

    public func retry() {
        retry(nil)
    }

    /// 最初の読み込みに失敗した種類を再読み込みする。
    /// - Returns: 再読み込みする種類があったか。
    @discardableResult
    private func retryInitial(_ candidates: [SearchCategory], purpose: RequestPurpose) -> Bool {
        guard tasks.isAccepting else { return true }
        let failed = candidates.filter { states[$0]?.failure != nil }
        guard !failed.isEmpty else { return false }
        // URLは1回の問い合わせで読み込ませるため、失敗したら同じ問い合わせをやり直す。種類ごとの検索では、投稿のURLを読み込まないため。
        if isResolvingURL {
            load(purpose: purpose)
            return true
        }
        for category in failed {
            // 自動で再読み込みしている途中か、順番を待っていれば、止めて始め直す。自動で読んだ結果は、上に入ると見えないことがあるため。
            tasks.cancel(key: Self.recoveryKey(for: category))
            states[category] = .loading
            loadInitial(category, purpose: purpose)
        }
        render(arrivedFor: purpose, cause: .background)
        return true
    }

    /// 末尾が近づいたときに呼ぶ（どこまで近づいたらかは`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。続きを読む。
    public func approachEnd() {
        loadNext(purpose: .display)
    }

    /// 読み込みを打ち切り、以後の結果を捨てる。
    public func stop() {
        tasks.close()
    }

    /// 通信が戻ったときやレート制限が明けたときに、読めなかった種類と続きのうち、待てば直る失敗のものを読む。
    public func recover() {
        guard tasks.isAccepting else { return }
        let recovering = categories.filter { states[$0]?.failure?.isTemporary == true }
        recoverFailureRows(of: recovering.filter { showsFailureRow(for: $0) })
        retryInitial(recovering.filter { !showsFailureRow(for: $0) }, purpose: .display)
        guard let category = pagedCategory, nextFailures[category]?.isTemporary == true else { return }
        loadNext(purpose: .display)
    }

    /// 見出しの下に読めなかったことを出している種類を、その行を残したまま自動で再読み込みし、届いた結果と1回で入れ替える。
    /// 先に行を外すと、位置を保てずに最上部まで戻り、最上部で結果が届いたことになって、読んでいる投稿が下へ動くため。
    /// 下の種類から順に入れ替える。上の種類の結果が先に入ると、その行が見えている下に、あとから下の種類の結果が入り、読んでいる投稿を押し下げるため。
    private func recoverFailureRows(of categories: [SearchCategory]) {
        for category in categories.reversed() {
            load(in: recoveries, key: Self.recoveryKey(for: category), .display) { model in
                // 順番を待つ間に、pull to refreshで読めていれば、読まない。
                guard model.showsFailureRow(for: category), let load = model.loadInitial(category, purpose: .display) else { return }
                await withTaskCancellationHandler {
                    await load.value
                } onCancel: {
                    load.cancel()
                }
            }
        }
    }

    private static func recoveryKey(for category: SearchCategory) -> String {
        "recover-\(category.rawValue)"
    }

    /// トークンが無効と分かったときに、セッションが呼ぶ。新しく読むのをやめる。走っている読み込みは続け、届いた種類から結果に替える。`stop()`で画面を外したあとなら何もしない。
    public func stopUntilLogin(as account: RequestAccount) {
        guard tasks.isAccepting else { return }
        tasks.stopAccepting()
        for category in categories where states[category] != .loaded {
            states[category] = .failed(.loginRequired(account))
        }
        render(cause: .background)
        presenter.showLoginRequired(for: account)
    }

    /// URLなら、まとめて1回で読み込ませる。ほかは種類ごとに並行に読む。始めた処理を返す。
    /// - Parameters:
    ///   - refresh: pull to refreshなら、その1回分。前の結果を残したまま読む。
    ///   - fromTop: 確定した直後なので、読み込み中の並びを一番上から見せる。
    @discardableResult
    private func load(_ refresh: Refresh? = nil, fromTop: Bool = false, purpose: RequestPurpose) -> [Task<Void, Never>] {
        if refresh == nil {
            for category in categories {
                states[category] = .loading
            }
            render(arrivedFor: purpose, fromTop: fromTop, cause: .background)
        }
        if isResolvingURL {
            let task = load(in: urlLoads, purpose) { model in
                do {
                    let results = try await model.client.search(model.input.query, category: nil, resolve: true, limit: Self.previewCount)
                    guard !model.isStopped else { return }
                    for category in model.categories {
                        model.pagers[category]?.adopt(results)
                        model.states[category] = .loaded
                        model.nextFailures[category] = nil
                    }
                    refresh?.unread = []
                    model.render(arrivedFor: purpose, cause: .background)
                    model.logger.info("resolve url done accounts=\(results.accounts.count, privacy: .public) statuses=\(results.statuses.count, privacy: .public)")
                    if refresh == nil, purpose == .action {
                        model.reportFound(in: results)
                    }
                } catch {
                    model.handle(error, during: "resolve url") { presentation in
                        for category in model.categories {
                            model.show(presentation, in: category, during: refresh)
                        }
                    }
                    model.render(cause: .background)
                }
            }
            return task.map { [$0] } ?? []
        }
        return categories.compactMap { loadInitial($0, during: refresh, purpose: purpose) }
    }

    /// 読めなかったことを、その種類の場所に出す。読めている結果があれば残し、pull to refreshなら、理由をした側へ渡す。
    /// pull to refreshのほかは読めていない種類だけを読むので、失敗したときに読めていれば、待つ間にほかの読み込みで読めたもの。
    /// ログアウトされて止まったあとに届いた失敗では、出している理由を替えない。替えると、選択しても何も起きない「再試行」が出る。
    private func show(_ failure: ErrorPresentation, in category: SearchCategory, during refresh: Refresh?) {
        guard tasks.isAccepting else { return }
        if states[category] == .loaded {
            refresh?.failure = failure
        } else {
            states[category] = .failed(failure)
        }
    }

    @discardableResult
    private func loadInitial(_ category: SearchCategory, during refresh: Refresh? = nil, purpose: RequestPurpose) -> Task<Void, Never>? {
        guard let pager = pagers[category], let queue = loads[category] else { return nil }
        return load(in: queue, purpose) { model in
            do {
                guard try await pager.loadInitial(), !Task.isCancelled else { return }
                model.states[category] = .loaded
                refresh?.unread.remove(category)
                // 先頭から再読み込みしたので、前の続きの読み込みの失敗はもう関係しない。
                model.nextFailures[category] = nil
                model.render(arrivedFor: purpose, cause: .background)
                model.logger.info("loadInitial done category=\(category.rawValue, privacy: .public) count=\(pager.count, privacy: .public)")
                if refresh == nil, purpose == .action, category == .accounts {
                    model.reportWrittenPerson(in: pager.accounts)
                }
            } catch {
                model.handle(error, during: "loadInitial \(category.rawValue)") { model.show($0, in: category, during: refresh) }
                model.render(arrivedFor: purpose, cause: .background)
            }
        }
    }

    /// URLを1回の問い合わせで読み込ませる。
    private var isResolvingURL: Bool {
        if case .url = input, scope == .all { true } else { false }
    }

    /// 続きを読む種類。3つを並べるときは投稿だけ、1つだけの画面ではその種類。URLを読み込ませたときは、続きを読まない。
    private var pagedCategory: SearchCategory? {
        switch scope {
        case .all: isResolvingURL ? nil : .statuses
        case .only(let category): category
        }
    }

    private func loadNext(purpose: RequestPurpose) {
        guard tasks.isAccepting, let category = pagedCategory, let pager = pagers[category], let queue = loads[category], states[category] == .loaded,
              !presenter.isLoadingOlder, !pager.isLoading, !pager.reachedEnd else { return }
        nextFailures[category] = nil
        presenter.requestOlder()
        if presenter.isEmpty { showStates() }
        load(in: queue, purpose) { model in
            do {
                // 順番を待つ間に先頭から再読み込みして続きがなくなっていれば、読まずに0件になる。末尾は読んだときと同じく替える。
                let added = try await model.presenter.loadRequestedOlder { try await pager.loadNext() } ?? 0
                guard !model.isStopped else { return }
                model.render(cause: .background)
                model.logger.info("loadNext done category=\(category.rawValue, privacy: .public) added=\(added, privacy: .public) reachedEnd=\(pager.reachedEnd, privacy: .public)")
            } catch {
                model.handle(error, during: "loadNext \(category.rawValue)") { model.nextFailures[category] = $0 }
                model.render(cause: .background)
            }
        }
    }

    /// 続きの読み込みに失敗した種類と、その失敗。フッターに出す。
    private var nextFailures: [SearchCategory: ErrorPresentation] = [:]

    /// ハンドルを確定したとき、結果にそのハンドルの人がいれば知らせる。読めている名前だけで全員を比べ、いなければ、サーバーのドメインを読んでから比べ直す。
    private func reportWrittenPerson(in accounts: [Account]) {
        guard case .handle(let written) = input else { return }
        if let account = accounts.first(where: { handles.matchesByKnownNames($0.acct, written) }) {
            onFound?(.account(account))
            return
        }
        guard accounts.contains(where: { handles.needsDomain($0.acct, written) }) else { return }
        // ユーザーの読み込みの順番の中で待つと、ドメインの応答が届くまで、pull to refreshが始まらない。
        tasks.run(.action) { [weak self, handles] in
            for account in accounts {
                // ドメインを読めず、書かれた人か確かめられなければ知らせない。結果には並ぶので、そこから開ける。
                guard let isWritten = try? await handles.matches(account.acct, written) else { return }
                guard isWritten else { continue }
                // ドメインを読む間に止めることがある。
                guard let self, !isStopped else { return }
                onFound?(.account(account))
                return
            }
        }
    }

    /// URLを読み込ませた結果が、投稿かユーザーの1つに決まれば知らせる。
    private func reportFound(in results: SearchResults) {
        guard results.statuses.count + results.accounts.count == 1, results.unreadableStatuses.isEmpty else { return }
        if let status = results.statuses.first {
            onFound?(.status(status))
        } else if let account = results.accounts.first {
            onFound?(.account(account))
        }
    }

    /// 投稿の中身を変える。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        guard !isStopped, pagers[.statuses]?.updateStatus(id, transform) == true else { return }
        render(cause: .background)
    }

    /// 削除した投稿を除く。使う人の操作の結果なので、閉じる動きで消す。
    public func removeStatus(_ id: Status.ID) {
        guard !isStopped, pagers[.statuses]?.removeStatuses(where: { $0.id == .status(id) || $0.id == .unreadable(id) }) == true else { return }
        render(cause: .userAction)
    }

    /// ミュートかブロックした相手の投稿を除く。使う人の操作の結果なので、閉じる動きで消す。解除しても戻さない。再読み込みすれば、サーバーが除いた結果に戻る。
    public func setAccount(_ relationship: Relationship) {
        let id = relationship.id
        guard !isStopped, relationship.hidesStatuses, pagers[.statuses]?.removeStatuses(where: { entry in
            guard case .status(let status) = entry else { return false }
            return status.account.id == id || status.reblog?.account.id == id
        }) == true else { return }
        render(cause: .userAction)
    }

    /// 今の状態から並びと、リスト全体とフッターの状態を作って伝える。
    /// - Parameter purpose: 種類の結果が届いたときと、使う人の操作で再読み込みする種類の失敗の行を外すときに、読む目的を渡す。使う人の操作で読んだ結果は、ほかの種類の上に入っても見えるよう、スクロール位置をそのまま保って並べる。
    ///   自動で読んだ結果は、ほかの一覧の新着と同じく、最上部にいるときだけ上に入った分を見せ、いなければ読んでいる行を動かさない。
    /// - Parameter fromTop: 確定した直後の並びなので、一番上から見せる。候補をスクロールしていても、結果が途中から見えないようにするため。
    private func render(arrivedFor purpose: RequestPurpose? = nil, fromTop: Bool = false, cause: TimelineChangeCause) {
        var entries: [TimelineEntry] = []
        for category in categories {
            guard let pager = pagers[category] else { continue }
            switch states[category] {
            case .failed(let presentation):
                if showsFailureRow(for: category) {
                    entries += [.search(.heading(category)), .search(.failed(category, presentation))]
                }
            case .loaded:
                entries += rows(of: pager)
            case .loading, nil:
                if let rows = carried[category], !rows.isEmpty {
                    entries += [.search(.heading(category))] + rows
                }
                continue
            }
            // 結果が届くか失敗したら、引き継いだ行はもう出さない。
            carried[category] = nil
        }
        if cause.animatesRemoval {
            presenter.show(entries, cause: .userAction)
        } else if isSettlingSubmission {
            presenter.transition(to: entries, fromTop: fromTop)
            if !categories.contains(where: { states[$0] == .loading || states[$0] == nil }) {
                isSettlingSubmission = false
            }
        } else if let purpose {
            presenter.show(entries, keepsOffset: purpose == .action, cause: .background)
        } else {
            presenter.show(entries, keeping: display?.currentAnchorID(), cause: .background)
        }
        showStates()
    }

    /// リスト全体とフッターの状態を伝える。行がない間は、読み込み中も、読めなかったことも、見つからなかったことも、リストの全面に出す。フッターにも出すと、同じことが2つ並ぶ。
    private func showStates() {
        presenter.setContentState(contentState)
        presenter.setFooterState(presenter.isEmpty ? .idle : footerState)
    }

    /// 読めなかったことを、見出しの下の行に出すか。投稿を読めなかったことは末尾に出す。
    private func showsFailureRow(for category: SearchCategory) -> Bool {
        scope == .all && category != .statuses && states[category]?.failure != nil && !failsAsWhole
    }

    /// 失敗を種類ごとに出さず、リスト全体の失敗にするか。URLは1回の問い合わせなのでまとめる。ログアウトされていて1つも読めていなければ、どの種類も同じ理由になるのでまとめる。
    private var failsAsWhole: Bool {
        isResolvingURL || categories.allSatisfy { states[$0]?.failure?.loggedOutAccount != nil }
    }

    private func rows(of pager: SearchPager) -> [TimelineEntry] {
        guard pager.count > 0 else { return [] }
        switch scope {
        case .only:
            return items(of: pager, limit: nil)
        case .all:
            let limit = pager.category == .statuses ? nil : Self.previewCount
            let more: [TimelineEntry] = limit.map { pager.count > $0 } == true ? [.search(.showAll(pager.category))] : []
            return [.search(.heading(pager.category))] + items(of: pager, limit: limit) + more
        }
    }

    private func items(of pager: SearchPager, limit: Int?) -> [TimelineEntry] {
        let limit = limit ?? .max
        return switch pager.category {
        case .accounts: pager.accounts.prefix(limit).map(TimelineEntry.account)
        case .hashtags: pager.hashtags.prefix(limit).map { .search(.hashtag($0)) }
        case .statuses: Array(pager.statuses.prefix(limit))
        }
    }

    /// 行がなければ、読んでいる途中なら読み込み中、読めなかった種類があれば失敗、ほかは見つからなかったことを出す。続きを読む間に、並んでいた投稿を全部消したときも同じ。
    private var contentState: TimelineContentState {
        guard presenter.isEmpty else { return .loaded }
        if presenter.isLoadingOlder || categories.contains(where: { states[$0] == .loading || states[$0] == nil }) {
            return .loading
        }
        for category in categories {
            if let failure = states[category]?.failure ?? nextFailures[category] {
                return .failed(failure)
            }
        }
        return .loaded
    }

    private var footerState: TimelineFooterState {
        // 続きを読む種類がないとき（URLを読み込ませたとき）は、読み終えるまで終わりを出さない。行がなければ、終わりの文に見つからなかったことを出すため。
        guard let category = pagedCategory, let pager = pagers[category] else {
            return categories.contains { states[$0] == .loading || states[$0] == nil } ? .idle : .reachedEnd
        }
        if let failure = nextFailures[category] {
            return .failed(failure)
        }
        switch states[category] {
        case .loading, nil:
            // 3つを並べるときは、ほかの種類が先に届いても、投稿を読んでいることを末尾に出す。
            return .loading
        case .failed(let presentation):
            return scope == .all && !failsAsWhole ? .failed(presentation) : .reachedEnd
        case .loaded:
            return presenter.isLoadingOlder || pager.isLoading ? .loading : .loaded(reachedEnd: pager.reachedEnd)
        }
    }

    @discardableResult
    private func load(in queue: LoadQueue, key: String? = nil, _ purpose: RequestPurpose, _ operation: @escaping @MainActor (SearchModel) async -> Void) -> Task<Void, Never>? {
        queue.add(key: key, purpose) { [weak self] in
            guard let self else { return }
            await operation(self)
        }
    }

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        // 止めた後に届いた結果や、止めたことによる取り消しは、もう画面に関係しない。
        guard !isStopped, !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        logger.error("\(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}

extension SearchModel: SessionList {}

extension SearchModel: SessionStatusList {}

extension SearchModel: TimelineModel {}
