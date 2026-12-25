/// 自分の投稿を削除する。ウィンドウのアカウントの投稿を消せたら、セッションが持つどの一覧からも除く（`SessionStatuses.removeStatus(_:)`）。
/// どちらのアカウントの投稿でも、投稿欄で編集か削除して再投稿している投稿なら、それもやめる（`ComposeModel.statusWasDeleted(_:accountID:willReset:)`）。
@MainActor
final class StatusDeletion {
    private struct Key: Hashable {
        let statusID: Status.ID
        let accountID: Credential.ID?
    }

    private let deleteStatus: @MainActor (Status.ID) async throws -> Void
    private let statuses: SessionStatuses
    private let didDelete: @MainActor (Status.ID, Credential.ID?) -> Void
    /// 応答を待っている削除。
    private var deleting: Set<Key> = []
    var slowActivity: SlowActivity?

    /// - Parameters:
    ///   - client: ウィンドウのアカウントのクライアント。
    ///   - statuses: ウィンドウのアカウントで消した投稿を除く一覧。
    ///   - didDelete: 消せたあとに呼ぶ。消した投稿のIDと、ほかのアカウントの投稿ならそのアカウントの`Credential.id`を渡す。
    convenience init(client: MastodonClient, statuses: SessionStatuses, didDelete: @escaping @MainActor (Status.ID, Credential.ID?) -> Void) {
        // web UIと同じく、添付もすぐ消す。送らないと、削除して再投稿するために、サーバーが添付を1日ほど残すため。
        self.init(deleteStatus: { try await client.deleteStatus($0, deleteMedia: true) }, statuses: statuses, didDelete: didDelete)
    }

    init(deleteStatus: @escaping @MainActor (Status.ID) async throws -> Void, statuses: SessionStatuses, didDelete: @escaping @MainActor (Status.ID, Credential.ID?) -> Void) {
        self.deleteStatus = deleteStatus
        self.statuses = statuses
        self.didDelete = didDelete
    }

    /// 削除を送り、消せるまで待つ。ブーストを渡せば、ブーストされた投稿を消す。消せなければ、一覧にも投稿欄にも触れずに投げる。
    /// - Parameter account: 投稿を書いたほかのアカウント。ウィンドウのアカウントならnil。
    /// - Returns: 送ったか。確かめている間に同じ投稿の削除を送っていれば、重ねて送らずにfalseを返す。
    func delete(_ status: Status, as account: OtherAccount?) async throws -> Bool {
        let status = status.displayed
        let key = Key(statusID: status.id, accountID: account?.credential.id)
        guard deleting.insert(key).inserted else { return false }
        defer { deleting.remove(key) }
        if let slowActivity {
            try await slowActivity.track { try await send(status, as: account) }
        } else {
            try await send(status, as: account)
        }
        if account == nil {
            statuses.removeStatus(status.id)
        }
        didDelete(status.id, account?.credential.id)
        return true
    }

    private func send(_ status: Status, as account: OtherAccount?) async throws {
        if let account {
            try await account.delete(status)
        } else {
            try await deleteStatus(status.id)
        }
    }
}
