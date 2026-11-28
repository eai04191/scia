public import CoreGraphics

/// 見本の1つの行の、1つのコンテナのガイド線。座標は見本全体（並べたタイムライン）のもの。
public struct AppearanceGuideFrame: Sendable, Equatable {
    /// 見本の中の行の番号。上から0。
    public var row: Int
    public var guide: StackLayoutGuide<PostLayoutPart>

    public init(row: Int, guide: StackLayoutGuide<PostLayoutPart>) {
        self.row = row
        self.guide = guide
    }
}

/// 値を変えて部品が新しい位置へ動くあいだ、ガイド線と強調表示も同じ進み具合で動かすための補間（docs/appearance.mdの「ガイド線」）。
/// 部品は行の動きで動くが、ガイド線と強調表示は見本の上に重ねて描くので、前に描いた位置から新しい位置まで、行と同じスプリングの進み具合で補う。
public enum AppearanceGuideTransition {
    /// `from`から`to`へ、進み具合`progress`だけ進めた位置。同じ行の同じコンテナ（`tag`）どうしを補い、前になかったコンテナは新しい位置で描く。
    public static func interpolate(from: [AppearanceGuideFrame], to: [AppearanceGuideFrame], progress: CGFloat) -> [AppearanceGuideFrame] {
        to.map { target in
            guard let start = from.first(where: { $0.row == target.row && $0.guide.tag == target.guide.tag }) else { return target }
            var guide = target.guide
            guide.frame = interpolate(start.guide.frame, guide.frame, progress)
            guide.slots = guide.slots.map { slot in
                guard let old = start.guide.slots.first(where: { $0.index == slot.index && $0.content == slot.content }) else { return slot }
                var slot = slot
                slot.frame = interpolate(old.frame, slot.frame, progress)
                return slot
            }
            guide.columns = guide.columns.map { line in interpolate(start.guide.columns.first { $0.index == line.index }, line, progress) }
            guide.rows = guide.rows.map { line in interpolate(start.guide.rows.first { $0.index == line.index }, line, progress) }
            guide.verticalGaps = guide.verticalGaps.map { line in interpolate(start.guide.verticalGaps.first { $0.index == line.index }, line, progress) }
            if start.guide.alignmentLines.count == guide.alignmentLines.count {
                guide.alignmentLines = zip(start.guide.alignmentLines, guide.alignmentLines).map { $0 + ($1 - $0) * progress }
            }
            return AppearanceGuideFrame(row: target.row, guide: guide)
        }
    }

    /// 強調表示の枠。数が同じなら順に補い、違えば新しい位置で描く。
    public static func interpolate(from: [CGRect], to: [CGRect], progress: CGFloat) -> [CGRect] {
        guard from.count == to.count else { return to }
        return zip(from, to).map { interpolate($0, $1, progress) }
    }

    static func interpolate(_ from: CGRect, _ to: CGRect, _ progress: CGFloat) -> CGRect {
        CGRect(
            x: from.minX + (to.minX - from.minX) * progress,
            y: from.minY + (to.minY - from.minY) * progress,
            width: from.width + (to.width - from.width) * progress,
            height: from.height + (to.height - from.height) * progress
        )
    }

    private static func interpolate(_ from: StackLayoutGuide<PostLayoutPart>.Line?, _ to: StackLayoutGuide<PostLayoutPart>.Line, _ progress: CGFloat) -> StackLayoutGuide<PostLayoutPart>.Line {
        guard let from else { return to }
        var line = to
        line.start = from.start + (to.start - from.start) * progress
        line.end = from.end + (to.end - from.end) * progress
        return line
    }
}
