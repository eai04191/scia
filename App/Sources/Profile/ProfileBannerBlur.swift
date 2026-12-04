import CoreImage
import SciaCore
import UIKit

/// プロフィールのヘッダー画像から生成するぼかし画像。画像上端から画面上端まで延長する領域と、ビューア表示中に元画像の領域を埋めるカバービューに使用する。
///
/// 延長部分は上端で上下反転させた画像をぼかして生成する。両者は元画像と反転画像をつなげた1枚の画像をぼかしてから切り分ける。
/// 別々にぼかすと境界で色や模様が繋がらないため。`UIBackgroundExtensionView`を使わないのも同じ理由で、
/// コンポーネント内部のぼかしをカバービューに合わせられず、中身をカバービューに差し替えると再描画が遅れてビューアを閉じ終わるときに延長領域が灰色になった。
struct ProfileBannerBlur {
    /// ビューア表示中に元画像の場所を埋める、ぼかしたカバー画像。フレームと同じアスペクト比。
    let cover: UIImage
    /// 画像の上端から延長する、反転してぼかした画像。下端が元画像の上端につながる。高さはフレームの`reflectionHeightRatio`倍。
    /// 画像の上端付近は弱くぼかし、離れるほど強くする。反転画像のため、上端付近はくっきりした元画像となめらかにつながる。
    let reflection: UIImage
    /// 全体を一様な強さでぼかした延長部分の画像。カバービューを表示している間に使用し、上端付近まで強くぼけたカバービューと境界でシームレスにつながる。
    let uniformReflection: UIImage

    /// 延長部分画像の高さの、バナーフレーム高さに対する倍率。オーバースクロールでこれを超えて伸びた領域には何も描画しない。
    static let reflectionHeightRatio: CGFloat = 4

    struct Style: Equatable {
        /// ぼかし半径（pt）。
        var blur: CGFloat
        /// 暗くする割合。0なら暗くしない。
        var dim: CGFloat
        /// 画像上端からぼかしが最大強度に達するまでの遷移距離（pt）。0なら上端から均一にぼかす。
        var seam: CGFloat
    }

    /// ぼかし処理前に縮小する際の1ピクセルあたりの長さ（pt）。上端から離れた領域は強くぼかすため、縮小しても見え方が変わらず軽量に生成できる。
    /// 上端付近はぼかしが弱いため粗さが残るが、2ptであれば3xディスプレイで1ピクセルを6×6ピクセルへ整数倍で拡大して描画できる。
    /// 実画面解像度のまま生成した場合と比較しても、上端付近の見え方の差は小さかった。
    private static let pointsPerPixel: CGFloat = 2
    @MainActor private static let context = CIContext()

    /// - Parameters:
    ///   - frameWidth: 画像を配置するフレームの幅（pt）。
    ///   - frameAspect: 画像を配置するフレームのアスペクト比（高さ÷幅）。フレーム内に表示される範囲のみを使用する。
    @MainActor
    static func make(from image: CGImage, frameWidth: CGFloat, frameAspect: CGFloat, style: Style) -> ProfileBannerBlur? {
        let workingWidth = max((frameWidth / pointsPerPixel).rounded(), 1)
        let imageSize = CGSize(width: image.width, height: image.height)
        let visible = ProfileBannerLayout.visibleRect(ofImageSized: imageSize, inFrameWithAspect: frameAspect)
        guard !visible.isEmpty else { return nil }
        // Core Imageは左下原点のため、Y座標を上下反転して合わせる。
        // 切り出し範囲と縮小後サイズはピクセル境界に揃える。端数の行が生じると半透明になり、元画像と反転画像の境界から背景が線状に透けてしまうため。
        let source = CGRect(x: visible.minX, y: imageSize.height - visible.maxY, width: visible.width, height: visible.height)
            .integral
            .intersection(CGRect(origin: .zero, size: imageSize))
        let height = max((workingWidth * frameAspect).rounded(), 1)
        let base = CIImage(cgImage: image)
            .cropped(to: source)
            .transformed(by: CGAffineTransform(translationX: -source.minX, y: -source.minY))
            .transformed(by: CGAffineTransform(scaleX: workingWidth / source.width, y: height / source.height))
        // 上端で反転させた画像を元画像の上へ連結する。
        let mirrored = base
            .transformed(by: CGAffineTransform(scaleX: 1, y: -1))
            .transformed(by: CGAffineTransform(translationX: 0, y: height * 2))
        let joined = mirrored.composited(over: base).clampedToExtent()
        let pixelsPerPoint = workingWidth / frameWidth
        // 均一ぼかしも同じフィルターで生成し、上端から離れた領域の質感を2つの画像で揃える。
        let full = CIImage(color: .white)
        let ramp = max(style.seam * pixelsPerPoint, 0.001)
        let seamMask = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: height),
            "inputColor0": CIColor.black,
            "inputPoint1": CIVector(x: 0, y: height + ramp),
            "inputColor1": CIColor.white,
        ])?.outputImage ?? full
        let blur = { (mask: CIImage) in
            dimmed(joined.applyingFilter("CIMaskedVariableBlur", parameters: [
                "inputMask": mask,
                "inputRadius": style.blur * pixelsPerPoint,
            ]), by: style.dim)
        }
        let uniform = blur(full)
        let seamed = blur(seamMask)
        let coverRect = CGRect(x: 0, y: 0, width: workingWidth, height: height)
        let reflectionRect = CGRect(x: 0, y: height, width: workingWidth, height: height * reflectionHeightRatio)
        guard let cover = context.createCGImage(uniform, from: coverRect),
              let reflection = context.createCGImage(seamed, from: reflectionRect),
              let uniformReflection = context.createCGImage(uniform, from: reflectionRect)
        else { return nil }
        return ProfileBannerBlur(
            cover: UIImage(cgImage: cover),
            reflection: UIImage(cgImage: reflection),
            uniformReflection: UIImage(cgImage: uniformReflection)
        )
    }

    private static func dimmed(_ image: CIImage, by dim: CGFloat) -> CIImage {
        guard dim > 0 else { return image }
        let keep = 1 - dim
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: keep, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: keep, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: keep, w: 0),
        ])
    }
}
