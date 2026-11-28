import SciaCore
import UIKit

extension PostRenderSettings.Values {
    /// 投稿の行と人の行の上下左右の余白。
    static func margins(_ row: PostPartAppearance.Row) -> NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(top: row.paddingTop, leading: row.paddingLeading, bottom: row.paddingBottom, trailing: row.paddingTrailing)
    }

    /// 通知の行の上下左右の余白。投稿の行とは別の値で決める（docs/appearance.mdの「通知の見た目」）。
    static func margins(_ row: NotificationPartAppearance.Row) -> NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(top: row.paddingTop, leading: row.paddingLeading, bottom: row.paddingBottom, trailing: row.paddingTrailing)
    }

    /// 通知の行の、文字の列の左端。アバターの右。通知の行は、投稿のアバターを置かないレイアウトでもアバターを出すので、レイアウトによらずアバターの列を取る。
    /// アバターと文字の列のあいだは、投稿のレイアウトの既定と同じ段の長さにする（docs/post-layout.md）。
    var notificationTextColumnLeading: CGFloat {
        Self.margins(notification.row).leading + notification.row.avatarSize + CGFloat(spacing[.s2] ?? SpacingScale.Level.s2.value())
    }

    /// 人の行の、文字の列の左端。アバターの右。通知の行と同じく、レイアウトによらずアバターの列を取る。
    var textColumnLeading: CGFloat {
        Self.margins(account.margins).leading + account.avatarSize + CGFloat(spacing[.s2] ?? SpacingScale.Level.s2.value())
    }

    /// 投稿の行の区切り線の左端。本文の左端から引く。決まりはdocs/post-layout.mdの「区切り線と返信をつなぐ線」にある。
    /// 行を並べる前に決めるので、レイアウトの形から求める。
    var postSeparatorLeading: CGFloat {
        postSeparatorLeading(layout)
    }

    /// レイアウトをエンジンで並べ、本文の左端を求める。本文を置かなければ、アバターと投稿のコンテキストのほかの部品のうち、いちばん左のもの。
    /// 部品の大きさは、アバターだけ設定の一辺にし、ほかは渡した幅いっぱいにする。左端はすき間、余白、固定値で決まり、部品の中身によらないため。
    /// - Parameter layout: 投稿を組むときのレイアウト。スレッドで開いた投稿は、設定と違うことがある。
    func postSeparatorLeading(_ layout: PostLayout) -> CGFloat {
        let avatar = post.avatar.size
        let width = Self.separatorLayoutWidth - rowMargins.leading - rowMargins.trailing
        let spacing = spacing
        let node = layout.stackNode { CGFloat(spacing[$0] ?? $0.value()) }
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
