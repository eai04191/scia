import UIKit

extension UIViewController {
    /// この画面から重ねて出している画面のうち、いちばん手前のもの。閉じる途中の画面は数えない。
    /// 画面を出す先には使わない。閉じる途中の画面があると、その下の画面にも出せないため、`presentOnFrontmost`か`withFrontmostPresented`で出す。
    var frontmostPresented: UIViewController {
        var presenter = self
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        return presenter
    }

    /// この画面のビューが、`area`（画面の座標）にかかるか。
    /// メニューもモーダルビューとして出る（iOSの`_UIContextMenuActionsOnlyViewController`）が、その画面のビューはメニューの中身を持たない小さなビューで、ウィンドウの隅のほかにはかからない。
    func overlaps(_ area: CGRect) -> Bool {
        guard let view = viewIfLoaded, let window = view.window else { return true }
        return window.convert(view.convert(view.bounds, to: window), to: nil).intersects(area)
    }

    /// モーダルビューのどれかを閉じている途中なら、閉じ終えてから`body`を呼ぶ。途中でなければ、すぐ呼ぶ。
    /// 閉じている途中は、閉じていく画面にもその下の画面にも重ねられず、UIKitが出さずに捨てる。その下の画面を閉じ始めても、閉じられずに残る。
    /// 待つ間にこの画面がなくなったら、呼ばない。
    func afterOngoingDismissal(_ body: @escaping @MainActor () -> Void) {
        var screen = presentedViewController
        while let current = screen, !current.isBeingDismissed {
            screen = current.presentedViewController
        }
        guard let dismissing = screen, let coordinator = dismissing.transitionCoordinator else {
            body()
            return
        }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.afterOngoingDismissal(body) }
    }

    /// いちばん手前の画面を`body`に渡す。モーダルビューのどれかを閉じている途中なら、閉じ終えてから、そのとき手前にある画面を渡す。
    /// 手前の画面に何かを出すときは、ここか`presentOnFrontmost`を通す。
    func withFrontmostPresented(_ body: @escaping @MainActor (UIViewController) -> Void) {
        afterOngoingDismissal { [weak self] in
            guard let self else { return }
            body(frontmostPresented)
        }
    }

    /// いちばん手前の画面に`viewController`を出す。モーダルビューのどれかを閉じている途中なら、閉じ終えてから、そのとき手前にある画面に出す。
    /// - Parameter presented: 出すものが、開く先を持つ画面か、画面でないものか（`Presented`）。
    func presentOnFrontmost(_ viewController: UIViewController, as presented: Presented, animated: Bool = true, completion: (() -> Void)? = nil) {
        withFrontmostPresented { $0.present(viewController, as: presented, animated: animated, completion: completion) }
    }
}
