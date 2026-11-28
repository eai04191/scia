import SciaCore
import UIKit

extension TimelineViewController {
    /// 通知のセルの中身。種類ごとの組み方は`MastodonNotification.Layout`で決める。
    /// - Parameter itemID: この中身を置く行。注意書きを開閉したときに、この行の画面上の位置を保つ。
    func contentConfiguration(for notification: MastodonNotification, itemID: ItemID? = nil, base: UIListContentConfiguration) -> any UIContentConfiguration {
        let configuration = fullContentConfiguration(for: notification, itemID: itemID, base: base)
        guard isAppearancePreview else { return configuration }
        // プレビューの見本では、投稿と同じくリンクを選択する操作だけを残す。決まりはdocs/appearance.mdの「プレビュー」にある。
        switch configuration {
        case let post as PostContentConfiguration: return Self.keepingPreviewActions(post)
        case let header as NotificationContentConfiguration: return Self.keepingOnlyLinks(header)
        default: return configuration
        }
    }

    private func fullContentConfiguration(for notification: MastodonNotification, itemID: ItemID?, base: UIListContentConfiguration) -> any UIContentConfiguration {
        switch notification.layout {
        case .post:
            guard let status = notification.status else { return headerOnlyConfiguration(for: notification, itemID: itemID, base: base) }
            return postConfiguration(for: notification, status: status, itemID: itemID, base: base)
        case .quoted:
            guard let status = notification.status else { return headerOnlyConfiguration(for: notification, itemID: itemID, base: base) }
            return quotedConfiguration(for: notification, status: status, itemID: itemID, base: base)
        case .headerOnly:
            return headerOnlyConfiguration(for: notification, itemID: itemID, base: base)
        }
    }

    /// プレビューの見本の通知で、再掲する投稿の本文のリンクを選択する操作だけを残す。
    /// ほかの操作（サムネイル、注意書きの開閉、誰が何をしたかの行やアバター、「ほか3人」など）は、見本を変えたり別の画面を開いたりするので外す。
    private static func keepingOnlyLinks(_ configuration: NotificationContentConfiguration) -> NotificationContentConfiguration {
        var kept = configuration
        kept.onSelectMedia = nil
        kept.onRevealMedia = nil
        kept.onToggleSpoiler = nil
        kept.onOpenAccount = nil
        kept.accountTarget = nil
        kept.groupAccountTargets = []
        kept.onOpenGroupAccount = nil
        kept.onOpenGroupAccounts = nil
        return kept
    }

    /// メンションや投票の終了など、投稿を読む通知。投稿として扱い、投稿の部品は「投稿の見た目」で描く。
    /// 誰が何をしたかを示す通知のコンテキストだけは、通知のための部品なので「通知の見た目」で描く。
    /// 投稿した人は通知を送った人と同じで、下の名前の行にアバターが出るため、上の行にはアバターを出さない。
    private func postConfiguration(for notification: MastodonNotification, status: Status, itemID: ItemID?, base: UIListContentConfiguration) -> PostContentConfiguration {
        var configuration = contentConfiguration(for: status, itemID: itemID, translatesBody: false, base: base)
        let appearance = NotificationAppearance(notification.type)
        let typography = renderValues.typography
        let renderer = RichTextRenderer(font: typography.font(.notificationContext), textColor: .secondaryLabel, settings: settings, text: renderValues.notification.context.text, emojiImages: emojiImages)
        // 言い回しはアプリの文言なので、言語を外し、ウィンドウに付けたアプリの言語で描く。
        func phrase(_ string: String) -> NSAttributedString {
            let rendered = NSMutableAttributedString(attributedString: renderer.render(.plain(string, emojis: [])))
            RichTextRenderer.removeLanguage(from: rendered)
            return rendered
        }
        let text = NSMutableAttributedString(attributedString: phrase(appearance.phrase.before))
        if appearance.phrase.includesName {
            text.append(renderer.render(.plain(settings.userDisplays.display(of: notification.account, in: settings).name, emojis: settings.userDisplays.display(of: notification.account, in: settings).emojis)))
        }
        text.append(phrase(appearance.phrase.after))
        configuration.context = PostContentConfiguration.Context(
            symbolName: appearance.symbolName,
            symbolColor: appearance.color,
            notificationSymbolFont: typography.font(.notificationSymbol),
            avatar: nil,
            text: text,
            accessibilityText: text.string,
            accountName: settings.userDisplays.display(of: notification.account, in: settings).name
        )
        // 通知のコンテキストは投稿の部品「コンテキストの文字」に描くが、カスタム絵文字を動かすかは「通知の見た目」の「コンテキスト」のテキストで決める。
        if renderValues.notification.context.text.emojis.animatesCustom {
            configuration.animatedEmojiParts.insert(.contextText)
        } else {
            configuration.animatedEmojiParts.remove(.contextText)
        }
        postContentBuilder(for: status, itemID: itemID).placeLayout(in: &configuration, placesActionBar: configuration.actionBar != nil)
        configuration.onOpenContextAccount = { [weak self] in self?.onOpenProfile?(notification.account) }
        configuration.contextTarget = userTarget(for: notification.account, id: .notification(notification.id))
        return configuration
    }

