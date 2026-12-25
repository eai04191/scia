import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// 1つのアカウントの画面一式を作り、タブ、タイムライン、投稿欄、バナーをつないだところを確かめる。
/// 応答に画像のURLを入れない。画像は共有のストアが、渡したスタブを通らずに実際のサーバーから読むため。
@MainActor
@Suite(.serialized, .failureState, .scratch)
struct SessionControllerTests {
    // MARK: - 止める

    /// 止める時点。
    enum StopTiming: CaseIterable {
        /// ホームを読んでいる途中。
        case loadingHome
        /// ホームが出て、通知やリストを読んでいる途中。
        case loadingRest
    }

    /// アカウントの切り替えなどで止めたら、走っている読み込みが残らず、遅れて届いた応答で画面もタブの並びも変わらない。
    @Test(arguments: StopTiming.allCases)
    func stoppingDiscardsLateResponses(timing: StopTiming) async throws {
        let gate = Gate()
        let heldPaths = Mutex<Set<String>>([])
        let bodies = try Self.startupBodies()
        let harness = try SessionHarness(transport: ScriptedTransport { request in
            let isHome = request.url?.path() == "/api/v1/timelines/home" || request.url?.query()?.contains("home") == true
            if timing == .loadingHome || !isHome {
                heldPaths.withLock { _ = $0.insert(request.url?.path() ?? "") }
                // 止めたときの取り消しでも、応答は届いたことにする。
                try? await gate.wait()
            }
            return (200, bodies[request.url?.path() ?? ""] ?? Data("{}".utf8))
        })
        let session = harness.makeSession(for: harness.credential)

        session.start()
        switch timing {
        case .loadingHome:
            try await waitUntil { heldPaths.withLock { $0.isSuperset(of: ["/api/v1/timelines/home", "/api/v1/markers"]) } }
        case .loadingRest:
            try await waitUntil { heldPaths.withLock { $0.isSuperset(of: ["/api/v2/notifications", "/api/v1/lists"]) } }
            #expect(session.home.viewController.displayedStatusIDs == Self.homeIDs)
        }

        try await expectChanges(of: { Shown(session) }, during: {
            session.stop()
            gate.open()
            try await waitUntil { session.runningTaskCount == 0 }
        }) { _ in }
    }

    /// 起動のときに読む応答で変わる、画面に出ているもの。
    private struct Shown: Equatable {
        let home: [TimelineViewController.ItemID]
        let homeState: TimelineViewController.ContentState
        let notifications: [TimelineViewController.ItemID]
        let notificationsState: TimelineViewController.ContentState
        let tabs: [String]

        @MainActor
        init(_ session: SessionController) {
            home = session.home.viewController.displayedItemIDs
            homeState = session.home.viewController.contentState
            notifications = session.notifications.viewController.displayedItemIDs
            notificationsState = session.notifications.viewController.contentState
            tabs = session.settings.tabLayout(for: session.credential.handle).tokens
        }
    }

    private static let homeIDs = ["3", "2", "1"]

    /// 使われたら画面が変わる応答。パスごと。
    private static func startupBodies() throws -> [String: Data] {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        let account = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
        let statuses = homeIDs.map { id in
            Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: account, content: "投稿", spoilerText: "", url: nil)
        }
        let notifications: [String: Any] = [
            "accounts": try JSONSerialization.jsonObject(with: encoder.encode([account])),
            "statuses": [],
            "notification_groups": [
                [
                    "group_key": "ungrouped-1",
                    "notifications_count": 1,
                    "type": "follow",
                    "page_max_id": "1",
                    "page_min_id": "1",
                    "latest_page_notification_at": "2026-10-13T03:21:45.123Z",
                    "sample_account_ids": ["2"],
                ],
            ],
        ]
        return [
            "/api/v1/timelines/home": try encoder.encode(statuses),
            "/api/v2/notifications": try JSONSerialization.data(withJSONObject: notifications),
            "/api/v1/lists": Data(#"[{"id":"1","title":"友だち"}]"#.utf8),
        ]
    }

    // MARK: - ログインし直し

    /// ログインし直しを始めるボタン。
    enum ReauthenticationButton: CaseIterable {
        case banner
        case timelineRetry
    }

