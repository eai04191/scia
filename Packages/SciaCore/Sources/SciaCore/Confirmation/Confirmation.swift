public import Foundation

/// 操作の前に使う人に確認する内容。タイトル、説明、ボタンを持ち、描画側がアラートやアクションシートにする。
/// `Choice`は、選択されたボタンが選んだもの。キャンセルのボタンは、閉じたときに片付けるものがなければ選ばない。
public struct Confirmation<Choice: Hashable & Sendable>: Equatable, Sendable {
    public enum Role: Sendable {
        case cancel
        case destructive
        case `default`
    }

    public struct Button: Equatable, Sendable {
        public let title: String
        public let role: Role
        /// 選択したときに選ぶもの。選ばずに閉じるボタンではnil。
        public let choice: Choice?

        public init(_ title: String, role: Role, choice: Choice?) {
            self.title = title
            self.role = role
            self.choice = choice
        }

        public static var cancel: Button {
            Button(String(localized: "キャンセル", bundle: .module), role: .cancel, choice: nil)
        }
    }

    public let title: String
    public let message: String?
    /// 並べる順。アラートとアクションシートでは、キャンセルのボタンの位置はOSが決める。
    public let buttons: [Button]

    public init(title: String, message: String?, buttons: [Button]) {
        self.title = title
        self.message = message
        self.buttons = buttons
    }
}

/// 確認ボタンが1つだけの確認アラートで、選択されたことを表す。
public enum Proceed: Hashable, Sendable {
    case proceed
}

/// 操作を始められないことを知らせる、OKだけのアラートの文言。
public struct RefusalText: Equatable, Sendable {
    public let title: String
    public let message: String

    public init(title: String, message: String) {
        self.title = title
        self.message = message
    }
}

/// 書きかけの投稿欄で、新しく始める操作。決め方は`Confirmation.starting(_:draft:now:)`にある。
public enum ComposeStart: Sendable {
    /// 返信先を付けて書く。
    /// - Parameter switchesAccount: 投稿するアカウントを切り替えて始める（「別のアカウントで」）。
    case reply(switchesAccount: Bool)
    /// 引用元を付けて書く。
    case quote(switchesAccount: Bool)
    /// ほかのアカウントに切り替えて、メンションを入れて書く。今のアカウントのメンションは、本文に足すだけなので、ここを通さない。
    case mention
    /// 自分の投稿を編集する。
    /// - Parameter actor: ほかのアカウントとして編集するときの、そのアカウントの`@username`。タイトルの先頭に「〜で」と入れる。
    case edit(Status, actor: String?)
    /// 自分の投稿を削除して再投稿する。
    case redraft(Status, actor: String?)
    /// 予約した投稿を再投稿する。
    case rewrite

    /// 始められなかったことを知らせるときの見出し。
    public var failureTitle: String {
        switch self {
        case .reply: SessionTexts.Failure.startReply
        case .quote: SessionTexts.Failure.startQuote
        case .mention: SessionTexts.Failure.mention
        case .edit: SessionTexts.Failure.startEditing
        case .redraft, .rewrite: SessionTexts.Failure.startRedrafting
        }
    }
}

/// `ComposeStart`を始める前の決定。
public enum ComposeStartDecision: Equatable, Sendable {
    /// 確かめずに始める。
    case proceed
    /// 確かめてから始める。
    /// - Parameter leavesCurrentWork: 確かめたあと、始める前に、いまの編集や再投稿をやめて投稿欄を空に戻す。返信と引用は、編集や再投稿の本文を引き継がないため。
    case confirm(Confirmation<Proceed>, leavesCurrentWork: Bool)
    /// 始められない。理由をアラートで伝える。
    case refuse(RefusalText)
    /// 投稿を送っている間で、いまは始められないが、送り終えれば始められる。
    /// 待てば済むので、アラートで操作を止めずに、数秒で消えるチップ（`Notice.startWhilePosting`）で伝える（docs/vision.mdの「アプリ内通知」）。
    case waitUntilPosted

    init(_ decision: ConfirmationDecision<Proceed>, leavesCurrentWork: Bool = false) {
        self = switch decision {
        case .proceed: .proceed
        case .confirm(let confirmation): .confirm(confirmation, leavesCurrentWork: leavesCurrentWork)
        case .refuse(let text): .refuse(text)
        }
    }

