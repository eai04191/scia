import CoreText
import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import TextKit2Label
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct RichTextRendererTests {
    private let font = UIFont.preferredFont(forTextStyle: .body)

    @Test func resolvedLanguagesFollowEveryInputAfterReuseAndEviction() {
        let cases: [(GlyphLanguage, String?, [String], TextLanguages)] = [
            (.automatic, nil, ["ko", "ja"], .init(cjk: "ko", other: "und")),
            (.automatic, nil, ["ja", "ko"], .init(cjk: "ja", other: "und")),
            (.korean, nil, ["ja", "ko"], .init(cjk: "ko", other: "und")),
            (.korean, "ja", ["ja", "ko"], .init(cjk: "ja", other: "ja")),
            (.korean, "bg", ["ja", "ko"], .init(cjk: "ko", other: "bg")),
            (.korean, "en", ["ja", "ko"], .init(cjk: "ko", other: "und")),
            (.automatic, "zh-TW", [], .init(cjk: "zh-Hant", other: "zh-TW")),
            (.automatic, "", [], .init(cjk: "ja", other: "und")),
        ]
        func check() {
            for (glyph, text, preferred, expected) in cases + cases.reversed() {
                #expect(RichTextRenderer.resolvedLanguage(glyph, text: text, preferred: preferred) == expected)
            }
        }
        check()
        for index in 0..<130 {
            _ = RichTextRenderer.resolvedLanguage(.automatic, text: "en-x-\(index)", preferred: [])
        }
        check()
    }

    @Test(.scratch) func rendererLanguageChangesWithSettingsAndExplicitOverride() {
        let settings = AppSettings.isolated()
        func renderedLanguage(_ explicit: TextLanguages? = nil, textLanguage: String? = nil) -> String? {
            let renderer = RichTextRenderer(
                font: font, textColor: .label, settings: settings,
                text: AppearanceSource(settings: settings).text(AppearanceTexts.linkCardTitle),
                emojiImages: .offline, language: explicit, textLanguage: textLanguage
            )
            return renderer.render(.plain("世界", emojis: [])).attribute(.languageIdentifier, at: 0, effectiveRange: nil) as? String
        }
        for _ in 0..<2 {
            settings.appearance.glyphLanguage = .korean
            #expect(renderedLanguage() == "ko")
            #expect(renderedLanguage(textLanguage: "ja") == "ja")
            #expect(renderedLanguage(.uniform("zh-Hant")) == "zh-Hant")
            settings.appearance.glyphLanguage = .japanese
            #expect(renderedLanguage() == "ja")
        }
    }

    private func emoji(_ shortcode: String) throws -> CustomEmoji {
        let url = try #require(URL(string: "https://example.social/emoji/\(shortcode).png"))
        return CustomEmoji(shortcode: shortcode, url: url, staticUrl: url)
    }

    private func renderer(_ store: EmojiImageStore<UIImage>, paragraphSpacing: CGFloat = 0) -> RichTextRenderer {
        RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, paragraphSpacing: paragraphSpacing, emojiImages: store, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
    }

    /// 1つのラベルに並ぶテキストで、アニメーションを再生しないテキストの絵文字には、動かさないフラグ（再生速度0）を付ける。
    /// ラベルのストアは、並ぶテキストのどれかがアニメーションするなら渡すため、フラグがないと、アニメーションを止めたテキストの絵文字も動く。
    @Test(.scratch) func stoppedTextMarksItsEmojisStill() throws {
        let settings = AppSettings.isolated()
        settings.appearance[animatesCustomEmojis: AppearanceTexts.quoteName.id] = false
        settings.appearance[animatesCustomEmojis: AppearanceTexts.quoteBody.id] = true
        let blob = try emoji("blob")
        func rate(_ text: AppearanceText) -> Double? {
            let rendered = RichTextRenderer(font: font, textColor: .label, settings: settings, text: AppearanceSource(settings: settings).text(text), emojiImages: .offline, language: .uniform("ja")).render(.plain(":blob:", emojis: [blob]))
            return rendered.attribute(.emojiPlaybackRate, at: 0, effectiveRange: nil) as? Double
        }
        #expect(rate(AppearanceTexts.quoteName) == 0)
        #expect(rate(AppearanceTexts.quoteBody) == (AnimatedImagePlayback.isAllowed ? nil : 0))
    }

    /// 訳文の中に残した原文の部分には原文の言語を付け、ほかには訳文の言語を付ける。原文の言語を渡さなければ、どれにも同じ言語を付ける。
    @Test func originalPartsGetTheOriginalLanguage() throws {
        let url = try #require(URL(string: "https://example.social/tags/a"))
        let text = RichText(blocks: [.init(inlines: [
            .text("訳", []), .link("#简", .hashtag(name: "简", url: url), .original), .link("（簡）", .hashtag(name: "简", url: url), []),
        ])])
        var renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        func languages(_ rendered: NSAttributedString) -> [String?] {
            (0..<rendered.length).map { rendered.attribute(.languageIdentifier, at: $0, effectiveRange: nil) as? String }
        }

        #expect(languages(renderer.render(text)) == Array(repeating: "ja", count: 6))
        renderer.originalLanguage = .uniform("zh-Hans")
        #expect(languages(renderer.render(text)) == ["ja", "zh-Hans", "zh-Hans", "ja", "ja", "ja"])
    }

    /// 本文の絵文字が通信失敗で読み込めなかったら文字で描画し、リトライ間隔が過ぎてから再描画すると再読み込みが始まり、読み込めたら画像で描画する。
    @Test func failedEmojiIsRetriedWhenTheTextIsDrawnAgain() async throws {
        let clock = TestClock()
        let reads = Mutex(0)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }.pngData())
        let store = EmojiImageStore(clock: clock, retryPolicy: { RetrySchedule.Policy(initialDelay: .seconds(5), maxDelay: .seconds(60)) }) { _ in
            let read = reads.withLock { reads in
                defer { reads += 1 }
                return reads
            }
            if read == 0 { throw URLError(.notConnectedToInternet) }
            return png
        }
        let emoji = try emoji("ok")
        let text = RichText(blocks: [.init(inlines: [.emoji(emoji)])])

        _ = renderer(store).render(text)
        try await waitUntil { store.hasFailed(emoji.staticUrl) }
        #expect(renderer(store).render(text).string == ":ok:")
        #expect(reads.withLock { $0 } == 1)

        clock.advance(by: .seconds(5))
        #expect(renderer(store).render(text).string == ":ok:", "再読み込み中に文字で描画されなくなりました")
        try await waitUntil { !store.hasFailed(emoji.staticUrl) }
        #expect(reads.withLock { $0 } == 2)
        #expect(attachments(in: renderer(store).render(text)).count == 1)
    }

    private func attachments(in string: NSAttributedString) -> [NSTextAttachment] {
        var result: [NSTextAttachment] = []
        string.enumerateAttribute(.attachment, in: NSRange(location: 0, length: string.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment { result.append(attachment) }
        }
        return result
    }

    /// 文字列をレイアウトしたときの、各文字のフォントファミリー名。
    private func fontFamilies(of string: NSAttributedString) -> [String: String] {
        glyphRuns(of: string).mapValues(\.family)
    }

    /// 文字列をレイアウトしたときの、フォントごとのグループのファミリー名とグリフ数。
    private func glyphRuns(of string: NSAttributedString) -> [String: (family: String, glyphs: Int)] {
        let line = CTLineCreateWithAttributedString(string)
        var result: [String: (family: String, glyphs: Int)] = [:]
        for case let run as CTRun in CTLineGetGlyphRuns(line) as NSArray {
            let range = CTRunGetStringRange(run)
            let text = (string.string as NSString).substring(with: NSRange(location: range.location, length: range.length))
            let attributes = CTRunGetAttributes(run) as NSDictionary
            if let font = attributes[kCTFontAttributeName] {
                // swiftlint:disable:next force_cast
                result[text] = (CTFontCopyFamilyName(font as! CTFont) as String, CTRunGetGlyphCount(run))
            }
        }
        return result
    }

    @Test func twemojiDrawsEmojiButKeepsTextSymbolsInSystemFont() {
        // ZWJシーケンスは、U+FE0Fの付け方がtwemojiのファイル名と違っても、1つの絵文字として描画する。
        let text = RichText(blocks: [.init(inlines: [
            .text("a😀", []), .text("©", []), .text("👨‍👩‍👧", []), .text(" 🏃\u{200D}♀ ", []), .text("👁\u{FE0F}\u{200D}🗨\u{FE0F}", []),
        ])])

        let twemoji = glyphRuns(of: RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: .twemoji).render(text))
        #expect(twemoji["😀"]?.family == "Twemoji")
        for sequence in ["👨‍👩‍👧", "🏃\u{200D}♀", "👁\u{FE0F}\u{200D}🗨\u{FE0F}"] {
            #expect(twemoji[sequence]?.family == "Twemoji")
            #expect(twemoji[sequence]?.glyphs == 1, "\(sequence)が1つのグリフにならない")
        }
        #expect(twemoji["©"]?.family != "Twemoji")

        let system = fontFamilies(of: RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: .system).render(text))
        #expect(system["😀"]?.contains("Apple Color Emoji") == true)
    }

    /// `RichText`で描画しない文字列（リンクカード、フィルター名）にも、テキストの漢字の字形と絵文字スタイルを適用する。
    /// 設定画面でこれらの文字列が参照する漢字の字形や絵文字スタイルの設定と、実際の描画が食い違わないようにするため。
    @Test(.scratch) func appliesGlyphLanguageAndEmojiStyleToPlainStrings() {
        let settings = AppSettings.isolated()
        settings.appearance.glyphLanguage = .korean
        settings.appearance.emojiStyle = .twemoji
        let source = AppearanceSource(settings: settings)
        let title = source.text(AppearanceTexts.linkCardTitle)
        let string = NSMutableAttributedString(string: "直骨😀", attributes: [.font: font])
        RichTextRenderer.apply(title, to: string)
        #expect(string.attribute(.languageIdentifier, at: 0, effectiveRange: nil) as? String == TimelineViewController.textLanguages(title).cjk)
        #expect(glyphRuns(of: string)["😀"]?.family == "Twemoji")
    }

    /// 漢字・かなには漢字・かなの言語を、ほかの文字には投稿の言語を付ける。どの文字体系にも属さない空白や記号は、前の文字に従う。
    @Test func languagesFollowCharacterTypes() {
        let renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: false, language: TextLanguages(cjk: "ja", other: "bg"), emojiStyle: .system)
        let rendered = renderer.render(RichText(blocks: [.init(inlines: [.text("“Здравей” ", []), .text("世界、", .bold), .text("ок", [])])]))
        let languages = (0..<rendered.length).map { rendered.attribute(.languageIdentifier, at: $0, effectiveRange: nil) as? String }

        #expect(languages == Array(repeating: "bg", count: 10) + Array(repeating: "ja", count: 3) + ["bg", "bg"])
    }

    /// twemojiにしても、漢字とかなのフォントは、Appleの絵文字のときと同じく文字列の言語で選ぶ。訳文の中に残した原文の部分は、原文の言語で選ぶ。
    /// フォールバックフォントのリストを付けたフォントでは、システムが文字列の言語でフォントを選び分けず、中国語の文もヒラギノで描画されていた。
    /// 漢字・かな以外の文字も、Appleの絵文字のときと同じフォントで描画する。ウルドゥー語は、ウルドゥー語の言語を付けたときだけNastaliqフォントで描画される。
    @Test(arguments: ["ja", "zh-Hans", "zh-Hant", "ko"])
    func twemojiKeepsFontsChosenByLanguage(_ language: String) {
        let text = RichText(blocks: [.init(inlines: [.text("直骨关门。本文の話😀 اردو", []), .text("直骨", .original)])])
        func families(_ style: EmojiStyle) -> [String: String] {
            var renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: TextLanguages(cjk: language, other: "ur"), emojiStyle: style)
            renderer.originalLanguage = .uniform("zh-Hant")
            return glyphRuns(of: renderer.render(text)).mapValues(\.family)
        }
        var expected = families(.system)
        expected["😀"] = "Twemoji"

        #expect(families(.twemoji) == expected)
    }

    /// 言語属性を外した文字列は、twemojiでも、生成時に渡した言語のフォントで描画しない。
    /// 通知の文言のようなアプリのUI文言は、言語属性を外してウィンドウに設定されたアプリの言語で描画するため。
    @Test func removingLanguageAlsoRemovesItFromTwemojiFont() {
        func families(_ language: String) -> [String: String] {
            let renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform(language), emojiStyle: .twemoji)
            let rendered = NSMutableAttributedString(attributedString: renderer.render(.plain("直骨が投稿しました", emojis: [])))
            RichTextRenderer.removeLanguage(from: rendered)
            #expect(rendered.attribute(.languageIdentifier, at: 0, effectiveRange: nil) == nil)
            return glyphRuns(of: rendered).mapValues(\.family)
        }

        #expect(families("zh-Hans") == families("ko"))
    }

    /// twemojiはテキスト表現の指定（U+FE0E）を区別せず、キーキャップを構成する数字を空のグリフとして持つため、これらの並びはtwemojiで描画しない。
    @Test func twemojiKeepsTextPresentationAndBareKeycapBases() {
        let sequences = ["☺\u{FE0E}", "1\u{FE0F}", "#\u{FE0F}", "1\u{FE0F}\u{20E3}", "☺\u{FE0F}"]
        let rendered = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: .twemoji)
            .render(RichText(blocks: [.init(inlines: [.text(sequences.joined(separator: " "), [])])]))

        let line = CTLineCreateWithAttributedString(rendered)
        func family(of sequence: String) -> String? {
            let location = (rendered.string as NSString).range(of: sequence).location
            for case let run as CTRun in CTLineGetGlyphRuns(line) as NSArray {
                let range = CTRunGetStringRange(run)
                guard range.location <= location, location < range.location + range.length,
                      let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName]
                else { continue }
                // swiftlint:disable:next force_cast
                return CTFontCopyFamilyName(font as! CTFont) as String
            }
            return nil
        }
        #expect(family(of: "☺\u{FE0E}") != "Twemoji")
        #expect(family(of: "1\u{FE0F} ") != "Twemoji")
        #expect(family(of: "#\u{FE0F}") != "Twemoji")
        #expect(family(of: "1\u{FE0F}\u{20E3}") == "Twemoji")
        #expect(family(of: "☺\u{FE0F}") == "Twemoji")
        #expect(family(of: "☺\u{FE0E}") != nil)
    }

    @Test func linksCarryURLAndLinkColor() throws {
        let url = try #require(URL(string: "https://example.com/a"))
        let text = RichText(blocks: [.init(inlines: [.text("見て ", []), .link("example.com/a", .url(url), [])])])

        let rendered = renderer(.offline).render(text)
        let linkRange = (rendered.string as NSString).range(of: "example.com/a")

        #expect(rendered.attribute(.linkDestination, at: linkRange.location, effectiveRange: nil) as? RichText.LinkDestination == .url(url))
        #expect(rendered.attribute(.foregroundColor, at: linkRange.location, effectiveRange: nil) as? UIColor == .tintColor)
        #expect(rendered.attribute(.linkDestination, at: 0, effectiveRange: nil) == nil)
        // `.link`を付けると、再利用したUILabelが前の内容の色のまま次の本文を描くことがあるため使わない。
        #expect(rendered.attribute(.link, at: linkRange.location, effectiveRange: nil) == nil)
    }

    @Test func appliesParagraphSpacingAndKeepsLineBreakInsideParagraph() throws {
        let text = MastodonHTMLParser(mentions: [], tags: [], emojis: []).parse("<p>a<br>b</p><p>c</p>")

        let rendered = renderer(.offline, paragraphSpacing: 12).render(text)

        #expect(rendered.string == "a\u{2028}b\nc")
        let style = try #require(rendered.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.paragraphSpacing == 12)
    }

    @Test func codeBlockLinesStayInOneParagraph() {
        let text = MastodonHTMLParser(mentions: [], tags: [], emojis: []).parse("<pre><code>a\nb</code></pre>")

        #expect(renderer(.offline, paragraphSpacing: 12).render(text).string == "a\u{2028}b")
    }

    @Test func boldUsesBoldFont() throws {
        let rendered = renderer(.offline).render(RichText(blocks: [.init(inlines: [.text("太字", .bold)])]))

        let font = try #require(rendered.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        #expect(font.fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    @Test func emojiShowsPlaceholderWhileLoadingThenImage() async throws {
        let blobcat = try emoji("blobcat")
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10)).image { _ in }.pngData())
        let store = EmojiImageStore { _ in png }
        let loaded = LoadRecorder()
        store.addListener(owner: loaded) { urls in loaded.urls.formUnion(urls) }
        let text = RichText.plain(":blobcat:", emojis: [blobcat])

        let first = attachments(in: renderer(store).render(text))
        #expect(first.count == 1)
        #expect(first.first?.bounds.width == first.first?.bounds.height, "読み込み中は正方形の領域を確保する")

        try await waitUntil { !loaded.urls.isEmpty }
        #expect(loaded.urls == [blobcat.staticUrl])

        let second = try #require(attachments(in: renderer(store).render(text)).first)
        let bounds = second.bounds
        #expect(abs(bounds.width - bounds.height * 2) < 0.01, "画像の縦横比で並べる")
    }

    /// 編集履歴で削除・追加した絵文字は、背景まで塗られた不透明な画像でも見分けられるようにする。
    /// 赤や緑の背景と取り消し線は絵文字の画像の下に描画されるため、削除された絵文字は半透明で描画してアニメーションさせず、追加された絵文字は画像に緑色を重ね、アニメーション用レイヤーにもオーバーレイ色を渡す。
    @Test func changedEmojiInDiffStaysVisiblyMarked() async throws {
        let gone = try emoji("gone")
        let added = try emoji("added")
        let kept = try emoji("kept")
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }.pngData())
        let store = EmojiImageStore { _ in png }
        let emojis = [gone, added, kept]
        _ = renderer(store).render(RichText.plain(":gone: :added: :kept:", emojis: emojis))
        try await waitUntil { emojis.allSatisfy { store.image(for: $0.staticUrl) != nil } }
        let diff = RichTextDiff(
            old: RichText.plain("前 :gone: 中 :kept: 後", emojis: emojis),
            new: RichText.plain("前 :added: 中 :kept: 後", emojis: emojis),
            minimumUnchangedRatio: 0
        )

        let rendered = renderer(store).render(diff)
        let images = try attachments(in: rendered).map { try #require($0.image) }
        try #require(images.count == 3)
        let removed = try centerPixel(of: images[0])
        let inserted = try centerPixel(of: images[1])
        let unchanged = try centerPixel(of: images[2])
        #expect(removed.alpha < 128, "削除された絵文字は、下の赤い背景と取り消し線が透けるよう半透明で描画する")
        #expect(inserted.green > inserted.red && inserted.alpha == 255, "追加された絵文字は、画像に緑色を重ねる")
        #expect(unchanged.red == 255 && unchanged.green == 255, "変わっていない絵文字はそのまま")
        var animated: [Int] = []
        rendered.enumerateAttribute(.customEmoji, in: NSRange(location: 0, length: rendered.length)) { value, range, _ in
            if value != nil { animated.append(contentsOf: range.location..<NSMaxRange(range)) }
        }
        var tinted: [Int] = []
        rendered.enumerateAttribute(.emojiTint, in: NSRange(location: 0, length: rendered.length)) { value, range, _ in
            if value != nil { tinted.append(contentsOf: range.location..<NSMaxRange(range)) }
        }
        #expect(animated.count == 2, "削除された絵文字だけはアニメーションさせない")
        #expect(tinted.count == 1 && animated.contains(tinted[0]), "追加された絵文字は、アニメーションさせて緑色を重ねる")
    }

    /// `image`の中央のピクセルの色と不透明度。
    private func centerPixel(of image: UIImage) throws -> (red: UInt8, green: UInt8, alpha: UInt8) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let cgImage = try #require(image.cgImage)
        context.draw(cgImage, in: CGRect(x: -CGFloat(cgImage.width) / 2 + 0.5, y: -CGFloat(cgImage.height) / 2 + 0.5, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height)))
        // 乗算済みアルファなので、色成分は不透明度で割り戻す。
        let alpha = pixel[3]
        func unpremultiplied(_ value: UInt8) -> UInt8 { alpha == 0 ? 0 : UInt8(min(255, Int(value) * 255 / Int(alpha))) }
        return (unpremultiplied(pixel[0]), unpremultiplied(pixel[1]), alpha)
    }

    @Test func failedEmojiFallsBackToShortcode() async throws {
        let blobcat = try emoji("blobcat")
        let store = EmojiImageStore<UIImage>.offline
        let loaded = LoadRecorder()
        store.addListener(owner: loaded) { urls in loaded.urls.formUnion(urls) }
        let text = RichText.plain("a:blobcat:", emojis: [blobcat])

        _ = renderer(store).render(text)
        try await waitUntil { !loaded.urls.isEmpty }

        #expect(renderer(store).render(text).string == "a:blobcat:")
    }
}

