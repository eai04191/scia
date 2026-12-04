public import CoreGraphics
import Foundation

/// 重ねた写真を、一辺`side`の正方形の中に、回転させた写真の角まで含めて収めるサイズと位置。タイムラインで本文の右に添付ファイルを表示するときに使う。
///
/// 写真を大きくするとオフセット量も同じ比率で大きくなるよう、オフセット量は写真の一辺に対する割合で受け取る。
/// 写真のサイズに比例して重なり全体が大きくなるので、一辺1の写真で重なり全体の幅と高さを測り、長辺が`side`に一致するまで拡大する。
public struct PhotoStackFit: Equatable, Sendable {
    /// 写真の一辺の長さ（枠線を含む）。
    public let photoSide: CGFloat
    /// 1枚目の写真の中心座標。正方形の左上を原点とする。重なり全体を正方形の中央に配置する。
    public let frontCenter: CGPoint

    /// - Parameters:
    ///   - placements: 1枚目から順の配置設定。オフセット量は写真の一辺に対する割合。1枚目のオフセット量は使わない。縮小した写真は縮小後のサイズで収める。
    ///   - count: 表示する写真の枚数。`placements`の要素数を超える分は使わない。
    public init(placements: [PhotoStackPlacement], count: Int, side: CGFloat) {
        let side = max(side, 0)
        let shown = placements.prefix(max(count, 1)).enumerated().map { index, placement in
            (x: index == 0 ? 0 : placement.offsetX, y: index == 0 ? 0 : placement.offsetY, reach: Self.reach(rotation: placement.rotation) * placement.scale)
        }
        let minX = shown.map { $0.x - $0.reach }.min() ?? -0.5
        let maxX = shown.map { $0.x + $0.reach }.max() ?? 0.5
        let minY = shown.map { $0.y - $0.reach }.min() ?? -0.5
        let maxY = shown.map { $0.y + $0.reach }.max() ?? 0.5
        let width = maxX - minX
        let height = maxY - minY
        let photoSide = side / max(width, height)
        self.photoSide = photoSide
        frontCenter = CGPoint(
            x: (side - width * photoSide) / 2 - minX * photoSide,
            y: (side - height * photoSide) / 2 - minY * photoSide
        )
    }

    /// 一辺1の写真を`rotation`度回転させたときの、中心から左右（上下も同様）の端までの長さ。
    private static func reach(rotation: Double) -> Double {
        let radians = rotation * .pi / 180
        return 0.5 * (abs(cos(radians)) + abs(sin(radians)))
    }
}