    /// 確かめるときの文言。確かめなければnil。
    public var confirmation: Confirmation<Proceed>? {
        if case .confirm(let confirmation, _) = self { confirmation } else { nil }
    }
}

/// 確かめずに進めるか、確かめるか、始められないことを知らせるか。
public enum ConfirmationDecision<Choice: Hashable & Sendable>: Equatable, Sendable {
    case proceed
    case confirm(Confirmation<Choice>)
    case refuse(RefusalText)
}

extension Confirmation where Choice == Proceed {
    /// 赤いボタン1つとキャンセルで確かめる。
    static func destructive(title: String, message: String?, action: String) -> Confirmation {
        Confirmation(title: title, message: message, buttons: [.cancel, Button(action, role: .destructive, choice: .proceed)])
    }

    // MARK: - ユーザーとの関係

    /// フォローを外す、リクエストを取り消す、ブロックは、誤って選択したときに備えて確かめる。フォローとミュートなどは確かめない（nil）。
    /// ユーザーのメニューとプロフィールのフォローのボタンで同じ文言を使う。
    /// - Parameter endorsed: 相手を自分のプロフィールで紹介している。サーバーはフォローを外すと紹介も消すので、フォローを外すときに添える。
    /// - Parameter actor: 「別のアカウントで」で、ほかのアカウントとして行うときの、そのアカウントの名前（`@username`）。タイトルの先頭に「@usernameで」と入れる。
    public static func relationChange(_ change: UserRelationChange, acct: String, endorsed: Bool = false, actor: String? = nil) -> Confirmation? {
        switch change {
        case .unfollow:
            .destructive(title: actor.map { String(localized: "\($0)で@\(acct)のフォローを外しますか？", bundle: .module) } ?? String(localized: "@\(acct)のフォローを外しますか？", bundle: .module), message: endorsed ? String(localized: "プロフィールでの紹介も外れます。", bundle: .module) : nil, action: String(localized: "フォローを外す", bundle: .module))
        case .cancelFollowRequest:
            .destructive(title: actor.map { String(localized: "\($0)で@\(acct)へのフォローリクエストを取り消しますか？", bundle: .module) } ?? String(localized: "@\(acct)へのフォローリクエストを取り消しますか？", bundle: .module), message: nil, action: String(localized: "リクエストを取り消す", bundle: .module))
        case .block:
            .destructive(title: actor.map { String(localized: "\($0)で@\(acct)をブロックしますか？", bundle: .module) } ?? String(localized: "@\(acct)をブロックしますか？", bundle: .module), message: String(localized: "相手の投稿と通知が表示されなくなり、お互いのフォローが外れます。", bundle: .module), action: String(localized: "ブロック", bundle: .module))
        case .blockDomain(let domain):
            blockingDomain(domain, actor: actor)
        case .follow, .showReblogs, .notify, .endorse, .mute, .unmute, .unblock, .unblockDomain:
            nil
        }
    }

    /// ドメインのブロックは、そのドメインの人とのお互いのフォローを外し、解除しても戻らないので確かめる。ユーザーのメニューと、ブロックしたドメインの画面で同じ文言を使う。
    /// - Parameter actor: 「別のアカウントで」で、ほかのアカウントとして行うときの、そのアカウントの名前（`@username`）。
    public static func blockingDomain(_ domain: String, actor: String? = nil) -> Confirmation {
        .destructive(
            title: actor.map { String(localized: "\($0)で\(domain)をブロックしますか？", bundle: .module) } ?? String(localized: "\(domain)をブロックしますか？", bundle: .module),
            message: ModerationTexts.blockDomainMessage,
            action: String(localized: "ブロック", bundle: .module)
        )
    }

    // MARK: - リスト

    /// フォローしていない人をリストに足すときは、Mastodonのwebと同じく、フォローしてから足してよいか確かめる。
    /// - Parameter actor: 「別のアカウントで」で、ほかのアカウントとして行うときの、そのアカウントの名前（`@username`）。
    public static func followToList(acct: String, actor: String? = nil) -> Confirmation {
        Confirmation(title: actor.map { String(localized: "\($0)で@\(acct)をフォローしますか？", bundle: .module) } ?? String(localized: "@\(acct)をフォローしますか？", bundle: .module), message: String(localized: "リストに追加するにはフォローが必要です。", bundle: .module), buttons: [.cancel, Button(String(localized: "フォローしてリストに追加", bundle: .module), role: .default, choice: .proceed)])
    }

