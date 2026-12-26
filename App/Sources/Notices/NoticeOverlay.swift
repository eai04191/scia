import SciaCore
import UIKit

/// ウィンドウに重ねるアプリ内通知チップのオーバーレイ。画面ごとではなくウィンドウに1つだけ配置し、画面遷移してもその場に残す。
/// 仕様はdocs/notices.mdの「置き場所」にある。
///
/// 列は最前面の画面（`NoticeScreen`）が上から占有している領域のすぐ下に配置する。最前面の画面は、ウィンドウのルートビューコントローラーから、
/// コンテナ（タブ、ナビゲーション）は表示中の子へ、モーダル表示画面は配置を決める画面（ビューア）へ、それぞれ辿って特定する。
///
/// ウィンドウ内ではルート画面のすぐ上に配置し、シートやアラートはその上に重なって列を覆う。ビューアや、中で起きたことを知らせるシート（設定の画面など）を開いている間だけ、その上へ移動する。
final class NoticeOverlay: UIView {
    let notices: NoticeCenter
    let column = NoticeColumnView()
    private let tuning: TuningStore
    private let sideMargin: CGFloat = 16
    /// 常駐のアプリ内通知。前面の画面固有のものと、アプリ全体のものを統合して保持する。
    private var persistentNotices = PersistentNotices()
    /// 画面遷移アニメーションに追従している間はtrue。スクロール等による毎フレームの再配置リクエストは遷移完了まで見送る。
    private var isFollowingTransition = false
    /// 列を上に残したまま閉じているシート。閉じ終えるか、閉じるのをやめるまで、列の位置を変えない。
    private weak var closingSheet: UIViewController?
    /// 最後に計算した列の上端位置。指を離したときにこの位置へ移動する。
    private var placedTop: CGFloat?
    /// 上スワイプで閉じた常駐アプリ内通知と、その時点で保持していた常駐通知のID一覧。
    /// 文言や種類が変わるか新しい通知が追加されるまで再表示しない。進捗が変わっただけでは再表示しない。
    private var dismissedPersistent: (notice: Notice, ids: Set<String>)?

    /// 再配置時のアニメーション方法。
    enum Movement {
        /// 呼び出し元のアニメーションコンテキストに委ねる。アニメーション中でなければ即座に配置する。毎フレーム再配置する場合（pull to refreshやビューアのスワイプ時）に使う。
        case inherited
        /// 指定した時間をかけてアニメーションさせる（タブの切り替え時など）。
        case animated(TimeInterval)
    }

