import CoreText
import MemoryCache
import SciaCore
import Synchronization
import UIKit

/// Unicodeの絵文字を、設定のスタイルで描くフォントにする。
/// twemojiでは、アプリにバンドルしたtwemojiフォント（`Tools/build-twemoji-font.py`で生成）をフォールバックフォントの先頭に置く。
/// 標準フォントにない文字はAppleの絵文字より先にtwemojiで探されるため、「©」のように標準フォントで描ける文字は、絵文字にならずにテキストのまま描かれる。
/// 文字列は変えないため、コピーや読み上げ、行の折り返しは、Appleの絵文字で描くときと変わらない。
/// タイムラインの本文はメインスレッドの外でも作るため、キャッシュテーブルは`Mutex`で守る。
enum EmojiFont {
    private struct FontKey: Hashable {
        let font: UIFont
        let language: String?
    }
    private struct Fonts {
        var cache: [FontKey: UIFont] = [:]
        /// twemojiを追加したフォントから、追加前の元のフォントを引く。
        var originals: [UIFont: UIFont] = [:]
    }
    private static let fonts = Mutex(Fonts())

    private static let twemoji: UIFontDescriptor = {
        guard let url = Bundle.main.url(forResource: "Twemoji", withExtension: "ttf"),
              let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
        else {
            fatalError("アプリにtwemojiフォント（Twemoji.ttf）がバンドルされていない")
        }
        return descriptor as UIFontDescriptor
    }()

    /// - Parameter language: 文字列に付ける言語（`.languageIdentifier`）。絵文字だけを描くときはnil。
    ///   フォールバックフォントのリストを付けたフォントでは、システムが文字列の言語で漢字とかなのフォントを選び分けなくなり、中国語の文もヒラギノで描かれる。
    ///   twemojiの後ろに、その言語でシステムが使うカスケードリストを続けて、Appleの絵文字で描くときと同じフォントを選ばせる。
    static func font(_ font: UIFont, style: EmojiStyle, language: String? = nil) -> UIFont {
        switch style {
        case .system:
            return font
        case .twemoji:
            let key = FontKey(font: font, language: language)
            if let cached = fonts.withLock({ $0.cache[key] }) { return cached }
            var cascade = (font.fontDescriptor.object(forKey: .cascadeList) as? [UIFontDescriptor]) ?? []
            if let language, let defaults = CTFontCopyDefaultCascadeListForLanguages(font as CTFont, [language] as CFArray) as? [CTFontDescriptor] {
                cascade += defaults as [UIFontDescriptor]
            }
            let descriptor = font.fontDescriptor.addingAttributes([.cascadeList: [twemoji] + cascade])
            let result = UIFont(descriptor: descriptor, size: font.pointSize)
            return fonts.withLock { fonts in
                // ほかのスレッドが先に作っていれば、そちらを使う。足す前の書体を引く表と同じものを返すため。
                if let cached = fonts.cache[key] { return cached }
                fonts.cache[key] = result
                fonts.originals[result] = font
                return result
            }
        }
    }

    /// `font(_:style:language:)`で作ったフォントを、言語を渡さずに作ったフォントにする。ほかのフォントはそのまま返す。
    static func removingLanguage(from font: UIFont) -> UIFont {
        guard let original = fonts.withLock({ $0.originals[font] }) else { return font }
        return self.font(original, style: .twemoji)
    }

    /// 計測に使う絵文字。Appleの絵文字でもtwemojiでも、グリフの枠いっぱいに描く。
    private static let measuredEmoji = "🟥"
    private static let glyphBounds = Mutex<[UIFont: CGRect]>([:])
    private struct SizeKey: Hashable {
        let font: UIFont
        let glyphHeight: CGFloat
    }
    private static let sizes = Mutex<[SizeKey: CGFloat]>([:])

    /// `font`の文字として描いた絵文字のグリフの高さ。
    /// Appleの絵文字は、小さい文字ほど文字の大きさより大きめに描く（17ptの文字で約20.5pt、25pt以上で文字と同じ）ため、文字の大きさからは求めない。
    static func glyphHeight(of font: UIFont) -> CGFloat {
        glyphBounds(of: font).height
    }

    /// `font`の文字として描いた絵文字のグリフ境界。ベースラインからの座標（上が正）。`font`のフォールバックフォント（Appleの絵文字またはtwemoji）のグリフ境界で測る。
    /// 絵文字フォントのascenderとdescenderは、実際の絵文字グリフより上下に余白を持つため、描画位置と上下の範囲はこの境界で求める。
    static func glyphBounds(of font: UIFont) -> CGRect {
        if let cached = glyphBounds.withLock({ $0[font] }) { return cached }
        let bounds = measureGlyphBounds(of: font)
        glyphBounds.withLock { $0[font] = bounds }
        return bounds
    }

