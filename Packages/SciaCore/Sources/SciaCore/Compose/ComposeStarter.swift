public import Foundation
import os

/// 投稿欄で返信、引用、編集、再投稿などを始める手順。どの操作も、選択したらここを通す。
///
/// 引用できるかの確認と、編集と再投稿の元の本文は応答を待つ。待つ間に別の操作を選択したら、後から選択したほうを優先する。
/// - 後の操作が始まったら、前の操作は止める。始めず、断りも失敗も伝えない。
/// - 後の操作が始まるかがまだ決まらない（応答を待っているか、確認を出している）間に前の操作の応答が届いたら、決まるまで続きを待たせる。後の操作が始まらなければ続ける。
/// - 前の操作が読めないか断られたら、後の操作が決まるのを待たずに伝える。
/// - 共有されたメディアは、付けられるかが決まるまで時間がかかるので、その間に前の操作の応答が届いたら待たせずに始める。先に付いたら、まだ始まっていない前の操作を止める。
///
/// 選択しただけで始めなかったとき（確認でキャンセルした、送信中で始められない、渡された下書きを入れられなかったなど）と、書いている下書きに文やメディアを足すだけのときは、前の操作を止めない。
/// 編集と再投稿は、元の本文を読んでから確かめる。先に聞くと、読む間に書いたものを、聞かずに捨ててしまうため。
///
/// 投稿欄を変えるのは、どの操作でもUIが`begin`で行う（`ComposeModel`の`setReplyTarget`や`beginEditing`を呼び、投稿欄を開く）。
@MainActor
public final class ComposeStarter<Thumbnail: Sendable> {
    /// 始めるまでに、UIが画面に出すもの。
    public struct Screen {
        let confirm: @MainActor (_ confirmation: Confirmation<Proceed>, _ answer: @escaping @MainActor (_ proceeds: Bool) -> Void) -> Void
        let chooseInsertion: @MainActor (_ confirmation: Confirmation<DraftInsertionChoice>, _ choose: @escaping @MainActor (DraftInsertionChoice) -> Void) -> Void
        let refuse: @MainActor (RefusalText) -> Void
        let showNotice: @MainActor (Notice) -> Void
        let showFailure: @MainActor (ActionFailure) -> Void
        let openComposer: @MainActor () -> Void
        let willResetComposer: @MainActor () -> Void

        /// - Parameters:
        ///   - confirm: 確認を出し、閉じたら、進むボタンが選択されたかを`answer`に必ず1回渡す。ボタンを選択せずに閉じられたときも渡す。
        ///   - chooseInsertion: 渡された下書きの入れ方を聞き、閉じたら、選択されたものを`choose`に必ず1回渡す。ボタンを選択せずに閉じられたときは、キャンセルを渡す。
        ///   - refuse: 始められない理由をアラートで伝える。
        ///   - showNotice: 数秒で消えるチップを出す。
        ///   - showFailure: 応答を読めなかったか、選択したアカウントからログアウトしていて、始められなかったことを伝える。
        ///   - openComposer: 編集か再投稿の途中の投稿がもう一度選択されたので、投稿欄を開く。
        ///   - willResetComposer: 編集や再投稿をやめて、投稿欄を空に戻す直前に呼ぶ。開いているピッカーを閉じるなど、画面の側の片づけをする。
        public init(
            confirm: @escaping @MainActor (_ confirmation: Confirmation<Proceed>, _ answer: @escaping @MainActor (_ proceeds: Bool) -> Void) -> Void,
            chooseInsertion: @escaping @MainActor (_ confirmation: Confirmation<DraftInsertionChoice>, _ choose: @escaping @MainActor (DraftInsertionChoice) -> Void) -> Void,
            refuse: @escaping @MainActor (RefusalText) -> Void,
            showNotice: @escaping @MainActor (Notice) -> Void,
            showFailure: @escaping @MainActor (ActionFailure) -> Void,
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

    /// 選択されて、始まるかがまだ決まっていない操作。
    @MainActor
    private final class PendingStart {
        /// 応答を待つ処理。応答が届いたあとと、待たずに始める操作ではnil。
        var loading: Task<Void, Never>?
        /// 応答を待つのが長引いたとみなすまでの待ち。
        var slowTimer: Task<Void, Never>?
        /// 応答が届いたあとの続き。
        var resume: (@MainActor () -> Void)?
        /// 確認を出していて、まだ答えられていないか。
        var isAsking = false
    }

    private let composer: ComposeModel<Thumbnail>
    private let session: AccountSession
    private let accounts: SignedInAccounts
    private let tasks: TaskScope
    private let clock: any Clock<Duration>
    private let now: () -> Date
    private let screen: Screen
    private let willLoad: (@Sendable () async throws -> Void)?
    private let slowAfter: @MainActor () -> Duration
    /// 始まるかがまだ決まっていない操作。選択した順に並べる。
    private var pending: [PendingStart] = []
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
        self.clock = clock
        self.now = now
        self.screen = screen
        self.willLoad = willLoad
        self.slowAfter = slowAfter
        tasks.onClose { [weak self] in
            guard let self else { return }
            stop(pending)
        }
    }

