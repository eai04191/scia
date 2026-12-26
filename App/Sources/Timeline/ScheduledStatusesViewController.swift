import SciaCore
import UIKit

/// 予約した投稿のタイムライン。予約の日時が近い順に、ほかのタイムラインの投稿の行と同じ形で並べる。決まりはdocs/tabs.mdの「予約投稿」にある。
/// 行のタップで日時を変え、長押しして出すメニューに、日時を変える、投稿欄に戻して再投稿する、取り消すを置き、取り消すは左へのスワイプでもできる。
@MainActor
final class ScheduledStatusesViewController: UICollectionViewController {
    typealias ContentState = ScheduledStatusesContentState

    var onAppearing: () -> Void = {}
    var onDisappearing: () -> Void = {}
    /// pull to refreshしたとき。読み込み終えるまで`UIRefreshControl`を表示し続ける。
    var onRefresh: () async -> ActionFailure? = { nil }
    /// pull to refreshで読めなかったとき。並んでいる予約は残っているので、セッションがチップで知らせる。
    var onRefreshFailure: (ActionFailure, _ pulledOn: PushAnchor) -> Void = { _, _ in }
    var onRetry: () -> Void = {}
    /// 「ログインし直す」を選択したとき。
    var onLogIn: (RequestAccount) -> Void = { _ in }
    var onReschedule: (ScheduledStatus) -> Void = { _ in }
    var onRewrite: (ScheduledStatus) -> Void = { _ in }
    var onCancel: (ScheduledStatus) -> Void = { _ in }

    /// 並べている予約。予約の日時が近い順。
    private(set) var statuses: [ScheduledStatus] = []
    /// 行に出す自分のアカウント。予約を投稿するのは自分なので、投稿されたときと同じく自分のアバターと名前を出す。
    var account: Account?
    /// 添付をビューアで開いたときの、保存と共有の受け持ちとアプリ内通知。
    var mediaTransfers: MediaTransferCenter?
    var notices: NoticeCenter?
    var onOpenURL: (@MainActor (URL, LinkBrowser) -> Void)?
    /// 注意書きを開いている予約。
    private var expandedSpoilers: Set<ScheduledStatus.ID> = []
    /// 添付のぼかし。タイムラインと同じく、閲覧注意と注意書きのある予約は最初からぼかし、タップで外す。
    private var mediaCovers = MediaCovers()
    private let tuning = AppDependencies.tuning
    /// 区切り線の引き方と、再描画の要る設定の変化。タイムラインと同じ決まりを使う。テストでは、画面を出す前に差し替える。
    var listStyle = PostListStyle(settings: AppDependencies.settings, tuning: AppDependencies.tuning, network: AppDependencies.network)
    private var settings: AppSettings { listStyle.settings }
    private var contentState = ContentState.loading
    /// 行の日時の書き方（今年でなければ年を書く）を決める今の日付。
    var now: () -> Date
    private let calendar: Calendar
    private lazy var dataSource = makeDataSource()