    /// トークンが無効になったら、バナーのボタンからも、タイムラインの再試行ボタンからもログインし直せる。
    /// 終わる前に同じボタンやもう一方のボタンを選択しても、始まるログインし直しは1つだけ。
    @Test(arguments: ReauthenticationButton.allCases)
    func unauthorizedStartsOnlyOneReauthentication(first: ReauthenticationButton) async throws {
        let harness = try SessionHarness(transport: ScriptedTransport { _ in
            (401, Data(#"{"error":"The access token is invalid"}"#.utf8))
        })
        let gate = Gate()
        var reauthenticated: [Credential.ID] = []
        let session = harness.makeSession(for: harness.credential) { _, credential in
            reauthenticated.append(credential.id)
            try? await gate.wait()
        }
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let overlay = NoticeOverlay.install(in: window, center: session.notices)
        let banner = overlay.column.reauthenticationButton
        let timeline = session.home.viewController
        let select = { (button: ReauthenticationButton) throws in
            switch button {
            case .banner:
                banner.sendActions(for: .primaryActionTriggered)
            case .timelineRetry:
                let failure = try #require(timeline.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)
                try #require(failure.buttonProperties.primaryAction).performWithSender(nil, target: nil)
            }
        }

        session.start()
        try await waitUntil { !banner.isHidden && timeline.contentState != .loading }
        window.layoutIfNeeded()
        #expect(banner.configuration?.showsActivityIndicator == false)

        try select(first)
        try #require(banner.configuration?.showsActivityIndicator == true, "ログインし直しが始まりません")
        // 選択した時点では、ログインし直しの処理はまだ走っていない。走っている途中で次を選択するよう、走り始めるのを待つ。
        try await waitUntil { gate.waiterCount == 1 }
        for button in ReauthenticationButton.allCases {
            try select(button)
        }
        gate.open()
        try await waitUntil { banner.configuration?.showsActivityIndicator == false }
        #expect(reauthenticated == [harness.credential.id])
    }

    // MARK: - 下書き

    /// ウィンドウのアカウントを替えると、書きかけの本文を残したまま、投稿するアカウントも替えた先になる。
    @Test func draftFollowsWindowAccount() throws {
        let previous = try SessionHarness.credential()
        let next = try SessionHarness.credential()
        let harness = try SessionHarness(accounts: [previous, next], transport: ScriptedTransport { _ in (200, Data("{}".utf8)) })
        let first = harness.makeSession(for: previous)
        first.composer.model.text = "書きかけ"

        // `SceneDelegate`と同じく、新しい画面一式を作ってから前の画面一式を止め、そのあとに付け替える。
        let second = harness.makeSession(for: next, draft: first.composer.model)
        defer { second.stop() }
        first.stop()
        #expect(second.composer.model.writingAccountID == previous.id)
        second.rebindDraft()

        #expect(second.composer.model.writingAccountID == next.id)
        #expect(second.composer.model.text == "書きかけ")
    }

    // MARK: - ほかのアカウント

    /// ほかのアカウントとして書き始める操作。
    enum OtherAccountWriting: CaseIterable {
        case reply, quote, edit, redraft, mention

        func action(on status: Status) -> OtherAccountCommand.Action {
            switch self {
            case .reply: .status(status, .reply)
            case .quote: .status(status, .quote)
            case .edit: .status(status, .edit)
            case .redraft: .status(status, .redraft)
            case .mention: .user(.mention(acct: status.account.acct))
            }
        }
    }

    /// メニューを出している間に、ほかのウィンドウでそのアカウントからログアウトしていたら、書き始めず、書きかけの投稿欄にも触れずに知らせる。
    @Test(arguments: OtherAccountWriting.allCases)
    func loggedOutAccountDoesNotStartWriting(writing: OtherAccountWriting) async throws {
        let accounts = try [SessionHarness.credential(), SessionHarness.credential()]
        let harness = try SessionHarness(accounts: accounts, transport: ScriptedTransport { _ in (200, Data("{}".utf8)) })
        let session = harness.makeSession(for: accounts[0])
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let chips = NoticeOverlay.install(in: window, center: session.notices).column.stack
        session.composer.model.text = "書きかけ"
        let other = harness.signedInAccounts.account(accounts[1]).account
        let status = Self.status("1", by: accounts[1])

        try harness.registry.remove(accounts[1].id)
        session.home.viewController.onOtherAccountAction?(OtherAccountCommand(account: other, original: status, action: writing.action(on: status)))

        try await waitUntil { chips.transientNotice != nil }
        #expect(chips.transientNotice?.title.hasPrefix(accounts[1].handle) == true)
        #expect(session.composer.model.text == "書きかけ")
        #expect(session.composer.model.writingAccountID == accounts[0].id)
    }

    /// 編集をやめてよいかを確かめている間にログアウトしていたら、やめてほかのアカウントで書き始めることを選択しても、編集を続ける。
    @Test func loggingOutWhileConfirmingKeepsEditing() async throws {
        let accounts = try [SessionHarness.credential(), SessionHarness.credential()]
        let harness = try SessionHarness(accounts: accounts, transport: ScriptedTransport { _ in (200, Data("{}".utf8)) })
        let session = harness.makeSession(for: accounts[0])
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let chips = NoticeOverlay.install(in: window, center: session.notices).column.stack
        let edited = Self.status("2", by: accounts[0])
        #expect(session.composer.edit(edited, source: StatusSource(id: edited.id, text: "直している文", spoilerText: "")))
        let other = harness.signedInAccounts.account(accounts[1]).account
        let status = Self.status("1", by: accounts[1])

        session.home.viewController.onOtherAccountAction?(OtherAccountCommand(account: other, original: status, action: .status(status, .reply)))
        var alert: UIAlertController?
        try await waitUntil {
            alert = session.rootViewController.frontmostPresented as? UIAlertController
            return alert?.isBeingPresented == false
        }
        try harness.registry.remove(accounts[1].id)
        try await #require(alert).selectForTesting { $0.style != .cancel }

        try await waitUntil { chips.transientNotice != nil }
        #expect(session.composer.model.editedStatus?.id == edited.id)
        #expect(session.composer.model.text == "直している文")
    }

    private static func status(_ id: String, by author: Credential) -> Status {
        let account = Account(id: author.accountID, username: author.username, acct: author.username, displayName: author.username, avatar: nil)
        return Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: account, content: "投稿", spoilerText: "", uri: "https://example.social/statuses/\(id)", url: nil)
    }

    // MARK: - タブ

    /// `scia://`でタブを開くと、重なっている画面を閉じ終えてから、そのタブに切り替える。
    @Test func tabURLClosesScreensBeforeShowingTab() async throws {
        let harness = try SessionHarness(transport: ScriptedTransport { _ in (200, Data("[]".utf8)) })
        let session = harness.makeSession(for: harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let clock = LayerClock(freezing: window.layer)
        defer { clock.release() }
        let lower = UIViewController()
        let upper = UIViewController()
        try await session.rootViewController.presentForTesting(lower, advancing: clock)
        try await lower.presentForTesting(upper, advancing: clock)
        #expect(session.tabs.isShowing(.home))

        session.open(try Self.tabURL("notifications"))
        #expect(lower.isBeingDismissed)
        #expect(session.tabs.isShowing(.home), "画面を閉じ終える前に、タブを切り替えました")

        try await clock.advance(until: { session.tabs.isShowing(.notifications) })
        #expect(session.rootViewController.presentedViewController == nil, "画面を閉じ終える前に、タブを切り替えました")
    }

    /// 確認のアラートが出ている間に`scia://`でタブを開こうとしても、アラートもその下の画面も閉じず、タブも切り替えない。アラートを閉じたあとに切り替えることもない。
    @Test func tabURLIsDroppedWhileAlertIsShown() async throws {
        let harness = try SessionHarness(transport: ScriptedTransport { _ in (200, Data("[]".utf8)) })
        let session = harness.makeSession(for: harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let clock = LayerClock(freezing: window.layer)
        let sheet = UIViewController()
        let alert = UIAlertController(title: "確認", message: nil, preferredStyle: .alert)
        try await session.rootViewController.presentForTesting(sheet, advancing: clock)
        try await sheet.presentForTesting(alert, advancing: clock)
        #expect(session.tabs.isShowing(.home))

        session.open(try Self.tabURL("notifications"))
        #expect(!sheet.isBeingDismissed)
        #expect(!alert.isBeingDismissed)
        #expect(session.tabs.isShowing(.home))

        sheet.dismiss(animated: false)
        try await clock.advance(until: { sheet.presentedViewController == nil })
        #expect(session.rootViewController.presentedViewController === sheet)

        clock.release()
        try await sheet.dismissForTesting()
        #expect(session.tabs.isShowing(.home))
    }

    /// タブの切り替え方。
    enum TabOpening: CaseIterable {
        case url
        case tabBar
    }

    /// 最後に見ていたタブは、次に画面一式を作ったときにも開いている。
    @Test(arguments: TabOpening.allCases)
    func lastShownTabIsRestored(opening: TabOpening) throws {
        let harness = try SessionHarness(transport: ScriptedTransport { _ in (200, Data("[]".utf8)) })
        let first = harness.makeSession(for: harness.credential)
        #expect(first.tabs.isShowing(.home))

        switch opening {
        case .url:
            first.open(try Self.tabURL("notifications"))
        case .tabBar:
            let tabBarController = first.tabs.tabBarController
            let tab = try #require(tabBarController.tabs.first { $0.identifier == TabItem.notifications.rawValue })
            tabBarController.selectedTab = tab
        }
        #expect(first.tabs.isShowing(.notifications))
        #expect(AppDependencies.settings.shownTabItem(for: harness.credential.handle) == .notifications)
        first.stop()

        let second = harness.makeSession(for: harness.credential)
        defer { second.stop() }
        #expect(second.tabs.isShowing(.notifications))
    }

    /// 切り替えタブの中で項目を切り替えても、次に画面一式を作ったときに、切り替えた先の項目が開いている。
    @Test func itemShownInSwitchTabIsRestored() throws {
        let harness = try SessionHarness(tabs: [.item(.home, isVisible: true), .more, .item(.local, isVisible: true), .item(.notifications, isVisible: true)], transport: ScriptedTransport { _ in (200, Data("[]".utf8)) })
        let first = harness.makeSession(for: harness.credential)
        first.open(try Self.tabURL("local"))
        #expect(first.tabs.isShowing(.local))

        first.open(try Self.tabURL("notifications"))
        #expect(first.tabs.isShowing(.notifications))
        #expect(AppDependencies.settings.shownTabItem(for: harness.credential.handle) == .notifications)
        first.stop()

        let second = harness.makeSession(for: harness.credential)
        defer { second.stop() }
        #expect(second.tabs.isShowing(.notifications))
    }

    private static func tabURL(_ name: String) throws -> AppURL {
        let url = try #require(URL(string: "\(AppURL.scheme)://tab/\(name)"))
        return try #require(AppURL(url))
    }
}

/// 画面一式を、テスト用の通信、保存先、ログイン済みのアカウントで作る。
@MainActor
private final class SessionHarness {
    /// ログイン済みのアカウントの1つ目。
    let credential: Credential
    private let transport: ScriptedTransport
    private let defaults = TestScratch.defaults("SessionControllerTests")
    let registry: AccountRegistry
    let signedInAccounts: SignedInAccounts
    private let draftTasks = TaskScope()

    /// - Parameters:
    ///   - accounts: ログイン済みのアカウント。省くと1つ作る。
    ///   - tabs: タブの並び。既定の並びを変えても確かめるタブが変わらないよう、アプリの既定は使わない。
    init(accounts: [Credential]? = nil, tabs: [MenuLayout<TabItem>.Element] = [.item(.home, isVisible: true), .item(.notifications, isVisible: true), .more], transport: ScriptedTransport) throws {
        let accounts = try accounts ?? [Self.credential()]
        credential = try #require(accounts.first)
        self.transport = transport
        let registry = try AccountRegistry(storage: MemoryStorage(accounts), defaults: defaults)
        self.registry = registry
        signedInAccounts = SignedInAccounts(settings: AppDependencies.settings, registry: { registry }, transport: transport)
        for account in accounts {
            AppDependencies.settings.setTabLayout(MenuLayout(elements: tabs), for: account.handle)
        }
    }

    /// 作るたびに違うハンドルのアカウント。見ていたタブとタブの並びは、共有の設定にハンドルごとに残るため。
    static func credential() throws -> Credential {
        let name = "user\(UUID().uuidString.prefix(8))"
        return Credential(instance: try #require(URL(string: "https://example.social")), accessToken: "token", clientID: "client", clientSecret: "secret", accountID: name, username: name)
    }

    func makeSession(for credential: Credential, draft: ComposeModel<UIImage>? = nil, onReauthenticate: @escaping (SessionController, Credential) async -> Void = { _, _ in }) -> SessionController {
        SessionController(
            credential: credential,
            accountMenu: { UIMenu() },
            logOut: nil,
            accountManagement: AccountManagement(currentID: { credential.id }, canLogOut: false, switchTo: { _ in }, logOut: { _ in }, add: {}),
            draft: draft,
            draftTasks: draftTasks,
            transport: transport,
            connector: MessageQueueConnector(),
            http: HTTPClient(transport: transport),
            defaults: defaults,
            signedInAccounts: signedInAccounts,
            registry: { [registry] in registry },
            onReauthenticate: onReauthenticate
        )
    }

    /// 画面一式をウィンドウに出す。
    static func show(_ session: SessionController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = session.windowRootViewController
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }
}
