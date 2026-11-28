import CoreGraphics
import Testing
@testable import SciaCore

/// 「外観」の「投稿」の見本の拡大と移動（docs/appearance.mdの「拡大と移動」）。
struct AppearancePreviewZoomTests {
    private let viewport = CGSize(width: 400, height: 300)

    /// 見本の場所に収まる見本は、等倍のまま縮めない。収まらなければ、上下の余白を残して縮める。
    @Test func fitScaleNeverExceedsActualSize() {
        #expect(AppearancePreviewZoom.fitScale(content: CGSize(width: 400, height: 200), viewport: viewport, margin: 16) == 1)
        #expect(AppearancePreviewZoom.fitScale(content: CGSize(width: 400, height: 536), viewport: viewport, margin: 16) == 0.5)
    }

    /// 全体の表示では、見本を上下左右の真ん中に置く。
    @Test func fittedCentersContent() {
        let zoom = AppearancePreviewZoom.fitted(content: CGSize(width: 400, height: 536), viewport: viewport, margin: 16)
        #expect(zoom.origin == CGPoint(x: 100, y: 16))
    }

    /// グリッドの見出しを外側に置く画面では、見本の左右と上下に見出しの場所を空けて縮める。上下は見出しの高さと余白の大きいほうを空ける。
    @Test func fitLeavesRoomForLabels() {
        let labels = CGSize(width: 20, height: 10)
        #expect(AppearancePreviewZoom.fitScale(content: CGSize(width: 400, height: 200), viewport: viewport, margin: 16, labelSpace: labels) == 0.9)
        let zoom = AppearancePreviewZoom.fitted(content: CGSize(width: 400, height: 200), viewport: viewport, margin: 16, labelSpace: labels)
        #expect(zoom.origin.x == 20)
    }

    /// 強調する場所が見えていれば動かさない。外にあれば、入るまで最短の距離だけ動かす。
    @Test func revealingMovesTheShortestDistance() {
        let zoom = AppearancePreviewZoom(scale: 2, origin: CGPoint(x: -100, y: -100))
        #expect(zoom.revealing(CGRect(x: 100, y: 100, width: 20, height: 20), viewport: viewport, margin: 8) == zoom)
        let moved = zoom.revealing(CGRect(x: 230, y: 10, width: 20, height: 10), viewport: viewport, margin: 8)
        #expect(moved.scale == 2)
        #expect(moved.origin == CGPoint(x: -108, y: -12))
    }

    /// 見本の場所より大きい場所は、左上を見せる。
    @Test func revealingTooLargeShowsTopLeading() {
        let zoom = AppearancePreviewZoom(scale: 4, origin: .zero)
        let moved = zoom.revealing(CGRect(x: 50, y: 40, width: 200, height: 100), viewport: viewport, margin: 8)
        #expect(moved.position(of: CGPoint(x: 50, y: 40)) == CGPoint(x: 8, y: 8))
    }

    /// 見本の場所の高さを変えても、倍率と真ん中に見えていた点を保つ。
    @Test func resizingKeepsTheCenterPoint() {
        let zoom = AppearancePreviewZoom(scale: 3, origin: CGPoint(x: -50, y: -70))
        let center = zoom.point(at: CGPoint(x: 200, y: 150))
        let resized = zoom.keepingCenter(from: viewport, to: CGSize(width: 400, height: 500))
        #expect(resized.scale == 3)
        #expect(resized.point(at: CGPoint(x: 200, y: 250)) == center)
    }

    /// ガイド線の色は、アクセントカラーの色相に近い候補を外して選ぶ。灰色に近いアクセントカラーでは外さない。
    @Test func paletteAvoidsTheAccentHue() {
        let hues: [CGFloat] = [0.78, 0.47, 0.08, 0.66]
        #expect(AppearanceGuidePalette.indices(candidateHues: hues, accentHue: 0.06, accentSaturation: 0.9, count: 3) == [0, 1, 3])
        #expect(AppearanceGuidePalette.indices(candidateHues: hues, accentHue: 0.95, accentSaturation: 0.9, count: 3) == [0, 1, 2])
        #expect(AppearanceGuidePalette.indices(candidateHues: hues, accentHue: 0.08, accentSaturation: 0.05, count: 3) == [0, 1, 2])
    }
}
