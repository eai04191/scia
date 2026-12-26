import SciaCore
import SciaTesting
import Testing
import TextKit2Label
import UIKit
@testable import Scia

/// 引用カード内の本文のレイアウト。投稿の本文と同じくTextKit 2で描画し、大きくした絵文字を含む行の高さを絵文字の高さに合わせる。
@Suite(.scratch, .failureState)
@MainActor
struct EmbeddedPostTextTests {
    private let font = UIFont.preferredFont(forTextStyle: .body)

    private func embed(text: NSAttributedString, media: MediaGridView.Content? = nil) -> EmbeddedPostView.Content {
        var content = EmbeddedPostView.Content(
            id: "quote-1",
            avatarSize: 20,
            text: text,
            openActionName: "開く",
            padding: NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10),
            innerSpacing: 8,
            layout: .standard,
            levelSpacing: [:],
            transitionDuration: 0.4
        )
        content.media = media
        return content
    }

    private func laidOut(_ content: EmbeddedPostView.Content, width: CGFloat = 328) -> EmbeddedPostView {
        let view = EmbeddedPostView(store: .offline, avatarImages: .offline)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.apply(content)
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        view.frame.size = view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.layoutIfNeeded()
        return view
    }

    /// 本文が訳文に切り替わって高さが変わるとき、本文より下のパーツとカードの下端は、瞬時に移動せず前の位置からアニメーションする。
    @Test func partsBelowTextMoveWhenTranslationChangesHeight() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        let view = laidOut(translating("short", isTranslated: false))
        window.addSubview(view)
        let height = view.bounds.height

        view.apply(translating(String(repeating: "訳文が長くなって行が増える。", count: 6), isTranslated: true))
        view.frame.size = view.systemLayoutSizeFitting(CGSize(width: 328, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.layoutIfNeeded()

        #expect(view.bounds.height > height + 10)
        #expect(view.subviews.filter { shiftCount(of: $0.layer) > 0 }.count == 1)
        #expect(shiftCount(of: view.layer) == 2)

        // アニメーションの途中で原文へ戻すと、前のアニメーションを消さずに加算する。消すと、残っていた移動量の分だけ跳ねる。
        view.apply(translating("short", isTranslated: false))
        view.frame.size = view.systemLayoutSizeFitting(CGSize(width: 328, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.layoutIfNeeded()

        #expect(view.subviews.map { shiftCount(of: $0.layer) }.max() == 2)
        #expect(shiftCount(of: view.layer) == 4)

        // セルが再利用されて別のカードに切り替わったら、前のカードのアニメーションを残さない。
        var other = translating("other", isTranslated: false)
        other.id = "quote-2"
        view.apply(other)

        #expect(view.subviews.allSatisfy { shiftCount(of: $0.layer) == 0 })
        #expect(shiftCount(of: view.layer) == 0)
    }

    private func shiftCount(of layer: CALayer) -> Int {
        (layer.animationKeys() ?? []).filter { $0.hasPrefix("textReplacementShift") }.count
    }

    private func translating(_ string: String, isTranslated: Bool) -> EmbeddedPostView.Content {
        var renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        renderer.marksTranslation = true
        var content = embed(text: renderer.render(.plain(string, emojis: [])))
        content.notes = [EmbeddedPostView.Content.Note(text: NSAttributedString(string: "投票", attributes: [.font: font]), isPressable: false)]
        content.translation = EmbeddedPostView.Content.Translation(isTranslated: isTranslated, wipeDuration: 0.3, shiftDuration: 0.3, wordDuration: 0.1, fadeWidth: 10)
        return content
    }

    /// 大きくしたUnicode絵文字の本文は、同じサイズのカスタム絵文字の本文と同じ高さになる。
    @Test func largeUnicodeEmojiBodyIsAsTallAsCustomEmojiBody() throws {
        let url = try #require(URL(string: "https://example.social/emoji/a.png"))
        let parser = MastodonHTMLParser(mentions: [], tags: [], emojis: [CustomEmoji(shortcode: "a", url: url, staticUrl: url)])
        var unicode = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        unicode.unicodeEmojiScale = 2
        var custom = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        custom.emojiScale = 2

        let unicodeHeight = laidOut(embed(text: unicode.render(parser.parse("<p>文😀文<br>次の行</p>")))).bounds.height
        let customHeight = laidOut(embed(text: custom.render(parser.parse("<p>文:a:文<br>次の行</p>")))).bounds.height

        #expect(abs(unicodeHeight - customHeight) < 1, "\(unicodeHeight) \(customHeight)")
    }

    /// 本文の右に出すサムネイルの上端は、本文の1行目の字面の上端にそろえる。字面の上端は、カードの上端から内側の余白だけ下に置く。
    @Test func besideMediaTopAlignsWithFirstLine() throws {
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: URL(string: "https://files.example.social/original/1.png"),
            previewUrl: URL(string: "https://files.example.social/small/1.png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 400, height: 300)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        var media = MediaGridView.Content(attachments: [attachment], cover: nil, tallestAspectRatio: 0.75, thumbnailPolicy: .offline, spacing: 4)
        media.arrangement = .stack(side: 64)
        let text = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle).render(.plain("本文の1行目", emojis: []))

        let view = laidOut(embed(text: text, media: media))
        let grid = try #require(view.mediaGrid)
        let padding: CGFloat = 10
        let textWidth = view.bounds.width - padding * 2 - grid.bounds.width - 8
        let style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: view.traitCollection.displayScale, overlaysGlyphs: true)
        let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: textWidth, maximumLines: 0, style: style)
        let firstBaseline = try #require(TextKitLabelLayout.metrics(of: layout, displayScale: view.traitCollection.displayScale)).firstBaseline

        let label = try #require(view.bodyLabelForTesting)
        #expect(abs(grid.frame.minY - (label.frame.minY + firstBaseline - GlyphMetrics.textTopInset(of: text))) < 0.5)
        #expect(abs(grid.frame.minY - padding) < 0.5)
    }

    /// カードの内側の余白は、4辺をそれぞれの値で取る。中身は上と左の余白の内側から置き、高さには上と下の余白を足す。
    @Test func paddingTakesEachSide() throws {
        let text = NSAttributedString(string: "本文", attributes: [.font: font])
        var even = embed(text: text)
        even.padding = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        var uneven = embed(text: text)
        uneven.padding = NSDirectionalEdgeInsets(top: 4, leading: 20, bottom: 30, trailing: 6)
        let evenView = laidOut(even)
        let unevenView = laidOut(uneven)
        #expect(abs(unevenView.fittingHeight(width: 328) - (evenView.fittingHeight(width: 328) - 20 + 34)) < 0.5)
        let evenLabel = try #require(evenView.bodyLabelForTesting)
        let unevenLabel = try #require(unevenView.bodyLabelForTesting)
        #expect(abs((unevenLabel.frame.minX - evenLabel.frame.minX) - (20 - 10)) < 0.5)
        #expect(abs((unevenLabel.frame.minY - evenLabel.frame.minY) - (4 - 10)) < 0.5)
    }

    /// 大きくした絵文字が、最初の段落の折り返したあとの行にだけあれば、サムネイルの上端は、絵文字のない1行目の字面の上端にそろえる。
    /// TextKit 2は行ごとに高さを決めるので、1行目は絵文字に合わせて高くならない。
    @Test func besideMediaTopIgnoresLargeEmojiInWrappedLine() throws {
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: URL(string: "https://files.example.social/original/1.png"),
            previewUrl: URL(string: "https://files.example.social/small/1.png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 400, height: 300)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        var media = MediaGridView.Content(attachments: [attachment], cover: nil, tallestAspectRatio: 0.75, thumbnailPolicy: .offline, spacing: 4)
        media.arrangement = .stack(side: 64)
        var renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(.plain(String(repeating: "文", count: 60) + "😀", emojis: []))

        let view = laidOut(embed(text: text, media: media))
        let grid = try #require(view.mediaGrid)
        let padding: CGFloat = 10
        let textWidth = view.bounds.width - padding * 2 - grid.bounds.width - 8
        let style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: view.traitCollection.displayScale, overlaysGlyphs: true)
        let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: textWidth, maximumLines: 0, style: style)
        let metrics = try #require(TextKitLabelLayout.metrics(of: layout, displayScale: view.traitCollection.displayScale))

        try #require(metrics.lineCount > 1)
        let label = try #require(view.bodyLabelForTesting)
        #expect(abs(grid.frame.minY - (label.frame.minY + metrics.firstBaseline - font.pointSize * GlyphMetrics.emBoxAscent)) < 0.5)
        #expect(abs(grid.frame.minY - padding) < 0.5)
    }
}

