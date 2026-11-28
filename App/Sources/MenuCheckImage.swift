import UIKit

/// 複数選べるメニューの項目のチェック。UIActionのstate（SwiftUIのToggle）を使うと、どれもオフにしたときにメニューがチェックの列を詰め、文字が左へ動く。
/// そのためチェックを画像として描き、オフでも同じ大きさの透明な画像で列を残す。
/// stateを使わないため、読み上げではメニューの各項目が選択済みと読まれない。選んでいるものは、メニューを開くボタンなどで伝える。
enum MenuCheckImage {
    static func image(isOn: Bool) -> UIImage {
        let image = UIImage(systemName: "checkmark") ?? UIImage()
        return isOn ? image : image.withTintColor(.clear, renderingMode: .alwaysOriginal)
    }
}
