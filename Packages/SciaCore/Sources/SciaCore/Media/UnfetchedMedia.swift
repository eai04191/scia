public import Foundation
import Observation
import os

/// 自分のサーバーがコピーを持っていない、ほかのサーバーの添付ファイル（種類が`unknown`）を、ビューアで開けるようにする（docs/unfetched-media.md）。
///
/// Mastodonはほかのサーバーの添付ファイルをダウンロードできなかったとき（上限を超えた、通信に失敗した、そのドメインのメディアを拒否しているなど）、
/// 種類を`unknown`にして`meta`を空にし、`url`を自分のサーバーの`/media_proxy/<id>/original`にする。このURLにアクセスすると、サーバーはその場で再ダウンロードを試みる。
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

    /// 自分のサーバーの名前とサイズ上限を、`url`のホストの`api/v2/instance`から読み込む。ホストごとに、アプリを起動している間だけキャッシュする。
    /// 読み込めなければ、上限は不明とし、名前は`url`のホストにする。そのときは自分のサーバーも応答していないため、画面には読み込めなかった旨のみを表示する。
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

    /// 自分のサーバーの`url`にHEADで種類とサイズを問い合わせる。`/media_proxy`は、問い合わせたときにサーバーが再ダウンロードを試みる。
    public func probeOwnServer(_ attachment: MediaAttachment) async throws(CancellationError) -> Probe {
        guard let url = attachment.url else { return .unreachable }
        let probe = try await head(of: url)
        Self.logger.info("unfetched media own server \(probe.logValue, privacy: .public)")
        return probe
    }

    /// 元のサーバーの`remoteUrl`にHEADで種類とサイズを問い合わせる。設定の「投稿元から自動で読み込む」がオンのときだけ呼ぶ。
    public func probeOrigin(_ attachment: MediaAttachment) async throws(CancellationError) -> Probe {
        guard let url = attachment.remoteUrl else { return .unreachable }
        let probe = try await head(of: url)
        Self.logger.info("unfetched media origin \(probe.logValue, privacy: .public)")
        return probe
    }

    /// タイムラインで問い合わせた結果。
    enum SilentResolution: Equatable, Sendable {
        /// ビューアで確認なしにそのまま開ける取得先。
        case open(UnfetchedMediaFile)
        /// ビューアで確認ボタンを出すか、表示できない旨を表示する。
        case needsAsking
        /// 一時的なエラー（通信失敗、429、5xx）のため判定できなかった。`/media_proxy`が再開までの待機時間を返していれば、その期間。
        case retryLater(mediaProxyPause: Duration?)
    }

    /// 自分のサーバーと、設定の「投稿元から自動で読み込む」がオンのときと同じく元のサーバーにも問い合わせ、確認なしで開けるかを返す。タイムラインのタイルを描画するために使う。
    /// - Returns: キャンセルされた場合はnil。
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
        /// 応答が2xx以外、または通信失敗時のエラー分類。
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
            // レスポンスヘッダーのみを参照し、ボディストリームは読まずに破棄して通信を閉じる。HEADレスポンスのヘッダーにある`Content-Length`はファイルサイズを示すため、ボディを集める`data`では上限により拒否される。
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

/// 自分のサーバーの名前と、添付ファイルを受け入れるサイズ上限（docs/unfetched-media.mdの「上限」）。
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

    /// 自分のサーバーで受け入れ可能なサイズであることを確認できたか。ファイルサイズまたは上限が不明な場合はfalse。
    func accepts(_ head: MediaFileHead) -> Bool {
        guard let byteCount = head.byteCount, let limit = sizeLimit(of: head.kind) else { return false }
        return byteCount <= Int64(limit)
    }
}

