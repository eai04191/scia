import os
import SciaCore
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// メニューを開いている間と閉じたあとに、メニューを出した画面に知らせること。コンテキストメニューと同じものを呼ぶ。
@MainActor
struct MenuLifecycle {
    var willShow: () -> Void = {}
    var willEnd: () -> Void = {}
    var didHide: () -> Void = {}
}

extension ObjectEntity {
    /// `view`のウィンドウに開いたアカウントの設定で、`trigger`に主な操作を選んでいるか。
    @MainActor
    func performsPrimary(_ trigger: ObjectTrigger, in view: UIView) -> Bool {
        performsPrimary(trigger, settings: view.traitCollection.appSettings)
    }
}

/// 選択された対象。各部品はタップと長押しをこれに渡す。項目種別の異なる対象を同じコンポーネントで扱えるよう、型消去して保持する。
@MainActor
protocol ObjectActionTarget {
    /// メニュー。設定の並びで組む。出す項目がなければnil。
    func menu() -> UIMenu?
    /// タップを受けるか。主な操作がいま行えない部品（スレッドの中心の投稿、投稿のない通知）は、タップに主な操作を設定していれば、従来どおり選択できないままにする。
    var acceptsTap: Bool { get }
    /// 長押しにメニュー以外を選び、この部品で行えるか。行えなければ、メニューを出す。決まりはdocs/object-actions.mdの「長押しで項目を行う」にある。
    func performsLongPress() -> Bool
    /// `trigger`に選んだ操作を行う。`view`は選択した部品、`point`はその座標で、メニューはそこに出す。
    func perform(_ trigger: ObjectTrigger, in view: UIView, at point: CGPoint)
    var lifecycle: MenuLifecycle { get }
}

/// 選択された対象と、その主な操作の処理と、メニューの組み方。決まりはdocs/object-actions.mdの「項目を行う」にある。
/// タップや長押しに割り当てた1項目をどう行うかは、SciaCoreで組んだメニューのツリーを見て決める（`MenuItemOutcome`）。
@MainActor
struct ObjectTarget<Item: ObjectActionItem & MenuItemPresentable, Command>: ObjectActionTarget {
    let entity: ObjectEntity<Item>
    var settings: AppSettings
    /// 主な操作がいま行えるか。
    var primaryIsAvailable = true
    /// 主な操作。今のタップの処理で行う。メニューの項目を組んで行うと、開く動きの起点などがタップと違うため。選択した部品を渡す。
    let primary: (UIView) -> Void
    /// 渡した並びでメニューを組む。nilなら設定の並びで組む。出す項目がなければnil。
    let buildMenu: (MenuLayout<Item>.Groups?) -> BuiltMenu<Command>?
    let lifecycle: MenuLifecycle
    /// 使えない項目を選んだことを、数秒で消えるチップで知らせる。
    let notify: (Notice) -> Void
    /// 「アクションバーを開く」で、投稿の下のアクションバーを開閉する。選択した部品を渡し、開閉したらアニメーション完了までの秒数を、しなければnilを返す。アクションバーを出せない部品（引用のカード、通知）ではnil。
    var openActionBar: ((UIView) -> TimeInterval?)?

    private var actions: ObjectActions<Item> {
        settings[keyPath: entity.actions]
    }

    func menu() -> UIMenu? {
        buildMenu(nil)?.menu
    }

    var acceptsTap: Bool {
        !actions.performsPrimary(.tap) || primaryIsAvailable
    }

    func performsLongPress() -> Bool {
        switch actions.longPress {
        case .menu:
            return false
        case .actionBar:
            return openActionBar != nil
        case .item(let item):
            if item == Item.primaryItem { return primaryIsAvailable }
            return MenuItemOutcome(singleItemMenu: buildMenu(.single(item))?.root).isAvailable
        }
    }

    func perform(_ trigger: ObjectTrigger, in view: UIView, at point: CGPoint) {
        perform(action: actions[trigger], in: view, at: point, trigger: trigger)
    }

