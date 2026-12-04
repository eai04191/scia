import SciaTesting
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct ZoomingImageViewTests {
    private func image(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in }
    }

    @Test func zoomTakesPriorityOverImageDoubleTapOnly() throws {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let zoom = try #require(view.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first { $0.numberOfTapsRequired == 2 })
        let imageView = try #require(view.viewForZooming(in: view))
        let overlay = UIView()
        imageView.addSubview(overlay)
        let tap = UITapGestureRecognizer()
        overlay.addGestureRecognizer(tap)
        #expect(!zoom.shouldBeRequiredToFail(by: tap))
        tap.numberOfTapsRequired = 2
        #expect(zoom.shouldBeRequiredToFail(by: tap))

        let longPress = UILongPressGestureRecognizer()
        overlay.addGestureRecognizer(longPress)
        #expect(!zoom.shouldBeRequiredToFail(by: longPress))
        view.addGestureRecognizer(tap)
        #expect(!zoom.shouldBeRequiredToFail(by: tap))
    }

    /// 画面の中央に見えている点の、画像の中での位置。
    private func visibleCenter(of view: ZoomingImageView) throws -> CGPoint {
        let frame = try #require(view.imageFrame)
        return CGPoint(
            x: (view.contentOffset.x + view.bounds.width / 2 - frame.minX) / frame.width,
            y: (view.contentOffset.y + view.bounds.height / 2 - frame.minY) / frame.height
        )
    }

    /// サムネイルを拡大して見ている間に元の画像が届いても、倍率と見ている位置を保つ。
    @Test func replacingImageKeepsZoomAndVisiblePoint() throws {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        view.image = image(width: 400, height: 300)
        view.layoutIfNeeded()
        view.zoomScale = view.minimumZoomScale * 3
        view.contentOffset = CGPoint(x: 600, y: view.contentOffset.y + 50)
        let center = try visibleCenter(of: view)
        let width = try #require(view.imageFrame?.width)

        view.image = image(width: 1_600, height: 1_200)

        #expect(view.isZoomedIn)
        #expect(abs((view.imageFrame?.width ?? 0) - width) < 0.5)
        let after = try visibleCenter(of: view)
        #expect(abs(after.x - center.x) < 0.001)
        #expect(abs(after.y - center.y) < 0.001)
    }

    @Test func replacingImageWhileFittedStaysFitted() {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        view.image = image(width: 400, height: 300)
        view.layoutIfNeeded()

        view.image = image(width: 1_600, height: 1_200)

        #expect(!view.isZoomedIn)
        #expect(abs((view.imageFrame?.width ?? 0) - 400) < 0.5)
    }

    /// 一時的に小さいフレームになっている間に画像が届き、レイアウトの前に元の大きさへ戻っても、戻った大きさに収める。
    /// 開く遷移の途中などで起き、小さいフレームで決めた倍率のまま、画像が極端に小さく表示されていた。
    @Test func fitsToRestoredBoundsWhenImageArrivesWhileTemporarilySmall() {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        view.image = image(width: 400, height: 300)
        view.layoutIfNeeded()

        view.frame = CGRect(x: 0, y: 0, width: 40, height: 80)
        view.image = image(width: 1_600, height: 1_200)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.layoutIfNeeded()

        #expect(abs((view.imageFrame?.width ?? 0) - 400) < 0.5)
    }

    /// 小さいプレースホルダーを出したあとで大きな画像へ差し替えても、画面に収める。
    /// プレースホルダーの最小倍率が1を超えていると、倍率を1に戻す操作が切り上げられ、画像が1/10ほどに縮んで出ていた。
    @Test func fitsToBoundsWhenReplacingPlaceholderWithLargeImage() {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        view.image = image(width: 32, height: 32)
        view.layoutIfNeeded()

        view.image = image(width: 1_600, height: 1_200)
        view.layoutIfNeeded()

        #expect(abs((view.imageFrame?.width ?? 0) - 400) < 0.5)
    }

    /// 元の大きさの分からない小さい画像が届いたら、画面に収めた大きさから等倍へアニメーションで縮小する。
    /// 縮小する途中の見えているフレームは、開始時は画面に収めたフレームのまま、終了時は等倍のフレームにする。
    @Test func shrinksToNaturalSizeGraduallyWhenItBecomesKnown() throws {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let small = image(width: 100, height: 100)
        view.image = small
        view.layoutIfNeeded()
        let fitted = try #require(view.presentedImageFrame)
        #expect(abs(fitted.width - 400) < 0.5)

        view.setNaturalSize(small.size, duration: 0.3)

        #expect(abs((view.imageFrame?.width ?? 0) - 100) < 0.5, "等倍へ行き着きません: \(String(describing: view.imageFrame))")
        #expect(view.layer.animationKeys()?.isEmpty == false || view.subviews.contains { $0.layer.animationKeys()?.isEmpty == false }, "等倍へ1フレームで縮小しています")
    }

    /// 拡大して見ている間に元の大きさが分かっても、見ている大きさを変えない。
    @Test func keepsZoomWhenNaturalSizeBecomesKnownWhileZoomedIn() {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        view.image = image(width: 100, height: 100)
        view.layoutIfNeeded()
        view.zoomScale = view.minimumZoomScale * 2
        let width = view.imageFrame?.width ?? 0

        view.setNaturalSize(CGSize(width: 100, height: 100), duration: 0.3)

        #expect(abs((view.imageFrame?.width ?? 0) - width) < 0.5)
    }

    /// 等倍へ縮小している間に依頼された処理は、縮小し終えてから行う。重い処理を縮小アニメーションに重ねて、止まって見えないようにするため。
    @Test func actionWaitsForShrinkToFinish() async throws {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let small = image(width: 100, height: 100)
        view.image = small
        view.layoutIfNeeded()
        var ran = false

        view.setNaturalSize(small.size, duration: 0.3)
        view.afterZoomAnimation { ran = true }

        #expect(!ran, "縮小している途中に行いました")
        try await waitUntil { ran }
    }

    /// アニメーション中でなければ、依頼された処理をすぐに行う。
    @Test func actionRunsImmediatelyWhenIdle() {
        let view = ZoomingImageView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        view.image = image(width: 100, height: 100)
        view.layoutIfNeeded()
        var ran = false

        view.afterZoomAnimation { ran = true }

        #expect(ran)
    }
}

