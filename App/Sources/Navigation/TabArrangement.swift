import SciaCore
import UIKit

/// タブの並びから、タブバーと切り替えタブを組む。決まりはdocs/tabs.mdにある。
///
/// 項目ごとのナビゲーションは1つずつ作って持ち続け、タブに並べても切り替えタブに入れても同じものを使う。
/// 切り替えても、読み込んだ投稿、スクロール位置、奥に開いた画面がそのまま残る。
/// リストのように数の決まらない項目があるため、ナビゲーションは並びに初めて出たときに作る。
@MainActor
final class TabArrangement {
    let tabBarController: UITabBarController
    /// 今のウインドウでのタブバーの形。
    let shape = TabBarShapeModel()
    private let shapeObserver = LayoutObserverView()
    /// 並びが変わったとき。どの項目を購読するかを決め直す。
    var onPlacementChange: ((TabPlacement) -> Void)?
    /// 選んでいる画面が変わったとき。タブを選択したときと、見出しのメニューで切り替えたとき。
    var onShownItemChange: (() -> Void)?
    /// 切り替えタブで開く項目が変わったとき。起動し直しても同じ項目から開けるよう、保存するのに使う。
    var onSwitchSelectionChange: ((TabItem) -> Void)?
    /// アイコンの代わりに出すアバター。タブに置いたプロフィールのその人のアバター。なければ項目のアイコンを出す。
    /// 変わったら`refreshIcons`で出し直す。
    var icon: ((TabItem) -> ProfileTabIcons.Icon?)?

    private(set) var placement: TabPlacement
    /// 使う人が決めた並び。タブバーに並べられる数が変わったら、この並びから振り分け直す。
    private var layout: MenuLayout<TabItem>
    /// 作った項目ごとのナビゲーション。
    private var navigations: [TabItem: UINavigationController] = [:]
    /// 項目のナビゲーションを作る。作れない項目ならnil。
    private let makeNavigation: (TabItem) -> UINavigationController?
    /// 項目ごとのタブと、その中身の入れ物。一度作ったものを使い続け、並びに合わせて出し入れする。
    /// リストの名前が変わっても作り直さないため、タブの名前は起動し直すまで前の名前のまま残る。docs/tabs.mdの「リスト」を参照。
    /// 作り直すときは、入れ物も一緒に作り直し、ナビゲーションを新しい入れ物へ移す。UIKitは、1つの画面を2つのタブに渡すとアサーションで落ちるため。
    private var itemTabs: [TabItem: (tab: UITab, container: TabContainerViewController)] = [:]
    /// 切り替えタブの中身と、そのタブ。作り直すときは2つ一緒に作り直す。
    private var switchContainer = TabContainerViewController()
    private var switchTab: UITab
    /// 切り替えタブで開いている項目。
    private(set) var switchSelection: TabItem?
    private var notificationsBadge: String?
    /// サーバーから消えた項目（消したリスト、フォローを外したハッシュタグ）。並びから外れたら、作ったナビゲーションとタブを捨てる。
    /// 同じ項目がまた並びに出たとき（同じハッシュタグをフォローし直したときなど）に、止めたタイムラインを使い回さず、作り直すため。
    private var forgotten: Set<TabItem> = []
    /// アプリの中で名前を変えたリスト。リストの名前は、サーバーで変わっても起動し直すまで前の名前のまま残すが、
    /// アプリの中で変えた名前は使う人が変えたものなので、ユーザーのハッシュタグと同じくすぐタブに出す（docs/lists.mdの「変える」）。
    /// 無効にしている間に変えたら、有効に戻してタブを作るまで残す。
    private var retitled: Set<TabItem> = []
    /// 切り替えタブを出していないときに、次に出したら開く項目。最初の`apply`では、起動し直す前に開いていた項目。
    /// 横幅の広いタブバーで切り替えタブを出していない間も、最後に選んだ項目を保持しておき、狭くなって出し直したらそこから開くため。
    private var restoredSwitchSelection: TabItem?
    /// 切り替えタブの長押しで出すメニュー。iOS 27以降だけ付ける。
    private(set) var switchTabMenu: SwitchTabMenuInteraction?

    static let switchIdentifier = "switch"
    /// アクセントカラーを読む設定。
    private let settings: AppSettings

