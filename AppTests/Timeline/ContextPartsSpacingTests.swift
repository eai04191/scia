import SciaCore
import Testing
import TextKit2Label
import UIKit
@testable import Scia

/// 投稿のコンテキストの、ブーストした人の名前と添える部分（ハンドル）の間隔。
@Suite(.failureState)
@MainActor
struct ContextPartsSpacingTests {
    /// 名前の末尾がカスタム絵文字でも、末尾が普通の文字の名前と同じだけ、間隔の値で添える部分が右へずれる。
    /// 名前の最後の文字に字送りを付けると、その文字がカスタム絵文字のときに効かなかった。
    @Test func spacingWidensAfterCustomEmoji() throws {
        let url = try #require(URL(string: "https://example.social/emoji/blob.png"))
        let blob = CustomEmoji(shortcode: "blob", url: url, staticUrl: url)
        let font = UIFont.preferredFont(forTextStyle: .footnote)
        let renderer = RichTextRenderer(font: font, textColor: .secondaryLabel, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: false, language: .uniform("ja"), emojiStyle: .system)
        let handle = renderer.render(.plain("@booster", emojis: []))
        func secondaryStart(_ name: NSAttributedString, spacing: CGFloat) throws -> CGFloat {
            let joined = PostContentBuilder.joined(spacing: spacing, [name, handle])
            let range = try #require(joined.secondaryRange)
            // ラベルと同じTextKit 2で並べて、添える部分の最初の文字の左端を測る。
            let storage = NSTextContentStorage()
            storage.attributedString = joined.text
            let layout = NSTextLayoutManager()
            storage.addTextLayoutManager(layout)
            layout.textContainer = NSTextContainer(size: CGSize(width: 2_000, height: 200))
            layout.ensureLayout(for: layout.documentRange)
            let start = try #require(layout.location(layout.documentRange.location, offsetBy: range.location))
            let segment = try #require(NSTextRange(location: start, end: layout.location(start, offsetBy: 1)))
            var x: CGFloat?
            layout.enumerateTextSegments(in: segment, type: .standard, options: []) { _, rect, _, _ in
                x = rect.minX
                return false
            }
            return try #require(x)
        }
        func widening(_ name: NSAttributedString) throws -> CGFloat {
            try secondaryStart(name, spacing: 14) - secondaryStart(name, spacing: 4)
        }
        let plain = try widening(renderer.render(.plain("ブーストした人a", emojis: [])))
        let emoji = try widening(renderer.render(.plain("ブーストした人:blob:", emojis: [blob])))
        #expect(plain > 1)
        #expect(abs(emoji - plain) < 0.5, "普通の文字で\(plain)、カスタム絵文字で\(emoji)")
        // 2つ以上のUTF-16の単位でできた絵文字（🌙、つないだ家族の絵文字）で終わる名前も、普通の文字と同じだけずれる。
        for unicode in ["🌙", "👩‍👩‍👧"] {
            let widened = try widening(renderer.render(.plain("ブーストした人\(unicode)", emojis: [])))
            #expect(abs(widened - plain) < 0.5, "普通の文字で\(plain)、\(unicode)で\(widened)")
        }
    }

    /// 普通の絵文字を大きく描くとき（倍率が1以外）も、絵文字で終わる名前と普通の文字で終わる名前で、間隔の値で添える部分がずれる量は同じ。
    /// 大きく描く絵文字は、ラベルで描くときに場所取りと幅のない文字に置き換えるので、置き換えたあとの文字で並べて測る。
    @Test(arguments: ["🌙", "👩‍👩‍👧", "🇯🇵"])
    func spacingWidensAfterScaledEmoji(emoji: String) throws {
        let font = UIFont.preferredFont(forTextStyle: .footnote)
        let renderer = RichTextRenderer(font: font, textColor: .secondaryLabel, settings: AppDependencies.settings, unicodeEmojiScale: 2, emojiImages: .offline, animatesEmojis: false, language: .uniform("ja"), emojiStyle: .system)
        let handle = renderer.render(.plain("@booster", emojis: []))
        func secondaryStart(_ name: NSAttributedString, spacing: CGFloat) throws -> CGFloat {
            let joined = PostContentBuilder.joined(spacing: spacing, [name, handle])
            let placed = TextKitLabelLayout.placingOverlaidGlyphs(joined.text)
            // 置き換えで文字数が変わらないので、添える部分の位置は置き換える前と同じ。
            let range = try #require(joined.secondaryRange)
            let storage = NSTextContentStorage()
            storage.attributedString = placed
            let layout = NSTextLayoutManager()
            storage.addTextLayoutManager(layout)
            layout.textContainer = NSTextContainer(size: CGSize(width: 2_000, height: 200))
            layout.ensureLayout(for: layout.documentRange)
            let start = try #require(layout.location(layout.documentRange.location, offsetBy: range.location))
            let segment = try #require(NSTextRange(location: start, end: layout.location(start, offsetBy: 1)))
            var x: CGFloat?
            layout.enumerateTextSegments(in: segment, type: .standard, options: []) { _, rect, _, _ in
                x = rect.minX
                return false
            }
            return try #require(x)
        }
        func widening(_ name: NSAttributedString) throws -> CGFloat {
            try secondaryStart(name, spacing: 14) - secondaryStart(name, spacing: 4)
        }
        let plain = try widening(renderer.render(.plain("ブーストした人a", emojis: [])))
        let widened = try widening(renderer.render(.plain("ブーストした人\(emoji)", emojis: [])))
        #expect(abs(widened - plain) < 0.5, "普通の文字で\(plain)、\(emoji)で\(widened)")
    }

