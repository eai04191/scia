import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// メニューで選択した操作を送り、結果を渡す手順。決まりはdocs/object-actions.mdの「結果のチップ」と、docs/other-accounts.mdの「共通」にある。
@Suite(.scratch)
@MainActor
struct ServerActionsTests {
    /// サーバーに送って済む操作。
    enum Operation: String, CaseIterable, Sendable {
        case favourite, reblog, reblogWithVisibility, bookmark, muteConversation, pin, reaction, delete, follow, unfollow, hashtag
        case rowReaction, quotePolicy, revokingQuote

        /// 「別のアカウントで」では行わない操作。
        var isOnlyForCurrentAccount: Bool {
            switch self {
            case .rowReaction, .quotePolicy, .revokingQuote: true
            case .favourite, .reblog, .reblogWithVisibility, .bookmark, .muteConversation, .pin, .reaction, .delete, .follow, .unfollow, .hashtag: false
            }
        }
    }

    /// 操作と、行うアカウントの組み合わせ。
    struct Case: CustomTestStringConvertible, Sendable {
        let operation: Operation
        let asOther: Bool

        var testDescription: String { "\(operation.rawValue)、\(asOther ? "ほかのアカウント" : "ウィンドウのアカウント")" }

        static let all = Operation.allCases.flatMap { operation in
            [false, true].filter { !$0 || !operation.isOnlyForCurrentAccount }.map { Case(operation: operation, asOther: $0) }
        }
    }

    /// 決まっている結果の伝え方。文は、どのアカウントで行ったかを付ける前のもの。
    private struct Rule {
        var confirmation: SciaCore.Confirmation<Proceed>?
        /// 済んだことの文。伝えない操作ではnil。
        let done: String?
        let failure: String
        let failureStyle: ActionFailure.Style
    }

    /// 自分の投稿「10」を持つウィンドウのアカウントと、そのほかのアカウント。変更の応答は、`gate`が開くまで返さない。
    @MainActor
    private final class Fixture {
        let gate: Gate
        let transport: RoutedTransport
        let registry: AccountRegistry
        private let accounts: SignedInAccounts
        let session: AccountSession
        let other: OtherAccount
        let tasks = TaskScope()
        let composer: ComposeModel
        let list = StatusList()
        private(set) var resetCount = 0
        private(set) var outcomes: [ServerAction.Outcome] = []
        private(set) lazy var actions = ServerActions(
            session: session,
            interactions: StatusInteractions(operations: .init(client: session.client)) { [session] in session.statuses.updateStatus($0, $1) },
            composer: composer,
            tasks: tasks
        ) { [unowned self] in resetCount += 1 }

