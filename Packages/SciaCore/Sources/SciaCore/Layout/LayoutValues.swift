import Foundation

/// 親プリセットのレイアウト内で同じ子を指す識別子。部品は部品の種類で、コンテナと空白はプリセットに保存するIDで指す（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
public enum LayoutNodeRef<Part: LayoutPart>: Hashable, Sendable {
    case part(Part)
    case key(String)
}

/// レイアウトの子ごとの値のうち、プリセットで変更する1つの値。アイテム画面のレイアウト側の行に該当する（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
/// `rawValue`はプリセットに保存するので、一度使った値は変えない。
public enum LayoutValueField: String, CaseIterable, Sendable {
    // コンテナ
    /// 横並び、縦並び、グリッドの種類。
    case kind
    case alignment
    case justification
    /// グリッドの列の並び（列の数と列ごとの幅の決め方）。
    case columns
    case gap
    case rowGap
    /// はみ出しの扱いと、ぼかす幅。
    case overflow
    // 子
    /// 長さの決め方と、固定値の長さ。
    case length
    case paddingTop
    case paddingLeading
    case paddingBottom
    case paddingTrailing
    case priority
    case excludedFromAlignment
    case rowSpan
    case columnSpan
    case isHidden
    case visibility
    case isSingleLine
    // 文字のコンテナ
    case lineThreshold
    case truncatedLines
    case truncationEnding
    case maximumCharacters
    case characterEnding
    case lineFadeWidth
    case inlineGap

    /// コンテナが持つ値。
    public static let boxFields: [Self] = [.kind, .alignment, .justification, .columns, .gap, .rowGap, .overflow]
    /// ルート以外の子が持つ値。
    public static let childFields: [Self] = allCases.filter { !boxFields.contains($0) }
}

/// プリセットで変える1つのレイアウトの値。どの子の、どの値か。
public struct LayoutValueRef<Part: LayoutPart>: Hashable, Sendable {
    public let node: LayoutNodeRef<Part>
    public let field: LayoutValueField

    public init(node: LayoutNodeRef<Part>, field: LayoutValueField) {
        self.node = node
        self.field = field
    }
}

/// 読み込んでいるプリセットが変更したレイアウトの値。親のレイアウトにない子の値は、戻す先がないので含めない（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
public struct LayoutValueModifications<Part: LayoutPart>: Sendable {
    /// 変更した値のうち、親のレイアウトの同じ子が持つもの。値の行に点を添え、戻す操作を出す。
    public let modified: Set<LayoutValueRef<Part>>
    /// 親プリセットのレイアウトの子が持つ値。組み込みプリセットを読み込んでいるときは空になり、どの値も戻せない。
    public let inherited: Set<LayoutValueRef<Part>>
    /// 変えた値を1つでも保存している、親のレイアウトにある子。親の同じ子が持たない値（グリッドにしたコンテナの列など）だけを変えた子も含む。
    /// 子の行に点を添え、子の値をまとめて戻す操作を出す。戻すと、親が持たない値のフラグも消える（`AppSettings.resetLayoutValues(of:)`）。
    public let modifiedNodes: Set<LayoutNodeRef<Part>>

    public init(modified: Set<LayoutValueRef<Part>>, inherited: Set<LayoutValueRef<Part>>, modifiedNodes: Set<LayoutNodeRef<Part>>) {
        self.modified = modified
        self.inherited = inherited
        self.modifiedNodes = modifiedNodes
    }

    public static var none: Self { Self(modified: [], inherited: [], modifiedNodes: []) }

    public func isModified(_ value: LayoutValueRef<Part>) -> Bool {
        modified.contains(value)
    }

    /// `node`の値を1つでも変えたか。
    public func isModified(node: LayoutNodeRef<Part>) -> Bool {
        modifiedNodes.contains(node)
    }

    /// `node`の、変えた値。
    public func modifiedValues(of node: LayoutNodeRef<Part>) -> Set<LayoutValueRef<Part>> {
        modified.filter { $0.node == node }
    }

    /// 親のレイアウトに同じ子があり、子の行に戻す操作を出すか。
    public func canFollowParent(_ node: LayoutNodeRef<Part>) -> Bool {
        inherited.contains { $0.node == node }
    }

