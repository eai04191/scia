import Foundation
import SwiftProtobuf
import Testing
import SciaTesting
@testable import SciaCore

/// 設定の保存先（docs/settings-storage.md）。新しいバージョンが保存したものを、このバージョンが読んで別の値を変えても、未知のフィールドや値が保持される。
@Suite(.scratch)
@MainActor
struct SettingsStorageTests {
    private func makeDefaults(_ name: String = "SettingsStorageTests") -> UserDefaults {
        TestScratch.defaults(name)
    }

    private func document(in defaults: UserDefaults) throws -> Scia_Settings_V1_SettingsDocument {
        guard case .document(let document, _) = SettingsDocumentStorage.load(from: defaults) else {
            throw StorageError.notReadable
        }
        return document
    }

    private enum StorageError: Error {
        case notReadable
    }

    /// このバージョンが知らないフィールド番号111を追加する。将来のバージョンで追加されたフィールドの代用。
    private func addingUnknownField<M: SwiftProtobuf.Message>(_ message: M) throws -> M {
        var data: Data = try message.serializedBytes()
        data.append(contentsOf: [0xF8, 0x06, 0x2A])
        return try M(serializedBytes: data)
    }

    /// 前のバージョンの保存先から読み込み、値を変更した際に新しい保存先ドキュメントへ書き込む。前のバージョンのキーは削除しない。
    @Test func readsLegacyKeysAndWritesDocumentOnChange() throws {
        let defaults = makeDefaults()
        let legacy = AppSettings(defaults: defaults)
        legacy.accentColor = .orange
        let presets = try document(in: defaults).presets
        // 前のバージョンの保存形式（JSON）で保存し直し、ドキュメントを削除して、移行前の端末状態を再現する。
        let json = try JSONSerialization.data(withJSONObject: [
            "userPresets": [["id": 1, "name": "家", "parent": ["builtIn": ["_0": "standard"]], "values": ["accentColor": ["text": ["_0": "orange"]]]]],
            "appPreset": ["user": ["_0": 1]],
            "accountPresets": [String: Any](),
            "nextUserID": Int(presets.nextUserID),
        ])
        defaults.removeObject(forKey: SettingsDocumentStorage.key)
        defaults.set(json, forKey: SettingsDocumentFields.LegacyKeys.presets)
        defaults.set(["en"], forKey: SettingsDocumentFields.LegacyKeys.autoTranslationLanguages)

        let settings = AppSettings(defaults: defaults)

        #expect(settings.accentColor == .orange)
        #expect(settings.autoTranslationLanguages == ["en"])
        #expect(defaults.object(forKey: SettingsDocumentStorage.key) == nil)
        settings.expandsXPosts = true
        let saved = try document(in: defaults)
        #expect(saved.device.autoTranslationLanguages == ["en"])
        #expect(AppSettings(defaults: defaults).accentColor == .orange)
        #expect(defaults.data(forKey: SettingsDocumentFields.LegacyKeys.presets) == json)
    }

    /// 将来のバージョンが追加したフィールド、キー、値型、選択肢を、別の設定を変更しても保持する。
    @Test func keepsUnknownDataWhenChangingAnotherValue() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.accentColor = .orange
        writer.setCustomEmojiDisplay(.still, of: CustomEmoji(shortcode: "known", url: URL(filePath: "/known.png"), staticUrl: URL(filePath: "/known.png"), domain: "example.social"))
        var document = try document(in: defaults)
        document = try addingUnknownField(document)
        document.synced = try addingUnknownField(document.synced)
        document.device.autoTranslationStrategy = "futureStrategy"
        document.synced.emojiSkinTone = 99
        let presetIndex = try #require(document.presets.userPresets.indices.first)
        document.presets.userPresets[presetIndex].values["futureKey"] = try addingUnknownField(Scia_Settings_V1_Value())
        var futureValue = Scia_Settings_V1_Value()
        futureValue.text = "futureChoice"
        document.presets.userPresets[presetIndex].values["linkBrowser"] = futureValue
        var futureRule = Scia_Settings_V1_CustomEmojiDisplayRule()
        futureRule.shortcode = "future"
        futureRule.domain = "example.social"
        futureRule.display = "futureDisplay"
        futureRule.url = "file:///future.png"
        futureRule.staticURL = "file:///future.png"
        document.synced.customEmojiDisplayRules.append(futureRule)
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        #expect(reader.emojiSkinTone == .none)
        #expect(reader.autoTranslationStrategy == .lowLatency)
        #expect(reader.customEmojiDisplayRules.map(\.id.shortcode) == ["known"])
        reader.expandsXPosts = true
        reader.autoTranslationExcludedHandles = ["someone@example.social"]
        reader.setCustomEmojiDisplay(.playsSlowly, of: CustomEmoji(shortcode: "known", url: URL(filePath: "/known.png"), staticUrl: URL(filePath: "/known.png"), domain: "example.social"))

