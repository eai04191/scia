import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// 長い本文を切って「続きを読む」で広げる。決まりは`docs/long-post.md`。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct LongBodyTests {
    /// 1行ずつの段落を`lines`個並べた本文。既定の「外観」の「投稿」では、32行を超えたら15行に切る。
    private static func content(lines: Int) -> String {
        (1...lines).map { "<p>\($0)行目</p>" }.joined()
    }

    private func long(_ base: Status, lines: Int = 40, quote: Quote? = nil) -> Status {
        Status(id: base.id, createdAt: base.createdAt, account: base.account, content: Self.content(lines: lines), spoilerText: "", url: nil, quote: quote)
    }

    private func post(in harness: TimelineHarness, of id: Status.ID) -> PostContentView? {
        harness.visibleCell(of: .status(id))?.contentView as? PostContentView
    }

    private func configuration(in harness: TimelineHarness, of id: Status.ID) -> PostContentConfiguration? {
        post(in: harness, of: id)?.configuration as? PostContentConfiguration
    }

    private func height(in harness: TimelineHarness, of id: Status.ID) -> CGFloat? {
        harness.visibleCell(of: .status(id))?.bounds.height
    }

    /// 切り始める行数を超えた本文だけを切る。ちょうど切り始める行数の本文は切らない。
    @Test func cutsOnlyBodiesLongerThanThreshold() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let longer = long(statuses[0], lines: 33)
        let exact = long(statuses[1], lines: 32)
        harness.setStatuses([longer, exact] + statuses.dropFirst(2))

        try harness.scroll(to: .status(longer.id), at: .top)
        #expect(post(in: harness, of: longer.id)?.postBody.isBodyTruncated == true)
        try harness.scroll(to: .status(exact.id), at: .top)
        #expect(post(in: harness, of: exact.id)?.postBody.isBodyTruncated == false)
    }

    /// 新しく作った行に切る本文を入れても、並べたあとの読み上げで「続きを読む」を選べる。
    /// 幅が決まる前は、切っているかを測らずに切っていないとみなすので、並べたあとに今の幅でもう一度確かめないと、読み上げに出ない。
    @Test func newRowOffersReadMoreToVoiceOverAfterLayout() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let status = long(statuses[0])
        harness.setStatuses([status] + statuses.dropFirst())
        let view = try #require(configuration(in: harness, of: status.id)?.makeContentView() as? PostContentView)
        func offersReadMore() -> Bool {
            (view.accessibilityElements?.first as? UIAccessibilityElement)?.accessibilityCustomActions?.contains { $0.name == ReadMoreButton.title } == true
        }
        #expect(!offersReadMore(), "幅が決まる前に、切っているかを測っています")

        view.frame = CGRect(x: 0, y: 0, width: harness.collectionView.bounds.width, height: 2_000)
        view.layoutIfNeeded()

        #expect(view.postBody.isBodyTruncated)
        #expect(offersReadMore(), "並べたあとの読み上げに「続きを読む」がありません")
    }

    /// 広げると全文になり、選択した行の画面上の位置は動かず、下の行が下がる。
    @Test func expandingKeepsRowPositionAndPushesRowsBelow() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let status = long(statuses[1])
        let below = statuses[2]
        harness.setStatuses([statuses[0], status] + statuses.dropFirst(2))
        try harness.scroll(to: .status(status.id), at: .top)
        let y = try #require(harness.windowMinY(of: .status(status.id)))
        let belowY = try #require(harness.windowMinY(of: .status(below.id)))
        let cutHeight = try #require(height(in: harness, of: status.id))
        #expect(configuration(in: harness, of: status.id)?.bodyTruncation != nil)

        harness.viewController.expandBody(.status(status.id))

        #expect(configuration(in: harness, of: status.id)?.bodyTruncation == nil)
        #expect(post(in: harness, of: status.id)?.postBody.isBodyTruncated == false)
        // 位置を当て直す計算で、浮動小数の誤差だけずれる。
        #expect(abs(try #require(harness.windowMinY(of: .status(status.id))) - y) < 0.01)
        #expect(try #require(height(in: harness, of: status.id)) > cutHeight)
        if let newBelowY = harness.windowMinY(of: .status(below.id)) {
            #expect(newBelowY > belowY)
        }
    }

    /// 広げて下の行が表示領域の外へ押し出されても、動き始めのフレームでは、前に出ていた区切り線がすべて前の位置に残る。
    /// 並べ直した時点で行き先が表示領域の外になった区切り線は、UIKitが隠すため、残さないと、動き始めのフレームから投稿のあいだの線が消える。
    @Test func expandingKeepsSeparatorsPushedOutOfView() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let status = long(statuses[1], lines: 60)
        harness.setStatuses([statuses[0], status] + statuses.dropFirst(2))
        try harness.scroll(to: .status(status.id), at: .top)
        let lines = separatorLines(in: harness)
        #expect(lines.count > 1, "広げる投稿の下に区切り線が出ていません")

        harness.viewController.expandBody(.status(status.id))

        #expect(harness.visibleCell(of: .status(statuses[2].id)) == nil, "広げても下の行が表示領域に残っていて、押し出される線を確かめられません")
        let starts = separatorLines(in: harness, atAnimationStart: true)
        let missing = lines.filter { line in
            !starts.contains { abs($0.minY - line.minY) < 0.5 && abs($0.minX - line.minX) < 0.5 && abs($0.width - line.width) < 0.5 }
        }
        #expect(missing.isEmpty, "動き始めのフレームで、前に出ていた区切り線が消えています: \(missing)")
    }

    /// 下の行が動いている途中にまた広げて、その行と区切り線が表示領域の外へ押し出されても、動き始めのフレームでは、前に出ていた行と線がすべて前の位置に残る。
    /// 外へ送るスナップショットが、動いている途中の行と線の動きを引き継がないと、前の動きの残りの分だけ飛ぶ。
    @Test func pushingOutMovingRowsKeepsTheirMotion() async throws {
        let harness = try TimelineHarness(size: CGSize(width: 393, height: 2_400))
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let first = long(statuses[1], lines: 33)
        let second = long(statuses[2], lines: 80)
        harness.setStatuses([statuses[0], first, second] + statuses.dropFirst(3))
        try harness.scroll(to: .status(first.id), at: .top)
        let below = statuses.dropFirst(3).map { TimelineViewController.ItemID.status($0.id) }
        let rows = below.compactMap { harness.visibleCell(of: $0) }.map { $0.convert($0.bounds, to: harness.window) }
        let lines = separatorLines(in: harness)
        // 描かれる前の行はスナップショットを取れないため、描かれるのを待つ。
        try await waitUntil {
            harness.collectionView.subviews.filter { !$0.isHidden && $0.bounds.width > 0 }.allSatisfy { $0.snapshotView(afterScreenUpdates: false) != nil }
        }

        harness.viewController.expandBody(.status(first.id))
        let moving = below.filter { harness.visibleCell(of: $0) != nil }
        #expect(!moving.isEmpty, "1つ目を広げると、2つ目の下の行が表示領域に残りません")
        harness.viewController.expandBody(.status(second.id))

        #expect(moving.allSatisfy { harness.visibleCell(of: $0) == nil }, "2つ目を広げても、動いている途中の行が表示領域の外へ押し出されません")
        let starts = viewFrames(in: harness, atAnimationStart: true) { _ in true }
        let missing = (rows + lines).filter { old in
            !starts.contains { abs($0.minY - old.minY) < 0.5 && abs($0.minX - old.minX) < 0.5 && abs($0.width - old.width) < 0.5 && abs($0.height - old.height) < 0.5 }
        }
        #expect(missing.isEmpty, "動き始めのフレームで、前に出ていた行か区切り線が前の位置にありません: \(missing)")
    }

    /// タイムラインに並ぶ区切り線の、ウィンドウ上のフレーム。区切り線はUIKitの非公開のビューなので、行のセルでない、高さが細い線のビューとして見分ける。
    /// - Parameter atAnimationStart: 行を動かす足し合わせの動き（`rowShift`）の始まりの位置で測る。
    private func separatorLines(in harness: TimelineHarness, atAnimationStart: Bool = false) -> [CGRect] {
        viewFrames(in: harness, atAnimationStart: atAnimationStart) { !($0 is UICollectionViewCell) && $0.bounds.height <= 2 }
    }

    /// タイムラインの直下に並ぶビュー（行のセル、区切り線、外へ送るスナップショット）のうち、`include`が選んだものの、ウィンドウ上のフレーム。
    /// - Parameter atAnimationStart: 行を動かす足し合わせの動き（`rowShift`）の始まりの位置で測る。
    private func viewFrames(in harness: TimelineHarness, atAnimationStart: Bool, where include: (UIView) -> Bool) -> [CGRect] {
        harness.collectionView.subviews.compactMap { view in
            guard include(view), !view.isHidden, view.bounds.width > 0 else { return nil }
            let frame = view.convert(view.bounds, to: harness.window)
            guard atAnimationStart else { return frame }
            let offset = (view.layer.animationKeys() ?? []).filter { $0.hasPrefix("rowShift") }.reduce(CGFloat(0)) { sum, key in
                guard let move = view.layer.animation(forKey: key) as? CABasicAnimation, move.isAdditive, let from = move.fromValue as? CGPoint else { return sum }
                return sum + from.y
            }
            return frame.offsetBy(dx: 0, dy: offset)
        }
    }

    /// 上端が表示領域より上にある行を広げても、その行の位置は動かない。
    @Test func expandingRowAboveVisibleTopKeepsItsPosition() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let status = long(statuses[1])
        harness.setStatuses([statuses[0], status] + statuses.dropFirst(2))
        try harness.scroll(to: .status(status.id), at: .top)
        harness.collectionView.contentOffset.y += 100
        let y = try #require(harness.windowMinY(of: .status(status.id)))

        harness.viewController.expandBody(.status(status.id))

        #expect(configuration(in: harness, of: status.id)?.bodyTruncation == nil)
        // 位置を当て直す計算で、浮動小数の誤差だけずれる。
        #expect(abs(try #require(harness.windowMinY(of: .status(status.id))) - y) < 0.01)
    }

    /// 広げたことは投稿ごとに保持し、同じ投稿のブーストの行も全文にする。
    @Test func expandingAlsoExpandsBoosts() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let original = long(statuses[1])
        let boost = Status(id: statuses[0].id, createdAt: statuses[0].createdAt, account: statuses[0].account, content: "", spoilerText: "", url: nil, reblog: original)
        harness.setStatuses([boost, original] + statuses.dropFirst(2))

        harness.viewController.expandBody(.status(original.id))

        #expect(configuration(in: harness, of: boost.id)?.bodyTruncation == nil)
    }

    /// 同じ投稿のブーストが上にも並んでいて一緒に伸びても、選択した行の画面上の位置は動かない。
    @Test func expandingKeepsPressedRowWhenSamePostIsAbove() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let original = long(statuses[2])
        let boost = Status(id: statuses[1].id, createdAt: statuses[1].createdAt, account: statuses[1].account, content: "", spoilerText: "", url: nil, reblog: original)
        harness.setStatuses([statuses[0], boost, original] + statuses.dropFirst(3))
        try harness.scroll(to: .status(boost.id), at: .top)
        let y = try #require(harness.windowMinY(of: .status(original.id)))

        harness.viewController.expandBody(.status(original.id), keeping: .status(original.id))

        #expect(configuration(in: harness, of: boost.id)?.bodyTruncation == nil)
        // 位置を当て直す計算で、浮動小数の誤差だけずれる。
        #expect(abs(try #require(harness.windowMinY(of: .status(original.id))) - y) < 0.01)
    }

    /// 通知の行の本文を「続きを読む」で広げると、同じ投稿を再掲する上の行も伸びるが、選択した行の位置は動かさない。
    @Test func expandingNotificationBodyKeepsPressedRow() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let original = long(statuses[2])
        let upper = MastodonNotification(id: "n1", type: .favourite, createdAt: statuses[0].createdAt, account: statuses[0].account, status: original)
        let lower = MastodonNotification(id: "n2", type: .reblog, createdAt: statuses[1].createdAt, account: statuses[1].account, status: original)
        harness.viewController.setEntries([.notification(upper), .notification(lower)] + statuses.dropFirst(3).map(TimelineEntry.status), cause: .background)
        try harness.scroll(to: .notification(upper.id), at: .top)
        let y = try #require(harness.windowMinY(of: .notification(lower.id)))
        let pressed = try #require(harness.visibleCell(of: .notification(lower.id))?.contentConfiguration as? NotificationContentConfiguration)
        #expect(pressed.body.truncation != nil)

        pressed.onExpandText?(.body)

        let expanded = try #require(harness.visibleCell(of: .notification(lower.id))?.contentConfiguration as? NotificationContentConfiguration)
        #expect(expanded.body.truncation == nil)
        // 位置を当て直す計算で、浮動小数の誤差だけずれる。
        #expect(abs(try #require(harness.windowMinY(of: .notification(lower.id))) - y) < 0.01)
    }

    /// 広げると、ほかのタイムラインにそろえるために、広げたあとの状態を知らせる。ほかのタイムラインから受け取ると、動かさずに全文にする。
    @Test func sharesExpansionWithOtherTimelines() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let status = long(statuses[0])
        harness.setStatuses([status] + statuses.dropFirst())
        var shared: (expansion: LongBodyExpansion, key: LongBodyExpansion.Key)?
        harness.viewController.onChangeLongBodyExpansion = { shared = ($0, $1) }
        harness.viewController.expandBody(.status("other"))
        let received = try #require(shared)
        #expect(received.key == .status("other"))
        #expect(received.expansion.isExpanded(.status("other")))
        #expect(configuration(in: harness, of: status.id)?.bodyTruncation != nil)

        var expansion = received.expansion
        expansion.expand(.status(status.id))
        harness.viewController.applyLongBodyExpansion(expansion, changed: .status(status.id))

        #expect(configuration(in: harness, of: status.id)?.bodyTruncation == nil)
    }

    /// スレッドの画面で開いている投稿と、注意書きのある投稿は切らない。
    @Test func keepsThreadFocusAndSpoilerBodiesWhole() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let focus = long(statuses[0])
        let base = long(statuses[1])
        let spoiler = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "ネタバレ", url: nil)
        harness.viewController.threadFocusID = focus.id
        harness.setStatuses([focus, spoiler] + statuses.dropFirst(2))

        #expect(configuration(in: harness, of: focus.id)?.bodyTruncation == nil)
        #expect(configuration(in: harness, of: spoiler.id)?.bodyTruncation == nil)
    }

    /// 引用元の本文も切り、外側の本文とは別に広げる。
    @Test func cutsQuotedBodySeparately() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let quoted = Status(id: "q1", createdAt: Date(timeIntervalSince1970: 0), account: statuses[5].account, content: Self.content(lines: 40), spoilerText: "", url: nil)
        let status = long(statuses[0], quote: Quote(state: "accepted", quotedStatus: quoted))
        harness.setStatuses([status] + statuses.dropFirst())
        #expect(configuration(in: harness, of: status.id)?.bodyTruncation != nil)
        #expect(configuration(in: harness, of: status.id)?.embed?.truncation != nil)

        harness.viewController.expandBody(.status(quoted.id))

        #expect(configuration(in: harness, of: status.id)?.bodyTruncation != nil)
        #expect(configuration(in: harness, of: status.id)?.embed?.truncation == nil)
    }

    /// 切った本文では「テキストを選択」をできず、広げるとできる。
    @Test func textSelectionNeedsWholeBody() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 10, startingAt: 1_000)
        let status = long(statuses[0])
        harness.setStatuses([status] + statuses.dropFirst())
        try harness.scroll(to: .status(status.id), at: .top)
        #expect(post(in: harness, of: status.id)?.postBody.canSelectText == false)

        harness.viewController.expandBody(.status(status.id))

        #expect(post(in: harness, of: status.id)?.postBody.canSelectText == true)
    }
}
