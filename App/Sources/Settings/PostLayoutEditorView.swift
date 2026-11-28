import SciaCore
import SwiftUI
import UIKit

/// 見本の基本の投稿に足す要素を選ぶボタン。選択すると、要素を並べたリストをポップオーバーで出す。いくつでも選べる。
/// メニューにしないのは、メニューは開いたまま項目を変えると、全体をクロスフェードで入れ替え、スクロールの位置もずらすため。
struct PostLayoutSamplePicker: View {
    @Binding var selection: Set<AppearanceSampleElement>
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label(PostLayoutEditorTexts.sample, systemImage: "rectangle.stack")
        }
        .accessibilityValue(PostLayoutEditorTexts.sampleAccessibilityValue(selection))
        .popover(isPresented: $isPresented, as: .transient) {
            // メニューと同じ見た目にするため、リストの箱は使わず、行を詰めて並べ、セクションのあいだに区切り線を引く。
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(AppearanceSampleElement.sections.enumerated()), id: \.offset) { index, section in
                        if index > 0 {
                            Divider()
                                .padding(.vertical, 6)
                        }
                        ForEach(section, id: \.self) { element in
                            row(element)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: 280)
            .presentationCompactAdaptation(.popover)
        }
    }

    /// 行。チェックマークはメニューと同じく左の列に出し、選んでいない行でも列を空けておく。
    private func row(_ element: AppearanceSampleElement) -> some View {
        let isSelected = selection.contains(element)
        return Button {
            if isSelected { selection.remove(element) } else { selection.insert(element) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .imageScale(.small)
                    .fontWeight(.semibold)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 20)
                Text(element.title)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(SampleRowButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 見本の要素の行の、押されている状態の見た目。メニューの行と同じく、地を薄く付ける。
private struct SampleRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear))
    }
}

/// レイアウトの編集画面の、投稿か通知かで変わるところ。
nonisolated protocol LayoutEditorKind: SendableMetatype {
    associatedtype Part: LayoutPart
    /// 部品の行と、部品に結び付かない分類の行が開く画面。
    associatedtype Page: Hashable & Sendable
    static func title(of part: Part) -> String
    /// 部品の見た目の項目を並べた画面。変えた項目があれば、部品の行に点を添える。
    static func page(of part: Part) -> Page
    static func title(of page: Page) -> String
    /// 部品の行と分類の行が開く画面を、`scia://`で開く先。
    static func destination(of page: Page) -> AppDestination
    /// 文字のコンテナにする部品の、レイアウトの画面にプッシュする自分の文字の項目を、`scia://`で開く先。
    static func ownTextDestination(of part: Part) -> AppDestination
    /// ツリーの下に並べる、部品に結び付かない分類。
    static var unboundPages: [Page] { get }
    /// 「スレッドで開いた投稿はすべて表示」の行を出すか。
    static var showsRevealsAllPartsInThread: Bool { get }
    static func resetAllConfirmation(parentName: String) -> String
    /// 書き出すファイルの名前。拡張子は付けない。
    static var layoutFileName: String { get }
    /// 子の「表示」の選択肢。
    static var visibilities: [LayoutVisibility] { get }
    /// すべてを戻す行の下に出す説明。なければnil。
    static var resetAllFooter: PathText? { get }
}

/// 投稿のレイアウトの編集画面（docs/post-layout.mdの「編集画面」）。
nonisolated enum PostLayoutEditing: LayoutEditorKind {
    static func title(of part: PostLayoutPart) -> String { PostLayoutEditorTexts.title(of: part) }
    static func page(of part: PostLayoutPart) -> AppearancePage { .part(part) }
    static func title(of page: AppearancePage) -> String { page.title }
    static func destination(of page: AppearancePage) -> AppDestination { AppDestination(appearancePage: page) }
    static func ownTextDestination(of part: PostLayoutPart) -> AppDestination { .appearanceGroup(LayoutEditorScreen.ownTextURLName(of: part)) }
    static var unboundPages: [AppearancePage] { AppearancePage.unboundGroupIDs.map { .group($0) } }
    static let showsRevealsAllPartsInThread = true
    static func resetAllConfirmation(parentName: String) -> String { AppearanceCatalog.resetAllConfirmation(parentName: parentName) }
    static var layoutFileName: String { SettingsTexts.Appearance.layoutFileName }
    static var visibilities: [LayoutVisibility] { LayoutVisibility.allCases }
    static var resetAllFooter: PathText? { nil }
}

/// 引用のレイアウトの編集画面（docs/quote-layout.mdの「「引用の見た目」」）。
nonisolated enum QuoteLayoutEditing: LayoutEditorKind {
    static func title(of part: QuoteLayoutPart) -> String { QuoteLayoutEditorTexts.title(of: part) }
    static func page(of part: QuoteLayoutPart) -> AppearancePage { .quotePart(part) }
    static func title(of page: AppearancePage) -> String { page.title }
    static func destination(of page: AppearancePage) -> AppDestination { AppDestination(appearancePage: page) }
    static func ownTextDestination(of part: QuoteLayoutPart) -> AppDestination { .quoteAppearancePage(LayoutEditorScreen.ownTextURLName(of: part)) }
    static var unboundPages: [AppearancePage] { [.quoteBox] }
    static let showsRevealsAllPartsInThread = false
    static func resetAllConfirmation(parentName: String) -> String { QuoteLayoutEditorTexts.resetAllConfirmation(parentName: parentName) }
    static var layoutFileName: String { QuoteLayoutEditorTexts.layoutFileName }
    /// カードにはアクションバーがないので、「アクションバーを開いたとき」は選べない。
    static var visibilities: [LayoutVisibility] { [.always, .spoilerOpened] }
    static var resetAllFooter: PathText? { nil }
}

