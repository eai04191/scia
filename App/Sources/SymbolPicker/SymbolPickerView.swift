import SciaCore
import SwiftUI
import UIKit

/// アイコンを1つ選ぶピッカー（docs/symbol-picker.md）。並べるものは`SymbolPalette`が決め、ここではアイコンを描き、選んだアイコンを最近使ったアイコンに記録してから渡す。
/// 検索欄、グループごとのマス、グループのボタンは骨格（`PalettePickerView`）が受け持つ。
final class SymbolPickerView: PalettePickerView {
    /// 選んだアイコンの名前を渡す。
    var onSelect: (String) -> Void = { _ in }
    private(set) var content: SymbolPaletteContent = .sections([])
    private var sections: [SymbolPaletteSection] = []
    private var symbols: [PaletteSymbol]
    private let recent: RecentSymbols
    private let tuning: TuningStore

    /// - Parameter symbols: 並べるアイコン。nilなら、端末で描けるアイコン（`SymbolAvailability`）を並べる。
    init(symbols: [PaletteSymbol]? = nil, pairedOnly: Bool = false, recent: RecentSymbols = AppDependencies.recentSymbols, tuning: TuningStore = AppDependencies.tuning) {
        if pairedOnly {
            self.symbols = SymbolPalette.pairedOutlines(in: symbols ?? [])
        } else {
            self.symbols = symbols ?? SymbolAvailability.symbols
        }
        self.recent = recent
        self.tuning = tuning
        super.init(names: DiagnosticNames(view: "SymbolPickerView", list: "SymbolPickerCollectionView", scrollScreen: "symbolPicker", sectionJumpScreen: "symbolPickerSectionJump"))
        searchField.placeholder = SymbolPaletteTexts.search
        searchField.accessibilityLabel = SymbolPaletteTexts.search
        collectionView.register(SymbolPickerCell.self, forCellWithReuseIdentifier: SymbolPickerCell.reuseIdentifier)
        onQueryChange = { [weak self] in self?.reload() }
        onSearchSubmit = { [weak self] in self?.searchField.resignFirstResponder() }
        // マスと下の段は、絵文字ピッカーと同じ大きさにする。
        cellSize = tuning.value(of: TuningCatalog.composeEmojiPaletteCellSize)
        barHeight = tuning.value(of: TuningCatalog.composeEmojiPaletteBarHeight)
        hardEdgeEffect = tuning.value(of: TuningCatalog.composeEmojiPaletteHardEdgeEffect)
        if pairedOnly && symbols == nil {
            setSections([], statusText: TimelineScreenTexts.loading, isSearchResults: false)
        } else {
            reload()
        }
        if symbols == nil {
            // 対を選ぶときは、両方を描けると確かめてから選べるようにする。
            Task(.withoutRequests) { [weak self] in
                let available = await SymbolAvailability.checkedSymbols()
                let checked = pairedOnly ? SymbolPalette.pairedOutlines(in: available) : available
                guard let self, pairedOnly || checked != self.symbols else { return }
                self.symbols = checked
                reload()
            }
        }
    }

    /// 検索語と最近使ったアイコンから、並べるものを決め直す。
    func reload() {
        let recentLimit = Int(tuning.value(of: TuningCatalog.symbolPickerRecentLimit))
        setContent(SymbolPalette.content(query: query, symbols: symbols, categories: SymbolCatalog.categories, recentNames: recent.names, recentLimit: recentLimit))
    }

    func setContent(_ content: SymbolPaletteContent) {
        self.content = content
        switch content {
        case .sections(let sections):
            self.sections = sections
            setSections(sections.map(Self.pickerSection), statusText: sections.isEmpty ? SymbolPaletteTexts.noSymbols : nil, isSearchResults: false)
        case .searchResults(let symbols):
            sections = symbols.isEmpty ? [] : [SymbolPaletteSection(kind: .searchResults, symbols: symbols)]
            setSections(sections.map(Self.pickerSection), statusText: symbols.isEmpty ? SymbolPaletteTexts.noResults : nil, isSearchResults: true)
        }
    }

    private static func pickerSection(_ section: SymbolPaletteSection) -> Section {
        Section(id: SectionID(section.kind), title: section.kind.title, itemKeys: section.symbols.map(\.name))
    }

    private func symbol(at indexPath: IndexPath) -> PaletteSymbol? {
        guard sections.indices.contains(indexPath.section), sections[indexPath.section].symbols.indices.contains(indexPath.item) else { return nil }
        return sections[indexPath.section].symbols[indexPath.item]
    }

