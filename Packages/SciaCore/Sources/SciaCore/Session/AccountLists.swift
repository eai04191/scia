import Foundation
public import Observation
import os

/// 自分のリストと、作る、名前と設定を変える、消す手順。決まりはdocs/lists.mdと、docs/tabs.mdの「リスト」にある。
///
/// - 読んだリストと、アプリの中で変えたことは、タブの並び（`AppSettings.tabLayout(for:)`）に自分で反映する。リストを並べる画面には`content`を出す
/// - `reload(purpose:)`は、起動したときと、アプリに戻ったときに呼ぶ。リストを並べる画面の「再読み込み」でも呼ぶ
/// - 同じリストの名前と設定の変更は、前の変更の応答を待ってから送る。応答が前後しても、古い名前と設定は残らない
@MainActor
@Observable
public final class AccountLists {
    /// リストを並べる画面の行。
    public struct Row: Identifiable, Hashable, Sendable {
        public let id: String
        public let title: String
    }

    /// リストを並べる画面に出すもの。
    public enum Content: Hashable, Sendable {
        /// 起動してからまだ読めておらず、タブの並びにもリストがない。
        case loading
        /// `loading`のまま、最後の読み込みに失敗した。
        case failed(ErrorPresentation)
        /// 空なら、リストがない。
        case loaded([Row])
    }

    /// 開いているリストのタイムラインに反映すること。
    public enum Event: Hashable, Sendable {
        /// アプリの中で名前を変えた。タブと見出しの名前をすぐ替える。
        /// ほかの端末やwebで変えた名前は、タブの並びに入れるだけで伝えない。タブと見出しには、起動し直すまで前の名前を出す。
        case renamed(id: String, title: String)
        /// アプリの中で消した。タイムラインを止め、開いていれば閉じる。
        case deleted(id: String)
        /// ほかの端末やwebで消えていた。タイムラインを止める。
        case missing(ids: Set<String>)
    }

    @ObservationIgnored public var onEvent: ((Event) -> Void)?
    /// 返信の表示か「ホームに表示しない」を変えられなかったか、消せなかったときに呼ぶ。
    @ObservationIgnored public var onFailure: ((ActionFailure) -> Void)?

    /// サーバーが返したリスト。一度も読めていない間は、アプリの中で作ったか変えたものだけが入る。
    private var known: [MastodonList] = []
    private var hasLoaded = false
    /// 最後の読み込みに失敗した理由。並べるリストがあるときも入る。読めたか、使う人が再読み込みを頼んだらnil。
    public private(set) var loadFailure: ErrorPresentation?
    /// アプリの中で消したリストのID。消す前に送った変更の応答が遅れて届いても、並びに戻さない。
    @ObservationIgnored private var deletedIDs: Set<String> = []
    /// アプリの中でリストを作ったり、変えたり、消したりした回数。
    @ObservationIgnored private var changeCount = 0
    /// 途中の読み込み。
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// リストごとの、最後に選んだ名前か設定の変更。
    @ObservationIgnored private var updates: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let client: MastodonClient
    @ObservationIgnored private let settings: AppSettings
    /// リストのアカウントのハンドル。タブの並びはハンドルごとに保存する。
    @ObservationIgnored private let account: String
    @ObservationIgnored private let tasks: TaskScope
    @ObservationIgnored private let logger = SciaLog.logger(category: "lists")

    init(client: MastodonClient, settings: AppSettings, account: String, tasks: TaskScope) {
        self.client = client
        self.settings = settings
        self.account = account
        self.tasks = tasks
        observeLayout()
    }

    /// タブの並びは保存してあるので、読む前でも、読めなかったときも、前の起動で読めたリストがあれば並べる。
    public var content: Content {
        let rows = rows
        if hasLoaded || !rows.isEmpty { return .loaded(rows) }
        return loadFailure.map(Content.failed) ?? .loading
    }

    /// サーバーが返したリスト。まだ読めていなければnil。今の設定が分からないので、設定を変える項目を出さない。
    public func list(_ id: String) -> MastodonList? {
        known.first { $0.id == id }
    }

