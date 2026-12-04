import SciaCore
import TextKit2Label
import UIKit

/// 投稿のセルの中身。左にアバター、右に名前の行、本文、添付ファイルのサムネイルを並べる。
/// ブーストや固定された投稿、返信なら、投稿のコンテキストに、そのことを出す。
/// 返信と返信先が隣り合う行では、アバター同士を縦の線でつなぐ。
///
/// 名前の行の右端に時刻を配置するため、`UIListContentConfiguration`のテキスト領域を使わずに組む。
struct PostContentConfiguration: UIContentConfiguration {
    /// 投稿のコンテキスト。左のアバターの列の右端にアイコンを置き、本文の列に、あればアバターと文字を並べる。
    struct Context {
        let symbolName: String
        /// 通知では種類ごとの色で描く。
        var symbolColor: UIColor = .secondaryLabel
        /// 通知の種類を示すアイコンの大きさを決める文字。通知の種類を示すアイコンでなければnil。
        /// 通知のアイコンは、誰が何をしたかの行を主役にする通知のアイコンと縦に並ぶため、その行の文字で描き、文字の1行目のベースラインに乗せる。
        /// ブーストや固定のアイコンは、小さい文字の補足の行に釣り合うよう、文字より一段小さく描く。
        var notificationSymbolFont: UIFont?
        /// 投稿のコンテキストのアバター。
        let avatar: AvatarView.Content?
        let text: NSAttributedString
        /// `text`のうち、名前の後ろに添える部分（ハンドルなど）。「外観」の「投稿」のプレビューで、名前の部分と分けて場所を示すのに使う。
        var secondaryRange: NSRange?
        let accessibilityText: String
        /// 選択すると開くプロフィールの人の名前。VoiceOverの、プロフィールを開く操作の名前に使う。人を指さない行ではnil。
        var accountName: String?
        /// 選択すると`onOpenContextAccount`を呼ぶ。返信のラベルは選択できる表示にせず、選択を行に渡してスレッドを開かせるため、受けない。
        var opensAccount = true
    }

    var context: Context?
    /// 隣の行とアバター同士を線でつなぐか。
    var replyConnection = ReplyConnection()
    /// 返信をつなぐ線を描く。描かなくても、つながりは区切り線の有無などに使う。
    var showsReplyLines = true
    /// 名前の行の右端に時刻を出す。出さなくても、読み上げでは読む。公開範囲のアイコンと編集済みの「*」は、時刻を出さなくても出す。
    var showsTime = true
    /// 名前の行を出す。出さなくても、読み上げでは名前と時刻を読む。
    var showsNameRow = true
    /// 出さない設定で出していない部品の場所。「外観」の「投稿」のプレビューで、部品があった位置を示すのに使う。
    var hiddenSlots: [AppearancePreviewPart] = []
    /// 名前の行に2つ並べるとき、2つ目を2段目に置く。時刻は1段目の右端に残す。
    var stacksNameParts = false
    /// アバターと名前の段を見出しにし、その下から本文やメディアを行の幅いっぱいに置く。
    var wrapsBelowAvatar = false
    /// ブーストされた投稿。「外観」の「投稿」のプレビューで、ブーストした人の行を探すのに使う。
    var isBoost = false
    /// 返信。返信のラベルを出さない設定でもtrueにする。「外観」の「投稿」のプレビューで、ラベルの場所を探すのに使う。
    var isReply = false
    /// リンクカードを出さない設定で、出すはずだったリンクカードを出していない。「外観」の「投稿」のプレビューで、カードの場所を示すのに使う。
    var hasHiddenLinkCard = false
    /// アバターを出さなければnil。大きさと文字の列とのあいだは、`metrics`で0にする。
    var avatar: AvatarView.Content?
    /// 名前とハンドルの部品。名前は目立たせ、ハンドルは控えめに描く。レイアウトに置いていなければnil。
    var name: NSAttributedString?
    var handle: NSAttributedString?
    /// 出している名前とハンドル。名前、ハンドルの順。
    var nameParts: [NSAttributedString] {
        [name, handle].compactMap(\.self)
    }
    /// 部品の並べ方。プリセットのレイアウトを、段の長さで長さにしたもの（docs/post-layout.md）。
    private static let defaultLayoutNode = PostLayout.standard.stackNode { CGFloat($0.value()) }
    var layoutNode: StackLayoutNode<PostLayoutPart> = defaultLayoutNode
    var nameLayouts: TextLayoutCache?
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
    /// 公開以外なら、時刻と編集済みのアイコンの前に、投稿欄で選ぶときと同じアイコンを付ける。
    var visibility = VisibilityOption(.public)
    /// 公開範囲のアイコンと、編集済みのアイコンを出すか。出さなくても、読み上げでは読む。
    var showsVisibilitySymbol = true
    /// glitch-socとHometownのローカル限定の投稿か。公開範囲のアイコンの後ろに、ローカル限定のアイコンを付ける（docs/custom-visibility.md）。
    var isLocalOnly = false
    /// ローカル限定のアイコンを出すか。公開範囲のアイコンを置いていれば、公開範囲ごとのスイッチによらず出す。
    var showsLocalOnlySymbol = false
    var showsEditedMark = true
    /// 編集済みのアイコン。何を選んでも、読み上げでは「編集済み」と読む。
    var editedMark: EditedMark = .text("*")
    var timeStyle: StatusTimeStyle
    var body: NSAttributedString
    /// 本文の先頭と末尾に置いたインラインの子。描くときに、行の中身から子の文字を作って本文につなぐ（docs/text-container.mdの「インラインの子」）。
    var bodyInline: InlineItem<PostLayoutPart>?
    /// 本文のほかの文字のコンテナ（名前、時刻、投稿のコンテキストの文字など）に置いたインラインの子。中身のある子を持つものだけを入れる。
    var textInlines: [PostLayoutPart: InlineItem<PostLayoutPart>] = [:]
    /// 折り返して描く、本文と注意書きの文字のほかの文字のコンテナ（docs/text-container.mdの「文字のコンテナ」）。
    var wrappingTextParts: Set<PostLayoutPart> = []
    /// 本文のほかの文字のコンテナを切る行数。切らない部品は入れない。
    var textTruncations: [PostLayoutPart: BodyTruncation] = [:]
    /// 本文のほかの文字のコンテナの、切った最後の行の末尾の扱い。
    var textEndings: [PostLayoutPart: LayoutTextEnding] = [:]
    /// 本文のほかの文字のコンテナを「ぼかす」で切ったときの、最後の行の文字の末尾を薄くする幅。
    var textFadeWidths: [PostLayoutPart: CGFloat] = [:]
    /// 最大文字数で切る文字のコンテナの決まり（docs/text-container.mdの「文字のコンテナ」）。切らない部品は入れない。スレッドの画面で開いている投稿と、注意書きのある投稿では空。
    var characterLimits: [PostLayoutPart: LayoutLineLimit] = [:]
    /// 本文のほかの文字のコンテナの「続きを読む」がタップされたときに、部品を渡して呼ぶ。広げた状態を持つのは置く側。
    var onExpandText: ((PostLayoutPart) -> Void)?
    /// インラインの子として、ほかの文字のコンテナの中に描く部品。
    var inlineParts: Set<PostLayoutPart> {
        Set((bodyInline?.parts ?? []) + textInlines.values.flatMap(\.parts))
    }
    /// インラインの子として置く、自動翻訳のマークの空き。訳文でも訳を待っている本文でもなければnil。
    var translationMarkPiece: NSAttributedString?
    /// `body`を先に並べた結果。先に並べていなければnil。
    var preparedBodyLayout: PreparedTextLayout?
    /// 長い本文を切って「続きを読む」を出す行数。nilなら切らない。
    var bodyTruncation: BodyTruncation?
    /// 切った本文の最後の行の末尾の扱い。「続きを読む」のときだけ、その場で広げられる。
    var truncationEnding = LayoutTextEnding.readMore
    /// 本文を「ぼかす」で切ったときの、最後の行の文字の末尾を薄くする幅。
    var truncationFadeWidth = CGFloat(LayoutOverflow.defaultFadeWidth)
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
    /// 部品「添付のアイコン」に並べるアイコン。置いていないか、並べるものがなければ空。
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
    /// アニメーションするカスタム絵文字を動かす部品（`PostRowAppearance.animatedEmojiParts`）。
    var animatedEmojiParts: Set<PostLayoutPart> = []

