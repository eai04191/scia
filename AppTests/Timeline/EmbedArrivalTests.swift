import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// リンクカードから、読み込み完了したXの投稿カードへ切り替わるときの見え方。
@Suite(.scratch, .failureState)
@MainActor
struct EmbedArrivalTests {
    private func card() throws -> LinkCardView.Content {
        let url = try #require(URL(string: "https://x.com/dummy/status/1"))
        return LinkCardView.Content(card: .link(url), padding: 10, transitionDuration: 0.4, thumbnailSide: .left, typography: .standard, titleText: AppearanceSource.defaults().text(AppearanceTexts.linkCardTitle), detailText: AppearanceSource.defaults().text(AppearanceTexts.linkCardDetail))
    }

    private func embed() -> EmbeddedPostView.Content {
        EmbeddedPostView.Content(
            id: "x-1",
            avatarSize: 20,
            text: NSAttributedString(string: "届いたXの投稿"),
            openActionName: "開く",
            padding: NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10),
            innerSpacing: 8,
            layout: .standard,
            levelSpacing: [:],
            transitionDuration: 0.4
        )
    }

    private func body(statusID: Status.ID, card: LinkCardView.Content?, embed: EmbeddedPostView.Content?) -> PostBodyContent {
        var content = PostBodyContent(text: NSAttributedString(string: "本文 x.com/dummy/status/1"), mediaSpacing: 8)
        content.card = card
        content.cardSpacing = 8
        content.embed = embed
        content.embedSpacing = 8
        content.statusID = statusID
        return content
    }

    private func window(showing view: UIView) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.makeKeyAndVisible()
        window.addSubview(view)
        view.frame = CGRect(x: 0, y: 100, width: 328, height: 400)
        return window
    }

    /// カードが画面に描画されるまで待つ。描画前はスナップショットを取得できないため。
    private func waitUntilDrawn(_ view: PostBodyView) async throws {
        view.layoutIfNeeded()
        try await waitUntil { view.linkCard?.snapshotView(afterScreenUpdates: false) != nil }
    }

    /// 同じ投稿のリンクカードがXの投稿カードに切り替わったら、リンクカードをアニメーションなしで即座に消さず、元の位置にスナップショットを残してフェードアウトさせる。
    /// Xの投稿カードは透明からフェードインさせる。
    @Test func cardStaysWhileEmbedFadesIn() async throws {
        let view = PostBodyView(mediaImages: .offline, avatarImages: .offline)
        let window = try window(showing: view)
        defer { window.isHidden = true }
        view.apply(body(statusID: "1", card: try card(), embed: nil))
        try await waitUntilDrawn(view)
        let cardFrame = try #require(view.linkCard?.frame)

        view.apply(body(statusID: "1", card: try card(), embed: embed()))
        view.layoutIfNeeded()

        #expect(view.linkCard == nil)
        let leaving = try #require(view.leavingCardSnapshot, "切り替わったカードのスナップショットを残していません")
        #expect(leaving.superview === view)
        #expect(leaving.frame == cardFrame)
        #expect(try #require(view.embed).alpha == 0)
    }

    /// フェードインの途中で同じ投稿が再描画されても（絵文字の読み込み完了など）、Xの投稿カードの不透明度をアニメーションなしで1にしない。
    @Test func redrawingSameStatusKeepsEmbedFading() async throws {
        let view = PostBodyView(mediaImages: .offline, avatarImages: .offline)
        let window = try window(showing: view)
        defer { window.isHidden = true }
        view.apply(body(statusID: "1", card: try card(), embed: nil))
        try await waitUntilDrawn(view)
        view.apply(body(statusID: "1", card: try card(), embed: embed()))

        view.apply(body(statusID: "1", card: try card(), embed: embed()))

        #expect(try #require(view.embed).alpha == 0)
        #expect(view.leavingCardSnapshot != nil)
    }

    /// 入れ替えの途中に注意書きを閉じたら、リンクカードのスナップショットを残さない。Xの投稿カードもリンクカードも隠れるため。
    @Test func collapsingSpoilerDropsLeavingCard() async throws {
        let view = PostBodyView(mediaImages: .offline, avatarImages: .offline)
        let window = try window(showing: view)
        defer { window.isHidden = true }
        view.apply(body(statusID: "1", card: try card(), embed: nil))
        try await waitUntilDrawn(view)
        view.apply(body(statusID: "1", card: try card(), embed: embed()))
        #expect(view.leavingCardSnapshot != nil)

        var collapsed = body(statusID: "1", card: try card(), embed: embed())
        collapsed.spoiler = PostBodyContent.Spoiler(text: NSAttributedString(string: "注意"), isCollapsed: true, padding: 8, bodySpacing: 8, buttonFont: .preferredFont(forTextStyle: .footnote), buttonSpacing: 4, cornerRadius: 8)
        view.apply(collapsed)

        #expect(view.leavingCardSnapshot == nil)
        #expect(view.embed == nil)
    }

    /// 再利用されたセルで別の投稿に切り替わったら、前の投稿のリンクカードのスナップショットを残さず、Xの投稿カードも即座に表示する。
    @Test func reuseForAnotherStatusDropsLeavingCard() async throws {
        let view = PostBodyView(mediaImages: .offline, avatarImages: .offline)
        let window = try window(showing: view)
        defer { window.isHidden = true }
        view.apply(body(statusID: "1", card: try card(), embed: nil))
        try await waitUntilDrawn(view)
        view.apply(body(statusID: "1", card: try card(), embed: embed()))
        #expect(view.leavingCardSnapshot != nil)

        view.apply(body(statusID: "2", card: nil, embed: embed()))

        #expect(view.leavingCardSnapshot == nil)
        #expect(try #require(view.embed).alpha == 1)
    }
}

