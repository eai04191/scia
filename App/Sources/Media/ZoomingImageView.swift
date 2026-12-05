import SciaCore
import UIKit

/// 画像を画面に収めて出し、ピンチとダブルタップで拡大する。画面より小さい画像は、引き伸ばさずに等倍で出す。
final class ZoomingImageView: UIScrollView, UIScrollViewDelegate {
    /// ダブルタップで拡大するとき、画面に収めた大きさの何倍にするか。
    private static let doubleTapZoomScale: CGFloat = 2.5
    /// 等倍が画面に収めた大きさのこの割合以上なら、等倍ではなく画面に収める。端にわずかなgapだけが残る表示を避けるため。
    private static let nearFitRatio: CGFloat = 0.9
    /// ピンチを終えた倍率が、画面に収める倍率とこの割合以内の差なら、画面に収める倍率へ寄せる。
    private static let fitSnapTolerance: CGFloat = 0.15

    /// 等倍で出したときの大きさ。画像の1ピクセルを1ポイントにする。分からなければnilにし、画面に収める。
    /// サムネイルを出している間も元の画像の大きさで決めるよう、出している画像とは別に、`image`より先に設定する。
    var naturalSize: CGSize?

    private let imageView = DynamicRangeFollowingImageView()
    var onSingleTap: (() -> Void)?
    /// ダブルタップして拡大するときと、戻すときの時間。UIScrollViewの`animated`の拡大は時間を変えられないため、自前でアニメーションする。
    var doubleTapZoomDuration: TimeInterval = 0.2
    /// ダブルタップによる拡大・縮小、または等倍へ縮めるアニメーションが実行中か。
    private var isAnimatingZoom = false
    /// 拡大・縮小アニメーションの開始世代。途中で次のアニメーションを始めたら、古い完了コールバックを無視するために使う。
    private var zoomAnimationGeneration = 0
    /// 拡大や縮小の動きが終わるのを待っている処理。
    private var actionsAfterZoom: [@MainActor () -> Void] = []

    /// 拡大や縮小の動きと、指でのピンチやスクロールが終わってから`action`を行う。どちらもしていなければすぐに行う。
    /// メインスレッドで重い処理を、動きの途中に重ねて止まって見えないようにするのに使う。
    func afterZoomAnimation(_ action: @escaping @MainActor () -> Void) {
        actionsAfterZoom.append(action)
        runActionsAfterZoom()
    }

    /// 動きも指での操作もしていなければ、待っている処理を行う。動きを指で止めたときは、指を離して止まるまで待つ。
    private func runActionsAfterZoom() {
        guard !actionsAfterZoom.isEmpty, !isAnimatingZoom, !isTracking, !isDragging, !isDecelerating, !isZooming, !isZoomBouncing else { return }
        let actions = actionsAfterZoom
        actionsAfterZoom = []
        actions.forEach { $0() }
    }

    var image: UIImage? {
        get { imageView.image }
        set { setImage(newValue, crossfadeDuration: 0) }
    }

    /// 画像を差し替える。`crossfadeDuration`が0より大きければ、前の画像をその時間で薄くして入れ替える。
    func setImage(_ newImage: UIImage?, crossfadeDuration: TimeInterval) {
        let wasAtRest = isAtRest
        if newImage !== imageView.image {
            imageView.fadeOutCurrentImage(duration: crossfadeDuration)
        }
        if newImage !== imageView.image {
            setAnimation(nil)
        }
        imageView.image = newImage
        imageView.isHidden = newImage == nil
        // サムネイルから元の画像へ差し替えたときは、見ている位置を保つため、倍率を変えていれば画面上の大きさを変えない。
        updateZoomScales(resetting: wasAtRest)
    }

