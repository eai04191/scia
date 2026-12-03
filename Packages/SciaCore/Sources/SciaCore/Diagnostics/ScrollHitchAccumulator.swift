/// 複数のスクロールを、操作していない時間を除いて集計する。時刻は同じ単調増加する時計から渡す。
public struct ScrollHitchAccumulator {
    public struct Snapshot: Equatable, Sendable {
        public let hitches: HitchCounter.Summary
        public let duration: Double

        public var millisecondsPerSecond: Double? {
            duration > 0 ? hitches.hitchTime * 1000 / duration : nil
        }
    }

    private var completed = HitchCounter.Summary(droppedFrames: 0, hitchTime: 0)
    private var completedDuration = 0.0
    private var startedAt: Double?
    private var counter = HitchCounter()

    public init() {}

    public mutating func start(at time: Double) {
        finish(at: time)
        startedAt = time
    }

    public mutating func record(timestamp: Double, targetTimestamp: Double) {
        guard startedAt != nil else { return }
        counter.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
    }

    public func snapshot(at time: Double) -> Snapshot {
        Snapshot(
            hitches: .init(
                droppedFrames: completed.droppedFrames + counter.summary.droppedFrames,
                hitchTime: completed.hitchTime + counter.summary.hitchTime
            ),
            duration: completedDuration + (startedAt.map { max(time - $0, 0) } ?? 0)
        )
    }

    public mutating func finish(at time: Double) {
        guard startedAt != nil else { return }
        let snapshot = snapshot(at: time)
        completed = snapshot.hitches
        completedDuration = snapshot.duration
        startedAt = nil
        counter = HitchCounter()
    }

    public mutating func reset(at time: Double) {
        completed = .init(droppedFrames: 0, hitchTime: 0)
        completedDuration = 0
        if startedAt != nil { startedAt = time }
        // リセット前のフレームとの間隔を、次の計測に持ち込まない。
        counter = HitchCounter()
    }
}