    /// 名前の最後の文字が2つ以上のUTF-16の単位でできた絵文字のときは、その文字の全体に字送りを付ける。
    /// 最後の1単位にだけ付けると、属性の切れ目で絵文字が割れ、文字化けした四角で描かれるため。
    @Test(arguments: ["🌙", "👩‍👩‍👧"])
    func spacingKeepsLastEmojiWhole(emoji: String) {
        let name = NSAttributedString(string: "ブーストした人\(emoji)")
        let joined = PostContentBuilder.joined(spacing: 4, [name, NSAttributedString(string: "@a")])
        let last = (name.string as NSString).rangeOfComposedCharacterSequence(at: name.length - 1)
        var run = NSRange()
        let kern = joined.text.attribute(.kern, at: last.location, effectiveRange: &run) as? CGFloat
        #expect(kern == 4)
        #expect(run == last)
    }

    /// 間隔のために足した文字は、文字数で切るときに数えない。末尾がカスタム絵文字の名前`A:blob:`とハンドル`@a`を4文字で切っても、全文が入る。
    @Test func spacerIsNotCounted() throws {
        let url = try #require(URL(string: "https://example.social/emoji/blob.png"))
        let renderer = RichTextRenderer(font: .preferredFont(forTextStyle: .footnote), textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: false, language: .uniform("ja"), emojiStyle: .system)
        let name = renderer.render(.plain("A:blob:", emojis: [CustomEmoji(shortcode: "blob", url: url, staticUrl: url)]))
        let joined = PostContentBuilder.joined(spacing: 4, [name, NSAttributedString(string: "@a")])
        let limit = LayoutLineLimit(threshold: 0, truncatedLines: 0, ending: .fade, maximumCharacters: 4, characterEnding: .ellipsis, fadeWidth: 12)
        #expect(joined.text.limitingCharacters(limit) == nil)
    }

    /// 末尾がカスタム絵文字の名前でも、間隔のために足した文字で、ハンドルだけが次の行へ移らない。
    @Test func spacerDoesNotAddLineBreak() throws {
        let url = try #require(URL(string: "https://example.social/emoji/blob.png"))
        let renderer = RichTextRenderer(font: .preferredFont(forTextStyle: .footnote), textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: false, language: .uniform("ja"), emojiStyle: .system)
        let name = renderer.render(.plain("Alice:blob:", emojis: [CustomEmoji(shortcode: "blob", url: url, staticUrl: url)]))
        let joined = PostContentBuilder.joined(spacing: 0, [name, renderer.render(.plain("@booster", emojis: []))])
        let range = try #require(joined.secondaryRange)
        let storage = NSTextContentStorage()
        storage.attributedString = joined.text
        let layout = NSTextLayoutManager()
        storage.addTextLayoutManager(layout)
        layout.textContainer = NSTextContainer(size: CGSize(width: 70, height: 200))
        layout.ensureLayout(for: layout.documentRange)
        var lines: [NSRange] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            lines += fragment.textLineFragments.map(\.characterRange)
            return true
        }
        func line(of index: Int) -> Int? {
            lines.firstIndex { NSLocationInRange(index, $0) }
        }
        // 末尾のカスタム絵文字と、ハンドルの最初の文字が同じ行にある。
        #expect(lines.count > 1)
        #expect(line(of: range.location) == line(of: name.length - 1))
    }
}
