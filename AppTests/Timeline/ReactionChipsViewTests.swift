import Foundation
import Testing
import UIKit
@testable import Scia

/// 絵文字のリアクションの列。投稿では「外観」の「投稿」の値で並べる。
@MainActor
@Suite(.failureState)
struct ReactionChipsViewTests {
    private static func reaction(_ name: String) -> ReactionChipsView.Reaction {
        ReactionChipsView.Reaction(name: name, emoji: NSAttributedString(string: name), count: 1, isMine: false, spokenName: name)
    }

    private static func chips(style: ReactionChipsView.Style) -> [CGRect] {
        let view = ReactionChipsView(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        view.apply([reaction("👍"), reaction("🎉")], style: style)
        view.layoutIfNeeded()
        return view.chipPreviewFrames(in: view)
    }

    /// ボタンのあいだと文字の余白を、渡した値で並べる。
    @Test func laysOutChipsWithStyle() {
        var style = ReactionChipsView.Style.standard
        style.spacing = 20
        style.padding = NSDirectionalEdgeInsets(top: 12, leading: 30, bottom: 12, trailing: 30)
        let standard = Self.chips(style: .standard)
        let wide = Self.chips(style: style)

        #expect(wide.count == 3)
        #expect(wide[1].minX - wide[0].maxX == 20)
        #expect(wide[0].height == standard[0].height + 14)
        #expect(wide[0].width == standard[0].width + 40)
    }

    /// 絵文字を文字より大きく描くときは、ボタンを、その割合で描いた絵文字が上下の余白の内側に収まる高さにする。小さく描くときは、文字の字面の高さのまま。
    /// 小さい文字と大きい倍率で確かめる。Appleの絵文字は小さい文字ほど文字の大きさより大きめに描くので、文字の大きさに倍率を掛けた高さでは足りないため。
    @Test(arguments: [2.0, 4.0])
    func growsHeightWithEmojiScale(scale: Double) {
        var large = ReactionChipsView.Style.standard
        large.font = .systemFont(ofSize: 11)
        large.emojiScale = scale
        var small = ReactionChipsView.Style.standard
        small.emojiScale = 0.5
        let padding = large.padding.top + large.padding.bottom

        #expect(Self.chips(style: large)[0].height >= EmojiFont.glyphHeight(of: large.font) * scale + padding)
        #expect(Self.chips(style: small)[0].height == Self.chips(style: .standard)[0].height)
    }

    /// 左右の余白を大きくしても、狭い列で文字の幅を負にしない。余白は幅の半分までに縮め、ボタンを列の幅に収めて、文字が入る幅を残す。
    @Test func keepsLabelWidthInNarrowColumn() throws {
        var style = ReactionChipsView.Style.standard
        style.padding = NSDirectionalEdgeInsets(top: 5, leading: 100, bottom: 5, trailing: 100)
        let view = ReactionChipsView(frame: CGRect(x: 0, y: 0, width: 120, height: 100))
        view.apply([Self.reaction("👍")], style: style)
        view.layoutIfNeeded()
        let chip = try #require(view.subviews.compactMap { $0 as? ReactionChipButton }.first { $0.accessibilityLabel == "👍 1件" })

        #expect(chip.frame.width <= 120)
        let content = chip.label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width
        #expect(chip.label.frame.width >= content - 0.5)
        #expect(chip.label.frame.minX >= 0)
    }
}
