import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 自分のリストの読み込みと、作る、変える、消すこと、タブの並びへの反映。
@Suite(.scratch)
@MainActor
struct AccountListsTests {
    /// サーバーへのリクエストの種類。
    enum Operation: CaseIterable {
        case load, create, update, delete
    }

    @MainActor
    private final class Opened {
        let session: AccountSession
        private(set) var events: [AccountLists.Event] = []
        private(set) var failures: [ActionFailure] = []
        /// 作るか名前を変えたときに受け取ったもの。変えられたらnil。
        private(set) var completions: [ErrorPresentation?] = []
        var lists: AccountLists { session.lists }

        /// - Parameter layout: 前の起動で保存したタブの並び。
        init(_ server: ListsServer, layout: [MenuLayout<TabItem>.Element] = [.item(.home, isVisible: true)]) {
            let settings = AppSettings(defaults: TestScratch.defaults("AccountListsTests"))
            settings.setTabLayout(MenuLayout(elements: layout), for: TimelineModelFixtures.credential().handle)
            session = AccountSession.testing(transport: server, settings: settings)
            lists.onEvent = { [weak self] in self?.events.append($0) }
            lists.onFailure = { [weak self] in self?.failures.append($0) }
        }

        var layout: MenuLayout<TabItem> { session.settings.tabLayout(for: session.credential.handle) }

        /// 並びにあるリスト。無効のものは、名前の後ろにそう書く。
        var tabs: [String] {
            layout.elements.compactMap { element in
                guard case .item(.list(let id, let title), let isVisible) = element else { return nil }
                return "\(id) \(title)" + (isVisible ? "" : "（無効）")
            }
        }

        func complete(_ reason: ErrorPresentation?) { completions.append(reason) }
    }

    private static func list(_ id: String, _ title: String, isVisible: Bool = true) -> MenuLayout<TabItem>.Element {
        .item(.list(id: id, title: title), isVisible: isVisible)
    }

    // MARK: - リストを並べる画面

    /// まだ読めていないこと、読めなかったこと、リストがないことを分ける。再読み込みを始めても、使う人が頼んだときのほかは、応答が届くまで理由を残す。一度読めたら、そのあと読めなくても、並べたものを残す。
    @Test func contentTellsUnreadFailedAndEmptyApart() async throws {
        let server = ListsServer()
        let opened = Opened(server)
        #expect(opened.lists.content == .loading)

        server.refuse(.load)
        await opened.lists.reload(purpose: .display)?.value
        let failure = try #require(opened.lists.loadFailure)
        #expect(opened.lists.content == .failed(failure))

        for (purpose, contentWhileLoading) in [(RequestPurpose.display, AccountLists.Content.failed(failure)), (.action, .loading)] {
            if purpose == .action { server.accept() }
            let gate = server.hold(.load)
            let loading = opened.lists.reload(purpose: purpose)
            #expect(opened.lists.content == contentWhileLoading)
            gate.open()
            await loading?.value
        }
        #expect(opened.lists.content == .loaded([]))

        server.refuse(.load)
        await opened.lists.reload(purpose: .display)?.value
        #expect(opened.lists.content == .loaded([]))
        #expect(opened.lists.loadFailure != nil)
    }

    /// 前の起動で読めたリストは、読む前にも、読めなかったときにも並べる。読めなければ、タブの並びも変えない。
    @Test func savedListsAreShownUntilRead() async {
        let server = ListsServer()
        server.refuse(.load)
        let opened = Opened(server, layout: [.item(.home, isVisible: true), Self.list("1", "友だち", isVisible: false)])
        let saved = opened.layout
        #expect(opened.lists.content == .loaded([AccountLists.Row(id: "1", title: "友だち")]))

        await opened.lists.reload(purpose: .display)?.value
        #expect(opened.lists.content == .loaded([AccountLists.Row(id: "1", title: "友だち")]))
        #expect(opened.layout == saved)
        #expect(opened.events.isEmpty)
    }

