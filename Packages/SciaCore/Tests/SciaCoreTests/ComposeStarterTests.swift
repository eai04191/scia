import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 投稿欄で返信、引用、編集、再投稿などを始める手順。決まりはdocs/notices.mdの「選択しても応答が届くまで画面が変わらない操作」と、docs/compose.mdの「下書きを入れる」にある。
@Suite(.scratch)
@MainActor
struct ComposeStarterTests {
    /// 投稿欄と、手順が画面に出したもの。投稿の`GET`は`gate`が開くまで応答しない。
    @MainActor
    private final class Fixture {
        let gate = Gate()
        let clock = TestClock()
        let transport: RoutedTransport
        let registry: AccountRegistry
        let other: OtherAccount
        let session: AccountSession
        let composer: ComposeModel
        private let accounts: SignedInAccounts
        private(set) lazy var starter = ComposeStarter(
            composer: composer, session: session, accounts: accounts, tasks: session.tasks, clock: clock, now: { [unowned self] in now },
            screen: ComposeStarter.Screen(
                confirm: { [unowned self] in confirmations.append(($0, $1)) },
                chooseInsertion: { [unowned self] in insertions.append($1) },
                refuse: { [unowned self] in refusals.append($0) },
                showNotice: { _ in },
                showFailure: { [unowned self] in failures.append($0) },
                openComposer: { [unowned self] in openCount += 1 },
                willResetComposer: {}
            )
        ) { .seconds(1) }
        /// 始めたもの。
        var begun: [String] = []
        private(set) var confirmations: [(confirmation: SciaCore.Confirmation<Proceed>, proceed: @MainActor () -> Void)] = []
        private(set) var insertions: [@MainActor (DraftInsertionChoice) -> Void] = []
        private(set) var refusals: [RefusalText] = []
        private(set) var failures: [ActionFailure] = []
        private(set) var openCount = 0
        var now = Date(timeIntervalSince1970: 0)

        /// - Parameter answer: `GET /api/v1/statuses/:id`の応答。
        init(answer: @escaping @Sendable () throws -> (Int, Data) = { (200, try TimelineModelFixtures.body(ComposeStarterTests.status("20", approval: QuoteApproval(currentUser: "automatic")))) }) throws {
            transport = RoutedTransport { [gate] request in
                let path = request.url?.path() ?? ""
                guard path.hasPrefix("/api/v1/statuses/") else { return (200, Data("{}".utf8)) }
                try await gate.wait()
                return path.hasSuffix("/source") ? (200, Data(#"{"id":"40","text":"元の本文","spoiler_text":""}"#.utf8)) : try answer()
            }
            let credential = try Credential.testing("other")
            let registry = try AccountRegistry(storage: CredentialsInMemory([credential]), defaults: TestScratch.defaults("ComposeStarterTests"))
            self.registry = registry
            session = .testing(transport: transport)
            accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("ComposeStarterTests.settings")), registry: { registry }, transport: transport)
            other = accounts.account(credential).account
            composer = ComposeModel(tasks: TaskScope(), myAccountID: "me") { _ in }
        }

        /// 画面に何も出していない。
        var isQuiet: Bool { confirmations.isEmpty && insertions.isEmpty && refusals.isEmpty && failures.isEmpty }

        func start(_ waiting: Waiting, as account: ActingAccount = .current) {
            switch waiting {
            case .quote: starter.quote(ComposeStarterTests.streamed, as: .current) { [self] in begun.append("quote"); composer.setQuoteTarget(ComposeStarterTests.streamed) }
            case .edit: starter.edit(ComposeStarterTests.own, as: account) { [self] in begun.append("edit"); composer.beginEditing(ComposeStarterTests.own, source: $0) }
            case .redraft: starter.redraft(ComposeStarterTests.own, as: account) { [self] source, _ in begun.append("redraft"); composer.beginRedrafting(ComposeStarterTests.own, source: source) }
            }
        }

        func reply() {
            starter.reply(as: .current) { [self] in begun.append("reply"); composer.setReplyTarget(ComposeStarterTests.status("30", visibility: .private)) }
        }
    }

    /// 応答を待ってから始める操作。
    enum Waiting: String, CaseIterable, Sendable {
        case quote, edit, redraft
    }

    /// 待つ間に選択する、投稿欄を替える操作。
    enum Next: String, CaseIterable, Sendable {
        case reply, knownQuote, mentionAsOtherAccount, rewrite, sharedText, sharedReply
    }

