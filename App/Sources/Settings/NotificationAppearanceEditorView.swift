import SciaCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 「通知の見た目」のトップの画面。上に見本、下に通知のレイアウトの木を置き、木の下に部品に結び付かない分類と、レイアウトのファイルなどの節を置く。
/// 木の部品の行を押すと、置き方と見た目を並べた部品の画面を開く。決まりはdocs/notification-layout.mdの「編集画面」にある。
/// メンションなどの投稿の部品は「投稿の見た目」で決めるので、ここには置かない。プレビューの決まりは「投稿の見た目」と同じで、docs/appearance.mdにある。
struct NotificationAppearanceEditorView: View {
    typealias Tree = PartLayoutTree<NotificationLayoutPart>
    @Bindable var settings: AppSettings
    @State private var samples: NotificationAppearanceSamples
    @State private var tree: Tree
    /// 木を変えた回数と、値がまとめて変わった回数。変えるたびに見本の高さを合わせ直す。
    @State private var revision = 0
    @State private var opened: Destination?
    @State private var confirmsTidy = false
    /// レイアウトのファイルのピッカーを出している。
    @State private var importsLayout = false
    /// 読み込めなかったレイアウトのファイルの理由。
    @State private var layoutImportFailure: PostLayoutFile.ReadError?

    /// 重ねて開く画面。部品は置いていてもいなくても部品の画面、コンテナと空白は指定の画面にする。
    enum Destination: Hashable {
        case page(NotificationAppearancePage)
        case node(Tree.ID)
    }

    /// - Parameter page: 開いたときに重ねておく画面の、URLでの名前（`NotificationAppearancePage.urlName`）。
    init(settings: AppSettings, opening page: String? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        _samples = State(initialValue: NotificationAppearanceSamples(settings: settings, tuning: tuning, now: now()))
        _tree = State(initialValue: Tree(settings.notificationLayout))
        _opened = State(initialValue: page.flatMap(NotificationAppearancePage.init(urlName:)).map(Destination.page))
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ZoomableAppearancePreviewArea(
                    timeline: samples.timeline,
                    entries: samples.entries(groups: NotificationAppearancePage.overviewSampleGroups),
                    settingsRevision: revision,
                    guideFocus: .overview,
                    guideRows: .notifications,
                    availableHeight: geometry.size.height
                )
                LayoutTreeList<NotificationLayoutEditing>(
                    tree: tree,
                    footer: footer,
                    actions: LayoutTreeActions(
                        change: apply,
                        select: { id in opened = if case .part(let part) = id { .page(.part(part)) } else { .node(id) } },
                        openPage: { opened = .page($0) },
                        resetPage: { settings.reset($0) },
                        exportedLayout: { settings.notificationLayoutFileData },
                        importLayout: { importsLayout = true },
                        resetLayout: {
                            settings.resetNotificationLayout()
                            revision += 1
                        },
                        resetAll: {
                            settings.resetNotificationAppearance()
                            revision += 1
                        }
                    )
                )
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .navigationTitle(SettingsPage.notificationAppearance.title)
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
            case .page(.part(let part)):
                NotificationAppearancePageView(page: .part(part), id: .part(part), tree: tree, revision: revision, settings: settings, onChange: apply)
            case .page(let page):
                NotificationAppearancePageView(page: page, id: nil, tree: tree, revision: revision, settings: settings, onChange: apply)
            case .node(let id):
                NotificationAppearancePageView(page: nil, id: id, tree: tree, revision: revision, settings: settings, onChange: apply)
            }
        }
        .onChange(of: settings.notificationLayout) { _, layout in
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

    /// 木の下の節に出す状態。変えた項目の点もここで決める。
    private var footer: LayoutTreeFooter<NotificationAppearancePage> {
        LayoutTreeFooter(
            modifiedPages: Set(NotificationAppearancePage.all.filter { $0.values.contains(where: settings.isModified) || $0.choices.contains(where: settings.isModified) }),
            isLayoutModified: settings.isNotificationLayoutModified,
            isAppearanceModified: settings.isNotificationAppearanceModified,
            parentName: settings.parentPresetName
        )
    }

    private func apply(_ changed: Tree) {
        guard changed != tree else { return }
        tree = changed
        revision += 1
        settings.notificationLayout = changed.layout
    }

    /// 選んだファイルを読み込み、編集しているプリセットの通知のレイアウトにする。読めなければ、レイアウトを変えずに理由を出す。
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
        if let failure = settings.importNotificationLayout(data) {
            layoutImportFailure = failure
        } else {
            revision += 1
        }
    }
}

/// 「通知の見た目」の、1つの部品か分類か、コンテナの画面。上にその画面の見本を固定し、下に置き方の指定と、その画面の項目を置く。
struct NotificationAppearancePageView: View {
    typealias Tree = PartLayoutTree<NotificationLayoutPart>
    /// 項目を並べる画面。コンテナと空白の指定の画面ではnil。
    let page: NotificationAppearancePage?
    /// 指定を並べる木の子。部品に結び付かない分類の画面ではnil。
    let id: Tree.ID?
    let tree: Tree
    /// 編集画面で木を変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    @Bindable var settings: AppSettings
    let onChange: (Tree) -> Void
    @State private var samples: NotificationAppearanceSamples
    /// 最後に触った項目。
    @State private var focused: AppearanceFocus?
    /// 余白のボックスの図で選んでいる辺。
    @State private var paddingSide = PaddingBoxEditor.Side.top
    /// コンテナの揃え方とすき間のうち、見本に塗っている印。nilなら、余白の帯を塗る。
    @State private var layoutMark: AppearanceLayoutMark?
    /// 横のドラッグで値を変えている。見本を、変えた項目の所へ動かすのは離してからにする。
    @State private var editing = AppearanceEditingState()

