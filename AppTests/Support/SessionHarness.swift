import Foundation
import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 画面一式を、テスト用の通信、保存先、ログイン済みのアカウントで作る。設定の保存先を`TestScratch`で作るので、使うスイートに`.scratch`を付ける。
@MainActor
final class SessionHarness {
    /// ログイン済みのアカウントの1つ目。
    let credential: Credential
    private let transport: ScriptedTransport
    private let defaults = TestScratch.defaults("SessionHarness")
    let registry: AccountRegistry
    let signedInAccounts: SignedInAccounts
    /// アプリの外のブラウザで開いたURL。
    private(set) var openedURLs: [URL] = []
    private let draftTasks = TaskScope()

    /// - Parameters:
    ///   - accounts: ログイン済みのアカウント。省くと1つ作る。
    ///   - tabs: タブの並び。既定の並びを変えても確かめるタブが変わらないよう、アプリの既定は使わない。
    init(accounts: [Credential]? = nil, tabs: [MenuLayout<TabItem>.Element] = [.item(.home, isVisible: true), .item(.notifications, isVisible: true), .more], transport: ScriptedTransport) throws {
        let accounts = try accounts ?? [Self.credential()]
        credential = try #require(accounts.first)
        self.transport = transport
        let registry = try AccountRegistry(storage: MemoryStorage(accounts), defaults: defaults)
        self.registry = registry
        signedInAccounts = SignedInAccounts(settings: AppDependencies.settings, registry: { registry }, transport: transport)
        for account in accounts {
            AppDependencies.settings.setTabLayout(MenuLayout(elements: tabs), for: account.handle)
        }
    }

    /// 作るたびに違うハンドルのアカウント。見ていたタブとタブの並びは、共有の設定にハンドルごとに残るため。
    static func credential() throws -> Credential {
        let name = "user\(UUID().uuidString.prefix(8))"
        return Credential(instance: try #require(URL(string: "https://example.social")), accessToken: "token", clientID: "client", clientSecret: "secret", accountID: name, username: name)
    }

    func makeSession(for credential: Credential, draft: ComposeModel<UIImage>? = nil, onReauthenticate: @escaping (SessionController, Credential) async -> Void = { _, _ in }) -> SessionController {
        SessionController(
            credential: credential,
            accountMenu: { UIMenu() },
            logOut: nil,
            accountManagement: AccountManagement(currentID: { credential.id }, canLogOut: false, switchTo: { _ in }, logOut: { _ in }, add: {}),
            draft: draft,
            draftTasks: draftTasks,
            transport: transport,
            connector: MessageQueueConnector(),
            http: HTTPClient(transport: transport),
            defaults: defaults,
            signedInAccounts: signedInAccounts,
            registry: { [registry] in registry },
            openExternally: { [weak self] in self?.openedURLs.append($0) },
            onReauthenticate: onReauthenticate
        )
    }

    /// 画面一式をウィンドウに出す。
    static func show(_ session: SessionController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = session.windowRootViewController
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }
}
