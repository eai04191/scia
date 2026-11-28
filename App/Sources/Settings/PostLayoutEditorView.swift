import SciaCore
import SwiftUI
import UIKit

/// レイアウトの木をリストで直す画面。上に見本、下に木のリストを置く。決まりはdocs/post-layout.mdの「編集画面」にある。
/// リストは`PostLayoutTreeViewController`で、UIKitのアウトラインのリストで作る。つまみをつかんで、別の箱へもドラッグで移すため。
struct PostLayoutEditorView: View {
    @Bindable var settings: AppSettings
    @State private var samples: AppearanceSamples
    @State private var tree: PostLayoutTree
    /// 木を変えた回数。変えるたびに見本の高さを合わせ直す。並び方が変わると、見本の高さも大きく変わるため。
    @State private var revision = 0
    @State private var selected: PostLayoutTree.ID?
    /// 見本に出す分類。nilなら、部品の少ない投稿1件だけ。メディアやリンクカードを置いた場所は、その分類の見本で確かめる。
    @State private var sampleGroup: AppearanceGroup.ID?
    @State private var confirmsTidy = false
    @Environment(\.colorScheme) private var colorScheme

    init(settings: AppSettings, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        _samples = State(initialValue: AppearanceSamples(settings: settings, tuning: tuning, now: now()))
        _tree = State(initialValue: PostLayoutTree(settings.postLayout))
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                FittedAppearancePreview(
                    timeline: samples.timeline,
                    entries: samples.entries(colorScheme: colorScheme, groups: Set([sampleGroup].compactMap(\.self))),
                    heightLimit: geometry.size.height * AppearanceGroupEditorView.previewHeightLimit,
                    fitRevision: revision
                )
                Divider()
                PostLayoutTreeList(tree: tree, onChange: apply, onSelect: { selected = $0 })
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .navigationTitle(PostLayoutEditorTexts.title)
        .navigationBarTitleDisplayMode(.inline)
        .presetEditingSubtitle(settings)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PostLayoutSamplePicker(selection: $sampleGroup)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    confirmsTidy = true
                } label: {
                    Label(PostLayoutEditorTexts.tidySpacing, systemImage: "ruler")
                }
                .disabled(tree.isEmpty)
                .confirmationDialog(PostLayoutEditorTexts.tidyConfirmation, isPresented: $confirmsTidy, titleVisibility: .visible) {
                    Button(PostLayoutEditorTexts.tidy) {
                        tree.tidyingSpacing(in: tree.root.id).map(apply)
                    }
                }
            }
        }
        .onChange(of: sampleGroup) {
            revision += 1
        }
        .navigationDestination(item: $selected) { id in
            PostLayoutItemView(id: id, tree: tree, revision: revision, settings: settings, sampleGroup: sampleGroup, onChange: apply)
        }
        .onChange(of: settings.postLayout) { _, layout in
            // 親に従わせたときのように、この画面の外で変わったら、木を作り直す。
            guard layout != tree.layout else { return }
            tree = PostLayoutTree(layout)
            revision += 1
            // 作り直した木では箱のIDが振り直されるので、開いている指定の画面は閉じる。開いたままだと、別の箱を指す。
            selected = nil
        }
    }

    private func apply(_ changed: PostLayoutTree) {
        guard changed != tree else { return }
        tree = changed
        revision += 1
        settings.postLayout = changed.layout
    }
}

/// 見本に出す分類を選ぶメニュー。
private struct PostLayoutSamplePicker: View {
    @Binding var selection: AppearanceGroup.ID?

    var body: some View {
        Menu {
            Picker(PostLayoutEditorTexts.sample, selection: $selection) {
                Text(PostLayoutEditorTexts.basicSample).tag(AppearanceGroup.ID?.none)
                ForEach(AppearanceCatalog.groups) { group in
                    Text(group.title).tag(AppearanceGroup.ID?.some(group.id))
                }
            }
        } label: {
            Label(PostLayoutEditorTexts.sample, systemImage: "rectangle.stack")
        }
    }
}

