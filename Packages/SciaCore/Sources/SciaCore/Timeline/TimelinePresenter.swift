/// 一覧のモデルが画面（`TimelineDisplay`）に出している並びと状態を持ち、並び、末尾、ギャップの状態を渡す順を守る。
/// 一覧のモデルは、並びと状態を`TimelineDisplay`へ直接渡さず、ここを通す。直接渡すと、あとからつないだ画面に出ない。
@MainActor
final class TimelinePresenter {
    /// つないだ画面に、今の並びと状態を渡す。
    weak var display: (any TimelineDisplay)? {
        didSet {
            guard let display, display !== oldValue else { return }
            presentCurrentState(on: display)
        }
    }
    /// 並びか状態を一度でも渡したか。渡す前につないだ画面には何も渡さない。
    /// 検索は、候補が並んでいる画面につないでから始め、候補を最初の結果に動きで置き換える。つないだだけで空の並びを渡すと、候補が先に消える。
    private var hasPresented = false
    /// 使う人の操作の結果を、`transition(to:fromTop:)`で並べている途中か。途中でつないだ画面にも、並んでいる行から動きで置き換えて渡す。
    var isTransitioning = false
    private var entries: [TimelineEntry] = []
    /// 画面がない間に渡した並びの、位置を合わせる行。次につないだ画面で、表示領域の上端に置く。
    private var unplacedID: TimelineEntry.ID?
    private var gapStates: (loading: Set<String>, failures: [String: ErrorPresentation])?
    private var unread: (count: Int, isLowerBound: Bool)?
    private var isOutageNoticeShown: Bool?
    private(set) var contentState = TimelineContentState.loaded
    private(set) var footerState = TimelineFooterState.idle
    private var requests = Requests()
    /// 続きの読み込みを頼んでから、ストアの読み込みが戻るまでの間か。
    var isLoadingOlder: Bool { requests.isLoadingOlder }
    /// ログアウトされて止まっている理由。止まっていなければnil。
    private var loginRequired: ErrorPresentation?
    /// 止まったあとに選択したギャップ。選択していないギャップには理由を出さない。
    private var gapIDsRequiringLogin: Set<String> = []
    /// 渡した並びに行がないか。
    var isEmpty: Bool { entries.isEmpty }
    /// 一番上の行を見ているか。画面がなければ、次に出したときに一番上から見せるのでtrue。
    var isShowingTop: Bool {
        guard let anchorID = display?.currentAnchorID() else { return true }
        return anchorID == entries.first?.id
    }
    /// ログアウトされて止まったあとに、pull to refreshで読めなかった理由。行がなければ、同じ理由を中央に出しているのでnil。
    var refreshFailureAfterLogout: ErrorPresentation? { entries.isEmpty ? nil : loginRequired }

    /// 頼んだ読み込みの記録。並べるものを替えたら、丸ごと新しくする。前の読み込みは始まったときの記録を変えるので、遅れて戻っても、新しい記録は変わらない。
    private final class Requests {
        /// ストアが読み込み中と記録するのは、頼んだ処理が走り始めてからになる。それまでに画面が続けて頼んでも重ねて読まないよう、頼んだときに記録する。
        var isLoadingOlder = false
        /// 読み込みを頼んでから、ストアの読み込みが戻るまでのギャップ。続きと同じ理由で、頼んだときに記録する。
        /// ストアの記録だけを画面に渡すと、続けて2つ頼んだときに、先に頼んだほうが読み込み中にならない。
        var gapIDs: Set<String> = []
    }

    private func presentCurrentState(on display: any TimelineDisplay) {
        guard hasPresented else { return }
        let topID = unplacedID.flatMap { id in entries.contains { $0.id == id } ? id : nil }
        unplacedID = nil
        if let gapStates { display.setGapStates(loading: gapStates.loading, failures: gapStates.failures) }
        if isTransitioning {
            display.transition(to: entries, fromTop: false)
        } else {
            display.setEntries(entries, keeping: nil, placingAtTop: topID, keepsOffset: topID == nil, cause: .background, keepingRowContentsOf: nil)
        }
        display.setContentState(contentState)
        // 並びを渡された画面が続きを頼み返すと替わるので、渡し終えてから今の状態を送る。
        display.setFooterState(footerState)
        if let unread { display.setUnreadCount(unread.count, isLowerBound: unread.isLowerBound) }
        if let isOutageNoticeShown { display.setOutageNotice(isOutageNoticeShown) }
    }

    func setContentState(_ state: TimelineContentState) {
        hasPresented = true
        contentState = settled(state)
        display?.setContentState(contentState)
    }

    func setFooterState(_ state: TimelineFooterState) {
        hasPresented = true
        footerState = settled(state)
        display?.setFooterState(footerState)
    }

    func setUnreadCount(_ count: Int, isLowerBound: Bool) {
        unread = (count, isLowerBound)
        display?.setUnreadCount(count, isLowerBound: isLowerBound)
    }

    func setOutageNotice(_ isShown: Bool) {
        isOutageNoticeShown = isShown
        display?.setOutageNotice(isShown)
    }

    // MARK: - 並びと末尾

