import SafariServices
import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.scratch, .serialized, .failureState)
struct InAppBrowserTests {
    private let notices = NoticeCenter()

    /// シートを出している間に別のリンクを開くと、上に出したモーダルビューごと閉じて差し替え、そのモーダルビューにも閉じたことを知らせる。
    /// 投稿欄のシートは手前のSafariの上に出すので、知らせないと投稿欄がシートを出したままの扱いになる。
    @Test func replacingClosesScreensAboveAndNotifiesThem() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let browser = InAppBrowser(tuning: .withoutBrowserMotion(), settings: AppDependencies.settings)
        browser.open(try #require(URL(string: "https://example.com/1")), from: root)
        try await waitUntil { root.presentedViewController is InAppBrowserSheet && root.presentedViewController?.isBeingPresented == false }
        let first = try #require(root.presentedViewController)
        var closed = 0
        let sheet = ScheduleDateSheet(title: "予約の日時", date: Date(timeIntervalSince1970: 1_800_000_000), minimumDate: Date(timeIntervalSince1970: 1_700_000_000), confirmTitle: "完了") { _ in } onClose: {
            closed += 1
        }
        try await first.presentForTesting(sheet)

        browser.open(try #require(URL(string: "https://example.com/2")), from: root)

        try await waitUntil { root.presentedViewController is InAppBrowserSheet && root.presentedViewController !== first }
        #expect(root.presentedViewController?.presentedViewController == nil)
        #expect(closed == 1)
        #expect(browser.isPresented)
        root.dismiss(animated: false)
    }

    /// Safariはシートのバーの下にモーダルで重ね、Safariを閉じたら（×）、バーだけの空のシートを残さず、シートごと閉じる。
    @Test func closingSafariClosesTheSheet() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let browser = InAppBrowser(tuning: .withoutBrowserMotion(), settings: AppDependencies.settings)
        browser.open(try #require(URL(string: "https://example.com/1")), from: root)
        try await waitUntil { root.presentedViewController is InAppBrowserSheet && root.presentedViewController?.isBeingPresented == false }
        let sheet = try #require(root.presentedViewController as? InAppBrowserSheet)
        #expect(sheet.presentedViewController == nil)
        let safari = try #require(sheet.safari)
        #expect(safari.presentingViewController?.parent === sheet)

        safari.dismiss(animated: true)

        try await waitUntil { root.presentedViewController == nil }
    }

    /// シートの上端からSafariのバーの真ん中までには、シートのドラッグ可能領域をSafariより手前に重ねる。左右のSafariのボタンの上には重ねない。
    @Test func barGrabAreaSitsAboveSafariBar() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let browser = InAppBrowser(tuning: .withoutBrowserMotion(), settings: AppDependencies.settings)
        browser.open(try #require(URL(string: "https://example.com/1")), from: root)
        try await waitUntil { root.presentedViewController is InAppBrowserSheet && root.presentedViewController?.isBeingPresented == false }
        let sheet = try #require(root.presentedViewController as? InAppBrowserSheet)
        try await waitUntil { sheet.safari?.viewIfLoaded?.window != nil }
        sheet.view.layoutIfNeeded()
        let safari = try #require(sheet.safari)

        let handle = CGFloat(TuningCatalog.inAppBrowserHandleHeight.defaultValue)
        let inset = CGFloat(TuningCatalog.inAppBrowserBarGrabInset.defaultValue)
        let height = CGFloat(TuningCatalog.inAppBrowserBarGrabHeight.defaultValue)

        #expect(sheet.view.subviews.last === sheet.barGrabArea)
        #expect(safari.view.isDescendant(of: sheet.view))
        let safariInset = CGFloat(TuningCatalog.inAppBrowserSafariTopInset.defaultValue)
        #expect(sheet.barGrabArea.frame == CGRect(x: inset, y: 0, width: sheet.view.bounds.width - inset * 2, height: safariInset + handle + height))
        root.dismiss(animated: false)
    }

    /// ドラッグ可能領域の高さを0にすると、Safariのバーの上に何も重ねない。
    @Test func zeroBarGrabHeightAddsNothing() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let tuning = TuningStore.withoutBrowserMotion()
        tuning.setValue(0, for: TuningCatalog.inAppBrowserBarGrabHeight)
        let browser = InAppBrowser(tuning: tuning, settings: AppDependencies.settings)
        browser.open(try #require(URL(string: "https://example.com/1")), from: root)
        try await waitUntil { root.presentedViewController is InAppBrowserSheet && root.presentedViewController?.isBeingPresented == false }
        let sheet = try #require(root.presentedViewController as? InAppBrowserSheet)

        #expect(sheet.barGrabArea.superview == nil)
        root.dismiss(animated: false)
    }

    /// シートが止まったら、Safariをシートの見えている高さに合わせる。出したときの大きさのまま残ると、広げたシートの下が空く。
    @Test func safariFollowsSheetSize() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let clock = TestClock()
        let tuning = TuningStore(defaults: nil)
        tuning.setValue(0, for: TuningCatalog.inAppBrowserDockDuration)
        let browser = InAppBrowser(tuning: tuning, settings: AppDependencies.settings, clock: clock)
        let sheet = try await openSheet(with: browser, from: root)
        let presentation = try #require(sheet.sheetPresentation)

        presentation.select(.large, animated: false)
        let delay = Duration.seconds(TuningCatalog.inAppBrowserSafariResizeDelay.defaultValue)
        try await clock.advance(afterSleeping: delay)
        let large = CGFloat(presentation.layout.large)
        try await waitUntil { sheet.safari?.view.frame.maxY == large }
        root.dismiss(animated: false)
    }

