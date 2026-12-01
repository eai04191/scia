public import Foundation
import Observation
import os

/// 自分のサーバーがコピーを持っていない、ほかのサーバーの添付ファイル（種類が`unknown`）を、ビューアで開けるようにする（docs/unfetched-media.md）。
///
/// Mastodonはほかのサーバーの添付ファイルをダウンロードできなかったとき（上限を超えた、通信に失敗した、そのドメインのメディアを拒否しているなど）、
/// 種類を`unknown`にして`meta`を空にし、`url`を自分のサーバーの`/media_proxy/<id>/original`にする。このURLを読むと、サーバーはその場でダウンロードし直す。
/// https://github.com/mastodon/mastodon/blob/main/app/serializers/rest/media_attachment_serializer.rb
/// https://github.com/mastodon/mastodon/blob/main/app/controllers/media_proxy_controller.rb
public struct UnfetchedMediaResolver: Sendable {
    /// 1つのサーバーへの問い合わせの結果。
    public enum Probe: Equatable, Sendable {
        /// 2xxで、画像・動画・音声。
        case displayable(MediaFileHead)
        /// 2xxで、それ以外の種類。値は`Content-Type`のMIMEタイプ。
        case undisplayable(mimeType: String?)
        /// 2xx以外か、通信の失敗。
        case unreachable
    }

    private let client: HTTPClient
    private let servers = ServerCache()
    private static let logger = SciaLog.logger(category: "media")

    public init(client: HTTPClient) {
        self.client = client
    }

    /// 自分のサーバーの名前と上限を、`url`のホストの`api/v2/instance`から読む。ホストごとに、アプリを起動している間だけキャッシュする。
    /// 読めなければ、上限は分からないものとし、名前は`url`のホストにする。そのときは自分のサーバーも応答していないので、画面に出すのは読めなかったことだけになる。
    public func ownServer(of attachment: MediaAttachment) async throws(CancellationError) -> UnfetchedMediaServer? {
        guard let url = attachment.url, let host = url.host() else { return nil }
        if let cached = await servers.server(for: host) { return cached }
        var components = URLComponents()
        components.scheme = url.scheme
        components.host = host
        components.port = url.port
        components.path = "/api/v2/instance"
        guard let instanceURL = components.url else { return nil }
        do {
            let (data, _) = try await client.data(for: URLRequest(url: instanceURL), limit: ResponseLimit.api, scope: .host)
            let instance = try MastodonDecoder.make().decode(InstanceDocument.self, from: data)
            let server = UnfetchedMediaServer(
                name: instance.domain,
                imageSizeLimit: instance.configuration?.mediaAttachments?.imageSizeLimit?.value,
                videoSizeLimit: instance.configuration?.mediaAttachments?.videoSizeLimit?.value
            )
            await servers.remember(server, for: host)
            return server
        } catch {
            if Task.isCancelled { throw CancellationError() }
            Self.logger.info("unfetched media instance failed \(String(describing: type(of: error)), privacy: .public)")
            return UnfetchedMediaServer(name: host, imageSizeLimit: nil, videoSizeLimit: nil)
        }
    }

    private struct InstanceDocument: Decodable {
        let domain: String
        let configuration: Configuration?

        struct Configuration: Decodable {
            let mediaAttachments: MediaAttachments?
        }

        struct MediaAttachments: Decodable {
            let imageSizeLimit: ServerLimit?
            let videoSizeLimit: ServerLimit?
        }
    }

    private actor ServerCache {
        private var servers: [String: UnfetchedMediaServer] = [:]

        func server(for host: String) -> UnfetchedMediaServer? {
            servers[host.lowercased()]
        }

        func remember(_ server: UnfetchedMediaServer, for host: String) {
            servers[host.lowercased()] = server
        }
    }

    /// 自分のサーバーの`url`にHEADで種類と大きさを問い合わせる。`/media_proxy`は、問い合わせたときにサーバーがダウンロードし直す。
    public func probeOwnServer(_ attachment: MediaAttachment) async throws(CancellationError) -> Probe {
        guard let url = attachment.url else { return .unreachable }
        let probe = try await head(of: url)
        Self.logger.info("unfetched media own server \(probe.logValue, privacy: .public)")
        return probe
    }

