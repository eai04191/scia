import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// 「外観」の「投稿」で、投稿の部品を表示しない設定のテスト。仕様はdocs/appearance.mdの「部品の中を表示しない」にある。
@Suite(.scratch, .failureState)
@MainActor
struct HiddenPostPartsTests {
    private func status(content: String = "<p>本文の1行目です。</p>", spoilerText: String = "", visibility: Status.Visibility = .public, edited: Bool = false, media: Bool = false) throws -> Status {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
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
            account: base.account,
            content: content,
            spoilerText: spoilerText,
            url: nil,
            mediaAttachments: media ? [attachment] : [],
            visibility: visibility,
            editedAt: edited ? base.createdAt : nil
        )
    }

    private func timeline(_ change: (AppSettings) -> Void) -> TimelineViewController {
        let settings = AppSettings.isolated()
        change(settings)
        return TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
    }

    /// タイムラインのセルと同じ条件で高さを計測してレイアウトする。
    private func laidOut(_ configuration: PostContentConfiguration) -> PostContentView {
        let view = PostContentView(configuration: configuration)
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        return view
    }

    private func visibleLabels(in view: UIView) -> [UILabel] {
        view.subviews.filter { !$0.isHidden }.flatMap { subview in
            (subview as? UILabel).map { [$0] } ?? visibleLabels(in: subview)
        }
    }

    private func spokenLabel(of view: PostContentView) throws -> String {
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        return try #require(element.accessibilityLabel)
    }

    // MARK: 時刻

    /// 時刻を非表示にしても、公開範囲のアイコンと編集済みの「*」は配置されていれば表示する。
    @Test func hiddenTimeKeepsVisibilitySymbolAndEditedMark() throws {
        let configuration = timeline { $0.removeFromLayout(.time) }
            .contentConfiguration(for: try status(visibility: .private, edited: true), base: .cell())
        let view = laidOut(configuration)

        let labels = visibleLabels(in: view)
        let symbol = try #require(labels.first { label in label.attributedText.map { $0.length == 1 && $0.attribute(.attachment, at: 0, effectiveRange: nil) != nil } ?? false })
        let mark = try #require(labels.first { $0.text == "*" })
        // アイコンと「*」の後ろに時刻のテキストを表示しない。
        #expect(!labels.contains { $0 !== mark && $0.frame.minX > mark.frame.maxX && abs($0.frame.midY - mark.frame.midY) < 1 })
        #expect(symbol.frame.maxX <= mark.frame.minX)
        let frames = view.previewFrames()
        #expect(frames[.visibilitySymbol] != nil)
        #expect(frames[.editedMark] != nil)
    }

    /// 時刻・アイコン・「*」のいずれも配置しなければ、時刻ラベルを表示しない。
    @Test func hiddenTimeWithoutMarksHidesTimeLabel() throws {
        let configuration = timeline { $0.removeFromLayout(.time, .visibility, .edited) }
        .contentConfiguration(for: try status(visibility: .private, edited: true), base: .cell())
        let view = laidOut(configuration)

        #expect(view.previewFrames()[.time] == nil)
        // 非表示にしたアイコンと「*」のプレビュー位置は、名前行の右端に示す。
        #expect(view.previewFrames()[.visibilitySymbol] != nil)
        #expect(view.previewFrames()[.editedMark] != nil)
        #expect(try spokenLabel(of: view).contains("フォロワーのみ、編集済み、"))
    }

    // MARK: 名前の行

    /// 名前とハンドルを配置しなければどちらも表示せず、時刻は右端に残す。VoiceOverでは誰の投稿かを読み上げる。
    @Test func noNamesKeepTimeAtTrailingEdge() throws {
        let post = try status()
        let shown = laidOut(timeline { _ in }.contentConfiguration(for: post, base: .cell())).previewFrames()
        let view = laidOut(timeline { $0.removeFromLayout(.name, .handle) }.contentConfiguration(for: post, base: .cell()))
        let frames = view.previewFrames()

        #expect(frames[.namePrimary] == nil)
        #expect(frames[.nameSecondary] == nil)
        #expect(frames[.time]?.first?.maxX == shown[.time]?.first?.maxX)
        #expect(try spokenLabel(of: view).contains(post.account.displayNameOrUsername))
    }

    /// 名前行の部品を配置しないと、名前と時刻を描画しない。VoiceOverでは名前と時刻を読み上げる。
    @Test(arguments: [false, true])
    func hiddenNameRowIsStillSpoken(stacked: Bool) throws {
        let post = try status(visibility: .private, edited: true)
        let view = laidOut(timeline {
            $0.useStandardLayout(stacksNames: stacked)
            $0.removeFromLayout(.name, .handle, .time, .visibility, .edited)
        }.contentConfiguration(for: post, base: .cell()))
        let frames = view.previewFrames()
        let avatar = try #require(frames[.avatar]?.first)
        let body = try #require(frames[.bodyGlyphs]?.first)

        #expect(frames[.nameRow] == nil)
        #expect(frames[.namePrimary] == nil)
        #expect(frames[.nameSecondary] == nil)
        #expect(frames[.time] == nil)
        #expect(frames[.nameRowSlot] != nil)
        #expect(abs(body.minY - avatar.minY) < 0.5, "\(body) \(avatar)")
        #expect(visibleLabels(in: view).allSatisfy { $0.attributedText?.string.contains("*") != true })
        let spoken = try spokenLabel(of: view)
        #expect(spoken.contains(post.account.displayNameOrUsername))
        #expect(spoken.contains("フォロワーのみ、編集済み、"))
    }

    /// アバターの下を空けないレイアウトで名前行の部品を配置しない場合、本文はアバターの下から配置する。
    @Test func hiddenNameRowPutsBodyBelowAvatarWhenWrapping() throws {
        let configuration = timeline {
            $0.useStandardLayout(wrapsBelowAvatar: true)
            $0.removeFromLayout(.name, .handle, .time, .visibility, .edited)
        }.contentConfiguration(for: try status(), base: .cell())
        let frames = laidOut(configuration).previewFrames()
        let avatar = try #require(frames[.avatar]?.first)
        let body = try #require(frames[.bodyGlyphs]?.first)

        #expect(abs(body.minY - avatar.maxY - configuration.metrics.nameBodySpacing) < 0.5, "\(body) \(avatar)")
        #expect(abs(body.minX - configuration.metrics.margins.leading) < 0.5)
    }

    // MARK: アバター

    /// アバターを配置しない場合、アバター列とテキスト列の間隔を取らず、名前と本文を行の左余白から配置する。
    @Test func hiddenAvatarRemovesItsColumn() throws {
        let configuration = timeline { $0.removeFromLayout(.avatar) }.contentConfiguration(for: try status(), base: .cell())
        let view = laidOut(configuration)
        let frames = view.previewFrames()
        let leading = configuration.metrics.margins.leading

        #expect(configuration.avatar == nil)
        #expect(frames[.avatar] == nil)
        #expect(abs(try #require(frames[.namePrimary]?.first).minX - leading) < 0.5)
        #expect(abs(try #require(frames[.bodyGlyphs]?.first).minX - leading) < 0.5)
    }

    /// アバターも名前行の部品も配置しない投稿では、本文だけを上下の余白の間に配置する。
    @Test func bodyAloneFillsRowBetweenMargins() throws {
        let post = try status(content: "<p>1行目</p><p>2行目</p><p>3行目</p><p>4行目</p>")
        let shown = laidOut(timeline { _ in }.contentConfiguration(for: post, base: .cell()))
        let configuration = timeline { $0.removeFromLayout(.avatar, .name, .handle, .time, .visibility, .edited) }.contentConfiguration(for: post, base: .cell())
        let view = laidOut(configuration)
        let body = try #require(view.previewFrames()[.bodyGlyphs]?.first)
        let shownBody = try #require(shown.previewFrames()[.bodyGlyphs]?.first)

        #expect(abs(body.minY - configuration.metrics.margins.top) < 0.5, "\(body)")
        // 本文の下の余白は、名前行とアバターを表示しているときと同じ。
        #expect(abs((view.bounds.maxY - body.maxY) - (shown.bounds.maxY - shownBody.maxY)) < 0.5, "\(body) \(view.bounds)")
    }

    /// 標準レイアウトでアバターを配置しない場合、テキスト列は行の左余白から始まり、投稿コンテキストのアイコンはテキストの左に配置する。アイコンはグリッドのフレーム外に出るため、表示されるかはグリッドのoverflow設定で決まる。
    @Test func hiddenAvatarPlacesContextSymbolLeftOfText() throws {
        let original = try status()
        let booster = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: original.account.avatar)
        let boost = Status(id: "200", createdAt: original.createdAt, account: booster, content: "", spoilerText: "", url: nil, reblog: original)
        let configuration = timeline {
            $0.removeFromLayout(.avatar, .contextAvatar)
        }.contentConfiguration(for: boost, base: .cell())
        let frames = laidOut(configuration).previewFrames()
        let symbol = try #require(frames[.contextSymbol]?.first)
        let text = try #require(frames[.contextText]?.first)

        let settings = AppSettings.isolated()
        #expect(abs(text.minX - configuration.metrics.margins.leading) < 0.5, "\(text)")
        #expect(abs(text.minX - symbol.maxX - settings.layoutSpacing(.s1)) < 0.5, "\(symbol) \(text)")
    }

    /// 投稿コンテキストのアバターを配置しない場合はプリフェッチしない。新着の挿入はプリフェッチしたアバターを待つため、表示しないアバターを待たせない。
    @Test func hiddenContextSkipsContextAvatar() throws {
        let original = try status()
        let booster = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: URL(string: "https://example.com/bob.png"))
        let boost = Status(id: "200", createdAt: original.createdAt, account: booster, content: "", spoilerText: "", url: nil, reblog: original)
        let shown = timeline { _ in }.avatarKeys(for: boost)
        let hidden = timeline { $0.removeFromLayout(.contextAvatar) }.avatarKeys(for: boost)

        #expect(shown.count == 2)
        #expect(hidden.count == 1)
    }

    // MARK: 中身

    /// 本文を非表示にすると、本文の配置位置（スロット）だけを示し、行は本文の分だけ低くなる。
    @Test func hiddenBodyIsNotDrawn() throws {
        let post = try status()
        let shown = laidOut(timeline { _ in }.contentConfiguration(for: post, base: .cell()))
        let view = laidOut(timeline { $0.removeFromLayout(.body) }.contentConfiguration(for: post, base: .cell()))
        let frames = view.previewFrames()

        #expect(frames[.bodyText] == nil)
        #expect(frames[.bodySlot] != nil)
        #expect(view.bounds.height <= shown.bounds.height)
        #expect(try !spokenLabel(of: view).contains("本文の1行目"))
    }

    /// 本文を配置しなくても、添付ファイルは表示する。
    @Test func hiddenBodyKeepsMedia() throws {
        let frames = laidOut(timeline { $0.removeFromLayout(.body) }.contentConfiguration(for: try status(media: true), base: .cell())).previewFrames()

        #expect(frames[.bodyText] == nil)
        #expect(frames[.media] != nil)
    }

    /// 注意書きを配置しないと開く手段がないため、「注意書きを開いたとき」設定の本文は、注意書きのある投稿では表示しない（docs/post-layout.mdの「部品を置かないとき」）。
    @Test func hiddenSpoilerKeepsSpoilerOpenedBodyHidden() throws {
        let frames = laidOut(timeline { $0.removeFromLayout(.spoiler) }.contentConfiguration(for: try status(spoilerText: "ネタバレ"), base: .cell())).previewFrames()

        #expect(frames[.spoiler] == nil)
        #expect(frames[.spoilerSlot] != nil)
        #expect(frames[.bodyText] == nil)
    }

    /// 本文を「表示: いつも」にすれば、注意書きを閉じていても本文を出す（docs/post-layout.mdの「表示」）。
    @Test func alwaysVisibleBodyShowsUnderClosedSpoiler() throws {
        let timeline = timeline { settings in
            settings.postLayout = PostLayoutTree(settings.postLayout).setting(visibility: .always, isSingleLine: false, of: .part(.body))?.layout ?? settings.postLayout
        }
        let frames = laidOut(timeline.contentConfiguration(for: try status(spoilerText: "ネタバレ"), base: .cell())).previewFrames()

        #expect(frames[.spoiler] != nil)
        #expect(frames[.bodyText] != nil)
    }

    /// 注意書きのテキストと添付アイコンは、注意書きの文字列と、アイコンに対応する種類の名前を読み上げる。
    @Test func spoilerTextAndAttachmentSymbolsAreSpoken() throws {
        let timeline = timeline { settings in
            settings.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: [
                .part(.handle, length: .fit), .part(.spoilerText), .part(.attachmentSymbols, length: .fit),
            ])))
        }
        let spoken = try spokenLabel(of: laidOut(timeline.contentConfiguration(for: try status(spoilerText: "ネタバレ", media: true), base: .cell())))

        #expect(spoken.contains("ネタバレ"))
        #expect(spoken.contains(AttachmentSymbol.image.title))
    }

    /// 部品「注意書きの文字」として配置した注意書きも、外観設定のプレビューでそのテキストの位置を示す。
    @Test(arguments: [false, true])
    func placedSpoilerTextIsLocatedInPreview(isSingleLine: Bool) throws {
        let timeline = timeline { settings in
            settings.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
                .part(.name), .part(.spoilerText, isSingleLine: isSingleLine), .part(.body),
            ])))
        }
        let view = laidOut(timeline.contentConfiguration(for: try status(spoilerText: "ネタバレ"), base: .cell()))
        let label = try #require(visibleLabels(in: view).first { $0.attributedText?.string == "ネタバレ" })

        let frame = try #require(view.previewFrames()[.placedSpoilerText]?.first)
        #expect(frame.intersects(label.convert(label.bounds, to: view)))
    }

    /// 折り返さない設定の本文は、改行をつないで1行で描画し、指定幅より長ければはみ出させる。
    @Test func singleLineBodyStaysOnOneLineAndOverflows() throws {
        var body = PostLayout.Child.part(.body, length: .fit)
        body.isSingleLine = true
        let timeline = timeline { settings in
            settings.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, overflow: .fade(20), children: [body])))
        }
        let content = "<p>" + String(repeating: "長い本文の1行目です。", count: 10) + "</p><p>2段落目です。</p>"
        let view = laidOut(timeline.contentConfiguration(for: try status(content: content), base: .cell()))
        let frames = try #require(view.previewFrames()[.bodyText])
        #expect(frames.count == 1)
        let frame = try #require(frames.first)

        #expect(frame.maxX > view.bounds.width)
        // 折り返せば10行を超える長さなので、2行分より低ければ1行で描いている。
        #expect(frame.height < UIFont.preferredFont(forTextStyle: .body).lineHeight * 2)
    }

    /// メディアを配置しない場合、添付ファイルのサムネイルを並べない。
    @Test func hiddenMediaIsNotDrawn() throws {
        let frames = laidOut(timeline { $0.removeFromLayout(.media) }.contentConfiguration(for: try status(media: true), base: .cell())).previewFrames()

        #expect(frames[.media] == nil)
        #expect(frames[.mediaSlot] != nil)
        #expect(frames[.bodyText] != nil)
    }

    /// 長い本文が収まらない場合の扱いを「ぼかす」にしても、長い本文は省略する。その場で展開する操作はVoiceOverにも出さない。
    @Test func hiddenReadMoreKeepsBodyTruncated() throws {
        let long = try status(content: (1...40).map { "<p>\($0)行目</p>" }.joined())
        let shown = laidOut(timeline { _ in }.contentConfiguration(for: long, base: .cell()))
        let fading = try #require(PostLayoutTree(.standard).setting(lineLimit: LayoutLineLimit(threshold: 32, truncatedLines: 15, ending: .fade), inlineGap: .level(.s1), of: .part(.body))).layout
        let view = laidOut(timeline { $0.postLayout = fading }.contentConfiguration(for: long, base: .cell()))

        #expect(shown.previewFrames()[.readMore] != nil)
        #expect(view.previewFrames()[.readMore] == nil)
        #expect(abs(view.bounds.height - shown.bounds.height) < 0.5)
        let element = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        #expect(element.accessibilityCustomActions?.contains { $0.name == ReadMoreButton.title } != true)
    }

    /// リアクションの光を非表示にすると、お気に入りやブーストをした投稿でも光の高さを0にする。
    @Test func hiddenReactionGlowHasNoHeight() throws {
        let settings = AppSettings.isolated()
        settings.appearance.showsReactionGlow = false

        #expect(ReactionGlow.Style(tuning: TuningStore(defaults: nil), glow: PostPartAppearance.ReactionGlow(AppearanceSource(settings: settings))).height == 0)
    }

    // MARK: 指摘への対応

    /// 時刻を配置していなくても、読み上げ用の時刻は時間経過に応じて更新する。
    @Test func hiddenTimeStillRefreshesSpokenTime() throws {
        let post = try status()
        let view = PostContentView(configuration: timeline { $0.removeFromLayout(.time) }.contentConfiguration(for: post, base: .cell()))
        view.now = { post.createdAt.addingTimeInterval(10) }
        view.refreshTime(now: post.createdAt.addingTimeInterval(10))
        let before = try spokenLabel(of: view)
        view.now = { post.createdAt.addingTimeInterval(7_200) }
        view.refreshTime(now: post.createdAt.addingTimeInterval(7_200))

        #expect(try spokenLabel(of: view) != before)
    }

    /// 時刻と本文を横に並べると、時刻の幅によって本文の折り返しが変わり、行の高さが変わる。その場合は行の再描画を通知する。名前行に時刻を置く標準レイアウトでは高さは変わらない。
    @Test func timeRefreshReportsHeightChange() throws {
        let post = try status(content: "<p>" + String(repeating: "あ", count: 200) + "</p>")
        let beside = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, alignment: .firstBaseline, gap: .level(.s2), children: [
            .part(.body), .part(.time, length: .fit, priority: 1),
        ])))
        func refreshed(_ layout: PostLayout) -> (resized: Bool, before: CGFloat, after: CGFloat) {
            let view = laidOut(timeline { $0.postLayout = layout }.contentConfiguration(for: post, base: .cell()))
            view.refreshTime(now: post.createdAt.addingTimeInterval(1))
            let before = view.fittingHeight(width: view.bounds.width)
            let resized = view.refreshTime(now: post.createdAt.addingTimeInterval(60 * 60 * 24 * 400))
            return (resized, before, view.fittingHeight(width: view.bounds.width))
        }
        let changed = refreshed(beside)
        #expect(changed.resized == (abs(changed.after - changed.before) > 0.5))
        #expect(changed.resized, "時刻の幅で本文の折り返しが変わっていません: \(changed)")
        #expect(!refreshed(.standard).resized)
    }

    /// 名前とハンドルを配置しないときは構築しない。名前のカスタム絵文字の画像を読み込まないため。
    @Test func hiddenNameRowDoesNotRenderNames() throws {
        let configuration = timeline { $0.removeFromLayout(.name, .handle) }.contentConfiguration(for: try status(), base: .cell())

        #expect(configuration.nameParts.isEmpty)
    }

    /// レイアウトに配置していない本文と引用は、自動翻訳の対象にしない。
    @Test func hiddenBodyIsNotTranslated() throws {
        let post = try status()

        #expect(timeline { _ in }.translationSources(of: post).count == 1)
        #expect(timeline { $0.removeFromLayout(.body) }.translationSources(of: post).isEmpty)
    }

    /// カスタム絵文字のスイッチは、「本文」の設定は本文に、「名前の行」の設定は名前にだけ効く。非表示の絵文字は、ショートコードの文字列も出力しない。
    @Test func hiddenCustomEmojisAreNotDrawn() throws {
        let base = try status()
        let url = try #require(URL(string: "https://files.example.social/blob.png"))
        let emoji = CustomEmoji(shortcode: "blob", url: url, staticUrl: url)
        let account = Account(id: base.account.id, username: base.account.username, acct: base.account.acct, displayName: "名前:blob:", avatar: base.account.avatar, emojis: [emoji])
        let post = Status(id: base.id, createdAt: base.createdAt, account: account, content: "<p>前:blob:後</p>", spoilerText: "", url: nil, emojis: [emoji])
        let shown = timeline { _ in }.contentConfiguration(for: post, base: .cell())
        let hidden = timeline { $0.appearance[showsCustomEmojis: AppearanceTexts.body.id] = false }.contentConfiguration(for: post, base: .cell())

        #expect(shown.body.length == 3)
        #expect(hidden.body.string == "前後")
        #expect(hidden.nameParts.first?.length == shown.nameParts.first?.length)
        let hiddenName = timeline { $0.appearance[showsCustomEmojis: AppearanceTexts.name.id] = false }.contentConfiguration(for: post, base: .cell())
        #expect(hiddenName.nameParts.first?.string == "名前")
        #expect(hiddenName.body.length == shown.body.length)
        // 絵文字だけの本文は、あいだの空白や改行を残さず空にする。
        let emojiOnly = Status(id: base.id, createdAt: base.createdAt, account: account, content: "<p>:blob: :blob:</p><p>:blob:</p>", spoilerText: "", url: nil, emojis: [emoji])
        #expect(timeline { $0.appearance[showsCustomEmojis: AppearanceTexts.body.id] = false }.contentConfiguration(for: emojiOnly, base: .cell()).body.length == 0)
    }

    /// 本文の絵文字を絵文字ごとに「表示しない」にしたときも、絵文字だけの本文は、あいだの空白や改行を残さず空にする。
    /// 同じ本文でも「ショートコードで表示」なら、ショートコードの文字を残す。
    @Test func emojiOnlyBodyWithHiddenEmojiIsEmpty() throws {
        let base = try status()
        let url = try #require(URL(string: "https://files.example.social/blob.png"))
        let account = Account(id: base.account.id, username: "alice", acct: "alice@remote.example", displayName: "名前", avatar: base.account.avatar)
        let post = Status(
            id: base.id, createdAt: base.createdAt, account: account, content: "<p>:blob: :blob:</p><p>:blob:</p>", spoilerText: "", url: nil,
            emojis: [CustomEmoji(shortcode: "blob", url: url, staticUrl: url)]
        )
        func rule(_ display: CustomEmojiDisplay) -> CustomEmojiDisplayRule {
            CustomEmojiDisplayRule(id: CustomEmojiID(shortcode: "blob", domain: "remote.example"), display: display, url: url, staticUrl: url)
        }

        #expect(timeline { $0.customEmojiDisplayRules = [rule(.hidden)] }.contentConfiguration(for: post, base: .cell()).body.length == 0)
        #expect(timeline { $0.customEmojiDisplayRules = [rule(.shortcode)] }.contentConfiguration(for: post, base: .cell()).body.string.contains(":blob:"))
    }

    /// 「表示しない」にした絵文字のリアクションは、ボタンごと出さない。残るリアクションがなければ、列ごと出さない。
    @Test func reactionWithHiddenEmojiIsNotShown() throws {
        let base = try status()
        let url = try #require(URL(string: "https://files.example.social/blob.png"))
        let blob = EmojiReaction(emoji: ReactionEmoji(name: "blob", domain: "remote.example", url: url, staticUrl: url), count: 2, me: false)
        let thumbs = EmojiReaction(emoji: ReactionEmoji(name: "👍"), count: 1, me: false)
        func post(_ reactions: [EmojiReaction]) -> Status {
            Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, emojiReactions: reactions)
        }
        let timeline = timeline {
            $0.customEmojiDisplayRules = [CustomEmojiDisplayRule(id: CustomEmojiID(shortcode: "blob", domain: "remote.example"), display: .hidden, url: url, staticUrl: url)]
        }
        timeline.capabilities.supportsEmojiReactions = true

        #expect(timeline.contentConfiguration(for: post([blob, thumbs]), base: .cell()).reactions?.map(\.name) == ["👍"])
        #expect(timeline.contentConfiguration(for: post([blob]), base: .cell()).reactions == nil)
        // 画像URLを返さないサーバーのリアクションも、名前とサーバーで判別して非表示にする。
        let withoutImage = EmojiReaction(emoji: ReactionEmoji(name: "blob", domain: "remote.example"), count: 1, me: false)
        #expect(timeline.contentConfiguration(for: post([withoutImage, thumbs]), base: .cell()).reactions?.map(\.name) == ["👍"])
    }

    /// 投稿のアバターを配置しない場合、投稿の区切り線は本文の左端（行の左余白）から引く。アバターを表示したままの通知やアカウント行は、アバター列の右から引く。
    @Test func hiddenAvatarMovesOnlyPostSeparators() {
        let settings = AppSettings.isolated()
        settings.removeFromLayout(.avatar)
        let column = settings.rowMargins.leading + settings.value(of: AppearanceCatalog.avatarSize) + settings.layoutSpacing(.s2)

        #expect(abs(settings.postSeparatorLeading - settings.rowMargins.leading) < 0.001)
        #expect(abs(settings.textColumnLeading - column) < 0.001)
    }

    /// 区切り線は、レイアウトで変更したアバターとの間隔や余白も含めた本文の左端から引く。
    @Test func separatorFollowsGapAndPadding() throws {
        let settings = AppSettings.isolated()
        guard case .grid(var root) = PostLayout.standard.root, let avatar = root.children.firstIndex(where: { $0.node == .part(.avatar) }) else {
            Issue.record("標準のレイアウトのルートが、アバターを置いたグリッドではありません")
            return
        }
        root.columnGap = .length(20)
        root.children[avatar].padding = PostLayout.Padding(trailing: 5)
        settings.postLayout = PostLayout(root: .grid(root))
        let expected = settings.rowMargins.leading + settings.value(of: AppearanceCatalog.avatarSize) + 25

        #expect(abs(settings.postSeparatorLeading - expected) < 0.001)
    }

    // MARK: スレッド

    /// スレッドで開いた投稿は標準レイアウトで組み立て、レイアウトに配置していない部品も表示する。他の投稿はレイアウトに従う。スイッチをオフにすると、開いた投稿もレイアウトに従う。
    @Test(arguments: [true, false])
    func threadFocusRevealsHiddenParts(reveals: Bool) throws {
        let focus = try status()
        let other = Status(id: "999", createdAt: focus.createdAt, account: focus.account, content: "<p>返信です。</p>", spoilerText: "", url: nil)
        let controller = timeline {
            $0.removeFromLayout(.body, .avatar, .name, .handle)
            $0.appearance.revealsAllPartsInThread = reveals
        }
        controller.threadFocusID = focus.id
        let focused = controller.contentConfiguration(for: focus, base: .cell())
        let replied = controller.contentConfiguration(for: other, base: .cell())

        #expect((focused.body.length > 0) == reveals)
        #expect((focused.avatar != nil) == reveals)
        #expect(focused.nameParts.isEmpty != reveals)
        #expect(replied.body.length == 0)
        #expect(replied.avatar == nil)
        // 隣接する投稿にアバターがないため、開いた投稿でも返信をつなぐ線を引かない。
        #expect(!focused.showsReplyLines)
    }

    /// スレッドで開いた投稿でも、カスタム絵文字を非表示にする設定にした名前と本文では、他の投稿と同様にカスタム絵文字を表示しない。部品内部の設定であるため、すべての部品を表示する設定でも上書きしない。
    @Test func threadFocusKeepsHiddenCustomEmojis() throws {
        let base = try status()
        let url = try #require(URL(string: "https://files.example.social/blob.png"))
        let emoji = CustomEmoji(shortcode: "blob", url: url, staticUrl: url)
        let account = Account(id: base.account.id, username: base.account.username, acct: base.account.acct, displayName: "名前:blob:", avatar: base.account.avatar, emojis: [emoji])
        let focus = Status(id: base.id, createdAt: base.createdAt, account: account, content: "<p>前:blob:後</p>", spoilerText: "", url: nil, emojis: [emoji])
        let other = Status(id: "999", createdAt: base.createdAt, account: account, content: "<p>前:blob:後</p>", spoilerText: "", url: nil, emojis: [emoji])
        let controller = timeline {
            $0.appearance[showsCustomEmojis: AppearanceTexts.body.id] = false
            $0.appearance[showsCustomEmojis: AppearanceTexts.name.id] = false
        }
        controller.threadFocusID = focus.id
        let focused = controller.contentConfiguration(for: focus, base: .cell())
        let replied = controller.contentConfiguration(for: other, base: .cell())

        #expect(focused.body.string == "前後")
        #expect(focused.nameParts.first?.string == "名前")
        #expect(replied.body.string == "前後")
        #expect(replied.nameParts.first?.string == "名前")
    }

    /// スレッドで開いた投稿でも、アクションバーの件数を非表示にする設定なら、他の投稿と同様に件数を表示しない。
    @Test func threadFocusKeepsActionBarCounts() throws {
        let base = try status()
        let focus = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, favouritesCount: 3)
        let other = Status(id: "999", createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, favouritesCount: 3)
        let controller = timeline {
            $0.postLayout = .standard
            $0.appearance.showsActionBarCounts = false
        }
        controller.threadFocusID = focus.id

        #expect(controller.contentConfiguration(for: focus, base: .cell()).actionBar?.buttons.contains { $0.count != nil } == false)
        #expect(controller.contentConfiguration(for: other, base: .cell()).actionBar?.buttons.contains { $0.count != nil } == false)
    }
}
