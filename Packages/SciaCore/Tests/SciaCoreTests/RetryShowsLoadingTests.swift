import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 読み込めなかったあとに使う人が頼んだ再読み込みは、応答を待たずに読み込み中に戻す。同じ理由でまた失敗しても、選択したことが伝わるようにするため。
/// 失敗を画面いっぱいに出す、お知らせと設定の4つの画面のモデルが同じ決まりに従う。
@MainActor
struct RetryShowsLoadingTests {
    /// 決めた回だけ失敗し、`gate`があれば、開くまで応答を待たせるサーバー。
    private final class Server: Sendable {
        private struct State {
            var failsNext = false
            var gate: Gate?
        }

        private let state = Mutex(State())

        /// 次の1回だけ失敗し、そのあとは`gate`が開くまで応答を待たせる。
        func failNext(thenWaitFor gate: Gate? = nil) {
            state.withLock { $0 = State(failsNext: true, gate: gate) }
        }

        func respond() async throws {
            let (fails, gate) = state.withLock { state in
                defer { state.failsNext = false }
                return (state.failsNext, state.gate)
            }
            if fails { throw MastodonAPIError(statusCode: 403, message: "This action is not allowed") }
            try await gate?.wait()
        }
    }

    private enum Phase {
        case loading, loaded, failed
    }

    private func expectRetryShowsLoading(_ server: Server, phase: () -> Phase, reload: (RequestPurpose) -> Task<Void, Never>?) async throws {
        let gate = Gate()
        server.failNext(thenWaitFor: gate)
        await reload(.action)?.value
        #expect(phase() == .failed)

        // 自動の読み込みは、前の失敗を出したまま始める。
        _ = reload(.display)
        try await waitUntil { gate.waiterCount == 1 }
        #expect(phase() == .failed)

        // その途中で頼まれても、走っている読み込みに任せるだけにせず、すぐ戻す。
        let retrying = reload(.action)
        #expect(phase() == .loading)

        gate.open()
        await retrying?.value
        #expect(phase() == .loaded)
    }

    @Test func announcements() async throws {
        let server = Server()
        let model = AnnouncementsModel(
            operations: .init(
                list: {
                    try await server.respond()
                    return AnnouncementList(announcements: [])
                },
                dismiss: { _ in }, addReaction: { _, _ in }, removeReaction: { _, _ in }
            ),
            streamingHub: nil,
            tasks: TaskScope()
        )
        try await expectRetryShowsLoading(server, phase: {
            switch model.contentState {
            case .loading: .loading
            case .loaded: .loaded
            case .failed: .failed
            }
        }, reload: { purpose in
            purpose == .action ? model.refresh() : model.reload(purpose: purpose)
        })
    }

    // MARK: - 設定の画面

    enum SettingsScreen: CaseIterable {
        case filters, domainBlocks, postingDefaults, notificationPolicy
    }

    /// 設定の画面のモデルが、どれも同じ形で持つもの。
    @MainActor
    private struct Settings {
        /// 読めた値があるか。
        let hasValue: () -> Bool
        let loadFailure: () -> ErrorPresentation?
        let reload: (RequestPurpose) -> Task<Void, Never>?

        /// 設定の画面が選ぶ順。読めた値、失敗、読み込み中の順に、あるものを出す。
        var phase: Phase { hasValue() ? .loaded : loadFailure() != nil ? .failed : .loading }

        init(_ screen: SettingsScreen, _ server: Server) {
            switch screen {
            case .filters:
                let model = FiltersModel(
                    api: .init(
                        load: {
                            try await server.respond()
                            return []
                        },
                        save: { _ in throw CancellationError() },
                        delete: { _ in }
                    ),
                    tasks: TaskScope()
                )
                hasValue = { model.filters != nil }
                loadFailure = { model.loadFailure }
                reload = { model.reload(purpose: $0) }
            case .domainBlocks:
                let model = DomainBlocksModel(
                    api: .init(
                        load: { _ in
                            try await server.respond()
                            return DomainBlockPage(domains: ["a.example"], nextMaxID: nil)
                        },
                        block: { _ in },
                        unblock: { _ in }
                    ),
                    tasks: TaskScope()
                )
                hasValue = { model.domains != nil }
                loadFailure = { model.loadFailure }
                reload = { model.reload(purpose: $0) }
            case .postingDefaults:
                let model = PostingDefaultsModel(
                    api: .init(
                        load: {
                            try await server.respond()
                            return ServerPreferences(defaultVisibility: .public, defaultSensitive: false, expandsSpoilers: false)
                        },
                        save: { _ in nil }
                    ),
                    tasks: TaskScope()
                )
                hasValue = { model.preferences != nil }
                loadFailure = { model.loadFailure }
                reload = { model.reload(purpose: $0) }
            case .notificationPolicy:
                let transport = RoutedTransport { _ in
                    try await server.respond()
                    return (200, Data(#"{"for_not_following":"accept","for_not_followers":"accept","for_new_accounts":"accept","for_private_mentions":"filter","for_limited_accounts":"filter","summary":{"pending_requests_count":0,"pending_notifications_count":0}}"#.utf8))
                }
                let model = NotificationPolicyModel(client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: TaskScope())
                hasValue = { model.policy != nil }
                loadFailure = { model.loadFailure }
                reload = { model.reload(purpose: $0) }
            }
        }
    }

    @Test(arguments: SettingsScreen.allCases)
    func settings(screen: SettingsScreen) async throws {
        let server = Server()
        let settings = Settings(screen, server)
        try await expectRetryShowsLoading(server, phase: { settings.phase }, reload: settings.reload)
    }

    /// 読めた値があるときの再読み込みに失敗したら、値を残したまま、理由も読めるようにする。次に読めたら消す。
    /// 理由を読めないと、別のUIでは、古いかもしれない値が最新のように見える。
    @Test(arguments: SettingsScreen.allCases)
    func failureIsReadableWithValue(screen: SettingsScreen) async throws {
        let server = Server()
        let settings = Settings(screen, server)
        await settings.reload(.action)?.value
        try #require(settings.hasValue() && settings.loadFailure() == nil)

        server.failNext()
        await settings.reload(.display)?.value
        #expect(settings.hasValue())
        #expect(settings.loadFailure() != nil)

        await settings.reload(.display)?.value
        #expect(settings.loadFailure() == nil)
    }
}
