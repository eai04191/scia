import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// TimelineViewControllerを実際のウィンドウに載せ、セルの画面上の位置を測るためのハーネス。
@MainActor
final class TimelineHarness {
    let viewController: TimelineViewController
    /// アプリの設定に触れないよう、保存しないチューニングを使う。
    let tuning = TuningStore(defaults: nil)
    /// アプリの設定に触れないよう、テストごとの保存先を使う。
    let settings: AppSettings
    /// アプリ全体のアプリ内通知と、ウインドウに重ねたチップの列。
    let notices: NoticeCenter
    let overlay: NoticeOverlay
    /// 数秒で消えるチップの時計。実際の時間では進まないので、負荷で確かめる前にチップが消えることはない。消えるところを確かめるテストが進める。
    let noticeClock = TestClock()
    let window: UIWindow
    /// アプリのタブと同じく、タイムラインをプッシュしたナビゲーション。投稿欄のカプセルなどが覆う下端を、ここからタイムラインに渡す。
    let navigation: ContentNavigationController
    /// 最上部へスプリングで動かすときのコマ。実際の時間では進まず、テストが送った分だけ進む。
    let frames = ManualFrameSource()

    /// - Parameter headerView: プロフィールのように、タイムラインの頭に置くビュー。
    /// - Parameter prepare: ウィンドウに載せる前にタイムラインへ行う準備。スレッドのように、画面に出るときに位置を決めるタイムラインに使う。
    init(
        size: CGSize = CGSize(width: 393, height: 852),
        mediaImages: MediaImageStore<UIImage> = .offline,
        emojiImages: EmojiImageStore<UIImage> = .offline,
        avatarImages: AvatarImageStore<UIImage> = .offline,
        headerView: UIView? = nil,
        notices: NoticeCenter = NoticeCenter(),
        crashGuard: PostCrashGuard = AppDependencies.postCrashGuard,
        prepare: ((TimelineViewController) -> Void)? = nil
    ) throws {
        let defaults = TestScratch.defaults("TimelineHarness")
        settings = AppSettings(defaults: defaults)
        settings.useMenuFixtures()
        viewController = TimelineViewController(settings: settings, refresh: { nil }, tuning: tuning, emojiImages: emojiImages, mediaImages: mediaImages, avatarImages: avatarImages, crashGuard: crashGuard)
        viewController.headerView = headerView
        viewController.notices = notices
        viewController.frameSource = frames
        self.notices = notices
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "テストのホストアプリにウィンドウシーンがありません"
        )
        prepare?(viewController)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        navigation = ContentNavigationController(rootViewController: viewController)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        overlay = NoticeOverlay.install(in: window, center: notices, tuning: tuning)
        overlay.column.stack.clock = noticeClock
        window.layoutIfNeeded()
        frames.afterEachFrame = { [weak window] in window?.layoutIfNeeded() }
    }

    func tearDown() {
        window.isHidden = true
    }

    var collectionView: UICollectionView { viewController.collectionView }

    /// 投稿欄のカプセルやキーボードで、画面の下端から`height`だけ覆う。
    func coverBottom(_ height: CGFloat) {
        navigation.coveredBottomHeight = height
        window.layoutIfNeeded()
    }

    func setStatuses(_ statuses: [Status]) {
        viewController.setEntries(statuses.map(TimelineEntry.status), cause: .background)
    }

    /// 要素が表示領域の`position`に来るまでスクロールし、セルを確定させる。
    func scroll(to id: TimelineViewController.ItemID, at position: UICollectionView.ScrollPosition) throws {
        let index = try #require(viewController.displayedItemIDs.firstIndex(of: id), "\(id)が表示されていません")
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: IndexPath(item: index, section: 0), at: position, animated: false)
        collectionView.layoutIfNeeded()
    }

    /// 表示領域の`fraction`（0が先頭、1が末尾）の位置までスクロールし、セルを確定させる。
    func scroll(toFraction fraction: CGFloat) {
        collectionView.layoutIfNeeded()
        let inset = collectionView.adjustedContentInset
        let maxOffset = collectionView.contentSize.height + inset.bottom - collectionView.bounds.height
        collectionView.contentOffset.y = -inset.top + (maxOffset + inset.top) * fraction
        collectionView.layoutIfNeeded()
    }

    /// 投稿のセル上端の、ウィンドウ座標でのY位置。セルが表示されていなければnil。
    func windowMinY(of id: TimelineViewController.ItemID) -> CGFloat? {
        guard let cell = visibleCell(of: id) else { return nil }
        return cell.convert(cell.bounds, to: window).minY
    }

    /// 表示中のセルに設定されている本文。セルが表示されていなければnil。
    func secondaryText(of id: Status.ID) -> String? {
        (visibleCell(of: .status(id))?.contentConfiguration as? PostContentConfiguration)?.body.stringWithoutTranslationMark
    }

    /// 最上部へスプリングで動かしているのが終わるまで待つ。
    func waitUntilScrollingToTopEnds(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        frames.runUntilStopped(sourceLocation: sourceLocation)
        #expect(!viewController.isScrollingToTop, "最上部へ動かすのが終わりません", sourceLocation: sourceLocation)
    }

    /// 動き始めに、最後の位置から画面上でどれだけ下にずれているか。足し合わせる位置の動きの始まりの値を、行のセルまで合計する。
    func initialOffsetY(of view: UIView, in cell: UICollectionViewCell) -> CGFloat {
        var total: CGFloat = 0
        var current: UIView? = view
        while let layer = current?.layer {
            for key in layer.animationKeys() ?? [] {
                guard let move = layer.animation(forKey: key) as? CABasicAnimation, move.isAdditive, move.keyPath == "position", let from = move.fromValue as? CGPoint else { continue }
                total += from.y
            }
            if current === cell { break }
            current = current?.superview
        }
        return total
    }

    /// 動き始めの、投稿のセル上端の、ウィンドウ座標でのY位置。UIKitは行とスクロール位置をすぐに最後の値へ変え、前との差を足し合わせる動きで見せるので、動きの始まりの値を足す。
    func initialWindowMinY(of id: TimelineViewController.ItemID) -> CGFloat? {
        guard let cell = visibleCell(of: id), let minY = windowMinY(of: id) else { return nil }
        let layer = collectionView.layer
        let scrolled = (layer.animationKeys() ?? []).reduce(CGFloat.zero) { total, key in
            guard let move = layer.animation(forKey: key) as? CABasicAnimation, move.isAdditive, move.keyPath == "bounds.origin", let from = move.fromValue as? CGPoint else { return total }
            return total + from.y
        }
        return minY + initialOffsetY(of: cell, in: cell) - scrolled
    }

    func visibleCell(of id: TimelineViewController.ItemID) -> UICollectionViewCell? {
        collectionView.layoutIfNeeded()
        return collectionView.visibleCells.first { cell in
            guard let indexPath = collectionView.indexPath(for: cell) else { return false }
            return viewController.itemIdentifier(at: indexPath) == id
        }
    }
}

