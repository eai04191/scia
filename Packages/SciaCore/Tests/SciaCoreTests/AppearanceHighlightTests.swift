import CoreGraphics
import SciaCore
import Testing

/// 「外観」の「投稿」の項目が、プレビューのどの部品を示すかを確かめる。
@MainActor
struct AppearanceHighlightTests {
    /// 投稿は本文の下に並べ、引用とXの投稿だけを本文の右に出すとき、「右に並べるときの大きさ」は、大きさの効かない投稿のメディアではなく、カードの右のメディアを示す。
    @Test func besideSideHighlightsEmbedMediaWhenOnlyEmbedsAreBeside() throws {
        let postMedia = CGRect(x: 0, y: 0, width: 300, height: 200)
        let embedMedia = CGRect(x: 240, y: 40, width: 64, height: 64)
        let rows: [AppearancePreviewFrames] = [[.media: [postMedia]], [.xPostBesideMedia: [embedMedia]]]

        let found = try #require(AppearanceHighlight(AppearanceCatalog.mediaBesideSide)?.locate(in: rows))

        #expect(found.row == 1)
        #expect(found.rects == [embedMedia])
    }

    /// 投稿を本文の右に出していれば、投稿の右のメディアを先に示す。
    @Test func besideSideHighlightsPostMediaFirst() throws {
        let postMedia = CGRect(x: 300, y: 10, width: 64, height: 64)
        let embedMedia = CGRect(x: 240, y: 40, width: 64, height: 64)
        let rows: [AppearancePreviewFrames] = [[.besideMedia: [postMedia]], [.xPostBesideMedia: [embedMedia]]]

        let found = try #require(AppearanceHighlight(AppearanceCatalog.mediaBesideSide)?.locate(in: rows))

        #expect(found.row == 0)
    }
}

/// 強調表示の場所は、描画処理が値を適用した場所から決まる。項目ごとに場所を手動で列挙すると、値を参照しているのにハイライトされない場所が残るため。
@MainActor
struct RecordedHighlightTests {
    private func members(_ highlight: AppearanceHighlight?) -> [AppearanceHighlight] {
        if case .union(let members) = highlight { members } else { highlight.map { [$0] } ?? [] }
    }

    /// 漢字の字形は、漢字が含まれうる文字を描画するすべての部品を示し、英数字のみのハンドルは示さない。
    @Test func glyphLanguageShowsEveryTextThatReadsIt() {
        let places = members(AppearanceHighlight(.glyphLanguage))
        #expect(places.contains(AppearanceTexts.name.highlight))
        #expect(places.contains(AppearanceTexts.linkCardTitle.highlight))
        #expect(places.contains(AppearanceTexts.quoteBody.highlight))
        #expect(!places.contains(AppearanceTexts.handle.highlight))
    }

    /// アバターの角の丸さは、投稿、投稿のコンテキスト、引用のアバターのどれも示す。
    @Test func avatarCornersShowEveryAvatar() {
        let places = members(AppearanceHighlight(AppearanceCatalog.avatarCornerRatio))
        #expect(places.contains(.part(.avatarCorners)))
        #expect(places.contains(.part(.contextAvatar)))
        #expect(places.contains(.part(.xPostAvatar)))
    }

    /// 本文の文字サイズは、ほかの文字サイズの基準であるため、それを基準にする文字も示す。
    @Test func bodySizeShowsTextsSizedFromIt() {
        let places = members(AppearanceHighlight(AppearanceTexts.body.size))
        #expect(places.contains(AppearanceTexts.body.highlight))
        #expect(places.contains(AppearanceTexts.time.highlight))
        #expect(places.contains(AppearanceTexts.actionBarCounts.highlight))
    }

    /// 件数の文字は、件数を出していなければアクションバーを示す。「件数を表示」を切っても、件数の文字の項目は触れるため。
    @Test func actionBarCountsTextShowsActionBarWithoutCounts() throws {
        let bar = CGRect(x: 0, y: 100, width: 300, height: 30)
        let found = try #require(AppearanceHighlight(AppearanceTexts.actionBarCounts.size)?.locate(in: [[.actionBar: [bar]]]))
        #expect(found.rects == [bar])
    }

    /// 1か所でだけ読む項目は、その場所だけを示す。
    @Test func singlePlaceIsShownAsIs() {
        #expect(AppearanceHighlight(AppearanceCatalog.avatarSize) == .part(.avatar))
    }
}

/// いくつもの場所を合わせて示すときは、並びの先の場所が見つかる行を選ぶ。
@MainActor
struct UnionHighlightTests {
    @Test func picksTheRowOfTheFirstPlace() throws {
        let rows: [AppearancePreviewFrames] = [
            [.actionBarIcons: [CGRect(x: 0, y: 0, width: 10, height: 10)]],
            [.reactionGlow: [CGRect(x: 0, y: 20, width: 10, height: 10)], .actionBarIcons: [CGRect(x: 0, y: 40, width: 10, height: 10)]],
        ]
        let found = try #require(AppearanceHighlight.union([.part(.reactionGlow), .part(.actionBarIcons)]).locate(in: rows))
        #expect(found.row == 1)
        #expect(found.rects.count == 2)
    }
}
