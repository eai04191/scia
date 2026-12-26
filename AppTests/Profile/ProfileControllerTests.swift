import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// プロフィールの画面が、`ProfileModel`から受け取ったものを、ヘッダーとその下の並びに出すこと。
/// いつ何を読むかは、SciaCoreの`ProfileModelTests`で確かめる。
@Suite(.scratch, .failureState)
@MainActor
struct ProfileControllerTests {
    private let sessions = TestAccountSessions()

    @MainActor
    private struct Opened {
        let viewController: TimelineViewController
        let window: UIWindow
        let session: AccountSession
        let clock: TestClock

        var header: ProfileHeaderView {
            get throws { try #require(viewController.view.descendants(of: ProfileHeaderView.self).first) }
        }

        var followButton: ProfileFollowButton {
            get throws { try #require(viewController.view.descendants(of: ProfileFollowButton.self).first) }
        }

        var footer: TimelineFooterView {
            get throws { try #require(viewController.view.descendants(of: TimelineFooterView.self).first) }
        }

        /// 並びが出るまで待つ。最初に出すときは見える行のアバターを待つので、アバターの待ちの上限まで時計を進める。
        func waitForRows(_ ids: [String]) async throws {
            try await waitUntil(advancing: clock, by: .milliseconds(100)) { viewController.displayedStatusIDs == ids }
        }

        func close() {
            session.close()
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// - Parameter isLoggedOut: 開く前に、サーバー側でログアウトされたと分かっている。
    private func open(_ server: ProfileServer, readsNewWhileShown: Bool = false, isLoggedOut: Bool = false, settings configure: (AppSettings) -> Void = { _ in }) throws -> Opened {
        let clock = TestClock()
        let session = try sessions.make(transport: server, clock: clock)
        if isLoggedOut { session.reportUnauthorized() }
        session.settings.useMenuFixtures()
        configure(session.settings)
        let account = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
        let (controller, viewController) = ProfileController.make(account: account, session: session, readsNewWhileShown: readsNewWhileShown)
        viewController.clock = clock
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UINavigationController(rootViewController: viewController)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        controller.model.startIfNeeded()
        return Opened(viewController: viewController, window: window, session: session, clock: clock)
    }

    /// 何も届かないうちから、ヘッダーと、その下の読み込み中を出す。届いたら、並びとヘッダーの棚を一緒に出す。
    @Test func rowsAndShelvesAppearTogetherBelowHeader() async throws {
        let server = ProfileServer()
        let opened = try open(server)
        defer { opened.close() }
        let header = try opened.header
        #expect(try opened.footer.descendants(of: UIActivityIndicatorView.self).first?.isAnimating == true)
        #expect(opened.viewController.contentUnavailableConfiguration == nil)

        var shelvesWithoutRows: Set<ProfileHeaderView.ProfileShelf> = []
        try await waitUntil(advancing: opened.clock, by: .milliseconds(100)) {
            if opened.viewController.displayedStatusIDs.isEmpty { shelvesWithoutRows.formUnion(header.shownShelves) }
            return !opened.viewController.displayedStatusIDs.isEmpty
        }
        #expect(opened.viewController.displayedStatusIDs == ["10"])
        #expect(header.shownShelves == [.pinned, .featuredTags, .endorsements])
        #expect(shelvesWithoutRows.isEmpty)
    }

    /// 投稿を読めなかったら、画面の中央ではなく、ヘッダーの下に理由と再試行のボタンを出す。選択すると読む。
    @Test func failureAppearsBelowHeader() async throws {
        let server = ProfileServer()
        server.refusesStatuses = true
        let opened = try open(server)
        defer { opened.close() }
        let button = try #require(try opened.footer.descendants(of: UIButton.self).first)
        try await waitUntil { !button.isHidden }
        #expect(opened.viewController.contentUnavailableConfiguration == nil)

        server.refusesStatuses = false
        button.sendActions(for: .primaryActionTriggered)
        #expect(try opened.footer.descendants(of: UIActivityIndicatorView.self).first?.isAnimating == true)
        try await opened.waitForRows(["10"])
    }

    /// サーバー側でログアウトされたと分かったあとに開いたら、ヘッダーの下にタブを出し、その下に理由と「ログインし直す」のボタンを出す。
    @Test func tabsAppearWhenOpenedAfterLogout() async throws {
        let opened = try open(ProfileServer(), isLoggedOut: true)
        defer { opened.close() }
        let tabs = try #require(try opened.header.descendants(of: UISegmentedControl.self).first)
        #expect(sequence(first: tabs as UIView, next: \.superview).allSatisfy { !$0.isHidden })
        #expect(try opened.footer.descendants(of: UIButton.self).first?.isHidden == false)
    }

    /// 関係がなかなか届かない間は、フォローのボタンの中にアクティビティインジケータを出し、届いたら消す。
    @Test func followButtonShowsActivityWhileRelationshipIsSlow() async throws {
        let server = ProfileServer()
        let gate = Gate()
        server.relationshipGate = gate
        let opened = try open(server)
        defer { opened.close() }
        let button = try opened.followButton
        #expect(button.state?.showsActivity == false)

        let delay = Duration.seconds(opened.viewController.tuning.value(of: TuningCatalog.profileRelationshipActivityDelay))
        try await opened.clock.advance(afterSleeping: delay)
        try await waitUntil { button.state?.showsActivity == true }

        gate.open()
        try await waitUntil { button.state?.isPlaceholder == false }
        #expect(button.state?.showsActivity == false)
    }

    /// 別の画面をプッシュしている間は新着を読まず、戻ったら間隔を待たずに読む。
    @Test func readsNewOnlyWhileOnTop() async throws {
        let server = ProfileServer()
        let opened = try open(server, readsNewWhileShown: true)
        defer { opened.close() }
        try await opened.waitForRows(["10"])
        let navigation = try #require(opened.viewController.navigationController)
        navigation.pushViewController(UIViewController(), animated: false)
        opened.window.layoutIfNeeded()

        server.statusIDs = ["11", "10"]
        opened.clock.advance(by: .seconds(TuningStore(defaults: nil).value(of: TuningCatalog.shownFeedPollingInterval)))
        #expect(opened.viewController.displayedStatusIDs == ["10"])

        navigation.popViewController(animated: false)
        opened.window.layoutIfNeeded()
        try await waitUntil { opened.viewController.displayedStatusIDs == ["11", "10"] }
    }

    /// 設定の「プロフィール」の切り替えは、開いているプロフィールのヘッダーと並びにもすぐ出る。
    @Test func headerShelvesFollowSettings() async throws {
        let opened = try open(ProfileServer()) { settings in
            settings.separatesProfilePinned = false
            settings.showsProfileFeaturedTags = false
            settings.showsProfileEndorsements = false
        }
        defer { opened.close() }
        try await opened.waitForRows(["10"])
        let header = try opened.header
        #expect(opened.viewController.displayedItemIDs == [.pinned("5"), .status("10")])
        #expect(header.shownShelves.isEmpty)

        let settings = opened.session.settings
        settings.separatesProfilePinned = true
        try await waitUntil { header.shownShelves == [.pinned] }
        #expect(opened.viewController.displayedItemIDs == [.status("10")])

        settings.showsProfileFeaturedTags = true
        try await waitUntil { header.shownShelves == [.pinned, .featuredTags] }
        settings.showsProfileEndorsements = true
        try await waitUntil { header.shownShelves == [.pinned, .featuredTags, .endorsements] }
    }
}

/// 固定された投稿、注目のハッシュタグ、紹介しているユーザーを1つずつと、`statusIDs`の投稿を返す。
private final class ProfileServer: HTTPTransport {
    private struct State {
        var statusIDs = ["10"]
        var refusesStatuses = false
        var relationshipGate: Gate?
    }

    private let state = Mutex(State())

    /// 新しい順のID。
    var statusIDs: [String] {
        get { state.withLock { $0.statusIDs } }
        set { state.withLock { $0.statusIDs = newValue } }
    }

    var refusesStatuses: Bool {
        get { state.withLock { $0.refusesStatuses } }
        set { state.withLock { $0.refusesStatuses = newValue } }
    }

    /// 開くまで、フォローの関係を返さない。
    var relationshipGate: Gate? {
        get { state.withLock { $0.relationshipGate } }
        set { state.withLock { $0.relationshipGate = newValue } }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let body: Data
        switch url.path() {
        case "/api/v1/accounts/relationships":
            try await relationshipGate?.wait()
            body = try encoder.encode([Relationship(id: "2", following: true)])
        case "/api/v1/accounts/2/featured_tags":
            body = Data(#"[{"id":"1","name":"scia","statuses_count":"3","url":"https://example.social/@bob/tagged/scia"}]"#.utf8)
        case "/api/v1/accounts/2/endorsements":
            body = try encoder.encode([Self.account("3")])
        case "/api/v1/accounts/2/statuses" where query.contains { $0.name == "pinned" }:
            body = try Self.statuses(["5"])
        case "/api/v1/accounts/2/statuses":
            if refusesStatuses { return (Data(#"{"error":"This action is not allowed"}"#.utf8), try Self.response(url, statusCode: 403)) }
            let ids = query.contains { $0.name == "max_id" } ? [] : statusIDs
            body = try Self.statuses(query.first { $0.name == "since_id" }?.value.map { id in Array(ids.prefix { $0 != id }) } ?? ids)
        default:
            body = try encoder.encode(Self.account("2"))
        }
        return (body, try Self.response(url, statusCode: 200))
    }

    private static func response(_ url: URL, statusCode: Int) throws -> HTTPURLResponse {
        try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil))
    }

    private static func account(_ id: String) -> Account {
        let name = id == "2" ? "bob" : "user\(id)"
        return Account(id: id, username: name, acct: name, displayName: name.capitalized, avatar: nil)
    }

    private static func statuses(_ ids: [String]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(ids.map { id in
            Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: account("2"), content: "<p>\(id)</p>", spoilerText: "", url: nil)
        })
    }
}
