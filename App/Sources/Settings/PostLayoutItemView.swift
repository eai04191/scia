import SciaCore
import SwiftUI

/// レイアウトの木の1つの子の指定の画面。上に見本を置き、箱なら向き、揃え方、中のすき間を、ルートのほかの子なら長さ、余白、優先度を選ぶ。決まりはdocs/post-layout.mdの「編集画面」にある。
struct PostLayoutItemView: View {
    let id: PostLayoutTree.ID
    let tree: PostLayoutTree
    /// 編集画面で木を変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    @Bindable var settings: AppSettings
    /// 見本に出す分類。編集画面で選んだもののまま出す。
    let sampleGroup: AppearanceGroup.ID?
    let onChange: (PostLayoutTree) -> Void
    /// 見本のタイムラインは1つの画面にしか置けないので、編集画面とは別に持つ。
    @State private var samples: AppearanceSamples
    @Environment(\.colorScheme) private var colorScheme
    @State private var confirmsTidy = false

    init(id: PostLayoutTree.ID, tree: PostLayoutTree, revision: Int, settings: AppSettings, sampleGroup: AppearanceGroup.ID?, tuning: TuningStore = AppDependencies.tuning, now: () -> Date = AppDependencies.now, onChange: @escaping (PostLayoutTree) -> Void) {
        self.id = id
        self.tree = tree
        self.revision = revision
        self.settings = settings
        self.sampleGroup = sampleGroup
        self.onChange = onChange
        _samples = State(initialValue: AppearanceSamples(settings: settings, tuning: tuning, now: now()))
    }

