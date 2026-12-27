import Observation
import SciaCore
import UIKit

/// プロフィール画面を組み立て、読み込みを受け持つ`ProfileModel`を、ヘッダーと投稿のタイムラインへつなぐ。
///
/// 画面はナビゲーションにプッシュされて閉じられるまで生きるため、画面の方がこのコントローラーを持つ。
/// コントローラーから画面へは弱参照で持ち、循環参照で残り続けないようにする。
@MainActor
final class ProfileController: SessionOwned {
    private(set) weak var viewController: TimelineViewController?
    let model: ProfileModel
    private var store: ProfileStore { model.store }
    private let header: ProfileHeaderView
    /// ヘッダー画像をバーの下に見せていて、タイトルとスクロールの上端の効果を消している。まだ決めていなければnil。
    private var showsBannerUnderBars: Bool?
    private let settings: AppSettings
    /// 自己紹介か補足情報のリンクを開く。開き方はセッションが決める。
    var onOpenLink: ((RichText.LinkDestination) -> Void)?
    /// 自分のプロフィールで「プロフィールを編集」を選択した。
    var onEditProfile: (() -> Void)?
    var onEditUserDisplay: ((Account) -> Void)?
    /// フォローかフォロワーの数か、紹介しているユーザーの「すべて見る」が選択されたときに、開く人のリストと、誰のリストかの`acct`を渡して呼ぶ。
    var onOpenAccountList: ((AccountListKind, _ ownerAcct: String) -> Void)?

    /// 画面とコントローラーを作る。画面が閉じられると、コントローラーも解放される。
    /// - Parameter readsNewWhileShown: 画面に出ている間、間隔をおいて新着を読むか。タブに置くものではtrueにする。
    static func make(account: Account, session: AccountSession, readsNewWhileShown: Bool) -> (ProfileController, TimelineViewController) {
        let model = ProfileModel(account: account, session: session, readsNewWhileShown: readsNewWhileShown)
        let viewController = TimelineViewController(texts: .profile, settings: session.settings) { [weak model] in await model?.refresh() }
        let controller = ProfileController(model: model, viewController: viewController, session: session)
        viewController.lifetimeOwner = controller
        return (controller, viewController)
    }

