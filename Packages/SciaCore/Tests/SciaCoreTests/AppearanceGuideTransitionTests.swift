import CoreGraphics
import Testing
@testable import SciaCore

/// 値を変えて部品が動くあいだのガイド線の補間（docs/appearance.mdの「ガイド線」）。
struct AppearanceGuideTransitionTests {
    private static func guide(tag: [Int], frame: CGRect, slot: CGRect, column: (CGFloat, CGFloat)) -> StackLayoutGuide<PostLayoutPart> {
        StackLayoutGuide(
            tag: tag, kind: .grid, frame: frame,
            slots: [.init(frame: slot, content: .part(.body), index: 0, cell: nil)],
            columns: [.init(index: 0, start: column.0, end: column.1)]
        )
    }

    /// 同じ行の同じコンテナの外枠、子の枠、列の境目を、進み具合の分だけ動かす。
    @Test func movesMatchingGuidesByProgress() {
        let from = [AppearanceGuideFrame(row: 0, guide: Self.guide(tag: [], frame: CGRect(x: 0, y: 0, width: 100, height: 40), slot: CGRect(x: 10, y: 0, width: 20, height: 40), column: (0, 50)))]
        let to = [AppearanceGuideFrame(row: 0, guide: Self.guide(tag: [], frame: CGRect(x: 0, y: 20, width: 100, height: 80), slot: CGRect(x: 30, y: 20, width: 40, height: 80), column: (0, 70)))]
        let half = AppearanceGuideTransition.interpolate(from: from, to: to, progress: 0.5)
        #expect(half[0].guide.frame == CGRect(x: 0, y: 10, width: 100, height: 60))
        #expect(half[0].guide.slots[0].frame == CGRect(x: 20, y: 10, width: 30, height: 60))
        #expect(half[0].guide.columns[0].end == 60)
        #expect(AppearanceGuideTransition.interpolate(from: from, to: to, progress: 1) == to)
    }

    /// 前になかったコンテナや、別の行のコンテナからは補わず、新しい位置で描く。
    @Test func unmatchedGuidesAppearAtTarget() {
        let from = [AppearanceGuideFrame(row: 1, guide: Self.guide(tag: [], frame: .zero, slot: .zero, column: (0, 0)))]
        let to = [AppearanceGuideFrame(row: 0, guide: Self.guide(tag: [], frame: CGRect(x: 0, y: 0, width: 10, height: 10), slot: .zero, column: (0, 5)))]
        #expect(AppearanceGuideTransition.interpolate(from: from, to: to, progress: 0.3) == to)
    }
}
