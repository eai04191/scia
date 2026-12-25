import os
import SciaCore
import UIKit

/// ログイン中のアカウントの画面一式。タブの組み立てと、各タブの読み込みと接続の寿命をまとめる。
@MainActor
final class SessionController {
    let rootViewController: UIViewController
    /// ウィンドウのルートに置く画面。`rootViewController`を中に持つ。
    let windowRootViewController: InAppBrowserDockContainer
    /// このセッションで使っているアカウント。
    let credential: Credential
    /// このセッションのアカウントが使うプリセットの設定。ウィンドウごとに、開いたアカウントの値で描き、動かす（docs/preset.md）。
    let settings: AppSettings
    let home: FeedTimelineController
    let local: FeedTimelineController
    let federated: FeedTimelineController
    let notifications: NotificationsController
    /// 通知のフィルタリングの設定と、保留中の通知の人数。通知のタブのボタンと設定の画面が同じものを見る。
    private let notificationPolicy: NotificationPolicyModel
    private let filters: FiltersModel
    /// サーバーのお知らせ。アカウントのボタンの点と、メニューから開くシートが同じものを見る。
    let announcements: AnnouncementsModel
    /// タブの画面ごとに置いたアカウントのボタン。お知らせの未読の点を、どれにも付ける。
    private let accountButtons = NSHashTable<UIBarButtonItem>.weakObjects()
    /// 開いているお知らせのシート。
    private weak var presentedAnnouncements: UIViewController?
    /// アカウントの画面の中に置いた、お知らせの画面。
    private weak var embeddedAnnouncements: UIViewController?
    private let bookmarks: SavedStatusesController
    private let favourites: SavedStatusesController
    /// 予約した投稿のタブ。
    private let scheduled: ScheduledStatusesController
    /// タブを無効にしているときに、選んでいるタブにプッシュした予約した投稿のタイムライン。ナビゲーションから外れたものは、次に開くときに手放す。
    private var pushedScheduled: [ScheduledStatusesController] = []
    /// リストとハッシュタグのタイムラインのタブ。並びに出たときに作る。
    private let serverFeeds: ServerFeedRegistry
    /// タブに置いたプロフィール。並びに出たときに作る。
    private let profileTabs: ProfileTabRegistry
    /// タブに置いたプロフィールで、アイコンの代わりに出すその人のアバター。設定の並びにも出す。
    let profileTabIcons: ProfileTabIcons
    /// ハッシュタグのメニューやタップで、開いたタイムラインにプッシュしたハッシュタグのタイムライン。
    private let pushedFeeds: PushedFeedRegistry
    /// タイムラインのタブ。ホーム、ローカル、連合と、作ったリストとハッシュタグ。
    private var tabFeeds: [FeedTimelineController] { [home, local, federated] + serverFeeds.controllers }
    /// タブのタイムラインと、プッシュしているハッシュタグのタイムライン。
    var feeds: [FeedTimelineController] { tabFeeds + pushedFeeds.controllers }
    /// 直近に読んだ自分のリスト。並びを最初の並びに戻したときに、リストを足し直すのに使う。
    /// リストの右上のメニューで、今の設定を出すのにも使う。アプリの中で作ったり変えたりしたら、再読み込みせずに入れる。
    private var loadedLists: [MastodonList]?
    /// アプリの中でリストを作ったり、変えたり、消したりした回数。読み始める前と読み終えたときで違えば、読んだ結果はその変更より古いので使わない。
    private var listChangeCount = 0
    /// 「タブに追加」で足した項目のアイコンを飛ばす処理。並びはタブバーへ後から反映するので、反映し終えてから行き先の切り替えタブを探す。
    private var pendingTabAddFlight: (() -> Void)?
    /// リストを作る、変える、消す。
    private lazy var listEditor = ListEditor(client: client, tasks: tasks.child(), host: self)
    /// 読んでいる最中のもの（`lists`）。起動したときは、始めたときと前面に出たときの両方で読みに来るため、重ねて読まない。
    private var loadingTabSources: Set<String> = []
    /// アカウントの切り替えなどのメニュー。開くたびに呼んで組み立て直す。
    private let accountMenu: @MainActor () -> UIMenu
    /// 確かめてからログアウトする。ログアウトさせないアカウント（ダミー）ではnil。
    private let logOut: (@MainActor () -> Void)?
    /// 「アカウントを管理」の画面で、アカウントを切り替え、ログアウトし、追加する。
    private let accountManagement: AccountManagement
    /// タブを無効にしていて、アカウントの画面から選んでいるタブにプッシュした、ブックマークとお気に入りのタイムライン。
    private let pushedSavedLists = NSHashTable<SavedStatusesController>.weakObjects()
    /// 同じくプッシュした、フォロー中のハッシュタグ。
    private let pushedFollowedTags = NSHashTable<FollowedTagsController>.weakObjects()
    /// 自分で残した投稿のタブ。ブックマーク、お気に入り。
    var savedLists: [SavedStatusesController] { [bookmarks, favourites] + pushedSavedLists.allObjects }
    /// アカウント1つ分の部品（通信、ストリーミング、401の確かめ、電波の回復などのやり直し）と、その決まり。
    private let session: AccountSession
    /// 各タブで共有する、ストリーミングの接続。
    private var streamingHub: StreamingHub { session.streamingHub }
    let client: MastodonClient
    /// 投稿のメニューの「別のアカウントで」に並べる、ログインしているほかのアカウント。
    private let otherAccounts: OtherAccounts
    /// ログイン済みのアカウント。読めないときはnil。
    private let registry: @MainActor () -> AccountRegistry?
    /// 最近使った絵文字や検索した語のような、設定（`AppSettings`）のほかに端末へ残す値の保存先。
    private let defaults: UserDefaults
    /// 時間をおく処理の時計。テストでは手で進める時計に差し替える。
    var clock: any Clock<Duration> = AppDependencies.clock
    /// 編集できるかやミュートの期限を決める今の日付。テストでは決まった日付に差し替える。
    var now: () -> Date = AppDependencies.now
    /// このセッションで始めた処理の所有者。各タイムライン、開いた画面、投稿欄は、この子スコープで処理を始める。
    /// `stop()`で閉じると、開いている画面の数や種類によらず、どれも止まる。
    let tasks: TaskScope
    #if DEBUG
    /// `scia-debug://notice/progress`で出している、確かめるための処理中のチップを進める。
    var debugProgressTask: Task<Void, Never>?
    /// `scia-debug://autoscroll`でタイムラインを動かしている。
    var debugScrollTicker: FrameTicker?
    /// `scia-debug://autoscroll`で動かしている間に、落ちたフレームを数える。
    let debugScrollHitches = ScrollHitchMonitor()
    #endif
    /// 今のアカウントでの投稿の削除。消せたら、どの一覧からも除き、投稿欄の編集や再投稿もやめる。
    /// サーバーが受け付ける言語。投稿欄の言語のシートと「投稿のデフォルト」で使う。
    private let postingLanguages: PostingLanguageCache
    private lazy var quoteControl = QuoteControl(session: session, tasks: tasks)
    private lazy var accountAppearance = AccountPreferencesModel(
        initial: session.preferences,
        load: { [weak session] in
            guard let session else { throw CancellationError() }
            return try await session.reloadPreferences()
        },
        tasks: tasks.child()
    )
    /// Mastodonのウェブの「外観」の設定の画面。
    private var accountAppearanceWebURL: URL { credential.instance.appending(path: "settings/preferences/appearance") }
    private lazy var postingDefaults: PostingDefaultsModel = {
        let model = PostingDefaultsModel(api: .init(session: session), initial: session.preferences, tasks: tasks.child())
        model.onFailure = { [weak self] reason in
            guard let self else { return }
            let title = SessionTexts.Failure.postingDefaults
            operationStatus.recordFailure(title: title, reason: reason)
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
        return model
    }()
    /// 「投稿のデフォルト」の言語のシートに渡すもの。最近選んだ言語は候補に並べるために読むだけで、既定に選んだ言語は記録させない。
    private var postingDefaultLanguages: PostingLanguageSource {
        PostingLanguageSource(recent: RecentPostingLanguages(defaults: defaults, account: credential.handle), load: postingLanguages.languages)
    }
    private lazy var deletion: StatusDeletion = {
        let deletion = StatusDeletion(session: session, composer: composer.model, tasks: tasks) { [weak composer] in
            composer?.willResetForDeletedStatus()
        }
        deletion.slowActivity = slowDeletion
        return deletion
    }()
    /// 選択しても応答が届くまで画面が変わらない操作のうち、後から選択したものに譲らないもの（編集や再投稿の元の本文、引用できるかの確認）を待つ間。
    /// 長引いたら、プロフィールを探すときと同じ時間で「取得中」のチップを出す。後から選択したものに譲る操作（IDで開くスレッド、替えたアカウントでの返信先の検索）は、
    /// 止めた分を数えないよう`LatestLookup`が測り、同じチップを出す（`showSlowFetchProgress`）。
    private lazy var slowFetch: SlowActivity = {
        let activity = SlowActivity(clock: clock) { .seconds(AppDependencies.tuning.value(of: TuningCatalog.profileLookupChipDelay)) }
        activity.onSlowChange = { [weak self] _ in self?.showSlowFetchProgress() }
        return activity
    }()
    /// 投稿の削除の応答を待つ間。長引いたら「削除中」のチップを出す。
    private lazy var slowDeletion: SlowActivity = {
        let activity = SlowActivity(clock: clock) { .seconds(AppDependencies.tuning.value(of: TuningCatalog.profileLookupChipDelay)) }
        activity.onSlowChange = { [weak self] isSlow in self?.showSlowProgress(isSlow, in: .slowDeletion, notice: .slowDeletion, activityID: "slow.deletion") }
        return activity
    }()
    /// プロフィールを開く操作の入口。メンション、リンク、自分のプロフィール、ほかのアプリからのURLのどれで開くときも通し、後から選択したものだけを開く。
    /// 探すのが長引いたら「取得中」のチップを出す。すぐ見つかったときにチップが一瞬だけ出入りしないよう、出すのは少し待ってから。
    private lazy var profileOpening: LatestLookup = {
        let lookup = LatestLookup(clock: clock) { .seconds(AppDependencies.tuning.value(of: TuningCatalog.profileLookupChipDelay)) }
        lookup.onSlowChange = { [weak self] isSlow in self?.showProfileLookupProgress(isSlow) }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
        return lookup
    }()
    /// ユーザーのメニューのメンションとハンドルのコピーで、相手を探す操作の入口。後から選んだものだけを使う。
    private lazy var identityLookup: LatestLookup = {
        let lookup = LatestLookup(clock: clock) { nil }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
        return lookup
    }()
    /// 書いていたアカウントからログアウトして外した返信先か引用元を探す操作と、入れた下書きの返信先か引用元を読み込む操作の入口。後から始めたものだけを生かす。
    /// 探すのが長引いたら「取得中」のチップを出す。選び直して止めた検索は、チップに数えない。
    private lazy var writingAccountLookup: LatestLookup = {
        let lookup = LatestLookup(clock: clock) { .seconds(AppDependencies.tuning.value(of: TuningCatalog.profileLookupChipDelay)) }
        lookup.onSlowChange = { [weak self] _ in self?.showSlowFetchProgress() }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
        return lookup
    }()
    /// 投稿欄の「投稿するアカウント」で、替えた先のサーバーの機能を読み、返信先や引用元を探してから替える操作の入口。後から選んだアカウントだけに替える。
    /// 書いていたアカウントからログアウトして外した返信先を探す処理や、入れた下書きの返信先を読み込む処理（`writingAccountLookup`）を止めないよう、入口を分ける。
    private lazy var accountSwitchLookup: LatestLookup = {
        let lookup = LatestLookup(clock: clock) { .seconds(AppDependencies.tuning.value(of: TuningCatalog.profileLookupChipDelay)) }
        lookup.onSlowChange = { [weak self] _ in self?.showSlowFetchProgress() }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
        return lookup
    }()
    /// 引用元の中の引用のように、IDしか分からない投稿のスレッドを開く操作の入口。後から選択したものだけを開く。
    /// 読むのが長引いたら「取得中」のチップを出す。
    private lazy var statusOpening: LatestLookup = {
        let lookup = LatestLookup(clock: clock) { .seconds(AppDependencies.tuning.value(of: TuningCatalog.profileLookupChipDelay)) }
        lookup.onSlowChange = { [weak self] _ in self?.showSlowFetchProgress() }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
        return lookup
    }()
    /// 外から頼まれた画面のうち、編集履歴、メモ、通報、ユーザーのハッシュタグのように、読んでから開く画面の入口。後から頼まれたものだけを開く。
    private lazy var destinationOpening: LatestLookup = {
        let lookup = LatestLookup(clock: clock) { nil }
        tasks.onClose { [weak lookup] in lookup?.cancel() }
        return lookup
    }()
    /// 「接続の状態」画面に出す、このセッションの接続の状態。
    let diagnostics: ConnectionDiagnostics
    /// 投稿のIDと変換を受け取り、表示しているすべてのタイムラインで、その投稿とそれをブーストした投稿を変える。
    private let updateStatusEverywhere: StatusInteractions.Update
    let interactions: StatusInteractions
    /// 投稿にリアクションする絵文字ピッカー。開くときに、カスタム絵文字と最近使った絵文字を読む。
    private lazy var emojiReactionPicker = {
        let picker = EmojiReactionPicker(completion: TextInputCompletion(
            completion: CompletionModel(sources: completionSources, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)),
            recentEmojis: RecentEmojis(defaults: defaults, instance: credential.instance),
            settings: settings
        ))
        picker.paletteMenu = paletteMenuContext
        return picker
    }()
    private let polls: PollVoting
    /// カードが付く前に受け取った投稿を、見えている間に取り直す。
    private let statusRefresher: StatusRefresher
    /// 「操作の状況」の画面に並べる、処理の途中と最近の失敗。
    let operationStatus: OperationStatus
    /// アプリ全体のアプリ内通知。ウインドウごとのチップの列に配る。
    let notices = NoticeCenter()
    /// 届いた通知を、ステータスバーの場所に流す。
    private(set) lazy var statusBarTicker = StatusBarTicker(settings: settings)
    /// 添付ファイルのビューアで、共有や保存のために落とす処理。ビューアを閉じても保存を続ける。
    private lazy var mediaTransfers = MediaTransferCenter(operationStatus: operationStatus, notices: notices)
    /// タイムラインで選んだ投稿に、まとめてブーストや共有をする。選んだタイムラインを離れても続ける。
    private lazy var batchActions = BatchActionCenter(
        interactions: interactions,
        notices: notices,
        operationStatus: operationStatus,
        tasks: tasks,
        clock: clock,
        fetch: { url, onProgress in try await AppDependencies.mediaDownloads.fileForSharing(for: url, onProgress: onProgress) }
    ) { [weak self] error in
        await self?.failureReason(for: error) ?? ErrorPresentation(error)
    }
    /// 401を受けたときに、トークンが無効になったかを決める。
    private var authorization: AuthorizationCheck { session.authorization }
    private let onReauthenticate: (SessionController, Credential) async -> Void
    /// ログインし直しの途中。続けて選択されても、認可画面を二重に出さない。
    private var isReauthenticating = false
    private let tabBarDelegate: TabReselectionDelegate
    /// タブバーと切り替えタブ。設定のタブの並びから組む。
    let tabs: TabArrangement
    /// `start()`を呼んだ。それより前に並びが変わっても、ホームと通知を読み始めない。
    private var hasStarted = false
    /// 起動したときの、ホームのほかの読み込み（`startAfterHome()`）を始めた。それまでは、アプリに戻っても通知の設定とタブの並びを再読み込みしない。
    /// 終了状態から起動したときも戻ったときの通知が届き、ホームの最初の読み込みと同時に送ると、サーバーで順番待ちになってホームが遅れるため。始めるときに読むので、読み落とさない。
    private var hasStartedAfterHome = false
    /// 画面遷移に、チップの列を相乗りさせる。
    private let navigationDelegate = NoticeNavigationDelegate()
    /// 開いているプロフィール画面。投稿への操作の結果を反映するために持つ。閉じたものは自然に消える。
    private let profiles: ProfileRegistry
    private let moderation: ModerationScreens
    /// 開いているスレッドの画面。投稿への操作の結果を反映するために持つ。閉じたものは自然に消える。
    private let threads: ThreadRegistry
    /// 開いている検索の結果。投稿への操作の結果を反映するために持つ。閉じたものは自然に消える。
    private let searches: SearchRegistry
    /// 検索のタブの一番下の画面。
    private let searchRoot = SearchViewController()
    private var cachedMyAccount: Account?
    /// 走っている`myAccount()`の読み込み。重ねて呼ばれても再送せずに待つ。
    private var myAccountLoad: Task<Void, Never>?
    /// 最後の`myAccount()`の読み込みが失敗した理由。待っていた呼び出しに返す。
    private var myAccountLoadError: (any Error)?
    /// セッションで読んだアカウント。メニューと投稿欄の補完に、メンションされたユーザーのアバターを出すのに使う。
    /// 補完のデータソースは`init`の中で`self`より先に作るので、それより前に作る。
    private let accounts: AccountCache
    /// 読んだ自分のフィルター。ハッシュタグのメニューの「ミュート」を、メニューを組むときに決めるのに使う。
    private let serverFilters: ServerFilterCache
    /// 自分の注目のハッシュタグ。ハッシュタグのメニューの「プロフィールで紹介する」と、投稿欄のハッシュタグの補完で同じものを使う。
    private let ownFeaturedTags: LatestValueCache<[FeaturedTag]>
    /// フォローしているハッシュタグ。ハッシュタグのメニューの「フォロー」を、メニューを組むときに決めるのに使う。
    /// タブの並びに反映する読み込み（`loadTabSources`）とは別に持つ。並びは起動したときとアプリに戻ったときに読み、メニューは開くたびに再読み込みするため。
    private let followedTags: LatestValueCache<[Hashtag]>
    /// 「フォロー中のハッシュタグ」のタブ。
    private let followedTagsList: FollowedTagsController
    /// 補完の候補を読み込むデータソース。投稿欄とプロフィールの編集で使う。
    private let completionSources: CompletionModel.Sources
    /// カスタム絵文字のリストを読めたことを、初期化のあとのセッションへ伝える。
    private let localReactionEmojiRelay = LocalReactionEmojiRelay()
    /// ログインしているサーバーのカスタム絵文字を、ショートコードで引くもの。リアクションに画像のURLを付けないサーバー（Firefishの形）でだけ入れる。
    private var localReactionEmojis: [String: CustomEmoji] = [:] {
        didSet {
            for timeline in timelines.allObjects {
                timeline.localReactionEmojis = localReactionEmojis
            }
        }
    }
    /// このサーバーのカスタム絵文字のリスト。端末に残し、開くたびに補完を作るプロフィールの編集にも、読み込み中を挟まずに渡す。
    private let customEmojis: CustomEmojiCache
    /// タブバーの上の投稿欄。ホームと通知のどちらでも同じ下書きを使う。
    /// 下書き（`composer.model`）はウィンドウが持ち、アカウントを替えて画面一式を作り直しても、次の画面一式に渡す（docs/compose.mdの「アカウントを変えるとき」）。
    let composer: InlineComposeController
    /// このアカウントで書くときの送り先。ウィンドウの下書きをこの画面一式に付け替えるときに渡す。
    private let homeComposeAccount: ComposeAccount<UIImage>
    /// 書き始めたときに始めた、サーバーの上限と既定の公開範囲などの読み込み。共有されたメディアを、読み終えてから足すのに使う。
    private var composeDefaultsTask: Task<Void, Never>?
    /// 画面のどこにドロップした画像や動画でも、投稿欄に添付するハンドラー。
    private let mediaDrop = MediaDropTarget()
    /// 状態や設定をそろえるタイムライン。ホームと通知に加え、開いているプロフィールのタイムラインも入る。閉じたものは自然に消える。
    let timelines = NSHashTable<TimelineViewController>.weakObjects()
    /// タブごとの画面をプッシュするナビゲーション。投稿欄のカプセルなどが覆う高さを配る。
    private let contentNavigations = NSHashTable<ContentNavigationController>.weakObjects()
    /// 開いている編集履歴。添付ファイルを開いた・隠した選択をタイムラインとそろえるために持つ。閉じたものは自然に消える。
    private let editHistories = NSHashTable<EditHistoryViewController>.weakObjects()
    /// 添付ファイルを覆うか。ホームと通知とプロフィールでそろえ、閉じて開き直したプロフィールにも引き継ぐ。
    private var mediaCovers = MediaCovers()
    /// 「続きを読む」で広げた本文。どのタイムラインで広げても、開いているタイムラインと、あとで開くタイムラインにそろえる。
    private var longBodyExpansion = LongBodyExpansion()
    /// タイムラインで見えている画像のプリフェッチ。ログアウトしたら、セッションの所有者（`TaskScope`）と一緒に止める。
    private lazy var mediaPrefetcher = MediaPrefetcher(scope: tasks, store: AppDependencies.mediaImages, network: AppDependencies.network, settings: settings)
    /// fxtwitterから読んだXの投稿。ホームと通知とプロフィールで同じ投稿を1回だけ読む。
    /// 投稿の本文の自動翻訳。iOS 26.4より前ではnil（docs/auto-translation.md）。
    private var translations: StatusTranslationStore? { session.translations }
    private var xPosts: XPostStore { session.xPosts }
    private var composerObscuredHeight: CGFloat = 0
    /// 本文のリンクを開くアプリ内のSafari。シートが覆っている高さも、投稿欄と同じくプッシュした画面の下の余白にする。
    private(set) lazy var browser = InAppBrowser(settings: settings)
    private var browserObscuredHeight: CGFloat = 0
    private var browserCoversTimelines = false
    /// アプリ内のSafariの高さを選ぶシートが覆っている高さ。
    private var heightPickerObscuredHeight: CGFloat = 0
    /// 設定の画面から、アプリ内のSafariの高さを選ぶシートを開くときに、その画面で選んだプリセットの設定。開いたら空にする。
    private var inAppBrowserHeightSettings: AppSettings?
    /// アプリ内のSafariの高さのシートから設定の画面に戻るときに、変え続けるプリセットの設定。アプリのプリセットならnil。開いたら空にする。
    private var settingsReturnTarget: AppSettings?
    /// 出ている設定の画面の数。設定の画面の上に、URLで設定の画面をもう1枚重ねることがある。
    private var shownSettingsCount = 0
    /// プッシュした画面の下を覆っている高さ。投稿欄、アプリ内のSafariのシート、その高さを選ぶシートのうち、いちばん高いもの。
    private var obscuredBottomHeight: CGFloat { max(composerObscuredHeight, browserObscuredHeight, heightPickerObscuredHeight) }
    let logger = SciaLog.logger(category: "session")

