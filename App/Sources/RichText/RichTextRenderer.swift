import SciaCore
import TextKit2Label
import UIKit

/// RichTextを、UILabelに渡せるNSAttributedStringにする。
/// メインスレッドで作り、タイムラインの本文を先に作るときは、カスタム絵文字の画像をコピーしたもの（`withEmojiSnapshot`）をメインスレッドの外で使う。
struct RichTextRenderer: Sendable {
    private struct LanguageKey: Hashable {
        let glyph: GlyphLanguage
        let text: String?
        let preferred: [String]
    }

    @MainActor private static var resolvedLanguages: [LanguageKey: TextLanguages] = [:]

    @MainActor static func resolvedLanguage(_ glyph: GlyphLanguage, text: String?, preferred: [String]) -> TextLanguages {
        let key = LanguageKey(glyph: glyph, text: text, preferred: preferred)
        if let cached = resolvedLanguages[key] { return cached }
        let result = glyph.languages(textLanguage: text, preferredLanguages: preferred)
        if resolvedLanguages.count >= 128 { resolvedLanguages.removeAll(keepingCapacity: true) }
        resolvedLanguages[key] = result
        return result
    }

    var font: UIFont
    var textColor: UIColor
    var secondaryColor: UIColor
    var linkColor: UIColor
    /// リンクに下線を引く。アクセントカラーが本文の文字と色で見分けられないときに引く。描く場所ごとに渡さず、設定から読む。
    var underlinesLinks: Bool
    var paragraphSpacing: CGFloat
    /// 行と行のあいだに足す余白。
    var lineSpacing: CGFloat
    /// 引用とリストの1段あたりのインデント（pt）。初期化で渡さなければ、設定の「引用とリストのインデント」の割合を`font`の大きさに掛けた長さ。
    var indentPerLevel: CGFloat
    /// 引用の段落の先頭に引く縦線の太さ。0なら引かない。
    var quoteBarWidth: CGFloat
    /// カスタム絵文字の高さの、Unicodeの絵文字をフォントサイズのまま描いたときのグリフの高さ（`EmojiFont.glyphHeight`）に対する割合。
    var emojiScale: CGFloat
    /// Unicodeの絵文字のグリフの高さの、フォントサイズのまま描いたときのグリフの高さに対する割合。カスタム絵文字と同じ割合なら、同じ高さに描く。
    var unicodeEmojiScale: CGFloat
    /// 本文が絵文字だけのときに、絵文字を大きく描く決まり。nilなら絵文字だけでも大きくしない。
    var emojiOnly: EmojiOnlyEnlargement?
    /// カスタム絵文字を描く。描かなければ、画像も読まず、ショートコードの文字も出さない。
    var showsCustomEmojis: Bool
    private(set) var emojiImages: EmojiImageSource
    /// カスタム絵文字の2つの画像のどちらで描くか。描いた文字列を出すラベルが絵文字を動かすなら元の画像、動かさないなら静止画版（docs/animated-custom-emoji.mdの「コマの読み方」）。
    /// 描く場所ごとに渡さず、設定から読む。設定がオンでも絵文字を動かさないラベルに出す文字列だけ、初期化で`animatesEmojis`にfalseを渡す。
    let emojiChoice: EmojiImageChoice
    /// 動かさない絵文字に、動かさないマーカーを付けるか。テキストの設定で描くとき（`init(font:textColor:settings:text:...)`）だけ付ける。
    var marksStillEmojis = false
    /// カスタム絵文字ごとの表示設定（docs/animated-custom-emoji.mdの「絵文字ごとの描き方」）。描く場所ごとに渡さず、設定から読む。
    /// 絵文字ごとの表示設定を効かせない場所（絵文字ピッカーなど）は、レンダラーを使わずに絵文字を描く。
    let emojiDisplays: CustomEmojiDisplays
    /// 文字列に付ける言語。付けないと、漢字とかなのフォントが端末の言語の設定で決まり、英語の設定では日本語も中国語のフォントで描かれる。
    var language: TextLanguages
    /// 訳文の中に残した原文の部分（`RichText.Style.original`）に付ける言語。nilなら`language`を付ける。
    var originalLanguage: TextLanguages?
    /// 先頭に、自動翻訳のマークの空きを足す。訳文か、訳文を待っている原文で使う。決まりはdocs/auto-translation.mdの「見せ方」にある。
    var marksTranslation = false
    /// 自動翻訳のマークの大きさの、フォントサイズに対する倍率。
    var translationMarkScale: CGFloat = 1
    /// 自動翻訳のマークと文字のあいだ。nilなら空白を1つ置く。投稿の本文では、レイアウトのインラインの間隔にする（docs/text-container.mdの「インラインの子」）。
    var translationMarkGap: CGFloat?
    /// Unicodeの絵文字のスタイル。描く場所ごとに渡さず、設定から読む。
    var emojiStyle: EmojiStyle
    /// カスタム絵文字を描く画面の、1ptあたりのピクセル数。読む画像の高さを決めるのに使う。
    /// 文字列は描くビューより先に組むので、ビューのtraitではなく、組むときのtraitから読む。iPhoneの画面は1つなので、どのビューでも同じ値になる。
    var displayScale: CGFloat

    /// - Parameter settings: 描くウィンドウに開いたアカウントの設定。リンクの下線とカスタム絵文字ごとの表示設定を、ここから決める。
    /// 外観の項目（絵文字の字形、カスタム絵文字を動かすか）は、呼び出し側が対応する型から読み取って渡す（docs/appearance.mdの「設定の画面の作り方」）。
    /// 引用のインデントと縦線は、渡さなければ項目の既定の値にする。本文のほかの文字は、本文の値を借りないため。
    @MainActor
    init(
        font: UIFont,
        textColor: UIColor,
        settings: AppSettings,
        secondaryColor: UIColor = .secondaryLabel,
        linkColor: UIColor = .tintColor,
        underlinesLinks: Bool? = nil,
        paragraphSpacing: CGFloat = 0,
        lineSpacing: CGFloat = 0,
        indentPerLevel: CGFloat? = nil,
        quoteBarWidth: CGFloat? = nil,
        emojiScale: CGFloat = 1,
        unicodeEmojiScale: CGFloat = 1,
        emojiOnly: EmojiOnlyEnlargement? = nil,
        showsCustomEmojis: Bool = true,
        emojiImages: EmojiImageStore<UIImage>,
        animatesEmojis: Bool,
        language: TextLanguages,
        emojiStyle: EmojiStyle,
        displayScale: CGFloat = UITraitCollection.current.displayScale
    ) {
        self.font = font
        self.textColor = textColor
        self.secondaryColor = secondaryColor
        self.linkColor = linkColor
        self.underlinesLinks = underlinesLinks ?? settings.accentColor.underlinesLinks
        self.paragraphSpacing = paragraphSpacing
        self.lineSpacing = lineSpacing
        self.indentPerLevel = indentPerLevel ?? font.pointSize * AppearanceCatalog.quoteIndent.defaultValue
        self.quoteBarWidth = quoteBarWidth ?? AppearanceCatalog.quoteBarWidth.defaultValue
        self.emojiScale = emojiScale
        self.unicodeEmojiScale = unicodeEmojiScale
        self.emojiOnly = emojiOnly
        self.showsCustomEmojis = showsCustomEmojis
        self.emojiImages = .store(emojiImages)
        emojiChoice = emojiImages.choice(animates: animatesEmojis)
        emojiDisplays = settings.customEmojiDisplays
        self.language = language
        self.emojiStyle = emojiStyle
        self.displayScale = displayScale
    }