/// Xの投稿の読み込みが完了して行が伸びるときの、タイムラインの行の位置。docs/vision.mdの「タイムラインの動き」のとおり、見えている行は下の行ごと動かして伸ばし、
/// 上端が表示領域より上にある行は、下の行を動かさずに上へ伸ばす。
@Suite(.scratch, .failureState)
@MainActor
struct XPostArrivalScrollTests {
    private func linking(_ base: Status, to id: String) -> Status {
        let link = "https://x.com/dummy/status/\(id)"
        return Status(id: base.id, createdAt: base.createdAt, account: base.account, content: #"<p>Xの投稿 <a href="\#(link)">\#(link)</a></p>"#, spoilerText: "", url: nil)
    }

    private func post(_ id: String) throws -> XPost {
        XPost(
            id: id,
            url: try #require(URL(string: "https://x.com/dummy/status/\(id)")),
            authorName: "ダミー",
            authorScreenName: "dummy",
            text: .plain(String(repeating: "届いたXの投稿の本文。", count: 8), emojis: [])
        )
    }

    private func harness(with statuses: [Status]) throws -> (TimelineHarness, XPostStore) {
        let harness = try TimelineHarness()
        harness.settings.expandsXPosts = true
        let store = XPostStore(retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _ in throw URLError(.notConnectedToInternet) }
        store.reserve(id: "7")
        harness.viewController.xPosts = store
        harness.setStatuses(statuses)
        return (harness, store)
    }

    /// 引用パーツを配置しないレイアウトでは、Xの投稿を読み終えてもカードを作らない。カードを置く場所がないので、作るとリンクカードだけが隠れる。
    @Test func xPostIsNotEmbeddedWithoutQuotePart() throws {
        var statuses = StatusFactory.make(count: 3, startingAt: 1_000)
        statuses[1] = linking(statuses[1], to: "7")
        let (harness, store) = try harness(with: statuses)
        defer { harness.tearDown() }
        store.deliver(try post("7"))
        #expect(harness.viewController.contentConfiguration(for: statuses[1], base: .cell()).embed != nil)
        harness.settings.removeFromLayout(.quote)
        #expect(harness.viewController.contentConfiguration(for: statuses[1], base: .cell()).embed == nil)
    }

    /// 上端が表示領域より上にある行が伸びたら、伸びた分は表示領域の上へ出し、下の行は動かさない。
    @Test func rowAboveTopGrowsUpward() throws {
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        statuses[10] = linking(statuses[10], to: "7")
        let (harness, store) = try harness(with: statuses)
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        try harness.scroll(to: id, at: .top)
        harness.collectionView.contentOffset.y += 20
        harness.collectionView.layoutIfNeeded()
        let y = try #require(harness.windowMinY(of: id))
        let height = try #require(harness.visibleCell(of: id)?.frame.height)
        let below = TimelineViewController.ItemID.status(statuses[11].id)
        let belowY = try #require(harness.windowMinY(of: below))
        let belowCell = try #require(harness.visibleCell(of: below))

        store.deliver(try post("7"))
        harness.viewController.applyXPost(id: "7")

        let grown = try #require(harness.visibleCell(of: id)?.frame.height) - height
        #expect(grown > 0, "Xの投稿カードに切り替わって行が伸びていません")
        #expect(try abs(#require(harness.windowMinY(of: id)) - (y - grown)) < 0.5, "伸びた分が上へ出ていません")
        #expect(try abs(#require(harness.windowMinY(of: below)) - belowY) < 0.5, "下の行が動きました")
        #expect(belowCell.layer.animationKeys()?.contains { $0.hasPrefix("rowShift") } != true, "動かない下の行にアニメーションを付けています")
        #expect(harness.visibleCell(of: id)?.layer.mask == nil, "上へ伸びた行をマスクしています")
        // 伸びた行を、伸びた分だけ下から滑らせると、伸びた中身が下の行に重なって見える。
        #expect(harness.visibleCell(of: id)?.layer.animationKeys()?.contains { $0.hasPrefix("rowShift") } != true, "上へ伸びた行そのものを動かしました")
    }

    /// 見えている行が大きく伸びて、下の複数行が表示領域の外へ押し出されるときは、押し出される行をアニメーションなしで消さず、
    /// 再描画前のスナップショットを動かして画面外へ送り出す。
    @Test func largeGrowthSendsOutEveryPushedRow() async throws {
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        statuses[10] = linking(statuses[10], to: "7")
        let (harness, store) = try harness(with: statuses)
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        try harness.scroll(to: id, at: .top)
        harness.collectionView.layoutIfNeeded()
        // 描画前の行はスナップショットを取得できないため、描画されるのを待つ。
        try await waitUntil { harness.collectionView.visibleCells.allSatisfy { $0.snapshotView(afterScreenUpdates: false) != nil } }
        let before = Set(harness.collectionView.visibleCells.map(ObjectIdentifier.init))

        let long = XPost(
            id: "7",
            url: try #require(URL(string: "https://x.com/dummy/status/7")),
            authorName: "ダミー",
            authorScreenName: "dummy",
            text: .plain(String(repeating: "とても長いXの投稿の本文。", count: 80), emojis: [])
        )
        store.deliver(long)
        harness.viewController.applyXPost(id: "7")
        harness.collectionView.layoutIfNeeded()

        let pushedOut = before.subtracting(harness.collectionView.visibleCells.map(ObjectIdentifier.init))
        #expect(pushedOut.count >= 2, "複数の行が押し出される条件になっていません")
        let sentOut = harness.collectionView.subviews.filter { !($0 is UICollectionViewCell) && $0.layer.animation(forKey: "rowShiftEnd") != nil }
        #expect(sentOut.count >= pushedOut.count, "押し出された行のスナップショットを動かしていません")
        // 切り替わったリンクカードのスナップショットは、本文側でフェードアウトして除去する。新しく現れたコンポーネントとしてクリッピングすると、見えていたスナップショットが最初のフレームで隠れてしまう。
        let leaving = try #require((harness.visibleCell(of: id)?.contentView as? PostContentView)?.postBody.leavingCardSnapshot, "切り替わったカードのスナップショットを残していません")
        #expect(leaving.layer.mask == nil, "フェードアウトして消すカードのスナップショットをマスクしています")
    }

    /// 横並びを含むレイアウトでXの投稿を読み込み終えた行。投稿を配置して読み込み終えるまでを済ませ、その行のセルを返す。
    private func arriveSideways(in layout: PostLayout) throws -> (TimelineHarness, UICollectionViewCell) {
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        statuses[10] = linking(statuses[10], to: "7")
        let harness = try TimelineHarness()
        harness.settings.expandsXPosts = true
        harness.settings.postLayout = layout
        let store = XPostStore(retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _ in throw URLError(.notConnectedToInternet) }
        store.reserve(id: "7")
        harness.viewController.xPosts = store
        harness.setStatuses(statuses)
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        try harness.scroll(to: id, at: .centeredVertically)
        store.deliver(try post("7"))
        harness.viewController.applyXPost(id: "7")
        harness.collectionView.layoutIfNeeded()
        return (harness, try #require(harness.visibleCell(of: id)))
    }

    /// 引用パーツを本文の左に置くレイアウトで、Xの投稿カードが現れて本文が右へずれたら、本文を前の位置から横にも動かし、
    /// カードは、右へずれていく本文の左端に合わせて横に広げて見せる。
    @Test func partsMovedSidewaysAreAnimatedSideways() throws {
        let (harness, cell) = try arriveSideways(in: PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .level(.s2), children: [
            .part(.quote, length: .fixed(120)),
            .stack(.vertical, gap: .level(.s3), [.stack(.vertical, gap: .level(.s2), [.part(.name), .part(.body)]), .part(.linkCard)]),
        ]))))
        defer { harness.tearDown() }
        let views = cell.contentView.descendants(of: UIView.self)
        let sideways = views.contains { view in
            (view.layer.animationKeys() ?? []).filter { $0.hasPrefix("rowShift") }.contains { key in
                ((view.layer.animation(forKey: key) as? CABasicAnimation)?.fromValue as? CGPoint).map { abs($0.x) > 0.5 } == true
            }
        }
        #expect(sideways, "横にずれたパーツを横に動かしていません")
        let embed = try #require(views.first { $0 is EmbeddedPostView && !$0.isHidden })
        let start = (embed.layer.mask?.animation(forKey: TimelineViewController.partRevealName) as? CABasicAnimation)?.fromValue as? CGPoint
        #expect((start?.x ?? 0) < -0.5, "現れたカードを横に広げていません: \(String(describing: start))")
    }

    /// 左のリンクカードがXの投稿カードに切り替わって消え、右の列が左へ広がったら、広がったパーツを前の幅から広げて見せる。
    @Test func partsWidenedSidewaysAreRevealedFromTheirOldWidth() throws {
        let (harness, cell) = try arriveSideways(in: PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .level(.s2), children: [
            .part(.linkCard, length: .fixed(120)),
            .stack(.vertical, gap: .level(.s3), [.stack(.vertical, gap: .level(.s2), [.part(.name), .part(.body)]), .part(.quote)]),
        ]))))
        defer { harness.tearDown() }
        let widened = cell.contentView.descendants(of: UIView.self).contains { view in
            guard let reveal = view.layer.mask?.animation(forKey: TimelineViewController.partRevealName) as? CABasicAnimation,
                  let start = reveal.fromValue as? CGPoint else { return false }
            return start.x < -0.5
        }
        #expect(widened, "横に広がったパーツを前の幅から広げていません")
    }

    /// 注意書きを開いて本文を縦方向に表示している途中に、左のリンクカードがXの投稿カードに切り替わって消え、本文が横にも広がったら、
    /// 現在見えている本文の下端から表示し続ける。展開方向が変わったフレームで見えている範囲を読み違えると、未表示の本文が一度に表示されてしまう。
    @Test func widthGrowthWhileRevealingContinuesFromVisibleBottom() async throws {
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let link = "https://x.com/dummy/status/7"
        let base = statuses[10]
        statuses[10] = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: "<p>" + String(repeating: "注意書きの下の本文。", count: 12) + #" <a href="\#(link)">\#(link)</a></p>"#, spoilerText: "注意書き", url: nil)
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.settings.expandsXPosts = true
        // 0.1秒進めたところをアニメーションの途中として見るため、開閉の時間をそれより長くする。
        harness.tuning.setValue(0.4, for: TuningCatalog.longBodyExpandDuration)
        harness.settings.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .level(.s2), children: [
            .part(.linkCard, length: .fixed(120), visibility: .spoilerOpened),
            .stack(.vertical, gap: .level(.s3), [.stack(.vertical, gap: .level(.s2), [.part(.name), .part(.spoiler)]), .part(.body, visibility: .spoilerOpened), .part(.quote, visibility: .spoilerOpened)]),
        ])))
        let store = XPostStore(retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _ in throw URLError(.notConnectedToInternet) }
        store.reserve(id: "7")
        harness.viewController.xPosts = store
        harness.setStatuses(statuses)
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        try harness.scroll(to: id, at: .centeredVertically)
        let clock = LayerClock(freezing: harness.window.layer)

        harness.viewController.toggleSpoiler(of: statuses[10], keeping: id)
        try await clock.advance(by: 0.1)
        let body = try #require(harness.visibleCell(of: id)?.contentView as? PostContentView).postBody
        let text = try #require(body.subviews.first { $0 is LinkLabel }, "本文がありません")
        let shown = try #require(text.layer.mask?.presentation(), "本文をマスクして表示していません")
        let visibleBottom = shown.frame.maxY
        let width = text.bounds.width
        #expect(visibleBottom < text.bounds.height - 1, "アニメーションの途中なのに、本文が全部見えています")

        store.deliver(try post("7"))
        harness.viewController.applyXPost(id: "7")
        harness.collectionView.layoutIfNeeded()

        #expect(text.bounds.width > width + 0.5, "本文が横に広がっていません")
        let mask = try #require(text.layer.mask, "広がった本文をマスクしていません")
        let start = try #require((mask.animation(forKey: TimelineViewController.partRevealName) as? CABasicAnimation)?.fromValue as? CGPoint, "広がった本文をマスクして表示していません")
        #expect(abs(start.y + mask.bounds.height - visibleBottom) < 1, "展開方向が変わったフレームで、本文の見える下端が\(visibleBottom)ptから\(start.y + mask.bounds.height)ptへ飛んでいます")
    }

    /// 見えている行が伸びたら、上の行は動かさず、下の行を伸びた分だけ押し下げる。
    @Test func visibleRowPushesRowsBelow() throws {
        var statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        statuses[10] = linking(statuses[10], to: "7")
        let (harness, store) = try harness(with: statuses)
        defer { harness.tearDown() }
        let id = TimelineViewController.ItemID.status(statuses[10].id)
        let above = TimelineViewController.ItemID.status(statuses[9].id)
        let below = TimelineViewController.ItemID.status(statuses[11].id)
        try harness.scroll(to: id, at: .centeredVertically)
        let aboveY = try #require(harness.windowMinY(of: above))
        let y = try #require(harness.windowMinY(of: id))
        let belowY = try #require(harness.windowMinY(of: below))
        let height = try #require(harness.visibleCell(of: id)?.frame.height)

        store.deliver(try post("7"))
        harness.viewController.applyXPost(id: "7")
        harness.collectionView.layoutIfNeeded()

        let grown = try #require(harness.visibleCell(of: id)?.frame.height) - height
        #expect(grown > 0, "Xの投稿のカードに替わって行が伸びていません")
        #expect(harness.windowMinY(of: above) == aboveY)
        #expect(harness.windowMinY(of: id) == y)
        #expect(try abs(#require(harness.windowMinY(of: below)) - (belowY + grown)) < 0.5)
    }
}
