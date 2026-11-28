import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// スレッドを開くとき、選択した投稿をタイムラインで見えていた画面上の位置に置き、会話を読んで前後に並べても、その位置から動かさないことを確かめる。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct ThreadOpeningTests {
    /// 画面の1ピクセル未満のずれは許容する。
    private var tolerance: CGFloat { 1 / max(UITraitCollection.current.displayScale, 1) }

    private let focus = StatusFactory.make(count: 1, startingAt: 1_000)[0]
    private var focusID: TimelineViewController.ItemID { .status(focus.id) }

    /// `windowY`で選択した投稿を開いたスレッド。選択した投稿だけを並べ、画面に出す。
    private func openThread(atWindowY windowY: CGFloat) throws -> TimelineHarness {
        try TimelineHarness { [focus] viewController in
            viewController.threadFocusID = focus.id
            viewController.setEntries([.status(focus)], cause: .background)
            viewController.placeOnAppearing(.status(focus.id), atWindowY: windowY)
        }
    }

    /// 会話を読んだときの並び。祖先は古い順に上へ、返信は下へ並べる。
    private func loadContext(into harness: TimelineHarness, ancestorCount: Int) {
        let ancestors = StatusFactory.make(count: ancestorCount, startingAt: 900).reversed()
        let replies = StatusFactory.make(count: 5, startingAt: 1_100).reversed()
        harness.viewController.setEntries((ancestors + [focus] + replies).map(TimelineEntry.status), keeping: focusID, cause: .background)
        harness.viewController.releaseOpeningInset()
        harness.collectionView.layoutIfNeeded()
    }

    /// 祖先が選択した位置より上に収まらないときは、選択した投稿は動かない。
    /// 選択した行の上端がバーの下に隠れていたとき（`windowY`が小さいとき）も、同じだけ隠れた位置に置く。
    @Test(arguments: [500.0, 300.0, 60.0])
    func focusStaysWhenAncestorsFillAbove(windowY: CGFloat) throws {
        let harness = try openThread(atWindowY: windowY)
        defer { harness.tearDown() }
        let opened = try #require(harness.windowMinY(of: focusID))
        #expect(abs(opened - windowY) <= tolerance, "開いた時点でタップした投稿が\(opened - windowY)pt動きました")

        loadContext(into: harness, ancestorCount: 30)

        let loaded = try #require(harness.windowMinY(of: focusID), "読んだあとにタップした投稿が画面外へ出ました")
        #expect(abs(loaded - windowY) <= tolerance, "読んだあとにタップした投稿が\(loaded - windowY)pt動きました")
    }

    /// ブーストの行から開いたときは、ブーストした人の行を除いた投稿の中身の上端を、スレッドの選択した投稿の上端に合わせる。
    /// スレッドの選択した投稿にはブーストした人の行がないため、行の上端で合わせると、中身が1行分ずれて重なって見える。
    @Test func boostRowAlignsPostContentNotRowTop() throws {
        let list = try TimelineHarness()
        defer { list.tearDown() }
        let booster = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: focus.account.avatar)
        let boost = Status(id: "2000", createdAt: focus.createdAt, account: booster, content: "", spoilerText: "", url: nil, reblog: focus)
        list.setStatuses([boost] + StatusFactory.make(count: 10, startingAt: 800))
        let boostID = TimelineViewController.ItemID.status(boost.id)
        let rowTop = try #require(list.windowMinY(of: boostID))
        let content = list.viewController.rowFrame(of: boostID)
        #expect(content.minY > rowTop + 1, "ブーストした人の行を除いていません")

        let harness = try openThread(atWindowY: content.minY)
        defer { harness.tearDown() }

        let opened = try #require(harness.windowMinY(of: focusID))
        #expect(abs(opened - content.minY) <= tolerance, "タップした投稿の中身が\(opened - content.minY)ptずれました")
    }

    /// 祖先が選択した位置より上に足りないときは、最上部まで動かして祖先を上端に置き、上の空きを詰める。
    @Test func closesGapAboveAncestors() async throws {
        let harness = try openThread(atWindowY: 500)
        defer { harness.tearDown() }

        loadContext(into: harness, ancestorCount: 1)
        try await harness.waitUntilScrollingToTopEnds()

        let inset = harness.collectionView.adjustedContentInset.top
        #expect(abs(harness.collectionView.contentOffset.y + inset) <= tolerance)
    }

    /// 選択した投稿が返信なら、開いた時点では返信先がまだ並んでおらずラベルを出している。返信先がすぐ上に並んでもラベルを残し、行の高さを変えない。
    /// ラベルを消すと、読み終えた瞬間に名前と本文がラベルの1行分だけ上へ跳ねるため。選択した投稿でない返信は、すぐ上が返信先ならラベルを出さない。
    @Test func focusKeepsReplyLabelWhenParentLoadsAbove() throws {
        let parent = StatusFactory.make(count: 1, startingAt: 900)[0]
        let reply = Status(
            id: focus.id,
            createdAt: focus.createdAt,
            account: focus.account,
            content: focus.content,
            spoilerText: "",
            url: nil,
            inReplyToId: parent.id,
            inReplyToAccountId: parent.account.id
        )
        let replyToFocus = Status(
            id: String(format: "%018d", 1_100),
            createdAt: focus.createdAt.addingTimeInterval(100),
            account: focus.account,
            content: "返信先がすぐ上にある返信",
            spoilerText: "",
            url: nil,
            inReplyToId: reply.id,
            inReplyToAccountId: reply.account.id
        )
        let harness = try TimelineHarness { viewController in
            viewController.threadFocusID = reply.id
            viewController.hidesReplyLabelBelowParent = true
            viewController.setEntries([.status(reply)], cause: .background)
            viewController.placeOnAppearing(.status(reply.id), atWindowY: 500)
        }
        defer { harness.tearDown() }
        let opened = try #require(harness.visibleCell(of: focusID))
        let openedHeight = opened.bounds.height
        #expect((opened.contentConfiguration as? PostContentConfiguration)?.context != nil)

        harness.viewController.setEntries([parent, reply, replyToFocus].map(TimelineEntry.status), keeping: focusID, cause: .background)
        harness.viewController.releaseOpeningInset()
        harness.collectionView.layoutIfNeeded()

        let loaded = try #require(harness.visibleCell(of: focusID))
        #expect((loaded.contentConfiguration as? PostContentConfiguration)?.context != nil, "タップした投稿のラベルが消えました")
        #expect(abs(loaded.bounds.height - openedHeight) <= tolerance, "タップした投稿の行の高さが\(loaded.bounds.height - openedHeight)pt変わりました")
        let other = try #require(harness.visibleCell(of: .status(replyToFocus.id)))
        #expect((other.contentConfiguration as? PostContentConfiguration)?.context == nil, "タップした投稿でない返信にラベルが出ました")
    }
    /// 選択した投稿の下に返信がなく、選択した投稿を上端まで上げられるだけの余白を足しているときに、選択した投稿の高さが変わっても、上端まで上げられる。
    /// 余白を会話を読んだときにしか測り直していないと、アクションバーを開いたまま読み終えてから閉じたときに、閉じた分だけ余白が足りなくなる。
    @Test func focusReachesTopAfterHeightChanges() throws {
        let harness = try openThread(atWindowY: 500)
        defer { harness.tearDown() }
        harness.settings.removeFromLayout(.actionBar)
        harness.viewController.reconfigure([focusID])
        harness.viewController.toggleActionBar(for: focusID)
        let ancestors = StatusFactory.make(count: 30, startingAt: 900).reversed()
        harness.viewController.setEntries((ancestors + [focus]).map(TimelineEntry.status), keeping: focusID, cause: .background)
        harness.viewController.releaseOpeningInset()

        harness.viewController.toggleActionBar(for: focusID)
        harness.collectionView.layoutIfNeeded()

        let collectionView = harness.collectionView
        let frame = try #require(harness.visibleCell(of: focusID)).frame
        let maxOffset = collectionView.contentSize.height + collectionView.adjustedContentInset.bottom - collectionView.bounds.height
        let focusAtTop = frame.minY - collectionView.adjustedContentInset.top
        #expect(maxOffset >= focusAtTop - tolerance, "タップした投稿を上端まで上げられず、\(focusAtTop - maxOffset)pt足りません")
    }
}
