import SciaCore
import TextKit2Label
import UIKit

/// 文字の中に、ビューを重ねるための空きを置く文字。大きさは`size`の正方形で、中心を`font`の文字の字面の中心に揃える。
func inlineOverlayPiece(part: String, side: CGFloat, font: UIFont) -> NSAttributedString {
    let attachment = LineFittingAttachment()
    attachment.image = RichTextRenderer.emojiPlaceholder
    attachment.bounds = CGRect(x: 0, y: RichTextRenderer.emojiCenterHeight * font.pointSize - side / 2, width: side, height: side)
    let piece = NSMutableAttributedString(attachment: attachment)
    piece.addAttributes([.font: font, .inlineOverlay: part], range: NSRange(location: 0, length: piece.length))
    return piece
}

/// 文字のコンテナの、インラインの子の並び。レイアウトの子から作る（docs/text-container.mdの「インラインの子」）。
struct InlineItem<Part: LayoutPart>: Equatable, Sendable {
    var part: Part
    var leading: [InlineItem]
    var trailing: [InlineItem]
    /// 隣り合うインラインの子のあいだと、子と文字のあいだの間隔。
    var gap: CGFloat

    /// `child`のインラインの子の並び。インラインの子を持たなければnil。
    /// - Parameter spacing: スペーシング段階ごとの長さ。
    init?(_ child: PartLayout<Part>.Child, spacing: (SpacingScale.Level) -> CGFloat) {
        guard case .part(let part) = child.node, !child.inlineChildren.isEmpty else { return nil }
        self.init(part: part, child: child, spacing: spacing)
    }

    private init(part: Part, child: PartLayout<Part>.Child, spacing: (SpacingScale.Level) -> CGFloat) {
        self.part = part
        func item(_ child: PartLayout<Part>.Child) -> InlineItem? {
            guard case .part(let part) = child.node else { return nil }
            return InlineItem(part: part, child: child, spacing: spacing)
        }
        leading = child.leadingInline.compactMap(item)
        trailing = child.trailingInline.compactMap(item)
        gap = switch child.inlineGap {
        case .none: 0
        case .level(let level): spacing(level)
        case .length(let length): PostLayoutFile.drawnLength(length)
        }
    }

    /// 間隔に挟む空白に付ける、インラインの子のマーカー。テキストの選択、コピー、共有には入れない。
    static var gapMark: String { "gap" }

    /// 「テキストを選択」で、インラインの子として入れた本文のほかの文字に付ける、インラインの子のマーカー（`NSAttributedString.selectingInlineBodyOnly`）。
    static var outsideBodyMark: String { "outsideBody" }

    /// 入れ子の奥まで含めた、インラインの子の部品。
    var parts: [Part] {
        (leading + trailing).flatMap { [$0.part] + $0.parts }
    }

    /// 自分の文字`own`に、インラインの子を先頭と末尾につないだ文字。子の文字は`piece`で作る。
    /// 自分の文字がなくても、子に中身があればつなぐ。どちらもなければnil。
    /// 間隔は、あいだに挟む空白の幅を字送り（`kern`）で間隔の長さに合わせて空ける。行の先頭に来た間隔は、前の行の末尾に残って見えない。
    /// 自分の文字が、描くときに先頭に作った自動翻訳のマークの空き（`RichTextRenderer.marksTranslation`）で始まっていれば、先頭の子はその空きのうしろに置く。
    /// 空きはインラインの最初の子として置いたもので、空きのうしろの間隔は空きが持っている。
    func composed(own: NSAttributedString?, piece: (Part) -> NSAttributedString?) -> NSAttributedString? {
        if let own, own.length > 0, own.attribute(.translationMark, at: 0, effectiveRange: nil) != nil {
            var markRange = NSRange()
            _ = own.attribute(.translationMark, at: 0, longestEffectiveRange: &markRange, in: NSRange(location: 0, length: own.length))
            let rest = own.attributedSubstring(from: NSRange(location: NSMaxRange(markRange), length: own.length - NSMaxRange(markRange)))
            let result = NSMutableAttributedString(attributedString: own.attributedSubstring(from: markRange))
            if let composed = composedWithoutMark(own: rest, piece: piece) {
                result.append(composed)
            }
            return result
        }
        return composedWithoutMark(own: own, piece: piece)
    }

