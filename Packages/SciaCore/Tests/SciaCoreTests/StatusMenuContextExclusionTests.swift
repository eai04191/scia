import Foundation
import SciaCore
import SciaTesting
import Testing

/// 投稿のメニューの中のサブメニューから、そのUIで行えない項目を、先に除くこと。公開している入口だけで組めることも確かめるので、`@testable`を付けない。
@MainActor
@Suite(.scratch)
struct StatusMenuContextExclusionTests {
    /// 投稿の作者とハッシュタグのサブメニューから除いた項目は、メニューのどこにも出ない。
    @Test(arguments: [false, true])
    func submenusOmitItemsThatUICannotPerform(excludes: Bool) throws {
        let settings = AppSettings(defaults: TestScratch.defaults("StatusMenuContextExclusion"))
        settings.userMenuLayout = everythingShown()
        settings.hashtagMenuLayout = everythingShown()
        settings.statusMenuLayout = everythingShown()
        var context = StatusMenuContext(
            settings: settings, myAccountID: nil, capabilities: .mastodon, localReactionEmojis: [:], userActions: nil, hashtagActions: nil, otherAccounts: []
        )
        if excludes {
            context.userMenu = context.userMenu.excluding([.openInAppSafari])
            context.hashtagMenu = context.hashtagMenu.excluding([.openInAppSafari])
            context.otherAccountGroups = context.otherAccountGroups.excluding([.openInAppSafari])
            context.linkBrowser = .external
        }

        let url = try #require(URL(string: "https://example.social/@alice"))
        let alice = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil, url: url)
        let status = Status(
            id: "10", createdAt: Date(timeIntervalSince1970: 0), account: alice, content: "<p>こんにちは</p>", spoilerText: "", url: url, tags: [SciaCore.Tag(name: "scia", url: url)]
        )
        let tree = StatusMenuTree(status: status, notification: nil, now: Date(timeIntervalSince1970: 0), context: context) { _ in nil }
        let submenus = MenuLayout<StatusMenuItem>(elements: StatusMenuItem.allCases.map { .item($0, isVisible: $0 == .author || $0 == .hashtags) } + [.more])
        let menu = try #require(tree.open(groups: submenus.groups, includesFollowRequest: true))
        #expect(titles(in: menu).filter { $0 == UserMenuItem.openInAppSafari.title }.count == (excludes ? 0 : 2))
        #expect((context.otherAccountGroups.main + context.otherAccountGroups.more).contains { $0.items.contains(.openInAppSafari) } == !excludes)
    }

    private func everythingShown<Item: MenuItemKind>() -> MenuLayout<Item> {
        MenuLayout(elements: Item.allCases.map { .item($0, isVisible: true) } + [.more])
    }

    private func titles(in node: MenuNode<StatusMenuCommand>) -> [String] {
        [node.title] + node.children.flatMap(titles)
    }
}