    private static func measureGlyphBounds(of font: UIFont) -> CGRect {
        let characters = Array(measuredEmoji.utf16)
        let fallback = CTFontCreateForString(font as CTFont, measuredEmoji as CFString, CFRange(location: 0, length: characters.count))
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(fallback, characters, &glyphs, characters.count), glyphs[0] != 0 else {
            fatalError("絵文字フォントに「\(measuredEmoji)」がない")
        }
        return CTFontGetBoundingRectsForGlyphs(fallback, .default, glyphs, nil, 1)
    }

    private struct ClusterKey: Hashable {
        let text: String
        let font: UIFont
    }
    /// 書記素クラスタは、異体字セレクターなどの並べ方で、見え方が同じでも別の文字列になり、種類に限りがない。
    /// 投稿から読んだ文字列を持ち続けないよう、キーの文字列の長さ（UTF-16の数）を重さにして上限を付ける。
    /// 上限は、よく使う絵文字を数千個持てる大きさ。捨てたものは、次に使うときに測り直すだけになる。
    private static let textBounds = Mutex(CostLimitedCache<ClusterKey, CGRect>(totalCostLimit: 16 * 1024))

    /// `text`の絵文字（書記素クラスタ1つ）を`font`で描いたときのグリフ境界。ベースラインからの座標（上が正）。
    /// 大きさと位置を揃える基準は`glyphBounds(of:)`の枠だが、「⚕️」や「♀️」のように基準より下へ伸びる絵文字もあるため、
    /// 上下の部品とのあいだを測るときは、その絵文字自身の枠を使う。
    static func glyphBounds(of text: String, in font: UIFont) -> CGRect {
        let key = ClusterKey(text: text, font: font)
        if let cached = textBounds.withLock({ $0.value(forKey: key) }) { return cached }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        _ = textBounds.withLock { $0.setValue(bounds, forKey: key, cost: text.utf16.count) }
        return bounds
    }

    /// 描画した絵文字グリフの高さが`height`になる`font`のサイズ。グリフの高さはフォントサイズに比例しないため、二分探索で求める。
    static func pointSize(of font: UIFont, drawingGlyphsOfHeight height: CGFloat) -> CGFloat {
        let key = SizeKey(font: font, glyphHeight: height)
        if let cached = sizes.withLock({ $0[key] }) { return cached }
        // 探す途中の大きさは、ほかで使わないのでキャッシュしない。
        var low: CGFloat = 0
        var high = height
        while measureGlyphBounds(of: font.withSize(high)).height < height {
            low = high
            high *= 2
        }
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if measureGlyphBounds(of: font.withSize(middle)).height < height {
                low = middle
            } else {
                high = middle
            }
        }
        sizes.withLock { $0[key] = high }
        return high
    }

    /// twemojiで描くとテキスト表現を失う書記素クラスタを、twemojiを追加する前のフォントに戻す。
    /// - U+FE0E（テキスト表示指定）が付いた文字。twemojiはU+FE0Eを区別せず、「☺︎」も絵文字グリフで描くため
    /// - 数字、「#」、「*」にU+FE0Fだけが付き、U+20E3が続かない並び。twemojiはキーキャップ合字の部品としてこれらの文字を空のグリフで持つため、
    ///   合字にならないと文字が消える
    static func restoreTextPresentation(in string: NSMutableAttributedString) {
        let text = string.string as NSString
        // 本文を並べるたびに通るため、すべてのクラスタを見ずに、異体字セレクターのあるクラスタだけを見る。
        var location = 0
        while location < text.length {
            let selector = text.rangeOfCharacter(from: variationSelectors, options: [], range: NSRange(location: location, length: text.length - location))
            guard selector.location != NSNotFound else { return }
            let cluster = text.rangeOfComposedCharacterSequence(at: selector.location)
            location = NSMaxRange(cluster)
            guard needsTextFont(text.substring(with: cluster)),
                  let font = string.attribute(.font, at: cluster.location, effectiveRange: nil) as? UIFont,
                  let original = fonts.withLock({ $0.originals[font] })
            else { continue }
            string.addAttribute(.font, value: original, range: cluster)
        }
    }

    private static let variationSelectors = CharacterSet(charactersIn: "\u{FE0E}\u{FE0F}")

    private static func needsTextFont(_ cluster: String) -> Bool {
        let scalars = cluster.unicodeScalars
        if scalars.contains("\u{FE0E}") { return true }
        guard let first = scalars.first, "0123456789#*".unicodeScalars.contains(first) else { return false }
        return scalars.contains("\u{FE0F}") && !scalars.contains("\u{20E3}")
    }
}
