import Foundation
import Synchronization
import Testing
@testable import SciaCore

/// ログインしているアカウントの保存先の代わり。
final class CredentialsInMemory: CredentialStorage {
    private let items: Mutex<[Credential]>

    init(_ credentials: [Credential]) {
        items = Mutex(credentials)
    }

    func loadAll() throws -> [Credential] { items.withLock { $0 } }

    func save(_ credential: Credential) throws {
        items.withLock { items in
            items.removeAll { $0.id == credential.id }
            items.append(credential)
        }
    }

    func delete(id: Credential.ID) throws {
        items.withLock { $0.removeAll { $0.id == id } }
    }
}

extension Credential {
    /// `username`の名前のサーバーにログインしたアカウント。
    static func testing(_ username: String, token: String = "token") throws -> Credential {
        Credential(instance: try #require(URL(string: "https://\(username).example")), accessToken: token, clientID: "client", clientSecret: "secret", accountID: username, username: username)
    }
}
