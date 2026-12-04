import SciaCore
import SciaTesting
import Testing
import TextKit2Label
import UIKit
@testable import Scia

/// 行より広いカスタム絵文字を、行の幅まで縮小して配置する（`LineFittingAttachment`、`RichTextRenderer.fittingWideEmojis`）。
@MainActor
@Suite(.failureState)
struct LineFittingAttachmentTests {
    private let font = UIFont.preferredFont(forTextStyle: .body)
    private let width: CGFloat = 328

    /// 縦横比`aspect`の絵文字画像を読み込ませてから、`blocks`を描画する。
    private func render(aspect: CGFloat, emojiOnly: Bool = false, _ blocks: (CustomEmoji) -> [RichText.Block]) async throws -> NSAttributedString {
        let url = try #require(URL(string: "https://example.social/emoji/wide\(aspect).png"))
        let emoji = CustomEmoji(shortcode: "wide", url: url, staticUrl: url)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 10 * aspect, height: 10)).image { _ in }.pngData())
        let store = EmojiImageStore { _ in png }
        var renderer = RichTextRenderer(font: font, textColor: .label, settings: AppDependencies.settings, emojiImages: store, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("ja"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        renderer.emojiOnly = emojiOnly ? EmojiOnlyEnlargement(scale: 2, limit: 10) : nil
        let text = RichText(blocks: blocks(emoji))
        _ = renderer.render(text)
        try await waitUntil { store.image(for: url, pixelHeight: EmojiImageStore<UIImage>.pixelHeight) != nil }
        return renderer.render(text)
    }

    private func label(_ text: NSAttributedString, drawsWithTextKit: Bool) -> LinkLabel {
        let label = LinkLabel()
        label.numberOfLines = 0
        label.drawsWithTextKit = drawsWithTextKit
        label.attributedText = text
        let height = label.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)).height
        label.frame = CGRect(x: 0, y: 0, width: width, height: height)
        return label
    }

    /// `label`が配置したカスタム絵文字のフレームを、ラベルの座標系で返す。
    private func attachmentFrames(in label: LinkLabel, text: NSAttributedString) -> [CGRect] {
        let layout = label.textLayout(of: text)
        var frames: [CGRect] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard value is LineFittingAttachment,
                  let location = layout.contentStorage.location(layout.contentStorage.documentRange.location, offsetBy: range.location),
                  let fragment = layout.layoutManager.textLayoutFragment(for: location)
            else { return }
            frames.append(fragment.frameForTextAttachment(at: location).offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY))
        }
        return frames
    }

    /// 引用やリストでインデントした段落でも、行より広い絵文字は、インデントを引いた行の幅に収まる。TextKitが渡す行の幅はインデントを引かないため。
    @Test(arguments: [false, true])
    func wideEmojiFitsTheIndentedLine(drawsWithTextKit: Bool) async throws {
        let text = try await render(aspect: 80) { emoji in
            [
                .init(inlines: [.text("引用 ", []), .emoji(emoji)], quoteLevel: 1),
                .init(inlines: [.text("リスト ", []), .emoji(emoji)], listMarker: "•", listLevel: 1),
                .init(inlines: [.emoji(emoji)]),
            ]
        }
        let frames = attachmentFrames(in: label(text, drawsWithTextKit: drawsWithTextKit), text: text)

        #expect(frames.count == 3)
        for frame in frames {
            #expect(frame.minX >= 0 && frame.maxX <= width + 0.01, "\(frame)")
        }
        #expect(abs((frames.last?.width ?? 0) - width) < 0.01, "インデントのない段落では行の幅いっぱいに縮小する")
    }

    /// 縮小した絵文字だけの本文は、縮小した絵文字の高さの行に並ぶ。縮小前のサイズで付けた行の高さのままだと、絵文字の上に余白ができる。
    @Test func emojiOnlyLineIsAsTallAsTheFittedEmoji() async throws {
        let text = try await render(aspect: 16, emojiOnly: true) { [.init(inlines: [.emoji($0)])] }
        let label = label(text, drawsWithTextKit: true)
        let frame = try #require(attachmentFrames(in: label, text: text).first)

        #expect(abs(frame.width - width) < 0.01)
        #expect(label.bounds.height < frame.height + 1, "行の高さ\(label.bounds.height) 絵文字\(frame)")
        #expect(frame.minY >= -0.01, "\(frame)")
    }

    /// 本文の字面の上下は、縮小して配置した絵文字のサイズで測る。縮小前のサイズで測ると、上下の要素とのあいだが縮小した分だけ空く。
    @Test func glyphInsetsAreMeasuredFromTheFittedEmoji() async throws {
        let text = try await render(aspect: 16, emojiOnly: true) { [.init(inlines: [.emoji($0)])] }
        let label = label(text, drawsWithTextKit: true)
        let frame = try #require(attachmentFrames(in: label, text: text).first)
        let baselines = label.textKitBaselines(width: width)

        let top = GlyphMetrics.textTopInset(of: text, width: width)
        let bottom = GlyphMetrics.textBottomInset(of: text, width: width)
        // 絵文字は字面より上下へ伸びるので、字面の上下は絵文字の上下の端になる。
        #expect(abs(top - (baselines.first - frame.minY)) < 0.5, "上\(top) ベースライン\(baselines.first) 絵文字\(frame)")
        #expect(abs(bottom - (frame.maxY - (label.bounds.height - baselines.lastFromBottom))) < 0.5, "下\(bottom) 絵文字\(frame)")
        #expect(top < GlyphMetrics.textTopInset(of: text))
    }
}