    /// 親のレイアウトの同じ子がその値を持ち、戻す操作を出すか。親で横並びのコンテナの列や、親でルートだった子の余白のように、戻す先のない値には出さない。
    public func canFollowParent(_ value: LayoutValueRef<Part>) -> Bool {
        inherited.contains(value)
    }
    /// 値を変えた部品。部品の行に点を添える（docs/appearance.mdの「既定値から変えた項目」）。
    public var modifiedParts: Set<Part> {
        Set(modifiedNodes.compactMap { if case .part(let part) = $0 { part } else { nil } })
    }

    /// 値を変えたコンテナと空白のID。行に点を添え、長押しに親に従わせる操作を出す。
    public var modifiedKeys: Set<String> {
        Self.keys(modifiedNodes)
    }

    /// 親のレイアウトにあるコンテナと空白のID。行の長押しに、親に従わせる操作を出す。
    public var inheritedKeys: Set<String> {
        Self.keys(inherited.map(\.node))
    }

    private static func keys(_ nodes: some Sequence<LayoutNodeRef<Part>>) -> Set<String> {
        Set(nodes.compactMap { if case .key(let key) = $0 { key } else { nil } })
    }
}

// MARK: ツリー

extension PartLayoutTree {
    /// `ref`の子。
    public func item(ref: LayoutNodeRef<Part>) -> Item? {
        func find(_ item: Item) -> Item? {
            if item.ref == ref { return item }
            return item.children.lazy.compactMap(find).first
        }
        return find(root)
    }

    /// ツリーの中で、`prefix`の付いたIDのうち最大の番号。なければ0。
    public func lastKeyNumber(prefix: String) -> Int {
        var last = 0
        func scan(_ item: Item) {
            if let key = item.key, key.hasPrefix(prefix), let number = Int(key.dropFirst(prefix.count)) {
                last = max(last, number)
            }
            item.children.forEach(scan)
        }
        scan(root)
        return last
    }

    /// ツリーの中の子の名前。
    var refs: Set<LayoutNodeRef<Part>> {
        var refs: Set<LayoutNodeRef<Part>> = []
        func visit(_ item: Item) {
            if let ref = item.ref { refs.insert(ref) }
            item.children.forEach(visit)
        }
        visit(root)
        return refs
    }

    /// `value`の子がツリーにあり、その値を持つか。グリッドの列は、グリッドのコンテナだけが持つ。
    func holds(_ value: LayoutValueRef<Part>) -> Bool {
        guard let item = item(ref: value.node) else { return false }
        return Self.access(value.field).isHeld(item)
    }

    /// `include`を満たす子が持つすべての値。
    func values(where include: (Item) -> Bool) -> Set<LayoutValueRef<Part>> {
        var values: Set<LayoutValueRef<Part>> = []
        func visit(_ item: Item, isRoot: Bool) {
            if let ref = item.ref, include(item) {
                values.formUnion(Self.fields(of: item, isRoot: isRoot).filter { Self.access($0).isHeld(item) }.map { LayoutValueRef(node: ref, field: $0) })
            }
            for child in item.children {
                visit(child, isRoot: false)
            }
        }
        visit(root, isRoot: true)
        return values
    }

    /// 子が持つ値。コンテナは種類や揃え方を、ルート以外の子は長さや余白を持つ。文字のコンテナ自身の文字は値を持たない。
    static func fields(of item: Item, isRoot: Bool) -> [LayoutValueField] {
        guard !item.isOwnText else { return [] }
        return (item.box == nil ? [] : LayoutValueField.boxFields) + (isRoot ? [] : LayoutValueField.childFields)
    }

    /// IDのないコンテナと空白に、`prefix`と番号でIDを振る。番号は、ツリーの中と`used`のうち、`prefix`の付いたIDの最大番号に続けて割り当てる。
    /// 組み込みプリセットのレイアウトには、空の`prefix`でツリーの並び順に番号を振る。読み込むたびに同じIDになるため。
    /// - Parameter used: ほかのツリーですでに使っている番号の最大値。削除したコンテナのIDをほかのプリセットがまだ持っているとき、新しいコンテナに同じIDを振らないため。
    public func assigningKeys(prefix: String, used floor: Int = 0) -> PartLayoutTree {
        var used = max(floor, lastKeyNumber(prefix: prefix))
        func assign(_ item: inout Item) {
            if item.key == nil, item.box != nil || item.isSpacer {
                used += 1
                item.key = "\(prefix)\(used)"
            }
            for index in item.children.indices {
                assign(&item.children[index])
            }
        }
        var tree = self
        tree.updateRoot(assign)
        return tree
    }

