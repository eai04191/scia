import Foundation

/// 「タップ」を含む文言の、テストを走らせている端末で出る形。String Catalog（Localizable.xcstrings）は、Macで動くときに「タップ」を「クリック」と出し分けるので、macOSで走るSciaCoreのテストでは「クリック」と比べる。
public func deviceWording(_ text: String) -> String {
    #if os(macOS)
    text.replacingOccurrences(of: "タップ", with: "クリック")
    #else
    text
    #endif
}
