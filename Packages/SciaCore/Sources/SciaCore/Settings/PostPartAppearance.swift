/// 投稿行の各パーツが参照する外観項目。投稿行を組み立てるコードはパーツごとにこの型のみを受け取って参照する。
/// 「外観」の「投稿」の各パーツ画面に並べる項目は、ここで参照する項目から求める（docs/appearance.mdの「設定の画面の作り方」）。
/// 項目の表示順は画面内の並び順（テキストセクション、選択項目、数値項目の各グループ内で参照した順）になる。
public enum PostPartAppearance {
    public typealias C = AppearanceCatalog
    public typealias T = AppearanceTexts

    /// パーツが参照する設定型。
    public static func reads(of part: PostLayoutPart) -> any AppearanceReads.Type {
        switch part {
        case .contextSymbol: ContextSymbol.self
        case .contextAvatar: ContextAvatar.self
        case .contextText: ContextText.self
        case .avatar: Avatar.self
        case .name: Name.self
        case .handle: Handle.self
        case .time: Time.self
        case .visibility: Visibility.self
        case .edited: Edited.self
        case .filterWarning: FilterWarning.self
        case .spoiler: Spoiler.self
        case .spoilerText: SpoilerText.self
        case .body: Body.self
        case .poll: Poll.self
        case .media: Media.self
        case .linkCard: LinkCard.self
        case .quote: Quote.self
        case .attachmentSymbols: AttachmentSymbols.self
        case .reactions: Reactions.self
        case .filterNote: FilterNote.self
        case .actionBar: ActionBar.self
        case .translationMark: TranslationMark.self
        }
    }

    /// 個別パーツに紐付かないグループが参照する設定型。
    public static func reads(ofGroup id: AppearanceGroup.ID) -> (any AppearanceReads.Type)? {
        switch id {
        case "row": Row.self
        case "reactionGlow": ReactionGlow.self
        default: nil
        }
    }

    /// 行の余白と区切り線。ユーザー行の余白もこれに従う（docs/appearance.mdの「「外観」の「通知」」）。
    public struct Row: AppearanceReads {
        public let showsSeparators: Bool
        public let paddingTop: Double
        public let paddingBottom: Double
        public let paddingLeading: Double
        public let paddingTrailing: Double
        public init(_ s: AppearanceSource) {
            self.init(s, showsSeparators: s.choice(\.showsSeparators, at: .part(.separatorLine)))
        }

        /// 余白のみを参照する。ユーザー行のように行余白だけに従うときに使う。
        public init(paddingOnly s: AppearanceSource) {
            self.init(s, showsSeparators: true)
        }

        private init(_ s: AppearanceSource, showsSeparators: Bool) {
            self.showsSeparators = showsSeparators
            paddingTop = s.value(C.rowPaddingTop, at: .part(.rowPaddingTop))
            paddingBottom = s.value(C.rowPaddingBottom, at: .part(.rowPaddingBottom))
            paddingLeading = s.value(C.rowPaddingLeading, at: .part(.rowPaddingLeading))
            paddingTrailing = s.value(C.rowPaddingTrailing, at: .part(.rowPaddingTrailing))
        }
    }

    /// お気に入りとブーストの光。
    public struct ReactionGlow: AppearanceReads {
        public let favouriteIcon: FavouriteIcon
        public let shows: Bool
        public let drawsInHDR: Bool
        public let icons: ReactionGlowIcons
        public let fillsWidthWhenAlone: Bool
        public let lightFavouriteColor: ReactionGlowLightFavouriteColor
        public let height: Double
        public let darkOpacity: Double
        public let lightOpacity: Double
        public let blendWidth: Double
        public let iconSize: Double
        public let iconOpacity: Double
        public init(_ s: AppearanceSource) {
            favouriteIcon = s.follow(GlobalAppearance.self) { FavouriteIcon.named($0.choice(\.favouriteSymbol, at: .part(.reactionGlowIcons))) ?? .star }
            shows = s.choice(\.showsReactionGlow, at: .part(.reactionGlow))
            drawsInHDR = s.choice(\.drawsReactionGlowInHDR, at: .part(.reactionGlow))
            icons = s.choice(\.reactionGlowIcons, at: .firstOf([.part(.reactionGlowIcons), .part(.reactionGlow)]))
            fillsWidthWhenAlone = s.choice(\.reactionGlowFillsWidthWhenAlone, at: .firstOf([.part(.reactionGlowAlone), .part(.reactionGlow)]))
            lightFavouriteColor = s.choice(\.reactionGlowLightFavouriteColor, at: .part(.reactionGlow))
            height = s.value(C.reactionGlowHeight, at: .part(.reactionGlow))
            darkOpacity = s.value(C.reactionGlowDarkOpacity, at: .part(.reactionGlow))
            lightOpacity = s.value(C.reactionGlowLightOpacity, at: .part(.reactionGlow))
            blendWidth = s.value(C.reactionGlowBlendWidth, at: .part(.reactionGlowBlend))
            iconSize = s.value(C.reactionGlowIconSize, at: .firstOf([.part(.reactionGlowIcons), .part(.reactionGlow)]))
            iconOpacity = s.value(C.reactionGlowIconOpacity, at: .firstOf([.part(.reactionGlowIcons), .part(.reactionGlow)]))
        }
    }

