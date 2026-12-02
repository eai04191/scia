import UIKit

/// 投稿欄から出すシートが閉じたことを、閉じ方によらず1回だけ`onClose`で伝える。
/// シートは`dismiss`の上書きで`completion(for:_:)`を、`presentationControllerDidDismiss`で`reportClosed()`を呼ぶ。
@MainActor
final class SheetCloseReporter {
    private var onClose: (() -> Void)?

    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
    }

    /// シートの`dismiss`に渡すcompletion。シートの上にモーダルビュー（時刻のポップオーバー、メニューなど）があれば、閉じるのはそちらでシートは残るので、伝えない。
    /// 閉じ終わるまで自分を持つ。シートを弱く持つと、閉じたあとに出していた画面が手放していて、伝えられないことがある。
    func completion(for sheet: UIViewController, _ completion: (() -> Void)?) -> (() -> Void)? {
        guard sheet.presentedViewController == nil else { return completion }
        return {
            completion?()
            self.reportClosed()
        }
    }

    func reportClosed() {
        guard let onClose else { return }
        self.onClose = nil
        onClose()
    }
}
