public import CoreGraphics

/// 「外観」の「投稿」および「通知」で項目を操作している間、プレビューのどの箇所をハイライトするか。
public enum AppearanceHighlight: Equatable, Sendable {
    /// パーツそのもの。サイズやフォント、内側余白の項目に使う。
    case part(AppearancePreviewPart)
    /// 候補のうち、プレビュー全体で最初に見つかったパーツ。行数0で非表示になるパーツのように、存在しない場合は外側のパーツを示す。
    /// 候補はプレビュー全体に対して順番に探索する。行単位で試すと、上の行にある後方の候補が、下の行にある優先候補より先に選ばれてしまうため。
    case firstPart([AppearancePreviewPart])
    /// 上のパーツと下のパーツの間隔。上下それぞれ候補の先に見つかったものを使う。
    /// `absent`のパーツを含む行は対象外にする（本文のない投稿専用の余白を、本文のある投稿上で示さないため）。
    case verticalGap(above: [AppearancePreviewPart], below: [AppearancePreviewPart], absent: [AppearancePreviewPart] = [])
    /// 左のパーツと右のパーツの間隔。
    case horizontalGap(leading: [AppearancePreviewPart], trailing: [AppearancePreviewPart])
    /// 候補を順に試し、プレビュー上で示せた最初のもの。表示設定によって存在しないパーツ間の余白を、非表示時は行全体で示す用途などに使う。
    indirect case firstOf([AppearanceHighlight])
    /// 1行の中で、候補のうち表示可能なものすべて。字形や絵文字のように複数のパーツが参照する項目に使う。
    indirect case union([AppearanceHighlight])

    /// 余白が0でも視認できるよう、間隔を示すハイライト領域の最小幅を下回らないようにする。
    public static let minimumGapThickness: CGFloat = 2

    /// 数値項目がプレビュー上で反映される箇所。テキスト項目はテキストの宣言から、それ以外は描画時に値を適用した箇所（`AppearanceSource.places`）から求める。プレビュー上で示せない項目はnil。
    @MainActor
    public init?(_ item: AppearanceValue) {
        guard let highlight = AppearanceTexts.highlight(of: item) ?? Self.recorded(.value(item.id)) else { return nil }
        self = highlight
    }

    /// 選択項目がプレビュー上で反映される箇所。描画時に値を適用した箇所から求める。プレビュー上で示せない項目はnil。
    @MainActor
    public init?(_ choice: AppearanceChoice) {
        guard let highlight = Self.recorded(.choice(choice)) else { return nil }
        self = highlight
    }

    /// 値を適用した箇所が2つ以上ある場合、行内のそれらすべてを示す。
    @MainActor
    private static func recorded(_ item: AppearanceItem) -> AppearanceHighlight? {
        guard let places = recordedPlaces[item], let first = places.first else { return nil }
        return places.count == 1 ? first : .union(places)
    }

    /// 行の構成時に生成する設定型をすべて既定値で初期化し、項目ごとに値を適用した箇所を収集する。
    @MainActor
    private static let recordedPlaces: [AppearanceItem: [AppearanceHighlight]] = {
        let source = AppearanceSource.defaults()
        _ = PostRowAppearance(source)
        _ = QuoteRowAppearance(source)
        _ = NotificationRowAppearance(source)
        _ = AccountRowAppearance(source)
        _ = GlobalAppearance(source)
        return source.places
    }()

    /// プレビューの各行を上から順に走査し、ハイライト可能な最初の行と、その行座標系での矩形群を返す。
    public func locate(in rows: [AppearancePreviewFrames]) -> (row: Int, rects: [CGRect], style: Style)? {
        if case .firstOf(let candidates) = self {
            return candidates.lazy.compactMap { $0.locate(in: rows) }.first
        }
        if case .firstPart(let parts) = self {
            return parts.lazy.compactMap { AppearanceHighlight.part($0).locate(in: rows) }.first
        }
        // 配列内の優先箇所（直接参照するパーツが値を適用する箇所）が存在する行を選び、その行内の他の箇所も合わせて示す。
        // 行ごとに評価すると、他を参照して読むパーツ（光と同色で描画するアクションバーなど）だけがある上の行が選ばれ、直接参照するパーツを示せなくなるため。
        if case .union(let members) = self {
            for (index, member) in members.enumerated() {
                guard let anchor = member.locate(in: rows) else { continue }
                let others = members.enumerated().filter { $0.offset != index }.compactMap { $0.element.rects(in: rows[anchor.row]) }
                return (anchor.row, anchor.rects + others.flatMap(\.rects), anchor.style)
            }
            return nil
        }
        for (index, frames) in rows.enumerated() {
            if let found = rects(in: frames) {
                return (index, found.rects, found.style)
            }
        }
        return nil
    }

