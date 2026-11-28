import SciaCore
import TextKit2Label
import UIKit

/// 投稿のセルの中身。左にアイコン、右に名前の行、本文、添付ファイルのサムネイルを並べる。
/// ブーストや固定された投稿、返信なら、前置きに、そのことを出す。
/// 返信と返信先が隣り合う行では、アイコン同士を縦の線でつなぐ。
///
/// 名前の行の右端に時刻を置くため、`UIListContentConfiguration`の文字の枠を使わずに組む。
struct PostContentConfiguration: UIContentConfiguration {
    /// 前置き。左のアイコンの列の右端に記号を置き、本文の列に、あればアイコンと文字を並べる。
    struct Context {
        let symbolName: String
        /// 通知では種類ごとの色で描く。
        var symbolColor: UIColor = .secondaryLabel
        /// 通知の種類を示す記号の大きさを決める文字。通知の種類を示す記号でなければnil。
        /// 通知の記号は、誰が何をしたかの行を主役にする通知の記号と縦に並ぶため、その行の文字で描き、文字の1行目のベースラインに乗せる。
        /// ブーストや固定の記号は、小さい文字の補足の行に釣り合うよう、文字より一段小さく描く。
        var notificationSymbolFont: UIFont?
        /// ブーストした人のアイコン。
        let avatar: AvatarView.Content?
        let text: NSAttributedString
        /// `text`のうち、名前の後ろに添える部分（ハンドルなど）。「投稿の見た目」のプレビューで、名前の部分と分けて場所を示すのに使う。
        var secondaryRange: NSRange?
        let accessibilityText: String
        /// 選択すると開くプロフィールの人の名前。VoiceOverの、プロフィールを開く操作の名前に使う。人を指さない行ではnil。
        var accountName: String?
        /// 選択すると`onOpenContextAccount`を呼ぶ。返信のラベルは選択できる見た目にせず、選択を行に渡してスレッドを開かせるため、受けない。
        var opensAccount = true
    }

    var context: Context?
    /// 隣の行とアイコン同士を線でつなぐか。
    var replyConnection = ReplyConnection()
    /// 返信をつなぐ線を描く。描かなくても、つながりは区切り線の有無などに使う。
    var showsReplyLines = true
    /// 名前の行の右端に時刻を出す。出さなくても、読み上げでは読む。公開範囲の記号と編集済みの「*」は、時刻を出さなくても出す。
    var showsTime = true
    /// 名前の行を出す。出さなくても、読み上げでは名前と時刻を読む。
    var showsNameRow = true
    /// 出さない設定で出していない部品の場所。「投稿の見た目」のプレビューで、部品があった位置を示すのに使う。
    var hiddenSlots: [AppearancePreviewPart] = []
    /// 名前の行に2つ並べるとき、2つ目を2段目に置く。時刻は1段目の右端に残す。
    var stacksNameParts = false
    /// アイコンと名前の段を見出しにし、その下から本文やメディアを行の幅いっぱいに置く。決まりはdocs/post-header-layout.mdにある。
    var wrapsBelowAvatar = false
    /// ブーストされた投稿。「投稿の見た目」のプレビューで、ブーストした人の行を探すのに使う。
    var isBoost = false
    /// 返信。返信のラベルを出さない設定でも立てる。「投稿の見た目」のプレビューで、ラベルの場所を探すのに使う。
    var isReply = false
    /// リンクカードを出さない設定で、出すはずだったリンクカードを出していない。「投稿の見た目」のプレビューで、カードの場所を示すのに使う。
    var hasHiddenLinkCard = false
    /// アイコンを出さなければnil。大きさと文字の列とのあいだは、`metrics`で0にする。
    var avatar: AvatarView.Content?
    /// 名前とハンドルの部品。名前は目立たせ、ハンドルは控えめに描く。レイアウトに置いていなければnil。
    var name: NSAttributedString?
    var handle: NSAttributedString?
    /// 出している名前とハンドル。名前、ハンドルの順。
    var nameParts: [NSAttributedString] {
        [name, handle].compactMap(\.self)
    }
    /// 部品の並べ方。プリセットのレイアウトを、段の長さで長さにしたもの（docs/post-layout.md）。
    var layoutNode: StackLayoutNode<PostLayoutPart> = PostLayout.standard.stackNode { CGFloat($0.value()) }
    /// 投稿した人の名前。名前の行の書き方によらず、VoiceOverの、プロフィールを開く操作の名前に使う。
    var authorName: String
    var createdAt: Date
    /// 投稿が編集されていれば、時刻の前にアイコンを付ける。時刻は編集した時刻ではなく、投稿した時刻のまま。
    var isEdited = false
    /// 本文を自動翻訳の訳文で出している。見出しの時刻の後ろにアイコンを出す。
    var isTranslated = false
    /// 本文の訳文を待っている。
    var isTranslating = false
    /// 同じ投稿で原文と訳文が替わるときに、文字をクロスフェードする時間。
    var translationFadeDuration: TimeInterval = 0
    /// 自動翻訳で、本文の文字を先頭から置き換える時間。
    var translationWipeDuration: TimeInterval = 0
    /// 自動翻訳で、語ごとに文字を入れ替える時間。
    var translationWordDuration: TimeInterval = 0
    /// 自動翻訳で、不透明度を変える幅の、1行に対する割合。
    var translationFadeWidth: Double = 0
    /// 公開以外なら、時刻と編集済みのアイコンの前に、投稿欄で選ぶときと同じ記号を付ける。
    var visibility: Status.Visibility = .public
    /// 公開範囲の記号と、編集済みの「*」を出すか。出さなくても、読み上げでは読む。
    var showsVisibilitySymbol = true
    var showsEditedMark = true
    var timeStyle: StatusTimeStyle
    var body: NSAttributedString
    /// `body`を先に並べた結果。先に並べていなければnil。
    var preparedBodyLayout: PreparedTextLayout?
    /// 長い本文を切って「続きを読む」を出す行数。nilなら切らない。
    var bodyTruncation: BodyTruncation?
    /// 切った本文の末尾に「続きを読む」を出す。
    var showsReadMore = true
    /// フィルターの警告。警告のフィルターに一致しなければnil。
    var filterWarning: PostBodyContent.Spoiler?
    /// 注意書きがなければnil。
    var spoiler: PostBodyContent.Spoiler?
    /// 本文を、折り返さず1行で描く。
    var bodyIsSingleLine = false
    /// 閉じた注意書きで、本文から下を部品の種類で隠す。行の状態を当てたレイアウトで組むタイムラインの投稿では、レイアウトの「表示」で隠すのでfalseにする。
    var spoilerHidesContent = true
    /// 部品「注意書きの文字」。置いていないか、注意書きがなければnil。
    var spoilerText: NSAttributedString?
    /// 注意書きの文字を、折り返さず1行で描く。
    var spoilerTextIsSingleLine = false
    /// 部品「添付の記号」に並べる記号。置いていないか、並べるものがなければ空。
    var attachmentSymbols: [AttachmentSymbol] = []
    var metrics: Metrics
    /// 添付ファイルがなければnil。
    var media: MediaGridView.Content?
    /// 投票がなければnil。
    var poll: PollView.Content?
    /// リンクカードを出さなければnil。
    var card: LinkCardView.Content?
    /// 引用かXの投稿のカード。あれば、リンクカードの代わりに出す。
    var embed: EmbeddedPostView.Content?
    /// 表示している投稿。ブーストなら、ブーストされた投稿。
    var statusID: Status.ID?
    /// 本文のハッシュタグのメニューの「ユーザーの投稿」で開くユーザー。表示している投稿を投稿した人。
    var hashtagAccount: Account?
    /// 自分の投稿が自分のフィルターに一致していることを示す1行。一致していなければnil。
    var filterNote: NSAttributedString?
    /// お気に入りとブーストをしたことを示す、行の下の端の光。
    var reactionGlow: ReactionGlow?
    let mediaImages: MediaImageStore<UIImage>
    let avatarImages: AvatarImageStore<UIImage>
    /// アニメーションするカスタム絵文字を動かすときに、アニメーション版を読み込むストア。nilなら動かさない。
    var emojiImages: EmojiImageStore<UIImage>?
    /// アニメーションするカスタム絵文字を動かす部品（`AppSettings.animatesCustomEmojis(in:)`）。
    var animatedEmojiParts: Set<PostLayoutPart> = []

