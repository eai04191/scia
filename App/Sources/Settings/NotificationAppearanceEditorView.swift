import SciaCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 「外観」の「通知」のトップの画面。上に見本、下に置いた部品の行を置き、その下に部品に結び付かない分類と、レイアウトのファイルなどのセクションを置く。
/// 部品の行を選択すると、その部品のアイテムの画面を、「レイアウト」の行を選択するとレイアウトの画面を開く。決まりはdocs/notification-layout.mdの「編集画面」にある。
/// メンションなどの投稿の部品は「外観」の「投稿」で決めるので、ここには置かない。プレビューの決まりは「外観」の「投稿」と同じで、docs/appearance.mdにある。
struct NotificationAppearanceEditorView: View {
    typealias Tree = PartLayoutTree<NotificationLayoutPart>
    @Bindable var settings: AppSettings
    @State private var samples: NotificationAppearanceSamples
    @State private var tree: Tree
    /// ツリーを変えた回数と、値がまとめて変わった回数。変えるたびに見本の高さを合わせ直す。
    @State private var revision = 0
    /// この画面の外でレイアウトが変わり、ツリーを作り直した回数。
    @State private var treeGeneration = 0
    @State private var opened: Destination?
    /// 開いたときにレイアウトの画面の上に重ねておく、文字のコンテナの自分の文字の項目。一度重ねたら、戻ってまた開いても重ねないよう、消す。
    @State private var openingTreeItem: Tree.ID?
    /// レイアウトのファイルのピッカーを出している。
    @State private var importsLayout = false
    /// 読み込めなかったレイアウトのファイルの理由。
    @State private var layoutImportFailure: PostLayoutFile.ReadError?

    /// 重ねて開く画面。
    enum Destination: Hashable {
        /// 部品のアイテムの画面か、グループの画面。
        case page(NotificationAppearancePage)
        case layout

        var appDestination: AppDestination {
            switch self {
            case .page(let page): .notificationAppearanceGroup(page.urlName)
            case .layout: .notificationAppearanceGroup(LayoutEditorScreen.layoutURLName)
            }
        }
    }

    /// - Parameter name: 開いたときに重ねておく画面のURLでの名前（`NotificationAppearancePage.urlName`、`LayoutEditorScreen.layoutURLName`、`LayoutEditorScreen.ownTextURLName(of:)`のどれか）。
    init(settings: AppSettings, opening name: String? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        _samples = State(initialValue: NotificationAppearanceSamples(settings: settings, tuning: tuning, now: now()))
        let tree = settings.layoutTree(NotificationLayoutPart.self)
        _tree = State(initialValue: tree)
        if let part = name.flatMap({ LayoutEditorScreen.ownTextPart(urlName: $0) as NotificationLayoutPart? }) {
            // 置いていない項目は開けないので、レイアウトの画面だけを開く。
            _opened = State(initialValue: .layout)
            _openingTreeItem = State(initialValue: tree.item(.text(part)) == nil ? nil : .text(part))
        } else {
            _opened = State(initialValue: name == LayoutEditorScreen.layoutURLName ? .layout : name.flatMap(NotificationAppearancePage.init(urlName:)).map(Destination.page))
        }
    }

    var body: some View {
        LayoutOverviewPaneArea<NotificationLayoutEditing>(
            timeline: samples.timeline,
            entries: samples.entries(groups: NotificationAppearancePage.overviewSampleGroups),
            settingsRevision: revision,
            guideRows: .notifications,
            tree: tree,
            footer: footer,
            actions: actions
        )
        .navigationTitle(SettingsPage.notificationAppearance.title)
        .navigationBarTitleDisplayMode(.inline)
        .presetEditingSubtitle(settings)
        .navigationDestination(item: $opened, as: { .screen($0.appDestination) }) { destination in
            switch destination {
            case .page(.part(let part)):
                NotificationAppearancePageView(page: .part(part), id: .part(part), tree: tree, revision: revision, origin: .overview, settings: settings, onChange: apply)
            case .page(let page):
                NotificationAppearancePageView(page: page, id: nil, tree: tree, revision: revision, origin: .overview, settings: settings, onChange: apply)
            case .layout:
                NotificationLayoutTreeView(settings: settings, tree: tree, treeGeneration: treeGeneration, revision: revision, footer: footer, actions: actions, onChange: apply, opening: openingTreeItem)
                    .onAppear { openingTreeItem = nil }
            }
        }
        .onChange(of: settings.layoutStoredValue(NotificationLayoutPart.self)) {
            // 親に従わせたときや読み込んだときのように、この画面の外で変わったら、ツリーを再読み込みする。
            guard let refreshed = tree.refreshed(to: settings.layoutTree(NotificationLayoutPart.self)) else { return }
            tree = refreshed.tree
            revision += 1
            if refreshed.isRebuilt { treeGeneration += 1 }
        }
        .fileImporter(isPresented: $importsLayout, allowedContentTypes: [.json]) { result in
            importLayout(result)
        }
        .layoutImportFailureAlert($layoutImportFailure)
    }

