public import Foundation

/// 見本の投稿に添付する写真。どれもUnsplashの写真（Unsplash License）を、見本の大きさに縮小してAVIFにした。
/// 比率の上限を見せる写真は、既定の上限を超える比率にする。上限ちょうどでは、値を変えても見本が変わらないため。
public enum PreviewPhoto: String, CaseIterable, Sendable {
    /// 縦長の比率の上限（既定は3:4）を超える、2:3の写真。
    case tall = "preview-tall"
    /// 横長の比率の上限（既定は3:1）を超える、4:1の写真。ボートが入るよう、元の16:9から切り抜いた。
    case wide = "preview-wide"
    /// 2枚並べる投稿の1枚目。
    case gridFirst = "preview-grid-1"
    /// 2枚並べる投稿の2枚目。
    case gridSecond = "preview-grid-2"

    /// 撮った人。Unsplashの写真のページに出る名前。
    public var photographer: String {
        switch self {
        case .tall: "Nick"
        case .wide: "Ishan @seefromthesky"
        case .gridFirst, .gridSecond: "Alperen Erfidan"
        }
    }

    /// Unsplashの写真のページ。
    public var page: String {
        switch self {
        case .tall: "https://unsplash.com/photos/ElDn5SmTmB4"
        case .wide: "https://unsplash.com/photos/qE1Y8GQKhEk"
        case .gridFirst: "https://unsplash.com/photos/jDGw_rE0XAk"
        case .gridSecond: "https://unsplash.com/photos/cM-6-zgw-pg"
        }
    }

    /// 写真を付けた見本の投稿の本文に書くクレジット。Unsplashの「Photo by 撮った人 on Unsplash」の書き方で、「Photo」を写真のページへのリンクにする。
    /// 同じ人の写真が続くときは、「Photo and photo by 撮った人 on Unsplash」とまとめる。
    public static func credit(_ photos: [PreviewPhoto]) -> String {
        var groups: [(photographer: String, photos: [PreviewPhoto])] = []
        for photo in photos {
            if groups.last?.photographer == photo.photographer {
                groups[groups.count - 1].photos.append(photo)
            } else {
                groups.append((photo.photographer, [photo]))
            }
        }
        let credits = groups.map { group in
            let links = group.photos.enumerated().map { index, photo in
                "<a href=\"\(photo.page)\">\(index == 0 ? "Photo" : "photo")</a>"
            }
            return links.joined(separator: " and ") + " by \(group.photographer) on Unsplash"
        }
        return "<p>\(credits.joined(separator: TextLists.plainSeparator))</p>"
    }
}

/// 見本の投稿と通知に使う画像の場所。画像はUIが用意し、通信しないで読めるURLで渡す（`ImageStores`の`localData`で返す）。
public struct PreviewSampleSources: Sendable {
    /// 見本のアカウントのアバター。
    public var avatar: URL?
    /// アニメーションを再生する設定の違いを見せる、動くアバター。用意できなければnilにし、動かないアバターを使う。
    public var animatedAvatar: URL?
    /// リンクカードの画像。ライトモードとダークモードの両方に用意する。
    public var darkCard: URL?
    public var lightCard: URL?
    public var photos: [PreviewPhoto: URL]
    /// リンクカードのリンク先。なければ、リンクカードの見本を出さない。
    public var linkCardURL: URL?

    public init(avatar: URL?, animatedAvatar: URL?, darkCard: URL?, lightCard: URL?, photos: [PreviewPhoto: URL], linkCardURL: URL?) {
        self.avatar = avatar
        self.animatedAvatar = animatedAvatar
        self.darkCard = darkCard
        self.lightCard = lightCard
        self.photos = photos
        self.linkCardURL = linkCardURL
    }
}

/// 「外観」の「投稿」で、最後に触った項目。見本のどこを示すかと、どの見本を足すかを決める。
public enum AppearanceFocus: Hashable, Sendable {
    case value(AppearanceValue)
    case choice(AppearanceChoice)

    /// 見本を描く外観モードを決める、この項目が効く外観モード。
    public enum Scheme: Sendable {
        case light
        case dark
    }

