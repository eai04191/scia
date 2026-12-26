import Foundation
import os

/// 「フォロー中のハッシュタグ」の読み込みを受け持ち、結果を画面（`TimelineDisplay`）へ渡す。決まりはdocs/tabs.mdの「フォロー中のハッシュタグ」にある。
///
/// ハッシュタグのメニューがフォローしているかを決めるのと同じもの（`AccountSession.hashtags`）を読む。どちらで再読み込みしても、もう一方に効く。
/// 行は検索の結果のハッシュタグの行と同じもの（`SearchRow.hashtag`）で、選択したときと長押ししたときの動きはUIが決める。
@MainActor
public final class FollowedTagsModel {
    /// 並びと状態を渡す画面。
    public var display: (any TimelineDisplay)? {
        get { presenter.display }
        set { presenter.display = newValue }
    }
    private let loader: PagedListLoader
    private var presenter: TimelinePresenter { loader.presenter }
    private let store: FollowedTagsStore
    private let client: MastodonClient
    /// この一覧が始めた処理の所有者。セッションの所有者の子で、ログアウトやアカウントの切り替えで止まる。
    private let tasks: TaskScope
    /// この一覧のあるタブを選んでいるか。
    private var isTabSelected = false

    /// `session`の部品で作り、`session`に登録する。電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から受け取る。
    public init(session: AccountSession) {
        client = session.client
        tasks = session.tasks.child()
        loader = PagedListLoader(name: "followedTags", logger: SciaLog.logger(category: "followedTags"), tasks: tasks)
        let hashtags = session.hashtags
        store = FollowedTagsStore { try await hashtags.reloadFollowed() }
        loader.list = self
        session.register(self)
        hashtags.addListener(owner: self) { [weak self] event in
            switch event {
            case .changed(.follow, let name): self?.didFollow(name)
            case .changed(.unfollow, let name): self?.didUnfollow(name)
            case .followedLoaded(let tags): self?.menuDidLoad(tags)
            case .changed, .featuredLoaded, .featuredChanged: break
            }
        }
    }

    /// この一覧のあるタブを選んでいるかが変わったときに呼ぶ。`SavedStatusesModel.setTabSelected(_:)`と同じく、上にハッシュタグのタイムラインなどをプッシュしてもtrueのままにする。
    /// 選んだら、ほかの端末やwebで変えたフォローを拾うため再読み込みする。まだ読めていなければ、読み始めるか、失敗した読み込みをやり直す。
    public func setTabSelected(_ isSelected: Bool) {
        guard isSelected != isTabSelected else { return }
        isTabSelected = isSelected
        guard isSelected else { return }
        loader.startIfNeeded()
        loader.refreshWhileShown(purpose: .action)
        loader.retryFailedLoads(purpose: .action)
    }

    /// アプリに戻ったときに呼ぶ。タブを選んだままなら再読み込みする。
    public func enterForeground() {
        guard isTabSelected else { return }
        loader.refreshWhileShown(purpose: .display)
        loader.retryFailedLoads(purpose: .display)
    }

    /// アプリの中でフォローしたタグを、再読み込みするのを待たずに先頭に入れる。
    private func didFollow(_ name: String) {
        store.didFollow(Hashtag(name: name, url: client.tagPageURL(name)))
        showChange(cause: .background)
    }

    /// アプリの中でフォローを外したタグを、再読み込みするのを待たずに除く。使う人の操作で消えるので、閉じる動きで消す。
    private func didUnfollow(_ name: String) {
        store.didUnfollow(name)
        showChange(cause: .userAction)
    }

    /// まだ読めていなければ、読めたときに出す。
    private func showChange(cause: TimelineChangeCause) {
        guard store.isLoaded, !tasks.isClosed else { return }
        show(cause: cause, footer: .loaded(reachedEnd: reachedEnd))
    }

    /// メニューを開いたときなど、ほかで再読み込みしたハッシュタグを出す。この一覧が読み込み中なら、その読み込みが出す。
    private func menuDidLoad(_ tags: [Hashtag]) {
        guard !tasks.isClosed, store.receive(tags) else { return }
        loader.showReceivedPage()
    }
}

extension FollowedTagsModel: PagedList {
    /// 読めるまでは並べない。読めないままアプリの中でフォローしたタグは、まだ並べていないので数えない。
    var count: Int { store.isLoaded ? store.tags.count : 0 }

    /// ハッシュタグは続きを最後まで読み切ってから届くので、この一覧に続きはない。
    var reachedEnd: Bool { true }

    func loadFirstPage() async throws {
        _ = try await store.load()
    }

    func loadOlderPage() async throws {}

    func show(cause: TimelineChangeCause, footer: TimelineFooterState?) {
        presenter.show(store.tags.map { .search(.hashtag($0)) }, cause: cause, footer: footer)
    }
}

extension FollowedTagsModel: TimelineModel {
    public func startIfNeeded() {
        loader.startIfNeeded()
    }

    /// 読めなければ前に読んだものを残す。まだ読めていなければ、失敗の表示を残したまま読む。
    public func refresh() async -> ActionFailure? {
        await loader.refresh(showsLoading: false)
    }

    public func retry() {
        loader.retry()
    }

    /// 続きはないので、何もしない。
    public func approachEnd() {}
}

extension FollowedTagsModel: SessionList {
    public func recover() {
        loader.retryFailedLoads(purpose: .display)
    }

    public func stopUntilLogin(as account: RequestAccount) {
        loader.stopUntilLogin(as: account)
    }

    /// 読み込みを打ち切る。画面を外したときに呼ぶ。
    public func stop() {
        tasks.close()
    }
}
