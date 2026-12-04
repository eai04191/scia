import Testing
@testable import SciaCore

struct SpringCurveTests {
    @Test func startsAtZeroAndSettlesAtOne() {
        let spring = SpringCurve(duration: 0.4, bounce: 0)

        #expect(spring.value(at: 0) == 0)
        #expect(abs(spring.value(at: 1.2) - 1) < 0.001)
        #expect(spring.isSettled(at: 1.2))
        #expect(!spring.isSettled(at: 0.2))
    }

    /// バウンスしないスプリングはオーバーシュートせず、単調に増加する。
    @Test func withoutBounceIncreasesMonotonicallyWithoutOvershoot() {
        let spring = SpringCurve(duration: 0.4, bounce: 0)
        var previous = 0.0
        for step in 1...100 {
            let value = spring.value(at: Double(step) * 0.01)
            #expect(value >= previous)
            #expect(value <= 1)
            previous = value
        }
    }

    @Test func bounceOvershootsOnce() {
        let spring = SpringCurve(duration: 0.4, bounce: 0.3)
        let peak = (1...100).map { spring.value(at: Double($0) * 0.01) }.max() ?? 0

        #expect(peak > 1)
        #expect(spring.isSettled(at: 1.6))
    }

    /// 安定せずに長く続くのを防ぐため、durationの4倍で打ち切る。
    @Test func alwaysFinishesWithinFourTimesTheDuration() {
        #expect(SpringCurve(duration: 0.4, bounce: 0.9).isSettled(at: 1.6))
    }

    /// スワイプして離したときの初速を引き継ぐと、開始直後からその速度で進み、同じ時間内に1に落ち着く。
    @Test(arguments: [0.0, 0.3])
    func initialVelocityStartsMovingAtThatSpeed(bounce: Double) {
        let still = SpringCurve(duration: 0.4, bounce: bounce)
        let thrown = SpringCurve(duration: 0.4, bounce: bounce, initialVelocity: 8)
        let time = 0.001

        #expect(abs(thrown.value(at: time) / time - 8) < 0.2, "動き始めの速さ: \(thrown.value(at: time) / time)")
        #expect(thrown.value(at: 0.05) > still.value(at: 0.05))
        #expect(thrown.isSettled(at: 0.4 * 4))
        #expect(abs(thrown.value(at: 0.4 * 4) - 1) < 0.001)
    }

    /// バウンスしないスプリングは、制限された上限の初速で動き始めても目標値を超えない。
    @Test func initialVelocityAtLimitDoesNotOvershootWithoutBounce() {
        let limit = SpringCurve.initialVelocity(releaseVelocity: (0, 1_000_000), from: (0, 0), to: (0, 100), duration: 0.4)
        let spring = SpringCurve(duration: 0.4, bounce: 0, initialVelocity: limit)

        #expect(abs(limit - 2 * Double.pi / 0.4) < 0.000_1)
        #expect((1...200).allSatisfy { spring.value(at: Double($0) * 0.01) <= 1 + 0.000_001 })
    }

    /// 目標方向へ向かう成分だけを距離あたりの速度に変換する。遠ざかる向きや、すでに目標と同じ位置にある場合は引き継がない。
    @Test func initialVelocityUsesOnlyTheComponentTowardTarget() {
        let toward = SpringCurve.initialVelocity(releaseVelocity: (300, 400), from: (0, 0), to: (0, 500), duration: 0.4)
        let away = SpringCurve.initialVelocity(releaseVelocity: (0, -400), from: (0, 0), to: (0, 500), duration: 0.4)
        let sameSpot = SpringCurve.initialVelocity(releaseVelocity: (0, 400), from: (10, 10), to: (10, 10), duration: 0.4)

        #expect(abs(toward - 0.8) < 0.000_1)
        #expect(away == 0)
        #expect(sameSpot == 0)
    }

    /// 指を離したときの速度が有限の数値でない（最後の移動と離した時刻が同じで0除算になった）場合は引き継がない。
    /// 引き継ぐと、開始時から進捗がNaNになり、ビューアを閉じる際の画像のframeにNaNが渡ってクラッシュする。
    @Test(arguments: [
        (Double.nan, Double.nan),
        (0.0, Double.nan),
        (Double.infinity, -Double.infinity),
        (Double.infinity, 0.0),
    ] as [(Double, Double)])
    func initialVelocityIgnoresReleaseVelocityThatIsNotANumber(x: Double, y: Double) {
        let velocity = SpringCurve.initialVelocity(releaseVelocity: (x, y), from: (0, 0), to: (0, 500), duration: 0.4)
        let spring = SpringCurve(duration: 0.4, bounce: 0.3, initialVelocity: velocity)

        #expect(velocity == 0)
        #expect(spring.value(at: 0.01).isFinite)
    }
}
