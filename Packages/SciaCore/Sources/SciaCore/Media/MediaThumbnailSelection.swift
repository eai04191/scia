public import CoreGraphics
public import Foundation

/// タイムラインのサムネイルに読む画像と、展開する大きさ。
public struct MediaThumbnailRequest: Equatable, Sendable {
    /// 読むファイル。`source`が`videoFrame`なら動画。
    public let url: URL
    /// 縮小してデコードするときの長辺の最大サイズ（ピクセル）。元画像より大きければ、元サイズのままデコードする。
    public let maxPixelSize: Int
    public let source: Source
    /// 送信時の目的。元画像や動画の最初のフレームなら品質を上げる通信、サーバーのプレビュー画像なら表示に必要な通信。
    public let purpose: RequestPurpose
    /// ビューアで開くのと同じ元画像を読み込むか。読み込んだら、ビューアのプリフェッチの保存先にも置く。
    public let isOriginal: Bool

    public enum Source: Equatable, Sendable {
        case image
        /// 動画の先頭を読んで、最初のフレームを作る。作れなければ`fallback`の画像（サーバーのプレビュー）を読む。
        case videoFrame(fallback: URL)
    }

    public init(url: URL, maxPixelSize: Int, source: Source = .image, purpose: RequestPurpose, isOriginal: Bool = false) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        self.source = source
        self.purpose = purpose
        self.isOriginal = isOriginal
    }

    /// 同じものを、別の目的で読む。ぼかしている間に、外したときに備えてプリフェッチするのに使う。
    public func sent(as purpose: RequestPurpose) -> MediaThumbnailRequest {
        MediaThumbnailRequest(url: url, maxPixelSize: maxPixelSize, source: source, purpose: purpose, isOriginal: isOriginal)
    }
}

/// サムネイルを読むときの条件。回線と設定から決める。
public struct MediaThumbnailPolicy: Equatable, Sendable {
    /// 元サイズの画像や動画の最初のフレームを読み込むときの目的。現在の回線で送信しないならnil（`NetworkUsePolicy.enhancement`）。
    public var enhancement: RequestPurpose?
    /// サーバーが縮小したプレビュー画像（small）を、何倍まで拡大して表示してよいか。1なら、少しでも拡大することになれば元画像を読み込む。
    public var upscaleTolerance: Double
    /// ぼかしている間に、解除したときに備えて先に読み込むときの目的。現在の回線でプリフェッチしないならnil（`NetworkUsePolicy.prefetch`）。
    public var prefetch: RequestPurpose?

    public init(enhancement: RequestPurpose?, upscaleTolerance: Double, prefetch: RequestPurpose? = nil) {
        self.enhancement = enhancement
        self.upscaleTolerance = upscaleTolerance
        self.prefetch = prefetch
    }
}

extension MediaThumbnailPolicy {
    /// タイムラインのサムネイルの条件。元画像を読み込むかとプリフェッチするかは現在の回線と設定の決まり（`NetworkUsePolicy`）で、
    /// プレビュー画像を拡大してよい倍率は`TuningCatalog.mediaThumbnailUpscaleTolerance`で決める。
    /// ネットワーク状態の監視があれば、`NetworkConditionsMonitor.thumbnailPolicy(settings:tuning:)`で作れる。
    @MainActor
    public init(usePolicy: NetworkUsePolicy, tuning: TuningStore) {
        self.init(
            enhancement: usePolicy.enhancement,
            upscaleTolerance: tuning.value(of: TuningCatalog.mediaThumbnailUpscaleTolerance),
            prefetch: usePolicy.prefetch
        )
    }
}

/// タイムラインのサムネイルに、サーバーが縮小したプレビュー画像と元画像のどちらを読み込むかを決める。
///
/// Mastodonのプレビュー画像は面積230,400ピクセル（16:9で640×360）まで縮小されている。
/// 3xの画面で幅いっぱいに出すと約1,000ピクセル必要になり、拡大してぼやけるため、足りなければ元画像を読み込む。
/// 動画とGIFのプレビューは長辺640ピクセルまでのため、足りなければ元の動画の先頭を読み込んで最初のフレームを作る（`VideoFirstFrame`）。
/// https://github.com/mastodon/mastodon/blob/main/app/models/media_attachment.rb
public enum MediaThumbnailSelection {
    /// デコードするサイズを切り上げる刻み幅。枠のサイズが少し変わるたびに再読み込みしないようにする。
    static let pixelSizeStep = 256
    /// デコードするサイズの上限。ビューアでデコードするサイズと揃える。
    static let maxPixelSizeLimit = 4_096

