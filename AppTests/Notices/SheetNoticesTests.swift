import SciaCore
import SciaTesting
import SwiftUI
import Testing
import UIKit
@testable import Scia

/// シートの中で起きたことのチップを、シートの上に出す。決まりはdocs/notices.mdの「置き場所」にある。
@MainActor
@Suite(.serialized, .failureState)
struct SheetNoticesTests {
    /// チップの列をシートの上へ出す画面の置き方。
    enum Kind: CaseIterable {
        /// 単独のシート。
        case sheet
        /// アカウントの画面の中で進んだ1画面。
        case embedded
    }

    /// アカウントの画面のように、中で次の画面へ進むシート。
    @Observable
    final class Path {
        var isPushed = true
    }

    private struct EnclosingScreen: View {
        @Bindable var path: Path

        var body: some View {
            NavigationStack {
                Color.clear
                    .navigationDestination(isPresented: $path.isPushed) {
                        Color.clear
                            .showsNoticesAboveSheet()
                            .navigationTitle("ミュート")
                            .navigationBarTitleDisplayMode(.inline)
                    }
            }
        }
    }

    /// 出ている間は、チップの列をシートの上に出し、ナビゲーションバーのすぐ下に置く。閉じる途中は、読んでいるチップがシートの後ろに隠れないよう、後ろの画面が並べ直しても動かさない。
    /// 閉じ終えたら、残っているシートの下に戻し、見えていた位置から後ろの画面の位置へ動かす。
    @Test(arguments: Kind.allCases)
    func columnIsAboveSheetUntilClosed(kind: Kind) async throws {
        let harness = try Harness()
        defer { harness.window.isHidden = true }
        let topOnRoot = harness.overlay.column.frame.minY
        // 列を上に出さないシート。
        let lower = UIViewController()
        try await harness.root.presentForTesting(lower)
        let sheet: UIViewController = switch kind {
        case .sheet: NoticeSheetNavigationController(rootViewController: UIViewController())
        case .embedded: UIHostingController(rootView: EnclosingScreen(path: Path()))
        }
        try await lower.presentForTesting(sheet)
        try await waitUntil { harness.isColumnAbove(sheet) }

        harness.overlay.update()
        let bar = try #require(sheet.view.descendants(of: UINavigationBar.self).first)
        let topOnSheet = bar.convert(bar.bounds, to: harness.window).maxY + 8
        #expect(harness.overlay.column.frame.minY == topOnSheet)
        #expect(topOnSheet != topOnRoot)

        let clock = LayerClock(freezing: harness.window.layer)
        defer { clock.release() }
        sheet.dismiss(animated: true)
        try await clock.advance(by: LayerClock.frame * 3)
        // 後ろのタイムラインは、並べ直すたびに列を置き直させる。
        harness.overlay.update()
        #expect(sheet.isBeingDismissed)
        #expect(harness.isColumnAbove(sheet))
        #expect(harness.overlay.column.frame.minY == topOnSheet)

        try await clock.advance(until: { harness.overlay.column.frame.minY != topOnSheet })
        let shown = try #require(harness.overlay.column.layer.presentation()).frame.minY
        #expect(abs(shown - topOnSheet) < abs(shown - topOnRoot), "閉じ終えたところで、1フレームで後ろの画面の位置へ動きました: \(shown)")
        #expect(harness.overlay.column.frame.minY == topOnRoot)

        try await clock.advance(until: { lower.presentedViewController == nil })
        #expect(!harness.isColumnAbove(lower))
    }

    /// アカウントの画面の中で前の画面へ戻ったら、チップの列をシートの下に戻す。
    @Test func columnReturnsBelowSheetAfterGoingBack() async throws {
        let harness = try Harness()
        defer { harness.window.isHidden = true }
        let topOnRoot = harness.overlay.column.frame.minY
        let path = Path()
        let sheet = UIHostingController(rootView: EnclosingScreen(path: path))
        try await harness.root.presentForTesting(sheet)
        try await waitUntil { harness.isColumnAbove(sheet) }

        path.isPushed = false
        try await waitUntil { !harness.isColumnAbove(sheet) }
        #expect(harness.overlay.alpha == 1)
        #expect(harness.overlay.column.frame.minY == topOnRoot)
    }

    @MainActor
    private struct Harness {
        let window: UIWindow
        let root = UINavigationController(rootViewController: UIViewController())
        let overlay: NoticeOverlay

        init() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
            window.rootViewController = root
            window.makeKeyAndVisible()
            overlay = NoticeOverlay.install(in: window, center: NoticeCenter(), tuning: TuningStore(defaults: nil))
            window.layoutIfNeeded()
            // 入れた時点では、ルート画面のセーフエリアがまだ決まっていない。
            overlay.update()
        }

        /// ウィンドウの中で、チップの列が`screen`より手前にあるか。
        func isColumnAbove(_ screen: UIViewController) -> Bool {
            var container: UIView? = screen.view
            while let view = container, view.superview !== window { container = view.superview }
            guard let container, let front = window.subviews.firstIndex(of: overlay), let behind = window.subviews.firstIndex(of: container) else { return false }
            return front > behind
        }
    }
}
