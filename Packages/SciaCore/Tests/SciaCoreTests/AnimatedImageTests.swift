import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SciaCore

struct AnimatedImageTests {
    /// 1色で塗った`size`の正方形。
    private func square(_ size: Int, gray: CGFloat) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        return try #require(context.makeImage())
    }

    /// `delays`の秒数を持つフレームを並べた、`type`のアニメーション画像データ。フレームごとに色を変える。
    private func animation(_ type: UTType, size: Int = 32, delays: [Double]) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, delays.count, nil))
        for (index, delay) in delays.enumerated() {
            let properties: [CFString: Any] = type == .gif
                ? [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]]
                : [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay, kCGImagePropertyAPNGUnclampedDelayTime: delay]]
            CGImageDestinationAddImage(destination, try square(size, gray: CGFloat(index) / CGFloat(delays.count)), properties as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test func splitsGIFIntoFramesWithTheirDurations() async throws {
        let image = try #require(await AnimatedImage.decode(animation(.gif, delays: [0.05, 0.2, 0.5]), maxPixelSize: 96))

        #expect(image.durations == [0.05, 0.2, 0.5])
        #expect(abs(image.duration - 0.75) < 0.0001)
        #expect(image.frameWidth == 32 && image.frameHeight == 32)
    }

    /// フレームは、1枚の画像に左上から行ごとに、2pxのgapを空けて並べる。5フレームなら3列2行で、`contentsRect`はそのフレームの部分だけを指す。
    @Test func arrangesFramesInSheetFromTopLeft() async throws {
        let image = try #require(await AnimatedImage.decode(animation(.gif, size: 10, delays: Array(repeating: 0.1, count: 5)), maxPixelSize: 96))

        #expect(image.columns == 3)
        #expect(image.sheet.width == 34 && image.sheet.height == 22)
        #expect(image.contentsRect(ofFrame: 0) == CGRect(x: 0, y: 0, width: 10.0 / 34, height: 10.0 / 22))
        #expect(image.contentsRect(ofFrame: 4) == CGRect(x: 12.0 / 34, y: 12.0 / 22, width: 10.0 / 34, height: 10.0 / 22))
        // フレームごとに明るさを変えて塗っているので、上の行の左端は1フレーム目、下の行の2列目は5フレーム目の明るさになる。
        let pixels = try rgba(image.sheet)
        func pixel(x: Int, y: Int) -> (gray: UInt8, alpha: UInt8) {
            let offset = (y * image.sheet.width + x) * 4
            return (pixels[offset], pixels[offset + 3])
        }
        #expect(pixel(x: 5, y: 5).gray < pixel(x: 17, y: 5).gray, "1コマ目は2コマ目より暗い")
        #expect(pixel(x: 17, y: 17).gray > pixel(x: 5, y: 17).gray, "5コマ目は4コマ目より明るい")
        #expect(pixel(x: 10, y: 5).alpha == 0 && pixel(x: 5, y: 10).alpha == 0, "コマのあいだは透明")
        #expect(pixel(x: 29, y: 17).alpha == 0, "6コマ目の場所は空いている")
        // 切り出したフレームは、シート画像の同じ位置と同じ明るさになる。
        let fifth = try rgba(try #require(image.frameImage(at: 4)))
        #expect(fifth.count == 10 * 10 * 4)
        #expect(fifth[(5 * 10 + 5) * 4] == pixel(x: 17, y: 17).gray)
    }

    /// `image`を、上の行から並べたRGBAのバイト列にする。
    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    @Test func splitsAPNGIntoFrames() async throws {
        let image = try #require(await AnimatedImage.decode(animation(.png, delays: [0.1, 0.3]), maxPixelSize: 96))

        // APNGのフレーム遅延時間は単精度浮動小数点数で持つため、誤差を許容して比較する。
        #expect(zip(image.durations, [0.1, 0.3]).allSatisfy { abs($0 - $1) < 0.0001 })
        #expect(image.frameCount == 2)
    }

    /// 0秒や0.01秒のフレームは、ブラウザと同じく0.1秒として扱う。
    @Test func treatsTooShortDelaysAsTenthOfSecond() async throws {
        let image = try #require(await AnimatedImage.decode(animation(.gif, delays: [0, 0.01, 0.02]), maxPixelSize: 96))

        #expect(image.durations == [0.1, 0.1, 0.02])
    }

    /// 0.01秒より長いフレームは、指定された長さのまま再生する。APNGはミリ秒単位で書けるので、GIFにない0.015秒のようなフレームがある。
    /// ブラウザは10ミリ秒以下だけを0.1秒にするため、60fpsで作られた絵文字の再生速度を落とさない。
    @Test func keepsDelaysLongerThanHundredthOfSecond() async throws {
        let image = try #require(await AnimatedImage.decode(animation(.png, delays: [0.015, 0.03]), maxPixelSize: 96))

        #expect(abs(image.durations[0] - 0.015) < 0.0001)
        #expect(abs(image.durations[1] - 0.03) < 0.0001)
    }

    @Test func shrinksFramesToMaxPixelSize() async throws {
        let image = try #require(await AnimatedImage.decode(animation(.gif, size: 200, delays: [0.1, 0.1]), maxPixelSize: 96))

        #expect(image.frameWidth == 96 && image.frameHeight == 96)
    }

    /// グレースケールの画像でも、シート画像はRGBAで持つので、RGBAに変換したサイズで上限を確認する。
    /// 96pxのフレームはRGBAで約36KBなので、230フレームで8MBを超える。グレースケールのままなら約2MBで、上限に収まって見える。
    @Test func grayscaleFramesAreCountedAsRGBA() async throws {
        let data = NSMutableData()
        let count = 230
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, count, nil))
        let space = CGColorSpaceCreateDeviceGray()
        for index in 0..<count {
            let context = try #require(CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(CGColor(gray: CGFloat(index % 2), alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
            let properties = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), properties)
        }
        #expect(CGImageDestinationFinalize(destination))

        #expect(await AnimatedImage.decode(data as Data, maxPixelSize: 96) == nil)
    }

    /// シート画像は、gapと空きスロットの分だけフレームの合計より大きいので、シート画像でも上限を確認する。
    /// 96pxの225フレームは、フレームの合計が約7.9MBで上限に収まるが、15列15行にgapを空けて並べると8MBを超える。
    @Test func sheetIncludingGuttersRespectsMemoryLimit() async throws {
        #expect(try await AnimatedImage.decode(animation(.gif, size: 96, delays: Array(repeating: 0.1, count: 225)), maxPixelSize: 96) == nil)
    }

    /// 既定の画像がアニメーションに含まれないAPNGは、ImageIOが最初のフレームを欠いて読むため、動かさずに静止画として描画する。
    /// 最初の`fcTL`が`IDAT`の前にある、通常のAPNGは動かす。
    @Test func separateDefaultImageAPNGIsNotAnimated() async throws {
        let normal = try animation(.png, delays: [0.1, 0.1])
        #expect(!AnimatedImage.hasSeparateDefaultImage(normal))
        #expect(await AnimatedImage.decode(normal, maxPixelSize: 96) != nil)

        // 最初の`fcTL`を`IDAT`の後ろへ動かして、既定の画像を別にした形にする。チャンクの中身とCRCは確かめないので、並べ替えるだけでよい。
        let chunks = pngChunks(normal)
        let firstControl = try #require(chunks.firstIndex { $0.type == "fcTL" })
        let control = chunks[firstControl]
        var reordered = chunks
        reordered.remove(at: firstControl)
        let imageData = try #require(reordered.firstIndex { $0.type == "IDAT" })
        reordered.insert(control, at: imageData + 1)
        let separate = Data(normal.prefix(8)) + reordered.reduce(Data()) { $0 + $1.bytes }

        #expect(AnimatedImage.hasSeparateDefaultImage(separate))
        #expect(await AnimatedImage.decode(separate, maxPixelSize: 96) == nil)
    }

    /// PNGのチャンクを、種類と、長さからCRCまでのバイト列で並べる。
    private func pngChunks(_ data: Data) -> [(type: String, bytes: Data)] {
        let bytes = [UInt8](data)
        var offset = 8
        var chunks: [(String, Data)] = []
        while offset + 8 <= bytes.count {
            let length = bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            chunks.append((String(decoding: bytes[offset + 4..<offset + 8], as: UTF8.self), Data(bytes[offset..<offset + 12 + length])))
            offset += 12 + length
        }
        return chunks
    }

    /// 1フレームの画像はアニメーションしないため、静止画として描画するようnilを返す。
    @Test func returnsNilForStillImage() async throws {
        #expect(try await AnimatedImage.decode(animation(.png, delays: [0.1]), maxPixelSize: 96) == nil)
        #expect(await AnimatedImage.decode(Data("not an image".utf8), maxPixelSize: 96) == nil)
    }

    /// 複数のページを持つTIFFは、ImageIOがページ数を画像数として返すが、アニメーション画像ではないため静止画として描画する。
    @Test func returnsNilForMultipageTIFF() async throws {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.tiff.identifier as CFString, 2, nil))
        CGImageDestinationAddImage(destination, try square(32, gray: 0), nil)
        CGImageDestinationAddImage(destination, try square(32, gray: 1), nil)
        #expect(CGImageDestinationFinalize(destination))

        #expect(await AnimatedImage.decode(data as Data, maxPixelSize: 96, limits: .viewer) == nil)
        #expect(await AnimatedImage.decodeFitting(data as Data, maxPixelSize: 96, limits: .viewer) == nil)
    }

    /// 原寸が大きすぎる画像は、縮小前のデコードでメモリを使いすぎるため、展開せずにnilを返す。
    @Test func returnsNilWhenSourceIsTooLarge() async throws {
        let data = try animation(.gif, size: 1025, delays: [0.1, 0.1])

        #expect(await AnimatedImage.decode(data, maxPixelSize: 96) == nil)
        #expect(try await AnimatedImage.decode(animation(.gif, size: 1024, delays: [0.1, 0.1]), maxPixelSize: 96) != nil)
    }

    /// 展開すると上限を超える画像は、動かさずに静止画として描画する。96pxのフレームは1枚約36KBなので、300フレームで上限を超える。
    @Test func returnsNilWhenFramesExceedMemoryLimit() async throws {
        let data = try animation(.gif, size: 96, delays: Array(repeating: 0.1, count: 300))

        #expect(await AnimatedImage.decode(data, maxPixelSize: 96) == nil)
    }

    /// 収まるサイズは、シート画像が`maxByteCount`に収まる最大のサイズ。1px大きくすると上限を超える。
    @Test func fittingPixelSizeIsLargestWithinByteLimit() {
        let size = AnimatedImage.fittingPixelSize(frameCount: 20, width: 512, height: 512, maxPixelSize: 1_024)
        func bytes(_ frame: Int) -> Int {
            ((frame + AnimatedImage.gutter) * 5 - AnimatedImage.gutter) * ((frame + AnimatedImage.gutter) * 4 - AnimatedImage.gutter) * 4
        }
        #expect(bytes(size) <= AnimatedImage.maxByteCount)
        #expect(bytes(size + 1) > AnimatedImage.maxByteCount)
        #expect(AnimatedImage.fittingPixelSize(frameCount: 2, width: 32, height: 32, maxPixelSize: 96) == 96, "収まるなら求めた大きさのまま")
    }
    /// ビューアの上限では、絵文字の上限で断る原寸の大きい画像も読む。
    @Test func viewerLimitsAcceptLargerSource() async throws {
        let data = try animation(.gif, size: 1100, delays: [0.1, 0.1])

        #expect(await AnimatedImage.decode(data, maxPixelSize: 96) == nil)
        let image = try #require(await AnimatedImage.decode(data, maxPixelSize: 96, limits: .viewer))
        #expect(image.frameWidth == 96)
    }

    /// 収まるように読むときは、指定サイズでは上限を超えるフレーム数の多い画像も、上限に収まるまで縮小して動かす。
    /// 96pxの300フレームは絵文字の上限（8MB）を超えるが、収まるサイズまで縮小すれば読める。
    @Test func decodeFittingShrinksToStayWithinLimit() async throws {
        let data = try animation(.gif, size: 96, delays: Array(repeating: 0.1, count: 300))
        let limits = AnimatedImage.Limits.emoji

        let image = try #require(await AnimatedImage.decodeFitting(data, maxPixelSize: 96, limits: limits))
        #expect(image.frameCount == 300)
        #expect(image.frameWidth < 96)
        #expect(image.byteCount <= limits.maxByteCount)
        #expect(try await AnimatedImage.decodeFitting(animation(.gif, size: 32, delays: [0.1, 0.1]), maxPixelSize: 96, limits: limits)?.frameWidth == 32, "収まるなら元の大きさのまま")
        #expect(try await AnimatedImage.decodeFitting(animation(.png, delays: [0.1]), maxPixelSize: 96, limits: limits) == nil, "1コマなら動かさない")
    }
}