    /// この項目が効く外観モード。どちらのモードでも効く項目はnil。片方のモードにしか効かない項目を触っている間は、見本をそのモードで描く。
    public var scheme: Scheme? {
        switch self {
        case .value(AppearanceCatalog.reactionGlowDarkOpacity): .dark
        case .value(AppearanceCatalog.reactionGlowLightOpacity): .light
        case .choice(let choice) where choice.appliesOnlyInLightAppearance: .light
        default: nil
        }
    }
}

/// 「外観」の「投稿」の見本で、基本の投稿に足す要素。決まりはdocs/appearance.mdの「見本の選び方」にある。
public enum AppearanceSampleElement: String, CaseIterable, Hashable, Sendable {
    case boost
    case reply
    case spoiler
    case longBody
    case media
    case linkCard
    case poll
    case quote
    case reactions
    /// お気に入りとブーストをした状態にして、光を出す。
    case reactionGlow
    case visibility
    case edited
    /// 本文と引用元の本文を訳文で描き、翻訳のアイコンを出す。
    case translation
    case filterWarning
    case filterNote
    case actionBar
    /// 基本の投稿の下に、返信でつながった2件を並べる。
    case nextPosts
    /// 引用元に注意書きを付ける。「外観」の「引用」にある注意書き部品の画面で使い、「見本」のメニューには並べない。
    case quoteSpoiler
    /// 引用元をほかの人の投稿にし、フィルターに一致させる。「外観」の「引用」にあるフィルター警告部品の画面で使う。
    case quoteFilterWarning
    /// 引用元に投票を付け、補足の1行を出す。「外観」の「引用」にある補足の1行部品の画面で使う。
    case quoteNote
    /// 投稿の下に、フォロー一覧などのユーザー行を並べる。「全体」画面の「ユーザーの一覧」行に使い、「見本」のメニューには並べない。
    case accountRow

    public var title: String { PostLayoutEditorTexts.title(of: self) }

    /// 何も選び直していないときの要素。標準のレイアウトの最初の部品である投稿のコンテキストは、ブーストでない投稿には出ないため。
    public static let defaultSelection: Set<Self> = [.boost]

    /// 「見本」のメニューのセクション。
    public static let sections: [[Self]] = [
        [.boost, .reply],
        [.spoiler, .longBody, .media, .linkCard, .poll, .quote, .reactions],
        [.visibility, .edited, .translation, .filterWarning, .filterNote, .reactionGlow, .actionBar],
        [.nextPosts],
    ]
}

/// 「全体」の画面のプレビューに並べる行。「全体」の項目はアプリ全体に効き、1つのプレビューには出せないので、プレビューの上のセグメンテッドコントロールで選ぶ（docs/appearance.mdの「「全体」の画面のプレビュー」）。
public enum GlobalAppearancePreviewRows: CaseIterable, Hashable, Sendable {
    /// 「見本」のボタンで選んだ要素の投稿。
    case posts
    /// 「外観」の「通知」のトップの画面と同じ見本の通知。
    case notifications
    /// ユーザーの一覧の行。
    case accounts

    /// 開いたときに選ぶ行。
    public static let initial = Self.accounts

    public var title: String {
        switch self {
        case .posts: String(localized: "投稿", bundle: .module)
        case .notifications: String(localized: "通知", bundle: .module)
        case .accounts: PostLayoutEditorTexts.title(of: AppearanceSampleElement.accountRow)
        }
    }
}

/// 「外観」の「投稿」のプレビューに並べる見本の投稿。選んだ要素を1件の基本の投稿に足して組む。決まりはdocs/appearance.mdの「プレビュー」と「見本の選び方」にある。
/// 注意書きのある見本（`spoilerStatuses`）は、注意書きの開閉と本文のあいだを見せるため、UIが開いておく。
public struct AppearancePreviewSamples: Sendable {
    /// 見本の投稿を書いた、自分のアカウントのID。見本を並べる一覧に、自分のアカウントとして渡す。
    public static let myAccountID = "preview-scia"

    private let dark: Kit
    private let light: Kit

    public init(now: Date, sources: PreviewSampleSources) {
        dark = Kit(now: now, sources: sources, cardImage: sources.darkCard)
        light = Kit(now: now, sources: sources, cardImage: sources.lightCard)
    }

