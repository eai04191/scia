import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 投稿欄で返信、引用、編集、再投稿などを始める手順。決まりはdocs/notices.mdの「選択しても応答が届くまで画面が変わらない操作」と、docs/compose.mdの「下書きを入れる」にある。
@Suite(.scratch)
@MainActor
struct ComposeStarterTests {
    /// 画面に出した確認。
    @MainActor
    private struct Question {
        let confirmation: SciaCore.Confirmation<Proceed>
        let answer: @MainActor (Bool) -> Void

        func proceed() {
            answer(true)
        }

        func cancel() {
            answer(false)
        }
    }

    /// 投稿欄と、手順が画面に出したもの。投稿の`GET`は、その投稿の門が開くまで応答しない。
    @MainActor
    private final class Fixture {
        /// `gates`にない投稿の門。
        let gate = Gate()
        /// 続けて選択する操作の、投稿ごとの門。
        private let gates: [Status.ID: Gate]
        /// 投稿の送信は、これが開くまで終わらない。
        let submission = Gate()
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
                confirm: { [unowned self] in confirmations.append(Question(confirmation: $0, answer: $1)) },
                chooseInsertion: { [unowned self] in insertions.append($1) },
                refuse: { [unowned self] in refusals.append($0) },
                showNotice: { [unowned self] in notices.append($0) },
                showFailure: { [unowned self] in failures.append($0) },
                openComposer: { [unowned self] in openCount += 1 },
                willResetComposer: {}
            )
        ) { .seconds(1) }
        /// 始めたもの。
        var begun: [String] = []
        private(set) var confirmations: [Question] = []
        private(set) var insertions: [@MainActor (DraftInsertionChoice) -> Void] = []
        /// 共有したメディアを、付けたか、付けられなかったかを伝えるもの。共有した順に並べる。
        private(set) var mediaDecisions: [@MainActor (Bool) -> Void] = []
        private(set) var refusals: [RefusalText] = []
        private(set) var notices: [Notice] = []
        private(set) var failures: [ActionFailure] = []
        private(set) var openCount = 0
        var now = Date(timeIntervalSince1970: 0)

        /// - Parameters:
        ///   - responses: 続けて選択する操作の、投稿ごとの応答。
        ///   - answer: `responses`にない投稿の、`GET /api/v1/statuses/:id`の応答。
        init(responses: [Status.ID: Response] = [:], answer: @escaping @Sendable () throws -> (Int, Data) = { (200, try TimelineModelFixtures.body(ComposeStarterTests.status("20", approval: QuoteApproval(currentUser: "automatic")))) }) throws {
            let gates = responses.mapValues { _ in Gate() }
            self.gates = gates
            transport = RoutedTransport { [gate] request in
                let path = request.url?.path() ?? ""
                guard path.hasPrefix("/api/v1/statuses/") else { return (200, Data("{}".utf8)) }
                let id = String(path.dropFirst("/api/v1/statuses/".count).prefix { $0 != "/" })
                try await (gates[id] ?? gate).wait()
                let response = responses[id]
                if response == .unreadable { return (404, Data(#"{"error":"Record not found"}"#.utf8)) }
                if path.hasSuffix("/source") { return (200, Data(#"{"id":"\#(id)","text":"元の本文","spoiler_text":""}"#.utf8)) }
                guard let response else { return try answer() }
                return (200, try TimelineModelFixtures.body(ComposeStarterTests.status(id, approval: QuoteApproval(currentUser: response == .denied ? "denied" : "automatic"))))
            }
            let credential = try Credential.testing("other")
            let registry = try AccountRegistry(storage: CredentialsInMemory([credential]), defaults: TestScratch.defaults("ComposeStarterTests"))
            self.registry = registry
            session = .testing(transport: transport)
            accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("ComposeStarterTests.settings")), registry: { registry }, transport: transport)
            other = accounts.account(credential).account
            composer = ComposeModel(tasks: TaskScope(), myAccountID: "me") { [submission] _ in try await submission.wait() }
        }

        /// 画面に何も出していない。
        var isQuiet: Bool { confirmations.isEmpty && insertions.isEmpty && refusals.isEmpty && failures.isEmpty }

        /// - Parameter id: 続けて選択する操作の、投稿のID。渡すと、始めたものをIDで残す。
        func start(_ waiting: Waiting, as account: ActingAccount = .current, of id: Status.ID? = nil) {
            let name = id ?? waiting.rawValue
            switch waiting {
            case .quote:
                let status = id.map { ComposeStarterTests.streamedStatus($0) } ?? ComposeStarterTests.streamed
                starter.quote(status, as: .current) { [self] in begun.append(name); composer.setQuoteTarget(status) }
            case .edit:
                let status = id.map { ComposeStarterTests.status($0) } ?? ComposeStarterTests.own
                starter.edit(status, as: account) { [self] in begun.append(name); composer.beginEditing(status, source: $0) }
            case .redraft:
                let status = id.map { ComposeStarterTests.status($0) } ?? ComposeStarterTests.own
                starter.redraft(status, as: account) { [self] source, _ in begun.append(name); composer.beginRedrafting(status, source: source) }
            }
        }

        /// 続けて選択する操作を始め、その投稿の応答を待ち始めるまで待つ。
        func select(_ waiting: Waiting, of id: Status.ID) async throws {
            start(waiting, of: id)
            try await waitUntil { self.isLoading(id) }
        }

        /// `id`の投稿の応答を待っているか。
        func isLoading(_ id: Status.ID) -> Bool { gates[id]?.waiterCount == 1 }

        /// `id`の投稿の応答を届ける。
        func answer(_ id: Status.ID) { gates[id]?.open() }

        /// 応答の届いた操作が、始まらずに終わるまで進める。
        func finish(_ dropout: Dropout) async throws {
            switch dropout {
            case .canceled:
                try await waitUntil { !self.confirmations.isEmpty }
                confirmations.first?.cancel()
            case .unreadable: try await waitUntil { !self.failures.isEmpty }
            case .denied: try await waitUntil { !self.refusals.isEmpty }
            }
        }

        /// 投稿欄で、編集か再投稿を始めておく。
        func begin(_ work: CurrentWork) {
            let edited = ComposeStarterTests.status("60")
            let source = StatusSource(id: "60", text: "直している文", spoilerText: "")
            switch work {
            case .edit: composer.beginEditing(edited, source: source)
            case .redraft: composer.beginRedrafting(edited, source: source)
            case .rewrite: composer.beginRewriting(ComposeStarterTests.scheduled)
            }
        }

        func reply() {
            starter.reply(as: .current) { [self] in begun.append("reply"); composer.setReplyTarget(ComposeStarterTests.status("30", visibility: .private)) }
        }

        /// メディアを共有する。`mediaDecisions`で伝えるまで、付けられるかが決まらない。
        /// - Parameter choice: 入れ方を聞かれたら選択するもの。
        func shareMedia(choosing choice: DraftInsertionChoice? = nil) throws {
            starter.insertMedia(StatusDraft(attachments: [DraftAttachment()])) { [self] replacing, onAttached in
                if replacing {
                    guard !composer.isPosting else { return }
                    composer.reset()
                }
                mediaDecisions.append { if $0 { onAttached() } }
            }
            if let choice {
                let choose = try #require(insertions.last)
                choose(choice)
            }
        }

        /// 渡された下書きの入れ方を聞いている間に投稿欄を送り始め、今の下書きを捨てて入れることを選択する。送っている間なので入らない。
        /// - Parameters:
        ///   - sharesMedia: 文ではなく、メディアを共有する。
        ///   - beforePosting: 聞いている間の、送り始める前に行うこと。
        func failInsertion(sharesMedia: Bool = false, beforePosting: () async throws -> Void = {}) async throws {
            if sharesMedia {
                try shareMedia()
            } else {
                let shared = StatusDraft(text: "共有した文")
                starter.insert(shared) { [self] in composer.insert(shared, replacing: $0) }
            }
            let choose = try #require(insertions.last)
            try await beforePosting()
            Task { await composer.submit() }
            try await waitUntil { self.composer.isPosting }
            choose(.discardAndWrite)
            #expect(!composer.text.contains("共有した文"))
        }
    }

    /// 応答を待ってから始める操作。
    enum Waiting: String, CaseIterable, Sendable {
        case quote, edit, redraft
    }

    /// 投稿の`GET`の応答。
    enum Response: Sendable {
        /// 読めて、引用もできる。
        case readable
        case unreadable
        /// 読めるが、引用はできない。
        case denied
    }

    /// 応答を待ってから始める操作が、始まらずに終わる形。
    enum Dropout: CaseIterable, Sendable {
        /// 確認でキャンセルした。
        case canceled
        /// 応答を読めなかった。
        case unreadable
        /// 引用できず断られた。
        case denied

        /// この形で終わる操作。空の投稿欄でも、再投稿は確かめてから始まる。
        var waiting: Waiting {
            switch self {
            case .canceled: .redraft
            case .unreadable: .edit
            case .denied: .quote
            }
        }

        var response: Response {
            switch self {
            case .canceled: .readable
            case .unreadable: .unreadable
            case .denied: .denied
            }
        }
    }

    /// 前に選択したものの応答を待つ間に選択して、始まらずに終わる操作。
    struct LaterDropout: Sendable {
        let dropout: Dropout
        /// 前に選択したものの応答よりあとに、応答が届く。
        let arrivesLast: Bool

        static let allCases = Dropout.allCases.flatMap { [LaterDropout(dropout: $0, arrivesLast: false), LaterDropout(dropout: $0, arrivesLast: true)] }
    }

    /// 待つ間に選択する、投稿欄を替える操作。
    enum Next: String, CaseIterable, Sendable {
        case reply, knownQuote, mentionAsOtherAccount, rewrite, sharedText, sharedReply
    }

    /// ストリーミングで届いて、自分が引用できるか分からない投稿。
    private static let streamed = streamedStatus("20")
    private static let own = status("40")
    private static let scheduled = ScheduledStatus(
        id: "70", scheduledAt: Date(timeIntervalSince1970: 86_400),
        params: ScheduledStatus.Params(text: "直している文", visibility: .public)
    )

    private nonisolated static func streamedStatus(_ id: String) -> Status {
        status(id, approval: QuoteApproval(currentUser: "denied").forAnonymousViewer())
    }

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
        case .sharedText: fixture.starter.insert(StatusDraft(text: "共有した文")) { _ in fixture.begun.append(next.rawValue); return true }
        case .sharedReply: fixture.starter.insert(StatusDraft(text: "渡した返信", inReplyToID: "30")) { _ in fixture.begun.append(next.rawValue); return true }
        }

        // 応答を待たずに止めたので、サーバーへのリクエストも取り消される。
        try await waitUntil { fixture.gate.waiterCount == 0 }
        #expect(fixture.begun == [next.rawValue])
        #expect(fixture.isQuiet)
    }

    /// 待つ間に選択したものの、始まらなかった操作。
    enum NotStarted: CaseIterable, Sendable {
        /// 確認でキャンセルした。
        case canceled
        /// 投稿を送っている間で断られた。
        case refusedWhilePosting
        /// 編集している投稿の「編集」をもう一度選択し、投稿欄を開いただけ。
        case reopened
        /// 選択したアカウントからログアウトしていた。
        case loggedOut
        /// 渡された下書きの入れ方を聞いている間に送り始めていて、入れられなかった。
        case insertionFailed
    }

    /// 待つ間に選択した操作が始まらなかったら、前に選択したものを続ける。止めると、どちらも始まらず、何も出ないまま消えるため。
    @Test(arguments: Waiting.allCases, NotStarted.allCases)
    func operationThatDoesNotStartKeepsWaitingOne(waiting: Waiting, next: NotStarted) async throws {
        let fixture = try Fixture()
        let edited = Self.status("60")
        fixture.composer.beginEditing(edited, source: StatusSource(id: "60", text: "直している文", spoilerText: ""))
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }

        switch next {
        case .canceled:
            fixture.reply()
            fixture.confirmations.first?.cancel()
        case .refusedWhilePosting:
            let submitting = Task { await fixture.composer.submit() }
            try await waitUntil { fixture.composer.isPosting }
            fixture.reply()
            #expect(fixture.notices.map(\.title) == [Notice.startWhilePosting.title])
            fixture.submission.open()
            await submitting.value
        case .reopened:
            fixture.starter.edit(edited, as: .current) { _ in fixture.begun.append("reopened") }
            #expect(fixture.openCount == 1)
        case .loggedOut:
            try fixture.registry.remove(fixture.other.credential.id)
            fixture.starter.reply(as: .other(fixture.other, original: nil)) { fixture.begun.append("reply") }
            #expect(fixture.failures.count == 1)
        case .insertionFailed:
            try await fixture.failInsertion()
            fixture.submission.open()
            try await waitUntil { !fixture.composer.isPosting }
        }
        #expect(fixture.begun.isEmpty)
        #expect(fixture.gate.waiterCount == 1)

        let questionCount = fixture.confirmations.count
        fixture.gate.open()
        try await waitUntil { !fixture.begun.isEmpty || fixture.confirmations.count > questionCount }
        if fixture.begun.isEmpty {
            fixture.confirmations.last?.proceed()
        }
        #expect(fixture.begun == [waiting.rawValue])
    }

    /// 確認を出している間に前の応答が届いたら、確認を重ねずに答えを待つ。キャンセルしたら前に選択したものを続け、進んだら始めない。
    @Test(arguments: Waiting.allCases, [false, true])
    func answerIsAwaitedBeforeEarlierOneContinues(waiting: Waiting, proceeds: Bool) async throws {
        let fixture = try Fixture()
        fixture.composer.beginEditing(Self.status("60"), source: StatusSource(id: "60", text: "直している文", spoilerText: ""))
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        fixture.reply()
        #expect(fixture.confirmations.count == 1)

        fixture.gate.open()
        try await waitUntil { fixture.starter.loadingCount == 0 }
        #expect(fixture.confirmations.count == 1)
        #expect(fixture.begun.isEmpty)

        fixture.confirmations.first?.answer(proceeds)
        if proceeds {
            #expect(fixture.begun == ["reply"])
            #expect(fixture.confirmations.count == 1)
        } else {
            #expect(fixture.confirmations.count == 2)
            fixture.confirmations.last?.proceed()
            #expect(fixture.begun == [waiting.rawValue])
        }
        #expect(fixture.refusals.isEmpty && fixture.failures.isEmpty)
    }

    /// 渡された下書きの入れ方を聞いている間に前の応答が届いたときも、答えを待つ。文を足しただけか、入れるのをやめたら続け、捨てて書き始めたら始めない。
    @Test(arguments: [(DraftInsertionChoice.append, true), (.cancel, true), (.discardAndWrite, false)])
    func insertionChoiceIsAwaitedBeforeEarlierOneContinues(choice: DraftInsertionChoice, continues: Bool) async throws {
        let fixture = try Fixture()
        fixture.composer.text = "書きかけ"
        fixture.start(.quote)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        fixture.starter.insert(StatusDraft(text: "共有した文")) { _ in fixture.begun.append("inserted"); return true }

        fixture.gate.open()
        try await waitUntil { fixture.starter.loadingCount == 0 }
        #expect(fixture.begun.isEmpty)

        fixture.insertions.first?(choice)
        #expect(fixture.begun == (choice == .cancel ? [] : ["inserted"]) + (continues ? ["quote"] : []))
    }

    /// 渡された下書きの入れ方を聞いている間に前の応答が届き、そのあと送り始めて入れられなかったら、前に選択したものは、送り終えてから始めるよう伝える。何も出ないまま消えないようにするため。
    @Test(arguments: Waiting.allCases, [false, true])
    func heldOneIsAnsweredWhenInsertionFails(waiting: Waiting, sharesMedia: Bool) async throws {
        let fixture = try Fixture()
        fixture.begin(.edit)
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }

        try await fixture.failInsertion(sharesMedia: sharesMedia) {
            fixture.gate.open()
            try await waitUntil { fixture.starter.loadingCount == 0 }
            #expect(fixture.notices.isEmpty)
        }

        #expect(fixture.notices.map(\.title) == [Notice.startWhilePosting.title])
        #expect(fixture.begun.isEmpty)
        fixture.submission.open()
        try await waitUntil { !fixture.composer.isPosting }
    }

    /// 共有したメディアの入れ方を聞いている間に前の応答が届き、今の下書きを捨てて書き始めたら、前に選択したものは、メディアが付くのを待たずに止める。確認も出さず、付けられなくても始めない。
    @Test(arguments: Waiting.allCases, [false, true])
    func discardingDraftForMediaStopsHeldOne(waiting: Waiting, isAttached: Bool) async throws {
        let fixture = try Fixture()
        fixture.composer.text = "書きかけ"
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        try fixture.shareMedia()
        fixture.gate.open()
        try await waitUntil { fixture.starter.loadingCount == 0 }

        fixture.insertions.first?(.discardAndWrite)
        #expect(fixture.mediaDecisions.count == 1)
        fixture.mediaDecisions.first?(isAttached)
        #expect(fixture.begun.isEmpty)
        #expect(fixture.confirmations.isEmpty)
        #expect(fixture.refusals.isEmpty && fixture.failures.isEmpty && fixture.notices.isEmpty)
    }

    /// 共有したメディアの入れ方を聞いている間に前の応答が届いても、下書きに足すか、入れるのをやめたら、前に選択したものを続ける。
    @Test(arguments: Waiting.allCases, [DraftInsertionChoice.append, .cancel])
    func keepingDraftContinuesHeldOneAfterSharingMedia(waiting: Waiting, choice: DraftInsertionChoice) async throws {
        let fixture = try Fixture()
        fixture.composer.text = "書きかけ"
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        try fixture.shareMedia()
        fixture.gate.open()
        try await waitUntil { fixture.starter.loadingCount == 0 }
        #expect(fixture.begun.isEmpty && fixture.confirmations.isEmpty)

        fixture.insertions.first?(choice)
        fixture.confirmations.first?.proceed()
        #expect(fixture.begun == [waiting.rawValue])
    }

    /// 前に選択したものの応答を待つ間に共有したメディア。
    struct MediaSharing: Sendable {
        /// 書きかけの下書きを捨てて入れる。falseなら空の投稿欄に入れる。
        let discardsDraft: Bool
        let isAttached: Bool
        /// 付けられるかが決まるより先に、前に選択したものの応答が届く。
        let arrivesFirst: Bool

        static let allCases = [false, true].flatMap { discardsDraft in
            [false, true].flatMap { isAttached in
                [false, true].map { MediaSharing(discardsDraft: discardsDraft, isAttached: isAttached, arrivesFirst: $0) }
            }
        }
    }

    /// メディアを空の投稿欄か、今の下書きを捨てた投稿欄に共有しても、付くより先に前に選択したものの応答が届いたら、待たせずに始める。先に付いたら始めず、付けられなければ始める。
    @Test(arguments: Waiting.allCases, MediaSharing.allCases)
    func sharedMediaStopsEarlierOneOnlyWhenAttachedFirst(waiting: Waiting, sharing: MediaSharing) async throws {
        let fixture = try Fixture()
        if sharing.discardsDraft { fixture.composer.text = "書きかけ" }
        fixture.start(waiting)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        try fixture.shareMedia(choosing: sharing.discardsDraft ? .discardAndWrite : nil)
        #expect(fixture.gate.waiterCount == 1)

        let decide = try #require(fixture.mediaDecisions.first)
        let starts = sharing.arrivesFirst || !sharing.isAttached
        if !sharing.arrivesFirst {
            decide(sharing.isAttached)
            if sharing.isAttached {
                try await waitUntil { fixture.gate.waiterCount == 0 }
            }
        }
        fixture.gate.open()
        if starts {
            try await waitUntil { !fixture.begun.isEmpty || !fixture.confirmations.isEmpty }
        }
        if sharing.arrivesFirst {
            // 確認を出しているものは、メディアが付いても、答えられたら始める。
            decide(sharing.isAttached)
        }
        fixture.confirmations.first?.proceed()
        #expect(fixture.begun == (starts ? [waiting.rawValue] : []))
        #expect(fixture.confirmations.count == (starts && waiting == .redraft ? 1 : 0))
        #expect(fixture.refusals.isEmpty && fixture.failures.isEmpty)
    }

    /// 応答が届いて、後から選択したものが決まるのを待っているものも、共有したメディアが付いたら始めない。付けられなければ、待たせたまま続ける。
    @Test(arguments: [false, true])
    func attachedMediaStopsHeldOne(isAttached: Bool) async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .unreadable])
        try await fixture.select(.quote, of: "1")
        try await fixture.select(.edit, of: "2")
        fixture.answer("1")
        try await waitUntil { fixture.starter.loadingCount == 1 }
        try fixture.shareMedia()
        #expect(fixture.begun.isEmpty)

        fixture.mediaDecisions.first?(isAttached)
        #expect(fixture.begun.isEmpty)
        if isAttached {
            try await waitUntil { !fixture.isLoading("2") }
            #expect(fixture.starter.loadingCount == 0)
        }
        fixture.answer("2")
        if !isAttached {
            try await waitUntil { !fixture.failures.isEmpty }
        }
        #expect(fixture.begun == (isAttached ? [] : ["1"]))
        #expect(fixture.failures.count == (isAttached ? 0 : 1))
    }

    /// 書いている下書きにメディアを足すだけなら、付いても前に選択したものを止めないので、付けられるかが決まるのを待たずに始める。
    @Test func appendedMediaDoesNotHoldEarlierOne() async throws {
        let fixture = try Fixture()
        fixture.composer.text = "書きかけ"
        fixture.start(.quote)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        try fixture.shareMedia(choosing: .append)

        fixture.gate.open()
        try await waitUntil { fixture.begun == ["quote"] }
        fixture.mediaDecisions.first?(true)
        #expect(fixture.begun == ["quote"])
    }

    /// 続けて2つ共有したら、前に選択したものの応答が届く前にどちらかが付けば始めず、どちらも付けられなければ始める。どちらが先に決まっても同じ。
    @Test(arguments: [[0, 1], [1, 0]], [[false, false], [false, true], [true, false], [true, true]])
    func earlierOneStartsOnlyWhenNoSharedMediaIsAttached(order: [Int], isAttached: [Bool]) async throws {
        let fixture = try Fixture()
        fixture.start(.quote)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        try fixture.shareMedia()
        try fixture.shareMedia()
        for media in order {
            fixture.mediaDecisions[media](isAttached[media])
        }

        let starts = !isAttached.contains(true)
        try await waitUntil { fixture.gate.waiterCount == (starts ? 1 : 0) }
        fixture.gate.open()
        if starts {
            try await waitUntil { !fixture.begun.isEmpty }
        }
        #expect(fixture.begun == (starts ? ["quote"] : []))
        #expect(fixture.isQuiet)
    }

    /// メディアを付けられるかが決まる前に別のものを始めたら、前に選択したものは始めない。そのあとに選択したものは、メディアが付いても止めない。
    @Test(arguments: [false, true])
    func laterStartWhileDecidingMediaStopsEarlierOne(isAttached: Bool) async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .readable])
        try await fixture.select(.quote, of: "1")
        try fixture.shareMedia()
        fixture.reply()
        #expect(fixture.begun == ["reply"])
        try await waitUntil { !fixture.isLoading("1") }
        try await fixture.select(.quote, of: "2")

        fixture.mediaDecisions.first?(isAttached)
        try #require(fixture.isLoading("2"))
        fixture.answer("2")
        try await waitUntil { fixture.begun.count >= 2 }
        #expect(fixture.begun == ["reply", "2"])
        #expect(fixture.isQuiet)
    }

    /// メディアを付けられるかが決まる前に選択した別のものを確認でキャンセルしたら、決まるのを待たずに、前に選択したものを始める。確認を出している間に付いたら始めない。
    @Test(arguments: [false, true])
    func cancelingLaterOneWhileDecidingMediaStartsEarlierOne(attachesFirst: Bool) async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .readable])
        try await fixture.select(.quote, of: "1")
        try fixture.shareMedia()
        try await fixture.select(.redraft, of: "2")
        fixture.answer("1")
        fixture.answer("2")
        try await waitUntil { fixture.starter.loadingCount == 0 && !fixture.confirmations.isEmpty }

        let attach = try #require(fixture.mediaDecisions.first)
        if attachesFirst { attach(true) }
        #expect(fixture.begun.isEmpty)
        fixture.confirmations.first?.cancel()
        #expect(fixture.begun == (attachesFirst ? [] : ["1"]))
    }

    /// 応答を待ってから始めるものを続けて選択し、どちらも始められるなら、後のものだけを始める。
    @Test(arguments: Waiting.allCases, Waiting.allCases)
    func onlyLastWaitingOneStarts(first: Waiting, last: Waiting) async throws {
        let fixture = try Fixture()
        fixture.start(first)
        fixture.start(last)
        try await waitUntil { fixture.gate.waiterCount == 2 }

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

    /// 応答を待ってから始めるものを続けて選択し、後のものが始まらずに終わったら、前のものを始める。どちらの応答が先に届いても同じ。
    @Test(arguments: Waiting.allCases, LaterDropout.allCases)
    func earlierOneStartsWhenLaterOneDropsOut(first: Waiting, later: LaterDropout) async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": later.dropout.response])
        try await fixture.select(first, of: "1")
        try await fixture.select(later.dropout.waiting, of: "2")
        try #require(fixture.isLoading("1"))

        if later.arrivesLast {
            fixture.answer("1")
            try await waitUntil { fixture.starter.loadingCount <= 1 }
            // 後のものが始まるかがまだ決まらないので、前のものは始めず、確認も出さない。
            #expect(fixture.begun.isEmpty)
            #expect(fixture.isQuiet)
            fixture.answer("2")
            try await fixture.finish(later.dropout)
        } else {
            fixture.answer("2")
            try await fixture.finish(later.dropout)
            #expect(fixture.begun.isEmpty)
            fixture.answer("1")
        }

        if first == .redraft {
            try await waitUntil { fixture.confirmations.count >= (later.dropout == .canceled ? 2 : 1) }
            fixture.confirmations.last?.proceed()
        }
        try await waitUntil { !fixture.begun.isEmpty }
        #expect(fixture.begun == ["1"])
        #expect(fixture.failures.count == (later.dropout == .unreadable ? 1 : 0))
        #expect(fixture.refusals.count == (later.dropout == .denied ? 1 : 0))
    }

    /// 前のものの応答が先に届いても、後のものが始まったら、待たせていた前のものは始めない。前のものについては何も伝えない。
    @Test(arguments: Waiting.allCases, Waiting.allCases)
    func heldOneIsDroppedWhenLaterOneStarts(first: Waiting, last: Waiting) async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .readable])
        try await fixture.select(first, of: "1")
        try await fixture.select(last, of: "2")
        try #require(fixture.isLoading("1"))

        fixture.answer("1")
        try await waitUntil { fixture.starter.loadingCount <= 1 }
        #expect(fixture.begun.isEmpty)
        #expect(fixture.isQuiet)
        fixture.answer("2")
        if last == .redraft {
            try await waitUntil { !fixture.confirmations.isEmpty }
            fixture.confirmations.last?.proceed()
        }
        try await waitUntil { !fixture.begun.isEmpty }

        #expect(fixture.begun == ["2"])
        #expect(fixture.confirmations.count == (last == .redraft ? 1 : 0))
        #expect(fixture.refusals.isEmpty && fixture.failures.isEmpty)
    }

    /// 3つ続けて選択したら、応答がどの順に届いても、始められるもののうち、いちばん後に選択したものだけを始める。それより後のものがどれも始まらないと決まるまでは始めない。
    /// 始まる前に読めなかったものは、その場で伝える。
    @Test(arguments: [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]], (0..<8).map { bits in (0..<3).map { bits >> $0 & 1 == 1 } })
    func lastStartableOneOfThreeStarts(arrivals: [Int], readable: [Bool]) async throws {
        let ids = ["1", "2", "3"]
        let fixture = try Fixture(responses: Dictionary(uniqueKeysWithValues: zip(ids, readable.map { $0 ? .readable : .unreadable })))
        for id in ids {
            try await fixture.select(.quote, of: id)
        }
        let isLoadingAll = ids.allSatisfy { fixture.isLoading($0) }
        try #require(isLoadingAll)

        var failureCount = 0
        for (index, arrival) in arrivals.enumerated() {
            if fixture.begun.isEmpty, !readable[arrival] { failureCount += 1 }
            fixture.answer(ids[arrival])
            try await waitUntil { fixture.starter.loadingCount <= ids.count - index - 1 }

            // いちばん後に選択したものから続けて、応答が届いて決まったもの。
            let decided = ids.indices.reversed().prefix { arrivals.prefix(index + 1).contains($0) }
            let started = decided.first { readable[$0] }
            #expect(fixture.begun == (started.map { [ids[$0]] } ?? []))
            #expect(fixture.failures.count == failureCount)
        }
        #expect(fixture.confirmations.isEmpty && fixture.refusals.isEmpty)
    }

    /// 待たせていたものを続けて確認でキャンセルしたら、さらに前に選択したものを続ける。
    @Test func cancelingResumedOneContinuesEarlierOne() async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .readable, "3": .unreadable])
        try await fixture.select(.quote, of: "1")
        try await fixture.select(.redraft, of: "2")
        try await fixture.select(.edit, of: "3")
        try #require(fixture.isLoading("1") && fixture.isLoading("2"))
        fixture.answer("1")
        fixture.answer("2")
        try await waitUntil { fixture.starter.loadingCount <= 1 }
        #expect(fixture.isQuiet)

        fixture.answer("3")
        try await waitUntil { !fixture.confirmations.isEmpty }
        #expect(fixture.begun.isEmpty)
        fixture.confirmations.first?.cancel()

        #expect(fixture.begun == ["1"])
        #expect(fixture.failures.count == 1)
    }

    /// 前のものだけが読めないか断られたら、後のものの応答を待っていても、確認を出していても、その場で伝える。後のものはそのまま始められる。
    @Test(arguments: [Dropout.unreadable, .denied], [false, true])
    func earlierOneDroppingOutIsReportedAtOnce(earlier: Dropout, isAskingLaterOne: Bool) async throws {
        let fixture = try Fixture(responses: ["1": earlier.response, "2": .readable])
        try await fixture.select(earlier.waiting, of: "1")
        if isAskingLaterOne {
            fixture.composer.text = "書きかけ"
            fixture.starter.insert(StatusDraft(text: "共有した文")) { _ in fixture.begun.append("2"); return true }
            #expect(fixture.insertions.count == 1)
        } else {
            try await fixture.select(.quote, of: "2")
        }
        try #require(fixture.isLoading("1"))

        fixture.answer("1")
        try await waitUntil { fixture.starter.loadingCount <= (isAskingLaterOne ? 0 : 1) }
        #expect(fixture.failures.count == (earlier == .unreadable ? 1 : 0))
        #expect(fixture.refusals.count == (earlier == .denied ? 1 : 0))
        #expect(fixture.begun.isEmpty)

        if isAskingLaterOne {
            fixture.insertions.first?(.discardAndWrite)
        } else {
            fixture.answer("2")
            try await waitUntil { !fixture.begun.isEmpty }
        }
        #expect(fixture.begun == ["2"])
        #expect(fixture.failures.count + fixture.refusals.count == 1)
    }

    /// 応答を待つものを続けて選択したあと、待たずに始めるものを始めたら、待っているものも、待たせているものも、すべて止める。
    @Test func laterStartStopsAllWaitingOnes() async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .readable, "3": .readable])
        for id in ["1", "2", "3"] {
            try await fixture.select(.quote, of: id)
        }
        fixture.answer("1")
        try await waitUntil { fixture.starter.loadingCount <= 2 }

        fixture.reply()
        try await waitUntil { !fixture.isLoading("2") && !fixture.isLoading("3") }
        fixture.answer("2")
        fixture.answer("3")

        #expect(fixture.begun == ["reply"])
        #expect(fixture.isQuiet)
    }

    /// 確認を出している間に別のものを選択したら、その確認で進んでも、後から選択したほうは止めずに続ける。
    @Test func oneSelectedWhileAskingContinuesAfterAnswer() async throws {
        let fixture = try Fixture(responses: ["1": .readable])
        fixture.composer.beginEditing(Self.status("60"), source: StatusSource(id: "60", text: "直している文", spoilerText: ""))
        fixture.reply()
        #expect(fixture.confirmations.count == 1)
        try await fixture.select(.redraft, of: "1")

        fixture.confirmations.first?.proceed()
        #expect(fixture.begun == ["reply"])
        try #require(fixture.isLoading("1"))
        fixture.answer("1")
        try await waitUntil { fixture.confirmations.count >= 2 }
        fixture.confirmations.last?.proceed()

        #expect(fixture.begun == ["reply", "1"])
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
        fixture.starter.insert(incoming) { written.append($0); return true } cancel: { cancelCount += 1 }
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

    /// 投稿欄でしている、別の操作を始める前にやめてよいか聞くもの。
    enum CurrentWork: CaseIterable, Sendable {
        case edit, redraft, rewrite
    }

    /// 編集か再投稿をやめてよいか聞いている間に、ほかのアプリから渡された下書きで書き始めていたら、その下書きを捨てずに、選択した操作を始める。
    /// 渡された文を足しただけで、まだ同じ編集か再投稿の途中なら、答えのとおりにやめて、空の投稿欄で始める。
    @Test(arguments: CurrentWork.allCases, [DraftInsertionChoice.discardAndWrite, .append])
    func answerKeepsDraftSharedWhileAsking(work: CurrentWork, choice: DraftInsertionChoice) throws {
        let fixture = try Fixture()
        fixture.begin(work)
        // 予約の再投稿をやめてよいか聞くのは、投稿するアカウントを切り替えて始めるときだけ。
        fixture.starter.reply(as: .other(fixture.other, original: nil)) {
            fixture.begun.append("reply")
            fixture.composer.setReplyTarget(Self.status("30"))
        }
        let shared = StatusDraft(text: "共有した文")
        fixture.starter.insert(shared) { fixture.composer.insert(shared, replacing: $0) }
        let choose = try #require(fixture.insertions.first)
        choose(choice)
        #expect(fixture.composer.text.contains("共有した文"))

        fixture.confirmations.first?.proceed()

        #expect(fixture.begun == ["reply"])
        #expect(fixture.confirmations.count == 1)
        #expect(fixture.composer.text.contains("共有した文") == (choice == .discardAndWrite))
        #expect(!fixture.composer.text.contains("直している文"))
    }

    /// 聞いている間に渡された下書きを、始めると失うなら、前の答えでは始めず、その下書きについて聞く。
    @Test(arguments: [Waiting.quote, .edit, .redraft])
    func asksAgainAboutDraftSharedWhileAsking(operation: Waiting) async throws {
        let poll = Poll(id: "1", expiresAt: Date(timeIntervalSince1970: 86_400), expired: false, multiple: false, votesCount: 0, votersCount: 0, options: [], emojis: [], voted: false, ownVotes: [])
        let fixture = try Fixture()
        fixture.gate.open()
        switch operation {
        case .quote:
            fixture.begin(.edit)
            fixture.starter.quote(Self.status("50", approval: QuoteApproval(currentUser: "automatic")), as: .current) { fixture.begun.append(operation.rawValue) }
        case .edit: fixture.starter.edit(Self.status("40", poll: poll), as: .current) { _ in fixture.begun.append(operation.rawValue) }
        case .redraft: fixture.start(.redraft)
        }
        try await waitUntil { fixture.confirmations.count >= 1 }
        let shared = StatusDraft(text: "共有した文", attachments: [DraftAttachment(state: .uploaded(MediaAttachment(id: "1", type: .image, url: nil, previewUrl: nil)))])
        fixture.starter.insert(shared) { fixture.composer.insert(shared, replacing: $0) }
        fixture.insertions.first?(.discardAndWrite)

        fixture.confirmations.first?.proceed()
        #expect(fixture.begun.isEmpty)
        #expect(fixture.composer.text == "共有した文")
        #expect(fixture.composer.attachments.count == 1)
        #expect(fixture.confirmations.count == 2)

        fixture.confirmations.last?.proceed()
        #expect(fixture.begun == [operation.rawValue])
        #expect(fixture.confirmations.count == 2)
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

    /// 長引いたことを伝えたら、応答を待っているものがなくなるまで続ける。前のものの応答だけが届いたときに、チップが消えて、すぐまた出ないようにするため。
    @Test(arguments: [Response.readable, .unreadable])
    func slowWaitLastsUntilNothingIsLoading(earlier: Response) async throws {
        let fixture = try Fixture(responses: ["1": earlier, "2": .readable])
        var changes: [Bool] = []
        fixture.starter.onSlowChange = { changes.append($0) }
        try await fixture.select(.quote, of: "1")
        try await fixture.clock.advance(afterSleeping: .seconds(1))
        try await waitUntil { fixture.starter.isSlow }
        try await fixture.select(.quote, of: "2")

        fixture.answer("1")
        try await waitUntil { fixture.starter.loadingCount <= 1 }
        #expect(changes == [true])

        fixture.answer("2")
        try await waitUntil { fixture.begun == ["2"] }
        #expect(changes == [true, false])
    }

    /// 長引いたかは、選択したものごとに数える。前のものを待った長さで伝えると、後のものがすぐ届いたときに、チップが一瞬だけ出入りするため。
    @Test(arguments: [false, true])
    func slownessIsMeasuredForEachOperation(laterIsSlow: Bool) async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .readable])
        var changes: [Bool] = []
        fixture.starter.onSlowChange = { changes.append($0) }
        try await fixture.select(.quote, of: "1")
        try await fixture.clock.advance(by: .milliseconds(600), afterSleeping: .seconds(1))
        try await fixture.select(.quote, of: "2")
        fixture.answer("1")
        try await waitUntil { fixture.starter.loadingCount <= 1 }

        // 前のものを選択してから1秒を過ぎても、後のものはまだ0.6秒しか待っていない。
        try await fixture.clock.advance(by: .milliseconds(600), afterSleeping: .seconds(1))
        if laterIsSlow {
            try await fixture.clock.advance(afterSleeping: .milliseconds(400))
            try await waitUntil { fixture.starter.isSlow }
        }
        fixture.answer("2")
        try await waitUntil { fixture.begun == ["2"] }

        #expect(changes == (laterIsSlow ? [true, false] : []))
    }

    /// 確認を出している間にアカウントを切り替えて画面を閉じたら、答えを待っていたものも始めない。
    @Test func closedSessionDropsOneAwaitingAnswer() async throws {
        let fixture = try Fixture()
        fixture.composer.beginEditing(Self.status("60"), source: StatusSource(id: "60", text: "直している文", spoilerText: ""))
        fixture.start(.quote)
        try await waitUntil { fixture.gate.waiterCount == 1 }
        fixture.reply()
        fixture.gate.open()
        try await waitUntil { fixture.starter.loadingCount == 0 }

        fixture.session.close()
        fixture.confirmations.first?.cancel()

        #expect(fixture.confirmations.count == 1)
        #expect(fixture.begun.isEmpty)
    }

    /// 応答を待つものを続けて選択し、前のものを待たせている間に画面を閉じたら、どちらも始めない。
    @Test func closedSessionDropsHeldOne() async throws {
        let fixture = try Fixture(responses: ["1": .readable, "2": .unreadable])
        try await fixture.select(.quote, of: "1")
        try await fixture.select(.quote, of: "2")
        fixture.answer("1")
        try await waitUntil { fixture.starter.loadingCount <= 1 }

        fixture.session.close()
        try await waitUntil { fixture.starter.loadingCount == 0 && !fixture.isLoading("2") }

        #expect(fixture.begun.isEmpty)
        #expect(fixture.isQuiet)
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