/// 通知のレイアウトの編集画面（docs/notification-layout.mdの「編集画面」）。
nonisolated enum NotificationLayoutEditing: LayoutEditorKind {
    static func title(of part: NotificationLayoutPart) -> String { NotificationLayoutEditorTexts.title(of: part) }
    static func page(of part: NotificationLayoutPart) -> NotificationAppearancePage { .part(part) }
    static func title(of page: NotificationAppearancePage) -> String { page.title }
    static func destination(of page: NotificationAppearancePage) -> AppDestination { .notificationAppearanceGroup(page.urlName) }
    static func ownTextDestination(of part: NotificationLayoutPart) -> AppDestination { .notificationAppearanceGroup(LayoutEditorScreen.ownTextURLName(of: part)) }
    static var unboundPages: [NotificationAppearancePage] { NotificationAppearancePage.unboundGroupIDs.map { .group($0) } }
    static let showsRevealsAllPartsInThread = false
    static func resetAllConfirmation(parentName: String) -> String { NotificationAppearanceCatalog.resetAllConfirmation(parentName: parentName) }
    static var layoutFileName: String { NotificationLayoutEditorTexts.layoutFileName }
    /// 通知の行にはアクションバーがないので、「アクションバーを開いたとき」は選べない。
    static var visibilities: [LayoutVisibility] { [.always, .spoilerOpened] }
    static var resetAllFooter: PathText? { SettingsTexts.Appearance.notificationFooter }
}

extension LayoutEditorKind {
    /// 部品の画面と一緒に戻す、その画面の部品。
    static func parts(of page: Page) -> Set<LayoutNodeRef<Part>> {
        Set(Part.allCases.filter { Self.page(of: $0) == page }.map(LayoutNodeRef.part))
    }

    /// ツリーの下のセクションに出す状態。部品の行の点は、外観の値を変えた画面に、レイアウトの値を変えた部品の画面を足して添える。
    @MainActor
    static func footer(appearance modifiedPages: Set<Page>, settings: AppSettings, isLayoutModified: Bool, isAppearanceModified: Bool) -> LayoutTreeFooter<Page> {
        let layout = settings.layoutValueModifications(Part.self)
        return LayoutTreeFooter(
            modifiedPages: modifiedPages.union(layout.modifiedParts.map(Self.page(of:))),
            modifiedKeys: layout.modifiedKeys,
            inheritedKeys: layout.inheritedKeys,
            isLayoutModified: isLayoutModified,
            isAppearanceModified: isAppearanceModified,
            parentName: settings.parentPresetName
        )
    }
}

typealias PostLayoutTreeFooter = LayoutTreeFooter<AppearancePage>
typealias PostLayoutTreeActions = LayoutTreeActions<PostLayoutEditing>
typealias PostLayoutTreeViewController = LayoutTreeViewController<PostLayoutEditing>

/// ツリーの下のセクションに出す状態。
struct LayoutTreeFooter<Page: Hashable>: Equatable {
    /// 既定から変えた項目のある画面。部品の行と分類の行に点を添える。
    var modifiedPages: Set<Page> = []
    /// レイアウトの値を変えたコンテナと空白のID。行に点を添える。
    var modifiedKeys: Set<String> = []
    /// 親のプリセットのレイアウトにあるコンテナと空白のID。行の長押しに、親に従わせる操作を出す。
    var inheritedKeys: Set<String> = []
    var revealsAllPartsInThread = true
    var isRevealsAllPartsInThreadModified = false
    var isLayoutModified = false
    var isAppearanceModified = false
    var parentName = ""
}

/// ツリーのリストから呼ぶ操作。
struct LayoutTreeActions<Kind: LayoutEditorKind> {
    var change: (PartLayoutTree<Kind.Part>) -> Void = { _ in }
    /// ツリーの行か、置いていない部品の行を選択したとき。
    var select: (PartLayoutTree<Kind.Part>.ID) -> Void = { _ in }
    /// 部品に結び付かない分類の行を選択したとき。
    var openPage: (Kind.Page) -> Void = { _ in }
    /// トップの画面の「レイアウト」の行を選択したとき。
    var openLayout: () -> Void = {}
    /// 部品かグループの画面の項目を、まとめて親のプリセットに従わせる。
    var resetPage: (Kind.Page) -> Void = { _ in }
    /// コンテナか空白のレイアウトの値を、まとめて親のプリセットに従わせる。IDで指す。
    var resetNode: (String) -> Void = { _ in }
    var setRevealsAllPartsInThread: (Bool) -> Void = { _ in }
    var resetRevealsAllPartsInThread: () -> Void = {}
    /// 書き出すレイアウトのファイルの中身。
    var exportedLayout: () -> Data = { Data() }
    var importLayout: () -> Void = {}
    var resetLayout: () -> Void = {}
    /// 確かめたあとに、すべての項目を親のプリセットに従わせる。
    var resetAll: () -> Void = {}
}

