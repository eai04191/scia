import CoreGraphics
import Foundation
import Testing
@testable import SciaCore

struct MediaThumbnailSelectionTests {
    private let original = URL(string: "https://example.com/original.png")
    private let preview = URL(string: "https://example.com/small.png")
    private let allowsOriginal = MediaThumbnailPolicy(enhancement: .enhancement(onExpensiveNetwork: true), upscaleTolerance: 1)

    private func attachment(
        _ type: MediaAttachment.Kind = .image,
        original originalSize: (Int, Int)? = (3_840, 2_160),
        small smallSize: (Int, Int)? = (640, 360),
        hasOriginalURL: Bool = true
    ) -> MediaAttachment {
        MediaAttachment(
            id: "1",
            type: type,
            url: hasOriginalURL ? original : nil,
            previewUrl: preview,
            meta: MediaAttachment.Meta(
                original: originalSize.map { MediaAttachment.Size(width: $0.0, height: $0.1) },
                small: smallSize.map { MediaAttachment.Size(width: $0.0, height: $0.1) }
            )
        )
    }

    private func request(
        _ attachment: MediaAttachment,
        tile: CGSize = CGSize(width: 340, height: 191.25),
        scale: Double = 3,
        policy: MediaThumbnailPolicy? = nil
    ) -> MediaThumbnailRequest? {
        MediaThumbnailSelection.request(for: attachment, tileSize: tile, displayScale: scale, policy: policy ?? allowsOriginal)
    }

    /// iPhone 16 Proで幅いっぱいに出すと約1,000ピクセル要り、640ピクセルのプレビューでは足りない。
    @Test func readsOriginalWhenPreviewIsTooSmallForTheTile() {
        #expect(request(attachment())?.url == original)
    }

    @Test func readsPreviewWhenItCoversTheTile() {
        #expect(request(attachment(), tile: CGSize(width: 160, height: 90), scale: 3)?.url == preview)
    }

    /// 許容された拡大倍率以内であれば、プレビュー画像で十分とみなす。
    @Test func upscaleToleranceAcceptsASlightlySmallerPreview() {
        let tolerant = MediaThumbnailPolicy(enhancement: .enhancement(onExpensiveNetwork: true), upscaleTolerance: 1.6)
        #expect(request(attachment(), policy: tolerant)?.url == preview)
        let strict = MediaThumbnailPolicy(enhancement: .enhancement(onExpensiveNetwork: true), upscaleTolerance: 1.5)
        #expect(request(attachment(), policy: strict)?.url == original)
    }

    /// 低データモードなどでオリジナル画像の取得が許可されていない場合は、解像度が不足していてもプレビュー画像を取得する。
    @Test func readsPreviewWhenOriginalIsNotAllowed() {
        let policy = MediaThumbnailPolicy(enhancement: nil, upscaleTolerance: 1)
        #expect(request(attachment(), policy: policy)?.url == preview)
    }

    /// オリジナル画像の取得が許可されていない条件では、プレビュー画像がなくてもオリジナル画像へフォールバックしない。
    @Test func readsNothingWithoutPreviewWhenOriginalIsNotAllowed() {
        let noPreview = MediaAttachment(id: "1", type: .image, url: original, previewUrl: nil)
        let policy = MediaThumbnailPolicy(enhancement: nil, upscaleTolerance: 1)
        #expect(request(noPreview, policy: policy) == nil)
        #expect(request(noPreview)?.url == original)
    }

    /// プレビュー画像のサイズを返さないサーバーでは、解像度が十分か判定できないためオリジナル画像を取得する。
    @Test func readsOriginalWhenPreviewSizeIsUnknown() {
        #expect(request(attachment(small: nil), tile: CGSize(width: 50, height: 50))?.url == original)
    }

    /// オリジナル画像がプレビューと同じサイズなら、再取得しても高精細にならないためプレビューを使う。
    @Test func readsPreviewWhenOriginalIsNoLargerThanPreview() {
        #expect(request(attachment(original: (400, 300), small: (400, 300)))?.url == preview)
    }

