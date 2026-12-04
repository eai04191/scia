import Foundation

/// レイアウトの子の値のうち、このバージョンが読めない値（新しいバージョンが追加した配置方法や、拡張した範囲の値など）。
/// 読む前に取り分けて既定の値で読み、書くときに元の場所へ戻す（docs/settings-storage.md）。ユーザーがその値を変更するか親に従わせるまで、保存した形のまま残す。
/// 読めない値を含むレイアウトは、通常の読み込み方法では読めないので、そのときだけ取り分ける。
public struct LayoutUnavailableValues<Part: LayoutPart>: Hashable, Sendable {
    /// 子ごと、値ごとの、保存した形のJSONの値。値を1つだけ入れた配列にして書いたもの。
    private var values: [LayoutValueRef<Part>: Data] = [:]

    public init() {}

    public var refs: Set<LayoutValueRef<Part>> {
        Set(values.keys)
    }

    public var isEmpty: Bool {
        values.isEmpty
    }

    /// `refs`の値を外す。使う人がその値を変えたか、親に従わせたとき。
    func removing(_ refs: Set<LayoutValueRef<Part>>) -> Self {
        var result = self
        for ref in refs { result.values[ref] = nil }
        return result
    }

    /// `nodes`の子の値だけを残す。
    func keeping(nodes: Set<LayoutNodeRef<Part>>) -> Self {
        var result = self
        result.values = values.filter { nodes.contains($0.key.node) }
        return result
    }

    /// `other`の値を足す。同じ値は自分のものを残す。
    func merging(_ other: Self) -> Self {
        var result = self
        result.values.merge(other.values) { mine, _ in mine }
        return result
    }

    // MARK: 取り分ける