    /// - Parameters:
    ///   - accountMenu: アカウントの切り替えなどのメニュー。開くたびに呼んで組み立て直す。
    ///   - logOut: 確かめてからログアウトする。ログアウトさせないアカウントではnil。
    ///   - accountManagement: 「アカウントを管理」の画面で、アカウントを切り替え、ログアウトし、追加する。
    ///   - onReauthenticate: トークンが無効なアカウントで、ログインし直しのボタンが選択されたときに、そのアカウントを渡して呼ぶ。ログインし直しが終わるか、取り消されたら返る。
    ///     このセッションのアカウントのほか、「別のアカウントで」の操作で無効と分かったほかのアカウントも渡す。
    ///   - draft: ウィンドウが持っている下書き。ウィンドウで初めて作る画面一式ならnilで、`draftTasks`の子で作る。渡したら、作ったあとに`rebindDraft()`で付け替える。
    ///   - draftTasks: 下書きの送信とアップロードのタスクの所有者。ウィンドウを閉じるまで閉じない。
    ///   - transport: REST APIの通信。
    ///   - connector: ストリーミングの接続。
    ///   - http: APIの外の通信。
    ///   - defaults: 設定（`AppSettings`）のほかに端末へ残す値の保存先。
    ///   - signedInAccounts: ログインしているアカウントごとの、ウィンドウをまたいで共有するコンポーネント。
    ///   - registry: ログイン済みのアカウント。読めないときはnil。
    init(
        credential: Credential,
        accountMenu: @escaping @MainActor () -> UIMenu,
        logOut: (@MainActor () -> Void)?,
        accountManagement: AccountManagement,
        draft: ComposeModel<UIImage>?,
        draftTasks: TaskScope,
        transport: any HTTPTransport = URLSessionTransport(),
        connector: any WebSocketConnector = URLSessionWebSocketConnector(),
        http: HTTPClient = AppDependencies.http,
        defaults: UserDefaults = .standard,
        signedInAccounts: SignedInAccounts = AppDependencies.signedInAccounts,
        registry: @escaping @MainActor () -> AccountRegistry? = { try? AppDependencies.accounts.get() },
        onReauthenticate: @escaping (SessionController, Credential) async -> Void
    ) {
        self.credential = credential
        self.defaults = defaults
        self.registry = registry
        operationStatus = OperationStatus(store: OperationFailureStore(defaults: defaults, account: credential.handle), now: AppDependencies.now)
        let settings = AppDependencies.settings.forAccount(credential.handle)
        self.settings = settings
        self.onReauthenticate = onReauthenticate
        self.accountMenu = accountMenu
        self.logOut = logOut
        self.accountManagement = accountManagement
        let tuning = AppDependencies.tuning
        #if DEBUG
        let transport = BurstMonitoringTransport(base: FaultInjectingTransport(base: ScenarioMode.server?.transport ?? transport), monitor: RequestBurstLog.monitor)
        let session = AccountSession(
            credential: credential,
            transport: transport,
            connector: FaultInjectingWebSocketConnector(base: ScenarioMode.server?.connector ?? connector),
            http: http,
            settings: settings,
            defaults: defaults,
            // デバッグビルドでのみレスポンスボディも記録する。
            requestLog: RequestLog(includesBody: true),
            tuning: tuning,
            translation: Self.translationSetup(settings: settings),
            pollOperations: Self.pollOperations(client:)
        )
        #else
        let transport = BurstMonitoringTransport(base: transport, monitor: RequestBurstLog.monitor)
        let session = AccountSession(
            credential: credential,
            transport: transport,
            connector: connector,
            http: http,
            settings: settings,
            defaults: defaults,
            tuning: tuning,
            translation: Self.translationSetup(settings: settings),
            pollOperations: Self.pollOperations(client:)
        )
        #endif
        self.session = session
        let tasks = session.tasks
        self.tasks = tasks
        let client = session.client
        otherAccounts = OtherAccounts(current: credential, tasks: tasks, settings: settings, shared: signedInAccounts, defaults: defaults)
        let streamingHub = session.streamingHub
        let home = FeedTimelineController(feed: .home, session: session)
        let local = FeedTimelineController(feed: .local, session: session)
        let federated = FeedTimelineController(feed: .federated, session: session)
        let notifications = NotificationsController(session: session)
        let bookmarks = SavedStatusesController(kind: .bookmarks, session: session)
        let favourites = SavedStatusesController(kind: .favourites, session: session)
        let followedTags = LatestValueCache<[Hashtag]>(label: "followedTags") { [client] in try await client.followedTags() }
        let followedTagsList = FollowedTagsController(followedTags: followedTags, session: session)
        self.followedTags = followedTags
        self.followedTagsList = followedTagsList
        followedTags.onValueChange = { [weak followedTagsList, pushedFollowedTags] tags in
            followedTagsList?.cacheDidLoad(tags)
            for list in pushedFollowedTags.allObjects {
                list.cacheDidLoad(tags)
            }
        }
        // 自分のアカウントを読むのはselfなので、作り終えてからつなぐ。
        let myAccountReference = SessionReference()
        let scheduled = ScheduledStatusesController(client: client, tasks: tasks.child(), settings: settings, myAccount: {
            guard let session = myAccountReference.session else { throw CancellationError() }
            return try await session.myAccount()
        })
        let serverFeeds = ServerFeedRegistry { [weak session] item in
            guard let session else { return nil }
            return switch item {
            case .list(let id, let title):
                FeedTimelineController(feed: .list(id: id), texts: .list(title: title), session: session)
            case .hashtag(let name, _):
                FeedTimelineController(feed: .hashtag(name: name), texts: .hashtag(name: name), session: session)
            case .accountHashtag(let accountID, let acct, let name, _):
                FeedTimelineController(feed: .accountHashtag(accountID: accountID, name: name), texts: .accountHashtag(name: name, acct: acct), session: session)
            case .home, .local, .federated, .notifications, .search, .bookmarks, .favourites, .scheduled, .followedTags, .profile:
                nil
            }
        }
        self.serverFeeds = serverFeeds
        let profileTabs = ProfileTabRegistry { [weak tasks] item in
            guard let tasks, case .profile(let accountID, let acct, _) = item else { return nil }
            let scope = tasks.child()
            let loading = ProfileTabLoadingViewController(title: "@\(acct)", tasks: scope) { try await client.account(accountID) }
            return (loading, scope)
        }
        self.profileTabs = profileTabs
        let profileTabIcons = ProfileTabIcons(settings: settings)
        self.profileTabIcons = profileTabIcons
        self.bookmarks = bookmarks
        self.favourites = favourites
        self.scheduled = scheduled
        session.statuses.register(scheduled.model)
        self.home = home
        self.local = local
        self.federated = federated
        // ローカルと連合は、起動のたびの通信と購読を増やさないよう、初めて開いたときに読み始める。
        // ホームと通知も、無効にしていて起動のときに始めなかったら、開いたときに始める。
        for feed in [home, local, federated] {
            feed.viewController.onAppearing = { [weak feed] in feed?.startIfNeeded() }
        }
        notifications.viewController.onAppearing = { [weak notifications] in notifications?.startIfNeeded() }
        self.notifications = notifications
        notificationPolicy = NotificationPolicyModel(client: client, tasks: tasks.child())
        filters = FiltersModel(api: FiltersModel.API(client: client), tasks: tasks.child())
        announcements = AnnouncementsModel(operations: AnnouncementsModel.Operations(client: client), streamingHub: streamingHub, tasks: tasks.child())
        diagnostics = session.diagnostics
        // コントローラーはHubを持っているので、弱く持って循環させない。
        let pushedFeeds = PushedFeedRegistry()
        self.pushedFeeds = pushedFeeds
        session.onStreamingChange = { [weak streamingHub, weak home, weak local, weak federated, weak notifications, weak serverFeeds, weak pushedFeeds] in
            guard let streamingHub else { return }
            for feed in [home, local, federated] + (serverFeeds?.controllers ?? []) + (pushedFeeds?.controllers ?? []) {
                feed?.showStreamingState(streamingHub.state)
            }
            notifications?.showStreamingState(streamingHub.state)
        }
        self.client = client
        let profiles = ProfileRegistry(relationships: session.relationships)
        self.profiles = profiles
        moderation = ModerationScreens(client: client, tasks: tasks.child(), relationships: session.relationships, accounts: session.accounts, openProfiles: ModerationScreens.OpenProfiles(
            accountIDs: { [weak profiles] domain in profiles?.accountIDs(onDomain: domain) ?? [] },
            apply: { [weak profiles] relationship in profiles?.apply(relationship, reloadsAccount: true) }
        ))
        let threads = ThreadRegistry()
        self.threads = threads
        let searches = SearchRegistry()
        self.searches = searches
        // 同じ投稿がいくつものタブと開いているプロフィールやスレッドにあることがあるため、どれにも反映する。
        let statuses = session.statuses
        let updateStatusEverywhere: StatusInteractions.Update = { id, transform in
            statuses.updateStatus(id, transform)
        }
        self.updateStatusEverywhere = updateStatusEverywhere
        AppDependencies.postCrashGuard.activate(accountID: credential.id)
        interactions = StatusInteractions(operations: .init(client: client), update: updateStatusEverywhere)
        // 付けた投稿は、サーバーが受け付けたところでブックマークやお気に入りのタイムラインの先頭に入れる。外したときは行を残す。
        interactions.onSettle = { [pushedSavedLists] action, status in
            for list in [bookmarks, favourites] + pushedSavedLists.allObjects {
                list.statusDidSettle(action, status)
            }
        }
        polls = session.polls
        let timelines = timelines
        let statusRefresher = StatusRefresher(client: client) { refetched in
            updateStatusEverywhere(refetched.id) { $0.adoptingRefreshed(of: refetched) }
        }
        self.statusRefresher = statusRefresher
        // セッションを閉じたら、取り直している途中でも止める。前のアカウントのトークンで取り直し続けないため。
        tasks.onClose { [weak statusRefresher] in statusRefresher?.stop() }

        let homeNavigation = ContentNavigationController(rootViewController: home.viewController)
        let localNavigation = ContentNavigationController(rootViewController: local.viewController)
        let federatedNavigation = ContentNavigationController(rootViewController: federated.viewController)
        let notificationsNavigation = ContentNavigationController(rootViewController: notifications.viewController)
        let bookmarksNavigation = ContentNavigationController(rootViewController: bookmarks.viewController)
        let favouritesNavigation = ContentNavigationController(rootViewController: favourites.viewController)
        let scheduledNavigation = ContentNavigationController(rootViewController: scheduled.viewController)
        let followedTagsNavigation = ContentNavigationController(rootViewController: followedTagsList.viewController)
        let searchNavigation = ContentNavigationController(rootViewController: searchRoot)
        let tabs = TabArrangement(
            navigation: { item in
                switch item {
                case .home: homeNavigation
                case .local: localNavigation
                case .federated: federatedNavigation
                case .notifications: notificationsNavigation
                case .bookmarks: bookmarksNavigation
                case .favourites: favouritesNavigation
                case .scheduled: scheduledNavigation
                case .followedTags: followedTagsNavigation
                case .search: searchNavigation
                case .list, .hashtag, .accountHashtag: serverFeeds.navigation(for: item)
                case .profile: profileTabs.navigation(for: item)
                }
            },
            layout: settings.tabLayout(for: credential.handle),
            restoring: settings.switchTabItem(for: credential.handle),
            settings: settings
        )
        tabs.onSwitchSelectionChange = { [handle = credential.handle] item in
            settings.setSwitchTabItem(item, for: handle)
        }
        // 最後に見ていたタブから開く。その項目を無効にしていたら、先頭のタブのままにする。
        if let shown = settings.shownTabItem(for: credential.handle) {
            tabs.show(shown)
        }
        tabs.icon = { [profileTabIcons] in profileTabIcons.icon(for: $0) }
        profileTabIcons.onChange = { [weak tabs] in tabs?.refreshIcons() }
        self.tabs = tabs
        let tabBarController = tabs.tabBarController
        notifications.onUnreadCountChange = { [weak tabs] count, isLowerBound in
            tabs?.setNotificationsBadge(count == 0 ? nil : isLowerBound ? "\(count)+" : "\(count)")
        }
        let scrollToTop = { (navigation: UINavigationController) -> Void in
            TimelineViewController.shown(in: navigation.viewControllers.first)?.scrollToNewest()
        }
        tabBarDelegate = TabReselectionDelegate(reselectRoot: TabReselectionDelegate.reselectRoot(of:), navigation: { [weak tabs] in tabs?.navigation(for: $0) }) { tabBarController in
            // タブの切り替えには画面遷移の動きがないため、チップだけを短く動かす。
            tabBarController.noticeOverlay?.follow(nil)
        }
        tabBarController.delegate = tabBarDelegate
        var media: ComposeMediaService<UIImage> = session.composeMediaService { file in
            await LocalMediaThumbnail.make(for: file, maxPixelSize: ComposeAttachmentStrip.thumbnailPixelSize)
        }
        #if DEBUG
        media.upload = { [upload = media.upload] file in
            if let delay = DebugFaults.slowUploadDelay {
                try await AppDependencies.clock.sleep(for: delay)
            }
            return try await upload(file)
        }
        #endif
        let redraft = session.composeRedraftService()
        let accounts = session.accounts
        self.accounts = accounts
        serverFilters = ServerFilterCache(label: "filters") { [client] in try await client.filters() }
        let ownFeaturedTags = LatestValueCache<[FeaturedTag]>(label: "featuredTags") { [client] in try await client.featuredTags() }
        self.ownFeaturedTags = ownFeaturedTags
        // キャッシュが自分で始めた通信も、ログアウトやアカウントの切り替えで止める。
        tasks.onClose { [weak serverFilters, weak ownFeaturedTags, weak followedTags] in
            serverFilters?.close()
            ownFeaturedTags?.close()
            followedTags?.close()
        }
        let customEmojis = AppDependencies.customEmojis.cache(for: credential.instance)
        self.customEmojis = customEmojis
        #if DEBUG
        let debugCustomEmojiHost: @MainActor () -> String? = { defaults.string(forKey: "debug.customEmojiHost") }
        #endif
        var completionSources = CompletionModel.Sources(
            searchAccounts: { query, limit in try await client.searchAccountsForCompletion(query, limit: limit) },
            searchHashtags: { query, limit in try await client.searchHashtagsForCompletion(query, limit: limit) },
            customEmojis: {
                #if DEBUG
                // 検証用。ほかのサーバーの絵文字のリストを、ログインせずに絵文字ピッカーへ出す。
                if let host = await debugCustomEmojiHost(), let url = URL(string: "https://\(host)/api/v1/custom_emojis") {
                    let decoder = JSONDecoder()
                    decoder.keyDecodingStrategy = .convertFromSnakeCase
                    return ServerEmoji.lastOfEachShortcode(try decoder.decode([ServerEmoji].self, from: try await AppDependencies.remoteFetch.data(from: url)))
                }
                #endif
                return try await client.customEmojis()
            },
            featuredTags: {
                // 補完が読むのは、まだ持っていないか、前に読めなかったときだけなので、そのたびに再読み込みする。
                await ownFeaturedTags.refresh(purpose: .display)
                return try await ownFeaturedTags.latest()
            },
            recentTags: { try await client.featuredTagSuggestions() },
            statusTags: { [accountID = credential.accountID] in try await client.recentStatusTags(of: accountID) },
            // 読めなかった人は返らないだけで、失敗はAccountCacheがログに残す。
            accounts: { ids in await Array(accounts.load(ids).values) }
        ).remembering(customEmojisIn: customEmojis).readingPersonalEmojiSet(with: client) { [session] in try await session.loadedCapabilities() }
        // パレットや補完がカスタム絵文字のリストを読めたときにも、リアクションの画像を引くリストを合わせる。
        let loadCustomEmojis = completionSources.customEmojis
        completionSources.customEmojis = { [localReactionEmojiRelay] in
            let emojis = try await loadCustomEmojis()
            await localReactionEmojiRelay.didLoad(emojis)
            return emojis
        }
        self.completionSources = completionSources
        let completion = CompletionModel(sources: completionSources, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning), recentMentions: RecentMentions(defaults: defaults, account: credential.handle))
        let postingLanguages = PostingLanguageCache { try await client.postingLanguages() }
        self.postingLanguages = postingLanguages
        // 送った結果は、送り始めたときの画面一式に知らせる。下書きはウィンドウが持つので、送っている間にアカウントを替えると、替えた先の画面一式の一覧に入れないため。
        let homeComposeAccount = ComposeAccount(
            id: credential.id,
            myAccountID: credential.accountID,
            media: media,
            redraft: redraft,
            onRedraftDeleted: { [weak statuses = session.statuses] id in statuses?.removeStatus(id) },
            onSubmitted: { submitted in myAccountReference.session?.didSubmit(submitted) },
            // 予約の再投稿を送っている間にウィンドウのアカウントを切り替えると、送り終えたときにはこの画面一式は止まっていて、元の予約を取り消さずに残る。
            // 取り消しの失敗を出す画面一式がないため。送っている間の短い切り替えに限られるので、ここでは扱わない。
            onScheduleRewritten: { id in myAccountReference.session?.cancelRewrittenSchedule(id) },
            customVisibilities: { [weak session] in session?.capabilities.customVisibilities ?? .none },
            supportsLocalOnly: { [weak session] in session?.capabilities.supportsLocalOnly ?? false },
            loadAudienceDestinations: { kind in try await client.audienceDestinations(kind) }
        ) { [session] draft in try await session.submit(draft) }
        self.homeComposeAccount = homeComposeAccount
        composer = InlineComposeController(
            model: draft ?? ComposeModel<UIImage>(tasks: draftTasks.child(), home: homeComposeAccount, backgroundTime: BackgroundTime.request),
            completion: completion,
            recentEmojis: RecentEmojis(defaults: defaults, instance: credential.instance),
            languages: PostingLanguageSource(recent: RecentPostingLanguages(defaults: defaults, account: credential.handle), load: postingLanguages.languages),
            settings: settings
        )
        rootViewController = tabBarController
        windowRootViewController = InAppBrowserDockContainer(content: tabBarController)
        prepare(searchRoot)
        composer.paletteMenu = paletteMenuContext
        otherAccounts.paletteMenu = paletteMenuContext
        tabBarController.view.addInteraction(UIDropInteraction(delegate: mediaDrop))
        // ペーストと同じく、書きかけの下書きがあっても聞かずに後ろに足す。
        mediaDrop.onDrop = { [weak self] drop in self?.receiveDroppedMedia(drop) }
        composer.model.onMediaReduced = { [weak self] kind in
            self?.notices.showTransient(.mediaReduced(kind), duration: tuning.value(of: TuningCatalog.mediaSavedChipDuration))
        }
        // 添付しなかったことは失敗に近く、文も長いので、失敗と同じ時間だけ出す。
        composer.model.onPastedMediaSkipped = { [weak self] kinds in
            self?.notices.showTransient(.pastedMediaSkipped(kinds), duration: tuning.value(of: TuningCatalog.noticeFailureChipDuration))
        }
        composer.onLinkTitleLoadingChange = { [weak self] in self?.linkTitleActivityDidChange() }
        composer.onLinkTitleFailed = { [weak self] failure in self?.linkTitleDidFail(failure) }
        composer.model.onAccountChange = { [weak self] account in self?.composeAccountDidChange(account) }
        composer.onSwitchToHomeAccount = { [weak self] in self?.composer.model.switchAccount(to: nil) }
        composer.writingAccountChoices = { [weak self] in self?.writingAccountChoices() ?? [] }
        composer.hasOtherWritingAccounts = { [weak self] in self?.otherAccounts.hasOthers ?? false }
        composer.onChooseWritingAccount = { [weak self] id in self?.chooseWritingAccount(id) }
        session.onCredentialsInvalid = { [weak self] in self?.credentialsDidBecomeInvalid() }
        session.onCapabilitiesLoad = { [weak self] capabilities in
            if let style = capabilities.emojiReactions {
                self?.interactions.emojiReactionStyle = style
                if style.omitsLocalEmojiImages {
                    self?.loadLocalReactionEmojis()
                }
            }
            for timeline in self?.timelines.allObjects ?? [] {
                timeline.capabilities = capabilities
            }
            if !capabilities.hasLocalTimeline {
                self?.local.markUnavailableOnServer()
            }
        }
        session.onPreferencesLoad = { [weak self] preferences in
            for timeline in self?.timelines.allObjects ?? [] {
                timeline.spoilerExpansion.expandsByDefault = preferences.expandsSpoilers
            }
            // 「投稿のデフォルト」で変えた値を、開いている投稿欄の既定にも反映する。自分で選んでいた値は変えない。
            self?.applyComposeDefaults()
        }
        for viewController in [home.viewController, local.viewController, federated.viewController, notifications.viewController, bookmarks.viewController, favourites.viewController, followedTagsList.viewController] {
            configureTabRoot(viewController)
        }
        followedTagsList.viewController.onSearchRowSelect = { [weak self, weak viewController = followedTagsList.viewController] row in
            guard let self, let viewController else { return }
            selectSearchResultRow(row, of: nil, from: viewController)
        }
        // 並びにあるリストとハッシュタグは、タブを組んだときに作ってある。それ以後に作るものも、ここで同じように整える。
        serverFeeds.onCreate = { [weak self] item, controller, navigation in
            self?.configureServerFeed(controller, for: item, in: navigation)
        }
        profileTabs.onCreate = { [weak self] item, loading, navigation in
            self?.configureProfileTab(loading, for: item, in: navigation)
        }
        composer.onBeginEditing = { [weak self] in
            self?.applyComposeDefaults()
            // アプリ内のSafariのシートは投稿欄より手前に出るため、書いている間は伏せた高さまで下げる。
            self?.browser.lowerForCompose()
        }
        composer.onEndEditing = { [weak self] in self?.browser.restoreAfterCompose() }
        composer.onOpenWithoutEditing = { [weak self] in self?.applyComposeDefaults() }
        composer.presenterAboveInlineCompose = { [weak tabBarController] in
            // 投稿欄より手前にあるのは、アプリ内のSafariのシートだけのとき。ほかの画面を出していれば、その上には重ねない。
            guard let tabBarController else { return nil }
            let top = tabBarController.frontmostPresented
            return top === tabBarController || top is InAppBrowserSheet ? top : nil
        }
        composer.onShowReplyTarget = { [weak tabs] status in
            // 今見えているタイムライン（ホーム、通知、開いているプロフィール）に返信先があれば、そこへ戻る。なければ動かさない。
            let navigation = tabs?.selectedNavigation
            TimelineViewController.shown(in: navigation?.topViewController)?.scrollToStatus(status.id, displayedID: status.displayed.id)
        }
        composer.onObscuredHeightChange = { [weak self] height in
            guard let self else { return }
            composerObscuredHeight = height
            applyObscuredBottomHeight()
        }
        browser.onObscuredHeightChange = { [weak self] height in
            guard let self else { return }
            browserObscuredHeight = height
            applyObscuredBottomHeight()
        }
        browser.onDockedHeightChange = { [weak self] height, animated in
            self?.windowRootViewController.setReservedHeight(
                height > 0 ? height + CGFloat(SpacingScale.s1) : 0,
                contentOverhang: CGFloat(tuning.value(of: TuningCatalog.inAppBrowserDockContentOverhang)),
                cornerRadius: CGFloat(tuning.value(of: TuningCatalog.inAppBrowserDockCornerRadius)),
                duration: animated ? tuning.value(of: TuningCatalog.inAppBrowserDockDuration) : 0
            )
        }
        browser.onPresenceChange = { [weak self] _ in self?.applyShowsFocusInlineCompose() }
        browser.onCoverageChange = { [weak self] covered in
            guard let self else { return }
            browserCoversTimelines = covered
            for timeline in timelines.allObjects {
                timeline.setCoveredByInAppBrowser(covered)
            }
        }
        notices.showOperationStatus = { [weak self] presenter in self?.showOperationStatus(from: presenter) }
        myAccountReference.session = self
        scheduled.viewController.mediaTransfers = mediaTransfers
        scheduled.viewController.notices = notices
        scheduled.viewController.onOpenURL = { [weak self] url, browser in self?.open(url, in: browser) }
        session.statuses.onQuoteSourcesChange = { [weak self] changes, change in self?.applyQuoteSourceChanges(changes, affecting: change) }
        composer.onShowScheduledStatuses = { [weak self] in self?.open(.scheduled) }
        scheduled.onRewrite = { [weak self] status in self?.confirmRewriting(status) }
        installAccountButton(on: scheduled.viewController)
        installNotificationRequests()
        installAccountButton(on: searchRoot)
        announcements.onUnreadCountChange = { [weak self] _ in self?.updateAccountBadges() }
        announcements.onReactionFailure = { [weak self] error in self?.reportAnnouncementReactionFailure(error) }
        streamingHub.onEvent = { [weak self] event in
            switch event {
            case .statusUpdate(let edited): self?.session.statuses.changeQuoteSources(.status(edited.id)) { $0.edit(edited) }
            case .delete(let id):
                self?.session.statuses.changeQuoteSources(.status(id)) { $0.delete(id) }
                // 再投稿している元の投稿がほかの端末で消えたら、やめる前に確かめるようにする。
                self?.composer.model.redraftedStatusWasDeleted(id, stopsRedrafting: false)
            case .emojiReaction(let update):
                // 同じイベントがストリームごとに届いても、数を置き換えるだけなので結果は変わらない。
                guard let self else { return }
                interactions.apply(update, myAccountID: credential.accountID)
            case .update, .notification, .filtersChanged, .notificationsMerged, .announcement, .announcementReaction, .announcementDelete, .unhandled: break
            }
        }
        translations?.onChange = { [weak self] ids in
            for timeline in self?.timelines.allObjects ?? [] {
                timeline.applyTranslations(ids)
            }
        }
        session.onTranslationSettingsChange = { [weak self] in
            for timeline in self?.timelines.allObjects ?? [] {
                timeline.applyTranslationLanguages()
            }
        }
        xPosts.onChange = { [weak self] id in
            for timeline in self?.timelines.allObjects ?? [] {
                timeline.applyXPost(id: id)
            }
        }
        configureStatusBarTicker(tabBarController: tabBarController)
        for navigation in [homeNavigation, localNavigation, federatedNavigation, notificationsNavigation, bookmarksNavigation, favouritesNavigation, scheduledNavigation, followedTagsNavigation, searchNavigation] {
            configure(navigation, scrollToTop: scrollToTop)
        }
        tabs.onPlacementChange = { [weak self] in self?.applyEnabledItems($0) }
        applyEnabledItems(tabs.placement)
        observeTabLayout()
        observeUserDisplays()
        observeHidesEmptyComposeBar()
        observeAvatarShape()
        // 投稿欄を置くとタブバーの画面を読み込むため、各タイムラインの設定を終えてから置く。
        composer.install(in: tabBarController)
    }

    private func observeUserDisplays() {
        withObservationTracking {
            settings.userDisplays.observeChanges()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor [weak self] in
                guard let self, !tasks.isClosed else { return }
                for item in tabs.placement.tabs + tabs.placement.switchable {
                    if case .profile(let id, _, _) = item, let account = accounts.account(id) {
                        loadProfileTabIcon(of: account, for: item)
                    }
                }
                observeUserDisplays()
            }
        }
    }

    /// 設定でタブの並びを変えたら、タブバーを組み直し、無効にした項目の購読をやめ、有効にした項目の購読を戻す。
    private func observeTabLayout() {
        let handle = credential.handle
        withObservationTracking {
            _ = settings.tabLayout(for: handle)
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor [weak self] in
                guard let self, !tasks.isClosed else { return }
                // 最初の並びに戻したら、リストが消えるので足し直す。足し直した変更は、もう一度ここへ来て反映する。
                addMissingServerItemsToTabLayout()
                let layout = settings.tabLayout(for: handle)
                // ハッシュタグ、ユーザーのハッシュタグ、プロフィールは、「タブから外す」で並びから外したら、タイムラインを止めて捨てる。
                let userAdded = Set(Self.userAddedItems(in: layout))
                tabs.forget(serverFeeds.removeAll(where: \.isUserAdded, except: userAdded))
                tabs.forget(profileTabs.removeAll(except: userAdded))
                profileTabIcons.removeAvatars(except: Set(userAdded.compactMap { item in
                    if case .profile(let accountID, _, _) = item { accountID } else { nil }
                }))
                tabs.apply(layout)
                if let flight = pendingTabAddFlight {
                    pendingTabAddFlight = nil
                    flight()
                }
                observeTabLayout()
            }
        }
    }

    /// 並びに合わせて、無効にした項目の購読をやめ、有効にした項目の購読を戻す。
    /// 起動のあとに有効にしたホームと通知は、ここで読み始める。ローカルと連合は、開いたときに読み始める。
    private func applyEnabledItems(_ placement: TabPlacement) {
        for feed in tabFeeds {
            feed.setEnabled(placement.location(of: TabItem(feed.feed)) != .disabled)
        }
        notifications.setEnabled(placement.location(of: .notifications) != .disabled)
        // 見せていたタイムラインを無効にしたら、UIKitが選んだ先頭のタブへ移り、見せなくなる。
        applyShownSavedLists()
        guard hasStarted else { return }
        loadProfileTabIcons(placement)
        if placement.location(of: .home) != .disabled {
            home.startIfNeeded()
        }
        if placement.location(of: .notifications) != .disabled {
            notifications.startIfNeeded()
        }
    }

    /// ブックマークとお気に入りのタイムラインに、タブで見せているかを伝える。見せ始めたら最新の分を読み、見せなくなったら外した行を消す。
    /// 上にスレッドやビューアを重ねても、タブで見せていることは変わらないので、消さない。
    private func applyShownSavedLists() {
        for list in [bookmarks, favourites] {
            list.setShown(TabItem(list.kind).map(tabs.isShowing) ?? false)
        }
        followedTagsList.setShown(tabs.isShowing(.followedTags))
        // アカウントの画面からプッシュしたものは、プッシュした先のタブを選んでいる間、見せている扱いにする。
        for list in pushedSavedLists.allObjects {
            list.setShown(list.viewController.navigationController === tabs.selectedNavigation)
        }
        for list in pushedFollowedTags.allObjects {
            list.setShown(list.viewController.navigationController === tabs.selectedNavigation)
        }
    }

    /// 見ているタブの項目を、次に起動したときに開けるよう保存しておく。
    private func rememberShownTab() {
        guard let item = tabs.shownItem else { return }
        settings.setShownTabItem(item, for: credential.handle)
    }

    /// 設定でオフにしている間、この機種で使えない間、通知タブを見ている間、ビューアのように画面全体を覆う画面を出している間は流さない。
    /// 選択すると通知タブを開く。投稿を1件だけ開く画面がまだないため。
    private func configureStatusBarTicker(tabBarController: UITabBarController) {
        let ticker = statusBarTicker
        ticker.scene = { [weak tabBarController] in tabBarController?.view.window?.windowScene }
        ticker.rootController = { [weak tabBarController] in tabBarController }
        ticker.canShow = { [weak tabBarController, weak tabs, settings] in
            guard settings.showsStatusBarTicker, StatusBarCutout.isAvailable else { return false }
            guard let tabBarController, let tabs, !tabs.isShowing(.notifications) else { return false }
            // ビューアの上に代替テキストのシートを重ねたときのように、手前がシートでも奥に画面全体を覆う画面があれば流さない。
            var presented = tabBarController.presentedViewController
            while let current = presented {
                if [.fullScreen, .overFullScreen, .custom].contains(current.modalPresentationStyle) { return false }
                presented = current.presentedViewController
            }
            return true
        }
        ticker.onTap = { [weak tabs, weak ticker] in
            UserAction.selectTab("notifications").record()
            tabs?.show(.notifications)
            ticker?.clear()
        }
        tabs.onShownItemChange = { [weak self] in
            ticker.reevaluate()
            self?.applyShownSavedLists()
            self?.rememberShownTab()
        }
        notifications.onArrival = { notification, verdict in ticker.receive(notification, verdict: verdict) }
        tabBarDelegate.onSelect = { [weak self] in
            ticker.reevaluate()
            self?.applyShownSavedLists()
            self?.rememberShownTab()
        }
        observeStatusBarTickerSetting()
        #if DEBUG
        for feed in feeds {
            feed.onDummyNotifications = { DummyNotifications.stream(into: ticker) }
            feed.onSetStatusBarTickerLooping = { [weak ticker] isOn in ticker?.setLooping(isOn, items: DummyNotifications.samples) }
            feed.isStatusBarTickerLooping = { [weak ticker] in ticker?.isLooping ?? false }
        }
        #endif
    }


    /// 自動翻訳の、アプリが用意するコンポーネント。iOS 26.4より前ではnil（docs/auto-translation.md）。
    private static func translationSetup(settings: AppSettings) -> StatusTranslationSetup? {
        var translator: (any StatusTranslating)?
        if #available(iOS 26.4, *) {
            translator = SystemStatusTranslator()
        }
        #if DEBUG
        translator = DebugStatusTranslator(system: translator)
        #endif
        guard let translator else { return nil }
        return StatusTranslationSetup(
            translator: translator,
            targetLanguage: { settings.resolvedTranslationTarget.minimalIdentifier },
            // 選んだ翻訳モードに加えて、Apple Intelligenceのモデルが使えるかの変化も追える。
            strategy: { settings.resolvedTranslationStrategy }
        )
    }

    /// 設定でステータスバーの通知をオフからオンにしたら、どう出るかが分かるよう、デモの通知を1件流す。
    private func observeStatusBarTickerSetting() {
        let wasOn = settings.showsStatusBarTicker
        withObservationTracking {
            _ = settings.showsStatusBarTicker
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                guard let self, !self.tasks.isClosed else { return }
                if !wasOn, self.settings.showsStatusBarTicker {
                    self.showStatusBarTickerDemo()
                }
                self.observeStatusBarTickerSetting()
            }
        }
    }

    /// デモの通知。差出人は自分のアカウントにし、実物の通知と同じくアバターと名前を出す。
    private func showStatusBarTickerDemo() {
        tasks.run(.action) { [weak self] in
            guard let self else { return }
            do {
                let account = try await myAccount()
                statusBarTicker.receive(StatusBarTickerItem(id: "demo", kind: .favourite, account: account, subject: .text(RichText.plain(SessionTexts.statusBarTickerDemo, emojis: []))))
            } catch {
                logger.info("statusBarTicker demo skipped: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    /// 右上の投稿欄で書き始めるボタンは、投稿欄に触れられないときに出す。アプリ内のSafariのシートの裏に隠れている間と、設定で空の投稿欄を隠している間。
    /// 設定で隠しているときは、下書きがあって投稿欄が見えていても出したままにする。下書きの有無でボタンが出たり消えたりしないようにするため。
    private var showsFocusInlineCompose: Bool {
        browser.isPresented || settings.hidesEmptyComposeBar
    }

    private func applyShowsFocusInlineCompose() {
        for timeline in timelines.allObjects {
            timeline.setShowsFocusInlineCompose(showsFocusInlineCompose)
        }
    }

    private func observeHidesEmptyComposeBar() {
        withObservationTracking {
            _ = settings.hidesEmptyComposeBar
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                guard let self, !self.tasks.isClosed else { return }
                self.applyShowsFocusInlineCompose()
                self.observeHidesEmptyComposeBar()
            }
        }
    }

    /// 投稿欄の書いているアカウントのアバターは切り抜いた画像で持つので、アバターの角の丸さが変わったら切り抜き直す。
    private func observeAvatarShape() {
        withObservationTracking {
            _ = settings.global.avatar.shape
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                guard let self, !self.tasks.isClosed else { return }
                // ほかのアカウントで書いているときだけ、書いているアカウントのアバターを出している。
                let id = self.composer.model.writingAccountID
                if id != self.credential.id, let source = self.composeSource(for: id) {
                    self.loadWritingAccountAvatar(of: source)
                }
                self.observeAvatarShape()
            }
        }
    }

    private func applyObscuredBottomHeight() {
        for navigation in contentNavigations.allObjects {
            navigation.coveredBottomHeight = obscuredBottomHeight
        }
    }

    /// タブの一番下の画面のタイムラインに、アカウントのボタンを置き、投稿への操作とプロフィールを開けるようにする。
    private func configureTabRoot(_ viewController: TimelineViewController) {
        installAccountButton(on: viewController)
        #if DEBUG
        viewController.onDebugURL = { [weak self] url in self?.handle(url) }
        #endif
        configure(viewController)
    }

    /// タブのルートの画面の左上に、アカウントのボタンを置く。
    private func installAccountButton(on viewController: UIViewController) {
        let accountMenu = accountMenu
        viewController.navigationItem.leftBarButtonItem = Self.accountButton(for: credential) { [weak self] in
            let account = UIAction(title: SettingsPage.account.title(), image: UIImage(systemName: "person.text.rectangle")) { _ in
                self?.open(.account)
            }
            let recent = UIAction(title: OperationStatusTexts.title, image: UIImage(systemName: "list.bullet.clipboard")) { _ in
                self?.showOperationStatus()
            }
            let settings = UIAction(title: SettingsPage.rootTitle, image: UIImage(systemName: "gearshape")) { _ in
                self?.open(.settings(nil))
            }
            // お知らせは、未読があるときだけ並べる。未読がなければ、アカウントの画面から開く。決まりはdocs/account-screen.mdにある。
            let unread = self?.announcements.unreadCount ?? 0
            let announcements = UIAction(title: SessionTexts.announcements, subtitle: SessionTexts.unreadAnnouncements(count: unread), image: UIImage(systemName: "megaphone")) { _ in
                self?.showAnnouncements()
            }
            let top = unread > 0 ? [account, recent, settings, announcements] : [account, recent, settings]
            return UIMenu(children: [UIMenu(options: .displayInline, children: top)] + accountMenu().children)
        }
        if let item = viewController.navigationItem.leftBarButtonItem {
            accountButtons.add(item)
            applyAccountBadge(to: item)
        }
    }

    /// 未読のお知らせがあれば、アカウントのボタンに点を付ける。
    private func updateAccountBadges() {
        for item in accountButtons.allObjects {
            applyAccountBadge(to: item)
        }
    }

    private func applyAccountBadge(to item: UIBarButtonItem) {
        let unread = announcements.unreadCount
        item.badge = unread > 0 ? .indicator() : nil
        item.accessibilityHint = unread > 0 ? SessionTexts.unreadAnnouncementsHint(count: unread) : nil
    }

    /// タブのナビゲーションで、チップの列を画面遷移に合わせ、Macでバーの空いたところをクリックしたらタイムラインを最上部へ動かす。
    /// プッシュしたどの画面でも、投稿欄のカプセルなどが覆う下端を空ける。
    private func configure(_ navigation: ContentNavigationController, scrollToTop: @escaping (UINavigationController) -> Void) {
        navigation.delegate = navigationDelegate
        contentNavigations.add(navigation)
        navigation.coveredBottomHeight = obscuredBottomHeight
        // 奥の画面を開いているときは、その画面の上のバーなので、タイムラインは動かさない。
        navigation.onEmptyBarClickOnMac = { [weak navigation] in
            guard let navigation, navigation.viewControllers.count == 1 else { return }
            scrollToTop(navigation)
        }
    }

    /// 並びに出たリストやハッシュタグのタイムラインを、ホームやローカルと同じように整える。ローカルと同じく、初めて開いたときに読み始める。
    private func configureServerFeed(_ controller: FeedTimelineController, for item: TabItem, in navigation: ContentNavigationController) {
        configureTabRoot(controller.viewController)
        if item.isAccountHashtag {
            controller.viewController.screenBarItems = [tabToggleItem(for: item)]
        }
        if case .hashtag(let name, _) = item {
            controller.viewController.screenBarItems = hashtagBarItems(name: name, on: controller.viewController)
        }
        if case .list(let id, let title) = item {
            controller.viewController.screenBarItems = [listEditor.barItem(listID: id, fallbackTitle: title) { [weak self, weak viewController = controller.viewController] title in
                guard let viewController else { return }
                self?.openListMembers(listID: id, title: title, from: viewController)
            }]
        }
        configure(navigation) { navigation in
            (navigation.viewControllers.first as? TimelineViewController)?.scrollToNewest()
        }
        controller.viewController.onAppearing = { [weak controller] in controller?.startIfNeeded() }
        controller.showStreamingState(streamingHub.state)
        controller.setEnabled(tabs.placement.location(of: TabItem(controller.feed)) != .disabled)
    }

    /// 並びに出たプロフィールのタブを整える。アカウントを読めたら、プロフィール画面に差し替え、前に出ている間は新着を読ませる。
    private func configureProfileTab(_ loading: ProfileTabLoadingViewController, for item: TabItem, in navigation: ContentNavigationController) {
        installAccountButton(on: loading)
        loading.describe = { [weak self] error in await self?.failureReason(for: error) ?? ErrorPresentation(error) }
        configure(navigation) { navigation in
            (navigation.viewControllers.first as? TimelineViewController)?.scrollToNewest()
        }
        loading.onAccount = { [weak self] account in
            self?.loadProfileTabIcon(of: account, for: item)
        }
        loading.onLoad = { [weak self, weak navigation] account in
            guard let self, let navigation, let tasks = profileTabs.tasks(for: item) else { return }
            let (controller, viewController) = makeProfile(account, tasks: tasks.child())
            configureTabRoot(viewController)
            viewController.screenBarItems.append(tabToggleItem(for: item))
            // 切り替えタブの中なら、見出しのメニューで項目を切り替える。タブの並びは一番下の画面に付けているので、差し替える画面に移す。
            viewController.navigationItem.titleMenuProvider = navigation.viewControllers.first?.navigationItem.titleMenuProvider
            controller.readsNewWhileShown()
            // 差し替えると画面が出始めて読み始めるので、その前にバックグラウンドかどうかを伝える。
            profileTabs.setController(controller, for: item)
            // 読んでいる間に奥の画面をプッシュすることはないので、一番下の画面だけを差し替える。
            navigation.replaceRoot(with: viewController, as: .profile(acct: account.acct))
            controller.start()
        }
    }

    /// 並びに出ているプロフィールのアカウントとアバターを読む。タブのアイコンに使うので、開くのを待たず、切り替えタブで選んでいなくても読む。
    /// 読めているものは再読み込みしない。読めなかったものは、並びが変わるたびに再読み込みする。決まりはdocs/tabs.mdの「プロフィール」にある。
    private func loadProfileTabIcons(_ placement: TabPlacement) {
        for item in placement.tabs + placement.switchable where item.isProfile && !profileTabIcons.hasAvatar(for: item) {
            _ = profileTabs.navigation(for: item)
            profileTabs.loading(for: item)?.loadAccount()
        }
    }

    /// タブに置いたプロフィールの、タブに出すその人のアバターを読む。読めなければアイコンのままにする。
    private func loadProfileTabIcon(of account: Account, for item: TabItem) {
        let source = settings.userDisplays.display(of: account, in: settings).avatarStatic
        profileTabIcons.prepareAvatar(forAccountID: account.id, source: source)
        guard let url = source, let tasks = profileTabs.tasks(for: item) else { return }
        let key = AvatarView.key(url: url, animates: false, side: ProfileTabIcons.loadSide, scale: tabs.tabBarController.traitCollection.displayScale)
        tasks.run(key: "user-display-avatar", .replacing, .display) { [weak self] in
            do {
                let image = try await AppDependencies.avatarImages.image(for: key)
                guard let self, !Task.isCancelled, settings.userDisplays.display(of: accounts.latest(of: account), in: settings).avatarStatic == key.url else { return }
                profileTabIcons.setAvatar(image, forAccountID: account.id)
            } catch {
                self?.logger.error("profile tab icon load failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    /// 自分のリストを読み、タブの並びに反映する。決まりはdocs/tabs.mdの「リスト」にある。
    /// 読めなかったときは、並びを変えない。
    func loadTabSources() {
        let listChangeCount = listChangeCount
        loadTabSource("lists", fetch: { try await $0.lists() }) { session, lists in
            // 読んでいる間にアプリの中で作ったり消したりしていたら、読んだ結果にはその変更が入っていないことがあり、作ったリストを外したり、消したリストを戻したりしてしまう。
            // ローカルにはすでに変更を反映しているため、この結果は使わず、次に起動したときかアプリに戻ったときに再読み込みする。
            guard session.listChangeCount == listChangeCount else {
                session.logger.info("lists load discarded after local change")
                return
            }
            session.apply(lists: lists)
        }
    }

    private func loadTabSource<Value: Sendable>(
        _ name: String,
        fetch: @escaping @Sendable (MastodonClient) async throws -> Value,
        apply: @escaping @MainActor (SessionController, Value) -> Void
    ) {
        guard loadingTabSources.insert(name).inserted else { return }
        let client = client
        tasks.run(.display) { [weak self] in
            defer { self?.loadingTabSources.remove(name) }
            do {
                let value = try await fetch(client)
                guard let self else { return }
                apply(self, value)
            } catch {
                self?.logger.error("\(name, privacy: .public) load failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    /// 読んだリストを並びに反映し、もうないリストのタイムラインを止める。
    private func apply(lists: [MastodonList]) {
        loadedLists = lists
        logger.info("lists loaded count=\(lists.count, privacy: .public)")
        setTabLayout(settings.tabLayout(for: credential.handle).syncingLists(lists))
        tabs.forget(serverFeeds.removeAll(where: \.isList, except: Set(lists.map { TabItem.list(id: $0.id, title: $0.title) })))
    }

    /// 最初の並びに戻したときに、直近に読んだリストを無効のまま足し直す。並びにあるものは外しも書き換えもしない。
    /// ハッシュタグ、ユーザーのハッシュタグ、プロフィールは、設定の画面が最初の並びを書くときに残す（`keepingUserAddedItems`）。
    private func addMissingServerItemsToTabLayout() {
        let items = (loadedLists ?? []).map { TabItem.list(id: $0.id, title: $0.title) }
        setTabLayout(settings.tabLayout(for: credential.handle).addingMissing(items))
    }

    private static func userAddedItems(in layout: MenuLayout<TabItem>) -> [TabItem] {
        layout.elements.compactMap { element in
            if case .item(let item, _) = element, item.isUserAdded { item } else { nil }
        }
    }

    /// 並びが変わったときだけ保存する。保存すると並びの変化の通知が来るため、同じ並びを書き続けないようにする。
    /// - Returns: 保存したか。
    @discardableResult
    private func setTabLayout(_ layout: MenuLayout<TabItem>) -> Bool {
        guard layout.tokens != settings.tabLayout(for: credential.handle).tokens else { return false }
        settings.setTabLayout(layout, for: credential.handle)
        return true
    }

    /// タイムラインから投稿への操作とプロフィールを開けるようにする。プロフィール画面のタイムラインにも使う。
    private func configure(_ viewController: TimelineViewController) {
        timelines.add(viewController)
        viewController.notices = notices
        if authorization.state == .invalid {
            showReauthenticationPrompt(on: viewController)
            // トークンが無効と分かったあとに作ったタイムラインは、セッションが止めていて読み込まないので、空のまま残さず、ログインし直しを促す。
            viewController.setContentState(.failed(Self.reauthenticationListMessage))
        }
        viewController.setCoveredByInAppBrowser(browserCoversTimelines)
        viewController.holdsSettingsChanges = shownSettingsCount > 0
        viewController.onFocusInlineCompose = { [weak self] in self?.composer.beginEditing() }
        viewController.setShowsFocusInlineCompose(showsFocusInlineCompose)
        viewController.myAccountID = credential.accountID
        viewController.spoilerExpansion.expandsByDefault = session.preferences?.expandsSpoilers ?? false
        viewController.capabilities = session.capabilities
        viewController.localReactionEmojis = localReactionEmojis
        viewController.onToggleEmojiReaction = { [weak self] status, emoji in
            self?.toggle(.emojiReaction(emoji), on: status)
        }
        viewController.onAddEmojiReaction = { [weak self, weak viewController] status in
            guard let viewController else { return }
            self?.chooseEmojiReaction(for: status, from: viewController)
        }
        viewController.onOpenEmojiReactionedBy = { [weak self, weak viewController] status, emoji in
            guard let viewController else { return }
            self?.openAccountList(.emojiReactionedBy(status.displayed.id, name: emoji.name), from: viewController)
        }
        viewController.mediaCovers = mediaCovers
        viewController.quoteSourceChanges = session.statuses.quoteSources
        viewController.xPosts = xPosts
        viewController.translations = translations
        viewController.mediaPrefetcher = mediaPrefetcher
        viewController.onChangeMediaCovers = { [weak self, weak viewController] covers, status in
            self?.shareMediaCovers(covers, changed: status, from: viewController)
        }
        viewController.longBodyExpansion = longBodyExpansion
        viewController.onChangeLongBodyExpansion = { [weak self, weak viewController] expansion, key in
            self?.shareLongBodyExpansion(expansion, changed: key, from: viewController)
        }
        viewController.onStatusAction = { [weak self, weak viewController] action, status in self?.perform(action, on: status, from: viewController) }
        viewController.otherAccounts = otherAccounts
        viewController.onOtherAccountAction = { [weak self] command in self?.perform(command) }
        viewController.onPostSelectionChange = { [weak self] isSelecting in self?.composer.yieldsToToolbar = isSelecting }
        viewController.onBatchReblog = { [weak self] statuses in
            guard let self else { return }
            batchActions.reblog(statuses, myAccountID: credential.accountID, visibility: settings.reblogVisibility)
        }
        viewController.onBatchShare = { [weak self] statuses in self?.batchActions.share(statuses) }
        viewController.onFollowRequestDecision = { [weak self] decision, request in self?.answerFollowRequest(decision, to: request) }
        viewController.onVote = { [weak self, weak viewController] choices, status in
            guard let viewController else { return }
            self?.vote(choices, on: status, from: viewController)
        }
        viewController.onRefreshPoll = { [weak self, weak viewController] status in
            guard let viewController else { return }
            self?.refreshPoll(of: status, from: viewController)
        }
        viewController.onDismissNotification = { [weak self] notification in self?.dismissNotification(notification) }
        viewController.onOpenGroupAccounts = { [weak self, weak viewController] notification in
            guard let viewController else { return }
            self?.openAccountList(of: notification, from: viewController)
        }
        viewController.mediaTransfers = mediaTransfers
        viewController.onOpenProfile = { [weak self, weak viewController] account in
            guard let viewController else { return }
            self?.openProfile(account, from: viewController)
        }
        viewController.onOpenProfileID = { [weak self, weak viewController] accountID in
            guard let viewController else { return }
            self?.openProfile(accountID: accountID, from: viewController)
        }
        viewController.onOpenLink = { [weak self, weak viewController] destination, status in
            guard let viewController else { return }
            self?.open(destination, in: status, from: viewController)
        }
        viewController.onOpenURL = { [weak self] url, browser in self?.open(url, in: browser) }
        viewController.onOpenProfileURL = { [weak self, weak viewController] url in
            guard let viewController else { return }
            self?.openProfile(resolvingLink: url, from: viewController)
        }
        viewController.onOpenAccountHashtag = { [weak self, weak viewController] name, account in
            guard let viewController else { return }
            self?.openAccountHashtag(name, of: account, from: viewController)
        }
        viewController.onOpenHashtag = { [weak self, weak viewController] name in
            guard let viewController else { return }
            self?.openFeed(.hashtag(name: name), as: .hashtag(name: name), from: viewController)
        }
        viewController.onOpenThread = { [weak self, weak viewController] status, rowFrame in
            guard let viewController else { return }
            self?.openThread(of: status, rowFrame: rowFrame, from: viewController)
        }
        viewController.onOpenStatusID = { [weak self, weak viewController] statusID, rowFrame in
            guard let viewController else { return }
            self?.openThread(statusID: statusID, rowFrame: rowFrame, from: viewController)
        }
        viewController.userMenuActions = userMenuActions
        viewController.hashtagMenuActions = hashtagMenuActions
        viewController.onVisibleUnsettledStatusesChange = { [weak self, weak viewController] statuses in
            guard let self, let viewController else { return }
            #if DEBUG
            // ダミー投稿はサーバーにないため、取り直さない。カードはダミーを流した側が届ける。
            let statuses = statuses.filter { status in !self.feeds.contains { $0.isDebugLocalOnly(status.id) } }
            #endif
            self.statusRefresher.setVisible(statuses, from: viewController)
        }
    }

    /// タイムラインや編集履歴で開いたり隠したりした結果を、ほかのタイムラインと編集履歴にもそろえる。
    private func shareMediaCovers(_ covers: MediaCovers, changed status: Status, from source: AnyObject?) {
        mediaCovers = covers
        for timeline in timelines.allObjects where timeline !== source {
            timeline.applyMediaCovers(covers, changed: status)
        }
        for history in editHistories.allObjects where history !== source {
            history.applyMediaCovers(covers, changed: status)
        }
    }

    /// タイムラインで「続きを読む」で広げた本文を、ほかのタイムラインにもそろえる。
    private func shareLongBodyExpansion(_ expansion: LongBodyExpansion, changed key: LongBodyExpansion.Key, from source: AnyObject?) {
        longBodyExpansion = expansion
        for timeline in timelines.allObjects where timeline !== source {
            timeline.applyLongBodyExpansion(expansion, changed: key)
        }
    }

    /// 引用元の変化が変わったら、開いているタイムラインに配る。
    private func applyQuoteSourceChanges(_ changes: QuoteSourceChanges, affecting change: QuoteSourceChange) {
        for timeline in timelines.allObjects {
            timeline.applyQuoteSourceChanges(changes, affecting: change)
        }
    }

    /// 本文のリンクを開く。URLは設定に応じて既定のブラウザかアプリ内のSafariで、メンションはその人のプロフィールを、ハッシュタグはそのタイムラインを、開いたタイムラインにプッシュする。
    private func open(_ destination: RichText.LinkDestination, in status: Status, from source: UIViewController) {
        switch destination {
        case .url(let url):
            open(url, in: settings.linkBrowser.browser(for: url))
        case .mention(let acct, let url):
            // ローカルのacctはドメインを含まず、検索では完全一致にならないため、投稿のメンションのリストにあるIDで引く。
            guard let mention = status.mentions.first(where: { $0.url == url || $0.acct == acct }) else {
                logger.error("mention not in status acct=\(acct, privacy: .private(mask: .hash))")
                handle(ProfileNotFound(acct: acct), title: SessionTexts.Failure.openProfile)
                return
            }
            openProfile(accountID: mention.id, from: source)
        case .handle(let acct):
            openProfile(resolvingHandle: acct, from: source)
        case .hashtag(let name, _):
            openFeed(.hashtag(name: name), as: .hashtag(name: name), from: source)
        }
    }

    /// プロフィールの自己紹介や補足情報のリンクを開く。ハッシュタグは、投稿の本文と同じくそのタイムラインを開く。
    /// 自己紹介には投稿のようなメンションのリストがなく、IDが分からないため、メンションはプロフィールのURLから探す。
    private func open(_ destination: RichText.LinkDestination, inProfileFrom source: UIViewController) {
        switch destination {
        case .url(let url):
            open(url, in: settings.linkBrowser.browser(for: url))
        case .mention(let acct, let url):
            openProfile(resolving: url, acct: acct, from: source)
        case .handle(let acct):
            openProfile(resolvingHandle: acct, from: source)
        case .hashtag(let name, _):
            openFeed(.hashtag(name: name), as: .hashtag(name: name), from: source)
        }
    }

    // MARK: - ハッシュタグ

    /// ハッシュタグのメニューの「ユーザーの投稿」で、`account`の投稿のうち、ハッシュタグ`name`の付いたものを開いたタイムラインにプッシュする。
    private func openAccountHashtag(_ name: String, of account: Account, from source: UIViewController) {
        let item = TabItem.accountHashtag(accountID: account.id, acct: account.acct, name: name)
        openFeed(.accountHashtag(accountID: account.id, name: name), as: .accountHashtag(acct: account.acct, name: name), texts: .accountHashtag(name: name, acct: account.acct), barItems: [tabToggleItem(for: item)], from: source)
    }

    /// ハッシュタグのタイムラインの右上に置くボタン。プロフィール画面と同じく、そのハッシュタグのメニューと、タブに足し外しするボタンを並べる。
    /// 決まりはdocs/tabs.mdの「ハッシュタグ」にある。
    private func hashtagBarItems(name: String, on viewController: TimelineViewController) -> [UIBarButtonItem] {
        [viewController.makeHashtagMenuItem(name: name, url: client.tagPageURL(name)), tabToggleItem(for: .hashtag(name: name))]
    }

    /// ユーザーのハッシュタグのタイムラインとプロフィール画面の右上に置く、タブの並びに足すか外すボタン。並びは開いている間にも変わるので、メニューを開くたびに並びを見て中身を決める。
    /// 決まりはdocs/tabs.mdの「ユーザーのハッシュタグ」と「プロフィール」にある。
    private func tabToggleItem(for item: TabItem, avatarURL: URL? = nil) -> UIBarButtonItem {
        let handle = credential.handle
        weak var barItem: UIBarButtonItem?
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self, settings] completion in
            let layout = settings.tabLayout(for: handle)
            if let current = layout.item(matching: item) {
                completion([UIAction(title: TabMenuTexts.rename, image: UIImage(systemName: "pencil")) { [weak self] _ in
                    self?.presentTabRename(current)
                }, UIAction(title: TabMenuTexts.remove, image: UIImage(systemName: "rectangle.stack.badge.minus"), attributes: .destructive) { [weak self] _ in
                    self?.setTabLayout(settings.tabLayout(for: handle).removing(item))
                    self?.showTabLayoutNotice(TabMenuTexts.removed)
                }])
            } else {
                completion([UIAction(title: TabMenuTexts.add, subtitle: TabMenuTexts.addSubtitle, image: UIImage(systemName: "rectangle.stack.badge.plus")) { [weak self] _ in
                    guard let self else { return }
                    // 並びを書いたら、タブバーへの反映を待ってから飛ばす。メニューを開いたあとにほかのウインドウで同じ項目を足していて、並びが変わらなければ飛ばさない。
                    // 残すと、あとの関係のない並びの変化で飛んでしまうため。
                    pendingTabAddFlight = { [weak self] in self?.flyAddedTab(item, avatarURL: avatarURL, from: barItem) }
                    if !setTabLayout(settings.tabLayout(for: handle).adding(item)) {
                        pendingTabAddFlight = nil
                    }
                    showTabLayoutNotice(TabMenuTexts.added)
                }])
            }
        }])
        // 右上に入り切らず「さらに表示」にまとめられたときも、何のボタンか分かるよう名前を付ける。
        let button = UIBarButtonItem(title: TabMenuTexts.button, image: UIImage(systemName: "rectangle.stack"), menu: menu)
        barItem = button
        return button
    }

    /// プロフィールを足したとき、飛ばすその人のアバターを読み込むのを待つ長さ。過ぎたらアイコンで飛ばす。
    private static let tabAddFlightIconWait: Duration = .milliseconds(200)

    /// 足した項目のアイコンを、「タブ」ボタンから切り替えタブへ飛ばす。決まりはdocs/tabs.mdの「ユーザーのハッシュタグ」にある。
    /// 切り替えタブのボタンを見分けられないときと、「視差効果を減らす」がオンのときは飛ばさない。
    /// プロフィールは、その人のアバターを決まった長さだけ待って読み、読めなければアイコンで飛ばす。タップしてから飛び出すまでが遅れて、別の画面で飛ばないようにするため。
    private func flyAddedTab(_ item: TabItem, avatarURL: URL?, from barItem: UIBarButtonItem?) {
        guard !UIAccessibility.isReduceMotionEnabled, let barItem, let window = tabs.tabBarController.view.window,
              let destination = tabs.switchTabButton, destination.window === window,
              let source = barItem.frame(in: window), !source.isNull, !source.isEmpty else { return }
        let symbol = TabAddFlight.symbolImage(item.symbolName(favouriteIcon: settings.global.favouriteIcon), tint: window.tintColor, traits: window.traitCollection)
        let appearance = settings.global.avatar
        guard let avatarURL else {
            TabAddFlight.fly(symbol, from: source, to: destination, in: window)
            return
        }
        let key = AvatarView.key(url: avatarURL, animates: false, side: ProfileTabIcons.loadSide, scale: window.traitCollection.displayScale)
        tasks.run(.display) {
            await AppDependencies.avatarImages.load([key], within: Self.tabAddFlightIconWait)
            // 待つ間に、ログアウトで止めたり、プロフィールを閉じて「タブ」ボタンが画面から消えたりしたら飛ばさない。
            guard !Task.isCancelled, barItem.frame(in: window) == source else { return }
            let avatar = AppDependencies.avatarImages.cachedImage(for: key).flatMap { AvatarIcon.image($0, side: TabAddFlightMotion.iconSide, appearance: appearance) }
            TabAddFlight.fly(avatar ?? symbol, from: source, to: destination, in: window)
        }
    }

    /// ユーザーのハッシュタグとプロフィールのタブの名前を変える。空にすると、既定の名前（`#名前`や`@name`）に戻す。
    private func presentTabRename(_ item: TabItem) {
        guard item.isUserAdded else { return }
        let handle = credential.handle
        let defaultTitle = item.renamed("").title
        let alert = UIAlertController(title: TabMenuTexts.Rename.title, message: TabMenuTexts.Rename.message(defaultTitle: defaultTitle), preferredStyle: .alert)
        alert.addTextField { field in
            field.text = item.title == defaultTitle ? "" : item.title
            field.placeholder = defaultTitle
            field.clearButtonMode = .whileEditing
            field.smartInsertDeleteType = .offOnMac
        }
        alert.addAction(UIAlertAction(title: TabMenuTexts.Rename.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: TabMenuTexts.Rename.save, style: .default) { [weak self, weak alert, settings] _ in
            guard let text = alert?.textFields?.first?.text else { return }
            let renamed = item.renamed(text.trimmingCharacters(in: .whitespacesAndNewlines))
            self?.setTabLayout(settings.tabLayout(for: handle).replacing(renamed))
        })
        presentOnTop(alert, as: .transient, animated: true)
    }

    private func showTabLayoutNotice(_ title: String) {
        notices.showTransient(Notice(id: "tabs.layoutChanged", kind: .success, title: title), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
    }

    /// タイムラインを開いた画面にプッシュし、すぐ読み始めてストリームを購読する。ナビゲーションから外されたら止める。
    @discardableResult
    private func openFeed(_ feed: TimelineFeed, as destination: AppDestination, texts: TimelineViewController.Texts? = nil, barItems: [UIBarButtonItem] = [], from source: UIViewController) -> UIViewController? {
        guard let navigation = source.navigationController else { return nil }
        let controller = FeedTimelineController(feed: feed, texts: texts, session: session)
        let viewController = controller.viewController
        configure(viewController)
        viewController.screenBarItems = barItems
        if case .hashtag(let name) = feed {
            viewController.screenBarItems += hashtagBarItems(name: name, on: viewController)
        }
        // 画面がプッシュされている間だけ生かす。コントローラーは画面を強参照するため循環参照になるが、外されたときと、ログアウトなどで止めるときに、`stop()`が循環参照を解く。
        viewController.lifetimeOwner = controller
        viewController.onRemovedFromParent = { [weak controller] in controller?.stop() }
        controller.showStreamingState(streamingHub.state)
        pushedFeeds.add(controller)
        navigation.push(viewController, as: destination)
        controller.start(purpose: .action)
        return viewController
    }

    /// `url`を`browser`で開く。アプリ内のSafariはhttpとhttps以外のURLで例外を出して落ちるため、呼ぶ側が`LinkBrowser.browser(for:)`などで確かめてから渡す。
    /// 絵文字のパレットのカスタム絵文字のメニューに渡すコンポーネント。
    private var paletteMenuContext: EmojiPaletteMenuContext {
        EmojiPaletteMenuContext(notices: notices, transfers: mediaTransfers) { [weak self] url, browser in self?.open(url, in: browser) }
    }

    private func open(_ url: URL, in browser: LinkBrowser) {
        switch browser {
        case .external: UIApplication.shared.open(url)
        case .inApp: self.browser.open(url, from: rootViewController)
        case .inAppFullScreen: self.browser.openFullScreen(url, from: rootViewController)
        }
    }

    private func openProfile(accountID: String, from source: UIViewController) {
        let client = client
        openProfile(from: source) { try await client.account(accountID) }
    }

    /// プロフィールのURLでアカウントを探して開く。自分のサーバーが知らないアカウントも、相手のサーバーに問い合わせて探す。
    private func openProfile(resolving url: URL, acct: String, from source: UIViewController) {
        let client = client
        let accounts = accounts
        let logger = logger
        openProfile(from: source) {
            guard let account = try await accounts.resolve(.profileURL(url), search: { try await client.resolveAccount(at: url) }) else {
                logger.error("profile not found host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash))")
                throw ProfileNotFound(acct: acct)
            }
            return account
        }
    }

    /// プロフィールの文章に文字のまま書かれたハンドルでアカウントを探して開く。
    private func openProfile(resolvingHandle acct: String, from source: UIViewController) {
        openProfile(from: source, finding: accountFinder(handle: acct))
    }

    /// 文字のまま書かれたハンドルの人を探す処理。書かれたハンドルと一致する人だけを受け取る。見つからなければ`ProfileNotFound`を投げる。
    private func accountFinder(handle acct: String) -> @Sendable () async throws -> Account {
        let client = client
        let accounts = accounts
        let localServer = credential.server
        let logger = logger
        return {
            let found = try await accounts.resolve(handle: acct, localServer: localServer) { try await client.resolveAccount(acct) }
            guard let found else {
                logger.info("profile not found for plain handle acct=\(acct, privacy: .private(mask: .hash))")
                throw ProfileNotFound(acct: acct)
            }
            return found
        }
    }

    /// リンクのメニューの「プロフィールとして開く」。リンク先をプロフィールとして探し、見つかれば開く。探すにはサーバーが相手のページを取りに行くため、時間がかかりやすい。
    private func openProfile(resolvingLink url: URL, from source: UIViewController) {
        let client = client
        let accounts = accounts
        let logger = logger
        openProfile(from: source) {
            guard let account = try await accounts.resolve(.profileURL(url), search: { try await client.resolveAccount(at: url) }) else {
                logger.info("profile not found for link host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash))")
                throw LinkProfileNotFound()
            }
            return account
        }
    }

    /// プロフィールを開く操作は、どの経路もここに通す。`find`で探したアカウントのプロフィールを、`source`の画面にプッシュする。
    /// 探している途中に別のプロフィールを開こうとしたら、前のものは止めて結果を使わない。待っている間も、ほかの操作は止めない。
    /// 待つ間にタブを移ったり、戻ったり、別の画面を開いたりしたら、見つかってもプッシュせず、失敗も表示しない。
    private func openProfile(from source: UIViewController, failureTitle: String = SessionTexts.Failure.openProfile, finding find: @escaping @Sendable () async throws -> Account) {
        let anchor = PushAnchor(source)
        profileOpening.start(.action, debugDelayed(find)) { [logger] in
            guard anchor.isStillShowing else {
                logger.info("profile open dropped: screen changed while finding")
                return false
            }
            return true
        } completion: { [weak self, weak source] result in
            guard let self, let source else { return }
            switch result {
            case .success(let account):
                pushProfile(account, from: source)
            case .failure(let error):
                handle(error, title: failureTitle)
            }
        }
    }

    /// デバッグ版で`scia-debug://lookup/slow`にしている。
    private var delaysLookupForDebug: Bool {
        #if DEBUG
        DebugFaults.slowLookupDelay != nil
        #else
        false
        #endif
    }

    /// デバッグ版で`scia-debug://lookup/slow`にしていれば、相手を探す前に待つ。待つ間に止められたら、探さない。
    private func debugDelayed<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) -> @Sendable () async throws -> Value {
        #if DEBUG
        let clock = clock
        return {
            if let delay = DebugFaults.slowLookupDelay {
                try await clock.sleep(for: delay)
            }
            return try await work()
        }
        #else
        return work
        #endif
    }

    private static let profileLookupActivityID = "profile.lookup"

    /// プロフィールを探すのが長引いている間、「取得中」のチップと「操作の状況」の行を出す。
    /// 読むのを待つ操作のどれかが長引いている間、「取得中」を出す。
    private func showSlowFetchProgress() {
        let isSlow = slowFetch.isSlow || statusOpening.isSlow || writingAccountLookup.isSlow || accountSwitchLookup.isSlow
        showSlowProgress(isSlow, in: .slowFetch, notice: .slowFetch, activityID: "slow.fetch")
    }

    /// 待つのが長引いている間、チップと「操作の状況」の行で知らせる。送り始めた操作は止められないので、行から止める操作は付けない。
    private func showSlowProgress(_ isSlow: Bool, in slot: PersistentNotices.Slot, notice: Notice, activityID: String) {
        if isSlow {
            operationStatus.update(OperationStatus.Activity(id: activityID, title: notice.title))
            notices.setPersistent({ _ in notice }, in: slot)
        } else {
            operationStatus.end(activityID)
            notices.setPersistent(nil, in: slot)
        }
    }

    private func showProfileLookupProgress(_ isSlow: Bool) {
        guard isSlow else {
            operationStatus.end(Self.profileLookupActivityID)
            notices.setPersistent(nil, in: .profileLookup)
            return
        }
        // 「操作の状況」の行から止めたら、見つかってもプロフィールを開かない。
        operationStatus.update(OperationStatus.Activity(id: Self.profileLookupActivityID, title: Notice.profileLookup.title)) { [weak self] in
            self?.profileOpening.cancel()
        }
        notices.setPersistent({ _ in .profileLookup }, in: .profileLookup)
    }

    // MARK: - プロフィール

    /// アバターや通知の送った人のように、探さずに開けるプロフィールを開く。後から選択したものを勝たせるため、探している途中のプロフィールは止める。
    private func openProfile(_ account: Account, from source: UIViewController) {
        profileOpening.cancel()
        pushProfile(account, from: source)
    }

    private func pushProfile(_ account: Account, from source: UIViewController) {
        let (controller, viewController) = makeProfile(account, tasks: tasks.child())
        viewController.screenBarItems.append(tabToggleItem(for: .profile(accountID: account.id, acct: account.acct), avatarURL: settings.userDisplays.display(of: account, in: settings).avatarStatic))
        UserAction.openProfile.record()
        source.navigationController?.push(viewController, as: .profile(acct: account.acct))
        controller.start()
    }

    /// プロフィール画面を作り、投稿への操作とリンクを開けるようにする。プッシュするものとタブに置くもので使う。
    private func makeProfile(_ account: Account, tasks: TaskScope) -> (ProfileController, TimelineViewController) {
        let (controller, viewController) = ProfileController.make(account: accounts.latest(of: account), client: client, relationshipCache: profiles.relationships, settings: settings, tasks: tasks) { [weak self] error, title in
            self?.handle(error, title: title)
        }
        configure(viewController)
        controller.onEditProfile = { [weak self] in self?.presentProfileEditor() }
        controller.onEditUserDisplay = { [weak self] in self?.presentUserDisplayEditor(for: $0) }
        controller.onEndorsementRemoved = { [weak self] in
            guard let self else { return }
            profiles.reloadFeatured(of: credential.accountID)
        }
        controller.onOpenAccountList = { [weak self, weak viewController] kind in
            guard let viewController else { return }
            self?.openAccountList(kind, ownerAcct: account.acct, from: viewController)
        }
        controller.onOpenLink = { [weak self, weak viewController] destination in
            guard let viewController else { return }
            self?.open(destination, inProfileFrom: viewController)
        }
        profiles.add(controller)
        session.statuses.register(controller)
        return (controller, viewController)
    }

    // MARK: - 人のリスト

    /// まとめた通知を送った人のリストを開く。お気に入りとブーストは対象投稿のユーザー全員、フォローは自分のフォロワー全員のリストにする。
    /// グループに入った人だけのリストではない。Mastodonのwebと同じ。
    private func openAccountList(of notification: MastodonNotification, from source: UIViewController) {
        let kind: AccountListKind? = switch notification.type {
        case .favourite: notification.status.map { .favouritedBy($0.id) }
        case .reblog: notification.status.map { .rebloggedBy($0.id) }
        case .follow: .followers(accountID: credential.accountID)
        default: nil
        }
        guard let kind else { return }
        openAccountList(kind, ownerAcct: notification.type == .follow ? credential.username : nil, from: source)
    }

    /// - Parameter ownerAcct: フォローとフォロワーのリストなら、誰のリストかを示すハンドル。見出しの下に出す。
    private func openAccountList(_ kind: AccountListKind, ownerAcct: String? = nil, from source: UIViewController) {
        // リアクションした人を読む形は、読むときに決める。URLから直接開いたときは、サーバーの機能がまだ読めていないため。
        let (controller, viewController) = AccountListController.make(kind: kind, client: client, settings: settings, tasks: tasks.child()) { [session] in
            try await session.loadedCapabilities().emojiReactions ?? .fedibird
        }
        viewController.navigationItem.subtitle = ownerAcct.map { "@\($0)" }
        UserAction.openAccountList.record()
        configure(viewController)
        source.navigationController?.push(viewController, as: AppDestination(accountList: kind))
        controller.start(purpose: .action)
    }

    // MARK: - ミュートとブロック

    /// ミュートかブロックの人のリスト。行のスワイプでの解除は、ユーザーのメニューと同じく送り、送れたら`ModerationScreens`が行を消す。決まりはdocs/moderation-lists.mdにある。
    /// 人を選択したときは、出している画面（アカウントの画面か、URLで開いたシート）を閉じてから、タブの画面にプロフィールを開く。
    private func makeModerationList(_ kind: AccountListKind) -> TimelineViewController {
        let (controller, viewController) = AccountListController.make(kind: kind, client: client, settings: settings, tasks: tasks.child())
        UserAction.openAccountList.record()
        configure(viewController)
        controller.onChangeRelation = { [weak self] change, account in
            guard let self else { return }
            let relationship = session.relationships[account.id] ?? Relationship(id: account.id)
            confirmChanging(change, of: UserRelation(accountID: account.id, acct: account.acct, relationship: relationship))
        }
        moderation.register(controller)
        viewController.onOpenProfile = { [weak self] account in
            self?.closeScreensForDestination { [weak self] in
                guard let self, let source = tabs.selectedNavigation?.topViewController else { return }
                openProfile(account, from: source)
            }
        }
        controller.start(purpose: .action)
        return viewController
    }

    /// `scia://accounts/<muted|blocked>`で開く、単独のシート。アカウントの画面からは、その中で進むので使わない。
    private func presentModerationList(_ kind: AccountListKind) {
        let viewController = makeModerationList(kind)
        let navigation = UINavigationController(rootViewController: viewController)
        // 閉じるボタンは、お知らせのシートと同じ形にする。右上はデバッグメニューのボタンが使うので、左に置く。
        viewController.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak navigation] _ in
            navigation?.dismiss(animated: true)
        })
        rootViewController.presentOnFrontmost(navigation, as: .screen(AppDestination(accountList: kind)), animated: true)
    }

    private func presentBlockDomain() {
        moderation.presentBlockDomain(on: rootViewController)
    }

    // MARK: - 保留中の通知

    /// 通知のタブの右上に保留中の通知を開くボタンを置き、人数を添える。決まりはdocs/notification-filter.mdの「入口」にある。
    private func installNotificationRequests() {
        let item = UIBarButtonItem(title: SessionTexts.pendingRequests(countText: nil), image: UIImage(systemName: "tray"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            openNotificationRequests(from: notifications.viewController)
        })
        notifications.onReload = { [weak notificationPolicy] in notificationPolicy?.reload(purpose: .display) }
        // ハッシュタグのメニューの「ミュート」が見る、キャッシュしているフィルターを再読み込みする。
        filters.onChange = { [serverFilters] in serverFilters.reload(purpose: .action) }
        notificationPolicy.onFailure = { [weak self] reason in
            guard let self else { return }
            let title = SessionTexts.Failure.notificationPolicy
            operationStatus.recordFailure(title: title, reason: reason)
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
        observePendingRequests(item)
    }

    /// 人数が変わるたびに、ボタンの数字と読み上げを直す。サーバーは100で止めるので、100なら「100+」にする。
    /// サーバーに通知のフィルタリングがないと分かったら、ボタンを外す。
    private func observePendingRequests(_ item: UIBarButtonItem) {
        withObservationTracking {
            let items = notificationPolicy.isSupported ? [item] : []
            if notifications.viewController.screenBarItems != items {
                notifications.viewController.screenBarItems = items
            }
            let count = notificationPolicy.pendingRequestsCount
            let text = count >= NotificationPolicyModel.pendingRequestsCap ? "\(count)+" : "\(count)"
            item.badge = count == 0 ? nil : .string(text)
            item.accessibilityLabel = SessionTexts.pendingRequests(countText: count == 0 ? nil : text)
        } onChange: { [weak self, weak item] in
            Task(.withoutRequests) { @MainActor [weak self, weak item] in
                guard let self, let item, !tasks.isClosed else { return }
                observePendingRequests(item)
            }
        }
    }

    /// 通知のタブを選んで、保留中の通知のリストを開く。通知のタブを並べていなければ何もしない。
    @discardableResult
    private func openNotificationRequestsInTab() -> (NotificationRequestsController, TimelineViewController)? {
        guard tabs.placement.location(of: .notifications) != .disabled else { return nil }
        tabs.show(.notifications)
        return openNotificationRequests(from: notifications.viewController)
    }

    /// 保留中の通知のリストを開く。
    @discardableResult
    private func openNotificationRequests(from source: UIViewController) -> (NotificationRequestsController, TimelineViewController) {
        let (controller, viewController) = NotificationRequestsController.make(client: client, settings: settings, tasks: tasks.child(), openPolicy: { [weak self] in
            self?.showNotificationPolicy()
        })
        controller.model.onAnswered = { [weak self] decision in
            guard let self else { return }
            notificationPolicy.requestsDidChange()
            if decision == .accept {
                notifications.didAcceptRequest()
            }
        }
        controller.model.onFailure = { [weak self] decision, reason in
            guard let self else { return }
            let title = decision.failureTitle
            operationStatus.recordFailure(title: title, reason: reason)
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
        viewController.onOpenNotificationRequest = { [weak self, weak controller, weak viewController] request in
            guard let self, let controller, let viewController else { return }
            openAccountNotifications(of: request, in: controller.model, from: viewController)
        }
        configure(viewController)
        source.navigationController?.push(viewController, as: .notificationRequests)
        controller.model.start(purpose: .action)
        return (controller, viewController)
    }

    /// 保留中の通知の1人分の、その人からの通知を開く。受け入れるか無視が済んだら、保留中の通知の画面に戻る。
    private func openAccountNotifications(of request: NotificationRequest, in requests: NotificationRequestsModel, from source: UIViewController) {
        let (controller, viewController) = AccountNotificationsController.make(request: request, client: client, settings: settings, tasks: tasks.child(), answer: { [weak requests] decision in
            guard let requests else { return false }
            await requests.answer(request, decision)?.value
            return requests.isAnswered(request.id)
        })
        notifications.track(controller)
        session.statuses.register(controller.model)
        configure(viewController)
        source.navigationController?.push(viewController, as: .notificationRequest(id: request.id))
        controller.model.start(purpose: .action)
    }

    /// サーバーのお知らせを、単独のシートで開く。アカウントのメニューとURLから開くときに使う。リンクを選択したら、シートを閉じてから、選んでいるタブの画面に開く。「操作の状況」と同じ。
    func showAnnouncements(from presenter: UIViewController? = nil) {
        // お知らせの画面は1つのモデルを受け持つので、開いているときに重ねて開かない。重ねると、閉じて戻った画面に変化が届かなくなる。
        guard !isShowingAnnouncements else { return }
        weak var shown: UIViewController?
        let controller = makeAnnouncements(isEmbedded: false) { open in
            shown?.dismiss(animated: true, completion: open)
        }
        shown = controller
        let navigation = AnnouncementsNavigationController(rootViewController: controller)
        presentedAnnouncements = navigation
        (presenter ?? rootViewController).presentOnFrontmost(navigation, as: .screen(.announcements), animated: true)
    }

    /// お知らせの画面を、単独のシートかアカウントの画面の中で出している。
    private var isShowingAnnouncements: Bool {
        if let presentedAnnouncements, presentedAnnouncements.presentingViewController != nil, !presentedAnnouncements.isBeingDismissed { return true }
        return embeddedAnnouncements?.viewIfLoaded?.window != nil
    }

    /// アカウントの画面の中に置く、お知らせの画面。リンクを選択したら、アカウントの画面（設定から開いていれば設定ごと）を閉じてから、選んでいるタブの画面に開く。
    private func makeEmbeddedAnnouncements() -> UIViewController {
        let controller = makeAnnouncements(isEmbedded: true) { [weak self] open in
            self?.closeScreensForDestination(then: open)
        }
        embeddedAnnouncements = controller
        return controller
    }

    /// - Parameter close: リンクを開く前に、お知らせを出している画面を閉じる。閉じ終えたら、渡した処理を呼ぶ。
    private func makeAnnouncements(isEmbedded: Bool, close: @escaping @MainActor (@escaping () -> Void) -> Void) -> AnnouncementsViewController {
        let completion = TextInputCompletion(
            completion: CompletionModel(sources: completionSources, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)),
            recentEmojis: RecentEmojis(defaults: defaults, instance: credential.instance),
            settings: settings
        )
        completion.paletteMenu = paletteMenuContext
        let controller = AnnouncementsViewController(model: announcements, completion: completion, isEmbedded: isEmbedded, settings: settings)
        controller.notices = notices
        controller.userMenuActions = userMenuActions
        controller.hashtagMenuActions = hashtagMenuActions
        controller.onOpenLink = { [weak self] destination, announcement in
            close { self?.open(destination, inAnnouncement: announcement) }
        }
        controller.onOpenURL = { [weak self] url, browser in
            close { self?.open(url, in: browser) }
        }
        controller.onOpenProfileURL = { [weak self] url in
            close { [weak self] in
                guard let self, let source = tabs.selectedNavigation?.topViewController else { return }
                openProfile(resolvingLink: url, from: source)
            }
        }
        return controller
    }

    /// お知らせの本文のリンクを開く。メンションはお知らせのメンションのリストにあるIDで、投稿へのリンクはお知らせがリンクした投稿のIDで開く。
    private func open(_ destination: RichText.LinkDestination, inAnnouncement announcement: Announcement) {
        guard let source = tabs.selectedNavigation?.topViewController else { return }
        switch destination {
        case .url(let url):
            if let linked = announcement.statuses.first(where: { $0.url == url }) {
                openThread(statusID: linked.id, rowFrame: .zero, from: source)
            } else {
                open(url, in: settings.linkBrowser.browser(for: url))
            }
        case .mention(let acct, let url):
            if let mention = announcement.mentions.first(where: { $0.url == url || $0.acct == acct }) {
                openProfile(accountID: mention.id, from: source)
            } else {
                openProfile(resolving: url, acct: acct, from: source)
            }
        case .handle(let acct):
            openProfile(resolvingHandle: acct, from: source)
        case .hashtag(let name, _):
            openFeed(.hashtag(name: name), as: .hashtag(name: name), from: source)
        }
    }

    /// お知らせのリアクションの失敗。投稿への操作と同じく、数秒で消えるチップで知らせ、選択すると理由を出す。
    private func reportAnnouncementReactionFailure(_ error: any Error) {
        let title = SessionTexts.Failure.announcementReaction
        tasks.run(.action) { [weak self] in
            guard let self else { return }
            let reason = await failureReason(for: error)
            operationStatus.recordFailure(title: title, reason: reason)
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
    }

    /// 新しく投稿するときの既定の画面をシートで開く。決まりはdocs/account-screen.mdの「投稿のデフォルト」にある。
    func showPostingDefaults() {
        rootViewController.presentOnFrontmost(PostingDefaultsView.makeSheet(model: postingDefaults, languages: postingDefaultLanguages), as: .screen(.postingDefaults), animated: true)
    }

    /// 通知のフィルタリングの設定をシートで開く。
    func showFilters() {
        rootViewController.presentOnFrontmost(FiltersView.makeSheet(model: filters, now: now, settings: settings), as: .screen(.filters), animated: true)
    }

    /// `filter`を変えるか、nilなら新しく作るフィルターの編集をシートで開く。
    private func presentFilterEditor(_ filter: ServerFilter?) {
        rootViewController.presentOnFrontmost(FiltersView.makeEditorSheet(model: filters, now: now, settings: settings, filter: filter), as: .screen(.filterEditor(id: filter?.id)), animated: true)
    }

    func showNotificationPolicy(from presenter: UIViewController? = nil) {
        (presenter ?? rootViewController).presentOnFrontmost(NotificationPolicyView.makeSheet(model: notificationPolicy), as: .screen(.notificationPolicy), animated: true)
    }

    // MARK: - 検索

    /// 検索の画面に、候補と結果を並べるリストと、確定した語の結果を読むモデルを作らせる。
    private func prepare(_ search: SearchViewController) {
        search.makeResults = { [weak self] input, carried, list in
            self?.makeSearchModel(input, scope: .all, carried: carried, presenter: list)
        }
        search.makeList = { [weak self, weak search, settings] in
            let list = TimelineViewController(texts: .search(.all, query: ""), settings: settings) { await search?.refreshResults() }
            self?.configure(list)
            return list
        }
        search.onOpenHashtag = { [weak self] name, source in self?.openFeed(.hashtag(name: name), as: .hashtag(name: name), from: source) }
        search.onResultRowSelect = { [weak self] row, model, source in self?.selectSearchResultRow(row, of: model, from: source) }
        search.suggestions = SearchSuggestions(
            client: client,
            recents: RecentSearches(defaults: defaults, account: credential.handle),
            settings: TuningCatalog.completionSettings(in: AppDependencies.tuning),
            tasks: tasks.child()
        )
    }

    /// 検索のタブを開く。語があれば確定する。検索を無効にしていれば、選んでいるタブに検索の画面をプッシュする。
    private func showSearch(query: String?) {
        if tabs.placement.location(of: .search) != .disabled {
            tabs.show(.search)
            if let query {
                searchRoot.navigationController?.popToRootViewController(animated: false)
                searchRoot.submit(query)
            }
            return
        }
        guard let navigation = tabs.selectedNavigation else { return }
        let search = SearchViewController()
        prepare(search)
        if let query {
            search.submit(query)
        }
        navigation.push(search, as: .search(query: query))
    }

    /// 確定した語の結果のリストを作り、探し始める。「すべて見る」でプッシュする、1つの種類だけの結果に使う。決まりはdocs/search.mdにある。
    private func makeSearchResults(_ input: SearchInput, scope: SearchModel.Scope) -> TimelineViewController {
        weak var owner: SearchModel?
        let viewController = TimelineViewController(texts: .search(scope, query: input.query), settings: settings) { await owner?.refresh() }
        let model = makeSearchModel(input, scope: scope, carried: nil, presenter: viewController)
        owner = model
        model.display = viewController
        viewController.lifetimeOwner = model
        // 画面を外したら、読み込みをやめる。走っている読み込みがモデルを持ち続け、通信が終わるまで残るため。
        // 別の語を確定して結果を差し替えたときと、「すべて見る」の画面から戻ったときに外れる。
        viewController.onRemovedFromParent = { [weak model] in model?.stop() }
        viewController.onApproachingEnd = { [weak model] in model?.approachEnd() }
        viewController.onRetry = { [weak model] in model?.retry() }
        viewController.onSearchRowSelect = { [weak self, weak viewController, weak model] row in
            guard let self, let viewController else { return }
            selectSearchResultRow(row, of: model, from: viewController)
        }
        configure(viewController)
        model.start()
        return viewController
    }

    /// 検索の結果のハッシュタグ、「すべて見る」、失敗の行を選択したときの扱い。検索の画面と「すべて見る」でプッシュする画面で共有する。
    /// - Parameter model: 行を並べた結果。打っている途中の候補のハッシュタグを選択したときはnil。
    private func selectSearchResultRow(_ row: SearchRow, of model: SearchModel?, from source: UIViewController) {
        switch row {
        case .hashtag(let hashtag):
            openFeed(.hashtag(name: hashtag.name), as: .hashtag(name: hashtag.name), from: source)
        case .showAll(let category):
            guard let model else { return }
            source.navigationController?.push(makeSearchResults(model.input, scope: .only(category)), as: .searchCategory(query: model.input.query, category: category))
        case .failed(let category, _):
            model?.retry(category)
        case .heading, .action, .recentsHeading, .recent:
            // 打っている途中の候補にだけ出る行は、検索の画面が扱う。
            break
        }
    }

    /// 確定した語の結果を読むモデルを作る。結果を伝える画面と読み始めは、呼び出し側が決める。
    /// - Parameters:
    ///   - carried: 打っている途中の候補。そのユーザーとハッシュタグを、結果が届くまで引き継ぐ。
    ///   - presenter: 結果を並べるリスト。URLやハンドルが1つに決まったときに、この上に開く。
    private func makeSearchModel(_ input: SearchInput, scope: SearchModel.Scope, carried: SearchSuggestions.Content?, presenter viewController: TimelineViewController) -> SearchModel {
        let model = SearchModel(input: input, scope: scope, carriedAccounts: carried?.accounts ?? [], carriedHashtags: carried?.hashtags ?? [], client: client, tasks: tasks.child())
        // URLやハンドルが1つに決まったら、結果のタイムラインの上に開く。待つ間にタブを移ったり、ほかの画面を開いたりしていたら開かない。
        model.onFound = { [weak self, weak viewController] found in
            // 添付ファイルのビューアのように元の画面をウインドウに残したまま重ねる画面は、ナビゲーションの外にあるため、重ねている画面で見る。検索欄（`UISearchController`）は除く。
            guard let self, let viewController, viewController.view.window != nil,
                  viewController.navigationController?.topViewController === (viewController.parent ?? viewController) else { return }
            let presented = viewController.navigationController?.presentedViewController
            guard presented == nil || presented is UISearchController else { return }
            // 検索欄で打ち直している間は、前の語で決まっても開かない。欄の語と違うものが開くため。
            if let search = viewController.parent as? SearchViewController, !search.isShowingResults { return }
            switch found {
            case .status(let status):
                // 選択した行がないため、タイムラインのセーフエリアの上端に置いて開く。
                openThread(of: status, rowFrame: viewController.view.convert(viewController.view.safeAreaLayoutGuide.layoutFrame, to: nil), from: viewController)
            case .account(let account):
                openProfile(account, from: viewController)
            }
        }
        searches.add(model)
        session.statuses.register(model)
        return model
    }

    // MARK: - スレッド

    /// 選択した投稿のスレッドを開く。ブーストを選択したときは、ブーストされた投稿のスレッドにする。
    /// - Parameter rowFrame: 選択した行のウインドウ上のフレーム。スレッドでも、選択した投稿をこの位置に置いて開く。
    private func openThread(of status: Status, rowFrame: CGRect, from source: UIViewController) {
        let focus = status.displayed
        let (controller, viewController) = ThreadController.make(focus: focus, client: client, streamingHub: streamingHub, settings: settings, tasks: tasks.child())
        configure(viewController)
        threads.add(controller)
        session.statuses.register(controller.model)
        controller.start()
        viewController.placeOnAppearing(.status(focus.id), atWindowY: rowFrame.minY)
        guard let navigation = source.navigationController else { return }
        ThreadPushDelegate.push(viewController, on: navigation, as: .thread(statusID: focus.id), duration: viewController.tuning.value(of: TuningCatalog.threadOpenDuration))
    }

    /// IDしか分からない投稿を読んでから、そのスレッドを開く。待つ間にタブを移ったり、戻ったり、別の画面を開いたりしたら、読めても開かず、失敗も表示しない。
    private func openThread(statusID: Status.ID, rowFrame: CGRect, from source: UIViewController) {
        let client = client
        let anchor = PushAnchor(source)
        statusOpening.start(.action, { try await client.status(statusID) }) { anchor.isStillShowing } completion: { [weak self, weak source] result in
            guard let self, let source else { return }
            switch result {
            case .success(let status):
                openThread(of: status, rowFrame: rowFrame, from: source)
            case .failure(let error):
                handle(error, title: SessionTexts.Failure.openStatus)
            }
        }
    }

    /// 自分のプロフィールの編集をシートで開く。保存したら、開いている自分のプロフィールに反映する。
    /// - Parameters:
    ///   - debugNote: デバッグURLで渡した、読み込んだあとに置き換える自己紹介。
    ///   - debugField: デバッグURLで渡した、読み込んだあとに足す補足情報の内容。
    ///   - debugCrop: デバッグURLで渡した、読み込んだあとにダミーの画像で切り抜きを開く画像。
    func presentProfileEditor(debugNote: String? = nil, debugField: String? = nil, debugCrop: ProfileImage? = nil) {
        let editor = ProfileEditor(api: ProfileEditor.API(client: client))
        // 注目のハッシュタグか紹介しているユーザーを送れたら、途中で送れなくなっても、キャッシュしている自分のタグと開いている自分のプロフィールのセクションを再読み込みする。
        editor.onFeaturedChange = { [weak self] in self?.ownFeaturedTagsDidChange() }
        // そのあとに注目のハッシュタグや紹介を送れずにシートが閉じられなくても、保存できたプロフィールは開いている自分のプロフィールに反映する。
        editor.onProfileSaved = { [weak self] saved in
            self?.cachedMyAccount = saved.account
            self?.profiles.apply(edited: saved.account)
        }
        // 上限を読めなければ、4.6.0より前のMastodonの値のまま使う。超えた分はサーバーが拒む。
        tasks.run(.action) { [weak self] in
            guard let configuration = await self?.session.loadInstanceConfiguration() else { return }
            editor.limits = configuration.profileLimits
            editor.charactersReservedPerURL = configuration.charactersReservedPerURL
        }
        let completion = TextInputCompletion(
            completion: CompletionModel(sources: completionSources, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning), recentMentions: RecentMentions(defaults: defaults, account: credential.handle)),
            recentEmojis: RecentEmojis(defaults: defaults, instance: credential.instance),
            settings: settings
        )
        // 紹介しているユーザーの追加の行は、サーバーがフォローしていない相手を断るので、フォローしている人だけから探す。
        var endorsementSources = CompletionModel.Sources.unavailable
        endorsementSources.searchAccounts = { [client] query, limit in try await client.searchAccountsForCompletion(query, limit: limit, following: true) }
        let endorsementCompletion = TextInputCompletion(
            completion: CompletionModel(sources: endorsementSources, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)),
            recentEmojis: nil,
            settings: settings
        )
        completion.paletteMenu = paletteMenuContext
        let controller = ProfileEditViewController(editor: editor, completion: completion, endorsementCompletion: endorsementCompletion, settings: settings)
        controller.onError = { [weak self] error, title in self?.handle(error, title: title) }
        #if DEBUG
        controller.debugNote = debugNote
        controller.debugField = debugField
        controller.debugCrop = debugCrop
        #endif
        rootViewController.presentOnFrontmost(controller.wrappedInNavigation(), as: .screen(.profileEdit))
    }

    /// ログイン中のアカウント。ローカルにはCredentialしかないため、一度読んだら使い回す。読んでいる途中なら、再送せずにそれを待つ。
    /// - Parameter purpose: 読み始めるときの通信の目的。読んでいる途中の読み込みを待つときは使わない。
    func myAccount(purpose: RequestPurpose = .action) async throws -> Account {
        if let cachedMyAccount { return cachedMyAccount }
        if myAccountLoad == nil {
            let client = client
            // 始めた読み込みは、このあとの代入を終えてから走るので、走り終えたときに自分で除ける。
            myAccountLoad = tasks.run(purpose) { [weak self] in
                do {
                    let account = try await client.account(client.credential.accountID)
                    // 読む間にプロフィールを保存していれば、保存した方が新しいので、読み始めた時点の応答で戻さない。
                    if self?.cachedMyAccount == nil {
                        self?.cachedMyAccount = account
                    }
                    self?.myAccountLoadError = nil
                } catch {
                    self?.myAccountLoadError = error
                }
                self?.myAccountLoad = nil
            }
        }
        await myAccountLoad?.value
        if let cachedMyAccount { return cachedMyAccount }
        throw myAccountLoadError ?? CancellationError()
    }

    private func openMyProfile(from source: UIViewController) {
        // 読み込み済みなら、探すのを待たずにその場でプッシュする。アカウントの画面を閉じるのと同時に開くとき、閉じ始めから行き先が出ているようにする。
        if let cachedMyAccount, !delaysLookupForDebug {
            profileOpening.cancel()
            pushProfile(cachedMyAccount, from: source)
            return
        }
        let logger = logger
        openProfile(from: source, failureTitle: SessionTexts.Failure.loadProfile) { [weak self] in
            guard let self else { throw CancellationError() }
            do {
                return try await myAccount()
            } catch {
                logger.error("my profile load failed: \(SciaLog.describe(error), privacy: .public)")
                throw error
            }
        }
    }

    /// 使っているアカウントを示し、選択するとアカウントのメニューを開く。
    private static func accountButton(for credential: Credential, menu: @escaping @MainActor () -> UIMenu) -> UIBarButtonItem {
        let deferred = UIDeferredMenuElement.uncached { completion in
            completion(menu().children)
        }
        let item = UIBarButtonItem(title: SessionTexts.accountButton, image: UIImage(systemName: "person.crop.circle"), menu: UIMenu(children: [deferred]))
        item.accessibilityValue = credential.handle
        return item
    }

    // MARK: - 操作の状況

    /// 「操作の状況」の画面をシートで開く。行の投稿を選んだら、シートを閉じてから開く。
    /// ビューアのチップから開いたときは、投稿が背面のタイムラインで動いても見えないため、ビューアも閉じ終えてから開く。
    /// - Parameter presenter: シートを出す画面。nilならいちばん手前の画面。
    func showOperationStatus(from presenter: UIViewController? = nil) {
        operationStatus.reloadFailures()
        weak var sheet: UIViewController?
        let controller = OperationStatusView.makeSheet(notices: operationStatus) { [weak self, weak presenter] subject in
            sheet?.dismiss(animated: true) {
                guard let viewer = presenter as? MediaViewerController else {
                    self?.open(subject)
                    return
                }
                viewer.onCloseFinish = { [weak self] in self?.open(subject) }
                viewer.close()
            }
        }
        sheet = controller
        (presenter ?? rootViewController).presentOnFrontmost(controller, as: .screen(.operationStatus), animated: true)
    }

    /// 投稿の詳細の画面はまだないため、今見えているタイムライン（ホーム、通知、開いているプロフィール）にあればそこへ動かし、なければ投稿のページを開く。
    private func open(_ subject: OperationStatus.Subject) {
        if let timeline = TimelineViewController.shown(in: tabs.selectedNavigation?.topViewController),
           timeline.scrollToStatus(subject.statusID, displayedID: subject.displayedID, at: .centeredVertically) {
            return
        }
        if let url = subject.url {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - 投稿への操作

    /// - Parameter timeline: 操作したタイムライン。編集履歴は、このタイムラインの上に重ねて開く。
    private func perform(_ action: StatusAction, on status: Status, from timeline: TimelineViewController?) {
        switch action {
        case .reply:
            UserAction.reply.record()
            startComposing(.reply(switchesAccount: false)) { [weak self] in self?.composer.reply(to: status) }
        case .quote:
            UserAction.quote.record()
            startQuoting(status)
        case .react:
            guard let source = timeline ?? tabs.selectedNavigation?.topViewController else { return }
            chooseEmojiReaction(for: status, from: source)
        case .favourite:
            UserAction.toggleFavourite.record()
            toggle(.favourite, on: status)
        case .reblog:
            UserAction.toggleReblog.record()
            toggle(.reblog, on: status, reblogVisibility: settings.reblogVisibility)
        case .reblogWithVisibility(let visibility):
            UserAction.toggleReblog.record()
            toggle(.reblog, on: status, reblogVisibility: visibility, addsOnly: true)
        case .bookmark:
            UserAction.toggleBookmark.record()
            let done = StatusInteractions.Action.bookmark.doneTitle(wasOn: status.displayed.bookmarked)
            toggle(.bookmark, on: status) { [weak self] in
                self?.showToggledNotice(done)
            }
        case .muteConversation:
            UserAction.toggleConversationMute.record()
            let done = StatusInteractions.Action.muteConversation.doneTitle(wasOn: status.displayed.muted)
            toggle(.muteConversation, on: status) { [weak self] in
                self?.showToggledNotice(done)
            }
        case .pin:
            UserAction.togglePin.record()
            let done = StatusInteractions.Action.pin.doneTitle(wasOn: status.displayed.pinned)
            // 固定の数の上限を超えたときは、サーバーの422の文言が理由に出る。
            toggle(.pin, on: status) { [weak self] in
                guard let self else { return }
                profiles.reloadPinned(of: credential.accountID)
                showToggledNotice(done)
            }
        case .editHistory:
            UserAction.openEditHistory.record()
            // フィルターの結果はブーストの外側にだけ付くことがあるため、判定にはブーストごと渡す。
            let filterTitles = timeline?.filterWarnings.verdict(for: status).mediaTitles ?? []
            openEditHistory(of: status.displayed, filterTitles: filterTitles, from: timeline)
        case .openFavouritedBy:
            guard let timeline else { return }
            openAccountList(.favouritedBy(status.displayed.id), from: timeline)
        case .openRebloggedBy:
            guard let timeline else { return }
            openAccountList(.rebloggedBy(status.displayed.id), from: timeline)
        case .openQuotes:
            guard let timeline else { return }
            openQuotes(of: status.displayed.id, from: timeline)
        case .setQuotePolicy(let policy):
            setQuotePolicy(policy, of: status)
        case .revokeQuote:
            confirmRevokingQuote(by: status)
        case .edit:
            UserAction.editStatus.record()
            startEditing(status)
        case .delete:
            confirmDeleting(status)
        case .redraft:
            UserAction.redraftStatus.record()
            startRedrafting(status)
        case .viewAPIResponse:
            // ブーストなら、ブーストの応答に元の投稿が入っているので、ブーストのIDで読む。
            openAPIResponse(statusID: status.id, from: timeline)
        }
    }

    /// 「別のアカウントで」で選んだ操作を、そのアカウントとして行う。今のアカウントのタイムラインは変わらないので、どのアカウントで何をしたかを知らせる。
    /// 失敗の理由は、このセッションのログインし直しの案内につなげず、そのまま出す。そのアカウントのトークンが無効でも、このセッションのものではないため。
    private func perform(_ command: OtherAccountCommand) {
        switch command.action {
        case .status(let status, let action):
            perform(action, on: status, as: command.account, original: command.original)
        case .user(let action):
            perform(action, as: command.account)
        case .hashtag(let tag, let hashtagCommand):
            perform(hashtagCommand, on: tag.name, as: command.account)
        }
    }

    /// 「別のアカウントで」で選んだ人への操作を、そのアカウントとして行う。
    private func perform(_ action: OtherAccountUserAction, as account: OtherAccount) {
        switch action {
        case .relation(let change, let relation):
            confirmChanging(change, of: relation, as: account)
        case .note(let relation):
            presentNoteEditor(for: relation, as: account)
        case .report(let accountID, let acct, let statusID):
            presentReport(accountID: accountID, acct: acct, statusID: statusID, as: account)
        case .addToList(let accountID, let acct):
            presentListMembership(accountID: accountID, acct: acct, as: account)
        case .mention(let acct):
            UserAction.mention.record()
            write(as: account, starting: .mention) { [weak self] writing in self?.composer.mention(acct, as: writing) }
        }
    }

    // MARK: - ほかのアカウントで書く

    /// 投稿欄で`account`として書き始める。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
    /// 編集や再投稿の途中なら、今のアカウントで返信を始めるときと同じく、やめてよいか聞く。投稿するアカウントは、`proceed`に渡したものを投稿欄の入り口が替える。
    /// - Parameter original: 投稿のメニューから始めるときの、今のアカウントから見た投稿。始められなかったら、この投稿の失敗として「最近の失敗」に残す。
    private func write(as account: OtherAccount, starting: ComposeStart, original: Status? = nil, _ proceed: @escaping (ComposeAccount<UIImage>) -> Void) {
        startComposing(starting, as: account, original: original) { [weak self] in
            guard let self else { return }
            proceed(composeAccount(for: account))
        }
    }

    /// 投稿欄の「投稿するアカウント」に並べる、ログインしているアカウント。今のアカウントを先頭にし、ほかのアカウントはアカウントの切り替えのメニューと同じ順に並べる。
    /// ほかのアカウントでログインしていなければ空にし、項目を出さない。
    private func writingAccountChoices() -> [InlineComposeController.AccountChoice] {
        let others = otherAccounts.list()
        guard !others.isEmpty else { return [] }
        let writing = composer.model.writingAccountID
        return ([homeComposeSource] + others.map(composeSource(for:))).map { source in
            InlineComposeController.AccountChoice(
                id: source.id == credential.id ? nil : source.id, username: source.credential.username, server: source.credential.server, isCurrent: writing == source.id,
                avatarURL: source.avatarURL,
                loadAvatarURL: source.loadAvatarURL
            )
        }
    }

    /// 「投稿するアカウント」で選んだアカウントに替える。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
    /// 今の公開範囲とローカル限定を替えた先で使えるかは、替えた先のサーバーの機能で決めるので、読み終えてから替える。使えなければ、公開範囲を未選択にして替える。読めなければ替えずに知らせる。
    /// 読んでいる間は投稿させず、下書きを空にするか入れ替えるか、ほかの経路でアカウントを替えたら、替えない（`ComposeModel.pendingAccountSwitch`）。
    /// 返信か引用を書いていれば、替えた先のサーバーで返信先か引用元をURIで探して付け直し、見つからなければ替えずに知らせる。
    /// 読んでいる間や探している間にほかのアカウントを選び直したら、後から選んだものだけに替える。返信先や引用元を替えていたら、何もしない。
    /// 引用元は、替えた先のアカウントで引用できなければ替えずに知らせる。フォロワーだけが引用できる投稿などで、替えた先では断られるため。
    /// - Parameter id: 選んだアカウントの`Credential.id`。今のアカウントならnil。
    private func chooseWritingAccount(_ id: String?) {
        // 選んでいる間にログアウトしたアカウントには替えない。
        guard let source = composeSource(for: id ?? credential.id) else { return }
        let writing = id == nil ? nil : source.makeAccount()
        let model = composer.model
        let target = model.replyTo ?? model.quoteTarget
        let isReply = model.replyTo != nil
        let pending = composer.beginAccountSwitch()
        accountSwitchLookup.start(.action) { () -> OtherAccount.Lookup? in
            try await source.loadCapabilities()
            guard let target else { return nil }
            return await source.lookup(target)
        } isStillWanted: { [weak self] in
            self?.composer.model.pendingAccountSwitch == pending
        } completion: { [weak self] result in
            guard let self else { return }
            // 待っている間に返信先や引用元を替えていたら、替えない。待つのはやめて、送れるようにする。
            guard (composer.model.replyTo ?? composer.model.quoteTarget)?.displayed.uri == target?.displayed.uri else {
                composer.cancelAccountSwitch(pending)
                return
            }
            let username = source.credential.username
            let reason: ErrorPresentation
            switch result {
            case .failure(let error):
                // 使える公開範囲が分からないまま替えると、使えるものまで未選択にするので、読めなければ替えない。
                reason = ErrorPresentation(error)
            case .success(_) where id.map({ otherAccounts.account(id: $0) == nil }) == true:
                // 探している間にログアウトしたアカウントには替えない。
                composer.cancelAccountSwitch(pending)
                return
            case .success(nil):
                composer.finishAccountSwitch(pending, to: writing)
                return
            case .success(.found(let found)):
                // 引用に対応していないサーバーでも、引用できないものとして替えない。
                if isReply || source.quoteRules().availability(of: found, myAccountID: source.credential.accountID)?.canQuote == true {
                    composer.finishAccountSwitch(pending, to: writing, replyTo: isReply ? found : nil, quoteTarget: isReply ? nil : found)
                    return
                }
                reason = ErrorPresentation(message: SessionTexts.cannotQuote(username: username), code: nil)
            case .success(.notFound):
                reason = ErrorPresentation(message: SessionTexts.cannotSee(username: username, isReply: isReply), code: nil)
            case .success(.failed(let error)):
                reason = ErrorPresentation(error)
            }
            composer.cancelAccountSwitch(pending)
            let title = SessionTexts.Failure.switchWritingAccount
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
    }

    /// 投稿欄で`id`のアカウントとして書くときの読み先。ログアウトしていればnil。
    private func composeSource(for id: Credential.ID) -> ComposeSource? {
        if id == credential.id { return homeComposeSource }
        return otherAccounts.list(loadsProfiles: false).first { $0.credential.id == id }.map(composeSource(for:))
    }

    /// ウィンドウのアカウントとして書くときの読み先。セッションのクライアントと、セッションが読んだ値を使う。
    private var homeComposeSource: ComposeSource {
        ComposeSource(
            credential: credential,
            makeAccount: { [homeComposeAccount] in homeComposeAccount },
            makeCompletionSources: { [completionSources] in completionSources },
            displaySettings: settings,
            loadDisplayDomain: nil,
            defaults: { [session] in await session.composeDefaults() },
            avatarURL: cachedMyAccount?.avatarStatic,
            loadAvatarURL: { [weak self] in try? await self?.myAccount(purpose: .display).avatarStatic },
            loadCapabilities: { [session] in _ = try await session.loadedCapabilities() },
            quoteRules: { [session] in session.capabilities.quotes },
            lookup: { [weak self] status in await self?.lookUpOnHome(status) ?? .notFound },
            loadStatus: { [client] id in try await client.status(id) }
        )
    }

    /// ほかのアカウントとして書くときの読み先。そのアカウントのクライアントと、そのアカウントについて読んだ値を使う。
    private func composeSource(for account: OtherAccount) -> ComposeSource {
        let client = otherAccounts.client(for: account)
        let displaySettings = otherAccounts.displaySettings(for: account)
        return ComposeSource(
            credential: account.credential,
            makeAccount: { self.composeAccount(for: account) },
            makeCompletionSources: {
                CompletionModel.Sources(client: client).remembering(customEmojisIn: AppDependencies.customEmojis.cache(for: account.credential.instance))
                    .readingPersonalEmojiSet(with: client) { try await account.loadedCapabilities() }
            },
            displaySettings: displaySettings,
            loadDisplayDomain: { [weak self] in
                guard displaySettings.userDisplayDomain == nil else { return }
                do {
                    let domain = try await client.accountDomain()
                    try Task.checkCancellation()
                    displaySettings.setUserDisplayDomain(domain)
                } catch {
                    self?.logger.info("writing account domain unavailable error=\(SciaLog.describe(error), privacy: .public)")
                }
            },
            defaults: otherAccounts.composeDefaults(of: account),
            avatarURL: account.profile?.avatarStatic,
            loadAvatarURL: { await account.loadedProfile()?.avatarStatic },
            loadCapabilities: { _ = try await account.loadedCapabilities() },
            quoteRules: { account.capabilities.quotes },
            lookup: { status in await account.lookup(status) },
            loadStatus: { id in try await client.status(id) }
        )
    }

    /// 今のアカウントのサーバーで、`status`（ブーストなら元の投稿）をURIで探す。ほかのアカウントのサーバーの投稿を、今のアカウントの投稿に引き直すのに使う。
    /// URIが同じ投稿だけを使う。検索はURIに近いほかの投稿を返すことがあり、違う投稿に返信しないため。
    private func lookUpOnHome(_ status: Status) async -> OtherAccount.Lookup {
        guard let uri = status.displayed.uri else { return .notFound }
        do {
            let results = try await client.search(uri, category: .statuses, resolve: true, limit: 5).statuses
            return results.map(\.displayed).first { $0.uri == uri }.map { .found($0) } ?? .notFound
        } catch {
            return .failed(error)
        }
    }

    /// `account`として書くときの送り先。今のアカウントのタイムラインには入れず、送れたら、どのアカウントで送ったかを知らせる。
    /// 失敗は投稿欄に出し、このセッションのログインし直しの案内にはつなげない。
    /// 書いている間にそのアカウントからログアウトしていれば送られず、ログインし直していれば新しいトークンで送られる（`SignedInAccounts`）。
    private func composeAccount(for account: OtherAccount) -> ComposeAccount<UIImage> {
        let client = otherAccounts.client(for: account)
        let handle = account.credential.handle
        // 処理できない画像の形式は、今のアカウントのサーバーのバージョンごとに記録している。ほかのアカウントのサーバーのバージョンは読まないので記録せず、
        // 処理できなかったときにJPEGで再送するのを、送るたびに行う。
        let media = ComposeMediaService<UIImage>(client: client, settings: settings, tuning: AppDependencies.tuning) { file in
            await LocalMediaThumbnail.make(for: file, maxPixelSize: ComposeAttachmentStrip.thumbnailPixelSize)
        }
        // 新しい投稿に付け直すので、添付は残して削除する。今のアカウントで削除して再投稿するときと同じ。
        let redraft = ComposeRedraftService(client: client)
        return ComposeAccount(id: account.credential.id, myAccountID: account.credential.accountID, media: media, redraft: redraft, onRedraftDeleted: { [weak account] id in
            account?.didDelete(id)
        }, onSubmitted: { [weak self, weak account] submitted in
            switch submitted {
            case .edited(let edited):
                account?.didEdit(edited)
                self?.showToggledNotice(OtherAccountTexts.title(OtherAccountTexts.edited, handle: handle))
            case .scheduled:
                self?.showToggledNotice(OtherAccountTexts.title(OtherAccountTexts.scheduled, handle: handle))
            case .posted:
                self?.showToggledNotice(OtherAccountTexts.title(OtherAccountTexts.posted, handle: handle))
            }
        }, onScheduleRewritten: { [weak self] id in
            self?.cancelRewrittenSchedule(id, as: client)
        }, customVisibilities: { [weak account] in
            account?.capabilities.customVisibilities ?? .none
        }, supportsLocalOnly: { [weak account] in
            account?.capabilities.supportsLocalOnly ?? false
        }, loadAudienceDestinations: { kind in
            try await client.audienceDestinations(kind)
        }) { draft in
            try await client.submit(draft) { try await account.loadedCapabilities().quotes }
        }
    }

    /// 投稿するアカウントを替えたら、補完と絵文字をそのアカウントのサーバーで探すようにし、ほかのアカウントなら投稿欄に書いているアカウントを出して、上限と既定値を読む。
    private func composeAccountDidChange(_ writing: ComposeAccount<UIImage>?) {
        let source = writing.flatMap { composeSource(for: $0.id) } ?? homeComposeSource
        composer.completionDisplaySettings = source.displaySettings
        if let loadDisplayDomain = source.loadDisplayDomain {
            tasks.run(.display) { [weak self] in
                await loadDisplayDomain()
                if self?.composer.model.writingAccountID == source.id {
                    self?.composer.completionDisplaySettings = source.displaySettings
                }
            }
        }
        composer.completion.switchSources(source.makeCompletionSources(), recentMentions: RecentMentions(defaults: defaults, account: source.credential.handle))
        // 開いている絵文字のパレットや補完が、替えた先のサーバーの絵文字とタグを再読み込みするよう、書き始めたときと同じく読み始める。
        composer.completion.prefetch()
        if source.id == credential.id {
            composer.writingAccount = nil
        } else {
            composer.writingAccount = InlineComposeController.WritingAccount(username: source.credential.username, avatar: nil)
            loadWritingAccountAvatar(of: source)
        }
        applyComposeDefaults()
    }

    /// 投稿欄の、書いているアカウントの行のアバターを読む。読めなければアイコンのままにする。
    private func loadWritingAccountAvatar(of source: ComposeSource) {
        let scale = tabs.tabBarController.traitCollection.displayScale
        let side = UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 18)
        tasks.run(.display) { [weak self] in
            guard let url = await source.loadAvatarURL() else { return }
            do {
                let image = try await AppDependencies.avatarImages.image(for: AvatarView.key(url: url, animates: false, side: side, scale: scale))
                guard let self, composer.model.writingAccountID == source.id else { return }
                let icon = AvatarIcon.image(image, side: side, appearance: settings.global.avatar)
                composer.writingAccount = InlineComposeController.WritingAccount(username: source.credential.username, avatar: icon)
            } catch {
                self?.logger.error("writing account avatar load failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    /// サーバーの上限を、投稿欄で使う形にする。デバッグ版では、メディアの上限の差し替えを入れる。
    private static func composeConfiguration(_ configuration: InstanceConfiguration?) -> InstanceConfiguration? {
        #if DEBUG
        DebugFaults.applyingMediaLimits(to: configuration)
        #else
        configuration
        #endif
    }


    /// ほかのアカウントとして、ハッシュタグをフォロー、ミュート、プロフィールで紹介する。済んだことと失敗は、このウィンドウの`otherAccounts`のチップで出す。
    private func perform(_ command: HashtagMenuCommand, on name: String, as account: OtherAccount) {
        // ほかの項目は「別のアカウントで」の並びから除いているので来ない（`StatusMenuTree.sameForEveryAccountHashtagItems`）。
        guard let change = command.change else { return }
        otherAccounts.send(change, to: name, as: account)
    }

    private func perform(_ statusAction: StatusAction, on status: Status, as account: OtherAccount, original: Status) {
        let shown = status.displayed
        let (action, visibility, wasOn, addsOnly): (StatusInteractions.Action, ReblogVisibility, Bool, Bool)
        switch statusAction {
        case .favourite:
            UserAction.toggleFavourite.record()
            (action, visibility, wasOn, addsOnly) = (.favourite, .accountDefault, shown.favourited, false)
        case .reblog:
            UserAction.toggleReblog.record()
            (action, visibility, wasOn, addsOnly) = (.reblog, settings.reblogVisibility, shown.reblogged, false)
        case .reblogWithVisibility(let chosen):
            UserAction.toggleReblog.record()
            (action, visibility, wasOn, addsOnly) = (.reblog, chosen, false, true)
        case .bookmark:
            UserAction.toggleBookmark.record()
            (action, visibility, wasOn, addsOnly) = (.bookmark, .accountDefault, shown.bookmarked, false)
        case .muteConversation:
            UserAction.toggleConversationMute.record()
            (action, visibility, wasOn, addsOnly) = (.muteConversation, .accountDefault, shown.muted, false)
        case .pin:
            UserAction.togglePin.record()
            (action, visibility, wasOn, addsOnly) = (.pin, .accountDefault, shown.pinned, false)
        case .delete:
            confirmDeleting(status, as: account, original: original)
            return
        case .reply:
            UserAction.reply.record()
            write(as: account, starting: .reply(switchesAccount: true), original: original) { [weak self] writing in self?.composer.reply(to: status, as: writing) }
            return
        case .quote:
            UserAction.quote.record()
            // そのアカウントのサーバーで探した投稿なので、引用できるかはログインしている人向けの形で分かっている。
            write(as: account, starting: .quote(switchesAccount: true), original: original) { [weak self] writing in self?.composer.quote(status, as: writing) }
            return
        case .edit:
            UserAction.editStatus.record()
            startEditing(status, as: account, original: original)
            return
        case .redraft:
            UserAction.redraftStatus.record()
            startRedrafting(status, as: account, original: original)
            return
        case .editHistory, .openFavouritedBy, .openRebloggedBy, .openQuotes, .setQuotePolicy, .revokeQuote, .viewAPIResponse:
            // 「別のアカウントで」の並びから除いているので来ない（`StatusMenuTree.sameForEveryAccountItems`）。
            return
        case .react:
            chooseEmojiReaction(for: status, as: account, original: original)
            return
        }
        let handle = account.credential.handle
        let failureTitle = OtherAccountTexts.title(action.failureTitle(addsOnly: addsOnly), handle: handle)
        let done = OtherAccountTexts.title(action.doneTitle(wasOn: wasOn), handle: handle)
        tasks.run(.action) { [weak self] in
            do {
                guard try await account.toggle(action, on: status, reblogVisibility: visibility) else { return }
                self?.showToggledNotice(done)
            } catch {
                guard let self else { return }
                logger.error("other account toggle \(String(describing: action), privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
                showOtherAccountFailure(title: failureTitle, error: error, recording: OperationStatus.Subject(original))
            }
        }
    }

    /// ほかのアカウントとして投稿を削除する。今のアカウントで削除するときと同じく、元に戻せないので確かめてから送る。
    private func confirmDeleting(_ status: Status, as account: OtherAccount, original: Status) {
        presentOnTop(UIAlertController(Confirmation.deleting(actor: account.actor), preferredStyle: .alert) { [weak self] _ in
            self?.delete(status, as: account, original: original)
        }, as: .transient, animated: true)
    }

    /// 今のアカウントのタイムラインには、ほかのアカウントの投稿として残るので、どのアカウントで消したかを知らせる。
    /// 失敗は、ほかの操作と同じく、このセッションのログインし直しの案内につなげずに知らせる。
    private func delete(_ status: Status, as account: OtherAccount, original: Status) {
        UserAction.deleteStatus.record()
        let handle = account.credential.handle
        let failureTitle = OtherAccountTexts.title(OtherAccountTexts.deleteFailure, handle: handle)
        // 送り終える前に確かめ直して選択しても、同じ削除を重ねて送らない。
        let slowDeletion = slowDeletion
        tasks.run(key: "otherAccountDelete:\(account.credential.id):\(status.id)", .skippingWhileRunning, .action) { [weak self] in
            do {
                try await slowDeletion.track { try await account.delete(status) }
                guard let self else { return }
                showToggledNotice(OtherAccountTexts.title(OtherAccountTexts.deleted, handle: handle))
                // そのアカウントで編集か再投稿をしている投稿なら、今のアカウントで消したときと同じくやめる。
                composer.model.statusWasDeleted(status.id, accountID: account.credential.id) { [weak composer] in composer?.willResetForDeletedStatus() }
            } catch {
                guard let self else { return }
                logger.error("other account delete failed: \(SciaLog.describe(error), privacy: .public)")
                showOtherAccountFailure(title: failureTitle, error: error, recording: OperationStatus.Subject(original))
            }
        }
    }

    /// ほかのアカウントとしての関係の変更。取り消しにくい変更は、どのアカウントで行うかを見出しに入れて確かめてから送る。
    private func confirmChanging(_ change: UserRelationChange, of relation: UserRelation, as account: OtherAccount) {
        guard let confirmation = Confirmation.relationChange(change, acct: relation.acct, endorsed: relation.relationship.endorsed, actor: account.actor) else {
            send(change, to: relation, as: account)
            return
        }
        presentOnTop(UIAlertController(confirmation, preferredStyle: .alert) { [weak self] _ in
            self?.send(change, to: relation, as: account)
        }, as: .transient, animated: true)
    }

    /// ほかのアカウントとして関係の変更を送る。今のアカウントのタイムラインやプロフィール、キャッシュしている関係は変えないので、どのアカウントで何をしたかを知らせる。
    /// 失敗は、投稿への操作と同じく、このセッションのログインし直しの案内につなげずに知らせる。
    private func send(_ change: UserRelationChange, to relation: UserRelation, as account: OtherAccount) {
        let handle = account.credential.handle
        let failureTitle = OtherAccountTexts.title(change.failureTitle, handle: handle)
        logger.info("other account relation change: \(String(describing: change), privacy: .public)")
        // 送り終える前にもう一度選択しても、同じ相手への変更は重ねて送らない。
        tasks.run(key: "otherAccountRelation:\(account.credential.id):\(relation.accountID)", .skippingWhileRunning, .action) { [weak self] in
            do {
                let relationship = try await account.change(change, of: relation)
                guard let self else { return }
                notices.showTransient(Notice(id: "user.relationChanged", kind: .success, title: OtherAccountTexts.title(change.doneTitle(relationship), handle: handle)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch is RelationChangeAppliedError {
                // 関係を再読み込みできなくても、変更はサーバーが受け付けているので、済んだことを知らせる。
                guard let self else { return }
                notices.showTransient(Notice(id: "user.relationChanged", kind: .success, title: OtherAccountTexts.title(change.doneTitle(Relationship(id: relation.accountID)), handle: handle)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                guard let self else { return }
                logger.error("other account relation change failed: \(SciaLog.describe(error), privacy: .public)")
                showOtherAccountFailure(title: failureTitle, error: error)
            }
        }
    }

    /// 隔離した投稿の行とチップから、送る内容の画面を開けるようにし、起動後に一度だけチップを出す。決まりはdocs/crash-quarantine.mdにある。
    private func startCrashQuarantine() {
        let crashGuard = AppDependencies.postCrashGuard
        let accountID = credential.id
        notices.openCrashReport = { [weak self] statusID in self?.presentCrashReport(statusID: statusID) }
        let tuning = AppDependencies.tuning
        tasks.run(.display) { [weak self] in
            try? await AppDependencies.clock.sleep(for: .seconds(tuning.value(of: TuningCatalog.crashQuarantineChipDelay)))
            guard !Task.isCancelled, let statusID = crashGuard.takeUnnotified(accountID: accountID).first else { return }
            self?.showCrashQuarantineChip(statusID: statusID)
        }
    }

    private func showCrashQuarantineChip(statusID: Status.ID) {
        let notice = Notice(
            id: "crashQuarantine",
            kind: .info,
            title: CrashReportTexts.quarantinedChip,
            action: .disclosure(hint: CrashReportTexts.quarantinedChipHint) { [weak self] in self?.presentCrashReport(statusID: statusID) }
        )
        notices.showTransient(notice, duration: AppDependencies.tuning.value(of: TuningCatalog.crashQuarantineChipDuration))
    }

    private func presentCrashReport(statusID: Status.ID) {
        guard let presenter = notices.presenter else { return }
        let client = client
        let environment = CrashReportTexts.environment(version: BuildInfo.current.version, build: BuildInfo.current.build, device: DeviceModel.identifier, systemVersion: UIDevice.current.systemVersion)
        let controller = PostCrashReportView.makeController(fallbackURL: notices.quarantinedPageURLs[statusID]) {
            try PostCrashReport(response: try await client.statusResponse(statusID), environment: environment)
        } describe: { [weak self] error in
            await self?.failureReason(for: error) ?? ErrorPresentation(error)
        } sendByMail: { [weak self] text, host in
            self?.sendCrashReportByMail(text, from: host)
        } sendByMastodon: { [weak self] text, host in
            self?.sendCrashReportByMastodon(text, from: host)
        }
        presenter.presentOnFrontmost(controller, as: .screen(.crashReport(statusID: statusID)))
    }

    private func sendCrashReportByMail(_ text: String, from host: UIViewController) {
        guard let url = CrashReportMail.url(to: AppInfo.contactEmail, body: text) else { return }
        UIApplication.shared.open(url) { [weak host] opened in
            guard !opened, let host else { return }
            Self.presentCrashReportAlert(title: CrashReportTexts.SendFailure.mailTitle, message: CrashReportTexts.SendFailure.mailMessage, on: host)
        }
    }

    /// 別のウインドウに出ないよう、報告の画面の上に出す。
    private static func presentCrashReportAlert(title: String, message: String, on host: UIViewController) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        host.present(alert, as: .transient, animated: true)
    }

    private func sendCrashReportByMastodon(_ text: String, from host: UIViewController) {
        insertIntoComposer(StatusDraft(text: "@\(AppInfo.contactMastodon)\n\n\(text)", visibility: .direct)) { [weak host] in
            host?.dismiss(animated: true)
        }
    }

    /// 投稿をサーバーから再読み込みしたAPIの応答を、操作した画面にプッシュする。
    private func openAPIResponse(statusID: Status.ID, from source: UIViewController?) {
        let client = client
        let viewController = APIResponseViewController {
            try await client.statusResponse(statusID)
        } describe: { [weak self] error in
            await self?.failureReason(for: error) ?? ErrorPresentation(error)
        }
        viewController.notices = notices
        source?.navigationController?.push(viewController, as: .apiResponse(statusID: statusID))
    }

    /// 編集履歴を、操作したタイムラインの上に重ねて開く。履歴は開いた画面が読む。
    /// - Parameter filterTitles: 添付ファイルをぼかすフィルターのうち、操作したタイムラインで一致したものの名前。
    private func openEditHistory(of status: Status, filterTitles: [String], from source: UIViewController?) {
        let client = client
        // トークンが無効なら、理由はチップの列の一番上の再ログインのバナーへ案内する。ログインし直したあとは、再試行で読める。
        let viewController = EditHistoryViewController(status: status, settings: settings) {
            try await client.statusHistory(status.id)
        } describe: { [weak self] error in
            await self?.failureReason(for: error) ?? ErrorPresentation(error)
        }
        editHistories.add(viewController)
        viewController.mediaCovers = mediaCovers
        viewController.filterTitles = filterTitles
        viewController.onChangeMediaCovers = { [weak self, weak viewController] covers, status in
            self?.shareMediaCovers(covers, changed: status, from: viewController)
        }
        viewController.notices = notices
        viewController.mediaTransfers = mediaTransfers
        viewController.onOpenURL = { [weak self] url, browser in self?.open(url, in: browser) }
        viewController.onOpenProfileURL = { [weak self, weak viewController] url in
            guard let viewController else { return }
            self?.openProfile(resolvingLink: url, from: viewController)
        }
        viewController.onOpenAccountHashtag = { [weak self, weak viewController] name, account in
            guard let viewController else { return }
            self?.openAccountHashtag(name, of: account, from: viewController)
        }
        viewController.userMenuActions = userMenuActions
        viewController.hashtagMenuActions = hashtagMenuActions
        viewController.onOpenLink = { [weak self, weak viewController] destination in
            guard let self, let viewController else { return }
            // 編集で消したメンションは、今の投稿のメンションのリストにないため、タイムラインと同じ引き方ではIDが分からない。プロフィールのURLから探す。
            if case .mention(let acct, let url) = destination, !status.mentions.contains(where: { $0.url == url || $0.acct == acct }) {
                openProfile(resolving: url, acct: acct, from: viewController)
            } else {
                open(destination, in: status, from: viewController)
            }
        }
        source?.navigationController?.push(viewController, as: .editHistory(statusID: status.id))
    }

    /// ハッシュタグのメニューの、自分の状態を読んで変える項目と「投稿欄に追加」。投稿欄に入れるのは、編集の途中なら編集中の本文に入れ、ほかのアカウントで書いていればそのアカウントの下書きに入れる。
    private var hashtagMenuActions: HashtagMenuActions {
        HashtagMenuActions(mute: hashtagMuteActions, follow: hashtagFollowActions, feature: hashtagFeatureActions, addToCompose: { [weak self] name in
            UserAction.addHashtagToCompose.record()
            self?.composer.addHashtag(name)
        })
    }

    /// ハッシュタグのメニューの「フォロー」。キャッシュしたフォロー中のハッシュタグでフォローしているかを決め、メニューを開くたびに再読み込みする。
    private var hashtagFollowActions: HashtagToggleActions {
        let followedTags = followedTags
        return HashtagToggleActions(
            known: { name in followedTags.value.map { $0.contains(named: name) } },
            // まだ読めていなければ、開いたメニューがこの再読み込みを待つので、操作として送る。
            refresh: { followedTags.refresh(purpose: .action) },
            load: { name in try await followedTags.latest().contains(named: name) },
            turnOn: { [weak self] name in self?.followHashtag(name) },
            turnOff: { [weak self] name in self?.unfollowHashtag(name) }
        )
    }

    /// ハッシュタグをフォローし、「フォロー中のハッシュタグ」の画面に反映する。決まりはdocs/menus.mdの「ハッシュタグのメニュー」にある。
    func followHashtag(_ name: String) {
        let client = client
        logger.info("hashtag follow")
        // 送り終える前にメニューを開き直して選択しても、同じ要求を重ねて送らない。
        tasks.run(key: "hashtagFollow:\(name)", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            do {
                try await client.followTag(name)
                hashtagDidFollow(name)
                notices.showTransient(Notice(id: "hashtag.followChanged", kind: .success, title: HashtagChangeTexts.followed(name)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                logger.error("hashtag follow failed: \(SciaLog.describe(error), privacy: .public)")
                // 応答が届かなかっただけでフォローしていることがあるので、再読み込みする。
                followedTags.reload(purpose: .action)
                handle(error, title: HashtagChangeTexts.followFailure)
            }
        }
    }

    /// ハッシュタグのフォローを外し、「フォロー中のハッシュタグ」の画面から除く。タブの並びには触れない。タブはフォローと関係なく置くため。
    func unfollowHashtag(_ name: String) {
        let client = client
        logger.info("hashtag unfollow")
        tasks.run(key: "hashtagFollow:\(name)", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            do {
                try await client.unfollowTag(name)
                hashtagDidUnfollow(name)
                notices.showTransient(Notice(id: "hashtag.followChanged", kind: .success, title: HashtagChangeTexts.unfollowed(name)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                logger.error("hashtag unfollow failed: \(SciaLog.describe(error), privacy: .public)")
                followedTags.reload(purpose: .action)
                handle(error, title: HashtagChangeTexts.unfollowFailure)
            }
        }
    }

    /// フォローしたハッシュタグを、再読み込みするのを待たずに「フォロー中のハッシュタグ」の画面に入れ、メニューが使うフォロー中のハッシュタグを再読み込みする。
    private func hashtagDidFollow(_ name: String) {
        for list in [followedTagsList] + pushedFollowedTags.allObjects {
            list.didFollow(Hashtag(name: name, url: client.tagPageURL(name)))
        }
        followedTags.reload(purpose: .action)
    }

    /// フォローを外したハッシュタグを、再読み込みするのを待たずに「フォロー中のハッシュタグ」の画面から除き、メニューが使うフォロー中のハッシュタグを再読み込みする。
    private func hashtagDidUnfollow(_ name: String) {
        for list in [followedTagsList] + pushedFollowedTags.allObjects {
            list.didUnfollow(name)
        }
        followedTags.reload(purpose: .action)
    }

    /// ハッシュタグのメニューの「プロフィールで紹介する」。キャッシュしている自分の注目のハッシュタグで載せているかを決め、メニューを開くたびに再読み込みする。
    private var hashtagFeatureActions: HashtagToggleActions {
        let ownFeaturedTags = ownFeaturedTags
        return HashtagToggleActions(
            known: { name in ownFeaturedTags.value.map { $0.first(named: name) != nil } },
            // まだ読めていなければ、開いたメニューがこの再読み込みを待つので、操作として送る。
            refresh: { ownFeaturedTags.refresh(purpose: .action) },
            load: { name in try await ownFeaturedTags.latest().first(named: name) != nil },
            turnOn: { [weak self] name in self?.featureHashtag(name) },
            turnOff: { [weak self] name in self?.unfeatureHashtag(name) }
        )
    }

    /// ハッシュタグを自分のプロフィールの注目のハッシュタグに載せる。上限を超えたときなどは、サーバーが返す理由を知らせる。
    private func featureHashtag(_ name: String) {
        let client = client
        logger.info("hashtag feature")
        // 送り終える前にメニューを開き直して選択しても、同じ要求を重ねて送らない。二重に載せようとすると、サーバーが断るため。
        tasks.run(key: "hashtagFeature:\(name)", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            do {
                _ = try await client.featureTag(name)
                ownFeaturedTagsDidChange()
                notices.showTransient(Notice(id: "hashtag.featureChanged", kind: .success, title: HashtagChangeTexts.featured(name)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                logger.error("hashtag feature failed: \(SciaLog.describe(error), privacy: .public)")
                // 応答が届かなかっただけで載っていることがあるので、再読み込みする。
                ownFeaturedTags.reload(purpose: .action)
                handle(error, title: HashtagChangeTexts.featureFailure)
            }
        }
    }

    /// ハッシュタグを自分のプロフィールの注目のハッシュタグから外す。外すIDは、外すときに再読み込みした注目のハッシュタグで決める。
    /// 別の端末やwebで消したり足し直したりしたタグを、メニューを組んだときにキャッシュしていた古いIDで消さないため。もう載っていなければ、外れているとして知らせる。
    private func unfeatureHashtag(_ name: String) {
        let client = client
        logger.info("hashtag unfeature")
        tasks.run(key: "hashtagFeature:\(name)", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            do {
                ownFeaturedTags.reload(purpose: .action)
                if let featured = try await ownFeaturedTags.latest().first(named: name) {
                    try await client.unfeatureTag(featured.id)
                }
                ownFeaturedTagsDidChange()
                notices.showTransient(Notice(id: "hashtag.featureChanged", kind: .success, title: HashtagChangeTexts.unfeatured(name)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                logger.error("hashtag unfeature failed: \(SciaLog.describe(error), privacy: .public)")
                ownFeaturedTags.reload(purpose: .action)
                handle(error, title: HashtagChangeTexts.featureFailure)
            }
        }
    }

    /// 自分の注目のハッシュタグを変えたあとに、キャッシュしている注目のハッシュタグ、投稿欄の補完の自分のタグ、開いている自分のプロフィールの棚を再読み込みする。
    private func ownFeaturedTagsDidChange() {
        ownFeaturedTags.reload(purpose: .action)
        composer.completion.forgetOwnTags()
        profiles.reloadFeatured(of: credential.accountID)
    }

    /// ハッシュタグのメニューのミュート。キャッシュしている自分のフィルターでミュートしているかを決め、メニューを開くたびに再読み込みする。
    private var hashtagMuteActions: HashtagMuteActions {
        let serverFilters = serverFilters
        let now = now
        return HashtagMuteActions(
            known: { name in serverFilters.value.map { HashtagMute.find(name, in: $0, now: now()) != nil } },
            // まだ読めていなければ、開いたメニューがこの再読み込みを待つので、操作として送る。
            refresh: { serverFilters.refresh(purpose: .action) },
            load: { name in HashtagMute.find(name, in: try await serverFilters.latest(), now: now()) != nil },
            mute: { [weak self] name, duration in self?.muteHashtag(name, duration: duration) },
            unmute: { [weak self] name in self?.unmuteHashtag(name) }
        )
    }

    /// ハッシュタグをミュートするフィルターを作り、タイムラインと通知から、そのタグの付いた投稿を閉じる動きで除いて、あとから届いても足さない。
    /// 開いているプロフィールとスレッドからは除かない。期限を付けたら、期限が来たときにまた足す。
    private func muteHashtag(_ name: String, duration: Duration?) {
        let client = client
        logger.info("hashtag mute")
        // 送り終える前にメニューを開き直して選択しても、同じ要求を重ねて送らない。
        tasks.run(key: "hashtagMute:\(name)", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            do {
                try await HashtagMute.mute(name, duration: duration, client: client)
                serverFilters.reload(purpose: .action)
                excludeInLists(tag: name, excluded: true)
                if let duration {
                    includeAfterHashtagMuteExpires(name, duration: duration)
                }
                notices.showTransient(Notice(id: "hashtag.muteChanged", kind: .success, title: HashtagChangeTexts.muted(name)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                logger.error("hashtag mute failed: \(SciaLog.describe(error), privacy: .public)")
                handle(error, title: HashtagChangeTexts.muteFailure)
            }
        }
    }

    /// ハッシュタグのミュートを解除する。除いた投稿は戻さず、再読み込みしたときに戻る。ユーザーのミュートの解除と同じ。
    /// 解く条件は、解除するときにフィルターを再読み込みして決める。メニューを組んだときにキャッシュしていた条件で消すと、
    /// その後に別の端末やwebで同じフィルターに足した条件まで、フィルターごと消してしまうため。もうミュートしていなければ、何も消さない。
    private func unmuteHashtag(_ name: String) {
        let client = client
        logger.info("hashtag unmute")
        tasks.run(key: "hashtagMute:\(name)", .skippingWhileRunning, .action) { [weak self, now] in
            guard let self else { return }
            do {
                serverFilters.reload(purpose: .action)
                if let muted = HashtagMute.find(name, in: try await serverFilters.latest(), now: now()) {
                    try await muted.unmute(client: client)
                    serverFilters.reload(purpose: .action)
                }
                excludeInLists(tag: name, excluded: false)
                notices.showTransient(Notice(id: "hashtag.muteChanged", kind: .success, title: HashtagChangeTexts.unmuted(name)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                logger.error("hashtag unmute failed: \(SciaLog.describe(error), privacy: .public)")
                handle(error, title: HashtagChangeTexts.muteFailure)
            }
        }
    }

    private func excludeInLists(tag name: String, excluded: Bool) {
        for feed in feeds {
            feed.setTag(name, excluded: excluded)
        }
        notifications.setTag(name, excluded: excluded)
    }

    /// 期限を付けたハッシュタグのミュートが切れたら、フィルターを再読み込みし、もうミュートしていなければ、また足すようにする。ユーザーのミュートと同じく、少し余裕を見てから読む。
    private func includeAfterHashtagMuteExpires(_ name: String, duration: Duration) {
        let serverFilters = serverFilters
        // ミュートし直したら、前の期限の待ちを止めて待ち直す。
        tasks.run(key: "muteExpiry:tag:\(name)", .replacing, .display) { [weak self, clock, now] in
            do {
                try await clock.sleep(for: duration + .seconds(60))
                // キャッシュしているフィルターも新しくし、次に開くメニューでミュートが明けたことを出す。
                serverFilters.reload(purpose: .display)
                guard HashtagMute.find(name, in: try await serverFilters.latest(), now: now()) == nil else { return }
                self?.excludeInLists(tag: name, excluded: false)
            } catch is CancellationError {
                // セッションを止めたか、同じハッシュタグをミュートし直した。
            } catch {
                self?.logger.error("filters reload after hashtag mute expired failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    /// ユーザーのメニューのメンション、ハンドルとその一部のコピー、関係の項目。メンションは、編集の途中でも編集中の本文に入れる。
    private var userMenuActions: UserMenuActions {
        UserMenuActions(
            mention: { [weak self] target in
                self?.resolveIdentity(of: target, failureTitle: SessionTexts.Failure.mention) { _, acct in
                    UserAction.mention.record()
                    self?.composer.mention(acct)
                }
            },
            copy: { [weak self] target, part, notify in
                self?.resolveIdentity(of: target, failureTitle: part.copyFailureTitle) { _, acct in
                    guard let self else { return }
                    UIPasteboard.general.string = UserHandle(acct: acct, localServer: self.credential.server).text(of: part)
                    notify()
                }
            },
            localServer: credential.server,
            resolveTarget: { [weak self] target in
                guard let self else { throw CancellationError() }
                let found = try await self.identity(of: target)
                return UserIdentity(id: found.id, acct: found.acct)
            },
            loadRelation: { [weak self] target, identity in
                try await self?.relation(of: target, identity: identity)
            },
            knownRelation: { [weak self] target in
                self?.knownRelation(of: target)
            },
            reloadRelations: { [weak self] ids in
                self?.reloadRelations(ids)
            },
            changeRelation: { [weak self] change, relation in
                self?.confirmChanging(change, of: relation)
            },
            editNote: { [weak self] relation in
                self?.presentNoteEditor(for: relation)
            },
            report: { [weak self] accountID, acct, statusID in
                self?.presentReport(accountID: accountID, acct: acct, statusID: statusID)
            },
            addToList: { [weak self] target in
                self?.resolveIdentity(of: target, failureTitle: ListMembershipModel.Operation.add.failureTitle) { id, acct in
                    self?.presentListMembership(accountID: id, acct: acct)
                }
            },
            editDisplay: { [weak self] target in
                self?.openUserDisplayEditor(for: target)
            },
            isExcludedFromAutoTranslation: { [weak self] acct in
                guard let self, translations != nil, settings.isAutoTranslationEnabled else { return nil }
                return settings.isExcludedFromAutoTranslation(acct: acct, localServer: credential.server)
            },
            excludeFromAutoTranslation: { [weak self] isExcluded, acct in
                guard let self else { return }
                settings.setExcludedFromAutoTranslation(isExcluded, acct: acct, localServer: credential.server)
                let title = SessionTexts.autoTranslation(handle: credential.handle(ofAcct: acct), isExcluded: isExcluded)
                notices.showTransient(Notice(id: "user.autoTranslationChanged", kind: .success, title: title), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            },
            accounts: accounts,
            // メニューを組むたびに呼ばれるので、アバターを読まない。開いたときにメニューが読む。
            otherAccounts: { [weak self] in self?.otherAccounts.list(loadsProfiles: false) ?? [] },
            performAsOtherAccount: { [weak self] account, action in
                self?.perform(action, as: account)
            },
            logIn: { [weak self] account in
                FailureRecovery.logIn(account, from: self?.rootViewController.view)
            },
            findProfileURL: { [weak self] target, proceed in
                self?.resolveIdentity(of: target, failureTitle: SessionTexts.Failure.profileLink) { id, acct in
                    guard let self else { return }
                    guard let url = self.accounts.account(id)?.url else {
                        self.handle(ProfileNotFound(acct: acct), title: SessionTexts.Failure.profileLink)
                        return
                    }
                    proceed(url)
                }
            }
        )
    }

    /// ユーザーのメニューの相手のIDと`acct`。リンクから選んだ相手は、プロフィールのURLかハンドルで引く。見つからなければ`ProfileNotFound`を投げる。
    private func identity(of target: UserMenuTarget) async throws -> (id: String, acct: String) {
        switch target {
        case .account(let id, let acct):
            return (id, acct)
        case .profileURL(let url, let shownAcct):
            let client = client
            guard let account = try await accounts.resolve(.profileURL(url), search: { try await client.resolveAccount(at: url) }) else {
                logger.error("user menu target not found host=\(SciaLog.host(of: url), privacy: .public) url=\(url.absoluteString, privacy: .private(mask: .hash))")
                throw ProfileNotFound(acct: shownAcct)
            }
            return (account.id, account.acct)
        case .handle(let acct):
            let account = try await accountFinder(handle: acct)()
            return (account.id, account.acct)
        }
    }

    /// 相手のIDと`acct`を決めて`proceed`に渡す。決められなければ知らせて、`proceed`を呼ばない。
    /// 探している途中に選び直したら、前のものは止めて結果を使わない。投稿欄と文字のコピーは見ている画面によらないので、待つ間に画面遷移しても使う。
    private func resolveIdentity(of target: UserMenuTarget, failureTitle: String, proceed: @escaping @MainActor (String, String) -> Void) {
        if case .account(let id, let acct) = target {
            identityLookup.cancel()
            proceed(id, acct)
            return
        }
        identityLookup.start(.action, debugDelayed { [weak self] in
            guard let self else { throw CancellationError() }
            return try await identity(of: target)
        }, isStillWanted: { true }) { [weak self] result in
            switch result {
            case .success(let identity):
                proceed(identity.id, identity.acct)
            case .failure(let error):
                self?.logger.error("user menu target resolve failed: \(SciaLog.describe(error), privacy: .public)")
                self?.handle(error, title: failureTitle)
            }
        }
    }

    /// ユーザーのメニューの関係の項目のために、相手との関係を読む。自分のメモを出すため、自分との関係も読む。
    /// 読んだ関係はキャッシュしておき、次にメニューを開いたときと、開き直したプロフィールで使う。
    private func relation(of target: UserMenuTarget, identity: UserIdentity) async throws -> UserRelation? {
        // リンクのメンションは、相手を探すまでIDが分からず、メニューを開いたときにまとめて再読み込みできないため、ここで再読み込みする。
        if case .account = target {} else {
            profiles.relationships.reload([identity.id], purpose: .action)
        }
        guard let relationship = try await profiles.relationships.relationship(identity.id) else {
            throw ProfileNotFound(acct: identity.acct)
        }
        return UserRelation(accountID: identity.id, acct: identity.acct, relationship: relationship)
    }

    /// 相手のIDが分かっていて、自分か、関係をキャッシュしている相手なら、その関係。メニューを組むときに、読まずにその場で関係の項目を組むのに使う。
    private func knownRelation(of target: UserMenuTarget) -> KnownRelation? {
        guard case .account(let id, let acct) = target else { return nil }
        let relation = profiles.relationships[id].map { UserRelation(accountID: id, acct: acct, relationship: $0) }
        guard id != credential.accountID else { return .myself(relation) }
        return relation.map { .relation($0) }
    }

    /// メニューに出る人の関係を、まとめて1回で再読み込みする。別の端末で変えた関係も、次に開いたときから反映する。
    private func reloadRelations(_ ids: [String]) {
        // 関係をキャッシュしていない人は、開いたメニューがこの再読み込みを待つので、操作として送る。
        profiles.relationships.reload(ids, purpose: .action)
    }

    /// フォローを外す、リクエストを取り消す、ブロックは、誤操作に備えて確かめてから送る。プロフィール画面のフォローのボタンと同じく、フォローとミュートは確かめずに送る。
    private func confirmChanging(_ change: UserRelationChange, of relation: UserRelation) {
        guard let confirmation = Confirmation.relationChange(change, acct: relation.acct, endorsed: relation.relationship.endorsed) else {
            send(change, to: relation)
            return
        }
        presentOnTop(UIAlertController(confirmation, preferredStyle: .alert) { [weak self] _ in
            self?.send(change, to: relation)
        }, as: .transient, animated: true)
    }

    /// 関係の変更を送り、結果を開いているプロフィールに反映する。ミュートとブロックは、Mastodonのドキュメントに従い、ホームと通知のタイムラインからも相手を除く。
    private func send(_ change: UserRelationChange, to relation: UserRelation) {
        let client = client
        let id = relation.accountID
        logger.info("user relation change: \(String(describing: change), privacy: .public)")
        // 送り終える前にメニューを開き直すと、サーバーからは前の関係が読めるため、同じ相手への変更は送り終えるまで重ねて送らない。
        tasks.run(key: "relation:\(id)", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            do {
                let relationship = try await client.send(change, to: id)
                apply(relationship, after: change)
            } catch let error as RelationChangeAppliedError {
                logger.error("user relation reload after change failed: \(SciaLog.describe(error.underlying), privacy: .public)")
                if let domain = change.domain {
                    moderation.domainBlocksDidChange(domain)
                }
                session.relationships.reload([id], purpose: .display)
                notices.showTransient(Notice(id: "user.relationChanged", kind: .success, title: change.doneTitle(Relationship(id: id))), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
            } catch {
                logger.error("user relation change failed: \(SciaLog.describe(error), privacy: .public)")
                handle(error, title: change.failureTitle)
            }
        }
    }

    private func apply(_ relationship: Relationship, after change: UserRelationChange) {
        if let domain = change.domain {
            moderation.domainBlocksDidChange(domain)
        }
        profiles.apply(relationship, reloadsAccount: change.changesFollow)
        moderation.apply(relationship)
        switch change {
        case .mute, .unmute, .block, .unblock:
            excludeInLists(relationship)
            if case .mute(let duration?) = change {
                includeAfterMuteExpires(relationship.id, duration: duration)
            }
        case .follow, .showReblogs, .notify:
            break
        case .unfollow, .cancelFollowRequest, .endorse:
            break
        case .blockDomain, .unblockDomain:
            break
        }
        // 紹介を変えたときと、サーバーが紹介も消すフォローの解除とブロックのあとは、開いている自分のプロフィールの紹介しているユーザーを再読み込みする。
        switch change {
        case .endorse, .unfollow, .block, .blockDomain:
            profiles.reloadFeatured(of: credential.accountID)
        case .follow, .cancelFollowRequest, .showReblogs, .notify, .mute, .unmute, .unblock, .unblockDomain:
            break
        }
        notices.showTransient(Notice(id: "user.relationChanged", kind: .success, title: change.doneTitle(relationship)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
    }

    /// 相手のプロフィールに書く、自分にしか見えないメモのシートを開く。保存したら、シートを閉じて知らせ、開いているその人のプロフィールにも反映する。
    /// - Parameter otherAccount: 「別のアカウントで」から開いたときの、そのアカウント。そのアカウントとして書き、どのアカウントで書いたかを知らせる。
    ///   今のアカウントのプロフィールや関係は変えず、失敗はこのセッションのログインし直しの案内につなげない。
    private func presentNoteEditor(for relation: UserRelation, as otherAccount: OtherAccount? = nil) {
        let client = otherAccount.map(otherAccounts.client) ?? client
        let actorHandle = otherAccount?.credential.handle
        let editor = AccountNoteEditor(accountID: relation.accountID, note: relation.relationship.note) { id, comment in
            try await client.setNote(id, comment: comment)
        }
        logger.info("account note sheet opened (empty: \(relation.relationship.note.isEmpty, privacy: .public))")
        let controller = AccountNoteViewController(editor: editor, acct: relation.acct, tasks: tasks.child(), settings: settings)
        controller.onSaved = { [weak self] relationship in
            guard let self else { return }
            if let otherAccount {
                otherAccount.didChange(relationship)
            } else {
                profiles.apply(relationship, reloadsAccount: false)
            }
            let title = relationship.note.isEmpty ? SessionTexts.noteDeleted : SessionTexts.noteSaved
            notices.showTransient(Notice(id: "user.noteSaved", kind: .success, title: OtherAccountTexts.title(title, handle: actorHandle)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
        }
        controller.onError = { [weak self] error, title in
            if otherAccount != nil {
                self?.presentAlert(title: OtherAccountTexts.title(title, handle: actorHandle), reason: ErrorPresentation(error))
            } else {
                self?.handle(error, title: title)
            }
        }
        presentOnTop(controller.wrappedInNavigation(), as: .screen(.note(acct: relation.acct)), animated: true)
    }

    /// 通報のシートを開く。送れたら、シートを閉じて知らせる。
    /// - Parameter otherAccount: 「別のアカウントで」から開いたときの、そのアカウント。そのアカウントのサーバーへ送り、どのアカウントで送ったかを知らせる。
    private func presentReport(accountID: String, acct: String, statusID: String?, as otherAccount: OtherAccount? = nil) {
        let client = otherAccount.map(otherAccounts.client) ?? client
        let actorHandle = otherAccount?.credential.handle
        let draft = ReportDraft(accountID: accountID, acct: acct, statusID: statusID, api: ReportDraft.API(
            rules: { try await client.instanceRules() },
            submit: { try await client.report($0) }
        ))
        logger.info("report sheet opened (status: \(statusID != nil, privacy: .public))")
        let sheet = ReportView.sheet(draft: draft) { [weak self] in
            self?.logger.info("report submitted")
            self?.notices.showTransient(Notice(id: "user.reported", kind: .success, title: OtherAccountTexts.title(SessionTexts.reported, handle: actorHandle)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
        }
        presentOnTop(sheet, as: .screen(.report(acct: acct)), animated: true)
    }

    // MARK: - リスト

    /// ユーザーのメニューの「リストに追加」のシートを開く。決まりはdocs/lists.mdの「リストに追加」にある。
    /// - Parameter otherAccount: 「別のアカウントで」から開いたときの、そのアカウント。そのアカウントのリストを出し、どのアカウントで失敗したかを添える。
    ///   今のアカウントのプロフィールや関係、タブは変えず、失敗はこのセッションのログインし直しの案内につなげない。
    private func presentListMembership(accountID: String, acct: String, as otherAccount: OtherAccount? = nil) {
        let client = otherAccount.map(otherAccounts.client) ?? client
        let actorHandle = otherAccount?.credential.handle
        let myAccountID = otherAccount?.credential.accountID ?? credential.accountID
        let model = ListMembershipModel(isMyself: accountID == myAccountID, api: ListMembershipModel.API(client: client, accountID: accountID, acct: acct), tasks: tasks.child())
        model.onFailure = { [weak self] operation, reason in
            self?.reportListFailure(title: OtherAccountTexts.title(operation.failureTitle, handle: actorHandle), reason: reason)
        }
        // 開いているその人のプロフィールと、キャッシュしている関係にも入れる。
        model.onFollowed = { [weak self] relationship in
            if let otherAccount {
                otherAccount.didChange(relationship)
            } else {
                self?.profiles.apply(relationship, reloadsAccount: true)
            }
        }
        logger.info("list membership sheet opened")
        let sheet = ListMembershipView.sheet(model: model, acct: acct, actor: otherAccount?.actor) { [weak self, weak model] onCreate in
            guard let model else { return }
            self?.listEditor.presentCreate(create: { try await model.create(title: $0) }, otherAccount: otherAccount?.actor, onCreate: onCreate)
        }
        presentOnTop(sheet, as: .screen(.listMembership(acct: acct)), animated: true)
        model.load()
    }

    /// リストのメンバーの画面を開いたタイムラインにプッシュする。決まりはdocs/lists.mdの「メンバー」にある。
    private func openListMembers(listID: String, title: String, from source: UIViewController) {
        let (controller, viewController) = AccountListController.make(kind: .listMembers(listID: listID), client: client, settings: settings, tasks: tasks.child())
        viewController.navigationItem.subtitle = title
        controller.onMemberFailure = { [weak self] title, error in
            self?.tasks.run(.action) { [weak self] in
                guard let self else { return }
                reportListFailure(title: title, reason: await listFailureReason(for: error))
            }
        }
        let add = UIBarButtonItem(title: SessionTexts.addListMember, image: UIImage(systemName: "plus"), primaryAction: UIAction { [weak self, weak controller] _ in
            guard let controller else { return }
            self?.presentListMemberSearch(for: controller)
        })
        add.isEnabled = false
        controller.onLoadedChange = { [weak add] in add?.isEnabled = $0 }
        viewController.screenBarItems = [add]
        UserAction.openAccountList.record()
        configure(viewController)
        source.navigationController?.push(viewController, as: .listMembers(id: listID))
        controller.start(purpose: .action)
    }

    /// メンバーの画面の＋で、フォローしている人を探して足すシートを開く。
    private func presentListMemberSearch(for members: AccountListController) {
        let client = client
        let sheet = ListMemberSearchView.sheet(
            search: { try await client.searchFollowedAccounts($0, limit: 20) },
            initialMemberIDs: members.accountIDs,
            settings: settings
        ) { [weak members] account, adds, completion in
            guard let members else { return completion(false) }
            members.changeMember(account, adds: adds, completion: completion)
        }
        presentOnTop(sheet, as: .transient, animated: true)
    }

    /// 設定の画面を、いちばん手前の画面に重ねて出す。
    /// - Parameter appearanceGroup: `page`が「外観」の「投稿」か「外観」の「通知」のとき、その上に重ねておくグループの画面。
    private func presentSettings(opening page: SettingsPage?, appearanceGroup: AppearanceGroup.ID? = nil, presetAccount: String? = nil, customEmoji: CustomEmojiID? = nil) {
        // アプリ内のSafariの高さのシートから戻るときは、シートを開く前に設定の画面で選んでいたプリセットを変え続ける。
        let editing = settingsReturnTarget
        settingsReturnTarget = nil
        installPresetCreatedNotice()
        rootViewController.presentSettings(
            windowSettings: settings,
            instance: credential.instance,
            account: credential.handle,
            diagnostics: diagnostics,
            tabIcons: profileTabIcons,
            tabSources: settingsTabSourceActions,
            tabBarShape: tabs.shape,
            accountScreen: accountScreenContext,
            signedInAccounts: signedInAccountsContext,
            openInAppBrowserHeight: { [weak self] settings in
                self?.inAppBrowserHeightSettings = settings
                self?.open(.inAppBrowserHeight(returningTo: .interaction))
            },
            openProfile: { [weak self] in self?.open(.profile(acct: $0)) },
            openUserDisplay: { [weak self] acct, wanted in self?.openUserDisplayEditor(acct: acct, isStillWanted: wanted) },
            userDisplayLoader: UserDisplayLoader(settings: settings, tasks: tasks.child()) { [session] in
                try await session.resolveUserDisplayAccount(acct: $0, sharesRequests: false)
            },
            opening: page,
            appearanceGroup: appearanceGroup,
            presetAccount: presetAccount,
            customEmoji: customEmoji,
            editing: editing,
            onShownChange: { [weak self] in self?.settingsShownChanged($0) }
        )
    }

    private func openUserDisplayEditor(for target: UserMenuTarget) {
        openUserDisplayEditor { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            let identity = try await identity(of: target)
            let account: Account
            if let cached = accounts.account(identity.id) {
                account = cached
            } else {
                account = try await client.account(identity.id)
            }
            return try await session.prepareUserDisplay(account)
        }
    }

    private func presentUserDisplayEditor(for account: Account) {
        let session = session
        openUserDisplayEditor { try await session.prepareUserDisplay(account) }
    }

    private func openUserDisplayEditor(acct: String, isStillWanted: @escaping @MainActor () -> Bool = { true }) {
        let session = session
        openUserDisplayEditor({ try await session.resolveUserDisplayAccount(acct: acct) }, isStillWanted: isStillWanted)
    }

    private func openUserDisplayEditor(_ load: @escaping @Sendable () async throws -> Account, isStillWanted: @escaping @MainActor () -> Bool = { true }) {
        let presenter = rootViewController.frontmostPresented
        guard let source = presenter === rootViewController ? tabs.selectedNavigation?.topViewController : (presenter as? UINavigationController)?.topViewController ?? presenter else { return }
        let anchor = source.navigationController.map { _ in PushAnchor(source) }
        lookUp("user display", load, isStillWanted: { [weak self, weak source, weak presenter] in
            guard let self, let source, let presenter,
                  source.viewIfLoaded?.window != nil, !source.isBeingDismissed,
                  rootViewController.frontmostPresented === presenter else { return false }
            return (anchor?.isStillShowing ?? true) && isStillWanted()
        }) { [weak self] account in
            guard let self else { return }
            let editor = UserDisplayViewController(account: account, settings: settings, tasks: tasks)
            editor.onError = { [weak self] error, title in self?.handle(error, title: title) }
            rootViewController.presentOnFrontmost(UINavigationController(rootViewController: editor), as: .screen(.userDisplay(acct: account.acct)), animated: true)
        }
    }

    /// 「アカウントを管理」の画面に渡すもの。設定を出すたびに作り、画面を出すたびに再読み込みする。
    private var signedInAccountsContext: SignedInAccountsContext? {
        guard let registry = registry() else { return nil }
        let model = SignedInAccountsModel(
            registry: registry,
            currentID: accountManagement.currentID(),
            tasks: tasks.child(),
            loadProfile: { [otherAccounts, client, credential] account in
                guard account.id != credential.id else { return { try await client.ownAccount() } }
                return otherAccounts.ownAccount(of: account)
            },
            logIn: { [weak self] account in
                await self?.reauthenticationTask(for: account)?.value
            }
        )
        return SignedInAccountsContext(model: model, management: accountManagement)
    }

    // MARK: - アカウントの画面

    /// アカウントの画面に出すものと、選択したときの処理。決まりはdocs/account-screen.mdにある。
    private var accountScreenContext: AccountScreenContext {
        AccountScreenContext(
            server: credential.server,
            unreadAnnouncementCount: { [announcements] in announcements.unreadCount },
            showsNotificationPolicy: { [notificationPolicy] in notificationPolicy.isSupported },
            showsLogOut: logOut != nil,
            open: { [weak self] in self?.openFromAccountScreen($0) },
            makeAnnouncements: { [weak self] in self?.makeEmbeddedAnnouncements() ?? UIViewController() },
            filters: (filters, now),
            notificationPolicy: notificationPolicy,
            postingDefaults: (postingDefaults, postingDefaultLanguages),
            appearance: (accountAppearance, accountAppearanceWebURL),
            moderation: ModerationScreenContext(
                makeAccountList: { [weak self] kind in self?.makeModerationList(kind) ?? UIViewController() },
                domainBlocks: moderation.domainBlocks,
                blockDomain: { [weak self] in self?.presentBlockDomain() }
            ),
            createList: { [weak self] in self?.listEditor.presentCreate() },
            deleteList: { [weak self] id, title in self?.listEditor.confirmDelete(listID: id, title: title) }
        )
    }

    /// アカウントの画面で選択した項目を開き、アカウントの画面（設定から開いていれば設定ごと）を閉じる。
    /// タブの画面に出す項目は、閉じ始めるのと同時にアニメーションなしで出し、閉じていく画面の下に行き先がもう出ているようにする。
    /// ログアウトは、閉じ終えてから始める。
    private func openFromAccountScreen(_ item: AccountScreenItem) {
        guard item != .logOut else {
            closeScreensForDestination { [weak self] in self?.show(item) }
            return
        }
        guard !rootViewController.isShowingAlert else {
            logger.error("open account screen item dropped: alert shown")
            return
        }
        setPushesWithoutAnimation(true)
        closeScreensForDestination { [weak self] in self?.setPushesWithoutAnimation(false) }
        show(item)
    }

    private func setPushesWithoutAnimation(_ isOn: Bool) {
        for navigation in contentNavigations.allObjects {
            navigation.pushesWithoutAnimation = isOn
        }
    }

    private func show(_ item: AccountScreenItem) {
        switch item {
        case .profile:
            if let source = tabs.selectedNavigation?.topViewController { openMyProfile(from: source) }
        case .bookmarks: showSavedStatuses(.bookmarks)
        case .favourites: showSavedStatuses(.favourites)
        case .followedTags: showFollowedTags()
        case .scheduled: showScheduledStatuses()
        case .list(let id, let title): showList(id: id, title: title)
        case .logOut: logOut?()
        }
    }

    /// タブに置ける項目を、タブに並べていればそのタブで開く。無効にしていればfalseを返す。
    private func showTabIfEnabled(_ item: TabItem) -> Bool {
        guard tabs.placement.location(of: item) != .disabled else { return false }
        tabs.show(item)
        return true
    }

    /// ブックマークかお気に入りを開く。タブを無効にしていれば、選んでいるタブにプッシュする。プッシュしたものは、ナビゲーションから外されたら止める。
    private func showSavedStatuses(_ kind: SavedStatusesKind) {
        guard let item = TabItem(kind), !showTabIfEnabled(item), let navigation = tabs.selectedNavigation else { return }
        let controller = SavedStatusesController(kind: kind, session: session)
        let viewController = controller.viewController
        configure(viewController)
        viewController.lifetimeOwner = controller
        viewController.onRemovedFromParent = { [weak controller] in controller?.model.stop() }
        releaseOnClose(viewController)
        pushedSavedLists.add(controller)
        navigation.push(viewController, as: .tab(item))
        controller.setShown(true)
    }

    /// 投稿を引用した投稿のタイムラインを、`source`の上にプッシュする。プッシュしたものは、ナビゲーションから外されたら止める。決まりはdocs/quote.mdの「引用した投稿のタイムライン」にある。
    private func openQuotes(of statusID: Status.ID, from source: UIViewController) {
        UserAction.openQuotes.record()
        let controller = SavedStatusesController(kind: .quotes(of: statusID), session: session)
        let viewController = controller.viewController
        configure(viewController)
        viewController.lifetimeOwner = controller
        viewController.onRemovedFromParent = { [weak controller] in controller?.model.stop() }
        releaseOnClose(viewController)
        pushedSavedLists.add(controller)
        source.navigationController?.push(viewController, as: .quotes(statusID: statusID))
        controller.setShown(true)
    }

    /// プッシュした画面とコントローラーの循環参照を、画面を閉じないままログアウトやアカウントの切り替えでセッションを閉じたときにも解く。
    private func releaseOnClose(_ viewController: TimelineViewController) {
        tasks.onClose { [weak viewController] in viewController?.lifetimeOwner = nil }
    }

    /// フォロー中のハッシュタグを開く。タブを無効にしていれば、選んでいるタブにプッシュする。
    private func showFollowedTags() {
        guard !showTabIfEnabled(.followedTags), let navigation = tabs.selectedNavigation else { return }
        let controller = FollowedTagsController(followedTags: followedTags, session: session)
        let viewController = controller.viewController
        configure(viewController)
        viewController.onSearchRowSelect = { [weak self, weak viewController] row in
            guard let self, let viewController else { return }
            selectSearchResultRow(row, of: nil, from: viewController)
        }
        viewController.lifetimeOwner = controller
        viewController.onRemovedFromParent = { [weak controller] in controller?.stop() }
        releaseOnClose(viewController)
        pushedFollowedTags.add(controller)
        navigation.push(viewController, as: .tab(.followedTags))
        controller.setShown(true)
    }

    /// 並びにないリストのタイムラインを、名前を読んでから選んでいるタブにプッシュする。
    private func showList(id: String) {
        let client = client
        push("list", {
            guard let list = try await client.lists().first(where: { $0.id == id }) else { throw ListNotFound() }
            return list
        }) { [weak self] list, _ in
            self?.showList(id: list.id, title: list.title)
        }
    }

    /// リストのタイムラインを開く。タブを無効にしていれば、タブのタイムラインと同じ右上のメニューを付けて、選んでいるタブにプッシュする。
    private func showList(id: String, title: String) {
        guard !showTabIfEnabled(.list(id: id, title: title)), let source = tabs.selectedNavigation?.topViewController else { return }
        weak var pushed: UIViewController?
        let item = listEditor.barItem(listID: id, fallbackTitle: title) { [weak self] title in
            guard let pushed else { return }
            self?.openListMembers(listID: id, title: title, from: pushed)
        }
        pushed = openFeed(.list(id: id), as: .userTab(.list(id: id)), texts: .list(title: title), barItems: [item], from: source)
    }

    /// 設定の画面が1枚でも出ている間は、タイムラインが設定の変更で再描画するのを溜め、すべて閉じたときにまとめて再描画させる。
    /// 設定の画面ごとに、出たときと消えたときに1回ずつ呼ぶ。
    func settingsShownChanged(_ isShown: Bool) {
        shownSettingsCount = max(shownSettingsCount + (isShown ? 1 : -1), 0)
        for timeline in timelines.allObjects {
            timeline.holdsSettingsChanges = shownSettingsCount > 0
        }
        scheduled.viewController.listStyle.holdsChanges = shownSettingsCount > 0
        for list in pushedScheduled {
            list.viewController.listStyle.holdsChanges = shownSettingsCount > 0
        }
    }

    /// モーダルビューを閉じてホームのタブのタイムラインを出し、その本物のタイムラインの上に、アプリ内のSafariの高さを選ぶシートを出す。
    /// 選んだ高さの段にシートを置くので、シートの上にホームがどのくらい見えるかを、実物のまま見比べられる。
    /// ホームにプッシュした画面（スレッドやプロフィール）は閉じてタイムラインまで戻す。プッシュした画面の上では、タイムラインがどのくらい見えるかを比べられないため。
    /// ホームのタブを無効にしていれば、選んでいるタブのタイムラインの上に出す。
    /// - Parameter page: 閉じたときに開き直す設定の画面。nilなら開き直さない。
    private func showInAppBrowserHeight(returningTo page: SettingsPage?) {
        let fromSettings = inAppBrowserHeightSettings
        inAppBrowserHeightSettings = nil
        closeScreensForDestination { [weak self] in
            guard let self, let window = rootViewController.viewIfLoaded?.window else { return }
            tabs.show(.home)
            tabs.selectedNavigation?.popToRootViewController(animated: false)
            // URLで直接開いたときは、設定のトップの分類と同じく、開いているアカウントが使っているプリセットを変える。
            installPresetCreatedNotice()
            presentInAppBrowserHeightSheet(settings: fromSettings ?? settings, window: window, returningTo: page)
        }
    }

    /// 組み込みのプリセットを使っているときに値を変えて、プリセットを作って切り替えたら、チップで知らせる（docs/preset.md）。
    private func installPresetCreatedNotice() {
        settings.onPresetCreated = { [weak self] id in
            guard let self, let name = settings.store.library.name(of: id) else { return }
            notices.showTransient(SettingsTexts.Presets.createdNotice(name: name), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
        }
    }

    /// - Parameter settings: 高さを書くプリセットの設定。閉じて設定の画面に戻るときも、このプリセットを変え続ける。
    private func presentInAppBrowserHeightSheet(settings: AppSettings, window: UIWindow, returningTo page: SettingsPage?) {
        let sheet = InAppBrowserHeightSheet(settings: settings, window: window) { [weak self] in
            // 上にアプリ内のSafariを重ねていれば一緒に閉じるので、閉じたことが届くよう、まとめて閉じる経路を通す。
            self?.rootViewController.dismissPresentedScreens(animated: true) {
                guard let self, let page else { return }
                self.settingsReturnTarget = settings === self.settings ? nil : settings
                self.open(.settings(page))
            }
        }
        // アプリ内のSafariと同じく、覆う高さをタイムラインの下の余白と見えた投稿の判定に使わせる。
        sheet.onObscuredHeightChange = { [weak self] height in
            self?.heightPickerObscuredHeight = height
            self?.applyObscuredBottomHeight()
        }
        rootViewController.present(sheet, as: .screen(.inAppBrowserHeight(returningTo: page)), animated: true)
    }

    /// タブの並びの画面で、リストを作る、消す。
    var settingsTabSourceActions: SettingsTabSourceActions {
        SettingsTabSourceActions { [weak self] in
            self?.listEditor.presentCreate()
        } deleteList: { [weak self] id, title in
            self?.listEditor.confirmDelete(listID: id, title: title)
        }
    }

    /// ミュートかブロックしている相手を、投稿と通知のタイムラインから除く。どちらでもなくなったら、また足すようにする。
    private func excludeInLists(_ relationship: Relationship) {
        // 引用元はタイムラインから除かず、届いたときからミュートかブロックしていたのと同じく、選択して開くまで隠す。
        let concealedAs: Quote.State? = relationship.blocking ? .blockedAccount : relationship.muting ? .mutedAccount : nil
        session.statuses.changeQuoteSources(.account(relationship.id)) { $0.setAccount(relationship.id, concealedAs: concealedAs) }
        // ユーザーのハッシュタグのタイムラインは、その人の投稿だけを並べるため、プロフィール画面のタイムラインと同じく除かない。
        for feed in feeds where !feed.feed.isAccountHashtag {
            feed.setAccount(relationship.id, excluded: relationship.blocking || relationship.muting)
        }
        notifications.setAccount(relationship.id, excluded: relationship.blocking || (relationship.muting && relationship.mutingNotifications))
        for list in savedLists {
            list.setAccount(relationship.id, excluded: relationship.blocking || relationship.muting)
        }
        if relationship.blocking || relationship.muting {
            searches.excludeAccount(relationship.id)
        }
    }

    /// 期間を決めたミュートは、期限が来たら関係を再読み込みし、ミュートが明けていれば、タイムラインから除くのをやめる。
    /// 再読み込みするのは、その間にブロックしたり、期間を選び直したりしていることがあるため。読めなければ、起動し直すまで除いたままにする。
    /// Mastodonは期限の時刻に予約したジョブ（`DeleteMuteWorker`）でミュートを消すため、ちょうどの時刻ではまだ残っていることがある。1分おいてから読む。
    private func includeAfterMuteExpires(_ accountID: String, duration: Duration) {
        let relationships = profiles.relationships
        tasks.run(key: "muteExpiry:account:\(accountID)", .replacing, .display) { [weak self, clock] in
            do {
                try await clock.sleep(for: duration + .seconds(60))
                // キャッシュしている関係も新しくし、次に開くメニューでミュートが明けたことを出す。
                relationships.reload([accountID], purpose: .display)
                guard let relationship = try await relationships.relationship(accountID), !relationship.muting else { return }
                self?.excludeInLists(relationship)
            } catch is CancellationError {
                // セッションを止めたか、同じ相手をミュートし直した。
            } catch {
                self?.logger.error("relationship reload after mute expired failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    /// 書きかけの投稿欄で`start`を始める。そのまま始めるか、聞いてから始めるか、始められないと知らせるかは、`Confirmation.starting`が決める。
    /// 返信、引用、編集、再投稿を始める入口は、どれもここを通す。
    /// - Parameters:
    ///   - account: 「別のアカウントで」で始めるときの、そのアカウント。メニューや確認を出している間にログアウトしていれば、投稿欄に触れずに知らせる。
    ///   - original: `account`で始めるときの、今のアカウントから見た投稿。
    private func startComposing(_ start: ComposeStart, as account: OtherAccount? = nil, original: Status? = nil, _ proceed: @escaping () -> Void) {
        guard canStart(start, as: account, original: original) else { return }
        switch Confirmation.starting(start, draft: composer.model, now: now()) {
        case .proceed:
            proceed()
        case .refuse(let text):
            presentRefusal(text)
        case .waitUntilPosted:
            notices.showTransient(.startWhilePosting, duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
        case .confirm(let confirmation, let leavesCurrentWork):
            presentOnTop(UIAlertController(confirmation, preferredStyle: .alert) { [weak self] _ in
                guard let self, canStart(start, as: account, original: original) else { return }
                // 送っている間はやめず、始めもしない。送り終えれば空に戻るので、そのあと選び直してもらう。
                if leavesCurrentWork {
                    guard composer.cancelStatusEdit() else { return }
                }
                proceed()
            }, as: .transient, animated: true)
        }
    }

    /// `account`として書き始められるか。ログアウトしていれば、始められなかったことを知らせる。
    private func canStart(_ start: ComposeStart, as account: OtherAccount?, original: Status?) -> Bool {
        guard let credential = account?.credential, otherAccounts.account(id: credential.id) == nil else { return true }
        showOtherAccountFailure(title: OtherAccountTexts.title(start.failureTitle, handle: credential.handle), error: RemovedAccount(handle: credential.handle), recording: original.map { OperationStatus.Subject($0) })
        return false
    }

    /// 自分が引用できるかが分かっていれば、すぐ引用を始める。公開とハッシュタグのストリーミングで届いた投稿は、
    /// ログインしていない人向けの形で届き、引用できるかが分からないので、再読み込みして確かめてから始める。
    /// 読めなかったら、編集を始められなかったときと同じく、チップの列に出す。
    private func startQuoting(_ status: Status) {
        let quotes = session.capabilities.quotes
        guard quotes.availability(of: status, myAccountID: credential.accountID) == .unverified else {
            beginQuoting(status)
            return
        }
        let client = client
        let target = status.displayed
        let slowFetch = slowFetch
        tasks.run(.action) { [weak self] in
            do {
                let refetched = try await slowFetch.track { try await client.status(target.id) }
                guard let self else { return }
                switch quotes.availability(of: refetched, myAccountID: credential.accountID) {
                case .automatic, .manual:
                    beginQuoting(status)
                case .denied(followersOnly: true):
                    presentRefusal(.quoteDenied(followersOnly: true))
                case .denied(followersOnly: false), .unverified, nil:
                    presentRefusal(.quoteDenied(followersOnly: false))
                }
            } catch {
                guard let self else { return }
                let title = SessionTexts.Failure.startQuote
                logger.error("quote check failed: \(SciaLog.describe(error), privacy: .public)")
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: title, reason: reason, subject: OperationStatus.Subject(status))
                showFailureNotice(.interactionFailure(title: title) { [weak self] in
                    self?.presentAlert(title: title, reason: reason)
                })
            }
        }
    }

    /// 編集や再投稿の途中ならやめてよいかを、下書きに添付か投票があれば外してよいかを、聞いてから引用を始める。
    private func beginQuoting(_ status: Status) {
        startComposing(.quote(switchesAccount: false)) { [weak self] in self?.composer.quote(status) }
    }

    /// 編集の元にする本文をサーバーから取得し、取得できたら投稿欄で編集を始める。同じ投稿を編集している途中なら、再読み込みせずに投稿欄を開く。
    /// 読めなかったら、お気に入りの失敗と同じく、チップの列に出す。
    /// - Parameters:
    ///   - account: 投稿を書いたほかのアカウント。今のアカウントならnil。そのアカウントのサーバーから本文を読み、投稿するアカウントをそのアカウントにして編集する。
    ///     失敗は、このセッションのログインし直しの案内につなげず、どのアカウントで失敗したかを添えて知らせる。
    ///   - original: `account`で編集するときの、今のアカウントから見た投稿。`status`のIDは`account`のサーバーのものなので、失敗はこちらで残す。
    private func startEditing(_ status: Status, as account: OtherAccount? = nil, original: Status? = nil) {
        let target = status.displayed
        if composer.model.editedStatus?.id == target.id, composer.model.otherAccount?.id == account?.credential.id {
            composer.beginEditing()
            return
        }
        let client = account.map(otherAccounts.client) ?? client
        let slowFetch = slowFetch
        tasks.run(.action) { [weak self] in
            do {
                let source = try await slowFetch.track { try await client.statusSource(target.id) }
                self?.confirmEditing(target, source: source, as: account, original: original)
            } catch {
                guard let self else { return }
                logger.error("edit source failed: \(SciaLog.describe(error), privacy: .public)")
                if let account {
                    showOtherAccountFailure(title: OtherAccountTexts.title(SessionTexts.Failure.startEditing, handle: account.credential.handle), error: error, recording: OperationStatus.Subject(original ?? status))
                    return
                }
                let title = SessionTexts.Failure.startEditing
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: title, reason: reason, subject: OperationStatus.Subject(status))
                showFailureNotice(.interactionFailure(title: title) { [weak self] in
                    self?.presentAlert(title: title, reason: reason)
                })
            }
        }
    }

    /// 再投稿の元にする本文をサーバーから取得し、取得できたら、送ると元の投稿を削除することを確かめてから、投稿欄で再投稿を始める。
    /// 同じ投稿を再投稿している途中なら、再読み込みせずに投稿欄を開く。読めなかったら、編集と同じく、チップの列に出す。
    /// - Parameters:
    ///   - account: 投稿を書いたほかのアカウント。今のアカウントならnil。`startEditing`と同じく、そのアカウントとして再投稿する。
    ///   - original: `account`で再投稿するときの、今のアカウントから見た投稿。
    private func startRedrafting(_ status: Status, as account: OtherAccount? = nil, original: Status? = nil) {
        let target = status.displayed
        if composer.model.redraft?.status.id == target.id, composer.model.otherAccount?.id == account?.credential.id {
            composer.beginEditing()
            return
        }
        let client = account.map(otherAccounts.client) ?? client
        let defaults = account.map(otherAccounts.composeDefaults(of:))
        let slowFetch = slowFetch
        tasks.run(.action) { [weak self] in
            do {
                // 投票の締め切りを、そのアカウントのサーバーで選べるものにするため、上限を読んでから始める。読めなければ、読む前の上限で決める。
                let (source, loadedConfiguration) = try await slowFetch.track {
                    (try await client.statusSource(target.id), await defaults?().configuration)
                }
                let configuration = Self.composeConfiguration(loadedConfiguration)
                self?.confirmRedrafting(target, source: source, as: account, configuration: configuration, original: original)
            } catch {
                guard let self else { return }
                logger.error("redraft source failed: \(SciaLog.describe(error), privacy: .public)")
                if let account {
                    showOtherAccountFailure(title: OtherAccountTexts.title(SessionTexts.Failure.startRedrafting, handle: account.credential.handle), error: error, recording: OperationStatus.Subject(original ?? status))
                    return
                }
                let title = SessionTexts.Failure.startRedrafting
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: title, reason: reason, subject: OperationStatus.Subject(status))
                showFailureNotice(.interactionFailure(title: title) { [weak self] in
                    self?.presentAlert(title: title, reason: reason)
                })
            }
        }
    }

    /// 本文を読んでから聞く。先に聞くと、読んでいる間に書いたものを、聞かずに捨ててしまうため。
    /// - Parameter account: 投稿を書いたほかのアカウント。今のアカウントならnil。
    /// - Parameter configuration: `account`のサーバーの上限。
    /// - Parameter original: `account`で再投稿するときの、今のアカウントから見た投稿。
    private func confirmRedrafting(_ status: Status, source: StatusSource, as account: OtherAccount? = nil, configuration: InstanceConfiguration? = nil, original: Status? = nil) {
        startComposing(.redraft(status, actor: account?.actor), as: account, original: original) { [weak self] in
            guard let self else { return }
            composer.redraft(status, source: source, as: account.map(composeAccount(for:)), configuration: configuration)
        }
    }

    /// 投稿欄から今のアカウントで送れた結果を、ストリーミングのイベントを待たずに一覧へ反映する。何をどこへ反映するかは`SessionStatuses.reflect(_:usingTagsIn:)`にある。
    private func didSubmit(_ submitted: SubmittedDraft) {
        session.statuses.reflect(submitted, usingTagsIn: composer.completion)
        if case .scheduled(let scheduled) = submitted {
            showScheduledNotice(scheduled)
        }
    }

    // MARK: - 予約投稿

    /// 予約できた。予約はタイムラインに何も出ず、うまくいったことが画面の変化で見えないため、チップで知らせる。選択すると予約投稿の画面を開く。
    private func showScheduledNotice(_ status: ScheduledStatus) {
        let title = SessionTexts.scheduled(at: ScheduleDateText.shortTitle(for: status.scheduledAt, now: now(), calendar: .autoupdatingCurrent))
        let notice = Notice(id: "compose.scheduled", kind: .success, title: title, action: .disclosure(hint: SessionTexts.scheduledHint) { [weak self] in
            self?.open(.scheduled)
        })
        notices.showTransient(notice, duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
    }

    /// 予約投稿の画面を開く。タブに並べていればそのタブを開き、無効にしていれば、ブックマークなどと同じく選んでいるタブにプッシュする。
    private func showScheduledStatuses() {
        guard !showTabIfEnabled(.scheduled), let navigation = tabs.selectedNavigation else { return }
        pushedScheduled.removeAll { $0.viewController.navigationController == nil }
        // いちばん上に出ていれば、重ねてプッシュしない。
        guard !pushedScheduled.contains(where: { $0.viewController === navigation.topViewController }) else { return }
        let list = ScheduledStatusesController(client: client, tasks: tasks.child(), settings: settings, myAccount: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await myAccount()
        })
        list.viewController.mediaTransfers = mediaTransfers
        list.viewController.notices = notices
        list.viewController.onOpenURL = { [weak self] url, browser in self?.open(url, in: browser) }
        list.onRewrite = { [weak self] status in self?.confirmRewriting(status) }
        session.statuses.register(list.model)
        pushedScheduled.append(list)
        list.viewController.listStyle.holdsChanges = shownSettingsCount > 0
        navigation.push(list.viewController, as: .scheduled)
    }

    /// 書きかけの下書きがあれば捨ててよいかを聞いてから、予約した投稿の再投稿を始める。
    private func confirmRewriting(_ status: ScheduledStatus) {
        startComposing(.rewrite) { [weak self] in self?.composer.rewrite(status) }
    }

    /// 予約の再投稿を送れたので、元の予約を取り消す。取り消せなければ、両方投稿されないよう知らせて予約投稿の画面を開く。
    /// もう投稿されていたら（404）、取り消すものはないので何もしない。
    /// - Parameter other: 予約を再投稿したのが、このウィンドウのほかのアカウントのとき、そのアカウントのクライアント。このアカウントの予約投稿の一覧は変えない。
    private func cancelRewrittenSchedule(_ id: ScheduledStatus.ID, as other: MastodonClient? = nil) {
        logger.info("rewritten schedule cancel start")
        // 予約の再投稿を送ってすぐバックグラウンドへ移っても、取り消し終えるまでアプリを止めないよう頼む。取り消せないまま元の予約が投稿されないようにするため。
        let endBackgroundTime = BackgroundTime.request("cancel rewritten schedule")
        let client = other ?? client
        let task = tasks.run(.action) { [weak self, client] in
            defer { endBackgroundTime() }
            do {
                try await client.cancelScheduledStatus(id)
            } catch let error as MastodonAPIError where error.statusCode == 404 {
                self?.logger.info("rewritten schedule already gone")
            } catch {
                guard let self, !(error is CancellationError) else { return }
                logger.error("rewritten schedule cancel failed: \(SciaLog.describe(error), privacy: .public)")
                let reason = ErrorPresentation(error).leading(SessionTexts.RewrittenSchedule.reasonLead)
                let openList = UIAlertAction(title: SessionTexts.RewrittenSchedule.openScheduled, style: .default) { [weak self] _ in self?.open(.scheduled) }
                presentOnTop(UIAlertController.failure(title: SessionTexts.RewrittenSchedule.cancelFailure, reason: reason, actions: [openList], cancelTitle: SessionTexts.RewrittenSchedule.close), as: .transient, animated: true)
                return
            }
            self?.logger.info("rewritten schedule cancel done")
            guard other == nil else { return }
            self?.scheduled.didCancel(id)
            for list in self?.pushedScheduled ?? [] {
                list.didCancel(id)
            }
        }
        if task == nil {
            endBackgroundTime()
        }
    }

    /// 書きかけの下書きがあれば捨ててよいかを、投票の付いた投稿なら締め切りがずれることを、聞いてから編集を始める。どちらもなければすぐ始める。
    /// 本文を読んでから聞く。先に聞くと、読んでいる間に書いたものを、聞かずに捨ててしまうため。
    /// - Parameter account: 投稿を書いたほかのアカウント。今のアカウントならnil。
    /// - Parameter original: `account`で編集するときの、今のアカウントから見た投稿。
    private func confirmEditing(_ status: Status, source: StatusSource, as account: OtherAccount? = nil, original: Status? = nil) {
        startComposing(.edit(status, actor: account?.actor), as: account, original: original) { [weak self] in
            guard let self else { return }
            // 聞いている間に締め切りが近づいたら、投票なしで送って投票を消さないよう、編集を始めない。
            if let obstacle = status.editObstacle(now: now()) {
                presentRefusal(.cannotEdit(obstacle))
            } else {
                composer.edit(status, source: source, as: account.map(composeAccount(for:)))
            }
        }
    }

    /// 削除は元に戻せないので、確かめてから送る。
    /// 引用できる人を変える。変えられたらチップで知らせ、失敗はもう一度選択すれば済むので、お気に入りの失敗と同じくチップの列に出す。
    private func setQuotePolicy(_ policy: QuotePolicy, of status: Status) {
        UserAction.setQuotePolicy.record()
        quoteControl.setPolicy(policy, of: status) { [weak self] error in
            guard let self else { return }
            guard let error else {
                showToggledNotice(SessionTexts.quotePolicyChanged(to: policy.title))
                return
            }
            await showQuoteFailure(title: SessionTexts.quotePolicyFailure, error: error, status: status)
        }
    }

    /// 引用の取り消しは元に戻せないので、確かめてから送る。
    private func confirmRevokingQuote(by quoting: Status) {
        presentOnTop(UIAlertController(Confirmation.revokingQuote(by: quoting.displayed.account.acct), preferredStyle: .alert) { [weak self] _ in
            self?.revokeQuote(by: quoting)
        }, as: .transient, animated: true)
    }

    private func revokeQuote(by quoting: Status) {
        UserAction.revokeQuote.record()
        quoteControl.revoke(quoting) { [weak self] error in
            guard let self else { return }
            guard let error else {
                showToggledNotice(SessionTexts.quoteRevoked)
                return
            }
            await showQuoteFailure(title: SessionTexts.quoteRevokeFailure, error: error, status: quoting)
        }
    }

    private func showQuoteFailure(title: String, error: any Error, status: Status) async {
        logger.error("quote control failed: \(SciaLog.describe(error), privacy: .public)")
        let reason = await failureReason(for: error)
        operationStatus.recordFailure(title: title, reason: reason, subject: OperationStatus.Subject(status))
        showFailureNotice(.interactionFailure(title: title) { [weak self] in
            self?.presentAlert(title: title, reason: reason)
        })
    }

    private func confirmDeleting(_ status: Status) {
        presentOnTop(UIAlertController(Confirmation.deleting, preferredStyle: .alert) { [weak self] _ in
            self?.delete(status)
        }, as: .transient, animated: true)
    }

    /// 消えたらどの一覧からも除き、編集か削除して再投稿している投稿なら、それもやめる（`StatusDeletion`）。
    /// 失敗はもう一度選択すれば済むので、お気に入りの失敗と同じく、チップの列に出す。
    private func delete(_ status: Status) {
        UserAction.deleteStatus.record()
        deletion.delete(status) { [weak self] error in
            guard let self else { return }
            let title = OtherAccountTexts.deleteFailure
            logger.error("delete failed: \(SciaLog.describe(error), privacy: .public)")
            let reason = await failureReason(for: error)
            operationStatus.recordFailure(title: title, reason: reason, subject: OperationStatus.Subject(status))
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
    }

    /// 承認か却下が済んだら、サーバーと同じく、そのユーザーからのリクエストの通知を通知のタイムラインから除く。
    /// 404は、承認を待っているリクエストがもうないこと（相手が取り消した、ほかの端末で片づけたなど）なので、済んだときと同じく除く。
    /// 失敗はもう一度選択すれば済むので、お気に入りの失敗と同じく、チップの列に出す。
    private func answerFollowRequest(_ decision: FollowRequestDecision, to request: MastodonNotification) {
        let account = request.account
        let client = client
        tasks.run(.action) { [weak self] in
            do {
                switch decision {
                case .authorize: _ = try await client.authorizeFollowRequest(from: account.id)
                case .reject: _ = try await client.rejectFollowRequest(from: account.id)
                }
                self?.notifications.removeFollowRequests(answering: request)
            } catch let error as MastodonAPIError where error.statusCode == 404 {
                guard let self else { return }
                logger.info("follow request \(String(describing: decision), privacy: .public) not found")
                notifications.removeFollowRequests(answering: request)
            } catch {
                guard let self else { return }
                let title = decision.failureTitle
                logger.error("follow request \(String(describing: decision), privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: title, reason: reason)
                showFailureNotice(.interactionFailure(title: title) { [weak self] in
                    self?.presentAlert(title: title, reason: reason)
                })
            }
        }
    }

    /// 通知を削除し、済んだら通知のタイムラインから除く。404は、通知がもうないこと（ほかの端末で削除したなど）なので、済んだときと同じく除く。
    /// 失敗はもう一度選択すれば済むので、お気に入りの失敗と同じく、チップの列に出す。
    private func dismissNotification(_ notification: MastodonNotification) {
        UserAction.dismissNotification.record()
        let client = client
        tasks.run(.action) { [weak self] in
            do {
                try await client.dismissNotificationGroup(notification.groupKey)
                self?.notifications.removeNotification(notification)
            } catch let error as MastodonAPIError where error.statusCode == 404 {
                guard let self else { return }
                logger.info("dismissed notification not found")
                notifications.removeNotification(notification)
            } catch {
                guard let self else { return }
                let title = SessionTexts.Failure.dismissNotification
                logger.error("dismiss notification failed: \(SciaLog.describe(error), privacy: .public)")
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: title, reason: reason)
                showFailureNotice(.interactionFailure(title: title) { [weak self] in
                    self?.presentAlert(title: title, reason: reason)
                })
            }
        }
    }

    private static let linkTitleActivityID = "compose.linkTitle"

    /// 投稿欄でタイトルを読んでいる間は、読んでいるURLの上にきらめきを流すほか、「操作の状況」の進行中にも並べる。
    private func linkTitleActivityDidChange() {
        if composer.isLoadingLinkTitle {
            operationStatus.update(OperationStatus.Activity(id: Self.linkTitleActivityID, title: SessionTexts.linkTitleLoading))
        } else {
            operationStatus.end(Self.linkTitleActivityID)
        }
    }

    /// 失敗を「操作の状況」に残し、数秒で消えるチップで知らせる。
    private func linkTitleDidFail(_ failure: LinkTitleFailure) {
        linkTitleActivityDidChange()
        let reason = switch failure {
        case .unreadable(let error as URLError): ErrorPresentation(error)
        case .unreadable(let error as HTTPStatusError): ErrorPresentation(message: SessionTexts.linkPageUnreadable, code: "HTTP \(error.statusCode)")
        case .unreadable: ErrorPresentation(message: SessionTexts.linkPageUnreadable, code: nil)
        case .noTitle: ErrorPresentation(message: SessionTexts.linkPageNoTitle, code: nil)
        }
        operationStatus.recordFailure(title: failure.title, reason: reason)
        notices.showTransient(duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration)) { [weak self] _ in
            .linkTitleFailed(failure) { self?.presentAlert(title: failure.title, reason: reason) }
        }
    }

    /// 「別のアカウントで」の操作の失敗を、チップの列に数秒出す。選択すると理由が出る。
    /// 理由は今のアカウントの失敗と同じく`ErrorPresentation`で決め、そのアカウントがログアウトされていれば、そのアカウントでログインし直すボタンが付く。
    /// 今のアカウントの再ログインのバナーは、このセッションのアカウントのトークンが無効なときだけのものなので、出さない。
    /// - Parameter subject: 「最近の失敗」に残すときの対象。nilなら残さない。
    private func showOtherAccountFailure(title: String, error: any Error, recording subject: OperationStatus.Subject? = nil) {
        let reason = ErrorPresentation(error)
        if let subject {
            operationStatus.recordFailure(title: title, reason: reason, subject: subject)
        }
        showFailureNotice(.interactionFailure(title: title) { [weak self] in
            self?.presentAlert(title: title, reason: reason)
        })
    }

    /// もう一度選択すれば済む失敗を、チップの列に数秒出す。選択すると理由が出る。
    private func showFailureNotice(_ notice: Notice) {
        notices.showTransient(notice, duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
    }

    /// 行に見える変化がない操作（ブックマーク、会話のミュート、固定）が済んだことを知らせる。メニューを閉じると、変わったことが見えないため。
    /// お気に入りとブーストは、行の光の動きで分かるのでチップを出さない。決まりはdocs/object-actions.mdの「結果のチップ」にある。
    private func showToggledNotice(_ title: String) {
        notices.showTransient(Notice(id: "status.toggled", kind: .success, title: title), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
    }

    /// もう一度選択すれば済む失敗なので、操作を止めるアラートにせず、チップの列に数秒で消えるチップを出し、選択すると理由を出す。
    /// 消えたあとも確かめられるよう、「最近の失敗」に残す。
    /// - Parameter turningOn: 今の状態によらず、その向きにする。nilなら反転する。
    /// - Parameter onSuccess: サーバーが受け付けたら呼ぶ。同じ操作の結果を待っている間に選択されて送らなかったときは呼ばない。
    /// - Parameter addsOnly: メニューで公開範囲を選んだブースト。失敗の見出しを、付けられなかったことを言う文言にする。
    private func toggle(_ action: StatusInteractions.Action, on status: Status, turningOn: Bool? = nil, reblogVisibility: ReblogVisibility = .accountDefault, addsOnly: Bool = false, onSuccess: (() -> Void)? = nil) {
        let interactions = interactions
        let failureTitle = action.failureTitle(addsOnly: addsOnly)
        tasks.run(.action) { [weak self] in
            do {
                let sent = if let turningOn {
                    try await interactions.set(action, to: turningOn, on: status, reblogVisibility: reblogVisibility)
                } else {
                    try await interactions.toggle(action, on: status, reblogVisibility: reblogVisibility)
                }
                guard sent else { return }
                onSuccess?()
            } catch {
                guard let self else { return }
                // 絵文字のリアクションは、絵文字がサーバーの中身なので、種類だけを公開扱いで残す（docs/logging.md）。
                let actionName = if case .emojiReaction = action { "emojiReaction" } else { String(describing: action) }
                logger.error("toggle \(actionName, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: failureTitle, reason: reason, subject: OperationStatus.Subject(status))
                showFailureNotice(.interactionFailure(title: failureTitle) { [weak self] in
                    self?.presentAlert(title: failureTitle, reason: reason)
                })
            }
        }
    }

    /// 「別のアカウントで」のリアクション。そのアカウントのサーバーの絵文字ピッカーを開き、選んだ絵文字でそのアカウントとしてリアクションする。
    /// 今のアカウントのタイムラインの投稿は変えないので、どのアカウントでリアクションしたかを知らせる。
    private func chooseEmojiReaction(for status: Status, as account: OtherAccount, original: Status) {
        let handle = account.credential.handle
        let picker = otherAccounts.emojiReactionPicker(for: account)
        rootViewController.withFrontmostPresented { [weak self] host in
            picker.present(from: host) { [weak self] emoji in
                self?.tasks.run(.action) { [weak self] in
                    do {
                        guard try await account.react(with: emoji, on: status) else { return }
                        self?.showToggledNotice(OtherAccountTexts.title(StatusInteractions.Action.emojiReaction(emoji).doneTitle(wasOn: false), handle: handle))
                    } catch {
                        guard let self else { return }
                        logger.error("other account emoji reaction failed: \(SciaLog.describe(error), privacy: .public)")
                        showOtherAccountFailure(title: OtherAccountTexts.title(StatusInteractions.Action.emojiReaction(emoji).failureTitle(addsOnly: true), handle: handle), error: error, recording: OperationStatus.Subject(original))
                    }
                }
            }
        }
    }

    /// 絵文字ピッカーを開き、選んだ絵文字で`status`にリアクションする。自分がすでにしている絵文字を選んだら、付けたままにする。
    func chooseEmojiReaction(for status: Status, from viewController: UIViewController) {
        guard session.supportsEmojiReactions else { return }
        emojiReactionPicker.present(from: viewController.navigationController ?? viewController) { [weak self] emoji in
            self?.toggle(.emojiReaction(emoji), on: status, turningOn: true)
        }
    }

    /// 投票の通信ハンドラー。デバッグビルドでは、ダミー投稿の投票だけ、通信せずに`DummyPolls`が答える。
    /// リアクションの画像を引くために、サーバーのカスタム絵文字のリストを読む。端末に残したリストがあれば先に使い、この起動で読んでいなければ再読み込みする。
    /// 読めなければ、画像のないリアクションはショートコードの文字のまま出る。あとでパレットや補完が読めたら、そのリストを使う。
    private func loadLocalReactionEmojis() {
        localReactionEmojiRelay.onLoad = { [weak self] emojis in
            self?.localReactionEmojis = Dictionary(emojis.map { ($0.shortcode, CustomEmoji(shortcode: $0.shortcode, url: $0.url, staticUrl: $0.staticUrl)) }) { first, _ in first }
        }
        let snapshot = customEmojis.snapshot
        if let emojis = snapshot.emojis {
            localReactionEmojiRelay.didLoad(emojis)
        }
        guard !snapshot.isFresh else { return }
        tasks.run(.display) { [completionSources] in
            _ = try? await completionSources.customEmojis()
        }
    }

    private static func pollOperations(client: MastodonClient) -> PollVoting.Operations {
        #if DEBUG
        PollVoting.Operations(
            vote: { id, choices in
                DummyPolls.isDummy(id) ? try await DummyPolls.vote(id, choices: choices) : try await client.vote(id, choices: choices)
            },
            poll: { id in
                DummyPolls.isDummy(id) ? try await DummyPolls.poll(id) : try await client.poll(id)
            }
        )
        #else
        PollVoting.Operations(client: client)
        #endif
    }

    /// 投票する。投票は取り消せないため、サーバーの結果を待ってから、すべてのタイムラインに反映する。
    /// 失敗したら、選んだ選択肢を残したまま、お気に入りの失敗と同じチップで知らせる。
    private func vote(_ choices: Set<Int>, on status: Status, from timeline: TimelineViewController) {
        guard let pollID = status.displayed.poll?.id else { return }
        UserAction.vote.record()
        let polls = polls
        let title = SessionTexts.Failure.vote
        tasks.run(.action) { [weak self, weak timeline] in
            do {
                // ほかのタイムラインから送った同じ投票の結果を待っているときは送らない。その結果は、送った側がすべてのタイムラインに反映する。
                let sent = try await polls.vote(choices, on: status)
                timeline?.finishVoting(pollID, succeeded: sent)
            } catch {
                timeline?.finishVoting(pollID, succeeded: false)
                guard let self else { return }
                logger.error("vote failed: \(SciaLog.describe(error), privacy: .public)")
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: title, reason: reason, subject: OperationStatus.Subject(status))
                showFailureNotice(.interactionFailure(title: title) { [weak self] in
                    self?.presentAlert(title: title, reason: reason)
                })
            }
        }
    }

    /// 投票の結果を再読み込みし、すべてのタイムラインに反映する。
    private func refreshPoll(of status: Status, from timeline: TimelineViewController) {
        guard let pollID = status.displayed.poll?.id else { return }
        UserAction.refreshPoll.record()
        let polls = polls
        let title = SessionTexts.Failure.refreshPoll
        tasks.run(.action) { [weak self, weak timeline] in
            do {
                try await polls.refresh(status)
                timeline?.finishRefreshingPoll(pollID)
            } catch {
                timeline?.finishRefreshingPoll(pollID)
                guard let self else { return }
                logger.error("poll refresh failed: \(SciaLog.describe(error), privacy: .public)")
                let reason = await failureReason(for: error)
                operationStatus.recordFailure(title: title, reason: reason, subject: OperationStatus.Subject(status))
                showFailureNotice(.interactionFailure(title: title) { [weak self] in
                    self?.presentAlert(title: title, reason: reason)
                })
            }
        }
    }

    private func handle(_ error: any Error, title: String) {
        guard let apiError = error as? MastodonAPIError, apiError.isUnauthorized else {
            presentAlert(title: title, reason: ErrorPresentation(error))
            return
        }
        tasks.run(.action) { [weak self] in
            guard let self else { return }
            let reason = await self.failureReason(for: error)
            self.presentAlert(title: title, reason: reason)
        }
    }

    /// 失敗の理由。401なら、ログアウトされたとして、ログインし直しの段も出す。理由にはログインし直すボタンが付く。
    private func failureReason(for error: any Error) async -> ErrorPresentation {
        if let apiError = error as? MastodonAPIError, apiError.isUnauthorized {
            authorization.reportUnauthorized()
        }
        return ErrorPresentation(error)
    }

    /// 失敗の理由を出す。ログアウトされたアカウントがあれば、そのアカウントでログインし直すボタンが付く。
    private func presentAlert(title: String, reason: ErrorPresentation) {
        presentOnTop(UIAlertController.failure(title: title, reason: reason), as: .transient, animated: true)
    }

    private func presentAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        presentOnTop(alert, as: .transient, animated: true)
    }

    private func presentRefusal(_ refusal: RefusalText) {
        presentAlert(title: refusal.title, message: refusal.message)
    }

    /// いちばん手前の画面に出す。モーダルビューを閉じている途中なら、閉じ終えてから、そのとき手前にある画面に出す。
    private func presentOnTop(_ viewController: UIViewController, as presented: Presented, animated: Bool) {
        rootViewController.presentOnFrontmost(viewController, as: presented, animated: animated)
    }

    // MARK: - 投稿

    /// ウィンドウが持つ下書きを、この画面一式のアカウントに付け替える。決まりはdocs/compose.mdの「アカウントを変えるとき」にある。
    /// 画面一式を作り直したときと、書いているほかのアカウントからログアウトしたときに呼ぶ。投稿欄は、開いていても閉じたカプセルで始める。
    func rebindDraft() {
        let model = composer.model
        let writingID = model.writingAccountID
        let writing = writingID == credential.id ? nil : composeSource(for: writingID)?.makeAccount()
        switch model.rebind(home: homeComposeAccount, writing: writing) {
        case .awaitingRetarget, .awaitingCapabilities:
            // 「投稿するアカウント」で今のアカウントを選んだときと同じく、サーバーの機能を読み、返信先か引用元を探してから替え、見つからなければ替えずに知らせる。
            chooseWritingAccount(nil)
        case .returned(let dropped?, let isReply):
            reattach(dropped, isReply: isReply)
        case .returned(nil, _), .kept, .followed, .discarded:
            break
        }
        // 前の画面一式で読み込み始めた、入れた下書きの返信先か引用元は、画面一式を閉じたときに止まっているので、再読み込みする。
        if let target = model.pendingInsertedTarget {
            loadInsertedTarget(target)
        }
    }

    /// 書いていたアカウントからログアウトして外した返信先か引用元を、このアカウントのサーバーで探して付け直す。見つからないか引用できなければ、外したことを知らせる。
    /// 探し終えるまで投稿欄は投稿させない（`ComposeModel.pendingRetarget`）。探している間に返信先を付け直すか下書きを捨てていたら、何もしない。
    private func reattach(_ target: Status, isReply: Bool) {
        let source = homeComposeSource
        writingAccountLookup.start(.action) { () -> OtherAccount.Lookup in
            // 引用できるかは、このアカウントのサーバーの引用の決まりで決めるので、読み終えてから探す。
            if !isReply { try? await source.loadCapabilities() }
            return await source.lookup(target)
        } isStillWanted: { [weak self] in
            self?.composer.model.pendingRetarget?.status.displayed.uri == target.displayed.uri
        } completion: { [weak self] result in
            guard let self, case .success(let lookup) = result else { return }
            let title = SessionTexts.Failure.droppedTarget(isReply: isReply)
            let reason: ErrorPresentation
            switch lookup {
            case .found(let found):
                if isReply || source.quoteRules().availability(of: found, myAccountID: source.credential.accountID)?.canQuote == true {
                    composer.resolvePendingRetarget(found)
                    return
                }
                reason = ErrorPresentation(message: SessionTexts.cannotQuote(username: credential.username), code: nil)
            case .notFound:
                reason = ErrorPresentation(message: SessionTexts.cannotSee(username: credential.username, isReply: isReply), code: nil)
            case .failed(let error):
                reason = ErrorPresentation(error)
            }
            composer.resolvePendingRetarget(nil)
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
    }

    /// 入れた下書きの返信先か引用元を、書いているアカウントのサーバーでIDから読み込んで付ける。読み込めないか引用できなければ、外したことを知らせる。
    /// 読み込み終えるまで投稿欄は投稿させない（`ComposeModel.pendingInsertedTarget`）。読み込んでいる間に返信先を付け替えるか下書きを捨てていたら、何もしない。
    private func loadInsertedTarget(_ target: ComposeModel<UIImage>.InsertedTarget) {
        let isReply = target.isReply
        guard let source = composeSource(for: composer.model.writingAccountID) else {
            composer.resolveInsertedTarget(nil, for: target)
            return
        }
        writingAccountLookup.start(.action) { () -> Status in
            // 引用できるかは、このアカウントのサーバーの引用の決まりで決めるので、読み終えてから読み込む。
            if !isReply { try? await source.loadCapabilities() }
            return try await source.loadStatus(target.id)
        } isStillWanted: { [weak self] in
            self?.composer.model.pendingInsertedTarget == target
        } completion: { [weak self] result in
            guard let self else { return }
            let reason: ErrorPresentation
            switch result {
            case .success(let found):
                if isReply {
                    composer.resolveInsertedTarget(found, for: target)
                    return
                }
                if source.quoteRules().availability(of: found, myAccountID: source.credential.accountID)?.canQuote == true {
                    composer.resolveInsertedTarget(found, for: target)
                    return
                }
                reason = ErrorPresentation(message: SessionTexts.cannotQuote(username: source.credential.username), code: nil)
            case .failure(let error):
                reason = ErrorPresentation(error)
            }
            composer.resolveInsertedTarget(nil, for: target)
            let title = SessionTexts.Failure.droppedTarget(isReply: isReply)
            showFailureNotice(.interactionFailure(title: title) { [weak self] in
                self?.presentAlert(title: title, reason: reason)
            })
        }
    }

    /// ログインしているアカウントが変わったら、ほかのアカウントの一覧を合わせ、書いているほかのアカウントからログアウトしていれば下書きをこのアカウントに戻す。
    /// このアカウントからのログアウトは、ウィンドウが画面一式を作り直すので、ここでは扱わない。
    private func observeAccounts() {
        guard let registry = registry() else { return }
        tasks.run(.display) { [weak self] in
            for await ids in Observations({ Set(registry.accounts.map(\.id)) }) {
                guard let self else { return }
                _ = otherAccounts.list(loadsProfiles: false)
                let writingID = composer.model.writingAccountID
                if writingID != credential.id, !ids.contains(writingID) {
                    rebindDraft()
                }
            }
        }
    }

    /// 書いているアカウントのサーバーの上限と、既定の公開範囲、閲覧注意、言語を読めたら、投稿欄に反映する。読めなかったら、次に書き始めたときに再読み込みする。
    /// 読み終える前に書いているアカウントを替えていたら、投稿欄が使わない（`ComposeModel.apply`の`accountID`）。
    private func applyComposeDefaults() {
        guard let source = composeSource(for: composer.model.writingAccountID) else { return }
        composeDefaultsTask = tasks.run(.action) { [weak self] in
            let loaded = await source.defaults()
            let preferences = loaded.preferences
            self?.composer.model.apply(
                configuration: Self.composeConfiguration(loaded.configuration),
                defaultVisibility: preferences?.defaultVisibility,
                defaultSensitive: preferences?.defaultSensitive,
                defaultLanguage: preferences.map(\.defaultLanguage),
                defaultQuotePolicy: preferences.map(\.defaultQuotePolicy),
                defaultLocalOnly: preferences?.defaultLocalOnly,
                accountID: source.id
            )
        }
    }

    func start() {
        hasStarted = true
        startCrashQuarantine()
        otherAccounts.onHashtagDone = { [weak self] account, title in
            self?.notices.showTransient(Notice(id: "hashtag.otherAccountChanged", kind: .success, title: OtherAccountTexts.title(title, handle: account.credential.handle)), duration: AppDependencies.tuning.value(of: TuningCatalog.mediaSavedChipDuration))
        }
        otherAccounts.onHashtagFailure = { [weak self] account, title, error in
            self?.showOtherAccountFailure(title: OtherAccountTexts.title(title, handle: account.credential.handle), error: error)
        }
        observeAccounts()
        let network = AppDependencies.network
        session.start { network.recoveryCount }
        // ホームのほかの読み込みは、ホームの最初の読み込みを終えてから始める。起動と同時に送ると、サーバーで順番待ちになり、ホームの応答まで遅れたため。
        // 無効にしている項目は、有効にしたときか開いたときに始める。
        if tabs.placement.location(of: .home) != .disabled {
            home.model.onInitialLoadFinished = { [weak self] in self?.startAfterHome() }
            home.start(purpose: .action)
        } else {
            startAfterHome()
        }
    }

    /// 起動したときの、ホームのほかの読み込み。
    private func startAfterHome() {
        guard !tasks.isClosed else { return }
        hasStartedAfterHome = true
        // ホームを待つ間に通知のタブを開いていれば、もう読み込んでいるので、再読み込みしない。
        if tabs.placement.location(of: .notifications) != .disabled {
            notifications.startIfNeeded()
        }
        // 通知の設定は、通知のタイムラインを読めたときにも再読み込みするが、読めなかったときや通知のタブを無効にしているときも読むよう、ここでも読む。
        notificationPolicy.reload(purpose: .display)
        loadProfileTabIcons(tabs.placement)
        // 「別のアカウントで」の行に出す、ほかのアカウントのアバター。
        otherAccounts.loadProfiles()
        // 投稿欄の「投稿するアカウント」の行に出す、このアカウント自身のアバター。
        tasks.run(.display) { [weak self] in _ = try? await self?.myAccount(purpose: .display) }
        loadTabSources()
        announcements.start()
        // サーバーのバージョン、投稿欄が使う上限と既定値、サーバーの機能を読む。注意書きを最初から開いておくかは、読めたら`onPreferencesLoad`でタイムラインに反映する。
        // 読めなければ前の値のままにし、次に投稿欄で書き始めたときに再読み込みする。
        session.loadServerInfo()
    }

    // MARK: - ログインし直し

    func reportUnauthorized() {
        session.reportUnauthorized()
    }

    /// トークンが無効になり、`session`が自動の通信を止めたら、表示中の内容とアカウントのメニューは残したまま、ログインし直しを促す。
    private func credentialsDidBecomeInvalid() {
        // どの画面にいても見えるよう、チップの列の一番上にバナーを出す。
        notices.reauthentication = NoticeCenter.Reauthentication(handle: credential.handle, isInProgress: isReauthenticating) { [weak self] in
            self?.reauthenticate()
        }
        for timeline in timelines.allObjects {
            showReauthenticationPrompt(on: timeline)
        }
    }

    /// タイムラインの再試行ボタンも、ログインし直しにする。止めた後の再試行は何も読まず、ログインし直すまで読み込めないため。
    private func showReauthenticationPrompt(on viewController: TimelineViewController) {
        viewController.onRetry = { [weak self] in self?.reauthenticate() }
        // 読み込みの途中で止めたタイムラインが、読み込み中のまま残らないようにする。
        if viewController.contentState == .loading {
            viewController.setContentState(.failed(Self.reauthenticationListMessage))
        }
        if viewController.footerState == .loading {
            viewController.setFooterState(.failed(Self.reauthenticationListMessage))
        }
    }

    private static let reauthenticationListMessage = ErrorPresentation(message: SessionTexts.reauthenticationListMessage, code: nil)

    /// 失敗の理由のボタンから、そのアカウントにログインし直す。このセッションのアカウントなら、再ログインのバナーと同じ流れにする。
    func reauthenticate(_ account: RequestAccount) {
        if account.id == credential.id {
            reauthenticate()
            return
        }
        guard let other = registry()?.accounts.first(where: { $0.id == account.id }) else {
            logger.info("reauthentication skipped: account removed")
            return
        }
        reauthenticate(other)
    }

    /// 「アカウントを管理」の画面から、そのアカウントにログインし直す。ほかの入口と同じく、ログインし直している途中なら始めずにnilを返す。
    private func reauthenticationTask(for account: Credential) -> Task<Void, Never>? {
        account.id == credential.id ? reauthenticate() : reauthenticate(account)
    }

    /// ほかのアカウントにログインし直す。続けて選択されても、同じアカウントの認可画面を二重に出さない。
    @discardableResult
    private func reauthenticate(_ other: Credential) -> Task<Void, Never>? {
        tasks.run(key: "otherAccountReauthenticate:\(other.id)", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            await onReauthenticate(self, other)
        }
    }

    @discardableResult
    private func reauthenticate() -> Task<Void, Never>? {
        guard !isReauthenticating else { return nil }
        setReauthenticating(true)
        return tasks.run(.action) { [weak self] in
            guard let self else { return }
            await onReauthenticate(self, credential)
            setReauthenticating(false)
        }
    }

    private func setReauthenticating(_ isReauthenticating: Bool) {
        self.isReauthenticating = isReauthenticating
        notices.reauthentication?.isInProgress = isReauthenticating
    }

    /// このセッションで始めた処理を全部止め、以後の結果を捨てる。ログアウト、アカウントの切り替え、ウィンドウを閉じたときなど、画面を捨てるときに呼ぶ。
    /// タイムライン、開いている画面、投稿欄の送信とアップロード、ストリーミングは、どれも所有者の子スコープで始めているので、ここで並べなくても止まる。
    func stop() {
        operationStatus.stopSaving()
        composer.stop()
        statusBarTicker.clear()
        browser.stop()
        session.close()
    }

    /// 走り終えていない処理の数。止めたあとに何も起きないことを、テストが確かめるのに使う。
    var runningTaskCount: Int { tasks.runningCount }

    /// 他のアプリから開かれたURLの画面を出す。
    func open(_ url: AppURL) {
        switch url {
        case .open(let destination):
            open(destination)
        case .share(let id, let unreadableCount):
            browser.closeFullScreen()
            rootViewController.closeScreensForSharedContent { [weak self] in
                self?.receiveSharedMedia(id: id, unreadableCount: unreadableCount)
            }
        case .compose(let text):
            browser.closeFullScreen()
            rootViewController.closeScreensForSharedContent { [weak self] in
                self?.receiveSharedText(text)
            }
        }
    }

    /// 共有拡張が作った本文（Safariのページのタイトル、URL、選んだ文の引用）で書き始める。投稿欄が空の状態でなければ、後ろに足すか、捨てて書き始めるかを聞く。
    /// タイムラインの上のモーダルビューを閉じる範囲は、`receiveSharedMedia(id:unreadableCount:)`と同じ。
    private func receiveSharedText(_ text: String) {
        logger.info("shared text received length=\(text.count, privacy: .public)")
        insertIntoComposer(StatusDraft(text: text))
    }

    /// 渡された下書きを投稿欄に入れて書き始める。投稿欄が空の状態でなければ、足すか、捨てて書き始めるかを聞く。決まりはdocs/compose.mdの「下書きを入れる」にある。
    /// - Parameter onInserted: 入れたあとに呼ぶ。
    func insertIntoComposer(_ incoming: StatusDraft, onInserted: @escaping () -> Void = {}) {
        confirmInsertion(of: incoming) { [weak self] replacing in
            guard let self else { return }
            // 聞いている間に、送り始めていることがある。
            guard composer.beginEditing(inserting: incoming, replacing: replacing) else {
                presentRefusal(.insertingWhilePosting)
                return
            }
            if let target = composer.model.pendingInsertedTarget {
                loadInsertedTarget(target)
            }
            onInserted()
        } cancel: {}
    }

    /// 下書きを投稿欄に入れる前に、投稿欄が空の状態でなければ、足すか、捨てて書き始めるかを、いちばん手前の画面で聞く。
    /// - Parameter write: 入れるときに呼ぶ。`replacing`なら、今の下書きを捨ててから入れる。
    /// - Parameter cancel: 入れないときに呼ぶ。送っている間で断ったときも呼ぶ。
    private func confirmInsertion(of incoming: StatusDraft, write: @escaping (_ replacing: Bool) -> Void, cancel: @escaping () -> Void) {
        switch Confirmation.inserting(incoming, into: composer.model) {
        case .proceed:
            write(false)
        case .refuse(let refusal):
            cancel()
            presentRefusal(refusal)
        case .confirm(let confirmation):
            presentOnTop(UIAlertController(confirmation, preferredStyle: .alert) { choice in
                switch choice {
                case .append: write(false)
                case .discardAndWrite: write(true)
                case .cancel: cancel()
                }
            }, as: .transient, animated: true)
        }
    }

    /// 共有拡張が受け取ったメディアを、投稿欄に添付して書き始める。投稿欄が空の状態でなければ、足すか、捨てて書き始めるかを聞く。
    /// タイムラインの上のモーダルビューは、呼ぶ前に閉じて、投稿欄を見せる（`closeScreensForSharedContent(completion:)`）。
    /// 閉じると失うものがある画面（`StaysForSharedContent`や、書きかけのある画面）は閉じずにその上で聞き、投稿欄はモーダルビューの下で開く。
    /// - Parameter unreadableCount: 共有拡張が受け取れなかった件数。1件も受け取れなかったときは、受け渡しのフォルダーを作らずに開かれる。
    private func receiveSharedMedia(id: UUID, unreadableCount: Int) {
        guard let inbox = SharedMediaInbox.app else {
            logger.error("shared media ignored without app group")
            return
        }
        let files: [URL]
        do {
            files = try inbox.files(id: id)
        } catch where unreadableCount > 0 {
            files = []
        } catch {
            // 同じURLを開き直したときなど、受け取ったファイルをもう消したあと。
            logger.error("shared media not found id=\(id, privacy: .public): \(SciaLog.describe(error), privacy: .public)")
            presentRefusal(.sharedMediaGone)
            return
        }
        let media = files.compactMap(LocalMediaLoader.startCopyingFile)
        logger.info("shared media received count=\(media.count, privacy: .public) of \(files.count, privacy: .public) unreadable=\(unreadableCount, privacy: .public)")
        // 選んだうちの一部が欠けたことは、添付した列を見ても分からないので知らせる。メディアでないファイルは、拡張がメディアの表現を選んで置くので、普通は届かない。
        let missingCount = unreadableCount + files.count - media.count
        if missingCount > 0 {
            notices.showTransient(.sharedMediaUnreadable(count: missingCount), duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
        }
        // 投稿欄の一時ディレクトリへコピーし終えたら、受け渡しのフォルダーから消す。コピーに失敗したものは、添付の失敗として投稿欄に出る。
        // セッションを閉じても止めない。端末の中のコピーで通信せず、途中で止めると受け渡しのフォルダーが消されずに残るため。
        // scialint:disable:next session_task_outside_scope
        Task(.withoutRequests) {
            for item in media {
                _ = try? await item.load()
            }
            inbox.remove(id: id)
        }
        guard !media.isEmpty else { return }
        // 共有されたメディアは、サーバーの上限を読み終えてから足すので（`attachSharedMedia`）、ここでは足せるかを決めるためだけに添付を並べる。
        let incoming = StatusDraft(attachments: media.map { _ in DraftAttachment() })
        confirmInsertion(of: incoming) { [weak self] replacing in
            guard let self else { return }
            // 聞いている間に送り始めていたら、捨てずに、受け取ったものを足さない。
            if replacing, !composer.discardDraft() {
                discardSharedMedia(media)
                return
            }
            attachSharedMedia(media, unattachable: RefusalText.sharedMediaUnattachable(draft:))
        } cancel: { [weak self] in
            self?.discardSharedMedia(media)
        }
    }

    /// 画面にドロップしたメディアを、読み終えてから投稿欄に足す。読めなかった項目があれば、共有と同じチップで知らせる。
    private func receiveDroppedMedia(_ drop: MediaDrop) {
        let waiting = tasks.run(.action) { [weak self] in
            let (media, missingCount) = await drop.result()
            guard let self, !Task.isCancelled else {
                for item in media {
                    item.discard()
                }
                return
            }
            logger.info("media drop: loaded count=\(media.count, privacy: .public) missing=\(missingCount, privacy: .public)")
            if missingCount > 0 {
                notices.showTransient(.sharedMediaUnreadable(count: missingCount), duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
            }
            guard !media.isEmpty else { return }
            attachSharedMedia(media, unattachable: RefusalText.droppedMediaUnattachable(draft:))
        }
        if waiting == nil {
            drop.discard()
        }
    }

    /// 書き始めて、サーバーの上限と既定の閲覧注意を読み終えてから足す。先に足すと、上限に合わせて縮めずに送り始め、既定の閲覧注意も付かないため。
    /// ペーストが読み終えるまで受け付けない（`ComposeModel.canPasteMedia`）のと同じく、読めなかったら足さない。
    /// 共有されたメディアと、画面にドロップしたメディアに使う。
    /// - Parameter unattachable: 足せなかったときに出す断り。
    private func attachSharedMedia(_ media: [PastedMedia], unattachable: @escaping @MainActor (ComposeModel<UIImage>) -> RefusalText) {
        composer.beginEditing()
        let loadingDefaults = composeDefaultsTask
        tasks.run(.action) { [weak self] in
            await loadingDefaults?.value
            guard let self else { return }
            guard composer.model.canPasteMedia else {
                discardSharedMedia(media)
                logger.error("shared media dropped posting=\(self.composer.model.isPosting, privacy: .public)")
                presentRefusal(unattachable(composer.model))
                return
            }
            composer.model.addPastedMedia(media)
        }
    }

    private func discardSharedMedia(_ media: [PastedMedia]) {
        for item in media {
            item.discard()
        }
    }

    /// acctでアカウントを探して、ホームのタブにプロフィールを開く。ホームを選んでいなければ、探し始める前にホームに切り替える。
    /// 探し終えてから切り替えると、待つ間にほかのタブへ移った人を、ホームへ戻してしまうため。
    private func openProfile(acct: String) {
        // ホームを無効にしていれば、今見ているタブに開く。
        if tabs.placement.location(of: .home) != .disabled {
            tabs.show(.home)
        }
        guard let root = tabs.selectedNavigation?.viewControllers.first else { return }
        let client = client
        let accounts = accounts
        let logger = logger
        openProfile(from: root) {
            guard let account = try await accounts.resolve(.acct(acct), search: { try await client.resolveAccount(acct) }) else {
                logger.error("profile not found acct=\(acct, privacy: .private(mask: .hash))")
                throw ProfileNotFound(acct: acct)
            }
            return account
        }
    }

    /// 外から頼まれた画面を開く。アプリのURL（`scia://`）と、これから足すショートカットは、ここを通す。
    /// モーダルビューを閉じている途中に届いたら、閉じ終えてから開く。
    func open(_ destination: AppDestination) {
        rootViewController.afterOngoingDismissal { [weak self] in self?.openAfterDismissal(destination) }
    }

    private func openAfterDismissal(_ destination: AppDestination) {
        // タブを見せる行き先は、上のモーダルビューを、書きかけのある画面も含めてすべて閉じてから開く。重ねたままでは見えず、プッシュするのもやめるため。
        // アプリ内のSafariは伏せた高さへ下げて残す。伏せたシートの上に後ろの画面が見えるため。
        // 送られた行き先は使う人の新しい操作なので、出ていた画面より優先する。並びにないか無効にしているタブは開かないので、閉じずにやめる。
        // 全画面に広げたアプリ内のSafariは、アプリのウインドウの外に重ねているので、モーダルビューがなくても閉じる。
        if destination.showsTab, rootViewController.presentedViewController != nil || browser.showsFullScreen {
            guard canShowTab(of: destination) else {
                logger.error("open tab: no enabled tab in layout")
                return
            }
            closeScreensForDestination(keepingBrowser: true) { [weak self] in self?.show(destination) }
            return
        }
        // タブを見せない行き先は、手前の画面の上に出すので、全画面のSafariの裏に隠れないよう閉じる。
        browser.closeFullScreen()
        show(destination)
    }

    /// 送られた行き先のために、上のモーダルビューをすべて閉じてから`open`を呼ぶ。
    /// 確認のアラートが出ていれば、答えを待っている途中なので、閉じずにやめる。アラートは出した側から閉じると選んだときの処理が走らず、
    /// 後始末（投稿欄がアラートを出している扱いを解くなど）がされないため。アラートごとに選ばずに閉じたときの後始末を持たせる手間をかけない。
    /// - Parameter keepingBrowser: タブの直上にアプリ内のSafariがあれば、閉じずに伏せた高さへ下げ、その上の画面だけを閉じる。伏せた高さのない画面（iPhoneの横向き）では閉じる。
    private func closeScreensForDestination(keepingBrowser: Bool = false, then open: @escaping () -> Void) {
        guard !rootViewController.isShowingAlert else {
            logger.error("open destination dropped: alert shown")
            return
        }
        browser.closeFullScreen()
        if keepingBrowser, rootViewController.presentedViewController is InAppBrowserSheet, browser.lowerToShowScreenBehind() {
            rootViewController.closeScreensAboveInAppBrowser(completion: open)
            return
        }
        rootViewController.closeAllScreens(completion: open)
    }

    /// 決まったタブに開く行き先（`.tab`、`.userTab`、保留中の通知）なら、そのタブが並びにあって有効か。ほかの行き先はtrue。
    /// 検索、ブックマーク、お気に入り、予約投稿、フォロー中のハッシュタグ、リストは、タブを無効にしていても選んでいるタブにプッシュして開くので、true。
    private func canShowTab(of destination: AppDestination) -> Bool {
        let item: TabItem?
        switch destination {
        case .tab(let tab) where tab.pushesWhenDisabled: return true
        case .tab(let tab): item = tab
        case .userTab(.list): return true
        case .userTab(let tab): item = layoutItem(for: tab)
        case .notificationRequests, .notificationRequest: item = .notifications
        default: return true
        }
        guard let item else { return false }
        return tabs.placement.location(of: item) != .disabled
    }

    /// 足したタブの行き先に合う、並びの項目。
    private func layoutItem(for tab: AppDestination.UserTab) -> TabItem? {
        for case .item(let item, _) in settings.tabLayout(for: credential.handle).elements where tab.matches(item, credential: credential) {
            return item
        }
        return nil
    }

    /// 行き先の画面を開く。タブを見せる行き先は、上のモーダルビューを閉じたあとに呼ぶ。
    private func show(_ destination: AppDestination) {
        switch destination {
        case .tab(let item):
            switch item {
            case .bookmarks: showSavedStatuses(.bookmarks)
            case .favourites: showSavedStatuses(.favourites)
            case .followedTags: showFollowedTags()
            case .scheduled: showScheduledStatuses()
            case .list(let id, let title): showList(id: id, title: title)
            default: tabs.show(item)
            }
        case .userTab(let tab):
            let item = layoutItem(for: tab)
            if case .list(let id) = tab {
                if case .list(_, let title)? = item { showList(id: id, title: title) } else { showList(id: id) }
            } else if let item {
                tabs.show(item)
            } else {
                logger.error("open tab: no matching tab in layout")
            }
        case .settings(let page):
            presentSettings(opening: page)
        case .appearanceGroup(let id):
            presentSettings(opening: .appearance, appearanceGroup: id)
        case .notificationAppearanceGroup(let id):
            presentSettings(opening: .notificationAppearance, appearanceGroup: id)
        case .quoteAppearancePage(let id):
            presentSettings(opening: .quoteAppearance, appearanceGroup: id)
        case .accountPreset(let acct):
            // ログインしていないアカウントに割り当てると、使われない割り当てが残るので開かない。
            // ハンドルは先頭の@があってもなくても読む。
            func normalized(_ handle: String) -> String { handle.trimmingPrefix("@").lowercased() }
            guard let handle = registry()?.accounts.map(\.handle).first(where: { normalized($0) == normalized(acct) }) else {
                logger.error("open account preset: not signed in")
                return
            }
            presentSettings(opening: .accountPreset, presetAccount: handle)
        case .customEmojiDisplay(let id):
            presentSettings(opening: .customEmojis, customEmoji: id)
        case .profile(let acct):
            openProfile(acct: acct)
        case .myProfile:
            if let source = tabs.selectedNavigation?.topViewController {
                openMyProfile(from: source)
            }
        case .profileEdit:
            presentProfileEditor()
        case .userDisplay(let acct):
            openUserDisplayEditor(acct: acct)
        case .thread(let statusID):
            guard let source = tabs.selectedNavigation?.topViewController else { return }
            // 選択した行の代わりに、画面のセーフエリアの上端に置いて開く。
            openThread(statusID: statusID, rowFrame: source.view.convert(source.view.safeAreaLayoutGuide.layoutFrame, to: nil), from: source)
        case .editHistory(let statusID):
            let client = client
            push("edit history", { try await client.status(statusID) }) { [weak self] status, source in
                self?.openEditHistory(of: status, filterTitles: [], from: source)
            }
        case .apiResponse(let statusID):
            openAPIResponse(statusID: statusID, from: tabs.selectedNavigation?.topViewController)
        case .crashReport(let statusID):
            presentCrashReport(statusID: statusID)
        case .accounts(let list):
            guard let source = tabs.selectedNavigation?.topViewController else { return }
            switch list {
            case .followers(let accountID):
                openAccountList(.followers(accountID: accountID ?? credential.accountID), ownerAcct: accountID == nil ? credential.username : nil, from: source)
            case .following(let accountID):
                openAccountList(.following(accountID: accountID ?? credential.accountID), ownerAcct: accountID == nil ? credential.username : nil, from: source)
            case .favourited(let statusID):
                openAccountList(.favouritedBy(statusID), from: source)
            case .reblogged(let statusID):
                openAccountList(.rebloggedBy(statusID), from: source)
            case .emojiReactioned(let statusID, let name):
                openAccountList(.emojiReactionedBy(statusID, name: name), from: source)
            case .endorsements(let accountID):
                openAccountList(.endorsements(accountID: accountID), from: source)
            case .muted:
                presentModerationList(.mutes)
            case .blocked:
                presentModerationList(.blocks)
            }
        case .hashtag(let name):
            if let source = tabs.selectedNavigation?.topViewController {
                openFeed(.hashtag(name: name), as: .hashtag(name: name), from: source)
            }
        case .accountHashtag(let acct, let name):
            push("account hashtag", resolvingAccount(acct)) { [weak self] account, source in
                self?.openAccountHashtag(name, of: account, from: source)
            }
        case .search(let query):
            showSearch(query: query)
        case .scheduled:
            showScheduledStatuses()
        case .operationStatus:
            showOperationStatus()
        case .notificationRequests:
            openNotificationRequestsInTab()
        case .notificationRequest(let id):
            guard let (controller, viewController) = openNotificationRequestsInTab() else { return }
            let client = client
            tasks.run(.action) { [weak self, weak controller, weak viewController] in
                do {
                    let request = try await client.notificationRequest(id)
                    guard let self, let controller, let viewController else { return }
                    openAccountNotifications(of: request, in: controller.model, from: viewController)
                } catch {
                    self?.logger.error("open notification request failed: \(SciaLog.describe(error), privacy: .public)")
                }
            }
        case .notificationPolicy:
            showNotificationPolicy()
        case .filters:
            showFilters()
        case .filterEditor(nil):
            presentFilterEditor(nil)
        case .filterEditor(let id?):
            let client = client
            lookUp("filter editor", {
                guard let filter = try await client.filters().first(where: { $0.id == id }) else { throw FilterNotFound() }
                return filter
            }) { [weak self] filter in
                self?.presentFilterEditor(filter)
            }
        case .domainBlocks:
            rootViewController.presentOnFrontmost(DomainBlocksView.makeSheet(model: moderation.domainBlocks) { [weak self] in self?.presentBlockDomain() }, as: .screen(.domainBlocks), animated: true)
        case .postingDefaults:
            showPostingDefaults()
        case .accountAppearance:
            rootViewController.presentOnFrontmost(AccountAppearanceView.makeSheet(model: accountAppearance, webURL: accountAppearanceWebURL), as: .screen(.accountAppearance), animated: true)
        case .quotes(let statusID):
            if let source = tabs.selectedNavigation?.topViewController {
                openQuotes(of: statusID, from: source)
            }
        case .announcements:
            showAnnouncements()
        case .account:
            rootViewController.presentAccountScreen(settings: settings, account: credential.handle, context: accountScreenContext)
        case .lists:
            rootViewController.presentAccountLists(settings: settings, account: credential.handle, context: accountScreenContext)
        case .inAppBrowserHeight(let page):
            showInAppBrowserHeight(returningTo: page)
        case .note(let acct):
            let client = client
            let resolve = resolvingAccount(acct)
            lookUp("note", {
                let account = try await resolve()
                guard let relationship = try await client.relationship(with: account.id) else { throw ProfileNotFound(acct: acct) }
                return UserRelation(accountID: account.id, acct: account.acct, relationship: relationship)
            }) { [weak self] relation in
                self?.presentNoteEditor(for: relation)
            }
        case .report(let acct):
            lookUp("report", resolvingAccount(acct)) { [weak self] account in
                self?.presentReport(accountID: account.id, acct: account.acct, statusID: nil)
            }
        case .compose(let screen):
            composer.present(screen)
        case .searchCategory(let query, let category):
            guard let input = SearchInput(query), let navigation = tabs.selectedNavigation else { return }
            navigation.push(makeSearchResults(input, scope: .only(category)), as: destination)
        case .listMembership(let acct):
            lookUp("list membership", resolvingAccount(acct)) { [weak self] account in
                self?.presentListMembership(accountID: account.id, acct: account.acct)
            }
        case .listMembers(let id):
            let client = client
            push("list members", {
                guard let list = try await client.lists().first(where: { $0.id == id }) else { throw ListNotFound() }
                return list
            }) { [weak self] list, source in
                self?.openListMembers(listID: list.id, title: list.title, from: source)
            }
        }
    }

    /// `acct`の人を探す処理。見つからなければ失敗にする。
    private func resolvingAccount(_ acct: String) -> @Sendable () async throws -> Account {
        let client = client
        let accounts = accounts
        return {
            guard let account = try await accounts.resolve(.acct(acct), search: { try await client.resolveAccount(acct) }) else { throw ProfileNotFound(acct: acct) }
            return account
        }
    }

    /// 開く画面に要るものを読んでから、`open`で開く。読めなければ、ふだんの失敗と同じく知らせる。読む間に次の画面を頼まれたら、前のものは開かない。
    private func lookUp<Value: Sendable>(_ operation: String, _ load: @escaping @Sendable () async throws -> Value, isStillWanted: @escaping @MainActor () -> Bool = { true }, open: @escaping @MainActor (Value) -> Void) {
        destinationOpening.start(.action, load, isStillWanted: isStillWanted) { [weak self] result in
            switch result {
            case .success(let value):
                open(value)
            case .failure(let error):
                self?.logger.error("open \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
                self?.handle(error, title: SessionTexts.Failure.open)
            }
        }
    }

    /// 選んでいるタブにプッシュする画面に要るものを読んでから、`open`でプッシュする。読む間にタブを移ったり別の画面を開いたりしたら、プッシュしない。スレッドを開く操作と同じ。
    private func push<Value: Sendable>(_ operation: String, _ load: @escaping @Sendable () async throws -> Value, open: @escaping @MainActor (Value, UIViewController) -> Void) {
        guard let source = tabs.selectedNavigation?.topViewController else { return }
        let anchor = PushAnchor(source)
        lookUp(operation, load, isStillWanted: { anchor.isStillShowing }) { [weak source] value in
            guard let source else { return }
            open(value, source)
        }
    }

    func enterForeground() {
        tasks.run(.display) { [weak self] in _ = await self?.session.loadUserDisplayDomain() }
        for feed in feeds {
            feed.enterForeground()
        }
        notifications.enterForeground()
        if hasStartedAfterHome {
            notificationPolicy.reload(purpose: .display)
        }
        for list in savedLists {
            list.enterForeground()
        }
        for list in [followedTagsList] + pushedFollowedTags.allObjects {
            list.enterForeground()
        }
        scheduled.enterForeground()
        for list in pushedScheduled {
            list.enterForeground()
        }
        announcements.enterForeground()
        threads.enterForeground()
        profileTabs.enterForeground()
        // ほかの端末で作ったり消したりしたリストや、フォローしたハッシュタグを、戻ったときに並びへ反映する。
        if hasStartedAfterHome {
            loadTabSources()
        }
    }

    func enterBackground() {
        statusBarTicker.clear()
        for feed in feeds {
            feed.enterBackground()
        }
        notifications.enterBackground()
        announcements.enterBackground()
        threads.enterBackground()
        profileTabs.enterBackground()
    }
}

/// リンクのメニューの「プロフィールとして開く」で、リンク先がプロフィールとして見つからなかった。プロフィールでないページのリンクでも起きる。
private struct LinkProfileNotFound: LocalizedError {
    var errorDescription: String? { SessionTexts.linkProfileNotFound }
}

private struct ListNotFound: LocalizedError {
    var errorDescription: String? { SessionTexts.listNotFound }
}

private struct FilterNotFound: LocalizedError {
    var errorDescription: String? { SessionTexts.filterNotFound }
}

/// リストとハッシュタグのタイムラインと、そのナビゲーション。使う人ごとに数が違うため、タブの並びに出たときに作る。
@MainActor
private final class ServerFeedRegistry {
    private let make: (TabItem) -> FeedTimelineController?
    private var entries: [TabItem: (controller: FeedTimelineController, navigation: ContentNavigationController)] = [:]
    /// 作ったとき。設定するまでに作ったものは、設定したときにまとめて渡す。セッションを作り終える前に、タブを組むときに作るため。
    var onCreate: ((TabItem, FeedTimelineController, ContentNavigationController) -> Void)? {
        didSet {
            for (item, entry) in entries {
                onCreate?(item, entry.controller, entry.navigation)
            }
        }
    }

    init(make: @escaping (TabItem) -> FeedTimelineController?) {
        self.make = make
    }

    var controllers: [FeedTimelineController] { entries.values.map(\.controller) }

    /// 作ってある項目のタイムライン。まだ作っていなければnil。
    func controller(for item: TabItem) -> FeedTimelineController? {
        entries[item]?.controller
    }

    /// 項目のナビゲーション。まだなければ作る。リストやハッシュタグでなければnil。
    func navigation(for item: TabItem) -> ContentNavigationController? {
        if let entry = entries[item] { return entry.navigation }
        guard let controller = make(item) else { return nil }
        let navigation = ContentNavigationController(rootViewController: controller.viewController)
        entries[item] = (controller, navigation)
        onCreate?(item, controller, navigation)
        return navigation
    }

    /// `belongs`に当てはまる項目のうち、`items`にないもの（サーバーにもうないリスト、フォローを外したハッシュタグ）のタイムラインを止めて捨て、捨てた項目を返す。
    @discardableResult
    func removeAll(where belongs: (TabItem) -> Bool, except items: Set<TabItem>) -> [TabItem] {
        var removed: [TabItem] = []
        for (item, entry) in entries where belongs(item) && !items.contains(item) {
            entry.controller.stop()
            entries[item] = nil
            removed.append(item)
        }
        return removed
    }
}

/// タブに置いたプロフィール。項目ごとに、アカウントを読むまでの画面から始めるナビゲーションを持つ。
/// 読めたら、セッションがプロフィール画面に差し替え、`setController`で渡す。プロフィール画面は、ナビゲーションの一番下の画面が生かしている。
@MainActor
private final class ProfileTabRegistry {
    private struct Entry {
        let navigation: ContentNavigationController
        /// アカウントを読む画面。プロフィール画面に差し替えたあとも、アバターを再読み込みするのに使う。
        let loading: ProfileTabLoadingViewController
        /// この項目で始めた処理の所有者。外したときに閉じ、読み込みと新着の再読み込みを止める。
        let tasks: TaskScope
        weak var controller: ProfileController?
    }

    private let make: (TabItem) -> (ProfileTabLoadingViewController, TaskScope)?
    private var entries: [TabItem: Entry] = [:]
    /// 作ったとき。設定するまでに作ったものは、設定したときにまとめて渡す。セッションを作り終える前に、タブを組むときに作るため。
    var onCreate: ((TabItem, ProfileTabLoadingViewController, ContentNavigationController) -> Void)? {
        didSet {
            for (item, entry) in entries {
                onCreate?(item, entry.loading, entry.navigation)
            }
        }
    }

    init(make: @escaping (TabItem) -> (ProfileTabLoadingViewController, TaskScope)?) {
        self.make = make
    }

    /// 項目のナビゲーション。まだなければ作る。プロフィールでなければnil。
    func navigation(for item: TabItem) -> ContentNavigationController? {
        if let entry = entries[item] { return entry.navigation }
        guard let (loading, tasks) = make(item) else { return nil }
        let navigation = ContentNavigationController(rootViewController: loading)
        entries[item] = Entry(navigation: navigation, loading: loading, tasks: tasks)
        onCreate?(item, loading, navigation)
        return navigation
    }

    func tasks(for item: TabItem) -> TaskScope? {
        entries[item]?.tasks
    }

    func loading(for item: TabItem) -> ProfileTabLoadingViewController? {
        entries[item]?.loading
    }

    /// アカウントを読めて作ったプロフィール画面を渡す。読んでいる間にバックグラウンドへ入っていたら、そのことを伝える。
    func setController(_ controller: ProfileController, for item: TabItem) {
        entries[item]?.controller = controller
        if !isInForeground {
            controller.enterBackground()
        }
    }

    /// アカウントを読んでいる間に変わっても、作ったプロフィール画面に伝えられるよう保持しておく。
    private var isInForeground = true

    func enterForeground() {
        isInForeground = true
        for entry in entries.values {
            entry.controller?.enterForeground()
        }
    }

    func enterBackground() {
        isInForeground = false
        for entry in entries.values {
            entry.controller?.enterBackground()
        }
    }

    /// `items`にない項目（「タブから外す」で外したもの）の処理を止めて捨て、捨てた項目を返す。
    @discardableResult
    func removeAll(except items: Set<TabItem>) -> [TabItem] {
        var removed: [TabItem] = []
        for (item, entry) in entries where !items.contains(item) {
            entry.tasks.close()
            entries[item] = nil
            removed.append(item)
        }
        return removed
    }
}

/// 開いたタイムラインにプッシュしたハッシュタグのタイムラインを弱く持つ。タイムラインは、プッシュした画面が生かしている。
@MainActor
private final class PushedFeedRegistry {
    private struct Entry {
        weak var controller: FeedTimelineController?
    }

    private var entries: [Entry] = []

    func add(_ controller: FeedTimelineController) {
        entries.removeAll { $0.controller == nil }
        entries.append(Entry(controller: controller))
    }

    var controllers: [FeedTimelineController] {
        entries.removeAll { $0.controller == nil }
        return entries.compactMap(\.controller)
    }

}

/// 開いている検索の結果。投稿への操作の結果を、開いているものすべてに反映する。閉じたものは自然に消える。
@MainActor
private final class SearchRegistry {
    private struct Entry {
        weak var model: SearchModel?
    }

    private var entries: [Entry] = []

    func add(_ model: SearchModel) {
        entries.removeAll { $0.model == nil }
        entries.append(Entry(model: model))
    }

    private var models: [SearchModel] {
        entries.removeAll { $0.model == nil }
        return entries.compactMap(\.model)
    }

    func excludeAccount(_ id: String) {
        for model in models {
            model.excludeAccount(id)
        }
    }
}

/// 開いているスレッドの画面を弱く持つ。
@MainActor
private final class ThreadRegistry {
    private struct Entry {
        weak var controller: ThreadController?
    }

    private var entries: [Entry] = []

    func add(_ controller: ThreadController) {
        entries.removeAll { $0.controller == nil }
        entries.append(Entry(controller: controller))
    }

    private var controllers: [ThreadController] {
        entries.removeAll { $0.controller == nil }
        return entries.compactMap(\.controller)
    }

    func enterForeground() {
        for controller in controllers {
            controller.enterForeground()
        }
    }

    func enterBackground() {
        for controller in controllers {
            controller.enterBackground()
        }
    }
}

/// 初期化の途中で作る処理から、初期化を終えたセッションを呼ぶための入れ物。
@MainActor
private final class SessionReference {
    weak var session: SessionController?
}

/// 開いているプロフィール画面を弱く持つ。
@MainActor
private final class ProfileRegistry {
    private struct Entry {
        weak var controller: ProfileController?
    }

    private var entries: [Entry] = []
    /// 読んだ関係のキャッシュ。開き直したプロフィールで前に読んだ関係から始め、ユーザーのメニューの関係の項目をその場で組むのに使う。
    let relationships: RelationshipCache

    init(relationships: RelationshipCache) {
        self.relationships = relationships
    }

    func add(_ controller: ProfileController) {
        entries.removeAll { $0.controller == nil }
        entries.append(Entry(controller: controller))
    }

    /// ユーザーのメニューで変えた関係を、開いている相手のプロフィールに反映してキャッシュする。
    /// - Parameter reloadsAccount: フォローを変えた。フォローのAPIは関係だけを返し、フォロワー数は古いままなので、アカウントを再読み込みする。
    func apply(_ relationship: Relationship, reloadsAccount: Bool) {
        relationships[relationship.id] = relationship
        entries.removeAll { $0.controller == nil }
        for entry in entries where entry.controller?.accountID == relationship.id {
            entry.controller?.apply(relationship, reloadsAccount: reloadsAccount)
        }
    }

    /// 開いているプロフィールのうち、`domain`の人のアカウントのID。
    func accountIDs(onDomain domain: String) -> [String] {
        entries.removeAll { $0.controller == nil }
        return entries.compactMap(\.controller).filter { UserHandle.domain(ofAcct: $0.acct).map { UserHandle.mayBeSameDomain($0, domain) } ?? false }.map(\.accountID)
    }

    /// 編集して保存した自分のプロフィールを、開いている自分のプロフィールに反映する。
    func apply(edited account: Account) {
        entries.removeAll { $0.controller == nil }
        for entry in entries where entry.controller?.accountID == account.id {
            entry.controller?.apply(edited: account)
        }
    }

    /// `accountID`のプロフィールを開いていれば、固定された投稿を再読み込みする。
    func reloadPinned(of accountID: String) {
        entries.removeAll { $0.controller == nil }
        for entry in entries where entry.controller?.accountID == accountID {
            entry.controller?.reloadPinned()
        }
    }

    /// `accountID`のプロフィールを開いていれば、注目のハッシュタグと紹介しているユーザーを再読み込みする。
    func reloadFeatured(of accountID: String) {
        entries.removeAll { $0.controller == nil }
        for entry in entries where entry.controller?.accountID == accountID {
            entry.controller?.reloadFeatured()
        }
    }
}

/// 選んでいるタブをもう一度選択したとき、奥の画面を開いていれば標準どおり最初の画面へ戻し、最初の画面にいれば`reselectRoot(of:)`の動きをする。
/// タブを切り替えたら、`didSelect`で知らせる。
@MainActor
final class TabReselectionDelegate: NSObject, UITabBarControllerDelegate {
    /// 最初の画面にいるタブをもう一度選択したとき。
    private let reselectRoot: (UINavigationController) -> Void
    /// タブで前に出ているナビゲーション。切り替えタブなら、開いている項目のもの。
    private let navigation: (UITab) -> UINavigationController?
    private let didSelect: (UITabBarController) -> Void
    /// 別のタブを選び終えたとき。ステータスバーの通知を流してよいかを見直す。
    var onSelect: (() -> Void)?

    init(reselectRoot: @escaping (UINavigationController) -> Void, navigation: @escaping (UITab) -> UINavigationController?, didSelect: @escaping (UITabBarController) -> Void) {
        self.reselectRoot = reselectRoot
        self.navigation = navigation
        self.didSelect = didSelect
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        guard selectedTab != previousTab else { return }
        didSelect(tabBarController)
        onSelect?()
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        guard tab == tabBarController.selectedTab else {
            UserAction.selectTab(Self.logName(of: tab)).record()
            return true
        }
        guard let navigation = navigation(tab) else {
            UserAction.reselectTab(Self.logName(of: tab)).record()
            return true
        }
        guard navigation.viewControllers.count == 1 else {
            // タブの中身はナビゲーションを入れ物に入れているので、UIKitは最初の画面へ戻さない（TabContainerViewController）。標準と同じく動きを付けて戻す。
            navigation.popToRootViewController(animated: true)
            UserAction.reselectTab(Self.logName(of: tab)).record()
            return false
        }
        // 慣性で動いている途中なら、最上部へ動かす時点でそれまでのスクロールが記録される。タイムラインで行った操作がその後に並ぶよう、後で記録する。
        reselectRoot(navigation)
        UserAction.reselectTab(Self.logName(of: tab)).record()
        return false
    }

    /// 最初の画面にいるタブをもう一度選択したときの既定の動き。タイムラインを最上部へ動かす。
    /// 検索の画面では、見えているタイムラインが最上部にあるかタイムラインがなければ、検索欄にフォーカスを入れる。
    static func reselectRoot(of navigation: UINavigationController) {
        let root = navigation.viewControllers.first
        let list = TimelineViewController.shown(in: root)
        if let search = root as? SearchViewController, list?.isAtTop ?? true {
            search.focusSearchField()
        } else {
            list?.scrollToNewest()
        }
    }

    /// 操作の記録に残すタブの名前。タブの識別子は並びに保存する値で、リストやハッシュタグの名前を含むため、そのまま残さない。
    /// 切り替えタブのように並びの項目でないタブは、識別子をそのまま残す。
    private static func logName(of tab: UITab) -> String {
        TabItem(rawValue: tab.identifier)?.logName ?? tab.identifier
    }
}

// MARK: - リストの編集

extension SessionController: ListEditorHost {
    var listPresenter: UIViewController { rootViewController }

    func knownList(_ id: String) -> MastodonList? {
        loadedLists?.first { $0.id == id }
    }

    /// 作ったリストは、「タブに追加」と同じく、有効にして切り替えタブの末尾に入れる。自分のリストを再読み込みするのは待たない。
    func listDidCreate(_ list: MastodonList) {
        listChangeCount += 1
        loadedLists = (loadedLists ?? []).filter { $0.id != list.id } + [list]
        setTabLayout(settings.tabLayout(for: credential.handle).adding(.list(id: list.id, title: list.title)))
    }

    /// 変えたリストを保持し、名前が変わっていれば、並びの名前と、タブバーとタイムラインの見出しの名前をすぐ変える。
    func listDidUpdate(_ list: MastodonList) {
        listChangeCount += 1
        let previous = knownList(list.id)
        loadedLists = loadedLists.map { lists in lists.map { $0.id == list.id ? list : $0 } } ?? [list]
        guard previous?.title != list.title else { return }
        let item = TabItem.list(id: list.id, title: list.title)
        serverFeeds.controller(for: item)?.viewController.title = list.title
        for feed in pushedFeeds.controllers where feed.feed == .list(id: list.id) {
            feed.viewController.title = list.title
        }
        tabs.retitle(item)
        setTabLayout(settings.tabLayout(for: credential.handle).replacing(item))
    }

    /// 消したリストを、自分のリストを再読み込みするのを待たずに並びから外し、タイムラインを止める。開いていたら、UIKitが選んだ先頭のタブへ移る。
    func listDidDelete(_ id: String) {
        listChangeCount += 1
        loadedLists = loadedLists?.filter { $0.id != id }
        let item = TabItem.list(id: id, title: "")
        setTabLayout(settings.tabLayout(for: credential.handle).removing(item))
        tabs.forget(serverFeeds.removeAll(where: { $0 == item }, except: []))
        // アカウントの画面からプッシュした、消したリストのタイムラインは、その画面から閉じる。
        for feed in pushedFeeds.controllers where feed.feed == .list(id: id) {
            guard let navigation = feed.viewController.navigationController, let index = navigation.viewControllers.firstIndex(of: feed.viewController), index > 0 else { continue }
            navigation.popToViewController(navigation.viewControllers[index - 1], animated: true)
        }
    }

    func listFailureReason(for error: any Error) async -> ErrorPresentation {
        await failureReason(for: error)
    }

    func reportListFailure(title: String, reason: ErrorPresentation) {
        operationStatus.recordFailure(title: title, reason: reason)
        showFailureNotice(.interactionFailure(title: title) { [weak self] in
            self?.presentAlert(title: title, reason: reason)
        })
    }
}

/// カスタム絵文字のリストを読めたことを伝えるリレー。補完のデータソースはセッションの初期化の途中で作るので、あとから受け取る側をつなぐ。
@MainActor
private final class LocalReactionEmojiRelay {
    var onLoad: (([ServerEmoji]) -> Void)?

    func didLoad(_ emojis: [ServerEmoji]) {
        onLoad?(emojis)
    }
}

private extension TabItem {
    /// タブを無効にしていても、選んでいるタブにプッシュして開ける項目か。
    var pushesWhenDisabled: Bool {
        switch self {
        case .bookmarks, .favourites, .scheduled, .followedTags, .list: true
        case .home, .local, .federated, .notifications, .search, .hashtag, .accountHashtag, .profile: false
        }
    }
}
