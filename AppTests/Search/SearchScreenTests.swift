import Foundation
@testable import Scia
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit

/// 検索の画面が、検索欄で起きたことをモデルへ伝え、欄の語とスクロール位置を結果に合わせること。候補と結果のどちらを並べるかは`SearchScreenModelTests`で確かめる。
@MainActor
@Suite(.serialized, .failureState, .scratch)
struct SearchScreenTests {
    private let sessions = TestAccountSessions()

    /// 投稿だけが30件見つかるサーバー。
    private nonisolated static func respond(to request: URLRequest) throws -> (Int, Data) {
        let items = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        guard request.url?.path() == "/api/v2/search" else { return (200, Data("[]".utf8)) }
        var statuses = Data("[]".utf8)
        if items.contains(URLQueryItem(name: "type", value: "statuses")) {
            statuses = try encoded(StatusFactory.make(count: 30, startingAt: 1_000))
        }
        return (200, Data(#"{"accounts":[],"hashtags":[],"statuses":\#(String(decoding: statuses, as: UTF8.self))}"#.utf8))
    }

    /// 語を渡して開いたら、欄の語を替えてフォーカスを外す。
    @Test func submittingReplacesTextAndEndsEditing() async throws {
        let session = try sessions.make(transport: ScriptedTransport(Self.respond))
        let (search, model, window) = try makeScreen(session)
        defer { close(window, session) }
        let field = try #require(search.navigationItem.searchController).searchBar.searchTextField
        try await waitUntil { field.isFirstResponder }
        field.insertText("cat")
        #expect(!model.isShowingResults)
        #expect(model.showsList)

        // 検索欄が開く動きの途中に確定すると、開き終えたときにUIKitがフォーカスを戻す。このあとは待たずに確かめる。
        search.submit("dog")
        #expect(field.text == "dog")
        #expect(!field.isFirstResponder)
        #expect(model.isShowingResults)
    }

    /// 結果は一番上から見せる。検索欄にフォーカスを入れると候補に替わり、検索欄を閉じると、見ていた位置に戻す。
    @Test func closingFieldRestoresScrollPosition() async throws {
        let session = try sessions.make(transport: ScriptedTransport(Self.respond))
        let (search, model, window) = try makeScreen(session)
        defer { close(window, session) }
        let searchController = try #require(search.navigationItem.searchController)
        search.submit("dog")
        let list = try #require(search.shownList)
        try await waitUntil { list.displayedItemIDs.count > 30 }
        #expect(list.isAtTop)

        list.collectionView.contentOffset.y += 600
        list.collectionView.layoutIfNeeded()
        let offset = list.collectionView.contentOffset.y
        searchController.searchBar.searchTextField.becomeFirstResponder()
        #expect(!model.isShowingResults)
        #expect(list.isAtTop)
        search.didDismissSearchController(searchController)
        #expect(model.isShowingResults)
        #expect(abs(list.collectionView.contentOffset.y - offset) < 1)
    }

    /// 電波がつながっていない状態から戻った回数。
    @MainActor
    @Observable
    fileprivate final class Network {
        var recoveryCount = 0
    }

    /// 電波が戻って読めるようになる種類。どちらも、見つかるものがあるときとないときを確かめる。
    struct Recovery: Sendable, CustomTestStringConvertible {
        let types: [String]
        let findsAny: Bool
        var testDescription: String { types.joined(separator: "+") + (findsAny ? "" : "（0件）") }

        static let all = [["accounts"], ["hashtags"], ["accounts", "hashtags"]].flatMap { types in [true, false].map { Recovery(types: types, findsAny: $0) } }
    }

    /// 電波が戻ったときに見ている場所。
    enum ReadingPlace: CaseIterable, Sendable {
        /// 一番上。
        case top
        /// 読めなかった種類の見出しが、上端に半分かかっている。
        case heading
        /// 読めなかったことの行が、上端に半分かかっている。
        case failure
        /// 投稿だけが見えている。
        case statuses
    }

    /// 投稿を読んでいる途中に電波が戻り、読めていなかったユーザーかハッシュタグが上に入っても、読んでいる投稿は画面上で動かない。一番上にいれば、入った結果を見せる。
    /// 見つからずに上の行が減って、位置を保つと一番上の行より上が空くときは、空いたままにせず、最上部まで詰める。
    @Test(arguments: Recovery.all, ReadingPlace.allCases)
    func recoveredResultsDoNotMoveReadingRow(recovery: Recovery, place: ReadingPlace) async throws {
        let fails = Mutex(true)
        let accounts = String(decoding: try Self.encoded((1...6).map { Account(id: "a\($0)", username: "user\($0)", acct: "user\($0)", displayName: "ユーザー\($0)", avatar: nil) }), as: UTF8.self)
        let hashtags = (1...4).map { #"{"name":"tag\#($0)","url":"https://example.social/tags/tag\#($0)","history":[]}"# }.joined(separator: ",")
        let transport = ScriptedTransport { request in
            let type = Self.type(of: request)
            guard type == "accounts" || type == "hashtags" else { return try Self.respond(to: request) }
            let isRecovering = recovery.types.contains(type)
            guard !isRecovering || !fails.withLock({ $0 }) else { return (500, Data()) }
            let isFound = !isRecovering || recovery.findsAny
            return (200, Data(#"{"accounts":[\#(isFound && type == "accounts" ? String(accounts.dropFirst().dropLast()) : "")],"hashtags":[\#(isFound && type == "hashtags" ? hashtags : "")],"statuses":[]}"#.utf8))
        }
        let session = try sessions.make(transport: transport)
        let network = Network()
        session.observeRecoveries { network.recoveryCount }
        let (search, _, window) = try makeScreen(session)
        defer { close(window, session) }
        search.submit("dog")
        let list = try #require(search.shownList)
        let failures = recovery.types.map { TimelineEntry.ID.search("failed-\($0)") }
        // 投稿の見出しと30件は、一番下に並ぶ。
        try await waitUntil { list.displayedItemIDs.dropLast(30).last == .search("heading-statuses") && failures.allSatisfy(list.displayedItemIDs.contains) }
        let statuses = Array(list.displayedItemIDs.suffix(30))
        try Self.scroll(list, to: place, failed: recovery.types[0])
        let reading = statuses[place == .statuses ? 7 : 0]
        let before = try #require(Self.minY(of: reading, in: list, window: window))

        fails.withLock { $0 = false }
        network.recoveryCount += 1
        try await waitUntil { !failures.contains(where: list.displayedItemIDs.contains) }
        try await waitUntil { !list.isScrollingToTop }

        // ユーザーの結果があれば、ハッシュタグの見出しと行が消えても、上は空かない。
        let leavesGap = !recovery.findsAny && recovery.types[0] == "accounts" && place != .statuses
        if place == .top || leavesGap {
            #expect(abs(list.collectionView.contentOffset.y + list.collectionView.adjustedContentInset.top) < 1)
        } else {
            let after = try #require(Self.minY(of: reading, in: list, window: window), "読んでいた投稿が画面の外へ出ました")
            #expect(abs(after - before) < 1, "読んでいた投稿が\(after - before)pt動きました")
        }
    }

    /// 打ち直している間に電波が戻り、読めていなかったハッシュタグが上に入っても、検索欄を閉じたら、読んでいた投稿を同じ高さに戻す。一番上にいれば、一番上に戻す。
    @Test(arguments: ReadingPlace.allCases)
    func closingFieldRestoresReadingRowBelowRecoveredResults(place: ReadingPlace) async throws {
        let isDown = Mutex(true)
        let accountRequests = Mutex(0)
        let session = try sessions.make(transport: ScriptedTransport { request in
            switch Self.type(of: request) {
            case "accounts": accountRequests.withLock { $0 += 1 }
            case "hashtags" where !isDown.withLock({ $0 }):
                let hashtags = (1...4).map { #"{"name":"tag\#($0)","url":"https://example.social/tags/tag\#($0)","history":[]}"# }.joined(separator: ",")
                return (200, Data(#"{"accounts":[],"hashtags":[\#(hashtags)],"statuses":[]}"#.utf8))
            case "hashtags": break
            default: return try Self.respond(to: request)
            }
            return (500, Data())
        })
        let network = Network()
        session.observeRecoveries { network.recoveryCount }
        let (search, model, window) = try makeScreen(session)
        defer { close(window, session) }
        let searchController = try #require(search.navigationItem.searchController)
        search.submit("dog")
        let list = try #require(search.shownList)
        try await waitUntil { [.search("failed-accounts"), .search("failed-hashtags"), .search("heading-statuses")].allSatisfy(list.displayedItemIDs.contains) }
        try Self.scroll(list, to: place, failed: "hashtags")
        let reading = Array(list.displayedItemIDs.suffix(30))[place == .statuses ? 7 : 0]
        let before = try #require(Self.minY(of: reading, in: list, window: window))

        searchController.searchBar.searchTextField.becomeFirstResponder()
        #expect(!model.isShowingResults)
        isDown.withLock { $0 = false }
        network.recoveryCount += 1
        // 下の種類から順に読むので、ユーザーを読み始めていれば、ハッシュタグの結果は届いている。
        try await waitUntil { accountRequests.withLock { $0 } == 2 }
        search.didDismissSearchController(searchController)

        #expect(model.isShowingResults)
        #expect(!list.displayedItemIDs.contains(.search("failed-hashtags")))
        if place == .top {
            #expect(list.isAtTop)
        } else {
            let after = try #require(Self.minY(of: reading, in: list, window: window), "読んでいた投稿が画面の外へ出ました")
            #expect(abs(after - before) < 1, "読んでいた投稿が\(after - before)pt動きました")
        }
    }

    /// 打ち直している間に、読んでいた投稿がなくなっていたら、同じスクロール位置に戻す。
    @Test func closingFieldKeepsOffsetWhenReadingRowIsGone() async throws {
        let isRefreshing = Mutex(false)
        let gate = Gate()
        let session = try sessions.make(transport: ScriptedTransport { request in
            guard Self.type(of: request) == "statuses", isRefreshing.withLock({ $0 }) else { return try Self.respond(to: request) }
            try await gate.wait()
            let statuses = try Self.encoded(StatusFactory.make(count: 30, startingAt: 5_000))
            return (200, Data(#"{"accounts":[],"hashtags":[],"statuses":\#(String(decoding: statuses, as: UTF8.self))}"#.utf8))
        })
        let (search, model, window) = try makeScreen(session)
        defer { close(window, session) }
        let searchController = try #require(search.navigationItem.searchController)
        search.submit("dog")
        let list = try #require(search.shownList)
        try await waitUntil { list.displayedItemIDs.count > 30 }
        list.collectionView.contentOffset.y += 600
        list.collectionView.layoutIfNeeded()
        let offset = list.collectionView.contentOffset.y
        let reading = try #require(list.currentAnchor()?.id)

        isRefreshing.withLock { $0 = true }
        let refreshing = Task { _ = await model.refresh() }
        try await waitUntil { gate.waiterCount == 1 }
        searchController.searchBar.searchTextField.becomeFirstResponder()
        gate.open()
        await refreshing.value
        search.didDismissSearchController(searchController)

        #expect(!list.displayedItemIDs.contains(reading))
        #expect(abs(list.collectionView.contentOffset.y - offset) < 1)
    }

    /// 検索の画面を作り、ウィンドウに出す。
    private func makeScreen(_ session: AccountSession) throws -> (search: SearchViewController, model: SearchScreenModel, window: UIWindow) {
        let model = SearchScreenModel(recents: RecentSearches(defaults: TestScratch.defaults("SearchScreenTests"), account: "@alice@example.social"), session: session)
        let search = SearchViewController()
        search.makeList = { TimelineViewController(texts: .search(.all, query: ""), settings: session.settings) { nil } }
        search.model = model
        return (search, model, try Self.window(showing: search))
    }

    private func close(_ window: UIWindow, _ session: AccountSession) {
        window.isHidden = true
        window.rootViewController = nil
        session.close()
    }

    /// `place`までスクロールする。`type`は、読めなかった種類。
    private static func scroll(_ list: TimelineViewController, to place: ReadingPlace, failed type: String) throws {
        let edge: TimelineEntry.ID
        switch place {
        case .top: return
        case .heading: edge = .search("heading-\(type)")
        case .failure: edge = .search("failed-\(type)")
        // 30件の投稿は、一番下に並ぶ。
        case .statuses: edge = try #require(list.displayedItemIDs.suffix(25).first)
        }
        let index = try #require(list.displayedItemIDs.firstIndex(of: edge))
        // 行の高さは、画面に入るまで見積もりなので、合わせ直す。
        for _ in 0..<3 {
            list.collectionView.layoutIfNeeded()
            let frame = try #require(list.collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame)
            list.collectionView.contentOffset.y = frame.midY - list.collectionView.adjustedContentInset.top
        }
        list.collectionView.layoutIfNeeded()
        #expect(list.currentAnchor()?.id == edge)
    }

    /// 探す種類。
    private nonisolated static func type(of request: URLRequest) -> String {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }?.first { $0.name == "type" }?.value ?? ""
    }

    private nonisolated static func encoded(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    /// 行の上端の、ウィンドウの中での位置。見えていなければnil。
    private static func minY(of id: TimelineEntry.ID, in list: TimelineViewController, window: UIWindow) -> CGFloat? {
        list.collectionView.layoutIfNeeded()
        guard let index = list.displayedItemIDs.firstIndex(of: id), let cell = list.collectionView.cellForItem(at: IndexPath(item: index, section: 0)) else { return nil }
        return cell.convert(cell.bounds, to: window).minY
    }

    private static func window(showing search: SearchViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = UINavigationController(rootViewController: search)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }
}
