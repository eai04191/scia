import os
import SciaCore
import SwiftUI
import UIKit

/// タイムライン表示。スクロール位置の制御を細かく行うため、UICollectionViewとdiffable data sourceで組む。
final class TimelineViewController: UIViewController, NavigationBarTapPassing {
    private enum Section { case main }
    typealias ItemID = TimelineEntry.ID

    private let logger = SciaLog.logger(category: "timeline")

    /// タイムラインごとに変わる文言。
    typealias Texts = TimelineTexts

    /// タイムライン全体の状態。投稿がないときの表示に使う。
    typealias ContentState = TimelineContentState

    /// 末尾の読み込みの状態。フッターに出す。
    typealias FooterState = TimelineFooterState

    /// 末尾が近づいたときに呼ぶ。古い投稿の読み込みを始める。
    var onApproachingEnd: (() -> Void)?
    /// 失敗表示の再試行ボタンで呼ぶ。
    var onRetry: (() -> Void)?
    /// 失敗表示の「ログインし直す」ボタンで、ログアウトされたアカウントを渡して呼ぶ。
    var onLogIn: ((RequestAccount) -> Void)?
    /// 画面に表示されている投稿が変わったときに、表示中の投稿のIDを渡して呼ぶ。
    var onVisibleStatusesChange: (([Status.ID]) -> Void)?
    /// 画面に表示されている通知が変わったときに、表示中の通知のIDを渡して呼ぶ。
    var onVisibleNotificationsChange: (([MastodonNotification.ID]) -> Void)?
    /// 画面に表示されている行のうち、サーバーが仕上げ終える前に受け取ったため取り直す投稿（`StatusRefreshNeeds`）が変わったときに呼ぶ。
    /// ブーストなら、ブーストされた投稿を渡す。画面から消えたら空で呼ぶ。
    var onVisibleUnsettledStatusesChange: (([Status]) -> Void)?
    /// 投稿への操作が選ばれたときに呼ぶ。ブーストなら、ブーストした投稿を渡す。
    var onStatusAction: ((StatusAction, Status) -> Void)?
    /// 投稿のメニューの「別のアカウントで」に並べる、ログインしているほかのアカウント。なければ項目を出さない。
    var otherAccounts: OtherAccounts?
    /// 「別のアカウントで」で選んだ操作を行う。
    var onOtherAccountAction: ((OtherAccountCommand) -> Void)?
    /// フォローリクエストの通知のメニューで、承認か却下が選ばれたときに、その通知を渡して呼ぶ。
    var onFollowRequestDecision: ((FollowRequestDecision, MastodonNotification) -> Void)?
    /// 保留中の通知の行で、受け入れるか無視が選ばれたときに、そのグループを渡して呼ぶ。nilなら行をスワイプできない。
    var onNotificationRequestDecision: ((NotificationRequestDecision, NotificationRequest) -> Void)?
    /// 保留中の通知の行がタップされたときに呼ぶ。その人からの通知を開く。
    var onOpenNotificationRequest: ((NotificationRequest) -> Void)?
    /// 通知のメニューで、通知の削除が選ばれたときに、その通知を渡して呼ぶ。
    var onDismissNotification: ((MastodonNotification) -> Void)?
    /// まとめた通知の「ほか3人」が選択されたときに呼ぶ。通知を送った人のリストを開く。
    var onOpenGroupAccounts: ((MastodonNotification) -> Void)?
    /// 右上に出す、投稿欄で書き始めるボタンが選択されたときに呼ぶ。
    /// アプリ内のSafariのシートの裏に隠れているときや、設定で空の投稿欄を隠しているときに、投稿欄に触れられないため、その入口にする。
    var onFocusInlineCompose: (() -> Void)?
    private lazy var focusInlineComposeItem: UIBarButtonItem = {
        UIBarButtonItem(title: TimelineScreenTexts.focusInlineCompose, image: UIImage(systemName: "square.and.pencil"), primaryAction: UIAction { [weak self] _ in self?.onFocusInlineCompose?() })
    }()
    private var showsFocusInlineCompose = false
    /// ログイン中のアカウントのID。ブーストできる投稿かの判定に使う。
    var myAccountID: String?
    /// 指によるスクロールが止まったとき、または投稿を選び終えたときに呼ぶ。
    var onInteractionSettle: (() -> Void)?
    /// ギャップがタップされたときに、どちらの端から読むかを添えて呼ぶ。
    var onGapSelect: ((String, TimelineStore.GapDirection) -> Void)?
    /// 読み込み中でないギャップが表示領域に近づいたときに、どちらの端から読むかを添えて呼ぶ。スクロールするたびに呼ぶことがある。
    var onGapApproach: ((String, TimelineStore.GapDirection) -> Void)?
    /// 投稿の行か、投稿を含む通知の行の、中の部品が受けなかった選択で呼ぶ。選択した投稿（通知なら通知の投稿）と、行のウィンドウ上のフレームを渡す。スレッドを開く。nilなら選択できない。
    var onOpenThread: ((Status, CGRect) -> Void)?
    /// 引用元の中の引用のように、IDしか分からない投稿のスレッドを開くときに、IDと、選択した行のウィンドウ上のフレームを渡して呼ぶ。
    var onOpenStatusID: ((Status.ID, CGRect) -> Void)?
    /// スレッドの画面で選択した投稿。選択してもスレッドを開き直さない。
    var threadFocusID: Status.ID?
    /// スレッドを開くときに、選択した行をタイムラインで見えていた位置に置くため、上の余白に足している高さ。
    private var openingInset: CGFloat = 0
    /// 画面に出るときに、この行の上端をウインドウのこの高さに置く。
    private var pendingOpening: (id: ItemID, windowY: CGFloat)?
    /// 投稿のアバターやブーストした人の行がタップされたとき、またはメニューで選ばれたときに、そのアカウントを渡して呼ぶ。
    var onOpenProfile: ((Account) -> Void)?
    /// ユーザー行を左へスワイプして「外す」を選択した。リストのメンバー、ミュートしたユーザー、ブロックしたユーザーの画面でだけ渡す。
    var onRemoveAccount: ((Account) -> Void)?
    /// ユーザー行を左へスワイプして出すボタンの名前とアイコン。
    var accountRemoval = (title: TimelineScreenTexts.removeAccount, symbolName: "person.badge.minus")
    /// アカウントの全体を持たない相手（メンション）のプロフィールを、IDで開く。
    var onOpenProfileID: ((String) -> Void)?
    /// 投稿の本文のリンクがタップされたときに、行き先と、本文を描いた投稿（ブーストなら元の投稿）を渡して呼ぶ。
    var onOpenLink: ((RichText.LinkDestination, Status) -> Void)?
    /// メニューの開く項目で、開く場所を決めてURLを開く。
    var onOpenURL: (@MainActor (URL, LinkBrowser) -> Void)?
    /// リンクのメニューの「プロフィールとして開く」で、リンク先をプロフィールとして探して開く。
    var onOpenProfileURL: ((URL) -> Void)?
    /// ハッシュタグのメニューの「投稿したユーザーの投稿」で、そのユーザーのハッシュタグの付いた投稿を開く。
    var onOpenAccountHashtag: ((String, Account) -> Void)?
    /// 投稿のメニューの「ハッシュタグ」の「すべての投稿」で、ハッシュタグのタイムラインを開く。`#`を除いた名前を渡す。
    var onOpenHashtag: ((String) -> Void)?
    /// 検索結果のうち、投稿とユーザー以外の行（ハッシュタグ、「すべて見る」、失敗の行）が選択されたときに呼ぶ。
    var onSearchRowSelect: ((SearchRow) -> Void)?
    /// 最近の検索の見出しの「消去」を選択したときに呼ぶ。
    var onRemoveAllRecentSearches: (() -> Void)?
    /// 最近の検索の行を左へスワイプして消したときに呼ぶ。
    var onRemoveRecentSearch: ((String) -> Void)?
    /// ナビゲーションから外された。プッシュして開いたタイムラインが、読み込みと購読をやめるのに使う。
    var onRemovedFromParent: (() -> Void)?
    /// 画面に出始めたとき（true）と、見えなくなったとき（false）。前に出ている間だけ新着を読むタイムラインが使う。
    var onVisibilityChange: ((Bool) -> Void)?
    /// ユーザーメニューのメンションとハンドルコピーを構成するアクション。nilなら2つの項目を出さない。
    var userMenuActions: UserMenuActions?
    /// ハッシュタグメニューのミュートを構成するアクション。nilなら項目を出さない。
    var hashtagMenuActions: HashtagMenuActions?
    /// この画面が表示されている間、保持しておく所有者オブジェクト。画面を組み立てたコントローラーを、ナビゲーションから外されるまで残すのに使う。
    /// 外されたら解放する。コントローラーが画面を強参照することによる循環参照を、コントローラーの閉じ方によらず解消するため。
    var lifetimeOwner: AnyObject?
    /// タイムラインの先頭に置き、一緒にスクロールするビュー。プロフィールのヘッダーに使う。表示より前に設定する。
    /// 置くと、投稿がないときの全面の表示は出さず、読み込みの状態はフッターだけで示す。ヘッダーを覆わないようにするため。
    var headerView: UIView?
    /// 画面に出るたびに呼ぶ。開くまで読まないタイムラインが、初めて開いたときに読み始めるのに使う。
    var onAppearing: (() -> Void)?
    /// タイムラインがスクロールしたときと、セーフエリアやバーの高さが変わったときに呼ぶ。ヘッダーを置いた画面が、ヘッダーやバーの表示を位置に合わせるのに使う。
    var onScroll: ((UIScrollView) -> Void)?
    /// ナビゲーションバーのボタンのない場所のタップを、タイムラインに通す。ヘッダーを置いた画面が、バーの下に入れたヘッダー画像を選択できるようにする。
    var passesEmptyNavigationBarTaps = false
    /// ステータスバーの文字の色。ヘッダーを置いた画面が、ステータスバーの下に見えているものに合わせて変える。
    var statusBarStyle: UIStatusBarStyle = .default {
        didSet {
            guard statusBarStyle != oldValue else { return }
            setNeedsStatusBarAppearanceUpdate()
        }
    }
    #if DEBUG
    /// デバッグメニューに出す、このタイムライン用の検証の操作。表示より前に設定する。
    var debugActions: [UIMenuElement] = []
    /// デバッグメニューから起こした障害を、URLで届いたときと同じく処理する。nilなら障害の項目を出さない。表示より前に設定する。
    var onDebugURL: (@MainActor (DebugURL) -> Void)?
    #endif

    private(set) lazy var collectionView: UICollectionView = TimelineCollectionView(frame: .zero, collectionViewLayout: makeLayout())
    /// 作り終えてから、並べ直すたびに下の余白を測る処理をつなぐ。作る途中に当てる最初のsnapshotでも並べ直すので、先につなぐと、測る処理が作り終えていない`dataSource`を読みに行き、作り直しが入れ子になって止まらない。
    private lazy var dataSource = {
        let dataSource = makeDataSource()
        // 中身の高さが変わらなくても、選択した投稿より上の行の高さが変わると、選択した投稿から下の高さが変わるので、並べ直すたびに測る。
        (collectionView as? TimelineCollectionView)?.onLayout = { [weak self] in
            guard let self else { return }
            if threadFocusID != nil { updateBottomInset(layingOut: false) }
            prepareBodiesAroundVisibleRows()
        }
        return dataSource
    }()
    private var entries: [ItemID: TimelineEntry] = [:] {
        didSet { notificationIDs = nil }
    }
    private var notificationIDs: [ItemID]?
    /// 画面外の先読み済みセルも含む。再利用待ちのセルは、画像到着時にcollectionViewへ問い合わせて除く。
    private let registeredCells = NSHashTable<TimelineCell>.weakObjects()
    /// メニューを開いている間に届いたアバターを、メニューを組み直さずに差し替える。
    let contextMenuIcons = ContextMenuIconSwapper()
    /// 行を触れた位置。行のタップの処理は選択した位置を受け取らないため、タップでメニューを出す位置にする。
    let touchRecorder = TouchLocationRecorder()
    /// 行の長押しにメニュー以外を選んだときに、長押しを受ける。
    var rowLongPress: ObjectLongPress?
    /// 構成中のメニューで、アバターの読み込み後に差し替える待機リスト。メニューを構成し終えたら、まとめて読み込みを始める。
    var pendingMenuIcons: [PendingMenuIcon] = []
    /// 前回`setEntries`で並べた配列。次に渡された`keepingRowContentsOf`と同じ配列かを、中身を比べずに確かめるために持つ。
    private var appliedEntries: [TimelineEntry] = []
    /// 隣の行とアバター同士を線でつなぐ行。並びが変わるたびに決め直す。
    private var replyConnections: [ItemID: ReplyConnection] = [:]
    /// すぐ上の行が返信先なら、返信のラベルを出さない。スレッドのように古い順に並べるタイムラインで、線で返信先が分かるため。
    /// ただし、スレッドで選択した投稿（`threadFocusID`）にはラベルを残す。新しい順に並べるタイムラインでは、返信先は下の行になるため使わない。
    var hidesReplyLabelBelowParent = false
    private var loadingGapIDs: Set<String> = []
    /// 直近の読み込みに失敗したギャップと、その理由。行の中で読めなかったことを知らせる。
    private var gapFailures: [String: ErrorPresentation] = [:]
    private(set) var isShowingMenu = false
    private var swipeCloseTicker: FrameTicker?
    /// 位置を保って並びを置き換えたあと、スクロール位置が一度に大きく動かないか監視する間の、基準の要素、直前の位置、監視を終える時刻。
    private var offsetLeapWatch: (anchorID: ItemID, offset: CGFloat, until: CFTimeInterval)?
    /// 直前の`restore`で位置を合わせ直した回数と、合わせ終えたか。
    private var lastRestore = (steps: 0, settled: true)
    /// スワイプのボタンを閉じる途中に届いた並びの更新。閉じ終えたときに反映する。
    private var heldEntries: HeldEntries?
    /// 画面に出ていない間（ほかのタブ、上のモーダルビューの下）に、絵文字やXの投稿が届いて求められた再描画。画面に出るときに再描画する。
    private var hiddenReconfigureIDs: Set<ItemID> = []
    private var contentSizeObserver: (any NSObjectProtocol)?
    private var windowActivationObservers: [any NSObjectProtocol] = []
    /// 端末のDynamic Typeが変わったときに、組み直す前に記録した読んでいる位置。
    private var contentSizeAnchor: ScrollAnchor?
    /// 表示中のギャップのID。スクロールのたびに全要素を調べないよう、別に持つ。
    private var gapIDs: [String] = []
    /// 指で最後に動かした向き。ギャップをどちらの端から読むかに使う（`TimelineLoadTrigger.approachingGaps`）。
    private var lastScrollDirection: TimelineLoadTrigger.ScrollDirection?
    private(set) var contentState = ContentState.loaded
    private(set) var footerState = FooterState.idle
    /// 光の下に敷く区切り線の左端。線を決めるのはセルを作る前なので、作ったセルに渡すために取っておく。
    private var reactionGlowSeparatorLeadings: [ItemID: CGFloat] = [:]
    private(set) var unreadCount = 0
    /// スクロール位置を補正している間は、途中の表示を既読として報告しない。
    private var isRestoringAnchor = false
    /// 最上部や投稿へスプリングで動かしている間、毎フレーム経過時間を渡すもの。
    private var springScrollTicker: FrameTicker?
    /// 最上部や投稿へスプリングで動かすときに、毎フレームの経過時間を送る元。テストでは手で送る元に替える。
    var frameSource: any FrameSource = DisplayLinkFrameSource.shared
    /// スプリングで動かしている間の、スプリングの位置の進め方と今の速さ。
    private var springScroll: SpringScroll?
    /// スプリングで動かしている行き先。
    private var springScrollDestination = SpringScrollDestination.top
    /// スプリングで動かしている間だけ有効にし、指が触れた時点で止める。触れたタッチは、指が離れるまで中身に渡さない。
    /// UIKitのスクロールと同じく、動いているタイムラインに触れて止めたつもりで、指の下の画像やリンクが開かないようにするため。
    private(set) lazy var springScrollInterruption = makeSpringScrollInterruption()
    /// 指で動かしているスクロールの始まり。止まったら違和感レポート用に記録する。
    private var scrollStart: (offset: CGFloat, time: CFTimeInterval)?
    private let scrollHitches = ScrollHitchMonitor()
    /// 投稿のメニューの、システムの翻訳で出す翻訳シート。
    let translation = SystemTranslation()
    /// 「テキストを選択」で選べる状態にしている本文。タイムラインの行をタップしたときと、画面を離れたときにやめる。
    private weak var textSelectionBody: PostBodyView?
    /// 投稿のメニューで「テキストを選択」を選んだ本文と、その投稿。メニューが閉じ終えてから選び始める。閉じる途中に選ぶと、編集メニューが出ないため。
    private var pendingTextSelection: (body: PostBodyView, statusID: Status.ID)?
    /// まとめて行う操作のために選んでいる行。選んでいないときはnil。決まりはdocs/batch-actions.mdにある。
    var postSelection: OrderedSelection<ItemID>?
    /// 選び始める前のナビゲーションバーの中身。選び終えたら戻す。
    var navigationItemBeforePostSelection: PostSelectionNavigationItems?
    /// 投稿を選び始めたときと、選び終えたとき。投稿欄のカプセルを隠したり戻したりする。
    var onPostSelectionChange: ((Bool) -> Void)?
    /// 選んだ順の投稿を、まとめてブーストする。
    var onBatchReblog: (([Status]) -> Void)?
    /// 選んだ順の投稿を、まとめて共有する。
    var onBatchShare: (([Status]) -> Void)?
    private lazy var newArrivalsButton = makeNewArrivalsButton()
    /// 新着ボタンを出す向きか。消える動きの途中は、`isHidden`がまだ偽でも偽になる。
    private(set) var newArrivalsButtonShown = false
    /// 新着ボタンに「↑」を出しているか。スクロールのたびに比べるため、ボタンの設定を読まずに済むよう保持しておく。
    private(set) var newArrivalsButtonShowsArrow = true
    /// 新着ボタンの出し入れを始めた回数。途中で向きを変えると、前の動きの完了がその場で呼ばれるため、最後の動きの完了でだけ隠す。
    private var newArrivalsButtonGeneration = 0
    /// 使う人の操作（新着ボタン、タブの選び直し、ステータスバーのタップ）で最上部へ戻している。戻る間は新着ボタンを隠す。
    /// 新着に追従して戻る間は、出ているボタンをそのまま出しておく。
    private var isScrollingToNewestByUser = false
    /// タイムラインの最上部からオーバースクロールして、浮かべた新着のボタンを下げている量。
    private var pulledDistance: CGFloat = 0
    /// アプリ全体のアプリ内通知。お気に入りやブーストの失敗、リンクのコピーを出す。セッションが入れる。
    var notices: NoticeCenter?
    /// 添付ファイルのビューアで、共有や保存のために落とす処理。ビューアを閉じても続けるため、セッションで持つ。
    var mediaTransfers: MediaTransferCenter?
    private var timeRefreshTask: Task<Void, Never>?
    /// 画面の前後の投稿の本文を、先に作って並べておく。
    private let bodyTextPreparer = BodyTextPreparer()
    /// 本文を先に作った、画面に出ている行の範囲。同じ範囲では頼み直さない。
    var preparedBodyRange: ClosedRange<Int>?
    /// 最後に取得できた本文ラベルのスタイルと幅。
    private var bodyTextGeometry: BodyTextPreparer.Geometry?
    /// 今の日付。テストでは決まった日付に差し替える。
    var now: () -> Date = AppDependencies.now
    /// 画面描画と同期した時刻。テストでは差し替える。
    var mediaTime: () -> CFTimeInterval = AppDependencies.mediaTime
    /// 待機処理用のClock。テストでは手動で進められるClockに差し替える。
    var clock: any Clock<Duration> = AppDependencies.clock
    private let texts: Texts
    /// タイムラインのpull to refreshで、最新の状態を読む。読み終えるまで更新コントロールを出し続ける。
    /// どのタイムラインでも同じ操作で再読み込みできるよう、タイムラインを持つ側に必ず決めさせる。
    private let refresh: @MainActor () async -> ActionFailure?
    /// pull to refreshで読めなかったとき。並んでいる行は残っているので、セッションがチップで知らせる。
    var onRefreshFailure: ((ActionFailure, _ pulledOn: PushAnchor) -> Void)?
    private let refreshControl = UIRefreshControl()
    private var refreshTask: Task<Void, Never>?
    let tuning: TuningStore
    let emojiImages: EmojiImageStore<UIImage>
    let mediaImages: MediaImageStore<UIImage>
    let avatarImages: AvatarImageStore<UIImage>
    let network: NetworkConditionsMonitor
    let settings: AppSettings
    /// 区切り線の引き方と、再描画の要る設定の変化。予約投稿のタイムラインと同じ決まりを使う。
    private let listStyle: PostListStyle
    private let crashGuard: PostCrashGuard
    /// スクロールが止まったときに見えている画像を、ビューアで開く元の画像でプリフェッチする。セッションが入れる。nilならプリフェッチしない。
    var mediaPrefetcher: MediaPrefetcher?
    /// 添付ファイルをぼかすか。閲覧注意のぼかしを外した投稿と、メニューから隠した投稿を保持する。セッションがほかの画面とそろえる。
    var mediaCovers = MediaCovers() {
        didSet {
            if mediaCovers != oldValue { onUpdateMediaCovers?() }
        }
    }
    /// `mediaCovers`が変わったときに呼ぶ。行の外でぼかしを描画するコンポーネント（プロフィールの固定された投稿のカード）が再描画するのに使う。
    var onUpdateMediaCovers: (() -> Void)?
    /// 設定、チューニング、回線の状態が変わって、行を再描画したときに呼ぶ。行の外で添付ファイルを描画するコンポーネント（プロフィールの固定された投稿のカード）が再描画するのに使う。
    var onApplySettingsChange: (() -> Void)?
    /// この画面で開いたり隠したりしたときに、変えたあとの状態と、変えた投稿を渡して呼ぶ。
    var onChangeMediaCovers: ((MediaCovers, Status) -> Void)?
    /// fxtwitterから読んだXの投稿。セッションの中で1つを共有する。
    var xPosts: XPostStore?
    /// 投稿の本文の自動翻訳。使えないOSではnil。
    var translations: StatusTranslationStore?
    /// このタイムラインで当てるサーバーのフィルターと、警告で折りたたんだ投稿のうち開いたもの。タイムラインを持つ側が、タイムラインの場所に合わせて入れる。
    var filterWarnings = FilterWarnings()
    /// ブロックかミュートしている人の引用元のうち、選択して開いたもの。
    var quoteReveals = QuoteReveals()
    /// 引用元の、受け取ったあとの変化。セッションがほかの画面とそろえる。
    var quoteSourceChanges = QuoteSourceChanges()
    /// 投票する前に選んでいる選択肢と、結果表示を選んだ投票、送信中の投票。
    var pollChoices = PollChoices()
    /// 投票の「投票」が選択されたときに、選んだ選択肢と、選択した投稿（ブーストならブーストした投稿）を渡して呼ぶ。
    /// 送り終えたら、呼ばれた側が`finishVoting(_:succeeded:)`を呼ぶ。
    var onVote: ((Set<Int>, Status) -> Void)?
    /// 投票の「更新」が選択されたときに、選択した投稿を渡して呼ぶ。読み終えたら、呼ばれた側が`finishRefreshingPoll(_:)`を呼ぶ。
    var onRefreshPoll: ((Status) -> Void)?
    /// サーバーの、Mastodonにない機能の有無。読めたら、セッションが入れる。
    /// 絵文字のリアクションに対応していなければ、投稿にリアクションがあっても出さない（docs/emoji-reaction.md）。
    var capabilities = ServerCapabilities.mastodon {
        didSet {
            guard capabilities != oldValue, isViewLoaded else { return }
            // 独自の公開範囲の名前とアイコンは、サーバーの実装で決まる。
            guard capabilities.customVisibilities.dialect == oldValue.customVisibilities.dialect else {
                reconfigure(Set(displayedItemIDs))
                return
            }
            // 引用の決まりは、アクションバーに並べた「引用」が有効かを変えるので、出しているすべてを再描画する。
            guard capabilities.quotes == oldValue.quotes else {
                reconfigure(Set(displayedItemIDs))
                return
            }
            guard capabilities.supportsEmojiReactions != oldValue.supportsEmojiReactions else { return }
            reconfigure(Set(displayedItemIDs.filter { status(for: $0)?.displayed.emojiReactions.isEmpty == false }))
        }
    }
    /// ログインしているサーバーのカスタム絵文字を、ショートコードで引くもの。リアクションに画像のURLを付けないサーバーで、セッションが入れる。
    var localReactionEmojis: [String: CustomEmoji] = [:] {
        didSet {
            guard localReactionEmojis != oldValue else { return }
            guard isViewLoaded else { return }
            reconfigure(Set(displayedItemIDs.filter { status(for: $0)?.displayed.emojiReactions.contains { $0.emoji.url == nil && $0.emoji.isCustom } == true }))
        }
    }
    /// リアクションのボタンが選択されたときに、選択した投稿（ブーストならブーストした投稿）と絵文字を渡して呼ぶ。
    var onToggleEmojiReaction: ((Status, ReactionEmoji) -> Void)?
    /// リアクションの列の「＋」が選択されたときに、選択した投稿を渡して呼ぶ。nilなら「＋」を出さない。
    var onAddEmojiReaction: ((Status) -> Void)?
    /// リアクションのボタンのメニューの「リアクションした人」で、その投稿にその絵文字でリアクションした人のリストを開く。
    var onOpenEmojiReactionedBy: ((Status, ReactionEmoji) -> Void)?
    /// 注意書きのある投稿の本文を開いているか。サーバーの設定が読めたら、セッションが既定を入れる。
    var spoilerExpansion = SpoilerExpansion() {
        didSet {
            guard spoilerExpansion.expandsByDefault != oldValue.expandsByDefault, isViewLoaded else { return }
            reconfigure(Set(displayedItemIDs.filter { status(for: $0)?.displayed.spoilerText.isEmpty == false }))
        }
    }

    /// 「続きを読む」で広げた本文。決まりはdocs/long-post.mdにある。セッションが持ち、開いているタイムラインにそろえて配る。
    var longBodyExpansion = LongBodyExpansion()
    /// 「続きを読む」で本文を広げたときに、広げたあとの状態と広げたものを渡して呼ぶ。セッションが、ほかのタイムラインにもそろえる。
    var onChangeLongBodyExpansion: ((LongBodyExpansion, LongBodyExpansion.Key) -> Void)?

    /// 「外観」の「投稿」と「外観」の「通知」のプレビューに置くタイムライン。見本の投稿と通知を並べて見せるだけで、リンクを開くほかは、選択、長押し、スワイプ、pull to refreshの操作と、末尾の表示を出さない。
    /// 設定の値を変えたときは、行の部品を新しい位置まで動かして見せる。決まりはdocs/appearance.mdの「プレビュー」にある。画面を読み込む前に決める。
    var isAppearancePreview = false
    /// 「外観」の「投稿」の見本で、行のガイド線のためにエンジンにコンテナと子のフレームを返させる（docs/appearance.mdの「ガイド線」）。
    var showsLayoutGuides = false
    /// リストのセクションの背景を描画するか。セクションの背景は、中身の上下にビューの高さの分まで伸びる。画面を読み込む前に決める。
    var drawsListBackground = true
    /// 見本の行を値の変更で再描画する直前に呼ぶ。部品を新しい位置へ動かすならtrue、動かさずに替えるならfalse。見本に重ねて描くガイド線を、部品と同じに動かすため。
    var onPreviewSettingsChange: ((_ animates: Bool) -> Void)?

    init(
        texts: Texts = .home,
        settings: AppSettings,
        refresh: @escaping @MainActor () async -> ActionFailure?,
        tuning: TuningStore = AppDependencies.tuning,
        emojiImages: EmojiImageStore<UIImage> = AppDependencies.emojiImages,
        mediaImages: MediaImageStore<UIImage> = AppDependencies.mediaImages,
        avatarImages: AvatarImageStore<UIImage> = AppDependencies.avatarImages,
        network: NetworkConditionsMonitor = AppDependencies.network,
        crashGuard: PostCrashGuard = AppDependencies.postCrashGuard
    ) {
        self.crashGuard = crashGuard
        self.texts = texts
        self.refresh = refresh
        self.tuning = tuning
        self.emojiImages = emojiImages
        self.mediaImages = mediaImages
        self.avatarImages = avatarImages
        self.network = network
        self.settings = settings
        listStyle = PostListStyle(settings: settings, tuning: tuning, network: network)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 画面を読み込んだときに並べた右上のボタン。投稿欄で書き始めるボタンは、出すときにこの先頭に足す。
    private var baseBarItems: [UIBarButtonItem] = []
    /// 画面を組み立てる側が足す右上のボタン。投稿欄で書き始めるボタンの左に並ぶ。画面を読み込んだあとに変えても並べ直す。
    var screenBarItems: [UIBarButtonItem] = [] {
        didSet {
            if isViewLoaded { applyBarItems() }
        }
    }

    /// 右上に投稿欄で書き始めるボタンを出すかを決める。画面を読み込む前は値だけ保持する。
    func setShowsFocusInlineCompose(_ shows: Bool) {
        guard showsFocusInlineCompose != shows else { return }
        showsFocusInlineCompose = shows
        if isViewLoaded { applyBarItems() }
    }

    /// デバッグメニューのボタンを、`DeveloperMode`に合わせて出したり消したりする。読み込み済みの画面にも、切り替えた時点で反映する。
    private func observeDeveloperMode() {
        withObservationTracking {
            baseBarItems = AppDependencies.developerMode.isEnabled ? [makeDebugMenuButton(extraSections: debugOnlyMenuSections())] : []
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                self?.observeDeveloperMode()
            }
        }
        applyBarItems()
    }

    private func debugOnlyMenuSections() -> [UIMenuElement] {
        #if DEBUG
        makeDebugOnlyMenuSections(screenActions: debugActions, faults: onDebugURL.map { DebugFaultMenu.make(handle: $0) }, handle: onDebugURL)
        #else
        []
        #endif
    }