    /// 応答を待っている操作の数。
    var loadingCount: Int { pending.count { $0.loading != nil } }

    /// 応答を待つのが長引いているか。長引いた操作の応答が届いても、ほかの操作の応答を待っている間は戻さない。
    /// 前の操作の応答だけが届いたときに戻すと、画面が何も変わらないまま、チップが消えてまた出るため。
    public private(set) var isSlow = false {
        didSet {
            if isSlow != oldValue { onSlowChange?(isSlow) }
        }
    }

    /// `isSlow`が変わったときに呼ぶ。待っていることを知らせるチップを出し入れするのに使う。待つのを止めたときも呼ぶ。
    public var onSlowChange: ((Bool) -> Void)?

    /// 返信を始める。
    public func reply(as account: ActingAccount, _ begin: @escaping @MainActor () -> Void) {
        start(select(), .reply(switchesAccount: account.other != nil), as: account, begin)
    }

    /// ほかのアカウントに切り替えて、メンションを入れて書き始める。今のアカウントのメンションは、書いている下書きに足すだけなので通さない。
    public func mention(as account: OtherAccount, _ begin: @escaping @MainActor () -> Void) {
        start(select(), .mention, as: .other(account, original: nil), begin)
    }

    /// 予約した投稿の再投稿を始める。
    public func rewrite(_ begin: @escaping @MainActor () -> Void) {
        start(select(), .rewrite, as: .current, begin)
    }

    /// 引用を始める。自分が引用できるかが分かっていれば、すぐ始める。公開とハッシュタグのストリーミングで届いた投稿は、
    /// ログインしていない人向けの形で届き、引用できるかが分からないので、再読み込みして確かめてから始める。引用できなければ、理由を伝える。
    /// - Parameter account: ほかのアカウントなら、`status`はそのアカウントのサーバーで探した投稿なので、引用できるかは分かっている。
    public func quote(_ status: Status, as account: ActingAccount, _ begin: @escaping @MainActor () -> Void) {
        let start = ComposeStart.quote(switchesAccount: account.other != nil)
        let quotes = session.capabilities.quotes
        let myAccountID = session.credential.accountID
        guard account.other == nil, quotes.availability(of: status, myAccountID: myAccountID) == .unverified else {
            self.start(select(), start, as: account, begin)
            return
        }
        let client = session.client
        let id = status.displayed.id
        load(for: start, of: status, as: account) {
            try await client.status(id)
        } refusal: { reloaded in
            switch quotes.availability(of: reloaded, myAccountID: myAccountID) {
            case .automatic, .manual: nil
            case .denied(let followersOnly): .quoteDenied(followersOnly: followersOnly)
            case .unverified, nil: .quoteDenied(followersOnly: false)
            }
        } begin: { _ in
            begin()
        }
    }

    /// 編集の元の本文を読み、読めたら確かめてから編集を始める。同じ投稿を編集している途中なら、再読み込みせずに投稿欄を開く。
    /// - Parameters:
    ///   - account: 投稿を書いたアカウント。
    ///   - begin: 読んだ本文を渡して呼ぶ。
    public func edit(_ status: Status, as account: ActingAccount, _ begin: @escaping @MainActor (StatusSource) -> Void) {
        let target = status.displayed
        if composer.editedStatus?.id == target.id, isWriting(as: account) {
            screen.openComposer()
            return
        }
        let client = client(for: account)
        load(for: .edit(target, actor: account.other?.actor), of: status, as: account, { try await client.statusSource(target.id) }, begin: begin)
    }