    /// `part`の部品のラベルに渡すストア。動かさない部品ではnil。
    func emojiImages(for part: PostLayoutPart) -> EmojiImageStore<UIImage>? {
        animatedEmojiParts.contains(part) ? emojiImages : nil
    }
    /// サムネイルがタップされたときに、何番目の添付ファイルかと、並べているビューを渡して呼ぶ。
    var onSelectMedia: ((Int, MediaGridView) -> Void)?
    /// 添付ファイルか、リンクカードの画像の、閲覧注意のぼかしが選択されたときに呼ぶ。ぼかしを外すのは置く側で、適用し直すまで見た目は変わらない。
    var onRevealMedia: (() -> Void)?
    /// 注意書きかフィルターの警告が選択されたときに、選択したボックスの種類を渡して呼ぶ。
    var onToggleSpoiler: ((PostBodyContent.Spoiler.Kind) -> Void)?
    /// 本文が編集で変わったら、変わらない文字を前の位置から動かす。タイムラインが、行の高さの変化を下の行ごと動かして再描画するときだけ立てる。
    /// 行を動かさずに替えるときに文字だけを動かすと、行は一度に伸び縮みするのに中身が遅れて動き、空きが見える。
    var animatesTextEdit = false
    /// 切った本文の「続きを読む」が選択されたときに呼ぶ。広げた状態を持つのは置く側で、適用し直すまで見た目は変わらない。
    var onExpandBody: (() -> Void)?
    /// 本文のリンクでないところがタップされたときに呼ぶ。「投稿の見た目」の見本で、広げた本文を切った長さに戻すのに使う。
    var onTapBody: (() -> Void)?
    /// アイコンがタップされたときに呼ぶ。投稿した人のプロフィールを開く。
    var onOpenAccount: (() -> Void)?
    /// 前置きがタップされたときに呼ぶ。ブーストした人や、通知のもとになる操作をした人のプロフィールを開く。
    var onOpenContextAccount: (() -> Void)?
    /// アイコンのタップと長押し。渡すと、タップは`onOpenAccount`の代わりにこれで行い、長押しではその人のユーザーのメニューか、選んだ操作を行う。
    /// 決まりはdocs/object-actions.mdにある。読み上げの操作は、`onOpenAccount`のまま。
    var authorTarget: (any ObjectActionTarget)?
    /// 前置きのタップと長押し。`authorTarget`と同じ。
    var contextTarget: (any ObjectActionTarget)?
    /// 本文のリンクがタップされたときに、その行き先を渡して呼ぶ。
    var onOpenLink: ((RichText.LinkDestination) -> Void)?
    /// 本文のリンクのタップで、タップと長押しの設定によらず、いつも開く（`LinkLabel.opensLinksOnTapOnly`）。
    var opensLinksOnTapOnly = false
    /// リンクカードの画像がタップされたときに、ビューアを開閉する起点として、サムネイルを渡して呼ぶ。
    var onOpenLinkCardImage: ((LinkCardThumbnailView) -> Void)?
    /// カードの選択と、カードの中の部品の選択で呼ぶ処理。
    var embedActions = EmbedActions()
    /// リンクカードのタップと長押し。決まりはdocs/object-actions.mdにある。
    var linkCardTarget: (any ObjectActionTarget)?
    /// 投票の選択肢やボタンが選択されたときに呼ぶ。
    var onPollAction: ((PollView.Action) -> Void)?
    /// 絵文字のリアクション。サーバーが対応していないか、リアクションがなければnil（docs/emoji-reaction.md）。
    var reactions: [ReactionChipsView.Reaction]?
    /// リアクションが付いた、なくなった、数が変わったときに動かす時間。0なら切り替える。
    var reactionTransitionDuration: TimeInterval = 0
    /// リアクションのボタンのタップと長押しの対象。絵文字の名前を渡して受け取る。nilなら、タップで`onToggleReaction`を呼ぶ。
    var reactionTarget: ((String) -> (any ObjectActionTarget)?)?
    /// リアクションのボタンが選択されたときに、その絵文字の`Reaction.name`を渡して呼ぶ。
    var onToggleReaction: ((String) -> Void)?
    /// リアクションの列の「＋」が選択されたときに呼ぶ。nilなら「＋」を出さない。
    var onAddReaction: (() -> Void)?
    /// 投稿の一番下に置くアクションバー。出さなければnil（docs/post-action-bar.md）。
    var actionBar: PostActionBarContent?
    /// アクションバーのボタンが選択されたときに、その項目と、選択したボタンを渡して呼ぶ。
    var onActionBarPress: ((PostActionBarItem, UIView) -> Void)?
    /// アクションバーのボタンを長押しして出すメニューの対象。項目を渡して受け取る。nilならメニューを出さない。
    var actionBarLongPressTarget: ((PostActionBarItem) -> (any ObjectActionTarget)?)?

    /// 大きさと文字の見た目。
    struct Metrics {
        var margins: NSDirectionalEdgeInsets
        var avatarSize: CGFloat
        var boosterAvatarSize: CGFloat
        /// アイコンの列と、文字の列のあいだ。
        var avatarSpacing: CGFloat
        /// 返信をつなぐ線の太さ。
        var replyLineWidth: CGFloat
        /// 返信をつなぐ線と、アイコンのあいだのgap。
        var replyLineGap: CGFloat
        /// 名前の行と本文のあいだ。
        var nameBodySpacing: CGFloat
        /// 本文と添付ファイルのあいだ。
        var bodyMediaSpacing: CGFloat
        /// 本文のない投稿で、名前の行と添付ファイルのあいだ。
        var nameMediaSpacing: CGFloat
        /// 本文か添付ファイルと、リンクカードのあいだ。
        var bodyLinkCardSpacing: CGFloat
        /// 本文と投票のあいだ。
        var bodyPollSpacing: CGFloat
        /// 名前の行で、太字の部分と後ろに添える部分のgap。
        var namePartsSpacing: CGFloat
        /// 名前と時刻の最小のgap。
        var nameTimeSpacing: CGFloat
        /// 名前の行で、太字で描く前の部分の文字。
        var nameFont: UIFont
        var timeFont: UIFont
        /// 前置きの文字。
        var contextFont: UIFont
        var contextSymbolFont: UIFont
        var visibilityFont: UIFont
        var editedFont: UIFont
        var attachmentSymbolsFont: UIFont
        /// 時刻の前の公開範囲の記号と、時刻のgap。
        var visibilitySymbolSpacing: CGFloat = 4
        /// 時刻の前の編集済みの「*」と、時刻のgap。
        var editedMarkSpacing: CGFloat = 0
        /// 本文などと、自分のフィルターに一致したことを示す注記のあいだ。
        var filterNoteSpacing: CGFloat = 10
        /// 本文か添付ファイルと、カードのあいだ。
        var bodyEmbedSpacing: CGFloat = 10
        /// 上の部品と、絵文字のリアクションの列のあいだ。
        var reactionsSpacing: CGFloat = 10
        /// 絵文字のリアクションのボタンの文字と大きさ。
        var reactionStyle = ReactionChipsView.Style.standard
        /// 上の部品と、アクションバーのあいだ。
        var actionBarSpacing: CGFloat = 8
    }

    func makeContentView() -> any UIView & UIContentView {
        PostContentView(configuration: self)
    }

    func updated(for state: any UIConfigurationState) -> PostContentConfiguration {
        self
    }

    /// 2つ目の名前を2段目に置いているか。名前を1つしか出さないときは、分ける設定でも1段にする。
    var isNameStacked: Bool {
        stacksNameParts && nameParts.count > 1
    }

    /// 名前の1段目に並べる文字。2段に分けていなければ、名前の行のすべて。
    var firstLineNameParts: [NSAttributedString] {
        isNameStacked ? [nameParts[0]] : nameParts
    }

    /// `now`の時点での時刻だけの表記。時刻を出さなければ空。
    func timeOnlyText(now: Date) -> String {
        showsTime ? StatusTimestamp.text(for: createdAt, now: now, style: timeStyle) : ""
    }

    /// `now`の時点での時刻の表記。時刻を出さなければ、編集済みの「*」だけにする。
    func timeText(now: Date) -> String {
        let mark = showsEditedMarkInTime ? "*" : ""
        return showsTime ? mark + StatusTimestamp.text(for: createdAt, now: now, style: timeStyle) : mark
    }

    /// 時刻の前に、編集済みの「*」を付ける。
    var showsEditedMarkInTime: Bool {
        isEdited && showsEditedMark
    }

    /// 時刻のラベルに描くものがある。時刻、公開範囲の記号、編集済みの「*」のどれか。
    var showsTimeLabel: Bool {
        showsTime || visibilitySymbolName != nil || showsEditedMarkInTime
    }

    /// 時刻の前に付ける公開範囲の記号。公開ならnil。
    var visibilitySymbolName: String? {
        visibility == .public || !showsVisibilitySymbol ? nil : VisibilityOption(visibility).symbolName
    }

    /// 読み上げる時刻。アイコンは読まず、言葉にする。
    func timeAccessibilityText(now: Date) -> String {
        PostTexts.timeAccessibilityText(
            StatusTimestamp.accessibilityText(for: createdAt, now: now, style: timeStyle),
            isEdited: isEdited,
            isTranslated: isTranslated,
            isTranslating: isTranslating,
            visibility: visibility
        )
    }
}

final class PostContentView: UIView, UIContentView {
    /// 今の日付。テストでは決まった日付に差し替える。
    var now: () -> Date = AppDependencies.now