    /// 縦横比の違う画像に差し替えたら、前の画像の枠から新しい枠へ`resizeDuration`秒かけて動かす。開いたときの倍率のままのときだけ動かし、拡大していれば`setImage(_:crossfadeDuration:)`と同じく見ている大きさを保つ。
    /// 新しい画像は伸ばさず、動いていく枠で切り抜いて描く。開閉の複製と同じ見え方にするため。
    /// 画像のビューは新しい枠に置いたまま隠し、手前に重ねたビューを動かす。動いている途中にピンチやスクロールを始めたら、重ねたビューを薄くして外す。
    func setImage(_ newImage: UIImage?, crossfadeDuration: TimeInterval, resizeDuration: TimeInterval) {
        let previousImage = imageView.image
        let previousAspect = previousImage.flatMap { $0.size.height > 0 ? $0.size.width / $0.size.height : nil }
        guard resizeDuration > 0, isAtRest, let container = superview, window != nil, let previousImage, let previousAspect,
              let newImage, newImage.size.height > 0, abs(newImage.size.width / newImage.size.height - previousAspect) > 0.01
        else {
            setImage(newImage, crossfadeDuration: crossfadeDuration)
            return
        }
        let from = imageView.convert(imageView.bounds, to: container)
        cancelResize()
        setImage(newImage, crossfadeDuration: 0)
        let to = imageView.convert(imageView.bounds, to: container)
        let overlay = UIView(frame: from)
        overlay.clipsToBounds = true
        overlay.isUserInteractionEnabled = false
        for image in [newImage, previousImage] {
            let view = UIImageView(image: image)
            view.contentMode = .scaleAspectFill
            view.frame = overlay.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(view)
        }
        let fading = overlay.subviews[1]
        container.insertSubview(overlay, aboveSubview: self)
        imageView.alpha = 0
        resizeOverlay = overlay
        resizeStartFrame = from
        UIView.animateSpring(duration: crossfadeDuration, in: fading) {
            fading.alpha = 0
        }
        UIView.animateSpring(duration: resizeDuration, in: overlay) {
            overlay.frame = to
        } completion: { [weak self] in
            guard let self, self.resizeOverlay === overlay else { return }
            self.resizeOverlay = nil
            self.imageView.alpha = 1
            overlay.removeFromSuperview()
        }
    }

    /// 縦横比の違う画像へ枠を動かしている間、画像のビューの代わりに見せている、手前に重ねたビュー。
    private var resizeOverlay: UIView?
    /// 枠を動かし始めたときの、前の画像の枠。重ねたビューの親の座標。
    private var resizeStartFrame: CGRect = .zero

    /// 枠を動かしている途中なら、画像のビューを見せ、重ねたビューをフェードアウトして外す。止めた位置から新しいフレームへ1フレームで跳ばないよう、フェードアウトさせて切り替える。
    private func cancelResize() {
        guard let overlay = resizeOverlay else { return }
        resizeOverlay = nil
        imageView.alpha = 1
        if let presented = overlay.layer.presentation() {
            overlay.layer.removeAllAnimations()
            overlay.frame = presented.frame
        }
        UIView.animateSpring(duration: Self.resizeCancelFadeDuration, in: overlay) {
            overlay.alpha = 0
        } completion: {
            overlay.removeFromSuperview()
        }
    }

    private static let resizeCancelFadeDuration: TimeInterval = 0.15

    /// コマを送っている動く画像。`image`を差し替えると止める。
    private(set) var animation: AnimatedImage?

    /// `image`の代わりに、`animation`のコマを最初のコマから送る。nilなら止めて`image`を描く。
    /// 画像の枠、倍率、開閉の複製は`image`の大きさで決めたまま、描く中身だけを、並べたコマの画像と表示する範囲のアニメーションで替える。
    func setAnimation(_ animation: AnimatedImage?) {
        self.animation = animation
        imageView.layer.removeAnimation(forKey: Self.animationContentsKey)
        imageView.layer.removeAnimation(forKey: Self.animationFramesKey)
        guard let animation else { return }
        let frames = AnimatedEmojiOverlay.frameAnimation(of: animation, mediaTime: 0)
        // 描く画像は`UIImageView`が`image`で決めるので、並べた画像に替えるのもアニメーションで行い、止めたら`image`に戻るようにする。
        let contents = CABasicAnimation(keyPath: "contents")
        contents.fromValue = animation.sheet
        contents.toValue = animation.sheet
        contents.duration = frames.duration
        contents.repeatCount = .infinity
        contents.isRemovedOnCompletion = false
        imageView.layer.add(contents, forKey: Self.animationContentsKey)
        imageView.layer.add(frames, forKey: Self.animationFramesKey)
    }

    private static let animationContentsKey = "animatedImageContents"
    private static let animationFramesKey = "animatedImageFrames"