    /// 再投稿の元の本文を読み、読めたら、送ると元の投稿を削除することを確かめてから再投稿を始める。同じ投稿を再投稿している途中なら、再読み込みせずに投稿欄を開く。
    /// - Parameters:
    ///   - account: 投稿を書いたアカウント。
    ///   - begin: 読んだ本文と、`account`のサーバーの上限を渡して呼ぶ。上限は、投票の締め切りをそのサーバーで選べるものにするために使う。読めないか、ウィンドウのアカウントならnil。
    public func redraft(_ status: Status, as account: ActingAccount, _ begin: @escaping @MainActor (StatusSource, InstanceConfiguration?) -> Void) {
        let target = status.displayed
        if composer.redraft?.status.id == target.id, isWriting(as: account) {
            screen.openComposer()
            return
        }
        let client = client(for: account)
        let signedIn = account.other.map { accounts.account($0.credential) }
        load(for: .redraft(target, actor: account.other?.actor), of: status, as: account) {
            (source: try await client.statusSource(target.id), configuration: await signedIn?.composeDefaults().configuration)
        } begin: { loaded in
            begin(loaded.source, loaded.configuration)
        }
    }

    /// 渡された下書き（共有された文、クラッシュの報告など）を投稿欄に入れる。投稿欄が空の状態でなければ、足すか、捨てて書き始めるかを聞く。決まりはdocs/compose.mdの「下書きを入れる」にある。
    /// 前に選択した操作は、渡された下書きがそのまま新しい下書きになったとき（空の投稿欄に入れた、今の下書きを捨てて入れた）と、返信先か引用元の付いたものを入れたときに止める。入れられなければ続ける。
    /// - Parameters:
    ///   - write: 入れるときに呼び、入ったかを返させる。`replacing`なら、今の下書きを捨ててから入れる（`ComposeModel.insert(_:media:replacing:)`）。
    ///   - cancel: 入れないときに呼ぶ。送っている間で断ったときも呼ぶ。
    public func insert(_ incoming: StatusDraft, write: @escaping @MainActor (_ replacing: Bool) -> Bool, cancel: @escaping @MainActor () -> Void = {}) {
        askAndInsert(incoming, attachesLater: false, write: { replacing, onInserted in if write(replacing) { onInserted() } }, cancel: cancel)
    }

    /// 共有されたメディアを投稿欄に入れる。聞き方と、前に選択した操作を止める条件は`insert(_:write:cancel:)`と同じ。
    /// サーバーの上限を読み終えるまで、付けられるかが決まらない。決まる前に、前に選択した操作の応答が届いたら、待たせずに始める。
    /// 入れ方を聞いている間に応答が届いていたものは、今の下書きを捨てたところで止める。空いた投稿欄で、聞かずに始まってしまうため。
    /// - Parameters:
    ///   - incoming: 足せるかを決めるための、メディアと同じ数の添付を並べた下書き。
    ///   - attach: 入れるときに呼ぶ。`replacing`なら、今の下書きを捨ててから入れる。1つでも付けたら、`onAttached`を1回呼ぶ。
    ///   - cancel: 入れないときに呼ぶ。送っている間で断ったときも呼ぶ。
    public func insertMedia(
        _ incoming: StatusDraft,
        attach: @escaping @MainActor (_ replacing: Bool, _ onAttached: @escaping @MainActor () -> Void) -> Void,
        cancel: @escaping @MainActor () -> Void = {}
    ) {
        askAndInsert(incoming, attachesLater: true, write: attach, cancel: cancel)
    }

