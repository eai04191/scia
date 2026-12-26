import SciaCore
import Testing
import SciaTesting
import TextKit2Label
import UIKit
@testable import Scia

/// 名前とハンドルを2段に分けるレイアウトと、アバターの下を空けないレイアウト。
@Suite(.scratch, .failureState)
@MainActor
struct PostHeaderLayoutTests {
    /// - Parameter displayName: 投稿者の表示名。nilなら生成した投稿のまま。
    /// - Parameter media: 画像を1枚付け、本文を空にする。
    private func status(displayName: String? = nil, media: Bool = false) throws -> Status {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        let account = displayName.map { Account(id: base.account.id, username: base.account.username, acct: base.account.acct, displayName: $0, avatar: base.account.avatar) } ?? base.account
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: URL(string: "https://files.example.social/original/1.png"),
            previewUrl: URL(string: "https://files.example.social/small/1.png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_200, height: 900))
        )
        return Status(
            id: base.id,
            createdAt: base.createdAt,
            account: account,
            content: media ? "" : "<p>本文の1行目です。</p>",
            spoilerText: "",
            url: nil,
            mediaAttachments: media ? [attachment] : []
        )
    }

    private func configuration(displayName: String? = nil, media: Bool = false, _ change: (AppSettings) -> Void) throws -> PostContentConfiguration {
        let settings = AppSettings.isolated()
        change(settings)
        let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        return timeline.contentConfiguration(for: try status(displayName: displayName, media: media), base: .cell())
    }

    /// タイムラインのセルと同じ条件で高さを計測してレイアウトし、各部品のフレームを返す。
    private func frames(of configuration: PostContentConfiguration, width: CGFloat = 402) -> (view: PostContentView, frames: AppearancePreviewFrames) {
        let view = PostContentView(configuration: configuration)
        let size = view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        return (view, view.previewFrames())
    }

    @Test func stackedNamePutsSecondPartBelowFirstLine() throws {
        let configuration = try configuration { $0.useStandardLayout(stacksNames: true) }
        let frames = frames(of: configuration).frames
        let first = try #require(frames[.nameFirstLineGlyphs]?.first)
        let second = try #require(frames[.nameSecondLineGlyphs]?.first)
        let primary = try #require(frames[.namePrimary]?.first)
        let secondary = try #require(frames[.nameSecondary]?.first)
        let time = try #require(frames[.time]?.first)
        let body = try #require(frames[.bodyGlyphs]?.first)

        // 名前の行、ハンドル、本文は、投稿者と本文のグループに並ぶので、どのあいだも同じ間隔にする。
        #expect(abs(second.minY - first.maxY - configuration.metrics.nameBodySpacing) < 0.5)
        #expect(abs(secondary.minX - primary.minX) < 0.5)
        // 時刻は1段目の右端に残す。
        #expect(time.midY > first.minY && time.midY < first.maxY)
        #expect(time.maxX > secondary.maxX - 0.5)
        #expect(abs(body.minY - second.maxY - configuration.metrics.nameBodySpacing) < 0.5)
    }

    /// 2段表示のとき、名前と時刻の最小間隔は1段目の名前と時刻の間で計測する。2段目は時刻と横に並ばないため、そこから測ると幅が0になる。
    @Test func stackedNameTimeGapIsMeasuredOnFirstLine() throws {
        let configuration = try configuration(displayName: String(repeating: "とても長い名前", count: 10)) { $0.useStandardLayout(stacksNames: true) }
        let frames = frames(of: configuration).frames
        let gap = try #require(frames[.nameTimeMinGap]?.first)

        #expect(abs(gap.width - configuration.metrics.nameTimeSpacing) < 0.5, "\(gap)")
    }

    /// 本文のない投稿で2段目がアバターより下にあっても、VoiceOverで指でなぞったときに投稿にフォーカスが止まるよう、アクセシビリティフレームに2段目を含める。
    @Test func accessibilityFrameCoversSecondNameLine() throws {
        let configuration = try configuration(media: true) {
            $0.postLayout = PostLayout.standard(wrapsBelowAvatar: false, stacksNames: true).settingGap(around: .handle, to: .length(80))
        }
        let view = frames(of: configuration).view
        let second = try #require(view.previewFrames()[.nameSecondary]?.first)
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)