    /// テキストの、設定されたフォントと絵文字（`TextAppearance`）で描く。決まりはdocs/appearance.mdの「テキスト」にある。
    /// - Parameter language: 文字に付ける言語。nilなら、テキストの漢字の字形と`textLanguage`から決める。
    @MainActor
    init(
        font: UIFont,
        textColor: UIColor,
        settings: AppSettings,
        text: TextAppearance,
        paragraphSpacing: CGFloat = 0,
        lineSpacing: CGFloat = 0,
        indentPerLevel: CGFloat? = nil,
        quoteBarWidth: CGFloat? = nil,
        emojiOnly: EmojiOnlyEnlargement? = nil,
        emojiImages: EmojiImageStore<UIImage>,
        language: TextLanguages? = nil,
        textLanguage: String? = nil
    ) {
        let emojis = text.emojis
        let language = language ?? Self.resolvedLanguage(text.glyphLanguage ?? .automatic, text: textLanguage, preferred: Locale.preferredLanguages)
        self.init(
            font: font, textColor: textColor, settings: settings, paragraphSpacing: paragraphSpacing, lineSpacing: lineSpacing, indentPerLevel: indentPerLevel,
            quoteBarWidth: quoteBarWidth, emojiScale: emojis.customScale, unicodeEmojiScale: emojis.unicodeScale, emojiOnly: emojiOnly, showsCustomEmojis: emojis.showsCustom,
            emojiImages: emojiImages, animatesEmojis: emojis.animatesCustom && AnimatedImagePlayback.isAllowed, language: language, emojiStyle: text.emojiStyle ?? .system
        )
        marksStillEmojis = true
    }

    /// カスタム絵文字の画像の求め先。
    enum EmojiImageSource: Sendable {
        /// アプリのストア。メインスレッドで描くときに使う。読み込んでいなければ読み込みを始める。
        case store(EmojiImageStore<UIImage>)
        /// メインスレッドでコピーした画像と、読めなかった画像のURL。メインスレッドの外で描くときに使う。コピーしていないURLは、読み込み中として描く。
        case snapshot(images: [URL: UIImage], failed: Set<URL>)
    }

    /// カスタム絵文字の画像の、描いたときの状態。
    enum EmojiImageState: Equatable {
        /// 画像と、それを描く高さのピクセル数。
        case loaded(UIImage, pixelHeight: Int)
        case loading
        case failed