    /// リストを消すと、メンバーの設定も戻せないので確かめる。
    public static func deletingList(title: String) -> Confirmation {
        .destructive(title: String(localized: "リスト“\(title)”を削除しますか？", bundle: .module), message: String(localized: "メンバーの設定も削除され、元に戻せません。", bundle: .module), action: String(localized: "削除", bundle: .module))
    }

    // MARK: - 投稿

    /// 削除は元に戻せないので確かめる。
    public static var deleting: Confirmation {
        deleting(actor: nil)
    }

    /// - Parameter actor: ほかのアカウントとして削除するときの、そのアカウントの`@username`。タイトルの先頭に「〜で」と入れる。
    public static func deleting(actor: String?) -> Confirmation {
        .destructive(title: actor.map { String(localized: "\($0)で投稿を削除しますか？", bundle: .module) } ?? String(localized: "投稿を削除しますか？", bundle: .module), message: String(localized: "この操作は取り消せません。", bundle: .module), action: String(localized: "削除", bundle: .module))
    }

    /// 引用の取り消しは元に戻せないので確かめる。
    /// - Parameter acct: 引用した人のハンドル。
    public static func revokingQuote(by acct: String) -> Confirmation {
        .destructive(title: String(localized: "@\(acct)の引用を取り消しますか？", bundle: .module), message: String(localized: "この投稿からあなたの投稿が表示されなくなり、元に戻せません。", bundle: .module), action: String(localized: "取り消す", bundle: .module))
    }

    /// 予約の取り消しは元に戻せないので確かめる。
    public static var cancelingSchedule: Confirmation {
        .destructive(title: String(localized: "予約を取り消しますか？", bundle: .module), message: String(localized: "取り消した予約は投稿されず、元に戻せません。", bundle: .module), action: String(localized: "取り消す", bundle: .module))
    }

    /// 書きかけの投稿欄で`start`を始める前に、そのまま進むか、確かめるか、断るかを決める。
    /// 始める操作と下書きの状態の組み合わせは、ここだけで決める。画面は結果に従い、投稿欄のモデルの入口（`setReplyTarget`や`beginEditing`など）は、
    /// ここで進むと決めたものを受け付ける。別々に決めると、確かめずに進めたのにモデルが受け付けず、選択しても何も起きなくなるため。
    /// 下書き（共有されたものやクラッシュの報告）を入れるときは、下書きに足すかも選ぶので、`inserting(_:into:)`で決める。
    /// - Parameter now: 編集で、投票の締め切りまでの残りを見る今の日付。
    @MainActor
    public static func starting<Thumbnail>(_ start: ComposeStart, draft: ComposeModel<Thumbnail>, now: Date) -> ComposeStartDecision {
        // 送っている間は、失敗したときに再送できるよう下書きを残すので、どれも始められない。
        // 待てば済むので、アラートで操作を止めず、チップで伝える。
        guard !draft.isPosting else { return .waitUntilPosted }
        switch start {
        case .reply(let switchesAccount):
            return leaving(.reply, switchesAccount: switchesAccount, draft: draft).map { ComposeStartDecision(.confirm($0), leavesCurrentWork: true) } ?? ComposeStartDecision(.proceed)
        case .mention:
            return leaving(.mention, switchesAccount: true, draft: draft).map { ComposeStartDecision(.confirm($0), leavesCurrentWork: true) } ?? ComposeStartDecision(.proceed)
        case .quote(let switchesAccount):
            if let leaving = leaving(.quote, switchesAccount: switchesAccount, draft: draft) {
                // やめると投稿欄は空に戻るので、外す添付と投票は残らない。
                return ComposeStartDecision(.confirm(leaving), leavesCurrentWork: true)
            }
            return ComposeStartDecision(quoting(draft: draft).map { .confirm($0) } ?? .proceed)
        case .edit(let status, let actor):
            return ComposeStartDecision(editing(status, draft: draft, now: now, actor: actor))
        case .redraft(let status, let actor):
            return ComposeStartDecision(.confirm(redrafting(status, draft: draft, actor: actor)))
        case .rewrite:
            return ComposeStartDecision(rewriting(draft: draft).map { .confirm($0) } ?? .proceed)
        }
    }

