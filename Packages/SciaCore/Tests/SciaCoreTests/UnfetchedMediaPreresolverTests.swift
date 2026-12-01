import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// タイムラインに出た自分のサーバーにない添付ファイルを、設定がオンのときに問い合わせて記録する（docs/unfetched-media.mdの「問い合わせ」）。
@Suite(.requestPurpose(.display))
@MainActor
struct UnfetchedMediaPreresolverTests {
    private static let proxy = URL(string: "https://home.example/media_proxy/1/original")!
    private static let origin = URL(string: "https://origin.example/files/1.png")!
    private static let instance = URL(string: "https://home.example/api/v2/instance")!
    private static let attachment = MediaAttachment(id: "1", type: .unknown("unknown"), url: proxy, previewUrl: nil, remoteUrl: origin, blurhash: "LEHV6nWB2yk8")
    private static let instanceBody = #"{"domain":"home.social","configuration":{"media_attachments":{"image_size_limit":1000,"video_size_limit":5000}}}"#

    /// 問い合わせる順は決まらないので、URLごとに応答を返す。
    private actor Transport: HTTPTransport {
        private let responses: [URL: StubTransport.Response]
        private(set) var requests: [URL] = []

        init(_ responses: [URL: StubTransport.Response]) {
            self.responses = responses
        }

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = try #require(request.url)
            requests.append(url)
            let next = try #require(responses[url], "想定しないURLです: \(url)")
            let response = try #require(HTTPURLResponse(url: url, statusCode: next.statusCode, httpVersion: nil, headerFields: next.headers))
            return (next.body, response)
        }
    }

    private static func transport(originLength: String) -> Transport {
        Transport([
            instance: .json(instanceBody, statusCode: 200, headers: ["Content-Type": "application/json"]),
            proxy: StubTransport.Response(statusCode: 404, body: Data(), headers: ["Content-Type": "text/html"]),
            origin: StubTransport.Response(statusCode: 200, body: Data(), headers: ["Content-Type": "image/png", "Content-Length": originLength]),
        ])
    }

    /// 自分のサーバーで読めず、元のサーバーのファイルが上限以下なら、ビューアと同じ打ち切りを付けて元のサーバーの先を返す。
    @Test func resolvesOriginWithinLimit() async throws {
        let resolver = UnfetchedMediaResolver(client: HTTPClient(transport: Self.transport(originLength: "800")))
        let file = await resolver.resolveWithoutAsking(Self.attachment, originServerName: "origin.example")
        #expect(file == .open(UnfetchedMediaFile(head: MediaFileHead(url: Self.origin, kind: .image, byteCount: 800), source: .origin, readLimit: 1_000)))
    }

    /// 上限を超えるなら、ボタンで聞くことになるので開ける先を返さない。
    @Test func doesNotResolveOverLimit() async throws {
        let resolver = UnfetchedMediaResolver(client: HTTPClient(transport: Self.transport(originLength: "2000")))
        let file = await resolver.resolveWithoutAsking(Self.attachment, originServerName: "origin.example")
        #expect(file == .needsAsking)
    }

    /// 投稿者のサーバーが分からなければ、元のサーバーには問い合わせない。
    @Test func doesNotAskOriginWithoutServerName() async throws {
        let transport = Self.transport(originLength: "800")
        let resolver = UnfetchedMediaResolver(client: HTTPClient(transport: transport))
        let file = await resolver.resolveWithoutAsking(Self.attachment, originServerName: nil)
        #expect(file == .needsAsking)
        #expect(await !transport.requests.contains(Self.origin))
    }

    /// 開ける先を記録してタイルを再描画させ、同じ添付ファイルはまた出ても問い合わせ直さない。
    @Test func remembersAndAsksOnce() async throws {
        let transport = Self.transport(originLength: "800")
        let memory = UnfetchedMediaMemory()
        let preresolver = UnfetchedMediaPreresolver(resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), memory: memory, scope: TaskScope(), clock: TestClock())
        let request = UnfetchedMediaPreresolver.Request(attachment: Self.attachment, originServerName: "origin.example")
        preresolver.replace(with: [request])
        try await waitUntil { memory.resolving(Self.attachment, asksOrigin: true).type == .image }
        let sent = await transport.requests.count

        preresolver.replace(with: [])
        preresolver.replace(with: [request])
        #expect(await transport.requests.count == sent)
    }

    /// 記録できなかった添付ファイルも、問い合わせ終えたら問い合わせ直さない。
    @Test func doesNotAskAgainAfterUnresolved() async throws {
        let transport = Self.transport(originLength: "2000")
        let scope = TaskScope()
        let preresolver = UnfetchedMediaPreresolver(resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), memory: UnfetchedMediaMemory(), scope: scope, clock: TestClock())
        let request = UnfetchedMediaPreresolver.Request(attachment: Self.attachment, originServerName: "origin.example")
        preresolver.replace(with: [request])
        try await waitUntil { scope.runningCount == 0 }
        let sent = await transport.requests.count

        preresolver.replace(with: [request])
        #expect(scope.runningCount == 0)
        #expect(await transport.requests.count == sent)
    }

    /// 投稿とそのブーストのように同じ添付ファイルが並んでも、問い合わせるのは1回だけ。`/media_proxy`への要求を増やさないため。
    @Test func asksSameAttachmentOnce() async throws {
        let transport = Self.transport(originLength: "2000")
        let scope = TaskScope()
        let preresolver = UnfetchedMediaPreresolver(resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), memory: UnfetchedMediaMemory(), scope: scope, clock: TestClock())
        let request = UnfetchedMediaPreresolver.Request(attachment: Self.attachment, originServerName: "origin.example")
        preresolver.replace(with: [request, request])
        try await waitUntil { scope.runningCount == 0 }
        #expect(await transport.requests.filter { $0 == Self.proxy }.count == 1)
    }

    /// 自分のサーバーの`/media_proxy`が429を返したら、問い合わせ終えたことにせず、再開の時刻まで同じサーバーの`/media_proxy`には問い合わせない。
    /// 続けて問い合わせると、同じ制限を数えるタイムラインのサムネイルまで読めなくなるため。
    @Test func pausesMediaProxyAfterRateLimit() async throws {
        let secondProxy = try #require(URL(string: "https://home.example/media_proxy/2/original"))
        let second = MediaAttachment(id: "2", type: .unknown("unknown"), url: secondProxy, previewUrl: nil, remoteUrl: URL(string: "https://origin.example/files/2.png"))
        let transport = Transport([
            Self.instance: .json(Self.instanceBody, statusCode: 200, headers: ["Content-Type": "application/json"]),
            Self.proxy: StubTransport.Response(statusCode: 429, body: Data(), headers: ["Retry-After": "60"]),
            Self.origin: StubTransport.Response(statusCode: 200, body: Data(), headers: ["Content-Type": "image/png", "Content-Length": "2000"]),
        ])
        let clock = TestClock()
        let scope = TaskScope()
        let preresolver = UnfetchedMediaPreresolver(resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), memory: UnfetchedMediaMemory(), scope: scope, clock: clock)
        let requests = [Self.attachment, second].map { UnfetchedMediaPreresolver.Request(attachment: $0, originServerName: "origin.example") }
        preresolver.replace(with: requests)
        try await waitUntil { scope.runningCount == 0 }
        #expect(await transport.requests.contains(Self.proxy))
        #expect(await !transport.requests.contains(secondProxy))

        let sent = await transport.requests.count
        preresolver.replace(with: requests)
        #expect(scope.runningCount == 0)
        #expect(await transport.requests.count == sent)

        clock.advance(by: .seconds(60))
        preresolver.replace(with: requests)
        try await waitUntil { await transport.requests.filter { $0 == Self.proxy }.count >= 2 }
    }
}