/// カードのパーツの出し方は、引用のレイアウトに従う（docs/quote-layout.md）。
@Suite(.scratch, .failureState)
@MainActor
struct EmbeddedPostLayoutTests {
    private let font = UIFont.preferredFont(forTextStyle: .body)

    private func laidOut(_ content: EmbeddedPostView.Content) -> EmbeddedPostView {
        let view = EmbeddedPostView(store: .offline, avatarImages: .offline)
        view.apply(content)
        view.frame = CGRect(x: 0, y: 0, width: 328, height: view.fittingHeight(width: 328))
        view.layoutIfNeeded()
        return view
    }

    private func content(layout: QuoteLayout, spoilerCollapsed: Bool = true) -> EmbeddedPostView.Content {
        var content = EmbeddedPostView.Content(
            id: "quote-1", avatarSize: 20, text: NSAttributedString(string: "本文です", attributes: [.font: font]), openActionName: "開く",
            padding: NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10), innerSpacing: 8, layout: layout, levelSpacing: [:], transitionDuration: 0.4
        )
        content.spoiler = SpoilerView.Content(PostBodyContent.Spoiler(text: NSAttributedString(string: "注意書き", attributes: [.font: font]), isCollapsed: spoilerCollapsed, padding: 8, bodySpacing: 8, buttonFont: font, buttonSpacing: 4, cornerRadius: 8))
        return content
    }

    /// 本文の「表示する条件」を「なし」にすれば、注意書きを閉じていても本文を表示し、VoiceOverでも読み上げる。
    @Test func alwaysBodyIsShownAndReadUnderClosedSpoiler() throws {
        let layout = QuoteLayout(root: .stack(QuoteLayout.Stack(axis: .vertical, children: [.part(.spoiler, length: .fit), .part(.body, length: .fit)])))
        let view = laidOut(content(layout: layout))
        let body = try #require(view.bodyLabelForTesting)
        #expect(!body.isHidden)
        let summary = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        #expect(summary.accessibilityLabel?.contains("本文です") == true)
    }

    /// 本文を配置しないレイアウトでは、本文を表示せず、VoiceOverでも読み上げない。
    @Test func unplacedBodyIsNeitherShownNorRead() throws {
        let layout = QuoteLayout(root: .stack(QuoteLayout.Stack(axis: .vertical, children: [.part(.spoiler, length: .fit)])))
        let view = laidOut(content(layout: layout, spoilerCollapsed: false))
        let body = try #require(view.bodyLabelForTesting)
        #expect(body.isHidden)
        let summary = try #require(view.accessibilityElements?.first as? UIAccessibilityElement)
        #expect(summary.accessibilityLabel?.contains("本文です") != true)
    }
}

extension EmbeddedPostView {
    /// 本文のラベル。名前とハンドルも`LinkLabel`で、本文のラベルはそのあとに追加されている。
    var bodyLabelForTesting: LinkLabel? {
        subviews.compactMap { $0 as? LinkLabel }.last
    }
}
