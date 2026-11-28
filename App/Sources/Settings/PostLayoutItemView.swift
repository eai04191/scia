import SciaCore
import SwiftUI

/// 投稿のレイアウトの木の1つの子の画面。コンテナなら種類、揃え方、中のすき間を、ルートのほかの子なら長さ、余白、優先度などの指定を選ぶ。決まりはdocs/post-layout.mdの「編集画面」にある。
/// 部品の画面では、指定の下にその部品の見た目の項目を並べる。置いていない部品では、見た目の項目だけを並べる（docs/appearance.mdの「プレビュー」）。
struct PostLayoutItemView: View {
    let id: PostLayoutTree.ID
    let tree: PostLayoutTree
    /// 編集画面で木を変えた回数。変えるたびに見本の高さを合わせ直す。
    let revision: Int
    @Bindable var settings: AppSettings
    let onChange: (PostLayoutTree) -> Void
    /// 余白のボックスの図で選んでいる辺。
    @State private var paddingSide = PaddingBoxEditor.Side.top
    /// コンテナの揃え方とすき間のうち、見本に塗っている印。nilなら、余白の帯を塗る。
    @State private var layoutMark: AppearanceLayoutMark?

    var body: some View {
        AppearancePageEditorView(title: PostLayoutEditing.title(of: id, in: tree), page: page, revision: revision, guideFocus: AppearanceGuideFocus(id: id, in: tree), layoutBand: layoutBand, settings: settings) {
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
    /// 木の子の画面の名前。
    static func title(of id: PartLayoutTree<Part>.ID, in tree: PartLayoutTree<Part>) -> String {
        switch id {
        case .part(let part), .text(let part): title(of: part)
        case .box: PostLayoutEditorTexts.title(of: tree.item(id)?.box?.kind ?? .vertical)
        case .spacer: PostLayoutEditorTexts.spacer
        }
    }
}

/// レイアウトの木の1つの子の、指定の節。投稿と通知のレイアウトの編集画面で、指定の画面に載せる。
struct LayoutItemSections<Kind: LayoutEditorKind>: View {
    typealias PostLayoutTree = PartLayoutTree<Kind.Part>
    let id: PostLayoutTree.ID
    let tree: PostLayoutTree
    @Bindable var settings: AppSettings
    let onChange: (PostLayoutTree) -> Void
    @Binding var paddingSide: PaddingBoxEditor.Side
    @Binding var layoutMark: AppearanceLayoutMark?
    @State private var confirmsTidy = false

    /// ステッパーで選べる範囲。ファイルではもっと広く書けるが、行の幅とすき間に収まる長さと、ほかの子と比べるのに足りる優先度にする。余白はすき間と同じ範囲にする。
    private static var lengthRange: ClosedRange<Double> { 0...400 }
    private static var spacingRange: ClosedRange<Double> { 0...100 }
    private static var priorityRange: ClosedRange<Int> { -10...10 }
    private static var spanRange: ClosedRange<Int> { 1...PostLayoutFile.maximumColumns }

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

    /// 揃え方、すき間、余白のほかの値。変わったら、見本の揃え方とすき間の帯をやめる（ほかの項目を触った）。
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

    // MARK: コンテナ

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
            LayoutMarkChoiceRow(
                title: PostLayoutEditorTexts.alignment,
                selection: boxBinding(box, \.alignment),
                options: (alignmentAxis == .horizontal ? [.start, .textTop, .center, .end, .textBottom, .firstBaseline] : [PostLayout.Alignment.start, .center, .end]).map { ($0, PostLayoutEditorTexts.title(of: $0, in: alignmentAxis)) },
                mark: .alignment,
                shownMark: $layoutMark
            )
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
            spacingPicker(box.grid == nil ? PostLayoutEditorTexts.gap : PostLayoutEditorTexts.columnGap, value: box.gap, mark: .gap(.main)) { gap in
                var changed = box
                changed.gap = gap
                tree.setting(changed, of: id).map(onChange)
            }
            if let grid = box.grid {
                spacingPicker(PostLayoutEditorTexts.rowGap, value: grid.rowGap, mark: .gap(.row)) { gap in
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
                numberRow(PostLayoutEditorTexts.fadeWidth, value: width, range: Self.spacingRange) { value in
                    var changed = box
                    changed.overflow = .fade(value)
                    tree.setting(changed, of: id).map(onChange)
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
            // 固定値は、アイコンの大きさから始める。
            case .fixed: set(.fixed(Double(settings.value(of: AppearanceCatalog.avatarSize))))
            }
        }) {
            Text(PostLayoutEditorTexts.lengthFit).tag(LengthKind.fit)
            Text(PostLayoutEditorTexts.lengthFill).tag(LengthKind.fill)
            Text(PostLayoutEditorTexts.fixedLength).tag(LengthKind.fixed)
        }
        if case .fixed(let value) = length {
            numberRow(PostLayoutEditorTexts.fixedLength, value: value, range: Self.lengthRange) { set(.fixed($0)) }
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

    /// すき間（なし、段、固定値）を選ぶ。メニューを開くか名前を押したときに、見本でそのすき間（`mark`）を塗る。
    @ViewBuilder
    private func spacingPicker(_ title: String, value: PostLayout.Spacing, mark: AppearanceLayoutMark, set: @escaping (PostLayout.Spacing) -> Void) -> some View {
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
        let options: [(SpacingKind, String)] = [(.none, PostLayoutEditorTexts.spacingNone)]
            + SpacingScale.Level.allCases.map { (.level($0), PostLayoutEditorTexts.spacingLevel($0)) }
            + [(.length, PostLayoutEditorTexts.fixedSpacing)]
        LayoutMarkChoiceRow(title: title, selection: selection, options: options, mark: mark, shownMark: $layoutMark)
        if case .length(let length) = value {
            numberRow(PostLayoutEditorTexts.spacingLength, value: length, range: Self.spacingRange) { set(.length($0)) }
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

    /// 文字のコンテナの、切る行数と末尾の扱い、インラインのすき間（docs/text-container.mdの「編集画面」）。
    @ViewBuilder
    private func textContainerSection(_ item: PostLayoutTree.Item) -> some View {
        let limit = item.lineLimit
        let set = { (limit: PostLayout.LineLimit, gap: PostLayout.Spacing) in tree.setting(lineLimit: limit, inlineGap: gap, of: id).map(onChange) }
        Section {
            countRow(PostLayoutEditorTexts.truncationThreshold, value: limit.threshold, range: 0...PostLayoutFile.maximumLines) { threshold in
                var changed = limit
                changed.threshold = threshold
                // 切り始めたときの行数は、切り始める行数から始める。
                if limit.threshold == 0 { changed.truncatedLines = threshold }
                set(changed, item.inlineGap)
            }
            if limit.truncates {
                countRow(PostLayoutEditorTexts.truncatedLines, value: limit.truncatedLines, range: 1...PostLayoutFile.maximumLines) { lines in
                    var changed = limit
                    changed.truncatedLines = lines
                    set(changed, item.inlineGap)
                }
                Picker(PostLayoutEditorTexts.truncationEnding, selection: Binding { limit.ending } set: { ending in
                    var changed = limit
                    changed.ending = ending
                    set(changed, item.inlineGap)
                }) {
                    ForEach(LayoutTextEnding.allCases, id: \.self) { ending in
                        Text(PostLayoutEditorTexts.title(of: ending)).tag(ending)
                    }
                }
            }
            characterLimitRows(item) { set($0, item.inlineGap) }
            spacingPicker(PostLayoutEditorTexts.inlineGap, value: item.inlineGap, mark: .inlineGap) { gap in
                set(limit, gap)
            }
        }
    }

    /// 文字のコンテナの、最大文字数と切ったときの末尾、ぼかす幅（docs/text-container.mdの「文字のコンテナ」）。ぼかす幅は、行数か最大文字数で「ぼかす」を選んだときだけ並べる。
    @ViewBuilder
    private func characterLimitRows(_ item: PostLayoutTree.Item, set: @escaping (PostLayout.LineLimit) -> Void) -> some View {
        let limit = item.lineLimit
        countRow(PostLayoutEditorTexts.maximumCharacters, value: limit.maximumCharacters, range: 0...PostLayoutFile.maximumCharacters) { count in
            var changed = limit
            changed.maximumCharacters = count
            set(changed)
        }
        if limit.limitsCharacters {
            Picker(PostLayoutEditorTexts.characterEnding, selection: Binding { limit.characterEnding } set: { ending in
                var changed = limit
                changed.characterEnding = ending
                set(changed)
            }) {
                ForEach(LayoutLineLimit.characterEndings, id: \.self) { ending in
                    Text(PostLayoutEditorTexts.title(of: ending)).tag(ending)
                }
            }
        }
        if limit.usesFade {
            numberRow(PostLayoutEditorTexts.fadeWidth, value: limit.fadeWidth, range: Self.spacingRange) { width in
                var changed = limit
                changed.fadeWidth = width
                set(changed)
            }
        }
    }

    /// 子を出す条件と、本文と注意書きの文字を折り返さないか。
    @ViewBuilder
    private func visibilitySection(_ item: PostLayoutTree.Item, isInline: Bool) -> some View {
        Section {
            Picker(PostLayoutEditorTexts.visibility, selection: Binding {
                item.visibility
            } set: { visibility in
                tree.setting(visibility: visibility, isSingleLine: item.isSingleLine, of: id).map(onChange)
            }) {
                ForEach(Kind.visibilities, id: \.self) { visibility in
                    Text(PostLayoutEditorTexts.title(of: visibility)).tag(visibility)
                }
            }
            if item.isTextContainer, !isInline {
                Toggle(PostLayoutEditorTexts.singleLine, isOn: Binding {
                    item.isSingleLine
                } set: { isSingleLine in
                    tree.setting(visibility: item.visibility, isSingleLine: isSingleLine, of: id).map(onChange)
                })
            }
        }
    }

    /// グリッドの子では、余白と、結合する行数と列数を選ぶ。長さはグリッドの列で、揃えはグリッドの行で決まる。
    @ViewBuilder
    private func gridChildSection(_ item: PostLayoutTree.Item) -> some View {
        paddingSection(item)
        Section {
            countRow(PostLayoutEditorTexts.rowSpan, value: item.rowSpan, range: Self.spanRange) {
                tree.setting(rowSpan: $0, columnSpan: item.columnSpan, of: id).map(onChange)
            }
            countRow(PostLayoutEditorTexts.columnSpan, value: item.columnSpan, range: Self.spanRange) {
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
            value: { item.padding[keyPath: Self.paddingKeyPath($0)] },
            set: { side, newValue in
                // ドラッグのあいだに木が変わっても、今の木の子に当てる。
                guard var changed = tree.item(id) else { return }
                changed.padding[keyPath: Self.paddingKeyPath(side)] = newValue
                set(changed)
            },
            selection: $paddingSide,
            onFocus: { _ in layoutMark = nil },
            marksPaddingBand: true
        )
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
            Picker(PostLayoutEditorTexts.length(in: axis), selection: lengthKindBinding(item)) {
                Text(PostLayoutEditorTexts.lengthFit).tag(LengthKind.fit)
                Text(PostLayoutEditorTexts.lengthFill).tag(LengthKind.fill)
                Text(PostLayoutEditorTexts.fixedLength).tag(LengthKind.fixed)
            }
            if case .fixed(let value) = item.length {
                numberRow(PostLayoutEditorTexts.fixedLength, value: value, range: Self.lengthRange) { newValue in
                    var changed = item
                    changed.length = .fixed(newValue)
                    set(changed)
                }
            }
            paddingEditor(item)
        }
        Section {
            countRow(PostLayoutEditorTexts.priority, value: item.priority, range: Self.priorityRange) { priority in
                var changed = item
                changed.priority = priority
                set(changed)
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
            // 固定値は、アイコンの大きさから始める。
            changed.length = switch kind {
            case .fit: .fit
            case .fill: .fill
            case .fixed: .fixed(Double(settings.value(of: AppearanceCatalog.avatarSize)))
            }
            set(changed)
        }
    }


    /// 長さの値の行。「投稿の見た目」と同じく、数字を直接打つ欄と＋−で変える。
    private func numberRow(_ title: String, value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        HStack {
            ScrubArea(range: range, value: { value }, set: set) {
                Text(title)
            }
            NumberField(
                title: title,
                value: Binding { value } set: { set($0) },
                range: range,
                text: AppearanceValue.numberText(value),
                unit: AppearanceValue.Unit.point.title
            )
        }
    }

    /// 数の値の行。打った数は整数に丸める。
    private func countRow(_ title: String, value: Int, range: ClosedRange<Int>, set: @escaping (Int) -> Void) -> some View {
        HStack {
            ScrubArea(range: Double(range.lowerBound)...Double(range.upperBound), value: { Double(value) }, set: { set(Int($0.rounded())) }) {
                Text(title)
            }
            NumberField(
                title: title,
                value: Binding { Double(value) } set: { set(Int($0.rounded())) },
                range: Double(range.lowerBound)...Double(range.upperBound),
                text: "\(value)"
            )
        }
    }

    private func set(_ item: PostLayoutTree.Item) {
        tree.setting(length: item.length, padding: item.padding, priority: item.priority, excludedFromAlignment: item.excludedFromAlignment, of: id).map(onChange)
    }
}

/// コンテナの画面の、見本に印を塗る選択肢の行（揃え方とすき間）。メニューを開くか名前を押すと、見本でその印を塗る。名前をもう一度押すとやめる。
private struct LayoutMarkChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    let mark: AppearanceLayoutMark
    @Binding var shownMark: AppearanceLayoutMark?
    @Environment(\.appearanceEditing) private var appearanceEditing

    var body: some View {
        PopUpChoiceRow(
            title: title,
            selection: $selection,
            options: options.map { (value: $0.0, title: $0.1, subtitle: nil) },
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

/// `trigger`が変わったら、見本に塗っている揃え方とすき間の帯をやめる。余白の帯は、余白のボックスの図が出し入れする。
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
