/// 選択した操作の失敗と、その出し方。`ServerActions`、`ComposeStarter`、`WritingAccountSwitcher`、`ProfileModel`が渡すので、UIはこのとおりに出す。
/// 理由にログアウトされたアカウントがあれば（`ErrorPresentation.loggedOutAccount`）、そのアカウントでログインし直すボタンを添える。
public struct ActionFailure {
    public enum Style: Equatable {
        /// もう一度選択すれば済むので、操作を止めるアラートにせず、`Notice.interactionFailure(title:showReason:)`のチップを数秒出す。選択されたら、見出しと理由をアラートで出す。
        /// `recording`があれば、チップが消えたあとも確かめられるよう、その投稿の失敗として「最近の失敗」に残す（`OperationStatus.recordFailure(title:reason:subject:)`）。
        case chip(recording: OperationStatus.Subject?)
        /// 見出しと理由をアラートで出す。
        case alert
    }

    /// 見出し。ほかのアカウントとして行った操作なら、どのアカウントで行ったかを先頭に付けてある。
    public let title: String
    public let reason: ErrorPresentation
    public let style: Style
}
