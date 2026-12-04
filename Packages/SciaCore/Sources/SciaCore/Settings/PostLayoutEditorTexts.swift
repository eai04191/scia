import Foundation

/// レイアウトの編集画面の文言。決まりはdocs/post-layout.mdの「編集画面」にある。
public enum PostLayoutEditorTexts {
    /// トップ画面の「レイアウト」の行と、そこから開くレイアウト画面のタイトル。
    public static let title = "レイアウト"
    /// アイテムの画面の、外観の項目のグループ。
    public static let appearanceItems = "外観"
    /// アイテムの画面の、レイアウトの項目のグループ。
    public static let layoutItems = "レイアウト"
    public static let unplacedSection = "置いていない部品"
    /// 何も置いていないときの、ツリーのセクションの行。
    public static let emptyTree = "なし"
    /// 見本の基本の投稿に足す要素を選ぶメニュー。
    public static let sample = "見本"

    /// 「見本」のメニューのボタンの読み上げの値。選んでいる要素を、メニューの順に並べる。
    public static func sampleAccessibilityValue(_ elements: Set<AppearanceSampleElement>) -> String {
        let titles = AppearanceSampleElement.allCases.filter(elements.contains).map(\.title)
        return titles.isEmpty ? "なし" : TextLists.joined(titles)
    }

    public static func title(of element: AppearanceSampleElement) -> String {
        switch element {
        case .boost: "ブースト"
        case .reply: "返信"
        case .spoiler: "注意書き"
        case .longBody: "長い本文"
        case .media: "メディア"
        case .linkCard: "リンクカード"
        case .poll: "投票"
        case .quote: "引用"
        case .reactions: "絵文字のリアクション"
        case .reactionGlow: "お気に入りとブーストの光"
        case .visibility: title(of: PostLayoutPart.visibility)
        case .edited: title(of: PostLayoutPart.edited)
        case .translation: "自動翻訳"
        case .filterWarning: "フィルターの警告"
        case .filterNote: "フィルターの注記"
        case .actionBar: "アクションバー"
        case .nextPosts: "次の投稿を並べる"
        case .quoteSpoiler: "引用元の注意書き"
        case .quoteFilterWarning: "引用元のフィルターの警告"
        case .quoteNote: "引用元の投票"
        case .accountRow: "ユーザーの一覧"
        }
    }

    public static func title(of part: PostLayoutPart) -> String {
        switch part {
        case .contextSymbol: "コンテキストのアイコン"
        case .contextAvatar: "コンテキストのアバター"
        case .contextText: "コンテキストの文字"
        case .avatar: "アバター"
        case .name: "名前"
        case .handle: "ハンドル"
        case .time: "時刻"
        case .visibility: "公開範囲のアイコン"
        case .edited: "編集済みのアイコン"
        case .filterWarning: "フィルターの警告"
        case .spoiler: "注意書き"
        case .spoilerText: "注意書きの文字"
        case .body: "本文"
        case .poll: "投票"
        case .media: "メディア"
        case .linkCard: "リンクカード"
        case .quote: "引用"
        case .attachmentSymbols: "添付のアイコン"
        case .reactions: "絵文字のリアクション"
        case .filterNote: "フィルターの注記"
        case .actionBar: "アクションバー"
        case .translationMark: "翻訳のアイコン"
        }
    }

    /// 閉じたコンテナの行の名前。中の部品を、入れ子の中まで並びの順に、かっこで添える。
    public static func collapsedTitle(of kind: PostLayout.BoxKind, parts: [PostLayoutPart]) -> TextLists.ItemList {
        collapsedTitle(of: kind, partTitles: parts.map(title(of:)))
    }

    /// 閉じたコンテナの行の名前。中の部品の名前を添える。
    public static func collapsedTitle(of kind: LayoutBoxKind, partTitles: [String]) -> TextLists.ItemList {
        TextLists.ItemList(prefix: "\(title(of: kind))（", TextLists.items(partTitles), suffix: "）")
    }

    public static func title(of kind: PostLayout.BoxKind) -> String {
        switch kind {
        case .horizontal: "横並び"
        case .vertical: "縦並び"
        case .grid: "グリッド"
        }
    }

    public static func title(of axis: PostLayout.Axis) -> String {
        title(of: axis == .horizontal ? PostLayout.BoxKind.horizontal : .vertical)
    }

    /// グリッドのマスを空けておくアイテム。
    public static let spacer = "空白"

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

    public static let moveUp = "上へ移動"
    public static let moveDown = "下へ移動"
    public static let moveIntoPrevious = "前のコンテナに入れる"
    public static let moveOut = "コンテナから出す"
    public static let wrapInHorizontal = "横並びで囲む"
    public static let wrapInVertical = "縦並びで囲む"
    public static let wrapInGrid = "グリッドで囲む"
    public static let unwrap = "コンテナを解除"

