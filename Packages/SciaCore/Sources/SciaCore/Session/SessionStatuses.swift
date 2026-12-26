/// セッションが持つ、投稿を並べる一覧（`SessionStatusList`）へ、自分の操作で変わった投稿と、ミュートやブロックをした人、ミュートしたハッシュタグ、削除した通知、編集した自分のプロフィールを配る。`AccountSession.statuses`に1つある。
/// 投稿欄から送った結果（`SubmittedDraft`）も、`reflect(_:usingTagsIn:)`でここから配る。
///
/// 同じ投稿が、いくつものタイムライン、通知、開いているプロフィールやスレッドにあることがあるため、どれにも同じ変化を当てる。
/// ストリーミングで届いた変化は、各一覧が自分で受けるので、ここでは配らない。
///
/// SciaCoreの一覧のモデルは、`init(…session:…)`で作ると登録される。`session`を受け取らない一覧（`ThreadModel`と、UIが自分で投稿を並べる画面）は、作ったときに`register(_:)`で登録する。
/// 弱く持つので、外す必要はない。
///
/// 引用元のカードは、一覧が持つ投稿を書き換えずに、ここで保持した変化（`quoteSources`）を出すときに当てる。
@MainActor
public final class SessionStatuses {
    private var lists: [WeakStatusList] = []
    private var scheduledLists: [WeakScheduledList] = []
    /// 引用元の、受け取ったあとの編集、削除、ミュート、ブロック。どの一覧のカードにも当て、開き直した画面にも引き継ぐ。
    public private(set) var quoteSources = QuoteSourceChanges()
    /// 引用元の変化が変わったときに呼ぶ。開いている一覧の画面に、変わったカードを再描画させる。
    public var onQuoteSourcesChange: (QuoteSourceChanges, QuoteSourceChange) -> Void = { _, _ in }

    public init() {}

    public func register(_ list: some SessionStatusList) {
        lists.removeAll { $0.list == nil }
        lists.append(WeakStatusList(list: list))
    }

    public func register(_ list: ScheduledStatusesModel) {
        scheduledLists.removeAll { $0.list == nil }
        scheduledLists.append(WeakScheduledList(list: list))
    }

    /// 投稿欄から今のアカウントで送れた結果（ウィンドウのアカウントの`ComposeAccount.onSubmitted`）を、ストリーミングのイベントを待たずに一覧へ反映する。
    /// ストリーミングで届くまで数秒かかることがあり、切れている間は届かないため。
    /// - 投稿したら、受け取る一覧（ホームと、返信先を開いているスレッド）に足す（`SessionStatusList.receivePosted(_:)`）
    /// - 予約したら、予約投稿の一覧に足す
    /// - 編集したら、その投稿を持つ一覧すべてで編集後の投稿に置き換え、引用元としても編集したことにする
    /// - Parameter completion: 投稿と編集に付けたハッシュタグを、補完の最近使ったものに足す。
    public func reflect(_ submitted: SubmittedDraft, usingTagsIn completion: CompletionModel?) {
        switch submitted {
        case .posted(let posted):
            for list in lists.compactMap(\.list) {
                list.receivePosted(posted)
            }
            completion?.didUse(posted.tags)
        case .scheduled(let scheduled):
            for list in scheduledLists.compactMap(\.list) {
                list.didSchedule(scheduled)
            }
        case .edited(let edited):
            updateStatus(edited.id) { _ in edited }
            changeQuoteSources(.status(edited.id)) { $0.edit(edited) }
            completion?.didUse(edited.tags)
        }
    }

    /// その投稿と、それをブーストした投稿を、どの一覧でも`transform`で変える。お気に入りやブーストの結果、投票、取り直した投稿に使う。
    public func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {
        for list in lists.compactMap(\.list) {
            list.updateStatus(id, transform)
        }
    }

    /// `quotingID`の投稿による、自分の投稿への引用を取り消した。引用した投稿のタイムラインから、その投稿を除かせる。
    public func quoteWasRevoked(by quotingID: Status.ID) {
        for list in lists.compactMap(\.list) {
            list.quoteWasRevoked(by: quotingID)
        }
    }

    /// 消えた自分の投稿を、どの一覧からも除き、引用元としても消えたことにする。
    /// この端末で消したとき（`ServerActions`）と、削除して再投稿するために消したとき（ウィンドウのアカウントの`ComposeAccount.onRedraftDeleted`）に呼ぶ。
    public func removeStatus(_ id: Status.ID) {
        for list in lists.compactMap(\.list) {
            list.removeStatus(id)
        }
        changeQuoteSources(.status(id)) { $0.delete(id) }
    }

    /// ハッシュタグをミュートしたことと、解除したか期限が切れたことを、どの一覧にも伝える。`AccountHashtags`が呼ぶ。
    func setTag(_ name: String, excluded: Bool) {
        for list in lists.compactMap(\.list) {
            list.setTag(name, excluded: excluded)
        }
    }

    /// 相手のミュートかブロックを変えたことと、期間を決めたミュートが明けたことを、どの一覧にも伝える。`AccountRelationships`が呼ぶ。
    /// 引用元のカードは一覧から除かず、届いたときからミュートかブロックしていたのと同じく、選択して開くまで隠す。
    func setAccount(_ relationship: Relationship) {
        for list in lists.compactMap(\.list) {
            list.setAccount(relationship)
        }
        let concealedAs: Quote.State? = relationship.blocking ? .blockedAccount : relationship.muting ? .mutedAccount : nil
        changeQuoteSources(.account(relationship.id)) { $0.setAccount(relationship.id, concealedAs: concealedAs) }
    }