        /// 同じURLの画像なら、描画結果が同じになるものを等しいとする。ストアはURLごとに一番高く読んだ1枚だけを持つので、ほかの画面が大きいサイズで再読み込みすると画像が替わるが、
        /// 前の画像が描く高さに足りていれば（`EmojiImageStore.upscaleTolerance`まで）、どちらで描いても見え方は変わらない。替わるたびに作り直すと、
        /// すでに絵文字を描けている本文を、見え方の変わらないまま作り直すため。
        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.loaded(let lhs, let height), .loaded(let rhs, _)):
                lhs === rhs || lhs.pixelSize == rhs.pixelSize || (lhs.covers(pixelHeight: height) && rhs.covers(pixelHeight: height))
            case (.loading, .loading), (.failed, .failed): true
            default: false
            }
        }
    }

    /// `urls`の画像を今のストアからコピーし、メインスレッドの外で描けるレンダラーを返す。コピーした状態は`emojiState(of:pixelHeight:)`で比べられる。
    /// ストアはURLごとに画像を1枚だけ持つので、高さごとにはコピーしない。大きく描く絵文字の再読み込みは、メインスレッドで状態を比べるときに始まる。
    @MainActor
    func withEmojiSnapshot(of urls: some Sequence<URL>) -> RichTextRenderer {
        var images: [URL: UIImage] = [:]
        var failed: Set<URL> = []
        // カスタム絵文字を描かないときは、画像を求めない。求めると読み込みが始まる。
        for url in urls where showsCustomEmojis {
            switch emojiState(of: url, pixelHeight: EmojiImageStore<UIImage>.pixelHeight) {
            case .loaded(let image, _): images[url] = image
            case .failed: failed.insert(url)
            case .loading: break
            }
        }
        var renderer = self
        renderer.emojiImages = .snapshot(images: images, failed: failed)
        return renderer
    }

    /// `url`の画像を`pixelHeight`の高さで描くときの状態。ストアから求めるときは、読み込んでいなければ読み込みを始め、
    /// 持っている画像より高く描くなら、その高さで再読み込みを始める（読み終えるまでは持っている画像を返す）。コピーしたものでは高さを見ない。
    /// ストアはメインスレッドで作ったレンダラーだけが持ち、メインスレッドの外ではコピーしたものだけを使う（`withEmojiSnapshot`）。
    nonisolated func emojiState(of url: URL, pixelHeight: Int) -> EmojiImageState {
        switch emojiImages {
        case .store(let store):
            MainActor.assumeIsolated {
                // 先に画像を求める。前に読めなかった画像も、間隔が過ぎていればここで再読み込みが始まる。
                if let image = store.image(for: url, pixelHeight: pixelHeight) { .loaded(image, pixelHeight: pixelHeight) } else if store.hasFailed(url) { .failed } else { .loading }
            }
        case .snapshot(let images, let failed):
            if let image = images[url] { .loaded(image, pixelHeight: pixelHeight) } else if failed.contains(url) { .failed } else { .loading }
        }
    }

    /// 描画スタイルが同じか。カスタム絵文字の画像の求め先は比べない。
    func hasSameStyle(as other: RichTextRenderer) -> Bool {
        font == other.font && textColor == other.textColor && secondaryColor == other.secondaryColor && linkColor == other.linkColor
            && underlinesLinks == other.underlinesLinks && paragraphSpacing == other.paragraphSpacing && lineSpacing == other.lineSpacing
            && indentPerLevel == other.indentPerLevel && quoteBarWidth == other.quoteBarWidth && showsCustomEmojis == other.showsCustomEmojis && emojiScale == other.emojiScale && unicodeEmojiScale == other.unicodeEmojiScale
            && emojiOnly == other.emojiOnly && language == other.language && originalLanguage == other.originalLanguage && emojiStyle == other.emojiStyle && displayScale == other.displayScale
            && marksTranslation == other.marksTranslation && translationMarkScale == other.translationMarkScale && translationMarkGap == other.translationMarkGap && emojiChoice.animates == other.emojiChoice.animates && marksStillEmojis == other.marksStillEmojis && emojiDisplays == other.emojiDisplays
    }

    func render(_ text: RichText) -> NSAttributedString {
        let body = renderBody(text)
        // 絵文字だけの本文には訳す語がなく、訳文にならないので、訳せないと分かるまでの間もマークを出さない。
        guard marksTranslation, text.emojiOnlyCount(isEmoji: { Self.isUnicodeEmoji($0, in: font(for: $1, block: $2)) }) == nil else { return body }
        return Self.reservingTranslationMark(in: body, font: font, scale: translationMarkScale, gap: translationMarkGap)
    }

    /// `text`の先頭に、自動翻訳のマークの空きと空白を足す。空きはフォントサイズに合わせ、カスタム絵文字と同じ高さに置く。マークは、描画側のビューが空きに重ねる。
    /// 待つ間にパルスさせるため、文字の中の画像にしない。文字のない`text`には足さない。
    /// 先頭の文字からは、行の形を決める属性だけを引き継ぐ。リンクや絵文字の属性を引き継ぐと、マークがその一部として扱われる。
    /// 引用の段落の縦線は行の先頭の文字の属性で決まるので、その属性は引き継ぐ。
    /// - Parameter font: 大きさの基準にする文字のフォント。nilなら先頭の文字のフォント。先頭がコードのように別のフォントでも、本文のフォントサイズで置くために渡す。
    /// - Parameter gap: マークと文字のあいだ。nilなら空白を1つ置く。
    static func reservingTranslationMark(in text: NSAttributedString, font: UIFont? = nil, scale: CGFloat = 1, gap: CGFloat? = nil) -> NSAttributedString {
        guard text.length > 0 else { return text }
        let first = text.attributes(at: 0, effectiveRange: nil)
        guard let font = font ?? first[.font] as? UIFont else { return text }
        var attributes = first.filter { [.paragraphStyle, .languageIdentifier, .foregroundColor, .quoteBars].contains($0.key) }
        attributes[.font] = font
        attributes[.translationMark] = true
        let side = EmojiFont.glyphHeight(of: font) * scale
        // カスタム絵文字と同じく、行より広ければ行の幅まで縮めて置く。`NSTextAttachment(image:)`で作ると、`bounds`を入れても大きさが変わらない。
        let attachment = LineFittingAttachment()
        attachment.image = translationMarkPlaceholder
        attachment.bounds = CGRect(x: 0, y: emojiCenterHeight * font.pointSize - side / 2, width: side, height: side)
        let result = NSMutableAttributedString(attachment: attachment)
        if let gap {
            attributes[.kern] = gap
        } else {
            result.append(NSAttributedString(string: " "))
        }
        result.addAttributes(attributes, range: NSRange(location: 0, length: result.length))
        result.append(text)
        return result
    }

    /// インラインの子として置く、自動翻訳のマークの空き。大きさは`font`のフォントサイズに`scale`を掛け、カスタム絵文字と同じ高さに置く。マークは、描画側のビューが空きに重ねる。
    static func translationMarkPiece(font: UIFont, scale: CGFloat) -> NSAttributedString {
        let side = EmojiFont.glyphHeight(of: font) * scale
        let attachment = LineFittingAttachment()
        attachment.image = translationMarkPlaceholder
        attachment.bounds = CGRect(x: 0, y: emojiCenterHeight * font.pointSize - side / 2, width: side, height: side)
        let piece = NSMutableAttributedString(attachment: attachment)
        piece.addAttributes([.font: font, .translationMark: true], range: NSRange(location: 0, length: piece.length))
        return piece
    }

    /// `text`を訳すときに、翻訳のマークを出すか。絵文字だけの本文には訳す語がないので出さない。
    func marksTranslation(of text: RichText) -> Bool {
        text.emojiOnlyCount(isEmoji: { Self.isUnicodeEmoji($0, in: font(for: $1, block: $2)) }) == nil
    }

    /// 自動翻訳のマークの空きに置く、透明な画像。読み込み中のカスタム絵文字の空き（`emojiPlaceholder`）と見分けるため、別の画像にする。
    static let translationMarkPlaceholder = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    private func renderBody(_ text: RichText) -> NSAttributedString {
        if let emojiOnly, let count = text.emojiOnlyCount(isEmoji: { Self.isUnicodeEmoji($0, in: font(for: $1, block: $2)) }) {
            return render(emojiOnlyText: text, count: count, enlargement: emojiOnly)
        }
        let result = NSMutableAttributedString()
        for (index, block) in text.blocks.enumerated() {
            if index > 0 {
                result.append(NSAttributedString(string: "\n"))
            }
            let start = result.length
            if let marker = block.listMarker {
                result.append(NSAttributedString(string: marker, attributes: attributes(style: [], block: block)))
            }
            appendInlines(of: block, to: result, blockStart: start)
            applyParagraphStyle(for: block, to: result, range: NSRange(location: start, length: result.length - start))
        }
        result.applyTextLanguages()
        result.separateFallbackSymbols(in: NSRange(location: 0, length: result.length))
        EmojiFont.restoreTextPresentation(in: result)
        return result
    }

    /// 段落のインラインを並べる。「表示しない」にした絵文字の前が空白か段落の先頭なら、後ろの空白を1つ詰める。前後の空白が2つ並んで残らないようにするため。
    private func appendInlines(of block: RichText.Block, to result: NSMutableAttributedString, blockStart: Int) {
        var dropsLeadingSpace = false
        for inline in block.inlines {
            if case .emoji(let emoji) = inline, showsCustomEmojis, emojiDisplays.display(of: emoji) == .hidden {
                dropsLeadingSpace = dropsLeadingSpace || result.length == blockStart || result.string.last.map(Self.isSpace) == true
                continue
            }
            var rendered = render(inline, block: block)
            if dropsLeadingSpace, rendered.string.first.map(Self.isSpace) == true {
                rendered = rendered.attributedSubstring(from: NSRange(location: 1, length: rendered.length - 1))
                dropsLeadingSpace = false
            } else if rendered.length > 0 {
                dropsLeadingSpace = false
            }
            result.append(rendered)
        }
    }

    private static func isSpace(_ character: Character) -> Bool {
        character == " " || character == "\u{3000}"
    }

    /// 絵文字だけの本文。上限までの数なら、カスタム絵文字と普通の絵文字の割合に同じ倍率を掛けて、普段の釣り合いのまま大きくする。
    /// 先頭のメンションは文字なので、普通の大きさのまま描く。
    /// 大きくしないときも、プレビューで上限の項目を示せるよう、絵文字だけの本文であることを属性に残す。
    private func render(emojiOnlyText text: RichText, count: Int, enlargement: EmojiOnlyEnlargement) -> NSAttributedString {
        var renderer = self
        renderer.emojiOnly = nil
        renderer.marksTranslation = false
        if count <= enlargement.limit {
            renderer.emojiScale *= enlargement.scale
            renderer.unicodeEmojiScale *= enlargement.scale
        }
        let result = NSMutableAttributedString(attributedString: renderer.render(text))
        result.addAttribute(.emojiOnlyBody, value: true, range: NSRange(location: 0, length: result.length))
        return result
    }

    /// 編集履歴の、前のバージョンとの違いを重ねた本文。追加された部分は緑の背景、削除された部分は赤の背景で描く。
    /// 色だけに頼らないよう、削除された部分には取り消し線も引く。
    /// 背景と取り消し線は絵文字の画像の下に描かれ、背景まで塗った不透明な絵文字では隠れるため、追加または削除された絵文字は、画像そのものの描画方法を変える。
    /// 文字を変えずに段落を分けた編集は、ほかに見分ける手がかりがないため、分けた位置に足した改行の記号を置く。
    func render(_ diff: RichTextDiff) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, diffBlock) in diff.blocks.enumerated() {
            let block = RichText.Block(
                inlines: [],
                quoteLevel: diffBlock.quoteLevel,
                isCode: diffBlock.isCode,
                listMarker: diffBlock.listMarker,
                listLevel: diffBlock.listLevel
            )
            if index > 0 {
                if diffBlock.breakChange == .inserted, diffBlock.pieces.first?.change != .inserted {
                    var attributes = attributes(style: [], block: block)
                    attributes.merge(Self.attributes(for: .inserted)) { $1 }
                    result.append(NSAttributedString(string: "↵", attributes: attributes))
                }
                result.append(NSAttributedString(string: "\n"))
            }
            let start = result.length
            if let marker = block.listMarker {
                result.append(NSAttributedString(string: marker, attributes: attributes(style: [], block: block)))
            }
            for piece in diffBlock.pieces {
                let rendered = NSMutableAttributedString(attributedString: render(piece.inline, block: block))
                rendered.addAttributes(Self.attributes(for: piece.change), range: NSRange(location: 0, length: rendered.length))
                if case .emoji = piece.inline, piece.change != .unchanged {
                    Self.markChangedEmoji(in: rendered, change: piece.change)
                }
                result.append(rendered)
            }
            applyParagraphStyle(for: block, to: result, range: NSRange(location: start, length: result.length - start))
        }
        result.applyTextLanguages()
        result.separateFallbackSymbols(in: NSRange(location: 0, length: result.length))
        EmojiFont.restoreTextPresentation(in: result)
        return result
    }

    /// 追加された部分の背景色。
    private static let insertedTint = UIColor.systemGreen.withAlphaComponent(0.25)

    /// 差分の変更種別ごとに、文字に適用する属性。
    static func attributes(for change: DiffChange) -> [NSAttributedString.Key: Any] {
        switch change {
        case .unchanged:
            [:]
        case .inserted:
            [.backgroundColor: insertedTint]
        case .removed:
            [
                .backgroundColor: UIColor.systemRed.withAlphaComponent(0.2),
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            ]
        }
    }

    /// 追加・削除された絵文字の画像について、変更種別に合わせて描画方法を変える。
    /// 削除された絵文字は薄く描いて、下の赤い背景と取り消し線を透かし、動かさない。現在のバージョンにない絵文字なので、動かす意味がないため。
    /// 追加された絵文字は、背景と同じ緑を画像に重ねる。動かすときは、アニメーションレイヤーの上にも同じ緑を重ねる（`emojiTint`）。
    private static func markChangedEmoji(in string: NSMutableAttributedString, change: DiffChange) {
        let whole = NSRange(location: 0, length: string.length)
        switch change {
        case .removed: string.removeAttribute(.customEmoji, range: whole)
        case .inserted: string.addAttribute(.emojiTint, value: insertedTint, range: whole)
        case .unchanged: break
        }
        string.enumerateAttribute(.attachment, in: whole) { value, _, _ in
            guard let attachment = value as? NSTextAttachment, let image = attachment.image, image !== emojiPlaceholder else { return }
            attachment.image = UIGraphicsImageRenderer(size: image.size, format: UIGraphicsImageRendererFormat(for: UITraitCollection(displayScale: image.scale))).image { context in
                let rect = CGRect(origin: .zero, size: image.size)
                switch change {
                case .removed:
                    image.draw(in: rect, blendMode: .normal, alpha: 0.35)
                case .inserted:
                    image.draw(in: rect)
                    insertedTint.setFill()
                    context.fill(rect, blendMode: .sourceAtop)
                case .unchanged:
                    image.draw(in: rect)
                }
            }
        }
    }

    /// 差分を読み上げる文。色と線は読み上げられないため、足した部分と消した部分を言葉で示す。
    static func accessibilityText(of diff: RichTextDiff) -> String {
        var parts: [String] = []
        var run: (change: DiffChange, text: String)?
        func close() {
            guard let run, !run.text.isEmpty else { return }
            switch run.change {
            case .unchanged: parts.append(run.text)
            case .inserted: parts.append(EditHistoryTexts.insertedAccessibilityText(run.text))
            case .removed: parts.append(EditHistoryTexts.removedAccessibilityText(run.text))
            }
        }
        for (index, block) in diff.blocks.enumerated() {
            if index > 0 {
                // 文字を変えずに段落を分けた位置は、画面の改行の記号と同じく、言葉で示す。
                if block.breakChange == .inserted, block.pieces.first?.change != .inserted {
                    close()
                    run = nil
                    parts.append(EditHistoryTexts.insertedParagraphBreak)
                } else {
                    run?.text += "\n"
                }
            }
            for piece in block.pieces {
                let text = switch piece.inline {
                case .text(let string, _), .link(let string, _, _, _): string
                case .emoji(let emoji): ":\(emoji.shortcode):"
                case .lineBreak: "\n"
                }
                if run?.change == piece.change {
                    run?.text += text
                } else {
                    close()
                    run = (piece.change, text)
                }
            }
        }
        close()
        return parts.joinedAsTextList
    }

    /// 本文中のすべてのカスタム絵文字の、表示に使うURL。
    func emojiURLs(in text: RichText) -> Set<URL> {
        Set(text.blocks.flatMap(\.inlines).compactMap { inline in
            if case .emoji(let emoji) = inline { imageURL(of: emoji) } else { nil }
        })
    }

    /// 「表示しない」にした絵文字か。リアクションは、この絵文字のものをボタンごと出さない（docs/animated-custom-emoji.mdの「絵文字ごとの描き方」）。
    /// 画像のURLのないリアクションも、ショートコードとサーバーで見分ける。
    func hidesReaction(shortcode: String, domain: String?) -> Bool {
        emojiDisplays.display(shortcode: shortcode, domain: domain) == .hidden
    }

    /// `emoji`を描くのに読む画像のURL。画像を描かない絵文字はnil。
    func imageURL(of emoji: CustomEmoji) -> URL? {
        switch emojiDisplays.display(of: emoji) {
        case .plays, .playsSlowly: emojiChoice.url(of: emoji)
        case .still: emoji.staticUrl
        case .shortcode, .hidden: nil
        }
    }

    private func render(_ inline: RichText.Inline, block: RichText.Block) -> NSAttributedString {
        switch inline {
        case .text(let text, let style):
            return NSAttributedString(string: Self.lineSeparated(text), attributes: attributes(style: style, block: block))
        case .link(let text, let destination, let style, let copied):
            var attributes = attributes(style: style, block: block)
            attributes[.foregroundColor] = linkColor
            if underlinesLinks {
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            attributes[.linkDestination] = destination
            attributes[.copiedLinkText] = copied
            return NSAttributedString(string: Self.lineSeparated(text), attributes: attributes)
        case .emoji(let emoji):
            return showsCustomEmojis ? render(emoji, block: block) : NSAttributedString()
        case .lineBreak:
            // 段落を分けると段落間隔が入るため、段落の中の改行は行区切り文字にする。
            return NSAttributedString(string: "\u{2028}", attributes: attributes(style: [], block: block))
        }
    }

    private func render(_ emoji: CustomEmoji, block: RichText.Block) -> NSAttributedString {
        let display = emojiDisplays.display(of: emoji)
        guard let url = imageURL(of: emoji) else {
            return display == .hidden ? NSAttributedString() : NSAttributedString(string: ":\(emoji.shortcode):", attributes: attributes(style: [], block: block))
        }
        let font = font(for: [], block: block)
        // 割合が同じなら、Unicodeの絵文字と同じ高さに描く。
        let height = EmojiFont.glyphHeight(of: font) * emojiScale
        // 先に画像を求める。前に読めなかった画像も、間隔が過ぎていればここで再読み込みが始まる。読めるまでは文字で描く。
        // 絵文字だけの本文のように大きく描くときは、その高さで再読み込みさせ、読み終えるまでは持っている画像を拡大して描く。
        let state = emojiState(of: url, pixelHeight: Self.pixelHeight(of: height, scale: displayScale))
        if state == .failed {
            return NSAttributedString(string: ":\(emoji.shortcode):", attributes: attributes(style: [], block: block))
        }
        let image: UIImage? = if case .loaded(let image, _) = state { image } else { nil }
        // 絵文字の中心を、和文の字面（em枠）の中心に揃える。文字と大きさが違っても、文字が絵文字の横の真ん中に来るようにするため。
        // 欧文の大文字の中心とも0.03emほどしか違わない。等倍の絵文字は、下端がほぼ文字の下端（descender）に来る。
        let y = Self.emojiCenterHeight * font.pointSize - height / 2
        let attachment = LineFittingAttachment()
        if let image, image.size.height > 0 {
            attachment.image = image
            attachment.bounds = CGRect(x: 0, y: y, width: height * image.size.width / image.size.height, height: height)
        } else {
            // 読み込み中は同じ高さの空白で場所を取っておく。
            attachment.image = Self.emojiPlaceholder
            attachment.bounds = CGRect(x: 0, y: y, width: height, height: height)
        }
        let string = NSMutableAttributedString(attachment: attachment)
        string.addAttributes(attributes(style: [], block: block), range: NSRange(location: 0, length: string.length))
        // アニメーションする絵文字を、描画側のラベルが動かせるよう、どの絵文字かを残す。
        string.addAttribute(.customEmoji, value: emoji, range: NSRange(location: 0, length: string.length))
        // アニメーションするラベルが、絵文字ごとに選んだ速さで動かし、動かさない絵文字にはレイヤーを重ねないよう、速さを残す。0なら動かさない。
        if let rate = display.playbackRate {
            if rate != 1 { string.addAttribute(.emojiPlaybackRate, value: rate, range: NSRange(location: 0, length: string.length)) }
        } else {
            string.addAttribute(.emojiPlaybackRate, value: 0.0, range: NSRange(location: 0, length: string.length))
        }
        // 1つのラベルに、動かすテキストと動かさないテキストが並ぶことがある（投稿のコンテキスト、引用の作者の行、通知の行など）。ラベルのストアは
        // どれかが動かせば渡すので、このテキストで動かさない絵文字には、動かさないマーカーを付ける。
        if marksStillEmojis, !emojiChoice.animates {
            string.addAttribute(.emojiPlaybackRate, value: 0.0, range: NSRange(location: 0, length: string.length))
        }
        return string
    }

    /// コードブロックなどの文字に含まれる改行を、段落を分けない行区切り文字にする。
    private static func lineSeparated(_ text: String) -> String {
        text.replacingOccurrences(of: "\n", with: "\u{2028}")
    }

    /// カスタム絵文字の中心の、ベースラインからの高さ（フォントサイズに対する割合）。em枠の中心。
    static let emojiCenterHeight = (GlyphMetrics.emBoxAscent - GlyphMetrics.emBoxDescent) / 2

    /// 読み込み中のカスタム絵文字の場所を空けておく、透明な画像。ラベルが、画像が届いて入れ替わったことを見分けるのにも使う。
    static let emojiPlaceholder = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    private func attributes(style: RichText.Style, block: RichText.Block) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(for: style, block: block),
            .foregroundColor: block.quoteLevel > 0 ? secondaryColor : textColor,
            .textLanguages: TextLanguagesValue(language(for: style)),
        ]
        if style.contains(.strikethrough) {
            attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        if style.contains(.underline) {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attributes
    }

    /// 文字列から言語を外し、ウィンドウに付けた言語で描かせる。twemojiのフォントに続けた、言語ごとの代替フォントのリストも外す。
    static func removeLanguage(from string: NSMutableAttributedString) {
        let range = NSRange(location: 0, length: string.length)
        string.removeAttribute(.languageIdentifier, range: range)
        string.enumerateAttribute(.font, in: range) { value, range, _ in
            guard let font = value as? UIFont else { return }
            let plain = EmojiFont.removingLanguage(from: font)
            if plain !== font { string.addAttribute(.font, value: plain, range: range) }
        }
    }

    private func language(for style: RichText.Style) -> TextLanguages {
        style.contains(.original) ? originalLanguage ?? language : language
    }

    private func font(for style: RichText.Style, block: RichText.Block) -> UIFont {
        EmojiFont.font(textFont(for: style, block: block), style: emojiStyle, language: language(for: style).cjk)
    }

    private func textFont(for style: RichText.Style, block: RichText.Block) -> UIFont {
        if block.isCode || style.contains(.code) {
            // コードも本文の太さで描き、太字の部分は本文の太さの2つ後ろにする（docs/appearance.mdの「文字の太さ」）。
            let weight = style.contains(.bold) ? TextWeight(font: font).emphasized : TextWeight(font: font)
            return UIFontMetrics.default.scaledFont(for: .monospacedSystemFont(ofSize: font.pointSize, weight: weight.fontWeight))
        }
        var descriptor = font.fontDescriptor
        if style.contains(.italic), let italic = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) {
            descriptor = italic
        }
        // 太字の部分は、9段階のウェイトの並びで本文の太さの2つ後ろの太さで描く（docs/appearance.mdの「文字の太さ」）。`traitBold`では、Regular以外の本文で太くならないため。
        if style.contains(.bold) {
            descriptor = descriptor.withWeight(TextWeight(font: font).emphasized)
        }
        guard descriptor != font.fontDescriptor else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    /// 段落の絵文字の大きさを変えてから、段落スタイルを付ける。行の高さは、大きさを変えた絵文字から決める。
    private func applyParagraphStyle(for block: RichText.Block, to result: NSMutableAttributedString, range: NSRange) {
        scaleUnicodeEmojis(in: result, range: range)
        var range = range
        // 文字列の最初の文字が、下げて描く絵文字だと、ラベルはその絵文字のずらした位置を最初のベースラインとして報告し、
        // 1行目の上端も絵文字のずらす前の位置から決めるため、本文が上の要素に重なり、絵文字の上が欠ける。
        // 2文字目より後ろや、2行目より後ろの行の先頭ではずれないため、最初の文字だけ、ずらさない幅のない文字を前に置く。
        if range.location == 0, range.length > 0, result.attribute(.scaledUnicodeEmoji, at: 0, effectiveRange: nil) != nil {
            var attributes = attributes(style: [], block: block)
            attributes[.leadingEmojiGuard] = true
            result.insert(NSAttributedString(string: Self.leadingEmojiGuard, attributes: attributes), at: 0)
            range.length += 1
        }
        applyLineHeights(for: block, to: result, range: range)
        if block.quoteLevel > 0, quoteBarWidth > 0 {
            result.addAttribute(.quoteBars, value: QuoteBars(level: block.quoteLevel, indentPerLevel: indentPerLevel, width: quoteBarWidth), range: range)
        }
    }

    /// 段落スタイルを付ける。行の高さは段落のどの行にも同じものが付くため、段落の中の改行（U+2028）で区切った行の高さが違えば、
    /// 改行を段落の区切りにして、行ごとに高さを付ける。区切らないと、絵文字のある行に合わせた高さが、絵文字のない行にも付いて行間が開く。
    /// 区切った行は、段落の間隔を最後の行にだけ付け、2行目からのインデントを折り返した行と揃えて、同じ段落の行と同じに並べる。
    /// 改行で区切らずに折り返した行は、同じ段落なので、UILabelで描くラベルでは絵文字のある行に合わせた高さのまま並ぶ。
    /// TextKit 2で描くラベルは、この高さを外して行ごとに高さを決める（`TextKitLabelLayout.lineHeightsFromContent(_:style:)`）。
    private func applyLineHeights(for block: RichText.Block, to result: NSMutableAttributedString, range: NSRange) {
        let lines = Self.lineRanges(in: result.string as NSString, range: range)
        let extents = lines.map { Self.emojiExtent(in: result, range: $0) }
        let heights = Set(extents.map { lineHeight(emojiExtent: $0) })
        guard lines.count > 1, heights.count > 1 else {
            result.addAttribute(.paragraphStyle, value: paragraphStyle(for: block, emojiExtent: Self.emojiExtent(in: result, range: range)), range: range)
            return
        }
        // 分けた行は、それぞれの最初の文字で書く向きを決め直すため、分ける前の段落の向きを引き継ぐ。
        // 引き継がないと、左から右の段落の途中にアラビア語の行があると、その行から右から左になり、引用の縦線とインデントが反対の側に移る。
        let direction = Self.baseWritingDirection(of: result.attributedSubstring(from: range))
        for (index, line) in lines.enumerated() {
            let isLast = index == lines.count - 1
            let style = paragraphStyle(for: block, emojiExtent: extents[index], isFirstLine: index == 0, isLastLine: isLast, direction: direction)
            // 区切りの文字は、その前の行の段落に入る。
            let styled = NSRange(location: line.location, length: line.length + (isLast ? 0 : 1))
            if !isLast {
                result.replaceCharacters(in: NSRange(location: NSMaxRange(line), length: 1), with: "\n")
            }
            result.addAttribute(.paragraphStyle, value: style, range: styled)
        }
    }

    /// 段落の中の改行（U+2028）で区切った行の範囲。区切りの文字は含めない。
    /// 末尾の空の行（コードブロックの最後の改行など）は、前の行に区切りの文字ごと含める。
    /// 空の行を最後の段落にすると、長さのない範囲には段落スタイルを付けられず、段落の間隔が消えるため。
    private static func lineRanges(in text: NSString, range: NSRange) -> [NSRange] {
        var lines: [NSRange] = []
        var start = range.location
        for location in range.location..<NSMaxRange(range) where text.character(at: location) == 0x2028 {
            lines.append(NSRange(location: start, length: location - start))
            start = location + 1
        }
        lines.append(NSRange(location: start, length: NSMaxRange(range) - start))
        while lines.count > 1, lines[lines.count - 1].length == 0 {
            lines.removeLast()
        }
        let last = lines[lines.count - 1]
        lines[lines.count - 1].length = NSMaxRange(range) - last.location
        return lines
    }

    /// 文字列を1つの段落として並べたときの、書く向き。TextKit 2が段落の最初の文字から決めるものと同じ。
    private static func baseWritingDirection(of text: NSAttributedString) -> NSWritingDirection {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        contentStorage.attributedString = text
        return layoutManager.baseWritingDirection(at: layoutManager.documentRange.location) == .rightToLeft ? .rightToLeft : .leftToRight
    }

    /// 下げて描く絵文字の前に置く、幅のない文字。コピーするときは取り除く。
    static let leadingEmojiGuard = "\u{200B}"

    /// Unicodeの絵文字を、グリフの高さが`unicodeEmojiScale`の割合になる大きさにし、カスタム絵文字と同じく、中心を字面の中心に揃える。
    /// フォントサイズを割合どおりに変えるだけだと、Appleの絵文字は小さい文字ほど大きめに描くため、1.0から1.1に上げても大きくならず、
    /// 大きくしたときにカスタム絵文字より小さくなる。
    /// 大きさを変えたことを示す属性には、変える前のフォントを入れる。絵文字だけの段落でも、余白を文字のフォントから測るため。
    private func scaleUnicodeEmojis(in string: NSMutableAttributedString, range: NSRange) {
        Self.scaleUnicodeEmojis(in: string, range: range, scale: unicodeEmojiScale)
    }

    /// `RichTextRenderer`で描かない文字列の、Unicodeの絵文字を`scale`の割合の大きさにする。描画方法は`scaleUnicodeEmojis(in:range:)`と同じ。
    /// `RichText`で描かない文字（リンクカード、フィルターの名前など）に、テキストの漢字の字形と絵文字の字形を当てる。
    /// 絵文字の倍率を当てる前に呼ぶ。倍率は、当てたフォントのサイズを変えるため。
    @MainActor
    static func apply(_ text: TextAppearance, to string: NSMutableAttributedString) {
        let range = NSRange(location: 0, length: string.length)
        let languages = text.glyphLanguage == nil ? nil : TimelineViewController.textLanguages(text)
        if let style = text.emojiStyle {
            string.enumerateAttribute(.font, in: range) { value, range, _ in
                guard let font = value as? UIFont else { return }
                string.addAttribute(.font, value: EmojiFont.font(font, style: style, language: languages?.cjk), range: range)
            }
        }
        languages?.apply(to: string)
    }

    static func scaleUnicodeEmojis(in string: NSMutableAttributedString, range: NSRange, scale unicodeEmojiScale: CGFloat) {
        guard unicodeEmojiScale != 1 else { return }
        let text = string.string as NSString
        var location = range.location
        while location < NSMaxRange(range) {
            let cluster = text.rangeOfComposedCharacterSequence(at: location)
            location = NSMaxRange(cluster)
            guard let font = string.attribute(.font, at: cluster.location, effectiveRange: nil) as? UIFont,
                  Self.isUnicodeEmoji(text.substring(with: cluster), in: font)
            else { continue }
            let emojiFont = font.withSize(EmojiFont.pointSize(of: font, drawingGlyphsOfHeight: EmojiFont.glyphHeight(of: font) * unicodeEmojiScale))
            string.addAttributes([
                .font: emojiFont,
                // フォントの字面ではなく描画グリフの中心を揃える。絵文字フォントは、グリフの上に余白を持つため。
                .baselineOffset: Self.emojiCenterHeight * font.pointSize - EmojiFont.glyphBounds(of: emojiFont).midY,
                .scaledUnicodeEmoji: font,
                // TextKit 2で描くラベルでは、文字のフォントのプレースホルダーに置き換えて重ねて描き、行をグリフのフレームの高さにする。
                .overlaidGlyphs: font,
            ], range: cluster)
        }
    }

    /// 書記素クラスタが、絵文字グリフとして描かれるか。テキスト表現の指定（U+FE0E）の付いた文字と、キーキャップにならない数字や「#」「*」は除く。
    /// 「❤」や「☺」のように、既定では文字で描く指定の文字も、`font`のフォントが持っていなければ、絵文字フォントで描かれるので絵文字とみなす。
    /// 「©」のように`font`のフォントが持つ文字は、文字のまま描かれるので除く。
    static func isUnicodeEmoji(_ cluster: String, in font: UIFont) -> Bool {
        let scalars = cluster.unicodeScalars
        guard let first = scalars.first, first.properties.isEmoji, !scalars.contains("\u{FE0E}") else { return false }
        if "0123456789#*".unicodeScalars.contains(first) { return scalars.contains("\u{20E3}") }
        if first.properties.isEmojiPresentation || scalars.count > 1 { return true }
        let characters = Array(String(first).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        return !CTFontGetGlyphsForCharacters(font as CTFont, characters, &glyphs, characters.count)
    }

    /// 範囲の中の絵文字（カスタム絵文字の画像と、大きさを変えたUnicodeの絵文字）が、ベースラインから上と下へ伸びる長さ。絵文字がなければ0。
    /// - Parameter width: 並べる幅。渡せば、行より広いカスタム絵文字は縮めて置く大きさ（`LineFittingAttachment`）で測る。nilなら縮める前の大きさで測る。
    static func emojiExtent(in text: NSAttributedString, range: NSRange, width: CGFloat? = nil) -> (above: CGFloat, below: CGFloat) {
        var above: CGFloat = 0
        var below: CGFloat = 0
        text.enumerateAttribute(.attachment, in: range) { value, attachmentRange, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let bounds = placedBounds(of: attachment, at: attachmentRange.location, in: text, width: width)
            above = max(above, bounds.maxY)
            below = max(below, -bounds.minY)
        }
        // フォントサイズが違う絵文字が隣り合っても1つずつ測るよう、どの属性が変わってもランを分ける。
        text.enumerateAttributes(in: range) { attributes, run, _ in
            guard attributes[.scaledUnicodeEmoji] != nil, let font = attributes[.font] as? UIFont else { return }
            let offset = attributes[.baselineOffset] as? CGFloat ?? 0
            // フォントのascenderとdescenderではなく、描画グリフのバウンディングボックスで測る。フォントはグリフの上に余白を持つため。
            // キャッシュする量が絵文字の種類で収まるよう、ランごとではなく絵文字1つずつ測る。
            let string = text.string as NSString
            var location = run.location
            while location < NSMaxRange(run) {
                let cluster = string.rangeOfComposedCharacterSequence(at: location)
                location = NSMaxRange(cluster)
                let glyph = EmojiFont.glyphBounds(of: string.substring(with: cluster), in: font)
                above = max(above, glyph.maxY + offset)
                below = max(below, -(glyph.minY + offset))
            }
        }
        return (above, below)
    }

    /// `attachment`を幅`width`に並べたときに置く大きさ。行の幅で縮める添付でないか、幅がnilなら`bounds`。
    private static func placedBounds(of attachment: NSTextAttachment, at location: Int, in text: NSAttributedString, width: CGFloat?) -> CGRect {
        guard let width, let fitting = attachment as? LineFittingAttachment else { return attachment.bounds }
        return fitting.placedBounds(lineWidth: width, paragraphStyle: text.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)
    }

    /// 範囲の文字のフォント。大きさを変えたUnicodeの絵文字は、大きさを変える前のフォントにする。`fromEnd`なら最後の文字のフォント。
    static func textFont(in text: NSAttributedString, range: NSRange, fromEnd: Bool = false) -> UIFont? {
        guard range.length > 0 else { return nil }
        let attributes = text.attributes(at: fromEnd ? NSMaxRange(range) - 1 : range.location, effectiveRange: nil)
        return attributes[.scaledUnicodeEmoji] as? UIFont ?? attributes[.font] as? UIFont
    }

    /// - Parameter isFirstLine: 段落の中の改行で区切った行を段落に分けたときの、最初の行か。2行目からは、折り返した行と同じくインデントする。
    /// - Parameter isLastLine: 同じく、最後の行か。段落の間隔は最後の行にだけ付ける。
    /// - Parameter direction: 同じく、分ける前の段落の書く向き。
    private func paragraphStyle(
        for block: RichText.Block,
        emojiExtent: (above: CGFloat, below: CGFloat) = (0, 0),
        isFirstLine: Bool = true,
        isLastLine: Bool = true,
        direction: NSWritingDirection = .natural
    ) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = direction
        style.paragraphSpacing = isLastLine ? paragraphSpacing : 0
        style.lineSpacing = lineSpacing
        if let height = lineHeight(emojiExtent: emojiExtent) {
            style.minimumLineHeight = height
        }
        let indent = CGFloat(block.quoteLevel + max(0, block.listLevel - 1)) * indentPerLevel
        style.headIndent = indent
        if let marker = block.listMarker {
            // 折り返した行を、記号のあとの本文の位置に揃える。
            style.headIndent = indent + (marker as NSString).size(withAttributes: [.font: font]).width
        }
        style.firstLineHeadIndent = isFirstLine ? indent : style.headIndent
        return style
    }

    /// 絵文字が文字の行より上へ伸びる行の高さ。絵文字の上端から文字の下端（descent）まで。伸びなければnil。
    /// 指定しないと、UILabelが見積もる高さより描く行が高くなり、ラベルが文字を縦の中央に寄せて、1行目が上の部品に重なる。
    /// ラベルは、この高さから文字のdescentを引いた位置にベースラインを置き、絵文字が文字のdescentより下へ伸びる分は、行の下に自分で足す。
    /// 下へ伸びる分までこの高さに含めると、その分が行の上に空く。
    private func lineHeight(emojiExtent: (above: CGFloat, below: CGFloat)) -> CGFloat? {
        Self.lineHeight(font: font, emojiExtent: emojiExtent)
    }

    private static func lineHeight(font: UIFont, emojiExtent: (above: CGFloat, below: CGFloat)) -> CGFloat? {
        let height = max(font.ascender, emojiExtent.above) - font.descender
        return height > font.lineHeight + 0.5 ? ceil(height) : nil
    }
}

