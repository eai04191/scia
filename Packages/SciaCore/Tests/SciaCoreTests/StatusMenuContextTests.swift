import SciaTesting
import Testing
@testable import SciaCore

/// 投稿のメニューに渡す値のうち、設定から取るもの。決まりはdocs/menus.mdにある。
@MainActor
@Suite(.scratch)
struct StatusMenuContextTests {
    /// サブメニューの並び、お気に入りのアイコン、リンクを開く場所は、渡した設定に従う。隠している項目も、タップか長押しに割り当てていればサブメニューに出す。
    @Test func followsSettings() {
        let settings = AppSettings(defaults: TestScratch.defaults("StatusMenuContext"))
        settings.userMenuLayout = showingOnly(.profile)
        settings.hashtagMenuLayout = showingOnly(.copyLink)
        settings.statusMenuLayout = showingOnly(.favourite)
        settings.userActions = ObjectActions(tap: .menu, longPress: .item(.share))
        settings.hashtagActions = ObjectActions(tap: .item(.timeline), longPress: .menu)
        settings.statusActions = ObjectActions(tap: .menu, longPress: .item(.bookmark))
        settings.appearance.favouriteSymbol = "bell"
        settings.linkBrowser = .external

        let context = StatusMenuContext(
            settings: settings, myAccountID: nil, capabilities: .mastodon, localReactionEmojis: [:], userActions: nil, hashtagActions: nil,
            otherAccounts: [], otherAccountHashtagActions: { _ in nil }
        )

        #expect(items(context.userMenu) == [.profile, .share])
        #expect(items(context.hashtagMenu) == [.copyLink, .timeline])
        #expect(items(context.otherAccountGroups) == [.favourite, .bookmark])
        #expect(context.favouriteIcon.fill == "bell.fill")
        #expect(context.linkBrowser == .external)
    }

    private func showingOnly<Item: MenuItemKind>(_ item: Item) -> MenuLayout<Item> {
        MenuLayout(elements: Item.allCases.map { .item($0, isVisible: $0 == item) } + [.more])
    }

    private func items<Item: MenuItemKind>(_ groups: MenuLayout<Item>.Groups) -> Set<Item> {
        Set((groups.main + groups.more).flatMap(\.items))
    }
}
