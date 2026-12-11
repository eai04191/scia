import SciaCore
import UIKit

/// 投稿の編集履歴。現在のバージョンから最初の投稿まで、バージョンごとに1つ前のバージョンとの差分を重ねて縦に並べる。
///
/// 開くたびにサーバーから取得する。編集は少ないうえ、開いている間に編集されることもまれなため、ローカルにキャッシュしない。
final class EditHistoryViewController: UIViewController {
    private enum State {
        case loading
        case failed(ErrorPresentation)
        case loaded(StatusEditHistory)
    }

    /// 本文のリンクがタップされたときに、その行き先を渡して呼ぶ。
    var onOpenLink: ((RichText.LinkDestination) -> Void)?
    var onOpenURL: (@MainActor (URL, LinkBrowser) -> Void)?
    /// リンクのメニューの「プロフィールとして開く」で、リンク先をプロフィールとして探して開く。
    var onOpenProfileURL: ((URL) -> Void)?
    /// ハッシュタグのメニューの「ユーザーの投稿」で、そのユーザーのハッシュタグの付いた投稿を開く。
    var onOpenAccountHashtag: ((String, Account) -> Void)?
    /// メンションのメニューで「メンション」と「ハンドルをコピー」を組み立てるアクション。nilなら2つの項目を出さない。
    var userMenuActions: UserMenuActions?
    /// ハッシュタグのメニューでミュートを組み立てるアクション。nilなら項目を出さない。
    var hashtagMenuActions: HashtagMenuActions?
    /// 添付ファイルをぼかすか。最新のバージョンは、タイムラインと同じく、使う人が開いた・隠した選択に従う。セッションがほかの画面とそろえる。
    var mediaCovers = MediaCovers()
    /// 添付ファイルをぼかすフィルターのうち、開いたタイムラインで一致したものの名前。タイムラインと同じく、すべてのバージョンの添付ファイルをぼかす。
    var filterTitles: [String] = []
    /// 最新のバージョンのぼかしを外したときに、変えたあとの状態と、変えた投稿を渡して呼ぶ。
    var onChangeMediaCovers: ((MediaCovers, Status) -> Void)?
    /// アプリ全体のアプリ内通知。Macのビューアのウィンドウにもチップの列を重ねる。
    var notices: NoticeCenter?
    /// 添付ファイルのビューアで、共有や保存のためにダウンロードする処理。
    var mediaTransfers: MediaTransferCenter?

    private let status: Status
    private let fetch: @MainActor () async throws -> [StatusRevision]
    private let describe: @MainActor (any Error) async -> ErrorPresentation
    private let tuning: TuningStore
    private let builder: EditHistoryContentBuilder
    private let mediaImages: MediaImageStore<UIImage>
    private let scrollView: UIScrollView = EditHistoryScrollView()
    private let stack = UIStackView()
    private var state = State.loading
    /// ぼかしを外したバージョン。過去のバージョンの添付ファイルと、外した添付ファイルのぼかしに使う。
    private var revealedEditNumbers: Set<Int> = []
    /// 並べているバージョン。ビューアを閉じるときに、選択したサムネイルを探す。再描画すると入れ替わる。
    private var entryViews: [Int: EditHistoryEntryView] = [:]
    private var loadTask: Task<Void, Never>?

