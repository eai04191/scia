import Testing
@testable import Scia

/// 所有者の画面が破棄されたら、スクロールの途中でも計測は残らない。
/// 残ると、スクロールしていない間も画面の更新を受け取り続け、処理時間を計測し続けてしまう。
@MainActor
@Suite(.failureState)
struct ScrollHitchMonitorTests {
    @Test func monitorIsReleasedWhenOwnerDisappearsWhileScrolling() {
        weak var observed: ScrollHitchMonitor?
        do {
            let monitor = ScrollHitchMonitor()
            monitor.start(in: nil)
            observed = monitor
        }
        #expect(observed == nil)
    }
}
