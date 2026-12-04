import os
import SciaCore
import UIKit

/// 画面上端でステータスバーが占める領域の形状。ステータスバー通知をこの形状に合わせて描画する。
enum StatusBarCutout: Equatable {
    /// Dynamic Island。矩形は画面座標。`sideMargin`は展開したカプセルの左右余白。
    case island(CGRect, sideMargin: CGFloat)
    /// ノッチ。矩形は画面座標で、上端は画面の上端。
    case notch(CGRect)
    /// 切り欠きがなく、ステータスバーが横幅いっぱいにある（iPhone SE、iPad）。
    case none(height: CGFloat)

    /// この機種でステータスバー通知を利用できるかどうか。iPhoneではDynamic Islandやノッチの寸法を実測済みの機種と、切り欠きのない機種のみ対応する。
    /// テーブル未登録の機種で切り欠きの位置やサイズを推測すると、実際の切り欠きとずれた黒領域を描画してしまうため非対応とし、設定画面でも利用不可であることを伝える。
    @MainActor
    static var isAvailable: Bool {
        UIDevice.current.userInterfaceIdiom != .phone || DeviceModel.isMeasured(DeviceModel.identifier)
    }

    /// 現在の画面の切り欠き形状。ステータスバーが出ない向き（iPhoneの横向き）と非対応機種ではnil。
    /// Dynamic Islandやノッチの位置・画面の角形状を返すAPIがないため、機種識別子で`IslandModel`と`NotchModel`のテーブルを参照する。
    /// 画面サイズとセーフエリアだけでは判別しない。iPhone 18 Proは17 Proと画面サイズ・セーフエリアが同じで、Dynamic Islandの幅のみ異なるため。
    @MainActor
    static func current(in window: UIWindow) -> StatusBarCutout? {
        let width = window.bounds.width
        let top = window.safeAreaInsets.top
        guard window.traitCollection.userInterfaceIdiom == .phone else {
            return flatBand(in: window)
        }
        guard window.traitCollection.verticalSizeClass != .compact else { return nil }
        let identifier = DeviceModel.identifier
        if let model = IslandModel.table[identifier] {
            return model.scaled(toWidth: width)
        }
        if let model = NotchModel.table[identifier] {
            return model.scaled(toWidth: width)
        }
        if DeviceModel.flatIdentifiers.contains(identifier) {
            return .none(height: max(top, 20))
        }
        // 今後テーブルへ追加する際の参考として、機種識別子と画面サイズをログに残す。
        logger.info("statusBarTicker unmeasured model: \(identifier, privacy: .public) \(width, privacy: .public)x\(window.bounds.height, privacy: .public) top=\(top, privacy: .public)")
        return nil
    }

    /// iPadとMacにおけるウィンドウ上端のステータスバー領域。ステータスバーがウィンドウ上に重なっていなければnil。
    /// フルスクリーンのiPadではステータスバーの高さ（iPad miniで32pt）と上部セーフエリアが一致する。Macではステータスバーを描画しないが、
    /// ナビゲーションバーの上に同じ高さ（20pt）のセーフエリアが確保されているため、そこに表示する。
    /// ウィンドウ表示のiPadでは、ステータスバーは画面上端にあってウィンドウ上にはなく、`statusBarFrame`が32ptを返す一方で
    /// 上部セーフエリアは10ptしかない。ここに表示するとウィンドウ操作ボタンと重なり、さらにステータスバー非表示の補填分で画面が下へずれてしまう。
    @MainActor
    private static func flatBand(in window: UIWindow) -> StatusBarCutout? {
        let height = window.windowScene?.statusBarManager?.statusBarFrame.height ?? 0
        guard height > 0, window.safeAreaInsets.top >= height else { return nil }
        return .none(height: height)
    }

    private static let logger = SciaLog.logger(category: "statusBarTicker")
}

/// Dynamic Island搭載機種の、シミュレーターで実測した値。座標は縦向き画面（pt）。
/// Dynamic Islandの矩形は、各機種のシミュレーター画面を`xcrun simctl io <端末> screenshot --mask=black`で撮影して計測した。
/// 左右の余白は、画面外形（デバイス定義のframebufferMask PDF）をDynamic Island上端から画面上端までの余白分だけ内側へ縮小した領域に、
/// カプセルの縦中央における左右端が収まる最小値を1/20pt刻みで計測した。
struct IslandModel {
    /// 計測時の縦向き画面サイズ。
    let screen: CGSize
    let island: CGRect
    let sideMargin: CGFloat

    /// 画面幅が`width`のときのDynamic Islandの矩形と左右余白を返す。
    /// 「拡大表示」の「文字を拡大」では、物理ピクセル数は同じまま1ptあたりのピクセル数が増え、論理画面サイズ（pt）が小さくなる。
    /// iPhone 16 Proの実機では402×874ptが320×693ptになり、1ptあたりのピクセル数は3から3.76875（1206px÷320pt）になった。
    /// 横方向はピクセル幅とpt幅が比例するため、実測値を画面幅の比率でスケーリングすれば同じピクセル位置を指す。
    /// 縦方向は693ptが2611.7pxとなり画面の2622pxより約10px少ないが、上端基準で同じ比率でスケーリングすれば一致する。
    /// 拡大表示のシミュレーターで、展開したカプセルの上下端がDynamic Islandと同じピクセル位置（42〜151）に、左右端が計算どおりの位置に来ることを確認済み。
    func scaled(toWidth width: CGFloat) -> StatusBarCutout {
        let ratio = width / screen.width
        let rect = CGRect(x: island.minX * ratio, y: island.minY * ratio, width: island.width * ratio, height: island.height * ratio)
        return .island(rect, sideMargin: sideMargin * ratio)
    }

    // 画面サイズと角の形状が同じ機種は同じ値になる。
    /// iPhone 14 Pro、15、15 Pro、16（393×852pt）。
    private static let pro61 = IslandModel(screen: CGSize(width: 393, height: 852), island: CGRect(x: 134, y: 11.33, width: 125, height: 36.67), sideMargin: 19.61)
    /// iPhone 14 Pro Max、15 Plus、15 Pro Max、16 Plus（430×932pt）。
    private static let proMax67 = IslandModel(screen: CGSize(width: 430, height: 932), island: CGRect(x: 152.33, y: 11.33, width: 125.33, height: 36.67), sideMargin: 19.61)
    /// iPhone 16 Pro、17、17 Pro（402×874pt）。
    private static let pro63 = IslandModel(screen: CGSize(width: 402, height: 874), island: CGRect(x: 138.33, y: 14, width: 125.33, height: 36.67), sideMargin: 24.4)
    /// iPhone 16 Pro Max、17 Pro Max（440×956pt）。
    private static let proMax69 = IslandModel(screen: CGSize(width: 440, height: 956), island: CGRect(x: 157.33, y: 14, width: 125.33, height: 36.67), sideMargin: 24.58)
    /// iPhone Air（420×912pt）。
    private static let air = IslandModel(screen: CGSize(width: 420, height: 912), island: CGRect(x: 147.33, y: 20, width: 125.33, height: 36.67), sideMargin: 28.81)
    /// iPhone 18 Pro（402×874pt）。17 Proと画面サイズは同じで、Dynamic Islandの幅が狭い。
    private static let pro18 = IslandModel(screen: CGSize(width: 402, height: 874), island: CGRect(x: 153.67, y: 14, width: 94.67, height: 36.67), sideMargin: 24.4)
    /// iPhone 18 Pro Max（440×956pt）。
    private static let proMax18 = IslandModel(screen: CGSize(width: 440, height: 956), island: CGRect(x: 172.67, y: 14, width: 94.67, height: 36.67), sideMargin: 24.58)

