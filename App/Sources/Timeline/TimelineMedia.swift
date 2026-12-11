import SciaCore
import UIKit

extension TimelineViewController {
    /// 閲覧注意の投稿、注意書きのある投稿、および添付ファイルをぼかすフィルターに一致した投稿は、タップするまで添付ファイルをぼかす。
    /// メニューから隠した投稿もぼかす。ブーストなら元の投稿の添付ファイルを並べる。
    /// 本文の右に小さく出す設定なら、重ねて出す。
    func mediaContent(for status: Status) -> MediaGridView.Content? {
        var content = mediaContent(of: status.displayed.mediaAttachments, cover: mediaCover(for: status))
        // ブーストでも元の投稿のIDでばらつかせ、同じ投稿はどの行でも同じ形にする。
        let media = renderValues.post.media
        content?.arrange(media.arrangement, seed: status.displayed.id, media: media)
        content?.originServer = UserHandle.domain(ofAcct: status.displayed.account.acct)
        return content
    }

    /// 添付ファイルをぼかす理由。ぼかさなければnil。
    func mediaCover(for status: Status) -> MediaCover? {
        mediaCovers.cover(for: status, filterTitles: filterWarnings.verdict(for: status).mediaTitles, display: renderValues.post.media.display)
    }

    /// `attachments`を並べるコンテンツ。引用カードとXの投稿カードの添付ファイルにも使う。
    func mediaContent(of attachments: [MediaAttachment], cover: MediaCover?) -> MediaGridView.Content? {
        MediaGridView.Content.make(of: attachments, cover: cover, media: renderValues.post.media, settings: settings, tuning: tuning, network: network)
    }

    /// 引用カードとXの投稿カードの添付ファイルを並べるコンテンツ。カードの並べ方が本文の右に小さく出す設定なら、重ねて出す。
    /// - Parameter seed: 重ね方をばらつかせるseed。引用元の投稿のIDか、Xの投稿のID。
    /// - Parameter appearance: カードを置く投稿を組むときの外観の選択肢。
    /// - Parameter layout: カードのレイアウト。メディアを置いていなければ、カードの中のサムネイルを並べない（docs/quote-layout.md）。
    func embedMediaContent(of attachments: [MediaAttachment], cover: MediaCover?, seed: String, layout: QuoteLayout) -> MediaGridView.Content? {
        guard layout.parts.contains(.media) else { return nil }
        var content = mediaContent(of: attachments, cover: cover)
        let media = renderValues.quote.media
        content?.arrange(media.resolvedArrangement, seed: seed, media: media.post)
        return content
    }

    /// ぼかしを外す。同じ投稿をブーストした行と通知の行もまとめて再描画する。ぼかしと中身は同じ大きさのため、行の高さは変わらない。
    /// ほかの画面にもそろえるよう、セッションに知らせる。
    func revealMedia(of status: Status) {
        mediaCovers.reveal(status)
        reconfigureRows(showing: status)
        onChangeMediaCovers?(mediaCovers, status)
    }

    /// ぼかす。開くときと同じく、同じ投稿の行をまとめて再描画し、行の高さは変わらない。ほかの画面にもそろえる。
    func hideMedia(of status: Status) {
        mediaCovers.hide(status)
        reconfigureRows(showing: status)
        onChangeMediaCovers?(mediaCovers, status)
    }

    /// ほかの画面で開いたり隠したりした結果を受け取り、その投稿の行を再描画する。
    func applyMediaCovers(_ covers: MediaCovers, changed status: Status) {
        mediaCovers = covers
        // まだ開いていない画面は、開いたときにこの状態で描く。再描画のために画面を読み込ませない。
        guard isViewLoaded else { return }
        reconfigureRows(showing: status)
    }

