import SwiftUI
import UIKit

/// 単独のシートの入れ物。開いている間は、アプリ内通知のチップの列をシートの上へ出し、ナビゲーションバーのすぐ下に置く。
/// シートの中で起きた失敗（リアクション、再読み込み）や、リンクのメニューのコピーのチップが、シートに覆われて見えなくならないようにするため。
final class NoticeSheetNavigationController: UINavigationController, NoticeScreen {
    /// 列を出したときのもの。閉じ終えたときには、もうウィンドウから取れない。
    private weak var overlay: NoticeOverlay?

    func noticePlacement(below: CGFloat) -> NoticePlacement {
        guard let view = viewIfLoaded, view.window != nil else { return NoticePlacement(top: below) }
        return NoticePlacement(top: view.convert(CGPoint(x: 0, y: navigationBar.frame.maxY + 8), to: nil).y)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        overlay = noticeOverlay
        overlay?.raiseAboveSheet()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isBeingDismissed else { return }
        overlay?.stayAbove(closing: self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed else { return }
        overlay?.returnBelowClosedSheet()
    }
}

extension View {
    /// アカウントの画面の中の1画面に付ける。出ている間は、単独のシート（`NoticeSheetNavigationController`）と同じく、チップの列をアカウントの画面のシートの上へ出し、ナビゲーションバーのすぐ下に置く。
    func showsNoticesAboveSheet() -> some View {
        background(NoticeRaiser())
    }
}

private struct NoticeRaiser: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> NoticeRaisingViewController {
        NoticeRaisingViewController()
    }

    func updateUIViewController(_ viewController: NoticeRaisingViewController, context: Context) {}
}

/// 1画面の後ろに敷いて、その画面が出ているかと、ナビゲーションバーの下端を知るための、中身のない画面。
private final class NoticeRaisingViewController: UIViewController, EmbeddedNoticeScreen {
    /// 列を出したときのもの。離れ終えたときには、もうウィンドウから取れない。
    private weak var overlay: NoticeOverlay?

    func noticePlacement(below: CGFloat) -> NoticePlacement {
        guard let view = viewIfLoaded, view.window != nil else { return NoticePlacement(top: below) }
        return NoticePlacement(top: view.convert(CGPoint(x: 0, y: view.safeAreaInsets.top + 8), to: nil).y)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        overlay = noticeOverlay
        overlay?.raiseAboveSheet()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard let closingSheet else {
            overlay?.fadeOutLeavingEmbeddedScreen(along: transitionCoordinator)
            return
        }
        // 設定の画面の中で開いているときは、設定の画面が、閉じ始めたところで列を下へ戻す。
        guard !(closingSheet is any NoticeScreen) else { return }
        overlay?.stayAbove(closing: closingSheet)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if closingSheet == nil {
            overlay?.returnBelowSheet()
        } else {
            overlay?.returnBelowClosedSheet()
        }
    }

    /// この画面ごと閉じているシート。シートの中で前の画面へ戻るだけならnil。
    private var closingSheet: UIViewController? {
        sequence(first: self as UIViewController, next: \.parent).first(where: \.isBeingDismissed)
    }
}
