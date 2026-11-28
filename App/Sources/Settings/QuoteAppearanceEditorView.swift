import SciaCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 「引用の見た目」のトップの画面。上に引用のある投稿の見本、下に置いた部品の行を置き、その下に囲み全体の項目と、レイアウトのファイルなどのセクションを置く。
/// 部品の行を押すと、その部品のアイテムの画面を、「レイアウト」の行を押すとレイアウトの画面を開く。決まりはdocs/quote-layout.mdの「「引用の見た目」」にある。
struct QuoteAppearanceEditorView: View {
    typealias Tree = PartLayoutTree<QuoteLayoutPart>
    @Bindable var settings: AppSettings
    @State private var samples: AppearanceSamples
    @State private var tree: Tree
    /// 木を変えた回数と、値がまとめて変わった回数。変えるたびに見本の高さを合わせ直す。
    @State private var revision = 0
    /// この画面の外でレイアウトが変わり、木を作り直した回数。
    @State private var treeGeneration = 0
    @State private var opened: Destination?
    /// 開いたときにレイアウトの画面の上に重ねておく、文字のコンテナの自分の文字の項目。一度重ねたら、戻ってまた開いても重ねないよう、消す。
    @State private var openingTreeItem: Tree.ID?
    /// レイアウトのファイルのピッカーを出している。
    @State private var importsLayout = false
    /// 読み込めなかったレイアウトのファイルの理由。
    @State private var layoutImportFailure: PostLayoutFile.ReadError?
    @Environment(\.colorScheme) private var colorScheme

    /// 重ねて開く画面。
    enum Destination: Hashable {
        /// 部品のアイテムの画面か、囲み全体の画面。
        case page(AppearancePage)
        case layout

        var appDestination: AppDestination {
            switch self {
            case .page(let page): AppDestination(appearancePage: page)
            case .layout: .quoteAppearancePage(LayoutEditorScreen.layoutURLName)
            }
        }
    }

    /// - Parameter name: 開いたときに重ねておく画面のURLでの名前（`AppearancePage.init(quoteURLName:)`、`LayoutEditorScreen.layoutURLName`、`LayoutEditorScreen.ownTextURLName(of:)`のどれか）。
    init(settings: AppSettings, opening name: String? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        _samples = State(initialValue: AppearanceSamples(settings: settings, tuning: tuning, now: now()))
        let tree = Tree(settings.quoteLayout)
        _tree = State(initialValue: tree)
        if let part = name.flatMap({ LayoutEditorScreen.ownTextPart(urlName: $0) as QuoteLayoutPart? }) {
            // 置いていない項目は開けないので、レイアウトの画面だけを開く。
            _opened = State(initialValue: .layout)
            _openingTreeItem = State(initialValue: tree.item(.text(part)) == nil ? nil : .text(part))
        } else {
            _opened = State(initialValue: name == LayoutEditorScreen.layoutURLName ? .layout : name.flatMap(AppearancePage.init(quoteURLName:)).map(Destination.page))
        }
    }

    var body: some View {
        LayoutOverviewPaneArea<QuoteLayoutEditing>(
            timeline: samples.timeline,
            entries: samples.entries(colorScheme: colorScheme, elements: Self.sampleElements),
            settingsRevision: revision,
            guideRows: .quotes,
            tree: tree,
            footer: footer,
            actions: actions
        )
        .onChange(of: samples.presentation(colorScheme: colorScheme, elements: Self.sampleElements), initial: true) { samples.present($1) }
        .navigationTitle(SettingsPage.quoteAppearance.title)
        .navigationBarTitleDisplayMode(.inline)
        .presetEditingSubtitle(settings)
        .navigationDestination(item: $opened, as: { .screen($0.appDestination) }) { destination in
            switch destination {
            case .page(.quotePart(let part)):
                QuoteLayoutItemView(id: .part(part), tree: tree, origin: .overview, revision: revision, settings: settings, onChange: apply)
            case .page(let page):
                AppearancePageEditorView(title: page.title, page: page, revision: revision, guideRows: .quotes, settings: settings) { EmptyView() }
            case .layout:
                QuoteLayoutTreeView(settings: settings, tree: tree, treeGeneration: treeGeneration, revision: revision, footer: footer, actions: actions, onChange: apply, opening: openingTreeItem)
                    .onAppear { openingTreeItem = nil }
            }
        }
        .onChange(of: settings.quoteLayout) { _, layout in
            // 親に従わせたときや読み込んだときのように、この画面の外で変わったら、木を作り直す。
            guard layout != tree.layout else { return }
            tree = Tree(layout)
            revision += 1
            treeGeneration += 1
        }
        .fileImporter(isPresented: $importsLayout, allowedContentTypes: [.json]) { result in
            importLayout(result)
        }
        .alert(
            SettingsTexts.Appearance.importLayoutFailed,
            isPresented: Binding { layoutImportFailure != nil } set: { if !$0 { layoutImportFailure = nil } },
            presenting: layoutImportFailure
        ) { _ in
            Button(SettingsTexts.Presets.ok, role: .cancel) {}
        } message: { failure in
            Text(SettingsTexts.Appearance.importLayoutFailure(failure))
        }
    }

