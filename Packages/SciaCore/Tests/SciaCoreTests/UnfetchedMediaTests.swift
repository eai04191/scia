import Foundation
import Testing
@testable import SciaCore

@Suite(.requestPurpose(.action))
struct UnfetchedMediaTests {
    private static let proxy = URL(string: "https://home.example/media_proxy/1/original")!
    private static let origin = URL(string: "https://origin.example/files/1.mp3")!

    private static let attachment = MediaAttachment(id: "1", type: .unknown("unknown"), url: proxy, previewUrl: URL(string: "https://home.example/media_proxy/1/small"), remoteUrl: origin, description: "鳥の声", blurhash: "LEHV6nWB2yk8")

    private static func head(_ type: String, length: String? = nil, statusCode: Int = 200) -> StubTransport.Response {
        var headers = ["Content-Type": type]
        headers["Content-Length"] = length
        return StubTransport.Response(statusCode: statusCode, body: Data(), headers: headers)
    }

    // MARK: 問い合わせ

    @Test func ownServerProbeReadsTypeAndSize() async throws {
        let transport = StubTransport([Self.head("audio/mpeg", length: "5172217")])
        let probe = try await UnfetchedMediaResolver(client: HTTPClient(transport: transport)).probeOwnServer(Self.attachment)
        #expect(probe == .displayable(MediaFileHead(url: Self.proxy, kind: .audio, byteCount: 5_172_217)))
        let requests = await transport.requests
        #expect(requests.map(\.url) == [Self.proxy])
        #expect(requests.map(\.httpMethod) == ["HEAD"])
    }

    @Test func originProbeAsksRemoteURL() async throws {
        let transport = StubTransport([Self.head("image/jpeg")])
        let probe = try await UnfetchedMediaResolver(client: HTTPClient(transport: transport)).probeOrigin(Self.attachment)
        #expect(probe == .displayable(MediaFileHead(url: Self.origin, kind: .image, byteCount: nil)))
        #expect(await transport.requests.map(\.url) == [Self.origin])
    }

    /// 2xxでも画像・動画・音声でなければ表示できない種類、2xx以外は読めない、と分ける。画面の文言が変わるため。
    @Test(arguments: [
        (StubTransport.Response(statusCode: 200, body: Data(), headers: ["Content-Type": "application/pdf"]), UnfetchedMediaResolver.Probe.undisplayable(mimeType: "application/pdf")),
        (StubTransport.Response(statusCode: 200, body: Data(), headers: ["Content-Type": "image/svg+xml"]), .undisplayable(mimeType: "image/svg+xml")),
        (StubTransport.Response(statusCode: 404, body: Data(), headers: ["Content-Type": "text/html"]), .unreachable),
        (.failure(.timedOut), .unreachable),
    ])
    func classifiesResponses(_ response: StubTransport.Response, expected: UnfetchedMediaResolver.Probe) async throws {
        let transport = StubTransport([response])
        let probe = try await UnfetchedMediaResolver(client: HTTPClient(transport: transport)).probeOwnServer(Self.attachment)
        #expect(probe == expected)
    }

