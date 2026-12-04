import SciaCore
import SwiftUI

/// 投稿のレイアウトのツリーの1つの子のアイテムの画面。コンテナなら種類、揃え方、中の間隔を、ルートのほかの子なら長さ、余白、優先度などの指定を選ぶ。決まりはdocs/post-layout.mdの「編集画面」にある。
/// 部品の画面では、外観の項目の下に指定を並べる。置いていない部品では、外観の項目だけを並べる（docs/appearance.mdの「アイテムの画面」）。
struct PostLayoutItemView: View {
    let id: PostLayoutTree.ID
    let tree: PostLayoutTree
    let origin: LayoutItemOrigin
    /// 編集画面でツリーを変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    @Bindable var settings: AppSettings
    let onChange: (PostLayoutTree) -> Void
    /// 余白のボックスの図で選んでいる辺。
    @State private var paddingSide = PaddingBoxEditor.Side.top
    /// コンテナの揃え方と間隔のうち、見本に表示しているハイライト。nilなら、余白のハイライトを表示する。
    @State private var layoutMark: AppearanceLayoutMark?

    var body: some View {
        AppearancePageEditorView(title: PostLayoutEditing.title(of: id, in: tree), page: page, revision: revision, guideFocus: AppearanceGuideFocus(id: id, in: tree), layoutBand: layoutBand, origin: origin, hasPlacement: tree.item(id) != nil, settings: settings) {
            LayoutItemSections<PostLayoutEditing>(id: id, tree: tree, settings: settings, onChange: onChange, paddingSide: $paddingSide, layoutMark: $layoutMark)
        }
    }

    private var page: AppearancePage? {
        if case .part(let part) = id { .part(part) } else { nil }
    }

    private var layoutBand: AppearanceLayoutBand? {
        if let layoutMark { return .mark(layoutMark) }
        guard let item = tree.item(id) else { return nil }
        return .padding(AppearancePaddingBand(side: paddingSide, padding: item.padding))
    }
}

extension LayoutEditorKind {
    /// ツリーの子の画面の名前。
    static func title(of id: PartLayoutTree<Part>.ID, in tree: PartLayoutTree<Part>) -> String {
        switch id {
        case .part(let part), .text(let part): title(of: part)
        case .box: PostLayoutEditorTexts.title(of: tree.item(id)?.box?.kind ?? .vertical)
        case .spacer: PostLayoutEditorTexts.spacer
        case .unavailable: SettingsTexts.unavailableItem
        }
    }
}

/// レイアウトのツリーの1つの子の、指定のセクション。投稿と通知のレイアウトの編集画面で、指定の画面に載せる。
struct LayoutItemSections<Kind: LayoutEditorKind>: View {
    typealias PostLayoutTree = PartLayoutTree<Kind.Part>
    let id: PostLayoutTree.ID
    let tree: PostLayoutTree
    @Bindable var settings: AppSettings
    let onChange: (PostLayoutTree) -> Void
    @Binding var paddingSide: PaddingBoxEditor.Side
    @Binding var layoutMark: AppearanceLayoutMark?

    /// ステッパーとドラッグで選べる範囲。行の幅と間隔に収まる長さと、ほかの子と比べるのに足りる優先度にする。余白は間隔と同じ範囲にする。
    /// 数値入力を使えば、範囲外の値も入力できる（`lengthInputRange`、`countInputRange`）。保存した値は範囲チェックせずに読み込み、描画時に範囲内に収めるため（docs/settings-storage.md）。
    private static var lengthRange: ClosedRange<Double> { 0...400 }
    private static var spacingRange: ClosedRange<Double> { 0...100 }
    private static var priorityRange: ClosedRange<Int> { -10...10 }
    private static var spanRange: ClosedRange<Int> { 1...PostLayoutFile.maximumColumns }
    private static var lineRange: ClosedRange<Int> { 0...200 }
    private static var characterRange: ClosedRange<Int> { 0...1000 }
    private static var lengthInputRange: ClosedRange<Double> { 0...Double.greatestFiniteMagnitude }

    /// 入力可能な数値の範囲。下限は`range`の下限と同じにし、上限は保存形式（Protocol Buffersのint32）で表現できる最大値にする。
    private static func countInputRange(_ range: ClosedRange<Int>) -> ClosedRange<Double> {
        Double(range.lowerBound)...Double(Int32.max)
    }

    var body: some View {
        if let item = tree.item(id) {
            if let box = item.box {
                boxSection(box)
                    .background(LayoutBandReset(trigger: Self.bandResetTrigger(item)))
            }
            if id != tree.root.id {
                childSection(item)
            }
        }
    }

    /// 揃え方、間隔、余白以外の値。変化したら、見本での揃え方と間隔のハイライト表示を解除する（ほかの項目を操作したため）。
    private static func bandResetTrigger(_ item: PostLayoutTree.Item) -> PostLayoutTree.Item {
        var item = item
        item.box?.alignment = .start
        item.box?.gap = .none
        item.box?.grid?.rowGap = .none
        item.padding = .zero
        return item
    }

