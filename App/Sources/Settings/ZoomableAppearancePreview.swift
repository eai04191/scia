import SciaCore
import SwiftUI
import UIKit

/// 見本でバンドとして表示する、レイアウトの子の余白の辺（docs/appearance.mdの「余白のボックスの図」）。バンドは、ガイド線で不透明度を上げる子（`AppearanceGuideFocus.child`）のフレーム内に描く。
struct AppearancePaddingBand: Equatable {
    var side: PaddingBoxEditor.Side
    var padding: PostLayout.Padding
}

/// レイアウトの指定の画面で、見本に塗るバンド。余白は子のフレームの辺の内側に、間隔と配置方法はコンテナの中に塗る。
enum AppearanceLayoutBand: Equatable {
    case padding(AppearancePaddingBand)
    case mark(AppearanceLayoutMark)
}

/// バンドの対象。バンドを補間するのは、同じ対象どうしだけにする。
struct AppearanceLayoutBandKey: Equatable {
    enum Kind: Equatable {
        case padding(PaddingBoxEditor.Side)
        case mark(AppearanceLayoutMark)
        /// コンテナの画面で、項目を触っていないときに示す、そのコンテナの間隔のすべて。列のあいだと行のあいだの数が違えば、補間しない。
        case containerGaps(columns: Int, rows: Int)
    }

    var kind: Kind
    var focus: AppearanceGuideFocus?
}

/// 「外観」の「投稿」の見本。見本を並べたタイムラインを全体の高さで並べ、プレビュー領域の中で拡大と移動をする。
/// ガイド線、強調表示、方眼を重ねる。決まりはdocs/appearance.mdの「プレビュー」にある。
final class ZoomableAppearancePreviewController: UIViewController, UIScrollViewDelegate {
    let timeline: TimelineViewController
    /// ガイド線を引く行。通知の見本には投稿の行（メンションなど）も並ぶので、編集しているレイアウトの行にだけ引く。
    var guideRows = AppearanceGuideRows.posts
    private let tuning: TuningStore
    private let frameSource: any FrameSource
    private let gridView = AppearanceCanvasGridView()
    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let overlay = AppearanceGuideOverlayView(content: .guides)
    private let highlightOverlay = AppearanceGuideOverlayView(content: .highlight)
    private let zoomButton = UIButton(configuration: .glass())
    private var entries: [TimelineEntry] = []
    private var settingsRevision: Int?
    private var openKey: Int?
    private var sampleKey: AnyHashable?
    /// 見本を選び直した。再レイアウトして高さが決まったら、等倍に戻さず、今の倍率と位置から全体の表示へ動かす。
    private var refitsOnNextMeasure = false
    /// 全体の高さで並べた見本のサイズ。等倍のとき。
    private var contentSize: CGSize = .zero
    private var contentSizeObservation: NSKeyValueObservation?
    /// 開いてから全体の表示へ縮小する前の待機時間。
    private var fitDelayTask: Task<Void, Never>?
    private var driver: SpringDriver?
    /// 最後に描いたガイド線と強調表示。見本の座標。
    private var displayedGeometry: GuideGeometry?
    /// 値の変更でUIパーツが動いている間の、動き始めのガイド線と強調表示と進捗。
    private var geometryTransition: (from: GuideGeometry, progress: CGFloat)?
    private var geometryTicker: FrameTicker?
    /// 見本の背景。リストのセクションの背景は中身の上下に表示の高さの分まで伸び、見本は縮小途中の行を切らないようフレームでクリッピングしないので、方眼の上に出る。
    /// そこでセクションの背景を消し、並べた行の現在の範囲にだけ描く。行が動く間は、下の行が元の位置から上がってくるまでに空く部分も覆うよう、フレームごとに合わせる。
    private let sampleBackground = UIView()
    private var sampleBackgroundTicker: FrameTicker?
    var sampleBackgroundFrameForTesting: CGRect { sampleBackground.frame }
    /// 全体の表示へ動かしている。動いている途中に値を変えても、新しい高さの全体の表示へ動かし直す。
    private var isMovingToFit = false
    private var doubleTap: UITapGestureRecognizer?

    /// ガイド線と強調表示の位置。見本の座標。
    private struct GuideGeometry {
        var guides: [AppearanceGuideFrame]
        var highlight: HighlightGeometry?
        /// 余白のボックスの図で選んだ辺のバンド。あれば、強調表示の代わりに描く。
        var band: [CGRect]?
        /// バンドの対象（どの子のどの辺か）。違う対象のバンドどうしは補間しない。
        var bandKey: AppearanceLayoutBandKey?
    }

    /// 強調表示の位置。どの項目の、どの行の場所かも持つ。触る項目が変わったら補間しないため。
    private struct HighlightGeometry {
        var highlight: AppearanceHighlight
        var row: Int
        var rects: [CGRect]
        var style: AppearanceHighlight.Style
    }
    /// 指で拡大や縮小をしている。
    private var isZooming = false
    /// 見本の文字を再描画した倍率。
    private var renderedScale: CGFloat = 1
    /// 開き直して、まだ見本のサイズを測っていない。測ったら、等倍で描いてから全体の表示へ縮小する。
    private var opensOnNextMeasure = true
    private var lastViewportSize: CGSize = .zero
    /// 見本に渡したプリセットのアクセントカラーと設定を、見本に当て続ける（`AppearanceTimelinePreviewController`と同じ）。
    private var previewSettings: WindowSettings?

    /// 外観プレビュー。見本を100%で止め、拡大も移動もせず、縦のスクロールだけで見る。トップの画面と、アイテムの画面の外観プレビューで使う（docs/appearance.mdの「トップの画面の見本」）。
    private(set) var locksActualSize = false
    /// 外観プレビューとレイアウトプレビューを切り替える途中の、倍率と位置の始めと行き先。
    private var modeTransition: ModeTransition?

    private struct ModeTransition {
        var from: AppearancePreviewZoom
        var to: AppearancePreviewZoom
        var toLayout: Bool
        /// 切り替えたあとのプレビュー領域のサイズ。動いている途中に見本のサイズが変わったら、このサイズで行き先を決め直す。
        var viewport: CGSize
        /// 動き始めのガイド線、方眼、倍率ボタンの不透明度。切り替え直したときに、そこから動かす。
        var chrome: CGFloat
    }
    /// 並べた見本の高さが変わったときに呼ぶ。外観プレビューのプレビュー領域の高さを、見本の高さに合わせるため。
    var onContentHeightChange: ((CGFloat) -> Void)?
    /// 並べた見本の等倍の高さ。まだ並べていなければ0。
    var contentHeight: CGFloat { contentSize.height }

    /// ガイド線を描くか。今は消す操作を置かないが、あとで足せるよう1か所で切り替える。
    var showsGuides = true {
        didSet { redrawOverlays() }
    }

    /// 触っている項目の、見本の中で示す場所。
    var highlight: AppearanceHighlight? {
        didSet {
            guard highlight != oldValue else { return }
            redrawOverlays()
        }
    }

    var guideFocus: AppearanceGuideFocus? {
        didSet {
            guard guideFocus != oldValue else { return }
            redrawOverlays()
        }
    }

    var layoutBand: AppearanceLayoutBand? {
        didSet {
            guard layoutBand != oldValue else { return }
            redrawOverlays()
        }
    }

    /// 横のドラッグで値を変えている。している間は、見本を変えた項目の所へ動かさず、離したら動かす。
    var isScrubbing = false {
        didSet {
            guard isScrubbing != oldValue, !isScrubbing, isViewLoaded else { return }
            // 見本が動いている途中なら、動き終えてから動かす。
            if driver != nil {
                revealsAfterMotion = true
            } else {
                revealHighlight()
            }
        }
    }

    /// 動き終えたら、強調する場所が見える所へ動かす。
    private var revealsAfterMotion = false

    private func revealHighlight() {
        guard let target = highlightRect() else { return }
        let revealed = zoom.revealing(target, viewport: scrollView.bounds.size, margin: Self.revealMargin)
        if revealed != zoom { set(revealed, animated: true) }
    }

    /// 全体の表示の上下に空けるマージン。
    private static let fitMargin: CGFloat = 16
    /// 値を変えて強調する場所を見せるときに、プレビュー領域の端から空けるマージン。
    private static let revealMargin: CGFloat = 12

