import SciaCore
import SwiftUI
import UIKit

/// 「外観」の「投稿」のトップの画面。上に見本、下に置いた部品の行を置き、その下に部品に結び付かない分類と、レイアウトのファイルなどのセクションを置く。
/// 部品の行を選択すると、その部品のアイテムの画面を、「レイアウト」の行を選択するとレイアウトの画面を開く。決まりはdocs/appearance.mdの「プレビュー」と、docs/post-layout.mdの「編集画面」にある。
struct AppearanceEditorView: View {
    @Bindable var settings: AppSettings
    @State private var samples: AppearanceSamples
    @State private var tree: PostLayoutTree
    /// ツリーを変えた回数と、値がまとめて変わった回数。変えるたびに見本の高さを合わせ直す。
    @State private var revision = 0
    /// この画面の外でレイアウトが変わり、ツリーを作り直した回数。
    @State private var treeGeneration = 0
    @State private var opened: Destination?
    /// 開いたときにレイアウトの画面から続けて開く、文字のコンテナ自身の文字の項目。一度開いたら、戻って再度開いても開かないようにクリアする。
    @State private var openingTreeItem: PostLayoutTree.ID?
    @Environment(\.colorScheme) private var colorScheme

    /// プッシュ遷移で開く画面。
    enum Destination: Hashable {
        /// 部品のアイテムの画面か、グループの画面。
        case page(AppearancePage)
        case layout

        var appDestination: AppDestination {
            switch self {
            case .page(let page): AppDestination(appearancePage: page)
            case .layout: .appearanceGroup(LayoutEditorScreen.layoutURLName)
            }
        }
    }

    /// - Parameter name: 開いたときに続けて開く画面のURLでの名前（`AppearancePage`の`urlName`、`LayoutEditorScreen.layoutURLName`、`LayoutEditorScreen.ownTextURLName(of:)`のどれか）。
    init(settings: AppSettings, opening name: String? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
        self.settings = settings
        _samples = State(initialValue: AppearanceSamples(settings: settings, tuning: tuning, now: now()))
        let tree = settings.layoutTree(PostLayoutPart.self)
        _tree = State(initialValue: tree)
        if let part = name.flatMap({ LayoutEditorScreen.ownTextPart(urlName: $0) as PostLayoutPart? }) {
            // 置いていない項目は開けないので、レイアウトの画面だけを開く。
            _opened = State(initialValue: .layout)
            _openingTreeItem = State(initialValue: tree.item(.text(part)) == nil ? nil : .text(part))
        } else {
            _opened = State(initialValue: name == LayoutEditorScreen.layoutURLName ? .layout : name.flatMap(AppearancePage.init(urlName:)).map(Destination.page))
        }
    }

    var body: some View {
        LayoutOverviewPaneArea<PostLayoutEditing>(
            timeline: samples.timeline,
            entries: samples.entries(colorScheme: colorScheme, elements: settings.appearanceSampleElements),
            settingsRevision: revision,
            sampleKey: settings.appearanceSampleElements,
            tree: tree,
            footer: footer,
            actions: actions
        )
        .onChange(of: samples.presentation(colorScheme: colorScheme, elements: settings.appearanceSampleElements), initial: true) { samples.present($1) }
        .navigationTitle(SettingsPage.appearance.title)
        .navigationBarTitleDisplayMode(.inline)
        .presetEditingSubtitle(settings)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PostLayoutSamplePicker(selection: $settings.appearanceSampleElements)
            }
        }
        .onChange(of: settings.appearanceSampleElements) {
            revision += 1
        }
        .navigationDestination(item: $opened, as: { .screen($0.appDestination) }) { destination in
            switch destination {
            case .page(.part(let part)):
                PostLayoutItemView(id: .part(part), tree: tree, origin: .overview, revision: revision, settings: settings, onChange: apply)
            case .page(let page):
                AppearancePageEditorView(title: page.title, page: page, settings: settings) { EmptyView() }
            case .layout:
                PostLayoutTreeView(settings: settings, tree: tree, treeGeneration: treeGeneration, revision: revision, footer: footer, actions: actions, onChange: apply, opening: openingTreeItem)
                    .onAppear { openingTreeItem = nil }
            }
        }
        .onChange(of: settings.layoutStoredValue(PostLayoutPart.self)) {
            // 親に従わせたときのように、この画面の外で変わったら、ツリーを再読み込みする。
            guard let refreshed = tree.refreshed(to: settings.layoutTree(PostLayoutPart.self)) else { return }
            tree = refreshed.tree
            revision += 1
            if refreshed.isRebuilt { treeGeneration += 1 }
        }
        .task(.withoutRequests) { await samples.showAnimatedAvatarWhenReady(colorScheme: colorScheme, elements: settings.appearanceSampleElements) }
    }

    /// トップの画面とレイアウトの画面のリストから呼ぶ操作。
    private var actions: PostLayoutTreeActions {
        PostLayoutTreeActions(
            change: apply,
            select: { id in
                if case .part(let part) = id { opened = .page(.part(part)) }
            },
            openPage: { opened = .page($0) },
            openLayout: { opened = .layout },
            resetPage: { page in
                settings.reset(page)
                settings.resetLayoutValues(of: PostLayoutEditing.parts(of: page))
            },
            resetNode: { settings.resetLayoutValues(of: [LayoutNodeRef<PostLayoutPart>.key($0)]) },
            setRevealsAllPartsInThread: { settings.appearance.revealsAllPartsInThread = $0 },
            resetRevealsAllPartsInThread: { settings.resetRevealsAllPartsInThread() },
            resetLayout: {
                settings.resetPostLayout()
                revision += 1
            },
            resetAll: {
                settings.resetAppearance()
                revision += 1
            }
        )
    }

    /// ツリーの下のセクションに出す状態。変更済みインジケーター（点）の表示もここで決める。
    private var footer: PostLayoutTreeFooter {
        var footer = PostLayoutEditing.footer(appearance: Set(AppearancePage.all.filter { settings.isModified($0) }), settings: settings, isLayoutModified: settings.isPostLayoutModified, isAppearanceModified: settings.isAppearanceModified)
        footer.revealsAllPartsInThread = settings.appearance.revealsAllPartsInThread
        footer.isRevealsAllPartsInThreadModified = settings.isRevealsAllPartsInThreadModified
        return footer
    }

    private func apply(_ changed: PostLayoutTree) {
        guard changed != tree else { return }
        revision += 1
        tree = settings.setLayoutTree(changed)
    }

}

