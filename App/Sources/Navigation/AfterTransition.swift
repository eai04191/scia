import UIKit

extension UIViewController {
    /// 画面遷移の最中なら終わってから、そうでなければすぐに`work`を行う。
    ///
    /// 遷移の途中に行を足したりヘッダーを再描画したりすると、メインスレッドが100msほど止まる。
    /// 止まっている間も、遷移に並行するアニメーション（チップの列）は時間どおりに進むため、遷移とずれて跳んで見える。
    func afterTransition(_ work: @escaping @MainActor () -> Void) {
        guard let transitionCoordinator else {
            work()
            return
        }
        // 戻り値は並行アニメーションを登録できたかどうかで、completionは登録できなくても呼ばれるため、戻り値で分岐しない。
        transitionCoordinator.animate(alongsideTransition: nil) { _ in work() }
    }
}