    private var title: String {
        Kind.title(of: id, in: tree)
    }

    // MARK: 親のプリセットに従わせる（docs/appearance.mdの「既定値から変えた項目」）

    /// 親のプリセットのレイアウトの同じ子。親のレイアウトにない子ではnilで、点も戻す操作も出さない。
    private var inheritedRef: LayoutNodeRef<Kind.Part>? {
        guard let ref = tree.item(id)?.ref, settings.layoutValueModifications(Kind.Part.self).canFollowParent(ref) else { return nil }
        return ref
    }

    /// `fields`のすべてを、親のレイアウトの同じ子が持つときの、その子。戻す先のない値の行には、点も戻す操作も出さない。
    private func inheritedRef(for fields: [LayoutValueField]) -> LayoutNodeRef<Kind.Part>? {
        let modifications = settings.layoutValueModifications(Kind.Part.self)
        guard let ref = inheritedRef, fields.allSatisfy({ modifications.canFollowParent(LayoutValueRef(node: ref, field: $0)) }) else { return nil }
        return ref
    }

    private func isModified(_ fields: LayoutValueField...) -> Bool {
        isModified(fields)
    }

    private func isModified(_ fields: [LayoutValueField]) -> Bool {
        guard let ref = inheritedRef else { return false }
        let modifications = settings.layoutValueModifications(Kind.Part.self)
        return fields.contains { modifications.isModified(LayoutValueRef(node: ref, field: $0)) }
    }

    /// 長押しのメニューで、`fields`を親のプリセットの値に従わせる行。
    private func followable(_ fields: LayoutValueField...) -> LayoutValueFollowMenu<Kind.Part> {
        LayoutValueFollowMenu(ref: inheritedRef(for: fields), fields: fields, parentName: settings.parentPresetName, isModified: isModified(fields), settings: settings)
    }

    // MARK: このバージョンが読めない値（docs/settings-storage.md）

    /// この子の値のうち、このバージョンが読めない値。読めない値は、親の値か既定の値で読んでいる。
    private var unavailableFields: Set<LayoutValueField> {
        guard let ref = tree.item(id)?.ref else { return [] }
        return Set(settings.layoutUnavailableValues(Kind.Part.self).filter { $0.node == ref }.map(\.field))
    }

    /// 選択肢の値。読めない値なら、どの選択肢も選ばれていない状態（nil）にし、「このバージョンでは使えない値」を選ばれた状態で出す。
    /// 選び直したら、選んだ値を書く。親と同じ値を選んでも、読めない値に替えて書くため（`replaceUnavailableLayoutValues`）。
    private func choice<Value>(_ binding: Binding<Value>, _ field: LayoutValueField) -> Binding<Value?> {
        let isUnavailable = unavailableFields.contains(field)
        return Binding {
            isUnavailable ? nil : binding.wrappedValue
        } set: { value in
            guard let value else { return }
            binding.wrappedValue = value
            if isUnavailable, let ref = tree.item(id)?.ref {
                settings.replaceUnavailableLayoutValues([LayoutValueRef(node: ref, field: field)])
            }
        }
    }

    /// 読めない値のときに、選択肢の先頭に出す「このバージョンでは使えない値」。
    @ViewBuilder
    private func unavailableOption<Value: Hashable>(_ field: LayoutValueField, _: Value.Type) -> some View {
        if unavailableFields.contains(field) {
            Text(SettingsTexts.unavailableValue).tag(Value?.none)
        }
    }

    private func unavailableOptions<Value>(_ field: LayoutValueField, _: Value.Type) -> [(Value?, String)] {
        unavailableFields.contains(field) ? [(nil, SettingsTexts.unavailableValue)] : []
    }

    // MARK: コンテナ

