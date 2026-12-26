/// ユーザーのメニューの「メモを追加」、「通報」、「リストに追加」で開くシートのモデルを作るところ。
///
/// 送るクライアント、変わった関係を入れる相手、作ったリストをタブの並びに入れるか、文に付けるアカウントの名前は、どのアカウントとして行うかで変わる。
/// UIに1つずつ選ばせると、取り違えてもビルドが通るので、ここで決める。決まりはdocs/other-accounts.mdの「共通」にある。
extension AccountSession {
    /// 相手のプロフィールに書く、自分にしか見えないメモの編集。保存して変わった関係は、`account`の関係に入れる。ウィンドウのアカウントなら、開いているその人のプロフィールにも伝わる。
    /// - Parameter relation: 相手と、シートを開くときの関係。`account`がほかのアカウントなら、IDはそのアカウントのサーバーのもの。
    public func noteEditor(for relation: UserRelation, as account: ActingAccount) -> AccountNoteEditor {
        let client = client(for: account)
        let relationships = relationships(of: account)
        return AccountNoteEditor(accountID: relation.accountID, note: relation.relationship.note, account: account) { id, comment in
            try await client.setNote(id, comment: comment)
        } didSave: { relationships.receive($0) }
    }

    /// 通報の下書き。
    /// - Parameters:
    ///   - accountID: 通報する相手の、`account`のサーバーでのID。
    ///   - acct: 相手のハンドル。
    ///   - statusID: 投稿のメニューから開いたときの、添えられる相手の投稿。`account`のサーバーでのID。
    public func reportDraft(accountID: String, acct: String, statusID: Status.ID?, as account: ActingAccount) -> ReportDraft {
        let client = client(for: account)
        return ReportDraft(accountID: accountID, acct: acct, statusID: statusID, actorHandle: account.other?.credential.handle, api: ReportDraft.API(
            rules: { try await client.instanceRules() },
            submit: { try await client.report($0) }
        ))
    }

    /// その人をどのリストに入れるか。フォローして変わった関係は、`account`の関係に入れる。ウィンドウのアカウントなら、作ったリストをタブの並びにも入れる。
    /// - Parameters:
    ///   - accountID: リストに入れる人の、`account`のサーバーでのID。
    ///   - acct: その人のハンドル。
    ///   - onFailure: 足す、外す、フォローに失敗したときに呼ぶ。シートを閉じたあとも、送り終えるまでに失敗したら呼ぶ。セッションを閉じたあとは呼ばない。
    public func listMembership(accountID: String, acct: String, as account: ActingAccount, onFailure: @escaping @MainActor (ActionFailure) -> Void) -> ListMembershipModel {
        let relationships = relationships(of: account)
        // ほかのアカウントのリストは、このウィンドウのタブに出せない。
        let tabLists = account.other == nil ? lists : nil
        return ListMembershipModel(
            acct: acct,
            account: account,
            isMyself: accountID == (account.other?.credential ?? credential).accountID,
            api: ListMembershipModel.API(client: client(for: account), accountID: accountID, acct: acct) { tabLists?.didCreate($0) },
            tasks: tasks.child(),
            didFollow: { relationships.receive($0, changesFollow: true) },
            onFailure: onFailure
        )
    }

    /// ほかのアカウントのものは、送るたびにまだログインしているかを確かめ、ログアウトしていれば何も送らずに`RemovedAccount`を投げる（`SignedInAccount.client`）。
    private func client(for account: ActingAccount) -> MastodonClient {
        guard let other = account.other else { return client }
        guard let signedInAccounts else { preconditionFailure("ほかのアカウントとして送るには、AccountSessionにSignedInAccountsを渡す") }
        return signedInAccounts.account(other.credential).client
    }

    private func relationships(of account: ActingAccount) -> AccountRelationships {
        account.other?.relationships ?? relationships
    }
}