    /// `part`の部品のラベルに渡すストア。動かさない部品ではnil。
    func emojiImages(for part: PostLayoutPart) -> EmojiImageStore<UIImage>? {
        animatedEmojiParts.contains(part) ? emojiImages : nil
    }
    /// サムネイルがタップされたときに、何番目の添付ファイルかと、並べているビューを渡して呼ぶ。
    var onSelectMedia: ((Int, MediaGridView) -> Void)?
    /// 添付ファイルか、リンクカードの画像の、閲覧注意のぼかしが選択されたときに呼ぶ。ぼかしを外すのは置く側で、適用し直すまで表示は変わらない。
    var onRevealMedia: (() -> Void)?
    /// 注意書きかフィルターの警告が選択されたときに、選択したボックスの種類を渡して呼ぶ。
    var onToggleSpoiler: ((PostBodyContent.Spoiler.Kind) -> Void)?
    /// 本文が編集で変わったら、変わらない文字を前の位置から動かす。タイムラインが、行の高さの変化を下の行ごと動かして再描画するときだけtrueにする。
    /// 行を動かさずに替えるときに文字だけを動かすと、行は一度に伸び縮みするのに中身が遅れて動き、空きが見える。
    var animatesTextEdit = false
    /// 切った本文の「続きを読む」が選択されたときに呼ぶ。広げた状態を持つのは置く側で、適用し直すまで表示は変わらない。
    var onExpandBody: (() -> Void)?
    /// 本文のリンクでないところがタップされたときに呼ぶ。「外観」の「投稿」の見本で、広げた本文を切った長さに戻すのに使う。
    var onTapBody: (() -> Void)?
    /// アバターがタップされたときに呼ぶ。投稿した人のプロフィールを開く。
    var onOpenAccount: (() -> Void)?
    /// 投稿と通知のコンテキストがタップされたときに呼ぶ。ブーストした人や、通知のもとになる操作をした人のプロフィールを開く。
    var onOpenContextAccount: (() -> Void)?
    /// アバターのタップと長押し。渡すと、タップは`onOpenAccount`の代わりにこれで行い、長押しではその人のユーザーのメニューか、選んだ操作を行う。
    /// 決まりはdocs/object-actions.mdにある。読み上げの操作は、`onOpenAccount`のまま。
    var authorTarget: (any ObjectActionTarget)?
    /// 投稿のコンテキストのタップと長押し。`authorTarget`と同じ。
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

    /// サイズとフォント。
    struct Metrics {
        var margins: NSDirectionalEdgeInsets
        var avatarSize: CGFloat
        var contextAvatarSize: CGFloat
        /// アバターの列と、文字の列のあいだ。
        var avatarSpacing: CGFloat
        /// 返信をつなぐ線の太さ。
        var replyLineWidth: CGFloat
        /// 返信をつなぐ線と、アバターのあいだの間隔。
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
        /// アクションバーの数の文字。
        var actionBarCountFont: UIFont
        /// 投稿のコンテキストの文字。
        var contextFont: UIFont
        var contextSymbolFont: UIFont
        var visibilityFont: UIFont
        var editedFont: UIFont
        var attachmentSymbolsFont: UIFont
        /// 時刻の前の公開範囲のアイコンと、時刻の間隔。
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

    /// 時刻の前に、編集済みのアイコンを付ける。空の文字を選んでいれば、部品を消したのと同じく付けない。
    var showsEditedMarkInTime: Bool {
        isEdited && showsEditedMark && !editedMark.isEmpty
    }

    /// 時刻のラベルに描くものがある。時刻、公開範囲のアイコン、編集済みの「*」のどれか。
    var showsTimeLabel: Bool {
        showsTime || !visibilitySymbolNames.isEmpty || showsEditedMarkInTime
    }

    /// 時刻の前に付ける公開範囲のアイコンと、ローカル限定のアイコン。公開なら公開範囲のアイコンは出さない。
    var visibilitySymbolNames: [String] {
        [showsVisibilitySymbol ? visibility.symbolName : nil, showsLocalOnlySymbol && isLocalOnly ? VisibilityOption.localOnlySymbolName : nil].compactMap(\.self)
    }

    /// 読み上げる時刻。アイコンは読まず、言葉にする。
    func timeAccessibilityText(now: Date) -> String {
        PostTexts.timeAccessibilityText(
            StatusTimestamp.accessibilityText(for: createdAt, now: now, style: timeStyle),
            isEdited: isEdited,
            isTranslated: isTranslated,
            isTranslating: isTranslating,
            visibility: visibility,
            isLocalOnly: isLocalOnly
        )
    }
}

final class PostContentView: UIView, UIContentView {
    /// 今の日付。テストでは決まった日付に差し替える。
    var now: () -> Date = AppDependencies.now

