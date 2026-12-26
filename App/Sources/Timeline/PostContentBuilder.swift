import SciaCore
import TextKit2Label
import UIKit

/// 投稿のセルの中身を、今のチューニングと設定から組み立てる。タイムラインと、設定画面の見本の投稿で同じ描き方にするために分けている。
@MainActor
struct PostContentBuilder {
    let tuning: TuningStore
    let renderSettings: PostRenderSettings
    private var settings: AppSettings { renderSettings.settings }
    private var values: PostRenderSettings.Values { renderSettings.read() }
    let emojiImages: EmojiImageStore<UIImage>
    let mediaImages: MediaImageStore<UIImage>
    let avatarImages: AvatarImageStore<UIImage>
    /// タイムラインの投稿の本文を先に作っておくコンポーネント。あれば、作っておいた本文を使う。
    var preparedBodies: BodyTextPreparer?
    /// 設定と違う外観の選択肢で組むときに渡す。スレッドで開いた投稿は、表示しない設定にした部品も出すため。
    var appearanceOverride: AppearanceChoices? {
        didSet {
            let source = appearanceOverride.map { AppearanceSource(settings: settings, choices: $0) }
            overridePost = source.map(PostRowAppearance.init)
            overrideQuote = source.map(QuoteRowAppearance.init)
        }
    }
    /// 選択肢を置き換えたときの、部品ごとの外観設定。
    private var overridePost: PostRowAppearance?
    private var overrideQuote: QuoteRowAppearance?

    /// 組むときの、引用のカードの部品ごとの外観設定。
    var quote: QuoteRowAppearance {
        overrideQuote ?? values.quote
    }

    /// 組むときの、部品ごとの外観設定（docs/appearance.mdの「設定の画面の作り方」）。
    var post: PostRowAppearance {
        overridePost ?? values.post
    }

    /// 外観の設定の見本を組む。人の名前、アバター、名前の絵文字を、見本のアカウントのまま描く（`UserDisplay.sample(of:in:)`）。
    var drawsSampleAccounts = false
    /// ログインしているサーバーの実装。サーバー独自の公開範囲の名前とアイコンを決める（docs/custom-visibility.md）。
    var visibilityDialect = VisibilityDialect.mastodon

    /// 人の名前、アバター、名前の絵文字を描く表示。
    func userDisplay(of account: Account) -> UserDisplay {
        Self.userDisplay(of: account, in: settings, sample: drawsSampleAccounts)
    }

    static func userDisplay(of account: Account, in settings: AppSettings, sample: Bool) -> UserDisplay {
        sample ? .sample(of: account, in: settings) : settings.userDisplays.display(of: account, in: settings)
    }

    /// 設定と違うレイアウトで組むときに渡す。スレッドで開いた投稿は、選んでいれば標準のレイアウトで組む（docs/post-layout.md）。
    var layoutOverride: PostLayout?

    /// 組むときのレイアウト。
    var layout: PostLayout {
        layoutOverride ?? values.layout
    }

    /// レイアウトに置いた部品。置いていない部品は、組み立てず、画像も読まない。
    var placed: Set<PostLayoutPart> {
        Set(layout.parts)
    }

    /// レイアウトの間隔の段の長さ。
    func spacing(_ level: SpacingScale.Level) -> CGFloat {
        CGFloat(values.spacing[level] ?? level.value())
    }