    /// 選んだ操作を行う。タップと長押しに割り当てた操作と、投稿のスワイプのボタンで使う。スワイプのボタンでは`trigger`を渡さない。
    func perform(action: ObjectAction<Item>, in view: UIView, at point: CGPoint, trigger: ObjectTrigger? = nil) {
        switch action {
        case .menu:
            guard let menu = menu() else { return }
            TapMenuPresenter.shared.present(menu, in: view, at: point, lifecycle: lifecycle)
        case .actionBar:
            guard let openActionBar else {
                notify(.objectActionUnavailable(itemTitle: ObjectAction<Item>.openActionBarTitle, reason: nil))
                return
            }
            // 長押しでは、長押しを受けた時点でハプティクスを返しているので重ねない。決まりはdocs/post-action-bar.mdの「開閉」にある。
            if let landing = openActionBar(view), trigger == .tap {
                playActionBarHaptic(in: view, at: point, landing: landing)
            }
        case .item(let item):
            perform(item, in: view, at: point)
        }
    }

    /// アクションバーをタップで開閉したときのハプティクス。チューニングで選択していれば、アニメーション完了時に鳴らす。決まりはdocs/post-action-bar.mdの「開閉」にある。
    private func playActionBarHaptic(in view: UIView, at point: CGPoint, landing: TimeInterval) {
        let tuning = AppDependencies.tuning
        let style = tuning.value(of: TuningCatalog.actionBarDrawerHapticStyle)
        let intensity = tuning.value(of: TuningCatalog.actionBarDrawerHapticIntensity)
        guard landing > 0, tuning.value(of: TuningCatalog.actionBarDrawerHapticAtLanding) else {
            style.play(intensity: intensity, in: view, at: point)
            return
        }
        Task(.withoutRequests) { [weak view] in
            try? await AppDependencies.clock.sleep(for: .seconds(landing))
            guard let view, view.window != nil else { return }
            style.play(intensity: intensity, in: view, at: point)
        }
    }

    /// 対象のメニューの項目を1つ、メニューを出さずに行う。タップや長押しに割り当てた項目と、アクションバーのボタンで使う。
    func perform(_ item: Item, in view: UIView, at point: CGPoint) {
        if item == Item.primaryItem {
            // 主な操作がいま行えない部品では何もしない。呼ぶ側の処理が、行えるかを確かめる。
            primary(view)
            return
        }
        // その対象のメニューと同じ組み方で、`item`だけを組む。
        let built = buildMenu(.single(item))
        switch MenuItemOutcome(singleItemMenu: built?.root) {
        case .perform(let command):
            TapMenuPresenter.shared.perform(in: view, at: point) { built?.renderer.perform(command) }
        case .unavailable(let reason):
            notify(unavailable(item, reason: reason))
        case .submenu(let submenu):
            // サブメニューの名前だけの1行のメニューを出すと、もう1回選択しないと中身に届かないため、中身を出す。
            guard let built else { return }
            TapMenuPresenter.shared.present(UIMenu(title: submenu.headingTitle, subtitle: submenu.subtitle, children: built.elements(submenu.children)), in: view, at: point, lifecycle: lifecycle)
        case .menu(let nodes):
            guard let built else { return }
            TapMenuPresenter.shared.present(UIMenu(children: built.elements(nodes)), in: view, at: point, lifecycle: lifecycle)
        }
    }

    /// 使えない項目を選んだことを伝えるチップ。無効の理由があれば、それを文言にする。
    private func unavailable(_ item: Item, reason: String?) -> Notice {
        .objectActionUnavailable(itemTitle: item.title, reason: reason)
    }
}

/// タップでメニューを出す。
///
/// `UIContextMenuInteraction`には、コードからメニューを出す公開APIがない。選択した位置に1ptの見えない`UIButton`を置き、
/// `showsMenuAsPrimaryAction`にして`performPrimaryAction()`（iOS 17.4）を送る。`UIControl`では、`performPrimaryAction()`を送ってもメニューが出ない。
/// ボタンはタッチを受けないので、スクロールや部品のタップを奪わない。
@MainActor
final class TapMenuPresenter {
    static let shared = TapMenuPresenter()

    private let button = AnchorMenuButton()

    private init() {
        button.showsMenuAsPrimaryAction = true
        button.isUserInteractionEnabled = false
        // ボタンのメニューは、上へ開くと項目の順を逆にする。コンテキストメニューと同じ順に並べる。
        button.preferredMenuElementOrder = .fixed
    }