    /// - Parameters:
    ///   - status: 履歴を開く投稿。ブーストなら元の投稿を渡す。
    ///   - fetch: バージョンを古い順に読む。
    ///   - describe: 読めなかったときに出す理由。
    init(
        status: Status,
        settings: AppSettings,
        fetch: @escaping @MainActor () async throws -> [StatusRevision],
        describe: @escaping @MainActor (any Error) async -> ErrorPresentation,
        tuning: TuningStore = AppDependencies.tuning,
        emojiImages: EmojiImageStore<UIImage> = AppDependencies.emojiImages,
        mediaImages: MediaImageStore<UIImage> = AppDependencies.mediaImages,
        network: NetworkConditionsMonitor = AppDependencies.network
    ) {
        self.status = status
        self.fetch = fetch
        self.describe = describe
        self.tuning = tuning
        self.mediaImages = mediaImages
        builder = EditHistoryContentBuilder(tuning: tuning, settings: settings, emojiImages: emojiImages, network: network)
        super.init(nibName: nil, bundle: nil)
        title = EditHistoryTexts.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        builder.emojiImages.addListener(whileShownIn: view) { [weak self] _ in self?.render() }
        view.backgroundColor = .systemBackground
        scrollView.alwaysBounceVertical = true
        scrollView.hidesTopEdgeEffectOnMac()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor),
        ])
        // 文字は描いた時点の大きさで持つため、Dynamic Typeが変わったら再描画する。
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.render()
        }
        load()
    }

    private func load() {
        state = .loading
        render()
        loadTask?.cancel()
        loadTask = Task(.action) { [weak self] in
            guard let self else { return }
            do {
                let revisions = try await fetch()
                state = .loaded(StatusEditHistory(
                    revisions: revisions,
                    mentions: status.mentions,
                    tags: status.tags,
                    language: status.language,
                    minimumUnchangedRatio: tuning.value(of: TuningCatalog.editHistoryMinimumUnchangedRatio)
                ))
            } catch is CancellationError {
                return
            } catch {
                state = .failed(await describe(error))
            }
            render()
        }
    }

    private func render() {
        guard isViewLoaded else { return }
        setNeedsUpdateContentUnavailableConfiguration()
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        entryViews = [:]
        guard case .loaded(let history) = state else { return }
        let contents = builder.contents(
            for: history,
            language: status.language,
            latestCover: latestCover(of: history),
            isHidden: mediaCovers.isHidden(statusID: status.id),
            filterTitles: filterTitles,
            revealedEditNumbers: revealedEditNumbers
        )
        for (index, (entry, content)) in zip(history.entries, contents).enumerated() {
            if index > 0 {
                stack.addArrangedSubview(separator())
            }
            let entryView = EditHistoryEntryView(mediaImages: mediaImages)
            entryView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20)
            entryView.hashtagAccount = status.account
            entryView.apply(content)
            entryView.onOpenLink = { [weak self] destination in self?.onOpenLink?(destination) }
            let editNumber = entry.editNumber
            let isLatest = index == 0
            entryView.onRevealMedia = { [weak self] in self?.revealMedia(of: editNumber, isLatest: isLatest) }
            entryView.onSelectMedia = { [weak self] attachments, index, place in
                self?.openMedia(attachments, at: index, of: editNumber, place: place)
            }
            entryViews[editNumber] = entryView
            stack.addArrangedSubview(entryView)
        }
    }

    /// 最新のバージョンのぼかし。タイムラインを読んだあとに閲覧注意を付ける編集がされていることがあるため、ローカルの投稿ではなく、取得した最新のバージョンの閲覧注意で決める。
    private func latestCover(of history: StatusEditHistory) -> MediaCover? {
        guard let latest = history.entries.first?.revision else { return nil }
        return mediaCovers.cover(forStatusID: status.id, isSensitive: latest.sensitive || !latest.spoilerText.isEmpty, filterTitles: filterTitles, display: builder.reads.media.display)
    }

    /// ぼかしを外す。最新のバージョンなら、タイムラインの同じ投稿の行もそろえるよう、セッションに通知する。
    /// 1つのバージョンのぼかしは、どれを選択してもまとめて外す。
    private func revealMedia(of editNumber: Int, isLatest: Bool) {
        revealedEditNumbers.insert(editNumber)
        if isLatest {
            mediaCovers.reveal(status)
            onChangeMediaCovers?(mediaCovers, status)
        }
        render()
    }

    /// ほかの画面で開いたり隠したりした結果を受け取り、再描画する。
    func applyMediaCovers(_ covers: MediaCovers, changed status: Status) {
        mediaCovers = covers
        guard status.displayed.id == self.status.id else { return }
        // 隠したら、この画面で外したぼかしも戻す。隠す選択は過去のバージョンにも適用するため、前に外したバージョンを見えたままにしない。
        if covers.isHidden(statusID: self.status.id) {
            revealedEditNumbers = []
        }
        render()
    }

    /// 閉じるときは、選択したサムネイルへ戻す。開いている間に再描画していれば、再描画したあとの同じ場所のサムネイルを探す。
    private func openMedia(_ attachments: [MediaAttachment], at index: Int, of editNumber: Int, place: EditHistoryEntryView.MediaPlace) {
        MediaViewerOpener(store: mediaImages, tuning: tuning, transfers: mediaTransfers, notices: notices).open(
            attachments,
            at: index,
            subject: OperationStatus.Subject(status),
            from: self,
            sourceTile: { [weak self] attachmentID in
                self?.entryViews[editNumber]?.mediaGrid(at: place)?.tile(for: attachmentID)
            },
            // Macの別のウィンドウのビューアは、元のウィンドウでこの画面を閉じたあとも残るため、この画面を通さずにセッションの開く処理を渡す。
            openURL: onOpenURL,
            originServer: UserHandle.domain(ofAcct: status.account.acct)
        )
    }

    private func separator() -> UIView {
        let line = UIView()
        line.backgroundColor = .separator
        line.heightAnchor.constraint(equalToConstant: 1 / max(traitCollection.displayScale, 1)).isActive = true
        let container = UIView()
        line.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: container.topAnchor),
            line.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        switch self.state {
        case .loading:
            contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        case .failed(let reason):
            var configuration = UIContentUnavailableConfiguration.empty()
            configuration.text = EditHistoryTexts.loadFailure
            configuration.secondaryAttributedText = reason.attributedText(textStyle: .body)
            configuration.button = .borderedTinted()
            configuration.button.title = EditHistoryTexts.retry
            configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.load() }
            contentUnavailableConfiguration = configuration
        case .loaded:
            contentUnavailableConfiguration = nil
        }
    }
}

