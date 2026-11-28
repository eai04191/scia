public import CoreGraphics

/// 「外観」の「投稿」の見本の拡大と移動の計算。決まりはdocs/appearance.mdの「拡大と移動」と「見本の場所の高さ」にある。
/// 見本の位置は、見本の左上が見本の場所のどこにあるか（`origin`）と倍率（`scale`）で表す。
public struct AppearancePreviewZoom: Equatable, Sendable {
    public var scale: CGFloat
    public var origin: CGPoint

    public init(scale: CGFloat, origin: CGPoint) {
        self.scale = scale
        self.origin = origin
    }

    /// 全体を表示する倍率。等倍より大きくはしない。上下に`margin`ずつ空ける。
    /// `labelSpace`は、見本の外側に置くグリッドの見出しの場所。左右にその幅ずつ、上下にその高さか`margin`の大きいほうずつ空ける。
    public static func fitScale(content: CGSize, viewport: CGSize, margin: CGFloat, labelSpace: CGSize = .zero) -> CGFloat {
        guard content.width > 0, content.height > 0 else { return 1 }
        let height = max(viewport.height - max(margin, labelSpace.height) * 2, 1) / content.height
        let width = max(viewport.width - labelSpace.width * 2, 1) / content.width
        return min(1, height, width)
    }

    /// 全体の表示。見本を上下左右の真ん中に置く。
    public static func fitted(content: CGSize, viewport: CGSize, margin: CGFloat, labelSpace: CGSize = .zero) -> AppearancePreviewZoom {
        let scale = fitScale(content: content, viewport: viewport, margin: margin, labelSpace: labelSpace)
        return AppearancePreviewZoom(scale: scale, origin: CGPoint(x: (viewport.width - content.width * scale) / 2, y: (viewport.height - content.height * scale) / 2))
    }

    /// 見本の`point`（見本の座標）が見本の場所に出る位置。
    public func position(of point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }

    /// 見本の場所の`position`に出ている、見本の座標の点。
    public func point(at position: CGPoint) -> CGPoint {
        CGPoint(x: (position.x - origin.x) / scale, y: (position.y - origin.y) / scale)
    }

    /// 倍率を変えずに、見本の`rect`（見本の座標）が見本の場所に入るまで、最短の距離だけ動かした位置。入っていれば動かさない。
    /// `rect`が見本の場所より大きければ、左上を見せる。見本の場所の縁から`margin`だけ内側に入れる。
    public func revealing(_ rect: CGRect, viewport: CGSize, margin: CGFloat) -> AppearancePreviewZoom {
        let shown = CGRect(origin: position(of: rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
        func shift(start: CGFloat, length: CGFloat, span: CGFloat) -> CGFloat {
            if length > span - margin * 2 || start < margin { return margin - start }
            if start + length > span - margin { return span - margin - (start + length) }
            return 0
        }
        var moved = self
        moved.origin.x += shift(start: shown.minX, length: shown.width, span: viewport.width)
        moved.origin.y += shift(start: shown.minY, length: shown.height, span: viewport.height)
        return moved
    }

    /// 見本の場所の大きさが`old`から`new`に変わったときに、倍率と、真ん中に見えていた点を保つ位置。
    public func keepingCenter(from old: CGSize, to new: CGSize) -> AppearancePreviewZoom {
        let center = point(at: CGPoint(x: old.width / 2, y: old.height / 2))
        return AppearancePreviewZoom(scale: scale, origin: CGPoint(x: new.width / 2 - center.x * scale, y: new.height / 2 - center.y * scale))
    }

    /// 見本の高さが変わったときに、真ん中に見えていた見本の点を保つ位置。強調する場所のない変更に使う。
    public func keepingCenterPoint(_ center: CGPoint, viewport: CGSize) -> AppearancePreviewZoom {
        AppearancePreviewZoom(scale: scale, origin: CGPoint(x: viewport.width / 2 - center.x * scale, y: viewport.height / 2 - center.y * scale))
    }
}

/// 見本のガイド線の色の選び方。決まりはdocs/appearance.mdの「ガイド線」にある。
public enum AppearanceGuidePalette {
    /// 候補の色相（0〜1）から、アクセントカラーの色相と`minimumDistance`以上離れたものを、候補の順に`count`個選び、その番号を返す。
    /// アクセントカラーの彩度が`saturationThreshold`より低ければ（灰色に近ければ）、色相で紛れないので外さない。足りなければ、離れたものだけを返す。
    public static func indices(candidateHues: [CGFloat], accentHue: CGFloat, accentSaturation: CGFloat, count: Int, minimumDistance: CGFloat = 0.1, saturationThreshold: CGFloat = 0.2) -> [Int] {
        let kept = candidateHues.indices.filter { index in
            guard accentSaturation >= saturationThreshold else { return true }
            let difference = abs(candidateHues[index] - accentHue).truncatingRemainder(dividingBy: 1)
            return min(difference, 1 - difference) >= minimumDistance
        }
        return Array(kept.prefix(count))
    }
}
