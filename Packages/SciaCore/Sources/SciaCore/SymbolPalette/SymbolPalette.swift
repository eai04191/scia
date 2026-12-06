public import Foundation

/// アイコンのピッカーに並べるアイコン1つ（docs/symbol-picker.md）。データは`Tools/run build-symbol-data`でmacOSのCoreGlyphs.bundleから作る。
public struct PaletteSymbol: Hashable, Sendable, Decodable {
    /// アイコンの名前。`UIImage(systemName:)`に渡す。
    public let name: String
    public let fillName: String?
    /// 使えるようになったiOSバージョン。
    public let iOSVersion: Version
    /// 属する分類の、`SymbolCatalog.categories`の中の番号。
    public let categories: [Int]
    /// 英語の検索の語。
    public let searchTerms: [String]

    public init(name: String, fillName: String? = nil, iOSVersion: Version = Version(major: 13, minor: 0), categories: [Int] = [], searchTerms: [String] = []) {
        self.name = name
        self.fillName = fillName
        self.iOSVersion = iOSVersion
        self.categories = categories
        self.searchTerms = searchTerms
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(String.self, forKey: .iOSVersion).split(separator: ".").compactMap { Int($0) }
        try self.init(
            name: container.decode(String.self, forKey: .name),
            fillName: container.decodeIfPresent(String.self, forKey: .fillName),
            iOSVersion: Version(major: version.first ?? 0, minor: version.dropFirst().first ?? 0),
            categories: container.decodeIfPresent([Int].self, forKey: .categories) ?? [],
            searchTerms: container.decodeIfPresent([String].self, forKey: .searchTerms) ?? []
        )
    }

    /// `version`のiOSで使えるか。
    public func isAvailable(on version: OperatingSystemVersion) -> Bool {
        Version(major: version.majorVersion, minor: version.minorVersion) >= iOSVersion
    }

    /// OSバージョンのメジャー番号とマイナー番号。
    public struct Version: Hashable, Comparable, Sendable {
        public let major: Int
        public let minor: Int

        public init(major: Int, minor: Int) {
            self.major = major
            self.minor = minor
        }

        public static func < (lhs: Self, rhs: Self) -> Bool {
            (lhs.major, lhs.minor) < (rhs.major, rhs.minor)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case name = "n"
        case fillName = "f"
        case iOSVersion = "i"
        case categories = "c"
        case searchTerms = "k"
    }
}

/// アイコンの分類。
public struct SymbolCategory: Hashable, Sendable, Decodable {
    public let key: String
    public let title: String
    /// グループのボタンに出すアイコンの名前。
    public let icon: String

    public init(key: String, title: String, icon: String) {
        self.key = key
        self.title = title
        self.icon = icon
    }

    /// データには`CoreGlyphs.bundle`の分類のキーだけがあり、見出しはここで引く。見出しのない分類があれば、データを読めない。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let key = try container.decode(String.self, forKey: .key)
        guard let title = Self.title(key: key) else {
            throw DecodingError.dataCorruptedError(forKey: .key, in: container, debugDescription: "見出しのない分類: \(key)")
        }
        try self.init(key: key, title: title, icon: container.decode(String.self, forKey: .icon))
    }

