/// 「外観」の「投稿」の画面の単位。レイアウトの部品ごとの画面と、部品に結び付かないグループの画面。決まりはdocs/appearance.mdの「項目の並び」にある。
public enum AppearancePage: Hashable, Sendable {
    case part(PostLayoutPart)
    /// 部品に結び付かない分類（余白、お気に入りとブーストの光、アプリ全体）。
    case group(AppearanceGroup.ID)
    /// 「外観」の「引用」の、引用のレイアウトの部品の画面（docs/quote-layout.mdの「「外観」の「引用」」）。
    case quotePart(QuoteLayoutPart)
    /// 「外観」の「引用」の、部品に結び付かないカード全体の画面。
    case quoteBox
    /// 投稿の外にも効く項目の画面（「表示」の「全体」）。決まりはdocs/appearance.mdの「設定の画面の作り方」にある。
    case global

    /// 「外観」の「引用」のすべての画面。部品の並び（`QuoteLayoutPart.allCases`）のあとに、カード全体。
    public static let quoteAll: [AppearancePage] = QuoteLayoutPart.allCases.map(AppearancePage.quotePart) + [.quoteBox]

    /// 部品に結び付かない分類。トップのツリーの下に、この順に並べる。
    public static let unboundGroupIDs: [AppearanceGroup.ID] = ["row", "reactionGlow"]

    /// すべての画面。部品の並び（`PostLayoutPart.allCases`）のあとに、部品に結び付かない分類。
    public static let all: [AppearancePage] = PostLayoutPart.allCases.map(AppearancePage.part) + unboundGroupIDs.map(AppearancePage.group)

    public var title: String {
        switch self {
        case .part(let part): PostLayoutEditorTexts.title(of: part)
        case .group(let id): AppearanceCatalog.groups.first { $0.id == id }?.title ?? id
        case .quotePart(let part): QuoteLayoutEditorTexts.title(of: part)
        case .quoteBox: QuoteLayoutEditorTexts.boxTitle
        case .global: SettingsPage.globalAppearance.title()
        }
    }

    /// URL（`settings/appearance/<名前>`、`settings/quote-appearance/<名前>`）に書く名前。部品は`rawValue`、分類はID。
    public var urlName: String {
        switch self {
        case .part(let part): part.rawValue
        case .group(let id): id
        case .quotePart(let part): part.rawValue
        case .quoteBox: Self.quoteBoxURLName
        case .global: SettingsPage.globalAppearance.rawValue
        }
    }

    /// カード全体の画面のURLでの名前。
    private static let quoteBoxURLName = "box"

    /// 「外観」の「引用」の画面のURLでの名前から。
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

    /// 画面の項目を読む型。画面に並べる項目は、この型がじかに読む項目から求める（docs/appearance.mdの「設定の画面の作り方」）。
    @MainActor
    public var reads: any AppearanceReads.Type {
        switch self {
        case .part(let part): PostPartAppearance.reads(of: part)
        case .group(let id):
            if let reads = PostPartAppearance.reads(ofGroup: id) { reads } else { preconditionFailure("読む型のない分類: \(id)") }
        case .global: GlobalAppearance.self
        case .quotePart(let part): QuotePartAppearance.reads(of: part)
        case .quoteBox: QuotePartAppearance.Box.self
        }
    }

    @MainActor
    private var items: AppearancePageItems { AppearancePageItems(reads) }

    /// 部品が表示するテキスト。テキストごとに「文字」と「絵文字」のセクションを作る（docs/appearance.mdの「テキスト」）。
    @MainActor
    public var texts: [AppearanceText] { items.texts }

    /// 数値の項目。テキストの項目のあとに、ほかの項目、セクションにまとめた項目を並べる。
    @MainActor
    public var values: [AppearanceValue] {
        let items = items
        return items.texts.flatMap(\.values) + items.otherValues + items.sections.flatMap(\.values)
    }

    /// テキストの項目とセクションにまとめた項目のほかの、数値の項目。並べる順。
    @MainActor
    public var otherValues: [AppearanceValue] { items.otherValues }

    /// 1つのセクションにまとめて並べる項目。テキストの選択肢のほかの、選んで決める項目のセクションの下に並べる。
    @MainActor
    public var sections: [AppearanceItemSection] { items.sections }