    /// ストリーミングで届いて、自分が引用できるか分からない投稿。
    private static let streamed = status("20", approval: QuoteApproval(currentUser: "denied").forAnonymousViewer())
    private static let own = status("40")

    private nonisolated static func status(_ id: String, visibility: Status.Visibility = .public, approval: QuoteApproval? = nil, poll: Poll? = nil) -> Status {
        Status(
            id: id, createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "bob", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: "", spoilerText: "", url: nil, visibility: visibility, poll: poll, quoteApproval: approval
        )
    }

    /// 応答を待つ間に別のものを始めたら、その場で前の待ちを止める。書いている返信が、あとから届いた応答で引用に替わらないようにするため。
    @Test(arguments: Waiting.allCases, Next.allCases)
    func laterStartStopsWaitingOne(waiting: Waiting, next: Next) async throws {
        let fixture = try Fixture()
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }

        switch next {
        case .reply: fixture.reply()
        case .knownQuote: fixture.starter.quote(Self.status("50", approval: QuoteApproval(currentUser: "automatic")), as: .current) { fixture.begun.append(next.rawValue) }
        case .mentionAsOtherAccount: fixture.starter.mention(as: fixture.other) { fixture.begun.append(next.rawValue) }
        case .rewrite: fixture.starter.rewrite { fixture.begun.append(next.rawValue) }
        case .sharedText: fixture.starter.insert(StatusDraft(text: "共有した文")) { _ in fixture.begun.append(next.rawValue) }
        case .sharedReply: fixture.starter.insert(StatusDraft(text: "渡した返信", inReplyToID: "30")) { _ in fixture.begun.append(next.rawValue) }
        }