        let saved = try self.document(in: defaults)
        #expect(saved.unknownFields == document.unknownFields)
        #expect(saved.synced.unknownFields == document.synced.unknownFields)
        #expect(saved.device.autoTranslationStrategy == "futureStrategy")
        #expect(saved.synced.emojiSkinTone == 99)
        let preset = try #require(saved.presets.userPresets.first)
        #expect(preset.values["futureKey"] == document.presets.userPresets[presetIndex].values["futureKey"])
        #expect(preset.values["linkBrowser"]?.text == "futureChoice")
        #expect(saved.synced.customEmojiDisplayRules.map(\.shortcode) == ["known", "future"])
        #expect(saved.synced.customEmojiDisplayRules.last?.display == "futureDisplay")
    }

    /// デコードできない破損した保存データは上書きしない。設定値を変更しても保存しない。
    @Test func doesNotOverwriteUnreadableDocument() throws {
        let defaults = makeDefaults()
        let broken = Data([0xFF, 0xFF, 0xFF])
        defaults.set(broken, forKey: SettingsDocumentStorage.key)

        let settings = AppSettings(defaults: defaults)
        settings.accentColor = .orange
        settings.autoTranslationLanguages = ["en"]

        #expect(defaults.data(forKey: SettingsDocumentStorage.key) == broken)
    }

    /// レイアウトを編集しても、編集対象のコンポーネントとコンテナにある未知のフィールドを保持する。
    @Test func keepsUnknownLayoutFieldsWhenEditingLayout() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.accentColor = .orange
        let id = writer.presetID
        let standard = LayoutStoredValue<PostLayoutPart>.standard
        try writer.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(standard.text), forKey: PostLayoutPart.presetKey, in: id)
        }
        var document = try document(in: defaults)
        let index = try #require(document.presets.userPresets.indices.first)
        guard case .layout(var file)? = document.presets.userPresets[index].values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        file.root = try addingUnknownField(file.root)
        let firstChild = try #require(file.root.grid.children.indices.first)
        file.root.grid.children[firstChild] = try addingUnknownField(file.root.grid.children[firstChild])
        var value = Scia_Settings_V1_Value()
        value.layout = file
        document.presets.userPresets[index].values[PostLayoutPart.presetKey] = value
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        let stored = try #require(reader.store.library.ownValue(forKey: PostLayoutPart.presetKey, in: id))
        guard case .text(let text) = stored, let edited = LayoutStoredValue<PostLayoutPart>(text: text) else {
            Issue.record("レイアウトが読めない")
            return
        }
        try reader.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(edited.text), forKey: PostLayoutPart.presetKey, in: id)
        }

        let saved = try self.document(in: defaults)
        guard case .layout(let savedFile)? = saved.presets.userPresets.first?.values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        #expect(savedFile.root.unknownFields == file.root.unknownFields)
        #expect(savedFile.root.grid.children.first?.unknownFields == file.root.grid.children[firstChild].unknownFields)
    }

    /// 将来のバージョンが追加した選択肢が選ばれている場合は未対応値として扱い、ほかの選択肢を選び直すと置き換わる。
    @Test func unavailableChoiceIsReportedUntilAnotherIsPicked() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.linkBrowser = .external
        writer.statusActions = ObjectActions(tokens: ["menu", "item:reply"], default: .standard)
        var document = try document(in: defaults)
        let index = try #require(document.presets.userPresets.indices.first)
        document.presets.userPresets[index].values["linkBrowser"]?.text = "futureBrowser"
        document.presets.userPresets[index].values["objectActions.status.tap"]?.text = "item:futureItem"
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        #expect(reader.hasUnavailableValue(.linkBrowser))
        #expect(reader.hasUnavailableValue(.tap, on: .statusActions))
        #expect(!reader.hasUnavailableValue(.longPress, on: .statusActions))
        reader.linkBrowser = .inApp
        #expect(!reader.hasUnavailableValue(.linkBrowser))
        #expect(try self.document(in: defaults).presets.userPresets.first?.values["linkBrowser"]?.text == "inApp")
    }

    /// 順序をリセットする際、未知のトークンはリセット前の並びで直前にある既知項目の後ろに、元の順序のまま残す。該当項目がリセット後の並びになければ先頭に置く。
    @Test(arguments: [
        (["item:c", "item:a", "item:b"], ["item:c", "item:x", "item:y", "item:z", "item:a", "item:b"]),
        (["item:b", "item:a", "item:c"], ["item:b", "item:a", "item:c", "item:x", "item:y", "item:z"]),
        (["item:a", "item:b"], ["item:x", "item:y", "item:z", "item:a", "item:b"]),
        (["item:a", "item:b", "hidden:c"], ["item:a", "item:b", "hidden:c", "item:x", "item:y", "item:z"]),
    ])
    func keepsUnavailableTokensAfterNearestKnownItem(base: [String], expected: [String]) {
        let known: Set<String> = ["item:a", "item:b", "item:c", "hidden:c"]
        let kept = UnavailableTokens.keeping(["item:a", "item:b", "item:c", "item:x", "item:y", "item:z"], in: base, isKnown: known.contains)
        #expect(kept == expected)
    }

    /// 未知のトークンを含むメニューの並びを「デフォルトの並びに戻す」と、既定の並びに戻しつつ未知のトークンを保持する。
    @Test func resettingMenuKeepsUnavailableTokens() throws {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        let tokens = StatusMenuItem.defaultLayout.tokens
        let anchor = try #require(tokens.first { $0.hasPrefix("item:") })
        var edited = tokens.filter { $0 != anchor }
        edited.append(anchor)
        edited.append("item:futureItem")
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.list(edited), forKey: "statusMenuLayout", for: .app)
        }

        settings.reset(SettingsPage.statusMenu)

        var expected = tokens
        expected.insert("item:futureItem", at: (expected.firstIndex(of: anchor) ?? 0) + 1)
        #expect(settings.store.library.ownValue(forKey: "statusMenuLayout", in: settings.presetID) == .list(expected))
    }

    /// 将来のバージョンが追加した種類のノードは、レイアウトを読み込んで編集しても、同じ位置に元の構造のまま残り、削除できない。
    @Test func keepsUnknownLayoutNodeThroughEditing() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.accentColor = .orange
        let id = writer.presetID
        try writer.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(LayoutStoredValue<PostLayoutPart>.standard.text), forKey: PostLayoutPart.presetKey, in: id)
        }
        var document = try document(in: defaults)
        let index = try #require(document.presets.userPresets.indices.first)
        guard case .layout(var file)? = document.presets.userPresets[index].values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        let unknown = try addingUnknownField(Scia_Settings_V1_LayoutNode())
        file.root.grid.children.insert(unknown, at: 1)
        var value = Scia_Settings_V1_Value()
        value.layout = file
        document.presets.userPresets[index].values[PostLayoutPart.presetKey] = value
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        guard case .text(let text)? = reader.store.library.ownValue(forKey: PostLayoutPart.presetKey, in: id),
              let stored = LayoutStoredValue<PostLayoutPart>(text: text) else {
            Issue.record("レイアウトが読めない")
            return
        }
        let unavailable = try #require(stored.tree.root.children.first { if case .unavailable = $0.id { true } else { false } })
        #expect(stored.tree.removing(unavailable.id) == nil)
        #expect(stored.tree.removing(stored.tree.root.id) == nil)
        try reader.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(stored.text), forKey: PostLayoutPart.presetKey, in: id)
        }

        guard case .layout(let saved)? = try self.document(in: defaults).presets.userPresets.first?.values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        #expect(saved.root.grid.children[1] == unknown)
    }

    /// 未知のノードを含むレイアウトを「“標準”に従う」にすると、親のレイアウトに戻しつつ、未知のノードを直前にある既知のノードの後ろに残す。
    @Test func resettingLayoutKeepsUnknownNodeAfterNearestKnownNode() throws {
        let standard = LayoutStoredValue<PostLayoutPart>.standard
        // 最初の2つの子要素を入れ替え、未知のノードを後ろ側（元は先頭だった子要素）の後ろに置く。リセットすると、未知のノードは元の先頭要素の後ろに移動する。
        var object = try #require(try JSONSerialization.jsonObject(with: Data(standard.text.utf8)) as? [String: Any])
        var root = try #require(object["root"] as? [String: Any])
        var grid = try #require(root["grid"] as? [String: Any])
        var children = try #require(grid["children"] as? [[String: Any]])
        children.swapAt(0, 1)
        let unknown = try addingUnknownField(Scia_Settings_V1_LayoutNode())
        let unknownBytes: Data = try unknown.serializedBytes()
        children.insert([LayoutFileCoding.unavailableNodeKey: unknownBytes.base64EncodedString()], at: 2)
        grid["children"] = children
        root["grid"] = grid
        object["root"] = root
        let edited = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let settings = AppSettings(defaults: makeDefaults())
        settings.accentColor = .orange
        let id = settings.presetID
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(edited), forKey: PostLayoutPart.presetKey, in: id)
        }

        settings.resetPostLayout()

        guard case .text(let text)? = settings.store.library.ownValue(forKey: PostLayoutPart.presetKey, in: id), let kept = LayoutStoredValue<PostLayoutPart>(text: text) else {
            Issue.record("知らないノードが残っていない")
            return
        }
        let firstRef = standard.tree.root.children.first?.ref
        #expect(kept.tree.root.children.first?.ref == firstRef)
        guard case .unavailable(_, let node) = kept.tree.root.children[1].id else {
            Issue.record("知らないノードが、前にあった子の後ろにない")
            return
        }
        #expect(node.object[LayoutFileCoding.unavailableNodeKey] as? String == unknownBytes.base64EncodedString())
    }

    /// 既知のノードにある未対応の値（将来のバージョンで追加された配置方法など）は、既定値として読み込みつつ、再保存しても元の値を保持する。
    /// レイアウト全体を未対応として標準に戻すと、編集時にほかの設定値まで消えてしまうため。
    @Test func keepsUnreadableLayoutValues() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.accentColor = .orange
        let id = writer.presetID
        try writer.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(LayoutStoredValue<PostLayoutPart>.standard.text), forKey: PostLayoutPart.presetKey, in: id)
        }
        var document = try document(in: defaults)
        let index = try #require(document.presets.userPresets.indices.first)
        guard case .layout(var file)? = document.presets.userPresets[index].values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        file.root.grid.alignment = "futureAlignment"
        file.root.grid.children[0].visibility = "futureVisibility"
        var value = Scia_Settings_V1_Value()
        value.layout = file
        document.presets.userPresets[index].values[PostLayoutPart.presetKey] = value
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        let tree = reader.layoutTree(PostLayoutPart.self)
        #expect(tree.root.box?.alignment == LayoutStoredValue<PostLayoutPart>.standard.tree.root.box?.alignment)
        #expect(tree.root.children.count == LayoutStoredValue<PostLayoutPart>.standard.tree.root.children.count)
        reader.setLayoutTree(tree)
        var saved = try self.document(in: defaults)
        guard case .layout(let kept)? = saved.presets.userPresets.first?.values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        #expect(kept.root.grid.alignment == "futureAlignment")
        #expect(kept.root.grid.children[0].visibility == "futureVisibility")

        let rootRef = try #require(tree.root.ref)
        reader.resetLayoutValues([LayoutValueRef(node: rootRef, field: .alignment)])
        saved = try self.document(in: defaults)
        guard case .layout(let reset)? = saved.presets.userPresets.first?.values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        #expect(reset.root.grid.alignment != "futureAlignment")
        #expect(reset.root.grid.children[0].visibility == "futureVisibility")
    }

    /// 未対応の値を親と同じ値に選び直した場合でも、選んだ値を明示的に書き込んで未対応の値を解消する。親と同じ値は変更とみなされないため、明示的に解除しないと未対応の値が残ってしまう。
    @Test func replacingUnreadableLayoutValueWithParentValueWritesIt() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.accentColor = .orange
        let id = writer.presetID
        try writer.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(LayoutStoredValue<PostLayoutPart>.standard.text), forKey: PostLayoutPart.presetKey, in: id)
        }
        var document = try document(in: defaults)
        let index = try #require(document.presets.userPresets.indices.first)
        guard case .layout(var file)? = document.presets.userPresets[index].values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        file.root.grid.alignment = "futureAlignment"
        file.root.grid.children[0].visibility = "futureVisibility"
        var value = Scia_Settings_V1_Value()
        value.layout = file
        document.presets.userPresets[index].values[PostLayoutPart.presetKey] = value
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        let tree = reader.layoutTree(PostLayoutPart.self)
        let alignment = LayoutValueRef(node: try #require(tree.root.ref), field: .alignment)
        #expect(reader.layoutUnavailableValues(PostLayoutPart.self).contains(alignment))
        reader.setLayoutTree(tree)
        reader.replaceUnavailableLayoutValues([alignment])

        #expect(!reader.layoutUnavailableValues(PostLayoutPart.self).contains(alignment))
        let saved = try self.document(in: defaults)
        guard case .layout(let kept)? = saved.presets.userPresets.first?.values[PostLayoutPart.presetKey]?.kind else {
            Issue.record("レイアウトの値が保存されていない")
            return
        }
        #expect(kept.root.grid.hasAlignment && kept.root.grid.alignment != "futureAlignment")
        #expect(AppSettings(defaults: defaults).layoutTree(PostLayoutPart.self).root.box?.alignment == tree.root.box?.alignment)
        #expect(kept.root.grid.children[0].visibility == "futureVisibility")
    }

    /// ブランチごとの保存先は、初回使用時に共有の保存先をコピーし、その後は共有の保存先に影響を与えない。
    @Test func branchStorageStartsFromSharedAndLeavesItAlone() throws {
        let defaults = makeDefaults()
        let shared = AppSettings(defaults: defaults)
        shared.accentColor = .orange
        let sharedData = defaults.data(forKey: SettingsDocumentStorage.key)

        let branch = AppSettings(defaults: defaults, settingsStorage: "feature#1")
        #expect(branch.accentColor == .orange)
        branch.accentColor = .green

        #expect(defaults.data(forKey: SettingsDocumentStorage.key) == sharedData)
        #expect(AppSettings(defaults: defaults).accentColor == .orange)
        #expect(AppSettings(defaults: defaults, settingsStorage: "feature#1").accentColor == .green)
        #expect(AppSettings(defaults: defaults, settingsStorage: "feature#2").accentColor == .orange)
    }

    /// 標準のレイアウトを保存したプリセットを作り、保存したレイアウトのメッセージを返す。
    private func savedStandardLayout(in defaults: UserDefaults) throws -> (settings: AppSettings, id: PresetID, document: Scia_Settings_V1_SettingsDocument, file: Scia_Settings_V1_LayoutFile) {
        let settings = AppSettings(defaults: defaults)
        settings.accentColor = .orange
        let id = settings.presetID
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            try library.setValue(.text(LayoutStoredValue<PostLayoutPart>.standard.text), forKey: PostLayoutPart.presetKey, in: id)
        }
        let document = try document(in: defaults)
        guard case .layout(let file)? = document.presets.userPresets.first?.values[PostLayoutPart.presetKey]?.kind else { throw StorageError.notReadable }
        return (settings, id, document, file)
    }

    private func storedLayout(in defaults: UserDefaults, preset index: Int = 0) throws -> Scia_Settings_V1_LayoutFile {
        guard case .layout(let file)? = try document(in: defaults).presets.userPresets[index].values[PostLayoutPart.presetKey]?.kind else { throw StorageError.notReadable }
        return file
    }

    /// 既知のノード内の未知のフィールドは、レイアウトをデフォルトに戻しても、親のレイアウトの同じノードに引き継がれて残る。
    @Test func resettingLayoutKeepsUnknownFieldsOfKnownNodes() throws {
        let defaults = makeDefaults()
        var (_, _, document, file) = try savedStandardLayout(in: defaults)
        file.root = try addingUnknownField(file.root)
        document.presets.userPresets[0].values[PostLayoutPart.presetKey]?.layout = file
        SettingsDocumentStorage.save(document, to: defaults)

        AppSettings(defaults: defaults).resetPostLayout()

        #expect(try storedLayout(in: defaults).root.unknownFields == file.root.unknownFields)
    }

    /// 親プリセットの未対応値は、子プリセットでも未対応値として扱い、子で選び直すと子独自の値として書き込む。
    /// 子の画面には親の値の代わりに既定値が表示されるため、同じ値を選んでも変更とみなされず、親の未対応値を継承し続けてしまうため。
    @Test func childPresetReplacesUnreadableValueInheritedFromParent() throws {
        let defaults = makeDefaults()
        var (settings, parent, document, file) = try savedStandardLayout(in: defaults)
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            let child = try library.create(parent: parent)
            try library.select(child, for: .app)
        }
        document = try self.document(in: defaults)
        file.root.grid.children[2].visibility = "futureVisibility"
        document.presets.userPresets[0].values[PostLayoutPart.presetKey]?.layout = file
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        #expect(reader.presetID != parent)
        let tree = reader.layoutTree(PostLayoutPart.self)
        let visibility = LayoutValueRef(node: try #require(tree.root.children[2].ref), field: .visibility)
        #expect(reader.layoutUnavailableValues(PostLayoutPart.self) == [visibility])

        reader.setLayoutTree(tree)
        reader.replaceUnavailableLayoutValues([visibility])

        #expect(reader.layoutUnavailableValues(PostLayoutPart.self).isEmpty)
        #expect(try storedLayout(in: defaults, preset: 0).root.grid.children[2].visibility == "futureVisibility")
        #expect(try storedLayout(in: defaults, preset: 1).root.grid.children[2].hasVisibility)
    }

    /// 親プリセットを削除する際、親が持つ未知のノードと、親子が同一ノードに持つ未知のフィールドを、子のレイアウトに引き継いで残す。
    @Test func deletingParentKeepsItsUnknownLayoutData() throws {
        let defaults = makeDefaults()
        var (settings, parent, document, file) = try savedStandardLayout(in: defaults)
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            let child = try library.create(parent: parent)
            try library.setValue(.text(LayoutStoredValue<PostLayoutPart>.standard.text), forKey: PostLayoutPart.presetKey, in: child)
        }
        document = try self.document(in: defaults)
        let unknownNode = try addingUnknownField(Scia_Settings_V1_LayoutNode())
        file.root = try addingUnknownField(file.root)
        file.root.grid.children.append(unknownNode)
        document.presets.userPresets[0].values[PostLayoutPart.presetKey]?.layout = file
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        try reader.store.tryUpdateLibrary { library throws(PresetError) in try library.delete(parent) }

        let childFile = try storedLayout(in: defaults)
        #expect(childFile.root.unknownFields == file.root.unknownFields)
        #expect(childFile.root.grid.children.contains(unknownNode))
    }

    /// トークン配列値に含まれる未知のフィールドは、並べ替えを行っても保持される。
    @Test func reorderingKeepsUnknownFieldsOfTokenList() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.statusMenuLayout = StatusMenuItem.defaultLayout
        var document = try document(in: defaults)
        let tokens = try addingUnknownField(try #require(document.presets.userPresets[0].values["statusMenuLayout"]?.tokens))
        document.presets.userPresets[0].values["statusMenuLayout"]?.tokens = tokens
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        var elements = reader.statusMenuLayout.elements
        elements.swapAt(0, 1)
        reader.statusMenuLayout = MenuLayout(elements: elements)

        #expect(try self.document(in: defaults).presets.userPresets[0].values["statusMenuLayout"]?.tokens.unknownFields == tokens.unknownFields)
    }

    /// 既知の値であっても、保存形式に未知のフィールドが含まれていれば、未対応値として選び直せるように表示する。
    @Test func valueWithUnknownFieldsIsUnavailable() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.linkBrowser = .external
        var document = try document(in: defaults)
        document.presets.userPresets[0].values["linkBrowser"] = try addingUnknownField(try #require(document.presets.userPresets[0].values["linkBrowser"]))
        SettingsDocumentStorage.save(document, to: defaults)

        #expect(AppSettings(defaults: defaults).hasUnavailableValue(.linkBrowser))
    }

    /// このバージョンが知らない組み込みプリセットを使用中に設定値を変更しても、新しく作られるプリセットの親はその組み込みプリセットのまま維持される。
    @Test func editingKeepsUnknownBuiltInParent() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.accentColor = .orange
        var document = try document(in: defaults)
        document.presets.appPreset.builtIn = "futurePreset"
        document.presets.appPreset.userID = 0
        SettingsDocumentStorage.save(document, to: defaults)

        AppSettings(defaults: defaults).expandsXPosts = true

        let saved = try self.document(in: defaults)
        let created = try #require(saved.presets.userPresets.last)
        #expect(created.parent.builtIn == "futurePreset")
        #expect(saved.presets.appPreset.userID == created.id)
    }

    /// ユーザーの表示ルールを空にしても、未知のフィールドは保持する。ただし画面の一覧には表示しない。
    @Test func clearingUserDisplayRuleKeepsUnknownFields() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.store.userDisplayRules = ["someone@example.social": UserDisplayRule(name: "名前")]
        var document = try document(in: defaults)
        let rule = try addingUnknownField(try #require(document.synced.userDisplayRules["someone@example.social"]))
        document.synced.userDisplayRules["someone@example.social"] = rule
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        reader.store.userDisplayRules["someone@example.social"] = nil

        #expect(try self.document(in: defaults).synced.userDisplayRules["someone@example.social"]?.unknownFields == rule.unknownFields)
        #expect(AppSettings(defaults: defaults).store.userDisplayRules.isEmpty)
    }

    /// 未知のタブを含むタブ並びを初期配置に戻しても、未知のタブは保持する。
    @Test func resettingTabsKeepsUnavailableTabs() throws {
        let defaults = makeDefaults()
        let account = "me@example.social"
        let settings = AppSettings(defaults: defaults)
        settings.setTabLayout(MenuLayout<TabItem>(tokens: TabItem.defaultLayout.tokens + ["item:futureTab"]), for: account)

        settings.setTabLayout(TabItem.defaultLayout, for: account)

        #expect(try document(in: defaults).synced.tabLayouts[account]?.tokens.contains("item:futureTab") == true)
    }

    /// グリッドの最後のコンポーネントを削除しても、未知のノードは残る。
    @Test func removingLastPartKeepsUnknownNode() throws {
        let unknown = try addingUnknownField(Scia_Settings_V1_LayoutNode())
        let unknownBytes: Data = try unknown.serializedBytes()
        let text = #"{"version": 2, "root": {"grid": {"columns": ["fit"], "children": [{"part": "body"}, {"unavailable": "\#(unknownBytes.base64EncodedString())"}]}}}"#
        let tree = try #require(LayoutStoredValue<PostLayoutPart>(text: text)).tree
        let removed = try #require(tree.removing(.part(.body)))
        #expect(PostLayoutTree.containsUnavailable(removed.root))
    }

    /// ブランチごとの保存先でアバターを削除しても、共有の保存先のルールが参照している画像は削除しない。
    @Test func avatarUsedByOtherStorageIsKept() throws {
        let defaults = makeDefaults()
        let shared = AppSettings(defaults: defaults)
        shared.store.userDisplayRules = ["someone@example.social": UserDisplayRule(avatarFile: "abc")]
        let branch = AppSettings(defaults: defaults, settingsStorage: "feature#1")
        branch.store.userDisplayRules = [:]
        #expect(branch.store.isAvatarReferencedByOtherStorages("abc"))
        #expect(!shared.store.isAvatarReferencedByOtherStorages("abc"))
    }

    /// 未知の表示方法ルールが設定された絵文字は、選び直せるように一覧に表示し、既定の表示方法を選ぶとルールが解除される。
    @Test(arguments: [CustomEmojiDisplay.plays, .still])
    func unavailableCustomEmojiDisplayCanBeRepicked(_ display: CustomEmojiDisplay) throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.accentColor = .orange
        var document = try document(in: defaults)
        var rule = Scia_Settings_V1_CustomEmojiDisplayRule()
        rule.shortcode = "future"
        rule.domain = "example.social"
        rule.display = "futureDisplay"
        rule.url = "file:///future.png"
        rule.staticURL = "file:///future.png"
        document.synced.customEmojiDisplayRules = [rule]
        SettingsDocumentStorage.save(document, to: defaults)

        let reader = AppSettings(defaults: defaults)
        let emoji = try #require(reader.unavailableCustomEmojiDisplays.first)
        #expect(emoji.shortcode == "future")
        reader.setCustomEmojiDisplay(display, of: emoji)

        #expect(reader.unavailableCustomEmojiDisplays.isEmpty)
        let saved = try self.document(in: defaults).synced.customEmojiDisplayRules
        #expect(saved.map(\.display) == (display == .plays ? [] : [display.rawValue]))
    }
}