    /// トップの画面とレイアウトの画面のリストから呼ぶ操作。
    private var actions: LayoutTreeActions<QuoteLayoutEditing> {
        LayoutTreeActions(
            change: apply,
            select: { id in
                if case .part(let part) = id { opened = .page(.quotePart(part)) }
            },
            openPage: { opened = .page($0) },
            openLayout: { opened = .layout },
            resetPage: { settings.reset($0) },
            exportedLayout: { settings.quoteLayoutFileData },
            importLayout: { importsLayout = true },
            resetLayout: {
                settings.resetQuoteLayout()
                revision += 1
            },
            resetAll: {
                settings.resetQuoteAppearance()
                revision += 1
            }
        )
    }

    /// トップの画面の見本。引用のある投稿にする。
    static let sampleElements: Set<AppearanceSampleElement> = [.quote]

    /// 木の下の節に出す状態。変えた項目の点もここで決める。
    private var footer: LayoutTreeFooter<AppearancePage> {
        LayoutTreeFooter(
            modifiedPages: Set(AppearancePage.quoteAll.filter { settings.isModified($0) }),
            isLayoutModified: settings.isQuoteLayoutModified,
            isAppearanceModified: settings.isQuoteAppearanceModified,
            parentName: settings.parentPresetName
        )
    }

    private func apply(_ changed: Tree) {
        guard changed != tree else { return }
        tree = changed
        revision += 1
        settings.quoteLayout = changed.layout
    }

    /// 選んだファイルを読み込み、編集しているプリセットの引用のレイアウトにする。読めなければ、レイアウトを変えずに理由を出す。
    private func importLayout(_ result: Result<URL, any Error>) {
        guard case .success(let url) = result else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        // 上限を1バイト超える分だけ読み、大きすぎるファイルを全部は読まない。
        guard let handle = try? FileHandle(forReadingFrom: url), let data = try? handle.read(upToCount: PostLayoutFile.maximumBytes + 1) else {
            layoutImportFailure = .malformed
            return
        }
        try? handle.close()
        if let failure = settings.importQuoteLayout(data) {
            layoutImportFailure = failure
        } else {
            revision += 1
        }
    }
}

/// 「引用の見た目」のレイアウトの画面。
private struct QuoteLayoutTreeView: View {
    typealias Tree = PartLayoutTree<QuoteLayoutPart>
    let settings: AppSettings
    let tree: Tree
    let treeGeneration: Int
    let revision: Int
    let footer: LayoutTreeFooter<AppearancePage>
    let actions: LayoutTreeActions<QuoteLayoutEditing>
    let onChange: (Tree) -> Void
    let opening: Tree.ID?
    @State private var samples: AppearanceSamples
    @Environment(\.colorScheme) private var colorScheme

    init(settings: AppSettings, tree: Tree, treeGeneration: Int, revision: Int, footer: LayoutTreeFooter<AppearancePage>, actions: LayoutTreeActions<QuoteLayoutEditing>, onChange: @escaping (Tree) -> Void, opening: Tree.ID? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        self.tree = tree
        self.treeGeneration = treeGeneration
        self.revision = revision
        self.footer = footer
        self.actions = actions
        self.onChange = onChange
        self.opening = opening
        _samples = State(initialValue: AppearanceSamples(settings: settings, tuning: tuning, now: now()))
    }

    var body: some View {
        LayoutTreeScreen<QuoteLayoutEditing, QuoteLayoutItemView>(
            timeline: samples.timeline,
            entries: samples.entries(colorScheme: colorScheme, elements: QuoteAppearanceEditorView.sampleElements),
            settingsRevision: revision,
            guideRows: .quotes,
            tree: tree,
            treeGeneration: treeGeneration,
            footer: footer,
            actions: actions,
            opening: opening
        ) { id in
            QuoteLayoutItemView(id: id, tree: tree, origin: .layoutTree, revision: revision, settings: settings, onChange: onChange)
        }
        .onChange(of: samples.presentation(colorScheme: colorScheme, elements: QuoteAppearanceEditorView.sampleElements), initial: true) { samples.present($1) }
        .presetEditingSubtitle(settings)
    }
}

/// 引用のレイアウトの木の1つの子のアイテムの画面。その部品の「引用の見た目」の項目の下に、指定を並べる。
struct QuoteLayoutItemView: View {
    let id: PartLayoutTree<QuoteLayoutPart>.ID
    let tree: PartLayoutTree<QuoteLayoutPart>
    let origin: LayoutItemOrigin
    /// 編集画面で木を変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    @Bindable var settings: AppSettings
    let onChange: (PartLayoutTree<QuoteLayoutPart>) -> Void
    /// 余白のボックスの図で選んでいる辺。
    @State private var paddingSide = PaddingBoxEditor.Side.top
    /// コンテナの揃え方とすき間のうち、見本に塗っている印。nilなら、余白の帯を塗る。
    @State private var layoutMark: AppearanceLayoutMark?

    var body: some View {
        AppearancePageEditorView(title: QuoteLayoutEditing.title(of: id, in: tree), page: page, revision: revision, guideFocus: AppearanceGuideFocus(id: id, in: tree), layoutBand: layoutBand, guideRows: .quotes, origin: origin, hasPlacement: tree.item(id) != nil, settings: settings) {
            LayoutItemSections<QuoteLayoutEditing>(id: id, tree: tree, settings: settings, onChange: onChange, paddingSide: $paddingSide, layoutMark: $layoutMark)
        }
    }

    private var page: AppearancePage? {
        if case .part(let part) = id { .quotePart(part) } else { nil }
    }

    private var layoutBand: AppearanceLayoutBand? {
        if let layoutMark { return .mark(layoutMark) }
        guard let item = tree.item(id) else { return nil }
        return .padding(AppearancePaddingBand(side: paddingSide, padding: item.padding))
    }
}
