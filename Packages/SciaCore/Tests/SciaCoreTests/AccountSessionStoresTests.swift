import Foundation
import SciaTesting
import Synchronization
import Testing
@testable import SciaCore

/// セッションが持つコンポーネントと開始時の手順。UIごとに作成・呼び出しをしなくても、同じものが同じ順で動くことを確かめる。
@Suite(.scratch)
@MainActor
struct AccountSessionStoresTests {
    private final class EchoTranslator: StatusTranslating {
        let targets = Mutex<[String]>([])

        func translate(_ parts: [TranslationPart], from source: String, to target: String, strategy: TranslationStrategy) async throws -> [TranslationPart] {
            targets.withLock { $0.append(target) }
            return parts
        }
    }

    nonisolated private static let instance = Data(#"{"version":"4.7.3","configuration":{"urls":{"streaming":"wss://streaming.example.social"}}}"#.utf8)
    nonisolated private static let preferences = Data(#"{"posting:default:visibility":"public","posting:default:sensitive":false,"posting:default:language":null,"reading:expand:spoilers":false,"reading:autoplay:gifs":true}"#.utf8)

    private func transport() -> RoutedTransport {
        RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v2/instance": (200, Self.instance)
            case "/api/v1/preferences": (200, Self.preferences)
            default: (404, Data())
            }
        }
    }