    /// 4辺の余白のボックスの図で決める項目。
    @MainActor
    public var paddingBoxes: [AppearancePaddingBox] {
        let values = values
        return AppearanceCatalog.paddingBoxes.filter { box in box.values.allSatisfy(values.contains) }
    }

    /// いつも並べる数値の項目。ボックスの図で決める余白は除く。
    @MainActor
    public var mainValues: [AppearanceValue] {
        let boxed = Set(paddingBoxes.flatMap(\.values))
        return otherValues.filter { !$0.isDetail && !boxed.contains($0) }
    }
    /// 画面の最後の「詳しい項目」に折りたたむ数値の項目。
    @MainActor
    public var detailValues: [AppearanceValue] { otherValues.filter(\.isDetail) }
    /// テキストの選択肢とセクションにまとめた項目のほかの、選んで決める項目。テキストのセクションより上に、この順に並べる。
    @MainActor
    public var otherChoices: [AppearanceChoice] { items.otherChoices }
    /// 選んで決める項目。テキストの選択肢とセクションにまとめた項目を含む。
    @MainActor
    public var choices: [AppearanceChoice] {
        let items = items
        return items.otherChoices + items.texts.flatMap(\.emojiChoices) + items.sections.flatMap(\.choices)
    }

    /// この画面を開いている間だけ、見本に足す要素。画面の項目が効く部品を見本に出すため（docs/appearance.mdの「見本の選び方」）。
    public var sampleElements: Set<AppearanceSampleElement> {
        switch self {
        case .group(let id): Self.groupSampleElements[id] ?? []
        case .part(let part): Self.sampleElements(of: part)
        case .quotePart(let part): Self.sampleElements(of: part)
        case .quoteBox: [.quote]
        // 「全体」の画面で開いたときに選ぶ、ユーザーの一覧の行（`GlobalAppearancePreviewRows.initial`）。
        case .global: [.accountRow]
        }
    }

    private static func sampleElements(of part: QuoteLayoutPart) -> Set<AppearanceSampleElement> {
        switch part {
        case .avatar, .name, .handle, .body, .media: [.quote]
        case .filterWarning: [.quote, .quoteFilterWarning]
        case .spoiler: [.quote, .quoteSpoiler]
        case .note: [.quote, .quoteNote]
        case .translationMark: [.quote, .translation]
        }
    }

    private static func sampleElements(of part: PostLayoutPart) -> Set<AppearanceSampleElement> {
        switch part {
        case .contextSymbol, .contextAvatar: [.boost]
        case .contextText: [.boost, .reply]
        case .avatar: [.nextPosts]
        case .name, .handle, .time: []
        case .visibility: [.visibility]
        case .edited: [.edited]
        case .filterWarning: [.filterWarning]
        case .spoiler, .spoilerText: [.spoiler]
        case .body: [.longBody]
        case .poll: [.poll]
        case .media, .attachmentSymbols: [.media]
        case .linkCard: [.linkCard]
        case .quote: [.quote]
        case .reactions: [.reactions]
        case .filterNote: [.filterNote]
        case .actionBar: [.actionBar]
        case .translationMark: [.translation]
        }
    }

    /// 部品に結び付かないグループの画面で、見本に足す要素。行の余白と区切り線は投稿のあいだに描くものなので、次の投稿を並べる。
    private static let groupSampleElements: [AppearanceGroup.ID: Set<AppearanceSampleElement>] = [
        "row": [.nextPosts],
        "reactionGlow": [.reactionGlow],
    ]

    /// 項目を並べる画面。
    @MainActor
    public static func home(of value: AppearanceValue) -> AppearancePage? {
        owners.first { $0.values.contains(value) }
    }

    @MainActor
    public static func home(of choice: AppearanceChoice) -> AppearancePage? {
        owners.first { $0.choices.contains(choice) }
    }

    /// 値を変える行を置く画面のすべて。「外観」の「投稿」「外観」の「引用」「全体」。
    public static let owners: [AppearancePage] = all + quoteAll + [.global]

    /// 「外観」の「引用」に並べる数値の項目と選択肢。「外観」の「投稿」の変えた項目とすべてを戻すには数えない。
    @MainActor public static var quoteValues: [AppearanceValue] { quoteAll.flatMap(\.values) }
    @MainActor public static var quoteChoices: [AppearanceChoice] { quoteAll.flatMap(\.choices) }
}
