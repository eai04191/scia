public import CoreGraphics
import Foundation

/// トリミング画面で、枠内に見えている画像の範囲。スクロールビューのズーム倍率と位置から決まる。
/// ピンチとドラッグを使えないVoiceOverで、1段階ずつ拡大縮小し、範囲を上下左右へ移動するために使う。
/// 枠はスクロールビューの表示領域内の位置で、枠外の余白は`contentInset`で空けている前提とする。
public struct CropViewport: Equatable, Sendable {
    public enum Direction: CaseIterable, Sendable {
        case up, down, left, right

        public var actionName: String {
            switch self {
            case .up: String(localized: "範囲を上へ", bundle: .module, comment: "操作の名前。範囲がどちらへ動くかで記述する。")
            case .down: String(localized: "範囲を下へ", bundle: .module, comment: "操作の名前。範囲がどちらへ動くかで記述する。")
            case .left: String(localized: "範囲を左へ", bundle: .module, comment: "操作の名前。範囲がどちらへ動くかで記述する。")
            case .right: String(localized: "範囲を右へ", bundle: .module, comment: "操作の名前。範囲がどちらへ動くかで記述する。")
            }
        }
    }

    /// 1段階の拡大縮小の倍率。
    public static let zoomStep: CGFloat = 1.25
    /// 1段階で移動する量の、枠の幅または高さに対する割合。
    public static let moveFraction: CGFloat = 0.2

    public let box: CGRect
    public let imageSize: CGSize
    public let zoomScale: CGFloat
    public let contentOffset: CGPoint
    public let minimumZoomScale: CGFloat
    public let maximumZoomScale: CGFloat

    public init(box: CGRect, imageSize: CGSize, zoomScale: CGFloat, contentOffset: CGPoint, minimumZoomScale: CGFloat, maximumZoomScale: CGFloat) {
        self.box = box
        self.imageSize = imageSize
        self.zoomScale = zoomScale
        self.contentOffset = contentOffset
        self.minimumZoomScale = minimumZoomScale
        self.maximumZoomScale = maximumZoomScale
    }

    /// 枠内に見えている範囲。画像座標系。
    public var visibleRect: CGRect {
        guard zoomScale > 0 else { return .zero }
        return CGRect(
            x: (contentOffset.x + box.minX) / zoomScale,
            y: (contentOffset.y + box.minY) / zoomScale,
            width: box.width / zoomScale,
            height: box.height / zoomScale
        )
    }

    /// 枠の中央に見えている画像上の点。
    public var centerInImage: CGPoint {
        CGPoint(x: visibleRect.midX, y: visibleRect.midY)
    }

    /// 倍率を`factor`倍にした範囲。枠の中央に見えている点を動かさず、上限と下限でクランプする。変化しなければnil。
    public func zoomed(by factor: CGFloat) -> CropViewport? {
        let scale = min(max(zoomScale * factor, minimumZoomScale), maximumZoomScale)
        guard abs(scale - zoomScale) > 0.0001 else { return nil }
        let center = centerInImage
        return with(zoomScale: scale, contentOffset: CGPoint(x: center.x * scale - box.midX, y: center.y * scale - box.midY))
    }

    /// 範囲を`direction`へ1段階移動した範囲。画像の端で止める。移動しなければnil。
    public func moved(_ direction: Direction) -> CropViewport? {
        let dx = box.width * Self.moveFraction, dy = box.height * Self.moveFraction
        let offset = switch direction {
        case .up: CGPoint(x: contentOffset.x, y: contentOffset.y - dy)
        case .down: CGPoint(x: contentOffset.x, y: contentOffset.y + dy)
        case .left: CGPoint(x: contentOffset.x - dx, y: contentOffset.y)
        case .right: CGPoint(x: contentOffset.x + dx, y: contentOffset.y)
        }
        let moved = with(zoomScale: zoomScale, contentOffset: offset)
        guard abs(moved.contentOffset.x - contentOffset.x) > 0.0001 || abs(moved.contentOffset.y - contentOffset.y) > 0.0001 else { return nil }
        return moved
    }

    public var accessibilityValue: String {
        let zoom = minimumZoomScale > 0 ? Int((zoomScale / minimumZoomScale * 100).rounded()) : 100
        let center = centerInImage
        let x = imageSize.width > 0 ? Int((center.x / imageSize.width * 100).rounded()) : 50
        let y = imageSize.height > 0 ? Int((center.y / imageSize.height * 100).rounded()) : 50
        return String(localized: "拡大\(zoom)%、横\(x)%、縦\(y)%", bundle: .module, comment: "読み上げ用の値。最小倍率からの拡大率と、範囲の中央の位置を画像の幅・高さに対する割合で表す。")
    }

    /// 倍率と位置を変更し、画像が枠の外に出ないよう位置を画像内に収めた範囲。
    private func with(zoomScale scale: CGFloat, contentOffset offset: CGPoint) -> CropViewport {
        let minX = -box.minX, maxX = max(imageSize.width * scale - box.maxX, minX)
        let minY = -box.minY, maxY = max(imageSize.height * scale - box.maxY, minY)
        return CropViewport(
            box: box,
            imageSize: imageSize,
            zoomScale: scale,
            contentOffset: CGPoint(x: min(max(offset.x, minX), maxX), y: min(max(offset.y, minY), maxY)),
            minimumZoomScale: minimumZoomScale,
            maximumZoomScale: maximumZoomScale
        )
    }
}
