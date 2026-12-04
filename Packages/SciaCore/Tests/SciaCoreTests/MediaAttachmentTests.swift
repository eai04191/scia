import CoreGraphics
import Foundation
import Testing
@testable import SciaCore

struct MediaAttachmentTests {
    private func decodeFixture() throws -> Status {
        let url = try #require(Bundle.module.url(forResource: "status_with_media", withExtension: "json", subdirectory: "Fixtures"))
        return try MastodonDecoder.make().decode(Status.self, from: Data(contentsOf: url))
    }

    /// 読み込み失敗時にブラウザで開くURLは、リモートサーバーの元URLを優先し、なければ自サーバーのキャッシュURLを使う。
    @Test func browserFallbackPrefersRemoteURL() throws {
        let local = try #require(URL(string: "https://local.example/original/1.mp4"))
        let remote = try #require(URL(string: "https://remote.example/1.gif"))
        #expect(MediaAttachment(id: "1", type: .gifv, url: local, previewUrl: nil, remoteUrl: remote).browserFallbackURL == remote)
        #expect(MediaAttachment(id: "1", type: .gifv, url: local, previewUrl: nil).browserFallbackURL == local)
        #expect(MediaAttachment(id: "1", type: .gifv, url: nil, previewUrl: nil).browserFallbackURL == nil)
    }

    @Test func decodesEachKindOfAttachment() throws {
        let status = try decodeFixture()

        #expect(status.sensitive)
        #expect(status.mediaAttachments.map(\.type) == [.image, .video, .audio, .unknown("unknown")])
        let image = status.mediaAttachments[0]
        #expect(image.description == "代替テキスト")
        #expect(image.aspectRatio == 640.0 / 480.0)
        #expect(image.blurhash == "UFBWY:8_0Jxv4mx]t8t64.%M-:IUWGWAt6M}")
        // 音声などではnull。
        #expect(status.mediaAttachments[2].blurhash == nil)
        #expect(status.mediaAttachments[1].aspectRatio == 1280.0 / 720.0)
        // 他サーバーの投稿で、投稿者が動画にサムネイルを設定していれば、その元URLが入る。
        #expect(status.mediaAttachments[1].previewRemoteUrl?.absoluteString == "https://remote.example/media_attachments/thumbnails/109/876/543/original/c3f0e9b2a1d4e5f6.png")
        #expect(status.mediaAttachments[0].previewRemoteUrl == nil)
        // 音声はサイズ（アスペクト比）を持たない。
        #expect(status.mediaAttachments[2].aspectRatio == nil)
        // 処理中や未対応のファイル形式では、元ファイルのURLが存在しない。
        #expect(status.mediaAttachments[3].url == nil)
        #expect(status.mediaAttachments[3].remoteUrl?.absoluteString == "https://remote.example/files/document.pdf")
    }

    /// エンコードしてデコードし直しても添付ファイル情報が保持される。ストリーミングのテストで投稿をJSONエンコードして流すため。
    @Test func roundTripsThroughEncoding() throws {
        let status = try decodeFixture()
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601

        let decoded = try MastodonDecoder.make().decode(Status.self, from: encoder.encode(status))

        #expect(decoded.mediaAttachments == status.mediaAttachments)
        #expect(decoded.sensitive)
    }
}

struct MediaGridLayoutTests {
    @Test func stripLinesUpSquaresFromTheLeading() {
        let strip = MediaGridLayout(stripOf: 2, side: 40, spacing: 4)
        #expect(strip.frames == [CGRect(x: 0, y: 0, width: 40, height: 40), CGRect(x: 44, y: 0, width: 40, height: 40)])
        #expect(strip.height == 40)
        #expect(strip.hiddenCount == 0)
    }

    /// 行幅に収まらない分は横スクロールで表示するため、件数を制限せずすべて配置する。
    @Test func stripLinesUpEveryAttachment() {
        let strip = MediaGridLayout(stripOf: 6, side: 40, spacing: 4)
        #expect(strip.frames.count == 6)
        #expect(strip.frames.last == CGRect(x: 220, y: 0, width: 40, height: 40))
        #expect(strip.hiddenCount == 0)
    }

