import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

@Suite(.scratch, .failureState)
@MainActor
struct PostLayoutTreeListTests {
    /// リストに並ぶ行の数。コンテナの子と、インラインの子を持つテキストコンテナの子を並べる。インラインの子を持たないテキストコンテナは閉じた状態から始める。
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

    /// ツリーのコンテナとパーツを展開状態で1行ずつ並べ、未配置のパーツとスペースは最後のセクションに並べる。
    @Test func listsEveryNodeAndUnplacedParts() throws {
        let tree = PostLayoutTree(.compact)
        let (window, _, list) = try laidOut(tree)
        defer { window.isHidden = true }
        #expect(list.numberOfItems(inSection: 0) == Self.nodeCount(tree.root))
        #expect(list.numberOfItems(inSection: 1) == tree.unplacedParts.count + 1)
        #expect(tree.unplacedParts == [.spoilerText, .attachmentSymbols, .actionBar])
    }

    /// ツリーが変わったら並べ直す。パーツを外すとツリーのセクションから消え、未配置パーツのセクションに出る。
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

    /// トップ画面では、配置済みパーツの行だけをツリー順に並べ、未配置パーツは並べない。その下のエクスポート・インポートのセクションの先頭に、レイアウト画面を開く行を置く。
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
        let layout = try #require(titles.firstIndex { $0.contains(PostLayoutEditorTexts.title) })
        #expect(titles[layout] == [PostLayoutEditorTexts.title])
        let indexPath = IndexPath(item: 0, section: layout + 1)
        controller.collectionView(list, didSelectItemAt: indexPath)
        #expect(opensLayout)
    }

    /// レイアウト画面で閉じたテキストコンテナの子も、トップ画面ではツリー順に並べる。インラインの子のテキストコンテナを閉じても、その子を外側の開いたテキストコンテナ配下に残し、後ろへずらさない。
    @Test func switchRowsKeepTreeOrderAroundACollapsedTextContainer() {
        let tree = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.body, leadingInline: [.part(.name, leadingInline: [.part(.handle)]), .part(.time)]),
        ]))))
        let rows = PostLayoutTreeViewController.switchRows(of: tree) { $0.id != .part(.name) }
        #expect(rows.map(\.id) == tree.partSwitches.map { .part($0.part) })
        #expect(rows.map(\.parent) == [nil, .part(.body), .part(.body), .part(.body)])
    }

    /// トップ画面のパーツ行のスイッチは、そのパーツの表示状態を切り替える。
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
