import Testing
import UIKit
@testable import Scia

/// 開閉の動きで下地に開ける穴の形を確かめる。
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

    /// 透明度を持たない画像は、穴を開けきるため反転した画像を作らない。
    @Test func opaqueImageHasNoInverseAlpha() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10), format: format).image { _ in }
        #expect(MediaBarLayering.inverseAlphaImage(of: image) == nil)
    }

    /// 透明な部分は下地を残すため不透明に、不透明な部分は穴にするため透明にする。
    @Test func transparentPartsBecomeOpaque() throws {
        let inverse = try #require(MediaBarLayering.inverseAlphaImage(of: halfTransparentImage()))
        #expect(try alpha(of: inverse, x: 10, y: 25) == 0)
        #expect(try alpha(of: inverse, x: 90, y: 25) == 255)
    }

    /// 下地を残す層を穴より外側へ広げても、画像の中の位置は画像を描く枠と同じところに対応付ける。広げた枠に合わせて対応付け直すと、透明な部分の境目がずれて下地が残ったり欠けたりする。
    @Test func holeFillKeepsImagePositionWhenOutset() {
        let imageFrame = CGRect(x: 10, y: 20, width: 200, height: 100)
        let fill = MediaBarLayering.holeFill(imageFrame: imageFrame, border: 0, imageSize: CGSize(width: 100, height: 50), focus: nil)
        let outset = MediaBarLayering.holeFillOutset

        #expect(fill.frame == imageFrame.insetBy(dx: -outset, dy: -outset))
        // 画像の左端と右端（contentsRectの0と1）が、画像を描く枠の左端と右端に来る。
        let left = fill.frame.minX + (0 - fill.contentsRect.minX) / fill.contentsRect.width * fill.frame.width
        let right = fill.frame.minX + (1 - fill.contentsRect.minX) / fill.contentsRect.width * fill.frame.width
        #expect(abs(left - imageFrame.minX) < 0.001, "画像の左端が\(left)に来ます")
        #expect(abs(right - imageFrame.maxX) < 0.001, "画像の右端が\(right)に来ます")
    }

    /// 白いフチがあれば広げない。不透明なフチが穴の縁を覆うので要らず、広げるとフチの内側に下地が重なる。
    @Test func holeFillDoesNotOutsetOverPaperBorder() {
        let imageFrame = CGRect(x: 10, y: 20, width: 200, height: 100)
        let fill = MediaBarLayering.holeFill(imageFrame: imageFrame, border: 4, imageSize: CGSize(width: 100, height: 50), focus: nil)

        #expect(fill.frame == imageFrame)
        #expect(fill.contentsRect == CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