    /// - Parameter navigation: 項目のナビゲーションを作る。項目ごとに1回だけ呼ぶ。
    /// - Parameter restoring: 前に切り替えタブで開いていた項目。まだ切り替えタブにあれば、そこから開く。
    init(navigation: @escaping (TabItem) -> UINavigationController?, layout: MenuLayout<TabItem>, restoring: TabItem? = nil, settings: AppSettings) {
        makeNavigation = navigation
        self.settings = settings
        self.layout = layout
        tabBarController = UITabBarController(tabs: [])
        placement = TabPlacement(layout: layout, tabBarCapacity: Self.tabBarCapacity(for: tabBarController.traitCollection))
        switchTab = Self.makeSwitchTab(for: .home, container: switchContainer)
        restoredSwitchSelection = restoring
        apply(placement)
        observeIconSettings()
        if #available(iOS 27.0, *) {
            switchTabMenu = SwitchTabMenuInteraction(on: tabBarController.tabBar, isPlaced: { [weak self] in self?.switchSelection != nil }, menuBottom: { [weak self] in self?.switchMenuBottom }, menu: { [weak self] in self?.switchMenu(from: .longPress) })
        }
        // Macでウィンドウの幅を変えたときなど、並べられる数が変わったら振り分け直す。
        tabBarController.registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitUserInterfaceIdiom.self]) { [weak self] (_: UITabBarController, _: UITraitCollection) in
            guard let self else { return }
            apply(self.layout)
            updateShape()
        }
        shapeObserver.frame = tabBarController.view.bounds
        shapeObserver.onLayout = { [weak self] in self?.updateShape() }
        tabBarController.view.insertSubview(shapeObserver, at: 0)
    }

    private func updateShape() {
        // アプリ内のSafariを下に置いている間は、タブバーの画面がウインドウより低くなるので、ウインドウの大きさで決める。
        let size = tabBarController.view.window?.bounds.size ?? tabBarController.view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        shape.update(TabBarShape(windowSize: size, traits: tabBarController.traitCollection))
    }

    /// タブバーに並べられるタブの数。横幅の広いiPadのタブバーは、上に出て横にスクロールするので数を限らず、切り替えタブも出さない。
    /// ほかは、UIKitが「その他」を出さずに並べられる数にする。「その他」は、選んでいるタブを変えず、中の項目の画面を自分のナビゲーションへ移すため、Sciaの作りとぶつかる。
    private static func tabBarCapacity(for traits: UITraitCollection) -> Int? {
        TabBarShape.isAtTop(traits) ? nil : TabPlacement.compactTabBarCapacity
    }

    /// 並びを反映する。振り分けが変わらず、タブの名前も変わらなければ、タブバーに触らない。
    func apply(_ layout: MenuLayout<TabItem>) {
        self.layout = layout
        let placement = TabPlacement(layout: layout, tabBarCapacity: Self.tabBarCapacity(for: tabBarController.traitCollection))
        // 名前を変えたユーザーのハッシュタグは、同じ項目のままなので振り分けの変化にならない。リストの名前の変更と違い、使う人が変えたものなので、すぐタブに出す。
        // タブを作り直すかは、並べるときに名前を比べて決める。
        let isRenamed = (placement.tabs + placement.switchable).map(\.rawValue) != (self.placement.tabs + self.placement.switchable).map(\.rawValue)
        if placement != self.placement || isRenamed {
            apply(placement)
        }
    }

    /// 作ったすべての項目のナビゲーション。並びから外した項目のものも含む。
    var allNavigations: [UINavigationController] { Array(navigations.values) }

    /// 次に並びを反映するときに、項目のタブを今の名前で作り直す。アプリの中でリストの名前を変えたときに、並びを書く前に呼ぶ。
    func retitle(_ item: TabItem) {
        retitled.insert(item)
    }

    /// サーバーから消えた項目の、作ったナビゲーションとタブを捨てる。まだ並びにあれば、並びから外れたときに捨てる。
    func forget(_ items: some Sequence<TabItem>) {
        forgotten.formUnion(items)
        discardForgotten()
    }

    private func discardForgotten() {
        for item in forgotten where placement.location(of: item) == .disabled && switchSelection != item {
            navigations[item] = nil
            itemTabs[item] = nil
            forgotten.remove(item)
        }
    }

    /// 切り替えタブの丸いボタン。見つからなければnil。
    var switchTabButton: UIView? {
        tabBarController.tabBar.layoutIfNeeded()
        return switchTabMenu?.placedButton
    }

    /// 項目のナビゲーション。まだなければ作る。
    private func navigation(for item: TabItem) -> UINavigationController? {
        if let navigation = navigations[item] { return navigation }
        guard let navigation = makeNavigation(item) else { return nil }
        navigations[item] = navigation
        return navigation
    }

    /// 項目のタブ。まだなければ作る。切り替えタブへ移っていたナビゲーションは、タブの入れ物へ戻す。
    private func tab(for item: TabItem) -> UITab? {
        guard let navigation = navigation(for: item) else { return nil }
        if let existing = itemTabs[item] {
            existing.container.show(navigation)
            return existing.tab
        }
        let container = TabContainerViewController()
        container.show(navigation)
        let tab = UITab(title: item.title, image: nil, identifier: item.rawValue) { _ in container }
        setImage(of: tab, for: item)
        itemTabs[item] = (tab, container)
        return tab
    }

    /// 開いて見せている項目。切り替えタブなら、開いている項目。
    var shownItem: TabItem? {
        guard let selected = tabBarController.selectedTab else { return nil }
        if selected === switchTab { return switchSelection }
        return itemTabs.first { $0.value.tab === selected }?.key
    }

    /// 選んでいるタブで前に出ているナビゲーション。切り替えタブなら、開いている項目のもの。
    var selectedNavigation: UINavigationController? {
        tabBarController.selectedTab.flatMap(navigation(for:))
    }

    func navigation(for tab: UITab) -> UINavigationController? {
        tab === switchTab ? switchContainer.current : itemTabs.values.first { $0.tab === tab }?.container.current
    }

    /// 項目を開いて見せているか。切り替えタブなら、開いている項目で見る。
    func isShowing(_ item: TabItem) -> Bool {
        guard let selected = tabBarController.selectedTab else { return false }
        return selected === switchTab ? switchSelection == item : selected === itemTabs[item]?.tab
    }

    /// 項目を開く。切り替えタブの中にあれば、切り替えてから切り替えタブを選ぶ。無効にしている項目では何もしない。
    func show(_ item: TabItem) {
        switch placement.location(of: item) {
        case .tab:
            tabBarController.selectedTab = tab(for: item)
        case .switchTab:
            selectInSwitchTab(item)
            tabBarController.selectedTab = switchTab
        case .disabled:
            return
        }
        onShownItemChange?()
    }

    func setNotificationsBadge(_ value: String?) {
        notificationsBadge = value
        applyBadges()
    }

    private func apply(_ placement: TabPlacement) {
        let shown = shownItem
        self.placement = placement
        // 使う人が名前を変えたユーザーのハッシュタグとプロフィールは、作ってあるタブを、新しい名前で作り直す。無効にしている間に変えた名前も、有効に戻したときに出す。
        // 同じタブの`title`を変えると、タブバーの読み上げの名前が前の名前のまま残ることがあるため、作り直して差し替える。
        let renamesAtOnce = { (item: TabItem) in item.isUserAdded || self.retitled.contains(item) }
        for item in placement.tabs where renamesAtOnce(item) && itemTabs[item].map({ $0.tab.title != item.title }) == true {
            itemTabs[item] = nil
        }
        if let current = switchSelection, let item = placement.switchable.first(where: { $0 == current }), renamesAtOnce(item), item.title != switchTab.title {
            switchSelection = item
            renewSwitchTab(for: item)
        }
        retitled.subtract(placement.tabs + placement.switchable)
        let previousSelection = switchSelection ?? restoredSwitchSelection
        let selection = placement.switchSelection(previous: previousSelection)
        restoredSwitchSelection = nil
        // 切り替えタブからタブへ移るナビゲーションは、タブに渡す前に入れ物から外す。
        if switchContainer.current !== selection.flatMap(navigation(for:)) {
            switchContainer.show(nil)
        }
        var tabs = placement.tabs.compactMap(tab(for:))
        if let selection {
            if selection != switchSelection {
                renewSwitchTab(for: selection)
            }
            tabs.append(switchTab)
        }
        tabBarController.setTabs(tabs, animated: false)
        // 切り替えタブを目立たせる。iOS 27では、検索タブと同じく右端に切り離した丸いボタンで描かれ、名前は出ずアイコンだけになる。
        if #available(iOS 27.0, *) {
            tabBarController.prominentTabIdentifier = selection == nil ? nil : Self.switchIdentifier
        }
        if let selection {
            showInSwitchContainer(selection)
        } else {
            restoredSwitchSelection = previousSelection
            switchSelection = nil
        }
        updateTitleMenus()
        applyBadges()
        // 見ていた項目が残っていれば、移った先で開いたままにする。無効にしたなら、UIKitが選んだ先頭のタブのままにする。
        if let shown, placement.location(of: shown) != .disabled {
            show(shown)
        }
        discardForgotten()
        onPlacementChange?(placement)
    }

    /// 切り替えタブの中身を切り替える。名前とアイコンも変わるので、タブを作り直して差し替える。
    private func selectInSwitchTab(_ item: TabItem) {
        guard item != switchSelection else { return }
        let wasSelected = tabBarController.selectedTab === switchTab
        renewSwitchTab(for: item)
        tabBarController.setTabs(tabBarController.tabs.map { $0.identifier == Self.switchIdentifier ? switchTab : $0 }, animated: false)
        showInSwitchContainer(item)
        if wasSelected {
            tabBarController.selectedTab = switchTab
        }
        updateTitleMenus()
    }

    /// 選択したときに何が開くかが分かるよう、開いている項目の名前とアイコンで、切り替えタブを作り直す。
    /// 同じタブの`title`を変えると、タブバーの読み上げの名前が前の名前のまま残ることがあり、UITabには読み上げの名前を渡す口がないため。
    /// 中身の入れ物も一緒に作り直す。
    private func renewSwitchTab(for item: TabItem) {
        switchContainer.show(nil)
        switchContainer = TabContainerViewController()
        switchTab = Self.makeSwitchTab(for: item, container: switchContainer)
        setImage(of: switchTab, for: item)
        // 新しいタブには、前のタブに出していた通知の未読の数を付け直す。
        applyBadges()
    }

    private func showInSwitchContainer(_ item: TabItem) {
        guard let navigation = navigation(for: item) else { return }
        switchContainer.show(navigation)
        if switchSelection != item {
            switchSelection = item
            onSwitchSelectionChange?(item)
        }
    }

    private static func makeSwitchTab(for item: TabItem, container: TabContainerViewController) -> UITab {
        UITab(title: item.title, image: UIImage(systemName: item.symbolName), identifier: switchIdentifier) { _ in container }
    }

    /// 切り替えタブの中の項目だけ、見出しを選択して切り替えるメニューにする。
    private func updateTitleMenus() {
        for (item, navigation) in navigations {
            guard let root = navigation.viewControllers.first else { continue }
            guard placement.location(of: item) == .switchTab else {
                root.navigationItem.titleMenuProvider = nil
                continue
            }
            root.navigationItem.titleMenuProvider = { [weak self] _ in self?.switchMenu(from: .title) }
        }
    }

    /// 切り替えタブを長押しして出すメニューの下端（ウィンドウの座標）。投稿欄の下端とそろえる。投稿欄と同じく、タブバーの上の領域の下端から余白を空けた位置。
    private var switchMenuBottom: CGFloat? {
        guard let view = tabBarController.view, let window = view.window else { return nil }
        let frame = tabBarController.contentLayoutGuide.layoutFrame
        return view.convert(CGPoint(x: frame.minX, y: frame.maxY - InlineComposeController.barSpacing), to: window).y
    }

    /// 切り替えタブのメニューを出す場所。
    private enum SwitchMenuOrigin {
        /// 見出し。メニューは下へ開く。
        case title
        /// 切り替えタブの長押し。メニューは上へ開く。
        case longPress
    }

    /// 切り替えタブの中の項目から選ぶメニュー。見出しと、切り替えタブの長押しで出す。
    /// タブの設定を開く「カスタマイズ」は、開いた場所から見て指から遠い端に置く。指にいちばん近い位置をタイムラインに使うため。
    /// タイムラインの並びは、どちらでも設定の並びと同じ順にする。決まりはdocs/tabs.mdにある。
    private func switchMenu(from origin: SwitchMenuOrigin) -> UIMenu {
        let timelines = placement.switchable.map { candidate in
            UIAction(title: candidate.title, image: icon?(candidate)?.menu ?? UIImage(systemName: candidate.symbolName(favouriteIcon: settings.global.favouriteIcon)), state: candidate == switchSelection ? .on : .off) { [weak self] _ in
                UserAction.selectTab(candidate.logName).record()
                self?.show(candidate)
            }
        }
        guard AppDependencies.settings.showsTabMenuCustomize else { return UIMenu(children: timelines) }
        let customize = UIMenu(options: .displayInline, children: [
            UIAction(title: TabMenuTexts.customize, image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
                self?.tabBarController.openMenuSettings(.tabs)
            },
        ])
        let timelineGroup = UIMenu(options: .displayInline, children: timelines)
        return UIMenu(children: origin == .title ? [timelineGroup, customize] : [customize, timelineGroup])
    }

    /// アイコンの代わりに出すアバターが変わったら、作ってあるタブのアイコンを出し直す。
    func refreshIcons() {
        for (item, itemTab) in itemTabs {
            setImage(of: itemTab.tab, for: item)
        }
        if let switchSelection {
            setImage(of: switchTab, for: switchSelection)
        }
    }

    private func setImage(of tab: UITab, for item: TabItem) {
        let icon = icon?(item)
        let favouriteIcon = settings.global.favouriteIcon
        let name = item.symbolName(favouriteIcon: favouriteIcon)
        let symbol = UIImage(systemName: name)
        // 選んでいるときの画像はiOS 26.1から渡せる。26.0では、選んでいるときも同じアイコンのままになり、名前の色だけが変わる。
        // 本文の色の濃淡で描くと、26.0では選んでいるタブも薄くなって見分けにくくなるので、26.1からにする。
        guard #available(iOS 26.1, *) else {
            tab.image = icon?.tab ?? symbol
            return
        }
        guard settings.accentColor.drawsTabsInTextColors else {
            tab.image = icon?.tab ?? symbol
            tab.selectedImage = icon?.selectedTab
            return
        }
        // タブバーが塗りつぶし版に差し替えると付けた色が落ちるので、初めから塗りつぶし版に色を付ける。
        let fill = item == .favourites ? favouriteIcon.fill : name + ".fill"
        let tinted = UIImage(systemName: fill) ?? symbol
        tab.image = icon?.tab ?? tinted?.withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        tab.selectedImage = icon?.selectedTab ?? tinted?.withTintColor(.label, renderingMode: .alwaysOriginal)
    }

    /// アイコンの形とアクセントカラーを選び直したら、作ってあるタブにも反映する。
    private func observeIconSettings() {
        withObservationTracking {
            _ = settings.global.favouriteIcon
            _ = settings.accentColor
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor [weak self] in
                guard let self else { return }
                refreshIcons()
                observeIconSettings()
            }
        }
    }

    /// 通知の未読の数は、通知を並べているタブに出す。切り替えタブの中なら、開いている項目によらず切り替えタブに出す。
    private func applyBadges() {
        itemTabs[.notifications]?.tab.badgeValue = placement.location(of: .notifications) == .tab ? notificationsBadge : nil
        switchTab.badgeValue = placement.location(of: .notifications) == .switchTab ? notificationsBadge : nil
    }
}

