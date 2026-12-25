import Foundation
import os
import SciaCore

/// 「フォロー中のハッシュタグ」の読み込みを、TimelineViewControllerの表示へつなぐ。決まりはdocs/tabs.mdの「フォロー中のハッシュタグ」にある。
/// 行は検索の結果のハッシュタグの行と同じもので、選択したときと長押ししたときの動きは、画面を組むセッションが決める。
@MainActor
final class FollowedTagsController {
    private(set) lazy var viewController = TimelineViewController(texts: .followedTags, settings: settings) { [weak self] in await self?.refresh() }
    private let store: FollowedTagsStore
    private let client: MastodonClient
    /// この画面が始めた処理の所有者。セッションの所有者の子で、ログアウトやアカウントの切り替えで止まる。
    private let tasks: TaskScope
    private let logger = SciaLog.logger(category: "followedTags")
    /// この一覧のあるタブを選んでいるか。
    private var isTabSelected = false

    /// `session`の部品で作り、`session`に登録する。電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から受け取る。
    /// ハッシュタグのメニューがフォローしているかを決めるのと同じもの（`AccountSession.hashtags`）を読む。どちらで再読み込みしても、もう一方に効く。
    private let settings: AppSettings

    init(session: AccountSession) {
        settings = session.settings
        client = session.client
        tasks = session.tasks.child()
        let hashtags = session.hashtags
        store = FollowedTagsStore { try await hashtags.reloadFollowed() }
        viewController.onRetry = { [weak self] in self?.load(purpose: .action) }
        session.register(self)
        hashtags.addListener(owner: self) { [weak self] event in
            switch event {
            case .changed(.follow, let name): self?.didFollow(name)
            case .changed(.unfollow, let name): self?.didUnfollow(name)
            case .followedLoaded(let tags): self?.cacheDidLoad(tags)
            case .changed, .featuredLoaded, .featuredChanged: break
            }
        }
    }

    /// メニューを開いたときなど、ほかで再読み込みしたハッシュタグを出す。読み込み中なら、その読み込みが出す。
    private func cacheDidLoad(_ tags: [Hashtag]) {
        guard store.receive(tags) else { return }
        show(cause: .background)
    }

    /// この一覧のあるタブを選んでいるかを伝える。選んだら、ほかの端末やwebで変えたフォローを拾うため再読み込みする。
    func setTabSelected(_ isSelected: Bool) {
        defer { isTabSelected = isSelected }
        guard isSelected, !isTabSelected else { return }
        load(purpose: .action)
    }

    /// バックグラウンドから戻ったときに呼ぶ。タブを選んでいれば再読み込みする。
    func enterForeground() {
        guard isTabSelected else { return }
        load(purpose: .display)
    }

    /// アプリの中でフォローしたタグを、再読み込みするのを待たずに先頭に入れる。
    private func didFollow(_ name: String) {
        store.didFollow(Hashtag(name: name, url: client.tagPageURL(name)))
        if store.isLoaded { show(cause: .background) }
    }

    /// アプリの中でフォローを外したタグを、再読み込みするのを待たずに除く。使う人の操作で消えるので、閉じる動きで消す。
    private func didUnfollow(_ name: String) {
        store.didUnfollow(name)
        if store.isLoaded { show(cause: .userAction) }
    }

    /// まだ読めていなければ読み込み中の表示を出して読む。読めていれば、前に読んだハッシュタグを出したまま再読み込みする。
    private func load(purpose: RequestPurpose) {
        if !store.isLoaded {
            viewController.setContentState(.loading)
        }
        tasks.run(purpose) { [weak self] in
            await self?.loadNow(purpose: purpose, during: "load")
        }
    }

    /// pull to refreshしたときに再読み込みする。読めなければ前に読んだものを残す。
    private func refresh() async {
        logger.info("followedTags refresh")
        await loadNow(purpose: .action, during: "refresh")
    }

    private func loadNow(purpose: RequestPurpose, during operation: String) async {
        do {
            // 読み込み中なら、走っている読み込みに任せる。
            guard try await RequestPurpose.$current.withValue(purpose, operation: { try await store.load() }) else { return }
            show(cause: .background)
            logger.info("followedTags \(operation, privacy: .public) done count=\(self.store.tags.count, privacy: .public)")
        } catch {
            guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            logger.error("followedTags \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
            // 読めているハッシュタグは残す。まだ読めていなければ、失敗の表示とやり直すボタンを出す。
            if !store.isLoaded {
                viewController.setContentState(.failed(ErrorPresentation(error)))
            }
        }
    }

    /// 末尾の「フォローしているハッシュタグはありません」は、行の有無で出し分けるので、行を変えたら終わりまで読んだことも伝え直す。
    private func show(cause: TimelineChangeCause) {
        viewController.setEntries(store.tags.map { .search(.hashtag($0)) }, cause: cause)
        viewController.setContentState(.loaded)
        viewController.setFooterState(.reachedEnd)
    }
}

extension FollowedTagsController: SessionList {
    /// 電波が戻ったときや、レート制限が明けたときに、読めないままのハッシュタグを再読み込みする。
    func recover() {
        guard case .failed = viewController.contentState else { return }
        load(purpose: .display)
    }

    /// トークンが無効と分かったら、読み込みを打ち切り、以後は読まない。
    func stop() {
        tasks.close()
    }
}