    /// ステッパーで選べる範囲。ファイルではもっと広く書けるが、行の幅とすき間に収まる長さと、ほかの子と比べるのに足りる優先度にする。余白はすき間と同じ範囲にする。
    private static let lengthRange: ClosedRange<Double> = 0...400
    private static let spacingRange: ClosedRange<Double> = 0...100
    private static let priorityRange = -10...10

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
                if let item = tree.item(id) {
                    Form {
                        if let box = item.box {
                            boxSection(box)
                        }
                        if id != tree.root.id {
                            childSection(item)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .presetEditingSubtitle(settings)
    }

    private var title: String {
        switch id {
        case .part(let part): PostLayoutEditorTexts.title(of: part)
        case .box: PostLayoutEditorTexts.title(of: tree.item(id)?.box?.kind ?? .vertical)
        case .spacer: PostLayoutEditorTexts.spacer
        }
    }

    // MARK: 箱

    @ViewBuilder
    private func boxSection(_ box: PostLayoutTree.Box) -> some View {
        // 横並びとグリッドは縦の位置を、縦並びは横の位置を揃えるので、揃え方の名前は向きで決める。
        let alignmentAxis: PostLayout.Axis = box.kind == .vertical ? .vertical : .horizontal
        Section {
            Picker(PostLayoutEditorTexts.axis, selection: kindBinding(box)) {
                ForEach([PostLayout.BoxKind.horizontal, .vertical, .grid], id: \.self) { kind in
                    Text(PostLayoutEditorTexts.title(of: kind)).tag(kind)
                }
            }
            Picker(PostLayoutEditorTexts.alignment, selection: boxBinding(box, \.alignment)) {
                ForEach(alignmentAxis == .horizontal ? [.start, .center, .end, .firstBaseline] : [PostLayout.Alignment.start, .center, .end], id: \.self) { alignment in
                    Text(PostLayoutEditorTexts.title(of: alignment, in: alignmentAxis)).tag(alignment)
                }
            }
            if box.grid == nil {
                Picker(PostLayoutEditorTexts.justification, selection: boxBinding(box, \.justification)) {
                    ForEach([PostLayout.Justification.start, .center, .end], id: \.self) { justification in
                        Text(PostLayoutEditorTexts.title(of: justification, in: box.axis)).tag(justification)
                    }
                }
            }
        }
        if let grid = box.grid {
            Section(PostLayoutEditorTexts.columns) {
                ForEach(grid.columns.indices, id: \.self) { column in
                    columnRow(box, grid: grid, column: column)
                }
                .onDelete { offsets in
                    var changed = box
                    changed.grid?.columns.remove(atOffsets: offsets)
                    tree.setting(changed, of: id).map(onChange)
                }
                Button(PostLayoutEditorTexts.addColumn) {
                    var changed = box
                    changed.grid?.columns.append(.fit)
                    tree.setting(changed, of: id).map(onChange)
                }
                .disabled(grid.columns.count >= PostLayoutFile.maximumColumns)
            }
        }
        Section {
            spacingPicker(box.grid == nil ? PostLayoutEditorTexts.gap : PostLayoutEditorTexts.columnGap, value: box.gap) { gap in
                var changed = box
                changed.gap = gap
                tree.setting(changed, of: id).map(onChange)
            }
            if let grid = box.grid {
                spacingPicker(PostLayoutEditorTexts.rowGap, value: grid.rowGap) { gap in
                    var changed = box
                    changed.grid?.rowGap = gap
                    tree.setting(changed, of: id).map(onChange)
                }
            }
            Picker(PostLayoutEditorTexts.overflow, selection: overflowKindBinding(box)) {
                Text(PostLayoutEditorTexts.overflowClip).tag(OverflowKind.clip)
                Text(PostLayoutEditorTexts.overflowFade).tag(OverflowKind.fade)
                Text(PostLayoutEditorTexts.overflowVisible).tag(OverflowKind.visible)
            }
            if case .fade(let width) = box.overflow {
                Stepper(value: Binding { width } set: { value in
                    var changed = box
                    changed.overflow = .fade(value)
                    tree.setting(changed, of: id).map(onChange)
                }, in: Self.spacingRange) {
                    LabeledContent(PostLayoutEditorTexts.fadeWidth, value: PostLayoutEditorTexts.points(width))
                }
            }
            // 確認のポップオーバーを行の真ん中から出すため、ボタンを行の幅に広げる。
            Button {
                confirmsTidy = true
            } label: {
                Text(PostLayoutEditorTexts.tidyInnerSpacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .confirmationDialog(PostLayoutEditorTexts.tidyConfirmation, isPresented: $confirmsTidy, titleVisibility: .visible) {
                Button(PostLayoutEditorTexts.tidy) {
                    tree.tidyingSpacing(in: id).map(onChange)
                }
            }
        }
    }

    /// グリッドの1つの列の幅の決め方。
    @ViewBuilder
    private func columnRow(_ box: PostLayoutTree.Box, grid: PostLayoutTree.Box.Grid, column: Int) -> some View {
        let length = grid.columns[column]
        let set = { (length: PostLayout.Length) in setColumn(box, column: column, to: length) }
        Picker(PostLayoutEditorTexts.columnTitle(column), selection: Binding {
            switch length {
            case .fit: LengthKind.fit
            case .fill: LengthKind.fill
            case .fixed: LengthKind.fixed
            }
        } set: { kind in
            switch kind {
            case .fit: set(.fit)
            case .fill: set(.fill)
            // 決まった幅は、アイコンの大きさから始める。
            case .fixed: set(.fixed(Double(settings.value(of: AppearanceCatalog.avatarSize))))
            }
        }) {
            Text(PostLayoutEditorTexts.lengthFit).tag(LengthKind.fit)
            Text(PostLayoutEditorTexts.lengthFill).tag(LengthKind.fill)
            Text(PostLayoutEditorTexts.fixedLength(in: .horizontal)).tag(LengthKind.fixed)
        }
        if case .fixed(let value) = length {
            Stepper(value: Binding { value } set: { set(.fixed($0)) }, in: Self.lengthRange) {
                LabeledContent(PostLayoutEditorTexts.fixedLength(in: .horizontal), value: PostLayoutEditorTexts.points(value))
            }
        }
    }

    private func setColumn(_ box: PostLayoutTree.Box, column: Int, to length: PostLayout.Length) {
        var changed = box
        changed.grid?.columns[column] = length
        tree.setting(changed, of: id).map(onChange)
    }

    /// 箱の種類を変える。グリッドにするときは、横並びなら子の数だけ中身に合わせる列を、縦並びなら余りを使う列1つを作り、並び方を変えない。
    private func kindBinding(_ box: PostLayoutTree.Box) -> Binding<PostLayout.BoxKind> {
        Binding { box.kind } set: { kind in
            guard kind != box.kind else { return }
            var changed = box
            switch kind {
            case .horizontal, .vertical:
                changed.axis = kind == .horizontal ? .horizontal : .vertical
                changed.grid = nil
            case .grid:
                let count = max(tree.item(id)?.children.count ?? 1, 1)
                changed.grid = box.axis == .horizontal
                    ? PostLayoutTree.Box.Grid(columns: Array(repeating: .fit, count: min(count, PostLayoutFile.maximumColumns)), rowGap: .level(.s2))
                    : PostLayoutTree.Box.Grid(columns: [.fill], rowGap: box.gap)
                if box.axis == .vertical { changed.gap = .level(.s2) }
            }
            tree.setting(changed, of: id).map(onChange)
        }
    }

    /// すき間（なし、段、決まった長さ）を選ぶ。
    @ViewBuilder
    private func spacingPicker(_ title: String, value: PostLayout.Spacing, set: @escaping (PostLayout.Spacing) -> Void) -> some View {
        Picker(title, selection: Binding {
            switch value {
            case .none: SpacingKind.none
            case .level(let level): SpacingKind.level(level)
            case .length: SpacingKind.length
            }
        } set: { kind in
            switch kind {
            case .none: set(.none)
            case .level(let level): set(.level(level))
            case .length: set(.length(Double(settings.layoutSpacing(.s2))))
            }
        }) {
            Text(PostLayoutEditorTexts.spacingNone).tag(SpacingKind.none)
            ForEach(SpacingScale.Level.allCases, id: \.self) { level in
                Text(PostLayoutEditorTexts.spacingLevel(level)).tag(SpacingKind.level(level))
            }
            Text(PostLayoutEditorTexts.fixedSpacing).tag(SpacingKind.length)
        }
        if case .length(let length) = value {
            Stepper(value: Binding { length } set: { set(.length($0)) }, in: Self.spacingRange) {
                LabeledContent(PostLayoutEditorTexts.spacingLength, value: PostLayoutEditorTexts.points(length))
            }
        }
    }

    private func boxBinding<Value>(_ box: PostLayoutTree.Box, _ keyPath: WritableKeyPath<PostLayoutTree.Box, Value>) -> Binding<Value> {
        Binding {
            box[keyPath: keyPath]
        } set: { value in
            var changed = box
            changed[keyPath: keyPath] = value
            tree.setting(changed, of: id).map(onChange)
        }
    }

    /// はみ出しの扱い。ぼかす幅は、選び直しても既定の幅から始める。
    private enum OverflowKind: Hashable {
        case clip, fade, visible
    }

    private func overflowKindBinding(_ box: PostLayoutTree.Box) -> Binding<OverflowKind> {
        Binding {
            switch box.overflow {
            case .clip: .clip
            case .fade: .fade
            case .visible: .visible
            }
        } set: { kind in
            var changed = box
            changed.overflow = switch kind {
            case .clip: .clip
            case .fade: .fade(PostLayout.Overflow.defaultFadeWidth)
            case .visible: .visible
            }
            tree.setting(changed, of: id).map(onChange)
        }
    }

    // MARK: 子

    /// 長さの決め方。決まった長さの値は、選び直しても前の値から始められるよう、選択肢と分けて持つ。
    private enum LengthKind: Hashable {
        case fit, fill, fixed
    }

    private enum SpacingKind: Hashable {
        case none
        case level(SpacingScale.Level)
        case length
    }

    @ViewBuilder
    private func childSection(_ item: PostLayoutTree.Item) -> some View {
        let parent = tree.location(of: id).flatMap { tree.item($0.parent)?.box }
        if parent?.grid != nil {
            gridChildSection(item)
        } else {
            stackChildSection(item, parentAxis: parent?.axis ?? .vertical)
        }
    }

    /// グリッドの子では、余白と、またぐ行と列の数を選ぶ。長さはグリッドの列で、揃えはグリッドの行で決まる。
    @ViewBuilder
    private func gridChildSection(_ item: PostLayoutTree.Item) -> some View {
        paddingSection(item)
        Section {
            Stepper(value: Binding { item.rowSpan } set: { tree.setting(rowSpan: $0, columnSpan: item.columnSpan, of: id).map(onChange) }, in: 1...PostLayoutFile.maximumColumns) {
                LabeledContent(PostLayoutEditorTexts.rowSpan, value: "\(item.rowSpan)")
            }
            Stepper(value: Binding { item.columnSpan } set: { tree.setting(rowSpan: item.rowSpan, columnSpan: $0, of: id).map(onChange) }, in: 1...PostLayoutFile.maximumColumns) {
                LabeledContent(PostLayoutEditorTexts.columnSpan, value: "\(item.columnSpan)")
            }
        }
    }

    @ViewBuilder
    private func paddingSection(_ item: PostLayoutTree.Item) -> some View {
        Section(PostLayoutEditorTexts.padding) {
            ForEach(Self.paddingSides, id: \.title) { side in
                let value = item.padding[keyPath: side.keyPath]
                Stepper(value: childBinding(item, value: value) { $0.padding[keyPath: side.keyPath] = $1 }, in: Self.spacingRange) {
                    LabeledContent(side.title, value: PostLayoutEditorTexts.points(value))
                }
            }
        }
    }

    @ViewBuilder
    private func stackChildSection(_ item: PostLayoutTree.Item, parentAxis axis: PostLayout.Axis) -> some View {
        Section {
            Picker(PostLayoutEditorTexts.length(in: axis), selection: lengthKindBinding(item)) {
                Text(PostLayoutEditorTexts.lengthFit).tag(LengthKind.fit)
                Text(PostLayoutEditorTexts.lengthFill).tag(LengthKind.fill)
                Text(PostLayoutEditorTexts.fixedLength(in: axis)).tag(LengthKind.fixed)
            }
            if case .fixed(let value) = item.length {
                Stepper(value: childBinding(item, value: value) { $0.length = .fixed($1) }, in: Self.lengthRange) {
                    LabeledContent(PostLayoutEditorTexts.fixedLength(in: axis), value: PostLayoutEditorTexts.points(value))
                }
            }
        }
        paddingSection(item)
        Section {
            Stepper(value: childBinding(item, value: Double(item.priority)) { $0.priority = Int($1) }, in: Double(Self.priorityRange.lowerBound)...Double(Self.priorityRange.upperBound)) {
                LabeledContent(PostLayoutEditorTexts.priority, value: "\(item.priority)")
            }
            if !item.isSpacer {
                Toggle(PostLayoutEditorTexts.excludedFromAlignment, isOn: Binding {
                    item.excludedFromAlignment
                } set: { excluded in
                    var changed = item
                    changed.excludedFromAlignment = excluded
                    set(changed)
                })
            }
        }
    }

    private func lengthKindBinding(_ item: PostLayoutTree.Item) -> Binding<LengthKind> {
        Binding {
            switch item.length {
            case .fit: .fit
            case .fill: .fill
            case .fixed: .fixed
            }
        } set: { kind in
            var changed = item
            // 決まった長さは、アイコンの大きさから始める。
            changed.length = switch kind {
            case .fit: .fit
            case .fill: .fill
            case .fixed: .fixed(Double(settings.value(of: AppearanceCatalog.avatarSize)))
            }
            set(changed)
        }
    }

    private static let paddingSides: [(title: String, keyPath: WritableKeyPath<PostLayout.Padding, Double>)] = [
        (PostLayoutEditorTexts.paddingTop, \.top),
        (PostLayoutEditorTexts.paddingLeading, \.leading),
        (PostLayoutEditorTexts.paddingBottom, \.bottom),
        (PostLayoutEditorTexts.paddingTrailing, \.trailing),
    ]

    private func childBinding(_ item: PostLayoutTree.Item, value: Double, _ apply: @escaping (inout PostLayoutTree.Item, Double) -> Void) -> Binding<Double> {
        Binding { value } set: { value in
            var changed = item
            apply(&changed, value)
            set(changed)
        }
    }

    private func set(_ item: PostLayoutTree.Item) {
        tree.setting(length: item.length, padding: item.padding, priority: item.priority, excludedFromAlignment: item.excludedFromAlignment, of: id).map(onChange)
    }
}
