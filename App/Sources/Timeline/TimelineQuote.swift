import SciaCore
import UIKit

extension TimelineViewController {
    /// 投稿の中の引用のカードと、その選択の処理。引用がなければnil。決まりは`docs/quote.md`。
    /// 引用元の注意書き、フィルターの警告、ぼかしは、引用元の投稿のIDで保持している状態を当てる。
    /// - Parameter itemID: この中身を置く行。注意書きを開閉したり、ブロックした人の引用元を開いたりしたときに、この行の画面上の位置を保つ。
    /// - Parameter translatesBody: 引用元の本文を自動翻訳の訳文で出してよい。
    func quoteEmbed(for status: Status, itemID: ItemID?, translatesBody: Bool = true, base: UIListContentConfiguration) -> (content: EmbeddedPostView.Content, actions: EmbedActions)? {
        let shown = quoteSourceChanges.applying(to: status.displayed)
        let filterWarnings = filterWarnings
        let builder = postContentBuilder(for: status)
        let layout = layout(for: status, itemID: itemID)
        guard layout.parts.contains(.quote) else { return nil }
        guard let display = QuoteDisplay(quoting: shown, isRevealed: quoteReveals.isRevealed(shown), verdict: { filterWarnings.verdict(for: $0) }) else { return nil }
        switch display {
        case .post(let quoted):
            // 注意書きを置いていなければ開く手段がないので、注意書きのある投稿では「注意書きを開いたとき」の子を出さない（docs/post-layout.mdの「部品を置かないとき」と同じ）。
            let placesSpoiler = settings.quoteLayout.parts.contains(.spoiler)
            let quoteLayout = quoteLayout(spoilerOpened: quoted.spoilerText.isEmpty || (placesSpoiler && !spoilerExpansion.isCollapsed(quoted)))
            var media = embedMediaContent(of: quoted.mediaAttachments, cover: mediaCover(for: quoted), seed: quoted.id, layout: quoteLayout)
            media?.originServer = UserHandle.domain(ofAcct: quoted.account.acct)
            let translation = translatesBody ? embedTranslation(of: TranslationSource(quoted)) : nil
            let spoiler = quoteLayout.parts.contains(.spoiler) ? spoiler(of: quoted, base: base, builder: builder, followsPostLayout: false) : nil
            var content = builder.quote(quoted, layout: quoteLayout, translation: translation, filterWarning: filterWarning(of: quoted, base: base), spoiler: spoiler, media: media, limitsCharacters: status.displayed.id != threadFocusID, base: base)
            content.truncation = longBodyExpansion.truncation(forBodyOf: quoted, isThreadFocus: status.displayed.id == threadFocusID, rule: quoteBodyTruncationRule)
            for part in content.wrappingParts {
                let limit = quoteLayout.lineLimit(of: part)
                content.textTruncations[part] = longBodyExpansion.truncation(forText: Self.quoteTextPartName(part), of: quoted, isThreadFocus: status.displayed.id == threadFocusID, rule: BodyTruncation(threshold: limit.threshold, lines: limit.truncatedLines))
            }
            var actions = EmbedActions()
            actions.open = { [weak self] view in
                guard let self else { return }
                recordOpenThread()
                let frame = view.convert(view.bounds, to: nil)
                // 引用元がさらに引用していると、その引用はIDだけで届いている。スレッドは選択した投稿を再読み込みしないため、
                // そのまま開くと、スレッドの中で入れ子の引用を出せない。再読み込みしてから開く。
                if quoted.quote != nil {
                    onOpenStatusID?(quoted.id, frame)
                } else {
                    onOpenThread?(quoted, frame)
                }
            }
            if let itemID {
                let open = actions.open
                actions.target = statusTarget(for: quoted, id: itemID) { view in
                    guard let embed = view as? EmbeddedPostView else { return }
                    open?(embed)
                }
                actions.accountTarget = userTarget(for: quoted.account, id: itemID)
            }
            if let media {
                actions.selectMedia = { [weak self] index, grid in
                    self?.openMedia(media.attachments, at: index, of: quoted, from: grid)
                }
            }
            actions.revealMedia = { [weak self] in self?.revealMedia(of: quoted) }
            actions.openLink = { [weak self] destination in self?.onOpenLink?(destination, quoted) }
            actions.openAccount = { [weak self] in self?.onOpenProfile?(quoted.account) }
            actions.toggleSpoiler = { [weak self] kind in self?.toggleSpoiler(kind, of: quoted, keeping: itemID) }
            actions.expandBody = { [weak self] in self?.expandBody(.status(quoted.id), keeping: itemID) }
            actions.expandText = { [weak self] part in self?.expandBody(.text(quoted.id, part: Self.quoteTextPartName(part)), keeping: itemID) }
            if case .link(let nestedID) = NestedQuote(quoted.quote) {
                actions.selectNote = { [weak self] _ in
                    guard let self else { return }
                    // 選択した行の位置にスレッドの投稿を置く。行が見えなくなっていれば、画面の上端に置く。
                    let cell = itemID.flatMap { self.cell(for: $0) }
                    self.onOpenStatusID?(nestedID, cell.map { $0.convert($0.bounds, to: nil) } ?? .zero)
                }
            }
            return (content, actions)
        case .concealed(let reason, _):
            let content = postContentBuilder.quotePlaceholder(id: shown.id, message: reason.title, revealTitle: PostTexts.revealQuote, layout: placeholderQuoteLayout, base: base)
            var actions = EmbedActions()
            actions.open = { [weak self] _ in self?.revealQuote(of: shown, keeping: itemID) }
            return (content, actions)
        case .unavailable(let reason):
            return (postContentBuilder.quotePlaceholder(id: shown.id, message: reason.title, revealTitle: nil, layout: placeholderQuoteLayout, base: base), EmbedActions())
        case .filtered:
            return (postContentBuilder.quotePlaceholder(id: shown.id, message: PostTexts.quoteFiltered, revealTitle: nil, layout: placeholderQuoteLayout, base: base), EmbedActions())
        }
    }