    init(timeline: TimelineViewController, tuning: TuningStore, frameSource: any FrameSource = DisplayLinkFrameSource.shared) {
        self.timeline = timeline
        self.tuning = tuning
        self.frameSource = frameSource
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        fitDelayTask?.cancel()
        driver?.stop()
        geometryTicker?.stop()
        sampleBackgroundTicker?.stop()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        view.clipsToBounds = true
        gridView.frame = view.bounds
        gridView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(gridView)

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.decelerationRate = .fast
        view.addSubview(scrollView)
        // 見本のタイムラインのサイズは`layoutContent`で設定する。中身のビューのサイズに合わせて伸縮させると、設定した高さが変わる。
        contentView.autoresizesSubviews = false
        scrollView.addSubview(contentView)

        timeline.showsLayoutGuides = true
        timeline.drawsListBackground = false
        timeline.onPreviewSettingsChange = { [weak self] animates in
            self?.followRowsWithSampleBackground()
            if animates {
                self?.beginGeometryTransition()
            } else {
                self?.endGeometryTransition()
            }
        }
        addChild(timeline)
        contentView.addSubview(timeline.view)
        timeline.didMove(toParent: self)
        sampleBackground.backgroundColor = .systemBackground
        sampleBackground.isUserInteractionEnabled = false
        timeline.view.insertSubview(sampleBackground, at: 0)
        timeline.collectionView.isScrollEnabled = false
        // 縮小する行の下の部分を、見本のフレームでクリッピングしない。見本のフレームは新しい高さに一度に縮小するが、行は前の高さからスプリングで縮むため、クリッピングすると縮む途中の中身が消える。
        timeline.view.clipsToBounds = false
        timeline.collectionView.clipsToBounds = false
        contentSizeObservation = timeline.collectionView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleContentResize() }
        }

        overlay.frame = view.bounds
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.isUserInteractionEnabled = false
        overlay.drawGuides = { [weak self] in self?.guideDrawing() }
        view.addSubview(overlay)
        highlightOverlay.frame = view.bounds
        highlightOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        highlightOverlay.isUserInteractionEnabled = false
        highlightOverlay.drawGuides = { [weak self] in self?.guideDrawing() }
        view.addSubview(highlightOverlay)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        self.doubleTap = doubleTap

        zoomButton.addAction(UIAction { [weak self] _ in self?.zoomButtonTapped() }, for: .primaryActionTriggered)
        zoomButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        zoomButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 12, weight: .semibold))
            return attributes
        }
        zoomButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(zoomButton)
        NSLayoutConstraint.activate([
            zoomButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            zoomButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
        ])

        let previewSettings = WindowSettings(view: view)
        previewSettings.use(timeline.settings)
        self.previewSettings = previewSettings
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: Self, _) in
            controller.gridView.setNeedsDisplay()
            controller.redrawOverlays()
        }
        applyLockConfiguration()
        updateControls()
    }

    /// 外観プレビューにするか。切り替えの途中でなく、アニメーションなしで切り替えるときに使う。
    func setLocksActualSize(_ locks: Bool) {
        guard locks != locksActualSize else { return }
        locksActualSize = locks
        guard isViewLoaded else { return }
        stopAnimating()
        applyLockConfiguration()
        if locks { apply(AppearancePreviewZoom(scale: 1, origin: .zero)) }
    }

    /// 外観プレビューでは、拡大と横の移動を止め、倍率のボタン、ガイド線、方眼を出さない。強調表示は出す。
    private func applyLockConfiguration() {
        scrollView.pinchGestureRecognizer?.isEnabled = !locksActualSize
        scrollView.isScrollEnabled = true
        doubleTap?.isEnabled = !locksActualSize
        scrollView.showsVerticalScrollIndicator = locksActualSize
        let chrome: CGFloat = locksActualSize ? 0 : 1
        setChrome(chrome)
        zoomButton.isUserInteractionEnabled = !locksActualSize
        updateZoomLimits()
        view.setNeedsLayout()
    }

    /// ガイド線のレイヤーと強調表示のレイヤーを再描画する。
    private func redrawOverlays() {
        overlay.setNeedsDisplay()
        highlightOverlay.setNeedsDisplay()
    }

    /// ガイド線、方眼、倍率ボタンの不透明度。強調表示は別のレイヤーに描き、どちらのプレビューでも出す。
    private func setChrome(_ chrome: CGFloat) {
        overlay.alpha = chrome
        gridView.alpha = chrome
        zoomButton.alpha = chrome
    }

    // MARK: 外観プレビューとレイアウトプレビューの切り替え

    /// 外観プレビューとレイアウトプレビューの切り替えを始める。倍率と位置は、`viewport`（切り替えたあとのプレビュー領域のサイズ）での行き先へ、`updateModeTransition`で進める。
    /// レイアウトプレビューへは「全体を表示」の倍率へ、外観プレビューへは100%で投稿の左上を見せる位置へ動かす。
    func beginModeTransition(toLayout: Bool, viewport: CGSize) {
        guard isViewLoaded else {
            locksActualSize = !toLayout
            return
        }
        stopAnimating()
        revealsAfterMotion = false
        opensOnNextMeasure = false
        refitsOnNextMeasure = false
        let target = modeTarget(toLayout: toLayout, viewport: viewport)
        modeTransition = ModeTransition(from: zoom, to: target, toLayout: toLayout, viewport: viewport, chrome: overlay.alpha)
        locksActualSize = false
        // レイアウトプレビューへ動いている途中は、見本を触れば切り替えの動きをやめて手の操作に任せる（`takeOverModeTransition`）。外観プレビューへは100%で止めるので、触らせない。
        scrollView.pinchGestureRecognizer?.isEnabled = toLayout
        scrollView.isScrollEnabled = toLayout
        doubleTap?.isEnabled = toLayout
        zoomButton.isUserInteractionEnabled = toLayout
        widenZoomLimits(for: target)
    }

    /// 動いている間は拡大率の範囲を広げておく。範囲外の倍率は、設定しても範囲内に丸められるため。
    private func widenZoomLimits(for target: AppearancePreviewZoom) {
        scrollView.minimumZoomScale = min(tuning.value(of: TuningCatalog.appearancePreviewMinimumZoom), target.scale, zoom.scale)
        scrollView.maximumZoomScale = tuning.value(of: TuningCatalog.appearancePreviewMaximumZoom)
    }

    /// 切り替えの途中に、プレビュー領域のサイズか見本の高さが変わった。現在の倍率と位置から、新しい行き先へ動かし直す。
    /// 進捗は呼んだ側が0から数え直す。行き先だけを変えると、進んだ分だけ倍率が1フレームで跳ぶため。
    func rebaseModeTransition(viewport: CGSize) {
        guard var transition = modeTransition else { return }
        transition.from = zoom
        transition.to = modeTarget(toLayout: transition.toLayout, viewport: viewport)
        transition.viewport = viewport
        transition.chrome = overlay.alpha
        modeTransition = transition
        widenZoomLimits(for: transition.to)
    }

    /// レイアウトプレビューへ動いている途中に見本を触ったら、切り替えの倍率の動きをやめ、今の倍率と位置から手の操作に任せる。
    private func takeOverModeTransition() {
        guard modeTransition?.toLayout == true else { return }
        endModeTransition(keepsCurrent: true)
    }

    /// 切り替えの行き先。レイアウトプレビューへは「全体を表示」の倍率、外観プレビューへは100%で投稿の左上を見せる位置。
    private func modeTarget(toLayout: Bool, viewport: CGSize) -> AppearancePreviewZoom {
        toLayout
            ? AppearancePreviewZoom.fitted(content: contentSize, viewport: viewport, margin: Self.fitMargin, labelSpace: labelSpace)
            : AppearancePreviewZoom(scale: 1, origin: .zero)
    }

    /// 切り替えを`progress`（0から1）まで進める。
    func updateModeTransition(_ progress: CGFloat) {
        guard let transition = modeTransition else { return }
        let from = transition.from
        let to = transition.to
        apply(AppearancePreviewZoom(
            scale: from.scale + (to.scale - from.scale) * progress,
            origin: CGPoint(x: from.origin.x + (to.origin.x - from.origin.x) * progress, y: from.origin.y + (to.origin.y - from.origin.y) * progress)
        ))
        let target: CGFloat = transition.toLayout ? 1 : 0
        setChrome(min(max(transition.chrome + (target - transition.chrome) * progress, 0), 1))
    }

    /// 切り替えを終える。
    /// - Parameter keepsCurrent: 行き先へ飛ばず、今の倍率と位置のまま終える。動いている途中につまみを触ったときに使う。
    func endModeTransition(keepsCurrent: Bool = false) {
        guard let transition = modeTransition else { return }
        let current = zoom
        modeTransition = nil
        locksActualSize = !transition.toLayout
        applyLockConfiguration()
        apply(keepsCurrent && transition.toLayout ? current : transition.to)
        renderContentAtZoom()
    }

    /// 見本を並べる。
    /// - Parameters:
    ///   - settingsRevision: 値がまとめて変わったとき（レイアウトを変えた、すべて戻したなど）に変わる。変わったら、変えた値で並べ直す。倍率と位置は変えない。
    ///   - openKey: 画面に出たときに変わる。変わったら、等倍で描いてから全体の表示へ縮小し直す。
    ///   - sampleKey: 選んだ見本。変わったら、等倍に戻さず、今の倍率と位置から全体の表示へ動かす。
    func apply(entries: [TimelineEntry], settingsRevision: Int, openKey: Int, sampleKey: AnyHashable?) {
        loadViewIfNeeded()
        if self.settingsRevision != settingsRevision {
            self.settingsRevision = settingsRevision
            timeline.applyPendingSettingsChange()
        }
        if self.openKey != openKey {
            self.openKey = openKey
            opensOnNextMeasure = true
            // 見本が同じで大きさが変わらなくても、開き直す。
            view.setNeedsLayout()
        } else if self.sampleKey != sampleKey {
            refitsOnNextMeasure = true
        }
        self.sampleKey = sampleKey
        guard entries != self.entries else { return }
        self.entries = entries
        timeline.setEntries(entries, cause: .background)
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let viewport = scrollView.bounds.size
        guard viewport.width > 0, viewport.height > 0 else { return }
        if timeline.view.bounds.width != contentWidth {
            // 見本は等倍でプレビュー領域の幅に並べる。高さは、並べてから全体の高さにする。
            contentSize = .zero
            layoutContent(height: max(timeline.view.bounds.height, viewport.height))
        }
        // 外観プレビューでは、見本の外へ動かさない。
        scrollView.contentInset = locksActualSize ? .zero : UIEdgeInsets(top: viewport.height / 2, left: viewport.width / 2, bottom: viewport.height / 2, right: viewport.width / 2)
        if lastViewportSize != viewport {
            let old = lastViewportSize
            lastViewportSize = viewport
            if modeTransition != nil {
                // 切り替えの途中は、倍率と位置を切り替えの動きで決める。
            } else if locksActualSize {
                apply(clampedActualSize)
            } else if old != .zero, !opensOnNextMeasure {
                if fitDelayTask != nil {
                    // 開いて全体の表示へ縮小する前に、プレビュー領域のサイズが決まり直した。等倍で上端に合わせたまま待つ。
                    apply(actualSizeAtTop)
                } else {
                    // プレビュー領域の高さを変えたら、倍率と中央に見えていた点を保つ。
                    set(zoom.keepingCenter(from: old, to: viewport))
                }
            }
        }
        timeline.collectionView.layoutIfNeeded()
        // プレビュー領域のサイズが変わっただけでは、強調する場所へは動かさない。中央に見えていた点を保つため。
        let revealsHighlight = resizePending
        resizePending = false
        contentDidResize(revealsHighlight: revealsHighlight)
    }

    // MARK: 見本の大きさ

    /// 見本の高さが変わり、まだ位置を決め直していない。
    private var resizePending = false

    /// 見本の高さの変化は、そのフレームのレイアウト（`viewDidLayoutSubviews`）で受け取る。値を変えて再レイアウトする途中に、リストが一度だけ途中の高さを出すため。
    /// 次の実行ループまで待つと、変わった高さのまま古い位置で1フレーム描かれ、次のフレームで位置が飛ぶ。
    private func scheduleContentResize() {
        resizePending = true
        view.setNeedsLayout()
    }

    /// 並べた見本の高さが変わった。見本の場所の中の位置を決め直し、ガイド線を再描画する。
    /// - Parameter revealsHighlight: 値を変えて並べ直したとき。拡大していれば、強調する場所が見えるまで動かす。
    private func contentDidResize(revealsHighlight: Bool) {
        let viewport = scrollView.bounds.size
        guard viewport.width > 0 else { return }
        let height = timeline.collectionView.collectionViewLayout.collectionViewContentSize.height
        let size = CGSize(width: contentWidth, height: height)
        guard height > 0 else { return }
        if modeTransition != nil || locksActualSize {
            let changed = size != contentSize
            contentSize = size
            layoutContent(height: size.height)
            // 動いている途中に見本の大きさが変わったら、入れ物（`onContentHeightChange`）が`rebaseModeTransition`で行き先を決め直す。
            if locksActualSize {
                opensOnNextMeasure = false
                refitsOnNextMeasure = false
                apply(clampedActualSize)
            }
            finishContentResize()
            if changed { onContentHeightChange?(size.height) }
            return
        }
        let heightChanged = size != contentSize
        defer {
            if heightChanged { onContentHeightChange?(size.height) }
        }
        // 選び直しても高さが変わらなければ、全体の表示へは動かさない。残すと、あとで値を変えたときに全体の表示へ戻ってしまう。
        if refitsOnNextMeasure, size == contentSize { refitsOnNextMeasure = false }
        if opensOnNextMeasure, size == contentSize {
            open()
        } else if size != contentSize {
            let previous = zoom
            let previousCenter = contentSize == .zero ? nil : previous.point(at: CGPoint(x: viewport.width / 2, y: viewport.height / 2))
            // 全体の表示にいたら、高さが変わっても全体の表示のままにする。
            let wasFitted = contentSize != .zero && (isMovingToFit || driver == nil && isFitted)
            contentSize = size
            layoutContent(height: size.height)
            if opensOnNextMeasure {
                open()
            } else if refitsOnNextMeasure {
                refitsOnNextMeasure = false
                fitDelayTask?.cancel()
                fitDelayTask = nil
                // 全体の表示の倍率が今の下限より小さいことがあるので、下限を先に決め直す。
                updateZoomLimits()
                set(fitted, animated: true, toFit: true)
            } else if fitDelayTask != nil {
                // 開いて全体の表示へ縮小する前に、画像が届くなどして高さが変わった。等倍で上端に合わせたまま待ち、縮小する倍率は縮小するときの高さで決める。
                apply(actualSizeAtTop)
            } else if wasFitted {
                // 値を変えて再レイアウトしたときは、行の高さがUIパーツと同じスプリングで変わるので、見本の位置も同じ動きで置き直す。
                set(fitted, animated: revealsHighlight, toFit: true)
            } else if revealsHighlight, !isScrubbing, let target = highlightRect() {
                set(previous.revealing(target, viewport: viewport, margin: Self.revealMargin), animated: true)
            } else if let previousCenter {
                set(previous.keepingCenterPoint(previousCenter, viewport: viewport), animated: revealsHighlight)
            }
        } else if revealsHighlight, !isScrubbing, driver == nil, !isZooming, let target = highlightRect() {
            let revealed = zoom.revealing(target, viewport: viewport, margin: Self.revealMargin)
            if revealed != zoom { set(revealed, animated: true) }
        }
        finishContentResize()
    }

    /// 見本のサイズが決まり直したあとに、倍率の範囲、ボタン、描いた文字、ガイド線、背景を合わせる。
    private func finishContentResize() {
        updateZoomLimits()
        updateControls()
        // 並べ直した行には、再描画した倍率がかかっていない。
        renderedScale = 0
        renderContentAtZoom()
        redrawOverlays()
        gridView.setNeedsDisplay()
        followRowsWithSampleBackground()
    }

    /// 見本の背景を、並べた行の現在の範囲に合わせる。動いている行があればtrueを返す。
    @discardableResult
    private func fitSampleBackground() -> Bool {
        var area: CGRect?
        var isMoving = false
        for cell in timeline.collectionView.visibleCells where !cell.isHidden {
            let frame = cell.layer.presentation()?.frame ?? cell.frame
            area = area?.union(frame) ?? frame
            isMoving = isMoving || !(cell.layer.animationKeys() ?? []).isEmpty
        }
        UIView.performWithoutAnimation {
            sampleBackground.frame = area.map { timeline.collectionView.convert($0, to: timeline.view) } ?? .zero
        }
        return isMoving
    }

    /// 行が動き終えるまで、見本の背景をフレームごとに行に合わせる。動きは再レイアウトしたあとに始まるので、数フレーム動かなければ止める。
    private func followRowsWithSampleBackground() {
        fitSampleBackground()
        guard sampleBackgroundTicker == nil else { return }
        var stillFrames = 0
        let ticker = FrameTicker(source: frameSource, longestElapsed: nil) { [weak self] _ in
            guard let self else { return false }
            stillFrames = fitSampleBackground() ? 0 : stillFrames + 1
            guard stillFrames < 3 else {
                sampleBackgroundTicker = nil
                return false
            }
            return true
        }
        sampleBackgroundTicker = ticker
        ticker.start()
    }

    /// 見本のタイムラインを、等倍で幅`contentWidth`、高さ`height`に置く。タイムラインのフレーム外の行は描かれないので、全体の高さにする。
    /// 中身のビューには拡大の変形がかかっているので、frameではなくboundsとcenterで置く。
    private func layoutContent(height: CGFloat) {
        let width = contentWidth
        let scale = scrollView.zoomScale
        timeline.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        contentView.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        contentView.center = CGPoint(x: width * scale / 2, y: height * scale / 2)
        scrollView.contentSize = CGSize(width: width * scale, height: height * scale)
    }

    // MARK: 倍率と位置

    /// 今の倍率と位置。
    private var zoom: AppearancePreviewZoom {
        AppearancePreviewZoom(scale: scrollView.zoomScale, origin: CGPoint(x: -scrollView.contentOffset.x, y: -scrollView.contentOffset.y))
    }

    private var fitted: AppearancePreviewZoom {
        AppearancePreviewZoom.fitted(content: contentSize, viewport: scrollView.bounds.size, margin: Self.fitMargin, labelSpace: labelSpace)
    }

    private func updateZoomLimits() {
        guard modeTransition == nil else { return }
        guard !locksActualSize else {
            scrollView.minimumZoomScale = 1
            scrollView.maximumZoomScale = 1
            return
        }
        scrollView.minimumZoomScale = min(tuning.value(of: TuningCatalog.appearancePreviewMinimumZoom), fitted.scale)
        scrollView.maximumZoomScale = tuning.value(of: TuningCatalog.appearancePreviewMaximumZoom)
    }

    /// 等倍で描き、少し待ってから、全体を表示する倍率が1を下回るときだけ全体の表示へ縮小する。
    private func open() {
        opensOnNextMeasure = false
        stopAnimating()
        updateZoomLimits()
        guard !locksActualSize else {
            apply(AppearancePreviewZoom(scale: 1, origin: .zero))
            return
        }
        set(actualSizeAtTop)
        // 行の高さは見積もりから決まり直し、画像が届くと伸びるので、縮小するかは待ち終えたときの高さで決める。
        let delay = tuning.value(of: TuningCatalog.appearancePreviewFitDelay)
        fitDelayTask = Task(.withoutRequests) { @MainActor [weak self] in
            try? await AppDependencies.clock.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            fitDelayTask = nil
            let target = fitted
            set(target, animated: target.scale < 0.999, toFit: true)
        }
    }

    /// 等倍で、見本の上端と左端をプレビュー領域に合わせた位置。プレビュー領域に収まれば、上下の中央に置く。
    private var actualSizeAtTop: AppearancePreviewZoom {
        let viewport = scrollView.bounds.size
        // 収まる見本は、全体の表示と同じ位置にする。上に置いてから中央へ置き直すと、1フレームで位置が飛ぶため。
        let margin = max(Self.fitMargin, labelSpace.height)
        let fitsHeight = contentSize.height <= viewport.height - margin * 2
        return AppearancePreviewZoom(scale: 1, origin: CGPoint(x: 0, y: fitsHeight ? (viewport.height - contentSize.height) / 2 : margin))
    }

    /// 外観プレビューの、等倍で今の縦の位置を見本の中に収めた位置。
    private var clampedActualSize: AppearancePreviewZoom {
        let viewport = scrollView.bounds.size
        let lowest = min(viewport.height - contentSize.height, 0)
        return AppearancePreviewZoom(scale: 1, origin: CGPoint(x: 0, y: min(max(zoom.origin.y, lowest), 0)))
    }

    /// 見本を並べる幅。画面によって折り返しが変わらないよう、見出しを出す画面でもプレビュー領域の幅いっぱいに並べる。
    private var contentWidth: CGFloat {
        max(scrollView.bounds.width, 1)
    }

    /// グリッドの見出しを見本の外側に置くために、全体の表示で空ける場所。見出しを出す画面でだけ空ける。
    private var labelSpace: CGSize {
        guideFocus == .overview ? AppearanceGuideOverlayView.outsideLabelSpace : .zero
    }

    /// - Parameter toFit: 全体の表示へ動かす。動いている途中に見本の高さが変わったら、新しい高さの全体の表示へ動かし直す。
    private func set(_ target: AppearancePreviewZoom, animated: Bool = false, toFit: Bool = false) {
        // 切り替えの途中と外観プレビューでは、倍率と位置を切り替えの動きと縦のスクロールだけで決める。
        guard modeTransition == nil, !locksActualSize else { return }
        // 視差効果を減らす設定では、動かさずにその場で替える。
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            stopAnimating()
            apply(target)
            renderContentAtZoom()
            return
        }
        animate(to: target)
        isMovingToFit = toFit
    }

    private func apply(_ target: AppearancePreviewZoom) {
        scrollView.zoomScale = target.scale
        scrollView.contentOffset = CGPoint(x: -target.origin.x, y: -target.origin.y)
        updateControls()
        redrawOverlays()
        gridView.setNeedsDisplay()
    }

    /// スプリング（`.smooth`と同じ0.5秒、バウンスなし）で動かす。毎フレーム倍率と位置を置くので、途中で触られても、そのときの倍率と位置から手の操作が続く。
    private func animate(to target: AppearancePreviewZoom) {
        stopAnimating()
        let start = zoom
        let driver = SpringDriver(spring: SpringCurve(duration: 0.5, bounce: 0), source: frameSource) { [weak self] progress in
            let scale = start.scale + (target.scale - start.scale) * progress
            let origin = CGPoint(x: start.origin.x + (target.origin.x - start.origin.x) * progress, y: start.origin.y + (target.origin.y - start.origin.y) * progress)
            self?.apply(AppearancePreviewZoom(scale: scale, origin: origin))
        } completion: { [weak self] in
            guard let self else { return }
            driver = nil
            isMovingToFit = false
            apply(target)
            renderContentAtZoom()
            if revealsAfterMotion, !isScrubbing {
                revealsAfterMotion = false
                revealHighlight()
            }
        }
        self.driver = driver
        driver.start()
    }

    private func stopAnimating() {
        isMovingToFit = false
        fitDelayTask?.cancel()
        fitDelayTask = nil
        driver?.stop()
        driver = nil
    }

    /// 見本の文字を、今の倍率で再描画する。拡大の変形は描いた画像を引き伸ばすので、そのままでは等倍で描いた文字が荒く見えるため。
    /// 大きい本文を8倍で描くとレイヤーの画像が大きくなりすぎるので、再描画する倍率は`maximumRenderScale`までにする。指で拡大している間は再描画しない。
    private func renderContentAtZoom() {
        guard !isZooming, driver == nil else { return }
        let scale = min(max(scrollView.zoomScale, 1), Self.maximumRenderScale)
        guard abs(scale - renderedScale) > 0.01 else { return }
        renderedScale = scale
        let factor = scale * max(traitCollection.displayScale, 1)
        // 再描画するのは文字のラベルだけにする。アクションバーのアイコンのように、描画の倍率から大きさを決めるパーツは、倍率を変えると小さく描かれるため。
        func render(_ view: UIView) {
            if let label = view as? UILabel {
                label.contentScaleFactor = factor
            }
            view.subviews.forEach(render)
        }
        render(timeline.view)
    }

    /// 見本の文字を再描画する倍率の上限。
    private static let maximumRenderScale: CGFloat = 4

    // MARK: 操作

    /// 全体の表示にいるか。
    private var isFitted: Bool {
        let fitted = fitted
        return abs(zoom.scale - fitted.scale) < 0.005 && abs(zoom.origin.x - fitted.origin.x) < 1 && abs(zoom.origin.y - fitted.origin.y) < 1
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        takeOverModeTransition()
        guard !locksActualSize, modeTransition == nil else { return }
        revealsAfterMotion = false
        let fitted = fitted
        guard zoom.scale <= fitted.scale + 0.01 else {
            set(fitted, animated: true, toFit: true)
            return
        }
        let scale = min(tuning.value(of: TuningCatalog.appearancePreviewDoubleTapZoom), scrollView.maximumZoomScale)
        let location = recognizer.location(in: scrollView.superview)
        let point = zoom.point(at: CGPoint(x: location.x - scrollView.frame.minX, y: location.y - scrollView.frame.minY))
        set(AppearancePreviewZoom(scale: scale, origin: CGPoint(x: location.x - point.x * scale, y: location.y - point.y * scale)), animated: true)
    }

    private func zoomButtonTapped() {
        takeOverModeTransition()
        revealsAfterMotion = false
        if !isActualSize {
            // 真ん中に見えている点を保って等倍にする。
            let viewport = scrollView.bounds.size
            let center = zoom.point(at: CGPoint(x: viewport.width / 2, y: viewport.height / 2))
            set(AppearancePreviewZoom(scale: 1, origin: .zero).keepingCenterPoint(center, viewport: viewport), animated: true)
        } else {
            set(fitted, animated: true, toFit: true)
        }
    }

    private var isActualSize: Bool {
        abs(zoom.scale - 1) < 0.005
    }

    private func updateControls() {
        guard isViewLoaded else { return }
        let actualSize = isActualSize
        zoomButton.configuration?.title = SettingsTexts.Appearance.zoomPercent(Double(zoom.scale))
        zoomButton.accessibilityHint = actualSize ? SettingsTexts.Appearance.fitAllHint : SettingsTexts.Appearance.actualSizeHint
        // 全体の表示と等倍が同じ見本では、全体の表示のときに選択しても変わらない。
        zoomButton.isEnabled = !(actualSize && isFitted)
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        contentView
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        takeOverModeTransition()
        stopAnimating()
        revealsAfterMotion = false
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        takeOverModeTransition()
        stopAnimating()
        revealsAfterMotion = false
        isZooming = true
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        isZooming = false
        renderContentAtZoom()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateControls()
        redrawOverlays()
        gridView.setNeedsDisplay()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updateControls()
        redrawOverlays()
        gridView.setNeedsDisplay()
    }

    // MARK: 描くもの

    /// 見本の行の中身。上から順。
    private var rows: [any AppearancePreviewRow] {
        timeline.collectionView.visibleCells
            .sorted { $0.frame.minY < $1.frame.minY }
            .compactMap { $0.contentView as? any AppearancePreviewRow }
    }

    /// 触っている項目の、見本の座標での場所。
    private func highlightRect() -> CGRect? {
        let geometry = currentGeometry()
        return (geometry.band ?? geometry.highlight?.rects)?.reduce(CGRect.null) { $0.union($1) }.nonNull
    }

    /// 触っている項目の場所を、見本の座標で返す。
    private func highlightGeometry() -> HighlightGeometry? {
        guard let highlight else { return nil }
        let rows = rows
        guard let found = highlight.locate(in: rows.map { $0.previewFrames() }) else { return nil }
        let row = rows[found.row]
        return HighlightGeometry(highlight: highlight, row: found.row, rects: found.rects.map { row.convert($0, to: contentView) }, style: found.style)
    }

    /// 今の並びでの、ガイド線と強調表示の位置。
    private func currentGeometry() -> GuideGeometry {
        var guides: [AppearanceGuideFrame] = []
        if showsGuides {
            for (index, row) in rows.enumerated() {
                let origin = row.convert(CGPoint.zero, to: contentView)
                guides += row.layoutGuides(for: guideRows).map { AppearanceGuideFrame(row: index, guide: $0.offsetBy(dx: origin.x, dy: origin.y)) }
            }
        }
        let band = layoutBandRects(in: guides)
        let bandKind: AppearanceLayoutBandKey.Kind? = switch layoutBand {
        case .padding(let padding)?: .padding(padding.side)
        case .mark(let mark)?: .mark(mark)
        case nil: containerGapRects(in: guides).map { .containerGaps(columns: $0.columns.count, rows: $0.rows.count) }
        }
        return GuideGeometry(guides: guides, highlight: highlightGeometry(), band: band, bandKey: band == nil ? nil : bandKind.map { AppearanceLayoutBandKey(kind: $0, focus: guideFocus) })
    }

    /// 値の変更で見本のUIパーツが新しい位置へ動き始める。ガイド線と強調表示も、いま描いている位置から、パーツと同じスプリング（`.smooth`）で動かす。
    /// パーツの動きは、再レイアウトしてから描き始めるので、進捗はパーツのレイヤーの動きが描き始めた時刻から数える（`StatusBarTickerView.motionStartTime`と同じ考え）。
    private func beginGeometryTransition() {
        geometryTicker?.stop()
        guard let from = displayedGeometry else { return }
        geometryTransition = (from, 0)
        let requestedAt = AppDependencies.mediaTime()
        let spring = SpringCurve(duration: 0.5, bounce: 0)
        var elapsed: CFTimeInterval?
        var waited = 0
        let ticker = FrameTicker(source: frameSource, longestElapsed: nil) { [weak self] frame in
            guard let self, geometryTransition != nil else { return false }
            if let started = elapsed {
                elapsed = started + frame
            } else if let begin = partMotionStartTime(after: requestedAt) {
                elapsed = max(AppDependencies.mediaTime() - begin, 0)
            } else {
                // 動くパーツがなければ、数フレーム待って、待ち始めから数える。
                waited += 1
                if waited > 3 { elapsed = 0 }
            }
            let time = elapsed ?? 0
            geometryTransition?.progress = CGFloat(spring.value(at: time))
            redrawOverlays()
            guard spring.isSettled(at: time) else { return true }
            endGeometryTransition()
            return false
        }
        geometryTicker = ticker
        ticker.start()
    }

    private func endGeometryTransition() {
        geometryTicker?.stop()
        geometryTicker = nil
        geometryTransition = nil
        redrawOverlays()
    }

    /// 見本の行のパーツを新しい位置へ動かす動きを描き始めた時刻。まだ描いていないか、動くパーツがなければnil。
    /// 位置と大きさの動きのうち、`requestedAt`より後に始まったものだけを見る。動くカスタム絵文字のように、前から続いている動きの時刻を拾わないため。
    private func partMotionStartTime(after requestedAt: CFTimeInterval) -> CFTimeInterval? {
        func find(_ layer: CALayer) -> CFTimeInterval? {
            for key in layer.animationKeys() ?? [] {
                guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation, animation.beginTime > 0,
                      let keyPath = animation.keyPath, Self.partMotionKeyPaths.contains(keyPath) else { continue }
                let begin = layer.convertTime(animation.beginTime, to: nil)
                if begin >= requestedAt { return begin }
            }
            return layer.sublayers?.lazy.compactMap(find).first
        }
        return timeline.collectionView.visibleCells.lazy.compactMap { find($0.layer) }.first
    }

    /// 値の変更でパーツを新しい位置へ動かすときに、レイヤーに付くアニメーション。
    private static let partMotionKeyPaths: Set<String> = ["position", "bounds", "bounds.size", "bounds.origin"]

    /// コンテナの画面で開いているコンテナの、間隔のバンド。横並びと縦並びは子のあいだを`columns`に、グリッドは列のあいだを`columns`に、行のあいだを`rows`に入れる。
    /// コンテナの画面でなければnil。
    private func containerGapRects(in guides: [AppearanceGuideFrame]) -> (columns: [CGRect], rows: [CGRect])? {
        guard case .container(let path) = guideFocus else { return nil }
        let containers = guides.map(\.guide)
        let thin = AppearanceHighlight.minimumGapThickness
        return (
            AppearanceLayoutMark.gap(.main).rects(in: containers, path: path, minimumThickness: thin),
            // 行の間隔はグリッドにだけ塗る。抜くパーツを探すため、入れ子のコンテナのガイドも渡す。
            containers.contains { $0.tag == path && $0.kind == .grid } ? AppearanceLayoutMark.gap(.row).rects(in: containers, path: path, minimumThickness: thin) : []
        )
    }

    /// 余白のボックスの図で選んだ辺の、見本の座標でのバンド。指定の画面の子（入れ子のコンテナなら、そのコンテナ）の、親が割り当てたスロットのその辺の内側に、余白の太さで取る。
    /// 0の辺は細い線で位置だけを示す。
    private func layoutBandRects(in guides: [AppearanceGuideFrame]) -> [CGRect]? {
        switch layoutBand {
        case .padding(let band)?:
            return paddingBandRects(band, in: guides)
        case .mark(.inlineGap)?:
            // インラインの間隔は、文字のコンテナのパーツの画面で、文字の中の間隔に塗る。
            guard case .child(_, let part?, _) = guideFocus else { return nil }
            let rects = rows.flatMap { row in row.inlineGapFrames(of: part, for: guideRows).map { row.convert($0, to: contentView) } }
            return rects.isEmpty ? nil : rects
        case .mark(let mark)?:
            // 間隔と配置方法は、コンテナの指定の画面で、そのコンテナの中に塗る。
            guard case .container(let path) = guideFocus else { return nil }
            let rects = mark.rects(in: guides.map(\.guide), path: path, minimumThickness: AppearanceHighlight.minimumGapThickness)
            return rects.isEmpty ? nil : rects
        case nil:
            // コンテナの画面では、項目を触っていなくても、間隔を示す。グリッドは列と行の間隔の両方。
            guard let gaps = containerGapRects(in: guides) else { return nil }
            let rects = gaps.columns + gaps.rows
            return rects.isEmpty ? nil : rects
        }
    }

    private func paddingBandRects(_ paddingBand: AppearancePaddingBand, in guides: [AppearanceGuideFrame]) -> [CGRect]? {
        let slots: [AppearanceGuide.Slot]
        switch guideFocus {
        case .child?:
            slots = guideFocus?.childSlots(in: guides.map(\.guide)) ?? []
        case .container(let path) where !path.isEmpty:
            slots = guides.filter { $0.guide.tag == Array(path.dropLast()) }.flatMap(\.guide.slots).filter { $0.content == .box(path) }
        case .container, .overview, nil:
            return nil
        }
        let thin = AppearanceHighlight.minimumGapThickness
        let rects = slots.map { slot -> CGRect in
            let frame = slot.frame
            let padding = paddingBand.padding
            switch paddingBand.side {
            case .top: return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: max(CGFloat(padding.top), thin))
            case .bottom: return CGRect(x: frame.minX, y: frame.maxY - max(CGFloat(padding.bottom), thin), width: frame.width, height: max(CGFloat(padding.bottom), thin))
            case .leading: return CGRect(x: frame.minX, y: frame.minY, width: max(CGFloat(padding.leading), thin), height: frame.height)
            case .trailing: return CGRect(x: frame.maxX - max(CGFloat(padding.trailing), thin), y: frame.minY, width: max(CGFloat(padding.trailing), thin), height: frame.height)
            }
        }
        return rects.isEmpty ? nil : rects
    }

    private func guideDrawing() -> AppearanceGuideOverlayView.Drawing {
        var geometry = currentGeometry()
        if let transition = geometryTransition {
            geometry.guides = AppearanceGuideTransition.interpolate(from: transition.from.guides, to: geometry.guides, progress: transition.progress)
            // 同じ項目の同じ行の場所どうしだけを補間する。触る項目が変わったら、新しい場所にすぐ描く。
            if var target = geometry.highlight, let start = transition.from.highlight,
               start.highlight == target.highlight, start.row == target.row, start.style == target.style {
                target.rects = AppearanceGuideTransition.interpolate(from: start.rects, to: target.rects, progress: transition.progress)
                geometry.highlight = target
            }
            // 余白のバンドも、太さと位置をパーツと同じ進捗で補間する。
            if let target = geometry.band, let start = transition.from.band, transition.from.bandKey == geometry.bandKey {
                geometry.band = AppearanceGuideTransition.interpolate(from: start, to: target, progress: transition.progress)
            }
        }
        displayedGeometry = geometry
        gridView.drawing = .init(zoom: zoom, contentSize: contentSize, fineThreshold: tuning.value(of: TuningCatalog.appearancePreviewFineGridThreshold))
        let contentView = contentView
        let overlay = overlay
        let toOverlay: (CGRect) -> CGRect = { contentView.convert($0, to: overlay) }
        return .init(
            lines: AppearanceGuideLines(guides: geometry.guides.map(\.guide), focus: guideFocus),
            convert: toOverlay,
            highlight: geometry.band == nil ? geometry.highlight.map { ($0.rects.map(toOverlay), $0.style) } : nil,
            band: geometry.band.map { ($0.map(toOverlay), Self.bandStyle(geometry.bandKey)) },
            accent: view.tintColor
        )
    }
}