extension NSAttributedString.Key {
    /// リンクの行き先（`RichText.LinkDestination`）。`.link`はUILabelが特別に扱い、再利用したラベルで前の内容の色のまま次の本文を描くことがあるため、
    /// UILabelが関知しない独自の名前で持つ。選択されたリンクは`LinkLabel`がこの属性から読む。
    static let linkDestination = NSAttributedString.Key("net.mizle.scia.linkDestination")
    /// 自動翻訳のマークの空きと、その後ろの空白（`RichTextRenderer.reservingTranslationMark`）。コピーや読み上げに渡す文字から除くのに使う。
    static let translationMark = NSAttributedString.Key("net.mizle.scia.translationMark")
    /// 画像を埋め込んだカスタム絵文字（`CustomEmoji`）。`LinkLabel`が、アニメーションする絵文字を動かすのに読む。
    static let customEmoji = NSAttributedString.Key("net.mizle.scia.customEmoji")
    /// カスタム絵文字のフレームを送る速さの、元の速さに対する割合（`Double`）。付いていなければ元の速さ、0なら動かさない。
    static let emojiPlaybackRate = NSAttributedString.Key("net.mizle.scia.emojiPlaybackRate")
    /// カスタム絵文字を動かすときに、アニメーションレイヤーの上に重ねる色（`UIColor`）。編集履歴で足した絵文字を示すのに使う。
    static let emojiTint = NSAttributedString.Key("net.mizle.scia.emojiTint")
    /// 表示する文字と違う文字をコピーに渡すリンクの、その文字（`RichText.CopiedLinkText`）。サーバーが縮めて見せるURLを、「テキストを選択」で元の文字に戻して出すのに使う。
    static let copiedLinkText = NSAttributedString.Key("net.mizle.scia.copiedLinkText")
    /// 下げて描く絵文字の前に置いた、幅のない文字（`RichTextRenderer.leadingEmojiGuard`）。
    static let leadingEmojiGuard = NSAttributedString.Key("net.mizle.scia.leadingEmojiGuard")
    /// 大きさを変えたUnicodeの絵文字の、大きさを変える前のフォント（`UIFont`）。行の高さと、本文の上下の余白を測るときに、文字のフォントと見分けるのに使う。
    static let scaledUnicodeEmoji = NSAttributedString.Key("net.mizle.scia.scaledUnicodeEmoji")
    /// 絵文字だけの本文（`RichText.emojiOnlyCount`）。プレビューで、絵文字だけの本文の項目を示すのに使う。
    static let emojiOnlyBody = NSAttributedString.Key("net.mizle.scia.emojiOnlyBody")
}