    /// ふだんの読み方で読めないレイアウトの文字列から、読めない値を取り分けた文字列と、取り分けた値。
    /// 取り分ける値がないか、取り分けても読めなければnil。
    static func separating(_ text: String) -> (text: String, values: Self)? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              var root = object["root"] as? [String: Any] else { return nil }
        var values = Self()
        values.separate(in: &root, isRoot: true)
        guard !values.isEmpty else { return nil }
        var sanitized = object
        sanitized["root"] = root
        guard let data = try? JSONSerialization.data(withJSONObject: sanitized, options: [.prettyPrinted, .sortedKeys]),
              case .success = PostLayoutFile.read(data, as: Part.self) else { return nil }
        return (String(decoding: data, as: UTF8.self), values)
    }

    private mutating func separate(in node: inout [String: Any], isRoot: Bool) {
        guard node[LayoutFileCoding.unavailableNodeKey] == nil else { return }
        if let ref = Self.ref(of: node) {
            for field in Self.fields(of: node, isRoot: isRoot) {
                guard let location = Self.location(of: field, in: node), let raw = Self.value(at: location, in: node), !Self.isReadable(raw, at: location) else { continue }
                values[LayoutValueRef(node: ref, field: field)] = Self.encode(raw)
                Self.remove(at: location, in: &node)
            }
        }
        for container in ["stack", "grid"] {
            guard var box = node[container] as? [String: Any], var children = box["children"] as? [[String: Any]] else { continue }
            for index in children.indices { separate(in: &children[index], isRoot: false) }
            box["children"] = children
            node[container] = box
        }
        for side in ["leading", "trailing"] {
            guard var children = node[side] as? [[String: Any]] else { continue }
            for index in children.indices { separate(in: &children[index], isRoot: false) }
            node[side] = children
        }
    }

    /// 1つの値だけを書いた、最小構成のレイアウトファイルが読み込めるか。
    private static func isReadable(_ raw: Any, at location: [String]) -> Bool {
        var node: [String: Any]
        if location.first == "stack" || location.first == "grid" {
            node = [location[0]: ["children": [Any]()]]
            setValue(raw, at: location, in: &node)
        } else {
            var child: [String: Any] = ["part": Part.allCases.first?.rawValue ?? ""]
            setValue(raw, at: location, in: &child)
            node = ["stack": ["children": [child]]]
        }
        var file: [String: Any] = ["version": PostLayoutFile.version, "root": node]
        if let kind = Part.fileKind { file["kind"] = kind }
        guard let data = try? JSONSerialization.data(withJSONObject: file) else { return false }
        if case .success = PostLayoutFile.read(data, as: Part.self) { return true }
        return false
    }

    // MARK: 戻す

    /// `text`の、書いていない値の場所に、取り分けた値を戻す。書いてある値は、使う人が変えた値なので戻さない。
    func restoring(into text: String) -> String {
        guard !values.isEmpty, let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              var root = object["root"] as? [String: Any] else { return text }
        restore(in: &root)
        var restored = object
        restored["root"] = root
        guard let data = try? JSONSerialization.data(withJSONObject: restored, options: [.prettyPrinted, .sortedKeys]) else { return text }
        return String(decoding: data, as: UTF8.self)
    }

    private func restore(in node: inout [String: Any]) {
        if let ref = Self.ref(of: node) {
            for (valueRef, data) in values where valueRef.node == ref {
                guard let location = Self.location(of: valueRef.field, in: node), Self.value(at: location, in: node) == nil, let raw = Self.decode(data) else { continue }
                Self.setValue(raw, at: location, in: &node)
            }
        }
        for container in ["stack", "grid"] {
            guard var box = node[container] as? [String: Any], var children = box["children"] as? [[String: Any]] else { continue }
            for index in children.indices { restore(in: &children[index]) }
            box["children"] = children
            node[container] = box
        }
        for side in ["leading", "trailing"] {
            guard var children = node[side] as? [[String: Any]] else { continue }
            for index in children.indices { restore(in: &children[index]) }
            node[side] = children
        }
    }

    // MARK: 値の場所

    /// 子要素を指す名前。パーツは種類の名前、コンテナとスペーサーはID。どちらもレイアウト内で重複しない。
    private static func ref(of node: [String: Any]) -> LayoutNodeRef<Part>? {
        if let name = node["part"] as? String { return Part(rawValue: name).map(LayoutNodeRef.part) }
        if let key = node["key"] as? String { return .key(key) }
        return nil
    }

    /// 子が書ける値。ルートは子としての値を書かない。
    private static func fields(of node: [String: Any], isRoot: Bool) -> [LayoutValueField] {
        let box: [LayoutValueField] = [.kind, .alignment, .justification, .columns, .gap, .rowGap, .overflow]
        let child: [LayoutValueField] = [
            .length, .paddingTop, .paddingLeading, .paddingBottom, .paddingTrailing, .priority, .excludedFromAlignment, .rowSpan, .columnSpan,
            .isHidden, .visibility, .isSingleLine, .lineThreshold, .truncatedLines, .truncationEnding, .maximumCharacters, .characterEnding, .lineFadeWidth, .inlineGap,
        ]
        return box + (isRoot ? [] : child)
    }

    /// レイアウトファイル内で、子オブジェクト内の該当値のパス（キーの配列）。その子要素が持たない値ならnil。
    static func location(of field: LayoutValueField, in node: [String: Any]) -> [String]? {
        let container = node["stack"] != nil ? "stack" : node["grid"] != nil ? "grid" : nil
        switch field {
        case .kind: return container == "stack" ? ["stack", "axis"] : nil
        case .alignment: return container.map { [$0, "alignment"] }
        case .justification: return container == "stack" ? ["stack", "justify"] : nil
        case .columns: return container == "grid" ? ["grid", "columns"] : nil
        case .gap: return container.map { [$0, $0 == "grid" ? "columnGap" : "gap"] }
        case .rowGap: return container == "grid" ? ["grid", "rowGap"] : nil
        case .overflow: return container.map { [$0, "overflow"] }
        case .length: return ["length"]
        case .paddingTop: return ["padding", "top"]
        case .paddingLeading: return ["padding", "leading"]
        case .paddingBottom: return ["padding", "bottom"]
        case .paddingTrailing: return ["padding", "trailing"]
        case .priority: return ["priority"]
        case .excludedFromAlignment: return ["excludedFromAlignment"]
        case .rowSpan: return ["rowSpan"]
        case .columnSpan: return ["columnSpan"]
        case .isHidden: return ["hidden"]
        case .visibility: return ["visibility"]
        case .isSingleLine: return ["singleLine"]
        case .lineThreshold: return ["lineLimit", "threshold"]
        case .truncatedLines: return ["lineLimit", "truncated"]
        case .truncationEnding: return ["lineLimit", "ending"]
        case .maximumCharacters: return ["lineLimit", "maximumCharacters"]
        case .characterEnding: return ["lineLimit", "characterEnding"]
        case .lineFadeWidth: return ["lineLimit", "fadeWidth"]
        case .inlineGap: return ["inlineGap"]
        }
    }

    private static func value(at location: [String], in node: [String: Any]) -> Any? {
        var current: Any? = node
        for key in location {
            current = (current as? [String: Any])?[key]
        }
        return current
    }

    private static func setValue(_ value: Any, at location: [String], in node: inout [String: Any]) {
        guard let key = location.first else { return }
        if location.count == 1 {
            node[key] = value
            return
        }
        var inner = node[key] as? [String: Any] ?? [:]
        setValue(value, at: Array(location.dropFirst()), in: &inner)
        node[key] = inner
    }

    private static func remove(at location: [String], in node: inout [String: Any]) {
        guard let key = location.first else { return }
        if location.count == 1 {
            node[key] = nil
            return
        }
        guard var inner = node[key] as? [String: Any] else { return }
        remove(at: Array(location.dropFirst()), in: &inner)
        node[key] = inner
    }

    private static func encode(_ raw: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: [raw], options: [.sortedKeys])) ?? Data()
    }

    private static func decode(_ data: Data) -> Any? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [Any])?.first
    }
}
