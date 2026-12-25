import SciaTesting
import Testing
@testable import SciaCore

/// 割り当てた操作を選択したときに、することと、行えないときの扱い。決まりはdocs/object-actions.mdの「項目を行う」にある。
@Suite(.scratch)
@MainActor
struct ObjectActionResponseTests {
    /// 比べられる形にした結果。
    private enum Result: Equatable {
        case primary, objectMenu, toggleActionBar, nothing
        case perform(Int)
        case submenu(String)
        case menu([String])
        case unavailable(String)
    }

    private func result(
        _ action: ObjectAction<StatusMenuItem>,
        from source: ObjectActionSource,
        primaryIsAvailable: Bool = true,
        actionBar: ActionBarOpening = .toggles,
        menu: MenuNode<Int>? = nil
    ) -> Result {
        let response = ObjectActionResponse(to: action, from: source, primaryIsAvailable: primaryIsAvailable, actionBar: actionBar) { _ in menu }
        return switch response {
        case .primary: .primary
        case .perform(let command): .perform(command)
        case .submenu(let node): .submenu(node.title)
        case .menu(let nodes): .menu(nodes.map(\.title))
        case .objectMenu: .objectMenu
        case .toggleActionBar: .toggleActionBar
        case .unavailable(let notice): .unavailable(notice.title)
        case .nothing: .nothing
        }
    }

    private func unavailable(_ title: String) -> Result {
        .unavailable(Notice.objectActionUnavailable(itemTitle: title, reason: nil).title)
    }

    /// 行える操作は、どこから選択しても同じに行う。
    @Test(arguments: ObjectActionSource.allCases)
    func availableActionsDoTheSameEverywhere(source: ObjectActionSource) {
        #expect(result(.menu, from: source) == .objectMenu)
        #expect(result(.item(.openThread), from: source) == .primary)
        #expect(result(.actionBar, from: source) == .toggleActionBar)
        #expect(result(.item(.favourite), from: source, menu: .group([.action("お気に入り", 1)])) == .perform(1))
        #expect(result(.item(.author), from: source, menu: .group([.submenu("投稿したユーザー", [.action("プロフィール", 1)])])) == .submenu("投稿したユーザー"))
        #expect(result(.item(.mentionedUsers), from: source, menu: .group([.action("alice", 1), .action("bob", 2)])) == .menu(["alice", "bob"]))
    }

    /// 今行えない主な操作は、タップでは何も伝えない。既定のタップで選択するたびにチップが出るため。ボタンでは行えないことを伝え、長押しではふだんのメニューを出す。
    @Test func unavailablePrimaryDependsOnSource() {
        let results = ObjectActionSource.allCases.map { result(.item(.openThread), from: $0, primaryIsAvailable: false) }
        let told = unavailable(StatusMenuItem.openThread.title)
        #expect(results == [.nothing, .objectMenu, told, told])
    }

    /// ほかの項目を行えなければ、タップでも伝える。無効の理由があれば、それを伝える。
    @Test func unavailableItemTellsWhy() {
        let missing = ObjectActionSource.allCases.map { result(.item(.edit), from: $0) }
        let told = unavailable(StatusMenuItem.edit.title)
        #expect(missing == [told, .objectMenu, told, told])

        let disabled = ObjectActionSource.allCases.map { result(.item(.reblog), from: $0, menu: .group([.action("ブースト", subtitle: "フォロワー限定", nil)])) }
        #expect(disabled == [.unavailable("フォロワー限定"), .objectMenu, .unavailable("フォロワー限定"), .unavailable("フォロワー限定")])
    }

    /// 開いても見え方が変わらない投稿では、「アクションバーを開く」のタップは何もせず、長押しではふだんのメニューを出す。
    @Test func openingUnchangedActionBarDependsOnSource() {
        #expect(result(.actionBar, from: .tap, actionBar: .unchanged) == .nothing)
        #expect(result(.actionBar, from: .longPress, actionBar: .unchanged) == .objectMenu)
        // アクションバーを出さない対象では、ほかの行えない項目と同じ。
        #expect(result(.actionBar, from: .tap, actionBar: .unsupported) == unavailable(ObjectAction<StatusMenuItem>.openActionBarTitle))
        #expect(result(.actionBar, from: .longPress, actionBar: .unsupported) == .objectMenu)
    }

    /// 既定の操作を今行えない行だけを、選択できないままにする。
    @Test func onlyUnavailablePrimaryIgnoresTap() {
        let standard = ObjectActions<StatusMenuItem>.standard
        #expect(standard.acceptsTap(primaryIsAvailable: true))
        #expect(!standard.acceptsTap(primaryIsAvailable: false))
        #expect(ObjectActions<StatusMenuItem>(tap: .menu, longPress: .item(.openThread)).acceptsTap(primaryIsAvailable: false))
    }

    /// アクションバーを開くと変わるかは、投稿の行を組むレイアウトで決める。スレッドで開いた投稿は、選んだレイアウトと違うレイアウトで組むことがある。
    @Test func actionBarOpeningFollowsLayoutOfRow() {
        let settings = AppSettings(defaults: TestScratch.defaults("ObjectActionResponseTests"))
        settings.postLayout = .compact
        settings.appearance.revealsAllPartsInThread = true
        #expect(settings.actionBarOpening(isThreadFocus: false) == .toggles)
        #expect(settings.actionBarOpening(isThreadFocus: true) == .unchanged)

        settings.appearance.revealsAllPartsInThread = false
        #expect(settings.actionBarOpening(isThreadFocus: true) == .toggles)

        settings.postLayout = .standard
        #expect(settings.actionBarOpening(isThreadFocus: false) == .unchanged)
    }
}