    private let avatarView: AvatarView
    /// アイコンにかぶせ、レイアウトでコンテナの枠からはみ出した分を、コンテナの扱いで切るかぼかす。アイコンと同じ枠に置く。
    /// アイコンの層のマスクは、閲覧者から隠すときと、行の高さが変わるときに現す動きで使うので、アイコンには直接かけない。
    private let avatarOverflowView = LayoutOverflowView()
    private let avatarOverflowMask = CAGradientLayer()
    /// アイコンを置いた枠。中身のビューの座標で書く。アイコンのビューは`avatarOverflowView`の中にあるので、その`frame`ではなくこれを読む。
    private var avatarFrame: CGRect = .zero
    /// アイコンの見えている部分。コンテナの枠からはみ出して切るかぼかしたときは、そのコンテナの端まで。
    private var avatarVisibleFrame: CGRect = .zero
    /// ブーストした人のアイコンにかぶせ、はみ出した分を切るかぼかす。アイコンの層のマスクはほかの処理で使うため。
    private let contextAvatarOverflowView = LayoutOverflowView()
    private let contextAvatarOverflowMask = CAGradientLayer()
    private let contextIconOverflowMask = CAGradientLayer()
    /// 時刻、公開範囲の記号、“*”のはみ出しのマスク。
    private let timeOverflowMasks = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private let contextIcon = UIImageView()
    private let contextAvatarView: AvatarView
    private let contextLabel = FadingLabel()
    /// 注意書きの文字。1行で描くときと、折り返すときで、ラベルを分ける。1行のラベルは段落スタイルを行末で切る形に書き換えるため。
    private let spoilerTextLabel = FadingLabel()
    private let spoilerTextWrappingLabel = EmojiLabel()
    private let attachmentSymbolsLabel = UILabel()
    private let spoilerTextOverflowMask = CAGradientLayer()
    private let attachmentSymbolsOverflowMask = CAGradientLayer()
    /// アイコンと前置きの、メニューと長押しの操作。
    private var authorInteraction: ObjectInteraction?
    private var contextInteractions: [ObjectInteraction] = []
    private let nameLabels = [FadingLabel(), FadingLabel()]
    private let timeLabel = UILabel()
    /// 公開範囲の記号と、編集済みの“*”。時刻とは別の部品として並べる（docs/post-layout.mdの「部品」）。
    private let visibilityLabel = UILabel()
    private let editedLabel = UILabel()
    /// 描いている時刻の表記。記号を除いた文字で、書き直すかどうかを比べる。
    private var timeText = ""
    /// 読み上げの要素に入れた時刻。
    private var spokenTime = ""
    private let bodyView: PostBodyView
    /// 本文のリンクでないところのタップ（`onTapBody`）。本文のビューは当たりをこの部品に渡すので、ここで受ける。
    private lazy var bodyTap = UITapGestureRecognizer(target: self, action: #selector(bodyTapped(_:)))

    /// 本文を先に並べるときに使う、本文のラベルの値と幅。
    var bodyTextGeometry: BodyTextPreparer.Geometry? {
        bodyView.bodyTextGeometry
    }
    /// 最後に並べた幅と結果。幅が同じで中身が変わっていなければ、測り直さない。
    private var cachedLayout: (width: CGFloat, result: StackLayoutResult<PostLayoutPart>?)?
    /// 最後に置いた部品の枠。この行の座標。
    private var placedFrames: [PostLayoutPart: CGRect] = [:]
    /// 部品の並べ方。
    private var layoutNode: StackLayoutNode<PostLayoutPart> = .part(.body)
    let reactionGlowView = ReactionGlowView()
    /// アイコンから上の行へ伸ばす線と、下の行へ伸ばす線。高さに影響しないよう、制約を使わず並べるたびに枠を決める。
    private let replyLineAbove = UIView()
    private let replyLineBelow = UIView()
    private var current: PostContentConfiguration


    var configuration: any UIContentConfiguration {
        get { current }
        set {
            guard let configuration = newValue as? PostContentConfiguration else { return }
            apply(configuration)
        }
    }

    /// 表示中のサムネイル。ビューアの拡大と縮小の起点を探すときに使う。
    var mediaGrid: MediaGridView? {
        bodyView.mediaGrid
    }

    /// 投稿の中身。「テキストを選択」で本文を選べる状態にするときに使う。
    var postBody: PostBodyView {
        bodyView
    }

    /// 描いている投票の見え方。投票がなければnil。
    var pollDisplay: PollDisplay? {
        current.poll?.display
    }

    /// 表示中の、引用かXの投稿のカード。
    var embed: EmbeddedPostView? {
        bodyView.embed
    }

    /// 表示中の、カードのサムネイル。
    var embedMediaGrid: MediaGridView? {
        bodyView.embed?.mediaGrid
    }

    /// 名前の行の上に置いた、ブーストした人や返信先の行の分の高さ。置いていなければ0。
    /// スレッドを開くとき、タイムラインの行とスレッドの行で、この行の有無が違っても投稿の中身の位置を合わせるのに使う。
    var contextHeight: CGFloat {
        guard current.context != nil else { return 0 }
        layoutIfNeeded()
        let margins = current.metrics.margins
        let width = max(bounds.width - margins.leading - margins.trailing, 0)
        // 前置きを出さずに並べ、ほかの部品がどれだけ下がったかを測る。
        guard let without = StackLayout.layout(layoutNode, width: width, measure: { [self] part, width in
            PostLayoutPart.contextParts.contains(part) ? nil : measure(part, width: width)
        }), let (frame, placed) = PostLayoutPart.allCases.lazy.compactMap({ [self] part in
            without.frames[part].flatMap { frame in placedFrames[part].map { (frame, $0) } }
        }).first else { return 0 }
        return placed.minY - (frame.minY + margins.top - without.measure.visualTop)
    }

    init(configuration: PostContentConfiguration) {
        current = configuration
        avatarView = AvatarView(store: configuration.avatarImages)
        contextAvatarView = AvatarView(store: configuration.avatarImages)
        bodyView = PostBodyView(mediaImages: configuration.mediaImages, avatarImages: configuration.avatarImages)
        super.init(frame: .zero)
        bodyView.isPlacedByHost = true
        bodyView.onContentSizeChange = { [weak self] in
            self?.cachedLayout = nil
            self?.invalidateIntrinsicContentSize()
            self?.setNeedsLayout()
        }
        configureSubviews()
        bodyView.onSelectMedia = { [weak self] index, grid in self?.current.onSelectMedia?(index, grid) }
        bodyView.onRevealMedia = { [weak self] in self?.current.onRevealMedia?() }
        bodyView.onToggleSpoiler = { [weak self] kind in self?.current.onToggleSpoiler?(kind) }
        bodyView.onExpandBody = { [weak self] in self?.current.onExpandBody?() }
        bodyTap.isEnabled = false
        bodyTap.delegate = self
        addGestureRecognizer(bodyTap)
        bodyView.onOpenLink = { [weak self] destination in self?.current.onOpenLink?(destination) }
        bodyView.onTextSelectionChange = { [weak self] in
            guard let self else { return }
            updateAccessibility(for: current)
            if let textView = bodyView.selectionTextView {
                UIAccessibility.post(notification: .layoutChanged, argument: textView)
            }
        }
        bodyView.onOpenLinkCardImage = { [weak self] thumbnail in self?.current.onOpenLinkCardImage?(thumbnail) }
        bodyView.onPollAction = { [weak self] action in self?.current.onPollAction?(action) }
        bodyView.onToggleReaction = { [weak self] name in self?.current.onToggleReaction?(name) }
        bodyView.onActionBarPress = { [weak self] item, button in self?.current.onActionBarPress?(item, button) }
        // 名前の行は選択を受けず、行全体の選択に渡す。受けると、1行の投稿では行のヒット領域が本文の1行ほどしか残らない。
        avatarView.isUserInteractionEnabled = true
        avatarView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(avatarTapped)))
        authorInteraction = ObjectInteraction(on: avatarView, tapsSelf: false, lift: .shape)
        for view in [contextAvatarView, contextLabel] as [UIView] {
            view.isUserInteractionEnabled = true
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(contextTapped)))
            contextInteractions.append(ObjectInteraction(on: view, tapsSelf: false, lift: view === contextLabel ? .none : .shape))
        }
        apply(configuration)
    }

    @objc private func avatarTapped(_ gesture: UITapGestureRecognizer) {
        guard let target = current.authorTarget, let view = gesture.view else {
            openAccount()
            return
        }
        target.perform(.tap, in: view, at: gesture.location(in: view))
    }

    @objc private func contextTapped(_ gesture: UITapGestureRecognizer) {
        guard let target = current.contextTarget, let view = gesture.view else {
            openContextAccount()
            return
        }
        target.perform(.tap, in: view, at: gesture.location(in: view))
    }

    private func openAccount() {
        current.onOpenAccount?()
    }

    private func openContextAccount() {
        current.onOpenContextAccount?()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureSubviews() {
        contextIcon.contentMode = .scaleAspectFit
        timeLabel.textColor = .secondaryLabel
        visibilityLabel.textColor = .secondaryLabel
        editedLabel.textColor = .secondaryLabel
        editedLabel.text = "*"
        avatarOverflowView.addSubview(avatarView)
        contextAvatarOverflowView.addSubview(contextAvatarView)
        for label in nameLabels + [contextLabel, spoilerTextLabel] {
            label.followsLayoutOverflow = true
        }
        spoilerTextWrappingLabel.numberOfLines = 0
        for view in [avatarOverflowView, contextIcon, contextAvatarOverflowView, contextLabel, nameLabels[0], nameLabels[1], visibilityLabel, editedLabel, timeLabel, spoilerTextLabel, spoilerTextWrappingLabel, attachmentSymbolsLabel, bodyView] as [UIView] {
            addSubview(view)
        }
        for line in [replyLineAbove, replyLineBelow] {
            line.backgroundColor = .tertiaryLabel
            line.isUserInteractionEnabled = false
            insertSubview(line, at: 0)
        }
        reactionGlowView.install(in: self)
    }

    private func apply(_ configuration: PostContentConfiguration) {
        let isSameStatus = current.statusID == configuration.statusID
        let translationChanged = isSameStatus && current.isTranslated != configuration.isTranslated
        let embedTranslationChanged = isSameStatus && current.embed?.id == configuration.embed?.id
            && (current.embed?.translation?.isTranslated ?? false) != (configuration.embed?.translation?.isTranslated ?? false)
        current = configuration
        let metrics = configuration.metrics

        avatarView.apply(configuration.avatar)
        // 渡したときだけ本文のタップを受ける。いつも受けると、行のタップを本文が取ってしまう。
        bodyTap.isEnabled = configuration.onTapBody != nil
        authorInteraction?.target = configuration.authorTarget
        for interaction in contextInteractions {
            interaction.target = configuration.context?.opensAccount == true ? configuration.contextTarget : nil
        }
        let context = configuration.context
        contextLabel.isUserInteractionEnabled = context?.opensAccount ?? false
        contextAvatarView.isUserInteractionEnabled = context?.opensAccount ?? false
        contextAvatarView.apply(context?.avatar)
        contextLabel.emojiImages = configuration.emojiImages(for: .contextText)
        contextLabel.attributedText = context?.text
        let symbolConfiguration = if let font = context?.notificationSymbolFont {
            UIImage.SymbolConfiguration(font: font)
        } else {
            UIImage.SymbolConfiguration(font: metrics.contextSymbolFont, scale: .small)
        }
        // ベースラインの位置を読むため、大きさの設定を画像そのものに当てておく。
        contextIcon.image = context.flatMap { UIImage(systemName: $0.symbolName, withConfiguration: symbolConfiguration) }
        contextIcon.tintColor = context?.symbolColor ?? .secondaryLabel

        for (index, label) in nameLabels.enumerated() {
            let text = index == 0 ? configuration.name : configuration.handle
            label.emojiImages = configuration.emojiImages(for: .name)
            label.attributedText = text
            label.isHidden = text == nil || !configuration.showsNameRow
        }
        timeLabel.font = metrics.timeFont
        editedLabel.font = metrics.editedFont
        for label in [spoilerTextLabel, spoilerTextWrappingLabel] {
            label.emojiImages = configuration.emojiImages(for: .spoilerText)
        }
        spoilerTextLabel.attributedText = configuration.spoilerTextIsSingleLine ? configuration.spoilerText : nil
        spoilerTextWrappingLabel.attributedText = configuration.spoilerTextIsSingleLine ? nil : configuration.spoilerText
        attachmentSymbolsLabel.attributedText = Self.attachmentSymbolsText(configuration.attachmentSymbols, font: metrics.attachmentSymbolsFont)
        // 測るときに隠れたラベルは測らないので、出すかは中身で決める。置かれなかったときは、並べたあとに隠す。
        attachmentSymbolsLabel.isHidden = configuration.attachmentSymbols.isEmpty
        timeText = configuration.timeText(now: now())
        timeLabel.text = configuration.timeOnlyText(now: now())
        timeLabel.isHidden = !configuration.showsTime || !configuration.showsNameRow
        visibilityLabel.attributedText = configuration.visibilitySymbolName.flatMap { name in
            UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: metrics.visibilityFont, scale: .small)).map { image in
                NSAttributedString(attachment: NSTextAttachment(image: image))
            }
        }.map { symbol in
            let text = NSMutableAttributedString(attributedString: symbol)
            text.addAttributes([.font: metrics.visibilityFont, .foregroundColor: UIColor.secondaryLabel], range: NSRange(location: 0, length: text.length))
            return text
        }
        visibilityLabel.isHidden = visibilityLabel.attributedText == nil || !configuration.showsNameRow
        editedLabel.isHidden = !configuration.showsEditedMarkInTime || !configuration.showsNameRow

        bodyView.setEmojiImages(configuration.emojiImages, animating: configuration.animatedEmojiParts)
        bodyView.embedActions = configuration.embedActions
        bodyView.opensLinksOnTapOnly = configuration.opensLinksOnTapOnly
        bodyView.cardTarget = configuration.linkCardTarget
        // 「＋」を出すかは渡すかどうかで決まるので、適用のたびに渡し直す。選択したときは今の構成を読むので、使い回しても古くならない。
        bodyView.onAddReaction = configuration.onAddReaction == nil ? nil : { [weak self] in self?.current.onAddReaction?() }
        bodyView.reactionTarget = configuration.reactionTarget == nil ? nil : { [weak self] name in self?.current.reactionTarget?(name) }
        bodyView.actionBarLongPressTarget = configuration.actionBarLongPressTarget == nil ? nil : { [weak self] item in self?.current.actionBarLongPressTarget?(item) }
        if translationChanged {
            bodyView.prepareTextReplacement(duration: configuration.translationWipeDuration, shiftDuration: configuration.translationFadeDuration, wordDuration: configuration.translationWordDuration, fadeWidth: configuration.translationFadeWidth)
        } else if embedTranslationChanged {
            // 本文も同時に替わるときは、本文より下の部品としてカードごと動かしている。
            bodyView.prepareEmbedTextReplacement(shiftDuration: configuration.translationFadeDuration)
        }
        bodyView.animatesTextEdit = configuration.animatesTextEdit
        bodyView.apply(PostBodyContent(
            filterWarning: configuration.filterWarning,
            spoiler: configuration.spoiler,
            text: configuration.body,
            translationMarkPulses: configuration.isTranslated ? false : configuration.isTranslating ? true : nil,
            preparedLayout: configuration.preparedBodyLayout,
            truncation: configuration.bodyTruncation,
            showsReadMore: configuration.showsReadMore,
            media: configuration.media,
            mediaSpacing: metrics.bodyMediaSpacing,
            poll: configuration.poll,
            pollSpacing: metrics.bodyPollSpacing,
            card: configuration.card,
            cardSpacing: metrics.bodyLinkCardSpacing,
            embed: configuration.embed,
            embedSpacing: metrics.bodyEmbedSpacing,
            statusID: configuration.statusID,
            hashtagAccount: configuration.hashtagAccount,
            reactions: configuration.reactions,
            reactionsSpacing: metrics.reactionsSpacing,
            reactionsStyle: metrics.reactionStyle,
            reactionsTransitionDuration: configuration.reactionTransitionDuration,
            filterNote: configuration.filterNote,
            // リンクカードと同じく、本文から少し離した補足として置く。
            filterNoteSpacing: metrics.filterNoteSpacing,
            actionBar: configuration.actionBar,
            actionBarSpacing: metrics.actionBarSpacing,
            spoilerHidesContent: configuration.spoilerHidesContent,
            isSingleLine: configuration.bodyIsSingleLine
        ))
        reactionGlowView.apply(configuration.reactionGlow)
        // アイコンの下を空けないときは、線の通る場所に本文などが入るので、線を出さない。
        // アイコンを出さないときも、つなぐアイコンがないので出さない。
        let drawsReplyLines = configuration.showsReplyLines && !configuration.wrapsBelowAvatar && configuration.avatar != nil
        replyLineAbove.isHidden = !(configuration.replyConnection.above && drawsReplyLines)
        replyLineBelow.isHidden = !(configuration.replyConnection.below && drawsReplyLines)
        layoutNode = configuration.layoutNode
        bodyView.layoutPlacesBody = layoutNode.contains(.body)
        cachedLayout = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        updateAccessibility(for: configuration)
    }

    /// 行の下の余白。中身の下の端から行の下の端まで。
    var rowBottomMargin: CGFloat { current.metrics.margins.bottom }

    /// 「投稿の見た目」のプレビューで、部品の場所を示すための枠。このビューの座標で返す。
    func previewFrames() -> AppearancePreviewFrames {
        let margins = current.metrics.margins
        var frames: AppearancePreviewFrames = [
            .rowPaddingTop: [CGRect(x: 0, y: 0, width: bounds.width, height: margins.top)],
            .rowPaddingBottom: [CGRect(x: 0, y: bounds.height - margins.bottom, width: bounds.width, height: margins.bottom)],
            .rowPaddingLeading: [CGRect(x: 0, y: 0, width: margins.leading, height: bounds.height)],
            .rowPaddingTrailing: [CGRect(x: bounds.width - margins.trailing, y: 0, width: margins.trailing, height: bounds.height)],
            .contextSymbol: contextIcon.image == nil ? nil : contextIcon.previewAlignmentFrame(in: self),
            .contextAvatar: contextAvatarView.previewFrame(in: self),
            .contextLine: textExtent(of: contextLabel),
            .avatar: avatarView.previewFrame(in: self),
            .replyLineBelow: replyLineBelow.previewFrame(in: self),
            .nameRow: nameRowFrame.map { [$0] },
            .nameGlyphs: nameGlyphsFrame(),
            .namePrimary: current.showsNameRow && !current.nameParts.isEmpty ? textExtent(of: nameLabels[0]) : nil,
            .nameSecondary: textExtent(of: nameLabels[1]),
            .time: timeGroupFrame.map { [$0] },
            .visibilityTime: current.visibility == .public ? nil : timeGroupFrame.map { [$0] },
            .editedTime: current.isEdited ? timeGroupFrame.map { [$0] } : nil,
            .nameRowSlot: current.showsNameRow ? nameRowFrame.map { [$0] } : nil,
            .boostLine: current.isBoost ? textExtent(of: contextLabel) : nil,
            .replyLabel: current.isReply && current.context != nil ? textExtent(of: contextLabel) : nil,
            .connectedAvatar: current.replyConnection.below ? avatarView.previewFrame(in: self) : nil,
            .nameCustomEmojis: nameCustomEmojiFrames(),
            .nameUnicodeEmojis: nameUnicodeEmojiFrames(),
            .nameTimeMinGap: nameTimeMinGapFrame(),
        ].compactMapValues(\.self)
        if current.showsNameRow {
            frames.merge(timePreviewFrames()) { $1 }
            frames.merge(headerPreviewFrames()) { $1 }
        }
        frames.merge(slotPreviewFrames()) { $1 }
        if let content = current.avatar, let avatar = avatarView.previewFrame(in: self)?.first {
            let radius = content.shape.cornerRadius(side: avatar.width)
            frames[.avatarCorners] = AppearanceHighlight.cornerSquares(of: avatar, radius: radius)
        }
        frames.merge(contextTextPreviewFrames()) { $1 }
        frames.merge(bodyView.previewFrames(in: self)) { $1 }
        frames.merge(reactionGlowView.previewFrames(in: self)) { $1 }
        return frames
    }

    /// ラベルの、文字のある部分の枠。名前の行のラベルは余った幅を受け持つので、枠には文字のない部分が含まれる。
    private func textExtent(of label: UILabel) -> [CGRect]? {
        guard var frame = label.previewFrame(in: self)?.first else { return nil }
        frame.size.width = min(frame.width, ceil(label.intrinsicContentSize.width))
        // コンテナの枠からはみ出した名前は、見えている右端までにする。
        if let visible = (label as? FadingLabel)?.layoutOverflow?.visible {
            frame.size.width = min(frame.width, max(visible.maxX, 0))
        }
        return [frame]
    }

    /// 名前が入りきらず時刻に詰まっているときの、1段目の最後の名前と時刻のgap。名前が短ければ、最小のgapより広く空くのでnil。
    private func nameTimeMinGapFrame() -> [CGRect]? {
        // 2段に分けたときの2段目は、時刻と並ばないので測らない。
        let firstLine = nameLabels.prefix(current.firstLineNameParts.count)
        guard current.showsNameRow, timeGroupFrame != nil,
              // 押し縮められて幅0になったハンドルも、時刻との最小のgapはそのラベルのあとに取るので、幅によらず最後のラベルから測る。
              let last = firstLine.last(where: { !$0.isHidden }),
              firstLine.contains(where: { !$0.isHidden && $0.layoutOverflow != nil })
        else { return nil }
        // 入りきらない名前は中身の幅で置き、コンテナの枠からはみ出した分を見せないので、見えている右端から測る。
        let name = last.convert(last.layoutOverflow?.visible ?? last.bounds, to: self)
        guard let time = timeGroupFrame else { return nil }
        let minY = min(name.minY, time.minY)
        return [CGRect(x: name.maxX, y: minY, width: max(time.minX - name.maxX, 0), height: max(name.maxY, time.maxY) - minY)]
    }

    /// 名前の行と前置きの、カスタム絵文字の枠。
    private func nameCustomEmojiFrames() -> [CGRect]? {
        let frames = shownNameLabels.flatMap { label in
            label.previewCustomEmojiFrames().map { label.convert($0, to: self) }
        }
        return frames.isEmpty ? nil : frames
    }

    /// 名前の行と前置きの、大きさを変えた絵文字の枠。
    private func nameUnicodeEmojiFrames() -> [CGRect]? {
        let frames = shownNameLabels.flatMap { label in
            label.previewUnicodeEmojiFrames().map { label.convert($0, to: self) }
        }
        return frames.isEmpty ? nil : frames
    }

    /// 出している、名前の行のラベルと前置きのラベル。
    private var shownNameLabels: [FadingLabel] {
        ((current.showsNameRow ? nameLabels : []) + [contextLabel]).filter { !$0.isHidden }
    }

    /// 消せる部品の場所。出ていればその部品の枠を、消していれば部品があった位置に細い枠を返す。消したときに、どこから消えたかを示すため。
    private func slotPreviewFrames() -> AppearancePreviewFrames {
        func line(x: CGFloat, y: CGFloat, height: CGFloat) -> [CGRect] {
            [CGRect(x: x - AppearanceHighlight.minimumGapThickness / 2, y: y, width: AppearanceHighlight.minimumGapThickness, height: height)]
        }
        func bar(x: CGFloat, y: CGFloat, width: CGFloat) -> [CGRect] {
            [CGRect(x: x, y: y - AppearanceHighlight.minimumGapThickness / 2, width: width, height: AppearanceHighlight.minimumGapThickness)]
        }
        var frames: AppearancePreviewFrames = [:]
        let row = nameRowFrame ?? CGRect(x: textColumn.minX, y: avatarFrame.minY, width: textColumn.width, height: 0)
        if current.isReply {
            frames[.replyLabelSlot] = current.context == nil ? bar(x: row.minX, y: row.minY - 1, width: row.width) : textExtent(of: contextLabel)
        }
        if current.showsNameRow {
            frames[.timeSlot] = current.showsTime ? timeGroupFrame.map { [$0] } : line(x: row.maxX, y: row.minY, height: row.height)
        } else {
            frames[.nameRowSlot] = bar(x: textColumn.minX, y: avatarFrame.minY, width: textColumn.width)
        }
        // 本文と注意書きは中身の先頭に、ほかの部品は中身の末尾にあったものとして示す。
        // アクションバーはどの部品よりも下に置くので、末尾はアクションバーの上にする。
        let content = contentRegion
        let contentBottom = bodyView.actionBar.map { $0.convert($0.bounds, to: self).minY - current.metrics.actionBarSpacing } ?? content.maxY - current.metrics.actionBarSpacing / 2
        for slot in current.hiddenSlots {
            let y = slot == .bodySlot || slot == .spoilerSlot ? content.minY : contentBottom + current.metrics.actionBarSpacing / 2
            frames[slot] = bar(x: content.minX, y: y, width: content.width)
        }
        if current.replyConnection.below {
            frames[.replyLineSlot] = replyLineBelow.isHidden ? line(x: avatarVisibleFrame.midX, y: avatarFrame.maxY, height: bounds.maxY - avatarFrame.maxY) : [replyLineBelow.frame]
        }
        // 返信でつながった行には、タイムラインで区切り線を引かないので、示さない。
        if !current.replyConnection.below {
            frames[.separatorLine] = bar(x: 0, y: bounds.maxY - 1, width: bounds.width)
        }
        if current.hasHiddenLinkCard {
            frames[.cardSlot] = bar(x: content.minX, y: content.maxY, width: content.width)
        }
        return frames
    }

    /// 時刻の前の、公開範囲の記号と「*」と、それぞれと時刻のすき間。記号や「*」を出していなければ、置く場所に細い枠を返す。
    private func timePreviewFrames() -> AppearancePreviewFrames {
        let time = timeLabel.isHidden ? nil : timeLabel.frame
        let edited = editedLabel.isHidden ? nil : editedLabel.frame
        let visibility = visibilityLabel.isHidden ? nil : visibilityLabel.frame
        let row = nameRowFrame ?? .zero
        let start = visibility ?? edited ?? time ?? CGRect(x: row.maxX, y: row.minY, width: 0, height: row.height)
        func gap(_ left: CGRect, _ right: CGRect) -> [CGRect] {
            [CGRect(x: left.maxX, y: min(left.minY, right.minY), width: max(right.minX - left.maxX, 0), height: max(left.maxY, right.maxY) - min(left.minY, right.minY))]
        }
        var frames: AppearancePreviewFrames = [:]
        if current.visibility != .public {
            if let visibility {
                frames[.visibilitySymbol] = [visibility]
                if let next = edited ?? time {
                    frames[.visibilitySymbolGap] = gap(visibility, next)
                }
            } else {
                frames[.visibilitySymbol] = [CGRect(x: start.minX - 1, y: start.minY, width: 2, height: start.height)]
            }
        }
        if current.isEdited {
            if let edited {
                frames[.editedMark] = [edited]
                if let time {
                    frames[.editedMarkGap] = gap(edited, time)
                }
            } else {
                let x = time?.minX ?? start.maxX
                frames[.editedMark] = [CGRect(x: x - 1, y: start.minY, width: 2, height: start.height)]
            }
        }
        return frames
    }

    /// 名前の行の下の中身（本文から下の部品）を置いた範囲。中身を何も出していなければ、名前の行の下の、中身を置く位置に高さ0の枠を返す。
    private var contentRegion: CGRect {
        let frames = placedFrames.filter { PostBodyView.ownedParts.contains($0.key) }.map(\.value)
        if let union = frames.reduce(nil, { (result: CGRect?, frame) in result.map { $0.union(frame) } ?? frame }) {
            return union
        }
        let column = current.wrapsBelowAvatar ? CGRect(x: current.metrics.margins.leading, y: 0, width: bounds.width - current.metrics.margins.leading - current.metrics.margins.trailing, height: 0) : textColumn
        let top = (nameGlyphsFrame()?.first?.maxY).map { $0 + current.metrics.nameBodySpacing } ?? avatarFrame.minY
        return CGRect(x: column.minX, y: top, width: column.width, height: 0)
    }

    /// 公開範囲の記号、“*”、時刻を合わせた枠。どれも出していなければnil。
    private var timeGroupFrame: CGRect? {
        [visibilityLabel, editedLabel, timeLabel].filter { !$0.isHidden }.map(\.frame).reduce(nil) { (result: CGRect?, frame) in result.map { $0.union(frame) } ?? frame }
    }

    /// 文字の列の枠。行の左右の余白の内側から、置いたアイコンの列とそのあいだを、アイコンのある側から除いたもの。アイコンのある側は、ほかの部品との位置で決める。
    private var textColumn: CGRect {
        let metrics = current.metrics
        var minX = metrics.margins.leading
        var maxX = bounds.width - metrics.margins.trailing
        if let avatar = placedFrames[.avatar] {
            // アイコンのほかに置いた部品が、アイコンの右にあれば、アイコンは左の列にある。
            let others = placedFrames.filter { $0.key != .avatar }.map(\.value)
            if others.isEmpty || others.contains(where: { $0.minX >= avatar.maxX - 0.5 }) {
                minX = avatar.maxX + metrics.avatarSpacing
            } else {
                maxX = avatar.minX - metrics.avatarSpacing
            }
        }
        return CGRect(x: minX, y: 0, width: max(maxX - minX, 0), height: bounds.height)
    }

    /// 名前の1段目（名前、ハンドル、時刻、公開範囲の記号、“*”）を並べた枠。左右は文字の列いっぱい。名前の行を出していなければnil。
    private var nameRowFrame: CGRect? {
        guard current.showsNameRow else { return nil }
        let firstLine = (current.isNameStacked ? [nameLabels[0]] : nameLabels) + [visibilityLabel, editedLabel, timeLabel]
        let frames = firstLine.filter { !$0.isHidden }.map(\.frame)
        guard let union = frames.reduce(nil, { (result: CGRect?, frame) in result.map { $0.union(frame) } ?? frame }) else { return nil }
        let column = textColumn
        return CGRect(x: column.minX, y: union.minY, width: column.width, height: union.height)
    }

    /// 名前の1段目と、最後の段のベースラインの位置。名前を置いていなければ、ハンドル、時刻の順に、出している部品のベースライン。
    private var nameBaselines: (first: CGFloat, last: CGFloat)? {
        guard current.showsNameRow else { return nil }
        guard !nameLabels[0].isHidden else {
            if !nameLabels[1].isHidden, !current.isNameStacked {
                let baseline = nameLabels[1].frame.minY + nameLabels[1].textKitBaselines(width: max(nameLabels[1].bounds.width, 1)).first
                return (baseline, baseline)
            }
            guard let time = [visibilityLabel, editedLabel, timeLabel].first(where: { !$0.isHidden }) else { return nil }
            let baseline = time.frame.minY + current.metrics.timeFont.ascender
            return (baseline, baseline)
        }
        let first = nameLabels[0].frame.minY + nameLabels[0].textKitBaselines(width: max(nameLabels[0].bounds.width, 1)).first
        guard current.isNameStacked, !nameLabels[1].isHidden else { return (first, first) }
        return (first, nameLabels[1].frame.minY + nameLabels[1].textKitBaselines(width: max(nameLabels[1].bounds.width, 1)).first)
    }

    /// 名前の段の字面の枠。上端と下端は、ベースラインからem枠で測る。大きくした絵文字が上や下へ伸びていれば、その端にする。並びも同じ測り方で、アイコンの上端を揃え、本文やメディアとのgapを取っている。
    /// 2段に分けていれば、1段目の上端から2段目の下端まで。
    private func nameGlyphsFrame() -> [CGRect]? {
        guard !current.nameParts.isEmpty || current.showsTimeLabel, let row = nameRowFrame, let top = nameFirstLineGlyphs()?.minY, let baselines = nameBaselines else { return nil }
        let bottom = baselines.last + Self.nameBottomInset(of: current)
        return [CGRect(x: row.minX, y: top, width: row.width, height: bottom - top)]
    }

    /// 名前の1段目の字面の枠。
    private func nameFirstLineGlyphs() -> CGRect? {
        guard let row = nameRowFrame, let baseline = nameBaselines?.first else { return nil }
        let top = baseline - Self.firstLineTopInset(of: current)
        return CGRect(x: row.minX, y: top, width: row.width, height: baseline + Self.firstLineBottomInset(of: current) - top)
    }

    /// 2段に分けた名前の、1段目と2段目の字面の枠と、アイコンの下を空けないときの見出しの枠。
    private func headerPreviewFrames() -> AppearancePreviewFrames {
        var frames: AppearancePreviewFrames = [:]
        if current.isNameStacked, let first = nameFirstLineGlyphs(), let second = nameLabels[1].previewFrame(in: self)?.first {
            let baseline = nameBaselines?.last ?? second.minY
            let top = baseline - GlyphMetrics.textTopInset(of: current.nameParts[1])
            frames[.nameFirstLineGlyphs] = [first]
            // 2段目は文字の列の幅いっぱいを使う。
            frames[.nameSecondLineGlyphs] = [CGRect(x: textColumn.minX, y: top, width: textColumn.width, height: baseline + Self.nameBottomInset(of: current) - top)]
        }
        if current.wrapsBelowAvatar, let name = nameGlyphsFrame()?.first {
            let avatar = avatarFrame
            let top = min(avatar.minY, name.minY)
            frames[.postHeader] = [CGRect(x: avatar.minX, y: top, width: name.maxX - avatar.minX, height: max(avatar.maxY, name.maxY) - top)]
        }
        return frames
    }

    /// 前置きの文字を、名前の部分と添える部分に分けた枠。添える部分がなければ、全体を名前の部分とする。
    private func contextTextPreviewFrames() -> AppearancePreviewFrames {
        guard let line = contextLabel.previewFrame(in: self)?.first, let text = contextLabel.attributedText else { return [:] }
        guard let range = current.context?.secondaryRange, range.location <= text.length else {
            return [.contextText: [line]]
        }
        // 名前の部分の幅は、gapの字送りを除いて測る。字送りは名前の最後の文字の後ろに付いている。
        let primary = NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(location: 0, length: range.location)))
        let spacing = primary.length > 0 ? (primary.attribute(.kern, at: primary.length - 1, effectiveRange: nil) as? CGFloat ?? 0) : 0
        primary.removeAttribute(.kern, range: NSRange(location: 0, length: primary.length))
        let primaryEnd = min(line.minX + ceil(primary.size().width), line.maxX)
        let secondaryStart = min(primaryEnd + spacing, line.maxX)
        let end = min(line.minX + ceil(text.size().width), line.maxX)
        return [
            .contextText: [CGRect(x: line.minX, y: line.minY, width: primaryEnd - line.minX, height: line.height)],
            .contextSecondary: [CGRect(x: secondaryStart, y: line.minY, width: max(end - secondaryStart, 0), height: line.height)],
        ]
    }

    /// 時刻の表記だけを今の時刻で書き直す。行の高さが変わったらtrueを返す。
    /// 時刻と本文を横に並べたレイアウトのように、時刻の幅でほかの部品の折り返しが変わると、行の高さも変わる。高さは呼ぶ側が行を描き直して合わせる。
    @discardableResult
    func refreshTime(now: Date) -> Bool {
        let text = current.timeText(now: now)
        var resized = false
        if timeText != text {
            let width = bounds.width
            let before = width > 0 ? fittingHeight(width: width) : nil
            timeText = text
            timeLabel.text = current.timeOnlyText(now: now)
            // 時刻の長さが変わると、ほかの部品に回す幅が変わるので並べ直す。
            cachedLayout = nil
            setNeedsLayout()
            resized = before.map { abs(fittingHeight(width: width) - $0) > 0.5 } ?? false
        }
        // 時刻を出していなくても読み上げでは読むので、描いている文字とは別に比べる。
        if spokenTime != current.timeAccessibilityText(now: now) {
            updateAccessibility(for: current)
        }
        return resized
    }

    /// 名前の段の最後の行のベースラインから、字面の下端まで。大きくした絵文字が字面より下へ伸びていれば、その下端まで。
    static func nameBottomInset(of configuration: PostContentConfiguration) -> CGFloat {
        guard configuration.isNameStacked else { return firstLineBottomInset(of: configuration) }
        let second = configuration.nameParts[1]
        return max(GlyphMetrics.textBottomInset(of: second), pointSize(of: second) * GlyphMetrics.emBoxDescent)
    }

    /// 名前の1段目の最初の部分（既定では名前）の、ベースラインから字面の上端まで。大きくした絵文字が字面より上へ伸びていれば、その上端まで。アイコンの上端をここに揃える。
    static func avatarAlignedTopInset(of configuration: PostContentConfiguration) -> CGFloat {
        guard let first = configuration.firstLineNameParts.first else { return configuration.metrics.nameFont.pointSize * GlyphMetrics.emBoxAscent }
        return GlyphMetrics.textTopInset(of: first)
    }

    /// 名前の1段目のベースラインから、字面の上端まで。大きくした絵文字が字面より上へ伸びていれば、その上端まで。
    static func firstLineTopInset(of configuration: PostContentConfiguration) -> CGFloat {
        configuration.firstLineNameParts.map { GlyphMetrics.textTopInset(of: $0) }.reduce(largestNamePointSize(of: configuration) * GlyphMetrics.emBoxAscent, max)
    }

    /// 名前の1段目のベースラインから、字面の下端まで。
    static func firstLineBottomInset(of configuration: PostContentConfiguration) -> CGFloat {
        configuration.firstLineNameParts.map { GlyphMetrics.textBottomInset(of: $0) }.reduce(largestNamePointSize(of: configuration) * GlyphMetrics.emBoxDescent, max)
    }

    /// 名前の1段目に出す文字（名前、ハンドル、時刻）のうち、いちばん大きい文字の大きさ。大きさを変えた絵文字は除く。
    static func largestNamePointSize(of configuration: PostContentConfiguration) -> CGFloat {
        var sizes = configuration.firstLineNameParts.map(pointSize(of:))
        sizes.append(configuration.metrics.nameFont.pointSize)
        if configuration.showsTimeLabel {
            sizes.append(configuration.metrics.timeFont.pointSize)
        }
        return sizes.max() ?? configuration.metrics.nameFont.pointSize
    }

    /// 名前の文字の大きさ。大きさを変えた絵文字は除く。
    private static func pointSize(of part: NSAttributedString) -> CGFloat {
        RichTextRenderer.textFont(in: part, range: NSRange(location: 0, length: part.length))?.pointSize ?? 0
    }

    /// 記号を、右の文字の行に対して縦に置く制約。
    /// 通知の種類の記号は文字より大きいため、中心で揃えると上下にはみ出して浮いて見える。文字のベースラインに乗せ、はみ出す分を上にだけ出す。
    /// ブーストや固定の記号は文字と同じくらいの大きさなので、中心で揃える。
    static func symbolVerticalConstraint(_ symbol: UIImageView, beside label: UILabel, onBaseline: Bool) -> NSLayoutConstraint {
        guard onBaseline, let image = symbol.image else {
            return symbol.centerYAnchor.constraint(equalTo: label.centerYAnchor)
        }
        return symbol.bottomAnchor.constraint(equalTo: label.firstBaselineAnchor, constant: Self.baselineToAlignmentBottom(of: image))
    }

    /// 記号の画像の、ベースラインから、Auto Layoutで揃える枠の下端までの距離。下端がベースラインより下にあれば正の値。
    /// `baselineOffsetFromBottom`は画像の下端から測るが、`bottomAnchor`は画像の余白を除いた枠の下端なので、その差を引く。
    static func baselineToAlignmentBottom(of image: UIImage) -> CGFloat {
        (image.baselineOffsetFromBottom ?? 0) - image.alignmentRectInsets.bottom
    }

    /// 読み上げでは、前置き、名前、時刻、本文の順に1つの要素として読む。投票、サムネイル、リンクカードは別の要素のまま残す。
    private func updateAccessibility(for configuration: PostContentConfiguration) {
        var parts: [String] = []
        if let context = configuration.context {
            parts.append(context.accessibilityText)
        }
        // 名前もハンドルも出さないときも、誰の投稿かは読む。
        parts += configuration.nameParts.isEmpty ? [configuration.authorName] : configuration.nameParts.map(\.string)
        spokenTime = configuration.timeAccessibilityText(now: now())
        parts.append(spokenTime)
        if let spoilerText = configuration.spoilerText {
            parts.append(spoilerText.string)
        }
        parts.append(bodyView.accessibilityText)
        parts.append(AttachmentSymbol.spokenText(configuration.attachmentSymbols))
        parts += [configuration.reactionGlow?.accessibilityText].compactMap(\.self)
        textAccessibilityElement.accessibilityLabel = parts.filter { !$0.isEmpty }.joinedAsTextList
        // 本文を切っているかは並べるまで分からないので、並べたあとに変わったら作り直す（`layoutContents`）。
        accessibilityReflectsTruncation = bodyView.isBodyTruncated
        textAccessibilityElement.accessibilityCustomActions = bodyView.spoilerAccessibilityActions() + [bodyView.readMoreAccessibilityAction()].compactMap(\.self) + bodyView.linkAccessibilityActions()
            + profileAccessibilityActions(for: configuration)
        // 枠はlayoutSubviewsで決める。大きさの変わらない再描画（絵文字の画像が届いたときなど）では並べ直しが起きないため、枠を空にせず、並べ直しを頼む。
        // 空にすると、次に並べ直すまで、VoiceOverで指でなぞってもこの行に止まらない。
        setNeedsLayout()
        // 「テキストを選択」で本文を選んでいる間は、選べるテキストビューを本文の要素の後ろに置き、読み上げでも選べるようにする。
        accessibilityElements = [textAccessibilityElement] + [bodyView.selectionTextView].compactMap(\.self) + (bodyView.poll?.accessibilityParts ?? []) + [bodyView.mediaGrid, bodyView.linkCard, bodyView.embed, bodyView.reactions, bodyView.filterNote].compactMap(\.self)
            + (bodyView.actionBar?.shownButtons ?? [])
    }

    private lazy var textAccessibilityElement = UIAccessibilityElement(accessibilityContainer: self)
    /// 読み上げの要素を作ったときに、本文を切っていたか。
    private var accessibilityReflectsTruncation = false

    /// アイコンと前置きのタップで開くプロフィールを、VoiceOverでは操作として開く。
    private func profileAccessibilityActions(for configuration: PostContentConfiguration) -> [UIAccessibilityCustomAction] {
        var actions: [UIAccessibilityCustomAction] = []
        if configuration.onOpenAccount != nil {
            actions.append(UIAccessibilityCustomAction(name: PostTexts.openProfile(name: configuration.authorName)) { [weak self] _ in
                self?.openAccount()
                return true
            })
        }
        if let context = configuration.context, context.opensAccount, let name = context.accountName, configuration.onOpenContextAccount != nil {
            actions.append(UIAccessibilityCustomAction(name: PostTexts.openProfile(name: name)) { [weak self] _ in
                self?.openContextAccount()
                return true
            })
        }
        return actions
    }

    /// アクションバーの上下の、何も受けない空きを選択されたら、その列のボタンが受ける。部品が受ける場所は部品に渡す。
    @objc private func bodyTapped(_ recognizer: UITapGestureRecognizer) {
        current.onTapBody?()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        guard hit === self || hit === bodyView else { return hit }
        return bodyView.actionBar?.button(at: point, in: self, with: event) ?? hit
    }

    override func layoutSubviews() {
        FrameWork.measure("PostContentView.layoutSubviews") { layoutContents() }
    }

    private func layoutContents() {
        super.layoutSubviews()
        placeParts()
        reactionGlowView.layout(in: bounds, bottomMargin: current.metrics.margins.bottom)
        layoutReplyLines()
        bodyView.layoutIfNeeded()
        if let bar = bodyView.actionBar, let frame = placedFrames[.actionBar] {
            bar.hitSpace = Self.hitSpace(around: frame, among: placedFrames.filter { $0.key != .actionBar }.map(\.value), in: bounds)
        }
        if bodyView.isBodyTruncated != accessibilityReflectsTruncation {
            updateAccessibility(for: current)
        }
        let bodyTextFrame = bodyView.convert(bodyView.textFrame, to: self)
        let textFrame = ([contextLabel, visibilityLabel, editedLabel, timeLabel] + nameLabels).filter { !$0.isHidden }.map(\.frame).reduce(bodyTextFrame) { $0.union($1) }
        textAccessibilityElement.accessibilityFrameInContainerSpace = textFrame.union(avatarFrame)
    }

    /// アクションバーの枠`bar`の上と下で、ほかの部品の枠`others`に届くまでの空き。上や下に重なる部品がなければ、行の端までにする。
    /// 押せる範囲をほかの部品に重ねると、リンクのない本文のように何も受けない部品を押したときにボタンが受けてしまうため、置いた枠から求める。
    static func hitSpace(around bar: CGRect, among others: [CGRect], in bounds: CGRect) -> PostActionBarButtonView.HitSpace {
        let overlapping = others.filter { $0.maxX > bar.minX && $0.minX < bar.maxX }
        let aboveEdge = overlapping.filter { $0.midY < bar.midY }.map(\.maxY).max() ?? bounds.minY
        let belowEdge = overlapping.filter { $0.midY > bar.midY }.map(\.minY).min() ?? bounds.maxY
        return .init(above: max(bar.minY - aboveEdge, 0), below: max(belowEdge - bar.maxY, 0))
    }

    /// 線はアイコンの見えている部分の中心の縦に、行の上端からアイコンの上まで、アイコンの下から行の下端まで引く。アイコンとのあいだは少し空ける。
    /// レイアウトで切ったアイコンの中心を通すと、切った外に置いた本文に重なるため、見えている部分で決める。
    private func layoutReplyLines() {
        let metrics = current.metrics
        let avatar = avatarVisibleFrame
        let x = avatar.midX - metrics.replyLineWidth / 2
        let aboveBottom = max(avatar.minY - metrics.replyLineGap, 0)
        replyLineAbove.frame = CGRect(x: x, y: 0, width: metrics.replyLineWidth, height: aboveBottom)
        let belowTop = min(avatar.maxY + metrics.replyLineGap, bounds.maxY)
        replyLineBelow.frame = CGRect(x: x, y: belowTop, width: metrics.replyLineWidth, height: bounds.maxY - belowTop)
        for line in [replyLineAbove, replyLineBelow] {
            line.layer.cornerRadius = metrics.replyLineWidth / 2
        }
    }
}