    /// 一度も読めていないうちにリストを作っても、読めたことにはしない。作ったリストを消したら、読めなかったことをまた出す。
    @Test func creatingBeforeReadingIsNotReading() async throws {
        let server = ListsServer(("1", "友だち"))
        server.refuse(.load)
        let opened = Opened(server)
        await opened.lists.reload(purpose: .display)?.value
        let failure = try #require(opened.lists.loadFailure)

        opened.lists.create(title: "仕事") { opened.complete($0) }
        try await waitUntil { opened.tabs == ["2 仕事"] }
        #expect(opened.lists.content == .loaded([AccountLists.Row(id: "2", title: "仕事")]))
        opened.lists.delete("2")
        try await waitUntil { opened.tabs.isEmpty }
        #expect(opened.lists.content == .failed(failure))
    }

    // MARK: - 読む

    /// 読んだリストをタブの並びに反映し、消えていたリストを伝える。まだなかったリストは、無効にして最後のリストのすぐ後ろに足す。ほかの端末で変えた名前は並びにだけ入れ、開いているタブには伝えない。
    @Test func readingUpdatesLayout() async {
        let server = ListsServer(("1", "親友"), ("2", "仕事"))
        let opened = Opened(server, layout: [Self.list("1", "友だち"), Self.list("9", "消したリスト"), .item(.home, isVisible: true)])
        await opened.lists.reload(purpose: .display)?.value
        #expect(opened.layout.elements.prefix(3) == [Self.list("1", "親友"), Self.list("2", "仕事", isVisible: false), .item(.home, isVisible: true)])
        #expect(opened.events == [.missing(ids: ["9"])])
        #expect(opened.lists.list("1")?.title == "親友")
    }

    /// 読んでいる途中に頼まれた分は、その読み込みに任せる。あとから頼んだ側も、その読み込みが終わるのを待って、読めたかを確かめられる。終わったあとに頼まれたら、新しく読む。
    @Test(arguments: [false, true])
    func readingIsNotRepeated(isRefused: Bool) async throws {
        let server = ListsServer(("1", "友だち"))
        if isRefused { server.refuse(.load) }
        let opened = Opened(server)
        let gate = server.hold(.load)
        opened.lists.reload(purpose: .display)
        try await waitUntil { gate.waiterCount == 1 }
        let second = try #require(opened.lists.reload(purpose: .action))
        gate.open()
        await second.value
        #expect((opened.lists.loadFailure != nil) == isRefused)
        #expect((opened.lists.list("1") == nil) == isRefused)
        #expect(server.log == ["読む"])

        await opened.lists.reload(purpose: .action)?.value
        #expect(server.log == ["読む", "読む"])
    }

    enum Change: CaseIterable {
        case create, rename, delete
    }

    /// 読んでいる間にアプリの中で変えたら、その変更が入っていない応答は使わず、もう一度読む。作ったリストは消えず、名前は戻らず、消したリストは現れない。
    @Test(arguments: Change.allCases)
    func changeWhileReadingIsKept(change: Change) async throws {
        let server = ListsServer(("1", "友だち"))
        let opened = Opened(server, layout: [Self.list("1", "友だち")])
        let gate = server.hold(.load)
        let reading = opened.lists.reload(purpose: .display)
        try await waitUntil { gate.waiterCount == 1 }

        let changed: [String]
        switch change {
        case .create:
            opened.lists.create(title: "仕事") { opened.complete($0) }
            changed = ["1 友だち", "2 仕事"]
        case .rename:
            opened.lists.rename("1", to: "親友") { opened.complete($0) }
            changed = ["1 親友"]
        case .delete:
            opened.lists.delete("1")
            changed = []
        }
        try await waitUntil { opened.tabs == changed }
        gate.open()
        await reading?.value
        #expect(opened.tabs == changed)
        #expect(server.log.count { $0 == "読む" } == 2)
        #expect(!opened.events.contains { if case .missing = $0 { true } else { false } })
    }

    // MARK: - 作る、変える、消す