extension ZoomableAppearancePreviewController {
    /// バンドの描画方法。コンテナの間隔とインラインの間隔は斜線ハッチングにし、余白と配置方法は塗りつぶす。
    fileprivate static func bandStyle(_ key: AppearanceLayoutBandKey?) -> AppearanceHighlight.Style {
        switch key?.kind {
        case .mark(.gap)?, .mark(.inlineGap)?, .containerGaps?: .hatch
        case .mark(.alignment)?, .padding?, nil: .fill
        }
    }
}

private extension CGRect {
    var nonNull: CGRect? { isNull ? nil : self }
}

// MARK: - オーバーレイレイヤー

/// ガイド線と強調表示を、プレビュー領域の座標で描く。拡大率によらず、線と見出しを画面上で同じ太さと大きさにするため。
final class AppearanceGuideOverlayView: UIView {
    struct Drawing {
        var lines: AppearanceGuideLines
        /// 見本の座標から、このレイヤーの座標へ。
        var convert: (CGRect) -> CGRect
        var highlight: (rects: [CGRect], style: AppearanceHighlight.Style)?
        /// レイアウトの項目（余白、間隔、配置方法）が効く場所のバンド。
        var band: (rects: [CGRect], style: AppearanceHighlight.Style)?
        var accent: UIColor
    }

