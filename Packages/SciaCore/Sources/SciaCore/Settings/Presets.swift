import Foundation
internal import SwiftProtobuf

/// 作者が用意するプリセット。使う人は値を変えられない（docs/preset.md）。
public enum BuiltInPreset: String, CaseIterable, Codable, Sendable {
    /// アプリの既定値そのまま。
    case standard
    /// 余白と名前の行の文字を詰め、メディアを本文の右に小さく傾けずに並べ、アクションバーを置かないレイアウトにしてタップで開く。
    case compact

    public var title: String {
        switch self {
        case .standard: String(localized: "標準", bundle: .module)
        case .compact: String(localized: "コンパクト", bundle: .module)
        }
    }

    /// アプリの既定値から変える値。キーは`AppSettings`がプリセットに持つ値のキー（`AppSettings+Modified.swift`の行と画面からたどれることを、テストで確かめる）。
    /// gapの項目は個々に並べず、段の単位（`spacingUnit`）から決める。設定を読むたびに引くので、組み立てた辞書を持っておく。
    public var values: [String: PresetValue] {
        switch self {
        case .standard: Self.standardValues
        case .compact: Self.compactValues
        }
    }

    /// gapの段ごとの長さ。nilなら既定の段（`SpacingScale.Level.value()`）のまま。
    /// コンパクトは外側ほど強く詰め、部品の中は標準のまま詰めない。中まで詰めると、文字が縁や隣の文字に寄って読みにくくなるため。
    public var spacing: [SpacingScale.Level: Double]? {
        switch self {
        case .standard: nil
        case .compact: [.s1: 4, .s2: 6, .s3: 8, .s4: 10]
        }
    }

    private static let standardValues: [String: PresetValue] = [:]

    private static let compactValues = BuiltInPreset.compact.withSpacing([
        "appearanceValue.timeline.avatarSize": .number(32),
        "appearanceValue.timeline.mediaTallestAspectRatio": .number(1),
        "appearanceChoice.mediaArrangement": .text("besideBody"),
        "appearanceChoice.tiltsStackedPhotos": .bool(false),
        "postLayout": .text(AppSettings.storedText(of: .compact)),
        "objectActions.status.tap": .text("actionBar"),
        "objectActions.status.longPress": .text("item:openThread"),
    ])

    /// `values`に、gapの項目を段の単位から求めた値を足す。
    private func withSpacing(_ values: [String: PresetValue]) -> [String: PresetValue] {
        guard let spacing else { return values }
        var result = values
        for item in AppearanceCatalog.values + NotificationAppearanceCatalog.values {
            guard case .spacing(let level) = item.role else { continue }
            precondition(result[item.presetKey] == nil, "\(item.id)はgapの段で決めるので、個々に並べない")
            // 既定値と同じ段は持たない。プリセットの比較に、変えていない値が出るため。
            guard let value = spacing[level], value != item.defaultValue else { continue }
            result[item.presetKey] = .number(value)
        }
        return result
    }
}

/// プリセットに持つ1つの値。設定の画面の1つの値を、保存できる形にしたもの。
public enum PresetValue: Codable, Hashable, Sendable {
    case bool(Bool)
    case number(Double)
    case text(String)
    case list([String])
    /// 値がないことを選んだもの。「アカウント設定に従う」のように、ないことが選択肢の1つになる項目で使う。
    /// 項目を持たない（親に従う）こととは別。
    case null

    /// 保存の形に書ける値か。数でない値（NaNや無限）は`JSONEncoder`が書けず、ライブラリ全体を保存できなくなる。
    var isStorable: Bool {
        guard case .number(let number) = self else { return true }
        return number.isFinite
    }
}

/// プリセットを指す。
public enum PresetID: Codable, Hashable, Sendable {
    case builtIn(BuiltInPreset)
    /// 使う人のプリセット。番号は`PresetLibrary`が作った順に振り、使い回さない。
    case user(Int)