    /// 作ったリストは、再読み込みを待たずに、有効にして並びの末尾に足す。作れなければ、理由だけを渡す。
    @Test func createdListIsAddedAsVisibleTab() async throws {
        let server = ListsServer(("1", "友だち"))
        let opened = Opened(server, layout: [Self.list("1", "友だち"), .item(.home, isVisible: true)])
        opened.lists.create(title: "仕事") { opened.complete($0) }
        try await waitUntil { opened.completions.count >= 1 }
        #expect(opened.completions == [nil])
        #expect(opened.layout.elements.last == Self.list("2", "仕事"))
        #expect(opened.lists.list("2") != nil)

        server.refuse(.create)
        opened.lists.create(title: "家族") { opened.complete($0) }
        try await waitUntil { opened.completions.count >= 2 }
        #expect(opened.completions.last != .some(nil))
        #expect(opened.tabs == ["1 友だち", "2 仕事"])
        #expect(opened.failures.isEmpty)
    }

    /// 同じリストの変更は、前の変更の応答を待ってから、そのときの名前で送る。名前を変えてから設定を変えても、名前は戻らない。
    @Test func changesAreSentInOrderWithLatestTitle() async throws {
        let server = ListsServer(("1", "友だち"))
        let opened = Opened(server)
        await opened.lists.reload(purpose: .display)?.value
        let selected = try #require(opened.lists.list("1"))
        let gate = server.hold(.update)
        opened.lists.rename("1", to: "親友") { opened.complete($0) }
        opened.lists.setRepliesPolicy(.noReplies, of: selected)
        opened.lists.setExclusive(true, of: selected)
        try await waitUntil { gate.waiterCount == 1 }
        #expect(server.log == ["読む", "1を変える 親友"])

        gate.open()
        try await waitUntil { opened.lists.list("1")?.exclusive == true }
        #expect(server.log.dropFirst() == ["1を変える 親友", "1を変える 親友 replies_policy=none", "1を変える 親友 exclusive=true"])
        #expect(opened.lists.list("1") == MastodonList(id: "1", title: "親友", repliesPolicy: .noReplies, exclusive: true))
        #expect(opened.completions == [nil])
        // 設定だけを変えたことは伝えない。
        #expect(opened.events == [.renamed(id: "1", title: "親友")])
    }

    /// 前の変更で、もうその名前になっていれば送らない。まだ読めていなければ、並びにある名前と比べる。
    @Test func renamingToCurrentTitleIsNotSent() async throws {
        let server = ListsServer(("1", "友だち"))
        let opened = Opened(server, layout: [Self.list("1", "友だち")])
        opened.lists.rename("1", to: "友だち") { opened.complete($0) }
        opened.lists.rename("1", to: "親友") { opened.complete($0) }
        opened.lists.rename("1", to: "親友") { opened.complete($0) }
        try await waitUntil { opened.completions.count >= 3 }
        #expect(opened.completions == [nil, nil, nil])
        #expect(server.log == ["1を変える 親友"])
        #expect(opened.tabs == ["1 親友"])
    }

    /// 変えられなければ、名前と設定と並びを残す。名前は入力に戻せるよう理由を渡し、設定と削除は選択し直せるので、チップで伝えて「最近の失敗」に残す。
    @Test func refusedChangesKeepList() async throws {
        let server = ListsServer(("1", "友だち"))
        let opened = Opened(server)
        await opened.lists.reload(purpose: .display)?.value
        let before = try #require(opened.lists.list("1"))
        server.refuse(.update, .delete)

        opened.lists.rename("1", to: "親友") { opened.complete($0) }
        try await waitUntil { opened.completions.count >= 1 }
        #expect(opened.completions.first != .some(nil))
        #expect(opened.failures.isEmpty)

        opened.lists.setRepliesPolicy(.noReplies, of: before)
        opened.lists.setExclusive(true, of: before)
        opened.lists.delete("1")
        try await waitUntil { opened.failures.count >= 3 }
        #expect(Set(opened.failures.map(\.title)) == [ListTexts.repliesPolicyFailure, ListTexts.exclusiveFailure, ListTexts.deleteFailure])
        #expect(opened.failures.allSatisfy { $0.style == .chip(recording: .init(subject: nil)) })
        #expect(opened.lists.list("1") == before)
        #expect(opened.tabs == ["1 友だち（無効）"])
        #expect(opened.events.isEmpty)
    }