    /// 元のサーバーの`remoteUrl`にHEADで種類と大きさを問い合わせる。設定の「投稿元から自動で読み込む」がオンのときだけ呼ぶ。
    public func probeOrigin(_ attachment: MediaAttachment) async throws(CancellationError) -> Probe {
        guard let url = attachment.remoteUrl else { return .unreachable }
        let probe = try await head(of: url)
        Self.logger.info("unfetched media origin \(probe.logValue, privacy: .public)")
        return probe
    }

    /// タイムラインで問い合わせた結果。
    enum SilentResolution: Equatable, Sendable {
        /// ビューアで何も聞かずに開ける先。
        case open(UnfetchedMediaFile)
        /// ビューアでボタンを出して聞くか、見せられないことを出す。
        case needsAsking
        /// 待てば直る失敗（通信の失敗、429、5xx）で決められなかった。`/media_proxy`が再開までの長さを示していれば、その長さ。
        case retryLater(mediaProxyPause: Duration?)
    }

    /// 自分のサーバーと、設定の「投稿元から自動で読み込む」がオンのときと同じく元のサーバーにも問い合わせ、何も聞かずに開けるかを返す。タイムラインのタイルを描くために使う。
    /// - Returns: 取り消されたらnil。
    func resolveWithoutAsking(_ attachment: MediaAttachment, originServerName: String?) async -> SilentResolution? {
        enum Answer: Sendable {
            case info(UnfetchedMediaServer?)
            case own(ProbeOutcome)
            case origin(ProbeOutcome)
        }
        let resolver = self
        var state = UnfetchedMediaState(attachment: attachment, asksOrigin: true, originServerName: originServerName)
        return await withTaskGroup(of: Answer?.self) { group in
            group.addTask {
                do { return .info(try await resolver.ownServer(of: attachment)) } catch { return nil }
            }
            group.addTask {
                do { return .own(try await resolver.headOutcome(of: attachment.url, side: "own server")) } catch { return nil }
            }
            if state.queriesOrigin {
                group.addTask {
                    do { return .origin(try await resolver.headOutcome(of: attachment.remoteUrl, side: "origin")) } catch { return nil }
                }
            }
            var pending = state.queriesOrigin ? 3 : 2
            var retriesLater = false
            var mediaProxyPause: Duration?
            for await answer in group {
                guard let answer else { return nil }
                pending -= 1
                switch answer {
                case .info(let info):
                    state.receiveOwnServerInfo(info)
                case .own(let outcome):
                    state.receiveOwnServer(outcome.probe)
                    if case .temporary(let retryAfter) = outcome.failure {
                        retriesLater = true
                        if let url = attachment.url, RetrySchedule.isMediaProxy(url) {
                            mediaProxyPause = retryAfter
                        }
                    }
                case .origin(let outcome):
                    state.receiveOrigin(outcome.probe)
                    if outcome.failure?.isTemporary == true {
                        retriesLater = true
                    }
                }
                if case .open(let file) = state.presentation {
                    group.cancelAll()
                    return .open(file)
                }
            }
            guard pending == 0 else { return nil }
            return retriesLater ? .retryLater(mediaProxyPause: mediaProxyPause) : .needsAsking
        }
    }

    struct ProbeOutcome: Sendable {
        let probe: Probe
        /// 応答が2xxでなかったか、通信に失敗したときの分け方。
        let failure: HTTPFailure?
    }

    private func headOutcome(of url: URL?, side: String) async throws(CancellationError) -> ProbeOutcome {
        guard let url else { return ProbeOutcome(probe: .unreachable, failure: nil) }
        let outcome = try await headOutcome(of: url)
        Self.logger.info("unfetched media \(side, privacy: .public) \(outcome.probe.logValue, privacy: .public)")
        return outcome
    }

    private func head(of url: URL) async throws(CancellationError) -> Probe {
        try await headOutcome(of: url).probe
    }

    private func headOutcome(of url: URL) async throws(CancellationError) -> ProbeOutcome {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        do {
            // 頭だけを使い、本文の列は読まずに捨てて通信を止める。HEADの頭の`Content-Length`はファイルの大きさなので、本文を集める`data`では上限で断られる。
            let (_, response) = try await client.open(request, limit: 0, scope: .host)
            return ProbeOutcome(probe: MediaFileHead(response: response).map(Probe.displayable) ?? .undisplayable(mimeType: response.mimeType), failure: nil)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            Self.logger.info("unfetched media head failed \(String(describing: type(of: error)), privacy: .public)")
            return ProbeOutcome(probe: .unreachable, failure: HTTPFailure(error))
        }
    }
}