/// 高さがばらつく投稿を、新しい順に生成する。
enum StatusFactory {
    private static let bodies = [
        "短い投稿",
        "二行くらいになる投稿です。タイムラインのセルの高さが揃わないようにするために、少し長めの文章を入れています。",
        "とても長い投稿。" + String(repeating: "ストリーミングで新着が流れてきても、読んでいる位置が動かないことを確かめる。", count: 6),
    ]

    static func make(count: Int, startingAt base: Int) -> [Status] {
        (0..<count).map { offset in
            let number = base - offset
            return Status(
                id: String(format: "%018d", number),
                createdAt: Date(timeIntervalSince1970: TimeInterval(number)),
                account: Account(
                    id: "1",
                    username: "alice",
                    acct: "alice",
                    displayName: "Alice #\(number)",
                    avatar: URL(string: "https://example.social/avatars/alice.png")!
                ),
                content: bodies[number % bodies.count],
                spoilerText: "",
                url: nil
            )
        }
    }
}

extension EmojiImageStore<UIImage> where Image == UIImage {
    /// 画像を読みに行かず、すべて失敗として扱う。
    static var offline: EmojiImageStore<UIImage> {
        EmojiImageStore { _ in throw URLError(.notConnectedToInternet) }
    }
}

extension MediaImageStore<UIImage> where Image == UIImage {
    /// 画像を読みに行かず、すべて失敗として扱う。
    static var offline: MediaImageStore<UIImage> {
        MediaImageStore(files: .temporary()) { _, _ in throw URLError(.notConnectedToInternet) }
    }
}

extension AvatarImageStore<UIImage> where Image == UIImage {
    /// 画像を読みに行かず、すべて失敗として扱う。
    static var offline: AvatarImageStore<UIImage> {
        AvatarImageStore { _ in throw URLError(.notConnectedToInternet) }
    }
}

extension MediaFileCache {
    /// テストごとに別の場所を使うキャッシュ。
    static func temporary() -> MediaFileCache {
        let root = TestScratch.url("MediaFileCache")
        return MediaFileCache(directory: root.appending(path: "cache"), sharingDirectory: root.appending(path: "sharing"))
    }
}

extension MediaThumbnailPolicy {
    /// 元の画像を読まない。テストの添付ファイルはURLを持たず、blurhashのぼかしだけで描く。
    static let offline = MediaThumbnailPolicy(enhancement: nil, upscaleTolerance: 1)
}
