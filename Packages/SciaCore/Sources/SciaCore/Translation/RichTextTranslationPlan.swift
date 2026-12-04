/// Translationフレームワークとの間でやり取りする段落の要素。
public enum TranslationPart: Hashable, Sendable {
    case text(String)
    /// 翻訳せず保持する部分。`id`で訳文中のプレースホルダーと元の要素を対応付ける。返却される文字列の前後には空白が付加されることがある。
    case preserved(String, id: Int)
}

public enum StatusTranslationError: Error, Equatable {
    /// 翻訳用の言語モデルがインストールされていない。
    case notInstalled
    /// 保持すべき要素が訳文から欠落したか、元の段落にない要素が訳文に含まれていた。
    case preservedPartsChanged
}

/// `RichText`を段落ごとの翻訳要素に分解し、訳文から`RichText`へ再構成する。仕様はdocs/auto-translation.mdの「本文の扱い」にある。
struct RichTextTranslationPlan: Sendable {
    /// 翻訳対象の段落ごとの要素配列。
    let paragraphs: [[TranslationPart]]
    /// 訳を併記するハッシュタグ名（`#`を除く）。出現順で重複なし。
    let hashtags: [String]

    private let richText: RichText
    /// `paragraphs`の各要素に対応する`richText`内の段落インデックス。
    private let blockIndices: [Int]
    private let preserved: [Int: RichText.Inline]
    /// Translationフレームワークへ渡した、保持部分の元の文字列。
    private let originalTexts: [Int: String]

    /// 翻訳対象の段落もハッシュタグもなければnil。
    init?(_ richText: RichText) {
        var hashtags: [String] = []
        var paragraphs: [[TranslationPart]] = []
        var blockIndices: [Int] = []
        var preserved: [Int: RichText.Inline] = [:]
        var originalTexts: [Int: String] = [:]
        for (index, block) in richText.blocks.enumerated() where !block.isCode {
            var parts: [TranslationPart] = []
            var blockPreserved: [Int: RichText.Inline] = [:]
            var blockTexts: [Int: String] = [:]
            func preserve(_ text: String, _ inline: RichText.Inline) {
                let id = preserved.count + blockPreserved.count
                blockPreserved[id] = inline
                blockTexts[id] = text
                parts.append(.preserved(text, id: id))
            }
            func appendText(_ text: String) {
                if case .text(let last)? = parts.last {
                    parts[parts.count - 1] = .text(last + text)
                } else {
                    parts.append(.text(text))
                }
            }
            for inline in block.inlines {
                switch inline {
                case .text(let text, let style) where style.contains(.code): preserve(text, inline)
                case .text(let text, _): appendText(text)
                case .link(let text, let destination, let style, _):
                    if case .hashtag(let name, _) = destination, !style.contains(.code), !hashtags.contains(name) { hashtags.append(name) }
                    preserve(text, inline)
                case .emoji(let emoji): preserve(":\(emoji.shortcode):", inline)
                case .lineBreak: appendText("\n")
                }
            }
            let hasWords = parts.contains { part in
                if case .text(let text) = part { text.contains(where: \.isLetter) } else { false }
            }
            guard hasWords else { continue }
            paragraphs.append(parts)
            blockIndices.append(index)
            preserved.merge(blockPreserved) { first, _ in first }
            originalTexts.merge(blockTexts) { first, _ in first }
        }
        guard !paragraphs.isEmpty || !hashtags.isEmpty else { return nil }
        self.paragraphs = paragraphs
        self.hashtags = hashtags
        self.blockIndices = blockIndices
        self.preserved = preserved
        self.originalTexts = originalTexts
        self.richText = richText
    }

    /// 訳文を適用した`RichText`を返す。`translated`は`paragraphs`と同じ順序・要素数である必要がある。保持要素が欠落している場合や、段落に存在しない要素が含まれている場合はエラーを投げる。
    /// `hashtagSuffixes`は、ハッシュタグ名ごとの末尾に併記する文字列。
    func applying(_ translated: [[TranslationPart]], hashtagSuffixes: [String: String] = [:]) throws -> RichText {
        guard translated.count == paragraphs.count else { throw StatusTranslationError.preservedPartsChanged }
        var result = richText
        // Translationフレームワークへ渡さない段落は、すべて原文のまま残る。
        for index in result.blocks.indices where !blockIndices.contains(index) {
            result.blocks[index].inlines = result.blocks[index].inlines.map(Self.markingOriginal)
        }
        for (position, blockIndex) in blockIndices.enumerated() {
            let expected = paragraphs[position].compactMap(Self.preservedID)
            // 訳文側で保持要素が補われて繰り返されることがある（「Bing's」を「Bingの#index」と訳す等）ため、個数の一致までは検証しない。
            guard Set(translated[position].compactMap(Self.preservedID)) == Set(expected) else {
                throw StatusTranslationError.preservedPartsChanged
            }
            result.blocks[blockIndex].inlines = inlines(from: translated[position])
        }
        guard !hashtagSuffixes.isEmpty else { return result }
        for index in result.blocks.indices where !result.blocks[index].isCode {
            result.blocks[index].inlines = Self.appendingSuffixes(hashtagSuffixes, to: result.blocks[index].inlines)
        }
        return result
    }