    /// `self`から`new`へ変わった値。`self`にない子（外して置き直した部品、足したコンテナと空白）は、値をすべて変えたものにする（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
    /// 変えていない値は保存せず、読むときに親の同じ子の値にするので、親にない子の値は変えた値として書いておく。
    public func changedValues(to new: PartLayoutTree) -> Set<LayoutValueRef<Part>> {
        var changed: Set<LayoutValueRef<Part>> = []
        func visit(_ item: Item, isRoot: Bool) {
            if let ref = item.ref {
                let fields = Self.fields(of: item, isRoot: isRoot)
                if let old = self.item(ref: ref) {
                    for field in fields where !item.hasSameValue(field, as: old) {
                        changed.insert(LayoutValueRef(node: ref, field: field))
                    }
                } else {
                    changed.formUnion(fields.map { LayoutValueRef(node: ref, field: $0) })
                }
            }
            for child in item.children {
                visit(child, isRoot: false)
            }
        }
        visit(new.root, isRoot: true)
        return changed
    }

    /// `parent`の同じ子の値に従わせたツリー。`modified`の値と、`parent`にない子の値は、そのまま残す。
    public func following(_ parent: PartLayoutTree, except modified: Set<LayoutValueRef<Part>>) -> PartLayoutTree {
        copyingValues(from: parent) { !modified.contains($0) }
    }

    /// `values`を、`parent`の同じ子の値にしたツリー。
    public func resetting(_ values: Set<LayoutValueRef<Part>>, to parent: PartLayoutTree) -> PartLayoutTree {
        copyingValues(from: parent, where: values.contains)
    }

    private func copyingValues(from parent: PartLayoutTree, where copies: (LayoutValueRef<Part>) -> Bool) -> PartLayoutTree {
        var tree = self
        func visit(_ item: inout Item, isRoot: Bool) {
            if let ref = item.ref, let source = parent.item(ref: ref) {
                // 親のプリセットでルートのコンテナだった子からは、子の値を受け継がない。ルートは子の値を保存しないため。
                let sourceIsRoot = source.id == parent.root.id
                for field in Self.fields(of: item, isRoot: isRoot) where copies(LayoutValueRef(node: ref, field: field)) {
                    if sourceIsRoot, !LayoutValueField.boxFields.contains(field) { continue }
                    item.copyValue(field, from: source)
                }
            }
            for index in item.children.indices {
                visit(&item.children[index], isRoot: false)
            }
        }
        tree.updateRoot { visit(&$0, isRoot: true) }
        return tree
    }

    /// 編集画面の外でレイアウトが変わったときの、編集画面が保持するツリーの更新結果。ツリーの形が同じなら値だけを`fresh`から再読み込みし、子の番号（`ID`）を保つ。開いているアイテムの画面が、同じ子を指したままにするため。
    /// `isRebuilt`は、ツリーの形が変わり、`fresh`に切り替えたかどうか。切り替えた場合は子の番号が変わる。コンテナと空白のIDだけが変わったときも、ツリーの形が変わったものとして切り替える。古いIDのまま編集を続けると、別の子の値として保存されてしまうため。
    /// レイアウトもIDも変わっていなければnil。
    public func refreshed(to fresh: PartLayoutTree) -> (tree: PartLayoutTree, isRebuilt: Bool)? {
        guard fresh.layout != layout else { return nil }
        return hasSameShape(as: fresh) ? (following(fresh, except: []), false) : (fresh, true)
    }

    /// ツリーの形（どの子がどこに並ぶか）が同じか。値は比べない。
    public func hasSameShape(as other: PartLayoutTree) -> Bool {
        func shape(_ item: Item) -> [String] {
            let name = switch item.id {
            case .part(let part): "part:\(part.rawValue)"
            case .text(let part): "text:\(part.rawValue)"
            case .box, .spacer: "key:\(item.key ?? "")"
            case .unavailable(_, let node): "unavailable:\(node.json.base64EncodedString())"
            }
            return ["(", name] + item.children.flatMap(shape) + [")"]
        }
        return shape(root) == shape(other.root)
    }
}

