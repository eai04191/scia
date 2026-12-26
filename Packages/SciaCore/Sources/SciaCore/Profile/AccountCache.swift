public import Foundation
import os

/// ログイン中のセッションで受け取ったアカウントの、IDごとに一番新しいもの。
/// メンションのように、IDしか分からない相手のアバターを出すのと、プロフィール画面を開くときに最初に出すのに使う。
/// プロフィールのURLやハンドルで探したアカウントも、探した値ごとにキャッシュする。探すのは検索のAPIで、相手のサーバーへの問い合わせも起きるため、同じ相手を何度も探さない。
///
/// キャッシュするのは`ReceivedAccounts`で、自分で読んだものに加え、タイムラインの投稿や通知、プロフィールなど、セッションのクライアントとストリーミングが受け取ったアカウントをすべてキャッシュする。
/// 新しいものを決める番号の決まりは`ReceivedAccounts`にある。
///
/// 足りないアカウントは、相手ごとにリクエストを送らず、`MastodonClient.multipleAccountsLimit`件ずつまとめて1回で読む。
/// メンションが何人いても、メニューを開くたびのリクエストは1回で済み、トークンごとのレート制限を削らない。
/// IDはサーバーごとに違うため、セッション（ログイン中のアカウント）ごとに持つ。起動している間だけキャッシュし、キャッシュする人数の上限は`ReceivedAccounts.limit`。
@MainActor
public final class AccountCache {
    public typealias Fetch = @Sendable ([String]) async throws -> [Account]

    private let fetch: Fetch
    private let limit: Int
    /// キャッシュしたアカウント。セッションのクライアントとストリーミングと共有する。
    private let received: ReceivedAccounts
    /// 読み込み中のIDと、それを読んでいる読み込み。同じIDを続けて求められても、二重に送らない。読み込みは読めたアカウントを返す。
    private var inFlight: [String: Task<[Account], Never>] = [:]
    /// 探して見つかったアカウントのID。
    private var resolvedIDs: [AccountLookup: String] = [:]
    /// 探して見つけたが、頼んだ人かを比べられずに失敗したアカウントのID。
    private var uncomparedIDs: [AccountLookup: String] = [:]
    /// 小文字にそろえたハンドルごとの、サーバーがそのハンドルの人だと答えたアカウントのID。いないと答えたらnil。
    private var exactIDs: [String: String?] = [:]
    /// `exactIDs`に入れる答えを待っている途中の、小文字にそろえたハンドルと、その問い合わせ。同じハンドルを続けて聞いても、二重に送らない。
    private var askingExactIDs: [String: Task<String?, any Error>] = [:]
    /// 探している途中の値と、その検索。同じ値を続けて探しても、二重に送らない。
    private var resolving: [AccountLookup: Task<Account?, any Error>] = [:]
    private var isClosed = false
    private let logger = SciaLog.logger(category: "accountCache")

    /// - Parameters:
    ///   - limit: 1回のリクエストで読む数。
    ///   - received: キャッシュする先。セッションのクライアントとストリーミングに渡したものと同じものを渡す。
    public init(limit: Int = MastodonClient.multipleAccountsLimit, received: ReceivedAccounts = ReceivedAccounts(), fetch: @escaping Fetch) {
        self.fetch = fetch
        self.limit = limit
        self.received = received
    }

    /// キャッシュしたアカウント。受け取っていなければnil。
    public func account(_ id: String) -> Account? {
        received.account(id)
    }

    /// キャッシュしたアカウントのうち、ハンドルが`acct`の人。
    /// - Parameter localDomain: ログインしているサーバーの、ハンドルのサーバー名（`MastodonClient.accountDomain()`）。同じサーバーの人の`acct`にはサーバー名が付かないので補う。
    ///   まだ読めていなければnilを渡す。同じサーバーの人は見つからず、ほかのサーバーの人だけが見つかる。
    public func account(acct: String, localDomain: String?) -> Account? {
        received.account(acct: acct, localDomain: localDomain)
    }

