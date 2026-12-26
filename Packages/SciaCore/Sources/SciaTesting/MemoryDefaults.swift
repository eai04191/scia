import Foundation
import Synchronization

/// メモリーにだけ持つ設定。ファイルにも、設定のデーモン（`cfprefsd`）にも書かない。作るときに渡す保存先の名前は使わない。
/// 型ごとの読み書き（`bool(forKey:)`や`set(_: Int, forKey:)`など）は、どれもここで置き換えた関数を通る。
final class MemoryDefaults: UserDefaults {
    /// 本物と同じくプロパティリストにできる値だけを受け取り、渡した値をあとで変えても影響しないよう、書き出した形で持つ。
    final class Storage: Sendable {
        private let values = Mutex<[String: Data]>([:])

        subscript(key: String) -> Data? {
            get { values.withLock { $0[key] } }
            set { values.withLock { $0[key] = newValue } }
        }

        var dictionary: [String: Any] {
            values.withLock { $0 }.compactMapValues(MemoryDefaults.value)
        }
    }

    let storage = Storage()

    override func object(forKey key: String) -> Any? {
        storage[key].flatMap(Self.value)
    }

    override func set(_ value: Any?, forKey key: String) {
        guard let value else { return removeObject(forKey: key) }
        do {
            storage[key] = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        } catch {
            preconditionFailure("設定に保存できない値です: \(key): \(error)")
        }
    }

    override func removeObject(forKey key: String) {
        storage[key] = nil
    }

    override func dictionaryRepresentation() -> [String: Any] {
        storage.dictionary
    }

    private static func value(_ data: Data) -> Any? {
        try? PropertyListSerialization.propertyList(from: data, format: nil)
    }
}