    @Test func readsPreviewWhenThereIsNoOriginalURL() {
        #expect(request(attachment(hasOriginalURL: false))?.url == preview)
    }

    private func video(
        _ type: MediaAttachment.Kind = .video,
        preview: String = "https://files.example.social/media_attachments/files/111/222/333/small/abc.png",
        previewRemoteUrl: String? = nil
    ) -> MediaAttachment {
        MediaAttachment(
            id: "1",
            type: type,
            url: original,
            previewUrl: URL(string: preview),
            previewRemoteUrl: previewRemoteUrl.flatMap(URL.init(string:)),
            meta: MediaAttachment.Meta(
                original: MediaAttachment.Size(width: 1_920, height: 1_080),
                small: MediaAttachment.Size(width: 640, height: 360)
            )
        )
    }

    /// 動画から自動生成されたプレビューで解像度が足りない場合は、元動画の先頭から最初のフレームを生成し、生成できなければプレビューを使う。
    @Test func videoAndGifReadTheFirstFrameWhenThePreviewIsTooSmall() throws {
        for type in [MediaAttachment.Kind.video, .gifv] {
            let attachment = video(type)
            let request = try #require(request(attachment))
            #expect(request.url == original)
            #expect(request.source == .videoFrame(fallback: try #require(attachment.previewUrl)))
        }
    }

    /// 自サーバーがメディアキャッシュを削除したリモート投稿では、プレビューURLが`media_proxy`経由になる。投稿者が独自サムネイルを設定していなければ、動画から自動生成されたものとみなす。
    @Test func mediaProxyPreviewWithoutRemoteThumbnailIsGeneratedFromTheVideo() {
        #expect(request(video(preview: "https://example.social/media_proxy/123/small"))?.source != .image)
    }

    /// 投稿者が設定したサムネイルは差し替えない。リモート投稿では`previewRemoteUrl`が設定され、自サーバーの投稿ではプレビューURLが`thumbnails/…/original/…`となる。
    @Test func authorThumbnailIsKept() {
        let remote = video(previewRemoteUrl: "https://other.example/media_attachments/thumbnails/1/original/thumb.png")
        #expect(request(remote)?.url == remote.previewUrl)
        #expect(request(remote)?.source == .image)

        let local = video(preview: "https://files.example.social/media_attachments/thumbnails/111/222/333/original/thumb.png")
        #expect(request(local)?.url == local.previewUrl)

        let proxied = video(preview: "https://example.social/media_proxy/123/small", previewRemoteUrl: "https://other.example/thumb.png")
        #expect(request(proxied)?.source == .image)
    }

    /// 動画から自動生成されたか判別できないプレビューは差し替えない。`small`はパスセグメント単位で判定する。
    @Test func unknownPreviewIsKept() {
        #expect(request(video(preview: "https://example.com/small.png"))?.source == .image)
        #expect(request(video(preview: "https://example.com/smaller/abc.png"))?.source == .image)
    }

    @Test func videoReadsPreviewWhenOriginalIsNotAllowed() {
        let policy = MediaThumbnailPolicy(enhancement: nil, upscaleTolerance: 1)
        #expect(request(video(), policy: policy)?.source == .image)
    }

    @Test func videoReadsPreviewWhenItCoversTheTile() {
        #expect(request(video(), tile: CGSize(width: 160, height: 90), scale: 3)?.source == .image)
    }

    @Test func audioAndUnknownKindsHaveNoThumbnail() {
        #expect(request(attachment(.audio)) == nil)
        #expect(request(attachment(.unknown("pdf"))) == nil)
    }

