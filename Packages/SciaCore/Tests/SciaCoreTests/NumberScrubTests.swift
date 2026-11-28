import CoreGraphics
import Testing
@testable import SciaCore

/// 横のドラッグで値を変える（docs/appearance.mdの「スクラブ」）。
struct NumberScrubTests {
    /// 水平から30°以内のときだけ始め、縦に近い動きはスクロールに任せる。決めるのは十数pt動いてから。
    @Test func beginsOnlyForNearlyHorizontalMoves() {
        #expect(NumberScrub.shouldBegin(translation: CGPoint(x: 5, y: 0), minimumDistance: 12, maximumAngle: 30) == nil)
        #expect(NumberScrub.shouldBegin(translation: CGPoint(x: 14, y: 4), minimumDistance: 12, maximumAngle: 30) == true)
        #expect(NumberScrub.shouldBegin(translation: CGPoint(x: -14, y: 4), minimumDistance: 12, maximumAngle: 30) == true)
        for degrees in [0.0, 15, 30, 45] {
            // 縦から`degrees`度ずらした動き。
            let radians = degrees * .pi / 180
            let move = CGPoint(x: 20 * sin(radians), y: 20 * cos(radians))
            #expect(NumberScrub.shouldBegin(translation: move, minimumDistance: 12, maximumAngle: 30) == false, "\(degrees)")
        }
    }

    /// 最初の1刻み分を動かすまでは変えず、1刻みごとに知らせる。
    @Test func changesByWholeSteps() {
        var scrub = NumberScrub(start: 8, range: 0...40, step: 1, pointsPerStep: 6)
        #expect(scrub.update(translation: 5) == nil)
        #expect(scrub.value == 8)
        #expect(scrub.update(translation: 6) == .step)
        #expect(scrub.value == 9)
        #expect(scrub.update(translation: -13) == .step)
        #expect(scrub.value == 6)
    }

    /// 端に当たったら止め、当たったときだけ知らせる。
    @Test func stopsAtTheEdge() {
        var scrub = NumberScrub(start: 1, range: 0...40, step: 1, pointsPerStep: 6)
        #expect(scrub.update(translation: -6) == .step)
        #expect(scrub.update(translation: -12) == .edge)
        #expect(scrub.value == 0)
        #expect(scrub.update(translation: -18) == nil)
        #expect(scrub.update(translation: 0) == .step)
        #expect(scrub.value == 1)
    }

    /// 刻みの倍数でない値は、1刻み動かすまで変えない。1刻み動かしたら、刻みに吸い付かせる。
    @Test func keepsATypedValueUntilTheFirstStep() {
        var scrub = NumberScrub(start: 8.5, range: 0...40, step: 1, pointsPerStep: 6)
        #expect(scrub.update(translation: 1) == nil)
        #expect(scrub.value == 8.5)
        #expect(scrub.update(translation: 6) == .step)
        #expect(scrub.value == 10)
        #expect(scrub.update(translation: 0) == .step)
        #expect(scrub.value == 8.5)
    }

    /// 刻みに吸い付かせる。
    @Test func snapsToTheStep() {
        var scrub = NumberScrub(start: 0.35, range: 0...0.5, step: 0.05, pointsPerStep: 6)
        _ = scrub.update(translation: 12)
        #expect(abs(scrub.value - 0.45) < 0.0001)
    }
}
