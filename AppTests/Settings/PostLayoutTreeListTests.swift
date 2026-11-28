import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct PostLayoutTreeListTests {
    /// リストに並ぶ行の数。コンテナの子と、インラインの子のある文字のコンテナの子を並べる。インラインの子のない文字のコンテナは閉じた行から始める。
    private static func nodeCount(_ item: PostLayoutTree.Item) -> Int {
        let listsChildren = item.box != nil || item.isTextContainer && item.children.count > 1
        return 1 + (listsChildren ? item.children.map(nodeCount).reduce(0, +) : 0)
    }

    private func laidOut(_ tree: PostLayoutTree, mode: PostLayoutTreeViewController.Mode = .tree) throws -> (UIWindow, PostLayoutTreeViewController, UICollectionView) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 4_000)
        let controller = PostLayoutTreeViewController(tree: tree, mode: mode)
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        list.layoutIfNeeded()
        return (window, controller, list)
    }

    /// ツリーのコンテナと部品を、開いた状態で1行ずつ並べ、置いていない部品と空白は最後のセクションに並べる。
    @Test func listsEveryNodeAndUnplacedParts() throws {
        let tree = PostLayoutTree(.compact)
        let (window, _, list) = try laidOut(tree)
        defer { window.isHidden = true }
        #expect(list.numberOfItems(inSection: 0) == Self.nodeCount(tree.root))
        #expect(list.numberOfItems(inSection: 1) == tree.unplacedParts.count + 1)
        #expect(tree.unplacedParts == [.spoilerText, .attachmentSymbols, .actionBar])
    }

    /// ツリーが変わったら並べ直す。部品を外すとツリーのセクションから消え、置いていない部品のセクションに出る。
    @Test func updateFollowsTheTree() throws {
        let tree = PostLayoutTree(.standard)
        let (window, controller, list) = try laidOut(tree)
        defer { window.isHidden = true }
        let removed = try #require(tree.removing(.time))
        controller.update(removed)
        list.layoutIfNeeded()
        #expect(list.numberOfItems(inSection: 0) == Self.nodeCount(removed.root))
        #expect(list.numberOfItems(inSection: 1) == removed.unplacedParts.count + 1)
        #expect(removed.unplacedParts.contains(.time))
    }

    /// トップの画面では、置いた部品の行だけをツリーの順に並べ、置いていない部品は並べない。その下の書き出しと読み込みのセクションの最初に、レイアウトの画面を開く行を置く。
    @Test func overviewListsOnlyPlacedPartsAndOpensTheTree() throws {
        let tree = PostLayoutTree(.standard)
        let (window, controller, list) = try laidOut(tree, mode: .overview)
        defer { window.isHidden = true }
        #expect(list.numberOfItems(inSection: 0) == tree.partSwitches.count)
        var opensLayout = false
        controller.actions = PostLayoutTreeActions(openLayout: { opensLayout = true })
        let titles = (1 ..< list.numberOfSections).map { section in
            (0 ..< list.numberOfItems(inSection: section)).compactMap { item in
                ((list.cellForItem(at: IndexPath(item: item, section: section)) as? UICollectionViewListCell)?.contentConfiguration as? UIListContentConfiguration)?.text
            }
        }
        #expect(!titles.joined().contains(PostLayoutEditorTexts.unplacedSection))
        let layoutFile = try #require(titles.firstIndex { $0.contains(SettingsTexts.Appearance.exportLayout) })
        #expect(titles[layoutFile] == [PostLayoutEditorTexts.title, SettingsTexts.Appearance.exportLayout, SettingsTexts.Appearance.importLayout])
        let indexPath = IndexPath(item: 0, section: layoutFile + 1)
        controller.collectionView(list, didSelectItemAt: indexPath)
        #expect(opensLayout)
    }

    /// レイアウトの画面で閉じた文字のコンテナの子も、トップの画面ではツリーの順に並べる。インラインの子の文字のコンテナを閉じても、その子を外側の開いた文字のコンテナに残し、後ろへずらさない。
    @Test func switchRowsKeepTreeOrderAroundACollapsedTextContainer() {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.body, leadingInline: [.part(.name, leadingInline: [.part(.handle)]), .part(.time)]),
        ]))))
        let rows = PostLayoutTreeViewController.switchRows(of: tree) { $0.id != .part(.name) }
        #expect(rows.map(\.id) == tree.partSwitches.map { .part($0.part) })
        #expect(rows.map(\.parent) == [nil, .part(.body), .part(.body), .part(.body)])
    }

    /// トップの画面の部品の行のスイッチは、その部品の「表示」を変える。
    @Test func switchChangesThePartVisibility() throws {
        let tree = PostLayoutTree(.standard)
        let (window, controller, list) = try laidOut(tree, mode: .overview)
        defer { window.isHidden = true }
        var changed: PostLayoutTree?
        controller.actions = PostLayoutTreeActions(change: { changed = $0 })
        let index = try #require(tree.partSwitches.firstIndex { $0.part == .time })
        let cell = try #require(list.cellForItem(at: IndexPath(item: index, section: 0)))
        func switches(in view: UIView) -> [UISwitch] {
            (view as? UISwitch).map { [$0] } ?? view.subviews.flatMap(switches(in:))
        }
        let toggle = try #require(switches(in: cell).first)
        #expect(toggle.isOn)
        toggle.isOn = false
        toggle.sendActions(for: .valueChanged)
        #expect(changed?.item(.part(.time))?.isHidden == true)
    }
}
