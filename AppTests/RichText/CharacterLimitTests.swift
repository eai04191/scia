import SciaCore
import SciaTesting
import Testing
import TextKit2Label
import UIKit
@testable import Scia

/// 文字のコンテナの最大文字数（docs/text-container.mdの「文字のコンテナ」）。
@Suite(.scratch, .failureState)
@MainActor
struct CharacterLimitTests {
    private func limit(_ count: Int, _ ending: LayoutTextEnding = .ellipsis) -> LayoutLineLimit {
        LayoutLineLimit(threshold: 0, truncatedLines: 0, ending: .fade, maximumCharacters: count, characterEnding: ending, fadeWidth: 12)
    }

    /// 合字の絵文字とカスタム絵文字は1文字に数え、絵文字の前の幅のない文字は数えない。
    @Test func countsVisibleCharacters() throws {
        let text = NSMutableAttributedString(string: "あ👨‍👩‍👧")
        text.append(NSAttributedString(string: RichTextRenderer.leadingEmojiGuard, attributes: [.leadingEmojiGuard: true]))
        text.append(NSAttributedString(attachment: NSTextAttachment()))
        text.append(NSAttributedString(string: "い"))

        #expect(text.limitingCharacters(limit(4)) == nil)
        let cut = try #require(text.limitingCharacters(limit(3, .clip)))
        #expect(cut.string.hasSuffix("\u{FFFC}"))
        #expect(!cut.string.contains("い"))
    }

    /// 切ったところの扱いごとに、“…”を足すか、末尾の文字に薄くする幅を付ける。切る直前の空白は残さない。
    @Test(arguments: [LayoutTextEnding.ellipsis, .clip, .fade])
    func endsAsChosen(ending: LayoutTextEnding) throws {
        let font = UIFont.systemFont(ofSize: 15)
        let text = NSAttributedString(string: "ながい なまえです", attributes: [.font: font])

        let cut = try #require(text.limitingCharacters(limit(4, ending)))

        switch ending {
        case .ellipsis:
            #expect(cut.string == "ながい…")
            #expect(cut.attribute(.font, at: cut.length - 1, effectiveRange: nil) as? UIFont == font)
        case .fade:
            #expect(cut.string == "ながい")
            #expect((cut.attribute(.characterLimitFade, at: cut.length - 1, effectiveRange: nil) as? CharacterLimitFade)?.width == 12)
        default:
            #expect(cut.string == "ながい")
            #expect(cut.attribute(.characterLimitFade, at: cut.length - 1, effectiveRange: nil) == nil)
        }
        #expect(cut.containsCharacterLimitedText { _ in true })
    }

    /// 最大文字数を指定しなければ切らない。
    @Test func noLimitKeepsText() {
        #expect(NSAttributedString(string: "ながいなまえ").limitingCharacters(.none) == nil)
    }

    /// 薄くする範囲は、切った部品の文字の中に限る。ぼかす幅が部品の文字より広くても、続く文字は薄くしない。
    @Test func fadeStaysInsideOwnText() throws {
        let font = UIFont.systemFont(ofSize: 17)
        let own = try #require(NSAttributedString(string: "ながい", attributes: [.font: font]).limitingCharacters(LayoutLineLimit(threshold: 0, truncatedLines: 0, ending: .fade, maximumCharacters: 1, characterEnding: .fade, fadeWidth: 80)))
        let text = NSMutableAttributedString(attributedString: own)
        text.append(NSAttributedString(string: "つづき", attributes: [.font: font]))
        let label = EmojiLabel()
        label.attributedText = text
        label.frame = CGRect(origin: .zero, size: label.sizeThatFits(CGSize(width: 300, height: 100)))
        let ownWidth = (own.string as NSString).size(withAttributes: [.font: font]).width

        let fade = try #require(label.characterLimitFades(in: label.textLayout(of: text)).first)

        #expect(fade.rect.minX >= -0.5)
        #expect(fade.rect.maxX <= ownWidth + 0.5)
    }
}
