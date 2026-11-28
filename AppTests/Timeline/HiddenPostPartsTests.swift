import SciaCore
import Testing
import SciaTesting
import UIKit
@testable import Scia

/// 「投稿の見た目」で、投稿の部品を表示しない選択肢。決まりはdocs/appearance.mdの「部品を表示しない」にある。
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
        return TimelineViewController(settings: settings, refresh: {}, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
    }

    /// タイムラインのセルと同じく高さを測って並べる。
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

    /// 時刻を置かなくても、公開範囲のアイコンと編集済みの「*」は、置けば出す。
    @Test func hiddenTimeKeepsVisibilitySymbolAndEditedMark() throws {
        let configuration = timeline { $0.removeFromLayout(.time) }
            .contentConfiguration(for: try status(visibility: .private, edited: true), base: .cell())
        let view = laidOut(configuration)

        let labels = visibleLabels(in: view)
        let symbol = try #require(labels.first { label in label.attributedText.map { $0.length == 1 && $0.attribute(.attachment, at: 0, effectiveRange: nil) != nil } ?? false })
        let mark = try #require(labels.first { $0.text == "*" })
        // アイコンと「*」の後ろに、時刻の文字を出さない。
        #expect(!labels.contains { $0 !== mark && $0.frame.minX > mark.frame.maxX && abs($0.frame.midY - mark.frame.midY) < 1 })
        #expect(symbol.frame.maxX <= mark.frame.minX)
        let frames = view.previewFrames()
        #expect(frames[.visibilitySymbol] != nil)
        #expect(frames[.editedMark] != nil)
    }

    /// 時刻もアイコンも「*」も置かなければ、時刻のラベルを出さない。
    @Test func hiddenTimeWithoutMarksHidesTimeLabel() throws {
        let configuration = timeline { $0.removeFromLayout(.time, .visibility, .edited) }
        .contentConfiguration(for: try status(visibility: .private, edited: true), base: .cell())
        let view = laidOut(configuration)

        #expect(view.previewFrames()[.time] == nil)
        // 消したアイコンと「*」の場所は、名前の行の右端で示す。
        #expect(view.previewFrames()[.visibilitySymbol] != nil)
        #expect(view.previewFrames()[.editedMark] != nil)
        #expect(try spokenLabel(of: view).contains("フォロワーのみ、編集済み、"))
    }

    // MARK: 名前の行

    /// 名前とハンドルを置かなければ、どちらも出さず、時刻は右端に残す。読み上げでは誰の投稿かを読む。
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

    /// 名前の行の部品を置かないと、名前と時刻を描かない。読み上げでは名前と時刻を読む。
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

    /// アバターの下を空けない並べ方で名前の行の部品を置かないと、本文をアバターの下から置く。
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

    /// アバターを置かないと、アバターの列と文字の列とのあいだを取らず、名前と本文を行の左の余白から置く。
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

    /// アバターも名前の行の部品も置かない投稿は、本文だけを上下の余白のあいだに置く。
    @Test func bodyAloneFillsRowBetweenMargins() throws {
        let post = try status(content: "<p>1行目</p><p>2行目</p><p>3行目</p><p>4行目</p>")
        let shown = laidOut(timeline { _ in }.contentConfiguration(for: post, base: .cell()))
        let configuration = timeline { $0.removeFromLayout(.avatar, .name, .handle, .time, .visibility, .edited) }.contentConfiguration(for: post, base: .cell())
        let view = laidOut(configuration)
        let body = try #require(view.previewFrames()[.bodyGlyphs]?.first)
        let shownBody = try #require(shown.previewFrames()[.bodyGlyphs]?.first)

        #expect(abs(body.minY - configuration.metrics.margins.top) < 0.5, "\(body)")
        // 本文の下の空きは、名前の行とアバターを出しているときと同じ。
        #expect(abs((view.bounds.maxY - body.maxY) - (shown.bounds.maxY - shownBody.maxY)) < 0.5, "\(body) \(view.bounds)")
    }

    /// 標準のレイアウトでアバターを置かないと、文字の列は行の左の余白から始まり、投稿のコンテキストのアイコンは文字の左に置く。アイコンはグリッドの枠の外に出るので、見えるかはグリッドのはみ出しの扱いで決まる。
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

    /// 投稿のコンテキストのアバターを置かないと、先読みしない。新着の挿入は先読みしたアバターを待つので、出さないアバターを待たせない。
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

    /// 本文を出さないと、本文のあった場所だけを示し、行は本文の分だけ低くなる。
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

    /// 本文を置かなくても、添付ファイルは出す。
    @Test func hiddenBodyKeepsMedia() throws {
        let frames = laidOut(timeline { $0.removeFromLayout(.body) }.contentConfiguration(for: try status(media: true), base: .cell())).previewFrames()

        #expect(frames[.bodyText] == nil)
        #expect(frames[.media] != nil)
    }

    /// 注意書きを置かないと、開く手段がないので、「注意書きを開いたとき」の本文は、注意書きのある投稿では出さない（docs/post-layout.mdの「部品を置かないとき」）。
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

    /// 注意書きの文字と添付のアイコンは、注意書きの文字と、アイコンの代わりの種類の名前を読み上げる。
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

    /// 部品「注意書きの文字」として置いた注意書きも、見た目の設定の見本で、その文字の場所を示す。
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

    /// 折り返さない本文は、改行をつないで1行で描き、渡した幅より長ければはみ出させる。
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

    /// メディアを置かないと、添付ファイルのサムネイルを並べない。
    @Test func hiddenMediaIsNotDrawn() throws {
        let frames = laidOut(timeline { $0.removeFromLayout(.media) }.contentConfiguration(for: try status(media: true), base: .cell())).previewFrames()

        #expect(frames[.media] == nil)
        #expect(frames[.mediaSlot] != nil)
        #expect(frames[.bodyText] != nil)
    }

    /// 本文の入りきらない分の扱いを「ぼかす」にしても、長い本文は切る。その場で広げる操作は、読み上げにも出さない。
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

    /// 光を出さないと、お気に入りやブーストをした投稿でも光の高さを0にする。
    @Test func hiddenReactionGlowHasNoHeight() throws {
        let settings = AppSettings.isolated()
        settings.appearance.showsReactionGlow = false

        #expect(ReactionGlow.Style(tuning: TuningStore(defaults: nil), glow: PostPartAppearance.ReactionGlow(AppearanceSource(settings: settings))).height == 0)
    }

    // MARK: 指摘への対応

    /// 時刻を置いていなくても、読み上げの時刻は時間がたつと書き直す。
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

    /// 時刻と本文を横に並べると、時刻の幅で本文の折り返しが変わり、行の高さが変わる。そのときは、行を描き直すよう知らせる。名前の行に時刻を置く標準のレイアウトでは、高さは変わらない。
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

    /// 名前とハンドルを置かないときは、組み立てない。名前のカスタム絵文字の画像を読まないため。
    @Test func hiddenNameRowDoesNotRenderNames() throws {
        let configuration = timeline { $0.removeFromLayout(.name, .handle) }.contentConfiguration(for: try status(), base: .cell())

        #expect(configuration.nameParts.isEmpty)
    }

    /// レイアウトに置いていない本文と引用は、自動翻訳に頼まない。
    @Test func hiddenBodyIsNotTranslated() throws {
        let post = try status()

        #expect(timeline { _ in }.translationSources(of: post).count == 1)
        #expect(timeline { $0.removeFromLayout(.body) }.translationSources(of: post).isEmpty)
    }

    /// カスタム絵文字のスイッチは、「本文」のものは本文に、「名前の行」のものは名前にだけ効く。描かない絵文字は、ショートコードの文字も出さない。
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
        // 画像のURLを返さないサーバーのリアクションも、名前とサーバーで見分けて出さない。
        let withoutImage = EmojiReaction(emoji: ReactionEmoji(name: "blob", domain: "remote.example"), count: 1, me: false)
        #expect(timeline.contentConfiguration(for: post([withoutImage, thumbs]), base: .cell()).reactions?.map(\.name) == ["👍"])
    }

    /// 投稿のアバターを置かないと、投稿の区切り線は本文の左端（行の左の余白）から引く。アバターを出したままの通知や人の行は、アバターの列の右から引く。
    @Test func hiddenAvatarMovesOnlyPostSeparators() {
        let settings = AppSettings.isolated()
        settings.removeFromLayout(.avatar)
        let column = settings.rowMargins.leading + settings.value(of: AppearanceCatalog.avatarSize) + settings.layoutSpacing(.s2)

        #expect(abs(settings.postSeparatorLeading - settings.rowMargins.leading) < 0.001)
        #expect(abs(settings.textColumnLeading - column) < 0.001)
    }

    /// 区切り線は、レイアウトで変えたアバターとのすき間と余白まで含めた、本文の左端から引く。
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

    /// スレッドで開いた投稿は、標準のレイアウトで組み、レイアウトに置いていない部品も出す。ほかの投稿はレイアウトに従う。スイッチをオフにすると、開いた投稿もレイアウトに従う。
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
        // 隣の投稿にアバターがないので、開いた投稿でも返信をつなぐ線を引かない。
        #expect(!focused.showsReplyLines)
    }

    /// スレッドで開いた投稿も、カスタム絵文字を出さない設定にした名前と本文では、ほかの投稿と同じくカスタム絵文字を出さない。部品の中の設定なので、すべての部品を出しても変えない。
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

    /// スレッドで開いた投稿も、アクションバーの件数を出さない設定なら、ほかの投稿と同じく件数を出さない。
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
