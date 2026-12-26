import Testing
import UIKit
@testable import Scia

/// ティントカラーの背景色と、その上に載せる前景色。決まりは`TintFill`の説明（App/Sources/Settings/TintBadge.swift）にある。
@MainActor
@Suite(.failureState)
struct TintFillTests {
    /// `style`（外観モード）と`contrast`を指定したウィンドウ上のビューで解決した色と、そのtrait。traitの上書きはウィンドウ上のビューにのみ効く。
    private func colors(tint: UIColor, style: UIUserInterfaceStyle, contrast: UIAccessibilityContrast, on surface: TintFill.Surface) throws -> (fill: UIColor, foreground: UIColor, traits: UITraitCollection) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.traitOverrides.userInterfaceStyle = style
        window.traitOverrides.accessibilityContrast = contrast
        let view = UIView()
        view.tintColor = tint
        window.addSubview(view)
        window.isHidden = false
        defer { window.isHidden = true }
        let traits = view.traitCollection
        #expect(traits.userInterfaceStyle == style)
        #expect(traits.accessibilityContrast == contrast)
        let colors = TintFill.colors(for: view, on: surface)
        return (colors.fill.resolvedColor(with: traits), colors.foreground.resolvedColor(with: traits), traits)
    }

    /// モノトーンでは、ライトモード・ダークモード・「コントラストを上げる」のいずれでも、背景色と前景色が同じ色にならない。
    @Test(arguments: [UIUserInterfaceStyle.light, .dark], [UIAccessibilityContrast.normal, .high])
    func monochromeForegroundDiffersFromFill(style: UIUserInterfaceStyle, contrast: UIAccessibilityContrast) throws {
        let glass = try colors(tint: .label, style: style, contrast: contrast, on: .glass)
        #expect(glass.fill != glass.foreground)

        // 通常の画面上では、ラベル色の背景に、システム背景色の前景を載せる。
        let plain = try colors(tint: .label, style: style, contrast: contrast, on: .plain)
        #expect(plain.fill == UIColor.label.resolvedColor(with: plain.traits))
        #expect(plain.foreground == UIColor.systemBackground.resolvedColor(with: plain.traits))
        #expect(plain.fill != plain.foreground)
    }

    /// 有彩色のティントカラーでは、背景に白い前景を載せる。
    @Test(arguments: [TintFill.Surface.plain, .glass])
    func coloredTintUsesWhiteForeground(surface: TintFill.Surface) throws {
        let colors = try colors(tint: .systemBlue, style: .dark, contrast: .normal, on: surface)

        #expect(colors.foreground == UIColor.white.resolvedColor(with: UITraitCollection()))
        #expect(colors.fill != colors.foreground)
    }
}
