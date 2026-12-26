import Foundation
import Synchronization
import SciaTesting
import Testing
@testable import SciaCore

@MainActor
struct AccountCacheTests {
    /// 求められたIDの組を記録し、知っているアカウントを返す。`holds`なら、`release()`まで返さない。
    private final class Server: Sendable {
        private let state: Mutex<(requests: [[String]], failing: Bool, waiters: [CheckedContinuation<Void, Never>], held: [CheckedContinuation<Void, Never>])>
        private let holds: Bool

        init(holds: Bool = false) {
            state = Mutex(([], false, [], []))
            self.holds = holds
        }

        var requests: [[String]] { state.withLock { $0.requests } }

        func fail(_ failing: Bool) {
            state.withLock { $0.failing = failing }
        }

        func fetch(_ ids: [String]) async throws -> [Account] {
            let failing = state.withLock { $0.failing }
            if holds {
                // 止めておく登録を済ませてから届いたことを知らせ、受けた側の`release()`に漏れなく拾わせる。
                await withCheckedContinuation { continuation in
                    resumeWaiters(afterRecording: ids, holding: continuation)
                }
            } else {
                resumeWaiters(afterRecording: ids, holding: nil)
            }
            if failing {
                throw URLError(.notConnectedToInternet)
            }
            // "missing"で始まるIDは、見つからないアカウントとして返さない。
            return ids.filter { !$0.hasPrefix("missing") }.map { Account(id: $0, username: "user\($0)", acct: "user\($0)", displayName: "", avatar: nil) }
        }

        private func resumeWaiters(afterRecording ids: [String], holding continuation: CheckedContinuation<Void, Never>?) {
            let waiters = state.withLock { state in
                state.requests.append(ids)
                if let continuation { state.held.append(continuation) }
                defer { state.waiters = [] }
                return state.waiters
            }
            waiters.forEach { $0.resume() }
        }

        func waitForRequests(_ count: Int) async {
            while state.withLock({ $0.requests.count }) < count {
                await withCheckedContinuation { continuation in
                    let resumeNow = state.withLock { state in
                        guard state.requests.count < count else { return true }
                        state.waiters.append(continuation)
                        return false
                    }
                    if resumeNow { continuation.resume() }
                }
            }
        }

        func release() {
            let held = state.withLock { state in
                defer { state.held = [] }
                return state.held
            }
            held.forEach { $0.resume() }
        }
    }

    private func makeCache(_ server: Server, limit: Int = 40) -> AccountCache {
        AccountCache(limit: limit) { ids in try await server.fetch(ids) }
    }

    /// 相手ごとに送らず、上限の数ずつまとめて読む。同じIDを重ねて求めても、1回だけ読む。
    @Test func loadsInBatchesUpToTheLimit() async {
        let server = Server()
        let cache = makeCache(server, limit: 2)

        let loaded = await cache.load(["1", "2", "3", "1"])

        // 塊ごとに別々に読み始めるため、届く順は決まらない。
        #expect(Set(server.requests) == [["1", "2"], ["3"]])
        #expect(server.requests.count == 2)
        #expect(loaded.keys.sorted() == ["1", "2", "3"])
        #expect(cache.account("2")?.acct == "user2")
    }

    /// 読み込み済みのアカウントは読まず、足りない分だけ読む。
    @Test func skipsAccountsAlreadyLoaded() async {
        let server = Server()
        let cache = makeCache(server)
        _ = await cache.load(["1", "2"])

        let loaded = await cache.load(["2", "3"])

        #expect(server.requests == [["1", "2"], ["3"]])
        #expect(loaded.keys.sorted() == ["2", "3"])
    }

    /// 読み込み中のアカウントを続けて求められたら、二重に送らず、その読み込みを待つ。
    @Test func waitsForAccountsBeingLoaded() async {
        let server = Server(holds: true)
        let cache = makeCache(server)
        let first = Task { await cache.load(["1"]) }
        await server.waitForRequests(1)

        let second = Task { await cache.load(["1", "2"]) }
        await server.waitForRequests(2)
        server.release()

        #expect(await first.value.keys.sorted() == ["1"])
        #expect(await second.value.keys.sorted() == ["1", "2"])
        #expect(server.requests == [["1"], ["2"]])
    }

