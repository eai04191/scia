public import Foundation
import os

/// 投稿欄で返信、引用、編集、再投稿などを始める手順。どの操作も、選択したらここを通す。
///
/// 選択した操作のうち、最後のものだけを始める。引用できるかの確認と、編集と再投稿の元の本文は応答を待つので、待つ間に別の操作を選択したら前の操作を止め、始めず、断りも失敗も伝えない。
/// 書いている下書きに文やメディアを足すだけなら、止めない。
/// 編集と再投稿は、元の本文を読んでから確かめる。先に聞くと、読む間に書いたものを、聞かずに捨ててしまうため。
///
/// 投稿欄を変えるのは、どの操作でもUIが`begin`で行う（`ComposeModel`の`setReplyTarget`や`beginEditing`を呼び、投稿欄を開く）。
@MainActor
public final class ComposeStarter<Thumbnail: Sendable> {
    /// 始めるまでに、UIが画面に出すもの。
    public struct Screen {
        let confirm: @MainActor (_ confirmation: Confirmation<Proceed>, _ proceed: @escaping @MainActor () -> Void) -> Void
        let chooseInsertion: @MainActor (_ confirmation: Confirmation<DraftInsertionChoice>, _ choose: @escaping @MainActor (DraftInsertionChoice) -> Void) -> Void
        let refuse: @MainActor (RefusalText) -> Void
        let showNotice: @MainActor (Notice) -> Void
        let showFailure: @MainActor (Failure) -> Void
        let openComposer: @MainActor () -> Void
        let willResetComposer: @MainActor () -> Void

        /// - Parameters:
        ///   - confirm: 確認を出し、進むボタンが選択されたら`proceed`を呼ぶ。
        ///   - chooseInsertion: 渡された下書きの入れ方を聞き、選択されたものを`choose`に渡す。キャンセルも渡す。
        ///   - refuse: 始められない理由をアラートで伝える。
        ///   - showNotice: 数秒で消えるチップを出す。
        ///   - showFailure: 応答を読めなかったか、選択したアカウントからログアウトしていて、始められなかったことを伝える。
        ///   - openComposer: 編集か再投稿の途中の投稿がもう一度選択されたので、投稿欄を開く。
        ///   - willResetComposer: 編集や再投稿をやめて、投稿欄を空に戻す直前に呼ぶ。開いているピッカーを閉じるなど、画面の側の片づけをする。
        public init(
            confirm: @escaping @MainActor (_ confirmation: Confirmation<Proceed>, _ proceed: @escaping @MainActor () -> Void) -> Void,
            chooseInsertion: @escaping @MainActor (_ confirmation: Confirmation<DraftInsertionChoice>, _ choose: @escaping @MainActor (DraftInsertionChoice) -> Void) -> Void,
            refuse: @escaping @MainActor (RefusalText) -> Void,
            showNotice: @escaping @MainActor (Notice) -> Void,
            showFailure: @escaping @MainActor (Failure) -> Void,
            openComposer: @escaping @MainActor () -> Void,
            willResetComposer: @escaping @MainActor () -> Void
        ) {
            self.confirm = confirm
            self.chooseInsertion = chooseInsertion
            self.refuse = refuse
            self.showNotice = showNotice
            self.showFailure = showFailure
            self.openComposer = openComposer
            self.willResetComposer = willResetComposer
        }
    }

    /// 始められなかったこと。
    public struct Failure {
        /// 見出し。ほかのアカウントとして始めるときは、どのアカウントかを先頭に付ける。
        public let title: String
        public let error: any Error
        /// 「最近の失敗」に残す投稿。ほかのアカウントとして始めるときも、今のアカウントから見た投稿。メンションのように投稿がなければnil。
        public let status: Status?
        /// 「別のアカウントで」で始めるときの、そのアカウント。今のアカウントならnil。
        public let account: OtherAccount?
    }

    private let composer: ComposeModel<Thumbnail>
    private let session: AccountSession
    private let accounts: SignedInAccounts
    private let tasks: TaskScope
    private let now: () -> Date
    private let screen: Screen
    private let willLoad: (@Sendable () async throws -> Void)?
    private let lookup: LatestLookup
    private let logger = SciaLog.logger(category: "compose")

    /// - Parameters:
    ///   - composer: 始める投稿欄。
    ///   - session: ウィンドウのアカウント。
    ///   - accounts: ログインしているアカウント。「別のアカウントで」で選択したアカウントからログアウトしていれば、始めない。
    ///   - tasks: 応答を待つ間の所有者。閉じたら待つのをやめる。
    ///   - now: 投票の締め切りが近くて編集できないかを決める今の日付。
    ///   - slowAfter: 待ち始めてから長引いたとみなすまでの時間（`onSlowChange`）。
    ///   - willLoad: 応答を待つ前に行う処理。動きを確かめるために、待つ間を長くするときに渡す。
    public init(
        composer: ComposeModel<Thumbnail>,
        session: AccountSession,
        accounts: SignedInAccounts,
        tasks: TaskScope,
        clock: any Clock<Duration> = SystemTime.clock,
        now: @escaping () -> Date = { SystemTime.now() },
        screen: Screen,
        willLoad: (@Sendable () async throws -> Void)? = nil,
        slowAfter: @escaping @MainActor () -> Duration
    ) {
        self.composer = composer
        self.session = session
        self.accounts = accounts
        self.tasks = tasks
        self.now = now
        self.screen = screen
        self.willLoad = willLoad
        lookup = LatestLookup(clock: clock) { slowAfter() }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
    }