    /// `rightBarButtonItems`は右から並ぶため、先頭に足したボタンがいちばん右に来る。
    func applyBarItems() {
        // 投稿を選んでいる間は、右上のボタンを出さない。選び終えたら並べ直す。
        guard !isSelectingPosts else { return }
        navigationItem.rightBarButtonItems = (showsFocusInlineCompose && onFocusInlineCompose != nil ? [focusInlineComposeItem] : []) + screenBarItems + baseBarItems
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 画面を組み立てる側が先に入れたサブタイトル（人のリストのハンドル）を消さないよう、文言にあるときだけ入れる。
        if let subtitle = texts.subtitle {
            navigationItem.subtitle = subtitle
        }
        if !texts.title.isEmpty {
            title = texts.title
        }
        observeDeveloperMode()
        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.hidesTopEdgeEffectOnMac()
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.addGestureRecognizer(springScrollInterruption)
        if isAppearancePreview {
            // プレビュー領域内の見本の位置を配置側が決める。ナビゲーションバーの下などのセーフエリアで、見本を下へずらさない。
            collectionView.contentInsetAdjustmentBehavior = .never
            previewChoices = settings.appearance
        } else {
            installRowObjectActions()
        }
        // タブバーの上の投稿欄で書いている間も、読み進めるだけならキーボードを閉じない。キーボードまで引き下ろしたら閉じる。
        collectionView.keyboardDismissMode = .interactive
        if !isAppearancePreview {
            refreshControl.addAction(UIAction { [weak self] _ in self?.beginRefresh() }, for: .valueChanged)
            collectionView.refreshControl = refreshControl
        }
        // タイムラインが画面の高さに満たないときも、pull to refreshできるようにする。
        collectionView.alwaysBounceVertical = true
        view.addSubview(collectionView)
        // 新着のボタンは、このタイムラインの部品として画面と一緒に流れる。一番上の投稿の名前や本文を隠さないよう、時刻のある右上に置く。
        // チップの列はウインドウに重ね、このボタンが出ていてもずらさずに上に重ねる。
        view.addSubview(newArrivalsButton)
        NSLayoutConstraint.activate([
            newArrivalsButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            newArrivalsButton.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        AppDependencies.stateDumps.register(texts.dumpName, owner: self) { $0.stateDump() }
        emojiImages.addListener(owner: self) { [weak self] urls in
            FrameWork.measure("TimelineViewController.emojiImagesDidLoad") { self?.emojiImagesDidLoad(urls) }
        }
        avatarImages.addListener(owner: self) { [weak self] key in self?.avatarImageDidLoad(key) }
        observeTuning()
        // 行の文字は、組むときのアプリの文字の大きさで決めるため、Dynamic Typeが変わったら組み直す。
        // アプリへの通知は、タイムラインに特性が伝わる前に届くので、そこで読んでいる位置を記録する。タイムラインに特性が伝わると、UIKitが画面の外の行の高さを
        // 見積もりに戻して測り直し、読んでいる位置がずれるため、伝わったあとに組み直して、記録した位置へ戻す。
        contentSizeObserver = NotificationCenter.default.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.contentSizeAnchor == nil, self.viewIfLoaded?.window != nil else { return }
                self.contentSizeAnchor = self.currentAnchor()
                // 戻し終えるまで、測り直しで一時的に見えた投稿を表示中として報告しない。報告すると、読んでいない投稿まで既読になり、戻らない。
                self.isRestoringAnchor = true
            }
        }
        collectionView.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { [weak self] (_: UICollectionView, _) in
            self?.contentSizeDidChange()
        }
        translation.install(in: self)
        observeWindowActivation()
    }

