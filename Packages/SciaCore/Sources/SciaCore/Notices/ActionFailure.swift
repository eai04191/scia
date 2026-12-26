/// 選択した操作の失敗と、その出し方。`ServerActions`、`ComposeStarter`、`WritingAccountSwitcher`、`ProfileModel`、`AccountLists`、`AccountNoteEditor`、`ListMembershipModel`と、一覧の再読み込み（`RefreshableModel.refresh()`）が渡すので、UIはこのとおりに出す。
/// 理由にログアウトされたアカウントがあれば（`ErrorPresentation.loggedOutAccount`）、そのアカウントでログインし直すボタンを添える。
public struct ActionFailure {
    public enum Style: Equatable {
        /// もう一度選択すれば済むので、操作を止めるアラートにせず、`Notice.interactionFailure(title:showReason:)`のチップを数秒出す。選択されたら、見出しと理由をアラートで出す。
        /// `recording`があれば、チップが消えたあとも確かめられるよう、「最近の失敗」に残す（`OperationStatus.recordFailure(title:reason:subject:)`）。
        case chip(recording: Recording?)
        /// 見出しと理由をアラートで出す。
        case alert
    }

    /// 「最近の失敗」に残すこと。
    public struct Recording: Equatable {
        /// どの投稿の失敗か。投稿への操作でなければnil。
        public let subject: OperationStatus.Subject?
    }

    /// 見出し。ほかのアカウントとして行った操作なら、どのアカウントで行ったかを先頭に付けてある。
    public let title: String
    public let reason: ErrorPresentation
    public let style: Style

    /// 使う人が頼んだ再読み込みの失敗。もう一度pull to refreshすれば済むので、チップにする。
    static func refresh(_ reason: ErrorPresentation) -> ActionFailure {
        ActionFailure(title: SessionTexts.Failure.refresh, reason: reason, style: .chip(recording: .init(subject: nil)))
    }
}