    /// レイヤーに描くもの。外観プレビューではガイド線のレイヤーだけを薄くし、強調表示は出すため、レイヤーを分ける。
    enum Content {
        /// ガイド線、列と行の見出し、レイアウトの項目のバンド。
        case guides
        /// 触っている外観の項目の強調表示。
        case highlight
    }

    private let content: Content
    var drawGuides: (() -> Drawing?)?

    init(content: Content) {
        self.content = content
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 線の色の候補。アクセントカラーの色相に近いものは外す（`AppearanceGuidePalette`）。
    private static let candidates: [UIColor] = [.systemPurple, .systemTeal, .systemOrange, .systemIndigo, .systemGreen, .systemPink]

    private func lineColor(accent: UIColor) -> UIColor {
        let resolved = Self.candidates.map { $0.resolvedColor(with: traitCollection) }
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        accent.resolvedColor(with: traitCollection).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let hues = resolved.map { color -> CGFloat in
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            return h
        }
        let indices = AppearanceGuidePalette.indices(candidateHues: hues, accentHue: hue, accentSaturation: saturation, count: 1)
        return indices.first.map { resolved[$0] } ?? .secondaryLabel
    }

    /// 等倍以上での線の太さ。どの線も同じにする。
    private static let lineWidth: CGFloat = 1

    override func draw(_ rect: CGRect) {
        guard let drawing = drawGuides?() else { return }
        guard content == .guides else {
            if let highlight = drawing.highlight {
                drawHighlight(highlight, accent: drawing.accent)
            }
            return
        }
        let lines = drawing.lines
        // 線は不透明な1色で描く。同じ位置で重なっても、不透明度が上がって太く見えないため。
        let color = lineColor(accent: drawing.accent)
        color.setStroke()
        let solid = path(of: lines.segments, convert: drawing.convert)
        solid.stroke()
        let dashed = path(of: lines.dashedSegments, convert: drawing.convert)
        dashed.setLineDash([4, 3], count: 2, phase: 0)
        dashed.stroke()
        for grid in lines.labeledGrids {
            drawLabels(of: grid, convert: drawing.convert, color: color)
        }
        if let band = drawing.band {
            drawHighlight(band, accent: drawing.accent)
        }
    }

    private func path(of segments: [AppearanceGuideLines.Segment], convert: (CGRect) -> CGRect) -> UIBezierPath {
        let path = UIBezierPath()
        for segment in segments {
            switch segment.axis {
            case .vertical:
                let line = convert(CGRect(x: segment.position, y: segment.start, width: 0, height: segment.end - segment.start))
                path.move(to: CGPoint(x: line.minX, y: line.minY))
                path.addLine(to: CGPoint(x: line.minX, y: line.maxY))
            case .horizontal:
                let line = convert(CGRect(x: segment.start, y: segment.position, width: segment.end - segment.start, height: 0))
                path.move(to: CGPoint(x: line.minX, y: line.minY))
                path.addLine(to: CGPoint(x: line.maxX, y: line.minY))
            }
        }
        // 等倍より小さいときは、倍率に合わせて細くする。画面の1ピクセルより細くはしない。
        let scale = convert(CGRect(x: 0, y: 0, width: 1, height: 0)).width
        path.lineWidth = max(1 / max(traitCollection.displayScale, 1), Self.lineWidth * min(scale, 1))
        return path
    }

    /// 見出しとグリッドの線のあいだ。
    private static let labelGap: CGFloat = 3

    /// 見出しを見本の外側に置くために、見本の左右と上下に空ける場所。2桁の見出しが入る大きさ。
    static var outsideLabelSpace: CGSize {
        let size = labelBox("00")
        return CGSize(width: size.width + labelGap, height: size.height + labelGap)
    }

    /// 列と行の見出しを、グリッドの外側に出す。見出しは、列や行の見えている部分の中央に置く。グリッドの外側がプレビュー領域の外に出ていれば、プレビュー領域の端に寄せる。
    private func drawLabels(of grid: AppearanceGuideLines.Grid, convert: (CGRect) -> CGRect, color: UIColor) {
        let frame = convert(grid.frame)
        for column in grid.columns {
            let text = PostLayoutEditorTexts.columnName(column.index)
            let labelSize = Self.labelBox(text)
            let span = convert(CGRect(x: column.start, y: grid.frame.minY, width: column.end - column.start, height: 0))
            let lower = max(span.minX, bounds.minX + labelSize.width / 2)
            let upper = min(span.maxX, bounds.maxX - labelSize.width / 2)
            guard lower <= upper else { continue }
            drawLabel(text, at: CGPoint(x: (lower + upper) / 2, y: max(frame.minY - Self.labelGap, bounds.minY + labelSize.height)), anchor: .bottom, color: color)
        }
        for row in grid.rows {
            let text = PostLayoutEditorTexts.rowName(row.index)
            let labelSize = Self.labelBox(text)
            let span = convert(CGRect(x: grid.frame.minX, y: row.start, width: 0, height: row.end - row.start))
            let lower = max(span.minY, bounds.minY + labelSize.height / 2)
            let upper = min(span.maxY, bounds.maxY - labelSize.height / 2)
            guard lower <= upper else { continue }
            drawLabel(text, at: CGPoint(x: max(frame.minX - Self.labelGap, bounds.minX + labelSize.width), y: (lower + upper) / 2), anchor: .trailing, color: color)
        }
    }

    private enum Anchor {
        case bottom, trailing
    }

    private static var labelAttributes: [NSAttributedString.Key: Any] {
        [.font: UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 9, weight: .bold)), .foregroundColor: UIColor.white]
    }

    private static func labelBox(_ text: String) -> CGSize {
        let size = (text as NSString).size(withAttributes: labelAttributes)
        return CGSize(width: size.width + 6, height: size.height + 2)
    }

    private func drawLabel(_ text: String, at point: CGPoint, anchor: Anchor, color: UIColor) {
        let box = Self.labelBox(text)
        let origin: CGPoint = switch anchor {
        case .bottom: CGPoint(x: point.x - box.width / 2, y: point.y - box.height)
        case .trailing: CGPoint(x: point.x - box.width, y: point.y - box.height / 2)
        }
        let rect = CGRect(origin: origin, size: box)
        color.setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 2).fill()
        (text as NSString).draw(at: CGPoint(x: rect.minX + 3, y: rect.minY + 1), withAttributes: Self.labelAttributes)
    }

    /// `path`の中に、右上がりの斜線を並べた網を引く。
    private func drawHatch(in path: UIBezierPath, frame: CGRect, color: UIColor) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        path.addClip()
        let lines = UIBezierPath()
        let spacing: CGFloat = 4
        var x = frame.minX - frame.height
        while x < frame.maxX {
            lines.move(to: CGPoint(x: x, y: frame.maxY))
            lines.addLine(to: CGPoint(x: x + frame.height, y: frame.minY))
            x += spacing
        }
        lines.lineWidth = 1
        color.setStroke()
        lines.stroke()
        context.restoreGState()
    }

    /// 触っている項目の場所。大きさや文字の項目はUIパーツの少し外側に枠線を引き、間隔や余白の項目は塗りつぶす。
    private func drawHighlight(_ highlight: (rects: [CGRect], style: AppearanceHighlight.Style), accent: UIColor) {
        for rect in highlight.rects {
            let frame: CGRect
            let fill: CGFloat
            let lineWidth: CGFloat
            switch highlight.style {
            case .enclose:
                frame = rect.insetBy(dx: -3, dy: -3)
                fill = 0.06
                lineWidth = 1.5
            case .fill:
                frame = rect.insetBy(dx: -1, dy: -1)
                fill = 0.25
                lineWidth = 1
            case .hatch:
                frame = rect
                fill = 0.08
                lineWidth = 0
            }
            let path = UIBezierPath(roundedRect: frame, cornerRadius: min(4, frame.height / 2, frame.width / 2))
            accent.withAlphaComponent(fill).setFill()
            path.fill()
            // 網には、まわりの線を引かない。
            if highlight.style == .hatch {
                drawHatch(in: path, frame: frame, color: accent.withAlphaComponent(0.6))
                continue
            }
            path.lineWidth = lineWidth
            accent.setStroke()
            path.stroke()
        }
    }
}

