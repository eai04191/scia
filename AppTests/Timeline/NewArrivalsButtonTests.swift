import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 新着ボタンの表示・非表示の切り替え。`isHidden`はアニメーションしないため、不透明度でフェードし、消え終えてから非表示にする。
@Suite(.scratch, .failureState)
@MainActor
struct NewArrivalsButtonTests {
    private func button(in harness: TimelineHarness) throws -> UIButton {
        try #require(harness.viewController.view.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel?.hasSuffix("の新着") == true })
    }

    /// 表示するときは、`isHidden`を解除して不透明度を1にする。
    @Test func showsWhenThereAreArrivals() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }

        harness.viewController.setUnreadCount(3)
        let button = try button(in: harness)

        #expect(!button.isHidden)
        #expect(button.alpha == 1)
        #expect(button.isUserInteractionEnabled)
    }

    /// 非表示にするときは、すぐには`isHidden`にせず、不透明度を0にフェードアウトする。すぐに隠すと1フレームで消えてしまうため、フェードアウト完了後に非表示にする。
    @Test func staysVisibleWhileFadingOut() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.setUnreadCount(3)
        let button = try button(in: harness)

        harness.viewController.setUnreadCount(0)

        #expect(!button.isHidden)
        #expect(button.alpha == 0)
        #expect(!button.isUserInteractionEnabled)
    }

    /// 件数の桁数が変わるときは、保留中のレイアウトを完了させてから更新する。そのレイアウト中に既読が進んで内部から新しい件数で呼ばれた場合、
    /// 外部からの古い件数で上書きしない。
    @Test func keepsCountSetDuringPendingLayout() throws {
        let harness = try TimelineHarness()
        defer { harness.tearDown() }
        harness.viewController.setUnreadCount(3)
        harness.window.layoutIfNeeded()
        let button = try button(in: harness)
        let reporter = LayoutReporter { harness.viewController.setUnreadCount(5) }
        harness.viewController.view.addSubview(reporter)
        reporter.setNeedsLayout()

        harness.viewController.setUnreadCount(12)

        #expect(button.configuration?.title == "5")
        #expect(button.accessibilityLabel == "5件の新着")
    }
}

/// 次のレイアウト時に一度だけ`action`を呼ぶ。レイアウト中に既読が進む状況を模擬する。
private final class LayoutReporter: UIView {
    private var action: (() -> Void)?

    init(_ action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let action = self.action
        self.action = nil
        action?()
    }
}