extension UnfetchedMediaResolver.Probe {
    fileprivate var logValue: String {
        switch self {
        case .displayable(let head): "displayable kind=\(head.kind.rawValue)"
        case .undisplayable(let mimeType): "undisplayable type=\(mimeType ?? "none")"
        case .unreachable: "unreachable"
        }
    }
}

/// 自分のサーバーの名前と、添付ファイルを受け入れる大きさの上限（docs/unfetched-media.mdの「上限」）。
public struct UnfetchedMediaServer: Equatable, Sendable {
    /// ログインしているアカウントのハンドルのサーバー（`api/v2/instance`の`domain`）。自分のサーバーの`url`がなければnil。
    public let name: String?
    public let imageSizeLimit: Int?
    /// Mastodonは動画・GIF・音声を、同じ上限で受け入れる。
    public let videoSizeLimit: Int?

    public init(name: String?, imageSizeLimit: Int?, videoSizeLimit: Int?) {
        self.name = name
        self.imageSizeLimit = imageSizeLimit
        self.videoSizeLimit = videoSizeLimit
    }

    public func sizeLimit(of kind: MediaAttachment.Kind) -> Int? {
        switch kind {
        case .image: imageSizeLimit
        case .video, .gifv, .audio: videoSizeLimit
        case .unknown: nil
        }
    }

    /// 自分のサーバーなら受け入れていた大きさだと確かめられた。大きさか上限が分からなければ確かめられない。
    func accepts(_ head: MediaFileHead) -> Bool {
        guard let byteCount = head.byteCount, let limit = sizeLimit(of: head.kind) else { return false }
        return byteCount <= Int64(limit)
    }
}

/// 自分のサーバーにない添付ファイルのページに出すもの。問い合わせの応答と、使う人の操作から決める（docs/unfetched-media.mdの「画面」）。
public struct UnfetchedMediaState: Equatable, Sendable {
    public typealias Probe = UnfetchedMediaResolver.Probe

    public let attachment: MediaAttachment
    /// 設定の「投稿元から自動で読み込む」。オンなら開いたときに元のサーバーへも問い合わせる。
    public let asksOrigin: Bool
    /// 投稿者のハンドルのサーバー。分からなければ、元のサーバーからは読まない。
    public let originServerName: String?
    /// 自分のサーバーの名前と上限。読み終えるまでnil。
    public private(set) var ownServerInfo: UnfetchedMediaServer?
    /// 自分のサーバーの応答。待っている間はnil。
    public private(set) var ownServer: Probe?
    /// 元のサーバーの応答。待っている間と、問い合わせていないときはnil。
    public private(set) var origin: Probe?
    /// 設定がオフのときに、ボタンで元のサーバーへの問い合わせを頼まれた。
    public private(set) var requestedOrigin = false
    /// 上限を超えるか大きさの分からない元のサーバーのファイルを、ボタンで読むと選ばれた。
    public private(set) var loadsFromOrigin = false

    public init(attachment: MediaAttachment, asksOrigin: Bool, originServerName: String?) {
        self.attachment = attachment
        self.asksOrigin = asksOrigin
        self.originServerName = originServerName
    }

    /// 元のサーバーから読める添付ファイルか。
    public var hasOrigin: Bool { attachment.remoteUrl != nil && originServerName != nil }

    /// 元のサーバーへ問い合わせる。設定がオンなら開いたときから、オフならボタンを選択してから。
    public var queriesOrigin: Bool { hasOrigin && (asksOrigin || requestedOrigin) }

    /// 自分のサーバーの`url`がなければ`info`はnilで、名前も上限も分からない。
    public mutating func receiveOwnServerInfo(_ info: UnfetchedMediaServer?) {
        ownServerInfo = info ?? UnfetchedMediaServer(name: nil, imageSizeLimit: nil, videoSizeLimit: nil)
    }

    public mutating func receiveOwnServer(_ probe: Probe) {
        ownServer = probe
    }

    public mutating func receiveOrigin(_ probe: Probe) {
        origin = probe
    }

