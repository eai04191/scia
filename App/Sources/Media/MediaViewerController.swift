import AVKit
import Combine
import CoreImage
import MediaPlayer
import os
import SciaCore
import UIKit
import VisionKit

/// 投稿の添付ファイルを全画面で見る。左右のスワイプで切り替え、画像はピンチとダブルタップで拡大する。
///
/// 開くとき、閉じるとき、下へのスワイプで閉じる操作の間は、画像の複製をタイムラインのサムネイルとのあいだで動かす。
///
/// UIKitの遷移（標準のズームや、遷移を自前で描く仕組み）は使わない。標準のズームは画面全体に角丸と影を付けて変形するため画面の形の枠が見え、
/// 遷移を自前で描く仕組みは動いている間の操作を受け付けないため、開く途中で下へスワイプしても閉じられない。
/// ビューアはアニメーションなしで出し入れし、動きはビューアの中で描く。開く途中で指が触れたら、動きをその場で止めて指に追従させる。
/// 画像を隠さないよう閉じるボタンは置かず、VoiceOverのエスケープとキーボードのEscでも閉じられるようにする。
final class MediaViewerController: UIViewController {
    private var items: [MediaViewerItem]
    /// 投稿欄で選んだメディアを開いたときの操作。投稿の添付ファイルを見るときはnil。
    private let draftEditing: Editing?
    private let store: MediaImageStore<UIImage>
    /// 自分のサーバーにない添付ファイルの、読み込み先を問い合わせる。
    private let unfetchedMedia: UnfetchedMediaResolver
    private let unfetchedMemory: UnfetchedMediaMemory
    /// HDRのメディアを描画する輝度を参照する設定。
    private let settings: AppSettings
    private let pageController = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 16])
    private var pages: [Int: MediaPageController] = [:]
    private(set) var currentIndex: Int
    /// 添付ファイルへの操作をまとめたメニューを出す。
    private let menuButton: MenuButton = {
        let button = MenuButton()
        button.configuration = .glass()
        return button
    }()
    private let counterLabel = UILabel()
    private(set) lazy var captionView = CaptionView(settings: settings)
    /// 投稿欄から開いたとき、代替テキストを書く入力欄。書いている間だけ出す。
    private(set) lazy var descriptionEditor = AltTextEditorView(settings: settings)
    /// 代替テキストを書いている。
    private(set) var isEditingDescription = false
    /// 投稿欄から開いたときの、アップロードや代替テキストの送信の状態。この画面だけのアプリ内通知として、チップの列に差し出す。
    private var draftNotice: Notice?
    /// チップの列から見た、開いている度合い。0で下の画面の位置、1でメニューボタンの行のすぐ下に列を置く。
    private var noticePresence: CGFloat = 0
    /// この画面だけのチップの不透明度。開閉では開いている度合いに、スワイプして閉じる途中はボタン類と同じく背景に合わせる。
    private var noticeScreenAlpha: CGFloat = 0
    /// 共有や保存のためにダウンロードする処理。ビューアを閉じても保存を続けるため、セッションで持つ。nilなら共有と保存を出さない（投稿欄から開いたとき）。
    private let transfers: MediaTransferCenter?
    /// 添付ファイルの投稿。共有や保存の失敗を「最近の失敗」に残すときに添える。プロフィールの画像を開いたときはnil。
    private let subject: OperationStatus.Subject?
    /// 画像から読み取った文字を、システムの翻訳シートで訳す。
    private let translation = SystemTranslation()
    private var isChromeHidden = false
    private let dragToDismiss: DragToDismiss
    private lazy var dismissPan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))
    /// 閉じる操作を始めたときに触れていた位置。`view`の座標。画像をこの点を中心に縮め、指の下に同じ場所が来るようにする。
    private var dismissPanAnchor: CGPoint = .zero
    /// 閉じ終わったときに呼ぶ。複製がサムネイルへ戻る動きは、このあとも続く。
    var onDismiss: (() -> Void)?
    /// メニューの開く項目で、ファイルのURLを開く。ビューアを閉じ終えてから呼ぶ。nilなら開く項目を出さない（編集履歴から開いたときなど）。
    var onOpenURL: (@MainActor (URL, LinkBrowser) -> Void)?
    /// 閉じ終えたら開くURL。アプリ内のSafariのシートがビューアの下に隠れないよう、閉じてから開く。
    private var urlToOpenAfterDismiss: (url: URL, browser: LinkBrowser)?
    /// 複製がサムネイルへ戻る動きを終えたときに呼ぶ。投稿欄は、ここで入力欄にキーボードを戻す。
    var onCloseFinish: (() -> Void)?
    /// `closeItself(dismissed:)`で渡された、画面の重なりから外れたときに呼ぶもの。
    private var dismissedHandlers: [() -> Void] = []
    /// 黒い背景。画像だけを動かし、背景はその場で不透明度を上げ下げする。
    private let backdrop = UIView()
    /// 画面に収めるときに避ける領域を取得する。ページは左右にめくると動くため、動かないビューアの画面で取得し、各ページへ渡す。
    private let reservedRegionsView = MediaViewerReservedRegionsView()
    /// 開閉とドラッグで動かす画像の複製。縦横比を保って枠を埋めるように切り抜くため、枠の形をサムネイルとビューアの画像のあいだで変えるだけで、
    /// サムネイルと同じ切り抜き方へ移る。
    private let morph = FocusCroppedImageView()
    /// 複製のすぐ後ろに置く影。起点が影を落としていれば、起点の近くで同じ影にする。
    private let morphShadow = MorphShadowView()
    /// 複製に載せる、サムネイルに重ねた表示（ALT、GIF、残りの枚数）の複製。サムネイルに近いほど不透明度を上げ、ビューアの画像の大きさでは見せない。
    private var morphDecoration: MediaDecorationCopy?
    /// 複製のさらに手前に置く、サムネイルに重なっているビューの複製。重ねた表示と同じ不透明度で出し入れする。
    private var morphOverlap: MediaSourceOverlap?
    /// 複製に敷く、サムネイルの背景の色。重ねた表示と同じ不透明度で出し入れし、透明な部分のある画像でサムネイルとの見え方をそろえる。
    private var morphPlaceholderColor: UIColor?
    /// 複製の画像を、ページが描いている画像に合わせ続けるか。元の画像が届いたら、動いている途中でも差し替える。
    private var morphFollowsPage = false
    private var motion = Motion.idle
    private let timing: Timing
    private let sourceTile: @MainActor (String) -> (any MediaViewerSource)?
    /// 自分のサーバーにない添付ファイルのうち、開いている間に記録した読み先が変わったもの。タイムラインのタイルが表示を再描画しているので、閉じるときに重ねた表示を載せ直す。
    private var resolvedUnfetchedIDs: Set<MediaAttachment.ID> = []
    /// 添付ファイルの付いた投稿の投稿者のハンドルのサーバー。自分のサーバーにない添付ファイルを、元のサーバーから読むときに名前を出す（docs/unfetched-media.md）。
    var unfetchedOriginServer: String?
    /// 複製を動かしている間、タイムラインのサムネイルを隠している取り分。画像がそこへ戻っていく途中で消えて見えないよう、動かし始めから隠す。
    private var hiddenTile: ViewerConcealment?
    /// 開く途中と、開く途中でつかんでから複製を手前へ寄せ終えるまで、複製をタイムラインのバーの手前と奥に描き分ける。
    private var barLayering: MediaBarLayering?
    /// `barLayering`で、複製をバーの手前と奥のどちらに見せているか。
    private var barSwap = MediaBarSwap.front
    /// 開く途中でつかんだあと、複製をすべてバーの手前へ寄せる動き。
    private var barConvergence: SpringDriver?
    /// 閉じずに離して戻す間、影を戻る複製に付けたまま薄くする動き。
    private var shadowSettling: SpringDriver?
    /// 開閉の動きに、毎フレームの経過時間を送る元。テストでは、実際の時間に頼らずに動きを進めるため、手で送る元を渡す。
    var frameSource: any FrameSource = DisplayLinkFrameSource.shared

    struct Timing {
        /// サムネイルから広げて、ビューアで表示し終えるまでの時間。
        let openDuration: TimeInterval
        /// サムネイルへ縮めて戻すまでの時間。
        let closeDuration: TimeInterval
        /// 下へスワイプして閉じるときのバウンス。0でバウンスせずに止まり、大きいほど行き過ぎてから戻る。
        /// 指で力を加えたときだけバウンスさせ、タップで開くときや、ボタンで閉じるときはバウンスさせない。
        let dragCloseBounce: CGFloat
        /// 開閉するとき、画像のうちバーにかかる部分を、タイムラインの中に置いた複製でバーの奥に描く。
        let drawsUnderBars: Bool
        /// バーの奥にも描くとき、タイムラインの中の複製から最前面の複製へ受け渡し終える、開く動きの進捗。0から1。
        let openHandoffEnd: Double
        /// バーの奥にも描くとき、バーと重なる部分を最前面の複製へ入れ替え始める、開く動きの進捗。0から1。
        let openBarOverlapFadeStart: Double
        /// バーの奥にも描くとき、最前面の複製をタイムラインの中の複製へ受け渡し始める進捗。0から1。
        let handoffStart: Double
        /// バーの奥にも描くとき、閉じ始めにバーと重なっていた部分をタイムラインの中の複製へ入れ替え終える進捗。0から1。
        let barOverlapFadeEnd: Double
        /// 写真に保存したことを通知する表示を出しておく時間。
        let savedChipDuration: TimeInterval
        /// 動画を再生している間、最後に触れてからコントロールとボタンを隠すまでの時間。
        let videoControlsHideDelay: TimeInterval
        /// ダブルタップで10秒戻ったか進んだことを示す表示を、出しておく時間。
        let videoSkipEffectDuration: TimeInterval
        /// 画像をダブルタップして拡大するときと、戻すときの時間。
        let doubleTapZoomDuration: TimeInterval
        /// タイムラインで重ねた写真とのあいだの開閉で、写真の白いフチを細くしきる（閉じるときは太くし始める）動きの進捗。0から1。
        var paperBorderPortion: Double = 1
        /// 一覧とビューアのダイナミックレンジが違うときの開閉で、2つのダイナミックレンジの画像を入れ替える終わりに、下の画像をフェードアウトしてなくす区間。入れ替えの進捗の幅。0から1。
        var dynamicRangeUnderFadePortion: Double = 0.1
        /// 開く途中で左右にめくったときに、途中の表示状態をフェードアウトして、開ききった状態へ移す時間。
        var interruptedOpenFadeDuration: TimeInterval = 0.2
        /// 元のサイズの分からない画像が届いたときに、画面に収めたサイズから等倍へ縮小する時間。
        var naturalSizeDuration: TimeInterval = 0.3
        /// blurhashのぼかしを出していたところへ元の画像が届いたときに、クロスフェードで切り替える時間。
        var placeholderFadeDuration: TimeInterval = 0.15
        /// 代替テキストを書き始めるときと書き終えるときに、下の説明バーと入力欄をフェードで入れ替える時間。
        var descriptionEditorFadeDuration: TimeInterval = 0.2
        /// 動画とGIFの最初のフレームを描けないまま、読み込み中のインジケーターを出すまでの時間。
        var videoLoadingIndicatorDelay: TimeInterval = 0.5
    }

    /// 投稿欄で選んだメディアを開いたときの操作。ビューアは投稿欄を知らず、メニューと代替テキストの編集完了をここから渡す。
    struct Editing {
        /// 代替テキストの文字数の上限。
        let descriptionLimit: Int
        /// 代替テキストの残りの文字数がこれ以下になったら、残りを出す。
        let descriptionRemainingThreshold: Int
        /// 代替テキストの入力欄を伸ばす最大の行数。
        let descriptionMaxLines: Int
        /// メニューに「代替テキストを編集」に続けて出す項目。`MediaViewerItem.id`を受け取る。
        let menuElements: @MainActor (String) -> [UIMenuElement]
        /// 代替テキストを編集し終えた。変更していなくても呼ぶ。
        let commitDescription: @MainActor (String, String) -> Void
        /// 失敗の表示を選択した。理由と、再送するか外すかを、渡したビューアの上に出す。
        let showFailure: @MainActor (String, UIViewController) -> Void
        /// いま代替テキストを書き換えられる。投稿を送っている間と、準備を待っている間は書き換えられない。
        var canEditDescription: @MainActor () -> Bool = { true }
    }

    /// - Parameter sourceTile: `MediaViewerItem.id`のサムネイルを返す。開閉のたびに呼ぶため、閉じるまでにタイムラインの行が再利用されても今の位置を返せる。
    ///   見つからなければnilを返し、画像を動かさずに薄くして開閉する。
    init(
        items: [MediaViewerItem],
        startIndex: Int,
        store: MediaImageStore<UIImage>,
        dragToDismiss: DragToDismiss,
        timing: Timing,
        editing: Editing? = nil,
        transfers: MediaTransferCenter? = nil,
        subject: OperationStatus.Subject? = nil,
        settings: AppSettings,
        unfetchedMemory: UnfetchedMediaMemory = AppDependencies.unfetchedMediaMemory,
        unfetchedMedia: UnfetchedMediaResolver = AppDependencies.unfetchedMedia,
        sourceTile: @escaping @MainActor (String) -> (any MediaViewerSource)?
    ) {
        precondition(items.indices.contains(startIndex), "開く添付ファイルの位置が範囲外です")
        self.items = items
        self.settings = settings
        self.unfetchedMemory = unfetchedMemory
        self.unfetchedMedia = unfetchedMedia
        self.draftEditing = editing
        self.store = store
        self.transfers = transfers
        self.subject = subject
        self.dragToDismiss = dragToDismiss
        self.timing = timing
        self.sourceTile = sourceTile
        currentIndex = startIndex
        super.init(nibName: nil, bundle: nil)
        // 閉じる操作の間に背景を薄くしてタイムラインを透かすため、開いている間もタイムラインを残す。
        modalPresentationStyle = .overFullScreen
        // 開閉はビューアの中で描き、出し入れはアニメーションなしで行う。ほかの経路でアニメーションつきで閉じられたときは、下から滑らせずに薄くする。
        modalTransitionStyle = .crossDissolve
        // 全画面でない表示では、ステータスバーの表示を自分で制御すると宣言しないと、画像だけにしたときに隠せない。
        modalPresentationCapturesStatusBarAppearance = true
    }

    convenience init(
        attachments: [MediaAttachment],
        startIndex: Int,
        store: MediaImageStore<UIImage>,
        dragToDismiss: DragToDismiss,
        timing: Timing,
        transfers: MediaTransferCenter? = nil,
        subject: OperationStatus.Subject? = nil,
        settings: AppSettings,
        unfetchedMemory: UnfetchedMediaMemory = AppDependencies.unfetchedMediaMemory,
        unfetchedMedia: UnfetchedMediaResolver = AppDependencies.unfetchedMedia,
        sourceTile: @escaping @MainActor (MediaAttachment.ID) -> (any MediaViewerSource)?
    ) {
        self.init(
            // 自分のサーバーにない添付ファイルで、前に読めた先を記録していれば、問い合わせずにその先で開く。
            items: attachments.map { attachment in
                let resolved = unfetchedMemory.resolving(attachment, asksOrigin: settings.loadsUnfetchedMediaFromOrigin)
                var item = MediaViewerItem(resolved, rememberedUnfetched: resolved == attachment ? nil : attachment)
                item.readLimit = unfetchedMemory.readLimit(for: attachment, asksOrigin: settings.loadsUnfetchedMediaFromOrigin)
                return item
            },
            startIndex: startIndex,
            store: store,
            dragToDismiss: dragToDismiss,
            timing: timing,
            transfers: transfers,
            subject: subject,
            settings: settings,
            unfetchedMemory: unfetchedMemory,
            unfetchedMedia: unfetchedMedia,
            sourceTile: sourceTile
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var currentItem: MediaViewerItem { items[currentIndex] }

    /// 拡大して見ている間は、下へのスワイプを画像の移動に使い、閉じる操作にしない。
    var allowsInteractiveDismiss: Bool {
        pages[currentIndex]?.allowsInteractiveDismiss ?? true
    }

    /// 開閉の動きの終点にする、表示中の添付ファイルの枠。`view`の座標で返す。
    func contentFrame(in view: UIView) -> CGRect {
        guard let page = pages[currentIndex] else { return view.bounds }
        return page.view.convert(page.contentFrame, to: view)
    }

    /// 表示中の添付ファイルの、いま見えている枠。`view`の座標。元の大きさの分かった画像を等倍へ縮めている途中は、縮んでいく途中の枠を返す。
    /// 複製を出し始める位置と、開く動きの行き先に使う。戻す動きの行き先には、縮み終えた枠（`contentFrame(in:)`）を使う。
    private func presentedContentFrame(in view: UIView) -> CGRect {
        guard let page = pages[currentIndex] else { return view.bounds }
        return page.view.convert(page.presentedContentFrame, to: view)
    }

    /// 複製を動かしているか。開き終わり、閉じる操作もしていなければfalse。
    var isMoving: Bool {
        if case .idle = motion { return false }
        return true
    }

    override var prefersStatusBarHidden: Bool { isChromeHidden }
    override var prefersHomeIndicatorAutoHidden: Bool { isChromeHidden }

    /// キーボードのEscを受けるため、表示されたらファーストレスポンダーになる。
    override var canBecomeFirstResponder: Bool { true }

    /// 画面に入った最初のフレームから、サムネイルの位置に複製を置いて開き始める。
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if isBeingPresented {
            transfers?.viewerDidOpen(self)
            // チップの列はルートの画面のすぐ上にあり、重ねて出したビューアに隠れるため、ビューアの上へ出す。
            overlay?.bringToFront()
            overlay?.update()
            beginOpening()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !isEditingDescription {
            becomeFirstResponder()
        }
    }

    /// 閉じたら、チップの列のアプリ全体のものを、閉じる動きと同じ時間をかけて下の画面の位置へ動かす。この画面だけのものは、列から外れて薄くなる。
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed {
            overlay?.update(.animated(timing.closeDuration))
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            // 閉じる動きを通らずに閉じられたら、ここでチップの列をルートの画面のすぐ上に戻す。動きを通るときは、動きを終えてから戻す。
            if case .closing = motion {} else {
                presentingViewController?.noticeOverlay?.returnBelowPresentations()
            }
            transfers?.viewerDidClose(self)
            showHiddenTile()
            onDismiss?()
            let handlers = dismissedHandlers
            dismissedHandlers = []
            handlers.forEach { $0() }
            if let pending = urlToOpenAfterDismiss {
                urlToOpenAfterDismiss = nil
                onOpenURL?(pending.url, pending.browser)
            }
        }
    }

    /// 画像の複製が見えているか。見えている間はページの画像を隠す。
    var isContentHiddenForTransition: Bool {
        !morph.isHidden
    }

    /// 複製に描いている画像。
    var morphImage: UIImage? {
        morph.image
    }

    /// 複製の画像を最後に差し替えたときに、前の画像から薄く入れ替えた時間。
    var morphImageCrossfadeDuration: TimeInterval {
        morph.lastCrossfadeDuration
    }

    /// 複製の紙の色。
    var morphPaperColor: UIColor {
        morph.paperColor
    }

    /// 右上のメニューボタンの不透明度。ボタン類は同じ不透明度で出し入れする。
    var chromeAlpha: CGFloat {
        menuButton.alpha
    }

    /// 起点の上に重なっているビューの複製を、画像の複製の手前に重ねている。
    var showsSourceOverlap: Bool {
        morphOverlap != nil
    }

    /// 複製の角度（ラジアン）、回転を戻したときのフレーム（複製を載せているレイヤーの座標。閉じる動きではウィンドウと同じ）、白いフチの幅、中身の不透明度、暗さ。
    var morphPlacement: (rotation: CGFloat, unrotatedFrame: CGRect, border: CGFloat, contentOpacity: CGFloat, dimming: CGFloat, shadowOpacity: Float) {
        (morph.transformRotation, morph.unrotatedFrame, morph.paperBorder, morph.contentOpacity, morph.dimming, morphShadow.isHidden ? 0 : morphShadow.opacity * Float(morphShadow.alpha))
    }

    /// 複製の見えている画像のダイナミックレンジ。ほぼ見えない（不透明度が1%未満の）ものは除く。
    var morphDynamicRanges: Set<Int> {
        Set(morph.visibleDynamicRanges.filter { $0.alpha >= 0.01 }.map(\.range.rawValue))
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title: MediaViewerTexts.close, action: #selector(close), input: UIKeyCommand.inputEscape)]
    }

    /// VoiceOverの2本指のZで閉じる。
    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    /// 複製をサムネイルへ縮めてから閉じる。代替テキストを書いていれば、書き終えてから閉じる。
    @objc func close() {
        UserAction.closeViewer(.button).record()
        beginClosing()
    }

    /// 共有で投稿欄に入れるときや、外から送られた行き先を開くときのように、ビューアの中の操作によらずに閉じる。閉じ方は`close()`と同じ。
    /// `dismissed`は、画面の重なりから外れたときに呼ぶ。複製がサムネイルへ戻る動きは、そのあとも続く。
    func closeItself(dismissed: @escaping () -> Void) {
        // 閉じる動きの途中なら、もう画面の重なりから外れている。
        guard presentingViewController != nil, !isBeingDismissed else {
            dismissed()
            return
        }
        dismissedHandlers.append(dismissed)
        // 上に重ねたメニューやシートを先に閉じる。重ねたまま閉じると、閉じる動きの上にそれらが残る。
        dismissPresentedScreens(animated: false) { [weak self] in self?.beginClosing() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        backdrop.backgroundColor = .black
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)
        reservedRegionsView.frame = view.bounds
        reservedRegionsView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        reservedRegionsView.onChange = { [weak self] regions in
            guard let self else { return }
            for page in self.pages.values {
                page.reservedRegions = regions
            }
        }
        view.addSubview(reservedRegionsView)
        overrideUserInterfaceStyle = .dark
        MediaDynamicRangeTraits.follow(self, settings: settings, { $0.viewerMediaDynamicRange }) { viewer, range in
            viewer.traitOverrides.imageDynamicRange = range
            viewer.traitOverrides.mediaDynamicRange = range
        }
        // 下にタイムラインを残しているため、VoiceOverがそちらを読まないようにする。
        view.accessibilityViewIsModal = true
        addChild(pageController)
        pageController.view.frame = view.bounds
        pageController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pageController.view)
        pageController.didMove(toParent: self)
        pageController.dataSource = self
        pageController.delegate = self
        pageController.setViewControllers([page(at: currentIndex)], direction: .forward, animated: false)
        morph.isHidden = true
        view.addSubview(morph)
        morphShadow.follow(morph, alpha: 1)
        setUpChrome()
        updateChrome()
        translation.install(in: self)
        dismissPan.delegate = self
        // ピンチの2本指を閉じる操作と取り違えないようにする。
        dismissPan.maximumNumberOfTouches = 1
        // トラックパッドの2本指スクロールでも、指でスワイプするのと同じように閉じられるようにする（Macやトラックパッド付きのiPad）。
        dismissPan.allowedScrollTypesMask = .continuous
        view.addGestureRecognizer(dismissPan)
        AppDependencies.stateDumps.register("mediaViewer", owner: self) { $0.stateDump() }
    }

    func stateDump() -> String {
        let page = pages[currentIndex]
        return """
        motion: \(motion.label)
        index: \(currentIndex) / \(items.count) type=\(currentItem.kind) local=\(currentItem.serverAttachment == nil) status=\(currentItem.draftStatus.map { "\($0)" } ?? "nil")
        aspectRatio: \(currentItem.aspectRatio.map { "\($0)" } ?? "nil")
        editingDescription: \(isEditingDescription)
        view.bounds: \(view.bounds.size)
        morph: hidden=\(morph.isHidden) frame=\(morph.frame) image=\(morph.image.map { "\($0.size)" } ?? "nil")
        contentFrame: \(contentFrame(in: view))
        page: \(page.map { "\($0.view.bounds.size)" } ?? "nil")
        animatingPages: \(pages.filter { ($0.value as? ImagePageController)?.isAnimating == true }.keys.sorted())
        \(page?.stateDump() ?? "")
        """
    }

    private func setUpChrome() {
        menuButton.configuration?.image = UIImage(systemName: "ellipsis")
        menuButton.accessibilityLabel = MediaViewerTexts.moreActions
        // メニューを開いている間は、動画コントロールを自動で隠さない。閉じたら、そこから数え直す。
        menuButton.onMenuOpenChange = { [weak self] isOpen in
            guard let self, !isOpen else { return }
            self.pages[self.currentIndex]?.interactionDidEnd()
        }
        // 開くたびに、表示中の添付ファイルに合わせて項目を作り直す。
        menuButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.menuElements() ?? [])
        }])
        menuButton.showsMenuAsPrimaryAction = true
        captionView.onOpen = { [weak self] in
            guard let self else { return }
            if let editing = self.draftEditing, editing.canEditDescription() {
                self.beginEditingDescription()
            } else {
                self.showAltText()
            }
        }
        captionView.isEditable = draftEditing != nil
        counterLabel.font = .preferredFont(forTextStyle: .subheadline)
        counterLabel.adjustsFontForContentSizeCategory = true
        counterLabel.textColor = .white
        counterLabel.isHidden = items.count == 1
        setUpDescriptionEditing()
        for view in [menuButton, counterLabel, captionView, descriptionEditor] {
            view.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(view)
        }
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            menuButton.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            menuButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            counterLabel.centerYAnchor.constraint(equalTo: menuButton.centerYAnchor),
            counterLabel.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            captionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            captionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            captionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            captionView.contentBottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -8),
            descriptionEditor.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            descriptionEditor.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            descriptionEditor.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    private func setUpDescriptionEditing() {
        descriptionEditor.isHidden = true
        descriptionEditor.limit = draftEditing?.descriptionLimit ?? 0
        if let draftEditing {
            descriptionEditor.remainingThreshold = draftEditing.descriptionRemainingThreshold
            descriptionEditor.maxLines = draftEditing.descriptionMaxLines
        }
        descriptionEditor.onEnd = { [weak self] text in self?.descriptionEditingDidEnd(text) }
        descriptionEditor.onDone = { [weak self] in self?.endEditingDescription() }
    }

    private var chromeViews: [UIView] { [menuButton, counterLabel, captionView] }

    /// 閉じる操作と閉じるアニメーションを始めたときに、ページ内のオーバーレイ（動画コントロールと暗くする背景）のスナップショット。
    /// 動かしている間はページを空のマスクで隠すため、スナップショットを撮らないと、つかんだ瞬間にオーバーレイが1フレームで消える。
    /// オーバーレイは動く画像と位置が合わなくなるため、ボタン類のように指の位置で不透明度を決めず、始めたところからフェードアウトして消す。
    private var pageOverlayCopies: [UIView] = []

    /// 開く途中で左右にめくったときに、止めた動きの途中の見え方のスナップショット。薄くし終えたらnil。
    private(set) var interruptedMotionCopy: UIView?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // 回転で画面の大きさが変わったときに、ページを並べ直す前に避ける領域を取得し直す。
        reservedRegionsView.frame = view.bounds
        reservedRegionsView.refresh()
        layOutPages()
        updateBottomCoveredHeight()
    }

    /// 代替テキストを書いている間は、画像をキーボードと入力欄に隠れない範囲に縮小して収め、書きながら見られるようにする。
    /// フレームサイズを変えると拡大表示が倍率を再計算して画像が跳ぶため、フレームは画面いっぱいのまま、縮小して移動するtransformをかける。
    /// 入力欄はキーボードに付いて動き、この再レイアウトはキーボードのアニメーションの中で呼ばれるため、transformもキーボードと一緒に動く。
    private func layOutPages() {
        let bounds = CGRect(origin: .zero, size: view.bounds.size)
        if pageController.view.bounds != bounds {
            pageController.view.bounds = bounds
        }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if pageController.view.center != center {
            pageController.view.center = center
        }
        let transform = editingPageTransform()
        if pageController.view.transform != transform {
            pageController.view.transform = transform
        }
    }

    /// キーボードが出ている間だけ縮める。書き始める前の並べ直しや、書き終えた後は、キーボードの動きの外で呼ばれるため縮めない。
    private func editingPageTransform() -> CGAffineTransform {
        guard isEditingDescription, descriptionEditor.isEditing, let page = pages[currentIndex] else { return .identity }
        // 枠は画面と同じ大きさで原点も同じなので、枠の座標がそのまま画面の座標になる。
        let content = page.view.convert(page.contentFrame, to: pageController.view)
        // 上は書いていないときと同じく、ボタンや状態の表示と重ねてよい。ボタンは右上にしかなく、タップで隠せるため。アイランドなどの避ける範囲には重ねない。
        let editableSize = CGSize(width: view.bounds.width, height: descriptionEditor.frame.minY)
        // `fittingTransform`は画面に見えている部分だけを収めるので、避ける辺も見えている部分の大きさで決める。
        let edges = MediaViewerFit.edges(for: content.intersection(view.bounds).size, avoiding: reservedRegionsView.regions, in: editableSize)
        let available = CGRect(x: edges.left, y: edges.top, width: view.bounds.width - edges.left - edges.right, height: descriptionEditor.frame.minY - edges.top)
        return Self.fittingTransform(content: content, into: available, in: view.bounds)
    }

    /// `bounds`の中央を軸にした変形で、`content`を`available`に収まるまで縮め、`available`の中央に置く。収まっていれば縮めない。
    /// 拡大して画面からはみ出していれば、見えている部分だけを収める。はみ出した画像全体を収めると、見えている範囲ごと小さくなりすぎるため。
    static func fittingTransform(content: CGRect, into available: CGRect, in bounds: CGRect) -> CGAffineTransform {
        let content = content.intersection(bounds)
        guard !content.isNull, content.width > 0, content.height > 0, available.width > 0, available.height > 0 else { return .identity }
        let scale = min(1, available.width / content.width, available.height / content.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let x = available.midX - center.x - scale * (content.midX - center.x)
        let y = available.midY - center.y - scale * (content.midY - center.y)
        return CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale)
    }

    /// 画面の下で、説明に隠れている高さ。説明を出していなければ0。
    private var captionCoveredHeight: CGFloat {
        captionView.isHidden ? 0 : view.bounds.maxY - captionView.frame.minY
    }

    /// 説明に隠れている高さをページへ伝え、ページの中のボタンをそれより上に出させる。
    private func updateBottomCoveredHeight() {
        for page in pages.values {
            page.bottomCoveredHeight = captionCoveredHeight
        }
    }

    /// - Parameter animatingCaption: 説明の出し入れと文の差し替えを、薄くして行う。ボタン類を隠すタップと、ページをめくり終えたとき。
    private func updateChrome(animatingCaption: Bool = false) {
        counterLabel.text = "\(currentIndex + 1) / \(items.count)"
        let description = currentItem.description ?? ""
        // 投稿欄から開いたときは、空でも代替テキストを書き始められるよう出しておく。
        let showsCaption = !(isChromeHidden || isEditingDescription || (description.isEmpty && draftEditing == nil))
        if animatingCaption, view.window != nil {
            transitionCaption(to: description, shows: showsCaption)
        } else {
            captionShown = showsCaption
            captionView.text = description
            captionView.isHidden = !showsCaption
        }
        for page in pages.values {
            page.isEditingDescription = isEditingDescription
        }
        updateDraftStatus()
        // ページをめくったら、ダウンロード中のチップを、いま見ている添付ファイルに合わせて出し直す。
        overlay?.update()
        view.setNeedsLayout()
    }

    /// 説明を出す向きか。薄くして消す途中は、`isHidden`がまだ偽でも偽になる。
    private var captionShown = true
    /// 説明の出し入れを始めた回数。途中で向きを変えると、前の動きの完了がその場で呼ばれるため、最後の動きの完了でだけ隠す。
    private var captionGeneration = 0

    /// 説明を薄くして出し入れし、出たままなら文をクロスフェードで差し替える。`isHidden`はアニメーションしないため、
    /// 消すときは薄くし終えてから隠す。消える途中にまた出すときは、見えている不透明度から戻す。
    private func transitionCaption(to description: String, shows: Bool) {
        let wasShown = captionShown
        captionShown = shows
        captionGeneration += 1
        let generation = captionGeneration
        let duration = Self.chromeFadeDuration
        if shows {
            if captionView.isHidden {
                captionView.alpha = 0
                captionView.isHidden = false
                captionView.text = description
            } else if captionView.text != description {
                UIView.transition(with: captionView, duration: duration, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    self.captionView.text = description
                }
            }
            UIView.animateSpring(duration: duration, in: captionView) {
                self.captionView.alpha = 1
            }
            return
        }
        guard wasShown, !captionView.isHidden else {
            captionView.text = description
            captionView.isHidden = true
            return
        }
        UIView.animateSpring(duration: duration, in: captionView) {
            self.captionView.alpha = 0
        } completion: {
            guard generation == self.captionGeneration, !self.captionShown else { return }
            self.captionView.isHidden = true
            self.captionView.text = description
            // 隠したあとの不透明度は、ほかのボタン類と揃える。閉じる操作を取り消したあとに透明のまま残らないようにする。
            self.captionView.alpha = self.isChromeHidden ? 0 : 1
            self.view.setNeedsLayout()
        }
    }

    /// ボタン類と説明を薄くして出し入れする時間。
    private static let chromeFadeDuration: TimeInterval = 0.2

    /// 動画ページの要求に応じて、ボタンと説明を表示・非表示にする。再生している間に触れずにいたときと、再生し終えたとき。
    /// 代替テキストを書いている間と、開閉や閉じる操作で動かしている間は、隠さない。
    private func setChromeHidden(_ hidden: Bool) {
        guard hidden != isChromeHidden else { return }
        if hidden {
            guard !isEditingDescription, !menuButton.isMenuOpen, case .idle = motion else { return }
        }
        toggleChrome()
    }

    /// 画像を1回タップしたら、ボタンと説明を隠して画像だけにする。もう1回で戻す。
    fileprivate func toggleChrome() {
        isChromeHidden.toggle()
        UIView.animateSpring(duration: Self.chromeFadeDuration, in: view) {
            // 説明は、出し入れと一緒に`updateChrome`が薄くする。
            for view in self.chromeViews where view !== self.captionView {
                view.alpha = self.isChromeHidden ? 0 : 1
            }
            self.setNeedsStatusBarAppearanceUpdate()
        }
        updateChrome(animatingCaption: true)
        for page in pages.values {
            page.setChromeHidden(isChromeHidden, animated: true)
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }

    private func page(at index: Int) -> MediaPageController {
        if let page = pages[index] { return page }
        let item = items[index]
        let page: MediaPageController = switch Self.pageKind(of: item) {
        case .image: ImagePageController(item: item, store: store, preview: imageSource(of: item.id)?.loadedThumbnail ?? item.localThumbnail)
        case .player: PlayerPageController(item: item, preview: imageSource(of: item.id)?.loadedThumbnail ?? item.localThumbnail)
        case .unsupported:
            UnsupportedPageController(item: item, store: store, resolver: unfetchedMedia, asksOrigin: settings.loadsUnfetchedMediaFromOrigin, originServerName: unfetchedOriginServer)
        }
        if let unsupported = page as? UnsupportedPageController {
            unsupported.onResolve = { [weak self] attachment, file in self?.openUnfetched(attachment, at: file) }
        }
        if let unfetched = item.rememberedUnfetched {
            page.onLoadFailure = { [weak self] in self?.reaskUnfetched(unfetched) }
        }
        page.index = index
        page.onSingleTap = { [weak self] in self?.toggleChrome() }
        page.menuElements = { [weak self] in self?.menuElements() ?? [] }
        page.setChromeHidden(isChromeHidden, animated: false)
        page.onOpenInBrowser = { [weak self] url in self?.openInBrowser(url) }
        page.bottomCoveredHeight = captionCoveredHeight
        page.reservedRegions = reservedRegionsView.regions
        page.isEditingDescription = isEditingDescription
        if let image = page as? ImagePageController {
            image.doubleTapZoomDuration = timing.doubleTapZoomDuration
            image.naturalSizeDuration = timing.naturalSizeDuration
            image.placeholderFadeDuration = timing.placeholderFadeDuration
        }
        if let player = page as? PlayerPageController {
            player.controlsHideDelay = timing.videoControlsHideDelay
            player.skipEffectDuration = timing.videoSkipEffectDuration
            player.loadingIndicatorDelay = timing.videoLoadingIndicatorDelay
            player.onRequestChromeHidden = { [weak self, weak player] hidden in
                guard let self, let player, player.index == self.currentIndex else { return }
                self.setChromeHidden(hidden)
            }
        }
        page.onImageChange = { [weak self, weak page] crossfadeDuration in
            guard let self, let page, self.morphFollowsPage, page.index == self.currentIndex, let image = page.transitionImage else { return }
            // 複製が起点の画像からクロスフェードしている途中なら、続ける。消すと、起点の画像が1フレームで消える。
            if crossfadeDuration > 0 {
                self.morph.setImage(image, crossfadeDuration: crossfadeDuration)
            } else {
                self.morph.replaceImageKeepingFade(image)
            }
        }
        pages[index] = page
        return page
    }

    /// 表示できないページの「ブラウザで開く」。メニューの「ブラウザで開く」と同じく、開く場所の設定に従い、ビューアを閉じてから開く。
    private func openInBrowser(_ url: URL) {
        guard onOpenURL != nil else {
            UIApplication.shared.open(url)
            return
        }
        // アプリ内のSafariはhttpとhttps以外で落ちる。添付のURLにはdataなども来るので、それらは外で開く。
        urlToOpenAfterDismiss = (url, settings.linkBrowser.browser(for: url))
        close()
    }

    /// 自分のサーバーにない添付ファイルの読める先が分かったので、記録してから、その種類のページで開き直す。
    private func openUnfetched(_ attachment: MediaAttachment, at file: UnfetchedMediaFile) {
        unfetchedMemory.remember(file, for: attachment)
        var item = MediaViewerItem(attachment.replacingFile(with: file.head))
        item.readLimit = file.readLimit
        replaceUnfetchedPage(with: item)
    }

    /// 記録した読み先で読めなかったので、記録を消して問い合わせから開き直す。
    /// 問い合わせて読めた先で開いたページは`rememberedUnfetched`を持たないので、そこでも読めなければ失敗の表示のままにし、問い合わせをくり返さない。
    private func reaskUnfetched(_ attachment: MediaAttachment) {
        unfetchedMemory.forget(attachment)
        // 閉じ始めたら問い合わせを止めているので、ページは替えない。
        if case .closing = motion { return }
        replaceUnfetchedPage(with: MediaViewerItem(attachment))
    }

    private func replaceUnfetchedPage(with item: MediaViewerItem) {
        resolvedUnfetchedIDs.insert(item.id)
        // 左右へ切り替えている途中なら、作り直すページは切り替えを終えてから差し替えるので、そこで薄くする。
        if let page = pages[currentIndex], page.item.id == item.id {
            fadeOutSnapshot(of: page)
        }
        update(items: [item])
        // 開く動きやドラッグから戻す動きの途中なら、複製は作り直す前のページに合わせて画像を追わないままなので、作り直したページの画像を追わせる。
        // 追わないと、動き終えてページを出したところで画像が1フレームで切り替わる。
        guard !morph.isHidden, let page = pages[currentIndex] else { return }
        morphFollowsPage = page.drawsImage
        if morphFollowsPage, let image = page.transitionImage {
            morph.setImage(image, crossfadeDuration: timing.closeDuration)
        }
    }

    /// 作り直す前のページの表示を、ページを並べるビューの手前に残してフェードアウトさせる。どちらのページも同じフレームに同じblurhashを描くので、状態のカードや読み込み表示だけが入れ替わって見える。
    /// 作り直したページのビューには追加しない。並べる前に読み込ませると、開閉の複製がそのフレームを追って1フレーム跳ぶため。
    private func fadeOutSnapshot(of page: MediaPageController) {
        guard page.view.window != nil, let snapshot = page.view.snapshotView(afterScreenUpdates: false) else { return }
        snapshot.frame = page.view.convert(page.view.bounds, to: pageController.view)
        snapshot.isUserInteractionEnabled = false
        pageController.view.addSubview(snapshot)
        UIView.animateSpring(duration: Self.chromeFadeDuration, in: snapshot) {
            snapshot.alpha = 0
        } completion: {
            snapshot.removeFromSuperview()
        }
    }

    /// 中身を描くページの種類。
    private enum PageKind {
        case image, player, unsupported
    }

    private static func pageKind(of item: MediaViewerItem) -> PageKind {
        switch item.kind {
        case .image: .image
        // 投稿欄で選んだGIFは動画ではなく画像ファイルで、AVPlayerでは再生できないため、画像のページで開き、コマに分けて動かす（docs/image-loading.mdの「ビューアで動く画像」）。
        // GIFとして送る動画は動画のファイルなので、再生する。
        case .gifv where item.serverAttachment == nil && item.localFile?.kind != .video: .image
        case .video, .gifv, .audio: .player
        case .unknown: .unsupported
        }
    }

    private static func pageKind(of page: MediaPageController) -> PageKind {
        switch page {
        case is ImagePageController: .image
        case is PlayerPageController: .player
        default: .unsupported
        }
    }

    /// 共有や保存で渡すファイルのURL。画像は元のファイルを読み込み終えるまでnilにし、届く前に共有できないようにする。
    /// 動画、GIF、音声は選択してからダウンロードするため、URLがあれば返す。アプリで開けない種類のファイルと、URLのない添付ファイルではnil。
    private var currentFileURL: URL? {
        fileURL(at: currentIndex)
    }

    private func fileURL(at index: Int) -> URL? {
        guard let attachment = items[index].serverAttachment else { return nil }
        switch attachment.type {
        case .image: return (pages[index] as? ImagePageController)?.originalURL
        case .video, .gifv, .audio: return attachment.url ?? attachment.remoteUrl
        case .unknown: return nil
        }
    }

    /// いま見ている添付ファイルの、共有や保存のためにダウンロードするファイルのURL。ダウンロード中のチップを、いま見ているものとほかとに分けるために使う。
    var currentTransferURL: URL? {
        currentFileURL
    }

    /// アプリで開けない種類のファイルで、ファイルの代わりに共有するURL。
    private var currentUnsupportedURL: URL? {
        guard let attachment = currentItem.serverAttachment, case .unknown = attachment.type else { return nil }
        return attachment.url ?? attachment.remoteUrl
    }

    /// 共有シートに渡すもの。プレビューに、`index`の添付ファイルの描いている画像（動画は再生中のフレーム）かタイムラインのサムネイルを添える。
    /// ダウンロード中にページを切り替えられるため、表示中のページではなく、共有を選んだときのページから取る。
    private func shareSheetItem(for file: URL, at index: Int) -> Any {
        guard let preview = pages[index]?.transitionImage ?? imageSource(of: items[index].id)?.loadedThumbnail else { return file }
        return MediaShareSheetItem(file: file, preview: preview)
    }

    /// 表示中のページが画像なら、そのページ。
    var currentImagePage: ImagePageController? {
        pages[currentIndex] as? ImagePageController
    }

    /// 左右の切り替えで今見せているページ。
    var displayedPage: MediaPageController? {
        pageController.viewControllers?.first as? MediaPageController
    }

    /// メニューの項目。並びは設定のメディアメニューに従い、ループ再生と画像のテキスト選択は設定の並びの後ろに置く。決まりはdocs/menus.mdの「メディアのメニュー」にある。
    /// 画像の共有や保存は、元のファイルが届くまで選択できなくする。動画などは選択してからダウンロードする。
    /// 保存は写真に入る画像、動画、GIFだけ、翻訳は画像から文字を読み取れたときだけ、代替テキストは付いているときだけ出す。
    func menuElements() -> [UIMenuElement] {
        if let editing = draftEditing {
            return editingMenuElements(editing)
        }
        let attachment = currentItem.serverAttachment
        var tree = MediaMenuTree(kind: currentItem.kind, attachment: attachment)
        let canTransfer = currentFileURL != nil && transfers != nil
        tree.share = canTransfer || currentUnsupportedURL != nil
        tree.saveToPhotos = canTransfer
        let recognizedText = (pages[currentIndex] as? ImagePageController)?.recognizedText
        if let recognizedText, !recognizedText.isEmpty {
            tree.translateText = true
        }
        tree.showAltText = true
        tree.fileURL = attachment.flatMap { $0.url ?? $0.remoteUrl }
        tree.details = pages[currentIndex]?.fileDetails
        // リンクのコピーは、開く先がなくても出す。
        tree.opensURLs = onOpenURL != nil
        tree.linkBrowser = settings.linkBrowser
        let urlHandlers = URLMenuHandlers(
            linkBrowser: settings.linkBrowser,
            copy: { [weak self] url in
                UIPasteboard.general.url = url
                self?.showCopiedNotice(.linkCopied)
            },
            share: { [weak self] url in self?.presentShareSheet(url) },
            open: { [weak self] url, browser in
                self?.urlToOpenAfterDismiss = (url, browser)
                self?.close()
            },
            openSettings: { [weak self] page in self?.openMenuSettings(page) }
        )
        let renderer = MenuRenderer<MediaMenuCommand> { [weak self] command in
            switch command {
            case .share:
                self?.share()
            case .saveToPhotos:
                self?.saveToPhotos()
            case .translateText:
                guard let recognizedText else { return }
                self?.translation.present(recognizedText)
            case .showAltText:
                self?.showAltText()
            case .url(let command):
                urlHandlers.perform(command)
            case .copyValue(let value):
                UIPasteboard.general.string = value
                self?.showCopiedNotice(.textCopied)
            case .customize:
                urlHandlers.openSettings(.mediaMenu)
            case .open, .status:
                // ビューアでは、開く項目と投稿のメニューを出さない。
                break
            }
        }
        var elements = renderer.elements(tree.nodes(groups: settings.mediaMenuLayout.groups))
        if let loop = (pages[currentIndex] as? PlayerPageController)?.loopMenuAction() {
            elements.append(UIMenu(options: .displayInline, children: [loop]))
        }
        if let liveText = currentImagePage?.liveTextMenuAction() {
            elements.append(UIMenu(options: .displayInline, children: [liveText]))
        }
        return elements
    }

    /// コピーしたことを、このウィンドウのチップの列に数秒出す。
    private func showCopiedNotice(_ notice: Notice) {
        overlay?.showTransient({ _ in notice }, duration: timing.savedChipDuration, replacing: nil)
    }

    /// 代替テキストの全文をシートで出す。
    func showAltText() {
        guard let description = currentItem.description, !description.isEmpty else { return }
        present(AltTextViewController.sheet(text: description, settings: settings), as: .transient, animated: true)
    }

    // MARK: 投稿欄から開いたとき

    /// 開いている間に、投稿欄の添付の状態や代替テキストが変わったか、自分のサーバーにない添付ファイルの読める先が分かった。並びは変わらない前提で、同じIDのものだけ差し替える。
    /// 外された添付は、外した側がビューアを閉じるため、ここでは並びから除かない。
    func update(items newItems: [MediaViewerItem]) {
        let updated = Dictionary(newItems.map { ($0.id, $0) }) { first, _ in first }
        for index in items.indices {
            guard let item = updated[items[index].id] else { continue }
            let previousKind = items[index].kind
            items[index] = item
            guard let page = pages[index] else { continue }
            // 動画をGIFとして送るよう切り替えたら、音を消してループ再生にするため、同じ再生ページでも作り直す。
            if Self.pageKind(of: page) == Self.pageKind(of: item), previousKind == item.kind {
                page.update(item)
            } else {
                // 投稿欄で選んだメディアは、読み込むまで種類が分からず画像として開くため、動画と分かったらページを作り直す。
                pages[index] = nil
                if index == currentIndex {
                    pageController.setViewControllers([self.page(at: index)], direction: .forward, animated: false)
                }
            }
        }
        updateChrome()
    }

    /// メニューの「代替テキストを編集」と、投稿欄から渡された項目。
    private func editingMenuElements(_ editing: Editing) -> [UIMenuElement] {
        let edit = editing.canEditDescription() ? UIAction(title: MediaViewerTexts.editAltText, image: UIImage(systemName: "text.below.photo")) { [weak self] _ in
            self?.beginEditingDescription()
        } : nil
        let loop = (pages[currentIndex] as? PlayerPageController)?.loopMenuAction()
        let liveText = currentImagePage?.liveTextMenuAction()
        return [edit, loop, liveText].compactMap(\.self) + editing.menuElements(currentItem.id)
    }

    /// 代替テキストの入力欄をキーボードのすぐ上に出して書き始める。
    func beginEditingDescription() {
        guard let editing = draftEditing, editing.canEditDescription(), !isEditingDescription else { return }
        // 開いている途中や戻している途中なら、動きを終えてから書き始める。
        completeMotionImmediately()
        guard case .idle = motion else { return }
        SciaLog.logger(category: "media").info("begin editing description")
        isEditingDescription = true
        descriptionEditor.limit = editing.descriptionLimit
        descriptionEditor.text = currentItem.description ?? ""
        // 小さい文字の説明バーをフェードアウトさせて消し、大きい文字の入力欄を0からフェードインさせる。1フレームで入れ替えると、文字の大きさと位置が跳んで見える。
        transitionDescriptionEditor(shows: true)
        updateChrome(animatingCaption: true)
        view.layoutIfNeeded()
        descriptionEditor.beginEditing()
    }

    /// 代替テキストの入力欄を出し始めた回数。消す途中にまた出したら、前の動きの完了で隠さない。
    private var descriptionEditorGeneration = 0

    /// 入力欄を薄くして出し入れする。消すときは、薄くし終えてから隠す。消える途中にまた出すときは、見えている不透明度から戻す。
    private func transitionDescriptionEditor(shows: Bool) {
        descriptionEditorGeneration += 1
        let generation = descriptionEditorGeneration
        let duration = timing.descriptionEditorFadeDuration
        guard view.window != nil else {
            descriptionEditor.alpha = 1
            descriptionEditor.isHidden = !shows
            return
        }
        if shows {
            if descriptionEditor.isHidden {
                descriptionEditor.alpha = 0
                descriptionEditor.isHidden = false
            }
            descriptionEditor.isUserInteractionEnabled = true
            UIView.animateSpring(duration: duration, in: descriptionEditor) {
                self.descriptionEditor.alpha = 1
            }
            return
        }
        // フェードアウトしている間に触れても、書き始めないようにする。編集し直すときは説明バーを選択する。
        descriptionEditor.isUserInteractionEnabled = false
        UIView.animateSpring(duration: duration, in: descriptionEditor) {
            self.descriptionEditor.alpha = 0
        } completion: {
            guard generation == self.descriptionEditorGeneration else { return }
            self.descriptionEditor.isHidden = true
            self.descriptionEditor.alpha = 1
            self.descriptionEditor.isUserInteractionEnabled = true
        }
    }

    /// キーボードを下げて書き終える。書き終えた値は`descriptionEditingDidEnd`で受け取る。
    func endEditingDescription() {
        guard isEditingDescription else { return }
        if descriptionEditor.isEditing {
            descriptionEditor.endEditing()
        } else {
            // キーボードを出せていなければ書き終えたコールバックが来ないため、ここで書き終える。
            descriptionEditingDidEnd(descriptionEditor.text)
        }
    }

    /// 書き終えた値を投稿欄に渡し、投稿欄から届く前にビューアで先に見せる。
    private func descriptionEditingDidEnd(_ text: String) {
        guard isEditingDescription else { return }
        SciaLog.logger(category: "media").info("end editing description length=\(text.count, privacy: .public)")
        isEditingDescription = false
        transitionDescriptionEditor(shows: false)
        let id = currentItem.id
        items[currentIndex].description = text.isEmpty ? nil : text
        draftEditing?.commitDescription(id, text)
        updateChrome(animatingCaption: true)
        // キーボードのEscで閉じられるよう、ファーストレスポンダーに戻る。
        if case .idle = motion {
            becomeFirstResponder()
        }
    }

    /// 投稿欄から開いたとき、アップロードや代替テキストの送信の状態を、チップの列に差し出す。投稿欄から開いたときはダウンロードすることがないため、ダウンロード中のものとは重ならない。
    private func updateDraftStatus() {
        guard draftEditing != nil else { return }
        draftNotice = Notice.draftStatus(currentItem.draftStatus, progress: currentItem.draftProgress, reduction: currentItem.draftReduction) { [weak self] in
            guard let self, let editing = self.draftEditing else { return }
            editing.showFailure(self.currentItem.id, self)
        }
        overlay?.update()
    }

    /// 表示中の添付ファイルを写真に保存する。キャッシュになければダウンロードしてから保存する。ビューアを閉じても続け、完了したら閉じた先のタイムラインで通知する。
    func saveToPhotos() {
        guard let target = currentTransferTarget else { return }
        transfers?.start(.save, target, from: self)
    }

    /// 表示中の添付ファイルを、共有や保存のためにダウンロードするときの対象。
    private var currentTransferTarget: MediaTransfers.Target? {
        guard let url = currentFileURL else { return nil }
        return MediaTransfers.Target(url: url, kind: currentItem.kind, subject: subject)
    }

    /// 重ねているウィンドウのチップの列。出した直後でウィンドウに載る前は、出した画面のウィンドウから探す。
    private var overlay: NoticeOverlay? {
        noticeOverlay ?? presentingViewController?.noticeOverlay
    }

    /// このウィンドウのチップの列。テストで中身を確かめるのに使う。
    var noticeStack: NoticeStackView? {
        overlay?.column.stack
    }

    /// 写真に保存したことや、共有や保存の失敗を通知している文言。通知していなければnil。
    var statusChipText: String? {
        noticeStack?.transientNotice?.text
    }

    /// 保存やダウンロードを待つ間に、代替テキストや共有シートを開いていることがある。ビューアから出すと拒否されるため、最前面の画面から出す。
    private func presentOnTop(_ viewController: UIViewController) {
        presentOnFrontmost(viewController, as: .transient)
    }

    private func share() {
        if let target = currentTransferTarget, let transfers {
            transfers.start(.share, target, from: self)
        } else if let url = currentUnsupportedURL {
            presentShareSheet(url)
        }
    }

    /// 共有のために用意したファイルの共有シートを出す。ダウンロード中にページを切り替えられるため、`url`の添付ファイルのページからプレビューを取る。
    func presentShareSheet(for file: URL, of url: URL) {
        let index = items.indices.first { fileURL(at: $0) == url } ?? currentIndex
        presentShareSheet(shareSheetItem(for: file, at: index))
    }

    private func presentShareSheet(_ item: Any) {
        let activity = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        // 添付ファイルの画像を連絡先の写真にすることはまずないため、出さない。
        activity.excludedActivityTypes = [.assignToContact]
        activity.popoverPresentationController?.sourceItem = menuButton
        presentOnTop(activity)
    }

    /// ダウンロード中の進捗の文言。ダウンロードしていなければnil。
    var downloadProgressText: String? {
        transfers?.chipNotice(in: NoticeContext(viewer: NoticeContext.Viewer(currentURL: currentTransferURL)))?.text
    }
}

