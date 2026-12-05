public import CoreGraphics

/// 色を抜いた画像。引っ越したアカウントのアバターとヘッダー画像に使う。決まりはdocs/profile.mdの「引っ越したアカウント」にある。
public enum GrayscaleImage {
    /// 画素ごとに、sRGBの値からRec. 709の係数で求めた明るさを3色にそろえる。透明度は残す。
    public static func make(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: width * 4,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let count = width * height * 4
        let pixels = data.bindMemory(to: UInt8.self, capacity: count)
        for offset in stride(from: 0, to: count, by: 4) {
            let luma = (2126 * Int(pixels[offset]) + 7152 * Int(pixels[offset + 1]) + 722 * Int(pixels[offset + 2]) + 5000) / 10000
            // 乗算済みアルファの値は、透明度を超えられない。
            let value = UInt8(min(luma, Int(pixels[offset + 3])))
            pixels[offset] = value
            pixels[offset + 1] = value
            pixels[offset + 2] = value
        }
        return context.makeImage()
    }
}
