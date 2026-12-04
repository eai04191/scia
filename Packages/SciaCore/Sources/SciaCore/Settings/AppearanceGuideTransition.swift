public import CoreGraphics

/// プレビューの1行内にある、1コンテナ分のガイド線。座標系はプレビュー全体（並んだタイムライン）基準。
public struct AppearanceGuideFrame: Sendable, Equatable {
    /// プレビュー内の行インデックス（先頭から0始まり）。
    public var row: Int
    public var guide: AppearanceGuide

    public init(row: Int, guide: AppearanceGuide) {
        self.row = row
        self.guide = guide
    }
}

/// 値を変更してパーツが新しい位置へ移動する間、ガイド線とハイライトも同じ進捗で追従させるための補間（docs/appearance.mdの「ガイド線」）。
/// パーツは行のアニメーションで移動するが、ガイド線とハイライトはプレビュー上に重ねて描画するため、直前の位置から新しい位置まで行と同じスプリングの進捗で補間する。
public enum AppearanceGuideTransition {
    /// `from`から`to`へ進捗`progress`で補間した位置を返す。同じ行・同じコンテナ（`tag`）同士を補間し、新規に現れたコンテナは新しい位置のまま描画する。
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

    /// ハイライトの矩形群。数が一致すれば順に補間し、異なれば新しい位置のまま描画する。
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

    private static func interpolate(_ from: AppearanceGuide.Line?, _ to: AppearanceGuide.Line, _ progress: CGFloat) -> AppearanceGuide.Line {
        guard let from else { return to }
        var line = to
        line.start = from.start + (to.start - from.start) * progress
        line.end = from.end + (to.end - from.end) * progress
        return line
    }
}