    /// Xの投稿を読み終えた。その投稿へのリンクを出している行を再描画し、リンクカードをカードに替える。
    /// 行が伸びる分は、リンクカードが届いたときの差し替えと同じ時間のアニメーションでつなぐ。
    func applyXPost(id: String) {
        guard isViewLoaded, settings.expandsXPosts else { return }
        let ids = displayedItemIDs.filter { itemID in
            self.status(for: itemID).flatMap { XPostLink.postID(of: $0.displayed) } == id
        }
        reconfigureWhenShown(Set(ids)) { reconfigureShiftingRowsBelow($0, duration: tuning.value(of: TuningCatalog.linkCardTransitionDuration)) }
        // 読み終えたXの投稿の本文を訳す。
        if translations != nil, !ids.isEmpty, viewIfLoaded?.window != nil {
            requestTranslationsAroundVisibleRows()
        }
    }

    /// Xの投稿へのリンクを出す投稿なら、読み終えた投稿のカードを返す。まだなら読みに行き、読み終えるまではnilを返してリンクカードを出す。
    /// カードは引用の部品の場所に置くので、引用の部品を置かないレイアウトでは作らず、リンクカードのまま出す。
    /// `text`は、コピーや翻訳に渡す本文。本文が空白だけならnil。
    /// - Parameter translatesBody: 本文を自動翻訳の訳文で出してよい。
    func xPostContent(for status: Status, itemID: ItemID? = nil, translatesBody: Bool = true, base: UIListContentConfiguration) -> (content: EmbeddedPostView.Content, post: XPost, media: [MediaAttachment], url: URL, text: String?)? {
        let layout = layout(for: status, itemID: itemID)
        guard settings.expandsXPosts, layout.parts.contains(.quote), let xPosts, let id = XPostLink.postID(of: status) else { return nil }
        guard let post = xPosts.post(id: id) else {
            xPosts.request(id: id)
            return nil
        }
        // 投稿した人が閲覧注意を付けていれば、Xの添付ファイルもぼかす。ぼかしを外すと、投稿の添付ファイルと同じくそろって外れる。
        let quoteLayout = quoteLayout(spoilerOpened: true)
        let media = embedMediaContent(of: post.media, cover: mediaCover(for: status), seed: post.id, layout: quoteLayout)
        let text = post.text.plainText
        let translation = translatesBody ? embedTranslation(of: TranslationSource(post)) : nil
        return (postContentBuilder(for: status).xPost(post, layout: quoteLayout, translation: translation, media: media, base: base), post, media?.attachments ?? [], post.url, text.allSatisfy(\.isWhitespace) ? nil : text)
    }

    private func reconfigureRows(showing status: Status) {
        reconfigure(Set(itemIDs(showing: status)))
    }

    /// 添付ファイルのビューアで覆っている。ビューアは閉じる操作の間にタイムラインを透かすため、開いている間もタイムラインを画面に残す。
    /// 閉じ終えたときに報告し直せるよう、閉じている途中のビューアは数えない。
    /// ビューアはアプリ内のSafariのシートの上に表示されていることがあるため、モーダル表示の階層をたどって探す。
    var isCoveredByMediaViewer: Bool {
        var presented = presentedViewController
        while let current = presented {
            if let viewer = current as? MediaViewerController { return !viewer.isBeingDismissed }
            presented = current.presentedViewController
        }
        return false
    }

    /// 閉じるときは、タップした行のサムネイルへ戻す。同じ投稿とそのブーストが並んでいると、同じ添付ファイルのサムネイルが複数あるため。
    /// 開いている間にその行が再利用されたら、表示中の別の行から探す。
    /// - Parameter status: 添付ファイルの投稿。共有や保存の失敗を「最近の失敗」に残すときに添える。
    func openMedia(_ attachments: [MediaAttachment], at index: Int, of status: Status, from grid: MediaGridView) {
        openMedia(attachments, at: index, subject: OperationStatus.Subject(status), originServer: UserHandle.domain(ofAcct: status.account.acct)) { [weak self, weak grid] attachmentID in
            grid?.tile(for: attachmentID) ?? self?.visibleMediaTile(for: attachmentID)
        }
    }

