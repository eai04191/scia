import os

/// メニューで選択した操作のうち、サーバーに送って済むものを行う手順。投稿のお気に入りやブックマークなどの付け外し、削除、引用の操作、人との関係の変更、ハッシュタグの変更に使う。ウィンドウに1つ持つ。
///
/// ウィンドウのアカウントとしても、「別のアカウントで」で選択したアカウントとしても、ここを通す。送る前に確かめるか、済んだことをチップで伝えるか、失敗をどう出すかは、
/// 操作とアカウントの組み合わせで違うので、ここで決める。決まりはdocs/object-actions.mdの「結果のチップ」とdocs/other-accounts.mdの「共通」にある。
///
/// UIは、返された`ServerAction`の確認と結果を出すことと、投稿欄や画面を開くことだけを行う。変わった投稿、関係、ハッシュタグは、`SessionStatuses`、`AccountRelationships`、`AccountHashtags`から、開いている画面に伝わる。
@MainActor
public final class ServerActions {
    private enum Sent {
        /// 同じ操作の結果を待っているので、送らなかった。
        case skipped
        /// サーバーが受け付けた。値は、済んだことを伝えるチップの文。伝えない操作ではnil。
        case done(String?)
    }

    /// 結果の伝え方。文には、どのアカウントで行ったかを付けない。
    private struct Report {
        /// ログに残す、操作の種類。
        let name: String
        /// 済んだことを伝えるチップの`Notice.id`。
        let noticeID: String
        let failureTitle: String
        let failureStyle: ActionFailure.Style
    }

    private static let statusNoticeID = "status.toggled"

    private let session: AccountSession
    private let interactions: StatusInteractions
    private let deletion: StatusDeletion
    private let quotes: QuoteControl
    private let tasks: TaskScope

    /// 投稿の削除の応答を待つ間を数える。応答が届くまで投稿が残って表示が変わらないので、長引いたらチップで伝えるのに使う。
    public var slowDeletion: SlowActivity? {
        get { deletion.slowActivity }
        set { deletion.slowActivity = newValue }
    }

    /// - Parameters:
    ///   - session: ウィンドウのアカウント。
    ///   - interactions: ウィンドウのアカウントで投稿に付け外しするもの。まとめてブーストで使うものと同じものを渡す。
    ///   - composer: 投稿欄。削除した投稿を編集か再投稿している途中なら、それをやめる。
    ///   - tasks: 送る処理の所有者。セッションの所有者か、その子を渡す。閉じたら、送っている途中のものを止め、結果を渡さない。
    ///   - willResetComposer: 投稿欄を空に戻す直前に呼ぶ。開いているピッカーを閉じるなど、画面の側の片づけをする。
    public convenience init<Thumbnail>(
        session: AccountSession,
        interactions: StatusInteractions,
        composer: ComposeModel<Thumbnail>,
        tasks: TaskScope,
        willResetComposer: @escaping @MainActor () -> Void
    ) {
        self.init(session: session, interactions: interactions, tasks: tasks) { [weak composer] id, accountID in
            composer?.statusWasDeleted(id, accountID: accountID, willReset: willResetComposer)
        }
    }

    /// 操作を送る側から投稿欄の`ComposeModel`に届かない作りのUIのための入口。
    /// - Parameter didDelete: 投稿を消せたあとに呼ぶ。受け取った2つの値で、投稿欄の`ComposeModel.statusWasDeleted(_:accountID:willReset:)`を呼ぶ。
    public init(
        session: AccountSession,
        interactions: StatusInteractions,
        tasks: TaskScope,
        didDelete: @escaping @MainActor (_ id: Status.ID, _ accountID: Credential.ID?) -> Void
    ) {
        self.session = session
        self.interactions = interactions
        self.tasks = tasks
        deletion = StatusDeletion(client: session.client, statuses: session.statuses, didDelete: didDelete)
        quotes = QuoteControl(client: session.client, statuses: session.statuses)
    }

    // MARK: - 投稿