    /// ショートカットなどの外に残す、文字列の指し方。
    public var token: String {
        switch self {
        case .builtIn(let preset): "builtIn:\(preset.rawValue)"
        case .user(let number): "user:\(number)"
        }
    }

    public init?(token: String) {
        let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "builtIn":
            guard let preset = BuiltInPreset(rawValue: parts[1]) else { return nil }
            self = .builtIn(preset)
        case "user":
            guard let number = Int(parts[1]) else { return nil }
            self = .user(number)
        default:
            return nil
        }
    }
}

/// 使う人のプリセット。親から変えた項目だけを持つ。
public struct UserPreset: Codable, Hashable, Sendable {
    public let id: Int
    public var name: String
    public var parent: PresetID
    /// 変えた項目。値が親と同じでも、変えたものとして残す（docs/preset.md）。
    public var values: [String: PresetValue]
}

/// プリセットのどれを変えるか、どれを使うかを決める側。アプリと、プリセットを割り当てたアカウント。
public enum PresetScope: Hashable, Sendable {
    case app
    /// `Credential.handle`。
    case account(String)
}

public enum PresetError: Error, Equatable {
    /// 指したプリセットが削除されている。
    case presetNotFound
    /// 組み込みのプリセットは変えられない。
    case builtInIsReadOnly
    /// 数でない値（NaNや無限）。保存の形に書けない。
    case invalidValue
    /// 指したアカウントがログアウトしている。
    case accountNotFound
    /// ほかの使う人のプリセットが使っている名前。
    case nameTaken
}

/// プリセットと、アプリとアカウントが使うプリセット。値の重ね方は、アプリの既定値、組み込みのプリセット、使う人のプリセット（親から子へ）の順（docs/preset.md）。
/// 保存の形のメッセージを元にし、読み書きはそのメッセージに対して行う。このバージョンが知らないキー、値、フィールドを、保存し直しても残すため（docs/settings-storage.md）。
public struct PresetLibrary: Equatable, Sendable {
    private(set) var message: Scia_Settings_V1_PresetLibrary

    public init() {
        message = Scia_Settings_V1_PresetLibrary()
        message.nextUserID = 1
    }

    /// 保存の形から読む。どのプリセットも組み込みのプリセットへ行き着かない、指す先がない、などの形ならnil。
    init?(message: Scia_Settings_V1_PresetLibrary) {
        self.message = message
        guard isConsistent else { return nil }
    }

    /// Protocol Buffersに移行する前のバージョンが保存したJSONを読む。形が合わなければnil。
    init?(legacyJSON data: Data) {
        guard let legacy = try? JSONDecoder().decode(LegacyPresetLibrary.self, from: data) else { return nil }
        var message = Scia_Settings_V1_PresetLibrary()
        message.nextUserID = Int64(legacy.nextUserID)
        message.appPreset = Self.ref(legacy.appPreset)
        message.accountPresets = legacy.accountPresets.mapValues(Self.ref)
        message.userPresets = legacy.userPresets.map { preset in
            Scia_Settings_V1_UserPreset.with {
                $0.id = Int64(preset.id)
                $0.name = preset.name
                $0.parent = Self.ref(preset.parent)
                // 読めないレイアウトの文字列も、前のバージョンと同じく、文字列のまま持つ。
                $0.values = preset.values.reduce(into: [:]) { values, entry in
                    values[entry.key] = SettingsValueCoding.storedValue(entry.value, forKey: entry.key, previous: nil)
                        ?? Scia_Settings_V1_Value.with { value in if case .text(let text) = entry.value { value.text = text } }
                }
            }
        }
        self.init(message: message)
    }

    /// Protocol Buffersに移行する前のバージョンで保存したJSONの形式。
    private struct LegacyPresetLibrary: Decodable {
        let userPresets: [UserPreset]
        let appPreset: PresetID
        let accountPresets: [String: PresetID]
        let nextUserID: Int
    }

