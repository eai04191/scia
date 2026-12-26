import SciaCore
import Testing
import SciaTesting
import Synchronization
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct NotificationContentViewTests {
    private func image(_ id: String) -> MediaAttachment {
        MediaAttachment(
            id: id,
            type: .image,
            url: URL(string: "https://files.example.social/original/\(id).png"),
            previewUrl: URL(string: "https://files.example.social/small/\(id).png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_475, height: 665))
        )
    }

    private func visibleLabels(in view: UIView) -> [UILabel] {
        view.subviews.filter { !$0.isHidden }.flatMap { subview in
            (subview as? UILabel).map { [$0] } ?? visibleLabels(in: subview)
        }
    }

    /// 通知のタイムラインは行の高さをピクセル単位に丸めるため、行が要求する高さより1ピクセル未満だけ低くなることがある。
    /// 不足分をテキストラベルから削ると、UILabelは収まらない行を描画せず、2行の本文が1行で切れて見えていた。
    /// 不足分は行の下余白で吸収し、テキストラベルは必要な高さを保つ。
    @Test(arguments: [false, true])
    func labelsKeepTheirHeightWhenRowIsSlightlyShort(withMedia: Bool) throws {
        let vc = TimelineViewController(settings: .isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let status = Status(
            id: base.id,
            createdAt: base.createdAt,
            account: base.account,
            content: "<p>急に全部のアプリが死んで何と思ったらclaudeにultrakillされてた</p>",
            spoilerText: "",
            url: nil,
            mediaAttachments: withMedia ? [image("1")] : []
        )
        let actor = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: base.account.avatar)
        let notification = MastodonNotification(id: "1", type: .favourite, createdAt: Date(timeIntervalSince1970: 0), account: actor, status: status)
        let view = vc.contentConfiguration(for: notification, base: .cell()).makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height - 0.3)
        view.layoutIfNeeded()
        let labels = visibleLabels(in: view)

        #expect(labels.count >= 2)
        for label in labels {
            #expect(label.bounds.height >= label.intrinsicContentSize.height - 0.01, "\(label.text ?? "") label=\(label.bounds) intrinsic=\(label.intrinsicContentSize)")
        }
    }

    /// 個別の通知行やグループ化された通知行でアバターのタップから開くプロフィールは、VoiceOverでは通知要素のカスタムアクションで開く。グループ化された行ではアカウントごとにアクションを用意する。
    @Test(arguments: [false, true])
    func profilesOpenFromVoiceOverActions(grouped: Bool) throws {
        let vc = TimelineViewController(settings: .isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let bob = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
        let carol = Account(id: "3", username: "carol", acct: "carol", displayName: "Carol", avatar: nil)
        let notification = MastodonNotification(
            id: "1",
            type: .favourite,
            createdAt: Date(timeIntervalSince1970: 0),
            account: bob,
            status: status,
            groupKey: grouped ? "favourite-1" : nil,
            notificationsCount: grouped ? 2 : 1,
            sampleAccounts: grouped ? [bob, carol] : nil
        )
        var opened: [Account.ID] = []
        vc.onOpenProfile = { opened.append($0.id) }
        let view = vc.contentConfiguration(for: notification, base: .cell()).makeContentView()
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        let actions = (element.accessibilityCustomActions ?? []).filter { $0.name.hasSuffix("のプロフィール") }

        #expect(actions.map(\.name) == (grouped ? ["Bobのプロフィール", "Carolのプロフィール"] : ["Bobのプロフィール"]))
        for action in actions {
            _ = action.actionHandler?(action)
        }
        #expect(opened == (grouped ? ["2", "3"] : ["2"]))
    }

    /// グループ化された絵文字リアクションの通知行も、画面表示と同様に「ほかN人」を読み上げる。絵文字は画像ではなく名前で読み上げる。
    @Test(arguments: [false, true])
    func groupedEmojiReactionReadsOtherAccounts(custom: Bool) throws {
        let vc = TimelineViewController(settings: .isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        let status = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let bob = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
        let carol = Account(id: "3", username: "carol", acct: "carol", displayName: "Carol", avatar: nil)
        let emoji = custom
            ? ReactionEmoji(name: "blobcat", url: URL(string: "https://files.example.social/blobcat.png"))
            : ReactionEmoji(name: "👍")
        let notification = MastodonNotification(
            id: "1",
            type: .emojiReaction,
            createdAt: Date(timeIntervalSince1970: 0),
            account: bob,
            status: status,
            groupKey: "emoji_reaction-1",
            notificationsCount: 3,
            sampleAccounts: [bob, carol],
            reactionEmoji: emoji
        )
        let view = vc.contentConfiguration(for: notification, base: .cell()).makeContentView()
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)

        #expect(element.accessibilityLabel?.hasPrefix(custom ? "Bobとほか2人が:blobcat:でリアクションしました" : "Bobとほか2人が👍でリアクションしました") == true)
    }

    /// 名前の前に差し込むアバターも、角の丸さを「全体」の設定に従わせる。角の丸さを0にすると、四隅も中央と同じ不透明度で塗りつぶす。境界線は四隅の不透明度を変えるため無効にする。
    @Test func headerAvatarFollowsCornerRatio() throws {
        let settings = AppSettings.isolated()
        settings.setValue(0, for: AppearanceCatalog.avatarCornerRatio)
        settings.appearance.showsAvatarBorder = false
        let vc = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
        let bob = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
        let notification = MastodonNotification(id: "1", type: .follow, createdAt: Date(timeIntervalSince1970: 0), account: bob, status: nil)
        let configuration = try #require(vc.contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)
        let attachment = try #require(configuration.header.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        let image = try #require(attachment.image?.cgImage)
        // 画像のないアバターは半透明の灰色で塗りつぶすため、不透明度は中央のピクセルと比較する。
        let center = try alpha(of: image, x: image.width / 2, y: image.height / 2)
        #expect(center > 0)
        #expect(try alpha(of: image, x: 0, y: 0) == center)
    }

    /// 名前の前のアバターは、角を丸めて再描画した画像のほかに、元のアバター画像も保持する。メモリ警告で使っていないアバターを解放しても、
    /// 表示中の行を再構成したときに、プレースホルダーの灰色に戻して再読み込みしないため（docs/image-loading.mdの「メモリに持つ画像」）。
    @Test func headerAvatarKeepsSourceAcrossMemoryRelease() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }.pngData())
        let reads = Mutex(0)
        let avatars = AvatarImageStore { _ in
            reads.withLock { $0 += 1 }
            return png
        }
        let vc = TimelineViewController(settings: AppSettings.isolated(), refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline, avatarImages: avatars)
        let bob = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: URL(string: "https://files.example.social/avatars/bob.png"))
        let notification = MastodonNotification(id: "1", type: .follow, createdAt: Date(timeIntervalSince1970: 0), account: bob, status: nil)
        func header() -> NSAttributedString? {
            (vc.contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)?.header
        }
        func isRed(_ header: NSAttributedString?) -> Bool {
            guard let attachment = header?.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment,
                  let image = attachment.image?.cgImage,
                  let pixel = try? rgba(of: image, x: image.width / 2, y: image.height / 2)
            else { return false }
            return pixel[0] > 200 && pixel[1] < 50
        }
        try await waitUntil { isRed(header()) }
        let shown = header()

        avatars.releaseUnusedMemory()

        #expect(isRed(header()), "メモリ解放後に再構成したところ、アバターが灰色に戻りました")
        #expect(reads.withLock { $0 } == 1)
        withExtendedLifetime(shown) {}
    }

    @Test(arguments: [false, true])
    func avatarArrivalAfterReplacingEntries(startsWithNotification: Bool) async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }.pngData())
        let nextURL = try #require(URL(string: "https://example.com/next.png"))
        let gate = Gate()
        defer { gate.open() }
        let avatars = AvatarImageStore { url in
            if url == nextURL { try await gate.wait() }
            return png
        }
        let harness = try TimelineHarness(avatarImages: avatars)
        defer { harness.tearDown() }
        let vc = harness.viewController
        let firstURL = try #require(URL(string: "https://example.com/first.png"))
        let firstAccount = Account(id: "first", username: "first", acct: "first", displayName: "First", avatar: firstURL)
        if startsWithNotification {
            let first = MastodonNotification(id: "first", type: .follow, createdAt: Date(timeIntervalSince1970: 0), account: firstAccount, status: nil)
            vc.setEntries([.notification(first)], cause: .background)
        }
        _ = try await avatars.image(for: AvatarImageKey(url: firstURL, maxPixelSize: 32, animates: false))

        let account = Account(id: "next", username: "next", acct: "next", displayName: "Next", avatar: nextURL)
        let notification = MastodonNotification(id: "next", type: .follow, createdAt: Date(timeIntervalSince1970: 0), account: account, status: nil)
        let entry = TimelineEntry.notification(notification)
        vc.setEntries([entry], cause: .background)
        harness.window.layoutIfNeeded()
        func hasRedAvatar() -> Bool {
            guard let configuration = (vc.cell(for: entry.id)?.contentView as? any UIContentView)?.configuration as? NotificationContentConfiguration,
                  let attachment = configuration.header.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment,
                  let image = attachment.image?.cgImage,
                  let pixel = try? rgba(of: image, x: image.width / 2, y: image.height / 2) else { return false }
            return pixel[0] > 200 && pixel[1] < 50
        }
        try await waitUntil { gate.waiterCount >= 1 }
        #expect(!hasRedAvatar())
        gate.open()
        try await waitUntil { hasRedAvatar() }
    }

    /// 上端から数えた座標のピクセルの不透明度。
    private func alpha(of image: CGImage, x: Int, y: Int) throws -> UInt8 {
        try rgba(of: image, x: x, y: y)[3]
    }

    /// 上端から数えた座標のピクセルの、乗算済みRGBA値。
    private func rgba(of image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // 対象の1ピクセルだけが1×1の描画領域に入るようずらして描画する。CGContextの原点は左下なので、上端基準の座標を下端基準に変換する。
        context.draw(image, in: CGRect(x: -CGFloat(x), y: CGFloat(y + 1 - image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
        return pixel
    }
}

@Suite(.scratch, .failureState)
@MainActor
struct NotificationAppearanceTests {
    private func makeViewController(_ settings: AppSettings) -> TimelineViewController {
        TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, mediaImages: .offline, avatarImages: .offline)
    }

    /// 各種パターンの通知行を生成する。対象の投稿には、本文、注意書き、画像、投票、引用を含める。
    private func notifications() throws -> [MastodonNotification] {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let bob = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: base.account.avatar)
        let carol = Account(id: "3", username: "carol", acct: "carol", displayName: "Carol", avatar: base.account.avatar)
        let image = MediaAttachment(id: "1", type: .image, url: base.account.avatar, previewUrl: base.account.avatar, meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 400, height: 300)))
        let poll = Poll(id: "p", expiresAt: Date(timeIntervalSince1970: 0), expired: true, multiple: false, votesCount: 3, options: [Poll.Option(title: "はい", votesCount: 2), Poll.Option(title: "いいえ", votesCount: 1)])
        let quoted = Status(id: "q", createdAt: base.createdAt, account: bob, content: "<p>引用元。</p>", spoilerText: "", url: nil)
        let mine = Status(
            id: base.id,
            createdAt: base.createdAt,
            account: base.account,
            content: "<p>" + String(repeating: "再掲する本文。", count: 20) + "</p>",
            spoilerText: "注意書き",
            url: nil,
            mediaAttachments: [image, image],
            poll: poll,
            quote: Quote(state: "accepted", quotedStatus: quoted)
        )
        let date = Date(timeIntervalSince1970: 0)
        return [
            MastodonNotification(id: "1", type: .favourite, createdAt: date, account: bob, status: mine),
            MastodonNotification(id: "2", type: .poll, createdAt: date, account: bob, status: mine),
            MastodonNotification(id: "3", type: .follow, createdAt: date, account: bob),
            MastodonNotification(id: "4", type: .reblog, createdAt: date, account: bob, status: mine, groupKey: "reblog-4", notificationsCount: 3, sampleAccounts: [bob, carol]),
            MastodonNotification(id: "5", type: .mention, createdAt: date, account: bob, status: Status(id: "m", createdAt: date, account: bob, content: "<p>@me メンション。</p>", spoilerText: "", url: nil)),
        ]
    }

    /// 再掲する投稿の注意書きを開いた状態で構成した設定。注意書きが閉じている間は本文とサムネイルを構築しないため。
    private func spoilerOpened(_ notification: MastodonNotification, settings: AppSettings) -> NotificationContentConfiguration? {
        let vc = makeViewController(settings)
        if let status = notification.status {
            vc.toggleSpoiler(of: status)
        }
        return vc.contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration
    }

    /// 幅402の行にレイアウトしたときの、部品ごとのプレビューフレーム。
    private func previewFrames(of notification: MastodonNotification, settings: AppSettings) throws -> AppearancePreviewFrames {
        let view = try #require(makeViewController(settings).contentConfiguration(for: notification, base: .cell()).makeContentView() as? NotificationContentView)
        let height = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        view.frame = CGRect(x: 0, y: 0, width: 402, height: height)
        view.layoutIfNeeded()
        return view.previewFrames()
    }

    /// 通知行は通知レイアウトに従って配置する（docs/notification-layout.md）。アイコンを見出しの右に配置すれば右に表示され、配置しなかったハンドルは表示しない。
    @Test func rowFollowsTheNotificationLayout() throws {
        let follow = try #require(notifications().first { $0.type == .follow })
        let standard = try previewFrames(of: follow, settings: .isolated())
        let standardSymbol = try #require(standard[.notificationSymbol]?.first)
        let standardHeader = try #require(standard[.notificationHeader]?.first)
        #expect(standardSymbol.maxX <= standardHeader.minX)
        #expect(standard[.notificationAccount] != nil)

        let settings = AppSettings.isolated()
        settings.notificationLayout = NotificationLayout(root: .stack(NotificationLayout.Stack(axis: .horizontal, alignment: .firstBaseline, children: [
            .part(.header),
            .part(.symbol, length: .fit),
        ])))
        let swapped = try previewFrames(of: follow, settings: settings)
        let symbol = try #require(swapped[.notificationSymbol]?.first)
        let header = try #require(swapped[.notificationHeader]?.first)
        #expect(symbol.minX >= header.maxX)
        #expect(swapped[.notificationAccount] == nil)
    }

    /// 再掲する投稿の部品の表示条件はレイアウトに従う。本文の「表示する条件」を「なし」にすれば注意書きが閉じていても本文を構築し、注意書きを「注意書きを開いたとき」にすれば閉じている間は注意書きを構築しない。
    @Test func quotedPartsFollowTheirVisibility() throws {
        let favourite = try #require(notifications().first { $0.type == .favourite })
        let settings = AppSettings.isolated()
        settings.notificationLayout = NotificationLayout(root: .stack(NotificationLayout.Stack(axis: .vertical, children: [
            .part(.header),
            .part(.spoiler, visibility: .spoilerOpened),
            .part(.body),
        ])))
        let configuration = try #require(makeViewController(settings).contentConfiguration(for: favourite, base: .cell()) as? NotificationContentConfiguration)
        #expect(configuration.body.text.length > 0)
        #expect(!configuration.body.spoilerHidesContent)
        #expect(configuration.body.spoiler == nil)
    }

    /// レイアウトに配置していないグループ化通知のアバターや通知ヘッダーのアバターは読み込まない。新着を並べる前に読み込み完了を待つため。
    @Test func unplacedAvatarsAreNotPrefetched() throws {
        let all = try notifications()
        let reblog = try #require(all.first { $0.type == .reblog })
        let favourite = try #require(all.first { $0.type == .favourite })
        let standard = makeViewController(.isolated())
        #expect(!standard.avatarKeys(for: reblog).isEmpty)
        #expect(!standard.avatarKeys(for: favourite).isEmpty)
        let settings = AppSettings.isolated()
        settings.notificationLayout = NotificationLayout(root: .stack(NotificationLayout.Stack(axis: .vertical, children: [.part(.symbol), .part(.body)])))
        let vc = makeViewController(settings)
        #expect(vc.avatarKeys(for: reblog).isEmpty)
        #expect(vc.avatarKeys(for: favourite).isEmpty)
    }

    /// 部品がコンテナからはみ出した場合、コンテナのoverflow設定（クリッピング）を適用する。
    @Test func overflowingPartIsClipped() throws {
        let follow = try #require(notifications().first { $0.type == .follow })
        let settings = AppSettings.isolated()
        settings.notificationLayout = NotificationLayout(root: .stack(NotificationLayout.Stack(axis: .horizontal, children: [
            .stack(.horizontal, overflow: .clip, length: .fixed(10), [.part(.symbol, length: .fit)]),
            .part(.header),
        ])))
        let view = try #require(makeViewController(settings).contentConfiguration(for: follow, base: .cell()).makeContentView() as? NotificationContentView)
        let height = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        view.frame = CGRect(x: 0, y: 0, width: 402, height: height)
        view.layoutIfNeeded()
        let symbol = try #require(view.subviews.first { $0 is UIImageView && !$0.isHidden })
        #expect(symbol.layer.mask != nil)
    }

    /// プレビューでガイド線を表示するときは、通知行も通知レイアウトのコンテナごとのガイド線を返す。部品は識別名で保持する。
    @Test func notificationRowReturnsLayoutGuides() throws {
        let follow = try #require(notifications().first { $0.type == .follow })
        let vc = makeViewController(.isolated())
        vc.showsLayoutGuides = true
        let view = try #require(vc.contentConfiguration(for: follow, base: .cell()).makeContentView() as? NotificationContentView)
        let height = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        view.frame = CGRect(x: 0, y: 0, width: 402, height: height)
        view.layoutIfNeeded()
        let root = try #require(view.stackLayoutGuides.first { $0.tag == [] })
        #expect(root.kind == .grid)
        #expect(root.slots.contains { $0.content == .part(NotificationLayoutPart.header.rawValue) })
    }

    /// 再掲する投稿の注意書きは、通知のレイアウトで決める。投稿のレイアウトに注意書きを置いていなくても出す。
    @Test func quotedSpoilerDoesNotFollowPostLayout() throws {
        let favourite = try #require(notifications().first { $0.type == .favourite })
        let settings = AppSettings.isolated()
        settings.postLayout = PostLayout.standard.removing([.spoiler])
        let configuration = try #require(makeViewController(settings).contentConfiguration(for: favourite, base: .cell()) as? NotificationContentConfiguration)
        #expect(configuration.body.spoiler != nil)
    }

    /// 既定値および範囲の最小・最大値で通知行を構成してもクラッシュせず、行の高さが有限になる。通知タイムラインは起動直後に描画されるため、特定の値でクラッシュすると設定画面に戻れなくなる。
    /// - Parameter extreme: 全項目を最小にするならfalse、最大にするならtrue、既定値のままならnil。
    @Test(arguments: [nil, false, true] as [Bool?])
    func extremesLayOutWithFiniteHeights(extreme: Bool?) throws {
        let settings = AppSettings.isolated()
        if let atMaximum = extreme {
            for item in NotificationAppearanceCatalog.values {
                settings.setValue(atMaximum ? item.range.upperBound : item.range.lowerBound, for: item)
            }
        }
        let vc = makeViewController(settings)
        for notification in try notifications() {
            _ = vc.avatarKeys(for: notification)
            let view = vc.contentConfiguration(for: notification, base: .cell()).makeContentView()
            let height = view.systemLayoutSizeFitting(
                CGSize(width: 402, height: CGFloat.greatestFiniteMagnitude),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            #expect(height.isFinite && height > 0 && height < 100_000, "\(notification.type)の行の高さが\(height)になりました")
        }
    }

    /// 再掲する投稿のサムネイルの大きさと間隔は、「外観」の「通知」の項目で決まる。
    @Test func quotedThumbnailsFollowNotificationSettings() throws {
        typealias N = NotificationAppearanceCatalog
        let settings = AppSettings.isolated()
        settings.setValue(15, for: N.quotedThumbnailSpacing)
        settings.setValue(50, for: N.quotedThumbnailSize)
        let notification = try #require(notifications().first { $0.type == .favourite })
        let configuration = try #require(spoilerOpened(notification, settings: settings))
        #expect(configuration.body.media?.spacing == 15)
        #expect(configuration.body.media?.arrangement == .strip(side: 50))
    }

    /// 再掲する本文と通知のコンテキスト行は「外観」の「通知」のフォント設定で描画し、投稿本文のフォントサイズとの差分を保つ。
    @Test func quotedTextFollowsNotificationTypography() throws {
        let settings = AppSettings.isolated()
        settings.setValue(-3, for: AppearanceTexts.notificationQuotedBody.size)
        let typography = PostTypography(settings: settings)
        let notification = try #require(notifications().first)
        let configuration = try #require(spoilerOpened(notification, settings: settings))
        let font = try #require(configuration.body.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(font.pointSize == typography.font(.notificationQuotedBody).pointSize)
        #expect(typography.standardPointSize(.notificationQuotedBody) == typography.standardPointSize(.body) - 3)
    }

    /// 再掲する本文は、段落と改行を詰めて1続きの文として描画する。メンションのように投稿として描画する通知は、段落を分けたまま描画する。
    @Test func quotedTextJoinsParagraphs() throws {
        let date = Date(timeIntervalSince1970: 0)
        let me = Account(id: "1", username: "me", acct: "me", displayName: "Me", avatar: nil)
        let bob = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil)
        let content = "<p>一つ目<br />二行目</p><p>二つ目</p>"
        let mine = Status(id: "s", createdAt: date, account: me, content: content, spoilerText: "", url: nil)
        let vc = makeViewController(.isolated())
        let favourite = MastodonNotification(id: "1", type: .favourite, createdAt: date, account: bob, status: mine)
        let quoted = try #require(vc.contentConfiguration(for: favourite, base: .cell()) as? NotificationContentConfiguration)
        #expect(quoted.body.text.string == "一つ目 二行目 二つ目")
        let mentioning = Status(id: "m", createdAt: date, account: bob, content: content, spoilerText: "", url: nil)
        let mention = MastodonNotification(id: "2", type: .mention, createdAt: date, account: bob, status: mentioning)
        let post = try #require(vc.contentConfiguration(for: mention, base: .cell()) as? PostContentConfiguration)
        #expect(post.body.string.contains("\n"))
    }

    /// メンションは投稿として描画し、通知のコンテキスト部分だけを「外観」の「通知」設定で描画する。アイコンとテキストの間隔は投稿レイアウトの設定で配置する。
    @Test func mentionContextFollowsNotificationSettings() throws {
        typealias N = NotificationAppearanceCatalog
        let settings = AppSettings.isolated()
        settings.setValue(3, for: AppearanceTexts.notificationContext.size)
        // 再掲する投稿の文字を変えても、メンションの本文は変わらない。
        settings.setValue(-5, for: AppearanceTexts.notificationQuotedBody.size)
        let vc = makeViewController(settings)
        let notification = try #require(notifications().first { $0.type == .mention })
        let configuration = try #require(vc.contentConfiguration(for: notification, base: .cell()) as? PostContentConfiguration)
        let typography = PostTypography(settings: settings)
        let contextFont = try #require(configuration.context?.text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(contextFont.pointSize == typography.font(.notificationContext).pointSize)
        #expect(configuration.context?.notificationSymbolFont?.pointSize == typography.font(.notificationHeader).pointSize)
        let bodyFont = try #require(configuration.body.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(bodyFont.pointSize == typography.font(.body).pointSize)
    }

    /// 誰が何をしたかの行と再掲する本文のカスタム絵文字は、「外観」の「通知」のそれぞれのテキストの設定に従い、投稿の名前と本文の設定には従わない。
    @Test(arguments: [false, true])
    func notificationTextsFollowTheirOwnCustomEmojiSwitches(shows: Bool) throws {
        let settings = AppSettings.isolated()
        settings.appearance[showsCustomEmojis: AppearanceTexts.notificationHeader.id] = shows
        settings.appearance[showsCustomEmojis: AppearanceTexts.notificationQuotedBody.id] = shows
        settings.appearance[showsCustomEmojis: AppearanceTexts.name.id] = !shows
        settings.appearance[showsCustomEmojis: AppearanceTexts.body.id] = !shows
        let url = try #require(URL(string: "https://example.com/blob.png"))
        let blob = CustomEmoji(shortcode: "blob", url: url, staticUrl: url)
        let date = Date(timeIntervalSince1970: 0)
        let bob = Account(id: "2", username: "bob", acct: "bob", displayName: ":blob:Bob", avatar: nil, emojis: [blob])
        let me = Account(id: "1", username: "me", acct: "me", displayName: "Me", avatar: nil)
        let mine = Status(id: "s", createdAt: date, account: me, content: "<p>本文:blob:</p>", spoilerText: "", url: nil, emojis: [blob])
        let favourite = MastodonNotification(id: "1", type: .favourite, createdAt: date, account: bob, status: mine)
        let configuration = try #require(makeViewController(settings).contentConfiguration(for: favourite, base: .cell()) as? NotificationContentConfiguration)
        func attachments(in text: NSAttributedString) -> Int {
            var count = 0
            text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                if value != nil { count += 1 }
            }
            return count
        }
        // 誰が何をしたかの行の先頭には、名前の前のアバターがある。
        #expect(attachments(in: configuration.header) == (shows ? 2 : 1))
        #expect(attachments(in: configuration.body.text) == (shows ? 1 : 0))
    }

    /// 名前の前のアバターと名前の間隔は設定値だけ広がる。NSTextAttachmentの文字には字送りが効かないため、字送りが効く文字を使って間隔を空ける。
    @Test func headerAvatarNameSpacingWidensHeader() throws {
        func headerWidth(spacing: Double) throws -> CGFloat {
            let settings = AppSettings.isolated()
            settings.setValue(spacing, for: NotificationAppearanceCatalog.headerAvatarNameSpacing)
            let notification = try #require(notifications().first { $0.type == .follow })
            let configuration = try #require(makeViewController(settings).contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)
            let label = UILabel()
            label.attributedText = configuration.header
            return label.intrinsicContentSize.width
        }
        #expect(abs(try headerWidth(spacing: 20) - headerWidth(spacing: 0) - 20) < 0.5)
    }

    /// グループ化通知のアバターは、行幅に収まらないほど大きくしてもサイズを保ったまま行の内側でクリップする。
    @Test func largeGroupAvatarsStayInsideRow() throws {
        let settings = AppSettings.isolated()
        settings.setValue(200, for: NotificationAppearanceCatalog.groupAvatarSize)
        let notification = try #require(notifications().first { $0.isGroup })
        let view = makeViewController(settings).contentConfiguration(for: notification, base: .cell()).makeContentView()
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let avatars = allSubviews(of: view).compactMap { $0 as? AvatarView }
        #expect(avatars.count == 2)
        for avatar in avatars {
            #expect(avatar.bounds.size == CGSize(width: 200, height: 200))
        }
        // 表示範囲は、行の右余白より内側に収まる。
        let visible = avatars.map { avatar in
            var rect = avatar.convert(avatar.bounds, to: view)
            var ancestor = avatar.superview
            while let current = ancestor, current !== view {
                if current.clipsToBounds { rect = rect.intersection(current.convert(current.bounds, to: view)) }
                ancestor = current.superview
            }
            return rect
        }
        for rect in visible where !rect.isNull {
            #expect(rect.maxX <= 402 - settings.rowMargins.trailing + 0.5)
        }
    }

    /// グループ化通知のアバターサイズを0にすると、表示しないアバター画像をプリフェッチしない。
    @Test func zeroGroupAvatarSizeSkipsPrefetch() throws {
        let settings = AppSettings.isolated()
        settings.setValue(0, for: NotificationAppearanceCatalog.groupAvatarSize)
        let notification = try #require(notifications().first { $0.isGroup })
        #expect(makeViewController(settings).avatarKeys(for: notification).isEmpty)
    }

    private func allSubviews(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + allSubviews(of: $0) }
    }

    /// 名前の前のアバターは、文字サイズによらず設定サイズで描画し、行に収まるときはテキスト行の上下中央に配置する。
    @Test func headerAvatarKeepsSizeAcrossTextSizes() throws {
        let settings = AppSettings.isolated()
        settings.setValue(20, for: NotificationAppearanceCatalog.headerAvatarSize)
        settings.setValue(10, for: AppearanceTexts.notificationHeader.size)
        let notification = try #require(notifications().first { $0.type == .follow })
        let configuration = try #require(makeViewController(settings).contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)
        let header = configuration.header
        var attachment: NSTextAttachment?
        var index = 0
        header.enumerateAttribute(.attachment, in: NSRange(location: 0, length: header.length)) { value, range, stop in
            guard let value = value as? NSTextAttachment else { return }
            attachment = value
            index = range.location
            stop.pointee = true
        }
        let bounds = try #require(attachment).bounds
        let font = try #require(header.attribute(.font, at: index + 1, effectiveRange: nil) as? UIFont)
        #expect(bounds.size == CGSize(width: 20, height: 20))
        #expect(abs(bounds.midY - (font.ascender + font.descender) / 2) < 0.001)
    }

    /// 名前の前のアバターは、どのサイズでも字面の下端より下に出ない。下に続くハンドルや再掲する投稿は字面の下端を基準に配置するため、はみ出すと重なる。
    @Test(arguments: [10.0, 17, 100, 200])
    func headerAvatarStaysAboveGlyphBottom(side: Double) throws {
        let settings = AppSettings.isolated()
        settings.setValue(side, for: NotificationAppearanceCatalog.headerAvatarSize)
        let notification = try #require(notifications().first { $0.type == .follow })
        let configuration = try #require(makeViewController(settings).contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)
        let header = configuration.header
        var attachment: NSTextAttachment?
        var index = 0
        header.enumerateAttribute(.attachment, in: NSRange(location: 0, length: header.length)) { value, range, stop in
            guard let value = value as? NSTextAttachment else { return }
            attachment = value
            index = range.location
            stop.pointee = true
        }
        let bounds = try #require(attachment).bounds
        let font = try #require(header.attribute(.font, at: index + 1, effectiveRange: nil) as? UIFont)
        #expect(abs(bounds.height - side) < 0.001)
        #expect(bounds.minY >= -font.pointSize * GlyphMetrics.emBoxDescent - 0.001)
    }

    /// 名前の前のアバターを文字より大きくすると、行がアバターの分だけ高くなり、アバターは行の上余白より上にはみ出ない。
    /// 文がアバターから始まる文言で、アバターの文字からフォントを取得できずに文字の高さで計算すると、上の行にめり込む。
    @Test(arguments: [18.0, 60, 200])
    func headerAvatarStaysBelowTopMargin(side: Double) throws {
        let settings = AppSettings.isolated()
        settings.setValue(side, for: NotificationAppearanceCatalog.headerAvatarSize)
        let notification = try #require(notifications().first { $0.type == .follow })
        let view = try #require(makeViewController(settings).contentConfiguration(for: notification, base: .cell()).makeContentView() as? NotificationContentView)
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let avatar = try #require(view.previewFrames()[.notificationHeaderAvatar]?.first)
        #expect(avatar.minY >= settings.rowMargins.top - 0.5, "アバターの上端が\(avatar.minY)で、上の余白\(settings.rowMargins.top)より上に出ました")
    }

    /// 名前の前のアバターサイズを0にすると、アバターも間隔も配置しない。
    @Test func headerAvatarSizeZeroRemovesAvatar() throws {
        let settings = AppSettings.isolated()
        settings.setValue(0, for: NotificationAppearanceCatalog.headerAvatarSize)
        let vc = makeViewController(settings)
        let notification = try #require(notifications().first { $0.type == .follow })
        let configuration = try #require(vc.contentConfiguration(for: notification, base: .cell()) as? NotificationContentConfiguration)
        #expect(configuration.header.string == "Bobにフォローされました")
        #expect(vc.avatarKeys(for: notification).isEmpty)
    }
}
