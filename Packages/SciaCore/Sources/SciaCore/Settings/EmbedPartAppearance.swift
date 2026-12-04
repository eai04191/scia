/// 引用レイアウトのパーツごとに参照する外観項目（docs/appearance.mdの「設定の画面の作り方」）。「外観」の「引用」のパーツ画面に並べる項目はここから求める。
public enum QuotePartAppearance {
    public typealias C = AppearanceCatalog
    public typealias T = AppearanceTexts

    public static func reads(of part: QuoteLayoutPart) -> any AppearanceReads.Type {
        switch part {
        case .avatar: Avatar.self
        case .name: Name.self
        case .handle: Handle.self
        case .filterWarning: FilterWarning.self
        case .spoiler: Spoiler.self
        case .body: Body.self
        case .media: Media.self
        case .note: Note.self
        case .translationMark: TranslationMark.self
        }
    }

    public struct Box: AppearanceReads {
        public let paddingTop: Double
        public let paddingBottom: Double
        public let paddingLeading: Double
        public let paddingTrailing: Double
        public init(_ s: AppearanceSource) {
            paddingTop = s.value(C.xPostPaddingTop, at: .part(.xPostPaddingTop))
            paddingBottom = s.value(C.xPostPaddingBottom, at: .part(.xPostPaddingBottom))
            paddingLeading = s.value(C.xPostPaddingLeading, at: .part(.xPostPaddingLeading))
            paddingTrailing = s.value(C.xPostPaddingTrailing, at: .part(.xPostPaddingTrailing))
        }
    }

    public struct Avatar: AppearanceReads {
        public let size: Double
        public let avatar: AvatarAppearance
        public init(_ s: AppearanceSource) {
            size = s.value(C.xPostAvatarSize, at: .part(.xPostAvatar))
            avatar = s.avatar(corners: .part(.xPostAvatar), image: .part(.xPostAvatar))
        }
    }

    public struct Name: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.quoteName)
        }
    }

    public struct Handle: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.quoteHandle)
        }
    }

    /// カード内のフィルター警告は、投稿と同じコンポーネントで描画する（docs/quote-layout.md）。
    public struct FilterWarning: AppearanceReads {
        public init(_ s: AppearanceSource) {}
    }

    /// カード内の注意書きは、投稿と同じコンポーネントで描画する（docs/quote-layout.md）。
    public struct Spoiler: AppearanceReads {
        public init(_ s: AppearanceSource) {}
    }

    public struct Body: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.quoteBody)
        }
    }

    /// カード内のメディアは配置方法以外を投稿メディアと同じ設定にする。「投稿と同じ」を選んだ場合の配置方法も投稿メディアに従う。
    public struct Media: AppearanceReads {
        public let arrangement: EmbedMediaArrangement
        public let post: PostPartAppearance.Media
        public init(_ s: AppearanceSource) {
            arrangement = s.choice(\.embedMediaArrangement, at: .firstOf([.part(.xPostBesideMedia), .part(.xPostMedia)]))
            post = s.follow(PostPartAppearance.Media.self, as: SettingsTexts.Appearance.quoteMedia)
        }

        /// カード内で使用するメディア配置方法。
        public var resolvedArrangement: MediaArrangement {
            arrangement.resolved(post: post.arrangement)
        }
    }

    public struct Note: AppearanceReads {
        public init(_ s: AppearanceSource) {}
    }

    public struct TranslationMark: AppearanceReads {
        public let scale: Double
        public init(_ s: AppearanceSource) {
            scale = s.value(C.quoteTranslationMarkScale, at: .part(.xPostTranslationMark))
        }
    }
}

/// 通知レイアウトのパーツごとに参照する外観項目（docs/appearance.mdの「設定の画面の作り方」）。「外観」の「通知」のパーツおよびグループ画面に並べる項目はここから求める。
public enum NotificationPartAppearance {
    public typealias N = NotificationAppearanceCatalog
    public typealias T = AppearanceTexts

    public static func reads(of part: NotificationLayoutPart) -> any AppearanceReads.Type {
        switch part {
        case .symbol: Symbol.self
        case .groupAvatars: GroupAvatars.self
        case .header: Header.self
        case .handle: Handle.self
        case .spoiler: Spoiler.self
        case .body: Body.self
        case .thumbnails: Thumbnails.self
        case .quoteNote: QuoteNote.self
        }
    }

    public static func reads(ofGroup id: AppearanceGroup.ID) -> (any AppearanceReads.Type)? {
        switch id {
        case "context": Context.self
        case "row": Row.self
        default: nil
        }
    }

    /// 通知行の余白とアバター列の幅。行余白は通知の設定値で決まり、アバター列幅は「外観」の「投稿」に従う（docs/appearance.mdの「「外観」の「通知」」）。
    public struct Row: AppearanceReads {
        public let paddingTop: Double
        public let paddingBottom: Double
        public let paddingLeading: Double
        public let paddingTrailing: Double
        public let avatarSize: Double
        public init(_ s: AppearanceSource) {
            paddingTop = s.value(N.rowPaddingTop, at: .part(.notificationRowPaddingTop))
            paddingBottom = s.value(N.rowPaddingBottom, at: .part(.notificationRowPaddingBottom))
            paddingLeading = s.value(N.rowPaddingLeading, at: .part(.notificationRowPaddingLeading))
            paddingTrailing = s.value(N.rowPaddingTrailing, at: .part(.notificationRowPaddingTrailing))
            avatarSize = s.follow(PostPartAppearance.Avatar.self) { $0.value(AppearanceCatalog.avatarSize, at: .part(.avatar)) }
        }
    }

