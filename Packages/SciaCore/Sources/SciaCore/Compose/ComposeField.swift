/// 投稿欄の、文を書く欄。
public enum ComposeField: Hashable, Sendable {
    case text, spoiler
    /// 投票の選択肢。先頭が0。
    case pollOption(Int)
}

/// 入力欄の文が、取り消しとやり直しのどちらで変わったか。
public enum ComposeUndoStep: Sendable {
    case undo, redo
}