    private func composedWithoutMark(own: NSAttributedString?, piece: (Part) -> NSAttributedString?) -> NSAttributedString? {
        func resolve(_ item: InlineItem) -> NSAttributedString? {
            guard let text = item.composed(own: piece(item.part), piece: piece) else { return nil }
            let marked = NSMutableAttributedString(attributedString: text)
            marked.addAttribute(.inlineChild, value: item.part.rawValue, range: NSRange(location: 0, length: marked.length))
            return marked
        }
        let ownText = own.flatMap { $0.length > 0 ? $0 : nil }
        let leadingTexts = leading.compactMap(resolve)
        let trailingTexts = trailing.compactMap(resolve)
        // 段落の形は段落の先頭の文字で決まるので、子にも自分の文字の段落の属性を付ける。付けないと、先頭に置いた子の段落の形で、本文の段落が描かれる。
        let paragraph = (ownText?.attributes(at: 0, effectiveRange: nil) ?? [:]).filter { [.paragraphStyle, .quoteBars].contains($0.key) }
        let segments = (leadingTexts + [ownText].compactMap { $0 } + trailingTexts).map { segment -> NSAttributedString in
            guard !paragraph.isEmpty, segment !== ownText else { return segment }
            let shaped = NSMutableAttributedString(attributedString: segment)
            shaped.addAttributes(paragraph, range: NSRange(location: 0, length: shaped.length))
            return shaped
        }
        guard !segments.isEmpty else { return nil }
        let result = NSMutableAttributedString()
        for (index, segment) in segments.enumerated() {
            if index > 0, gap > 0, result.length > 0 {
                // 前の文字が画像（カスタム絵文字など）だと、その文字の字送りは効かないので、空白を挟み、空白の幅を間隔の長さに字送りで合わせる。
                // 空白は行を分けられる位置になり、行末に来た空白は描かれない。
                var attributes = result.attributes(at: result.length - 1, effectiveRange: nil).filter { [.font, .paragraphStyle, .quoteBars, .languageIdentifier].contains($0.key) }
                let spaceWidth = (attributes[.font] as? UIFont).map { (" " as NSString).size(withAttributes: [.font: $0]).width } ?? 0
                attributes[.kern] = gap - spaceWidth
                attributes[.inlineChild] = Self.gapMark
                result.append(NSAttributedString(string: " ", attributes: attributes))
            }
            result.append(segment)
        }
        return result
    }
}

extension EmojiLabel {
    /// 文字の中の、`part`のビューを重ねる空き（`inlineOverlay`）の描画フレーム。ラベルの座標系で返す。空きがないか、レイアウト範囲の外ならnil。
    func inlineOverlayFrame(of part: String) -> CGRect? {
        guard !isHidden, let attributedText else { return nil }
        var location: Int?
        attributedText.enumerateAttribute(.inlineOverlay, in: NSRange(location: 0, length: attributedText.length)) { value, range, stop in
            guard value as? String == part else { return }
            location = range.location
            stop.pointee = true
        }
        return location.flatMap(attachmentFrame(at:))
    }

