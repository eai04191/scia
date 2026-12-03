import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct StreamingStatusPullViewTests {
    @Test func hiddenResizeDefersGeometryUntilReveal() {
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentInset.top = 44
        scrollView.contentOffset.y = -44
        let view = StreamingStatusPullView()
        view.now = { Date(timeIntervalSince1970: 1_000_000) }
        view.install(in: scrollView)
        scrollView.contentOffset.y = -244
        let originalFrame = view.frame
        #expect(originalFrame.height > 0)
        #expect(view.alpha > 0)

        scrollView.contentOffset.y = 100
        scrollView.bounds.size.width = 240
        var catchUp = CatchUpStatus()
        catchUp.finish(at: Date(timeIntervalSince1970: 1_000_000), isRegenerating: true)
        view.setCatchUp(catchUp)
        #expect(view.alpha == 0)
        #expect(view.accessibilityElementsHidden)
        #expect(view.frame == originalFrame)

        scrollView.contentOffset.y = -244
        let expectedHeight = view.systemLayoutSizeFitting(
            CGSize(width: 240, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        #expect(view.frame == CGRect(x: 0, y: -expectedHeight, width: 240, height: expectedHeight))
        #expect(view.alpha == min(200 / expectedHeight, 1))
        #expect(!view.accessibilityElementsHidden)
        #expect(scrollView.contentInset.top == 44)
    }
}
