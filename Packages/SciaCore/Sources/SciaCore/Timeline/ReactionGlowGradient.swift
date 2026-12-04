import Foundation

/// sRGBの値で表した色。各成分はガンマエンコードされた0...1の値（広色域の色は0...1の範囲外になることがある）。
public struct SRGBColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// 2色を補間（混色）する色空間。sRGBのまま補間すると中間色が暗くくすむため、いずれかの色空間に変換してから補間する。
public enum ColorMixSpace: Sendable {
    /// 光の強さに比例するリニア値（ガンマを解除した値）で補間する。光を重ね合わせたような色になる。
    case linear
    /// 知覚上の明るさと色相が均等に変化するOKLab空間で補間する。
    case oklab
}

extension SRGBColor {
    /// `fraction`が0なら自分、1なら`other`。
    public func mixed(with other: SRGBColor, fraction: Double, in space: ColorMixSpace) -> SRGBColor {
        switch space {
        case .linear:
            let a = linear, b = other.linear
            return SRGBColor(linear: Self.lerp(a, b, fraction))
        case .oklab:
            let a = oklab, b = other.oklab
            return SRGBColor(oklab: Self.lerp(a, b, fraction))
        }
    }

    private static func lerp(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        a + (b - a) * t
    }

    /// ガンマを解除したリニア値。広色域の負の値も符号を保って変換する。
    var linear: SIMD3<Double> {
        SIMD3(Self.decode(red), Self.decode(green), Self.decode(blue))
    }

    init(linear: SIMD3<Double>) {
        self.init(red: Self.encode(linear.x), green: Self.encode(linear.y), blue: Self.encode(linear.z))
    }

    var oklab: SIMD3<Double> {
        Self.oklab(linear: linear)
    }

    init(oklab lab: SIMD3<Double>) {
        self.init(linear: Self.linear(oklab: lab))
    }

    /// リニアsRGBの成分をOKLabに変換する。変換係数はOKLabの定義（https://bottosson.github.io/posts/oklab/ ）に基づく。
    static func oklab(linear rgb: SIMD3<Double>) -> SIMD3<Double> {
        let l = 0.4122214708 * rgb.x + 0.5363325363 * rgb.y + 0.0514459929 * rgb.z
        let m = 0.2119034982 * rgb.x + 0.6806995451 * rgb.y + 0.1073969566 * rgb.z
        let s = 0.0883024619 * rgb.x + 0.2817188376 * rgb.y + 0.6299787005 * rgb.z
        let l3 = cbrt(l), m3 = cbrt(m), s3 = cbrt(s)
        return SIMD3(
            0.2104542553 * l3 + 0.7936177850 * m3 - 0.0040720468 * s3,
            1.9779984951 * l3 - 2.4285922050 * m3 + 0.4505937099 * s3,
            0.0259040371 * l3 + 0.7827717662 * m3 - 0.8086757660 * s3
        )
    }

    /// OKLabをリニアsRGBの成分に変換する。sRGB色域外の色は0〜1の範囲外に出る。
    static func linear(oklab lab: SIMD3<Double>) -> SIMD3<Double> {
        let l3 = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z
        let m3 = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z
        let s3 = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z
        let l = l3 * l3 * l3, m = m3 * m3 * m3, s = s3 * s3 * s3
        return SIMD3(
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }

    /// sRGBのガンマを解除（デコード）する。Display P3も同じ伝達曲線を使う。
    static func decode(_ value: Double) -> Double {
        let magnitude = abs(value)
        let decoded = magnitude <= 0.04045 ? magnitude / 12.92 : pow((magnitude + 0.055) / 1.055, 2.4)
        return value < 0 ? -decoded : decoded
    }

    /// sRGBのガンマを適用（エンコード）する。Display P3も同じ伝達曲線を使う。
    static func encode(_ value: Double) -> Double {
        let magnitude = abs(value)
        let encoded = magnitude <= 0.0031308 ? magnitude * 12.92 : 1.055 * pow(magnitude, 1 / 2.4) - 0.055
        return value < 0 ? -encoded : encoded
    }
}

/// 白より明るい色を、0...1のsRGB値と輝度倍率（光の強さに比例する倍率）で表した構造体。
/// HDRカラーを生成するAPIは、この形式で値を受け取る。
public struct ExposedColor: Equatable, Sendable {
    public var color: SRGBColor
    /// 1以上。1ならSDRの色。
    public var exposure: Double
}

extension SRGBColor {
    /// `base`の色を`light`の光で照らした色。光は`base`の明るさに足されるので、白でも白より明るくなる。
    /// - Parameter intensity: 光の強さ。1なら、白い光で白を2倍の明るさにする。
    public func lightAdded(_ light: SRGBColor, intensity: Double) -> ExposedColor {
        let lit = linear + light.linear * max(intensity, 0)
        let exposure = max(lit.max(), 1)
        return ExposedColor(color: SRGBColor(linear: lit / exposure), exposure: exposure)
    }
}

/// お気に入りとブーストの発光エフェクトにおける、左から右への色と不透明度。両方点灯していれば左半分がブースト、右半分がお気に入りとなり、中央のブレンド幅の中で滑らかに切り替わる。
///
/// 2色を別々のレイヤーで半透明にして重ねると、中央で合成結果が暗くなったり上側の色が強く出たりする。
/// 1本のグラデーションとして位置ごとに2色の重みから不透明度と色を算出することで、重みの和が1を超えず、両方点灯時は中央も同じ不透明度になる。
public struct ReactionGlowGradient: Equatable, Sendable {
    public struct Stop: Equatable, Sendable {
        /// 左の端が0、右の端が1。
        public var location: Double
        public var color: SRGBColor
        /// 0...1。
        public var alpha: Double
        /// 色のうち、お気に入りの色が占める割合。0ならブーストの色だけ。
        public var favouriteShare: Double
    }

