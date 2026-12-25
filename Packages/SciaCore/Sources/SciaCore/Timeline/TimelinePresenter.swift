/// 一覧のモデルが画面（`TimelineDisplay`）に出している状態を持ち、並び、末尾、ギャップの状態を渡す順を守る。
/// 一覧のモデルは、この3つを`TimelineDisplay`へ直接渡さず、ここを通す。
@MainActor
final class TimelinePresenter {
    weak var display: (any TimelineDisplay)?
    private(set) var contentState = TimelineContentState.loaded
    private(set) var footerState = TimelineFooterState.idle
    /// 続きの読み込みを頼んでから、ストアの読み込みが戻るまでの間か。
    /// ストアが読み込み中と記録するのは、頼んだ処理が走り始めてからになる。それまでに画面が続けて頼んでも重ねて読まないよう、頼んだときに記録する。
    private(set) var isLoadingOlder = false
    /// 読み込みを頼んでから、ストアの読み込みが戻るまでのギャップ。続きと同じ理由で、頼んだときに記録する。
    /// ストアの記録だけを画面に渡すと、続けて2つ頼んだときに、先に頼んだほうが読み込み中にならない。
    private var requestedGapIDs: Set<String> = []

    func setContentState(_ state: TimelineContentState) {
        contentState = state
        display?.setContentState(state)
    }

    func setFooterState(_ state: TimelineFooterState) {
        footerState = state
        display?.setFooterState(state)
    }

    // MARK: - 並びと末尾

    /// 並びを渡す。末尾の状態も一緒に替わるなら、別に渡さずに`footer`へ入れる。
    ///
    /// 画面は並びを渡された中で末尾に近い行を描き、その場で続きを頼み返すことがある（`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`）。
    /// 並びのあとに末尾の状態を渡すと、頼み返された続きの読み込み中を上書きするので、`footer`を先に今の状態にしておき、並びを渡し終えてから今の状態を送る。
    func show(
        _ entries: [TimelineEntry], keeping anchorID: TimelineEntry.ID? = nil, placingAtTop topID: TimelineEntry.ID? = nil, cause: TimelineChangeCause,
        keepingRowContentsOf base: [TimelineEntry]? = nil, footer: TimelineFooterState? = nil
    ) {
        if let footer {
            // 先頭から置き換えたあとに読む続きが残っていれば、読み込み中のままにする。
            footerState = isLoadingOlder ? .loading : footer
        }
        display?.show(entries, keeping: anchorID, placingAtTop: topID, cause: cause, keepingRowContentsOf: base)
        if footer != nil {
            display?.setFooterState(footerState)
        }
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
        isLoadingOlder = true
        setFooterState(.loading)
    }

    /// 頼んだ続きを読む。読めても、読めなくても、取り消されても、戻ったら読み込み中の記録を外す。並びを渡す前に外れるので、並びを渡された画面がその先を頼み返せる。
    func loadRequestedOlder<Value>(_ load: () async throws -> Value) async rethrows -> Value {
        defer { isLoadingOlder = false }
        return try await load()
    }

    // MARK: - ギャップ

    func isLoadingGap(_ id: String) -> Bool {
        requestedGapIDs.contains(id)
    }

    /// ギャップの読み込みを頼んだことを記録する。処理を始める前に呼び、処理の中の読み込みは`loadRequestedGap(_:_:)`で行う。
    func requestGap(_ id: String) {
        requestedGapIDs.insert(id)
    }

    /// 頼んだギャップを読む。読めても、読めなくても、取り消されても、戻ったら読み込み中から外す。
    func loadRequestedGap<Value>(_ id: String, _ load: () async throws -> Value) async rethrows -> Value {
        defer { requestedGapIDs.remove(id) }
        return try await load()
    }

    /// - Parameters:
    ///   - ids: ストアが読み込んでいるギャップ。補完の続きで読むギャップのように、`requestGap(_:)`を通らないものもある。
    ///   - failures: ストアが読めなかったギャップ。再読み込みを頼んだものは、画面に出さない。
    func showGapStates(loading ids: Set<String>, failures: [String: ErrorPresentation]) {
        let loading = ids.union(requestedGapIDs)
        display?.setGapStates(loading: loading, failures: failures.filter { !loading.contains($0.key) })
    }
}