    /// 並びを渡す。末尾の状態も一緒に替わるなら、別に渡さずに`footer`へ入れる。
    ///
    /// 画面は並びを渡された中で末尾に近い行を描き、その場で続きを頼み返すことがある（`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。
    /// 並びのあとに末尾の状態を渡すと、頼み返された続きの読み込み中を上書きするので、`footer`を先に今の状態にしておき、並びを渡し終えてから今の状態を送る。
    func show(
        _ entries: [TimelineEntry], keeping anchorID: TimelineEntry.ID? = nil, placingAtTop topID: TimelineEntry.ID? = nil, keepsOffset: Bool = false, cause: TimelineChangeCause,
        keepingRowContentsOf base: [TimelineEntry]? = nil, footer: TimelineFooterState? = nil
    ) {
        record(entries)
        if let footer {
            // 先頭から置き換えたあとに読む続きが残っていれば、読み込み中のままにする。
            footerState = settled(isLoadingOlder ? .loading : footer)
        }
        if display == nil, let id = topID ?? anchorID {
            unplacedID = id
        }
        display?.setEntries(entries, keeping: anchorID, placingAtTop: topID, keepsOffset: keepsOffset, cause: cause, keepingRowContentsOf: base)
        if loginRequired != nil {
            // 止まったあとに最後の行を除くと、理由を出す場所が末尾から中央に替わる。
            setContentState(contentState)
            setFooterState(footerState)
        } else if footer != nil {
            display?.setFooterState(footerState)
        }
    }

    /// 並べるものを、別のタイムラインに替えると決めたときに呼ぶ。前のタイムラインで頼んだ続きとギャップの読み込みは、もう待たない。次の並びを渡すまでは、前の行を残す。
    func startOver() {
        requests = Requests()
        if gapStates != nil { showGapStates(loading: [], failures: [:]) }
    }

    /// 使う人の操作の結果として、並びを動きで置き換える。
    /// - Parameter fromTop: 一番上から見せる。
    func transition(to entries: [TimelineEntry], fromTop: Bool) {
        record(entries)
        display?.transition(to: entries, fromTop: fromTop)
    }

    private func record(_ entries: [TimelineEntry]) {
        hasPresented = true
        self.entries = entries
    }

    /// 並びに行を足すか除くかしただけの変化のあとの、末尾の状態。続きを読んでいる途中か、続きを読めなかったままなら、その状態を残す。
    /// 並びを先頭から置き換えたときは使わない。前の並びの続きは、もう関係しないため。
    func footerKeepingOlderLoad(_ state: TimelineFooterState) -> TimelineFooterState {
        switch footerState {
        case .loading, .failed: footerState
        case .idle, .reachedEnd: state
        }
    }

    /// 続きの読み込みを頼んだことを記録し、末尾を読み込み中にする。処理を始める前に呼び、処理の中の読み込みは`loadRequestedOlder(_:)`で行う。
    func requestOlder() {
        requests.isLoadingOlder = true
        setFooterState(.loading)
    }

    /// 頼んだ続きを読む。読めても、読めなくても、取り消されても、戻ったら読み込み中の記録を外す。並びを渡す前に外れるので、並びを渡された画面がその先を頼み返せる。
    func loadRequestedOlder<Value>(_ load: () async throws -> Value) async rethrows -> Value {
        let requests = requests
        defer { requests.isLoadingOlder = false }
        return try await load()
    }

    // MARK: - ギャップ

    func isLoadingGap(_ id: String) -> Bool {
        requests.gapIDs.contains(id)
    }

    /// ギャップの読み込みを頼んだことを記録する。処理を始める前に呼び、処理の中の読み込みは`loadRequestedGap(_:_:)`で行う。
    func requestGap(_ id: String) {
        requests.gapIDs.insert(id)
    }

    /// 頼んだギャップを読む。読めても、読めなくても、取り消されても、戻ったら読み込み中から外す。
    func loadRequestedGap<Value>(_ id: String, _ load: () async throws -> Value) async rethrows -> Value {
        let requests = requests
        defer { requests.gapIDs.remove(id) }
        return try await load()
    }

    /// - Parameters:
    ///   - ids: ストアが読み込んでいるギャップ。補完の続きで読むギャップのように、`requestGap(_:)`を通らないものもある。
    ///   - failures: ストアが読めなかったギャップ。再読み込みを頼んだものは、画面に出さない。
    func showGapStates(loading ids: Set<String>, failures: [String: ErrorPresentation]) {
        let loading = loginRequired == nil ? ids.union(requests.gapIDs) : []
        var failures = failures.filter { !loading.contains($0.key) }.mapValues(\.askingToLogIn)
        for id in gapIDsRequiringLogin {
            failures[id] = loginRequired
        }
        gapStates = (loading, failures)
        display?.setGapStates(loading: loading, failures: failures)
    }

    // MARK: - ログアウト

    /// トークンが無効と分かって一覧を止めたあとに呼ぶ。読めた行は残し、行がなければ中央に、あれば末尾に、ログインし直すと読めることを出す。
    /// 並びの終わりまで読んだ末尾と、サーバーが読ませない一覧は、ログインし直しても変わらないので、そのままにする。
    func showLoginRequired(for account: RequestAccount) {
        loginRequired = .loginRequired(account)
        if let gapStates { showGapStates(loading: [], failures: gapStates.failures) }
        setContentState(contentState)
        setFooterState(footerState)
    }

    /// 止まったあとに選択したギャップの行に、読めない理由を出す。画面を外して止めたときは何もしない。
    func showLoginRequired(forGap id: String) {
        guard loginRequired != nil else { return }
        gapIDsRequiringLogin.insert(id)
        showGapStates(loading: [], failures: gapStates?.failures ?? [:])
    }

    private func settled(_ state: TimelineContentState) -> TimelineContentState {
        if let loginRequired, state != .unavailable {
            return entries.isEmpty ? .failed(loginRequired) : .loaded
        }
        return if case .failed(let failure) = state { .failed(failure.askingToLogIn) } else { state }
    }

    private func settled(_ state: TimelineFooterState) -> TimelineFooterState {
        if let loginRequired, contentState != .unavailable, state != .reachedEnd {
            return entries.isEmpty ? .idle : .failed(loginRequired)
        }
        return if case .failed(let failure) = state { .failed(failure.askingToLogIn) } else { state }
    }
}