    // MARK: 読む

    /// 使う人のプリセット。作った順。
    public var userPresets: [UserPreset] {
        message.userPresets.map(snapshot)
    }

    public var appPreset: PresetID {
        Self.id(message.appPreset)
    }

    /// プリセットを割り当てたアカウント。キーは`Credential.handle`。割り当てていないアカウントは、アプリのプリセットに従う。
    public var accountPresets: [String: PresetID] {
        message.accountPresets.mapValues(Self.id)
    }

    public func userPreset(_ id: Int) -> UserPreset? {
        stored(id).map(snapshot)
    }

    public func contains(_ id: PresetID) -> Bool {
        switch id {
        case .builtIn: true
        case .user(let number): stored(number) != nil
        }
    }

    public func name(of id: PresetID) -> String? {
        switch id {
        case .builtIn(let preset): preset.title
        case .user(let number): stored(number)?.name
        }
    }

    /// アカウントが使うプリセット。割り当てがなければアプリのプリセット。
    public func preset(forAccount handle: String) -> PresetID {
        message.accountPresets[handle].map(Self.id) ?? appPreset
    }

    /// 割り当てがあるアカウントは、そのプリセット。
    public func preset(for scope: PresetScope) -> PresetID {
        switch scope {
        case .app: appPreset
        case .account(let handle): preset(forAccount: handle)
        }
    }

    /// プリセットが決めている値。どの層も値を持たなければ`nil`で、アプリの既定値を使う。
    public func value(forKey key: String, in id: PresetID) -> PresetValue? {
        if let layered = LayeredLayoutValue.of(key) {
            return layeredValue(layered, forKey: key, in: id)
        }
        var current = id
        while case .user(let number) = current {
            guard let preset = stored(number) else { return nil }
            if let value = preset.values[key] { return SettingsValueCoding.presetValue(value, forKey: key) }
            current = Self.id(preset.parent)
        }
        guard case .builtIn(let builtIn) = current else { return nil }
        return builtIn.values[key]
    }

    /// 子ごとの値に分けて受け継ぐレイアウトの参照する値。値を持つプリセットごとに、親の参照する値に重ねる（docs/post-layout.mdの「レイアウトの値の受け継ぎ」）。
    private func layeredValue(_ layered: LayeredLayoutValue, forKey key: String, in id: PresetID) -> PresetValue? {
        switch id {
        case .builtIn(let builtIn):
            return builtIn.values[key]
        case .user(let number):
            guard let preset = stored(number) else { return nil }
            let parent = layeredValue(layered, forKey: key, in: Self.id(preset.parent))
            guard let own = preset.values[key].flatMap({ SettingsValueCoding.presetValue($0, forKey: key) }) else { return parent }
            return layered.resolve(own, parent)
        }
    }

    /// そのプリセットが保存した値。親から受け継いだ値は含めない。
    public func ownValue(forKey key: String, in id: PresetID) -> PresetValue? {
        guard case .user(let number) = id else { return nil }
        return stored(number)?.values[key].flatMap { SettingsValueCoding.presetValue($0, forKey: key) }
    }

    /// 参照する値の保存形式に、このバージョンが知らないフィールドがあるか。あれば、知っている部分が読めても、知らない値として扱う（docs/settings-storage.md）。
    func readValueHasUnknownFields(forKey key: String, in id: PresetID) -> Bool {
        var current = id
        while case .user(let number) = current {
            guard let preset = stored(number) else { return false }
            if let value = preset.values[key] { return !value.unknownFields.data.isEmpty }
            current = Self.id(preset.parent)
        }
        return false
    }

    /// 保存したレイアウトのどこかに、このバージョンが知らないフィールドがあるか。
    func ownLayoutHasUnknownFields(forKey key: String, in id: PresetID) -> Bool {
        guard case .user(let number) = id, case .layout(let file)? = stored(number)?.values[key]?.kind else { return false }
        return LayoutFileCoding.hasUnknownFields(file)
    }