    /// 消したリストは、再読み込みを待たずに並びから外す。消す前に送った変更の応答があとから届いても、並びに戻さない。
    @Test func deletedListDoesNotReturn() async throws {
        let server = ListsServer(("1", "友だち"), ("2", "仕事"))
        let opened = Opened(server)
        await opened.lists.reload(purpose: .display)?.value
        let gate = server.hold(.update)
        opened.lists.rename("1", to: "親友") { opened.complete($0) }
        try await waitUntil { gate.waiterCount == 1 }
        opened.lists.delete("1")
        try await waitUntil { opened.events == [.deleted(id: "1")] }

        gate.open()
        try await waitUntil { opened.completions.count >= 1 }
        #expect(opened.lists.list("1") == nil)
        // 最初の並びに戻しても、足し直すのは残っているリストだけ。
        opened.session.settings.setTabLayout(TabItem.defaultLayout, for: opened.session.credential.handle)
        try await waitUntil { opened.tabs == ["2 仕事（無効）"] }
        #expect(opened.events == [.deleted(id: "1")])
    }

    // MARK: - ほかの画面とのつながり

    /// 「リストに追加」のシートで作った自分のリストも、タブの並びに入る。「別のアカウントで」開いたシートで作ったリストは入れない。
    @Test(.requestPurpose(.action)) func listCreatedInSheetEntersLayout() async throws {
        let server = ListsServer()
        let opened = Opened(server)
        _ = try await ListMembershipModel.API(client: opened.session.client, accountID: "7", acct: "carol").create("ほかのアカウント")
        #expect(opened.tabs.isEmpty)

        _ = try await opened.session.listMembershipAPI(accountID: "7", acct: "carol").create("仕事")
        #expect(opened.tabs == ["2 仕事"])
        #expect(opened.lists.list("2") != nil)
    }

    /// シートでリストを作っている間に閉じたら、作れた応答が届いても並びに入れない。シートの処理は、セッションを閉じても止まらない。
    @Test(.requestPurpose(.action)) func listCreatedInSheetAfterClosingIsDiscarded() async throws {
        let server = ListsServer()
        let opened = Opened(server)
        let saved = opened.layout
        let gate = server.hold(.create)
        async let created = opened.session.listMembershipAPI(accountID: "7", acct: "carol").create("仕事")
        try await waitUntil { gate.waiterCount == 1 }
        opened.session.close()
        gate.open()
        #expect(try await created.id == "1")
        #expect(opened.layout == saved)
    }

    /// 閉じたあとに届いた応答は、並びにも画面にも反映しない。ログアウトでは、保存した並びを消してから閉じるので、書き戻さない。
    @Test(arguments: Operation.allCases)
    func responsesAfterClosingAreDiscarded(operation: Operation) async throws {
        let server = ListsServer(("1", "友だち"), ("2", "仕事"))
        let opened = Opened(server, layout: [Self.list("1", "友だち")])
        let saved = opened.layout
        let gate = server.hold(operation, answersCancelled: true)
        switch operation {
        case .load: opened.lists.reload(purpose: .display)
        case .create: opened.lists.create(title: "家族") { opened.complete($0) }
        case .update: opened.lists.rename("1", to: "親友") { opened.complete($0) }
        case .delete: opened.lists.delete("1")
        }
        try await waitUntil { gate.waiterCount == 1 }
        opened.session.close()
        gate.open()
        await opened.session.tasks.waitForRunning()
        try await waitUntil { server.answered == 1 }
        #expect(opened.layout == saved)
        #expect(opened.events.isEmpty && opened.failures.isEmpty && opened.completions.isEmpty)
        #expect(opened.lists.reload(purpose: .action) == nil)
    }
}

/// 自分のリストを持つサーバー。応答の中身は届いた時点のもので作り、門で遅らせるのは返すのだけ。
private final class ListsServer: HTTPTransport {
    typealias Operation = AccountListsTests.Operation

    private struct Stored {
        let id: String
        var title: String
        var repliesPolicy = "list"
        var exclusive = false

        var json: [String: Any] { ["id": id, "title": title, "replies_policy": repliesPolicy, "exclusive": exclusive] }
    }

