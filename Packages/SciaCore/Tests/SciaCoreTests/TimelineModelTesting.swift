import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// タイムラインのモデルが送った命令を記録する、偽のタイムラインの画面。
@MainActor
final class RecordingTimelineDisplay: TimelineDisplay, StreamingStatusDisplay {
    struct EntriesCall {
        let entries: [TimelineEntry]
        let anchorID: TimelineEntry.ID?
        let topID: TimelineEntry.ID?
        let keepsOffset: Bool
        let animatesRemoval: Bool
        let base: [TimelineEntry]?
        /// `transition(to:fromTop:)`で送られた。
        var isTransition = false
        /// 一番上へ戻してから見せるよう頼まれた。
        var isFromTop = false
    }

    private(set) var entriesCalls: [EntriesCall] = []
    var entries: [TimelineEntry] { entriesCalls.last?.entries ?? [] }
    var statusIDs: [Status.ID] { entries.compactMap(\.status?.id) }
    var gapIDs: [String] { entries.compactMap { if case .gap(let gap) = $0 { gap.id } else { nil } } }
    private(set) var contentState = TimelineContentState.loaded
    private(set) var footerState = TimelineFooterState.idle
    private(set) var unreadCount = 0
    private(set) var isOutageNoticeShown = false
    private(set) var loadingGapIDs: Set<String> = []
    private(set) var gapFailures: [String: ErrorPresentation] = [:]
    /// 最後に伝えられた接続の状態。一度も伝えられていなければ、外側がnil。
    private(set) var streamingState: ConnectionDiagnostics.StreamingState??
    private(set) var catchUp: CatchUpStatus?
    private(set) var arrivalRate: ArrivalRate?
    /// 送られた命令の数。止めたあとに何も送られないことを確かめるのに使う。
    private(set) var commandCount = 0
    var isUserInteracting = false
    var anchorID: TimelineEntry.ID?
    /// 次に行のある並びを渡されたら、その中で1度だけ呼ぶ。`TimelineViewController`が、並びを渡された中で末尾に近い行を描き、続きを頼み返すのをまねる。
    var onceWhenShowingEntries: (() -> Void)?

    func setEntries(_ entries: [TimelineEntry], keeping anchorID: TimelineEntry.ID?, placingAtTop topID: TimelineEntry.ID?, keepsOffset: Bool, cause: TimelineChangeCause, keepingRowContentsOf base: [TimelineEntry]?) {
        commandCount += 1
        entriesCalls.append(EntriesCall(entries: entries, anchorID: anchorID, topID: topID, keepsOffset: keepsOffset, animatesRemoval: cause.animatesRemoval, base: base))
        didShowEntries()
    }

    func transition(to entries: [TimelineEntry], fromTop: Bool) {
        commandCount += 1
        entriesCalls.append(EntriesCall(entries: entries, anchorID: nil, topID: nil, keepsOffset: !fromTop, animatesRemoval: false, base: nil, isTransition: true, isFromTop: fromTop))
        didShowEntries()
    }

    private func didShowEntries() {
        guard !entries.isEmpty, let action = onceWhenShowingEntries else { return }
        onceWhenShowingEntries = nil
        action()
    }

    func setContentState(_ state: TimelineContentState) {
        commandCount += 1
        contentState = state
    }

    func setFooterState(_ state: TimelineFooterState) {
        commandCount += 1
        footerState = state
    }

    func setGapStates(loading ids: Set<String>, failures: [String: ErrorPresentation]) {
        commandCount += 1
        loadingGapIDs = ids
        gapFailures = failures
    }

    func setUnreadCount(_ count: Int, isLowerBound: Bool) {
        commandCount += 1
        unreadCount = count
    }

    func setOutageNotice(_ isShown: Bool) {
        commandCount += 1
        isOutageNoticeShown = isShown
    }

    func prefetchAvatars(of entries: [TimelineEntry]) {}

    /// 開くまで、アバターの待ちを終えない。
    var avatarGate: Gate?
    /// アバターを待つよう頼まれた行。頼まれた順。
    private(set) var avatarWaits: [[TimelineEntry.ID]] = []

    func waitForAvatars(of entries: () -> [TimelineEntry], within timeout: Duration) async {
        avatarWaits.append(entries().map(\.id))
        try? await avatarGate?.wait()
    }

    func currentAnchorID() -> TimelineEntry.ID? { anchorID }

    func setState(_ state: ConnectionDiagnostics.StreamingState?) {
        streamingState = .some(state)
    }

    func setCatchUp(_ status: CatchUpStatus) {
        catchUp = status
    }

    func setArrivalRate(_ rate: ArrivalRate) {
        arrivalRate = rate
    }
}

/// リクエストのパスごとに応答を決め、受け取ったリクエストを記録するHTTPTransport。
final class RoutedTransport: HTTPTransport {
    private let respond: @Sendable (URLRequest) async throws -> (Int, Data)
    private let state = Mutex<[URLRequest]>([])

    init(_ respond: @escaping @Sendable (URLRequest) async throws -> (Int, Data)) {
        self.respond = respond
    }

