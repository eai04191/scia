import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// 絵文字ピッカーのUnicodeの絵文字の画像を、端末に置いて持つ仕組み。
@MainActor
@Suite(.failureState, .scratch)
struct EmojiGlyphArchiveTests {
    /// スイートはテストごとに作られるので、テストごとに別の場所になる。
    private let directory = TestScratch.url("EmojiGlyphArchiveTests")

    private static let geometry = EmojiGlyphArchive.Geometry(
        pointSize: 28, width: 40, height: 40, scale: 2, style: .twemoji, systemVersion: EmojiGlyphArchive.systemVersion
    )

    private func makeArchive(capacity: Int?) -> EmojiGlyphArchive {
        EmojiGlyphArchive(directory: directory) { capacity }
    }

    /// 空きが足りれば、描く大きさの画像も作り、端末に置いた画像を描く大きさで返す。起動し直しても読める。
    @Test func buildsFullImagesWithRoom() async throws {
        let archive = makeArchive(capacity: Int.max)
        archive.use(Self.geometry)

        await archive.build(["😀"])

        // 小さい画像と描く大きさの画像は、別々に書くので、描く大きさの画像が入るまで待つ。
        let glyph = try #require(await waitForGlyph("😀", in: archive) { $0.isFull })
        #expect(glyph.isFull)
        #expect(glyph.image.height == Self.geometry.pixelHeight)
        await archive.flush()
        let reopened = makeArchive(capacity: Int.max)
        reopened.loadStoredGeometry(style: .twemoji)
        #expect(reopened.glyph(for: "😀", geometry: Self.geometry)?.isFull == true)
    }

    /// 空きが足りなければ、小さい画像だけを作る。
    @Test func buildsOnlySmallImagesWithoutRoom() async throws {
        let archive = makeArchive(capacity: 0)
        archive.use(Self.geometry)

        await archive.build(["😀"])

        let glyph = try #require(await waitForGlyph("😀", in: archive))
        #expect(!glyph.isFull)
        #expect(glyph.image.height == EmojiGlyphArchive.smallPixelHeight)
    }

    /// 描画サイズか絵文字スタイルが変わったら、前の画像は使わず、保存済みの画像を削除して作り直す。
    @Test func discardsImagesWhenGeometryChanges() async throws {
        let archive = makeArchive(capacity: Int.max)
        archive.use(Self.geometry)
        await archive.build(["😀"])
        _ = await waitForGlyph("😀", in: archive) { $0.isFull }
        await archive.flush()

        var changed = Self.geometry
        changed.style = .system
        archive.use(changed)

        #expect(archive.glyph(for: "😀", geometry: changed) == nil)
        #expect(archive.glyph(for: "😀", geometry: Self.geometry) == nil)
        let reopened = makeArchive(capacity: Int.max)
        reopened.loadStoredGeometry(style: .twemoji)
        #expect(reopened.glyph(for: "😀", geometry: Self.geometry) == nil, "絵文字スタイルの設定が違うので読まない")
    }

    /// どれかのプリセットが使う絵文字スタイルの画像は、次の起動でほかのスタイルに切り替えても削除しない。プリセットを行き来するたびに作り直さないため。
    /// どのプリセットも使わないスタイルの画像は、今までどおり削除する。
    @Test(arguments: [true, false])
    func keepsImagesOfStylesInPresets(keepsTwemoji: Bool) async throws {
        let archive = makeArchive(capacity: Int.max)
        archive.use(Self.geometry)
        await archive.build(["😀"])
        _ = await waitForGlyph("😀", in: archive) { $0.isFull }
        await archive.flush()

        // 次の起動で、ほかのスタイルに切り替えてから戻る。
        let relaunched = makeArchive(capacity: Int.max)
        relaunched.keep(styles: keepsTwemoji ? [.system, .twemoji] : [.system])
        var other = Self.geometry
        other.style = .system
        relaunched.use(other)
        let next = makeArchive(capacity: Int.max)
        next.use(Self.geometry)

        #expect((next.glyph(for: "😀", geometry: Self.geometry) != nil) == keepsTwemoji)
    }

    /// プリセットを削除するなどして、どのプリセットも使わなくなったスタイルの画像は、その場で削除する。同じサイズとスタイルのまま使い続けると、削除するタイミングが来ないため。
    @Test func removesImagesOfStylesNoLongerInPresets() async throws {
        let archive = makeArchive(capacity: Int.max)
        archive.use(Self.geometry)
        await archive.build(["😀"])
        _ = await waitForGlyph("😀", in: archive) { $0.isFull }
        await archive.flush()
        let relaunched = makeArchive(capacity: Int.max)
        relaunched.keep(styles: [.system, .twemoji])
        var other = Self.geometry
        other.style = .system
        relaunched.use(other)

        relaunched.keep(styles: [.system])

        let next = makeArchive(capacity: Int.max)
        next.use(Self.geometry)
        #expect(next.glyph(for: "😀", geometry: Self.geometry) == nil)
    }

