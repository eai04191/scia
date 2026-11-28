import SciaCore
import UIKit

extension AppSettings {
    /// タイムラインの行（投稿、通知、アカウント）の上下左右の余白。どの行も同じ余白にそろえる。
    var rowMargins: NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(
            top: value(of: AppearanceCatalog.rowPaddingTop),
            leading: value(of: AppearanceCatalog.rowPaddingLeading),
            bottom: value(of: AppearanceCatalog.rowPaddingBottom),
            trailing: value(of: AppearanceCatalog.rowPaddingTrailing)
        )
    }

    /// 通知と人の行の、文字の列の左端。アバターの右。これらの行は、投稿のアバターを置かないレイアウトでもアバターを出すので、レイアウトによらずアバターの列を取る。
    /// アバターと文字の列のあいだは、投稿のレイアウトの既定と同じ段の長さにする（docs/post-layout.md）。
    var textColumnLeading: CGFloat {
        rowMargins.leading + value(of: AppearanceCatalog.avatarSize) + layoutSpacing(.s2)
    }

    /// 投稿の行の区切り線の左端。本文の左端から引く。決まりはdocs/post-layout.mdの「区切り線と返信をつなぐ線」にある。
    /// 行を並べる前に決めるので、レイアウトの形から求める。
    var postSeparatorLeading: CGFloat {
        postSeparatorLeading(postLayout)
    }

    /// レイアウトをエンジンで並べ、本文の左端を求める。本文を置かなければ、アバターと投稿のコンテキストのほかの部品のうち、いちばん左のもの。
    /// 部品の大きさは、アバターだけ設定の一辺にし、ほかは渡した幅いっぱいにする。左端はすき間、余白、固定値で決まり、部品の中身によらないため。
    /// - Parameter layout: 投稿を組むときのレイアウト。スレッドで開いた投稿は、設定と違うことがある。
    func postSeparatorLeading(_ layout: PostLayout) -> CGFloat {
        let avatar = value(of: AppearanceCatalog.avatarSize)
        let width = Self.separatorLayoutWidth - rowMargins.leading - rowMargins.trailing
        let node = layout.stackNode { CGFloat(layoutSpacing($0)) }
        let result = StackLayout.layout(node, width: width) { part, width -> StackLayoutMeasure? in
            StackLayoutMeasure(size: part == .avatar ? CGSize(width: avatar, height: avatar) : CGSize(width: width, height: 1))
        }
        let frames: [PostLayoutPart: CGRect] = result?.frames ?? [:]
        let others = frames.filter { $0.key != .avatar && !PostLayoutPart.contextParts.contains($0.key) }.map(\.value.minX)
        let text: CGFloat = frames[.body]?.minX ?? others.min() ?? 0
        return rowMargins.leading + text
    }

    /// 区切り線の左端を求めるときに並べる行の幅。左端は、右や中央に寄せた部品のほかは行の幅によらないので、iPhoneの画面の幅にする。
    private static let separatorLayoutWidth: CGFloat = 402
}