    isolated deinit {
        contentSizeObserver.map(NotificationCenter.default.removeObserver)
        windowActivationObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// タイムラインを置いたウィンドウが前面を離れたり戻ったりしたら、覆われたときと同じく、見たと報告するかを切り替える。
    /// Macでは、ほかのアプリが手前にあってもシーンは`foregroundActive`のままなので、Sciaが手前のアプリかの通知も受ける。
    private func observeWindowActivation() {
        // シーンの`willDeactivate`は状態が変わる前に届くため、シーンの通知では、通知の種類から前面かを決める。
        let sceneChanges: [(Notification.Name, Bool)] = [(UIScene.willDeactivateNotification, false), (UIScene.didActivateNotification, true)]
        let sceneObservers = sceneChanges.map { name, isActive in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let scene = notification.object as? UIScene
                MainActor.assumeIsolated {
                    guard let self, let scene, scene === self.viewIfLoaded?.window?.windowScene else { return }
                    self.updateWindowInactive(isSceneActive: isActive)
                }
            }
        }
        let applicationObservers = [MacApplication.didResignActiveNotification, MacApplication.didBecomeActiveNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateWindowInactive() }
            }
        }
        windowActivationObservers = sceneObservers + applicationObservers
    }

    /// シーンが前面で動いていて、Macでは加えてSciaが手前のアプリなら、ウィンドウが前面にある。
    /// - Parameter isSceneActive: シーンが前面で動いているか。nilなら、今の状態を読む。
    private func updateWindowInactive(isSceneActive: Bool? = nil) {
        guard let windowScene = viewIfLoaded?.window?.windowScene else { return }
        let isSceneActive = isSceneActive ?? (windowScene.activationState == .foregroundActive)
        setWindowInactive(!isSceneActive || MacApplication.isActive == false)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { statusBarStyle }

    /// セーフエリアやナビゲーションバーの高さが変わったら、チップの列を置き直す。
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        noticeOverlay?.update()
        onScroll?(collectionView)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        // 前面にないウィンドウで開いた画面は、前面に戻る通知が届くまで報告しない。
        updateWindowInactive()
        onAppearing?()
        onVisibilityChange?(true)
        applyPendingOpening()
        listStyle.applyHeldChange()
        applyHiddenReconfigures()
    }

    /// 読んでいる途中にもう一度pull to refreshしても、読み込みは重ねず、今の読み込みが終わったところで閉じる。
    private func beginRefresh() {
        guard refreshTask == nil else { return }
        let anchor = PushAnchor(self)
        refreshTask = Task(.action) { [weak self, refresh] in
            let failure = await refresh()
            guard let self else { return }
            refreshTask = nil
            endRefreshing()
            if let failure { onRefreshFailure?(failure, anchor) }
        }
    }

    /// 更新コントロールを閉じる。
    ///
    /// 引いて離したあとの戻りを`startSpringScroll`が止めると、UIKitは、まだ戻っている途中だと見なしたままになる。
    /// そのまま閉じると一番上へ動かさないので、一番上が更新コントロールの高さだけ空いて止まり、次に引いても再読み込みが始まらない。
    /// 何も動かしていなければ、戻り終えたことにしてから閉じる。`springScroll`で動かしている途中なら、行き先が更新コントロールの高さだけ上へ移り、そのまま一番上まで動く。
    private func endRefreshing() {
        if springScroll == nil, !isUserScrolling, !collectionView.isScrollAnimating {
            let offset = collectionView.contentOffset
            collectionView.stopScrollingAndZooming()
            // 一番上より上に空いているところから、動かさずに一番上へ移される。ここで戻して、閉じる動きに任せる。
            collectionView.contentOffset = offset
        }
        refreshControl.endRefreshing()
    }

    /// 他のタブにいる間に表示が変わっても既読にしないため、画面に出たときに改めて報告する。
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reportVisibleItems()
        startRefreshingTimes()
        prepareActionBarIfNeeded()
        if translations != nil {
            requestTranslationsAroundVisibleRows()
        }
    }

    /// ハードウェアキーボードのnで、投稿欄で書き始める。入力欄に書いている間は、文字の入力が先に受けるため効かない。
    override var keyCommands: [UIKeyCommand]? {
        guard onFocusInlineCompose != nil else { return super.keyCommands }
        let focus = UIKeyCommand(title: TimelineScreenTexts.focusInlineCompose, action: #selector(focusInlineComposeFromKeyboard), input: "n")
        return (super.keyCommands ?? []) + [focus]
    }

    @objc private func focusInlineComposeFromKeyboard() {
        onFocusInlineCompose?()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent == nil {
            onRemovedFromParent?()
            lifetimeOwner = nil
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        endTextSelection()
        endPostSelection()
        timeRefreshTask?.cancel()
        timeRefreshTask = nil
        onVisibleUnsettledStatusesChange?([])
        onVisibilityChange?(false)
    }

    /// 相対表記の時刻を、表示中の行だけ1秒ごとに書き直す。時刻の幅でほかの部品の折り返しが変わり、行の高さが変わった行だけ再描画する。
    private func startRefreshingTimes() {
        timeRefreshTask?.cancel()
        let clock = clock
        timeRefreshTask = Task(.withoutRequests) { [weak self] in
            while (try? await clock.sleep(for: .seconds(1), tolerance: .milliseconds(200))) != nil {
                guard let self else { return }
                refreshVisibleTimes()
            }
        }
    }

    private func refreshVisibleTimes() {
        let now = now()
        refreshVisiblePolls(now: now)
        guard renderValues.post.time.style == .relative else { return }
        var resized: Set<ItemID> = []
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let content = collectionView.cellForItem(at: indexPath)?.contentView as? PostContentView,
                  content.refreshTime(now: now), let id = dataSource.itemIdentifier(for: indexPath) else { continue }
            resized.insert(id)
        }
        reconfigure(resized)
    }

    /// 表示中の投票のうち、残り時間や締め切りで見え方が変わったものだけを再描画する。表示したまま締め切りを迎えた投票を、投票できる形のまま残さないため。
    /// 投票の行の高さは形や残り時間で変わらないため、再描画しても並びは動かない。
    private func refreshVisiblePolls(now: Date) {
        var stale: Set<ItemID> = []
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let id = dataSource.itemIdentifier(for: indexPath),
                  let poll = status(for: id)?.displayed.poll,
                  let drawn = (collectionView.cellForItem(at: indexPath)?.contentView as? PostContentView)?.pollDisplay,
                  PollDisplay(poll: poll, choices: pollChoices, now: now) != drawn else { continue }
            stale.insert(id)
        }
        reconfigure(stale)
    }

    /// チューニングの値、回線の状態、設定が変わったら、表示中の投稿を再描画する。見えていない間と、設定の画面が手前にある間は、`listStyle`が溜める。
    private func observeTuning() {
        listStyle.isShown = { [weak self] in self?.viewIfLoaded?.window != nil }
        listStyle.onRedrawNeeded = { [weak self] in self?.applySettingsChange() }
        listStyle.observeRedrawNeeds()
    }

    /// 設定の画面が手前にある間は、設定やチューニングが変わっても再描画せずに溜める。
    var holdsSettingsChanges: Bool {
        get { listStyle.holdsChanges }
        set { listStyle.holdsChanges = newValue }
    }
    /// 見えていない間か、`holdsSettingsChanges`の間に、設定やチューニングが変わった。
    var hasHeldSettingsChange: Bool { listStyle.hasHeldChange }

    /// 変わったのにまだ再描画していない設定やチューニングを、いま再描画する。
    func applyPendingSettingsChange() {
        listStyle.redrawPendingChange()
    }

    private func applySettingsChange() {
        if isAppearancePreview {
            applyPreviewSettingsChange()
            return
        }
        reconfigure(Set(dataSource.snapshot().itemIdentifiers))
        // 区切り線はリストのレイアウトが引くので、再描画では変わらない。引き直させる。
        invalidateLayoutKeepingPosition()
        onApplySettingsChange?()
    }

    /// プレビューの見本の行の中身。見本に並べる投稿と通知のほかはnil。
    private func previewContentConfiguration(for entry: TimelineEntry, id: ItemID, base: UIListContentConfiguration) -> (any UIContentConfiguration)? {
        switch entry {
        case .status(let status): contentConfiguration(for: status, itemID: id, base: base)
        case .notification(let notification): contentConfiguration(for: notification, itemID: id, base: base)
        case .pinned, .gap, .unreadable, .account, .notificationRequest, .search: nil
        }
    }

    /// 前に再描画したときの、数値以外の外観の設定。プレビューで、部品を動かすかを決める。
    private var previewChoices: AppearanceChoices?

    /// プレビューで、余白や大きさを変えたときは、行の中の部品と下の行を新しい位置まで動かして見せる。どこがどう変わったかを目で追えるようにするため。
    /// 文字の大きさは補間できないので、文字は新しい大きさに切り替わり、位置だけが動く。
    /// 数値以外の設定（出すかどうかや表記）を変えたときは動かさない。出していなかった部品は前の位置を持たないため、動かすと、位置0から飛んでくるように見える。
    /// 差分を当てる再描画（`dataSource.apply`）は、中で動きを止めて並べ直しまで済ませるので、見えている行は差分を通さずにセルの中身を差し替え、
    /// 行の大きさと中の部品の並べ直しを動きの中で行う。見えていない行は、動かさずに再描画する。
    private func applyPreviewSettingsChange() {
        let choices = settings.appearance
        let animates = previewChoices == choices && !UIAccessibility.isReduceMotionEnabled
        previewChoices = choices
        var visibleIDs: Set<ItemID> = []
        let apply = {
            for case let cell as TimelineCell in self.collectionView.visibleCells {
                guard let indexPath = self.collectionView.indexPath(for: cell), let id = self.dataSource.itemIdentifier(for: indexPath), let entry = self.entries[id] else { continue }
                // セルの`contentConfiguration`に入れ直すと、セルが動きの外で中を並べ直すため、投稿と通知の行は、行のビューに中身を直接渡す。
                // 通知の組み方が変わって行のビューの種類が変わるときは、行のビューが受け付けないので、セルに入れ直す。
                cell.discardShrinkSnapshot()
                if let content = cell.contentView as? any UIContentView,
                   let configuration = self.previewContentConfiguration(for: entry, id: id, base: cell.defaultContentConfiguration()),
                   type(of: content.configuration) == type(of: configuration) {
                    content.configuration = configuration
                    cell.updateSizingParts(from: configuration)
                } else {
                    self.configure(cell, for: entry, id: id)
                    cell.updateSizingParts(from: cell.contentConfiguration)
                }
                // リストは行の高さを測るとき、動きの外でセルの中を並べ直すので、その前に、動きの中で中の部品を新しい位置へ動かしておく。
                cell.layoutIfNeeded()
                visibleIDs.insert(id)
            }
            // 行の高さと区切り線はリストのレイアウトが決めるので、測り直させる。
            self.collectionView.collectionViewLayout.invalidateLayout()
            self.collectionView.layoutIfNeeded()
        }
        onPreviewSettingsChange?(animates)
        if animates {
            UIView.animateSpring(duration: Self.smoothDuration, in: collectionView, changes: apply)
        } else {
            UIView.performWithoutAnimation(apply)
        }
        let hiddenIDs = Set(dataSource.snapshot().itemIdentifiers).subtracting(visibleIDs)
        guard !hiddenIDs.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(Array(hiddenIDs))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// 画面に出ていれば`redraw`で再描画し、出ていなければ画面に出るまで溜める。
    /// 絵文字とXの投稿のストアは、読めなかったものを再読み込みしてよくなったときにも知らせ、再描画した行が求めると読みに行く。
    /// 隠れたまま再描画すると、見えていない行の分まで読みに行くため（docs/network.md）。
    func reconfigureWhenShown(_ ids: Set<ItemID>, redraw: (Set<ItemID>) -> Void) {
        guard !ids.isEmpty else { return }
        guard viewIfLoaded?.window != nil else {
            hiddenReconfigureIDs.formUnion(ids)
            return
        }
        redraw(ids)
    }

    private func applyHiddenReconfigures() {
        let ids = hiddenReconfigureIDs.intersection(dataSource.snapshot().itemIdentifiers)
        hiddenReconfigureIDs.removeAll()
        reconfigure(ids)
    }

    /// 絵文字の画像が届いたら、その絵文字を使う投稿だけを再描画する。読んでいる位置は保つ。
    /// 文字が横へずれたり次の行へ移ったりする動きは、ラベルが付ける（`EmojiArrivalTransition`）。
    /// 折り返しが変わって見えている行の高さが変わるときは、下の行ごと動かしてつなぐ（`reconfigureShiftingRowsBelow`）。
    private func emojiImagesDidLoad(_ urls: Set<URL>) {
        reconfigureWhenShown(itemsUsingEmojis(urls)) { reconfigureShiftingRowsBelow($0, duration: tuning.value(of: TuningCatalog.customEmojiArrivalDuration)) }
    }

    private func itemsUsingEmojis(_ arrived: Set<URL>) -> Set<ItemID> {
        var ids: Set<ItemID> = []
        let accountEmojis: (Account) -> [CustomEmoji] = { [unowned self] in userDisplay(of: $0).emojis }
        for cell in registeredCells.allObjects {
            guard let id = cell.itemID, self.cell(for: id) === cell, let entry = entries[id] else { continue }
            let urls: Set<URL> = switch entry {
            case .status(let status), .pinned(let status): Self.emojiURLs(of: status, quoteSources: quoteSourceChanges, localReactionEmojis: localReactionEmojis, accountEmojis: accountEmojis)
            case .notification(let notification): Self.emojiURLs(of: notification, quoteSources: quoteSourceChanges, localReactionEmojis: localReactionEmojis, accountEmojis: accountEmojis)
            case .account(let account): Self.imageURLs(of: accountEmojis(account))
            case .notificationRequest(let request): Self.imageURLs(of: accountEmojis(request.account))
            case .gap, .unreadable, .search: []
            }
            if !urls.isDisjoint(with: arrived) { ids.insert(id) }
        }
        return ids
    }

    /// 行の中身を、同じセルのまま動かさずに再描画し、高さが変わって位置がずれた見えている行と区切り線を、元の位置から新しい位置へ動かしてつなぐ。
    /// 上端が表示領域の上端より上にある行の高さが、使う人の操作によらず変わるときは、下の行は動かず、動かすものがない（`upwardResizingRow`、docs/vision.mdの「タイムラインの動き」）。
    /// 押し下げられて表示領域の外へ出る行は、再描画する前に取っておいたスナップショットを動かして外へ送る。
    ///
    /// 動きは、レイヤーの位置に足し合わせる形（additive）で付ける。再描画を続けて重ねても、前の動きの途中の位置から次の動きがつながり、
    /// スクロールでタイムラインが行の位置を置き直しても、動きは外れない。差分を動きつきで当てる再描画と違い、タイムラインがセルを入れ替えないので、
    /// セルの中で続いている動き（絵文字が入る文字の動きなど）も止まらない。
    /// 区切り線は、行のセルとは別のビューとしてタイムラインに並ぶため、セルと一緒に動かす。動かさないと、伸びた行の下の線だけが1フレームで下がる。
    /// - Parameter anchorID: 画面上の位置を保つ行。なければ、表示領域の上端にかかっている行を基準にする。
    /// - Parameter concealsShrink: 縮んだ行の、なくなった部品の場所に、再描画する前のスナップショットを見せて、まわりが詰めてくるのに合わせて縮める。縮む中身を自分で動かして消す再描画（訳文、リアクション）では見せない。
    /// - Parameter shiftLimit: 再描画した行が伸び縮みする長さの上限。分かっていれば、上下のどちらかの端からタイムラインの外へ出うる行のスナップショットだけを取る。スナップショットを取るのは重く、選択した直後のフレームが遅れて、動きの始まりが飛んで見えるため。nilなら、再描画する行より下のすべての行のスナップショットを取る。
    func reconfigureShiftingRowsBelow(_ ids: Set<ItemID>, keeping anchorID: ItemID? = nil, duration: TimeInterval, shiftLimit: CGFloat? = nil, concealsShrink: Bool = true) {
        guard !ids.isEmpty else { return }
        guard animatesRowShift(duration: duration) else {
            reconfigure(ids, keeping: anchorID)
            return
        }
        let before = visibleRows(snapshottingBelow: ids, within: shiftLimit)
        let separatorsBefore = visibleSeparators(copyingBelow: before.filter { ids.contains($0.key) }.map(\.value.minY).min(), within: shiftLimit)
        // 縮むかは再描画するまで分からないので、再描画する行のスナップショットは先に取っておく。
        let resizedBefore = ids.compactMap { id in
            cell(for: id).map { (id: id, height: $0.bounds.height, contentBottom: contentBottom(of: $0), maxY: $0.convert($0.bounds, to: nil).maxY, parts: rowParts(of: $0), snapshot: concealsShrink ? $0.snapshotView(afterScreenUpdates: false) : nil) }
        }
        for id in ids {
            guard let content = cell(for: id)?.contentView else { continue }
            ((content as? PostContentView)?.postBody ?? (content as? NotificationContentView)?.postBody)?.prepareResize(duration: duration)
        }
        isShiftingRows = true
        let kept = reconfigure(ids, keeping: anchorID).flatMap { dataSource.indexPath(for: $0.id) }
        collectionView.layoutIfNeeded()
        isShiftingRows = false
        var keepsBottoms: [ItemID: Bool] = [:]
        for row in resizedBefore {
            guard let cell = cell(for: row.id) else { continue }
            let growth = cell.bounds.height - row.height
            // 下端を保って上へ伸び縮みした行（`upwardResizingRow`）は、下の行が動かないので、行の切り抜きは要らない。上から切り抜くと、見えていた下の部分が一度隠れる。
            // 位置を保った行より下の行は、上の行が縮んだ分だけ上がり、自分は下へ伸び縮みする。上がった分と伸びた分が同じで下端が動かなくても、下端を保ったとは扱わない。
            let isBelowKept = kept.flatMap { kept in dataSource.indexPath(for: row.id).map { $0 > kept } } ?? false
            let keepsBottom = !isBelowKept && abs(cell.convert(cell.bounds, to: nil).maxY - row.maxY) <= 0.5
            keepsBottoms[row.id] = keepsBottom
            // 下へ伸びた行は、前の中身の下の端から切り抜きを広げる。前の高さからにすると、前は余白だった部分に、新しい中身が最初のフレームで見える。
            if !keepsBottom, growth > 0.5 {
                revealGrowth(of: cell, from: row.contentBottom, duration: duration)
            }
            shiftParts(of: cell, from: row.parts, growth: growth, keepsBottom: keepsBottom, snapshot: row.snapshot, oldHeight: row.height, duration: duration)
        }
        let after = visibleRows(snapshottingBelow: [])
        // 動かす行と区切り線は、動かない行より手前に描く。伸びた行のセルは一度に高くなり、その背景が、下がってくる途中の下の行を隠すため。
        // `zPosition`を上げるとバーの下のぼかしより手前に出てしまうため、同じ`zPosition`のビューどうしの並び順で手前に出す（`MediaBarLayering`と同じ）。
        var moved: [UIView] = []
        for (id, old) in before {
            if let row = after[id] {
                // 下端を保って上へ伸び縮みした行は、下端で測る。上端で測ると、伸びた分だけ下から滑らせてしまい、伸びた中身が下の行に重なる。
                let shift = keepsBottoms[id] == true ? row.maxY - old.maxY : row.minY - old.minY
                if shiftRow(row.cell.layer, by: shift, duration: duration) {
                    moved.append(row.cell)
                }
            } else if let indexPath = dataSource.indexPath(for: id), let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame {
                // 押し下げられて表示領域の外へ出た行は、タイムラインがセルを外すので、再描画する前に取っておいたスナップショットを動かして外へ送る。
                let minY = collectionView.convert(frame, to: nil).minY
                sendOut(old.snapshot, from: old.minY, to: minY, duration: duration)
            }
        }
        let edgeShifts = rowEdgeShifts(before: before.mapValues { ($0.minY, $0.maxY) }, after: after.mapValues { ($0.minY, $0.maxY) }, resized: ids)
        for (id, row) in after where before[id] == nil {
            guard let shift = edgeShifts[id]?.top else { continue }
            if shiftRow(row.cell.layer, by: shift, duration: duration) {
                moved.append(row.cell)
            }
        }
        // 区切り線は、その線が下端に付く行で、再描画の前と後を対応づける。表示領域の外へ出た線のビューは、タイムラインが隠すので、ビューからは行き先が分からないため。
        let separatorsByOwnerBefore = Dictionary(
            separatorsBefore.values.compactMap { separator in separatorOwner(at: separator.minY, among: before).map { ($0, separator) } },
            uniquingKeysWith: { first, _ in first }
        )
        var shownOwners: Set<ItemID> = []
        for (key, separator) in visibleSeparators() {
            let owner = separatorOwner(at: separator.minY, among: after)
            if let owner { shownOwners.insert(owner) }
            let oldMinY = if let owner { separatorsByOwnerBefore[owner]?.minY } else { separatorsBefore[key]?.minY }
            // 前に出ていなかった線は、行の下端に付く線なので、その行の下端と同じだけ動かす。
            let shift = oldMinY.map { separator.minY - $0 } ?? owner.flatMap { edgeShifts[$0]?.bottom }
            if let shift, shiftRow(separator.view.layer, by: shift, duration: duration) {
                moved.append(separator.view)
            }
        }
        // 押し下げられて表示領域の外へ出た線は、タイムラインが隠すので、再描画する前に作っておいた複製を、行の下端と同じだけ動かして外へ送る。
        // 送らないと、動き始めのフレームから、動いている途中の行のあいだに線がなくなる。
        let bounds = collectionView.convert(collectionView.bounds, to: nil)
        for (owner, old) in separatorsByOwnerBefore where !shownOwners.contains(owner) {
            guard let copy = old.copy, let oldMaxY = before[owner]?.maxY,
                  let newMaxY = after[owner]?.maxY ?? dataSource.indexPath(for: owner).flatMap({ collectionView.layoutAttributesForItem(at: $0) }).map({ collectionView.convert($0.frame, to: nil).maxY })
            else { continue }
            let minY = old.minY + newMaxY - oldMaxY
            // 表示領域の中で消えた線（下の行と返信の線でつながったなど）は、外へ送らない。
            guard minY >= bounds.maxY || minY + old.height <= bounds.minY else { continue }
            sendOut(copy, from: old.minY, to: minY, duration: duration)
            moved.append(copy)
        }
        for view in moved {
            collectionView.bringSubviewToFront(view)
        }
    }

    /// 再描画したあとに見えている行の、上端と下端が再描画で動いた長さ（画面の座標）。
    /// 再描画する前は表示領域の外にあり、再描画して表示領域に入った行（長い本文を折りたたんで、下の行が上がってきたなど）は、前の位置が分からないので、
    /// 前から出ていた一番近い行から求める。高さが変わるのは再描画した行だけなので、そのあいだに並ぶ行は、上にある前から出ていた行の下端と同じだけ動いている。
    /// 上に前から出ていた行がなければ、下にある前から出ていた行の上端に合わせる。あいだに、前の高さの分からない再描画した行があれば求めない。
    private func rowEdgeShifts(before: [ItemID: (minY: CGFloat, maxY: CGFloat)], after: [ItemID: (minY: CGFloat, maxY: CGFloat)], resized: Set<ItemID>) -> [ItemID: (top: CGFloat, bottom: CGFloat)] {
        let order = after.keys.compactMap { id in dataSource.indexPath(for: id).map { (id, $0) } }.sorted { $0.1 < $1.1 }.map(\.0)
        var shifts: [ItemID: (top: CGFloat, bottom: CGFloat)] = [:]
        for id in order {
            guard let new = after[id], let old = before[id] else { continue }
            shifts[id] = (new.minY - old.minY, new.maxY - old.maxY)
        }
        func nearest(from index: Int, step: Int, edge: ((top: CGFloat, bottom: CGFloat)) -> CGFloat) -> CGFloat? {
            var cursor = index + step
            while order.indices.contains(cursor) {
                let id = order[cursor]
                if before[id] != nil { return shifts[id].map(edge) }
                if resized.contains(id) { return nil }
                cursor += step
            }
            return nil
        }
        for (index, id) in order.enumerated() where before[id] == nil && !resized.contains(id) {
            guard let shift = nearest(from: index, step: -1, edge: \.bottom) ?? nearest(from: index, step: 1, edge: \.top) else { continue }
            shifts[id] = (shift, shift)
        }
        return shifts
    }

    /// `reconfigureShiftingRowsBelow`が、`duration`で動かしてつなぐか。動かさないときは、動きなしで再描画する。
    private func animatesRowShift(duration: TimeInterval) -> Bool {
        duration > 0 && view.window != nil && !UIAccessibility.isReduceMotionEnabled
    }

    /// タイムラインに並ぶ区切り線のビューと、そのウィンドウ上での上端と高さと、表示領域の外へ押し出されたときに動かす複製。
    /// 区切り線はUIKitの非公開のビューなので、行のセルでも背景でもない、高さが細い線のビューとして見分ける。外へ送っている途中の線の複製は数えない。
    /// 複製は、線が背景色だけのビューなので、同じ色のビューで作る。スナップショットは、1本ごとに行のスナップショットと同じくらいの時間がかかる。
    /// - Parameter changedTop: 再描画する行のうち、一番上の見えている行の上端。複製は、それより下の線だけ作る。理由は`visibleRows`と同じ。
    /// - Parameter shiftLimit: 行が動く長さの上限。渡すと、その長さだけ上か下へ動いたらタイムラインの外へ出る線の複製だけを作る。
    private func visibleSeparators(copyingBelow changedTop: CGFloat? = nil, within shiftLimit: CGFloat? = nil) -> [ObjectIdentifier: (view: UIView, minY: CGFloat, height: CGFloat, copy: UIView?)] {
        let bounds = collectionView.convert(collectionView.bounds, to: nil)
        return collectionView.subviews.reduce(into: [:]) { result, view in
            guard !(view is UICollectionViewCell), !view.isHidden, view.bounds.height <= 2, view.bounds.width > 0, view.layer.animation(forKey: Self.sendOutName) == nil else { return }
            let frame = view.convert(view.bounds, to: nil)
            let isBelow = changedTop.map { frame.minY > $0 } == true
            let mayLeave = shiftLimit.map { frame.minY + $0 > bounds.maxY || frame.maxY - $0 < bounds.minY } ?? true
            var copy: UIView?
            if isBelow && mayLeave {
                let line = UIView()
                line.backgroundColor = view.backgroundColor
                takeOver(view, with: line)
                copy = line
            }
            result[ObjectIdentifier(view)] = (view, frame.minY, frame.height, copy)
        }
    }

    /// 区切り線が下端に付く行。区切り線の上端を含む行のうち、下端が一番近い行にする。
    private func separatorOwner(at minY: CGFloat, among rows: [ItemID: (cell: UICollectionViewCell, minY: CGFloat, maxY: CGFloat, snapshot: UIView?)]) -> ItemID? {
        rows.filter { $0.value.minY <= minY && minY <= $0.value.maxY + 1 }
            .min { abs($0.value.maxY - minY) < abs($1.value.maxY - minY) }?
            .key
    }

    /// 行の中身の部品と、再描画する前の、親の座標での上端、高さ、隠れていたか、行のセルの座標でのフレーム。
    private typealias RowPart = (view: UIView, minY: CGFloat, height: CGFloat, wasHidden: Bool, frameInCell: CGRect)

    /// 行の中身のビューと、その部品。中身が投稿でも通知でもない行ではnil。
    private func rowParts(of cell: UICollectionViewCell) -> (content: UIView, parts: [RowPart])? {
        let content = cell.contentView
        guard let body = (content as? PostContentView)?.postBody ?? (content as? NotificationContentView)?.postBody else { return nil }
        // 本文が、消えていく部品の代わりにいっとき重ねているスナップショットは、本文が自分で薄くして外すので、部品に数えない。数えると、新しく現れた部品として切り抜き、見えていたスナップショットが最初のフレームで隠れる。
        let transient = body.transientSnapshots
        let views = content.subviews + body.subviews.filter { view in !transient.contains { $0 === view } }
        return (content, views.map { ($0, $0.frame.minY, $0.frame.height, $0.isHidden, $0.convert($0.bounds, to: cell)) })
    }

    /// `growth`だけ伸びた行（縮んだなら負）の中身を、前の画面上の位置から新しい位置へ動かす。
    /// 行の中の座標で位置が変わった部品は、前の位置から、下の行や区切り線と同じスプリングで動かす。動かさないと、行の下端に付いた部品（アクションバーなど）が一度に移り、
    /// すぐ下の区切り線だけが動いて見える。本文が自分で付ける動き（届いた絵文字、訳文、本文より下の部品）は、そのまま使う。
    ///
    /// 伸びた部品は、前の高さから切り抜きを広げる。新しく現れた部品（再描画する前は隠れていたか、なかった部品）は、最後の位置に置いたまま切り抜きを広げる。
    /// 下に前から出ていた部品があれば、切り抜きの下の端をその部品の上の端に合わせて動かす。現れた部品の上の端から広げると、本文の下の部品（画像、Xの投稿のカードなど）が、下がってくるアクションバーより先に見え、重なる。
    /// 切り抜かないと、伸びた分や現れた部品が、動いている途中のまわりの部品に重なる。
    ///
    /// 下端を保って上へ伸び縮みした行（`keepsBottom`）では、中身全体を、伸びた分だけ下から動かす。部品の動きと足し合わさり、変わった箇所より下の部品は差し引きで止まり、上の部品だけが動く。
    /// 新しく現れた部品は、中身全体の動きを打ち消して、下の端から現す。上の部品が上へ退くのに合わせて現れる。
    ///
    /// 縮んだときは、なくなった部品の場所に、再描画する前のスナップショットを見せる。
    /// - Parameter snapshot: 再描画する前の行のスナップショット。
    private func shiftParts(of cell: UICollectionViewCell, from before: (content: UIView, parts: [RowPart])?, growth: CGFloat, keepsBottom: Bool, snapshot: UIView?, oldHeight: CGFloat, duration: TimeInterval) {
        guard let before, before.content === cell.contentView, abs(growth) > 0.5 else { return }
        // 部品のビューには、現れるときに初めて作られるものがある（リンクカードなど）。前の一覧にないものも、隠れていた部品と同じに扱う。
        let known = Set(before.parts.map { ObjectIdentifier($0.view) })
        let created = (rowParts(of: cell)?.parts ?? []).filter { !known.contains(ObjectIdentifier($0.view)) }.map { RowPart($0.view, 0, 0, true, .zero) }
        let staying = before.parts.filter { !$0.wasHidden && !$0.view.isHidden }
        for part in before.parts + created where !part.view.isHidden {
            let view = part.view
            if part.wasHidden {
                if keepsBottom {
                    shiftRow(view.layer, by: growth, duration: duration)
                    revealPart(view, from: CGSize(width: view.bounds.width, height: max(view.bounds.height - growth, 0)), anchoredAtBottom: true, duration: duration)
                } else if let edge = followedEdge(of: view, in: cell, among: staying) {
                    revealPart(view, followingEdgeFrom: edge.from, to: edge.to, duration: duration)
                } else if let edge = followedSideEdge(of: view, in: cell, among: staying) {
                    revealPart(view, followingSideEdgeFrom: edge.from, to: edge.to, duration: duration)
                } else {
                    revealPart(view, from: CGSize(width: view.bounds.width, height: 0), anchoredAtBottom: false, duration: duration)
                }
            } else {
                if view.layer.animation(forKey: PostBodyView.belowTextShiftName) == nil {
                    // 部品が横にも並ぶレイアウトでは、横にもずれる（docs/post-layout.mdの「行の高さが変わるときの動き」）。
                    let dx = view.convert(view.bounds, to: cell).minX - part.frameInCell.minX
                    shiftRow(view.layer, by: CGVector(dx: dx, dy: view.frame.minY - part.minY), duration: duration)
                }
                revealPart(view, from: CGSize(width: part.frameInCell.width, height: part.height), anchoredAtBottom: false, duration: duration)
            }
        }
        // 消えていくリンクカードのスナップショットは、本文の左下に付けて動かす。横並びのレイアウトで本文の幅が狭まると、本文は折り返しが増えて下へ伸びるので、その場に残すと本文の行と重なる。
        if let body = (cell.contentView as? PostContentView)?.postBody ?? (cell.contentView as? NotificationContentView)?.postBody,
           let snapshot = body.leavingCardSnapshot,
           let text = before.parts.first(where: { $0.view is LinkLabel && $0.view.superview === body && !$0.wasHidden }) {
            let now = text.view.convert(text.view.bounds, to: cell)
            let shift = CGVector(dx: now.minX - text.frameInCell.minX, dy: now.maxY - text.frameInCell.maxY)
            UIView.performWithoutAnimation {
                snapshot.frame = snapshot.frame.offsetBy(dx: shift.dx, dy: shift.dy)
            }
            shiftRow(snapshot.layer, by: shift, duration: duration)
            // カードの下にあった部品（アクションバーなど）は、カードがなくなって上がってくる。スナップショットは、その上端より下を見せない。
            let top = snapshot.convert(snapshot.bounds, to: cell).minY
            let below = before.parts.first(where: { !$0.wasHidden && !$0.view.isHidden && $0.view.superview === body && $0.frameInCell.minY >= snapshot.convert(snapshot.bounds, to: cell).maxY - shift.dy - 0.5 && !($0.view is LinkLabel) })
            let edges = below.map { (old: $0.frameInCell.minY - (top - shift.dy), new: $0.view.convert($0.view.bounds, to: cell).minY - top) }
            // 下の部品がスナップショットの中まで上がってこなければ、切り抜かない。
            if let edges, edges.new < snapshot.bounds.height - 0.5 {
                let oldEdge = edges.old
                let newEdge = edges.new
                let mask = CALayer()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                mask.backgroundColor = UIColor.black.cgColor
                mask.anchorPoint = CGPoint(x: 0, y: 1)
                mask.bounds = CGRect(x: 0, y: 0, width: snapshot.bounds.width, height: snapshot.bounds.height + 1_000)
                mask.position = CGPoint(x: 0, y: newEdge)
                CATransaction.commit()
                let follow = CASpringAnimation.rowSpring(keyPath: "position.y", duration: duration)
                follow.fromValue = oldEdge
                follow.toValue = newEdge
                mask.add(follow, forKey: "followBelow")
                snapshot.layer.mask = mask
            }
        }
        if keepsBottom {
            shiftRow(before.content.layer, by: -growth, duration: duration)
        }
        if growth < 0, let snapshot, let cell = cell as? TimelineCell {
            if keepsBottom {
                concealUpwardShrink(of: cell, with: snapshot, parts: before.parts, oldHeight: oldHeight, shrink: -growth, duration: duration)
            } else {
                concealDownwardShrink(of: cell, with: snapshot, parts: before.parts, oldHeight: oldHeight, shrink: -growth, duration: duration)
            }
        }
    }

    /// 上端を保って下へ縮んだ行で、なくなった部品と、縮んだ部品のなくなった下の部分に、再描画する前のスナップショットのその部分を見せ、下の部品が上がってくるのに合わせて、下の端から縮める。
    /// 見せないと、なくなった中身の場所が、下の部品が上がってくるまで空く。行全体のスナップショットは見せない。スナップショットには、動いている下の部品（アクションバーなど）も写っているので、本物と二重になる。
    /// 本文を載せた入れ物は扱わない。中の部品がなくなって縮むので、なくなったのは下の部分ではないため。
    private func concealDownwardShrink(of cell: TimelineCell, with snapshot: UIView, parts: [RowPart], oldHeight: CGFloat, shrink: CGFloat, duration: TimeInterval) {
        let areas = parts.compactMap { part -> CGRect? in
            guard !part.wasHidden, part.frameInCell.height > 0.5, !(part.view is PostBodyView) else { return nil }
            if part.view.isHidden { return part.frameInCell }
            // 出たまま縮んだ本文は、なくなった文字を自分で薄くして消す（`EmojiLabel.prepareTextEdit`）。スナップショットを見せると、動いている文字と、スナップショットの中の文字が食い違う。
            guard !(part.view is EmojiLabel) else { return nil }
            let lost = part.frameInCell.height - part.view.bounds.height
            guard lost > 0.5 else { return nil }
            return CGRect(x: part.frameInCell.minX, y: part.frameInCell.maxY - lost, width: part.frameInCell.width, height: lost)
        }
        guard let first = areas.first else { return }
        let area = areas.dropFirst().reduce(first) { $0.union($1) }
        snapshot.isUserInteractionEnabled = false
        snapshot.frame = CGRect(x: 0, y: 0, width: cell.bounds.width, height: oldHeight)
        cell.showShrinkSnapshot(snapshot)
        let mask = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = UIColor.black.cgColor
        mask.anchorPoint = .zero
        mask.bounds = CGRect(x: 0, y: 0, width: cell.bounds.width, height: 0)
        mask.position = CGPoint(x: 0, y: area.minY)
        CATransaction.commit()
        // 下の部品は、縮んだ分だけ上がってくる。切り抜きの下の端を、その上の端と一緒に動かす。切り抜きは、なくなった部品の枠の中から始める（`concealUpwardShrink`と同じ）。
        let conceal = CASpringAnimation.rowSpring(keyPath: "bounds.size.height", duration: duration)
        conceal.fromValue = min(shrink, area.height)
        conceal.toValue = 0
        conceal.delegate = RowShiftCompletion { [weak cell, weak snapshot] in
            guard let cell, let snapshot else { return }
            cell.removeShrinkSnapshot(snapshot)
        }
        mask.add(conceal, forKey: Self.shrinkName)
        snapshot.layer.mask = mask
    }

    /// 下端を保って上へ縮んだ行で、なくなった部品（再描画する前は出ていて、今は隠れている部品）のあった場所に、再描画する前のスナップショットのその部分を見せ、上の中身が下りてくるのに合わせて、上の端から縮める。
    /// 見せないと、なくなった部品の場所が、上の中身が下りてくるまで空く。下へ縮むときの`concealDownwardShrink`の、向きを逆にしたもの。
    /// 高さが減っただけの部品は扱わない。どこがなくなったかが分からないため。本文は、なくなった文字を自分で薄くして消す。
    private func concealUpwardShrink(of cell: TimelineCell, with snapshot: UIView, parts: [RowPart], oldHeight: CGFloat, shrink: CGFloat, duration: TimeInterval) {
        let gone = parts.filter { !$0.wasHidden && $0.view.isHidden && $0.frameInCell.height > 0.5 }.map(\.frameInCell)
        guard let first = gone.first else { return }
        let area = gone.dropFirst().reduce(first) { $0.union($1) }
        snapshot.isUserInteractionEnabled = false
        // スナップショットは、下端を今の行の下端に合わせて置く。行は下端を保って縮んだので、スナップショットの中の部品は、再描画する前と同じ画面上の位置に来る。
        snapshot.frame = CGRect(x: 0, y: cell.bounds.height - oldHeight, width: cell.bounds.width, height: oldHeight)
        cell.showShrinkSnapshot(snapshot)
        let mask = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = UIColor.black.cgColor
        mask.anchorPoint = CGPoint(x: 0, y: 1)
        mask.bounds = CGRect(x: 0, y: 0, width: cell.bounds.width, height: 0)
        mask.position = CGPoint(x: 0, y: area.maxY)
        CATransaction.commit()
        // 上の中身は、縮んだ分だけ下りてくる。切り抜きの上の端を、その下の端と一緒に動かす。
        // 切り抜きは、なくなった部品の枠の中から始める。縮んだ分には部品とのgapも入っているので、縮んだ分から始めると、下りてくる中身の下の端と、スナップショットの上の端が重なる。
        let conceal = CASpringAnimation.rowSpring(keyPath: "bounds.size.height", duration: duration)
        conceal.fromValue = min(shrink, area.height)
        conceal.toValue = 0
        conceal.delegate = RowShiftCompletion { [weak cell, weak snapshot] in
            guard let cell, let snapshot else { return }
            cell.removeShrinkSnapshot(snapshot)
        }
        mask.add(conceal, forKey: Self.shrinkName)
        snapshot.layer.mask = mask
    }

    /// 伸びた部品を、`size`から今の大きさまで切り抜いて見せる。縦は、`anchoredAtBottom`なら下の端から、そうでなければ上の端から広げる。横は左の端から広げる。
    private func revealPart(_ view: UIView, from size: CGSize, anchoredAtBottom: Bool, duration: TimeInterval) {
        let newSize = view.bounds.size
        guard newSize.height - size.height > 0.5 || newSize.width - size.width > 0.5 else { return }
        let offset = CGPoint(x: min(size.width - newSize.width, 0), y: anchoredAtBottom ? max(newSize.height - size.height, 0) : min(size.height - newSize.height, 0))
        // 幅が狭まった部品は、切り抜きの幅を前の幅のままにする。中身（本文の文字）は前の位置から動いてくるので、新しい幅で切ると、前の幅の分が最初のフレームで欠ける。
        reveal(view, size: CGSize(width: max(newSize.width, size.width), height: newSize.height), from: offset, anchoredAtBottom: anchoredAtBottom, duration: duration)
    }

    /// 新しく現れた部品のすぐ下にあり、再描画する前から出ていた部品の上端の、再描画する前と後の位置を、現れた部品の座標で返す。下に出ていた部品がなければnil。
    /// 下の部品は、前の位置から新しい位置へ動く。現れた部品の切り抜きの下端をその上端に合わせて動かせば、下がってくる部品（アクションバーなど）が、現れた部品に重ならない。
    private func followedEdge(of view: UIView, in cell: UICollectionViewCell, among staying: [RowPart]) -> (from: CGFloat, to: CGFloat)? {
        let frame = view.convert(view.bounds, to: cell)
        let below = staying.compactMap { part -> (old: CGFloat, new: CGFloat)? in
            guard part.view !== view, !part.view.isDescendant(of: view), !view.isDescendant(of: part.view) else { return nil }
            let new = part.view.convert(part.view.bounds, to: cell)
            guard new.minY >= frame.maxY - 0.5, new.maxX > frame.minX, new.minX < frame.maxX else { return nil }
            return (part.frameInCell.minY, new.minY)
        }
        guard let next = below.min(by: { $0.new < $1.new }), next.new - next.old > 0.5 else { return nil }
        return (next.old - frame.minY, next.new - frame.minY)
    }

    /// 新しく現れた部品のすぐ右にあり、再描画する前から出ていた部品の左端の、再描画する前と後の位置を、現れた部品の座標で返す。右に出ていた部品がないか、横にずれていなければnil。
    /// 右の部品は、前の位置から新しい位置へ横に動く。現れた部品の切り抜きの右端をその左端に合わせて動かせば、右へずれていく部品に、現れた部品が重ならない。
    private func followedSideEdge(of view: UIView, in cell: UICollectionViewCell, among staying: [RowPart]) -> (from: CGFloat, to: CGFloat)? {
        let frame = view.convert(view.bounds, to: cell)
        let beside = staying.compactMap { part -> (old: CGFloat, new: CGFloat)? in
            guard part.view !== view, !part.view.isDescendant(of: view), !view.isDescendant(of: part.view) else { return nil }
            let new = part.view.convert(part.view.bounds, to: cell)
            guard new.minX >= frame.maxX - 0.5, new.maxY > frame.minY, new.minY < frame.maxY else { return nil }
            return (part.frameInCell.minX, new.minX)
        }
        guard let next = beside.min(by: { $0.new < $1.new }), next.new - next.old > 0.5 else { return nil }
        return (next.old - frame.minX, next.new - frame.minX)
    }

    /// 現れた部品を、切り抜きの右端を`from`から`to`（部品の座標）へ、右の部品と同じスプリングで動かして見せる。`from`は部品の左端より左（負）でもよい。
    private func revealPart(_ view: UIView, followingSideEdgeFrom from: CGFloat, to: CGFloat, duration: TimeInterval) {
        reveal(view, size: CGSize(width: to, height: view.bounds.height), from: CGPoint(x: from - to, y: 0), anchoredAtBottom: false, duration: duration)
    }

    /// 現れた部品を、切り抜きの下端を`from`から`to`（部品の座標）へ、下の部品と同じスプリングで動かして見せる。`from`は部品の上端より上（負）でもよい。
    private func revealPart(_ view: UIView, followingEdgeFrom from: CGFloat, to: CGFloat, duration: TimeInterval) {
        reveal(view, size: CGSize(width: view.bounds.width, height: to), from: CGPoint(x: 0, y: from - to), anchoredAtBottom: false, duration: duration)
    }

    /// 大きさ`size`の切り抜きを、`offset`だけずらした位置から、部品の左上に合わせた位置へ動かして、部品を見せる。
    /// 左や上へずらした切り抜きは、右端と下端だけが部品の中にあり、動くにつれて部品の右と下へ広がる。`anchoredAtBottom`では下へずらし、上端が上へ広がる。
    /// 縦にだけ、横にだけ、縦と横に、上の端から、下の端から、と伸び方が違っても、同じ1つの切り抜きを動かす。
    /// 広げている途中にまた伸びたら（絵文字が続けて届いた、伸びる向きが替わったなど）、今見えている範囲から動かし直す。形を伸び方ごとに分けると、切り替わったフレームで見えている範囲を読み違え、隠れていた分が一度に現れる。
    private func reveal(_ view: UIView, size: CGSize, from offset: CGPoint, anchoredAtBottom: Bool, duration: TimeInterval) {
        let running = view.layer.mask.flatMap { $0.name == Self.partRevealName ? $0 : nil }
        guard running != nil || view.layer.mask == nil else { return }
        let mask = running ?? CALayer()
        var start = offset
        if let shown = running?.presentation()?.frame {
            start.x = min(shown.maxX, view.bounds.width) - size.width
            start.y = anchoredAtBottom ? max(shown.minY, 0) : min(shown.maxY, view.bounds.height) - size.height
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.name = Self.partRevealName
        mask.backgroundColor = UIColor.black.cgColor
        mask.anchorPoint = .zero
        mask.bounds = CGRect(origin: .zero, size: size)
        mask.position = .zero
        CATransaction.commit()
        let move = CASpringAnimation.rowSpring(keyPath: "position", duration: duration)
        move.fromValue = start
        move.toValue = CGPoint.zero
        move.delegate = RowShiftCompletion { [weak view, weak mask] in
            // 動かし直した動きが続いていれば外さない。
            guard let view, let mask, view.layer.mask === mask, mask.animation(forKey: Self.partRevealName) == nil else { return }
            view.layer.mask = nil
        }
        mask.add(move, forKey: Self.partRevealName)
        view.layer.mask = mask
    }

    /// 伸びた部品を現す切り抜きの動きの名前。
    static let partRevealName = "rowPartReveal"

    /// 行の中身の下の端（行のセルの座標）。行の高さから下の余白を引いたもの。下の余白が分からない行では、行の下端。
    private func contentBottom(of cell: UICollectionViewCell) -> CGFloat {
        let margin = (cell.contentView as? PostContentView)?.rowBottomMargin ?? (cell.contentView as? NotificationContentView)?.rowBottomMargin ?? 0
        return cell.bounds.height - margin
    }

    /// 行の高さの変化を、下の行ごと動かして再描画している最中。再描画する行の中身に、本文の文字も動かしてよいと伝える。
    private(set) var isShiftingRows = false

    /// 足し合わせる行の動きに付ける名前を、重ねても取り替えないよう分ける。
    private var rowShiftCount = 0

    /// レイヤーを、`shift`だけ前の位置から現在の位置へ移動させる。前の動きの途中なら、その動きは足し合わせたまま続く。動かしたらtrueを返す。
    @discardableResult
    private func shiftRow(_ layer: CALayer, by shift: CGFloat, duration: TimeInterval) -> Bool {
        shiftRow(layer, by: CGVector(dx: 0, dy: shift), duration: duration)
    }

    @discardableResult
    private func shiftRow(_ layer: CALayer, by shift: CGVector, duration: TimeInterval) -> Bool {
        guard abs(shift.dx) > 0.5 || abs(shift.dy) > 0.5 else { return false }
        let move = CASpringAnimation.rowSpring(keyPath: "position", duration: duration)
        move.isAdditive = true
        move.fromValue = CGPoint(x: -shift.dx, y: -shift.dy)
        move.toValue = CGPoint.zero
        rowShiftCount += 1
        layer.add(move, forKey: "rowShift\(rowShiftCount)")
        return true
    }

    /// 伸びた行のセルを、下の行の動きと同じスプリングで、前の高さから新しい高さまで切り抜いて見せる。
    /// 伸びた行の中身は一度に新しい高さで並ぶため、切り抜かないと、不透明なセルの背景と中身が、下がってくる途中の下の行と、押し出される行のスナップショットを覆う。
    /// スナップショットはタイムラインに足すが、タイムラインが並べ直すときにセルを手前へ戻すので、重なり順では避けられない。
    /// 伸びている途中にまた伸びたら（広げている途中に絵文字が届いて折り返しが増えたなど）、同じ切り抜きを、今見えている高さから新しい高さへ動かし直す。
    private func revealGrowth(of cell: UICollectionViewCell, from oldHeight: CGFloat, duration: TimeInterval) {
        let newHeight = cell.bounds.height
        let running = cell.layer.mask.flatMap { $0.name == Self.growthMaskName ? $0 : nil }
        guard newHeight - oldHeight > 0.5, running != nil || cell.layer.mask == nil else { return }
        let mask = running ?? CALayer()
        let from = running?.presentation()?.bounds.height ?? oldHeight
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.name = Self.growthMaskName
        mask.backgroundColor = UIColor.black.cgColor
        mask.anchorPoint = .zero
        mask.frame = cell.layer.bounds
        CATransaction.commit()
        let grow = CASpringAnimation.rowSpring(keyPath: "bounds.size.height", duration: duration)
        grow.fromValue = from
        grow.toValue = newHeight
        grow.delegate = RowShiftCompletion { [weak cell, weak mask] in
            // 動かし直した動きが続いていれば外さない。動きの途中で使い回されて、ほかの切り抜きに替わっていたら、そちらも外さない。
            guard let cell, let mask, cell.layer.mask === mask, mask.animation(forKey: Self.growthMaskName) == nil else { return }
            cell.layer.mask = nil
        }
        mask.add(grow, forKey: Self.growthMaskName)
        cell.layer.mask = mask
    }

    private static let growthMaskName = "rowGrowth"

    /// 表示領域の外へ出た行のスナップショットを、前の位置から新しい位置へ動かしてから外す。
    private func sendOut(_ snapshot: UIView?, from oldMinY: CGFloat, to newMinY: CGFloat, duration: TimeInterval) {
        guard let snapshot, abs(newMinY - oldMinY) > 0.5 else { return }
        snapshot.isUserInteractionEnabled = false
        collectionView.addSubview(snapshot)
        let origin = collectionView.convert(CGPoint(x: 0, y: newMinY), from: nil)
        snapshot.frame.origin.y = origin.y
        shiftRow(snapshot.layer, by: newMinY - oldMinY, duration: duration)
        // スナップショットを動かすスプリングが止まるまで残す。
        let remove = CABasicAnimation(keyPath: "opacity")
        remove.fromValue = 1
        remove.toValue = 1
        remove.duration = CASpringAnimation.rowSpring(keyPath: "position", duration: duration).settlingDuration
        remove.delegate = RowShiftCompletion { snapshot.removeFromSuperview() }
        snapshot.layer.add(remove, forKey: Self.sendOutName)
    }

    /// 外へ送るスナップショットを、動き終えたら外す動きの名前。
    private static let sendOutName = "rowShiftEnd"

    /// 外へ送る`copy`を、元の行か区切り線の位置に置く。元のビューが前の動き（`shiftRow`）の途中なら、その動きも引き継ぐ。
    /// 外へ送る動きは、動きを足す前の位置からの差だけを足すため、引き継がないと、前の動きの着地位置から動き始め、動き始めのフレームで飛ぶ。
    private func takeOver(_ view: UIView, with copy: UIView) {
        copy.frame = view.frame
        for key in view.layer.animationKeys() ?? [] {
            guard let move = view.layer.animation(forKey: key) as? CABasicAnimation, move.keyPath == "position", move.isAdditive, key.hasPrefix("rowShift") else { continue }
            copy.layer.add(move, forKey: key)
        }
    }

    /// 見えている行の、ウィンドウ上での上端と下端と、表示領域の外へ押し出されたときに動かすスナップショット。
    /// 画面の座標で比べるのは、読んでいる位置を保つためにスクロール位置を補正した分を、行の動きに数えないため。
    /// 動きの途中の行も、動きを足す前の位置で測る。前の動きは足し合わせたまま続くので、次の動きはずれた分だけを足せばつながる。
    /// - Parameter changed: 再描画する行。スナップショットは、そのうち一番上の見えている行より下の行だけ取る。行が大きく伸びると、その下の何行もが外へ押し出されるため。
    /// - Parameter shiftLimit: 行が動く長さの上限。渡すと、その長さだけ上か下へ動いたらタイムラインの外へ出る行のスナップショットだけを取る。
    /// 行が伸びれば下の行は下へ、縮めば上へ動き、どちらの端から出るかは、位置を保つ行がどこにあるかで変わるため、両方の端で決める。
    private func visibleRows(snapshottingBelow changed: Set<ItemID>, within shiftLimit: CGFloat? = nil) -> [ItemID: (cell: UICollectionViewCell, minY: CGFloat, maxY: CGFloat, snapshot: UIView?)] {
        let rows: [(id: ItemID, cell: UICollectionViewCell, frame: CGRect)] = collectionView.visibleCells.compactMap { cell in
            guard let id = collectionView.indexPath(for: cell).flatMap({ dataSource.itemIdentifier(for: $0) }) else { return nil }
            return (id, cell, cell.convert(cell.bounds, to: nil))
        }
        let changedTop = rows.filter { changed.contains($0.id) }.map(\.frame.minY).min()
        let bounds = collectionView.convert(collectionView.bounds, to: nil)
        return rows.reduce(into: [:]) { result, row in
            let isBelow = changedTop.map { row.frame.minY > $0 } == true
            let mayLeave = shiftLimit.map { row.frame.minY + $0 > bounds.maxY || row.frame.maxY - $0 < bounds.minY } ?? true
            let snapshot = isBelow && mayLeave ? row.cell.snapshotView(afterScreenUpdates: false) : nil
            if let snapshot { takeOver(row.cell, with: snapshot) }
            result[row.id] = (row.cell, row.frame.minY, row.frame.maxY, snapshot)
        }
    }

    /// 押し出された行のスナップショットを、動き終えたら外す。
    @MainActor
    private final class RowShiftCompletion: NSObject, @MainActor CAAnimationDelegate {
        private let handler: () -> Void

        init(_ handler: @escaping () -> Void) {
            self.handler = handler
        }

        func animationDidStop(_ animation: CAAnimation, finished: Bool) {
            handler()
        }
    }

    /// 通知のアバターは文字に差し込んでいるため、届いたらその人からの通知を再描画する。投稿のアバターはビューが自分で受け取る。
    private func avatarImageDidLoad(_ key: AvatarImageKey) {
        let notificationIDs = notificationIDs ?? entries.compactMap { id, entry in
            if case .notification = entry { id } else { nil }
        }
        self.notificationIDs = notificationIDs
        let ids = notificationIDs.filter { id in
            guard case .notification(let notification) = entries[id] else { return false }
            return avatarContent(of: notification.account, appearance: renderValues.notification.header.avatar).url == key.url
                && dataSource.indexPath(for: id) != nil
        }
        reconfigure(Set(ids))
    }

    /// 引用のカードに出す引用元の本文、注意書き、作者の名前の絵文字も含める。引用元は、カードと同じく変更適用後の状態から集める。
    static func emojiURLs(of status: Status, quoteSources: QuoteSourceChanges, localReactionEmojis: [String: CustomEmoji] = [:], accountEmojis: (Account) -> [CustomEmoji]) -> Set<URL> {
        let shown = status.displayed
        let quoted = quoteSources.applying(to: shown).quote?.quotedStatus.map { $0.emojis + accountEmojis($0.account) } ?? []
        let reactions = shown.emojiReactions.compactMap { $0.emoji.resolvingImage(in: localReactionEmojis).customEmoji }
        return imageURLs(of: shown.emojis + (shown.poll?.emojis ?? []) + accountEmojis(shown.account) + accountEmojis(status.account) + quoted + reactions)
    }

    /// 絵文字の画像のURL。描画する場所によって元の画像と静止画のどちらを読み込むかが異なるため、両方を入れる。
    private static func imageURLs(of emojis: [CustomEmoji]) -> Set<URL> {
        Set(emojis.flatMap { [$0.url, $0.staticUrl] })
    }

    private static func emojiURLs(of notification: MastodonNotification, quoteSources: QuoteSourceChanges, localReactionEmojis: [String: CustomEmoji], accountEmojis: (Account) -> [CustomEmoji]) -> Set<URL> {
        imageURLs(of: accountEmojis(notification.account) + [notification.reactionEmoji?.customEmoji].compactMap(\.self)).union(notification.status.map { emojiURLs(of: $0, quoteSources: quoteSources, localReactionEmojis: localReactionEmojis, accountEmojis: accountEmojis) } ?? [])
    }

    /// Dynamic Typeが変わったら、行をすべて組み直し、変わる前に読んでいた位置へ戻す。
    private func contentSizeDidChange() {
        let anchor = contentSizeAnchor ?? currentAnchor()
        contentSizeAnchor = nil
        isRestoringAnchor = true
        defer { isRestoringAnchor = false }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: false) }
        if let anchor {
            restore(anchor)
        }
    }

    /// 内容が変わってセルの高さが変わっても、読んでいる位置が動かないように再描画する。
    /// - Parameter anchorID: 画面上の位置を保つ要素。なければ、表示領域の上端にかかっている要素にする。
    /// - Returns: 位置を保った行。
    @discardableResult
    func reconfigure(_ ids: Set<ItemID>, keeping anchorID: ItemID? = nil) -> ScrollAnchor? {
        guard !ids.isEmpty else { return nil }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(Array(ids))
        return applyPreservingAnchor(snapshot, keeping: anchorID, resizing: ids)
    }

    /// アクションバーを開いている投稿。同時に1つだけ開く。タイムラインを閉じるか起動し直すと閉じた状態に戻る（docs/post-action-bar.mdの「開閉」）。
    var openActionBarItemID: ItemID?
    /// 「外観」の「投稿」のプレビューで、いつも出す設定でなくてもアクションバーを出す。アクションバーの分類の見本で立てる。
    /// 変わったら、並んでいる行を再描画する。見本を選び直しても、同じ見本の行は中身が変わらないので再描画されないため。
    var showsActionBarInPreview = false {
        didSet {
            guard showsActionBarInPreview != oldValue, isViewLoaded else { return }
            reconfigure(Set(dataSource.snapshot().itemIdentifiers))
        }
    }

    /// 「外観」の「投稿」のプレビューで、本文を訳文で描く見本の投稿と引用元のID。翻訳のアイコンを見せる見本で渡す。訳文は本文と同じ文字にする（`translatedBody(of:)`）。
    /// 変わったら、並んでいる行を再描画する。理由は`showsActionBarInPreview`と同じ。
    var previewTranslatedStatusIDs: Set<Status.ID> = [] {
        didSet {
            guard previewTranslatedStatusIDs != oldValue, isViewLoaded else { return }
            reconfigure(Set(dataSource.snapshot().itemIdentifiers))
        }
    }

    /// 表示中の要素を、新しい順に並んだ`newEntries`で置き換える。
    ///
    /// 読んでいる位置の要素が画面上で動かないようにする。基準は表示領域の上端にかかっている要素で、`anchorID`を渡せばその要素にする。
    /// ただし最上部にいて追従が有効なら、最上部に留まって新着を見せる。ビューアや全画面のアプリ内のSafariで覆っている間は追従しない。
    /// `topID`を渡すと、その要素を表示領域の上端に置く。既読位置から読み始めるときに使う。
    /// - Parameter keepsOffset: タイムラインの中身を取り替える。要素を基準にせず、スクロール位置をそのまま保つ。
    ///   プロフィールのタブの切り替えのように、ヘッダーを選択した場所に残し、その下の中身だけを入れ替えたいときに使う。
    ///   新しいタイムラインが短くていまの位置までスクロールできなければ、末尾までスクロールしたところで止める。
    /// - Parameter cause: 並びを変える原因（docs/vision.mdの「タイムラインの動き」）。使う人の操作（フォローリクエストの承認、投稿の削除など）の結果なら、
    ///   操作の結果が分かるよう、消える行を閉じ、下の行を詰める動きで消す。消せないときは、ほかの更新と同じく動かさずに位置を保つ。
    /// - Parameter base: `newEntries`は、この並びに行を足すか除くかしただけで、残る行の中身を変えていない。
    ///   前回並べた配列と同じものなら、再描画する行を探すために行の中身を比べるのを省く。タイムラインが長いと、比べるだけで重くなるため。
    func setEntries(_ newEntries: [TimelineEntry], keeping anchorID: ItemID? = nil, placingAtTop topID: ItemID? = nil, keepsOffset: Bool = false, cause: TimelineChangeCause, keepingRowContentsOf base: [TimelineEntry]? = nil) {
        updateEntries(newEntries, keeping: anchorID, placingAtTop: topID, keepsOffset: keepsOffset, animatesRemoval: cause.animatesRemoval, animatesChanges: false, keepingRowContentsOf: base)
        // 画面を出したときに、まだ並べる投稿がなかったら、並べたときに組んでおく。
        if viewIfLoaded?.window != nil {
            prepareActionBarIfNeeded()
        }
    }

    func transition(to newEntries: [TimelineEntry], fromTop: Bool) {
        let returnsToTop = fromTop && !isAtTop
        let animates = view.window != nil && !UIAccessibility.isReduceMotionEnabled
        if returnsToTop, !animates {
            isRestoringAnchor = true
            // 慣性で動いている途中なら止める。止めないと、慣性で動かす位置と取り合う。
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: topOffset), animated: false)
            collectionView.layoutIfNeeded()
            isRestoringAnchor = false
        }
        updateEntries(newEntries, keeping: nil, placingAtTop: nil, keepsOffset: true, animatesRemoval: false, animatesChanges: true, keepingRowContentsOf: nil)
        if returnsToTop, animates {
            scrollToTop(
                duration: tuning.value(of: TuningCatalog.scrollToTopDuration),
                bounce: tuning.value(of: TuningCatalog.scrollToTopBounce)
            )
        }
    }

    /// - Parameter animatesChanges: 使う人の操作の結果として、足す、消す、並べ替えるをどれも動きで見せる。動かせなければ`keepsOffset`などの指定どおりに置き換える。
    private func updateEntries(_ newEntries: [TimelineEntry], keeping anchorID: ItemID?, placingAtTop topID: ItemID?, keepsOffset: Bool, animatesRemoval: Bool, animatesChanges: Bool, keepingRowContentsOf base: [TimelineEntry]?) {
        // 閉じ終えていても、溜めた分を反映する前は溜める。先に反映すると、あとで古い溜めた分で上書きするため。
        guard swipeCloseTicker == nil, !isRowClosingSwipe else {
            // 後の呼び出しの並びが新しい。基準は、溜めるのをやめるときに最後に指定されたものを使う。
            heldEntries = HeldEntries(
                entries: newEntries,
                anchorID: anchorID ?? heldEntries?.anchorID,
                topID: topID ?? heldEntries?.topID,
                keepsOffset: keepsOffset || (heldEntries?.keepsOffset ?? false),
                // 操作によらない変化と混ざったら、どれが操作の結果か分からないため、動かさない。
                animatesRemoval: heldEntries == nil && animatesRemoval,
                animatesChanges: heldEntries == nil && animatesChanges
            )
            waitForSwipeToClose()
            return
        }
        let previous = entries
        // 読み込み中の表示から最初の行を出すときは、表示を薄くしながら行をフェードインさせる。
        // 読み込みが速く、読み込み中の表示を画面に置く前に行が届いたときも、行はフェードインさせる。
        let revealsFromLoading = contentState == .loading && headerView == nil && previous.isEmpty && !newEntries.isEmpty
        let loadingSnapshot = revealsFromLoading ? loadingViewSnapshot() : nil
        let keepsRowContents = base.map { Self.sharesStorage($0, appliedEntries) } ?? false
        appliedEntries = newEntries
        // 添付ファイルのビューアや全画面のアプリ内のSafariで覆っている間は、新着を見たと報告しないので、追従もせずに読んでいた行の位置を保つ。
        // ウィンドウが前面にない間は、画面に出ていて流れを眺めていることがあるため追従する。見たとは報告しないので、追従した新着は未読に残る。
        let isCovered = isCoveredByMediaViewer || isCoveredByInAppBrowser
        // メニューを出している間も追従しない。メニューの元になった行が、メニューの下で流れるため。
        let followsTop = anchorID == nil && topID == nil && isAtTop && !isCovered && !isShowingMenu && tuning.value(of: TuningCatalog.followsNewArrivalsAtTop)
        let newIDs = newEntries.map(\.id)
        // IDは元のまま、中身だけを読めない行にする。ストアは変えないので、既読位置や未読の数は隔離の影響を受けない。
        entries = Dictionary(zip(newIDs, newEntries.map(quarantined)), uniquingKeysWith: { _, new in new })
        reactionGlowSeparatorLeadings = reactionGlowSeparatorLeadings.filter { entries[$0.key] != nil }
        prunePostSelection()
        gapIDs = newEntries.compactMap { entry in
            if case .gap(let gap) = entry { gap.id } else { nil }
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, ItemID>()
        snapshot.appendSections([.main])
        snapshot.appendItems(newIDs)
        // 差分はIDで取られるため、同じIDのまま内容が変わった要素は明示的にセルを再構成する。
        let changedIDs = keepsRowContents ? [] : newEntries.filter { entry in previous[entry.id].map { $0 != quarantined(entry) } ?? false }.map(\.id)
        // 隣の行が変わって線のつながりだけが変わった行も再描画する。線は行の高さを変えないため、消す動きを止める理由にはしない。
        // 線のない行は前後とも線がないので、線のあった行と、ある行だけを比べる。
        let previousConnections = replyConnections
        replyConnections = ReplyConnection.connections(in: newEntries)
        let reconnectedIDs = Set(previousConnections.keys).union(replyConnections.keys).filter { id in
            previous[id] != nil && entries[id] != nil && previousConnections[id] != replyConnections[id]
        }
        // 編集で本文か言語が変わった投稿の訳文は使えないので、見えている範囲が変わらなくても訳し直しを頼む。
        let bodyChanged = translations != nil && changedIDs.contains { id in
            let old = previous[id]?.postStatus?.displayed
            let new = entries[id]?.postStatus?.displayed
            return old?.content != new?.content || old?.language != new?.language
        }
        defer {
            if bodyChanged { requestTranslationsAroundVisibleRows() }
        }
        // 絵文字のリアクションだけが変わった行は、並びを置き換えたあとで、ボタンの出入りと数を動かし、高さが変わる分を下の行ごと動かして再描画する（docs/emoji-reaction.mdの「動き」）。
        let reactionChangedIDs = Set(changedIDs.filter { id in
            guard let old = previous[id]?.postStatus, let new = entries[id]?.postStatus else { return false }
            return new.differsOnlyInEmojiReactions(from: old)
        })
        // リアクションのボタンは、出入りを自分で動かすので、縮む前のスナップショットは重ねない。
        defer { reconfigureShiftingRowsBelow(reactionChangedIDs, keeping: anchorID, duration: tuning.value(of: TuningCatalog.reactionTransitionDuration), concealsShrink: false) }
        // ほかの中身が変わった行（編集、取り直した投稿など）は、高さが変わるものとして、並びを置き換えたあとで、下の行ごと動かして再描画する。
        // 高さを変えない中身だけが変わった行は、下の行のスナップショットを取らずに済むよう、並びと一緒に動かさずに再描画する。
        // 並びも変わるときは、行の出入りと高さの変化が重なり、位置を保つ基準が並びの置き換えと再描画とで変わるので、並びと一緒に動かさずに再描画する。
        let keepsOrder = dataSource.snapshot().itemIdentifiers == newIDs
        let resizedIDs = !keepsOrder ? [] : Set(changedIDs.filter { id in
            guard let old = previous[id]?.postStatus, let new = entries[id]?.postStatus else { return true }
            return !new.differsOnlyInFixedHeightParts(from: old)
        }).subtracting(reactionChangedIDs)
        defer {
            reconfigureShiftingRowsBelow(resizedIDs, keeping: anchorID, duration: tuning.value(of: TuningCatalog.linkCardTransitionDuration))
            // 取り直す投稿は、行に出している中身から決める。下の`reportVisibleItems`は、ここで再描画する前の中身を読むので、再描画したあとに報告し直す。
            // 報告し直さないと、編集でリンクが足された投稿のカードを、次にスクロールするまで取り直さない。
            if !resizedIDs.isEmpty {
                reportVisibleItems()
            }
        }
        snapshot.reconfigureItems(Array(reconnectedIDs.union(changedIDs).subtracting(resizedIDs).subtracting(reactionChangedIDs)))
        if animatesRemoval, changedIDs.isEmpty, canAnimateRemoval(leaving: newIDs) {
            FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: true) }
            logger.info("setEntries count=\(newEntries.count, privacy: .public) animatesRemoval=true")
        } else if animatesChanges, !revealsFromLoading, view.window != nil, !UIAccessibility.isReduceMotionEnabled {
            // 読み込み中の表示から最初の行を出すときは、下で行をフェードインさせるので、ここでは動かさない。
            FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: true) }
            logger.info("setEntries count=\(newEntries.count, privacy: .public) animatesChanges=true")
        } else if let topID {
            isRestoringAnchor = true
            FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: false) }
            scrollToTop(of: topID)
            isRestoringAnchor = false
            logger.info("setEntries count=\(newEntries.count, privacy: .public) top=\(Self.label(topID), privacy: .public)")
        } else if keepsOffset {
            isRestoringAnchor = true
            let offset = collectionView.contentOffset.y
            FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: false) }
            collectionView.layoutIfNeeded()
            let inset = collectionView.adjustedContentInset
            let maxOffset = max(collectionView.contentSize.height + inset.bottom - collectionView.bounds.height, -inset.top)
            collectionView.contentOffset.y = min(offset, maxOffset)
            isRestoringAnchor = false
            logger.info("setEntries count=\(newEntries.count, privacy: .public) keepsOffset=true")
        } else if followsTop {
            // 最初に並べるときは、行がフェードインして見えないよう、アニメーションしない。
            let animates = !previous.isEmpty && settings.insertionMotion.animates(reducesMotion: UIAccessibility.isReduceMotionEnabled)
            if animates {
                // 行はアニメーションなしで足し、いままで最上部にあった行を同じ位置に残す。足した行の高さぶん下にずれた位置から、
                // 最上部へ1つの動きで戻して新着を見せる。
                applyPreservingAnchor(snapshot)
                scrollToTop(
                    duration: tuning.value(of: TuningCatalog.insertionScrollDuration),
                    bounce: tuning.value(of: TuningCatalog.insertionScrollBounce)
                )
            } else {
                isRestoringAnchor = true
                FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: false) }
                collectionView.contentOffset.y = -collectionView.adjustedContentInset.top
                isRestoringAnchor = false
            }
            logger.info("setEntries count=\(newEntries.count, privacy: .public) followsTop=true animated=\(animates, privacy: .public)")
        } else {
            let offsetBefore = collectionView.contentOffset.y
            let heightBefore = collectionView.contentSize.height
            let phase = scrollPhase
            // このあと下の行ごと動かして再描画する行も、高さが変わるので、位置を保つ基準にしない。
            let anchor = applyPreservingAnchor(snapshot, keeping: anchorID, resizing: Set(snapshot.reconfiguredItemIdentifiers).union(resizedIDs).union(reactionChangedIDs))
            let kept = anchor.flatMap { distanceFromVisibleTop(of: $0.id) }
            logger.info("setEntries count=\(newEntries.count, privacy: .public) anchor=\(anchor.map { Self.label($0.id) } ?? "nil", privacy: .public) requested=\(anchorID.map(Self.label) ?? "nil", privacy: .public) distance=\(Self.number(anchor?.distanceFromVisibleTop), privacy: .public)→\(Self.number(kept), privacy: .public) offset=\(Self.number(offsetBefore), privacy: .public)→\(Self.number(self.collectionView.contentOffset.y), privacy: .public) contentHeight=\(Self.number(heightBefore), privacy: .public)→\(Self.number(self.collectionView.contentSize.height), privacy: .public) restoreSteps=\(self.lastRestore.steps, privacy: .public) settled=\(self.lastRestore.settled, privacy: .public) scroll=\(phase, privacy: .public)")
            if let anchor {
                offsetLeapWatch = (anchor.id, collectionView.contentOffset.y, mediaTime() + 1)
            }
            // 検索で、自動で読んだ種類が0件なら、見出しと読めなかったことの行が消える。位置を保つと一番上の行より上が空くときは、最上部まで動かして詰める。
            if collectionView.contentOffset.y < topOffset, !isUserScrolling, previous.contains(where: { entries[$0] == nil && !$1.holdsReadingPosition }) {
                if settings.insertionMotion.animates(reducesMotion: UIAccessibility.isReduceMotionEnabled) {
                    scrollToTop(duration: tuning.value(of: TuningCatalog.insertionScrollDuration), bounce: tuning.value(of: TuningCatalog.insertionScrollBounce))
                } else {
                    collectionView.contentOffset.y = topOffset
                }
            }
        }
        if threadFocusID != nil {
            updateBottomInset()
        }
        setNeedsUpdateContentUnavailableConfiguration()
        if revealsFromLoading {
            revealFirstEntries(over: loadingSnapshot)
        }
        reportVisibleItems()
        reportApproachingGaps()
        updateNewArrivalsButtonArrow()
    }

    /// 全面に出している読み込み中の表示のスナップショットを、同じ位置に重ねて返す。表示を外したあとも、薄くし終えるまで残すため。
    private func loadingViewSnapshot() -> UIView? {
        let duration = tuning.value(of: TuningCatalog.accountSwitchDuration)
        guard duration > 0, view.window != nil, contentUnavailableConfiguration != nil,
              let shown = view.subviews.first(where: { $0 is UIContentUnavailableView }),
              let snapshot = shown.snapshotView(afterScreenUpdates: false)
        else { return nil }
        snapshot.frame = shown.frame
        snapshot.isUserInteractionEnabled = false
        view.addSubview(snapshot)
        return snapshot
    }

    /// 読み込み中の表示を外して最初の行を出したとき、表示のスナップショットを薄くし、見えている行をフェードインさせる。1フレームで入れ替えないため。
    /// アカウントを切り替えたときと起動したときの、最初の読み込みで通る。
    private func revealFirstEntries(over loadingSnapshot: UIView?) {
        let duration = tuning.value(of: TuningCatalog.accountSwitchDuration)
        if let loadingSnapshot {
            UIView.animateSpring(duration: duration * 0.6, in: loadingSnapshot) {
                loadingSnapshot.alpha = 0
            } completion: {
                loadingSnapshot.removeFromSuperview()
            }
        }
        fadeInVisibleItems(duration: duration)
    }

    /// 行を消すだけの更新を、閉じる動きで当てられるか。
    /// 行を足すときと、表示領域の上端より上の行が消えるときは動かさない。上の行を詰めると、読んでいる行が上へずれるため。
    /// 残る行の中身が変わるときも、呼び出し側で除く。高さが変わると、読んでいる行がずれうるため。
    /// 視差効果を減らす設定では、動きで伝えずに消す。
    private func canAnimateRemoval(leaving newIDs: [ItemID]) -> Bool {
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else { return false }
        let currentIDs = dataSource.snapshot().itemIdentifiers
        let remaining = Set(newIDs)
        let removed = currentIDs.filter { !remaining.contains($0) }
        guard !removed.isEmpty, remaining.isSubset(of: currentIDs) else { return false }
        collectionView.layoutIfNeeded()
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        return removed.allSatisfy { id in
            guard let indexPath = dataSource.indexPath(for: id),
                  let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
            else { return false }
            return frame.minY >= visibleTop
        }
    }

    /// 画面に見えている行を、透明からフェードで出す。行を入れた直後に呼ぶ。
    /// タイムライン全体をクロスフェードすると、途中でスクロールしたときに前の表示が残像として重なるため、行だけを動かす。
    /// フェードの途中にスクロールで入ってきた行は、フェードせずにそのまま出す。0秒か、画面に出ていなければ何もしない。
    func fadeInVisibleItems(duration: TimeInterval) {
        guard duration > 0, view.window != nil else { return }
        collectionView.layoutIfNeeded()
        let cells = collectionView.visibleCells
        for cell in cells {
            cell.alpha = 0
        }
        UIView.animate(withDuration: duration, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
            for cell in cells {
                cell.alpha = 1
            }
        }
    }

    /// 読み込み中のギャップを読み込み中の表示に、読めなかったギャップを読めなかった表示にする。
    func setGapStates(loading ids: Set<String>, failures: [String: ErrorPresentation]) {
        let failureChanged = Set(failures.keys).union(gapFailures.keys).filter { failures[$0] != gapFailures[$0] }
        let changed = ids.symmetricDifference(loadingGapIDs).union(failureChanged).map(ItemID.gap)
        loadingGapIDs = ids
        gapFailures = failures
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        reconfigure(Set(changed).intersection(existing))
    }

    /// 最上部にいる。新着を挿入したときに追従するかの判定に使う。
    var isAtTop: Bool {
        collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 0.5
    }

    /// 指でスクロールしている、または指を離した後の慣性で動いている。
    var isUserScrolling: Bool {
        collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
    }

    /// スクロールしている、またはまとめて行う操作のために投稿を選んでいる。モデルが新着を挿入するのは、これが終わってからにする。
    /// 選んでいる間に新着で行がずれると、選択しようとした行を選択し損なうため。
    /// コンテキストメニューを出している間は含めない。新着は、追従せずに位置を保って、すぐ上に挿入する。
    var isUserInteracting: Bool {
        isUserScrolling || isSelectingPosts
    }

    /// 2つの配列が同じ記憶域を指している。指していれば、中身も同じ。
    /// 前回並べた配列をここで持っているので、渡した側が並びを書き換えると、書き換えた側の配列は別の記憶域へコピーされる。
    /// 同じ中身でも記憶域が違えばfalseになり、そのときは行の中身を比べる。
    private static func sharesStorage(_ lhs: [TimelineEntry], _ rhs: [TimelineEntry]) -> Bool {
        lhs.count == rhs.count && lhs.withUnsafeBufferPointer { lhs in
            rhs.withUnsafeBufferPointer { rhs in lhs.baseAddress == rhs.baseAddress }
        }
    }

    private struct HeldEntries {
        let entries: [TimelineEntry]
        let anchorID: ItemID?
        let topID: ItemID?
        let keepsOffset: Bool
        let animatesRemoval: Bool
        let animatesChanges: Bool
    }

    /// コンテキストメニューを出した。出している間は、最上部にいても新着に追従しない。新着を含む並びの更新と再描画は、読んでいる行の位置を保って、すぐ反映する。
    /// 最上部で出している間に新着が入ると、上に挿入されて最上部ではなくなるので、閉じたあとも追従には戻らず、新着のボタンで出す。
    func menuWillShow() {
        isShowingMenu = true
        logger.info("menu will show")
    }

    /// メニューが閉じた。
    func menuDidHide() {
        guard isShowingMenu else { return }
        isShowingMenu = false
        logger.info("menu did hide")
        if let pending = pendingTextSelection {
            pendingTextSelection = nil
            // 開いている間の更新で、行が別の投稿に使い回されていれば選ばない。
            if pending.body.content?.statusID == pending.statusID {
                beginTextSelection(in: pending.body, statusID: pending.statusID)
            }
        }
    }

    private func applyHeldEntries() {
        guard let held = heldEntries else { return }
        heldEntries = nil
        updateEntries(held.entries, keeping: held.anchorID, placingAtTop: held.topID, keepsOffset: held.keepsOffset, animatesRemoval: held.animatesRemoval, animatesChanges: held.animatesChanges, keepingRowContentsOf: nil)
    }

    /// スワイプのボタンを閉じる途中の行があるか。閉じる途中の行は、並びが変わっても閉じ終えるまで前の縦の位置に描かれ、本来の位置に穴が開く。
    /// UIKitはこの動きをレイヤーの`animationKeys`に出さないので、描かれている位置と本来の位置の横のずれで見分ける。
    private var isRowClosingSwipe: Bool {
        collectionView.visibleCells.contains { cell in
            guard let shown = cell.layer.presentation() else { return false }
            return abs(shown.position.x - cell.layer.position.x) > 0.001
        }
    }

    /// スワイプのボタンを閉じ終えたら、溜めていた並びを反映する。
    private func waitForSwipeToClose() {
        guard swipeCloseTicker == nil else { return }
        let ticker = FrameTicker(source: frameSource) { [weak self] _ in
            guard let self else { return false }
            guard isRowClosingSwipe else {
                swipeCloseTicker = nil
                applyHeldEntries()
                return false
            }
            return true
        }
        swipeCloseTicker = ticker
        ticker.start()
    }

    /// スクロールの操作が終わったことを知らせる。溜めていた新着の挿入と、既読の位置の保存はここから始まる。
    /// 投稿を選んでいる間は知らせず、選び終えたときに知らせる。選んでいる間に新着が入ると、選択しようとした行がずれるため。
    func reportInteractionSettled() {
        guard !isSelectingPosts else { return }
        onInteractionSettle?()
    }

    /// `setUnreadCount`を呼んだ回数。新着ボタンを再描画する前の並べ直しの中から呼ばれたかを見分ける。
    private var unreadCountUpdates = 0

    /// 既読より新しい投稿の数。0なら新着ボタンを隠す。
    /// - Parameter isLowerBound: 未読の区間に読み込んでいない投稿があり、実際はもっと多い。
    func setUnreadCount(_ count: Int, isLowerBound: Bool = false) {
        unreadCount = count
        unreadCountUpdates += 1
        let update = unreadCountUpdates
        // 通知のタブのバッジと同じく、読み込んでいない分があるときは「+」を付ける。
        let title = isLowerBound ? "\(count)+" : "\(count)"
        newArrivalsButton.accessibilityLabel = TimelineScreenTexts.newArrivals(count: count, isLowerBound: isLowerBound)
        if newArrivalsButton.configuration?.title != title || newArrivalsButtonShowsArrow != newArrivalsButtonWantsArrow {
            // 桁が変わると幅が変わるため、出ている間は前後のカプセルをクロスフェードする。幅を伸ばすと、伸びる途中で件数の文字が切れるため。
            // 「↑」の有無も同じく幅を変えるので、同じクロスフェードで入れ替える。続けて2回入れ替えると、幅が2段に変わって見えるため。
            if newArrivalsButtonShown, view.window != nil {
                // 待っている並べ直しは、クロスフェードの前に済ませる。中で済ませると、ボタンと関係のない行やメディアまで動きに乗るため。
                view.layoutIfNeeded()
                // 並べ直しでスクロール位置が補正されて既読が進むと、その中から新しい件数で呼ばれ、表示を済ませている。古い件数で上書きしない。
                guard update == unreadCountUpdates else { return }
                UIView.transition(with: newArrivalsButton, duration: newArrivalsButtonDuration, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    self.newArrivalsButton.configuration?.title = title
                    self.setNewArrivalsButtonShowsArrow(self.newArrivalsButtonWantsArrow)
                    self.view.layoutIfNeeded()
                }
            } else {
                newArrivalsButton.configuration?.title = title
                updateNewArrivalsButtonArrow()
            }
        }
        updateNewArrivalsButtonVisibility()
    }

    /// 最上部にいる間は「↑」を外し、件数だけを出す。ウィンドウが前面にない間に追従した新着は、未読のまま画面に並び、上には何もないため。
    /// 件数は既読位置より新しい投稿の数のままにする。ほかの端末と同期する未読の数と揃えるため。
    /// 矢印の有無で幅が変わるため、件数の桁が変わるときと同じく、出ている間は前後のカプセルをクロスフェードする。
    /// 消えていく途中は変えず、次に出すときに合わせる。消えきる前に幅が詰まるのが見えるため。
    private func updateNewArrivalsButtonArrow() {
        let showsArrow = newArrivalsButtonWantsArrow
        guard newArrivalsButtonShowsArrow != showsArrow else { return }
        if newArrivalsButtonShown, view.window != nil {
            UIView.transition(with: newArrivalsButton, duration: newArrivalsButtonDuration, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.setNewArrivalsButtonShowsArrow(showsArrow)
                self.view.layoutIfNeeded()
            }
        } else if newArrivalsButton.isHidden || view.window == nil {
            setNewArrivalsButtonShowsArrow(showsArrow)
        }
    }

    /// 最上部へ戻っている間は、行き先が最上部なので「↑」を外したままにする。新着に追従するときは、足した行の高さぶん下から戻るため、
    /// 途中の位置で決めると、件数を変えるだけのところで「↑」を出して外す2回の入れ替えが見えるため。
    private var newArrivalsButtonWantsArrow: Bool {
        !isAtTop && !isScrollingToTop
    }

    private func setNewArrivalsButtonShowsArrow(_ showsArrow: Bool) {
        newArrivalsButtonShowsArrow = showsArrow
        newArrivalsButton.configuration?.image = showsArrow ? UIImage(systemName: "arrow.up") : nil
    }

    private var newArrivalsButtonDuration: TimeInterval {
        tuning.value(of: TuningCatalog.newArrivalsButtonDuration)
    }

    /// 使う人の操作で最上部へ動かしている間は隠す。
    /// 新着に追従して最上部へ動かしている間は、出し入れを変えない。隠れていれば、新着が画面に入るまでの間だけ出てしまうため隠したままにし、
    /// 出ていれば（ウィンドウが前面にない間など、追従した新着が未読に残るとき）、件数が変わるだけなので、消して出し直さない。
    /// 出し入れは不透明度で動かす。消え終えてから隠すので、消える途中にまた出すときは、見えている不透明度から戻す。
    private func updateNewArrivalsButtonVisibility() {
        let hidesWhileScrolling = isScrollingToTop && (isScrollingToNewestByUser || !newArrivalsButtonShown)
        let isShown = unreadCount > 0 && !hidesWhileScrolling
        guard newArrivalsButtonShown != isShown else { return }
        // 消えていく途中に見送った「↑」の入れ替えを、出す前に済ませる。
        if isShown, newArrivalsButton.isHidden {
            setNewArrivalsButtonShowsArrow(newArrivalsButtonWantsArrow)
        }
        newArrivalsButtonShown = isShown
        let button = newArrivalsButton
        button.isUserInteractionEnabled = isShown
        if isShown {
            updateNewArrivalsButtonArrow()
        }
        guard view.window != nil else {
            button.alpha = isShown ? 1 : 0
            button.isHidden = !isShown
            return
        }
        if isShown, button.isHidden {
            button.alpha = 0
            button.isHidden = false
        }
        newArrivalsButtonGeneration += 1
        let generation = newArrivalsButtonGeneration
        UIView.animateSpring(duration: newArrivalsButtonDuration, in: button) {
            button.alpha = isShown ? 1 : 0
        } completion: {
            guard generation == self.newArrivalsButtonGeneration, !self.newArrivalsButtonShown else { return }
            button.isHidden = true
        }
    }

    // MARK: アプリ内通知

    /// 選択し直せば済む失敗を、チップの列に数秒出す。決まりはdocs/notices.mdの「置き場所」にある。
    func showNotice(_ notice: Notice) {
        showNotice(notice, duration: tuning.value(of: TuningCatalog.noticeFailureChipDuration))
    }

    /// 数秒で消えるアプリ内通知を出す。
    func showNotice(_ notice: Notice, duration: TimeInterval) {
        notices?.showTransient(notice, duration: duration)
    }

    /// ストリーミングにつながらない状態が続いていることを、タイトルの下に控えめに出す。タイトルの下に添える文字列があれば、その後ろに並べる。
    func setOutageNotice(_ isShown: Bool) {
        navigationItem.subtitle = texts.subtitle(showsStreamingOutage: isShown)
    }

    func setContentState(_ state: ContentState) {
        contentState = state
        setNeedsUpdateContentUnavailableConfiguration()
        if headerView != nil { redrawFooter() }
    }

    func setFooterState(_ state: FooterState) {
        footerState = state
        redrawFooter()
    }

    private func redrawFooter() {
        if let footer = collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionFooter).first as? TimelineFooterView {
            configure(footer)
            growIfClipped(footer)
        }
    }

    /// 見えているフッターの中身を替えても、レイアウトは高さを測り直さない。今の高さに入らなければ、セルが自分の高さを変えたときと同じ手順で、フッターだけを測り直させる。
    /// `invalidateSupplementaryElements(ofKind:at:)`でフッターだけを指定しても、行の測った高さは全部見積もりに戻る。
    /// 低くはしない。末尾まで進んだところで低くすると、スクロール位置が末尾より先に残るため。
    private func growIfClipped(_ footer: TimelineFooterView) {
        let layout = collectionView.collectionViewLayout
        guard let current = collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionFooter, at: IndexPath(item: 0, section: 0)) else { return }
        let preferred = footer.preferredLayoutAttributesFitting(current)
        guard preferred.size.height > current.size.height, layout.shouldInvalidateLayout(forPreferredLayoutAttributes: preferred, withOriginalAttributes: current) else { return }
        layout.invalidateLayout(with: layout.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: current))
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard headerView == nil, dataSource.snapshot().numberOfItems == 0 else {
            contentUnavailableConfiguration = nil
            return
        }
        contentUnavailableConfiguration = contentUnavailableConfiguration(for: contentState)
    }

    /// 投稿が1件もないときに、タイムラインの全面に出す表示。
    func contentUnavailableConfiguration(for state: ContentState) -> UIContentUnavailableConfiguration {
        switch state {
        case .loading:
            return UIContentUnavailableConfiguration.loading()
        case .loaded:
            return emptyConfiguration(text: texts.empty, secondaryText: texts.emptyDetail)
        case .regenerating:
            return emptyConfiguration(
                text: TimelineScreenTexts.regeneratingTitle,
                secondaryText: TimelineScreenTexts.regeneratingDetail
            )
        case .failed(let failure):
            var configuration = emptyConfiguration(text: TimelineScreenTexts.loadFailure, secondaryText: nil, failure: failure)
            configuration.secondaryAttributedText = failure.attributedText(textStyle: .body)
            return configuration
        case .unavailable:
            // 再読み込みしても読めないので、再試行のボタンは置かない。
            var configuration = UIContentUnavailableConfiguration.empty()
            configuration.text = texts.unavailable
            return configuration
        }
    }

    /// 投稿がない状態から再読み込みできるよう、どの表示にも再試行ボタンを置く。
    private func emptyConfiguration(text: String, secondaryText: String?, failure: ErrorPresentation? = nil) -> UIContentUnavailableConfiguration {
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.text = text
        configuration.secondaryText = secondaryText
        configuration.button = .borderedTinted()
        configuration.button.title = failure.map { TimelineScreenTexts.recovery(from: $0) } ?? TimelineScreenTexts.reload
        configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.recover(from: failure) }
        return configuration
    }

    /// 失敗表示のボタンを選択したとき。ログアウトされていれば、再試行しても読めないので、ログインし直す。
    private func recover(from failure: ErrorPresentation?) {
        if let account = failure?.loggedOutAccount {
            onLogIn?(account)
        } else {
            onRetry?()
        }
    }

    /// 違和感レポートに含める、スクロール位置と表示中の投稿の状態。
    func stateDump() -> String {
        let visibleIDs = collectionView.indexPathsForVisibleItems.sorted().compactMap { dataSource.itemIdentifier(for: $0) }.map(Self.label)
        let anchor = currentAnchor()
        return """
        items: \(dataSource.snapshot().numberOfItems)
        contentOffset.y: \(collectionView.contentOffset.y)
        contentSize.height: \(collectionView.contentSize.height)
        adjustedContentInset.top: \(collectionView.adjustedContentInset.top)
        contentInset.top: \(collectionView.contentInset.top) refreshing: \(refreshControl.isRefreshing) refreshFrame: \(refreshControl.frame)
        visibleItems: \(visibleIDs.joined(separator: ", "))
        anchor: \(anchor.map { "\(Self.label($0.id)) distanceFromVisibleTop=\($0.distanceFromVisibleTop)" } ?? "nil")
        lastScrollDirection: \(lastScrollDirection.map { "\($0)" } ?? "nil")
        contentState: \(contentState.dumpLabel)
        footerState: \(footerState.dumpLabel)
        isAtTop: \(isAtTop)
        unreadCount: \(unreadCount)
        loadingGaps: \(loadingGapIDs.sorted().joined(separator: ", "))
        failedGaps: \(gapFailures.keys.sorted().joined(separator: ", "))
        showingMenu: \(isShowingMenu) heldEntries: \(heldEntries.map { "\($0.entries.count)" } ?? "nil")
        """
    }

    /// ログと状態ダンプで要素を示す表記。投稿はID、ギャップは`gap-`で始まるID。
    private static func label(_ id: ItemID) -> String {
        switch id {
        case .status(let id): id
        case .gap(let id): id
        case .notification(let id): "notification-\(id)"
        case .pinned(let id): "pinned-\(id)"
        case .unreadable(let id): "unreadable-\(id)"
        case .account(let id): "account-\(id)"
        case .notificationRequest(let id): "notificationRequest-\(id)"
        case .search(let id): "search-\(SearchRow.dumpLabel(ofID: id))"
        }
    }

    /// 表示している投稿のID。上から順。ギャップは含めない。
    var displayedStatusIDs: [Status.ID] {
        dataSource.snapshot().itemIdentifiers.compactMap { id in
            if case .status(let statusID) = id { statusID } else { nil }
        }
    }

    /// 表示している要素のID。上から順。
    var displayedItemIDs: [ItemID] {
        dataSource.snapshot().itemIdentifiers
    }

    func itemIdentifier(at indexPath: IndexPath) -> ItemID? {
        dataSource.itemIdentifier(for: indexPath)
    }

    func entry(for id: ItemID) -> TimelineEntry? {
        entries[id]
    }

    /// タイムラインの位置にある要素。
    func itemID(at indexPath: IndexPath) -> ItemID? {
        dataSource.itemIdentifier(for: indexPath)
    }

    /// 違和感レポートの操作の記録に残す、画面の名前。
    var screenName: String {
        texts.dumpName
    }

    /// タイムラインの行にいる、そのIDのアカウント。いなければnil。
    func account(withID id: String) -> Account? {
        entries.values.account(withID: id)
    }

    /// タイムラインの投稿のメンションのうち、リンク先が`url`の人。本文のメンションのリンクにはIDがないため、投稿のメンションから引く。
    func mention(withURL url: URL) -> Mention? {
        entries.values.mention(withURL: url)
    }

    /// 要素の行。表示中か先読みで準備済みのセルがなければnil。
    func cell(for id: ItemID) -> UICollectionViewCell? {
        dataSource.indexPath(for: id).flatMap(collectionView.cellForItem(at:))
    }

    private func makeNewArrivalsButton() -> UIButton {
        var configuration = UIButton.Configuration.prominentGlass()
        configuration.cornerStyle = .capsule
        configuration.image = UIImage(systemName: "arrow.up")
        // ボタンが件数の文字に合わせて決める矢印の大きさを、一段小さくする。既定のままでは件数より大きく見えるため。
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(scale: .small)
        configuration.imagePadding = 1
        configuration.buttonSize = .small
        let button = TintFollowingButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            // 慣性で動いている途中なら、それまでのスクロールが先に記録されるよう、動かしてから記録する。
            scrollToNewest()
            UserAction.tapNewArrivals(screen: texts.dumpName).record()
        })
        // Macでウィンドウが前面にない間は、色付きの背景が淡い灰色に変わる。白い文字のままでは読めないため、文字色を背景に合わせる。
        // 色は動的な色で渡さず、前面かどうかが変わったところで決め直す。Macでは、ボタンが色を解決するtintの変化のコールバックが、
        // 前面かどうかの変化より先に届くため、動的な色では1回前の状態の色が残り、青い背景に黒い文字になる（issue #1と同じずれ）。
        button.configurationUpdateHandler = { button in
            (button as? TintFollowingButton)?.appliesGlassAccent()
            if button.traitCollection.activeAppearance == .inactive {
                button.configuration?.baseForegroundColor = .label
            }
        }
        button.registerForTraitChanges([UITraitActiveAppearance.self]) { (button: UIButton, _) in
            button.setNeedsUpdateConfiguration()
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isHidden = true
        button.alpha = 0
        return button
    }

    /// 投稿がタイムラインにあれば、覆われていない表示領域の下端に来るまでスクロールする。返信先のラベルから、書いている入力欄のすぐ上に返信先を出すために使う。
    /// 同じ投稿が元の投稿とブースト、通知などで何か所にも並ぶことがあるため、まず返信を選んだ要素そのもの（ブーストならブーストのID）を探し、
    /// なければ中身が同じ投稿（`displayedID`、ブーストなら元の投稿のID）を探す。タイムラインになければ動かさずにfalseを返す。
    @discardableResult
    func scrollToStatus(_ statusID: Status.ID, displayedID: Status.ID? = nil, at position: UICollectionView.ScrollPosition = .bottom, animated: Bool = true) -> Bool {
        let displayedID = displayedID ?? statusID
        let ids = displayedItemIDs
        // 固定投稿は、同じ投稿が下のタイムラインにも並ぶことがあり、IDでは見分けられない。上にある固定投稿の方へ移る。
        let chosen = ids.first { entries[$0]?.targetStatus?.id == statusID }
        let found = chosen ?? ids.first { entries[$0]?.targetStatus?.displayed.id == displayedID }
        guard let found, let indexPath = dataSource.indexPath(for: found) else { return false }
        if animated {
            // 最上部へ動かしている途中なら、速さを持ち越して行き先だけ替える。
            startSpringScroll(
                to: .item(found, position),
                duration: tuning.value(of: TuningCatalog.scrollToStatusDuration),
                bounce: tuning.value(of: TuningCatalog.scrollToStatusBounce)
            )
        } else {
            // 最上部へ動かしている途中なら、それをやめる。続けると、投稿へ動かした位置と取り合う。
            stopSpringScroll()
            collectionView.scrollToItem(at: indexPath, at: position, animated: false)
        }
        return true
    }

    /// アプリ内のSafariを全画面に広げて、タイムラインを覆っている。
    private var isCoveredByInAppBrowser = false

    /// アプリ内のSafariは後ろにタイムラインを残したまま全画面に広がるため、広げている間はタイムラインの投稿を見たと報告しない。
    /// 中くらいの高さに戻したら、そこで見えている投稿を報告し直す。
    func setCoveredByInAppBrowser(_ covered: Bool) {
        guard isCoveredByInAppBrowser != covered else { return }
        isCoveredByInAppBrowser = covered
        if covered {
            onVisibleUnsettledStatusesChange?([])
        } else {
            reportVisibleItems()
        }
    }

    /// 表示中の要素を報告し直すかを決めるために最後に見た、タイムラインの下端の余白。投稿欄のカプセルなどが覆う分も入る。
    private var reportedBottomInset: CGFloat = 0

    /// タイムラインを置いたウィンドウが前面にない。Macでほかのアプリを使っている間や、iPhoneでコントロールセンターを開いている間など。
    private(set) var isWindowInactive = false

    /// ウィンドウが前面にない間は、タイムラインが画面に出ていても見ているとは限らないため、使う人がスクロールしたときのほかは、投稿を見たと報告しない。
    /// 既読位置はほかの端末と同期するため、前面にないMacで見たことにすると、iPhoneで開いたときに読んでいない新着まで既読になる。
    /// Macでは前面にないウィンドウもスクロールでき、スクロールしたなら見ているので報告する。前面に戻ったら、そこで見えている投稿を報告し直す。
    func setWindowInactive(_ inactive: Bool) {
        guard isWindowInactive != inactive else { return }
        isWindowInactive = inactive
        logger.info("window inactive=\(inactive, privacy: .public)")
        if inactive {
            onVisibleUnsettledStatusesChange?([])
        } else {
            reportVisibleItems()
        }
    }

    /// スレッドでは、選択した投稿を表示領域の上端まで上げられるだけの余白を、タイムラインの下に足す。
    /// 投稿欄のカプセルなどが下端を覆う分は、ナビゲーションがsafe areaに入れるので、ここでは足さない。
    /// 投稿を選んでいる間は、投稿欄がカプセルを隠して覆う高さを0と知らせるので、ここで分けない。
    /// スレッドでは並べ直すたびに測り直すので、アクションバーの開閉、注意書きの開閉、長い本文の展開などの経路ごとには呼ばない。
    /// 並べ終えたあとに呼ぶときは、`layingOut`をfalseにして、並べ直さずに測る。
    private func updateBottomInset(layingOut: Bool = true) {
        guard isViewLoaded else { return }
        let fill = threadFocusBottomFill(layingOut: layingOut)
        guard collectionView.contentInset.bottom != fill else { return }
        collectionView.contentInset.bottom = fill
    }

    /// 選択した投稿から下の行が表示領域の高さに足りない分。足りないと、選択した投稿を選択した位置に置いたままにできず、タイムラインが端まで戻ってしまうため。
    private func threadFocusBottomFill(layingOut: Bool) -> CGFloat {
        guard let threadFocusID, let indexPath = dataSource.indexPath(for: .status(threadFocusID)) else { return 0 }
        if layingOut {
            collectionView.layoutIfNeeded()
        }
        guard let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return 0 }
        let visibleHeight = collectionView.bounds.height - collectionView.adjustedContentInset.top - view.safeAreaInsets.bottom
        return max(visibleHeight - (collectionView.contentSize.height - frame.minY), 0)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBottomInset()
    }

    /// 新着ボタン、タブの選び直し、ステータスバーのタップで、最上部へ戻る。
    func scrollToNewest() {
        // 慣性で動いている途中にこちらで動かすと、止まりの通知が来ないため、ここまでのスクロールを記録する。
        recordScroll()
        isScrollingToNewestByUser = true
        scrollToTop(
            duration: tuning.value(of: TuningCatalog.scrollToTopDuration),
            bounce: tuning.value(of: TuningCatalog.scrollToTopBounce)
        )
    }

    /// スプリングで動かす行き先。
    private enum SpringScrollDestination: Equatable {
        case top
        /// 行が表示領域の`position`に来る位置。
        case item(ItemID, UICollectionView.ScrollPosition)
    }

    /// 最上部へスプリングで動かす。
    private func scrollToTop(duration: TimeInterval, bounce: Double) {
        startSpringScroll(to: .top, duration: duration, bounce: bounce)
    }

    /// 行き先へスプリングで動かす。UIKitのスクロールのアニメーションは時間も曲線も変えられないため、毎フレーム位置を置く。
    ///
    /// まだ表示していないセルは見積もりの高さで並び、表示されたときに実寸へ変わる。上のセルが変わるとUICollectionViewがそのぶん位置を補正し、
    /// 行き先の行の位置も変わる。動いている途中に新着を足したときも、読んでいる位置を保つためにずらす。
    /// 毎フレーム行き先を測り直し、ずれた位置から速さを持ち越して向かうため、中身は飛ばず、止まり直しもしない。
    /// UIKitのアニメーションは動き始めに見積もりで行き先を決めるため、途中でフレームが飛ぶと、行き先の行が画面の外に残ることがある。
    /// すでに動かしていれば、速さを持ち越して行き先と時間とバウンスだけ替える。動いている途中に指が触れたら止め、指の操作に任せる。
    private func startSpringScroll(to destination: SpringScrollDestination, duration: TimeInterval, bounce: Double) {
        springScrollDestination = destination
        springScroll = SpringScroll(duration: duration, bounce: bounce, velocity: springScroll?.velocity ?? 0)
        if springScrollTicker == nil {
            // 慣性で動いている途中なら止める。止めないと、慣性で動かす位置と取り合う。
            collectionView.setContentOffset(collectionView.contentOffset, animated: false)
            // 動いている途中にこの画面が閉じられて解放されたら、続けないと返して止めさせる。
            let ticker = FrameTicker(source: frameSource) { [weak self] elapsed in
                guard let self else { return false }
                stepSpringScroll(elapsed: elapsed)
                return springScrollTicker != nil
            }
            springScrollTicker = ticker
            springScrollInterruption.isEnabled = true
            ticker.start()
        }
        updateNewArrivalsButtonVisibility()
    }

    /// 最上部にいるときのスクロール位置。
    private var topOffset: CGFloat {
        -collectionView.adjustedContentInset.top
    }

    private func stepSpringScroll(elapsed: CFTimeInterval) {
        // 指が触れた時点で止める。ドラッグが始まるのを待つと、触れてから指が動くまでの間も動き続け、指の下で中身がずれる。
        // 行き先の行がタイムラインからなくなったときも止める。
        guard !collectionView.isTracking, var scroll = springScroll, let target = springScrollTarget() else {
            stopSpringScroll()
            return
        }
        let next = scroll.step(from: collectionView.contentOffset.y, toward: target, by: elapsed)
        springScroll = scroll
        guard !scroll.isSettled(at: next, target: target) else {
            didFinishSpringScroll(at: target)
            return
        }
        collectionView.contentOffset.y = next
    }

    /// 行き先のスクロール位置。行き先の行がなければnil。セルが実寸へ変わると行の位置も変わるため、毎フレーム測り直す。
    private func springScrollTarget() -> CGFloat? {
        guard case .item(let id, let position) = springScrollDestination else { return topOffset }
        guard let indexPath = dataSource.indexPath(for: id),
              let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
        else { return nil }
        let inset = collectionView.adjustedContentInset
        let visibleHeight = collectionView.bounds.height - inset.top - inset.bottom
        let offset = switch position {
        case .top: frame.minY - inset.top
        case .centeredVertically: frame.midY - inset.top - visibleHeight / 2
        default: frame.maxY - inset.top - visibleHeight
        }
        let maxOffset = max(collectionView.contentSize.height + inset.bottom - collectionView.bounds.height, topOffset)
        return min(max(offset, topOffset), maxOffset)
    }

    /// 落ち着いたら行き先にそろえる。新着ボタンは、見えた投稿を既読にしてから出し直す。先に出すと、既読になるまでの一瞬だけ出てしまう。
    private func didFinishSpringScroll(at target: CGFloat) {
        endSpringScroll()
        collectionView.contentOffset.y = target
        reportVisibleItemsAfterLayout()
        updateNewArrivalsButtonVisibility()
        reportInteractionSettled()
    }

    /// 途中で止めたら、止まった位置で「↑」を決め直す。最上部へ戻る間は外しているため。
    private func stopSpringScroll() {
        endSpringScroll()
        updateNewArrivalsButtonVisibility()
        updateNewArrivalsButtonArrow()
    }

    private func endSpringScroll() {
        springScrollTicker?.stop()
        springScrollTicker = nil
        springScroll = nil
        isScrollingToNewestByUser = false
        // 触れて止めたときは、指が離れるまで有効のままにする。途中で無効にすると、止めた指のタッチが中身に渡る。
        if !springScrollInterruption.isHolding {
            springScrollInterruption.isEnabled = false
        }
    }

    /// 最上部へスプリングで動かしている。
    var isScrollingToTop: Bool {
        springScrollTicker != nil && springScrollDestination == .top
    }

    private func makeSpringScrollInterruption() -> TouchHoldGestureRecognizer {
        let recognizer = TouchHoldGestureRecognizer()
        recognizer.isEnabled = false
        recognizer.delegate = self
        recognizer.onHold = { [weak self] in self?.stopSpringScroll() }
        recognizer.onRelease = { [weak self] in
            guard let self, springScrollTicker == nil else { return }
            springScrollInterruption.isEnabled = false
            // 止めた指をドラッグせずに離すと、スクロールが止まったコールバックが来ないので、ここで知らせる。ドラッグしたなら、そのコールバックに任せる。
            guard !isUserScrolling else { return }
            reportInteractionSettled()
        }
        return recognizer
    }

    /// 表示領域に近づいたギャップを報告する。どこまで近づいたら、どちらの端から読ませるかは`TimelineLoadTrigger`が決める。
    private func reportApproachingGaps() {
        guard let onGapApproach, !isRestoringAnchor, !isScrollingToTop, !gapIDs.isEmpty else { return }
        let visibleRect = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        let gaps = gapIDs.filter { !loadingGapIDs.contains($0) }.compactMap { gapID -> (id: String, frame: CGRect)? in
            guard let indexPath = dataSource.indexPath(for: .gap(gapID)),
                  let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
            else { return nil }
            return (gapID, frame)
        }
        let isScrolling = collectionView.isTracking || collectionView.isDecelerating
        for gap in TimelineLoadTrigger.approachingGaps(gaps, in: visibleRect, scrollDirection: isScrolling ? lastScrollDirection : nil, tuning: tuning) {
            onGapApproach(gap.id, gap.direction)
        }
    }

    /// スクロールが止まったときに、レイアウトを確定させてから表示中の要素を報告し直す。
    /// スクロールの通知の時点では表示中のセルが前のフレームのままで、遠くから一気に動くと、
    /// 最後の通知に止まった位置の要素が入らないため。
    private func reportVisibleItemsAfterLayout(byUser: Bool = false) {
        collectionView.layoutIfNeeded()
        reportVisibleItems(byUser: byUser)
    }

    /// 表示中の投稿と通知を報告する。どの行を含めるかと、どんな間は報告しないかは`ReadVisibility`が決める。ナビゲーションバーの下に隠れている部分は数えない。
    /// レイアウト中に位置を戻している間は、行が仮の位置にあるので報告しない。
    func reportVisibleItems(byUser: Bool = false) {
        let isShown = viewIfLoaded?.window != nil && !isCoveredByMediaViewer && !isCoveredByInAppBrowser
        guard !isRestoringAnchor, ReadVisibility.shouldReport(isShown: isShown, isWindowActive: !isWindowInactive, byUser: byUser) else { return }
        let visibleRect = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        let rows = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> (id: ItemID, frame: CGRect)? in
            guard let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame, let id = dataSource.itemIdentifier(for: indexPath) else { return nil }
            return (id, frame)
        }
        let ids = ReadVisibility.visibleIDs(of: rows, in: visibleRect)
        onVisibleStatusesChange?(ids.compactMap { id in
            if case .status(let statusID) = id { statusID } else { nil }
        })
        onVisibleNotificationsChange?(ids.compactMap { id in
            if case .notification(let notificationID) = id { notificationID } else { nil }
        })
        onVisibleUnsettledStatusesChange?(unsettledStatuses(among: ids))
        prefetchMediaIfSettled(among: ids)
    }

    /// スクロールが止まっていれば、`ids`の行に出ている画像をプリフェッチする（docs/image-loading.mdの「ビューアで開く画像のプリフェッチ」）。
    /// 動いている間は止め、流し見で通り過ぎた投稿を読まない。止まったときに差し替え、画面から外れた画像の読み込みを止める。
    private func prefetchMediaIfSettled(among ids: [ItemID]) {
        guard let mediaPrefetcher else { return }
        guard !collectionView.isTracking, !collectionView.isDragging, !collectionView.isDecelerating, springScroll == nil else {
            mediaPrefetcher.prefetch([])
            return
        }
        let groups = ids.flatMap { id -> [(attachments: [MediaAttachment], originServer: String?)] in
            guard let indexPath = dataSource.indexPath(for: id), let contentView = collectionView.cellForItem(at: indexPath)?.contentView else { return [] }
            let post = contentView as? PostContentView
            let grids = [post?.mediaGrid, post?.embedMediaGrid, (contentView as? NotificationContentView)?.mediaGrid]
            return grids.compactMap { $0?.content }.map { (attachments: $0.attachments, originServer: $0.originServer) }
        }
        mediaPrefetcher.prefetch(groups)
    }

    /// `ids`の行のうち、取り直す理由のある投稿。理由は、その行に出している部品のものだけを数える。
    /// 通知でカードを出さない行などを除くため、組み立てた中身で見分ける。
    private func unsettledStatuses(among ids: [ItemID]) -> [Status] {
        ids.compactMap { id -> Status? in
            guard let indexPath = dataSource.indexPath(for: id),
                  let configuration = collectionView.cellForItem(at: indexPath)?.contentConfiguration as? PostContentConfiguration,
                  let status = status(for: id)?.displayed
            else { return nil }
            var shown: StatusRefreshNeeds = []
            if configuration.card != nil { shown.insert(.linkCard) }
            if configuration.embed != nil { shown.insert(.pendingQuote) }
            guard !shown.isEmpty else { return nil }
            // スクロールのたびに呼ばれるので、カードは行を組み立てたときに作ったものを使う。
            return StatusRefreshNeeds(status, card: configuration.card?.card).isDisjoint(with: shown) ? nil : status
        }
    }

    private func makeLayout() -> UICollectionViewLayout {
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.footerMode = isAppearancePreview ? .none : .supplementary
        if !drawsListBackground {
            configuration.backgroundColor = .clear
        }
        configuration.headerMode = headerView == nil ? .none : .supplementary
        // ヘッダー画像をナビゲーションバーのすぐ下から置く。
        configuration.headerTopPadding = 0
        // 線で下の行とつながっている行も、区切り線を出さない。つながった行を1つの会話として見せるため。
        configuration.itemSeparatorHandler = { [weak self] indexPath, separator in
            guard let self, let id = self.dataSource.itemIdentifier(for: indexPath) else { return separator }
            // 線は本文の左端から引く。アバターの下を空けるときは、アバターの列に線を入れない。決まりはdocs/post-layout.mdの「区切り線と返信をつなぐ線」にある。
            var separator = self.listStyle.separator(
                separator,
                isFirst: indexPath.item == 0,
                isLast: self.dataSource.itemIdentifier(for: IndexPath(item: indexPath.item + 1, section: indexPath.section)) == nil,
                leading: self.entries[id].map { self.separatorLeadingInset(for: $0) },
                joinsNext: self.replyConnections[id]?.below == true
            )
            guard self.renderValues.post.row.showsSeparators else {
                self.drawSeparatorUnderReactionGlow(&separator, id: id, at: indexPath)
                return separator
            }
            // 検索の結果の見出しは、連絡先アプリの見出しと同じく、上に線を引かず、下に左右の余白を空けた線を引く。
            // 見出しの上は空きで区切るため、直前の行の下の線も消す。
            let headingInsets = NSDirectionalEdgeInsets(top: 0, leading: self.renderValues.rowMargins.leading, bottom: 0, trailing: self.renderValues.rowMargins.trailing)
            if self.isSearchHeading(id) {
                separator.topSeparatorVisibility = .hidden
                separator.bottomSeparatorInsets = headingInsets
            }
            if indexPath.item > 0, let previous = self.dataSource.itemIdentifier(for: IndexPath(item: indexPath.item - 1, section: indexPath.section)), self.isSearchHeading(previous) {
                separator.topSeparatorInsets = headingInsets
            }
            if let next = self.dataSource.itemIdentifier(for: IndexPath(item: indexPath.item + 1, section: indexPath.section)), self.isSearchHeading(next) {
                separator.bottomSeparatorVisibility = .hidden
            }
            self.drawSeparatorUnderReactionGlow(&separator, id: id, at: indexPath)
            return separator
        }
        // 保留中の通知の行は、右へスワイプで受け入れ、左へスワイプで無視する。決まりはdocs/notification-filter.mdにある。
        // 投稿の行は、設定で割り当てた項目を出す。決まりはdocs/object-actions.mdの「投稿のスワイプ」にある。
        configuration.leadingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard self?.isAppearancePreview == false else { return nil }
            return self?.notificationRequestSwipe(at: indexPath, .accept) ?? self?.postSwipe(at: indexPath, side: .leading)
        }
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard self?.isAppearancePreview == false else { return nil }
            return self?.notificationRequestSwipe(at: indexPath, .dismiss) ?? self?.accountRemovalSwipe(at: indexPath) ?? self?.recentSearchSwipe(at: indexPath)
                ?? self?.postSwipe(at: indexPath, side: .trailing)
        }
        return UICollectionViewCompositionalLayout { _, environment in
            let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
            // plainのリストはフッターを表示範囲の下端に貼り付ける。貼り付いたフッターは、中身がなくてもタブバーのすぐ上を覆ってタップを吸うため、タイムラインの末尾に置く。
            for item in section.boundarySupplementaryItems {
                item.pinToVisibleBounds = false
            }
            return section
        }
    }

    /// 保留中の通知の行のスワイプ。ほかの行ではnil。行を消すのは送れてからなので、スワイプした行はいったん戻す。
    private func notificationRequestSwipe(at indexPath: IndexPath, _ decision: NotificationRequestDecision) -> UISwipeActionsConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath), case .notificationRequest(let request) = entries[id], let onDecision = onNotificationRequestDecision else { return nil }
        let action = switch decision {
        case .accept:
            UIContextualAction(style: .normal, title: decision.title) { _, _, completion in
                onDecision(.accept, request)
                completion(false)
            }
        case .dismiss:
            UIContextualAction(style: .destructive, title: decision.title) { _, _, completion in
                onDecision(.dismiss, request)
                completion(false)
            }
        }
        switch decision {
        case .accept:
            action.image = UIImage(systemName: "checkmark")
            action.backgroundColor = .systemGreen
        case .dismiss:
            action.image = UIImage(systemName: "xmark")
        }
        return UISwipeActionsConfiguration(actions: [action])
    }

    /// 人の行を左へスワイプして外す。`onRemoveAccount`を渡した画面でだけ出す。行を消すのは外せてからなので、スワイプした行はいったん戻す。
    private func accountRemovalSwipe(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath), case .account(let account) = entries[id], let onRemoveAccount else { return nil }
        let action = UIContextualAction(style: .destructive, title: accountRemoval.title) { _, _, completion in
            onRemoveAccount(account)
            completion(false)
        }
        action.image = UIImage(systemName: accountRemoval.symbolName)
        return UISwipeActionsConfiguration(actions: [action])
    }

    /// 検索の結果と候補の見出しの行か。
    private func isSearchHeading(_ id: ItemID) -> Bool {
        if case .search(let row) = entries[id] { row.isHeading } else { false }
    }

    /// 最近の検索の行のスワイプ。ほかの行ではnil。
    private func recentSearchSwipe(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = dataSource.itemIdentifier(for: indexPath), case .search(.recent(let query)) = entries[id], let onRemove = onRemoveRecentSearch else { return nil }
        let action = UIContextualAction(style: .destructive, title: SearchScreenTexts.removeRecent) { _, _, completion in
            onRemove(query)
            completion(true)
        }
        return UISwipeActionsConfiguration(actions: [action])
    }

    /// 光っている投稿の下の区切り線は、UIKitの線の代わりに、光の下に敷く線で引く。UIKitの線は光の手前に描かれ、光源に重なると灰色に濁るため。決まりはdocs/reaction-glow.mdにある。
    /// 取り消した光が消えていく間も、光の下に敷いた線のままにする。
    private func drawSeparatorUnderReactionGlow(_ separator: inout UIListSeparatorConfiguration, id: ItemID, at indexPath: IndexPath) {
        let content = collectionView.cellForItem(at: indexPath)?.contentView as? any ReactionGlowHosting
        let shown = status(for: id)?.displayed
        let isLit = shown?.favourited == true || shown?.reblogged == true || content?.isShowingReactionGlow == true
        let leading = isLit && separator.bottomSeparatorVisibility != .hidden ? separator.bottomSeparatorInsets.leading : nil
        reactionGlowSeparatorLeadings[id] = leading
        content?.setReactionGlowSeparator(leading: leading)
        if isLit {
            separator.bottomSeparatorVisibility = .hidden
        }
    }

    /// 区切り線を引き始める、行の左端からの長さ。行の本文の左端にする。
    func separatorLeadingInset(for entry: TimelineEntry) -> CGFloat {
        let values = renderValues
        let textColumn = values.textColumnLeading
        switch entry {
        case .status(let status), .pinned(let status):
            // 注意書きの開閉で本文の有無が変わっても、区切り線の位置は変えない。
            return values.postSeparatorLeading(baseLayout(for: status))
        case .notification(let notification):
            // メンションなどは投稿の行として描くので、投稿と同じ。ほかの通知の行は、アバターの列の右に文字を置く。
            return notification.layout == .post && notification.status != nil ? values.postSeparatorLeading : values.notificationTextColumnLeading
        case .account, .notificationRequest:
            return textColumn
        case .search:
            // システムのリストの部品で組む行。投稿や人の行と揃えるため、文字の列から引く。
            return textColumn
        case .gap, .unreadable:
            // システムのリストの部品で組む行。任せると、ギャップの行は行の余白から、読めなかった投稿の行はアイコンの右の文字から引き、右端も手前で止まって投稿の行の線と揃わないため、文字の列から引く。
            return textColumn
        }
    }

    /// クラッシュした投稿の行を、読めない行に差し替える。決まりはdocs/crash-quarantine.mdにある。
    private func quarantined(_ entry: TimelineEntry) -> TimelineEntry {
        guard !isAppearancePreview, let statusID = entry.quarantinableStatusID, crashGuard.isQuarantined(statusID) else { return entry }
        if let url = entry.targetStatus?.displayed.url {
            notices?.quarantinedPageURLs[statusID] = url
        }
        return .unreadable(UnreadableItem(id: statusID, url: nil, isCrashQuarantined: true))
    }

    private func configure(_ cell: TimelineCell, for entry: TimelineEntry, id: ItemID) {
        cell.discardShrinkSnapshot()
        switch entry {
        case .status(let status):
            cell.contentConfiguration = contentConfiguration(for: status, itemID: id, base: cell.defaultContentConfiguration())
        case .pinned(let status):
            cell.contentConfiguration = contentConfiguration(for: status, isPinned: true, itemID: id, base: cell.defaultContentConfiguration())
        case .gap(let gap):
            cell.contentConfiguration = gapContentConfiguration(
                isLoading: loadingGapIDs.contains(gap.id),
                failure: gapFailures[gap.id],
                base: cell.defaultContentConfiguration()
            )
        case .notification(let notification):
            cell.contentConfiguration = contentConfiguration(for: notification, itemID: id, base: cell.defaultContentConfiguration())
        case .unreadable(let item):
            cell.contentConfiguration = unreadableContentConfiguration(for: item, base: cell.defaultContentConfiguration())
        case .account(let account):
            cell.contentConfiguration = accountConfiguration(for: account, base: cell.defaultContentConfiguration())
        case .notificationRequest(let request):
            cell.contentConfiguration = notificationRequestConfiguration(for: request, base: cell.defaultContentConfiguration())
        case .search(let row):
            cell.contentConfiguration = searchRowConfiguration(for: row, base: cell.defaultContentConfiguration())
            if row == .recentsHeading {
                cell.accessories = [.customView(configuration: .init(customView: removeAllRecentSearchesButton(), placement: .trailing()))]
            }
        }
        // 投稿の設定はセルの選択状態で変わらない。標準のリスト行にはUIKitの状態更新を残す。
        cell.automaticallyUpdatesContentConfiguration = !(cell.contentConfiguration is PostContentConfiguration)
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Section, ItemID> {
        let registration = UICollectionView.CellRegistration<TimelineCell, ItemID> { [weak self] cell, _, id in
            guard let self, let entry = self.entries[id] else { return }
            registeredCells.add(cell)
            // 別の行を出し始めたセルは、中身を動きの外で並べる。Macでウインドウの幅を変えたときのように、タイムラインが動きの中で並べ直すと、
            // 初めて画面に入った行の写真やボタンまで動きに乗り、大きさ0の左上から滑ってきて見えるため。
            // 同じ行の再描画（リンクカードが届いたときなど）は、これまでどおり呼んだ側の動きに任せる。
            let startsNewRow = cell.itemID != id
            cell.itemID = id
            cell.crashGuard = self.crashGuard
            cell.crashMarkID = isAppearancePreview ? nil : entry.quarantinableStatusID
            self.crashGuard.mark(cell.crashMarkID)
            #if DEBUG
            if cell.crashMarkID != nil { DebugFaults.crashIfRequestedOnRow() }
            #endif
            cell.tuning = self.tuning
            // 付属のボタンを置くのは最近の検索の見出しだけなので、ほかの行に使い回したセルに残さない。ふだんの行では触らない。
            if !cell.accessories.isEmpty {
                cell.accessories = []
            }
            FrameWork.measure("\(entry.rowKind.rawValue).configure") { self.configure(cell, for: entry, id: id) }
            (cell.contentView as? any ReactionGlowHosting)?.setReactionGlowSeparator(leading: self.reactionGlowSeparatorLeadings[id])
            cell.sizingTrace.row = entry.rowKind
            cell.updateSizingParts(from: cell.contentConfiguration)
            cell.setSelectionMark(self.selectionMark(for: id))
            if startsNewRow {
                UIView.performWithoutAnimation { cell.layoutIfNeeded() }
            }
        }
        let footerRegistration = UICollectionView.SupplementaryRegistration<TimelineFooterView>(
            elementKind: UICollectionView.elementKindSectionFooter
        ) { [weak self] footer, _, _ in
            footer.onRecover = { self?.recover(from: $0) }
            self?.configure(footer)
        }
        let headerRegistration = UICollectionView.SupplementaryRegistration<TimelineHeaderContainerView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] container, _, _ in
            container.host(self?.headerView)
        }
        let dataSource = UICollectionViewDiffableDataSource<Section, ItemID>(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            if kind == UICollectionView.elementKindSectionHeader {
                return FrameWork.measure("header.dequeue") { collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath) }
            }
            return collectionView.dequeueConfiguredReusableSupplementary(using: footerRegistration, for: indexPath)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, ItemID>()
        snapshot.appendSections([.main])
        FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: false) }
        return dataSource
    }

    private func configure(_ footer: TimelineFooterView) {
        // ヘッダーのあるタイムラインでは、投稿がないことも全面の表示ではなくフッターで示す。ヘッダーのないタイムラインでは全面の表示が示すので、フッターには出さない。
        // データソースを作る途中でも呼ばれるため、データソースではなく表示中の要素から数える。
        let reachedEndText = entries.isEmpty ? (headerView == nil ? "" : texts.empty) : texts.reachedEnd
        footer.apply(shownFooterState, reachedEndText: reachedEndText)
    }

    /// ヘッダーのあるタイムラインに行がない間は、全面に出す読み込み中と失敗を、フッターに出す。
    private var shownFooterState: FooterState {
        guard headerView != nil, entries.isEmpty else { return footerState }
        return switch contentState {
        case .loading: .loading
        case .failed(let failure): .failed(failure)
        case .loaded, .regenerating, .unavailable: footerState
        }
    }

    /// 読めなかった投稿や通知の行。読めなかったことを隠さず、開けるならブラウザで開けることを示す。
    func unreadableContentConfiguration(for item: UnreadableItem, base: UIListContentConfiguration) -> UIListContentConfiguration {
        var content = base
        content.image = UIImage(systemName: "exclamationmark.triangle")
        content.imageProperties.tintColor = .secondaryLabel
        content.text = texts.unreadable
        content.textProperties.color = .secondaryLabel
        content.secondaryText = TimelineScreenTexts.unreadableDetail(isCrashQuarantined: item.isCrashQuarantined, opensInBrowser: item.url != nil)
        content.secondaryTextProperties.color = .secondaryLabel
        return content
    }

    /// 検索結果のうち、投稿とユーザー以外の行。決まりはdocs/search.mdにある。
    func searchRowConfiguration(for row: SearchRow, base: UIListContentConfiguration) -> UIListContentConfiguration {
        var content = base
        switch row {
        case .heading(let category):
            content = UIListContentConfiguration.header()
            content.text = category.title
        case .hashtag(let hashtag):
            content.image = UIImage(systemName: "number")
            content.imageProperties.tintColor = .secondaryLabel
            content.text = "#\(hashtag.name)"
            content.textProperties.numberOfLines = 1
        case .showAll:
            content.text = SearchScreenTexts.showAll
            content.textProperties.color = .tintColor
        case .failed(_, let failure):
            showFailure(failure, in: &content)
        case .action(let action):
            content.image = UIImage(systemName: action.symbolName)
            content.text = action.title
            content.textProperties.numberOfLines = 1
        case .recentsHeading:
            content = UIListContentConfiguration.header()
            content.text = SearchScreenTexts.recentsHeading
        case .recent(let query):
            content.image = UIImage(systemName: "clock.arrow.circlepath")
            content.imageProperties.tintColor = .secondaryLabel
            content.text = query
            content.textProperties.numberOfLines = 1
        }
        return content
    }

    /// 最近の検索の見出しに添える「消去」。
    private func removeAllRecentSearchesButton() -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = SearchScreenTexts.clearRecents
        configuration.contentInsets = .zero
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        return UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.onRemoveAllRecentSearches?() })
    }

    /// - Parameter failure: 直近の読み込みに失敗した理由。読み込み中なら、読み込み中の表示を優先する。
    func gapContentConfiguration(isLoading: Bool, failure: ErrorPresentation? = nil, base: UIListContentConfiguration) -> UIListContentConfiguration {
        var content = base
        content.textProperties.alignment = .center
        if isLoading {
            content.text = TimelineScreenTexts.loading
            content.textProperties.color = .secondaryLabel
        } else if let failure {
            showFailure(failure, in: &content)
            content.secondaryTextProperties.alignment = .center
        } else {
            content.text = TimelineScreenTexts.loadGap
            content.textProperties.color = .tintColor
        }
        return content
    }

    /// 読み込めなかった行。選択すると再読み込みするなら、選択できることを色で示す。理由は下に小さく添える。
    private func showFailure(_ failure: ErrorPresentation, in content: inout UIListContentConfiguration) {
        content.text = TimelineScreenTexts.rowFailure(failure)
        content.textProperties.color = failure.loggedOutAccount == nil ? .tintColor : .secondaryLabel
        content.secondaryAttributedText = failure.attributedText(textStyle: .footnote)
    }

    /// 投稿のセルの中身を組み立てる。今のチューニングと設定を読むため、使うたびに作る。
    var postContentBuilder: PostContentBuilder {
        var builder = PostContentBuilder(tuning: tuning, renderSettings: listStyle.renderSettings, emojiImages: emojiImages, mediaImages: mediaImages, avatarImages: avatarImages, preparedBodies: bodyTextPreparer)
        builder.drawsSampleAccounts = isAppearancePreview
        builder.visibilityDialect = capabilities.customVisibilities.dialect
        return builder
    }

    /// 行に描く人の名前、アバター、名前の絵文字の表示。外観の設定の見本では、見本のアカウントのまま描く（`PostContentBuilder.drawsSampleAccounts`）。
    func userDisplay(of account: Account) -> UserDisplay {
        PostContentBuilder.userDisplay(of: account, in: settings, sample: isAppearancePreview)
    }

    /// `status`の行を組むときの外観の選択肢。スレッドで開いた投稿は、選んでいれば、表示しない設定にした部品もすべて出す（docs/appearance.md）。
    /// 行を組むときの、パーツごとの設定型とフォント（docs/appearance.mdの「設定の画面の作り方」）。
    var renderValues: PostRenderSettings.Values {
        listStyle.renderSettings.read()
    }

    func appearance(for status: Status) -> AppearanceChoices {
        let appearance = settings.appearance
        guard appearance.revealsAllPartsInThread, let threadFocusID, status.displayed.id == threadFocusID else { return appearance }
        return appearance.revealingAllParts
    }

    /// スレッドで開いた投稿か。
    func isThreadFocus(_ status: Status) -> Bool {
        status.displayed.id == threadFocusID
    }

    /// `status`の行を組むときの、子の「表示」を当てる前のレイアウト。スレッドで開いた投稿は、選んでいれば標準のレイアウトで組む（docs/post-layout.md）。
    func baseLayout(for status: Status) -> PostLayout {
        let layout = settings.postLayout(isThreadFocus: isThreadFocus(status))
        // 子を外す前に位置を付け、外したあとも編集画面のツリーの項目と結び付くようにする。
        return showsLayoutGuides ? layout.taggingGuides() : layout
    }

    /// `status`の行を組むときのレイアウト。注意書きとアクションバーを開いているかで、出さない子を外す（docs/post-layout.mdの「表示」）。
    /// - Parameter itemID: 行。アクションバーを開いているかは行で保持しているので、渡さなければ閉じているものとする。
    func layout(for status: Status, itemID: ItemID? = nil) -> PostLayout {
        // 「外観」の「投稿」のアクションバーの見本は、開いた状態で組む。見本の行もIDを持つので、IDより先に見る。
        let actionBarOpened = (isAppearancePreview && showsActionBarInPreview) || itemID.map { openActionBarItemID == $0 } ?? false
        let spoilerOpened = status.displayed.spoilerText.isEmpty || !spoilerExpansion.isCollapsed(status)
        let base = baseLayout(for: status)
        let values = renderValues
        if base == values.layout {
            return values.shownLayout(spoilerOpened: spoilerOpened, actionBarOpened: actionBarOpened)
        }
        return base.showing(spoilerOpened: spoilerOpened, actionBarOpened: actionBarOpened)
    }

    /// `status`の行の中身を組み立てる。外観の選択肢は`appearance(for:)`に、レイアウトは`layout(for:itemID:)`に従う。
    func postContentBuilder(for status: Status, itemID: ItemID? = nil) -> PostContentBuilder {
        var builder = postContentBuilder
        // 置き換えるとパーツごとの設定型を作り直すため、設定と違うとき（スレッドで開いた投稿）だけ置き換える。
        let appearance = appearance(for: status)
        if appearance != settings.appearance {
            builder.appearanceOverride = appearance
        }
        builder.layoutOverride = layout(for: status, itemID: itemID)
        return builder
    }

    /// 画面に出ている行の前後の投稿の本文を、先に作って並べておく。画面に出ている行の範囲が変わったときだけ頼む。
    func prepareBodiesAroundVisibleRows() {
        let visible = collectionView.indexPathsForVisibleItems.filter { $0.section == 0 }.map(\.item)
        guard let first = visible.min(), let last = visible.max() else { return }
        let previous = preparedBodyRange
        if let geometry = collectionView.visibleCells.lazy.compactMap({ ($0.contentView as? PostContentView)?.bodyTextGeometry }).first,
           geometry != bodyTextGeometry {
            bodyTextGeometry = geometry
            // 本文の幅が分かる前に頼んだ本文は、文字列だけを作っている。並びも作るよう、同じ範囲でも頼み直す。
            preparedBodyRange = nil
        }
        guard preparedBodyRange != first...last else { return }
        preparedBodyRange = first...last
        let count = collectionView.numberOfItems(inSection: 0)
        let rows = TimelineTextPrefetch.indices(
            visible: first...last, previous: previous, count: count,
            distance: Self.preparedBodyRows, direction: lastScrollDirection
        )
        var truncations: [Status.ID: BodyTruncation] = [:]
        let statuses = rows.compactMap { item -> Status? in
            guard let id = dataSource.itemIdentifier(for: IndexPath(item: item, section: 0)), let status = entries[id]?.postStatus else { return nil }
            let shown = status.displayed
            truncations[shown.id] = longBodyExpansion.truncation(forBodyOf: status, isThreadFocus: shown.id == threadFocusID, rule: bodyTruncationRule(for: status))
            return shown
        }
        if let translations, translations.hasTranslationLanguages, viewIfLoaded?.window != nil {
            let nearby = TimelineTextPrefetch.indices(
                visible: first...last, previous: nil, count: count,
                distance: Self.preparedBodyRows, direction: lastScrollDirection
            )
            translations.request((Array(first...last) + nearby).compactMap(shownStatus(atItem:)).flatMap(translationSources(of:)))
        }
        // 本文を置かないレイアウトでは、先に作らない。
        guard settings.postLayout.parts.contains(.body) else { return }
        let builder = postContentBuilder
        bodyTextPreparer.prepare(
            statuses,
            renderer: { [translations] status, translated in
                builder.postBodyRenderer(of: status, translation: translated, isTranslating: translations?.isTranslating(TranslationSource(status)) == true)
            },
            geometry: bodyTextGeometry,
            truncation: { truncations[$0.id] },
            translation: { [translations] in translations?.translation(for: TranslationSource($0)) },
            guessesLinkCardDirections: settings.postLayout.parts.contains(.linkCard)
        )
    }

    /// タイムラインの投稿の項目が見せている投稿。ブーストなら元の投稿。通知などの項目ではnil。
    private func shownStatus(atItem item: Int) -> Status? {
        guard let id = dataSource.itemIdentifier(for: IndexPath(item: item, section: 0)) else { return nil }
        return entries[id]?.postStatus?.displayed
    }

    /// 画面に出ている行の前と後ろそれぞれで、本文を先に作る行の数。
    private static let preparedBodyRows = 12
    /// 見本の再描画を動かす長さ。SwiftUIの`.smooth`の既定の長さと同じ。
    private static let smoothDuration: TimeInterval = 0.5

    /// - Parameters:
    ///   - isPinned: プロフィールの上に置く、固定された投稿。投稿のコンテキストに固定されていることを出す。
    ///   - itemID: この中身を置く行。注意書きを開閉したときに、この行の画面上の位置を保つ。
    ///   - translatesBody: 本文を自動翻訳の訳文で出してよい。通知の中の投稿では訳さない。
    func contentConfiguration(for status: Status, isPinned: Bool = false, itemID: ItemID? = nil, translatesBody: Bool = true, base: UIListContentConfiguration) -> PostContentConfiguration {
        let shown = status.displayed
        let appearance = appearance(for: status)
        let builder = postContentBuilder(for: status, itemID: itemID)
        let connection = itemID.flatMap { replyConnections[$0] } ?? ReplyConnection()
        // スレッドで選択した投稿は、開いた時点では返信先がまだ並んでおらずラベルを出しているため、返信先が並んでもラベルを残す。
        // 消すと、読み終えた瞬間に名前と本文がラベルの1行分だけ上へ跳ねる。
        let hidesReplyLabel = hidesReplyLabelBelowParent && connection.parentIsAbove && shown.id != threadFocusID
        let replyLabel = hidesReplyLabel ? nil : ReplyLabel(status: shown, myAccountID: myAccountID)
        let isTranslating = translatesBody && translations?.isTranslating(TranslationSource(status.displayed)) == true
        var configuration = builder.configuration(for: status, isPinned: isPinned, replyLabel: replyLabel, translation: translatesBody ? translatedBody(of: status) : nil, isTranslating: isTranslating, base: base)
        // 閉じた注意書きで隠すものは、行の状態を当てたレイアウト（`layout(for:itemID:)`）で外してある。
        configuration.spoilerHidesContent = false
        configuration.replyConnection = connection
        // スレッドで開いた投稿だけがアバターを出すとき、隣の投稿はレイアウトどおりアバターを出さないので、線でつなぐ先がない。
        if !settings.postLayout.parts.contains(.avatar) {
            configuration.showsReplyLines = false
        }
        configuration.onOpenAccount = { [weak self] in self?.onOpenProfile?(shown.account) }
        configuration.onOpenLink = { [weak self] destination in self?.onOpenLink?(destination, shown) }
        if let itemID {
            configuration.authorTarget = userTarget(for: shown.account, id: itemID)
        }
        if status.reblog != nil, !isPinned {
            configuration.onOpenContextAccount = { [weak self] in self?.onOpenProfile?(status.account) }
            if let itemID {
                configuration.contextTarget = userTarget(for: status.account, id: itemID)
            }
        }
        // フィルターの結果はブーストの外側にだけ付くことがあるため、判定にはブーストごと渡す。
        if !builder.placed.contains(.media) {
            if !shown.mediaAttachments.isEmpty {
                configuration.hiddenSlots.append(.mediaSlot)
            }
        } else if var media = mediaContent(for: status) {
            media.showsBadges = appearance.showsMediaBadges
            configuration.media = media
            configuration.onSelectMedia = { [weak self] index, grid in
                self?.openMedia(media.attachments, at: index, of: shown, from: grid)
            }
        }
        configuration.onRevealMedia = { [weak self] in
            self?.revealMedia(of: shown)
        }
        if builder.placed.contains(.poll) {
            configuration.poll = pollContent(for: shown, base: base)
        } else if shown.poll != nil {
            configuration.hiddenSlots.append(.pollSlot)
        }
        configuration.onPollAction = { [weak self] action in self?.handlePollAction(action, on: status, keeping: itemID) }
        configuration.card?.coversImage = mediaCovers.linkCardImageCover(for: shown, display: renderValues.post.media.display) != nil
        if let itemID, let url = configuration.card?.card.url {
            configuration.linkCardTarget = linkTarget(for: url, id: itemID) { [weak self] in self?.onOpenLink?(.url(url), shown) }
        }
        if !builder.placed.contains(.quote), shown.quote != nil {
            configuration.hiddenSlots.append(.quoteSlot)
        }
        if let quote = quoteEmbed(for: status, itemID: itemID, translatesBody: translatesBody, base: base) {
            configuration.embed = quote.content
            configuration.embedActions = quote.actions
        } else if let xPost = xPostContent(for: shown, itemID: itemID, translatesBody: translatesBody, base: base) {
            configuration.embed = xPost.content
            if let id = XPostLink.postID(of: shown) {
                configuration.embed?.truncation = longBodyExpansion.truncation(forXPost: id, isThreadFocus: shown.id == threadFocusID, rule: quoteBodyTruncationRule)
                configuration.embedActions.expandBody = { [weak self] in self?.expandBody(.xPost(id), keeping: itemID) }
            }
            configuration.embedActions.open = { [weak self] _ in self?.onOpenLink?(.url(xPost.url), shown) }
            if let itemID {
                configuration.embedActions.target = externalPostTarget(url: xPost.url, text: xPost.text, translation: translatesBody ? TranslationSource(xPost.post) : nil, id: itemID) { [weak self] in self?.onOpenLink?(.url(xPost.url), shown) }
            }
            configuration.embedActions.selectMedia = { [weak self] index, grid in
                self?.openMedia(xPost.media, at: index, of: shown, from: grid)
            }
            // 投稿した人が付けた閲覧注意でぼかしているため、ぼかしを外すと、投稿の添付ファイルとそろって外れる。
            configuration.embedActions.revealMedia = { [weak self] in self?.revealMedia(of: shown) }
            configuration.embedActions.openLink = { [weak self] destination in self?.onOpenLink?(destination, shown) }
            if case .link(let quoteURL) = xPost.post.quote {
                configuration.embedActions.selectNote = { [weak self] _ in self?.onOpenLink?(.url(quoteURL), shown) }
            }
        }
        if case .card(let card)? = configuration.card?.card, let attachment = card.imageAttachment {
            configuration.onOpenLinkCardImage = { [weak self] thumbnail in
                // 開いている間に行が別の投稿に使い回されていたら、その画像へは戻さず、薄くして閉じる。
                self?.openMedia([attachment], at: 0, subject: OperationStatus.Subject(shown)) { [weak thumbnail] _ in
                    thumbnail?.isShowing(attachment.url) == true ? thumbnail : nil
                }
            }
        }
        configuration.filterWarning = filterWarning(of: status, base: base)
        configuration.spoiler = spoiler(of: status, base: base, builder: builder)
        // フィルターの警告を閉じている間は、注意書きの文字、添付のアイコン、翻訳のアイコンも出さない（docs/post-layout.mdの「表示」）。
        if configuration.filterWarning?.isCollapsed == true {
            configuration.spoilerText = nil
            configuration.attachmentSymbols = []
            configuration.translationMarkPiece = nil
        }
        let ownMatchTitles = filterWarnings.verdict(for: status).ownMatchTitles
        if !ownMatchTitles.isEmpty {
            if builder.placed.contains(.filterNote) {
                configuration.filterNote = builder.ownFilterNote(titles: ownMatchTitles)
            } else {
                configuration.hiddenSlots.append(.filterNoteSlot)
            }
        }
        configuration.onToggleSpoiler = { [weak self] kind in self?.toggleSpoiler(kind, of: status, keeping: itemID) }
        configuration.animatesTextEdit = isShiftingRows
        // 1行で描く本文は、長さで切らない。入りきらない分は、コンテナのはみ出しの扱いで決まる。
        configuration.bodyTruncation = configuration.bodyIsSingleLine ? nil : longBodyExpansion.truncation(forBodyOf: status, isThreadFocus: shown.id == threadFocusID, rule: bodyTruncationRule(for: status))
        configuration.onExpandBody = { [weak self] in self?.expandBody(.status(shown.id), keeping: itemID) }
        let layout = baseLayout(for: status)
        for part in configuration.wrappingTextParts.union(configuration.spoilerTextIsSingleLine ? [] : [.spoilerText]) {
            let limit = layout.lineLimit(of: part)
            configuration.textTruncations[part] = longBodyExpansion.truncation(forText: part.rawValue, of: status, isThreadFocus: shown.id == threadFocusID, rule: BodyTruncation(threshold: limit.threshold, lines: limit.truncatedLines))
        }
        // 最大文字数は、行数と同じく、スレッドの画面で開いている投稿と注意書きのある投稿では切らない（docs/text-container.mdの「文字のコンテナ」）。
        if shown.id != threadFocusID, shown.spoilerText.isEmpty {
            for part in PostLayoutPart.textParts where layout.characterLimit(of: part).limitsCharacters {
                configuration.characterLimits[part] = layout.characterLimit(of: part)
            }
        }
        configuration.onExpandText = { [weak self] part in self?.expandBody(.text(shown.id, part: part.rawValue), keeping: itemID) }
        if capabilities.supportsEmojiReactions {
            configuration.reactionTransitionDuration = tuning.value(of: TuningCatalog.reactionTransitionDuration)
        }
        if showsActionBar(itemID: itemID, shown: shown) {
            configuration.actionBar = actionBarContent(for: status, itemID: itemID, countFont: configuration.metrics.actionBarCountFont, canSelectText: Self.showsSelectableBody(configuration))
            // アクションバーを置かないレイアウトでアクションバーを開いたときは、一番下に出す。
            if !builder.layout.parts.contains(.actionBar) {
                builder.placeLayout(in: &configuration, placesActionBar: true)
            }
            if let itemID {
                configuration.onActionBarPress = { [weak self] item, button in self?.performActionBarItem(item, id: itemID, from: button) }
                configuration.actionBarLongPressTarget = { [weak self] item in self?.actionBarLongPressTarget(for: item, id: itemID) }
            }
        }
        if capabilities.supportsEmojiReactions, let reactions = builder.reactionChips(for: shown, localEmojis: localReactionEmojis) {
            configuration.reactions = reactions
            configuration.onToggleReaction = { [weak self] name in
                guard let emoji = shown.emojiReactions.first(where: { $0.emoji.name == name })?.emoji else { return }
                self?.onToggleEmojiReaction?(status, emoji)
            }
            if onAddEmojiReaction != nil {
                configuration.onAddReaction = { [weak self] in self?.onAddEmojiReaction?(status) }
            }
            configuration.reactionTarget = { [weak self] name in
                guard let reaction = shown.emojiReactions.first(where: { $0.emoji.name == name }) else { return nil }
                return self.map { $0.reactionTarget(for: status, reaction: reaction.resolvingImage(in: $0.localReactionEmojis)) }
            }
        }
        guard isAppearancePreview else { return configuration }
        var preview = Self.keepingPreviewActions(configuration)
        // 見本では、開いた形と閉じた形を行き来できるよう、ぼかしていないメディアのタップでぼかし、広げた本文のタップで切った長さに戻す（docs/appearance.mdの「プレビュー」）。
        if configuration.media != nil {
            preview.onSelectMedia = { [weak self] _, _ in self?.hideMedia(of: shown) }
        }
        if let quoted = shown.quote?.quotedStatus, !quoted.mediaAttachments.isEmpty {
            preview.embedActions.selectMedia = { [weak self] _, _ in self?.hideMedia(of: quoted) }
        }
        if longBodyExpansion.isExpanded(.status(shown.id)) {
            preview.onTapBody = { [weak self] in self?.collapseBody(.status(shown.id), keeping: itemID) }
        }
        return preview
    }

    #if DEBUG
    /// 一番上に見えている投稿の行の投稿と、その行のウィンドウ上での上端。デバッグのURLで、対象の投稿を選ぶのに使う。
    func topmostVisibleStatus() -> (status: Status, minY: CGFloat)? {
        guard let window = view.window else { return nil }
        let visibleTop = collectionView.convert(CGPoint(x: 0, y: collectionView.contentOffset.y + collectionView.adjustedContentInset.top), to: window).y
        return collectionView.visibleCells.compactMap { cell -> (Status, CGFloat)? in
            guard let id = collectionView.indexPath(for: cell).flatMap({ dataSource.itemIdentifier(for: $0) }), let status = entries[id]?.postStatus else { return nil }
            let frame = cell.convert(cell.bounds, to: window)
            return frame.maxY > visibleTop ? (status, frame.minY) : nil
        }
        .min { $0.1 < $1.1 }
        .map { (status: $0.0, minY: $0.1) }
    }

    /// 並べている投稿のうち、IDの投稿。ブーストなら、元の投稿のIDでも探す。
    func loadedStatus(id: Status.ID) -> Status? {
        entries.values.lazy.compactMap(\.postStatus).first { $0.id == id || $0.reblog?.id == id }
    }
    #endif

    /// プレビューの見本で、リンクを選択する操作と、開閉する操作だけを残す（docs/appearance.mdの「プレビュー」）。リンクは、見本の写真のクレジットを開けるようにするため。
    /// ほかの操作（サムネイル、投票、名前やアバターなど）は、見本を変えたり別の画面を開いたりするので外す。
    static func keepingPreviewActions(_ configuration: PostContentConfiguration) -> PostContentConfiguration {
        var kept = configuration
        kept.onSelectMedia = nil
        kept.onOpenAccount = nil
        kept.onOpenContextAccount = nil
        kept.authorTarget = nil
        kept.contextTarget = nil
        kept.onOpenLinkCardImage = nil
        // リンクカードの対象を外すと、カードのタップは`onOpenLink`で開く。
        kept.linkCardTarget = nil
        kept.onPollAction = nil
        kept.onToggleReaction = nil
        kept.reactionTarget = nil
        // アクションバーのボタンは、見本では選択しても何もしない。
        kept.onActionBarPress = nil
        kept.actionBarLongPressTarget = nil
        // 「＋」は渡すかどうかで出すかが決まるので、出すものは選択しても何もしない処理にして残す。
        kept.onAddReaction = configuration.onAddReaction.map { _ in {} }
        var embedActions = EmbedActions(openLink: configuration.embedActions.openLink)
        embedActions.revealMedia = configuration.embedActions.revealMedia
        embedActions.toggleSpoiler = configuration.embedActions.toggleSpoiler
        embedActions.expandBody = configuration.embedActions.expandBody
        kept.embedActions = embedActions
        // リンクのタップと長押しの設定によらず、タップで開く。
        kept.opensLinksOnTapOnly = true
        return kept
    }

    /// リストのアイテムにアクションバーを出せるか。出すのは投稿だけで、通知には出さない（docs/post-action-bar.mdの「出し方」）。
    func canShowActionBar(in entry: TimelineEntry) -> Bool {
        !isAppearancePreview && entry.operatedPost != nil
    }

    /// 投稿にアクションバーを出すか。レイアウトに置いているか、アクションバーを開いている投稿で出す（docs/post-action-bar.md）。
    /// 「外観」の「投稿」のプレビューと、アイテムのIDを渡さずに組む見本では、レイアウトに置いているときだけ出す。見本の投稿はタイムラインのアイテムとして並ばないため、アイテムのIDでは決めない。
    func showsActionBar(itemID: ItemID?, shown: Status) -> Bool {
        guard !isAppearancePreview, let itemID else { return layout(for: shown).parts.contains(.actionBar) || showsActionBarInPreview }
        guard let entry = entries[itemID], canShowActionBar(in: entry) else { return false }
        // 「アクションバーを開いたとき」で置いていれば、開いている間だけレイアウトに残る。置いていなければ、開いたときに一番下に足す。
        // 「表示」がオフのアクションバーは、置いていないものとして開閉する（`PostLayout.opensActionBar`と同じ）。
        return layout(for: shown, itemID: itemID).parts.contains(.actionBar) || (openActionBarItemID == itemID && !baseLayout(for: shown).removingHiddenChildren.parts.contains(.actionBar))
    }

    /// アクションバーの中身。無効の項目は、メニューと同じ組み方で決めて薄く描く。
    /// 組むだけで通信しない投稿のメニューのツリーで決める。メニューを出すときと違い、メニューに出る人の関係は再読み込みせず、カスタム絵文字の画像も読まない。
    /// - Parameter canSelectText: これから置く本文を選べるか。投稿のセルはまだこの中身を置いていないので、置いてある本文からは決めない。
    private func actionBarContent(for status: Status, itemID: ItemID?, countFont: UIFont, canSelectText: Bool) -> PostActionBarContent {
        let shown = status.displayed
        let builder = postContentBuilder(for: status)
        guard let itemID else { return builder.actionBar(for: shown, countFont: countFont) { _ in true } }
        return FrameWork.measure("actionBar") {
            let tree = offlineStatusMenuTree(for: status, id: itemID, canSelectText: canSelectText)
            return builder.actionBar(for: shown, countFont: countFont) { item in
                tree.isAvailable(item)
            }
        }
    }

    /// 項目を出せるかや今の名前を決めるための、投稿のメニューのツリー。アクションバーのボタンと投稿のスワイプのボタンで使う。
    /// 組むだけで通信しない。メニューを出すときと違い、メニューに出る人の関係は再読み込みせず、カスタム絵文字の画像も読まない。
    func offlineStatusMenuTree(for status: Status, id: ItemID, canSelectText: Bool) -> StatusMenuTree {
        let notification: MastodonNotification? = if case .notification(let notification) = entry(for: id) { notification } else { nil }
        let emojiGroups = settings.customEmojiMenuLayout.groups
        return statusMenuTree(status: status, notification: notification, id: id, canSelectText: canSelectText) { [weak self] emoji in
            self?.customEmojiMenuTree(for: emoji).submenu(groups: emojiGroups)
        }
    }

    /// 中身を置いたときに、本文を「テキストを選択」で選べるか。本文があり、注意書きで折りたたんでいないときに選べる。
    /// 長い本文を切るかは、並べた幅で決まるので、ここでは分からない。切った本文では、選択すると選べないことをチップで知らせる（docs/object-actions.mdの「項目を行う」）。
    /// 切ったかを並べたあとに読んでボタンを再描画するには、投稿を組み直す経路が要り、それに見合わないため、切る本文でも有効の色で描く。
    private static func showsSelectableBody(_ configuration: PostContentConfiguration) -> Bool {
        // 閉じた注意書きで本文を隠すかは、レイアウトの「表示」で決まり、隠した本文は空で渡る。
        configuration.filterWarning?.isCollapsed != true && (!configuration.spoilerHidesContent || configuration.spoiler?.isCollapsed != true) && !configuration.body.string.allSatisfy(\.isWhitespace)
    }

    /// 投稿の下のアクションバーを開閉する。開いている投稿で選択すれば閉じ、別の投稿で開けば前の投稿のアクションバーは閉じる。
    /// 選択した投稿の画面上の位置を保ち、まわりのアイテムごと動かしてつなぐ（docs/vision.mdの「タイムラインの動き」）。
    /// 開いても見え方が変わらないとき（アクションバーを「表示: いつも」で置き、「アクションバーを開いたとき」の子もないレイアウトか、標準のレイアウトで組むスレッドの中心の投稿）は、何もせず、nilを返す。
    /// - Returns: 開閉したら、動きが着くまでの時間（スプリングの知覚上の長さ）。動かさずに開閉したら0。
    @discardableResult
    func toggleActionBar(for id: ItemID) -> TimeInterval? {
        guard let entry = entries[id], actionBarOpening(in: entry) == .toggles else { return nil }
        let previous = openActionBarItemID
        openActionBarItemID = previous == id ? nil : id
        let ids = Set([previous, id].compactMap(\.self)).intersection(dataSource.snapshot().itemIdentifiers)
        let duration = tuning.value(of: TuningCatalog.actionBarDrawerDuration)
        // 上で閉じる投稿が見えていれば、その位置を保つ。選択した投稿の位置を保つと、閉じた分だけ上のアイテムが下がり、2つの投稿で交互に開くたびにタイムラインがずれていく。
        let keeping = previous.flatMap { previous -> ItemID? in
            guard let closing = dataSource.indexPath(for: previous), let pressed = dataSource.indexPath(for: id), closing < pressed, isVisible(previous) else { return nil }
            return previous
        } ?? id
        reconfigureShiftingRowsBelow(ids, keeping: keeping, duration: duration, shiftLimit: actionBarHeightUpperBound)
        if let opened = openActionBarItemID {
            revealActionBarFromItsTop(of: opened, duration: duration)
        }
        return animatesRowShift(duration: duration) ? duration : 0
    }

    /// 開閉するアクションバーを、初めて開く前に1つ組んでおいたか。
    private var hasPreparedActionBar = false

    /// タップか長押しかスワイプに「アクションバーを開く」を割り当てていれば、タイムラインを出したあとに、見えている投稿のアクションバーを1つ組んで捨てる。
    /// 起動して初めて開くときは、アクションバーの部品とアイコンの画像を初めて作り、投稿のメニューのツリーも初めて組むので、タップしてから最初のフレームまでが2回目より大きく遅れ、
    /// 動き始めのフレームが飛んで見えた（シミュレーターで、初めては73ミリ秒、2回目は6ミリ秒）。先に組んでおけば、初めて開くときも2回目と同じになる。
    /// アクションバーを置いたレイアウトでは、投稿を組むときにアクションバーも組むので、ここでは組まない。
    private func prepareActionBarIfNeeded() {
        guard !hasPreparedActionBar, !isAppearancePreview, !settings.postLayout.showing(spoilerOpened: true, actionBarOpened: false).parts.contains(.actionBar), settings.opensActionBarByGesture else { return }
        hasPreparedActionBar = true
        Task(.withoutRequests) { @MainActor [weak self] in
            guard let self else { return }
            guard let (id, status) = collectionView.indexPathsForVisibleItems.lazy.compactMap({ indexPath -> (ItemID, Status)? in
                      guard let id = self.dataSource.itemIdentifier(for: indexPath), let entry = self.entries[id], self.canShowActionBar(in: entry), let status = entry.operatedPost else { return nil }
                      return (id, status)
                  }).first
            else {
                hasPreparedActionBar = false
                return
            }
            let content = actionBarContent(for: status, itemID: id, countFont: renderValues.typography.font(.actionBarCounts), canSelectText: false)
            let width = collectionView.bounds.width
            let bar = PostActionBarView(frame: CGRect(x: 0, y: 0, width: width, height: 0))
            bar.apply(content)
            // 親のない部品は自分の高さを決めないので、中身に合う高さを測ってから並べて描く。
            let height = bar.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            bar.frame.size.height = height
            bar.layoutIfNeeded()
            // 画面に出していない部品は描かれないので、アイコンの画像は別に一度描いておく。初めて描くときの重さが、初めて開いたフレームに残るため。
            bar.drawForPreparation()
        }
    }

    /// アクションバーを開閉して投稿が伸び縮みする長さの上限。本文とのあいだ、上下の余白、アイコンの大きさから、件数の文字の高さを見込んで大きめに決める。
    /// タイムラインの外へ出うるアイテムのスナップショットを取るのに使う。少なく見込むと、外へ出るアイテムがスナップショットなしで一度に消えるため、大きめにする。
    private var actionBarHeightUpperBound: CGFloat {
        let actionBar = renderValues.post.actionBar
        let icon = actionBar.iconSize
        let lineHeight = max(icon * 2, renderValues.typography.font(.actionBarCounts).lineHeight * 2)
        return settings.layoutSpacing(.s3) + actionBar.padding * 2 + lineHeight
    }

    /// 開いたアクションバーを、上の端から下へ、まわりのアイテムと同じスプリングで切り抜いて現す。
    /// 開く前の投稿の下の余白は、開いたあとのアクションバーの上の部分に重なるので、投稿の切り抜き（`revealGrowth`）だけでは、その部分が最初のフレームで一度に見えた。
    /// 投稿全体の切り抜きをアクションバーの上の端から広げ直すと、アバターの下の端がアクションバーの上の端より下に出る短い投稿で、開く前から見えていたアバターまで一度消えるため、アクションバーだけを切り抜く。
    private func revealActionBarFromItsTop(of id: ItemID, duration: TimeInterval) {
        guard duration > 0, view.window != nil, !UIAccessibility.isReduceMotionEnabled,
              let bar = (cell(for: id)?.contentView as? PostContentView)?.postBody.actionBar
        else { return }
        let mask = CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.backgroundColor = UIColor.black.cgColor
        mask.anchorPoint = .zero
        mask.frame = bar.layer.bounds
        CATransaction.commit()
        let grow = CASpringAnimation.rowSpring(keyPath: "bounds.size.height", duration: duration)
        grow.fromValue = 0
        grow.toValue = bar.bounds.height
        grow.delegate = RowShiftCompletion { [weak bar, weak mask] in
            guard let bar, let mask, bar.layer.mask === mask else { return }
            bar.layer.mask = nil
        }
        mask.add(grow, forKey: Self.actionBarRevealName)
        bar.layer.mask = mask
    }

    /// アクションバーを現す切り抜きの動きの名前。
    static let actionBarRevealName = "actionBarReveal"

    /// 縮む前のスナップショットを縮める切り抜きの動きの名前。
    static let shrinkName = "rowShrink"

    /// `status`の行の、長い本文を切る行数。行のレイアウトの本文の指定で決める（docs/text-container.mdの「文字のコンテナ」）。
    func bodyTruncationRule(for status: Status) -> BodyTruncation? {
        let limit: LayoutLineLimit
        if settings.appearance.revealsAllPartsInThread, let threadFocusID, status.displayed.id == threadFocusID {
            limit = Self.focusBodyLineLimit
        } else {
            limit = renderValues.bodyLineLimit
        }
        return BodyTruncation(threshold: limit.threshold, lines: limit.truncatedLines)
    }

    private static let focusBodyLineLimit = PostLayout.standard.lineLimit(of: .body)

    /// 引用とXの投稿のカードの、長い本文を切る行数。引用のレイアウトの本文の指定で決める。
    var quoteBodyTruncationRule: BodyTruncation? {
        let limit = settings.quoteLayout.lineLimit(of: .body)
        return BodyTruncation(threshold: limit.threshold, lines: limit.truncatedLines)
    }

    /// 切った本文を「続きを読む」で広げる。同じ投稿を出している行（ブースト、通知、引用のカード）もまとめて再描画する。
    /// 広げる行は上端を動かさずに下へ伸びるので、行の位置を保って再描画し、下の行を元の位置から動かしてつなぐ。
    /// - Parameter anchorID: 選択した行。同じ投稿の行が上にも並んでいると、その行も伸びるため、選択した行の画面上の位置を保つ。
    func expandBody(_ key: LongBodyExpansion.Key, keeping anchorID: ItemID? = nil) {
        longBodyExpansion.expand(key)
        onChangeLongBodyExpansion?(longBodyExpansion, key)
        guard isViewLoaded else { return }
        reconfigureShiftingRowsBelow(Set(itemIDs(expanding: key)), keeping: operatedAnchor(anchorID), duration: tuning.value(of: TuningCatalog.longBodyExpandDuration))
    }

    /// 広げた本文を、切った長さに戻す。「外観」の「投稿」の見本で、広げた本文をタップしたときだけ使う。
    func collapseBody(_ key: LongBodyExpansion.Key, keeping anchorID: ItemID? = nil) {
        longBodyExpansion.collapse(key)
        guard isViewLoaded else { return }
        reconfigureShiftingRowsBelow(Set(itemIDs(expanding: key)), keeping: operatedAnchor(anchorID), duration: tuning.value(of: TuningCatalog.longBodyExpandDuration))
    }

    /// ほかのタイムラインで広げた本文を、このタイムラインにもそろえる。使う人がこのタイムラインで行った操作ではないので、動かさずに再描画し、読んでいる行の位置を保つ。
    func applyLongBodyExpansion(_ expansion: LongBodyExpansion, changed key: LongBodyExpansion.Key) {
        longBodyExpansion = expansion
        // まだ開いていない画面は、開いたときにこの状態で描く。再描画のために画面を読み込ませない。
        guard isViewLoaded else { return }
        reconfigure(Set(itemIDs(expanding: key)))
    }

    /// 広げた本文を出している行。
    private func itemIDs(expanding key: LongBodyExpansion.Key) -> [ItemID] {
        displayedItemIDs.filter { id in
            if case .notificationText(let notificationID, _) = key {
                guard case .notification(let notification) = entry(for: id) else { return false }
                return notification.id == notificationID
            }
            guard let displayed = status(for: id)?.displayed else { return false }
            return switch key {
            case .status(let statusID): displayed.id == statusID || displayed.quote?.quotedStatus?.id == statusID
            case .text(let statusID, _): displayed.id == statusID || displayed.quote?.quotedStatus?.id == statusID
            case .xPost(let postID): XPostLink.postID(of: displayed) == postID
            case .notificationText: false
            }
        }
    }

    /// 注意書きかフィルターの警告を開閉する。同じ投稿をブーストした行と通知の行もまとめて再描画する。
    /// 行の高さが変わるため、選択した行の画面上の位置を保つ。同じ投稿の行が上にも並んでいると、その行も伸び縮みするため、
    /// 表示領域の上端の行を基準にすると、選択した行がずれる。
    /// - Parameter kind: 選択したボックス。
    /// - Parameter anchorID: 選択した行。なければ、表示領域の上端にかかっている行を基準にする。
    func toggleSpoiler(_ kind: PostBodyContent.Spoiler.Kind = .contentWarning, of status: Status, keeping anchorID: ItemID? = nil) {
        switch kind {
        case .contentWarning: spoilerExpansion.toggle(status)
        case .filter: filterWarnings.toggle(status)
        }
        guard isViewLoaded else { return }
        reconfigureShiftingRowsBelow(Set(itemIDs(showing: status)), keeping: operatedAnchor(anchorID), duration: tuning.value(of: TuningCatalog.longBodyExpandDuration))
    }

    /// 使う人の操作で行を再描画するときに、位置を保つ行。選択した行が渡されなければ、表示領域の上端にかかっている行にする。
    /// 基準を渡さずに再描画すると、使う人の操作によらない変化として、上端が表示領域より上にある行を上へ伸ばす（`upwardResizingRow`）。
    func operatedAnchor(_ anchorID: ItemID?) -> ItemID? {
        anchorID ?? currentAnchor()?.id
    }

    /// `status`を出している行。ブーストした行、通知の行と、引用のカードに出している行も含める。
    func itemIDs(showing status: Status) -> [ItemID] {
        let shownID = status.displayed.id
        return displayedItemIDs.filter { id in
            guard let displayed = self.status(for: id)?.displayed else { return false }
            return displayed.id == shownID || displayed.quote?.quotedStatus?.id == shownID
        }
    }

    /// - Parameter appearance: そのアバターを描画するコンポーネントが参照する、アバターの形状とアニメーション設定。
    func avatarContent(of account: Account, appearance: AvatarAppearance) -> AvatarView.Content {
        postContentBuilder.avatarContent(of: account, appearance: appearance)
    }

    func body(of status: Status, base: UIListContentConfiguration, color: UIColor = .label) -> NSAttributedString {
        postContentBuilder.body(of: status, base: base, color: color)
    }

    /// フィルターの警告。開いているかは、このタイムラインで保持している状態を当てる。警告のフィルターに一致しなければnil。
    func filterWarning(of status: Status, base: UIListContentConfiguration) -> PostBodyContent.Spoiler? {
        guard let warning = filterWarnings.warning(for: status) else { return nil }
        var box = postContentBuilder.filterWarning(titles: warning.titles, base: base)
        box.isCollapsed = !warning.isRevealed
        return box
    }

    /// 注意書き。開いているかは、このタイムラインで保持している状態を当てる。ブーストなら元の投稿の注意書きにする。
    /// - Parameter font: 注意書きの文字の書体。nilなら本文の文字で描く。
    /// - Parameter builder: 組み立てに使うコンポーネント。渡さなければ設定の外観の選択肢で組む。
    /// - Parameter followsPostLayout: 投稿のレイアウトに注意書きを置いているときだけ作る。カードと通知の行は、それぞれのレイアウトで決めるので、falseにする。
    /// - Parameter text: 絵文字の設定を参照するテキスト設定。
    func spoiler(of status: Status, base: UIListContentConfiguration, color: UIColor = .label, font: UIFont? = nil, text: TextAppearance? = nil, builder: PostContentBuilder? = nil, followsPostLayout: Bool = true) -> PostBodyContent.Spoiler? {
        var spoiler = (builder ?? postContentBuilder).spoiler(of: status.displayed, base: base, color: color, font: font, text: text, followsPostLayout: followsPostLayout)
        spoiler?.isCollapsed = spoilerExpansion.isCollapsed(status)
        return spoiler
    }
}

