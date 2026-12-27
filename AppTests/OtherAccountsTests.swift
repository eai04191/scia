import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// 「別のアカウントで」のリアクションの絵文字ピッカーを、いつまで使い続けるかを確かめる。決まりはdocs/emoji-reaction.mdの「絵文字ピッカー」にある。
@MainActor
@Suite(.scratch, .failureState)
struct OtherAccountsTests {
    /// `me`のウィンドウと、そこから「別のアカウントで」操作する`other`。
    @MainActor
    private struct Fixture {
        let server = EmojiServer()
        let registry: AccountRegistry
        let accounts: OtherAccounts
        let other: OtherAccount
        let window: UIWindow
        let host = UIViewController()

        init() throws {
            let me = try OtherAccountsTests.credential("me")
            let credential = try OtherAccountsTests.credential("other")
            let registry = try AccountRegistry(storage: MemoryStorage([me, credential]), defaults: TestScratch.defaults("OtherAccountsTests"))
            let settings = AppSettings.isolated()
            let shared = SignedInAccounts(settings: settings, registry: { registry }, transport: server)
            let accounts = OtherAccounts(current: me, settings: settings, shared: shared, defaults: TestScratch.defaults("OtherAccountsTests.emojis"))
            self.registry = registry
            self.accounts = accounts
            other = try #require(accounts.account(id: credential.id))
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.rootViewController = host
            // 確かめるのはピッカーが使い続けられるかなので、UIKitの出し入れの動きを速めて待つ時間を減らす。
            window.layer.speed = 20
            window.makeKeyAndVisible()
        }

        /// `other`にログインし直し、トークンを替える。
        func logInAgain() throws {
            try registry.renew(OtherAccountsTests.credential("other", token: "new"))
        }

        /// ピッカーを開き、出し終えるまで待つ。前に開いたピッカーは、シートが消えたことを受け取るまで次のシートを出さないので、出るまで繰り返す。
        func openPicker(onChoose: @escaping (ReactionEmoji) -> Void = { _ in }) async throws {
            try await waitUntil {
                if host.presentedViewController == nil {
                    accounts.emojiReactionPicker(for: other).present(from: host, onChoose: onChoose)
                }
                return host.presentedViewController?.isBeingPresented == false
            }
        }

        func closePicker() async throws {
            try await #require(host.presentedViewController).dismissForTesting()
        }

        func close() {
            host.dismiss(animated: false)
            window.isHidden = true
        }
    }

    private static func credential(_ username: String, token: String = "token") throws -> Credential {
        Credential(instance: try #require(URL(string: "https://\(username).example")), accessToken: token, clientID: "client", clientSecret: "secret", accountID: username, username: username)
    }

    /// 読めたカスタム絵文字は、ピッカーを開き直しても使う。ログインし直したら、次に開いたときに再読み込みする。
    @Test func reactionPickerReadsEmojisAgainAfterLoggingInAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        try await fixture.openPicker()
        try await waitUntil { !fixture.server.emojiReads.isEmpty }
        try await fixture.closePicker()
        try await fixture.openPicker()
        try await fixture.closePicker()
        #expect(fixture.server.emojiReads == ["Bearer token"])

        try fixture.logInAgain()
        try await fixture.openPicker()

        try await waitUntil { fixture.server.emojiReads.count >= 2 }
        #expect(fixture.server.emojiReads == ["Bearer token", "Bearer new"])
    }

    /// ピッカーを出したままログインし直しても、選択した絵文字を受け取る。低い段のシートは後ろのメニューを操作できるので、そこからもう一度開こうとしても、出ているピッカーを使い続ける。
    /// 閉じたあとに開いたら、絵文字を再読み込みする。
    @Test func openReactionPickerKeepsWorkingAfterLoggingInAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        var chosen: [String] = []
        try await fixture.openPicker { chosen.append($0.name) }
        try await waitUntil { !fixture.server.emojiReads.isEmpty }

        try fixture.logInAgain()
        fixture.accounts.emojiReactionPicker(for: fixture.other).present(from: fixture.host) { _ in }
        let palette = try #require(fixture.host.presentedViewController?.view.descendants(of: EmojiPaletteView.self).first)
        palette.onSelect(.standard(StandardEmoji(emoji: "👍", name: "", keywords: [], version: "")))
        #expect(chosen == ["👍"])

        try await waitUntil { fixture.host.presentedViewController == nil }
        try await fixture.openPicker()
        try await waitUntil { fixture.server.emojiReads.count >= 2 }
        #expect(fixture.server.emojiReads == ["Bearer token", "Bearer new"])
    }
}

/// カスタム絵文字のリストを読んだリクエストを記録する。ほかのリクエストには、空のオブジェクトを返す。
private final class EmojiServer: HTTPTransport {
    private let reads = Mutex<[String?]>([])

    /// カスタム絵文字のリストを読んだリクエストの、`Authorization`の値。
    var emojiReads: [String?] { reads.withLock { $0 } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let readsEmojis = url.path() == "/api/v1/custom_emojis"
        if readsEmojis {
            reads.withLock { $0.append(request.value(forHTTPHeaderField: "Authorization")) }
        }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data((readsEmojis ? "[]" : "{}").utf8), response)
    }
}
