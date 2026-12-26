import SciaCore
import SwiftUI
import UIKit

/// 見本の場所、つまみ、境界線、その下のリスト。外観の設定のトップの画面とアイテムの画面で使う。決まりはdocs/appearance.mdの「アイテムの画面」「外観プレビュー」「見本の場所の高さ」にある。
/// 外観プレビューでは、見本の場所の高さを見本の高さに合わせ、つまみを出さない。レイアウトプレビューでは、見本の場所の高さをつまみで決める。
/// プレビューを切り替えるときと見本の高さが変わったときは、見本の場所の高さ、つまみ、境界線、リストの位置と、見本の倍率を、1つのスプリングでコマごとに置く。
final class AppearancePreviewPaneController<List: UIViewController>: UIViewController {
    let preview: ZoomableAppearancePreviewController
    let list: List
    private let tuning: TuningStore
    private let frameSource: any FrameSource
    private let handleView = LayoutPreviewHandleView()
    private let handle = UIHostingController(rootView: LayoutPreviewHandle())
    private let divider = UIView()
    private(set) var isLayoutForm: Bool
    /// レイアウトプレビューでつまみを使って最後に決めた見本の場所の高さ。画面を開いている間だけ保持する。
    private var chosenLayoutHeight: CGFloat?
    private var dragStartHeight: CGFloat?
    /// 今の見本の場所の高さ。まだ置いていなければnil。
    private var shownHeight: CGFloat?
    /// つまみを出している割合。外観プレビューで0、レイアウトプレビューで1。
    private var handleFraction: CGFloat
    /// 見本の高さを一度でも測ったか。測る前の高さから動かすと、開いた直後に見本の場所が縮むため。
    private var hasMeasuredContent = false
    private var driver: SpringDriver?
    /// プレビューを切り替えている途中なら、行き先がレイアウトプレビューか。
    private var formTransition: Bool?
    /// 動いている間のリストの高さ。動いている間は高さを変えずに位置だけを動かし、着いてから高さを合わせる。
    /// コマごとに高さを変えると、リストがコマごとに並べ直し、行を足す動きが止まって、足した行が着くまで見えなくなったため。
    private var listHeightDuringMotion: CGFloat?
    private static var handleHeight: CGFloat { 18 }

    init(timeline: TimelineViewController, list: List, isLayoutForm: Bool, tuning: TuningStore, frameSource: any FrameSource = DisplayLinkFrameSource.shared) {
        preview = ZoomableAppearancePreviewController(timeline: timeline, tuning: tuning, frameSource: frameSource)
        self.list = list
        self.tuning = tuning
        self.frameSource = frameSource
        self.isLayoutForm = isLayoutForm
        handleFraction = isLayoutForm ? 1 : 0
        super.init(nibName: nil, bundle: nil)
        preview.setLocksActualSize(!isLayoutForm)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        driver?.stop()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        for child in [list, preview] as [UIViewController] {
            addChild(child)
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }
        handleView.clipsToBounds = true
        handle.view.backgroundColor = .clear
        handle.sizingOptions = []
        addChild(handle)
        handleView.addSubview(handle.view)
        handle.didMove(toParent: self)
        view.addSubview(handleView)
        divider.backgroundColor = .separator
        view.addSubview(divider)
        handleView.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        handleView.adjust = { [weak self] step in self?.adjustHeight(by: step) }
        preview.onContentHeightChange = { [weak self] _ in self?.contentHeightChanged() }
        updateHandleAccessibility()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard driver == nil else { return }
        shownHeight = targetHeight(layout: isLayoutForm)
        layoutPanes()
    }

    // MARK: 高さ

    /// 見本の場所と項目のリストを合わせた高さ。
    private var availableHeight: CGFloat {
        max(view.bounds.height - view.safeAreaInsets.bottom, 0)
    }

    private var heightRange: ClosedRange<CGFloat> {
        let lower = CGFloat(tuning.value(of: TuningCatalog.appearancePreviewMinimumHeight))
        let upper = max(availableHeight - CGFloat(tuning.value(of: TuningCatalog.appearancePreviewListMinimumHeight)), lower)
        return lower...upper
    }

    private func clamped(_ height: CGFloat) -> CGFloat {
        min(max(height, heightRange.lowerBound), heightRange.upperBound)
    }

    /// レイアウトプレビューでは、つまみで決めた高さ（まだなければ画面の高さの42%）。外観プレビューでは、見本の高さに合わせ、画面の高さの42%を上限にする。
    private func targetHeight(layout: Bool) -> CGFloat {
        let limit = availableHeight * AppearancePreview.heightLimit
        if layout {
            return clamped(chosenLayoutHeight ?? limit)
        }
        let content = preview.contentHeight
        return content > 0 ? min(content, limit) : limit
    }

