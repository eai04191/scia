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

    private func laidOut(_ tree: PostLayoutTree) throws -> (UIWindow, PostLayoutTreeViewController, UICollectionView) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 4_000)
        let controller = PostLayoutTreeViewController(tree: tree)
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        list.layoutIfNeeded()
        return (window, controller, list)
    }

    /// 木のコンテナと部品を、開いた状態で1行ずつ並べ、置いていない部品と空白は最後の節に並べる。
    @Test func listsEveryNodeAndUnplacedParts() throws {
        let tree = PostLayoutTree(.compact)
        let (window, _, list) = try laidOut(tree)
        defer { window.isHidden = true }
        #expect(list.numberOfItems(inSection: 0) == Self.nodeCount(tree.root))
        #expect(list.numberOfItems(inSection: 1) == tree.unplacedParts.count + 1)
        #expect(tree.unplacedParts == [.spoilerText, .attachmentSymbols, .actionBar])
    }

    /// 木が変わったら並べ直す。部品を外すと木の節から消え、置いていない部品の節に出る。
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
}
