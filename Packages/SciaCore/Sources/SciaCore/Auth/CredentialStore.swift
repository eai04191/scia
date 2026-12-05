public import Foundation
import os
import Security

/// ログインしたアカウントの認証情報を保存するインターフェース。テストではメモリ上の実装に差し替える。
public protocol CredentialStorage: Sendable {
    /// 順序は不定。並び順は呼び出し側で管理する。
    func loadAll() throws -> [Credential]
    /// 同じアカウントがあれば上書きする。
    func save(_ credential: Credential) throws
    func delete(id: Credential.ID) throws
}

/// 認証情報を、アカウントごとに1件ずつKeychainへ保存する。
public struct KeychainCredentialStore: CredentialStorage {
    public enum KeychainError: Error, Equatable, LocalizedError {
        case unexpectedStatus(OSStatus)

        public var errorDescription: String? {
            switch self {
            // 整数のまま埋めると桁区切りが付くので、文字列にして埋める。
            case .unexpectedStatus(let status): String(localized: "Keychainの操作に失敗しました（\(String(status))）", bundle: .module)
            }
        }
    }

    private let service: String
    private let logger = SciaLog.logger(category: "credential")
    /// 1アカウントだけを保存していたころの項目の名前。読み出すときに、アカウントごとの項目へ移す。
    private static let legacyAccount = "current"

    public init(service: String) {
        self.service = service
    }

    public func loadAll() throws -> [Credential] {
        try migrateLegacyItem()
        // macOSの従来のKeychainは、データを返す検索で複数件を求めるとerrSecParamを返すため、名前のリストを取ってから1件ずつ読む。
        var query = baseQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let items = result as? [[String: Any]] else { throw KeychainError.unexpectedStatus(errSecDecode) }
            // 中身を読めない項目が1件あっても、残りのアカウントで使えるよう、記録して飛ばす。消さずに残すので、読める形に直れば次に読める。
            // Keychainそのものの失敗（ロック中など）は一時的なことがあるので、飛ばさずに投げ、呼び出し側が再読み込みできるようにする。
            return try items.compactMap { $0[kSecAttrAccount as String] as? String }.compactMap { account in
                do {
                    return try load(account: account)
                } catch is DecodingError {
                    logger.error("credential item unreadable, skipped")
                    return nil
                }
            }
        case errSecItemNotFound:
            return []
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func save(_ credential: Credential) throws {
        let data = try JSONEncoder().encode(credential)
        let query = itemQuery(account: credential.id)
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var attributes = query
            attributes[kSecValueData as String] = data
            // バックグラウンドからの復帰時にも読めるよう、初回のロック解除以降は読めるようにする。
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(attributes as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
        default:
            throw KeychainError.unexpectedStatus(updateStatus)
        }
    }

    public func delete(id: Credential.ID) throws {
        try deleteItem(account: id)
    }

    /// このサービスの項目をすべて消す。テストの後片付けに使う。
    public func deleteAll() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// 1アカウントだけを保存していたころの項目があれば、アカウントごとの項目に保存し直して消す。
    private func migrateLegacyItem() throws {
        guard let legacy = try load(account: Self.legacyAccount) else { return }
        try save(legacy)
        try deleteItem(account: Self.legacyAccount)
    }

    /// 1件を読む。なければnil。
    private func load(account: String) throws -> Credential? {
        var query = itemQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw KeychainError.unexpectedStatus(errSecDecode) }
            return try JSONDecoder().decode(Credential.self, from: data)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    /// 任意の中身で保存する。読めない項目のテストにだけ使う。
    func saveRaw(_ data: Data, account: String) throws {
        var attributes = itemQuery(account: account)
        attributes[kSecValueData as String] = data
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }

    /// 保存した中身をそのまま読む。読めない項目を消していないことのテストにだけ使う。
    func rawData(account: String) throws -> Data? {
        var query = itemQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    /// 移す前の形式で保存する。移行のテストにだけ使う。
    func saveLegacy(_ credential: Credential) throws {
        var attributes = itemQuery(account: Self.legacyAccount)
        attributes[kSecValueData as String] = try JSONEncoder().encode(credential)
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }

    private func deleteItem(account: String) throws {
        let status = SecItemDelete(itemQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
    }

    private func itemQuery(account: String) -> [String: Any] {
        var query = baseQuery
        query[kSecAttrAccount as String] = account
        return query
    }
}