    /// お気に入りやブーストなど、自分の投稿の再掲になる通知。誰が何をしたかの行を目立たせ、本文は控えめな色で、段落と改行を詰めて短く切り、
    /// 添付ファイルは小さなサムネイルを1列だけ並べる。引用はカードを出さず、引用のある投稿であることを示す1行にする。
    /// 再掲の縮めた形は通知のためのものなので、大きさと余白は「通知の見た目」で決める。注意書きのボックスは、投稿と同じ部品を使う。
    private func quotedConfiguration(for notification: MastodonNotification, status: Status, itemID: ItemID?, base: UIListContentConfiguration) -> NotificationContentConfiguration {
        let shown = status.displayed
        let typography = renderValues.typography
        let bodyFont = typography.font(.notificationQuotedBody)
        // 注意書きを置いていなければ開く手段がないので、注意書きのある投稿では「注意書きを開いたとき」の子を出さない（docs/post-layout.mdの「部品を置かないとき」と同じ）。
        let placesSpoiler = settings.notificationLayout.parts.contains(.spoiler)
        let layout = notificationLayout(spoilerOpened: shown.spoilerText.isEmpty || (placesSpoiler && !spoilerExpansion.isCollapsed(status)))
        // レイアウトに置いた部品だけを組み立てる。置いていない部品は、画像も読まない。
        let placed = Set(layout.parts)
        var media = placed.contains(.thumbnails) ? mediaContent(for: status) : nil
        let thumbnails = renderValues.notification.thumbnails
        media?.arrangement = .strip(side: thumbnails.size)
        media?.spacing = thumbnails.spacing
        var body = PostBodyContent(
                // 再掲するのは自分の投稿で、フィルターは自分の投稿に警告を出さない（`StatusFiltering.verdict`）ので、警告は組み立てない。
                spoiler: placed.contains(.spoiler) ? spoiler(of: status, base: base, color: .secondaryLabel, font: bodyFont, text: renderValues.notification.body.text, followsPostLayout: false) : nil,
                text: placed.contains(.body) ? postContentBuilder.body(of: shown, base: base, color: .secondaryLabel, font: bodyFont, text: renderValues.notification.body.text, joinsLines: true) : NSAttributedString(),
                truncation: longBodyExpansion.truncation(forBodyOf: status, isThreadFocus: false, rule: BodyTruncation(threshold: layout.lineLimit(of: .body).threshold, lines: layout.lineLimit(of: .body).truncatedLines)),
                media: media,
                mediaSpacing: 0,
                statusID: shown.id,
                hashtagAccount: shown.account,
                // 再掲では引用のカードを出さず、引用のある投稿であることだけを、一番下の1行で示す。
                filterNote: shown.quote == nil || !placed.contains(.quoteNote) ? nil : postContentBuilder.quoteNote(font: typography.font(.notificationQuotedNote))
            )
        body.truncationEnding = layout.lineLimit(of: .body).ending
        body.truncationFadeWidth = CGFloat(layout.lineLimit(of: .body).fadeWidth)
        body.isSingleLine = layout.singleLineParts.contains(.body)
        if body.isSingleLine {
            body.truncation = nil
        }
        // 閉じた注意書きで隠すものは、注意書きの開閉を当てたレイアウトで外してある。投稿の行と同じく、レイアウトの「表示」に任せる。
        body.spoilerHidesContent = false
        var configuration = headerConfiguration(for: notification, body: body, layout: layout, base: base)
        configuration.bodyKind = .quotedPost
        placeTextContainers(in: &configuration, for: notification, itemID: itemID, layout: layout)
        configuration.reactionGlow = postContentBuilder.reactionGlow(for: shown)
        configuration.onOpenLink = { [weak self] destination in self?.onOpenLink?(destination, shown) }
        configuration.onToggleSpoiler = { [weak self] kind in self?.toggleSpoiler(kind, of: status, keeping: itemID) }
        configuration.animatesTextEdit = isShiftingRows
        if let media {
            configuration.onSelectMedia = { [weak self] index, grid in
                self?.openMedia(media.attachments, at: index, of: shown, from: grid)
            }
            configuration.onRevealMedia = { [weak self] in
                self?.revealMedia(of: shown)
            }
        }
        return configuration
    }

