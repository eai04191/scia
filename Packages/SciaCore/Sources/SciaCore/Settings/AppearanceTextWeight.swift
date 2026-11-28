import Foundation

/// 文字の太さ。UIKitの9段の並び。決まりはdocs/appearance.mdの「文字の太さ」にある。`rawValue`は設定に保存する。
public enum TextWeight: Int, CaseIterable, Sendable {
    case ultraLight
    case thin
    case light
    case regular
    case medium
    case semibold
    case bold
    case heavy
    case black

    public var title: String {
        switch self {
        case .ultraLight: "UltraLight"
        case .thin: "Thin"
        case .light: "Light"
        case .regular: "Regular"
        case .medium: "Medium"
        case .semibold: "Semibold"
        case .bold: "Bold"
        case .heavy: "Heavy"
        case .black: "Black"
        }
    }

    /// 本文の太字の部分（`<strong>`など）の太さ。9段の並びで2つ後ろにし、Blackで止める。
    public var emphasized: TextWeight {
        TextWeight(rawValue: min(rawValue + 2, Self.black.rawValue)) ?? .black
    }

    /// 設定の値の太さ。範囲の外なら、近い端の太さにする。
    public init(value: Double) {
        let index = Int(value.rounded())
        self = TextWeight(rawValue: min(max(index, 0), Self.black.rawValue)) ?? .regular
    }
}
