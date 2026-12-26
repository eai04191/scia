import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

@MainActor
@Suite(.requestPurpose(.action))
struct ServerFilterCacheTests {
    /// 読まれた回数を数え、`holds`なら`release()`まで返さない。返すフィルターのリストは、読まれた時点の`titles`で作る。
    private final class Server: Sendable {
        private let state: Mutex<(requests: Int, titles: [String], failing: Bool)>
        let gate: Gate?

        init(titles: [String], holds: Bool = false) {
            state = Mutex((0, titles, false))
            gate = holds ? Gate() : nil
        }

        var requests: Int { state.withLock { $0.requests } }

        func setTitles(_ titles: [String]) {
            state.withLock { $0.titles = titles }
        }

        func fail(_ failing: Bool) {
            state.withLock { $0.failing = failing }
        }

        func fetch() async throws -> [ServerFilter] {
            // 読まれた時点の中身で返す。止めている間に中身を変えても、この読み込みは古い中身を返す。
            let (titles, failing) = state.withLock { state in
                state.requests += 1
                return (state.titles, state.failing)
            }
            if let gate { try await gate.wait() }
            if failing { throw URLError(.notConnectedToInternet) }
            return titles.map { ServerFilter(id: $0, title: $0, context: [.home], filterAction: .hide, expiresAt: nil, keywords: []) }
        }
    }

    private func makeCache(_ server: Server) -> ServerFilterCache {
        ServerFilterCache(label: "filters") { try await server.fetch() }
    }

    /// 読んでいなければ、求められたときに読む。読んだフィルターのリストはキャッシュし、次は送らずに返す。
    @Test func latestLoadsOnceAndRemembers() async throws {
        let server = Server(titles: ["a"])
        let cache = makeCache(server)

        #expect(cache.value == nil)
        #expect(try await cache.latest().map(\.title) == ["a"])
        #expect(try await cache.latest().map(\.title) == ["a"])
        #expect(cache.value?.map(\.title) == ["a"])
        #expect(server.requests == 1)
    }

    /// 前と同じ値を読んだときも`onLoad`で渡す。
    @Test func onLoadReportsSameValueAgain() async throws {
        let cache = makeCache(Server(titles: ["a"]))
        var loaded: [[String]] = []
        cache.onLoad = { loaded.append($0.map(\.title)) }

        _ = try await cache.latest()
        cache.reload(purpose: .action)
        _ = try await cache.latest()
        #expect(loaded == [["a"], ["a"]])
    }

    /// 読めたら、読んだ値を`onLoad`で渡す。後から始めた再読み込みに追い越された古い応答と、読めなかったときは渡さない。
    @Test func onLoadReportsOnlyLatestSuccess() async throws {
        let server = Server(titles: ["a"], holds: true)
        let cache = makeCache(server)
        var reported: [[String]] = []
        cache.onLoad = { reported.append($0.map(\.title)) }

        cache.reload(purpose: .action)
        try await waitUntil { server.requests == 1 }
        server.setTitles(["b"])
        cache.reload(purpose: .action)
        try await waitUntil { server.requests == 2 }
        server.gate?.open()
        _ = try await cache.latest()
        #expect(reported == [["b"]])

        server.fail(true)
        cache.reload(purpose: .action)
        _ = try? await cache.latest()
        #expect(reported == [["b"]])
    }

    /// 再読み込みは、渡した目的を名乗って読む。まだ読んでいないフィルターのリストを待つときは、待っている側が名乗った目的で読む。
    @Test func reloadDeclaresPurpose() async throws {
        let purposes = Mutex<[RequestPurpose?]>([])
        let cache = ServerFilterCache(label: "filters") {
            purposes.withLock { $0.append(RequestPurpose.current) }
            return []
        }
        _ = try await RequestPurpose.$current.withValue(.display) { try await cache.latest() }
        cache.reload(purpose: .prefetch)
        _ = try await cache.latest()
        #expect(purposes.withLock { $0 } == [.display, .prefetch])
    }

    /// メニューを開くたびの再読み込みは、再読み込みしている途中なら重ねて送らない。読み終えるまでは、キャッシュしているフィルターのリストをそのまま返す。
    @Test func refreshDoesNotOverlapAndKeepsKnownFilters() async throws {
        let server = Server(titles: ["a"])
        let cache = makeCache(server)
        _ = try await cache.latest()
        server.setTitles(["a", "b"])

        cache.refresh(purpose: .action)
        cache.refresh(purpose: .action)
        #expect(cache.value?.map(\.title) == ["a"])
        #expect(try await cache.latest().map(\.title) == ["a", "b"])
        #expect(server.requests == 2)
    }

