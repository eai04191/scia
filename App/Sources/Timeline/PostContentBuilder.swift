import SciaCore
import UIKit

/// 投稿のセルの中身を、今のチューニングと設定から組み立てる。タイムラインと、設定画面の見本の投稿で同じ見た目にするために分けている。
@MainActor
struct PostContentBuilder {
    let tuning: TuningStore
    let renderSettings: PostRenderSettings
    private var settings: AppSettings { renderSettings.settings }
    private var values: PostRenderSettings.Values { renderSettings.read() }
    let emojiImages: EmojiImageStore<UIImage>
    let mediaImages: MediaImageStore<UIImage>
    let avatarImages: AvatarImageStore<UIImage>
    /// タイムラインの投稿の本文を先に作っておく部品。あれば、作っておいた本文を使う。
    var preparedBodies: BodyTextPreparer?
    /// 設定と違う見た目の選択肢で組むときに渡す。スレッドで開いた投稿は、表示しない設定にした部品も出すため。
    var appearanceOverride: AppearanceChoices?

    /// 設定と違うレイアウトで組むときに渡す。スレッドで開いた投稿は、選んでいれば標準のレイアウトで組む（docs/post-layout.md）。
    var layoutOverride: PostLayout?

    /// 組むときの見た目の選択肢。
    var appearance: AppearanceChoices {
        appearanceOverride ?? values.appearance
    }

    /// 組むときのレイアウト。
    var layout: PostLayout {
        layoutOverride ?? values.layout
    }

    /// レイアウトに置いた部品。置いていない部品は、組み立てず、画像も読まない。
    var placed: Set<PostLayoutPart> {
        Set(layout.parts)
    }

    /// レイアウトのすき間の段の長さ。
    func spacing(_ level: SpacingScale.Level) -> CGFloat {
        CGFloat(values.spacing[level] ?? level.value())
    }