    static let table: [String: IslandModel] = [
        "iPhone15,2": pro61, // iPhone 14 Pro
        "iPhone15,3": proMax67, // iPhone 14 Pro Max
        "iPhone15,4": pro61, // iPhone 15
        "iPhone15,5": proMax67, // iPhone 15 Plus
        "iPhone16,1": pro61, // iPhone 15 Pro
        "iPhone16,2": proMax67, // iPhone 15 Pro Max
        "iPhone17,3": pro61, // iPhone 16
        "iPhone17,4": proMax67, // iPhone 16 Plus
        "iPhone17,1": pro63, // iPhone 16 Pro
        "iPhone17,2": proMax69, // iPhone 16 Pro Max
        "iPhone18,3": pro63, // iPhone 17
        "iPhone18,1": pro63, // iPhone 17 Pro
        "iPhone18,2": proMax69, // iPhone 17 Pro Max
        "iPhone18,4": air, // iPhone Air
        "iPhone19,2": pro18, // iPhone 18 Pro
        "iPhone19,3": proMax18, // iPhone 18 Pro Max
        "iPhone19,7": proMax18, // iPhone 18 Pro Max（デバイス定義のrepresentedModelIdentifiersにあるもう1つの識別子）
    ]
}

/// ノッチ搭載機種の、デバイス定義の画面形状（framebufferMask PDF）から計測した値。座標は縦向き画面（pt）。
/// ノッチは画面上端中央にあり、PDFでは画面外として抜かれている。PDFを画面のピクセルサイズで描画し、1ptあたりのピクセル数で割って算出した。
/// 幅は画面上端のベゼルへつながって広がる4pt以内を除いた最大幅（いずれの機種も上から4pt地点）を基準とし、下へ向かって緩やかに狭まるため文字がノッチに被らない。
/// iPhone 11はシミュレーターのスクリーンショットで実測した値（高さ33pt、幅230pt）とも一致する。
/// iPhone 12 miniと13 miniは、デバイス定義のピクセル数（1080×2340）を3で割った360×780ptではなく、375×812ptで描画される（1pt＝2.88px）。
/// PDF自体は1125×2436のためそのまま3で割った。12 miniシミュレーターの画像を2.88で割った値（高さ34.38pt、幅226.4pt）と一致する。
struct NotchModel {
    /// 計測時の縦向き画面サイズ。
    let screen: CGSize
    let notch: CGSize

    /// 画面幅が`width`のときのノッチの矩形。拡大表示時は`IslandModel.scaled(toWidth:)`と同様に画面幅の比率でスケーリングする。
    func scaled(toWidth width: CGFloat) -> StatusBarCutout {
        let ratio = width / screen.width
        let size = CGSize(width: notch.width * ratio, height: notch.height * ratio)
        return .notch(CGRect(origin: CGPoint(x: (width - size.width) / 2, y: 0), size: size))
    }

    /// iPhone 11（414×896pt）。
    private static let iPhone11 = NotchModel(screen: CGSize(width: 414, height: 896), notch: CGSize(width: 231, height: 33))
    /// iPhone 11 Pro（375×812pt）。
    private static let pro11 = NotchModel(screen: CGSize(width: 375, height: 812), notch: CGSize(width: 209.67, height: 30))
    /// iPhone 11 Pro Max（414×896pt）。
    private static let proMax11 = NotchModel(screen: CGSize(width: 414, height: 896), notch: CGSize(width: 210, height: 30))
    /// iPhone 12 mini（375×812pt）。
    private static let mini12 = NotchModel(screen: CGSize(width: 375, height: 812), notch: CGSize(width: 227, height: 34.33))
    /// iPhone 12、12 Pro（390×844pt）。
    private static let pro12 = NotchModel(screen: CGSize(width: 390, height: 844), notch: CGSize(width: 210.67, height: 32))
    /// iPhone 12 Pro Max（428×926pt）。
    private static let proMax12 = NotchModel(screen: CGSize(width: 428, height: 926), notch: CGSize(width: 210, height: 32))
    /// iPhone 13 mini（375×812pt）。
    private static let mini13 = NotchModel(screen: CGSize(width: 375, height: 812), notch: CGSize(width: 175, height: 37.33))
    /// iPhone 13、13 Pro、14、16e、17e（390×844pt）。
    private static let pro13 = NotchModel(screen: CGSize(width: 390, height: 844), notch: CGSize(width: 162.67, height: 33.67))
    /// iPhone 13 Pro Max、14 Plus（428×926pt）。
    private static let proMax13 = NotchModel(screen: CGSize(width: 428, height: 926), notch: CGSize(width: 162, height: 33.67))

    static let table: [String: NotchModel] = [
        "iPhone12,1": iPhone11, // iPhone 11
        "iPhone12,3": pro11, // iPhone 11 Pro
        "iPhone12,5": proMax11, // iPhone 11 Pro Max
        "iPhone13,1": mini12, // iPhone 12 mini
        "iPhone13,2": pro12, // iPhone 12
        "iPhone13,3": pro12, // iPhone 12 Pro
        "iPhone13,4": proMax12, // iPhone 12 Pro Max
        "iPhone14,4": mini13, // iPhone 13 mini
        "iPhone14,5": pro13, // iPhone 13
        "iPhone14,2": pro13, // iPhone 13 Pro
        "iPhone14,3": proMax13, // iPhone 13 Pro Max
        "iPhone14,7": pro13, // iPhone 14
        "iPhone14,8": proMax13, // iPhone 14 Plus
        "iPhone17,5": pro13, // iPhone 16e
        "iPhone18,5": pro13, // iPhone 17e
    ]
}

enum DeviceModel {
    /// 切り欠きのないiPhone（iPhone SEの第2世代と第3世代）。
    static let flatIdentifiers: Set<String> = ["iPhone12,8", "iPhone14,6"]

    /// ステータスバー領域の形状が実測済みの機種かどうか。
    static func isMeasured(_ identifier: String) -> Bool {
        IslandModel.table[identifier] != nil || NotchModel.table[identifier] != nil || flatIdentifiers.contains(identifier)
    }

    /// 機種識別子（iPhone17,1など）。シミュレーターではシミュレートしている機種の識別子を返す。
    static var identifier: String {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        #else
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        #endif
    }
}