    /// 見本の場所、つまみ、境界線、リストを、今の高さとつまみの割合で置く。
    private func layoutPanes() {
        let width = view.bounds.width
        let height = (shownHeight ?? targetHeight(layout: isLayoutForm)).rounded()
        let handleHeight = Self.handleHeight * handleFraction
        let pixel = 1 / max(traitCollection.displayScale, 1)
        preview.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        handleView.frame = CGRect(x: 0, y: height, width: width, height: handleHeight)
        handle.view.frame = CGRect(x: 0, y: 0, width: width, height: Self.handleHeight)
        handle.view.alpha = min(max(handleFraction, 0), 1)
        divider.frame = CGRect(x: 0, y: height + handleHeight - pixel, width: width, height: pixel)
        let listTop = height + handleHeight
        list.view.frame = CGRect(x: 0, y: listTop, width: width, height: listHeightDuringMotion ?? max(view.bounds.height - listTop, 0))
        updateHandleAccessibility()
    }

    /// 外観プレビューでは、見本の高さが変わったら見本の場所の高さを合わせる。プレビューを切り替えている途中なら、今の位置から新しい行き先へ動かし直す。
    private func contentHeightChanged() {
        let measuredBefore = hasMeasuredContent
        hasMeasuredContent = true
        guard isViewLoaded else { return }
        if let layout = formTransition {
            moveToForm(layout, rebasing: true)
            return
        }
        guard !isLayoutForm else { return }
        let target = targetHeight(layout: false)
        guard let start = shownHeight, measuredBefore, abs(start - target) > 0.5, !UIAccessibility.isReduceMotionEnabled else {
            shownHeight = target
            layoutPanes()
            return
        }
        animate(listTops: (start, target)) { [weak self] progress in
            self?.shownHeight = start + (target - start) * progress
        } completion: {}
    }

    // MARK: 形の切り替え

    /// 外観プレビューとレイアウトプレビューを切り替える。見本の場所の高さ、つまみ、境界線、リスト、見本の倍率を1つのスプリングで動かす。
    /// 動いている途中で切り替え直したら、そのときの位置から新しい行き先へ動かす。
    func setLayoutForm(_ layout: Bool, animated: Bool) {
        guard layout != isLayoutForm else { return }
        isLayoutForm = layout
        updateHandleAccessibility()
        guard isViewLoaded, view.bounds.width > 0 else {
            preview.setLocksActualSize(!layout)
            handleFraction = layout ? 1 : 0
            return
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            let target = targetHeight(layout: layout)
            preview.beginModeTransition(toLayout: layout, viewport: CGSize(width: view.bounds.width, height: target.rounded()))
            driver?.stop()
            driver = nil
            formTransition = nil
            listHeightDuringMotion = nil
            shownHeight = target
            handleFraction = layout ? 1 : 0
            layoutPanes()
            preview.updateModeTransition(1)
            preview.endModeTransition()
            return
        }
        moveToForm(layout, rebasing: false)
    }

    /// 今の位置から、形の行き先へ動かす。
    /// - Parameter rebasing: 切り替えの途中に見本の高さが変わり、行き先を決め直す。見本の倍率も今の倍率から動かし直す。
    private func moveToForm(_ layout: Bool, rebasing: Bool) {
        let target = targetHeight(layout: layout)
        let viewport = CGSize(width: view.bounds.width, height: target.rounded())
        if rebasing {
            preview.rebaseModeTransition(viewport: viewport)
        } else {
            preview.beginModeTransition(toLayout: layout, viewport: viewport)
        }
        let startHeight = shownHeight ?? target
        let startFraction = handleFraction
        let targetFraction: CGFloat = layout ? 1 : 0
        let listTops = (startHeight + Self.handleHeight * startFraction, target + Self.handleHeight * targetFraction)
        formTransition = layout
        animate(listTops: listTops) { [weak self] progress in
            guard let self else { return }
            shownHeight = startHeight + (target - startHeight) * progress
            handleFraction = startFraction + (targetFraction - startFraction) * progress
            preview.updateModeTransition(progress)
        } completion: { [weak self] in
            self?.formTransition = nil
            self?.preview.endModeTransition()
        }
    }