    private var rows: [Row] {
        settings.tabLayout(for: account).elements.compactMap { element in
            guard case .item(.list(let id, let title), _) = element else { return nil }
            return Row(id: id, title: title)
        }
    }

    // MARK: - 読む

    /// 自分のリストを読み、タブの並びに反映する。読めなければ、並びは変えない。
    /// 使う人が頼んだとき（`.action`）は、応答を待たずに前の失敗を消す。
    /// - Returns: 読み込み。読んでいる途中なら、重ねて送らずに、その途中の読み込みを返す。待ち終えたら、読めなかったかを`loadFailure`で確かめられる。セッションを閉じたあとはnil。
    @discardableResult
    public func reload(purpose: RequestPurpose) -> Task<Void, Never>? {
        if purpose == .action { loadFailure = nil }
        if let loading, !tasks.isClosed { return loading }
        loading = tasks.run(purpose) { [weak self] in
            guard let self else { return }
            defer { loading = nil }
            do {
                var loaded: [MastodonList]
                var changesBefore: Int
                // 読んでいる間に作ったり消したりしていたら、応答にはその変更が入っていないことがあり、作ったリストを外したり、消したリストを戻したりするので、もう一度読む。
                repeat {
                    changesBefore = changeCount
                    loaded = try await client.lists()
                    guard !tasks.isClosed else { return }
                } while changesBefore != changeCount
                didLoad(loaded)
            } catch {
                guard let reason = handle(error, during: "load") else { return }
                loadFailure = reason
            }
        }
        return loading
    }

    private func didLoad(_ lists: [MastodonList]) {
        let missing = Set(rows.map(\.id) + known.map(\.id)).subtracting(lists.map(\.id))
        known = lists
        hasLoaded = true
        loadFailure = nil
        logger.info("lists loaded count=\(lists.count, privacy: .public)")
        updateLayout { $0.syncingLists(lists) }
        if !missing.isEmpty { onEvent?(.missing(ids: missing)) }
    }

    // MARK: - 作る、変える、消す

    /// リストを作り、「タブに追加」と同じく、有効にしてタブの並びの末尾に足す。
    /// - Parameter completion: 作れたらnil、作れなければ理由を渡す。セッションを閉じたあとは呼ばない。
    public func create(title: String, completion: @escaping @MainActor (ErrorPresentation?) -> Void) {
        tasks.run(.action) { [self] in
            await send("create", completion, request: { try await client.createList(title: title) }, apply: didCreate)
        }
    }

    /// 作った自分のリストを、再読み込みを待たずに反映する。「リストに追加」のシートで作ったリストも、ここへ届く（`AccountSession.listMembership(accountID:acct:as:onFailure:)`）。
    func didCreate(_ list: MastodonList) {
        guard !tasks.isClosed else { return }
        changeCount += 1
        logger.info("list created id=\(list.id, privacy: .public)")
        known = known.filter { $0.id != list.id } + [list]
        updateLayout { $0.adding(.list(id: list.id, title: list.title)) }
    }

    /// 名前を変える。前の変更を終えた時点で、もうその名前なら送らない。
    /// - Parameter completion: 変えられたらnil、変えられなければ理由を渡す。セッションを閉じたあとは呼ばない。
    public func rename(_ id: String, to title: String, completion: @escaping @MainActor (ErrorPresentation?) -> Void) {
        update(id, "rename", completion) { [self] in
            title == currentTitle(of: id) ? nil : try await client.updateList(id, title: title)
        }
    }

    /// 返信の表示を変える。
    public func setRepliesPolicy(_ policy: ListRepliesPolicy, of list: MastodonList) {
        update(list.id, "repliesPolicy", reportingFailure(ListTexts.repliesPolicyFailure)) { [self] in
            try await client.updateList(list.id, title: currentTitle(of: list.id) ?? list.title, repliesPolicy: policy)
        }
    }

    /// 「ホームに表示しない」を変える。
    public func setExclusive(_ isExclusive: Bool, of list: MastodonList) {
        update(list.id, "exclusive", reportingFailure(ListTexts.exclusiveFailure)) { [self] in
            try await client.updateList(list.id, title: currentTitle(of: list.id) ?? list.title, exclusive: isExclusive)
        }
    }