/// ステータスバー領域に表示する1件の通知ビュー。左側にアクション主と種別、右側に対象投稿の冒頭またはサムネイルを表示する。
/// Dynamic Islandとノッチは黒いため、同じ黒背景を切り欠きから左右へ展開し、切り欠き自体が広がったように見せる。
/// Dynamic Island機種では、同じ角のradiusを持つカプセルを浮かせて配置する。画面外形をDynamic Island上端から画面上端までの余白（iPhone 16 Proで14pt）だけ内側へ縮小した領域に、
/// カプセル縦中央の左右端が収まる幅まで広げる。左右の余白が上余白より狭いと、黒い板を画面上に貼り付けたように見えたため。
/// 切り欠きのない画面では黒いバーを敷かず、ステータスバーの文字が入れ替わったように背景を透過させて通常の文字色で描画する。
/// 次の通知へはテキストを上方向へスライドさせて切り替える。
final class StatusBarTickerView: UIView, UILargeContentViewerInteractionDelegate {
    /// レイヤーの描画基準時刻（`CACurrentMediaTime`）。テストでは差し替える。
    var mediaTime: () -> CFTimeInterval = AppDependencies.mediaTime
    /// タップされたときのコールバック。
    var onTap: (() -> Void)?
    /// 出現・消去アニメーションの時間。
    var animationDuration: TimeInterval = 0.35

    private(set) var cutout: StatusBarCutout
    private let capsule = UIView()
    private var content: ContentViews?
    /// 背景を展開・縮小するアニメーションの状態。背景のフレーム・角のradiusと、コンテンツの位置・不透明度を、UIKitと同じスプリングの進捗曲線から事前計算し、
    /// 同じタイムラインのキーフレームアニメーションとしてCore Animationに任せる。
    /// コンテンツは背景の子ビューであるため、背景をUIKitアニメーションで動かしながら毎フレーム位置を手動追従させると、その位置が画面に反映される頃には背景がさらに1フレーム進んでおり、
    /// 縦横ともにズレが生じる。また毎フレーム手動更新するとメインスレッド高負荷時にフレーム落ちが起き、UIKitのスプリングとも曲線がずれてしまう。
    private var motion: Motion?
    /// 背景の端に沿って追従させるコンテンツ。展開中に次の通知が来ると、切り替わる2つのコンテンツが同時に追従する。
    private var trackedContents: [ContentViews] = []
    /// 切り替えによってフェードアウト中の古いコンテンツ。切り替え途中に全体が閉じる場合も背景端へ追従させるために保持する。
    private var leavingContents: [ContentViews] = []
    /// 背景と連動して出現・消去するコンテンツ。不透明度も進捗に応じて変化させる。展開途中に差し替わった場合はnilにし、切り替え側のフェードに委ねる。
    private var fadingContent: ContentViews?
    private(set) var item: StatusBarTickerItem?
    private(set) var isExpanded = false
    /// 長押し拡大表示（Large Content Viewer）で閲覧中かどうか。この間は次の通知へ進めず消去もしない。
    private(set) var isHeldForLargeContent = false
    /// 表示中の通知のVoiceOver読み上げ用テキスト。
    var accessibilityText: String? { capsule.accessibilityLabel }

    /// 表示対象アカウントの設定。ウィンドウへの追加前に構築するケースがあるため、ウィンドウ経由ではなくこのプロパティから参照する。
    private let settings: AppSettings

    init(cutout: StatusBarCutout, settings: AppSettings) {
        self.settings = settings
        self.cutout = cutout
        super.init(frame: .zero)
        applyCutoutAppearance()
        capsule.clipsToBounds = true
        capsule.layer.cornerCurve = .continuous
        capsule.alpha = 0
        capsule.isAccessibilityElement = true
        capsule.accessibilityTraits = .button
        capsule.accessibilityHint = StatusBarTickerTexts.openHint
        capsule.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        // 文字をステータスバーの高さに収めるためDynamic Typeでの拡大はできない。タブバーと同様に、
        // 大きな文字サイズの設定時は長押しで拡大表示（Large Content Viewer）を出し、指を離すとタップ扱いとする。
        capsule.showsLargeContentViewer = true
        capsule.scalesLargeContentImage = true
        addInteraction(UILargeContentViewerInteraction(delegate: self))
        addSubview(capsule)
        AppDependencies.emojiImages.addListener(owner: self) { [weak self] _ in
            self?.content?.render()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setCutout(_ cutout: StatusBarCutout) {
        guard cutout != self.cutout else { return }
        self.cutout = cutout
        applyCutoutAppearance()
        setNeedsLayout()
    }

    /// Dynamic Islandとノッチの黒に合わせて文字とアイコンをダークモード色にする。切り欠きのない画面では背景を透過させて通常の文字色にする。
    private func applyCutoutAppearance() {
        if case .none = cutout {
            overrideUserInterfaceStyle = .unspecified
            capsule.backgroundColor = .clear
            // バーの上からスライドインし、上へ抜けて消える。iPhoneとiPadではバーの上は画面外だが、Macではタイトルバーの上に描かれて見えてしまうためクリップする。
            clipsToBounds = true
        } else {
            overrideUserInterfaceStyle = .dark
            capsule.backgroundColor = .black
            clipsToBounds = false
        }
    }

    /// `point`（このビューの座標）に対するヒットテスト結果を返す。表示中でかつ見えているカプセル領域内であればカプセルを返し、それ以外の領域は背後の画面へタッチを通すためnilを返す。
    /// 展開アニメーション中はmodel層のフレームがすでに展開後のサイズになっているため、描画中のpresentation layerのフレームで判定する。
    func tapTarget(at point: CGPoint) -> UIView? {
        let visible = capsule.layer.presentation()?.frame ?? capsule.frame
        guard isExpanded, visible.contains(point) else { return nil }
        return capsule
    }

    /// 通知を表示する。すでに表示中であればテキストを上へスライドさせて切り替える。
    /// 「視差効果を減らす」が有効な場合は、移動させずクロスフェードで切り替え、カプセルも展開せずにフェードインさせる。
    func show(_ item: StatusBarTickerItem, animated: Bool) {
        self.item = item
        let incoming = ContentViews(item: item, metrics: metrics, settings: settings)
        capsule.addSubview(incoming.left)
        capsule.addSubview(incoming.right)
        capsule.accessibilityLabel = incoming.accessibilityLabel
        capsule.largeContentTitle = incoming.accessibilityLabel
        capsule.largeContentImage = UIImage(systemName: NotificationAppearance(item.kind, favouriteIcon: settings.global.favouriteIcon).symbolName)
        let outgoing = content
        content = incoming
        let wasExpanded = isExpanded
        isExpanded = true
        guard animated else {
            outgoing?.removeFromSuperview()
            capsule.alpha = 1
            setNeedsLayout()
            layoutIfNeeded()
            return
        }
        let reducesMotion = UIAccessibility.isReduceMotionEnabled
        if wasExpanded, let motion {
            // 展開中に次の通知が来たら、新しいコンテンツも残りのアニメーションに合わせて背景端へ追従させ、上スライドはせずフェードで切り替える。
            // 上スライドの動きは、背景端に追従させる位置アニメーションと競合するため。
            layoutContent(incoming, in: expandedFrame)
            if tracksEdges {
                trackedContents.append(incoming)
                follow(incoming, along: motion)
            }
            fadingContent = nil
            startLeaving(outgoing)
            incoming.setAlpha(0)
            UIView.animate(withDuration: animationDuration * 0.6, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                incoming.setAlpha(1)
                outgoing?.setAlpha(0)
            } completion: { [weak self] _ in
                self?.finishLeaving(outgoing)
            }
            return
        }
        if wasExpanded {
            layoutContent(incoming, in: expandedFrame)
            let shift = reducesMotion ? 0 : metrics.height * 0.7
            incoming.offset(by: shift)
            incoming.setAlpha(0)
            startLeaving(outgoing)
            UIView.animate(withDuration: animationDuration, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                incoming.offset(by: -shift)
                incoming.setAlpha(1)
                outgoing?.offset(by: -shift)
                outgoing?.setAlpha(0)
            } completion: { [weak self] _ in
                self?.finishLeaving(outgoing)
            }
            return
        }
        // 消去完了済みなら古いコンテンツは残っていない。残っている場合は縮小中またはフェードアウト中のため、現在見えている不透明度からフェードアウトさせて切り替える。
        // 即座に取り除くと、古いコンテンツが1フレームで突然消えてしまうため。
        let outgoingAlpha = outgoing.map { CGFloat($0.left.layer.presentation()?.opacity ?? Float($0.left.alpha)) }
        startLeaving(outgoing)
        if reducesMotion {
            capsule.frame = expandedFrame
            layoutContent(incoming, in: expandedFrame)
            capsule.layer.cornerRadius = cornerRadius(for: expandedFrame)
            capsule.alpha = 0
            UIView.animate(withDuration: animationDuration, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.capsule.alpha = 1
            }
            if let outgoing, let outgoingAlpha {
                fadeOut(outgoing, from: outgoingAlpha)
            }
            return
        }
        // 切り欠きのサイズから展開する。コンテンツは背景の端と一緒に切り欠きの中から外へ現れる。切り欠きのない画面では上からスライドインする。
        // 縮小アニメーションの途中なら、現在描画中のフレームから再展開する。
        if motion == nil {
            setCapsule(frame: collapsedFrame, cornerRadius: cornerRadius(for: collapsedFrame))
        }
        capsule.alpha = 1
        layoutContent(incoming, in: expandedFrame)
        trackedContents = [incoming] + leavingContents
        fadingContent = incoming
        animateCapsule(to: expandedFrame, dampingRatio: 0.85, contentAlpha: { progress in min(max(progress / 0.25, 0), 1) }) {}
        if let outgoing, let outgoingAlpha {
            fadeOut(outgoing, from: outgoingAlpha)
        }
    }

    /// 退出するコンテンツを`alpha`から切り替えと同じ時間でフェードアウトさせて削除する。縮小時に付けていた不透明度アニメーションは外し、このフェードアウトに切り替える。
    private func fadeOut(_ content: ContentViews, from alpha: CGFloat) {
        for layer in [content.left.layer, content.right.layer] {
            layer.removeAnimation(forKey: Self.animationKeyPrefix + "opacity")
        }
        content.setAlpha(alpha)
        UIView.animate(withDuration: animationDuration * 0.6, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            content.setAlpha(0)
        } completion: { [weak self] _ in
            self?.finishLeaving(content)
        }
    }

    /// 切り欠きへ縮小して消去する。「視差効果を減らす」が有効な場合はその場でフェードアウトする。
    func hide(animated: Bool, completion: (() -> Void)? = nil) {
        guard isExpanded else {
            completion?()
            return
        }
        isExpanded = false
        item = nil
        let finished = { [weak self] in
            guard let self, !self.isExpanded else { return }
            self.capsule.alpha = 0
            self.content?.removeFromSuperview()
            self.content = nil
            self.removeLeavingContents()
            completion?()
        }
        guard animated else {
            finished()
            return
        }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: animationDuration, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.capsule.alpha = 0
            } completion: { _ in
                finished()
            }
            return
        }
        // コンテンツは背景の端と一緒に切り欠き内部へ収まる。不透明度はほぼ縮み切るまで保つ（Dynamic Islandと重なった部分は実機では見えないため）。
        // 切り替え途中の場合、退出中のコンテンツも背景端に追従させる。追従させないと縮む背景に取り残されて途中で切れてしまう。
        trackedContents = (content.map { [$0] } ?? []) + leavingContents
        fadingContent = content
        animateCapsule(to: collapsedFrame, dampingRatio: 1, contentAlpha: { progress in min(max((1 - progress) / 0.25, 0), 1) }) {
            finished()
        }
    }

