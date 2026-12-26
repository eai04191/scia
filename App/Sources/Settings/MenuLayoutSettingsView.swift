import SciaCore
import SwiftUI
import UIKit

/// 投稿などのメニューや投稿欄の＋の並びを変える画面。項目と区切り線を「その他」の境目の前と後ろの2つのセクションに分けて並べ替え、項目ごとに表示を切り替える。決まりはdocs/menus.mdにある。
/// 中身は`MenuLayoutViewController`で、UIKitのリストで作る。SwiftUIの`List`では、つまみは編集モードでしか出ず、編集モードでは行のスイッチが操作できなくなるため、
/// スイッチを操作できるまま、つまみをつかんですぐ並べ替えられる形にできない。
struct MenuLayoutSettingsView<Item: MenuItemKind & MenuItemPresentable>: View {
    let title: String
    @Binding var layout: MenuLayout<Item>
    var favouriteIcon: FavouriteIcon = .star
    /// 項目のアイコンの代わりに出す画像。タブに置いたプロフィールのその人のアバター。nilなら項目のアイコンを出す。
    var image: (Item) -> UIImage? = { _ in nil }
    /// `image`の返す画像が変わるたびに更新されるリビジョン値。変化したら行を再描画する。参照する値の変化をSwiftUIが追跡できるよう、描画時に参照する。
    var imageRevision: () -> Int = { 0 }
    /// 並びの下に、並びとは別に置くスイッチ。
    var options: [MenuLayoutOption] = []
    /// 並びのすぐ下に置くボタン。タブの並びの「リストを作成」。
    var actions: [MenuLayoutAction] = []
    /// 左へスワイプして消せる項目。タブの並びのリスト。
    var itemDeletion: MenuLayoutItemDeletion<Item>?
    /// 「デフォルトの並びに戻す」で、並びを親のプリセットの並びに従わせる。nilなら既定の並びを書く。プリセットに含めない並び（タブ）はnil（docs/preset.md）。
    var reset: (() -> Void)?

