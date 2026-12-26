import Foundation
import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 投稿のアクションバーと、その開閉。決まりはdocs/post-action-bar.mdにある。
@MainActor
@Suite(.scratch, .failureState)
struct PostActionBarTests {
    @Test func measuredHeightMatchesAutoLayoutAfterReuse() {
        let symbols = ["arrowshape.turn.up.left", "arrow.2.squarepath", "star", "bookmark", "ellipsis", "bubble.left.and.bubble.right", "heart.fill"]
        let bar = PostActionBarView()
        for count in [7, 1, 3, 0, 7] {
            for iconSize in [10, 18, 28] as [CGFloat] {
                for padding in [0, 6, 12] as [CGFloat] {
                    for fontSize in [13, 30] as [CGFloat] {
                        let orderedSymbols = fontSize == 13 ? symbols : Array(symbols.reversed())
                        let buttons = orderedSymbols.prefix(count).map { PostActionBarButton(item: .status(.favourite), title: "", symbolName: $0, count: 999, isOn: false, tint: .none, isAvailable: true) }
                        bar.apply(PostActionBarContent(buttons: buttons, iconSize: iconSize, padding: padding, countFont: .systemFont(ofSize: fontSize), lightFavouriteIsYellow: false, leadingHitReach: 9, statusID: nil))
                        for width in [280, 402] as [CGFloat] {
                            let expected = bar.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
                            #expect(abs(bar.fittingHeight - expected) < 0.001, "count=\(count) icon=\(iconSize) padding=\(padding) font=\(fontSize) width=\(width)")
                            bar.frame = CGRect(x: 0, y: 0, width: width, height: expected)
                            bar.layoutIfNeeded()
                        }
                    }
                }
            }
        }
    }

    @Test func reusedButtonAppliesCountFontChangesLikeNewButton() throws {
        let reused = PostActionBarButtonView()
        let fonts = [
            PostTypography.standard.font(.actionBarCounts),
            UIFont.systemFont(ofSize: 30, weight: .bold),
            UIFont.systemFont(ofSize: 13, weight: .light),
            PostTypography.standard.font(.actionBarCounts),
        ]
        for font in fonts {
            for count in [nil, 0, 999, 1000, nil] as [Int?] {
                for width in [40, 100] as [CGFloat] {
                    let fresh = PostActionBarButtonView()
                    let style = PostActionBarContent(buttons: [], iconSize: 18, padding: 6, countFont: font, lightFavouriteIsYellow: false, leadingHitReach: 9, statusID: nil)
                    let button = PostActionBarButton(item: .status(.favourite), title: "", symbolName: "star", count: count, isOn: false, tint: .none, isAvailable: true)
                    for view in [reused, fresh] {
                        view.apply(button, style: style, animatesSymbol: false)
                        view.frame = CGRect(x: 0, y: 0, width: width, height: view.fittingHeight)
                        view.layoutIfNeeded()
                    }
                    let actual = try #require(reused.subviews.compactMap { $0 as? UILabel }.first)
                    let expected = try #require(fresh.subviews.compactMap { $0 as? UILabel }.first)
                    #expect(actual.font == expected.font)
                    #expect(actual.text == expected.text)
                    #expect(actual.isHidden == expected.isHidden)
                    #expect(actual.intrinsicContentSize == expected.intrinsicContentSize)
                    #expect(actual.frame == expected.frame)
                }
            }
        }
    }

    private func harness() throws -> (harness: TimelineHarness, statuses: [Status]) {
        let harness = try TimelineHarness()
        // アクションバーの開閉を確認するため、常時表示の設定を外す。
        harness.settings.removeFromLayout(.actionBar)
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(statuses)
        try harness.scroll(to: .status(statuses[10].id), at: .centeredVertically)
        return (harness, statuses)
    }

    private func bar(in harness: TimelineHarness, of id: Status.ID) -> PostActionBarView? {
        (harness.visibleCell(of: .status(id))?.contentView as? PostContentView)?.postBody.actionBar
    }

    private func hasRowShift(_ view: UIView) -> Bool {
        view.layer.animationKeys()?.contains { $0.hasPrefix("rowShift") } == true
    }

    /// 常時表示設定でなければどの投稿にも表示せず、常時表示設定にするとタイムラインの投稿に表示する。
    @Test func showsOnlyWhenTurnedOnOrOpened() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        #expect(bar(in: harness, of: statuses[10].id) == nil)

        harness.settings.postLayout = .standard
        harness.viewController.reconfigure(Set(statuses.map { .status($0.id) }))