    private init(model: ProfileModel, viewController: TimelineViewController, session: AccountSession) {
        self.model = model
        settings = session.settings
        header = ProfileHeaderView(emojiImages: viewController.emojiImages, mediaImages: viewController.mediaImages, avatarImages: viewController.avatarImages, settings: session.settings)
        self.viewController = viewController
        viewController.headerView = header
        viewController.myAccountID = session.credential.accountID
        viewController.connect(to: model)
        model.afterTransition = { [weak viewController] work in
            guard let viewController else {
                work()
                return
            }
            viewController.afterTransition(work)
        }
        model.onHeaderChange = { [weak self] in self?.showShelves() }
        model.onFirstShown = { [weak self] in self?.fadeInFirstRows() }
        let redrawPinned: () -> Void = { [weak self] in
            self?.afterTransition { controller in
                if controller.showPinned() {
                    controller.viewController?.headerDidChangeSize()
                }
            }
        }
        viewController.onUpdateMediaCovers = redrawPinned
        viewController.onApplySettingsChange = redrawPinned
        header.onToggleFollow = { [weak self] source in self?.confirmToggleFollow(from: source) }
        header.onRetryRelationship = { [weak model] in model?.reloadRelationship() }
        header.onEditProfile = { [weak self] in self?.onEditProfile?() }
        header.onEditUserDisplay = { [weak self] in self?.editUserDisplay() }
        header.onEditPrivateNote = { [weak self] in self?.editPrivateNote() }
        header.onOpenCountList = { [weak self] list in
            guard let self else { return }
            let account = store.account
            onOpenAccountList?(list == .following ? .following(accountID: account.id) : .followers(accountID: account.id), account.acct)
        }
        header.onSelectTab = { [weak model] tab in model?.select(tab) }
        header.onChangePostsFilter = { [weak model] filter in model?.setPostsFilter(filter) }
        header.onOpenOriginal = { [weak self] in
            guard let url = self?.store.account.url else { return }
            UIApplication.shared.open(url)
        }
        header.onOpenImage = { [weak self] image in self?.openImage(image) }
        header.onOpenPinned = { [weak viewController] status, frame in viewController?.onOpenThread?(status, frame) }
        // 注目のハッシュタグは、ハッシュタグのメニューの「投稿したユーザーの投稿」と同じく、そのプロフィールの人のそのタグの付いた投稿を開く。
        header.onOpenFeaturedTag = { [weak self] tag in
            guard let self else { return }
            self.viewController?.onOpenAccountHashtag?(tag.name, store.account)
        }
        header.menuForFeaturedTag = { [weak self] tag, view in
            guard let self else { return nil }
            return self.viewController?.profileFeaturedTagMenu(for: tag, of: store.account, from: view)
        }
        header.onOpenMoved = { [weak viewController] account in viewController?.onOpenProfile?(account) }
        header.menuForMoved = { [weak viewController] account, view in viewController?.profileEndorsedUserMenu(for: account, from: view) }
        header.onOpenEndorsed = { [weak viewController] account in viewController?.onOpenProfile?(account) }
        header.menuForEndorsed = { [weak viewController] account, view in viewController?.profileEndorsedUserMenu(for: account, from: view) }
        header.onOpenAllEndorsements = { [weak self] in
            guard let self else { return }
            onOpenAccountList?(.endorsements(accountID: store.account.id), store.account.acct)
        }
        header.shelfMenuLifecycle = MenuLifecycle(
            willShow: { [weak viewController] in viewController?.linkMenuWillShow() },
            didHide: { [weak viewController] in viewController?.linkMenuDidHide() }
        )
        header.menuForImage = { [weak self] image, groups in self?.imageMenu(image, groups: groups) }
        header.menuForText = { [weak self] part in
            guard let self, let text = store.account.profileText(part) else { return nil }
            return self.viewController?.profileTextMenu(for: text)
        }
        header.menuForHandle = { [weak self] in
            guard let self else { return nil }
            return self.viewController?.profileHandleMenu(for: store.account)
        }
        header.menuForPrivateNote = { [weak self] in
            guard let self, let note = store.relationship?.note, !note.isEmpty else { return nil }
            return self.viewController?.privateNoteMenu(for: note) { [weak self] in self?.editPrivateNote() }
        }
        header.textMenuLifecycle = MenuLifecycle(
            willShow: { [weak viewController] in viewController?.linkMenuWillShow() },
            didHide: { [weak viewController] in viewController?.linkMenuDidHide() }
        )
        header.onOpenLink = { [weak self] destination in self?.onOpenLink?(destination) }
        viewController.onScroll = { [weak self] scrollView in self?.updateBars(scrollView) }
        header.onChangeBannerLayout = { [weak self] in self?.viewController?.headerDidChangeSize() }
        header.onExpandNote = { [weak self] duration in self?.viewController?.headerDidChangeSize(animatingWithDuration: duration) }
        header.onChangeScreenTint = { [weak self] color in
            self?.viewController?.view.tintColor = color
        }
        header.onChangeExtendsUnderBars = { [weak self] in
            guard let scrollView = self?.viewController?.collectionView else { return }
            self?.updateBars(scrollView)
        }
        viewController.screenBarItems = [makeUserMenuItem()]
        observeHeaderContent()
        // ヘッダー画像をバーの下に見せる間はタイトルを出さない。最初に出してから消すと、開いた直後にちらつくため、最初から決める。
        viewController.navigationItem.title = header.extendsUnderBars ? nil : "@\(store.account.acct)"
        // 名前や自己紹介の絵文字が届いたら、ヘッダーを再描画する。投稿の絵文字はタイムラインが再描画する。
        // 画面に出ていない間に届いた絵文字は、出たときに再描画する（`addListener(whileShownIn:onLoad:)`）。
        viewController.emojiImages.addListener(whileShownIn: header) { [weak self] urls in
            self?.emojiImagesDidLoad(urls)
        }
    }

    private func emojiImagesDidLoad(_ urls: Set<URL>) {
        // 固定された投稿はタイムラインの行ではなく棚に並べるので、タイムラインの再描画では再描画されない。棚のカードもここで再描画する。
        if header.redrawPinned(ifUsing: urls) {
            viewController?.headerDidChangeSize()
        }
        if header.redrawEndorsements(ifUsing: urls) {
            viewController?.headerDidChangeSize()
        }
        if header.redrawMoved(ifUsing: urls) {
            viewController?.headerDidChangeSize()
        }
        guard (store.account.emojis + settings.userDisplays.display(of: store.account, in: settings).emojis).hasImage(in: urls) else { return }
        updateHeader()
    }