// MARK: - 方眼

/// 見本の外側のキャンバスの方眼。4ptのマスで、16ptごとに少し濃い線を引く。投稿の上には描かない（投稿の背景が覆う）。
final class AppearanceCanvasGridView: UIView {
    struct Drawing {
        var zoom: AppearancePreviewZoom
        var contentSize: CGSize
        /// 4ptのマスが画面上でこれより小さければ、16ptの線だけにする。
        var fineThreshold: CGFloat
    }

    var drawing: Drawing? {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static let cell: CGFloat = 4
    private static let majorEvery = 4

    override func draw(_ rect: CGRect) {
        guard let drawing, drawing.zoom.scale > 0 else { return }
        let zoom = drawing.zoom
        let showsFine = Self.cell * zoom.scale >= drawing.fineThreshold
        let onePixel = 1 / max(traitCollection.displayScale, 1)
        let start = zoom.point(at: bounds.origin)
        let end = zoom.point(at: CGPoint(x: bounds.maxX, y: bounds.maxY))
        let first = (x: Int((start.x / Self.cell).rounded(.down)), y: Int((start.y / Self.cell).rounded(.down)))
        let last = (x: Int((end.x / Self.cell).rounded(.up)), y: Int((end.y / Self.cell).rounded(.up)))
        let fine = UIBezierPath()
        let major = UIBezierPath()
        for index in first.x...max(first.x, last.x) {
            let isMajor = index % Self.majorEvery == 0
            guard isMajor || showsFine else { continue }
            let x = (zoom.position(of: CGPoint(x: CGFloat(index) * Self.cell, y: 0)).x / onePixel).rounded() * onePixel + onePixel / 2
            let path = isMajor ? major : fine
            path.move(to: CGPoint(x: x, y: bounds.minY))
            path.addLine(to: CGPoint(x: x, y: bounds.maxY))
        }
        for index in first.y...max(first.y, last.y) {
            let isMajor = index % Self.majorEvery == 0
            guard isMajor || showsFine else { continue }
            let y = (zoom.position(of: CGPoint(x: 0, y: CGFloat(index) * Self.cell)).y / onePixel).rounded() * onePixel + onePixel / 2
            let path = isMajor ? major : fine
            path.move(to: CGPoint(x: bounds.minX, y: y))
            path.addLine(to: CGPoint(x: bounds.maxX, y: y))
        }
        fine.lineWidth = onePixel
        major.lineWidth = onePixel
        UIColor.label.withAlphaComponent(0.06).setStroke()
        fine.stroke()
        UIColor.label.withAlphaComponent(0.13).setStroke()
        major.stroke()
    }
}

// MARK: - SwiftUI

struct ZoomableAppearancePreview: UIViewControllerRepresentable {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var interfaceStyle: UIUserInterfaceStyle = .unspecified
    var settingsRevision = 0
    var openKey = 0
    var sampleKey: AnyHashable?
    var highlight: AppearanceHighlight?
    var guideFocus: AppearanceGuideFocus?
    var layoutBand: AppearanceLayoutBand?
    var isScrubbing = false
    var guideRows = AppearanceGuideRows.posts
    var tuning: TuningStore = AppDependencies.tuning

