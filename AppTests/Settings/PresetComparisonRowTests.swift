import SciaCore
import SwiftUI
import Testing
import SciaTesting
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct PresetComparisonRowTests {
    /// 組み込みのプリセットを標準と比べた行は、どれも描ける。読み方の組に描き方がない行は、描くときに落ちる。
    @Test(arguments: BuiltInPreset.allCases)
    func everyRowOfBuiltInComparisonRenders(_ preset: BuiltInPreset) {
        let settings = AppSettings(defaults: TestScratch.defaults("PresetComparisonRowTests"))
        let comparison = PresetComparison(base: settings.editing(.builtIn(.standard)), compared: settings.editing(.builtIn(preset)), languageName: { $0 }, deviceLanguageName: "日本語")
        for row in comparison.sections.flatMap(\.rows) {
            _ = PresetComparisonRow(row: row, baseName: "標準", targetName: preset.title).body
        }
    }
}