    init(now: @escaping () -> Date, calendar: Calendar) {
        self.now = now
        self.calendar = calendar
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        var separatorAt: (IndexPath, UIListSeparatorConfiguration) -> UIListSeparatorConfiguration = { _, separator in separator }
        configuration.itemSeparatorHandler = { separatorAt($0, $1) }
        // 行を消すのは取り消しだけなので、行のメニューと同じく確かめてから取り消す。
        var onCancel: (ScheduledStatus) -> Void = { _ in }
        var statusAt: (IndexPath) -> ScheduledStatus? = { _ in nil }
        configuration.trailingSwipeActionsConfigurationProvider = { indexPath in
            guard let scheduled = statusAt(indexPath) else { return nil }
            let cancel = UIContextualAction(style: .destructive, title: ScheduledStatusTexts.cancel) { _, _, completion in
                onCancel(scheduled)
                // 取り消すかは確認で決めるので、行はまだ消さずに戻す。
                completion(false)
            }
            cancel.image = UIImage(systemName: "trash")
            return UISwipeActionsConfiguration(actions: [cancel])
        }
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        onCancel = { [weak self] in self?.onCancel($0) }
        statusAt = { [weak self] in self?.status(at: $0) }
        separatorAt = { [weak self] in self?.separator($1, at: $0) ?? $1 }
        title = ScheduledStatusTexts.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .systemBackground
        collectionView.dataSource = dataSource
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            guard let self else { return }
            let anchor = PushAnchor(self)
            Task(.action) { @MainActor [weak self] in
                let failure = await self?.onRefresh()
                refresh?.endRefreshing()
                if let failure { self?.onRefreshFailure(failure, anchor) }
            }
        }, for: .valueChanged)
        collectionView.refreshControl = refresh
        applySnapshot(animatingChanges: false)
        setNeedsUpdateContentUnavailableConfiguration()
        // 投稿の外観の設定が変わったら、タイムラインと同じく組み立て直し、区切り線も引き直させる。
        listStyle.isShown = { [weak self] in self?.viewIfLoaded?.window != nil }
        listStyle.onRedrawNeeded = { [weak self] in
            self?.reconfigureAll()
            self?.collectionView.collectionViewLayout.invalidateLayout()
        }
        listStyle.observeRedrawNeeds()
        // 行の文字は組み立てたときの大きさで持つので、文字の大きさが変わったら組み立て直す。
        collectionView.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { [weak self] (_: UICollectionView, _) in
            self?.reconfigureAll()
        }
        // 名前のカスタム絵文字は、画像が届くまで空けて描くので、届いたら組み立て直す。
        AppDependencies.emojiImages.addListener(whileShownIn: view) { [weak self] urls in
            guard let self, let account, account.emojis.hasImage(in: urls) else { return }
            reconfigureAll()
        }
    }

    private func reconfigureAll() {
        var snapshot = dataSource.snapshot()
        guard !snapshot.itemIdentifiers.isEmpty else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        onAppearing()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        listStyle.applyHeldChange()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onDisappearing()
    }

    /// 予約を並べ直す。サーバーが返す順によらず、予約の日時が近い順にする。
    /// - Parameter animatingChanges: 使う人の操作の結果（取り消し、日時の変更）なら、標準の動きで行を閉じたり動かしたりする。再読み込みでは動かさない。
    func setStatuses(_ statuses: [ScheduledStatus], animatingChanges: Bool) {
        self.statuses = statuses.sorted { ($0.scheduledAt, $0.id) < ($1.scheduledAt, $1.id) }
        applySnapshot(animatingChanges: animatingChanges && !UIAccessibility.isReduceMotionEnabled)
        setNeedsUpdateContentUnavailableConfiguration()
    }

    func setContentState(_ state: ContentState) {
        contentState = state
        setNeedsUpdateContentUnavailableConfiguration()
    }

    private func status(at indexPath: IndexPath) -> ScheduledStatus? {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return statuses.first { $0.id == id }
    }

    /// 区切り線を、タイムラインの投稿と同じ決まりで引く。
    func separator(_ base: UIListSeparatorConfiguration, at indexPath: IndexPath) -> UIListSeparatorConfiguration {
        listStyle.separator(base, isFirst: indexPath.item == 0, isLast: indexPath.item == statuses.count - 1)
    }

    private func applySnapshot(animatingChanges: Bool) {
        guard isViewLoaded else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, ScheduledStatus.ID>()
        snapshot.appendSections([0])
        snapshot.appendItems(statuses.map(\.id))
        // 日時を変えた行は、IDが同じでも中身が変わるので再描画する。
        snapshot.reconfigureItems(statuses.map(\.id).filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: animatingChanges)
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Int, ScheduledStatus.ID> {
        let registration = UICollectionView.CellRegistration<TimelineCell, ScheduledStatus.ID> { [weak self] cell, _, id in
            guard let self, let scheduled = statuses.first(where: { $0.id == id }), let account else { return }
            cell.contentConfiguration = contentConfiguration(for: scheduled, account: account, base: cell.defaultContentConfiguration())
            cell.accessibilityHint = ScheduledStatusTexts.rescheduleHint
            cell.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: ScheduledStatusTexts.reschedule) { [weak self] _ in
                    self?.onReschedule(scheduled)
                    return true
                },
                UIAccessibilityCustomAction(name: ScheduledStatusTexts.rewrite) { [weak self] _ in
                    self?.onRewrite(scheduled)
                    return true
                },
                UIAccessibilityCustomAction(name: ScheduledStatusTexts.cancel) { [weak self] _ in
                    self?.onCancel(scheduled)
                    return true
                },
            ]
        }
        return UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        switch contentState {
        case .loading:
            contentUnavailableConfiguration = statuses.isEmpty ? UIContentUnavailableConfiguration.loading() : nil
        case .failed(let presentation):
            guard statuses.isEmpty else {
                contentUnavailableConfiguration = nil
                return
            }
            var configuration = UIContentUnavailableConfiguration.empty()
            configuration.image = UIImage(systemName: "exclamationmark.triangle")
            configuration.text = ScheduledStatusTexts.loadFailure
            configuration.secondaryText = FailureText.withoutLogIn(presentation)
            var button = UIButton.Configuration.borderless()
            button.title = TimelineScreenTexts.recovery(from: presentation, retry: ScheduledStatusTexts.reload)
            configuration.button = button
            configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in
                if let account = presentation.loggedOutAccount {
                    self?.onLogIn(account)
                } else {
                    self?.onRetry()
                }
            }
            contentUnavailableConfiguration = configuration
        case .loaded:
            guard statuses.isEmpty else {
                contentUnavailableConfiguration = nil
                return
            }
            var configuration = UIContentUnavailableConfiguration.empty()
            configuration.image = UIImage(systemName: "clock")
            configuration.text = ScheduledStatusTexts.empty
            contentUnavailableConfiguration = configuration
        }
    }

    // MARK: - 行のメニュー

    private func menu(for scheduled: ScheduledStatus) -> UIMenu {
        UIMenu(children: [
            UIAction(title: ScheduledStatusTexts.reschedule, image: UIImage(systemName: "calendar.badge.clock")) { [weak self] _ in self?.onReschedule(scheduled) },
            UIAction(title: ScheduledStatusTexts.rewrite, image: UIImage(systemName: "pencil")) { [weak self] _ in self?.onRewrite(scheduled) },
            UIMenu(options: .displayInline, children: [
                UIAction(title: ScheduledStatusTexts.cancel, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.onCancel(scheduled) },
            ]),
        ])
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard indexPaths.count == 1, let indexPath = indexPaths.first, let scheduled = status(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.menu(for: scheduled) })
    }

    /// 行をタップしたら、日時を変える。いちばん使う操作で、下書きを変えないため。
    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let scheduled = status(at: indexPath) else { return }
        onReschedule(scheduled)
    }

    // MARK: - 行の中身

    /// タイムラインの投稿の行と同じコンポーネントで、投稿されたときの形に組み立てる。時刻の場所には、予約の日時を「日時」の書き方で出す。
    /// アバターと名前は無効にする。予約投稿のタイムラインから自分のプロフィールを開く理由がないため。
    private func contentConfiguration(for scheduled: ScheduledStatus, account: Account, base: UIListContentConfiguration) -> PostContentConfiguration {
        let params = scheduled.params
        let preview = Status(
            id: scheduled.id,
            createdAt: scheduled.scheduledAt,
            account: account,
            content: "",
            spoilerText: params.spoilerText,
            url: nil,
            mediaAttachments: scheduled.mediaAttachments,
            sensitive: params.sensitive,
            visibility: params.visibility ?? .public
        )
        let builder = PostContentBuilder(tuning: tuning, renderSettings: listStyle.renderSettings, emojiImages: AppDependencies.emojiImages, mediaImages: AppDependencies.mediaImages, avatarImages: AppDependencies.avatarImages)
        var configuration = builder.configuration(for: preview, base: base)
        // 本文は作成時のプレーンテキストなので、HTMLとしてパースせず、空白と改行をそのまま描画する。
        // メンションやハッシュタグはリンクにしない。予約はまだ投稿ではなく、サーバーがリンクを作っていないため。
        configuration.body = builder.body(plain: params.text, of: preview, base: base)
        configuration.timeStyle = .absolute
        configuration.showsTime = true
        configuration.reactionGlow = nil
        configuration.context = context(for: params, font: configuration.metrics.contextFont)
        configuration.spoiler?.isCollapsed = !expandedSpoilers.contains(scheduled.id)
        configuration.onToggleSpoiler = { [weak self] _ in self?.toggleSpoiler(of: scheduled.id) }
        configuration.onRevealMedia = { [weak self] in self?.revealMedia(of: preview) }
        // 投稿されたときと同じく、閲覧注意と注意書きのある予約の添付はぼかす。
        let reads = ScheduledStatusAppearance(AppearanceSource(settings: settings)).media
        if var media = MediaGridView.Content.make(of: scheduled.mediaAttachments, cover: mediaCovers.cover(for: preview, filterTitles: [], display: reads.display), media: reads, settings: settings, tuning: tuning, network: AppDependencies.network) {
            media.arrange(reads.arrangement, seed: scheduled.id, media: reads)
            configuration.media = media
            configuration.onSelectMedia = { [weak self] index, grid in
                self?.openMedia(media.attachments, at: index, from: grid)
            }
        }
        return configuration
    }

    /// 投稿のコンテキスト。返信、引用、投票の予約なら、そのことを書く。どれでもなければnil。
    private func context(for params: ScheduledStatus.Params, font: UIFont) -> PostContentConfiguration.Context? {
        let parts: [(symbol: String, part: ScheduledStatusTexts.ContextPart)] = [
            params.inReplyToID != nil ? ("arrowshape.turn.up.left", .reply) : nil,
            params.quotedStatusID != nil ? ("quote.bubble", .quote) : nil,
            params.poll != nil ? ("chart.bar.doc.horizontal", .poll) : nil,
        ].compactMap(\.self)
        guard let first = parts.first else { return nil }
        let text = ScheduledStatusTexts.context(parts.map(\.part))
        return PostContentConfiguration.Context(
            symbolName: first.symbol,
            avatar: nil,
            text: NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]),
            accessibilityText: text,
            opensAccount: false
        )
    }

    /// ぼかしを外す。ぼかしと中身は同じ大きさのため、行の高さは変わらない。
    private func revealMedia(of preview: Status) {
        mediaCovers.reveal(preview)
        var snapshot = dataSource.snapshot()
        guard snapshot.itemIdentifiers.contains(preview.id) else { return }
        snapshot.reconfigureItems([preview.id])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func toggleSpoiler(of id: ScheduledStatus.ID) {
        if expandedSpoilers.remove(id) == nil {
            expandedSpoilers.insert(id)
        }
        var snapshot = dataSource.snapshot()
        guard snapshot.itemIdentifiers.contains(id) else { return }
        snapshot.reconfigureItems([id])
        dataSource.apply(snapshot, animatingDifferences: !UIAccessibility.isReduceMotionEnabled)
    }

    private func openMedia(_ attachments: [MediaAttachment], at index: Int, from grid: MediaGridView) {
        MediaViewerOpener(store: AppDependencies.mediaImages, tuning: tuning, transfers: mediaTransfers, notices: notices).open(
            attachments,
            at: index,
            subject: nil,
            from: self,
            sourceTile: { [weak grid] id in grid?.tile(for: id) },
            // Macの別のウィンドウのビューアは、元のウィンドウでこの画面を閉じたあとも残るため、この画面を通さずにセッションの開く処理を渡す。
            openURL: onOpenURL
        )
    }
}
