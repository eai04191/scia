import Foundation
import Testing
@testable import SciaCore

/// 子の「表示」のオンオフと、通常の画面のパーツのスイッチ。仕様はdocs/post-layout.mdの「表示」と「編集画面」にある。
struct PostLayoutSwitchTests {
    private static func hidden(_ child: PostLayout.Child) -> PostLayout.Child {
        var child = child
        child.isHidden = true
        return child
    }

    /// 「表示」がオフの子は、条件を満たしていても出さない。オフの間も「表示する条件」の値は持ち、ファイルにも両方を書く。
    @Test func hiddenChildIsNotShownAndKeepsItsCondition() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.name),
            Self.hidden(.part(.body, visibility: .spoilerOpened)),
        ])))
        #expect(layout.showing(spoilerOpened: true, actionBarOpened: true).parts == [.name])
        let read = try PostLayoutFile.read(PostLayoutFile.write(layout)).get()
        #expect(read == layout)
        var tree = try #require(PostLayoutTree(read).setting(isHidden: false, of: .part(.body)))
        #expect(tree.item(.part(.body))?.visibility == .spoilerOpened)
        #expect(tree.layout.showing(spoilerOpened: true, actionBarOpened: true).parts == [.name, .body])
        tree = try #require(tree.setting(isHidden: true, of: .part(.body)))
        #expect(tree.layout == layout)
    }

    /// 「表示」がオフのアクションバーは、アクションバーを開くジェスチャーと同じく、置いていないものとして「アクションバーを開く」を出す。
    @Test func hiddenActionBarOpensAsADrawer() {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.body), Self.hidden(.part(.actionBar))])))
        #expect(layout.opensActionBar)
        #expect(!layout.removingHiddenChildren.parts.contains(.actionBar))
    }

    /// 「表示」がオフの子をグリッドで空白にしても、空白は出す条件を持たない。条件を残すと、何も変わらないのに「アクションバーを開く」を出す。
    @Test func hiddenGridChildLeavesNoConditionBehind() {
        let layout = PostLayout(root: .grid(PostLayout.Grid(columns: [.fill], children: [
            .part(.actionBar),
            Self.hidden(.part(.body, visibility: .actionBarOpened)),
        ])))
        #expect(layout.showing(spoilerOpened: true, actionBarOpened: false) == layout.showing(spoilerOpened: true, actionBarOpened: true))
        #expect(!layout.opensActionBar)
    }

    /// 通常の画面には、コンテナをすべて展開したツリーの順にパーツの行だけを並べる。オフのコンテナ内のパーツはオフとして表示し、オフのパーツ内のインライン要素は自身の値を保ったまま無効にする。
    @Test func switchesFollowTheTreeOrder() {
        var body = PostLayout.Child.part(.body, leadingInline: [.part(.translationMark)])
        body.isHidden = true
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            Self.hidden(.stack(.horizontal, [.part(.name), Self.hidden(.part(.handle))])),
            .part(.time),
            body,
        ])))
        let switches = PostLayoutTree(layout).partSwitches
        #expect(switches.map(\.part) == [.name, .handle, .time, .body, .translationMark])
        #expect(switches.map(\.isOn) == [false, false, true, false, true])
        #expect(switches.map(\.isEnabled) == [true, true, true, true, false])
    }

    /// オフのコンテナの中のパーツPをオンにすると、最も外側のオフの親からPの親までをオンにし、それぞれの中でPへ続かない子をオフにする。新しくオンになるのはPだけ。
    @Test func showingAPartInsideHiddenBoxesShowsOnlyThatPart() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            Self.hidden(.stack(.vertical, [
                .stack(.horizontal, [.part(.name), .part(.handle)]),
                .part(.time),
            ])),
            .part(.body),
        ])))
        let tree = PostLayoutTree(layout)
        let before = Dictionary(uniqueKeysWithValues: tree.partSwitches.map { ($0.part, $0.isOn) })
        let shown = try #require(tree.showing(.name))
        let after = Dictionary(uniqueKeysWithValues: shown.partSwitches.map { ($0.part, $0.isOn) })
        #expect(after.filter { $0.value && before[$0.key] != true }.keys.sorted { $0.rawValue < $1.rawValue } == [.name])
        #expect(shown.layout.showing(spoilerOpened: true, actionBarOpened: true).parts == [.name, .body])
        #expect(shown.item(.part(.handle))?.isHidden == true)
        #expect(shown.item(.part(.time))?.isHidden == true)
    }

    /// 親にオフのものがなければ、Pだけをオンにし、ほかの子は変えない。
    @Test func showingAPartWithVisibleParentsChangesOnlyThatPart() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .stack(.horizontal, [Self.hidden(.part(.name)), .part(.handle)]),
            Self.hidden(.part(.time)),
        ])))
        let shown = try #require(PostLayoutTree(layout).showing(.name))
        #expect(shown.partSwitches.map(\.isOn) == [true, true, false])
    }

    /// オフの部品の中のインラインの子は、オンにできない。
    @Test func inlineChildOfAHiddenPartCannotBeShown() {
        var body = PostLayout.Child.part(.body, leadingInline: [Self.hidden(.part(.translationMark))])
        body.isHidden = true
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [body]))))
        #expect(tree.showing(.translationMark) == nil)
    }

    /// オフのコンテナを解除しても、中の子は出ないまま。
    @Test func unwrappingAHiddenBoxHidesItsChildren() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            Self.hidden(.stack(.horizontal, [.part(.name), .part(.handle)])),
            .part(.body),
        ])))
        var tree = PostLayoutTree(layout)
        let box = try #require(tree.location(of: .part(.name))?.parent)
        tree = try #require(tree.unwrapping(box))
        #expect(tree.layout.showing(spoilerOpened: true, actionBarOpened: true).parts == [.body])
    }

    @Test func editModeStatusShowsHiddenOrTheCondition() {
        #expect(PostLayoutEditorTexts.status(isHidden: true, visibility: .spoilerOpened) == "非表示")
        #expect(PostLayoutEditorTexts.status(isHidden: false, visibility: .actionBarOpened) == "アクションバーを開いたとき")
        #expect(PostLayoutEditorTexts.status(isHidden: false, visibility: .always) == nil)
    }
}
