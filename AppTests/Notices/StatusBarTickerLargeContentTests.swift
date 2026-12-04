import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 大きい文字の設定で、ステータスバーの通知を長押しの拡大表示で読んでいる間は、次の通知へ進めず、消さない。
/// 読んでいる途中で消えると、指を離しても選択したことにならず、通知タブを開けない。
@MainActor
@Suite(.serialized, .failureState)
struct StatusBarTickerLargeContentTests {
    private func tickerView(in scene: UIWindowScene) -> StatusBarTickerView? {
        func find(_ view: UIView) -> StatusBarTickerView? {
            (view as? StatusBarTickerView) ?? view.subviews.lazy.compactMap(find).first
        }
        return scene.windows.lazy.compactMap(find).first
    }

    @Test func holdsWhileTheLargeContentViewerIsShown() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let clock = TestClock()
        let ticker = StatusBarTicker(settings: AppDependencies.settings, tuning: TuningStore(defaults: nil), clock: clock)
        ticker.scene = { scene }
        defer { ticker.clear() }
        var tapped = 0
        ticker.onTap = { tapped += 1 }
        let account = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil)
        ticker.receive(StatusBarTickerItem(id: "1", kind: .favourite, account: account, subject: .text(RichText.plain("本文", emojis: []))))
        let view = try #require(tickerView(in: scene))
        view.layoutIfNeeded()
        // 選択した場所は、見えているカプセルのフレームで判定する。広がりきる前に選択すると、描画が確定しているかどうかで、
        // 広がり始めの小さいフレームか、広がったフレームかが変わるため、レイヤーの時計で広がりきるまで進めてから選択する。
        let layerClock = LayerClock(freezing: try #require(view.window).layer)
        try await layerClock.runUntilIdle()
        let capsule = try #require(view.subviews.first { $0.isAccessibilityElement })
        let point = CGPoint(x: capsule.frame.midX, y: capsule.frame.midY)
        let interaction = UILargeContentViewerInteraction(delegate: view)

        #expect(view.largeContentViewerInteraction(interaction, itemAt: point) != nil)
        try await clock.advance(by: .seconds(60), afterSleeping: .milliseconds(200))
        try await waitUntil { clock.sleeperCount(remaining: .milliseconds(200)) >= 1 }

        #expect(view.isExpanded)

        view.largeContentViewerInteraction(interaction, didEndOn: capsule, at: point)
        #expect(tapped == 1)
        clock.advance(by: .seconds(1))
        try await waitUntil { !view.isExpanded }
    }
}