extension TimelineViewController: LinkMenuHost {
    func linkMenuWillShow() {
        UserAction.openMenu(screen: texts.dumpName).record()
        menuWillShow()
        contextMenuIcons.menuWillAppear(in: view.window)
    }

    func linkMenuDidHide() {
        contextMenuIcons.menuWillEnd()
        menuDidHide()
    }

    func showLinkCopiedNotice() {
        showNotice(.linkCopied, duration: tuning.value(of: TuningCatalog.mediaSavedChipDuration))
    }

    func showHandleCopiedNotice(_ part: UserHandlePart) {
        showNotice(.handleCopied(part), duration: tuning.value(of: TuningCatalog.mediaSavedChipDuration))
    }

    func openURL(_ url: URL, in browser: LinkBrowser) {
        onOpenURL?(url, browser)
    }

    func openProfile(resolving url: URL) {
        onOpenProfileURL?(url)
    }

    func openHashtag(_ name: String, of account: Account) {
        onOpenAccountHashtag?(name, account)
    }
}

extension TimelineViewController: UICollectionViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        FrameWork.measure("scrollViewDidScroll") { handleScroll(scrollView) }
    }

    /// 下端の覆われた部分はsafe areaから外れ、表示領域が変わるので、そこに隠れた要素を表示中として報告しないよう、報告し直す。
    /// safe areaが変わったコールバックの時点では、タイムラインの余白はまだ変わっていないため、ここで報告する。
    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        guard scrollView.adjustedContentInset.bottom != reportedBottomInset else { return }
        reportedBottomInset = scrollView.adjustedContentInset.bottom
        reportVisibleItems()
    }

    private func handleScroll(_ scrollView: UIScrollView) {
        checkOffsetLeap()
        if scrollView.isTracking {
            // 指が下へ動いていれば、内容は上の新しい投稿の方へ動く。
            let velocity = scrollView.panGestureRecognizer.velocity(in: scrollView).y
            if velocity != 0 {
                lastScrollDirection = velocity > 0 ? .towardNewer : .towardOlder
            }
        }
        reportVisibleItems(byUser: isUserScrolling)
        // 並びを置き換えて位置を補正している途中の位置では決めない。最上部で新着に追従するときは、補正で一度下へずれてから最上部へ戻るため。
        // 置き換えを終えたところで決め直す。
        if !isRestoringAnchor {
            updateNewArrivalsButtonArrow()
        }
        reportApproachingGaps()
        onScroll?(scrollView)
        // 最上部からさらにオーバースクロールしている間は、浮かぶ新着のボタンもタイムラインと一緒に下げる。上に現れるストリーミングの状態を覆わないようにする。
        // チップの列は下げない。十分にオーバースクロールすれば、一番上の投稿とストリーミングの状態が列の下に見えるため。
        let pulled = max(-(scrollView.contentOffset.y + scrollView.adjustedContentInset.top), 0)
        if pulled != pulledDistance {
            pulledDistance = pulled
            newArrivalsButton.transform = CGAffineTransform(translationX: 0, y: pulled)
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            recordScroll()
            reportVisibleItemsAfterLayout(byUser: true)
            reportInteractionSettled()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        recordScroll()
        reportVisibleItemsAfterLayout(byUser: true)
        reportInteractionSettled()
    }

    /// 返信先の投稿へ動かしたとき。
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        reportVisibleItemsAfterLayout()
        reportInteractionSettled()
    }

    /// 最上部へ動かしている途中で指が触れたら、そこで止める。
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        stopSpringScroll()
        // 慣性で動いている途中で触れると、前のスクロールは止まりの通知を受けずに終わるため、ここで記録する。
        recordScroll()
        scrollStart = (scrollView.contentOffset.y, mediaTime())
        scrollHitches.start(in: scrollView.window)
    }

    /// スクロールの途中で新着の挿入などにより位置を補正すると、補正の分も動いた量に入る。
    private func recordScroll() {
        guard let start = scrollStart else { return }
        scrollStart = nil
        let (hitches, work) = scrollHitches.finish()
        FrameWorkLog.record(work, screen: texts.dumpName)
        UserAction.scroll(ScrollRecord(
            screen: texts.dumpName,
            startOffset: start.offset,
            endOffset: collectionView.contentOffset.y,
            viewportHeight: collectionView.bounds.inset(by: collectionView.adjustedContentInset).height,
            duration: mediaTime() - start.time,
            hitches: hitches
        )).record()
    }

    /// 指を離したときの勢いで向きを決め直す。慣性で動く間はこの向きのまま。
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        if velocity.y != 0 {
            lastScrollDirection = velocity.y < 0 ? .towardNewer : .towardOlder
        }
    }

    /// ステータスバーのタップ。UIKitに動かさせず、新着ボタンと同じ動きで最上部へ戻る。
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        scrollToNewest()
        UserAction.scrollToTop(screen: texts.dumpName).record()
        return false
    }

    func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        UserAction.openMenu(screen: texts.dumpName).record()
        menuWillShow()
        contextMenuIcons.menuWillAppear(in: view.window)
    }

    /// 閉じるアニメーションが終わるまでは、メニューを出している扱いにする。
    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        contextMenuIcons.menuWillEnd()
        guard let animator else {
            menuDidHide()
            return
        }
        animator.addCompletion { [weak self] in self?.menuDidHide() }
    }

    /// 長押しで投稿への操作のメニューを出す。添付ファイルのサムネイルとリンクカードの画像はボタンで、ここへは届かないため、
    /// それぞれが`MediaMenuHost`に問い合わせてメディアのメニューを出す。
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        if isAppearancePreview { return nil }
        // 選んでいる本文の上の長押しは、テキストビューが単語を選ぶのに使う。
        if let body = textSelectionBody, let frame = body.textSelectionFrame, body.convert(frame, to: collectionView).contains(point) { return nil }
        // 投稿を選んでいる間は、行のコンテキストメニューを出さない。
        if isSelectingPosts { return nil }
        if indexPaths.count == 1, let indexPath = indexPaths.first, rowTarget(at: indexPath)?.performsLongPress() == true { return nil }
        guard indexPaths.count == 1, let indexPath = indexPaths.first, let id = dataSource.itemIdentifier(for: indexPath), let entry = entry(for: id),
              let menu = contextMenu(for: entry, id: id)
        else { return nil }
        // 指の位置にメニューを出せるよう、選択した場所をidentifierに持たせる。
        return UIContextMenuConfiguration(identifier: NSValue(cgPoint: point), previewProvider: nil) { _ in menu }
    }

    /// 行を持ち上げず、指の位置の見えない目印をプレビューにして、メニューだけを指の位置に出す。
    /// 行を持ち上げると、閉じるときにガラスのメニューが行の大きさまで広がって吸い込まれ、行の真ん中の文字が波紋のようにゆがむため。
    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        anchorPreview(for: configuration)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration, dismissalPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        anchorPreview(for: configuration)
    }

    private func anchorPreview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let point = (configuration.identifier as? NSValue)?.cgPointValue else { return nil }
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        let anchor = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UITargetedPreview(view: anchor, parameters: parameters, target: UIPreviewTarget(container: collectionView, center: point))
    }

    /// 選べるのはギャップと、ブラウザで開ける読めなかった要素と、スレッドを開ける投稿と、投稿を含む通知と、人のリストの人にする。
    /// 本文のリンクや添付ファイルなど、行の中の部品が選択を先に受けるため、投稿の行を選ぶのは、どの部品も受けなかったときだけになる。
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if isAppearancePreview { return false }
        // 本文を選んでいる間の行のタップは、選ぶのをやめるだけにし、行の操作は行わない。
        if endTextSelection() { return false }
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return false }
        // 投稿を選んでいる間の行のタップは、その行を選ぶか外すかだけにする。
        if isSelectingPosts { return canSelectPost(id) }
        return switch (id, entries[id]) {
        case (.gap, _): true
        case (_, .unreadable(let item)): item.url != nil || item.isCrashQuarantined
        case (_, .search(let row)): !row.isHeading
        // 投稿、通知、人のリストの行は、タップに選んだ操作を行う。既定の操作が行えない行（スレッドの中心の投稿、投稿のない通知）は、今どおり選択できないままにする。
        case (_, .status), (_, .pinned), (_, .notification), (_, .account), (_, .notificationRequest): rowTarget(at: indexPath)?.acceptsTap ?? false
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        // 本文を選んでいる間は、どの行のタップでも選ぶのをやめられるよう、選択できない行でも選ぶ処理まで進める。
        if isSelectingText { return true }
        return self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    private var isSelectingText: Bool {
        textSelectionBody?.isSelectingText == true
    }

    /// `id`の行に出している本文のうち、「テキストを選択」で選べるもの。行が画面にないとき、別の投稿（引用のカードなど）のメニューのとき、選べないときはnil。
    func selectableBody(for id: ItemID, statusID: Status.ID) -> PostBodyView? {
        guard let indexPath = dataSource.indexPath(for: id), let contentView = collectionView.cellForItem(at: indexPath)?.contentView else { return nil }
        let body = (contentView as? PostContentView)?.postBody ?? (contentView as? NotificationContentView)?.postBody
        guard let body, body.content?.statusID == statusID, body.canSelectText else { return nil }
        return body
    }

    /// 本文を選べる状態にする。ほかの行で選んでいれば、そちらはやめる。メニューを出している間は、閉じ終えてから選ぶ。
    func beginTextSelection(in body: PostBodyView, statusID: Status.ID) {
        if isShowingMenu {
            pendingTextSelection = (body, statusID)
            return
        }
        endTextSelection()
        body.beginTextSelection()
        textSelectionBody = body
    }

    /// 選べる状態の本文があれば、やめる。やめたらtrue。
    @discardableResult
    func endTextSelection() -> Bool {
        defer { textSelectionBody = nil }
        guard let body = textSelectionBody, body.isSelectingText else { return false }
        body.endTextSelection()
        return true
    }

    /// ギャップは、画面の上半分にあれば下から遡ってきたとみなして古い側から、下半分にあれば新しい側から読む。
    /// どちらも、いま読んでいる側に続く投稿から埋まる。
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if isSelectingPosts, let id = dataSource.itemIdentifier(for: indexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            togglePostSelection(id)
            return
        }
        if let target = rowTarget(at: indexPath) {
            collectionView.deselectItem(at: indexPath, animated: true)
            // キーボードや読み上げのように触れずに選んだときは、前に触れた位置ではなく、選んだ行の真ん中にメニューを出す。
            let touched = touchRecorder.lastLocation.flatMap { collectionView.indexPathForItem(at: $0) == indexPath ? $0 : nil }
            let center = collectionView.layoutAttributesForItem(at: indexPath).map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? .zero
            target.perform(.tap, in: collectionView, at: touched ?? center)
            return
        }
        if let id = dataSource.itemIdentifier(for: indexPath), case .search(let row) = entries[id] {
            collectionView.deselectItem(at: indexPath, animated: true)
            onSearchRowSelect?(row)
            return
        }
        if let id = dataSource.itemIdentifier(for: indexPath), case .unreadable(let item) = entries[id], item.isCrashQuarantined {
            collectionView.deselectItem(at: indexPath, animated: true)
            notices?.openCrashReport?(item.id)
            return
        }
        if let id = dataSource.itemIdentifier(for: indexPath), case .unreadable(let item) = entries[id], let url = item.url {
            collectionView.deselectItem(at: indexPath, animated: true)
            UIApplication.shared.open(url)
            return
        }
        guard case .gap(let gapID) = dataSource.itemIdentifier(for: indexPath) else { return }
        UserAction.tapGap(screen: texts.dumpName).record()
        collectionView.deselectItem(at: indexPath, animated: true)
        guard !loadingGapIDs.contains(gapID), let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return }
        let visibleRect = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        onGapSelect?(gapID, TimelineLoadTrigger.gapDirection(for: frame, in: visibleRect))
    }

    /// 投稿のスレッドを開けるか。スレッドの中心の投稿は、開いているスレッドそのものなので開かない。
    func canOpenThread(of status: Status) -> Bool {
        onOpenThread != nil && !isThreadFocus(status)
    }

    /// 要素の行のウィンドウ上でのフレーム。スレッドを開くアニメーションの起点にする。行が画面になければ`.zero`。
    /// ブーストした人や返信先の行は、スレッドの行には出ないことがあるため、その行を除いた投稿のコンテンツ領域のフレームにする。
    func rowFrame(of id: ItemID) -> CGRect {
        guard let indexPath = dataSource.indexPath(for: id), let cell = collectionView.cellForItem(at: indexPath) else { return .zero }
        let context = Self.contextHeight(of: cell)
        return cell.convert(cell.bounds, to: nil).inset(by: UIEdgeInsets(top: context, left: 0, bottom: 0, right: 0))
    }

    private static func contextHeight(of cell: UICollectionViewCell) -> CGFloat {
        (cell.contentView as? PostContentView)?.contextHeight ?? 0
    }

    /// スレッドを開いたことを、違和感レポートの操作の記録に残す。
    func recordOpenThread() {
        UserAction.openThread(screen: texts.dumpName).record()
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if TimelineLoadTrigger.isApproachingEnd(displaying: indexPath.item, count: dataSource.snapshot().numberOfItems) {
            onApproachingEnd?()
        }
    }
}

