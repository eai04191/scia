import SciaCore
import Synchronization

/// ログイン済みのアカウントをメモリに持つ保存先。テストから端末のKeychainを読み書きしないために使う。
final class MemoryStorage: CredentialStorage {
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