extension RichTextRendererTests {
    /// カスタム絵文字は、サイズによらず中心を和文の字面（emボックス）の中心に揃える。
    @Test(arguments: [0.5, 1.0, 4.0])
    func customEmojiIsCenteredOnTheEmBox(scale: Double) throws {
        let blobcat = try emoji("blobcat")
        var renderer = renderer(.offline)
        renderer.emojiScale = scale
        let bounds = try #require(attachments(in: renderer.render(.plain("文 :blobcat:", emojis: [blobcat]))).first).bounds

        #expect(abs(bounds.midY - font.pointSize * RichTextRenderer.emojiCenterHeight) < 0.01)
        #expect(abs(bounds.height - EmojiFont.glyphHeight(of: font) * scale) < 0.01)
    }

    /// 絵文字は指定された倍率のフォントで描画し、中心を字面の中心に揃える。テキスト表現が指定された文字、本文フォントが持つ「©」、キーキャップにならない数字は変更しない。
    @Test func unicodeEmojiIsScaledAndCentered() throws {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(.plain("文😀1️⃣❤☺\u{FE0E}©1#", emojis: []))
        let string = text.string as NSString
        func attributes(of cluster: String) -> [NSAttributedString.Key: Any] {
            text.attributes(at: string.range(of: cluster).location, effectiveRange: nil)
        }

        // 「❤」は既定ではテキスト表現の文字だが、本文フォントが持たないため絵文字フォントで描画される。
        for cluster in ["😀", "1️⃣", "❤"] {
            let font = try #require(attributes(of: cluster)[.font] as? UIFont)
            let offset = try #require(attributes(of: cluster)[.baselineOffset] as? CGFloat)
            // 絵文字の高さが、元の文字サイズで描画したときの2倍になるサイズにする。
            #expect(abs(EmojiFont.glyphHeight(of: font) - EmojiFont.glyphHeight(of: self.font) * 2) < 0.01, "\(cluster)")
            // ベースライン調整後に、描画される絵文字の中心を文字の字面の中心に揃える。
            #expect(abs(EmojiFont.glyphBounds(of: font).midY + offset - self.font.pointSize * RichTextRenderer.emojiCenterHeight) < 0.01, "\(cluster)")
        }
        for cluster in ["文", "☺\u{FE0E}", "©", "1#"] {
            #expect((attributes(of: cluster)[.font] as? UIFont)?.pointSize == font.pointSize, "\(cluster)")
            #expect(attributes(of: cluster)[.scaledUnicodeEmoji] == nil, "\(cluster)")
        }
    }