    /// タップしたときの処理と添付ファイルは含めない。タイムラインでは呼び出し側が足す。
    /// - Parameter isPinned: プロフィールの上に置く、固定された投稿。投稿のコンテキストに固定されていることを出す。
    /// - Parameter replyLabel: 投稿のコンテキストに出す返信のラベル。固定された投稿とブーストでは、そのことを示すコンテキストを優先し、ラベルは出さない。
    /// - Parameter translation: 本文を原文の代わりに描く訳文。
    /// - Parameter isTranslating: 本文の訳文を待っている。
    func configuration(for status: Status, isPinned: Bool = false, replyLabel: ReplyLabel? = nil, translation: RichText? = nil, isTranslating: Bool = false, base: UIListContentConfiguration) -> PostContentConfiguration {
        let values = values
        let shown = status.displayed
        let typography = values.typography
        let placed = placed
        let metrics = PostContentConfiguration.Metrics(
            margins: values.rowMargins,
            avatarSize: (placed.contains(.avatar) ? post.avatar.size : 0),
            contextAvatarSize: post.contextAvatar.size,
            avatarSpacing: (placed.contains(.avatar) ? spacing(.s2) : 0),
            replyLineWidth: post.avatar.replyLineWidth,
            replyLineGap: post.avatar.replyLineGap,
            nameBodySpacing: spacing(.s2),
            bodyMediaSpacing: spacing(.s3),
            nameMediaSpacing: spacing(.s2),
            bodyLinkCardSpacing: spacing(.s3),
            bodyPollSpacing: spacing(.s3),
            namePartsSpacing: spacing(.s1),
            nameTimeSpacing: spacing(.s2),
            nameFont: typography.font(.namePrimary),
            timeFont: typography.font(.time),
            actionBarCountFont: typography.font(.actionBarCounts),
            // 投稿のコンテキストは、ブーストならブーストした人の名前の文字、返信と固定ならラベルの文字で描く。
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
        let post = post
        let primaryRenderer = RichTextRenderer(font: metrics.nameFont, textColor: base.textProperties.color, settings: settings, text: post.name.text, emojiImages: emojiImages)
        let secondaryRenderer = RichTextRenderer(font: typography.font(.nameSecondary), textColor: .secondaryLabel, settings: settings, text: post.handle.text, emojiImages: emojiImages)
        // 投稿のコンテキストは、ブーストならブーストした人の名前、返信と固定ならラベルのテキストで描く。
        let contextRenderer = RichTextRenderer(font: metrics.contextFont, textColor: .secondaryLabel, settings: settings, text: status.reblog != nil ? post.contextText.name : post.contextText.label, emojiImages: emojiImages)
        let contextSecondaryRenderer = RichTextRenderer(font: typography.font(.contextSecondary), textColor: .secondaryLabel, settings: settings, text: post.contextText.secondary, emojiImages: emojiImages)
        // 投稿のコンテキストの文字を置かないレイアウトでは、ブーストした人の名前を組み立てない。組み立てると、名前のカスタム絵文字の画像を読む。
        let boosterContext = {
            let booster = userDisplay(of: status.account)
            let boosterName = placed.contains(.contextText) ? Self.joined(spacing: post.contextText.partsSpacing, post.contextText.nameStyle.parts.enumerated().map { index, part in
                let renderer = index == 0 ? contextRenderer : contextSecondaryRenderer
                return switch part {
                case .displayName: renderer.render(.plain(booster.name, emojis: booster.emojis))
                case .acct: renderer.render(.plain("@\(status.account.acct)", emojis: []))
                }
            }) : (text: NSAttributedString(), secondaryRange: nil)
            return PostContentConfiguration.Context(
                symbolName: "arrow.2.squarepath",
                avatar: placed.contains(.contextAvatar) ? avatarContent(of: status.account, appearance: post.contextAvatar.avatar) : nil,
                text: boosterName.text,
                secondaryRange: boosterName.secondaryRange,
                accessibilityText: PostTexts.boosted(by: booster.name),
                accountName: booster.name
            )
        }
        // レイアウトに置いていない名前とハンドルは、組み立てない。組み立てると、名前のカスタム絵文字の画像を読む。
        let display = userDisplay(of: shown.account)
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
        } else if let replyLabel, post.contextText.showsReplyLabel {
            replyContext(replyLabel, font: metrics.contextFont)
        } else {
            nil
        }
        var configuration = PostContentConfiguration(
            context: context,
            avatar: placed.contains(.avatar) ? avatarContent(of: shown.account, appearance: post.avatar.avatar) : nil,
            name: name,
            handle: handle,
            authorName: display.name,
            createdAt: shown.createdAt,
            isEdited: shown.editedAt != nil,
            visibility: VisibilityOption(shown.visibility, limitedScope: shown.displayedLimitedScope, dialect: visibilityDialect),
            showsVisibilitySymbol: placed.contains(.visibility) && post.visibility.shows(for: shown.visibility),
            isLocalOnly: shown.localOnly == true,
            showsLocalOnlySymbol: placed.contains(.visibility),
            showsEditedMark: placed.contains(.edited),
            editedMark: post.edited.mark,
            timeStyle: post.time.style,
            body: body,
            spoiler: spoiler(of: shown, base: base),
            metrics: metrics,
            card: linkCard(of: shown),
            statusID: shown.id,
            mediaImages: mediaImages,
            avatarImages: avatarImages,
            emojiImages: emojiImages
        )
        configuration.nameLayouts = values.nameLayouts
        configuration.animatedEmojiParts = post.animatedEmojiParts.union(quote.animatesCustomEmojis ? [.quote] : [])
        let marksTranslation = translation != nil || isTranslating
        if marksTranslation, showsBody, bodyRenderer.marksTranslation(of: translation ?? .status(shown)), !bodyRenderer.marksTranslation {
            configuration.translationMarkPiece = RichTextRenderer.translationMarkPiece(font: typography.font(.body), scale: CGFloat(post.translationMark.scale))
        }
        configuration.preparedBodyLayout = body.length > 0 ? preparedBody?.layout : nil
        configuration.bodyIsSingleLine = bodyIsSingleLine
        configuration.spoilerTextIsSingleLine = singleLineParts.contains(.spoilerText)
        if placed.contains(.spoilerText), !shown.spoilerText.isEmpty {
            let text = RichText.plain(shown.spoilerText, emojis: shown.emojis)
            configuration.spoilerText = self.bodyRenderer(of: shown, font: typography.font(.spoilerText), color: .label, text: post.spoilerText.text).render(configuration.spoilerTextIsSingleLine ? text.joiningLines() : text)
        }
        if placed.contains(.attachmentSymbols) {
            configuration.attachmentSymbols = AttachmentSymbol.symbols(of: shown)
        }
        let hasContent = { [configuration] (part: PostLayoutPart) -> Bool in Self.inlineHasContent(part, in: configuration) }
        if showsBody {
            configuration.bodyInline = bodyInline(marksInRenderer: bodyRenderer.marksTranslation, hasContent: hasContent)
            // インラインの子をつなぐと、先に並べた本文と文字が変わるので、先に並べた結果は使わない。
            if configuration.bodyInline != nil {
                configuration.preparedBodyLayout = nil
            }
        }
        // 注意書きの文字は、1行で描くラベルと折り返すラベルを分けて持っている（`spoilerTextIsSingleLine`）。
        configuration.wrappingTextParts = placed.intersection([.name, .handle, .contextText, .time, .edited]).subtracting(singleLineParts)
        let lineLimits = values.lineLimits(for: layout)
        for (part, limit) in lineLimits.otherText {
            configuration.textEndings[part] = limit.ending
            configuration.textFadeWidths[part] = CGFloat(limit.fadeWidth)
        }
        for part in PostLayoutPart.textParts.subtracting([.body]) where placed.contains(part) {
            if let inline = layout.child(of: part).flatMap({ InlineItem($0, spacing: spacing) }), inline.parts.contains(where: hasContent) {
                configuration.textInlines[part] = inline
            }
        }
        configuration.isTranslated = showsBody && translation != nil
        configuration.isTranslating = showsBody && translation == nil && isTranslating
        configuration.translationFadeDuration = tuning.value(of: TuningCatalog.translationTransitionDuration)
        configuration.translationWipeDuration = tuning.value(of: TuningCatalog.translationWipeDuration)
        configuration.translationWordDuration = tuning.value(of: TuningCatalog.translationWordDuration)
        configuration.translationFadeWidth = tuning.value(of: TuningCatalog.translationFadeWidth)
        configuration.reactionGlow = reactionGlow(for: shown)
        configuration.showsReplyLines = post.avatar.showsReplyLines
        configuration.showsTime = placed.contains(.time)
        configuration.showsNameRow = !placed.isDisjoint(with: [.name, .handle, .time, .visibility, .edited])
        configuration.truncationEnding = lineLimits.body.ending
        configuration.truncationFadeWidth = CGFloat(lineLimits.body.fadeWidth)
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
        ReactionGlow(statusID: shown.id, isReblogged: shown.reblogged, isFavourited: shown.favourited, style: ReactionGlow.Style(tuning: tuning, glow: post.reactionGlow))
    }

