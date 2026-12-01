import SciaTesting
import SwiftUI
import Testing
import UIKit
@testable import Scia

@Suite(.failureState)
@MainActor
struct PopUpChoiceRowTests {
    @Test(arguments: [DynamicTypeSize.large, .accessibility5], [false, true])
    func cellEdgesReachButtonWithoutMovingIt(size: DynamicTypeSize, disabled: Bool) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
        let host = UIHostingController(rootView: Form {
            PopUpChoiceRow(title: "太さ", selection: .constant(0), options: [(0, "レギュラー", nil)], onOpen: {}, onTapTitle: {})
        }.dynamicTypeSize(size).disabled(disabled))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let content = try #require(descendants(host.view).compactMap { $0 as? PopUpChoiceButtonView }.first)
        let area = content.hitArea
        let cellContent = try #require(area.superview)
        let buttonFrame = content.button.convert(content.button.bounds, to: cellContent)
        let points: [CGPoint]
        if size.isAccessibilitySize {
            points = [CGPoint(x: 1, y: area.bounds.maxY - 1), CGPoint(x: area.bounds.maxX - 1, y: area.bounds.maxY - 1), CGPoint(x: area.bounds.maxX - 1, y: buttonFrame.midY)]
        } else {
            points = [CGPoint(x: area.bounds.midX + 1, y: 1), CGPoint(x: area.bounds.maxX - 1, y: 1), CGPoint(x: area.bounds.maxX - 1, y: area.bounds.maxY - 1), CGPoint(x: area.bounds.maxX - 1, y: area.bounds.midY)]
        }
        if disabled {
            #expect(cellContent.hitTest(points[0], with: nil) !== content.button)
            return
        }
        for point in points {
            #expect(cellContent.hitTest(point, with: nil) === content.button, "\(size): \(point), button=\(buttonFrame), cell=\(cellContent.bounds)")
            #expect(content.button.point(inside: content.button.convert(point, from: cellContent), with: nil))
        }
        #expect(area.hitTest(CGPoint(x: 1, y: 1), with: nil) == nil)
        #expect(area.hitTest(CGPoint(x: area.bounds.maxX + 1, y: area.bounds.midY), with: nil) == nil)
        #expect(content.button.frame == content.bounds)
        content.button.isEnabled = false
        #expect(area.hitTest(points[0], with: nil) == nil)
        content.button.isEnabled = true
        content.removeFromSuperview()
        #expect(area.superview == nil)
    }

    @Test func valueOverflowingHalfReachesButtonFromItsLeadingEdge() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
        let host = UIHostingController(rootView: Form {
            PopUpChoiceRow(title: "太さ", selection: .constant(0), options: [(0, "アカウント設定に従う長めの値", nil)], onOpen: {}, onTapTitle: {})
        }.dynamicTypeSize(.large))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let content = try #require(descendants(host.view).compactMap { $0 as? PopUpChoiceButtonView }.first)
        let area = content.hitArea
        let cellContent = try #require(area.superview)
        let buttonFrame = content.button.convert(content.button.bounds, to: cellContent)
        try #require(!area.stacksVertically && buttonFrame.minX + 2 < area.bounds.midX, "button=\(buttonFrame), cell=\(cellContent.bounds)")
        for point in [CGPoint(x: buttonFrame.minX + 1, y: buttonFrame.midY), CGPoint(x: buttonFrame.minX + 1, y: 1), CGPoint(x: buttonFrame.minX + 1, y: area.bounds.maxY - 1)] {
            #expect(cellContent.hitTest(point, with: nil) === content.button, "\(point), button=\(buttonFrame)")
        }
        #expect(cellContent.hitTest(CGPoint(x: buttonFrame.minX - 2, y: buttonFrame.midY), with: nil) !== content.button)
    }

    /// 名前と値がそれぞれ1行のまま横に入るときだけ横に並べ、入らなければ文字の大きさによらず2行に分ける。UIKitの`valueCell`もこの5つで同じ並び方になる。
    @Test(arguments: [
        ("太さ", "レギュラー", false),
        ("太さ", "アカウント設定に従う", false),
        ("太さ", "とても長い値がここに入ってこの行の幅にはどうやっても収まらない", true),
        ("カスタム絵文字のアニメーションを再生する", "レギュラー", true),
        ("カスタム絵文字のアニメーションを再生する", "アカウント設定に従う", true),
    ])
    func stacksOnlyWhenTitleAndValueDoNotFitOnOneLine(title: String, value: String, stacks: Bool) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
        let host = UIHostingController(rootView: Form {
            PopUpChoiceRow(title: title, selection: .constant(0), options: [(0, value, nil)], onOpen: {}, onTapTitle: {})
        }.dynamicTypeSize(.large))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let areas = descendants(host.view).compactMap { $0 as? PopUpChoiceHitArea }
        #expect(areas.count == 1)
        let area = try #require(areas.first)
        #expect(area.stacksVertically == stacks)
    }

    /// 2行に分けた行では、名前と値の間の真ん中から下でメニューを開き、上は名前のタップにする。
    @Test func stackedRowSplitsGapBetweenTitleAndValue() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 800)
        let host = UIHostingController(rootView: Form {
            PopUpChoiceRow(title: "カスタム絵文字のアニメーションを再生する", selection: .constant(0), options: [(0, "アカウント設定に従う", nil)], onOpen: {}, onTapTitle: {})
        }.dynamicTypeSize(.large))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        let content = try #require(descendants(host.view).compactMap { $0 as? PopUpChoiceButtonView }.first)
        let area = content.hitArea
        let cellContent = try #require(area.superview)
        try #require(area.stacksVertically)
        #expect(area.extensionAbove > 1)
        let boundary = content.button.convert(content.button.bounds, to: cellContent).minY - area.extensionAbove
        #expect(cellContent.hitTest(CGPoint(x: 10, y: boundary + 0.5), with: nil) === content.button)
        #expect(cellContent.hitTest(CGPoint(x: 10, y: boundary - 0.5), with: nil) !== content.button)
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
