import Foundation
@testable import Scia
import SciaCore
import SciaTesting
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
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            encoder.dateEncodingStrategy = .iso8601
            statuses = try encoder.encode(StatusFactory.make(count: 30, startingAt: 1_000))
        }
        return (200, Data(#"{"accounts":[],"hashtags":[],"statuses":\#(String(decoding: statuses, as: UTF8.self))}"#.utf8))
    }

    /// 語を渡して開いたら、欄の語を替えてフォーカスを外し、一番上から見せる。欄にフォーカスを入れると候補に替わり、検索欄を閉じると、見ていた位置に戻す。
    @Test func fieldAndScrollPositionFollowResults() async throws {
        let session = try sessions.make(transport: ScriptedTransport(Self.respond))
        let model = SearchScreenModel(recents: RecentSearches(defaults: TestScratch.defaults("SearchScreenTests"), account: "@alice@example.social"), session: session)
        let search = SearchViewController()
        search.makeList = { TimelineViewController(texts: .search(.all, query: ""), settings: session.settings) { nil } }
        search.model = model
        let window = try Self.window(showing: search)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            session.close()
        }
        let searchController = try #require(search.navigationItem.searchController)
        let field = searchController.searchBar.searchTextField
        try await waitUntil { field.isFirstResponder }
        field.insertText("cat")
        #expect(!model.isShowingResults)
        #expect(model.showsList)

        search.submit("dog")
        #expect(field.text == "dog")
        #expect(!field.isFirstResponder)
        #expect(model.isShowingResults)
        let list = try #require(search.shownList)
        try await waitUntil { list.displayedItemIDs.count > 30 }
        #expect(list.isAtTop)

        list.collectionView.contentOffset.y += 600
        list.collectionView.layoutIfNeeded()
        let offset = list.collectionView.contentOffset.y
        field.becomeFirstResponder()
        #expect(!model.isShowingResults)
        #expect(list.isAtTop)
        search.didDismissSearchController(searchController)
        #expect(model.isShowingResults)
        #expect(abs(list.collectionView.contentOffset.y - offset) < 1)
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
