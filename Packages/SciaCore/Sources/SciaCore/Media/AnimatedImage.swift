public import CoreGraphics
public import Foundation
import ImageIO
import UniformTypeIdentifiers

/// フレームに分割したアニメーション画像。アニメーションするカスタム絵文字（GIF、APNG）の描画に使う。
/// 各フレームは1枚の画像（`sheet`）に、左上から行ごとにグリッド状に並べて保持する。描画側は画像を1度渡すだけで、表示範囲を切り替えてフレームを進められる。
/// フレームごとに別の画像を持って差し替えるより、実機（iPhone 16 Pro）でスクロール中のhitchが半分ほどに減り、アプリのメモリ使用量も減った。
/// 描画プロセスのCPU使用率は変わらず、アニメーション絵文字1個あたり約0.4%（iPhone SE 3での実測値）かかる。
public struct AnimatedImage: Sendable {
    /// 全フレームを並べたスプライトシート画像。
    public let sheet: CGImage
    /// 1行に並べたフレーム数。
    public let columns: Int
    /// 1フレームの大きさ（ピクセル）。
    public let frameWidth: Int
    public let frameHeight: Int
    /// フレームごとの表示時間（秒）。並びはフレーム順。
    public let durations: [TimeInterval]

    public var frameCount: Int {
        durations.count
    }

    /// 1ループの秒数。
    public var duration: TimeInterval {
        durations.reduce(0, +)
    }

    /// シート画像が使用するメモリのバイト数。
    public var byteCount: Int {
        sheet.bytesPerRow * sheet.height
    }

    /// `index`番目のフレームを切り出した画像。メニューアイコンなど、画像を1枚ずつ渡す場所で使用する。
    public func frameImage(at index: Int) -> CGImage? {
        let x = (index % columns) * (frameWidth + Self.gutter)
        let y = (index / columns) * (frameHeight + Self.gutter)
        return sheet.cropping(to: CGRect(x: x, y: y, width: frameWidth, height: frameHeight))
    }

    /// フレーム間に空ける透明なgapのピクセル数。
    /// 縮小して描画する際は、表示範囲のすぐ外の画素まで補間して混ぜるため、隣のフレームと接していると、その端が線や欠片になって見えていた。
    public static let gutter = 2

    /// `index`番目のフレームが`sheet`内のどこにあるか。左上を原点とし、幅と高さを1とする正規化座標で返す。iOSの`CALayer.contentsRect`にはそのまま渡せる。
    public func contentsRect(ofFrame index: Int) -> CGRect {
        let sheetWidth = Double(sheet.width)
        let sheetHeight = Double(sheet.height)
        return CGRect(
            x: Double((index % columns) * (frameWidth + Self.gutter)) / sheetWidth,
            y: Double((index / columns) * (frameHeight + Self.gutter)) / sheetHeight,
            width: Double(frameWidth) / sheetWidth,
            height: Double(frameHeight) / sheetHeight
        )
    }

    /// 展開したフレームが使用してよいメモリの上限。超える画像はアニメーションさせず、静止画で描画する。
    /// 大きく描画する絵文字を高解像度で読み込むときは、`fittingPixelSize`で収まるサイズまで下げて読み込む（`EmojiImageStore`）。
    /// 絵文字を96pxで展開すると1フレーム約36KBで、200フレーム余りまで収まる。それを超える長いアニメーション絵文字はまれなため。
    public static let maxByteCount = 8 * 1024 * 1024

    /// 縮小前に原寸で展開してよい、1フレームのピクセル数。1024×1024（4MB）。
    /// 各フレームは前のフレームと合成するために原寸で展開してから縮小するため、他のサーバーの絵文字が小さなデータで巨大なサイズを宣言していると、
    /// 1フレームで数百MBを使ってしまう。絵文字の元画像は通常数百px四方なので、超えるものはアニメーションさせない。
    public static let maxSourcePixelCount = 1024 * 1024

    /// 分割してよいフレーム数の上限。展開する前にフレーム数だけで除外する。
    public static let maxFrameCount = 1000

    /// 展開してよいサイズの上限。描画する場所ごとに決める。
    public struct Limits: Sendable, Equatable {
        /// シート画像が使用してよいメモリのバイト数。
        public var maxByteCount: Int
        /// 縮小前に原寸で展開してよい、1フレームのピクセル数。
        public var maxSourcePixelCount: Int

        public init(maxByteCount: Int, maxSourcePixelCount: Int) {
            self.maxByteCount = maxByteCount
            self.maxSourcePixelCount = maxSourcePixelCount
        }

        /// 行やメニューに描画するカスタム絵文字とアバター。
        public static let emoji = Limits(maxByteCount: AnimatedImage.maxByteCount, maxSourcePixelCount: AnimatedImage.maxSourcePixelCount)
        /// ビューアで1枚を大きく表示する画像（投稿欄で選択したGIF、カスタム絵文字）。
        /// ビューアは開いているページの1枚だけをアニメーションさせ、ページを離れたら破棄するため、絵文字より大きく取る。
        /// 原寸は2048×2048（16MB）まで展開する。投稿欄で選択するGIFは絵文字より大きいことがあるため。
        public static let viewer = Limits(maxByteCount: 64 * 1024 * 1024, maxSourcePixelCount: 2048 * 2048)
    }