/// レイアウトのツリーのリスト（docs/post-layout.mdの「編集画面」）。
/// トップの画面では、置いた部品の行だけをツリーの順にスイッチ付きで並べ、その下に分類の行と、レイアウトのファイルなどのセクションを並べる。
/// レイアウトの画面では、ルートのコンテナを1行目に置き、中の子をインデントして並べ、最後のセクションに置いていない部品を並べる。
final class LayoutTreeViewController<Kind: LayoutEditorKind>: UIViewController, UICollectionViewDelegate {
    typealias Part = Kind.Part
    typealias Tree = PartLayoutTree<Part>
    var actions = LayoutTreeActions<Kind>()

    /// どの画面のリストか。
    enum Mode {
        /// トップの画面。
        case overview
        /// レイアウトの画面。
        case tree
    }

    private enum Section: Hashable {
        case tree
        case unplaced
        /// 部品に結び付かない分類。
        case groups
        case revealsAllPartsInThread
        case layoutFile
        case resetAll
    }

    private enum Cell: Hashable {
        case node(Tree.ID)
        case unplaced(Part)
        /// 置いていない部品のセクションの空白。いつも並べ、何度でも置ける。
        case unplacedSpacer
        /// 何も置いていないときのツリーのセクションの行。空のセクションには指を離せる場所がなく、置いていない部品をドラッグで置けないため、置く場所にする。
        case empty
        case page(Kind.Page)
        case revealsAllPartsInThread
        /// レイアウトの画面を開く行。
        case layout
        case exportLayout
        case importLayout
        case resetAll
    }

    private var footer = LayoutTreeFooter<Kind.Page>()

    private var tree: Tree
    private let mode: Mode
    /// トップの画面の部品の行のスイッチ。並べ直しても同じスイッチを使い、切り替えたスイッチの動きを途中で替えない。
    private var switchViews: [Part: UISwitch] = [:]
    private var switches: [Part: Tree.PartSwitch] = [:]
    /// 閉じたコンテナ。並べ直しても閉じたままにする。
    private var collapsed: Set<Tree.ID> = []
    /// 開いた、インラインの子のない文字のコンテナ。インラインの子のない文字のコンテナは、閉じた行から始める。
    private var expandedTexts: Set<Tree.ID> = []
    private var dataSource: UICollectionViewDiffableDataSource<Section, Cell>?
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
    /// MacのDesigned for iPadでは、一覧の並べ替えのドラッグがボタンを離しても終わらないため、ドラッグせず行のメニューで動かす（docs/menus.md）。
    private let movesWithMenu: Bool

    init(tree: Tree, mode: Mode, movesWithMenu: Bool = ProcessInfo.processInfo.isiOSAppOnMac) {
        self.tree = tree
        self.mode = mode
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
        collectionView.allowsSelectionDuringEditing = true
        collectionView.isEditing = mode == .tree
        collectionView.dragInteractionEnabled = !movesWithMenu
        view.addSubview(collectionView)
        configureDataSource()
        applySnapshots(animated: false)
    }

    /// ツリーが変わったら並べ直す。
    func update(_ tree: Tree) {
        guard tree != self.tree else { return }
        self.tree = tree
        applySnapshots(animated: true)
    }

    /// ツリーの下のセクションと、変えた項目の点を再描画する。
    func update(_ footer: LayoutTreeFooter<Kind.Page>) {
        guard footer != self.footer else { return }
        self.footer = footer
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let footerCells = snapshot.itemIdentifiers.filter { if case .node = $0 { false } else { true } }
        snapshot.reconfigureItems(footerCells)
        dataSource.apply(snapshot, animatingDifferences: false)
        redrawVisibleNodes()
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            // 置いていない部品のセクションには、空白をいつも並べるので、見出しもいつも出す。
            let section = self?.dataSource?.sectionIdentifier(for: index)
            configuration.headerMode = section == .unplaced ? .supplementary : .none
            configuration.footerMode = section == .revealsAllPartsInThread || (section == .resetAll && Kind.resetAllFooter != nil) ? .supplementary : .none
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
    }