    private func startLeaving(_ content: ContentViews?) {
        guard let content else { return }
        leavingContents.append(content)
    }

    private func finishLeaving(_ content: ContentViews?) {
        guard let content else { return }
        content.removeFromSuperview()
        leavingContents.removeAll { $0 === content }
        trackedContents.removeAll { $0 === content }
    }

    private func removeLeavingContents() {
        for content in leavingContents {
            content.removeFromSuperview()
            trackedContents.removeAll { $0 === content }
        }
        leavingContents = []
    }

    /// 背景の展開・縮小アニメーションにおける始点と終点のフレームおよび角のradius。途中参加するコンテンツのアニメーションを残り時間に合わせて生成するために保持する。
    /// 開始時刻は自前では保持せず、実際の描画開始時刻を`motionStartTime`から取得する。
    private struct Motion {
        let id: UUID
        let spring: UIKitSpring
        let fromFrame: CGRect
        let toFrame: CGRect
        let fromRadius: CGFloat
        let toRadius: CGFloat

        func frame(at progress: CGFloat) -> CGRect {
            CGRect(
                x: fromFrame.minX + (toFrame.minX - fromFrame.minX) * progress,
                y: fromFrame.minY + (toFrame.minY - fromFrame.minY) * progress,
                width: fromFrame.width + (toFrame.width - fromFrame.width) * progress,
                height: fromFrame.height + (toFrame.height - fromFrame.height) * progress
            )
        }

        func radius(at progress: CGFloat) -> CGFloat {
            max(fromRadius + (toRadius - fromRadius) * progress, 0)
        }
    }

    /// キーフレーム間隔。線形補間でも120Hz画面上でスプリング曲線と見分けがつかない細かさにする。
    private static let keyframeInterval: TimeInterval = 1.0 / 240
    private static let animationKeyPrefix = "statusBarTicker."