    /// アクションバーの中身。ボタンの並びと件数は設定から、操作済みの状態は投稿から決める。
    /// - Parameter countFont: 件数の文字。フォントを組み直すと重いため、投稿を組んだときの文字を渡す。
    /// - Parameter isAvailable: 投稿メニューの項目をいま実行できるか。
    func actionBar(for shown: Status, countFont: UIFont, isAvailable: (StatusMenuItem) -> Bool) -> PostActionBarContent {
        let post = post
        return PostActionBarContent(
            buttons: PostActionBarButton.buttons(for: shown, items: settings.postActionBarLayout.actionBarItems, showsCounts: post.actionBar.showsCounts, favouriteIcon: post.actionBar.favouriteIcon, isAvailable: isAvailable),
            iconSize: post.actionBar.iconSize,
            padding: post.actionBar.padding,
            countFont: countFont,
            lightFavouriteIsYellow: post.actionBar.lightFavouriteColor == .yellow,
            leadingHitReach: post.actionBar.iconSize * tuning.value(of: TuningCatalog.actionBarLeadingHitReach),
            statusID: shown.id
        )
    }

    /// 部品の並べ方と、アバターの下に部品を置くかを入れる。フィルターの警告は、置いていなくても出す。アクションバーを置いていないレイアウトでも、開いたときは一番下に出す（docs/post-layout.md）。
    /// アバターの下に部品を置くかは、足したあとの並べ方で決める。一番下に足したアクションバーはアバターの下にも伸び、返信をつなぐ線と重なるため。
    func placeLayout(in configuration: inout PostContentConfiguration, placesActionBar: Bool) {
        var layout = layout.ensuringFilterWarning()
        if placesActionBar {
            layout = layout.appendingActionBar()
        }
        configuration.layoutNode = layout.stackNode { spacing($0) }
        configuration.wrapsBelowAvatar = placed.contains(.avatar) && !layout.leavesSpaceBelowAvatar
    }

    /// 投稿の絵文字のリアクションを、リアクションの列のボタンにする。リアクションがなければnil。
    /// ボタンは、絵文字の名前で見分ける。Fedibirdは名前でまとめるため、同じ名前のリアクションは1つしか並ばない。
    func reactionChips(for shown: Status, localEmojis: [String: CustomEmoji]) -> [ReactionChipsView.Reaction]? {
        guard !shown.emojiReactions.isEmpty, placed.contains(.reactions) else { return nil }
        let renderer = RichTextRenderer(font: values.typography.font(.reaction), textColor: .label, settings: settings, text: post.reactions.text, emojiImages: emojiImages)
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
        let vertical = post.reactions.padding
        let horizontal = post.reactions.horizontalPadding
        return ReactionChipsView.Style(
            font: typography.font(.reaction),
            spacing: post.reactions.spacing,
            padding: NSDirectionalEdgeInsets(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal),
            emojiScale: CGFloat(max(post.reactions.text.emojis.customScale, post.reactions.text.emojis.unicodeScale))
        )
    }

    /// 返信のラベル。自分への返信は、タイムラインの中で気づけるよう、アイコンと文字をアプリの色で描く。
    private func replyContext(_ label: ReplyLabel, font: UIFont) -> PostContentConfiguration.Context {
        let text = label.title
        let color: UIColor = label == .toMe ? .tintColor : .secondaryLabel
        let renderer = RichTextRenderer(font: font, textColor: color, settings: settings, text: post.contextText.label, emojiImages: emojiImages)
        return PostContentConfiguration.Context(
            symbolName: "arrowshape.turn.up.left",
            symbolColor: color,
            avatar: nil,
            text: renderer.render(.plain(text, emojis: [])),
            accessibilityText: text,
            opensAccount: false
        )
    }

