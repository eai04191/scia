/// コストの合計に上限を設け、あふれたら最も長く使われていないものから破棄するキャッシュ。
/// `NSCache`と違い、上限を超えたとき以外は破棄しない。`NSCache`はどれをいつ破棄するかをシステムが決め、使う側では決められない。
/// iOSシミュレーターでは、アプリがバックグラウンドに移行した通知を受け取った直後に`NSCache`が中身を破棄した。
/// 使うたびにキャッシュから再計算するため、使用中のものを破棄されると再生成が必要になるオブジェクトに使う。
///
/// 使用順は、キーでつないだ双方向リストで持つ。参照、挿入、最古要素の破棄は、どれも要素数によらない定数時間で済む。
public struct CostLimitedCache<Key: Hashable, Value> {
    private struct Entry {
        var value: Value
        var cost: Int
        /// 1つ前に使ったもの。一番古いものならnil。
        var older: Key?
        /// 1つあとに使ったもの。最後に使ったものならnil。
        var newer: Key?
    }

    public let totalCostLimit: Int
    public private(set) var totalCost = 0
    private var entries: [Key: Entry] = [:]
    /// 最も長く使われていない要素。
    private var oldest: Key?
    /// 最後に使われた要素。
    private var newest: Key?

    public init(totalCostLimit: Int) {
        precondition(totalCostLimit > 0)
        self.totalCostLimit = totalCostLimit
    }

    public var count: Int { entries.count }

    /// 保持している値一覧。参照しても使用履歴は更新しない。
    public var values: [Value] { entries.values.map(\.value) }

    /// 指定したキーを保持しているか。参照しても使用履歴は更新しない。
    public func contains(_ key: Key) -> Bool {
        entries[key] != nil
    }

    /// 値を返し、最後に使ったものとして扱う。
    public mutating func value(forKey key: Key) -> Value? {
        guard let entry = entries[key] else { return nil }
        unlink(key)
        link(key)
        return entry.value
    }

    /// 上限を超えたら、最も長く使われていないものから破棄する。追加した要素は最後に使ったものになるため、1つで上限を超えるときだけ破棄する。
    /// - Returns: 破棄した要素のキー。
    @discardableResult
    public mutating func setValue(_ value: Value, forKey key: Key, cost: Int) -> [Key] {
        let cost = max(cost, 0)
        if let old = entries[key] {
            totalCost -= old.cost
            unlink(key)
        }
        entries[key] = Entry(value: value, cost: cost)
        link(key)
        totalCost += cost
        var evicted: [Key] = []
        while totalCost > totalCostLimit, let key = oldest, let entry = entries[key] {
            unlink(key)
            entries[key] = nil
            totalCost -= entry.cost
            evicted.append(key)
        }
        return evicted
    }

    /// `key`を使用順のリストから外す。値は残す。
    private mutating func unlink(_ key: Key) {
        guard let entry = entries[key] else { return }
        if let older = entry.older {
            entries[older]?.newer = entry.newer
        } else {
            oldest = entry.newer
        }
        if let newer = entry.newer {
            entries[newer]?.older = entry.older
        } else {
            newest = entry.older
        }
        entries[key]?.older = nil
        entries[key]?.newer = nil
    }

    /// `key`を最後に使ったものとしてリストの末尾につなぐ。リストから外してあるものに使う。
    private mutating func link(_ key: Key) {
        entries[key]?.older = newest
        entries[key]?.newer = nil
        if let newest {
            entries[newest]?.newer = key
        } else {
            oldest = key
        }
        newest = key
    }
}