/// タブの中身。項目のナビゲーションを子にして、開いている1つだけを出す。
/// 切り替えタブは、中の項目を切り替えるたびにナビゲーションを差し替える。項目のタブは、1つの項目のナビゲーションだけを出す。
/// タブを作り直すときは、入れ物も作り直してナビゲーションを移す。UIKitは、1つの画面を2つのタブに渡すとアサーションで落ちるため。
final class TabContainerViewController: UIViewController {
    private(set) var current: UINavigationController?

    /// 開くナビゲーションを差し替える。nilなら何も出さない。
    /// ナビゲーションがほかの入れ物に出ていれば、そこから外してから移す。外さずに移すと、前の入れ物が、移ったナビゲーションを出しているつもりのまま残るため。
    func show(_ navigation: UINavigationController?) {
        guard navigation !== current else { return }
        if let navigation, let previous = navigation.parent as? TabContainerViewController {
            previous.show(nil)
        }
        if let current {
            current.willMove(toParent: nil)
            current.view.removeFromSuperview()
            current.removeFromParent()
        }
        current = navigation
        guard let navigation else { return }
        addChild(navigation)
        navigation.view.frame = view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigation.view)
        navigation.didMove(toParent: self)
        setNeedsStatusBarAppearanceUpdate()
    }

    override var childForStatusBarStyle: UIViewController? { current }
    override var childForStatusBarHidden: UIViewController? { current }
}

