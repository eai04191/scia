import SciaCore
import UIKit

/// アイコンのピッカー（`SymbolPickerView`）の状態。
/// 選択しても何も起きない。シートに載せたときの見え方、グループのボタンで飛ぶ動き、検索欄にキーボードを出したときの並びは、実物（`scia-debug://symbol-picker`）で確かめる。
/// 背景はシートが描くので、ここでは白い地に置く。
enum SymbolPickerCatalog {
    @MainActor
    static func states() -> [CatalogState] {
        let symbols = SymbolAvailability.symbols
        let categories = SymbolCatalog.categories
        func sections(recentNames: [String]) -> SymbolPaletteContent {
            .sections(SymbolPalette.sections(symbols: symbols, categories: categories, recentNames: recentNames, recentLimit: 24))
        }
        return [
            CatalogState(title: "最近使ったアイコンがある") { picker(sections(recentNames: ["star.fill", "asterisk", "pencil", "heart.fill", "checkmark.seal.fill"])) },
            CatalogState(title: "最近使ったアイコンがない") { picker(sections(recentNames: [])) },
            CatalogState(title: "検索の結果") { picker(.searchResults(SymbolPalette.searchResults(matching: "star", in: symbols)), query: "star") },
            CatalogState(title: "検索で見つからない") { picker(.searchResults([]), query: "nothing") },
        ]
    }

    @MainActor
    private static func picker(_ content: SymbolPaletteContent, query: String = "") -> UIView {
        let picker = SymbolPickerView()
        picker.searchField.text = query
        picker.backgroundColor = .systemBackground
        picker.setContent(content)
        return CatalogBackdrop.image(picker) { backdrop, picker in
            [
                picker.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 24),
                picker.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
                picker.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                picker.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                // シートで出すときの低い段の高さ。
                picker.heightAnchor.constraint(equalToConstant: 340),
            ]
        }
    }
}