/// 「外観」の「投稿」のレイアウトの画面。見本は、トップの画面と同じく選んだ要素で組む。
private struct PostLayoutTreeView: View {
    @Bindable var settings: AppSettings
    let tree: PostLayoutTree
    let treeGeneration: Int
    let revision: Int
    let footer: PostLayoutTreeFooter
    let actions: PostLayoutTreeActions
    let onChange: (PostLayoutTree) -> Void
    let opening: PostLayoutTree.ID?
    @State private var samples: AppearanceSamples
    @Environment(\.colorScheme) private var colorScheme

    init(settings: AppSettings, tree: PostLayoutTree, treeGeneration: Int, revision: Int, footer: PostLayoutTreeFooter, actions: PostLayoutTreeActions, onChange: @escaping (PostLayoutTree) -> Void, opening: PostLayoutTree.ID? = nil, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now) {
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
        LayoutTreeScreen<PostLayoutEditing, PostLayoutItemView>(
            timeline: samples.timeline,
            entries: samples.entries(colorScheme: colorScheme, elements: settings.appearanceSampleElements),
            settingsRevision: revision,
            sampleKey: settings.appearanceSampleElements,
            tree: tree,
            treeGeneration: treeGeneration,
            footer: footer,
            actions: actions,
            opening: opening
        ) { id in
            PostLayoutItemView(id: id, tree: tree, origin: .layoutTree, revision: revision, settings: settings, onChange: onChange)
        }
        .onChange(of: samples.presentation(colorScheme: colorScheme, elements: settings.appearanceSampleElements), initial: true) { samples.present($1) }
        .presetEditingSubtitle(settings)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PostLayoutSamplePicker(selection: $settings.appearanceSampleElements)
            }
        }
        .task(.withoutRequests) { await samples.showAnimatedAvatarWhenReady(colorScheme: colorScheme, elements: settings.appearanceSampleElements) }
    }
}

/// 「外観」の「投稿」の、1つのアイテムかグループの画面。上に見本を固定し、下にその画面の外観の項目と、置き方のセクション（`placement`）を置く。決まりはdocs/appearance.mdの「プレビュー」と「アイテムの画面」にある。
/// 最後にフォーカスした項目にしか要らない見本は、フォーカスしている間だけプレビューに追加する。
struct AppearancePageEditorView<Placement: View>: View {
    let title: String
    /// 項目を並べる画面。コンテナと空白の指定の画面のように、外観の項目を持たない画面ではnil。
    let page: AppearancePage?
    /// レイアウトを変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    /// ガイド線で不透明度を上げる対象。部品とコンテナの指定の画面で渡す。
    let guideFocus: AppearanceGuideFocus?
    /// 見本にハイライト表示する、レイアウトの子の余白の辺。子の指定の画面で、余白のボックス図の辺を選択したときに渡す。
    let layoutBand: AppearanceLayoutBand?
    /// ガイド線を引く行。「外観」の「引用」の画面では、カードの中に引く。
    let guideRows: AppearanceGuideRows
    /// 開いた場所。外観とレイアウトのどちらを開いて始めるかを決める。
    let origin: LayoutItemOrigin
    /// 置き方のセクションがあるか。置いた部品、コンテナ、空白の画面だけにある。
    let hasPlacement: Bool
    @Bindable var settings: AppSettings
    let placement: Placement
    @State private var samples: AppearanceSamples
    /// 最後にフォーカスした項目。
    @State private var focused: AppearanceFocus?
    /// 「詳しい項目」を開いたか。開いたら、画面を閉じるまで開いたままにする。
    @State private var showsDetails = false
    /// 名前を付けた値から選ぶ項目のうち、この画面で「カスタム」を選んだ項目。値が名前の付いた値になっても数値の行を出し続けるため、値からは決めない。
    @State private var customValueItems: Set<AppearanceValue.ID> = []
    /// 横のドラッグで値を変更中。見本を変更した項目の位置へ動かすのは指を離してからにする。
    @State private var editing = AppearanceEditingState()
    /// 余白のボックス図で選択中の辺。
    @State private var paddingSide = PaddingBoxEditor.Side.top
    /// 「全体」の画面のプレビューに並べる行。画面を閉じると保持せずリセットされる。
    @State private var globalRows = GlobalAppearancePreviewRows.initial
    /// 「全体」の画面のプレビューの、通知の行の見本。ほかの画面ではnil。
    private let notificationSamples: NotificationAppearancePreviewSamples?
    @Environment(\.colorScheme) private var colorScheme