    /// そのプリセットが変えた項目か。値が親と同じでも、変えたものとして扱う。
    public func isModified(_ key: String, in id: PresetID) -> Bool {
        guard case .user(let number) = id else { return false }
        return stored(number)?.values[key] != nil
    }

    /// `id`の先祖（親から順に、組み込みのプリセットまで）。
    public func ancestors(of id: PresetID) -> [PresetID] {
        var result: [PresetID] = []
        var current = id
        while case .user(let number) = current, let preset = stored(number) {
            let parent = Self.id(preset.parent)
            result.append(parent)
            current = parent
        }
        return result
    }

    // MARK: 選ぶ

    public mutating func select(_ id: PresetID, for scope: PresetScope) throws(PresetError) {
        guard contains(id) else { throw .presetNotFound }
        switch scope {
        case .app: message.appPreset = Self.ref(id)
        case .account(let handle): message.accountPresets[handle] = Self.ref(id)
        }
    }

    /// アカウントの割り当てを外し、アプリのプリセットに従わせる。
    public mutating func unassign(account handle: String) {
        message.accountPresets[handle] = nil
    }

    /// ログアウトしたアカウントの割り当てを忘れる。
    public mutating func forgetAccount(_ handle: String) {
        message.accountPresets[handle] = nil
    }

    // MARK: 作る、変える、消す

    /// `parent`を親にしたプリセットを作る。名前を渡さなければ、親の名前に番号を付ける。
    @discardableResult
    public mutating func create(parent: PresetID, name: String? = nil) throws(PresetError) -> PresetID {
        guard let parentName = self.name(of: parent) else { throw .presetNotFound }
        if let name, isTaken(name, except: nil) { throw .nameTaken }
        return add(name: name ?? numberedName(from: parentName), parent: Self.ref(parent), values: [:])
    }

    /// 同じ親と同じ変えた項目を持つ別のプリセットを作る。名前は、元の名前に番号を付ける。
    @discardableResult
    public mutating func duplicate(_ id: PresetID) throws(PresetError) -> PresetID {
        switch id {
        case .builtIn(let builtIn):
            return add(name: numberedName(from: builtIn.title), parent: Self.ref(id), values: [:])
        case .user(let number):
            guard let source = stored(number) else { throw .presetNotFound }
            return add(name: numberedName(from: source.name), parent: source.parent, values: source.values)
        }
    }

    public mutating func rename(_ id: PresetID, to name: String) throws(PresetError) {
        if isTaken(name, except: id) { throw .nameTaken }
        try update(id) { $0.name = name }
    }

    /// 名前が、`except`以外のユーザープリセットに使われているか。組み込みのプリセットとは重なってもよい（docs/preset.md）。
    private func isTaken(_ name: String, except: PresetID?) -> Bool {
        message.userPresets.contains { $0.name == name && PresetID.user(Int($0.id)) != except }
    }

    /// `scope`が使うプリセットの値を変える。組み込みのプリセットを使っていたら、それを親にしたプリセットを作り、そのプリセットを使っていた側（割り当てていないアカウントならアプリ）をそちらに切り替えてから変える。
    /// - Returns: 値を変えたプリセット。
    @discardableResult
    public mutating func setValue(_ value: PresetValue, forKey key: String, for scope: PresetScope) throws(PresetError) -> PresetID {
        guard value.isStorable else { throw .invalidValue }
        let target = try editableTarget(for: scope)
        try setValue(value, forKey: key, in: target)
        return target
    }

    /// プリセットを選ぶ画面から開いた、使っていないプリセットの値を変える。
    public mutating func setValue(_ value: PresetValue, forKey key: String, in id: PresetID) throws(PresetError) {
        guard value.isStorable else { throw .invalidValue }
        guard case .user(let number) = id else { throw .builtInIsReadOnly }
        guard let previous = stored(number) else { throw .presetNotFound }
        guard let stored = SettingsValueCoding.storedValue(value, forKey: key, previous: previous.values[key]) else { throw .invalidValue }
        try update(id) { $0.values[key] = stored }
    }

