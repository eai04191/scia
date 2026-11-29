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
        /// 2xxで、それ以外の種類。
        case undisplayable
        /// 2xx以外か、通信の失敗。
        case unreachable
    }

    private let client: HTTPClient
    private static let logger = SciaLog.logger(category: "media")

    public init(client: HTTPClient) {
        self.client = client
    }

    /// 自分のサーバーの`url`にHEADで種類と大きさを問い合わせる。`/media_proxy`は、問い合わせたときにサーバーがダウンロードし直す。
    public func probeOwnServer(_ attachment: MediaAttachment) async throws(CancellationError) -> Probe {
        guard let url = attachment.url else { return .unreachable }
        let probe = try await head(of: url)
        Self.logger.info("unfetched media own server \(probe.logValue, privacy: .public)")
        return probe
    }

    /// 元のサーバーの`remoteUrl`にHEADで種類と大きさを問い合わせる。設定の「元のサーバーから読み込む」がオンのときだけ呼ぶ。
    public func probeOrigin(_ attachment: MediaAttachment) async throws(CancellationError) -> Probe {
        guard let url = attachment.remoteUrl else { return .unreachable }
        let probe = try await head(of: url)
        Self.logger.info("unfetched media origin \(probe.logValue, privacy: .public)")
        return probe
    }

    private func head(of url: URL) async throws(CancellationError) -> Probe {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        do {
            // 頭だけを使い、本文の列は読まずに捨てて通信を止める。HEADの頭の`Content-Length`はファイルの大きさなので、本文を集める`data`では上限で断られる。
            let (_, response) = try await client.open(request, limit: 0, scope: .host)
            return MediaFileHead(response: response).map(Probe.displayable) ?? .undisplayable
        } catch {
            if Task.isCancelled { throw CancellationError() }
            Self.logger.info("unfetched media head failed \(String(describing: type(of: error)), privacy: .public)")
            return .unreachable
        }
    }
}

extension UnfetchedMediaResolver.Probe {
    fileprivate var logValue: String {
        switch self {
        case .displayable(let head): "displayable kind=\(head.kind.rawValue)"
        case .undisplayable: "undisplayable"
        case .unreachable: "unreachable"
        }
    }
}

/// 自分のサーバーにない添付ファイルのページに出すもの。2つの問い合わせの応答と、使う人の操作から決める（docs/unfetched-media.mdの「画面」）。
public struct UnfetchedMediaState: Equatable, Sendable {
    public typealias Probe = UnfetchedMediaResolver.Probe

    public let attachment: MediaAttachment
    /// 元のサーバーへ問い合わせるか。設定の「元のサーバーから読み込む」。
    public let asksOrigin: Bool
    /// 自分のサーバーの応答。待っている間はnil。
    public private(set) var ownServer: Probe?
    /// 元のサーバーの応答。待っている間と、問い合わせないときはnil。
    public private(set) var origin: Probe?
    /// 「元のサーバーから読み込む」が選択された。
    public private(set) var loadsFromOrigin = false

    public init(attachment: MediaAttachment, asksOrigin: Bool) {
        self.attachment = attachment
        self.asksOrigin = asksOrigin
    }

    public mutating func receiveOwnServer(_ probe: Probe) {
        ownServer = probe
    }

    public mutating func receiveOrigin(_ probe: Probe) {
        origin = probe
    }

    /// 「元のサーバーから読み込む」が選択された。元のサーバーが読めないと分かっていれば選択できないので、何もしない。
    public mutating func loadFromOrigin() {
        guard asksOrigin, originButton.isEnabled else { return }
        loadsFromOrigin = true
    }

    /// このページに出しうる文と「元のサーバーから読み込む」の文言。画面はそれぞれ一番大きいものに合わせて大きさを固定し、応答が来て中身が替わっても大きさを変えない。
    /// 大きさの付いた文言は、応答が来るまで分からないため、桁の多い値で見積もる。
    public var reservedTexts: ReservedTexts {
        let estimate = MediaFileHead(url: attachment.remoteUrl ?? attachment.url ?? URL(filePath: "/"), kind: .video, byteCount: 888_800_000)
        return ReservedTexts(
            messages: [MediaViewerTexts.notLoadedOnServer, MediaViewerTexts.unsupportedFile],
            originTitles: asksOrigin ? [MediaViewerTexts.loadFromOrigin(nil), MediaViewerTexts.loadFromOrigin(estimate), MediaViewerTexts.originLoadFailed] : []
        )
    }

    public struct ReservedTexts: Equatable, Sendable {
        public var messages: [String]
        public var originTitles: [String]

        public init(messages: [String], originTitles: [String]) {
            self.messages = messages
            self.originTitles = originTitles
        }
    }

    public enum Presentation: Equatable, Sendable {
        /// 読めた先で、その種類のページで開く。
        case open(UnfetchedMediaFile)
        case status(Status)
    }

    public struct Status: Equatable, Sendable {
        /// 中央に出す文。nilなら、自分のサーバーの応答を待っているのでスピナーを出す。
        public var message: String?
        /// 「元のサーバーから読み込む」のボタン。設定がオフならnil。
        public var originButton: OriginButton?
    }

    public struct OriginButton: Equatable, Sendable {
        public var title: String
        /// 元のサーバーの応答を待っているので、ボタンの中にスピナーを出す。
        public var isWaiting: Bool
        public var isEnabled: Bool
    }

    public var presentation: Presentation {
        if loadsFromOrigin, case .displayable(let head) = origin {
            return .open(UnfetchedMediaFile(head: head, source: .origin))
        }
        // 「元のサーバーから読み込む」が選択されたあとは、元のサーバーの応答を待っている間は自分のサーバーで開かない。元のサーバーが読めなければ開く。
        if case .displayable(let head) = ownServer, !loadsFromOrigin || originButton.isEnabled == false {
            return .open(UnfetchedMediaFile(head: head, source: .ownServer))
        }
        let message: String? = switch ownServer {
        // 自分のサーバーから読めていれば、上で開いている。
        case nil, .displayable: nil
        case .unreachable: MediaViewerTexts.notLoadedOnServer
        case .undisplayable: MediaViewerTexts.unsupportedFile
        }
        return .status(Status(message: message, originButton: asksOrigin ? originButton : nil))
    }

    private var originButton: OriginButton {
        switch origin {
        case nil: OriginButton(title: MediaViewerTexts.loadFromOrigin(nil), isWaiting: true, isEnabled: true)
        case .displayable(let head): OriginButton(title: MediaViewerTexts.loadFromOrigin(head), isWaiting: false, isEnabled: true)
        case .undisplayable, .unreachable: OriginButton(title: MediaViewerTexts.originLoadFailed, isWaiting: false, isEnabled: false)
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

    public init(head: MediaFileHead, source: Source) {
        self.head = head
        self.source = source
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
    /// - Parameter asksOrigin: 設定の「元のサーバーから読み込む」。オフなら、元のサーバーから読めた先は使わず、元のサーバーへ通信しない。
    public func resolving(_ attachment: MediaAttachment, asksOrigin: Bool) -> MediaAttachment {
        guard let key = Self.key(of: attachment), let file = files[key], asksOrigin || file.source == .ownServer else { return attachment }
        return attachment.replacingFile(with: file.head)
    }

    /// 自分のサーバーの`url`はホストと添付ファイルのIDを含むので、別のサーバーのアカウントの添付ファイルと取り違えない。
    private static func key(of attachment: MediaAttachment) -> URL? {
        guard case .unknown = attachment.type else { return nil }
        return attachment.url ?? attachment.remoteUrl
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
