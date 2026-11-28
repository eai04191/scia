import SciaCore
import Testing
import UIKit
@testable import Scia

/// 文字のコンテナの文字に、インラインの子をつなぐ（docs/text-container.mdの「インラインの子」）。
@Suite(.failureState)
@MainActor
struct InlineTextTests {
    private static let font = UIFont.systemFont(ofSize: 17)

    private static func text(_ string: String) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: font])
    }

    private static func item(leading: [PostLayoutPart] = [], trailing: [PostLayoutPart] = [], gap: LayoutSpacing = .length(4)) throws -> InlineItem<PostLayoutPart> {
        let child = PostLayout.Child(.part(.body), inlineGap: gap, leadingInline: leading.map { .part($0) }, trailingInline: trailing.map { .part($0) })
        return try #require(InlineItem(child) { _ in 0 })
    }

    /// 先頭の子、自分の文字、末尾の子の順につなぎ、あいだにだけすき間の空白を挟む。
    @Test func joinsInOrderWithGapsBetween() throws {
        let composed = try #require(try Self.item(leading: [.name], trailing: [.time]).composed(own: Self.text("本文")) { part in
            part == .name ? Self.text("名前") : part == .time ? Self.text("1分") : nil
        })
        #expect(composed.string == "名前 本文 1分")
        let space = (" " as NSString).size(withAttributes: [.font: Self.font]).width
        let kern = try #require(composed.attribute(.kern, at: 2, effectiveRange: nil) as? CGFloat)
        #expect(abs(kern + space - 4) < 0.001)
    }

    /// 中身のない子は、すき間ごと除く。
    @Test func emptyChildTakesNoGap() throws {
        let composed = try Self.item(leading: [.name], trailing: [.time]).composed(own: Self.text("本文")) { $0 == .time ? Self.text("1分") : nil }
        #expect(composed?.string == "本文 1分")
    }

    /// 自分の文字がなくても、子に中身があればつなぐ。どちらもなければnil。
    @Test func childrenAloneAreComposed() throws {
        let item = try Self.item(leading: [.name])
        #expect(item.composed(own: Self.text("")) { _ in Self.text("名前") }?.string == "名前")
        #expect(item.composed(own: nil) { _ in nil } == nil)
    }

    /// コピーする文字には、インラインの子とすき間の空白を入れない。
    @Test func copiedTextLeavesOutInlineChildren() throws {
        let composed = try #require(try Self.item(leading: [.name], trailing: [.time]).composed(own: Self.text("本文")) { part in
            part == .name ? Self.text("名前") : Self.text("1分")
        })
        #expect(composed.copiedPlainText == "本文")
        #expect(composed.stringWithoutTranslationMark == "本文")
    }

    /// 描くときに先頭に作った翻訳のマークの空きがあれば、先頭の子はその空きのうしろに置く。
    @Test func leadingChildrenFollowTheTranslationMarkMadeByTheRenderer() throws {
        let own = RichTextRenderer.reservingTranslationMark(in: Self.text("本文"), gap: 4)
        let composed = try #require(try Self.item(leading: [.name]).composed(own: own) { _ in Self.text("名前") })
        #expect(composed.translationMarkLocation == 0)
        #expect(composed.string == "\u{FFFC}名前 本文")
    }

    /// 見本でインラインのすき間を帯で示すため、すき間の空白を描く枠を、すき間の長さで返す。
    @Test func gapFramesCoverTheGaps() throws {
        let composed = try #require(try Self.item(leading: [.name], trailing: [.time], gap: .length(12)).composed(own: Self.text("本文")) { part in
            part == .name ? Self.text("名前") : Self.text("1分")
        })
        let label = FadingLabel()
        label.attributedText = composed
        label.frame = CGRect(origin: .zero, size: label.intrinsicContentSize)
        let frames = label.inlineGapFrames()
        #expect(frames.count == 2)
        #expect(frames.allSatisfy { abs($0.width - 12) < 0.5 })
    }
}