    /// 返信、引用、メンションを始める前に、いましていることをやめてよいか確かめる。やめなくてよければ確かめない（nil）。
    /// 予約の再投稿は、同じアカウントのままなら返信先や引用元を付け替えて続けられるので、投稿するアカウントを切り替えるときだけ確認する。
    /// 予約は書いたアカウントのサーバーにあり、ほかのアカウントでは再投稿できないため。
    /// - Parameter switchesAccount: 投稿するアカウントを切り替えて始める。
    @MainActor
    private static func leaving<Thumbnail>(_ start: Interruption, switchesAccount: Bool, draft: ComposeModel<Thumbnail>) -> Confirmation? {
        if let confirmation = leavingEdit(start, draft: draft) { return confirmation }
        guard draft.rewritingSchedule != nil, switchesAccount else { return nil }
        return .destructive(title: start.leavingScheduleRewriteTitle, message: String(localized: "再投稿の内容は破棄されます。元の予約は残ります。", bundle: .module), action: String(localized: "再投稿をやめる", bundle: .module))
    }

    /// 編集か削除して再投稿している途中で返信か引用を選んだら、やめてよいか確かめる。どちらでもなければ確かめない（nil）。
    /// 返信と引用は書いた本文を残して返信先や引用元を付け替えるが、編集と再投稿の本文は元の投稿のもので、
    /// 再投稿では返信先と引用元を変えられないため、引き継がない。
    @MainActor
    private static func leavingEdit<Thumbnail>(_ start: Interruption, draft: ComposeModel<Thumbnail>) -> Confirmation? {
        if draft.editedStatus != nil {
            return .destructive(title: start.leavingEditTitle, message: discardedDraftMessage(draft), action: String(localized: "編集をやめる", bundle: .module))
        }
        guard draft.redraft != nil else { return nil }
        return .destructive(title: start.leavingRedraftTitle, message: discardedDraftMessage(draft), action: String(localized: "再投稿をやめる", bundle: .module))
    }

    /// 投稿欄でしている編集や再投稿をやめて始める操作。確認のタイトルを、操作ごとに文を丸ごと持つ。
    private enum Interruption {
        case reply
        case quote
        case mention

        var leavingEditTitle: String {
            switch self {
            case .reply: String(localized: "編集をやめて返信しますか？", bundle: .module)
            case .quote: String(localized: "編集をやめて引用しますか？", bundle: .module)
            case .mention: String(localized: "編集をやめてメンションしますか？", bundle: .module)
            }
        }

        var leavingRedraftTitle: String {
            switch self {
            case .reply: String(localized: "再投稿をやめて返信しますか？", bundle: .module)
            case .quote: String(localized: "再投稿をやめて引用しますか？", bundle: .module)
            case .mention: String(localized: "再投稿をやめてメンションしますか？", bundle: .module)
            }
        }

        var leavingScheduleRewriteTitle: String {
            switch self {
            case .reply: String(localized: "予約の再投稿をやめて返信しますか？", bundle: .module)
            case .quote: String(localized: "予約の再投稿をやめて引用しますか？", bundle: .module)
            case .mention: String(localized: "予約の再投稿をやめてメンションしますか？", bundle: .module)
            }
        }
    }

    /// 削除して再投稿している途中でラベルの×を選択したとき、元の投稿を削除した（かもしれない）なら、捨ててよいか確かめる。
    /// 削除する前は、元の投稿が残るので確かめない（nil）。
    @MainActor
    public static func discardingRedraft<Thumbnail>(draft: ComposeModel<Thumbnail>) -> Confirmation? {
        guard draft.redraft?.mayHaveDeleted == true else { return nil }
        return .destructive(title: String(localized: "再投稿をやめますか？", bundle: .module), message: discardedDraftMessage(draft), action: String(localized: "再投稿をやめる", bundle: .module))
    }

