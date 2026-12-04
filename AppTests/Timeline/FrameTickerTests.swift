import QuartzCore
import SciaCore
import SciaTesting
import Testing
@testable import Scia

/// 毎フレーム経過時間を通知するコンポーネントが、所有者の解放時に停止することを確認する。
@MainActor
@Suite(.failureState)
struct FrameTickerTests {
    private final class Counter {
        var count = 0
    }

    private func waitUntilStopped(_ ticker: FrameTicker) async throws {
        try await waitUntil { !ticker.isRunning }
    }

    @Test func stopsWhenTickAsksToStop() async throws {
        let counter = Counter()
        let ticker = FrameTicker(source: DisplayLinkFrameSource.shared) { _ in
            counter.count += 1
            return counter.count < 3
        }

        ticker.start()
        try await waitUntilStopped(ticker)

        #expect(!ticker.isRunning, "falseを返したあとも動作し続けています")
        #expect(counter.count == 3)
    }

    /// 動作中に画面が閉じられて所有者が解放されたら、ディスプレイリンクを停止する。
    /// ディスプレイリンクはターゲットを強参照するため、停止しないと所有者が解放されたあとも毎フレーム呼び出し続ける。
    @Test func stopsAfterOwnerIsReleased() async throws {
        var owner: Counter? = Counter()
        let ticker = FrameTicker(source: DisplayLinkFrameSource.shared) { [weak owner] _ in
            guard let owner else { return false }
            owner.count += 1
            return true
        }
        ticker.start()
        // 所有者が生きている間は、毎フレーム呼ばれ続ける。
        try await waitUntil { (owner?.count ?? 0) >= 2 }
        #expect(ticker.isRunning)

        owner = nil
        try await waitUntilStopped(ticker)

        #expect(!ticker.isRunning, "所有者が解放されたあとも動作し続けています")
    }
}