    /// - Parameter appearance: そのアバターを描画する部品の外観設定から読み込んだ、アバターの形とアニメーション設定。
    func avatarContent(of account: Account, appearance: AvatarAppearance) -> AvatarView.Content {
        let avatar = userDisplay(of: account).avatar(animates: appearance.animates)
        return AvatarView.Content(url: avatar.url, appearance: appearance, animates: avatar.animates)
    }

    /// 投稿のコンテキストの、ブーストした人の名前の部分をつなぐ。2つ目の部分があれば、その範囲も返す。
    /// gapは空白ではなく、前の部分の最後の文字の後ろに足す字送りで取る。空白の幅は文字の大きさで変わり、gapだけを決められないため。
    /// 最後の文字がカスタム絵文字（添付の画像）か大きく描く絵文字のときは、その文字に付けた字送りが効かないか何倍にも効くので、ゼロ幅接合子（U+200D）を足してそれに付ける。
    /// U+200Dは前の文字と1文字につながり、後ろで改行させないので、文字数で切るときに別に数えず、ハンドルだけが次の行へ移ることもない。
    static func joined(spacing: CGFloat, _ parts: [NSAttributedString]) -> (text: NSAttributedString, secondaryRange: NSRange?) {
        let text = NSMutableAttributedString()
        var secondaryRange: NSRange?
        for part in parts where part.length > 0 {
            if text.length > 0 {
                // 最後の文字は、2つ以上のUTF-16の単位でできた絵文字でも、書記素クラスタごと取る。一部にだけ字送りを付けると、絵文字が割れて描かれるため。
                let last = (text.string as NSString).rangeOfComposedCharacterSequence(at: text.length - 1)
                // 大きく描く絵文字は、ラベルで描くときに場所取りと幅のない文字に置き換わり、字送りがそのそれぞれに写って何倍にも効くので、カスタム絵文字と同じく後ろに足す。
                if text.attribute(.attachment, at: last.location, effectiveRange: nil) != nil || text.attribute(.overlaidGlyphs, at: last.location, effectiveRange: nil) != nil {
                    let attributes = text.attributes(at: last.location, effectiveRange: nil).filter { $0.key == .font || $0.key == .foregroundColor }
                    text.append(NSAttributedString(string: "\u{200D}", attributes: attributes.merging([.kern: spacing]) { $1 }))
                } else {
                    text.addAttribute(.kern, value: spacing, range: last)
                }
                secondaryRange = NSRange(location: text.length, length: part.length)
            }
            text.append(part)
        }
        return (text, secondaryRange)
    }

    /// 投稿の本文。注意書きがあっても本文を返し、折りたたむかどうかは`spoiler(of:base:color:)`で決める。
    /// 文字の大きさは「外観」の「投稿」の本文の文字にし、色は読むものなのでいちばん濃い色を既定にする。
    /// 引用ブロックは、RichTextRendererがこれより一段薄く描く。
    /// - Parameter font: 本文の文字と違う大きさで描くときの書体。通知で再掲する投稿は「外観」の「通知」の文字で描く。
    /// - Parameter enlargesEmojiOnly: 本文が絵文字だけなら、絵文字を大きく描く。タイムラインの投稿の本文だけで使い、縮めた形の再掲では使わない。
    /// - Parameter joinsLines: 段落と改行を詰めて1続きに描く。通知で再掲する投稿で使う（docs/notification-display.mdの「再掲する投稿の本文」）。
    /// - Parameter text: 絵文字の設定を参照するテキスト設定。通知で再掲する投稿は「外観」の「通知」の本文のテキスト設定で描く。
    func body(of status: Status, base: UIListContentConfiguration, color: UIColor = .label, font: UIFont? = nil, text appearanceText: TextAppearance? = nil, enlargesEmojiOnly: Bool = false, joinsLines: Bool = false) -> NSAttributedString {
        var renderer = bodyRenderer(of: status, font: font ?? values.typography.font(.body), color: color, text: appearanceText ?? post.body.text, isBody: appearanceText == nil)
        if enlargesEmojiOnly {
            renderer.emojiOnly = emojiOnlyEnlargement
        }
        let text = RichText.status(status)
        return renderer.render(joinsLines ? text.joiningLines() : text)
    }

    /// 本文のインラインの子の並び。インラインの子を置いていなければnil。
    private var bodyInlineItem: InlineItem<PostLayoutPart>? {
        if let layoutOverride {
            return layoutOverride.child(of: .body).flatMap { InlineItem($0, spacing: spacing) }
        }
        return values.bodyInlineItem
    }

