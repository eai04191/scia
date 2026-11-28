import Foundation
import SciaCore
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct AvatarViewTests {
    private let url = URL(string: "https://example.social/avatar.gif")

    /// 視差効果を減らす設定や、アニメーション画像を自動再生しない設定では、アバターの設定で動かすことにしていても動かさない。
    @Test func animatedAvatarStaysStillWhenTheDeviceAsksForNoAnimatedImages() throws {
        let url = try #require(url)
        #expect(!AvatarView.key(url: url, animates: true, side: 40, scale: 2, playsAnimatedImages: false).animates)
        #expect(AvatarView.key(url: url, animates: true, side: 40, scale: 2, playsAnimatedImages: true).animates)
        #expect(!AvatarView.key(url: url, animates: false, side: 40, scale: 2, playsAnimatedImages: true).animates)
    }

    /// 表示している間に端末の設定が変わったら、動かすかどうかを決め直して再読み込みする。
    @Test func displayedAvatarFollowsTheDeviceSettingWhenItChanges() throws {
        var plays = true
        let view = AvatarView(store: AvatarImageStore { _ in Data() }, playsAnimatedImages: { plays })
        view.frame = CGRect(x: 0, y: 0, width: 40, height: 40)
        view.apply(AvatarView.Content(url: url, appearance: AvatarAppearance(shape: .circle, showsBorder: true, animates: true), animates: true))
        #expect(view.loadingKey?.animates == true)

        plays = false
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)

        #expect(view.loadingKey?.animates == false)
    }

    /// メニューやタブに置く切り抜いたアバターは、タイムラインのアバターと同じ角で描く。`UIBezierPath(roundedRect:cornerRadius:)`は角の丸さが0.35ほどを超えると円になり、円弧の輪郭はどの角の丸さでも層の角と形が違う。
    @Test(arguments: [0.2, 0.35, 0.45])
    func cutIconHasTheSameCornersAsTheView(ratio: Double) throws {
        let side: CGFloat = 60
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let shape = AvatarShape(cornerRatio: ratio)
        let square = UIGraphicsImageRenderer(bounds: bounds).image { context in
            UIColor.black.setFill()
            context.fill(bounds)
        }
        let icon = try #require(AvatarIcon.image(square, side: side, appearance: AvatarAppearance(shape: shape, showsBorder: false, animates: false)))
        let view = AvatarView(store: AvatarImageStore { _ in Data() }, playsAnimatedImages: { false })
        view.frame = bounds
        view.apply(AvatarView.Content(url: nil, appearance: AvatarAppearance(shape: shape, showsBorder: true, animates: false), animates: false))
        view.layoutIfNeeded()
        // 形だけを比べるため、地の色と縁の線を外す。
        view.backgroundColor = .black
        view.layer.borderWidth = 0

        let fromView = try Self.alphas(scale: icon.scale, side: side) { view.layer.render(in: $0) }
        let fromIcon = try Self.alphas(scale: icon.scale, side: side) { _ in icon.draw(in: bounds) }
        let differing = zip(fromView, fromIcon).filter { abs(Int($0) - Int($1)) > 16 }.count
        #expect(differing == 0)
    }

    private static func alphas(scale: CGFloat, side: CGFloat, draw: (CGContext) -> Void) throws -> [UInt8] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let image = try #require(UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { draw($0.cgContext) }.cgImage)
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
    }
}
