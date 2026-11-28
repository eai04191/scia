import Testing
@testable import SciaCore

/// アイテムの画面で、見た目とレイアウトのどちらを開いて始めるか、開閉を付けるか。決まりはdocs/appearance.mdの「アイテムの画面」にある。
struct LayoutItemPanesTests {
    /// トップの画面かURLから開くと見た目を、レイアウトの画面から開くとレイアウトを開いて始める。
    @Test func initialPaneFollowsWhereItWasOpened() {
        #expect(LayoutItemOrigin.overview.initialPane == .appearance)
        #expect(LayoutItemOrigin.layoutTree.initialPane == .layout)
    }

    /// 片方の項目しかない画面には、開閉もセグメンテッドコントロールも付けない。
    @Test func onlyBothPanesAreSwitchable() {
        #expect(LayoutItemPanes(hasAppearance: true, hasLayout: true).shown == [.appearance, .layout])
        #expect(LayoutItemPanes(hasAppearance: true, hasLayout: true).isSwitchable)
        #expect(!LayoutItemPanes(hasAppearance: true, hasLayout: false).isSwitchable)
        #expect(!LayoutItemPanes(hasAppearance: false, hasLayout: true).isSwitchable)
    }

    /// 見本は、開閉ではレイアウトを開いているときだけレイアウトプレビュー、セグメンテッドコントロールでは選んだほう、片方しかなければその片方のプレビューにする。
    @Test func previewFollowsTheOpenPane() {
        let both = LayoutItemPanes(hasAppearance: true, hasLayout: true)
        #expect(both.previewPane(style: .disclosure, expanded: [.appearance, .layout], selected: .appearance) == .layout)
        #expect(both.previewPane(style: .disclosure, expanded: [.appearance], selected: .layout) == .appearance)
        #expect(both.previewPane(style: .disclosure, expanded: [], selected: .layout) == .appearance)
        #expect(both.previewPane(style: .segmented, expanded: [], selected: .layout) == .layout)
        #expect(LayoutItemPanes(hasAppearance: true, hasLayout: false).previewPane(style: .disclosure, expanded: [.layout], selected: .layout) == .appearance)
        #expect(LayoutItemPanes(hasAppearance: false, hasLayout: true).previewPane(style: .segmented, expanded: [], selected: .appearance) == .layout)
    }
}
