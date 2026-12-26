import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

@MainActor
@Suite(.scratch, .serialized, .failureState)
struct TimelineContentTests {
    private func makeViewController() -> TimelineViewController {
        TimelineViewController(settings: .isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
    }

    @Test func bodyIsRenderedFromHTML() throws {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let status = Status(
            id: base.id,
            createdAt: base.createdAt,
            account: base.account,
            content: #"<p>一行目<br />二行目</p><p><a href="https://example.social/tags/scia" class="mention hashtag" rel="tag">#<span>scia</span></a></p>"#,
            spoilerText: "",
            url: nil
        )

        let content = makeViewController().contentConfiguration(for: status, base: .cell())

        #expect(content.body.string == "一行目\u{2028}二行目\n#scia")
    }
    @Test func favouriteNotificationShowsActorAndTargetStatus() throws {
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let actor = Account(id: "2", username: "bob", acct: "bob@remote.example", displayName: "Bob", avatar: status.account.avatar)
        let notification = MastodonNotification(id: "1", type: .favourite, createdAt: Date(timeIntervalSince1970: 0), account: actor, status: status)

        let content = try #require(makeViewController().contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)

        #expect(content.header.string == "\u{FFFC} Bobがお気に入りに登録しました")
        #expect(content.body.text.string == makeViewController().body(of: status, base: .cell()).string)
        #expect(content.symbolName == "star.fill")
    }

    /// 絵文字やアバターの画像が届いて同じ大きさで再描画したあとも、読み上げの要素は画面上の文字の位置を指したままにする。
    @Test func notificationAccessibilityFrameSurvivesRedrawWithoutLayout() throws {
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let actor = Account(id: "2", username: "bob", acct: "bob@remote.example", displayName: "Bob", avatar: status.account.avatar)
        let notification = MastodonNotification(id: "1", type: .favourite, createdAt: Date(timeIntervalSince1970: 0), account: actor, status: status)
        let content = try #require(makeViewController().contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)
        let view = content.makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 360, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        let laidOut = element.accessibilityFrameInContainerSpace
        #expect(!laidOut.isEmpty)

        view.configuration = content
        view.layoutIfNeeded()
        #expect(element.accessibilityFrameInContainerSpace == laidOut)
    }

    /// メンションはホームの投稿と同じ形にし、誰が何をしたかを示す通知のコンテキストを足す。
    @Test func mentionLooksLikePostWithContext() throws {
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let notification = MastodonNotification(id: "1", type: .mention, createdAt: Date(timeIntervalSince1970: 0), account: status.account, status: status)

        let content = try #require(makeViewController().contentConfiguration(for: notification, base: .cell()) as? PostContentConfiguration)

        #expect(content.context?.text.string == "\(status.account.displayNameOrUsername)からのメンション")
        #expect(content.context?.symbolName == "at")
        #expect(content.body.string == makeViewController().body(of: status, base: .cell()).string)
    }

    /// 再掲する本文は、通知のレイアウトの本文の行数で切る（docs/text-container.mdの「文字のコンテナ」）。
    @Test func quotedBodyIsTruncatedBySetting() throws {
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let notification = MastodonNotification(id: "1", type: .reblog, createdAt: Date(timeIntervalSince1970: 0), account: status.account, status: status)
        let settings = AppSettings.isolated()
        settings.notificationLayout = try #require(PartLayoutTree(NotificationLayout.standard).setting(lineLimit: LayoutLineLimit(threshold: 5, truncatedLines: 5, ending: .ellipsis), inlineGap: .none, of: .part(.body))).layout
        let vc = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)

        let content = try #require(vc.contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)

        #expect(content.body.truncation == BodyTruncation(threshold: 5, lines: 5))
        #expect(content.body.truncationEnding == .ellipsis)
    }

    @Test func followNotificationShowsAccountAddress() throws {
        let avatar = try #require(StatusFactory.make(count: 1, startingAt: 100).first?.account.avatar)
        let actor = Account(id: "2", username: "bob", acct: "bob@remote.example", displayName: "", avatar: avatar)
        let notification = MastodonNotification(id: "1", type: .follow, createdAt: Date(timeIntervalSince1970: 0), account: actor)

        let content = try #require(makeViewController().contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)

        #expect(content.header.string == "\u{FFFC} bobにフォローされました")
        #expect(content.body.text.string == "@bob@remote.example")
        #expect(content.body.media == nil)
    }

    @Test func unknownNotificationTypeStillShowsActor() throws {
        let avatar = try #require(StatusFactory.make(count: 1, startingAt: 100).first?.account.avatar)
        let actor = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: avatar)
        let notification = MastodonNotification(id: "1", type: .other("admin.sign_up"), createdAt: Date(timeIntervalSince1970: 0), account: actor)

        let content = try #require(makeViewController().contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)