        let shown = try #require(bar(in: harness, of: statuses[10].id))
        #expect(shown.content?.buttons.map(\.item) == PostActionBarItem.defaultLayout.actionBarItems)
    }

    /// スレッドの中心の投稿にも、ほかの投稿と同じく出す。
    @Test func showsOnThreadFocus() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        harness.viewController.threadFocusID = statuses[10].id
        harness.settings.postLayout = .standard
        harness.viewController.reconfigure(Set(statuses.map { .status($0.id) }))

        #expect(bar(in: harness, of: statuses[10].id) != nil)
        #expect(bar(in: harness, of: statuses[11].id) != nil)
    }

    /// 開くと、選択した投稿の位置を保ったまま投稿の高さが伸び、下のアイテムを元の位置からアニメーションさせてつなぐ。上のアイテムは動かさない。
    @Test func openingKeepsRowAndShiftsRowsBelow() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        let y = try #require(harness.windowMinY(of: id))
        let height = try #require(harness.visibleCell(of: id)?.bounds.height)

        harness.viewController.toggleActionBar(for: id)

        #expect(bar(in: harness, of: statuses[10].id) != nil)
        #expect(try #require(harness.visibleCell(of: id)?.bounds.height) > height)
        // 位置を再計算する際の浮動小数点の誤差だけずれる。
        #expect(abs(try #require(harness.windowMinY(of: id)) - y) < 0.01)
        #expect(try hasRowShift(#require(harness.visibleCell(of: .status(statuses[11].id)))), "下のアイテムを動かしていません")
        #expect(try !hasRowShift(#require(harness.visibleCell(of: .status(statuses[9].id)))), "上のアイテムを動かしました")
    }

    /// メニューを表示している間も、閉じるアニメーションの途中も、開いたらすぐ表示し、下のアイテムをアニメーションさせてつなぐ。
    /// 閉じ終えるまで再描画を待つと、閉じた直後に開いたアクションバーが、閉じ終えたフレームにアニメーションなしで出てしまう。
    @Test func openingWhileMenuIsShownShiftsRowsBelow() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)

        harness.viewController.menuWillShow()
        harness.viewController.toggleActionBar(for: id)

        let bar = try #require(bar(in: harness, of: statuses[10].id), "メニューを出している間に開いていません")
        #expect(bar.layer.mask?.animation(forKey: TimelineViewController.actionBarRevealName) != nil, "アクションバーを切り抜いて現していません")
        #expect(try hasRowShift(#require(harness.visibleCell(of: .status(statuses[11].id)))), "下のアイテムを動かしていません")
    }

    /// 開くと、アクションバーを上端からクリップして表示する。開く前の投稿の下余白はアクションバーに重なるため、投稿全体のクリップだけでは、重なった部分が最初のフレームで見えてしまう。
    /// 投稿全体のクリップは開く前のコンテンツ下端から広げ、開く前から見えていたコンテンツ（短い投稿のアバターなど）を隠さない。
    @Test func openingRevealsActionBarFromItsTop() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        let closed = try #require(harness.visibleCell(of: id))
        let contentBottom = closed.bounds.height - (try #require(closed.contentView as? PostContentView)).rowBottomMargin

        harness.viewController.toggleActionBar(for: id)

        let bar = try #require(bar(in: harness, of: statuses[10].id))
        let reveal = try #require(bar.layer.mask?.animation(forKey: TimelineViewController.actionBarRevealName) as? CASpringAnimation)
        #expect(reveal.fromValue as? CGFloat == 0)
        let cell = try #require(harness.visibleCell(of: id))
        let grow = try #require(cell.layer.mask?.animation(forKey: "rowGrowth") as? CASpringAnimation)
        #expect(abs((grow.fromValue as? CGFloat ?? 0) - contentBottom) < 0.01)
    }

    /// 表示領域の外へ押し出された行のスナップショットのうち、画面外へアニメーション中のもの。
    private func leavingSnapshots(in harness: TimelineHarness) -> [UIView] {
        harness.collectionView.subviews.filter { $0.layer.animation(forKey: "rowShiftEnd") != nil }
    }

    /// 下の端の近くで開くと、表示領域の外へ押し出されるアイテムを、スナップショットで外へ送る。閉じるだけなら、下のアイテムは上がってくるだけなのでスナップショットを取らない。
    @Test func openingNearBottomSendsOutPushedItems() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        // 一番下に見えているアイテムの上端を、表示領域の下端から10ptのところに置き、その1つ上の投稿で開いて押し出す。
        func visiblePosts() -> [(id: Status.ID, frame: CGRect)] {
            harness.collectionView.visibleCells.compactMap { cell -> (Status.ID, CGRect)? in
                guard let id = ((cell.contentView as? PostContentView)?.configuration as? PostContentConfiguration)?.statusID else { return nil }
                return (id, cell.convert(cell.bounds, to: nil))
            }.sorted { $0.1.minY < $1.1.minY }
        }
        let visibleBottom = harness.collectionView.convert(harness.collectionView.bounds, to: nil).maxY
        let last = try #require(visiblePosts().last)
        harness.collectionView.contentOffset.y += last.frame.minY - (visibleBottom - 10)
        harness.collectionView.layoutIfNeeded()
        let posts = visiblePosts()
        let pushed = try #require(posts.last)
        #expect(abs(pushed.frame.minY - (visibleBottom - 10)) < 1)
        let target = try #require(posts.dropLast().last?.id)
        let id = TimelineViewController.ItemID.status(target)
        #expect(statuses.contains { $0.id == target })
        // スナップショットは画面に描画した後の内容から作るため、先に描画を確定させておく。
        CATransaction.flush()

        harness.viewController.toggleActionBar(for: id)
        #expect(!leavingSnapshots(in: harness).isEmpty, "押し出されるアイテムを外へ送っていません")

        CATransaction.flush()
        let sentBefore = leavingSnapshots(in: harness).count
        harness.viewController.toggleActionBar(for: id)
        #expect(leavingSnapshots(in: harness).count == sentBefore, "閉じるときに、外へ出ないアイテムを外へ送りました")
    }

    /// 開いた投稿の下の端だけが上の端に残る位置で閉じると、その下のアイテムが縮んだ分だけ上がり、上の端から外へ出ることがある。外へ出るアイテムも、スナップショットで外へ送る。
    @Test func closingNearTopSendsOutRisingItems() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        // 縮小する高さを、下のアイテムの高さより大きくする。
        harness.settings.setValue(100, for: AppearanceCatalog.actionBarPadding)
        // すぐ下の投稿が縮小分より低い投稿を選ぶ。
        let index = try #require((5..<25).first { index in
            try? harness.scroll(to: .status(statuses[index].id), at: .centeredVertically)
            return (harness.visibleCell(of: .status(statuses[index + 1].id))?.bounds.height ?? .infinity) < 100
        })
        let id = TimelineViewController.ItemID.status(statuses[index].id)
        harness.viewController.toggleActionBar(for: id)
        let opened = try #require(harness.visibleCell(of: id))
        let visibleTop = harness.collectionView.convert(harness.collectionView.bounds, to: nil).minY + harness.collectionView.adjustedContentInset.top
        harness.collectionView.contentOffset.y += opened.convert(opened.bounds, to: nil).maxY - (visibleTop + 5)
        harness.collectionView.layoutIfNeeded()
        // スナップショットは画面に描画した後の内容から作るため、先に描画を確定させておく。
        CATransaction.flush()

        harness.viewController.toggleActionBar(for: id)

        #expect(harness.visibleCell(of: .status(statuses[index + 1].id)) == nil, "すぐ下の投稿が上の端から外へ出ていません")
        #expect(!leavingSnapshots(in: harness).isEmpty, "上の端から外へ出るアイテムを外へ送っていません")
    }

    /// 開いている投稿でもう一度開くと閉じ、別の投稿で開くと前の投稿のアクションバーは閉じる。同時に開くのは1つだけ。
    @Test func opensOnlyOneAtATime() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let first = TimelineViewController.ItemID.status(statuses[10].id)
        let second = TimelineViewController.ItemID.status(statuses[12].id)

        // ハプティクスは、返した時間が経過してアニメーションが完了したときに鳴らす。
        #expect(harness.viewController.toggleActionBar(for: first) == harness.tuning.value(of: TuningCatalog.actionBarDrawerDuration), "アニメーション完了までの時間を返していません")
        harness.viewController.toggleActionBar(for: second)
        #expect(bar(in: harness, of: statuses[10].id) == nil)
        #expect(bar(in: harness, of: statuses[12].id) != nil)

        #expect(harness.viewController.toggleActionBar(for: second) == harness.tuning.value(of: TuningCatalog.actionBarDrawerDuration), "閉じるアニメーション完了までの時間を返していません")
        #expect(bar(in: harness, of: statuses[12].id) == nil)
        #expect(harness.viewController.openActionBarItemID == nil)
    }

    /// 上の投稿のアクションバーを閉じて下の投稿で開くと、閉じた投稿とその上のアイテムは動かさず、選択した投稿は閉じた分だけ上がる。
    /// 選択した投稿の位置を保つと、閉じた分だけ上のアイテムが下がり、2つの投稿で交互に開くたびにタイムラインがずれていく。
    @Test func closingRowAboveKeepsRowsAbove() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let top = TimelineViewController.ItemID.status(statuses[9].id)
        let closing = TimelineViewController.ItemID.status(statuses[10].id)
        let pressed = TimelineViewController.ItemID.status(statuses[11].id)
        harness.viewController.toggleActionBar(for: closing)
        let topY = try #require(harness.windowMinY(of: top))
        let closingY = try #require(harness.windowMinY(of: closing))
        let pressedY = try #require(harness.windowMinY(of: pressed))
        let openedHeight = try #require(harness.visibleCell(of: closing)?.bounds.height)

        harness.viewController.toggleActionBar(for: pressed)

        #expect(abs(try #require(harness.windowMinY(of: top)) - topY) < 0.01)
        #expect(abs(try #require(harness.windowMinY(of: closing)) - closingY) < 0.01)
        let shrink = openedHeight - (try #require(harness.visibleCell(of: closing)?.bounds.height))
        #expect(shrink > 0.5)
        #expect(abs(try #require(harness.windowMinY(of: pressed)) - (pressedY - shrink)) < 0.01)
    }

    /// 上の投稿のアクションバーを閉じて下の投稿で開くと、選択した投稿は前の位置から上がりながら、下へ広がって開く。
    /// 閉じた分と開いた分が同じで下端が動かなくても、下端を保って上へ伸びた行の動き（中身全体を下から動かす）にしない。
    @Test func closingRowAboveSlidesPressedRowUp() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let top = TimelineViewController.ItemID.status(statuses[9].id)
        let closing = TimelineViewController.ItemID.status(statuses[10].id)
        // 閉じる投稿と同じ本文の投稿で開き、閉じて縮む分と開いて伸びる分を揃える。
        let pressed = TimelineViewController.ItemID.status(statuses[13].id)
        #expect(statuses[13].content == statuses[10].content)
        try harness.scroll(to: top, at: .top)
        harness.viewController.toggleActionBar(for: closing)
        let openedHeight = try #require(harness.visibleCell(of: closing)?.bounds.height)
        let pressedMaxY = try #require(harness.visibleCell(of: pressed).map { $0.convert($0.bounds, to: nil).maxY })
        // 開いたときに下のアイテムへ付けた動きを外し、閉じて開くときの動きだけを見る。
        for cell in harness.collectionView.visibleCells {
            cell.layer.removeAllAnimations()
            cell.contentView.layer.removeAllAnimations()
        }
        // 閉じる前のスナップショットは画面描画後の内容から作るため、開いた状態を先に描画しておく。
        CATransaction.flush()

        harness.viewController.toggleActionBar(for: pressed)

        let cell = try #require(harness.visibleCell(of: pressed))
        #expect(abs(cell.convert(cell.bounds, to: nil).maxY - pressedMaxY) < 0.5, "選択した投稿の下端が動かない場合になっていません")
        let shrink = openedHeight - (try #require(harness.visibleCell(of: closing)?.bounds.height))
        let shifts = (cell.layer.animationKeys() ?? []).filter { $0.hasPrefix("rowShift") }.compactMap { (cell.layer.animation(forKey: $0) as? CABasicAnimation)?.fromValue as? CGPoint }
        #expect(shifts.count == 1, "選択した投稿を前の位置から動かしていません")
        #expect(abs((shifts.first?.y ?? 0) - shrink) < 0.01, "選択した投稿を、上の投稿が縮んだ分だけ前の位置から動かしていません")
        #expect(!hasRowShift(cell.contentView), "下端を保って上へ伸びる動きにしました")
        #expect(cell.layer.mask?.animation(forKey: "rowGrowth") != nil, "選択した投稿を下へ広げていません")
        #expect(try !hasRowShift(#require(harness.visibleCell(of: top))), "上のアイテムを動かしました")
    }

    /// 閉じる投稿が表示領域の上へ出ていれば、選択した投稿の位置を保つ。
    @Test func closingRowOutOfViewKeepsPressedRow() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let closing = TimelineViewController.ItemID.status(statuses[10].id)
        let pressed = TimelineViewController.ItemID.status(statuses[17].id)
        harness.viewController.toggleActionBar(for: closing)
        try harness.scroll(to: .status(statuses[16].id), at: .top)
        #expect(harness.visibleCell(of: closing) == nil)
        let y = try #require(harness.windowMinY(of: pressed))

        harness.viewController.toggleActionBar(for: pressed)

        #expect(abs(try #require(harness.windowMinY(of: pressed)) - y) < 0.01)
    }

    /// 常時表示設定では開閉操作は何も行わず、開閉しなかったことを返す。返り値でタップ時のハプティクスを鳴らすか判定する。
    @Test func toggleDoesNothingWhenAlwaysShown() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        harness.settings.postLayout = .standard
        #expect(harness.viewController.toggleActionBar(for: .status(statuses[10].id)) == nil, "何もしていないのに開閉したことを返しています")
        #expect(harness.viewController.openActionBarItemID == nil)
    }

    /// 開閉アニメーション時間が0のときは、待たずにハプティクスを鳴らせるよう0を返す。
    @Test func toggleWithoutMotionReturnsZero() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        harness.tuning.setValue(0, for: TuningCatalog.actionBarDrawerDuration)

        #expect(harness.viewController.toggleActionBar(for: .status(statuses[10].id)) == 0)
    }

    /// 今スレッドを開けない投稿の「スレッドを開く」のボタンも、ほかの選択できない項目と同じく、選択したらチップで知らせる。
    @Test func unavailableThreadButtonShowsNotice() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let button = UIView(frame: CGRect(x: 0, y: 0, width: 80, height: 40))
        harness.viewController.view.addSubview(button)

        harness.viewController.performActionBarItem(.status(.openThread), id: .status(statuses[10].id), from: button)

        let notice = Notice.objectActionUnavailable(itemTitle: StatusMenuItem.openThread.title, reason: nil)
        #expect(harness.overlay.column.stack.chips.first?.notice?.title == notice.title)
    }

    /// スレッドの中心の投稿ですべての部品を表示する設定では、その投稿には常に表示されているため、開閉操作は何もせず他の投稿のアクションバーも閉じない。
    @Test func toggleDoesNothingOnThreadFocusRevealingAllParts() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let other = TimelineViewController.ItemID.status(statuses[12].id)
        harness.viewController.toggleActionBar(for: other)
        harness.viewController.threadFocusID = statuses[10].id
        harness.settings.appearance.revealsAllPartsInThread = true
        harness.viewController.reconfigure(Set(statuses.map { .status($0.id) }))

        #expect(harness.viewController.toggleActionBar(for: .status(statuses[10].id)) == nil, "いつも出ている投稿で開閉したことを返しています")
        #expect(harness.viewController.openActionBarItemID == other)
    }

    /// 通知では、投稿と同じ形で出すもの（メンション、投票の終了など）にだけ出し、再掲する通知には出さない。
    @Test func showsOnlyOnNotificationsLookingLikePosts() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.postLayout = .standard
        let status = StatusFactory.make(count: 1, startingAt: 1_000)[0]
        func notification(_ id: String, _ type: MastodonNotification.Kind) -> MastodonNotification {
            MastodonNotification(id: id, type: type, createdAt: status.createdAt, account: status.account, status: status)
        }
        let mention = notification("n1", .mention)
        let poll = notification("n2", .poll)
        let favourite = notification("n3", .favourite)
        harness.viewController.setEntries([.notification(mention), .notification(poll), .notification(favourite)], cause: .background)
        harness.scroll(toFraction: 0)

        #expect(harness.viewController.canShowActionBar(in: .status(status)))
        for shown in [mention, poll] {
            #expect((harness.visibleCell(of: .notification(shown.id))?.contentView as? PostContentView)?.postBody.actionBar != nil, "\(shown.type)の通知にアクションバーがありません")
        }
        #expect(!harness.viewController.canShowActionBar(in: .notification(favourite)))
    }

    private func buttons(in harness: TimelineHarness, of id: Status.ID) -> [PostActionBarButton] {
        bar(in: harness, of: id)?.content?.buttons ?? []
    }

    /// 投稿の本文を置き換えたタイムライン。投稿の位置は同じ。
    private func harness(replacing index: Int, with make: (Status) -> Status, items: [PostActionBarItem]) throws -> (harness: TimelineHarness, statuses: [Status]) {
        let harness = try TimelineHarness()
        harness.settings.postLayout = .standard
        harness.settings.postActionBarLayout = MenuLayout(elements: PostActionBarItem.defaultLayout.elements.map { element in
            guard case .item(let item, _) = element else { return element }
            return .item(item, isVisible: items.contains(item))
        })
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        statuses[index] = make(statuses[index])
        harness.setStatuses(statuses)
        try harness.scroll(to: .status(statuses[index].id), at: .centeredVertically)
        return (harness, statuses)
    }

    /// レイアウトの並びを変えたら、表示中の投稿のボタンも更新される。
    @Test func redrawsWhenLayoutChanges() async throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        harness.settings.postLayout = .standard
        try await waitUntil { bar(in: harness, of: statuses[10].id) != nil }

        harness.settings.postActionBarLayout = MenuLayout(elements: PostActionBarItem.defaultLayout.elements.map { element in
            guard case .item(let item, _) = element else { return element }
            return .item(item, isVisible: item == .menu)
        })

        try await waitUntil { buttons(in: harness, of: statuses[10].id).map(\.item) == [.menu] }
    }

    /// カスタム絵文字がある投稿では、「カスタム絵文字」ボタンを有効状態の色で描画する。選択時と同様に絵文字メニューを構築できるため。
    @Test func customEmojiButtonIsAvailableWhenPostHasEmoji() throws {
        let url = try #require(URL(string: "https://example.social/emoji/blob.png"))
        let emoji = CustomEmoji(shortcode: "blob", url: url, staticUrl: url)
        let (harness, statuses) = try harness(replacing: 10, with: { base in
            Status(id: base.id, createdAt: base.createdAt, account: base.account, content: "<p>:blob:</p>", spoilerText: "", url: nil, emojis: [emoji])
        }, items: [.status(.customEmojis)])
        defer { harness.tearDown() }
        #expect(buttons(in: harness, of: statuses[10].id).map(\.isAvailable) == [true])
    }

    /// 本文を選択できる投稿では、初回の構成時から「テキストを選択」ボタンを有効状態の色で描画する。
    @Test func selectTextButtonIsAvailableOnFirstConfiguration() throws {
        let (harness, statuses) = try harness(replacing: 10, with: { $0 }, items: [.status(.selectText)])
        defer { harness.tearDown() }
        #expect(buttons(in: harness, of: statuses[10].id).map(\.isAvailable) == [true])
    }

    /// 投稿メニューの第1階層の項目名。グループは展開して並べる。
    private func menuTitles(in harness: TimelineHarness, of status: Status, groups: MenuLayout<StatusMenuItem>.Groups? = nil) -> [String] {
        let root = harness.viewController.statusMenu(for: .status(status), id: .status(status.id), groups: groups)?.root
        return (root?.flattenedChildren ?? []).map(\.title)
    }

    /// 投稿のメニューの、サブメニューの中までの項目の名前。「お気に入りした人」などは「その他」のサブメニューに入る。
    private func allMenuTitles(in harness: TimelineHarness, of status: Status) -> [String] {
        func titles(_ nodes: [MenuNode<StatusMenuCommand>]) -> [String] {
            nodes.flatMap { [$0.title] + titles($0.children) }
        }
        return titles(harness.viewController.statusMenu(for: .status(status), id: .status(status.id))?.root.children ?? [])
    }

    /// アクションバーを出している投稿のメニューからは、アクションバーに並べた項目を除く。無効な項目も除く。
    @Test func menuOmitsActionBarItemsWhileShown() throws {
        let (harness, statuses) = try harness(replacing: 10, with: { $0 }, items: [.status(.reply), .status(.bookmark), .status(.edit), .menu])
        defer { harness.tearDown() }
        let titles = menuTitles(in: harness, of: statuses[10])
        #expect(!titles.contains("返信"))
        #expect(!titles.contains("ブックマーク"))
        #expect(titles.contains("ブースト"))
    }

    /// メニューに出すかは設定に従う。アクションバーの項目を表示する設定なら残し、長押しの項目を表示しない設定なら、並べたボタンの長押しの項目を除く。
    @Test func menuRemovalFollowsSettings() throws {
        // 「お気に入りした人」と「ブーストした人」は、数が1以上の投稿のメニューにだけ出る。
        let (harness, statuses) = try harness(replacing: 10, with: { base in
            Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, favouritesCount: 1, reblogsCount: 1)
        }, items: [.status(.reply), .status(.favourite), .menu])
        defer { harness.tearDown() }
        // 既定では、並べたお気に入りのボタンの長押しの項目を出さない。
        #expect(!allMenuTitles(in: harness, of: statuses[10]).contains("お気に入りした人"))

        harness.settings.showsActionBarLongPressItemsInMenu = true
        let shown = allMenuTitles(in: harness, of: statuses[10])
        #expect(shown.contains("お気に入りした人"))
        #expect(!shown.contains("返信"))

        harness.settings.showsActionBarItemsInMenu = true
        harness.settings.showsActionBarLongPressItemsInMenu = false
        let titles = allMenuTitles(in: harness, of: statuses[10])
        #expect(titles.contains("返信"))
        #expect(!titles.contains("お気に入りした人"))
        // ブーストのボタンは並べていないので、その長押しの項目は残す。
        #expect(titles.contains("ブーストした人"))
    }

    /// アクションバーのボタンを有効にするか判定するときは、ハッシュタグの状態を再読み込みしない。メニューを開かなくても、スクロールで投稿を構成するたびに通信が発生するため。ボタンを選択してメニューを開いたときに再読み込みする。
    @Test func actionBarDoesNotRefreshHashtagsUntilMenuOpens() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var refreshes = 0
        harness.viewController.hashtagMenuActions = HashtagMenuActions(mute: HashtagMuteActions(
            known: { _ in false }, refresh: { refreshes += 1 },
            load: { _ in false }, mute: { _, _ in }, unmute: { _ in }
        ))
        harness.settings.postLayout = .standard
        harness.settings.postActionBarLayout = MenuLayout(elements: PostActionBarItem.defaultLayout.elements.map { element in
            guard case .item(let item, _) = element else { return element }
            return .item(item, isVisible: item == .status(.hashtags))
        })
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let base = statuses[10]
        statuses[10] = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: "<p>#cat</p>", spoilerText: "", url: nil, tags: [Tag(name: "cat", url: nil)])
        harness.setStatuses(statuses)
        try harness.scroll(to: .status(statuses[10].id), at: .centeredVertically)
        #expect(buttons(in: harness, of: statuses[10].id).map(\.isAvailable) == [true])
        #expect(refreshes == 0)

        // アクションバーのボタンを選択したときと同じく、1項目のメニューで開く。
        _ = harness.viewController.statusMenu(for: .status(statuses[10]), id: .status(statuses[10].id), groups: .single(.hashtags))
        #expect(refreshes > 0)
    }

    /// アクションバーが閉じている投稿のメニューにはアクションバーに並べる項目も含め、開くとメニューから除外する。
    @Test func menuKeepsActionBarItemsWhileClosed() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        #expect(menuTitles(in: harness, of: statuses[10]).contains("返信"))
        harness.viewController.toggleActionBar(for: .status(statuses[10].id))
        #expect(!menuTitles(in: harness, of: statuses[10]).contains("返信"))
    }

    /// アクションバーを表示している投稿内にある引用カードのメニューからは項目を除外しない。アクションバーは引用元に対する操作ではないため。
    @Test func quotedPostMenuKeepsActionBarItems() throws {
        let (harness, statuses) = try harness(replacing: 10, with: { $0 }, items: [.status(.reply), .menu])
        defer { harness.tearDown() }
        let quoted = statuses[20]
        let titles = harness.viewController.statusMenu(for: .status(quoted), id: .status(statuses[10].id))?.root.flattenedChildren.map(\.title) ?? []
        #expect(titles.contains("返信"))
    }

    /// 投稿のタップに「アクションバーを開く」を選んでいても、引用のカードは引用の投稿の操作に従い、タップで引用元のスレッドを開く。
    @Test func quotedPostTapFollowsItsOwnActions() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        harness.settings.statusActions.tap = .actionBar
        var opened = 0
        let target = harness.viewController.statusTarget(for: statuses[20], id: .status(statuses[10].id)) { _ in opened += 1 }
        target.perform(.tap, in: harness.viewController.view, at: .zero)
        #expect(opened == 1)
    }

    /// 投稿のタップに「アクションバーを開く」を選ぶと、投稿と同じ形で出す通知もタップで開く。再掲する通知は、通知の操作に従ってスレッドを開くので開かない。
    @Test func notificationsLookingLikePostsFollowPostTap() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.removeFromLayout(.actionBar)
        harness.settings.statusActions.tap = .actionBar
        let status = StatusFactory.make(count: 1, startingAt: 1_000)[0]
        let mention = MastodonNotification(id: "n1", type: .mention, createdAt: status.createdAt, account: status.account, status: status)
        let favourite = MastodonNotification(id: "n2", type: .favourite, createdAt: status.createdAt, account: status.account, status: status)
        harness.viewController.setEntries([.notification(mention), .notification(favourite)], cause: .background)
        harness.scroll(toFraction: 0)

        harness.viewController.rowTarget(at: IndexPath(item: 1, section: 0))?.perform(.tap, in: harness.viewController.view, at: .zero)
        #expect(harness.viewController.openActionBarItemID == nil)
        harness.viewController.rowTarget(at: IndexPath(item: 0, section: 0))?.perform(.tap, in: harness.viewController.view, at: .zero)
        #expect(harness.viewController.openActionBarItemID == .notification(mention.id))
    }

    /// サブメニューとして開く投稿メニュー（レイアウトグループを指定して構築するもの）からは項目を除外しない。
    @Test func submenuKeepsActionBarItems() throws {
        let (harness, statuses) = try harness(replacing: 10, with: { $0 }, items: [.status(.reply), .menu])
        defer { harness.tearDown() }
        let groups = harness.settings.statusMenuLayout.submenuGroups(actions: harness.settings.statusActions)
        #expect(menuTitles(in: harness, of: statuses[10], groups: groups).contains("返信"))
    }

    /// アクションバーを置かないレイアウトで開くと、バーは一番下に行の幅いっぱいに足すので、アバターの下に部品を置いたものとして、返信をつなぐ線を引かない。
    @Test func openedBarCountsAsPartBelowAvatar() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        let closed = try #require(harness.visibleCell(of: id)?.contentConfiguration as? PostContentConfiguration)
        harness.viewController.toggleActionBar(for: id)
        let opened = try #require(harness.visibleCell(of: id)?.contentConfiguration as? PostContentConfiguration)

        #expect(!closed.wrapsBelowAvatar)
        #expect(opened.wrapsBelowAvatar)
    }

    /// 閉じると、縮小前のスナップショットを投稿に重ねて下端から縮小し、下のアイテムを元の位置からアニメーションさせてつなぐ。
    @Test func closingConcealsActionBarFromBelow() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        harness.viewController.toggleActionBar(for: id)
        let cell = try #require(harness.visibleCell(of: id) as? TimelineCell)
        // 閉じる前のスナップショットは画面描画後の内容から作るため、開いた状態を先に描画しておく。
        CATransaction.flush()

        harness.viewController.toggleActionBar(for: id)

        #expect(cell.isShowingShrinkSnapshot)
        #expect(try hasRowShift(#require(harness.visibleCell(of: .status(statuses[11].id)))), "下のアイテムを動かしていません")
    }

    /// アクションバーを出した投稿の中身と、1つ目のボタン。`spacing`と`bottom`は、レイアウトのアクションバーを並べるコンテナの中の間隔と「下の余白」。
    private func laidOutBar(spacing: CGFloat, bottom: CGFloat) throws -> (harness: TimelineHarness, content: PostContentView, button: PostActionBarButtonView) {
        let harness = try TimelineHarness()
        harness.settings.postLayout = .standard
        harness.settings.postLayout = PostLayout.standard.settingGap(around: .actionBar, to: .length(Double(spacing)))
        harness.settings.setValue(bottom, for: AppearanceCatalog.rowPaddingBottom)
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        harness.setStatuses(statuses)
        try harness.scroll(to: .status(statuses[10].id), at: .centeredVertically)
        let content = try #require(harness.visibleCell(of: .status(statuses[10].id))?.contentView as? PostContentView)
        content.layoutIfNeeded()
        let button = try #require(content.postBody.actionBar?.shownButtons.first)
        return (harness, content, button)
    }

    /// `content`の座標系で、ボタン中央の列の高さ`y`をヒットテストしたときに返されるビュー。
    private func hit(_ content: PostContentView, button: PostActionBarButtonView, y: CGFloat) -> UIView? {
        content.hitTest(CGPoint(x: button.convert(button.bounds, to: content).midX, y: y), with: nil)
    }

    /// バーの上の本文との間や、下の「下の余白」もヒット領域に含まれる。本文のフレーム内やアイテムの外側はヒット領域に入らない。
    @Test func blankAroundBarReachesButton() throws {
        let (harness, content, button) = try laidOutBar(spacing: 8, bottom: 15)
        defer { harness.tearDown() }
        let frame = button.convert(button.bounds, to: content)
        let body = content.postBody.convert(content.postBody.textFrame, to: content)

        #expect(hit(content, button: button, y: body.maxY + 0.5) === button)
        #expect(hit(content, button: button, y: frame.midY + 21) === button)
        #expect(hit(content, button: button, y: body.maxY - 0.5) !== button)
        #expect(hit(content, button: button, y: content.bounds.maxY + 1) !== button)
        #expect(button.point(inside: button.convert(CGPoint(x: frame.midX, y: frame.midY + 21), from: content), with: nil), "指を離す位置をボタンの外と扱うと、タップしたことになりません")
    }

    /// アクションバーを本文より上に間隔なしで配置しても、ヒット領域を本文に重ねない。リンクのない本文はタッチを受けないため、重ねると本文の選択でボタンが反応してしまう。
    @Test func hitSpaceStopsAtNeighbouringParts() {
        let bar = CGRect(x: 0, y: 100, width: 300, height: 20)
        let body = CGRect(x: 0, y: 120, width: 300, height: 200)
        let name = CGRect(x: 0, y: 70, width: 300, height: 20)
        let beside = CGRect(x: 310, y: 0, width: 40, height: 400)
        let space = PostContentView.hitSpace(around: bar, among: [body, name, beside], in: CGRect(x: 0, y: 0, width: 350, height: 400))
        #expect(space == .init(above: 10, below: 0))
        // 重なる部品がなければ、行の端まで。
        #expect(PostContentView.hitSpace(around: bar, among: [beside], in: CGRect(x: 0, y: 0, width: 350, height: 400)) == .init(above: 100, below: 280))
    }

    /// ボタン上で指を止めてから動かしてもスクロールに切り替わる。ヒット領域を余白まで広げているため、切り替わらないと余白から始めたスクロールが効かなくなる。
    @Test func draggingFromButtonScrolls() throws {
        let (harness, _, button) = try laidOutBar(spacing: 8, bottom: 15)
        defer { harness.tearDown() }

        #expect(harness.viewController.collectionView.touchesShouldCancel(in: button))
    }

    /// 余白が広くても、ヒット領域の高さはアイコンの中心から上下22ptまでにする。
    @Test func reachStopsAtMinimumTapTarget() throws {
        let (harness, content, button) = try laidOutBar(spacing: 40, bottom: 40)
        defer { harness.tearDown() }
        let frame = button.convert(button.bounds, to: content)

        #expect(hit(content, button: button, y: frame.midY - 21) === button)
        #expect(hit(content, button: button, y: frame.midY + 21) === button)
        #expect(hit(content, button: button, y: frame.midY - 23) !== button)
        #expect(hit(content, button: button, y: frame.midY + 23) !== button)
    }

    /// ボタンは、アイコンの左もヒット領域に入る。境目をアイコンの左端から左へずらし、アイコンの少し左を選択して左隣の操作にならないようにする。
    @Test func buttonReachesLeftOfIcon() throws {
        let (harness, content, first) = try laidOutBar(spacing: 8, bottom: 15)
        defer { harness.tearDown() }
        let bar = try #require(content.postBody.actionBar)
        let second = try #require(bar.shownButtons.dropFirst().first)
        let reach = try #require(bar.content?.leadingHitReach)
        let frame = second.convert(second.bounds, to: content)
        #expect(reach > 2)

        #expect(content.hitTest(CGPoint(x: frame.minX - reach + 1, y: frame.midY), with: nil) === second)
        #expect(content.hitTest(CGPoint(x: frame.minX - reach - 1, y: frame.midY), with: nil) === first)
        let body = content.postBody.convert(content.postBody.textFrame, to: content)
        #expect(frame.minY - body.maxY > 1)
        #expect(content.hitTest(CGPoint(x: frame.minX - reach + 1, y: (body.maxY + frame.minY) / 2), with: nil) === second, "上の空きでも同じ境目にします")
    }

    /// 先頭のボタンは、バーの外の余白へ同じだけ広げる。
    @Test func firstButtonReachesOutsideBar() throws {
        let (harness, content, first) = try laidOutBar(spacing: 8, bottom: 15)
        defer { harness.tearDown() }
        let reach = try #require(content.postBody.actionBar?.content?.leadingHitReach)
        let frame = first.convert(first.bounds, to: content)

        #expect(content.hitTest(CGPoint(x: frame.minX - reach + 1, y: frame.midY), with: nil) === first)
        #expect(content.hitTest(CGPoint(x: frame.minX - reach - 1, y: frame.midY), with: nil) !== first)
    }

    /// 等分したフレームは、浮動小数点の誤差だけわずかに離れることがある。その境界の点もボタンが受ける。
    @Test func boundaryBetweenButtonsReachesButton() {
        let items = StatusMenuItem.allCases.prefix(5)
        let buttons = items.map { PostActionBarButton(item: .status($0), title: "", symbolName: "star", count: nil, isOn: false, tint: .none, isAvailable: true) }
        let bar = PostActionBarView()
        bar.apply(PostActionBarContent(buttons: buttons, iconSize: 18, padding: 6, countFont: .systemFont(ofSize: 13), lightFavouriteIsYellow: false, leadingHitReach: 9, statusID: nil))
        // この幅で、2つ目の右端が113.0、3つ目の左端が113.00000000000001になる。
        bar.frame = CGRect(x: 0, y: 0, width: 282.5, height: 30)
        bar.layoutIfNeeded()

        for button in bar.shownButtons.dropFirst() {
            #expect(bar.hitTest(CGPoint(x: button.frame.minX.nextDown, y: 15), with: nil) is PostActionBarButtonView)
            #expect(bar.hitTest(CGPoint(x: button.frame.minX.rounded(), y: 15), with: nil) is PostActionBarButtonView)
        }
    }

    /// ボタンが多くて幅が狭いときは、拡張するヒット領域をアイコン左右の余白の半分までにとどめる。そうしないと、アイコンの右側がほぼ右隣のボタンの領域になってしまう。
    @Test func reachStopsAtHalfOfBlankBesideIcon() throws {
        let items = PostActionBarItem.allCases.prefix(10)
        let buttons = items.map { PostActionBarButton(item: $0, title: "", symbolName: "star", count: nil, isOn: false, tint: .none, isAvailable: true) }
        let bar = PostActionBarView()
        bar.apply(PostActionBarContent(buttons: buttons, iconSize: 14, padding: 6, countFont: .systemFont(ofSize: 13), lightFavouriteIsYellow: false, leadingHitReach: 7, statusID: nil))
        bar.frame = CGRect(x: 0, y: 0, width: 220, height: 26)
        bar.layoutIfNeeded()
        let shown = bar.shownButtons
        try #require(shown.count == 10)
        let icon = try #require(bar.iconFrames(in: bar).dropFirst().first)
        let blank = shown[1].frame.maxX - icon.maxX
        try #require(blank > 2 && blank < 14)

        #expect(bar.hitTest(CGPoint(x: icon.minX - blank / 2 + 0.5, y: 13), with: nil) === shown[1])
        #expect(bar.hitTest(CGPoint(x: icon.minX - blank / 2 - 0.5, y: 13), with: nil) === shown[0])
        #expect(bar.hitTest(CGPoint(x: icon.maxX + blank / 2 - 0.5, y: 13), with: nil) === shown[1])
    }

    /// 「外観」の「投稿」のプレビューサンプル上のボタンは、選択しても何もしない。
    @Test func previewButtonsDoNothing() throws {
        let configuration = PostContentConfiguration.withActionBarPress()
        #expect(TimelineViewController.keepingPreviewActions(configuration).onActionBarPress == nil)
    }

    /// 閉じる途中に同じ投稿を再描画したら、閉じる前のスナップショットを外す。残すと、新しい中身の手前に古い中身が見える。
    @Test func redrawWhileClosingRemovesSnapshot() throws {
        let (harness, statuses) = try harness()
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        harness.viewController.toggleActionBar(for: id)
        let cell = try #require(harness.visibleCell(of: id) as? TimelineCell)
        CATransaction.flush()
        harness.viewController.toggleActionBar(for: id)
        #expect(cell.isShowingShrinkSnapshot)

        harness.viewController.reconfigure([id])

        #expect(!cell.isShowingShrinkSnapshot)
    }

    /// 長押しして出すメニューは、ブーストとお気に入りのボタンにだけ付け、投稿のメニューと同じ組み方で組む。
    @Test func longPressMenusOnlyOnReblogAndFavourite() throws {
        let (harness, statuses) = try harness(replacing: 10, with: { base in
            Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, favouritesCount: 3)
        }, items: [.status(.reply), .status(.favourite), .menu])
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        #expect(harness.viewController.actionBarLongPressTarget(for: .status(.reply), id: id) == nil)
        #expect(harness.viewController.actionBarLongPressTarget(for: .menu, id: id) == nil)
        let menu = try #require(harness.viewController.actionBarLongPressTarget(for: .status(.favourite), id: id)?.menu())
        #expect(menu.children.flatMap { ($0 as? UIMenu)?.children ?? [$0] }.map(\.title) == ["お気に入りした人"])
    }
}