/// 切り替えタブを長押ししたときに、中の項目から選ぶメニューを出す。見出しまで手を伸ばさずに切り替えるため。
///
/// UIKitのタブには長押しを受け取る仕組みも、タブのボタンの位置を知る仕組みもないため、タブバーに付けて、ボタンの並び方から見分ける。
/// iOS 27のタブバーは、普通のタブを並べたカプセルと、目立たせたタブ1つを入れた丸を、別々のビューとしてタブバーの直下に置く。
/// そこで、直下のビューのうち行の終わりの側の端にあるものが正方形なら、それを切り替えタブのボタンとみなす。
/// 読み上げの名前では見分けない。VoiceOverなどが動いていない実機では、タブのボタンに名前が入っておらず、メニューが出なかったため。
/// iOSの更新で並び方が変わったら、メニューは出ず、長押しはふつうのタップに戻る。
@MainActor
final class SwitchTabMenuInteraction: NSObject, UIContextMenuInteractionDelegate {
    private weak var tabBar: UIView?
    /// 切り替えタブを並べているか。
    private let isPlaced: @MainActor () -> Bool
    private let menu: @MainActor () -> UIMenu?
    /// メニューの下端に許す、いちばん下の位置（ウィンドウの座標）。
    private let menuBottom: @MainActor () -> CGFloat?
    /// compactのメニューは位置を渡せないため、出たあとに投稿欄の下端より上へ移す。
    private let positioner = ContextMenuPositioner()
    /// メニューを出している切り替えタブのボタン。
    private weak var button: UIView?