    /// 使う人が削除した通知を、通知の一覧から除く。`NotificationActions`が呼ぶ。
    func removeNotification(_ notification: MastodonNotification) {
        for list in lists.compactMap(\.list) {
            list.removeNotification(notification)
        }
    }

    /// お気に入り、ブックマーク、固定などを、サーバーが受け付けたことを伝える。`StatusInteractions`が呼ぶ。
    func statusDidSettle(_ action: StatusInteractions.Action, _ status: Status) {
        for list in lists.compactMap(\.list) {
            list.statusDidSettle(action, status)
        }
    }

    /// 編集して保存した自分のプロフィールを、開いている自分のプロフィールに反映する。`ProfileEditor`が呼ぶ。
    func accountWasEdited(_ account: Account) {
        for list in lists.compactMap(\.list) {
            list.accountWasEdited(account)
        }
    }

    /// 答えたフォローリクエストの通知を、通知の一覧から除く。`NotificationActions`が呼ぶ。
    func removeFollowRequests(answering request: MastodonNotification) {
        for list in lists.compactMap(\.list) {
            list.removeFollowRequests(answering: request)
        }
    }

    /// 引用元の変化を保持し、変わったときだけ`onQuoteSourcesChange`を呼ぶ。
    /// ストリーミングで届いた編集と削除、ミュートとブロックの変化にも使う。
    public func changeQuoteSources(_ change: QuoteSourceChange, _ apply: (inout QuoteSourceChanges) -> Void) {
        var changed = quoteSources
        apply(&changed)
        guard changed != quoteSources else { return }
        quoteSources = changed
        onQuoteSourcesChange(changed, change)
    }
}

/// `SessionStatuses`が投稿の変化を配る一覧。
@MainActor
public protocol SessionStatusList: AnyObject {
    /// その投稿と、それをブーストした投稿を`transform`で変える。持っていなければ何もしない。
    func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status)
    /// その投稿と、それをブーストした投稿や、それについての通知を除く。持っていなければ何もしない。
    func removeStatus(_ id: Status.ID)
    /// 投稿欄から送った自分の投稿を受け取る。足す一覧（ホームと、返信先を開いているスレッド）だけが足す。既定では何もしない。
    func receivePosted(_ status: Status)
    /// `quotingID`の投稿による引用が取り消された。引用した投稿のタイムラインだけが、その投稿を除く。既定では何もしない。
    func quoteWasRevoked(by quotingID: Status.ID)
    /// ハッシュタグをミュートした（`excluded`がtrue）か、解除した。そのハッシュタグの付いた投稿を除くのは、タイムラインと通知だけ。
    /// プロフィール、スレッド、ユーザーのハッシュタグのタイムライン、ブックマークなど、ほかの一覧は除かない（docs/menus.mdの「ハッシュタグのメニュー」）。既定では何もしない。
    func setTag(_ name: String, excluded: Bool)
    /// 相手のミュートかブロックを変えたか、期間を決めたミュートが明けた。`relationship`は変わったあとの関係。どんなミュートで除くかは、一覧が決める。
    /// プロフィール、スレッド、ユーザーのハッシュタグのタイムラインは除かない（docs/menus.mdの「ユーザーのメニュー」）。既定では何もしない。
    func setAccount(_ relationship: Relationship)
    /// お気に入り、ブックマーク、固定などを、サーバーが受け付けた。`status`は受け付けたあとの投稿（ブーストなら元の投稿）。
    /// 付けた投稿が並ぶブックマークやお気に入りのタイムラインと、固定した投稿が並ぶ自分のプロフィールだけが受け取る。既定では何もしない。
    func statusDidSettle(_ action: StatusInteractions.Action, _ status: Status)
    /// 自分のプロフィールを編集して保存した。自分のプロフィールだけが受け取る。既定では何もしない。
    func accountWasEdited(_ account: Account)
    /// 使う人が通知を削除した。グループなら、グループごと除く。既定では何もしない。
    func removeNotification(_ notification: MastodonNotification)
    /// フォローリクエストに答えた。同じ人からの、ほかのリクエストの通知も除く。既定では何もしない。
    func removeFollowRequests(answering request: MastodonNotification)
}

extension SessionStatusList {
    public func setTag(_ name: String, excluded: Bool) {}
    public func setAccount(_ relationship: Relationship) {}
    public func statusDidSettle(_ action: StatusInteractions.Action, _ status: Status) {}
    public func accountWasEdited(_ account: Account) {}
    public func removeNotification(_ notification: MastodonNotification) {}
    public func removeFollowRequests(answering request: MastodonNotification) {}
    public func receivePosted(_ status: Status) {}
    public func quoteWasRevoked(by quotingID: Status.ID) {}
}

/// 引用元の変化の対象。
public enum QuoteSourceChange: Sendable, Equatable {
    /// 投稿が編集されたか、削除された。
    case status(Status.ID)
    /// アカウントをミュートかブロックしたか、解除した。
    case account(String)
}

@MainActor
private struct WeakStatusList {
    weak var list: (any SessionStatusList)?
}

@MainActor
private struct WeakScheduledList {
    weak var list: ScheduledStatusesModel?
}