    private func status(language: String) -> Status {
        Status(id: "1", createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil), content: "<p>Hello</p>", spoilerText: "", language: language, url: nil)
    }

    /// 開始しただけでは通信しない。サーバー情報は、最初のタイムラインを読み終えてから`loadServerInfo()`で取得するため。
    @Test func startSendsNoRequests() async throws {
        let transport = transport()
        let session = AccountSession.testing(transport: transport)
        defer { session.close() }

        session.start { 0 }
        // 受信したユーザー情報、レート制限の解除、電波の回復の3つを、セッションを閉じるまで購読する。
        #expect(session.tasks.runningCount == 3)
        #expect(transport.requests.isEmpty)

        session.loadServerInfo()
        try await waitUntil { session.diagnostics.serverVersion != nil }
        #expect(!transport.requests.isEmpty)
    }

    /// 開始してサーバー情報を読むと、サーバーのバージョンを接続状態に記録し、アカウント設定を読み込んでアニメーション再生の設定を保存する。
    @Test func startLoadsServerVersionAndRemembersServerAnimations() async throws {
        let defaults = TestScratch.defaults("AccountSessionStoresTests.start")
        let settings = AppSettings(defaults: defaults)
        let session = AccountSession.testing(transport: transport(), settings: settings, defaults: defaults)
        defer { session.close() }
        var loaded: ServerPreferences?
        session.onPreferencesLoad = { loaded = $0 }

        session.start { 0 }
        session.loadServerInfo()
        try await waitUntil { session.diagnostics.serverVersion != nil && loaded != nil }

        #expect(session.diagnostics.serverVersion == "4.7.3")
        #expect(loaded?.autoplaysAnimations == true)
        // 次の起動では、再読み込みする前から、保存した値で描画する。
        let next = AppSettings(defaults: defaults)
        next.followServerPreferences(of: session.credential.handle)
        #expect(next.animatesAvatars == settings.animatesAvatars)
    }

    /// 起動してサーバー情報を読み込み、ストリーミングに接続するまでに、サーバー情報（`api/v2/instance`）は1回だけ取得し、`api/v1/instance`は取得しない。
    /// バージョン、投稿欄の上限、機能の有無、表示用ドメイン、ストリーミングの接続先はすべて同じレスポンスを使う。
    @Test func startupReadsInstanceOnce() async throws {
        let transport = RoutedTransport { request in
            switch request.url?.path() {
            case "/api/v2/instance": (200, Data(#"{"domain":"example.social","version":"4.7.3","configuration":{"urls":{"streaming":"wss://streaming.example.social"},"statuses":{"max_characters":1000}}}"#.utf8))
            case "/api/v1/preferences": (200, Self.preferences)
            default: (404, Data())
            }
        }
        let session = AccountSession.testing(transport: transport, connector: ScriptedConnector([.init()]))
        defer { session.close() }
        var capabilities: ServerCapabilities?
        session.onCapabilitiesLoad = { capabilities = $0 }

        session.start { 0 }
        session.loadServerInfo()
        let subscription = session.streamingHub.subscribe(StreamingSubscription(stream: "user")) { _ in }
        defer { subscription.cancel() }
        try await waitUntil { session.diagnostics.serverVersion != nil && capabilities != nil && session.diagnostics.streaming == .connected }
        let configuration = await session.loadInstanceConfiguration()
        let domain = await session.loadUserDisplayDomain()

        #expect(configuration?.maxCharacters == 1000)
        #expect(domain == "example.social")
        #expect(capabilities == .mastodon)
        #expect(transport.requests(to: "/api/v2/instance").count == 1)
        #expect(transport.requests(to: "/api/v1/instance").isEmpty)
    }

    /// ストリーミングの状態は、UIが渡さなくても、接続の状態の画面に出す値と、タイムラインと通知に届く。つながったあとに作ったものにも、今の状態が届く。
    @Test func streamingStateReachesDiagnosticsAndTimelines() async throws {
        let session = AccountSession.testing(transport: transport(), connector: ScriptedConnector([.init()]))
        defer { session.close() }
        let tuning = TuningStore(defaults: nil)
        func makeFeed(_ feed: TimelineFeed) -> (FeedTimelineModel, RecordingTimelineDisplay) {
            let model = FeedTimelineModel(feed: feed, session: session, tuning: tuning, clock: TestClock(), now: SystemTime.now)
            let display = RecordingTimelineDisplay()
            model.streamingStatus = display
            return (model, display)
        }
        let (home, homeDisplay) = makeFeed(.home)
        let notifications = NotificationsModel(session: session, tuning: tuning, clock: TestClock(), now: SystemTime.now)
        let notificationsDisplay = RecordingTimelineDisplay()
        notifications.streamingStatus = notificationsDisplay
        #expect(homeDisplay.streamingState == .some(nil), "まだつなぎに行っていない")

        let subscription = session.streamingHub.subscribe(StreamingSubscription(stream: "user")) { _ in }
        defer { subscription.cancel() }
        try await waitUntil { session.diagnostics.streaming == .connected }

        #expect(session.diagnostics.streamingSubscriptions.map(\.stream) == ["user"])
        #expect(homeDisplay.streamingState == .connected)
        #expect(notificationsDisplay.streamingState == .connected)
        let (local, localDisplay) = makeFeed(.local)
        #expect(localDisplay.streamingState == .connected)
        withExtendedLifetime((home, notifications, local)) {}
    }

    /// 処理できなかった画像の形式は、読めたサーバーのバージョンで記録し、同じバージョンの間は送信しない形式として返す。
    @Test func composeMediaServiceRemembersUnprocessableFormatForServerVersion() async throws {
        let session = AccountSession.testing(transport: transport())
        defer { session.close() }
        session.start { 0 }
        session.loadServerInfo()
        try await waitUntil { session.diagnostics.serverVersion != nil }
        let media: ComposeMediaService = session.composeMediaService { _ in nil }

        media.recordUnprocessableImageType("image/heic")

        #expect(media.unprocessableImageTypes() == ["image/heic"])
        #expect(session.mediaFormats.mimeTypes(serverVersion: "4.7.3") == ["image/heic"])
        #expect(session.mediaFormats.mimeTypes(serverVersion: "4.8.0").isEmpty)
    }

    /// 送信前にリサイズするサイズは、サービスを生成したあとに設定を変えても、その時点の設定を参照する。
    @Test func composeMediaServiceReadsCurrentUploadSize() throws {
        let defaults = TestScratch.defaults("AccountSessionStoresTests.preparation")
        let settings = AppSettings(defaults: defaults)
        let session = AccountSession.testing(transport: transport(), settings: settings, defaults: defaults)
        defer { session.close() }
        let media: ComposeMediaService = session.composeMediaService { _ in nil }
        let other = try #require(ImageUploadSize.allCases.first { $0 != settings.imageUploadSize })

        settings.imageUploadSize = other

        #expect(media.preparation().imageSize == other)
    }

    /// 翻訳コンポーネントを渡さないUIでは、自動翻訳のストアを作らない。
    @Test func noTranslationStoreWithoutTranslator() {
        let session = AccountSession.testing(transport: transport())
        defer { session.close() }

        #expect(session.translations == nil)
    }

    /// 自動翻訳の設定を変えたら、セッションがストアへ反映してからUIに通知する。反映前の言語の投稿は翻訳せず、反映後は翻訳する。
    @Test func translationSettingsReachStoreBeforeUI() async throws {
        let defaults = TestScratch.defaults("AccountSessionStoresTests.translation")
        let settings = AppSettings(defaults: defaults)
        settings.isAutoTranslationEnabled = true
        settings.autoTranslationLanguages = []
        let translator = EchoTranslator()
        let session = AccountSession.testing(
            transport: transport(),
            settings: settings,
            defaults: defaults,
            translation: StatusTranslationSetup(translator: translator, targetLanguage: { "ja" }, strategy: { .lowLatency })
        )
        defer { session.close() }
        let translations = try #require(session.translations)
        let source = TranslationSource(status(language: "en"))
        translations.request([source])
        #expect(!translations.isTranslating(source))
        var notified = 0
        session.onTranslationSettingsChange = { notified += 1 }

        settings.autoTranslationLanguages = ["en"]
        try await waitUntil { notified == 1 }
        translations.request([source])

        try await waitUntil { translator.targets.withLock { $0 } == ["ja"] }
    }

    /// 「リストに追加」のAPIは、相手との関係が返らなければ、見つからなかったユーザーのハンドルをエラーに含める。
    @Test func listMembershipAPIReportsMissingRelationship() async throws {
        let session = AccountSession.testing(transport: RoutedTransport { request in
            request.url?.path() == "/api/v1/accounts/relationships" ? (200, Data("[]".utf8)) : (404, Data())
        })
        defer { session.close() }
        let api = session.listMembershipAPI(accountID: "9", acct: "carol@remote.example")

        let error = await #expect(throws: ProfileNotFound.self) {
            try await RequestPurpose.$current.withValue(.action) { try await api.relationship() }
        }

        #expect(error == ProfileNotFound(acct: "carol@remote.example"))
    }

    /// 閉じたら、セッションが持つキャッシュが始めた通信も止める。
    @Test func closingStopsAccountAndRelationshipLoads() async throws {
        let gate = Gate()
        let session = AccountSession.testing(transport: RoutedTransport { _ in
            try await gate.wait()
            return (200, Data("[]".utf8))
        })
        session.relationships.reload(["9"], purpose: .action)
        try await waitUntil { gate.waiterCount == 1 }

        session.close()

        try await waitUntil { gate.waiterCount == 0 }
    }
}
