import Foundation
internal import SwiftProtobuf

/// プリセットの値と、保存の形の値（`Scia_Settings_V1_Value`）を行き来する（docs/settings-storage.md）。
enum SettingsValueCoding {
    /// 保存の形の値を読む。このバージョンが知らない種類の値はnil。
    /// レイアウトのキーの値は、レイアウトのファイルのJSONの文字列にする。レイアウトの値を読む側（`LayoutStoredValue`）は、その文字列を読むため。
    static func presetValue(_ value: Scia_Settings_V1_Value, forKey key: String) -> PresetValue? {
        guard let kind = value.kind else { return nil }
        return switch kind {
        case .boolValue(let bool): .bool(bool)
        case .number(let number): .number(number)
        case .text(let text): .text(text)
        case .tokens(let list): .list(list.tokens)
        case .none: .null
        case .layout(let file):
            LayeredLayoutValue.of(key).flatMap { layered in
                LayoutFileCoding.json(file, kind: layered.fileKind)
            }.map(PresetValue.text)
        }
    }

    /// プリセットの値を保存の形にする。レイアウトのキーの値は、レイアウトのファイルのJSONを読んでメッセージにし、
    /// 前に保存していた値（`previous`）の、このバージョンが知らないフィールドを、対応する部品やコンテナに移す。
    /// レイアウトのファイルとして読めない文字列はnil。
    static func storedValue(_ value: PresetValue, forKey key: String, previous: Scia_Settings_V1_Value?) -> Scia_Settings_V1_Value? {
        var stored = Scia_Settings_V1_Value()
        switch value {
        case .bool(let bool): stored.boolValue = bool
        case .number(let number): stored.number = number
        case .list(let list):
            // 前の並びの知らないフィールドを残すため、前のメッセージのトークンだけを変える。
            var tokens = if case .tokens(let previous)? = previous?.kind { previous } else { Scia_Settings_V1_TokenList() }
            tokens.tokens = list
            stored.tokens = tokens
        case .null: stored.none = Scia_Settings_V1_Empty()
        case .text(let text):
            guard LayeredLayoutValue.of(key) != nil else {
                stored.text = text
                return stored
            }
            guard var file = LayoutFileCoding.file(json: text) else { return nil }
            if case .layout(let old)? = previous?.kind {
                LayoutFileCoding.carryUnknownFields(into: &file, from: old)
            }
            stored.layout = file
        }
        return stored
    }
}
