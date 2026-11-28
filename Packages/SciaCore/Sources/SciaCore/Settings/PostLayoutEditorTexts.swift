import Foundation

/// レイアウトの編集画面の文言。決まりはdocs/post-layout.mdの「編集画面」にある。
public enum PostLayoutEditorTexts {
    public static let title = "レイアウト"
    public static let unplacedSection = "置いていない部品"
    /// 何も置いていないときの、木の節の行。
    public static let emptyTree = "なし"
    /// 見本を選ぶメニュー。選べるのは、「投稿の見た目」の分類ごとの見本。
    public static let sample = "見本"
    /// 分類を選んでいないときの、部品の少ない投稿1件の見本。
    public static let basicSample = "1件だけ"

    public static func title(of part: PostLayoutPart) -> String {
        switch part {
        case .contextSymbol: "名前の上の行の記号"
        case .boosterAvatar: "ブーストした人のアイコン"
        case .contextText: "名前の上の行の文字"
        case .avatar: "アイコン"
        case .name: "名前"
        case .handle: "ハンドル"
        case .time: "時刻"
        case .visibility: "公開範囲の記号"
        case .edited: "編集済みの“*”"
        case .filterWarning: "フィルターの警告"
        case .spoiler: "注意書き"
        case .body: "本文"
        case .poll: "投票"
        case .media: "メディア"
        case .linkCard: "リンクカード"
        case .quote: "引用"
        case .reactions: "絵文字のリアクション"
        case .filterNote: "フィルターの注記"
        case .actionBar: "アクションバー"
        }
    }

    /// 閉じた箱の行の名前。中の部品を、入れ子の中まで並びの順に、かっこで添える。
    public static func collapsedTitle(of kind: PostLayout.BoxKind, parts: [PostLayoutPart]) -> TextLists.ItemList {
        TextLists.ItemList(prefix: "\(title(of: kind))（", TextLists.items(parts.map(title(of:))), suffix: "）")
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
            // 列はPostLayoutFile.maximumColumnsまでなので、1文字で書ける。
            "\(Character(UnicodeScalar(UInt8(ascii: "A") + UInt8(column))))\(row + 1)"
        }
        let start = name(row: row, column: column)
        guard rowSpan > 1 || columnSpan > 1 else { return start }
        return "\(start):\(name(row: row + rowSpan - 1, column: column + columnSpan - 1))"
    }

    // MARK: 行のメニュー

    public static let moveUp = "上へ移動"
    public static let moveDown = "下へ移動"
    public static let moveIntoPrevious = "前の箱に入れる"
    public static let moveOut = "箱から出す"
    public static let wrapInHorizontal = "横並びで囲む"
    public static let wrapInVertical = "縦並びで囲む"
    public static let wrapInGrid = "グリッドで囲む"
    public static let unwrap = "箱をほどく"

    // MARK: すき間を整える（docs/post-layout.mdの「すき間を整える」）

    /// 編集画面の右上のボタン。レイアウト全体を整える。
    public static let tidySpacing = "すき間を整える"
    /// 箱の指定の画面の行。その箱の中を整える。
    public static let tidyInnerSpacing = "中のすき間を整える"
    public static let tidyConfirmation = "手で変えたすき間は上書きされます。"
    public static let tidy = "整える"
    public static let remove = "レイアウトから外す"
    public static let place = "レイアウトに置く"

    // MARK: 指定の画面

    public static let axis = "向き"
    public static let columns = "列"
    public static let addColumn = "列を追加"
    public static func columnTitle(_ index: Int) -> String {
        "\(index + 1)列目"
    }
    public static let columnGap = "列のあいだ"
    public static let rowGap = "行のあいだ"
    public static let rowSpan = "またぐ行の数"
    public static let columnSpan = "またぐ列の数"
    public static let alignment = "揃え方"
    public static let justification = "寄せ方"
    /// 子の並ぶ向きの長さ。横並びの子では幅、縦並びの子では高さ。
    public static func length(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: "幅"
        case .vertical: "高さ"
        }
    }

    public static func fixedLength(in axis: PostLayout.Axis) -> String {
        switch axis {
        case .horizontal: "決まった幅"
        case .vertical: "決まった高さ"
        }
    }

    /// すき間を段によらない長さで決める選択肢。
    public static let fixedSpacing = "決まった長さ"
    public static let gap = "中のすき間"
    public static let spacingLength = "すき間の長さ"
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
    public static let excludedFromAlignment = "揃えの基準にしない"

    /// 揃え方の選択肢。横並びでは縦の位置を、縦並びでは横の位置を揃えるので、向きで名前を変える。
    public static func title(of alignment: PostLayout.Alignment, in axis: PostLayout.Axis) -> String {
        switch (alignment, axis) {
        case (.start, .horizontal): "上"
        case (.start, .vertical): "左"
        case (.center, _): "中央"
        case (.end, .horizontal): "下"
        case (.end, .vertical): "右"
        case (.firstBaseline, _): "ベースライン"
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

    public static func points(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0...1))))pt"
    }
}
