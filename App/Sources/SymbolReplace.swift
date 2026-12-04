import Symbols
import UIKit

extension UIButton {
    /// UIパーツの状態を表すアイコンを、状態に合わせてその場で切り替える（選択したときの操作を表すアイコンには使わない。docs/vision.mdの「画面の中のものの振る舞い」）。前後のアイコンが共通の形を持てば（スラッシュや塗りの有無など）その形を残して変形し、
    /// 持たなければ前のアイコンを縮小して新しいアイコンにトランジションする。アニメーションなしで差し替えると、同じボタンが別のものに変わったように見えるため。
    ///
    /// 押されている状態のときに切り替えると、押されている状態から戻るときの再描画で、前のアイコンが縮小せずに1フレームで消え、空白のフレームができる（録画で確かめた）。
    /// そこで押されている状態から戻ってから切り替える。戻るのは指を離したときに限らない。メニューを出すボタンは、メニューを開いている間押されている状態のままで、
    /// 閉じても指を離したイベントは届かない（メニューから絞り込みを選んで確かめた）。そのため、状態が変わるたびに呼ばれる`configurationUpdateHandler`で戻るのを待つ。
    /// 待つ間に切り替え先が変わったら、最後のものだけを適用する。押されている状態でないときに切り替えたら、待っていたものは破棄する。
    /// ほかの用途で`configurationUpdateHandler`を持つボタンには使えない。
    func replaceSymbol(with image: UIImage?) {
        guard isHighlighted else {
            if configurationUpdateHandler != nil { configurationUpdateHandler = nil }
            applySymbol(image)
            return
        }
        configurationUpdateHandler = { button in
            guard !button.isHighlighted else { return }
            button.configurationUpdateHandler = nil
            button.applySymbol(image)
        }
    }

    private func applySymbol(_ image: UIImage?) {
        var configuration = configuration
        configuration?.symbolContentTransition = UISymbolContentTransition(.replace.magic(fallback: .replace))
        configuration?.image = image
        self.configuration = configuration
    }
}