    /// いま見えている中身。動く画像なら、いま出しているコマを`image`と同じ大きさの画像にする。開閉の複製に渡す。
    var displayedImage: UIImage? {
        guard let animation, let image = imageView.image, image.size.width > 0,
              let shown = imageView.layer.presentation()?.contentsRect,
              let index = (0..<animation.frameCount).first(where: { animation.contentsRect(ofFrame: $0) == shown }),
              let frame = animation.frameImage(at: index)
        else { return imageView.image }
        return UIImage(cgImage: frame, scale: CGFloat(animation.frameWidth) / image.size.width, orientation: .up)
    }

    /// 元の画像が届いて、等倍のサイズが初めて分かったときに設定する。開いたときの倍率のままなら、画面に収めたサイズから等倍へ、`duration`秒かけて縮小する。
    /// 一度に縮小すると、画面幅いっぱいの画像が1フレームで小さくなってしまう。`duration`が0なら、アニメーションなしで縮小する。拡大していれば、見ているサイズを変えない。
    func setNaturalSize(_ size: CGSize, duration: TimeInterval) {
        let wasAtRest = isAtRest
        naturalSize = size
        guard let imageSize = imageView.image?.size, imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        minimumZoomScale = fitScale * naturalRatio()
        guard wasAtRest, abs(zoomScale - minimumZoomScale) > 0.001 else { return }
        stopZoomAnimation()
        guard duration > 0 else {
            zoomScale = minimumZoomScale
            return
        }
        animateZoom(duration: duration) { $0.setZoomScale($0.minimumZoomScale, animated: false) }
    }

    /// 画像を描画しているフレームの、いま見えている位置。自身の座標。等倍へ縮小している途中は、アニメーション中のフレームを返す。
    var presentedImageFrame: CGRect? {
        guard imageView.image != nil else { return nil }
        if let overlay = resizeOverlay, let container = overlay.superview {
            // アニメーションを追加した直後のフレームでは、まだpresentationLayerの値がなく目標値しか読めないため、開始時のフレームを返す。
            return convert(overlay.layer.presentation()?.frame ?? resizeStartFrame, from: container)
        }
        guard let image = imageView.layer.presentation(), let scroll = layer.presentation() else { return imageView.frame }
        // 自身の座標はboundsの原点（スクロール位置）基準なので、現在表示されている原点に合わせて補正する。
        return image.frame.offsetBy(dx: bounds.minX - scroll.bounds.minX, dy: bounds.minY - scroll.bounds.minY)
    }

    /// 前の画像から薄く入れ替えている途中なら、前の画像と、いま見えている不透明度と、残りの時間。
    var fadingImage: (image: UIImage, alpha: CGFloat, remaining: TimeInterval)? {
        imageView.fadingImage
    }

    /// 画像そのものに操作を付ける。Live Textのように、画像の中の位置で振る舞いを変え、拡大に合わせて動く必要がある操作に使う。
    func addImageInteraction(_ interaction: any UIInteraction) {
        imageView.isUserInteractionEnabled = true
        imageView.addInteraction(interaction)
    }

    var imageAccessibilityLabel: String? {
        get { imageView.accessibilityLabel }
        set { imageView.accessibilityLabel = newValue }
    }

    /// 画面に収める大きさより拡大している。
    var isZoomedIn: Bool {
        zoomScale > fitScale + 0.01
    }

    /// 開いたときの倍率のまま。
    private var isAtRest: Bool {
        zoomScale <= minimumZoomScale + 0.01
    }

    /// 画面に収める倍率。
    private var fitScale: CGFloat = 1