    /// 伏せた段ではSafariを中くらいの高さのままにして、下のツールバーをシートの下へはみ出させる。
    @Test func safariKeepsMediumHeightWhenCollapsed() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let clock = TestClock()
        let tuning = TuningStore(defaults: nil)
        tuning.setValue(0, for: TuningCatalog.inAppBrowserDockDuration)
        let browser = InAppBrowser(tuning: tuning, settings: AppDependencies.settings, clock: clock)
        let sheet = try await openSheet(with: browser, from: root)
        let presentation = try #require(sheet.sheetPresentation)

        presentation.select(.collapsed, animated: false)
        let delay = Duration.seconds(TuningCatalog.inAppBrowserSafariResizeDelay.defaultValue)
        try await clock.advance(afterSleeping: delay)
        let medium = try #require(presentation.layout.medium)
        try await waitUntil { sheet.safari?.view.frame.maxY == CGFloat(medium) }
        root.dismiss(animated: false)
    }

    /// シートの移動はレイヤーアニメーションで動かす。SwiftUIのスプリングを`UIView.animate(_:changes:)`に渡すと、アプリ側で毎フレーム値を更新して動かすため、60Hzで描画される。
    @Test func sheetMovesOnLayers() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let browser = InAppBrowser(settings: AppDependencies.settings)
        let sheet = try await openSheet(with: browser, from: root)
        let presentation = try #require(sheet.sheetPresentation)
        let view = try #require(presentation.presentedView)

        presentation.select(.large, animated: true)

        let springs = (view.layer.animationKeys() ?? []).compactMap { view.layer.animation(forKey: $0) as? CASpringAnimation }
        #expect(!springs.isEmpty)
        root.dismiss(animated: false)
    }

    /// シートを出し終えたら、表示アニメーションのスプリングをレイヤーに残さない。残ると、停止後もアニメーション中とみなされ続ける。
    @Test func presentingLeavesNoAnimations() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let clock = LayerClock(freezing: try #require(root.view.window).layer)
        defer { clock.release() }
        let browser = InAppBrowser(settings: AppDependencies.settings)
        browser.open(try #require(URL(string: "https://example.com/1")), from: root)
        try await clock.advance(until: { root.presentedViewController is InAppBrowserSheet && root.presentedViewController?.isBeingPresented == false })
        let sheet = try #require(root.presentedViewController as? InAppBrowserSheet)
        try await clock.advance(until: { sheet.safari?.viewIfLoaded?.window != nil })
        let view = try #require(sheet.sheetPresentation?.presentedView)
        // 出し終えた時点で、表示アニメーションの続きは終わっている。そのあと続けて段の高さへ動くことがあり、その続きも止まれば外れる。
        let rests = (view.layer.animationKeys() ?? []).filter { $0.hasPrefix("springToRest.") }
        // 終わるまで待つ形にすると、外れないときに、固まったとみなす上限まで1フレームずつ進めてから失敗する。続きの長さだけ進めてから確かめる。
        let longest = rests.compactMap { view.layer.animation(forKey: $0)?.duration }.max() ?? 0
        try await clock.advance(by: longest + LayerClock.frame)
        #expect(Set(view.layer.animationKeys() ?? []).isDisjoint(with: rests))

        root.dismiss(animated: false)
    }

    /// 動いている途中につかむと、今見えている位置で止め、足し合わせるスプリングの残りを外す。残すと、止めた位置に残りが足されて動き続ける。
    @Test func grabbingWhileMovingStopsWhereShown() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let root = harness.viewController
        let browser = InAppBrowser(settings: AppDependencies.settings)
        let sheet = try await openSheet(with: browser, from: root)
        let presentation = try #require(sheet.sheetPresentation)
        let view = try #require(presentation.presentedView)
        let window = try #require(view.window)
        let start = view.frame.minY
        let clock = LayerClock(freezing: window.layer)
        defer { clock.release() }

        presentation.select(.large, animated: true)
        try await clock.advance(by: 0.1)
        let shown = try #require(view.layer.presentation()?.frame.minY)
        #expect(shown != start && shown != view.frame.minY)

        presentation.cancelMove()

        #expect(view.layer.animationKeys()?.isEmpty ?? true)
        #expect(abs(view.frame.minY - shown) < 0.5)
        root.dismiss(animated: false)
    }

    private func openSheet(with browser: InAppBrowser, from root: UIViewController) async throws -> InAppBrowserSheet {
        browser.open(try #require(URL(string: "https://example.com/1")), from: root)
        try await waitUntil { root.presentedViewController is InAppBrowserSheet && root.presentedViewController?.isBeingPresented == false }
        let sheet = try #require(root.presentedViewController as? InAppBrowserSheet)
        try await waitUntil { sheet.safari?.viewIfLoaded?.window != nil }
        return sheet
    }
}
