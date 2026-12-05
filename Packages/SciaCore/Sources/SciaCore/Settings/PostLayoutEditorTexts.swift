import Foundation

/// レイアウトの編集画面の文言。決まりはdocs/post-layout.mdの「編集画面」にある。
public enum PostLayoutEditorTexts {
    public static let title = String(localized: "レイアウト", bundle: .module, comment: "トップ画面の「レイアウト」の行と、そこから開くレイアウト画面のタイトル。")
    public static let appearanceItems = String(localized: "外観", bundle: .module, comment: "アイテムの画面の、外観の項目のグループ。")
    public static let layoutItems = String(localized: "レイアウト", bundle: .module, comment: "アイテムの画面の、レイアウトの項目のグループ。")
    public static let unplacedSection = String(localized: "置いていない部品", bundle: .module)
    public static let emptyTree = String(localized: "なし", bundle: .module, comment: "何も置いていないときの、ツリーのセクションの行。")
    public static let sample = String(localized: "見本", bundle: .module, comment: "見本の基本の投稿に足す要素を選ぶメニュー。")

    public static func sampleAccessibilityValue(_ elements: Set<AppearanceSampleElement>) -> String {
        let titles = AppearanceSampleElement.allCases.filter(elements.contains).map(\.title)
        return titles.isEmpty ? String(localized: "なし", bundle: .module, comment: "「見本」のメニューのボタンの読み上げの値。選んでいる要素を、メニューの順に並べる。") : TextLists.joined(titles)
    }

    public static func title(of element: AppearanceSampleElement) -> String {
        switch element {
        case .boost: String(localized: "ブースト", bundle: .module)
        case .reply: String(localized: "返信", bundle: .module)
        case .spoiler: String(localized: "注意書き", bundle: .module)
        case .longBody: String(localized: "長い本文", bundle: .module)
        case .media: String(localized: "メディア", bundle: .module)
        case .linkCard: String(localized: "リンクカード", bundle: .module)
        case .poll: String(localized: "投票", bundle: .module)
        case .quote: String(localized: "引用", bundle: .module)
        case .reactions: String(localized: "絵文字のリアクション", bundle: .module)
        case .reactionGlow: String(localized: "お気に入りとブーストの光", bundle: .module)
        case .visibility: title(of: PostLayoutPart.visibility)
        case .edited: title(of: PostLayoutPart.edited)
        case .translation: String(localized: "自動翻訳", bundle: .module)
        case .filterWarning: String(localized: "フィルターの警告", bundle: .module)
        case .filterNote: String(localized: "フィルターの注記", bundle: .module)
        case .actionBar: String(localized: "アクションバー", bundle: .module)
        case .nextPosts: String(localized: "次の投稿を並べる", bundle: .module)
        case .quoteSpoiler: String(localized: "引用元の注意書き", bundle: .module)
        case .quoteFilterWarning: String(localized: "引用元のフィルターの警告", bundle: .module)
        case .quoteNote: String(localized: "引用元の投票", bundle: .module)
        case .accountRow: String(localized: "ユーザーの一覧", bundle: .module)
        }
    }

    public static func title(of part: PostLayoutPart) -> String {
        switch part {
        case .contextSymbol: String(localized: "コンテキストのアイコン", bundle: .module)
        case .contextAvatar: String(localized: "コンテキストのアバター", bundle: .module)
        case .contextText: String(localized: "コンテキストの文字", bundle: .module)
        case .avatar: String(localized: "アバター", bundle: .module)
        case .name: String(localized: "名前", bundle: .module)
        case .handle: String(localized: "ハンドル", bundle: .module)
        case .time: String(localized: "時刻", bundle: .module)
        case .visibility: String(localized: "公開範囲のアイコン", bundle: .module)
        case .edited: String(localized: "編集済みのアイコン", bundle: .module)
        case .filterWarning: String(localized: "フィルターの警告", bundle: .module)
        case .spoiler: String(localized: "注意書き", bundle: .module)
        case .spoilerText: String(localized: "注意書きの文字", bundle: .module)
        case .body: String(localized: "本文", bundle: .module)
        case .poll: String(localized: "投票", bundle: .module)
        case .media: String(localized: "メディア", bundle: .module)
        case .linkCard: String(localized: "リンクカード", bundle: .module)
        case .quote: String(localized: "引用", bundle: .module)
        case .attachmentSymbols: String(localized: "添付のアイコン", bundle: .module)
        case .reactions: String(localized: "絵文字のリアクション", bundle: .module)
        case .filterNote: String(localized: "フィルターの注記", bundle: .module)
        case .actionBar: String(localized: "アクションバー", bundle: .module)
        case .translationMark: String(localized: "翻訳のアイコン", bundle: .module)
        }
    }

    /// 閉じたコンテナの行の名前。中の部品を、入れ子の中まで並びの順に、かっこで添える。
    public static func collapsedTitle(of kind: PostLayout.BoxKind, parts: [PostLayoutPart]) -> TextLists.ItemList {
        collapsedTitle(of: kind, partTitles: parts.map(title(of:)))
    }