    /// フォローなど、誰が何をしたかの行だけの通知。誰からかが分かるよう、名前の下にハンドルを添える。
    /// ハンドルは誰が何をしたかの行の続きなので、再掲する投稿より詰めて置く。
    /// まとめた行では、並べたアバターで誰からかが分かるため、ハンドルを添えない。
    private func headerOnlyConfiguration(for notification: MastodonNotification, itemID: ItemID?, base: UIListContentConfiguration) -> NotificationContentConfiguration {
        let layout = notificationLayout(spoilerOpened: true)
        if notification.isGroup || !layout.parts.contains(.handle) {
            var configuration = headerConfiguration(for: notification, body: PostBodyContent(text: NSAttributedString(), mediaSpacing: 0), layout: layout, base: base)
            placeTextContainers(in: &configuration, for: notification, itemID: itemID, layout: layout)
            return configuration
        }
        let acct = RichTextRenderer(
            font: renderValues.typography.font(.notificationAccount), textColor: .secondaryLabel, settings: settings, text: renderValues.notification.handle.text,
            emojiImages: emojiImages
        ).render(.plain("@\(notification.account.acct)", emojis: []))
        var configuration = headerConfiguration(
            for: notification,
            // ハンドルの下には添付ファイルを置かないため、本文と添付ファイルのあいだの余白は使われない。
            body: PostBodyContent(text: acct, mediaSpacing: 0),
            layout: layout,
            base: base
        )
        configuration.bodyKind = .account
        let limit = layout.lineLimit(of: .handle)
        configuration.body.isSingleLine = layout.singleLineParts.contains(.handle)
        configuration.body.truncationEnding = limit.ending
        configuration.body.truncationFadeWidth = CGFloat(limit.fadeWidth)
        configuration.body.truncation = configuration.body.isSingleLine || longBodyExpansion.isExpanded(.notificationText(notification.id, part: NotificationLayoutPart.handle.rawValue))
            ? nil : BodyTruncation(threshold: limit.threshold, lines: limit.truncatedLines)
        placeTextContainers(in: &configuration, for: notification, itemID: itemID, layout: layout)
        return configuration
    }

