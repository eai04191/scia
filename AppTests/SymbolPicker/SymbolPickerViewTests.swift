import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// アイコンのピッカー（docs/symbol-picker.md）。
@MainActor
@Suite(.failureState, .scratch)
struct SymbolPickerViewTests {
    /// 選んだアイコンは、名前を渡す前に最近使ったアイコンに記録し、次に開いたときに先頭のグループに出る。
    @Test func selectedSymbolIsPassedAndComesFirstNextTime() async throws {
        let recent = RecentSymbols(defaults: TestScratch.defaults("SymbolPickerViewTests.recent"))
        let picker = await Self.picker(recent: recent)
        var selected: [String] = []
        picker.onSelect = { selected.append($0) }
        let collectionView = try #require(Self.descendants(of: picker).compactMap { $0 as? UICollectionView }.first)
        guard case .sections(let sections) = picker.content else { Issue.record("グループごとに並んでいない"); return }
        let chosen = try #require(sections.first?.symbols.dropFirst().first)

        picker.collectionView(collectionView, didSelectItemAt: IndexPath(item: 1, section: 0))

        #expect(selected == [chosen.name])
        #expect(recent.names == [chosen.name])
        let next = await Self.picker(recent: recent)
        guard case .sections(let nextSections) = next.content else { Issue.record("グループごとに並んでいない"); return }
        #expect(nextSections.first?.kind == .recent)
        #expect(nextSections.first?.symbols.map(\.name) == [chosen.name])
    }

    /// 検索語を打つと検索の結果だけを並べ、消すとグループごとの並びに戻る。グループのボタンも、並べたグループに合わせる。
    @Test func searchShowsOnlyResultsUntilCleared() async {
        let picker = await Self.picker(recent: RecentSymbols(defaults: TestScratch.defaults("SymbolPickerViewTests.search")))

        picker.searchField.text = "star"
        picker.reload()
        guard case .searchResults(let results) = picker.content else { Issue.record("検索の結果を並べていない"); return }
        #expect(results.first?.name == "star")
        #expect(Self.sectionButtonTitles(in: picker) == [SymbolPaletteSection.Kind.searchResults.title])

        picker.clearQuery()
        picker.reload()
        guard case .sections(let sections) = picker.content else { Issue.record("グループごとの並びに戻っていない"); return }
        #expect(sections.count > 1)
        #expect(Self.sectionButtonTitles(in: picker) == sections.map(\.kind.title))
    }

    private static func picker(recent: RecentSymbols) async -> SymbolPickerView {
        let picker = SymbolPickerView(symbols: await SymbolAvailability.checkedSymbols(), recent: recent, tuning: TuningStore(defaults: nil))
        picker.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        picker.layoutIfNeeded()
        return picker
    }

    private static func sectionButtonTitles(in picker: SymbolPickerView) -> [String] {
        picker.layoutIfNeeded()
        return descendants(of: picker).compactMap { view in
            guard let button = view as? UIButton, button.superview is UIStackView else { return nil }
            return button.accessibilityLabel
        }
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
