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
        (StubTransport.Response(statusCode: 200, body: Data(), headers: ["Content-Type": "application/pdf"]), UnfetchedMediaResolver.Probe.undisplayable),
        (StubTransport.Response(statusCode: 200, body: Data(), headers: ["Content-Type": "image/svg+xml"]), .undisplayable),
        (StubTransport.Response(statusCode: 404, body: Data(), headers: ["Content-Type": "text/html"]), .unreachable),
        (.failure(.timedOut), .unreachable),
    ])
    func classifiesResponses(_ response: StubTransport.Response, expected: UnfetchedMediaResolver.Probe) async throws {
        let transport = StubTransport([response])
        let probe = try await UnfetchedMediaResolver(client: HTTPClient(transport: transport)).probeOwnServer(Self.attachment)
        #expect(probe == expected)
    }

    // MARK: 画面（docs/unfetched-media.mdの「画面」の表）

    private static let originHead = MediaFileHead(url: origin, kind: .image, byteCount: 233_469)
    private static let ownHead = MediaFileHead(url: proxy, kind: .audio, byteCount: nil)

    private static func status(_ message: String?, button: UnfetchedMediaState.OriginButton?) -> UnfetchedMediaState.Presentation {
        .status(UnfetchedMediaState.Status(message: message, originButton: button))
    }

    private static let waitingButton = UnfetchedMediaState.OriginButton(title: "元のサーバーから読み込む", isWaiting: true, isEnabled: true)
    private static let readyButton = UnfetchedMediaState.OriginButton(title: MediaViewerTexts.loadFromOrigin(originHead), isWaiting: false, isEnabled: true)
    private static let failedButton = UnfetchedMediaState.OriginButton(title: "元のサーバーから読み込めませんでした", isWaiting: false, isEnabled: false)

    @Test(arguments: [
        (nil, nil, status(nil, button: waitingButton)),
        (nil, .displayable(originHead), status(nil, button: readyButton)),
        (nil, .unreachable, status(nil, button: failedButton)),
        (nil, .undisplayable, status(nil, button: failedButton)),
        (.displayable(ownHead), nil, .open(UnfetchedMediaFile(head: ownHead, source: .ownServer))),
        (.displayable(ownHead), .displayable(originHead), .open(UnfetchedMediaFile(head: ownHead, source: .ownServer))),
        (.undisplayable, .displayable(originHead), status("このファイルはアプリで表示できません", button: readyButton)),
        (.unreachable, nil, status("このサーバーで読み込めませんでした", button: waitingButton)),
        (.unreachable, .displayable(originHead), status("このサーバーで読み込めませんでした", button: readyButton)),
        (.unreachable, .unreachable, status("このサーバーで読み込めませんでした", button: failedButton)),
    ] as [(UnfetchedMediaResolver.Probe?, UnfetchedMediaResolver.Probe?, UnfetchedMediaState.Presentation)])
    func presentsBeforeLoadingFromOrigin(ownServer: UnfetchedMediaResolver.Probe?, origin: UnfetchedMediaResolver.Probe?, expected: UnfetchedMediaState.Presentation) {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: true)
        if let ownServer { state.receiveOwnServer(ownServer) }
        if let origin { state.receiveOrigin(origin) }
        #expect(state.presentation == expected)
    }

    @Test(arguments: [
        (nil, status(nil, button: nil)),
        (.displayable(ownHead), .open(UnfetchedMediaFile(head: ownHead, source: .ownServer))),
        (.undisplayable, status("このファイルはアプリで表示できません", button: nil)),
        (.unreachable, status("このサーバーで読み込めませんでした", button: nil)),
    ] as [(UnfetchedMediaResolver.Probe?, UnfetchedMediaState.Presentation)])
    func presentsWithoutOrigin(ownServer: UnfetchedMediaResolver.Probe?, expected: UnfetchedMediaState.Presentation) {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: false)
        if let ownServer { state.receiveOwnServer(ownServer) }
        #expect(state.presentation == expected)
    }

    /// 応答を待っている間に選択したら、ボタンの中のスピナーのまま待ち、応答が来たら元のサーバーで開く。選択したあとの自分のサーバーの応答は使わない。
    @Test func loadingBeforeOriginAnswersWaitsForIt() {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: true)
        state.loadFromOrigin()
        #expect(state.presentation == Self.status(nil, button: Self.waitingButton))
        state.receiveOwnServer(.displayable(Self.ownHead))
        #expect(state.presentation == Self.status(nil, button: Self.waitingButton))
        state.receiveOrigin(.displayable(Self.originHead))
        #expect(state.presentation == .open(UnfetchedMediaFile(head: Self.originHead, source: .origin)))
    }

    /// 選択したあとに元のサーバーが読めないと分かったら、選択する前に分かったときと同じく、選択できないボタンにする。
    @Test func loadingThenOriginFailsDisablesButton() {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: true)
        state.receiveOwnServer(.unreachable)
        state.loadFromOrigin()
        state.receiveOrigin(.unreachable)
        #expect(state.presentation == Self.status("このサーバーで読み込めませんでした", button: Self.failedButton))
    }

    /// 両方の応答を待っている間に選択し、どちらも読めなかったら、待つものがないのでスピナーを消す。
    @Test func loadingThenBothFailStopsWaiting() {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: true)
        state.loadFromOrigin()
        state.receiveOwnServer(.unreachable)
        state.receiveOrigin(.unreachable)
        #expect(state.presentation == Self.status("このサーバーで読み込めませんでした", button: Self.failedButton))
    }

    /// 選択したあと元のサーバーが読めず、自分のサーバーからは読めていたら、自分のサーバーで開く。
    @Test func loadingThenOriginFailsOpensOwnServer() {
        var state = UnfetchedMediaState(attachment: Self.attachment, asksOrigin: true)
        state.loadFromOrigin()
        state.receiveOwnServer(.displayable(Self.ownHead))
        state.receiveOrigin(.unreachable)
        #expect(state.presentation == .open(UnfetchedMediaFile(head: Self.ownHead, source: .ownServer)))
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

    @Test func leavesSizeOutWithoutContentLength() {
        #expect(MediaViewerTexts.loadFromOrigin(MediaFileHead(url: Self.origin, kind: .image, byteCount: nil)) == "元のサーバーから読み込む（画像）")
    }
}