    private static func title(key: String) -> String? {
        switch key {
        case "draw": String(localized: "描画", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "variable": String(localized: "可変カラー", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "multicolor": String(localized: "マルチカラー", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "communication": String(localized: "コミュニケーション", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "weather": String(localized: "天気", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "maps": String(localized: "マップ", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "objectsandtools": String(localized: "オブジェクトとツール", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "devices": String(localized: "デバイス", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "cameraandphotos": String(localized: "カメラと写真", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "gaming": String(localized: "ゲーム", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "connectivity": String(localized: "接続", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "transportation": String(localized: "交通機関", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "automotive": String(localized: "自動車", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "accessibility": String(localized: "アクセシビリティ", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "privacyandsecurity": String(localized: "プライバシーとセキュリティ", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "human": String(localized: "人", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "home": String(localized: "ホーム（アイコンの分類）", defaultValue: "ホーム", bundle: .module, comment: "アイコンのピッカーの分類の見出し。アプリのほかの“ホーム”と訳し分けるため、別のキーにしている。")
        case "fitness": String(localized: "フィットネス", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "nature": String(localized: "自然", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "editing": String(localized: "編集（アイコンの分類）", defaultValue: "編集", bundle: .module, comment: "アイコンのピッカーの分類の見出し。アプリのほかの“編集”と訳し分けるため、別のキーにしている。")
        case "textformatting": String(localized: "テキストフォーマット", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "media": String(localized: "メディア（アイコンの分類）", defaultValue: "メディア", bundle: .module, comment: "アイコンのピッカーの分類の見出し。アプリのほかの“メディア”と訳し分けるため、別のキーにしている。")
        case "keyboard": String(localized: "キーボード", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "commerce": String(localized: "コマース", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "time": String(localized: "時間", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "health": String(localized: "ヘルスケア", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "shapes": String(localized: "図形", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "arrows": String(localized: "矢印", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "indices": String(localized: "インデックス", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        case "math": String(localized: "数学", bundle: .module, comment: "アイコンのピッカーの分類の見出し。")
        default: nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case icon
    }
}

/// アプリに入れたアイコンのリスト。
public enum SymbolCatalog {
    private struct File: Decodable {
        let macOS: String
        let categories: [SymbolCategory]
        let symbols: [PaletteSymbol]
    }

    // 読み込めなかった理由は、テストの失敗で開発者が読む文なので、カタログに入れない。
    // scialint:disable unlocalized_text
    private static let loaded: Result<File, LoadFailure> = {
        guard let url = Bundle.module.url(forResource: "symbols", withExtension: "json") else {
            let source = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Resources/symbols.json")
            return .failure(LoadFailure(description: missingFileReport(fileName: "symbols.json", in: Bundle.module, source: source)))
        }
        do {
            return try .success(JSONDecoder().decode(File.self, from: Data(contentsOf: url)))
        } catch {
            return .failure(LoadFailure(description: "\(url.path)を読めない: \(error)"))
        }
    }()

    private static var file: File? { try? loaded.get() }

    struct LoadFailure: Error {
        let description: String
    }

    /// バンドルにファイルがないときの理由。SwiftPMの差分ビルドが、ソースにあるリソースをバンドルへコピーしなかったことがあり、コピーが走らなかったのか、コピーしたあとに消えたのかを見分けるため、バンドルのファイルとソースの更新日時を並べる。
    static func missingFileReport(fileName: String, in bundle: Bundle, source: URL) -> String {
        let manager = FileManager.default
        func modified(_ url: URL) -> String {
            guard let date = try? manager.attributesOfItem(atPath: url.path)[.modificationDate] as? Date else { return "なし" }
            return date.ISO8601Format()
        }
        let resources = bundle.resourceURL ?? bundle.bundleURL
        let listed = ((try? manager.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil)) ?? [])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { "\($0.lastPathComponent)（\(modified($0))）" }
        return "\(resources.path)に\(fileName)がない。あるファイル: \(listed.isEmpty ? "なし" : listed.joined(separator: "、"))。ソースの\(source.path)の更新日時: \(modified(source))"
    }

    // scialint:enable unlocalized_text

    /// データを読めなかった理由。テストで失敗の理由を出すため。
    static var loadFailure: String? {
        guard case .failure(let failure) = loaded else { return nil }
        return failure.description
    }

    /// データを取り出したmacOSバージョン。
    public static var macOSVersion: String { file?.macOS ?? "" }
    public static var categories: [SymbolCategory] { file?.categories ?? [] }
    /// データの順のアイコン。読めなければ空にする。データはアプリに同梱したものなので、読めないのは実装の誤りであり、テストで確かめる。
    public static var symbols: [PaletteSymbol] { file?.symbols ?? [] }
}

/// アイコンのピッカーのグループ。
public struct SymbolPaletteSection: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case recent
        case category(SymbolCategory)
        case searchResults

        public var title: String {
            switch self {
            case .recent: String(localized: "最近使ったアイコン", bundle: .module)
            case .category(let category): category.title
            case .searchResults: String(localized: "検索の結果", bundle: .module)
            }
        }
    }

    public let kind: Kind
    public let symbols: [PaletteSymbol]
    public var id: Kind { kind }

    public init(kind: Kind, symbols: [PaletteSymbol]) {
        self.kind = kind
        self.symbols = symbols
    }
}

/// アイコンのピッカーに並べるもの。
public enum SymbolPaletteContent: Hashable, Sendable {
    case sections([SymbolPaletteSection])
    /// 検索の結果。空なら見つからないことを出す。
    case searchResults([PaletteSymbol])
}

/// アイコンのピッカーに並べるものを決める。
public enum SymbolPalette {
    public static func pairedOutlines(in available: [PaletteSymbol]) -> [PaletteSymbol] {
        let names = Set(available.map(\.name))
        return available.filter { $0.fillName.map(names.contains) == true }
    }

    /// 検索語がなければグループごとに、あれば検索の結果だけを並べる。
    public static func content(query: String, symbols: [PaletteSymbol], categories: [SymbolCategory], recentNames: [String], recentLimit: Int) -> SymbolPaletteContent {
        guard query.contains(where: { !$0.isWhitespace }) else {
            return .sections(sections(symbols: symbols, categories: categories, recentNames: recentNames, recentLimit: recentLimit))
        }
        return .searchResults(searchResults(matching: query, in: symbols))
    }

    /// `version`のiOSで使え、端末で描けるアイコンだけを、データの順に残す。
    public static func available(_ symbols: [PaletteSymbol], on version: OperatingSystemVersion, isDrawable: (String) -> Bool) -> [PaletteSymbol] {
        symbols.filter { $0.isAvailable(on: version) && isDrawable($0.name) }
    }

    /// 最近使ったもの（新しい順）、分類の順に分ける。アイコンは分類の中でデータの順に並べ、2つ以上の分類に属するアイコンはそれぞれに並べる。
    /// 最近使ったもののうち、`symbols`にないもの（端末で描けないアイコンや、データから消えたアイコン）は除く。空のグループは作らない。
    public static func sections(symbols: [PaletteSymbol], categories: [SymbolCategory], recentNames: [String], recentLimit: Int) -> [SymbolPaletteSection] {
        let byName = Dictionary(symbols.map { ($0.name, $0) }) { first, _ in first }
        var sections: [SymbolPaletteSection] = []
        let recent = recentNames.compactMap { byName[$0] }.prefix(max(recentLimit, 0))
        if !recent.isEmpty {
            sections.append(SymbolPaletteSection(kind: .recent, symbols: Array(recent)))
        }
        var grouped = Array(repeating: [PaletteSymbol](), count: categories.count)
        for symbol in symbols {
            // データには、同じ分類を2度書いたアイコンがある。
            for index in Set(symbol.categories) where grouped.indices.contains(index) {
                grouped[index].append(symbol)
            }
        }
        for (category, members) in zip(categories, grouped) where !members.isEmpty {
            sections.append(SymbolPaletteSection(kind: .category(category), symbols: members))
        }
        return sections
    }

    /// アイコンの名前と英語の検索語で探す。名前と一致、名前が語で始まる、名前が語を含む、検索語と一致、検索語が語で始まるの順に並べ、同じ一致条件の中はデータの順。
    /// 大文字と小文字、全角と半角は区別しない。アイコンの名前は単語を`.`でつなぐので、名前とは検索語の空白を`.`にして比べる。検索語は空白でつなぐので、空白のまま比べる。
    public static func searchResults(matching query: String, in symbols: [PaletteSymbol]) -> [PaletteSymbol] {
        let words = normalize(query).split(whereSeparator: \.isWhitespace)
        let needle = words.joined(separator: ".")
        let termNeedle = words.joined(separator: " ")
        guard !needle.isEmpty else { return [] }
        let matched: [(rank: Int, symbol: PaletteSymbol)] = symbols.compactMap { symbol in
            let rank: Int? = if symbol.name == needle {
                0
            } else if symbol.name.hasPrefix(needle) {
                1
            } else if symbol.name.contains(needle) {
                2
            } else if symbol.searchTerms.contains(where: { normalize($0) == termNeedle }) {
                3
            } else if symbol.searchTerms.contains(where: { normalize($0).hasPrefix(termNeedle) }) {
                4
            } else {
                nil
            }
            return rank.map { ($0, symbol) }
        }
        // 並べ替えは安定なので、同じ一致条件の中はデータの順のまま。
        return matched.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element.symbol)
    }

    static func normalize(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.lowercased()
    }
}

/// 最近使ったアイコンを、新しい順に記録する。アイコンはサーバーによらないので、アプリ全体で1つ記録する。
/// 複数のウィンドウで開けるので、メモリに保持せず毎回UserDefaultsを読み書きする（`RecentEmojis`と同じ）。
@MainActor
public final class RecentSymbols: UserDefaultsWriter {
    private let defaults: UserDefaults
    private static let key = "recentSymbols"
    public static let capacity = 100

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// 新しい順の名前。
    public var names: [String] {
        defaults.stringArray(forKey: Self.key) ?? []
    }

    public func record(_ name: String) {
        var names = names
        names.removeAll { $0 == name }
        names.insert(name, at: 0)
        defaults.set(Array(names.prefix(Self.capacity)), forKey: Self.key)
    }
}