    /// 見つからなかったアカウントと、失敗した読み込みのアカウントは返さず、次に求められたときに再読み込みする。
    @Test func retriesAccountsThatCouldNotBeLoaded() async {
        let server = Server()
        let cache = makeCache(server)
        server.fail(true)

        #expect(await cache.load(["1"]).isEmpty)
        #expect(await cache.load(["missing-2"]).isEmpty)

        server.fail(false)
        #expect(await cache.load(["1", "missing-2"]).keys.sorted() == ["1"])
        #expect(server.requests == [["1"], ["missing-2"], ["1", "missing-2"]])
    }

    /// 探して見つかったアカウントは、探した値ごとにキャッシュし、次は探さずに返す。ハンドルは大文字と小文字を区別しない。
    /// 見つかったアカウントはIDでも引ける。
    @Test func resolvedAccountIsRememberedByLookup() async throws {
        let cache = makeCache(Server())
        let searches = Mutex(0)
        let found = Account(id: "7", username: "alice", acct: "alice@remote.example", displayName: "", avatar: nil)
        let search: @Sendable () async throws -> Account? = {
            searches.withLock { $0 += 1 }
            return found
        }

        #expect(try await cache.resolve(handle: "Alice@Remote.example", isRequested: { _ in true }, search: search)?.id == "7")
        #expect(try await cache.resolve(handle: "alice@remote.example", isRequested: { _ in true }, search: search)?.id == "7")
        #expect(searches.withLock { $0 } == 1)
        #expect(cache.account("7")?.acct == "alice@remote.example")
    }

    /// 探している途中の値を続けて探したら、二重に検索せず、その検索を待つ。
    @Test func resolvingSameLookupWaitsForSearchInFlight() async throws {
        let cache = makeCache(Server())
        let gate = Gate()
        let searches = Mutex(0)
        let url = try #require(URL(string: "https://remote.example/@alice"))
        let search: @Sendable () async throws -> Account? = {
            searches.withLock { $0 += 1 }
            try await gate.wait()
            return Account(id: "7", username: "alice", acct: "alice@remote.example", displayName: "", avatar: nil)
        }

        let first = Task { try await cache.resolve(profileURL: url, search: search) }
        try await waitUntil { gate.waiterCount == 1 }
        let second = Task { try await cache.resolve(profileURL: url, search: search) }
        gate.open()

        #expect(try await first.value?.id == "7")
        #expect(try await second.value?.id == "7")
        #expect(searches.withLock { $0 } == 1)
    }

    /// 見つからなかったときと、検索が失敗したときはキャッシュせず、次に探し直す。
    @Test func unresolvedLookupIsSearchedAgain() async throws {
        let cache = makeCache(Server())
        let searches = Mutex(0)
        let search: @Sendable () async throws -> Account? = {
            let count = searches.withLock { state in
                state += 1
                return state
            }
            if count == 1 { throw URLError(.notConnectedToInternet) }
            return nil
        }

        await #expect(throws: URLError.self) { try await cache.resolve(handle: "nobody", isRequested: { _ in true }, search: search) }
        #expect(try await cache.resolve(handle: "nobody", isRequested: { _ in true }, search: search) == nil)
        #expect(try await cache.resolve(handle: "nobody", isRequested: { _ in true }, search: search) == nil)
        #expect(searches.withLock { $0 } == 3)
    }