    init(title: String, page: AppearancePage?, revision: Int = 0, guideFocus: AppearanceGuideFocus? = nil, layoutBand: AppearanceLayoutBand? = nil, guideRows: AppearanceGuideRows = .posts, origin: LayoutItemOrigin = .overview, hasPlacement: Bool = false, settings: AppSettings, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now, @ViewBuilder placement: () -> Placement) {
        self.title = title
        self.page = page
        self.revision = revision
        self.guideFocus = guideFocus
        self.layoutBand = layoutBand
        self.guideRows = guideRows
        self.origin = origin
        self.hasPlacement = hasPlacement
        self.settings = settings
        self.placement = placement()
        _samples = State(initialValue: AppearanceSamples(settings: settings, tuning: tuning, now: now()))
        notificationSamples = page == .global ? NotificationAppearancePreviewSamples(now: now(), sources: PreviewImages.notificationSampleSources()) : nil
        // 開いたときに名前のない値なら、「カスタム」を選んだ状態で始める。値が名前の付いた値になっても、数値の行を消さないため。
        _customValueItems = State(initialValue: Set((page?.values ?? []).filter { item in
            item.namedValues.map { $0.customValueTitle != nil && $0.option(for: settings.value(of: item)) == nil } ?? false
        }.map(\.id)))
    }