    /// 画像を描いている枠。自身の座標。
    var imageFrame: CGRect? {
        imageView.image == nil ? nil : imageView.frame
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        addSubview(imageView)
        let doubleTap = ZoomDoubleTap(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.imageView = imageView
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(singleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 倍率を決めたときの大きさ。画像の差し替えでも倍率を決め直すため、レイアウトの時点の大きさではなく、こちらと比べる。
    private var fittedBoundsSize: CGSize = .zero
    /// 倍率を決めたときの、画面に収めるときに避ける幅。
    private var fittedEdges: MediaViewerFit.Edges = .zero

    /// 画面に収めるときに避ける、画面を覆う領域。自身の枠の座標。
    var reservedRegions: [CGRect] = [] {
        didSet {
            if reservedRegions != oldValue {
                setNeedsLayout()
            }
        }
    }
    /// 倍率を決めたときの、画面を覆う領域。
    private var fittedRegions: [CGRect] = []

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedBoundsSize || reservedRegions != fittedRegions {
            cancelResize()
            updateZoomScales(resetting: true)
        }
        centerImage()
    }

    /// 画像の大きさを1倍として、画面に収まる倍率と等倍のうち小さいほうを最小にする。
    private func updateZoomScales(resetting: Bool) {
        guard let size = imageView.image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        fittedBoundsSize = bounds.size
        fittedRegions = reservedRegions
        fittedEdges = MediaViewerFit.edges(for: size, avoiding: fittedRegions, in: bounds.size)
        let fit = MediaViewerFit.scale(contentSize: size, in: bounds.size, avoiding: fittedEdges)
        let previousImageWidth = imageView.frame.width
        let previousCenter = normalizedVisibleCenter()
        // 倍率の範囲が前の画像のままだと、1への切り替えが範囲へ切り上げられ、拡大した状態の`imageView`に大きさを設定してしまう。
        minimumZoomScale = 1
        maximumZoomScale = 1
        zoomScale = 1
        imageView.frame = CGRect(origin: .zero, size: size)
        contentSize = size
        fitScale = fit
        minimumZoomScale = fit * naturalRatio()
        maximumZoomScale = max(fit * 4, 1)
        if resetting || previousImageWidth == 0 {
            zoomScale = minimumZoomScale
        } else {
            // 差し替える前と同じ画面上の大きさにする。
            zoomScale = min(max(previousImageWidth / size.width, minimumZoomScale), maximumZoomScale)
            centerImage()
            if let previousCenter {
                restoreVisibleCenter(previousCenter)
            }
            return
        }
        centerImage()
    }

    /// 等倍で出したときの大きさの、画面に収めた大きさに対する割合。1を超えない。等倍が分からないか、ほぼ画面に収まるなら1。
    private func naturalRatio() -> CGFloat {
        guard let naturalSize, naturalSize.width > 0, naturalSize.height > 0 else { return 1 }
        let ratio = 1 / MediaViewerFit.scale(contentSize: naturalSize, in: bounds.size, avoiding: fittedEdges)
        return ratio >= Self.nearFitRatio ? 1 : ratio
    }

    /// 違和感レポートに残す、倍率と大きさの状態。
    func stateDump() -> String {
        """
        bounds: \(bounds.size)
        fittedBoundsSize: \(fittedBoundsSize)
        fittedEdges: \(fittedEdges)
        reservedRegions: \(reservedRegionsDump())
        imageSize: \(imageView.image.map { "\($0.size) scale=\($0.scale)" } ?? "nil")
        animation: \(animation.map { "\($0.frameCount) frames \($0.frameWidth)x\($0.frameHeight)" } ?? "nil")
        naturalSize: \(naturalSize.map { "\($0)" } ?? "nil")
        zoomScale: \(zoomScale) min=\(minimumZoomScale) fit=\(fitScale) max=\(maximumZoomScale)
        contentSize: \(contentSize)
        contentInset: \(contentInset)
        contentOffset: \(contentOffset)
        imageView.frame: \(imageView.frame)
        imageView.bounds: \(imageView.bounds)
        """
    }

    private func reservedRegionsDump() -> String {
        guard #available(iOS 27.1, *) else { return "unavailable" }
        let regions = reservedRegions(kind: .occlusion, options: .includeInactive) + reservedRegions(kind: .division, options: .includeInactive)
        return regions.map { "\($0.kind) frame=\($0.frame) margins=\($0.margins) active=\($0.isActive)" }.joined(separator: "; ")
    }

    /// 画面の中央に見えている点の、画像の中での位置。左上が0、右下が1。
    private func normalizedVisibleCenter() -> CGPoint? {
        let frame = imageView.frame
        guard frame.width > 0, frame.height > 0 else { return nil }
        let center = CGPoint(x: contentOffset.x + bounds.width / 2, y: contentOffset.y + bounds.height / 2)
        return CGPoint(x: (center.x - frame.minX) / frame.width, y: (center.y - frame.minY) / frame.height)
    }

    /// 画像の中の`point`が画面の中央に来るよう動かす。動かせる範囲を超える分は端で止める。
    private func restoreVisibleCenter(_ point: CGPoint) {
        let frame = imageView.frame
        let target = CGPoint(x: frame.minX + point.x * frame.width - bounds.width / 2, y: frame.minY + point.y * frame.height - bounds.height / 2)
        let minOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        let maxOffset = CGPoint(
            x: max(contentSize.width + contentInset.right - bounds.width, minOffset.x),
            y: max(contentSize.height + contentInset.bottom - bounds.height, minOffset.y)
        )
        contentOffset = CGPoint(x: min(max(target.x, minOffset.x), maxOffset.x), y: min(max(target.y, minOffset.y), maxOffset.y))
    }

    /// 画面より小さいときは、避ける範囲にかからないよう真ん中に置く。
    private func centerImage() {
        contentInset = UIEdgeInsets(MediaViewerFit.margins(contentSize: contentSize, in: bounds.size, avoiding: fittedEdges))
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        stopZoomAnimation()
        if !isAtRest {
            animateZoom { $0.setZoomScale($0.minimumZoomScale, animated: false) }
            return
        }
        // 等倍で出している小さい画像は、まず画面に収める。
        if fitScale > minimumZoomScale + 0.01 {
            animateZoom { $0.setZoomScale($0.fitScale, animated: false) }
            return
        }
        let scale = min(fitScale * Self.doubleTapZoomScale, maximumZoomScale)
        let point = recognizer.location(in: imageView)
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        animateZoom { $0.zoom(to: rect, animated: false) }
    }

    private func animateZoom(duration: TimeInterval? = nil, _ changes: @escaping (ZoomingImageView) -> Void) {
        isAnimatingZoom = true
        zoomAnimationGeneration += 1
        let generation = zoomAnimationGeneration
        UIView.animate(springDuration: duration ?? doubleTapZoomDuration, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            changes(self)
        } completion: { [weak self] _ in
            // レイアウト再計算でzoomScaleを再設定すると、アニメーションは途中で打ち切られ、未完了を示す完了コールバックが届く。それでも最後に始めたアニメーションなら、停止したとみなす。
            // 動いているままにすると、動きの終わりを待つ処理がいつまでも行われない。
            guard let self, generation == self.zoomAnimationGeneration, self.isAnimatingZoom else { return }
            self.isAnimatingZoom = false
            self.runActionsAfterZoom()
        }
    }

    /// 動いている拡大か縮小を、いま見えている倍率と位置で止める。動いている途中にピンチやスクロールを始めたとき、行き先の倍率から始まって画像が跳ばないようにする。
    private func stopZoomAnimation() {
        cancelResize()
        guard isAnimatingZoom else { return }
        isAnimatingZoom = false
        let presentedScale = imageView.layer.presentation()?.transform.m11
        let presentedOrigin = layer.presentation()?.bounds.origin
        imageView.layer.removeAllAnimations()
        layer.removeAllAnimations()
        if let presentedScale, presentedScale > 0 {
            setZoomScale(presentedScale, animated: false)
        }
        if let presentedOrigin {
            contentOffset = presentedOrigin
        }
    }

    @objc private func singleTapped() {
        onSingleTap?()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        stopZoomAnimation()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        stopZoomAnimation()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            runActionsAfterZoom()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        runActionsAfterZoom()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
    }

    /// 等倍で出している小さい画像を、画面に収める倍率の近くまでピンチしたら、画面に収める。
    /// 等倍へ戻したときは寄せない。等倍が画面に収める倍率に近い画像で、ダブルタップで等倍へ戻せなくなるため。
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        defer { runActionsAfterZoom() }
        guard fitScale > minimumZoomScale + 0.01, scale > minimumZoomScale + 0.01, abs(scale - fitScale) > 0.001, abs(scale - fitScale) <= fitScale * Self.fitSnapTolerance else { return }
        setZoomScale(fitScale, animated: true)
    }
}

private final class ZoomDoubleTap: UITapGestureRecognizer {
    weak var imageView: UIView?

    // Live Textが画像上で認識するダブルタップにはズームを優先する。長押しはそのまま文字選択に使う。
    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if let imageView, let tap = otherGestureRecognizer as? UITapGestureRecognizer,
           tap.numberOfTapsRequired == 2, tap.numberOfTouchesRequired == 1,
           tap.view?.isDescendant(of: imageView) == true {
            return true
        }
        return super.shouldBeRequiredToFail(by: otherGestureRecognizer)
    }
}