extension PostContentView: UIGestureRecognizerDelegate {
    /// 本文のタップは、本文の文字の上で、リンクや部品の上でないタッチだけで受ける。受けたタップはほかのタッチを取り消すので、決める前に外す。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === bodyTap else { return true }
        let view = touch.view
        guard view === self || view === bodyView else { return false }
        return bodyView.isBodyTextOutsideLinks(at: touch.location(in: self), in: self)
    }
}

extension PostContentView: ReactionGlowHosting {
    var isShowingReactionGlow: Bool { reactionGlowView.isShowing }
    func setReactionGlowSeparator(leading: CGFloat?) { reactionGlowView.setSeparator(leading: leading) }
    var reactionGlowSeparatorFrame: CGRect? { reactionGlowView.separatorLineFrame }
}

// MARK: - 測って置く

extension PostContentView {
    private var displayScale: CGFloat {
        traitCollection.displayScale > 0 ? traitCollection.displayScale : 1
    }

    /// 行の幅`width`で並べた結果。部品の枠は、行の左右と上の余白の内側を原点にする。
    private func layoutResult(width: CGFloat) -> StackLayoutResult<PostLayoutPart>? {
        if let cachedLayout, cachedLayout.width == width { return cachedLayout.result }
        let margins = current.metrics.margins
        let result = StackLayout.layout(layoutNode, width: max(width - margins.leading - margins.trailing, 0)) { [self] part, width in
            measure(part, width: width)
        }
        cachedLayout = (width, result)
        return result
    }

