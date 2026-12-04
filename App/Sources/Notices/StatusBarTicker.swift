import os
import SciaCore
import UIKit

/// 届いた通知をステータスバーの位置に1件ずつ表示するティッカー。通知タブを開かなくてもリアクション等に気づけるようにする。
///
/// 表示中のみ、アプリの上に重ねたウィンドウでシステムのステータスバーを隠し、その領域に`StatusBarTickerView`を描画する。
/// システムのステータスバーはアプリの画面より前面に描画され、その上には描画できないため。
/// 非表示時はウィンドウを隠す。隠さないと、重ねたウィンドウ側がステータスバーのスタイルを決定してしまうため。
@MainActor
final class StatusBarTicker {
    /// 表示してよい状態かどうか。通知タブ表示中やビューア等で画面全体を覆っているときは表示しない。
    var canShow: () -> Bool = { true }
    /// タップされたときのコールバック。
    var onTap: () -> Void = {}

    /// 表示先のウィンドウシーン。セッション画面がウィンドウに載る前にインスタンス化するため、表示時に取得する。
    var scene: () -> UIWindowScene? = { nil }
    /// アプリ画面のルートビューコントローラー。ステータスバーを隠している間のセーフエリア維持に使う。
    var rootController: () -> UIViewController? = { nil }
    /// ステータスバー非表示中に、アプリ画面の上部セーフエリアへ補填している高さ。
    private var keptSafeAreaTop: CGFloat = 0
    /// 表示中にシステムステータスバーを隠すかどうか。Macではステータスバーは描画されずナビゲーションバー上に余白があるだけなので隠さない。
    /// 隠すとセーフエリアが即座に縮む一方、補填分の反映はアニメーションで遅れるため、表示のたびに画面が約20pt上へ跳ねてから戻ってしまう。
    private let hidesSystemStatusBar = !ProcessInfo.processInfo.isiOSAppOnMac
    private let tuning: TuningStore
    private var queue: StatusBarTickerQueue<StatusBarTickerItem>
    private var window: TickerWindow?
    private var windowSettings: WindowSettings?
    /// 表示対象アカウントの設定。オーバーレイウィンドウに適用する。
    private let settings: AppSettings
    /// 表示開始からの経過時間計測用ストップウォッチ。非表示時はnil。
    private var sinceShown: (@Sendable () -> Duration)?
    /// 表示時間およびデバッグ用ループの間隔を計測するクロック。
    private let clock: any Clock<Duration>
    private var advanceTask: Task<Void, Never>?
    /// ティッカー消去後、システムステータスバーの復帰完了を待つタスク。
    private var statusBarReturnTask: Task<Void, Never>?
    private let logger = SciaLog.logger(category: "statusBarTicker")

    init(settings: AppSettings, tuning: TuningStore = AppDependencies.tuning, clock: any Clock<Duration> = AppDependencies.clock) {
        self.settings = settings
        self.tuning = tuning
        self.clock = clock
        queue = StatusBarTickerQueue(timing: TuningCatalog.statusBarTickerTiming(in: tuning))
    }

    /// 表示中のティッカービュー。まだ一度も表示していなければnil。
    var tickerView: StatusBarTickerView? { window?.ticker }
    /// 重ねたウィンドウがステータスバーを隠しているか。
    var isHidingStatusBar: Bool { window?.host.hidesStatusBar ?? false }

    func receive(_ notification: MastodonNotification, verdict: FilterVerdict) {
        guard let item = StatusBarTickerItem(notification, verdict: verdict) else { return }
        receive(item)
    }

    func receive(_ item: StatusBarTickerItem) {
        guard canShowNow() else { return }
        queue.timing = TuningCatalog.statusBarTickerTiming(in: tuning)
        queue.enqueue(item)
        if sinceShown == nil {
            // ステータスバー復帰アニメーション中は、復帰完了を待ってから表示する。
            if statusBarReturnTask == nil {
                advance()
            }
        } else {
            // 表示中に新しい通知が届いたら、待機件数に応じて現在の1件の表示時間を再計算する。
            scheduleAdvance()
        }
    }

    /// 表示可否が変わった可能性があるタイミング（タブ切り替え時など）で呼ぶ。表示不可になっていれば待機中の通知ごと消去する。
    func reevaluate() {
        guard sinceShown != nil, !canShowNow() else { return }
        clear()
    }

    /// 表示可能な画面状態であり、かつ現在の画面の向きにステータスバーが存在するかを返す。
    /// 表示途中に横向きへ回転した際、縦向き用の切り欠き形状のまま画面上部を覆わないよう、表示中も向きを確認する。
    private func canShowNow() -> Bool {
        canShow() && currentCutout() != nil
    }