    /// ヘッダー画像の上端を画面の上端まで伸ばす。画像がバーの下に見えている間は、タイトルとスクロールの上端の効果を消して画像を見せ、
    /// ステータスバーの文字を、その下に見えている画像の明るさに合わせて白か黒にする。画像がバーの下に隠れたら戻す。
    private func updateBars(_ scrollView: UIScrollView) {
        guard header.isDescendant(of: scrollView) else { return }
        let statusBarHeight = scrollView.window?.safeAreaInsets.top ?? 0
        header.barHeights = ProfileHeaderView.BarHeights(
            statusBar: statusBarHeight,
            navigationBar: max(scrollView.adjustedContentInset.top - statusBarHeight, 0)
        )
        let headerTop = header.convert(CGPoint.zero, to: scrollView).y
        let visibleTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let pulled = max(-visibleTop, 0)
        header.pulledDistance = pulled
        let extensionHeight = max(headerTop - scrollView.contentOffset.y - pulled, 0)
        if header.topExtension != extensionHeight {
            header.topExtension = extensionHeight
        }
        let shows = header.extendsUnderBars && visibleTop < headerTop + header.bannerBottom
        let statusBar = scrollView.window?.windowScene?.statusBarManager?.statusBarFrame ?? .zero
        viewController?.statusBarStyle = switch shows ? header.textTone(under: statusBar) : nil {
        case .light: .lightContent
        case .dark: .darkContent
        case nil: .default
        }
        guard shows != showsBannerUnderBars else { return }
        showsBannerUnderBars = shows
        viewController?.passesEmptyNavigationBarTaps = shows
        viewController?.navigationItem.title = shows ? nil : "@\(store.account.acct)"
        scrollView.topEdgeEffect.isHidden = shows || MacNavigationBarBackground.isNeeded
    }