    /// ハイライトの描画スタイル。
    public enum Style {
        /// パーツの少し外側に枠線を描き、内部を隠さない。パーツのサイズや文字を変更する項目に使う。
        case enclose
        /// 領域を塗りつぶす。gapや余白など、対象箇所にパーツが存在しない項目に使う。
        case fill
        /// 領域に斜線パターンを描画する。レイアウトコンテナの間隔に使う。
        case hatch
    }

    private func rects(in frames: AppearancePreviewFrames) -> (rects: [CGRect], style: Style)? {
        func union(_ candidates: [AppearancePreviewPart]) -> CGRect? {
            candidates.lazy.compactMap { frames[$0] }.first?.reduce(CGRect.null) { $0.union($1) }
        }
        switch self {
        case .firstOf(let candidates):
            return candidates.lazy.compactMap { $0.rects(in: frames) }.first
        case .union(let members):
            let found = members.compactMap { $0.rects(in: frames) }
            guard let first = found.first else { return nil }
            return (found.flatMap(\.rects), first.style)
        case .part(let part):
            return frames[part].map { ($0, part.isArea ? .fill : .enclose) }
        case .firstPart(let parts):
            return parts.lazy.compactMap { part in frames[part].map { ($0, part.isArea ? Style.fill : .enclose) } }.first
        case .verticalGap(let above, let below, let absent):
            guard absent.allSatisfy({ frames[$0] == nil }), let top = union(above), let bottom = union(below) else { return nil }
            let minX = min(top.minX, bottom.minX)
            let width = max(top.maxX, bottom.maxX) - minX
            return ([Self.band(from: top.maxY, to: bottom.minY) { CGRect(x: minX, y: $0, width: width, height: $1) }], .fill)
        case .horizontalGap(let leading, let trailing):
            guard let left = union(leading), let right = union(trailing) else { return nil }
            let minY = min(left.minY, right.minY)
            let height = max(left.maxY, right.maxY) - minY
            return ([Self.band(from: left.maxX, to: right.minX) { CGRect(x: $0, y: minY, width: $1, height: height) }], .fill)
        }
    }

    /// 枠の内側にある上下左右4辺の余白領域。
    public static func paddingBands(of rect: CGRect, padding: CGFloat) -> [CGRect] {
        let side = min(padding, rect.width / 2)
        let edge = min(padding, rect.height / 2)
        return [
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: edge),
            CGRect(x: rect.minX, y: rect.maxY - edge, width: rect.width, height: edge),
            CGRect(x: rect.minX, y: rect.minY + edge, width: side, height: rect.height - edge * 2),
            CGRect(x: rect.maxX - side, y: rect.minY + edge, width: side, height: rect.height - edge * 2),
        ]
    }

    /// 枠のradiusが適用される四隅の正方形領域。
    public static func cornerSquares(of rect: CGRect, radius: CGFloat) -> [CGRect] {
        let side = min(radius, rect.width / 2, rect.height / 2)
        return [
            CGRect(x: rect.minX, y: rect.minY, width: side, height: side),
            CGRect(x: rect.maxX - side, y: rect.minY, width: side, height: side),
            CGRect(x: rect.minX, y: rect.maxY - side, width: side, height: side),
            CGRect(x: rect.maxX - side, y: rect.maxY - side, width: side, height: side),
        ]
    }

    /// 並んだ枠のうち、隣接するもの同士の間隔領域。サムネイル間や選択肢間のgapを示すのに使う。
    /// 右または下にある枠のうち、最も近いものだけを隣接とみなす。
    public static func gaps(between frames: [CGRect]) -> [CGRect] {
        var gaps: [CGRect] = []
        for frame in frames {
            let right = frames
                .filter { $0 != frame && $0.minX >= frame.maxX - 0.5 && $0.minY < frame.maxY && $0.maxY > frame.minY }
                .min { $0.minX < $1.minX }
            if let right {
                let minY = max(frame.minY, right.minY)
                let height = min(frame.maxY, right.maxY) - minY
                gaps.append(band(from: frame.maxX, to: right.minX) { CGRect(x: $0, y: minY, width: $1, height: height) })
            }
            let below = frames
                .filter { $0 != frame && $0.minY >= frame.maxY - 0.5 && $0.minX < frame.maxX && $0.maxX > frame.minX }
                .min { $0.minY < $1.minY }
            if let below {
                let minX = max(frame.minX, below.minX)
                let width = min(frame.maxX, below.maxX) - minX
                gaps.append(band(from: frame.maxY, to: below.minY) { CGRect(x: minX, y: $0, width: width, height: $1) })
            }
        }
        return gaps
    }

    /// `start`から`end`までの領域。細すぎる場合は中心を基準に`minimumGapThickness`まで広げる。
    private static func band(from start: CGFloat, to end: CGFloat, make: (CGFloat, CGFloat) -> CGRect) -> CGRect {
        let thickness = end - start
        guard thickness < minimumGapThickness else { return make(start, thickness) }
        let center = (start + end) / 2
        return make(center - minimumGapThickness / 2, minimumGapThickness)
    }
}