    private func configureDataSource() {
        let nodeCell = UICollectionView.CellRegistration<UICollectionViewListCell, Tree.ID> { [weak self] cell, _, id in
            self?.configure(cell, for: id)
        }
        let unplacedCell = UICollectionView.CellRegistration<UICollectionViewListCell, Part> { [weak self] cell, _, part in
            var content = cell.defaultContentConfiguration()
            content.text = Kind.title(of: part)
            cell.contentConfiguration = content
            var accessories: [UICellAccessory] = [.insert(displayed: .always) { [weak self] in self?.place(part) }]
            if self?.footer.modifiedPages.contains(Kind.page(of: part)) == true {
                accessories.append(Self.modifiedAccessory())
            }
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
        let footerCell = UICollectionView.CellRegistration<UICollectionViewListCell, Cell> { [weak self] cell, _, item in
            self?.configureFooter(cell, for: item)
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
        let sectionFooter = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [weak self] footer, _, indexPath in
            var content = UIListContentConfiguration.footer()
            if self?.dataSource?.sectionIdentifier(for: indexPath.section) == .resetAll, let path = Kind.resetAllFooter {
                // パスはSwiftUIのChevronPathTextで描き、文字と色と余白はリストのフッター（`content`）に合わせる。
                // 左右は、リストのフッターと同じくセルの余白に揃える。セルの余白は並べたあとに決まるので、更新のたびに当て直す。
                footer.configurationUpdateHandler = { cell, _ in
                    let side = cell.directionalLayoutMargins
                    let margins = content.directionalLayoutMargins
                    cell.contentConfiguration = UIHostingConfiguration {
                        ChevronPathText(path)
                            .font(.footnote)
                            .foregroundStyle(Color(uiColor: content.textProperties.color))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityLabel(path.accessibilityLabel)
                    }
                    .margins(.all, EdgeInsets(top: margins.top, leading: side.leading, bottom: margins.bottom, trailing: side.trailing))
                }
            } else {
                footer.configurationUpdateHandler = nil
                content.text = SettingsTexts.Appearance.revealsAllPartsInThreadFooter
                footer.contentConfiguration = content
            }
        }
        let dataSource = UICollectionViewDiffableDataSource<Section, Cell>(collectionView: collectionView) { collectionView, indexPath, cell in
            switch cell {
            case .node(let id): collectionView.dequeueConfiguredReusableCell(using: nodeCell, for: indexPath, item: id)
            case .unplaced(let part): collectionView.dequeueConfiguredReusableCell(using: unplacedCell, for: indexPath, item: part)
            case .empty: collectionView.dequeueConfiguredReusableCell(using: emptyCell, for: indexPath, item: cell)
            case .unplacedSpacer: collectionView.dequeueConfiguredReusableCell(using: spacerCell, for: indexPath, item: cell)
            case .page, .revealsAllPartsInThread, .layout, .exportLayout, .importLayout, .resetAll:
                collectionView.dequeueConfiguredReusableCell(using: footerCell, for: indexPath, item: cell)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            kind == UICollectionView.elementKindSectionFooter
                ? collectionView.dequeueConfiguredReusableSupplementary(using: sectionFooter, for: indexPath)
                : collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        // 閉じたコンテナの行には中の部品を添えるので、開閉したら行の名前を再描画する。
        dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] cell in
            guard case .node(let id) = cell else { return }
            self?.collapsed.insert(id)
            self?.expandedTexts.remove(id)
            self?.redrawRow(of: id)
        }
        dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] cell in
            guard case .node(let id) = cell else { return }
            self?.collapsed.remove(id)
            self?.expandedTexts.insert(id)
            self?.redrawRow(of: id)
        }
        dataSource.reorderingHandlers.canReorderItem = { [weak self] cell in
            guard let self, mode == .tree else { return false }
            switch cell {
            // 文字のコンテナの自分の文字の行は、先頭と末尾の境なので動かさない。
            case .node(.text): return false
            case .node(let id): return id != tree.root.id
            case .unplaced, .unplacedSpacer: return true
            case .empty, .page, .revealsAllPartsInThread, .layout, .exportLayout, .importLayout, .resetAll: return false
            }
        }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            self?.reorder(transaction)
        }
        self.dataSource = dataSource
    }

    private func configure(_ cell: UICollectionViewListCell, for id: Tree.ID) {
        guard let item = tree.item(id) else { return }
        var content = cell.defaultContentConfiguration()
        content.text = Self.title(of: item)
        guard mode == .tree else {
            configureSwitchRow(cell, content: content, for: id)
            return
        }
        // コンテナの行は、文字を小さく薄くして、部品の行と見分ける。アイコンで見分けると、深い段ほど名前の幅が足りなくなるため。
        if let box = item.box {
            let font = UIFont.preferredFont(forTextStyle: .subheadline)
            content.textProperties.font = font
            content.textProperties.color = .secondaryLabel
            if collapsed.contains(id) {
                let title = PostLayoutEditorTexts.collapsedTitle(of: box.kind, partTitles: Tree.parts(in: item).map(Kind.title(of:)))
                content.attributedText = ListSeparator.attributedString(title.text, separators: title.separators, font: font, attributes: [.foregroundColor: UIColor.secondaryLabel])
                cell.accessibilityLabel = title.spoken
            } else {
                cell.accessibilityLabel = nil
            }
        } else {
            cell.accessibilityLabel = nil
        }
        // 文字のコンテナの自分の文字の行は、部品の行と見分けるため、コンテナの行と同じく小さく薄くする。
        if item.isOwnText {
            content.text = PostLayoutEditorTexts.ownText(of: Self.title(of: item))
            content.textProperties.font = UIFont.preferredFont(forTextStyle: .subheadline)
            content.textProperties.color = .secondaryLabel
        }
        // 「表示」がオフか、表示する条件のある子は、その状態を名前の下に出す。
        if id != tree.root.id, !item.isOwnText, !item.isSpacer, let status = PostLayoutEditorTexts.status(isHidden: item.isHidden, visibility: item.visibility) {
            content.secondaryText = status
            content.secondaryTextProperties.color = .secondaryLabel
        }
        cell.contentConfiguration = content
        var accessories: [UICellAccessory] = []
        if item.box != nil || item.isTextContainer {
            accessories.append(.outlineDisclosure(options: .init(style: .cell)))
        }
        if let position = position(of: id) {
            // 位置の数字は等幅にし、桁を揃える（docs/appearance.mdの「数字」）。
            let font = Self.monospacedDigits(UIListContentConfiguration.cell().secondaryTextProperties.font)
            accessories.append(.label(text: position, options: .init(tintColor: .secondaryLabel, font: font)))
        }
        if case .part(let part) = id, footer.modifiedPages.contains(Kind.page(of: part)) {
            accessories.append(Self.modifiedAccessory())
        }
        if let key = item.key, footer.modifiedKeys.contains(key) {
            accessories.append(Self.modifiedAccessory())
        }
        if id != tree.root.id, !item.isOwnText, !movesWithMenu {
            accessories.append(.reorder(displayed: .always))
        }
        cell.accessories = accessories
        cell.indentationLevel = dataSource?.snapshot(for: .tree).level(of: .node(id)) ?? 0
    }

    /// トップの画面の部品の行。名前と、変えた項目の点と、「表示」のスイッチと、アイテムの画面へ入るシェブロンを並べる。
    private func configureSwitchRow(_ cell: UICollectionViewListCell, content: UIListContentConfiguration, for id: Tree.ID) {
        cell.accessibilityLabel = nil
        cell.contentConfiguration = content
        var accessories: [UICellAccessory] = []
        if case .part(let part) = id {
            if footer.modifiedPages.contains(Kind.page(of: part)) {
                accessories.append(Self.modifiedAccessory())
            }
            accessories.append(switchAccessory(for: part))
            accessories.append(.disclosureIndicator())
        }
        cell.accessories = accessories
        cell.indentationLevel = 0
    }

    /// グリッドの子のマス（「B1」）か、インラインの子の先頭か末尾。なければnil。
    private func position(of id: Tree.ID) -> String? {
        if let place = tree.cell(of: id) {
            return PostLayoutEditorTexts.cell(row: place.row, rowSpan: place.rowSpan, column: place.column, columnSpan: place.columnSpan)
        }
        // インラインの子には、先頭か末尾かを添え、箱の子と見分ける（docs/text-container.mdの「編集画面」）。
        guard let item = tree.item(id), !item.isOwnText, let location = tree.location(of: id), let parent = tree.item(location.parent), parent.isTextContainer else { return nil }
        return parent.inlineChildren.leading.contains { $0.id == id } ? PostLayoutEditorTexts.inlineLeading : PostLayoutEditorTexts.inlineTrailing
    }

    /// トップの画面だけに出す「表示」のスイッチ。
    private func switchAccessory(for part: Part) -> UICellAccessory {
        let toggle = switchViews[part] ?? makeSwitch(for: part)
        let state = switches[part]
        if let state {
            if toggle.isOn != state.isOn { toggle.setOn(state.isOn, animated: toggle.window != nil) }
            toggle.isEnabled = state.isEnabled
        }
        toggle.accessibilityLabel = Kind.title(of: part)
        return .customView(configuration: .init(customView: toggle, placement: .trailing(), reservedLayoutWidth: .actual, maintainsFixedSize: true))
    }

    private func makeSwitch(for part: Part) -> UISwitch {
        let toggle = UISwitch()
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle else { return }
            // オンにするときは、オフの親の中でも出るように親を開く。オフにするときは、その部品だけを変える。
            let changed = toggle.isOn ? tree.showing(part) : tree.setting(isHidden: true, of: .part(part))
            guard let changed else {
                toggle.setOn(!toggle.isOn, animated: true)
                return
            }
            change(changed)
        }, for: .valueChanged)
        switchViews[part] = toggle
        return toggle
    }

    /// コンテナの種類のアイコン。行のメニューの「横並びで囲む」「縦並びで囲む」「グリッドで囲む」と同じもの。
    static func symbolName(of kind: PartLayout<Part>.BoxKind) -> String {
        switch kind {
        case .horizontal: "rectangle.split.2x1"
        case .vertical: "rectangle.split.1x2"
        case .grid: "square.grid.2x2"
        }
    }

    /// 見えている行の名前を再描画する。開閉のハンドラーはリストが並べ直している途中に呼ばれるので、並べ直し終えてから描く。
    private func redrawRow(of id: Tree.ID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let indexPath = dataSource?.indexPath(for: .node(id)), let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell else { return }
            configure(cell, for: id)
        }
    }

    private static func title(of item: Tree.Item) -> String {
        switch item.id {
        case .part(let part), .text(let part): Kind.title(of: part)
        case .box: PostLayoutEditorTexts.title(of: item.box?.kind ?? .vertical)
        case .spacer: PostLayoutEditorTexts.spacer
        }
    }

    private func applySnapshots(animated: Bool) {
        guard let dataSource else { return }
        if dataSource.snapshot().sectionIdentifiers.isEmpty {
            var sections = NSDiffableDataSourceSnapshot<Section, Cell>()
            switch mode {
            case .overview:
                sections.appendSections([.tree, .groups] + (Kind.showsRevealsAllPartsInThread ? [.revealsAllPartsInThread] : []) + [.layoutFile, .resetAll])
                sections.appendItems(Kind.unboundPages.map(Cell.page), toSection: .groups)
                if Kind.showsRevealsAllPartsInThread {
                    sections.appendItems([.revealsAllPartsInThread], toSection: .revealsAllPartsInThread)
                }
                sections.appendItems([.layout, .exportLayout, .importLayout], toSection: .layoutFile)
                sections.appendItems([.resetAll], toSection: .resetAll)
            case .tree:
                sections.appendSections([.tree, .unplaced])
            }
            dataSource.apply(sections, animatingDifferences: false)
        }
        switches = Dictionary(tree.partSwitches.map { ($0.part, $0) }, uniquingKeysWith: { first, _ in first })
        var outline = NSDiffableDataSourceSectionSnapshot<Cell>()
        func append(_ item: Tree.Item, to parent: Cell?) {
            let cell = Cell.node(item.id)
            outline.append([cell], to: parent)
            guard item.box != nil || item.isTextContainer else { return }
            for child in item.children {
                append(child, to: cell)
            }
            if isExpanded(item) {
                outline.expand([cell])
            }
        }
        // 何も置いていなければ、ルートの行も出さない。部品は、置いていない部品のセクションから置く。
        // ルートに2つ以上並べているときは、囲んだ縦並びの行は出さず、その並びを一番外側に並べる。
        // トップの画面では、部品の行だけをツリーの順に並べる。文字のコンテナの行は開き、インラインの子をその下に入れる（インデントはしない）。
        if mode == .overview {
            for row in Self.switchRows(of: tree, isExpanded: isExpanded) {
                outline.append([.node(row.id)], to: row.parent.map(Cell.node))
                if let item = tree.item(row.id), item.isTextContainer, isExpanded(item) {
                    outline.expand([.node(row.id)])
                }
            }
        } else if tree.isEmpty {
            outline.append([.empty])
        } else {
            for item in tree.topLevelItems {
                append(item, to: nil)
            }
        }
        dataSource.apply(outline, to: .tree, animatingDifferences: animated)
        if mode == .tree {
            var unplaced = NSDiffableDataSourceSectionSnapshot<Cell>()
            unplaced.append(tree.unplacedParts.map(Cell.unplaced) + [.unplacedSpacer])
            dataSource.apply(unplaced, to: .unplaced, animatingDifferences: animated)
        }
        redrawVisibleNodes()
    }

    /// トップの画面の部品の行と、その行を入れる親の行。親は、いちばん近い開いた文字のコンテナで、閉じた文字のコンテナの子はそのコンテナと同じ親に並べる。
    static func switchRows(of tree: Tree, isExpanded: (Tree.Item) -> Bool) -> [(id: Tree.ID, parent: Tree.ID?)] {
        tree.partSwitches.map { state in
            let id = Tree.ID.part(state.part)
            var parent = tree.location(of: id)?.parent
            while let current = parent, let item = tree.item(current), item.isTextContainer {
                if isExpanded(item) { return (id, current) }
                parent = tree.location(of: current)?.parent
            }
            return (id, nil)
        }
    }

    /// コンテナの行を開くか。インラインの子のない文字のコンテナは、閉じた行から始める。
    private func isExpanded(_ item: Tree.Item) -> Bool {
        item.box != nil || item.children.count > 1 ? !collapsed.contains(item.id) : expandedTexts.contains(item.id)
    }

    /// 行の名前はツリーから読むので、IDの変わらない行も再描画する（コンテナの種類を変えたときなど）。見えていない行は、出るときに描く。
    /// diffable data sourceのリストでは`reconfigureItems(at:)`を呼べず、階層を持つセクションの中身を通常のスナップショットで当て直すと開閉が崩れるため、セルを直接再描画する。
    private func redrawVisibleNodes() {
        guard let dataSource else { return }
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard case .node(let id) = dataSource.itemIdentifier(for: indexPath), let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell else { continue }
            configure(cell, for: id)
        }
    }

    /// ツリーの下のセクションの行。
    private func configureFooter(_ cell: UICollectionViewListCell, for item: Cell) {
        var content = cell.defaultContentConfiguration()
        var accessories: [UICellAccessory] = []
        switch item {
        case .page(let page):
            content.text = Kind.title(of: page)
            if footer.modifiedPages.contains(page) {
                accessories.append(Self.modifiedAccessory())
            }
            accessories.append(.disclosureIndicator())
        case .revealsAllPartsInThread:
            content.text = SettingsTexts.Appearance.revealsAllPartsInThread
            if footer.isRevealsAllPartsInThreadModified {
                accessories.append(Self.modifiedAccessory())
            }
            let toggle = UISwitch()
            toggle.isOn = footer.revealsAllPartsInThread
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let toggle else { return }
                self?.actions.setRevealsAllPartsInThread(toggle.isOn)
            }, for: .valueChanged)
            accessories.append(.customView(configuration: .init(customView: toggle, placement: .trailing())))
        case .layout:
            content.text = PostLayoutEditorTexts.title
            if footer.isLayoutModified {
                accessories.append(Self.modifiedAccessory())
            }
            accessories.append(.disclosureIndicator())
        case .exportLayout:
            content.text = SettingsTexts.Appearance.exportLayout
            content.textProperties.color = .tintColor
        case .importLayout:
            content.text = SettingsTexts.Appearance.importLayout
            content.textProperties.color = .tintColor
        case .resetAll:
            content.text = AppearanceCatalog.resetAllTitle(parentName: footer.parentName)
            content.textProperties.color = footer.isAppearanceModified ? .systemRed : .tertiaryLabel
        case .node, .unplaced, .unplacedSpacer, .empty:
            break
        }
        cell.contentConfiguration = content
        cell.accessories = accessories
    }

    /// 既定から変えた項目があることを示す点。SwiftUIの行の点（`ModifiedIndicator`）と同じ大きさと色にする。
    private static func modifiedAccessory() -> UICellAccessory {
        let side = ModifiedIndicator.diameter
        let dot = UIView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        // 上に何も載せない点なので、ティントカラーをそのまま塗る。
        // scialint:disable:next raw_tint_background
        dot.backgroundColor = .tintColor
        dot.layer.cornerRadius = side / 2
        dot.isAccessibilityElement = true
        dot.accessibilityLabel = SettingsTexts.Appearance.modified
        return .customView(configuration: .init(customView: dot, placement: .trailing(displayed: .always), reservedLayoutWidth: .actual, maintainsFixedSize: true))
    }

    /// すべての項目を親のプリセットに従わせるかを、選択した行から確かめる。
    private func confirmResetAll(from sourceView: UIView) {
        let alert = UIAlertController(title: Kind.resetAllConfirmation(parentName: footer.parentName), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: AppearanceCatalog.resetTitle(parentName: footer.parentName), style: .destructive) { [weak self] _ in
            self?.actions.resetAll()
        })
        alert.addAction(UIAlertAction(title: SettingsTexts.cancel, style: .cancel))
        alert.popoverPresentationController?.sourceView = sourceView
        alert.popoverPresentationController?.sourceRect = sourceView.bounds
        present(alert, as: .transient, animated: true)
    }

    /// 書き出すレイアウトを、共有シートでJSONのファイルとして渡す。
    private func exportLayout(from sourceView: UIView) {
        let url = FileManager.default.temporaryDirectory.appending(fileName: SafeFileName("\(Kind.layoutFileName).json"))
        do {
            try actions.exportedLayout().write(to: url, options: .atomic)
        } catch {
            return
        }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = sourceView
        controller.popoverPresentationController?.sourceRect = sourceView.bounds
        present(controller, as: .transient, animated: true)
    }

    /// ドラッグで並べ替えた並びでツリーを作り直す。一番外側に2つ以上並べたら、ルートに並べたツリーにする。作り直せない並び（部品の下に入れた、上限を超えた）なら、前の並びに戻す。
    private func reorder(_ transaction: NSDiffableDataSourceTransaction<Section, Cell>) {
        guard let outline = transaction.sectionTransactions.first(where: { $0.sectionIdentifier == .tree })?.finalSnapshot
            ?? dataSource?.snapshot(for: .tree) else { return }
        func id(of cell: Cell) -> Tree.ID? {
            switch cell {
            case .node(let id): id
            case .unplaced(let part): .part(part)
            case .unplacedSpacer: .newSpacer
            case .empty, .page, .revealsAllPartsInThread, .layout, .exportLayout, .importLayout, .resetAll: nil
            }
        }
        func children(of parent: Tree.ID) -> [Tree.ID] {
            outline.items.filter { outline.parent(of: $0) == .node(parent) }.compactMap(id(of:))
        }
        let topLevel = outline.rootItems.filter { $0 != .empty }.compactMap(id(of:))
        // 何も置いていないツリーではルートの行を出していないので、置く場所の行のまわりに置いた部品をルートのコンテナの子にする。
        let changed: Tree? = if tree.isEmpty {
            tree.rearranged { $0 == tree.root.id ? topLevel : children(of: $0) }
        } else {
            tree.rearranged(topLevel: topLevel, children: children(of:))
        }
        if let changed {
            tree = changed
            actions.change(changed)
        }
        // 並べ替えのハンドラーは、リストがスナップショットを当てている途中に呼ばれ、その中で当て直すと止まるため、当て終えてから当て直す。
        DispatchQueue.main.async { [weak self] in
            self?.applySnapshots(animated: true)
        }
    }

    private func place(_ part: Part) {
        change(tree.placing(part))
    }

    private func change(_ changed: Tree?) {
        guard let changed else { return }
        tree = changed
        actions.change(changed)
        applySnapshots(animated: true)
    }

    // MARK: UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource?.itemIdentifier(for: indexPath) {
        // 文字のコンテナの自分の文字の行は、その部品の画面を開く。
        case .node(.text(let part)): actions.select(.part(part))
        case .node(let id): actions.select(id)
        case .unplaced(let part): actions.select(.part(part))
        case .page(let page): actions.openPage(page)
        case .layout: actions.openLayout()
        case .exportLayout:
            guard let cell = collectionView.cellForItem(at: indexPath) else { return }
            exportLayout(from: cell)
        case .importLayout: actions.importLayout()
        case .resetAll:
            guard let cell = collectionView.cellForItem(at: indexPath) else { return }
            confirmResetAll(from: cell)
        case .unplacedSpacer, .empty, .revealsAllPartsInThread, nil: break
        }
    }

    /// ドラッグで動かせるのは、ツリーと置いていない部品のセクションの中だけにする。ツリーの下のセクションは並べ替えないため。
    func collectionView(_ collectionView: UICollectionView, targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath, atCurrentIndexPath currentIndexPath: IndexPath, toProposedIndexPath proposedIndexPath: IndexPath) -> IndexPath {
        let section = dataSource?.sectionIdentifier(for: proposedIndexPath.section)
        return section == .tree || section == .unplaced ? proposedIndexPath : currentIndexPath
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource?.itemIdentifier(for: indexPath) {
        case .node, .unplaced, .page, .layout, .exportLayout, .importLayout: true
        case .resetAll: footer.isAppearanceModified
        case .unplacedSpacer, .empty, .revealsAllPartsInThread, nil: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        // 置く場所の行には、できる操作がない。
        guard indexPaths.count == 1, let cell = dataSource?.itemIdentifier(for: indexPaths[0]), !menuElements(for: cell).isEmpty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            return UIMenu(children: menuElements(for: cell))
        })
    }

    /// `font`と同じ大きさと太さの、数字を等幅にした書体。
    static func monospacedDigits(_ font: UIFont) -> UIFont {
        UIFont(descriptor: font.fontDescriptor.addingAttributes([
            .featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]],
        ]), size: font.pointSize)
    }

    private func menuElements(for cell: Cell) -> [UIMenuElement] {
        // 有効かはメニューを開いたときのツリーで決め、選択したときは、その時点のツリーに操作を当てる。開いたあとに別のウィンドウで変えた分を巻き戻さないため。
        func action(_ title: String, _ symbol: String, attributes: UIMenuElement.Attributes = [], _ operation: @escaping (Tree) -> Tree?) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol), attributes: operation(tree) == nil ? attributes.union(.disabled) : attributes) { [weak self] _ in
                guard let self else { return }
                change(operation(tree))
            }
        }
        func followParent(isModified: Bool, _ reset: @escaping () -> Void) -> [UIMenuElement] {
            [UIAction(title: SettingsTexts.Appearance.followParent(name: footer.parentName), image: UIImage(systemName: "arrow.uturn.backward"), attributes: isModified ? [] : .disabled) { _ in reset() }]
        }
        func followParent(_ page: Kind.Page) -> UIMenu {
            UIMenu(options: .displayInline, children: followParent(isModified: footer.modifiedPages.contains(page)) { [weak self] in self?.actions.resetPage(page) })
        }
        switch cell {
        case .empty, .exportLayout, .importLayout, .resetAll:
            return []
        case .page(let page):
            return [followParent(page)]
        case .revealsAllPartsInThread:
            return followParent(isModified: footer.isRevealsAllPartsInThreadModified) { [weak self] in self?.actions.resetRevealsAllPartsInThread() }
        case .layout:
            return followParent(isModified: footer.isLayoutModified) { [weak self] in self?.actions.resetLayout() }
        case .unplaced(let part):
            return [action(PostLayoutEditorTexts.place, "plus") { $0.placing(part) }, followParent(Kind.page(of: part))]
        case .unplacedSpacer:
            return [action(PostLayoutEditorTexts.place, "plus") { $0.placingSpacer() }]
        case .node(.text):
            return []
        // トップの画面ではツリーを変えないので、親に従わせる項目だけを出す。
        case .node(.part(let part)) where mode == .overview:
            return [followParent(Kind.page(of: part))]
        case .node(let id):
            let boxes: [UIMenuElement] = [
                action(PostLayoutEditorTexts.wrapInHorizontal, Self.symbolName(of: .horizontal)) { $0.wrapping(id, in: .horizontal) },
                action(PostLayoutEditorTexts.wrapInVertical, Self.symbolName(of: .vertical)) { $0.wrapping(id, in: .vertical) },
                action(PostLayoutEditorTexts.wrapInGrid, Self.symbolName(of: .grid)) { $0.wrapping(id, in: .grid) },
            ]
            // ルートのコンテナは動かせず、解除できないので、囲むのと外すだけを出す。
            // 親のレイアウトにあるコンテナと空白は、レイアウトの値をまとめて親に従わせられる。自分で足したものは、戻す先がないので出さない。
            var follow: [UIMenuElement] = []
            if let key = tree.item(id)?.key, footer.inheritedKeys.contains(key) {
                follow = [UIMenu(options: .displayInline, children: followParent(isModified: footer.modifiedKeys.contains(key)) { [weak self] in self?.actions.resetNode(key) })]
            }
            guard id != tree.root.id else {
                return boxes + [action(PostLayoutEditorTexts.remove, "minus.circle", attributes: .destructive) { $0.removing(id) }] + follow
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
            // コンテナは中の部品ごと外し、中の部品は置いていない部品に並ぶ。
            elements.append(action(PostLayoutEditorTexts.remove, "minus.circle", attributes: .destructive) { $0.removing(id) })
            if case .part(let part) = id {
                elements.append(followParent(Kind.page(of: part)))
            }
            return elements + follow
        }
    }
}
