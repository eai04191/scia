import Foundation

public struct FavouriteIcon: Equatable, Sendable {
    public let outline: String
    public let fill: String

    public static let star = Self(outline: "star", fill: "star.fill")
    public static let heart = Self(outline: "heart", fill: "heart.fill")

    public static func named(_ outline: String) -> Self? {
        if outline == star.outline { return star }
        if outline == heart.outline { return heart }
        guard let fill = fills[outline] else { return nil }
        return Self(outline: outline, fill: fill)
    }

    private static let fills: [String: String] = {
        #if os(iOS)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let symbols = SymbolCatalog.symbols.filter { $0.isAvailable(on: version) }
        #else
        let symbols = SymbolCatalog.symbols
        #endif
        return Dictionary(uniqueKeysWithValues: SymbolPalette.pairedOutlines(in: symbols).compactMap { symbol in
            symbol.fillName.map { (symbol.name, $0) }
        })
    }()

    public static let otherTitle = String(localized: "その他…", bundle: .module)

    public var title: String {
        switch self {
        case .star: String(localized: "星", bundle: .module)
        case .heart: String(localized: "ハート", bundle: .module)
        default: outline
        }
    }
}