    var requests: [URLRequest] { state.withLock { $0 } }

    func requests(to path: String) -> [URLRequest] {
        requests.filter { $0.url?.path() == path }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        state.withLock { $0.append(request) }
        let (statusCode, body) = try await respond(request)
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: ["Content-Type": "application/json"]))
        return (body, response)
    }
}

/// タイムラインのモデルのテストで使う、決まった投稿と接続。
enum TimelineModelFixtures {
    static func credential() -> Credential {
        Credential(
            instance: URL(filePath: "/"),
            accessToken: "token",
            clientID: "client-id",
            clientSecret: "client-secret",
            accountID: "1",
            username: "alice"
        )
    }

    /// `credential()`のアカウントでの、ハンドルの比べ方。
    /// - Parameter domain: サーバーのドメイン。nilなら読めない。
    @MainActor static func handles(domain: String? = nil) -> HandleMatcher {
        HandleMatcher(server: credential().server, knownDomain: { nil }, loadDomain: {
            guard let domain else { throw URLError(.notConnectedToInternet) }
            return domain
        })
    }

    static func status(_ id: Int) throws -> Status {
        let avatar = try #require(URL(string: "https://example.social/avatars/bob.png"))
        return Status(
            id: String(id),
            createdAt: Date(timeIntervalSince1970: TimeInterval(1_700_000_000 + id)),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: avatar),
            content: "<p>\(id)</p>",
            spoilerText: "",
            url: nil
        )
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// 投稿の配列を、APIの応答の本文にする。
    static func body(_ ids: [Int]) throws -> Data {
        try encoder().encode(ids.map(status))
    }

    static func body(_ statuses: [Status]) throws -> Data {
        try encoder().encode(statuses)
    }

    /// 1件の投稿を、APIの応答の本文にする。
    static func body(_ status: Status) throws -> Data {
        try encoder().encode(status)
    }

    /// 投稿を、ストリーミングの`update`イベントのテキストにする。
    static func updateMessage(_ id: Int, stream: [String] = ["user"]) throws -> String {
        let payload = String(decoding: try encoder().encode(status(id)), as: UTF8.self)
        let envelope = try JSONSerialization.data(withJSONObject: ["stream": stream, "event": "update", "payload": payload])
        return String(decoding: envelope, as: UTF8.self)
    }

    /// 通知を、ストリーミングの`notification`イベントのテキストにする。
    static func notificationMessage(_ json: String) throws -> String {
        let envelope = try JSONSerialization.data(withJSONObject: ["stream": ["user"], "event": "notification", "payload": json])
        return String(decoding: envelope, as: UTF8.self)
    }

    /// 決まった接続につなぐハブ。再接続、ポーリング、切断のイベントは、渡した時計を進めない限り起きない。
    /// 既定ではつながらない。つながるのはモデルの処理の外で非同期に進むので、つながったときの補完がテストの数える読み込みに、いつ混ざるか決まらないため。
    /// つながったあとの振る舞いを確かめるテストは、`ScriptedConnector`を渡し、`hub.isConnected`を待つ。
    @MainActor
    static func hub(_ connector: ScriptedConnector = .neverConnecting(), clock: TestClock = TestClock()) -> StreamingHub {
        let client = StreamingClient(credential: credential(), connector: connector)
        let policy = ReconnectingStream.Policy(initialRetryDelay: .seconds(3600), maxRetryDelay: .seconds(3600), pingInterval: .seconds(3600), pingTimeout: .seconds(5))
        let live = LiveUpdates.Policy(pollingInterval: .seconds(3600), outageNoticeDelay: .seconds(3600))
        return StreamingHub(reconnectPolicy: policy, livePolicy: { live }, clock: clock) {
            try await client.open(baseURL: URL(filePath: "/"))
        }
    }
}

extension AccountSession {
    /// テストのセッション。設定の保存先を`TestScratch`で作るので、使うテストかスイートに`.scratch`を付ける。
    /// - Parameter http: APIの外の通信の口。省略すると、`transport`で送る。
    static func testing(
        credential: Credential = TimelineModelFixtures.credential(),
        transport: any HTTPTransport,
        connector: any WebSocketConnector = StubWebSocketConnector(messages: []),
        http: HTTPClient? = nil,
        settings: AppSettings? = nil,
        defaults: UserDefaults? = nil,
        signedInAccounts: SignedInAccounts? = nil,
        translation: StatusTranslationSetup? = nil,
        clock: any Clock<Duration> = TestClock(),
        now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) }
    ) -> AccountSession {
        let defaults = defaults ?? TestScratch.defaults("AccountSession.testing")
        return AccountSession(
            credential: credential,
            transport: transport,
            connector: connector,
            http: http ?? HTTPClient(transport: transport, retry: RetryPolicy(maxRetries: 0, initialDelay: .zero), clock: clock, now: now),
            settings: settings ?? AppSettings(defaults: defaults),
            defaults: defaults,
            signedInAccounts: signedInAccounts,
            tuning: TuningStore(defaults: nil),
            translation: translation,
            clock: clock,
            now: now
        )
    }
}
