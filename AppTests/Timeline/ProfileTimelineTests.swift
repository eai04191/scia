import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// プロフィールを開いて戻る操作と、プロフィールのヘッダーの伸び縮みで、読んでいる位置が動かないことを確かめる。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct ProfileTimelineTests {
    private var tolerance: CGFloat { 1 / max(UITraitCollection.current.displayScale, 1) }

    @Test(arguments: [0.0, 0.4, 1.0])
    func openingAndClosingProfileKeepsAnchorPosition(scrollFraction: CGFloat) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: scrollFraction)
        let anchor = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: anchor.id))
        let navigation = try #require(harness.viewController.navigationController)

        let profile = TimelineViewController(texts: .profile, settings: .isolated(), refresh: { nil }, tuning: harness.tuning, emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        profile.headerView = UIView()
        navigation.pushViewController(profile, animated: false)
        navigation.view.layoutIfNeeded()
        navigation.popViewController(animated: false)
        navigation.view.layoutIfNeeded()

        let after = try #require(harness.windowMinY(of: anchor.id), "戻ったあとに基準の投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "基準の投稿が\(after - before)pt動きました")
    }

    /// ヘッダーを読み終えて下の投稿を読んでいる間に、プロフィールを再読み込みしてヘッダーの高さが変わっても、読んでいる投稿は動かさない。
    @Test func headerGrowingBelowScrollKeepsAnchorPosition() throws {
        let header = UIView()
        let height = header.heightAnchor.constraint(equalToConstant: 300)
        height.isActive = true
        let harness = try TimelineHarness(headerView: header)
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 60, startingAt: 1_000))
        harness.scroll(toFraction: 0.5)
        let anchor = try #require(harness.viewController.currentAnchor())
        let before = try #require(harness.windowMinY(of: anchor.id))

        height.constant = 500
        harness.viewController.headerDidChangeSize()

        let after = try #require(harness.windowMinY(of: anchor.id), "ヘッダーが伸びたあとに基準の投稿が画面外へ出ました")
        #expect(abs(after - before) <= tolerance, "基準の投稿が\(after - before)pt動きました")
    }

    /// ヘッダーを読み終えて、ヘッダーの下端が表示領域の上端にぴったり重なっているときも、ヘッダーが伸び縮みしても読んでいる先頭の投稿を動かさない。
    /// スクロール位置と表示領域の上端の計算に浮動小数点の誤差が出て、ヘッダーの下端がわずかに表示領域に入って見える高さでも確かめる。
    /// 「さらに表示」で動きをつけて伸ばすときも同じく、読み終えたヘッダーは動きで見せない。
    @Test(arguments: [50.0, -50.0], [0.0, 0.3])
    func headerChangingRightAboveTopKeepsFirstStatus(heightChange: CGFloat, duration: TimeInterval) throws {
        let header = UIView()
        let height = header.heightAnchor.constraint(equalToConstant: 300)
        height.isActive = true
        let harness = try TimelineHarness(headerView: header)
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        let first = try #require(statuses.first.map { TimelineEntry.ID.status($0.id) })
        let scale = max(harness.collectionView.traitCollection.displayScale, 1)
        // 誤差が出るかは1ptの中の画素の位置で決まり、高さの整数部分によらなかったので、1pt分の画素を試す。
        for pixels in 0..<Int(scale) {
            height.constant = 300 + CGFloat(pixels) / scale
            harness.viewController.headerDidChangeSize()
            try harness.scroll(to: first, at: .top)
            let before = try #require(harness.windowMinY(of: first))

            height.constant += heightChange
            harness.viewController.headerDidChangeSize(animatingWithDuration: duration)
            harness.collectionView.layoutIfNeeded()

            let after = try #require(harness.windowMinY(of: first), "ヘッダーの高さが\(height.constant - heightChange)ptのとき、先頭の投稿が画面外へ出ました")
            #expect(abs(after - before) <= tolerance, "ヘッダーの高さが\(height.constant - heightChange)ptのとき、先頭の投稿が\(after - before)pt動きました")
        }
    }

    /// ヘッダーが見えている間は、ヘッダーが伸びた分だけ下の投稿が下がる。
    @Test func headerGrowingAtTopPushesStatusesDown() throws {
        let header = UIView()
        let height = header.heightAnchor.constraint(equalToConstant: 300)
        height.isActive = true
        let harness = try TimelineHarness(headerView: header)
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        let first = try #require(statuses.first.map { TimelineEntry.ID.status($0.id) })
        let before = try #require(harness.windowMinY(of: first))

        height.constant = 350
        harness.viewController.headerDidChangeSize()

        let after = try #require(harness.windowMinY(of: first))
        #expect(abs(after - before - 50) <= tolerance, "先頭の投稿が\(after - before)pt動きました")
    }

    /// 「さらに表示」で自己紹介を広げるときは、伸びるのを動きで見せる。ヘッダーの上端が画面の上の外にあっても、ヘッダーは動かさず、伸びた分だけ下の投稿を下げる。
    @Test(arguments: [0.0, 300.0])
    func headerGrowingWithAnimationKeepsHeaderAndPushesStatusesDown(scrolled: CGFloat) throws {
        let header = UIView()
        let height = header.heightAnchor.constraint(equalToConstant: 600)
        height.isActive = true
        let harness = try TimelineHarness(headerView: header)
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 40, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.collectionView.contentOffset.y = -harness.collectionView.adjustedContentInset.top + scrolled
        harness.collectionView.layoutIfNeeded()
        let first = try #require(statuses.first.map { TimelineEntry.ID.status($0.id) })
        let headerBefore = header.convert(header.bounds, to: nil).minY
        let firstBefore = try #require(harness.windowMinY(of: first))

        height.constant = 700
        harness.viewController.headerDidChangeSize(animatingWithDuration: 0.3)
        harness.collectionView.layoutIfNeeded()

        let headerAfter = header.convert(header.bounds, to: nil).minY
        #expect(abs(headerAfter - headerBefore) <= tolerance, "ヘッダーが\(headerAfter - headerBefore)pt動きました")
        let firstAfter = try #require(harness.windowMinY(of: first))
        #expect(abs(firstAfter - firstBefore - 100) <= tolerance, "先頭の投稿が\(firstAfter - firstBefore)pt動きました")
        let attributes = harness.collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0))
        #expect(abs((attributes?.frame.height ?? 0) - height.constant) <= tolerance, "タイムラインのヘッダーの高さが\(attributes?.frame.height ?? 0)ptでした")
    }

    /// ヘッダーが画面の途中にあるときにタブを切り替えると、両方のタイムラインにある投稿を基準に位置を保ってしまい、
    /// 上に足された固定された投稿の分だけヘッダーとタブが押し上げられていた。タブは選択した場所に残し、中身だけを差し替える。
    @Test func switchingTabKeepsHeaderPosition() throws {
        let header = UIView()
        header.heightAnchor.constraint(equalToConstant: 600).isActive = true
        let harness = try TimelineHarness(headerView: header)
        defer { harness.tearDown() }
        let posts = StatusFactory.make(count: 40, startingAt: 1_000)
        let media = Array(posts.prefix(20))
        let pinned = StatusFactory.make(count: 3, startingAt: 2_000)
        harness.viewController.setEntries(media.map(TimelineEntry.status), cause: .background)
        harness.collectionView.layoutIfNeeded()
        // ヘッダーの下端が画面の半分あたりに来るまでスクロールする。
        harness.collectionView.contentOffset.y = -harness.collectionView.adjustedContentInset.top + 300
        harness.collectionView.layoutIfNeeded()
        let before = header.convert(header.bounds, to: nil).minY

        harness.viewController.setEntries(pinned.map(TimelineEntry.pinned) + posts.map(TimelineEntry.status), keepsOffset: true, cause: .background)
        harness.collectionView.layoutIfNeeded()

        let after = header.convert(header.bounds, to: nil).minY
        #expect(abs(after - before) <= tolerance, "ヘッダーが\(after - before)pt動きました")
    }

    /// 固定された投稿の棚はタブの下にあり、「投稿」のタイムラインでだけ出す。タブを切り替えて棚が出たり消えたりしても、ヘッダーとタブは選択した場所に残す。
    @Test(arguments: [200.0, -200.0])
    func pinnedShelfChangingWithTabKeepsHeaderPosition(heightChange: CGFloat) throws {
        let header = UIView()
        let height = header.heightAnchor.constraint(equalToConstant: 600)
        height.isActive = true
        let harness = try TimelineHarness(headerView: header)
        defer { harness.tearDown() }
        let posts = StatusFactory.make(count: 40, startingAt: 1_000)
        harness.viewController.setEntries(posts.map(TimelineEntry.status), cause: .background)
        harness.collectionView.layoutIfNeeded()
        // ヘッダーの下端が画面の半分あたりに来るまでスクロールする。
        harness.collectionView.contentOffset.y = -harness.collectionView.adjustedContentInset.top + 300
        harness.collectionView.layoutIfNeeded()
        let before = header.convert(header.bounds, to: nil).minY

        // プロフィールは、棚を変えてヘッダーの高さを測り直してから、切り替えたタイムラインを入れる。
        height.constant += heightChange
        harness.viewController.headerDidChangeSize()
        let middle = header.convert(header.bounds, to: nil).minY
        #expect(abs(middle - before) <= tolerance, "高さを測り直した時点でヘッダーが\(middle - before)pt動きました")
        harness.viewController.setEntries(Array(posts.prefix(20)).map(TimelineEntry.status), keepsOffset: true, cause: .background)
        harness.collectionView.layoutIfNeeded()

        let after = header.convert(header.bounds, to: nil).minY
        #expect(abs(after - before) <= tolerance, "ヘッダーが\(after - before)pt動きました")
        // タイムラインが持つヘッダーの高さが、測り直した高さになっている。見積もりの高さに戻ったままだと、ヘッダーが画面外と見なされて消える。
        let attributes = harness.collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0))
        #expect(abs((attributes?.frame.height ?? 0) - height.constant) <= tolerance, "タイムラインのヘッダーの高さが\(attributes?.frame.height ?? 0)ptでした")
    }

    /// 一番上からpull to refreshで下げている間に、画像やアカウントが届いてヘッダーの高さが変わっても、オーバースクロールの量を保つ。上端に詰めると、指を離す前にヘッダーが跳ぶ。
    @Test func headerChangingWhilePulledKeepsPull() throws {
        let header = UIView()
        let height = header.heightAnchor.constraint(equalToConstant: 600)
        height.isActive = true
        let harness = try TimelineHarness(headerView: header)
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 40, startingAt: 1_000))
        let top = -harness.collectionView.adjustedContentInset.top
        harness.collectionView.contentOffset.y = top - 80
        harness.collectionView.layoutIfNeeded()

        height.constant = 700
        harness.viewController.headerDidChangeSize()

        let pulled = top - harness.collectionView.contentOffset.y
        #expect(abs(pulled - 80) <= tolerance, "オーバースクロールの量が\(pulled)ptになりました")
    }
}
