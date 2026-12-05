public import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 送信するために再エンコードしたメディアファイル。
public struct PreparedMedia: Sendable, Equatable {
    public let url: URL
    public let mimeType: String
    public let size: PixelSize
    /// サーバーの上限のために、設定で選んだより小さく、または低い画質にしたときの変化。設定どおりならnil。
    public let reduction: MediaReduction?

    public init(url: URL, mimeType: String, size: PixelSize, reduction: MediaReduction?) {
        self.url = url
        self.mimeType = mimeType
        self.size = size
        self.reduction = reduction
    }
}

/// サーバーの上限に合わせて縮小したときの変換前後の値。
public struct MediaReduction: Sendable, Equatable {
    public let fromSize: PixelSize
    public let toSize: PixelSize
    public let fromByteCount: Int
    public let toByteCount: Int

    public init(fromSize: PixelSize, toSize: PixelSize, fromByteCount: Int, toByteCount: Int) {
        self.fromSize = fromSize
        self.toSize = toSize
        self.fromByteCount = fromByteCount
        self.toByteCount = toByteCount
    }
}

/// メディアの再エンコードに失敗したエラー。
public enum MediaReencodingError: Error, Equatable, LocalizedError {
    /// 画像を読めなかった、または書き出せなかった。
    case imageFailed
    /// 縮小しても、サーバーの容量の上限に収まらなかった。
    case cannotFitSizeLimit
    /// 解像度を下げても見られる画質にならないほど長く、サーバーの上限に収められない。
    case videoTooLong
    /// 動画を読めなかった、または書き出せなかった。
    case videoFailed
    /// サーバーが受け付けて端末が書き出せる画像の形式がない。
    case noSupportedFormat

    public var errorDescription: String? {
        switch self {
        case .imageFailed: String(localized: "画像を変換できませんでした。", bundle: .module)
        case .cannotFitSizeLimit: String(localized: "サーバーの上限に収まるよう縮小できませんでした。", bundle: .module)
        case .videoTooLong: String(localized: "動画が長すぎてサーバーの上限に収められません。", bundle: .module)
        case .videoFailed: String(localized: "動画を書き出せませんでした。", bundle: .module)
        case .noSupportedFormat: String(localized: "サーバーが受け付ける形式に画像を変換できませんでした。", bundle: .module)
        }
    }
}

