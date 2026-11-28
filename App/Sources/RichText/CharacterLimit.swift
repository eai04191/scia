import SciaCore
import TextKit2Label
import UIKit

extension NSAttributedString {
    /// 文字のコンテナの最大文字数（`LayoutLineLimit.maximumCharacters`）で切った文字。決まりはdocs/text-container.mdの「文字のコンテナ」にある。切らなければnil。
    /// 画面に見える1文字（合字の絵文字、カスタム絵文字も1文字）で数える。絵文字の前に置いた幅のない文字と、自動翻訳のマークの空きは数えない。
    /// 渡すのは自分の文字だけにする。自分のインラインの子は数えないため。
    func limitingCharacters(_ limit: LayoutLineLimit) -> NSAttributedString? {
        guard limit.limitsCharacters, length > 0 else { return nil }
        var counted = 0
        var cut: Int?
        (string as NSString).enumerateSubstrings(in: NSRange(location: 0, length: length), options: .byComposedCharacterSequences) { _, range, _, stop in
            let attributes = self.attributes(at: range.location, effectiveRange: nil)
            guard attributes[.leadingEmojiGuard] == nil, attributes[.translationMark] == nil else { return }
            counted += 1
            if counted > limit.maximumCharacters {
                cut = range.location
                stop.pointee = true
            }
        }
        guard let cut else { return nil }
        let kept = NSMutableAttributedString(attributedString: attributedSubstring(from: NSRange(location: 0, length: cut)))
        kept.trimTrailingCharacters()
        guard kept.length > 0 else { return kept }
        kept.addAttribute(.characterLimited, value: true, range: NSRange(location: 0, length: kept.length))
        switch limit.characterEnding {
        case .ellipsis:
            let attributes = kept.attributes(at: kept.length - 1, effectiveRange: nil).filter { Self.ellipsisAttributes.contains($0.key) }
            var ellipsis = attributes
            ellipsis[.characterLimited] = true
            kept.append(NSAttributedString(string: "…", attributes: ellipsis))
        case .fade:
            kept.addAttribute(.characterLimitFade, value: CharacterLimitFade(width: limit.fadeWidth), range: NSRange(location: 0, length: kept.length))
        case .clip, .readMore:
            break
        }
        return kept
    }

    /// “…”に引き継ぐ書式。絵文字の画像やリンクは引き継がない。
    private static let ellipsisAttributes: Set<NSAttributedString.Key> = [.font, .foregroundColor, .paragraphStyle, .baselineOffset]
}

private extension NSMutableAttributedString {
    /// 末尾の空白と改行と、絵文字の前に置いた幅のない文字を除く。切ったところの直前に残っても見えず、“…”やぼかしの位置が文字から離れるため。
    func trimTrailingCharacters() {
        while length > 0 {
            let range = (string as NSString).rangeOfComposedCharacterSequence(at: length - 1)
            let text = (string as NSString).substring(with: range)
            let isGuard = attribute(.leadingEmojiGuard, at: range.location, effectiveRange: nil) != nil
            guard isGuard || text.allSatisfy({ $0.isWhitespace || $0.isNewline }) else { return }
            deleteCharacters(in: range)
        }
    }
}

extension NSAttributedString {
    /// 最大文字数で切った文字のうち、`isOwn`が書式から自分の文字と決めたものを含む。切った文字は、切った部分を選べないので、「テキストを選択」で選ばない。
    func containsCharacterLimitedText(isOwn: ([NSAttributedString.Key: Any]) -> Bool) -> Bool {
        var found = false
        enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, _, stop in
            if attributes[.characterLimited] != nil, isOwn(attributes) {
                found = true
                stop.pointee = true
            }
        }
        return found
    }
}

extension NSAttributedString.Key {
    /// 最大文字数で切った文字。
    static let characterLimited = NSAttributedString.Key("net.mizle.scia.characterLimited")
    /// 最大文字数で切って「ぼかす」部品の文字。値は`CharacterLimitFade`。描くときに、最後の文字の端から幅の分だけ手前までを透明へ向けて薄くする。
    static let characterLimitFade = NSAttributedString.Key("net.mizle.scia.characterLimitFade")
}

extension EmojiLabel {
    /// 最大文字数で切って「ぼかす」部品の、薄くする範囲（ラベルの座標）と、透明にしきる端、薄くし始める位置。
    /// 範囲は、切った文字の最後の行の、その部品の文字の中だけにする。ぼかす幅が部品の文字より広くても、となりの部品の文字を薄くしないため。
    func characterLimitFades(in layout: TextLayout) -> [(rect: CGRect, edge: CGFloat, inner: CGFloat)] {
        guard let attributedText, attributedText.length > 0 else { return [] }
        let contentStorage = layout.contentStorage
        var fades: [(rect: CGRect, edge: CGFloat, inner: CGFloat)] = []
        let isRightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
        attributedText.enumerateAttribute(.characterLimitFade, in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
            guard let fade = value as? CharacterLimitFade, fade.width > 0,
                  let start = contentStorage.location(contentStorage.documentRange.location, offsetBy: range.location),
                  let end = contentStorage.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { return }
            var segment: CGRect?
            layout.layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
                segment = frame
                return true
            }
            guard let segment, segment.minY < bounds.maxY else { return }
            let width = min(CGFloat(fade.width), segment.width)
            let edge = isRightToLeft ? segment.minX : segment.maxX
            let inner = isRightToLeft ? edge + width : edge - width
            fades.append((CGRect(x: min(edge, inner), y: segment.minY, width: width, height: segment.height), edge, inner))
        }
        return fades
    }

    /// 最大文字数で切って「ぼかす」部品の末尾を、描いた文字ごと透明へ向けて薄くする。描いたあとに呼ぶ。
    func fadeCharacterLimitEnds() {
        guard let attributedText, attributedText.length > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let fades = characterLimitFades(in: textLayout(of: attributedText))
        guard !fades.isEmpty,
              let gradient = CGGradient(colorsSpace: nil, colors: [UIColor.clear.cgColor, UIColor.black.cgColor] as CFArray, locations: [0, 1]) else { return }
        for fade in fades {
            context.saveGState()
            context.setBlendMode(.destinationOut)
            context.clip(to: fade.rect)
            context.drawLinearGradient(gradient, start: CGPoint(x: fade.inner, y: 0), end: CGPoint(x: fade.edge, y: 0), options: [.drawsAfterEndLocation])
            context.restoreGState()
        }
    }
}

/// 最大文字数で切って「ぼかす」部品の文字に付ける値。部品ごとに別のものを付け、となり合う部品の文字が1つの範囲にまとまらないようにする。
final class CharacterLimitFade: NSObject {
    let width: Double

    init(width: Double) {
        self.width = width
    }
}
