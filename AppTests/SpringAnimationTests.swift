import SciaTesting
import Testing
import UIKit
@testable import Scia

/// スプリングアニメーション（`animateSpring`）の開始と停止の挙動。
@MainActor
@Suite(.failureState)
struct SpringAnimationTests {
    private func makeWindow() throws -> (UIWindow, UIView, LayerClock) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        let clock = LayerClock(freezing: window.layer)
        let view = UIView(frame: CGRect(x: 20, y: 100, width: 100, height: 40))
        window.addSubview(view)
        window.isHidden = false
        CATransaction.flush()
        return (window, view, clock)
    }

    /// アニメーション外で不透明度を0に設定した直後にフェードインを開始すると、直前に設定した0からアニメーションが始まる。
    /// テキストの入れ替え（リンクカードのテキストなど）で、画面に残っている前の不透明度から始めると、フェードアウト中の前のテキストと重なって見えるため。
    /// 同じビューの位置を同時にアニメーションしていても同じ挙動になる。
    @Test func fadeStartsFromValueSetJustBefore() async throws {
        let (window, view, clock) = try makeWindow()
        defer { window.isHidden = true }

        UIView.performWithoutAnimation { view.alpha = 0 }
        UIView.animateSpring(duration: 0.4, in: window) { view.frame.origin.x = 200 }
        UIView.animateSpring(duration: 0.4, delay: 0.1, in: view) { view.alpha = 1 }
        try await clock.advance(by: LayerClock.frame)

        let opacity = try #require(view.layer.presentation()).opacity
        #expect(opacity < 0.05, "不透明度が\(opacity)から始まりました")
    }

    /// フェードインの途中で`stopFading`を呼ぶと、残りのアニメーションを加算せずその不透明度で停止する。
    @Test func stopFadingStopsImmediately() async throws {
        let (window, view, clock) = try makeWindow()
        defer { window.isHidden = true }
        UIView.performWithoutAnimation { view.alpha = 0 }
        CATransaction.flush()

        UIView.animateSpring(duration: 0.4, in: view) { view.alpha = 1 }
        try await clock.advance(by: LayerClock.frame * 5)
        view.stopFading(at: 0)
        CATransaction.flush()
        try await clock.advance(by: LayerClock.frame)

        #expect(try #require(view.layer.presentation()).opacity == 0)
        #expect(view.layer.animationKeys()?.isEmpty ?? true, "\(view.layer.animationKeys() ?? [])")
    }

    /// アニメーション途中で位置とサイズのアニメーションを外すと、指定したフレームに即座に配置され、残りの移動が加算されて動き続けない。
    @Test func removeAnimationsPlacesAtNewFrame() async throws {
        let (window, view, clock) = try makeWindow()
        defer { window.isHidden = true }

        UIView.animateSpring(duration: 0.4, in: view) { view.frame = CGRect(x: 200, y: 300, width: 160, height: 60) }
        try await clock.advance(by: LayerClock.frame * 5)
        UIView.removeAnimations(of: ["bounds", "position"], in: view)
        UIView.performWithoutAnimation { view.frame = CGRect(x: 10, y: 10, width: 50, height: 50) }
        CATransaction.flush()
        try await clock.advance(by: LayerClock.frame)

        #expect(try #require(view.layer.presentation()).frame == CGRect(x: 10, y: 10, width: 50, height: 50))
    }
}