    /// 注意書きのある見本。開いた状態は表示する投稿のIDで持つので、ライトモードとダークモードの見本で同じIDを1回だけ開く。
    /// 基本の投稿は、要素を選び直しても表示する投稿のIDを変えないので、注意書きを足した形で1回だけ開いておく。
    public var spoilerStatuses: [Status] {
        (dark.compose([.spoiler], id: Kit.mainID) + dark.all).filter { !$0.displayed.spoilerText.isEmpty }
    }

    /// プレビューに並べる見本。
    /// - Parameters:
    ///   - isDark: ダークモードで描く。リンクカードの画像をモードに合わせる。
    ///   - elements: 基本の投稿に足す要素。nilなら、要素を1つずつ足した見本をすべて返す（プリセットの比較などで、どの部品も見られるように）。
    ///   - focus: 触っている項目。`elements`を渡したとき、その項目にしか要らない見本を下に足す。
    public func statuses(isDark: Bool, elements: Set<AppearanceSampleElement>? = nil, focus: AppearanceFocus? = nil, appearance: AppearanceChoices) -> [Status] {
        let kit = isDark ? dark : light
        guard let elements else { return kit.all }
        let composed = kit.compose(elements, id: Kit.mainID)
        let shown = Set(composed.map(\.id))
        return composed + kit.focusSamples(focus, elements: elements, appearance: appearance).filter { !shown.contains($0.id) }
    }

    /// 見本の人の行（`AppearanceSampleElement.accountRow`）に出すアカウント。名前にカスタム絵文字を付けた、ほかの人。
    public func accounts(isDark: Bool, elements: Set<AppearanceSampleElement>?) -> [Account] {
        guard elements?.contains(.accountRow) == true else { return [] }
        return [(isDark ? dark : light).friend]
    }

    /// 訳文で描く見本の投稿と引用元のID（`AppearanceSampleElement.translation`）。引数は`statuses(isDark:elements:focus:appearance:)`と同じ。
    public func translatedStatusIDs(isDark: Bool, elements: Set<AppearanceSampleElement>?) -> Set<Status.ID> {
        let kit = isDark ? dark : light
        let statuses: [Status]
        if let elements {
            guard elements.contains(.translation) else { return [] }
            statuses = kit.compose(elements, id: Kit.mainID)
        } else {
            statuses = kit.compose(Kit.elementsShowing(.translation), id: "preview-only-\(AppearanceSampleElement.translation.rawValue)")
        }
        return Set(statuses.flatMap { [$0.displayed.id, $0.displayed.quote?.quotedStatus?.id].compactMap(\.self) })
    }

    /// 見本にアクションバーを足すと、いつも出す設定でなくても、見本にアクションバーを出す。
    public static func showsActionBar(with elements: Set<AppearanceSampleElement>?) -> Bool {
        elements?.contains(.actionBar) == true
    }

    /// 見本の投稿の材料と、組み方。
    private struct Kit: Sendable {
        static let mainID = "preview-main"

        let now: Date
        let scia: Account
        let friend: Account
        let booster: Account
        let emojis: [CustomEmoji]
        let squareImages: [MediaAttachment]
        let tallImage: MediaAttachment
        let wideImage: MediaAttachment
        let card: PreviewCard?
        let poll: Poll
        let reactions: [EmojiReaction]
        let ownFilter: FilterResult
        let quoted: Status

