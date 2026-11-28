public import CoreGraphics

/// 数値の行やボックスの図の辺を横にドラッグして、値を連続的に変える（スクラブ）。決まりはdocs/appearance.mdの「スクラブ」にある。
public struct NumberScrub: Sendable, Equatable {
    /// 値が変わったときに返すイベント。
    public enum Event: Sendable, Equatable {
        /// 1刻み以上動いた。
        case step
        /// 端の値に当たって止まった。
        case edge
    }

    public let start: Double
    public let range: ClosedRange<Double>
    public let step: Double
    /// 何ptの横の動きで1刻み進めるか。
    public let pointsPerStep: CGFloat
    public private(set) var value: Double
    private var isAtEdge = false

    public init(start: Double, range: ClosedRange<Double>, step: Double, pointsPerStep: CGFloat) {
        self.start = start
        self.range = range
        self.step = step > 0 ? step : 1
        self.pointsPerStep = max(pointsPerStep, 1)
        value = start
    }

    /// 動き始めの指の動きで、スクラブを始めるか。`minimumDistance`まで動くまでは決めない（nil）。水平から`maximumAngle`度以内ならtrue、それより縦ならスクロールに任せる（false）。
    public static func shouldBegin(translation: CGPoint, minimumDistance: CGFloat, maximumAngle: CGFloat) -> Bool? {
        let distance = (translation.x * translation.x + translation.y * translation.y).squareRoot()
        guard distance >= minimumDistance else { return nil }
        let angle = atan2(abs(translation.y), abs(translation.x)) * 180 / .pi
        return angle <= maximumAngle
    }

    /// 始めてからの横の動き`translation`で値を決める。最初の1刻み分を動かすまでは変えず、刻みに吸い付かせ、範囲の端で止める。
    /// - Returns: 値が変わったか、端に当たったときのイベント。どちらでもなければnil。
    public mutating func update(translation: CGFloat) -> Event? {
        let steps = (translation / pointsPerStep).rounded(.towardZero)
        // 最初の1刻みまでは、刻みの倍数でない値（打って入れた8.5など）も、そのまま残す。
        let raw = steps == 0 ? start : ((start + Double(steps) * step) / step).rounded() * step
        let clamped = min(max(raw, range.lowerBound), range.upperBound)
        let hitsEdge = raw != clamped
        defer { isAtEdge = hitsEdge }
        guard clamped != value else {
            return hitsEdge && !isAtEdge ? .edge : nil
        }
        value = clamped
        return hitsEdge && !isAtEdge ? .edge : .step
    }
}