    /// 変えたことを取り消し、親の値に従わせる。
    public mutating func resetValue(forKey key: String, in id: PresetID) throws(PresetError) {
        try update(id) { $0.values[key] = nil }
    }

    /// プリセットを消す。変えた項目は子に引き継ぎ（子も変えていればその値を残す）、子の親を消したプリセットの親に付け替える。
    /// 消したプリセットを使っていたアプリとアカウントは、その親に切り替える。
    /// このバージョンが知らないキーと値も、そのまま子に引き継ぐ。
    public mutating func delete(_ id: PresetID) throws(PresetError) {
        guard case .user(let number) = id else { throw .builtInIsReadOnly }
        guard let index = message.userPresets.firstIndex(where: { $0.id == Int64(number) }) else { throw .presetNotFound }
        // 子ごとの値に分けて受け継ぐレイアウトは、子が変えていない値を、削除したプリセットの参照する値から子に移す。子の表示を変えないため。
        let layeredKeys = message.userPresets[index].values.keys.compactMap { key in LayeredLayoutValue.of(key).map { (key, $0) } }
        let resolved = Dictionary(uniqueKeysWithValues: layeredKeys.map { ($0.0, value(forKey: $0.0, in: id)) })
        let removed = message.userPresets.remove(at: index)
        for childIndex in message.userPresets.indices where Self.id(message.userPresets[childIndex].parent) == id {
            for (key, layered) in layeredKeys {
                guard let childStored = message.userPresets[childIndex].values[key], let removedStored = removed.values[key],
                      let child = SettingsValueCoding.presetValue(childStored, forKey: key),
                      let own = SettingsValueCoding.presetValue(removedStored, forKey: key) else { continue }
                let merged = layered.mergeDeleted(child, own, resolved[key] ?? nil)
                var carried = SettingsValueCoding.storedValue(merged, forKey: key, previous: removedStored)
                if case .layout(let childFile) = childStored.kind, case .layout(var file)? = carried?.kind {
                    LayoutFileCoding.carryUnknownFields(into: &file, from: childFile)
                    carried?.layout = file
                }
                if let carried {
                    message.userPresets[childIndex].values[key] = carried
                }
            }
            message.userPresets[childIndex].values.merge(removed.values) { child, _ in child }
            message.userPresets[childIndex].parent = removed.parent
        }
        if appPreset == id { message.appPreset = removed.parent }
        for (handle, assigned) in message.accountPresets where Self.id(assigned) == id {
            message.accountPresets[handle] = removed.parent
        }
    }

    // MARK: 内側

    /// 割り当てていないアカウントは、アプリのプリセットを使っているので、アプリのプリセットを変える。
    mutating func editableTarget(for scope: PresetScope) throws(PresetError) -> PresetID {
        var owner = scope
        if case .account(let handle) = scope, message.accountPresets[handle] == nil {
            owner = .app
        }
        let current = preset(for: owner)
        guard case .builtIn = current else { return current }
        // このバージョンが知らない組み込みのプリセットを使っていれば、標準として読んでいても、作るプリセットの親はその指し方のままにする。
        let raw: Scia_Settings_V1_PresetRef? = switch owner {
        case .app: message.appPreset
        case .account(let handle): message.accountPresets[handle]
        }
        let created: PresetID
        if let raw, !raw.builtIn.isEmpty, BuiltInPreset(rawValue: raw.builtIn) == nil {
            created = add(name: numberedName(from: name(of: current) ?? ""), parent: raw, values: [:])
        } else {
            created = try create(parent: current)
        }
        try select(created, for: owner)
        return created
    }