extension MediaViewerController: UIGestureRecognizerDelegate {
    /// 拡大していない画像を、下へ向けてドラッグし始めたときだけ閉じる操作にする。横は左右の切り替えに、上は何もしないまま残す。
    /// 開いている途中や、閉じずに戻している途中でも受け付け、その場からつかみ直せるようにする。
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dismissPan else { return true }
        if case .closing = motion { return false }
        let velocity = dismissPan.velocity(in: view)
        let isDownward = velocity.y > 0 && velocity.y > abs(velocity.x)
        if isEditingDescription {
            // 書いている間にスワイプしたら、閉じずにキーボードを下げて書き終える。もう一度スワイプすれば閉じる。
            if isDownward {
                endEditingDescription()
            }
            return false
        }
        return allowsInteractiveDismiss && isDownward
    }

    /// 代替テキストの入力欄の中のドラッグ（スクロールや、長押しからのカーソル移動）は、閉じる操作にせず入力欄に任せる。
    /// ボタンやシークバーの上から始めたドラッグも、閉じる操作にせず、そのコントロールに任せる。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === dismissPan, let touched = touch.view else { return true }
        return !touched.isDescendant(of: descriptionEditor) && !Self.isInsideControl(touched)
    }

    private static func isInsideControl(_ view: UIView) -> Bool {
        sequence(first: view, next: \.superview).contains { $0 is UIControl }
    }

    @objc fileprivate func handleDismissPan(_ recognizer: UIPanGestureRecognizer) {
        let height = view.bounds.height
        let translation = recognizer.translation(in: view)
        switch recognizer.state {
        case .began:
            beginDragging(at: recognizer.location(in: view))
        case .changed:
            updateDragging(translation: translation)
        case .ended:
            pageController.view.isUserInteractionEnabled = true
            let velocity = recognizer.velocity(in: view).y
            if dragToDismiss.shouldDismiss(translation: translation.y, velocity: velocity, height: height) {
                SciaLog.logger(category: "media").info("dismiss by drag translation=\(translation.y, privacy: .public) velocity=\(velocity, privacy: .public)")
                UserAction.closeViewer(.drag).record()
                beginClosing(releaseVelocity: recognizer.velocity(in: view))
            } else {
                settle()
            }
        case .cancelled, .failed:
            pageController.view.isUserInteractionEnabled = true
            settle()
        default:
            break
        }
    }

    /// 指で動かした分だけ、複製を動かして縮め、背景とボタン類を薄くする。
    func updateDragging(translation: CGPoint) {
        guard case .dragging(let start, let visibility, let chromeAlpha) = motion else { return }
        let height = view.bounds.height
        let scale = dragToDismiss.scale(translation: translation.y, height: height)
        // 開く途中でつかんだときの回転は、ドラッグの間は変えない。
        morph.setUnrotatedFrame(Self.scaled(start, by: scale, around: dismissPanAnchor).offsetBy(dx: translation.x, dy: translation.y))
        morphShadow.follow(morph, alpha: 1)
        applyBarLayering()
        let dragAlpha = dragToDismiss.backgroundAlpha(translation: translation.y, height: height)
        let backgroundAlpha = visibility * dragAlpha
        backdrop.alpha = backgroundAlpha
        // ボタンと説明は、背景が半分透けたところで消えきるようにする。この画面だけのチップは、ボタン類を隠していても残るものがあるため、隠したかによらず薄くする。
        // アプリ全体のチップは消さず、背景の不透明度に合わせて下の画面の位置へ近づける。
        // 開く途中や戻す途中でつかんだときは、つかんだときの不透明度から薄くする。背景の不透明度から決めると、半分ほど開いたところでつかんだ瞬間に、ボタン類が一度に消える。
        let fade = max(dragAlpha * 2 - 1, 0)
        for chrome in chromeViews {
            chrome.alpha = isChromeHidden ? 0 : chromeAlpha.buttons * fade
        }
        setNoticePresence(backgroundAlpha, screenAlpha: chromeAlpha.notices * fade)
    }

    /// `rect`を`anchor`を中心に`scale`倍する。触れた位置の下に、画像の同じ場所が来るようにするため。
    private static func scaled(_ rect: CGRect, by scale: CGFloat, around anchor: CGPoint) -> CGRect {
        CGRect(
            x: anchor.x + (rect.minX - anchor.x) * scale,
            y: anchor.y + (rect.minY - anchor.y) * scale,
            width: rect.width * scale,
            height: rect.height * scale
        )
    }
}

