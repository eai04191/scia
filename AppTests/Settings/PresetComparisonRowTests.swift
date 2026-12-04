import SciaCore
import SwiftUI
import Testing
import SciaTesting
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct PresetComparisonRowTests {
    /// 組み込みプリセットを標準と比較した行はすべて描画できる。比較元と比較先の値の組み合わせに対応する分岐がない行は、描画時にクラッシュする。
    @Test(arguments: BuiltInPreset.allCases)
    func everyRowOfBuiltInComparisonRenders(_ preset: BuiltInPreset) {
        let settings = AppSettings(defaults: TestScratch.defaults("PresetComparisonRowTests"))
        let comparison = PresetComparison(base: settings.editing(.builtIn(.standard)), compared: settings.editing(.builtIn(preset)), languageName: { $0 }, deviceLanguageName: "日本語")
        for row in comparison.sections.flatMap(\.rows) {
            _ = PresetComparisonRow(row: row, baseName: "標準", targetName: preset.title).body
        }
    }
}
