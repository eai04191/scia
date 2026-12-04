import UIKit

extension UIView {
    /// 表示中なら、このビューのフレームを`space`の座標で返す。大きさを0にしたコンポーネントも、位置を示せるよう、幅や高さが0のフレームを返す。
    func previewFrame(in space: UIView) -> [CGRect]? {
        guard !isHidden, window != nil || superview != nil else { return nil }
        return [convert(bounds, to: space)]
    }
}

extension UIImageView {
    /// 表示中なら、制約の基準となるフレーム（alignment rect）を`space`の座標で返す。SF Symbolsのアイコンは、シンボルによってフレームの外側に描かれる余白があり、
    /// ビューのフレームで測ると、制約で指定した間隔より狭く計測されるため、アイコンのフレームはこちらで測る。
    func previewAlignmentFrame(in space: UIView) -> [CGRect]? {
        guard !isHidden, window != nil || superview != nil else { return nil }
        return [convert(alignmentRect(forFrame: bounds), to: space)]
    }
}