    /// `account`と同じ人の、キャッシュした一番新しいアカウント。キャッシュになければ`account`を返す。
    /// プロフィール画面を開くときに渡るアカウントは、前に受け取った投稿に付いてきたものなどで、そのあとに受け取ったものより古いことがあるため、これで出す。
    public func latest(of account: Account) -> Account {
        received.account(account.id) ?? account
    }

    /// `ids`のアカウントを読み、読めたものを返す。読み込み済みのものは読まず、読み込み中のものはその読み込みを待つ。
    /// 読めなかったアカウント（見つからない、承認されていない、リクエストが失敗した）は返さず、キャッシュもしないので、次に求められたときに再読み込みする。
    public func load(_ ids: [String]) async -> [String: Account] {
        var seen = Set<String>()
        let unique = ids.filter { seen.insert($0).inserted }
        // 待つ間に、ほかの経路で受け取った人で上限を超えて消えても返せるよう、キャッシュしていた人と読めた人を手元にも持つ。
        var loaded: [String: Account] = unique.reduce(into: [:]) { loaded, id in
            loaded[id] = received.account(id)
        }
        let missing = isClosed ? [] : unique.filter { loaded[$0] == nil && inFlight[$0] == nil }
        for start in stride(from: 0, to: missing.count, by: limit) {
            let chunk = Array(missing[start..<min(start + limit, missing.count)])
            let order = received.nextOrder()
            let task = Task {
                var accounts: [Account] = []
                do {
                    accounts = try await fetch(chunk)
                    received.remember(accounts, order: order)
                } catch {
                    logger.error("accounts load failed count=\(chunk.count, privacy: .public): \(SciaLog.describe(error), privacy: .public)")
                }
                for id in chunk {
                    inFlight[id] = nil
                }
                return accounts
            }
            for id in chunk {
                inFlight[id] = task
            }
        }
        for task in Set(unique.compactMap { inFlight[$0] }) {
            for account in await task.value where seen.contains(account.id) {
                loaded[account.id] = account
            }
        }
        // 待つ間に、もっと新しいものを受け取っていれば、そちらを返す。
        return loaded.mapValues(latest(of:))
    }

    /// 走っている読み込みと検索を止め、以後は読まない。ログアウトやアカウントの切り替えのあとに、前のアカウントのトークンで通信し続けないため。
    public func close() {
        isClosed = true
        for task in Set(inFlight.values) {
            task.cancel()
        }
        for task in resolving.values {
            task.cancel()
        }
        for task in askingExactIDs.values {
            task.cancel()
        }
    }

    /// ハンドル`handle`（`user@domain`）の人を探す。前に見つけていればそれを返し、探している途中ならその検索を待ち、どちらでもなければ`search`で探す。
    /// 見つからなかったとき、検索が失敗したとき、見つかった人が頼んだ人でなかったときはキャッシュせず、次に求められたときに探し直す。
    /// `isRequested`が投げたときは、見つかった人をまだ比べていない人としてキャッシュしてから投げ、次に求められたときに比べるところからやり直す。違う人だと分かったら、続けて探し直す。
    /// - Parameter isRequested: 見つかった人が、頼んだ人か。サーバーの検索は、完全に一致する人がいないと似た名前の人を返すことがあるので、必ず比べる（`HandleMatcher`）。キャッシュした人と、ほかの経路の検索で見つかった人も比べる。
    func resolve(
        handle: String,
        isRequested: @MainActor (Account) async throws -> Bool,
        search: @escaping @Sendable () async throws -> Account?
    ) async throws -> Account? {
        try await resolve(.acct(handle), isRequested: isRequested, search: search)
    }

