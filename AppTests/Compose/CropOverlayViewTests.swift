import Testing
import UIKit
@testable import Scia

/// トリミングのオーバーレイ枠。回転中は、親のキャンバスごと縮小して回転させる。
@MainActor
@Suite(.failureState)
struct CropOverlayViewTests {
    /// 四隅のハンドルと枠線。枠線は`dimViews`の後ろに足した5つ目の子で、ハンドルとグリッドの線はその子。ハンドルだけが白く塗られている。
    private func handles(of overlay: CropOverlayView) -> [UIView] {
        overlay.subviews[4].subviews.filter { $0.backgroundColor == .white }
    }

    /// キャンバスの縮小率の逆数でハンドルを太く長く描き、画面上では縮小前と同じサイズに見せる。
    /// 縮小したまま描くと、回転開始のフレームでハンドルが1フレームで小さくなってしまう。
    @Test func handlesKeepOnScreenSizeWhileScaled() {
        let overlay = CropOverlayView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        overlay.box = CGRect(x: 20, y: 200, width: 360, height: 200)
        overlay.layoutIfNeeded()
        let unscaled = handles(of: overlay).map(\.frame.size)

        overlay.drawingScale = 0.5

        let scaled = handles(of: overlay).map { CGSize(width: $0.frame.width * 0.5, height: $0.frame.height * 0.5) }
        #expect(scaled == unscaled)
        #expect(overlay.subviews[4].layer.borderWidth * 0.5 == 1)

        overlay.drawingScale = 1
        #expect(handles(of: overlay).map(\.frame.size) == unscaled)
    }

    /// 枠外を暗くするオーバーレイは、自身のboundsの外まで広がる。回転中にキャンバスごと縮小しても、画面内の画像を暗く保ったまま回転させるため。
    @Test func dimmingReachesBeyondBounds() {
        let overlay = CropOverlayView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        overlay.box = CGRect(x: 20, y: 200, width: 360, height: 200)
        overlay.layoutIfNeeded()
        let dims = overlay.subviews.prefix(4)
        let covered = dims.map(\.frame).reduce(CGRect.null) { $0.union($1) }

        #expect(covered.contains(overlay.bounds.insetBy(dx: -800, dy: -800)))
    }
}
