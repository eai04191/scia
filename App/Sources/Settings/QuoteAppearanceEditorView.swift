import SciaCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 「引用の見た目」のトップの画面。上に引用のある投稿の見本、下に引用のレイアウトの木を置き、木の下に囲み全体の項目と、レイアウトのファイルなどの節を置く。
/// 木の部品の行を押すと、置き方と見た目を並べた部品の画面を開く。決まりはdocs/quote-layout.mdの「「引用の見た目」」にある。
struct QuoteAppearanceEditorView: View {
    typealias Tree = PartLayoutTree<QuoteLayoutPart>
    @Bindable var settings: AppSettings
    @State private var samples: AppearanceSamples
    @State private var tree: Tree
    /// 木を変えた回数と、値がまとめて変わった回数。変えるたびに見本の高さを合わせ直す。
    @State private var revision = 0
    @State private var opened: Destination?
    @State private var confirmsTidy = false
    /// レイアウトのファイルのピッカーを出している。
    @State private var importsLayout = false
    /// 読み込めなかったレイアウトのファイルの理由。
    @State private var layoutImportFailure: PostLayoutFile.ReadError?
    @Environment(\.colorScheme) private var colorScheme

    /// 重ねて開く画面。部品は置いていてもいなくても部品の画面、コンテナと空白は指定の画面にする。
    enum Destination: Hashable {
        case page(AppearancePage)
        case node(Tree.ID)
    }

    /// - Parameter page: 開いたときに重ねておく画面。
    init(settings: AppSettings, opening page: AppearancePage? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        _samples = State(initialValue: AppearanceSamples(settings: settings, tuning: tuning, now: now()))
        _tree = State(initialValue: Tree(settings.quoteLayout))
        _opened = State(initialValue: page.map(Destination.page))
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ZoomableAppearancePreviewArea(
                    timeline: samples.timeline,
                    entries: samples.entries(colorScheme: colorScheme, elements: Self.sampleElements),
                    settingsRevision: revision,
                    guideFocus: .overview,
                    guideRows: .quotes,
                    availableHeight: geometry.size.height
                )
                LayoutTreeList<QuoteLayoutEditing>(
                    tree: tree,
                    footer: footer,
                    actions: LayoutTreeActions(
                        change: apply,
                        select: { id in opened = if case .part(let part) = id { .page(.quotePart(part)) } else { .node(id) } },
                        openPage: { opened = .page($0) },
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
                )
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .navigationTitle(SettingsPage.quoteAppearance.title)
        .navigationBarTitleDisplayMode(.inline)
        .presetEditingSubtitle(settings)
        .toolbar {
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
        .navigationDestination(item: $opened) { destination in
            switch destination {
            case .page(.quotePart(let part)):
                QuoteLayoutItemView(id: .part(part), tree: tree, revision: revision, settings: settings, onChange: apply)
            case .page(let page):
                AppearancePageEditorView(title: page.title, page: page, revision: revision, guideRows: .quotes, settings: settings) { EmptyView() }
            case .node(let id):
                QuoteLayoutItemView(id: id, tree: tree, revision: revision, settings: settings, onChange: apply)
            }
        }
        .onChange(of: settings.quoteLayout) { _, layout in
            // 親に従わせたときや読み込んだときのように、この画面の外で変わったら、木を作り直す。
            guard layout != tree.layout else { return }
            tree = Tree(layout)
            revision += 1
            // 作り直した木ではコンテナのIDが振り直されるので、開いているコンテナの指定の画面は閉じる。開いたままだと、別のコンテナを指す。
            if case .node = opened {
                opened = nil
            }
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

/// 引用のレイアウトの木の1つの子の画面。指定の下に、その部品の「引用の見た目」の項目を並べる。
struct QuoteLayoutItemView: View {
    let id: PartLayoutTree<QuoteLayoutPart>.ID
    let tree: PartLayoutTree<QuoteLayoutPart>
    /// 編集画面で木を変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    @Bindable var settings: AppSettings
    let onChange: (PartLayoutTree<QuoteLayoutPart>) -> Void
    /// 余白のボックスの図で選んでいる辺。
    @State private var paddingSide = PaddingBoxEditor.Side.top
    /// コンテナの揃え方とすき間のうち、見本に塗っている印。nilなら、余白の帯を塗る。
    @State private var layoutMark: AppearanceLayoutMark?

    var body: some View {
        AppearancePageEditorView(title: QuoteLayoutEditing.title(of: id, in: tree), page: page, revision: revision, guideFocus: AppearanceGuideFocus(id: id, in: tree), layoutBand: layoutBand, guideRows: .quotes, settings: settings) {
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
