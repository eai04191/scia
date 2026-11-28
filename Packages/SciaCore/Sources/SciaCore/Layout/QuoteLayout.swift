/// 引用のカードとXの投稿のカードのレイアウトに置ける部品。決まりはdocs/quote-layout.mdの「部品」にある。`rawValue`はファイルに書くので、一度使った値は変えない。
public enum QuoteLayoutPart: String, LayoutPart {
    /// 引用した投稿の作者のアバター。
    case avatar
    case name
    case handle
    case filterWarning
    case spoiler
    case body
    case media
    /// 補足の1行（投票があること、引用の中の引用）。
    case note
    /// 自動翻訳のアイコン。
    case translationMark

    public static let textParts: Set<QuoteLayoutPart> = [.name, .handle, .body]
    public static let inlineSymbolParts: Set<QuoteLayoutPart> = [.translationMark]
    public static let fileKind: String? = "quote"
    public static var standardLayout: QuoteLayout { .standard }
    public static var presetKey: String { AppSettings.Keys.quoteLayout }
}

/// 引用のカードとXの投稿のカードの中の、部品の並べ方。決まりはdocs/quote-layout.mdにある。
public typealias QuoteLayout = PartLayout<QuoteLayoutPart>

extension PartLayout where Part == QuoteLayoutPart {
    /// 組み込みのレイアウト。今のカードの並びを再現する（docs/quote-layout.mdの「組み込みのレイアウト」）。
    public static var standard: QuoteLayout { QuoteLayoutShape.standard }

    /// フィルターの警告を置いていなければ、注意書き、本文、メディア、補足の1行のうち、最初に置いた部品の前に差し込んだレイアウト。
    public func ensuringFilterWarning() -> QuoteLayout {
        ensuring(.filterWarning, before: [.spoiler, .body, .media, .note])
    }
}

enum QuoteLayoutShape {
    static let standard: QuoteLayout = {
        QuoteLayout(root: .stack(QuoteLayout.Stack(axis: .vertical, gap: .level(.s2), children: [
            // 名前とハンドルは、投稿の名前の行と同じく、入りきらなければ行末をぼかす。
            .stack(.horizontal, alignment: .center, gap: .level(.s1), overflow: .fade(LayoutOverflow.defaultFadeWidth), length: .fit, [
                .part(.avatar, length: .fit),
                .part(.name, length: .fit, isSingleLine: true),
                .part(.handle, length: .fill, isSingleLine: true),
            ]),
            .part(.filterWarning, length: .fit),
            .part(.spoiler, length: .fit),
            .stack(.vertical, gap: .level(.s3), length: .fit, [
                .part(.body, length: .fit, visibility: .spoilerOpened, lineLimit: .standardBody, inlineGap: .level(.s1), leadingInline: [.part(.translationMark)]),
                .part(.media, length: .fit, visibility: .spoilerOpened),
                .part(.note, length: .fit, visibility: .spoilerOpened),
            ]),
        ])))
    }()
}

/// 引用のレイアウトの編集画面の文言。
public enum QuoteLayoutEditorTexts {
    public static func title(of part: QuoteLayoutPart) -> String {
        switch part {
        case .avatar: PostLayoutEditorTexts.title(of: PostLayoutPart.avatar)
        case .name: PostLayoutEditorTexts.title(of: PostLayoutPart.name)
        case .handle: PostLayoutEditorTexts.title(of: PostLayoutPart.handle)
        case .filterWarning: PostLayoutEditorTexts.title(of: PostLayoutPart.filterWarning)
        case .spoiler: PostLayoutEditorTexts.title(of: PostLayoutPart.spoiler)
        case .body: PostLayoutEditorTexts.title(of: PostLayoutPart.body)
        case .media: PostLayoutEditorTexts.title(of: PostLayoutPart.media)
        case .note: "補足の1行"
        case .translationMark: PostLayoutEditorTexts.title(of: PostLayoutPart.translationMark)
        }
    }

    public static func resetAllConfirmation(parentName: String) -> String {
        "引用の外観をすべて“\(parentName)”に従わせますか？"
    }

    /// 部品に結び付かない、カードの余白の画面の名前。
    public static let boxTitle = "余白"

    /// 書き出すファイルの名前。拡張子は付けない。
    public static let layoutFileName = "Sciaの引用のレイアウト"
}
