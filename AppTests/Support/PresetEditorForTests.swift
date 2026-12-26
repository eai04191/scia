import SciaCore
import SciaTesting
import SwiftUI
import Testing
import UIKit
@testable import Scia

/// 設定と同じくナビゲーションに載せた、自分で作ったプリセットの画面。ほかに、`takenName`の名前のプリセットがある。
@MainActor
struct PresetEditorForTests {
    nonisolated static let name = "夜"
    nonisolated static let takenName = "昼"

    let screen: UIViewController
    private let settings: AppSettings
    private let preset: PresetID
    private let navigation = Navigation()

    init() throws {
        let settings = AppSettings.isolated()
        try settings.store.tryUpdateLibrary { library throws(PresetError) in
            try library.create(parent: .builtIn(.standard), name: Self.takenName)
            try library.create(parent: .builtIn(.standard), name: Self.name)
        }
        let preset = PresetID.user(try #require(settings.store.library.userPresets.first(where: { $0.name == Self.name })).id)
        self.settings = settings
        self.preset = preset
        screen = UIHostingController(rootView: Root(navigation: navigation, settings: settings.editing(preset), preset: preset))
    }

    /// 確定した名前。
    var savedName: String? { settings.store.library.name(of: preset) }

    /// 名前の欄に打つ。まだ確定しない。キーボードから打つとUIKitが送る`editingChanged`は、テストで送る。
    func type(_ name: String) async throws {
        try await waitUntil { Self.field(in: screen) != nil }
        let field = try #require(Self.field(in: screen))
        field.text = name
        field.sendActions(for: .editingChanged)
    }

    /// 設定の別の画面をプッシュして、プリセットの画面を隠す。隠れるときに、打った名前を確定しようとする。
    func cover() async throws {
        let field = try #require(Self.field(in: screen))
        navigation.path = [.display]
        try await waitUntil { field.window == nil }
    }

    /// `screen`の中の、名前の欄。ほかの画面をプッシュして隠していても返す。
    static func field(in screen: UIViewController) -> GlyphLanguageTextField? {
        if let field = screen.viewIfLoaded?.descendants(of: GlyphLanguageTextField.self).first { return field }
        for child in screen.children {
            if let field = field(in: child) { return field }
        }
        return nil
    }

    @MainActor
    @Observable
    fileprivate final class Navigation {
        var path: [SettingsPage] = []
    }

    private struct Root: View {
        @Bindable var navigation: Navigation
        let settings: AppSettings
        let preset: PresetID

        var body: some View {
            NavigationStack(path: $navigation.path) {
                PresetEditorView(settings: settings, preset: preset) { _ in }
                    .navigationDestination(for: SettingsPage.self) { Text($0.title) }
            }
        }
    }
}
