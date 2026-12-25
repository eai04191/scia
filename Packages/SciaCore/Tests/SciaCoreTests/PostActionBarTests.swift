import Foundation
import Testing
import SciaTesting
@testable import SciaCore

@Suite(.scratch)
@MainActor
struct PostActionBarTests {
    /// 既定は返信、ブースト、お気に入り、ブックマーク、メニューの順に並べる（docs/post-action-bar.mdの「ボタン」）。
    @Test func defaultLayoutShowsCommonButtons() {
        #expect(PostActionBarItem.defaultLayout.actionBarItems == [.status(.reply), .status(.reblog), .status(.favourite), .status(.bookmark), .menu])
    }

    /// 配置できない項目を除き、投稿メニューの項目をすべて候補として持ち、選択できるようにする。
    @Test func layoutHoldsEveryPlaceableStatusItem() {
        let items = Set(PostActionBarItem.defaultLayout.elements.compactMap { element -> PostActionBarItem? in
            guard case .item(let item, _) = element else { return nil }
            return item
        })
        #expect(items == Set(PostActionBarItem.allCases))
        #expect(!items.contains(.status(.customize)))
    }

    @Test func persistsLayout() {
        let defaults = TestScratch.defaults("PostActionBarTests")
        let settings = AppSettings(defaults: defaults)
        let elements = PostActionBarItem.defaultLayout.elements.map { element -> MenuLayout<PostActionBarItem>.Element in
            guard case .item(let item, _) = element else { return element }
            return .item(item, isVisible: item == .menu || item == .status(.share))
        }
        settings.postActionBarLayout = MenuLayout(elements: elements)
        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.postActionBarLayout.actionBarItems == [.menu, .status(.share)])
    }

    @Test func rawValuesRoundTrip() {
        for item in PostActionBarItem.allCases {
            #expect(PostActionBarItem(rawValue: item.rawValue) == item)
        }
        #expect(PostActionBarItem(rawValue: "customize") == nil)
    }

    @Test(arguments: [false, true])
    func favouriteIconUsesSavedPair(registered: Bool) {
        let defaults = TestScratch.defaults("FavouriteIcon")
        let settings = AppSettings(defaults: defaults)
        settings.appearance.favouriteSymbol = "bell"
        let source = AppearanceSource(settings: AppSettings(defaults: defaults))
        let bar = PostPartAppearance.ActionBar(source)
        let status = Status.fixture(favourited: registered)
        let buttons = PostActionBarButton.buttons(for: status, items: [.status(.favourite)], showsCounts: false, favouriteIcon: bar.favouriteIcon) { _ in true }
        #expect(buttons.first?.symbolName == (registered ? "bell.fill" : "bell"))
        #expect(NotificationAppearance(.favourite, favouriteIcon: NotificationPartAppearance.Symbol(source).favouriteIcon).symbolName == "bell.fill")
        #expect(PostPartAppearance.ReactionGlow(source).favouriteIcon.fill == "bell.fill")
    }

    @Test func readsActionBarToken() {
        let settings = AppSettings(defaults: TestScratch.defaults("PostActionBarTests"))
        settings.store.updateLibrary { library throws(PresetError) in
            try library.setValue(.text("actionBar"), forKey: "objectActions.status.tap", for: .app)
            try library.setValue(.text("menu"), forKey: "objectActions.status.longPress", for: .app)
        }
        #expect(settings.statusActions == ObjectActions(tap: .actionBar, longPress: .menu))
        #expect(ObjectAction<StatusMenuItem>.actionBar.token == "actionBar")
    }

    @Test func buttonsShowStateAndCounts() {
        let status = Status.fixture(favourited: true, reblogged: false, bookmarked: true, favouritesCount: 12, reblogsCount: 0, repliesCount: 3)
        let buttons = PostActionBarButton.buttons(for: status, items: PostActionBarItem.defaultLayout.actionBarItems, showsCounts: true) { _ in true }
        let byItem = Dictionary(uniqueKeysWithValues: buttons.map { ($0.item, $0) })
        #expect(byItem[.status(.reply)]?.count == 3)
        // 0件は表示しない。
        #expect(byItem[.status(.reblog)]?.count == nil)
        #expect(byItem[.status(.reblog)]?.isOn == false)
        #expect(byItem[.status(.reblog)]?.tint == PostActionBarButton.Tint.none)
        #expect(byItem[.status(.favourite)]?.count == 12)
        #expect(byItem[.status(.favourite)]?.isOn == true)
        #expect(byItem[.status(.favourite)]?.tint == .favourite)
        #expect(byItem[.status(.favourite)]?.symbolName == "star.fill")
        #expect(byItem[.status(.bookmark)]?.symbolName == "bookmark.fill")
        #expect(byItem[.status(.bookmark)]?.tint == .bookmark)
        #expect(byItem[.menu]?.count == nil)
    }

    @Test func hidesCountsWhenTurnedOff() {
        let status = Status.fixture(favouritesCount: 12, reblogsCount: 4, repliesCount: 3)
        let buttons = PostActionBarButton.buttons(for: status, items: PostActionBarItem.defaultLayout.actionBarItems, showsCounts: false) { _ in true }
        #expect(buttons.allSatisfy { $0.count == nil })
    }

    /// 件数は1万未満なら桁区切りで表示し、1万以上は「1.2万」のように万以上の単位で短縮する。幅に収まらず見切れるのを防ぐため。
    @Test(arguments: [(0, "0"), (9_999, "9,999"), (10_000, "1万"), (12_345, "1.2万"), (234_567, "23万"), (95_000, "9.5万"), (1_234_567, "123万"), (12_345_678, "1235万"), (123_456_789, "1.2億"), (1_234_567_890_123, "1.2兆")])
    func shortensLargeCounts(count: Int, text: String) {
        #expect(PostActionBarButton.countText(count, locale: Locale(identifier: "ja_JP")) == text)
    }

    /// 長押しで表示するメニューは、ブーストとお気に入りのボタンにのみある。
    /// メニューから除外する項目は、設定ごとに、配置したボタンの項目と、配置したボタンの長押しメニューの項目を合算する。
    @Test func itemsRemovedFromMenuFollowSettings() {
        let layout = PostActionBarItem.defaultLayout
        let barItems: Set<StatusMenuItem> = [.reply, .reblog, .favourite, .bookmark]
        let longPressItems: Set<StatusMenuItem> = [.reblogWithVisibility, .quote, .rebloggedBy, .quotedBy, .favouritedBy]
        #expect(layout.itemsRemovedFromMenu(barItems: true, longPressItems: false) == barItems)
        #expect(layout.itemsRemovedFromMenu(barItems: false, longPressItems: true) == longPressItems)
        #expect(layout.itemsRemovedFromMenu(barItems: true, longPressItems: true) == barItems.union(longPressItems))
        #expect(layout.itemsRemovedFromMenu(barItems: false, longPressItems: false).isEmpty)
    }

    /// 長押しメニューの項目は、そのボタンを配置しているときだけ除外する。
    @Test func longPressItemsAreRemovedOnlyForShownButtons() {
        let elements = PostActionBarItem.defaultLayout.elements.map { element -> MenuLayout<PostActionBarItem>.Element in
            guard case .item(let item, _) = element else { return element }
            return .item(item, isVisible: item == .status(.favourite))
        }
        let layout = MenuLayout(defaultElements: elements)
        #expect(layout.itemsRemovedFromMenu(barItems: false, longPressItems: true) == [.favouritedBy])
    }

    /// 投稿のメニューから項目を除くのは、アクションバーを出している投稿だけ。並べたボタンの項目と、その長押しの項目のどちらを除くかは、別々の設定で決まる。
    @Test(arguments: [true, false], [true, false])
    func statusMenuOmitsActionBarItems(showsItems: Bool, showsLongPressItems: Bool) {
        let settings = AppSettings(defaults: TestScratch.defaults("PostActionBarStatusMenu"))
        settings.statusMenuLayout = MenuFixture.status
        settings.showsActionBarItemsInMenu = showsItems
        settings.showsActionBarLongPressItemsInMenu = showsLongPressItems
        func items(_ groups: MenuLayout<StatusMenuItem>.Groups) -> Set<StatusMenuItem> {
            Set((groups.main + groups.more).flatMap(\.items))
        }
        let all = items(MenuFixture.status.groups)
        let barItems: Set<StatusMenuItem> = [.reply, .reblog, .favourite, .bookmark]
        let longPressItems: Set<StatusMenuItem> = [.quote, .quotedBy, .rebloggedBy, .favouritedBy]
        #expect(all.isSuperset(of: barItems.union(longPressItems)))

        #expect(items(settings.statusMenuGroups(showsActionBar: false)) == all)
        let removed = (showsItems ? [] : barItems).union(showsLongPressItems ? [] : longPressItems)
        #expect(items(settings.statusMenuGroups(showsActionBar: true)) == all.subtracting(removed))
    }

    /// 既定ではアクションバーの項目も長押しメニューの項目もメニューに出さない。変更した値は保存する。
    @Test func persistsMenuRemovalSettings() {
        let defaults = TestScratch.defaults("PostActionBarMenuRemoval")
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.showsActionBarItemsInMenu)
        #expect(!settings.showsActionBarLongPressItemsInMenu)
        settings.showsActionBarItemsInMenu = true
        settings.showsActionBarLongPressItemsInMenu = true
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.showsActionBarItemsInMenu)
        #expect(reloaded.showsActionBarLongPressItemsInMenu)
    }

    /// リフレッシュを無効にしたハッシュタグ操作でメニューを組み立てても、再読み込みは走らない。ミュート項目は通常どおり表示する。
    @Test func hashtagActionsWithoutRefreshDoNotRefresh() {
        var refreshes = 0
        let actions = HashtagMenuActions(
            mute: HashtagMuteActions(known: { _ in false }, refresh: { refreshes += 1 }, load: { _ in false }, mute: { _, _ in }, unmute: { _ in }),
            follow: HashtagToggleActions(known: { _ in false }, refresh: { refreshes += 1 }, load: { _ in false }, turnOn: { _ in }, turnOff: { _ in }),
            feature: HashtagToggleActions(known: { _ in false }, refresh: { refreshes += 1 }, load: { _ in false }, turnOn: { _ in }, turnOff: { _ in })
        )
        let account = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil)
        let tree = HashtagMenuTree(name: "cat", url: nil, account: account, linkBrowser: .inApp, actions: actions.withoutRefresh)
        let titles = tree.submenu(groups: HashtagMenuItem.defaultLayout.groups)?.flattenedChildren.map(\.title) ?? []
        #expect(refreshes == 0)
        #expect(!titles.isEmpty)
        _ = HashtagMenuTree(name: "cat", url: nil, account: account, linkBrowser: .inApp, actions: actions).submenu(groups: HashtagMenuItem.defaultLayout.groups)
        #expect(refreshes > 0)
    }

    @Test func longPressItems() {
        #expect(PostActionBarItem.status(.reblog).longPressItems == [.reblogWithVisibility, .quote, .rebloggedBy, .quotedBy])
        #expect(PostActionBarItem.status(.favourite).longPressItems == [.favouritedBy])
        #expect(PostActionBarItem.status(.reply).longPressItems.isEmpty)
        #expect(PostActionBarItem.menu.longPressItems.isEmpty)
    }

    @Test func marksUnavailableItems() {
        let status = Status.fixture()
        let buttons = PostActionBarButton.buttons(for: status, items: [.status(.reblog), .status(.edit), .menu], showsCounts: true) { $0 == .reblog }
        #expect(buttons.map(\.isAvailable) == [true, false, true])
    }
}

private extension Status {
    static func fixture(favourited: Bool = false, reblogged: Bool = false, bookmarked: Bool = false, favouritesCount: Int = 0, reblogsCount: Int = 0, repliesCount: Int = 0) -> Status {
        let account = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil, url: URL(string: "https://example.social/@alice"))
        return Status(
            id: "100",
            createdAt: Date(timeIntervalSince1970: 100),
            account: account,
            content: "<p>こんにちは</p>",
            spoilerText: "",
            url: nil,
            favourited: favourited,
            reblogged: reblogged,
            bookmarked: bookmarked,
            favouritesCount: favouritesCount,
            reblogsCount: reblogsCount,
            repliesCount: repliesCount
        )
    }
}
