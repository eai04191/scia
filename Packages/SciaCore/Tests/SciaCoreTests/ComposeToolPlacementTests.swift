import Testing
@testable import SciaCore

/// 投稿欄のツール項目を、ツールバーと＋メニューに振り分ける。
struct ComposeToolPlacementTests {
    private func placement(_ elements: [MenuLayout<ComposeToolItem>.Element], available: Double, addButtonWidth: Double = 40) -> ComposeToolPlacement {
        // 公開範囲と展開は、並びに書かなければ既定どおり行に差し込まれるので、隠しておく。
        ComposeToolPlacement(layout: MenuLayout(elements: elements + [.item(.visibility, isVisible: false), .item(.expand, isVisible: false), .item(.linkTitle, isVisible: false), .item(.customEmoji, isVisible: false), .item(.customize, isVisible: false), .item(.poll, isVisible: false), .item(.schedule, isVisible: false), .item(.language, isVisible: false), .item(.mention, isVisible: false), .item(.hashtag, isVisible: false), .item(.discardDraft, isVisible: false), .item(.account, isVisible: false)]), available: available, addButtonWidth: addButtonWidth, width: { _ in 40 })
    }

    /// 既定では、注意書き、投票、予約、言語、リンクにタイトルを付ける、カスタマイズ、メンション、ハッシュタグは＋に入れ、ツールバーは「＋ 公開範囲 添付 絵文字 展開」にする。
    @Test func defaultShowsExistingButtonsInRowAndSpoilerInMenu() {
        let placement = ComposeToolPlacement(layout: ComposeToolItem.defaultLayout, available: 200, addButtonWidth: 40, width: { _ in 40 })

        #expect(placement.row == [.visibility, .media, .customEmoji, .expand])
        #expect(placement.menu == [.init([.customize]), .init([.linkTitle]), .init([.schedule, .poll, .spoiler, .language], row: .medium), .init([.mention, .hashtag], row: .small)])
        #expect(placement.showsAddButton)
    }

    /// ＋メニューに何も入らず、行にすべて収まるなら、＋ボタンを表示しない。
    @Test func hidesAddButtonWhenEverythingFitsInRow() {
        let placement = placement([.more, .item(.media, isVisible: true), .item(.spoiler, isVisible: true)], available: 80)

        #expect(placement.row == [.media, .spoiler])
        #expect(placement.menu.isEmpty)
        #expect(!placement.showsAddButton)
    }

    /// 行に入りきらない項目は、並びの後ろから＋メニューへ回す。＋ボタンを表示するため、その幅も差し引く。
    @Test func movesOverflowIntoMenu() {
        let placement = placement([.more, .item(.media, isVisible: true), .item(.spoiler, isVisible: true)], available: 79, addButtonWidth: 20)

        #expect(placement.row == [.media])
        #expect(placement.menu.map(\.items) == [[.spoiler]])
    }

    /// 行に1つも入らなければ、すべてを＋メニューに入れる。回した項目は、＋メニューに元からある項目の後ろ（＋ボタンにいちばん近い位置）に続ける。
    @Test func overflowGroupComesAfterMenuItems() {
        let placement = placement([.item(.spoiler, isVisible: true), .more, .item(.media, isVisible: true)], available: 60)

        #expect(placement.row.isEmpty)
        #expect(placement.menu.map(\.items) == [[.spoiler], [.media]])
    }

    /// 非表示にした項目は、行にも＋メニューにも表示しない。
    @Test func hiddenItemsAppearNowhere() {
        let placement = placement([.item(.spoiler, isVisible: true), .more, .item(.media, isVisible: false)], available: 200)

        #expect(placement.row.isEmpty)
        #expect(placement.menu.map(\.items) == [[.spoiler]])
    }

    /// ＋メニュー内の横並びでは、グループにサイズ指定を残す。ツールバー側の横並びの区切り線は無効になり、入りきらずに＋メニューへ回した項目は通常の行で表示する。
    @Test func keepsRowSizeOnlyInMenu() {
        let placement = placement([.rowSeparator(.small), .item(.spoiler, isVisible: true), .more, .rowSeparator(.small), .item(.media, isVisible: true)], available: 0)

        #expect(placement.menu == [.init([.spoiler], row: .small), .init([.media])])
    }
}
