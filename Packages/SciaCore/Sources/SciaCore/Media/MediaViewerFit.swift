public import CoreGraphics

/// 添付ファイルのビューアで、画像や動画を画面に収めるサイズと配置位置。
/// 画面に収めるときは、画面端の回避領域（アイランドなど）にかからないようにする。拡大して画面より大きくなったら、回避領域にも描画する。
public enum MediaViewerFit {
    /// コンテンツを画面に収めるときに、画面の各辺から避ける幅。
    public struct Edges: Equatable, Sendable {
        public var top: CGFloat
        public var left: CGFloat
        public var bottom: CGFloat
        public var right: CGFloat

        public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
            self.top = top
            self.left = left
            self.bottom = bottom
            self.right = right
        }

        public static let zero = Edges()
    }

    /// `contentSize`のコンテンツを画面に収めるときに避ける各辺の幅。`regions`は画面を覆う領域（アイランド、カメラ、ステータスバーなど）で、画面座標系で表す。
    /// 収めたコンテンツがかかる領域だけを避け、かからない領域は避けない。iPhone Duoの右上のステータスバー領域のように辺の一部だけを覆う領域で、
    /// かからない横長や縦長の画像まで縮小しないようにするため。
    /// かかる領域については、上下左右のどの辺から避けるかを、コンテンツが最も大きく残る辺にする（同じ倍率なら、失われる画面領域が小さい辺を選ぶ）。
    /// 避けたあとに別の領域にかかる場合は続けて避ける。重なる領域は1つに統合してから選ぶ。
    public static func edges(for contentSize: CGSize, avoiding regions: [CGRect], in boundsSize: CGSize) -> Edges {
        let bounds = CGRect(origin: .zero, size: boundsSize)
        guard contentSize.width > 0, contentSize.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let rects = merged(regions.map { $0.intersection(bounds) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 })
        var edges = Edges.zero
        for _ in rects {
            let fitted = frame(contentSize: contentSize, in: boundsSize, avoiding: edges)
            guard let rect = rects.first(where: { $0.intersection(fitted).width > 0.001 && $0.intersection(fitted).height > 0.001 }) else { break }
            var top = edges, bottom = edges, left = edges, right = edges
            top.top = max(edges.top, rect.maxY)
            bottom.bottom = max(edges.bottom, bounds.height - rect.minY)
            left.left = max(edges.left, rect.maxX)
            right.right = max(edges.right, bounds.width - rect.minX)
            let candidates = [
                (edges: bottom, lost: (bounds.height - rect.minY) * bounds.width),
                (edges: left, lost: rect.maxX * bounds.height),
                (edges: right, lost: (bounds.width - rect.minX) * bounds.height),
            ]
            edges = candidates.reduce((edges: top, lost: rect.maxY * bounds.width)) { best, candidate in
                let bestScale = scale(contentSize: contentSize, in: boundsSize, avoiding: best.edges)
                let candidateScale = scale(contentSize: contentSize, in: boundsSize, avoiding: candidate.edges)
                if abs(candidateScale - bestScale) > 0.0001 {
                    return candidateScale > bestScale ? candidate : best
                }
                return candidate.lost < best.lost ? candidate : best
            }.edges
        }
        return edges
    }

    /// 重なる矩形を、両方をすべて含む1つの矩形に統合する。統合した矩形がほかの矩形と重なる場合も、続けて統合する。
    private static func merged(_ rects: [CGRect]) -> [CGRect] {
        var result: [CGRect] = []
        for rect in rects {
            var current = rect
            while let index = result.firstIndex(where: { $0.intersects(current) }) {
                current = current.union(result.remove(at: index))
            }
            result.append(current)
        }
        return result
    }

    /// 縦横比を保って、回避領域を除いた範囲に収める倍率。
    public static func scale(contentSize: CGSize, in boundsSize: CGSize, avoiding edges: Edges) -> CGFloat {
        let width = max(boundsSize.width - edges.left - edges.right, 0)
        let height = max(boundsSize.height - edges.top - edges.bottom, 0)
        return min(width / contentSize.width, height / contentSize.height)
    }

    /// 画面に収めた表示領域（画面座標系）。
    public static func frame(contentSize: CGSize, in boundsSize: CGSize, avoiding edges: Edges) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0 else { return CGRect(origin: .zero, size: boundsSize) }
        let scale = scale(contentSize: contentSize, in: boundsSize, avoiding: edges)
        let size = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
        let margins = margins(contentSize: size, in: boundsSize, avoiding: edges)
        return CGRect(origin: CGPoint(x: margins.left, y: margins.top), size: size)
    }

    /// 画面より小さいコンテンツにおける、各辺から画面端までの余白。スクロールビューの`contentInset`に使う。
    /// 回避領域を除いた範囲に収まる間は画面の中央に配置し、回避領域にかかる分だけずらす。
    /// 収まらないほど大きくなったら、はみ出した分を回避領域の幅の比で両側へ振り分け、拡大の途中で表示位置がジャンプしないようにする。
    public static func margins(contentSize: CGSize, in boundsSize: CGSize, avoiding edges: Edges) -> Edges {
        let horizontal = axisMargins(content: contentSize.width, bounds: boundsSize.width, start: edges.left, end: edges.right)
        let vertical = axisMargins(content: contentSize.height, bounds: boundsSize.height, start: edges.top, end: edges.bottom)
        return Edges(top: vertical.start, left: horizontal.start, bottom: vertical.end, right: horizontal.end)
    }

    private static func axisMargins(content: CGFloat, bounds: CGFloat, start: CGFloat, end: CGFloat) -> (start: CGFloat, end: CGFloat) {
        let free = bounds - content
        guard free > 0 else { return (0, 0) }
        let avoided = start + end
        let leading: CGFloat
        if free >= avoided {
            leading = min(max(free / 2, start), free - end)
        } else {
            leading = free * start / avoided
        }
        return (leading, free - leading)
    }
}
