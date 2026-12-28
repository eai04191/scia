/// 選択した操作を、どのアカウントとして行うか。`ServerActions`と`ComposeStarter`と、ユーザーのメニューのシートのモデルを作る`AccountSession`の関数（`noteEditor(for:as:)`など）に渡す。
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

    /// 「別のアカウントで」で選択したアカウントの、今のオブジェクト。ウィンドウのアカウントならnil。
    /// メニューか確認を出している間に、ほかのウィンドウでログアウトしてからログインし直すと、渡されたものは閉じていて送れない。送るときに呼び、結果を持ち続けない。
    /// ログアウトしたままなら、渡されたものを返す。送ろうとすると`RemovedAccount`の失敗になる。
    @MainActor
    func latestOther(in accounts: SignedInAccounts?) -> OtherAccount? {
        other.map { accounts?.signedInAccount($0.credential.id)?.account ?? $0 }
    }

    /// 「最近の失敗」に残す投稿。ほかのアカウントのサーバーのIDでは、ウィンドウのアカウントで投稿を開けないので、メニューを出した投稿にする。
    /// - Parameter status: 操作した投稿。
    func failureRecording(for status: Status?) -> ActionFailure.Recording? {
        let target = switch self {
        case .current: status
        case .other(_, let original): original
        }
        return target.map { ActionFailure.Recording(subject: OperationStatus.Subject($0)) }
    }

    /// 済んだことと失敗の文の先頭に、どのアカウントで行ったかを付ける。ウィンドウのアカウントなら、そのまま返す。
    func naming(_ title: String) -> String {
        OtherAccountTexts.title(title, handle: other?.credential.handle)
    }
}