    var body: some View {
        MenuLayoutList(layout: $layout, favouriteIcon: favouriteIcon, image: image, imageRevision: imageRevision(), options: options, actions: actions, itemDeletion: itemDeletion, reset: reset)
            .ignoresSafeArea()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// 並びのすぐ下に置くボタン。選択したときの処理は、画面を作る側が決める。
struct MenuLayoutAction {
    let title: String
    let symbolName: String
    let handler: @MainActor () -> Void
}

/// 並びの項目を左へスワイプして消す。消すかどうかを確かめるのも、並びから外すのも、画面を作る側が行う。
/// 並びの行は、外されて並びが変わったときに消える。
struct MenuLayoutItemDeletion<Item> {
    let canDelete: (Item) -> Bool
    let delete: @MainActor (Item) -> Void
}

/// 並びの画面に、並びとは別に置くスイッチ。1つずつ欄を分け、欄の下に説明を添える。
/// スイッチの表示は行を作るときに読む。同じ画面を別のウィンドウでも開いて片方で切り替えると、もう片方は開き直すまで前の表示のまま残る。
/// ウィンドウを並べられるMacとiPadでしか起きず、並びの行のように別のウィンドウの変更を受けて再描画する作りを足す手間に見合わないため、扱わない。
struct MenuLayoutOption {
    let title: String
    let footer: String
    let isOn: Binding<Bool>
}

private struct MenuLayoutList<Item: MenuItemKind & MenuItemPresentable>: UIViewControllerRepresentable {
    @Binding var layout: MenuLayout<Item>
    let favouriteIcon: FavouriteIcon
    let image: (Item) -> UIImage?
    let imageRevision: Int
    let options: [MenuLayoutOption]
    let actions: [MenuLayoutAction]
    let itemDeletion: MenuLayoutItemDeletion<Item>?
    let reset: (() -> Void)?

    func makeUIViewController(context: Context) -> MenuLayoutViewController<Item> {
        MenuLayoutViewController(layout: layout, image: image, imageRevision: imageRevision, options: options, actions: actions, itemDeletion: itemDeletion) { layout = $0 }
    }

    func updateUIViewController(_ controller: MenuLayoutViewController<Item>, context: Context) {
        controller.onChange = { layout = $0 }
        controller.onReset = reset
        controller.update(layout)
        controller.setImageRevision(imageRevision, favouriteIcon: favouriteIcon)
    }
}

/// ジェネリッククラスは拡張でObjective-Cのプロトコルに準拠できないため、delegateのメソッドも本体に置く。
final class MenuLayoutViewController<Item: MenuItemKind & MenuItemPresentable>: UIViewController, UICollectionViewDelegate {
    var onChange: (MenuLayout<Item>) -> Void
    /// 「デフォルトの並びに戻す」で呼ぶ。戻した並びは`update(_:)`で届く。nilなら、既定の並びを書く。
    var onReset: (() -> Void)?

    /// 区切り線は同じ値が並ぶため、リストで見分けるIDを行ごとに振る。
    /// 「その他」の境目も行として持つが、リストには出さず、セクションの分かれ目にする。
    private struct Row: Identifiable {
        let id = UUID()
        var element: MenuLayout<Item>.Element
    }

    private enum Section: Hashable {
        /// 「その他」の境目より前の行。
        case main
        /// 「その他」の境目より後ろの行。
        case more
        case actions
        /// `options`の何番目のスイッチか。
        case option(Int)
    }

    private enum Cell: Hashable {
        case row(UUID)
        /// 項目のないセクションに置く行。空のセクションには指を離せる場所がなく、ほかのセクションから項目を動かして入れられないため、置く場所にする。
        case empty(Section)
        /// `actions`の何番目のボタンか。
        case action(Int)
        case addSeparator
        case addRowSeparator
        case reset
        case option(Int)
    }

    private var rows: [Row]
    /// 並べ替えたあと、画面の外にあってまだ線を引き直していない行。
    private var rowsWithStaleSeparators: Set<UUID> = []
    private var dataSource: UICollectionViewDiffableDataSource<Section, Cell>?
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())

    /// 項目のアイコンの代わりに出す画像。nilなら項目のアイコンを出す。
    private let image: (Item) -> UIImage?
    private var favouriteIcon: FavouriteIcon = .star
    private var imageRevision: Int
    private let options: [MenuLayoutOption]
    private let actions: [MenuLayoutAction]
    private let itemDeletion: MenuLayoutItemDeletion<Item>?
    /// スワイプで削除を要求した項目。並びから外れた状態で届いたら、残る行はそのままにして、該当行をアニメーション付きで閉じる。ユーザーの操作で消えるため。
    /// 確認画面でキャンセルしても残るが、その項目がほかの経路で除外されて届いたときに、アニメーション付きで閉じるだけで済む。
    private var deletionRequests: Set<Item> = []
    /// 行を、つまみのドラッグではなく、上下のボタンと右クリックのメニューで動かす。
    /// MacのDesigned for iPadでは、一覧の並べ替えのドラッグがボタンを離しても終わらず、持ち上げた行が浮いたまま残る。
    /// macOS 27.2.1で、この一覧と同じ組み方だけを持つアプリでも起きたため、アプリの側では直せない。
    private let movesWithButtons: Bool

    init(
        layout: MenuLayout<Item>,
        image: @escaping (Item) -> UIImage?,
        imageRevision: Int,
        options: [MenuLayoutOption],
        actions: [MenuLayoutAction],
        itemDeletion: MenuLayoutItemDeletion<Item>?,
        movesWithButtons: Bool = ProcessInfo.processInfo.isiOSAppOnMac,
        onChange: @escaping (MenuLayout<Item>) -> Void
    ) {
        rows = layout.elements.map { Row(element: $0) }
        self.movesWithButtons = movesWithButtons
        self.image = image
        self.imageRevision = imageRevision
        self.options = options
        self.actions = actions
        self.itemDeletion = itemDeletion
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        collectionView.dragInteractionEnabled = !movesWithButtons
        collectionView.hidesTopEdgeEffectOnMac()
        view.addSubview(collectionView)
        dataSource = makeDataSource()
        applySnapshot(animated: false)
    }

    /// 別のウィンドウで同じ設定を変えたら、行も作り直す。古い行のまま保存すると、そちらの変更を上書きしてしまうため。
    func update(_ layout: MenuLayout<Item>) {
        // 項目どうしの比べ方は、リストのように名前を含めないことがあるため、名前まで含む保存の形で比べる。
        guard layout.tokens != MenuLayout(defaultElements: rows.map(\.element)).tokens else { return }
        let remaining = rows.filter { row in
            if case .item(let item, _) = row.element { !deletionRequests.contains(item) } else { true }
        }
        // 表示中の最後のタブを消すと、ホームを表示にした並びが届くので、表示の違いは比べずに、残る行と同じ並びかを見る。
        if remaining.count < rows.count, Self.tokensIgnoringVisibility(layout.elements) == Self.tokensIgnoringVisibility(remaining.map(\.element)) {
            let kept = Set(remaining.map(\.id))
            deletionRequests.subtract(rows.compactMap { row in
                if case .item(let item, _) = row.element, !kept.contains(row.id) { item } else { nil }
            })
            rows = zip(remaining, layout.elements).map { row, element in
                var row = row
                row.element = element
                return row
            }
            applySnapshot(animated: !UIAccessibility.isReduceMotionEnabled)
            return
        }
        rows = layout.elements.map { Row(element: $0) }
        applySnapshot(animated: false)
    }

    private static func tokensIgnoringVisibility(_ elements: [MenuLayout<Item>.Element]) -> [String] {
        MenuLayout(defaultElements: elements.map { element in
            if case .item(let item, _) = element { .item(item, isVisible: true) } else { element }
        }).tokens
    }

    /// 項目の削除を要求する。並びから除外する処理は、画面を作る側が行う。
    func requestDeletion(of item: Item) {
        guard let itemDeletion else { return }
        deletionRequests.insert(item)
        itemDeletion.delete(item)
    }

    /// 並んでいる行のID。テストで、行を作り直さずに残したかを見るのに使う。
    var rowIDs: [UUID] { rows.map(\.id) }

    /// `image`の返す画像が変わったら、項目の行を再描画する。
    func setImageRevision(_ revision: Int, favouriteIcon: FavouriteIcon = .star) {
        guard revision != imageRevision || self.favouriteIcon != favouriteIcon else { return }
        self.favouriteIcon = favouriteIcon
        imageRevision = revision
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(rows.compactMap { row in
            if case .item = row.element { .row(row.id) } else { nil }
        })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            let section = self?.dataSource?.sectionIdentifier(for: sectionIndex)
            return .list(using: self?.listConfiguration(for: section) ?? .init(appearance: .insetGrouped), layoutEnvironment: environment)
        }
    }

