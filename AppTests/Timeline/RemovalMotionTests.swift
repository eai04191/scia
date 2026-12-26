import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// 使う人の操作で行が消えるときは閉じる動きで消し、それ以外の更新では動かさずに読んでいる位置を保つことを確かめる。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct RemovalMotionTests {
    /// 画面の1ピクセル未満のずれは許容する。
    private var tolerance: CGFloat { 1 / max(UITraitCollection.current.displayScale, 1) }

    private func isAnimating(_ cell: UICollectionViewCell) -> Bool {
        !(cell.layer.animationKeys() ?? []).isEmpty
    }

    /// 消した行の下の行が、詰める動きで上がってくる。
    @Test(arguments: [0.0, 0.4])
    func removalByUserAnimatesRowsBelow(scrollFraction: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: scrollFraction)
        // 表示領域の上端にかかっている行の、次の行を消す。
        let ids = harness.viewController.displayedItemIDs
        let anchor = try #require(harness.viewController.currentAnchor())
        let anchorIndex = try #require(ids.firstIndex(of: anchor.id))
        let removed = ids[anchorIndex + 1]
        let below = ids[anchorIndex + 2]

        harness.viewController.setEntries(
            statuses.map(TimelineEntry.status).filter { $0.id != removed },
            cause: .userAction
        )

        let cell = try #require(harness.visibleCell(of: below))
        #expect(isAnimating(cell), "消した行の下の行が動いていません")
    }

    /// 操作の結果として入れ替えるときは、行を足すのも動きで見せ、足した行の下の行が下がる動きで動く。検索の確定から最初の結果がそろうまでに使う。
    @Test func transitionAnimatesInsertion() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        let inserted = try #require(statuses.dropFirst().first)
        harness.setStatuses(statuses.filter { $0.id != inserted.id })
        let below = try #require(statuses.dropFirst(2).first)

        harness.viewController.transition(to: statuses.map(TimelineEntry.status), fromTop: false)

        let cell = try #require(harness.visibleCell(of: .status(below.id)))
        #expect(isAnimating(cell), "足した行の下の行が動いていません")
    }

    /// 一番上から見せるよう頼まれたときにスクロールしていたら、残る行を見えている位置から動かして一番上へ戻す。検索の確定で使う。
    /// 一度に一番上へ移すと、残る行も一瞬で別の位置に変わって見えるため。
    /// - Parameter scrolled: 消える先頭の行の、上の端だけが隠れる位置、下の端だけが見える位置、画面の外に出ている位置。
    @Test(arguments: [20.0, 130.0, 3_000.0])
    func transitionFromTopMovesRowsFromWhereTheyAre(scrolled: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.collectionView.contentOffset.y += scrolled
        harness.collectionView.layoutIfNeeded()
        let visibleTop = harness.collectionView.adjustedContentInset.top
        let row = try #require(statuses.dropFirst().map { TimelineViewController.ItemID.status($0.id) }.first { id in
            harness.windowMinY(of: id).map { $0 >= visibleTop } ?? false
        })
        let before = try #require(harness.windowMinY(of: row))

        harness.viewController.transition(to: statuses.dropFirst().map(TimelineEntry.status), fromTop: true)

        let start = try #require(harness.initialWindowMinY(of: row), "見えていた行が画面から消えました")
        #expect(abs(start - before) <= tolerance, "見えていた行が一度に\(start - before)pt動きました")
        harness.frames.runUntilStopped()
        #expect(harness.viewController.isAtTop)
    }

    /// すべての行を閉じるときは、閉じ終えるのを待たずに、行がないときの表示を全面に出す。待つと、行が消えてから出るまで、何も出ない間ができるため。検索の確定で使う。
    @Test func emptyContentAppearsWhileAllRowsClose() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let viewController = harness.viewController
        harness.setStatuses(StatusFactory.make(count: 3, startingAt: 1_000))
        harness.window.layoutIfNeeded()

        viewController.transition(to: [], fromTop: true)
        viewController.setContentState(.loading)
        harness.window.layoutIfNeeded()
        let closingCells = harness.collectionView.subviews.compactMap { $0 as? UICollectionViewCell }.filter { isAnimating($0) }
        #expect(!closingCells.isEmpty, "行が、閉じる動きを付けずに消えました")
        #expect(viewController.contentUnavailableConfiguration != nil, "行を閉じている間に、読み込み中が出ていません")

        viewController.transition(to: StatusFactory.make(count: 2, startingAt: 2_000).map(TimelineEntry.status), fromTop: false)
        harness.window.layoutIfNeeded()
        #expect(viewController.contentUnavailableConfiguration == nil, "次の行が届いたあとも、読み込み中が残っています")
    }

    /// 使う人の操作によらない削除は、動かさずに読んでいる位置を保つ。
    @Test func removalNotByUserDoesNotAnimate() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.4)
        // 表示領域の上端にかかっている行の、次の行を消す。
        let ids = harness.viewController.displayedItemIDs
        let anchor = try #require(harness.viewController.currentAnchor())
        let anchorIndex = try #require(ids.firstIndex(of: anchor.id))
        let removed = ids[anchorIndex + 1]
        let below = ids[anchorIndex + 2]

        harness.viewController.setEntries(statuses.map(TimelineEntry.status).filter { $0.id != removed }, cause: .background)

        let cell = try #require(harness.visibleCell(of: below))
        #expect(!isAnimating(cell), "使う人の操作によらない削除で行が動きました")
    }

    /// 表示領域の上端より上の行が消えるときは、詰めると読んでいる行が上へずれるため、動かさずに位置を保つ。
    @Test func removalAboveVisibleTopKeepsAnchor() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.4)
        let anchor = try #require(harness.viewController.currentAnchor())
        let anchorIndex = try #require(harness.viewController.displayedItemIDs.firstIndex(of: anchor.id))
        let removed = harness.viewController.displayedItemIDs[anchorIndex - 2]
        let before = try #require(harness.windowMinY(of: anchor.id))

        harness.viewController.setEntries(
            statuses.map(TimelineEntry.status).filter { $0.id != removed },
            cause: .userAction
        )

        let after = try #require(harness.windowMinY(of: anchor.id))
        #expect(abs(after - before) <= tolerance, "基準の投稿が\(after - before)pt動きました")
        let cell = try #require(harness.visibleCell(of: anchor.id))
        #expect(!isAnimating(cell), "上端より上の行が消えたときに行が動きました")
    }

    /// 消すのと一緒に、残る行の中身が変わるときは、高さの変化で読んでいる行がずれうるため、動かさずに位置を保つ。
    /// 中身が変わるのは上端が表示領域より上にある行なので、伸びた分は上へ出し、下に残る行は、消えた行の分だけ詰める。
    @Test func removalWithContentChangeKeepsAnchor() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.4)
        let ids = harness.viewController.displayedItemIDs
        let anchor = try #require(harness.viewController.currentAnchor())
        let anchorIndex = try #require(ids.firstIndex(of: anchor.id))
        let removed = ids[anchorIndex + 1]
        let kept = ids[anchorIndex + 2]
        let before = try #require(harness.windowMinY(of: kept))
        let removedHeight = try #require(harness.visibleCell(of: removed)?.bounds.height)

        let entries: [TimelineEntry] = statuses.compactMap { status in
            let entry = TimelineEntry.status(status)
            guard entry.id != removed else { return nil }
            guard entry.id == anchor.id else { return entry }
            return .status(Status(
                id: status.id,
                createdAt: status.createdAt,
                account: status.account,
                content: String(repeating: "上端にかかっている行の本文が伸びる。", count: 10),
                spoilerText: "",
                url: nil
            ))
        }
        harness.viewController.setEntries(entries, cause: .userAction)

        let after = try #require(harness.windowMinY(of: kept))
        #expect(abs(after - (before - removedHeight)) <= tolerance, "下に残る行が、消えた行の分のほかに\(after - (before - removedHeight))pt動きました")
        let cell = try #require(harness.visibleCell(of: kept))
        #expect(!isAnimating(cell), "中身が変わる行があるのに動きました")
    }
}