    public var boost: SRGBColor
    public var favourite: SRGBColor
    public var boostLevel: Double
    public var favouriteLevel: Double
    public var blendFraction: Double
    public var space: ColorMixSpace
    public var fillsWidthWhenAlone: Bool

    /// - Parameters:
    ///   - boostLevel: ブースト側の発光の強さ。点灯・消灯アニメーションの途中は0と1の間の値になる。
    ///   - favouriteLevel: お気に入り側の発光の強さ。
    ///   - blendFraction: 中央のブレンド幅が全体幅に占める割合。0で境界をくっきり分ける。
    ///   - fillsWidthWhenAlone: 片方のみ点灯しているときは、その色で全幅を発光させる。falseなら、片方のみでも半分の幅だけ発光させる。
    ///     半分だけ光ったバーは途中まで進んだプログレスバーのように見え、欠けている印象を与えるため。
    public init(
        boost: SRGBColor,
        favourite: SRGBColor,
        boostLevel: Double,
        favouriteLevel: Double,
        blendFraction: Double,
        space: ColorMixSpace,
        fillsWidthWhenAlone: Bool = false
    ) {
        self.boost = boost
        self.favourite = favourite
        self.boostLevel = boostLevel
        self.favouriteLevel = favouriteLevel
        self.blendFraction = min(max(blendFraction, 0), 1)
        self.space = space
        self.fillsWidthWhenAlone = fillsWidthWhenAlone
    }

    /// `location`（左の端が0、右の端が1）での色と不透明度。
    public func sample(at location: Double) -> Stop {
        let start = 0.5 - blendFraction / 2
        let t: Double = if blendFraction > 0 {
            min(max((location - start) / blendFraction, 0), 1)
        } else {
            location < 0.5 ? 0 : 1
        }
        return sample(at: location, progress: t)
    }

    /// - Parameter t: ブレンド幅内の進捗（0.0〜1.0）。左端側が0。
    private func sample(at location: Double, progress t: Double) -> Stop {
        // 切り替わりの両端で勾配が急に変化すると境界に筋が見えるため、smoothstepで滑らかに補間する。
        let share = t * t * (3 - 2 * t)
        // 全幅に広げる場合は、もう片方が点灯している割合に応じて反対側の領域を譲る。もう片方が消灯していれば全幅を担当する。
        let boostWeight = fillsWidthWhenAlone ? boostLevel * (1 - share * favouriteLevel) : boostLevel * (1 - share)
        let favouriteWeight = fillsWidthWhenAlone ? favouriteLevel * (1 - (1 - share) * boostLevel) : favouriteLevel * share
        let alpha = boostWeight + favouriteWeight
        // 消灯側の色は描画されないが、隣接ストップとの補間で色が混ざらないよう、点灯側の色を設定しておく。
        let fraction = alpha > 0 ? favouriteWeight / alpha : (favouriteLevel > boostLevel ? 1 : 0)
        return Stop(location: location, color: boost.mixed(with: favourite, fraction: fraction, in: space), alpha: alpha, favouriteShare: fraction)
    }

    /// 描画側へ渡すグラデーションストップ列。描画側はストップ間をsRGBのまま線形補間するため、ブレンド幅を`steps`分割して指定色空間の補間結果に近づける。
    public func stops(steps: Int = 16) -> [Stop] {
        let start = 0.5 - blendFraction / 2
        let count = max(steps, 1)
        return [sample(at: 0, progress: 0)]
            + (0...count).map { index in
                let t = Double(index) / Double(count)
                return sample(at: start + blendFraction * t, progress: t)
            }
            + [sample(at: 1, progress: 1)]
    }
}