    /// 絵文字を大きくした段落は、行の高さを、絵文字の上端から文字の下端（descent）までにする。下へ伸びる分は、ラベルが行の下に足す。等倍では行の高さを変えない。
    @Test(arguments: [1.0, 3.0])
    func paragraphWithLargeEmojiIsTallEnough(scale: Double) throws {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = scale
        let text = renderer.render(.plain("文😀", emojis: []))
        let style = try #require(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        let extent = RichTextRenderer.emojiExtent(in: text, range: NSRange(location: 0, length: text.length))

        if scale == 1 {
            #expect(style.minimumLineHeight == 0)
        } else {
            #expect(style.minimumLineHeight == ceil(max(font.ascender, extent.above) - font.descender))
            #expect(extent.below > -font.descender, "大きくした絵文字は、文字の下端より下へも伸びる")
        }
    }

    /// 段落の中の改行で区切った行のうち、大きくした絵文字のある行だけを高くする。ほかの行は、絵文字のない段落の行と同じ間隔で並ぶ。
    @Test func lineBreakAfterLargeEmojiKeepsFollowingLinesAtTextHeight() throws {
        let html = "<p>😀文<br>文<br>文</p><p>文</p>"
        let parser = MastodonHTMLParser(mentions: [], tags: [], emojis: [])
        var large = renderer(.offline, paragraphSpacing: 12)
        large.lineSpacing = 4
        large.unicodeEmojiScale = 2
        var plain = large
        plain.unicodeEmojiScale = 1

        let baselines = { (text: NSAttributedString) -> [CGFloat] in
            let style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: 1)
            let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: 400, maximumLines: 0, style: style)
            var result: [CGFloat] = []
            layout.layoutManager.enumerateTextLayoutFragments(from: layout.layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
                for line in fragment.textLineFragments {
                    result.append(fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + line.glyphOrigin.y)
                }
                return true
            }
            return result
        }
        let largeLines = baselines(large.render(parser.parse(html)))
        let plainLines = baselines(plain.render(parser.parse(html)))

        try #require(largeLines.count == 4 && plainLines.count == 4)
        #expect(largeLines[1] - largeLines[0] > plainLines[1] - plainLines[0], "絵文字の行は高くなる")
        #expect(abs((largeLines[2] - largeLines[1]) - (plainLines[2] - plainLines[1])) < 0.5, "絵文字のない行は高くならない")
        #expect(abs((largeLines[3] - largeLines[2]) - (plainLines[3] - plainLines[2])) < 0.5, "段落の間隔は変わらない")
    }

    /// 改行で区切らずに折り返した行でも、TextKit 2で描くラベルでは、大きくした絵文字のある行だけを高くする。
    @Test func wrappedLinesBeforeLargeEmojiKeepTextHeight() throws {
        let html = "<p>" + String(repeating: "文", count: 30) + "😀</p>"
        let parser = MastodonHTMLParser(mentions: [], tags: [], emojis: [])
        var large = renderer(.offline)
        large.lineSpacing = 4
        large.unicodeEmojiScale = 2
        var plain = large
        plain.unicodeEmojiScale = 1

        let baselines = { (text: NSAttributedString) -> [CGFloat] in
            let style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: 1, overlaysGlyphs: true)
            let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: font.pointSize * 12, maximumLines: 0, style: style)
            var result: [CGFloat] = []
            layout.layoutManager.enumerateTextLayoutFragments(from: layout.layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
                for line in fragment.textLineFragments {
                    result.append(fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + line.glyphOrigin.y)
                }
                return true
            }
            return result
        }
        let largeLines = baselines(large.render(parser.parse(html)))
        let plainLines = baselines(plain.render(parser.parse(html)))

        try #require(largeLines.count == 3 && plainLines.count == 3)
        #expect(abs((largeLines[1] - largeLines[0]) - (plainLines[1] - plainLines[0])) < 0.5, "絵文字のない行は高くならない")
        #expect(largeLines[2] - largeLines[1] > plainLines[2] - plainLines[1], "絵文字の行は高くなる")
    }

    /// レイアウト結果の最初と最後の行の範囲は、段落をまたいでも、元の文字列における位置になる。
    /// 本文の上下の余白は、この範囲の絵文字で測る。
    @Test func metricsReportFirstAndLastLineRanges() throws {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(MastodonHTMLParser(mentions: [], tags: [], emojis: []).parse("<p>" + String(repeating: "文", count: 30) + "😀</p><p>後の段落😀" + String(repeating: "文", count: 30) + "</p>"))
        let style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: 1, overlaysGlyphs: true)
        let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: font.pointSize * 12, maximumLines: 0, style: style)
        let metrics = try #require(TextKitLabelLayout.metrics(of: layout, displayScale: 1))
        let string = text.string as NSString

        #expect(metrics.firstLineRange.location == 0)
        #expect(!string.substring(with: metrics.firstLineRange).contains("😀"))
        #expect(NSMaxRange(metrics.lastLineRange) == string.length)
        #expect(!string.substring(with: metrics.lastLineRange).contains("😀"))
        #expect(GlyphMetrics.textTopInset(of: text, firstLine: metrics.firstLineRange) == font.pointSize * GlyphMetrics.emBoxAscent)
        #expect(GlyphMetrics.textTopInset(of: text) > font.pointSize * GlyphMetrics.emBoxAscent, "段落で測ると絵文字の上端になる")
        #expect(GlyphMetrics.textBottomInset(of: text, lastLine: metrics.lastLineRange) == font.pointSize * GlyphMetrics.emBoxDescent)
    }

    /// 同じ行の中で「…」に置き換わった絵文字は描画しない。
    /// カラーピクセルは、カラー絵文字と同じ行にある文字のアンチエイリアス（縁）にも出るため、行数ではなくピクセル数で絵文字の描画量を比べる。
    @Test func emojiReplacedByEllipsisInTheSameLineIsNotDrawn() throws {
        var renderer = renderer(.offline)
        renderer.textColor = .black
        renderer.emojiStyle = .system
        renderer.unicodeEmojiScale = 2
        let truncated = try coloredPixelCount(of: renderer.render(.plain("文😀文", emojis: [])), width: 40, numberOfLines: 1)
        let visible = try coloredPixelCount(of: renderer.render(.plain("文😀", emojis: [])), width: 200, numberOfLines: 1)

        #expect(truncated * 10 < visible, "\(truncated) \(visible)")
    }

    /// 取り消し線は、重ねて描画する絵文字の上に引く。
    @Test func strikethroughIsDrawnOverOverlaidEmoji() throws {
        var renderer = renderer(.offline)
        renderer.textColor = .black
        renderer.emojiStyle = .system
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(RichText(blocks: [.init(inlines: [.text("😀", .strikethrough)])]))
        let label = EmojiLabel()
        label.drawsWithTextKit = true
        label.attributedText = text
        label.frame = CGRect(origin: .zero, size: label.sizeThatFits(CGSize(width: 200, height: CGFloat.greatestFiniteMagnitude)))
        let layout = label.textLayout(of: try #require(label.attributedText))
        let origin = try #require(label.overlaidGlyphOrigins.first)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: label.bounds, format: format).image { context in
            UIColor.white.setFill()
            context.fill(label.bounds)
            label.drawText(in: label.bounds)
        }
        _ = layout
        // 取り消し線はテキストフォントの字面の中央付近に引かれる。そこに、線の黒いピクセルが絵文字の幅いっぱいに並ぶ行がある。
        let cgImage = try #require(image.cgImage)
        let bytes = try #require(CFDataGetBytePtr(cgImage.dataProvider?.data))
        let width = Int(label.bounds.width)
        let darkRows = (0..<cgImage.height).filter { y in
            let dark = (Int(origin.x) + 4..<min(width, Int(origin.x) + 30)).filter { x in
                let pixel = y * cgImage.bytesPerRow + x * 4
                return Int(bytes[pixel]) + Int(bytes[pixel + 1]) + Int(bytes[pixel + 2]) < 120
            }
            return dark.count >= 24
        }
        #expect(!darkRows.isEmpty)
    }

    /// TextKit 2で描画するときは、大きくしたUnicode絵文字の行を、同じサイズのカスタム絵文字の行と同じ高さにする。
    /// 絵文字フォントのascender・descender・leadingは絵文字の上下に余白を持ち、下げて描画した分もdescentに足されるため、そのまま配置すると行が高くなる。
    @Test func overlaidUnicodeEmojiLineIsAsTallAsCustomEmojiLine() throws {
        var unicode = renderer(.offline)
        unicode.unicodeEmojiScale = 2
        var custom = renderer(.offline)
        custom.emojiScale = 2
        let parser = MastodonHTMLParser(mentions: [], tags: [], emojis: [try emoji("a")])
        let baselines = { (text: NSAttributedString, overlays: Bool) -> [CGFloat] in
            var style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: 1)
            style.overlaysGlyphs = overlays
            let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: 400, maximumLines: 0, style: style)
            var result: [CGFloat] = []
            layout.layoutManager.enumerateTextLayoutFragments(from: layout.layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
                for line in fragment.textLineFragments {
                    result.append(fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + line.glyphOrigin.y)
                }
                return true
            }
            return result
        }
        let overlaid = baselines(unicode.render(parser.parse("<p>文<br>😀文<br>文</p>")), true)
        let plain = baselines(unicode.render(parser.parse("<p>文<br>😀文<br>文</p>")), false)
        let customLines = baselines(custom.render(parser.parse("<p>文<br>:a:文<br>文</p>")), true)

        try #require(overlaid.count == 3 && customLines.count == 3 && plain.count == 3)
        for index in 0..<3 {
            #expect(abs(overlaid[index] - customLines[index]) < 0.5, "\(overlaid) \(customLines)")
        }
        #expect(plain[2] > overlaid[2] + 10, "UILabelで描画するときは、フォントのまま配置する")
    }

    /// プレースホルダー用のアタッチメントに置き換えても、改行可能な位置は変わらない。絵文字のすぐ後ろで折り返せる。
    @Test func overlaidEmojiKeepsLineBreakOpportunities() throws {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(.plain("文😀文", emojis: []))
        let firstLineLength = { (overlays: Bool, width: CGFloat) -> Int in
            var style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: 1)
            style.overlaysGlyphs = overlays
            let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: width, maximumLines: 0, style: style)
            var length = 0
            layout.layoutManager.enumerateTextLayoutFragments(from: layout.layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
                length = fragment.textLineFragments.first?.characterRange.length ?? 0
                return false
            }
            return length
        }
        // 「文😀」までは入り、最後の「文」は入らない幅。
        let width = (text.attributedSubstring(from: NSRange(location: 0, length: 3)).size().width).rounded(.up) + 2
        let plain = firstLineLength(false, width)
        #expect(plain == 3, "フォントのまま配置すると「文😀」で折り返す")
        #expect(firstLineLength(true, width) == plain)
    }

    /// プレースホルダーに置き換えても、ラベルが返す文字列やコピー結果には、置き換え前の文字が渡る。
    @Test func overlaidEmojiKeepsTheTextForCopyAndAccessibility() throws {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(.plain("文👨‍👩‍👧😀", emojis: []))
        let label = EmojiLabel()
        label.drawsWithTextKit = true
        label.attributedText = text
        label.frame = CGRect(x: 0, y: 0, width: 400, height: 100)

        #expect(label.attributedText?.string == text.string)
        #expect(label.attributedText?.copiedPlainText == "文👨‍👩‍👧😀")
        let placed = TextKitLabelLayout.placingOverlaidGlyphs(TextKitLabelLayout.filled(text, style: label.textKitStyle))
        #expect(placed.length == text.length, "文字の位置が変わらない")
        // 家族の絵文字は1つの絵文字として、全体が1つのフレームになる。
        let family = (text.string as NSString).range(of: "👨‍👩‍👧")
        let layout = label.textLayout(of: try #require(label.attributedText))
        let frame = try #require(label.characterFrame(at: family.location + 2, in: text, contentStorage: layout.contentStorage, layoutManager: layout.layoutManager))
        #expect(frame.width > font.pointSize)
    }

    /// 改行で区切った行を段落に分割しても、分割前の段落の書字方向で並ぶ。
    @Test func splitLinesKeepTheParagraphWritingDirection() throws {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(MastodonHTMLParser(mentions: [], tags: [], emojis: []).parse("<p>😀English<br>العربية</p>"))
        let style = TextKitLabelLayout.Style(font: font, textColor: .label, lineBreakMode: .byWordWrapping, direction: .leftToRight, displayScale: 1)
        let layout = TextKitLabelLayout.layout(of: TextKitLabelLayout.filled(text, style: style), width: 400, maximumLines: 0, style: style)
        let arabic = (text.string as NSString).range(of: "العربية")
        let location = try #require(layout.contentStorage.location(layout.layoutManager.documentRange.location, offsetBy: arabic.location))

        #expect(text.string.contains("\n"), "行の高さが違うので段落に分ける")
        #expect(layout.layoutManager.baseWritingDirection(at: location) == .leftToRight)
    }

    /// 末尾が空行で終わる段落を分割しても、次の段落との間隔は残る。
    @Test func splitParagraphEndingWithEmptyLineKeepsParagraphSpacing() throws {
        var renderer = renderer(.offline, paragraphSpacing: 12)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(MastodonHTMLParser(mentions: [], tags: [], emojis: []).parse("<pre><code>😀\na\n</code></pre><p>後</p>"))
        let next = (text.string as NSString).range(of: "後").location
        let style = try #require(text.attribute(.paragraphStyle, at: next - 2, effectiveRange: nil) as? NSParagraphStyle)

        #expect(style.paragraphSpacing == 12)
    }
}