extension TimelineViewController: UICollectionViewDataSourcePrefetching {
    /// スクロールで画面に入りそうな行のアバターを読み始める。
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        prefetchAvatars(for: indexPaths.compactMap { dataSource.itemIdentifier(for: $0).flatMap { entries[$0] } })
    }
}

extension TimelineViewController: UIGestureRecognizerDelegate {
    /// 触れて止めたまま、指でスクロールし始められるようにする。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === springScrollInterruption && otherGestureRecognizer === collectionView.panGestureRecognizer
    }
}

// MARK: - スクロール位置の保持

extension TimelineViewController {
    /// 更新の前後で画面上の位置を揃える基準の投稿と、そのセル上端の、表示領域上端からの距離。
    struct ScrollAnchor {
        let id: ItemID
        let distanceFromVisibleTop: CGFloat
    }

    /// 並びをほかのものに替える前に見ていた位置。元の並びに戻したら`restore(_:)`に渡す。
    struct ReadingPosition {
        /// 並びが替わるときに位置を保つ行。最上部にいたか、行がなければnil。
        fileprivate let anchor: ScrollAnchor?
        fileprivate let isAtTop: Bool
        fileprivate let offset: CGFloat
    }

    var readingPosition: ReadingPosition {
        ReadingPosition(anchor: isAtTop ? nil : readingAnchor(), isAtTop: isAtTop, offset: collectionView.contentOffset.y)
    }