    /// ＋の「下書きを捨てる」で、捨てると失われる書いたものがあれば確かめる。なければ確かめない（nil）。
    /// 編集や再投稿の途中なら、それをやめることをタイトルとボタンにする。
    @MainActor
    public static func discardingDraft<Thumbnail>(draft: ComposeModel<Thumbnail>) -> Confirmation? {
        guard draft.hasWrittenContent else { return nil }
        if draft.editedStatus != nil {
            return .destructive(title: String(localized: "編集をやめますか？", bundle: .module), message: discardedDraftMessage(draft), action: String(localized: "編集をやめる", bundle: .module))
        }
        if draft.redraft != nil {
            return .destructive(title: String(localized: "再投稿をやめますか？", bundle: .module), message: discardedDraftMessage(draft), action: String(localized: "再投稿をやめる", bundle: .module))
        }
        if draft.rewritingSchedule != nil {
            return .destructive(title: String(localized: "予約の再投稿をやめますか？", bundle: .module), message: String(localized: "再投稿の内容は破棄されます。元の予約は残ります。", bundle: .module), action: String(localized: "再投稿をやめる", bundle: .module))
        }
        return .destructive(title: String(localized: "下書きを破棄しますか？", bundle: .module), message: discardedDraftMessage(draft), action: String(localized: "破棄", bundle: .module))
    }

    /// 送ると元の投稿を削除することと、書きかけの下書きがあれば破棄してよいかを確認してから、削除して再投稿し始める。
    /// 投票の票は投票の付いた投稿でだけ、固定が外れることはプロフィールに固定している投稿でだけ書く。
    /// - Parameter actor: ほかのアカウントとして再投稿するときの、そのアカウントの`@username`。タイトルの先頭に「〜で」と入れる。
    @MainActor
    private static func redrafting<Thumbnail>(_ status: Status, draft: ComposeModel<Thumbnail>, actor: String?) -> Confirmation {
        let discards = draft.hasWrittenContent
        var lines: [String] = []
        if discards {
            lines.append(discardedDraftMessage(draft))
        }
        lines.append(status.poll == nil
            ? String(localized: "再投稿すると元の投稿を削除します。お気に入り、ブーストはなくなり、元の投稿への返信はつながりを失います。", bundle: .module)
            : String(localized: "再投稿すると元の投稿を削除します。お気に入り、ブースト、投票の票はなくなり、元の投稿への返信はつながりを失います。", bundle: .module))
        if status.pinned {
            lines.append(String(localized: "プロフィールへの固定も外れます。", bundle: .module))
        }
        if let destination = StatusDraft.redraftedAudience(of: status).destination, destination.id == nil {
            lines.append(ComposeTexts.redraftDestinationLost(destination.kind))
        }
        let title = switch (actor, discards) {
        case let (actor?, true): String(localized: "\(actor)で下書きを破棄して再投稿しますか？", bundle: .module)
        case let (actor?, false): String(localized: "\(actor)で削除して再投稿しますか？", bundle: .module)
        case (nil, true): String(localized: "下書きを破棄して再投稿しますか？", bundle: .module)
        case (nil, false): String(localized: "削除して再投稿しますか？", bundle: .module)
        }
        return .destructive(
            title: title,
            message: lines.joined(separator: "\n"),
            action: discards ? String(localized: "破棄して再投稿", bundle: .module) : String(localized: "再投稿", bundle: .module)
        )
    }

    /// 下書きに添付か投票があれば、外してよいか確かめる。なければ確かめない（nil）。
    /// Mastodonは引用に添付と投票を付けられないため。本文は残す。
    @MainActor
    private static func quoting<Thumbnail>(draft: ComposeModel<Thumbnail>) -> Confirmation? {
        guard draft.hasQuoteConflicts else { return nil }
        let title = switch (!draft.attachments.isEmpty, draft.poll != nil) {
        case (true, true): String(localized: "添付ファイルと投票を外して引用しますか？", bundle: .module)
        case (true, false): String(localized: "添付ファイルを外して引用しますか？", bundle: .module)
        case (false, _): String(localized: "投票を外して引用しますか？", bundle: .module)
        }
        return .destructive(title: title, message: String(localized: "引用する投稿には添付ファイルや投票を付けられません。書いた本文は残ります。", bundle: .module), action: String(localized: "外して引用", bundle: .module))
    }

    /// 書きかけの下書きがあれば、捨ててよいか確かめてから、予約した投稿の再投稿を始める。なければ確かめない（nil）。
    @MainActor
    private static func rewriting<Thumbnail>(draft: ComposeModel<Thumbnail>) -> Confirmation? {
        guard draft.hasWrittenContent else { return nil }
        return .destructive(title: String(localized: "下書きを破棄して再投稿しますか？", bundle: .module), message: discardedDraftMessage(draft), action: String(localized: "破棄して再投稿", bundle: .module))
    }