    /// `data`を、長辺が`maxPixelSize`ピクセル以下のフレームに分割して並べる。2フレーム未満の画像、読み込めないデータ、
    /// 原寸が`maxSourcePixelCount`を超えるか`maxFrameCount`より多いフレーム数の画像、展開すると`maxByteCount`を超える画像はnil。
    /// 各フレームはImageIOが前のフレームと合成した、そのまま描画できる画像になる。展開は`ImageDecoder.run`の専用キューで行う。
    /// - Parameter limits: 上限。既定は絵文字の上限（`maxByteCount`、`maxSourcePixelCount`）。
    public static func decode(_ data: Data, maxPixelSize: Int, limits: Limits = .emoji) async -> AnimatedImage? {
        await ImageDecoder.run(.frames) { decodeOnDecodeQueue(data, maxPixelSize: maxPixelSize, limits: limits) }
    }

    /// `data`を、長辺が`maxPixelSize`以下で、シート画像が`limits`のバイト数に収まる最大サイズのフレームに分割する。
    /// フレーム数が多くて収まらないときは、アニメーションを止めないよう`maxPixelSize`より小さく読み込む。2フレーム未満の画像と、1ピクセルでも収まらない画像はnil。
    public static func decodeFitting(_ data: Data, maxPixelSize: Int, limits: Limits) async -> AnimatedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), isAnimatedType(source) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1, count <= maxFrameCount,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let pixelSize = fittingPixelSize(frameCount: count, width: width, height: height, maxPixelSize: maxPixelSize, maxByteCount: limits.maxByteCount)
        guard pixelSize > 0 else { return nil }
        return await decode(data, maxPixelSize: pixelSize, limits: limits)
    }

    private static func decodeOnDecodeQueue(_ data: Data, maxPixelSize: Int, limits: Limits) -> AnimatedImage? {
        guard !hasSeparateDefaultImage(data), let source = CGImageSourceCreateWithData(data as CFData, nil), isAnimatedType(source) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1, count <= maxFrameCount else { return nil }
        var frames: [(image: CGImage, duration: TimeInterval)] = []
        var byteCount = 0
        // 描画のたびにデコードし直さないよう、読み込み時にデコードしておく。
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            guard let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, width * height <= limits.maxSourcePixelCount
            else { return nil }
            guard let image = CGImageSourceCreateImageAtIndex(source, index, options).flatMap({ scaled($0, maxPixelSize: maxPixelSize) }) else { return nil }
            // シート画像はRGBAで保持するため、元のフレームがグレースケールでもRGBAに直したサイズで計算する。
            byteCount += image.width * image.height * 4
            guard byteCount <= limits.maxByteCount else { return nil }
            frames.append((image, frameDuration(properties)))
        }
        return sheet(of: frames, maxByteCount: limits.maxByteCount)
    }

    /// フレームを送ってアニメーションする形式（GIF、APNG、WebP）か。`frameDuration`がフレーム長を読めるのも、この3つだけ。
    /// TIFFのように複数ページを持つ形式でも、ImageIOはページ数を画像数として返すため、数だけではアニメーション画像と判定できない。
    private static func isAnimatedType(_ source: CGImageSource) -> Bool {
        guard let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String) else { return false }
        return [UTType.gif, .png, .webP].contains(type)
    }

    /// `width`×`height`のフレームが`frameCount`枚ある画像は、絵文字の上限（`Limits.emoji`、`maxFrameCount`）では大きすぎてアニメーションできないか。
    /// 絵文字の既定の高さ（`emojiPixelHeight`）で並べても`maxByteCount`を超えるものも含む。1フレームの画像はサイズ超過ではないためfalse。
    /// 幅と高さは、描画する向きに補正したもの。
    public static func exceedsEmojiLimits(frameCount: Int, width: Int, height: Int, emojiPixelHeight: Int = 96) -> Bool {
        guard frameCount > 1, width > 0, height > 0 else { return false }
        if frameCount > maxFrameCount || width * height > maxSourcePixelCount { return true }
        let minimum = ImageDecoder.maxPixelSize(forHeight: emojiPixelHeight, width: width, height: height)
        return fittingPixelSize(frameCount: frameCount, width: width, height: height, maxPixelSize: minimum) < min(minimum, max(width, height))
    }

    /// `width`×`height`のフレームを`frameCount`枚並べた画像が`maxByteCount`に収まる、`maxPixelSize`以下で最大の長辺の上限。
    /// 1ピクセルまで縮小しても収まらなければ0。フレームサイズは`scaled`と同様に求め、配置方法は`sheet`と同様に求める。
    static func fittingPixelSize(frameCount: Int, width: Int, height: Int, maxPixelSize: Int, maxByteCount: Int = maxByteCount) -> Int {
        guard frameCount > 0, width > 0, height > 0 else { return 0 }
        let columns = Int(Double(frameCount).squareRoot().rounded(.up))
        let rows = (frameCount + columns - 1) / columns
        func fits(_ pixelSize: Int) -> Bool {
            let longest = max(width, height)
            let scale = longest > pixelSize ? Double(pixelSize) / Double(longest) : 1
            let frameWidth = max(1, Int((Double(width) * scale).rounded()))
            let frameHeight = max(1, Int((Double(height) * scale).rounded()))
            return ((frameWidth + gutter) * columns - gutter) * ((frameHeight + gutter) * rows - gutter) * 4 <= maxByteCount
        }
        // サイズを上げるほど重くなるため、収まる最大サイズを二分探索で探す。
        var low = 0
        var high = maxPixelSize
        while low < high {
            let middle = (low + high + 1) / 2
            if fits(middle) {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    /// フレームを、なるべく正方形に近いグリッドにgapを空けて並べた画像にする。フレームサイズは最初のフレームに揃える。
    /// GIFとAPNGのフレームは、ImageIOが前のフレームと合成してキャンバス全体のサイズで返すため、通常は揃っている。
    private static func sheet(of frames: [(image: CGImage, duration: TimeInterval)], maxByteCount: Int) -> AnimatedImage? {
        guard let first = frames.first?.image else { return nil }
        let columns = Int(Double(frames.count).squareRoot().rounded(.up))
        let rows = (frames.count + columns - 1) / columns
        let width = first.width
        let height = first.height
        let cellWidth = width + gutter
        let cellHeight = height + gutter
        let sheetWidth = cellWidth * columns - gutter
        let sheetHeight = cellHeight * rows - gutter
        // gapと最後の行の空きセルの分だけフレームの合計より大きくなるため、シート画像でも上限を確認する。
        guard sheetWidth * sheetHeight * 4 <= maxByteCount, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: sheetWidth, height: sheetHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        for (index, frame) in frames.enumerated() {
            // CGContextは左下が原点なので、上の行から並べるよう、上端からの位置を下端からの位置に変換する。
            let top = (index / columns) * cellHeight
            let origin = CGPoint(x: (index % columns) * cellWidth, y: sheetHeight - top - height)
            context.draw(frame.image, in: CGRect(origin: origin, size: CGSize(width: width, height: height)))
        }
        guard let sheet = context.makeImage() else { return nil }
        return AnimatedImage(sheet: sheet, columns: columns, frameWidth: width, frameHeight: height, durations: frames.map(\.duration))
    }

    /// 既定の画像がアニメーションのフレームに含まれないAPNG（最初の`fcTL`が`IDAT`より後にある）か。
    /// この形式では、macOS 27のImageIOがアニメーションの最初のフレームを欠いて読み込むことをテストで確認した。iOSで同様かは確認していない。
    /// 欠けたフレームでアニメーションさせるより静止画のほうがよいため、この形式はアニメーションさせない。
    static func hasSeparateDefaultImage(_ data: Data) -> Bool {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let bytes = [UInt8](data)
        guard bytes.count > signature.count, Array(bytes[0..<signature.count]) == signature else { return false }
        var offset = signature.count
        var sawImageData = false
        // チャンクは、長さ（4バイト）、種類（4バイト）、中身、CRC（4バイト）の順に並ぶ。
        while offset + 8 <= bytes.count {
            let length = bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            let type = String(decoding: bytes[offset + 4..<offset + 8], as: UTF8.self)
            switch type {
            case "IDAT": sawImageData = true
            case "fcTL": return sawImageData
            case "IEND": return false
            default: break
            }
            offset += 12 + length
        }
        return false
    }

    /// フレームの表示時間（秒）。0.01秒以下のフレームは、ブラウザと同じく0.1秒にする（SafariとFirefoxは10ミリ秒以下を100ミリ秒にする）。カスタム絵文字とアバターで同じ値を使う。
    /// GIFには0秒や0.01秒のフレームを書く画像が多く、ブラウザはそれを0.1秒で描画するため、そのまま使うと絵文字が速く再生されすぎる。
    public static func frameDuration(_ properties: [CFString: Any]) -> TimeInterval {
        let keys: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        ]
        for (dictionaryKey, unclampedKey, clampedKey) in keys {
            guard let dictionary = properties[dictionaryKey] as? [CFString: Any] else { continue }
            let delay = (dictionary[unclampedKey] as? Double) ?? (dictionary[clampedKey] as? Double) ?? 0
            // 0.01秒は、読み込んだ値が端数でわずかに大きくなっても拾えるよう、Safariと同じく0.011秒より短いかで判定する。
            return delay < 0.011 ? 0.1 : delay
        }
        return 0.1
    }

    /// 長辺が`maxPixelSize`を超える画像を縮小する。収まっていればそのまま返す。
    /// フレームを前のフレームと合成した画像にするため、サムネイル関数ではなく、合成後のフレームを読み込んでから縮小する。
    private static func scaled(_ image: CGImage, maxPixelSize: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxPixelSize, longest > 0 else { return image }
        let scale = Double(maxPixelSize) / Double(longest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
