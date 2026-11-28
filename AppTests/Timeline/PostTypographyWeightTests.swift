import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 文字の太さ（docs/appearance.mdの「文字の太さ」）。
@Suite(.scratch, .failureState)
@MainActor
struct PostTypographyWeightTests {
    /// 既定の太さは、今までの描かれ方のままにする。今まで太字（`traitBold`）で描いていた文字は同じ書体に、ほかは太さを足さない書体になる。
    @Test func defaultWeightsKeepPreviousFonts() throws {
        let typography = PostTypography.standard
        let plain = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        let bold = try #require(plain.withSymbolicTraits(.traitBold))
        for role in [PostTypography.Role.namePrimary, .spoilerButton, .filterWarningButton, .xPostName, .linkCardTitle] {
            let font = typography.font(role)
            #expect(font.fontName == UIFont(descriptor: bold, size: font.pointSize).fontName, "\(role)")
        }
        for role in [PostTypography.Role.body, .nameSecondary, .time, .pollOption, .notificationHeader] {
            let font = typography.font(role)
            #expect(font.fontName == UIFont(descriptor: plain, size: font.pointSize).fontName, "\(role)")
        }
    }

    /// 投票の強調する所は選択肢の太さの2つ後ろ、強調しない割合は選択肢と同じ太さにする。既定の選択肢（Regular）では、今までの決め打ち（Semibold）と同じ書体になる。
    @Test(arguments: [(TextWeight.regular, TextWeight.semibold), (.bold, .black), (.black, .black)])
    func pollEmphasisFollowsOptionWeight(option: TextWeight, expected: TextWeight) {
        let font = UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .subheadline).withWeight(option), size: 15)
        #expect(TextWeight(font: font.emphasizedInPoll) == expected)
        if option == .regular {
            let previous = UIFont(descriptor: font.fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold]]), size: 15)
            #expect(font.emphasizedInPoll.fontName == previous.fontName)
        }
    }

    /// 本文の太字の部分は、本文の太さの2つ後ろの太さで描く。
    @Test(arguments: [(TextWeight.regular, TextWeight.semibold), (.medium, .bold), (.heavy, .black), (.black, .black)])
    func boldPartIsTwoStepsHeavier(body: TextWeight, expected: TextWeight) {
        let base = UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .subheadline).withWeight(body), size: 15)
        let renderer = RichTextRenderer(font: base, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("en"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        let text = renderer.render(RichText(blocks: [.init(inlines: [.text("bold", [.bold])])]))
        let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        #expect(font.map(TextWeight.init(font:)) == expected)
    }

    /// コードも本文の太さで描き、太字のコードは本文の太さの2つ後ろにする。
    @Test(arguments: [(TextWeight.regular, false, TextWeight.regular), (.regular, true, .semibold), (.heavy, false, .heavy), (.medium, true, .bold)])
    func codeFollowsBodyWeight(body: TextWeight, bold: Bool, expected: TextWeight) {
        let base = UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .subheadline).withWeight(body), size: 15)
        let renderer = RichTextRenderer(font: base, textColor: .label, settings: AppDependencies.settings, emojiImages: .offline, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(AppDependencies.settings.global.animatesCustomEmojis), language: .uniform("en"), emojiStyle: AppDependencies.settings.global.emojiStyle)
        let text = renderer.render(RichText(blocks: [.init(inlines: [.text("code", bold ? [.code, .bold] : [.code])])]))
        let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        #expect(font.map(TextWeight.init(font:)) == expected)
    }
}