        init(now: Date, sources: PreviewSampleSources, cardImage: URL?) {
            self.now = now
            let avatar = sources.avatar
            // アニメーションを再生する設定の違いを見せるため、アバターと絵文字には色相の回るアニメーション版を付ける。
            let animated = sources.animatedAvatar ?? avatar
            // カスタム絵文字の大きさを見せるため、アプリのアイコンを絵文字にする。
            let emojis = avatar.map { [CustomEmoji(shortcode: "scia", url: animated ?? $0, staticUrl: $0)] } ?? []
            self.emojis = emojis
            // 名前の絵文字とカスタム絵文字の大きさを見せるため、名前にも絵文字と本文と同じカスタム絵文字を付ける。
            scia = Account(id: AppearancePreviewSamples.myAccountID, username: "scia", acct: "scia", displayName: String(localized: "自分🌱:scia:", bundle: .module), avatar: animated, avatarStatic: avatar, emojis: emojis)
            friend = Account(id: "preview-friend", username: "friend", acct: "friend@example.com", displayName: String(localized: "他ユーザー🌱:scia:", bundle: .module), avatar: animated, avatarStatic: avatar, emojis: emojis)
            // 投稿のコンテキストの文字の絵文字を見せるため、ブーストした人の名前にカスタム絵文字を付ける。
            booster = Account(id: "preview-booster", username: "booster", acct: "booster@example.com", displayName: String(localized: "ブーストした人🌙:scia:", bundle: .module), avatar: animated, avatarStatic: avatar, emojis: emojis)
            func photo(_ photo: PreviewPhoto, width: Int, height: Int, description: String? = nil) -> MediaAttachment {
                let url = sources.photos[photo]
                return MediaAttachment(
                    id: photo.rawValue,
                    type: .image,
                    url: url,
                    previewUrl: url,
                    description: description,
                    meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: width, height: height))
                )
            }
            // 代替テキストのバッジを見せるため、1枚には代替テキストを付ける。
            squareImages = [photo(.gridFirst, width: 800, height: 800, description: String(localized: "窓辺の猫", bundle: .module)), photo(.gridSecond, width: 800, height: 800)]
            // 縦長と横長の比率の上限を見せる写真。
            tallImage = photo(.tall, width: 1_200, height: 1_800)
            wideImage = photo(.wide, width: 1_600, height: 400)
            card = sources.linkCardURL.map {
                PreviewCard(
                    url: $0,
                    // 行数を増やしたときの折り返しを見せるため、タイトルも説明も1行に入りきらない長さにする。
                    title: String(localized: "eai04191/scia: ストリーミングAPIに対応した、手触りの良いiOS向けMastodonクライアント", bundle: .module),
                    description: String(localized: "ストリーミングAPIで新着が流れてくる、手触りの良いiOS向けMastodonクライアントです。読んでいる最中に新着が来ても視点が動きません。", bundle: .module),
                    type: .link,
                    providerName: "GitHub",
                    image: cardImage
                )
            }
            poll = Poll(
                id: "preview-poll",
                expiresAt: now.addingTimeInterval(86_400),
                expired: false,
                multiple: false,
                votesCount: 12,
                options: [Poll.Option(title: String(localized: "円:scia:", bundle: .module), votesCount: nil), Poll.Option(title: String(localized: "四角🟦", bundle: .module), votesCount: nil)],
                // 投票の絵文字の倍率と表示を見せるため、選択肢にカスタム絵文字を付ける。
                emojis: emojis
            )
            // 絵文字リアクションボタンの間隔と折り返しを見せるため、Unicode絵文字とカスタム絵文字のリアクションを、見本の枠で2行に折り返す数だけ付ける。
            reactions = [("👍", 12, true), ("🎉", 5, false)].map { EmojiReaction(emoji: ReactionEmoji(name: $0.0), count: $0.1, me: $0.2) }
                + emojis.map { EmojiReaction(emoji: ReactionEmoji(customEmoji: $0), count: 3, me: false) }
                + [("😂", 2), ("🙏", 1), ("❤️", 128), ("👀", 1)].map { EmojiReaction(emoji: ReactionEmoji(name: $0.0), count: $0.1, me: false) }
            ownFilter = FilterResult(
                filter: FilterResult.Filter(id: "preview-filter", title: String(localized: "見本🔖", bundle: .module), context: [.home], filterAction: .warn),
                keywordMatches: [String(localized: "見本", bundle: .module)]
            )
            // 引用元には、カードの中の部品が出るよう、本文と画像を付ける。引用の絵文字の倍率と表示を見せるため、カードの作者の名前と本文にカスタム絵文字を付ける。
            let quotedAuthor = Account(id: AppearancePreviewSamples.myAccountID, username: "scia", acct: "scia", displayName: String(localized: "自分:scia:", bundle: .module), avatar: avatar, emojis: emojis)
            quoted = Status(
                id: "preview-quoted",
                createdAt: now.addingTimeInterval(-3_600),
                account: quotedAuthor,
                content: String(localized: "<p>引用された投稿です💬:scia:</p>", bundle: .module) + PreviewPhoto.credit([.wide]),
                spoilerText: "",
                url: nil,
                emojis: emojis,
                mediaAttachments: [wideImage]
            )
        }

        /// 要素を1つずつ足した見本と、項目を触っている間だけ足す見本のすべて。
        /// 要素を1つずつ足した見本で、`element`を見せるために足す要素。自動翻訳は、引用元の本文の翻訳のアイコンも見せるため、引用も足す。
        static func elementsShowing(_ element: AppearanceSampleElement) -> Set<AppearanceSampleElement> {
            element == .translation ? [.translation, .quote] : [element]
        }

        var all: [Status] {
            var result = compose([], id: Self.mainID)
            for element in AppearanceSampleElement.allCases {
                result += compose(Self.elementsShowing(element), id: "preview-only-\(element.rawValue)")
            }
            result += [long, emojiOnly, tall, wide, quote(id: "preview-quote")]
            var seen: Set<Status.ID> = []
            return result.filter { seen.insert($0.id).inserted }
        }

        /// 基本の投稿に`elements`を足した見本。要素は、その要素を見るのに要るものだけを足す。
        /// 1件に同時に出ない要素（投稿のコンテキストのブーストと返信、リンクカードと引用）は、あとの要素をもう1件に分けて並べる。リンクカードと引用は、引用のカードのある投稿にはリンクカードを出さないため。
        /// 基本の投稿は自分の投稿にする。フィルターの警告は自分の投稿には出ないので、他ユーザーの投稿を1件足す。
        func compose(_ elements: Set<AppearanceSampleElement>, id: Status.ID) -> [Status] {
            let repliesSeparately = elements.contains(.boost) && elements.contains(.reply)
            let quotesSeparately = elements.contains(.linkCard) && elements.contains(.quote)
            // 本文にリンクを入れない。リンクカードを選んでいなくても、本文のリンクからカードを作るため。
            var content = elements.contains(.longBody)
                ? String(localized: "<p>段落の1つ目です。設定を変えるとタイムラインの投稿がこのように表示されます🎉:scia:</p><blockquote><p>引用した文です。</p></blockquote><p>段落の2つ目です。</p>", bundle: .module)
                : String(localized: "<p>設定を変えるとタイムラインの投稿がこのように表示されます🎉:scia:</p>", bundle: .module)
            if elements.contains(.media) {
                content += PreviewPhoto.credit([.gridFirst, .gridSecond])
            }
            let replies = elements.contains(.reply) && !repliesSeparately
            let boosts = elements.contains(.boost)
            let main = status(
                id,
                minutes: 30,
                account: scia,
                content: content,
                spoiler: elements.contains(.spoiler) ? String(localized: "注意書き⚠️:scia:", bundle: .module) : "",
                media: elements.contains(.media) ? squareImages : [],
                poll: elements.contains(.poll) ? poll : nil,
                card: elements.contains(.linkCard) ? card : nil,
                quote: elements.contains(.quote) && !quotesSeparately ? Quote(state: "accepted", quotedStatus: quoted(elements)) : nil,
                replyingTo: replies ? friend : nil,
                visibility: elements.contains(.visibility) ? .private : .public,
                edited: elements.contains(.edited),
                filtered: elements.contains(.filterNote) ? [ownFilter] : [],
                favourited: elements.contains(.reactionGlow),
                reblogged: elements.contains(.reactionGlow),
                emojiReactions: elements.contains(.reactions) ? reactions : [],
                counts: (2, 12, 34)
            )
            var result = [boosts ? Status(id: "\(id)-boost", createdAt: now.addingTimeInterval(-60), account: booster, content: "", spoilerText: "", url: nil, reblog: main) : main]
            if repliesSeparately {
                result.append(status("\(id)-reply", minutes: 20, account: scia, content: String(localized: "<p>返信です。</p>", bundle: .module), replyingTo: friend))
            }
            if quotesSeparately {
                result.append(quote(id: "\(id)-quote"))
            }
            if elements.contains(.filterWarning) {
                result.append(status("\(id)-filtered", minutes: 15, account: friend, content: String(localized: "<p>フィルターに一致した投稿です。</p>", bundle: .module), filtered: [ownFilter]))
            }
            if elements.contains(.nextPosts) {
                // 基本の投稿とのあいだに区切り線と行の余白を、2件のあいだに返信の線を出す。ブーストの行は返信の線でつながないので、2件を足す。
                result.append(status("parent", minutes: 1.1, account: scia, content: String(localized: "<p>次の投稿です。</p>", bundle: .module)))
                result.append(status("child", minutes: 1, account: friend, content: String(localized: "<p>返信です。</p>", bundle: .module), replyingTo: scia, inReplyTo: "preview-parent"))
            }
            return result
        }

        /// 項目を触っている間だけ足す見本。上限を見せる大きい見本などは、ふだん出すと見本の枠からはみ出すので、その項目を触っている間だけ出す。
        /// 右に並べる写真にだけ効く項目は、投稿の添付ファイルを本文の下に並べ、カードの添付ファイルだけを右に並べるときは、引用の見本で見せる。
        func focusSamples(_ focus: AppearanceFocus?, elements: Set<AppearanceSampleElement>, appearance: AppearanceChoices) -> [Status] {
            let onlyEmbedIsBeside = appearance.mediaArrangement == .belowBody && appearance.resolvedEmbedMediaArrangement == .besideBody
            let quoteSample = elements.contains(.quote) ? [] : [quote(id: "preview-quote")]
            return switch focus {
            case .value(AppearanceCatalog.emojiOnlyScale), .value(AppearanceCatalog.emojiOnlyLimit): [emojiOnly]
            case .value(AppearanceCatalog.mediaTallestAspectRatio): [tall]
            case .value(AppearanceCatalog.mediaWidestAspectRatio): [wide]
            case .choice(.embedMediaArrangement): quoteSample
            // 基本の投稿はお気に入りとブーストの両方をしているので、片方だけのときの光は、お気に入りだけをした投稿で見せる。
            case .choice(.reactionGlowFillsWidthWhenAlone): [wide]
            case .value(AppearanceCatalog.mediaBesideSide), .choice(.tiltsStackedPhotos): onlyEmbedIsBeside ? quoteSample : []
            // 公開範囲のアイコンの要素は、フォロワーのみの投稿で見せる。ほかの公開範囲のスイッチは、その公開範囲の投稿で見せる。
            case .choice(.showsVisibilitySymbol(let visibility)) where visibility != .private:
                [status("visibility", minutes: 6, account: scia, content: String(localized: "<p>\(VisibilityOption(visibility.visibility).title)の投稿です。</p>", bundle: .module), visibility: visibility.visibility)]
            default: []
            }
        }

        /// 長い本文を切って「続きを読む」を出すところを見せるため、1行ずつの段落を、既定の切り始める行数より1行だけ多く並べる。切り始める行数を少し増やすと切らなくなり、値の違いが見本に出る。
        private var long: Status {
            status("long", minutes: 7.2, account: scia, content: (1...33).map { String(localized: "<p>長い本文の\($0)行目です。</p>", bundle: .module) }.joined())
        }

        /// 絵文字だけの本文を見せるため、先頭にメンションの付いた、絵文字だけの返信。メンションは大きくしない。
        private var emojiOnly: Status {
            status("emoji-only", minutes: 7.5, account: friend, content: #"<p><span class="h-card"><a href="https://example.com/@scia" class="u-url mention">@<span>scia</span></a></span> 👍:scia:🎉</p>"#, replyingTo: scia)
        }

        private var tall: Status {
            status("media", minutes: 8, account: scia, content: PreviewPhoto.credit([.tall]), media: [tallImage])
        }

        /// 片方だけのときの光の幅も見せるため、お気に入りだけをした投稿にする。
        private var wide: Status {
            status("wide", minutes: 7, account: friend, content: PreviewPhoto.credit([.wide]), media: [wideImage], favourited: true)
        }

        /// 引用元。「外観」の「引用」の部品の画面では、その部品が出るよう、注意書き、フィルターの警告、投票を付ける。
        private func quoted(_ elements: Set<AppearanceSampleElement>) -> Status {
            // 訳文で描く引用元は、ほかの見本の引用元まで訳文にしないよう、別のIDにする。
            guard !elements.isDisjoint(with: [.quoteSpoiler, .quoteFilterWarning, .quoteNote, .translation]) else { return quoted }
            // フィルターは自分の投稿に警告を出さないので、警告を見せるときはほかの人の投稿にする。
            let filters = elements.contains(.quoteFilterWarning)
            return Status(
                id: "preview-quoted-\(elements.map(\.rawValue).sorted().joined(separator: "-"))",
                createdAt: quoted.createdAt,
                account: filters ? friend : quoted.account,
                content: quoted.content,
                spoilerText: elements.contains(.quoteSpoiler) ? String(localized: "注意書き⚠️:scia:", bundle: .module) : "",
                url: nil,
                emojis: quoted.emojis,
                mediaAttachments: quoted.mediaAttachments,
                poll: elements.contains(.quoteNote) ? poll : nil,
                filtered: filters ? [ownFilter] : []
            )
        }

        private func quote(id: Status.ID) -> Status {
            Status(
                id: id,
                createdAt: now.addingTimeInterval(-60),
                account: friend,
                content: String(localized: "<p>投稿を引用した投稿です。</p>", bundle: .module),
                spoilerText: "",
                url: nil,
                quote: Quote(state: "accepted", quotedStatus: quoted)
            )
        }

        private func status(_ id: String, minutes: Double, account: Account, content: String, spoiler: String = "", media: [MediaAttachment] = [], poll: Poll? = nil, card: PreviewCard? = nil, quote: Quote? = nil, replyingTo: Account? = nil, inReplyTo: Status.ID = "preview-thread", visibility: Status.Visibility = .public, edited: Bool = false, filtered: [FilterResult] = [], favourited: Bool = false, reblogged: Bool = false, emojiReactions: [EmojiReaction] = [], counts: (replies: Int, reblogs: Int, favourites: Int) = (0, 0, 0)) -> Status {
            Status(
                id: id.hasPrefix("preview-") ? id : "preview-\(id)",
                createdAt: now.addingTimeInterval(-minutes * 60),
                account: account,
                content: content,
                spoilerText: spoiler,
                url: nil,
                mentions: replyingTo.map { [Mention(id: $0.id, username: $0.username, url: nil, acct: $0.acct)] } ?? [],
                emojis: emojis,
                mediaAttachments: media,
                visibility: visibility,
                inReplyToId: replyingTo.map { _ in inReplyTo },
                inReplyToAccountId: replyingTo?.id,
                poll: poll,
                card: card,
                quote: quote,
                filtered: filtered,
                editedAt: edited ? now : nil,
                favourited: favourited,
                reblogged: reblogged,
                favouritesCount: counts.favourites,
                reblogsCount: counts.reblogs,
                emojiReactions: emojiReactions,
                repliesCount: counts.replies
            )
        }
    }
}

