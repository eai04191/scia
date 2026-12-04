import ImageIO
import SciaCore
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct PreviewImagesTests {
    /// サンプル画像は通信レイヤーを通さずに読み込む。通信レイヤーはhttpとhttps以外を扱わず、Releaseビルドには`file:`を読み込む仕組みもないため、
    /// ファイルURLを渡すと、Releaseビルドでのみ灰色の四角のまま表示されなかった。
    @Test(arguments: ["avatar", "card-light", "card-dark"])
    func loadsWithoutNetwork(name: String) async throws {
        let url = try #require(Self.url(named: name))
        #expect(!url.isFileURL)
        #expect(url.scheme != "http" && url.scheme != "https")
        let data = try await AppDependencies.imageData(from: url)
        #expect(UIImage(data: data) != nil)
    }

    /// サンプルのアバターと絵文字画像は、四隅まで不透明。アバターの形状や角丸でクリッピングするときも、クリッピングされない絵文字でも、元のアバターの角丸部分の透過が見えないようにするため。
    @Test func avatarCornersAreOpaque() async throws {
        let url = try #require(PreviewImages.avatarURL())
        let data = try await AppDependencies.imageData(from: url)
        let image = try #require(UIImage(data: data)?.cgImage)
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context != nil
        }
        try #require(drawn)
        for (x, y) in [(0, 0), (width - 1, 0), (0, height - 1), (width - 1, height - 1)] {
            #expect(pixels[(y * width + x) * 4 + 3] == 255, "(\(x), \(y))が透過しています")
        }
    }

    /// サンプルのアニメーションアバターの各フレームの再生時間は、すべて1/100秒単位で割り切れる。アバターの再生（`AvatarImageStore`）は1/100秒に丸め、絵文字の再生は丸めないため、割り切れないとアバターだけ速く動く。
    @Test func animatedAvatarFrameDurationsAreWholeCentiseconds() async throws {
        let url = try #require(await PreviewImages.animatedAvatarWhenReady())
        let data = try await AppDependencies.imageData(from: url)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let count = CGImageSourceGetCount(source)
        #expect(count > 1)
        for index in 0..<count {
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
            let centiseconds = AnimatedImage.frameDuration(properties) * 100
            #expect(abs(centiseconds - centiseconds.rounded()) < 0.001, "\(index)フレーム目が\(centiseconds)/100秒です")
        }
    }

    private static func url(named name: String) -> URL? {
        switch name {
        case "avatar": PreviewImages.avatarURL()
        case "card-light": PreviewImages.cardURL(for: .light)
        default: PreviewImages.cardURL(for: .dark)
        }
    }
}