    /// フィルターを変えたあとの再読み込みは、変える前に始めた再読み込みの応答で古いフィルターのリストに戻さない。待っている側は、新しい再読み込みの結果を受け取る。
    @Test func reloadSupersedesEarlierReload() async throws {
        let server = Server(titles: ["old"], holds: true)
        let cache = makeCache(server)
        cache.refresh(purpose: .action)
        try await waitUntil { server.requests == 1 }
        let waiting = Task { try await cache.latest() }

        server.setTitles(["new"])
        cache.reload(purpose: .action)
        try await waitUntil { server.requests == 2 }
        try #require(server.gate).open()

        #expect(try await waiting.value.map(\.title) == ["new"])
        #expect(cache.value?.map(\.title) == ["new"])
    }

    /// 読めなかったら、キャッシュしているフィルターのリストを残して投げる。
    @Test func failureKeepsKnownFilters() async throws {
        let server = Server(titles: ["a"])
        let cache = makeCache(server)
        _ = try await cache.latest()
        server.fail(true)

        cache.reload(purpose: .action)
        await #expect(throws: URLError.self) { try await cache.latest() }
        #expect(cache.value?.map(\.title) == ["a"])
    }

    /// リクエストごとに別の門で止め、届く順を決められる。`responses`のn番目が、n番目のリクエストの結果になる。nilなら失敗する。
    private final class OrderedServer: Sendable {
        let gates: [Gate]
        private let responses: [[String]?]
        private let count = Mutex(0)

        init(_ responses: [[String]?]) {
            self.responses = responses
            gates = responses.map { _ in Gate() }
        }

        var requests: Int { count.withLock { $0 } }

        func fetch() async throws -> [ServerFilter] {
            let index = count.withLock { count in
                defer { count += 1 }
                return count
            }
            try await gates[index].wait()
            guard let titles = responses[index] else { throw URLError(.notConnectedToInternet) }
            return titles.map { ServerFilter(id: $0, title: $0, context: [.home], filterAction: .hide, expiresAt: nil, keywords: []) }
        }
    }

    /// 待っている間に後から始めた再読み込みが先に届いても、先に始めた再読み込みの古いフィルターのリストを返さない。
    @Test func latestReturnsNewerReloadEvenWhenItFinishesFirst() async throws {
        let server = OrderedServer([["old"], ["new"]])
        let cache = ServerFilterCache(label: "filters") { try await server.fetch() }
        cache.refresh(purpose: .action)
        try await waitUntil { server.requests == 1 }
        let waiting = Task { try await cache.latest() }
        cache.reload(purpose: .action)
        try await waitUntil { server.requests == 2 }

        server.gates[1].open()
        try await waitUntil { cache.value != nil }
        server.gates[0].open()

        #expect(try await waiting.value.map(\.title) == ["new"])
        #expect(cache.value?.map(\.title) == ["new"])
    }

    /// 先に始めた再読み込みが失敗しても、後から始めた再読み込みが読めていれば、そのフィルターのリストを返す。
    @Test func latestIgnoresFailureOfSupersededReload() async throws {
        let server = OrderedServer([nil, ["new"]])
        let cache = ServerFilterCache(label: "filters") { try await server.fetch() }
        cache.refresh(purpose: .action)
        try await waitUntil { server.requests == 1 }
        let waiting = Task { try await cache.latest() }
        cache.reload(purpose: .action)
        try await waitUntil { server.requests == 2 }

        server.gates[0].open()
        server.gates[1].open()

        #expect(try await waiting.value.map(\.title) == ["new"])
    }

    /// 止めたら、走っている再読み込みを取り消し、以後は読まない。ログアウトのあとに前のアカウントで通信し続けないため。
    @Test func closeCancelsReloadAndStopsLoading() async throws {
        let server = OrderedServer([["a"], ["b"]])
        let cache = ServerFilterCache(label: "filters") { try await server.fetch() }
        cache.refresh(purpose: .action)
        try await waitUntil { server.requests == 1 }
        let waiting = Task { try await cache.latest() }

        cache.close()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        cache.reload(purpose: .action)
        #expect(server.requests == 1)
    }
}