        /// - Parameter refusal: 変更を断るときのステータスコード。
        init(isOpen: Bool = true, refusal: Int? = nil) throws {
            let gate = Gate(isOpen: isOpen)
            self.gate = gate
            let transport = RoutedTransport { request in
                if request.httpMethod != "GET" {
                    try await gate.wait()
                    if let refusal { return (refusal, Data(#"{"error":"断る理由"}"#.utf8)) }
                }
                return (200, try ServerActionsTests.body(for: request))
            }
            self.transport = transport
            let me = try Credential.testing("me")
            let credential = try Credential.testing("other")
            let registry = try AccountRegistry(storage: CredentialsInMemory([me, credential]), defaults: TestScratch.defaults("ServerActionsTests"))
            self.registry = registry
            let accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("ServerActionsTests.settings")), registry: { registry }, transport: transport)
            self.accounts = accounts
            session = .testing(credential: me, transport: transport, signedInAccounts: accounts)
            other = accounts.account(credential).account
            composer = ComposeModel(tasks: TaskScope(), myAccountID: me.accountID) { _ in }
            session.statuses.register(list)
        }

        func account(asOther: Bool) -> ActingAccount {
            asOther ? .other(other, original: ServerActionsTests.original) : .current
        }

        /// 確かめる操作でも、確かめたことにして送る。
        func send(_ operation: Operation, asOther: Bool = false, on status: Status = ServerActionsTests.own) throws {
            try action(operation, asOther: asOther, on: status).send { [weak self] in self?.outcomes.append($0) }
        }

        func action(_ operation: Operation, asOther: Bool, on status: Status = ServerActionsTests.own) throws -> ServerAction {
            let account = account(asOther: asOther)
            return switch operation {
            case .favourite: try send(.favourite, on: status, as: account)
            case .reblog: try send(.reblog, on: status, as: account)
            case .reblogWithVisibility: try send(.reblogWithVisibility(.private), on: status, as: account)
            case .bookmark: try send(.bookmark, on: status, as: account)
            case .muteConversation: try send(.muteConversation, on: status, as: account)
            case .pin: try send(.pin, on: status, as: account)
            case .delete: try send(.delete, on: status, as: account)
            case .quotePolicy: try send(.setQuotePolicy(.nobody), on: status, as: account)
            case .revokingQuote: try send(.revokeQuote, on: status, as: account)
            case .reaction: actions.addReaction(ServerActionsTests.emoji, on: status, as: account)
            case .rowReaction: actions.toggleReaction(ServerActionsTests.emoji, on: status)
            case .follow: actions.change(.follow, of: ServerActionsTests.relation, as: account)
            case .unfollow: actions.change(.unfollow, of: ServerActionsTests.relation, as: account)
            case .hashtag: actions.change(.follow, of: "swift", as: account)
            }
        }

        private func send(_ action: StatusAction, on status: Status, as account: ActingAccount) throws -> ServerAction {
            guard case .send(let action) = actions.step(for: action, on: status, as: account) else { throw NotSent() }
            return action
        }

        /// 今ログインしている、ほかのアカウント。ログアウトしてからログインし直すと、`other`とは別のものになる。ログアウトしていればnil。
        var signedIn: SignedInAccount? { accounts.signedInAccount(other.credential.id) }

        /// ほかのウィンドウで、ほかのアカウントからログアウトし、それまでのものが閉じたあとに、もう一度ログインする。
        func logOutAndIn() async throws {
            let previous = try #require(signedIn)
            try registry.remove(other.credential.id)
            try await waitUntil { previous.tasks.isClosed }
            try registry.add(.testing("other", token: "new"))
        }

        /// 送った変更。読み込みは入れない。
        private var changeRequests: [URLRequest] { transport.requests.filter { $0.httpMethod != "GET" } }

        /// 送った変更のホストとパス。
        var changes: [String] {
            changeRequests.map { "\($0.url?.host() ?? "")\($0.url?.path() ?? "")" }
        }

        /// 送った変更に付けた認証情報。
        var changeAuthorizations: [String?] {
            changeRequests.map { $0.value(forHTTPHeaderField: "Authorization") }
        }
    }

    private struct NotSent: Error {}

    /// 投稿を並べる一覧。
    private final class StatusList: SessionStatusList {
        private(set) var removed: [Status.ID] = []

        func updateStatus(_ id: Status.ID, _ transform: (Status) -> Status) {}

        func removeStatus(_ id: Status.ID) {
            removed.append(id)
        }
    }

    private nonisolated static let emoji = ReactionEmoji(name: "👍")
    private nonisolated static let relation = UserRelation(accountID: "7", acct: "bob@remote.example", relationship: Relationship(id: "7", following: true, endorsed: true))
    private nonisolated static let own = status("10")
    /// ほかのアカウントで操作するときの、ウィンドウのアカウントから見た投稿。IDはサーバーごとに違う。
    private nonisolated static let original = status("999")

    private nonisolated static func status(_ id: String) -> Status {
        Status(
            id: id, createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "me", username: "me", acct: "me", displayName: "Me", avatar: nil),
            content: "<p>\(id)</p>", spoilerText: "", url: nil, quote: Quote(state: Quote.State.accepted.rawValue, quotedStatusID: "5")
        )
    }

    /// どの付け外しも付いている投稿。
    private nonisolated static func marked(_ status: Status) -> Status {
        status.settingFavourited(true).settingReblogged(true).settingBookmarked(true).settingMuted(true).settingPinned(true).settingEmojiReaction(emoji, true)
    }