    /// 元のサーバーのボタンが選択された。
    /// - Returns: 元のサーバーへの問い合わせを、いま始める。
    public mutating func selectOriginButton() -> Bool {
        guard hasOrigin else { return false }
        if !queriesOrigin {
            requestedOrigin = true
            return true
        }
        if case .displayable = origin {
            loadsFromOrigin = true
        }
        return false
    }

    public enum Presentation: Equatable, Sendable {
        /// 読めた先で、その種類のページで開く。
        case open(UnfetchedMediaFile)
        /// 応答を待っているので、スピナーだけを出す。
        case waiting
        case status(Status)
    }

    public struct Status: Equatable, Sendable {
        public var message: String
        public var button: Button
    }

    public struct Button: Equatable, Sendable {
        public enum Action: Equatable, Sendable {
            case loadFromOrigin
            case openInBrowser
        }

        public var action: Action
        public var title: String
        /// 種類と大きさ。
        public var subtitle: String?
        /// 応答を待っているので、ボタンの中にスピナーを出す。
        public var isWaiting = false

        static let openInBrowser = Button(action: .openInBrowser, title: MediaViewerTexts.openInBrowser)
    }

    public var presentation: Presentation {
        if case .displayable(let head) = ownServer {
            return .open(UnfetchedMediaFile(head: head, source: .ownServer))
        }
        // 自分のサーバーの応答を待っている間でも、元のサーバーから聞かずに開けると分かれば、先に開く。
        if case .displayable(let head) = origin {
            if loadsFromOrigin {
                return .open(UnfetchedMediaFile(head: head, source: .origin))
            }
            if let info = ownServerInfo, info.accepts(head) {
                // ボタンで読むと選んだあとなら、使う人が選んだので、ほかの画像と同じ打ち切りで読む。
                let readLimit = head.kind == .image && !requestedOrigin ? info.sizeLimit(of: .image) : nil
                return .open(UnfetchedMediaFile(head: head, source: .origin, readLimit: readLimit))
            }
        }
        guard let ownServer, let info = ownServerInfo else { return .waiting }
        let notLoaded = info.name.map(MediaViewerTexts.notLoaded(from:)) ?? MediaViewerTexts.notLoaded
        switch ownServer {
        case .displayable: return .waiting
        case .undisplayable(let mimeType):
            return .status(Status(message: MediaViewerTexts.unsupportedFile(mimeType: mimeType), button: .openInBrowser))
        case .unreachable:
            break
        }
        guard hasOrigin, let originServerName else {
            return .status(Status(message: notLoaded, button: .openInBrowser))
        }
        let load = MediaViewerTexts.load(from: originServerName)
        guard queriesOrigin else {
            return .status(Status(message: notLoaded, button: Button(action: .loadFromOrigin, title: load)))
        }
        switch origin {
        case nil:
            // 設定がオンなら、元のサーバーから聞かずに開けるかもしれないので、スピナーだけで待つ。
            guard requestedOrigin else { return .waiting }
            return .status(Status(message: notLoaded, button: Button(action: .loadFromOrigin, title: load, isWaiting: true)))
        case .displayable(let head):
            return .status(Status(message: notLoaded, button: Button(action: .loadFromOrigin, title: load, subtitle: MediaViewerTexts.fileDetails(head))))
        case .undisplayable(let mimeType):
            return .status(Status(message: MediaViewerTexts.unsupportedFile(mimeType: mimeType), button: .openInBrowser))
        case .unreachable:
            let message = info.name.map { MediaViewerTexts.notLoaded(from: $0, or: originServerName) } ?? MediaViewerTexts.notLoaded(from: originServerName)
            return .status(Status(message: message, button: .openInBrowser))
        }
    }
}

/// 自分のサーバーにない添付ファイルを読めた先。
public struct UnfetchedMediaFile: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case ownServer
        case origin
    }

    public let head: MediaFileHead
    public let source: Source
    /// 画像の読み込みを打ち切る大きさ。何も聞かずに元のサーバーから開く画像だけに付け、HEADの応答と違う大きさを読ませない。記録から開き直すときとタイルのサムネイルにも当てる。
    public let readLimit: Int?

    public init(head: MediaFileHead, source: Source, readLimit: Int? = nil) {
        self.head = head
        self.source = source
        self.readLimit = readLimit
    }
}