    /// インラインの子のあいだの間隔（`InlineItem.gapMark`の空白）の描画フレーム。ラベルの座標系で、行ごとに返す。プレビューで、インラインの間隔をハイライト表示するのに使う。
    func inlineGapFrames() -> [CGRect] {
        guard !isHidden, let attributedText, attributedText.length > 0 else { return [] }
        var ranges: [NSRange] = []
        attributedText.enumerateAttribute(.inlineChild, in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
            if value as? String == InlineItem<PostLayoutPart>.gapMark { ranges.append(range) }
        }
        guard !ranges.isEmpty else { return [] }
        let layout = textLayout(of: attributedText)
        let contentStorage = layout.contentStorage
        // 文字`range`の、最初の行の区間。
        func firstSegment(_ range: NSRange) -> CGRect? {
            guard let start = contentStorage.location(contentStorage.documentRange.location, offsetBy: range.location),
                  let end = contentStorage.location(start, offsetBy: range.length),
                  let textRange = NSTextRange(location: start, end: end) else { return nil }
            var result: CGRect?
            layout.layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, segment, _, _ in
                result = segment
                return false
            }
            return result
        }
        // 区間の左端は前の文字の右端に来るが、区間の幅と次の文字の区間の位置には字送りが入りきらないので、幅は間隔の長さ（空白の幅と字送り）にする。
        // 次の文字が次の行に回った間隔は、行末に残って描かれないので除く。カスタム絵文字のある行は、ラベルより高く並ぶので、行の上端で見えているかを決める。
        var frames: [CGRect] = []
        for range in ranges where NSMaxRange(range) < attributedText.length {
            guard let gap = firstSegment(range), let next = firstSegment(NSRange(location: NSMaxRange(range), length: 1)),
                  abs(next.minY - gap.minY) < 0.5, gap.minY < bounds.maxY else { continue }
            let attributes = attributedText.attributes(at: range.location, effectiveRange: nil)
            let space = (attributes[.font] as? UIFont).map { (" " as NSString).size(withAttributes: [.font: $0]).width } ?? 0
            let width = space + (attributes[.kern] as? CGFloat ?? 0)
            frames.append(CGRect(x: gap.minX, y: gap.minY, width: width, height: min(gap.height, bounds.maxY - gap.minY)))
        }
        return frames
    }

    /// ラベルの座標`point`にある文字の、インラインの子のパーツ名（`rawValue`）。間隔の空白とインラインの子の外ではnil。
    func inlineChild(at point: CGPoint) -> String? {
        guard !isHidden, let attributedText, let index = characterIndex(at: point),
              let part = attributedText.attribute(.inlineChild, at: index, effectiveRange: nil) as? String, part != InlineItem<PostLayoutPart>.gapMark else { return nil }
        return part
    }
}

extension NSAttributedString {
    /// 本文に、ほかの文字のコンテナのインラインの子にしたことを示すマーカー（`inlineBody`）を付けた文字。
    var markingInlineBody: NSAttributedString {
        let marked = NSMutableAttributedString(attributedString: self)
        marked.addAttribute(.inlineBody, value: true, range: NSRange(location: 0, length: marked.length))
        return marked
    }

    /// インラインの子として入れた本文の範囲。本文の文字の流れに入ったほかのパーツは含まない。本文を入れていなければnil。
    var inlineBodyRange: NSRange? {
        var ranges: [NSRange] = []
        enumerateAttribute(.inlineBody, in: NSRange(location: 0, length: length)) { value, range, _ in
            if value != nil { ranges.append(range) }
        }
        guard let first = ranges.first, let last = ranges.last else { return nil }
        return NSRange(location: first.location, length: NSMaxRange(last) - first.location)
    }

    /// インラインの子として入れた本文のほかを、インラインの子（`inlineChild`）として扱う文字。
    /// 「テキストを選択」で、本文の部分だけを選び、コピーし、読み上げるのに使う（docs/text-container.mdの「インラインの子」）。
    var selectingInlineBodyOnly: NSAttributedString {
        let result = NSMutableAttributedString(attributedString: self)
        enumerateAttribute(.inlineBody, in: NSRange(location: 0, length: length)) { value, range, _ in
            if value == nil {
                result.addAttribute(.inlineChild, value: InlineItem<PostLayoutPart>.outsideBodyMark, range: range)
            } else {
                result.removeAttribute(.inlineChild, range: range)
            }
        }
        return result
    }
}

extension EmojiLabel {
    /// 文字を入れる。本文をインラインの子として含む文字は、本文のラベルと同じくTextKit 2で描く。
    /// 「テキストを選択」で差し替えるテキストビューはTextKit 2でレイアウトし、UILabelの描画とは日本語の折り返し位置が違うことがあるため。
    func setText(containingInlineBody text: NSAttributedString?) {
        drawsWithTextKit = text?.inlineBodyRange != nil
        attributedText = text
    }
}

extension NSAttributedString.Key {
    /// ほかの文字のコンテナのインラインの子にした本文の、本文そのものの文字。本文のインラインの子は含まない。
    static let inlineBody = NSAttributedString.Key("net.mizle.scia.inlineBody")
    /// 文字の中に空きだけを置き、描画側のビューが空きに重ねるインラインの子（投稿のコンテキストのアバター）。値はパーツ名（`rawValue`）。
    static let inlineOverlay = NSAttributedString.Key("net.mizle.scia.inlineOverlay")
    /// 文字のコンテナの文字につないだ、インラインの子の範囲。値はパーツ名（`rawValue`）。テキストの選択、コピー、共有には入れない。
    static let inlineChild = NSAttributedString.Key("net.mizle.scia.inlineChild")
}