    /// 応答を待つのが長引いているか。
    public var isSlow: Bool { lookup.isSlow }

    /// `isSlow`が変わったときに呼ぶ。待っていることを知らせるチップを出し入れするのに使う。待つのを止めたときも呼ぶ。
    public var onSlowChange: ((Bool) -> Void)? {
        get { lookup.onSlowChange }
        set { lookup.onSlowChange = newValue }
    }

    /// 返信を始める。
    /// - Parameters:
    ///   - account: 「別のアカウントで」で始めるときの、そのアカウント。
    ///   - original: `account`で始めるときの、今のアカウントから見た投稿。
    public func reply(as account: OtherAccount? = nil, original: Status? = nil, _ begin: @escaping @MainActor () -> Void) {
        lookup.cancel()
        start(.reply(switchesAccount: account != nil), as: account, original: original, begin)
    }

    /// ほかのアカウントに切り替えて、メンションを入れて書き始める。今のアカウントのメンションは、書いている下書きに足すだけなので通さない。
    public func mention(as account: OtherAccount, _ begin: @escaping @MainActor () -> Void) {
        lookup.cancel()
        start(.mention, as: account, original: nil, begin)
    }

    /// 予約した投稿の再投稿を始める。
    public func rewrite(_ begin: @escaping @MainActor () -> Void) {
        lookup.cancel()
        start(.rewrite, as: nil, original: nil, begin)
    }

    /// 引用を始める。自分が引用できるかが分かっていれば、すぐ始める。公開とハッシュタグのストリーミングで届いた投稿は、
    /// ログインしていない人向けの形で届き、引用できるかが分からないので、再読み込みして確かめてから始める。引用できなければ、理由を伝える。
    /// - Parameters:
    ///   - account: 「別のアカウントで」で始めるときの、そのアカウント。`status`はそのアカウントのサーバーで探した投稿なので、引用できるかは分かっている。
    ///   - original: `account`で始めるときの、今のアカウントから見た投稿。
    public func quote(_ status: Status, as account: OtherAccount? = nil, original: Status? = nil, _ begin: @escaping @MainActor () -> Void) {
        lookup.cancel()
        let start = ComposeStart.quote(switchesAccount: account != nil)
        let quotes = session.capabilities.quotes
        let myAccountID = session.credential.accountID
        guard account == nil, quotes.availability(of: status, myAccountID: myAccountID) == .unverified else {
            self.start(start, as: account, original: original, begin)
            return
        }
        let client = session.client
        let id = status.displayed.id
        load { try await client.status(id) } completion: { [weak self] result in
            guard let self else { return }
            switch result.map({ quotes.availability(of: $0, myAccountID: myAccountID) }) {
            case .success(.automatic), .success(.manual):
                self.start(start, as: nil, original: nil, begin)
            case .success(.denied(let followersOnly)):
                screen.refuse(.quoteDenied(followersOnly: followersOnly))
            case .success(.unverified), .success(nil):
                screen.refuse(.quoteDenied(followersOnly: false))
            case .failure(let error):
                fail(start, error: error, status: status, account: nil)
            }
        }
    }