    init(on tabBar: UIView, isPlaced: @escaping @MainActor () -> Bool, menuBottom: @escaping @MainActor () -> CGFloat?, menu: @escaping @MainActor () -> UIMenu?) {
        self.tabBar = tabBar
        self.isPlaced = isPlaced
        self.menuBottom = menuBottom
        self.menu = menu
        super.init()
        tabBar.addInteraction(CompactContextMenuInteraction(delegate: self))
    }

    /// 長押しした場所（タブバーの座標）が切り替えタブのボタンなら、そのボタン。
    func switchTabButton(at location: CGPoint) -> UIView? {
        guard let trailing = placedButton, trailing.frame.contains(location) else { return nil }
        return trailing
    }

    /// 並べている切り替えタブのボタン。
    var placedButton: UIView? {
        guard let tabBar, isPlaced() else { return nil }
        let groups = tabBar.subviews.filter { !$0.isHidden && $0.alpha > 0 && !$0.bounds.isEmpty }
        guard groups.count >= 2 else { return nil }
        let isRightToLeft = tabBar.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let trailing = isRightToLeft ? groups.min { $0.frame.minX < $1.frame.minX } : groups.max { $0.frame.maxX < $1.frame.maxX }
        guard let trailing, abs(trailing.bounds.width - trailing.bounds.height) < 1 else { return nil }
        return trailing
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let button = switchTabButton(at: location), let menu = menu() else { return nil }
        self.button = button
        positioner.prepare(in: tabBar?.window)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        positioner.menuWillAppear(bottomLimit: menuBottom)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        positioner.menuWillEnd()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview
    }