    init(notices: NoticeCenter, tuning: TuningStore = AppDependencies.tuning) {
        self.notices = notices
        self.tuning = tuning
        super.init(frame: .zero)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        column.onHoldChange = { [weak self] in self?.holdDidChange() }
        column.stack.onDismissPersistent = { [weak self] notice in
            guard let self else { return }
            dismissedPersistent = (notice, Set(persistentNotices.ids))
        }
        addSubview(column)
        notices.register(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: 配置・登録

    /// `window`にオーバーレイを配置する。既存のオーバーレイがあれば取り除く。
    @discardableResult
    static func install(in window: UIWindow, center: NoticeCenter, tuning: TuningStore = AppDependencies.tuning) -> NoticeOverlay {
        remove(from: window)
        let overlay = NoticeOverlay(notices: center, tuning: tuning)
        overlay.frame = window.bounds
        window.addSubview(overlay)
        overlay.reauthenticationDidChange()
        overlay.update()
        return overlay
    }

    static func remove(from window: UIWindow) {
        for overlay in window.subviews.compactMap({ $0 as? NoticeOverlay }) {
            overlay.removeFromSuperview()
        }
    }

    /// `window`に配置されているオーバーレイを返す。
    static func installed(in window: UIWindow?) -> NoticeOverlay? {
        window?.subviews.lazy.compactMap { $0 as? NoticeOverlay }.first
    }

    /// ウィンドウの最前面へ移動する。ビューアを開いたときと、ビューアを閉じるトランジションを最前面レイヤーで開始したときに呼ぶ。
    func bringToFront() {
        superview?.bringSubviewToFront(self)
    }

    /// ビューアを閉じ終えたらルートビューのすぐ上へ戻し、背後にあるシート（アプリ内Safariなど）が再び列を覆うようにする。
    /// 列を上に出す画面がほかに開いている場合は、その上に出したままにする。
    func returnBelowPresentations() {
        guard let window, let root = window.rootViewController?.viewIfLoaded else { return }
        var current = window.rootViewController
        while let next = current?.presentedViewController {
            if !next.isBeingDismissed, next is any NoticeScreen || Self.embeddedScreen(in: next) != nil { return }
            current = next
        }
        var base: UIView = root
        while let parent = base.superview, parent !== window {
            base = parent
        }
        guard base.superview === window else { return }
        window.insertSubview(self, aboveSubview: base)
    }

    // MARK: シートの上へ出す

    /// シートか、シートの中の1画面が出たら呼ぶ。列をシートの上へ出し、その画面が決める位置に置く。
    func raiseAboveSheet() {
        bringToFront()
        update()
    }

    /// `raiseAboveSheet()`を呼んだ画面が離れたら呼ぶ。列をシートの下へ戻し、後ろの画面が決める位置に置く。
    func returnBelowSheet() {
        returnBelowPresentations()
        update()
    }

    /// `raiseAboveSheet()`を呼んだシートを閉じ始めたら呼ぶ。読んでいるチップがシートの後ろに隠れたり、閉じるのをやめたときに動いたりしないよう、閉じ終えるまで、列をシートの上の見えている位置に残す。
    func stayAbove(closing sheet: UIViewController) {
        closingSheet = sheet
    }

    /// `stayAbove(closing:)`で列を残したシートを閉じ終えたら呼ぶ。列をシートの下へ戻し、見えている位置から、後ろの画面が決める位置へ動かす。
    func returnBelowClosedSheet() {
        returnBelowPresentations()
        follow(nil)
    }

    /// `raiseAboveSheet()`を呼んだシートを閉じ始めたら呼ぶ。閉じる途中のシートの上にチップが浮いたままにならないよう、すぐシートの下へ戻す。閉じるのをやめたら、上へ出し直す。
    func returnBelowClosingSheet(along coordinator: (any UIViewControllerTransitionCoordinator)?) {
        returnBelowSheet()
        coordinator?.animate(alongsideTransition: nil) { [weak self] context in
            if context.isCancelled { self?.raiseAboveSheet() }
        }
    }

    /// `raiseAboveSheet()`を呼んだ1画面から、シートの中で前の画面へ戻り始めたら呼ぶ。戻ると列はシートの下に隠れるので、戻り終えたところで1フレームで消えないよう、位置を変えずに画面と一緒に薄くする。
    /// シートのほうが列を上に出したままにする（設定の画面）なら、前の画面でも見えるので薄くしない。
    func fadeOutLeavingEmbeddedScreen(along coordinator: (any UIViewControllerTransitionCoordinator)?) {
        guard let coordinator, !(window?.rootViewController?.frontmostPresented is any NoticeScreen) else { return }
        isFollowingTransition = true
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.alpha = 0
        }, completion: { [weak self] context in
            guard let self else { return }
            isFollowingTransition = false
            if context.isCancelled {
                update()
            } else {
                returnBelowSheet()
            }
            alpha = 1
        })
    }

    // MARK: 前面の画面

    /// コンテナビューコントローラーのうち最前面に表示されている子。コンテナでなければnil。
    static func frontChild(of viewController: UIViewController) -> UIViewController? {
        switch viewController {
        case let navigation as UINavigationController: navigation.topViewController
        case let tabs as UITabBarController: tabs.selectedViewController
        case let container as TabContainerViewController: container.current
        case let container as InAppBrowserDockContainer: container.content
        default: nil
        }
    }

    /// 最前面の画面から配置情報を取得する。ルートからコンテナを辿った画面に、モーダル表示された`NoticeScreen`があればその配置で上書きする。
    private func placement() -> NoticePlacement? {
        guard let root = window?.rootViewController else { return nil }
        var base = root
        while let child = Self.frontChild(of: base) {
            base = child
        }
        var placement = (base as? any NoticeScreen)?.noticePlacement(below: 0) ?? NoticePlacement(top: Self.defaultTop(of: base))
        var current = root
        while let next = current.presentedViewController, !next.isBeingDismissed {
            if let screen = (next as? any NoticeScreen) ?? Self.embeddedScreen(in: next) {
                placement = screen.noticePlacement(below: placement.top)
            }
            current = next
        }
        return placement
    }

    /// `viewController`内に埋め込まれて表示中の`EmbeddedNoticeScreen`を探す。なければnil。
    private static func embeddedScreen(in viewController: UIViewController) -> (any EmbeddedNoticeScreen)? {
        if let screen = viewController as? any EmbeddedNoticeScreen, screen.viewIfLoaded?.window != nil { return screen }
        for child in viewController.children.reversed() {
            if let screen = embeddedScreen(in: child) { return screen }
        }
        return nil
    }

    /// 配置を指定しない画面では、上部セーフエリア（ナビゲーションバーを含む）のすぐ下に配置する。
    static func defaultTop(of viewController: UIViewController) -> CGFloat {
        guard let view = viewController.viewIfLoaded else { return 0 }
        // ルートビューがスクロールビュー（UITableViewControllerなど）の場合は座標がスクロール量分ずれるため、bounds.minYを基準に計算する。
        return view.convert(CGPoint(x: 0, y: view.bounds.minY + view.safeAreaInsets.top + 8), to: nil).y
    }