    /// 編集の元の本文を読み、読めたら確かめてから編集を始める。同じ投稿を編集している途中なら、再読み込みせずに投稿欄を開く。
    /// - Parameters:
    ///   - account: 投稿を書いたほかのアカウント。今のアカウントならnil。
    ///   - original: `account`で編集するときの、今のアカウントから見た投稿。
    ///   - begin: 読んだ本文を渡して呼ぶ。
    public func edit(_ status: Status, as account: OtherAccount? = nil, original: Status? = nil, _ begin: @escaping @MainActor (StatusSource) -> Void) {
        lookup.cancel()
        let target = status.displayed
        if composer.editedStatus?.id == target.id, isWriting(as: account) {
            screen.openComposer()
            return
        }
        let start = ComposeStart.edit(target, actor: account?.actor)
        let client = client(for: account)
        load { try await client.statusSource(target.id) } completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let source):
                self.start(start, as: account, original: original) { [weak self] in
                    guard let self else { return }
                    // 聞いている間に締め切りが近づいたら、投票なしで送って投票を消さないよう、編集を始めない。
                    if let obstacle = target.editObstacle(now: now()) {
                        screen.refuse(.cannotEdit(obstacle))
                    } else {
                        begin(source)
                    }
                }
            case .failure(let error):
                fail(start, error: error, status: original ?? status, account: account)
            }
        }
    }

    /// 再投稿の元の本文を読み、読めたら、送ると元の投稿を削除することを確かめてから再投稿を始める。同じ投稿を再投稿している途中なら、再読み込みせずに投稿欄を開く。
    /// - Parameters:
    ///   - account: 投稿を書いたほかのアカウント。今のアカウントならnil。
    ///   - original: `account`で再投稿するときの、今のアカウントから見た投稿。
    ///   - begin: 読んだ本文と、`account`のサーバーの上限を渡して呼ぶ。上限は、投票の締め切りをそのサーバーで選べるものにするために使う。読めないか、今のアカウントならnil。
    public func redraft(_ status: Status, as account: OtherAccount? = nil, original: Status? = nil, _ begin: @escaping @MainActor (StatusSource, InstanceConfiguration?) -> Void) {
        lookup.cancel()
        let target = status.displayed
        if composer.redraft?.status.id == target.id, isWriting(as: account) {
            screen.openComposer()
            return
        }
        let start = ComposeStart.redraft(target, actor: account?.actor)
        let client = client(for: account)
        let signedIn = account.map { accounts.account($0.credential) }
        load { (try await client.statusSource(target.id), await signedIn?.composeDefaults().configuration) } completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (source, configuration)):
                self.start(start, as: account, original: original) { begin(source, configuration) }
            case .failure(let error):
                fail(start, error: error, status: original ?? status, account: account)
            }
        }
    }

    /// 渡された下書き（共有された文やメディア、クラッシュの報告など）を投稿欄に入れる。投稿欄が空の状態でなければ、足すか、捨てて書き始めるかを聞く。決まりはdocs/compose.mdの「下書きを入れる」にある。
    /// 前に選択した操作は、渡された下書きがそのまま新しい下書きになるとき（空の投稿欄に入れる、今の下書きを捨てて入れる）と、返信先か引用元の付いたものを入れるときに止める。
    /// - Parameters:
    ///   - write: 入れるときに呼ぶ。`replacing`なら、今の下書きを捨ててから入れる（`ComposeModel.insert(_:media:replacing:)`）。
    ///   - cancel: 入れないときに呼ぶ。送っている間で断ったときも呼ぶ。
    public func insert(_ incoming: StatusDraft, write: @escaping @MainActor (_ replacing: Bool) -> Void, cancel: @escaping @MainActor () -> Void = {}) {
        let lookup = lookup
        switch Confirmation.inserting(incoming, into: composer) {
        case .proceed:
            lookup.cancel()
            write(false)
        case .refuse(let text):
            cancel()
            screen.refuse(text)
        case .confirm(let confirmation):
            screen.chooseInsertion(confirmation) { choice in
                switch choice {
                case .append:
                    if incoming.inReplyToID != nil || incoming.quotedStatusID != nil {
                        lookup.cancel()
                    }
                    write(false)
                case .discardAndWrite:
                    lookup.cancel()
                    write(true)
                case .cancel:
                    cancel()
                }
            }
        }
    }

    /// `start`を、そのまま始めるか、確かめてから始めるか、始められないと伝える。
    private func start(_ start: ComposeStart, as account: OtherAccount?, original: Status?, _ begin: @escaping @MainActor () -> Void) {
        guard canStart(start, as: account, original: original) else { return }
        switch Confirmation.starting(start, draft: composer, now: now()) {
        case .proceed:
            begin()
        case .refuse(let text):
            screen.refuse(text)
        case .waitUntilPosted:
            screen.showNotice(.startWhilePosting)
        case .confirm(let confirmation, let leavesCurrentWork):
            screen.confirm(confirmation) { [weak self] in
                guard let self, canStart(start, as: account, original: original) else { return }
                if leavesCurrentWork {
                    // 送っている間はやめず、始めもしない。送り終えれば空に戻るので、そのあと選び直してもらう。
                    guard !composer.isPosting else { return }
                    screen.willResetComposer()
                    composer.reset()
                }
                begin()
            }
        }
    }

    /// `account`として書き始められるか。メニューや確認を出している間にログアウトしていれば、投稿欄に触れずに伝える。
    private func canStart(_ start: ComposeStart, as account: OtherAccount?, original: Status?) -> Bool {
        guard let account, !accounts.isSignedIn(account.credential.id) else { return true }
        fail(start, error: RemovedAccount(handle: account.credential.handle), status: original, account: account)
        return false
    }

    private func fail(_ start: ComposeStart, error: any Error, status: Status?, account: OtherAccount?) {
        logger.error("compose start failed: \(SciaLog.describe(error), privacy: .public)")
        screen.showFailure(Failure(title: OtherAccountTexts.title(start.failureTitle, handle: account?.credential.handle), error: error, status: status, account: account))
    }

    private func isWriting(as account: OtherAccount?) -> Bool {
        composer.otherAccount?.id == account?.credential.id
    }

    private func client(for account: OtherAccount?) -> MastodonClient {
        account.map { accounts.account($0.credential).client } ?? session.client
    }

    private func load<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value, completion: @escaping @MainActor (Result<Value, any Error>) -> Void) {
        guard !tasks.isClosed else { return }
        let willLoad = willLoad
        lookup.start(.action) {
            try await willLoad?()
            return try await work()
        } isStillWanted: {
            true
        } completion: { result in
            completion(result)
        }
    }
}