private struct PostLayoutTreeList: UIViewControllerRepresentable {
    let tree: PostLayoutTree
    let onChange: (PostLayoutTree) -> Void
    let onSelect: (PostLayoutTree.ID) -> Void

    func makeUIViewController(context: Context) -> PostLayoutTreeViewController {
        PostLayoutTreeViewController(tree: tree)
    }

    func updateUIViewController(_ controller: PostLayoutTreeViewController, context: Context) {
        controller.onChange = onChange
        controller.onSelect = onSelect
        controller.update(tree)
    }
}

/// レイアウトの木のリスト。ルートの箱を1行目に置き、中の子を字下げして並べる。最後の節に置いていない部品を並べる。
final class PostLayoutTreeViewController: UIViewController, UICollectionViewDelegate {
    var onChange: (PostLayoutTree) -> Void = { _ in }
    var onSelect: (PostLayoutTree.ID) -> Void = { _ in }

    private enum Section: Hashable {
        case tree
        case unplaced
    }

    private enum Cell: Hashable {
        case node(PostLayoutTree.ID)
        case unplaced(PostLayoutPart)
        /// 置いていない部品の節の空白。いつも並べ、何度でも置ける。
        case unplacedSpacer
        /// 何も置いていないときの木の節の行。空の節には指を離せる場所がなく、置いていない部品をドラッグで置けないため、置く場所にする。
        case empty
    }

    private var tree: PostLayoutTree
    /// 閉じた箱。並べ直しても閉じたままにする。
    private var collapsed: Set<PostLayoutTree.ID> = []
    private var dataSource: UICollectionViewDiffableDataSource<Section, Cell>?
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    /// MacのDesigned for iPadでは、一覧の並べ替えのドラッグがボタンを離しても終わらないため、ドラッグせず行のメニューで動かす（docs/menus.md）。
    private let movesWithMenu: Bool

    init(tree: PostLayoutTree, movesWithMenu: Bool = ProcessInfo.processInfo.isiOSAppOnMac) {
        self.tree = tree
        self.movesWithMenu = movesWithMenu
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
        collectionView.dragInteractionEnabled = !movesWithMenu
        view.addSubview(collectionView)
        configureDataSource()
        applySnapshots(animated: false)
    }

    /// 木が変わったら並べ直す。
    func update(_ tree: PostLayoutTree) {
        guard tree != self.tree else { return }
        self.tree = tree
        applySnapshots(animated: true)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            // 置いていない部品の節には、空白をいつも並べるので、見出しもいつも出す。
            let showsHeader = self?.dataSource?.sectionIdentifier(for: index) == .unplaced
            configuration.headerMode = showsHeader ? .supplementary : .none
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
    }

