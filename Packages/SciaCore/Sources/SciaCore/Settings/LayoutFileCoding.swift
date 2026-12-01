import Foundation
internal import SwiftProtobuf

/// レイアウトのファイル（`PostLayoutFile`）のJSONと、保存の形のメッセージ（`Scia_Settings_V1_LayoutFile`）を行き来する（docs/settings-storage.md）。
/// JSONのキーとメッセージのフィールドは1対1に対応する。JSONに書いてある値が、メッセージで値を持つフィールドになる。
enum LayoutFileCoding {
    /// このバージョンが種類を知らないノードを、JSONに書くときのキー。中身はノードのメッセージのバイト列をBase64にしたもの。
    static let unavailableNodeKey = "unavailable"

    // MARK: メッセージからJSONへ

    static func json(_ file: Scia_Settings_V1_LayoutFile, kind: String?) -> String? {
        var object: [String: Any] = ["version": PostLayoutFile.version, "root": node(file.root)]
        if let kind { object["kind"] = kind }
        if !file.name.isEmpty { object["name"] = file.name }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func node(_ node: Scia_Settings_V1_LayoutNode) -> [String: Any] {
        var object: [String: Any] = [:]
        if !node.part.isEmpty {
            object["part"] = node.part
        } else if node.spacer {
            object["spacer"] = true
        } else if node.hasStack {
            object["stack"] = stack(node.stack)
        } else if node.hasGrid {
            object["grid"] = grid(node.grid)
        } else {
            // 部品、空白、コンテナのどれでもないノードは、新しいバージョンが足した種類。中身を変えずに持ち回る。
            let bytes: Data = (try? node.serializedBytes()) ?? Data()
            return [unavailableNodeKey: bytes.base64EncodedString()]
        }
        if !node.key.isEmpty { object["key"] = node.key }
        if node.hasLength { object["length"] = length(node.length) }
        if node.hasPadding {
            let padding = node.padding
            var sides: [String: Any] = [:]
            if padding.hasTop { sides["top"] = padding.top }
            if padding.hasLeading { sides["leading"] = padding.leading }
            if padding.hasBottom { sides["bottom"] = padding.bottom }
            if padding.hasTrailing { sides["trailing"] = padding.trailing }
            object["padding"] = sides
        }
        if node.hasPriority { object["priority"] = Int(node.priority) }
        if node.hasExcludedFromAlignment { object["excludedFromAlignment"] = node.excludedFromAlignment }
        if node.hasRowSpan { object["rowSpan"] = Int(node.rowSpan) }
        if node.hasColumnSpan { object["columnSpan"] = Int(node.columnSpan) }
        if node.hasVisibility { object["visibility"] = node.visibility }
        if node.hasHidden { object["hidden"] = node.hidden }
        if node.hasSingleLine { object["singleLine"] = node.singleLine }
        if node.hasLineLimit { object["lineLimit"] = lineLimit(node.lineLimit) }
        if node.hasInlineGap { object["inlineGap"] = spacing(node.inlineGap) }
        if !node.leading.isEmpty { object["leading"] = node.leading.map(self.node) }
        if !node.trailing.isEmpty { object["trailing"] = node.trailing.map(self.node) }
        return object
    }

    private static func stack(_ stack: Scia_Settings_V1_LayoutStack) -> [String: Any] {
        var object: [String: Any] = ["children": stack.children.map(node)]
        if stack.hasAxis { object["axis"] = stack.axis }
        if stack.hasAlignment { object["alignment"] = stack.alignment }
        if stack.hasJustify { object["justify"] = stack.justify }
        if stack.hasGap { object["gap"] = spacing(stack.gap) }
        if stack.hasOverflow { object["overflow"] = overflow(stack.overflow) }
        return object
    }

    private static func grid(_ grid: Scia_Settings_V1_LayoutGrid) -> [String: Any] {
        var object: [String: Any] = ["children": grid.children.map(node)]
        if grid.kindFollowsParent { object["kindFollowsParent"] = true }
        if grid.hasColumns { object["columns"] = grid.columns.lengths.map(length) }
        if grid.hasAlignment { object["alignment"] = grid.alignment }
        if grid.hasColumnGap { object["columnGap"] = spacing(grid.columnGap) }
        if grid.hasRowGap { object["rowGap"] = spacing(grid.rowGap) }
        if grid.hasOverflow { object["overflow"] = overflow(grid.overflow) }
        return object
    }

    private static func lineLimit(_ limit: Scia_Settings_V1_LayoutLineLimit) -> [String: Any] {
        var object: [String: Any] = [:]
        if limit.hasThreshold { object["threshold"] = Int(limit.threshold) }
        if limit.hasTruncated { object["truncated"] = Int(limit.truncated) }
        if limit.hasEnding { object["ending"] = limit.ending }
        if limit.hasMaximumCharacters { object["maximumCharacters"] = Int(limit.maximumCharacters) }
        if limit.hasCharacterEnding { object["characterEnding"] = limit.characterEnding }
        if limit.hasFadeWidth { object["fadeWidth"] = limit.fadeWidth }
        return object
    }

    private static func length(_ length: Scia_Settings_V1_LayoutLength) -> Any {
        if length.hasFixed { return ["fixed": length.fixed] }
        return length.keyword
    }

    private static func spacing(_ spacing: Scia_Settings_V1_LayoutSpacing) -> Any {
        if spacing.hasLevel { return ["level": Int(spacing.level)] }
        if spacing.hasLength { return ["length": spacing.length] }
        return spacing.keyword
    }

    private static func overflow(_ overflow: Scia_Settings_V1_LayoutOverflow) -> Any {
        if overflow.hasFade { return ["fade": overflow.fade] }
        return overflow.keyword
    }

    // MARK: JSONからメッセージへ

    /// レイアウトのファイルのJSONを読む。形が違えばnil。
    static func file(json text: String) -> Scia_Settings_V1_LayoutFile? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let root = object["root"] as? [String: Any], let rootNode = node(root) else { return nil }
        var file = Scia_Settings_V1_LayoutFile()
        file.root = rootNode
        if let name = object["name"] as? String { file.name = name }
        return file
    }

