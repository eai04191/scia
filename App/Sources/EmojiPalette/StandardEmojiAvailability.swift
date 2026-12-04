import CoreText
import SciaCore
import UIKit

/// 端末で描けるUnicodeの絵文字だけを、絵文字ピッカーに並べる。
///
/// アプリに同梱している絵文字リスト（`StandardEmojiCatalog`）は、twemojiフォントと同じUnicodeバージョンで作っている。OSの絵文字で描く設定では、
/// 端末のiOSがまだ対応していない新しい絵文字が豆腐（□）やばらばらのパーツで描かれるため除外する。
/// 描けるかは、OSの絵文字フォントで並べたときにそのフォントの1つのグリフになるかで判定する。ZWJでつないだ新しい絵文字は各パーツは描けるため、グリフ数で見分ける。
/// 1つのコードポイントの新しい絵文字はCoreTextがLastResortフォントの代替グリフ1つで描くため、実際に使われたフォントでも見分ける。
/// 古いバージョンの絵文字はどのiOSでも描けるので、判定するのは新しいバージョンだけにする。
@MainActor
enum StandardEmojiAvailability {
    /// これより前のバージョンは判定せずに描けるとみなす。iOS 18で対応したバージョン。
    private static let checkedFromVersion = 16.0
    private static var systemGroups: [StandardEmojiGroup]?

    private static var toned: (style: EmojiStyle, tone: EmojiSkinTone, groups: [StandardEmojiGroup])?

    /// `style`で描ける絵文字を、肌の色を変えられるものは`skinTone`の色にして並べたリスト。
    static func groups(for style: EmojiStyle, skinTone: EmojiSkinTone) -> [StandardEmojiGroup] {
        guard skinTone != .none else { return groups(for: style) }
        if let toned, toned.style == style, toned.tone == skinTone { return toned.groups }
        let groups = groups(for: style).withSkinTone(skinTone)
        toned = (style, skinTone, groups)
        return groups
    }

    static func groups(for style: EmojiStyle) -> [StandardEmojiGroup] {
        switch style {
        case .twemoji:
            return StandardEmojiCatalog.groups
        case .system:
            if let systemGroups { return systemGroups }
            let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 20, nil)
            let groups = StandardEmojiCatalog.groups.map { group in
                StandardEmojiGroup(title: group.title, emojis: group.emojis.filter { emoji in
                    (Double(emoji.version) ?? 0) < checkedFromVersion || isSingleGlyph(emoji.emoji, font: font)
                }.map { emoji in
                    // 肌の色を付けたシーケンスは、元の絵文字より後のバージョンで追加されたものがある（うさ耳の人やレスリングは17.0）。
                    // 端末が1つの絵文字として描けないシーケンスは選ばせない。2人の色が違う組み合わせだけ描けないなら、2人同じ色だけを選ばせる。
                    guard let samples = emoji.skinToneSamples else { return emoji }
                    guard isSingleGlyph(samples.same, font: font) else { return emoji.removingSkinTones() }
                    guard let mixed = samples.mixed, !isSingleGlyph(mixed, font: font) else { return emoji }
                    return emoji.limitingSkinTonesToSameForBoth()
                })
            }
            systemGroups = groups
            return groups
        }
    }

    private static func isSingleGlyph(_ emoji: String, font: CTFont) -> Bool {
        let string = NSAttributedString(string: emoji, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(string)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1, let run = runs.first,
              let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as? UIFont,
              runFont.fontName == CTFontCopyPostScriptName(font) as String
        else { return false }
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
        CTRunGetAdvances(run, CFRange(location: 0, length: count), &advances)
        guard count > 0, !glyphs.contains(0) else { return false }
        // グリフが複数でも、送り幅を持つものが1つなら、重ねて1つの絵文字として描かれる。
        // 2人の肌の色が違うシーケンス（🫱🏻‍🫲🏼など）は、iPad miniのシミュレーター（iOS 27.2）ではグリフ2つを重ねて描かれ、送り幅は片方が0だった。
        // フォントが1つの絵文字にできないシーケンスは、グリフごとに送り幅を持って横に並ぶ。
        return advances.filter { $0.width > 0 }.count == 1
    }
}