    /// 縦長画像は上下をクロップして表示領域の幅を埋めるため、表示領域より縦に長いサイズが必要になる。
    /// 長辺だけを表示領域のサイズで算出すると、幅が不足してぼやけてしまう。
    @Test func requiredSizeCoversTheTileWhenCropped() {
        let size = MediaThumbnailSelection.requiredPixelSize(
            tileSize: CGSize(width: 340, height: 340 / 0.75),
            displayScale: 3,
            aspectRatio: 9.0 / 16.0
        )
        #expect(size.width == 1_020)
        #expect(abs(size.height - 1_020 * 16 / 9) < 0.001)

        let tall = attachment(original: (1_080, 1_920), small: (360, 640))
        let request = request(tall, tile: CGSize(width: 340, height: 340 / 0.75))
        #expect(request?.url == original)
        #expect(request?.maxPixelSize == 2_048)
    }

    /// 横長画像を縦長の表示領域に出す場合は、左右をクロップして高さを埋める。
    @Test func requiredSizeCoversTheHeightOfANarrowTile() {
        let size = MediaThumbnailSelection.requiredPixelSize(tileSize: CGSize(width: 100, height: 200), displayScale: 2, aspectRatio: 2)
        #expect(size == CGSize(width: 800, height: 400))
    }

    @Test func requiredSizeFallsBackToTheTileWhenAspectRatioIsUnknown() {
        let size = MediaThumbnailSelection.requiredPixelSize(tileSize: CGSize(width: 100, height: 50), displayScale: 3, aspectRatio: nil)
        #expect(size == CGSize(width: 300, height: 150))
    }

    /// 表示領域のサイズがわずかに変わっても同じデコード済みキャッシュを再利用できるよう、`maxPixelSize`を段階値に切り上げる。
    @Test func maxPixelSizeIsRoundedUpToSteps() {
        #expect(request(attachment(), tile: CGSize(width: 340, height: 191.25))?.maxPixelSize == 1_024)
        #expect(request(attachment(), tile: CGSize(width: 342, height: 192.375))?.maxPixelSize == 1_280)
        #expect(request(attachment(), tile: CGSize(width: 10_000, height: 5_625))?.maxPixelSize == 4_096)
    }

    /// オリジナル画像は高画質化目的の通信、プレビュー画像は表示必須の通信として送信する。低データモード等の回線変更時には、オリジナル画像だけがOSによって抑制される。
    @Test func originalIsSentAsEnhancementAndPreviewAsDisplay() {
        let enhancement = RequestPurpose.enhancement(onExpensiveNetwork: false)
        let policy = MediaThumbnailPolicy(enhancement: enhancement, upscaleTolerance: 1)
        #expect(request(attachment(), policy: policy)?.purpose == enhancement)
        let small = request(attachment(), tile: CGSize(width: 100, height: 56.25), policy: policy)
        #expect(small?.url == preview)
        #expect(small?.purpose == .display)
    }

    /// オリジナル画像にはビューア表示用と同じファイルであることを示すフラグを付け、プレビュー画像には付けない。通信目的をプリフェッチに変更してもこのフラグは保持される。
    @Test func originalIsMarkedAndKeptWhenSentAsPrefetch() {
        let original = request(attachment())
        #expect(original?.isOriginal == true)
        #expect(original?.sent(as: .prefetch).isOriginal == true)
        #expect(original?.sent(as: .prefetch).purpose == .prefetch)
        #expect(request(attachment(), tile: CGSize(width: 100, height: 56.25))?.isOriginal == false)
    }

    /// 動画の先頭フレーム取得も高画質化目的の通信として送信する。
    @Test func videoFrameIsSentAsEnhancement() {
        let enhancement = RequestPurpose.enhancement(onExpensiveNetwork: true)
        let policy = MediaThumbnailPolicy(enhancement: enhancement, upscaleTolerance: 1)
        let video = MediaAttachment(
            id: "1",
            type: .video,
            url: URL(string: "https://example.com/media_attachments/files/1/original/video.mp4"),
            previewUrl: URL(string: "https://example.com/media_attachments/files/1/small/video.png"),
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_920, height: 1_080), small: MediaAttachment.Size(width: 640, height: 360))
        )
        let frame = request(video, policy: policy)
        #expect(frame?.source != .image)
        #expect(frame?.purpose == enhancement)
    }
}