    /// ヘッダーに出す値が変わったら再描画する。フォローを送っている途中の表示も、ここで切り替わる。
    private func observeHeaderContent() {
        withObservationTracking {
            updateHeader()
            _ = settings.customEmojiDisplays
            settings.userDisplays.observeChanges()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                self?.afterTransition { controller in
                    controller.observeHeaderContent()
                    // 棚の名前やアバターも、ヘッダーと同じ外観の設定に従う。
                    controller.showShelves()
                }
            }
        }
    }

    private func afterTransition(_ work: @escaping @MainActor (ProfileController) -> Void) {
        viewController?.afterTransition { [weak self] in
            guard let self else { return }
            work(self)
        }
    }

    private func updateHeader() {
        let account = store.account
        header.followRevealDuration = viewController?.tuning.value(of: TuningCatalog.profileRevealDuration) ?? 0
        if let tuning = viewController?.tuning {
            header.reflectionStyle = ProfileBannerBlur.Style(
                blur: tuning.value(of: TuningCatalog.profileBannerReflectionBlur),
                dim: tuning.value(of: TuningCatalog.profileBannerReflectionDim),
                seam: tuning.value(of: TuningCatalog.profileBannerReflectionSeam)
            )
            header.noteFadeWidth = tuning.value(of: TuningCatalog.profileNoteFadeWidth)
            header.noteExpandDuration = tuning.value(of: TuningCatalog.profileNoteExpandDuration)
            header.accentOptions = ProfileCardPalette.Options(tuning: tuning)
            header.accentFadeDuration = tuning.value(of: TuningCatalog.profileAccentFadeDuration)
        }
        header.apply(ProfileHeaderView.Content(
            account: account,
            followState: store.followState,
            followedBy: store.relationship?.followedBy ?? false,
            isChangingFollow: store.isChangingFollow,
            isReloadingRelationship: store.isReloadingRelationship,
            showsRelationshipActivity: model.isRelationshipSlow,
            tab: store.tab,
            postsFilter: store.postsFilter,
            avatar: reads.avatar,
            animatesCustomEmojis: reads.text.emojis.animatesCustom,
            text: reads.text,
            // ローカルのアカウントのacctには@以降が付かない。
            isRemote: account.acct.contains("@"),
            privateNote: store.relationship?.note ?? "",
            avatarDescription: attachment(of: .avatar)?.description,
            headerDescription: attachment(of: .header)?.description,
            noteLineLimit: settings.profileNoteLength.lineLimit,
            usesAvatarAccent: settings.usesDynamicProfileAccent
        ))
        viewController?.headerDidChangeSize()
    }

    /// 棚とタブを、モデルが渡した今の状態にする。並びと一緒に替わるときは、並びを受け取る直前に呼ばれる。
    private func showShelves() {
        // 棚はタブより上にあるので、どちらのタブでも出す。
        let changesSections = model.showsTabs && header.setSectionsRevealed(true)
        let changesPinned = showPinned()
        let changesFeatured = header.setFeatured(
            tags: model.shelves.featuredTags,
            endorsements: ProfileEndorsementsShelfView.Content(
                accounts: model.shelves.endorsements,
                hasMore: model.shelves.hasMoreEndorsements,
                avatar: reads.avatar,
                animatesCustomEmojis: reads.text.emojis.animatesCustom,
                text: reads.text,
                emojiDisplays: settings.customEmojiDisplays
            )
        )
        if changesSections || changesPinned || changesFeatured {
            viewController?.headerDidChangeSize()
        }
    }

    /// 最初の並びを、棚とタブと一緒にフェードで出す。
    private func fadeInFirstRows() {
        guard let viewController else { return }
        let duration = viewController.tuning.value(of: TuningCatalog.profileRevealDuration)
        viewController.fadeInVisibleItems(duration: duration)
        header.fadeInSections(duration: duration)
    }

    /// 固定された投稿の棚を今の状態にする。棚にも、タイムラインの行と同じサーバーのフィルターの警告とぼかしを当てる。
    /// - Returns: 棚の中身が変わった。
    private func showPinned() -> Bool {
        guard let viewController else { return false }
        let items = model.shelves.pinned.map {
            ProfileShelfItem(status: $0, verdict: store.filtering.verdict(for: $0), covers: viewController.mediaCovers, settings: settings, tuning: viewController.tuning, network: viewController.network)
        }
        return header.setPinned(items, text: reads.text)
    }

    func editUserDisplay() {
        onEditUserDisplay?(store.account)
    }

    /// 開いているユーザーのメニューを出すボタン。表示中に並びの設定を変更しても反映されるよう、選択するたびにメニューを組み立てる。
    private func makeUserMenuItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(title: ProfileTexts.userMenu, image: UIImage(systemName: "ellipsis"))
        item.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self, weak item] completion in
            guard let self, let item else {
                completion([])
                return
            }
            let menu = self.viewController?.profileUserMenu(for: self.store.account, from: item)
            completion(menu?.children ?? [])
        }])
        return item
    }

    /// アバターかヘッダー画像を、添付ファイルと同じビューアで開く。1枚だけを開き、左右に切り替えない。
    private func openImage(_ image: ProfileImage) {
        guard let attachment = attachment(of: image) else { return }
        viewController?.openMedia([attachment], at: 0, subject: nil) { [weak header] _ in
            header?.viewerSource(for: image)
        }
    }

    /// 説明にならない代替テキストは、タイムラインの添付ファイルと同じく、ビューアにもメニューにも出さないよう除いておく。
    private func attachment(of image: ProfileImage) -> MediaAttachment? {
        settings.userDisplays.display(of: store.account, in: settings)
            .attachment(of: image, original: store.account)?
            .filteringAltText(ignoresUseless: settings.ignoresUselessAltText)
    }

    /// アバターまたはヘッダー画像のメディアメニュー。投稿がないため「投稿」は出さない。
    private func imageMenu(_ image: ProfileImage, groups: MenuLayout<MediaMenuItem>.Groups?) -> BuiltMenu<MediaMenuCommand>? {
        guard let attachment = attachment(of: image), let source = header.viewerSource(for: image) else { return nil }
        let target = TimelineViewController.MediaMenuTarget(attachment: attachment, source: source) { [weak self] in
            self?.openImage(image)
        }
        return viewController?.builtMediaMenu(for: target, subject: nil, statusMenu: nil, groups: groups)
    }

    /// 自分にしか見えないメモの欄を選択したら、ユーザーのメニューの「メモを編集」と同じシートを開く。
    private func editPrivateNote() {
        guard let relationship = store.relationship else { return }
        let account = store.account
        viewController?.userMenuActions?.editNote(UserRelation(accountID: account.id, acct: account.acct, relationship: relationship))
    }

    // MARK: - フォロー

    /// フォローは確かめずに送る。外すときとリクエストを取り消すときは、誤って選択したときに備えて、ユーザーのメニューと同じ文言で確かめる。
    private func confirmToggleFollow(from source: UIView) {
        guard let change = store.followState.toggleChange else { return }
        guard let confirmation = Confirmation.relationChange(change, acct: store.account.acct, endorsed: store.relationship?.endorsed ?? false) else {
            model.toggleFollow()
            return
        }
        let sheet = UIAlertController(confirmation, preferredStyle: .actionSheet) { [weak model] _ in
            model?.toggleFollow()
        }
        sheet.popoverPresentationController?.sourceView = source
        // フォローのボタンは、いちばん長い文字の幅で枠を取り、カプセルを右端に寄せて描くので、カプセルを指す。
        if let button = source as? ProfileFollowButton {
            sheet.popoverPresentationController?.sourceRect = button.capsuleFrame
        }
        viewController?.presentOnFrontmost(sheet, as: .transient)
    }
}

extension ProfileController {
    /// プロフィール画面で参照する外観の設定項目（docs/appearance.mdの「設定の画面の作り方」）。
    var reads: ProfileAppearance {
        ProfileAppearance(AppearanceSource(settings: settings))
    }
}
