import SciaCore
import SwiftUI

/// アカウントのアバター。タイムラインと同じ読み込みと形にする。
struct AvatarImage: UIViewRepresentable {
    let url: URL?
    /// 「全体」に従って読んだ形と縁取り。アニメーションは使わず、静止画で描く。
    let appearance: AvatarAppearance

    func makeUIView(context: Context) -> AvatarView {
        AvatarView(store: AppDependencies.avatarImages)
    }

    func updateUIView(_ view: AvatarView, context: Context) {
        view.apply(AvatarView.Content(url: url, appearance: appearance, animates: false))
    }

    /// 中身は`UIImageView`で、画像が入るたびに大きさの希望が変わる。そのまま使うとSwiftUIが並べ直し続けて止まったため、決まった大きさにする。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: AvatarView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 30, height: proposal.height ?? 30)
    }
}