    /// 書きかけの下書きがあれば破棄してよいかと、投票の付いた投稿なら締め切りがずれることを確認してから編集を始める。
    /// 投票の締め切りが近くて編集できなければ、そのことを知らせる。
    /// 選択されたあとも、聞いている間に締め切りが近づいていないかを`Status.canBeEdited(now:)`で確かめ直し、近づいていれば`RefusalText.cannotEdit`を知らせる。
    /// - Parameter actor: ほかのアカウントとして編集するときの、そのアカウントの`@username`。タイトルの先頭に「〜で」と入れる。
    @MainActor
    private static func editing<Thumbnail>(_ status: Status, draft: ComposeModel<Thumbnail>, now: Date, actor: String?) -> ConfirmationDecision<Proceed> {
        if let obstacle = status.editObstacle(now: now) { return .refuse(.cannotEdit(obstacle)) }
        let discards = draft.hasWrittenContent
        let hasPoll = status.poll != nil
        guard discards || hasPoll else { return .proceed }
        var lines: [String] = []
        if discards {
            lines.append(discardedDraftMessage(draft))
        }
        if hasPoll {
            lines.append(String(localized: "投票はそのまま残りますが、締め切りは送った時点から数え直すため少しずれます。", bundle: .module))
        }
        let title = switch (actor, discards) {
        case let (actor?, true): String(localized: "\(actor)で下書きを破棄して編集しますか？", bundle: .module)
        case let (actor?, false): String(localized: "\(actor)で投票の付いた投稿を編集しますか？", bundle: .module)
        case (nil, true): String(localized: "下書きを破棄して編集しますか？", bundle: .module)
        case (nil, false): String(localized: "投票の付いた投稿を編集しますか？", bundle: .module)
        }
        return .confirm(Confirmation(
            title: title,
            message: lines.joined(separator: "\n"),
            buttons: [.cancel, Button(discards ? String(localized: "破棄して編集", bundle: .module) : String(localized: "編集", bundle: .module), role: discards ? .destructive : .default, choice: .proceed)]
        ))
    }

    @MainActor
    private static func discardedDraftMessage<Thumbnail>(_ draft: ComposeModel<Thumbnail>) -> String {
        if draft.editedStatus != nil { return String(localized: "編集中の内容は破棄されます。", bundle: .module) }
        switch draft.redraft?.deletion {
        case .pending: return String(localized: "再投稿の内容は破棄されます。元の投稿は残ります。", bundle: .module)
        case .uncertain: return String(localized: "再投稿の内容は破棄されます。元の投稿は削除したかもしれず、その場合は戻せません。", bundle: .module)
        case .done: return String(localized: "再投稿の内容は破棄されます。元の投稿は削除したため戻せません。", bundle: .module)
        case nil: return String(localized: "書きかけの下書きは破棄されます。", bundle: .module)
        }
    }
}

/// 渡された下書きを、投稿欄の下書きにどう入れるか。
public enum DraftInsertionChoice: Hashable, Sendable {
    /// 下書きの後ろに足す。
    case append
    /// 下書きを捨てて、渡された下書きで書き始める。
    case discardAndWrite
    /// 入れずに閉じる。受け取ったメディアを片付けるため、キャンセルでも選ぶ。
    case cancel
}

