import Foundation
import SwiftProtobuf
import Testing
import SciaTesting
@testable import SciaCore

/// 設定の保存先（docs/settings-storage.md）。新しいバージョンが保存したものを、このバージョンが読んで別の値を変えても、知らないものが残る。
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

    /// 番号111の、このバージョンが知らないフィールドを足す。新しいバージョンが足したフィールドの代わり。
    private func addingUnknownField<M: SwiftProtobuf.Message>(_ message: M) throws -> M {
        var data: Data = try message.serializedBytes()
        data.append(contentsOf: [0xF8, 0x06, 0x2A])
        return try M(serializedBytes: data)
    }

    /// 前の版の保存先から読み、値を変えたときに保存先のドキュメントに書く。前の版のキーは消さない。
    @Test func readsLegacyKeysAndWritesDocumentOnChange() throws {
        let defaults = makeDefaults()
        let legacy = AppSettings(defaults: defaults)
        legacy.accentColor = .orange
        let presets = try document(in: defaults).presets
        // 前の版の保存の形（JSON）で保存し直し、ドキュメントを消して、前の版の端末を作る。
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

    /// 新しいバージョンが足したフィールド、キー、値の種類、選択肢を、別の値を変えても残す。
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

    /// 読めない保存先は上書きしない。値を変えても保存しない。
    @Test func doesNotOverwriteUnreadableDocument() throws {
        let defaults = makeDefaults()
        let broken = Data([0xFF, 0xFF, 0xFF])
        defaults.set(broken, forKey: SettingsDocumentStorage.key)

        let settings = AppSettings(defaults: defaults)
        settings.accentColor = .orange
        settings.autoTranslationLanguages = ["en"]

        #expect(defaults.data(forKey: SettingsDocumentStorage.key) == broken)
    }

    /// レイアウトを編集しても、編集した部品とコンテナの、このバージョンが知らないフィールドを残す。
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

    /// 新しいバージョンが足した選択肢が選ばれていれば、知らない値として扱い、ほかの選択肢を選び直すと置き換わる。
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

    /// 並びを戻すとき、知らないトークンは、戻す前の並びで前にある一番近い項目の後ろに、元の順のまま残す。その項目が戻した並びになければ先頭に置く。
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

    /// 知らないトークンを含むメニューの並びを「デフォルトに戻す」と、既定の並びに戻し、知らないトークンを残す。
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

    /// 新しいバージョンが足した種類のノードは、レイアウトを読んで編集し直しても、同じ位置に元の形のまま残り、外せない。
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

    /// 知らないノードを含むレイアウトを「デフォルトに戻す」と、親のレイアウトに戻し、知らないノードを、前にある一番近い知っているノードの後ろに残す。
    @Test func resettingLayoutKeepsUnknownNodeAfterNearestKnownNode() throws {
        let standard = LayoutStoredValue<PostLayoutPart>.standard
        // 最初の2つの子を入れ替え、知らないノードを、入れ替えた後ろの子（もとの最初の子）の後ろに置く。戻すと、知らないノードはもとの最初の子の後ろへ付いていく。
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

    /// 知っているノードの、このバージョンが読めない値（新しいバージョンが足した揃え方など）は、既定の値で読み、保存し直しても残す。
    /// レイアウトの全体を読めないものとして標準に戻すと、編集したときに、ほかの値まで消えるため。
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

    /// 読めない値を、親と同じ値に選び直しても、選んだ値を書いて読めない値を外す。親と同じ値は変えた値と見ないので、外さないと読めない値が残るため。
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

    /// branchごとの保存先は、初めて使うときに共有の保存先をコピーし、そのあとは共有の保存先を変えない。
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

    /// 知っているノードの中の知らないフィールドは、レイアウトを「デフォルトに戻す」ても、親のレイアウトの同じノードに残る。
    @Test func resettingLayoutKeepsUnknownFieldsOfKnownNodes() throws {
        let defaults = makeDefaults()
        var (_, _, document, file) = try savedStandardLayout(in: defaults)
        file.root = try addingUnknownField(file.root)
        document.presets.userPresets[0].values[PostLayoutPart.presetKey]?.layout = file
        SettingsDocumentStorage.save(document, to: defaults)

        AppSettings(defaults: defaults).resetPostLayout()

        #expect(try storedLayout(in: defaults).root.unknownFields == file.root.unknownFields)
    }

    /// 親のプリセットの読めない値は、子のプリセットでも読めない値として出し、子で選び直すと子の変えた値として書く。
    /// 子の画面には親の値の代わりに読んだ既定の値が出るので、同じ値を選んでも変えた値と見ず、親の読めない値に従い続けてしまうため。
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

    /// 親のプリセットを消すと、親の知らないノードと、親子が同じノードに持つ知らないフィールドを、子のレイアウトに残す。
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

    /// 並びの値の知らないフィールドは、並べ替えても残る。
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

    /// 知っている値でも、保存の形に知らないフィールドがあれば、知らない値として選び直せるように出す。
    @Test func valueWithUnknownFieldsIsUnavailable() throws {
        let defaults = makeDefaults()
        let writer = AppSettings(defaults: defaults)
        writer.linkBrowser = .external
        var document = try document(in: defaults)
        document.presets.userPresets[0].values["linkBrowser"] = try addingUnknownField(try #require(document.presets.userPresets[0].values["linkBrowser"]))
        SettingsDocumentStorage.save(document, to: defaults)

        #expect(AppSettings(defaults: defaults).hasUnavailableValue(.linkBrowser))
    }

    /// このバージョンが知らない組み込みのプリセットを使っているときに値を変えても、作るプリセットの親はその組み込みのプリセットのまま。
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

    /// ユーザーの表示のルールを空にしても、知らないフィールドは残す。画面の一覧には出さない。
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

    /// 知らないタブを含むタブの並びを最初の並びに戻しても、知らないタブを残す。
    @Test func resettingTabsKeepsUnavailableTabs() throws {
        let defaults = makeDefaults()
        let account = "me@example.social"
        let settings = AppSettings(defaults: defaults)
        settings.setTabLayout(MenuLayout<TabItem>(tokens: TabItem.defaultLayout.tokens + ["item:futureTab"]), for: account)

        settings.setTabLayout(TabItem.defaultLayout, for: account)

        #expect(try document(in: defaults).synced.tabLayouts[account]?.tokens.contains("item:futureTab") == true)
    }

    /// グリッドの最後の部品を外しても、知らないノードは残る。
    @Test func removingLastPartKeepsUnknownNode() throws {
        let unknown = try addingUnknownField(Scia_Settings_V1_LayoutNode())
        let unknownBytes: Data = try unknown.serializedBytes()
        let text = #"{"version": 2, "root": {"grid": {"columns": ["fit"], "children": [{"part": "body"}, {"unavailable": "\#(unknownBytes.base64EncodedString())"}]}}}"#
        let tree = try #require(LayoutStoredValue<PostLayoutPart>(text: text)).tree
        let removed = try #require(tree.removing(.part(.body)))
        #expect(PostLayoutTree.containsUnavailable(removed.root))
    }

    /// branchごとの保存先でアバターを外しても、共有の保存先のルールが使う画像は消さない。
    @Test func avatarUsedByOtherStorageIsKept() throws {
        let defaults = makeDefaults()
        let shared = AppSettings(defaults: defaults)
        shared.store.userDisplayRules = ["someone@example.social": UserDisplayRule(avatarFile: "abc")]
        let branch = AppSettings(defaults: defaults, settingsStorage: "feature#1")
        branch.store.userDisplayRules = [:]
        #expect(branch.store.isAvatarReferencedByOtherStorages("abc"))
        #expect(!shared.store.isAvatarReferencedByOtherStorages("abc"))
    }

    /// 知らない描き方のルールの絵文字は、選び直せるように一覧に出し、既定の描き方を選ぶとルールが外れる。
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
