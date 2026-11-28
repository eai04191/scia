/// 長い本文を切る行数。決まりはdocs/long-post.mdにある。
public struct BodyTruncation: Sendable, Equatable {
    /// 折り返した行数がこれを超えたら切る。
    public let threshold: Int
    /// 切ったときに出す行数。切り始める行数より多くはしない。
    public let visibleLines: Int

    /// 切り始める行数が0なら切らないので、nilを返す。
    public init?(threshold: Int, lines: Int) {
        guard threshold > 0 else { return nil }
        self.threshold = threshold
        visibleLines = min(max(lines, 1), threshold)
    }

    /// 本文を出す行数。切り始める行数を超えていれば切ったときの行数、超えていなければ0（切らない）。
    public func lineLimit(exceedsThreshold: Bool) -> Int {
        exceedsThreshold ? visibleLines : 0
    }
}

/// 「続きを読む」で広げた本文と、本文のほかの文字のコンテナ（docs/text-container.mdの「文字のコンテナ」）。
///
/// 投稿は元の投稿のIDで記録し、同じ投稿のブーストや通知の行、引用のカードもそろえる。Xの投稿は投稿のIDで記録する。本文のほかの文字のコンテナは、投稿と部品の組で記録し、投稿のない通知の行では、通知と部品の組で記録する。記録するのはアプリを起動している間だけ。
public struct LongBodyExpansion: Sendable, Equatable {
    /// 広げたものを見分けるキー。
    public enum Key: Hashable, Sendable {
        case status(Status.ID)
        case xPost(String)
        /// 投稿の、本文のほかの文字のコンテナ。部品は名前（`rawValue`）で持つ。
        case text(Status.ID, part: String)
        /// 投稿のない通知の行の、文字のコンテナ。
        case notificationText(String, part: String)
    }

    private var expanded: Set<Key> = []

    public init() {}

    public func isExpanded(_ key: Key) -> Bool {
        expanded.contains(key)
    }

    public mutating func expand(_ key: Key) {
        expanded.insert(key)
    }

    /// 広げたものを、切った長さに戻す。
    public mutating func collapse(_ key: Key) {
        expanded.remove(key)
    }

    /// 投稿の本文（引用のカードに出す引用元の本文も）に当てる行数。切らないならnil。
    /// スレッドの画面で開いている投稿、注意書きのある投稿、広げた投稿は切らない。ブーストなら元の投稿で決める。
    public func truncation(forBodyOf status: Status, isThreadFocus: Bool, rule: BodyTruncation?) -> BodyTruncation? {
        let shown = status.displayed
        guard !isThreadFocus, shown.spoilerText.isEmpty, !isExpanded(.status(shown.id)) else { return nil }
        return rule
    }

    /// 投稿の、本文のほかの文字のコンテナ`part`に当てる行数。切らないならnil。本文と同じく、スレッドの画面で開いている投稿、注意書きのある投稿、広げた部品は切らない。ブーストなら元の投稿で決める。
    public func truncation(forText part: String, of status: Status, isThreadFocus: Bool, rule: BodyTruncation?) -> BodyTruncation? {
        let shown = status.displayed
        guard !isThreadFocus, shown.spoilerText.isEmpty, !isExpanded(.text(shown.id, part: part)) else { return nil }
        return rule
    }

    /// Xの投稿のカードの本文に当てる行数。切らないならnil。
    /// - Parameter isThreadFocus: カードを出している投稿が、スレッドの画面で開いている投稿か。
    public func truncation(forXPost id: String, isThreadFocus: Bool, rule: BodyTruncation?) -> BodyTruncation? {
        guard !isThreadFocus, !isExpanded(.xPost(id)) else { return nil }
        return rule
    }
}