    /// ボタンの場所に置いた、ボタンと同じ大きさの透明な丸。メニューはここから開く。
    /// ボタンそのものを渡すと、UIKitがメニューを出している間ボタンを隠し、押されている状態の間ボタンが消えたため、別のビューを渡す。
    private var preview: UITargetedPreview? {
        guard let tabBar, let button, button.window != nil else { return nil }
        let circle = UIView(frame: button.bounds)
        let parameters = UIPreviewParameters()
        parameters.visiblePath = UIBezierPath(ovalIn: circle.bounds)
        parameters.backgroundColor = .clear
        parameters.shadowPath = UIBezierPath()
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: tabBar)
        return UITargetedPreview(view: circle, parameters: parameters, target: UIPreviewTarget(container: tabBar, center: center))
    }
}

/// 背景を暗くしない、ボタンのメニューと同じ表示（compact）で出すコンテキストメニュー。
/// 長押しの時間とハプティクスは、投稿などの長押しと同じくUIKitのコンテキストメニューのものを使い、こちらでは数値を決めない。
/// UIKitが表示の形を選ぶときにこのプロパティを読むことに頼っている。iOS 27.0で確かめた。読まなくなったら、背景が暗くなる標準の表示に戻るだけで、メニューは出る。
@MainActor
final class CompactContextMenuInteraction: UIContextMenuInteraction {
    override var menuAppearance: UIContextMenuInteraction.appearance {
        .compact
    }
}