    /// メニューだけを選択した位置に出す。行や画像は持ち上げない。
    /// ボタンから出すメニューは、コンテキストメニュー設定のプレビュー（`previewProvider`）を描画しない。長押しの持ち上げるプレビューを渡すと、元の場所は隠されるのに
    /// プレビューが描かれず、本文の行やサムネイルが消えて見えたため、いつも指の位置の見えない目印をプレビューにする。
    func present(_ menu: UIMenu, in view: UIView, at point: CGPoint, lifecycle: MenuLifecycle) {
        guard place(in: view, at: point) else { return }
        button.menu = menu
        button.lifecycle = lifecycle
        button.performPrimaryAction()
    }

    /// メニューの項目を、メニューを出さずに行う。メニューを出せる画面の中の部品でだけ行う。
    func perform(in view: UIView, at point: CGPoint, _ body: () -> Void) {
        guard place(in: view, at: point) else { return }
        body()
    }

    /// 選択した部品から一番近いViewControllerのviewに置く。ウィンドウ直下に置くと、レスポンダチェーンにメニューを出す画面がなく、メニューが表示されない。
    private func place(in view: UIView, at point: CGPoint) -> Bool {
        let controller = sequence(first: view as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
        guard let container = controller?.view else { return false }
        if button.superview !== container {
            container.addSubview(button)
        }
        let location = view.convert(point, to: container)
        button.frame = CGRect(x: location.x, y: location.y, width: 1, height: 1)
        return true
    }
}

private final class AnchorMenuButton: UIButton {
    var lifecycle = MenuLifecycle()

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        anchorPreview()
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        anchorPreview()
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        lifecycle.willShow()
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        // 閉じ終わる前に別のメニューを出しても、閉じたほうのコールバックを取り違えないよう、閉じ始めに決めておく。
        // ボタンはアプリ内で1つのため、閉じた画面やメニューの中身を次に開くまで保持し続けないよう、ここで解放する。
        let lifecycle = lifecycle
        self.lifecycle = MenuLifecycle()
        menu = nil
        lifecycle.willEnd()
        guard let animator else {
            lifecycle.didHide()
            return
        }
        animator.addCompletion { lifecycle.didHide() }
    }

    /// 指の位置の見えない目印をプレビューにして、メニューだけを指の位置に出す。
    private func anchorPreview() -> UITargetedPreview? {
        guard let container = superview else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        let anchor = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UITargetedPreview(view: anchor, parameters: parameters, target: UIPreviewTarget(container: container, center: center))
    }
}

/// 対象の長押しにメニュー以外を選んだときに、長押しを受ける。決まりはdocs/object-actions.mdの「長押しで項目を行う」にある。
/// 長押しと判定する時間は、UIKitの長押しジェスチャーのデフォルト設定のままにする。
/// リンクやサムネイルのような、自分でタップや長押しを受ける部品の上では受けず、その部品の対象の設定に任せる。
@MainActor
final class ObjectLongPress: NSObject, UIGestureRecognizerDelegate {
    private let recognizer = UILongPressGestureRecognizer()
    /// 選択した位置（`view`の座標）で、長押しを受けるか。
    private let accepts: (CGPoint) -> Bool
    private let perform: (CGPoint) -> Void
    init(on view: UIView, accepts: @escaping (CGPoint) -> Bool, perform: @escaping (CGPoint) -> Void) {
        self.accepts = accepts
        self.perform = perform
        super.init()
        recognizer.delegate = self
        recognizer.addTarget(self, action: #selector(handle(_:)))
        view.addGestureRecognizer(recognizer)
    }

    @objc private func handle(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let view = gesture.view else { return }
        let location = gesture.location(in: view)
        let intensity = AppDependencies.tuning.value(of: TuningCatalog.objectLongPressHapticIntensity)
        if intensity > 0 {
            UIImpactFeedbackGenerator(style: .medium, view: view).impactOccurred(intensity: intensity, at: location)
        }
        perform(location)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let view = gestureRecognizer.view else { return false }
        return accepts(gestureRecognizer.location(in: view))
    }

    /// 触れた先から`view`までの間に、自分でタップや長押しを受ける部品（`UIControl`か、コンテキストメニューを持つもの）があれば受けない。
    /// `view`自身は除外するため、リンクやサムネイルのような部品そのものに付けても、その部品の上でタッチを受ける。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== gestureRecognizer.view {
            if current is UIControl || current.interactions.contains(where: { $0 is UIContextMenuInteraction }) { return false }
            view = current.superview
        }
        return true
    }
}