    /// 併記する訳を、ハッシュタグの後ろに同一リンク先の別インライン要素として追加する。訳は原文ではないため、翻訳先言語のグリフで描画させるためである。
    /// 装飾等で複数インラインに分かれた1つのハッシュタグには、最後のインラインの後ろにだけ追加する。インラインコード内のハッシュタグには追加しない。
    private static func appendingSuffixes(_ suffixes: [String: String], to inlines: [RichText.Inline]) -> [RichText.Inline] {
        inlines.indices.flatMap { index -> [RichText.Inline] in
            guard case .link(_, .hashtag(let name, let url), let style, _) = inlines[index], !style.contains(.code), let suffix = suffixes[name] else { return [inlines[index]] }
            if index + 1 < inlines.count, case .link(_, .hashtag(name, url), _, _) = inlines[index + 1] { return [inlines[index]] }
            return [inlines[index], .link(suffix, .hashtag(name: name, url: url), style.subtracting(.original))]
        }
    }

    private static func markingOriginal(_ inline: RichText.Inline) -> RichText.Inline {
        switch inline {
        case .text(let text, let style): .text(text, style.union(.original))
        case .link(let text, let destination, let style, let copied): .link(text, destination, style.union(.original), copied: copied)
        case .emoji, .lineBreak: inline
        }
    }

    private static func leadingWhitespace(_ text: String) -> Substring {
        text.prefix(while: \.isWhitespace)
    }

    /// 文字列がすべて空白なら、`leadingWhitespace`と二重カウントしないよう空文字にする。
    private static func trailingWhitespace(_ text: String) -> Substring {
        guard text.contains(where: { !$0.isWhitespace }) else { return "" }
        return text[text.index(after: text.lastIndex(where: { !$0.isWhitespace }) ?? text.startIndex)...]
    }

    private static func preservedID(_ part: TranslationPart) -> Int? {
        if case .preserved(_, let id) = part { id } else { nil }
    }

    private func inlines(from parts: [TranslationPart]) -> [RichText.Inline] {
        var builder = InlineBuilder()
        for part in parts {
            switch part {
            case .text(let text):
                builder.append(text: text)
            case .preserved(let text, let id):
                // Translationフレームワークは保持部分の文字列の端に訳文との区切り用空白を付加して返すことがある。要素自体は元のものに戻し、付加された空白だけを取り込む。
                let original = originalTexts[id] ?? ""
                builder.append(text: String(Self.leadingWhitespace(text).dropLast(Self.leadingWhitespace(original).count)))
                if let inline = preserved[id] {
                    builder.append(Self.markingOriginal(inline))
                }
                builder.append(text: String(Self.trailingWhitespace(text).dropFirst(Self.trailingWhitespace(original).count)))
            }
        }
        return builder.inlines
    }
}

/// 訳文テキストと保持要素をインライン要素の配列へ組み立てる。連続する改行は1つの`lineBreak`にまとめる。
private struct InlineBuilder {
    private(set) var inlines: [RichText.Inline] = []
    private var pendsLineBreak = false

    mutating func append(_ inline: RichText.Inline) {
        flushLineBreak()
        inlines.append(inline)
    }

    mutating func append(text: String) {
        var line = ""
        for character in text {
            if character.isNewline {
                appendLine(line)
                line = ""
                pendsLineBreak = true
            } else {
                line.append(character)
            }
        }
        appendLine(line)
    }

    private mutating func appendLine(_ line: String) {
        guard !line.isEmpty else { return }
        flushLineBreak()
        // 保持要素には連結しない。書式が後続の訳文へ引き継がれてしまうため。
        if case .text(let last, [])? = inlines.last {
            inlines[inlines.count - 1] = .text(last + line, [])
        } else {
            inlines.append(.text(line, []))
        }
    }

    private mutating func flushLineBreak() {
        if pendsLineBreak, !inlines.isEmpty {
            inlines.append(.lineBreak)
        }
        pendsLineBreak = false
    }
}