    /// 閉じたコンテナの行の名前。中の部品の名前を添える。
    public static func collapsedTitle(of kind: LayoutBoxKind, partTitles: [String]) -> TextLists.ItemList {
        TextLists.ItemList(TextLists.items(partTitles)) { String(localized: "\(title(of: kind))（\($0)）", bundle: .module, comment: "閉じたコンテナの行の名前。コンテナの名前のあとに、中の部品の名前を添える。") }
    }

    public static func title(of kind: PostLayout.BoxKind) -> String {
        switch kind {
        case .horizontal: String(localized: "横並び", bundle: .module)
        case .vertical: String(localized: "縦並び", bundle: .module)
        case .grid: String(localized: "グリッド", bundle: .module)
        }
    }

    public static func title(of axis: PostLayout.Axis) -> String {
        title(of: axis == .horizontal ? PostLayout.BoxKind.horizontal : .vertical)
    }

    public static let spacer = String(localized: "空白", bundle: .module, comment: "グリッドのマスを空けておくアイテム。")

    /// グリッドの子を置いたマス。表計算と同じく、列を英字、行を数字で書き、またぐ子は左上と右下を“:”でつなぐ（「B1」「A2:A4」）。
    public static func cell(row: Int, rowSpan: Int, column: Int, columnSpan: Int) -> String {
        func name(row: Int, column: Int) -> String {
            "\(columnName(column))\(rowName(row))"
        }
        let start = name(row: row, column: column)
        guard rowSpan > 1 || columnSpan > 1 else { return start }
        return "\(start):\(name(row: row + rowSpan - 1, column: column + columnSpan - 1))"
    }

    /// 0から数えた列の番号の見出し（「A」）。見本のガイド線で、グリッドの外側に出す。
    public static func columnName(_ column: Int) -> String {
        // 列はPostLayoutFile.maximumColumnsまでなので、1文字で書ける。
        String(Character(UnicodeScalar(UInt8(ascii: "A") + UInt8(clamping: column))))
    }

    /// 0から数えた行の番号の見出し（「1」）。
    public static func rowName(_ row: Int) -> String {
        "\(row + 1)"
    }

    // MARK: 行のメニュー

    public static let moveUp = String(localized: "上へ移動", bundle: .module)
    public static let moveDown = String(localized: "下へ移動", bundle: .module)
    public static let moveIntoPrevious = String(localized: "前のコンテナに入れる", bundle: .module)
    public static let moveOut = String(localized: "コンテナから出す", bundle: .module)
    public static let wrapInHorizontal = String(localized: "横並びで囲む", bundle: .module)
    public static let wrapInVertical = String(localized: "縦並びで囲む", bundle: .module)
    public static let wrapInGrid = String(localized: "グリッドで囲む", bundle: .module)
    public static let unwrap = String(localized: "コンテナを解除", bundle: .module)

    public static let remove = String(localized: "レイアウトから外す", bundle: .module)
    public static let place = String(localized: "レイアウトに置く", bundle: .module)

    // MARK: 指定の画面