    /// 文字のコンテナ（誰が何をしたかの行、ハンドル、本文）に、インラインの子をつなぎ、行数の決まりを当てる（docs/text-container.md）。
    /// 広げた状態は、投稿を再掲する行では投稿と部品の組で、投稿のない行では通知と部品の組で覚える。本文は投稿の本文と同じく投稿で覚える。
    /// - Parameter itemID: この中身を置く行。「続きを読む」で広げたときに、この行の画面上の位置を保つ。
    private func placeTextContainers(in configuration: inout NotificationContentConfiguration, for notification: MastodonNotification, itemID: ItemID?, layout: NotificationLayout) {
        let headerLimit = layout.lineLimit(of: .header)
        let headerKey: LongBodyExpansion.Key = notification.status.map { .text($0.displayed.id, part: NotificationLayoutPart.header.rawValue) }
            ?? .notificationText(notification.id, part: NotificationLayoutPart.header.rawValue)
        configuration.headerIsSingleLine = layout.singleLineParts.contains(.header)
        configuration.headerTruncationEnding = headerLimit.ending
        configuration.headerTruncationFadeWidth = CGFloat(headerLimit.fadeWidth)
        let headerRule = BodyTruncation(threshold: headerLimit.threshold, lines: headerLimit.truncatedLines)
        configuration.headerTruncation = if let status = notification.status {
            longBodyExpansion.truncation(forText: NotificationLayoutPart.header.rawValue, of: status, isThreadFocus: false, rule: headerRule)
        } else {
            longBodyExpansion.isExpanded(headerKey) ? nil : headerRule
        }
        let statusID = notification.status?.displayed.id
        configuration.onExpandText = { [weak self] part in
            switch part {
            case .header: self?.expandBody(headerKey, keeping: itemID)
            case .body: if let statusID { self?.expandBody(.status(statusID), keeping: itemID) }
            case .handle: self?.expandBody(.notificationText(notification.id, part: part.rawValue), keeping: itemID)
            case .symbol, .groupAvatars, .spoiler, .thumbnails, .quoteNote: break
            }
        }
        let textPart: NotificationLayoutPart? = switch configuration.bodyKind {
        case .account: .handle
        case .quotedPost: .body
        case .none: nil
        }
        let symbol = UIImage(systemName: configuration.symbolName, withConfiguration: UIImage.SymbolConfiguration(font: configuration.metrics.symbolFont)).map { image in
            let text = NSMutableAttributedString(attachment: NSTextAttachment(image: image.withRenderingMode(.alwaysTemplate)))
            text.addAttributes([.font: configuration.metrics.symbolFont, .foregroundColor: configuration.symbolColor], range: NSRange(location: 0, length: text.length))
            return text as NSAttributedString
        }
        // つなぐ前の文字。子の文字は、親につないだ文字ではなく、部品のもとの文字から作る。
        let header = configuration.header
        let bodyText = configuration.body.text
        func own(_ part: NotificationLayoutPart) -> NSAttributedString? {
            switch part {
            case .header: header
            case .symbol: symbol
            case .handle, .body: part == textPart && bodyText.length > 0 ? bodyText : nil
            case .groupAvatars, .spoiler, .thumbnails, .quoteNote: nil
            }
        }
        let spacing = { [settings] (level: SpacingScale.Level) in CGFloat(settings.layoutSpacing(level)) }
        let inlineParts = Set(layout.parts).intersection(NotificationLayoutPart.textParts).flatMap { parent in
            layout.child(of: parent).flatMap { InlineItem($0, spacing: spacing) }?.parts ?? []
        }
        // 最大文字数は、行数と同じく、注意書きのある投稿では切らない（docs/text-container.mdの「文字のコンテナ」）。
        let limitsCharacters = notification.status?.displayed.spoilerText.isEmpty ?? true
        var setsHeaderSpokenText = false
        func limited(_ part: NotificationLayoutPart) -> NSAttributedString? {
            let limit = layout.characterLimit(of: part)
            guard let text = own(part), limitsCharacters, limit.limitsCharacters else { return own(part) }
            return text.limitingCharacters(limit) ?? text
        }
        for parent in [NotificationLayoutPart.header] + [textPart].compactMap({ $0 }) {
            let item = layout.child(of: parent).flatMap { InlineItem($0, spacing: spacing) }
            guard item != nil || (limitsCharacters && layout.characterLimit(of: parent).limitsCharacters) else { continue }
            // 本文をインラインの子にしたときは、「テキストを選択」で本文の部分だけを選べるよう、印を付ける。
            func compose(_ text: (NotificationLayoutPart) -> NSAttributedString?) -> NSAttributedString {
                let composed = item.map { item in
                    item.composed(own: text(parent)) { part in part == .body && textPart == .body ? text(part)?.markingInlineBody : text(part) }
                } ?? text(parent)
                return composed ?? NSAttributedString()
            }
            let composed = compose(limited)
            // 読み上げでは、最大文字数で切る前の全文を読む。
            let whole = compose(own)
            if parent == .header {
                configuration.header = composed
                if configuration.headerAccessibilityText == nil, whole.string != composed.string {
                    configuration.headerAccessibilityText = whole.string
                    setsHeaderSpokenText = true
                }
            } else {
                configuration.body.text = composed
                if whole.string != composed.string {
                    configuration.body.untruncatedText = whole
                }
            }
        }
        // ほかの文字のコンテナの中に置いた部品は、自分の場所には描かない。
        // ほかの文字のコンテナの中に置いた部品の全文は、置いた先の読み上げで読むので、自分の場所では読まない。
        if inlineParts.contains(.header) {
            configuration.header = NSAttributedString()
            if setsHeaderSpokenText {
                configuration.headerAccessibilityText = nil
            }
        }
        if let textPart, inlineParts.contains(textPart) {
            configuration.body.text = NSAttributedString()
            configuration.body.untruncatedText = nil
        }
    }