    /// 幅`width`の行の高さ。上の余白は中身の見た目の上端（名前の字面など）から取るので、ラベルの枠はその分だけ余白にはみ出す。
    func fittingHeight(width: CGFloat) -> CGFloat {
        let margins = current.metrics.margins
        let measure = layoutResult(width: width)?.measure
        let content = (measure?.size.height ?? 0) - (measure?.visualTop ?? 0)
        let scale = displayScale
        return ((margins.top + content + margins.bottom) * scale).rounded() / scale
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: fittingHeight(width: size.width))
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority, verticalFittingPriority: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: fittingHeight(width: targetSize.width))
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize) -> CGSize {
        CGSize(width: targetSize.width, height: fittingHeight(width: targetSize.width))
    }

    private func measure(_ part: PostLayoutPart, width: CGFloat) -> StackLayoutMeasure? {
        let metrics = current.metrics
        switch part {
        case .contextSymbol:
            return measureContextSymbol()
        case .boosterAvatar:
            return measureBoosterAvatar()
        case .contextText:
            return measureContextText()
        case .avatar:
            guard current.avatar != nil else { return nil }
            return StackLayoutMeasure(size: CGSize(width: metrics.avatarSize, height: metrics.avatarSize))
        case .name, .handle:
            let label = nameLabels[part == .name ? 0 : 1]
            guard !label.isHidden, let text = label.attributedText else { return nil }
            return Self.measureName(label, text: text, width: width)
        case .time: return Self.measureTimeLabel(timeLabel, font: metrics.timeFont, width: width)
        case .visibility: return Self.measureTimeLabel(visibilityLabel, font: metrics.visibilityFont, width: width)
        case .edited: return Self.measureTimeLabel(editedLabel, font: metrics.editedFont, width: width)
        case .spoilerText:
            return measureSpoilerText(width: width)
        case .attachmentSymbols:
            return Self.measureTimeLabel(attachmentSymbolsLabel, font: metrics.attachmentSymbolsFont, width: width)
        case .filterWarning, .spoiler, .body, .poll, .media, .linkCard, .quote, .reactions, .filterNote, .actionBar:
            return bodyView.measure(part, width: width)
        }
    }

    /// 名前とハンドル。1行で、入りきらなければ行末をぼかす。見た目の上端は、先頭の文字の字面の上端にする。アイコンは名前の部品の上端に揃える。
    private static func measureName(_ label: FadingLabel, text: NSAttributedString, width: CGFloat) -> StackLayoutMeasure {
        let size = label.intrinsicContentSize
        let baselines = label.textKitBaselines(width: max(size.width, 1))
        let height = size.height
        return StackLayoutMeasure(
            size: CGSize(width: size.width, height: height),
            visualTop: baselines.first - GlyphMetrics.textTopInset(of: text),
            visualBottom: baselines.lastFromBottom - max(GlyphMetrics.textBottomInset(of: text), pointSize(of: text) * GlyphMetrics.emBoxDescent),
            firstBaseline: baselines.first
        )
    }

    /// 注意書きの文字。1行で描くときは名前と同じく中身の幅で測り、はみ出させる。折り返すときは本文と同じく渡された幅で測る。
    private func measureSpoilerText(width: CGFloat) -> StackLayoutMeasure? {
        guard let text = current.spoilerText, text.length > 0 else { return nil }
        if current.spoilerTextIsSingleLine {
            return Self.measureName(spoilerTextLabel, text: text, width: width)
        }
        let height = spoilerTextWrappingLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let baselines = spoilerTextWrappingLabel.textKitBaselines(width: max(width, 1))
        return StackLayoutMeasure(
            size: CGSize(width: width, height: height),
            visualTop: baselines.first - GlyphMetrics.textTopInset(of: text),
            visualBottom: baselines.lastFromBottom - max(GlyphMetrics.textBottomInset(of: text), Self.pointSize(of: text) * GlyphMetrics.emBoxDescent),
            firstBaseline: baselines.first
        )
    }

    /// 添付の記号を、時刻の文字の大きさと色で並べる。並べるものがなければnil。
    private static func attachmentSymbolsText(_ symbols: [AttachmentSymbol], font: UIFont) -> NSAttributedString? {
        guard !symbols.isEmpty else { return nil }
        let configuration = UIImage.SymbolConfiguration(font: font, scale: .small)
        let text = NSMutableAttributedString()
        for (index, symbol) in symbols.enumerated() {
            guard let image = UIImage(systemName: symbol.symbolName, withConfiguration: configuration) else { continue }
            if index > 0 { text.append(NSAttributedString(string: " ")) }
            text.append(NSAttributedString(attachment: NSTextAttachment(image: image)))
        }
        text.addAttributes([.font: font, .foregroundColor: UIColor.secondaryLabel], range: NSRange(location: 0, length: text.length))
        return text
    }

    /// 時刻、公開範囲の記号、“*”。どれも時刻の文字で描く1行。
    private static func measureTimeLabel(_ label: UILabel, font: UIFont, width: CGFloat) -> StackLayoutMeasure? {
        guard !label.isHidden, (label.attributedText?.length ?? 0) > 0 else { return nil }
        let size = label.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        let baseline = font.ascender
        return StackLayoutMeasure(
            size: CGSize(width: size.width, height: size.height),
            visualTop: baseline - font.pointSize * GlyphMetrics.emBoxAscent,
            visualBottom: size.height - baseline - font.pointSize * GlyphMetrics.emBoxDescent,
            firstBaseline: baseline
        )
    }

    /// 前置きの文字の、ラベルの高さと、上端からベースラインまで。記号とブーストした人のアイコンを、文字に揃えるのに使う。
    private func contextTextMetrics() -> (height: CGFloat, baseline: CGFloat) {
        let height = contextLabel.intrinsicContentSize.height
        return (height, contextLabel.textKitBaselines(width: max(contextLabel.intrinsicContentSize.width, 1)).first)
    }

    /// 前置きの部品の、上端からベースラインまで。出す部品だけを返す。
    /// 通知の種類の記号は、文字のベースラインに乗せ、はみ出す分を上に出す。ブーストや返信の記号とブーストした人のアイコンは、文字の上下の中央に置く。
    private func contextBaselines() -> (symbol: CGFloat?, avatar: CGFloat?, text: CGFloat) {
        let text = contextTextMetrics()
        let symbol = contextIcon.image.flatMap { image in layoutNode.contains(.contextSymbol) ? image : nil }.map { image in
            current.context?.notificationSymbolFont != nil
                ? image.size.height - Self.baselineToAlignmentBottom(of: image) - image.alignmentRectInsets.bottom
                : text.baseline - text.height / 2 + image.size.height / 2
        }
        let avatar = current.context?.avatar == nil ? nil : text.baseline - text.height / 2 + current.metrics.boosterAvatarSize / 2
        return (symbol, avatar, text.baseline)
    }

    /// 前置きの部品の、上端の基準。横並びはベースラインで揃え、最初の子の上端の基準を並びの上端にするので、記号と、ブーストした人のアイコンと、文字のうち、いちばん上に出る上端を基準にする。
    /// 部品に分ける前の、前置きの高さを、文字とアイコンと記号の高いほうで取っていたのと同じにするため。
    private func contextAlignmentTop(baseline: CGFloat) -> CGFloat {
        let baselines = contextBaselines()
        return baseline - max(baselines.text, baselines.symbol ?? 0, baselines.avatar ?? 0)
    }

    /// 前置きの文字。中身の幅で測り、はみ出させる。上下の端は、字面ではなくラベルの枠にする。前置きを部品に分ける前と、行の上の余白と名前の行とのあいだを変えないため。
    private func measureContextText() -> StackLayoutMeasure? {
        guard current.context != nil else { return nil }
        let metrics = contextTextMetrics()
        return StackLayoutMeasure(size: CGSize(width: ceil(contextLabel.intrinsicContentSize.width), height: metrics.height), firstBaseline: metrics.baseline, alignmentTop: contextAlignmentTop(baseline: metrics.baseline))
    }

    /// 前置きの記号。横並びはベースラインで揃えるので、置きたい位置からベースラインを求めて返す。
    private func measureContextSymbol() -> StackLayoutMeasure? {
        guard current.context != nil, let image = contextIcon.image, let baseline = contextBaselines().symbol else { return nil }
        return StackLayoutMeasure(size: image.size, firstBaseline: baseline, alignmentTop: contextAlignmentTop(baseline: baseline))
    }

    /// ブーストした人のアイコン。
    private func measureBoosterAvatar() -> StackLayoutMeasure? {
        guard let baseline = contextBaselines().avatar else { return nil }
        let side = current.metrics.boosterAvatarSize
        return StackLayoutMeasure(size: CGSize(width: side, height: side), firstBaseline: baseline, alignmentTop: contextAlignmentTop(baseline: baseline))
    }

    /// 見本のガイド線（docs/appearance.mdの「ガイド線」）。行の座標で返す。位置を付けたレイアウトで組んだ見本の行のほかでは空。
    /// 引用の囲みの中の、見本のガイド線。行の座標で返す。
    var quoteLayoutGuides: [AppearanceGuide] {
        bodyView.quoteLayoutGuides(in: self)
    }

    var stackLayoutGuides: [AppearanceGuide] {
        guard let result = layoutResult(width: bounds.width), !result.guides.isEmpty else { return [] }
        let margins = current.metrics.margins
        return result.guides.map { $0.namingParts().offsetBy(dx: margins.leading, dy: margins.top - result.measure.visualTop) }
    }

    /// 並べた結果を、部品の枠にする。
    private func placeParts() {
        let margins = current.metrics.margins
        let scale = displayScale
        let result = layoutResult(width: bounds.width)
        let top = margins.top - (result?.measure.visualTop ?? 0)
        let frames = (result?.frames ?? [:]).mapValues { $0.offsetBy(dx: margins.leading, dy: top) }
        placedFrames = frames
        func aligned(_ rect: CGRect) -> CGRect { rect.pixelAligned(scale: scale) }
        // はみ出しの見せ方を、部品のビューの座標にする。
        func overflow(of part: PostLayoutPart, in frame: CGRect) -> StackLayoutOverflow? {
            result?.overflows[part]?.offsetBy(dx: margins.leading - frame.minX, dy: top - frame.minY)
        }
        avatarView.isHidden = frames[.avatar] == nil
        avatarOverflowView.isHidden = avatarView.isHidden
        if let frame = frames[.avatar] {
            avatarFrame = aligned(frame)
            avatarOverflowView.frame = avatarFrame
            avatarView.frame = avatarOverflowView.bounds
            let shown = overflow(of: .avatar, in: avatarFrame)
            LayoutOverflowMask.apply(shown, to: avatarOverflowView.layer, using: avatarOverflowMask)
            avatarOverflowView.visibleBounds = shown?.visible
            avatarVisibleFrame = shown.map { $0.visible.offsetBy(dx: avatarFrame.minX, dy: avatarFrame.minY).intersection(avatarFrame) } ?? avatarFrame
        }
        contextIcon.isHidden = frames[.contextSymbol] == nil
        contextAvatarView.isHidden = frames[.boosterAvatar] == nil
        contextAvatarOverflowView.isHidden = contextAvatarView.isHidden
        contextLabel.isHidden = frames[.contextText] == nil
        if let frame = frames[.contextSymbol] {
            contextIcon.frame = aligned(frame)
            LayoutOverflowMask.apply(overflow(of: .contextSymbol, in: contextIcon.frame), to: contextIcon.layer, using: contextIconOverflowMask)
        }
        if let frame = frames[.boosterAvatar] {
            contextAvatarOverflowView.frame = aligned(frame)
            contextAvatarView.frame = contextAvatarOverflowView.bounds
            let shown = overflow(of: .boosterAvatar, in: contextAvatarOverflowView.frame)
            LayoutOverflowMask.apply(shown, to: contextAvatarOverflowView.layer, using: contextAvatarOverflowMask)
            contextAvatarOverflowView.visibleBounds = shown?.visible
        }
        if let frame = frames[.contextText] {
            contextLabel.frame = aligned(frame)
            contextLabel.layoutOverflow = overflow(of: .contextText, in: contextLabel.frame)
        }
        for (part, view) in [(PostLayoutPart.name, nameLabels[0]), (.handle, nameLabels[1]), (.visibility, visibilityLabel), (.edited, editedLabel), (.time, timeLabel), (.attachmentSymbols, attachmentSymbolsLabel)] as [(PostLayoutPart, UIView)] {
            if let frame = frames[part] {
                view.frame = aligned(frame)
            }
        }
        if frames[.attachmentSymbols] == nil {
            attachmentSymbolsLabel.isHidden = true
        }
        LayoutOverflowMask.apply(frames[.attachmentSymbols].flatMap { overflow(of: .attachmentSymbols, in: aligned($0)) }, to: attachmentSymbolsLabel.layer, using: attachmentSymbolsOverflowMask)
        let spoilerFrame = frames[.spoilerText].map(aligned)
        spoilerTextLabel.isHidden = spoilerFrame == nil || !current.spoilerTextIsSingleLine
        spoilerTextWrappingLabel.isHidden = spoilerFrame == nil || current.spoilerTextIsSingleLine
        if let spoilerFrame {
            if current.spoilerTextIsSingleLine {
                spoilerTextLabel.frame = spoilerFrame
                spoilerTextLabel.layoutOverflow = overflow(of: .spoilerText, in: spoilerFrame)
            } else {
                spoilerTextWrappingLabel.frame = spoilerFrame
                LayoutOverflowMask.apply(overflow(of: .spoilerText, in: spoilerFrame), to: spoilerTextWrappingLabel.layer, using: spoilerTextOverflowMask)
            }
        }
        for (part, label) in [(PostLayoutPart.name, nameLabels[0]), (.handle, nameLabels[1])] {
            label.layoutOverflow = frames[part].flatMap { overflow(of: part, in: aligned($0)) }
        }
        for ((part, label), mask) in zip([(PostLayoutPart.visibility, visibilityLabel), (.time, timeLabel), (.edited, editedLabel)], timeOverflowMasks) {
            LayoutOverflowMask.apply(frames[part].flatMap { overflow(of: part, in: aligned($0)) }, to: label.layer, using: mask)
        }
        bodyView.frame = bounds
        bodyView.place(frames.filter { PostBodyView.ownedParts.contains($0.key) }, bodyOverflow: frames[.body].flatMap { overflow(of: .body, in: aligned($0)) })
    }
}
