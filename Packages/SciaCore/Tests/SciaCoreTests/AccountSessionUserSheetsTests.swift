import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// ユーザーのメニューから開くメモ、通報、「リストに追加」のシートを、どのアカウントとして行うか。決まりはdocs/other-accounts.mdの「共通」にある。
@Suite(.scratch, .requestPurpose(.action))
@MainActor
struct AccountSessionUserSheetsTests {
    enum Sheet: String, CaseIterable, Sendable {
        case note, report, list
    }

    /// シートと、行うアカウントの組み合わせ。
    struct Case: CustomTestStringConvertible, Sendable {
        let sheet: Sheet
        let asOther: Bool

        var testDescription: String { "\(sheet.rawValue)、\(asOther ? "ほかのアカウント" : "ウィンドウのアカウント")" }

        static let all = Sheet.allCases.flatMap { sheet in [false, true].map { Case(sheet: sheet, asOther: $0) } }
    }

    /// 使う人に伝える失敗。
    private struct Failure: Equatable {
        let title: String
        let reason: ErrorPresentation
        /// シートの中に出すものではnil。
        let style: ActionFailure.Style?
    }

    /// ウィンドウのアカウント「me」と、そのほかのアカウント「other」。変更の応答は、`gate`が開くまで返さない。
    @MainActor
    private final class Fixture {
        let gate: Gate
        let transport: RoutedTransport
        let registry: AccountRegistry
        let session: AccountSession
        let other: OtherAccount
        private var listFailures: [ActionFailure] = []