    @ViewBuilder
    private func boxSection(_ box: PostLayoutTree.Box) -> some View {
        let alignmentAxis: PostLayout.Axis = box.kind == .vertical ? .vertical : .horizontal
        Section {
            Picker(selection: choice(kindBinding(box), .kind)) {
                unavailableOption(.kind, PostLayout.BoxKind.self)
                ForEach([PostLayout.BoxKind.horizontal, .vertical, .grid], id: \.self) { kind in
                    Text(PostLayoutEditorTexts.title(of: kind)).tag(PostLayout.BoxKind?.some(kind))
                }
            } label: {
                ModifiedLabel(title: PostLayoutEditorTexts.axis, isModified: isModified(.kind))
            }
            .modifier(followable(.kind))
            LayoutMarkChoiceRow(
                title: PostLayoutEditorTexts.alignment(in: alignmentAxis),
                selection: choice(boxBinding(box, \.alignment), .alignment),
                options: unavailableOptions(.alignment, PostLayout.Alignment.self)
                    + (alignmentAxis == .horizontal ? [.start, .textTop, .center, .end, .textBottom, .firstBaseline] : [PostLayout.Alignment.start, .center, .end]).map { (PostLayout.Alignment?.some($0), PostLayoutEditorTexts.title(of: $0, in: alignmentAxis)) },
                mark: .alignment,
                shownMark: $layoutMark,
                isModified: isModified(.alignment)
            )
            .modifier(followable(.alignment))
            if box.grid == nil {
                Picker(selection: choice(boxBinding(box, \.justification), .justification)) {
                    unavailableOption(.justification, PostLayout.Justification.self)
                    ForEach([PostLayout.Justification.start, .center, .end], id: \.self) { justification in
                        Text(PostLayoutEditorTexts.title(of: justification, in: box.axis)).tag(PostLayout.Justification?.some(justification))
                    }
                } label: {
                    ModifiedLabel(title: PostLayoutEditorTexts.justification(in: box.axis), isModified: isModified(.justification))
                }
                .modifier(followable(.justification))
            }
        }
        if let grid = box.grid {
            Section(PostLayoutEditorTexts.columns) {
                ForEach(grid.columns.indices, id: \.self) { column in
                    columnRow(box, grid: grid, column: column)
                        .modifier(followable(.columns))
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
            spacingPicker(box.grid == nil ? PostLayoutEditorTexts.gap : PostLayoutEditorTexts.columnGap, value: box.gap, mark: .gap(.main), field: .gap) { gap in
                var changed = box
                changed.gap = gap
                tree.setting(changed, of: id).map(onChange)
            }
            if let grid = box.grid {
                spacingPicker(PostLayoutEditorTexts.rowGap, value: grid.rowGap, mark: .gap(.row), field: .rowGap) { gap in
                    var changed = box
                    changed.grid?.rowGap = gap
                    tree.setting(changed, of: id).map(onChange)
                }
            }
            Picker(selection: choice(overflowKindBinding(box), .overflow)) {
                unavailableOption(.overflow, OverflowKind.self)
                Text(PostLayoutEditorTexts.overflowClip).tag(OverflowKind?.some(.clip))
                Text(PostLayoutEditorTexts.overflowFade).tag(OverflowKind?.some(.fade))
                Text(PostLayoutEditorTexts.overflowVisible).tag(OverflowKind?.some(.visible))
            } label: {
                ModifiedLabel(title: PostLayoutEditorTexts.overflow, isModified: isModified(.overflow))
            }
            .modifier(followable(.overflow))
            if case .fade(let width) = box.overflow {
                numberRow(PostLayoutEditorTexts.fadeWidth, value: width, range: Self.spacingRange, field: .overflow) { value in
                    var changed = box
                    changed.overflow = .fade(value)
                    tree.setting(changed, of: id).map(onChange)
                }
            }
        }
    }

    /// グリッドの1つの列の幅の決め方。
    @ViewBuilder
    private func columnRow(_ box: PostLayoutTree.Box, grid: PostLayoutTree.Box.Grid, column: Int) -> some View {
        let length = grid.columns[column]
        let set = { (length: PostLayout.Length) in setColumn(box, column: column, to: length) }
        Picker(selection: choice(Binding {
            switch length {
            case .fit: LengthKind.fit
            case .fill: LengthKind.fill
            case .fixed: LengthKind.fixed
            }
        } set: { kind in
            switch kind {
            case .fit: set(.fit)
            case .fill: set(.fill)
            // 固定値は、アバターの大きさから始める。
            case .fixed: set(.fixed(Double(settings.value(of: AppearanceCatalog.avatarSize))))
            }
        }, .columns)) {
            unavailableOption(.columns, LengthKind.self)
            Text(PostLayoutEditorTexts.lengthFit).tag(LengthKind?.some(.fit))
            Text(PostLayoutEditorTexts.lengthFill).tag(LengthKind?.some(.fill))
            Text(PostLayoutEditorTexts.fixedLength).tag(LengthKind?.some(.fixed))
        } label: {
            ModifiedLabel(title: PostLayoutEditorTexts.columnTitle(column), isModified: isModified(.columns))
        }
        if case .fixed(let value) = length {
            numberRow(PostLayoutEditorTexts.fixedLength, value: value, range: Self.lengthRange, field: .columns) { set(.fixed($0)) }
        }
    }

    private func setColumn(_ box: PostLayoutTree.Box, column: Int, to length: PostLayout.Length) {
        var changed = box
        changed.grid?.columns[column] = length
        tree.setting(changed, of: id).map(onChange)
    }

    /// コンテナの種類を変える。グリッドにするときは、横並びなら子の数だけ中身に合わせる列を、縦並びなら余りを使う列1つを作り、並び方を変えない。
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

    /// 間隔（なし、段階、固定値）を選ぶ。メニューを開くか名前を選択したときに、見本でその間隔（`mark`）をハイライト表示する。
    @ViewBuilder
    private func spacingPicker(_ title: String, value: PostLayout.Spacing, mark: AppearanceLayoutMark, field: LayoutValueField, set: @escaping (PostLayout.Spacing) -> Void) -> some View {
        let selection = Binding {
            switch value {
            case .none: SpacingKind.none
            case .level(let level): SpacingKind.level(level)
            case .length: SpacingKind.length
            }
        } set: { (kind: SpacingKind) in
            switch kind {
            case .none: set(.none)
            case .level(let level): set(.level(level))
            case .length: set(.length(Double(settings.layoutSpacing(.s2))))
            }
        }
        let options: [(SpacingKind?, String)] = unavailableOptions(field, SpacingKind.self)
            + [(SpacingKind.none, PostLayoutEditorTexts.spacingNone)]
            + SpacingScale.Level.allCases.map { (SpacingKind.level($0), PostLayoutEditorTexts.spacingLevel($0)) }
            + [(SpacingKind.length, PostLayoutEditorTexts.fixedSpacing)]
        LayoutMarkChoiceRow(title: title, selection: choice(selection, field), options: options, mark: mark, shownMark: $layoutMark, isModified: isModified(field))
            .modifier(followable(field))
        if case .length(let length) = value {
            numberRow(PostLayoutEditorTexts.spacingLength, value: length, range: Self.spacingRange, field: field) { set(.length($0)) }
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

    /// 長さの決め方。固定値の値は、選び直しても前の値から始められるよう、選択肢と分けて持つ。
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
        let parentItem = tree.location(of: id).flatMap { tree.item($0.parent) }
        let parent = parentItem?.box
        // インラインの子は、表示だけを持つ（docs/text-container.mdの「インラインの子」）。
        if parentItem?.isTextContainer == true {
            visibilitySection(item, isInline: true)
            // 最大文字数は、インラインの子にも効く（docs/text-container.mdの「インラインの子」）。
            if item.isTextContainer {
                Section {
                    characterLimitRows(item) { tree.setting(lineLimit: $0, inlineGap: item.inlineGap, of: id).map(onChange) }
                }
            }
        } else if parent?.grid != nil {
            gridChildSection(item)
        } else {
            stackChildSection(item, parentAxis: parent?.axis ?? .vertical)
        }
        if !item.isSpacer, parentItem?.isTextContainer != true {
            visibilitySection(item, isInline: false)
            if item.isTextContainer {
                textContainerSection(item)
            }
        }
    }

    /// 文字のコンテナの、切る行数と末尾の扱い、インラインの間隔（docs/text-container.mdの「編集画面」）。
    @ViewBuilder
    private func textContainerSection(_ item: PostLayoutTree.Item) -> some View {
        let limit = item.lineLimit
        let set = { (limit: PostLayout.LineLimit, gap: PostLayout.Spacing) in tree.setting(lineLimit: limit, inlineGap: gap, of: id).map(onChange) }
        Section {
            countRow(PostLayoutEditorTexts.truncationThreshold, value: limit.threshold, range: Self.lineRange, field: .lineThreshold) { threshold in
                var changed = limit
                changed.threshold = threshold
                // 切り始めたときの行数は、切り始める行数から始める。
                if limit.threshold == 0 { changed.truncatedLines = threshold }
                set(changed, item.inlineGap)
            }
            if limit.truncates {
                countRow(PostLayoutEditorTexts.truncatedLines, value: limit.truncatedLines, range: 1...Self.lineRange.upperBound, field: .truncatedLines) { lines in
                    var changed = limit
                    changed.truncatedLines = lines
                    set(changed, item.inlineGap)
                }
                Picker(selection: choice(Binding { limit.ending } set: { ending in
                    var changed = limit
                    changed.ending = ending
                    set(changed, item.inlineGap)
                }, .truncationEnding)) {
                    unavailableOption(.truncationEnding, LayoutTextEnding.self)
                    ForEach(LayoutTextEnding.allCases, id: \.self) { ending in
                        Text(PostLayoutEditorTexts.title(of: ending)).tag(LayoutTextEnding?.some(ending))
                    }
                } label: {
                    ModifiedLabel(title: PostLayoutEditorTexts.truncationEnding, isModified: isModified(.truncationEnding))
                }
                .modifier(followable(.truncationEnding))
            }
            characterLimitRows(item) { set($0, item.inlineGap) }
            spacingPicker(PostLayoutEditorTexts.inlineGap, value: item.inlineGap, mark: .inlineGap, field: .inlineGap) { gap in
                set(limit, gap)
            }
        }
    }

    /// 文字のコンテナの、最大文字数と切ったときの末尾、ぼかす幅（docs/text-container.mdの「文字のコンテナ」）。ぼかす幅は、行数か最大文字数で「ぼかす」を選んだときだけ並べる。
    @ViewBuilder
    private func characterLimitRows(_ item: PostLayoutTree.Item, set: @escaping (PostLayout.LineLimit) -> Void) -> some View {
        let limit = item.lineLimit
        countRow(PostLayoutEditorTexts.maximumCharacters, value: limit.maximumCharacters, range: Self.characterRange, field: .maximumCharacters) { count in
            var changed = limit
            changed.maximumCharacters = count
            set(changed)
        }
        if limit.limitsCharacters {
            Picker(selection: choice(Binding { limit.characterEnding } set: { ending in
                var changed = limit
                changed.characterEnding = ending
                set(changed)
            }, .characterEnding)) {
                unavailableOption(.characterEnding, LayoutTextEnding.self)
                ForEach(LayoutLineLimit.characterEndings, id: \.self) { ending in
                    Text(PostLayoutEditorTexts.title(of: ending)).tag(LayoutTextEnding?.some(ending))
                }
            } label: {
                ModifiedLabel(title: PostLayoutEditorTexts.characterEnding, isModified: isModified(.characterEnding))
            }
            .modifier(followable(.characterEnding))
        }
        if limit.usesFade {
            numberRow(PostLayoutEditorTexts.fadeWidth, value: limit.fadeWidth, range: Self.spacingRange, field: .lineFadeWidth) { width in
                var changed = limit
                changed.fadeWidth = width
                set(changed)
            }
        }
    }

    /// 子の「表示」と「表示する条件」と、本文と注意書きの文字を折り返さないか。
    @ViewBuilder
    private func visibilitySection(_ item: PostLayoutTree.Item, isInline: Bool) -> some View {
        Section {
            Toggle(isOn: Binding {
                !item.isHidden
            } set: { isOn in
                tree.setting(isHidden: !isOn, of: id).map(onChange)
            }) {
                ModifiedLabel(title: PostLayoutEditorTexts.visibility, isModified: isModified(.isHidden))
            }
            .modifier(followable(.isHidden))
            Picker(selection: choice(Binding {
                item.visibility
            } set: { visibility in
                tree.setting(visibility: visibility, isSingleLine: item.isSingleLine, of: id).map(onChange)
            }, .visibility)) {
                unavailableOption(.visibility, PostLayout.Visibility.self)
                ForEach(Kind.visibilities, id: \.self) { visibility in
                    Text(PostLayoutEditorTexts.title(of: visibility)).tag(PostLayout.Visibility?.some(visibility))
                }
            } label: {
                ModifiedLabel(title: PostLayoutEditorTexts.visibilityCondition, isModified: isModified(.visibility))
            }
            .modifier(followable(.visibility))
            if item.isTextContainer, !isInline {
                Toggle(isOn: Binding {
                    item.isSingleLine
                } set: { isSingleLine in
                    tree.setting(visibility: item.visibility, isSingleLine: isSingleLine, of: id).map(onChange)
                }) {
                    ModifiedLabel(title: PostLayoutEditorTexts.singleLine, isModified: isModified(.isSingleLine))
                }
                .modifier(followable(.isSingleLine))
            }
        }
    }

    /// グリッドの子では、余白と、結合する行数と列数を選ぶ。長さはグリッドの列で、揃えはグリッドの行で決まる。
    @ViewBuilder
    private func gridChildSection(_ item: PostLayoutTree.Item) -> some View {
        paddingSection(item)
        Section {
            countRow(PostLayoutEditorTexts.rowSpan, value: item.rowSpan, range: Self.spanRange, field: .rowSpan) {
                tree.setting(rowSpan: $0, columnSpan: item.columnSpan, of: id).map(onChange)
            }
            countRow(PostLayoutEditorTexts.columnSpan, value: item.columnSpan, range: Self.spanRange, field: .columnSpan) {
                tree.setting(rowSpan: item.rowSpan, columnSpan: $0, of: id).map(onChange)
            }
        }
    }

    /// 余白は、4辺をボックスの図で決める（docs/appearance.mdの「余白のボックスの図」）。
    private func paddingSection(_ item: PostLayoutTree.Item) -> some View {
        Section {
            paddingEditor(item)
        }
    }

    private func paddingEditor(_ item: PostLayoutTree.Item) -> some View {
        PaddingBoxEditor(
            contentTitle: title,
            range: Self.spacingRange,
            inputRange: Self.lengthInputRange,
            value: { item.padding[keyPath: Self.paddingKeyPath($0)] },
            set: { side, newValue in
                // ドラッグのあいだにツリーが変わっても、今のツリーの子に当てる。
                guard var changed = tree.item(id) else { return }
                changed.padding[keyPath: Self.paddingKeyPath(side)] = newValue
                set(changed)
            },
            selection: $paddingSide,
            onFocus: { _ in layoutMark = nil },
            isModified: { isModified(Self.paddingField($0)) },
            onReset: inheritedRef(for: [.paddingTop, .paddingLeading, .paddingBottom, .paddingTrailing]).map { ref in
                { side in settings.resetLayoutValues([LayoutValueRef(node: ref, field: Self.paddingField(side))]) }
            },
            parentName: settings.parentPresetName,
            marksPaddingBand: true
        )
    }

    private static func paddingField(_ side: PaddingBoxEditor.Side) -> LayoutValueField {
        switch side {
        case .top: .paddingTop
        case .leading: .paddingLeading
        case .bottom: .paddingBottom
        case .trailing: .paddingTrailing
        }
    }

    private static func paddingKeyPath(_ side: PaddingBoxEditor.Side) -> WritableKeyPath<PostLayout.Padding, Double> {
        switch side {
        case .top: \.top
        case .leading: \.leading
        case .bottom: \.bottom
        case .trailing: \.trailing
        }
    }

    @ViewBuilder
    private func stackChildSection(_ item: PostLayoutTree.Item, parentAxis axis: PostLayout.Axis) -> some View {
        Section {
            Picker(selection: choice(lengthKindBinding(item), .length)) {
                unavailableOption(.length, LengthKind.self)
                Text(PostLayoutEditorTexts.lengthFit).tag(LengthKind?.some(.fit))
                Text(PostLayoutEditorTexts.lengthFill).tag(LengthKind?.some(.fill))
                Text(PostLayoutEditorTexts.fixedLength).tag(LengthKind?.some(.fixed))
            } label: {
                ModifiedLabel(title: PostLayoutEditorTexts.length(in: axis), isModified: isModified(.length))
            }
            .modifier(followable(.length))
            if case .fixed(let value) = item.length {
                numberRow(PostLayoutEditorTexts.fixedLength, value: value, range: Self.lengthRange, field: .length) { newValue in
                    var changed = item
                    changed.length = .fixed(newValue)
                    set(changed)
                }
            }
            paddingEditor(item)
        }
        Section {
            countRow(PostLayoutEditorTexts.priority, value: item.priority, range: Self.priorityRange, inputRange: Double(Int32.min)...Double(Int32.max), field: .priority) { priority in
                var changed = item
                changed.priority = priority
                set(changed)
            }
            if !item.isSpacer {
                Toggle(isOn: Binding {
                    item.excludedFromAlignment
                } set: { excluded in
                    var changed = item
                    changed.excludedFromAlignment = excluded
                    set(changed)
                }) {
                    ModifiedLabel(title: PostLayoutEditorTexts.excludedFromAlignment, isModified: isModified(.excludedFromAlignment))
                }
                .modifier(followable(.excludedFromAlignment))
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
            // 固定値は、アバターの大きさから始める。
            changed.length = switch kind {
            case .fit: .fit
            case .fill: .fill
            case .fixed: .fixed(Double(settings.value(of: AppearanceCatalog.avatarSize)))
            }
            set(changed)
        }
    }


    /// 長さの値の行。「外観」の「投稿」と同じく、数値を直接入力するフィールドとステッパーで変更する。
    private func numberRow(_ title: String, value: Double, range: ClosedRange<Double>, field: LayoutValueField, set: @escaping (Double) -> Void) -> some View {
        HStack {
            ScrubArea(range: range.including(value), value: { value }, set: set) {
                ModifiedLabel(title: title, isModified: isModified(field))
            }
            NumberField(
                title: title,
                value: Binding { value } set: { set($0) },
                range: range,
                inputRange: Self.lengthInputRange,
                text: AppearanceValue.numberText(value),
                unit: AppearanceValue.Unit.point.title
            )
        }
        .modifier(followable(field))
    }

    /// 数の値の行。入力された数値は整数に丸める。
    private func countRow(_ title: String, value: Int, range: ClosedRange<Int>, inputRange: ClosedRange<Double>? = nil, field: LayoutValueField, set: @escaping (Int) -> Void) -> some View {
        HStack {
            ScrubArea(range: (Double(range.lowerBound)...Double(range.upperBound)).including(Double(value)), value: { Double(value) }, set: { set(Int($0.rounded())) }) {
                ModifiedLabel(title: title, isModified: isModified(field))
            }
            NumberField(
                title: title,
                value: Binding { Double(value) } set: { set(Int($0.rounded())) },
                range: Double(range.lowerBound)...Double(range.upperBound),
                inputRange: inputRange ?? Self.countInputRange(range),
                text: "\(value)"
            )
        }
        .modifier(followable(field))
    }

    private func set(_ item: PostLayoutTree.Item) {
        tree.setting(length: item.length, padding: item.padding, priority: item.priority, excludedFromAlignment: item.excludedFromAlignment, of: id).map(onChange)
    }
}

/// コンテナの画面の、見本にハイライトを表示する選択肢の行（揃え方と間隔）。メニューを開くか名前を選択すると、見本でそのハイライトを表示する。名前をもう一度選択すると解除する。
private struct LayoutMarkChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    let mark: AppearanceLayoutMark
    @Binding var shownMark: AppearanceLayoutMark?
    var isModified = false
    @Environment(\.appearanceEditing) private var appearanceEditing

    var body: some View {
        PopUpChoiceRow(
            title: title,
            selection: $selection,
            options: options.map { (value: $0.0, title: $0.1, subtitle: nil) },
            isModified: isModified,
            onOpen: show,
            onTapTitle: {
                if appearanceEditing?.showsLayoutBand == true, shownMark == mark {
                    appearanceEditing?.showsLayoutBand = false
                } else {
                    show()
                }
            }
        )
    }

    private func show() {
        shownMark = mark
        appearanceEditing?.showsLayoutBand = true
    }
}

/// レイアウトの値の行の長押しのメニュー。「“親のプリセット”に従う」で、行の値を親のプリセットのレイアウトの同じ子の値に従わせる。
/// 親のレイアウトにない子（`ref`がnil）では、戻す先がないので、メニューを出さない。
struct LayoutValueFollowMenu<Part: LayoutPart>: ViewModifier {
    let ref: LayoutNodeRef<Part>?
    let fields: [LayoutValueField]
    let parentName: String
    let isModified: Bool
    let settings: AppSettings

    func body(content: Content) -> some View {
        if let ref {
            content.contextMenu {
                ResetButton(parentName: parentName, isModified: isModified) {
                    settings.resetLayoutValues(Set(fields.map { LayoutValueRef(node: ref, field: $0) }))
                }
            }
        } else {
            content
        }
    }
}

/// `trigger`が変化したら、見本に表示している揃え方と間隔のハイライトを解除する。余白のハイライトは、余白のボックス図側で切り替える。
private struct LayoutBandReset<Trigger: Equatable>: View {
    let trigger: Trigger
    @Environment(\.appearanceEditing) private var appearanceEditing

    var body: some View {
        Color.clear
            .onChange(of: trigger) {
                appearanceEditing?.showsLayoutBand = false
            }
    }
}

/// アイテムの画面の、見本の下のリスト。外観の項目とレイアウトの項目を並べ、開いているグループからプレビューを決める。決まりはdocs/appearance.mdの「アイテムの画面」にある。
/// 両方あるときは、チューニングで選んだ形（開閉か、セグメンテッドコントロール）で分ける。開いたもの、選んだものは保存せず、開いた場所から決める。
/// 見本のコンテナ（`AppearancePreviewPaneController`）の中に置くため、開閉の状態はこの中に持つ。外に持つと、開閉のアニメーションがこの中の`Form`に届かないため。
struct LayoutItemPaneList<Appearance: View, Layout: View>: View {
    let panes: LayoutItemPanes
    let style: LayoutItemPaneStyle
    let editing: AppearanceEditingState
    let onPreviewPaneChange: (LayoutItemPane) -> Void
    let appearance: Appearance
    let layout: Layout
    @State private var expanded: Set<LayoutItemPane>
    @State private var selected: LayoutItemPane

    init(origin: LayoutItemOrigin, panes: LayoutItemPanes, style: LayoutItemPaneStyle, editing: AppearanceEditingState, onPreviewPaneChange: @escaping (LayoutItemPane) -> Void, appearance: Appearance, layout: Layout) {
        self.panes = panes
        self.style = style
        self.editing = editing
        self.onPreviewPaneChange = onPreviewPaneChange
        self.appearance = appearance
        self.layout = layout
        _expanded = State(initialValue: [origin.initialPane])
        _selected = State(initialValue: origin.initialPane)
    }

    /// 開いたときのプレビュー。
    static func initialPreview(origin: LayoutItemOrigin, panes: LayoutItemPanes, style: LayoutItemPaneStyle) -> LayoutItemPane {
        panes.previewPane(style: style, expanded: [origin.initialPane], selected: origin.initialPane)
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsSegmentedControl {
                Picker(PostLayoutEditorTexts.layoutItems, selection: Binding { selected } set: { pane in
                    change { selected = pane }
                }) {
                    ForEach(panes.shown, id: \.self) { pane in
                        Text(pane.title).tag(pane)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            Form {
                sections
            }
            // セグメンテッドコントロールの下に、リストの上の余白を重ねて空けない。
            .contentMargins(.top, showsSegmentedControl ? 8 : nil, for: .scrollContent)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .numberFieldDoneButton()
        .environment(\.appearanceEditing, editing)
    }

    /// 開閉か選んだものを変え、プレビューが変わるなら、リストと同じタイミングで見本を動かし始める。`onChange`を待つと、見本がリストより遅れて動き出したため。
    private func change(_ mutate: () -> Void) {
        let before = previewPane
        // プレビューを切り替える動き（`AppearancePreviewPaneController`）と同じ長さで開閉する。
        withAnimation(.spring(duration: 0.5, bounce: 0), mutate)
        let after = previewPane
        if after != before {
            onPreviewPaneChange(after)
        }
    }

    private var showsSegmentedControl: Bool {
        panes.isSwitchable && style == .segmented
    }

    private var previewPane: LayoutItemPane {
        panes.previewPane(style: style, expanded: expanded, selected: selected)
    }

    @ViewBuilder
    private var sections: some View {
        if !panes.isSwitchable {
            if panes.shown.contains(.appearance) { appearance }
            if panes.shown.contains(.layout) { layout }
        } else {
            switch style {
            case .disclosure:
                disclosure(.appearance)
                if expanded.contains(.appearance) { appearance }
                disclosure(.layout)
                if expanded.contains(.layout) { layout }
            case .segmented:
                switch selected {
                case .appearance: appearance
                case .layout: layout
                }
            }
        }
    }

    /// グループの見出し。選択すると、そのグループのセクションをまとめて開閉する。開閉の状態を読み上げで伝えるため、`DisclosureGroup`で作る。
    private func disclosure(_ pane: LayoutItemPane) -> some View {
        let isExpanded = expanded.contains(pane)
        return Section {
        } header: {
            DisclosureGroup(isExpanded: Binding {
                expanded.contains(pane)
            } set: { isOn in
                change {
                    if isOn {
                        expanded.insert(pane)
                    } else {
                        expanded.remove(pane)
                    }
                }
            }) {
            } label: {
                // 見出しの中は薄い色を継ぐので、見出しの`.primary`にしても色が濃くならない。
                Text(pane.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.primary)
            }
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
        }
        // 開いているときは、中のセクションを見出しのすぐ下に寄せ、どの見出しのグループかを分かるようにする。
        .listSectionSpacing(isExpanded ? .custom(0) : .default)
    }
}

/// アイテムの画面とグループの画面の、見本の場所から下。プレビューは、リストで開いているグループから決める。
struct AppearanceItemPane<Appearance: View, Layout: View>: UIViewControllerRepresentable {
    typealias List = UIHostingController<LayoutItemPaneList<Appearance, Layout>>
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var interfaceStyle: UIUserInterfaceStyle = .unspecified
    var settingsRevision = 0
    var openKey = 0
    var sampleKey: AnyHashable?
    var highlight: AppearanceHighlight?
    var guideFocus: AppearanceGuideFocus?
    var layoutBand: AppearanceLayoutBand?
    var isScrubbing = false
    var guideRows = AppearanceGuideRows.posts
    let origin: LayoutItemOrigin
    let panes: LayoutItemPanes
    let editing: AppearanceEditingState
    let appearance: Appearance
    let layout: Layout
    var tuning: TuningStore = AppDependencies.tuning

    final class Coordinator {
        weak var controller: AppearancePreviewPaneController<List>?
        /// 画面を開いたときに読み込んだ表示スタイル。開いている間にチューニングを変えても切り替えない。リストの開閉状態とプレビューの表示形式が食い違うため。
        let style: LayoutItemPaneStyle

        init(style: LayoutItemPaneStyle) {
            self.style = style
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(style: tuning.value(of: TuningCatalog.layoutItemPaneStyle))
    }

    func makeUIViewController(context: Context) -> AppearancePreviewPaneController<List> {
        let style = context.coordinator.style
        let list = List(rootView: list(style: style, coordinator: context.coordinator))
        list.view.backgroundColor = .clear
        let initial = LayoutItemPaneList<Appearance, Layout>.initialPreview(origin: origin, panes: panes, style: style)
        let controller = AppearancePreviewPaneController(timeline: timeline, list: list, isLayoutForm: initial == .layout, tuning: tuning)
        context.coordinator.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: AppearancePreviewPaneController<List>, context: Context) {
        controller.preview.timeline.overrideUserInterfaceStyle = interfaceStyle
        controller.preview.guideRows = guideRows
        controller.preview.highlight = highlight
        controller.preview.guideFocus = guideFocus
        controller.preview.layoutBand = layoutBand
        controller.preview.isScrubbing = isScrubbing
        controller.preview.apply(entries: entries, settingsRevision: settingsRevision, openKey: openKey, sampleKey: sampleKey)
        controller.list.rootView = list(style: context.coordinator.style, coordinator: context.coordinator)
    }

    private func list(style: LayoutItemPaneStyle, coordinator: Coordinator) -> LayoutItemPaneList<Appearance, Layout> {
        LayoutItemPaneList(origin: origin, panes: panes, style: style, editing: editing, onPreviewPaneChange: { [weak coordinator] pane in
            coordinator?.controller?.setLayoutForm(pane == .layout, animated: true)
        }, appearance: appearance, layout: layout)
    }
}

/// アイテムの画面とグループの画面の、見本の場所から下。画面に出るたびに、見本を開き直す（`ZoomableAppearancePreviewArea`と同じ）。
struct AppearanceItemPaneArea<Appearance: View, Layout: View>: View {
    let timeline: TimelineViewController
    let entries: [TimelineEntry]
    var interfaceStyle: UIUserInterfaceStyle = .unspecified
    var settingsRevision = 0
    var sampleKey: AnyHashable?
    var highlight: AppearanceHighlight?
    var guideFocus: AppearanceGuideFocus?
    var layoutBand: AppearanceLayoutBand?
    var isScrubbing = false
    var guideRows = AppearanceGuideRows.posts
    let origin: LayoutItemOrigin
    let panes: LayoutItemPanes
    let editing: AppearanceEditingState
    @ViewBuilder let appearance: () -> Appearance
    @ViewBuilder let layout: () -> Layout
    /// 画面に出た回数。プッシュした画面から戻ったときは、そこで変えた値で見本が変わっているので、開き直す。
    @State private var appearances = 0

    var body: some View {
        AppearanceItemPane(
            timeline: timeline, entries: entries, interfaceStyle: interfaceStyle, settingsRevision: settingsRevision, openKey: appearances, sampleKey: sampleKey,
            highlight: highlight, guideFocus: guideFocus, layoutBand: layoutBand, isScrubbing: isScrubbing, guideRows: guideRows,
            origin: origin, panes: panes, editing: editing, appearance: appearance(), layout: layout()
        )
        .ignoresSafeArea(edges: .bottom)
        .onAppear { appearances += 1 }
    }
}
