/// 「投稿の見た目」の画面の単位。レイアウトの部品ごとの画面と、部品に結び付かない分類の画面。決まりはdocs/appearance.mdの「項目の並び」にある。
public enum AppearancePage: Hashable, Sendable {
    case part(PostLayoutPart)
    /// 部品に結び付かない分類（余白、お気に入りとブーストの光、アプリ全体）。
    case group(AppearanceGroup.ID)
    /// 「引用の見た目」の、引用のレイアウトの部品の画面（docs/quote-layout.mdの「「引用の見た目」」）。
    case quotePart(QuoteLayoutPart)
    /// 「引用の見た目」の、部品に結び付かない囲み全体の画面。
    case quoteBox

    /// 「引用の見た目」のすべての画面。部品の並び（`QuoteLayoutPart.allCases`）のあとに、囲み全体。
    public static let quoteAll: [AppearancePage] = QuoteLayoutPart.allCases.map(AppearancePage.quotePart) + [.quoteBox]

    /// 部品に結び付かない分類。トップの木の下に、この順に並べる。
    public static let unboundGroupIDs: [AppearanceGroup.ID] = ["row", "reactionGlow", AppearanceCatalog.appGroupID]

    /// すべての画面。部品の並び（`PostLayoutPart.allCases`）のあとに、部品に結び付かない分類。
    public static let all: [AppearancePage] = PostLayoutPart.allCases.map(AppearancePage.part) + unboundGroupIDs.map(AppearancePage.group)

    public var title: String {
        switch self {
        case .part(let part): PostLayoutEditorTexts.title(of: part)
        case .group(let id): AppearanceCatalog.groups.first { $0.id == id }?.title ?? id
        case .quotePart(let part): QuoteLayoutEditorTexts.title(of: part)
        case .quoteBox: QuoteLayoutEditorTexts.boxTitle
        }
    }

    /// URL（`settings/appearance/<名前>`、`settings/quote-appearance/<名前>`）に書く名前。部品は`rawValue`、分類はID。
    public var urlName: String {
        switch self {
        case .part(let part): part.rawValue
        case .group(let id): id
        case .quotePart(let part): part.rawValue
        case .quoteBox: Self.quoteBoxURLName
        }
    }

    /// 囲み全体の画面のURLでの名前。
    private static let quoteBoxURLName = "box"

    /// 「引用の見た目」の画面のURLでの名前から。
    public init?(quoteURLName urlName: String) {
        if let part = QuoteLayoutPart(rawValue: urlName) {
            self = .quotePart(part)
        } else if urlName == Self.quoteBoxURLName {
            self = .quoteBox
        } else {
            return nil
        }
    }

    public init?(urlName: String) {
        if let part = PostLayoutPart(rawValue: urlName) {
            self = .part(part)
        } else if Self.unboundGroupIDs.contains(urlName) {
            self = .group(urlName)
        } else {
            return nil
        }
    }

    /// 数値の項目。並べる順。
    public var values: [AppearanceValue] { items.values }
    /// 4辺の余白のボックスの図で決める項目。
    public var paddingBoxes: [AppearancePaddingBox] {
        AppearanceCatalog.paddingBoxes.filter { box in box.values.allSatisfy(values.contains) }
    }

    /// いつも並べる数値の項目。ボックスの図で決める余白は除く。
    public var mainValues: [AppearanceValue] {
        let boxed = Set(paddingBoxes.flatMap(\.values))
        return values.filter { !$0.isDetail && !boxed.contains($0) }
    }
    /// 画面の最後の「詳しい項目」に畳む数値の項目。
    public var detailValues: [AppearanceValue] { values.filter(\.isDetail) }
    /// 選んで決める項目。数値の項目より上に、この順に並べる。
    public var choices: [AppearanceChoice] { items.choices }
    /// この画面を開いている間だけ、見本に足す要素。画面の項目が効く部品を見本に出すため（docs/appearance.mdの「見本の選び方」）。
    public var sampleElements: Set<AppearanceSampleElement> { items.sampleElements }

    private var items: (values: [AppearanceValue], choices: [AppearanceChoice], sampleElements: Set<AppearanceSampleElement>) {
        typealias C = AppearanceCatalog
        return switch self {
        case .group(let id):
            (AppearanceCatalog.groups.first { $0.id == id }?.values ?? [], AppearanceChoice.choices(inGroup: id), Self.groupSampleElements[id] ?? [])
        case .part(let part):
            Self.items(of: part)
        case .quotePart(let part):
            Self.items(of: part)
        case .quoteBox:
            ([C.quoteUnicodeEmojiScale, C.quoteCustomEmojiScale, C.xPostPadding], [.showsQuoteCustomEmojis, .animatesQuoteCustomEmojis], [.quote])
        }
    }