private extension PostContentConfiguration {
    /// ボタンを選択したときの処理を付けた、見本の投稿の中身。
    @MainActor
    static func withActionBarPress() -> PostContentConfiguration {
        let timeline = TimelineViewController(texts: .home, settings: AppDependencies.settings, refresh: { nil })
        let status = StatusFactory.make(count: 1, startingAt: 1_000)[0]
        var configuration = timeline.contentConfiguration(for: status, base: .cell())
        configuration.onActionBarPress = { _, _ in }
        return configuration
    }
}

/// アクションバーのボタンに添える件数の出し方。
@MainActor
@Suite(.scratch, .failureState)
struct PostActionBarCountFitTests {
    private func bar(width: CGFloat, items: [PostActionBarItem]) -> PostActionBarView {
        let status = Status(
            id: "1",
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil),
            content: "<p>a</p>",
            spoilerText: "",
            url: nil,
            favouritesCount: 7_777,
            reblogsCount: 8_888,
            repliesCount: 9_999
        )
        let view = PostActionBarView(frame: CGRect(x: 0, y: 0, width: width, height: 40))
        view.apply(PostActionBarContent(
            buttons: PostActionBarButton.buttons(for: status, items: items, showsCounts: true) { _ in true },
            iconSize: 16,
            padding: 8,
            countFont: .preferredFont(forTextStyle: .subheadline),
            lightFavouriteIsYellow: false,
            leadingHitReach: 8,
            statusID: status.id
        ))
        view.layoutIfNeeded()
        return view
    }

    /// フォントを縮小しても収まらないボタンでは、途切れた数字を見せないよう件数を表示しない。VoiceOverでは件数を読み上げる。
    @Test func hidesCountsThatDoNotFit() {
        let items: [PostActionBarItem] = [.status(.reply), .status(.reblog), .status(.favourite), .status(.bookmark), .status(.quote), .status(.share), .status(.copyLink), .menu]
        let view = bar(width: 300, items: items)
        #expect(view.countFrames(in: view).isEmpty)
        #expect(view.shownButtons.first?.accessibilityValue == "9,999件")
    }

    /// 入るボタンでは件数を出す。
    @Test func showsCountsThatFit() {
        let view = bar(width: 340, items: PostActionBarItem.defaultLayout.actionBarItems)
        #expect(view.countFrames(in: view).count == 3)
    }
}
