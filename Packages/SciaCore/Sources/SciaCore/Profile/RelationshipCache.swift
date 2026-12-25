import os

/// 読んだ関係を、アカウントのIDごとにキャッシュしておく。`AccountRelationships`が1つ持つ。
///
/// 再読み込みは、相手ごとにリクエストを送らず、`MastodonClient.multipleRelationshipsLimit`人ずつまとめて1回で読む。
/// メニューを開くたびに出る人を再読み込みしても、リクエストは1回で済む。
@MainActor
final class RelationshipCache {
    private enum Entry {
        case known(Relationship)
        /// サーバーが返さなかった。削除の予定や凍結のアカウント。
        case missing
    }

    /// 走っている読み込み1回分。
    private struct Load {
        let ids: [String]
        let task: Task<Void, any Error>
    }

    private let fetch: @Sendable ([String]) async throws -> [Relationship]
    private let limit: Int
    /// 読んでいない人と、忘れた人の分はない。
    private var entries: [String: Entry] = [:]
    /// 走っている読み込み。始めた順の番号で引く。
    private var loads: [Int: Load] = [:]
    private var lastLoad = 0
    /// `reload(_:purpose:)`で再読み込みしている途中のIDと、その読み込みの番号。同じIDを続けて求められても、二重に送らない。
    private var reloading: [String: Int] = [:]
    /// IDごとの、応答を使ってよい読み込みの番号の下限。関係を変えたあとか、あとから始めた読み込みのあとに、遅れて届いた古い応答で前の関係に戻さない。
    private var oldestUsableLoad: [String: Int] = [:]
    private var isClosed = false
    /// 関係を書き込んだか、再読み込みできたときに呼ぶ。前と同じでも呼ぶ。忘れたときは呼ばない。
    var onUpdate: (Relationship) -> Void = { _ in }
    private let logger = SciaLog.logger(category: "relationshipCache")

    /// - Parameter limit: 1回のリクエストで読む数。
    init(limit: Int = MastodonClient.multipleRelationshipsLimit, fetch: @escaping @Sendable ([String]) async throws -> [Relationship]) {
        self.fetch = fetch
        self.limit = limit
    }

    /// キャッシュした関係。読んでいなければnil。書き込むのは、関係を変えた応答。
    subscript(accountID: String) -> Relationship? {
        get {
            if case .known(let relationship) = entries[accountID] { relationship } else { nil }
        }
        set {
            entries[accountID] = newValue.map(Entry.known)
            // 走っている読み込みの応答は、変える前の関係のことがある。
            oldestUsableLoad[accountID] = lastLoad + 1
            if let newValue {
                onUpdate(newValue)
            }
        }
    }

    /// ドメインのブロックを変えたあとに、`domain`の人と、ハンドルが分からずドメインを見分けられない人の関係を忘れる。
    /// キャッシュした関係でユーザーのメニューを組むと、開いている間は再読み込みしても項目を差し替えないため、前の`domain_blocking`の項目が出る。忘れれば、再読み込みするのを待ってから出す。
    /// - Parameter acct: IDから、キャッシュしたハンドルを引く。
    func forgetRelations(onDomain domain: String, acct: (String) -> String?) {
        // 読んでいる途中の応答も変える前の関係なので、まだキャッシュしていない相手でも忘れ、次に求められたら再読み込みする。
        for id in Set(entries.keys).union(loads.values.flatMap(\.ids)) where Self.mayBeOnDomain(domain, acct: acct(id)) {
            self[id] = nil
            reloading[id] = nil
        }
    }

    /// ハンドルが`acct`の人が、`domain`の人か、ハンドルが分からず見分けられない人か。
    static func mayBeOnDomain(_ domain: String, acct: String?) -> Bool {
        guard let acct else { return true }
        return UserHandle.domain(ofAcct: acct).map { UserHandle.mayBeSameDomain($0, domain) } ?? false
    }