    var body: some View {
        VStack(spacing: 0) {
            if page == .global {
                globalRowsPicker
            }
            itemPane
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .onChange(of: samples.presentation(colorScheme: previewColorScheme, elements: sampleElements), initial: true) { samples.present($1) }
        // 余白の帯と、ほかの項目の強調表示は、どちらか一方だけを出す。
        .onChange(of: focused) { _, focus in
            if focus != nil { editing.showsLayoutBand = false }
        }
        .onChange(of: editing.showsLayoutBand) { _, shows in
            if shows { focused = nil }
        }
        // 親のプリセットの値に戻した項目は、どこから戻しても、戻した値から選び直す。名前のない値なら「カスタム」のまま。
        .onChange(of: modifiedCustomValueItems) { old, new in
            for id in old.subtracting(new) {
                guard let item = page?.values.first(where: { $0.id == id }), item.namedValues?.option(for: settings.value(of: item)) != nil else { continue }
                customValueItems.remove(id)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 「外観」の「引用」の見本は画面ごとに決めた要素だけで組むため、見本の要素ピッカーは出さない。「全体」の画面では、投稿を並べている間だけ出す。
            if guideRows == .posts, page != .global || globalRows == .posts {
                ToolbarItem(placement: .topBarTrailing) {
                    PostLayoutSamplePicker(selection: $settings.appearanceSampleElements)
                }
            }
        }
        .task(.withoutRequests) { await samples.showAnimatedAvatarWhenReady(colorScheme: previewColorScheme, elements: sampleElements, focus: focused) }
        .presetEditingSubtitle(settings)
    }

    /// 「全体」の画面の、プレビューに並べる行を選ぶセグメンテッドコントロール（docs/appearance.mdの「「全体」の画面のプレビュー」）。
    private var globalRowsPicker: some View {
        Picker(SettingsPage.globalAppearance.title(), selection: $globalRows) {
            ForEach(GlobalAppearancePreviewRows.allCases, id: \.self) { rows in
                Text(rows.title).tag(rows)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var itemPane: some View {
        AppearanceItemPaneArea(
            timeline: samples.timeline,
            entries: previewEntries,
            interfaceStyle: focused?.colorScheme.map { $0 == .dark ? .dark : .light } ?? .unspecified,
            settingsRevision: revision,
            sampleKey: page == .global ? AnyHashable([AnyHashable(sampleElements), AnyHashable(globalRows)]) : AnyHashable(sampleElements),
            highlight: highlight,
            guideFocus: guideFocus,
            layoutBand: editing.showsLayoutBand ? layoutBand : nil,
            isScrubbing: editing.isScrubbing,
            guideRows: guideRows,
            origin: origin,
            panes: LayoutItemPanes(hasAppearance: hasAppearanceItems, hasLayout: hasPlacement),
            editing: editing
        ) {
            appearanceSections
        } layout: {
            placement
        }
    }

    /// プレビューに並べる見本。「全体」の画面では、選んだ行だけを並べる。
    private var previewEntries: [TimelineEntry] {
        guard page == .global else {
            return samples.entries(colorScheme: previewColorScheme, elements: sampleElements, focus: focused)
        }
        switch globalRows {
        case .posts: return samples.entries(colorScheme: previewColorScheme, elements: sampleElements, focus: focused)
        case .notifications: return (notificationSamples?.notifications(groups: NotificationAppearancePage.overviewSampleGroups) ?? []).map { .notification($0) }
        case .accounts: return samples.accountEntries(colorScheme: previewColorScheme)
        }
    }

    /// 外観の項目のセクション。「詳しい項目」の行を最後に置く。
    @ViewBuilder
    private var appearanceSections: some View {
        ForEach(page?.paddingBoxes ?? [], id: \.self) { box in
            AppearancePaddingBoxSection(box: box, settings: settings, selection: $paddingSide) { focused = .value($0) }
        }
        // 選んで決める項目のない画面では、中身のないセクションは描かれない。
        Section {
            ForEach(choices, id: \.self) { choice in
                choiceRow(choice)
            }
        }
        ForEach(page?.sections ?? [], id: \.self) { section in
            Section {
                ForEach(section.items, id: \.self) { item in
                    switch item {
                    case .choice(let choice):
                        if isShown(choice) { choiceRow(choice) }
                    case .value(let value):
                        valueRows(value)
                    }
                }
            }
        }
        let texts = page?.texts ?? []
        ForEach(texts) { text in
            textSections(text, isNamed: texts.count > 1)
        }
        Section {
            ForEach(page?.mainValues ?? []) { item in
                valueRows(item)
            }
        }
        if let page {
            AppearanceFollowSection(reads: page.reads, settings: settings)
        }
        if let detailValues = page?.detailValues, !detailValues.isEmpty {
            Section {
                if showsDetails {
                    ForEach(detailValues) { item in
                        valueRows(item)
                    }
                } else {
                    Button {
                        showsDetails = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(SettingsTexts.Appearance.detailItems)
                            ModifiedIndicator(isModified: detailValues.contains(where: settings.isModified))
                        }
                    }
                }
            }
        }
    }

    /// 外観の項目があるか。「引用」のように、置き方だけを選ぶ部品ではない。
    private var hasAppearanceItems: Bool {
        guard let page else { return false }
        return !page.paddingBoxes.isEmpty || !choices.isEmpty || !page.sections.isEmpty || !page.texts.isEmpty || !page.mainValues.isEmpty || !page.detailValues.isEmpty
            || !AppearanceFollow.follows(of: page.reads).isEmpty
    }

    /// 見本に足す要素。選んだ要素に、この画面を開いている間だけ、画面の項目に要る要素を足す（docs/appearance.mdの「見本の選び方」）。
    private var sampleElements: Set<AppearanceSampleElement> {
        guard guideRows == .posts else { return page?.sampleElements ?? [.quote] }
        // 「全体」の画面で投稿を並べるときは、ユーザーの一覧の行を足さない。
        if page == .global, globalRows == .posts { return settings.appearanceSampleElements }
        return settings.appearanceSampleElements.union(page?.sampleElements ?? [])
    }

    /// フォーカス中の項目の、見本上でのハイライト対象（docs/appearance.mdの「強調表示」）。
    private var highlight: AppearanceHighlight? {
        switch focused {
        case .value(let item): AppearanceHighlight(item)
        case .choice(let choice): AppearanceHighlight(choice)
        case nil: nil
        }
    }

    /// 見本を描画する外観モード。ライト・ダークのどちらか一方にしか効かない項目をフォーカスしている間は、そのモードで描画する。端末と異なるモードの項目では、値を変えても見本が変わらないため。
    private var previewColorScheme: ColorScheme {
        focused?.colorScheme ?? colorScheme
    }

    @ViewBuilder
    private func valueRows(_ item: AppearanceValue) -> some View {
        Group {
            if let namedValues = item.namedValues, namedValues.customValueTitle != nil {
                namedValueRow(item, namedValues)
                if choosesCustom(item, namedValues), let customValueTitle = namedValues.customValueTitle {
                    valueRow(item, title: customValueTitle)
                }
            } else {
                valueRow(item)
            }
        }
    }

    private func valueRow(_ item: AppearanceValue, title: String? = nil) -> some View {
        AppearanceValueRow(
            item: item,
            settings: settings,
            isFocused: focused == .value(item),
            onFocus: { focused = .value(item) },
            onToggleFocus: { toggleFocus(.value(item)) },
            title: title
        )
    }

    /// 「カスタム」を選んだ項目のうち、読んでいるプリセットが変えた項目。
    private var modifiedCustomValueItems: Set<AppearanceValue.ID> {
        Set((page?.values ?? []).filter { customValueItems.contains($0.id) && settings.isModified($0) }.map(\.id))
    }

    /// 値に名前が付いていなければ、選んでいなくても「カスタム」にする。親のプリセットに従わせて、名前のない値になったときなど。
    private func choosesCustom(_ item: AppearanceValue, _ namedValues: AppearanceValue.NamedValues) -> Bool {
        customValueItems.contains(item.id) || namedValues.option(for: settings.value(of: item)) == nil
    }

    private func namedValueRow(_ item: AppearanceValue, _ namedValues: AppearanceValue.NamedValues) -> some View {
        let options = namedValues.options
        let selection = Binding {
            choosesCustom(item, namedValues) ? options.count : options.firstIndex { $0.value == settings.value(of: item) } ?? options.count
        } set: { index in
            if options.indices.contains(index) {
                customValueItems.remove(item.id)
                settings.setValue(options[index].value, for: item)
            } else {
                customValueItems.insert(item.id)
            }
            focused = .value(item)
        }
        let titles = options.map(\.title) + [SettingsTexts.Appearance.customValue]
        return PopUpChoiceRow(
            title: item.title,
            selection: selection,
            options: titles.enumerated().map { (value: $0.offset, title: $0.element, subtitle: nil) },
            isModified: settings.isModified(item),
            onOpen: { focused = .value(item) },
            onTapTitle: { toggleFocus(.value(item)) }
        )
        .contextMenu {
            Button(SettingsTexts.Appearance.followParent(name: settings.parentPresetName), systemImage: "arrow.uturn.backward") {
                settings.reset([item])
                focused = .value(item)
            }
            .disabled(!settings.isModified(item))
        }
    }

    /// 項目の名前をタップしたとき、その項目をフォーカス対象にする。すでにフォーカス中なら解除する。
    private func toggleFocus(_ focus: AppearanceFocus) {
        focused = focused == focus ? nil : focus
    }

    /// 数値ではなく選んで決める項目のうち、テキストの選択肢のほか。その画面の項目の先頭に置く。何を、どの順で、どんな名前で並べるかは`AppearancePage`にある。
    private var choices: [AppearanceChoice] {
        (page?.otherChoices ?? []).filter(isShown)
    }

    private func isShown(_ choice: AppearanceChoice) -> Bool {
        (choice != .drawsReactionGlowInHDR || ReactionGlowView.mayDrawInHDR) && choice.isShown(in: settings.appearance)
    }

    private func choiceRow(_ choice: AppearanceChoice) -> some View {
        AppearanceChoiceRow(choice: choice, settings: settings, onFocus: { focused = .choice(choice) }, onToggleFocus: { toggleFocus(.choice(choice)) })
    }

    /// テキストの「文字」と「絵文字」のセクション（docs/appearance.mdの「テキスト」）。
    @ViewBuilder
    private func textSections(_ text: AppearanceText, isNamed: Bool) -> some View {
        Section {
            ForEach(text.textValues) { item in
                valueRows(item)
            }
        } header: {
            Text(SettingsTexts.Appearance.textSection(of: text, isNamed: isNamed))
        }
        if !text.emojiValues.isEmpty || !text.emojiChoices.isEmpty {
            Section {
                ForEach(text.emojiChoices, id: \.self) { choice in
                    choiceRow(choice)
                }
                ForEach(text.emojiValues) { item in
                    valueRows(item)
                }
            } header: {
                Text(SettingsTexts.Appearance.emojiSection(of: text, isNamed: isNamed))
            }
        }
    }
}

/// 選んで決める項目の1行。スイッチか、名前の付いた選択肢から選ぶ行で描く。
struct AppearanceChoiceRow: View {
    let choice: AppearanceChoice
    @Bindable var settings: AppSettings
    /// 値を変えたときと、メニューを開いたときに呼ぶ。
    let onFocus: () -> Void
    /// 名前をタップしたときに呼ぶ。示していれば、示すのをやめる。
    let onToggleFocus: () -> Void
    @State private var isPickingSymbol = false
    /// 「このバージョンでは使えない値」の行の番号。選択肢の番号（0から）と重ならない。
    private static let unavailableIndex = -1

    var body: some View {
        switch choice.control {
        case .toggle(let keyPath):
            // スイッチは選択するとすぐ切り替わるため、切り替えたタイミングでフォーカス対象にする。メニューで選ぶ項目は、メニューを開いたときにする。
            let isOn = Binding {
                settings[keyPath: keyPath]
            } set: { newValue in
                guard settings[keyPath: keyPath] != newValue else { return }
                settings[keyPath: keyPath] = newValue
                onFocus()
            }
            TitledToggleRow(title: choice.title, isOn: isOn, isModified: settings.isModified(choice), onTapTitle: onToggleFocus)
                .contextMenu { resetButton }
        case .options(let options):
            // 新しいバージョンが足した選択肢が選ばれていれば、「このバージョンでは使えない値」を選ばれた状態で出す（docs/settings-storage.md）。
            let isUnavailable = settings.hasUnavailableValue(choice)
            let unavailable = isUnavailable ? [(value: Self.unavailableIndex, title: SettingsTexts.unavailableValue, subtitle: String?.none)] : []
            PopUpChoiceRow(
                title: choice.title,
                selection: Binding { isUnavailable ? Self.unavailableIndex : options.selectedIndex(settings) } set: { index in
                    guard index != Self.unavailableIndex else { return }
                    options.select(index, settings)
                },
                options: unavailable + zip(options.titles, options.subtitles(settings)).enumerated().map { (value: $0.offset, title: $0.element.0, subtitle: $0.element.1) },
                isModified: settings.isModified(choice),
                onOpen: onFocus,
                onTapTitle: onToggleFocus
            )
            .contextMenu { resetButton }
        case .text(let keyPath):
            TitledTextFieldRow(
                title: choice.title,
                text: Binding { settings[keyPath: keyPath] } set: {
                    settings[keyPath: keyPath] = $0
                    choice.pin(in: settings)
                },
                settings: settings,
                isModified: settings.isModified(choice),
                onEdit: onFocus,
                onTapTitle: onToggleFocus
            )
            .contextMenu { resetButton }
        case .symbol(let keyPath):
            symbolRow(keyPath)
                .contextMenu { resetButton }
                .sheet(isPresented: $isPickingSymbol, as: .transient) {
                    NavigationStack {
                        SymbolPicker(pairedOnly: choice == .favouriteSymbol) { name in
                            selectSymbol(name, keyPath)
                            isPickingSymbol = false
                        }
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle(SymbolPaletteTexts.title)
                        .navigationBarTitleDisplayMode(.inline)
                    }
                    .presentationDetents([.medium, .large])
                }
        }
    }

    private func selectSymbol(_ name: String, _ keyPath: ReferenceWritableKeyPath<AppSettings, String>) {
        settings[keyPath: keyPath] = name
        choice.pin(in: settings)
        onFocus()
    }

    @ViewBuilder
    private func symbolRow(_ keyPath: ReferenceWritableKeyPath<AppSettings, String>) -> some View {
        if choice == .favouriteSymbol {
            let selected = FavouriteIcon.named(settings[keyPath: keyPath])
            let presets = [FavouriteIcon.star, .heart]
            let unavailable = selected == nil || settings.hasUnavailableValue(choice)
            let unknown = unavailable ? [(value: Self.unavailableIndex, title: SettingsTexts.unavailableValue, subtitle: String?.none)] : []
            let options = presets.enumerated().map { (value: $0.offset, title: $0.element.title, subtitle: String?.none) }
            PopUpChoiceRow(
                title: choice.title,
                selection: Binding {
                    unavailable ? Self.unavailableIndex : presets.firstIndex { $0 == selected } ?? presets.count
                } set: { index in
                    if presets.indices.contains(index) {
                        selectSymbol(presets[index].outline, keyPath)
                    } else if index == presets.count {
                        isPickingSymbol = true
                    }
                },
                options: unknown + options + [(presets.count, FavouriteIcon.otherTitle, nil)],
                isModified: settings.isModified(choice),
                onOpen: onFocus,
                symbolPair: unavailable ? nil : selected,
                optionSymbols: Dictionary(uniqueKeysWithValues: presets.enumerated().map { ($0.offset, $0.element.outline) }),
                onTapTitle: onToggleFocus
            )
        } else {
            TitledSymbolRow(title: choice.title, symbolName: settings[keyPath: keyPath], isModified: settings.isModified(choice)) {
                onFocus()
                isPickingSymbol = true
            }
        }
    }

    private var resetButton: some View {
        Button(SettingsTexts.Appearance.followParent(name: settings.parentPresetName), systemImage: "arrow.uturn.backward") {
            settings.reset(choice)
            onFocus()
        }
        .disabled(!settings.isModified(choice))
    }
}

/// 「外観」の「投稿」と「外観」の「通知」の見本の枠。
enum AppearancePreview {
    /// 見本の高さの上限。画面の高さに対する割合。
    static let heightLimit: CGFloat = 0.42
}

extension AppearanceFocus {
    /// この項目が効く外観モード。どちらのモードでも効く項目はnil。
    var colorScheme: ColorScheme? {
        switch scheme {
        case .light: .light
        case .dark: .dark
        case nil: nil
        }
    }
}

/// 数値の項目の1行。値はステッパーで1刻みずつ変える。スライダーより、1ptの違いを合わせやすいため。
struct AppearanceValueRow: View {
    let item: AppearanceValue
    @Bindable var settings: AppSettings
    let isFocused: Bool
    /// 値を変えたときに呼ぶ。変えた項目は示し続ける。
    let onFocus: () -> Void
    /// 名前をタップしたときに呼ぶ。示していれば、示すのをやめる。
    let onToggleFocus: () -> Void
    /// 行に出す名前。nilなら項目の名前。
    var title: String?

    var body: some View {
        Group {
            // 名前の付いた値だけから選ぶ項目（文字の太さ）は、選択の行で描く。「カスタム」の数値の行は出さない。
            if let namedValues = item.namedValues, namedValues.customValueTitle == nil {
                PopUpChoiceRow(
                    title: title ?? item.title,
                    selection: value,
                    options: namedValues.options.map { (value: $0.value, title: $0.title, subtitle: nil) },
                    isModified: settings.isModified(item),
                    onOpen: onFocus,
                    onTapTitle: onToggleFocus,
                    // 値を変えても行の高さを変えない。操作中のUIパーツが指の下から動かないようにするため。
                    reservesWidestOption: true
                )
            } else {
                numberRow
            }
        }
        .contextMenu {
            Button(SettingsTexts.Appearance.followParent(name: settings.parentPresetName), systemImage: "arrow.uturn.backward") {
                settings.reset([item])
                onFocus()
            }
            .disabled(!settings.isModified(item))
        }
    }

    private var numberRow: some View {
        HStack {
            // 数値の欄とステッパーのほかの、行の空いている所から横にドラッグして値を変える（docs/appearance.mdの「スクラブ」）。
            ScrubArea(range: item.range, step: item.step, value: { settings.value(of: item) }, set: { settings.setValue($0, for: item) }, onBegin: onFocus) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title ?? item.title)
                        ModifiedIndicator(isModified: settings.isModified(item))
                    }
                    if let note {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            NumberField(
                title: title ?? item.title,
                value: value,
                range: item.range,
                step: item.step,
                text: numberText,
                unit: unitText,
                isHighlighted: isFocused,
                // フォントサイズは実際のサイズで入力するため、本文との差分に変換する。
                valueFromInput: { number in role.map { Double(typography.offset(for: $0, standardPointSize: CGFloat(number))) } ?? item.storedValue(fromDisplayNumber: number) },
                stepperValueText: item.unit == .percent ? "\(numberText)%" : nil,
                onBeginEditing: onFocus
            )
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggleFocus)
    }

    private var value: Binding<Double> {
        Binding {
            settings.value(of: item)
        } set: { newValue in
            settings.setValue(newValue, for: item)
            onFocus()
        }
    }

    private var typography: PostTypography {
        PostTypography(settings: settings)
    }

    private var role: PostTypography.Role? {
        PostTypography.Role.allCases.first { $0.setting == item }
    }

    /// 数値欄に表示する値。フォントサイズは本文との差分ではなく、実際のサイズで表示する。
    private var numberText: String {
        if let role {
            return Self.format(typography.standardPointSize(role))
        }
        let value = settings.value(of: item)
        return item.unit == .ratio ? String(format: "%.2f", value) : Self.format(item.displayNumber(for: value))
    }

    private var unitText: String? {
        item.unit.title
    }

    private var note: String? {
        item.note(for: settings.value(of: item))
    }

    private static func format(_ value: Double) -> String {
        AppearanceValue.numberText(value)
    }

    private static func format(_ value: CGFloat) -> String {
        format(Double(value))
    }
}

/// 「外観」の「投稿」のプレビューに並べる見本を、タイムライン（`TimelineViewController`）に並べて描く。何を並べるかは`AppearancePreviewSamples`にある。
/// 画像は通信しないよう、アプリのアイコンから作ったものと同梱した写真を使う。
@MainActor
@Observable
final class AppearanceSamples {
    /// 見本を並べるタイムライン。見本を組むのにも、プレビューに置いて見せるのにも使う。1つの画面に1つずつ置く。
    let timeline: TimelineViewController
    private let settings: AppSettings
    private let tuning: TuningStore
    private let now: Date
    private var samples: AppearancePreviewSamples
    private var hasAnimatedAvatar: Bool
    /// アニメーション版に切り替える前に、画像の読み込み完了を待つ時間の上限。読み込めない場合も待機で処理が止まらないようにする。
    private static let animatedAvatarLoadWait: Duration = .seconds(1)

    init(settings: AppSettings, tuning: TuningStore, now: Date) {
        self.settings = settings
        self.tuning = tuning
        self.now = now
        timeline = .appearancePreview(texts: .home, filterContext: .home, myAccountID: AppearancePreviewSamples.myAccountID, tuning: tuning, settings: settings)
        let sources = PreviewImages.sampleSources()
        hasAnimatedAvatar = sources.animatedAvatar != nil
        samples = AppearancePreviewSamples(now: now, sources: sources)
        for status in samples.spoilerStatuses {
            timeline.toggleSpoiler(of: status)
        }
    }

    /// 見本のアバターと絵文字のアニメーション版（`PreviewImages.animatedAvatarURL()`）の生成が完了したら、静止画から切り替える。
    /// 切り替える前に、切り替え後のアバターと絵文字の画像を読み込んでおく。読み込む前に切り替えると、読み込み完了までの間、アバターが灰色、絵文字が空白になるため。
    /// アバターは、引数の見本（`entries`と同じ）に表示する分だけを読み込む。表示しない見本のアバターまで読み込むと、サイズ設定によっては使わない大きな画像でアバターのキャッシュを埋めてしまうため。
    func showAnimatedAvatarWhenReady(colorScheme: ColorScheme, elements: Set<AppearanceSampleElement>? = nil, focus: AppearanceFocus? = nil) async {
        guard !hasAnimatedAvatar, let animated = await PreviewImages.animatedAvatarWhenReady(), !Task.isCancelled else { return }
        let next = AppearancePreviewSamples(now: now, sources: PreviewImages.sampleSources())
        let entries = { [settings] in Self.entries(of: next, colorScheme: colorScheme, elements: elements, focus: focus, appearance: settings.appearance) }
        let elapsed = stopwatch(on: AppDependencies.clock)
        await timeline.waitForAvatars(of: entries, within: Self.animatedAvatarLoadWait)
        await Self.loadEmoji(animated, within: Self.animatedAvatarLoadWait - elapsed())
        guard !Task.isCancelled else { return }
        hasAnimatedAvatar = true
        crossfade { samples = next }
    }

    /// 切り替え前の見本のスナップショットを重ね、切り替え後にフェードアウトさせて消す。
    /// カスタム絵文字は端末の時刻に同期したフレームから再生する（`AnimatedEmojiOverlay.frameAnimation`）ため、静止画から切り替えた瞬間に、アニメーションループの途中のフレームへアニメーションなしで切り替わるのを緩和する。
    /// 重ねる画像はコレクションビュー内に配置し、フェード中にスクロールしても行と一緒に動かす。
    private func crossfade(_ change: () -> Void) {
        let duration = tuning.value(of: TuningCatalog.appearancePreviewAnimatedAvatarFadeDuration)
        let collectionView = timeline.collectionView
        guard duration > 0, collectionView.window != nil, let cover = collectionView.snapshotView(afterScreenUpdates: false) else {
            change()
            return
        }
        cover.frame = collectionView.bounds
        cover.isUserInteractionEnabled = false
        collectionView.addSubview(cover)
        change()
        UIView.animateSpring(duration: duration, in: cover) {
            cover.alpha = 0
        } completion: {
            cover.removeFromSuperview()
        }
    }

    /// 絵文字の静止画とアニメーションを読み終えるか、`timeout`が過ぎるまで待つ。
    private static func loadEmoji(_ url: URL, within timeout: Duration) async {
        let store = AppDependencies.emojiImages
        func isLoaded() -> Bool {
            store.image(for: url) != nil && store.hasFinishedLoadingAnimation(for: url)
        }
        _ = store.animation(for: url)
        guard !isLoaded(), timeout > .zero else { return }
        let (loads, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let owner = NSObject()
        store.addListener(owner: owner) { urls in
            if urls.contains(url) { continuation.yield() }
        }
        let clock = AppDependencies.clock
        let timer = Task(.withoutRequests) {
            try? await clock.sleep(for: timeout)
            continuation.finish()
        }
        defer {
            timer.cancel()
            withExtendedLifetime(owner) {}
        }
        for await _ in loads where isLoaded() {
            return
        }
    }

    /// プレビューのタイムラインに並べる見本。
    /// - Parameters:
    ///   - elements: 基本の投稿に足す要素。nilなら、要素を1つずつ足した見本をすべて返す。
    ///   - focus: フォーカス中の項目。`elements`を渡したとき、その項目にしか要らない見本を足す。
    func entries(colorScheme: ColorScheme, elements: Set<AppearanceSampleElement>? = nil, focus: AppearanceFocus? = nil) -> [TimelineEntry] {
        Self.entries(of: samples, colorScheme: colorScheme, elements: elements, focus: focus, appearance: settings.appearance)
    }

    private static func entries(of samples: AppearancePreviewSamples, colorScheme: ColorScheme, elements: Set<AppearanceSampleElement>?, focus: AppearanceFocus?, appearance: AppearanceChoices) -> [TimelineEntry] {
        samples.statuses(isDark: colorScheme == .dark, elements: elements, focus: focus, appearance: appearance).map { .status($0) }
            + samples.accounts(isDark: colorScheme == .dark, elements: elements).map { .account($0) }
    }

    /// 見本のユーザーの一覧の行だけ。「全体」の画面で、ユーザーの一覧の行を選んだときに並べる。
    func accountEntries(colorScheme: ColorScheme) -> [TimelineEntry] {
        samples.accounts(isDark: colorScheme == .dark, elements: [.accountRow]).map { .account($0) }
    }

    /// 見本の並びに合わせた、見本のタイムラインでの見せ方。
    struct Presentation: Equatable {
        var timeline: ObjectIdentifier
        var showsActionBar: Bool
        var translatedStatusIDs: Set<Status.ID>
    }

    func presentation(colorScheme: ColorScheme, elements: Set<AppearanceSampleElement>? = nil) -> Presentation {
        Presentation(
            timeline: ObjectIdentifier(timeline),
            showsActionBar: AppearancePreviewSamples.showsActionBar(with: elements),
            translatedStatusIDs: samples.translatedStatusIDs(isDark: colorScheme == .dark, elements: elements)
        )
    }

    /// 見せ方を見本のタイムラインに渡す。変わると並んでいる行を再描画するので、SwiftUIの更新の外（`onChange`）で呼ぶ。
    /// 更新の中で再描画すると、本文の差し替えの動き（`TextReplacementTransition`）が行の中のSwiftUIの部品を並べ直させ、SwiftUIが止める。
    func present(_ presentation: Presentation) {
        timeline.showsActionBarInPreview = presentation.showsActionBar
        timeline.previewTranslatedStatusIDs = presentation.translatedStatusIDs
    }

    /// 見本の行の中身。タイムラインに並べたときと同じく、返信でつながった隣の行と線でつなぐ。テストで、見本の部品の位置を測るのに使う。
    /// - Parameter revision: 再描画のきっかけ。中身は使わない。
    func configurations(colorScheme: ColorScheme, revision _: Int, elements: Set<AppearanceSampleElement>? = nil, focus: AppearanceFocus? = nil) -> [PostContentConfiguration] {
        present(presentation(colorScheme: colorScheme, elements: elements))
        let entries = entries(colorScheme: colorScheme, elements: elements, focus: focus)
        let connections = ReplyConnection.connections(in: entries)
        return entries.compactMap { entry in
            guard case .status(let status) = entry else { return nil }
            var configuration = timeline.contentConfiguration(for: status, base: .cell())
            configuration.replyConnection = connections[entry.id] ?? ReplyConnection()
            return configuration
        }
    }
}

/// 4辺の余白の項目を、ボックスの図で決めるセクション。辺を選ぶと、`onFocus`でその辺の項目を渡し、見本でその辺の余白を示す。
struct AppearancePaddingBoxSection: View {
    let box: AppearancePaddingBox
    @Bindable var settings: AppSettings
    @Binding var selection: PaddingBoxEditor.Side
    let onFocus: (AppearanceValue) -> Void

    var body: some View {
        Section {
            PaddingBoxEditor(
                contentTitle: box.contentTitle,
                range: box.top.range,
                step: box.top.step,
                value: { settings.value(of: item($0)) },
                set: { settings.setValue($1, for: item($0)) },
                selection: $selection,
                onFocus: { onFocus(item($0)) },
                isModified: { settings.isModified(item($0)) },
                onReset: { settings.reset([item($0)]) },
                parentName: settings.parentPresetName
            )
        }
    }

    private func item(_ side: PaddingBoxEditor.Side) -> AppearanceValue {
        switch side {
        case .top: box.top
        case .leading: box.leading
        case .bottom: box.bottom
        case .trailing: box.trailing
        }
    }
}