    /// 投稿のメニュー、スワイプのボタン、アクションバーなどで選択した操作の進め方。
    /// - Parameters:
    ///   - status: 操作する投稿。`account`がほかのアカウントなら、そのアカウントのサーバーで見つけた投稿。
    /// - Returns: `account`では行えない操作ならnil。「別のアカウントで」のメニューに出ない操作だけがnilになる。
    public func step(for action: StatusAction, on status: Status, as account: ActingAccount) -> StatusActionStep? {
        guard account.other == nil || action.isOfferedAsOtherAccount else { return nil }
        return switch action {
        case .favourite: .send(toggle(.favourite, on: status, as: account))
        case .reblog: .send(toggle(.reblog, on: status, as: account, reblogVisibility: session.settings.reblogVisibility))
        case .reblogWithVisibility(let visibility): .send(toggle(.reblog, on: status, as: account, reblogVisibility: visibility, addsOnly: true))
        case .bookmark: .send(toggle(.bookmark, on: status, as: account))
        case .muteConversation: .send(toggle(.muteConversation, on: status, as: account))
        case .pin: .send(toggle(.pin, on: status, as: account))
        case .delete: .send(delete(status, as: account))
        case .setQuotePolicy(let policy): .send(setQuotePolicy(policy, of: status))
        case .revokeQuote: .send(revokeQuote(by: status))
        case .reply: .open(.reply)
        case .quote: .open(.quote)
        case .edit: .open(.edit)
        case .redraft: .open(.redraft)
        case .react: .open(.emojiPicker)
        case .editHistory: .open(.editHistory)
        case .openFavouritedBy: .open(.favouritedBy)
        case .openRebloggedBy: .open(.rebloggedBy)
        case .openQuotes: .open(.quotes)
        case .viewAPIResponse: .open(.apiResponse)
        }
    }

    /// 絵文字ピッカーで選択した絵文字でリアクションする。自分がすでに付けている絵文字なら、付けたままにする。
    public func addReaction(_ emoji: ReactionEmoji, on status: Status, as account: ActingAccount) -> ServerAction {
        let action = StatusInteractions.Action.emojiReaction(emoji)
        // ウィンドウのアカウントでの失敗の見出しは、行のリアクションを選択したときと同じにする。
        return interaction(action, wasOn: false, failureTitle: action.failureTitle(addsOnly: account.other != nil), on: status, as: account) { [interactions] in
            switch account {
            case .current: try await interactions.set(action, to: true, on: status)
            case .other(let other, _): try await other.react(with: emoji, on: status)
            }
        }
    }

    /// 行に出ているリアクションを選択したときの操作。自分が付けていれば外し、付けていなければ付ける。
    public func toggleReaction(_ emoji: ReactionEmoji, on status: Status) -> ServerAction {
        toggle(.emojiReaction(emoji), on: status, as: .current)
    }

    /// - Parameter addsOnly: 公開範囲を選択したブースト。外すことがないので、失敗の見出しを、付けることについてのものにする。
    private func toggle(
        _ action: StatusInteractions.Action, on status: Status, as account: ActingAccount, reblogVisibility: ReblogVisibility = .accountDefault, addsOnly: Bool = false
    ) -> ServerAction {
        let wasOn = StatusInteractions.isOn(action, in: status.displayed)
        return interaction(action, wasOn: wasOn, failureTitle: action.failureTitle(addsOnly: addsOnly), on: status, as: account) { [interactions] in
            switch account {
            case .current: try await interactions.toggle(action, on: status, reblogVisibility: reblogVisibility)
            case .other(let other, _): try await other.toggle(action, on: status, reblogVisibility: reblogVisibility)
            }
        }
    }

    /// ウィンドウのアカウントで行った操作は、行を見ても分からないものだけ、済んだことを伝える。
    /// ほかのアカウントで行った操作は、ウィンドウのアカウントのタイムラインが変わらないので、どれも伝える。
    private func interaction(
        _ action: StatusInteractions.Action, wasOn: Bool, failureTitle: String, on status: Status, as account: ActingAccount, _ operation: @escaping @MainActor () async throws -> Bool
    ) -> ServerAction {
        let doneTitle = account.other == nil && action.isVisibleInRow ? nil : action.doneTitle(wasOn: wasOn)
        let report = Report(name: action.logName, noticeID: Self.statusNoticeID, failureTitle: failureTitle, failureStyle: .chip(recording: account.failureRecording(for: status)))
        return self.action(report, as: account, recording: action.userAction) {
            try await operation() ? .done(doneTitle) : .skipped
        }
    }

    /// ウィンドウのアカウントで消したら、どの一覧からも行が消えるので、済んだことは伝えない。
    private func delete(_ status: Status, as account: ActingAccount) -> ServerAction {
        let report = Report(
            name: "delete", noticeID: Self.statusNoticeID, failureTitle: OtherAccountTexts.deleteFailure, failureStyle: .chip(recording: account.failureRecording(for: status))
        )
        return action(report, as: account, confirmation: .deleting(actor: account.other?.actor), recording: .deleteStatus) { [deletion] in
            guard try await deletion.delete(status, as: account.other) else { return .skipped }
            return .done(account.other == nil ? nil : OtherAccountTexts.deleted)
        }
    }

    private func setQuotePolicy(_ policy: QuotePolicy, of status: Status) -> ServerAction {
        let report = Report(
            name: "quotePolicy", noticeID: Self.statusNoticeID, failureTitle: SessionTexts.quotePolicyFailure, failureStyle: .chip(recording: .init(subject: OperationStatus.Subject(status)))
        )
        return action(report, as: .current, recording: .setQuotePolicy) { [quotes] in
            try await quotes.setPolicy(policy, of: status) ? .done(SessionTexts.quotePolicyChanged(to: policy.title)) : .skipped
        }
    }