    /// 自分のサーバーの名前と上限は、`url`のホストの`api/v2/instance`から読み、ホストごとにキャッシュする。
    @Test func ownServerReadsDomainAndLimits() async throws {
        let body = Data(#"{"domain":"home.social","configuration":{"media_attachments":{"image_size_limit":16777216,"video_size_limit":103809024}}}"#.utf8)
        let transport = StubTransport([StubTransport.Response(statusCode: 200, body: body, headers: ["Content-Type": "application/json"])])
        let resolver = UnfetchedMediaResolver(client: HTTPClient(transport: transport))
        let server = try await resolver.ownServer(of: Self.attachment)
        #expect(server == UnfetchedMediaServer(name: "home.social", imageSizeLimit: 16_777_216, videoSizeLimit: 103_809_024))
        #expect(try await resolver.ownServer(of: Self.attachment) == server)
        #expect(await transport.requests.map(\.url) == [URL(string: "https://home.example/api/v2/instance")!])
    }

    // MARK: 画面（docs/unfetched-media.mdの「画面」の表）

    private static let server = UnfetchedMediaServer(name: "home.social", imageSizeLimit: 1_000, videoSizeLimit: 5_000)
    private static let smallImage = MediaFileHead(url: origin, kind: .image, byteCount: 800)
    private static let largeImage = MediaFileHead(url: origin, kind: .image, byteCount: 20_000_000)
    private static let unknownSizeImage = MediaFileHead(url: origin, kind: .image, byteCount: nil)
    private static let ownHead = MediaFileHead(url: proxy, kind: .audio, byteCount: nil)
    private static let originHead = smallImage

    private static func state(asksOrigin: Bool = true, own: UnfetchedMediaResolver.Probe? = nil, origin: UnfetchedMediaResolver.Probe? = nil) -> UnfetchedMediaState {
        var state = UnfetchedMediaState(attachment: attachment, asksOrigin: asksOrigin, originServerName: "origin.social")
        state.receiveOwnServerInfo(server)
        if let own { state.receiveOwnServer(own) }
        if let origin { state.receiveOrigin(origin) }
        return state
    }

    private static func status(_ message: String, _ button: UnfetchedMediaState.Button) -> UnfetchedMediaState.Presentation {
        .status(UnfetchedMediaState.Status(message: message, button: button))
    }

    private static let browser = UnfetchedMediaState.Button(action: .openInBrowser, title: "ブラウザで開く")
    private static func load(subtitle: String? = nil, waiting: Bool = false) -> UnfetchedMediaState.Button {
        UnfetchedMediaState.Button(action: .loadFromOrigin, title: "origin.socialから読み込む", subtitle: subtitle, isWaiting: waiting)
    }

    /// 元のサーバーのファイルが自分のサーバーの上限以下と分かれば、何も聞かずに開く。上限を超えるか大きさが分からなければ、大きさを添えたボタンで聞く。
    @Test(arguments: [
        (nil, nil, UnfetchedMediaState.Presentation.waiting),
        (nil, .displayable(smallImage), .open(UnfetchedMediaFile(head: smallImage, source: .origin, readLimit: 1_000))),
        (nil, .displayable(largeImage), .waiting),
        (.displayable(ownHead), .displayable(smallImage), .open(UnfetchedMediaFile(head: ownHead, source: .ownServer))),
        (.undisplayable(mimeType: "application/pdf"), nil, status("PDFファイルはSciaで表示できません", browser)),
        (.unreachable, nil, .waiting),
        (.unreachable, .displayable(smallImage), .open(UnfetchedMediaFile(head: smallImage, source: .origin, readLimit: 1_000))),
        (.unreachable, .displayable(largeImage), status("home.socialから読み込めませんでした", load(subtitle: "画像・20 MB"))),
        (.unreachable, .displayable(unknownSizeImage), status("home.socialから読み込めませんでした", load(subtitle: "画像・サイズ不明"))),
        (.unreachable, .undisplayable(mimeType: "application/x-unknown-sample"), status("このファイル（application/x-unknown-sample）はSciaで表示できません", browser)),
        (.unreachable, .unreachable, status("home.socialとorigin.socialのどちらからも読み込めませんでした", browser)),
    ] as [(UnfetchedMediaResolver.Probe?, UnfetchedMediaResolver.Probe?, UnfetchedMediaState.Presentation)])
    func presentsWithOriginSetting(own: UnfetchedMediaResolver.Probe?, origin: UnfetchedMediaResolver.Probe?, expected: UnfetchedMediaState.Presentation) {
        #expect(Self.state(own: own, origin: origin).presentation == expected)
    }

    /// 動画は、再生で読み進めるので打ち切る大きさを付けない。動画の上限で比べる。
    @Test func opensVideoWithinVideoLimit() {
        let video = MediaFileHead(url: Self.origin, kind: .video, byteCount: 4_000)
        #expect(Self.state(own: .unreachable, origin: .displayable(video)).presentation == .open(UnfetchedMediaFile(head: video, source: .origin)))
    }

    /// 自分のサーバーが上限を返さなければ、比べられないので聞く。
    @Test func asksWhenServerHasNoLimit() {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: true, originServerName: "origin.social")
        state.receiveOwnServerInfo(UnfetchedMediaServer(name: "home.social", imageSizeLimit: nil, videoSizeLimit: nil))
        state.receiveOwnServer(.unreachable)
        state.receiveOrigin(.displayable(Self.largeImage))
        #expect(state.presentation == Self.status("home.socialから読み込めませんでした", Self.load(subtitle: "画像・20 MB")))
    }

    /// 設定がオフなら、ボタンを選択するまで元のサーバーへ問い合わせない。選択したら、応答を待つ間はボタンの中にスピナーを出し、上限以下なら開く。
    @Test func asksOriginOnlyAfterSelectingWhenSettingIsOff() {
        var state = Self.state(asksOrigin: false, own: .unreachable)
        #expect(!state.queriesOrigin)
        #expect(state.presentation == Self.status("home.socialから読み込めませんでした", Self.load()))
        let startsQuery = state.selectOriginButton()
        #expect(startsQuery)
        #expect(state.presentation == Self.status("home.socialから読み込めませんでした", Self.load(waiting: true)))
        state.receiveOrigin(.displayable(Self.smallImage))
        #expect(state.presentation == .open(UnfetchedMediaFile(head: Self.smallImage, source: .origin)))
    }

