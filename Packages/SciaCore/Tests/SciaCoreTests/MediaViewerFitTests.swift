import CoreGraphics
import Testing
@testable import SciaCore

struct MediaViewerFitTests {
    /// Dynamic Island搭載機種の縦向き画面サイズ。上部の62ptを避ける。
    private let screen = CGSize(width: 402, height: 874)
    private let island = MediaViewerFit.Edges(top: 62)

    /// 縦長画像は回避領域を除いた高さに収め、Dynamic Islandの下から画面下端までに配置する。
    @Test func tallImageStaysBelowIsland() {
        let frame = MediaViewerFit.frame(contentSize: CGSize(width: 1000, height: 3000), in: screen, avoiding: island)
        #expect(frame.minY == 62)
        #expect(frame.maxY == 874)
        #expect(abs(frame.height - 812) < 0.001)
    }

    /// 回避領域に重ならない横長画像は、通常どおり画面中央に配置する。
    @Test func wideImageStaysCentered() {
        let frame = MediaViewerFit.frame(contentSize: CGSize(width: 2000, height: 1000), in: screen, avoiding: island)
        #expect(frame == CGRect(x: 0, y: 336.5, width: 402, height: 201))
    }

    /// 中央に配置するとDynamic Islandに重なる高さの画像は、重ならない位置まで下げる。
    @Test func pushesImageOutOfIsland() {
        let margins = MediaViewerFit.margins(contentSize: CGSize(width: 402, height: 780), in: screen, avoiding: island)
        #expect(margins.top == 62)
        #expect(margins.bottom == 32)
    }

    /// ズームして回避領域にかかるサイズに広がるときは、フィット位置から画面上端へ連続的に移動し、ジャンプしない。
    @Test func zoomingIntoAvoidedAreaIsContinuous() {
        let atFit = MediaViewerFit.margins(contentSize: CGSize(width: 402, height: 812), in: screen, avoiding: island)
        let slightlyLarger = MediaViewerFit.margins(contentSize: CGSize(width: 402, height: 812.1), in: screen, avoiding: island)
        let full = MediaViewerFit.margins(contentSize: CGSize(width: 402, height: 874), in: screen, avoiding: island)
        #expect(atFit.top == 62)
        #expect(abs(slightlyLarger.top - 61.9) < 0.001)
        #expect(full == .zero)
    }

    /// 画面より大きく拡大した場合は回避領域にも描画し、余白を付けない。
    @Test func largerThanScreenHasNoMargins() {
        let margins = MediaViewerFit.margins(contentSize: CGSize(width: 900, height: 2000), in: screen, avoiding: island)
        #expect(margins == .zero)
    }

    /// 横向きでは左右の回避領域を除いた幅に収める。
    @Test func landscapeAvoidsSides() {
        let edges = MediaViewerFit.Edges(left: 62, right: 62)
        let frame = MediaViewerFit.frame(contentSize: CGSize(width: 1600, height: 900), in: CGSize(width: 874, height: 402), avoiding: edges)
        #expect(frame.minX >= 62)
        #expect(frame.maxX <= 874 - 62 + 0.001)
    }

    /// iPhone 16 Pro縦向きのシステム予約領域（上端の横幅いっぱいのバー領域）。
    private let topBand = [CGRect(x: 0, y: 0, width: 402, height: 54)]
    /// 閉じた状態のiPhone Duo外側画面（466×678pt）のシステム予約領域。右上隅のカメラと、それを含む右端のステータスバー領域。
    private let duoScreen = CGSize(width: 466, height: 678)
    private let duoRegions = [CGRect(x: 399.67, y: 29.33, width: 37, height: 37), CGRect(x: 382, y: 0, width: 84, height: 174)]

    /// 縦長画像は上端の予約領域に重なるため、上側を避ける。
    @Test func tallImageAvoidsTopBand() {
        let edges = MediaViewerFit.edges(for: CGSize(width: 600, height: 2000), avoiding: topBand, in: screen)
        #expect(edges == MediaViewerFit.Edges(top: 54))
    }

    /// 中央に配置しても予約領域に重ならない横長画像は、回避余白を設けない。
    @Test func wideImageIgnoresTopBand() {
        let edges = MediaViewerFit.edges(for: CGSize(width: 1600, height: 900), avoiding: topBand, in: screen)
        #expect(edges == .zero)
    }

    /// 横向きで左端に沿った予約領域に重なる画像は、左側を避ける。
    @Test func sideBandAvoidsThatSide() {
        let edges = MediaViewerFit.edges(for: CGSize(width: 3000, height: 1000), avoiding: [CGRect(x: 0, y: 0, width: 54, height: 402)], in: CGSize(width: 874, height: 402))
        #expect(edges == MediaViewerFit.Edges(left: 54))
    }

    /// Duoで予約領域に重ならない横長・縦長画像は、画面いっぱいにフィットさせる。
    @Test func duoUsesFullScreenWhenClearOfRegions() {
        #expect(MediaViewerFit.edges(for: CGSize(width: 1600, height: 900), avoiding: duoRegions, in: duoScreen) == .zero)
        #expect(MediaViewerFit.edges(for: CGSize(width: 600, height: 2000), avoiding: duoRegions, in: duoScreen) == .zero)
    }

    /// Duoで予約領域に重なる正方形画像は、右を避けると382pt角に縮小してしまうため、上を避けて466pt角のまま下へずらす。
    @Test func duoSquareMovesBelowBand() {
        let edges = MediaViewerFit.edges(for: CGSize(width: 1200, height: 1200), avoiding: duoRegions, in: duoScreen)
        #expect(edges == MediaViewerFit.Edges(top: 174))
        let frame = MediaViewerFit.frame(contentSize: CGSize(width: 1200, height: 1200), in: duoScreen, avoiding: edges)
        #expect(abs(frame.width - 466) < 0.001)
        #expect(frame.minY >= 174)
    }

    /// 画面外にはみ出した領域は無視する。
    @Test func ignoresOutsideOfBounds() {
        let regions = [CGRect(x: -10, y: -20, width: 422, height: 74), CGRect(x: 500, y: 0, width: 10, height: 10)]
        #expect(MediaViewerFit.edges(for: CGSize(width: 600, height: 2000), avoiding: regions, in: screen) == MediaViewerFit.Edges(top: 54))
    }

    /// 拡大した横長画像で代替テキストの編集を始めると、表示中の部分（画面との交差領域）だけを縮小して収める。
    /// 画像全体のアスペクト比で回避する辺を判定すると予約領域にかからない結果になるが、実際に表示されている正方形部分は上端まで届いて予約領域に重なる。
    @Test func visiblePartOfZoomedImageAvoidsTopBand() {
        let editable = CGSize(width: 402, height: 400)
        #expect(MediaViewerFit.edges(for: CGSize(width: 1608, height: 402), avoiding: topBand, in: editable) == .zero)
        let visible = CGRect(x: -603, y: 236, width: 1608, height: 402).intersection(CGRect(origin: .zero, size: screen)).size
        #expect(MediaViewerFit.edges(for: visible, avoiding: topBand, in: editable) == MediaViewerFit.Edges(top: 54))
    }
}