        /// - Parameters:
        ///   - refusal: 変更を断るときのステータスコード。
        ///   - isFollowing: どちらのアカウントも、相手をフォローしているか。
        init(isOpen: Bool = true, refusal: Int? = nil, isFollowing: Bool = true) throws {
            let gate = Gate(isOpen: isOpen)
            self.gate = gate
            let transport = RoutedTransport { request in
                if request.httpMethod != "GET" {
                    try await gate.wait()
                    if let refusal { return (refusal, Data(#"{"error":"断る理由"}"#.utf8)) }
                }
                return (200, try AccountSessionUserSheetsTests.body(for: request, isFollowing: isFollowing))
            }
            self.transport = transport
            let me = try Credential.testing("me")
            let credential = try Credential.testing("other")
            let registry = try AccountRegistry(storage: CredentialsInMemory([me, credential]), defaults: TestScratch.defaults("AccountSessionUserSheetsTests"))
            self.registry = registry
            let accounts = SignedInAccounts(settings: AppSettings(defaults: TestScratch.defaults("AccountSessionUserSheetsTests.settings")), registry: { registry }, transport: transport)
            session = .testing(credential: me, transport: transport, signedInAccounts: accounts)
            other = accounts.account(credential).account
        }

        func account(asOther: Bool) -> ActingAccount {
            asOther ? .other(other, original: nil) : .current
        }

        func relationships(asOther: Bool) -> AccountRelationships {
            asOther ? other.relationships : session.relationships
        }

        /// 済んだことと失敗の文の先頭に付くハンドル。
        func handle(asOther: Bool) -> String? {
            asOther ? other.credential.handle : nil
        }

        func noteEditor(asOther: Bool) -> AccountNoteEditor {
            session.noteEditor(for: AccountSessionUserSheetsTests.relation, as: account(asOther: asOther))
        }

        func reportDraft(asOther: Bool) -> ReportDraft {
            session.reportDraft(accountID: AccountSessionUserSheetsTests.relation.accountID, acct: AccountSessionUserSheetsTests.relation.acct, statusID: "100", as: account(asOther: asOther))
        }

        func listMembership(asOther: Bool, accountID: String = AccountSessionUserSheetsTests.relation.accountID) -> ListMembershipModel {
            session.listMembership(accountID: accountID, acct: AccountSessionUserSheetsTests.relation.acct, as: account(asOther: asOther)) { [weak self] in self?.listFailures.append($0) }
        }

        /// シートを開き、変更を1つ送る処理を返す。処理は、送れなければ、使う人に伝える失敗を返す。
        func open(_ tested: Case) async throws -> @MainActor () async throws -> Failure? {
            switch tested.sheet {
            case .note:
                let editor = noteEditor(asOther: tested.asOther)
                editor.text = "会ったことがある"
                return {
                    guard case .failed(let failure) = await editor.save() else { return nil }
                    return Failure(title: failure.title, reason: failure.reason, style: failure.style)
                }
            case .report:
                let draft = reportDraft(asOther: tested.asOther)
                draft.category = .spam
                return {
                    _ = await draft.submit()
                    return draft.submitError.map { Failure(title: draft.submitFailureLead, reason: ErrorPresentation($0), style: nil) }
                }
            case .list:
                let model = listMembership(asOther: tested.asOther)
                await model.load()?.value
                return { [self] in
                    #expect(model.toggle("1") == .sent)
                    try await waitUntil { model.runningTaskCount == 0 }
                    return listFailures.first.map { Failure(title: $0.title, reason: $0.reason, style: $0.style) }
                }
            }
        }

        /// 送った変更のホストとパス。読み込みは入れない。
        var changes: [String] {
            transport.requests.filter { $0.httpMethod != "GET" }.map { "\($0.url?.host() ?? "")\($0.url?.path() ?? "")" }
        }
    }

    private nonisolated static let relation = UserRelation(accountID: "7", acct: "bob@remote.example", relationship: Relationship(id: "7", following: true, note: "前のメモ"))

    private nonisolated static func body(for request: URLRequest, isFollowing: Bool) throws -> Data {
        let form = URLComponents(string: "?" + String(decoding: request.httpBody ?? Data(), as: UTF8.self))?.queryItems ?? []
        func value(_ name: String) -> String { form.first { $0.name == name }?.value ?? "" }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let isRead = request.httpMethod == "GET"
        return switch request.url?.path() {
        case "/api/v1/accounts/7/note": try encoder.encode(Relationship(id: "7", following: isFollowing, note: value("comment")))
        case "/api/v1/accounts/7/follow": try encoder.encode(Relationship(id: "7", following: true))
        case "/api/v1/accounts/relationships": try encoder.encode([Relationship(id: "7", following: isFollowing)])
        case "/api/v1/lists": Data((isRead ? #"[{"id":"1","title":"友だち"}]"# : #"{"id":"2","title":"\#(value("title"))"}"#).utf8)
        default: Data("[]".utf8)
        }
    }

    /// 決まっている失敗の伝え方。メモはアラート、「リストに追加」は「最近の失敗」にも残すチップで、通報はシートの中に出す。
    private static func failure(_ sheet: Sheet, reason: ErrorPresentation, handle: String?) -> Failure {
        let (title, style): (String, ActionFailure.Style?) = switch sheet {
        case .note: (AccountNoteTexts.saveFailure, .alert)
        case .report: (ReportTexts.submitFailure, nil)
        case .list: (ListMembershipModel.Operation.add.failureTitle, .chip(recording: .init(subject: nil)))
        }
        return Failure(title: OtherAccountTexts.title(title, handle: handle), reason: reason, style: style)
    }

    // MARK: - どのシートでも同じこと

    /// 読み込みも変更も、そのアカウントのサーバーに送る。
    @Test(arguments: Case.all)
    func everythingIsSentAsAccount(_ tested: Case) async throws {
        let fixture = try Fixture()
        let send = try await fixture.open(tested)

        #expect(try await send() == nil)

        let host = tested.asOther ? "other.example" : "me.example"
        let path = switch tested.sheet {
        case .note: "/api/v1/accounts/7/note"
        case .report: "/api/v1/reports"
        case .list: "/api/v1/lists/1/accounts"
        }
        #expect(fixture.changes == ["\(host)\(path)"])
        #expect(fixture.transport.requests.allSatisfy { $0.url?.host() == host })
    }

    /// 失敗の見出しと理由、出し方。ほかのアカウントなら、どのアカウントで行ったかを見出しの先頭に付ける。
    @Test(arguments: Case.all)
    func failureIsToldBySheetAndAccount(_ tested: Case) async throws {
        let fixture = try Fixture(refusal: 422)
        let send = try await fixture.open(tested)

        let failure = try await send()

        let reason = ErrorPresentation(MastodonAPIError(statusCode: 422, message: "断る理由", serverMessage: "断る理由"))
        #expect(failure == Self.failure(tested.sheet, reason: reason, handle: fixture.handle(asOther: tested.asOther)))
    }

    /// ログアウトされていたら、そのアカウントでログインし直すボタンを理由に添える。ウィンドウのアカウントなら、画面のログインし直しの案内にもつなげる。ほかのアカウントではつなげない。
    @Test(arguments: Case.all)
    func onlyCurrentAccountIsInvalidated(_ tested: Case) async throws {
        let fixture = try Fixture(refusal: 401)
        var invalidations = 0
        fixture.session.onCredentialsInvalid = { invalidations += 1 }
        let send = try await fixture.open(tested)

        let failure = try await send()

        let credential = tested.asOther ? fixture.other.credential : fixture.session.credential
        #expect(failure?.reason.loggedOutAccount == RequestAccount(credential, isOtherAccount: tested.asOther))
        #expect(invalidations == (tested.asOther ? 0 : 1))
        #expect(fixture.session.authorization.state == (tested.asOther ? .valid : .invalid))
    }

    /// シートを出している間にそのアカウントからログアウトしたら、何も送らずに、行えなかったことを伝える。
    @Test(arguments: Sheet.allCases)
    func loggedOutAccountSendsNothing(_ sheet: Sheet) async throws {
        let fixture = try Fixture()
        let send = try await fixture.open(Case(sheet: sheet, asOther: true))
        let sent = fixture.transport.requests.count

        try fixture.registry.remove(fixture.other.credential.id)
        let failure = try await send()

        let handle = fixture.other.credential.handle
        #expect(failure == Self.failure(sheet, reason: ErrorPresentation(RemovedAccount(handle: handle)), handle: handle))
        #expect(fixture.transport.requests.count == sent)
    }

    // MARK: - メモ

    /// 済んだことは、空にして保存したら消したこととして伝える。保存したメモは、そのアカウントの関係だけに入れる。
    @Test(arguments: [false, true], ["会ったことがある", ""])
    func savedNoteReachesAccountRelationships(asOther: Bool, note: String) async throws {
        let fixture = try Fixture()
        let editor = fixture.noteEditor(asOther: asOther)
        editor.text = note

        guard case .done(let notice) = await editor.save() else {
            Issue.record("済んだことになっていない")
            return
        }

        #expect(notice?.id == "user.noteSaved")
        #expect(notice?.kind == .success)
        #expect(notice?.title == OtherAccountTexts.title(note.isEmpty ? SessionTexts.noteDeleted : SessionTexts.noteSaved, handle: fixture.handle(asOther: asOther)))
        #expect(fixture.relationships(asOther: asOther)["7"]?.note == note)
        #expect(fixture.relationships(asOther: !asOther)["7"] == nil)
    }

    /// 保存している間に、ログアウトかアカウントの切り替えでセッションを閉じたら、途中で止めたことを失敗として伝えない。
    @Test(arguments: [false, true])
    func closingWhileSavingNoteTellsNothing(asOther: Bool) async throws {
        let fixture = try Fixture(isOpen: false)
        let editor = fixture.noteEditor(asOther: asOther)
        editor.text = "会ったことがある"
        let tasks = fixture.session.tasks.child()
        var results: [ServerAction.Outcome?] = []
        tasks.run(.action) { results.append(await editor.save()) }
        try await waitUntil { fixture.gate.waiterCount >= 1 }

        fixture.session.close()
        try await waitUntil { !results.isEmpty }

        #expect(results.allSatisfy { $0 == nil })
        #expect(fixture.relationships(asOther: asOther)["7"] == nil)
    }

    // MARK: - 通報

    /// ルールも、送る先のサーバーのものを読む。送れたことは、どのアカウントで送ったかを付けて伝える。
    @Test(arguments: [false, true])
    func submittedReportIsTold(asOther: Bool) async throws {
        let fixture = try Fixture()
        let draft = fixture.reportDraft(asOther: asOther)
        await draft.loadRules()
        draft.category = .spam

        let notice = try #require(await draft.submit())

        #expect(notice.id == "user.reported")
        #expect(notice.kind == .success)
        #expect(notice.title == OtherAccountTexts.title(SessionTexts.reported, handle: fixture.handle(asOther: asOther)))
        #expect(fixture.transport.requests.map { $0.url?.path() } == ["/api/v1/instance/rules", "/api/v1/reports"])
        #expect(fixture.transport.requests.allSatisfy { $0.url?.host() == (asOther ? "other.example" : "me.example") })
    }

    // MARK: - リストに追加

    /// 自分かどうかは、そのアカウントのIDで決める。
    @Test(arguments: [false, true], ["me", "other"])
    func myselfIsDecidedByAccount(asOther: Bool, accountID: String) throws {
        let fixture = try Fixture()

        #expect(fixture.listMembership(asOther: asOther, accountID: accountID).isMyself == (accountID == (asOther ? "other" : "me")))
    }

    /// シートで作ったリストは、ウィンドウのアカウントならタブの並びにも入れる。ほかのアカウントのリストは入れない。
    @Test(arguments: [false, true])
    func createdListEntersTabsOnlyForCurrentAccount(asOther: Bool) async throws {
        let fixture = try Fixture()
        let model = fixture.listMembership(asOther: asOther)

        let list = try await model.create(title: "仕事")

        #expect(model.lists == [list])
        let tabs = fixture.session.settings.tabLayout(for: fixture.session.credential.handle).elements
        #expect(tabs.contains(.item(.list(id: list.id, title: "仕事"), isVisible: true)) == !asOther)
        #expect((fixture.session.lists.list(list.id) != nil) == !asOther)
    }

    /// シートの中でフォローして変わった関係は、そのアカウントの関係だけに入れ、開いている画面に、フォローを変えたこととして伝える。
    @Test(arguments: [false, true])
    func followInSheetReachesAccountRelationships(asOther: Bool) async throws {
        let fixture = try Fixture(isFollowing: false)
        let owner = NSObject()
        var changedFollows: [String] = []
        fixture.relationships(asOther: asOther).addListener(owner: owner) { if case .followChanged(let id) = $0 { changedFollows.append(id) } }
        let model = fixture.listMembership(asOther: asOther)
        await model.load()?.value
        #expect(model.toggle("1") == .needsFollow)

        model.followAndAdd("1")
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(changedFollows == ["7"])
        #expect(fixture.relationships(asOther: asOther)["7"]?.following == true)
        #expect(fixture.relationships(asOther: !asOther)["7"] == nil)
        withExtendedLifetime(owner) {}
    }

    /// フォローの確認と、リストを作れなかったことの見出しには、ほかのアカウントのときだけ、そのアカウントの名前を入れる。
    @Test(arguments: [false, true])
    func listTextsNameOnlyOtherAccount(asOther: Bool) throws {
        let fixture = try Fixture()
        let model = fixture.listMembership(asOther: asOther)
        let actor = asOther ? fixture.other.actor : nil

        #expect(model.followConfirmation == .followToList(acct: Self.relation.acct, actor: actor))
        #expect(model.createFailureTitle == ListTexts.createFailure(account: actor))
    }
}