    private func configureDataSource() {
        let nodeCell = UICollectionView.CellRegistration<UICollectionViewListCell, PostLayoutTree.ID> { [weak self] cell, _, id in
            self?.configure(cell, for: id)
        }
        let unplacedCell = UICollectionView.CellRegistration<UICollectionViewListCell, PostLayoutPart> { [weak self] cell, _, part in
            var content = cell.defaultContentConfiguration()
            content.text = PostLayoutEditorTexts.title(of: part)
            cell.contentConfiguration = content
            var accessories: [UICellAccessory] = [.insert(displayed: .always) { [weak self] in self?.place(part) }]
            if self?.movesWithMenu == false {
                accessories.append(.reorder(displayed: .always))
            }
            cell.accessories = accessories
        }
        let spacerCell = UICollectionView.CellRegistration<UICollectionViewListCell, Cell> { [weak self] cell, _, _ in
            var content = cell.defaultContentConfiguration()
            content.text = PostLayoutEditorTexts.spacer
            cell.contentConfiguration = content
            var accessories: [UICellAccessory] = [.insert(displayed: .always) { [weak self] in self?.change(self?.tree.placingSpacer()) }]
            if self?.movesWithMenu == false {
                accessories.append(.reorder(displayed: .always))
            }
            cell.accessories = accessories
        }
        let emptyCell = UICollectionView.CellRegistration<UICollectionViewListCell, Cell> { cell, _, _ in
            var content = cell.defaultContentConfiguration()
            content.text = PostLayoutEditorTexts.emptyTree
            content.textProperties.color = .secondaryLabel
            cell.contentConfiguration = content
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { header, _, _ in
            var content = UIListContentConfiguration.header()
            content.text = PostLayoutEditorTexts.unplacedSection
            header.contentConfiguration = content
        }
        let dataSource = UICollectionViewDiffableDataSource<Section, Cell>(collectionView: collectionView) { collectionView, indexPath, cell in
            switch cell {
            case .node(let id): collectionView.dequeueConfiguredReusableCell(using: nodeCell, for: indexPath, item: id)
            case .unplaced(let part): collectionView.dequeueConfiguredReusableCell(using: unplacedCell, for: indexPath, item: part)
            case .empty: collectionView.dequeueConfiguredReusableCell(using: emptyCell, for: indexPath, item: cell)
            case .unplacedSpacer: collectionView.dequeueConfiguredReusableCell(using: spacerCell, for: indexPath, item: cell)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        // 閉じた箱の行には中の部品を添えるので、開閉したら行の名前を描き直す。
        dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] cell in
            guard case .node(let id) = cell else { return }
            self?.collapsed.insert(id)
            self?.redrawRow(of: id)
        }
        dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] cell in
            guard case .node(let id) = cell else { return }
            self?.collapsed.remove(id)
            self?.redrawRow(of: id)
        }
        dataSource.reorderingHandlers.canReorderItem = { [weak self] cell in
            guard let self else { return false }
            return cell != .node(tree.root.id) && cell != .empty
        }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            self?.reorder(transaction)
        }
        self.dataSource = dataSource
    }

    private func configure(_ cell: UICollectionViewListCell, for id: PostLayoutTree.ID) {
        guard let item = tree.item(id) else { return }
        var content = cell.defaultContentConfiguration()
        content.text = Self.title(of: item)
        // 箱の行は、文字を小さく薄くして、部品の行と見分ける。アイコンで見分けると、深い段ほど名前の幅が足りなくなるため。
        if let box = item.box {
            let font = UIFont.preferredFont(forTextStyle: .subheadline)
            content.textProperties.font = font
            content.textProperties.color = .secondaryLabel
            if collapsed.contains(id) {
                let title = PostLayoutEditorTexts.collapsedTitle(of: box.kind, parts: PostLayoutTree.parts(in: item))
                content.attributedText = ListSeparator.attributedString(title.text, separators: title.separators, font: font, attributes: [.foregroundColor: UIColor.secondaryLabel])
                cell.accessibilityLabel = title.spoken
            } else {
                cell.accessibilityLabel = nil
            }
        }
        // グリッドの子には、詰めた結果のマスを薄い文字で添える。
        if let place = tree.cell(of: id) {
            content.secondaryText = PostLayoutEditorTexts.cell(row: place.row, rowSpan: place.rowSpan, column: place.column, columnSpan: place.columnSpan)
            content.secondaryTextProperties.color = .secondaryLabel
            content.prefersSideBySideTextAndSecondaryText = true
        }
        cell.contentConfiguration = content
        var accessories: [UICellAccessory] = []
        if item.box != nil {
            accessories.append(.outlineDisclosure(options: .init(style: .cell)))
        }
        if id != tree.root.id, !movesWithMenu {
            accessories.append(.reorder(displayed: .always))
        }
        cell.accessories = accessories
    }

    /// 箱の種類のアイコン。行のメニューの「横並びで囲む」「縦並びで囲む」「グリッドで囲む」と同じもの。
    static func symbolName(of kind: PostLayout.BoxKind) -> String {
        switch kind {
        case .horizontal: "rectangle.split.2x1"
        case .vertical: "rectangle.split.1x2"
        case .grid: "square.grid.2x2"
        }
    }

    /// 見えている行の名前を描き直す。開閉の受け口はリストが並べ直している途中に呼ばれるので、並べ直し終えてから描く。
    private func redrawRow(of id: PostLayoutTree.ID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let indexPath = dataSource?.indexPath(for: .node(id)), let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell else { return }
            configure(cell, for: id)
        }
    }

    private static func title(of item: PostLayoutTree.Item) -> String {
        switch item.id {
        case .part(let part): PostLayoutEditorTexts.title(of: part)
        case .box: PostLayoutEditorTexts.title(of: item.box?.kind ?? .vertical)
        case .spacer: PostLayoutEditorTexts.spacer
        }
    }

    private func applySnapshots(animated: Bool) {
        guard let dataSource else { return }
        if dataSource.snapshot().sectionIdentifiers.isEmpty {
            var sections = NSDiffableDataSourceSnapshot<Section, Cell>()
            sections.appendSections([.tree, .unplaced])
            dataSource.apply(sections, animatingDifferences: false)
        }
        var outline = NSDiffableDataSourceSectionSnapshot<Cell>()
        func append(_ item: PostLayoutTree.Item, to parent: Cell?) {
            let cell = Cell.node(item.id)
            outline.append([cell], to: parent)
            guard item.box != nil else { return }
            for child in item.children {
                append(child, to: cell)
            }
            if !collapsed.contains(item.id) {
                outline.expand([cell])
            }
        }
        // 何も置いていなければ、ルートの行も出さない。部品は、置いていない部品の節から置く。
        if tree.isEmpty {
            outline.append([.empty])
        } else {
            append(tree.root, to: nil)
        }
        dataSource.apply(outline, to: .tree, animatingDifferences: animated)
        var unplaced = NSDiffableDataSourceSectionSnapshot<Cell>()
        unplaced.append(tree.unplacedParts.map(Cell.unplaced) + [.unplacedSpacer])
        dataSource.apply(unplaced, to: .unplaced, animatingDifferences: animated)
        collectionView.collectionViewLayout.invalidateLayout()
        // 行の名前は木から読むので、IDの変わらない行も描き直す（箱の向きを変えたときなど）。見えていない行は、出るときに描く。
        // diffable data sourceのリストでは`reconfigureItems(at:)`を呼べず、階層を持つ節の中身を通常のスナップショットで当て直すと開閉が崩れるため、セルを直接描き直す。
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard case .node(let id) = dataSource.itemIdentifier(for: indexPath), let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell else { continue }
            configure(cell, for: id)
        }
    }

    /// ドラッグで並べ替えた並びで木を作り直す。作り直せない並び（ルートの外へ出した、部品の下に入れた、上限を超えた）なら、前の並びに戻す。
    private func reorder(_ transaction: NSDiffableDataSourceTransaction<Section, Cell>) {
        guard let outline = transaction.sectionTransactions.first(where: { $0.sectionIdentifier == .tree })?.finalSnapshot
            ?? dataSource?.snapshot(for: .tree) else { return }
        func id(of cell: Cell) -> PostLayoutTree.ID? {
            switch cell {
            case .node(let id): id
            case .unplaced(let part): .part(part)
            case .unplacedSpacer: .newSpacer
            case .empty: nil
            }
        }
        // 何も置いていない木ではルートの行を出していないので、一番上の段に置いた部品をルートの箱の子にする。
        // 何も置いていない木ではルートの行を出していないので、置く場所の行のまわりに置いた部品をルートの箱の子にする。
        let rootChildren: [Cell]? = tree.isEmpty ? outline.rootItems.filter { $0 != .empty } : outline.rootItems == [.node(tree.root.id)] ? nil : []
        let changed: PostLayoutTree? = rootChildren == [] ? nil : tree.rearranged { parent in
            if parent == tree.root.id, let rootChildren { return rootChildren.compactMap(id(of:)) }
            return outline.items.filter { outline.parent(of: $0) == .node(parent) }.compactMap(id(of:))
        }
        if let changed {
            tree = changed
            onChange(changed)
        }
        // 並べ替えの受け口は、リストがスナップショットを当てている途中に呼ばれ、その中で当て直すと止まるため、当て終えてから当て直す。
        DispatchQueue.main.async { [weak self] in
            self?.applySnapshots(animated: true)
        }
    }

    private func place(_ part: PostLayoutPart) {
        change(tree.placing(part))
    }

    private func change(_ changed: PostLayoutTree?) {
        guard let changed else { return }
        tree = changed
        onChange(changed)
        applySnapshots(animated: true)
    }

    // MARK: UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .node(let id) = dataSource?.itemIdentifier(for: indexPath) else { return }
        onSelect(id)
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .node = dataSource?.itemIdentifier(for: indexPath) { true } else { false }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        // 置く場所の行には、できる操作がない。
        guard indexPaths.count == 1, let cell = dataSource?.itemIdentifier(for: indexPaths[0]), cell != .empty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            return UIMenu(children: menuElements(for: cell))
        })
    }

    private func menuElements(for cell: Cell) -> [UIMenuElement] {
        // 押せるかはメニューを開いたときの木で決め、押したときは、その時点の木に操作を当てる。開いたあとに別の窓で変えた分を巻き戻さないため。
        func action(_ title: String, _ symbol: String, attributes: UIMenuElement.Attributes = [], _ operation: @escaping (PostLayoutTree) -> PostLayoutTree?) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), attributes: operation(tree) == nil ? attributes.union(.disabled) : attributes) { [weak self] _ in
                guard let self else { return }
                change(operation(tree))
            }
        }
        switch cell {
        case .empty:
            return []
        case .unplaced(let part):
            return [action(PostLayoutEditorTexts.place, "plus") { $0.placing(part) }]
        case .unplacedSpacer:
            return [action(PostLayoutEditorTexts.place, "plus") { $0.placingSpacer() }]
        case .node(let id):
            let boxes: [UIMenuElement] = [
                action(PostLayoutEditorTexts.wrapInHorizontal, Self.symbolName(of: .horizontal)) { $0.wrapping(id, in: .horizontal) },
                action(PostLayoutEditorTexts.wrapInVertical, Self.symbolName(of: .vertical)) { $0.wrapping(id, in: .vertical) },
                action(PostLayoutEditorTexts.wrapInGrid, Self.symbolName(of: .grid)) { $0.wrapping(id, in: .grid) },
            ]
            // ルートの箱は動かせず、ほどけないので、囲むのと外すだけを出す。
            guard id != tree.root.id else {
                return boxes + [action(PostLayoutEditorTexts.remove, "minus.circle", attributes: .destructive) { $0.removing(id) }]
            }
            let move = UIMenu(options: .displayInline, children: [
                action(PostLayoutEditorTexts.moveUp, "arrow.up") { $0.movingUp(id) },
                action(PostLayoutEditorTexts.moveDown, "arrow.down") { $0.movingDown(id) },
                action(PostLayoutEditorTexts.moveIntoPrevious, "arrow.turn.up.right") { $0.movingIntoPrevious(id) },
                action(PostLayoutEditorTexts.moveOut, "arrow.turn.down.left") { $0.movingOut(id) },
            ])
            var wrap = boxes
            if case .box = id {
                wrap.append(action(PostLayoutEditorTexts.unwrap, "rectangle.dashed") { $0.unwrapping(id) })
            }
            var elements: [UIMenuElement] = [move, UIMenu(options: .displayInline, children: wrap)]
            // 箱は中の部品ごと外し、中の部品は置いていない部品に並ぶ。
            elements.append(action(PostLayoutEditorTexts.remove, "minus.circle", attributes: .destructive) { $0.removing(id) })
            return elements
        }
    }
}