    private func stored(_ number: Int) -> Scia_Settings_V1_UserPreset? {
        message.userPresets.first { $0.id == Int64(number) }
    }

    private func snapshot(_ preset: Scia_Settings_V1_UserPreset) -> UserPreset {
        UserPreset(
            id: Int(preset.id),
            name: preset.name,
            parent: Self.id(preset.parent),
            values: preset.values.reduce(into: [:]) { values, entry in
                values[entry.key] = SettingsValueCoding.presetValue(entry.value, forKey: entry.key)
            }
        )
    }

    private mutating func add(name: String, parent: Scia_Settings_V1_PresetRef, values: [String: Scia_Settings_V1_Value]) -> PresetID {
        let id = message.nextUserID
        message.nextUserID += 1
        message.userPresets.append(Scia_Settings_V1_UserPreset.with {
            $0.id = id
            $0.name = name
            $0.parent = parent
            $0.values = values
        })
        return .user(Int(id))
    }

    private mutating func update(_ id: PresetID, _ change: (inout Scia_Settings_V1_UserPreset) -> Void) throws(PresetError) {
        guard case .user(let number) = id else { throw .builtInIsReadOnly }
        guard let index = message.userPresets.firstIndex(where: { $0.id == Int64(number) }) else { throw .presetNotFound }
        change(&message.userPresets[index])
    }

    /// 「コンパクト 2」のように、使っていない最小の番号を付ける。
    private func numberedName(from base: String) -> String {
        let names = Set(message.userPresets.map(\.name))
        var number = 2
        while names.contains(PresetTexts.numberedName(base, number: number)) {
            number += 1
        }
        return PresetTexts.numberedName(base, number: number)
    }

    /// 保存の形のプリセットの指し方を読む。このバージョンが知らない組み込みのプリセットと指し方は、標準として読む。
    /// 保存の形は変えないので、そのプリセットを知っているバージョンでは、元のプリセットを指したまま読める。
    static func id(_ ref: Scia_Settings_V1_PresetRef) -> PresetID {
        if !ref.builtIn.isEmpty { return .builtIn(BuiltInPreset(rawValue: ref.builtIn) ?? .standard) }
        if ref.userID > 0 { return .user(Int(ref.userID)) }
        return .builtIn(.standard)
    }

    static func ref(_ id: PresetID) -> Scia_Settings_V1_PresetRef {
        switch id {
        case .builtIn(let preset): Scia_Settings_V1_PresetRef.with { $0.builtIn = preset.rawValue }
        case .user(let number): Scia_Settings_V1_PresetRef.with { $0.userID = Int64(number) }
        }
    }

    /// 保存した形が、どのプリセットも組み込みのプリセットへ行き着き、指す先がすべてあり、次の番号を振れるか。
    private var isConsistent: Bool {
        let ids = Set(message.userPresets.map(\.id))
        guard ids.count == message.userPresets.count, ids.allSatisfy({ $0 > 0 && $0 < message.nextUserID }), message.nextUserID < .max else { return false }
        for preset in message.userPresets {
            var visited: Set<Int64> = [preset.id]
            var current = Self.id(preset.parent)
            while case .user(let number) = current {
                guard ids.contains(Int64(number)), visited.insert(Int64(number)).inserted, let next = stored(number) else { return false }
                current = Self.id(next.parent)
            }
        }
        return ([appPreset] + Array(accountPresets.values)).allSatisfy(contains)
    }
}

public enum PresetTexts {
    public static let presetNotFound = String(localized: "プリセットが見つかりません", bundle: .module, comment: "ショートカットで、指したプリセットが削除されていたとき。")
    public static let accountNotFound = String(localized: "アカウントが見つかりません", bundle: .module, comment: "ショートカットで、指したアカウントがログアウトしていたとき。")

    /// 自動で作るプリセットと、複製したプリセットの名前。
    public static func numberedName(_ base: String, number: Int) -> String {
        "\(base) \(number)"
    }
}