    public struct ContextSymbol: AppearanceReads {
        public let symbolSize: Double
        public init(_ s: AppearanceSource) {
            symbolSize = s.value(C.contextSymbolText, at: .part(.contextSymbol))
        }
    }

    public struct ContextAvatar: AppearanceReads {
        public let size: Double
        public let avatar: AvatarAppearance
        public init(_ s: AppearanceSource) {
            size = s.value(C.contextAvatarSize, at: .part(.contextAvatar))
            avatar = s.avatar(corners: .part(.contextAvatar), image: .part(.contextAvatar))
        }
    }

    public struct ContextText: AppearanceReads {
        public let name: TextAppearance
        public let secondary: TextAppearance
        public let label: TextAppearance
        public let nameStyle: StatusNameStyle
        public let showsReplyLabel: Bool
        public let partsSpacing: Double
        public init(_ s: AppearanceSource) {
            name = s.text(T.contextName)
            secondary = s.text(T.contextSecondary)
            label = s.text(T.contextLabel)
            nameStyle = s.choice(\.contextNameStyle, at: .part(.boostLine))
            showsReplyLabel = s.choice(\.showsReplyLabel, at: .part(.replyLabelSlot))
            partsSpacing = s.value(C.contextPartsSpacing, at: .firstOf([.horizontalGap(leading: [.contextText], trailing: [.contextSecondary]), .part(.contextLine)]))
        }
    }

    public struct Avatar: AppearanceReads {
        public let showsReplyLines: Bool
        public let size: Double
        public let replyLineWidth: Double
        public let replyLineGap: Double
        public let avatar: AvatarAppearance
        public init(_ s: AppearanceSource) {
            showsReplyLines = s.choice(\.showsReplyLines, at: .part(.replyLineSlot))
            size = s.value(C.avatarSize, at: .part(.avatar))
            replyLineWidth = s.value(C.replyLineWidth, at: .firstOf([.part(.replyLineBelow), .part(.replyLineSlot)]))
            replyLineGap = s.value(C.replyLineGap, at: .firstOf([.verticalGap(above: [.avatar], below: [.replyLineBelow]), .part(.replyLineSlot)]))
            avatar = s.avatar(corners: .part(.avatarCorners), image: .part(.avatar))
        }
    }