/// 自分のサーバーにない添付ファイルのページに表示する状態。問い合わせ結果とユーザー操作から決定する（docs/unfetched-media.mdの「画面」）。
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
    /// 設定がオフのときに、ボタンから元のサーバーへの問い合わせが要求された。
    public private(set) var requestedOrigin = false
    /// 上限を超える、またはサイズが不明な元のサーバーのファイルを、ボタン操作で読み込むことが選択された。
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
    /// - Returns: 元のサーバーへの問い合わせを今すぐ開始すべきか。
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
        /// 取得できたファイルを使い、その種類のページで開く。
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
        /// 種類とサイズ。
        public var subtitle: String?
        /// 応答を待っているので、ボタンの中にスピナーを出す。
        public var isWaiting = false

        static let openInBrowser = Button(action: .openInBrowser, title: MediaViewerTexts.openInBrowser)
    }

    public var presentation: Presentation {
        if case .displayable(let head) = ownServer {
            return .open(UnfetchedMediaFile(head: head, source: .ownServer))
        }
        // 自分のサーバーの応答を待っている間でも、元のサーバーから確認なしで開けると分かれば、先に開く。
        if case .displayable(let head) = origin {
            if loadsFromOrigin {
                return .open(UnfetchedMediaFile(head: head, source: .origin))
            }
            if let info = ownServerInfo, info.accepts(head) {
                // ボタン操作で問い合わせた後ならユーザーが選択したため、通常の画像と同じく読み込み上限（readLimit）を設けずに読み込む。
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
            // 設定がオンなら、元のサーバーから確認なしで開ける可能性があるため、スピナーだけで待つ。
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

/// 自分のサーバーにない添付ファイルの取得先。
public struct UnfetchedMediaFile: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case ownServer
        case origin
    }

    public let head: MediaFileHead
    public let source: Source
    /// 画像の読み込みを打ち切るバイト数上限。確認なしで元のサーバーから開く画像だけに付け、HEAD応答と異なるサイズのデータを読ませない。記録から開き直すときやタイルのサムネイルにも適用する。
    public let readLimit: Int?

    public init(head: MediaFileHead, source: Source, readLimit: Int? = nil) {
        self.head = head
        self.source = source
        self.readLimit = readLimit
    }
}

/// 自分のサーバーにない添付ファイルの取得先を、アプリを起動している間だけ記録する。次にビューアで開くときは問い合わせずにその取得先で開き、タイムラインのタイルもその種類で描画する（docs/unfetched-media.md）。
/// 自分のサーバーにあるかどうかは時間で変わるので、再起動時には再問い合わせする。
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

    /// 記録された取得先を反映した添付ファイル。未記録の場合はそのまま返す。
    /// - Parameter asksOrigin: 設定の「投稿元から自動で読み込む」。オフなら、元のサーバーから読めた取得先は使わず、元のサーバーへ通信しない。
    public func resolving(_ attachment: MediaAttachment, asksOrigin: Bool) -> MediaAttachment {
        guard let key = Self.key(of: attachment), let file = files[key], asksOrigin || file.source == .ownServer else { return attachment }
        return attachment.replacingFile(with: file.head)
    }

    /// 記録された取得先から読み込む際の、画像読み込みのバイト数上限。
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
/// 確認なしで開ける取得先が分かったら記録し、タイルをその種類で再描画する。ユーザー確認が必要になる応答なら記録せず、ビューアで開いたときに確認する。
/// `/media_proxy`はIPごとに制限するため、1つずつ問い合わせ、429を受けたら再開時刻まで同じサーバーの`/media_proxy`には問い合わせない。
/// 問い合わせを終えた添付ファイルは、記録できなくてもアプリを起動している間は再問い合わせしない。一時的なエラーで判定できなかったものは、次に画面に出たときに再問い合わせする。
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
    /// 初期化の最後に生成する。完了時にselfへ記録するため、自身の初期化が完了してから生成する必要がある。
    private var queue: PrefetchQueue<Request>?

    /// - Parameter scope: 問い合わせの所有者となるスコープ。セッションのスコープを渡し、ログアウト時に停止する。
    public init(resolver: UnfetchedMediaResolver, memory: UnfetchedMediaMemory, scope: TaskScope, clock: any Clock<Duration>) {
        self.memory = memory
        elapsed = stopwatch(on: clock)
        // タイルに表示する内容を判定するための問い合わせのため、タイムライン行の画像と同じ目的で送信する。
        queue = PrefetchQueue(scope: scope, purpose: .display) { [weak self] request in
            // 同じ添付ファイルが元の投稿とブーストや引用の両方に含まれると重複してキューに入るため、先行処理が完了していれば問い合わせない。
            guard let self, self.isWaiting(request.attachment) else { return }
            guard let resolution = await resolver.resolveWithoutAsking(request.attachment, originServerName: request.originServerName), !Task.isCancelled else { return }
            self.finish(request.attachment, with: resolution)
        }
    }

    /// 未問い合わせであり、かつ`/media_proxy`のレート制限中でもないか。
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
            // 一時的なエラーのため問い合わせ済みとせず、次に画面に表示されたときに再試行する。
            if let pause, let url = attachment.url, let scope = RetrySchedule.rateLimitScope(of: url) {
                pausedScopes[scope] = max(pausedScopes[scope] ?? .zero, elapsed() + pause)
            }
            return
        }
        if let key = UnfetchedMediaMemory.key(of: attachment) {
            asked.insert(key)
        }
    }

    /// 問い合わせ対象の添付ファイルを差し替える。対象から外れた添付ファイルの問い合わせは停止し、再表示時に再問い合わせする。
    public func replace(with requests: some Sequence<Request>) {
        var seen: Set<URL> = []
        queue?.replace(with: requests.filter { request in
            guard isWaiting(request.attachment), let key = UnfetchedMediaMemory.key(of: request.attachment), seen.insert(key).inserted else { return false }
            return memory.resolving(request.attachment, asksOrigin: true) == request.attachment
        })
    }
}

/// HEADの応答から取得した、添付ファイルの種類とサイズ。
public struct MediaFileHead: Equatable, Sendable {
    /// 取得先のURL。リダイレクトされた場合はリダイレクト先。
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
    /// 種類とURLを、問い合わせて判明したものにした添付ファイル。プレビュー画像とサイズは、サーバーがダウンロードできなかったときには生成されていないため、持たない。
    public func replacingFile(with head: MediaFileHead) -> MediaAttachment {
        MediaAttachment(id: id, type: head.kind, url: head.url, previewUrl: nil, remoteUrl: remoteUrl, previewRemoteUrl: previewRemoteUrl, description: description, meta: nil, blurhash: blurhash)
    }
}
