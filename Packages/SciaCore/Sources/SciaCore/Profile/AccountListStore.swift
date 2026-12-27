import Foundation

/// 人のリスト（お気に入りした人、ブーストした人、フォロワー、フォロー）を、サーバーが返す順に持つ。
/// 続きは、応答の`Link`ヘッダーの`next`にある`max_id`から読む。
@MainActor
final class AccountListStore {
    typealias Fetch = @Sendable (_ maxID: String?) async throws -> AccountListPage

    let kind: AccountListKind
    /// サーバーが返す順。同じ人は1度だけ並べる。
    private(set) var accounts: [Account] = []
    /// これより後ろはない。
    private(set) var reachedEnd = false
    private(set) var isLoading = false
    private var nextMaxID: String?
    private let fetch: Fetch
    /// 読んでいる間に足したり外したりした人。その前に送り出した読み込みの応答には入っていないので、応答を入れたあとにやり直す。
    private var changesDuringLoad: [Change] = []

    private enum Change {
        case prepend(Account)
        case remove(String)
    }

    init(kind: AccountListKind, fetch: @escaping Fetch) {
        self.kind = kind
        self.fetch = fetch
    }

    /// 最初のページで置き換える。読み込み中なら何もせずnilを返す。
    func loadInitial() async throws -> [Account]? {
        guard !isLoading else { return nil }
        isLoading = true
        defer { isLoading = false }

        changesDuringLoad = []
        let page = try await fetch(nil)
        accounts = []
        let added = apply(page, after: nil)
        replayChangesDuringLoad()
        return added
    }

    /// 先頭のページを読み、手元の人のうち、そのページより後ろにいる人を残してつなぐ（`HeadPageJoin`）。読み込み中なら何もしない。
    func loadNewest(isAtTop: () -> Bool) async throws -> NewestChange {
        guard !isLoading else { return .none }
        isLoading = true
        defer { isLoading = false }

        changesDuringLoad = []
        let page = try await fetch(nil)
        var change = NewestChange.merged
        switch HeadPageJoin.of(page.accounts.map(\.id), before: accounts.map(\.id), isAtTop: isAtTop) {
        case .following(let start):
            let rest = accounts[start...], position = (nextMaxID, reachedEnd)
            accounts = []
            _ = apply(page, after: nil)
            accounts += rest
            (nextMaxID, reachedEnd) = position
        case .replacing:
            accounts = []
            _ = apply(page, after: nil)
            change = .replaced
        case .keeping:
            break
        }
        replayChangesDuringLoad()
        return change
    }

    /// 続きのページを読み、新たに足した人を返す。読み込み中か、終わりに着いていれば何もせずnilを返す。
    func loadOlder() async throws -> [Account]? {
        guard !isLoading, !reachedEnd, let maxID = nextMaxID else { return nil }
        isLoading = true
        defer { isLoading = false }

        changesDuringLoad = []
        let added = apply(try await fetch(maxID), after: maxID)
        replayChangesDuringLoad()
        return added
    }

    /// リストの先頭に足す。リストのメンバーの画面で、足した人を出すのに使う。もう並んでいれば何もしない。
    func prepend(_ account: Account) {
        if isLoading { changesDuringLoad.append(.prepend(account)) }
        insert(account)
    }

    /// リストから除く。リストのメンバーの画面で、外した人を消すのに使う。
    func remove(accountID: String) {
        if isLoading { changesDuringLoad.append(.remove(accountID)) }
        accounts.removeAll { $0.id == accountID }
    }

    private func insert(_ account: Account) {
        guard !accounts.contains(where: { $0.id == account.id }) else { return }
        accounts.insert(account, at: 0)
    }

    private func replayChangesDuringLoad() {
        for change in changesDuringLoad {
            switch change {
            case .prepend(let account): insert(account)
            case .remove(let id): accounts.removeAll { $0.id == id }
            }
        }
        changesDuringLoad = []
    }

    /// 同じ位置を返し続けるサーバーで同じページを読み続けないよう、続きの位置が進まなければ終わりにする。
    private func apply(_ page: AccountListPage, after maxID: String?) -> [Account] {
        let known = Set(accounts.map(\.id))
        var seen = known
        let added = page.accounts.filter { seen.insert($0.id).inserted }
        accounts += added
        nextMaxID = page.nextMaxID
        reachedEnd = page.nextMaxID == nil || page.nextMaxID == maxID || page.accounts.isEmpty
        return added
    }
}