    private func revokeQuote(by quoting: Status) -> ServerAction {
        let report = Report(
            name: "revokeQuote", noticeID: Self.statusNoticeID, failureTitle: SessionTexts.quoteRevokeFailure, failureStyle: .chip(recording: .init(subject: OperationStatus.Subject(quoting)))
        )
        return action(report, as: .current, confirmation: .revokingQuote(by: quoting.displayed.account.acct), recording: .revokeQuote) { [quotes] in
            try await quotes.revoke(quoting) ? .done(SessionTexts.quoteRevoked) : .skipped
        }
    }

    // MARK: - 人とハッシュタグ

    /// 人との関係を変える。フォローを外す、フォローリクエストを取り消す、ブロックする操作は、誤って選択すると戻しにくいので確かめる。
    /// - Parameter relation: 相手と、メニューを組んだときの関係。`account`がほかのアカウントなら、IDはそのアカウントのサーバーのもの。
    public func change(_ change: UserRelationChange, of relation: UserRelation, as account: ActingAccount) -> ServerAction {
        let confirmation = Confirmation.relationChange(change, acct: relation.acct, endorsed: relation.relationship.endorsed, actor: account.other?.actor)
        return self.change(change, ofAccount: relation.accountID, as: account, confirmation: confirmation)
    }

    /// 確かめずに送る関係の変更を、相手との関係を渡さずに行う。ミュートとブロックの人のリストでの解除のように、関係を読んでいない画面で使う。
    /// - Parameter person: 相手。`account`がほかのアカウントなら、そのアカウントのサーバーで見つけたもの。
    /// - Returns: 確かめてから送る変更ではnil。確認の文に、相手をプロフィールで紹介しているかが要るので、`UserRelation`を渡すほうを使う。
    public func change(_ change: UserRelationChange, of person: Account, as account: ActingAccount) -> ServerAction? {
        guard Confirmation.relationChange(change, acct: person.acct) == nil else { return nil }
        return self.change(change, ofAccount: person.id, as: account, confirmation: nil)
    }

    private func change(_ change: UserRelationChange, ofAccount id: String, as account: ActingAccount, confirmation: Confirmation<Proceed>?) -> ServerAction {
        let home = session.relationships
        let accounts = session.signedInAccounts
        let report = Report(name: "relation", noticeID: "user.relationChanged", failureTitle: change.failureTitle, failureStyle: Self.peopleFailureStyle(account))
        return action(report, as: account, confirmation: confirmation) {
            // 送るときに取る。確認を出している間にログインし直すと、ほかの画面が使うものは別のものに替わる。前のもので送ると、ほかの画面で選択した変更の順番を待たない。
            let relationships = account.latestOther(in: accounts)?.relationships ?? home
            guard case .sent(let relationship) = try await relationships.send(change, to: id, trustsCachedEndorsement: false) else { return .skipped }
            return .done(change.doneTitle(relationship))
        }
    }

    /// ハッシュタグのフォロー、ミュート、プロフィールでの紹介を変える。
    /// - Parameter name: `#`を除いた名前。
    public func change(_ change: HashtagChange, of name: String, as account: ActingAccount) -> ServerAction {
        let home = session.hashtags
        let accounts = session.signedInAccounts
        let noticeID = account.other == nil ? change.noticeID : "hashtag.otherAccountChanged"
        let report = Report(name: "hashtag", noticeID: noticeID, failureTitle: change.failureTitle, failureStyle: Self.peopleFailureStyle(account))
        return action(report, as: account) {
            let hashtags = account.latestOther(in: accounts)?.hashtags ?? home
            return try await hashtags.send(change, to: name) ? .done(change.doneTitle(name)) : .skipped
        }
    }

    /// 人とハッシュタグの変更の失敗の出し方。投稿の操作ではないので、「最近の失敗」には残さない。
    private static func peopleFailureStyle(_ account: ActingAccount) -> ActionFailure.Style {
        account.other == nil ? .alert : .chip(recording: nil)
    }

    // MARK: - 送信と結果

    /// - Parameter userAction: 送るときに、使う人の操作として記録するもの。
    private func action(
        _ report: Report, as account: ActingAccount, confirmation: Confirmation<Proceed>? = nil, recording userAction: UserAction? = nil,
        _ operation: @escaping @MainActor () async throws -> Sent
    ) -> ServerAction {
        ServerAction(confirmation: confirmation) { [tasks, logger = session.logger] finish in
            userAction?.record()
            tasks.run(.action) {
                let outcome: ServerAction.Outcome
                do {
                    guard case .done(let title) = try await operation() else { return }
                    outcome = .done(title.map { Notice(id: report.noticeID, kind: .success, title: account.naming($0)) })
                } catch {
                    logger.error("server action failed name=\(report.name, privacy: .public) otherAccount=\(account.other != nil, privacy: .public) error=\(SciaLog.describe(error), privacy: .public)")
                    outcome = .failed(ActionFailure(title: account.naming(report.failureTitle), reason: ErrorPresentation(error), style: report.failureStyle))
                }
                guard !tasks.isClosed else { return }
                finish(outcome)
            }
        }
    }
}

