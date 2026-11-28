import CoreText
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

    /// 太さの名前。アプリが文言を表示している言語での、書体の太さの名前（「セミボールド」など）。
    public var title: String {
        Self.titles[rawValue]
    }

    /// CoreTextの太さの値。UIKitの`UIFont.Weight`と同じ値。
    var fontWeight: CGFloat {
        switch self {
        case .ultraLight: -0.8
        case .thin: -0.6
        case .light: -0.4
        case .regular: 0
        case .medium: 0.23
        case .semibold: 0.3
        case .bold: 0.4
        case .heavy: 0.56
        case .black: 0.62
        }
    }

    private static let titles: [String] = allCases.map { $0.localizedName(language: Bundle.main.preferredLocalizations.first) }

    /// システムフォントをこの太さにしたときの書体の英語の名前を、CoreTextの訳の表で`language`に訳した名前。
    /// 端末の言語で決まる`CTFontCopyLocalizedName`は、アプリの言語を指定できないので使わない。
    /// 訳の表（CoreText.frameworkの`StyleNames`の表で、キーは英語の名前の小文字）は、公開されていないCoreTextの内部の作りで、OSの更新で置き場所や形が変わりうる。
    /// 引けなければ書体の英語の名前を出す。iOSでは`Bundle(identifier: "com.apple.CoreText")`がnilになるので、置き場所のパスでも開く。
    public func localizedName(language: String?) -> String {
        // システムフォントか書体の名前が取れなければ、9段を見分けられるよう、UIKitの太さの英語の名前を出す。
        guard let base = CTFontCreateUIFontForLanguage(.system, 17, nil) else { return fallbackName }
        let traits = [kCTFontWeightTrait: fontWeight] as CFDictionary
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), [kCTFontTraitsAttribute: traits] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, 17, nil)
        guard let english = CTFontCopyName(font, kCTFontStyleNameKey) as String?, !english.isEmpty else { return fallbackName }
        let key = english.lowercased()
        guard let language, let table = Self.coreTextBundle else { return english }
        let localized = table.localizedString(forKey: key, value: nil, table: "StyleNames", localizations: [Locale.Language(identifier: language)])
        return localized == key || localized.isEmpty ? english : localized
    }

    /// 書体の名前が取れないときの名前。UIKitの太さの英語の名前。
    private var fallbackName: String {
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

    private static let coreTextBundle: Bundle? = Bundle(identifier: "com.apple.CoreText") ?? Bundle(path: "/System/Library/Frameworks/CoreText.framework")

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