    /// 読んでいた行を、画面の上で同じ高さに置く。並びを替えている間に、上に行が入っていることがあるため。
    /// その行がなくなっていれば、同じスクロール位置にする。最上部にいたら、最上部に戻す。
    func restore(_ position: ReadingPosition) {
        isRestoringAnchor = true
        collectionView.layoutIfNeeded()
        if position.isAtTop {
            collectionView.contentOffset.y = topOffset
        } else if let anchor = position.anchor, dataSource.indexPath(for: anchor.id) != nil {
            restore(anchor)
        } else {
            collectionView.contentOffset.y = position.offset
        }
        collectionView.layoutIfNeeded()
        let inset = collectionView.adjustedContentInset
        let maxOffset = max(collectionView.contentSize.height + inset.bottom - collectionView.bounds.height, topOffset)
        collectionView.contentOffset.y = min(max(collectionView.contentOffset.y, topOffset), maxOffset)
        isRestoringAnchor = false
        reportVisibleItems()
        reportApproachingGaps()
        updateNewArrivalsButtonArrow()
    }

    /// 並びが替わるときに、位置を保つ行。
    /// - Parameter candidates: 基準にしてよい行。nilなら、見えている行のどれでもよい。
    private func readingAnchor(among candidates: Set<ItemID>? = nil) -> ScrollAnchor? {
        currentAnchor(among: candidates, where: { entries[$0]?.holdsReadingPosition ?? true }) ?? currentAnchor(among: candidates)
    }