/// 投稿のメニューで選択した操作の進め方。`ServerActions.step(for:on:as:)`で決める。
public enum StatusActionStep {
    /// サーバーに送って済む。
    case send(ServerAction)
    /// 投稿欄か画面を開く。
    case open(StatusActionScreen)
}

/// 投稿への操作のうち、UIが投稿欄か画面を開くもの。
public enum StatusActionScreen: Hashable, Sendable, CaseIterable {
    /// 投稿欄で返信を書き始める。書き始める4つの操作は、どれも`ComposeStarter`を通す。
    case reply
    /// 投稿欄で引用を書き始める。
    case quote
    /// 投稿欄で編集を始める。
    case edit
    /// 投稿欄で、削除して再投稿する下書きを始める。
    case redraft
    /// リアクションに使う絵文字ピッカー。選択した絵文字は、`ServerActions.addReaction(_:on:as:)`で送る。
    case emojiPicker
    case editHistory
    /// お気に入りした人のリスト。
    case favouritedBy
    /// ブーストした人のリスト。
    case rebloggedBy
    /// 投稿を引用した投稿のタイムライン。
    case quotes
    case apiResponse
}

/// サーバーに送って済む操作。`ServerActions`で作る。`confirmation`があれば出し、進むボタンを選択したときだけ`send(_:)`を呼ぶ。なければ、すぐ呼ぶ。
@MainActor
public struct ServerAction {
    public enum Outcome {
        /// 済んだ。チップがあれば数秒出す。行や画面を見れば分かる操作では、チップはnil。
        case done(Notice?)
        case failed(ActionFailure)
    }

    /// 送る前に出す確認。nilなら、確かめずに送る。
    public let confirmation: Confirmation<Proceed>?
    let start: @MainActor (_ finish: @escaping @MainActor (Outcome) -> Void) -> Void

    /// サーバーに送る。
    /// - Parameter finish: 結果を渡して1回だけ呼ぶ。同じ操作の結果を待っていて送らなかったときと、ウィンドウのアカウントのセッションを閉じたあとは呼ばない。
    ///   ボタンの途中の表示を、これで戻す作りにしない。呼ばれなかったときに、選択できないまま残る。人との関係を変えるボタンの途中の表示は、`AccountRelationships.changesBeingSent(to:)`で決める。
    public func send(_ finish: @escaping @MainActor (Outcome) -> Void) {
        start(finish)
    }
}

extension StatusAction {
    /// 「別のアカウントで」のメニューに出す操作か。出さないのは`StatusMenuTree.sameForEveryAccountItems`の項目で、理由もそこにある。
    var isOfferedAsOtherAccount: Bool {
        switch self {
        case .reply, .quote, .react, .favourite, .reblog, .reblogWithVisibility, .bookmark, .muteConversation, .pin, .edit, .delete, .redraft: true
        case .setQuotePolicy, .revokeQuote, .editHistory, .openFavouritedBy, .openRebloggedBy, .openQuotes, .viewAPIResponse: false
        }
    }
}

extension HashtagChange {
    /// 済んだことを伝えるチップのID。続けて変えたら、同じ状態のチップを替える。
    fileprivate var noticeID: String {
        switch self {
        case .follow, .unfollow: "hashtag.followChanged"
        case .feature, .unfeature: "hashtag.featureChanged"
        case .mute, .unmute: "hashtag.muteChanged"
        }
    }
}

extension StatusInteractions.Action {
    /// 行を見れば、済んだことが分かるか。お気に入りとブーストは光の動きで、リアクションは行に並ぶ絵文字で分かる。
    var isVisibleInRow: Bool {
        switch self {
        case .favourite, .reblog, .emojiReaction: true
        case .bookmark, .muteConversation, .pin: false
        }
    }

    fileprivate var userAction: UserAction? {
        switch self {
        case .favourite: .toggleFavourite
        case .reblog: .toggleReblog
        case .bookmark: .toggleBookmark
        case .muteConversation: .toggleConversationMute
        case .pin: .togglePin
        case .emojiReaction: nil
        }
    }

    /// 絵文字のリアクションは、絵文字がサーバーの中身なので、種類だけを公開扱いで残す（docs/logging.md）。
    fileprivate var logName: String {
        if case .emojiReaction = self { "emojiReaction" } else { String(describing: self) }
    }
}