    init(page: NotificationAppearancePage?, id: Tree.ID?, tree: Tree, revision: Int, settings: AppSettings, onChange: @escaping (Tree) -> Void, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.page = page
        self.id = id
        self.tree = tree
        self.revision = revision
        self.settings = settings
        self.onChange = onChange
        _samples = State(initialValue: NotificationAppearanceSamples(settings: settings, tuning: tuning, now: now()))
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ZoomableAppearancePreviewArea(
                    timeline: samples.timeline,
                    entries: samples.entries(groups: page?.sampleGroups ?? NotificationAppearancePage.overviewSampleGroups),
                    settingsRevision: revision,
                    highlight: highlight,
                    guideFocus: id.flatMap { AppearanceGuideFocus(id: $0, in: tree) },
                    layoutBand: editing.showsLayoutBand ? layoutBand : nil,
                    isScrubbing: editing.isScrubbing,
                    guideRows: .notifications,
                    availableHeight: geometry.size.height
                )
                Form {
                    if let id {
                        LayoutItemSections<NotificationLayoutEditing>(id: id, tree: tree, settings: settings, onChange: onChange, paddingSide: $paddingSide, layoutMark: $layoutMark)
                    }
                    let texts = page?.texts ?? []
                    ForEach(texts) { text in
                        Section {
                            ForEach(text.textValues) { valueRow($0) }
                        } header: {
                            Text(SettingsTexts.Appearance.textSection(of: text, isNamed: texts.count > 1))
                        }
                        if !text.emojiValues.isEmpty || !text.emojiChoices.isEmpty {
                            Section {
                                ForEach(text.emojiChoices, id: \.self) { choice in
                                    AppearanceChoiceRow(choice: choice, settings: settings, onFocus: { focused = .choice(choice) }, onToggleFocus: { toggleFocus(.choice(choice)) })
                                }
                                ForEach(text.emojiValues) { valueRow($0) }
                            } header: {
                                Text(SettingsTexts.Appearance.emojiSection(of: text, isNamed: texts.count > 1))
                            }
                        }
                    }
                    if let values = page?.otherValues, !values.isEmpty {
                        Section {
                            ForEach(values) { valueRow($0) }
                        }
                    }
                }
            }
        }
        .numberFieldDoneButton()
        .environment(\.appearanceEditing, editing)
        // 余白の帯と、ほかの項目の強調表示は、どちらか一方だけを出す。
        .onChange(of: focused) { _, focus in
            if focus != nil { editing.showsLayoutBand = false }
        }
        .onChange(of: editing.showsLayoutBand) { _, shows in
            if shows { focused = nil }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .presetEditingSubtitle(settings)
    }

    private func valueRow(_ item: AppearanceValue) -> some View {
        AppearanceValueRow(
            item: item,
            settings: settings,
            isFocused: focused == .value(item),
            onFocus: { focused = .value(item) },
            onToggleFocus: { toggleFocus(.value(item)) }
        )
    }

    private func toggleFocus(_ focus: AppearanceFocus) {
        focused = focused == focus ? nil : focus
    }

    /// 触っている項目の、見本の中で示す場所。
    private var highlight: AppearanceHighlight? {
        switch focused {
        case .value(let item): AppearanceHighlight(item)
        case .choice(let choice): choice.highlight
        case nil: nil
        }
    }

    /// 見本で帯にするもの。コンテナの揃え方とすき間を選んでいればその印、ほかは子の余白の辺。
    private var layoutBand: AppearanceLayoutBand? {
        if let layoutMark { return .mark(layoutMark) }
        guard let id, let item = tree.item(id) else { return nil }
        return .padding(AppearancePaddingBand(side: paddingSide, padding: item.padding))
    }

    private var title: String {
        if let page { return page.title }
        return id.map { NotificationLayoutEditing.title(of: $0, in: tree) } ?? ""
    }
}

/// 「通知の見た目」のプレビューに並べる見本を、タイムライン（`TimelineViewController`）に並べて描く。何を並べるかは`NotificationAppearancePreviewSamples`にある。
/// 画像は通信しないよう、アプリのアイコンから作ったものと同梱した写真を使う。
@MainActor
struct NotificationAppearanceSamples {
    /// 見本を並べるタイムライン。見本を組むのにも、プレビューに置いて見せるのにも使う。1つの画面に1つずつ置く。
    let timeline: TimelineViewController
    private let samples: NotificationAppearancePreviewSamples

    init(settings: AppSettings, tuning: TuningStore, now: Date) {
        timeline = .appearancePreview(texts: .notifications, filterContext: .notifications, myAccountID: NotificationAppearancePreviewSamples.myAccountID, tuning: tuning, settings: settings)
        samples = NotificationAppearancePreviewSamples(now: now, sources: PreviewImages.notificationSampleSources())
    }

    /// プレビューのタイムラインに並べる見本。
    /// - Parameter groups: 見本を出す分類。nilならすべての見本を返す。
    func entries(groups: Set<AppearanceGroup.ID>? = nil) -> [TimelineEntry] {
        samples.notifications(groups: groups).map { .notification($0) }
    }

    /// 見本の行の中身。テストで、見本の部品の位置を測るのに使う。
    func configurations(groups: Set<AppearanceGroup.ID>? = nil) -> [any UIContentConfiguration] {
        entries(groups: groups).compactMap { entry in
            guard case .notification(let notification) = entry else { return nil }
            return timeline.contentConfiguration(for: notification, base: .cell())
        }
    }
}