    /// 表示領域の上端にかかっている、最も上の投稿を基準にする。
    /// 上端にかかる分が半画素に満たない行は、見えていない行として扱う。行の位置は高さを足し合わせて決まるため、
    /// 上の行の下端が表示領域の上端にぴったり重なるはずのときも、浮動小数点の誤差でわずかに下へずれ、隠れた上の行を基準に選んでしまうため。
    /// - Parameter candidates: 基準にしてよい行。nilなら、見えている行のどれでもよい。
    /// - Parameter isEligible: `candidates`のうち、基準にしてよい行か。
    func currentAnchor(among candidates: Set<ItemID>? = nil, where isEligible: (ItemID) -> Bool = { _ in true }) -> ScrollAnchor? {
        collectionView.layoutIfNeeded()
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let halfPixel = 0.5 / max(collectionView.traitCollection.displayScale, 1)
        let topmost = collectionView.indexPathsForVisibleItems
            .compactMap { indexPath -> (ItemID, CGRect)? in
                guard let id = dataSource.itemIdentifier(for: indexPath),
                      candidates?.contains(id) ?? true, isEligible(id),
                      let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
                else { return nil }
                return (id, frame)
            }
            .filter { $0.1.maxY > visibleTop + halfPixel }
            .min { $0.1.minY < $1.1.minY }
        guard let (id, frame) = topmost else { return nil }
        return ScrollAnchor(id: id, distanceFromVisibleTop: frame.minY - visibleTop)
    }

