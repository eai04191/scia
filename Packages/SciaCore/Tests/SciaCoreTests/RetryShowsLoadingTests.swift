import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// 読み込めなかったあとに使う人が頼んだ再読み込みは、応答を待たずに読み込み中に戻す。同じ理由でまた失敗しても、選択したことが伝わるようにするため。
/// 失敗を画面いっぱいに出す、お知らせと設定の4つの画面のモデルが同じ決まりに従う。
@MainActor
struct RetryShowsLoadingTests {
    /// 1回目は失敗し、2回目からは`gate`が開くまで応答を待たせるサーバー。
    private final class Server: Sendable {
        let gate = Gate()
        private let attempts = Mutex(0)

        func respond() async throws {
            let isFirst = attempts.withLock { attempts in
                attempts += 1
                return attempts == 1
            }
            if isFirst { throw MastodonAPIError(statusCode: 403, message: "This action is not allowed") }
            try await gate.wait()
        }
    }

    private enum Phase {
        case loading, loaded, failed

        /// 設定の画面が選ぶ順。読めた値、失敗、読み込み中の順に、あるものを出す。
        init(hasValue: Bool, failure: ErrorPresentation?) {
            self = hasValue ? .loaded : failure != nil ? .failed : .loading
        }
    }

    private func expectRetryShowsLoading(
        _ server: Server,
        phase: () -> Phase,
        reload: (RequestPurpose) -> Task<Void, Never>?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        await reload(.action)?.value
        #expect(phase() == .failed, sourceLocation: sourceLocation)

        // 自動の読み込みは、前の失敗を出したまま始める。
        _ = reload(.display)
        try await waitUntil({ server.gate.waiterCount == 1 }, sourceLocation: sourceLocation)
        #expect(phase() == .failed, sourceLocation: sourceLocation)

        // その途中で頼まれても、走っている読み込みに任せるだけにせず、すぐ戻す。
        let retrying = reload(.action)
        #expect(phase() == .loading, sourceLocation: sourceLocation)

        server.gate.open()
        await retrying?.value
        #expect(phase() == .loaded, sourceLocation: sourceLocation)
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

    @Test func filters() async throws {
        let server = Server()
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
        try await expectRetryShowsLoading(server, phase: { Phase(hasValue: model.filters != nil, failure: model.loadFailure) }, reload: { model.reload(purpose: $0) })
    }

    @Test func domainBlocks() async throws {
        let server = Server()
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
        try await expectRetryShowsLoading(server, phase: { Phase(hasValue: model.domains != nil, failure: model.loadFailure) }, reload: { model.reload(purpose: $0) })
    }

    @Test func postingDefaults() async throws {
        let server = Server()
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
        try await expectRetryShowsLoading(server, phase: { Phase(hasValue: model.preferences != nil, failure: model.loadFailure) }, reload: { model.reload(purpose: $0) })
    }

    @Test func notificationPolicy() async throws {
        let server = Server()
        let transport = RoutedTransport { _ in
            try await server.respond()
            return (200, Data(#"{"for_not_following":"accept","for_not_followers":"accept","for_new_accounts":"accept","for_private_mentions":"filter","for_limited_accounts":"filter","summary":{"pending_requests_count":0,"pending_notifications_count":0}}"#.utf8))
        }
        let model = NotificationPolicyModel(client: MastodonClient(credential: TimelineModelFixtures.credential(), transport: transport), tasks: TaskScope())
        try await expectRetryShowsLoading(server, phase: { Phase(hasValue: model.policy != nil, failure: model.loadFailure) }, reload: { model.reload(purpose: $0) })
    }
}
