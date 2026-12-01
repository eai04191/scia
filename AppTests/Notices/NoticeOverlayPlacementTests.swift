import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 列の位置を決めない画面で、チップの列をナビゲーションバーのすぐ下に置く。決まりはdocs/notices.mdの「置き場所」にある。
@MainActor
@Suite(.serialized, .failureState)
struct NoticeOverlayPlacementTests {
    private final class RowsViewController: UITableViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        }

        override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 100 }

        override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        }
    }

    private final class GridViewController: UICollectionViewController {
        init() {
            super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: .init(appearance: .plain)))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            collectionView.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "row")
        }

        override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 100 }

        override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            collectionView.dequeueReusableCell(withReuseIdentifier: "row", for: indexPath)
        }
    }

    @MainActor
    private struct Harness {
        let window: UIWindow
        let navigation: UINavigationController
        let overlay: NoticeOverlay

        init(_ viewController: UIViewController) throws {
            let scene = try #require(
                UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
                "テストのホストアプリにウィンドウシーンがありません"
            )
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            navigation = UINavigationController(rootViewController: viewController)
            window.rootViewController = navigation
            window.makeKeyAndVisible()
            overlay = NoticeOverlay.install(in: window, center: NoticeCenter(), tuning: TuningStore(defaults: nil))
            window.layoutIfNeeded()
        }

        /// ナビゲーションバーの下端から列の上端までの間。
        var gapBelowNavigationBar: CGFloat {
            window.layoutIfNeeded()
            overlay.update()
            let bar = navigation.navigationBar.convert(navigation.navigationBar.bounds, to: window)
            return overlay.column.frame.minY - bar.maxY
        }
    }

    @Test(arguments: ["table", "collection"])
    func scrollViewScreenPutsColumnBelowNavigationBar(kind: String) throws {
        let viewController: UIViewController = kind == "table" ? RowsViewController(style: .plain) : GridViewController()
        let harness = try Harness(viewController)
        defer { harness.window.isHidden = true }
        let scrollView: UIScrollView = (viewController as? UITableViewController)?.tableView ?? (viewController as! UICollectionViewController).collectionView

        #expect(scrollView.contentOffset.y < 0)
        #expect(harness.gapBelowNavigationBar == 8)

        scrollView.contentOffset.y = 400
        #expect(harness.gapBelowNavigationBar == 8)
    }

    /// ビューがスクロールビューでない画面も、同じ位置に置く。
    @Test func plainScreenPutsColumnBelowNavigationBar() throws {
        let harness = try Harness(UIViewController())
        defer { harness.window.isHidden = true }

        #expect(harness.gapBelowNavigationBar == 8)
    }
}