    func makeUIViewController(context: Context) -> ZoomableAppearancePreviewController {
        ZoomableAppearancePreviewController(timeline: timeline, tuning: tuning)
    }

    func updateUIViewController(_ controller: ZoomableAppearancePreviewController, context: Context) {
        controller.timeline.overrideUserInterfaceStyle = interfaceStyle
        controller.guideRows = guideRows
        controller.highlight = highlight
        controller.guideFocus = guideFocus
        controller.layoutBand = layoutBand
        controller.isScrubbing = isScrubbing
        controller.apply(entries: entries, settingsRevision: settingsRevision, openKey: openKey, sampleKey: sampleKey)
    }
}

/// 「外観」の「投稿」のプレビュー領域。高さは画面の高さの42%から始め、下のハンドルで変えられる。保存しない（docs/appearance.mdの「見本の場所の高さ」）。
struct ZoomableAppearancePreviewArea: View {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var interfaceStyle: UIUserInterfaceStyle = .unspecified
    /// 値がまとめて変わった回数。倍率と位置は変えずに並べ直す。
    var settingsRevision = 0
    /// 選んだ見本。変わったら、等倍に戻さず、今の倍率と位置から全体の表示へ動かす。
    var sampleKey: AnyHashable?
    var highlight: AppearanceHighlight?
    var guideFocus: AppearanceGuideFocus?
    var layoutBand: AppearanceLayoutBand?
    var isScrubbing = false
    var guideRows = AppearanceGuideRows.posts
    /// プレビュー領域と項目のリストを合わせた高さ。
    let availableHeight: CGFloat
    var tuning: TuningStore = AppDependencies.tuning
    @State private var height: CGFloat?
    @State private var dragStartHeight: CGFloat?
    /// 画面に出た回数。プッシュした画面から戻ったときは、そこで変えた値で見本が変わっているので、開き直す。
    @State private var appearances = 0