    /// - Parameters:
    ///   - tileSize: サムネイルの枠の大きさ（ポイント）。空でないこと。
    ///   - displayScale: 画面の1ポイントあたりのピクセル数。
    /// - Returns: 読む画像。読める画像がない種類（音声など）ならnil。
    public static func request(
        for attachment: MediaAttachment,
        tileSize: CGSize,
        displayScale: Double,
        policy: MediaThumbnailPolicy
    ) -> MediaThumbnailRequest? {
        let required = requiredPixelSize(tileSize: tileSize, displayScale: displayScale, aspectRatio: attachment.aspectRatio)
        let maxPixelSize = roundedPixelSize(max(required.width, required.height))
        if let enhancement = policy.enhancement, let video = videoFrameSource(of: attachment, required: required, policy: policy) {
            return MediaThumbnailRequest(url: video.url, maxPixelSize: maxPixelSize, source: .videoFrame(fallback: video.fallback), purpose: enhancement, isOriginal: true)
        }
        switch attachment.type {
        case .video, .gifv:
            return attachment.previewUrl.map { MediaThumbnailRequest(url: $0, maxPixelSize: maxPixelSize, purpose: .display) }
        case .image:
            // 元の画像を読まない条件では、プレビュー画像がなければ読まずにblurhashのぼかしだけを出す。
            guard let enhancement = policy.enhancement else {
                return attachment.previewUrl.map { MediaThumbnailRequest(url: $0, maxPixelSize: maxPixelSize, purpose: .display) }
            }
            if usesOriginal(attachment, required: required, policy: policy), let original = attachment.url {
                return MediaThumbnailRequest(url: original, maxPixelSize: maxPixelSize, purpose: enhancement, isOriginal: true)
            }
            if let preview = attachment.previewUrl {
                return MediaThumbnailRequest(url: preview, maxPixelSize: maxPixelSize, purpose: .display)
            }
            // プレビュー画像を返さないサーバーでは元画像しか描画するものがないため、表示に必要な通信として読み込む。
            return attachment.url.map { MediaThumbnailRequest(url: $0, maxPixelSize: maxPixelSize, purpose: .display, isOriginal: true) }
        // プレビューのURLが画像とは限らない。
        case .audio, .unknown:
            return nil
        }
    }

    /// 動画とGIFで、サーバーのプレビューの代わりに動画の最初のフレームを作るなら、その動画とプレビューのURL。
    ///
    /// サーバーが動画から作るプレビューは、動画の0秒目のフレームを縮小したもの。投稿者がサムネイルを付けていれば、プレビューはその画像になる。
    /// 投稿者が選んだ画像を差し替えないよう、プレビューが動画から作られたものだと分かるときだけ置き換える。
    /// - 他のサーバーの投稿で作者が付けていれば、`previewRemoteUrl`が入る
    /// - 自分のサーバーの投稿で作者が付けていれば、プレビューは`media_attachments/thumbnails/…/original/…`になる。
    ///   動画から作ったものは`media_attachments/files/…/small/…`になる。サーバーがファイルを消した他のサーバーの投稿では
    ///   `/media_proxy/<id>/small`になり、作者が付けていなければ動画から作ったものへ転送される
    /// https://github.com/mastodon/mastodon/blob/main/app/serializers/rest/media_attachment_serializer.rb
    /// https://github.com/mastodon/mastodon/blob/main/app/controllers/media_proxy_controller.rb
    private static func videoFrameSource(of attachment: MediaAttachment, required: CGSize, policy: MediaThumbnailPolicy) -> (url: URL, fallback: URL)? {
        guard attachment.type == .video || attachment.type == .gifv,
              let video = attachment.url,
              let preview = attachment.previewUrl,
              isGeneratedFromVideo(preview: preview, previewRemoteUrl: attachment.previewRemoteUrl),
              usesOriginal(attachment, required: required, policy: policy)
        else { return nil }
        return (video, preview)
    }

    static func isGeneratedFromVideo(preview: URL, previewRemoteUrl: URL?) -> Bool {
        guard previewRemoteUrl == nil else { return false }
        let components = preview.pathComponents
        return components.last == "small" || components.dropLast().last == "small"
    }

    private static func usesOriginal(_ attachment: MediaAttachment, required: CGSize, policy: MediaThumbnailPolicy) -> Bool {
        guard attachment.url != nil else { return false }
        guard let small = pixelSize(of: attachment.meta?.small) else {
            // プレビュー画像のサイズを返さないサーバーでは足りるか分からないため、ぼやけないほうを選ぶ。
            return true
        }
        if small.width * policy.upscaleTolerance >= required.width, small.height * policy.upscaleTolerance >= required.height {
            return false
        }
        // 元画像がプレビュー画像より大きくなければ、再読み込みしても解像度は上がらない。
        if let original = pixelSize(of: attachment.meta?.original), original.width <= small.width, original.height <= small.height {
            return false
        }
        return true
    }

    /// 枠を切り抜いて埋める（aspectFill）のに要る画像の大きさ（ピクセル）。縦横比が分からなければ、枠と同じ比とみなす。
    static func requiredPixelSize(tileSize: CGSize, displayScale: Double, aspectRatio: Double?) -> CGSize {
        let tile = CGSize(width: tileSize.width * displayScale, height: tileSize.height * displayScale)
        guard let aspectRatio, aspectRatio > 0 else { return tile }
        let width = max(tile.width, tile.height * aspectRatio)
        return CGSize(width: width, height: width / aspectRatio)
    }

    /// 縦横比はサーバーが返す幅と高さから決まり、極端に細長いと`length`が整数に収まらない。整数に直す前に上限で止める。
    private static func roundedPixelSize(_ length: CGFloat) -> Int {
        let steps = max(Int((min(Double(length), Double(maxPixelSizeLimit)) / Double(pixelSizeStep)).rounded(.up)), 1)
        return min(steps * pixelSizeStep, maxPixelSizeLimit)
    }

    private static func pixelSize(of size: MediaAttachment.Size?) -> CGSize? {
        guard let width = size?.width, let height = size?.height, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}