    private func context(for placement: NoticePlacement) -> NoticeContext {
        NoticeContext(viewer: placement.viewer, window: window)
    }

    // MARK: レイアウト更新

    /// 前面の画面またはその状態が変わったときに呼び、表示内容を更新して列を新しい位置へ移動する。
    func update(_ movement: Movement = .inherited) {
        guard let placement = placement() else { return }
        applyTuning()
        refreshContent(placement)
        column.setChromeHidden(placement.hidesChrome, animated: true)
        column.stack.screenAlpha = placement.screenAlpha
        if case .inherited = movement, isFollowingTransition || closingSheet?.isBeingDismissed == true { return }
        move(toTop: placement.top, movement)
    }

    /// 画面遷移トランジションに相乗りし、遷移元から遷移先の位置へ同じ進行度で移動する。スワイプバックの途中は指に追従し、中断時は元の位置へ戻る。
    /// トランジションコーディネーターがない場合は、タブ切り替えと同様に短いアニメーションで移動する。
    func follow(_ coordinator: (any UIViewControllerTransitionCoordinator)?) {
        let duration = tuning.value(of: TuningCatalog.noticeAnimationDuration)
        guard let coordinator else {
            update(.animated(duration))
            return
        }
        // 遷移アニメーション開始前にも遷移先画面のレイアウト更新から再配置が要求される。そこで更新すると遷移前に遷移先位置へ飛んでしまうため、この時点で見送る。
        isFollowingTransition = true
        let started = coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.moveAlongTransition()
        }, completion: { [weak self] _ in
            guard let self else { return }
            isFollowingTransition = false
            // 遷移をキャンセルした際、アニメーション上は元の位置に戻って見えるがモデル値は遷移先のまま残るため、戻った画面の位置で再配置する。
            update(.inherited)
        })
        if !started {
            isFollowingTransition = false
            update(.animated(duration))
        }
    }

    /// トランジションアニメーション内で遷移先画面の位置へ移動する。イージングはトランジション側に委ねる。
    private func moveAlongTransition() {
        guard let placement = placement() else { return }
        move(toTop: placement.top, .inherited)
    }

    private func columnFrame(top: CGFloat) -> CGRect {
        let insets = window?.safeAreaInsets ?? .zero
        let width = max(bounds.width - insets.left - insets.right - sideMargin * 2, 0)
        return CGRect(x: insets.left + sideMargin, y: top, width: width, height: column.height(forWidth: width))
    }

    private func move(toTop top: CGFloat, _ movement: Movement) {
        placedTop = top
        // タッチ中は選択しようとしているチップが動いて逃げないよう位置を固定し、離したあとに移動する。
        guard !column.isHeld else { return }
        let frame = columnFrame(top: top)
        guard column.frame != frame else { return }
        switch movement {
        case .inherited:
            setColumnFrame(frame)
        case .animated(let duration):
            // 「視差効果を減らす」が有効な場合は、アニメーションせずに位置を更新する。
            guard window != nil, !UIAccessibility.isReduceMotionEnabled else {
                setColumnFrame(frame)
                return
            }
            UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                self.setColumnFrame(frame)
            }
        }
    }

    /// サイズが変わった際、位置アニメーションに遅れて文言が途切れないよう、内部レイアウトは即座に更新する。
    private func setColumnFrame(_ frame: CGRect) {
        if column.bounds.size != frame.size {
            UIView.performWithoutAnimation {
                column.bounds.size = frame.size
                column.layoutIfNeeded()
            }
        }
        column.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    private func holdDidChange() {
        if column.isHeld {
            // アニメーション中なら、現在見えている位置で止める。model層のcenterはアニメーション終了位置を指しているためpresentation layerを使う。
            // 静止中は現在のcenterのまま留める。静止中の`presentation()`は前回描画確定時の値を返すため、アニメーションなしで再配置した直後に触れると古い位置へ飛んでしまう。
            let isMoving = column.layer.animationKeys()?.isEmpty == false
            let shown = isMoving ? column.layer.presentation()?.position ?? column.center : column.center
            column.layer.removeAllAnimations()
            column.center = shown
        } else if let placedTop {
            move(toTop: placedTop, .animated(tuning.value(of: TuningCatalog.noticeAnimationDuration)))
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        update()
    }

    // MARK: コンテンツ

    /// アプリ全体の常駐通知が更新されたときに呼ぶ。チップ表示時は前面画面の現在位置に配置する。
    func contentDidChange() {
        update()
    }

    func reauthenticationDidChange() {
        column.animationDuration = tuning.value(of: TuningCatalog.noticeAnimationDuration)
        column.setReauthentication(notices.reauthentication, animated: window != nil)
        // 再ログインバナーの表示・非表示で列の高さが変わる。
        if let placedTop, !column.isHeld {
            setColumnFrame(columnFrame(top: placedTop))
        }
    }

    /// 常駐チップとして表示する1件を再選定する。状態が変わるたびに内容生成クロージャーを再評価し、表示内容が同じなら再描画しない。
    private func refreshContent(_ placement: NoticePlacement) {
        let context = context(for: placement)
        persistentNotices.set(placement.screenNotice, in: .screen)
        // 通知ソースが解除されたスロットのチップも消去するため、画面固有以外のすべてのスロットを再評価する。
        for slot in PersistentNotices.Slot.allCases where slot != .screen {
            persistentNotices.set(notices.persistentNotice(in: slot, context: context), in: slot)
        }
        var notice = persistentNotices.chipNotice(showAll: showAll(from: context))
        if let dismissed = dismissedPersistent {
            // 一度閉じられた後でも、新しい常駐通知が追加されたら再表示する。
            if let shown = notice, Self.staysDismissed(shown, dismissed: dismissed.notice), Set(persistentNotices.ids).isSubset(of: dismissed.ids) {
                notice = nil
            } else {
                dismissedPersistent = nil
            }
        }
        column.stack.setPersistent(notice, belongsToScreen: persistentNotices.chosenSlot == .screen)
    }

    /// 閉じたものと同じ通知であり、進捗以外に変化がないかを判定する。
    private static func staysDismissed(_ notice: Notice, dismissed: Notice) -> Bool {
        notice.id == dismissed.id && notice.kind == dismissed.kind && notice.title == dismissed.title && notice.additionalCount == dismissed.additionalCount
            && (notice.valueIsProgress || notice.value == dismissed.value)
    }

    private func applyTuning() {
        column.animationDuration = tuning.value(of: TuningCatalog.noticeAnimationDuration)
        column.stack.dismissDistance = tuning.value(of: TuningCatalog.noticeDismissDistance)
        column.stack.dismissVelocity = tuning.value(of: TuningCatalog.noticeDismissVelocity)
    }

    private func showAll(from context: NoticeContext) -> (@MainActor () -> Void)? {
        guard let show = notices.showOperationStatus else { return nil }
        return {
            guard let presenter = context.presenter else { return }
            show(presenter)
        }
    }

    /// 数秒で消える一時的なチップを表示する。内容は表示時点の前面画面の状態から一度だけ生成する。
    func showTransient(_ content: @MainActor (NoticeContext) -> Notice, duration: TimeInterval, replacing slot: PersistentNotices.Slot?) {
        guard let placement = placement() else { return }
        applyTuning()
        let context = context(for: placement)
        let notice = content(context)
        // 新しい通知が表示されたら、スワイプで閉じた常駐通知の再表示抑制も解除する。
        dismissedPersistent = nil
        // 置き換え対象の常駐チップがこの通知で消える場合は、同じ位置で差し替える。ほかに常駐通知が残っていれば、その後に再表示する。
        var replacingID: String?
        if let slot, let shown = column.stack.persistentNotice, persistentNotices.chosenSlot == slot,
           notices.persistentNotice(in: slot, context: context) == nil {
            replacingID = shown.id
            persistentNotices.set(nil, in: slot)
        }
        column.stack.showTransient(notice, duration: duration, replacingPersistent: replacingID)
        update()
    }

    // MARK: ヒットテスト

    /// 列の領域のみタッチを受け付け、それ以外は背後の画面へ透過させる。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled else { return nil }
        return column.hitTest(convert(point, to: column), with: event)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        hitTest(point, with: event) != nil
    }
}

/// ナビゲーション遷移時に、チップの列を遷移元から遷移先の位置へトランジションと同期して移動させるデリゲート。
@MainActor
final class NoticeNavigationDelegate: NSObject, UINavigationControllerDelegate {
    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        // トランジションアニメーションがない場合は、遷移先画面のレイアウト完了後に配置する（レイアウト前はセーフエリアが確定していないため）。
        guard let coordinator = navigationController.transitionCoordinator else { return }
        navigationController.noticeOverlay?.follow(coordinator)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        guard !animated else { return }
        navigationController.noticeOverlay?.follow(nil)
    }
}

extension UIViewController {
    /// この画面のウィンドウに配置されている`NoticeOverlay`。ウィンドウに追加される前はnil。
    var noticeOverlay: NoticeOverlay? {
        NoticeOverlay.installed(in: viewIfLoaded?.window)
    }
}