    private static func node(_ object: [String: Any]) -> Scia_Settings_V1_LayoutNode? {
        if let encoded = object[unavailableNodeKey] {
            guard let text = encoded as? String, let data = Data(base64Encoded: text) else { return nil }
            return try? Scia_Settings_V1_LayoutNode(serializedBytes: data)
        }
        var node = Scia_Settings_V1_LayoutNode()
        if let part = object["part"] as? String {
            node.part = part
        } else if object["spacer"] != nil {
            node.spacer = true
        } else if let stack = object["stack"] as? [String: Any] {
            guard let read = self.stack(stack) else { return nil }
            node.stack = read
        } else if let grid = object["grid"] as? [String: Any] {
            guard let read = self.grid(grid) else { return nil }
            node.grid = read
        } else {
            return nil
        }
        if let key = object["key"] as? String { node.key = key }
        if let value = object["length"] {
            guard let length = length(value) else { return nil }
            node.length = length
        }
        if let value = object["padding"] {
            guard let sides = value as? [String: Any] else { return nil }
            var padding = Scia_Settings_V1_LayoutPadding()
            if let top = double(sides["top"]) { padding.top = top }
            if let leading = double(sides["leading"]) { padding.leading = leading }
            if let bottom = double(sides["bottom"]) { padding.bottom = bottom }
            if let trailing = double(sides["trailing"]) { padding.trailing = trailing }
            node.padding = padding
        }
        if let priority = int(object["priority"]) { node.priority = priority }
        if let excluded = bool(object["excludedFromAlignment"]) { node.excludedFromAlignment = excluded }
        if let span = int(object["rowSpan"]) { node.rowSpan = span }
        if let span = int(object["columnSpan"]) { node.columnSpan = span }
        if let visibility = object["visibility"] as? String { node.visibility = visibility }
        if let hidden = bool(object["hidden"]) { node.hidden = hidden }
        if let singleLine = bool(object["singleLine"]) { node.singleLine = singleLine }
        if let value = object["lineLimit"] {
            guard let limit = lineLimit(value) else { return nil }
            node.lineLimit = limit
        }
        if let value = object["inlineGap"] {
            guard let gap = spacing(value) else { return nil }
            node.inlineGap = gap
        }
        if let value = object["leading"] {
            guard let children = nodes(value) else { return nil }
            node.leading = children
        }
        if let value = object["trailing"] {
            guard let children = nodes(value) else { return nil }
            node.trailing = children
        }
        return node
    }

    private static func nodes(_ value: Any) -> [Scia_Settings_V1_LayoutNode]? {
        guard let objects = value as? [[String: Any]] else { return nil }
        var result: [Scia_Settings_V1_LayoutNode] = []
        for object in objects {
            guard let node = node(object) else { return nil }
            result.append(node)
        }
        return result
    }

    private static func stack(_ object: [String: Any]) -> Scia_Settings_V1_LayoutStack? {
        guard let children = object["children"].flatMap(nodes) else { return nil }
        var stack = Scia_Settings_V1_LayoutStack()
        stack.children = children
        if let axis = object["axis"] as? String { stack.axis = axis }
        if let alignment = object["alignment"] as? String { stack.alignment = alignment }
        if let justify = object["justify"] as? String { stack.justify = justify }
        if let value = object["gap"] {
            guard let gap = spacing(value) else { return nil }
            stack.gap = gap
        }
        if let value = object["overflow"] {
            guard let overflow = overflow(value) else { return nil }
            stack.overflow = overflow
        }
        return stack
    }

