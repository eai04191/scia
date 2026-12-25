/// 選択した操作を、どのアカウントとして行うか。`ServerActions`と`ComposeStarter`に渡す。
public enum ActingAccount {
    /// ウィンドウのアカウント。
    case current
    /// 「別のアカウントで」で選択したアカウント。
    /// `original`は、投稿のメニューで選択したときの、ウィンドウのアカウントから見た投稿。失敗を「最近の失敗」に残すときは、この投稿の失敗として残す。ユーザーのメニューで選択したときはnil。
    case other(OtherAccount, original: Status?)

    /// 「別のアカウントで」で選択したアカウント。ウィンドウのアカウントならnil。
    public var other: OtherAccount? {
        switch self {
        case .current: nil
        case .other(let account, _): account
        }
    }

    /// 「最近の失敗」に残す投稿。ほかのアカウントのサーバーのIDでは、ウィンドウのアカウントで投稿を開けないので、メニューを出した投稿にする。
    /// - Parameter status: 操作した投稿。
    func failureSubject(for status: Status?) -> OperationStatus.Subject? {
        switch self {
        case .current: status.map { OperationStatus.Subject($0) }
        case .other(_, let original): original.map { OperationStatus.Subject($0) }
        }
    }

    /// 済んだことと失敗の文の先頭に、どのアカウントで行ったかを付ける。ウィンドウのアカウントなら、そのまま返す。
    func naming(_ title: String) -> String {
        OtherAccountTexts.title(title, handle: other?.credential.handle)
    }
}
