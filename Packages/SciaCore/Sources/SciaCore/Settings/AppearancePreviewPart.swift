public import CoreGraphics

/// 「外観」の「投稿」および「通知」プレビューで、調整中項目の反映箇所を示すための投稿・通知行のパーツ。
public enum AppearancePreviewPart: Hashable, CaseIterable, Sendable {
    case rowPaddingTop
    case rowPaddingBottom
    case rowPaddingLeading
    case rowPaddingTrailing
    /// 通知行の余白。通知内に表示される投稿行は、投稿行の余白（`rowPaddingTop`など）で示す。
    case notificationRowPaddingTop
    case notificationRowPaddingBottom
    case notificationRowPaddingLeading
    case notificationRowPaddingTrailing
    case contextSymbol
    case contextAvatar
    /// フォロー一覧などのユーザー行のアバター。
    case accountRowAvatar
    /// フォロー一覧などのユーザー行の名前。
    case accountRowName
    /// 投稿コンテキストのテキスト全体。
    case contextLine
    /// 投稿コンテキストのテキストのうち名前部分。補足部分がなければ全体。
    case contextText
    /// 投稿コンテキストのテキストのうち、名前の後ろに添える補足部分。
    case contextSecondary
    case avatar
    /// アバターの四隅。
    case avatarCorners
    /// アバターから下の行へ伸ばす、返信をつなぐ線。
    case replyLineBelow
    case nameRow
    /// 名前の字面。ベースラインからem枠で測った上端と下端。拡大した絵文字が上下に伸びていればその端、2段に分かれていれば1段目の上端から2段目の下端まで。
    case nameGlyphs
    /// 2段に分けた名前の、1段目の字面。
    case nameFirstLineGlyphs
    /// 2段に分けた名前の、2段目の字面。
    case nameSecondLineGlyphs
    /// アバターの下を空けない場合の、アバターと名前行を合わせたヘッダー領域。下端はアバターと名前の字面のうち下にある方。
    case postHeader
    case namePrimary
    case nameSecondary
    case time
    /// 公開範囲アイコン。非表示時はアイコンが配置される位置。
    case visibilitySymbol
    case visibilitySymbolGap
    /// 編集済みマークの「*」。非表示時は「*」が配置される位置。
    case editedMark
    case editedMarkGap
    /// 名前行と投稿コンテキストのカスタム絵文字。
    case nameCustomEmojis
    /// 名前行と投稿コンテキストでサイズを変更した絵文字。等倍時は示さない。
    case nameUnicodeEmojis
    /// 名前が収まらず時刻に接した投稿における、名前と時刻のgap。最小gapがそのまま確保される。
    case nameTimeMinGap
    /// 非表示にできるパーツのスロット。表示時はそのパーツを、非表示時はパーツが配置される位置を示す。
    case replyLabelSlot
    case timeSlot
    case replyLineSlot
    case cardSlot
    case nameRowSlot
    case bodySlot
    case spoilerSlot
    case mediaSlot
    case pollSlot
    case quoteSlot
    case reactionsSlot
    case filterNoteSlot
    case cardImageSlot
    case cardSiteSlot
    /// サムネイルのALTやGIFのバッジ。
    case mediaBadgeSlot
    /// 投稿の下の区切り線の位置。
    case separatorLine
    /// 公開範囲アイコンが付いた投稿の時刻。
    case visibilityTime
    /// 編集済みマーク「*」が付いた投稿の時刻。
    case editedTime
    /// ブーストした人を示す行のテキスト。
    case boostLine
    /// 返信ラベル。ラベル非表示設定時は、ラベルが入る名前の行。
    case replyLabel
    /// 下の行と返信線でつながっている投稿のアバター。
    case connectedAvatar
    /// リンクカードの画像。
    case cardImage
    case spoiler
    /// 注意書きボックス内のテキスト。
    case spoilerText
    /// パーツ「注意書きの文字」として配置した注意書き。
    case placedSpoilerText
    /// 注意書きボックスの内側余白。
    case spoilerPaddingBands
    /// 注意書きボックスの四隅。
    case spoilerCorners
    case spoilerButton
    /// フィルター警告のボックス。
    case filterWarning
    case filterWarningButton
    case bodyText
    /// 本文の字面。最初と最後のベースラインからem枠で測った上端と下端。
    case bodyGlyphs
    /// 本文の段落内における行間。
    case bodyLineGaps
    /// 本文の段落間の余白。
    case bodyParagraphGaps
    /// 本文の引用やリストにおけるインデント領域。
    case quoteIndent
    /// 本文の引用段落の先頭に引く縦線。
    case quoteBars
    /// 本文のカスタム絵文字。
    case customEmojis
    /// 本文でサイズを変更した絵文字。等倍時は示さない。
    case unicodeEmojis
    /// 絵文字のみの本文における、カスタム絵文字およびサイズ変更された絵文字。
    case emojiOnlyEmojis
    /// 絵文字のみの本文。拡大していないときも示す。
    case emojiOnlyBody
    /// 自動翻訳のアイコン。
    case translationMark
    /// 行数制限で省略された本文。
    case truncatedBody
    /// 省略された本文の「続きを読む」。
    case readMore
    /// リンクカードのサイト名。
    case cardSite
    case media
    /// 本文の右に小さく表示した添付ファイル。本文下に並べた場合の`media`とは対応する項目が異なるため区別する。
    case besideMedia
    /// 添付ファイルが1つのときのサムネイル。
    case singleMedia
    /// 縦長の添付ファイル1つのサムネイル。
    case singleTallMedia
    /// 横長の添付ファイル1つのサムネイル。
    case singleWideMedia
    /// 隣接するサムネイル同士の間隔。
    case mediaTileGaps
    case card
    case cardTitle
    case cardDescription
    /// サイト名・タイトル・説明の各行の間隔。
    case cardLineGaps
    /// リンクカードのテキスト側の内側余白。
    case cardPaddingBands
    /// リンクカードのサイト名と説明。
    case cardDetail
    /// Xの投稿のカード。
    case xPost
    case xPostAvatar
    case xPostName
    case xPostHandle
    /// Xの投稿カードにおける、投稿者のアバターと名前を並べた行。
    case xPostHeader
    case xPostBody
    /// 引用カードの自動翻訳アイコン。
    case xPostTranslationMark
    case xPostMedia
    /// カード本文の右に小さく表示した添付ファイル。本文下に並べた場合の`xPostMedia`とは対応する項目が異なるため区別する。
    case xPostBesideMedia
    /// 引用およびXの投稿カードの内側余白。
    case xPostPaddingTop
    case xPostPaddingBottom
    case xPostPaddingLeading
    case xPostPaddingTrailing
    case poll
    /// 投票の選択肢を並べた領域。
    case pollOptions
    /// 選択肢の枠の四隅。
    case pollOptionCorners
    /// 票数と締め切りのテキスト。
    case pollSummary
    /// 隣接する選択肢同士の間隔。
    case pollOptionGaps
    /// 選択肢の枠の左右内側余白の領域。
    case pollOptionSidePadding
    /// 選択肢の枠とテキストの間の上下余白の領域。
    case pollOptionPadding
    case pollFooter
    /// 自分のフィルターに一致したことを示す注記。
    case filterNote
    /// 絵文字のリアクションの列。
    case reactions
    /// 絵文字リアクションのボタン（「＋」も含む）。
    case reactionChips
    /// 隣接するリアクションボタン同士の間隔。
    case reactionGaps
    /// リアクションボタンにおける文字上下の余白領域。
    case reactionPaddingBands
    /// リアクションボタンにおける文字左右の余白領域。
    case reactionSidePaddingBands
    /// アクションバー。
    case actionBar
    /// アクションバーのボタンのアイコン。
    case actionBarIcons
    /// アクションバーボタンにおけるアイコン上下の余白領域。
    case actionBarPaddingBands
    /// アクションバーボタンに添えた件数。
    case actionBarCounts
    /// お気に入りとブーストの光の全体。
    case reactionGlow
    /// お気に入りとブーストのどちらか一方のみ行った投稿の光。
    case reactionGlowAlone
    /// 光の中央でブーストとお気に入りの2色をグラデーションで混ぜる幅。
    case reactionGlowBlend
    /// 光に添えたアイコン。
    case reactionGlowIcons

