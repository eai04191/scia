import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// 添付ファイルのサムネイルの並べ方と、閲覧注意のぼかしを確かめる。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct TimelineMediaTests {
    private func image(_ id: String, width: Int, height: Int, description: String? = nil) -> MediaAttachment {
        MediaAttachment(
            id: id,
            type: .image,
            url: URL(string: "https://files.example.social/original/\(id).png"),
            previewUrl: URL(string: "https://files.example.social/small/\(id).png"),
            description: description,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: width, height: height)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
    }

    /// 読みに行ったURLを記録し、すべて失敗として扱う。
    private final class FetchLog: Sendable {
        private let urls = Mutex<[URL]>([])

        var fetched: [URL] { urls.withLock { $0 } }

        @MainActor func makeStore() -> MediaImageStore<UIImage> {
            MediaImageStore(files: .temporary()) { [self] url, _ in
                urls.withLock { $0.append(url) }
                throw URLError(.notConnectedToInternet)
            }
        }
    }

    private func withMedia(_ base: Status, _ attachments: [MediaAttachment], sensitive: Bool = false, spoilerText: String = "") -> Status {
        Status(
            id: base.id,
            createdAt: base.createdAt,
            account: base.account,
            content: base.content,
            spoilerText: spoilerText,
            url: nil,
            mediaAttachments: attachments,
            sensitive: sensitive
        )
    }

    private func mediaGrid(in harness: TimelineHarness, of id: Status.ID) -> MediaGridView? {
        (harness.visibleCell(of: .status(id))?.contentView as? PostContentView)?.mediaGrid
    }

    /// 本文の右に重ねた写真では、見ていた添付ファイルの写真へ閉じる。4枚目以降は3枚目の写真の位置にあるものとし、
    /// 3枚目の写真のビューを4枚目以降の表示に使わせない。奥の写真へ戻るときは、手前の写真を複製のさらに手前に重ねさせ、
    /// ビューアが画像を動かす間は写真のフチごと隠す。
    @Test func stackedPhotosAreSourcesOfTheirOwnAttachments() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let attachments = (1...5).map { image("\($0)", width: 400, height: 300) }
        let grid = MediaGridView(store: .offline)
        grid.frame = CGRect(x: 20, y: 200, width: 64, height: 64)
        harness.viewController.view.addSubview(grid)
        var content = MediaGridView.Content(attachments: attachments, cover: nil, tallestAspectRatio: 0.75, thumbnailPolicy: .offline, spacing: 4)
        content.arrangement = .stack(side: 64)
        grid.apply(content)
        grid.layoutIfNeeded()

        let first = try #require(grid.tile(for: "1"))
        let second = try #require(grid.tile(for: "2"))
        let third = try #require(grid.tile(for: "3"))
        #expect(first !== second && second !== third && first !== third)
        #expect(grid.tile(for: "4") === third && grid.tile(for: "5") === third, "4枚目より後ろを3枚目の写真へ戻していません")
        #expect(first.showsAttachment("1") && second.showsAttachment("2") && third.showsAttachment("3"))
        #expect(!third.showsAttachment("4"), "3枚目の写真の画像を4枚目の下地に使わせています")
        #expect(second.overlappingViews.contains { first.isDescendant(of: $0) }, "2枚目へ戻るとき、手前の写真を重ねていません")

        let photo = try #require(first.superview)
        first.isConcealedForViewer = true
        #expect(photo.layer.mask != nil, "写真のフチを残しています")
        first.isConcealedForViewer = false
        #expect(photo.layer.mask == nil)
    }

    /// 本文の右に重ねた写真は、投稿のIDで置き方をばらつかせる。同じ投稿はどの行で描いても同じ形に、違う投稿は違う形にする。
    /// 「写真を傾ける」がオフなら、ばらつかせても傾けない。
    @Test func stackedPhotosVaryByPost() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let attachments = (1...3).map { image("\($0)", width: 400, height: 300) }
        func photoTransforms(seed: String, tilts: Bool = true) throws -> [CGAffineTransform] {
            let grid = MediaGridView(store: .offline)
            grid.frame = CGRect(x: 20, y: 200, width: 64, height: 64)
            harness.viewController.view.addSubview(grid)
            defer { grid.removeFromSuperview() }
            var content = MediaGridView.Content(attachments: attachments, cover: nil, tallestAspectRatio: 0.75, thumbnailPolicy: .offline, spacing: 4)
            content.arrangement = .stack(side: 64)
            content.stackSeed = seed
            content.tiltsStack = tilts
            grid.apply(content)
            grid.layoutIfNeeded()
            return try ["1", "2", "3"].map { try #require(grid.tile(for: $0)?.superview).transform }
        }
        #expect(try photoTransforms(seed: "100") == photoTransforms(seed: "100"), "同じ投稿で形が変わりました")
        let shapes = try (0..<5).map { try photoTransforms(seed: "\(200 + $0)").map { "\($0)" } }
        #expect(Set(shapes).count > 1, "投稿が違っても同じ形です")
        // 「写真を傾ける」をオフにすると、どの投稿でもどの写真もまっすぐに置く。
        for index in 0..<5 {
            #expect(try photoTransforms(seed: "\(200 + index)", tilts: false).allSatisfy { $0.b == 0 && $0.c == 0 }, "傾けない設定で傾いています")
        }
    }

    /// 「写真を傾ける」がオフなら、4枚目までをまっすぐ、奥へ行くほど同じ割合ずつ小さくして、同じ幅ずつ下からのぞかせる。左右にはずらさない。
    /// 奥の写真は中身を描かず、奥ほど暗くする。5枚目より後ろは4枚目の写真の位置にあるものとし、ビューアはそこへ戻す。
    @Test func straightPhotosPeekBelowEvenly() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let attachments = (1...5).map { image("\($0)", width: 400, height: 300) }
        let grid = MediaGridView(store: .offline)
        grid.frame = CGRect(x: 20, y: 200, width: 64, height: 64)
        harness.viewController.view.addSubview(grid)
        var content = MediaGridView.Content(attachments: attachments, cover: nil, tallestAspectRatio: 0.75, thumbnailPolicy: .offline, spacing: 4)
        content.arrangement = .stack(side: 64)
        content.stackSeed = "1"
        content.tiltsStack = false
        grid.apply(content)
        grid.layoutIfNeeded()

        let photos = try (1...4).map { try #require(grid.tile(for: "\($0)")?.superview) }
        #expect(Set(photos.map(ObjectIdentifier.init)).count == 4, "4枚目まで描いていません")
        #expect(grid.tile(for: "5") === grid.tile(for: "4"), "5枚目を4枚目の写真へ戻していません")
        #expect(photos.allSatisfy { $0.transform.b == 0 && $0.transform.c == 0 }, "傾いています")
        let widths = photos.map(\.frame.width)
        #expect(zip(widths, widths.dropFirst()).allSatisfy { $1 < $0 }, "奥ほど小さくなっていません: \(widths)")
        #expect(photos.allSatisfy { abs($0.center.x - photos[0].center.x) < 0.01 }, "左右にずれています")
        let peeks = zip(photos, photos.dropFirst()).map { $1.frame.maxY - $0.frame.maxY }
        #expect(peeks.allSatisfy { $0 > 0 && abs($0 - peeks[0]) < 0.01 }, "下から同じ幅ずつのぞいていません: \(peeks)")
        #expect(photos.allSatisfy { grid.bounds.insetBy(dx: -0.01, dy: -0.01).contains($0.frame) }, "正方形からはみ出しています")
        let photoViews = photos.compactMap { $0 as? StackedPhotoView }
        #expect(photoViews.count == 4)
        #expect(photoViews.first?.showsContent == true && photoViews.dropFirst().allSatisfy { !$0.showsContent }, "奥の写真の中身を描いています")
        let dimmings = photoViews.map(\.dimming)
        #expect(zip(dimmings, dimmings.dropFirst()).allSatisfy { $1 > $0 }, "奥ほど暗くなっていません: \(dimmings)")
    }

    /// バッジと再生アイコンは、手前の写真にだけ出す。奥の写真のものは、ビューアの開閉で手前の写真を隠している間に見える。
    @Test func onlyFrontPhotoIsDecorated() throws {
        let videos = (1...3).map { MediaAttachment(id: "\($0)", type: .video, url: nil, previewUrl: nil, description: "説明") }
        var content = MediaGridView.Content(attachments: videos, cover: nil, tallestAspectRatio: 0.75, thumbnailPolicy: .offline, spacing: 4)
        content.arrangement = .stack(side: 64)
        content.tiltsStack = true
        let stack = MediaPhotoStackView(store: .offline)
        stack.apply(content, coverAccessibilityLabel: "")

        let decorations = try videos.indices.map { try #require(stack.tile(at: $0)).decorationLayout.decoration }

        #expect(decorations.map(\.showsBadge) == [true, false, false])
        #expect(decorations.map(\.showsPlay) == [true, false, false])
    }

    /// サムネイルの高さは添付ファイルの縦横比で決まり、画像が届く前から確定している。
    @Test func gridHeightFollowsAttachmentAspectRatio() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 3, startingAt: 1_000)
        let status = withMedia(statuses[0], [image("1", width: 400, height: 200)])
        harness.setStatuses([status] + statuses.dropFirst())

        let grid = try #require(mediaGrid(in: harness, of: status.id))

        #expect(grid.bounds.width > 0)
        #expect(abs(grid.bounds.height - grid.bounds.width / 2) < 0.5)
        // 添付ファイルのない投稿には出さない。
        #expect(mediaGrid(in: harness, of: statuses[1].id) == nil)
    }

    /// Macでウィンドウの幅を変えると、タイムラインは幅の変化をアニメーションさせながら再レイアウトする。その際、初めて画面に入った行の写真までアニメーションに乗ると、
    /// サイズ0の左上から滑ってくるように見えていた。初めてレイアウトする行の中身は、アニメーションなしで配置する。
    /// 写真の高さは幅に比例するため、幅を狭めると行が低くなり、下から新しい行が画面に入る。
    @Test func rowsAppearingWhileWidthAnimatesPlaceMediaWithoutAnimation() throws {
        let harness = try TimelineHarness(size: CGSize(width: 900, height: 852))
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 40, startingAt: 1_000).map { withMedia($0, [image("\($0.id)", width: 400, height: 300)]) }
        harness.setStatuses(statuses)
        harness.collectionView.layoutIfNeeded()
        let before = Set(harness.collectionView.indexPathsForVisibleItems.compactMap { harness.viewController.itemIdentifier(at: $0) })

        UIView.animate(withDuration: 1) {
            harness.window.frame.size.width = 393
            harness.window.layoutIfNeeded()
        }

        let appeared = harness.collectionView.visibleCells.filter { cell in
            guard let id = harness.collectionView.indexPath(for: cell).flatMap({ harness.viewController.itemIdentifier(at: $0) }) else { return false }
            return !before.contains(id)
        }
        #expect(!appeared.isEmpty)
        for cell in appeared {
            let grid = try #require((cell.contentView as? PostContentView)?.mediaGrid)
            let tiles = grid.descendants(of: MediaTileView.self)
            #expect(!tiles.isEmpty)
            for tile in tiles {
                #expect(tile.layer.animationKeys() == nil, "\(tile.layer.animationKeys() ?? [])")
            }
        }
    }

    /// 閲覧注意の投稿と、注意書きのある投稿はぼかす。ぼかしを外しても行の高さは変わらない。
    @Test func sensitiveMediaIsCoveredUntilRevealedWithoutChangingHeight() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let sensitive = withMedia(statuses[0], [image("1", width: 300, height: 400)], sensitive: true)
        let spoiler = withMedia(statuses[1], [image("2", width: 300, height: 400)], spoilerText: "ネタバレ")
        harness.setStatuses([sensitive, spoiler] + statuses.dropFirst(2))
        let vc = harness.viewController

        #expect(vc.mediaContent(for: sensitive)?.isCovered == true)
        #expect(vc.mediaContent(for: spoiler)?.isCovered == true)
        // ぼかしを外す投稿のすぐ下の投稿。
        let below = spoiler.id
        let belowY = try #require(harness.windowMinY(of: .status(below)))
        let grid = try #require(mediaGrid(in: harness, of: sensitive.id))
        #expect(grid.content?.isCovered == true)

        vc.revealMedia(of: sensitive)

        #expect(mediaGrid(in: harness, of: sensitive.id)?.content?.isCovered == false)
        #expect(vc.mediaContent(for: spoiler)?.isCovered == true)
        #expect(harness.windowMinY(of: .status(below)) == belowY)
    }

    /// 閲覧注意のない投稿も、メニューから隠すとぼかす。ぼかしても行の高さは変わらず、ぼかしをタップすれば開く。
    @Test func hidingPlainMediaCoversItWithoutChangingHeight() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let plain = withMedia(statuses[0], [image("1", width: 300, height: 400)])
        harness.setStatuses([plain] + statuses.dropFirst())
        let vc = harness.viewController
        let below = statuses[1].id
        let belowY = try #require(harness.windowMinY(of: .status(below)))
        #expect(try #require(mediaGrid(in: harness, of: plain.id)).content?.isCovered == false)

        vc.hideMedia(of: plain)

        #expect(mediaGrid(in: harness, of: plain.id)?.content?.cover == .hidden)
        #expect(harness.windowMinY(of: .status(below)) == belowY)

        vc.revealMedia(of: plain)

        #expect(mediaGrid(in: harness, of: plain.id)?.content?.isCovered == false)
        #expect(harness.windowMinY(of: .status(below)) == belowY)
    }

    /// ほかの画面で隠した結果を受け取ると、その投稿の行をぼかし直す。隠した画面は、変えたあとの状態をセッションに渡す。
    @Test func mediaCoversChangedElsewhereAreApplied() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let plain = withMedia(statuses[0], [image("1", width: 300, height: 400)])
        harness.setStatuses([plain] + statuses.dropFirst())
        let vc = harness.viewController
        var shared: MediaCovers?
        vc.onChangeMediaCovers = { covers, _ in shared = covers }
        let below = statuses[1].id
        let belowY = try #require(harness.windowMinY(of: .status(below)))

        vc.hideMedia(of: plain)
        let hidden = try #require(shared)
        #expect(hidden.cover(for: plain, filterTitles: [], display: .hidesSensitive) == .hidden)
        vc.revealMedia(of: plain)
        #expect(mediaGrid(in: harness, of: plain.id)?.content?.isCovered == false)

        vc.applyMediaCovers(hidden, changed: plain)

        #expect(mediaGrid(in: harness, of: plain.id)?.content?.cover == .hidden)
        #expect(harness.windowMinY(of: .status(below)) == belowY)
    }

    /// 行の外でぼかしを描く部品へ、この画面の操作と、ほかの画面の操作のどちらでも変化を伝える。変わらなければ伝えない。
    @Test func mediaCoverUpdatesAreReportedOnlyWhenChanged() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let plain = withMedia(StatusFactory.make(count: 1, startingAt: 1_000)[0], [image("1", width: 300, height: 400)])
        harness.setStatuses([plain])
        let vc = harness.viewController
        var updates = 0
        vc.onUpdateMediaCovers = { updates += 1 }

        vc.hideMedia(of: plain)
        #expect(updates == 1)
        let hidden = vc.mediaCovers
        vc.revealMedia(of: plain)
        #expect(updates == 2)
        vc.applyMediaCovers(hidden, changed: plain)
        #expect(updates == 3)
        vc.applyMediaCovers(hidden, changed: plain)
        #expect(updates == 3)
    }

    /// 新着を上に挿入しても、サムネイルのある投稿を読んでいる位置が動かない。
    @Test func insertingAboveMediaKeepsAnchor() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000).enumerated().map { offset, status in
            offset.isMultiple(of: 3) ? withMedia(status, (0..<(offset % 5 + 1)).map { image("\(offset)-\($0)", width: 300 + $0 * 100, height: 400) }) : status
        }
        harness.setStatuses(statuses)
        let anchor = statuses[30].id
        try harness.scroll(to: .status(anchor), at: .centeredVertically)
        let before = try #require(harness.windowMinY(of: .status(anchor)))

        let arrivals = StatusFactory.make(count: 5, startingAt: 1_005).map { withMedia($0, [image("new-\($0.id)", width: 200, height: 800)]) }
        harness.setStatuses(arrivals + statuses)

        let after = try #require(harness.windowMinY(of: .status(anchor)))
        #expect(abs(after - before) < 0.01, "基準の投稿が\(after - before)pt動きました")
    }

    /// メンションでは投稿と同じく行の幅いっぱいに並べ、自分の投稿へのお気に入りやブーストの通知では、小さなサムネイルを1列に並べる。
    @Test func notificationMediaArrangementDependsOnKind() throws {
        let settings = AppSettings.isolated()
        let vc = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline)
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let status = withMedia(base, [image("1", width: 100, height: 100)])
        let actor = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: base.account.avatar)
        let side = settings.value(of: NotificationAppearanceCatalog.quotedThumbnailSize)

        let mention = MastodonNotification(id: "1", type: .mention, createdAt: Date(timeIntervalSince1970: 0), account: actor, status: status)
        let post = try #require(vc.contentConfiguration(for: mention, base: .cell()) as? PostContentConfiguration)
        #expect(post.media?.arrangement == .grid)

        for kind in [MastodonNotification.Kind.favourite, .reblog] {
            let notification = MastodonNotification(id: "1", type: kind, createdAt: Date(timeIntervalSince1970: 0), account: actor, status: status)
            let quoted = try #require(vc.contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)
            #expect(quoted.body.media?.arrangement == .strip(side: side), "\(kind)")
        }
    }

    /// ビューアの開閉で画像を切り抜く範囲は、サムネイルのコンテナではなく、行を並べているタイムラインの表示範囲にする。
    /// サムネイルを横にスクロールするコンテナに載せたとき、コンテナをタイムラインと取り違えて、閉じる途中に行が前に浮いて見えたことがある。
    @Test func viewerClipsToListNotThumbnailContainer() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 3, startingAt: 1_000)
        let attachment = image("1", width: 400, height: 300)
        harness.setStatuses([withMedia(statuses[0], [attachment])] + statuses.dropFirst())
        let cell = try #require(harness.visibleCell(of: .status(statuses[0].id)))
        let tile = try #require((cell.contentView as? PostContentView)?.mediaGrid?.tile(for: attachment.id))
        let window = try #require(tile.window)
        let list = harness.viewController.collectionView

        let expected = list.convert(list.bounds.inset(by: list.adjustedContentInset), to: window)
        #expect(MediaBarLayering.visibleRect(around: tile, in: window) == expected)
    }

    /// 行が押されている状態（ハイライト時）は、行のコンテンツの手前にハイライト色を重ね、背景色と合わせてUIKit標準色の半分の不透明度にする。離したら外す。
    @Test func highlightOverlayShowsWhileRowIsHighlighted() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 3, startingAt: 1_000)
        harness.setStatuses(statuses)
        let cell = try #require(harness.visibleCell(of: .status(statuses[0].id)) as? TimelineCell)
        #expect(!cell.isShowingHighlightOverlay)

        cell.isHighlighted = true
        #expect(cell.isShowingHighlightOverlay)
        let overlayAlpha = try #require(cell.highlightOverlay?.backgroundColor?.cgColor.alpha)
        let backgroundAlpha = try #require(cell.backgroundConfiguration?.backgroundColor?.cgColor.alpha)
        #expect(abs(1 - (1 - overlayAlpha) * (1 - backgroundAlpha) - 0.5) < 0.001, "手前\(overlayAlpha) 背景\(backgroundAlpha)")

        cell.isHighlighted = false
        #expect(!cell.isShowingHighlightOverlay)
    }

    /// アクションバーを閉じるアニメーション中はスナップショットがセルの下端より下にも出るため、ハイライトのオーバーレイを出さない。縮小完了時に押されている状態のままなら表示する。
    @Test(arguments: [false, true])
    func highlightOverlayHidesWhileShrinking(snapshotFirst: Bool) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 3, startingAt: 1_000)
        harness.setStatuses(statuses)
        let cell = try #require(harness.visibleCell(of: .status(statuses[0].id)) as? TimelineCell)
        let snapshot = UIView()
        func highlight() {
            cell.isHighlighted = true
        }
        if snapshotFirst {
            cell.showShrinkSnapshot(snapshot)
            highlight()
        } else {
            highlight()
            cell.showShrinkSnapshot(snapshot)
        }
        #expect(!cell.isShowingHighlightOverlay)

        cell.removeShrinkSnapshot(snapshot)
        #expect(cell.isShowingHighlightOverlay)
    }

    /// サムネイルの横スクロールコンテナは、ステータスバーのタップで先頭へ戻る対象にしない。
    /// 画面に対象が複数あるとUIKitはどれも動かさないため、タイムラインを新着へ戻す操作が効かなくなる。
    @Test func thumbnailContainerDoesNotTakeScrollToTop() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 3, startingAt: 1_000)
        harness.setStatuses([withMedia(statuses[0], [image("1", width: 400, height: 300)])] + statuses.dropFirst())
        let cell = try #require(harness.visibleCell(of: .status(statuses[0].id)))
        let grid = try #require((cell.contentView as? PostContentView)?.mediaGrid)

        let containers = grid.subviews.compactMap { $0 as? UIScrollView }
        #expect(!containers.isEmpty)
        #expect(containers.allSatisfy { !$0.scrollsToTop })
    }

    /// 本文のない投稿は、本文領域と本文下の余白を取らず、添付ファイルを上端から配置する。上の行との間隔は配置する側が決める。
    @Test func mediaStartsAtTopWithoutText() throws {
        let vc = TimelineViewController(settings: .isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline)
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let media = try #require(vc.mediaContent(for: withMedia(base, [image("1", width: 100, height: 100)])))
        let view = PostBodyView(mediaImages: .offline, avatarImages: .offline)

        view.apply(PostBodyContent(text: NSAttributedString(), media: media, mediaSpacing: 8))
        #expect(view.startsWithMedia)
        view.frame = CGRect(x: 0, y: 0, width: 300, height: 0)
        let size = view.systemLayoutSizeFitting(CGSize(width: 300, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        #expect(abs(size.height - 300) < 0.5, "高さ\(size.height)")

        view.apply(PostBodyContent(text: NSAttributedString(string: "本文"), media: media, mediaSpacing: 8))
        #expect(!view.startsWithMedia)
    }

    /// 閲覧注意でぼかしている間は画像を読みに行かず、ぼかしを外したら読む。ぼかしを外さない投稿で通信しないため。
    @Test func coveredMediaIsNotFetchedUntilRevealed() async throws {
        let log = FetchLog()
        let harness = try TimelineHarness(mediaImages: log.makeStore())
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 3, startingAt: 1_000)
        let attachment = image("1", width: 400, height: 300)
        let sensitive = withMedia(statuses[0], [attachment], sensitive: true)
        harness.setStatuses([sensitive] + statuses.dropFirst())
        let cell = try #require(harness.visibleCell(of: .status(sensitive.id)))
        // 読みに行くかは、レイアウトでタイルの大きさが決まったときに決める。ぼかしていれば取得元を選ばず、読みに行く処理を始めない。
        let tile = try #require(cell.descendants(of: MediaTileView.self).first)
        #expect(!tile.requestsThumbnail)
        #expect(log.fetched.isEmpty)

        harness.viewController.revealMedia(of: sensitive)
        _ = harness.visibleCell(of: .status(sensitive.id))
        try await waitUntil { !log.fetched.isEmpty }

        // プレビュー画像と元画像のどちらを読み込むかは、フレームサイズや回線状態で変わる。選択ルールはMediaThumbnailSelectionTestsで確認する。
        #expect(log.fetched.count == 1)
        #expect(log.fetched.allSatisfy { [attachment.previewUrl, attachment.url].contains($0) })
    }

    /// 本文の右の写真を傾けないときは、奥の写真の中身を描かないので、その画像を読まない。手前の写真の画像だけを読む。
    @Test func straightStackFetchesOnlyFrontImage() async throws {
        let log = FetchLog()
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let attachments = (1...4).map { image("\($0)", width: 400, height: 300) }
        let grid = MediaGridView(store: log.makeStore())
        grid.frame = CGRect(x: 20, y: 200, width: 64, height: 64)
        harness.viewController.view.addSubview(grid)
        var content = MediaGridView.Content(attachments: attachments, cover: nil, tallestAspectRatio: 0.75, thumbnailPolicy: .offline, spacing: 4)
        content.arrangement = .stack(side: 64)
        content.stackSeed = "1"
        content.tiltsStack = false
        grid.apply(content)
        grid.layoutIfNeeded()

        let tiles = try (1...4).map { try #require(grid.tile(for: "\($0)")) }
        #expect(tiles[0].requestsThumbnail, "手前の写真の画像を読んでいません")
        #expect(tiles.dropFirst().allSatisfy { !$0.requestsThumbnail }, "見えない奥の写真の画像を読もうとしています")
        try await waitUntil { !log.fetched.isEmpty }
        #expect(log.fetched.allSatisfy { [attachments[0].previewUrl, attachments[0].url].contains($0) }, "手前の写真のほかの画像を読みました: \(log.fetched)")
    }

    /// blurhashのプレースホルダー画像は、添付ファイルの縦横比を保ち、長辺を32ピクセルにする。ビューアで画像のフレームを決めるのに使うため。
    @Test func placeholderKeepsAspectRatio() throws {
        let store = MediaImageStore<UIImage>.offline
        let wide = try #require(store.placeholder(for: "LEHV6nWB2yk8pyo0adR*.7kCMdnj", aspectRatio: 2))
        let tall = try #require(store.placeholder(for: "LEHV6nWB2yk8pyo0adR*.7kCMdnj", aspectRatio: 0.5))

        #expect(wide.cgImage?.width == 32)
        #expect(wide.cgImage?.height == 16)
        #expect(tall.cgImage?.width == 16)
        #expect(tall.cgImage?.height == 32)
        #expect(store.placeholder(for: "壊れた文字列", aspectRatio: 1) == nil)
    }

    private func tiles(in view: UIView) -> [MediaTileView] {
        view.subviews.flatMap { subview in (subview as? MediaTileView).map { [$0] } ?? tiles(in: subview) }
    }

    /// 長押ししたサムネイルの、メディアのメニュー。メニューを出さなければnil。
    private func mediaMenu(at tile: MediaTileView, in harness: TimelineHarness, of id: Status.ID) throws -> UIMenu? {
        let vc = harness.viewController
        let cell = try #require(harness.visibleCell(of: .status(id)))
        let entry = try #require(vc.entry(for: .status(id)))
        let point = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: vc.collectionView)
        return vc.mediaMenuTarget(at: point, in: cell).flatMap { vc.mediaMenu(for: $0, entry: entry, id: .status(id)) }
    }

    /// ぼかしていないサムネイルを長押しすると、見出しのないメディアのメニューを出し、投稿のメニューを「投稿」に入れる。
    /// 閲覧注意でぼかしている間は、中身を見ないまま保存や共有をしないよう出さない。
    @Test func longPressOnTileOffersMediaMenuOnlyWhenUncovered() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 30, startingAt: 1_000)
        let shown = withMedia(statuses[0], [image("1", width: 300, height: 200), image("2", width: 300, height: 200)])
        let sensitive = withMedia(statuses[1], [image("3", width: 300, height: 200)], sensitive: true)
        harness.setStatuses([shown, sensitive] + statuses.dropFirst(2))

        let tile = try #require(mediaGrid(in: harness, of: shown.id)?.tile(for: "2"))
        let menu = try #require(try mediaMenu(at: tile, in: harness, of: shown.id))
        #expect(menu.title.isEmpty)
        #expect(menu.children.contains { ($0 as? UIMenu)?.children.contains { $0.title == "投稿" } == true })

        let coveredGrid = try #require(mediaGrid(in: harness, of: sensitive.id))
        let covered = try #require(tiles(in: coveredGrid).first)
        #expect(try mediaMenu(at: covered, in: harness, of: sensitive.id) == nil)
        #expect(covered.menuAttachment == nil)
    }
}