    /// 現在の画面の切り欠き形状。ステータスバーのない向きではnil。
    private func currentCutout() -> StatusBarCutout? {
        // iPadとMacではバーの高さをステータスバーの高さから算出するが、iPadでは表示中にステータスバーを隠していて高さが0になるため、表示開始時に計測した形状を維持する。
        // 表示中にiPadのウィンドウ幅を変更しても、待機中の通知を流し終えるまでは同じ形状を使い、次の表示開始時に再計測する。
        // 非表示にした後も縮小アニメーション完了まではステータスバーを隠したままのため、同じく開始時の形状を使う。
        if sinceShown != nil || window?.host.hidesStatusBar == true, let window, window.traitCollection.userInterfaceIdiom != .phone {
            return window.ticker.cutout
        }
        guard let scene = scene(), let reference = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else { return nil }
        return StatusBarCutout.current(in: reference)
    }

    /// 待機中の通知を破棄し、表示中のティッカーを消去する。
    func clear() {
        queue.removeAll()
        advanceTask?.cancel()
        advanceTask = nil
        dismiss()
    }

    private func advance() {
        guard canShowNow(), let next = queue.next() else {
            clear()
            return
        }
        guard let window = prepareWindow() else {
            clear()
            return
        }
        logger.info("show kind=\(next.kind.rawValue, privacy: .public) waiting=\(self.queue.waiting.count, privacy: .public)")
        let wasShowing = sinceShown != nil
        sinceShown = stopwatch(on: clock)
        window.ticker.animationDuration = tuning.value(of: TuningCatalog.statusBarTickerAnimationDuration)
        if !wasShowing {
            window.isHidden = false
        }
        // 縮小アニメーション中に次の通知が届いた場合は、ステータスバーが隠れたままなので再非表示にせず、セーフエリアの補填もそのまま維持する。
        // 隠している間はステータスバーの高さが0になるため、補填を再計算すると値が0になって画面が上へずれてしまう。
        if !window.host.hidesStatusBar, hidesSystemStatusBar {
            keepSafeArea(whileHiding: true, window: window)
            window.host.hidesStatusBar = true
            UIView.animate(withDuration: window.ticker.animationDuration * 0.5) {
                window.host.setNeedsStatusBarAppearanceUpdate()
            }
        }
        window.ticker.show(next, animated: true)
        UIAccessibility.post(notification: .announcement, argument: window.ticker.accessibilityText)
        scheduleAdvance()
    }

    private func scheduleAdvance() {
        guard let sinceShown else { return }
        advanceTask?.cancel()
        let duration = Duration.seconds(queue.displayDuration)
        let clock = clock
        advanceTask = Task(.withoutRequests) { [weak self] in
            // 表示中にビューアを開くなどして表示不可になったら即座に消す。画面遷移の入り口が多いため、各所にコールバックを仕込むより表示中だけポーリング監視するほうが漏れを防げる。
            // 長押しの拡大表示（Large Content Viewer）で閲覧中は、表示時間が過ぎても次へ進めず指を離すまで待つ。
            while true {
                let remaining = duration - sinceShown()
                let isHeld = self?.window?.ticker.isHeldForLargeContent ?? false
                if remaining <= .zero, !isHeld { break }
                try? await clock.sleep(for: remaining > .zero ? min(.milliseconds(200), remaining) : .milliseconds(200))
                guard !Task.isCancelled else { return }
                guard let self else { return }
                if !self.canShowNow() {
                    self.clear()
                    return
                }
            }
            self?.advance()
        }
    }

    /// 切り欠きのない画面（iPhone SE、iPad）では、ステータスバーを隠すとアプリ画面の上部セーフエリアがステータスバーの高さ分だけ縮み、画面全体が上へずれる。
    /// 非表示中は縮んだ分をセーフエリアに補填して画面位置を保つ。Dynamic Islandとノッチの機種ではステータスバーを隠してもセーフエリアは変わらない。
    private func keepSafeArea(whileHiding hiding: Bool, window: TickerWindow) {
        guard let root = rootController() else { return }
        root.additionalSafeAreaInsets.top -= keptSafeAreaTop
        keptSafeAreaTop = 0
        guard hiding, case .none = window.ticker.cutout else { return }
        keptSafeAreaTop = window.windowScene?.statusBarManager?.statusBarFrame.height ?? 0
        root.additionalSafeAreaInsets.top += keptSafeAreaTop
    }

    private func dismiss() {
        guard sinceShown != nil, let window else {
            sinceShown = nil
            return
        }
        sinceShown = nil
        window.ticker.hide(animated: true) { [weak self, weak window] in
            // 消去アニメーション中に次の通知が来て再表示が始まっていたら、ステータスバーもウィンドウも隠したままにする。
            guard let self, let window, self.sinceShown == nil else { return }
            self.restoreStatusBar(in: window)
        }
    }