extension Confirmation where Choice == DraftInsertionChoice {
    /// 下書き（共有された文やメディア、クラッシュの報告など）を投稿欄に入れる前に、投稿欄が空の状態でなければ、足すか、捨てて書き始めるかを聞く。
    /// 足せない組み合わせなら、理由を添えて、捨てて書き始めるかだけを聞く。空の状態で足せるなら聞かずに足す。決まりはdocs/compose.mdの「下書きを入れる」にある。
    /// 投稿を送っている間は、送り終えて下書きを空に戻すときに一緒に消えるので、書き始めない。
    @MainActor
    public static func inserting<Thumbnail>(_ incoming: StatusDraft, into draft: ComposeModel<Thumbnail>) -> ConfirmationDecision<DraftInsertionChoice> {
        guard !draft.isPosting else { return .refuse(.insertingWhilePosting) }
        let obstacle = draft.appendingObstacle(incoming)
        guard draft.canDiscardDraft || obstacle != nil else { return .proceed }
        let isEditing = draft.editedStatus != nil
        let discardButton = Button(isEditing ? String(localized: "編集をやめて書き始める", bundle: .module) : String(localized: "下書きを破棄して書き始める", bundle: .module), role: .destructive, choice: .discardAndWrite)
        let cancelButton = Button(String(localized: "キャンセル", bundle: .module), role: .cancel, choice: .cancel)
        let title = isEditing ? String(localized: "編集中の投稿があります", bundle: .module) : String(localized: "投稿欄に下書きがあります", bundle: .module)
        guard let obstacle else {
            return .confirm(Confirmation(
                title: title,
                message: isEditing
                    ? String(localized: "編集中の投稿に追加するか、編集をやめて書き始めるかを選んでください。", bundle: .module)
                    : String(localized: "下書きに追加するか、下書きを破棄して書き始めるかを選んでください。", bundle: .module),
                buttons: [Button(isEditing ? String(localized: "編集中の投稿に追加", bundle: .module) : String(localized: "下書きに追加", bundle: .module), role: .default, choice: .append), discardButton, cancelButton]
            ))
        }
        let question = isEditing ? String(localized: "編集をやめて書き始めますか？", bundle: .module) : String(localized: "下書きを破棄して書き始めますか？", bundle: .module)
        return .confirm(Confirmation(
            title: title,
            message: String(localized: "\(obstacle.reason(isEditing: isEditing))\(question)", bundle: .module, comment: "下書きに足せない理由の文に、捨てて書き始めるかを聞く文を続けたもの。"),
            buttons: [discardButton, cancelButton]
        ))
    }
}

extension DraftMergeObstacle {
    /// - Parameter isEditing: 足す先が編集中の投稿。そうでなければ下書き。
    func reason(isEditing: Bool) -> String {
        switch self {
        case .editingVisibility: String(localized: "編集では公開範囲を変更できません。", bundle: .module, comment: "下書きに足せない理由。")
        case .editingTarget: String(localized: "編集では返信先や引用元を変更できません。", bundle: .module, comment: "下書きに足せない理由。")
        case .editingPoll: String(localized: "編集では投票を追加できません。", bundle: .module, comment: "下書きに足せない理由。")
        case .editingSchedule: String(localized: "編集では予約できません。", bundle: .module, comment: "下書きに足せない理由。")
        case .replyAndQuote: String(localized: "返信と引用は同時にできません。", bundle: .module, comment: "下書きに足せない理由。")
        case .quoteWithMediaOrPoll: String(localized: "引用する投稿にはメディアや投票を付けられません。", bundle: .module, comment: "下書きに足せない理由。")
        case .mediaAndPoll: String(localized: "メディアと投票は同時に付けられません。", bundle: .module, comment: "下書きに足せない理由。")
        case .differs(let item):
            isEditing
                ? String(localized: "編集中の投稿と\(item.title)が違います。", bundle: .module, comment: "下書きに足せない理由。入れる下書きと違う項目の名前（「注意書き」「返信先」など）を入れる。")
                : String(localized: "下書きと\(item.title)が違います。", bundle: .module, comment: "下書きに足せない理由。入れる下書きと違う項目の名前（「注意書き」「返信先」など）を入れる。")
        }
    }
}

extension DraftMergeObstacle.Item {
    var title: String {
        switch self {
        case .spoilerText: String(localized: "注意書き", bundle: .module)
        case .inReplyTo: String(localized: "返信先", bundle: .module)
        case .quotedStatus: String(localized: "引用元", bundle: .module)
        case .poll: String(localized: "投票", bundle: .module)
        case .scheduledAt: String(localized: "予約の日時", bundle: .module)
        case .language: String(localized: "言語", bundle: .module)
        case .quotePolicy: String(localized: "引用できる人", bundle: .module)
        case .destination: String(localized: "送り先", bundle: .module)
        }
    }
}

extension RefusalText {
    /// メニューを出してから編集を始めるまでに、投票の締め切りまで5分を切ったか、締め切ったとき。
    public static func cannotEdit(_ obstacle: Status.EditObstacle) -> RefusalText {
        switch obstacle {
        case .pollClosed: RefusalText(title: String(localized: "編集できません", bundle: .module), message: String(localized: "投票を締め切ったため、この投稿は編集できません。", bundle: .module))
        case .pollTooClose: RefusalText(title: String(localized: "編集できません", bundle: .module), message: String(localized: "投票の締め切りまで5分を切ったため、この投稿は編集できません。", bundle: .module))
        }
    }