    /// 引用のレイアウトの部品の項目（docs/quote-layout.mdの「「引用の見た目」」）。
    private static func items(of part: QuoteLayoutPart) -> (values: [AppearanceValue], choices: [AppearanceChoice], sampleElements: Set<AppearanceSampleElement>) {
        typealias C = AppearanceCatalog
        return switch part {
        case .avatar: ([C.xPostAvatarSize], [], [.quote])
        // 名前の文字の大きさは、ハンドルにも効く。
        case .name: ([C.xPostNameText], [], [.quote])
        case .handle: ([], [], [.quote])
        case .filterWarning: ([], [], [.quote, .quoteFilterWarning])
        case .spoiler: ([], [], [.quote, .quoteSpoiler])
        case .body: ([C.xPostBodyText], [], [.quote])
        case .media: ([], [.embedMediaArrangement], [.quote])
        case .note: ([], [], [.quote, .quoteNote])
        }
    }

    /// 部品の項目。どの項目も、1つの部品か、部品に結び付かない1つの分類だけに属する。
    private static func items(of part: PostLayoutPart) -> (values: [AppearanceValue], choices: [AppearanceChoice], sampleElements: Set<AppearanceSampleElement>) {
        typealias C = AppearanceCatalog
        func group(_ id: AppearanceGroup.ID) -> [AppearanceValue] { C.groups.first { $0.id == id }?.values ?? [] }
        return switch part {
        case .contextSymbol: ([C.contextSymbolText], [], [.boost])
        case .boosterAvatar: ([C.boosterAvatarSize], [], [.boost])
        case .contextText:
            ([C.contextText, C.contextSecondaryText, C.contextPartsSpacing, C.contextLabelText, C.contextUnicodeEmojiScale, C.contextCustomEmojiScale],
             [.contextNameStyle, .showsReplyLabel, .showsContextCustomEmojis, .animatesContextCustomEmojis], [.boost, .reply])
        case .avatar: (group("avatar"), AppearanceChoice.choices(inGroup: "avatar"), [.nextPosts])
        case .name: ([C.namePrimaryText, C.nameUnicodeEmojiScale, C.nameCustomEmojiScale], [.boldsName, .showsNameCustomEmojis, .animatesNameCustomEmojis], [])
        case .handle: ([C.nameSecondaryText], [], [])
        case .time: ([C.timeText], [.timeStyle], [])
        case .visibility: ([C.visibilityText], [], [.visibility])
        case .edited: ([C.editedText], [], [.edited])
        case .filterWarning: ([C.filterWarningText, C.filterWarningButtonText, C.filterWarningButtonSpacing, C.filterWarningPadding, C.filterWarningCornerRadius], [], [.filterWarning])
        case .spoiler:
            ([C.spoilerBoxText, C.spoilerUnicodeEmojiScale, C.spoilerCustomEmojiScale, C.spoilerButtonText, C.spoilerButtonSpacing, C.spoilerPadding, C.spoilerCornerRadius],
             [.showsSpoilerCustomEmojis, .animatesSpoilerCustomEmojis], [.spoiler])
        case .spoilerText:
            ([C.spoilerTextText, C.spoilerTextUnicodeEmojiScale, C.spoilerTextCustomEmojiScale], [.showsSpoilerTextCustomEmojis, .animatesSpoilerTextCustomEmojis], [.spoiler])
        case .body: (group("body").filter { $0 != C.filterNoteText }, AppearanceChoice.choices(inGroup: "body"), [.longBody])
        case .poll: (group("poll"), AppearanceChoice.choices(inGroup: "poll"), [.poll])
        case .media: (group(C.mediaGroupID).filter { $0 != C.attachmentSymbolsText }, AppearanceChoice.choices(inGroup: C.mediaGroupID), [.media])
        case .linkCard: (group("linkCard"), AppearanceChoice.choices(inGroup: "linkCard"), [.linkCard])
        // 囲みの中の見た目は「引用の見た目」で決める。
        case .quote: ([], [], [.quote])
        case .attachmentSymbols: ([C.attachmentSymbolsText], [], [.media])
        case .reactions: (group("reactions"), AppearanceChoice.choices(inGroup: "reactions"), [.reactions])
        case .filterNote: ([C.filterNoteText], [], [.filterNote])
        case .actionBar: (group(C.actionBarGroupID), AppearanceChoice.choices(inGroup: C.actionBarGroupID), [.actionBar])
        }
    }

    /// 部品に結び付かない分類の画面で、見本に足す要素。行の余白と区切り線は投稿のあいだの見た目なので、次の投稿を並べる。
    private static let groupSampleElements: [AppearanceGroup.ID: Set<AppearanceSampleElement>] = [
        "row": [.nextPosts],
        "reactionGlow": [.reactionGlow],
    ]

    /// 項目を並べる画面。
    public static func home(of value: AppearanceValue) -> AppearancePage? {
        (all + quoteAll).first { $0.values.contains(value) }
    }

    public static func home(of choice: AppearanceChoice) -> AppearancePage? {
        (all + quoteAll).first { $0.choices.contains(choice) }
    }

    /// 「引用の見た目」に並べる数値の項目と選択肢。「投稿の見た目」の変えた項目とすべてを戻すには数えない。
    public static let quoteValues: [AppearanceValue] = quoteAll.flatMap(\.values)
    public static let quoteChoices: [AppearanceChoice] = quoteAll.flatMap(\.choices)
}