    /// アカウントのプリセット用絵文字スタイルの画像は、現在のサイズとスタイルを変えずに作り、ウィンドウごとにスタイルが違っても参照できる。
    /// どのプリセットも使わないスタイルなら、現在のサイズとスタイルでない画像は参照しない。
    @Test func buildsAndServesAccountStyleWithoutSwitching() async throws {
        let archive = makeArchive(capacity: Int.max)
        var system = Self.geometry
        system.style = .system
        archive.keep(styles: [.system, .twemoji])
        archive.use(system)

        archive.prepare(Self.geometry)
        await archive.build(["😀"], geometry: Self.geometry)

        let glyph = try #require(await waitForGlyph("😀", in: archive) { $0.isFull })
        #expect(glyph.isFull)
        #expect(archive.recordedGeometry(style: .system) == system, "絵文字ピッカーが記録したサイズとスタイルは変えない")
        archive.keep(styles: [.system])
        #expect(archive.glyph(for: "😀", geometry: Self.geometry) == nil)
    }

    /// バックグラウンドで生成する側は、絵文字ピッカーが記録したサイズがあればそれを使い、なければ自分で計算したサイズを使う。
    /// スケールの異なるディスプレイにシーンが複数あると、計算したサイズが絵文字ピッカーのものと食い違い、互いの画像を消し合うため。
    @Test func prefersGeometryRecordedByPalette() {
        makeArchive(capacity: Int.max).use(Self.geometry)

        let reopened = makeArchive(capacity: Int.max)
        #expect(reopened.loadStoredGeometry(style: .twemoji))
        #expect(makeArchive(capacity: Int.max).loadStoredGeometry(style: .system) == false, "絵文字スタイルの設定が違えば、記録したサイズは使わない")
    }

    /// 描画サイズを切り替えて戻っても、前に作った画像は、起動し直したあとも読める。
    /// 切り替えたときに前のフォルダーを削除すると、戻ったときに使い回すライターが書き込んだはずの画像がファイルに残らないため。
    @Test func keepsImagesAfterSwitchingBack() async throws {
        let archive = makeArchive(capacity: Int.max)
        archive.use(Self.geometry)
        await archive.build(["😀"])
        _ = await waitForGlyph("😀", in: archive) { $0.isFull }
        await archive.flush()

        var changed = Self.geometry
        changed.style = .system
        archive.use(changed)
        archive.use(Self.geometry)

        let reopened = makeArchive(capacity: Int.max)
        reopened.loadStoredGeometry(style: .twemoji)
        #expect(reopened.glyph(for: "😀", geometry: Self.geometry)?.isFull == true)
    }

    /// 文字として描かれる絵文字（twemojiの「©」）は、外観モードで色が変わるので、形だけで持つ。色の付いた絵文字は、色のまま持つ。
    @Test func keepsTextGlyphsAsShape() async throws {
        let archive = makeArchive(capacity: Int.max)
        archive.use(Self.geometry)

        await archive.build(["©", "😀"])

        #expect(try #require(await waitForGlyph("©", in: archive)).isShape)
        #expect(try #require(await waitForGlyph("😀", in: archive)).isShape == false)
    }

    /// 絵文字ピッカーに並ぶどの絵文字も、外観モードで描画が変わるのは、形状のみと判定したものに限る。
    /// 外観モードで変わる絵文字を色のまま持つと、外観モードを切り替えたときに前の外観モードの色で表示されるため。
    @Test(arguments: EmojiStyle.allCases, StandardEmojiCatalog.groups.indices)
    func onlyShapesChangeWithAppearance(style: EmojiStyle, group: Int) async throws {
        var geometry = Self.geometry
        geometry.style = style
        var changed: [String] = []
        var shapes: [String] = []
        for emoji in StandardEmojiAvailability.groups(for: style)[group].emojis {
            func render(_ userInterfaceStyle: UIUserInterfaceStyle) async -> CGImage? {
                await EmojiGlyphImageStore.draw(EmojiGlyphImageStore.Request(
                    text: emoji.emoji, pointSize: geometry.pointSize, style: style, width: geometry.width, height: geometry.height, scale: geometry.scale, userInterfaceStyle: userInterfaceStyle
                )).cgImage
            }
            let light = try #require(await render(.light))
            let dark = try #require(await render(.dark))
            if Self.pixels(light) != Self.pixels(dark) {
                changed.append(emoji.emoji)
            }
            if EmojiGlyphArchive.isShape(light) {
                shapes.append(emoji.emoji)
            }
        }
        #expect(changed == shapes)
    }

    private static func pixels(_ image: CGImage) -> Data? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.data.map { Data(bytes: $0, count: image.width * image.height * 4) }
    }

    /// 追加処理はバックグラウンドで書き込むため、参照できるようになるまで待つ。
    private func waitForGlyph(
        _ text: String, in archive: EmojiGlyphArchive, until condition: (EmojiGlyphArchive.Glyph) -> Bool = { _ in true }
    ) async -> EmojiGlyphArchive.Glyph? {
        try? await waitUntil { archive.glyph(for: text, geometry: Self.geometry).map(condition) == true }
        return archive.glyph(for: text, geometry: Self.geometry)
    }
}
