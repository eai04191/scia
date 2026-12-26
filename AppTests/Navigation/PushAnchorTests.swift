import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct PushAnchorTests {
    @MainActor
    private struct Harness {
        let arrangement: TabArrangement
        let navigations: [TabItem: UINavigationController]
        let window: UIWindow

        init() throws {
            var navigations: [TabItem: UINavigationController] = [:]
            for item in [TabItem.home, .local, .federated, .notifications] {
                navigations[item] = UINavigationController(rootViewController: UIViewController())
            }
            self.navigations = navigations
            // 並べなかった項目は既定の並びから既定の表示で差し込まれるため、ナビゲーションを作らない項目も無効にして置く。
            let layout = MenuLayout<TabItem>(elements: [
                .item(.home, isVisible: true), .item(.notifications, isVisible: true), .more, .item(.local, isVisible: true), .item(.federated, isVisible: true),
                .item(.search, isVisible: false), .item(.bookmarks, isVisible: false), .item(.favourites, isVisible: false), .item(.scheduled, isVisible: false),
            ])
            arrangement = TabArrangement(navigation: { navigations[$0] }, layout: layout, restoring: .home, settings: AppDependencies.settings)
            let scene = try #require(
                UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                "テストのホストアプリにウィンドウシーンがありません"
            )
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            window.rootViewController = arrangement.tabBarController
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }

        func source(_ item: TabItem) throws -> UIViewController {
            try #require(navigations[item]?.topViewController)
        }
    }

    @Test func showingWhileNothingChanged() throws {
        let harness = try Harness()
        let anchor = PushAnchor(try harness.source(.home))

        #expect(anchor.isStillShowing)
    }

    /// 待つ間にほかのタブへ移ったら、見ていないタブにプッシュしない。戻ってくれば、またプッシュする。
    @Test func notShowingAfterMovingToAnotherTab() throws {
        let harness = try Harness()
        let anchor = PushAnchor(try harness.source(.home))

        harness.arrangement.show(.notifications)
        harness.window.layoutIfNeeded()
        #expect(!anchor.isStillShowing)

        harness.arrangement.show(.home)
        harness.window.layoutIfNeeded()
        #expect(anchor.isStillShowing)
    }

    /// 切り替えタブの中で別の項目に切り替えたときも、前の項目にプッシュしない。
    @Test func notShowingAfterSwitchingWithinSwitchTab() throws {
        let harness = try Harness()
        harness.arrangement.show(.local)
        harness.window.layoutIfNeeded()
        let anchor = PushAnchor(try harness.source(.local))
        #expect(anchor.isStillShowing)

        harness.arrangement.show(.federated)
        harness.window.layoutIfNeeded()
        #expect(!anchor.isStillShowing)
    }

    @Test func notShowingAfterPushingAnotherScreen() throws {
        let harness = try Harness()
        let anchor = PushAnchor(try harness.source(.home))

        harness.navigations[.home]?.pushViewController(UIViewController(), animated: false)
        #expect(!anchor.isStillShowing)
    }

    /// 添付ファイルのビューアのように、元の画面をウィンドウに残したまま上に重ねたときも、その裏にプッシュしない。閉じれば、またプッシュする。
    @Test func notShowingWhileCoveredByPresentedScreen() async throws {
        let harness = try Harness()
        let anchor = PushAnchor(try harness.source(.home))
        let viewer = UIViewController()
        viewer.modalPresentationStyle = .overFullScreen

        try await harness.arrangement.tabBarController.presentForTesting(viewer)
        #expect(!anchor.isStillShowing)

        try await viewer.dismissForTesting()
        #expect(anchor.isStillShowing)
    }

    /// モーダルビューを閉じている途中は、閉じるのと同時にその下にプッシュできるよう、プッシュする。
    @Test func showingWhilePresentedScreenIsBeingDismissed() async throws {
        let harness = try Harness()
        let root = harness.arrangement.tabBarController
        let anchor = PushAnchor(try harness.source(.home))
        let sheet = UIViewController()
        try await root.presentForTesting(sheet)

        root.dismiss(animated: false)
        #expect(sheet.isBeingDismissed)
        #expect(anchor.isStillShowing)
        try await waitUntil { root.presentedViewController == nil }
    }

    /// アプリ内のSafariを下げている間は後ろの画面を触れるので、プッシュする。全画面に広げたときと、シートの上にさらにモーダルビューを出したときはプッシュしない。
    @Test func showingOnlyWhileBrowserSheetLeavesScreenBehindUsable() async throws {
        let harness = try Harness()
        let root = harness.arrangement.tabBarController
        let anchor = PushAnchor(try harness.source(.home))
        let browser = InAppBrowser(tuning: .withoutBrowserMotion(), settings: AppDependencies.settings)
        browser.open(try #require(URL(string: "https://example.com/1")), from: root)
        try await waitUntil { root.presentedViewController is InAppBrowserSheet && root.presentedViewController?.isBeingPresented == false }
        let sheet = try #require(root.presentedViewController as? InAppBrowserSheet)
        let presentation = try #require(sheet.sheetPresentation)

        presentation.select(.collapsed, animated: false)
        #expect(anchor.isStillShowing)
        #expect(anchor.isStillInFront)
        presentation.select(.medium, animated: false)
        #expect(anchor.isStillShowing)
        #expect(anchor.isStillInFront)
        presentation.select(.large, animated: false)
        #expect(!anchor.isStillShowing)
        #expect(!anchor.isStillInFront)

        presentation.select(.collapsed, animated: false)
        let screen = UIViewController()
        screen.modalPresentationStyle = .overFullScreen
        try await sheet.frontmostPresented.presentForTesting(screen)
        #expect(!anchor.isStillShowing)
        #expect(!anchor.isStillInFront)
        try await screen.dismissForTesting()
        #expect(anchor.isStillShowing)

        // アラートは、下げたSafariの上に出ても、後ろの画面の操作の続き。
        let alert = UIAlertController(title: "確認", message: nil, preferredStyle: .alert)
        try await sheet.frontmostPresented.presentForTesting(alert)
        #expect(!anchor.isStillShowing)
        #expect(anchor.isStillInFront)
        try await alert.dismissForTesting()

        root.dismiss(animated: false)
    }

    /// 手前に残したシートの後ろにプッシュすると決めたら、シートが後ろの画面を触れるままにしている間は、プッシュする。待つ間にシートを広げたときと、その上にモーダルビューを出したときはプッシュしない。
    @Test func showingOnlyWhileKeptSheetLeavesScreenBehindUndimmed() async throws {
        let harness = try Harness()
        let root = harness.arrangement.tabBarController
        let source = try harness.source(.home)
        let sheet = UIViewController()
        let presentation = try #require(sheet.sheetPresentationController)
        let low = UISheetPresentationController.Detent.custom(identifier: .init("low")) { _ in 300 }
        presentation.detents = [low, .large()]
        presentation.selectedDetentIdentifier = low.identifier
        presentation.largestUndimmedDetentIdentifier = low.identifier
        try await root.presentForTesting(sheet)
        let anchor = PushAnchor(source, behind: sheet)
        #expect(anchor.isStillShowing)
        #expect(!PushAnchor(source).isStillShowing)

        presentation.selectedDetentIdentifier = .large
        #expect(!anchor.isStillShowing)

        presentation.selectedDetentIdentifier = low.identifier
        let screen = UIViewController()
        try await sheet.presentForTesting(screen)
        #expect(!anchor.isStillShowing)
        try await screen.dismissForTesting()
        #expect(anchor.isStillShowing)

        root.dismiss(animated: false)
    }

    @Test func notShowingAfterGoingBack() throws {
        let harness = try Harness()
        let navigation = try #require(harness.navigations[.home])
        navigation.pushViewController(UIViewController(), animated: false)
        let anchor = PushAnchor(try harness.source(.home))

        navigation.popViewController(animated: false)
        #expect(!anchor.isStillShowing)
    }
}