extension RichTextRenderer {
    /// `points`の高さで描く絵文字に要る、画像の高さのピクセル数。
    static func pixelHeight(of points: CGFloat, scale: CGFloat) -> Int {
        Int((points * scale).rounded(.up))
    }
}

/// 絵文字だけの本文の絵文字を大きく描く決まり。
struct EmojiOnlyEnlargement: Equatable, Sendable {
    /// 本文の絵文字の割合に掛ける倍率。
    var scale: CGFloat
    /// 大きくする絵文字の数の上限。
    var limit: Int
}

extension NSAttributedString {
    /// 自動翻訳のマークの空きがあるか。
    var hasTranslationMark: Bool {
        translationMarkLocation != nil
    }

    /// 自動翻訳のマークの空きの位置。
    var translationMarkLocation: Int? {
        var location: Int?
        enumerateAttribute(.translationMark, in: NSRange(location: 0, length: length)) { value, range, stop in
            guard value != nil else { return }
            location = range.location
            stop.pointee = true
        }
        return location
    }

    /// 自動翻訳のマークの空きと、インラインの子を除いた文字列。
    var withoutTranslationMark: NSAttributedString {
        let result = NSMutableAttributedString(attributedString: self)
        var removed: [NSRange] = []
        enumerateAttributes(in: NSRange(location: 0, length: length)) { attributes, range, _ in
            if attributes[.translationMark] != nil || attributes[.inlineChild] != nil { removed.append(range) }
        }
        // 空きのうしろの空白（`reservingTranslationMark`）にも、空きと同じ属性を付けてあるので、一緒に除く。
        for range in removed.reversed() {
            result.deleteCharacters(in: range)
        }
        return result
    }

    /// 自動翻訳のマークの空きと、インラインの子を除いた文字。読み上げに渡す。
    var stringWithoutTranslationMark: String {
        withoutTranslationMark.string
    }
}

private extension UIImage {
    /// 画素の幅と高さ。
    var pixelSize: CGSize {
        CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// `pixelHeight`の高さで描くのに、拡大しすぎずに描けるか。`EmojiImageStore`が再読み込みせずに拡大して描く割合と同じにする。
    func covers(pixelHeight: Int) -> Bool {
        Double(size.height * scale) * EmojiImageStore<UIImage>.upscaleTolerance >= Double(pixelHeight)
    }
}