    /// `part`に、文字のコンテナにつなぐ中身があるか。
    private static func inlineHasContent(_ part: PostLayoutPart, in configuration: PostContentConfiguration) -> Bool {
        switch part {
        case .translationMark: configuration.translationMarkPiece != nil
        case .name: configuration.name != nil
        case .handle: configuration.handle != nil
        case .time: true
        case .edited: configuration.showsEditedMarkInTime
        case .visibility: !configuration.visibilitySymbolNames.isEmpty
        case .attachmentSymbols: !configuration.attachmentSymbols.isEmpty
        case .contextText, .contextSymbol: configuration.context != nil
        case .spoilerText: configuration.spoilerText != nil
        case .contextAvatar: configuration.context?.avatar != nil
        // フィルターの注記は、行を作る側があとで決める（`ownFilterNote`）ので、中身があるものとして並べておく。中身がなければ、つなぐときに除く。
        case .filterNote: true
        case .body: configuration.body.length > 0
        case .avatar, .filterWarning, .spoiler, .poll, .media, .linkCard, .quote, .reactions, .actionBar: false
        }
    }

    /// 描く前に本文につなぐインラインの子。本文を描くときに先頭に作った翻訳のマークの空きは除く。つなぐ子に中身がなければnil。先に作っておいた本文の並びを使えるようにするため。
    /// - Parameter marksInRenderer: 本文を描くときに、先頭に翻訳のマークの空きを作った。
    /// - Parameter hasContent: 部品に、本文につなぐ中身があるか。
    private func bodyInline(marksInRenderer: Bool, hasContent: (PostLayoutPart) -> Bool) -> InlineItem<PostLayoutPart>? {
        guard var inline = bodyInlineItem else { return nil }
        if marksInRenderer, inline.leading.first?.part == .translationMark {
            inline.leading.removeFirst()
        }
        return inline.parts.contains(where: hasContent) ? inline : nil
    }

    /// タイムラインの投稿の本文（`configuration(for:isPinned:replyLabel:base:)`の本文）用レンダラー。本文を事前に生成するときも同じレンダラーで作る。
    /// - Parameter translation: 本文を原文の代わりに描く訳文。訳文は翻訳先の言語の字形で描き、訳文の中に残した原文の部分は投稿の言語の字形で描く。
    /// - Parameter isTranslating: 本文の訳文を待っている。訳文か、待っている原文には、先頭に翻訳のマークの空きを足す。
    func postBodyRenderer(of status: Status, translation: RichText? = nil, isTranslating: Bool = false) -> RichTextRenderer {
        var renderer = bodyRenderer(of: status, font: values.typography.font(.body), color: .label, text: post.body.text, isBody: true)
        renderer.emojiOnly = emojiOnlyEnlargement
        // 翻訳のアイコンを本文の最初のインラインの子に置いたときは、本文を描くときに先頭に空きを作る。先に作っておいた本文の並びを使えるようにするため。
        // ほかの場所に置いたときは、描く前にインラインの子としてつなぐ（`bodyInline(marksInRenderer:hasContent:)`）。
        let inline = bodyInlineItem
        renderer.marksTranslation = (translation != nil || isTranslating) && inline?.leading.first?.part == .translationMark
        renderer.translationMarkScale = CGFloat(post.translationMark.scale)
        renderer.translationMarkGap = inline?.gap
        if translation != nil {
            renderer.originalLanguage = renderer.language
            renderer.language = TimelineViewController.textLanguages(post.body.text, textLanguage: settings.resolvedTranslationTarget.minimalIdentifier)
        }
        return renderer
    }

    private var emojiOnlyEnlargement: EmojiOnlyEnlargement {
        EmojiOnlyEnlargement(
            scale: post.body.emojiOnlyScale,
            limit: Int(post.body.emojiOnlyLimit)
        )
    }

    /// HTMLではないテキスト（予約投稿の元テキストなど）を、投稿の本文と同じフォントサイズと行間で描画する。空白と改行は書いたまま残す。
    func body(plain text: String, of status: Status, base: UIListContentConfiguration) -> NSAttributedString {
        bodyRenderer(of: status, font: values.typography.font(.body), color: .label, text: post.body.text, isBody: true).render(.plain(text, emojis: status.emojis))
    }

    /// 投稿のリンクカード。出さない投稿ならnil。
    func linkCard(of status: Status) -> LinkCardView.Content? {
        let values = values
        guard placed.contains(.linkCard) else { return nil }
        return LinkCard(status: status).map {
            LinkCardView.Content(
                card: $0,
                padding: post.linkCard.padding,
                transitionDuration: tuning.value(of: TuningCatalog.linkCardTransitionDuration),
                thumbnailSide: post.linkCard.thumbnailSide,
                typography: values.typography,
                titleText: post.linkCard.title,
                detailText: post.linkCard.detail,
                showsSite: post.linkCard.showsSite,
                showsImage: post.linkCard.showsImage,
                descriptionLines: Int(post.linkCard.descriptionLines),
                lineSpacing: post.linkCard.lineSpacing,
                titleLines: Int(post.linkCard.titleLines),
                imageWidthRatio: post.linkCard.imageWidthRatio
            )
        }
    }

