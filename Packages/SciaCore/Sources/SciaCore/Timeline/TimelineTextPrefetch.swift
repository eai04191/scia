/// 本文を先に組み立てる行。速く流すと隣接する行を飛び越えるので、直前と同じ行数だけ進む範囲を優先する。
public enum TimelineTextPrefetch {
    public static func indices(
        visible: ClosedRange<Int>, previous: ClosedRange<Int>?, count: Int, distance: Int,
        direction: TimelineLoadTrigger.ScrollDirection?
    ) -> [Int] {
        guard visible.lowerBound >= 0, visible.upperBound < count, distance > 0,
              previous.map({ $0.lowerBound >= 0 }) ?? true else { return [] }
        let first = visible.lowerBound
        let end = visible.upperBound + 1
        let radius = min(distance, count)
        let capacity = radius + min(radius, count - radius)
        let movement = first - (previous?.lowerBound ?? first)
        let predicted: [Int]
        if movement > radius {
            let target = first + min(movement, count - first)
            let lower = max(end, target - min(radius, target))
            let upper = lower + min(capacity, count - lower)
            let pivot = max(lower, min(target, upper))
            predicted = Array(pivot..<upper) + Array((lower..<pivot).reversed())
        } else if movement < -radius {
            let target = visible.upperBound - min(-movement, visible.upperBound)
            let upper = min(first, target + min(radius, count - target - 1) + 1)
            let lower = upper - min(capacity, upper)
            let pivot = min(target + 1, upper)
            predicted = Array((lower..<pivot).reversed()) + Array(pivot..<upper)
        } else {
            let ahead = Array(end..<(end + min(radius, count - end)))
            let behind = Array((first - min(radius, first))..<first).reversed()
            return direction == .towardNewer ? Array(behind) + ahead : ahead + behind
        }
        // 急に止めたり逆向きに動かしたときにも、隣の行を1つずつ準備しておく。
        let adjacent = [end < count ? end : nil, first > 0 ? first - 1 : nil].compactMap { $0 }
        return Array(predicted.filter { !adjacent.contains($0) }.prefix(capacity - adjacent.count)) + adjacent
    }
}
