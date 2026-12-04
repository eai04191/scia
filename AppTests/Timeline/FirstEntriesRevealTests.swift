import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// タイムラインの初回読み込みで、ローディング表示から最初の行を表示するときの見え方。アカウント切り替え時と起動時に通る。
@Suite(.scratch, .failureState)
@MainActor
struct FirstEntriesRevealTests {
    private func fadingCells(in harness: TimelineHarness) -> [UICollectionViewCell] {
        harness.collectionView.visibleCells.filter { $0.layer.animation(forKey: "opacity") != nil }
    }

    /// ローディング表示から最初の行を表示する際は、表示されている行をアニメーションなしで即座に出さず、透明からフェードインさせる。
    @Test func firstEntriesFadeInFromLoading() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.setContentState(.loading)
        harness.window.layoutIfNeeded()

        harness.setStatuses(StatusFactory.make(count: 20, startingAt: 1_000))

        #expect(!harness.collectionView.visibleCells.isEmpty)
        #expect(fadingCells(in: harness).count == harness.collectionView.visibleCells.count)
    }

    /// 読み込み完了後の新着や再描画では、行をフェードインさせない。
    @Test func laterEntriesAreNotFaded() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.setStatuses(StatusFactory.make(count: 20, startingAt: 1_000))

        harness.setStatuses(StatusFactory.make(count: 22, startingAt: 1_002))

        #expect(fadingCells(in: harness).isEmpty)
    }
}