extension PartLayoutTree.Item {
    /// `field`の値が`other`と同じか。
    func hasSameValue(_ field: LayoutValueField, as other: Self) -> Bool {
        PartLayoutTree.access(field).isSame(self, other)
    }

    /// `field`の値を`source`の値にする。
    mutating func copyValue(_ field: LayoutValueField, from source: Self) {
        PartLayoutTree.access(field).copy(&self, source)
    }
}

extension PartLayoutTree {
    /// 1つの値の比較方法とコピー方法。
    struct ValueAccess {
        let isSame: (Item, Item) -> Bool
        let copy: (inout Item, Item) -> Void
        /// 子がこの値を持つか。持たない子の値は、コピー先にもコピー元にもならない。
        var isHeld: (Item) -> Bool = { _ in true }

        /// 子の値。
        static func child<Value: Equatable>(_ path: WritableKeyPath<Item, Value>) -> Self {
            Self(isSame: { $0[keyPath: path] == $1[keyPath: path] }, copy: { $0[keyPath: path] = $1[keyPath: path] })
        }

        /// コンテナの値。両方がコンテナのときだけコピーする。縦並びで使わない揃え方は戻す（`normalized`）。
        static func box<Value: Equatable>(_ path: WritableKeyPath<Box, Value>) -> Self {
            Self(isSame: { $0.box?[keyPath: path] == $1.box?[keyPath: path] }, copy: { item, source in
                guard var box = item.box, let other = source.box else { return }
                box[keyPath: path] = other[keyPath: path]
                item.box = PartLayoutTree.normalized(box)
            }, isHeld: { $0.box != nil })
        }

        /// グリッドの値。両方がグリッドのときだけコピーする。
        static func grid<Value: Equatable>(_ path: WritableKeyPath<Box.Grid, Value>) -> Self {
            Self(isSame: { $0.box?.grid?[keyPath: path] == $1.box?.grid?[keyPath: path] }, copy: { item, source in
                guard item.box?.grid != nil, let other = source.box?.grid else { return }
                item.box?.grid?[keyPath: path] = other[keyPath: path]
            }, isHeld: { $0.box?.grid != nil })
        }

        /// コンテナの種類。グリッドから横並びか縦並びにしたら、空白を外す。空白はグリッドの中にだけ置くため。
        static var kind: Self {
            Self(isSame: { $0.box?.kind == $1.box?.kind }, copy: { item, source in
                guard var box = item.box, let other = source.box else { return }
                box.axis = other.axis
                if other.grid == nil {
                    box.grid = nil
                    item.children.removeAll(where: \.isSpacer)
                } else if box.grid == nil {
                    box.grid = other.grid
                }
                item.box = PartLayoutTree.normalized(box)
            }, isHeld: { $0.box != nil })
        }
    }

    static func access(_ field: LayoutValueField) -> ValueAccess {
        switch field {
        case .kind: .kind
        case .alignment: .box(\.alignment)
        case .justification: .box(\.justification)
        case .columns: .grid(\.columns)
        case .gap: .box(\.gap)
        case .rowGap: .grid(\.rowGap)
        case .overflow: .box(\.overflow)
        case .length: .child(\.length)
        case .paddingTop: .child(\.padding.top)
        case .paddingLeading: .child(\.padding.leading)
        case .paddingBottom: .child(\.padding.bottom)
        case .paddingTrailing: .child(\.padding.trailing)
        case .priority: .child(\.priority)
        case .excludedFromAlignment: .child(\.excludedFromAlignment)
        case .rowSpan: .child(\.rowSpan)
        case .columnSpan: .child(\.columnSpan)
        case .isHidden: .child(\.isHidden)
        case .visibility: .child(\.visibility)
        case .isSingleLine: .child(\.isSingleLine)
        case .lineThreshold: .child(\.lineLimit.threshold)
        case .truncatedLines: .child(\.lineLimit.truncatedLines)
        case .truncationEnding: .child(\.lineLimit.ending)
        case .maximumCharacters: .child(\.lineLimit.maximumCharacters)
        case .characterEnding: .child(\.lineLimit.characterEnding)
        case .lineFadeWidth: .child(\.lineLimit.fadeWidth)
        case .inlineGap: .child(\.inlineGap)
        }
    }
}