    public struct Name: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.name)
        }
    }

    public struct Handle: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.handle)
        }
    }

    public struct Time: AppearanceReads {
        public let text: TextAppearance
        public let style: StatusTimeStyle
        public init(_ s: AppearanceSource) {
            text = s.text(T.time)
            style = s.choice(\.statusTimeStyle, at: .firstOf([.part(.time), .part(.timeSlot)]))
        }
    }

    public struct Visibility: AppearanceReads {
        public let shows: [VisibilitySymbolSwitch: Bool]
        public let symbolSize: Double
        public init(_ s: AppearanceSource) {
            shows = Dictionary(uniqueKeysWithValues: VisibilitySymbolSwitch.allCases.map { ($0, s.choice(\.[showsVisibilitySymbol: $0], at: .firstOf([.part(.visibilitySymbol), .part(.timeSlot)]))) })
            symbolSize = s.value(C.visibilityText, at: .firstOf([.part(.visibilitySymbol), .part(.timeSlot)]))
        }

        /// `visibility`の投稿に公開範囲アイコンを表示するか。サーバー独自の公開範囲は常に表示する（`AppearanceChoices.showsVisibilitySymbol(for:)`と同様）。
        public func shows(for visibility: Status.Visibility) -> Bool {
            VisibilitySymbolSwitch(visibility).map { shows[$0] ?? true } ?? true
        }
    }

    public struct Edited: AppearanceReads {
        public let text: TextAppearance
        public let style: EditedMarkStyle
        public let markText: String
        public let markSymbol: String
        public init(_ s: AppearanceSource) {
            text = s.text(T.edited)
            style = s.choice(\.editedMarkStyle, at: .firstOf([.part(.editedMark), .part(.timeSlot)]))
            markText = s.choice(\.editedMarkText, at: .firstOf([.part(.editedMark), .part(.timeSlot)]))
            markSymbol = s.choice(\.editedMarkSymbol, at: .firstOf([.part(.editedMark), .part(.timeSlot)]))
        }

        /// 現在の編集済みマーク。
        public var mark: EditedMark {
            switch style {
            case .text: .text(markText)
            case .symbol: .symbol(markSymbol)
            }
        }
    }

    public struct FilterWarning: AppearanceReads {
        public let warning: TextAppearance
        public let button: TextAppearance
        public let buttonSpacing: Double
        public let padding: Double
        public let cornerRadius: Double
        public init(_ s: AppearanceSource) {
            warning = s.text(T.filterWarning)
            button = s.text(T.filterWarningButton)
            buttonSpacing = s.value(C.filterWarningButtonSpacing, at: .part(.filterWarning))
            padding = s.value(C.filterWarningPadding, at: .part(.filterWarning))
            cornerRadius = s.value(C.filterWarningCornerRadius, at: .part(.filterWarning))
        }
    }

    public struct Spoiler: AppearanceReads {
        public let spoiler: TextAppearance
        public let button: TextAppearance
        public let buttonSpacing: Double
        public let padding: Double
        public let cornerRadius: Double
        public init(_ s: AppearanceSource) {
            spoiler = s.text(T.spoiler)
            button = s.text(T.spoilerButton)
            buttonSpacing = s.value(C.spoilerButtonSpacing, at: .verticalGap(above: [.spoilerText], below: [.spoilerButton]))
            padding = s.value(C.spoilerPadding, at: .part(.spoilerPaddingBands))
            cornerRadius = s.value(C.spoilerCornerRadius, at: .part(.spoilerCorners))
        }
    }

    public struct SpoilerText: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.spoilerText)
        }
    }

    public struct Body: AppearanceReads {
        public let text: TextAppearance
        public let lineSpacing: Double
        public let paragraphSpacing: Double
        public let quoteIndent: Double
        public let quoteBarWidth: Double
        public let emojiOnlyScale: Double
        public let emojiOnlyLimit: Double
        public init(_ s: AppearanceSource) {
            text = s.text(T.body)
            lineSpacing = s.value(C.bodyLineSpacing, at: .firstOf([.part(.bodyLineGaps), .part(.bodyText)]))
            paragraphSpacing = s.value(C.paragraphSpacing, at: .firstOf([.part(.bodyParagraphGaps), .part(.bodyText)]))
            quoteIndent = s.value(C.quoteIndent, at: .firstOf([.part(.quoteIndent), .part(.bodyText)]))
            quoteBarWidth = s.value(C.quoteBarWidth, at: .firstOf([.part(.quoteBars), .part(.bodyText)]))
            emojiOnlyScale = s.value(C.emojiOnlyScale, at: .firstOf([.part(.emojiOnlyEmojis), .part(.emojiOnlyBody)]))
            emojiOnlyLimit = s.value(C.emojiOnlyLimit, at: .part(.emojiOnlyBody))
        }
    }

    public struct Poll: AppearanceReads {
        public let option: TextAppearance
        public let footer: TextAppearance
        public let optionSpacing: Double
        public let optionPadding: Double
        public let optionHorizontalPadding: Double
        public let optionCornerRadius: Double
        public let footerSpacing: Double
        public init(_ s: AppearanceSource) {
            option = s.text(T.pollOption)
            footer = s.text(T.pollFooter)
            optionSpacing = s.value(C.pollOptionSpacing, at: .part(.pollOptionGaps))
            optionPadding = s.value(C.pollOptionPadding, at: .part(.pollOptionPadding))
            optionHorizontalPadding = s.value(C.pollOptionHorizontalPadding, at: .part(.pollOptionSidePadding))
            optionCornerRadius = s.value(C.pollOptionCornerRadius, at: .part(.pollOptionCorners))
            footerSpacing = s.value(C.pollFooterSpacing, at: .verticalGap(above: [.pollOptions], below: [.pollFooter]))
        }
    }

    public struct Media: AppearanceReads {
        public let display: MediaDisplay
        public let arrangement: MediaArrangement
        public let tiltsStackedPhotos: Bool
        public let showsBadges: Bool
        public let tileSpacing: Double
        public let tallestAspectRatio: Double
        public let widestAspectRatio: Double
        public let besideSide: Double
        public init(_ s: AppearanceSource) {
            display = s.mediaDisplay(at: .firstOf([.part(.media), .part(.besideMedia)]))
            arrangement = s.choice(\.mediaArrangement, at: .firstOf([.part(.besideMedia), .part(.media)]))
            tiltsStackedPhotos = s.choice(\.tiltsStackedPhotos, at: .firstOf([.part(.besideMedia), .part(.xPostBesideMedia), .part(.media)]))
            showsBadges = s.choice(\.showsMediaBadges, at: .part(.mediaBadgeSlot))
            tileSpacing = s.value(C.mediaTileSpacing, at: .part(.mediaTileGaps))
            tallestAspectRatio = s.value(C.mediaTallestAspectRatio, at: .firstOf([.part(.singleTallMedia), .part(.singleMedia)]))
            widestAspectRatio = s.value(C.mediaWidestAspectRatio, at: .firstOf([.part(.singleWideMedia), .part(.singleMedia)]))
            besideSide = s.value(C.mediaBesideSide, at: .firstOf([.part(.besideMedia), .part(.xPostBesideMedia), .part(.media)]))
        }
    }

    public struct LinkCard: AppearanceReads {
        public let title: TextAppearance
        public let detail: TextAppearance
        public let showsImage: Bool
        public let thumbnailSide: LinkCardThumbnailSide
        public let showsSite: Bool
        public let titleLines: Double
        public let descriptionLines: Double
        public let lineSpacing: Double
        public let imageWidthRatio: Double
        public let padding: Double
        public init(_ s: AppearanceSource) {
            title = s.text(T.linkCardTitle)
            detail = s.text(T.linkCardDetail)
            showsImage = s.choice(\.showsLinkCardImage, at: .part(.cardImageSlot))
            thumbnailSide = s.choice(\.linkCardThumbnailSide, at: .part(.card))
            showsSite = s.choice(\.showsLinkCardSite, at: .part(.cardSiteSlot))
            titleLines = s.value(C.linkCardTitleLines, at: .part(.cardTitle))
            descriptionLines = s.value(C.linkCardDescriptionLines, at: .firstPart([.cardDescription, .card]))
            lineSpacing = s.value(C.linkCardLineSpacing, at: .firstOf([.part(.cardLineGaps), .part(.card)]))
            imageWidthRatio = s.value(C.linkCardImageWidthRatio, at: .firstOf([.part(.cardImage), .part(.cardImageSlot)]))
            padding = s.value(C.linkCardPadding, at: .part(.cardPaddingBands))
        }
    }

    /// 引用カード内の外観は「外観」の「引用」で設定するため、投稿パーツ側では参照しない。
    public struct Quote: AppearanceReads {
        public init(_ s: AppearanceSource) {}
    }

    public struct AttachmentSymbols: AppearanceReads {
        public let symbolSize: Double
        public init(_ s: AppearanceSource) {
            symbolSize = s.value(C.attachmentSymbolsText, at: .part(.media))
        }
    }

    public struct Reactions: AppearanceReads {
        public let text: TextAppearance
        public let spacing: Double
        public let padding: Double
        public let horizontalPadding: Double
        public init(_ s: AppearanceSource) {
            text = s.text(T.reaction)
            spacing = s.value(C.reactionSpacing, at: .part(.reactionGaps))
            padding = s.value(C.reactionPadding, at: .part(.reactionPaddingBands))
            horizontalPadding = s.value(C.reactionHorizontalPadding, at: .part(.reactionSidePaddingBands))
        }
    }

    public struct FilterNote: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.filterNote)
        }
    }

    public struct ActionBar: AppearanceReads {
        public let favouriteIcon: FavouriteIcon
        public let showsCounts: Bool
        public let iconSize: Double
        public let padding: Double
        /// お気に入り済み状態のボタンは、光と同じ色で描画する（docs/post-action-bar.md）。
        public let lightFavouriteColor: ReactionGlowLightFavouriteColor
        public let counts: TextAppearance
        public init(_ s: AppearanceSource) {
            favouriteIcon = s.follow(GlobalAppearance.self) { FavouriteIcon.named($0.choice(\.favouriteSymbol, at: .part(.actionBarIcons))) ?? .star }
            showsCounts = s.choice(\.showsActionBarCounts, at: .firstOf([.part(.actionBarCounts), .part(.actionBar)]))
            counts = s.text(T.actionBarCounts)
            iconSize = s.value(C.actionBarIconSize, at: .part(.actionBarIcons))
            padding = s.value(C.actionBarPadding, at: .part(.actionBarPaddingBands))
            lightFavouriteColor = s.follow(ReactionGlow.self) { $0.choice(\.reactionGlowLightFavouriteColor, at: .part(.actionBarIcons)) }
        }
    }

    public struct TranslationMark: AppearanceReads {
        public let scale: Double
        public init(_ s: AppearanceSource) {
            scale = s.value(C.translationMarkScale, at: .part(.translationMark))
        }
    }
}