    var body: some View {
        VStack(spacing: 0) {
            ZoomableAppearancePreview(
                timeline: timeline, entries: entries, interfaceStyle: interfaceStyle, settingsRevision: settingsRevision, openKey: appearances, sampleKey: sampleKey,
                highlight: highlight, guideFocus: guideFocus, layoutBand: layoutBand, isScrubbing: isScrubbing, guideRows: guideRows, tuning: tuning
            )
            .frame(height: clamped(height ?? availableHeight * AppearancePreview.heightLimit))
            handle
        }
        .onAppear { appearances += 1 }
    }

    private var range: ClosedRange<CGFloat> {
        let lower = CGFloat(tuning.value(of: TuningCatalog.appearancePreviewMinimumHeight))
        let upper = max(availableHeight - CGFloat(tuning.value(of: TuningCatalog.appearancePreviewListMinimumHeight)), lower)
        return lower...upper
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// 見本と項目のリストの境目のつまみ。
    private var handle: some View {
        ZStack {
            Rectangle().fill(.bar)
            Capsule()
                .fill(.secondary)
                .frame(width: 36, height: 5)
        }
        .frame(height: 18)
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStartHeight ?? clamped(height ?? availableHeight * AppearancePreview.heightLimit)
                    dragStartHeight = start
                    height = clamped(start + value.translation.height)
                }
                .onEnded { _ in dragStartHeight = nil }
        )
        .accessibilityElement()
        .accessibilityLabel(SettingsTexts.Appearance.previewHeight)
        .accessibilityValue(SettingsTexts.Appearance.zoomPercent(Double(clamped(height ?? availableHeight * AppearancePreview.heightLimit) / max(availableHeight, 1))))
        .accessibilityAdjustableAction { direction in
            let current = clamped(height ?? availableHeight * AppearancePreview.heightLimit)
            switch direction {
            case .increment: height = clamped(current + 32)
            case .decrement: height = clamped(current - 32)
            @unknown default: break
            }
        }
    }
}

