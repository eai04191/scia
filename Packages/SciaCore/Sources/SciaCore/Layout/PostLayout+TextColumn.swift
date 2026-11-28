public import CoreGraphics

extension PostLayout {
    /// 行の左の余白から本文の左端までの長さ。本文を置かなければ、アバターと投稿のコンテキストのほかの部品のうち、いちばん左のもの。
    /// 投稿の行の区切り線を、ここから引く（docs/post-layout.mdの「区切り線と返信をつなぐ線」）。行を並べる前に決めるので、レイアウトの形から求める。
    /// 部品の大きさは、アバターだけ`avatarSide`の正方形にし、ほかは渡した幅いっぱいにする。左端はすき間、余白、固定値で決まり、部品の中身によらないため。
    /// - Parameter width: 行の余白の内側の幅。右や中央に寄せた部品のほかは、左端は幅によらない。
    public func textColumnLeading(avatarSide: CGFloat, width: CGFloat, spacing: (SpacingScale.Level) -> CGFloat) -> CGFloat {
        let result = StackLayout.layout(stackNode(spacing: spacing), width: width) { part, width -> StackLayoutMeasure? in
            StackLayoutMeasure(size: part == .avatar ? CGSize(width: avatarSide, height: avatarSide) : CGSize(width: width, height: 1))
        }
        let frames: [PostLayoutPart: CGRect] = result?.frames ?? [:]
        let others = frames.filter { $0.key != .avatar && !PostLayoutPart.contextParts.contains($0.key) }.map(\.value.minX)
        return frames[.body]?.minX ?? others.min() ?? 0
    }
}
