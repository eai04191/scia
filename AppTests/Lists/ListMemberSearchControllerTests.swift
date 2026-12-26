import Foundation
@testable import Scia
import SciaCore
import SciaTesting
import Testing
import UIKit

/// リストに足す人を探すシートが、検索欄の文字をモデルへ渡すこと。渡された文字で探す決まりは`ListMemberSearchModelTests`で確かめる。
@MainActor
@Suite(.serialized, .failureState, .scratch)
struct ListMemberSearchControllerTests {
    private let sessions = TestAccountSessions()

    /// 変換の途中の文字では探さず、確定したら、変換の途中と同じ文字でも探す。ほかのウィンドウの検索欄に打った文字では探さない。
    @Test func confirmedTextOfOwnFieldIsSearched() async throws {
        let session = try sessions.make(transport: ScriptedTransport { _ in (200, Data("[]".utf8)) })
        let members = AccountListModel(kind: .listMembers(listID: "9"), session: session)
        let model = ListMemberSearchModel(members: members, session: session)
        let controller = ListMemberSearchController(model: model, settings: session.settings)
        let window = try Self.window(showing: controller)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            session.close()
        }
        try await waitUntil { window.descendants(of: UISearchTextField.self).first != nil }
        let field = try #require(window.descendants(of: UISearchTextField.self).first)
        field.becomeFirstResponder()

        field.insertText("鳥")
        #expect(model.query == "鳥")
        while field.hasText { field.deleteBackward() }
        #expect(model.query.isEmpty)

        let composing = ComposingField()
        field.superview?.addSubview(composing)
        composing.type("猫", isComposing: true)
        #expect(model.query.isEmpty)
        composing.type("猫", isComposing: false)
        #expect(model.query == "猫")

        ComposingField().type("犬", isComposing: false)
        #expect(model.query == "猫")
    }

    private static func window(showing viewController: UIViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }
}

/// 変換の途中かを外から決められる検索欄。本物の検索欄へ`setMarkedText`で入れた文字は、変換の途中ではないものとして届く回があり、結果が決まらない。
private final class ComposingField: UISearchTextField {
    private var isComposing = false

    override var markedTextRange: UITextRange? { isComposing ? UITextRange() : nil }

    /// 欄の文字を`text`に替え、変わったことを伝える。
    func type(_ text: String, isComposing: Bool) {
        self.text = text
        self.isComposing = isComposing
        NotificationCenter.default.post(name: UITextField.textDidChangeNotification, object: self)
    }
}
