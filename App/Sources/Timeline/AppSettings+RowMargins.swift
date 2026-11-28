import SciaCore
import UIKit

extension PostRenderSettings.Values {
    /// 投稿の行と人の行の上下左右の余白。
    static func margins(_ row: PostPartAppearance.Row) -> NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(top: row.paddingTop, leading: row.paddingLeading, bottom: row.paddingBottom, trailing: row.paddingTrailing)
    }

    /// 通知の行の上下左右の余白。投稿の行とは別の値で決める（docs/appearance.mdの「「外観」の「通知」」）。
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

    /// - Parameter layout: 投稿を組むときのレイアウト。スレッドで開いた投稿は、設定と違うことがある。
    func postSeparatorLeading(_ layout: PostLayout) -> CGFloat {
        let spacing = spacing
        let text = layout.textColumnLeading(avatarSide: post.avatar.size, width: Self.separatorLayoutWidth - rowMargins.leading - rowMargins.trailing) {
            CGFloat(spacing[$0] ?? $0.value())
        }
        return rowMargins.leading + text
    }

    /// 区切り線の左端を求めるときに並べる行の幅。左端は、右や中央に寄せた部品のほかは行の幅によらないので、iPhoneの画面の幅にする。
    private static let separatorLayoutWidth: CGFloat = 402
}