// MARK: - 複製の動き

extension MediaViewerController {
    /// 複製の動き。開く、指に追従する、元へ戻す、閉じるの順に移る。開く途中と戻す途中は、指が触れたら止めて追従に移る。
    fileprivate enum Motion {
        /// 複製を隠し、ページの画像を見せている。
        case idle
        case opening(SpringDriver)
        /// 指に追従している。`start`はつかんだときの複製の枠、`visibility`はそのときの開いている度合い、
        /// `chromeAlpha`はそのときのボタン類と、この画面だけのチップの不透明度。
        case dragging(start: CGRect, visibility: CGFloat, chromeAlpha: (buttons: CGFloat, notices: CGFloat))
        /// 閉じずに離したあと、ビューアの画像の枠へ戻している。
        case settling(UIViewPropertyAnimator)
        case closing

        var label: String {
            switch self {
            case .idle: "idle"
            case .opening: "opening"
            case .dragging: "dragging"
            case .settling: "settling"
            case .closing: "closing"
            }
        }
    }

    /// 開いている度合い。0で背景とボタンが透明、1で不透明。
    private func setVisibility(_ visibility: CGFloat) {
        backdrop.alpha = visibility
        for chrome in chromeViews {
            chrome.alpha = isChromeHidden ? 0 : visibility
        }
        setNoticePresence(visibility, screenAlpha: visibility)
    }

    /// チップの列に、開いている度合いを伝える。呼んだ側のアニメーションに任せて動かす。
    private func setNoticePresence(_ presence: CGFloat, screenAlpha: CGFloat) {
        noticePresence = presence
        noticeScreenAlpha = screenAlpha
        overlay?.update()
    }

    private var currentTile: (any MediaViewerSource)? {
        sourceTile(currentItem.id)
    }

    /// `id`の添付ファイルを描いている起点。起点が別の添付ファイルを描いていれば、その画像を使わないようnilにする。
    private func imageSource(of id: MediaAttachment.ID) -> (any MediaViewerSource)? {
        sourceTile(id).flatMap { $0.showsAttachment(id) ? $0 : nil }
    }

    /// 回転を戻したときの起点の枠。タイムラインで重ねた写真のように回した起点では、`rotation(in:)`の角度から回しながら動かす。
    private func tileFrame(of tile: any MediaViewerSource) -> CGRect {
        tile.unrotatedFrame(in: view)
    }

    static let allCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

    /// 複製を見せ、ページの画像とタイムラインのサムネイルを隠す。複製の画像は、ページが描いている画像か、まだ描いていなければサムネイルの画像。
    /// どちらもなければ（アプリで表示できないファイルなど）、ページのスナップショットを使う。
    /// 画像を描くページなら、最初に画像がなくても、届いた時点で複製を差し替える。
    /// - Parameter decorationAlpha: サムネイルに重ねた表示の不透明度。サムネイルの位置から始めるなら1、ビューアの画像の位置から始めるなら0。
    /// - Parameters:
    ///   - rotation: 複製を回す角度（ラジアン）。回した起点から始めるときに、その角度を渡す。
    ///   - border: 複製の縁に描く白いフチの幅。フチの付いた起点から始めるときに、そのフチの幅を渡す。`frame`はフチを含めた枠。
    /// - Parameter copiesPageOverlay: 開いたページの中の部品のスナップショットを残す。開き始めはページをまだ描いていないため、撮らない。
    private func showMorph(frame: CGRect, cornerRadius: CGFloat, tile: (any MediaViewerSource)?, decorationAlpha: CGFloat, rotation: CGFloat = 0, border: CGFloat = 0, copiesPageOverlay: Bool = false) {
        let page = pages[currentIndex]
        let tileImage = tile.flatMap { $0.showsAttachment(currentItem.id) ? $0.thumbnailImage : nil }
        morph.image = page?.transitionImage ?? tileImage ?? page.map(Self.snapshot)
        if let fading = page?.fadingTransitionImage, let image = morph.image {
            // ページがぼかしから元の画像へクロスフェードしている途中なら、複製も同じ不透明度から入れ替え続ける。元の画像だけを載せると、ぼかしが1フレームで消える。
            morph.image = fading.image
            morph.setImage(image, crossfadeDuration: fading.remaining, from: fading.alpha)
        }
        if decorationAlpha > 0, let tile, tile.viewerLook.drawsOwnImage, let tileImage, let image = morph.image, tileImage !== image {
            // 起点はビューアと違う画像を描いているので、起点の画像から始めて、開くあいだにビューアの画像へ入れ替える。
            morph.image = tileImage
            morph.setImage(image, crossfadeDuration: timing.openDuration)
        }
        // サムネイルの位置から始めるなら一覧のダイナミックレンジから、ビューアの画像の位置から始めるならビューアのダイナミックレンジから移す。
        morph.dynamicRangeUnderFadePortion = CGFloat(timing.dynamicRangeUnderFadePortion)
        if let tile {
            morph.blendDynamicRange(toward: tile, amount: decorationAlpha)
        } else {
            morph.blendDynamicRange(nil, amount: 0)
        }
        // 重ねた表示はフチの内側に置くので、先に枠とフチを決める。
        // 紙の色は、ビューア（常にダークモード）ではなく起点の写真のモードで決める。ライトテーマのタイムラインの白いフチから、グレーに替わって見えないようにする。
        morph.paperColor = PhotoPaper.color.resolvedColor(with: tile?.traitCollection ?? traitCollection)
        morph.paperBorder = border
        // 起点の近くから始めるときは、起点の見え方（中身を描かない、暗くする）から始める。
        let look = border > 0 ? tile?.viewerLook ?? .plain : .plain
        morph.contentOpacity = look.contentOpacity
        morph.dimming = look.dimming
        morph.place(unrotatedFrame: frame, rotation: rotation)
        // 影は、起点の近くから始めるときだけ起点と同じ不透明度から始める。ビューアの画像の位置から始めるときは描かず、閉じる動きが不透明度を上げていく。
        morphShadow.opacity = look.shadowOpacity
        attachDecoration(from: tile, alpha: decorationAlpha)
        morphFollowsPage = page?.drawsImage ?? false
        morph.layer.cornerRadius = cornerRadius
        morph.layer.cornerCurve = tile?.layer.cornerCurve ?? .continuous
        // リンクカードのサムネイルのように、外側の角だけを丸めたサムネイルもあるため、丸める角も合わせる。
        morph.layer.maskedCorners = tile?.layer.maskedCorners ?? Self.allCorners
        morph.alpha = 1
        morph.isHidden = false
        morphShadow.follow(morph, alpha: 1)
        attachPageOverlayCopies(from: copiesPageOverlay ? page : nil)
        setPageHidden(true)
        hide(tile)
    }

