public import CoreGraphics

/// 「外観」の「投稿」と「外観」の「通知」で項目を触っている間に、プレビューのどこを示すか。
public enum AppearanceHighlight: Equatable, Sendable {
    /// 部品そのもの。大きさや文字、内側の余白の項目。
    case part(AppearancePreviewPart)
    /// 候補のうち、見本のどこかで先に見つかった部品。行数を0にして消える部品のように、ないときは囲んでいる部品を示す。
    /// 候補は見本全体で順に探す。行ごとに試すと、上の行にある後ろの候補が、下の行にある先の候補より先に選ばれるため。
    case firstPart([AppearancePreviewPart])
    /// 上の部品と下の部品のあいだ。どちらも、候補のうち先に見つかったものを使う。
    /// `absent`の部品がある行は使わない。本文のない投稿だけの余白を、本文のある投稿で示さないため。
    case verticalGap(above: [AppearancePreviewPart], below: [AppearancePreviewPart], absent: [AppearancePreviewPart] = [])
    /// 左の部品と右の部品のあいだ。
    case horizontalGap(leading: [AppearancePreviewPart], trailing: [AppearancePreviewPart])
    /// 候補を順に試し、見本のどこかで示せた最初のもの。名前の表記によって出ない部品のあいだを、出ないときは行全体で示すのに使う。
    indirect case firstOf([AppearanceHighlight])
    /// 1つの行の中で、候補のうち示せるもののすべて。字形や絵文字のように、いくつもの部品が読む項目に使う。
    indirect case union([AppearanceHighlight])

    /// 余白が0でも見えるよう、あいだを示す帯をこれより細くしない。
    public static let minimumGapThickness: CGFloat = 2

    /// 数値の項目が見本で効く場所。テキストの項目はテキストの宣言から、ほかは描画が値を当てた場所（`AppearanceSource.places`）から求める。見本で示せない項目はnil。
    @MainActor
    public init?(_ item: AppearanceValue) {
        guard let highlight = AppearanceTexts.highlight(of: item) ?? Self.recorded(.value(item.id)) else { return nil }
        self = highlight
    }

    /// 選んで決める項目が見本で効く場所。描画が値を当てた場所から求める。見本で示せない項目はnil。
    @MainActor
    public init?(_ choice: AppearanceChoice) {
        guard let highlight = Self.recorded(.choice(choice)) else { return nil }
        self = highlight
    }

    /// 値を当てた場所が2つ以上あれば、行の中のそのすべてを示す。
    @MainActor
    private static func recorded(_ item: AppearanceItem) -> AppearanceHighlight? {
        guard let places = recordedPlaces[item], let first = places.first else { return nil }
        return places.count == 1 ? first : .union(places)
    }

    /// 行を組むときに作る読む型をすべて既定の値で作り、項目ごとに値を当てた場所を集める。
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

    /// プレビューの行を上から順に見て、示せる最初の行と、その行の座標での枠を返す。
    public func locate(in rows: [AppearancePreviewFrames]) -> (row: Int, rects: [CGRect], style: Style)? {
        if case .firstOf(let candidates) = self {
            return candidates.lazy.compactMap { $0.locate(in: rows) }.first
        }
        if case .firstPart(let parts) = self {
            return parts.lazy.compactMap { AppearanceHighlight.part($0).locate(in: rows) }.first
        }
        // 並びの先の場所（じかに読む部品が値を当てる場所）が見つかる行を選び、その行の中のほかの場所も一緒に示す。
        // 行ごとに試すと、従って読む部品（光と同じ色で描くアクションバーなど）だけが出ている上の行を選び、じかに読む部品を示せないため。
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

    /// 示す場所の描き方。
    public enum Style {
        /// 部品の少し外側に枠を引き、中の部品を隠さない。部品の大きさや文字を変える項目に使う。
        case enclose
        /// その場所を塗る。gapや余白のように、塗る場所に部品がない項目に使う。
        case fill
        /// その場所に斜線の網をかける。レイアウトのコンテナの間隔に使う。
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

    /// 枠の内側の余白の帯。上下左右の4つ。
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

    /// 枠のradiusが効く、四隅の正方形。
    public static func cornerSquares(of rect: CGRect, radius: CGFloat) -> [CGRect] {
        let side = min(radius, rect.width / 2, rect.height / 2)
        return [
            CGRect(x: rect.minX, y: rect.minY, width: side, height: side),
            CGRect(x: rect.maxX - side, y: rect.minY, width: side, height: side),
            CGRect(x: rect.minX, y: rect.maxY - side, width: side, height: side),
            CGRect(x: rect.maxX - side, y: rect.maxY - side, width: side, height: side),
        ]
    }

    /// 並んだ枠のうち、隣り合うもののあいだの帯。サムネイル同士や選択肢同士のgapを示すのに使う。
    /// 右か下にある枠のうち、いちばん近いものだけを隣とみなす。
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

    /// `start`から`end`までの帯。細すぎるときは、真ん中を中心に`minimumGapThickness`まで広げる。
    private static func band(from start: CGFloat, to end: CGFloat, make: (CGFloat, CGFloat) -> CGRect) -> CGRect {
        let thickness = end - start
        guard thickness < minimumGapThickness else { return make(start, thickness) }
        let center = (start + end) / 2
        return make(center - minimumGapThickness / 2, minimumGapThickness)
    }
}