    private static func grid(_ object: [String: Any]) -> Scia_Settings_V1_LayoutGrid? {
        guard let children = object["children"].flatMap(nodes) else { return nil }
        var grid = Scia_Settings_V1_LayoutGrid()
        grid.children = children
        grid.kindFollowsParent = bool(object["kindFollowsParent"]) ?? false
        if let value = object["columns"] {
            guard let values = value as? [Any] else { return nil }
            var columns = Scia_Settings_V1_LayoutColumns()
            for value in values {
                guard let length = length(value) else { return nil }
                columns.lengths.append(length)
            }
            grid.columns = columns
        }
        if let alignment = object["alignment"] as? String { grid.alignment = alignment }
        if let value = object["columnGap"] {
            guard let gap = spacing(value) else { return nil }
            grid.columnGap = gap
        }
        if let value = object["rowGap"] {
            guard let gap = spacing(value) else { return nil }
            grid.rowGap = gap
        }
        if let value = object["overflow"] {
            guard let overflow = overflow(value) else { return nil }
            grid.overflow = overflow
        }
        return grid
    }

    private static func lineLimit(_ value: Any) -> Scia_Settings_V1_LayoutLineLimit? {
        guard let object = value as? [String: Any] else { return nil }
        var limit = Scia_Settings_V1_LayoutLineLimit()
        if let threshold = int(object["threshold"]) { limit.threshold = threshold }
        if let truncated = int(object["truncated"]) { limit.truncated = truncated }
        if let ending = object["ending"] as? String { limit.ending = ending }
        if let characters = int(object["maximumCharacters"]) { limit.maximumCharacters = characters }
        if let ending = object["characterEnding"] as? String { limit.characterEnding = ending }
        if let width = double(object["fadeWidth"]) { limit.fadeWidth = width }
        return limit
    }

    private static func length(_ value: Any) -> Scia_Settings_V1_LayoutLength? {
        var length = Scia_Settings_V1_LayoutLength()
        if let keyword = value as? String {
            length.keyword = keyword
        } else if let object = value as? [String: Any], let fixed = double(object["fixed"]) {
            length.fixed = fixed
        } else {
            return nil
        }
        return length
    }

    private static func spacing(_ value: Any) -> Scia_Settings_V1_LayoutSpacing? {
        var spacing = Scia_Settings_V1_LayoutSpacing()
        if let keyword = value as? String {
            spacing.keyword = keyword
        } else if let object = value as? [String: Any], let level = int(object["level"]) {
            spacing.level = level
        } else if let object = value as? [String: Any], let length = double(object["length"]) {
            spacing.length = length
        } else {
            return nil
        }
        return spacing
    }

    private static func overflow(_ value: Any) -> Scia_Settings_V1_LayoutOverflow? {
        var overflow = Scia_Settings_V1_LayoutOverflow()
        if let keyword = value as? String {
            overflow.keyword = keyword
        } else if let object = value as? [String: Any], let fade = double(object["fade"]) {
            overflow.fade = fade
        } else {
            return nil
        }
        return overflow
    }