    private func attachPageOverlayCopies(from page: MediaPageController?) {
        pageOverlayCopies.forEach { $0.removeFromSuperview() }
        pageOverlayCopies = []
        for overlay in page?.transitionOverlays ?? [] where overlay.window != nil {
            guard let copy = overlay.snapshotView(afterScreenUpdates: false) else { continue }
            copy.frame = overlay.convert(overlay.bounds, to: view)
            copy.isUserInteractionEnabled = false
            view.insertSubview(copy, aboveSubview: pageOverlayCopies.last ?? morphOverlap?.view ?? morph)
            pageOverlayCopies.append(copy)
            UIView.animateSpring(duration: Self.chromeFadeDuration, in: copy) {
                copy.alpha = 0
            }
        }
    }

    /// サムネイルに重ねた表示の複製を、複製に載せ直す。サムネイルを隠す前にスナップショットを撮る必要がある。
    /// 切り抜く位置も、サムネイルの焦点に合わせ直す。
    /// 複製の大きさが変わっても角からの位置を保つよう、複製いっぱいに広げて自動で位置を合わせる。
    /// 起点が別の添付ファイルを描いていれば、その焦点、背景の色、重ねた表示は使わない。
    /// 起点の上に重なっているビューは、起点が何を描いていても同じ場所にあるので、重ねる。
    private func attachDecoration(from source: (any MediaViewerSource)?, alpha: CGFloat) {
        let tile = source.flatMap { $0.showsAttachment(currentItem.id) ? $0 : nil }
        morphDecoration?.removeFromSuperview()
        morph.focus = tile?.thumbnailFocus
        morphPlaceholderColor = tile?.placeholderColor
        morphDecoration = tile.map { tile in
            let decoration = tile.makeDecorationCopy()
            decoration.frame = morph.bounds.insetBy(dx: morph.paperBorder, dy: morph.paperBorder)
            decoration.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            morph.addSubview(decoration)
            return decoration
        }
        morphOverlap?.view.removeFromSuperview()
        morphOverlap = source.flatMap { source in view.window.flatMap { MediaSourceOverlap(source: source, in: $0) } }
        if let overlap = morphOverlap {
            overlap.move(to: view)
            view.insertSubview(overlap.view, aboveSubview: morph)
        }
        setDecorationAlpha(alpha)
    }

    /// サムネイルに重ねた表示と背景の不透明度。サムネイルの大きさで1、ビューアの画像の大きさで0。
    private func setDecorationAlpha(_ alpha: CGFloat) {
        morph.setDecorationAlpha(alpha, of: morphDecoration)
        morphOverlap?.view.alpha = alpha
        morph.backgroundColor = Self.placeholderColor(morphPlaceholderColor, alpha: alpha)
    }

    static func placeholderColor(_ color: UIColor?, alpha: CGFloat) -> UIColor? {
        color.map { $0.withAlphaComponent($0.cgColor.alpha * alpha) }
    }

    private func hideMorph() {
        morph.isHidden = true
        shadowSettling?.stop()
        shadowSettling = nil
        morphShadow.isHidden = true
        morphOverlap?.view.removeFromSuperview()
        morphOverlap = nil
        morphFollowsPage = false
        setPageHidden(false)
        pageOverlayCopies.forEach { $0.removeFromSuperview() }
        pageOverlayCopies = []
        for overlay in pages[currentIndex]?.transitionOverlays ?? [] {
            // 開き終えたときと、閉じずに戻し終えたときは、オーバーレイを透明な状態からフェードインさせる。
            overlay.alpha = 0
            UIView.animateSpring(duration: Self.chromeFadeDuration, in: overlay) {
                overlay.alpha = 1
            }
        }
    }

    /// ページを見えなくする。透明にすると触れても反応しなくなるため、空のマスクで隠し、複製を動かしている間も左右の切り替えやタップを受け付ける。
    private func setPageHidden(_ hidden: Bool) {
        pageController.view.layer.mask = hidden ? CALayer() : nil
    }

    /// 開いている途中や戻している途中なら、動きを終えて開ききった状態にする。左右の切り替えなど、ほかの操作を優先するため。
    /// 途中の見え方（小さい複製と透けた背景）は、画面のスナップショットに残して薄くし、開ききった見え方へ移す。
    /// 複製はページと一緒に動かせないため、複製を開ききった位置へ動かし続けることはしない。
    fileprivate func completeMotionImmediately() {
        switch motion {
        case .opening(let driver):
            driver.stop()
        case .settling(let animator):
            stopSettling(animator)
        case .idle, .dragging, .closing:
            return
        }
        // 開く途中は、複製の一部をタイムラインの中にも描いているため、ビューアではなくウィンドウごとスナップショットを撮る。
        // チップの列は、開ききった位置へ本物を動かすので、スナップショットに含めない。隠して再描画してからスナップショットを撮る。
        let interrupted = view.window.flatMap { window in
            let column = overlay.flatMap { $0.superview === window && !$0.isHidden ? $0 : nil }
            column?.isHidden = true
            defer { column?.isHidden = false }
            return window.snapshotView(afterScreenUpdates: column != nil).map { (window, $0) }
        }
        setVisibility(1)
        finishOpen()
        if let (window, copy) = interrupted {
            fadeOutInterruptedMotion(copy, in: window)
        }
    }

    /// 止めた動きの途中のスナップショットを、開ききった見え方の手前に重ねて薄くする。ウインドウに載せるので、薄くしている間に閉じても、閉じる動きの奥で薄くし続ける。
    private func fadeOutInterruptedMotion(_ copy: UIView, in window: UIWindow) {
        copy.frame = window.bounds
        // めくり始めた指や、続けてつかむ指を、スナップショットの奥のページに通す。
        copy.isUserInteractionEnabled = false
        // チップの列は手前に残す。
        if let overlay, overlay.superview === window {
            window.insertSubview(copy, belowSubview: overlay)
        } else {
            window.addSubview(copy)
        }
        interruptedMotionCopy = copy
        UIView.animateSpring(duration: timing.interruptedOpenFadeDuration, in: copy) {
            copy.alpha = 0
        } completion: { [weak self] in
            copy.removeFromSuperview()
            if self?.interruptedMotionCopy === copy {
                self?.interruptedMotionCopy = nil
            }
        }
    }

    /// ページが描いている枠を画像にする。
    private static func snapshot(of page: MediaPageController) -> UIImage {
        let frame = page.contentFrame
        return UIGraphicsImageRenderer(bounds: frame).image { _ in
            page.view.drawHierarchy(in: page.view.bounds, afterScreenUpdates: false)
        }
    }

    /// 隠すサムネイルを入れ替える。左右の切り替えで、隠していたものと別の添付ファイルに移っていることがあるため。
    private func hide(_ tile: (any MediaViewerSource)?) {
        guard tile !== hiddenTile?.source else { return }
        showHiddenTile()
        hiddenTile = tile.map(ViewerConcealment.init)
    }

    private func showHiddenTile() {
        hiddenTile?.release()
        hiddenTile = nil
    }

    /// 視差効果を減らす設定では、画像を動かさずに薄くして開閉する。
    private var movesImage: Bool {
        !UIAccessibility.isReduceMotionEnabled
    }

    private func makeAnimator(duration: TimeInterval, bounce: CGFloat) -> UIViewPropertyAnimator {
        UIViewPropertyAnimator(duration: duration, timingParameters: UISpringTimingParameters(duration: duration, bounce: bounce))
    }

    /// 複製をサムネイルの位置からビューアの画像の位置へ広げる。バーの奥と手前の描き分けを複製の位置と同じフレームで描くため、
    /// UIKitのアニメーションではなく、スプリングを毎フレーム進めて動かす。
    private func beginOpening() {
        view.layoutIfNeeded()
        let update: @MainActor (CGFloat) -> Void
        if movesImage, let tile = currentTile {
            // 白いフチの付いた起点（タイムラインで重ねた写真）からは、フチを含めた写真の枠とradiusから始める。
            // 縮めて置いた起点（タイムラインで傾けずに重ねた奥の写真）では、フチとradiusも同じ倍率で細くなっている。
            let paper = tile.viewerLook.paperBorder
            let tileScale = tile.scale(in: view)
            let startBorder = (paper?.width ?? 0) * tileScale
            let start = tileFrame(of: tile).insetBy(dx: -startBorder, dy: -startBorder)
            let startRadius = (paper?.cornerRadius ?? tile.layer.cornerRadius) * tileScale
            let startRotation = tile.rotation(in: view)
            showMorph(frame: start, cornerRadius: startRadius, tile: tile, decorationAlpha: 1, rotation: startRotation, border: startBorder)
            barLayering = makeBarLayering(tile: tile)
            let startAppearance = morph.contentOpacity
            let startDimming = morph.dimming
            let startShadow = morphShadow.opacity
            update = { [weak self] progress in
                guard let self else { return }
                // 起点の見え方から、フチを細くしきるのと同じ区間で、ビューアの画像の見え方へ移す。
                let paperProgress = min(min(max(progress, 0), 1) / CGFloat(max(self.timing.paperBorderPortion, 0.01)), 1)
                // 影も、フチを細くしきるのと同じ区間で薄くしてなくす。
                self.morphShadow.opacity = startShadow * Float(1 - paperProgress)
                // 広がるのに合わせて、一覧のダイナミックレンジからビューアのダイナミックレンジへ移す。バーの奥の複製は再レイアウトで作るので、その前に決める。
                self.morph.blendDynamicRange(self.morph.blendedDynamicRange, amount: 1 - min(max(progress, 0), 1))
                // 行き先は毎フレーム取得し直す。開く途中に元の大きさの分からない画像が届くと、ページの画像が等倍へ縮み始めるため。
                self.updateOpening(progress: progress, from: start, radius: startRadius, rotation: startRotation, border: startBorder, to: self.presentedContentFrame(in: self.view))
                self.morph.contentOpacity = startAppearance + (1 - startAppearance) * paperProgress
                self.morph.dimming = startDimming * (1 - paperProgress)
            }
        } else {
            update = { [weak self] progress in
                let clamped = min(max(progress, 0), 1)
                self?.pageController.view.alpha = clamped
                self?.setVisibility(clamped)
            }
        }
        // 開いた直後は、キーボードの入力を受ける準備や、Live Textを使えるかの初めての確認で、メインスレッドが数十ミリ秒止まることがある。
        // 止まった分を次のフレームでまとめて進めると、開き始めに複製が一度に大きく進んで見えるため、1フレームで進める時間に上限を付ける。
        // 止まった分だけ開き終わりが遅れるが、開く動きはほかの動きと時刻を合わせていない（受け渡しも進捗で決める）ため、遅れても崩れない。
        let driver = SpringDriver(
            spring: SpringCurve(duration: timing.openDuration, bounce: 0),
            source: frameSource,
            longestElapsed: FrameTicker.defaultLongestElapsed,
            update: update
        ) { [weak self] in
            self?.finishOpen()
        }
        motion = .opening(driver)
        driver.start()
    }

    /// - Parameters:
    ///   - startRotation: 起点の角度。ビューアの画像の位置へ向かうにつれて、まっすぐに戻す。
    ///   - startBorder: 起点の白いフチの幅。ビューアの画像の位置へ向かうにつれて細くしてなくす。
    private func updateOpening(progress: CGFloat, from start: CGRect, radius startRadius: CGFloat, rotation startRotation: CGFloat, border startBorder: CGFloat, to target: CGRect) {
        let clamped = min(max(progress, 0), 1)
        morph.place(
            unrotatedFrame: CGRect(
                x: start.minX + (target.minX - start.minX) * progress,
                y: start.minY + (target.minY - start.minY) * progress,
                width: start.width + (target.width - start.width) * progress,
                height: start.height + (target.height - start.height) * progress
            ),
            rotation: startRotation * (1 - progress)
        )
        morph.layer.cornerRadius = startRadius * (1 - clamped)
        // バーの奥に描き分ける切り抜きは影の位置で計算するので、描き分けより先に置く。
        morphShadow.follow(morph, alpha: 1)
        // 前半で細くしきる。広がった画像を細い線が囲んだまま残ると、開ききったところで一度に消えて見えるため。
        morph.paperBorder = startBorder * (1 - min(clamped / CGFloat(max(timing.paperBorderPortion, 0.01)), 1))
        // 重ねた表示はフチの内側に置く。細くなっていくフチに合わせ、画像と同じ枠にそろえる。
        morphDecoration?.frame = morph.bounds.insetBy(dx: morph.paperBorder, dy: morph.paperBorder)
        setDecorationAlpha(1 - clamped)
        setVisibility(clamped)
        if barLayering != nil {
            barSwap = MediaBarSwap.opening(progress: clamped, handoffEnd: timing.openHandoffEnd, overlapFadeStart: timing.openBarOverlapFadeStart)
            applyBarLayering()
        }
    }

    /// 複製をバーの手前と奥に描き分ける準備をする。バーの奥に描かない設定や、サムネイルを含むタイムラインの行が見つからなければnil。
    private func makeBarLayering(tile: any MediaViewerSource) -> MediaBarLayering? {
        guard timing.drawsUnderBars, let window = view.window else { return nil }
        let layering = MediaBarLayering(
            morph: morph,
            shadow: morphShadow,
            decoration: morphDecoration,
            backdrop: backdrop,
            underlay: makeUnderlay(decoratedLike: tile),
            window: window
        )
        layering.track(tile)
        guard layering.drawsUnderBars else {
            layering.tearDown()
            return nil
        }
        return layering
    }

    /// 複製の今の位置で、バーの手前と奥の描き分けを再描画する。描き分けていなければ何もしない。
    private func applyBarLayering() {
        guard let layering = barLayering, let window = view.window else { return }
        morph.alpha = 1 - barSwap.handoff
        layering.apply(clipRect: layering.visibleRect, overlapRect: window.bounds, swap: barSwap, visibility: 1)
    }

    /// 開く途中でつかんだら、指で動かす複製をすべてバーの手前へ短い時間で寄せる。閉じる操作の間は、複製をバーの手前に描くため。
    private func convergeBarLayeringToFront() {
        guard barLayering != nil else { return }
        let from = barSwap
        let driver = SpringDriver(spring: SpringCurve(duration: Self.barConvergenceDuration, bounce: 0), source: frameSource) { [weak self] progress in
            self?.barSwap = from.converging(toFront: progress)
            self?.applyBarLayering()
        } completion: { [weak self] in
            self?.endBarLayering()
        }
        barConvergence = driver
        driver.start()
    }

    /// 描き分けをやめ、複製をすべてバーの手前に見せる。
    private func endBarLayering() {
        barConvergence?.stop()
        barConvergence = nil
        guard let layering = barLayering else { return }
        layering.tearDown()
        barLayering = nil
        barSwap = .front
        morph.alpha = 1
    }

    /// 開く途中でつかんだあと、複製をバーの手前へ寄せ終えるまでの時間。
    private static let barConvergenceDuration: TimeInterval = 0.15

    /// 開ききったら、複製を隠してページの画像に戻す。隠していたサムネイルも、黒い背景で覆われているので戻す。
    private func finishOpen() {
        endBarLayering()
        hideMorph()
        showHiddenTile()
        pageController.view.alpha = 1
        motion = .idle
        pages[currentIndex]?.interactionDidEnd()
    }

    /// 開いている途中や戻している途中なら、その場で止めてつかむ。開ききっていれば、ビューアの画像の位置に複製を出してつかむ。
    func beginDragging(at location: CGPoint) {
        switch motion {
        case .opening(let driver):
            // 止めた時点の表示のまま残す。
            driver.stop()
            grabMovingMorph()
            convergeBarLayeringToFront()
        case .settling(let animator):
            stopSettling(animator)
            grabMovingMorph()
        case .idle:
            showMorph(frame: presentedContentFrame(in: view), cornerRadius: 0, tile: currentTile, decorationAlpha: 0, copiesPageOverlay: true)
        case .dragging, .closing:
            return
        }
        dismissPanAnchor = location
        pageController.view.isUserInteractionEnabled = false
        motion = .dragging(start: morph.unrotatedFrame, visibility: backdrop.alpha, chromeAlpha: (menuButton.alpha, noticeScreenAlpha))
    }

    /// 開いている途中や戻している途中に止めた複製をつかむ。
    private func grabMovingMorph() {
        if morph.isHidden {
            // 薄くして開いていた途中なら、ここから複製を出す。
            showMorph(frame: presentedContentFrame(in: view), cornerRadius: 0, tile: currentTile, decorationAlpha: 0)
        } else {
            hide(currentTile)
        }
    }

    /// 戻す動きを、見えている位置で止める。フチの太さはレイヤーのアニメーションで動かしているため、見えている太さで止め、そこから続けられるようにする。
    /// 影も、見えている不透明度で止める。
    private func stopSettling(_ animator: UIViewPropertyAnimator) {
        shadowSettling?.stop()
        shadowSettling = nil
        // 明るさの入れ替えは不透明度のアニメーションで戻しているので、止める前に見えている値を読み、閉じる動きへ引き継ぐ。
        let presentedBlend = morph.presentedDynamicRangeBlend
        animator.stopAnimation(true)
        morph.blendDynamicRange(morph.blendedDynamicRange, amount: presentedBlend)
        let presentedBorder = morph.layer.presentation()?.borderWidth ?? morph.paperBorder
        morph.layer.removeAnimation(forKey: "paperBorder")
        morph.paperBorder = presentedBorder
    }

    /// 戻す複製に影を付けたまま、不透明度を0へ動かす。
    private func settleShadow(duration: TimeInterval) {
        shadowSettling?.stop()
        shadowSettling = nil
        let start = morphShadow.opacity
        guard start > 0 else { return }
        let driver = SpringDriver(spring: SpringCurve(duration: duration, bounce: 0), source: frameSource) { [weak self] progress in
            guard let self else { return }
            self.morphShadow.opacity = start * Float(1 - min(max(progress, 0), 1))
            self.morphShadow.followPresentation(of: self.morph, alpha: 1)
        } completion: { [weak self] in
            self?.morphShadow.opacity = 0
            self?.shadowSettling = nil
        }
        shadowSettling = driver
        driver.start()
    }

    /// 閉じずに離したら、複製をビューアの画像の枠へ戻し、開ききった状態にする。
    private func settle() {
        guard case .dragging = motion else { return }
        // つかんでから複製を手前へ寄せ終える前に離していたら、残りを寄せずに手前に見せる。寄せる時間（0.15秒）より短い操作に限られるため受け入れる。
        // 戻す動きはUIKitのアニメーションで描くため、描き分けのマスクを複製の位置に合わせ続けられない。
        endBarLayering()
        let animator = makeAnimator(duration: dragToDismiss.restoreDuration, bounce: 0)
        let target = contentFrame(in: view)
        // 開く途中でつかんでフチが残っていたら、細くしてなくす。縁取りの太さはUIKitのアニメーションでは動かないため、レイヤーのアニメーションで動かす。
        // 開く途中でつかんで影が残っていたら、戻る複製に付けたまま薄くしてなくす。影の不透明度と形はUIKitのアニメーションでは動かないため、
        // 同じ長さのスプリングを毎フレーム進め、複製のいま見えている位置に合わせる。
        settleShadow(duration: dragToDismiss.restoreDuration)
        if morph.paperBorder > 0 {
            let fade = CABasicAnimation(keyPath: "borderWidth")
            fade.fromValue = morph.paperBorder
            fade.toValue = 0
            fade.duration = dragToDismiss.restoreDuration
            morph.layer.add(fade, forKey: "paperBorder")
            morph.paperBorder = 0
        }
        animator.addAnimations {
            // 開く途中でつかんで回っていたら、まっすぐに戻す。見え方もビューアの画像に戻す。
            self.morph.place(unrotatedFrame: target, rotation: 0)
            self.morph.contentOpacity = 1
            self.morph.dimming = 0
            self.morph.blendDynamicRange(self.morph.blendedDynamicRange, amount: 0)
            self.morph.layoutIfNeeded()
            self.morph.layer.cornerRadius = 0
            self.setDecorationAlpha(0)
            self.setVisibility(1)
        }
        animator.addCompletion { [weak self] position in
            guard position == .end else { return }
            // 背景で覆い直してから、サムネイルを戻す。途中で戻すと、薄い背景越しにサムネイルが現れる。
            self?.finishOpen()
        }
        motion = .settling(animator)
        animator.startAnimation()
    }