    /// fxtwitterから読んだXの投稿のカード。作者の行は名前だけを太くする。
    /// 本文はXの投稿の言語で描く。言語が分からなければ、使う人の言語で描く。
    /// - Parameter translation: 本文の自動翻訳の状態。訳さない投稿ではnil。
    func xPost(_ post: XPost, layout: QuoteLayout, translation: EmbedTranslation? = nil, media: MediaGridView.Content?, base: UIListContentConfiguration) -> EmbeddedPostView.Content {
        let typography = values.typography
        // Xの投稿にカスタム絵文字はないが、翻訳のマークを引用のカードと同じ大きさにするため、カードの本文と同じ倍率で描く。
        let body = translated(RichTextRenderer(font: typography.font(.xPostBody), textColor: .label, settings: settings, text: quote.body.text, emojiImages: emojiImages, textLanguage: post.language), by: translation, layout: layout)
        let font = typography.font(.xPostBody)
        let notes: [EmbeddedPostView.Content.Note] = switch post.quote {
        case .link:
            [EmbeddedPostView.Content.Note(text: noteText(PostTexts.nestedQuoteNote, symbolName: "quote.bubble", color: .tintColor, font: font), isPressable: true)]
        case .unavailable(let reason):
            [EmbeddedPostView.Content.Note(text: noteText(reason.title, symbolName: "quote.bubble", color: .secondaryLabel, font: font), isPressable: false)]
        case nil:
            []
        }
        let placed = Set(layout.parts)
        return embed(
            id: "x:\(post.id)",
            layout: layout,
            // Xの投稿者のアバターは静止画なので、アニメーションの設定によらず動かさない。
            avatar: placed.contains(.avatar) ? AvatarView.Content(url: post.authorAvatar, appearance: quote.avatar.avatar, animates: false) : nil,
            name: placed.contains(.name) ? embedName(.plain(post.authorName, emojis: []), base: base) : nil,
            handle: placed.contains(.handle) ? embedHandle(post.authorScreenName) : nil,
            opensAccount: false,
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
    /// - Parameter limitsCharacters: 文字のコンテナを最大文字数で切る。スレッドの画面で開いている投稿のカードと、注意書きのある引用元では切らない（docs/text-container.mdの「文字のコンテナ」）。
    func quote(_ quoted: Status, layout: QuoteLayout, translation: EmbedTranslation? = nil, filterWarning: PostBodyContent.Spoiler? = nil, spoiler: PostBodyContent.Spoiler?, media: MediaGridView.Content?, limitsCharacters: Bool = true, base: UIListContentConfiguration) -> EmbeddedPostView.Content {
        let font = values.typography.font(.xPostBody)
        var notes: [EmbeddedPostView.Content.Note] = []
        // カードが投稿1件分に近い重さにならないよう、投票は選択肢を並べず、あることだけを示す。
        if quoted.poll != nil {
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
        let placed = Set(layout.parts)
        let display = userDisplay(of: quoted.account)
        let renderer = translated(bodyRenderer(of: quoted, font: font, color: .label, text: quote.body.text), by: translation, layout: layout)
        let markScale = CGFloat(quote.translationMark.scale)
        var texts: [QuoteLayoutPart: NSAttributedString] = [:]
        texts[.name] = placed.contains(.name) ? embedName(.plain(display.name, emojis: display.emojis), base: base) : nil
        texts[.handle] = placed.contains(.handle) ? embedHandle(quoted.account.acct) : nil
        texts[.body] = withoutBlankLeftByHiddenEmojis(renderer.render(translation?.text ?? .status(quoted)), of: quoted, appearanceText: quote.body.text)
        // 本文を描くときに先頭に空きを作らなかったときは、インラインの子としてつなぐ空きを作る。フィルターの警告を閉じている間は、本文と一緒にアイコンも出さない。
        if translation != nil, filterWarning?.isCollapsed != true, !renderer.marksTranslation, renderer.marksTranslation(of: translation?.text ?? .status(quoted)) {
            texts[.translationMark] = RichTextRenderer.translationMarkPiece(font: font, scale: markScale)
        }
        let own = texts
        // 読み上げでは、切る前の全文（`own`）を読む。
        if limitsCharacters, quoted.spoilerText.isEmpty {
            for part in [QuoteLayoutPart.name, .handle, .body] {
                let limit = layout.characterLimit(of: part)
                guard limit.limitsCharacters, let text = texts[part], let limited = text.limitingCharacters(limit) else { continue }
                texts[part] = limited
            }
        }
        composeInline(&texts, layout: layout, marksInBody: renderer.marksTranslation)
        var content = embed(
            id: "quote:\(quoted.id)",
            layout: layout,
            avatar: placed.contains(.avatar) ? avatarContent(of: quoted.account, appearance: quote.avatar.avatar) : nil,
            name: texts[.name],
            handle: texts[.handle],
            opensAccount: true,
            filterWarning: filterWarning.map(SpoilerView.Content.init),
            spoiler: spoiler.map(SpoilerView.Content.init),
            text: texts[.body] ?? NSAttributedString(),
            translation: embedTranslation(translation),
            media: media,
            notes: notes,
            openActionName: PostTexts.openQuotedPost
        )
        content.translationMarkFont = font
        content.spokenName = own[.name]?.string
        content.spokenHandle = own[.handle]?.string
        content.spokenBody = own[.body]?.stringWithoutTranslationMark
        content.translationMarkScale = markScale
        content.wrappingParts = placed.intersection([.name, .handle]).subtracting(layout.singleLineParts)
        for part in content.wrappingParts {
            content.textEndings[part] = layout.lineLimit(of: part).ending
            content.textFadeWidths[part] = CGFloat(layout.lineLimit(of: part).fadeWidth)
        }
        return content
    }

    /// 引用のカードの文字のコンテナ（名前、ハンドル、本文）に、インラインの子をつなぐ。ほかの文字のコンテナの中に置いた部品は、自分の場所には描かない（docs/text-container.mdの「インラインの子」）。
    /// - Parameter marksInBody: 本文を描くときに、先頭に翻訳のアイコンの空きを作った。本文の先頭の子の翻訳のアイコンは、つながない。
    private func composeInline(_ texts: inout [QuoteLayoutPart: NSAttributedString], layout: QuoteLayout, marksInBody: Bool) {
        let own = texts
        var inlineParts: Set<QuoteLayoutPart> = []
        for parent in [QuoteLayoutPart.name, .handle, .body] {
            guard var item = layout.child(of: parent).flatMap({ InlineItem($0, spacing: spacing) }) else { continue }
            inlineParts.formUnion(item.parts)
            if parent == .body, marksInBody, item.leading.first?.part == .translationMark {
                item.leading.removeFirst()
            }
            texts[parent] = item.composed(own: own[parent]) { own[$0] }
        }
        for part in inlineParts where part != .body {
            texts[part] = nil
        }
        if inlineParts.contains(.body) {
            texts[.body] = NSAttributedString()
        }
    }

    /// 引用元を出せないときのカード。作者の行を出さず、理由の1行だけを控えめな色で出す。
    /// - Parameters:
    ///   - id: 引用した投稿のID。
    ///   - revealTitle: 選択して開けるときに、理由の下に添える、選択できることを示す文言。開けなければnil。
    func quotePlaceholder(id: Status.ID, message: String, revealTitle: String?, layout: QuoteLayout, base: UIListContentConfiguration) -> EmbeddedPostView.Content {
        let font = values.typography.font(.xPostBody)
        let text = NSMutableAttributedString(string: message, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel])
        if let revealTitle {
            text.append(NSAttributedString(string: "\n" + revealTitle, attributes: [.font: font, .foregroundColor: UIColor.tintColor]))
        }
        var content = embed(id: "quote-placeholder:\(id)", layout: layout, text: text, media: nil, openActionName: revealTitle ?? "")
        content.isPressable = revealTitle != nil
        return content
    }

    /// お気に入りやブーストの通知で再掲する投稿に、カードの代わりに添える、引用のある投稿であることを示す1行。
    func quoteNote(font: UIFont) -> NSAttributedString {
        noteText(PostTexts.quoteNote, symbolName: "quote.bubble", color: .secondaryLabel, font: font)
    }

    /// カスタム絵文字を出さない設定か、本文の絵文字のどれかを「表示しない」にしていて、絵文字を除いた本文に空白と改行しか残らなければ、本文のない投稿と同じく空にする。
    /// 残すと、絵文字だけの本文のあった場所に、空の行と本文とのgapが残る。
    private func withoutBlankLeftByHiddenEmojis(_ text: NSAttributedString, of status: Status, appearanceText: TextAppearance? = nil) -> NSAttributedString {
        let hidesEmojis = !(appearanceText ?? post.body.text).emojis.showsCustom || status.emojis.contains { settings.customEmojiDisplay(of: $0) == .hidden }
        guard hidesEmojis, text.string.unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) else { return text }
        return NSAttributedString()
    }

    private func embed(
        id: String,
        layout: QuoteLayout,
        avatar: AvatarView.Content? = nil,
        name: NSAttributedString? = nil,
        handle: NSAttributedString? = nil,
        opensAccount: Bool = false,
        filterWarning: SpoilerView.Content? = nil,
        spoiler: SpoilerView.Content? = nil,
        text: NSAttributedString,
        translation: EmbeddedPostView.Content.Translation? = nil,
        media: MediaGridView.Content?,
        notes: [EmbeddedPostView.Content.Note] = [],
        openActionName: String
    ) -> EmbeddedPostView.Content {
        var content = EmbeddedPostView.Content(
            id: id,
            avatar: avatar,
            name: name,
            handle: handle,
            opensAccount: opensAccount,
            avatarSize: quote.avatar.size,
            filterWarning: filterWarning,
            spoiler: spoiler,
            text: text,
            translation: translation,
            media: media,
            notes: notes,
            openActionName: openActionName,
            padding: NSDirectionalEdgeInsets(top: quote.box.paddingTop, leading: quote.box.paddingLeading, bottom: quote.box.paddingBottom, trailing: quote.box.paddingTrailing),
            innerSpacing: spacing(.s3),
            layout: layout,
            levelSpacing: Dictionary(uniqueKeysWithValues: SpacingScale.Level.allCases.map { ($0, spacing($0)) }),
            transitionDuration: tuning.value(of: TuningCatalog.linkCardTransitionDuration)
        )
        content.truncationEnding = layout.lineLimit(of: .body).ending
        content.truncationFadeWidth = CGFloat(layout.lineLimit(of: .body).fadeWidth)
        return content
    }

    /// カードの本文の自動翻訳の状態。
    struct EmbedTranslation {
        /// 本文を原文の代わりに描く訳文。訳文を待っている間はnil。
        var text: RichText?
    }

    /// 訳文か、訳文を待っている原文なら、先頭に翻訳マーク用の空きを足すレンダラーにする。
    /// 訳文を描くなら、訳文は翻訳先の言語の字形で、訳文の中に残した原文の部分は元の言語の字形で描く。
    private func translated(_ renderer: RichTextRenderer, by translation: EmbedTranslation?, layout: QuoteLayout) -> RichTextRenderer {
        var renderer = renderer
        // 翻訳のアイコンを本文の最初のインラインの子に置いたときは、本文を描くときに先頭に空きを作る。ほかの場所に置いたときは、インラインの子としてつなぐか、箱として描く。
        let inline = layout.child(of: .body).flatMap { InlineItem($0, spacing: spacing) }
        renderer.marksTranslation = translation != nil && inline?.leading.first?.part == .translationMark
        renderer.translationMarkScale = CGFloat(quote.translationMark.scale)
        renderer.translationMarkGap = inline?.gap
        guard translation?.text != nil else { return renderer }
        renderer.originalLanguage = renderer.language
        renderer.language = TimelineViewController.textLanguages(quote.body.text, textLanguage: settings.resolvedTranslationTarget.minimalIdentifier)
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

    /// カードの作者の名前。作者の行の太さで描く。
    private func embedName(_ name: RichText, base: UIListContentConfiguration) -> NSAttributedString {
        let nameFont = values.typography.font(.xPostName)
        let primary = RichTextRenderer(font: nameFont, textColor: base.textProperties.color, settings: settings, text: quote.name.text, emojiImages: emojiImages)
        return primary.render(name)
    }

    /// カードの作者のハンドル。控えめな色で描く。
    private func embedHandle(_ handle: String) -> NSAttributedString {
        let secondary = RichTextRenderer(font: values.typography.font(.xPostHandle), textColor: .secondaryLabel, settings: settings, text: quote.handle.text, emojiImages: emojiImages)
        return secondary.render(.plain("@\(handle)", emojis: []))
    }

    /// カードの補足の1行。先頭にアイコンを置く。文言はアプリのものなので、アプリの文字で描く。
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
    /// - Parameter followsPostLayout: 投稿のレイアウトに注意書きを置いているときだけ作る。カードと通知の行は、それぞれのレイアウトで決めるので、falseにする。
    /// - Parameter text: 絵文字の設定を参照するテキスト設定。nilなら注意書きのボックスのテキスト設定。
    func spoiler(of status: Status, base: UIListContentConfiguration, color: UIColor = .label, font: UIFont? = nil, text appearanceText: TextAppearance? = nil, followsPostLayout: Bool = true) -> PostBodyContent.Spoiler? {
        let values = values
        guard !status.spoilerText.isEmpty, !followsPostLayout || placed.contains(.spoiler) else { return nil }
        return PostBodyContent.Spoiler(
            text: bodyRenderer(of: status, font: font ?? values.typography.font(.spoiler), color: color, text: appearanceText ?? post.spoiler.spoiler).render(.plain(status.spoilerText, emojis: status.emojis)),
            isCollapsed: true,
            padding: post.spoiler.padding,
            bodySpacing: spacing(.s3),
            buttonFont: values.typography.font(.spoilerButton),
            buttonSpacing: post.spoiler.buttonSpacing,
            cornerRadius: post.spoiler.cornerRadius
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
        RichTextRenderer.apply(post.filterWarning.warning, to: text)
        RichTextRenderer.scaleUnicodeEmojis(in: text, range: NSRange(location: 0, length: text.length), scale: values.typography.unicodeEmojiScale(.filterWarning))
        return PostBodyContent.Spoiler(
            text: text,
            isCollapsed: true,
            kind: .filter,
            padding: post.filterWarning.padding,
            bodySpacing: spacing(.s3),
            buttonFont: values.typography.font(.filterWarningButton),
            buttonSpacing: post.filterWarning.buttonSpacing,
            cornerRadius: post.filterWarning.cornerRadius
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
        RichTextRenderer.apply(post.filterNote.text, to: text)
        RichTextRenderer.scaleUnicodeEmojis(in: text, range: NSRange(location: 0, length: text.length), scale: values.typography.unicodeEmojiScale(.filterNote))
        return text
    }

    /// 本文と注意書きは投稿した人が書いたものなので、投稿の言語で描く。
    /// 行間、段落のあいだ、引用のインデントと縦線は、本文だけが本文の部品の値を読む。注意書きや引用の本文は本文の値を借りず、項目の既定の値で描く（docs/appearance.mdの「設定の画面の作り方」）。
    /// - Parameter text: 絵文字の倍率とカスタム絵文字の設定を参照するテキスト設定。
    /// - Parameter isBody: 投稿の本文を描画するかどうか。本文だけが本文部品の行間などを参照する。
    private func bodyRenderer(of status: Status, font: UIFont, color: UIColor, text: TextAppearance, isBody: Bool = false) -> RichTextRenderer {
        typealias C = AppearanceCatalog
        let body = isBody ? post.body : nil
        return RichTextRenderer(
            font: font,
            textColor: color, settings: settings,
            text: text,
            paragraphSpacing: body?.paragraphSpacing ?? C.paragraphSpacing.defaultValue,
            lineSpacing: body?.lineSpacing ?? C.bodyLineSpacing.defaultValue,
            indentPerLevel: font.pointSize * (body?.quoteIndent ?? C.quoteIndent.defaultValue),
            quoteBarWidth: body?.quoteBarWidth ?? C.quoteBarWidth.defaultValue,
            emojiImages: emojiImages,
            textLanguage: status.language
        )
    }
}
