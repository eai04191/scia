import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// コンテキストメニュー表示中もリストの更新と再描画は即座に反映し、メニューの起点となった行をスクロール追従で流さないことを確認する。
/// スワイプアクションを閉じるアニメーション中は、完了するまでリスト更新を保留することも確認する。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct RowHoldTests {
    /// 最上部でメニューを表示中に届いたリスト更新は即座に反映する。スクロール追従はせず、メニュー起点の行位置を保つ。
    /// 新着を待たせないよう、メニュー表示中はユーザー操作中とは見なさない。メニューを閉じた後も追従には戻らない。
    @Test func entriesAreAppliedWhileMenuIsShownWithoutFollowing() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let touched = try #require(harness.windowMinY(of: .status(existing[0].id)))

        harness.viewController.menuWillShow()
        #expect(!harness.viewController.isUserInteracting)
        let arrivals = StatusFactory.make(count: 3, startingAt: 1_003)
        harness.setStatuses(arrivals + existing)

        #expect(harness.viewController.displayedStatusIDs == (arrivals + existing).map(\.id))
        #expect(try abs(#require(harness.windowMinY(of: .status(existing[0].id))) - touched) < 0.5, "メニューの元になった行が動きました")

        harness.viewController.menuDidHide()

        #expect(try abs(#require(harness.windowMinY(of: .status(existing[0].id))) - touched) < 0.5, "閉じたあとに追従して行が動きました")
    }

    /// メニューを出している間に中身が変わった投稿は、閉じるのを待たずに再描画する。
    @Test func contentChangeIsRedrawnWhileMenuIsShown() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0)
        let id = TimelineViewController.ItemID.status(statuses[1].id)
        let height = try #require(harness.visibleCell(of: id)?.bounds.height)

        harness.viewController.menuWillShow()
        let base = statuses[1]
        statuses[1] = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: "<p>" + String(repeating: "伸びた本文。", count: 60) + "</p>", spoilerText: "", url: nil)
        harness.setStatuses(statuses)
        harness.collectionView.layoutIfNeeded()

        #expect(try #require(harness.visibleCell(of: id)?.bounds.height) > height, "メニューを出している間に再描画していません")
    }

    /// スワイプアクションを閉じる途中の行は、閉じ終えるまで元の縦位置に描画されるため、アニメーション完了後にリストを更新する。
    @Test func entriesAreAppliedAfterSwipeCloses() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let cell = try #require(harness.visibleCell(of: .status(existing[2].id)))

        Self.startSwipeClose(on: cell)
        let arrivals = StatusFactory.make(count: 3, startingAt: 1_003)
        harness.setStatuses(arrivals + existing)
        harness.frames.step()

        #expect(harness.viewController.displayedStatusIDs == existing.map(\.id))

        Self.finishSwipeClose(on: cell)
        harness.frames.step()

        #expect(harness.viewController.displayedStatusIDs == (arrivals + existing).map(\.id))
    }

    /// スワイプアクションが閉じ終えてから次のフレームで保留分を反映するまでに届いた更新も、保留分より新しい更新として扱う。
    @Test func entriesArrivingBeforeSwipeCloseIsNoticedAreNotOverwritten() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let cell = try #require(harness.visibleCell(of: .status(existing[2].id)))

        Self.startSwipeClose(on: cell)
        harness.setStatuses(StatusFactory.make(count: 3, startingAt: 1_003) + existing)
        Self.finishSwipeClose(on: cell)
        let latest = StatusFactory.make(count: 5, startingAt: 1_005) + existing
        harness.setStatuses(latest)
        harness.frames.step()

        #expect(harness.viewController.displayedStatusIDs == latest.map(\.id))
    }

    /// スワイプアクションを閉じる途中に保留した更新に、ユーザー操作以外の変更が混ざっていた場合は、アニメーションさせずに位置を保つ。
    @Test func heldRemovalMixedWithOtherUpdateDoesNotAnimate() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.4)
        let ids = harness.viewController.displayedItemIDs
        let anchor = try #require(harness.viewController.currentAnchor())
        let anchorIndex = try #require(ids.firstIndex(of: anchor.id))
        let streamed = ids[anchorIndex + 3]
        let removed = ids[anchorIndex + 1]
        let below = ids[anchorIndex + 2]
        let swiped = try #require(harness.visibleCell(of: anchor.id))

        Self.startSwipeClose(on: swiped)
        let afterStream = statuses.map(TimelineEntry.status).filter { $0.id != streamed }
        harness.viewController.setEntries(afterStream, cause: .background)
        harness.viewController.setEntries(afterStream.filter { $0.id != removed }, cause: .userAction)
        Self.finishSwipeClose(on: swiped)
        harness.frames.step()

        #expect(harness.viewController.displayedItemIDs == afterStream.filter { $0.id != removed }.map(\.id))
        let cell = try #require(harness.visibleCell(of: below))
        #expect((cell.layer.animationKeys() ?? []).isEmpty, "操作によらない削除と混ざった更新で行が動きました")
    }

    private static let swipeCloseKey = "testSwipeClose"

    /// 行を横にずらした位置から元に戻すアニメーションを開始する。明示的に停止するまで終わらない長さにする。
    private static func startSwipeClose(on cell: UICollectionViewCell) {
        let closing = CABasicAnimation(keyPath: "position.x")
        closing.fromValue = cell.layer.position.x - 70
        closing.toValue = cell.layer.position.x
        closing.duration = 10_000
        cell.layer.add(closing, forKey: swipeCloseKey)
        CATransaction.flush()
    }

    private static func finishSwipeClose(on cell: UICollectionViewCell) {
        cell.layer.removeAnimation(forKey: swipeCloseKey)
        CATransaction.flush()
    }

    /// 本文内のリンクのコンテキストメニューはセルのメニューとは別のコンポーネントが出すため、同様にスクロール追従を止めることを確認する。
    @Test func linkMenuStopsFollowingUntilItHides() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = [Self.statusWithLink(number: 1_000)] + StatusFactory.make(count: 29, startingAt: 999)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let touched = try #require(harness.windowMinY(of: .status(existing[0].id)))
        let cell = try #require(harness.visibleCell(of: .status(existing[0].id)))
        let hitArea = try #require(Self.subviews(of: cell).compactMap { $0 as? LinkHitArea }.first)
        let interaction = try #require(hitArea.interactions.lazy.compactMap { $0 as? UIContextMenuInteraction }.first)
        let delegate = try #require(interaction.delegate)
        let configuration = UIContextMenuConfiguration()

        delegate.contextMenuInteraction?(interaction, willDisplayMenuFor: configuration, animator: nil)
        let arrivals = StatusFactory.make(count: 3, startingAt: 1_003)
        harness.setStatuses(arrivals + existing)

        #expect(harness.viewController.displayedStatusIDs == (arrivals + existing).map(\.id))
        #expect(try abs(#require(harness.windowMinY(of: .status(existing[0].id))) - touched) < 0.5, "メニューの元になった行が動きました")

        delegate.contextMenuInteraction?(interaction, willEndFor: configuration, animator: nil)

        #expect(try abs(#require(harness.windowMinY(of: .status(existing[0].id))) - touched) < 0.5, "閉じたあとに追従して行が動きました")
        #expect(!harness.viewController.isShowingMenu)
    }

    private static func statusWithLink(number: Int) -> Status {
        Status(
            id: String(format: "%018d", number),
            createdAt: Date(timeIntervalSince1970: TimeInterval(number)),
            account: Account(
                id: "1",
                username: "alice",
                acct: "alice",
                displayName: "Alice #\(number)",
                avatar: URL(string: "https://example.social/avatars/alice.png")
            ),
            content: #"<p>見て <a href="https://example.com/a">example.com/a</a></p>"#,
            spoilerText: "",
            url: nil
        )
    }

    private static func subviews(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(subviews(of:))
    }

    /// 一括操作のために投稿を選択している間は新着を反映せずに保留し、選択完了後に一度だけ通知することを確認する。
    /// 新着で行がずれると、選択しようとした行を誤選択してしまうため。
    @Test func selectingPostsHoldsUntilSelectionEnds() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.viewController.onBatchReblog = { _ in }
        harness.viewController.onBatchShare = { _ in }
        var settled = 0
        harness.viewController.onInteractionSettle = { settled += 1 }

        harness.viewController.beginPostSelection(with: .status(existing[0].id))
        #expect(harness.viewController.isUserInteracting)

        #expect(settled == 0)

        harness.viewController.endPostSelection()
        #expect(!harness.viewController.isUserInteracting)
        #expect(settled == 1)
    }

    /// 慣性で動いている途中に投稿の選択を終えたときは、止まってから一度だけ通知することを確認する。
    /// その場で通知すると、溜めていた新着が動いている途中に入るため。
    @Test func endingSelectionDuringMomentumNotifiesAfterScrollStops() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.viewController.onBatchReblog = { _ in }
        harness.viewController.onBatchShare = { _ in }
        var settled = 0
        harness.viewController.onInteractionSettle = { settled += 1 }
        harness.viewController.beginPostSelection(with: .status(existing[0].id))
        let momentum = try SimulatedScroll(.momentum, of: harness.collectionView)

        harness.viewController.endPostSelection()
        #expect(settled == 0)

        momentum.stop()
        harness.viewController.scrollViewDidEndDecelerating(harness.collectionView)
        #expect(settled == 1)
    }

    /// タイムラインに指を置いたまま投稿の選択を終えたときは、その場で通知することを確認する。
    /// 動かさずに指を離すとスクロールが止まったコールバックが来ないので、待つと、溜めていた新着が次にスクロールするまで入らない。
    @Test func endingSelectionWithRestingFingerNotifiesAtOnce() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.viewController.onBatchReblog = { _ in }
        harness.viewController.onBatchShare = { _ in }
        var settled = 0
        harness.viewController.onInteractionSettle = { settled += 1 }
        harness.viewController.beginPostSelection(with: .status(existing[0].id))
        let touch = try SimulatedScroll(.restingFinger, of: harness.collectionView)
        defer { touch.stop() }

        harness.viewController.endPostSelection()

        #expect(settled == 1)
    }
}