    /// タップしたときの処理と添付ファイルは含めない。タイムラインでは呼び出し側が足す。
    /// - Parameter isPinned: プロフィールの上に置く、固定された投稿。前置きに固定されていることを出す。
    /// - Parameter replyLabel: 前置きに出す返信のラベル。固定された投稿とブーストでは、そのことを示す前置きを優先し、ラベルは出さない。
    /// - Parameter translation: 本文を原文の代わりに描く訳文。
    /// - Parameter isTranslating: 本文の訳文を待っている。
    func configuration(for status: Status, isPinned: Bool = false, replyLabel: ReplyLabel? = nil, translation: RichText? = nil, isTranslating: Bool = false, base: UIListContentConfiguration) -> PostContentConfiguration {
        let values = values
        let shown = status.displayed
        let typography = values.typography
        let placed = placed
        let nameEmojis = emojiSettings(of: .name)
        let contextEmojis = emojiSettings(of: .contextText)
        let metrics = PostContentConfiguration.Metrics(
            margins: values.rowMargins,
            avatarSize: (placed.contains(.avatar) ? values.value(of: AppearanceCatalog.avatarSize) : 0),
            boosterAvatarSize: values.value(of: AppearanceCatalog.boosterAvatarSize),
            avatarSpacing: (placed.contains(.avatar) ? spacing(.s2) : 0),
            contextSpacing: spacing(.s2),
            replyLineWidth: values.value(of: AppearanceCatalog.replyLineWidth),
            replyLineGap: values.value(of: AppearanceCatalog.replyLineGap),
            nameBodySpacing: spacing(.s2),
            bodyMediaSpacing: spacing(.s3),
            nameMediaSpacing: spacing(.s2),
            bodyLinkCardSpacing: spacing(.s3),
            bodyPollSpacing: spacing(.s3),
            namePartsSpacing: spacing(.s1),
            nameTimeSpacing: spacing(.s2),
            nameFont: typography.font(.namePrimary),
            timeFont: typography.font(.time),
            // 前置きは、ブーストならブーストした人の名前の文字、返信と固定ならラベルの文字で描く。
            contextFont: typography.font(status.reblog != nil ? .context : .contextLabel),
            contextSymbolFont: typography.font(.contextSymbol),
            visibilityFont: typography.font(.visibility),
            editedFont: typography.font(.edited),
            attachmentSymbolsFont: typography.font(.attachmentSymbols),
            visibilitySymbolSpacing: spacing(.s1),
            editedMarkSpacing: 0,
            filterNoteSpacing: spacing(.s3),
            bodyEmbedSpacing: spacing(.s3),
            reactionsSpacing: spacing(.s3),
            reactionStyle: reactionStyle(typography: typography),
            actionBarSpacing: spacing(.s3)
        )
        let language = settings.glyphLanguageIdentifier()
        let primaryRenderer = RichTextRenderer(font: metrics.nameFont, textColor: base.textProperties.color, settings: settings, emojiScale: nameEmojis.custom, unicodeEmojiScale: nameEmojis.unicode, showsCustomEmojis: nameEmojis.shows, emojiImages: emojiImages, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: .name), language: language)
        let secondaryRenderer = RichTextRenderer(font: typography.font(.nameSecondary), textColor: .secondaryLabel, settings: settings, emojiScale: nameEmojis.custom, unicodeEmojiScale: nameEmojis.unicode, showsCustomEmojis: nameEmojis.shows, emojiImages: emojiImages, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: .name), language: language)
        let contextRenderer = RichTextRenderer(font: metrics.contextFont, textColor: .secondaryLabel, settings: settings, emojiScale: contextEmojis.custom, unicodeEmojiScale: contextEmojis.unicode, showsCustomEmojis: contextEmojis.shows, emojiImages: emojiImages, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: .contextText), language: language)
        let contextSecondaryRenderer = RichTextRenderer(font: typography.font(.contextSecondary), textColor: .secondaryLabel, settings: settings, emojiScale: contextEmojis.custom, unicodeEmojiScale: contextEmojis.unicode, showsCustomEmojis: contextEmojis.shows, emojiImages: emojiImages, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: .contextText), language: language)
        // 前置きの文字を置かないレイアウトでは、ブーストした人の名前を組み立てない。組み立てると、名前のカスタム絵文字の画像を読む。
        let boosterContext = {
            let booster = settings.userDisplays.display(of: status.account, in: settings)
            let boosterName = placed.contains(.contextText) ? Self.joined(spacing: values.value(of: AppearanceCatalog.contextPartsSpacing), appearance.contextNameStyle.parts.enumerated().map { index, part in
                let renderer = index == 0 ? contextRenderer : contextSecondaryRenderer
                return switch part {
                case .displayName: renderer.render(.plain(booster.name, emojis: booster.emojis))
                case .acct: renderer.render(.plain("@\(status.account.acct)", emojis: []))
                }
            }) : (text: NSAttributedString(), secondaryRange: nil)
            return PostContentConfiguration.Context(
                symbolName: "arrow.2.squarepath",
                avatar: placed.contains(.boosterAvatar) ? avatarContent(of: status.account) : nil,
                text: boosterName.text,
                secondaryRange: boosterName.secondaryRange,
                accessibilityText: PostTexts.boosted(by: booster.name),
                accountName: booster.name
            )
        }
        // レイアウトに置いていない名前とハンドルは、組み立てない。組み立てると、名前のカスタム絵文字の画像を読む。
        let display = settings.userDisplays.display(of: shown.account, in: settings)
        let name = placed.contains(.name) ? primaryRenderer.render(.plain(display.name, emojis: display.emojis)) : nil
        let handle = placed.contains(.handle) ? secondaryRenderer.render(.plain("@\(shown.account.acct)", emojis: [])) : nil
        let bodyRenderer = postBodyRenderer(of: shown, translation: translation, isTranslating: isTranslating)
        let showsBody = placed.contains(.body)
        let singleLineParts = layout.singleLineParts
        let bodyIsSingleLine = singleLineParts.contains(.body)
        // 1行で描く本文は、段落と改行を空白でつなぐので、先に並べた折り返しの結果は使わない。
        let preparedBody = showsBody && !bodyIsSingleLine ? preparedBodies?.prepared(for: shown, translation: translation, renderer: bodyRenderer) : nil
        let body = showsBody ? withoutBlankLeftByHiddenEmojis(preparedBody?.text ?? {
            let source = translation ?? .status(shown)
            return bodyRenderer.render(bodyIsSingleLine ? source.joiningLines() : source)
        }(), of: shown) : NSAttributedString()
        let context: PostContentConfiguration.Context? = if placed.isDisjoint(with: PostLayoutPart.contextParts) {
            nil
        } else if isPinned {
            PostContentConfiguration.Context(
                symbolName: "pin.fill",
                avatar: nil,
                text: contextRenderer.render(.plain(PostTexts.pinned, emojis: [])),
                accessibilityText: PostTexts.pinned
            )
        } else if status.reblog != nil {
            boosterContext()
        } else if let replyLabel, appearance.showsReplyLabel {
            replyContext(replyLabel, font: metrics.contextFont, language: language)
        } else {
            nil
        }
        var configuration = PostContentConfiguration(
            context: context,
            avatar: placed.contains(.avatar) ? avatarContent(of: shown.account) : nil,
            name: name,
            handle: handle,
            authorName: display.name,
            createdAt: shown.createdAt,
            isEdited: shown.editedAt != nil,
            visibility: shown.visibility,
            showsVisibilitySymbol: placed.contains(.visibility),
            showsEditedMark: placed.contains(.edited),
            timeStyle: appearance.statusTimeStyle,
            body: body,
            spoiler: spoiler(of: shown, base: base),
            metrics: metrics,
            card: linkCard(of: shown),
            statusID: shown.id,
            mediaImages: mediaImages,
            avatarImages: avatarImages,
            emojiImages: emojiImages
        )
        configuration.animatedEmojiParts = Set(PostLayoutPart.allCases.filter(settings.animatesCustomEmojis(in:)))
        configuration.preparedBodyLayout = body.length > 0 ? preparedBody?.layout : nil
        configuration.bodyIsSingleLine = bodyIsSingleLine
        if placed.contains(.spoilerText), !shown.spoilerText.isEmpty {
            let isSingleLine = singleLineParts.contains(.spoilerText)
            let text = RichText.plain(shown.spoilerText, emojis: shown.emojis)
            configuration.spoilerText = self.bodyRenderer(of: shown, font: typography.font(.spoilerText), color: .label, part: .spoilerText).render(isSingleLine ? text.joiningLines() : text)
            configuration.spoilerTextIsSingleLine = isSingleLine
        }
        if placed.contains(.attachmentSymbols) {
            configuration.attachmentSymbols = AttachmentSymbol.symbols(of: shown)
        }
        configuration.isTranslated = showsBody && translation != nil
        configuration.isTranslating = showsBody && translation == nil && isTranslating
        configuration.translationFadeDuration = tuning.value(of: TuningCatalog.translationTransitionDuration)
        configuration.translationWipeDuration = tuning.value(of: TuningCatalog.translationWipeDuration)
        configuration.translationWordDuration = tuning.value(of: TuningCatalog.translationWordDuration)
        configuration.translationFadeWidth = tuning.value(of: TuningCatalog.translationFadeWidth)
        configuration.reactionGlow = reactionGlow(for: shown)
        configuration.showsReplyLines = appearance.showsReplyLines
        configuration.showsTime = placed.contains(.time)
        configuration.showsNameRow = !placed.isDisjoint(with: [.name, .handle, .time, .visibility, .edited])
        configuration.showsReadMore = appearance.showsReadMore
        if !placed.contains(.spoiler), !shown.spoilerText.isEmpty {
            configuration.hiddenSlots.append(.spoilerSlot)
        }
        if !placed.contains(.reactions), !shown.emojiReactions.isEmpty {
            configuration.hiddenSlots.append(.reactionsSlot)
        }
        if !showsBody, !shown.content.isEmpty {
            configuration.hiddenSlots.append(.bodySlot)
        }
        configuration.stacksNameParts = !layout.sharesRow(.name, .handle)
        placeLayout(in: &configuration, placesActionBar: false)
        configuration.isBoost = status.reblog != nil
        configuration.isReply = replyLabel != nil && status.reblog == nil && !isPinned
        configuration.hasHiddenLinkCard = !placed.contains(.linkCard) && LinkCard(status: shown) != nil
        configuration.hashtagAccount = shown.account
        return configuration
    }

    /// `shown`は表示している投稿。ブーストなら、ブーストされた投稿。
    func reactionGlow(for shown: Status) -> ReactionGlow {
        ReactionGlow(statusID: shown.id, isReblogged: shown.reblogged, isFavourited: shown.favourited, style: ReactionGlow.Style(tuning: tuning, settings: settings, appearance: appearance))
    }

    /// アクションバーの中身。ボタンの並びと件数は設定から、した状態は投稿から決める。
    /// - Parameter countFont: 件数の文字。時刻と同じ文字で描くので、投稿を組んだときの時刻の文字を渡す。書体を組み直すと重いため。
    /// - Parameter isAvailable: 投稿のメニューの項目を、いま選択して行えるか。
    func actionBar(for shown: Status, countFont: UIFont, isAvailable: (StatusMenuItem) -> Bool) -> PostActionBarContent {
        let values = values
        return PostActionBarContent(
            buttons: PostActionBarButton.buttons(for: shown, items: settings.postActionBarLayout.actionBarItems, showsCounts: appearance.showsActionBarCounts, isAvailable: isAvailable),
            iconSize: values.value(of: AppearanceCatalog.actionBarIconSize),
            padding: values.value(of: AppearanceCatalog.actionBarPadding),
            countFont: countFont,
            lightFavouriteIsYellow: appearance.reactionGlowLightFavouriteColor == .yellow,
            leadingHitReach: values.value(of: AppearanceCatalog.actionBarIconSize) * tuning.value(of: TuningCatalog.actionBarLeadingHitReach),
            statusID: shown.id
        )
    }

    /// 部品の並べ方と、アイコンの下に部品を置くかを入れる。フィルターの警告は、置いていなくても出す。アクションバーを置いていないレイアウトでも、開いたときは一番下に出す（docs/post-layout.md）。
    /// アイコンの下に部品を置くかは、足したあとの並べ方で決める。一番下に足したアクションバーはアイコンの下にも伸び、返信をつなぐ線と重なるため。
    /// - Parameter contextSpacing: 前置きと、そのすぐ後ろの部品のあいだ。通知のメンションの行では、通知の見た目の値にする。nilならレイアウトのすき間のまま。
    func placeLayout(in configuration: inout PostContentConfiguration, placesActionBar: Bool, contextSpacing: CGFloat? = nil) {
        var layout = layout.ensuringFilterWarning()
        if placesActionBar {
            layout = layout.appendingActionBar()
        }
        if let contextSpacing {
            layout = layout.settingGapAfterContext(to: .length(Double(contextSpacing)))
        }
        configuration.layoutNode = layout.stackNode { spacing($0) }
        configuration.wrapsBelowAvatar = placed.contains(.avatar) && !layout.leavesSpaceBelowAvatar
    }

    /// 投稿の絵文字のリアクションを、リアクションの列のボタンにする。リアクションがなければnil。
    /// ボタンは、絵文字の名前で見分ける。Fedibirdは名前でまとめるため、同じ名前のリアクションは1つしか並ばない。
    func reactionChips(for shown: Status, localEmojis: [String: CustomEmoji]) -> [ReactionChipsView.Reaction]? {
        guard !shown.emojiReactions.isEmpty, placed.contains(.reactions) else { return nil }
        let renderer = RichTextRenderer(font: values.typography.font(.reaction), textColor: .label, settings: settings, emojiImages: emojiImages, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: .reactions), language: settings.glyphLanguageIdentifier())
        let chips: [ReactionChipsView.Reaction] = shown.emojiReactions.compactMap { reaction in
            let emoji = reaction.emoji.resolvingImage(in: localEmojis)
            if let source = emoji.customSource, renderer.hidesReaction(shortcode: source.shortcode, domain: source.domain) { return nil }
            // 画像のないカスタム絵文字（URLが読めなかったもの）は、ショートコードを文字で出す。
            let shortcode = emoji.isCustom ? ":\(emoji.name):" : nil
            let text: RichText = emoji.customEmoji.map { .plain(":\($0.shortcode):", emojis: [$0]) } ?? .plain(shortcode ?? emoji.name, emojis: [])
            return ReactionChipsView.Reaction(
                name: emoji.name,
                emoji: renderer.render(text),
                count: reaction.displayedCount,
                isMine: reaction.me,
                spokenName: shortcode ?? emoji.name
            )
        }
        // 出すリアクションが残らなければ、リアクションのない投稿と同じく列ごと出さない。
        return chips.isEmpty ? nil : chips
    }

    /// 絵文字のリアクションのボタンの文字と大きさ。
    private func reactionStyle(typography: PostTypography) -> ReactionChipsView.Style {
        let values = values
        let vertical = values.value(of: AppearanceCatalog.reactionPadding)
        let horizontal = values.value(of: AppearanceCatalog.reactionHorizontalPadding)
        return ReactionChipsView.Style(
            font: typography.font(.reaction),
            spacing: values.value(of: AppearanceCatalog.reactionSpacing),
            padding: NSDirectionalEdgeInsets(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
        )
    }

    /// 返信のラベル。自分への返信は、タイムラインの中で気づけるよう、記号と文字をアプリの色で描く。
    private func replyContext(_ label: ReplyLabel, font: UIFont, language: String) -> PostContentConfiguration.Context {
        let text = label.title
        let color: UIColor = label == .toMe ? .tintColor : .secondaryLabel
        let renderer = RichTextRenderer(font: font, textColor: color, settings: settings, showsCustomEmojis: appearance.showsContextCustomEmojis, emojiImages: emojiImages, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: .contextText), language: language)
        return PostContentConfiguration.Context(
            symbolName: "arrowshape.turn.up.left",
            symbolColor: color,
            avatar: nil,
            text: renderer.render(.plain(text, emojis: [])),
            accessibilityText: text,
            opensAccount: false
        )
    }

    private var avatarShape: AvatarShape {
        AvatarShape(cornerRatio: values.value(of: AppearanceCatalog.avatarCornerRatio))
    }

    func avatarContent(of account: Account) -> AvatarView.Content {
        let avatar = settings.userDisplays.display(of: account, in: settings).avatar(animates: settings.animatesAvatars)
        return AvatarView.Content(
            url: avatar.url,
            shape: avatarShape,
            animates: avatar.animates,
            showsBorder: appearance.showsAvatarBorder
        )
    }

    /// 前置きの、ブーストした人の名前の部分をつなぐ。2つ目の部分があれば、その範囲も返す。
    /// gapは空白ではなく、前の部分の最後の文字の後ろに足す字送りで取る。空白の幅は文字の大きさで変わり、gapだけを決められないため。
    private static func joined(spacing: CGFloat, _ parts: [NSAttributedString]) -> (text: NSAttributedString, secondaryRange: NSRange?) {
        let text = NSMutableAttributedString()
        var secondaryRange: NSRange?
        for part in parts where part.length > 0 {
            if text.length > 0 {
                text.addAttribute(.kern, value: spacing, range: NSRange(location: text.length - 1, length: 1))
                secondaryRange = NSRange(location: text.length, length: part.length)
            }
            text.append(part)
        }
        return (text, secondaryRange)
    }

    private static func boldFont(_ font: UIFont) -> UIFont {
        font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? font
    }

    /// 投稿の本文。注意書きがあっても本文を返し、折りたたむかどうかは`spoiler(of:base:color:)`で決める。
    /// 文字の大きさは「投稿の見た目」の本文の文字にし、色は読むものなのでいちばん濃い色を既定にする。
    /// 引用ブロックは、RichTextRendererがこれより一段薄く描く。
    /// - Parameter font: 本文の文字と違う大きさで描くときの書体。通知で再掲する投稿は「通知の見た目」の文字で描く。
    /// - Parameter enlargesEmojiOnly: 本文が絵文字だけなら、絵文字を大きく描く。タイムラインの投稿の本文だけで使い、縮めた見た目の再掲では使わない。
    /// - Parameter joinsLines: 段落と改行を詰めて1続きに描く。通知で再掲する投稿で使う（docs/notification-display.mdの「再掲する投稿の本文」）。
    func body(of status: Status, base: UIListContentConfiguration, color: UIColor = .label, font: UIFont? = nil, enlargesEmojiOnly: Bool = false, joinsLines: Bool = false) -> NSAttributedString {
        var renderer = bodyRenderer(of: status, font: font ?? values.typography.font(.body), color: color)
        if enlargesEmojiOnly {
            renderer.emojiOnly = emojiOnlyEnlargement
        }
        let text = RichText.status(status)
        return renderer.render(joinsLines ? text.joiningLines() : text)
    }

    /// タイムラインの投稿の本文（`configuration(for:isPinned:replyLabel:base:)`の本文）の描き手。本文を先に作るときも、同じ描き手で作る。
    /// - Parameter translation: 本文を原文の代わりに描く訳文。訳文は翻訳先の言語の字形で描き、訳文の中に残した原文の部分は投稿の言語の字形で描く。
    /// - Parameter isTranslating: 本文の訳文を待っている。訳文か、待っている原文には、先頭に翻訳のマークの空きを足す。
    func postBodyRenderer(of status: Status, translation: RichText? = nil, isTranslating: Bool = false) -> RichTextRenderer {
        var renderer = bodyRenderer(of: status, font: values.typography.font(.body), color: .label)
        renderer.emojiOnly = emojiOnlyEnlargement
        renderer.marksTranslation = translation != nil || isTranslating
        if translation != nil {
            renderer.originalLanguage = renderer.language
            renderer.language = settings.glyphLanguageIdentifier(for: settings.resolvedTranslationTarget.minimalIdentifier)
        }
        return renderer
    }

    private var emojiOnlyEnlargement: EmojiOnlyEnlargement {
        EmojiOnlyEnlargement(
            scale: values.value(of: AppearanceCatalog.emojiOnlyScale),
            limit: Int(values.value(of: AppearanceCatalog.emojiOnlyLimit))
        )
    }

    /// HTMLではない文字（予約した投稿のソースなど）を、投稿の本文と同じ文字の大きさと行間で描く。空白と改行は書いたまま残す。
    func body(plain text: String, of status: Status, base: UIListContentConfiguration) -> NSAttributedString {
        bodyRenderer(of: status, font: values.typography.font(.body), color: .label).render(.plain(text, emojis: status.emojis))
    }

    /// 投稿のリンクカード。出さない投稿ならnil。
    func linkCard(of status: Status) -> LinkCardView.Content? {
        let values = values
        guard placed.contains(.linkCard) else { return nil }
        return LinkCard(status: status).map {
            LinkCardView.Content(
                card: $0,
                padding: values.value(of: AppearanceCatalog.linkCardPadding),
                transitionDuration: tuning.value(of: TuningCatalog.linkCardTransitionDuration),
                thumbnailSide: appearance.linkCardThumbnailSide,
                typography: values.typography,
                showsSite: appearance.showsLinkCardSite,
                showsImage: appearance.showsLinkCardImage,
                descriptionLines: Int(values.value(of: AppearanceCatalog.linkCardDescriptionLines)),
                lineSpacing: values.value(of: AppearanceCatalog.linkCardLineSpacing),
                titleLines: Int(values.value(of: AppearanceCatalog.linkCardTitleLines)),
                boldsTitle: appearance.boldsLinkCardTitle,
                imageWidthRatio: values.value(of: AppearanceCatalog.linkCardImageWidthRatio)
            )
        }
    }

    /// fxtwitterから読んだXの投稿のカード。作者の行は名前だけを太くする。
    /// 本文はXの投稿の言語で描く。言語が分からなければ、使う人の言語で描く。
    /// - Parameter translation: 本文の自動翻訳の状態。訳さない投稿ではnil。
    func xPost(_ post: XPost, translation: EmbedTranslation? = nil, media: MediaGridView.Content?, base: UIListContentConfiguration) -> EmbeddedPostView.Content {
        let typography = values.typography
        let language = settings.glyphLanguageIdentifier(for: post.language)
        // Xの投稿にカスタム絵文字はないが、翻訳のマークを引用のカードと同じ大きさにするため、同じ倍率を渡す。
        let quoteEmojis = emojiSettings(of: .quote)
        let body = translated(RichTextRenderer(font: typography.font(.xPostBody), textColor: .label, settings: settings, emojiScale: quoteEmojis.custom, unicodeEmojiScale: quoteEmojis.unicode, showsCustomEmojis: quoteEmojis.shows, emojiImages: emojiImages, animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: .quote), language: language), by: translation)
        let font = typography.font(.xPostBody)
        let notes: [EmbeddedPostView.Content.Note] = switch post.quote {
        case .link:
            [EmbeddedPostView.Content.Note(text: noteText(PostTexts.nestedQuoteNote, symbolName: "quote.bubble", color: .tintColor, font: font), isPressable: true)]
        case .unavailable(let reason):
            [EmbeddedPostView.Content.Note(text: noteText(reason.title, symbolName: "quote.bubble", color: .secondaryLabel, font: font), isPressable: false)]
        case nil:
            []
        }
        return embed(
            id: "x:\(post.id)",
            header: EmbeddedPostView.Content.Header(
                // Xのアイコンは静止画なので、アニメーションの設定によらず動かさない。
                avatar: AvatarView.Content(url: showsEmbedAvatar ? post.authorAvatar : nil, shape: avatarShape, animates: false),
                name: embedName(.plain(post.authorName, emojis: []), handle: post.authorScreenName, base: base),
                opensAccount: false
            ),
            text: body.render(translation?.text ?? post.text),
            translation: embedTranslation(translation),
            media: media,
            notes: notes,
            openActionName: PostTexts.openXPost
        )
    }

    /// 引用元の投稿のカード。作者の行は名前だけを太くし、本文は引用元の投稿の言語で描く。
    /// - Parameters:
    ///   - filterWarning: 引用元のフィルターの警告。開いているかはタイムラインが保持しているため、置く側が決めて渡す。
    ///   - spoiler: 引用元の注意書き。開いているかはタイムラインが保持しているため、置く側が決めて渡す。
    ///   - media: 引用元の添付ファイル。ぼかすかはタイムラインが保持しているため、置く側が決めて渡す。
    ///   - translation: 本文の自動翻訳の状態。訳さない投稿ではnil。
    func quote(_ quoted: Status, translation: EmbedTranslation? = nil, filterWarning: PostBodyContent.Spoiler? = nil, spoiler: PostBodyContent.Spoiler?, media: MediaGridView.Content?, base: UIListContentConfiguration) -> EmbeddedPostView.Content {
        let font = values.typography.font(.xPostBody)
        var notes: [EmbeddedPostView.Content.Note] = []
        // カードが投稿1件分に近い重さにならないよう、投票は選択肢を並べず、あることだけを示す。
        if quoted.poll != nil, placed.contains(.poll) {
            notes.append(EmbeddedPostView.Content.Note(text: noteText(PostTexts.quotedPollNote, symbolName: "chart.bar.xaxis", color: .secondaryLabel, font: font), isPressable: false))
        }
        switch NestedQuote(quoted.quote) {
        case .link:
            notes.append(EmbeddedPostView.Content.Note(text: noteText(PostTexts.nestedQuoteNote, symbolName: "quote.bubble", color: .tintColor, font: font), isPressable: true))
        case .unavailable(let reason):
            notes.append(EmbeddedPostView.Content.Note(text: noteText(reason.title, symbolName: "quote.bubble", color: .secondaryLabel, font: font), isPressable: false))
        case nil:
            break
        }
        return embed(
            id: "quote:\(quoted.id)",
            header: EmbeddedPostView.Content.Header(
                avatar: showsEmbedAvatar ? avatarContent(of: quoted.account) : AvatarView.Content(url: nil, shape: avatarShape, animates: false),
                name: embedName(.plain(settings.userDisplays.display(of: quoted.account, in: settings).name, emojis: settings.userDisplays.display(of: quoted.account, in: settings).emojis), handle: quoted.account.acct, base: base),
                opensAccount: true
            ),
            filterWarning: filterWarning.map(SpoilerView.Content.init),
            spoiler: spoiler.map(SpoilerView.Content.init),
            text: withoutBlankLeftByHiddenEmojis(translated(bodyRenderer(of: quoted, font: font, color: .label, part: .quote), by: translation).render(translation?.text ?? .status(quoted)), of: quoted, part: .quote),
            translation: embedTranslation(translation),
            media: media,
            notes: notes,
            openActionName: PostTexts.openQuotedPost
        )
    }

    /// 引用元を出せないときのカード。作者の行を出さず、理由の1行だけを控えめな色で出す。
    /// - Parameters:
    ///   - id: 引用した投稿のID。
    ///   - revealTitle: 選択して開けるときに、理由の下に添える、選択できることを示す文言。開けなければnil。
    func quotePlaceholder(id: Status.ID, message: String, revealTitle: String?, base: UIListContentConfiguration) -> EmbeddedPostView.Content {
        let font = values.typography.font(.xPostBody)
        let text = NSMutableAttributedString(string: message, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel])
        if let revealTitle {
            text.append(NSAttributedString(string: "\n" + revealTitle, attributes: [.font: font, .foregroundColor: UIColor.tintColor]))
        }
        var content = embed(id: "quote-placeholder:\(id)", header: nil, text: text, media: nil, openActionName: revealTitle ?? "")
        content.isPressable = revealTitle != nil
        return content
    }

    /// お気に入りやブーストの通知で再掲する投稿に、カードの代わりに添える、引用のある投稿であることを示す1行。
    func quoteNote(font: UIFont) -> NSAttributedString {
        noteText(PostTexts.quoteNote, symbolName: "quote.bubble", color: .secondaryLabel, font: font)
    }

    /// カスタム絵文字を出さない設定か、本文の絵文字のどれかを「表示しない」にしていて、絵文字を除いた本文に空白と改行しか残らなければ、本文のない投稿と同じく空にする。
    /// 残すと、絵文字だけの本文のあった場所に、空の行と本文とのgapが残る。
    private func withoutBlankLeftByHiddenEmojis(_ text: NSAttributedString, of status: Status, part: PostLayoutPart = .body) -> NSAttributedString {
        let hidesEmojis = !emojiSettings(of: part).shows || status.emojis.contains { settings.customEmojiDisplay(of: $0) == .hidden }
        guard hidesEmojis, text.string.unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) else { return text }
        return NSAttributedString()
    }

    /// 引用とXの投稿のカードに、作者のアイコンを出す。出さなければ、画像を読まず、大きさと名前とのgapを0にする。
    private var showsEmbedAvatar: Bool {
        appearance.showsEmbedAvatar
    }

    private func embed(
        id: String,
        header: EmbeddedPostView.Content.Header?,
        filterWarning: SpoilerView.Content? = nil,
        spoiler: SpoilerView.Content? = nil,
        text: NSAttributedString,
        translation: EmbeddedPostView.Content.Translation? = nil,
        media: MediaGridView.Content?,
        notes: [EmbeddedPostView.Content.Note] = [],
        openActionName: String
    ) -> EmbeddedPostView.Content {
        let values = values
        var content = EmbeddedPostView.Content(
            id: id,
            header: header,
            avatarSize: showsEmbedAvatar ? values.value(of: AppearanceCatalog.xPostAvatarSize) : 0,
            filterWarning: filterWarning,
            spoiler: spoiler,
            text: text,
            translation: translation,
            media: media,
            notes: notes,
            openActionName: openActionName,
            padding: values.value(of: AppearanceCatalog.xPostPadding),
            avatarNameSpacing: showsEmbedAvatar ? values.value(of: AppearanceCatalog.xPostAvatarNameSpacing) : 0,
            headerSpacing: values.value(of: AppearanceCatalog.xPostHeaderSpacing),
            mediaSpacing: values.value(of: AppearanceCatalog.xPostMediaSpacing),
            transitionDuration: tuning.value(of: TuningCatalog.linkCardTransitionDuration)
        )
        content.showsReadMore = appearance.showsReadMore
        return content
    }

    /// カードの本文の自動翻訳の状態。
    struct EmbedTranslation {
        /// 本文を原文の代わりに描く訳文。訳文を待っている間はnil。
        var text: RichText?
    }

    /// 訳文か、訳文を待っている原文なら、先頭に翻訳のマークの空きを足す描き手にする。
    /// 訳文を描くなら、訳文は翻訳先の言語の字形で、訳文の中に残した原文の部分は元の言語の字形で描く。
    private func translated(_ renderer: RichTextRenderer, by translation: EmbedTranslation?) -> RichTextRenderer {
        var renderer = renderer
        renderer.marksTranslation = translation != nil
        guard translation?.text != nil else { return renderer }
        renderer.originalLanguage = renderer.language
        renderer.language = settings.glyphLanguageIdentifier(for: settings.resolvedTranslationTarget.minimalIdentifier)
        return renderer
    }

    private func embedTranslation(_ translation: EmbedTranslation?) -> EmbeddedPostView.Content.Translation? {
        translation.map {
            EmbeddedPostView.Content.Translation(
                isTranslated: $0.text != nil,
                wipeDuration: tuning.value(of: TuningCatalog.translationWipeDuration),
                shiftDuration: tuning.value(of: TuningCatalog.translationTransitionDuration),
                wordDuration: tuning.value(of: TuningCatalog.translationWordDuration),
                fadeWidth: tuning.value(of: TuningCatalog.translationFadeWidth)
            )
        }
    }

    /// カードの作者の行。名前だけを太くし、ハンドルを控えめに添える。
    private func embedName(_ name: RichText, handle: String, base: UIListContentConfiguration) -> NSAttributedString {
        let nameFont = values.typography.font(.xPostName)
        let language = settings.glyphLanguageIdentifier()
        let emojis = emojiSettings(of: .quote)
        let animates = AnimatedImagePlayback.animatesCustomEmojis(settings, in: .quote)
        let primary = RichTextRenderer(font: Self.boldFont(nameFont), textColor: base.textProperties.color, settings: settings, emojiScale: emojis.custom, unicodeEmojiScale: emojis.unicode, showsCustomEmojis: emojis.shows, emojiImages: emojiImages, animatesEmojis: animates, language: language)
        let secondary = RichTextRenderer(font: nameFont, textColor: .secondaryLabel, settings: settings, emojiScale: emojis.custom, unicodeEmojiScale: emojis.unicode, showsCustomEmojis: emojis.shows, emojiImages: emojiImages, animatesEmojis: animates, language: language)
        let text = NSMutableAttributedString(attributedString: primary.render(name))
        text.append(secondary.render(.plain(" @\(handle)", emojis: [])))
        return text
    }

    /// カードの補足の1行。先頭に記号を置く。文言はアプリのものなので、アプリの文字で描く。
    private func noteText(_ string: String, symbolName: String, color: UIColor, font: UIFont) -> NSAttributedString {
        let text = NSMutableAttributedString()
        if let symbol = UIImage(systemName: symbolName, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small)) {
            text.append(NSAttributedString(attachment: NSTextAttachment(image: symbol.withRenderingMode(.alwaysTemplate))))
            text.append(NSAttributedString(string: " "))
        }
        text.append(NSAttributedString(string: string))
        text.addAttributes([.font: font, .foregroundColor: color], range: NSRange(location: 0, length: text.length))
        return text
    }

    /// 投稿の注意書き。注意書きがなければnil。開いているかはタイムラインが保持しているため、ここでは折りたたんだ形で返す。
    /// - Parameter font: 注意書きの文字の書体。nilなら注意書きのボックスの文字で描く。
    func spoiler(of status: Status, base: UIListContentConfiguration, color: UIColor = .label, font: UIFont? = nil) -> PostBodyContent.Spoiler? {
        let values = values
        guard !status.spoilerText.isEmpty, placed.contains(.spoiler) else { return nil }
        return PostBodyContent.Spoiler(
            text: bodyRenderer(of: status, font: font ?? values.typography.font(.spoiler), color: color, part: .spoiler).render(.plain(status.spoilerText, emojis: status.emojis)),
            isCollapsed: true,
            padding: values.value(of: AppearanceCatalog.spoilerPadding),
            bodySpacing: spacing(.s3),
            buttonFont: values.typography.font(.spoilerButton),
            buttonSpacing: values.value(of: AppearanceCatalog.spoilerButtonSpacing),
            cornerRadius: values.value(of: AppearanceCatalog.spoilerCornerRadius)
        )
    }

    /// フィルターの警告。注意書きと同じボックスに入れて注意書きの上に出し、開くまで注意書きも本文も添付ファイルも出さない。
    /// フィルターの名前は使う人が付けたものなので、投稿の言語ではなく、アプリの文字で描く。
    func filterWarning(titles: [String], base: UIListContentConfiguration) -> PostBodyContent.Spoiler {
        let values = values
        let font = values.typography.font(.filterWarning)
        let warning = PostTexts.filterWarning(titles: titles)
        let text = NSMutableAttributedString(string: warning.text, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel])
        text.addAttribute(.foregroundColor, value: UIColor.label, range: NSRange(warning.emphasis, in: warning.text))
        ListSeparator.replaceSeparators(warning.separators, of: warning.text, in: text, font: font)
        return PostBodyContent.Spoiler(
            text: text,
            isCollapsed: true,
            kind: .filter,
            padding: values.value(of: AppearanceCatalog.filterWarningPadding),
            bodySpacing: spacing(.s3),
            buttonFont: values.typography.font(.filterWarningButton),
            buttonSpacing: values.value(of: AppearanceCatalog.filterWarningButtonSpacing),
            cornerRadius: values.value(of: AppearanceCatalog.filterWarningCornerRadius)
        )
    }

    /// 自分の投稿が、自分のフィルターに一致していることを示す1行。投稿は折りたたまないので、目立たせず、本文より小さく控えめな色で描く。
    func ownFilterNote(titles: [String]) -> NSAttributedString {
        let font = values.typography.font(.filterNote)
        let text = NSMutableAttributedString()
        if let symbol = UIImage(systemName: "line.3.horizontal.decrease.circle", withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small)) {
            text.append(NSAttributedString(attachment: NSTextAttachment(image: symbol.withRenderingMode(.alwaysTemplate))))
            text.append(NSAttributedString(string: " "))
        }
        text.append(NSAttributedString(string: PostTexts.ownFilterNote(titles: titles)))
        text.addAttributes([.font: font, .foregroundColor: UIColor.secondaryLabel], range: NSRange(location: 0, length: text.length))
        return text
    }

    /// 本文と注意書きは投稿した人が書いたものなので、投稿の言語で描く。
    /// - Parameter part: 絵文字の倍率とカスタム絵文字を出すかを読む部品。
    private func bodyRenderer(of status: Status, font: UIFont, color: UIColor, part: PostLayoutPart = .body) -> RichTextRenderer {
        let values = values
        let emojis = emojiSettings(of: part)
        return RichTextRenderer(
            font: font,
            textColor: color, settings: settings,
            paragraphSpacing: values.value(of: AppearanceCatalog.paragraphSpacing),
            lineSpacing: values.value(of: AppearanceCatalog.bodyLineSpacing),
            indentPerLevel: font.pointSize * values.value(of: AppearanceCatalog.quoteIndent),
            quoteBarWidth: values.value(of: AppearanceCatalog.quoteBarWidth),
            emojiScale: emojis.custom,
            unicodeEmojiScale: emojis.unicode,
            showsCustomEmojis: emojis.shows, emojiImages: emojiImages,
            animatesEmojis: AnimatedImagePlayback.animatesCustomEmojis(settings, in: part),
            language: settings.glyphLanguageIdentifier(for: status.language)
        )
    }

    /// 部品の、カスタム絵文字とUnicodeの絵文字の倍率と、カスタム絵文字を出すか。部品ごとに持つ（docs/appearance.mdの「項目の並び」）。
    func emojiSettings(of part: PostLayoutPart) -> (custom: Double, unicode: Double, shows: Bool) {
        typealias C = AppearanceCatalog
        let values = values
        let appearance = appearance
        func scales(_ custom: AppearanceValue, _ unicode: AppearanceValue, _ shows: Bool) -> (custom: Double, unicode: Double, shows: Bool) {
            (values.value(of: custom), values.value(of: unicode), shows)
        }
        return switch part {
        case .name, .handle: scales(C.nameCustomEmojiScale, C.nameUnicodeEmojiScale, appearance.showsNameCustomEmojis)
        case .contextText: scales(C.contextCustomEmojiScale, C.contextUnicodeEmojiScale, appearance.showsContextCustomEmojis)
        case .spoiler: scales(C.spoilerCustomEmojiScale, C.spoilerUnicodeEmojiScale, appearance.showsSpoilerCustomEmojis)
        case .spoilerText: scales(C.spoilerTextCustomEmojiScale, C.spoilerTextUnicodeEmojiScale, appearance.showsSpoilerTextCustomEmojis)
        case .poll: scales(C.pollCustomEmojiScale, C.pollUnicodeEmojiScale, appearance.showsPollCustomEmojis)
        case .quote: scales(C.quoteCustomEmojiScale, C.quoteUnicodeEmojiScale, appearance.showsQuoteCustomEmojis)
        default: scales(C.customEmojiScale, C.unicodeEmojiScale, appearance.showsCustomEmojis)
        }
    }
}