// MARK: 保存する形

/// プリセットに保存するレイアウトの値。コンテナと空白のIDを含むツリーと、そのプリセットが変えた子ごとの値（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
/// 保存形式はレイアウトファイルと同じで、変えた値だけを記述する。記述されている値が変更された値で、記述されていない値は親プリセットの同じ子に従う。
public struct LayoutStoredValue<Part: LayoutPart>: Sendable {
    public var tree: PartLayoutTree<Part>
    public var modified: Set<LayoutValueRef<Part>>
    /// このバージョンが読み込めない値。読み込むときは既定の値にし、書き出すときに元の場所へ戻す（`LayoutUnavailableValues`）。
    public var unavailableValues = LayoutUnavailableValues<Part>()

    public init(tree: PartLayoutTree<Part>, modified: Set<LayoutValueRef<Part>>) {
        self.tree = tree
        self.modified = modified
    }

    /// 保存された文字列を読み込む。記述されている値を変更された値として扱う。読み込めなければnil。
    /// IDのないコンテナと空白には、`prefix`と番号でIDを振る（`PartLayoutTree.assigningKeys`）。組み込みプリセットのレイアウトは、空の`prefix`でツリーの並び順に振る。
    public init?(text: String, keyPrefix prefix: String = "", usedKeyNumber used: Int = 0) {
        var source = text
        if case .failure = PostLayoutFile.readWithWrittenFields(Data(text.utf8), as: Part.self), let separated = LayoutUnavailableValues<Part>.separating(text) {
            source = separated.text
            unavailableValues = separated.values
        }
        guard case .success(let read) = PostLayoutFile.readWithWrittenFields(Data(source.utf8), as: Part.self) else { return nil }
        tree = PartLayoutTree(read.layout).assigningKeys(prefix: prefix, used: used)
        // 部品か空白をルートに書いたレイアウトは、ツリーで縦並びに入れるので、その縦並びの分を先頭に足す。
        let written = read.layout.root.isBox ? read.written : [[]] + read.written
        var items: [(item: PartLayoutTree<Part>.Item, isRoot: Bool)] = []
        func collect(_ item: PartLayoutTree<Part>.Item, isRoot: Bool) {
            if !item.isOwnText { items.append((item, isRoot)) }
            item.children.forEach { collect($0, isRoot: false) }
        }
        collect(tree.root, isRoot: true)
        guard items.count == written.count else { return nil }
        var modified: Set<LayoutValueRef<Part>> = []
        for ((item, isRoot), fields) in zip(items, written) {
            guard let ref = item.ref else { continue }
            for field in PartLayoutTree<Part>.fields(of: item, isRoot: isRoot) where fields.contains(field) {
                modified.insert(LayoutValueRef(node: ref, field: field))
            }
        }
        self.modified = modified
    }

    /// どのプリセットも値を持たないときのレイアウト。
    public static var standard: Self {
        Self(tree: PartLayoutTree(Part.standardLayout).assigningKeys(prefix: ""), modified: [])
    }

    /// 変えた値だけを書いた文字列。
    public var text: String {
        let fields = Dictionary(grouping: modified, by: \.node).mapValues { Set($0.map(\.field)) }
        let written = String(decoding: PostLayoutFile.write(tree.layout) { ref in ref.flatMap { fields[$0] } ?? [] }, as: UTF8.self)
        return unavailableValues.restoring(into: written)
    }

    /// 親プリセットのレイアウトに従わせた、読み込み用のツリー。
    public func resolved(over parent: PartLayoutTree<Part>) -> PartLayoutTree<Part> {
        tree.following(parent, except: modified)
    }
}

