import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct FocusCroppedImageViewTests {
    /// タッチイベントを背後に透過する。ビューアのアニメーション用コピーは開く途中もページより手前にあるため、タッチを受けると左右スワイプがページに届かない。
    @Test func passesTouchesThrough() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let view = FocusCroppedImageView(frame: container.bounds)
        view.image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10)).image { _ in }
        container.addSubview(view)

        #expect(container.hitTest(CGPoint(x: 50, y: 50), with: nil) === container)
    }

    /// フォーカス位置に合わせて内部の画像をオフセットし、枠外をクリップする。
    @Test func shiftsImageToFocus() throws {
        let view = FocusCroppedImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { _ in }
        view.focus = MediaFocus(x: -0.25, y: 0)
        view.layoutIfNeeded()

        let imageView = try #require(view.subviews.first { $0 is UIImageView })
        #expect(view.clipsToBounds)
        #expect(imageView.frame == CGRect(x: -25, y: 0, width: 200, height: 100))
    }

    /// クロスフェードで入れ替えると、前の画像のコピーを内部画像全体に重ねて残す。アニメーションなしで即座に切り替えるときは、フェード途中のコピーも取り除く。
    @Test func crossfadeKeepsPreviousImageOverNewOne() throws {
        let view = FocusCroppedImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let placeholder = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10)).image { _ in }
        let original = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { _ in }
        view.image = placeholder
        view.layoutIfNeeded()
        let imageView = try #require(view.subviews.first { $0 is UIImageView } as? UIImageView)
        #expect(imageView.subviews.isEmpty)

        view.setImage(original, crossfadeDuration: 0.15)
        view.layoutIfNeeded()

        #expect(view.lastCrossfadeDuration == 0.15)
        let copy = try #require(imageView.subviews.first as? UIImageView)
        #expect(copy.image === placeholder)
        #expect(copy.frame == imageView.bounds)

        // クロスフェード途中にアニメーションなしで差し替えたら、前の画像のコピーを残さない。残すと、別の画像の手前に前の画像が重なって見える。
        view.image = placeholder
        #expect(view.lastCrossfadeDuration == 0)
        #expect(imageView.subviews.isEmpty)
    }

    /// 細部が増えた画像へ差し替えても、前の画像から入れ替えている途中のクロスフェードは続ける。引っ越したアカウントのアバターの色を抜いた画像から、ビューアの元の画像へ入れ替える途中に、元の画像が届いたときの経路。
    @Test func replacingKeepingFadeContinuesCrossfade() throws {
        let view = FocusCroppedImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let source = Self.image()
        let preview = Self.image()
        let full = Self.image()
        view.image = source
        view.setImage(preview, crossfadeDuration: 1)

        view.replaceImageKeepingFade(full)

        #expect(view.image === full)
        let fading = try #require(Self.imageView(of: view).fadingImage)
        #expect(fading.image === source)
    }

    /// 別の複製へコピーすると、入れ替えている途中の前の画像も、同じ不透明度からコピーする。開く途中にバーの奥へ置く複製が、入れ替え先の画像だけを描いて、起点の画像が1フレームで消えないようにする。
    @Test func showImageOfCopiesCrossfadeInProgress() throws {
        let morph = FocusCroppedImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let source = Self.image()
        let target = Self.image()
        morph.image = source
        morph.setImage(target, crossfadeDuration: 1)

        let copy = FocusCroppedImageView(frame: morph.bounds)
        copy.showImage(of: morph)

        #expect(copy.image === target)
        let fading = try #require(Self.imageView(of: copy).fadingImage)
        #expect(fading.image === source)
        #expect(fading.alpha == 1)
        #expect(fading.remaining == 1)
    }

    /// 入れ替えていない複製をコピーするときは、前の画像を重ねない。
    @Test func showImageOfWithoutCrossfadeDrawsOnlyImage() throws {
        let morph = FocusCroppedImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let image = Self.image()
        morph.image = image

        let copy = FocusCroppedImageView(frame: morph.bounds)
        copy.showImage(of: morph)

        #expect(copy.image === image)
        #expect(try Self.imageView(of: copy).fadingImage == nil)
    }

    /// 重ねた表示に透明な部分のあるサムネイルも入っていれば、サムネイルの不透明度が1になったところで、中の画像を見せない。
    /// サムネイルの透明な部分から見えたままにすると、複製を外したところで急に消えるため。
    @Test(arguments: [(hasTransparentThumbnail: true, alpha: 0.5, showsImage: true), (true, 1, false), (false, 1, true)])
    func transparentThumbnailHidesImage(hasTransparentThumbnail: Bool, alpha: CGFloat, showsImage: Bool) throws {
        let bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        let view = FocusCroppedImageView(frame: bounds)
        view.image = Self.image(filling: bounds)
        // 左半分だけが不透明なサムネイル。
        let decoration = MediaDecorationCopy(frame: bounds, hasTransparentThumbnail: hasTransparentThumbnail)
        decoration.addSubview(UIImageView(image: Self.image(filling: CGRect(x: 0, y: 0, width: 10, height: 20))))
        view.addSubview(decoration)

        view.setDecorationAlpha(alpha, of: decoration)

        view.layoutIfNeeded()
        #expect(try Self.opacity(of: view, at: CGPoint(x: 5, y: 10)) == 1)
        #expect(try Self.opacity(of: view, at: CGPoint(x: 15, y: 10)) == (showsImage ? 1 : 0))
    }

    /// 動画とGIFのサムネイル。
    enum Thumbnail: CaseIterable {
        /// 不透明度を持たない形式。動画のサムネイル。
        case withoutAlpha
        /// 不透明度を持つ形式で、画素はすべて不透明。サーバーは、透明な部分のないGIFのサムネイルもこの形式で作る。
        case opaqueWithAlpha
        /// 右半分が透明。
        case transparent

        /// タイムラインと同じ読み方で、縮小してデコードした画像。
        func image() async throws -> UIImage {
            let bounds = CGRect(x: 0, y: 0, width: 333, height: 187)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = self == .withoutAlpha
            let data = UIGraphicsImageRenderer(size: bounds.size, format: format).pngData { context in
                UIColor.blue.setFill()
                context.fill(self == .transparent ? bounds.divided(atDistance: 166, from: .minXEdge).slice : bounds)
            }
            let decoded = try #require(await ImageDecoder.thumbnail(of: data, maxPixelSize: 200, dynamicRange: .high))
            let hasNoAlpha = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(decoded.alphaInfo)
            try #require(hasNoAlpha == (self == .withoutAlpha))
            return UIImage(cgImage: decoded)
        }
    }

    /// サムネイルを重ねて入れ替える途中でも、サムネイルに透明な部分がなければ、奥が透けないよう中の画像を薄くしない。
    /// 透明な部分があれば、サムネイルが不透明になったところで中の画像を見せない。
    @Test(.scratch, arguments: Thumbnail.allCases)
    func imageIsHiddenOnlyUnderTransparentThumbnail(thumbnail: Thumbnail) async throws {
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 0, y: 0, width: 160, height: 90)
        tile.applyLocal(thumbnail: try await thumbnail.image(), kind: .gifv, description: "")
        tile.layoutIfNeeded()
        let view = FocusCroppedImageView(frame: tile.bounds)
        view.image = Self.image(filling: CGRect(x: 0, y: 0, width: 20, height: 20))
        let decoration = tile.makeDecorationCopy()
        view.addSubview(decoration)

        view.setDecorationAlpha(thumbnail == .transparent ? 1 : 0.95, of: decoration)

        view.layoutIfNeeded()
        let left = try Self.opacity(of: view, at: CGPoint(x: 40, y: 20))
        let right = try Self.opacity(of: view, at: CGPoint(x: 120, y: 20))
        #expect(left > 0.99)
        #expect(thumbnail == .transparent ? right == 0 : right > 0.99)
    }

    /// `view`を描いたときの、`point`の不透明度。
    private static func opacity(of view: UIView, at point: CGPoint) throws -> CGFloat {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = try #require(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: -point.x, y: -point.y)
        view.layer.render(in: context)
        return CGFloat(pixel[3]) / 255
    }

    /// `rect`だけを塗った画像。
    private static func image(filling rect: CGRect) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.red.setFill()
            context.fill(rect)
        }
    }

    private static func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in }
    }

    private static func imageView(of view: FocusCroppedImageView) throws -> UIImageView {
        try #require(view.subviews.first { ($0 as? UIImageView)?.image === view.image } as? UIImageView)
    }
}