extension RichTextRendererTests {
    /// TextKit 2で描画するラベル内のカラーピクセル数。
    private func coloredPixelCount(of text: NSAttributedString, width: CGFloat, numberOfLines: Int) throws -> Int {
        let label = EmojiLabel()
        label.drawsWithTextKit = true
        label.numberOfLines = numberOfLines
        label.attributedText = text
        var size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        size.width = min(size.width, width)
        label.frame = CGRect(origin: .zero, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            label.drawText(in: label.bounds)
        }
        let cgImage = try #require(image.cgImage)
        let bytes = try #require(CFDataGetBytePtr(cgImage.dataProvider?.data))
        return (0..<cgImage.height).reduce(0) { count, y in
            count + (0..<cgImage.width).filter { x in
                let pixel = y * cgImage.bytesPerRow + x * 4
                let channels = [bytes[pixel], bytes[pixel + 1], bytes[pixel + 2]]
                return Int(channels.max() ?? 0) - Int(channels.min() ?? 0) > 64
            }.count
        }
    }

    /// ラベルに描画されたカラーピクセルの上端と下端の行範囲。文字は黒で描画するため、カラーピクセルは絵文字のみとなる。
    /// - Parameter drawsWithTextKit: TextKit 2で描画するかどうか。
    private func coloredRows(of text: NSAttributedString, width: CGFloat = 400, drawsWithTextKit: Bool = false, numberOfLines: Int = 0) throws -> ClosedRange<Int>? {
        let label = EmojiLabel()
        label.drawsWithTextKit = drawsWithTextKit
        label.numberOfLines = numberOfLines
        label.attributedText = text
        var size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        size.width = min(size.width, width)
        label.frame = CGRect(origin: .zero, size: size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: size.height), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: size.height))
            label.drawText(in: label.bounds)
        }
        let cgImage = try #require(image.cgImage)
        let bytes = try #require(CFDataGetBytePtr(cgImage.dataProvider?.data))
        let rows = (0..<cgImage.height).filter { y in
            (0..<cgImage.width).contains { x in
                let pixel = y * cgImage.bytesPerRow + x * 4
                let channels = [bytes[pixel], bytes[pixel + 1], bytes[pixel + 2]]
                return Int(channels.max() ?? 0) - Int(channels.min() ?? 0) > 64
            }
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        return first...last
    }

    /// 絵文字だけの段落と、サイズの違う絵文字が隣り合う段落でも、余白はテキストフォントから測り、絵文字は1つずつ測る。
    @Test func emojiOnlyAndMixedSizeEmojisAreMeasuredFromTheTextFont() throws {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = 4
        let emojiOnly = renderer.render(.plain("😀", emojis: []))
        #expect(RichTextRenderer.textFont(in: emojiOnly, range: NSRange(location: 0, length: emojiOnly.length))?.pointSize == font.pointSize)

        // フォントサイズが違う2つの絵文字を隣に並べ、大きいほうまで測る。
        let mixed = NSMutableAttributedString(attributedString: renderer.render(.plain("😀😀", emojis: [])))
        let second = NSRange(location: 2, length: 2)
        let larger = font.withSize(font.pointSize * 8)
        mixed.addAttributes([.font: larger, .baselineOffset: RichTextRenderer.emojiCenterHeight * (font.pointSize - larger.pointSize)], range: second)
        let extent = RichTextRenderer.emojiExtent(in: mixed, range: NSRange(location: 0, length: mixed.length))
        #expect(extent.below >= -(EmojiFont.glyphBounds(of: larger).minY + RichTextRenderer.emojiCenterHeight * (font.pointSize - larger.pointSize)) - 0.01)
    }

    /// 大きくした絵文字の上下の範囲は、サイズを揃える基準の絵文字（🟥）のバウンディングボックスではなく、その絵文字自身のグリフで測る。
    /// 「⚕️」や「♀️」は🟥より下へ伸びるため、基準のバウンディングボックスで測ると、下の要素とのあいだを狭く見積もって重なる。
    @Test(arguments: ["⚕️", "♀️"])
    func extentCoversEachEmojisOwnGlyph(cluster: String) throws {
        var renderer = renderer(.offline)
        // twemojiの「⚕️」と「♀️」は、🟥と下端が同じなので、Appleの絵文字で確かめる。
        renderer.emojiStyle = .system
        renderer.unicodeEmojiScale = 4
        let text = renderer.render(.plain("文\(cluster)", emojis: []))
        let range = (text.string as NSString).range(of: cluster)
        let font = try #require(text.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
        let offset = try #require(text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat)
        let glyph = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(NSAttributedString(string: cluster, attributes: [.font: font])), .useGlyphPathBounds)
        let extent = RichTextRenderer.emojiExtent(in: text, range: NSRange(location: 0, length: text.length))

        #expect(glyph.minY < EmojiFont.glyphBounds(of: font).minY, "基準の絵文字より下へ伸びる絵文字で確かめる")
        #expect(extent.below >= -(glyph.minY + offset) - 0.01)
        #expect(extent.above >= glyph.maxY + offset - 0.01)
    }

    /// 下げて描画する絵文字が先頭にあるとゼロ幅の文字を前に挿入するが、コピーされる文字列には含めない。
    @Test func leadingEmojiGuardIsNotCopied() {
        var renderer = renderer(.offline)
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(.plain("😀文", emojis: []))

        #expect(text.string.hasPrefix(RichTextRenderer.leadingEmojiGuard))
        #expect(text.copiedPlainText == "😀文")
    }

    /// 大きくした絵文字は、行の先頭に置いても末尾に置いても、ラベル内で欠けずに同じ高さで描画される。
    @Test(arguments: [2.0, 4.0], [false, true])
    func largeUnicodeEmojiIsNotClippedAtLineStart(scale: Double, drawsWithTextKit: Bool) throws {
        var renderer = renderer(.offline)
        renderer.textColor = .black
        renderer.emojiStyle = .system
        renderer.unicodeEmojiScale = scale
        let leading = try #require(try coloredRows(of: renderer.render(.plain("😀文", emojis: [])), drawsWithTextKit: drawsWithTextKit))
        let trailing = try #require(try coloredRows(of: renderer.render(.plain("文😀", emojis: [])), drawsWithTextKit: drawsWithTextKit))

        #expect(abs(leading.count - trailing.count) <= 1, "TextKit=\(drawsWithTextKit) 先頭=\(leading) 末尾=\(trailing)")
    }

    /// TextKit 2で描画するラベルは、大きくした絵文字をUILabelと同じサイズで行の上端から描画する。行数制限で切り詰められた絵文字は描画しない。
    @Test func textKitLabelDrawsOverlaidEmojiAtTheLineTopAndSkipsTruncatedOnes() throws {
        var renderer = renderer(.offline)
        renderer.textColor = .black
        renderer.emojiStyle = .system
        renderer.unicodeEmojiScale = 2
        let text = renderer.render(.plain("文😀", emojis: []))
        let overlaid = try #require(try coloredRows(of: text, drawsWithTextKit: true))
        let drawnByLabel = try #require(try coloredRows(of: text))

        #expect(abs(overlaid.count - drawnByLabel.count) <= 1, "\(overlaid) \(drawnByLabel)")
        // フォントのまま配置すると、絵文字の上にフォントの余白分が空く。
        #expect(overlaid.lowerBound < drawnByLabel.lowerBound - 8, "\(overlaid) \(drawnByLabel)")

        // カラーピクセルは、カラー絵文字と同じ行にある文字の縁にも出るため、絵文字の高さより低いことで絵文字が描画されていないことを確認する。
        let truncated = try coloredRows(of: renderer.render(.plain(String(repeating: "文", count: 40) + "😀", emojis: [])), width: 200, drawsWithTextKit: true, numberOfLines: 1)
        #expect((truncated?.count ?? 0) < overlaid.count / 2, "\(String(describing: truncated))")
    }
}