    static let sharedMediaFailureTitle = String(localized: "共有されたメディアを添付できませんでした", bundle: .module, comment: "共有されたメディアを添付できなかったときのタイトル。")

    /// 共有拡張が受け取ったファイルが、もう消えていたとき。同じURLを開き直したときなど。
    public static let sharedMediaGone = RefusalText(title: sharedMediaFailureTitle, message: String(localized: "もう一度共有してください。", bundle: .module))

    /// 書き始めてサーバーの設定を読み終えても、下書きに共有されたメディアを足せなかったとき。足せない理由を出す。
    @MainActor
    public static func sharedMediaUnattachable<Thumbnail>(draft: ComposeModel<Thumbnail>) -> RefusalText {
        let message = switch MediaUnattachableReason(draft) {
        case .posting: String(localized: "投稿を送っている間は添付できません。送り終えてからもう一度共有してください。", bundle: .module)
        case .quoting: String(localized: "引用する投稿には添付できません。引用をやめてからもう一度共有してください。", bundle: .module)
        case .poll: String(localized: "投票の付いた投稿には添付できません。投票を外してからもう一度共有してください。", bundle: .module)
        case .instanceNotLoaded: String(localized: "サーバーの設定を読み込めませんでした。もう一度共有してください。", bundle: .module)
        }
        return RefusalText(title: sharedMediaFailureTitle, message: message)
    }

    /// 画面にドロップしたメディアを、書き始めてサーバーの設定を読み終えても、下書きに足せなかったとき。足せない理由を出す。
    @MainActor
    public static func droppedMediaUnattachable<Thumbnail>(draft: ComposeModel<Thumbnail>) -> RefusalText {
        let message = switch MediaUnattachableReason(draft) {
        case .posting: String(localized: "投稿を送っている間は添付できません。送り終えてからもう一度ドロップしてください。", bundle: .module)
        case .quoting: String(localized: "引用する投稿には添付できません。引用をやめてからもう一度ドロップしてください。", bundle: .module)
        case .poll: String(localized: "投票の付いた投稿には添付できません。投票を外してからもう一度ドロップしてください。", bundle: .module)
        case .instanceNotLoaded: String(localized: "サーバーの設定を読み込めませんでした。もう一度ドロップしてください。", bundle: .module)
        }
        return RefusalText(title: String(localized: "ドロップしたメディアを添付できませんでした", bundle: .module), message: message)
    }

    /// 下書きにメディアを足せない理由。
    private enum MediaUnattachableReason {
        case posting
        case quoting
        case poll
        case instanceNotLoaded

        @MainActor
        init<Thumbnail>(_ draft: ComposeModel<Thumbnail>) {
            self = if draft.isPosting { .posting } else if draft.isQuoting { .quoting } else if draft.poll != nil { .poll } else { .instanceNotLoaded }
        }
    }

    /// 投稿を送っている間に、下書きを入れようとしたとき。
    public static let insertingWhilePosting = RefusalText(title: String(localized: "書き始められませんでした", bundle: .module), message: String(localized: "投稿を送っている間は書き始められません。送り終えてからもう一度お試しください。", bundle: .module))

    /// 再読み込みして確かめたら、引用できない投稿だったとき。
    /// - Parameter followersOnly: フォロワーだけが引用できる投稿。そうでなければ、投稿者が引用を許していない。
    public static func quoteDenied(followersOnly: Bool) -> RefusalText {
        RefusalText(title: String(localized: "この投稿は引用できません", bundle: .module), message: followersOnly ? String(localized: "フォロワーだけが引用できる投稿です。", bundle: .module) : String(localized: "投稿者が引用を許していない投稿です。", bundle: .module))
    }
}

extension FollowState {
    /// プロフィールのフォローのボタンを選択したときに送る変更。フォローしていなければフォローし、
    /// フォローしているか承認を待っていれば、外すか取り消す。ボタンを出さない状態ではnil。
    public var toggleChange: UserRelationChange? {
        switch self {
        case .notFollowing: .follow
        case .following: .unfollow
        case .requested: .cancelFollowRequest
        case .myself, .unknown, .loadFailed, .blocked, .moved: nil
        }
    }
}