        #expect(content.header.string == "\u{FFFC} Bobからの通知（admin.sign_up）")
    }

    @Test func setEntriesReflectsChangedContentOfSameID() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let original = StatusFactory.make(count: 5, startingAt: 100)
        harness.setStatuses(original)

        let edited = original.map { status in
            Status(
                id: status.id,
                createdAt: status.createdAt,
                account: status.account,
                content: "編集後: \(status.id)",
                spoilerText: status.spoilerText,
                url: status.url
            )
        }
        harness.setStatuses(edited)

        let firstID = try #require(edited.first?.id)
        #expect(harness.secondaryText(of: firstID) == "編集後: \(firstID)")
    }

    @Test func reblogShowsOriginalAuthorAndContent() throws {
        let original = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let booster = Account(
            id: "2",
            username: "bob",
            acct: "bob",
            displayName: "",
            avatar: original.account.avatar
        )
        let boost = Status(
            id: "200",
            createdAt: original.createdAt,
            account: booster,
            content: "",
            spoilerText: "",
            url: nil,
            reblog: original
        )

        let content = makeViewController().contentConfiguration(for: boost, base: .cell())

        #expect(content.context?.text.string == "bob")
        #expect(content.context?.avatar?.url == booster.avatarStatic)
        #expect(content.avatar?.url == original.account.avatarStatic)
        #expect(content.nameParts.map(\.string) == [original.account.displayName, "@\(original.account.acct)"])
        #expect(content.createdAt == original.createdAt)
        #expect(content.body.string == original.content)
    }

    @Test func tappingAvatarOpensAuthorAndContextOpensBooster() throws {
        let original = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let booster = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: original.account.avatar)
        let boost = Status(id: "200", createdAt: original.createdAt, account: booster, content: "", spoilerText: "", url: nil, reblog: original)
        let controller = makeViewController()
        var opened: [Account.ID] = []
        controller.onOpenProfile = { opened.append($0.id) }

        let content = controller.contentConfiguration(for: boost, base: .cell())
        content.onOpenAccount?()
        content.onOpenContextAccount?()

        #expect(opened == [original.account.id, booster.id])
    }

    @Test func pinnedStatusShowsPinnedRowWithoutAccount() throws {
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)

        let content = makeViewController().contentConfiguration(for: status, isPinned: true, base: .cell())

        #expect(content.context?.text.string == "固定された投稿")
        #expect(content.context?.avatar == nil)
        #expect(content.onOpenContextAccount == nil)
    }

    private func color(of text: NSAttributedString?) -> UIColor? {
        text?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
    }

    /// 本文は読むものなので、いちばん濃い文字色にする。
    @Test func postBodyUsesPrimaryColor() throws {
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)

        let content = makeViewController().contentConfiguration(for: status, base: .cell())

        #expect(color(of: content.body) == .label)
    }

    /// 会話にあたる通知の本文は濃くし、自分の投稿へのお気に入りやブーストの通知では、再掲の本文を控えめにして誰が何をしたかを目立たせる。
    @Test(arguments: [
        (MastodonNotification.Kind.mention, UIColor.label),
        (.favourite, .secondaryLabel),
        (.reblog, .secondaryLabel),
    ])
    func notificationBodyColorDependsOnKind(_ kind: MastodonNotification.Kind, expected: UIColor) throws {
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let notification = MastodonNotification(id: "1", type: kind, createdAt: Date(timeIntervalSince1970: 0), account: status.account, status: status)

        let content = makeViewController().contentConfiguration(for: notification, base: .cell())
        let body = (content as? PostContentConfiguration)?.body ?? (content as? NotificationContentConfiguration)?.body.text

        #expect(color(of: body) == expected)
    }

    @Test func spoilerHidesContent() throws {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let status = Status(
            id: base.id,
            createdAt: base.createdAt,
            account: base.account,
            content: "<p>本文</p>",
            spoilerText: "ネタバレ",
            url: nil
        )

        let content = makeViewController().contentConfiguration(for: status, base: .cell())

        #expect(content.spoiler?.text.string == "ネタバレ")
        #expect(content.spoiler?.isCollapsed == true)
    }

    /// 末尾のフッターはタイムラインの最後に置き、表示範囲の下端に貼り付けない。
    /// 貼り付くと、中身のない透明なフッターがタブバーのすぐ上を覆い、そこにある画像などをタップできなかった。
    @Test func footerStaysAtEndOfListInsteadOfPinningToVisibleBounds() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 40, startingAt: 1_000))
        harness.scroll(toFraction: 0.5)

        let collectionView = harness.collectionView
        let footers = collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter)
        for footer in footers {
            #expect(abs(footer.frame.maxY - collectionView.contentSize.height) < 0.5, "フッターがタイムラインの途中に出ています: \(footer.frame)")
        }
    }

    /// 末尾が見えている間に続きを読めなかったら、フッターを「再試行」まで入る高さにする。読んでいる行は動かさない。
    @Test func visibleFooterGrowsToFitFailure() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 40, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.viewController.setFooterState(.loading)
        let row = try TimelineViewController.ItemID.status(#require(statuses.last).id)
        // 行の高さは見積もりから測った高さに替わるので、最後の行を測ってから末尾へ動かす。
        try harness.scroll(to: row, at: .bottom)
        harness.scroll(toFraction: 1)
        let beforeFailure = try #require(harness.windowMinY(of: row))

        harness.viewController.setFooterState(.failed(ErrorPresentation(message: "サーバーに接続できませんでした。しばらくしてからやり直してください。", code: "HTTP 503")))
        #expect(harness.windowMinY(of: row) == beforeFailure)
        let footer = try #require(harness.collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter).first)
        let needed = footer.systemLayoutSizeFitting(
            CGSize(width: footer.bounds.width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        )
        #expect(footer.bounds.height >= needed.height - 0.5)
        #expect(abs(footer.frame.maxY - harness.collectionView.contentSize.height) < 0.5)

        // 末尾まで進んでから再試行しても、スクロール位置が末尾より先に残らない。
        harness.scroll(toFraction: 1)
        harness.viewController.setFooterState(.loading)
        harness.window.layoutIfNeeded()
        let view = harness.collectionView
        #expect(view.contentOffset.y <= view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height + 0.5)
    }

    /// ヘッダーのないタイムラインでは、投稿がないことを全面の表示で示すので、末尾まで読んでもフッターに同じ文言を重ねない。
    @Test func emptyListWithoutHeaderShowsEmptyTextOnlyInFullScreen() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses([])
        harness.viewController.setFooterState(.reachedEnd)
        harness.window.layoutIfNeeded()

        let empty = TimelineTexts.home.empty
        let fullScreen = try #require(harness.viewController.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)
        #expect(fullScreen.text == empty)
        let footerTexts = harness.collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter)
            .flatMap(Self.labelTexts)
        #expect(!footerTexts.contains(empty), "フッターにも「\(empty)」が出ています")
    }

    /// 光っている投稿の下の区切り線は、光の手前のUIKitの線ではなく、光の下に敷いた線で全幅に引く。
    @Test(arguments: [(false, true), (true, false), (true, true)])
    func litStatusDrawsSeparatorUnderGlow(reblogged: Bool, favourited: Bool) throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        var statuses = StatusFactory.make(count: 3, startingAt: 100)
        statuses[0] = statuses[0].settingReblogged(reblogged).settingFavourited(favourited)
        harness.setStatuses(statuses)
        harness.window.layoutIfNeeded()

        let collectionView = harness.collectionView
        let row = try #require(collectionView.visibleCells.min { $0.frame.minY < $1.frame.minY })
        #expect(!Self.hasUIKitSeparator(below: row, in: collectionView))
        let content = try #require(row.contentView as? any ReactionGlowHosting)
        let line = try #require(content.reactionGlowSeparatorFrame)
        #expect(line.minX > 0)
        #expect(abs(line.maxX - row.bounds.width) < 0.5)
        #expect(abs(line.maxY - row.bounds.height) < 0.5)
    }

    /// 光を取り消しても、消えていく間は光の下の線のままにし、消え終わってからUIKitの線に戻す。
    @Test func separatorReturnsToUIKitAfterGlowFadesOut() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 3, startingAt: 100)
        var shown = statuses
        shown[0] = statuses[0].settingFavourited(true)
        harness.setStatuses(shown)
        harness.window.layoutIfNeeded()
        let collectionView = harness.collectionView
        let row = try #require(collectionView.visibleCells.min { $0.frame.minY < $1.frame.minY })
        let content = try #require(row.contentView as? PostContentView)
        content.reactionGlowView.frameSource = harness.frames

        harness.setStatuses(statuses)
        harness.window.layoutIfNeeded()
        harness.frames.advance(by: 0.1)
        harness.window.layoutIfNeeded()
        #expect(content.reactionGlowSeparatorFrame != nil)
        #expect(!Self.hasUIKitSeparator(below: row, in: collectionView))

        harness.frames.runUntilStopped()
        harness.window.layoutIfNeeded()
        #expect(Self.hasUIKitSeparator(below: row, in: collectionView))
        #expect(content.reactionGlowSeparatorFrame == nil)
    }

    private static func hasUIKitSeparator(below row: UICollectionViewCell, in collectionView: UICollectionView) -> Bool {
        collectionView.subviews.contains { view in
            !(view is UICollectionViewCell) && !view.isHidden && view.bounds.height <= 2 && view.bounds.width > 0 && abs(view.frame.maxY - row.frame.maxY) <= 2
        }
    }

    private static func labelTexts(in view: UIView) -> [String] {
        ((view as? UILabel)?.text.map { [$0] } ?? []) + view.subviews.flatMap(labelTexts)
    }
}
