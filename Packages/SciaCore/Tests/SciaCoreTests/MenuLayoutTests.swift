import Foundation
import Testing
import SciaTesting
@testable import SciaCore

/// 既定で「その他」のすぐ後ろにある項目を持つ、テスト用のメニュー。
private enum TestMenuItem: String, MenuItemKind {
    case a
    case b
    case c
    case hiddenByDefault
    case delete

    static let defaultLayout = MenuLayout<TestMenuItem>(defaultElements: [
        .item(.a, isVisible: true),
        .item(.b, isVisible: true),
        .separator,
        .item(.c, isVisible: true),
        .item(.hiddenByDefault, isVisible: false),
        .more,
        .item(.delete, isVisible: true),
    ])
}

/// 既定で区切り線に挟まれた、1つだけのグループの項目を持つ、テスト用のメニュー。
private enum SoloMenuItem: String, MenuItemKind {
    case a
    case solo
    case b
    case c

    static let defaultLayout = MenuLayout<SoloMenuItem>(defaultElements: [
        .item(.a, isVisible: true),
        .separator,
        .item(.solo, isVisible: true),
        .separator,
        .item(.b, isVisible: true),
        .more,
        .item(.c, isVisible: true),
    ])
}

@Suite(.scratch)
@MainActor
struct MenuLayoutTests {
    private func makeDefaults() throws -> UserDefaults {
        let defaults = TestScratch.defaults("MenuLayoutTests")
        return defaults
    }

    @Test func groupsSplitBySeparatorAndMore() {
        let groups = TestMenuItem.defaultLayout.groups

        #expect(groups.main.map(\.items) == [[.a, .b], [.c]])
        #expect(groups.more.map(\.items) == [[.delete]])
    }

    /// 出す場所で除いた項目は、グループから外し、空になったグループは出さない。ほかの項目の並びは変えない。
    @Test func excludingDropsItemsAndEmptyGroups() {
        let groups = TestMenuItem.defaultLayout.groups.excluding([.c, .b])

        #expect(groups.main.map(\.items) == [[.a]])
        #expect(groups.more.map(\.items) == [[.delete]])
    }

    /// 除いたせいで「その他」の外が空になったら、「その他」の中身をそのまま並べる。除く前から外が空なら、「その他」に残す。
    @Test func excludingLiftsMoreWhenMainBecomesEmpty() {
        let groups = TestMenuItem.defaultLayout.groups

        let lifted = groups.excluding([.a, .b, .c])
        #expect(lifted.main.map(\.items) == [[.delete]])
        #expect(lifted.more.isEmpty)

        let kept = MenuLayout<TestMenuItem>.Groups(main: [], more: [.init([.a, .delete])]).excluding([.a])
        #expect(kept.main.isEmpty)
        #expect(kept.more.map(\.items) == [[.delete]])
    }

    /// 非表示の項目を除いた結果、空になったグループは出さない。区切り線が続いても空のグループを作らない。
    @Test func emptyGroupsAreDropped() {
        let layout = MenuLayout<TestMenuItem>(elements: [
            .separator,
            .item(.a, isVisible: false),
            .separator,
            .separator,
            .item(.b, isVisible: true),
            .item(.c, isVisible: true),
            .item(.hiddenByDefault, isVisible: false),
            .more,
            .item(.delete, isVisible: false),
        ])

        #expect(layout.groups.main.map(\.items) == [[.b, .c]])
        #expect(layout.groups.more.map(\.items) == [])
    }

    /// 横並びの区切り線は、並びの先頭や「その他」の境目のすぐ下でも、その下のグループを横に並べる。次の区切り線で横並びは終わる。
    @Test func rowSeparatorMakesFollowingGroupARow() {
        let layout = MenuLayout<TestMenuItem>(elements: [
            .rowSeparator(.medium),
            .item(.a, isVisible: true),
            .item(.b, isVisible: true),
            .separator,
            .item(.c, isVisible: true),
            .item(.hiddenByDefault, isVisible: false),
            .more,
            .rowSeparator(.small),
            .item(.delete, isVisible: true),
        ])

        #expect(layout.groups.main == [.init([.a, .b], row: .medium), .init([.c])])
        #expect(layout.groups.more == [.init([.delete], row: .small)])
    }

    /// 中身がすべて非表示の横並びのグループは出さず、横並びを次のグループに持ち越さない。
    @Test func emptyRowGroupDoesNotCarryOver() {
        let layout = MenuLayout<TestMenuItem>(elements: [
            .item(.a, isVisible: true),
            .rowSeparator(.medium),
            .item(.b, isVisible: false),
            .separator,
            .item(.c, isVisible: true),
            .item(.hiddenByDefault, isVisible: false),
            .more,
            .item(.delete, isVisible: true),
        ])

        #expect(layout.groups.main == [.init([.a]), .init([.c])])
    }