    private struct State {
        var lists: [Stored] = []
        var gates: [Operation: Gate] = [:]
        /// 待っている間に取り消されても、門が開いたら応答を返すもの。
        var answeringCancelled: Set<Operation> = []
        var refused: Set<Operation> = []
        var log: [String] = []
        var answered = 0
    }

    private let state = Mutex(State())

    init(_ lists: (id: String, title: String)...) {
        state.withLock { $0.lists = lists.map { Stored(id: $0.id, title: $0.title) } }
    }

    /// 届いたリクエスト。
    var log: [String] { state.withLock { $0.log } }
    /// 応答を返した回数。
    var answered: Int { state.withLock { $0.answered } }

    /// `operation`の応答を、返した門を開くまで返さない。
    /// - Parameter answersCancelled: 待っている間に取り消されても、門が開いたら応答を返す。取り消しと入れ違いに届いた応答の代わりにする。
    func hold(_ operation: Operation, answersCancelled: Bool = false) -> Gate {
        let gate = Gate()
        state.withLock { state in
            state.gates[operation] = gate
            if answersCancelled { state.answeringCancelled.insert(operation) }
        }
        return gate
    }

    func refuse(_ operations: Operation...) { state.withLock { $0.refused.formUnion(operations) } }

    func accept() { state.withLock { $0.refused = [] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let form = URLComponents(string: "?" + String(decoding: request.httpBody ?? Data(), as: UTF8.self))?.queryItems ?? []
        let id = url.pathComponents.last ?? ""
        let operation: Operation = switch request.httpMethod {
        case "POST": .create
        case "PUT": .update
        case "DELETE": .delete
        default: .load
        }
        let (gate, answersCancelled, isRefused, body) = state.withLock { state -> (Gate?, Bool, Bool, Data?) in
            let isRefused = state.refused.contains(operation)
            let answer = Self.handle(operation, id: id, form: form, isRefused: isRefused, in: &state)
            let body = isRefused ? Data(#"{"error":"This action is not allowed"}"#.utf8) : answer
            return (state.gates[operation], state.answeringCancelled.contains(operation), isRefused, body)
        }
        if answersCancelled {
            // 別のタスクで待つと、呼び出し元の取り消しが届かない。
            try await Task { try await gate?.wait() }.value
        } else {
            try await gate?.wait()
        }
        state.withLock { $0.answered += 1 }
        return (try #require(body), try #require(HTTPURLResponse(url: url, statusCode: isRefused ? 403 : 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])))
    }

    /// 断るものも、届いたことは残す。
    private static func handle(_ operation: Operation, id: String, form: [URLQueryItem], isRefused: Bool, in state: inout State) -> Data? {
        func value(_ name: String) -> String? { form.first { $0.name == name }?.value }
        let settings = form.filter { $0.name != "title" }.map { " \($0.name)=\($0.value ?? "")" }.joined()
        switch operation {
        case .load:
            state.log.append("読む")
            return isRefused ? nil : try? JSONSerialization.data(withJSONObject: state.lists.map(\.json))
        case .create:
            state.log.append("作る \(value("title") ?? "")")
            guard !isRefused else { return nil }
            let created = Stored(id: String((state.lists.compactMap { Int($0.id) }.max() ?? 0) + 1), title: value("title") ?? "")
            state.lists.append(created)
            return try? JSONSerialization.data(withJSONObject: created.json)
        case .update:
            state.log.append("\(id)を変える \(value("title") ?? "")\(settings)")
            guard !isRefused, let index = state.lists.firstIndex(where: { $0.id == id }) else { return nil }
            state.lists[index].title = value("title") ?? ""
            if let policy = value("replies_policy") { state.lists[index].repliesPolicy = policy }
            if let exclusive = value("exclusive") { state.lists[index].exclusive = exclusive == "true" }
            return try? JSONSerialization.data(withJSONObject: state.lists[index].json)
        case .delete:
            state.log.append("\(id)を消す")
            guard !isRefused else { return nil }
            state.lists.removeAll { $0.id == id }
            return Data("{}".utf8)
        }
    }
}