public enum ImageReencoder {
    /// 向きを反映した大きさ。読めなければnil。
    public static func size(of url: URL) -> PixelSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        // 5〜8は90度回した向きで、見えるときは幅と高さが入れ替わる。
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? PixelSize(width: height, height: width) : PixelSize(width: width, height: height)
    }

    /// 透過を持つか。読めなければfalse。
    public static func hasAlpha(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return false }
        return properties[kCGImagePropertyHasAlpha] as? Bool == true
    }

    /// 計画どおりの大きさと形式で再エンコードする。容量の上限を超えたら、収まるまで解像度を下げて再エンコードする。
    ///
    /// 向きは画素に反映し、位置情報などのメタデータは書き出さない。色空間（Display P3など）は画像の色空間として残る。
    /// - Parameters:
    ///   - crop: 切り抜く範囲。回転して切り抜いてから、計画の大きさに縮小する。
    ///   - originalSize: 元の大きさ。切り抜く場合は、切り抜いたあとの大きさ。設定どおりに縮小したかを比較するのに使う。
    ///   - quality: JPEGとHEICの品質。PNGでは使わない。
    ///   - destination: 書き出す先のファイル。拡張子は形式に合わせて付け替える。
    @concurrent
    public static func reencode(
        _ url: URL,
        plan: ImagePlan,
        crop: ImageCrop? = nil,
        originalSize: PixelSize,
        sizeLimit: Int?,
        quality: Double,
        destination: URL
    ) async throws -> PreparedMedia {
        guard CGImageSourceCreateWithURL(url as CFURL, nil) != nil,
              let type = UTType(mimeType: plan.mimeType)
        else { throw MediaReencodingError.imageFailed }
        let output = destination.deletingPathExtension().appendingPathExtension(type.preferredFilenameExtension ?? "img")
        let originalByteCount = byteCount(of: url)
        var size = plan.size
        while true {
            try Task.checkCancellation()
            let written = try await write(url, crop: crop, size: size, type: type, quality: plan.mimeType == "image/png" ? nil : quality, to: output)
            let byteCount = byteCount(of: output)
            if sizeLimit.map({ byteCount <= $0 }) ?? true {
                // 設定で選んだ大きさのとおりに縮小しただけなら、使う人が選んだ変化なので縮小したことを表示しない。
                let matchesSetting = plan.sizeBySetting != originalSize && size == plan.sizeBySetting
                // 処理できない形式を、大きさを変えずに再エンコードしただけなら、縮小していないので表示しない。
                let convertsFormatOnly = size == originalSize && !plan.exceedsSizeLimit
                let reduction = matchesSetting || convertsFormatOnly ? nil : MediaReduction(fromSize: originalSize, toSize: written, fromByteCount: originalByteCount, toByteCount: byteCount)
                return PreparedMedia(url: output, mimeType: plan.mimeType, size: written, reduction: reduction)
            }
            let smaller = size.scaled(by: 0.85)
            guard smaller.longSide >= minimumLongSide, smaller != size else {
                try? FileManager.default.removeItem(at: output)
                throw MediaReencodingError.cannotFitSizeLimit
            }
            size = smaller
        }
    }

    /// この端末のImageIOが書き出せる画像の形式。OSや機種で変わりうるので実行時に調べる。
    public static let writableMIMETypes: Set<String> = Set(
        (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).compactMap { UTType($0)?.preferredMIMEType }
    )

    /// これより小さくしないと容量の上限に収まらないなら、収められないとする。
    static let minimumLongSide = 256

    /// ファイルの容量。同じファイルに上書きするので、URLがキャッシュしている値（`resourceValues`）を使わず、毎回読む。
    public static func byteCount(of url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }

    /// - Returns: 書き出した大きさ。縮小時の丸めで、`size`と1画素ずれることがある。
    /// 展開は`ImageDecoder.run`の専用のキューで行う。
    private static func write(_ input: URL, crop: ImageCrop?, size: PixelSize, type: UTType, quality: Double?, to url: URL) async throws -> PixelSize {
        try await ImageDecoder.run {
            Result {
                guard let source = CGImageSourceCreateWithURL(input as CFURL, nil) else { throw MediaReencodingError.imageFailed }
                return try write(source, crop: crop, size: size, type: type, quality: quality, to: url)
            }
        }.get()
    }

    private static func write(_ source: CGImageSource, crop: ImageCrop?, size: PixelSize, type: UTType, quality: Double?, to url: URL) throws -> PixelSize {
        // 縮小した画像を作る関数で、向きを画素に反映して読む。メタデータは付いてこない。
        // 切り抜くときは、元の大きさで読んでから切り抜いて縮小する。
        let readLongSide = try crop == nil ? size.longSide : longSide(of: source)
        guard let read = ImageDecoder.thumbnail(of: source, maxPixelSize: readLongSide, dynamicRange: .standard) else { throw MediaReencodingError.imageFailed }
        let image = try crop.map { try cropped(read, crop: $0, size: size) } ?? read
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw MediaReencodingError.imageFailed }
        let properties: [CFString: Any] = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] } ?? [:]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw MediaReencodingError.imageFailed }
        return PixelSize(width: image.width, height: image.height)
    }

    /// 元の画像の長い辺（画素）。
    private static func longSide(of source: CGImageSource) throws -> Int {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { throw MediaReencodingError.imageFailed }
        return max(width, height)
    }

    /// 向きを反映した画像を切り抜いて回転し、`size`に縮小して描く。
    /// 色空間は元のものを使う。RGBでない色空間（グレースケールなど）は、同じ描き方で描けないためsRGBに描く。
    private static func cropped(_ image: CGImage, crop: ImageCrop, size: PixelSize) throws -> CGImage {
        let full = PixelSize(width: image.width, height: image.height)
        guard let part = image.cropping(to: crop.sourceRect(in: full)) else { throw MediaReencodingError.imageFailed }
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let colorSpace,
              let context = CGContext(
                  data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { throw MediaReencodingError.imageFailed }
        context.interpolationQuality = .high
        let width = CGFloat(size.width), height = CGFloat(size.height)
        // Core Graphicsは下が原点なので、画面上で時計回りに回すには、負の角度で回す。
        switch crop.quarterTurns {
        case 1:
            context.translateBy(x: 0, y: height)
            context.rotate(by: -.pi / 2)
            context.draw(part, in: CGRect(x: 0, y: 0, width: height, height: width))
        case 2:
            context.translateBy(x: width, y: height)
            context.rotate(by: .pi)
            context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        case 3:
            context.translateBy(x: width, y: 0)
            context.rotate(by: .pi / 2)
            context.draw(part, in: CGRect(x: 0, y: 0, width: height, height: width))
        default:
            context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        guard let drawn = context.makeImage() else { throw MediaReencodingError.imageFailed }
        return drawn
    }
}
