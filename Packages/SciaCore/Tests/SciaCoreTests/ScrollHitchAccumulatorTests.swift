import Testing
@testable import SciaCore

struct ScrollHitchAccumulatorTests {
    @Test func accumulatesScrollsWithoutCountingIdleTimeOrAveragingRatios() throws {
        var total = ScrollHitchAccumulator()
        total.start(at: 0)
        total.record(timestamp: 0, targetTimestamp: 0.01)
        total.record(timestamp: 0.03, targetTimestamp: 0.04)
        total.finish(at: 1)
        total.finish(at: 10)
        total.record(timestamp: 50, targetTimestamp: 50.01)
        #expect(total.snapshot(at: 100).duration == 1)
        total.start(at: 100)
        total.record(timestamp: 100, targetTimestamp: 100.01)
        total.record(timestamp: 100.04, targetTimestamp: 100.05)
        total.finish(at: 103)
        let result = total.snapshot(at: 1000)
        #expect(result.duration == 4)
        #expect(result.hitches.droppedFrames == 5)
        #expect(abs(result.hitches.hitchTime - 0.05) < 0.000001)
        #expect(abs(try #require(result.millisecondsPerSecond) - 12.5) < 0.000001)
    }

    @Test func resetDuringScrollDiscardsEarlierFramesAndDuration() throws {
        var total = ScrollHitchAccumulator()
        total.start(at: 0)
        total.record(timestamp: 0, targetTimestamp: 0.01)
        total.record(timestamp: 0.03, targetTimestamp: 0.04)
        total.reset(at: 2)
        #expect(total.snapshot(at: 2).millisecondsPerSecond == nil)
        total.record(timestamp: 2.5, targetTimestamp: 2.51)
        #expect(total.snapshot(at: 2.5).hitches.droppedFrames == 0)
        total.record(timestamp: 2.53, targetTimestamp: 2.54)
        total.finish(at: 3)
        let result = total.snapshot(at: 3)
        #expect(result.duration == 1)
        #expect(result.hitches.droppedFrames == 2)
        #expect(abs(try #require(result.millisecondsPerSecond) - 20) < 0.000001)
    }

    @Test func restartingActiveMeasurementDoesNotDoubleCountDuration() {
        var total = ScrollHitchAccumulator()
        total.start(at: 0)
        total.start(at: 1)
        total.finish(at: 3)
        #expect(total.snapshot(at: 10).duration == 3)
        #expect(total.snapshot(at: 10).millisecondsPerSecond == 0)
        total.reset(at: 20)
        #expect(total.snapshot(at: 100).duration == 0)
        #expect(total.snapshot(at: 100).millisecondsPerSecond == nil)
    }
}