    private func headerConfiguration(
        for notification: MastodonNotification,
        body: PostBodyContent,
        layout: NotificationLayout,
        base: UIListContentConfiguration
    ) -> NotificationContentConfiguration {
        let reads = renderValues.notification
        let appearance = NotificationAppearance(notification.type)
        let font = renderValues.typography.font(.notificationHeader)
        let nameRenderer = RichTextRenderer(font: font, textColor: base.textProperties.color, settings: settings, text: reads.header.text, emojiImages: emojiImages)
        // 言い回しはアプリの文言なので、言語を付けず、ウィンドウに付けたアプリの言語で描く。
        let phraseAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
        let reactionEmoji = notification.type == .emojiReaction ? notification.reactionEmoji : nil
        // 付けた絵文字は、名前と同じ大きさで文の中に描く。カスタム絵文字は画像で描く。
        let emojiText = reactionEmoji.map { emoji in
            emoji.customEmoji.map { ":\($0.shortcode):" } ?? (emoji.isCustom ? ":\(emoji.name):" : emoji.name)
        }
        let otherAccountCount = notification.isGroup ? notification.notificationsCount - 1 : nil
        let sentence = PostTexts.notificationHeader(
            appearance,
            name: settings.userDisplays.display(of: notification.account, in: settings).name,
            otherAccountCount: otherAccountCount,
            reactionEmoji: emojiText
        )
        // 文の中の名前、ほかの人の数、絵文字を、それぞれの描き方で描いた部分に置き換える。ほかの部分は言い回しの色で描く。
        var parts: [(range: Range<String.Index>, text: NSAttributedString)] = []
        if let range = sentence.name {
            let name = NSMutableAttributedString()
            // まとめた行では、名前の前にアバターを差し込まず、行の上にアバターを並べる。
            if !notification.isGroup {
                name.append(avatarAttachment(of: notification.account, font: font))
            }
            name.append(nameRenderer.render(.plain(settings.userDisplays.display(of: notification.account, in: settings).name, emojis: settings.userDisplays.display(of: notification.account, in: settings).emojis)))
            parts.append((range, name))
        }
        if let range = sentence.otherAccounts {
            var linkAttributes = phraseAttributes
            linkAttributes[.foregroundColor] = base.textProperties.color
            linkAttributes[.groupAccountsLink] = true
            parts.append((range, NSAttributedString(string: String(sentence.text[range]), attributes: linkAttributes)))
        }
        if let range = sentence.reactionEmoji, let emoji = reactionEmoji, let emojiText {
            parts.append((range, nameRenderer.render(.plain(emojiText, emojis: emoji.customEmoji.map { [$0] } ?? []))))
        }
        let header = NSMutableAttributedString()
        var cursor = sentence.text.startIndex
        for part in parts.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            header.append(NSAttributedString(string: String(sentence.text[cursor..<part.range.lowerBound]), attributes: phraseAttributes))
            header.append(part.text)
            cursor = part.range.upperBound
        }
        header.append(NSAttributedString(string: String(sentence.text[cursor...]), attributes: phraseAttributes))
        var configuration = NotificationContentConfiguration(
            symbolName: appearance.symbolName,
            symbolColor: appearance.color,
            header: header,
            body: body,
            metrics: NotificationContentConfiguration.Metrics(
                // 行の余白とアバターの列は、同じタイムラインに並ぶメンションなどの投稿の行と文字の列を揃えるため、「投稿の見た目」に従う。
                margins: PostRenderSettings.Values.margins(reads.row.margins),
                avatarSize: reads.row.avatarSize,
                headerFont: font,
                symbolFont: renderValues.typography.font(.notificationSymbol),
                symbolSpacing: reads.symbol.spacing,
                avatarSpacing: settings.layoutSpacing(.s2),
                groupAvatarSize: reads.groupAvatars.size,
                groupAvatarSpacing: reads.groupAvatars.spacing
            ),
            mediaImages: mediaImages,
            avatarImages: avatarImages,
            // 誰が何をしたかの行と再掲する本文で同じストアを使う。どちらかが動かせば渡し、動かさないテキストの絵文字は、描き手が動かさない印を付ける。
            emojiImages: [reads.header.text, reads.body.text].contains { $0.emojis.animatesCustom } ? emojiImages : nil
        )
        configuration.layoutNode = layout.stackNode { CGFloat(settings.layoutSpacing($0)) }
        if let emoji = reactionEmoji {
            // カスタム絵文字は画像の文字で読めないので、本文と同じくショートコードで読む。
            configuration.headerAccessibilityText = PostTexts.notificationHeader(
                appearance,
                name: settings.userDisplays.display(of: notification.account, in: settings).name,
                otherAccountCount: otherAccountCount,
                reactionEmoji: emoji.isCustom ? ":\(emoji.name):" : emoji.name
            ).text
        }
        if appearance.phrase.includesName {
            configuration.accountName = settings.userDisplays.display(of: notification.account, in: settings).name
            configuration.onOpenAccount = { [weak self] in self?.onOpenProfile?(notification.account) }
            configuration.accountTarget = userTarget(for: notification.account, id: .notification(notification.id))
        }
        if notification.isGroup {
            let accounts = notification.sampleAccounts
            configuration.groupAvatars = layout.parts.contains(.groupAvatars) ? accounts.map { avatarContent(of: $0, appearance: renderValues.notification.groupAvatars.avatar) } : []
            configuration.groupAccountNames = accounts.map { settings.userDisplays.display(of: $0, in: settings).name }
            configuration.onOpenGroupAccount = { [weak self] index in
                guard accounts.indices.contains(index) else { return }
                self?.onOpenProfile?(accounts[index])
            }
            configuration.onOpenGroupAccounts = { [weak self] in self?.onOpenGroupAccounts?(notification) }
            configuration.groupAccountTargets = accounts.map { userTarget(for: $0, id: .notification(notification.id)) }
        }
        return configuration
    }
}

