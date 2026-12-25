import Foundation
import Synchronization
import Testing
import SciaTesting
@testable import SciaCore

@Suite(.scratch)
@MainActor
struct SignedInAccountsModelTests {
    private final class MemoryStorage: CredentialStorage {
        private let items = Mutex<[Credential]>([])

        func loadAll() throws -> [Credential] { items.withLock { $0 } }

        func save(_ credential: Credential) throws {
            items.withLock { items in
                if let index = items.firstIndex(where: { $0.id == credential.id }) {
                    items[index] = credential
                } else {
                    items.append(credential)
                }
            }
        }

        func delete(id: Credential.ID) throws {
            items.withLock { $0.removeAll { $0.id == id } }
        }
    }

    private func credential(_ accountID: String, token: String = "token") throws -> Credential {
        Credential(
            instance: try #require(URL(string: "https://example.social")),
            accessToken: token,
            clientID: "client-id",
            clientSecret: "client-secret",
            accountID: accountID,
            username: "user\(accountID)"
        )
    }

    private func account(_ id: String) -> Account {
        Account(id: id, username: "user\(id)", acct: "user\(id)", displayName: "User \(id)", avatar: nil)
    }

    /// 401が返ったアカウントだけをログアウトされたとし、ログインし直してトークンが替わったら、再読み込みしてログアウトされていないことにする。
    @Test func loggedOutUntilLoggedInAgain() async throws {
        let registry = try AccountRegistry(storage: MemoryStorage(), defaults: TestScratch.defaults("net.mizle.scia.tests"))
        try registry.add(try credential("1"))
        try registry.add(try credential("2", token: "old"))
        registry.select(try credential("1").id)
        let model = SignedInAccountsModel(
            registry: registry,
            currentID: registry.current?.id,
            settings: AppSettings(defaults: TestScratch.defaults("SignedInAccountsModelTests")),
            tasks: TaskScope(),
            loadProfile: { [self] credential in
                let profile = account(credential.accountID)
                return {
                    guard credential.accessToken != "old" else { throw MastodonAPIError(statusCode: 401, message: "") }
                    return profile
                }
            },
            logIn: { credential in
                _ = try? registry.renew(Credential(
                    instance: credential.instance, accessToken: "new", clientID: credential.clientID,
                    clientSecret: credential.clientSecret, accountID: credential.accountID, username: credential.username
                ))
            }
        )

        model.reload()
        try await waitUntil { model.rows.first?.display != nil && model.rows.last?.isLoggedOut == true }
        #expect(model.rows.map(\.isCurrent) == [true, false])
        #expect(model.rows.last?.display == nil)

        model.logIn(try credential("2").id)
        try await waitUntil { model.rows.last?.display != nil }
        #expect(model.rows.last?.isLoggedOut == false)
        #expect(registry.current?.accountID == "1")
    }

    /// 401でない失敗では、ログアウトされたとせず、前に読めたプロフィールを出したままにする。
    @Test func otherFailureKeepsLoadedProfile() async throws {
        let registry = try AccountRegistry(storage: MemoryStorage(), defaults: TestScratch.defaults("net.mizle.scia.tests"))
        try registry.add(try credential("1"))
        let fails = Mutex(false)
        let attempts = Mutex(0)
        let tasks = TaskScope()
        let model = SignedInAccountsModel(
            registry: registry,
            currentID: registry.current?.id,
            settings: AppSettings(defaults: TestScratch.defaults("SignedInAccountsModelTests")),
            tasks: tasks,
            loadProfile: { [self] credential in
                let profile = account(credential.accountID)
                return {
                    attempts.withLock { $0 += 1 }
                    if fails.withLock({ $0 }) { throw MastodonAPIError(statusCode: 502, message: "") }
                    return profile
                }
            },
            logIn: { _ in }
        )

        model.reload()
        try await waitUntil { model.rows.first?.display != nil }
        fails.withLock { $0 = true }
        model.reload()
        try await waitUntil { attempts.withLock { $0 } >= 2 }
        try await waitUntil { tasks.runningCount == 0 }

        #expect(model.rows.first?.name == "User 1")
        #expect(model.rows.first?.isLoggedOut == false)
    }

    private func alice(on server: String) throws -> Credential {
        Credential(instance: try #require(URL(string: "https://\(server)")), accessToken: "token", clientID: "client-id", clientSecret: "client-secret", accountID: "1", username: "alice")
    }

    /// 「表示をカスタマイズ」で変えた名前とアバターは、変えた人の行にだけ出す。ほかのサーバーでログインしている、同じ名前の別の人の行には出さない。
    @Test func rowShowsCustomizedDisplayOfItsAccount() async throws {
        let settings = AppSettings(
            store: SettingsStore(defaults: TestScratch.defaults("customized"), userDisplayImageDirectory: TestScratch.url("customized")),
            target: .scope(.app)
        )
        let registry = try AccountRegistry(storage: MemoryStorage(), defaults: TestScratch.defaults("customized-registry"))
        let accounts = [try alice(on: "a.example"), try alice(on: "b.example")]
        for account in accounts {
            try registry.add(account)
            settings.forAccount(account.handle).setUserDisplayDomain(account.server)
        }
        let image = try #require(URL(string: "https://media.example/cat.png"))
        let profile = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice :cat:", avatar: image, emojis: [CustomEmoji(shortcode: "cat", url: image, staticUrl: image)])
        let model = SignedInAccountsModel(
            registry: registry,
            currentID: accounts[0].id,
            settings: settings.forAccount(accounts[0].handle),
            tasks: TaskScope(),
            loadProfile: { _ in { profile } },
            logIn: { _ in }
        )
        model.reload()
        try await waitUntil { model.rows.allSatisfy { $0.display != nil } }
        #expect(model.rows.map(\.name) == ["Alice :cat:", "Alice :cat:"])
        // 名前の絵文字は、行のアカウントのサーバーのものとする。
        #expect(model.rows.map { $0.emojis.map(\.domain) } == [["a.example"], ["b.example"]])

        let other = settings.forAccount(accounts[1].handle)
        try other.userDisplays.save(UserDisplayRule(name: "仕事用"), for: profile, in: other, imageData: Data([1]))

        #expect(model.rows.map(\.name) == ["Alice :cat:", "仕事用"])
        #expect(model.rows.map(\.emojis.count) == [1, 0])
        #expect(model.rows.map { $0.display?.avatarStatic?.isFileURL } == [false, true])
    }

    /// 前にタイムラインなどで受け取った名前より、画面を出すたびに読むプロフィールの名前を出す。
    @Test func rowShowsNewestProfile() async throws {
        let settings = AppSettings(defaults: TestScratch.defaults("newest"))
        let registry = try AccountRegistry(storage: MemoryStorage(), defaults: TestScratch.defaults("newest-registry"))
        let user = try alice(on: "a.example")
        try registry.add(user)
        let userSettings = settings.forAccount(user.handle)
        userSettings.userDisplays.receive(Account(id: "1", username: "alice", acct: "alice", displayName: "前の名前", avatar: nil), in: userSettings)
        let model = SignedInAccountsModel(
            registry: registry,
            currentID: user.id,
            settings: settings,
            tasks: TaskScope(),
            loadProfile: { _ in { Account(id: "1", username: "alice", acct: "alice", displayName: "新しい名前", avatar: nil) } },
            logIn: { _ in }
        )

        model.reload()
        try await waitUntil { model.rows.first?.display != nil }

        #expect(model.rows.first?.name == "新しい名前")
    }
}