    private nonisolated static func body(for request: URLRequest) throws -> Data {
        let path = request.url?.path() ?? ""
        if path.hasPrefix("/api/v1/statuses/") {
            return try TimelineModelFixtures.body(marked(own))
        }
        if path.hasPrefix("/api/v1/accounts/") {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            return try encoder.encode(Relationship(id: relation.accountID, following: path.hasSuffix("/follow")))
        }
        if path.hasPrefix("/api/v1/tags/") {
            return Data(#"{"name":"swift","url":"https://me.example/tags/swift","history":[]}"#.utf8)
        }
        return Data("[]".utf8)
    }

    /// お気に入りとブーストとリアクションは行を見れば分かり、消した投稿は行がなくなるので、ウィンドウのアカウントでは済んだことを伝えない。
    /// ほかのアカウントでは、ウィンドウのアカウントのタイムラインが変わらないので、どれも伝える。
    private static func rule(for tested: Case) -> Rule {
        let recorded = ActionFailure.Style.chip(recording: .init(subject: OperationStatus.Subject(tested.asOther ? original : own)))
        let notRecorded = tested.asOther ? ActionFailure.Style.chip(recording: nil) : .alert
        let actor = tested.asOther ? "@other" : nil
        func toggle(_ action: StatusInteractions.Action, tellsCurrentAccount: Bool = false, addsOnly: Bool = false) -> Rule {
            Rule(done: tested.asOther || tellsCurrentAccount ? action.doneTitle(wasOn: false) : nil, failure: action.failureTitle(addsOnly: addsOnly), failureStyle: recorded)
        }
        func relation(_ change: UserRelationChange) -> Rule {
            Rule(
                confirmation: .relationChange(change, acct: Self.relation.acct, endorsed: true, actor: actor),
                done: change.doneTitle(Self.relation.relationship), failure: change.failureTitle, failureStyle: notRecorded
            )
        }
        return switch tested.operation {
        case .favourite: toggle(.favourite)
        case .reblog: toggle(.reblog)
        case .reblogWithVisibility: toggle(.reblog, addsOnly: true)
        case .bookmark: toggle(.bookmark, tellsCurrentAccount: true)
        case .muteConversation: toggle(.muteConversation, tellsCurrentAccount: true)
        case .pin: toggle(.pin, tellsCurrentAccount: true)
        case .reaction: toggle(.emojiReaction(emoji), addsOnly: tested.asOther)
        case .rowReaction: toggle(.emojiReaction(emoji))
        case .delete:
            Rule(confirmation: .deleting(actor: actor), done: tested.asOther ? OtherAccountTexts.deleted : nil, failure: OtherAccountTexts.deleteFailure, failureStyle: recorded)
        case .quotePolicy: Rule(done: SessionTexts.quotePolicyChanged(to: QuotePolicy.nobody.title), failure: SessionTexts.quotePolicyFailure, failureStyle: recorded)
        case .revokingQuote: Rule(confirmation: .revokingQuote(by: "me"), done: SessionTexts.quoteRevoked, failure: SessionTexts.quoteRevokeFailure, failureStyle: recorded)
        case .follow: relation(.follow)
        case .unfollow: relation(.unfollow)
        case .hashtag: Rule(done: HashtagChange.follow.doneTitle("swift"), failure: HashtagChange.follow.failureTitle, failureStyle: notRecorded)
        }
    }

    // MARK: - 結果

    /// 送る前に確かめるかと、済んだことを伝えるか。ほかのアカウントでは、そのアカウントのサーバーに送り、どのアカウントで行ったかを文の先頭に付ける。
    @Test(arguments: Case.all)
    func doneIsToldByOperationAndAccount(_ tested: Case) async throws {
        let fixture = try Fixture()
        let rule = Self.rule(for: tested)
        #expect(try fixture.action(tested.operation, asOther: tested.asOther).confirmation == rule.confirmation)

        try fixture.send(tested.operation, asOther: tested.asOther)
        try await waitUntil { !fixture.outcomes.isEmpty }

        guard case .done(let notice) = fixture.outcomes.first else {
            Issue.record("済んだことになっていない")
            return
        }
        let handle = tested.asOther ? fixture.other.credential.handle : nil
        #expect(notice?.title == rule.done.map { OtherAccountTexts.title($0, handle: handle) })
        #expect(notice.map { $0.kind == .success } ?? true)
        #expect(fixture.changes.count == 1)
        #expect(fixture.changes.allSatisfy { $0.hasPrefix(tested.asOther ? "other.example/" : "me.example/") })
    }

    /// 失敗の見出しと理由、出し方。「最近の失敗」に残すのは投稿への操作だけで、ほかのアカウントでは、ウィンドウのアカウントから見た投稿の失敗として残す。
    @Test(arguments: Case.all)
    func failureIsToldByOperationAndAccount(_ tested: Case) async throws {
        let fixture = try Fixture(refusal: 422)
        let rule = Self.rule(for: tested)

        try fixture.send(tested.operation, asOther: tested.asOther)
        try await waitUntil { !fixture.outcomes.isEmpty }

        guard case .failed(let failure) = fixture.outcomes.first else {
            Issue.record("失敗になっていない")
            return
        }
        #expect(failure.title == OtherAccountTexts.title(rule.failure, handle: tested.asOther ? fixture.other.credential.handle : nil))
        #expect(failure.reason == ErrorPresentation(MastodonAPIError(statusCode: 422, message: "断る理由", serverMessage: "断る理由")))
        #expect(failure.style == rule.failureStyle)
        #expect(fixture.list.removed.isEmpty)
    }

    /// 確かめずに送る変更は、相手との関係を渡さなくても、渡したときと同じように送って伝える。確かめてから送る変更は、確認の文に関係が要るので、関係なしでは作れない。
    @Test(arguments: [
        UserRelationChange.follow, .unfollow, .cancelFollowRequest, .showReblogs(true), .notify(true), .endorse(true), .mute(nil), .unmute, .block, .unblock,
        .blockDomain("remote.example"), .unblockDomain("remote.example"),
    ], [false, true])
    func changeWithoutConfirmationNeedsNoRelation(_ change: UserRelationChange, asOther: Bool) async throws {
        let person = Account(id: Self.relation.accountID, username: "bob", acct: Self.relation.acct, displayName: "Bob", avatar: nil)
        var sent: [[String]] = []
        var titles: [String?] = []
        for passesRelation in [true, false] {
            let fixture = try Fixture()
            let account = fixture.account(asOther: asOther)
            let related = fixture.actions.change(change, of: Self.relation, as: account)
            let action = passesRelation ? related : fixture.actions.change(change, of: person, as: account)
            if !passesRelation { #expect((action == nil) == (related.confirmation != nil)) }
            guard let action else { return }
            var outcomes: [ServerAction.Outcome] = []
            action.send { outcomes.append($0) }
            try await waitUntil { !outcomes.isEmpty }
            guard case .done(let notice) = outcomes.first else {
                Issue.record("済んだことになっていない")
                return
            }
            sent.append(fixture.changes)
            titles.append(notice?.title)
        }
        #expect(sent[0] == sent[1])
        #expect(titles[0] == titles[1])
    }

    /// メニューでフォローを外すかブロックしたら、キャッシュした関係で紹介していない相手でも、紹介が変わったことを伝える。別の端末で紹介したあとなど、キャッシュした関係が古いことがあるため。
    @Test(arguments: [UserRelationChange.unfollow, .block])
    func menuAlwaysTellsEndorsements(_ change: UserRelationChange) async throws {
        let fixture = try Fixture()
        let relationships = fixture.session.relationships
        relationships.receive(Relationship(id: Self.relation.accountID, following: true, endorsed: false))
        var isTold = false
        relationships.addListener(owner: fixture) { event in
            if case .endorsementsChanged = event { isTold = true }
        }

        fixture.actions.change(change, of: Self.relation, as: .current).send { _ in }
        try await waitUntil { fixture.tasks.runningCount == 0 }

        #expect(isTold)
        #expect(fixture.changes.count == 1)
    }

    /// 確認を出している間にほかのアカウントでログインし直し、ほかの画面で同じ人への変更を選択したら、確かめて送る変更は、その応答を待ってから送る。先にログアウトしていても同じ。
    @Test(arguments: [false, true])
    func changeConfirmedAfterLoggingInAgainWaitsForEarlierChange(logsOut: Bool) async throws {
        let fixture = try Fixture(isOpen: false)
        let block = fixture.actions.change(.block, of: Self.relation, as: fixture.account(asOther: true))
        #expect(block.confirmation != nil)

        if logsOut {
            try await fixture.logOutAndIn()
        } else {
            try fixture.registry.renew(.testing("other", token: "new"))
        }
        let relationships = try #require(fixture.signedIn).account.relationships
        let mute = Task { try await relationships.send(.mute(nil), to: Self.relation.accountID) }
        try await waitUntil { fixture.gate.waiterCount == 1 }
        block.send { _ in }
        try await waitUntil { relationships.changesBeingSent(to: Self.relation.accountID).count >= 2 }
        #expect(fixture.changes.count == 1)

        fixture.gate.open()
        _ = try await mute.value
        try await waitUntil { fixture.tasks.runningCount == 0 }
        #expect(fixture.changes.map { $0.split(separator: "/").last } == ["mute", "block"])
    }

    /// ミュートとブロックの人のリストには、読んだ関係がない。行を外す変更は、関係を渡さずに送れるものに限る。
    @Test(arguments: [AccountListKind.mutes, .blocks])
    func removalFromPeopleListNeedsNoRelation(kind: AccountListKind) throws {
        let fixture = try Fixture()
        let person = Account(id: "7", username: "bob", acct: "bob@remote.example", displayName: "Bob", avatar: nil)
        #expect(fixture.actions.change(try #require(kind.removalChange), of: person, as: .current) != nil)
    }

    /// 前の操作の結果を待っている間に、同じ操作をもう一度選択しても、重ねて送らず、結果も1回だけ伝える。
    @Test(arguments: Case.all)
    func sameOperationIsNotSentTwice(_ tested: Case) async throws {
        let fixture = try Fixture(isOpen: false)
        try fixture.send(tested.operation, asOther: tested.asOther)
        try await waitUntil { fixture.gate.waiterCount >= 1 }

        try fixture.send(tested.operation, asOther: tested.asOther)
        try await waitUntil { fixture.tasks.runningCount == 1 }
        fixture.gate.open()
        try await waitUntil { fixture.tasks.runningCount == 0 }

        #expect(fixture.outcomes.count == 1)
        #expect(fixture.changes.count == 1)
    }

    /// ログアウトかアカウントの切り替えでウィンドウのアカウントのセッションを閉じたら、途中で止めたことを失敗として伝えない。
    @Test(arguments: Case.all)
    func nothingIsToldAfterClosing(_ tested: Case) async throws {
        let fixture = try Fixture(isOpen: false)
        try fixture.send(tested.operation, asOther: tested.asOther)
        try await waitUntil { fixture.gate.waiterCount >= 1 }

        fixture.tasks.close()
        fixture.gate.open()
        try await waitUntil { fixture.tasks.runningCount == 0 }

        #expect(fixture.outcomes.isEmpty)
    }

    /// 出したままのメニューから、ログアウトしたアカウントとしての操作を選択したら、何も送らずに、行えなかったことを伝える。
    @Test(arguments: Case.all.filter(\.asOther).map(\.operation))
    func loggedOutAccountIsTold(_ operation: Operation) async throws {
        let fixture = try Fixture()
        let action = try fixture.action(operation, asOther: true)
        var outcomes: [ServerAction.Outcome] = []

        try fixture.registry.remove(fixture.other.credential.id)
        action.send { outcomes.append($0) }
        try await waitUntil { !outcomes.isEmpty }

        guard case .failed(let failure) = outcomes.first else {
            Issue.record("失敗になっていない")
            return
        }
        #expect(failure.reason == ErrorPresentation(RemovedAccount(handle: fixture.other.credential.handle)))
        #expect(fixture.transport.requests.isEmpty)
    }

    /// メニューか確認を出している間に、ほかのウィンドウでそのアカウントからログアウトし、もう一度ログインしたら、今のトークンで送り、済んだことを伝える。
    /// 出したままのメニューで選択したときは、前に渡されたアカウントで操作を作る（`isMadeAfterwards`）。
    @Test(arguments: Case.all.filter(\.asOther).map(\.operation), [false, true])
    func accountLoggedInAgainAfterLoggingOutSends(_ operation: Operation, isMadeAfterwards: Bool) async throws {
        let fixture = try Fixture()
        let confirmed = try fixture.action(operation, asOther: true)
        try await fixture.logOutAndIn()
        let action = try isMadeAfterwards ? fixture.action(operation, asOther: true) : confirmed
        var outcomes: [ServerAction.Outcome] = []

        action.send { outcomes.append($0) }
        try await waitUntil { !outcomes.isEmpty }

        guard case .done(let notice) = outcomes.first else {
            Issue.record("済んだことになっていない: \(outcomes)")
            return
        }
        #expect(notice != nil)
        #expect(fixture.changes.count == 1)
        #expect(fixture.changeAuthorizations == ["Bearer new"])
    }

    /// 付いていたものを選択したら、外したことを伝える。ブーストの行で選択したら、ブーストされた投稿の状態で決める。
    @Test(arguments: [Operation.bookmark, .muteConversation, .pin], [false, true])
    func removingIsTold(_ operation: Operation, asOther: Bool) async throws {
        let fixture = try Fixture()
        let boost = Status(
            id: "20", createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
            content: "", spoilerText: "", url: nil, reblog: Self.marked(Self.own)
        )
        let action: StatusInteractions.Action = switch operation {
        case .bookmark: .bookmark
        case .muteConversation: .muteConversation
        default: .pin
        }

        try fixture.send(operation, asOther: asOther, on: boost)
        try await waitUntil { !fixture.outcomes.isEmpty }

        guard case .done(let notice) = fixture.outcomes.first else {
            Issue.record("済んだことになっていない")
            return
        }
        #expect(notice?.title == OtherAccountTexts.title(action.doneTitle(wasOn: true), handle: asOther ? fixture.other.credential.handle : nil))
        #expect(fixture.changes.allSatisfy { $0.contains("/statuses/10/un") })
    }

    /// 公開範囲を選択しなかったブーストは、どちらのアカウントでも、ウィンドウのアカウントの設定の公開範囲で送る。
    @Test(arguments: [false, true])
    func reblogUsesVisibilitySetting(asOther: Bool) async throws {
        let fixture = try Fixture()
        fixture.session.settings.reblogVisibility = .unlisted

        try fixture.send(.reblog, asOther: asOther)
        try fixture.send(.reblogWithVisibility, asOther: asOther, on: Self.status("11"))
        try await waitUntil { fixture.outcomes.count >= 2 }

        // 別の投稿への操作は並行して送るので、順番は決まらない。
        let sent = Set(fixture.transport.requests.compactMap { request in request.httpBody.map { "\(request.url?.path() ?? "") \(String(decoding: $0, as: UTF8.self))" } })
        #expect(sent == ["/api/v1/statuses/10/reblog visibility=unlisted", "/api/v1/statuses/11/reblog visibility=private"])
    }

    // MARK: - 削除

    /// 消した投稿を投稿欄で編集していたら、やめる。ほかのアカウントのサーバーの、IDが同じだけの投稿を消したときはやめない。
    /// 一覧から除くのは、ウィンドウのアカウントで消したときだけ。
    @Test(arguments: [false, true], [false, true])
    func deletionStopsEditingSameStatus(deletesAsOther: Bool, writesAsOther: Bool) async throws {
        let fixture = try Fixture()
        let writing: ComposeAccount<Never>? = writesAsOther
            ? ComposeAccount(id: fixture.other.credential.id, myAccountID: fixture.other.credential.accountID, media: .unavailable) { .stub(for: $0) }
            : nil
        #expect(fixture.composer.beginEditing(Self.own, source: StatusSource(id: "10", text: "直している文", spoilerText: ""), as: writing))

        try fixture.send(.delete, asOther: deletesAsOther)
        try await waitUntil { !fixture.outcomes.isEmpty }

        let stops = deletesAsOther == writesAsOther
        #expect((fixture.composer.editedStatus == nil) == stops)
        #expect(fixture.resetCount == (stops ? 1 : 0))
        #expect(fixture.list.removed == (deletesAsOther ? [] : ["10"]))
    }

    /// 削除の応答が長引いたら、どちらのアカウントでも、待っていることを伝えられる。
    @Test(arguments: [false, true])
    func slowDeletionIsReported(asOther: Bool) async throws {
        let fixture = try Fixture(isOpen: false)
        let clock = TestClock()
        let slow = SlowActivity(clock: clock) { .milliseconds(300) }
        fixture.actions.slowDeletion = slow

        try fixture.send(.delete, asOther: asOther)
        try await waitUntil { fixture.gate.waiterCount >= 1 }
        try await clock.advance(afterSleeping: .milliseconds(300))
        try await waitUntil { slow.isSlow }

        fixture.gate.open()
        try await waitUntil { !fixture.outcomes.isEmpty }
        #expect(!slow.isSlow)
    }

    /// 投稿欄を`ComposeModel`で渡さないUIでも、消せたら投稿欄へ伝えられる。添付も一緒に消す。
    @Test(arguments: [false, true])
    func deletionIsToldWithoutComposer(asOther: Bool) async throws {
        let fixture = try Fixture()
        var deleted: [String] = []
        let actions = ServerActions(
            session: fixture.session, interactions: StatusInteractions(operations: .init(client: fixture.session.client)) { _, _ in }, tasks: fixture.tasks
        ) { deleted.append("\($0) \($1 ?? "")") }
        guard case .send(let action) = actions.step(for: .delete, on: Self.own, as: fixture.account(asOther: asOther)) else { throw NotSent() }

        action.send { _ in }
        try await waitUntil { !deleted.isEmpty }

        #expect(deleted == ["10 \(asOther ? fixture.other.credential.id : "")"])
        let request = try #require(fixture.transport.requests(to: "/api/v1/statuses/10").first)
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.query()?.contains("delete_media=true") == true)
    }

    // MARK: - 進め方

    /// 投稿の操作は、送るか、UIが投稿欄か画面を開くかのどちらか。ほかのアカウントでは、「別のアカウントで」のメニューに出さない項目の操作だけを、行えないことにする。
    @Test(arguments: [
        StatusAction.reply, .favourite, .reblog, .reblogWithVisibility(.public), .bookmark, .quote, .react, .muteConversation, .pin, .editHistory, .openFavouritedBy, .openRebloggedBy,
        .openQuotes, .setQuotePolicy(.public), .revokeQuote, .edit, .delete, .redraft, .viewAPIResponse,
    ])
    func otherAccountCannotDoWhatItsMenuOmits(_ action: StatusAction) throws {
        let (item, screen): (StatusMenuItem, StatusActionScreen?) = switch action {
        case .reply: (.reply, .reply)
        case .favourite: (.favourite, nil)
        case .reblog: (.reblog, nil)
        case .reblogWithVisibility: (.reblogWithVisibility, nil)
        case .bookmark: (.bookmark, nil)
        case .quote: (.quote, .quote)
        case .react: (.emojiReaction, .emojiPicker)
        case .muteConversation: (.muteConversation, nil)
        case .pin: (.pin, nil)
        case .editHistory: (.editHistory, .editHistory)
        case .openFavouritedBy: (.favouritedBy, .favouritedBy)
        case .openRebloggedBy: (.rebloggedBy, .rebloggedBy)
        case .openQuotes: (.quotedBy, .quotes)
        case .setQuotePolicy: (.quotePolicy, nil)
        case .revokeQuote: (.revokeQuote, nil)
        case .edit: (.edit, .edit)
        case .delete: (.delete, nil)
        case .redraft: (.redraft, .redraft)
        case .viewAPIResponse: (.apiResponse, .apiResponse)
        }
        let fixture = try Fixture()
        func opened(_ step: StatusActionStep?) -> StatusActionScreen? {
            if case .open(let screen) = step { screen } else { nil }
        }

        let current = fixture.actions.step(for: action, on: Self.own, as: .current)
        #expect(current != nil)
        #expect(opened(current) == screen)
        let other = fixture.actions.step(for: action, on: Self.own, as: fixture.account(asOther: true))
        #expect((other == nil) == StatusMenuTree.sameForEveryAccountItems.contains(item))
        #expect(opened(other) == (other == nil ? nil : screen))
    }
}
