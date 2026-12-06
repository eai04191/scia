import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// アイコンのピッカーのデータと並べ方（docs/symbol-picker.md）。
struct SymbolPaletteTests {
    @Test func onlyOffersOutlinesWithAnAvailableFill() {
        let names = ["heart", "star.fill", "heart.fill", "bell", "person.badge.plus", "person.fill.badge.plus"]
        let available = SymbolCatalog.symbols.filter { names.contains($0.name) }
        #expect(SymbolPalette.pairedOutlines(in: available).map(\.name) == ["heart", "person.badge.plus"])
        #expect(FavouriteIcon.named("person.badge.plus")?.fill == "person.fill.badge.plus")
    }

    /// アプリに入れたデータが読め、取り出したmacOSのバージョンと、翻訳した分類の名前を持つ。「すべて」と「新規」の分類は持たない。
    @Test func catalogLoads() throws {
        #expect(SymbolCatalog.loadFailure == nil, "\(SymbolCatalog.loadFailure ?? "")")
        #expect(!SymbolCatalog.macOSVersion.isEmpty)
        #expect(SymbolCatalog.symbols.count > 1000)
        let keys = SymbolCatalog.categories.map(\.key)
        #expect(!keys.contains("all") && !keys.contains("whatsnew"))
        #expect(SymbolCatalog.categories.allSatisfy { !$0.title.isEmpty && $0.title != $0.key })
        // アプリのほかの文言と訳し分けるために別のキーにした見出しは、キーではなく値を出す。
        #expect(SymbolCatalog.categories.first { $0.key == "editing" }?.title == "編集")
        #expect(SymbolCatalog.symbols.allSatisfy { $0.categories.allSatisfy(SymbolCatalog.categories.indices.contains) })
    }

    /// データを作り直して見出しのない分類が入ったら、黙ってキーを出さずに、読めなかったことにする。
    @Test func categoryWithoutTitleFailsToDecode() {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SymbolCategory.self, from: Data(#"{"key":"newcategory","icon":"star"}"#.utf8)) }
    }

    /// バンドルにデータがないときの理由には、バンドルにあるファイルとソースの更新日時が入る。差分ビルドがコピーを飛ばしたのか、コピーしたあとに消えたのかを、落ちた1回の記録から見分けるため。
    @Test(.scratch) func missingFileReportListsBundleAndSource() throws {
        let root = TestScratch.url("SymbolPaletteTests.missing")
        let bundleURL = root.appending(path: "Res.bundle")
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: bundleURL.appending(path: "other.json"))
        let source = root.appending(path: "symbols.json")
        try Data("{}".utf8).write(to: source)
        let bundle = try #require(Bundle(url: bundleURL))

        let report = SymbolCatalog.missingFileReport(fileName: "symbols.json", in: bundle, source: source)

        #expect(report.contains("あるファイル: other.json（"))
        #expect(!report.contains("\(source.path)の更新日時: なし"))
        let absent = SymbolCatalog.missingFileReport(fileName: "symbols.json", in: bundle, source: root.appending(path: "gone.json"))
        #expect(absent.contains("gone.jsonの更新日時: なし"))
    }

    /// Appleの製品を指すときだけに使えるアイコンと、元のアイコンがある言語ごとのバリエーションは、データに入れない。
    @Test func catalogSkipsRestrictedAndLocalizedSymbols() {
        let names = Set(SymbolCatalog.symbols.map(\.name))
        #expect(names.contains("pencil"))
        #expect(!names.contains("digitalcrown.horizontal"))
        #expect(names.contains("character"))
        #expect(!names.contains("character.ja"))
    }

    /// 検索キーワードには、SF Symbolsのアプリの拡張キーワードも含まれているので、「doctor」で注射器のアイコンが見つかる。CoreGlyphs.bundleのキーワードだけでは見つからない語。
    @Test func catalogSearchUsesEnhancedKeywords() {
        #expect(SymbolPalette.searchResults(matching: "doctor", in: SymbolCatalog.symbols).map(\.name).contains("syringe"))
    }

    /// 端末のiOSバージョンより後に追加されたアイコンは並べない。
    @Test func availabilityFollowsTheOSVersion() {
        let symbol = PaletteSymbol(name: "new", iOSVersion: .init(major: 27, minor: 1))
        #expect(!symbol.isAvailable(on: OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 9)))
        #expect(symbol.isAvailable(on: OperatingSystemVersion(majorVersion: 27, minorVersion: 1, patchVersion: 0)))
        #expect(symbol.isAvailable(on: OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0)))
    }

    /// 先頭に最近使ったアイコンを新しい順に置き、並べないアイコンは除く。分類の中はデータの順で、2つの分類に属するアイコンはそれぞれに並べる。空の分類は作らない。
    @Test func sectionsStartWithRecent() {
        let categories = [SymbolCategory(key: "a", title: "A", icon: "a"), SymbolCategory(key: "b", title: "B", icon: "b"), SymbolCategory(key: "c", title: "C", icon: "c")]
        let symbols = [PaletteSymbol(name: "one", categories: [0]), PaletteSymbol(name: "two", categories: [0, 1])]
        let sections = SymbolPalette.sections(symbols: symbols, categories: categories, recentNames: ["two", "gone", "one"], recentLimit: 10)
        #expect(sections.map(\.kind.title) == ["最近使ったアイコン", "A", "B"])
        #expect(sections.map { $0.symbols.map(\.name) } == [["two", "one"], ["one", "two"], ["two"]])
        #expect(SymbolPalette.sections(symbols: symbols, categories: categories, recentNames: ["two", "one"], recentLimit: 1).first?.symbols.map(\.name) == ["two"])
    }