        // 応答を待たずに止めたので、サーバーへのリクエストも取り消される。
        try await waitUntil { fixture.gate.waiterCount == 0 }
        #expect(fixture.begun == [next.rawValue])
        #expect(fixture.isQuiet)
    }

    /// 応答を待ってから始めるものを続けて選択したら、後のものだけを始める。
    @Test(arguments: Waiting.allCases, Waiting.allCases)
    func onlyLastWaitingOneStarts(first: Waiting, last: Waiting) async throws {
        let fixture = try Fixture()
        fixture.start(first)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        fixture.start(last)
        try await waitUntil { fixture.transport.requests.count >= 2 && fixture.gate.waiterCount == 1 }

        fixture.gate.open()
        if last == .redraft {
            try await waitUntil { !fixture.confirmations.isEmpty }
            #expect(fixture.begun.isEmpty)
            fixture.confirmations.last?.proceed()
        }
        try await waitUntil { !fixture.begun.isEmpty }

        #expect(fixture.begun == [last.rawValue])
        #expect(fixture.refusals.isEmpty && fixture.failures.isEmpty)
    }

    /// 書いている下書きに渡されたものを入れるとき。文を足すだけなら、待っている引用はそのまま始める。捨てて書き始めるか、返信先の付いたものを足したら止める。
    @Test(arguments: [
        (StatusDraft(text: "共有した文"), DraftInsertionChoice.append, false),
        (StatusDraft(text: "共有した文"), .discardAndWrite, true),
        (StatusDraft(text: "共有した文"), .cancel, false),
        (StatusDraft(text: "渡した返信", inReplyToID: "30"), .append, true),
        (StatusDraft(text: "渡した引用", quotedStatusID: "50"), .append, true),
        (StatusDraft(text: "渡した返信", inReplyToID: "30"), .cancel, false),
    ])
    func insertedDraftStopsWaitingOnlyWhenItReplacesWork(incoming: StatusDraft, choice: DraftInsertionChoice, stops: Bool) async throws {
        let fixture = try Fixture()
        fixture.composer.text = "書きかけ"
        fixture.start(.quote)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        var written: [Bool] = []
        var cancelCount = 0
        fixture.starter.insert(incoming) { written.append($0) } cancel: { cancelCount += 1 }
        // 聞いている間は止めない。入れるのをやめたら、待っている引用を始めるため。
        #expect(fixture.gate.waiterCount == 1)

        let choose = try #require(fixture.insertions.first)
        choose(choice)

        #expect(written == (choice == .cancel ? [] : [choice == .discardAndWrite]))
        #expect(cancelCount == (choice == .cancel ? 1 : 0))
        if stops {
            try await waitUntil { fixture.gate.waiterCount == 0 }
            #expect(fixture.begun.isEmpty)
        } else {
            fixture.gate.open()
            try await waitUntil { fixture.begun == ["quote"] }
        }
        #expect(fixture.refusals.isEmpty && fixture.failures.isEmpty)
    }

    /// 自分が引用できるか分からない投稿は、再読み込みしてから、始めるか、理由を伝える。
    @Test(arguments: [
        ("automatic", nil), ("manual", nil), ("denied", RefusalText.quoteDenied(followersOnly: true)), ("unknown", .quoteDenied(followersOnly: true)),
    ])
    func quoteChecksAvailabilityFirst(currentUser: String, refusal: RefusalText?) async throws {
        let approval = QuoteApproval(automatic: ["followers"], currentUser: currentUser)
        let fixture = try Fixture { (200, try TimelineModelFixtures.body(Self.status("20", approval: approval))) }
        fixture.gate.open()

        fixture.start(.quote)
        try await waitUntil { !fixture.begun.isEmpty || !fixture.refusals.isEmpty }

        #expect(fixture.begun == (refusal == nil ? ["quote"] : []))
        #expect(fixture.refusals == [refusal].compactMap(\.self))
    }

    /// 引用できると分かっている投稿は、再読み込みせずに始める。
    @Test func knownQuoteStartsWithoutLoading() throws {
        let fixture = try Fixture()
        fixture.starter.quote(Self.status("50", approval: QuoteApproval(currentUser: "manual")), as: .current) { fixture.begun.append("quote") }
        #expect(fixture.begun == ["quote"])
        #expect(fixture.transport.requests.isEmpty)
    }

    /// 応答を読めなければ、始めずに、選択した投稿を添えて伝える。
    @Test func unreadableResponseIsReported() async throws {
        let fixture = try Fixture { (404, Data(#"{"error":"Record not found"}"#.utf8)) }
        fixture.gate.open()
        fixture.start(.quote)
        try await waitUntil { !fixture.failures.isEmpty }
        #expect(fixture.failures.first?.style == .chip(recording: .init(subject: OperationStatus.Subject(Self.streamed))))
        #expect(fixture.begun.isEmpty)
    }

    /// 元の本文を読んでから確かめる。読む間に書いたものを、聞かずに捨てない。
    @Test func asksAboutWhatWasWrittenWhileLoading() async throws {
        let fixture = try Fixture()
        fixture.start(.edit)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        #expect(fixture.isQuiet)
        fixture.composer.text = "待つ間に書いた"
        fixture.gate.open()

        try await waitUntil { !fixture.confirmations.isEmpty }
        #expect(fixture.begun.isEmpty)
        #expect(fixture.composer.text == "待つ間に書いた")
        fixture.confirmations.first?.proceed()
        #expect(fixture.begun == ["edit"])
        #expect(fixture.composer.text == "元の本文")
    }

    /// 聞いている間に投票の締め切りが近づいたら、編集を始めない。投票なしで送って、投票を消さないため。
    @Test func editIsRefusedWhenPollClosesWhileAsking() async throws {
        let fixture = try Fixture()
        fixture.gate.open()
        let poll = Poll(id: "1", expiresAt: Date(timeIntervalSince1970: 3600), expired: false, multiple: false, votesCount: 0, votersCount: 0, options: [], emojis: [], voted: false, ownVotes: [])
        fixture.starter.edit(Self.status("40", poll: poll), as: .current) { _ in fixture.begun.append("edit") }
        try await waitUntil { !fixture.confirmations.isEmpty }

        fixture.now = Date(timeIntervalSince1970: 3500)
        fixture.confirmations.first?.proceed()

        #expect(fixture.begun.isEmpty)
        #expect(fixture.refusals.count == 1)
    }

    /// 編集か再投稿の途中の投稿をもう一度選択したら、再読み込みせずに投稿欄を開き、書いたものを残す。
    @Test(arguments: [Waiting.edit, .redraft])
    func choosingSameStatusAgainReopensComposer(waiting: Waiting) throws {
        let fixture = try Fixture()
        let source = StatusSource(id: Self.own.id, text: "元の本文", spoilerText: "")
        if waiting == .edit {
            fixture.composer.beginEditing(Self.own, source: source)
        } else {
            fixture.composer.beginRedrafting(Self.own, source: source)
        }
        fixture.composer.text = "変えた本文"

        fixture.start(waiting)

        #expect(fixture.openCount == 1)
        #expect(fixture.composer.text == "変えた本文")
        #expect(fixture.transport.requests.isEmpty)
        #expect(fixture.isQuiet)
    }

    /// 編集の途中で返信を始めるなら、やめてよいか聞き、やめたら空の投稿欄で始める。
    @Test func leavesEditBeforeReplying() throws {
        let fixture = try Fixture()
        fixture.composer.beginEditing(Self.own, source: StatusSource(id: Self.own.id, text: "元の本文", spoilerText: ""))

        fixture.reply()
        #expect(fixture.begun.isEmpty)
        #expect(fixture.composer.editedStatus != nil)
        fixture.confirmations.first?.proceed()

        #expect(fixture.begun == ["reply"])
        #expect(fixture.composer.editedStatus == nil)
        #expect(!fixture.composer.text.contains("元の本文"))
    }

    /// ほかのアカウントとして始める操作。
    enum AsOtherAccount: CaseIterable, Sendable {
        case reply, quote, mention, edit, redraft
    }

    /// 選択したアカウントからログアウトしていたら、何も送らず、書いているものにも触れずに伝える。メニューを出している間にログアウトしたときと、確認を出している間にログアウトしたときのどちらでも同じ。
    @Test(arguments: AsOtherAccount.allCases, [false, true])
    func loggedOutAccountDoesNotStart(operation: AsOtherAccount, whileAsking: Bool) async throws {
        let fixture = try Fixture()
        fixture.gate.open()
        fixture.composer.beginEditing(Self.status("60"), source: StatusSource(id: "60", text: "直している文", spoilerText: ""))
        let original = Self.status("100")
        let account = ActingAccount.other(fixture.other, original: original)
        func start() {
            switch operation {
            case .reply: fixture.starter.reply(as: account) { fixture.begun.append("reply") }
            case .quote: fixture.starter.quote(Self.own, as: account) { fixture.begun.append("quote") }
            case .mention: fixture.starter.mention(as: fixture.other) { fixture.begun.append("mention") }
            case .edit: fixture.starter.edit(Self.own, as: account) { _ in fixture.begun.append("edit") }
            case .redraft: fixture.starter.redraft(Self.own, as: account) { _, _ in fixture.begun.append("redraft") }
            }
        }

        if whileAsking {
            start()
            try await waitUntil { !fixture.confirmations.isEmpty }
            try fixture.registry.remove(fixture.other.credential.id)
            fixture.confirmations.first?.proceed()
        } else {
            try fixture.registry.remove(fixture.other.credential.id)
            start()
            try await waitUntil { !fixture.failures.isEmpty }
            #expect(fixture.transport.requests.isEmpty)
        }

        let failure = try #require(fixture.failures.first)
        #expect(failure.reason == ErrorPresentation(RemovedAccount(handle: fixture.other.credential.handle)))
        #expect(failure.title.hasPrefix(fixture.other.credential.handle))
        #expect(failure.style == .chip(recording: operation == .mention ? nil : .init(subject: OperationStatus.Subject(original))))
        #expect(fixture.begun.isEmpty)
        #expect(fixture.composer.text == "直している文")
        #expect(fixture.composer.editedStatus != nil)
    }

    /// 待つのが長引いたら伝え、別のものを始めて止めたら、待っていないことを伝える。チップが残ったままにならないようにするため。
    @Test func stoppedWaitIsNoLongerSlow() async throws {
        let fixture = try Fixture()
        var changes: [Bool] = []
        fixture.starter.onSlowChange = { changes.append($0) }
        fixture.start(.edit)
        try await fixture.clock.advance(afterSleeping: .seconds(1))
        try await waitUntil { fixture.starter.isSlow }

        fixture.reply()

        #expect(changes == [true, false])
    }

    /// アカウントを切り替えて画面を閉じたら、待っていたものを始めない。
    @Test(arguments: Waiting.allCases)
    func closedSessionStartsNothing(waiting: Waiting) async throws {
        let fixture = try Fixture()
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }

        fixture.session.close()
        try await waitUntil { fixture.gate.waiterCount == 0 }
        fixture.start(waiting)

        #expect(fixture.transport.requests.count == 1)
        #expect(fixture.begun.isEmpty)
        #expect(fixture.isQuiet)
    }
}
