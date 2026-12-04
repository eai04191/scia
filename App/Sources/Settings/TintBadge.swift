import UIKit

/// ティントカラーで塗った背景と、その上に載せる前景（文字やアイコン）の色。ティントカラーの背景に要素を載せるものは、色を自分で決めずにここから取る。
/// 前景を白に固定すると、モノトーンのダークモードで白い背景に白い前景になり、背景を`.tintColor`のまま置くと、ガラスの中でほかのボタンより明るく描かれるため。
/// 背景に`.tintColor`を直接指定する書き方は、`make lint`の`raw_tint_background`で止める。
@MainActor
enum TintFill {
    /// 背景を配置する場所。
    enum Surface {
        /// 通常の画面上。ティントカラーで塗りつぶしたボタンと同じ規則（`UIColor.filledForeground(on:traits:)`）で、モノトーンでは本文色の背景に背景色を前景として載せる。
        case plain
        /// ガラスの中（投稿欄など）。ガラスの中の塗りつぶしのボタンと同じ規則（`TintFollowingButton.appliesGlassAccent(monochromeFill:)`）で、モノトーンでは淡い背景に本文色を載せる。
        case glass
    }

    /// `view`のティントカラーと外観モードから決めた色。ティントカラーや外観モードが変わったら取り直す。
    static func colors(for view: UIView, on surface: Surface) -> (fill: UIColor, foreground: UIColor) {
        let tint: UIColor = view.tintColor
        let monochrome = UIColor.isMonochromeTint(tint, traits: view.traitCollection)
        switch surface {
        case .plain:
            // モノトーンの背景には、白い前景用の色変換を適用しない。「コントラストを上げる」のダークモードでは背景がライトモードの黒に変わり、背景色の前景と同じ暗さになるため。
            return (monochrome ? tint : .whiteForegroundFill(tint), .filledForeground(on: tint, traits: view.traitCollection))
        case .glass:
            return (monochrome ? .tertiarySystemFill : .whiteForegroundFill(tint), monochrome ? .label : .white)
        }
    }
}

/// ティントカラーの背景に文字を載せたバッジ。投稿欄で、既定と異なる言語コードを出す。
final class TintBadgeLabel: UILabel {
    private let surface: TintFill.Surface

    init(surface: TintFill.Surface) {
        self.surface = surface
        super.init(frame: .zero)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (label: TintBadgeLabel, _) in label.applyColors() }
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyColors()
    }

    private func applyColors() {
        let colors = TintFill.colors(for: self, on: surface)
        backgroundColor = colors.fill
        textColor = colors.foreground
    }
}

/// ティントカラーの円形背景にアイコンを載せたバッジ。投稿欄で、既定と異なる引用許可設定を選んでいることを示す。
final class TintSymbolBadge: UIView {
    static let side: CGFloat = 16
    private let imageView: UIImageView
    private let surface: TintFill.Surface

    init(symbolName: String, surface: TintFill.Surface) {
        self.surface = surface
        imageView = UIImageView(image: UIImage(systemName: symbolName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold)))
        super.init(frame: .zero)
        imageView.contentMode = .center
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        layer.cornerRadius = Self.side / 2
        clipsToBounds = true
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side),
            heightAnchor.constraint(equalToConstant: Self.side),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (badge: TintSymbolBadge, _) in badge.applyColors() }
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyColors()
    }

    private func applyColors() {
        let colors = TintFill.colors(for: self, on: surface)
        backgroundColor = colors.fill
        // アイコンの色は、アイコンのビューにだけ指定する。バッジのティントカラーを変えると、背景色まで変わるため。
        imageView.tintColor = colors.foreground
    }
}