/// 縦横比の違う画像が届いたときに、前のフレームから新しいフレームへアニメーションで変更する。
@MainActor
@Suite(.failureState)
struct ZoomingImageViewResizeTests {
    private func image(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in }
    }

    private func makeView() throws -> (UIWindow, UIView, ZoomingImageView, LayerClock) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        let clock = LayerClock(freezing: window.layer)
        let container = UIView(frame: window.bounds)
        let view = ZoomingImageView(frame: container.bounds)
        container.addSubview(view)
        window.addSubview(container)
        window.isHidden = false
        view.image = image(width: 32, height: 18)
        view.layoutIfNeeded()
        CATransaction.flush()
        return (window, container, view, clock)
    }

    /// 見えている画像のフレームを、親ビューの座標系で表したもの。差し替えで自身の原点が動くため、親ビュー側で比べる。
    private func shown(_ view: ZoomingImageView, in container: UIView) -> CGRect? {
        view.presentedImageFrame.map { view.convert($0, to: container) }
    }

    private func placed(_ view: ZoomingImageView, in container: UIView) -> CGRect? {
        view.imageFrame.map { view.convert($0, to: container) }
    }

    private func isClose(_ a: CGRect?, _ b: CGRect?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.minX - b.minX) < 0.5 && abs(a.minY - b.minY) < 0.5 && abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }

    /// 16:9のblurhashから縦長の画像へ替わると、見えているフレームは前のフレームから始まり、アニメーション終了後は新しいフレームになる。1フレームで新しいフレームへ切り替わらない。
    @Test func movesFromPreviousFrame() async throws {
        let (window, container, view, clock) = try makeView()
        defer { window.isHidden = true }
        let start = view.convert(try #require(view.imageFrame), to: container)

        view.setImage(image(width: 1_000, height: 1_500), crossfadeDuration: 0.15, resizeDuration: 0.3)

        #expect(isClose(shown(view, in: container), start), "前のフレームから始まりません: \(String(describing: shown(view, in: container))) 前: \(start)")
        try await clock.advance(by: LayerClock.frame * 6)
        let middle = try #require(shown(view, in: container))
        #expect(!isClose(middle, start) && !isClose(middle, placed(view, in: container)), "途中のフレームになっていません: \(middle)")
        try await clock.advance(by: 1)
        try await waitUntil { container.subviews.count <= 1 }
        #expect(isClose(shown(view, in: container), placed(view, in: container)))
    }

    /// フレームをアニメーションしている途中にピンチを始めたら、画像ビューのフレームを表示し、重ねたビューはフェードアウトして外す。アニメーションがピンチを妨げない。
    @Test func pinchDuringResizeHandsOverToImage() async throws {
        let (window, container, view, clock) = try makeView()
        defer { window.isHidden = true }
        view.setImage(image(width: 1_000, height: 1_500), crossfadeDuration: 0.15, resizeDuration: 0.3)
        try await clock.advance(by: LayerClock.frame * 6)

        view.scrollViewWillBeginZooming(view, with: nil)

        #expect(isClose(shown(view, in: container), placed(view, in: container)), "ピンチを始めても重ねたビューのフレームのままです")
        try await clock.advance(by: 1)
        try await waitUntil { container.subviews.count <= 1 }
    }
}