    /// - Parameter attachesLater: 今の下書きを捨ててから、入ったかが決まるまでに間が空く。
    private func askAndInsert(
        _ incoming: StatusDraft,
        attachesLater: Bool,
        write: @escaping @MainActor (_ replacing: Bool, _ onInserted: @escaping @MainActor () -> Void) -> Void,
        cancel: @escaping @MainActor () -> Void
    ) {
        let operation = select()
        switch Confirmation.inserting(incoming, into: composer) {
        case .proceed:
            let earlier = settleInsertion(operation)
            write(false) { [weak self] in self?.stop(earlier) }
        case .refuse(let text):
            settle(operation, starts: false)
            cancel()
            screen.refuse(text)
        case .confirm(let confirmation):
            let hasTarget = incoming.inReplyToID != nil || incoming.quotedStatusID != nil
            ask(confirmation, for: operation, on: screen.chooseInsertion) { [weak self] choice in
                let earlier = self?.settleInsertion(operation) ?? []
                switch choice {
                case .append:
                    write(false) { [weak self] in if hasTarget { self?.stop(earlier) } }
                case .discardAndWrite:
                    write(true) { [weak self] in self?.stop(earlier) }
                    // 送っている間なら、捨てられずに今の下書きが残っている。止めずに、送り終えてから始めるよう伝える。
                    if attachesLater, let self, !composer.isPosting {
                        stop(earlier.filter { $0.resume != nil })
                    }
                case .cancel:
                    cancel()
                }
            }
        }
    }

    /// 渡された下書きを入れる操作を、入れる前に`pending`から外す。入ったかが決まるまで、前に選択した操作を待たせないため。
    /// - Returns: 前に選択した操作。入ったら、まだ始まっていないものを止める。
    private func settleInsertion(_ operation: PendingStart) -> [PendingStart] {
        let earlier = Array(pending.prefix { $0 !== operation })
        settle(operation, starts: false)
        return earlier
    }

    /// 選択された操作を、`pending`に加える。
    private func select() -> PendingStart {
        let operation = PendingStart()
        pending.append(operation)
        return operation
    }

    /// 始まるかが決まった操作を、`pending`から外す。始まるなら、それより前に選択した操作を止める。
    private func settle(_ operation: PendingStart, starts: Bool) {
        if starts {
            stop(pending.prefix { $0 !== operation })
        }
        pending.removeAll { $0 === operation }
    }

    /// 応答を待っている操作と、続きを待たせている操作を止める。確認を出しているものは、答えられたら始められるよう止めない。
    private func stop(_ operations: some Sequence<PendingStart>) {
        for operation in operations where !operation.isAsking {
            operation.loading?.cancel()
            finishLoading(operation)
            pending.removeAll { $0 === operation }
        }
    }

    /// `start`を、そのまま始めるか、確かめてから始めるか、始められないと伝える。
    private func start(_ operation: PendingStart, _ start: ComposeStart, as account: ActingAccount, _ begin: @escaping @MainActor () -> Void) {
        guard canStart(start, as: account) else {
            settle(operation, starts: false)
            return
        }
        let decision = Confirmation.starting(start, draft: composer, now: now())
        guard case .confirm(let confirmation, let leavesCurrentWork) = decision else {
            settle(operation, starts: true)
            begin()
            return
        }
        ask(confirmation, for: operation, on: screen.confirm) { [weak self] proceeds in
            guard let self else { return }
            guard proceeds, canStart(start, as: account) else {
                settle(operation, starts: false)
                return
            }
            // 聞いている間に、ほかのアプリから渡された下書きで書き始めるなどして、聞いたことが今の投稿欄に合わなくなっていたら決め直す。
            // 前の答えのまま進むと、渡された下書きを、聞かずに捨ててしまう。
            guard Confirmation.starting(start, draft: composer, now: now()) == decision else {
                self.start(operation, start, as: account, begin)
                return
            }
            if leavesCurrentWork {
                screen.willResetComposer()
                composer.reset()
            }
            settle(operation, starts: true)
            begin()
        }
    }

    /// 確認を出し、答えを`onAnswer`に渡す。答えても始まらなければ、続きを待たせていた前の操作を続ける。
    private func ask<Choice, Answer>(
        _ confirmation: Confirmation<Choice>, for operation: PendingStart,
        on present: @MainActor (Confirmation<Choice>, @escaping @MainActor (Answer) -> Void) -> Void,
        onAnswer: @escaping @MainActor (Answer) -> Void
    ) {
        operation.isAsking = true
        present(confirmation) { [weak self] answer in
            operation.isAsking = false
            onAnswer(answer)
            self?.continuePending()
        }
    }