@MainActor
private final class LoadRecorder {
    var urls: Set<URL> = []
}

extension RichTextRendererTests {
    private func mentionReply(_ rest: String) -> RichText {
        let url = URL(string: "https://example.social/@bob")
        return RichText(blocks: [.init(inlines: (url.map { [.link("@bob", .mention(acct: "bob", url: $0), [])] } ?? []) + [.text(rest, [])])])
    }

    /// 絵文字だけの本文では、カスタム絵文字と通常の絵文字の倍率に同じ拡大率を掛けて描画する。先頭のメンションは通常サイズのまま描画する。
    @Test func emojiOnlyBodyMultipliesBothEmojiScales() throws {
        let blobcat = try emoji("blobcat")
        var renderer = renderer(.offline)
        renderer.emojiScale = 1.5
        renderer.unicodeEmojiScale = 0.8
        renderer.emojiOnly = EmojiOnlyEnlargement(scale: 2, limit: 10)
        var text = mentionReply(" 😀")
        text.blocks[0].inlines.append(.emoji(blobcat))
        let rendered = renderer.render(text)
        let string = rendered.string as NSString

        let emojiFont = try #require(rendered.attribute(.font, at: string.range(of: "😀").location, effectiveRange: nil) as? UIFont)
        #expect(abs(EmojiFont.glyphHeight(of: emojiFont) - EmojiFont.glyphHeight(of: font) * 1.6) < 0.01)
        let bounds = try #require(attachments(in: rendered).first).bounds
        #expect(abs(bounds.height - EmojiFont.glyphHeight(of: font) * 3) < 0.01)
        let mentionFont = try #require(rendered.attribute(.font, at: string.range(of: "@bob").location, effectiveRange: nil) as? UIFont)
        #expect(mentionFont.pointSize == font.pointSize)
        #expect(rendered.attribute(.emojiOnlyBody, at: 0, effectiveRange: nil) != nil)
    }