        #expect(element.accessibilityFrameInContainerSpace.contains(CGPoint(x: second.midX, y: second.midY)))
    }

    /// 名前を1つしか表示しない設定では、2段に分ける設定でも1段のままにする。
    @Test func singleNamePartStaysOnOneLine() throws {
        let configuration = try configuration {
            $0.useStandardLayout(stacksNames: true)
            $0.removeFromLayout(.handle)
        }
        let frames = frames(of: configuration).frames

        #expect(!configuration.isNameStacked)
        #expect(frames[.nameSecondLineGlyphs] == nil)
    }

    /// 2段に分けた後に1段へ戻すと、2つ目の要素は1段目の名前の後ろに戻る。
    @Test func unstackingReturnsSecondPartToFirstLine() throws {
        let stacked = try configuration { $0.useStandardLayout(stacksNames: true) }
        let view = frames(of: stacked).view
        view.configuration = try configuration { _ in }
        view.frame.size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.layoutIfNeeded()
        let frames = view.previewFrames()
        let primary = try #require(frames[.namePrimary]?.first)
        let secondary = try #require(frames[.nameSecondary]?.first)

        #expect(abs(secondary.midY - primary.midY) < 2)
        #expect(secondary.minX > primary.maxX)
    }

    /// アバターの下を空けない場合、本文は行の左余白から始まる。
    /// アバターの上端は名前の1段目の字面（em枠）の上端に揃う。ラベル行の上端（フォントのascender）に揃えると、字面がアバターより下がる。
    /// コンテキスト行がなければ、アバターの上端は行の上余白の位置になる。
    @Test(arguments: [false, true])
    func avatarTopMatchesNameGlyphTop(stacked: Bool) throws {
        let configuration = try configuration(displayName: "とても長い名前のアカウント") { $0.useStandardLayout(stacksNames: stacked) }
        let frames = frames(of: configuration).frames
        let avatar = try #require(frames[.avatar]?.first)
        let name = try #require(frames[.nameGlyphs]?.first)

        #expect(abs(avatar.minY - name.minY) < 0.5, "アバター \(avatar.minY) 名前 \(name.minY)")
        #expect(abs(avatar.minY - configuration.metrics.margins.top) < 0.5)
    }

    /// ブーストのコンテキスト行がある場合、アバターの上端はその行から一定の間隔の位置にあり、名前のフォントサイズや絵文字サイズの影響を受けない。名前の字面の上端はアバターの上端に揃う。
    /// 時刻を大きくしたときにアバターを名前に揃えて時刻を上へはみ出させる仕様は、`EmojiDrawingTests`で確認する。
    @Test func boostedAvatarStaysBelowContextLine() throws {
        func frames(displayName: String, _ change: (AppSettings) -> Void) throws -> AppearancePreviewFrames {
            let settings = AppSettings.isolated()
            change(settings)
            let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
            let original = try status(displayName: displayName)
            let booster = try #require(StatusFactory.make(count: 1, startingAt: 200).first)
            let boost = Status(id: booster.id, createdAt: booster.createdAt, account: booster.account, content: "", spoilerText: "", url: nil, reblog: original)
            return self.frames(of: timeline.contentConfiguration(for: boost, base: .cell())).frames
        }
        let plain = try frames(displayName: "名前") { _ in }
        // 大きくした絵文字と大きな時刻は、名前の行のラベルの上の空きと字面の上端を、名前だけのときと違う高さにする。
        let nameEmojiScale = try #require(AppearanceTexts.name.emojiScale)
        let large = try frames(displayName: "名前😀") {
            $0.setValue(2, for: nameEmojiScale)
            $0.setValue(30, for: AppearanceTexts.time.size)
        }

        for frames in [plain, large] {
            let context = try #require(frames[.contextLine]?.first)
            let avatar = try #require(frames[.avatar]?.first)
            #expect(avatar.minY > context.maxY)
        }
        let avatar = try #require(plain[.avatar]?.first)
        let name = try #require(plain[.nameGlyphs]?.first)
        #expect(abs(avatar.minY - name.minY) < 0.5, "アバター \(avatar.minY) 名前 \(name.minY)")
        let plainGap = try #require(plain[.avatar]?.first).minY - #require(plain[.contextLine]?.first).maxY
        let largeGap = try #require(large[.avatar]?.first).minY - #require(large[.contextLine]?.first).maxY
        #expect(abs(plainGap - largeGap) < 0.5, "名前だけ \(plainGap) 絵文字と時刻 \(largeGap)")
    }

    /// 投稿コンテキストの高さは、コンテキスト行の有無によるコンテンツ位置の差分。アバターを配置しないレイアウトでも同様で、スレッドを開く際にコンテンツ位置を合わせるのに使う。
    @Test(arguments: [false, true])
    func contextHeightIsTheShiftOfTheContent(removesAvatar: Bool) throws {
        let settings = AppSettings.isolated()
        if removesAvatar { settings.removeFromLayout(.avatar) }
        let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        let original = try status()
        let booster = try #require(StatusFactory.make(count: 1, startingAt: 200).first)
        let boost = Status(id: booster.id, createdAt: booster.createdAt, account: booster.account, content: "", spoilerText: "", url: nil, reblog: original)
        let plain = frames(of: timeline.contentConfiguration(for: original, base: .cell()))
        let boosted = frames(of: timeline.contentConfiguration(for: boost, base: .cell()))
        let plainName = try #require(plain.frames[.nameGlyphs]?.first)
        let boostedName = try #require(boosted.frames[.nameGlyphs]?.first)
        #expect(abs(boosted.view.contextHeight - (boostedName.minY - plainName.minY)) < 0.5, "\(boosted.view.contextHeight)")
    }

    /// アバターより狭い固定幅のコンテナにアバターを入れても、アバター自体は縮小せず、コンテナのoverflow設定に従って表示する。本文はコンテナのすぐ右から始まる。
    @Test(arguments: [(PostLayout.Overflow.fade(20), [0, 0, 40, 60, 60] as [Double]), (.clip, [0, 0, 60, 60]), (.visible, [])])
    func avatarWiderThanFixedBoxFollowsTheBox(overflow: PostLayout.Overflow, locations: [Double]) throws {
        let configuration = try configuration {
            $0.setValue(100, for: AppearanceCatalog.avatarSize)
            $0.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .length(8), children: [
                .stack(.vertical, overflow: overflow, length: .fixed(60), [.part(.avatar, length: .fit)]),
                .stack(.vertical, gap: .level(.s2), [.part(.name, length: .fit), .part(.body, length: .fit)]),
            ])))
        }
        let view = frames(of: configuration).view
        let avatar = try #require(view.descendants(of: AvatarView.self).first { !$0.isHidden && $0.bounds.width > 99 })
        let mask = avatar.superview?.layer.mask as? CAGradientLayer
        let body = try #require(view.previewFrames()[.bodyGlyphs]?.first)
        let leading = configuration.metrics.margins.leading

        #expect(avatar.bounds.width == 100)
        #expect((mask?.locations?.map { ($0.doubleValue * 100).rounded() } ?? []) == locations)
        #expect(abs(body.minX - (leading + 68)) < 0.5, "\(body)")
        // 見せない部分を選択しても、アバターは受けない。
        let hidden = avatar.convert(CGPoint(x: 80, y: 50), to: view)
        #expect((view.hitTest(hidden, with: nil) === avatar) == locations.isEmpty)
    }

    /// 収まらない名前は標準レイアウトのコンテナのoverflow設定（フェード、既定のフェード幅）に従い、名前・ハンドルコンテナの終端からその幅分だけ手前からフェードさせる。名前と時刻の間は従来どおり最小間隔を取る。
    @Test(arguments: [false, true])
    func longNameFadesAtTheBoxEdge(stacksNames: Bool) throws {
        let configuration = try configuration(displayName: String(repeating: "とても長い名前", count: 10)) { $0.useStandardLayout(stacksNames: stacksNames) }
        let view = frames(of: configuration).view
        let name = try #require(view.descendants(of: FadingLabel.self).first { $0.attributedText?.string.hasPrefix("とても長い名前") == true })
        let mask = try #require(name.layer.mask as? CAGradientLayer)
        let locations = try #require(mask.locations?.map { CGFloat($0.doubleValue) * name.bounds.width })
        let visibleEnd = name.convert(CGPoint(x: locations[3], y: 0), to: view).x
        let time = try #require(view.previewFrames()[.time]?.first)

        #expect(abs(locations[3] - locations[2] - PostLayout.Overflow.defaultFadeWidth) < 0.5, "\(locations)")
        #expect(abs(time.minX - visibleEnd - configuration.metrics.nameTimeSpacing) < 0.5, "\(visibleEnd) \(time)")
    }

    /// クリップされたアバターの下に返信をつなぐ線を引くときは、表示されている部分の中心に引き、クリップ外の本文に重ねない。
    @Test func replyLineFollowsClippedAvatar() throws {
        let configuration = try configuration {
            $0.setValue(100, for: AppearanceCatalog.avatarSize)
            $0.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .length(8), children: [
                .stack(.vertical, overflow: .clip, length: .fixed(20), [.part(.avatar, length: .fit)]),
                .stack(.vertical, gap: .level(.s2), [.part(.name, length: .fit), .part(.body, length: .fit)]),
            ])))
        }
        let view = frames(of: configuration).view
        let line = try #require(view.previewFrames()[.replyLineSlot]?.first ?? view.subviews.first { $0.bounds.width <= 4 && $0.bounds.height > 0 }?.frame)
        let leading = configuration.metrics.margins.leading

        #expect(line.midX < leading + 20, "\(line)")
    }

    /// 本文を名前と横に並べてベースラインで揃えると、文字の大きさが違っても、本文の1行目のベースラインが名前のベースラインに揃う。
    @Test func bodyBesideNameAlignsByBaseline() throws {
        let configuration = try configuration(displayName: "名前") {
            $0.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, alignment: .firstBaseline, gap: .level(.s2), children: [.part(.name), .part(.body)])))
            $0.setValue(30, for: AppearanceTexts.body.size)
        }
        let view = frames(of: configuration).view
        func baseline(of text: String) throws -> CGFloat {
            let label = try #require(view.descendants(of: TextKitLabel.self).first { !$0.isHidden && $0.attributedText?.string.contains(text) == true })
            return label.convert(CGPoint.zero, to: view).y + label.textKitBaselines(width: label.bounds.width).first
        }
        let name = try baseline(of: "名")
        let body = try baseline(of: "本文")
        #expect(abs(name - body) < 0.5, "名前 \(name) 本文 \(body)")
    }

    /// アバターを右に配置すると、投稿コンテキストのアイコンは行の左余白の内側先頭に配置し、名前行のフレームはテキスト列（アバターの左）に収める。
    /// アバターが左にある前提で計算すると、アイコンが左余白の外へはみ出し、フレームがアバターの下まで伸びてしまう。
    @Test func avatarOnTheRightKeepsHeaderInsideTheTextColumn() throws {
        let settings = AppSettings.isolated()
        settings.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .level(.s2), children: [
            .stack(.vertical, gap: .level(.s2), [
                .stack(.horizontal, alignment: .firstBaseline, gap: .level(.s1), [.part(.contextSymbol, length: .fit), .part(.contextAvatar, length: .fit), .part(.contextText, length: .fit)]),
                .part(.name), .part(.body),
            ]),
            .part(.avatar, length: .fit),
        ])))
        let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        let original = try status(displayName: "名前")
        let booster = try #require(StatusFactory.make(count: 1, startingAt: 200).first)
        let boost = Status(id: booster.id, createdAt: booster.createdAt, account: booster.account, content: "", spoilerText: "", url: nil, reblog: original)
        let configuration = timeline.contentConfiguration(for: boost, base: .cell())
        let (_, frames) = frames(of: configuration)
        let leading = configuration.metrics.margins.leading
        let avatar = try #require(frames[.avatar]?.first)
        let symbol = try #require(frames[.contextSymbol]?.first)
        let row = try #require(frames[.nameRow]?.first)
        #expect(symbol.minX >= leading - 0.5, "アイコンが左の余白の外にあります: \(symbol)")
        #expect(abs(row.minX - leading) < 0.5 && row.maxX <= avatar.minX + 0.5, "名前の行の枠が文字の列に収まっていません: \(row) アバター \(avatar)")
    }

    /// 左に配置した大きなアバターが行の中央より右まで届いても、名前行のフレームはアバターの右側のテキスト列に配置する。
    @Test func largeLeadingAvatarKeepsNameRowRightOfIt() throws {
        let configuration = try configuration(displayName: "名前") {
            $0.setValue(100, for: AppearanceCatalog.rowPaddingLeading)
            $0.setValue(200, for: AppearanceCatalog.avatarSize)
        }
        let frames = frames(of: configuration, width: 390).frames
        let avatar = try #require(frames[.avatar]?.first)
        let row = try #require(frames[.nameRow]?.first)
        #expect(row.minX >= avatar.maxX - 0.5 && row.width > 0, "名前の行の枠が文字の列にありません: \(row) アバター \(avatar)")
    }

    /// アバターを配置しないレイアウトに切り替えると、以前表示していたアバターを残さない。
    @Test func avatarIsHiddenWhenTheLayoutDropsIt() throws {
        let settings = AppSettings.isolated()
        let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        let view = frames(of: timeline.contentConfiguration(for: try status(), base: .cell())).view
        settings.removeFromLayout(.avatar)
        view.configuration = timeline.contentConfiguration(for: try status(), base: .cell())
        view.layoutIfNeeded()
        let shown = view.descendants(of: AvatarView.self).filter { !$0.isHidden && $0.bounds.width > 0 }
        #expect(shown.isEmpty, "\(shown.map(\.frame))")
    }

    @Test func wrappedBodyStartsAtRowMargin() throws {
        let configuration = try configuration { $0.useStandardLayout(wrapsBelowAvatar: true) }
        let frames = frames(of: configuration).frames
        let body = try #require(frames[.bodyGlyphs]?.first)
        let avatar = try #require(frames[.avatar]?.first)

        #expect(abs(body.minX - configuration.metrics.margins.leading) < 0.5)
        #expect(body.minY >= avatar.maxY)
    }

    /// アバターの下を空けても、アバターと名前の位置は変わらない。本文を名前に寄せようとして名前行を縦に引き伸ばすと、名前が下へずれてしまう。
    @Test(arguments: [false, true])
    func wrappingKeepsHeaderInPlace(stacked: Bool) throws {
        let plain = frames(of: try configuration { $0.useStandardLayout(stacksNames: stacked) }).frames
        let wrapped = frames(of: try configuration {
            $0.useStandardLayout(wrapsBelowAvatar: true, stacksNames: stacked)
        }).frames

        for part in [AppearancePreviewPart.avatar, .nameGlyphs, .namePrimary, .time] {
            let before = try #require(plain[part]?.first)
            let after = try #require(wrapped[part]?.first)
            #expect(abs(before.minY - after.minY) < 0.5, "\(part) \(before) → \(after)")
        }
    }

    /// 本文は、アバターの下端と名前の字面の下端のうち、下にあるほうから離して置く。
    @Test(arguments: [8.0, 80.0])
    func wrappedBodyFollowsLowerOfAvatarAndName(avatarSize: Double) throws {
        var configuration = try configuration {
            $0.useStandardLayout(wrapsBelowAvatar: true, stacksNames: true)
        }
        configuration.metrics.avatarSize = avatarSize
        let frames = frames(of: configuration).frames
        let body = try #require(frames[.bodyGlyphs]?.first)
        let avatar = try #require(frames[.avatar]?.first)
        let name = try #require(frames[.nameGlyphs]?.first)
        let header = try #require(frames[.postHeader]?.first)

        #expect(abs(header.maxY - max(avatar.maxY, name.maxY)) < 0.5)
        #expect(abs(body.minY - header.maxY - configuration.metrics.nameBodySpacing) < 0.5)
    }

    /// アバターの下を空けないと、返信をつなぐ線を出す設定でも、線を出さない。
    @Test func wrappingHidesReplyLines() throws {
        var configuration = try configuration { $0.useStandardLayout(wrapsBelowAvatar: true) }
        configuration.replyConnection = ReplyConnection(above: true, below: true)
        let frames = frames(of: configuration).frames

        #expect(configuration.showsReplyLines)
        #expect(frames[.replyLineBelow] == nil)
    }

    /// 区切り線は行の本文の左端から引く。アバターの下を空けるときはアバター列の内側に収めず、空けないときは行の左余白から引く。
    /// メンションは投稿行と同じ扱いとし、お気に入りやフォローの通知行、アカウント行、ギャップや読み込めなかった投稿の行は常にテキスト列から引く。
    @Test(arguments: [false, true])
    func separatorStartsAtBodyLeading(wraps: Bool) throws {
        let settings = AppSettings.isolated()
        settings.useStandardLayout(wrapsBelowAvatar: wraps)
        let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        let status = try status()
        let margin = settings.rowMargins.leading
        let textColumn: CGFloat = settings.rowMargins.leading + settings.value(of: AppearanceCatalog.avatarSize) + settings.layoutSpacing(.s2)
        let mention = MastodonNotification(id: "1", type: .mention, createdAt: Date(timeIntervalSince1970: 0), account: status.account, status: status)
        let favourite = MastodonNotification(id: "2", type: .favourite, createdAt: Date(timeIntervalSince1970: 0), account: status.account, status: status)
        let follow = MastodonNotification(id: "3", type: .follow, createdAt: Date(timeIntervalSince1970: 0), account: status.account, status: nil)

        #expect(timeline.separatorLeadingInset(for: .status(status)) == (wraps ? margin : textColumn))
        #expect(timeline.separatorLeadingInset(for: .notification(mention)) == (wraps ? margin : textColumn))
        #expect(timeline.separatorLeadingInset(for: .notification(favourite)) == textColumn)
        #expect(timeline.separatorLeadingInset(for: .notification(follow)) == textColumn)
        #expect(timeline.separatorLeadingInset(for: .account(status.account)) == textColumn)
        #expect(timeline.separatorLeadingInset(for: .gap(TimelineGap(newerID: "2", olderID: "1"))) == textColumn)
        #expect(timeline.separatorLeadingInset(for: .unreadable(UnreadableItem(id: "u", url: nil))) == textColumn)
    }
}