/// プリセットの、子ごとの値に分けて受け継ぐレイアウトの値（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。`PresetLibrary`が読むときと、プリセットを削除するときに使う。
struct LayeredLayoutValue: Sendable {
    /// 自身の保存値と、親の読み込み値から、読み込み値を作る。読み込めない値はそのまま返す。
    let resolve: @Sendable (_ own: PresetValue, _ parent: PresetValue?) -> PresetValue
    /// 親を削除したときに子に残す値。子の保存値、削除した親の保存値、削除した親の読み込み値から作る。
    let mergeDeleted: @Sendable (_ child: PresetValue, _ removed: PresetValue, _ removedResolved: PresetValue?) -> PresetValue
    /// レイアウトファイルの`kind`。投稿のレイアウトはnil。
    let fileKind: String?
    /// 自身の保存値を親の読み込み値に戻すときに、未知のノードを残した値。未知のノードがなければnil（`PartLayoutTree.keepingUnavailable(in:)`）。
    let keepingUnavailable: @Sendable (_ own: PresetValue, _ parent: PresetValue?) -> PresetValue?
    /// 親の読み込み値と同じレイアウトを、自身の保存値にしたもの。保存値に含まれる未知のフィールドを、親に戻すときにも残すために使う。
    let followingParent: @Sendable (_ parent: PresetValue?) -> PresetValue

    static func of(_ key: String) -> LayeredLayoutValue? {
        all[key]
    }

    private static let all: [String: LayeredLayoutValue] = [
        PostLayoutPart.presetKey: LayeredLayoutValue(PostLayoutPart.self),
        NotificationLayoutPart.presetKey: LayeredLayoutValue(NotificationLayoutPart.self),
        QuoteLayoutPart.presetKey: LayeredLayoutValue(QuoteLayoutPart.self),
    ]

    private init<Part: LayoutPart>(_: Part.Type) {
        fileKind = Part.fileKind
        followingParent = { parent in
            .text(LayoutStoredValue(tree: Self.tree(parent, as: Part.self), modified: []).text)
        }
        keepingUnavailable = { own, parent in
            guard case .text(let text) = own, let stored = LayoutStoredValue<Part>(text: text) else { return nil }
            let parentTree = Self.tree(parent, as: Part.self)
            let kept = stored.tree.keepingUnavailable(in: parentTree)
            guard kept != nil || !stored.unavailableValues.isEmpty else { return nil }
            let tree = kept ?? parentTree
            var value = LayoutStoredValue(tree: tree, modified: [])
            value.unavailableValues = stored.unavailableValues.keeping(nodes: tree.refs)
            return .text(value.text)
        }
        resolve = { own, parent in
            guard case .text(let text) = own, let stored = LayoutStoredValue<Part>(text: text) else { return own }
            let resolved = stored.resolved(over: Self.tree(parent, as: Part.self))
            // 読み込み値は親をたどったあとの値なので、変更した値だけでなく、すべての値を書き出す。
            return .text(String(decoding: PostLayoutFile.write(resolved.layout), as: UTF8.self))
        }
        mergeDeleted = { child, removed, removedResolved in
            guard case .text(let childText) = child, let childStored = LayoutStoredValue<Part>(text: childText) else { return child }
            let removedModified = if case .text(let text) = removed { LayoutStoredValue<Part>(text: text)?.modified ?? [] } else { Set<LayoutValueRef<Part>>() }
            let tree = childStored.resolved(over: Self.tree(removedResolved, as: Part.self))
            let refs = tree.refs
            let modified = childStored.modified.union(removedModified).filter { refs.contains($0.node) }
            let removedStored: LayoutStoredValue<Part>? = if case .text(let text) = removed { LayoutStoredValue<Part>(text: text) } else { nil }
            // 削除した親だけが持つ未知のノードは、子のレイアウトにも残す（docs/settings-storage.md）。
            let kept = removedStored?.tree.keepingUnavailable(in: tree) ?? tree
            var merged = LayoutStoredValue(tree: kept, modified: modified)
            merged.unavailableValues = childStored.unavailableValues.merging(removedStored?.unavailableValues ?? .init()).keeping(nodes: kept.refs)
            return .text(merged.text)
        }
    }

    /// 読み込み値のツリー。値がなければ、どのプリセットも値を持たないときのレイアウト。
    static func tree<Part: LayoutPart>(_ value: PresetValue?, as _: Part.Type) -> PartLayoutTree<Part> {
        guard case .text(let text)? = value, let stored = LayoutStoredValue<Part>(text: text) else { return LayoutStoredValue<Part>.standard.tree }
        return stored.tree
    }
}
