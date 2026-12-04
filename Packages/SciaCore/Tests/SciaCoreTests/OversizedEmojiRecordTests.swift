import Foundation
import SciaTesting
import Testing
@testable import SciaCore

@Suite(.scratch)
struct OversizedEmojiRecordTests {
    private let file = TestScratch.url("OversizedEmojiRecordTests").appending(path: "oversized.json")

    private func url(_ name: String) throws -> URL {
        try #require(URL(string: "https://files.example.social/custom_emojis/\(name)"))
    }

    /// 記録したサイズはアプリを再起動しても参照できる。
    @Test func keepsRecordAcrossInstances() throws {
        OversizedEmojiRecord(file: file).record(try url("big.gif"), width: 2_000, height: 2_000, frameCount: 10)

        let record = OversizedEmojiRecord(file: file)

        #expect(record.contains(try url("big.gif")))
        #expect(!record.contains(try url("other.gif")))
    }

    /// バージョンのない旧形式のファイルは読み込まない。プリフェッチが別の絵文字の画像として保存したファイルから記録したサイズを持ち越さないため。
    @Test func ignoresRecordWithoutVersion() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = #"[{"url":"https://files.example.social/custom_emojis/big.gif","width":2000,"height":2000,"frameCount":10}]"#
        try Data(old.utf8).write(to: file)

        let record = OversizedEmojiRecord(file: file)

        #expect(!record.contains(try url("big.gif")))
        #expect(!record.wasKnownAtLaunch(try url("big.gif")))
    }

    /// 静止画版を選ぶのは起動時にすでに記録されていたものだけにする。この起動中に記録したものは次の起動から適用する。
    @Test func choiceUsesOnlyRecordsKnownAtLaunch() throws {
        let emoji = CustomEmoji(shortcode: "big", url: try url("big.gif"), staticUrl: try url("big_static.png"))
        let record = OversizedEmojiRecord(file: file)

        record.record(emoji.url, width: 2_000, height: 2_000, frameCount: 10)

        #expect(EmojiImageChoice(animates: true, oversized: record).url(of: emoji) == emoji.url)
        #expect(EmojiImageChoice(animates: true, oversized: OversizedEmojiRecord(file: file)).url(of: emoji) == emoji.staticUrl)
    }

    /// アニメーション再生できるかは、記録したサイズを参照するたびに現在の上限と照合して判定する。上限に収まるサイズが記録されていても、サイズ超過とは判定しない。
    @Test func appliesCurrentLimitsToRecordedSize() throws {
        let record = OversizedEmojiRecord(file: file)

        record.record(try url("small.gif"), width: 100, height: 100, frameCount: 10)

        #expect(!record.contains(try url("small.gif")))
    }

    /// 上限件数を超えたら、古いものから削除する。
    @Test func dropsOldestOverMaxCount() throws {
        let maxCount = 10
        let record = OversizedEmojiRecord(file: file, maxCount: maxCount)

        for index in 0...maxCount {
            record.record(try url("\(index).gif"), width: 2_000, height: 2_000, frameCount: 2)
        }

        #expect(!record.contains(try url("0.gif")))
        #expect(record.contains(try url("1.gif")))
        #expect(record.contains(try url("\(maxCount).gif")))
    }

    /// アニメーション表示する箇所では元の画像を、静止画表示する箇所では静止画版を使う。
    @Test func choosesOriginalOnlyWhereAnimated() throws {
        let emoji = CustomEmoji(shortcode: "blob", url: try url("blob.gif"), staticUrl: try url("blob_static.png"))

        #expect(EmojiImageChoice(animates: true, oversized: nil).url(of: emoji) == emoji.url)
        #expect(EmojiImageChoice(animates: true, oversized: nil).animationURL(of: emoji) == emoji.url)
        #expect(EmojiImageChoice.still.url(of: emoji) == emoji.staticUrl)
        #expect(EmojiImageChoice.still.animationURL(of: emoji) == nil)
    }

    /// 取得した画像がこの絵文字のものかは、元の画像と静止画版の両方で判定する。
    @Test func findsEitherImageAmongLoadedURLs() throws {
        let emoji = CustomEmoji(shortcode: "blob", url: try url("blob.gif"), staticUrl: try url("blob_static.png"))

        #expect(emoji.hasImage(in: [emoji.url]))
        #expect([emoji].hasImage(in: [emoji.staticUrl]))
        #expect(!emoji.hasImage(in: [try url("other.png")]))
    }

    /// アニメーション制限を超えるサイズは、フレーム数、1フレームの画素数、既定の高さで並べた画像のバイトサイズで決まる。1フレームの画像は大きくても該当しない。
    @Test func oversizedLimits() {
        #expect(!AnimatedImage.exceedsEmojiLimits(frameCount: 40, width: 128, height: 128))
        #expect(AnimatedImage.exceedsEmojiLimits(frameCount: 2, width: 1_100, height: 1_000))
        #expect(AnimatedImage.exceedsEmojiLimits(frameCount: AnimatedImage.maxFrameCount + 1, width: 16, height: 16))
        #expect(AnimatedImage.exceedsEmojiLimits(frameCount: 400, width: 128, height: 128))
        #expect(!AnimatedImage.exceedsEmojiLimits(frameCount: 1, width: 4_000, height: 4_000))
    }
}