/// コンテキストメニューを出すときに、部品をどう持ち上げるか。決まりはdocs/menus.mdの「持ち上げ方」にある。
enum ObjectLift {
    /// 持ち上げず、タイムラインの行と同じく指の位置にメニューだけを出す。
    /// 文字の行（通知の見出し、「〜がブースト」の行）も、行と同じく閉じるときに文字がゆがむため、持ち上げない。
    case none
    /// 部品を今の角丸の形のまま持ち上げる（アバター）。
    case shape
}

/// 自分ではタップも長押しも受けない部品（アバター、引用のカードなど）に、対象のタップと長押しを付ける。
@MainActor
final class ObjectInteraction: NSObject, UIContextMenuInteractionDelegate {
    private static let logger = SciaLog.logger(category: "menu")
    private weak var view: UIView?
    private let lift: ObjectLift
    var target: (any ObjectActionTarget)?
    private var longPress: ObjectLongPress?
    /// 部品がボタンのように自分でタップを受けるとき、その処理は選択した位置を受け取らないため、触れた位置を記録してメニューを出す位置にする。
    private let touchRecorder = TouchLocationRecorder()

    /// - Parameter tapsSelf: 部品のタップもここで受ける。部品がボタンのように自分でタップを受けるなら、falseにしてその処理から`handleTap(at:)`を呼ぶ。
    init(on view: UIView, tapsSelf: Bool, lift: ObjectLift = .none) {
        self.view = view
        self.lift = lift
        super.init()
        view.isUserInteractionEnabled = true
        view.addInteraction(UIContextMenuInteraction(delegate: self))
        if tapsSelf {
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        } else {
            touchRecorder.cancelsTouchesInView = false
            touchRecorder.delaysTouchesEnded = false
            view.addGestureRecognizer(touchRecorder)
        }
        longPress = ObjectLongPress(on: view, accepts: { [weak self] _ in
            self?.target?.performsLongPress() ?? false
        }, perform: { [weak self] point in
            guard let self, let view = self.view else { return }
            target?.perform(.longPress, in: view, at: point)
        })
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        handleTap(at: gesture.location(in: gesture.view))
    }

    func handleTap(at point: CGPoint) {
        guard let view else { return }
        target?.perform(.tap, in: view, at: point)
    }

    /// 部品が自分で受けたタップを、最後に触れた位置で行う。
    func handleTap() {
        guard let view else { return }
        handleTap(at: touchRecorder.lastLocation ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY))
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let target, !target.performsLongPress(), let menu = target.menu() else { return nil }
        return UIContextMenuConfiguration(identifier: NSValue(cgPoint: location), previewProvider: nil) { _ in menu }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview(for: configuration)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview(for: configuration)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        target?.lifecycle.willShow()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        // 閉じ終わる前に部品が別の対象に使い回されても、閉じたほうのコールバックを取り違えないよう、閉じ始めに決めておく。
        guard let lifecycle = target?.lifecycle else {
            // 出したときの対象に閉じたことを知らせられないので、出した側は開いたままと見なし続ける。
            Self.logger.notice("context menu ended without target: willShow is not paired with didHide")
            return
        }
        lifecycle.willEnd()
        guard let animator else {
            lifecycle.didHide()
            return
        }
        animator.addCompletion { lifecycle.didHide() }
    }

    private func preview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        switch lift {
        case .none:
            return anchorPreview(for: configuration)
        case .shape:
            guard let view, view.window != nil else { return nil }
            let parameters = UIPreviewParameters()
            parameters.visiblePath = UIBezierPath(roundedRect: view.bounds, cornerRadius: view.layer.cornerRadius)
            return UITargetedPreview(view: view, parameters: parameters)
        }
    }

    /// 指の位置の見えない目印をプレビューにして、メニューだけを指の位置に出す。
    private func anchorPreview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let view, let point = (configuration.identifier as? NSValue)?.cgPointValue else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        let anchor = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UITargetedPreview(view: anchor, parameters: parameters, target: UIPreviewTarget(container: view, center: point))
    }
}

/// 触れた位置を記録するだけで、ジェスチャーとしては認識しない。タイムラインの行のタップのように、タップの処理が選択した位置を受け取らないときに、メニューを出す位置にする。
final class TouchLocationRecorder: UIGestureRecognizer {
    private(set) var lastLocation: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        lastLocation = touches.first?.location(in: view)
        state = .failed
    }
}
