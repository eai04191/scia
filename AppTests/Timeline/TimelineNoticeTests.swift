import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// ウィンドウ上に重ねたチップ列の配置位置。仕様はdocs/notices.mdの「チップ」と「置き場所」にある。
@Suite(.scratch, .failureState)
@MainActor
struct TimelineNoticeTests {
    private let failure = Notice.interactionFailure(title: "お気に入りを変更できませんでした") {}

    private func chipMinY(in harness: TimelineHarness) throws -> CGFloat {
        let chip = try #require(harness.overlay.column.stack.chips.first)
        harness.window.layoutIfNeeded()
        return chip.convert(chip.bounds, to: nil).minY
    }

    /// タイムラインではナビゲーションバーのすぐ下に置く。
    @Test func chipSitsBelowNavigationBar() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)

        let navigationBar = try #require(harness.viewController.navigationController?.navigationBar)
        let barBottom = navigationBar.convert(navigationBar.bounds, to: nil).maxY
        #expect(try abs(chipMinY(in: harness) - (barBottom + 8)) < 1)
    }

    /// 新着ボタンが出入りしてもチップを動かさず、ボタンの上に重ねて表示する。表示中のチップを選択しようとしている間に、位置が変わらないようにするため。
    @Test func chipStaysWhenNewArrivalsButtonAppears() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)
        let alone = try chipMinY(in: harness)

        harness.viewController.setUnreadCount(5)
        #expect(try chipMinY(in: harness) == alone)

        harness.viewController.setUnreadCount(0)
        #expect(try chipMinY(in: harness) == alone)
    }

    /// 指が触れている間（VoiceOverフォーカスが乗っている間も含む）は、画面遷移しても移動させず、離したら移動させる。
    @Test func heldChipStaysUntilReleased() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)
        let before = try chipMinY(in: harness)
        let chip = try #require(harness.overlay.column.stack.chips.first)

        chip.accessibilityElementDidBecomeFocused()
        try await pushLowerScreen(on: harness, below: before)
        #expect(try chipMinY(in: harness) == before)

        chip.accessibilityElementDidLoseFocus()
        #expect(try chipMinY(in: harness) > before + 20)
    }

    /// アニメーションなしで再配置した直後（描画が確定する前）に触れても、新しい配置位置に留める。
    /// 静止状態の`presentation()`は最後に描画確定した時点の古い位置を返すため、それを表示位置として使うと列が古い位置へ飛んでしまう。
    @Test func heldRightAfterPlacementWithoutAnimationStaysWherePlaced() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)
        let placed = try chipMinY(in: harness)
        let chip = try #require(harness.overlay.column.stack.chips.first)
        // 今の位置で描画を確定させてから、動かさずに置き直す。
        CATransaction.flush()
        harness.viewController.additionalSafeAreaInsets.top += 40
        harness.window.layoutIfNeeded()
        let moved = try chipMinY(in: harness)
        #expect(moved != placed, "動かさずに置き直す条件になっていません")

        chip.accessibilityElementDidBecomeFocused()

        #expect(try chipMinY(in: harness) == moved)
    }

    /// 画面遷移で移動中に触れたら、その位置で停止して留める。
    @Test func chipStopsWhereItIsWhenHeldWhileMoving() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(1, for: TuningCatalog.noticeAnimationDuration)
        let clock = LayerClock(freezing: harness.window.layer)
        let column = harness.overlay.column
        harness.viewController.showNotice(failure)
        try await clock.runUntilIdle()
        let start = try chipMinY(in: harness)
        let chip = try #require(column.stack.chips.first)

        try await pushLowerScreen(on: harness, below: start)
        let end = try chipMinY(in: harness)
        try await clock.advance(by: 0.2)
        let shown = try #require(column.layer.presentation()?.position.y)
        chip.accessibilityElementDidBecomeFocused()

        #expect(column.layer.animationKeys()?.isEmpty ?? true)
        #expect(abs(column.center.y - shown) < 1)
        let heldMinY = try chipMinY(in: harness)
        #expect(heldMinY > start && heldMinY < end)
    }

    /// 出現アニメーションの途中に指で触れても、スケールと不透明度は見えている状態からアニメーションを続け、1フレームで切り替えない。
    @Test func grabbingAppearingChipKeepsItsAppearance() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(1, for: TuningCatalog.noticeAnimationDuration)
        let clock = LayerClock(freezing: harness.window.layer)
        let stack = harness.overlay.column.stack
        harness.viewController.showNotice(failure)
        try await clock.advance(by: 0.2)
        let chip = try #require(stack.chips.first)
        let before = presentedAppearance(of: chip)
        #expect(before.scale < 0.99 && before.alpha < 0.99)

        stack.beginFollowingFinger(chip)
        CATransaction.flush()

        let grabbed = presentedAppearance(of: chip)
        #expect(abs(grabbed.scale - before.scale) < 0.001)
        #expect(abs(grabbed.alpha - before.alpha) < 0.001)
        try await clock.advance(by: 0.4)
        let later = presentedAppearance(of: chip)
        #expect(later.scale > grabbed.scale && later.alpha > grabbed.alpha)
    }

    /// 進捗の数字の桁が増えたとき（8%から10%）も、値が付くときと同じく、ガラスを1フレームで広げず、アニメーションの中で広げる。
    @Test func progressGainingDigitWidensWithAnimation() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(1, for: TuningCatalog.noticeAnimationDuration)
        let clock = LayerClock(freezing: harness.window.layer)
        let stack = harness.overlay.column.stack
        stack.setPersistent(Notice(id: "download", kind: .progress, title: "ダウンロード中", value: "8%"))
        try await clock.runUntilIdle()
        let chip = try #require(stack.chips.first)
        let before = try #require(chip.layer.presentation()).bounds.width

        stack.setPersistent(Notice(id: "download", kind: .progress, title: "ダウンロード中", value: "10%"))
        CATransaction.flush()

        // 見えている幅はまだ変わらず、配置上の幅は広がっている。1フレームで広げず、アニメーションの中で広げる。
        #expect(abs(try #require(chip.layer.presentation()).bounds.width - before) < 0.5)
        #expect(chip.bounds.width > before + 1)
    }

    /// チップと内部のガラスコンテナについて、現在描画されているスケールと不透明度。
    private func presentedAppearance(of chip: NoticeChip) -> (scale: CGFloat, alpha: CGFloat) {
        var scale: CGFloat = 1
        var alpha: CGFloat = 1
        for layer in [chip.layer] + (chip.layer.sublayers ?? []) {
            let shown = layer.presentation() ?? layer
            scale *= shown.affineTransform().a
            alpha *= CGFloat(shown.opacity)
        }
        return (scale, alpha)
    }

    /// 一番上からオーバースクロールしても、列は下げない。オーバースクロールの量が十分なら、一番上の投稿が列の下に見えるため。
    @Test func pullingDownLeavesChipInPlace() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 20, startingAt: 1000))
        harness.viewController.showNotice(failure)
        let before = try chipMinY(in: harness)

        let collectionView = harness.collectionView
        collectionView.contentOffset.y = -collectionView.adjustedContentInset.top - 50

        #expect(try chipMinY(in: harness) == before)
    }

    /// 再認証の行は列の最上部に表示し、チップはその下へ移動する。選択すると再認証を開始する。
    @Test func reauthenticationRowSitsAboveChips() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)
        let before = try chipMinY(in: harness)
        var started = 0

        harness.notices.reauthentication = NoticeCenter.Reauthentication(handle: "@alice@example.social") { started += 1 }

        let button = harness.overlay.column.reauthenticationButton
        harness.window.layoutIfNeeded()
        #expect(abs(button.convert(button.bounds, to: nil).minY - before) < 1)
        #expect(try chipMinY(in: harness) > before + button.bounds.height)
        #expect(button.configuration?.subtitle == "@alice@example.social")
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        #expect(harness.window.hitTest(center, with: nil) === button)
        button.sendActions(for: .primaryActionTriggered)
        #expect(started == 1)
    }

    /// チップに触れている間に再認証の行が表示されても、チップは動かさず、離したら行の下へ移動する。
    @Test func heldChipStaysWhenReauthenticationAppears() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)
        let before = try chipMinY(in: harness)
        let chip = try #require(harness.overlay.column.stack.chips.first)

        chip.accessibilityElementDidBecomeFocused()
        harness.notices.reauthentication = NoticeCenter.Reauthentication(handle: "@alice@example.social") {}
        #expect(try chipMinY(in: harness) == before)

        chip.accessibilityElementDidLoseFocus()
        let button = harness.overlay.column.reauthenticationButton
        #expect(try chipMinY(in: harness) > before + button.bounds.height)
    }

    /// チップを選択して表示する画面は、選択時点でウィンドウの最前面にある画面から表示する。通知発生時の画面がすでに閉じていても表示できるようにするため。
    @Test func noticePresenterIsResolvedWhenTapped() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let context = NoticeContext(viewer: nil, window: harness.window)
        let navigation = try #require(harness.viewController.navigationController)
        #expect(context.presenter === navigation)

        let sheet = UIViewController()
        try await harness.viewController.presentForTesting(sheet)
        defer { sheet.dismiss(animated: false) }
        #expect(context.presenter === sheet)
    }

    /// 常時表示のアプリ内通知のプロバイダを解除したら、そのチップを消す。
    @Test func removingPersistentContentRemovesChip() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.notices.setPersistent({ _ in Notice(id: "progress", kind: .progress, title: "処理中") }, in: .download)
        #expect(harness.overlay.column.stack.persistentNotice?.title == "処理中")

        harness.notices.setPersistent(nil, in: .download)

        #expect(harness.overlay.column.stack.persistentNotice == nil)
    }

    /// 閉じた常時表示チップは、進捗が変わっただけでは再表示せず、種類が変わったときや新しいアプリ内通知が出たときに再表示する。
    @Test func dismissedChipReturnsWhenItChanges() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let stack = harness.overlay.column.stack
        let source = NoticeSource(Notice(id: "download", kind: .progress, title: "ダウンロード中", value: "10%", valueIsProgress: true))
        harness.notices.setPersistent({ _ in source.notice }, in: .download)
        try dismiss(try #require(stack.chips.first))
        #expect(stack.persistentNotice == nil)

        source.notice?.value = "20%"
        harness.notices.persistentDidChange()
        #expect(stack.persistentNotice == nil)

        source.notice = Notice(id: "download", kind: .failure, title: "ダウンロードできませんでした")
        harness.notices.persistentDidChange()
        #expect(stack.persistentNotice?.kind == .failure)

        try dismiss(try #require(stack.chips.first))
        #expect(stack.persistentNotice == nil)
        harness.viewController.showNotice(failure)
        #expect(stack.persistentNotice?.kind == .failure)
        #expect(stack.transientNotice != nil)
    }

    /// テスト内で内容を書き換えるための常時表示アプリ内通知の保持クラス。
    @MainActor
    private final class NoticeSource {
        var notice: Notice?
        init(_ notice: Notice) { self.notice = notice }
    }

    /// 件数のように進捗ではない値が変わったら、閉じたチップを再表示する。
    @Test func dismissedChipReturnsWhenCountChanges() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let stack = harness.overlay.column.stack
        let source = NoticeSource(.downloads(count: 2, action: .none))
        harness.notices.setPersistent({ _ in source.notice }, in: .download)
        try dismiss(try #require(stack.chips.first))

        source.notice = .downloads(count: 3, action: .none)
        harness.notices.persistentDidChange()

        #expect(stack.persistentNotice?.value == "3件")
    }

    /// 非アクティブな発生元に新しい常時表示アプリ内通知が出た場合も、閉じたチップを再表示する。
    @Test func dismissedChipReturnsWhenAnotherPersistentNoticeArrives() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let stack = harness.overlay.column.stack
        harness.notices.setPersistent({ _ in Notice(id: "failure", kind: .failure, title: "ダウンロードできませんでした") }, in: .download)
        let debug = NoticeSource(Notice(id: "progress.1", kind: .progress, title: "処理中", valueIsProgress: true))
        harness.notices.setPersistent({ _ in debug.notice }, in: .debug)
        try dismiss(try #require(stack.chips.first))
        #expect(stack.persistentNotice == nil)

        debug.notice = Notice(id: "progress.2", kind: .progress, title: "処理中", valueIsProgress: true)
        harness.notices.persistentDidChange()

        #expect(stack.persistentNotice?.id == "failure")
    }

    private func dismiss(_ chip: NoticeChip) throws {
        let action = try #require(chip.accessibilityCustomActions?.first { $0.name == "閉じる" })
        #expect(action.actionHandler?(action) == true)
    }

    /// 再認証の行は閉じられない。
    @Test func reauthenticationRowCannotBeDismissed() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.notices.reauthentication = NoticeCenter.Reauthentication(handle: "@alice@example.social") {}

        let button = harness.overlay.column.reauthenticationButton
        #expect(button.accessibilityCustomActions?.isEmpty ?? true)
        #expect(!(button.gestureRecognizers ?? []).contains { $0 is UIPanGestureRecognizer })
    }

    /// チップのない場所に触れたら、下のタイムラインへ通す。
    @Test func touchesOutsideChipsReachList() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)
        let chip = try #require(harness.overlay.column.stack.chips.first)
        harness.window.layoutIfNeeded()
        let below = chip.convert(CGPoint(x: chip.bounds.midX, y: chip.bounds.maxY + 80), to: nil)

        let hit = try #require(harness.window.hitTest(below, with: nil))
        #expect(hit.isDescendant(of: harness.collectionView))
    }

    /// 画面遷移したら、チップは前の画面と一緒に流れず、次の画面の位置へ動く。戻れば元の位置に戻る。
    @Test func chipMovesToPushedScreenAndBack() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)
        let onTimeline = try chipMinY(in: harness)

        let pushed = try await pushLowerScreen(on: harness, below: onTimeline)
        #expect(try abs(chipMinY(in: harness) - pushed.top) < 1)
        #expect(harness.overlay.column.stack.chips.count == 1)

        try await changeScreen(on: harness) { $0.popViewController(animated: false) }
        #expect(try chipMinY(in: harness) == onTimeline)
    }

    /// 配置位置を指定しない画面では、上部のセーフエリアのすぐ下に配置する。
    @Test func chipSitsBelowSafeAreaOnPlainScreen() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.showNotice(failure)

        let pushed = UIViewController()
        try await changeScreen(on: harness) { $0.pushViewController(pushed, animated: false) }
        #expect(try abs(chipMinY(in: harness) - (pushed.view.safeAreaInsets.top + 8)) < 1)
    }

    /// タイムラインより100pt下にチップを配置する画面を、アニメーションなしでプッシュする。チップを移動させるトリガーとして使う。
    @discardableResult
    private func pushLowerScreen(on harness: TimelineHarness, below top: CGFloat) async throws -> LowerNoticeScreen {
        let screen = LowerNoticeScreen(top: top + 100)
        try await changeScreen(on: harness) { $0.pushViewController(screen, animated: false) }
        return screen
    }

    /// 画面をアニメーションなしで切り替え、チップを移動させる`didShow`が届くまで待つ。
    /// ウィンドウを表示した直後に切り替えると、iOS 27.3ではレイアウトの間ではなく次のrun loopで届く。
    private func changeScreen(on harness: TimelineHarness, _ change: (UINavigationController) -> Void) async throws {
        let navigation = try #require(harness.viewController.navigationController)
        let delegate = ShownScreenDelegate()
        navigation.delegate = delegate
        change(navigation)
        harness.window.layoutIfNeeded()
        try await waitUntil { delegate.shown === navigation.topViewController }
    }
}

/// アプリのデリゲートへそのまま渡し、表示された画面を記録する。
private final class ShownScreenDelegate: NSObject, UINavigationControllerDelegate {
    private let base = NoticeNavigationDelegate()
    private(set) var shown: UIViewController?

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        base.navigationController(navigationController, willShow: viewController, animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        base.navigationController(navigationController, didShow: viewController, animated: animated)
        shown = viewController
    }
}

/// チップの列を、決まった位置（ウィンドウ座標）に配置する画面。
private final class LowerNoticeScreen: UIViewController, NoticeScreen {
    let top: CGFloat

    init(top: CGFloat) {
        self.top = top
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    func noticePlacement(below: CGFloat) -> NoticePlacement {
        NoticePlacement(top: top)
    }
}