    /// 見本の倍率の動き（`ZoomableAppearancePreviewController`の`animate(to:)`）と同じスプリングで、コマごとに`update`してから置き直す。
    /// - Parameter listTops: 動き始めと着いたときのリストの上端。動いている間のリストの高さは、上端が高いほうに合わせ、下が空かないようにする。
    private func animate(listTops: (CGFloat, CGFloat), _ update: @escaping @MainActor (CGFloat) -> Void, completion: @escaping @MainActor () -> Void) {
        driver?.stop()
        listHeightDuringMotion = max(view.bounds.height - min(listTops.0, listTops.1), listHeightDuringMotion ?? 0, 0)
        let driver = SpringDriver(spring: SpringCurve(duration: 0.5, bounce: 0), source: frameSource) { [weak self] progress in
            update(progress)
            self?.layoutPanes()
        } completion: { [weak self] in
            self?.driver = nil
            self?.listHeightDuringMotion = nil
            completion()
            self?.view.setNeedsLayout()
        }
        self.driver = driver
        driver.start()
    }

    // MARK: つまみ

    @objc private func dragged(_ recognizer: UIPanGestureRecognizer) {
        guard isLayoutForm else { return }
        switch recognizer.state {
        case .began:
            if driver != nil {
                driver?.stop()
                driver = nil
                formTransition = nil
                listHeightDuringMotion = nil
                handleFraction = 1
                layoutPanes()
                preview.endModeTransition(keepsCurrent: true)
            }
            dragStartHeight = shownHeight ?? targetHeight(layout: true)
        case .changed:
            let start = dragStartHeight ?? targetHeight(layout: true)
            setChosenHeight(start + recognizer.translation(in: view).y)
        default:
            dragStartHeight = nil
        }
    }

    private func adjustHeight(by step: CGFloat) {
        guard isLayoutForm, driver == nil else { return }
        setChosenHeight((shownHeight ?? targetHeight(layout: true)) + step)
    }

    private func setChosenHeight(_ height: CGFloat) {
        chosenLayoutHeight = clamped(height)
        shownHeight = chosenLayoutHeight
        layoutPanes()
    }

    private func updateHandleAccessibility() {
        handleView.isAccessibilityElement = isLayoutForm
        handleView.accessibilityLabel = SettingsTexts.Appearance.previewHeight
        handleView.accessibilityValue = SettingsTexts.Appearance.zoomPercent(Double((shownHeight ?? 0) / max(availableHeight, 1)))
    }
}

/// つまみの場所。読み上げでは、上下のスワイプで見本の場所の高さを変える。
final class LayoutPreviewHandleView: UIView {
    var adjust: ((CGFloat) -> Void)?

    override var accessibilityTraits: UIAccessibilityTraits {
        get { .adjustable }
        set {}
    }

    override func accessibilityIncrement() {
        adjust?(32)
    }

    override func accessibilityDecrement() {
        adjust?(-32)
    }
}

/// 見本と項目のリストの境目のつまみの形。レイアウトの画面のつまみ（`ZoomableAppearancePreviewArea`）と同じにする。境界線は、外観プレビューでも出すので別に引く。
struct LayoutPreviewHandle: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.bar)
            Capsule()
                .fill(.secondary)
                .frame(width: 36, height: 5)
        }
        .accessibilityHidden(true)
    }
}

struct LayoutOverviewPane<Kind: LayoutEditorKind>: UIViewControllerRepresentable {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var settingsRevision = 0
    var openKey = 0
    var sampleKey: AnyHashable?
    var guideRows = AppearanceGuideRows.posts
    let tree: PartLayoutTree<Kind.Part>
    var footer = LayoutTreeFooter<Kind.Page>()
    let actions: LayoutTreeActions<Kind>
    var tuning: TuningStore = AppDependencies.tuning

    func makeUIViewController(context: Context) -> AppearancePreviewPaneController<LayoutTreeViewController<Kind>> {
        AppearancePreviewPaneController(timeline: timeline, list: LayoutTreeViewController(tree: tree, mode: .overview), isLayoutForm: false, tuning: tuning)
    }

    func updateUIViewController(_ controller: AppearancePreviewPaneController<LayoutTreeViewController<Kind>>, context: Context) {
        controller.preview.guideRows = guideRows
        controller.preview.guideFocus = .overview
        controller.preview.apply(entries: entries, settingsRevision: settingsRevision, openKey: openKey, sampleKey: sampleKey)
        controller.list.actions = actions
        controller.list.update(tree)
        controller.list.update(footer)
    }
}

/// 外観の設定のトップの画面の、見本の場所から下。画面に出るたびに、見本を開き直す（`ZoomableAppearancePreviewArea`と同じ）。
struct LayoutOverviewPaneArea<Kind: LayoutEditorKind>: View {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var settingsRevision = 0
    var sampleKey: AnyHashable?
    var guideRows = AppearanceGuideRows.posts
    let tree: PartLayoutTree<Kind.Part>
    var footer = LayoutTreeFooter<Kind.Page>()
    let actions: LayoutTreeActions<Kind>
    /// 画面に出た回数。プッシュした画面から戻ったときは、そこで変えた値で見本が変わっているので、開き直す。
    @State private var appearances = 0