    /// 閉じると決めたら、すぐにビューアを閉じ、複製と背景とボタンの複製を、操作を素通しする最前面のレイヤーへ移してサムネイルへ縮める。
    /// ビューアを残したまま動かすと、残った画面が触れたものを吸い、閉じた直後に別の画像をタップしても開けない。
    /// サムネイルが見つからなければ、その場で薄くする。
    /// - Parameter releaseVelocity: 下へスワイプして閉じたときの、指を離したときの速さ。スワイプして閉じるときだけ、この速さを引き継いでバウンスさせる。
    private func beginClosing(releaseVelocity: CGPoint? = nil) {
        if isEditingDescription {
            endEditingDescription()
        }
        switch motion {
        case .closing:
            return
        case .opening(let driver):
            driver.stop()
        case .settling(let animator):
            stopSettling(animator)
        case .idle, .dragging:
            break
        }
        // 開く途中から閉じるときは、バーと重なる部分をそのときの不透明度から奥へ入れ替える。
        // タイムラインのバーに隠れない範囲での受け渡しは、閉じる動きでは手前から始めるため、開き始めのごく短い間に閉じると、新着ボタンなどに重なる部分が手前に切り替わる。
        // Escやメニューから閉じたときに限られ、下へスワイプして閉じるときはつかんだ時点で手前へ寄せ始めているため受け入れる。
        let startOverlapOpacity = barLayering == nil ? 1 : barSwap.overlapOpacity
        endBarLayering()
        motion = .closing
        for case let page as UnsupportedPageController in pages.values {
            page.stopResolving()
        }
        let tile = currentTile
        let resolvedWhileOpen = resolvedUnfetchedIDs.contains(currentItem.id)
        if morph.isHidden {
            showMorph(frame: presentedContentFrame(in: view), cornerRadius: 0, tile: tile, decorationAlpha: 0, copiesPageOverlay: true)
        } else {
            // 左右の切り替えで戻り先が変わっていたら、重ねた表示をその戻り先のものに載せ直す。
            // 開いている間に読めた先が分かった添付ファイルは、タイルがファイルのアイコンからその種類の表示で再描画しているので、載せ直す。
            if tile !== hiddenTile?.source || resolvedWhileOpen {
                attachDecoration(from: tile, alpha: morphDecoration?.alpha ?? 0)
            }
            hide(tile)
        }
        if let tile, resolvedWhileOpen || tile.viewerLook.drawsOwnImage, tile.showsAttachment(currentItem.id) {
            // タイルはサムネイルを読み終えていなければぼかしを、ビューアと違う画像を描くなら（色を抜いたアバターなど）その画像を描いている。
            // 戻るあいだに複製もタイルの画像へクロスフェードし、着地で1フレームで替わらないようにする。
            // 開く途中にタイルの画像から入れ替えていたなら、いま見えている割合から戻す。不透明なまま重ねると、ビューアの画像が1フレームで覆う。
            let visible = morph.fadingImage.flatMap { $0.image === tile.thumbnailImage ? 1 - $0.alpha : nil } ?? 1
            morph.setImage(tile.thumbnailImage, crossfadeDuration: timing.closeDuration, from: visible)
        }
        guard let window = view.window else {
            dismiss(animated: false)
            onCloseFinish?()
            return
        }
        let overlay = UIView(frame: window.bounds)
        overlay.isUserInteractionEnabled = false
        // 複製の画像はダイナミックレンジのtraitに従うため、ウィンドウへ移しても、ビューアのダイナミックレンジのまま閉じ始める。
        overlay.traitOverrides.mediaDynamicRange = traitCollection.mediaDynamicRange
        backdrop.frame = overlay.bounds
        overlay.addSubview(backdrop)
        let chromeSnapshots = chromeViews.compactMap { chrome -> UIView? in
            guard !chrome.isHidden, chrome.alpha > 0, let snapshot = chrome.snapshotView(afterScreenUpdates: false) else { return nil }
            snapshot.frame = chrome.convert(chrome.bounds, to: window)
            snapshot.alpha = chrome.alpha
            overlay.addSubview(snapshot)
            return snapshot
        }
        morph.setUnrotatedFrame(view.convert(morph.unrotatedFrame, to: window))
        overlay.addSubview(morph)
        morphShadow.follow(morph, alpha: 1)
        morphOverlap?.move(to: overlay)
        for copy in pageOverlayCopies {
            // フェードアウトしている途中のオーバーレイの複製も、閉じる動きを描くレイヤーへ移し、見えている不透明度からフェードアウトし続ける。
            let alpha = CGFloat(copy.layer.presentation()?.opacity ?? Float(copy.alpha))
            copy.layer.removeAllAnimations()
            copy.frame = view.convert(copy.frame, to: window)
            copy.alpha = alpha
            overlay.addSubview(copy)
            UIView.animateSpring(duration: Self.chromeFadeDuration * alpha, in: copy) {
                copy.alpha = 0
            } completion: {
                copy.removeFromSuperview()
            }
        }
        pageOverlayCopies = []
        window.addSubview(overlay)
        // チップの列は、閉じる動きを描く層の手前に残す。閉じ終えたら、ルートの画面のすぐ上に戻す。
        let noticeOverlay = self.overlay
        noticeOverlay?.bringToFront()
        let moves = movesImage && tile != nil
        // 複製をサムネイルへ戻すときは、戻り終えてから見せるため、ビューアを閉じたときには戻さない。
        // 複製を動かさないときは、閉じる前に見せる。閉じると画面が再描画されるため、閉じてから見せると、その間サムネイルが消えて見える。
        if !moves {
            showHiddenTile()
        }
        let closingTile = hiddenTile
        hiddenTile = nil
        dismiss(animated: false)

        let attachmentID = currentItem.id
        let sourceTile = sourceTile
        // スワイプした速さで縮み始めるよう、サムネイルへ向かう向きの速さを引き継ぐ。止まった状態から縮み始めると、離した瞬間に一度止まって見える。
        let initialVelocity: Double = if moves, let releaseVelocity, let target = sourceTile(attachmentID).map({ $0.unrotatedFrame(in: window) }) {
            SpringCurve.initialVelocity(
                releaseVelocity: (releaseVelocity.x, releaseVelocity.y),
                from: (morph.center.x, morph.center.y),
                to: (target.midX, target.midY),
                duration: timing.closeDuration
            )
        } else {
            0
        }
        let flight = MediaClosingFlight(
            parts: MediaClosingFlight.Parts(
                overlay: overlay,
                morph: morph,
                shadow: morphShadow,
                decoration: morphDecoration,
                overlap: morphOverlap,
                placeholderColor: morphPlaceholderColor,
                backdrop: backdrop,
                fadingViews: [backdrop] + chromeSnapshots,
                layering: MediaBarLayering(
                    morph: morph,
                    shadow: morphShadow,
                    decoration: morphDecoration,
                    backdrop: backdrop,
                    underlay: moves && timing.drawsUnderBars ? makeUnderlay(decoratedLike: tile) : nil,
                    window: window
                )
            ),
            window: window,
            spring: SpringCurve(duration: timing.closeDuration, bounce: releaseVelocity == nil ? 0 : timing.dragCloseBounce, initialVelocity: initialVelocity),
            handoffStart: CGFloat(timing.handoffStart),
            barOverlapFadeEnd: CGFloat(timing.barOverlapFadeEnd),
            startOverlapOpacity: startOverlapOpacity,
            // 戻り先が最初から見つからなければ、その場で薄くする。
            movesImage: moves,
            paperBorderPortion: CGFloat(timing.paperBorderPortion),
            concealedTile: closingTile,
            source: frameSource,
            findTile: { sourceTile(attachmentID) }
        )
        let onCloseFinish = onCloseFinish
        flight.onFinish = { [weak noticeOverlay] in
            noticeOverlay?.returnBelowPresentations()
            onCloseFinish?()
        }
        flight.start()
    }

    /// バーの奥に描く複製。複製と同じ画像と切り抜き方で、サムネイルに重ねた表示も載せる。
    private func makeUnderlay(decoratedLike tile: (any MediaViewerSource)?) -> MediaBarLayering.Underlay {
        let image = FocusCroppedImageView()
        // タイムラインの中に置くので、そのままでは一覧のダイナミックレンジで描く。最前面の複製と同じダイナミックレンジにそろえる。
        image.traitOverrides.mediaDynamicRange = traitCollection.mediaDynamicRange
        image.showImage(of: morph)
        image.focus = morph.focus
        image.layer.cornerCurve = morph.layer.cornerCurve
        image.layer.maskedCorners = morph.layer.maskedCorners
        image.isUserInteractionEnabled = false
        // 起点がほかの添付ファイルを描いているときは、その重ねた表示を使わない。最前面の複製と同じ決まり。
        let decoration = tile.flatMap { $0.showsAttachment(currentItem.id) ? $0.makeDecorationCopy() : nil }
        if let decoration {
            decoration.frame = image.bounds
            decoration.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            image.addSubview(decoration)
        }
        return MediaBarLayering.Underlay(image: image, decoration: decoration)
    }
}

extension MediaViewerController: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let index = (viewController as? MediaPageController)?.index, index > 0 else { return nil }
        return page(at: index - 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let index = (viewController as? MediaPageController)?.index, index < items.count - 1 else { return nil }
        return page(at: index + 1)
    }

    /// 開いている途中に左右へ切り替え始めたら、開く動きを終えて切り替えを優先する。
    /// 代替テキストを書いている途中なら、切り替え始めた時点の内容で、切り替える前の添付の代替テキストを確定する。
    func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
        completeMotionImmediately()
        endEditingDescription()
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let page = pageViewController.viewControllers?.first as? MediaPageController else { return }
        currentIndex = page.index
        // 切り替えの途中で種類が分かって作り直したページは、切り替えを終えてから差し替える。途中では古いページを見せている。
        // このメソッドの中で差し替えると、ページを並べるスクロールビューが位置を戻す前に置くため、新しいページが1ページ分ずれて置かれ、隣のページが見えたままになる。次の順番に回す。
        if pages[page.index] !== page {
            DispatchQueue.main.async { [weak self] in
                guard let self, pageViewController.viewControllers?.first === page, pages[page.index] !== page else { return }
                if resolvedUnfetchedIDs.contains(page.item.id) {
                    fadeOutSnapshot(of: page)
                }
                pageController.setViewControllers([self.page(at: page.index)], direction: .forward, animated: false)
            }
        }
        updateChrome(animatingCaption: true)
    }
}

extension MediaViewerController {
    /// タイムラインのサムネイルからビューアを開く。`sourceTile`は、添付ファイルのサムネイルを返す。
    /// 閉じる前にタイムラインのセルが再利用されるなどして見つからなければnilを返し、画像を動かさずに薄くして閉じる。
    static func present(
        attachments: [MediaAttachment],
        startIndex: Int,
        store: MediaImageStore<UIImage>,
        dragToDismiss: DragToDismiss,
        timing: Timing,
        from presenter: UIViewController,
        transfers: MediaTransferCenter? = nil,
        subject: OperationStatus.Subject? = nil,
        sourceTile: @escaping @MainActor (MediaAttachment.ID) -> (any MediaViewerSource)?,
        onDismiss: @escaping @MainActor () -> Void,
        openURL: (@MainActor (URL, LinkBrowser) -> Void)? = nil,
        originServer: String? = nil,
        frameSource: any FrameSource = DisplayLinkFrameSource.shared
    ) {
        let viewer = MediaViewerController(
            attachments: attachments,
            startIndex: startIndex,
            store: store,
            dragToDismiss: dragToDismiss,
            timing: timing,
            transfers: transfers,
            subject: subject,
            settings: presenter.traitCollection.appSettings,
            sourceTile: sourceTile
        )
        viewer.onDismiss = onDismiss
        viewer.onOpenURL = openURL
        viewer.unfetchedOriginServer = originServer
        viewer.frameSource = frameSource
        // 開く動きはビューアの中で描く。
        presenter.present(viewer, as: .transient, animated: false)
    }
}

/// ビューアの1ページ。
class MediaPageController: UIViewController {
    private(set) var item: MediaViewerItem
    var index = 0
    var onSingleTap: (() -> Void)?
    /// 描いている画像が変わった。開閉の複製を、元の画像が届いた時点で差し替えるために使う。
    /// 渡す値は、前の画像をクロスフェードで入れ替えた時間。0ならアニメーションなしで差し替えた。
    var onImageChange: ((_ crossfadeDuration: TimeInterval) -> Void)?
    /// 長押しで出すメニューの項目。右上のメニューボタンと同じものを返す。
    var menuElements: (() -> [UIMenuElement])?
    /// ファイルの中身から読んだ、メディアの情報に出す詳しい値。読み終えるまでと、読めなかったときはnil。
    var fileDetails: MediaFileDetails?
    /// 表示できないときに、URLをブラウザで開く。
    var onOpenInBrowser: ((URL) -> Void)?
    /// 中身を読み込めなかった。読み込めなかったことの表示を出したあとに呼ぶ。
    var onLoadFailure: (() -> Void)?

    /// 表示できないときの「ブラウザで開く」の操作。ブラウザで開けるURLがなければnil。
    func browserFallbackAction() -> (() -> Void)? {
        guard let url = item.serverAttachment?.browserFallbackURL else { return nil }
        return { [weak self] in self?.onOpenInBrowser?(url) }
    }

    init(item: MediaViewerItem) {
        self.item = item
        super.init(nibName: nil, bundle: nil)
    }

    /// 開いている間に中身が変わった。ローカルファイルを読み込み終えたときや、代替テキストを編集したとき。
    func update(_ item: MediaViewerItem) {
        self.item = item
        if isViewLoaded {
            itemDidChange()
        }
    }

    /// `item`が変わったあとに呼ぶ。
    func itemDidChange() {}

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var allowsInteractiveDismiss: Bool { true }

    /// 添付ファイルを描画しているフレーム。`view`の座標。
    var contentFrame: CGRect { view.bounds }

    /// 添付ファイルを描画しているフレームの、いま見えている位置。`view`の座標。動かしていなければ`contentFrame`と同じ。
    var presentedContentFrame: CGRect { contentFrame }

    /// 開閉で動かす、描いている画像。
    var transitionImage: UIImage? { nil }

    /// 画像を描くページ。開閉の複製を、このページの画像の更新に合わせて差し替える。
    var drawsImage: Bool { false }

    /// 前の画像からクロスフェードで入れ替えている途中なら、前の画像と、いま見えている不透明度と、入れ替え終えるまでの時間。
    var fadingTransitionImage: (image: UIImage, alpha: CGFloat, remaining: TimeInterval)? { nil }

    /// ページの中に出しているオーバーレイUI。下に重なっているものから順に並べる。開閉と閉じる操作のあいだ、ビューアがボタン類と一緒にフェードさせる。
    var transitionOverlays: [UIView] { [] }

    /// 違和感レポートに残す、ページの状態。
    func stateDump() -> String { "" }

    /// ボタンと説明を隠して画像だけにしたとき、ページの中に出しているボタンも合わせて隠す。
    func setChromeHidden(_ hidden: Bool, animated: Bool) {}

    /// 開き終えたか、閉じる操作で動かしたあと閉じずに戻し終えたか、右上のメニューを閉じた。
    /// その間、ビューアはボタンを隠す要求を受け付けないため、ここで再要求する。
    func interactionDidEnd() {}

    /// 画面の下で、ビューアの説明に隠れている高さ。ページの中のボタンをこれより上に出す。
    var bottomCoveredHeight: CGFloat = 0

    /// 画面に収めるときに避ける、画面を覆う領域。ページの枠の座標。
    var reservedRegions: [CGRect] = [] {
        didSet {
            if reservedRegions != oldValue, isViewLoaded {
                view.setNeedsLayout()
            }
        }
    }

    /// ビューアで代替テキストを書いている。
    var isEditingDescription = false

    /// 長押ししたときに、メニューを指の位置に出すための、見えない小さな目印。
    private let menuAnchor = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))

    /// `target`の長押しで、`menuElements`のメニューを指の位置に出す。
    func addLongPressMenu(to target: UIView) {
        target.addInteraction(UIContextMenuInteraction(delegate: self))
        menuAnchor.isUserInteractionEnabled = false
        view.addSubview(menuAnchor)
    }

    /// 長押しした位置でメニューを出すか。`location`は`source`の座標。ほかの操作に長押しを譲る場所ではfalseを返す。
    func offersMenu(at location: CGPoint, in source: UIView) -> Bool { true }
}

extension MediaPageController: UIContextMenuInteractionDelegate {
    /// メニューボタンと同じメニューを出す。出すものがなければ出さない。
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let source = interaction.view, offersMenu(at: location, in: source),
              let elements = menuElements?(), !elements.isEmpty
        else { return nil }
        menuAnchor.center = source.convert(location, to: view)
        return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(children: elements) })
    }

    /// 全画面の画像が持ち上がって見えないよう、指の位置の見えない目印をプレビューにして、メニューだけを指の位置に出す。
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        anchorPreview()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        anchorPreview()
    }

    private func anchorPreview() -> UITargetedPreview {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: menuAnchor, parameters: parameters)
    }
}

/// 画像のページ。タイムラインのサムネイルをすぐに出し、元の大きさの画像が届いたら差し替える。
final class ImagePageController: MediaPageController {
    private let store: MediaImageStore<UIImage>
    private let zoomView = ZoomingImageView()

    override var reservedRegions: [CGRect] {
        didSet { zoomView.reservedRegions = reservedRegions }
    }
    /// 読み込み中と、読み込めなかったことの表示。
    private let statusView = MediaStatusView()
    /// 閉じ始めに、ビューアが読み込み中や失敗の表示を薄くして消せるよう渡す。
    override var transitionOverlays: [UIView] { statusView.state == .hidden ? [] : [statusView] }
    private var loadTask: Task<Void, Never>?
    /// 前に開いたときの元のファイルがキャッシュに残っているかを確かめる。
    private var originalCheckTask: Task<Void, Never>?
    /// 画像の中の文字を選べるようにする（Live Text）。元の画像が届いてから解析する。
    /// data detectorsは使わない。投稿者のメディアに、ユーザーが意図していない下線を描画してしまうため。選んだ文字がURLなら、選択のメニューから開ける。
    private let liveText = ImageAnalysisInteraction()
    private var analysisTask: Task<Void, Never>?
    /// 元の画像の解析を終えた。文字が見つからなかったときや、解析に失敗したときも含む。対応していない端末では変わらない。
    private(set) var hasFinishedAnalysis = false
    /// 元のファイルをキャッシュに置き終えていれば、そのURL。共有や保存はこのURLでキャッシュからコピーを取る。
    private(set) var originalURL: URL? {
        didSet {
            if originalURL != oldValue { readFileDetails() }
        }
    }
    private var detailsTask: Task<Void, Never>?
    /// タイムラインで読み込んだサムネイル。
    private let preview: UIImage?
    /// 出している画像の取得元。違和感レポートに残す。
    private enum ImageSource: String {
        case none
        case thumbnail
        case blurhash
        case localThumbnail = "local thumbnail"
        case local
        case full
    }
    private var imageSource = ImageSource.none

    /// 元の画像を読み始めた。ローカルメディアでは、ファイルを読み込み終えるまで読み始められない。
    private var hasStartedLoading = false
    /// 読み始めたローカルファイル。投稿欄でリサイズして作り直したら替わる。
    private var loadedLocalURL: URL?
    /// 送るファイルを作り終えるまで出している、投稿欄で切り抜いたサムネイル。
    private var shownLocalThumbnail: UIImage?

    /// 出している画像の元のファイル。アニメーション画像（GIF、APNG）なら、ここからフレームに分解して動かす。読み終えるまでnil。
    private var animationFile: URL?
    /// `animationFile`をフレームに分解している。
    private var animationTask: Task<Void, Never>?
    /// アニメーション中、Live Textの解析を外している。アニメーション画像では、解析した最初のフレームの文字の位置が、ほかのフレームと合わないため。
    /// 動かさなくなったら、解析し直す。
    private var removedAnalysisForAnimation = false
    private var playbackObservers: [any NSObjectProtocol] = []
    /// 開いているページとして見えている。`viewDidAppear`から`viewDidDisappear`まで。
    /// 隣のページはめくった後も`UIPageViewController`のスクロールの中に残り、windowを持ったままなので、windowでは決めない。
    private var isShown = false

    /// - Parameter preview: タイムラインで読み込んだサムネイル。元の画像が届くまでの下地にする。
    init(item: MediaViewerItem, store: MediaImageStore<UIImage>, preview: UIImage?) {
        self.store = store
        self.preview = preview
        super.init(item: item)
    }