    /// 消去完了後にシステムステータスバーを復帰させ、復帰完了後にウィンドウを隠す。復帰完了までに届いた通知は復帰後に表示する。
    /// ステータスバーの復帰アニメーション中に再び非表示にすると、システムは途中の不透明度からではなく1フレームで不透明に戻してからフェードアウトするため、消えるまでカプセルの上に重なって見えてしまう。
    /// 縮小アニメーション中に次の通知が来た場合も同じ状態になるため、縮小完了まではステータスバーを隠したままにする。
    private func restoreStatusBar(in window: TickerWindow) {
        guard hidesSystemStatusBar else {
            window.isHidden = true
            return
        }
        keepSafeArea(whileHiding: false, window: window)
        window.host.hidesStatusBar = false
        let duration = window.ticker.animationDuration
        UIView.animate(withDuration: duration) {
            window.host.setNeedsStatusBarAppearanceUpdate()
        }
        let clock = clock
        statusBarReturnTask = Task(.withoutRequests) { [weak self, weak window] in
            try? await clock.sleep(for: .seconds(duration))
            guard let self else { return }
            self.statusBarReturnTask = nil
            if !self.queue.waiting.isEmpty, self.canShowNow() {
                self.advance()
            } else {
                // 待機中に表示不可になったら（ビューアを開いたときなど）、待機中の通知を破棄してウィンドウを隠す。
                // 表示したままにすると、重ねたウィンドウ側がステータスバーのスタイルを決定してしまうため。
                self.queue.removeAll()
                window?.isHidden = true
            }
        }
    }

    #if DEBUG
    private var loopTask: Task<Void, Never>?

    /// デバッグループで通知を表示し続けているかどうか。デバッグメニューのチェックマークに使う。
    var isLooping: Bool { loopTask != nil }

    /// デバッグメニューの「ステータスバーの通知を出し続ける」用。有効な間、`items`を順に1件ずつ出現・表示・消去のサイクルで流す。
    /// 前の1件が消え終わってから少し間隔を空けて次を出し、毎回カプセルが展開する動きから確認できるようにする。
    func setLooping(_ isOn: Bool, items: [StatusBarTickerItem]) {
        loopTask?.cancel()
        loopTask = nil
        guard isOn, !items.isEmpty else { return }
        let clock = clock
        loopTask = Task(.withoutRequests) { [weak self] in
            var index = 0
            while !Task.isCancelled {
                while let self, !Task.isCancelled, self.sinceShown != nil || self.window?.isHidden == false {
                    try? await clock.sleep(for: .milliseconds(50))
                }
                try? await clock.sleep(for: .seconds(0.8))
                guard !Task.isCancelled, let self else { return }
                // バックグラウンドでは表示しない。実際の通知はストリーミング停止により届かないが、サンプルループは停止せず出し続けようとするため。
                guard self.scene()?.activationState == .foregroundActive else { continue }
                let item = items[index % items.count]
                index += 1
                self.receive(item.with(id: "loop-\(index)"))
                // 表示開始後に表示中状態へ移行するのを待つ。通知タブ閲覧中などで表示できなかった場合も、ここで待機間隔を空ける。
                try? await clock.sleep(for: .milliseconds(200))
            }
        }
    }
    #endif

    /// オーバーレイウィンドウを用意し、現在の画面の切り欠き形状を適用する。ステータスバーのない向きではnil。
    private func prepareWindow() -> TickerWindow? {
        guard let scene = scene(), let cutout = currentCutout() else { return nil }
        if let window {
            window.ticker.setCutout(cutout)
            return window
        }
        let window = TickerWindow(windowScene: scene, cutout: cutout, settings: settings)
        let windowSettings = WindowSettings(window: window, followsTint: false)
        windowSettings.use(settings)
        self.windowSettings = windowSettings
        window.ticker.onTap = { [weak self] in
            self?.onTap()
        }
        // ポーリング間隔を待たず、回転が始まった時点で即座に消去判定を行う。
        window.host.onVerticalSizeClassChange = { [weak self] in
            self?.reevaluate()
        }
        self.window = window
        return window
    }
}

/// 通知を表示するときだけ可視化するオーバーレイウィンドウ。カプセル以外の領域のタッチは背後のウィンドウへ透過させる。
private final class TickerWindow: UIWindow {
    let host: TickerHostController
    var ticker: StatusBarTickerView { host.ticker }

    init(windowScene: UIWindowScene, cutout: StatusBarCutout, settings: AppSettings) {
        host = TickerHostController(ticker: StatusBarTickerView(cutout: cutout, settings: settings))
        super.init(windowScene: windowScene)
        windowLevel = .statusBar
        backgroundColor = .clear
        rootViewController = host
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        ticker.tapTarget(at: convert(point, to: ticker))
    }
}

/// オーバーレイウィンドウのルートビューコントローラー。表示中のみシステムステータスバーを隠す。
private final class TickerHostController: UIViewController {
    let ticker: StatusBarTickerView
    var hidesStatusBar = false
    /// 画面の回転等により縦横サイズクラスが変化し、ステータスバーの有無が変わった可能性があるときに呼ばれる。
    var onVerticalSizeClassChange: () -> Void = {}

    init(ticker: StatusBarTickerView) {
        self.ticker = ticker
        super.init(nibName: nil, bundle: nil)
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _) in
            self.onVerticalSizeClassChange()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { hidesStatusBar }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    override func loadView() {
        let view = UIView()
        view.backgroundColor = .clear
        ticker.frame = view.bounds
        ticker.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(ticker)
        self.view = view
    }
}