    /// - Parameters:
    ///   - subject: 添付ファイルの投稿。プロフィールの画像ならnil。
    ///   - originServer: 投稿者のハンドルのサーバー。同じサーバーのユーザーならnil。
    ///   - sourceTile: 開閉の起点にするビューを返す。見つからなければnilを返し、画像を動かさずに薄くして開閉する。
    func openMedia(_ attachments: [MediaAttachment], at index: Int, subject: OperationStatus.Subject?, originServer: String? = nil, sourceTile: @escaping @MainActor (MediaAttachment.ID) -> (any MediaViewerSource)?) {
        // ビューアはタイムラインを残したまま覆うため、覆っている間は、取り直す投稿として見えていないことにする。閉じたら報告し直す。
        onVisibleUnsettledStatusesChange?([])
        MediaViewerOpener(store: mediaImages, tuning: tuning, transfers: mediaTransfers, notices: notices).open(
            attachments,
            at: index,
            subject: subject,
            // アプリ内のSafariのシートを出していれば、その上に重ねる。
            from: self,
            sourceTile: sourceTile,
            // タイムラインは裏に残ったままなので再表示の通知が来ない。開いている間に届いた新着を、閉じたタイミングで報告する。
            onDismiss: { [weak self] in self?.reportVisibleItems() },
            // Macの別のウィンドウのビューアは、元のウィンドウでこの画面を閉じたあとも残るため、この画面を通さずにセッションの開く処理を渡す。
            openURL: onOpenURL,
            originServer: originServer
        )
    }

    /// 添付ファイルのサムネイルを、表示中のセルから探す。開いている間にセルが再利用されても、閉じるときに今の位置を探せるようにする。
    private func visibleMediaTile(for attachmentID: MediaAttachment.ID) -> MediaTileView? {
        for cell in collectionView.visibleCells {
            let post = cell.contentView as? PostContentView
            let grids = [post?.mediaGrid, post?.embedMediaGrid, (cell.contentView as? NotificationContentView)?.mediaGrid]
            if let tile = grids.lazy.compactMap({ $0?.tile(for: attachmentID) }).first {
                return tile
            }
        }
        return nil
    }
}

extension MediaGridView.Content {
    /// `chosen`が本文の右に小さく出す並べ方なら、重ねて出す。重ね方は`seed`でばらつかせ、同じ投稿はどの行でも同じ形にする。
    @MainActor
    mutating func arrange(_ chosen: MediaArrangement, seed: String, media: PostPartAppearance.Media) {
        guard chosen == .besideBody else { return }
        arrangement = .stack(side: media.besideSide)
        stackSeed = seed
        tiltsStack = media.tiltsStackedPhotos
    }

    /// `attachments`を、今の設定とチューニングで並べるコンテンツ。添付ファイルがなければnil。タイムラインの外（編集履歴など）でも同じ描画方法にする。
    /// 説明にならない代替テキストは、ALTバッジにもビューアにも読み上げにも出さないよう、ここで除いておく。
    @MainActor
    /// - Parameter media: メディアグリッドが参照するメディア設定の項目。投稿行以外の画面でも、投稿のメディア設定から参照した値を渡す。
    static func make(of attachments: [MediaAttachment], cover: MediaCover?, media: PostPartAppearance.Media, settings: AppSettings, tuning: TuningStore, network: NetworkConditionsMonitor) -> Self? {
        guard !attachments.isEmpty else { return nil }
        return MediaGridView.Content(
            attachments: attachments.map { $0.filteringAltText(ignoresUseless: settings.ignoresUselessAltText) },
            cover: cover,
            tallestAspectRatio: media.tallestAspectRatio,
            thumbnailPolicy: network.thumbnailPolicy(settings: settings, tuning: tuning),
            spacing: media.tileSpacing,
            widestAspectRatio: media.widestAspectRatio,
            showsBadges: media.showsBadges
        )
    }
}