    /// 止めたら、探している途中の検索を取り消し、以後は探さない。ログアウトのあとに前のアカウントで通信し続けないため。
    @Test func closeCancelsSearchAndStopsResolving() async throws {
        let cache = makeCache(Server())
        let gate = Gate()
        let url = try #require(URL(string: "https://remote.example/@alice"))
        let first = Task {
            try await cache.resolve(profileURL: url) {
                try await gate.wait()
                return Account(id: "7", username: "alice", acct: "alice@remote.example", displayName: "", avatar: nil)
            }
        }
        try await waitUntil { gate.waiterCount == 1 }

        cache.close()
        await #expect(throws: CancellationError.self) { try await first.value }
        await #expect(throws: CancellationError.self) {
            try await cache.resolve(handle: "alice@remote.example", isRequested: { _ in true }) {
                Issue.record("止めたあとに探した")
                return nil
            }
        }
    }

    /// 頼んだ人と違う人が見つかったら、見つからなかったものとしてキャッシュせず、次に探し直す。
    @Test func differentPersonIsSearchedAgain() async throws {
        let cache = makeCache(Server())
        let other = Account(id: "9", username: "alice_2", acct: "alice_2@example.social", displayName: "", avatar: nil)
        let alice = Account(id: "1", username: "alice", acct: "alice@example.social", displayName: "", avatar: nil)
        func resolve(_ search: @escaping @Sendable () async throws -> Account?) async throws -> Account? {
            try await cache.resolve(handle: "alice@example.social", isRequested: { $0.id == "1" }, search: search)
        }

        #expect(try await resolve { other } == nil)
        #expect(try await resolve { alice }?.id == "1")
        let remembered = try await resolve {
            Issue.record("見つけた人を、もう一度探しました")
            return nil
        }
        #expect(remembered?.id == "1")
    }

    /// 見つけた人が頼んだ人かを比べられずに失敗したら、次は探さずに、比べるところからやり直す。
    @Test func personNotComparedYetIsNotSearchedAgain() async throws {
        let cache = makeCache(Server())
        let alice = Account(id: "1", username: "alice", acct: "alice", displayName: "", avatar: nil)

        await #expect(throws: URLError.self) {
            try await cache.resolve(handle: "alice@example.social", isRequested: { _ in throw URLError(.notConnectedToInternet) }, search: { alice })
        }
        let found = try await cache.resolve(handle: "alice@example.social", isRequested: { $0.id == "1" }) {
            Issue.record("見つけた人を、もう一度探しました")
            return alice
        }

        #expect(found?.id == "1")
    }

    /// 比べられずに失敗したあと、見つけていたのが違う人だと分かったら、その場で探し直す。
    @Test func personFoundDifferentLaterIsSearchedAgainAtOnce() async throws {
        let cache = makeCache(Server())
        let other = Account(id: "9", username: "alice_2", acct: "alice_2@example.social", displayName: "", avatar: nil)
        let alice = Account(id: "1", username: "alice", acct: "alice@example.social", displayName: "", avatar: nil)

        await #expect(throws: URLError.self) {
            try await cache.resolve(handle: "alice@example.social", isRequested: { _ in throw URLError(.notConnectedToInternet) }, search: { other })
        }
        let found = try await cache.resolve(handle: "alice@example.social", isRequested: { $0.id == "1" }, search: { alice })

        #expect(found?.id == "1")
    }

    /// 同じハンドルを違う決まりで比べる経路があるので、キャッシュした人も、ほかの経路の検索で見つかった人も、それぞれの決まりで比べる。
    @Test func eachCallerComparesFoundPerson() async throws {
        let cache = makeCache(Server())
        let alice = Account(id: "1", username: "alice", acct: "alice", displayName: "", avatar: nil)
        let gate = Gate()
        let first = Task {
            try await cache.resolve(handle: "alice@example.social", isRequested: { _ in true }) {
                try await gate.wait()
                return alice
            }
        }
        try await waitUntil { gate.waiterCount == 1 }
        let second = Task { try await cache.resolve(handle: "alice@example.social", isRequested: { _ in false }) { alice } }
        gate.open()

        #expect(try await first.value?.id == "1")
        #expect(try await second.value == nil)
        #expect(try await cache.resolve(handle: "alice@example.social", isRequested: { _ in false }) { alice } == nil)
    }

    private func account(_ id: String, _ displayName: String) -> Account {
        Account(id: id, username: "user\(id)", acct: "user\(id)", displayName: displayName, avatar: nil)
    }

    /// 受け取ったアカウントは、あとからとった番号のもので置き換える。先にとった番号のものが遅れて届いても戻さない。
    @Test func keepsAccountWithLaterOrder() {
        let received = ReceivedAccounts()
        let cache = AccountCache(received: received) { _ in [] }
        let first = received.nextOrder()
        let second = received.nextOrder()

        received.remember([account("1", "Second")], order: second)
        received.remember([account("1", "First")], order: first)
        #expect(cache.account("1")?.displayName == "Second")

        received.remember([account("1", "Third")], order: received.nextOrder())
        #expect(cache.account("1")?.displayName == "Third")
    }

    /// 上限の人数を超えたら、受け取ったり読んだりしてから一番長い人から消す。
    @Test func forgetsLeastRecentlyUsedAccountOverLimit() {
        let received = ReceivedAccounts(limit: 2)
        received.remember([account("1", "One"), account("2", "Two")], order: received.nextOrder())
        #expect(received.account("1")?.displayName == "One")

        received.remember([account("3", "Three")], order: received.nextOrder())

        #expect(received.account("1")?.displayName == "One")
        #expect(received.account("2") == nil)
        #expect(received.account("3")?.displayName == "Three")
    }

    /// 読み込むうちに上限を超えて消えた人も、キャッシュしていた人も読めた人も返す。
    @Test func loadReturnsAccountsForgottenWhileLoading() async {
        let received = ReceivedAccounts(limit: 1)
        let cache = AccountCache(received: received) { ids in try await Server().fetch(ids) }
        received.remember([account("1", "Cached")], order: received.nextOrder())

        let loaded = await cache.load(["1", "2", "3"])

        #expect(loaded["1"]?.displayName == "Cached")
        #expect(loaded["2"]?.id == "2")
        #expect(loaded["3"]?.id == "3")
    }

    /// プロフィールを開くときに渡されたアカウントより、キャッシュしたものを出す。キャッシュになければ渡されたものを出す。
    @Test func latestPrefersRememberedAccount() {
        let received = ReceivedAccounts()
        let cache = AccountCache(received: received) { _ in [] }
        received.remember([account("1", "Fresh")], order: received.nextOrder())

        #expect(cache.latest(of: account("1", "Given")).displayName == "Fresh")
        #expect(cache.latest(of: account("2", "Given")).displayName == "Given")
    }

    /// アバターのために読み始めた読み込みが、そのあとに番号をとって受け取ったアカウントより遅れて届いても、古いもので戻さない。
    @Test func loadInFlightDoesNotReplaceAccountReceivedLater() async {
        let server = Server(holds: true)
        let received = ReceivedAccounts()
        let cache = AccountCache(received: received) { ids in try await server.fetch(ids) }

        let load = Task { await cache.load(["1"]) }
        await server.waitForRequests(1)
        received.remember([account("1", "Fresh")], order: received.nextOrder())
        server.release()
        let loaded = await load.value

        #expect(cache.account("1")?.displayName == "Fresh")
        #expect(loaded["1"]?.displayName == "Fresh")
    }

    /// 探している間に、そのあとに番号をとって受け取ったアカウントがあれば、古いもので戻さず、新しいほうを返す。
    @Test func searchInFlightDoesNotReplaceAccountReceivedLater() async throws {
        let received = ReceivedAccounts()
        let cache = AccountCache(received: received) { _ in [] }
        let gate = Gate()
        let url = try #require(URL(string: "https://remote.example/@alice"))
        let old = Account(id: "7", username: "alice", acct: "alice@remote.example", displayName: "Old", avatar: nil)
        let fresh = Account(id: "7", username: "alice", acct: "alice@remote.example", displayName: "Fresh", avatar: nil)

        let search = Task {
            try await cache.resolve(profileURL: url) {
                try await gate.wait()
                return old
            }
        }
        try await waitUntil { gate.waiterCount == 1 }
        received.remember([fresh], order: received.nextOrder())
        gate.open()

        #expect(try await search.value == fresh)
        #expect(cache.account("7") == fresh)
        #expect(try await cache.resolve(profileURL: url) { old } == fresh)
    }
}