    /// 名前と完全一致、名前が検索語で始まる、名前が検索語を含む、検索キーワードと完全一致、検索キーワードが検索語で始まるの順。検索語の空白は`.`として名前と比べ、大文字と全角はそろえる。
    @Test func searchRanksNameBeforeTerms() {
        let symbols = [
            PaletteSymbol(name: "star.fill", searchTerms: ["favorite"]),
            PaletteSymbol(name: "sparkle", searchTerms: ["star"]),
            PaletteSymbol(name: "heart", searchTerms: ["starry"]),
            PaletteSymbol(name: "star"),
            PaletteSymbol(name: "circle.star"),
        ]
        #expect(SymbolPalette.searchResults(matching: "Ｓｔａｒ", in: symbols).map(\.name) == ["star", "star.fill", "circle.star", "sparkle", "heart"])
        #expect(SymbolPalette.searchResults(matching: "star fill", in: symbols).map(\.name) == ["star.fill"])
        #expect(SymbolPalette.searchResults(matching: "  ", in: symbols).isEmpty)
        // 空白を含む検索キーワードは、空白のまま比べる。
        let reply = [PaletteSymbol(name: "arrowshape.turn.up.left.2", searchTerms: ["reply all"])]
        #expect(SymbolPalette.searchResults(matching: "reply all", in: reply).map(\.name) == ["arrowshape.turn.up.left.2"])
        #expect(SymbolPalette.searchResults(matching: "reply a", in: reply).map(\.name) == ["arrowshape.turn.up.left.2"])
    }

    /// データで同じ分類が2度書かれたアイコン（macOS 27.2.1の`camera.filters`）も、その分類に1度だけ並べる。ピッカーは、同じグループに同じアイコンが2つあると並べられない。
    @Test func symbolListedTwiceInACategoryAppearsOnce() {
        let categories = [SymbolCategory(key: "a", title: "A", icon: "a")]
        let sections = SymbolPalette.sections(symbols: [PaletteSymbol(name: "twice", categories: [0, 0])], categories: categories, recentNames: [], recentLimit: 0)
        #expect(sections.map { $0.symbols.map(\.name) } == [["twice"]])
        for section in SymbolPalette.sections(symbols: SymbolCatalog.symbols, categories: SymbolCatalog.categories, recentNames: [], recentLimit: 0) {
            #expect(Set(section.symbols.map(\.name)).count == section.symbols.count, "\(section.kind.title)")
        }
    }

    /// 検索語がなければグループごとに並べ、空白だけの入力も未検索とみなす。検索語があれば、見つからなくても検索結果だけを並べる。
    @Test func contentSwitchesToSearchResultsOnlyWithAQuery() {
        let categories = [SymbolCategory(key: "a", title: "A", icon: "a")]
        let symbols = [PaletteSymbol(name: "star", categories: [0]), PaletteSymbol(name: "heart", categories: [0])]
        func content(_ query: String) -> SymbolPaletteContent {
            SymbolPalette.content(query: query, symbols: symbols, categories: categories, recentNames: ["heart"], recentLimit: 10)
        }
        #expect(content(" 　") == .sections(SymbolPalette.sections(symbols: symbols, categories: categories, recentNames: ["heart"], recentLimit: 10)))
        #expect(content("star") == .searchResults([symbols[0]]))
        #expect(content("nothing") == .searchResults([]))
    }

    /// 端末のiOSバージョンで使えないアイコンと、端末で描画できないアイコンは並べない。残すアイコンはデータの順のまま。
    @Test func availableSymbolsAreUsableOnTheOSAndDrawable() {
        let symbols = [
            PaletteSymbol(name: "old", iOSVersion: .init(major: 13, minor: 0)),
            PaletteSymbol(name: "future", iOSVersion: .init(major: 28, minor: 0)),
            PaletteSymbol(name: "missing", iOSVersion: .init(major: 13, minor: 0)),
            PaletteSymbol(name: "current", iOSVersion: .init(major: 27, minor: 0)),
        ]
        let version = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)
        #expect(SymbolPalette.available(symbols, on: version) { $0 != "missing" }.map(\.name) == ["old", "current"])
    }

    /// 最近使ったアイコンは新しい順に記録し、同じアイコンは先頭へ移す。
    @MainActor @Test(.scratch) func recentSymbolsKeepsNewestFirst() {
        let recent = RecentSymbols(defaults: TestScratch.defaults("SymbolPaletteTests.recent"))
        recent.record("star")
        recent.record("heart")
        recent.record("star")
        #expect(recent.names == ["star", "heart"])
    }
}