    /// `frame`が表示領域の上端`visibleTop`より下に半画素以上かかっていれば、見えていると見なす。
    /// ヘッダーの下端が表示領域の上端にぴったり重なるはずのときも、スクロール位置と上の余白を足し引きする浮動小数点の誤差で、わずかに下へずれるため。
    private func isVisible(_ frame: CGRect, below visibleTop: CGFloat) -> Bool {
        frame.maxY > visibleTop + 0.5 / max(collectionView.traitCollection.displayScale, 1)
    }

    /// ヘッダーの中身が変わって高さが変わったときに呼ぶ。
    func headerDidChangeSize() {
        guard headerView != nil else { return }
        invalidateLayoutKeepingPosition()
    }

    /// レイアウトを作り直す。作り直すと、測った行の高さが見積もりに戻り、読んでいる行が動くので、
    /// ヘッダーを読み終えて下の投稿を読んでいるか、ヘッダーがなければ、表示領域の上端にかかっている投稿の位置を変えない。
    /// ヘッダーが見えていれば、ヘッダーが伸び縮みした分だけ下の投稿が動くのに任せる。
    /// 画面を読み込む前は、最初の表示で測るため何もしない。
    private func invalidateLayoutKeepingPosition() {
        guard isViewLoaded, dataSource.snapshot().numberOfSections > 0 else { return }
        isRestoringAnchor = true
        defer { isRestoringAnchor = false }
        collectionView.layoutIfNeeded()
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let headerFrame = headerView == nil ? nil : collectionView.layoutAttributesForSupplementaryElement(
            ofKind: UICollectionView.elementKindSectionHeader,
            at: IndexPath(item: 0, section: 0)
        )?.frame
        let readsBelowHeader = headerView == nil || (headerFrame.map { !isVisible($0, below: visibleTop) } ?? false)
        let anchor = readsBelowHeader ? currentAnchor() : nil
        if headerView == nil, anchor == nil {
            collectionView.collectionViewLayout.invalidateLayout()
        } else if let anchor {
            collectionView.collectionViewLayout.invalidateLayout()
            restore(anchor)
        } else {
            // ヘッダーが見えている間は、ヘッダーを動かさず、伸び縮みした分だけ下の行を動かす。
            // 作り直したレイアウトでは、ヘッダーの高さが見積もり（28pt）に戻り、その高さで画面に入るときだけ測り直される。
            // ヘッダーの上端が画面の上の外にあると、見積もりのまま画面外と見なされ、ヘッダーが消える。
            // そのため、作り直す間だけ一番上へ移して測らせ、同じフレームの中で元の位置へ戻す。
            let offset = collectionView.contentOffset.y
            let top = -collectionView.adjustedContentInset.top
            collectionView.contentOffset.y = top
            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.layoutIfNeeded()
            let bottom = collectionView.contentSize.height + collectionView.adjustedContentInset.bottom - collectionView.bounds.height
            // 一番上からオーバースクロールしている間（上端より上）は、オーバースクロールの量をそのまま戻す。上端に詰めると、指を離す前にヘッダーが跳ぶ。
            collectionView.contentOffset.y = offset < top ? offset : min(offset, max(bottom, top))
            collectionView.layoutIfNeeded()
        }
    }

    /// ヘッダーの中身が変わって伸び縮みした分を、ヘッダーの下の内容と下の行ごとスプリングで動かしてつなぐ。動きの途中も操作を受け付ける。
    /// ヘッダーを読み終えて下の行を読んでいるときと、`duration`が0のときは、動かさずに`headerDidChangeSize()`と同じく位置を保つ。
    func headerDidChangeSize(animatingWithDuration duration: TimeInterval) {
        guard duration > 0, view.window != nil, headerView != nil, dataSource.snapshot().numberOfSections > 0 else {
            headerDidChangeSize()
            return
        }
        let header = IndexPath(item: 0, section: 0)
        // ここで並べ直すと、伸びた中身を前の高さのヘッダーに押し込んだ形が、動きの出発点になってしまう。並べ直すのは動きの中だけにする。
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        guard let headerFrame = collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: header)?.frame,
              isVisible(headerFrame, below: visibleTop)
        else {
            headerDidChangeSize()
            return
        }
        let offset = collectionView.contentOffset.y
        UIView.animate(springDuration: duration, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            let context = UICollectionViewLayoutInvalidationContext()
            context.invalidateSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader, at: [header])
            self.collectionView.collectionViewLayout.invalidateLayout(with: context)
            self.collectionView.layoutIfNeeded()
            // ヘッダーの上端が表示領域の上端より上にあると、タイムラインは下の行の位置を保とうとして、伸びた分だけスクロール位置を足す。
            // それではヘッダーが上へ伸びて見えるため、`headerDidChangeSize()`と同じく、ヘッダーを動かさず下の行を動かす位置に戻す。
            let top = -self.collectionView.adjustedContentInset.top
            let bottom = self.collectionView.contentSize.height + self.collectionView.adjustedContentInset.bottom - self.collectionView.bounds.height
            self.collectionView.contentOffset.y = offset < top ? offset : min(offset, max(bottom, top))
        }
    }

    /// 画面に出るときに、`id`の行の上端を、ウィンドウの`windowY`の高さに置く。スレッドを、選択した行をタイムラインで見えていた位置に置いて開くのに使う。
    /// 画面に出るまでは、セーフエリアとバーの高さが分からないため、出るときに置く。
    func placeOnAppearing(_ id: ItemID, atWindowY windowY: CGFloat) {
        pendingOpening = (id, windowY)
    }

    /// 開いた時点では選択した行の上に並ぶ行がないため、上の余白を足して、選択した行を選択した位置まで下げる。
    private func applyPendingOpening() {
        guard let opening = pendingOpening, let window = view.window else { return }
        pendingOpening = nil
        collectionView.layoutIfNeeded()
        guard let indexPath = dataSource.indexPath(for: opening.id),
              var frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
        else { return }
        // 選択した行と同じく、ブーストした人や返信先の行を除いた投稿の中身の上端を、選択した位置に合わせる。
        // タイムラインではブーストの行でも、スレッドではブーストした人の行がないため、行の上端で合わせると中身が1行分ずれて重なって見える。
        if let cell = collectionView.cellForItem(at: indexPath) {
            frame.origin.y += Self.contextHeight(of: cell)
        }
        let rowTopInView = frame.minY - collectionView.contentOffset.y
        let targetInView = collectionView.convert(CGPoint(x: 0, y: opening.windowY), from: window).y - collectionView.contentOffset.y
        // 選択した行の上端がバーの下に隠れていたときは、余白は足さず、同じだけ隠れた位置に置く。
        let extra = max(targetInView - rowTopInView, 0)
        isRestoringAnchor = true
        defer { isRestoringAnchor = false }
        openingInset = extra
        collectionView.contentInset.top += extra
        updateBottomInset()
        // 余白を足すと、最上部にいるタイムラインはUIKitが位置を合わせ直すため、ずらす量ではなく位置そのものを置く。
        collectionView.contentOffset.y = frame.minY - targetInView
    }

    /// 開くときに足した上の余白を、上に並んだ行で置き換える。上に並んだ行が余白より低いときは、最上部までスプリングで動かして詰める。
    func releaseOpeningInset() {
        guard openingInset > 0 else { return }
        let offset = collectionView.contentOffset.y
        isRestoringAnchor = true
        // 余白を変えると、UIKitが位置を合わせ直すことがあるため、変える前の位置に置き直す。
        collectionView.contentInset.top -= openingInset
        openingInset = 0
        updateBottomInset()
        collectionView.contentOffset.y = offset
        isRestoringAnchor = false
        if offset < topOffset {
            scrollToTop(
                duration: tuning.value(of: TuningCatalog.insertionScrollDuration),
                bounce: tuning.value(of: TuningCatalog.insertionScrollBounce)
            )
        }
    }

    /// `id`の行のすぐ下の行が表示領域の下端より下にあれば、`id`の行を表示領域の上端まで動かし、下の行を見せる。
    func raiseIfNextRowHidden(_ id: ItemID) {
        collectionView.layoutIfNeeded()
        guard let indexPath = dataSource.indexPath(for: id),
              let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
        else { return }
        let next = IndexPath(item: indexPath.item + 1, section: indexPath.section)
        guard next.item < collectionView.numberOfItems(inSection: indexPath.section),
              let nextFrame = collectionView.layoutAttributesForItem(at: next)?.frame
        else { return }
        let inset = collectionView.adjustedContentInset
        let visibleBottom = collectionView.contentOffset.y + collectionView.bounds.height - inset.bottom
        guard nextFrame.minY >= visibleBottom else { return }
        let maxOffset = max(collectionView.contentSize.height + inset.bottom - collectionView.bounds.height, -inset.top)
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: min(frame.minY - inset.top, maxOffset)), animated: true)
    }

    /// 要素のセル上端を表示領域の上端に合わせる。下に十分な要素がなければ、末尾までスクロールしたところで止める。
    private func scrollToTop(of id: ItemID) {
        restore(ScrollAnchor(id: id, distanceFromVisibleTop: 0))
        let inset = collectionView.adjustedContentInset
        let maxOffset = max(collectionView.contentSize.height + inset.bottom - collectionView.bounds.height, -inset.top)
        if collectionView.contentOffset.y > maxOffset {
            collectionView.contentOffset.y = maxOffset
        }
    }

    /// 表示領域の外にあっても、指定した要素を基準にする。
    func anchor(of id: ItemID) -> ScrollAnchor? {
        collectionView.layoutIfNeeded()
        guard let indexPath = dataSource.indexPath(for: id),
              let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
        else { return nil }
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        return ScrollAnchor(id: id, distanceFromVisibleTop: frame.minY - visibleTop)
    }

    /// 表示領域の上端にかかっている行が、使う人の操作によらず再描画され、上端が表示領域の上端より上、下端が表示領域の中にあるなら、その行と今の高さ。
    /// この行の高さが変わったら、上端ではなく下端の位置を保つ。上端を保つと、伸びた分だけ、下の見えている行がすべて動く。下端を保てば、伸びた分は表示領域の上へ出て、下の行は動かない。
    /// 下端が表示領域の下端より下にある行は、表示領域を覆っていて、どちらの端を保てば読んでいる位置が動かないかは、変わった箇所によるため、上端を保つままにする。
    /// 下に、再描画しない見えている行がないときも、上端を保つままにする。
    private func upwardResizingRow(_ ids: Set<ItemID>, among remaining: Set<ItemID>) -> (id: ItemID, height: CGFloat)? {
        guard !ids.isEmpty, let top = currentAnchor(among: remaining), ids.contains(top.id) else { return nil }
        let halfPixel = 0.5 / max(collectionView.traitCollection.displayScale, 1)
        let visibleBottom = collectionView.contentOffset.y + collectionView.bounds.height - collectionView.adjustedContentInset.bottom
        guard top.distanceFromVisibleTop < -halfPixel,
              let indexPath = dataSource.indexPath(for: top.id), let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame,
              frame.maxY < visibleBottom
        else { return nil }
        // 下に、再描画しない見えている行がなければ、下端を保っても動かずに済む行がない。設定が変わってすべての行を再描画するときなどで、上端を保つままにする。
        let keepsRowBelow = collectionView.indexPathsForVisibleItems.contains { other in
            guard let id = dataSource.itemIdentifier(for: other), remaining.contains(id), !ids.contains(id),
                  let otherFrame = collectionView.layoutAttributesForItem(at: other)?.frame
            else { return false }
            return otherFrame.minY >= frame.maxY - halfPixel && otherFrame.minY < visibleBottom
        }
        return keepsRowBelow ? (top.id, frame.height) : nil
    }

    /// スナップショットを当て、更新前の基準の要素を同じ位置に戻す。戻した基準を返す。
    /// `anchorID`がないか、表示領域の外にあれば、表示領域の上端にあった要素を基準にする。
    /// 画面外の要素の位置を保つと、その要素と表示領域の間で増えた分だけ、読んでいる行が動くため（ギャップの読み込みを待つ間にギャップを越えて読み進めたときなど）。
    /// - Parameter ids: 中身を再描画する行。上端が表示領域の上端より上にある行が含まれていて、その高さが変わったら、その行の下端を保つ（`upwardResizingRow`）。
    ///   再描画しても高さが変わらなければ、上端を保つ。再描画する行には、高さの変わらない行も入るため（同じ絵文字を使う行など）。
    @discardableResult
    private func applyPreservingAnchor(_ snapshot: NSDiffableDataSourceSnapshot<Section, ItemID>, keeping anchorID: ItemID? = nil, resizing ids: Set<ItemID> = []) -> ScrollAnchor? {
        isRestoringAnchor = true
        defer { isRestoringAnchor = false }
        // 表示領域の上端にかかっている行が消えるときは、残る行のうち一番上に見えている行を基準にする。
        // 消える行を基準にすると、当て直したあとに位置を合わせる行がなく、読んでいる行が流れるため。指定された行が消えるときも同じにする。
        let remainingAnchorID = anchorID.flatMap { snapshot.indexOfItem($0) != nil && isVisible($0) ? $0 : nil }
        let remaining = Set(snapshot.itemIdentifiers)
        let upward = remainingAnchorID == nil ? upwardResizingRow(ids, among: remaining) : nil
        guard var anchor = remainingAnchorID.flatMap(anchor(of:)) ?? readingAnchor(among: remaining) else {
            FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: false) }
            return nil
        }
        FrameWork.measure("snapshot.apply") { dataSource.apply(snapshot, animatingDifferences: false) }
        restore(anchor)
        if let upward, upward.id == anchor.id, let indexPath = dataSource.indexPath(for: upward.id),
           let height = collectionView.layoutAttributesForItem(at: indexPath)?.frame.height, abs(height - upward.height) > 0.5 {
            anchor = ScrollAnchor(id: anchor.id, distanceFromVisibleTop: anchor.distanceFromVisibleTop - (height - upward.height))
            restore(anchor)
        }
        return anchor
    }

    private func isVisible(_ id: ItemID) -> Bool {
        collectionView.layoutIfNeeded()
        guard let indexPath = dataSource.indexPath(for: id),
              let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
        else { return false }
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let visibleBottom = collectionView.contentOffset.y + collectionView.bounds.height - collectionView.adjustedContentInset.bottom
        return frame.maxY > visibleTop && frame.minY < visibleBottom
    }

    /// contentOffsetを動かすと、新たに表示されたセルが推定サイズから実サイズへ変わり、基準の位置がまたずれる。
    /// そのため、基準の位置が変わらなくなるまで補正を繰り返す。
    private func restore(_ anchor: ScrollAnchor) {
        for step in 0..<8 {
            collectionView.layoutIfNeeded()
            guard let indexPath = dataSource.indexPath(for: anchor.id),
                  let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
            else {
                lastRestore = (step, false)
                return
            }
            let target = frame.minY - anchor.distanceFromVisibleTop - collectionView.adjustedContentInset.top
            if abs(collectionView.contentOffset.y - target) < 0.01 {
                lastRestore = (step, true)
                return
            }
            collectionView.contentOffset.y = target
        }
        lastRestore = (8, false)
    }

    /// 指で動かしているか、慣性で動いているか。位置を保ったときのログに出す。
    private var scrollPhase: String {
        if collectionView.isTracking { "tracking" } else if collectionView.isDecelerating { "decelerating" } else { "idle" }
    }

    /// 位置を保って並びを置き換えたあとの1秒、スクロール位置が一度に表示領域の高さ以上動いたら、ログに出す。
    /// 置き換えた直後に読んでいる位置が跳ぶことがあり、補正の中で起きたのか、そのあとUIKitが動かしたのかを分けるため。
    /// 位置を変えるとスクロールの通知が届くので、通知のたびに直前の位置と比べる。ほかの補正の最中は、補正で動くので比べない。
    private func checkOffsetLeap() {
        guard let watch = offsetLeapWatch else { return }
        guard mediaTime() < watch.until else {
            offsetLeapWatch = nil
            return
        }
        let offset = collectionView.contentOffset.y
        offsetLeapWatch?.offset = offset
        guard !isRestoringAnchor, abs(offset - watch.offset) >= collectionView.bounds.height else { return }
        logger.info("offset leap after setEntries offset=\(Self.number(watch.offset), privacy: .public)→\(Self.number(offset), privacy: .public) remaining=\(Self.number(watch.until - self.mediaTime()), privacy: .public)s anchor=\(Self.label(watch.anchorID), privacy: .public) distance=\(Self.number(self.distanceFromVisibleTop(of: watch.anchorID)), privacy: .public) contentHeight=\(Self.number(self.collectionView.contentSize.height), privacy: .public) scroll=\(self.scrollPhase, privacy: .public)")
    }

    /// 要素の上端の、表示領域の上端からの距離。ログに出すために読むので、並べ直さずに今の位置から読む。
    private func distanceFromVisibleTop(of id: ItemID) -> CGFloat? {
        guard let indexPath = dataSource.indexPath(for: id),
              let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame
        else { return nil }
        return frame.minY - collectionView.contentOffset.y - collectionView.adjustedContentInset.top
    }

    private static func number(_ value: CGFloat?) -> String {
        value.map { String(format: "%.1f", Double($0)) } ?? "nil"
    }
}

extension TimelineViewController: NoticeScreen {
    /// チップの列の上端。この画面の座標。ナビゲーションバーの下に置く。一番上からオーバースクロールしても下げない。
    /// 新着のボタンが出ていてもずらさず、上に重ねる。ボタンは件数の目安で、隠れてもステータスバーやタブから最上部へ戻れるが、
    /// 出たままのチップは、選択しようとしている間にボタンの出入りで動くと選択できなくなるため。
    var noticeTop: CGFloat {
        view.safeAreaInsets.top + 8
    }

    func noticePlacement(below: CGFloat) -> NoticePlacement {
        NoticePlacement(top: view.convert(CGPoint(x: 0, y: noticeTop), to: nil).y)
    }
}

/// タイムラインのコレクションビュー。本文のリンクに触れて少し止めてから引いても、スクロールできるようにする。
final class TimelineCollectionView: UICollectionView {
    /// ほかのアプリからのドロップをタイムラインでは受けず、画面全体のドロップのハンドラー（`MediaDropTarget`）に回して添付する。
    /// コレクションビューは、ドロップのデリゲートがなくても、Macではファイルのドロップを受け付けて何もせずに終える（Macでログを見て確かめた）。
    private let dropDecliner = DropDecliner()

    override init(frame: CGRect, collectionViewLayout layout: UICollectionViewLayout) {
        super.init(frame: frame, collectionViewLayout: layout)
        dropDelegate = dropDecliner
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 並べ直すたびに、並べ終えたあとで呼ぶ。中でレイアウトし直さずに行のフレームを取得できる。
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        FrameWork.measure("TimelineCollectionView.layoutSubviews") { super.layoutSubviews() }
        onLayout?()
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is LinkHitArea || view is ReadMoreButton || view is PostActionBarButtonView || super.touchesShouldCancel(in: view)
    }
}

/// コレクションビューにドロップを受けさせず、上のビューに回す。
private final class DropDecliner: NSObject, UICollectionViewDropDelegate {
    func collectionView(_ collectionView: UICollectionView, canHandle session: any UIDropSession) -> Bool {
        false
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: any UICollectionViewDropCoordinator) {}
}

extension TimelineViewController: MediaMenuHost {
    /// サムネイルかリンクカードの画像を長押しした。行の要素を探して、メディアのメニューを組む。投稿のメニューは、その「投稿」に入れる。
    func mediaMenu(from view: UIView, at location: CGPoint, groups: MenuLayout<MediaMenuItem>.Groups?) -> BuiltMenu<MediaMenuCommand>? {
        var cellView = view.superview
        while let current = cellView, !(current is UICollectionViewCell) {
            cellView = current.superview
        }
        guard let cell = cellView as? UICollectionViewCell, let indexPath = collectionView.indexPath(for: cell),
              let id = dataSource.itemIdentifier(for: indexPath), let entry = entry(for: id),
              let target = mediaMenuTarget(at: view.convert(location, to: collectionView), in: cell)
        else { return nil }
        return builtMediaMenu(for: target, entry: entry, id: id, groups: groups)
    }

    func mediaMenuWillShow() {
        UserAction.openMenu(screen: texts.dumpName).record()
        menuWillShow()
    }

    func mediaMenuDidHide() {
        menuDidHide()
    }

    /// プレビューの見本では、メディアを選択しても何もしない。
    var offersMediaActions: Bool {
        !isAppearancePreview
    }
}

