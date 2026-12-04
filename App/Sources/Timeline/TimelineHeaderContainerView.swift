import UIKit

/// タイムラインの先頭に、外部から渡されたビューを1つ配置するコンテナビュー。中のビューの制約で高さが決まる。
final class TimelineHeaderContainerView: UICollectionReusableView {
    private weak var hosted: UIView?

    func host(_ view: UIView?) {
        guard view !== hosted || view?.superview !== self else { return }
        // 同じビューが別のコンテナへ移っていれば、そちらからは外さない。
        if let hosted, hosted.superview === self {
            hosted.removeFromSuperview()
        }
        hosted = view
        guard let view else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// タイムラインはこのコンテナのサイズを測るため、内部のビューが幅に合わせて中身を再レイアウトする`systemLayoutSizeFitting`のオーバーライドを持っていても、そのままでは呼ばれない。
    /// このコンテナは内部のビューの四辺に合わせているだけなので、サイズ計算は内部のビューに委譲する。
    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        guard let hosted, hosted.superview === self else {
            return super.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontalFittingPriority, verticalFittingPriority: verticalFittingPriority)
        }
        return hosted.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontalFittingPriority, verticalFittingPriority: verticalFittingPriority)
    }

    /// 内部のビューがboundsの外にはみ出して描画している部分（ナビゲーションバーの下まで広げたヘッダー画像）でも、タップを受け付ける。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let hosted, hosted.superview === self else { return super.point(inside: point, with: event) }
        return super.point(inside: point, with: event) || hosted.point(inside: convert(point, to: hosted), with: event)
    }
}