/// 自分のサーバーにない添付ファイルを読めた先を、アプリを起動している間だけ記録する。次にビューアで開くときは問い合わせずにその先で開き、タイムラインのタイルもその種類で描く（docs/unfetched-media.md）。
/// 自分のサーバーにあるかどうかは時間で変わるので、起動し直したら問い合わせ直す。
@MainActor
@Observable
public final class UnfetchedMediaMemory {
    private var files: [URL: UnfetchedMediaFile] = [:]

    public init() {}

    public func remember(_ file: UnfetchedMediaFile, for attachment: MediaAttachment) {
        guard let key = Self.key(of: attachment) else { return }
        files[key] = file
    }

    public func forget(_ attachment: MediaAttachment) {
        guard let key = Self.key(of: attachment) else { return }
        files[key] = nil
    }

    /// 記録した先で読む添付ファイル。記録していなければ、そのまま返す。
    /// - Parameter asksOrigin: 設定の「投稿元から自動で読み込む」。オフなら、元のサーバーから読めた先は使わず、元のサーバーへ通信しない。
    public func resolving(_ attachment: MediaAttachment, asksOrigin: Bool) -> MediaAttachment {
        guard let key = Self.key(of: attachment), let file = files[key], asksOrigin || file.source == .ownServer else { return attachment }
        return attachment.replacingFile(with: file.head)
    }

    /// 記録した先で読むときに、画像の読み込みを打ち切る大きさ。
    public func readLimit(for attachment: MediaAttachment, asksOrigin: Bool) -> Int? {
        guard let key = Self.key(of: attachment), let file = files[key], asksOrigin || file.source == .ownServer else { return nil }
        return file.readLimit
    }

    /// 自分のサーバーの`url`はホストと添付ファイルのIDを含むので、別のサーバーのアカウントの添付ファイルと取り違えない。
    static func key(of attachment: MediaAttachment) -> URL? {
        guard case .unknown = attachment.type else { return nil }
        return attachment.url ?? attachment.remoteUrl
    }
}

/// 設定の「投稿元から自動で読み込む」がオンのときに、タイムラインに出た自分のサーバーにない添付ファイルを、ビューアで開いたときと同じように問い合わせる（docs/unfetched-media.md）。
/// 何も聞かずに開ける先が分かったら記録し、タイルをその種類で再描画する。ボタンで聞くことになる応答なら記録せず、ビューアで開いたときに聞く。
/// `/media_proxy`はIPごとに制限するため、1つずつ問い合わせ、429を受けたら再開の時刻まで同じサーバーの`/media_proxy`には問い合わせない。
/// 問い合わせ終えた添付ファイルは、記録できなくても、アプリを起動している間は問い合わせ直さない。待てば直る失敗で決められなかったものは、次に画面に出たときに問い合わせ直す。
@MainActor
public final class UnfetchedMediaPreresolver {
    public struct Request: Hashable, Sendable {
        public let attachment: MediaAttachment
        /// 投稿者のハンドルのサーバー。nilなら元のサーバーには問い合わせない。
        public let originServerName: String?

        public init(attachment: MediaAttachment, originServerName: String?) {
            self.attachment = attachment
            self.originServerName = originServerName
        }
    }

    private let memory: UnfetchedMediaMemory
    private let elapsed: @Sendable () -> Duration
    private var asked: Set<URL> = []
    /// 429で止めている、サーバーごとの`/media_proxy`（`RetrySchedule.rateLimitScope`）と、問い合わせてよくなる時刻。
    /// 止めないと、残りの添付ファイルもそれぞれ429を受けに行き、同じ制限を数えるタイムラインのサムネイルまで読めなくなる。
    private var pausedScopes: [String: Duration] = [:]
    /// 初期化の終わりに作る。読み終えたときに自分へ記録させるため、自分を作ってからでないと作れない。
    private var queue: PrefetchQueue<Request>?