    override func cell(for item: Item, at indexPath: IndexPath, in collectionView: UICollectionView) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: SymbolPickerCell.reuseIdentifier, for: indexPath)
        (cell as? SymbolPickerCell)?.configure(name: item.key)
        return cell
    }

    /// 最近使ったものと検索の結果は、絵文字ピッカーと同じ時計と虫めがね、分類はその分類のアイコンにする。
    override func sectionIcon(at index: Int) -> UIImage? {
        guard sections.indices.contains(index) else { return nil }
        return switch sections[index].kind {
        case .recent: UIImage(systemName: "clock")
        case .searchResults: UIImage(systemName: "magnifyingglass")
        case .category(let category): UIImage(systemName: category.icon)
        }
    }

    override func didSelectItem(at indexPath: IndexPath) {
        guard let symbol = symbol(at: indexPath) else { return }
        recent.record(symbol.name)
        onSelect(symbol.name)
    }
}

/// アイコンのピッカーのマス1つ。アイコンを、文字の色で描く。
final class SymbolPickerCell: PalettePickerCell {
    static let reuseIdentifier = "SymbolPickerCell"
    private let imageView = UIImageView()
    private var name: String?
    /// 今の画像を描いたアイコンと大きさ。
    private var drawn: (name: String, pointSize: CGFloat)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .center
        imageView.tintColor = .label
        contentView.addSubview(imageView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = contentView.bounds
        updateImage()
    }

    func configure(name: String) {
        self.name = name
        accessibilityLabel = name
        updateImage()
    }

    /// アイコンの大きさは、Dynamic Typeではなくマスの大きさで決める。絵文字ピッカーのマスと同じく、マスに並べる絵として描くため。
    private func updateImage() {
        guard let name, bounds.height > 0 else { return }
        let pointSize = (bounds.height * Self.pointSizeFraction).rounded()
        guard drawn.map({ $0.name != name || $0.pointSize != pointSize }) ?? true else { return }
        drawn = (name, pointSize)
        imageView.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize))
    }

    /// マスの高さに対する、アイコンの大きさ。
    private static let pointSizeFraction: CGFloat = 0.46
}

/// アイコンのピッカーを載せる画面。SwiftUIからは`SymbolPicker`で載せる。
final class SymbolPickerViewController: UIViewController {
    let picker: SymbolPickerView

    init(pairedOnly: Bool, onSelect: @escaping (String) -> Void) {
        picker = SymbolPickerView(pairedOnly: pairedOnly)
        super.init(nibName: nil, bundle: nil)
        picker.onSelect = onSelect
        title = SymbolPaletteTexts.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.topAnchor),
            picker.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            picker.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }
}

/// SwiftUIのシートに載せるアイコンのピッカー。選んだアイコンの名前を`onSelect`に渡す。シートを閉じるのは載せた側が行う。
struct SymbolPicker: UIViewControllerRepresentable {
    var pairedOnly = false
    var onSelect: (String) -> Void

    func makeUIViewController(context: Context) -> SymbolPickerViewController {
        SymbolPickerViewController(pairedOnly: pairedOnly, onSelect: onSelect)
    }

    func updateUIViewController(_ controller: SymbolPickerViewController, context: Context) {
        controller.picker.onSelect = onSelect
    }
}

/// UIKitから、アイコンのピッカーをシートで出す。
@MainActor
enum SymbolPickerSheet {
    /// アイコンを選んだらシートを閉じて、選んだアイコンの名前を`onSelect`に渡す。閉じ終えるまで、シートは自分を持ち続ける。
    static func present(from host: UIViewController, onSelect: @escaping (String) -> Void) {
        let picker = SymbolPickerView()
        let sheet = PalettePickerSheet(picker: picker, lowHeight: lowHeight, name: "symbol picker sheet")
        sheet.title = SymbolPaletteTexts.title
        picker.onSelect = { [weak sheet] name in
            sheet?.close(notifiesWillClose: false)
            onSelect(name)
        }
        let id = ObjectIdentifier(sheet)
        openSheets[id] = sheet
        sheet.lifecycle.onDidClose = { openSheets[id] = nil }
        sheet.present(from: host, as: .transient)
    }

    private static var openSheets: [ObjectIdentifier: PalettePickerSheet] = [:]

    /// 低いときのシートの高さ。お知らせとリアクションの絵文字ピッカーのシートと同じにする。
    private static let lowHeight: CGFloat = 340
}