/// 「外観」の「通知」のプレビューに並べる見本の通知。調整できる部品がどれかの行に出るように組む。決まりはdocs/appearance.mdの「プレビュー」にある。
public struct NotificationAppearancePreviewSamples: Sendable {
    public static let myAccountID = AppearancePreviewSamples.myAccountID

    /// 見本の通知が使う写真。UIは、この写真とアバター（`PreviewSampleSources.avatar`）だけを用意すればよい。
    /// サムネイル同士のgapが見えるよう、違う写真を2枚付ける。同じ人の写真にし、クレジットを1行に収める。
    public static let photos: [PreviewPhoto] = [.gridFirst, .gridSecond]

    private let notifications: [MastodonNotification]

    public init(now: Date, sources: PreviewSampleSources) {
        notifications = Self.notifications(date: now.addingTimeInterval(-600), sources: sources)
    }

    /// プレビューに並べる見本。
    /// - Parameters:
    /// - Parameter groups: 見本を出す分類。渡すと、その分類の見本（`sampleIDs(for:)`）だけを返す。nilならすべての見本を返す。
    public func notifications(groups: Set<AppearanceGroup.ID>? = nil) -> [MastodonNotification] {
        let shown = groups.map { Self.sampleIDs(for: $0) }
        return notifications.filter { shown?.contains($0.id) ?? true }
    }