    /// 上限より多い絵文字は大きくしない。絵文字だけの本文であることは残す。
    @Test(arguments: [(2, true), (1, false), (0, false)])
    func emojiOnlyBodyIsEnlargedUpToTheLimit(limit: Int, enlarged: Bool) throws {
        var renderer = renderer(.offline)
        renderer.emojiOnly = EmojiOnlyEnlargement(scale: 2, limit: limit)
        let rendered = renderer.render(.plain("😀🎉", emojis: []))

        let emojiFont = try #require(rendered.attribute(.font, at: (rendered.string as NSString).range(of: "😀").location, effectiveRange: nil) as? UIFont)
        #expect(abs(EmojiFont.glyphHeight(of: emojiFont) - EmojiFont.glyphHeight(of: font) * (enlarged ? 2 : 1)) < 0.01)
        #expect(rendered.attribute(.emojiOnlyBody, at: 0, effectiveRange: nil) != nil)
    }

    /// 文字のある本文は、絵文字だけの本文として扱わない。
    @Test func mixedBodyIsNotEnlarged() throws {
        var renderer = renderer(.offline)
        renderer.emojiOnly = EmojiOnlyEnlargement(scale: 2, limit: 10)
        let rendered = renderer.render(.plain("いいね😀", emojis: []))

        #expect(rendered.attribute(.scaledUnicodeEmoji, at: (rendered.string as NSString).range(of: "😀").location, effectiveRange: nil) == nil)
        #expect(rendered.attribute(.emojiOnlyBody, at: 0, effectiveRange: nil) == nil)
    }

    /// 絵文字かどうかは描画するフォントで判定する。等幅フォントがグリフを持たず絵文字フォントで描画される文字は、コード書式でも絵文字として扱う。
    @Test func emojiOnlyBodyJudgesCodeWithTheMonospacedFont() throws {
        var renderer = renderer(.offline)
        renderer.emojiOnly = EmojiOnlyEnlargement(scale: 2, limit: 10)
        let rendered = renderer.render(RichText(blocks: [.init(inlines: [.text("✈", .code), .text("😀", [])])]))

        #expect(rendered.attribute(.emojiOnlyBody, at: 0, effectiveRange: nil) != nil)
    }
}