    /// 添付数に関わらず正方形1つにまとめ、非表示件数は表示しない。
    @Test func squareHoldsEveryAttachment() {
        let square = MediaGridLayout(squareOf: 5, side: 64)
        #expect(square.frames == [CGRect(x: 0, y: 0, width: 64, height: 64)])
        #expect(square.aspectRatio == 1)
        #expect(square.height == 64)
        #expect(square.hiddenCount == 0)
    }

    @Test func emptySquareTakesNoSpace() {
        let square = MediaGridLayout(squareOf: 0, side: 64)
        #expect(square.height == 0)
        #expect(square.frames.isEmpty)
        #expect(square.aspectRatio == nil)
    }

    @Test func emptyStripTakesNoSpace() {
        let strip = MediaGridLayout(stripOf: 0, side: 40, spacing: 4)
        #expect(strip.height == 0)
        #expect(strip.frames.isEmpty)
        #expect(strip.aspectRatio == nil)
    }

    private func layout(_ ratios: [Double?], width: CGFloat = 300) -> MediaGridLayout {
        MediaGridLayout(aspectRatios: ratios, width: width, spacing: 4, tallestAspectRatio: 0.75, widestAspectRatio: 3)
    }

    @Test func noAttachmentsTakeNoSpace() {
        let grid = layout([])
        #expect(grid.height == 0)
        #expect(grid.frames.isEmpty)
        #expect(grid.aspectRatio == nil)
    }

    @Test func singleAttachmentKeepsItsAspectRatioWithinLimits() {
        #expect(layout([2]).height == 150)
        // 縦長すぎる場合は、最小アスペクト比でクランプする。
        #expect(layout([0.25]).height == 400)
        // 横長すぎる場合も同様に最大アスペクト比でクランプする。
        #expect(layout([10]).height == 100)
        #expect(layout([10]).aspectRatio == 3)
        // サイズが不明な場合は16:9にする。
        #expect(abs(layout([nil]).height - 168.75) < 0.001)
        #expect(layout([2]).frames == [CGRect(x: 0, y: 0, width: 300, height: 150)])
    }

    /// 2つ以上の添付は、元比率に関わらず16:9の領域に並べる。
    @Test func multipleAttachmentsShareA16To9Grid() {
        let width: CGFloat = 304
        let height = width / (16.0 / 9.0)
        #expect(layout([0.5, 3], width: width).frames == [
            CGRect(x: 0, y: 0, width: 150, height: height),
            CGRect(x: 154, y: 0, width: 150, height: height),
        ])
        let three = layout([1, 1, 1], width: width)
        #expect(three.frames[0].height == height)
        #expect(three.frames[1].maxY + 4 == three.frames[2].minY)
        #expect(three.frames[2].maxY == height)
        let four = layout([1, 1, 1, 1], width: width)
        #expect(four.frames.map(\.minX) == [0, 154, 0, 154])
        #expect(four.height == height)
    }

    @Test func attachmentsBeyondFourAreCounted() {
        let grid = layout(Array(repeating: 1, count: 6))
        #expect(grid.frames.count == 4)
        #expect(grid.hiddenCount == 2)
    }

    /// 間隔が配置領域の幅や高さより大きくても、タイルサイズが負にならない。設定でアバターサイズと間隔を大きくした場合に発生する。
    @Test(arguments: [2, 3, 4])
    func spacingLargerThanTilesKeepsSizesNonNegative(count: Int) {
        let layout = MediaGridLayout(aspectRatios: Array(repeating: 1, count: count), width: 168, spacing: 100, tallestAspectRatio: 0.75, widestAspectRatio: 3)
        for frame in layout.frames {
            #expect(frame.width >= 0 && frame.height >= 0)
            #expect(frame.maxX <= 168 + 0.001 && frame.maxY <= layout.height + 0.001)
        }
    }
}