    private let avatarView: AvatarView
    /// アバターにかぶせ、レイアウトでコンテナの枠からはみ出した分を、コンテナの扱いで切るかぼかす。アバターと同じ枠に置く。
    /// アバターのレイヤーのマスクは、閲覧者から隠すときと、行の高さが変わるときのアニメーションで使うため、アバターには直接かけない。
    private let avatarOverflowView = LayoutOverflowView()
    private let avatarOverflowMask = CAGradientLayer()
    /// アバターを配置したフレーム。中身のビューの座標系で表す。アバターのビューは`avatarOverflowView`の中にあるので、その`frame`ではなくこれを読む。
    private var avatarFrame: CGRect = .zero
    /// アバターの見えている部分。コンテナの枠からはみ出して切るかぼかしたときは、そのコンテナの端まで。
    private var avatarVisibleFrame: CGRect = .zero
    /// 投稿のコンテキストのアバターにかぶせ、はみ出した分を切るかぼかす。アバターのレイヤーのマスクはほかの処理で使うため。
    private let contextAvatarOverflowView = LayoutOverflowView()
    private let contextAvatarOverflowMask = CAGradientLayer()
    private let contextIconOverflowMask = CAGradientLayer()
    /// 時刻、公開範囲のアイコン、“*”のはみ出しのマスク。
    private let timeOverflowMasks = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private let contextIcon = UIImageView()
    /// 本文のほかの場所（箱として置いたときと、本文のほかの文字のコンテナの中）に置いた、自動翻訳のマーク。本文の中に置いたマークは本文のビューが描く。
    private let translationMarkView = TranslationMarkView()
    private let contextAvatarView: AvatarView
    private let contextLabel = FadingLabel()
    /// 注意書きの文字。1行で描くときと、折り返すときで、ラベルを分ける。1行のラベルは段落スタイルを行末で切り詰める形に書き換えるため。
    private let spoilerTextLabel = FadingLabel()
    private let spoilerTextWrappingLabel = LinkLabel()
    /// 折り返して描く、名前、ハンドル、投稿のコンテキストの文字、時刻、“*”。1行で描くラベルとは別に、折り返すときだけ作る。
    private var wrappingLabels: [PostLayoutPart: (label: LinkLabel, mask: CAGradientLayer)] = [:]
    private let attachmentSymbolsLabel = UILabel()
    private let spoilerTextOverflowMask = CAGradientLayer()
    private let attachmentSymbolsOverflowMask = CAGradientLayer()
    /// アバターと投稿のコンテキストの、メニューと長押しの操作。
    private var authorInteraction: ObjectInteraction?
    private var contextInteractions: [ObjectInteraction] = []
    private let nameLabels = [FadingLabel(), FadingLabel()]
    // 最大文字数で切って「ぼかす」時刻と“*”を描けるよう、EmojiLabelにする。
    private let timeLabel = EmojiLabel()
    /// 公開範囲のアイコンと、編集済みの“*”。時刻とは別の部品として並べる（docs/post-layout.mdの「部品」）。
    private let visibilityLabel = UILabel()
    private let editedLabel = EmojiLabel()
    /// 描いている時刻の表記。アイコンを除いた文字で、書き直すかどうかを比べる。
    private var timeText = ""
    /// 読み上げの要素に入れた時刻。
    private var spokenTime = ""
    private let bodyView: PostBodyView
    /// 本文のリンクでないところのタップ（`onTapBody`）。本文のビューは当たりをこの部品に渡すので、ここで受ける。
    private lazy var bodyTap = UITapGestureRecognizer(target: self, action: #selector(bodyTapped(_:)))
    /// ほかの文字のコンテナの中に置いた投稿のコンテキストの文字のタップ。コンテキストのラベルと同じく、ブーストした人のプロフィールを開く。
    private lazy var inlineContextTap = UITapGestureRecognizer(target: self, action: #selector(inlineContextTapped(_:)))

    /// 本文を先に並べるときに使う、本文のラベルの値と幅。
    var bodyTextGeometry: BodyTextPreparer.Geometry? {
        bodyView.bodyTextGeometry
    }
    /// 最後に並べた幅と結果。幅が同じで中身が変わっていなければ、測り直さない。
    private var cachedLayout: (width: CGFloat, result: StackLayoutResult<PostLayoutPart>?)?
    /// 最後に配置した部品のフレーム。この行の座標系。
    private var placedFrames: [PostLayoutPart: CGRect] = [:]
    /// 部品の並べ方。
    private var layoutNode: StackLayoutNode<PostLayoutPart> = .part(.body)
    let reactionGlowView = ReactionGlowView()
    /// アバターから上の行へ伸ばす線と、下の行へ伸ばす線。高さに影響しないよう、制約を使わず並べるたびに枠を決める。
    private let replyLineAbove = UIView()
    private let replyLineBelow = UIView()
    private var current: PostContentConfiguration
    private var appliedTimeFont: UIFont?
    private var appliedEditedFont: UIFont?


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
        // 投稿のコンテキストを出さずに並べ、ほかの部品がどれだけ下がったかを測る。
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
        inlineContextTap.delegate = self
        addGestureRecognizer(inlineContextTap)
        bodyView.onOpenLink = { [weak self] destination in self?.current.onOpenLink?(destination) }
        bodyView.inlineBodyHosts = { [weak self] in self?.linkLabels ?? [] }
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
            let tap = UITapGestureRecognizer(target: self, action: #selector(contextTapped))
            tap.delegate = self
            view.addGestureRecognizer(tap)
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
        avatarOverflowView.addSubview(avatarView)
        contextAvatarOverflowView.addSubview(contextAvatarView)
        for label in nameLabels + [contextLabel, spoilerTextLabel] {
            label.followsLayoutOverflow = true
            // 本文をインラインの子にしたときは、本文のリンクもこのラベルの中にある。
            label.enableLinks()
        }
        for label in nameLabels + [contextLabel, spoilerTextLabel, spoilerTextWrappingLabel] as [EmojiLabel] {
            label.onTapLink = { [weak self] destination in self?.current.onOpenLink?(destination) }
        }
        spoilerTextWrappingLabel.numberOfLines = 0
        spoilerTextWrappingLabel.onExpand = { [weak self] in self?.current.onExpandText?(.spoilerText) }
        for view in [avatarOverflowView, contextIcon, contextAvatarOverflowView, contextLabel, nameLabels[0], nameLabels[1], visibilityLabel, editedLabel, timeLabel, spoilerTextLabel, spoilerTextWrappingLabel, attachmentSymbolsLabel, bodyView, translationMarkView] as [UIView] {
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
        let wasTranslating = isSameStatus && current.isTranslating
        let translationChanged = isSameStatus && current.isTranslated != configuration.isTranslated
        let embedTranslationChanged = isSameStatus && current.embed?.id == configuration.embed?.id
            && (current.embed?.translation?.isTranslated ?? false) != (configuration.embed?.translation?.isTranslated ?? false)
        current = configuration
        let metrics = configuration.metrics
        for label in nameLabels {
            label.drawsWithTextKit = configuration.nameLayouts != nil
            label.sharedLayoutCache = configuration.nameLayouts
        }

        avatarView.apply(configuration.avatar)
        // 渡したときだけ本文のタップを受ける。いつも受けると、行のタップを本文が取ってしまう。
        bodyTap.isEnabled = configuration.onTapBody != nil
        authorInteraction?.target = configuration.authorTarget
        for interaction in contextInteractions {
            interaction.target = configuration.context?.opensAccount == true ? configuration.contextTarget : nil
        }
        let context = configuration.context
        contextLabel.receivesTouchesOutsideLinks = context?.opensAccount ?? false
        contextAvatarView.isUserInteractionEnabled = context?.opensAccount ?? false
        contextAvatarView.apply(context?.avatar)
        contextLabel.emojiImages = configuration.emojiImages(for: .contextText)
        let now = now()
        setText(composedText(.contextText, own: context?.text, configuration, now: now), of: .contextText, singleLine: contextLabel, configuration)
        wrappingLabels[.contextText]?.label.receivesTouchesOutsideLinks = context?.opensAccount ?? false
        for label in linkLabels {
            label.hashtagAccount = configuration.hashtagAccount
            label.opensLinksOnTapOnly = configuration.opensLinksOnTapOnly
        }
        let symbolConfiguration = if let font = context?.notificationSymbolFont {
            UIImage.SymbolConfiguration(font: font)
        } else {
            UIImage.SymbolConfiguration(font: metrics.contextSymbolFont, scale: .small)
        }
        // ベースラインの位置を参照するため、シンボル構成を画像そのものに適用しておく。
        contextIcon.image = context.flatMap { UIImage(systemName: $0.symbolName, withConfiguration: symbolConfiguration) }
        contextIcon.tintColor = context?.symbolColor ?? .secondaryLabel

        for (index, label) in nameLabels.enumerated() {
            let part: PostLayoutPart = index == 0 ? .name : .handle
            let text = composedText(part, own: index == 0 ? configuration.name : configuration.handle, configuration, now: now)
            label.emojiImages = configuration.emojiImages(for: .name)
            setText(text, of: part, singleLine: label, configuration)
            label.isHidden = label.attributedText == nil || !configuration.showsNameRow
        }
        if appliedTimeFont != metrics.timeFont {
            timeLabel.font = metrics.timeFont
            appliedTimeFont = metrics.timeFont
        }
        if appliedEditedFont != metrics.editedFont {
            editedLabel.font = metrics.editedFont
            appliedEditedFont = metrics.editedFont
        }
        for label in [spoilerTextLabel, spoilerTextWrappingLabel] {
            label.emojiImages = configuration.emojiImages(for: .spoilerText)
        }
        let spoilerText = composedText(.spoilerText, own: configuration.spoilerText, configuration, now: now)
        spoilerTextLabel.attributedText = configuration.spoilerTextIsSingleLine ? spoilerText : nil
        spoilerTextWrappingLabel.truncationEnding = configuration.textEndings[.spoilerText] ?? .readMore
        spoilerTextWrappingLabel.truncationFadeWidth = configuration.textFadeWidths[.spoilerText] ?? CGFloat(LayoutOverflow.defaultFadeWidth)
        spoilerTextWrappingLabel.truncation = configuration.spoilerTextIsSingleLine ? nil : configuration.textTruncations[.spoilerText]
        spoilerTextWrappingLabel.setText(containingInlineBody: configuration.spoilerTextIsSingleLine ? nil : spoilerText)
        attachmentSymbolsLabel.attributedText = Self.attachmentSymbolsText(configuration.attachmentSymbols, font: metrics.attachmentSymbolsFont)
        // 測るときに隠れたラベルは測らないので、出すかは中身で決める。置かれなかったときは、並べたあとに隠す。
        attachmentSymbolsLabel.isHidden = configuration.attachmentSymbols.isEmpty
        timeText = configuration.timeText(now: now)
        setTimeLabels(configuration, now: now)
        timeLabel.isHidden = !configuration.showsTime || !configuration.showsNameRow
        visibilityLabel.attributedText = Self.visibilitySymbolText(configuration.visibilitySymbolNames, font: metrics.visibilityFont)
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
        // ほかの文字のコンテナの中に置いた本文は、その文字の中に描く。
        let bodyText = configuration.inlineParts.contains(.body) ? NSAttributedString() : composedBody(configuration, now: now)
        let bodyIsLimited = !configuration.inlineParts.contains(.body) && configuration.characterLimits[.body].flatMap(configuration.body.limitingCharacters) != nil
        bodyView.apply(PostBodyContent(
            filterWarning: configuration.filterWarning,
            spoiler: configuration.spoiler,
            text: bodyText,
            untruncatedText: bodyIsLimited ? configuration.body : nil,
            translationMarkPulses: configuration.isTranslated ? false : configuration.isTranslating ? true : nil,
            // 先に並べた結果は切る前の本文のものなので、切ったときは使わない。
            preparedLayout: bodyIsLimited ? nil : configuration.preparedBodyLayout,
            truncation: configuration.bodyTruncation,
            truncationEnding: configuration.truncationEnding,
            truncationFadeWidth: configuration.truncationFadeWidth,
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
            // ほかの文字のコンテナの中に置いた注記は、その文字の中に描く。
            filterNote: configuration.inlineParts.contains(.filterNote) ? nil : Self.limited(configuration.filterNote, .filterNote, configuration),
            untruncatedFilterNote: configuration.inlineParts.contains(.filterNote) ? nil : configuration.filterNote,
            // リンクカードと同じく、本文から少し離した補足として置く。
            filterNoteSpacing: metrics.filterNoteSpacing,
            actionBar: configuration.actionBar,
            actionBarSpacing: metrics.actionBarSpacing,
            spoilerHidesContent: configuration.spoilerHidesContent,
            isSingleLine: configuration.bodyIsSingleLine
        ))
        reactionGlowView.apply(configuration.reactionGlow)
        let placesMarkOutsideBody = configuration.translationMarkPiece != nil && (configuration.layoutNode.contains(.translationMark) || translationMarkHost != nil)
        translationMarkView.apply(
            pulses: placesMarkOutsideBody ? (configuration.isTranslated ? false : configuration.isTranslating ? true : nil) : nil,
            keepsPulse: wasTranslating
        )
        // アバターの下を空けないときは、線の通る場所に本文などが入るので、線を出さない。
        // アバターを出さないときも、つなぐアバターがないので出さない。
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

    /// 「外観」の「投稿」のプレビューで、部品の場所を示すためのフレーム。このビューの座標系で返す。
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
            .namePrimary: current.showsNameRow && !current.nameParts.isEmpty ? textExtent(of: displayedNameLabels[0]) : nil,
            .nameSecondary: textExtent(of: displayedNameLabels[1]),
            .time: timeGroupFrame.map { [$0] },
            .visibilityTime: current.visibility.visibility == .public && visibilityLabel.isHidden ? nil : timeGroupFrame.map { [$0] },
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
        if !spoilerTextLabel.isHidden {
            frames[.placedSpoilerText] = textExtent(of: spoilerTextLabel)
        } else if !spoilerTextWrappingLabel.isHidden {
            frames[.placedSpoilerText] = spoilerTextWrappingLabel.previewFrame(in: self)
        }
        // 本文の外に置いた翻訳のアイコンは、行のビューが描いている。
        if !translationMarkView.isHidden {
            frames[.translationMark] = [translationMarkView.frame]
        }
        frames.merge(reactionGlowView.previewFrames(in: self)) { $1 }
        return frames
    }

    /// ラベルの、文字のある部分のフレーム。名前の行のラベルは余った幅を受け持つので、フレームには文字のない部分が含まれる。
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

    /// 名前の行と投稿のコンテキストの、カスタム絵文字のフレーム。
    private func nameCustomEmojiFrames() -> [CGRect]? {
        let frames = shownNameLabels.flatMap { label in
            label.previewCustomEmojiFrames().map { label.convert($0, to: self) }
        }
        return frames.isEmpty ? nil : frames
    }

    /// 名前の行と投稿のコンテキストの、大きさを変えた絵文字のフレーム。
    private func nameUnicodeEmojiFrames() -> [CGRect]? {
        let frames = shownNameLabels.flatMap { label in
            label.previewUnicodeEmojiFrames().map { label.convert($0, to: self) }
        }
        return frames.isEmpty ? nil : frames
    }

    /// 出している、名前の行のラベルと投稿のコンテキストのラベル。
    private var shownNameLabels: [EmojiLabel] {
        ((current.showsNameRow ? displayedNameLabels : []) + [displayedContextLabel as? EmojiLabel ?? contextLabel]).filter { !$0.isHidden }
    }

    /// 消せる部品の場所。出ていればその部品のフレームを、消していれば部品があった位置に細いフレームを返す。消したときに、どこから消えたかを示すため。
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

    /// 時刻の前の、公開範囲のアイコンと「*」と、それぞれと時刻の間隔。アイコンや「*」を出していなければ、置く場所に細いフレームを返す。
    private func timePreviewFrames() -> AppearancePreviewFrames {
        let time = displayedTimeLabel.isHidden ? nil : displayedTimeLabel.frame
        let edited = displayedEditedLabel.isHidden ? nil : displayedEditedLabel.frame
        let visibility = visibilityLabel.isHidden ? nil : visibilityLabel.frame
        let row = nameRowFrame ?? .zero
        let start = visibility ?? edited ?? time ?? CGRect(x: row.maxX, y: row.minY, width: 0, height: row.height)
        func gap(_ left: CGRect, _ right: CGRect) -> [CGRect] {
            [CGRect(x: left.maxX, y: min(left.minY, right.minY), width: max(right.minX - left.maxX, 0), height: max(left.maxY, right.maxY) - min(left.minY, right.minY))]
        }
        var frames: AppearancePreviewFrames = [:]
        if visibility != nil || current.visibility.visibility != .public {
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

    /// 名前の行の下の中身（本文から下の部品）を配置した範囲。中身を何も出していなければ、名前の行の下の、中身を置く位置に高さ0のフレームを返す。
    private var contentRegion: CGRect {
        let frames = placedFrames.filter { PostBodyView.ownedParts.contains($0.key) }.map(\.value)
        if let union = frames.reduce(nil, { (result: CGRect?, frame) in result.map { $0.union(frame) } ?? frame }) {
            return union
        }
        let column = current.wrapsBelowAvatar ? CGRect(x: current.metrics.margins.leading, y: 0, width: bounds.width - current.metrics.margins.leading - current.metrics.margins.trailing, height: 0) : textColumn
        let top = (nameGlyphsFrame()?.first?.maxY).map { $0 + current.metrics.nameBodySpacing } ?? avatarFrame.minY
        return CGRect(x: column.minX, y: top, width: column.width, height: 0)
    }

    /// 公開範囲のアイコン、“*”、時刻を合わせたフレーム。どれも出していなければnil。
    private var timeGroupFrame: CGRect? {
        [visibilityLabel, displayedEditedLabel, displayedTimeLabel].filter { !$0.isHidden }.map(\.frame).reduce(nil) { (result: CGRect?, frame) in result.map { $0.union(frame) } ?? frame }
    }

    /// 文字の列のフレーム。行の左右の余白の内側から、置いたアバターの列とそのあいだを、アバターのある側から除いたもの。アバターのある側は、ほかの部品との位置で決める。
    private var textColumn: CGRect {
        let metrics = current.metrics
        var minX = metrics.margins.leading
        var maxX = bounds.width - metrics.margins.trailing
        if let avatar = placedFrames[.avatar] {
            // アバターのほかに置いた部品が、アバターの右にあれば、アバターは左の列にある。
            let others = placedFrames.filter { $0.key != .avatar }.map(\.value)
            if others.isEmpty || others.contains(where: { $0.minX >= avatar.maxX - 0.5 }) {
                minX = avatar.maxX + metrics.avatarSpacing
            } else {
                maxX = avatar.minX - metrics.avatarSpacing
            }
        }
        return CGRect(x: minX, y: 0, width: max(maxX - minX, 0), height: bounds.height)
    }

    /// 名前の1段目（名前、ハンドル、時刻、公開範囲のアイコン、“*”）を並べたフレーム。左右は文字の列いっぱい。名前の行を出していなければnil。
    /// 名前とハンドルを描いているラベル。折り返すときは、折り返すラベル（`wrappingLabels`）。
    private var displayedNameLabels: [EmojiLabel] {
        [displayedLabel(of: .name) as? EmojiLabel ?? nameLabels[0], displayedLabel(of: .handle) as? EmojiLabel ?? nameLabels[1]]
    }

    /// 時刻、“*”、投稿のコンテキストの文字を描いているラベル。折り返すときは、折り返すラベル。
    private var displayedTimeLabel: UILabel { displayedLabel(of: .time) ?? timeLabel }
    private var displayedEditedLabel: UILabel { displayedLabel(of: .edited) ?? editedLabel }
    private var displayedContextLabel: UILabel { displayedLabel(of: .contextText) ?? contextLabel }

    /// 部品を描いているラベル。折り返すときは折り返すラベル、そうでなければ1行で描くラベル。
    private func displayedLabel(of part: PostLayoutPart) -> UILabel? {
        if current.wrappingTextParts.contains(part), let label = wrappingLabels[part]?.label { return label }
        return singleLineLabel(of: part)
    }

    private var nameRowFrame: CGRect? {
        guard current.showsNameRow else { return nil }
        let firstLine = (current.isNameStacked ? [displayedNameLabels[0]] : displayedNameLabels) + [visibilityLabel, displayedEditedLabel, displayedTimeLabel]
        let frames = firstLine.filter { !$0.isHidden }.map(\.frame)
        guard let union = frames.reduce(nil, { (result: CGRect?, frame) in result.map { $0.union(frame) } ?? frame }) else { return nil }
        let column = textColumn
        return CGRect(x: column.minX, y: union.minY, width: column.width, height: union.height)
    }

    /// 名前の1段目と、最後の段のベースラインの位置。名前を置いていなければ、ハンドル、時刻の順に、出している部品のベースライン。
    private var nameBaselines: (first: CGFloat, last: CGFloat)? {
        guard current.showsNameRow else { return nil }
        let names = displayedNameLabels
        guard !names[0].isHidden else {
            if !names[1].isHidden, !current.isNameStacked {
                let baseline = names[1].frame.minY + names[1].textKitBaselines(width: max(names[1].bounds.width, 1)).first
                return (baseline, baseline)
            }
            guard let time = [visibilityLabel, displayedEditedLabel, displayedTimeLabel].first(where: { !$0.isHidden }) else { return nil }
            let baseline = time.frame.minY + current.metrics.timeFont.ascender
            return (baseline, baseline)
        }
        let first = names[0].frame.minY + names[0].textKitBaselines(width: max(names[0].bounds.width, 1)).first
        guard current.isNameStacked, !names[1].isHidden else { return (first, first) }
        return (first, names[1].frame.minY + names[1].textKitBaselines(width: max(names[1].bounds.width, 1)).first)
    }

    /// 名前の段の字面のフレーム。上端と下端は、ベースラインからemボックスで測る。大きくした絵文字が上や下へ伸びていれば、その端にする。並びも同じ測り方で、アバターの上端を揃え、本文やメディアとの間隔を取っている。
    /// 2段に分けていれば、1段目の上端から2段目の下端まで。
    private func nameGlyphsFrame() -> [CGRect]? {
        guard !current.nameParts.isEmpty || current.showsTimeLabel, let row = nameRowFrame, let top = nameFirstLineGlyphs()?.minY, let baselines = nameBaselines else { return nil }
        let bottom = baselines.last + Self.nameBottomInset(of: current)
        return [CGRect(x: row.minX, y: top, width: row.width, height: bottom - top)]
    }

    /// 名前の1段目の字面のフレーム。
    private func nameFirstLineGlyphs() -> CGRect? {
        guard let row = nameRowFrame, let baseline = nameBaselines?.first else { return nil }
        let top = baseline - Self.firstLineTopInset(of: current)
        return CGRect(x: row.minX, y: top, width: row.width, height: baseline + Self.firstLineBottomInset(of: current) - top)
    }

    /// 2段に分けた名前の、1段目と2段目の字面のフレームと、アバターの下を空けないときの見出しのフレーム。
    private func headerPreviewFrames() -> AppearancePreviewFrames {
        var frames: AppearancePreviewFrames = [:]
        if current.isNameStacked, let first = nameFirstLineGlyphs(), let second = displayedNameLabels[1].previewFrame(in: self)?.first {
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

    /// 投稿のコンテキストの文字を、名前の部分と添える部分に分けたフレーム。添える部分がなければ、全体を名前の部分とする。
    private func contextTextPreviewFrames() -> AppearancePreviewFrames {
        guard var line = contextLabel.previewFrame(in: self)?.first, let text = contextLabel.attributedText else { return [:] }
        // コンテナの枠からはみ出した部分は、見えている右端までにする。
        if let visible = contextLabel.layoutOverflow?.visible {
            line.size.width = min(line.width, max(visible.maxX, 0))
        }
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

    /// 折り返して描く部品`part`のラベル。初めて使うときに作る。
    private func wrappingLabel(for part: PostLayoutPart) -> LinkLabel {
        if let label = wrappingLabels[part]?.label { return label }
        let label = LinkLabel()
        label.numberOfLines = 0
        label.isHidden = true
        label.onExpand = { [weak self] in self?.current.onExpandText?(part) }
        // 本文をインラインの子にしたときは、本文のリンクもこのラベルの中にある。
        label.onTapLink = { [weak self] destination in self?.current.onOpenLink?(destination) }
        label.hashtagAccount = current.hashtagAccount
        label.opensLinksOnTapOnly = current.opensLinksOnTapOnly
        if part == .contextText {
            label.receivesTouchesOutsideLinks = current.context?.opensAccount ?? false
            let tap = UITapGestureRecognizer(target: self, action: #selector(contextTapped))
            tap.delegate = self
            label.addGestureRecognizer(tap)
            let interaction = ObjectInteraction(on: label, tapsSelf: false, lift: .none)
            interaction.target = current.context?.opensAccount == true ? current.contextTarget : nil
            contextInteractions.append(interaction)
        }
        insertSubview(label, belowSubview: bodyView)
        wrappingLabels[part] = (label, CAGradientLayer())
        return label
    }

    /// 本文のほかの文字のコンテナのラベル。本文をインラインの子にしたときは、本文のリンクもこの中にある。
    private var linkLabels: [EmojiLabel] {
        nameLabels + [contextLabel, spoilerTextLabel, spoilerTextWrappingLabel] + wrappingLabels.values.map(\.label)
    }

    /// 1行で描くラベルか、折り返して描くラベルの片方に`text`を入れ、もう片方を空にする。
    private func setText(_ text: NSAttributedString?, of part: PostLayoutPart, singleLine: UILabel, _ configuration: PostContentConfiguration) {
        guard configuration.wrappingTextParts.contains(part) else {
            singleLine.attributedText = text
            wrappingLabels[part]?.label.attributedText = nil
            return
        }
        singleLine.attributedText = nil
        let label = wrappingLabel(for: part)
        label.emojiImages = configuration.emojiImages(for: part == .handle ? .name : part)
        label.truncationEnding = configuration.textEndings[part] ?? .readMore
        label.truncationFadeWidth = configuration.textFadeWidths[part] ?? CGFloat(LayoutOverflow.defaultFadeWidth)
        label.truncation = configuration.textTruncations[part]
        label.setText(containingInlineBody: text)
    }

    /// 時刻と編集済みの“*”のラベルの文字。インラインの子を持てば、つないだ文字にする。
    private func setTimeLabels(_ configuration: PostContentConfiguration, now: Date) {
        let metrics = configuration.metrics
        let edited = Self.editedMarkText(configuration.editedMark, font: metrics.editedFont)
        let parts: [(PostLayoutPart, EmojiLabel, NSAttributedString?, UIFont)] = [
            (.time, timeLabel, Self.secondaryText(configuration.timeOnlyText(now: now), font: metrics.timeFont), metrics.timeFont),
            (.edited, editedLabel, edited, metrics.editedFont),
        ]
        for (part, label, own, font) in parts {
            if configuration.wrappingTextParts.contains(part) {
                setText(composedText(part, own: own, configuration, now: now), of: part, singleLine: label, configuration)
            } else if configuration.textInlines[part] != nil || configuration.characterLimits[part] != nil {
                label.attributedText = composedText(part, own: own, configuration, now: now, translationSymbolFont: font)
                wrappingLabels[part]?.label.attributedText = nil
            } else {
                label.attributedText = own
                wrappingLabels[part]?.label.attributedText = nil
            }
        }
    }

    /// 本文に、先頭と末尾のインラインの子をつないだ文字。子の文字は、名前の行や投稿のコンテキストのラベルと同じ書体と色で作る。
    private func composedBody(_ configuration: PostContentConfiguration, now: Date) -> NSAttributedString {
        let own = Self.limited(configuration.body, .body, configuration) ?? configuration.body
        guard let inline = configuration.bodyInline else { return own }
        return inline.composed(own: own) { Self.inlinePiece($0, of: configuration, now: now) } ?? own
    }

    /// 本文のほかの文字のコンテナ`part`の文字`own`に、インラインの子をつないだ文字。インラインの子を置いていなければ`own`のまま。
    /// - Parameter translationSymbolFont: 自動翻訳のマークを、空きではなくこの書体のアイコンの文字で描く。空きに重ねるマークの位置を読めないラベル（`UILabel`）に置くときに、そのラベルの書体を渡す。訳を待つ間もパルスしない。
    private func composedText(_ part: PostLayoutPart, own unlimited: NSAttributedString?, _ configuration: PostContentConfiguration, now: Date, translationSymbolFont: UIFont? = nil) -> NSAttributedString? {
        let own = Self.limited(unlimited, part, configuration)
        guard let inline = configuration.textInlines[part] else { return own }
        return inline.composed(own: own) { child in
            if child == .translationMark, let translationSymbolFont, configuration.translationMarkPiece != nil {
                return Self.symbolText("translate", font: translationSymbolFont)
            }
            return Self.inlinePiece(child, of: configuration, now: now)
        }
    }

    /// 自動翻訳のマークの空きを持つ、本文のほかの文字のコンテナのラベル。
    private var translationMarkHost: EmojiLabel? {
        ([contextLabel, nameLabels[0], nameLabels[1], spoilerTextLabel, spoilerTextWrappingLabel] + wrappingLabels.values.map(\.label) as [EmojiLabel]).first { $0.attributedText?.hasTranslationMark == true }
    }

    /// インラインの子として、文字のコンテナにつなぐ部品の文字。名前の行や投稿のコンテキストのラベルと同じ書体と色で作る。
    private static func inlinePiece(_ part: PostLayoutPart, of configuration: PostContentConfiguration, now: Date) -> NSAttributedString? {
        limited(unlimitedInlinePiece(part, of: configuration, now: now), part, configuration)
    }

    /// 最大文字数で切った文字（docs/text-container.mdの「文字のコンテナ」）。切らなければ`text`のまま。渡すのは部品の自分の文字だけにする。
    private static func limited(_ text: NSAttributedString?, _ part: PostLayoutPart, _ configuration: PostContentConfiguration) -> NSAttributedString? {
        guard let text, let limit = configuration.characterLimits[part] else { return text }
        return text.limitingCharacters(limit) ?? text
    }

    private static func unlimitedInlinePiece(_ part: PostLayoutPart, of configuration: PostContentConfiguration, now: Date) -> NSAttributedString? {
        let metrics = configuration.metrics
        return switch part {
        case .body: configuration.body.markingInlineBody
        case .name: configuration.name
        case .handle: configuration.handle
        case .time: secondaryText(configuration.timeOnlyText(now: now), font: metrics.timeFont)
        case .edited: configuration.showsEditedMarkInTime ? editedMarkText(configuration.editedMark, font: metrics.editedFont) : nil
        case .visibility: visibilitySymbolText(configuration.visibilitySymbolNames, font: metrics.visibilityFont)
        case .attachmentSymbols: configuration.attachmentSymbols.isEmpty ? nil : attachmentSymbolsText(configuration.attachmentSymbols, font: metrics.attachmentSymbolsFont)
        case .contextText: configuration.context?.text
        case .contextSymbol: configuration.context.flatMap { symbolText($0.symbolName, font: metrics.contextSymbolFont) }
        case .spoilerText: configuration.spoilerText
        case .translationMark: configuration.translationMarkPiece
        case .contextAvatar: configuration.context?.avatar == nil ? nil : inlineOverlayPiece(part: part.rawValue, side: metrics.contextAvatarSize, font: metrics.contextSymbolFont)
        case .filterNote: configuration.filterNote
        case .avatar, .filterWarning, .spoiler, .poll, .media, .linkCard, .quote, .reactions, .actionBar: nil
        }
    }

    /// 編集済みのアイコンの文字。アイコンは、公開範囲のアイコンと同じく、文字として描く。
    static func editedMarkText(_ mark: EditedMark, font: UIFont) -> NSAttributedString? {
        switch mark {
        case .text(let text): secondaryText(text, font: font)
        case .symbol(let name): symbolText(name, font: font)
        }
    }

    /// 時刻と、編集済みのアイコンの文字。
    private static func secondaryText(_ text: String, font: UIFont) -> NSAttributedString? {
        text.isEmpty ? nil : NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel])
    }

    /// 公開範囲のアイコンの文字。名前の行のラベルと同じく、小さいアイコンにする。
    static func visibilitySymbolText(_ names: [String], font: UIFont) -> NSAttributedString? {
        let symbols = names.compactMap { symbolText($0, font: font) }
        guard !symbols.isEmpty else { return nil }
        let text = NSMutableAttributedString()
        for (index, symbol) in symbols.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: " ", attributes: [.font: font])) }
            text.append(symbol)
        }
        return text
    }

    /// SF Symbolsのアイコンを、`font`の文字として描く文字。
    static func symbolText(_ name: String, font: UIFont) -> NSAttributedString? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small)).map { image in
            let text = NSMutableAttributedString(attachment: NSTextAttachment(image: image))
            text.addAttributes([.font: font, .foregroundColor: UIColor.secondaryLabel], range: NSRange(location: 0, length: text.length))
            return text
        }
    }

