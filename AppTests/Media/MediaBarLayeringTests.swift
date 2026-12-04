import Testing
import UIKit
@testable import Scia

/// 開閉アニメーションで背景レイヤーに開けるマスク穴の形状を検証する。
@MainActor
@Suite(.failureState)
struct MediaBarLayeringTests {
    /// 左半分が不透明、右半分が透明な画像。
    private func halfTransparentImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 100, height: 50), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        }
    }

    private func alpha(of image: CGImage, x: Int, y: Int) throws -> UInt8 {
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
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel[3]
    }

    /// アルファチャンネルを持たない不透明な画像は、完全に切り抜くため反転アルファ画像を作らない。
    @Test func opaqueImageHasNoInverseAlpha() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10), format: format).image { _ in }
        #expect(MediaBarLayering.inverseAlphaImage(of: image) == nil)
    }

    /// 透明部分は背景を残すため不透明に、不透明部分は穴にするため透明に反転する。
    @Test func transparentPartsBecomeOpaque() throws {
        let inverse = try #require(MediaBarLayering.inverseAlphaImage(of: halfTransparentImage()))
        #expect(try alpha(of: inverse, x: 10, y: 25) == 0)
        #expect(try alpha(of: inverse, x: 90, y: 25) == 255)
    }

    /// 背景を残すレイヤーを穴より外側へ広げても、画像内の位置は画像描画フレームと同じ位置に対応付ける。広げたフレームに合わせて再マッピングすると、透明部分の境界がずれて背景が残ったり欠けたりする。
    @Test func holeFillKeepsImagePositionWhenOutset() {
        let imageFrame = CGRect(x: 10, y: 20, width: 200, height: 100)
        let fill = MediaBarLayering.holeFill(imageFrame: imageFrame, border: 0, imageSize: CGSize(width: 100, height: 50), focus: nil)
        let outset = MediaBarLayering.holeFillOutset

        #expect(fill.frame == imageFrame.insetBy(dx: -outset, dy: -outset))
        // 画像の左端と右端（contentsRectの0と1）が、画像描画フレームの左端と右端に一致する。
        let left = fill.frame.minX + (0 - fill.contentsRect.minX) / fill.contentsRect.width * fill.frame.width
        let right = fill.frame.minX + (1 - fill.contentsRect.minX) / fill.contentsRect.width * fill.frame.width
        #expect(abs(left - imageFrame.minX) < 0.001, "画像の左端が\(left)に来ます")
        #expect(abs(right - imageFrame.maxX) < 0.001, "画像の右端が\(right)に来ます")
    }

    /// 白いフチがあれば広げない。不透明なフチが穴の縁を覆うため不要であり、広げるとフチの内側に背景が重なってしまう。
    @Test func holeFillDoesNotOutsetOverPaperBorder() {
        let imageFrame = CGRect(x: 10, y: 20, width: 200, height: 100)
        let fill = MediaBarLayering.holeFill(imageFrame: imageFrame, border: 4, imageSize: CGSize(width: 100, height: 50), focus: nil)

        #expect(fill.frame == imageFrame)
        #expect(fill.contentsRect == CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