    public static let axis = String(localized: "種類", bundle: .module)
    public static let columns = String(localized: "列", bundle: .module)
    public static let addColumn = String(localized: "列を追加", bundle: .module)
    public static func columnTitle(_ index: Int) -> String {
        String(localized: "\(index + 1)列目", bundle: .module)
    }
    public static let columnGap = String(localized: "列の間隔", bundle: .module)
    public static let rowGap = String(localized: "行の間隔", bundle: .module)
    public static let rowSpan = String(localized: "結合する行数", bundle: .module)
    public static let columnSpan = String(localized: "結合する列数", bundle: .module)
    public static func alignment(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: String(localized: "縦の位置", bundle: .module, comment: "揃え方の見出し。横並びとグリッドでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case .vertical: String(localized: "横の位置", bundle: .module, comment: "揃え方の見出し。横並びとグリッドでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        }
    }
    public static func justification(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: String(localized: "横の位置", bundle: .module, comment: "寄せ方の見出し。横並びでは左右に、縦並びでは上下に寄せるので、向きで名前を変える。")
        case .vertical: String(localized: "縦の位置", bundle: .module, comment: "寄せ方の見出し。横並びでは左右に、縦並びでは上下に寄せるので、向きで名前を変える。")
        }
    }
    public static func length(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: String(localized: "幅", bundle: .module, comment: "子の並ぶ向きの長さ。横並びの子では幅、縦並びの子では高さ。")
        case .vertical: String(localized: "高さ", bundle: .module, comment: "子の並ぶ向きの長さ。横並びの子では幅、縦並びの子では高さ。")
        }
    }

    public static let fixedLength = String(localized: "固定値", bundle: .module, comment: "長さを中身によらない値で決める選択肢と、その値の行。")

    public static let fixedSpacing = String(localized: "固定値", bundle: .module, comment: "間隔を段によらない長さで決める選択肢。")
    public static let gap = String(localized: "中の間隔", bundle: .module)
    public static let spacingLength = String(localized: "間隔の長さ", bundle: .module)
    public static let overflow = String(localized: "はみ出し", bundle: .module)
    public static let overflowClip = String(localized: "切る", bundle: .module)
    public static let overflowFade = String(localized: "ぼかす", bundle: .module)
    public static let overflowVisible = String(localized: "表示する", bundle: .module)
    public static let fadeWidth = String(localized: "ぼかす幅", bundle: .module)
    public static let padding = String(localized: "余白", bundle: .module)
    public static let paddingTop = String(localized: "上", bundle: .module)
    public static let paddingLeading = String(localized: "左", bundle: .module)
    public static let paddingBottom = String(localized: "下", bundle: .module)
    public static let paddingTrailing = String(localized: "右", bundle: .module)
    public static let priority = String(localized: "優先度", bundle: .module)
    public static let excludedFromAlignment = String(localized: "整列の基準にしない", bundle: .module)
    public static let visibility = String(localized: "表示", bundle: .module)
    public static let visibilityCondition = String(localized: "表示する条件", bundle: .module)
    public static let singleLine = String(localized: "折り返さない", bundle: .module)
    public static let truncationThreshold = String(localized: "この行数を超えたら切る", bundle: .module)
    public static let truncatedLines = String(localized: "切ったときの行数", bundle: .module)
    public static let truncationEnding = String(localized: "切ったときの末尾", bundle: .module)
    public static let maximumCharacters = String(localized: "最大文字数", bundle: .module)
    public static let characterEnding = String(localized: "文字数で切ったときの末尾", bundle: .module)
    public static let inlineGap = String(localized: "インラインの間隔", bundle: .module)
    public static let inlineLeading = String(localized: "先頭", bundle: .module, comment: "インラインの子の行に添える、文字の先頭か末尾か。")
    public static let inlineTrailing = String(localized: "末尾", bundle: .module)

    public static func ownText(of partTitle: String) -> String {
        String(localized: "\(partTitle)の文字", bundle: .module, comment: "文字のコンテナの、自分の文字の行。インラインの子の先頭と末尾の境に並べる。")
    }

    public static func title(of ending: LayoutTextEnding) -> String {
        switch ending {
        case .clip: String(localized: "切る", bundle: .module)
        case .fade: String(localized: "ぼかす", bundle: .module)
        case .ellipsis: String(localized: "“…”を付ける", bundle: .module)
        case .readMore: String(localized: "続きを読む", bundle: .module)
        }
    }

    public static func title(of visibility: PostLayout.Visibility) -> String {
        switch visibility {
        case .always: String(localized: "なし", bundle: .module)
        case .spoilerOpened: String(localized: "注意書きを開いたとき", bundle: .module)
        case .actionBarOpened: String(localized: "アクションバーを開いたとき", bundle: .module)
        }
    }

    public static func status(isHidden: Bool, visibility: PostLayout.Visibility) -> String? {
        if isHidden { return String(localized: "非表示", bundle: .module, comment: "編集モードのツリーの行に、名前の下に出す子の状態。「表示」がオフなら「非表示」、オンなら「表示する条件」。条件がなければnil。") }
        return visibility == .always ? nil : title(of: visibility)
    }

    public static func title(of alignment: PostLayout.Alignment, in axis: PostLayout.Axis) -> String {
        switch (alignment, axis) {
        case (.start, .horizontal): String(localized: "上", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.start, .vertical): String(localized: "左", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.center, _): String(localized: "中央", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.end, .horizontal): String(localized: "下", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.end, .vertical): String(localized: "右", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.firstBaseline, _): String(localized: "ベースライン", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.textTop, .horizontal): String(localized: "文字の上端", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.textTop, .vertical): String(localized: "左", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.textBottom, .horizontal): String(localized: "文字の下端", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        case (.textBottom, .vertical): String(localized: "右", bundle: .module, comment: "揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。")
        }
    }

    public static func title(of justification: PostLayout.Justification, in axis: PostLayout.Axis) -> String {
        switch (justification, axis) {
        case (.start, .horizontal): String(localized: "左", bundle: .module, comment: "寄せ方の選択肢。横並びでは左右に、縦並びでは上下に寄せる。")
        case (.start, .vertical): String(localized: "上", bundle: .module, comment: "寄せ方の選択肢。横並びでは左右に、縦並びでは上下に寄せる。")
        case (.center, _): String(localized: "中央", bundle: .module, comment: "寄せ方の選択肢。横並びでは左右に、縦並びでは上下に寄せる。")
        case (.end, .horizontal): String(localized: "右", bundle: .module, comment: "寄せ方の選択肢。横並びでは左右に、縦並びでは上下に寄せる。")
        case (.end, .vertical): String(localized: "下", bundle: .module, comment: "寄せ方の選択肢。横並びでは左右に、縦並びでは上下に寄せる。")
        }
    }

    public static let lengthFit = String(localized: "中身に合わせる", bundle: .module)
    public static let lengthFill = String(localized: "余りを使う", bundle: .module)

    public static let spacingNone = String(localized: "なし", bundle: .module)

    public static func spacingLevel(_ level: SpacingScale.Level) -> String {
        String(localized: "段\(level.rawValue)", bundle: .module)
    }
}