    /// 消す。メンバーも戻せないので、呼ぶ前に`Confirmation.deletingList(title:)`で確かめる。
    public func delete(_ id: String) {
        tasks.run(.action) { [self] in
            await send("delete", reportingFailure(ListTexts.deleteFailure), request: { try await client.deleteList(id) }, apply: { didDelete(id) })
        }
    }

    private func didDelete(_ id: String) {
        changeCount += 1
        deletedIDs.insert(id)
        logger.info("list deleted id=\(id, privacy: .public)")
        known.removeAll { $0.id == id }
        updateLayout { $0.removing(.list(id: id, title: "")) }
        onEvent?(.deleted(id: id))
    }

    /// 今の名前。サーバーは名前を毎回求めるので、設定だけを変えるときも一緒に送る。選択したときの名前で送ると、前の変更を待つ間に変わった名前を戻すため、送るときに取る。
    private func currentTitle(of id: String) -> String? {
        list(id)?.title ?? rows.first { $0.id == id }?.title
    }

    /// - Parameter change: 変えたリストを返す。送らなければnil。
    private func update(_ id: String, _ operation: String, _ completion: @escaping @MainActor (ErrorPresentation?) -> Void, _ change: @escaping @MainActor () async throws -> MastodonList?) {
        let previous = updates[id]
        updates[id] = tasks.run(.action) { [self] in
            await previous?.value
            await send(operation, completion, request: change) { if let list = $0 { didUpdate(list) } }
        }
    }

    private func didUpdate(_ list: MastodonList) {
        guard !deletedIDs.contains(list.id) else { return }
        changeCount += 1
        logger.info("list updated id=\(list.id, privacy: .public)")
        let previousTitle = currentTitle(of: list.id)
        if let index = known.firstIndex(where: { $0.id == list.id }) {
            known[index] = list
        } else {
            known.append(list)
        }
        guard previousTitle != list.title else { return }
        updateLayout { $0.replacing(.list(id: list.id, title: list.title)) }
        onEvent?(.renamed(id: list.id, title: list.title))
    }

    private func send<Value>(
        _ operation: String, _ completion: @MainActor (ErrorPresentation?) -> Void, request: @MainActor () async throws -> Value, apply: @MainActor (Value) -> Void
    ) async {
        do {
            let value = try await request()
            guard !tasks.isClosed else { return }
            apply(value)
            completion(nil)
        } catch {
            guard let reason = handle(error, during: operation) else { return }
            completion(reason)
        }
    }

    /// 選択し直せば済むので、チップで伝えて「最近の失敗」に残す。
    private func reportingFailure(_ title: String) -> @MainActor (ErrorPresentation?) -> Void {
        { [self] reason in
            guard let reason else { return }
            onFailure?(ActionFailure(title: title, reason: reason, style: .chip(recording: .init(subject: nil))))
        }
    }

    // MARK: - タブの並び

    /// 設定で最初の並びに戻すと、リストも並びから消える。知っているリストを、無効のまま足し直す。
    private func observeLayout() {
        withObservationTracking {
            _ = settings.tabLayout(for: account)
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                guard let self, !self.tasks.isClosed else { return }
                self.updateLayout { $0.addingMissing(self.known.map { .list(id: $0.id, title: $0.title) }) }
                self.observeLayout()
            }
        }
    }

    /// 並びが変わるときだけ保存する。保存すると並びの変化が伝わるので、同じ並びを書き続けないようにする。
    private func updateLayout(_ change: (MenuLayout<TabItem>) -> MenuLayout<TabItem>) {
        let current = settings.tabLayout(for: account)
        let changed = change(current)
        // `TabItem`はIDだけで比べるので、名前だけが変わったことは、保存する文字列で比べないと分からない。
        guard changed.tokens != current.tokens else { return }
        settings.setTabLayout(changed, for: account)
    }

    /// 失敗をログに残して、出す理由を返す。閉じたあとや取り消しならnil。
    private func handle(_ error: any Error, during operation: String) -> ErrorPresentation? {
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled, !tasks.isClosed else { return nil }
        logger.error("lists \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        return ErrorPresentation(error)
    }
}