    /// 分類の見本の通知のID。分類が空なら、分類を並べた画面に出す部品の少ない通知を1件だけにする。
    public static func sampleIDs(for groups: Set<AppearanceGroup.ID>) -> Set<String> {
        let names = groups.isEmpty ? ["follow"] : groups.flatMap { groupSamples[$0] ?? [] }
        return Set(names.map { "preview-\($0)" })
    }

    /// 分類ごとに出す見本。その分類の項目が効く部品の出る、なるべく小さい通知を選び、既定の設定では見本の枠に収まるようにする。
    /// 種類のアイコンとテキスト列との間隔は、メンションなどの通知コンテキストのアイコンにも効くので、メンションも出す。
    private static let groupSamples: [AppearanceGroup.ID: [String]] = [
        "group": ["group"],
        "header": ["follow"],
        "symbol": ["follow", "mention"],
        "account": ["follow"],
        "quoted": ["reblog"],
        "context": ["mention"],
        // 通知に出る投稿は投稿の行の余白を使うので、メンションは出さない。
        "row": ["follow", "group"],
        // 通知レイアウト部品の画面（`NotificationAppearancePage.sampleGroups`）で、その部品が出る通知。
        "spoiler": ["reblog-spoiler"],
    ]

    private static func notifications(date: Date, sources: PreviewSampleSources) -> [MastodonNotification] {
        let avatar = sources.avatar
        let scia = Account(id: myAccountID, username: "scia", acct: "scia", displayName: String(localized: "自分", bundle: .module), avatar: avatar)
        let friend = Account(id: "preview-friend", username: "friend", acct: "friend@example.com", displayName: String(localized: "他ユーザー", bundle: .module), avatar: avatar)
        let others = [String(localized: "さくら", bundle: .module), String(localized: "もみじ", bundle: .module), String(localized: "つばき", bundle: .module)].enumerated().map { index, name in
            Account(id: "preview-other-\(index)", username: "other\(index)", acct: "other\(index)@example.com", displayName: name, avatar: avatar)
        }
        func photo(_ photo: PreviewPhoto) -> MediaAttachment {
            let url = sources.photos[photo]
            return MediaAttachment(id: photo.rawValue, type: .image, url: url, previewUrl: url, meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 800, height: 800)))
        }
        let photos = Self.photos
        let quoted = Status(id: "preview-quoted", createdAt: date, account: friend, content: String(localized: "<p>引用した投稿です。</p>", bundle: .module), spoilerText: "", url: nil)
        // 本文の行数とサムネイルと引用を示す行を見せるため、長い本文に画像を並べ、投稿を引用した自分の投稿にする。
        // 写真のクレジットは、本文を設定した行数で切っても見えるよう、本文の先頭に書く。
        let reshown = Status(
            id: "preview-reshown",
            createdAt: date,
            account: scia,
            content: PreviewPhoto.credit(photos) + String(localized: "<p>ブーストされた自分の投稿です。本文が長いときは設定した行数で切ります。誰が何をしたかの行を主役にするため、本文は控えめな色で短く出します。添付ファイルは小さなサムネイルを1列に並べます。</p>", bundle: .module),
            spoilerText: "",
            url: nil,
            mediaAttachments: photos.map(photo),
            quote: Quote(state: "accepted", quotedStatus: quoted)
        )
        let mention = Status(
            id: "preview-mentioning",
            createdAt: date,
            account: friend,
            content: String(localized: #"<p><span class="h-card"><a href="https://example.com/@scia" class="u-url mention">@<span>scia</span></a></span> メンションです。</p>"#, bundle: .module),
            spoilerText: "",
            url: nil,
            mentions: [Mention(id: scia.id, username: scia.username, url: nil, acct: scia.acct)]
        )
        return [
            // 分類を並べた画面に出す、部品の少ない通知。誰が何をしたかの行と、種類のアイコンと、ハンドルを見せる。
            MastodonNotification(id: "preview-follow", type: .follow, createdAt: date, account: friend),
            // まとめた通知のアバターを見せる、誰が何をしたかの行だけのまとめた通知。
            MastodonNotification(
                id: "preview-group", type: .follow, createdAt: date, account: others[0],
                groupKey: "follow-preview", notificationsCount: 5, sampleAccounts: others + [friend]
            ),
            MastodonNotification(id: "preview-reblog", type: .reblog, createdAt: date, account: friend, status: reshown),
            MastodonNotification(id: "preview-mention", type: .mention, createdAt: date, account: friend, status: mention),
            // 注意書きの部品を見せる、注意書きのある自分の投稿の再掲。
            MastodonNotification(id: "preview-reblog-spoiler", type: .reblog, createdAt: date, account: friend, status: Status(
                id: "preview-reshown-spoiler", createdAt: date, account: scia, content: String(localized: "<p>注意書きを開くと出る本文です。</p>", bundle: .module), spoilerText: String(localized: "注意書き", bundle: .module), url: nil
            )),
        ]
    }
}