    /// ほかの対象のメニューの中のサブメニューでは、タップと長押しに割り当てた項目を、隠していても並びの位置に出す。メニューを開くは項目ではないので何も足さない。
    @Test func submenuGroupsRevealAssignedItemsInPlace() {
        let layout = MenuLayout<TestMenuItem>(elements: [
            .item(.a, isVisible: false),
            .item(.b, isVisible: true),
            .separator,
            .item(.c, isVisible: true),
            .item(.hiddenByDefault, isVisible: false),
            .more,
            .item(.delete, isVisible: true),
        ])

        let groups = layout.submenuGroups(actions: ObjectActions(tap: .item(.hiddenByDefault), longPress: .item(.a)))

        #expect(groups.main.map(\.items) == [[.a, .b], [.c, .hiddenByDefault]])
        #expect(groups.more.map(\.items) == [[.delete]])
        #expect(layout.submenuGroups(actions: ObjectActions(tap: .menu, longPress: .menu)) == layout.groups)
    }

    /// 表示にしている項目を割り当てていても、二重に出さない。
    @Test func submenuGroupsDoNotDuplicateVisibleItems() {
        let groups = TestMenuItem.defaultLayout.submenuGroups(actions: ObjectActions(tap: .item(.b), longPress: .item(.b)))

        #expect(groups == TestMenuItem.defaultLayout.groups)
    }

    /// アイコンだけの横並びは`row:small`で保存し、前からある`row`はアイコンと名前の横並びとして読む。知らない大きさは、新しいバージョンが足したものとして保存した形のまま持つ。
    @Test func rowSeparatorTokensKeepSize() {
        let layout = MenuLayout<TestMenuItem>(elements: [.rowSeparator(.small), .item(.a, isVisible: true), .rowSeparator(.medium), .item(.b, isVisible: true)])

        #expect(layout.tokens.filter { $0.hasPrefix("row") } == ["row:small", "row"])
        #expect(MenuLayout<TestMenuItem>(tokens: layout.tokens) == layout)
        #expect(MenuLayout<TestMenuItem>.element(from: "row:huge") == .unavailable("row:huge"))
    }

    @Test func tokensRoundTripIncludingHiddenItemsAndSeparators() {
        let layout = MenuLayout<TestMenuItem>(elements: [
            .rowSeparator(.medium),
            .item(.delete, isVisible: true),
            .separator,
            .item(.c, isVisible: false),
            .more,
            .item(.a, isVisible: true),
            .separator,
            .item(.b, isVisible: true),
            .item(.hiddenByDefault, isVisible: true),
        ])

        #expect(MenuLayout<TestMenuItem>(tokens: layout.tokens) == layout)
    }

