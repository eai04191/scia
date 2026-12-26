import UIKit

/// 待ってから画面をプッシュする操作で、選択したときに見えていた画面。待つ間にタブを移ったり、戻ったり、別の画面を開いたりモーダルビューを出したりしたら、届いてもプッシュしない。
/// 見ていないタブに覚えのない画面がプッシュされたり、開く先をこちらで移して操作の途中で画面が飛んだりしないようにする。
/// 待ったあとに、見えていた画面のこととして失敗を知らせてよいかも、これで決める（`isStillInFront`）。
@MainActor
struct PushAnchor {
    private weak var navigation: UINavigationController?
    private weak var top: UIViewController?
    private weak var sheet: UIViewController?

    /// - Parameter sheet: 手前に残したまま、その後ろにプッシュするシート。後ろの画面を触れるままにしている間は、モーダルビューに数えない。
    init(_ source: UIViewController, behind sheet: UIViewController? = nil) {
        navigation = source.navigationController
        top = navigation?.topViewController
        self.sheet = sheet
    }

    /// 選択したときと同じ画面が、いちばん上に見えたままか。ほかのタブを選ぶと、そのタブのナビゲーションはウィンドウから外れる。
    /// 添付ファイルのビューアのように元の画面をウィンドウに残したまま重ねる画面は、`presentedViewController`で見る。祖先が出しているものも返る。
    /// 下げたアプリ内のSafariのシートも`presentedViewController`に返るが、後ろの画面を触れるので、モーダルビューに数えない。
    /// 閉じている途中の画面も数えない。閉じるのと同時に、その下にプッシュするため。下へスワイプして閉じている途中は、取り消せるので数える。
    var isStillShowing: Bool {
        guard isOnTop, let navigation else { return false }
        guard let presented = navigation.presentedViewController else { return true }
        if presented.isBeingDismissed, presented.transitionCoordinator?.initiallyInteractive != true { return true }
        if let browser = presented as? InAppBrowserSheet { return browser.leavesScreenBehindUsable }
        return presented === sheet && presented.leavesScreenBehindUndimmed && presented.frontmostPresented === presented
    }

    /// 選択したときと同じ画面が、手前に出たままか。`isStillShowing`と違い、メニューとアラートは数えない。どちらもその画面の操作の続きで、ほかの画面ではないため。
    var isStillInFront: Bool {
        guard isOnTop, let navigation, let view = top?.viewIfLoaded, let window = view.window else { return false }
        // バーの下まで入れると、ウィンドウの隅にあるメニューのビューもかかる。
        let content = window.convert(view.convert(view.safeAreaLayoutGuide.layoutFrame, to: window), to: nil)
        var front: UIViewController = navigation
        var presenter: UIViewController = navigation
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            if !(presented is UIAlertController), presented.overlaps(content) { front = presented }
            presenter = presented
        }
        return front === navigation || (navigation.presentedViewController as? InAppBrowserSheet)?.leavesScreenBehindUsable(under: front) == true
    }

    private var isOnTop: Bool {
        guard let navigation, let top else { return false }
        return navigation.topViewController === top && navigation.viewIfLoaded?.window != nil
    }
}