    /// `ids`の関係を、通信の目的を`purpose`と名乗って再読み込みする。これで再読み込みしている途中のIDは重ねて送らない。キャッシュした関係は、読み終えるまでそのまま返す。
    /// 応答に入らなかった相手（削除の予定や凍結で、Mastodonが返さない）の関係は忘れる。読めなかったら、キャッシュした関係を残してログに残す。
    func reload(_ ids: [String], purpose: RequestPurpose) {
        for load in startLoads(of: ids.filter { reloading[$0] == nil }, purpose: purpose) {
            for id in loads[load]?.ids ?? [] {
                reloading[id] = load
            }
        }
    }

    /// `ids`の関係を再読み込みし、読み終えるのを待つ。ほかの読み込みの途中でも、待たせないよう別に送る。
    func load(_ ids: [String], purpose: RequestPurpose) async -> AccountRelationships.Loaded {
        var result = AccountRelationships.Loaded()
        var remaining = ids
        while !remaining.isEmpty {
            let started = startLoads(of: remaining, purpose: purpose).compactMap { loads[$0] }
            guard !started.isEmpty else {
                // 止めたあとは読まない。
                remaining.forEach { result.failures[$0] = CancellationError() }
                return result
            }
            remaining = []
            for load in started {
                do {
                    try await load.task.value
                } catch {
                    load.ids.forEach { result.failures[$0] = error }
                    continue
                }
                for id in load.ids {
                    switch entries[id] {
                    case .known(let relationship): result.relationships[id] = relationship
                    case .missing: result.missing.insert(id)
                    // 待っている間に忘れた。届いた応答は忘れる前に読んだものなので、再読み込みする。
                    case nil: remaining.append(id)
                    }
                }
            }
        }
        return result
    }

    /// `limit`人ずつの読み込みを始め、その番号を返す。止めたあとは始めない。
    private func startLoads(of ids: [String], purpose: RequestPurpose) -> [Int] {
        guard !isClosed else { return [] }
        var seen = Set<String>()
        let unique = ids.filter { seen.insert($0).inserted }
        return stride(from: 0, to: unique.count, by: limit).map { start in
            let chunk = Array(unique[start..<min(start + limit, unique.count)])
            lastLoad += 1
            let load = lastLoad
            loads[load] = Load(ids: chunk, task: Task {
                defer {
                    loads[load] = nil
                    // 忘れたあとに始めた再読み込みは残す。
                    for id in chunk where reloading[id] == load {
                        reloading[id] = nil
                    }
                }
                do {
                    let loaded = Dictionary(try await RequestPurpose.$current.withValue(purpose) { try await fetch(chunk) }.map { ($0.id, $0) }) { first, _ in first }
                    let usable = chunk.filter { load >= oldestUsableLoad[$0, default: 0] }
                    for id in usable {
                        entries[id] = loaded[id].map(Entry.known) ?? .missing
                        oldestUsableLoad[id] = load
                    }
                    usable.compactMap { loaded[$0] }.forEach(onUpdate)
                } catch {
                    logger.error("relationships load failed count=\(chunk.count, privacy: .public): \(SciaLog.describe(error), privacy: .public)")
                    throw error
                }
            })
            return load
        }
    }

    /// 走っている読み込みを止め、以後は読まない。ログアウトやアカウントの切り替えのあとに、前のアカウントのトークンで通信し続けないため。
    func close() {
        isClosed = true
        for load in loads.values {
            load.task.cancel()
        }
    }

    /// 相手との関係。再読み込みしている途中ならそれを待ち、キャッシュしていなければ読む。サーバーが返さなかった（見つからない）ならnil。
    /// 再読み込みに失敗したら、キャッシュした関係があっても投げる。
    func relationship(_ id: String) async throws -> Relationship? {
        if reloading[id] == nil, self[id] == nil {
            // 待っている呼び出し側が名乗った目的で読む。
            reload([id], purpose: try RequestPurpose.declared())
        }
        while true {
            if let load = reloading[id].flatMap({ loads[$0] }) {
                try await load.task.value
            }
            switch entries[id] {
            case .known(let relationship): return relationship
            case .missing: return nil
            case nil:
                // 待っている間に忘れた。届いた応答は忘れる前に読んだものなので、再読み込みする。
                guard !isClosed else { return nil }
                reload([id], purpose: try RequestPurpose.declared())
            }
        }
    }
}