    public struct Symbol: AppearanceReads {
        public let favouriteIcon: FavouriteIcon
        public let size: Double
        public let spacing: Double
        public init(_ s: AppearanceSource) {
            favouriteIcon = s.follow(GlobalAppearance.self) { FavouriteIcon.named($0.choice(\.favouriteSymbol, at: .part(.notificationSymbol))) ?? .star }
            size = s.value(N.symbolText, at: .firstOf([.part(.notificationSymbol), .part(.contextSymbol)]))
            spacing = s.value(N.symbolSpacing, at: .firstOf([
                .horizontalGap(leading: [.notificationSymbol], trailing: [.notificationHeader]),
                .horizontalGap(leading: [.contextSymbol], trailing: [.contextText]),
            ]))
        }
    }

    public struct GroupAvatars: AppearanceReads {
        public let size: Double
        public let spacing: Double
        public let avatar: AvatarAppearance
        public init(_ s: AppearanceSource) {
            size = s.value(N.groupAvatarSize, at: .part(.groupAvatars))
            spacing = s.value(N.groupAvatarSpacing, at: .part(.groupAvatarGaps))
            avatar = s.avatar(corners: .part(.groupAvatars), image: .part(.groupAvatars))
        }
    }

    public struct Header: AppearanceReads {
        public let text: TextAppearance
        public let avatarSize: Double
        public let avatarNameSpacing: Double
        public let avatar: AvatarAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.notificationHeader)
            avatarSize = s.value(N.headerAvatarSize, at: .firstOf([.part(.notificationHeaderAvatar), .part(.notificationHeader)]))
            avatarNameSpacing = s.value(N.headerAvatarNameSpacing, at: .firstOf([.part(.notificationHeaderAvatarGap), .part(.notificationHeader)]))
            avatar = s.avatar(corners: .part(.notificationHeaderAvatar), image: .part(.notificationHeaderAvatar))
        }
    }

    public struct Handle: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.notificationAccount)
        }
    }

    /// 注意書きは投稿と同じコンポーネントで描画し、外観は「外観」の「投稿」で設定する（docs/notification-layout.md）。
    public struct Spoiler: AppearanceReads {
        public init(_ s: AppearanceSource) {}
    }

    public struct Body: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.notificationQuotedBody)
        }
    }

    public struct Thumbnails: AppearanceReads {
        public let size: Double
        public let spacing: Double
        public init(_ s: AppearanceSource) {
            size = s.value(N.quotedThumbnailSize, at: .part(.quotedThumbnails))
            spacing = s.value(N.quotedThumbnailSpacing, at: .part(.quotedThumbnailGaps))
        }
    }

    public struct QuoteNote: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.notificationQuotedNote)
        }
    }

    public struct Context: AppearanceReads {
        public let text: TextAppearance
        public init(_ s: AppearanceSource) {
            text = s.text(T.notificationContext)
        }
    }
}

/// 引用カードを構成するときに参照する、パーツごとの設定型。
@MainActor
public struct QuoteRowAppearance {
    public typealias Q = QuotePartAppearance
    public let box: Q.Box
    public let avatar: Q.Avatar
    public let name: Q.Name
    public let handle: Q.Handle
    public let body: Q.Body
    public let media: Q.Media
    public let translationMark: Q.TranslationMark
    /// カード内でアニメーションするカスタム絵文字を再生するか。カードの名前と本文のいずれかが再生設定なら再生する。
    public let animatesCustomEmojis: Bool

    public init(_ s: AppearanceSource) {
        box = Q.Box(s)
        avatar = Q.Avatar(s)
        let (name, namesAnimate) = s.animatesCustomEmojis { Q.Name($0) }
        self.name = name
        handle = Q.Handle(s)
        let (body, bodyAnimates) = s.animatesCustomEmojis { Q.Body($0) }
        self.body = body
        animatesCustomEmojis = namesAnimate || bodyAnimates
        media = Q.Media(s)
        translationMark = Q.TranslationMark(s)
    }
}

/// 通知行を構成するときに参照する、パーツごと・分類ごとの設定型。
@MainActor
public struct NotificationRowAppearance {
    public typealias P = NotificationPartAppearance
    public let row: P.Row
    public let symbol: P.Symbol
    public let groupAvatars: P.GroupAvatars
    public let header: P.Header
    public let handle: P.Handle
    public let body: P.Body
    public let thumbnails: P.Thumbnails
    public let quoteNote: P.QuoteNote
    public let context: P.Context

    public init(_ s: AppearanceSource) {
        row = P.Row(s)
        symbol = P.Symbol(s)
        groupAvatars = P.GroupAvatars(s)
        header = P.Header(s)
        handle = P.Handle(s)
        body = P.Body(s)
        thumbnails = P.Thumbnails(s)
        quoteNote = P.QuoteNote(s)
        context = P.Context(s)
    }
}

/// ユーザー行（フォロー一覧などの行）が参照する外観項目。独自の設定画面を持たないため、すべての項目を所有者の設定に従って参照する（docs/appearance.mdの「設定の画面の作り方」）。
/// 行の余白とアバターサイズは、同じ一覧に並ぶ投稿行と揃えるため「外観」の「投稿」に従う。
public struct AccountRowAppearance: AppearanceReads {
    public let margins: PostPartAppearance.Row
    public let avatarSize: Double
    public let avatar: AvatarAppearance
    /// 名前のテキスト。
    public let text: TextAppearance

    public init(_ s: AppearanceSource) {
        margins = s.follow(PostPartAppearance.Row.self) { PostPartAppearance.Row(paddingOnly: $0) }
        avatarSize = s.follow(PostPartAppearance.Avatar.self) { $0.value(AppearanceCatalog.avatarSize, at: .part(.avatar)) }
        avatar = s.avatar(corners: .part(.accountRowAvatar), image: .part(.accountRowAvatar))
        text = s.plainText(at: .part(.accountRowName))
    }
}