    public static let remove = "レイアウトから外す"
    public static let place = "レイアウトに置く"

    // MARK: 指定の画面

    public static let axis = "種類"
    public static let columns = "列"
    public static let addColumn = "列を追加"
    public static func columnTitle(_ index: Int) -> String {
        "\(index + 1)列目"
    }
    public static let columnGap = "列の間隔"
    public static let rowGap = "行の間隔"
    public static let rowSpan = "結合する行数"
    public static let columnSpan = "結合する列数"
    /// 揃え方の見出し。横並びとグリッドでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。
    public static func alignment(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: "縦の位置"
        case .vertical: "横の位置"
        }
    }
    /// 寄せ方の見出し。横並びでは左右に、縦並びでは上下に寄せるので、向きで名前を変える。
    public static func justification(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: "横の位置"
        case .vertical: "縦の位置"
        }
    }
    /// 子の並ぶ向きの長さ。横並びの子では幅、縦並びの子では高さ。
    public static func length(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: "幅"
        case .vertical: "高さ"
        }
    }

    /// 長さを中身によらない値で決める選択肢と、その値の行。
    public static let fixedLength = "固定値"

    /// 間隔を段によらない長さで決める選択肢。
    public static let fixedSpacing = "固定値"
    public static let gap = "中の間隔"
    public static let spacingLength = "間隔の長さ"
    public static let overflow = "はみ出し"
    public static let overflowClip = "切る"
    public static let overflowFade = "ぼかす"
    public static let overflowVisible = "表示する"
    public static let fadeWidth = "ぼかす幅"
    public static let padding = "余白"
    public static let paddingTop = "上"
    public static let paddingLeading = "左"
    public static let paddingBottom = "下"
    public static let paddingTrailing = "右"
    public static let priority = "優先度"
    public static let excludedFromAlignment = "整列の基準にしない"
    public static let visibility = "表示"
    public static let visibilityCondition = "表示する条件"
    public static let singleLine = "折り返さない"
    public static let truncationThreshold = "この行数を超えたら切る"
    public static let truncatedLines = "切ったときの行数"
    public static let truncationEnding = "切ったときの末尾"
    public static let maximumCharacters = "最大文字数"
    public static let characterEnding = "文字数で切ったときの末尾"
    public static let inlineGap = "インラインの間隔"
    /// インラインの子の行に添える、文字の先頭か末尾か。
    public static let inlineLeading = "先頭"
    public static let inlineTrailing = "末尾"

    /// 文字のコンテナの、自分の文字の行。インラインの子の先頭と末尾の境に並べる。
    public static func ownText(of partTitle: String) -> String {
        "\(partTitle)の文字"
    }

    public static func title(of ending: LayoutTextEnding) -> String {
        switch ending {
        case .clip: "切る"
        case .fade: "ぼかす"
        case .ellipsis: "“…”を付ける"
        case .readMore: "続きを読む"
        }
    }

    public static func title(of visibility: PostLayout.Visibility) -> String {
        switch visibility {
        case .always: "なし"
        case .spoilerOpened: "注意書きを開いたとき"
        case .actionBarOpened: "アクションバーを開いたとき"
        }
    }

    /// 編集モードのツリーの行に、名前の下に出す子の状態。「表示」がオフなら「非表示」、オンなら「表示する条件」。条件がなければnil。
    public static func status(isHidden: Bool, visibility: PostLayout.Visibility) -> String? {
        if isHidden { return "非表示" }
        return visibility == .always ? nil : title(of: visibility)
    }

    /// 揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。
    public static func title(of alignment: PostLayout.Alignment, in axis: PostLayout.Axis) -> String {
        switch (alignment, axis) {
        case (.start, .horizontal): "上"
        case (.start, .vertical): "左"
        case (.center, _): "中央"
        case (.end, .horizontal): "下"
        case (.end, .vertical): "右"
        case (.firstBaseline, _): "ベースライン"
        case (.textTop, .horizontal): "文字の上端"
        case (.textTop, .vertical): "左"
        case (.textBottom, .horizontal): "文字の下端"
        case (.textBottom, .vertical): "右"
        }
    }

    /// 寄せ方の選択肢。横並びでは左右に、縦並びでは上下に寄せる。
    public static func title(of justification: PostLayout.Justification, in axis: PostLayout.Axis) -> String {
        switch (justification, axis) {
        case (.start, .horizontal): "左"
        case (.start, .vertical): "上"
        case (.center, _): "中央"
        case (.end, .horizontal): "右"
        case (.end, .vertical): "下"
        }
    }

    public static let lengthFit = "中身に合わせる"
    public static let lengthFill = "余りを使う"

    public static let spacingNone = "なし"

    public static func spacingLevel(_ level: SpacingScale.Level) -> String {
        "段\(level.rawValue)"
    }
}
