import Foundation
import SciaCore
import UIKit

/// 通知の画面を組み立て、読み込みとストリーミングを受け持つ`NotificationsModel`とTimelineViewControllerをつなぐ。
@MainActor
final class NotificationsController: SessionOwned {
    private(set) lazy var viewController = TimelineViewController(texts: .notifications, settings: settings) { [weak model] in await model?.refresh() }
    /// 読み込み、ストリーミング、既読位置を受け持つ。
    let model: NotificationsModel
    /// 未読数が変わったときに呼ぶ。タブのバッジに表示する。2つめの引数は、実際の未読数がさらに多い可能性があるかどうかを示す。
    var onUnreadCountChange: ((Int, Bool) -> Void)? {
        get { model.onUnreadCountChange }
        set { model.onUnreadCountChange = newValue }
    }
    /// ストリーミングで新しい通知が届いたときに呼ぶ。ステータスバーに流す。2つめの値は、通知の投稿に当てたサーバーのフィルターの判定。
    var onArrival: ((MastodonNotification, FilterVerdict) -> Void)? {
        get { model.onArrival }
        set { model.onArrival = newValue }
    }
    /// 実行中のタスク数。停止後に何も起きないことをテストで確認するために使う。
    var runningTaskCount: Int { model.runningTaskCount }
    /// 通知のタイムラインを最初から読み込んだとき、pull to refreshしたときに呼ぶ。保留中の通知の人数を再読み込みするのに使う。
    var onReload: () -> Void {
        get { model.onReload }
        set { model.onReload = newValue }
    }
    /// 通知のタイムラインを最上部からさらにオーバースクロールしたときに見せる、ストリーミングの状態。
    private let streamingStatusView = StreamingStatusPullView()
    /// 開いている、保留中の通知の1人分の画面。通知のタイムラインと同じく、投稿の操作や削除を反映する。
    private let accountScreens = NSHashTable<AccountNotificationsController>.weakObjects()

    private let settings: AppSettings

    init(
        session: AccountSession,
        tuning: TuningStore = AppDependencies.tuning,
        clock: any Clock<Duration> = AppDependencies.clock,
        now: @escaping () -> Date = AppDependencies.now
    ) {
        settings = session.settings
        model = NotificationsModel(session: session, tuning: tuning, clock: clock, now: now, backgroundTime: BackgroundTime.request)
        model.display = viewController
        model.streamingStatus = streamingStatusView
        #if DEBUG
        model.isHoldingArrivals = { DebugFaults.isHoldingArrivals }
        #endif
        viewController.filterWarnings = FilterWarnings(filtering: model.filtering)
        viewController.onApproachingEnd = { [weak model] in model?.approachEnd() }
        viewController.onRetry = { [weak model] in model?.retry() }
        viewController.onGapSelect = { [weak model] id, direction in model?.selectGap(id, from: direction) }
        viewController.onVisibleNotificationsChange = { [weak model] ids in model?.markRead(ids) }
        viewController.onInteractionSettle = { [weak model] in model?.interactionDidSettle() }
        streamingStatusView.install(in: viewController.collectionView)
    }

    /// - Parameter purpose: ユーザーが開いたときは`.action`。通信の回復などで再試行するときは`.display`。レート制限で止められている間は送信しない。
    func start(purpose: RequestPurpose) {
        model.start(purpose: purpose)
    }

    /// まだ始めていなければ始める。無効にしていて起動のときに始めなかった通知を、有効にしたときに始めるのに使う。
    func startIfNeeded() {
        model.startIfNeeded()
    }

    /// 設定で有効か無効かを切り替える。
    func setEnabled(_ isEnabled: Bool) {
        model.setEnabled(isEnabled)
    }

    /// 読み込みを打ち切り、以後の結果を破棄する。セッションを閉じたときは、呼ばなくても所有者が閉じて停止する。
    func stop() {
        model.stop()
    }

    /// バックグラウンドに入るときに呼ぶ。
    func enterBackground() {
        model.enterBackground()
    }

    /// バックグラウンドから戻ったときに呼ぶ。
    func enterForeground() {
        model.enterForeground()
    }

    /// ストリーミングの接続の状態を、オーバースクロールしたときに見せる表示へ伝える。
    func showStreamingState(_ state: ConnectionDiagnostics.StreamingState?) {
        model.showStreamingState(state)
    }

    #if DEBUG
    /// `scia-debug://inject/notifications`で読んだ通知を、ストリーミングで届いた通知と同じ経路で流す。
    func inject(_ notifications: [MastodonNotification]) {
        model.inject(notifications)
    }

    /// `scia-debug://arrivals/release`で保留を解いたとき。
    func releaseHeldArrivals() {
        model.releaseHeldArrivals()
    }
    #endif

    /// 保留中の通知の1人分の画面を開いた。閉じるまで、投稿の操作や削除を反映する。
    func track(_ screen: AccountNotificationsController) {
        accountScreens.add(screen)
    }

    /// 保留中の通知を受け入れた。サーバーが取り込み終えたら通知のタイムラインを再読み込みする。
    func didAcceptRequest() {
        model.didAcceptRequest()
    }

    /// ミュートしたハッシュタグの付いた投稿の通知を除く。
    func setTag(_ name: String, excluded: Bool) {
        model.setTag(name, excluded: excluded)
        for screen in accountScreens.allObjects {
            screen.setTag(name, excluded: excluded)
        }
    }

    /// 通知を隠すミュートか、ブロックをした相手からの通知を除く。
    func setAccount(_ id: String, excluded: Bool) {
        model.setAccount(id, excluded: excluded)
        for screen in accountScreens.allObjects {
            screen.setAccount(id, excluded: excluded)
        }
    }

    /// 使う人が削除した通知を除く。
    func removeNotification(_ notification: MastodonNotification) {
        model.removeNotification(notification)
        for screen in accountScreens.allObjects {
            screen.removeNotification(notification)
        }
    }

    /// 片づけたフォローリクエストの通知と、同じユーザーからのリクエストの通知を除く。
    func removeFollowRequests(answering request: MastodonNotification) {
        model.removeFollowRequests(answering: request)
        for screen in accountScreens.allObjects {
            screen.removeFollowRequests(answering: request)
        }
    }
}
