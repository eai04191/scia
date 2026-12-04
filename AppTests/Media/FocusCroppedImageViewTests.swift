import SciaCore
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct FocusCroppedImageViewTests {
    /// タッチイベントを背後に透過する。ビューアのアニメーション用コピーは開く途中もページより手前にあるため、タッチを受けると左右スワイプがページに届かない。
    @Test func passesTouchesThrough() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let view = FocusCroppedImageView(frame: container.bounds)
        view.image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10)).image { _ in }
        container.addSubview(view)

        #expect(container.hitTest(CGPoint(x: 50, y: 50), with: nil) === container)
    }

    /// フォーカス位置に合わせて内部の画像をオフセットし、枠外をクリップする。
    @Test func shiftsImageToFocus() throws {
        let view = FocusCroppedImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.image = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { _ in }
        view.focus = MediaFocus(x: -0.25, y: 0)
        view.layoutIfNeeded()

        let imageView = try #require(view.subviews.first { $0 is UIImageView })
        #expect(view.clipsToBounds)
        #expect(imageView.frame == CGRect(x: -25, y: 0, width: 200, height: 100))
    }

    /// クロスフェードで入れ替えると、前の画像のコピーを内部画像全体に重ねて残す。アニメーションなしで即座に切り替えるときは、フェード途中のコピーも取り除く。
    @Test func crossfadeKeepsPreviousImageOverNewOne() throws {
        let view = FocusCroppedImageView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let placeholder = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 10)).image { _ in }
        let original = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100)).image { _ in }
        view.image = placeholder
        view.layoutIfNeeded()
        let imageView = try #require(view.subviews.first { $0 is UIImageView } as? UIImageView)
        #expect(imageView.subviews.isEmpty)

        view.setImage(original, crossfadeDuration: 0.15)
        view.layoutIfNeeded()

        #expect(view.lastCrossfadeDuration == 0.15)
        let copy = try #require(imageView.subviews.first as? UIImageView)
        #expect(copy.image === placeholder)
        #expect(copy.frame == imageView.bounds)

        // クロスフェード途中にアニメーションなしで差し替えたら、前の画像のコピーを残さない。残すと、別の画像の手前に前の画像が重なって見える。
        view.image = placeholder
        #expect(view.lastCrossfadeDuration == 0)
        #expect(imageView.subviews.isEmpty)
    }
}