    isolated deinit {
        loadTask?.cancel()
        originalCheckTask?.cancel()
        analysisTask?.cancel()
        animationTask?.cancel()
        playbackObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// ダブルタップして拡大するときと、戻すときの時間。
    var doubleTapZoomDuration: TimeInterval {
        get { zoomView.doubleTapZoomDuration }
        set { zoomView.doubleTapZoomDuration = newValue }
    }

    /// 元の大きさの分からない画像が届いたときに、画面に収めた大きさから等倍へ縮める時間。
    var naturalSizeDuration: TimeInterval = 0.3
    /// blurhashのぼかしを出していたところへ元の画像が届いたときに、薄くして入れ替える時間。
    var placeholderFadeDuration: TimeInterval = 0.15

    override var allowsInteractiveDismiss: Bool { !zoomView.isZoomedIn }

    /// 画像から読み取った文字の全文。解析し終えるまでと、文字のない画像ではnil。
    var recognizedText: String? {
        guard let transcript = liveText.analysis?.transcript, !transcript.isEmpty else { return nil }
        return transcript
    }

    /// 読み取った文字やコードをハイライトして、どこにあるかを見せる状態を切り替える。読み取れるものがなければnil。
    /// Live Textのボタンは画像に重なって見る邪魔になるため出さず、この項目で代える。ハイライトしなくても、文字やコードは長押しで選べる。
    func liveTextMenuAction() -> UIAction? {
        guard liveText.analysis?.hasResults(for: [.text, .machineReadableCode]) == true else { return nil }
        return UIAction(title: MediaViewerTexts.selectTextInImage, image: UIImage(systemName: "text.viewfinder"), state: liveText.selectableItemsHighlighted ? .on : .off) { [weak self] _ in
            guard let self else { return }
            self.liveText.selectableItemsHighlighted.toggle()
        }
    }

    /// 長押しした位置に文字やリンクがあれば、メニューを出さずにLive Textの選択に任せる。
    override func offersMenu(at location: CGPoint, in source: UIView) -> Bool {
        guard let imageView = liveText.view else { return true }
        let point = source.convert(location, to: imageView)
        return !liveText.hasInteractiveItem(at: point) && !liveText.hasText(at: point)
    }

    override var contentFrame: CGRect {
        zoomView.imageFrame.map { zoomView.convert($0, to: view) } ?? view.bounds
    }

    /// 等倍へ縮めている途中は、縮んでいく途中の枠を返す。開く途中や閉じ始めの複製を、縮んでいく画像に合わせるため。
    override var presentedContentFrame: CGRect {
        zoomView.presentedImageFrame.map { zoomView.convert($0, to: view) } ?? view.bounds
    }

    /// 動いている画像では、いま出しているコマ。開閉の複製が、見えているコマから動き始めるため。
    override var transitionImage: UIImage? { zoomView.displayedImage }

    override var drawsImage: Bool { true }

    override var fadingTransitionImage: (image: UIImage, alpha: CGFloat, remaining: TimeInterval)? {
        zoomView.fadingImage
    }

    override func stateDump() -> String {
        """
        imageSource: \(imageSource.rawValue)
        \(zoomView.stateDump())
        """
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        zoomView.frame = view.bounds
        zoomView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        zoomView.reservedRegions = reservedRegions
        zoomView.onSingleTap = { [weak self] in self?.onSingleTap?() }
        zoomView.imageAccessibilityLabel = item.description
        view.addSubview(zoomView)
        liveText.preferredInteractionTypes = [.textSelection]
        liveText.isSupplementaryInterfaceHidden = true
        zoomView.addImageInteraction(liveText)
        addLongPressMenu(to: zoomView)
        statusView.frame = view.bounds
        statusView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(statusView)
        // タイムラインのサムネイルが利用可能ならそれを、なければblurhashのぼかしを、元の画像が届くまでのプレースホルダーにする。
        let attachment = item.serverAttachment
        let placeholder = preview == nil ? attachment?.blurhash.flatMap { store.placeholder(for: $0, aspectRatio: attachment?.aspectRatio ?? MediaGridLayout.fallbackAspectRatio) } : nil
        imageSource = preview != nil ? .thumbnail : placeholder != nil ? .blurhash : .none
        if let width = attachment?.meta?.original?.width, let height = attachment?.meta?.original?.height {
            zoomView.naturalSize = CGSize(width: width, height: height)
        }
        zoomView.image = preview ?? placeholder
        onImageChange?(0)
        load(hasPreview: preview != nil)
        let center = NotificationCenter.default
        playbackObservers = AnimatedImagePlayback.changeNotifications.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateAnimation() }
            }
        }
        // バックグラウンドに移行している間にレンダリングサーバーがアニメーションを外していることがあるため、戻ったら付け直す（`EmojiImageView`と同じ）。
        playbackObservers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let animation = self.zoomView.animation else { return }
                self.zoomView.setAnimation(animation)
            }
        })
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isShown = true
        updateAnimation()
    }

    /// 離れたページのコマは、メモリを使わないよう捨てる。戻ったら、最初のコマから動かし直す。
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isShown = false
        updateAnimation()
    }

    /// 見えていて、端末の設定が動く画像を許していれば、元のファイルをコマに分けて動かす。そうでなければ止める。
    private func updateAnimation() {
        let isVisible = isShown
        guard isVisible, AnimatedImagePlayback.isAllowed, let file = animationFile, let image = zoomView.image else {
            stopAnimation()
            if removedAnalysisForAnimation, isVisible, let image = zoomView.image {
                removedAnalysisForAnimation = false
                analyze(image)
            }
            return
        }
        guard zoomView.animation == nil, animationTask == nil else { return }
        animationTask = Task(.withoutRequests) { [weak self] in
            let animation = await Self.decodeAnimation(at: file)
            guard let self, !Task.isCancelled else { return }
            self.animationTask = nil
            // 読んでいる間に画像が替わったら、そのファイルのコマではないので使わない。
            guard let animation, self.zoomView.image === image, self.animationFile == file else { return }
            self.zoomView.setAnimation(animation)
            self.removedAnalysisForAnimation = true
            self.analysisTask?.cancel()
            self.liveText.selectableItemsHighlighted = false
            self.liveText.analysis = nil
            self.hasFinishedAnalysis = true
        }
    }

    /// コマを送っている。違和感レポートで、開いていないページが動き続けていないかを見る。
    var isAnimating: Bool { zoomView.animation != nil }

    private func stopAnimation() {
        animationTask?.cancel()
        animationTask = nil
        zoomView.setAnimation(nil)
    }

    /// `file`が動く画像なら、ビューアの上限に収まる大きさでコマに分ける。動かない画像と、読めないファイルはnil。
    nonisolated private static func decodeAnimation(at file: URL) async -> AnimatedImage? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return await AnimatedImage.decodeFitting(data, maxPixelSize: MediaImagePixelSize.full, limits: .viewer)
    }

    /// 出している画像を替えたときに、その元のファイルを渡す。動く画像なら、見えていれば動かし始める。
    private func setAnimationFile(_ file: URL?) {
        stopAnimation()
        animationFile = file
        updateAnimation()
    }

    override func itemDidChange() {
        zoomView.imageAccessibilityLabel = item.description
        if !hasStartedLoading {
            load(hasPreview: preview != nil)
        } else if case .local(let file?, _) = item.source, file.url != loadedLocalURL {
            // 投稿欄で縮めて作り直したら、投稿される中身を確かめられるよう再読み込みする。読み終えるまで、前の画像を出したままにする。
            load(file, hasPreview: true)
        } else if case .local(nil, let thumbnail?) = item.source, thumbnail !== shownLocalThumbnail {
            // 投稿欄で切り抜いたら、送るファイルを作り終えるまで、切り抜いたサムネイルを出す。
            loadTask?.cancel()
            loadedLocalURL = nil
            shownLocalThumbnail = thumbnail
            imageSource = .localThumbnail
            zoomView.naturalSize = thumbnail.size
            zoomView.image = thumbnail
            onImageChange?(0)
            setAnimationFile(nil)
            removedAnalysisForAnimation = false
            // 前の画像の文字の位置が残らないよう、切り抜いた画像で解析し直す。
            liveText.analysis = nil
            hasFinishedAnalysis = false
            analyze(thumbnail)
        }
    }

    /// - Parameter hasPreview: 中身の分かるサムネイルを出せている。blurhashのぼかしだけなら、読み込み中を知らせる。読み込めなかったことは、どちらでも知らせる。
    private func load(hasPreview: Bool) {
        switch item.source {
        case .server(let attachment):
            hasStartedLoading = true
            load(attachment, hasPreview: hasPreview)
        case .local(let file, _):
            guard let file else {
                // 読み込み終えたら`itemDidChange`で読み始める。
                if !hasPreview {
                    statusView.setState(.loading, animated: false)
                }
                return
            }
            hasStartedLoading = true
            load(file, hasPreview: hasPreview)
        }
    }

    /// 投稿欄で選んだメディアを、ローカルファイルから読む。キャッシュにはコピーしない。
    private func load(_ file: LocalMediaFile, hasPreview: Bool) {
        if !hasPreview {
            statusView.setState(.loading, animated: false)
        }
        loadedLocalURL = file.url
        loadTask?.cancel()
        loadTask = Task(.withoutRequests) { [weak self] in
            let image = await LocalMediaThumbnail.make(for: file, maxPixelSize: CGFloat(MediaImagePixelSize.full))
            guard let self, !Task.isCancelled else { return }
            if let image {
                self.statusView.setState(.hidden, animated: true)
                self.imageSource = .local
                self.zoomView.naturalSize = image.size
                self.zoomView.image = image
                self.onImageChange?(0)
                self.removedAnalysisForAnimation = false
                self.analyze(image)
                self.setAnimationFile(file.url)
            } else {
                self.showFailure()
            }
        }
    }

    /// キャッシュに置いた元のファイルから、メディアの情報に出す詳しい値を読む。
    private func readFileDetails() {
        detailsTask?.cancel()
        fileDetails = nil
        guard let url = originalURL else { return }
        detailsTask = Task(.withoutRequests) { [weak self, store] in
            guard let file = await store.originalFile(for: url) else { return }
            let details = await MediaFileDetails.image(at: file)
            guard let self, !Task.isCancelled else { return }
            self.fileDetails = details
        }
    }

    private func load(_ attachment: MediaAttachment, hasPreview: Bool) {
        // プリフェッチしたファイルを使えるよう、プリフェッチと同じURLを読む（docs/image-loading.md）。
        guard let url = MediaPrefetch.viewerImageURL(of: attachment) ?? attachment.previewUrl else {
            showFailure()
            return
        }
        if !hasPreview {
            statusView.setState(.loading, animated: false)
        }
        // 前に開いたときの元のファイルが残っていれば、表示のための読み込みを待たずに共有と保存を選べるようにする。
        originalCheckTask = Task(.withoutRequests) { [weak self, store] in
            guard await store.hasOriginal(for: url), let self, !Task.isCancelled else { return }
            self.originalURL = url
        }
        let readLimit = item.readLimit
        loadTask = Task(.action) { [weak self, store] in
            // ビューアは使う人が開いたものなので、前に読めなかった画像も間隔を待たずに再読み込みする。
            let image = try? await ResponseLimit.$imageOverride.withValue(readLimit) {
                try await store.image(for: url, maxPixelSize: MediaImagePixelSize.full, keepsOriginal: true, retriesNow: true, purpose: .action)
            }
            guard let self, !Task.isCancelled else { return }
            if let image {
                self.statusView.setState(.hidden, animated: true)
                self.originalURL = await store.hasOriginal(for: url) ? url : nil
                let replacesPlaceholder = self.imageSource == .blurhash
                self.imageSource = .full
                // ぼかしからは、タイムラインのサムネイルが届いたときと同じく、クロスフェードで入れ替える。中身の分かるサムネイルからは、細部が増えるだけなので差し替える。
                let crossfadeDuration = replacesPlaceholder ? self.placeholderFadeDuration : 0
                self.zoomView.setImage(image, crossfadeDuration: crossfadeDuration, resizeDuration: replacesPlaceholder && !UIAccessibility.isReduceMotionEnabled ? self.naturalSizeDuration : 0)
                // サーバーが元のサイズを返さなければ、届いた画像のサイズを等倍にする。サムネイルを出していた間は画面に収めていたため、ここでサイズが変わる。
                // 画面に収めたまま差し替えてから、等倍へ縮小していく。視差効果を減らす設定では、開閉と同じくアニメーションなしで縮小する。
                if self.zoomView.naturalSize == nil {
                    self.zoomView.setNaturalSize(image.size, duration: UIAccessibility.isReduceMotionEnabled ? 0 : self.naturalSizeDuration)
                }
                self.onImageChange?(crossfadeDuration)
                self.removedAnalysisForAnimation = false
                self.analyze(image)
                let file = await store.originalFile(for: url)
                // 探している間に、投稿欄で切り抜くなどして出す画像が替わったら、このファイルでは動かさない。
                guard !Task.isCancelled, self.zoomView.image === image else { return }
                self.setAnimationFile(file)
            } else {
                // サムネイルを出せていれば、そのまま見せる。
                self.showFailure()
            }
        }
    }

    /// 読み込めなかったことを、ブラウザで開けるなら「ブラウザで開く」を添えて出す。
    private func showFailure() {
        statusView.onOpen = browserFallbackAction()
        statusView.setState(.failed(MediaViewerTexts.imageLoadFailure), animated: true)
        onLoadFailure?()
    }

    /// 出している、読み込めなかったことの文言。出していなければnil。
    var shownFailure: String? {
        guard case .failed(let text) = statusView.state else { return nil }
        return text
    }

    /// 読み込めなかったことの表示に「ブラウザで開く」を添えている。
    var offersBrowserFallback: Bool { statusView.onOpen != nil }
}

extension ImagePageController {
    private static let analyzer = ImageAnalyzer()

    /// 元の画像の文字とQRコードなどを解析し、Live Textで選べるようにする。対応していない端末では何もしない。
    /// 解析には、表示用に最大4096pxへ縮めた画像を渡す。極端に縦長の画像では文字が潰れて読めないが、元のファイルを渡しても良くならない。
    /// シミュレーターで幅1000pxの画像に32ptの文字を並べて測ると、高さ5000pxまではどちらでも全行読め、6000pxを超えるとどちらでもほぼ読めず、
    /// 5500pxでは元のファイルのほうが悪かった。高さ16000px以上の元のファイルは「Max supported dimension is 8192」のエラーになった（2026-10-14）。
    /// 縦に区切って解析すれば読める見込みだが、Live Textは1枚の画像に解析の結果を1つしか持てず、区切った結果を文字の選択に使えないため、そこまではしない。
    private func analyze(_ image: UIImage) {
        guard ImageAnalyzer.isSupported else {
            SciaLog.logger(category: "media").info("live text unsupported on this device")
            return
        }
        analysisTask?.cancel()
        analysisTask = Task(.withoutRequests) { [weak self] in
            do {
                let analysis = try await Self.analyzer.analyze(image, configuration: ImageAnalyzer.Configuration([.text, .machineReadableCode]))
                guard let self, !Task.isCancelled else { return }
                // 結果を渡すと、VisionKitが初めての準備でメインスレッドを数十ミリ秒使うことがある。元の大きさの分かった画像を等倍へ縮めている途中だと、
                // 縮む動きが止まって見えるため、縮め終えてから渡す。
                self.zoomView.afterZoomAnimation { [weak self] in
                    guard let self, self.zoomView.image === image, self.zoomView.animation == nil else { return }
                    self.liveText.analysis = analysis
                    self.hasFinishedAnalysis = true
                }
            } catch {
                SciaLog.logger(category: "media").error("live text analysis failed: \(SciaLog.describe(error), privacy: .public)")
                guard let self, !Task.isCancelled else { return }
                self.hasFinishedAnalysis = true
            }
        }
    }
}

/// 動画、GIF、音声のページ。GIFはループして音を出さない。
///
/// どれにも標準の再生UIのコントロールの代わりに`VideoControlsView`を重ねる。タップで、ビューアのボタンや説明とまとめて出し入れする。
/// 再生している間は、最後に触れてから`controlsHideDelay`秒で、ビューアに非表示を要求する。長押ししている間は2倍速で再生する。
final class PlayerPageController: MediaPageController {
    private let playerController = AVPlayerViewController()
    /// 動画を最後まで再生したら、隠したボタンや操作コントロールを出すための通知オブザーバー。
    private var endObserver: (any NSObjectProtocol)?
    /// 再生の途中で読めなくなったら、Now Playingを解放するための通知オブザーバー。
    private var failureObserver: (any NSObjectProtocol)?
    /// VoiceOverを入れたり切ったりしたときに、自動で隠すかを決め直す通知オブザーバー。
    private var voiceOverObserver: (any NSObjectProtocol)?
    /// 再生している間、操作コントロールの再生位置を更新するオブザーバー。
    private var timeObserver: Any?
    private var statusObservation: AnyCancellable?
    /// 動画の画素を表示の向きにする回転方法。端末を縦にして撮った動画は、横向きの画素に回転情報を付けて保存されている。
    private var frameOrientation = UIImage.Orientation.up
    /// 再生コントロールUI。
    private var controls: VideoControlsView?

    /// 操作コントロールを出している間、読み込み中のインジケーターは隠しているが、読み込めなかったことは一緒に見せているので、見えているものを全部返す。
    override var transitionOverlays: [UIView] {
        var overlays: [UIView] = []
        if loadStatusView.state != .hidden, loadStatusView.alpha > 0 {
            overlays.append(loadStatusView)
        }
        if !isChromeHidden, let controls, controls.isShowingControls {
            overlays.append(controls)
        }
        return overlays
    }
    /// 音声のトラックがあるか。なければ消音のボタンを出さない。
    private var hasAudio = false
    /// 画面に出ているか。出ている間だけ、音声セッションへの希望を出す。
    private var isShown = false
    /// 再生している間、最後に触れてから操作の部品とビューアのボタンを隠すまでの時間。
    var controlsHideDelay: TimeInterval = 3
    /// ダブルタップで10秒戻ったか進んだことを知らせる表示を、出しておく時間。
    var skipEffectDuration: TimeInterval = 0.3
    /// 最後まで再生したら先頭から続ける。右上のメニューで、その動画を見ている間だけ切り替える。GIFは入れた状態で始める。
    private(set) var isLooping = false
    /// ビューアのボタンと説明を隠す（true）か出す（false）よう、ビューアに要求する。
    var onRequestChromeHidden: ((Bool) -> Void)?
    private var isChromeHidden = false
    /// このページで、一度でもボタンとコントロールを隠したか。隠すまでは、再生を始めたらすぐ隠し、映像だけを見せて始める。
    /// 開く途中など、ビューアが非表示の要求を無視したときは、アニメーション終了後に再要求する。
    private var hasHiddenChrome = false
    /// 時間をおく処理の時計。テストでは手動で進める時計に差し替える。
    var clock: any Clock<Duration> = AppDependencies.clock
    private var hideTask: Task<Void, Never>?
    /// シークしている行き先の秒数。シークし終えたらnil。
    private var pendingSeek: Double?
    /// 発行したシークの世代番号。取り消された古いシークの完了を、最新のシークの完了と取り違えないために使う。
    private var seekGeneration = 0
    /// シークバーを動かし始めたとき、再生していたか。動かし終えたら、その状態に戻す。
    private var wasPlayingBeforeScrub = false
    /// 長押しで倍速再生し始めたとき、再生していたか。指を離したら、その状態に戻す。長押ししていなければnil。
    private var wasPlayingBeforeFastForward: Bool?
    /// このページがNow Playingに再生の情報を出しているか。
    private var holdsNowPlaying = false
    /// タイムラインで読み込んだサムネイル。動画とGIFの最初のフレームを描画するまで、映像の下に出す。
    private let preview: UIImage?
    /// 最初のフレームを描画するまで出すサムネイル。開く動きの複製を消したあとに、黒い背景だけが見えないようにする。
    /// 複製と同じく、映像のフレームに焦点で切り抜いて描く。投稿者が付けたサムネイルは、動画とアスペクト比が違うことがあるため。
    private let posterView = FocusCroppedImageView()
    /// 最初のフレームを描画できないまま`loadingIndicatorDelay`秒たったら回す読み込み中のインジケーターと、読み込めなかったことの表示。
    private let loadStatusView = MediaStatusView()
    /// 最初のフレームを描画できないまま、読み込み中のインジケーターを出すまでの時間。
    var loadingIndicatorDelay: TimeInterval = 0.5
    private var loadingIndicatorTask: Task<Void, Never>?
    private var readyForDisplayObservation: AnyCancellable?
    private var itemStatusObservation: AnyCancellable?

    /// 最初のフレームの描画を待っている。音声は映像を描かないので待たない。
    private(set) var isWaitingForDisplay = false
    /// 読み込めずに終わった。
    private var hasFailed: Bool {
        if case .failed = loadStatusView.state { true } else { false }
    }
    /// 読み込み中のインジケーターを回している。
    var isShowingLoadingIndicator: Bool { loadStatusView.state == .loading && loadStatusView.alpha > 0 }
    /// 読み込めなかったことを出している。出していなければnil。
    var shownFailure: String? {
        guard case .failed(let text) = loadStatusView.state, loadStatusView.alpha > 0 else { return nil }
        return text
    }
    /// 読み込めなかったことの表示に「ブラウザで開く」を添えている。
    var offersBrowserFallback: Bool { loadStatusView.onOpen != nil }
    /// 最初のコマを描けるまで、映像の下にサムネイルを出している。
    var isShowingPoster: Bool { !posterView.isHidden && posterView.image != nil }

    /// - Parameter preview: タイムラインで読み込んだサムネイル。動画とGIFの最初のコマを描けるまでの下地にする。
    init(item: MediaViewerItem, preview: UIImage? = nil) {
        self.preview = preview
        super.init(item: item)
        isLooping = item.kind == .gifv
    }