    /// トップの画面とレイアウトの画面のリストから呼ぶ操作。
    private var actions: LayoutTreeActions<NotificationLayoutEditing> {
        LayoutTreeActions(
            change: apply,
            select: { id in
                if case .part(let part) = id { opened = .page(.part(part)) }
            },
            openPage: { opened = .page($0) },
            openLayout: { opened = .layout },
            resetPage: { page in
                settings.reset(page)
                settings.resetLayoutValues(of: NotificationLayoutEditing.parts(of: page))
            },
            resetNode: { settings.resetLayoutValues(of: [LayoutNodeRef<NotificationLayoutPart>.key($0)]) },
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
    }

    /// ツリーの下のセクションに出す状態。変えた項目の点もここで決める。
    private var footer: LayoutTreeFooter<NotificationAppearancePage> {
        NotificationLayoutEditing.footer(appearance: Set(NotificationAppearancePage.all.filter { $0.values.contains(where: settings.isModified) || $0.choices.contains(where: settings.isModified) }), settings: settings, isLayoutModified: settings.isNotificationLayoutModified, isAppearanceModified: settings.isNotificationAppearanceModified)
    }

    private func apply(_ changed: Tree) {
        guard changed != tree else { return }
        revision += 1
        tree = settings.setLayoutTree(changed)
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

/// 「外観」の「通知」のレイアウトの画面。
private struct NotificationLayoutTreeView: View {
    typealias Tree = PartLayoutTree<NotificationLayoutPart>
    let settings: AppSettings
    let tree: Tree
    let treeGeneration: Int
    let revision: Int
    let footer: LayoutTreeFooter<NotificationAppearancePage>
    let actions: LayoutTreeActions<NotificationLayoutEditing>
    let onChange: (Tree) -> Void
    let opening: Tree.ID?
    @State private var samples: NotificationAppearanceSamples

    init(settings: AppSettings, tree: Tree, treeGeneration: Int, revision: Int, footer: LayoutTreeFooter<NotificationAppearancePage>, actions: LayoutTreeActions<NotificationLayoutEditing>, onChange: @escaping (Tree) -> Void, opening: Tree.ID? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        self.tree = tree
        self.treeGeneration = treeGeneration
        self.revision = revision
        self.footer = footer
        self.actions = actions
        self.onChange = onChange
        self.opening = opening
        _samples = State(initialValue: NotificationAppearanceSamples(settings: settings, tuning: tuning, now: now()))
    }

    var body: some View {
        LayoutTreeScreen<NotificationLayoutEditing, NotificationAppearancePageView>(
            timeline: samples.timeline,
            entries: samples.entries(groups: NotificationAppearancePage.overviewSampleGroups),
            settingsRevision: revision,
            guideRows: .notifications,
            tree: tree,
            treeGeneration: treeGeneration,
            footer: footer,
            actions: actions,
            opening: opening
        ) { id in
            NotificationAppearancePageView(page: Self.page(of: id), id: id, tree: tree, revision: revision, origin: .layoutTree, settings: settings, onChange: onChange)
        }
        .presetEditingSubtitle(settings)
    }

    private static func page(of id: Tree.ID) -> NotificationAppearancePage? {
        if case .part(let part) = id { .part(part) } else { nil }
    }
}

/// 「外観」の「通知」の、1つのアイテムかグループの画面。上にその画面の見本を固定し、下にその画面の外観の項目と、置き方の指定を置く（docs/appearance.mdの「アイテムの画面」）。
struct NotificationAppearancePageView: View {
    typealias Tree = PartLayoutTree<NotificationLayoutPart>
    /// 項目を並べる画面。コンテナと空白の指定の画面ではnil。
    let page: NotificationAppearancePage?
    /// 指定を並べるツリーの子。部品に結び付かないグループの画面ではnil。
    let id: Tree.ID?
    let tree: Tree
    /// 編集画面でツリーを変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    /// 開いた場所。外観とレイアウトのどちらを開いて始めるかを決める。
    let origin: LayoutItemOrigin
    @Bindable var settings: AppSettings
    let onChange: (Tree) -> Void
    @State private var samples: NotificationAppearanceSamples
    /// 最後に触った項目。
    @State private var focused: AppearanceFocus?
    /// 余白のボックスの図で選んでいる辺。
    @State private var paddingSide = PaddingBoxEditor.Side.top
    /// コンテナの揃え方と間隔のうち、見本に塗っているハイライト。nilなら、余白の帯を塗る。
    @State private var layoutMark: AppearanceLayoutMark?
    /// 横のドラッグで値を変えている。見本を、変えた項目の所へ動かすのは離してからにする。
    @State private var editing = AppearanceEditingState()

    init(page: NotificationAppearancePage?, id: Tree.ID?, tree: Tree, revision: Int, origin: LayoutItemOrigin, settings: AppSettings, onChange: @escaping (Tree) -> Void, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.page = page
        self.id = id
        self.tree = tree
        self.revision = revision
        self.origin = origin
        self.settings = settings
        self.onChange = onChange
        _samples = State(initialValue: NotificationAppearanceSamples(settings: settings, tuning: tuning, now: now()))
    }

    var body: some View {
        AppearanceItemPaneArea(
            timeline: samples.timeline,
            entries: samples.entries(groups: page?.sampleGroups ?? NotificationAppearancePage.overviewSampleGroups),
            settingsRevision: revision,
            highlight: highlight,
            guideFocus: id.flatMap { AppearanceGuideFocus(id: $0, in: tree) },
            layoutBand: editing.showsLayoutBand ? layoutBand : nil,
            isScrubbing: editing.isScrubbing,
            guideRows: .notifications,
            origin: origin,
            panes: LayoutItemPanes(hasAppearance: hasAppearanceItems, hasLayout: id.flatMap(tree.item) != nil),
            editing: editing
        ) {
            appearanceSections
        } layout: {
            if let id {
                LayoutItemSections<NotificationLayoutEditing>(id: id, tree: tree, settings: settings, onChange: onChange, paddingSide: $paddingSide, layoutMark: $layoutMark)
            }
        }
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

    /// 外観の項目のセクション。
    @ViewBuilder
    private var appearanceSections: some View {
        ForEach(page?.paddingBoxes ?? [], id: \.self) { box in
            AppearancePaddingBoxSection(box: box, settings: settings, selection: $paddingSide) { focused = .value($0) }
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
        if let values = page?.mainValues, !values.isEmpty {
            Section {
                ForEach(values) { valueRow($0) }
            }
        }
        if let page {
            AppearanceFollowSection(reads: page.reads, settings: settings)
        }
    }

    /// 外観の項目があるか。注意書きのように、置き方だけを選ぶ部品ではない。
    private var hasAppearanceItems: Bool {
        !(page?.texts ?? []).isEmpty || !(page?.otherValues ?? []).isEmpty || page.map { !AppearanceFollow.follows(of: $0.reads).isEmpty } == true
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
        case .choice(let choice): AppearanceHighlight(choice)
        case nil: nil
        }
    }

    /// 見本で帯にするもの。コンテナの揃え方と間隔を選んでいればそのハイライト、ほかは子の余白の辺。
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

/// 「外観」の「通知」のプレビューに並べる見本を、タイムライン（`TimelineViewController`）に並べて描く。何を並べるかは`NotificationAppearancePreviewSamples`にある。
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