    // MARK: 通知の行

    /// 通知の種別を示すアイコン。メンションなど投稿として表示する通知では、投稿コンテキストのアイコン（`contextSymbol`）になる。
    case notificationSymbol
    /// 誰が何をしたかの行。
    case notificationHeader
    /// 「誰が何をしたか」の行の字面。下端は最終行のベースラインからem枠で測る。
    case notificationHeaderGlyphs
    /// 名前の前に挿入したアバター。
    case notificationHeaderAvatar
    /// 名前の前のアバターと名前の間隔。
    case notificationHeaderAvatarGap
    /// まとめた通知で並べたアバター。行幅で省略された分は含めない。
    case groupAvatars
    /// まとめた通知で隣接するアバター同士の間隔。
    case groupAvatarGaps
    /// フォローなどの通知で、「誰が何をしたか」の行の下に添えたハンドル。
    case notificationAccount
    /// 添えたハンドルの字面。
    case notificationAccountGlyphs
    /// 再掲する投稿の注意書きボックス。
    case quotedSpoiler
    /// 再掲する投稿の本文。
    case quotedBodyText
    /// 再掲する投稿の本文の字面。
    case quotedBodyGlyphs
    /// 再掲する投稿のサムネイルを1列に並べた領域。
    case quotedMedia
    /// 1列に並べたサムネイル。行幅で切れた分も含む。
    case quotedThumbnails
    /// 1列に並べたサムネイル同士の間隔。
    case quotedThumbnailGaps
    /// 引用のある投稿であることを示す1行。
    case quotedNote
}

extension AppearancePreviewPart {
    /// パーツ自体ではなく、gapや余白・四隅などの領域か。領域は塗りつぶしで示し、パーツは内部を隠さないよう外側に枠線を引いて示す。
    public var isArea: Bool {
        switch self {
        case .rowPaddingTop, .rowPaddingBottom, .rowPaddingLeading, .rowPaddingTrailing,
             .notificationRowPaddingTop, .notificationRowPaddingBottom, .notificationRowPaddingLeading, .notificationRowPaddingTrailing,
             .xPostPaddingTop, .xPostPaddingBottom, .xPostPaddingLeading, .xPostPaddingTrailing,
             .mediaTileGaps, .pollOptionGaps, .reactionGaps, .reactionPaddingBands, .reactionSidePaddingBands, .pollOptionPadding, .pollOptionSidePadding, .pollOptionCorners,
             .cardLineGaps, .cardPaddingBands, .spoilerPaddingBands, .spoilerCorners,
             .bodyLineGaps, .bodyParagraphGaps, .quoteIndent, .visibilitySymbolGap, .editedMarkGap,
             .nameTimeMinGap, .avatarCorners,
             .notificationHeaderAvatarGap, .groupAvatarGaps, .quotedThumbnailGaps:
            true
        default:
            false
        }
    }
}

/// パーツごとの枠。1つのパーツが離れた複数の矩形を持つことがある（リンクカードのサイト名と説明など）。
public typealias AppearancePreviewFrames = [AppearancePreviewPart: [CGRect]]