    /// 新しい項目は、既定で直前にある項目の、保存した並びでの位置の後ろに入る。動かした項目についていく。
    /// 既定ですぐ後ろにある区切り線も入れる。
    @Test func newItemFollowsItsDefaultPredecessor() {
        let saved = ["item:c", "separator", "item:a", "hidden:hiddenByDefault", "more", "item:delete"]

        let layout = MenuLayout<TestMenuItem>(tokens: saved)

        #expect(layout.elements == [
            .item(.c, isVisible: true),
            .separator,
            .item(.a, isVisible: true),
            .item(.b, isVisible: true),
            .separator,
            .item(.hiddenByDefault, isVisible: false),
            .more,
            .item(.delete, isVisible: true),
        ])
    }

    /// 区切り線は目印にしない。既定で区切り線の直後にある項目は、その前の項目の後ろに、既定と同じく区切り線を挟んで入る。
    @Test func separatorsAreNotAnchors() {
        let layout = MenuLayout<TestMenuItem>(tokens: ["item:b", "item:a", "separator", "hidden:hiddenByDefault", "more", "item:delete"])

        #expect(layout.elements.prefix(4) == [.item(.b, isVisible: true), .separator, .item(.c, isVisible: true), .item(.a, isVisible: true)])
    }

    /// 既定で区切り線に挟まれた1つだけのグループの項目は、保存した並びでも前後の区切り線と一緒に入り、1つだけのグループになる。
    @Test func newItemBringsSurroundingSeparators() {
        let layout = MenuLayout<SoloMenuItem>(tokens: ["item:a", "item:b", "more", "item:c"])

        #expect(layout.elements == [
            .item(.a, isVisible: true),
            .separator,
            .item(.solo, isVisible: true),
            .separator,
            .item(.b, isVisible: true),
            .more,
            .item(.c, isVisible: true),
        ])
    }

    /// 差し込む位置のすぐ後ろが区切り線なら、区切り線を足さずにその後ろのグループに入れ、すでにある区切り線と並べない。
    @Test func newItemReusesExistingSeparator() {
        let layout = MenuLayout<SoloMenuItem>(tokens: ["item:a", "separator", "item:b", "more", "item:c"])

        #expect(layout.elements == [
            .item(.a, isVisible: true),
            .separator,
            .item(.solo, isVisible: true),
            .separator,
            .item(.b, isVisible: true),
            .more,
            .item(.c, isVisible: true),
        ])
    }

    /// 並びの先頭、「その他」の境目、並びの終わりと接する側には、区切り線を足さない。
    @Test func newItemDoesNotAddSeparatorsAtEdges() {
        let atTop = MenuLayout<SoloMenuItem>(tokens: ["item:solo", "item:b", "more", "item:c"])
        #expect(atTop.elements.first == .item(.a, isVisible: true))

        let beforeMore = MenuLayout<SoloMenuItem>(tokens: ["item:b", "item:a", "more", "item:c"])
        #expect(beforeMore.elements == [
            .item(.b, isVisible: true),
            .item(.a, isVisible: true),
            .separator,
            .item(.solo, isVisible: true),
            .more,
            .item(.c, isVisible: true),
        ])
    }

    /// 既定で区切り線の両側にある2つの新しい項目は、区切り線を1本だけ挟んで並ぶ。
    @Test func consecutiveNewItemsShareOneSeparator() {
        let layout = MenuLayout<TestMenuItem>(tokens: ["item:a", "hidden:hiddenByDefault", "more", "item:delete"])

        #expect(layout.elements == [
            .item(.a, isVisible: true),
            .item(.b, isVisible: true),
            .separator,
            .item(.c, isVisible: true),
            .item(.hiddenByDefault, isVisible: false),
            .more,
            .item(.delete, isVisible: true),
        ])
    }

    /// 既定で「その他」のすぐ後ろにある項目は、保存した並びでも「その他」の中の先頭に入る。
    @Test func newItemAfterMoreGoesIntoMore() {
        let layout = MenuLayout<TestMenuItem>(tokens: ["item:a", "more", "item:b", "item:c", "hidden:hiddenByDefault"])

        #expect(layout.groups.main.map(\.items) == [[.a]])
        #expect(layout.groups.more.map(\.items) == [[.delete, .b, .c]])
    }

    /// 新しい項目の表示は、項目ごとの既定に従う。
    @Test func newItemTakesDefaultVisibility() {
        let layout = MenuLayout<TestMenuItem>(tokens: ["item:a", "item:b", "item:c", "more", "item:delete"])

        #expect(layout.elements.contains(.item(.hiddenByDefault, isVisible: false)))
    }

    /// 知らないトークンは、新しいバージョンが足した項目や区切りとして、位置ごと持ってメニューには出さない（docs/settings-storage.md）。
    /// 重なった項目は先に出たほうを残す。
    @Test func unknownTokensStayInPlaceAndDuplicatesAreDropped() {
        let layout = MenuLayout<TestMenuItem>(tokens: ["item:a", "item:added", "bogus", "hidden:a", "item:b", "item:c", "hidden:hiddenByDefault", "more", "more", "item:delete"])

        #expect(layout.tokens == ["item:a", "item:added", "bogus", "item:b", "item:c", "hidden:hiddenByDefault", "more", "item:delete"])
        #expect(layout.groups == TestMenuItem.defaultLayout.withoutSeparators.groups)
    }

    /// 知っている項目を並べ替えても、知らないトークンは並びの中の位置のまま残る。
    @Test func reorderingKeepsUnknownTokens() {
        var elements = MenuLayout<TestMenuItem>(tokens: ["item:a", "item:added", "item:b", "item:c", "hidden:hiddenByDefault", "more", "item:delete"]).elements
        elements.swapAt(0, 2)

        let reordered = MenuLayout<TestMenuItem>(elements: elements)

        #expect(reordered.tokens == ["item:b", "item:added", "item:a", "item:c", "hidden:hiddenByDefault", "more", "item:delete"])
    }

    /// 既定の並びで先頭の項目が足りなければ、並びの先頭に入る。
    @Test func missingFirstItemGoesToTop() {
        let layout = MenuLayout<TestMenuItem>(tokens: ["item:b", "item:c", "hidden:hiddenByDefault", "more", "item:delete"])

        #expect(layout.elements.first == .item(.a, isVisible: true))
    }

    /// 関係で中身が変わる項目を1つでも出していれば、メニューを開いたときに関係を読む。「その他」の中にあっても読む。
    /// 通報だけなら、自分かどうかはIDで決まるので読まない。
    @Test func userMenuNeedsRelationshipOnlyWithRelationDependentItems() {
        func layout(_ tokens: [String]) -> MenuLayout<UserMenuItem>.Groups {
            MenuLayout<UserMenuItem>(elements: MenuLayout<UserMenuItem>(tokens: tokens).elements.map { element in
                guard case .item(let item, _) = element else { return element }
                return .item(item, isVisible: tokens.contains("item:\(item.rawValue)"))
            }).groups
        }

        #expect(MenuFixture.user.groups.needsRelationship)
        #expect(layout(["item:profile", "more", "item:mute"]).needsRelationship)
        #expect(!layout(["item:profile", "item:copyLink", "more", "item:report"]).needsRelationship)
    }

    @Test func appSettingsPersistsMenuLayouts() throws {
        let defaults = try makeDefaults()
        #expect(AppSettings(defaults: defaults).statusMenuLayout == StatusMenuItem.defaultLayout)

        let changed = MenuLayout<StatusMenuItem>(elements: [.item(.share, isVisible: true), .more, .item(.reply, isVisible: false)])
        AppSettings(defaults: defaults).statusMenuLayout = changed

        let restored = AppSettings(defaults: defaults).statusMenuLayout
        #expect(restored == changed)
    }

    @Test func appSettingsPersistsMediaMenuLayout() throws {
        let defaults = try makeDefaults()
        #expect(AppSettings(defaults: defaults).mediaMenuLayout == MediaMenuItem.defaultLayout)

        let media = MenuLayout<MediaMenuItem>(elements: [.item(.saveToPhotos, isVisible: true), .more, .item(.open, isVisible: false)])
        AppSettings(defaults: defaults).mediaMenuLayout = media

        #expect(AppSettings(defaults: defaults).mediaMenuLayout == media)
    }

    @Test func appSettingsPersistsLinkAndHashtagMenuLayouts() throws {
        let defaults = try makeDefaults()
        #expect(AppSettings(defaults: defaults).linkMenuLayout == LinkMenuItem.defaultLayout)
        #expect(AppSettings(defaults: defaults).hashtagMenuLayout == HashtagMenuItem.defaultLayout)

        let link = MenuLayout<LinkMenuItem>(elements: [.item(.share, isVisible: true), .more, .item(.openInBrowser, isVisible: false)])
        let hashtag = MenuLayout<HashtagMenuItem>(elements: [.item(.copyLink, isVisible: true), .separator, .item(.openInBrowser, isVisible: false), .more])
        let settings = AppSettings(defaults: defaults)
        settings.linkMenuLayout = link
        settings.hashtagMenuLayout = hashtag

        let restored = AppSettings(defaults: defaults)
        #expect(restored.linkMenuLayout == link)
        #expect(restored.hashtagMenuLayout == hashtag)
    }

    @Test func appSettingsPersistsReactionMenuLayoutAndActions() throws {
        let defaults = try makeDefaults()
        #expect(AppSettings(defaults: defaults).reactionMenuLayout == ReactionMenuItem.defaultLayout)

        let layout = MenuLayout<ReactionMenuItem>(elements: [.item(.reactedBy, isVisible: true), .more, .item(.toggle, isVisible: false), .item(.open, isVisible: true), .item(.customize, isVisible: true)])
        let actions = ObjectActions<ReactionMenuItem>(tap: .item(.reactedBy), longPress: .item(.toggle))
        let settings = AppSettings(defaults: defaults)
        settings.reactionMenuLayout = layout
        settings.reactionActions = actions

        let restored = AppSettings(defaults: defaults)
        #expect(restored.reactionMenuLayout == layout)
        #expect(restored.reactionActions == actions)
    }

    @Test func appSettingsPersistsProfileTextMenuLayout() throws {
        let defaults = try makeDefaults()
        #expect(AppSettings(defaults: defaults).profileTextMenuLayout == ProfileTextMenuItem.defaultLayout)

        let layout = MenuLayout<ProfileTextMenuItem>(elements: [.item(.customEmojis, isVisible: true), .separator, .item(.copyText, isVisible: false), .more])
        AppSettings(defaults: defaults).profileTextMenuLayout = layout

        #expect(AppSettings(defaults: defaults).profileTextMenuLayout == layout)
    }

    @Test func appSettingsPersistsExternalPostMenuLayout() throws {
        let defaults = try makeDefaults()
        #expect(AppSettings(defaults: defaults).externalPostMenuLayout == ExternalPostMenuItem.defaultLayout)

        let layout = MenuLayout<ExternalPostMenuItem>(elements: [.item(.systemTranslate, isVisible: true), .separator, .item(.share, isVisible: false), .more])
        AppSettings(defaults: defaults).externalPostMenuLayout = layout

        #expect(AppSettings(defaults: defaults).externalPostMenuLayout == layout)
    }
}

private extension MenuLayout where Item == TestMenuItem {
    /// 既定の並びから区切り線を除いたもの。
    var withoutSeparators: MenuLayout<TestMenuItem> {
        MenuLayout(elements: elements.filter { $0 != .separator })
    }
}