    /// ハンドル`handle`の人のID。いなければnil。まだ聞いていなければ`lookUp`でサーバーに聞き、聞いている途中ならその答えを待つ。
    func exactID(handle: String, lookUp: @escaping @Sendable () async throws -> Account?) async throws -> String? {
        let handle = handle.lowercased()
        if let answer = exactIDs[handle] { return answer }
        if let task = askingExactIDs[handle] { return try await task.value }
        guard !isClosed else { throw CancellationError() }
        let task = Task { try await lookUp()?.id }
        askingExactIDs[handle] = task
        defer { askingExactIDs[handle] = nil }
        let answer = try await task.value
        exactIDs[handle] = .some(answer)
        return answer
    }

    /// 人を探すのと並べて、見つかった人と比べるときに`exactID(handle:lookUp:)`で使う答えを、待たずに聞き始める。前に探したときにいないと答えたハンドルは、聞き直す。失敗したら、使うときに聞き直す。
    func askExactID(handle: String, lookUp: @escaping @Sendable () async throws -> Account?) {
        let handle = handle.lowercased()
        if exactIDs[handle] == .some(nil) {
            exactIDs.removeValue(forKey: handle)
        }
        Task { _ = try? await exactID(handle: handle, lookUp: lookUp) }
    }

    /// プロフィールのページのURLの人を探す。`resolve(handle:isRequested:search:)`と同じく、見つけた人だけをキャッシュする。サーバーはURLのページの人だけを返すので、見つかった人は比べない。
    func resolve(profileURL url: URL, search: @escaping @Sendable () async throws -> Account?) async throws -> Account? {
        try await resolve(.profileURL(url), isRequested: { _ in true }, search: search)
    }

    private func resolve(
        _ lookup: AccountLookup,
        isRequested: @MainActor (Account) async throws -> Bool,
        search: @escaping @Sendable () async throws -> Account?
    ) async throws -> Account? {
        let lookup = lookup.normalized
        if let id = uncomparedIDs[lookup], let found = received.account(id), let requested = try await compare(found, with: lookup, isRequested) {
            return requested
        }
        guard let found = try await find(lookup, search: search) else { return nil }
        return try await compare(found, with: lookup, isRequested)
    }

    /// 見つけた人が頼んだ人なら、キャッシュして返す。違う人ならnil。
    private func compare(_ found: Account, with lookup: AccountLookup, _ isRequested: @MainActor (Account) async throws -> Bool) async throws -> Account? {
        let matches: Bool
        do {
            matches = try await isRequested(found)
        } catch {
            uncomparedIDs[lookup] = found.id
            throw error
        }
        uncomparedIDs[lookup] = nil
        guard matches else { return nil }
        resolvedIDs[lookup] = found.id
        // 待っている間に、もっと新しいものを受け取っていれば、そちらを返す。
        return latest(of: found)
    }

    /// 前に見つけたか、いま探して見つかった人。頼んだ人かは、まだ比べていない。
    private func find(_ lookup: AccountLookup, search: @escaping @Sendable () async throws -> Account?) async throws -> Account? {
        if let id = resolvedIDs[lookup], let account = received.account(id) {
            return account
        }
        if let task = resolving[lookup] {
            return try await task.value
        }
        guard !isClosed else { throw CancellationError() }
        let order = received.nextOrder()
        let task = Task { try await search() }
        resolving[lookup] = task
        defer { resolving[lookup] = nil }
        guard let account = try await task.value else { return nil }
        received.remember([account], order: order)
        return account
    }
}

/// アカウントを探す値。
public enum AccountLookup: Hashable, Sendable {
    /// プロフィールのページのURL。本文や自己紹介のメンションのリンク。
    case profileURL(URL)
    /// `user@domain`の形のハンドル。大文字と小文字を区別しない。
    case acct(String)

    /// 同じ相手を同じ値としてキャッシュするため、ハンドルは小文字にそろえる。
    var normalized: AccountLookup {
        switch self {
        case .profileURL: self
        case .acct(let acct): .acct(acct.lowercased())
        }
    }
}