extension TimelineViewController {
    /// 通知の行のレイアウト。注意書きを開いているかで、出さない子を外す（docs/notification-layout.mdの「出すかどうか」）。
    /// 子を外す前に位置を付け、外したあとも編集画面の木の項目と結び付くようにする。
    func notificationLayout(spoilerOpened: Bool) -> NotificationLayout {
        let layout = settings.notificationLayout
        return (showsLayoutGuides ? layout.taggingGuides() : layout).showing(spoilerOpened: spoilerOpened, actionBarOpened: false)
    }

    /// 通知を送った人の名前の前に置くアバター。行の上下の中央に置き、そうすると字面の下端より下に出る大きさなら、下端を字面の下端に揃えて上へ伸ばす。
    /// 下に続く本文は字面の下端から測って置くので、それより下へ出ると、余白が設定より狭くなったり重なったりするため。
    /// 届くまでは同じ大きさの灰色で場所を取っておく。
    /// サーバーがアバターのURLを返さなかったときも、灰色のままにする。大きさを0にしたときは、アバターもすき間も置かない。
    private func avatarAttachment(of account: Account, font: UIFont) -> NSAttributedString {
        let side = headerAvatarSide
        guard side > 0 else { return NSAttributedString() }
        let content = avatarContent(of: account, appearance: renderValues.notification.header.avatar)
        let image = notificationAvatarKey(of: account, side: side).flatMap(avatarImages.requestImage(for:))
        let attachment = AvatarTextAttachment()
        attachment.source = image
        attachment.image = Self.shapedAvatar(image, side: side, shape: content.shape)
        attachment.bounds = CGRect(x: 0, y: max((font.ascender + font.descender - side) / 2, -font.pointSize * GlyphMetrics.emBoxDescent), width: side, height: side)
        let string = NSMutableAttributedString(attachment: attachment)
        // 行の上の余白は、最初の文字の書体と絵文字の上端から測る（`GlyphMetrics.textTopInset(of:)`）。文はアバターから始まることがあるので、書体を付けておく。
        string.addAttribute(.font, value: font, range: NSRange(location: 0, length: string.length))
        // 画像の添付の文字には字送りが効かないので、後ろに空白を置き、空白の幅を差し引いた字送りで、gapを設定の値にする。
        let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        let spacing = renderValues.notification.header.avatarNameSpacing
        string.append(NSAttributedString(string: " ", attributes: [.font: font, .kern: spacing - spaceWidth]))
        return string
    }