    /// 時刻の表記だけを今の時刻で書き直す。行の高さが変わったらtrueを返す。
    /// 時刻と本文を横に並べたレイアウトのように、時刻の幅でほかの部品の折り返しが変わると、行の高さも変わる。高さは呼ぶ側が行を再描画して合わせる。
    @discardableResult
    func refreshTime(now: Date) -> Bool {
        let text = current.timeText(now: now)
        var resized = false
        if timeText != text {
            let width = bounds.width
            let before = width > 0 ? fittingHeight(width: width) : nil
            timeText = text
            // 文字のコンテナの中に置いた時刻は、つないだ文字ごと再描画する。
            if current.inlineParts.contains(.time) {
                apply(current)
            } else {
                setTimeLabels(current, now: now)
                bodyView.refreshHostTextSelection()
            }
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

    /// 名前の1段目の最初の部分（既定では名前）の、ベースラインから字面の上端まで。大きくした絵文字が字面より上へ伸びていれば、その上端まで。アバターの上端をここに揃える。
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

    /// アイコンを、右の文字の行に対して縦に置く制約。
    /// 通知の種類のアイコンは文字より大きいため、中心で揃えると上下にはみ出して浮いて見える。文字のベースラインに乗せ、はみ出す分を上にだけ出す。
    /// ブーストや固定のアイコンは文字と同じくらいの大きさなので、中心で揃える。
    static func symbolVerticalConstraint(_ symbol: UIImageView, beside label: UILabel, onBaseline: Bool) -> NSLayoutConstraint {
        guard onBaseline, let image = symbol.image else {
            return symbol.centerYAnchor.constraint(equalTo: label.centerYAnchor)
        }
        return symbol.bottomAnchor.constraint(equalTo: label.firstBaselineAnchor, constant: Self.baselineToAlignmentBottom(of: image))
    }

    /// アイコン画像のベースラインから、Auto Layoutのアライメント矩形（alignmentRect）下端までの距離。下端がベースラインより下にあれば正の値。
    /// `baselineOffsetFromBottom`は画像の下端から測るが、`bottomAnchor`は画像の余白を除いたアライメント矩形の下端なので、その差を引く。
    static func baselineToAlignmentBottom(of image: UIImage) -> CGFloat {
        (image.baselineOffsetFromBottom ?? 0) - image.alignmentRectInsets.bottom
    }

    private var hasRequestedAccessibilityElements = false

    override var accessibilityElements: [Any]? {
        get {
            if !hasRequestedAccessibilityElements {
                hasRequestedAccessibilityElements = true
                updateAccessibility(for: current)
            }
            return super.accessibilityElements
        }
        set { super.accessibilityElements = newValue }
    }

    /// 読み上げでは、投稿のコンテキスト、名前、時刻、本文の順に1つの要素として読む。投票、サムネイル、リンクカードは別の要素のまま残す。
    private func updateAccessibility(for configuration: PostContentConfiguration) {
        // 一度渡した要素はVoiceOverが保持するため、その後は配列の再取得がなくても最新に保つ。
        guard hasRequestedAccessibilityElements else { return }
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
        // ほかの文字のコンテナの中に置いた本文と注記は、本文のビューにはないので、それぞれの部品として読む。
        if configuration.inlineParts.contains(.body) {
            parts.append(configuration.body.stringWithoutTranslationMark)
        }
        if configuration.inlineParts.contains(.filterNote), let note = configuration.filterNote {
            parts.append(note.string.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FFFC}").union(.whitespaces)))
        }
        parts.append(AttachmentSymbol.spokenText(configuration.attachmentSymbols))
        parts += [configuration.reactionGlow?.accessibilityText].compactMap(\.self)
        textAccessibilityElement.accessibilityLabel = parts.filter { !$0.isEmpty }.joinedAsTextList
        // 本文を切っているかは並べるまで分からないので、並べたあとに変わったら作り直す（`layoutContents`）。
        accessibilityReflectsTruncation = bodyView.isBodyTruncated
        accessibilityReflectedTextTruncations = truncatedTextParts
        textAccessibilityElement.accessibilityCustomActions = bodyView.spoilerAccessibilityActions() + [bodyView.readMoreAccessibilityAction()].compactMap(\.self) + textReadMoreAccessibilityActions() + bodyView.linkAccessibilityActions()
            + profileAccessibilityActions(for: configuration)
        // フレームはlayoutSubviewsで決める。サイズの変わらない再描画（絵文字の画像が届いたときなど）では再レイアウトが起きないため、フレームを空にせず、再レイアウトを要求する。
        // 空にすると、次に並べ直すまで、VoiceOverで指でなぞってもこの行に止まらない。
        setNeedsLayout()
        // 「テキストを選択」で本文を選んでいる間は、選べるテキストビューを本文の要素の後ろに置き、読み上げでも選べるようにする。
        accessibilityElements = [textAccessibilityElement] + [bodyView.selectionTextView].compactMap(\.self) + (bodyView.poll?.accessibilityParts ?? []) + [bodyView.mediaGrid, bodyView.linkCard, bodyView.embed, bodyView.reactions, bodyView.filterNote].compactMap(\.self)
            + (bodyView.actionBar?.shownButtons ?? [])
    }

    private lazy var textAccessibilityElement = UIAccessibilityElement(accessibilityContainer: self)
    /// 読み上げの要素を作ったときに、本文を切っていたか。
    private var accessibilityReflectsTruncation = false
    /// 読み上げの要素を作ったときに、切っていた本文のほかの文字の部品。
    private var accessibilityReflectedTextTruncations: Set<PostLayoutPart> = []

    /// 切って「続きを読む」を出している、本文のほかの文字の部品。
    private var truncatedTextParts: Set<PostLayoutPart> {
        Set(textReadMoreLabels.filter { $0.label.readMoreAccessibilityAction(partTitle: nil) != nil }.map(\.part))
    }

    /// 「続きを読む」を出せる、本文のほかの文字のラベル。
    private var textReadMoreLabels: [(part: PostLayoutPart, label: LinkLabel)] {
        [(PostLayoutPart.spoilerText, spoilerTextWrappingLabel)] + wrappingLabels.map { ($0.key, $0.value.label) }.sorted { $0.part.rawValue < $1.part.rawValue }
    }

    /// 読み上げで、本文のほかの文字の「続きを読む」を選択する操作。
    private func textReadMoreAccessibilityActions() -> [UIAccessibilityCustomAction] {
        textReadMoreLabels.compactMap { $0.label.readMoreAccessibilityAction(partTitle: PostLayoutEditorTexts.title(of: $0.part)) }
    }

    /// アバターと投稿のコンテキストのタップで開くプロフィールを、VoiceOverでは操作として開く。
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

    @objc private func inlineContextTapped(_ recognizer: UITapGestureRecognizer) {
        guard let label = inlineContextLabel(at: recognizer.location(in: self)) else { return }
        guard let target = current.contextTarget else {
            openContextAccount()
            return
        }
        target.perform(.tap, in: label, at: recognizer.location(in: label))
    }

    /// `point`にある、ほかの文字のコンテナの中に置いた投稿のコンテキストの文字を描いているラベル。選択してプロフィールを開けないか、コンテキストの文字の上でなければnil。
    private func inlineContextLabel(at point: CGPoint) -> UIView? {
        guard current.context?.opensAccount == true, current.inlineParts.contains(.contextText) else { return nil }
        let contextPart = PostLayoutPart.contextText.rawValue
        if let hit = bodyView.inlineChild(at: point, in: self), hit.part == contextPart {
            return hit.label
        }
        let labels: [EmojiLabel] = nameLabels + [spoilerTextLabel, spoilerTextWrappingLabel] + wrappingLabels.values.map(\.label)
        return labels.first { $0.inlineChild(at: convert(point, to: $0)) == contextPart }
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
        bodyView.layoutTextSelection()
        reactionGlowView.layout(in: bounds, bottomMargin: current.metrics.margins.bottom)
        layoutReplyLines()
        bodyView.layoutIfNeeded()
        if let bar = bodyView.actionBar, let frame = placedFrames[.actionBar] {
            bar.hitSpace = Self.hitSpace(around: frame, among: placedFrames.filter { $0.key != .actionBar }.map(\.value), in: bounds)
        }
        if bodyView.isBodyTruncated != accessibilityReflectsTruncation || truncatedTextParts != accessibilityReflectedTextTruncations {
            updateAccessibility(for: current)
        }
        let bodyTextFrame = bodyView.convert(bodyView.textFrame, to: self)
        let textFrame = ([displayedContextLabel, visibilityLabel, displayedEditedLabel, displayedTimeLabel] + displayedNameLabels).filter { !$0.isHidden }.map(\.frame).reduce(bodyTextFrame) { $0.union($1) }
        textAccessibilityElement.accessibilityFrameInContainerSpace = textFrame.union(avatarFrame)
    }

    /// アクションバーのフレーム`bar`の上と下で、ほかの部品のフレーム`others`に届くまでの空き領域。上や下に重なる部品がなければ、行の端までにする。
    /// ヒット領域をほかの部品に重ねると、リンクのない本文のように何も受けない部品をタップしたときにボタンが受けてしまうため、配置したフレームから求める。
    static func hitSpace(around bar: CGRect, among others: [CGRect], in bounds: CGRect) -> PostActionBarButtonView.HitSpace {
        let overlapping = others.filter { $0.maxX > bar.minX && $0.minX < bar.maxX }
        let aboveEdge = overlapping.filter { $0.midY < bar.midY }.map(\.maxY).max() ?? bounds.minY
        let belowEdge = overlapping.filter { $0.midY > bar.midY }.map(\.minY).min() ?? bounds.maxY
        return .init(above: max(bar.minY - aboveEdge, 0), below: max(belowEdge - bar.maxY, 0))
    }

    /// 線はアバターの見えている部分の中心の縦に、行の上端からアバターの上まで、アバターの下から行の下端まで引く。アバターとのあいだは少し空ける。
    /// レイアウトで切ったアバターの中心を通すと、切った外に置いた本文に重なるため、見えている部分で決める。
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
        // 投稿のコンテキストの文字の中に置いた本文のリンクのタップは、リンクが受ける。
        if gestureRecognizer === inlineContextTap {
            return !(touch.view is LinkHitArea) && inlineContextLabel(at: touch.location(in: self)) != nil
        }
        // コンテキストのラベルなどにインライン配置した本文リンクのタップは、リンク側で受ける。
        guard gestureRecognizer === bodyTap else { return !(touch.view is LinkHitArea) }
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

    /// 行の幅`width`で配置した結果。部品のフレームは、行の左右と上の余白の内側を原点にする。
    private func layoutResult(width: CGFloat) -> StackLayoutResult<PostLayoutPart>? {
        if let cachedLayout, cachedLayout.width == width { return cachedLayout.result }
        let margins = current.metrics.margins
        let result = StackLayout.layout(layoutNode, width: max(width - margins.leading - margins.trailing, 0)) { [self] part, width in
            measure(part, width: width)
        }
        cachedLayout = (width, result)
        return result
    }

    /// 幅`width`の行の高さ。上の余白は中身の視覚上の上端（名前の字面など）から取るので、ラベルの枠はその分だけ余白にはみ出す。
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
        if current.wrappingTextParts.contains(part), let label = wrappingLabels[part]?.label {
            return Self.measureWrapping(label, width: width, fitsText: true)
        }
        switch part {
        case .contextSymbol:
            return measureContextSymbol()
        case .contextAvatar:
            return measureContextAvatar()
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
        case .translationMark:
            // インラインに置かず、箱として置いたときだけ測る。
            guard !current.inlineParts.contains(.translationMark), let piece = current.translationMarkPiece, piece.length > 0,
                  let attachment = piece.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment else { return nil }
            // 文字の中に置いたときと同じく、ベースラインからの高さで、ほかの文字の部品と揃える。
            return StackLayoutMeasure(size: attachment.bounds.size, firstBaseline: attachment.bounds.maxY)
        case .filterWarning, .spoiler, .body, .poll, .media, .linkCard, .quote, .reactions, .filterNote, .actionBar:
            return bodyView.measure(part, width: width)
        }
    }

    /// 名前とハンドル。1行で、入りきらなければ行末をぼかす。視覚上の上端は、先頭の文字の字面の上端にする。アバターは名前の部品の上端に揃える。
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

    /// 折り返して描く文字。本文と同じく、渡された幅で折り返す。
    /// - Parameter fitsText: 幅を、渡された幅ではなく、折り返した文字の幅にする。中身の幅で並べる子（名前、時刻など）が、短い文字でも渡された幅をすべて取らないようにする。
    private static func measureWrapping(_ label: EmojiLabel, width: CGFloat, fitsText: Bool = false) -> StackLayoutMeasure? {
        guard let text = label.attributedText, text.length > 0 else { return nil }
        let fitted = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let measuredWidth = fitsText ? min(ceil(fitted.width), width) : width
        let height = fitted.height
        let baselines = label.textKitBaselines(width: max(measuredWidth, 1))
        return StackLayoutMeasure(
            size: CGSize(width: measuredWidth, height: height),
            visualTop: baselines.first - GlyphMetrics.textTopInset(of: text),
            visualBottom: baselines.lastFromBottom - max(GlyphMetrics.textBottomInset(of: text), pointSize(of: text) * GlyphMetrics.emBoxDescent),
            firstBaseline: baselines.first
        )
    }

    /// 文字のコンテナの中の、`part`のビューを重ねる空き領域のフレーム。このビューの座標系で返す。
    private func inlineOverlayFrame(of part: PostLayoutPart) -> CGRect? {
        if let frame = bodyView.inlineOverlayFrame(of: part.rawValue, in: self) { return frame }
        let labels: [EmojiLabel] = [contextLabel] + nameLabels + [spoilerTextLabel, spoilerTextWrappingLabel] + wrappingLabels.values.map(\.label)
        return labels.lazy.compactMap { label in label.inlineOverlayFrame(of: part.rawValue).map { label.convert($0, to: self) } }.first
    }

    /// 引用のカードの文字のコンテナ`part`の、インライン間隔のフレーム。このビューの座標系で返す。
    func quoteInlineGapFrames(of part: QuoteLayoutPart) -> [CGRect] {
        bodyView.quoteInlineGapFrames(of: part, in: self)
    }

    /// 文字のコンテナ`part`のインライン間隔のフレーム。このビューの座標系で返す。プレビューでインラインの間隔をハイライト表示するのに使う。
    func inlineGapFrames(of part: PostLayoutPart) -> [CGRect] {
        if part == .body { return bodyView.inlineGapFrames(in: self) }
        let labels: [EmojiLabel] = switch part {
        case .name: [nameLabels[0]]
        case .handle: [nameLabels[1]]
        case .contextText: [contextLabel]
        case .spoilerText: [spoilerTextLabel, spoilerTextWrappingLabel]
        default: []
        }
        return (labels + [wrappingLabels[part]?.label].compactMap { $0 }).flatMap { label in
            label.inlineGapFrames().map { label.convert($0, to: self) }
        }
    }

    /// 部品を1行で描くラベル。
    private func singleLineLabel(of part: PostLayoutPart) -> UILabel? {
        switch part {
        case .name: nameLabels[0]
        case .handle: nameLabels[1]
        case .contextText: contextLabel
        case .time: timeLabel
        case .edited: editedLabel
        default: nil
        }
    }

    /// 注意書きの文字。1行で描くときは名前と同じく中身の幅で測り、はみ出させる。折り返すときは本文と同じく渡された幅で測る。
    /// 注意書きのない投稿でも、インラインの子に中身があれば、子だけを描く。
    private func measureSpoilerText(width: CGFloat) -> StackLayoutMeasure? {
        guard let text = (current.spoilerTextIsSingleLine ? spoilerTextLabel : spoilerTextWrappingLabel).attributedText, text.length > 0 else { return nil }
        if current.spoilerTextIsSingleLine {
            return Self.measureName(spoilerTextLabel, text: text, width: width)
        }
        return Self.measureWrapping(spoilerTextWrappingLabel, width: width)
    }

    /// 添付のアイコンを、時刻の文字の大きさと色で並べる。並べるものがなければnil。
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

    /// 時刻、公開範囲のアイコン、“*”。どれも時刻の文字で描く1行。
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

    /// 投稿のコンテキストの文字の、ラベルの高さと、上端からベースラインまで。アイコンとアバターを、文字に揃えるのに使う。
    private func contextTextMetrics() -> (height: CGFloat, baseline: CGFloat) {
        let height = contextLabel.intrinsicContentSize.height
        return (height, contextLabel.textKitBaselines(width: max(contextLabel.intrinsicContentSize.width, 1)).first)
    }

    /// 投稿のコンテキストの部品の、上端からベースラインまで。出す部品だけを返す。
    /// 通知の種類のアイコンは、文字のベースラインに乗せ、はみ出す分を上に出す。ブーストや返信のアイコンと投稿のコンテキストのアバターは、文字の上下の中央に置く。
    private func contextBaselines() -> (symbol: CGFloat?, avatar: CGFloat?, text: CGFloat) {
        let text = contextTextMetrics()
        let symbol = contextIcon.image.flatMap { image in layoutNode.contains(.contextSymbol) ? image : nil }.map { image in
            current.context?.notificationSymbolFont != nil
                ? image.size.height - Self.baselineToAlignmentBottom(of: image) - image.alignmentRectInsets.bottom
                : text.baseline - text.height / 2 + image.size.height / 2
        }
        let avatar = current.context?.avatar == nil ? nil : text.baseline - text.height / 2 + current.metrics.contextAvatarSize / 2
        return (symbol, avatar, text.baseline)
    }

    /// 投稿のコンテキストの部品の、上端の基準。横並びはベースラインで揃え、最初の子の上端の基準を並びの上端にするので、アイコンと、アバターと、文字のうち、いちばん上に出る上端を基準にする。
    /// 部品に分ける前の、投稿のコンテキストの高さを、文字とアバターとアイコンの高いほうで取っていたのと同じにするため。
    private func contextAlignmentTop(baseline: CGFloat) -> CGFloat {
        let baselines = contextBaselines()
        return baseline - max(baselines.text, baselines.symbol ?? 0, baselines.avatar ?? 0)
    }

    /// 投稿のコンテキストの文字。中身の幅で測り、はみ出させる。上下の端は、字面ではなくラベルの枠にする。コンテキストを部品に分ける前と、行の上の余白と名前の行とのあいだを変えないため。
    /// 投稿のコンテキストのない投稿でも、インラインの子に中身があれば、子だけを描く。
    private func measureContextText() -> StackLayoutMeasure? {
        guard (contextLabel.attributedText?.length ?? 0) > 0 else { return nil }
        let metrics = contextTextMetrics()
        return StackLayoutMeasure(size: CGSize(width: ceil(contextLabel.intrinsicContentSize.width), height: metrics.height), firstBaseline: metrics.baseline, alignmentTop: contextAlignmentTop(baseline: metrics.baseline))
    }

    /// 投稿のコンテキストのアイコン。横並びはベースラインで揃えるので、置きたい位置からベースラインを求めて返す。
    private func measureContextSymbol() -> StackLayoutMeasure? {
        guard current.context != nil, let image = contextIcon.image, let baseline = contextBaselines().symbol else { return nil }
        return StackLayoutMeasure(size: image.size, firstBaseline: baseline, alignmentTop: contextAlignmentTop(baseline: baseline))
    }

    /// 投稿のコンテキストのアバター。
    private func measureContextAvatar() -> StackLayoutMeasure? {
        guard let baseline = contextBaselines().avatar else { return nil }
        let side = current.metrics.contextAvatarSize
        return StackLayoutMeasure(size: CGSize(width: side, height: side), firstBaseline: baseline, alignmentTop: contextAlignmentTop(baseline: baseline))
    }

    /// 見本のガイド線（docs/appearance.mdの「ガイド線」）。行の座標で返す。位置を付けたレイアウトで組んだ見本の行のほかでは空。
    /// 引用のカードの中の、見本のガイド線。行の座標で返す。
    var quoteLayoutGuides: [AppearanceGuide] {
        bodyView.quoteLayoutGuides(in: self)
    }

    var stackLayoutGuides: [AppearanceGuide] {
        guard let result = layoutResult(width: bounds.width), !result.guides.isEmpty else { return [] }
        let margins = current.metrics.margins
        return result.guides.map { $0.namingParts().offsetBy(dx: margins.leading, dy: margins.top - result.measure.visualTop) }
    }

    /// レイアウト結果を各部品のフレームに反映する。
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
        contextAvatarView.isHidden = frames[.contextAvatar] == nil
        contextAvatarOverflowView.isHidden = contextAvatarView.isHidden
        contextLabel.isHidden = frames[.contextText] == nil
        if let frame = frames[.contextSymbol] {
            contextIcon.frame = aligned(frame)
            LayoutOverflowMask.apply(overflow(of: .contextSymbol, in: contextIcon.frame), to: contextIcon.layer, using: contextIconOverflowMask)
        }
        if let frame = frames[.contextAvatar] {
            contextAvatarOverflowView.frame = aligned(frame)
            contextAvatarView.frame = contextAvatarOverflowView.bounds
            let shown = overflow(of: .contextAvatar, in: contextAvatarOverflowView.frame)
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
            } else if current.inlineParts.contains(part) {
                // インラインの子としてほかの文字の中に描く部品は、自分のラベルでは描かない。
                view.isHidden = true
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
                spoilerTextWrappingLabel.applyLayoutOverflow(overflow(of: .spoilerText, in: spoilerFrame), using: spoilerTextOverflowMask)
            }
        }
        for (part, label) in [(PostLayoutPart.name, nameLabels[0]), (.handle, nameLabels[1])] {
            label.layoutOverflow = frames[part].flatMap { overflow(of: part, in: aligned($0)) }
        }
        for ((part, label), mask) in zip([(PostLayoutPart.visibility, visibilityLabel), (.time, timeLabel), (.edited, editedLabel)], timeOverflowMasks) {
            LayoutOverflowMask.apply(frames[part].flatMap { overflow(of: part, in: aligned($0)) }, to: label.layer, using: mask)
        }
        for (part, (label, mask)) in wrappingLabels {
            let frame = current.wrappingTextParts.contains(part) ? frames[part].map(aligned) : nil
            label.isHidden = frame == nil
            if let frame {
                label.frame = frame
                label.applyLayoutOverflow(overflow(of: part, in: frame), using: mask)
                // 1行で描くラベルは使わない。
                singleLineLabel(of: part)?.isHidden = true
            }
        }
        if let frame = frames[.translationMark] {
            translationMarkView.frame = aligned(frame)
        } else if let host = translationMarkHost {
            translationMarkView.layout(over: host, in: self)
        }
        bodyView.frame = bounds
        bodyView.place(frames.filter { PostBodyView.ownedParts.contains($0.key) }, bodyOverflow: frames[.body].flatMap { overflow(of: .body, in: aligned($0)) })
        // ほかの文字のコンテナの中に置いたアバターは、文字の中の空きに重ねる。空きの位置は、文字を描くラベルと本文を置き終えてから読む。
        if frames[.contextAvatar] == nil, current.inlineParts.contains(.contextAvatar), let frame = inlineOverlayFrame(of: .contextAvatar) {
            contextAvatarView.isHidden = false
            contextAvatarOverflowView.isHidden = false
            contextAvatarOverflowView.frame = aligned(frame)
            contextAvatarView.frame = contextAvatarOverflowView.bounds
            contextAvatarOverflowView.layer.mask = nil
            contextAvatarOverflowView.visibleBounds = nil
        }
    }
}