/// 見本でガイド線を引く行の種類。
enum AppearanceGuideRows {
    /// 投稿のレイアウトで組んだ行。
    case posts
    /// 通知のレイアウトで組んだ行。
    case notifications
    /// 投稿の行の中の、引用のレイアウトで組んだカード。
    case quotes
}

/// 見本の行。部品の場所（強調表示）と、ガイド線を返す。
@MainActor
protocol AppearancePreviewRow: UIView {
    func previewFrames() -> AppearancePreviewFrames
    /// `rows`のレイアウトで組んだ部分の、見本のガイド線（docs/appearance.mdの「ガイド線」）。行の座標で返す。組んでいなければ空。
    func layoutGuides(for rows: AppearanceGuideRows) -> [AppearanceGuide]
    /// `rows`のレイアウトで組んだ部分の、文字のコンテナ（パーツの名前`part`）の、インラインの間隔のフレーム。行の座標で返す。
    func inlineGapFrames(of part: String, for rows: AppearanceGuideRows) -> [CGRect]
}

extension PostContentView: AppearancePreviewRow {
    func layoutGuides(for rows: AppearanceGuideRows) -> [AppearanceGuide] {
        switch rows {
        case .posts: stackLayoutGuides
        case .quotes: quoteLayoutGuides
        case .notifications: []
        }
    }

    func inlineGapFrames(of part: String, for rows: AppearanceGuideRows) -> [CGRect] {
        switch rows {
        case .posts: PostLayoutPart(rawValue: part).map(inlineGapFrames(of:)) ?? []
        case .quotes: QuoteLayoutPart(rawValue: part).map(quoteInlineGapFrames(of:)) ?? []
        case .notifications: []
        }
    }
}

extension NotificationContentView: AppearancePreviewRow {
    func layoutGuides(for rows: AppearanceGuideRows) -> [AppearanceGuide] {
        rows == .notifications ? stackLayoutGuides : []
    }

    func inlineGapFrames(of part: String, for rows: AppearanceGuideRows) -> [CGRect] {
        guard rows == .notifications, let part = NotificationLayoutPart(rawValue: part) else { return [] }
        return inlineGapFrames(of: part)
    }
}

extension AccountRowView: AppearancePreviewRow {
    func previewFrames() -> AppearancePreviewFrames {
        [
            .accountRowAvatar: avatarPreviewFrame,
            .accountRowName: namePreviewFrame,
        ].compactMapValues(\.self)
    }

    func layoutGuides(for rows: AppearanceGuideRows) -> [AppearanceGuide] { [] }

    func inlineGapFrames(of part: String, for rows: AppearanceGuideRows) -> [CGRect] { [] }
}