    /// 名前の前に置くアバターの一辺。
    private var headerAvatarSide: CGFloat {
        renderValues.notification.header.avatarSize
    }

    /// 通知の組み方ごとに、`contentConfiguration(for:itemID:base:)`が描くアバター。
    func avatarKeys(for notification: MastodonNotification) -> [AvatarImageKey] {
        // 投稿として組む通知は、投稿と同じアバターを出し、誰が何をしたかの行にはアバターを出さない。
        if case .post = notification.layout, let status = notification.status {
            return avatarKeys(for: status)
        }
        guard NotificationAppearance(notification.type).phrase.includesName else { return [] }
        // レイアウトに置いていない部品のアバターは出さないので、読まない。
        let placed = Set(settings.notificationLayout.parts)
        if notification.isGroup {
            guard placed.contains(.groupAvatars) else { return [] }
            let side = renderValues.notification.groupAvatars.size
            guard side > 0 else { return [] }
            return notification.sampleAccounts.compactMap { account in
                let content = avatarContent(of: account, appearance: renderValues.notification.groupAvatars.avatar)
                return content.url.map { AvatarView.key(url: $0, animates: content.animates, side: side, scale: traitCollection.displayScale) }
            }
        }
        let side = headerAvatarSide
        guard side > 0, placed.contains(.header) else { return [] }
        return notificationAvatarKey(of: notification.account, side: side).map { [$0] } ?? []
    }

    /// 名前の前に差し込むアバターの画像。文字に描き込むため、動くアバターでも先頭のコマで止める。URLがなければnil。
    private func notificationAvatarKey(of account: Account, side: CGFloat) -> AvatarImageKey? {
        avatarContent(of: account, appearance: renderValues.notification.header.avatar).url.map { url in
            AvatarView.key(url: url, animates: false, side: side, scale: traitCollection.displayScale)
        }
    }

    private static func shapedAvatar(_ image: UIImage?, side: CGFloat, shape: AvatarShape) -> UIImage {
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let format = UIGraphicsImageRendererFormat.preferred()
        let mask = AvatarIcon.shapeImage(size: rect.size, cornerRadius: shape.cornerRadius(side: side), format: format)
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            if let image, image.size.width > 0, image.size.height > 0 {
                // 正方形でない画像は、短い辺に合わせて中央を切り抜く。
                let scale = side / min(image.size.width, image.size.height)
                let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
            } else {
                UIColor.secondarySystemFill.setFill()
                UIRectFill(rect)
            }
            mask.draw(in: rect, blendMode: .destinationIn, alpha: 1)
        }
    }
}

extension NotificationAppearance {
    /// 通知の種類のアイコンの色。
    var color: UIColor {
        switch tint {
        case .accent: .tintColor
        case .green: .systemGreen
        case .orange: .systemOrange
        case .secondary: .secondaryLabel
        }
    }
}

/// 名前の前のアバターの添付。角を丸めて描き直した画像のほかに、ストアから受け取った元のアバターを持つ。
/// ストアは、ほかで持たれている画像を使用中として捨てずに返すので、行が出ている間に元のアバターを持っていないと、
/// メモリ警告で手放したあと、行を組み直すたびに灰色に戻して再読み込みするため（docs/image-loading.mdの「メモリに持つ画像」）。
private final class AvatarTextAttachment: NSTextAttachment {
    var source: UIImage?
}

extension TimelineViewController {
    /// 文字に付ける言語。人が書いた文字は、選んだ漢字の字形で描く。ほかの文字は端末の言語で描く（docs/appearance.mdの「設定の画面の作り方」）。
    /// - Parameter textLanguage: 文字に付いた言語（投稿の言語など）。
    static func glyphIdentifier(_ text: TextAppearance, textLanguage: String? = nil) -> String {
        (text.glyphLanguage ?? .automatic).identifier(textLanguage: textLanguage, preferredLanguages: Locale.preferredLanguages)
    }
}