    /// 自分のサーバーの`url`がなければ、名前も上限も分からないが、待ったままにせず元のサーバーを選べるようにする。
    @Test func withoutOwnURLStillOffersOrigin() {
        let attachment = MediaAttachment(id: "1", type: .unknown("unknown"), url: nil, previewUrl: nil, remoteUrl: Self.origin)
        var state = UnfetchedMediaState(attachment: attachment, asksOrigin: false, originServerName: "origin.social")
        state.receiveOwnServerInfo(nil)
        state.receiveOwnServer(.unreachable)
        #expect(state.presentation == Self.status("読み込めませんでした", Self.load()))
    }

    /// 上限を超えるファイルは、ボタンを選択したら開く。選んだので、打ち切る大きさは付けない。
    @Test func selectingLargeFileOpensIt() {
        var state = Self.state(own: .unreachable, origin: .displayable(Self.largeImage))
        let startsQuery = state.selectOriginButton()
        #expect(!startsQuery)
        #expect(state.presentation == .open(UnfetchedMediaFile(head: Self.largeImage, source: .origin)))
    }

    /// 投稿者のサーバーが分からないか、`remote_url`がなければ、元のサーバーからは読まない。
    @Test func withoutOriginOffersBrowserOnly() {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: true, originServerName: nil)
        state.receiveOwnServerInfo(Self.server)
        state.receiveOwnServer(.unreachable)
        #expect(!state.queriesOrigin)
        #expect(state.presentation == Self.status("home.socialから読み込めませんでした", Self.browser))
    }

    // MARK: 読めた先を記録する

    /// 記録した先で読み、元のサーバーから読めた先は設定がオフなら使わない。オフで元のサーバーへ通信しないため。
    @Test(arguments: [
        (UnfetchedMediaFile.Source.ownServer, false, true),
        (.ownServer, true, true),
        (.origin, true, true),
        (.origin, false, false),
    ])
    @MainActor
    func memoryResolvesRememberedFile(source: UnfetchedMediaFile.Source, asksOrigin: Bool, resolves: Bool) {
        let memory = UnfetchedMediaMemory()
        let head = source == .origin ? Self.originHead : Self.ownHead
        memory.remember(UnfetchedMediaFile(head: head, source: source), for: Self.attachment)
        let resolved = memory.resolving(Self.attachment, asksOrigin: asksOrigin)
        #expect(resolved == (resolves ? Self.attachment.replacingFile(with: head) : Self.attachment))
    }

    /// 何も聞かずに開いた画像の打ち切りの大きさは、記録から開き直すときとタイルにも当てる。HEADの応答より大きいファイルを、開き直して読ませないため。
    @Test @MainActor func memoryKeepsReadLimit() {
        let memory = UnfetchedMediaMemory()
        memory.remember(UnfetchedMediaFile(head: Self.originHead, source: .origin, readLimit: 1_000), for: Self.attachment)
        #expect(memory.readLimit(for: Self.attachment, asksOrigin: true) == 1_000)
    }

    /// 同じIDでも、別のサーバーの添付ファイルには使わない。IDはサーバーごとに振られるため。
    @Test @MainActor func memoryKeepsServersApart() {
        let memory = UnfetchedMediaMemory()
        memory.remember(UnfetchedMediaFile(head: Self.ownHead, source: .ownServer), for: Self.attachment)
        let other = MediaAttachment(id: "1", type: .unknown("unknown"), url: URL(string: "https://other.example/media_proxy/1/original")!, previewUrl: nil, remoteUrl: Self.origin)
        #expect(memory.resolving(other, asksOrigin: true) == other)
    }

    /// 自分のサーバーから読めたら、前に元のサーバーから読めた先より優先する。設定をオフにしても開けるため。
    @Test @MainActor func memoryPrefersLatestFile() {
        let memory = UnfetchedMediaMemory()
        memory.remember(UnfetchedMediaFile(head: Self.originHead, source: .origin), for: Self.attachment)
        memory.remember(UnfetchedMediaFile(head: Self.ownHead, source: .ownServer), for: Self.attachment)
        #expect(memory.resolving(Self.attachment, asksOrigin: false) == Self.attachment.replacingFile(with: Self.ownHead))
    }

    @Test(arguments: [
        ("application/pdf", "PDFファイルはSciaで表示できません"),
        ("application/x-unknown-sample", "このファイル（application/x-unknown-sample）はSciaで表示できません"),
    ])
    func namesUnsupportedFileType(mimeType: String, expected: String) {
        #expect(MediaViewerTexts.unsupportedFile(mimeType: mimeType) == expected)
    }
}
