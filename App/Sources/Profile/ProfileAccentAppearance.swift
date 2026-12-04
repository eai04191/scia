import SciaCore
import UIKit

/// プロフィールの補足情報カード・固定投稿カードおよび画面のティントカラーに適用する配色。
/// 配色の計算ロジックは`ProfileCardPalette`にあり、ここでは`UIColor`へ変換してビューに適用する。
@MainActor
struct ProfileAccentAppearance {
    /// カードの背景色。塗りつぶしボタンの背景にも使用する。
    let background: UIColor
    /// 本文、リンク、確認済みのチェックマーク、塗りつぶしたボタンの文字の色（白か黒）。
    let text: UIColor
    /// 白文字で描画するかどうか。falseの場合は黒文字になる。
    let usesLightText: Bool
    /// セカンダリテキストの色。
    let secondaryText: UIColor
    /// カード内の区切り線の色。
    let separator: UIColor
    /// 画面のティントカラー。
    let screenTint: UIColor
    /// カード外のリンクと「さらに表示」に下線を引くかどうか。
    let underlinesScreenLinks: Bool

    init(palette: ProfileCardPalette) {
        background = Self.uiColor(palette.background)
        usesLightText = palette.usesLightText
        text = palette.usesLightText ? .white : .black
        secondaryText = switch palette.secondaryText {
        case .toned(let color): Self.uiColor(color)
        case .translucent(let alpha): UIColor(white: palette.usesLightText ? 1 : 0, alpha: alpha)
        }
        separator = UIColor(white: palette.usesLightText ? 1 : 0, alpha: palette.separatorAlpha)
        screenTint = Self.uiColor(palette.screenTint)
        underlinesScreenLinks = palette.underlinesScreenLinks
    }

    /// カードに配色を適用する。内部の本文色（`label`）が白または黒になるよう、カードの外観モードをダークまたはライトに固定する。
    func apply(to card: UIView) {
        card.backgroundColor = background
        card.overrideUserInterfaceStyle = usesLightText ? .dark : .light
        // 背景色を敷くカードではリンクも本文と同じ白または黒にし、下線で識別できるようにする。
        card.tintColor = text
    }

    /// カスタム配色を解除し、システム標準の色に戻す。
    static func reset(_ card: UIView) {
        card.backgroundColor = .secondarySystemFill
        card.overrideUserInterfaceStyle = .unspecified
        card.tintColor = nil
    }

    /// カード内のラベルに含まれるセカンダリテキスト（`secondaryLabel`）を`color`に変更する。nilを渡すと`secondaryLabel`に戻す。
    /// 変更した箇所にはマーカー属性を付与し、外観モード切り替え時などに再適用できるようにする。
    static func recolorSecondaryText(in view: UIView, to color: UIColor?) {
        if let label = view as? UILabel, let text = Self.originalText(of: label), text.length > 0 {
            let mutable = NSMutableAttributedString(attributedString: text)
            var changed = false
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
                let isMarked = attributes[.profileAccentSecondary] != nil
                guard isMarked || (attributes[.foregroundColor] as? UIColor) == UIColor.secondaryLabel else { return }
                if let color {
                    mutable.addAttribute(.foregroundColor, value: color, range: range)
                    mutable.addAttribute(.profileAccentSecondary, value: true, range: range)
                } else {
                    mutable.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: range)
                    mutable.removeAttribute(.profileAccentSecondary, range: range)
                }
                changed = true
            }
            if changed { label.attributedText = mutable }
        }
        for subview in view.subviews {
            recolorSecondaryText(in: subview, to: color)
        }
    }

    /// ラベル内のリンクに下線を付与または解除し、確認済みチェックマークを`badge`の色で再描画する（nilなら緑に戻す）。
    /// 付与した下線にはマーカー属性を付け、解除時に元からあった下線を誤って消さないようにする。
    static func restyleLinks(in view: UIView, underline: Bool, badge: UIColor?) {
        if let label = view as? UILabel, let text = Self.originalText(of: label), text.length > 0 {
            let mutable = NSMutableAttributedString(attributedString: text)
            var changed = false
            let whole = NSRange(location: 0, length: text.length)
            text.enumerateAttribute(.linkDestination, in: whole) { destination, range, _ in
                guard destination != nil else { return }
                let isMarked = text.attribute(.profileAccentUnderline, at: range.location, effectiveRange: nil) != nil
                if underline, !isMarked {
                    mutable.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .profileAccentUnderline: true], range: range)
                    changed = true
                } else if !underline, isMarked {
                    mutable.removeAttribute(.underlineStyle, range: range)
                    mutable.removeAttribute(.profileAccentUnderline, range: range)
                    changed = true
                }
            }
            text.enumerateAttribute(.profileVerifiedBadge, in: whole) { marked, range, _ in
                guard marked != nil, let attachment = text.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment,
                      let image = attachment.image
                else { return }
                mutable.addAttribute(.attachment, value: NSTextAttachment(image: image.withTintColor(badge ?? .systemGreen, renderingMode: .alwaysOriginal)), range: range)
                changed = true
            }
            if changed { label.attributedText = mutable }
        }
        for subview in view.subviews {
            restyleLinks(in: subview, underline: underline, badge: badge)
        }
    }

    /// ラベルに設定された元の`NSAttributedString`。絵文字画像を差し替えて描画するラベルでは、差し替え前の文字列を返す。
    private static func originalText(of label: UILabel) -> NSAttributedString? {
        (label as? EmojiLabel)?.originalAttributedText ?? label.attributedText
    }

    static func uiColor(_ color: ProfileAccentColor) -> UIColor {
        let p3 = color.displayP3
        return UIColor(displayP3Red: p3.red, green: p3.green, blue: p3.blue, alpha: 1)
    }
}

extension ProfileCardPalette.Options {
    /// チューニング値をもとに生成する。確保するコントラスト比はWCAGとAPCAの基準値で固定しており、チューニング対象にはしない。
    @MainActor
    init(tuning: TuningStore) {
        self.init()
        tintsSecondaryText = tuning.value(of: TuningCatalog.profileAccentTintsText)
        darkLightness = tuning.value(of: TuningCatalog.profileAccentDarkLightness)
        darkNeutralMaxLightness = tuning.value(of: TuningCatalog.profileAccentDarkNeutralMaxLightness)
    }
}

extension NSAttributedString.Key {
    /// カードの配色で色変更したセカンダリテキストのマーカー属性。
    static let profileAccentSecondary = NSAttributedString.Key("scia.profileAccentSecondary")
    /// カード配色のために付与したリンク下線のマーカー属性。
    static let profileAccentUnderline = NSAttributedString.Key("scia.profileAccentUnderline")
    /// 補足情報の確認済みチェックマークを示すマーカー属性。カード配色に合わせて再描画する際に検索する。
    static let profileVerifiedBadge = NSAttributedString.Key("scia.profileVerifiedBadge")
}

extension ProfileAccentColor {
    /// UIImageからアクセントカラーを抽出する。アニメーション画像の場合は最初のフレームを使用する。
    init?(uiImage: UIImage) {
        guard let cgImage = uiImage.images?.first?.cgImage ?? uiImage.cgImage else { return nil }
        self.init(image: cgImage)
    }
}