    /// 後から選択した操作が決まったら呼ぶ。残った操作のうち、いちばん後に選択したものの応答が届いていれば、その続きを行う。
    /// 確認を出している間は、確認を重ねて出さないよう続けない。
    private func continuePending() {
        while !pending.contains(where: { $0.isAsking }), let operation = pending.last, let resume = operation.resume {
            operation.resume = nil
            resume()
        }
    }

    /// `account`として`start`を始められるか。始められなければ、投稿欄に触れずに理由を伝える。
    private func canStart(_ start: ComposeStart, as account: ActingAccount) -> Bool {
        // メニューや確認を出している間や、応答を待つ間に、ログアウトしていることがある。
        if let credential = account.other?.credential, !accounts.isSignedIn(credential.id) {
            fail(start, error: RemovedAccount(handle: credential.handle), status: nil, account: account)
            return false
        }
        switch Confirmation.starting(start, draft: composer, now: now()) {
        case .proceed, .confirm:
            return true
        case .refuse(let text):
            screen.refuse(text)
            return false
        case .waitUntilPosted:
            screen.showNotice(.startWhilePosting)
            return false
        }
    }

    /// - Parameter status: ウィンドウのアカウントとして始められなかった投稿。
    private func fail(_ start: ComposeStart, error: any Error, status: Status?, account: ActingAccount) {
        logger.error("compose start failed: \(SciaLog.describe(error), privacy: .public)")
        screen.showFailure(ActionFailure(
            title: account.naming(start.failureTitle), reason: ErrorPresentation(error), style: .chip(recording: account.failureRecording(for: status))
        ))
    }

    private func isWriting(as account: ActingAccount) -> Bool {
        composer.otherAccount?.id == account.other?.credential.id
    }

    private func client(for account: ActingAccount) -> MastodonClient {
        account.other.map { accounts.account($0.credential).client } ?? session.client
    }

    /// 応答を待ってから始める。読めないか、読んだ内容で始められないと分かったら、後から選択した操作が決まるのを待たずに伝える。
    /// - Parameters:
    ///   - refusal: 読んだ内容で始められなければ、その理由を返す。
    ///   - begin: 読んだ内容を渡して呼ぶ。
    private func load<Value: Sendable>(
        for start: ComposeStart, of status: Status, as account: ActingAccount,
        _ work: @escaping @Sendable () async throws -> Value,
        refusal: @escaping @MainActor (Value) -> RefusalText? = { _ in nil },
        begin: @escaping @MainActor (Value) -> Void
    ) {
        guard !tasks.isClosed else { return }
        let operation = select()
        let willLoad = willLoad
        operation.loading = tasks.run(.action) { [weak self, operation] in
            let result: Result<Value, any Error>
            do {
                try await willLoad?()
                result = .success(try await work())
            } catch {
                result = .failure(error)
            }
            // 止めた操作の応答は、届いても使わない。
            guard let self, operation.loading != nil else { return }
            finishLoading(operation)
            switch result {
            case .success(let value):
                if let reason = refusal(value) {
                    settle(operation, starts: false)
                    screen.refuse(reason)
                } else if canStart(start, as: account) {
                    operation.resume = { [weak self, weak operation] in
                        guard let self, let operation else { return }
                        self.start(operation, start, as: account) { begin(value) }
                    }
                } else {
                    settle(operation, starts: false)
                }
            case .failure(let error):
                settle(operation, starts: false)
                fail(start, error: error, status: status, account: account)
            }
            continuePending()
        }
        let delay = slowAfter()
        operation.slowTimer = Task(.withoutRequests) { [weak self, clock] in
            guard (try? await clock.sleep(for: delay)) != nil, !Task.isCancelled else { return }
            self?.isSlow = true
        }
    }

    /// 応答が届いたか、待つのを止めたときに、待っている操作から外す。
    private func finishLoading(_ operation: PendingStart) {
        operation.loading = nil
        operation.slowTimer?.cancel()
        operation.slowTimer = nil
        if loadingCount == 0 {
            isSlow = false
        }
    }
}
