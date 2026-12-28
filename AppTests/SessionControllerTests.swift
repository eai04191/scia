import Foundation
import SciaCore
import SciaTesting
import SwiftUI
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
    private static func startupBodies(homeIDs: [Status.ID] = Self.homeIDs) throws -> [String: Data] {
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

    // MARK: - 再読み込み

    /// 並んだ行を再読み込みさせて、失敗させる一覧。
    @MainActor
    private struct RefreshedList {
        let session: SessionController
        let window: UIWindow
        let chips: NoticeStackView
        let navigation: UINavigationController
        let collectionView: UICollectionView
        let refreshControl: UIRefreshControl

        /// 並んだ一覧で、pull to refreshする。
        func pull() {
            refreshControl.beginRefreshing()
            refreshControl.sendActions(for: .valueChanged)
        }

        func close() {
            session.stop()
            window.isHidden = true
        }
    }

    /// 一覧を開き、行が並ぶまで待つ。そのあとのリクエストは、どれも`gate`を待ってから断られる。
    private func openRefreshedList(_ item: TabItem, isInTab: Bool, gate: Gate) async throws -> RefreshedList {
        let refuses = Mutex(false)
        let statuses = try #require(try Self.startupBodies()["/api/v1/timelines/home"])
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let credential = try SessionHarness.credential()
        let me = try encoder.encode(Account(id: credential.accountID, username: credential.username, acct: credential.username, displayName: "Alice", avatar: nil))
        let harness = try SessionHarness(accounts: [credential], tabs: [.item(.home, isVisible: true), .item(.notifications, isVisible: true), .item(item, isVisible: isInTab), .more], transport: ScriptedTransport { request in
            if refuses.withLock({ $0 }) {
                try await gate.wait()
                return (403, Data(#"{"error":"This action is not allowed"}"#.utf8))
            }
            return switch request.url?.path() {
            case "/api/v1/bookmarks": (200, statuses)
            case "/api/v1/scheduled_statuses": (200, Data(#"[{"id":"60","scheduled_at":"2126-10-28T00:00:00.000Z","params":{"text":"予約"},"media_attachments":[]}]"#.utf8))
            // 予約の行には自分のアバターと名前を出すので、読めないと一覧も出ない。
            case "/api/v1/accounts/\(credential.accountID)": (200, me)
            default: (200, Data("[]".utf8))
            }
        })
        let session = harness.makeSession(for: harness.credential)
        let window = try SessionHarness.show(session)
        let chips = NoticeOverlay.install(in: window, center: session.notices).column.stack
        session.open(try Self.tabURL(item.rawValue))
        window.layoutIfNeeded()
        let navigation = try #require(session.tabs.selectedNavigation)
        #expect(navigation.viewControllers.count == (isInTab ? 1 : 2))
        let list = try #require(navigation.topViewController?.view.descendants(of: UICollectionView.self).first)
        try await waitUntil { list.numberOfItems(inSection: 0) > 0 }
        refuses.withLock { $0 = true }
        return RefreshedList(session: session, window: window, chips: chips, navigation: navigation, collectionView: list, refreshControl: try #require(list.refreshControl))
    }

    /// 並んでいる一覧をpull to refreshして読めなかったら、並びを残したままチップで伝え、「最近の失敗」にも残す。タブに並べた画面でも、タブに並べずにプッシュして開いた画面でも同じ。
    @Test(arguments: [TabItem.bookmarks, .scheduled], [true, false])
    func refreshFailureIsShownAsChip(item: TabItem, isInTab: Bool) async throws {
        let gate = Gate()
        gate.open()
        let list = try await openRefreshedList(item, isInTab: isInTab, gate: gate)
        defer { list.close() }
        let count = list.collectionView.numberOfItems(inSection: 0)

        list.pull()
        try await waitUntil { list.chips.transientNotice != nil }
        #expect(list.session.operationStatus.failures.map(\.title) == [list.chips.transientNotice?.title])
        #expect(!list.refreshControl.isRefreshing)
        #expect(list.collectionView.numberOfItems(inSection: 0) == count)
    }

    /// 再読み込みの応答を待つ間に、手前に出るもの。
    enum FrontChange: CaseIterable {
        case menu, alert
        case anotherTab, nextScreen, previousScreen, viewer, sheet

        /// 引いた一覧が、手前に出たままか。
        var keepsListInFront: Bool { self == .menu || self == .alert }
    }

    /// pull to refreshの応答を待つ間に、ほかの画面が手前に出たら、読めなくても知らせず、「最近の失敗」にも残さない。メニューとアラートは引いた一覧の操作の続きなので、出していても知らせる。
    @Test(arguments: [TabItem.bookmarks, .scheduled], FrontChange.allCases)
    func refreshFailureIsShownOnlyWhileListIsInFront(item: TabItem, change: FrontChange) async throws {
        let gate = Gate()
        let list = try await openRefreshedList(item, isInTab: false, gate: gate)
        defer { list.close() }
        weak let screen = list.navigation.topViewController
        let root = list.session.rootViewController
        list.pull()
        try await waitUntil { gate.waiterCount >= 1 }

        switch change {
        case .menu:
            let button = UIButton(primaryAction: nil)
            button.menu = UIMenu(children: [UIAction(title: "コピー") { _ in }])
            button.showsMenuAsPrimaryAction = true
            button.frame = CGRect(x: 100, y: 300, width: 44, height: 44)
            // ウィンドウに直接置くと、メニューを出す画面が見つからず、メニューが出ない。
            try #require(list.navigation.topViewController?.view).addSubview(button)
            button.performPrimaryAction()
            try await waitUntil { root.presentedViewController?.isBeingPresented == false }
        case .alert:
            let alert = UIAlertController(title: "確認", message: nil, preferredStyle: .alert)
            try await root.presentForTesting(alert)
        case .anotherTab:
            list.session.open(try Self.tabURL("notifications"))
            #expect(list.session.tabs.isShowing(.notifications))
        case .nextScreen:
            list.navigation.pushViewController(UIViewController(), animated: false)
        case .previousScreen:
            list.navigation.popViewController(animated: false)
        case .viewer:
            let viewer = UIViewController()
            viewer.modalPresentationStyle = .overFullScreen
            try await root.presentForTesting(viewer)
        case .sheet:
            try await root.presentForTesting(UIViewController())
        }
        list.window.layoutIfNeeded()
        #expect(screen == nil || list.refreshControl.isRefreshing)
        #expect(list.chips.transientNotice == nil)

        gate.open()
        try await waitUntil { screen == nil || !list.refreshControl.isRefreshing }
        #expect((list.chips.transientNotice != nil) == change.keepsListInFront)
        #expect(list.session.operationStatus.failures.isEmpty != change.keepsListInFront)

        if let presented = root.presentedViewController {
            try await presented.dismissForTesting()
        }
    }

    // MARK: - 操作の状況

    /// 「操作の状況」の下に出ている、閉じても使う人が何も失わない画面のURL。`nothing`なら何も出ていない。
    enum ScreenUnderOperationStatus: String, CaseIterable {
        case nothing, settings, announcements
    }

    /// 「操作の状況」の下に出ている、閉じると使う人が失うものがあり、残すとタブに画面を開いても見えない画面。
    enum ScreenKeptUnderOperationStatus: CaseIterable {
        /// 答えを待っているアラート。
        case alert
        /// 設定の上に出した、答えを待っているアラート。下の設定も閉じられない。
        case alertAboveSettings
        /// アプリ内のSafariの上に出した、答えを待っているアラート。
        case alertAboveBrowser
        /// コメントを書いている通報。
        case report
        /// 理由だけを選んだ通報。コメントを書くまでは、下へのスワイプで閉じられる。
        case reportWithoutComment
        /// 決める前の、予約の日時のシート。
        case scheduleDate
        /// 投稿する前に答えを待っている、URLの後ろに続いた文字のシート。
        case extendedURL
        /// 検索の文字を打っている、投稿の言語のシート。
        case languageSearch
        /// 名前の欄に、ほかで使われている名前を打っている、プリセットの画面。閉じるときに確定しようとしても断られる。
        case presetWithTakenName
        /// 使われている名前を打ったまま、設定の別の画面をプッシュして隠した、プリセットの画面。戻ると、断られた名前が欄に残っている。
        case coveredPresetWithTakenName
        /// ナビゲーションに載せた、書きかけのある画面。メモやプロフィールの編集など。
        case editor
        /// 書きかけのある画面の上に出した、閉じても何も失わないシート。閉じても、書きかけの画面がタブを隠したままなので投稿は見えない。
        case sheetAboveEditor
        /// プロフィールの編集のシートの上に全画面で出した、画像の切り抜き。
        case crop
        /// 全画面に広げた、投稿欄の絵文字ピッカー。閉じると、書いている途中の投稿欄も折りたたまれる。
        case expandedEmojiPalette
        /// 伏せたアプリ内のSafariの上に出した、投稿欄の絵文字ピッカー。
        case emojiPaletteAboveBrowser
        /// 設定の上に開いた、アプリ内のSafari。
        case browserAboveSettings
        /// iPhoneの横向きで開いた、伏せた高さのないアプリ内のSafari。
        case browserInLandscape
    }

    /// 「操作の状況」で選択する投稿。
    enum SelectedFailure: CaseIterable {
        /// ホームに並んでいる。
        case inTimeline
        /// ホームになく、サーバーから読める。
        case readable
        /// ホームになく、読むのも断られる。
        case unreadable
    }

    /// 「操作の状況」で投稿を選択する、ホームを並べた画面一式。
    @MainActor
    private struct ShownHome {
        /// ホームにない投稿。
        static let unlistedID = "50"

        let harness: SessionHarness
        let session: SessionController
        let window: UIWindow
        /// ホームが投稿まで動くコマ。
        let frames = ManualFrameSource()
        let oldestID: Status.ID

        /// 「操作の状況」を開いて投稿を選択し、開いていたシートを返す。並んでいる投稿なら、いちばん下のものを選択する。
        func select(_ selection: SelectedFailure) async throws -> UIViewController {
            let root = session.rootViewController
            session.open(try SessionControllerTests.url("operation-status"))
            try await waitUntil { root.frontmostPresented is UIHostingController<OperationStatusView> && !root.frontmostPresented.isBeingPresented }
            let sheet = try #require(root.frontmostPresented as? UIHostingController<OperationStatusView>)
            let id = selection == .inTimeline ? oldestID : Self.unlistedID
            sheet.rootView.onOpen(OperationStatus.Subject(statusID: id, displayedID: id, url: try Self.page(of: id), acct: "bob", authorName: "Bob", excerpt: "投稿"))
            return sheet
        }

        /// 投稿のページ。
        static func page(of id: Status.ID) throws -> URL {
            try #require(URL(string: "https://example.social/@bob/\(id)"))
        }

        /// いちばん手前の画面の上に、アプリ内のSafariを中くらいの高さで開く。
        func openBrowser() async throws -> InAppBrowserSheet {
            let root = session.rootViewController
            session.browser.open(try #require(URL(string: "https://example.com/1")), from: root)
            try await waitUntil {
                guard let sheet = root.frontmostPresented as? InAppBrowserSheet, !sheet.isBeingPresented else { return false }
                return sheet.sheetPresentation?.selected == .medium
            }
            return try #require(root.frontmostPresented as? InAppBrowserSheet)
        }

        /// 投稿欄で書き始め、絵文字ピッカーを低い段で開く。
        func openEmojiPalette() async throws -> UIViewController {
            let root = session.rootViewController
            let behind = root.frontmostPresented
            session.open(try SessionControllerTests.url("compose/emoji"))
            try await waitUntil { root.frontmostPresented !== behind && !root.frontmostPresented.isBeingPresented }
            return root.frontmostPresented
        }

        func close() {
            session.stop()
            window.isHidden = true
        }
    }

    /// - Parameter ids: ホームに並べる投稿。
    private func showHome(_ ids: [Status.ID] = Self.homeIDs, for selection: SelectedFailure) async throws -> ShownHome {
        let bodies = try Self.startupBodies(homeIDs: ids)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        let status = Status(id: ShownHome.unlistedID, createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil), content: "投稿", spoilerText: "", url: nil)
        let body = try encoder.encode(status)
        let statusPath = "/api/v1/statuses/\(ShownHome.unlistedID)"
        let harness = try SessionHarness(transport: ScriptedTransport { request in
            let path = request.url?.path() ?? ""
            guard path == statusPath else { return (200, bodies[path] ?? Data("[]".utf8)) }
            return selection == .unreadable ? (403, Data(#"{"error":"This action is not allowed"}"#.utf8)) : (200, body)
        })
        let session = harness.makeSession(for: harness.credential)
        let shown = ShownHome(harness: harness, session: session, window: try SessionHarness.show(session), oldestID: try #require(ids.last))
        shown.frames.afterEachFrame = { [weak window = shown.window] in window?.layoutIfNeeded() }
        session.home.viewController.frameSource = shown.frames
        session.start()
        try await waitUntil { session.home.viewController.displayedStatusIDs == ids }
        return shown
    }

    /// 「操作の状況」で投稿を選択したら、下に出ていたシートも閉じて、選んでいるタブで見せる。ホームに並んでいればそこへ動かし、なければスレッドを開く。読めなければアラートで知らせる。
    @Test(arguments: ScreenUnderOperationStatus.allCases, SelectedFailure.allCases)
    func operationStatusShowsSelectedStatusInTab(under screen: ScreenUnderOperationStatus, selection: SelectedFailure) async throws {
        let shown = try await showHome(for: selection)
        defer { shown.close() }
        let root = shown.session.rootViewController
        if screen != .nothing {
            shown.session.open(try Self.url(screen.rawValue))
            try await waitUntil { root.presentedViewController?.isBeingPresented == false }
        }

        _ = try await shown.select(selection)
        let navigation = try #require(shown.session.tabs.selectedNavigation)
        switch selection {
        case .inTimeline:
            try await waitUntil { root.presentedViewController == nil }
        case .readable:
            try await waitUntil { navigation.viewControllers.count >= 2 }
            #expect(root.presentedViewController == nil)
        case .unreadable:
            try await waitUntil { root.presentedViewController is UIAlertController }
        }
        #expect(navigation.viewControllers.count == (selection == .readable ? 2 : 1))
        #expect(shown.harness.openedURLs.isEmpty)
    }

    /// 「操作の状況」の下に、タブのすぐ上に開いたアプリ内のSafariがあれば、閉じずに伏せた高さへ下げ、選んでいるタブで見せる。
    @Test(arguments: SelectedFailure.allCases)
    func operationStatusLowersBrowserToShowSelectedStatus(selection: SelectedFailure) async throws {
        let shown = try await showHome(for: selection)
        defer { shown.close() }
        let root = shown.session.rootViewController
        let browser = try await shown.openBrowser()

        _ = try await shown.select(selection)
        let navigation = try #require(shown.session.tabs.selectedNavigation)
        switch selection {
        case .inTimeline:
            try await waitUntil { root.frontmostPresented === browser }
        case .readable:
            try await waitUntil { navigation.viewControllers.count >= 2 }
        case .unreadable:
            try await waitUntil { root.frontmostPresented is UIAlertController }
        }
        #expect(root.presentedViewController === browser)
        #expect(browser.sheetPresentation?.selected == .collapsed)
        #expect(navigation.viewControllers.count == (selection == .readable ? 2 : 1))
        #expect(shown.harness.openedURLs.isEmpty)
    }

    /// 投稿欄で書いている途中に、低い段の絵文字ピッカーの上で「操作の状況」の投稿を選択したら、ピッカーを閉じずに、その後ろのタブで見せる。閉じると、書いている途中の投稿欄も折りたたまれる。
    @Test(arguments: SelectedFailure.allCases)
    func operationStatusShowsSelectedStatusBehindEmojiPalette(selection: SelectedFailure) async throws {
        let shown = try await showHome(for: selection)
        defer { shown.close() }
        let root = shown.session.rootViewController
        let palette = try await shown.openEmojiPalette()

        let sheet = try await shown.select(selection)
        try await waitUntil { sheet.presentingViewController == nil }
        let navigation = try #require(shown.session.tabs.selectedNavigation)
        switch selection {
        case .inTimeline:
            #expect(root.frontmostPresented === palette)
        case .readable:
            try await waitUntil { navigation.viewControllers.count >= 2 }
        case .unreadable:
            try await waitUntil { root.frontmostPresented is UIAlertController }
        }
        #expect(root.presentedViewController === palette)
        #expect(navigation.viewControllers.count == (selection == .readable ? 2 : 1))
        #expect(shown.harness.openedURLs.isEmpty)
    }

    /// 「操作の状況」で投稿を選択したときに、閉じると使う人が失うものがある画面が下に出ていたら、「操作の状況」だけを閉じる。ホームに並んでいれば残した画面の後ろで動かし、なければ投稿のページをブラウザで開く。
    @Test(arguments: ScreenKeptUnderOperationStatus.allCases, [SelectedFailure.inTimeline, .readable])
    func operationStatusKeepsScreenWithSomethingToLose(kept: ScreenKeptUnderOperationStatus, selection: SelectedFailure) async throws {
        let shown = try await showHome((1...40).reversed().map(String.init), for: selection)
        defer { shown.close() }
        let root = shown.session.rootViewController
        let list = try #require(shown.session.home.viewController.view.descendants(of: UICollectionView.self).first)
        let offset = list.contentOffset.y
        let front = try await present(kept, in: shown)
        let lowest = try #require(root.presentedViewController)
        let detent = (lowest as? InAppBrowserSheet)?.sheetPresentation?.selected
        let presetName = PresetEditorForTests.field(in: front)?.text

        let sheet = try await shown.select(selection)
        try #require(sheet.isBeingDismissed && !front.isBeingDismissed && !lowest.isBeingDismissed)
        if selection == .inTimeline {
            try await waitUntil { shown.frames.isRunning }
            shown.frames.runUntilStopped()
            #expect(list.contentOffset.y > offset)
            #expect(shown.harness.openedURLs.isEmpty)
        } else {
            let page = try ShownHome.page(of: ShownHome.unlistedID)
            try await waitUntil { !shown.harness.openedURLs.isEmpty }
            #expect(shown.harness.openedURLs == [page])
        }
        #expect(shown.session.tabs.selectedNavigation?.viewControllers.count == 1)
        #expect(root.frontmostPresented === front)
        #expect(root.presentedViewController === lowest)
        #expect((lowest as? InAppBrowserSheet)?.sheetPresentation?.selected == detent)
        #expect(PresetEditorForTests.field(in: front)?.text == presetName)
    }

    /// プリセットの名前の欄に、確定できる名前か、確定しても変わらない名前を打っていても、「操作の状況」で投稿を選択したら閉じて、選んでいるタブで見せる。閉じるときに確定するので、何も失わない。
    @Test(arguments: [(typed: "朝", saved: "朝"), (BuiltInPreset.standard.title, BuiltInPreset.standard.title), (" \(PresetEditorForTests.name) ", PresetEditorForTests.name), ("", PresetEditorForTests.name)])
    func operationStatusClosesPresetWithoutTakenName(typed: String, saved: String) async throws {
        let shown = try await showHome(for: .inTimeline)
        defer { shown.close() }
        let root = shown.session.rootViewController
        let preset = try PresetEditorForTests()
        try await root.presentForTesting(preset.screen)
        try await preset.type(typed)

        _ = try await shown.select(.inTimeline)
        try await waitUntil { root.presentedViewController == nil && preset.savedName == saved }
        #expect(shown.harness.openedURLs.isEmpty)
    }

    /// `kept`をいちばん手前に出し、それを返す。
    private func present(_ kept: ScreenKeptUnderOperationStatus, in shown: ShownHome) async throws -> UIViewController {
        let session = shown.session
        let root = session.rootViewController
        let screen: UIViewController
        switch kept {
        case .expandedEmojiPalette:
            let palette = try await shown.openEmojiPalette()
            palette.sheetPresentationController?.selectedDetentIdentifier = .large
            return palette
        case .emojiPaletteAboveBrowser:
            _ = try await shown.openBrowser()
            return try await shown.openEmojiPalette()
        case .browserAboveSettings:
            session.open(try Self.url("settings"))
            try await waitUntil { root.presentedViewController?.isBeingPresented == false }
            return try await shown.openBrowser()
        case .browserInLandscape:
            shown.window.traitOverrides.verticalSizeClass = .compact
            return try await shown.openBrowser()
        case .alert:
            screen = UIAlertController(title: "確認", message: nil, preferredStyle: .alert)
        case .alertAboveSettings:
            session.open(try Self.url("settings"))
            try await waitUntil { root.presentedViewController?.isBeingPresented == false }
            screen = UIAlertController(title: "確認", message: nil, preferredStyle: .alert)
        case .alertAboveBrowser:
            _ = try await shown.openBrowser()
            screen = UIAlertController(title: "確認", message: nil, preferredStyle: .alert)
        case .report, .reportWithoutComment:
            let draft = ReportDraft(accountID: "2", acct: "bob", statusID: nil, actorHandle: nil, api: ReportDraft.API(rules: { [] }, submit: { _ in }))
            draft.category = .spam
            draft.comment = kept == .report ? "spam" : ""
            screen = ReportView.sheet(draft: draft) { _ in }
        case .scheduleDate:
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            screen = ScheduleDateSheet(title: "予約の日時", date: date, minimumDate: date, confirmTitle: "完了") { _ in } onClose: {}
        case .extendedURL:
            let prompt = try #require(ExtendedURLPrompt([ExtendedURL(insertedURL: "https://example.com/1", continuation: "これ", offset: 21)], scheduling: false))
            let sheet = ExtendedURLSheet(prompt: prompt, timing: ExtendedURLTiming(tuning: AppDependencies.tuning)) { _ in } onClose: {} onDismissed: {}
            sheet.measure(width: root.view.bounds.width)
            screen = sheet
        case .languageSearch:
            let picker = PostingLanguagePicker(defaultCode: nil, selectedCode: nil, recentCodes: []) { [] }
            picker.query = "en"
            screen = PostingLanguageSheet(picker: picker, onSelect: { _ in }, onClose: {})
        case .presetWithTakenName, .coveredPresetWithTakenName:
            let preset = try PresetEditorForTests()
            try await root.presentForTesting(preset.screen)
            try await preset.type(PresetEditorForTests.takenName)
            if kept == .coveredPresetWithTakenName {
                try await preset.cover()
            }
            return preset.screen
        case .editor, .sheetAboveEditor:
            let editor = UIViewController()
            editor.isModalInPresentation = true
            let navigation = UINavigationController(rootViewController: editor)
            if kept == .sheetAboveEditor {
                try await root.presentForTesting(navigation)
                screen = UIViewController()
            } else {
                screen = navigation
            }
        case .crop:
            try await root.presentForTesting(UIViewController())
            let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100)).image { $0.fill(CGRect(x: 0, y: 0, width: 100, height: 100)) }.cgImage)
            screen = UINavigationController(rootViewController: ProfileImageCropViewController(image: image, kind: .avatar, avatarShape: .circle))
            screen.modalPresentationStyle = .fullScreen
        }
        try await root.frontmostPresented.presentForTesting(screen)
        switch kept {
        case .report:
            try await waitUntil { screen.isModalInPresentation }
        case .languageSearch:
            try await waitUntil { screen.view.descendants(of: UISearchTextField.self).first?.text == "en" }
        default:
            break
        }
        return screen
    }

    /// ビューアの上の「操作の状況」で投稿を選択したら、ビューアを閉じ終えたことを、ビューアを出した側にも知らせる。知らせないと、投稿欄は添付のビューアを出している扱いのまま残る。
    @Test func operationStatusTellsPresenterThatViewerClosed() async throws {
        let shown = try await showHome(for: .inTimeline)
        defer { shown.close() }
        let root = shown.session.rootViewController
        let attachment = MediaAttachment(id: "1", type: .image, url: URL(string: "https://x.example/1.png"), previewUrl: nil)
        let viewer = MediaViewerController(
            attachments: [attachment], startIndex: 0, store: .offline,
            dragToDismiss: DragToDismiss(distanceThreshold: 0.12, velocityThreshold: 0.8, smallestScale: 0.6, fadeDistance: 0.5, restoreDuration: 0.35),
            timing: MediaViewerController.Timing(openDuration: 0.1, closeDuration: 0.1, dragCloseBounce: 0, drawsUnderBars: true, openHandoffEnd: 0.3, openBarOverlapFadeStart: 0.7, handoffStart: 0.7, barOverlapFadeEnd: 0.3, savedChipDuration: 1.5, videoControlsHideDelay: 3, videoSkipEffectDuration: 0.3, doubleTapZoomDuration: 0.2),
            settings: AppDependencies.settings, sourceTile: { _ in nil }
        )
        var closeCount = 0
        viewer.onCloseFinish = { closeCount += 1 }
        try await root.presentForTesting(viewer)

        _ = try await shown.select(.inTimeline)
        try await waitUntil { shown.frames.isRunning }

        #expect(root.presentedViewController == nil)
        #expect(closeCount == 1)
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

    /// 開いているスレッドの会話の読み込みと、ログアウトされたと分かる時点の順。
    enum ConversationLoad: CaseIterable {
        /// 読んでいる途中で分かり、そのあとに読めた。
        case readLater
        /// 読んでいる途中で分かり、そのあとに読めなかった。
        case failedLater
        /// 読めなかったあとに分かった。
        case failed
        /// 読み終えたあとに分かった。
        case read
    }

    /// ログアウトされたと分かったら、会話を読んでいる途中か、読めなかったスレッドの末尾を、その場で「ログインし直す」に替える。読んでいる途中の会話は、読めたら並べる。読み終えたスレッドの末尾は替えない。
    @Test(arguments: ConversationLoad.allCases)
    func unauthorizedReplacesUnfinishedThreadFooter(load: ConversationLoad) async throws {
        let bodies = try Self.startupBodies()
        let gate = Gate(isOpen: load == .failed || load == .read)
        let harness = try SessionHarness(transport: ScriptedTransport { request in
            let path = request.url?.path() ?? ""
            guard path == "/api/v1/statuses/3/context" else { return (200, bodies[path] ?? Data("[]".utf8)) }
            try await gate.wait()
            guard load == .read || load == .readLater else { return (500, Data(#"{"error":"Internal Server Error"}"#.utf8)) }
            return (200, Data(#"{"ancestors":[],"descendants":[]}"#.utf8))
        })
        let session = harness.makeSession(for: harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        session.start()
        let home = session.home.viewController
        try await waitUntil { home.displayedStatusIDs == Self.homeIDs }
        home.onOpenThread?(Self.status("3", by: harness.credential), CGRect(x: 0, y: 200, width: 393, height: 100))
        let thread = try #require(session.tabs.selectedNavigation?.topViewController as? TimelineViewController)
        let controller = try #require(thread.lifetimeOwner as? ThreadController)
        let asksToLogIn = { if case .failed(let reason) = thread.footerState { reason.loggedOutAccount?.id == harness.credential.id } else { false } }
        try await waitUntil {
            switch load {
            case .readLater, .failedLater: gate.waiterCount == 1
            case .failed: if case .failed = thread.footerState { true } else { false }
            case .read: controller.runningTaskCount == 0 && thread.footerState == .idle
            }
        }

        session.reportUnauthorized()
        #expect(asksToLogIn() == (load != .read))

        gate.open()
        try await waitUntil { controller.runningTaskCount == 0 && thread.footerState != .loading }
        if load == .readLater {
            try await waitUntil { thread.footerState == .idle }
        } else {
            #expect(asksToLogIn() == (load != .read))
        }
    }

    // MARK: - 人のリスト

    /// プロフィールの、人のリストを開くボタン。
    enum PeopleListButton: CaseIterable {
        case following, followers, allEndorsements
    }

    /// プロフィールから開いた人のリストは、その人のアカウントの応答がまだ届いていなくても、見出しの下にハンドルを出して開く。引っ越し先のプロフィールを開いてすぐ、数を選択したときのため。
    @Test(arguments: PeopleListButton.allCases)
    func peopleListFromProfileShowsHandleAtOnce(button: PeopleListButton) async throws {
        let bodies = try Self.startupBodies()
        let gate = Gate()
        let harness = try SessionHarness(transport: ScriptedTransport { request in
            let path = request.url?.path() ?? ""
            if path.hasPrefix("/api/v1/accounts") { try await gate.wait() }
            return (200, bodies[path] ?? Data("[]".utf8))
        })
        let session = harness.makeSession(for: harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        session.start()
        let home = session.home.viewController
        try await waitUntil { home.displayedStatusIDs == Self.homeIDs }
        let navigation = try #require(session.tabs.selectedNavigation)
        home.onOpenProfile?(Account(id: "9", username: "carol", acct: "carol@remote.example", displayName: "Carol", avatar: nil))
        let profile = try #require(navigation.topViewController as? TimelineViewController)
        let header = try #require(profile.headerView as? ProfileHeaderView)
        try await waitUntil { navigation.transitionCoordinator == nil && profile.viewIfLoaded?.window != nil }

        switch button {
        case .following: header.onOpenCountList?(.following)
        case .followers: header.onOpenCountList?(.followers)
        case .allEndorsements: header.onOpenAllEndorsements?()
        }

        let list = try #require(navigation.topViewController)
        #expect(list !== profile)
        #expect(list.navigationItem.subtitle == "@carol@remote.example")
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
    // MARK: - 共有

    /// 編集の元の本文と、サーバーの設定の応答を、門を開くまで返さないアカウント。
    @MainActor
    private struct SharingHarness {
        let source = Gate()
        let instance = Gate()
        let harness: SessionHarness

        /// - Parameter configuration: サーバーの設定。nilなら、読めずに断られる。
        init(configuration: String?) throws {
            harness = try SessionHarness(transport: ScriptedTransport { [source, instance] request in
                switch request.url?.path() {
                case "/api/v1/statuses/1/source":
                    try await source.wait()
                    return (200, Data(#"{"id":"1","text":"元の本文","spoiler_text":""}"#.utf8))
                case "/api/v2/instance":
                    try await instance.wait()
                    return configuration.map { (200, Data(#"{"configuration":\#($0)}"#.utf8)) } ?? (403, Data(#"{"error":"This action is not allowed"}"#.utf8))
                default:
                    return (200, Data("{}".utf8))
                }
            })
        }
    }

    /// `session`に画像を1つ共有し、受け取るまで待つ。
    private func shareImage(to session: SessionController) async throws {
        let inbox = try #require(SharedMediaInbox.app)
        let image = TestScratch.url("SessionControllerTests", pathExtension: "png")
        try UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { _ in }.write(to: image)
        let id = UUID()
        try inbox.store(image, id: id, index: 0)
        session.open(.share(id: id, unreadableCount: 0))
        // 受け取ると、受け渡しのフォルダーから消える。
        try await waitUntil { (try? inbox.files(id: id)) == nil }
    }

    /// 編集の元の本文を待つ間にメディアを共有しても、添付できるかが決まる前に元の本文が届いたら、待たせずに編集を始める。先に添付できたら始めず、添付できずに断られたら始める。
    /// 編集が始まったあとに添付できたら、その編集に添付する。
    @Test(arguments: [true, false], [true, false])
    func sharedMediaStopsWaitingEditOnlyWhenAttachedFirst(isAttachable: Bool, sourceArrivesFirst: Bool) async throws {
        let sharing = try SharingHarness(configuration: isAttachable ? "{}" : nil)
        let session = sharing.harness.makeSession(for: sharing.harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let model = session.composer.model
        session.home.viewController.onStatusAction?(.edit, Self.status("1", by: sharing.harness.credential))
        try await waitUntil { sharing.source.waiterCount == 1 }
        try await shareImage(to: session)
        try await waitUntil { sharing.instance.waiterCount >= 1 }

        func decideAttachment() async throws {
            sharing.instance.open()
            try await waitUntil { !model.attachments.isEmpty || session.rootViewController.frontmostPresented is UIAlertController }
        }
        if sourceArrivesFirst {
            sharing.source.open()
            try await waitUntil { model.editedStatus?.id == "1" }
            #expect(model.text == "元の本文")
            try await decideAttachment()
        } else {
            try await decideAttachment()
            sharing.source.open()
        }

        let startsEdit = sourceArrivesFirst || !isAttachable
        if startsEdit {
            try await waitUntil { model.editedStatus?.id == "1" }
            #expect(model.text == "元の本文")
        } else {
            #expect(model.editedStatus == nil)
        }
        #expect(model.attachments.count == (isAttachable ? 1 : 0))
    }

    /// 先に共有したメディアで上限まで埋まっていて、あとから共有したメディアが1つも添付されなければ、前に選択した編集は止めない。応答が届いたら、添付したメディアを捨ててよいかを確かめる。
    @Test func sharedMediaOverLimitKeepsWaitingEdit() async throws {
        let sharing = try SharingHarness(configuration: #"{"statuses":{"max_media_attachments":1}}"#)
        let session = sharing.harness.makeSession(for: sharing.harness.credential)
        defer { session.stop() }
        let window = try SessionHarness.show(session)
        defer { window.isHidden = true }
        let model = session.composer.model
        var skippedCount = 0
        model.onPastedMediaSkipped = { skippedCount += $0.count }

        try await shareImage(to: session)
        try await waitUntil { sharing.instance.waiterCount >= 1 }
        session.home.viewController.onStatusAction?(.edit, Self.status("1", by: sharing.harness.credential))
        try await waitUntil { sharing.source.waiterCount == 1 }
        try await shareImage(to: session)
        #expect(model.attachments.isEmpty)
        sharing.instance.open()
        try await waitUntil { !model.attachments.isEmpty && skippedCount >= 1 }
        #expect(model.attachments.count == 1)
        #expect(skippedCount == 1)
        #expect(sharing.source.waiterCount == 1)

        sharing.source.open()
        try await waitUntil { session.rootViewController.frontmostPresented is UIAlertController }
        #expect(model.attachments.count == 1)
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
        try url("tab/\(name)")
    }

    private static func url(_ path: String) throws -> AppURL {
        let url = try #require(URL(string: "\(AppURL.scheme)://\(path)"))
        return try #require(AppURL(url))
    }
}