    /// - Parameter scope: 問い合わせの持ち主。セッションの持ち主を渡し、ログアウトしたら止める。
    public init(resolver: UnfetchedMediaResolver, memory: UnfetchedMediaMemory, scope: TaskScope, clock: any Clock<Duration>) {
        self.memory = memory
        elapsed = stopwatch(on: clock)
        // タイルに何を描くかを決めるための問い合わせなので、行に描く画像と同じ目的で送る。
        queue = PrefetchQueue(scope: scope, purpose: .display) { [weak self] request in
            // 同じ添付ファイルが投稿とそのブーストや引用に並ぶと、並びに重なって入る。前のものが問い合わせ終えていれば問い合わせない。
            guard let self, self.isWaiting(request.attachment) else { return }
            guard let resolution = await resolver.resolveWithoutAsking(request.attachment, originServerName: request.originServerName), !Task.isCancelled else { return }
            self.finish(request.attachment, with: resolution)
        }
    }

    /// 問い合わせ終えておらず、`/media_proxy`を止めてもいない。
    private func isWaiting(_ attachment: MediaAttachment) -> Bool {
        guard let key = UnfetchedMediaMemory.key(of: attachment), !asked.contains(key) else { return false }
        guard let url = attachment.url, let scope = RetrySchedule.rateLimitScope(of: url), let until = pausedScopes[scope] else { return true }
        return elapsed() >= until
    }

    private func finish(_ attachment: MediaAttachment, with resolution: UnfetchedMediaResolver.SilentResolution) {
        switch resolution {
        case .open(let file):
            memory.remember(file, for: attachment)
        case .needsAsking:
            break
        case .retryLater(let pause):
            // 待てば直るので、問い合わせ終えたことにせず、次に画面に出たときに問い合わせ直す。
            if let pause, let url = attachment.url, let scope = RetrySchedule.rateLimitScope(of: url) {
                pausedScopes[scope] = max(pausedScopes[scope] ?? .zero, elapsed() + pause)
            }
            return
        }
        if let key = UnfetchedMediaMemory.key(of: attachment) {
            asked.insert(key)
        }
    }

    /// 問い合わせる添付ファイルを差し替える。外れた添付ファイルの問い合わせは止め、次に出たときに問い合わせ直す。
    public func replace(with requests: some Sequence<Request>) {
        var seen: Set<URL> = []
        queue?.replace(with: requests.filter { request in
            guard isWaiting(request.attachment), let key = UnfetchedMediaMemory.key(of: request.attachment), seen.insert(key).inserted else { return false }
            return memory.resolving(request.attachment, asksOrigin: true) == request.attachment
        })
    }
}

/// HEADの応答から読んだ、添付ファイルの種類と大きさ。
public struct MediaFileHead: Equatable, Sendable {
    /// 読むURL。転送されたら、転送先。
    public let url: URL
    public let kind: MediaAttachment.Kind
    /// `Content-Length`のバイト数。返らなければnil。
    public let byteCount: Int64?

    public init(url: URL, kind: MediaAttachment.Kind, byteCount: Int64?) {
        self.url = url
        self.kind = kind
        self.byteCount = byteCount
    }

    /// 2xxで、`Content-Type`がアプリで表示できる種類のときだけ作る。
    init?(response: HTTPURLResponse) {
        guard (200..<300).contains(response.statusCode), let url = response.url, let kind = Self.kind(ofMIMEType: response.mimeType) else { return nil }
        self.url = url
        self.kind = kind
        byteCount = response.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) }.flatMap { $0 >= 0 ? $0 : nil }
    }

    /// SVGは画像のデコーダー（ImageIO）が読めないため、画像にしない。
    static func kind(ofMIMEType mimeType: String?) -> MediaAttachment.Kind? {
        guard let mimeType = mimeType?.lowercased() else { return nil }
        if mimeType == "image/svg+xml" { return nil }
        if mimeType.hasPrefix("image/") { return .image }
        if mimeType.hasPrefix("video/") { return .video }
        if mimeType.hasPrefix("audio/") { return .audio }
        return nil
    }
}

extension MediaAttachment {
    /// 種類とURLを、問い合わせて分かったものにした添付ファイル。プレビュー画像と大きさは、サーバーがダウンロードできなかったときには作られていないため、持たない。
    public func replacingFile(with head: MediaFileHead) -> MediaAttachment {
        MediaAttachment(id: id, type: head.kind, url: head.url, previewUrl: nil, remoteUrl: remoteUrl, previewRemoteUrl: previewRemoteUrl, description: description, meta: nil, blurhash: blurhash)
    }
}