/// 編集履歴の各バージョンを並べるスクロールビュー。本文のリンクに触れて少し止めてからドラッグしても、スクロールできるようにする。
final class EditHistoryScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is LinkHitArea || super.touchesShouldCancel(in: view)
    }
}

extension EditHistoryViewController: LinkMenuHost {
    /// 編集履歴は開いたときに一度読むだけで、新着で行が動くことはないため、溜めない。
    /// 読み終えたあとに再描画するのは、ほかの画面で添付ファイルを開いたり隠したりしたときだけで、メニューを出している間に起きるのは、iPadやMacの別のウィンドウでその投稿を操作したときに限る。
    /// そのときはメニューの後ろで本文が再描画されるが、まれなうえに、溜めるには再描画を止めて閉じたあとに戻す仕組みを足す必要があるため、対応しない。
    func linkMenuWillShow() {}

    func linkMenuDidHide() {}

    /// 編集履歴では、メンションのメニューにアバターを出さない。編集履歴のバージョンのメンションは、タイムラインの投稿のメンションと結び付けていないため。
    func mentionMenuIcon(for url: URL) -> UIImage? { nil }

    func menuIcon(ofOtherAccount account: OtherAccount) -> UIImage? { nil }

    func showLinkCopiedNotice() {
        notices?.showTransient(.linkCopied, duration: tuning.value(of: TuningCatalog.mediaSavedChipDuration))
    }

    func showNotice(_ notice: Notice) {
        notices?.showTransient(notice, duration: tuning.value(of: TuningCatalog.noticeFailureChipDuration))
    }

    func showHandleCopiedNotice(_ part: UserHandlePart) {
        notices?.showTransient(.handleCopied(part), duration: tuning.value(of: TuningCatalog.mediaSavedChipDuration))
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