    /// 映像をピンチで拡大し、拡大している間はドラッグで動かす。
    /// ダブルタップは10秒戻る・進むに使うので、画像と違って拡大には使わない。
    let zoomScroll = UIScrollView()
    /// 画面に収めた大きさの何倍まで拡大できるか。画像と同じにする。
    private static let maximumZoomScale: CGFloat = 4
    /// 映像の枠を決めたときの、ページの大きさ、映像の縦横比、拡大できるか。変わったら拡大を戻して決め直す。
    private var fittedLayout: (size: CGSize, regions: [CGRect], edges: MediaViewerFit.Edges, aspectRatio: CGFloat?, canZoom: Bool)?
    /// 最初のコマを描いた。描くまでは、下に出しているサムネイルが拡大に付いてこないので、拡大させない。
    private var hasDisplayedVideo = false

    /// 画面に収めた大きさより拡大している。
    var isZoomedIn: Bool { zoomScroll.zoomScale > 1.01 }

    override var allowsInteractiveDismiss: Bool { !isZoomedIn }

    /// 映像の縦横比。再生する項目から分かればそれを、分かるまでは添付ファイルの値を使う。音声ではnil。
    private var videoAspectRatio: CGFloat? {
        guard item.kind != .audio else { return nil }
        if let size = playerController.player?.currentItem?.presentationSize, size.width > 0, size.height > 0 {
            return size.width / size.height
        }
        guard let aspectRatio = item.aspectRatio, aspectRatio > 0 else { return nil }
        return aspectRatio
    }

    /// 映像を画面に収めた枠を拡大の中身にする。ページ全体を中身にすると、拡大したときに上下や左右の黒い余白まで動かせるため。
    private func layoutZoom() {
        let size = view.bounds.size
        let regions = reservedRegions
        let aspectRatio = videoAspectRatio
        let canZoom = aspectRatio != nil && hasDisplayedVideo
        if let fittedLayout, fittedLayout.size == size, fittedLayout.regions == regions {
            // 再生する項目から分かった縦横比が添付ファイルの値とわずかに違っても、拡大して見ている途中では決め直さない。拡大が戻ってしまうため。
            if isZoomedIn || (fittedLayout.aspectRatio == aspectRatio && fittedLayout.canZoom == canZoom) { return }
        }
        guard size.width > 0, size.height > 0 else { return }
        let edges = aspectRatio.map { MediaViewerFit.edges(for: CGSize(width: $0, height: 1), avoiding: regions, in: size) } ?? .zero
        fittedLayout = (size, regions, edges, aspectRatio, canZoom)
        zoomScroll.zoomScale = 1
        let fitted = aspectRatio.map { MediaViewerFit.frame(contentSize: CGSize(width: $0, height: 1), in: size, avoiding: edges).size } ?? size
        playerController.view.frame = CGRect(origin: .zero, size: fitted)
        zoomScroll.contentSize = fitted
        zoomScroll.maximumZoomScale = canZoom ? Self.maximumZoomScale : 1
        centerZoomContent()
    }

    private func centerZoomContent() {
        let edges = fittedLayout?.edges ?? .zero
        zoomScroll.contentInset = UIEdgeInsets(MediaViewerFit.margins(contentSize: zoomScroll.contentSize, in: zoomScroll.bounds.size, avoiding: edges))
    }

    /// 動画の表示の準備が整うまでは、添付ファイルの縦横比で画面に収めた枠を返す。開く遷移はその準備より先に始まるため。
    override var contentFrame: CGRect {
        let videoBounds = playerController.videoBounds
        if !videoBounds.isEmpty {
            return playerController.view.convert(videoBounds, to: view)
        }
        guard let aspectRatio = videoAspectRatio else { return view.bounds }
        // 映像の枠を決める前は、決めたときと同じ枠を計算で返す。
        guard fittedLayout != nil else {
            let content = CGSize(width: aspectRatio, height: 1)
            let edges = MediaViewerFit.edges(for: content, avoiding: reservedRegions, in: view.bounds.size)
            return MediaViewerFit.frame(contentSize: content, in: view.bounds.size, avoiding: edges)
        }
        return zoomScroll.convert(playerController.view.frame, to: view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        zoomScroll.frame = view.bounds
        zoomScroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        zoomScroll.delegate = self
        zoomScroll.showsVerticalScrollIndicator = false
        zoomScroll.showsHorizontalScrollIndicator = false
        zoomScroll.contentInsetAdjustmentBehavior = .never
        zoomScroll.decelerationRate = .fast
        view.addSubview(zoomScroll)
        addChild(playerController)
        // 閉じる操作で動かしたときに画面大の黒い枠が動かないよう、黒はビューアの背景に任せる。
        playerController.view.backgroundColor = .clear
        playerController.showsPlaybackControls = false
        // 止めたコマの文字を長押しで選べる機能は、長押しの2倍速とぶつかるため切る。
        playerController.allowsVideoFrameAnalysis = false
        // Now Playingは、動画と音声を再生し始めてから掴む。音を出さないGIFでは掴まない。
        playerController.updatesNowPlayingInfoCenter = false
        zoomScroll.addSubview(playerController.view)
        playerController.didMove(toParent: self)
        // 再生の画面の背景は透明なので、最初のコマを描くまでは下のサムネイルが見え、描いたら映像が同じ枠に重なる。
        posterView.focus = item.serverAttachment?.meta?.focus
        posterView.isUserInteractionEnabled = false
        view.insertSubview(posterView, belowSubview: zoomScroll)
        loadStatusView.frame = view.bounds
        loadStatusView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(loadStatusView)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        view.addGestureRecognizer(tap)
        // 標準の再生画面は、操作の部品を出さなくても、ダブルタップやピンチを自前で受けて、こちらのタップやダブルタップと取り合う。
        // 映像を描かせるだけにし、タッチはこのページで受ける。
        playerController.view.isUserInteractionEnabled = false
        setUpControls()
        // 標準の再生画面と同じく、左右をダブルタップして10秒戻る・進む。1回のタップは、ダブルタップでないと分かってから扱う。
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        view.addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)
        if item.kind != .audio {
            waitForDisplay()
        }
        setUpPlayer()
        // サーバーの添付ファイルに再生するURLがなければ、描けるときは来ないので待たない。ローカルファイルは、読み込み終えたら再生し始める。
        if case .server = item.source, playerController.player == nil {
            playbackDidFail()
        }
        registerForTraitChanges([UITraitImageDynamicRange.self]) { (self: Self, _) in
            self.applyDynamicRange()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyDynamicRange()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutZoom()
        posterView.frame = contentFrame
        applyDynamicRange()
    }

    /// 画像と同じく、ビューアの設定のダイナミックレンジで動画を描画する。
    /// `AVPlayerViewController`の`preferredDisplayDynamicRange`だけでは、実機（iPhone 16 Pro、iOS 27）でSDRにしても効かなかったため、中の`AVPlayerLayer`にも直接指定する。
    /// `preferredDisplayDynamicRange`が自動のままだと、`AVPlayerViewController`は画面に出るときにレイヤーを`high`に書き戻すため、こちらにも同じ値を指定して自動をやめさせる。
    /// レイヤーは再生の準備が進んでから作られ、こちらの再レイアウトが呼ばれないこともあるので、再生の状態が変わったときにも指定し直す。
    private func applyDynamicRange() {
        let range = traitCollection.imageDynamicRange
        let displayRange = AVDisplayDynamicRange(range)
        if playerController.preferredDisplayDynamicRange != displayRange {
            playerController.preferredDisplayDynamicRange = displayRange
        }
        let dynamicRange = CALayer.DynamicRange(range)
        var pending = [playerController.view.layer]
        while let layer = pending.popLast() {
            if layer is AVPlayerLayer, layer.preferredDynamicRange != dynamicRange {
                layer.preferredDynamicRange = dynamicRange
            }
            pending.append(contentsOf: layer.sublayers ?? [])
        }
    }

    /// 最初のコマを描くまで、サムネイルを出し、少し待っても描けなければ読み込み中のインジケーターを回す。
    /// 手元のファイルを読み込み終える前も、プレイヤーを作る前から同じく待つ。
    private func waitForDisplay() {
        isWaitingForDisplay = true
        posterView.image = preview
        readyForDisplayObservation = playerController.publisher(for: \.isReadyForDisplay)
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.displayDidBecomeReady()
                }
            }
        loadingIndicatorTask = Task(.withoutRequests) { [weak self, clock, delay = loadingIndicatorDelay] in
            try? await clock.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.updateLoadStatusVisibility(animated: false)
            self.loadStatusView.setState(.loading, animated: false)
        }
    }

    /// 最初のコマを描けたら、サムネイルを外して映像だけにする。サムネイルは映像と同じ枠に収めた同じ絵なので、細部が増えるだけになり、薄くせずに外す。
    func displayDidBecomeReady() {
        guard isWaitingForDisplay else { return }
        stopWaitingForDisplay()
        posterView.isHidden = true
        hasDisplayedVideo = true
        layoutZoom()
    }

    /// 読み込めずに終わったら、インジケーターの代わりに読み込めなかったことを出す。サムネイルは、出せていればそのまま見せる。
    /// 音声は最初のコマを待たないが、読み込めなかったことは同じく出す。
    func playbackDidFail() {
        guard isWaitingForDisplay || (item.kind == .audio && !hasFailed) else { return }
        loadStatusView.onOpen = browserFallbackAction()
        // 標準の再生画面は、読み込めなかった項目の代わりに、斜線の入った再生アイコンを中央に描く。こちらの表示の文と重なるので、再生画面ごと隠す。
        playerController.view.isHidden = true
        controls?.setUnplayable(true, animated: true)
        stopWaitingForDisplay(showing: .failed(Self.failureText(of: item.kind)))
        onLoadFailure?()
    }

    /// 画像のページの「画像を読み込めませんでした」と揃え、種類の名前で言う。
    static func failureText(of kind: MediaAttachment.Kind) -> String {
        MediaViewerTexts.playbackFailure(of: kind)
    }

    /// インジケーターは、出ていれば薄くして消す。
    private func stopWaitingForDisplay(showing state: MediaStatusView.State = .hidden) {
        isWaitingForDisplay = false
        loadingIndicatorTask?.cancel()
        loadingIndicatorTask = nil
        readyForDisplayObservation = nil
        itemStatusObservation = nil
        // コントロールを出していて隠していたインジケーターは、フェードアウトの途中を見せないよう、替えてから全体を出す。
        let wasVisible = loadStatusView.alpha > 0
        loadStatusView.setState(state, animated: wasVisible)
        updateLoadStatusVisibility(animated: !wasVisible)
    }

    /// 操作コントロールを出している間は、中央の再生ボタンと重なるので、読み込み中のインジケーターを隠す。
    /// 読み込めなかったことは隠さず、中央のボタンのほうを出さない（`VideoControlsView.setUnplayable`）。隠すと、選択しても始まらないボタンだけが残り、失敗したことが見えなくなるため。
    private func updateLoadStatusVisibility(animated: Bool) {
        let alpha: CGFloat = controls != nil && !isChromeHidden && !isEditingDescription && !hasFailed ? 0 : 1
        guard animated else {
            loadStatusView.alpha = alpha
            return
        }
        UIView.animateSpring(duration: MediaStatusView.fadeDuration, in: loadStatusView) {
            self.loadStatusView.alpha = alpha
        }
    }

    /// 投稿の添付ファイルはURLから、投稿欄で選んだメディアはローカルファイルから再生する。ローカルファイルを読み込み終える前なら、読み込み終えたときに作る。
    override func itemDidChange() {
        if playerController.player == nil {
            setUpPlayer()
            if viewIfLoaded?.window != nil {
                updateAudioMode()
                playerController.player?.play()
            }
        } else {
            reloadPlayerIfFileChanged()
        }
    }

    /// 投稿欄で動画を書き出し終えたら、投稿される中身を確かめられるよう、書き出したファイルに替える。見ていた位置と再生の状態は保つ。
    /// プレイヤーは作り直さず、再生する項目だけを替える。表示中の`AVPlayerViewController`のプレイヤーを新しいものに替えると、
    /// 新しいプレイヤーは再生を進めても映像を描かなかった（シミュレーター、iOS 27。`isReadyForDisplay`がfalseのまま）。
    private func reloadPlayerIfFileChanged() {
        guard let player = playerController.player, let url = mediaURL, let playing = playingURL, playing != url else { return }
        let time = player.currentTime()
        let wasPlaying = player.timeControlStatus != .paused
        for observer in [endObserver, failureObserver].compactMap(\.self) {
            NotificationCenter.default.removeObserver(observer)
        }
        endObserver = nil
        failureObserver = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        statusObservation = nil
        player.pause()
        if hasFailed {
            // 替えたファイルは読めることがあるので、前のファイルを読み込めなかったことの表示を外し、待ち直す。
            playerController.view.isHidden = false
            controls?.setUnplayable(false, animated: false)
            loadStatusView.setState(.hidden, animated: false)
            if item.kind != .audio {
                waitForDisplay()
            }
        }
        setUpPlayer()
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        if wasPlaying {
            player.play()
        }
    }

    /// 再生しているプレイヤー。作る前はnil。
    var player: AVPlayer? {
        playerController.player
    }

    /// 再生しているファイルやURL。プレイヤーを作る前はnil。
    var playingURL: URL? {
        (playerController.player?.currentItem?.asset as? AVURLAsset)?.url
    }

    private var mediaURL: URL? {
        switch item.source {
        case .server(let attachment): attachment.url ?? attachment.remoteUrl
        case .local(let file, _): file?.url
        }
    }

    /// プレイヤーを作って再生を始められるようにする。プレイヤーがあれば、作り直さずに再生する項目を替える。
    private func setUpPlayer() {
        guard let url = mediaURL else { return }
        let playerItem = AVPlayerItem(url: url)
        // 再生しているコマを取り出せるようにする。AVPlayerLayerの絵はスナップショットに取れないため、映像の出口を別に付ける。
        // 画素は10bitで受け取る。実機（iPhone 16 Pro、iOS 27）では、8bitのRGBを求めると画面の再生までHDRを失い、HLGの動画が白飛びした。
        playerItem.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]))
        let player: AVPlayer
        if let current = playerController.player {
            current.replaceCurrentItem(with: playerItem)
            player = current
        } else {
            player = AVPlayer(playerItem: playerItem)
            playerController.player = player
        }
        if isWaitingForDisplay || item.kind == .audio {
            itemStatusObservation = playerItem.publisher(for: \.status)
                .filter { $0 == .failed }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.playbackDidFail()
                    }
                }
        }
        if item.kind == .gifv {
            player.isMuted = true
        }
        player.actionAtItemEnd = isLooping ? .none : .pause
        observe(player, playing: playerItem)
        Task(.action) { [weak self] in
            guard let track = try? await playerItem.asset.loadTracks(withMediaType: .video).first,
                  let transform = try? await track.load(.preferredTransform)
            else { return }
            self?.frameOrientation = Self.orientation(of: transform)
        }
        // メディアの情報に出す、コーデックなどの詳しい値。再生と同じく、ストリーミングで読む。
        if let asset = playerItem.asset as? AVURLAsset {
            Task(.action) { [weak self] in
                let details = await MediaFileDetails.movie(asset)
                self?.fileDetails = details
            }
        }
    }

    /// 再生の状態と位置を、操作コントロールに反映する。
    private func observe(_ player: AVPlayer, playing playerItem: AVPlayerItem) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateControls()
            }
        }
        statusObservation = player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.playbackStatusDidChange()
                }
            }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem, queue: .main) { [weak self, weak player] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isLooping {
                    // 最後で止めずに先頭から続ける。止めないため、隠したボタンや操作の部品は出さない。
                    player?.seek(to: .zero)
                } else {
                    self.releaseNowPlaying()
                    self.onRequestChromeHidden?(false)
                }
            }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: playerItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.releaseNowPlaying()
            }
        }
        Task(.action) { [weak self] in
            let audible = try? await playerItem.asset.loadTracks(withMediaCharacteristic: .audible)
            _ = try? await playerItem.asset.load(.duration)
            self?.hasAudio = audible?.isEmpty == false
            self?.updateAudioMode()
            self?.updateControls()
        }
    }

    private func setUpControls() {
        let controls = VideoControlsView()
        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.coveredBottom = bottomCoveredHeight
        controls.onPlayPause = { [weak self] in self?.togglePlayback() }
        controls.onSkip = { [weak self] seconds in
            guard let self else { return }
            self.skip(by: seconds)
            // ボタンで10秒戻ったり進んだりしたときも、ダブルタップと同じく矢印を回す。
            self.controls?.showSkipEffect(forward: seconds > 0, duration: self.skipEffectDuration)
        }
        controls.onScrub = { [weak self] phase, progress in self?.scrub(phase, to: progress) }
        controls.onMuteToggle = { [weak self] in self?.toggleMute() }
        controls.speedMenuElements = { [weak self] in self?.speedMenuElements() ?? [] }
        controls.onInteraction = { [weak self] in self?.scheduleAutoHide() }
        view.addSubview(controls)
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: view.topAnchor),
            controls.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controls.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.controls = controls
        // ビューアは、ページを読み込む前に隠しているかを伝えるため、作った時点の状態を映す。
        controls.setControlsHidden(isChromeHidden || isEditingDescription, animated: false)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        longPress.delegate = self
        view.addGestureRecognizer(longPress)
        voiceOverObserver = NotificationCenter.default.addObserver(forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.voiceOverStatusDidChange()
            }
        }
    }

    /// VoiceOverを入れたら、隠していたコントロールを出し、自動非表示をやめる。切ったら、再生中なら数え直す。
    private func voiceOverStatusDidChange() {
        if UIAccessibility.isVoiceOverRunning {
            onRequestChromeHidden?(false)
        }
        scheduleAutoHide()
    }

    isolated deinit {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
        }
        if let voiceOverObserver {
            NotificationCenter.default.removeObserver(voiceOverObserver)
        }
        if let timeObserver {
            playerController.player?.removeTimeObserver(timeObserver)
        }
        MediaAudioSession.shared.set(nil, for: self)
    }

    /// 再生している位置をコントロールに反映する。`elapsed`を渡したら、プレイヤーの位置の代わりにそれを出す。シークしてから位置が届くまでの間に使う。
    private func updateControls() {
        guard let controls, let player = playerController.player else { return }
        let current = player.currentItem
        controls.apply(VideoControlsView.State(
            isPlaying: player.timeControlStatus != .paused,
            time: PlaybackTime(elapsed: displayedElapsed ?? 0, duration: current?.duration.seconds ?? 0),
            isMuted: player.isMuted,
            hasAudio: hasAudio
        ))
    }

    private func playbackStatusDidChange() {
        if let player = playerController.player {
            // 読み込みを待っている間は掴まない。読み込めずに終わったメディアで、Now Playingを掴んだままにしないため。
            updateNowPlaying(isPlaying: player.timeControlStatus == .playing)
        }
        applyDynamicRange()
        updateControls()
        scheduleAutoHide()
    }

    /// 止まっていれば再生し、再生していれば止める。最後まで再生し終えていたら、先頭から再生する。
    private func togglePlayback() {
        guard let player = playerController.player else { return }
        guard player.timeControlStatus == .paused else {
            player.pause()
            return
        }
        if let current = player.currentItem, current.duration.isNumeric, current.currentTime() >= current.duration {
            player.seek(to: .zero)
        }
        player.play()
    }

    /// コントロールに出す再生位置。シークしている間は、まだ移動前の位置を返すプレイヤーではなく、目標位置を出す。
    private var displayedElapsed: Double? {
        pendingSeek ?? playerController.player?.currentItem?.currentTime().seconds
    }

    /// 10秒戻る・進む。続けて選択されたときも選択した回数だけ動くよう、シークしている間は行き先から数える。
    private func skip(by seconds: Double) {
        guard let player = playerController.player, let current = player.currentItem else { return }
        var target = max((displayedElapsed ?? 0) + seconds, 0)
        let duration = current.duration.seconds
        if duration.isFinite {
            target = min(target, duration)
        }
        seek(player, to: target)
    }

    private func scrub(_ phase: VideoControlsView.ScrubPhase, to progress: Double) {
        guard let player = playerController.player, let current = player.currentItem else { return }
        let duration = current.duration.seconds
        guard duration.isFinite, duration > 0 else { return }
        switch phase {
        case .began:
            wasPlayingBeforeScrub = player.timeControlStatus != .paused
            player.pause()
        case .changed:
            seek(player, to: progress * duration)
        case .ended:
            seek(player, to: progress * duration)
            if wasPlayingBeforeScrub {
                player.play()
            }
        }
    }

    /// シークし終えるまでは、コントロールに目標位置を出し続ける。シークを始めた直後のプレイヤーは移動前の位置を返し、
    /// 0.1秒ごとの再生位置の更新がシークバーを一度元へ戻してから目標位置へ飛ばしていたため。
    /// 次のシークで取り消された古いシークの完了は無視する。シークバーを離したときは同じ秒数のシークが続けて発行されるため、秒数ではなく世代番号で見分ける。
    private func seek(_ player: AVPlayer, to seconds: Double) {
        pendingSeek = seconds
        seekGeneration += 1
        let generation = seekGeneration
        updateControls()
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.seekGeneration == generation else { return }
                    self.pendingSeek = nil
                    self.updateControls()
                }
            }
        }
    }

    private func toggleMute() {
        playerController.player?.isMuted.toggle()
        updateAudioMode()
        updateControls()
    }

    /// 表示している間、音声のトラックと消音の状態から、音声セッションへの希望を出し直す。
    private func updateAudioMode() {
        guard isShown, let player = playerController.player else { return }
        MediaAudioSession.shared.set(.forPlayer(hasAudio: hasAudio, isMuted: player.isMuted), for: self)
    }

    /// 再生速度を選ぶ項目。選んだ速さは、止めてから再生し直しても続く。
    private func speedMenuElements() -> [UIMenuElement] {
        guard let player = playerController.player else { return [] }
        let actions = AVPlaybackSpeed.systemDefaultSpeeds.map { speed in
            UIAction(title: speed.localizedNumericName, state: speed.rate == player.defaultRate ? .on : .off) { [weak player] _ in
                guard let player else { return }
                player.defaultRate = speed.rate
                // 再生中なら今の速さも変える。止まっていれば、次に再生したときに`defaultRate`で再生される。
                if player.rate != 0 {
                    player.rate = speed.rate
                }
            }
        }
        return [UIMenu(title: MediaViewerTexts.playbackSpeed, options: .displayInline, children: actions)]
    }

    /// 再生している間、最後に触れてから`controlsHideDelay`秒たったら、ビューアに非表示を要求する。このページでまだ隠していなければ、すぐ要求する。
    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard let controls,
              Self.hidesAutomatically(
                  isPlaying: playerController.player.map { $0.timeControlStatus != .paused } ?? false,
                  isShown: !isChromeHidden && !isEditingDescription,
                  isInteracting: controls.isInteracting,
                  isVoiceOverRunning: UIAccessibility.isVoiceOverRunning
              )
        else { return }
        hideTask = Task(.withoutRequests) { [weak self, clock, delay = hasHiddenChrome ? controlsHideDelay : 0] in
            try? await clock.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.onRequestChromeHidden?(true)
        }
    }

    /// 操作コントロールを自動で隠すか。再生していて、コントロールを出していて、シークバーを動かしたりメニューを開いたりしていないときだけ隠す。
    /// VoiceOverが動いている間は隠さない。画面に出ていないコントロールは読み上げの対象から外れるため、探している途中で消えると、出し直すところからやり直しになる。
    static func hidesAutomatically(isPlaying: Bool, isShown: Bool, isInteracting: Bool, isVoiceOverRunning: Bool) -> Bool {
        isPlaying && isShown && !isInteracting && !isVoiceOverRunning
    }

    override func setChromeHidden(_ hidden: Bool, animated: Bool) {
        isChromeHidden = hidden
        if hidden {
            hasHiddenChrome = true
        }
        updateControlsVisibility(animated: animated)
    }

    /// 動かしている間やメニューを開いている間に隠す時間が来ていても、ビューアはその要求を無視するため、終えたところから数え直す。
    override func interactionDidEnd() {
        scheduleAutoHide()
    }

    override var isEditingDescription: Bool {
        didSet {
            guard isEditingDescription != oldValue else { return }
            updateControlsVisibility(animated: true)
        }
    }

    /// ボタンと説明を隠している間と、代替テキストを書いている間は、操作コントロールも隠す。書いている間は、コントロールが入力欄やキーボードと重なるため。
    private func updateControlsVisibility(animated: Bool) {
        controls?.setControlsHidden(isChromeHidden || isEditingDescription, animated: animated)
        updateLoadStatusVisibility(animated: animated)
        scheduleAutoHide()
    }

    override var bottomCoveredHeight: CGFloat {
        didSet {
            // ボタンと説明を隠したときや、代替テキストを書き始めたときは、説明の高さが0になる。
            // コントロールをフェードアウトしている途中でシークバーが下へ動かないよう、コントロールを隠している間は位置を変えない。
            if !isChromeHidden && !isEditingDescription {
                controls?.coveredBottom = bottomCoveredHeight
            }
        }
    }

    /// 長押ししている間は2倍速で再生し、離したら元の速さと、再生していたかどうかに戻す。
    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard let player = playerController.player else { return }
        switch recognizer.state {
        case .began:
            wasPlayingBeforeFastForward = player.timeControlStatus != .paused
            player.rate = 2
            controls?.setFastForwarding(true)
            UIImpactFeedbackGenerator(style: .light, view: view).impactOccurred()
        case .ended, .cancelled, .failed:
            guard let wasPlaying = wasPlayingBeforeFastForward else { return }
            wasPlayingBeforeFastForward = nil
            if wasPlaying {
                player.rate = player.defaultRate
            } else {
                player.pause()
            }
            controls?.setFastForwarding(false)
        default:
            break
        }
    }

    /// 閉じる動きを始めるときに、メインスレッドでコマを描き出すためのもの。作るのが重いため、閉じるたびに作らず使い回す。
    private static let frameContext = CIContext()

    /// 再生しているコマ。つかんだり閉じたりしたときに、複製を最初のコマ（サムネイル）へ戻さず、その場の絵から動かすために使う。
    /// まだコマを描いていなければnilで、サムネイルを使う。
    override var transitionImage: UIImage? {
        guard let item = playerController.player?.currentItem,
              let output = item.outputs.lazy.compactMap({ $0 as? AVPlayerItemVideoOutput }).first,
              let buffer = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil)
        else { return nil }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = Self.frameContext.createCGImage(image, from: image.extent) else { return nil }
        // 取り出した画素は回転情報を反映していないため、再生の表示と同じ向きにする。
        return UIImage(cgImage: cgImage, scale: 1, orientation: frameOrientation)
    }

    /// 動画の回転情報を、画像の向きにする。回転情報は90°刻みなので、最も近い向きに丸める。
    static func orientation(of transform: CGAffineTransform) -> UIImage.Orientation {
        let quarterTurns = Int((atan2(transform.b, transform.a) / (.pi / 2)).rounded())
        switch (quarterTurns % 4 + 4) % 4 {
        case 1: return .right
        case 2: return .down
        case 3: return .left
        default: return .up
        }
    }

    @objc private func tapped() {
        onSingleTap?()
    }

    /// 右上のメニューに出す、ループ再生を切り替える項目。
    func loopMenuAction() -> UIAction {
        return UIAction(title: MediaViewerTexts.loop, image: UIImage(systemName: "repeat"), state: isLooping ? .on : .off) { [weak self] _ in
            guard let self else { return }
            self.setLooping(!self.isLooping)
        }
    }

    /// ループ再生を切り替える。入れている間は、最後で止めずに先頭へ戻して再生を続ける。
    func setLooping(_ looping: Bool) {
        isLooping = looping
        playerController.player?.actionAtItemEnd = looping ? .none : .pause
    }

    @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        doubleTapped(atX: recognizer.location(in: view).x)
    }

    /// 左右をダブルタップしたら10秒戻る・進み、その側に短く表示する。真ん中では何もしない。
    /// 隠している操作コントロールは出さない。映像だけを見ているときに、一時停止のボタンなどが映像に重なって出ないようにするため。
    /// コントロールを出しているときは出したままにし、隠すまでの時間を数え直す。
    /// 読み込めずに終わっていたら何もしない。動かす先がなく、短く出す表示が、読み込めなかったことの表示に重なるため。
    /// - Parameter x: ページの左端からの距離。
    func doubleTapped(atX x: CGFloat) {
        guard !hasFailed, let seconds = Self.skipSeconds(forDoubleTapAt: x, width: view.bounds.width) else { return }
        skip(by: seconds)
        controls?.showSkipEffect(forward: seconds > 0, duration: skipEffectDuration)
        scheduleAutoHide()
    }

    /// ダブルタップした位置で、戻る・進む秒数を決める。左の3分の1で戻り、右の3分の1で進む。真ん中ではnil。
    static func skipSeconds(forDoubleTapAt x: CGFloat, width: CGFloat) -> Double? {
        guard width > 0 else { return nil }
        if x < width / 3 { return -10 }
        if x > width * 2 / 3 { return 10 }
        return nil
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isShown = true
        updateAudioMode()
        playerController.player?.play()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isShown = false
        MediaAudioSession.shared.set(nil, for: self)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        playerController.player?.pause()
        releaseNowPlaying()
        hideTask?.cancel()
    }

    /// 再生し始めたら、Now Playingに再生の情報を出し、操作をこのアプリで受ける。掴んでいる間は、再生と一時停止を伝える。
    /// Macは音声セッションから再生の状態を判断しないため、`playbackState`を再生や停止のたびに設定する必要がある。標準の再生画面はこれを設定しない。
    private func updateNowPlaying(isPlaying: Bool) {
        guard item.kind != .gifv, holdsNowPlaying || isPlaying else { return }
        if !holdsNowPlaying {
            holdsNowPlaying = true
            playerController.updatesNowPlayingInfoCenter = true
        }
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    /// 最後まで再生したとき、再生の途中で読めなくなったとき、ページを離れたときに、Now Playingを解放する。途中で止めただけなら、再生し直せるよう保持したままにする。
    /// 標準の再生画面は、情報を出し始めるときにアプリをNow Playingの所有者になれると登録するが、更新をやめても取り下げない。
    /// Macでは、登録したままだと、止めたと伝えても、ほかのアプリが再生していてもNow Playingがこのアプリのままになる（macOS 27.0.1で確認）。
    /// 公開APIでは`endReceivingRemoteControlEvents()`で取り下げられる。これは`beginReceivingRemoteControlEvents()`の回数が1から0に戻ったときにだけ取り下げるため、対にして呼ぶ。
    /// 登録と`playbackState`はアプリで1つなので、Macで2つのビューアのウィンドウが同時に再生しているときは、片方が解放すると、もう片方もNow Playingから外れる。
    /// 複数のウィンドウで同時に再生する使い方は想定せず、ページ間で所有者を調停しない。
    private func releaseNowPlaying() {
        guard holdsNowPlaying else { return }
        holdsNowPlaying = false
        playerController.updatesNowPlayingInfoCenter = false
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        UIApplication.shared.beginReceivingRemoteControlEvents()
        UIApplication.shared.endReceivingRemoteControlEvents()
    }

    override func stateDump() -> String {
        let loading = "loading: waiting=\(isWaitingForDisplay) poster=\(isShowingPoster) indicator=\(isShowingLoadingIndicator) failure=\(shownFailure ?? "nil")"
        let zoom = "zoom: scale=\(zoomScroll.zoomScale) max=\(zoomScroll.maximumZoomScale) contentSize=\(zoomScroll.contentSize) offset=\(zoomScroll.contentOffset) inset=\(zoomScroll.contentInset) player.frame=\(playerController.view.frame) videoBounds=\(playerController.videoBounds)"
        guard let controls else { return loading + "\n" + zoom }
        return """
        \(loading)
        \(zoom)
        controls: playing=\(controls.state.isPlaying) chromeHidden=\(isChromeHidden) interacting=\(controls.isInteracting) fastForward=\(wasPlayingBeforeFastForward != nil)
        """
    }
}