    private static func isBool(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func bool(_ value: Any?) -> Bool? {
        isBool(value) ? (value as? NSNumber)?.boolValue : nil
    }

    private static func int(_ value: Any?) -> Int32? {
        guard !isBool(value), let number = value as? NSNumber else { return nil }
        let double = number.doubleValue
        guard double.rounded() == double, let int = Int32(exactly: double) else { return nil }
        return int
    }

    private static func double(_ value: Any?) -> Double? {
        guard !isBool(value), let number = value as? NSNumber else { return nil }
        return number.doubleValue
    }

    // MARK: 知らないフィールドを移す

    /// 前に保存していたレイアウトの、このバージョンが知らないフィールドを、新しいレイアウトの、対応する部品とコンテナに移す。
    /// 移す先がすでに知らないフィールドを持っていれば、両方を残し、同じ番号のフィールドは`old`のものを後ろに置いて優先させる。
    /// 部品は種類の名前、コンテナと空白はIDで、同じものとみなす。どちらもレイアウトの中で重ならない。
    static func carryUnknownFields(into file: inout Scia_Settings_V1_LayoutFile, from old: Scia_Settings_V1_LayoutFile) {
        file.unknownFields = merged(file.unknownFields, old.unknownFields)
        var olds: [String: Scia_Settings_V1_LayoutNode] = [:]
        func collect(_ node: Scia_Settings_V1_LayoutNode) {
            if let identity = identity(of: node) { olds[identity] = node }
            (node.stack.children + node.grid.children + node.leading + node.trailing).forEach(collect)
        }
        collect(old.root)
        func carry(_ node: inout Scia_Settings_V1_LayoutNode) {
            if let identity = identity(of: node), let old = olds[identity] {
                node.unknownFields = merged(node.unknownFields, old.unknownFields)
                if node.hasStack, old.hasStack { carryStack(&node.stack, from: old.stack) }
                if node.hasGrid, old.hasGrid { carryGrid(&node.grid, from: old.grid) }
                if node.hasLength, old.hasLength { node.length.unknownFields = merged(node.length.unknownFields, old.length.unknownFields) }
                if node.hasPadding, old.hasPadding { node.padding.unknownFields = merged(node.padding.unknownFields, old.padding.unknownFields) }
                if node.hasLineLimit, old.hasLineLimit { node.lineLimit.unknownFields = merged(node.lineLimit.unknownFields, old.lineLimit.unknownFields) }
                if node.hasInlineGap, old.hasInlineGap { node.inlineGap.unknownFields = merged(node.inlineGap.unknownFields, old.inlineGap.unknownFields) }
            }
            for index in node.stack.children.indices { carry(&node.stack.children[index]) }
            for index in node.grid.children.indices { carry(&node.grid.children[index]) }
            for index in node.leading.indices { carry(&node.leading[index]) }
            for index in node.trailing.indices { carry(&node.trailing[index]) }
        }
        carry(&file.root)
    }

    private static func carryStack(_ stack: inout Scia_Settings_V1_LayoutStack, from old: Scia_Settings_V1_LayoutStack) {
        stack.unknownFields = merged(stack.unknownFields, old.unknownFields)
        if stack.hasGap, old.hasGap { stack.gap.unknownFields = merged(stack.gap.unknownFields, old.gap.unknownFields) }
        if stack.hasOverflow, old.hasOverflow { stack.overflow.unknownFields = merged(stack.overflow.unknownFields, old.overflow.unknownFields) }
    }

    private static func carryGrid(_ grid: inout Scia_Settings_V1_LayoutGrid, from old: Scia_Settings_V1_LayoutGrid) {
        grid.unknownFields = merged(grid.unknownFields, old.unknownFields)
        if grid.hasColumns, old.hasColumns {
            grid.columns.unknownFields = merged(grid.columns.unknownFields, old.columns.unknownFields)
            for index in grid.columns.lengths.indices where old.columns.lengths.indices.contains(index) {
                grid.columns.lengths[index].unknownFields = merged(grid.columns.lengths[index].unknownFields, old.columns.lengths[index].unknownFields)
            }
        }
        if grid.hasColumnGap, old.hasColumnGap { grid.columnGap.unknownFields = merged(grid.columnGap.unknownFields, old.columnGap.unknownFields) }
        if grid.hasRowGap, old.hasRowGap { grid.rowGap.unknownFields = merged(grid.rowGap.unknownFields, old.rowGap.unknownFields) }
        if grid.hasOverflow, old.hasOverflow { grid.overflow.unknownFields = merged(grid.overflow.unknownFields, old.overflow.unknownFields) }
    }

    /// 2つの知らないフィールドを合わせる。同じ番号のフィールドは、読むときに後ろが優先されるので、`second`を後ろに置く。
    private static func merged(_ first: UnknownStorage, _ second: UnknownStorage) -> UnknownStorage {
        guard !first.data.isEmpty else { return second }
        guard !second.data.isEmpty, first != second else { return first }
        return (try? Scia_Settings_V1_Empty(serializedBytes: first.data + second.data))?.unknownFields ?? second
    }

    /// レイアウトのどこかに、このバージョンが知らないフィールドがあるか。
    static func hasUnknownFields(_ file: Scia_Settings_V1_LayoutFile) -> Bool {
        func hasUnknown(_ node: Scia_Settings_V1_LayoutNode) -> Bool {
            let parts: [UnknownStorage] = [
                node.unknownFields, node.stack.unknownFields, node.stack.gap.unknownFields, node.stack.overflow.unknownFields,
                node.grid.unknownFields, node.grid.columns.unknownFields, node.grid.columnGap.unknownFields, node.grid.rowGap.unknownFields,
                node.grid.overflow.unknownFields, node.length.unknownFields, node.padding.unknownFields, node.lineLimit.unknownFields, node.inlineGap.unknownFields,
            ] + node.grid.columns.lengths.map(\.unknownFields)
            return parts.contains { !$0.data.isEmpty } || (node.stack.children + node.grid.children + node.leading + node.trailing).contains(where: hasUnknown)
        }
        return !file.unknownFields.data.isEmpty || hasUnknown(file.root)
    }

    private static func identity(of node: Scia_Settings_V1_LayoutNode) -> String? {
        if !node.part.isEmpty { return "part:\(node.part)" }
        if !node.key.isEmpty { return "key:\(node.key)" }
        return nil
    }
}
