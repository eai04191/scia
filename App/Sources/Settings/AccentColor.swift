import SciaCore
import SwiftUI
import UIKit

extension AccentColorChoice {
    var uiColor: UIColor {
        switch self {
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .mint: .systemMint
        case .teal: .systemTeal
        case .cyan: .systemCyan
        case .brown: .systemBrown
        case .gray: .systemGray
        case .monochrome: .label
        }
    }

    /// 選んでいるタブが、ほかのタブと見分けにくくなるか。選んでいるときの画像を渡せるのはiOS 26.1からなので、
    /// 26.0では`drawsTabsInTextColors`の色で、選んでいるタブがほかのタブと同じ色かより薄い色になる。
    var obscuresSelectedTab: Bool {
        if #available(iOS 26.1, *) { return false }
        return drawsTabsInTextColors
    }
}

extension UIColor {
    /// モノトーンのティントカラー（本文の文字の色）か。ウィンドウの設定ではなく、ボタンに付いているティントカラーで決める。プロフィール画面は、ティントカラーをその人の色で上書きするため。
    static func isMonochromeTint(_ tint: UIColor, traits: UITraitCollection) -> Bool {
        tint.resolvedColor(with: traits) == UIColor.label.resolvedColor(with: traits)
    }

    /// ティントカラーで塗りつぶしたボタン（`filled`）の文字の色。ふだんは白。モノトーンでは背景が本文の文字色になり、ダークモードでは白い背景に白い文字になるため、背景の反対の`systemBackground`にする。
    static func filledForeground(on tint: UIColor, traits: UITraitCollection) -> UIColor {
        isMonochromeTint(tint, traits: traits) ? .systemBackground : .white
    }

    /// 白い文字を載せる背景に塗るティントカラー。「コントラストを上げる」では、設定アプリのアイコンの四角と同じく背景を濃い色にして、白い文字との差を広げる。ダークモードの高コントラスト版のシステムカラーは暗い背景との差を広げるために明るくなり、白い文字が見えにくくなるので、ライトモードの高コントラスト版の濃い色を使う。
    static func whiteForegroundFill(_ tint: UIColor) -> UIColor {
        UIColor { traits in
            guard traits.accessibilityContrast == .high else { return tint.resolvedColor(with: traits) }
            return tint.resolvedColor(with: traits.modifyingTraits { $0.userInterfaceStyle = .light })
        }
    }
}

/// ティントカラーが変わったら、設定（`configurationUpdateHandler`）を決め直すボタン。UIButtonはティントカラーが変わっても決め直さないので、
/// ティントカラーから色を決めるボタンは、ウィンドウに載る前の既定のティントカラーや、プロフィール画面がその人の色に替える前のティントカラーで決めた色が残る。
class TintFollowingButton: UIButton {
    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsUpdateConfiguration()
    }

    /// ティントカラーで塗りつぶすボタンの文字の色を、ティントカラーに合わせて決め直し続ける。`filledForeground(on:traits:)`の決まりで塗る。
    func followsFilledForeground() {
        configurationUpdateHandler = { button in
            let monochrome = UIColor.isMonochromeTint(button.tintColor, traits: button.traitCollection)
            button.configuration?.baseBackgroundColor = monochrome ? nil : .whiteForegroundFill(button.tintColor)
            button.configuration?.baseForegroundColor = .filledForeground(on: button.tintColor, traits: button.traitCollection)
        }
    }

    /// ティントカラーのガラスのボタン（`prominentGlass`）と、ガラスの中に置いた塗りつぶしのボタンを、モノトーンのときは`monochromeFill`の背景と本文の文字色にする。
    /// ガラスの上やガラスの中の文字は、文字の色を黒にしても明るく描かれ、ダークモードの白い背景の上で読めないため。ライトとダークでスタイルを揃えるよう、ライトでも同じにする。
    /// - Parameter monochromeFill: `prominentGlass`なら`.clear`で色を付けないガラスに、塗りつぶしなら淡い背景にする。
    func appliesGlassAccent(monochromeFill: UIColor = .clear) {
        let monochrome = UIColor.isMonochromeTint(tintColor, traits: traitCollection)
        configuration?.baseBackgroundColor = monochrome ? monochromeFill : .whiteForegroundFill(tintColor)
        configuration?.baseForegroundColor = monochrome ? .label : .white
    }

    /// `appliesGlassAccent(monochromeFill:)`を、ティントカラーに合わせて当て直し続ける。
    func followsGlassAccent(monochromeFill: UIColor = .clear) {
        configurationUpdateHandler = { button in
            (button as? TintFollowingButton)?.appliesGlassAccent(monochromeFill: monochromeFill)
        }
    }
}

/// 表示の分類から入る、アクセントカラーを選ぶ行。
struct AccentColorPicker: View {
    @Binding var selection: AccentColorChoice
    /// 読んでいるプリセットが変えたか。
    var isModified = false
    /// 新しいバージョンが足した色が選ばれているか。選ばれていれば、「このバージョンでは使えない値」を選ばれた状態で出す（docs/settings-storage.md）。
    var isUnavailable = false

    var body: some View {
        Picker(selection: Binding<AccentColorChoice?> {
            isUnavailable ? nil : selection
        } set: { choice in
            if let choice { selection = choice }
        }) {
            if isUnavailable {
                Label {
                    Text(SettingsTexts.unavailableValue)
                } icon: {
                    Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                }
                .tag(AccentColorChoice?.none)
            }
            ForEach(AccentColorChoice.allCases, id: \.self) { choice in
                Label {
                    Text(choice.title)
                } icon: {
                    Image(systemName: "circle.fill")
                        .foregroundStyle(Color(uiColor: choice.uiColor))
                }
                .tag(AccentColorChoice?.some(choice))
            }
        } label: {
            ModifiedLabel(title: SettingsItem.accentColor.title, isModified: isModified)
        }
        .pickerStyle(.navigationLink)
    }
}

extension View {
    /// SwiftUIの`glassProminent`のボタンに、`TintFollowingButton.followsGlassAccent(monochromeFill:)`と同じ決まりを当てる。モノトーンでは色を付けないガラスにする。
    @ViewBuilder
    func accentProminentGlassButtonStyle(_ accent: AccentColorChoice) -> some View {
        if accent == .monochrome {
            buttonStyle(.glass)
        } else {
            buttonStyle(.glassProminent)
        }
    }
}