extension PlayerPageController: UIGestureRecognizerDelegate {
    /// 操作コントロールの上のタッチは、コントロールに任せ、動画のタップや長押しにしない。
    /// 「ブラウザで開く」のタッチも、ボタンに任せる。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if loadStatusView.isButtonTouch(touch) { return false }
        guard let controls, let touched = touch.view else { return true }
        return !touched.isDescendant(of: controls)
    }
}

extension PlayerPageController: UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        playerController.view
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerZoomContent()
    }
}

/// アプリで表示できない種類のファイルのページ。画像や動画を読み込めなかったときと同じ表示で、ブラウザで開けるようにする。
/// 自分のサーバーがダウンロードできなかった添付ファイル（種類が`unknown`）は、開いたときに読める先を問い合わせる（docs/unfetched-media.md）。
final class UnsupportedPageController: MediaPageController {
    private let statusView = MediaStatusView()
    /// タイムラインのタイルと同じblurhashの背景。開閉の複製の行き先にする。大きさが分からないので、タイルと同じアスペクト比で描く。
    private let placeholderView = UIImageView()
    private let store: MediaImageStore<UIImage>
    private let resolver: UnfetchedMediaResolver?
    private let asksOrigin: Bool
    private let originServerName: String?
    private var probeTasks: [Task<Void, Never>] = []
    private var unfetched: UnfetchedMediaState?
    /// 開ける先が分かった。ビューアが、その種類のページに作り直す。
    var onResolve: ((MediaAttachment, UnfetchedMediaFile) -> Void)?

    /// - Parameters:
    ///   - resolver: nilなら問い合わせず、表示できないことだけを出す。
    ///   - asksOrigin: 開いたときから元のサーバーへ問い合わせるか。
    ///   - originServerName: 投稿者のハンドルのサーバー。nilなら元のサーバーからは読まない。
    init(item: MediaViewerItem, store: MediaImageStore<UIImage>, resolver: UnfetchedMediaResolver? = nil, asksOrigin: Bool = false, originServerName: String? = nil) {
        self.store = store
        self.resolver = resolver
        self.asksOrigin = asksOrigin
        self.originServerName = originServerName
        super.init(item: item)
    }

    deinit {
        probeTasks.forEach { $0.cancel() }
    }

    private var aspectRatio: Double {
        item.aspectRatio ?? MediaGridLayout.fallbackAspectRatio
    }

    override var contentFrame: CGRect {
        let content = CGSize(width: aspectRatio, height: 1)
        let edges = MediaViewerFit.edges(for: content, avoiding: reservedRegions, in: view.bounds.size)
        return MediaViewerFit.frame(contentSize: content, in: view.bounds.size, avoiding: edges)
    }

    /// blurhashがなければ透明な画像を渡す。渡さないと開閉の複製はページのスナップショットを描き、その縁の半透明な行で、開く途中の背景との境界に細い線が出る。
    override var transitionImage: UIImage? { placeholderView.image ?? Self.clearImage }

    private static let clearImage: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in }
    }()

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        placeholderView.frame = contentFrame
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        placeholderView.contentMode = .scaleAspectFill
        placeholderView.clipsToBounds = true
        placeholderView.image = item.serverAttachment?.blurhash.flatMap { store.placeholder(for: $0, aspectRatio: aspectRatio) }
        view.addSubview(placeholderView)
        statusView.frame = view.bounds
        statusView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        statusView.onOpen = browserFallbackAction()
        view.addSubview(statusView)
        // 投稿欄から開いた添付ファイルは、自分のサーバーにアップロードしたものなので問い合わせない。
        guard let resolver, item.draftStatus == nil, let attachment = item.serverAttachment, case .unknown = attachment.type else {
            statusView.setState(.failed(MediaViewerTexts.unsupportedFile), animated: false)
            return
        }
        unfetched = UnfetchedMediaState(attachment: attachment, asksOrigin: asksOrigin, originServerName: originServerName)
        render(animated: false)
        probeTasks.append(Task(.action) { [weak self] in
            let info: UnfetchedMediaServer?
            do {
                info = try await resolver.ownServer(of: attachment)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.unfetched?.receiveOwnServerInfo(info)
            self?.render(animated: true)
        })
        probeTasks.append(Task(.action) { [weak self] in
            guard let probe = try? await resolver.probeOwnServer(attachment), !Task.isCancelled else { return }
            self?.unfetched?.receiveOwnServer(probe)
            self?.render(animated: true)
        })
        if unfetched?.queriesOrigin == true {
            probeOrigin()
        }
    }

    private func probeOrigin() {
        guard let resolver, let attachment = unfetched?.attachment else { return }
        probeTasks.append(Task(.action) { [weak self] in
            guard let probe = try? await resolver.probeOrigin(attachment), !Task.isCancelled else { return }
            self?.unfetched?.receiveOrigin(probe)
            self?.render(animated: true)
        })
    }

    private func render(animated: Bool) {
        guard let unfetched else { return }
        switch unfetched.presentation {
        case .open(let file):
            stopResolving()
            onResolve?(unfetched.attachment, file)
        case .waiting:
            statusView.setState(.loading, animated: animated)
        case .status(let status):
            statusView.button = switch status.button.action {
            case .openInBrowser: nil
            case .loadFromOrigin:
                MediaStatusView.Button(title: status.button.title, subtitle: status.button.subtitle, isWaiting: status.button.isWaiting) { [weak self] in
                    guard let self, var state = self.unfetched else { return }
                    let startsQuery = state.selectOriginButton()
                    self.unfetched = state
                    if startsQuery {
                        self.probeOrigin()
                    }
                    self.render(animated: true)
                }
            }
            statusView.setState(.failed(status.message), animated: animated)
        }
    }

    /// ビューアを閉じ始めた。閉じたあとに結果が届いて、ページを作り直したりファイルを読み始めたりしないよう、問い合わせを止める。
    func stopResolving() {
        probeTasks.forEach { $0.cancel() }
        probeTasks = []
    }

    override var transitionOverlays: [UIView] { [statusView] }
}

/// 画面の下に出す代替テキスト。
/// 添付ファイルの説明を、画像を覆わないよう1行で見せる。全文は、タップするか上へスワイプするかVoiceOverで実行して、シートで読む。
final class CaptionView: UIView {
    private let label = UILabel()
    private let settings: AppSettings
    private let contentGuide = UILayoutGuide()
    /// 全文を読む操作をした。書ける説明では、書き始める操作。
    var onOpen: (() -> Void)?

    /// 投稿欄で選んだメディアの説明。空でも「代替テキストを追加」と出し、タップで書き始める。
    var isEditable = false {
        didSet { updateLabel() }
    }

    var text: String = "" {
        didSet { updateLabel() }
    }

    private func updateLabel() {
        let isPlaceholder = isEditable && text.isEmpty
        if isPlaceholder {
            label.text = MediaViewerTexts.AltText.placeholder
        } else {
            // 人が書いた代替テキストは言語が分からないため、設定の字形で描く。書き始めを促す文言は、ウィンドウに付けたアプリの言語で描く。
            let labeled = NSMutableAttributedString(string: text)
            settings.global.textLanguages().apply(to: labeled)
            label.attributedText = labeled
        }
        label.textColor = isPlaceholder ? .dimmedWhiteText(alpha: 0.6) : .white
        accessibilityLabel = isPlaceholder ? MediaViewerTexts.AltText.placeholder : text
        accessibilityHint = isEditable ? MediaViewerTexts.AltText.editHint : MediaViewerTexts.AltText.showFullTextHint
    }

    /// 文字の下端。セーフエリアに合わせるために使う。
    var contentBottomAnchor: NSLayoutYAxisAnchor { contentGuide.bottomAnchor }

    init(settings: AppSettings) {
        self.settings = settings
        super.init(frame: .zero)
        backgroundColor = UIColor.black.withAlphaComponent(0.6)
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        addLayoutGuide(contentGuide)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            contentGuide.topAnchor.constraint(equalTo: label.topAnchor),
            contentGuide.bottomAnchor.constraint(equalTo: label.bottomAnchor),
            contentGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(open))
        swipe.direction = .up
        addGestureRecognizer(swipe)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(open)))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = MediaViewerTexts.AltText.showFullTextHint
    }

    @objc private func open() {
        onOpen?()
    }

    override func accessibilityActivate() -> Bool {
        onOpen?()
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension MediaViewerController.Timing {
    /// チューニングパネルの値で作る。
    /// - Parameter drawsUnderBars: falseなら、チューニングの値によらず、開閉で画像をバーの奥に描かない。
    @MainActor
    init(tuning: TuningStore, drawsUnderBars: Bool = true) {
        self.init(
            openDuration: tuning.value(of: TuningCatalog.mediaOpenDuration),
            closeDuration: tuning.value(of: TuningCatalog.mediaCloseDuration),
            dragCloseBounce: tuning.value(of: TuningCatalog.mediaDragCloseBounce),
            drawsUnderBars: drawsUnderBars && tuning.value(of: TuningCatalog.mediaCloseDrawsUnderBars),
            openHandoffEnd: tuning.value(of: TuningCatalog.mediaOpenHandoffEnd),
            openBarOverlapFadeStart: tuning.value(of: TuningCatalog.mediaOpenBarOverlapFadeStart),
            handoffStart: tuning.value(of: TuningCatalog.mediaCloseHandoffStart),
            barOverlapFadeEnd: tuning.value(of: TuningCatalog.mediaCloseBarOverlapFadeEnd),
            savedChipDuration: tuning.value(of: TuningCatalog.mediaSavedChipDuration),
            videoControlsHideDelay: tuning.value(of: TuningCatalog.mediaVideoControlsHideDelay),
            videoSkipEffectDuration: tuning.value(of: TuningCatalog.mediaVideoSkipEffectDuration),
            doubleTapZoomDuration: tuning.value(of: TuningCatalog.mediaDoubleTapZoomDuration),
            paperBorderPortion: tuning.value(of: TuningCatalog.mediaPaperBorderPortion),
            dynamicRangeUnderFadePortion: tuning.value(of: TuningCatalog.mediaDynamicRangeUnderFadePortion),
            interruptedOpenFadeDuration: tuning.value(of: TuningCatalog.mediaInterruptedOpenFadeDuration),
            naturalSizeDuration: tuning.value(of: TuningCatalog.mediaNaturalSizeDuration),
            placeholderFadeDuration: tuning.value(of: TuningCatalog.mediaPlaceholderFadeDuration),
            descriptionEditorFadeDuration: tuning.value(of: TuningCatalog.mediaDescriptionEditorFadeDuration),
            videoLoadingIndicatorDelay: tuning.value(of: TuningCatalog.mediaVideoLoadingIndicatorDelay)
        )
    }
}

extension MediaViewerController: NoticeScreen {
    /// メニューボタンと枚数の表示の行のすぐ下に置く。保存を選ぶメニューの近くで知らせるため。
    /// 開く途中と閉じる途中は、開いている度合いに合わせて、下の画面の位置とのあいだに置く。
    func noticePlacement(below: CGFloat) -> NoticePlacement {
        let own = menuButton.convert(CGPoint(x: 0, y: menuButton.bounds.maxY + 8), to: nil).y
        return NoticePlacement(
            top: below + (own - below) * noticePresence,
            viewer: NoticeContext.Viewer(currentURL: currentTransferURL),
            screenNotice: draftNotice,
            screenAlpha: noticeScreenAlpha,
            hidesChrome: isChromeHidden
        )
    }
}