    /// 見出しは並びの2つのセクションにだけ付け、注記は書くことのあるセクションにだけ付ける。
    private func listConfiguration(for section: Section?) -> UICollectionLayoutListConfiguration {
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        switch section {
        case .main:
            configuration.headerMode = .supplementary
            configuration.footerMode = Item.mainSectionNote == nil ? .none : .supplementary
        case .more:
            configuration.headerMode = .supplementary
            configuration.footerMode = Item.moreSectionNote == nil ? .none : .supplementary
        case .option:
            configuration.footerMode = .supplementary
        case .actions, nil:
            break
        }
        // 項目どうしの間だけに線を引く。区切り線の行は自分が線なので、その上下には引かない。
        configuration.itemSeparatorHandler = { [weak self] indexPath, separator in
            var separator = separator
            guard let self, let index = rowIndex(at: indexPath) else { return separator }
            let hidden = Self.hiddenSeparators(at: index, in: rows)
            if hidden.top {
                separator.topSeparatorVisibility = .hidden
            }
            if hidden.bottom {
                separator.bottomSeparatorVisibility = .hidden
            }
            return separator
        }
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, let index = rowIndex(at: indexPath) else { return nil }
            let element = rows[index].element
            if case .item(let item, _) = element, let itemDeletion, itemDeletion.canDelete(item) {
                // 確認後にサーバーが削除を受け付けてから反映するため、スワイプした行はいったん戻す。除外された並びが届いたら、アニメーション付きで行を閉じる。
                let delete = UIContextualAction(style: .destructive, title: SettingsTexts.delete) { [weak self] _, _, completion in
                    self?.requestDeletion(of: item)
                    completion(false)
                }
                return UISwipeActionsConfiguration(actions: [delete])
            }
            guard element.isSeparator else { return nil }
            let delete = UIContextualAction(style: .destructive, title: SettingsTexts.delete) { [weak self, id = rows[index].id] _, _, completion in
                self?.removeRow(id: id)
                completion(true)
            }
            return UISwipeActionsConfiguration(actions: [delete])
        }
        return configuration
    }

    /// 「その他」の境目の`rows`の中の位置。
    private var moreIndex: Int {
        rows.firstIndex { $0.element == .more } ?? rows.endIndex
    }

    /// リストの位置にある行の、`rows`の中の位置。並びの2つのセクションの外ならnil。
    /// 並べ替えている間、リストは途中の並びの位置で聞くが、`rows`は指を離すまで元の並びなので、ほかの行の位置になることがある。
    private func rowIndex(at indexPath: IndexPath) -> Int? {
        let index = switch dataSource?.sectionIdentifier(for: indexPath.section) {
        case .main: indexPath.item
        case .more: moreIndex + 1 + indexPath.item
        default: -1
        }
        guard rows.indices.contains(index), rows[index].element != .more else { return nil }
        return index
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Section, Cell> {
        let rowRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> { [weak self] cell, _, id in
            guard let self, let row = rows.first(where: { $0.id == id }) else { return }
            configure(cell, for: row)
        }
        let actionRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Cell> { [weak self] cell, _, item in
            var content = UIListContentConfiguration.cell()
            switch item {
            case .action(let index):
                guard let action = self?.actions[index] else { break }
                content.text = action.title
                content.image = UIImage(systemName: action.symbolName)
                content.textProperties.color = .tintColor
            case .addSeparator:
                content.text = SettingsTexts.MenuLayout.addSeparator
                content.textProperties.color = .tintColor
            case .addRowSeparator:
                content.text = SettingsTexts.MenuLayout.addRowSeparator
                content.textProperties.color = .tintColor
            case .reset:
                content.text = SettingsTexts.MenuLayout.reset
                content.textProperties.color = .systemRed
            case .empty:
                content.text = SettingsTexts.MenuLayout.empty
                content.textProperties.color = .secondaryLabel
            case .row, .option:
                break
            }
            cell.contentConfiguration = content
        }
        let optionRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { [weak self] cell, _, index in
            guard let option = self?.options[index] else { return }
            var content = UIListContentConfiguration.cell()
            content.text = option.title
            cell.contentConfiguration = content
            let toggle = UISwitch()
            toggle.isOn = option.isOn.wrappedValue
            toggle.addAction(UIAction { action in
                guard let toggle = action.sender as? UISwitch else { return }
                option.isOn.wrappedValue = toggle.isOn
            }, for: .valueChanged)
            cell.accessories = [.customView(configuration: .init(customView: toggle, placement: .trailing()))]
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, indexPath in
            var content = UIListContentConfiguration.header()
            switch self?.dataSource?.sectionIdentifier(for: indexPath.section) {
            case .main: content.text = Item.mainSectionTitle
            case .more: content.text = Item.moreSectionTitle
            default: break
            }
            header.contentConfiguration = content
        }
        let footerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { [weak self] footer, _, indexPath in
            var content = UIListContentConfiguration.footer()
            switch self?.dataSource?.sectionIdentifier(for: indexPath.section) {
            case .main: content.text = Item.mainSectionNote
            case .more: content.text = Item.moreSectionNote
            case .option(let index): content.text = self?.options[index].footer
            case .actions, nil: break
            }
            footer.contentConfiguration = content
        }

        let dataSource = UICollectionViewDiffableDataSource<Section, Cell>(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .row(let id):
                collectionView.dequeueConfiguredReusableCell(using: rowRegistration, for: indexPath, item: id)
            case .action, .addSeparator, .addRowSeparator, .reset, .empty:
                collectionView.dequeueConfiguredReusableCell(using: actionRegistration, for: indexPath, item: item)
            case .option(let index):
                collectionView.dequeueConfiguredReusableCell(using: optionRegistration, for: indexPath, item: index)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            if kind == UICollectionView.elementKindSectionHeader {
                collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
            } else {
                collectionView.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath)
            }
        }
        dataSource.reorderingHandlers.canReorderItem = { item in
            if case .row = item { true } else { false }
        }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            guard let self else { return }
            let rowsByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            let rowsIn = { (section: Section) in
                transaction.finalSnapshot.itemIdentifiers(inSection: section).compactMap { cell in
                    if case .row(let id) = cell { rowsByID[id] } else { nil }
                }
            }
            // 境目を持たない並びには、境目の後ろのセクションがない。
            rows = rowsIn(.main) + rows.filter { $0.element == .more } + (Item.hasMoreSection ? rowsIn(.more) : [])
            save()
            // セクションが空になったり空でなくなったりしたら、「なし」の行を出し入れする。並べ替えを当てている最中には当てられないので、終えてから当てる。
            let placeholdersChanged = ([Section.main] + (Item.hasMoreSection ? [.more] : [])).contains { section in
                rowsIn(section).isEmpty != transaction.finalSnapshot.itemIdentifiers(inSection: section).contains(.empty(section))
            }
            if placeholdersChanged {
                Task(.withoutRequests) { @MainActor [weak self] in self?.applySnapshot(animated: !UIAccessibility.isReduceMotionEnabled) }
            }
            refreshDependentRows()
        }
        return dataSource
    }

    private func configure(_ cell: UICollectionViewListCell, for row: Row) {
        let reorder = moveAccessory(for: row, in: cell)
        // セルは種類をまたいで使い回され、インデントは使い回しても残るため、区切り線などの行でも付け直す。
        let index = rows.firstIndex { $0.id == row.id }
        cell.indentationWidth = rowGroupIndentation
        setRowGroupMembership(index.map(rowGroupIndices.contains) == true, of: cell)
        switch row.element {
        case .item(let item, let isVisible):
            var content = UIListContentConfiguration.subtitleCell()
            content.text = item.title
            // 足したタブのように、名前だけでは見分けられない項目にだけ添える。
            content.secondaryText = item.detail
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
            content.image = image(item) ?? UIImage(systemName: item.symbolName(favouriteIcon: favouriteIcon))
            cell.contentConfiguration = content
            let toggle = UISwitch()
            toggle.isOn = isVisible
            toggle.isEnabled = canSwitch(row.id)
            toggle.addAction(UIAction { [weak self, id = row.id] action in
                guard let toggle = action.sender as? UISwitch else { return }
                self?.setVisible(toggle.isOn, id: id)
            }, for: .valueChanged)
            switchesByCell.setObject(RowSwitch(rowID: row.id, toggle: toggle), forKey: cell)
            cell.accessories = [.customView(configuration: .init(customView: toggle, placement: .trailing())), reorder]
        case .separator:
            cell.contentConfiguration = UIHostingConfiguration { SeparatorRow() }
            cell.accessories = [reorder]
        case .rowSeparator(let size):
            cell.contentConfiguration = UIHostingConfiguration { [weak self, id = row.id] in
                RowSeparatorRow(size: size) { self?.setRowSize($0, id: id) }
                    // セルを使い回しても、前の行で選んだ大きさを持ち越さない。
                    .id(id)
            }
            cell.accessories = [reorder]
        case .more:
            // 境目は行として出さず、セクションの分かれ目にする。
            break
        case .unavailable:
            // 新しいバージョンが足した項目。動かせるが、表示を切り替えたり消したりはできない（docs/settings-storage.md）。
            // ほかの項目と名前の先頭を揃えるため、アイコンの列に、不明な項目を表すアイコンを置く。
            var content = UIListContentConfiguration.subtitleCell()
            content.text = SettingsTexts.unavailableItem
            content.textProperties.color = .secondaryLabel
            content.image = UIImage(systemName: "questionmark.circle")
            content.imageProperties.tintColor = .secondaryLabel
            cell.contentConfiguration = content
            cell.accessories = [reorder]
        }
    }

    /// 行を移動するコントロール。通常はドラッグ用の並べ替えハンドルで、ボタンで動かすときは上下のボタンを置く。端の行では、動けない方向のボタンを無効にする。
    private func moveAccessory(for row: Row, in cell: UICollectionViewListCell) -> UICellAccessory {
        guard movesWithButtons else { return .reorder(displayed: .always, options: .init(showsVerticalSeparator: false)) }
        let buttons = MenuLayoutMoveButtons(rowID: row.id, side: moveButtonSide) { [weak self, id = row.id] move in self?.moveRow(id: id, move) }
        buttons.update { [self] move in canMove(row.id, move) }
        moveButtonsByCell.setObject(buttons, forKey: cell)
        return .customView(configuration: .init(customView: buttons, placement: .trailing(), reservedLayoutWidth: .actual, maintainsFixedSize: true))
    }

    /// セルに今置いている表示のスイッチ。切り替えられるかを、セルを再描画せずに変えるために持つ。
    private let switchesByCell = NSMapTable<UICollectionViewListCell, RowSwitch>.weakToStrongObjects()

    /// 最後の1つの表示中の項目は、切れなくする。
    private func canSwitch(_ id: UUID) -> Bool {
        guard Item.requiresVisibleItem, case .item(_, true)? = rows.first(where: { $0.id == id })?.element else { return true }
        return visibleItemCount > 1
    }

    /// セルに今置いている上下のボタン。有効かを、セルを再描画せずに変えるために持つ。
    private let moveButtonsByCell = NSMapTable<UICollectionViewListCell, MenuLayoutMoveButtons>.weakToWeakObjects()

    private func canMove(_ id: UUID, _ move: MenuLayoutMove) -> Bool {
        rows.firstIndex { $0.id == id }.flatMap { move.destination(from: $0, count: movableRowCount) } != nil
    }

    /// 上下のボタンの1辺のサイズ。ヒット領域の大きさは、ほかの行のアクセサリーに合わせる。
    private let moveButtonSide: CGFloat = 36

    /// 動かせる行の数。境目の後ろのセクションを出さない並びでは、境目より後ろへ動かすと画面から消えるため、境目の前だけを数える。
    private var movableRowCount: Int {
        Item.hasMoreSection ? rows.count : moreIndex
    }

    /// 並べ替えのドラッグを終えたときと同じく、保存して、行の線とインデントを引き直す。
    private func moveRow(id: UUID, _ move: MenuLayoutMove) {
        guard let index = rows.firstIndex(where: { $0.id == id }), let destination = move.destination(from: index, count: movableRowCount) else { return }
        rows.insert(rows.remove(at: index), at: destination)
        save()
        applySnapshot(animated: !UIAccessibility.isReduceMotionEnabled) { [weak self] in self?.refreshDependentRows() }
    }

    /// 表示スイッチのON/OFF・有効状態と上下ボタンの有効状態は、表示を切り替えたり行を移動・追加・削除したりするたびに変わるため、表示中の行を更新する。
    /// セルを再描画すると、スイッチとボタンが作り直されて入れ替わるアニメーションが右端に出るため、状態だけを更新する。
    /// ドラッグ移動中のセルは取得できないため、並びの適用完了後に呼ぶ。
    private func refreshRowControls() {
        for row in rows where row.element != .more {
            guard let indexPath = dataSource?.indexPath(for: .row(row.id)),
                  let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell else { continue }
            if let rowSwitch = switchesByCell.object(forKey: cell), rowSwitch.rowID == row.id, case .item(_, let isVisible) = row.element {
                rowSwitch.toggle.setOn(isVisible, animated: true)
                rowSwitch.toggle.isEnabled = canSwitch(row.id)
            }
            if movesWithButtons, let buttons = moveButtonsByCell.object(forKey: cell), buttons.rowID == row.id {
                buttons.update { [self] move in canMove(row.id, move) }
            }
        }
    }

    /// 横並びのインデントは、行を足したり消したりし終わってから付け直す。
    private func applySnapshot(animated: Bool, completion: (() -> Void)? = nil) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Cell>()
        // 境目を持たない並びでは、境目の後ろのセクションを出さない。
        let sections: [(Section, ArraySlice<Row>)] = [(.main, rows[..<moreIndex])] + (Item.hasMoreSection ? [(.more, rows[min(moreIndex + 1, rows.endIndex)...])] : [])
        snapshot.appendSections(sections.map(\.0) + [.actions])
        for (section, rows) in sections {
            snapshot.appendItems(rows.isEmpty ? [.empty(section)] : rows.map { .row($0.id) }, toSection: section)
        }
        let buttons: [Cell] = if !Item.supportsSeparators {
            [.reset]
        } else if Item.supportsRowSeparators {
            [.addSeparator, .addRowSeparator, .reset]
        } else {
            [.addSeparator, .reset]
        }
        snapshot.appendItems(actions.indices.map(Cell.action) + buttons, toSection: .actions)
        for index in options.indices {
            snapshot.appendSections([.option(index)])
            snapshot.appendItems([.option(index)], toSection: .option(index))
        }
        dataSource?.apply(snapshot, animatingDifferences: animated) { [weak self] in
            self?.refreshRowGroups()
            self?.refreshRowControls()
            completion?()
        }
    }

    /// 横並びのインデントと行どうしの境界線は、ほかの行の並びや表示で変わるため、並びが変わるたびに更新する。
    /// 境界線は、すべての行にサイズを再計算させて引き直す。並べ替え中、リストは仮位置のIndexPathで線の有無を問い合わせるが、`rows`はドロップするまで元の並びのため、誤った行の判定で引かれてしまう。
    /// 区切り線の行が動くと、その行は前後とも上下に線を引かないままなのに、下の行の判定で線を引いて残ることがあるため、対象行を絞り込まない。
    /// レイアウトを無効化（invalidateLayout）すると、対象行を絞っても画面外の行の計測済み高さが見積もりの高さに戻ってリスト全体の高さが縮み、
    /// 下のほうまでスクロールしているとドロップ直後に持ち上げていた行が離れた位置に描かれてから戻るため、セル単位でサイズを再計算させる。
    /// 画面外の行はセルが存在しないため、画面に表示されるタイミングで再計算させる。
    private func refreshDependentRows() {
        refreshRowGroups()
        for row in rows where row.element != .more {
            if let indexPath = dataSource?.indexPath(for: .row(row.id)), let cell = collectionView.cellForItem(at: indexPath) {
                cell.invalidateIntrinsicContentSize()
            } else {
                rowsWithStaleSeparators.insert(row.id)
            }
        }
    }

    /// 行の上と下に、行どうしの線を引かないか。区切り線の行は自分が線なので、その行と上下の行には引かない。
    private static func hiddenSeparators(at index: Int, in rows: [Row]) -> HiddenSeparators {
        let isSeparator = { (index: Int) in rows.indices.contains(index) && rows[index].element.isSeparator }
        return HiddenSeparators(
            top: isSeparator(index) || isSeparator(index - 1),
            bottom: isSeparator(index) || isSeparator(index + 1)
        )
    }

    private struct HiddenSeparators: Equatable {
        var top: Bool
        var bottom: Bool
    }

    /// 横並びのインデントは、グループの項目の表示を切り替えても変わる。
    /// data sourceへの`apply`で再描画すると、ほかの行のスイッチまで以後のタップに反応しなくなったため、見えているセルのインデントだけを変える。
    /// 見えていない行は、出てくるときに今の行から作られる。
    private func refreshRowGroups() {
        let members = rowGroupIndices
        // 視差効果を減らす設定では動かさない（docs/vision.mdの「タイムラインの動き」）。
        let duration = UIAccessibility.isReduceMotionEnabled ? 0 : AppDependencies.tuning.value(of: TuningCatalog.menuLayoutIndentDuration)
        UIView.animateSpring(duration: duration, in: collectionView) { [self] in
            for (index, row) in rows.enumerated() {
                guard case .item = row.element,
                      let indexPath = dataSource?.indexPath(for: .row(row.id)),
                      let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell else { continue }
                setRowGroupMembership(members.contains(index), of: cell)
            }
            collectionView.layoutIfNeeded()
        }
    }

    /// 横並びに入る項目は、インデントし、インデントの見えないVoiceOverでは横に並ぶことを読み上げる。
    private func setRowGroupMembership(_ isMember: Bool, of cell: UICollectionViewListCell) {
        cell.indentationLevel = isMember ? 1 : 0
        cell.accessibilityHint = isMember ? SettingsTexts.MenuLayout.rowGroupHint : nil
    }

    /// 横並びに入る項目のインデントの幅。既定の幅では、アイコンがずれて見えるだけで、グループに見えないため広げる。
    private let rowGroupIndentation: CGFloat = 24

    /// メニューで横に並ぶ項目の、`rows`の中の位置。
    private var rowGroupIndices: Set<Int> {
        Self.rowGroupIndices(in: rows.map(\.element))
    }

    /// 横並びの区切り線の下で、メニューで横に並ぶ項目と、その間に挟まる隠した項目の位置。インデントして、どこまでが横に並ぶかを見せる。
    /// 区切り線か「その他」の境目でグループが終わり、表示する項目がその大きさで横に並ぶ数に達したあとの項目は、ふだんの行で出るので含めない。
    /// 境目の後ろで横並びが効かない並び（投稿欄のツールバー）では、境目の後ろの項目を含めない。
    static func rowGroupIndices(in elements: [MenuLayout<Item>.Element]) -> Set<Int> {
        var indices: Set<Int> = []
        var remaining = 0
        var arrangesRows = true
        for (index, element) in elements.enumerated() {
            switch element {
            case .rowSeparator(let size):
                remaining = arrangesRows ? size.capacity : 0
            case .separator:
                remaining = 0
            case .more:
                remaining = 0
                arrangesRows = Item.arrangesRowsInMoreSection
            case .item(_, let isVisible):
                guard remaining > 0 else { continue }
                indices.insert(index)
                if isVisible { remaining -= 1 }
            case .unavailable:
                // メニューに出さないので、横に並べる数に数えない。
                continue
            }
        }
        return indices
    }

    /// 行は再描画しない。行のラベルは行が自分で持つ選択で変わり、インデントは見えているセルだけを変える。
    private func setRowSize(_ size: MenuRowSize, id: UUID) {
        guard let index = rows.firstIndex(where: { $0.id == id }), case .rowSeparator = rows[index].element else { return }
        rows[index].element = .rowSeparator(size)
        save()
        refreshRowGroups()
    }

    private func setVisible(_ isVisible: Bool, id: UUID) {
        guard let index = rows.firstIndex(where: { $0.id == id }), case .item(let item, _) = rows[index].element else { return }
        rows[index].element = .item(item, isVisible: isVisible)
        save()
        refreshRowGroups()
        refreshRowControls()
    }

    /// 表示する項目の数。
    private var visibleItemCount: Int {
        rows.count { if case .item(_, true) = $0.element { true } else { false } }
    }

    private func removeRow(id: UUID) {
        rows.removeAll { $0.id == id }
        save()
        applySnapshot(animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func insert(_ element: MenuLayout<Item>.Element, at index: Int) {
        rows.insert(Row(element: element), at: index)
        save()
        applySnapshot(animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func save() {
        onChange(MenuLayout(elements: rows.map(\.element)))
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let index = rowIndex(at: indexPath), rowsWithStaleSeparators.remove(rows[index].id) != nil else { return }
        cell.invalidateIntrinsicContentSize()
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource?.sectionIdentifier(for: indexPath.section) == .actions
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource?.itemIdentifier(for: indexPath) {
        // 足した区切り線は、選択したボタンのすぐ上に出るよう、並びのいちばん下に置く。ほかの場所に置くと、画面の外に入って、どこに足されたか分からないことがある。
        case .addSeparator:
            insert(.separator, at: rows.endIndex)
        case .addRowSeparator:
            insert(.rowSeparator(.medium), at: rows.endIndex)
        case .action(let index):
            actions[index].handler()
        case .reset:
            if let onReset {
                onReset()
                return
            }
            rows = Item.defaultLayout.elements.map { Row(element: $0) }
            save()
            applySnapshot(animated: !UIAccessibility.isReduceMotionEnabled)
        case .row, .empty, .option, nil:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let menu = rowMenu(at: indexPaths[0]) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in menu })
    }

    /// 行を長押し（右クリック）して出すメニュー。スワイプで出す「削除」を出す。マウスでは行をスワイプできないため。
    /// ボタンで動かすときは、遠くへ動かす項目も出す。出す項目がなければnil。
    func rowMenu(at indexPath: IndexPath) -> UIMenu? {
        guard let index = rowIndex(at: indexPath) else { return nil }
        let id = rows[index].id
        let moves = [(MenuLayoutMove.toTop, "arrow.up.to.line"), (.toBottom, "arrow.down.to.line")].compactMap { move, symbolName -> UIAction? in
            guard movesWithButtons, move.destination(from: index, count: movableRowCount) != nil else { return nil }
            return UIAction(title: move.title, image: UIImage(systemName: symbolName)) { [weak self] _ in self?.moveRow(id: id, move) }
        }
        let delete: UIAction? = switch rows[index].element {
        case .item(let item, _) where itemDeletion?.canDelete(item) == true:
            UIAction(title: SettingsTexts.delete, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.requestDeletion(of: item) }
        case .separator, .rowSeparator:
            UIAction(title: SettingsTexts.delete, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.removeRow(id: id) }
        default:
            nil
        }
        let sections = [moves, delete.map { [$0] } ?? []].filter { !$0.isEmpty }
        guard !sections.isEmpty else { return nil }
        return UIMenu(children: sections.map { UIMenu(options: .displayInline, children: $0) })
    }

    /// 並べ替えは並びの2つのセクションの中だけで行い、下のボタンの間には入れない。セクションをまたいで動かせる。
    func collectionView(
        _ collectionView: UICollectionView,
        targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath,
        atCurrentIndexPath currentIndexPath: IndexPath,
        toProposedIndexPath proposedIndexPath: IndexPath
    ) -> IndexPath {
        guard let dataSource, let more = dataSource.index(for: .more) else { return proposedIndexPath }
        if proposedIndexPath.section <= more { return proposedIndexPath }
        // 下のボタンの上に来たら、「その他」のセクションの最後に置く。動かしている行がそのセクションにあれば、その行の分だけ数が減る。
        let count = dataSource.snapshot().numberOfItems(inSection: .more) - (originalIndexPath.section == more ? 1 : 0)
        return IndexPath(item: count, section: more)
    }
}

private struct SeparatorRow: View {
    var body: some View {
        HStack(spacing: 12) {
            SeparatorLine()
            Text(SettingsTexts.MenuLayout.separator)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
            SeparatorLine()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SettingsTexts.MenuLayout.separator)
    }
}

/// 横並びの区切り線の行。ラベルを選択すると、横に並べる大きさを選ぶメニューを出す。
private struct RowSeparatorRow: View {
    @State private var size: MenuRowSize
    private let onChange: (MenuRowSize) -> Void

    init(size: MenuRowSize, onChange: @escaping (MenuRowSize) -> Void) {
        _size = State(initialValue: size)
        self.onChange = onChange
    }

    var body: some View {
        HStack(spacing: 12) {
            SeparatorLine()
            Menu {
                // Pickerの選択肢は、メニューでサブタイトルを出さない。
                ForEach(MenuRowSize.allCases, id: \.self) { choice in
                    Toggle(isOn: Binding { size == choice } set: { if $0 { size = choice } }) {
                        Image(choice.symbolName)
                        Text(choice.title)
                        Text(choice.capacityTitle)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Label(size.rowTitle, image: size.symbolName)
                        // リストの行の中では、指定しないとアイコンだけになる。
                        .labelStyle(.titleAndIcon)
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
            }
            // 区切り線の行のラベルなので、ティントカラーにせず、前からの控えめな色のままにする。選択できることはシェブロンで示す。
            .buttonStyle(.plain)
            .accessibilityLabel(SettingsTexts.MenuLayout.rowSeparatorAccessibilityLabel)
            .accessibilityValue(size.title)
            SeparatorLine()
        }
        .onChange(of: size) { _, size in onChange(size) }
    }
}

extension MenuRowSize {
    /// 並びの形を表すカスタムシンボル（`Symbols.xcassets`）の名前。
    var symbolName: String {
        switch self {
        case .medium: "menu.row.icons.and.names"
        case .small: "menu.row.icons"
        }
    }
}

private struct SeparatorLine: View {
    var body: some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(height: 1)
    }
}

private extension MenuLayout.Element {
    /// 区切り線の仲間か。行どうしの線を引かず、スワイプで消せる。
    var isSeparator: Bool {
        switch self {
        case .separator, .rowSeparator: true
        case .item, .more, .unavailable: false
        }
    }
}

/// 並びの項目の行に置いた、表示のスイッチ。セルが別の行に使い回されても取り違えないよう、行のIDと組にする。
private final class RowSwitch {
    let rowID: UUID
    let toggle: UISwitch

    init(rowID: UUID, toggle: UISwitch) {
        self.rowID = rowID
        self.toggle = toggle
    }
}

/// 並びの行の、上と下に動かすボタン。
private final class MenuLayoutMoveButtons: UIStackView {
    let rowID: UUID
    private let buttons: [(MenuLayoutMove, UIButton)]

    init(rowID: UUID, side: CGFloat, onMove: @escaping @MainActor (MenuLayoutMove) -> Void) {
        self.rowID = rowID
        buttons = [(MenuLayoutMove.up, "chevron.up"), (.down, "chevron.down")].map { move, symbolName in
            let button = UIButton(configuration: .plain(), primaryAction: UIAction(image: UIImage(systemName: symbolName)) { _ in onMove(move) })
            button.accessibilityLabel = move.title
            return (move, button)
        }
        super.init(frame: .zero)
        buttons.forEach { addArrangedSubview($0.1) }
        // カスタムアクセサリーはAuto Layoutからサイズを求めず既定幅しか領域を取らないため、明示的にサイズを指定してその幅を確保させる。
        frame.size = CGSize(width: side * CGFloat(buttons.count), height: side)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(canMove: (MenuLayoutMove) -> Bool) {
        for (move, button) in buttons {
            button.isEnabled = canMove(move)
        }
    }
}
