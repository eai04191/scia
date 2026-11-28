import SciaCore
import UIKit

/// ユーザーのアバターを、メニューなどのアイコンの代わりに置く画像にする。
enum AvatarIcon {
    /// メニューのアイコンの一辺。Dynamic Typeの本文の大きさに合わせる。
    static var menuSide: CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: 22)
    }

    /// アバターを、一辺`side`の正方形でタイムラインと同じ形と縁取りで切り抜き、元の色のまま描く。動くアバターは先頭のコマで止める。
    @MainActor
    static func image(_ avatar: UIImage, side: CGFloat, appearance: AvatarAppearance) -> UIImage? {
        let shape = appearance.shape
        let image = avatar.images?.first ?? avatar
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let scale = max(side / image.size.width, side / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        let mask = shapeImage(size: bounds.size, cornerRadius: shape.cornerRadius(side: side), format: format)
        let shaped = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
            mask.draw(in: bounds, blendMode: .destinationIn, alpha: 1)
        }
        return (appearance.showsBorder ? bordered(shaped, cornerRadius: shape.cornerRadius(side: side)) : shaped).withRenderingMode(.alwaysOriginal)
    }

    /// `image`の縁に、`AvatarView`と同じ細い線（区切り線の色、1ピクセル）を引く。角の曲線を層と同じにするため、層の枠線に描かせる（`shapeImage`）。
    /// 線の色はライトモードとダークモードで違い、画像に描き込むとモードが変わっても描き直されないので、両方を描いて、表示する側のモードで選ばせる。
    @MainActor
    static func bordered(_ image: UIImage, cornerRadius: CGFloat) -> UIImage {
        let bounds = CGRect(origin: .zero, size: image.size)
        let asset = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection { traits in
                traits.userInterfaceStyle = style
                traits.displayScale = image.scale
            }
            let format = UIGraphicsImageRendererFormat(for: traits)
            format.opaque = false
            let border = CALayer()
            border.bounds = bounds
            border.borderWidth = 1 / max(image.scale, 1)
            border.borderColor = UIColor.separator.resolvedColor(with: traits).cgColor
            border.cornerRadius = cornerRadius
            border.cornerCurve = .continuous
            let drawn = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
                image.draw(in: bounds)
                border.render(in: context.cgContext)
            }.withRenderingMode(.alwaysOriginal)
            asset.register(drawn, with: traits)
        }
        return asset.image(with: UITraitCollection(displayScale: image.scale))
    }

    /// 角の丸い四角を不透明に塗った画像。`AvatarView`の層と同じ角の曲線（`.continuous`）で描くため、層に描かせる。
    /// `UIBezierPath(roundedRect:cornerRadius:)`は丸みが一辺の0.35ほどを超えると円になり、`CGPath`の円弧はどの丸みでも層の角と形が違うため、輪郭の線では描かない。
    static func shapeImage(size: CGSize, cornerRadius: CGFloat, format: UIGraphicsImageRendererFormat) -> UIImage {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.backgroundColor = UIColor.black.cgColor
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            layer.render(in: context.cgContext)
        }
    }
}

extension AvatarShape {
    /// 一辺が`side`のアバターの角の半径。
    func cornerRadius(side: CGFloat) -> CGFloat {
        CGFloat(cornerRadius(side: Double(side)))
    }
}