/// 投稿行を組み立てるときに参照する、パーツごと・グループごとの設定型。行の組み立てコードはここからパーツごとの設定型を受け取り、他の経路から直接項目を参照しない。
@MainActor
public struct PostRowAppearance {
    public typealias P = PostPartAppearance
    public let row: P.Row
    public let reactionGlow: P.ReactionGlow
    public let contextSymbol: P.ContextSymbol
    public let contextAvatar: P.ContextAvatar
    public let contextText: P.ContextText
    public let avatar: P.Avatar
    public let name: P.Name
    public let handle: P.Handle
    public let time: P.Time
    public let visibility: P.Visibility
    public let edited: P.Edited
    public let filterWarning: P.FilterWarning
    public let spoiler: P.Spoiler
    public let spoilerText: P.SpoilerText
    public let body: P.Body
    public let poll: P.Poll
    public let media: P.Media
    public let linkCard: P.LinkCard
    public let attachmentSymbols: P.AttachmentSymbols
    public let reactions: P.Reactions
    public let filterNote: P.FilterNote
    public let actionBar: P.ActionBar
    public let translationMark: P.TranslationMark
    /// アニメーションするカスタム絵文字を再生するパーツ集合。パーツが参照するテキスト項目のいずれかが再生設定なら再生する。引用カード内は`QuoteRowAppearance`で決定する。
    public let animatedEmojiParts: Set<PostLayoutPart>

