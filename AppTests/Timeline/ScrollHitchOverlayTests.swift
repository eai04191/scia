import SciaCore
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct ScrollHitchOverlayTests {
    @Test func accumulatesScrollsAndFlushesThrottledFramesAtFinish() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        var now = 0.0
        let overlay = ScrollHitchOverlayView(now: { now })
        window.addSubview(overlay)
        let monitor = ScrollHitchMonitor()
        monitor.start(in: window)
        defer { _ = monitor.stop() }
        monitor.recordFrame(timestamp: 0, targetTimestamp: 0.01)
        let initial = overlay.displayedText
        now = 0.03
        monitor.recordFrame(timestamp: 0.03, targetTimestamp: 0.04)
        #expect(overlay.displayedText == initial)
        now = 1
        let summary = monitor.stop()
        #expect(summary.droppedFrames == 2)
        #expect(overlay.snapshot.hitches == summary)
        #expect(overlay.snapshot.duration == 1)
        #expect(overlay.displayedText == ScrollHitchTexts.summary(overlay.snapshot))
        now = 10
        monitor.start(in: window)
        #expect(overlay.snapshot.hitches.droppedFrames == 2)
        #expect(overlay.snapshot.duration == 1)
        monitor.recordFrame(timestamp: 10, targetTimestamp: 10.01)
        now = 10.3
        monitor.recordFrame(timestamp: 10.3, targetTimestamp: 10.31)
        #expect(overlay.snapshot.hitches.droppedFrames == 31)
        #expect(overlay.displayedText == ScrollHitchTexts.summary(overlay.snapshot))
    }

    @Test func resetDuringScrollAndHiddenStateKeepExpectedTotals() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        var now = 0.0
        let overlay = ScrollHitchOverlayView(now: { now })
        window.addSubview(overlay)
        let monitor = ScrollHitchMonitor()
        monitor.start(in: window)
        defer { _ = monitor.stop() }
        monitor.recordFrame(timestamp: 0, targetTimestamp: 0.01)
        now = 0.03
        monitor.recordFrame(timestamp: 0.03, targetTimestamp: 0.04)
        overlay.reset()
        #expect(overlay.snapshot.hitches.droppedFrames == 0)
        #expect(overlay.snapshot.duration == 0)
        #expect(overlay.snapshot.millisecondsPerSecond == nil)
        now = 1
        monitor.recordFrame(timestamp: 1, targetTimestamp: 1.01)
        now = 1.03
        monitor.recordFrame(timestamp: 1.03, targetTimestamp: 1.04)
        #expect(overlay.snapshot.hitches.droppedFrames == 2)
        ScrollHitchOverlay.setShown(false, in: window)
        let retained = overlay.snapshot
        now = 10
        monitor.recordFrame(timestamp: 10, targetTimestamp: 10.01)
        _ = monitor.stop()
        #expect(overlay.snapshot == retained)
        #expect(overlay.isHidden)
        ScrollHitchOverlay.setShown(true, in: window)
        #expect(!overlay.isHidden)
        #expect(overlay.snapshot == retained)
        #expect(overlay.isUserInteractionEnabled == false)
        #expect(window.subviews.compactMap { $0 as? ScrollHitchOverlayView }.count == 1)
        overlay.reset()
        #expect(overlay.snapshot.duration == 0)
        #expect(overlay.snapshot.hitches.droppedFrames == 0)
    }

    @Test func otherWindowsAndOlderMonitorsCannotOverwriteDisplay() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let otherWindow = UIWindow(windowScene: scene)
        ScrollHitchOverlay.setShown(true, in: window)
        let overlay = try #require(ScrollHitchOverlay.view(in: window))
        let first = ScrollHitchMonitor()
        let second = ScrollHitchMonitor()
        let other = ScrollHitchMonitor()
        first.start(in: window)
        second.start(in: window)
        other.start(in: otherWindow)
        defer {
            _ = first.stop()
            _ = second.stop()
            _ = other.stop()
        }
        let expected = overlay.displayedText
        first.recordFrame(timestamp: 0, targetTimestamp: 0.01)
        first.recordFrame(timestamp: 1, targetTimestamp: 1.01)
        _ = first.stop()
        _ = other.stop()
        #expect(overlay.displayedText == expected)
        #expect(ScrollHitchOverlay.view(in: otherWindow) == nil)
    }

    @Test func deactivatingSceneExcludesInactiveTime() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        var now = 0.0
        let overlay = ScrollHitchOverlayView(now: { now })
        window.addSubview(overlay)
        let monitor = ScrollHitchMonitor()
        monitor.start(in: window)
        defer { _ = monitor.stop() }
        let delegate = SceneDelegate()
        delegate.window = window
        now = 1
        (delegate as any UIWindowSceneDelegate).sceneWillResignActive?(scene)
        now = 100
        #expect(overlay.snapshot.duration == 1)
        monitor.recordFrame(timestamp: 100, targetTimestamp: 100.01)
        monitor.recordFrame(timestamp: 101, targetTimestamp: 101.01)
        #expect(overlay.snapshot.hitches.droppedFrames == 0)
        monitor.start(in: window)
        now = 102
        _ = monitor.stop()
        #expect(overlay.snapshot.duration == 3)
    }

    @Test func releasingMonitorFinishesWithLastMeasuredValue() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        var now = 0.0
        let overlay = ScrollHitchOverlayView(now: { now })
        window.addSubview(overlay)
        do {
            let monitor = ScrollHitchMonitor()
            monitor.start(in: window)
            monitor.recordFrame(timestamp: 0, targetTimestamp: 0.01)
            now = 0.03
            monitor.recordFrame(timestamp: 0.03, targetTimestamp: 0.04)
        }
        now = 100
        #expect(overlay.snapshot.hitches.droppedFrames == 2)
        #expect(overlay.snapshot.duration == 0.03)
        #expect(overlay.displayedText == ScrollHitchTexts.summary(overlay.snapshot))
    }
}