/// スクロールビューを、慣性で動いている途中か、指を置いただけで動かしていない途中にする。
/// どちらも始める公開のAPIはなく、UIKitに動かさせると実際の時間で進んで負荷で結果が変わるので、状態を返すプロパティだけを差し替える。
@MainActor
private final class SimulatedScroll {
    enum Phase {
        case momentum
        case restingFinger

        var getter: Selector {
            switch self {
            case .momentum: #selector(getter: UIScrollView.isDecelerating)
            case .restingFinger: #selector(getter: UIScrollView.isTracking)
            }
        }
    }

    private let scrollView: UIScrollView
    private let original: AnyClass

    init(_ phase: Phase, of scrollView: UIScrollView) throws {
        self.scrollView = scrollView
        original = try #require(object_getClass(scrollView))
        let simulated: AnyClass = try #require(objc_allocateClassPair(original, "SimulatedScroll_\(UUID().uuidString)", 0))
        let isOn: @convention(block) (AnyObject) -> Bool = { _ in true }
        #expect(class_addMethod(simulated, phase.getter, imp_implementationWithBlock(isOn), "B@:"))
        objc_registerClassPair(simulated)
        object_setClass(scrollView, simulated)
        #expect(scrollView.isDecelerating == (phase == .momentum))
        #expect(scrollView.isTracking == (phase == .restingFinger))
    }

    func stop() {
        object_setClass(scrollView, original)
    }
}
