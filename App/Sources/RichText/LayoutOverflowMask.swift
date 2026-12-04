import SciaCore
import UIKit

extension EmojiLabel {
    /// レイアウトでコンテナの境界からはみ出したときの表示方法`overflow`（ラベルの座標系で指定する）をマスクにし、非表示部分のリンクを無効にする（`visibleBounds`）。nilなら外す。
    func applyLayoutOverflow(_ overflow: StackLayoutOverflow?, using mask: CAGradientLayer) {
        LayoutOverflowMask.apply(overflow, to: layer, using: mask)
        visibleBounds = overflow?.visible
    }
}

/// レイアウトでコンテナの境界からはみ出した要素に、クリッピングやフェードをかけるマスク。決まりはdocs/post-layout.mdの「並べ方」にある。
enum LayoutOverflowMask {
    /// `overflow`（`layer`の座標系で指定した表示設定）を`layer`のマスクにする。nilなら外す。
    static func apply(_ overflow: StackLayoutOverflow?, to layer: CALayer, using mask: CAGradientLayer) {
        guard let overflow, layer.bounds.width > 0 else {
            if layer.mask === mask { layer.mask = nil }
            return
        }
        let width = layer.bounds.width
        let stops = overflow.stops
        CATransaction.begin()
        // セルの再利用やスクロール中に、マスクが前の位置から動いて見えないようにする。
        CATransaction.setDisableActions(true)
        mask.frame = layer.bounds
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = stops.map { UIColor.black.withAlphaComponent($0.opacity).cgColor }
        mask.locations = stops.map { NSNumber(value: Double(min(max($0.x / width, 0), 1))) }
        CATransaction.commit()
        layer.mask = mask
    }
}

/// はみ出しのマスクをかけたビュー。マスクはヒット領域を変えないので、表示範囲の外をタップしても中のビューが反応しないよう、ヒット領域も表示範囲に絞る。
final class LayoutOverflowView: UIView {
    /// 表示範囲。自身の座標系で指定する。nilなら制限しない。
    var visibleBounds: CGRect?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let visibleBounds else { return super.point(inside: point, with: event) }
        return visibleBounds.contains(point)
    }
}