    /// 引用カードのテキストコンテナを展開した状態を保持するときのパーツ名。投稿レイアウトの同じ名前のパーツ（名前、ハンドル）と区別する。
    static func quoteTextPartName(_ part: QuoteLayoutPart) -> String {
        "quote." + part.rawValue
    }

    /// 引用のカードとXの投稿のカードのレイアウト。注意書きを開いているかで、出さない子を外す（docs/quote-layout.mdの「出すかどうか」）。
    /// 子を外す前に位置を付け、外したあとも編集画面のツリーの項目と結び付くようにする。
    func quoteLayout(spoilerOpened: Bool) -> QuoteLayout {
        let layout = showsLayoutGuides ? settings.quoteLayout.taggingGuides() : settings.quoteLayout
        // 警告は、子を外したあとに補う。外す前に補うと、警告を「注意書きを開いたとき」の子の中に置いたことになり、閉じている間に警告まで消えるため。
        return layout.showing(spoilerOpened: spoilerOpened, actionBarOpened: false).ensuringFilterWarning()
    }

    /// 表示できない引用カードのレイアウト。理由の文言は本文パーツの位置に出し、本文を置いていなければ一番下に出す（docs/quote-layout.mdの「部品」）。
    private var placeholderQuoteLayout: QuoteLayout {
        quoteLayout(spoilerOpened: true).ensuring(.body, before: [])
    }

    /// ブロックまたはミュートしているユーザーの引用元を開く。同じ投稿をブーストした行と通知の行もまとめて再描画し、選択した行の画面上の位置を保つ。
    func revealQuote(of status: Status, keeping anchorID: ItemID?) {
        quoteReveals.reveal(status)
        guard isViewLoaded else { return }
        let shownID = status.displayed.id
        let ids = displayedItemIDs.filter { self.status(for: $0)?.displayed.id == shownID }
        reconfigureShiftingRowsBelow(Set(ids), keeping: operatedAnchor(anchorID), duration: tuning.value(of: TuningCatalog.longBodyExpandDuration))
        requestEmbedTranslations()
    }

    /// カードに表示する引用元が替わったため、表示範囲が変わらなくても翻訳を再リクエストする。
    private func requestEmbedTranslations() {
        guard translations != nil, viewIfLoaded?.window != nil else { return }
        requestTranslationsAroundVisibleRows()
    }

    /// 受信後の引用元の変化を受け取り、その引用元を表示している行を再描画する。
    /// ユーザーの操作によらない変化でも、表示中の行の高さ変化は下の行ごとアニメーションでつなぐ（docs/quote.md）。
    func applyQuoteSourceChanges(_ changes: QuoteSourceChanges, affecting change: QuoteSourceChange) {
        quoteSourceChanges = changes
        // まだ開いていない画面は、開いたときにこの状態で描く。再描画のために画面を読み込ませない。
        guard isViewLoaded else { return }
        let ids = displayedItemIDs.filter { id in
            guard let quoted = self.status(for: id)?.displayed.quote?.quotedStatus else { return false }
            return switch change {
            case .status(let statusID): quoted.id == statusID || quoted.quote?.quotedStatusID == statusID
            case .account(let accountID): quoted.account.id == accountID
            }
        }
        reconfigureShiftingRowsBelow(Set(ids), duration: tuning.value(of: TuningCatalog.linkCardTransitionDuration))
        if !ids.isEmpty { requestEmbedTranslations() }
    }
}