    /// 背景を現在描画中のフレームから`target`へUIKitと同じスプリングで動かす。コンテンツも同じタイムラインで背景端に追従させ、連動して出入りするコンテンツの不透明度も同じ進捗で計算する。
    private func animateCapsule(to target: CGRect, dampingRatio: CGFloat, contentAlpha: @escaping (CGFloat) -> CGFloat, completion: @escaping () -> Void) {
        // アニメーション中なら、現在描画中の位置で止めてから再始動する。
        let presentation = capsule.layer.presentation()
        let fromFrame = presentation?.frame ?? capsule.frame
        let fromRadius = presentation?.cornerRadius ?? capsule.layer.cornerRadius
        removeMotionAnimations()
        let spring = UIKitSpring.make(duration: animationDuration, dampingRatio: dampingRatio)
        let motion = Motion(
            id: UUID(),
            spring: spring,
            fromFrame: fromFrame,
            toFrame: target,
            fromRadius: fromRadius,
            toRadius: cornerRadius(for: target)
        )
        self.motion = motion
        let times = keyframeTimes(from: 0, to: spring.duration)
        let progresses = times.map { CGFloat(spring.progress(at: $0)) }

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.motion?.id == motion.id else { return }
            self.motion = nil
            self.trackedContents = []
            self.fadingContent = nil
            completion()
        }
        setCapsule(frame: target, cornerRadius: motion.toRadius)
        let frames = progresses.map(motion.frame(at:))
        addKeyframes(to: capsule.layer, keyPath: "position", values: frames.map { NSValue(cgPoint: CGPoint(x: $0.midX, y: $0.midY)) }, times: times, beginTime: nil)
        addKeyframes(to: capsule.layer, keyPath: "bounds", values: frames.map { NSValue(cgRect: CGRect(origin: .zero, size: $0.size)) }, times: times, beginTime: nil)
        addKeyframes(to: capsule.layer, keyPath: "cornerRadius", values: progresses.map { motion.radius(at: $0) }, times: times, beginTime: nil)
        if tracksEdges {
            for content in trackedContents {
                follow(content, along: motion)
            }
        }
        if let fadingContent {
            // 不透明度は1.0を基準とした加算アニメーションとして重ねる。切り替えによるフェードイン途中であればそのアニメーションを残したまま、背景に連動する分だけ減算する。
            // 置き換えてしまうと、フェードイン途中の不透明度が1フレームで1.0に飛んでしまう。
            fadingContent.setAlpha(1)
            for layer in [fadingContent.left.layer, fadingContent.right.layer] {
                addKeyframes(to: layer, keyPath: "opacity", values: progresses.map { Float(contentAlpha($0) - 1) }, times: times, beginTime: nil, additive: true)
            }
        }
        CATransaction.commit()
        #if DEBUG
        startTrace()
        #endif
    }

    /// コンテンツを`motion`の残り時間中、背景端から余白分だけ内側に沿わせる。完了時の位置をコンテンツのモデル値に設定する。
    private func follow(_ content: ContentViews, along motion: Motion) {
        // まだ描画が開始されていなければ、背景と同じ開始時刻から動かす。
        let startTime = motionStartTime
        let elapsed = startTime.map { max(mediaTime() - $0, 0) } ?? 0
        guard elapsed < motion.spring.duration else { return }
        let times = keyframeTimes(from: elapsed, to: motion.spring.duration)
        let placements = times.map { edgeFrames(content, visible: motion.frame(at: CGFloat(motion.spring.progress(at: $0)))) }
        guard let last = placements.last else { return }
        // 追従させるのはX座標のみとする。Y座標は、切り替えで上スライド中のコンテンツがそのまま現在の高さから続けて動けるよう、配置時の高さを維持する。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.left.layer.position.x = last.left.midX
        content.right.layer.position.x = last.right.midX
        let beginTime = startTime.map { $0 + elapsed }
        let shiftedTimes = times.map { $0 - elapsed }
        addKeyframes(to: content.left.layer, keyPath: "position.x", values: placements.map { $0.left.midX }, times: shiftedTimes, beginTime: beginTime)
        addKeyframes(to: content.right.layer, keyPath: "position.x", values: placements.map { $0.right.midX }, times: shiftedTimes, beginTime: beginTime)
        CATransaction.commit()
    }

    private func keyframeTimes(from start: TimeInterval, to end: TimeInterval) -> [TimeInterval] {
        let count = max(Int(((end - start) / Self.keyframeInterval).rounded(.up)), 1)
        return (0...count).map { start + (end - start) * Double($0) / Double(count) }
    }

    /// 背景アニメーションの実際の描画開始時刻。まだ描画されていなければnil。
    /// アニメーション追加後、描画前にメインスレッドがブロックされる（タップして通知タブへ遷移するときなど）と、追加時刻基準のアニメーションは停止時間分だけ進んだ状態から描画され、1フレームで飛んでしまう。
    /// そのため背景アニメーションは実際の描画開始時刻から開始し、途中参加するコンテンツのアニメーションもこの時刻に合わせる。
    private var motionStartTime: CFTimeInterval? {
        guard let animation = capsule.layer.animation(forKey: Self.animationKeyPrefix + "position"), animation.beginTime > 0 else { return nil }
        return capsule.layer.convertTime(animation.beginTime, to: nil)
    }

    /// `values`を`times`（`beginTime`からの経過時間）に配置したキーフレームアニメーションを追加する。モデル層の値は呼び出し前に目標値へ更新しておく。
    /// `beginTime`がnilなら描画開始時刻から再生する。
    /// `additive`がtrueならモデル層の値および他のアニメーションに加算する。
    private func addKeyframes(to layer: CALayer, keyPath: String, values: [Any], times: [TimeInterval], beginTime: CFTimeInterval?, additive: Bool = false) {
        guard let duration = times.last, duration > 0 else { return }
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0 / duration) }
        animation.calculationMode = .linear
        animation.isAdditive = additive
        animation.duration = duration
        if let beginTime {
            animation.beginTime = layer.convertTime(beginTime, from: nil)
        }
        animation.fillMode = .backwards
        layer.add(animation, forKey: Self.animationKeyPrefix + keyPath)
    }

    /// 背景および背景に追従するコンテンツのキーフレームアニメーションを停止する。
    /// コンテンツを上へスライドさせて切り替えている途中のUIKitアニメーションは残す。追従アニメーションはX座標のみのためスライドと競合しない。
    /// 上スライドを外して現在位置から動かし直すと、次フレーム描画前にメインスレッドが止まった際（タップで通知タブへ遷移するときなど）に経過分だけ1フレームで高さが戻ってしまう。
    private func removeMotionAnimations() {
        motion = nil
        for layer in [capsule.layer] + (trackedContents + leavingContents).flatMap({ [$0.left.layer, $0.right.layer] }) {
            for key in layer.animationKeys() ?? [] where key.hasPrefix(Self.animationKeyPrefix) {
                layer.removeAnimation(forKey: key)
            }
        }
    }

    private func setCapsule(frame: CGRect, cornerRadius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        capsule.frame = frame
        capsule.layer.cornerRadius = cornerRadius
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard isExpanded, motion == nil else { return }
        capsule.frame = expandedFrame
        capsule.layer.cornerRadius = cornerRadius(for: expandedFrame)
        if let content {
            layoutContent(content, in: expandedFrame)
        }
    }

    @objc private func tapped() {
        onTap?()
    }

    /// 拡大表示（Large Content Viewer）の対象判定も、タッチを受け付ける`tapTarget(at:)`と同じ基準で行う。
    /// 拡大表示を出している間は、閲覧が終わるまで次の通知へ進めない。
    func largeContentViewerInteraction(_ interaction: UILargeContentViewerInteraction, itemAt point: CGPoint) -> (any UILargeContentViewerItem)? {
        let target = tapTarget(at: point)
        isHeldForLargeContent = target != nil
        return target
    }

    func largeContentViewerInteraction(_ interaction: UILargeContentViewerInteraction, didEndOn item: (any UILargeContentViewerItem)?, at point: CGPoint) {
        isHeldForLargeContent = false
        guard item != nil, tapTarget(at: point) != nil else { return }
        onTap?()
    }

    // MARK: - 形

    private struct Metrics {
        let height: CGFloat
        let fontSize: CGFloat
        let avatarSide: CGFloat
        let thumbnailSide: CGFloat
        /// 通知種別のアイコンをアバターの右下にバッジとして重ねるかどうか。名前の前に並べると名前領域が狭くなる場合にtrueにする。
        let badgesSymbol: Bool

        /// 通知種別アイコンのポイントサイズ。
        var symbolPointSize: CGFloat {
            badgesSymbol ? avatarSide * 0.36 : fontSize
        }

        /// アイコン代わりに描画するカスタム絵文字を収める正方形の一辺の長さ。アバターに重ねるときは、対角線がバッジ円（アバターの0.62倍）に収まるサイズにする。
        var customReactionSide: CGFloat {
            badgesSymbol ? avatarSide * 0.42 : ceil(fontSize * 1.2)
        }

        /// アイコン代わりに描画するUnicode絵文字のフォントサイズ。アバターに重ねるときはアイコンと同じサイズだと小さすぎて判別できないため、バッジ円からはみ出さない最大サイズにする。
        var reactionPointSize: CGFloat {
            badgesSymbol ? avatarSide * 0.4 : fontSize
        }
    }

    private var metrics: Metrics {
        let badges = AppDependencies.tuning.value(of: TuningCatalog.statusBarTickerBadgesSymbol)
        return switch cutout {
        case .island(let rect, _): Metrics(height: rect.height, fontSize: 13, avatarSide: 20, thumbnailSide: 24, badgesSymbol: badges)
        case .notch(let rect): Metrics(height: rect.height, fontSize: 12, avatarSide: 18, thumbnailSide: 22, badgesSymbol: true)
        case .none(let height): Metrics(height: height, fontSize: 12, avatarSide: 15, thumbnailSide: 16, badgesSymbol: badges)
        }
    }

    /// 展開時のカプセルのフレーム。
    private var expandedFrame: CGRect {
        switch cutout {
        case .island(let rect, let sideMargin):
            CGRect(x: sideMargin, y: rect.minY, width: bounds.width - sideMargin * 2, height: rect.height)
        case .notch(let rect):
            CGRect(x: 0, y: 0, width: bounds.width, height: rect.maxY)
        case .none(let height):
            CGRect(x: 0, y: 0, width: bounds.width, height: height)
        }
    }

    private var collapsedFrame: CGRect {
        switch cutout {
        case .island(let rect, _), .notch(let rect): rect
        case .none(let height): CGRect(x: 0, y: -height, width: bounds.width, height: height)
        }
    }

    /// 通知アイコンの標準的な幅の中央値。
    private static let typicalSymbolWidth: CGFloat = 17

    private func cornerRadius(for frame: CGRect) -> CGFloat {
        switch cutout {
        case .island:
            capsule.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            return frame.height / 2
        case .notch:
            capsule.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            return 12
        case .none:
            capsule.layer.maskedCorners = []
            return 0
        }
    }

    /// コンテンツが背景の端に追従して動く形状かどうか。Dynamic Islandとノッチでは背景が切り欠きから左右へ展開する。
    private var tracksEdges: Bool {
        if case .none = cutout { return false }
        return true
    }

    /// 背景の左端から左コンテンツまでの余白と、右コンテンツから背景右端までの余白。
    /// Dynamic Island機種では、左余白はアイコン種別ごとに変えず、通知アイコン幅（13pt Semiboldで14〜20pt）の中央値が端の半円と同心になる値に固定する。
    /// 右余白は行末のフェードを端の半円内に収め、最小限のgapのみ確保する。
    private var edgePaddings: (leading: CGFloat, trailing: CGFloat) {
        switch cutout {
        case .island(let rect, _):
            return (rect.height / 2 - Self.typicalSymbolWidth / 2, SpacingScale.s1)
        case .notch: return (14, 14)
        case .none: return (0, 0)
        }
    }

    /// 背景が`visible`（このビュー座標）にあるときの、背景端から余白分だけ内側に配置されるコンテンツのフレーム（カプセル内座標）。
    /// 展開完了位置より外側へは出さない。画面端まで広げる形状でも、端が画面外へ抜けた位置でコンテンツは止まる。
    private func edgeFrames(_ content: ContentViews, visible: CGRect) -> (left: CGRect, right: CGRect) {
        let frame = expandedFrame
        let rects = contentRects(content, in: frame)
        var left = rects.left.offsetBy(dx: frame.minX, dy: frame.minY)
        var right = rects.right.offsetBy(dx: frame.minX, dy: frame.minY)
        let paddings = edgePaddings
        left.origin.x = max(visible.minX + paddings.leading, left.minX)
        right.origin.x = min(visible.maxX - paddings.trailing, right.maxX) - right.width
        return (left.offsetBy(dx: -visible.minX, dy: -visible.minY), right.offsetBy(dx: -visible.minX, dy: -visible.minY))
    }

    #if DEBUG
    /// `defaults write net.mizle.scia debug.statusBarTickerTrace -bool true`により、背景の展開・縮小中の毎フレーム、
    /// 描画中の背景フレームと左右コンテンツの位置・不透明度をdebugレベルでログ出力する。目視ではなく数値でアニメーションを検証するための機能。
    /// 値は描画に使われるpresentation layerから取得する。コンテンツ位置はこのビュー座標系で、左側は左端、右側は右端、Yは中央を出力し、targetは展開完了時の位置を示す。
    private func startTrace() {
        guard UserDefaults.standard.bool(forKey: "debug.statusBarTickerTrace"), traceLink == nil else { return }
        let link = CADisplayLink(target: TraceTarget { [weak self] in self?.traceRendered() ?? false }, selector: #selector(TraceTarget.tick(_:)))
        link.add(to: .main, forMode: .common)
        traceLink = link
    }

    /// 動いている間はtrueを返す。
    private func traceRendered() -> Bool {
        guard motion != nil else {
            traceLink = nil
            return false
        }
        // まだ一度も描画されていないレイヤーにはpresentation layerの値がない。モデル層の目標値で代用すると実際の描画と異なる値を出力してしまうため、そのフレームは出力しない。
        let contents = trackedContents + leavingContents
        guard let capsulePresentation = capsule.layer.presentation(),
              contents.allSatisfy({ $0.left.layer.presentation() != nil && $0.right.layer.presentation() != nil })
        else { return true }
        let visible = capsulePresentation.frame
        let frame = expandedFrame
        let parts = contents.enumerated().compactMap { index, content -> String? in
            guard let left = content.left.layer.presentation(), let right = content.right.layer.presentation() else { return nil }
            let leftFrame = left.frame.offsetBy(dx: visible.minX, dy: visible.minY)
            let rightFrame = right.frame.offsetBy(dx: visible.minX, dy: visible.minY)
            return String(format: "c%d L=%.2f Ly=%.2f La=%.2f R=%.2f Ry=%.2f Ra=%.2f", index, leftFrame.minX, leftFrame.midY, left.opacity, rightFrame.maxX, rightFrame.midY, right.opacity)
        }
        var target = ""
        if let content = trackedContents.last {
            let rects = contentRects(content, in: frame)
            target = String(format: "target L=%.2f R=%.2f y=%.2f", rects.left.minX + frame.minX, rects.right.maxX + frame.minX, rects.left.midY + frame.minY)
        }
        let line = String(format: "trace t=%.4f bg=%.2f..%.2f y=%.2f..%.2f ", mediaTime(), visible.minX, visible.maxX, visible.minY, visible.maxY) + parts.joined(separator: " ") + " " + target
        Self.traceLogger.debug("\(line, privacy: .public)")
        return true
    }

    private var traceLink: CADisplayLink?
    private static let traceLogger = SciaLog.logger(category: "statusBarTickerTrace")
    #endif

    /// 左右のコンテンツを配置する（カプセル内座標）。
    private func layoutContent(_ content: ContentViews, in frame: CGRect) {
        let rects = contentRects(content, in: frame)
        content.left.frame = rects.left
        content.right.frame = rects.right
    }

    /// 背景が`frame`にあるときの左右コンテンツのフレーム（カプセル内座標）。
    private func contentRects(_ content: ContentViews, in frame: CGRect) -> (left: CGRect, right: CGRect) {
        let gap: CGFloat = 8
        let left: CGRect
        let right: CGRect
        switch cutout {
        case .island(let rect, let sideMargin):
            // テキストはDynamic Islandと同じ高さに合わせ、カプセル端から余白分だけ内側に配置する。
            let paddings = edgePaddings
            let leading = sideMargin + paddings.leading
            let trailing = sideMargin + paddings.trailing
            let y = rect.minY - frame.minY
            left = CGRect(x: leading - frame.minX, y: y, width: rect.minX - gap - leading, height: rect.height)
            right = CGRect(x: rect.maxX + gap - frame.minX, y: y, width: bounds.width - trailing - rect.maxX - gap, height: rect.height)
        case .notch(let rect):
            // ノッチ機種では上端の画面角のradiusに文字が掛かるため、余白をやや広めに取る。
            let inset: CGFloat = 14
            left = CGRect(x: inset, y: 0, width: rect.minX - frame.minX - gap - inset, height: frame.height)
            right = CGRect(x: rect.maxX - frame.minX + gap, y: 0, width: frame.maxX - rect.maxX - gap - inset, height: frame.height)
        case .none:
            // 切り欠きで分断されないため、通知主のすぐ後ろに本文を続ける。名前が長い場合でも本文領域を最低半分は確保する。
            let inset: CGFloat = 16
            let available = frame.width - inset * 2 - gap
            let leftWidth = min(content.naturalLeftWidth, available / 2)
            left = CGRect(x: inset, y: 0, width: leftWidth, height: frame.height)
            right = CGRect(x: inset + leftWidth + gap, y: 0, width: available - leftWidth, height: frame.height)
        }
        return (left, right)
    }

    /// 1件の通知を構成するコンテンツビュー群。切り替え時に古い表示を残したまま新しい表示を重ねて動かすため、1セットとして保持する。
    @MainActor
    private final class ContentViews {
        let left = UIStackView()
        let right = UIStackView()
        let accessibilityLabel: String
        private let item: StatusBarTickerItem
        private let metrics: Metrics
        private let settings: AppSettings
        /// 収まらない名前と本文冒頭は「…」で省略せず、投稿のユーザー名と同じく行末をフェードさせる。
        private let nameLabel = FadingLabel()
        private let subjectLabel = FadingLabel()
        /// 絵文字リアクション通知でアイコン代わりに描画するカスタム絵文字ビューと、読み込み失敗時のフォールバックアイコン。その他の通知ではnil。
        private let reactionImage: (view: EmojiImageView, emoji: CustomEmoji, fallback: UIView)?

        init(item: StatusBarTickerItem, metrics: Metrics, settings: AppSettings) {
            self.item = item
            self.metrics = metrics
            self.settings = settings
            let appearance = NotificationAppearance(item.kind, favouriteIcon: settings.global.favouriteIcon)
            accessibilityLabel = item.accessibilityLabel(name: settings.userDisplays.display(of: item.account, in: settings).name)

            for stack in [left, right] {
                stack.axis = .horizontal
                stack.alignment = .center
                stack.spacing = 5
                stack.isUserInteractionEnabled = false
            }

            let makeSymbol = {
                let image = UIImageView(image: UIImage(
                    systemName: appearance.symbolName,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: metrics.symbolPointSize, weight: .semibold)
                ))
                image.tintColor = appearance.color
                return image
            }
            // リアクション絵文字は通知タイムラインの行と同様にアイコンの代わりに描画する。画像の中身は`render()`で設定する。
            // カスタム絵文字は固定サイズの正方形フレームに収めて描画し、画像URLがない場合や読み込み失敗時はシステムアイコンへフォールバックする。
            // ショートコード文字列や横長画像をそのまま出すと、狭い左側領域で名前の表示幅を圧迫し、アバターに重ねる円形バッジからもはみ出すため。VoiceOverではショートコードを読み上げる。
            let symbol: UIView
            switch item.reactionEmoji {
            case let emoji? where !emoji.isCustom:
                let label = UILabel()
                // scialint:disable:next fixed_font_size
                label.font = .systemFont(ofSize: metrics.reactionPointSize)
                label.text = emoji.name
                reactionImage = nil
                symbol = label
            case let emoji?:
                if let custom = emoji.customEmoji {
                    let container = UIView()
                    container.translatesAutoresizingMaskIntoConstraints = false
                    let side = metrics.customReactionSide
                    let fallback = makeSymbol()
                    let image = EmojiImageView(frame: .zero)
                    image.translatesAutoresizingMaskIntoConstraints = false
                    fallback.translatesAutoresizingMaskIntoConstraints = false
                    container.addSubview(image)
                    container.addSubview(fallback)
                    NSLayoutConstraint.activate([
                        container.widthAnchor.constraint(equalToConstant: side),
                        container.heightAnchor.constraint(equalToConstant: side),
                        image.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                        image.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                        image.topAnchor.constraint(equalTo: container.topAnchor),
                        image.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                        fallback.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                        fallback.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    ])
                    reactionImage = (image, custom, fallback)
                    symbol = container
                } else {
                    reactionImage = nil
                    symbol = makeSymbol()
                }
            case nil:
                reactionImage = nil
                symbol = makeSymbol()
            }
            symbol.setContentHuggingPriority(.required, for: .horizontal)
            symbol.setContentCompressionResistancePriority(.required, for: .horizontal)

            let avatar = AvatarView(store: AppDependencies.avatarImages)
            avatar.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                avatar.widthAnchor.constraint(equalToConstant: metrics.avatarSide),
                avatar.heightAnchor.constraint(equalToConstant: metrics.avatarSide),
            ])
            avatar.apply(AvatarView.Content(url: settings.userDisplays.display(of: item.account, in: settings).avatarStatic, appearance: settings.global.avatar, animates: false))
            if metrics.badgesSymbol {
                left.addArrangedSubview(Self.badged(avatar, with: symbol, side: metrics.avatarSide))
                // 右下にはみ出すアイコンの分を空ける。
                left.setCustomSpacing(7, after: left.arrangedSubviews[left.arrangedSubviews.count - 1])
            } else {
                left.addArrangedSubview(symbol)
                left.addArrangedSubview(avatar)
            }

            nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            left.addArrangedSubview(nameLabel)

            if case .media(let attachment, let isSensitive, _) = item.subject {
                right.addArrangedSubview(Self.thumbnail(of: attachment, isSensitive: isSensitive, side: metrics.thumbnailSide))
                // サムネイルを左に寄せるため、残りの幅をスペーサーで埋める。
                let spacer = UIView()
                spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
                right.addArrangedSubview(spacer)
            } else {
                subjectLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
                subjectLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                right.addArrangedSubview(subjectLabel)
            }
            render()
        }

        /// 名前と本文冒頭を描画する。カスタム絵文字の読み込み完了時にも再描画する。
        func render() {
            let fadeWidth = AppDependencies.tuning.value(of: TuningCatalog.statusBarTickerFadeWidth)
            nameLabel.fadeWidth = fadeWidth
            subjectLabel.fadeWidth = fadeWidth
            let animatedEmojis = settings.global.animatesCustomEmojis ? AppDependencies.emojiImages : nil
            nameLabel.emojiImages = animatedEmojis
            subjectLabel.emojiImages = animatedEmojis
            // 文字をステータスバーの高さに収めるためフォントサイズを固定する。大きな文字サイズ設定時は拡大表示（Large Content Viewer）で閲覧する。
            // scialint:disable:next fixed_font_size
            let font = UIFont.systemFont(ofSize: metrics.fontSize, weight: .semibold)
            let text = AccountLabelAppearance(AppearanceSource(settings: settings)).text
            let nameRenderer = RichTextRenderer(font: font, textColor: .label, settings: settings, text: text, emojiImages: AppDependencies.emojiImages)
            nameLabel.attributedText = nameRenderer.render(.plain(settings.userDisplays.display(of: item.account, in: settings).name, emojis: settings.userDisplays.display(of: item.account, in: settings).emojis))
            let subjectColor = UIColor.secondaryLabel
            var renderer = RichTextRenderer(
                // scialint:disable:next fixed_font_size
                font: .systemFont(ofSize: metrics.fontSize),
                textColor: subjectColor, settings: settings,
                text: text,
                emojiImages: AppDependencies.emojiImages
            )
            renderer.linkColor = subjectColor
            renderer.secondaryColor = subjectColor
            if let (view, emoji, fallback) = reactionImage {
                // 読み込み中は空けておき、失敗時はフォールバックアイコンを表示する。
                let store = AppDependencies.emojiImages
                let choice = store.choice(animates: settings.global.animatesCustomEmojis)
                let url = choice.url(of: emoji)
                let failed = store.hasFailed(url)
                view.stillImage = failed ? nil : store.image(for: url)
                view.animation = failed ? nil : choice.animationURL(of: emoji).flatMap { store.animation(for: $0) }
                fallback.isHidden = !failed
            }
            switch item.subject {
            case .text(let text):
                subjectLabel.attributedText = renderer.render(text)
            case .handle(let handle):
                subjectLabel.attributedText = renderer.render(.plain(handle, emojis: []))
            case .media, .none:
                subjectLabel.attributedText = nil
            }
        }

        /// 左側コンテンツを省略せずに並べた場合の必要幅。
        var naturalLeftWidth: CGFloat {
            let views = left.arrangedSubviews
            let widths = views.map { view in
                view is UILabel ? view.intrinsicContentSize.width : view.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
            }
            let spacings = views.dropLast().map { left.customSpacing(after: $0) == UIStackView.spacingUseDefault ? left.spacing : left.customSpacing(after: $0) }
            return ceil(widths.reduce(0, +) + spacings.reduce(0, +))
        }

        func offset(by dy: CGFloat) {
            left.center.y += dy
            right.center.y += dy
        }

        func setAlpha(_ alpha: CGFloat) {
            left.alpha = alpha
            right.alpha = alpha
        }

        func removeFromSuperview() {
            left.removeFromSuperview()
            right.removeFromSuperview()
        }

        /// アバターの右下に、背景円付きのアイコンバッジを重ねる。
        private static func badged(_ avatar: UIView, with symbol: UIView, side: CGFloat) -> UIView {
            let container = UIView()
            container.translatesAutoresizingMaskIntoConstraints = false
            let badge = UIView()
            let badgeSide = side * 0.62
            badge.backgroundColor = .systemBackground
            badge.layer.cornerRadius = badgeSide / 2
            badge.translatesAutoresizingMaskIntoConstraints = false
            symbol.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(avatar)
            container.addSubview(badge)
            badge.addSubview(symbol)
            NSLayoutConstraint.activate([
                container.widthAnchor.constraint(equalToConstant: side),
                container.heightAnchor.constraint(equalToConstant: side),
                avatar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                avatar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                badge.widthAnchor.constraint(equalToConstant: badgeSide),
                badge.heightAnchor.constraint(equalToConstant: badgeSide),
                badge.centerXAnchor.constraint(equalTo: container.trailingAnchor, constant: -1),
                badge.centerYAnchor.constraint(equalTo: container.bottomAnchor, constant: -1),
                symbol.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
                symbol.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            ])
            return container
        }

        private static func thumbnail(of attachment: MediaAttachment, isSensitive: Bool, side: CGFloat) -> UIView {
            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = side * 0.22
            imageView.layer.cornerCurve = .continuous
            imageView.backgroundColor = .secondarySystemFill
            imageView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                imageView.widthAnchor.constraint(equalToConstant: side),
                imageView.heightAnchor.constraint(equalToConstant: side),
            ])
            let store = AppDependencies.mediaImages
            if isSensitive {
                // 閲覧注意の画像はタイムラインと同様に中身を表示せず、ぼかし背景に非表示アイコンを重ねる。
                imageView.image = attachment.blurhash.flatMap { store.placeholder(for: $0, aspectRatio: 1) }
                let eye = UIImageView(image: UIImage(systemName: "eye.slash.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .semibold)))
                eye.tintColor = .white
                eye.translatesAutoresizingMaskIntoConstraints = false
                imageView.addSubview(eye)
                NSLayoutConstraint.activate([
                    eye.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
                    eye.centerYAnchor.constraint(equalTo: imageView.centerYAnchor),
                ])
                return imageView
            }
            guard let url = attachment.previewUrl else { return imageView }
            let request = MediaThumbnailRequest(url: url, maxPixelSize: Int((side * 3).rounded(.up)), purpose: .display)
            if let cached = store.cachedThumbnail(for: request) {
                imageView.image = cached
                return imageView
            }
            Task(.display) { [weak imageView] in
                guard let image = await store.shownThumbnail(for: request, while: { [weak imageView] in imageView != nil }, visible: { [weak imageView] in imageView?.isInVisibleHierarchy ?? false }), let imageView else { return }
                // プレースホルダーからアニメーションなしで切り替えず、タイムラインのサムネイルと同様にクロスフェードで表示する。
                UIView.transition(with: imageView, duration: 0.15, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    imageView.image = image
                }
            }
            return imageView
        }
    }
}

#if DEBUG
/// `CADisplayLink`はターゲットを強参照するため、ビューを強参照しないプロキシを挟む。ビューの解放またはアニメーション終了時に停止する。
@MainActor
private final class TraceTarget: NSObject {
    private let action: () -> Bool

    init(_ action: @escaping () -> Bool) {
        self.action = action
    }

    @objc func tick(_ link: CADisplayLink) {
        if !action() {
            link.invalidate()
        }
    }
}
#endif
