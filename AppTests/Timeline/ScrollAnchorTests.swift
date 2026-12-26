import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 先頭に新着を挿入したとき、読んでいる位置の投稿が画面上で動かないことを確かめる。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct ScrollAnchorTests {
    /// 画面の1ピクセル未満のずれは許容する。
    private var tolerance: CGFloat { 1 / max(UITraitCollection.current.displayScale, 1) }

    @Test(arguments: [1, 3, 20, 200], [0.0, 0.4, 1.0])
    func prependKeepsAnchorPosition(insertCount: Int, scrollFraction: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(false, for: TuningCatalog.followsNewArrivalsAtTop)

        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: scrollFraction)
        let anchor = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: anchor.id))

        harness.setStatuses(StatusFactory.make(count: insertCount, startingAt: 1_000 + insertCount) + existing)

        let after = try #require(harness.windowMinY(of: anchor.id), "挿入後に基準の投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "基準の投稿が\(after - before)pt動きました")
    }

    @Test(arguments: [0.0, 0.4, 1.0])
    func appendKeepsAnchorPosition(scrollFraction: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }

        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: scrollFraction)
        let anchor = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: anchor.id))

        harness.setStatuses(existing + StatusFactory.make(count: 40, startingAt: 940))

        let after = try #require(harness.windowMinY(of: anchor.id), "追加後に基準の投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "基準の投稿が\(after - before)pt動きました")
    }

    @Test(arguments: [1, 20])
    func prependAtTopFollowsNewArrivals(insertCount: Int) async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }

        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let inserted = StatusFactory.make(count: insertCount, startingAt: 1_000 + insertCount)

        harness.setStatuses(inserted + existing)
        try await harness.waitUntilScrollingToTopEnds()

        #expect(harness.viewController.isAtTop)
        let newest = try #require(inserted.first)
        #expect(harness.viewController.currentAnchor()?.id == .status(newest.id))
    }

    /// ウィンドウが前面にない間も、最上部では新着に追従する。画面に出ていて流れを眺めていることがあるため。
    /// 見たとは報告しないので、追従した新着は未読に残る。
    @Test func prependAtTopWhileWindowInactiveFollowsWithoutReporting() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        harness.viewController.setWindowInactive(true)
        var reported: [Status.ID] = []
        harness.viewController.onVisibleStatusesChange = { reported += $0 }
        let inserted = StatusFactory.make(count: 3, startingAt: 1_003)

        harness.setStatuses(inserted + existing)
        try await harness.waitUntilScrollingToTopEnds()

        let newest = try #require(inserted.first)
        #expect(harness.viewController.currentAnchor()?.id == .status(newest.id), "前面にない間に新着へ追従しませんでした")
        #expect(!reported.contains(newest.id), "前面にない間に、追従した新着を見たと報告しました")

        // 追従した新着は未読に残るので件数は出すが、画面に並んでいて上には何もないので、最上部にいる間は「↑」を出さない。
        harness.viewController.setUnreadCount(inserted.count)
        #expect(harness.viewController.newArrivalsButtonShown, "未読があるのに新着のボタンを出しませんでした")
        #expect(!harness.viewController.newArrivalsButtonShowsArrow, "最上部にいるのに「↑」を出しました")
        harness.scroll(toFraction: 0.5)
        #expect(harness.viewController.newArrivalsButtonShowsArrow, "最上部を離れたのに「↑」を出しませんでした")
    }

    /// ウィンドウが前面にない間に、新着のボタンを出したまま最上部で新着に追従するときは、件数だけを変え、ボタンを消して出し直さない。
    /// 足した行の高さぶん下から最上部へ戻る間も、行き先は最上部なので「↑」を出さない。
    @Test func followingArrivalsWhileWindowInactiveKeepsNewArrivalsButton() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.insertionMotion = .animated
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        harness.viewController.setWindowInactive(true)
        harness.viewController.setUnreadCount(3)
        let inserted = StatusFactory.make(count: 2, startingAt: 1_002)

        harness.setStatuses(inserted + existing)
        harness.viewController.setUnreadCount(5)

        #expect(harness.viewController.isScrollingToTop)
        while harness.viewController.isScrollingToTop {
            #expect(harness.viewController.newArrivalsButtonShown, "最上部へ戻る途中で新着のボタンを隠しました")
            #expect(!harness.viewController.newArrivalsButtonShowsArrow, "最上部へ戻る途中で「↑」を出しました")
            harness.frames.step()
        }
        #expect(harness.viewController.newArrivalsButtonShown, "最上部へ戻り終えたのに新着のボタンを出していません")
        #expect(!harness.viewController.newArrivalsButtonShowsArrow, "最上部へ戻り終えたのに「↑」を出しました")
    }

    /// 前面にない間に新着へ追従している途中で触れて止めたら、止まった位置が最上部でなければ「↑」を出す。
    @Test func touchingWhileFollowingArrivalsShowsArrowWhenStoppedBelowTop() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.insertionMotion = .animated
        harness.tuning.setValue(1, for: TuningCatalog.insertionScrollDuration)
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        harness.viewController.setWindowInactive(true)
        harness.viewController.setUnreadCount(3)
        harness.setStatuses(StatusFactory.make(count: 5, startingAt: 1_005) + existing)
        harness.viewController.setUnreadCount(8)
        harness.frames.advance(by: 0.05)

        let interruption = harness.viewController.springScrollInterruption
        interruption.touchesBegan([], with: UIEvent())
        interruption.touchesEnded([], with: UIEvent())

        #expect(!harness.viewController.isAtTop, "止める前に最上部へ着きました")
        #expect(harness.viewController.newArrivalsButtonShown)
        #expect(harness.viewController.newArrivalsButtonShowsArrow, "最上部の手前で止まったのに「↑」を出していません")
    }

    /// 新着のボタンなど、使う人の操作で最上部へ戻る間は、新着のボタンを隠す。
    @Test func scrollingToNewestHidesNewArrivalsButton() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: 0.5)
        harness.viewController.setUnreadCount(3)
        #expect(harness.viewController.newArrivalsButtonShown)

        harness.viewController.scrollToNewest()

        #expect(harness.viewController.isScrollingToTop)
        #expect(!harness.viewController.newArrivalsButtonShown, "最上部へ戻る間も新着のボタンを出しています")
    }

    /// 最上部で新着に追従するとき、アニメーションで挿入しても、終わった時点で最上部に新着が並んでいる。
    @Test(arguments: [true, false])
    func prependAtTopWithAnimationEndsAtTop(animates: Bool) async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.insertionMotion = animates ? .animated : .instant
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let inserted = StatusFactory.make(count: 3, startingAt: 1_003)

        harness.setStatuses(inserted + existing)
        try await harness.waitUntilScrollingToTopEnds()

        #expect(harness.viewController.isAtTop, "最上部から外れました: contentOffset.y=\(harness.collectionView.contentOffset.y)")
        #expect(harness.viewController.currentAnchor()?.id == .status(inserted[0].id))
    }

    /// アニメーションで挿入するときは、行を足した瞬間はいままで最上部にあった投稿を同じ位置に残し、そこから最上部へ動く。
    /// 行が先に動いてからタイムラインが戻る2段の動きにしない。
    @Test(arguments: [1, 20])
    func animatedPrependAtTopStartsFromPreviousTopAndMovesUp(insertCount: Int) async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.insertionMotion = .animated
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let previousTop = try #require(existing.first)
        let before = try #require(harness.windowMinY(of: .status(previousTop.id)))
        let inserted = StatusFactory.make(count: insertCount, startingAt: 1_000 + insertCount)

        harness.setStatuses(inserted + existing)

        let start = try #require(harness.windowMinY(of: .status(previousTop.id)), "挿入した直後に、それまで最上部にあった投稿が画面外へ出ました")
        #expect(abs(start - before) <= tolerance, "挿入した直後に、それまで最上部にあった投稿が\(start - before)pt動きました")
        #expect(harness.viewController.isScrollingToTop)
        // 上のセルが見積もりから実寸に変わると、スクロール位置は補正で戻ることがあるが、画面上の中身は動かない。
        // 見えている間の、それまで最上部にあった投稿の画面上の位置で、最上部へ向かって下がり続けることを確かめる。
        var previousY = start
        while harness.viewController.isScrollingToTop {
            harness.frames.step()
            guard let y = harness.windowMinY(of: .status(previousTop.id)) else { break }
            #expect(y >= previousY - tolerance, "最上部へ向かう途中で上へ戻りました: \(previousY) → \(y)")
            previousY = y
        }
        try await harness.waitUntilScrollingToTopEnds()

        #expect(harness.viewController.isAtTop, "最上部から外れました: contentOffset.y=\(harness.collectionView.contentOffset.y)")
        #expect(harness.viewController.currentAnchor()?.id == .status(inserted[0].id))
    }

    /// 最上部へ動かしている途中で指が触れたら、そこで止まり、それ以上は動かさない。
    @Test func touchWhileScrollingToNewestStops() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(1, for: TuningCatalog.scrollToTopDuration)
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: 0.4)
        let start = harness.collectionView.contentOffset.y

        harness.viewController.scrollToNewest()
        harness.frames.advance(by: 0.2)
        harness.viewController.scrollViewWillBeginDragging(harness.collectionView)
        let stopped = harness.collectionView.contentOffset.y
        harness.frames.advance(by: 0.3)

        #expect(stopped < start, "触れる前に動いていません")
        #expect(!harness.viewController.isScrollingToTop)
        #expect(harness.collectionView.contentOffset.y == stopped, "触れたあとも動きました")
        #expect(!harness.viewController.isAtTop)
    }

    /// 最上部や投稿へ動かしている途中に触れて止めた指は、離すまでタイムラインが受け持つ。認識したままでいないと、
    /// タッチが中身に渡り、止めたつもりの指で下の投稿や画像が開く。
    @Test(arguments: [true, false])
    func touchStoppingSpringScrollIsHeldUntilLifted(towardTop: Bool) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(1, for: TuningCatalog.scrollToTopDuration)
        harness.tuning.setValue(1, for: TuningCatalog.scrollToStatusDuration)
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.4)
        if towardTop {
            harness.viewController.scrollToNewest()
        } else {
            _ = harness.viewController.scrollToStatus(statuses[55].id)
        }
        harness.frames.advance(by: 0.2)
        let interruption = harness.viewController.springScrollInterruption
        #expect(interruption.isEnabled, "動いている間に、触れて止めるジェスチャーが有効になっていません")

        interruption.touchesBegan([], with: UIEvent())
        let stopped = harness.collectionView.contentOffset.y
        harness.frames.advance(by: 0.3)

        #expect(harness.collectionView.contentOffset.y == stopped, "触れたあとも動きました")
        #expect(interruption.isEnabled && interruption.state == .began, "止めた指を、離す前に手放しました")

        interruption.touchesEnded([], with: UIEvent())
        #expect(!interruption.isEnabled, "止まったあとも、触れて止めるジェスチャーが有効なままです")
    }

    /// 最上部へ戻る途中で触れて止め、ドラッグせずに離したら、離したときに操作が終わったと知らせる。
    /// スクロールが止まったときのコールバックは呼ばれないので、こちらから伝えないと、操作の終わりを待って溜めた新着が、次に指でスクロールするまで入らない。
    @Test func liftingAfterStoppingSpringScrollReportsSettled() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(1, for: TuningCatalog.scrollToTopDuration)
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: 0.4)
        harness.viewController.scrollToNewest()
        harness.frames.advance(by: 0.2)
        var settled = 0
        harness.viewController.onInteractionSettle = { settled += 1 }
        let interruption = harness.viewController.springScrollInterruption

        interruption.touchesBegan([], with: UIEvent())
        #expect(settled == 0, "止めた指を離す前に、操作が終わったと知らせました")

        interruption.touchesEnded([], with: UIEvent())
        #expect(settled == 1, "止めた指を離しても、操作が終わったと知らせません")
    }

    /// 最上部より下で読んでいるときは、アニメーションの設定によらず、読んでいる位置を保つ。
    @Test func prependBelowTopKeepsAnchorEvenWhenAnimationIsOn() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.insertionMotion = .animated
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0.4)
        let anchor = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: anchor.id))

        harness.setStatuses(StatusFactory.make(count: 3, startingAt: 1_003) + existing)

        let after = try #require(harness.windowMinY(of: anchor.id))
        #expect(abs(after - before) <= tolerance, "基準の投稿が\(after - before)pt動きました")
    }

    /// 添付ファイルのビューアや全画面のアプリ内のSafariで覆っている間は、最上部にいても新着に追従せず、それまで最上部にあった行の位置を保つ。
    /// 覆っている間は新着を見たと報告しないため、追従すると見ていない新着の分だけ読んでいた行が下へ流れ、ビューアを閉じる先の写真もずれる。
    @Test(arguments: [false, true], [InsertionMotion.animated, .instant])
    func prependAtTopWhileCoveredKeepsPreviousTop(byViewer: Bool, motion: InsertionMotion) async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.insertionMotion = motion
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let previousTop = try #require(existing.first)
        if byViewer {
            let attachment = MediaAttachment(id: "1", type: .image, url: URL(string: "https://x.example/1.png"), previewUrl: nil)
            let drag = DragToDismiss(distanceThreshold: 0.12, velocityThreshold: 0.8, smallestScale: 0.6, fadeDistance: 0.5, restoreDuration: 0.35)
            let timing = MediaViewerController.Timing(openDuration: 0.1, closeDuration: 0.1, dragCloseBounce: 0, drawsUnderBars: true, openHandoffEnd: 0.3, openBarOverlapFadeStart: 0.7, handoffStart: 0.7, barOverlapFadeEnd: 0.3, savedChipDuration: 1.5, videoControlsHideDelay: 3, videoSkipEffectDuration: 0.3, doubleTapZoomDuration: 0.2)
            try await harness.viewController.presentForTesting(MediaViewerController(attachments: [attachment], startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, settings: AppDependencies.settings, sourceTile: { _ in nil }))
        } else {
            harness.viewController.setCoveredByInAppBrowser(true)
        }
        let before = try #require(harness.windowMinY(of: .status(previousTop.id)))

        harness.setStatuses(StatusFactory.make(count: 3, startingAt: 1_003) + existing)

        #expect(!harness.viewController.isScrollingToTop, "覆っている間に最上部へ動かし始めました")
        let after = try #require(harness.windowMinY(of: .status(previousTop.id)), "それまで最上部にあった投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "それまで最上部にあった投稿が\(after - before)pt動きました")
    }

    /// 表示領域の上端にかかっている行が消え、別の行が先頭に入っても（まとめた通知が新着で一番上へ移るときなど）、
    /// 消えた行のすぐ下の行の位置を保つ。消えた行を基準にすると、基準がなくなって読んでいる行が流れる。
    @Test(arguments: [0.4, 1.0])
    func removingTopEdgeRowKeepsTheRowBelow(scrollFraction: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(false, for: TuningCatalog.followsNewArrivalsAtTop)
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: scrollFraction)
        let edge = try #require(harness.viewController.currentAnchor())
        let edgeIndex = try #require(existing.firstIndex { TimelineViewController.ItemID.status($0.id) == edge.id })
        let below = TimelineViewController.ItemID.status(existing[edgeIndex + 1].id)
        let before = try #require(harness.windowMinY(of: below))

        var moved = existing
        moved.remove(at: edgeIndex)
        harness.setStatuses(StatusFactory.make(count: 1, startingAt: 1_001) + moved)

        let after = try #require(harness.windowMinY(of: below), "消えた行の下の行が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "消えた行の下の行が\(after - before)pt動きました")
    }

    @Test func visibleStatusesAreReportedAfterInsertion() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(false, for: TuningCatalog.followsNewArrivalsAtTop)
        var reported: [Status.ID] = []
        harness.viewController.onVisibleStatusesChange = { reported = $0 }

        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: 0)
        let visibleBefore = reported
        harness.setStatuses(StatusFactory.make(count: 5, startingAt: 1_005) + existing)

        #expect(!visibleBefore.isEmpty)
        #expect(Set(reported) == Set(visibleBefore), "位置を保った挿入で、見えている投稿が変わりました")
    }

    /// 投稿欄のキーボードで下端を覆ったり外したりしても、読んでいる位置は動かない。
    /// タイムラインの末尾までスクロールしているときは、下端を覆うものがなくなると末尾が下端に合わせて下がるため、ここでは確かめない。
    @Test(arguments: [0.0, 0.4])
    func coveringBottomKeepsAnchorPosition(scrollFraction: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: scrollFraction)
        let anchor = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: anchor.id))

        harness.coverBottom(400)
        let covered = try #require(harness.windowMinY(of: anchor.id))
        harness.coverBottom(0)
        let uncovered = try #require(harness.windowMinY(of: anchor.id))

        #expect(abs(covered - before) <= tolerance, "覆ったときに基準の投稿が\(covered - before)pt動きました")
        #expect(abs(uncovered - before) <= tolerance, "外したときに基準の投稿が\(uncovered - before)pt動きました")
    }

    /// 画面を読み込む前に覆う高さを渡しても、画面は読み込まない。読み込むと、投稿ボタンなどを付ける設定より先に画面ができてしまう。
    /// 渡した高さは、画面を読み込んだあとに反映する。
    @Test func coveringBeforeViewLoadsDoesNotLoadView() throws {
        let viewController = TimelineViewController(settings: .isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline)
        let navigation = ContentNavigationController(rootViewController: viewController)

        navigation.coveredBottomHeight = 400

        #expect(!navigation.isViewLoaded)
        #expect(!viewController.isViewLoaded)
    }

    /// キーボードの裏に隠れた投稿は、表示中として報告しない。通知を見ていないのに既読にしないため。
    @Test func coveredStatusesAreNotReportedAsVisible() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var reported: [Status.ID] = []
        harness.viewController.onVisibleStatusesChange = { reported = $0 }
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: 0)
        harness.viewController.reportVisibleItems()
        let uncovered = reported

        harness.coverBottom(500)

        #expect(!reported.isEmpty)
        #expect(reported.count < uncovered.count, "覆われた投稿も表示中として報告しました")
    }

    /// 返信先のラベルから、タイムラインにある返信先の投稿を、入力欄のすぐ上に出す。
    @Test func scrollingToStatusShowsItAboveCoveredBottom() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0)
        harness.coverBottom(400)
        let target = statuses[30]

        #expect(harness.viewController.scrollToStatus(target.id, animated: false))

        let cell = try #require(harness.visibleCell(of: .status(target.id)), "返信先の投稿が表示されていません")
        let frame = cell.convert(cell.bounds, to: harness.collectionView)
        let visibleBottom = harness.collectionView.bounds.maxY - harness.collectionView.adjustedContentInset.bottom
        #expect(abs(frame.maxY - visibleBottom) <= 1, "返信先の投稿の下端が、覆われていない領域の下端から\(frame.maxY - visibleBottom)pt離れています")
    }

    /// 最上部へ動かしている途中で返信先のラベルを選択したら、返信先で止まり、最上部へ動かし直さない。
    @Test func scrollingToStatusCancelsScrollingToNewest() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.4)
        let target = statuses[30]

        harness.viewController.scrollToNewest()
        harness.frames.advance(by: 0.05)
        #expect(harness.viewController.scrollToStatus(target.id))
        harness.frames.runUntilStopped()

        #expect(!harness.viewController.isAtTop, "返信先へ動いたあとで最上部へ戻りました")
        #expect(harness.visibleCell(of: .status(target.id)) != nil, "返信先の投稿が表示されていません")
    }

    /// 返信先へ動く途中で画面が固まってコマが飛んでも、返信先で止まる。まだ描いていない投稿は見積もりの高さで並ぶため、
    /// 動き始めに決めた位置へ一気に進んだままにすると、実寸の投稿が並んだあとで返信先が画面の外に残る。
    @Test(arguments: [UICollectionView.ScrollPosition.bottom, .centeredVertically])
    func scrollingToStatusLandsOnTargetAfterSkippedFrames(position: UICollectionView.ScrollPosition) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0)
        harness.coverBottom(400)
        let target = statuses[30]

        #expect(harness.viewController.scrollToStatus(target.id, at: position))
        harness.frames.step(1)
        harness.frames.runUntilStopped()

        let cell = try #require(harness.visibleCell(of: .status(target.id)), "返信先の投稿が表示されていません")
        let frame = cell.convert(cell.bounds, to: harness.collectionView)
        let inset = harness.collectionView.adjustedContentInset
        let visibleTop = harness.collectionView.bounds.minY + inset.top
        let visibleBottom = harness.collectionView.bounds.maxY - inset.bottom
        let expected = position == .bottom ? visibleBottom : (visibleTop + visibleBottom) / 2
        let actual = position == .bottom ? frame.maxY : frame.midY
        #expect(abs(actual - expected) <= 1, "返信先の投稿が、止まるはずの位置から\(actual - expected)pt離れています")
    }

    /// 同じ投稿が、元の投稿とブーストの2か所に並んでいても、返信を選んだ方へ移る。
    @Test(arguments: [false, true])
    func scrollingToStatusPrefersChosenItemOverSameStatusElsewhere(choosesBoost: Bool) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        let original = statuses[40]
        let boost = Status(id: "000000000000005000", createdAt: original.createdAt, account: original.account, content: "", spoilerText: "", url: nil, reblog: original)
        statuses.insert(boost, at: 10)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0)
        harness.coverBottom(400)
        let chosen = choosesBoost ? boost : original

        #expect(harness.viewController.scrollToStatus(chosen.id, animated: false))

        let cell = try #require(harness.visibleCell(of: .status(chosen.id)), "選んだ方の投稿が表示されていません")
        let frame = cell.convert(cell.bounds, to: harness.collectionView)
        let visibleBottom = harness.collectionView.bounds.maxY - harness.collectionView.adjustedContentInset.bottom
        #expect(abs(frame.maxY - visibleBottom) <= 1, "選んだ方ではない投稿へ移りました")
    }

    /// ブーストから返信を選んでも、そのブーストがタイムラインになければ、元の投稿へ移る。
    @Test func scrollingToStatusFallsBackToDisplayedStatus() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0)
        let original = statuses[30]

        #expect(harness.viewController.scrollToStatus("000000000000005000", displayedID: original.id, animated: false))
        #expect(harness.visibleCell(of: .status(original.id)) != nil, "元の投稿が表示されていません")
    }

    @Test func scrollingToMissingStatusDoesNothing() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: 0)
        let offset = harness.collectionView.contentOffset

        #expect(!harness.viewController.scrollToStatus("1", animated: false))
        #expect(harness.collectionView.contentOffset == offset)
    }

    /// 保つ行に指定した行が同じ更新で消えるときは、残る行のうち一番上に見えている行の位置を保つ。最上部にいても追従しない。
    @Test(arguments: [0.0, 0.4])
    func removingKeptRowKeepsNextVisibleRow(scrollFraction: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let existing = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(existing)
        harness.scroll(toFraction: scrollFraction)
        let anchor = try #require(harness.viewController.currentAnchor())
        let index = try #require(existing.firstIndex { TimelineEntry.ID.status($0.id) == anchor.id })
        let next = TimelineEntry.ID.status(existing[index + 1].id)
        let before = try #require(harness.windowMinY(of: next))

        var remaining = existing
        remaining.remove(at: index)
        let inserted = StatusFactory.make(count: 3, startingAt: 1_003)
        harness.viewController.setEntries((inserted + remaining).map(TimelineEntry.status), keeping: anchor.id, cause: .background)

        let after = try #require(harness.windowMinY(of: next), "消えた行の次の行が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "消えた行の次の行が\(after - before)pt動きました")
    }

    /// 切れていた間の投稿、ギャップ、切れる前の投稿の順に並べる。
    private func entriesWithGap(loadedInGap: [Status] = [], remainingGap: Bool = true) -> (entries: [TimelineEntry], gap: TimelineGap, above: Status, below: Status) {
        let newer = StatusFactory.make(count: 20, startingAt: 2_000)
        let older = StatusFactory.make(count: 60, startingAt: 1_000)
        // StatusFactoryのIDは数字の文字列なので、両端の投稿のIDでギャップを作れる。
        let gap = TimelineGap(newerID: newer[newer.count - 1].id, olderID: older[0].id)
        let gapEntries: [TimelineEntry] = remainingGap ? [.gap(gap)] : []
        let entries = newer.map(TimelineEntry.status) + gapEntries + loadedInGap.map(TimelineEntry.status) + older.map(TimelineEntry.status)
        return (entries, gap, newer[newer.count - 1], older[0])
    }

    /// 下から遡ってギャップを古い側から読むと、ギャップのすぐ下の投稿が画面上で動かない。
    @Test(arguments: [3, 40])
    func loadingGapFromOlderKeepsStatusBelowGap(loadedCount: Int) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let (entries, gap, _, below) = entriesWithGap()
        harness.viewController.setEntries(entries, cause: .background)
        try harness.scroll(to: .gap(gap.id), at: .top)
        let before = try #require(harness.windowMinY(of: .status(below.id)))

        let loaded = StatusFactory.make(count: loadedCount, startingAt: 1_500)
        harness.viewController.setEntries(entriesWithGap(loadedInGap: loaded).entries, keeping: .status(below.id), cause: .background)

        let after = try #require(harness.windowMinY(of: .status(below.id)), "読み込み後にギャップの下の投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "ギャップの下の投稿が\(after - before)pt動きました")
    }

    /// ギャップを古い側から読み始めたあと、応答が届くまでにギャップを越えて上へ読み進めても、読んでいる投稿が画面上で動かない。
    @Test(arguments: [3, 40])
    func gapResponseAfterCrossingKeepsVisibleRow(loadedCount: Int) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let (entries, gap, above, below) = entriesWithGap()
        harness.viewController.setEntries(entries, cause: .background)
        try harness.scroll(to: .gap(gap.id), at: .top)
        let loadingAnchor = TimelineEntry.ID.status(below.id)
        try harness.scroll(to: .status(above.id), at: .bottom)
        let reading = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: reading.id))
        let offsetBefore = harness.collectionView.contentOffset.y

        let loaded = StatusFactory.make(count: loadedCount, startingAt: 1_500)
        harness.viewController.setEntries(
            entriesWithGap(loadedInGap: loaded).entries,
            keeping: loadingAnchor,
            cause: .background
        )

        let after = harness.windowMinY(of: reading.id)
        #expect(after.map { abs($0 - before) <= tolerance } == true, "読み込み待ちの間にギャップを越えたあと、読んでいる行が動きました: offset=\(offsetBefore)→\(harness.collectionView.contentOffset.y), rowY=\(before)→\(String(describing: after))")
    }

    /// 上から読み進めてギャップを新しい側から読むと、ギャップのすぐ上の投稿が画面上で動かない。
    @Test(arguments: [3, 40])
    func loadingGapFromNewerKeepsStatusAboveGap(loadedCount: Int) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let (entries, gap, above, _) = entriesWithGap()
        harness.viewController.setEntries(entries, cause: .background)
        try harness.scroll(to: .gap(gap.id), at: .bottom)
        let before = try #require(harness.windowMinY(of: .status(above.id)))

        let loaded = StatusFactory.make(count: loadedCount, startingAt: 1_500)
        harness.viewController.setEntries(entriesWithGap(loadedInGap: loaded, remainingGap: false).entries, keeping: .status(above.id), cause: .background)

        let after = try #require(harness.windowMinY(of: .status(above.id)), "読み込み後にギャップの上の投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "ギャップの上の投稿が\(after - before)pt動きました")
    }

    /// 指で動かしていないときは、画面上の位置で向きを決める。上の方で近づいたギャップは、下の投稿に続く古い側から読ませる。
    /// 指で動かしたときの向きはパンの速度から取るため、ここでは確かめられず、シミュレーターで確かめる。
    @Test func gapApproachingInUpperHalfLoadsFromOlder() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var approached: [(String, TimelineStore.GapDirection)] = []
        harness.viewController.onGapApproach = { approached.append(($0, $1)) }
        let (entries, gap, _, _) = entriesWithGap()
        harness.viewController.setEntries(entries, cause: .background)
        harness.scroll(toFraction: 1)
        approached.removeAll()
        #expect(approached.isEmpty)

        try harness.scroll(to: .gap(gap.id), at: .top)

        #expect(approached.last?.0 == gap.id)
        #expect(approached.last?.1 == .fromOlder)
    }

    /// 下の方で近づいたギャップは、上の投稿に続く新しい側から読ませる。遠いうちはコールバックを呼ばない。
    @Test func gapApproachingInLowerHalfLoadsFromNewer() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.tuning.setValue(0, for: TuningCatalog.gapAutoLoadDistance)
        var approached: [(String, TimelineStore.GapDirection)] = []
        harness.viewController.onGapApproach = { approached.append(($0, $1)) }
        let newer = StatusFactory.make(count: 40, startingAt: 2_000)
        let older = StatusFactory.make(count: 60, startingAt: 1_000)
        let gap = TimelineGap(newerID: newer[newer.count - 1].id, olderID: older[0].id)
        harness.viewController.setEntries(newer.map(TimelineEntry.status) + [.gap(gap)] + older.map(TimelineEntry.status), cause: .background)
        #expect(approached.isEmpty, "まだ遠いギャップを知らせました")

        try harness.scroll(to: .gap(gap.id), at: .bottom)

        #expect(approached.last?.0 == gap.id)
        #expect(approached.last?.1 == .fromNewer)
    }

    /// 既読位置から読み始めるとき、その投稿が上端に来て、それより新しい投稿を見たとは報告しない。
    /// 下に1画面分の投稿がない位置は上端まで動かせないため対象にしない。既読位置より古いページも読むので、そうなるのはタイムラインの終端だけ。
    @Test(arguments: [0, 20, 45])
    func placingAtTopShowsItemAtVisibleTopWithoutReportingNewer(index: Int) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var reported: [[Status.ID]] = []
        harness.viewController.onVisibleStatusesChange = { reported.append($0) }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        let marker = statuses[index]

        harness.viewController.setEntries(statuses.map(TimelineEntry.status), placingAtTop: .status(marker.id), cause: .background)

        let newer = Set(statuses[..<index].map(\.id))
        #expect(reported.allSatisfy { newer.isDisjoint(with: $0) }, "既読位置より新しい投稿を見たと報告しました")
        let visibleTop = harness.collectionView.adjustedContentInset.top
        let markerY = try #require(harness.windowMinY(of: .status(marker.id)))
        #expect(abs(markerY - visibleTop) <= tolerance, "既読位置の投稿が上端にありません: \(markerY)")
    }

    /// 新着ボタンで最上部へ戻ると、上のセルの高さが見積もりから実寸へ変わっても、最上部まで届く。
    @Test func scrollingToNewestReachesTop() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 200, startingAt: 1_000))
        harness.scroll(toFraction: 1)

        harness.viewController.scrollToNewest()
        try await harness.waitUntilScrollingToTopEnds()

        #expect(harness.viewController.isAtTop, "最上部に届きませんでした: contentOffset.y=\(harness.collectionView.contentOffset.y)")
    }

    @Test func changingParagraphSpacingKeepsAnchorPosition() async throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000).map { status in
            Status(
                id: status.id,
                createdAt: status.createdAt,
                account: status.account,
                content: "<p>一段落目</p><p>二段落目</p><p>三段落目</p>",
                spoilerText: "",
                url: nil
            )
        }
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.4)
        let anchor = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: anchor.id))
        let heightBefore = harness.collectionView.contentSize.height

        harness.settings.setValue(24, for: AppearanceCatalog.paragraphSpacing)
        try await waitUntil { harness.collectionView.contentSize.height != heightBefore }

        #expect(harness.collectionView.contentSize.height > heightBefore, "段落間隔の変更が反映されていません")
        let after = try #require(harness.windowMinY(of: anchor.id), "再描画後に基準の投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "基準の投稿が\(after - before)pt動きました")
    }

    private func spoilerStatuses(count: Int) -> [Status] {
        StatusFactory.make(count: count, startingAt: 1_000).map {
            Status(id: $0.id, createdAt: $0.createdAt, account: $0.account, content: $0.content, spoilerText: "ネタバレ", url: nil)
        }
    }

    /// 注意書きの本文を開閉しても、選択した行の上端は画面上で動かない。表示領域の上端にかかって一部が隠れた行でも同じ。
    @Test(arguments: [0.0, -40.0])
    func togglingSpoilerKeepsRowTop(offsetFromVisibleTop: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = spoilerStatuses(count: 60)
        harness.setStatuses(statuses)
        let target = statuses[20]
        try harness.scroll(to: .status(target.id), at: .top)
        harness.collectionView.contentOffset.y -= offsetFromVisibleTop
        harness.collectionView.layoutIfNeeded()
        let before = try #require(harness.windowMinY(of: .status(target.id)))
        let heightBefore = try #require(harness.visibleCell(of: .status(target.id))).bounds.height

        harness.viewController.toggleSpoiler(of: target)
        let opened = try #require(harness.windowMinY(of: .status(target.id)))
        let heightOpened = try #require(harness.visibleCell(of: .status(target.id))).bounds.height
        harness.viewController.toggleSpoiler(of: target)
        let closed = try #require(harness.windowMinY(of: .status(target.id)))

        #expect(heightOpened > heightBefore)
        #expect(abs(opened - before) <= tolerance, "開いたときに\(opened - before)pt動きました")
        #expect(abs(closed - before) <= tolerance, "閉じたときに\(closed - before)pt動きました")
    }

    /// 画面の中ほどの行を開いても、その上の行は動かない。
    @Test func togglingSpoilerInMiddleKeepsRowsAbove() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = spoilerStatuses(count: 60)
        harness.setStatuses(statuses)
        try harness.scroll(to: .status(statuses[20].id), at: .top)
        let above = statuses[20], target = statuses[22]
        let aboveBefore = try #require(harness.windowMinY(of: .status(above.id)))
        let targetBefore = try #require(harness.windowMinY(of: .status(target.id)))

        harness.viewController.toggleSpoiler(of: target)

        #expect(abs(try #require(harness.windowMinY(of: .status(above.id))) - aboveBefore) <= tolerance)
        #expect(abs(try #require(harness.windowMinY(of: .status(target.id))) - targetBefore) <= tolerance)
    }

    /// 同じ投稿のブーストが上に並んでいても、選択した行は動かない。上の行も一緒に伸びるため、表示領域の上端の行を基準にするとずれる。
    @Test func togglingSpoilerKeepsTappedRowWhenSameStatusIsAbove() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var statuses = spoilerStatuses(count: 60)
        let original = statuses[22]
        let booster = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: original.account.avatar)
        let boost = Status(id: String(format: "%018d", 5_000), createdAt: original.createdAt, account: booster, content: "", spoilerText: "", url: nil, reblog: original)
        statuses.insert(boost, at: 20)
        harness.setStatuses(statuses)
        try harness.scroll(to: .status(boost.id), at: .top)
        let before = try #require(harness.windowMinY(of: .status(original.id)))

        harness.viewController.toggleSpoiler(of: original, keeping: .status(original.id))

        let after = try #require(harness.windowMinY(of: .status(original.id)), "開いたあとにタップした行が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "タップした行が\(after - before)pt動きました")
    }
}