    public init(_ s: AppearanceSource) {
        var animated: Set<PostLayoutPart> = []
        func read<R>(_ part: PostLayoutPart, _ make: (AppearanceSource) -> R) -> R {
            let (value, animates) = s.animatesCustomEmojis(reading: make)
            if animates { animated.insert(part) }
            return value
        }
        row = P.Row(s)
        reactionGlow = P.ReactionGlow(s)
        contextSymbol = read(.contextSymbol) { P.ContextSymbol($0) }
        contextAvatar = read(.contextAvatar) { P.ContextAvatar($0) }
        contextText = read(.contextText) { P.ContextText($0) }
        avatar = read(.avatar) { P.Avatar($0) }
        name = read(.name) { P.Name($0) }
        handle = read(.handle) { P.Handle($0) }
        time = read(.time) { P.Time($0) }
        visibility = read(.visibility) { P.Visibility($0) }
        edited = read(.edited) { P.Edited($0) }
        filterWarning = read(.filterWarning) { P.FilterWarning($0) }
        spoiler = read(.spoiler) { P.Spoiler($0) }
        spoilerText = read(.spoilerText) { P.SpoilerText($0) }
        body = read(.body) { P.Body($0) }
        poll = read(.poll) { P.Poll($0) }
        media = read(.media) { P.Media($0) }
        linkCard = read(.linkCard) { P.LinkCard($0) }
        attachmentSymbols = read(.attachmentSymbols) { P.AttachmentSymbols($0) }
        reactions = read(.reactions) { P.Reactions($0) }
        filterNote = read(.filterNote) { P.FilterNote($0) }
        actionBar = read(.actionBar) { P.ActionBar($0) }
        translationMark = read(.translationMark) { P.TranslationMark($0) }
        animatedEmojiParts = animated
    }
}