    var body: some View {
        LayoutOverviewPane<Kind>(
            timeline: timeline, entries: entries, settingsRevision: settingsRevision, openKey: appearances, sampleKey: sampleKey, guideRows: guideRows,
            tree: tree, footer: footer, actions: actions
        )
        .ignoresSafeArea(edges: .bottom)
        .onAppear { appearances += 1 }
    }
}

/// レイアウトの画面の、ツリーのリスト。
struct LayoutTreeList<Kind: LayoutEditorKind>: UIViewControllerRepresentable {
    let tree: PartLayoutTree<Kind.Part>
    var footer = LayoutTreeFooter<Kind.Page>()
    let actions: LayoutTreeActions<Kind>

    func makeUIViewController(context: Context) -> LayoutTreeViewController<Kind> {
        LayoutTreeViewController(tree: tree, mode: .tree)
    }

    func updateUIViewController(_ controller: LayoutTreeViewController<Kind>, context: Context) {
        controller.actions = actions
        controller.update(tree)
        controller.update(footer)
    }
}

/// レイアウトの画面。上に見本、下にレイアウトのツリーと置いていない部品を並べる。見本の倍率と見本の場所の高さは、アイテムの画面と同じ決まりにする（docs/post-layout.mdの「編集画面」）。
/// 行を選択すると、レイアウトの側を開いたアイテムの画面を開く。
struct LayoutTreeScreen<Kind: LayoutEditorKind, Item: View>: View {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var settingsRevision = 0
    var sampleKey: AnyHashable?
    var guideRows = AppearanceGuideRows.posts
    let tree: PartLayoutTree<Kind.Part>
    /// ツリーを作り直した回数。作り直すとコンテナのIDが振り直されるので、開いているコンテナのアイテムの画面を閉じる。開いたままだと、別のコンテナを指す。
    let treeGeneration: Int
    var footer = LayoutTreeFooter<Kind.Page>()
    let actions: LayoutTreeActions<Kind>
    @ViewBuilder let item: (PartLayoutTree<Kind.Part>.ID) -> Item
    @State private var opened: PartLayoutTree<Kind.Part>.ID?

    /// - Parameter opening: 開いたときに重ねておく項目の画面。
    init(
        timeline: TimelineViewController,
        entries: [TimelineEntry],
        settingsRevision: Int = 0,
        sampleKey: AnyHashable? = nil,
        guideRows: AppearanceGuideRows = .posts,
        tree: PartLayoutTree<Kind.Part>,
        treeGeneration: Int,
        footer: LayoutTreeFooter<Kind.Page> = LayoutTreeFooter<Kind.Page>(),
        actions: LayoutTreeActions<Kind>,
        opening: PartLayoutTree<Kind.Part>.ID? = nil,
        @ViewBuilder item: @escaping (PartLayoutTree<Kind.Part>.ID) -> Item
    ) {
        self.timeline = timeline
        self.entries = entries
        self.settingsRevision = settingsRevision
        self.sampleKey = sampleKey
        self.guideRows = guideRows
        self.tree = tree
        self.treeGeneration = treeGeneration
        self.footer = footer
        self.actions = actions
        self.item = item
        _opened = State(initialValue: opening)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ZoomableAppearancePreviewArea(
                    timeline: timeline, entries: entries, settingsRevision: settingsRevision, sampleKey: sampleKey,
                    guideFocus: .overview, guideRows: guideRows, availableHeight: geometry.size.height
                )
                LayoutTreeList<Kind>(tree: tree, footer: footer, actions: listActions)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .navigationTitle(PostLayoutEditorTexts.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened, as: Self.pushed) { id in
            item(id)
        }
        .onChange(of: treeGeneration) {
            if case .part = opened { return }
            opened = nil
        }
    }

    /// 部品の画面は、トップの画面から開く部品の画面と同じもので、開いたときにレイアウトの側を開いているだけなので、同じ開く先にする。
    private static func pushed(_ id: PartLayoutTree<Kind.Part>.ID) -> Pushed {
        switch id {
        case .part(let part): .screen(Kind.destination(of: Kind.page(of: part)))
        case .text(let part): .screen(Kind.ownTextDestination(of: part))
        case .box, .spacer, .unavailable: .withoutURL(reason: "コンテナと空白の番号は、ツリーを作り直すたびに振り直すので、URLに書いても同じ項目を指せないため")
        }
    }

    private var listActions: LayoutTreeActions<Kind> {
        var actions = actions
        actions.select = { id in
            // このバージョンが知らないノードは、値を変えられないので開かない（docs/settings-storage.md）。
            if case .unavailable = id { return }
            opened = id
        }
        return actions
    }
}
