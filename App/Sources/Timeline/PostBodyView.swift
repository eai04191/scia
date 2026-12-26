import SciaCore
import TextKit2Label
import UIKit

/// 投稿の中身。投稿のセルと通知のセルで同じコンポーネントを使い、どの部品をどう出すかは置く側が決める。
///
/// 上から、フィルターの警告、注意書き、本文、投票、添付ファイル、リンクカードか、引用かXの投稿のカードの順に並べる。
/// 警告で折りたたんでいる間は警告だけを、注意書きで折りたたんでいる間は警告と注意書きだけを出す。
/// 本文が空なら、本文と添付ファイルのあいだの余白も取らず、添付ファイルを上端から置く。上の行との間隔は置く側が`startsWithMedia`を見て決める。
/// 添付ファイルを重ねて出すときは、本文の右に置き、本文はその分をあけて折り返す。投票から下の部品は、本文とサムネイルのどちらよりも下に置く。
/// 本文がなくても、サムネイルの上端は本文の1行目の字面の上端と同じ位置にする。
struct PostBodyContent {
    struct Spoiler {
        /// ボックスに入れて本文を折りたたむもの。
        enum Kind {
            /// 投稿した人が付けた注意書き。開閉できる。
            case contentWarning
            /// 使う人のフィルターに一致した警告。開閉できる。
            case filter
        }

        var text: NSAttributedString
        var isCollapsed: Bool
        var kind: Kind = .contentWarning
        /// 注意書きのボックスの内側の余白。
        var padding: CGFloat
        /// 開いているときの、注意書きのボックスと本文のあいだ。
        var bodySpacing: CGFloat
        /// 開閉のボタンの文字。
        var buttonFont: UIFont
        /// 注意書きの文字と、開閉のボタンのあいだ。
        var buttonSpacing: CGFloat
        /// ボックスの角のradius。
        var cornerRadius: CGFloat
    }

    /// フィルターの警告。警告のフィルターに一致しなければnil。
    var filterWarning: Spoiler?
    /// 注意書きがなければnil。
    var spoiler: Spoiler?
    /// 警告か注意書きで、本文から下を折りたたんでいる。
    var isCollapsed: Bool {
        filterWarning?.isCollapsed == true || (spoilerHidesContent && spoiler?.isCollapsed == true)
    }
    /// 出すボックス。上から警告、注意書きの順。警告で折りたたんでいる間は、注意書きを出さない。
    var shownBoxes: [Spoiler] {
        ([filterWarning] + (filterWarning?.isCollapsed == true ? [] : [spoiler])).compactMap(\.self)
    }
    var text: NSAttributedString
    /// 最大文字数で切った本文の、切る前の全文。読み上げで読む（docs/text-container.mdの「インラインの子」）。切っていなければnil。
    var untruncatedText: NSAttributedString?
    /// 本文が訳文ならfalse、訳文を待っている原文ならtrue。`text`の先頭の空き（`RichTextRenderer.marksTranslation`）に、翻訳のマークを重ねる。出さなければnil。
    var translationMarkPulses: Bool?
    /// `text`を先に並べた結果。先に並べていなければnil。
    var preparedLayout: PreparedTextLayout?
    /// 本文を切る行数。0なら切らない。
    var maximumLines = 0
    /// 長い本文を切って「続きを読む」を出す行数。nilなら切らない。`maximumLines`とは一緒に使わない。
    var truncation: BodyTruncation?
    /// 切った本文の最後の行の末尾の扱い。「続きを読む」のときだけ、その場で広げられる。
    var truncationEnding = LayoutTextEnding.readMore
    /// 「ぼかす」で切ったときの、最後の行の文字の末尾を薄くする幅。
    var truncationFadeWidth = CGFloat(LayoutOverflow.defaultFadeWidth)
    /// 添付ファイルがなければnil。
    var media: MediaGridView.Content?
    /// 本文と添付ファイルのあいだの余白。本文がなければ取らない。
    var mediaSpacing: CGFloat
    /// 投票がなければnil。
    var poll: PollView.Content?
    /// 本文と投票のあいだの余白。本文がなければ取らない。
    var pollSpacing: CGFloat = 0
    /// リンクカードを出さなければnil。
    var card: LinkCardView.Content?
    /// 本文か添付ファイルと、リンクカードのあいだの余白。
    var cardSpacing: CGFloat = 0
    /// 引用かXの投稿のカード。あれば、リンクカードの代わりに同じ位置に置く。
    var embed: EmbeddedPostView.Content?
    /// 本文か添付ファイルと、カードのあいだ。
    var embedSpacing: CGFloat = 0
    /// 表示している投稿。リンクカードから投稿のカードに替わったのが同じ投稿の行かを見分ける。同じXの投稿へのリンクは、別の投稿にもありうるため。
    var statusID: Status.ID?
    /// 本文のハッシュタグのメニューの「ユーザーの投稿」で開くユーザー。投稿した人。nilなら項目を出さない。
    var hashtagAccount: Account?
    /// 絵文字のリアクション。サーバーが対応していないか、リアクションがなければnil（docs/emoji-reaction.md）。
    var reactions: [ReactionChipsView.Reaction]?
    /// 上の部品と、リアクションの列のあいだ。
    var reactionsSpacing: CGFloat = 0
    var reactionsStyle = ReactionChipsView.Style.standard
    /// リアクションが付いた、なくなった、数が変わったときに動かす時間。0なら切り替える。
    var reactionsTransitionDuration: TimeInterval = 0
    /// 一番下に置く補足の1行。自分の投稿が自分のフィルターに一致していることか、通知で再掲する投稿に引用があることを示す。なければnil。
    var filterNote: NSAttributedString?
    /// 最大文字数で切った注記の、切る前の全文。読み上げで読む。切っていなければnil。
    var untruncatedFilterNote: NSAttributedString?
    /// 上の部品と、フィルターの注記のあいだ。
    var filterNoteSpacing: CGFloat = 0
    /// 一番下に置くアクションバー。出さなければnil（docs/post-action-bar.md）。
    var actionBar: PostActionBarContent?
    /// 上の部品と、アクションバーのあいだ。
    var actionBarSpacing: CGFloat = 0
    /// 閉じた注意書きで、本文から下を隠す。投稿の行では、注意書きで隠すものをレイアウトの「表示」で決めるので、falseにする（docs/post-layout.mdの「表示」）。
    var spoilerHidesContent = true
    /// 本文を、折り返さず1行で描き、中身の幅で測る。
    var isSingleLine = false
}

/// カードの選択と、カードの中の部品の選択で呼ぶ処理。引用とXの投稿で開く先が違うため、置く側が決める。
struct EmbedActions {
    /// カードが選択されたときに、カードを渡して呼ぶ。
    var open: ((EmbeddedPostView) -> Void)?
    /// カードのタップと長押し。渡すと、タップは`open`の代わりにこれで行い、長押しではカードの対象のメニューか、選んだ操作を行う。
    /// 決まりはdocs/object-actions.mdにある。
    var target: (any ObjectActionTarget)?
    /// カードの作者のアバターのタップと長押し。
    var accountTarget: (any ObjectActionTarget)?
    /// カードのサムネイルがタップされたときに、何番目の添付ファイルかと、並べているビューを渡して呼ぶ。
    var selectMedia: ((Int, MediaGridView) -> Void)?
    /// カードの添付ファイルの、閲覧注意のぼかしが選択されたときに呼ぶ。
    var revealMedia: (() -> Void)?
    /// カードの本文のリンクがタップされたときに、その行き先を渡して呼ぶ。
    var openLink: ((RichText.LinkDestination) -> Void)?
    /// カードの作者のアバターがタップされたときに呼ぶ。
    var openAccount: (() -> Void)?
    /// カードの注意書きかフィルターの警告が選択されたときに、選択されたボックスの種類を渡して呼ぶ。
    var toggleSpoiler: ((PostBodyContent.Spoiler.Kind) -> Void)?
    /// カードの選択できる補足の行がタップされたときに、何番目の行かを渡して呼ぶ。
    var selectNote: ((Int) -> Void)?
    /// カードの切った本文の「続きを読む」が選択されたときに呼ぶ。
    var expandBody: (() -> Void)?
    /// カードの名前とハンドルの「続きを読む」がタップされたときに、部品を渡して呼ぶ。
    var expandText: ((QuoteLayoutPart) -> Void)?
}

final class PostBodyView: UIView {
    /// サムネイルがタップされたときに、何番目の添付ファイルかと、並べているビューを渡して呼ぶ。
    var onSelectMedia: ((Int, MediaGridView) -> Void)?
    /// 添付ファイルか、リンクカードの画像の、閲覧注意のぼかしが選択されたときに呼ぶ。ぼかしを外すのは置く側で、適用し直すまで表示は変わらない。
    var onRevealMedia: (() -> Void)?
    /// 注意書きかフィルターの警告が選択されたときに、選択されたボックスの種類を渡して呼ぶ。開閉した状態を持つのは置く側で、適用し直すまで表示は変わらない。
    var onToggleSpoiler: ((PostBodyContent.Spoiler.Kind) -> Void)?
    /// 切った本文の「続きを読む」が選択されたときに呼ぶ。広げた状態を持つのは置く側で、適用し直すまで表示は変わらない。
    var onExpandBody: (() -> Void)?
    /// 本文のリンクがタップされたときに、その行き先を渡して呼ぶ。
    var onOpenLink: ((RichText.LinkDestination) -> Void)?
    /// 本文とカードの本文のリンクのタップで、タップと長押しの設定によらず、いつも開く（`LinkLabel.opensLinksOnTapOnly`）。
    var opensLinksOnTapOnly = false {
        didSet {
            textLabel.opensLinksOnTapOnly = opensLinksOnTapOnly
            embedView?.opensLinksOnTapOnly = opensLinksOnTapOnly
        }
    }
    /// リンクカードの画像がタップされたときに、ビューアを開閉する起点として、サムネイルを渡して呼ぶ。
    var onOpenLinkCardImage: ((LinkCardThumbnailView) -> Void)?
    /// カードの選択と、カードの中の部品の選択を受ける。
    var embedActions = EmbedActions() {
        didSet {
            embedInteraction?.target = embedActions.target
            embedView?.accountTarget = embedActions.accountTarget
        }
    }
    /// リンクカードのタップと長押し。渡すと、タップは`onOpenLink`の代わりにこれで行い、長押しではリンクのメニューか、選んだ操作を行う。
    var cardTarget: (any ObjectActionTarget)? {
        didSet { cardInteraction?.target = cardTarget }
    }
    private var cardInteraction: ObjectInteraction?
    private var embedInteraction: ObjectInteraction?
    /// 投票の選択肢やボタンが選択されたときに呼ぶ。選んだ状態を持つのは置く側で、適用し直すまで表示は変わらない。
    var onPollAction: ((PollView.Action) -> Void)?
    /// リアクションのボタンが選択されたときに、その絵文字の`Reaction.name`を渡して呼ぶ。
    var onToggleReaction: ((String) -> Void)?
    /// リアクションのボタンのタップと長押しの対象。絵文字の名前を渡して受け取る。
    var reactionTarget: ((String) -> (any ObjectActionTarget)?)?
    /// リアクションの列の「＋」が選択されたときに呼ぶ。nilなら「＋」を出さない。
    var onAddReaction: (() -> Void)? {
        didSet { reactionsView?.showsAddButton = onAddReaction != nil }
    }

    private let mediaImages: MediaImageStore<UIImage>
    private let avatarImages: AvatarImageStore<UIImage>
    private let textLabel = LinkLabel()
    /// 本文がコンテナの枠からはみ出したときのマスク。
    private let textOverflowMask = CAGradientLayer()
    /// 本文の先頭の空きに重ねる、翻訳のマーク。
    private let translationMark = TranslationMarkView()
    /// 本文を最後に測ったときの、ラベルの上端から字面の上端までと、ラベルの下端から字面の下端までの距離。本文の上下の間隔は字面から測るので、プレビューで字面のフレームを求めるのに使う。
    private var textGlyphsInsets: (top: CGFloat, bottom: CGFloat) = (0, 0)
    /// フィルターの注記を最後に測ったときの、ラベルの上端から字面の上端まで。
    private var filterNoteGlyphsTop: CGFloat = 0
    // 本文のほかの部品は、その中身が初めて来たときに作り、そのあとは隠して持っておく。
    // どれも持たない投稿が多いのに、行を作るたびに全部を作ると、まとめて行を作る画面の最初の表示でメインスレッドが止まるため。
    private var filterWarningView: SpoilerView?
    private var spoilerView: SpoilerView?
    private var pollView: PollView?
    private var mediaView: MediaGridView?
    private var cardView: LinkCardView?
    private var embedView: EmbeddedPostView?

    /// カードの中の、見本のガイド線。`space`の座標で返す。カードを出していなければ空。
    func quoteLayoutGuides(in space: UIView) -> [AppearanceGuide] {
        guard let embed = Self.shown(embedView) else { return [] }
        let origin = embed.convert(CGPoint.zero, to: space)
        return embed.stackLayoutGuides.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }
    /// 投稿のカードに切り替わったリンクカードのスナップショット。投稿のカードをフェードインさせる間、元の位置に重ねてフェードアウトさせる。
    private(set) var leavingCardSnapshot: UIView?
    /// 本文が編集で変わったら、変わらない文字を前の位置から動かす（`PostContentConfiguration.animatesTextEdit`）。
    var animatesTextEdit = false
    /// 次に並べるときに動かす、本文より下の部品と前の上端、動きの時間。
    private var pendingBelowTextShift: (views: [(UIView, CGFloat)], duration: TimeInterval)?
    private var filterNoteLabel: UILabel?
    private var reactionsView: ReactionChipsView?
    private var actionBarView: PostActionBarView?
    /// アクションバーのボタンが選択されたときに、その項目と、選択されたボタンを渡して呼ぶ。
    var onActionBarPress: ((PostActionBarItem, UIView) -> Void)?
    /// アクションバーのボタンを長押しして出すメニューの対象。
    var actionBarLongPressTarget: ((PostActionBarItem) -> (any ObjectActionTarget)?)? {
        didSet { actionBarView?.longPressTarget = actionBarLongPressTarget }
    }
    /// 今の`apply`で、リアクションの変化を動かすか。
    private var animatesReactionChange = false
    /// 「テキストを選択」で、本文のラベルの代わりに同じ位置に出している選べるテキストビュー。選んでいなければnil。
    private(set) var selectionTextView: SelectableTextView?
    /// 選んでいる間、本文のラベルに出している本文。サーバーが縮めて見せるURLを元の文字に戻したもの。戻すURLがないか、選んでいなければnil。
    private(set) var expandedText: NSAttributedString?
    private(set) var content: PostBodyContent?
    /// 投稿の行が部品のフレームを決めて配置する（`place`）。投稿の行に載せたときにtrueにする。falseなら、自分で中身を縦に並べる。
    var isPlacedByHost = false
    /// 置く側（投稿の行）が並べる、レイアウトに本文を置いているか。本文の右に小さく出す添付ファイルは、本文を置いていれば本文の場所に、置いていなければ添付ファイルの場所に置く。
    var layoutPlacesBody = true
    /// 中身の高さが、再配置せずに変わったときに呼ぶ（本文を選んで縮めたURLを元に戻したときなど）。投稿の行は、測った結果を捨てて測り直す。
    var onContentSizeChange: (() -> Void)?
    /// 通知の行のように、制約で置かれ、自分で中身を縦に並べるときの幅。置く側は、測る前とレイアウトの前に入れる。高さを、この幅で測った固有の大きさとして返す。
    var standaloneWidth: CGFloat? {
        didSet {
            guard standaloneWidth != oldValue else { return }
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    /// 表示中のサムネイル。ビューアの拡大と縮小の起点を探すときに使う。
    var mediaGrid: MediaGridView? {
        Self.shown(mediaView)
    }

    /// 表示中のリンクカード。読み上げの要素に加える。
    var linkCard: LinkCardView? {
        Self.shown(cardView)
    }

    /// 表示中の投稿のカード。読み上げの要素に加え、ビューアの拡大と縮小の起点を探すときにも使う。
    var embed: EmbeddedPostView? {
        Self.shown(embedView)
    }

    /// 表示中の投票。読み上げの要素に加える。
    var poll: PollView? {
        Self.shown(pollView)
    }

    /// 表示中のリアクションの列。読み上げの要素に加える。
    var reactions: ReactionChipsView? {
        Self.shown(reactionsView)
    }

    /// 行の並びが変わる前に呼ぶ。本文の折り返しとアクションバーのボタンの間隔が変わったときに、前の位置から動かす。
    func prepareResize(duration: TimeInterval) {
        textLabel.prepareReflow()
        actionBar?.prepareResize(duration: duration)
    }

    /// 表示中のアクションバー。読み上げの要素に加える。
    var actionBar: PostActionBarView? {
        Self.shown(actionBarView)
    }

    /// 表示中のフィルターの注記。添付ファイルやリンクカードより下にあるため、読み上げでは本文と分け、それらの後の要素にする。
    var filterNote: UILabel? {
        Self.shown(filterNoteLabel)
    }

    /// 注意書きも本文もなく、添付ファイルが上端から始まる。
    /// 本文の右に出すときは、本文がなくても本文の位置から置くので、当てはまらない。
    var startsWithMedia: Bool {
        Self.shown(filterWarningView) == nil && Self.shown(spoilerView) == nil && textLabel.isHidden && mediaGrid != nil && mediaGrid?.content?.isStacked != true
    }

    /// 「外観」の「投稿」のプレビューで、部品の場所を示すためのフレーム。`space`の座標系で返す。
    func previewFrames(in space: UIView) -> AppearancePreviewFrames {
        var frames: AppearancePreviewFrames = [
            .spoiler: Self.shown(spoilerView)?.previewFrame(in: space),
            .spoilerButton: Self.shown(spoilerView)?.buttonPreviewFrame(in: space),
            .spoilerText: Self.shown(spoilerView)?.textPreviewFrame(in: space),
            .filterWarning: Self.shown(filterWarningView)?.previewFrame(in: space),
            .filterWarningButton: Self.shown(filterWarningView)?.buttonPreviewFrame(in: space),
            // 本文のない投稿は、ほかの部品がなければ空のラベルを置いているが、本文としては示さない。
            .bodyText: content?.text.length == 0 ? nil : textLabel.previewFrame(in: space),
            .truncatedBody: textLabel.isTruncatedByLength ? textLabel.previewFrame(in: space) : nil,
            .readMore: textLabel.readMoreFrame.map { [textLabel.convert($0, to: space)] },
            .translationMark: translationMark.isHidden ? nil : [translationMark.convert(translationMark.bounds, to: space)],
            .bodyGlyphs: content?.text.length == 0 ? nil : textGlyphsFrame(in: space),
            .card: linkCard?.previewFrame(in: space),
            .poll: poll?.previewFrame(in: space),
            .pollOptions: poll?.optionsPreviewFrame(in: space),
            .filterNote: filterNoteGlyphsFrame(in: space),
            .pollFooter: poll?.footerPreviewFrame(in: space),
        ].compactMapValues(\.self)
        if let card = linkCard {
            frames.merge(card.textPreviewFrames(in: space)) { $1 }
        }
        if let embed {
            frames.merge(embed.previewFrames(in: space)) { $1 }
        }
        frames.merge(textLinePreviewFrames(in: space)) { $1 }
        if let spoiler = Self.shown(spoilerView)?.previewFrame(in: space)?.first, let content = content?.spoiler {
            frames[.spoilerPaddingBands] = AppearanceHighlight.paddingBands(of: spoiler, padding: content.padding)
            frames[.spoilerCorners] = AppearanceHighlight.cornerSquares(of: spoiler, radius: content.cornerRadius)
        }
        if let summary = poll?.summaryPreviewFrame(in: space) {
            frames[.pollSummary] = summary
        }
        frames.merge(mediaPreviewFrames(in: space)) { $1 }
        frames.merge(reactionPreviewFrames(in: space)) { $1 }
        if let bar = actionBar {
            frames[.actionBar] = [bar.convert(bar.bounds, to: space)]
            frames[.actionBarIcons] = bar.iconFrames(in: space)
            frames[.actionBarPaddingBands] = bar.paddingBands(in: space)
            let counts = bar.countFrames(in: space)
            frames[.actionBarCounts] = counts.isEmpty ? nil : counts
        }
        if let options = poll?.optionPreviewFrames(in: space), !options.isEmpty {
            if options.count > 1 {
                frames[.pollOptionGaps] = AppearanceHighlight.gaps(between: options.map(\.option))
            }
            let radius = content?.poll?.optionCornerRadius ?? 0
            frames[.pollOptionCorners] = options.flatMap { AppearanceHighlight.cornerSquares(of: $0.option, radius: radius) }
            let side = content?.poll?.optionHorizontalPadding ?? 0
            frames[.pollOptionSidePadding] = options.flatMap { option, _ in
                [
                    CGRect(x: option.minX, y: option.minY, width: side, height: option.height),
                    CGRect(x: option.maxX - side, y: option.minY, width: side, height: option.height),
                ]
            }
            frames[.pollOptionPadding] = options.flatMap { option, title in
                [
                    CGRect(x: option.minX, y: option.minY, width: option.width, height: max(title.minY - option.minY, AppearanceHighlight.minimumGapThickness)),
                    CGRect(x: option.minX, y: title.maxY, width: option.width, height: max(option.maxY - title.maxY, AppearanceHighlight.minimumGapThickness)),
                ]
            }
        }
        return frames
    }

    /// 添付ファイルのフレーム。本文の右に重ねて出すときは、本文の下に並べたときと示す項目が違うので、別の部品として返す。
    private func mediaPreviewFrames(in space: UIView) -> AppearancePreviewFrames {
        guard let grid = mediaGrid, let frame = grid.previewFrame(in: space) else { return [:] }
        var frames: AppearancePreviewFrames = [:]
        let badges = grid.badgePreviewFrames(in: space)
        if !badges.isEmpty {
            frames[.mediaBadgeSlot] = badges
        }
        // 重ねたサムネイルには、gapも1つのときの比率も効かないので示さない。
        if grid.content?.isStacked == true {
            frames[.besideMedia] = frame
            return frames
        }
        frames[.media] = frame
        let tiles = grid.tilePreviewFrames(in: space)
        if tiles.count > 1 {
            frames[.mediaTileGaps] = AppearanceHighlight.gaps(between: tiles)
        } else if !tiles.isEmpty {
            frames[.singleMedia] = tiles
            if let ratio = content?.media?.attachments.first?.aspectRatio {
                frames[ratio < 1 ? .singleTallMedia : .singleWideMedia] = tiles
            }
        }
        return frames
    }

    /// 本文の行間、段落の間隔、インデントのフレーム。行の位置は、UILabelと同じ並べ方で求める。
    private func textLinePreviewFrames(in space: UIView) -> AppearancePreviewFrames {
        guard !textLabel.isHidden, let label = textLabel.previewFrame(in: space)?.first else { return [:] }
        let lines = textLabel.previewLines().map { line in
            (frame: textLabel.convert(line.frame, to: space), startsParagraph: line.startsParagraph, indent: line.indent)
        }
        var lineGaps: [CGRect] = []
        var paragraphGaps: [CGRect] = []
        for (above, below) in zip(lines, lines.dropFirst()) {
            let gap = CGRect(x: label.minX, y: above.frame.maxY, width: label.width, height: max(below.frame.minY - above.frame.maxY, 0))
            if below.startsParagraph {
                paragraphGaps.append(gap)
            } else {
                lineGaps.append(gap)
            }
        }
        let indents = lines.filter { $0.indent > 0 }.map { CGRect(x: label.minX, y: $0.frame.minY, width: $0.indent, height: $0.frame.height) }
        var frames: AppearancePreviewFrames = [:]
        frames[.bodyLineGaps] = lineGaps.isEmpty ? nil : lineGaps
        frames[.bodyParagraphGaps] = paragraphGaps.isEmpty ? nil : paragraphGaps
        frames[.quoteIndent] = indents.isEmpty ? nil : indents
        let quoteBars = textLabel.quoteBarFrames().map { textLabel.convert($0, to: space) }
        frames[.quoteBars] = quoteBars.isEmpty ? nil : quoteBars
        let emojis = textLabel.previewCustomEmojiFrames().map { textLabel.convert($0, to: space) }
        frames[.customEmojis] = emojis.isEmpty ? nil : emojis
        let unicodeEmojis = textLabel.previewUnicodeEmojiFrames().map { textLabel.convert($0, to: space) }
        frames[.unicodeEmojis] = unicodeEmojis.isEmpty ? nil : unicodeEmojis
        if let text = textLabel.attributedText, text.length > 0, text.attribute(.emojiOnlyBody, at: 0, effectiveRange: nil) != nil {
            frames[.emojiOnlyBody] = [label]
            let all = emojis + unicodeEmojis
            frames[.emojiOnlyEmojis] = all.isEmpty ? nil : all
        }
        return frames
    }

    /// 本文の字面のフレーム。上端は最初のベースラインから、下端は最後のベースラインから、emボックスで測る。並びも同じ測り方で、gapを取っている。
    private func textGlyphsFrame(in space: UIView) -> [CGRect]? {
        guard let label = textLabel.previewFrame(in: space)?.first else { return nil }
        let top = label.minY + textGlyphsInsets.top
        let bottom = label.maxY - textGlyphsInsets.bottom
        return [CGRect(x: label.minX, y: top, width: label.width, height: max(bottom - top, 0))]
    }

    /// フィルターの注記のフレーム。上端は、最初のベースラインからemボックスで測った字面の上端にする。
    private func filterNoteGlyphsFrame(in space: UIView) -> [CGRect]? {
        guard let note = filterNote, let frame = note.previewFrame(in: space)?.first else { return nil }
        let top = frame.minY + filterNoteGlyphsTop
        return [CGRect(x: frame.minX, y: top, width: frame.width, height: max(frame.maxY - top, 0))]
    }

    /// 警告と注意書きと本文のフレーム。読み上げの要素の範囲を決めるときに使う。
    var textFrame: CGRect {
        [Self.shown(filterWarningView), Self.shown(spoilerView), Self.shown(textLabel)].compactMap(\.self).map(\.frame).reduce(CGRect.null) { $0.union($1) }
    }

    /// 部品ごとの、アニメーションするカスタム絵文字を動かすときにアニメーション版を読み込むストア。ない部品は動かさない。
    private var emojiImagesByPart: [PostLayoutPart: EmojiImageStore<UIImage>] = [:]

    /// 持つ部品のどれでも、アニメーションするカスタム絵文字を動かす。nilなら動かさない。
    var emojiImages: EmojiImageStore<UIImage>? {
        get { textLabel.emojiImages }
        set { setEmojiImages(newValue, animating: Self.emojiParts) }
    }

    /// `parts`の部品だけ、アニメーションするカスタム絵文字を動かす（docs/appearance.mdの「項目の並び」）。
    func setEmojiImages(_ store: EmojiImageStore<UIImage>?, animating parts: Set<PostLayoutPart>) {
        emojiImagesByPart = Dictionary(uniqueKeysWithValues: Self.emojiParts.intersection(parts).compactMap { part in store.map { (part, $0) } })
        textLabel.emojiImages = emojiImagesByPart[.body]
        spoilerView?.emojiImages = emojiImagesByPart[.spoiler]
        pollView?.emojiImages = emojiImagesByPart[.poll]
        embedView?.emojiImages = emojiImagesByPart[.quote]
    }

    /// カスタム絵文字を描く、持つ部品。
    private static let emojiParts: Set<PostLayoutPart> = [.body, .spoiler, .poll, .quote, .reactions]

    init(mediaImages: MediaImageStore<UIImage>, avatarImages: AvatarImageStore<UIImage>) {
        self.mediaImages = mediaImages
        self.avatarImages = avatarImages
        super.init(frame: .zero)
        // 文字列を入れる前にTextKit 2で描くようにする。UILabelで描くままのラベルに長い本文を入れると、UILabelがその場で並べるため。
        textLabel.drawsWithTextKit = true
        textLabel.numberOfLines = 0
        addSubview(textLabel)
        addSubview(translationMark)
        textLabel.onTapLink = { [weak self] destination in self?.onOpenLink?(destination) }
        textLabel.onExpand = { [weak self] in self?.onExpandBody?() }
    }

    /// `point`（`view`の座標）が、本文の文字の上で、リンクの外か。
    func isBodyTextOutsideLinks(at point: CGPoint, in view: UIView) -> Bool {
        let local = view.convert(point, to: textLabel)
        return Self.shown(textLabel) != nil && textLabel.bounds.contains(local) && textLabel.link(at: local) == nil
    }

    /// 引用のカードの文字のコンテナ`part`のインライン間隔のフレーム。`view`の座標系で返す。
    func quoteInlineGapFrames(of part: QuoteLayoutPart, in view: UIView) -> [CGRect] {
        guard let embedView = Self.shown(embedView) else { return [] }
        return embedView.inlineGapFrames(of: part).map { embedView.convert($0, to: view) }
    }

    /// 本文の文字の中の、インライン間隔のフレーム。`view`の座標系で返す。
    func inlineGapFrames(in view: UIView) -> [CGRect] {
        guard Self.shown(textLabel) != nil else { return [] }
        return textLabel.inlineGapFrames().map { textLabel.convert($0, to: view) }
    }

    /// 本文の文字の中の、`part`のビューを重ねる空き領域のフレーム。`view`の座標系で返す。空きがなければnil。
    func inlineOverlayFrame(of part: String, in view: UIView) -> CGRect? {
        guard Self.shown(textLabel) != nil else { return nil }
        return textLabel.inlineOverlayFrame(of: part).map { textLabel.convert($0, to: view) }
    }

    /// 本文の文字の、`view`の座標`point`にあるインラインの子の部品の名前と、本文のラベル。インラインの子の上でなければnil。
    func inlineChild(at point: CGPoint, in view: UIView) -> (part: String, label: EmojiLabel)? {
        guard Self.shown(textLabel) != nil else { return nil }
        return textLabel.inlineChild(at: view.convert(point, to: textLabel)).map { ($0, textLabel) }
    }

    private static func shown<View: UIView>(_ view: View?) -> View? {
        view?.isHidden == false ? view : nil
    }

    /// 部品を載せる。位置は、並べるときに枠で決める（`place`）。
    private func install(_ view: UIView) {
        addSubview(view)
    }

    private func loadedSpoilerView() -> SpoilerView {
        if let spoilerView { return spoilerView }
        let view = makeBoxView(kind: .contentWarning)
        view.emojiImages = emojiImagesByPart[.spoiler]
        spoilerView = view
        return view
    }

    private func loadedFilterWarningView() -> SpoilerView {
        if let filterWarningView { return filterWarningView }
        let view = makeBoxView(kind: .filter)
        filterWarningView = view
        return view
    }

    private func makeBoxView(kind: PostBodyContent.Spoiler.Kind) -> SpoilerView {
        let view = SpoilerView()
        install(view)
        view.addAction(UIAction { [weak self] _ in self?.onToggleSpoiler?(kind) }, for: .touchUpInside)
        return view
    }

    private func loadedPollView() -> PollView {
        if let pollView { return pollView }
        let view = PollView()
        view.emojiImages = emojiImagesByPart[.poll]
        install(view)
        view.onAction = { [weak self] action in self?.onPollAction?(action) }
        pollView = view
        return view
    }

    /// リアクションの列と、ボタンの中の余白とボタンのあいだの枠。
    private func reactionPreviewFrames(in space: UIView) -> AppearancePreviewFrames {
        guard let view = reactions else { return [:] }
        let chips = view.chipPreviewFrames(in: space)
        let padding = view.style.padding
        let thickness = AppearanceHighlight.minimumGapThickness
        var frames: AppearancePreviewFrames = [
            .reactions: [view.convert(view.bounds, to: space)],
            .reactionChips: chips,
            .reactionPaddingBands: chips.flatMap { chip in
                [
                    CGRect(x: chip.minX, y: chip.minY, width: chip.width, height: max(padding.top, thickness)),
                    CGRect(x: chip.minX, y: chip.maxY - max(padding.bottom, thickness), width: chip.width, height: max(padding.bottom, thickness)),
                ]
            },
            .reactionSidePaddingBands: chips.flatMap { chip in
                [
                    CGRect(x: chip.minX, y: chip.minY, width: max(padding.leading, thickness), height: chip.height),
                    CGRect(x: chip.maxX - max(padding.trailing, thickness), y: chip.minY, width: max(padding.trailing, thickness), height: chip.height),
                ]
            },
        ]
        if chips.count > 1 {
            frames[.reactionGaps] = AppearanceHighlight.gaps(between: chips)
        }
        return frames
    }

    /// リアクションがすべてなくなったときに、列のスナップショットをその場に残して、ボタンが消えるのと同じく縮めながら薄くして外す。
    /// 列は並びから外れて行が縮むので、スナップショットは行の下へはみ出し、タイムラインが下の行を上へ動かして覆う（`reconfigureShiftingRowsBelow`）。
    /// 動きは、次に並べるときに始める。タイムラインは行の中身を動きを止めた再描画の中で当てるため、`apply`の中で始めた`UIView.animate`は効かない。
    private func fadeOutReactions(_ view: ReactionChipsView, duration: TimeInterval) {
        guard duration > 0, !UIAccessibility.isReduceMotionEnabled, let snapshot = view.snapshotView(afterScreenUpdates: false) else { return }
        snapshot.frame = view.frame
        snapshot.isUserInteractionEnabled = false
        addSubview(snapshot)
        reactionFadeOutSnapshots.append(snapshot)
        pendingReactionsFadeOut?.snapshot.removeFromSuperview()
        pendingReactionsFadeOut = (snapshot, duration)
        setNeedsLayout()
    }

    /// 消えていく部品の代わりに一時的に重ねているスナップショット（置き換わったリンクカード、なくなったリアクションの列）。自前でフェードアウトして除去するため、レイアウト部品としては動かさない。
    var transientSnapshots: [UIView] {
        reactionFadeOutSnapshots + [leavingCardSnapshot].compactMap(\.self)
    }

    /// 次に並べるときに薄くして外す、なくなったリアクションの列のスナップショット。
    private var pendingReactionsFadeOut: (snapshot: UIView, duration: TimeInterval)?

    /// リアクションの列で続いている動きと、消えかけの列のスナップショットを外す。行が別の投稿に使い回されたときに、前の投稿の動きを残さないため。
    private func cancelReactionTransitions() {
        pendingReactionsFadeOut = nil
        for snapshot in reactionFadeOutSnapshots {
            snapshot.removeFromSuperview()
        }
        reactionFadeOutSnapshots.removeAll()
        reactionsView?.cancelTransitions()
    }

    /// 薄くしている途中の、なくなったリアクションの列のスナップショット。
    private var reactionFadeOutSnapshots: [UIView] = []

    private func startPendingReactionsFadeOut() {
        guard let (snapshot, duration) = pendingReactionsFadeOut else { return }
        pendingReactionsFadeOut = nil
        UIView.animate(springDuration: duration, bounce: 0, options: [.allowUserInteraction]) {
            snapshot.alpha = 0
            snapshot.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        } completion: { [weak self] _ in
            snapshot.removeFromSuperview()
            self?.reactionFadeOutSnapshots.removeAll { $0 === snapshot }
        }
    }

    private func loadedReactionsView() -> ReactionChipsView {
        if let reactionsView { return reactionsView }
        let view = ReactionChipsView()
        install(view)
        view.showsAddButton = onAddReaction != nil
        view.onToggle = { [weak self] name in self?.onToggleReaction?(name) }
        view.onAdd = { [weak self] in self?.onAddReaction?() }
        view.target = { [weak self] name in self?.reactionTarget?(name) }
        reactionsView = view
        return view
    }

    private func loadedMediaView() -> MediaGridView {
        if let mediaView { return mediaView }
        let view = MediaGridView(store: mediaImages)
        addSubview(view)
        view.onSelect = { [weak self] index in
            guard let self, let mediaView = self.mediaView else { return }
            self.onSelectMedia?(index, mediaView)
        }
        view.onReveal = { [weak self] in self?.onRevealMedia?() }
        mediaView = view
        return view
    }

    private func loadedCardView() -> LinkCardView {
        if let cardView { return cardView }
        let view = LinkCardView(store: mediaImages)
        install(view)
        view.onOpenImage = { [weak self] thumbnail in self?.onOpenLinkCardImage?(thumbnail) }
        view.onRevealImage = { [weak self] in self?.onRevealMedia?() }
        let interaction = ObjectInteraction(on: view, tapsSelf: false)
        cardInteraction = interaction
        view.addAction(UIAction { [weak self, weak interaction] _ in
            guard let self, let url = self.cardView?.content?.card.url else { return }
            if interaction?.target != nil {
                interaction?.handleTap()
            } else {
                self.onOpenLink?(.url(url))
            }
        }, for: .primaryActionTriggered)
        cardInteraction?.target = cardTarget
        cardView = view
        return view
    }

    private func loadedEmbedView() -> EmbeddedPostView {
        if let embedView { return embedView }
        let view = EmbeddedPostView(store: mediaImages, avatarImages: avatarImages)
        view.emojiImages = emojiImagesByPart[.quote]
        view.opensLinksOnTapOnly = opensLinksOnTapOnly
        install(view)
        view.onSelectMedia = { [weak self] index, grid in self?.embedActions.selectMedia?(index, grid) }
        view.onRevealMedia = { [weak self] in self?.embedActions.revealMedia?() }
        view.onOpenLink = { [weak self] destination in self?.embedActions.openLink?(destination) }
        view.onOpenAccount = { [weak self] in self?.embedActions.openAccount?() }
        view.onToggleSpoiler = { [weak self] kind in self?.embedActions.toggleSpoiler?(kind) }
        view.onExpandText = { [weak self] part in self?.embedActions.expandText?(part) }
        view.onSelectNote = { [weak self] index in self?.embedActions.selectNote?(index) }
        view.onExpandBody = { [weak self] in self?.embedActions.expandBody?() }
        let interaction = ObjectInteraction(on: view, tapsSelf: false)
        embedInteraction = interaction
        view.addAction(UIAction { [weak self, weak view, weak interaction] _ in
            guard let self, let view else { return }
            if interaction?.target != nil {
                interaction?.handleTap()
            } else {
                self.embedActions.open?(view)
            }
        }, for: .primaryActionTriggered)
        embedInteraction?.target = embedActions.target
        view.accountTarget = embedActions.accountTarget
        embedView = view
        return view
    }

    private func loadedActionBarView() -> PostActionBarView {
        if let actionBarView { return actionBarView }
        let view = PostActionBarView()
        view.onPress = { [weak self] item, button in self?.onActionBarPress?(item, button) }
        view.longPressTarget = actionBarLongPressTarget
        install(view)
        actionBarView = view
        return view
    }

    private func loadedFilterNoteLabel() -> UILabel {
        if let filterNoteLabel { return filterNoteLabel }
        // 最大文字数で切って「ぼかす」注記を描けるよう、EmojiLabelにする。
        let label = EmojiLabel()
        label.numberOfLines = 0
        install(label)
        filterNoteLabel = label
        return label
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 本文をほかの文字のコンテナのインラインの子にしたときに、本文を描いているかもしれないラベル。置く側が渡す（docs/text-container.mdの「インラインの子」）。
    var inlineBodyHosts: (() -> [EmojiLabel])?
    /// 本文を選んでいる間の、本文をインラインの子として描いているラベルと、選ぶ前のその文字と切る決まり。本文を自分のラベルに描いていればnil。
    private var selectionHost: (label: EmojiLabel, text: NSAttributedString?, truncation: BodyTruncation?)?

    /// 本文をインラインの子として描いているラベル。本文を自分のラベルに描いていればnil。
    private var inlineBodyHost: EmojiLabel? {
        inlineBodyHosts?().first { !$0.isHidden && $0.attributedText?.inlineBodyRange != nil }
    }

    /// 「テキストを選択」で本文を選べる状態にできるか。本文を表示していて、行数でも最大文字数でも切っていないときだけできる。
    /// 切った本文は、切った部分を選べず、高さを変えずに全文を出せないため。本文をほかの文字のコンテナのインラインの子にしたときは、そのコンテナで決める。
    /// 1行で描くコンテナは、入りきらない分を見せずにはみ出させるので、切った本文と同じく選べない。
    var canSelectText: Bool {
        guard let content else { return false }
        if let host = inlineBodyHost {
            guard host.numberOfLines == 0, (host as? LinkLabel)?.isTruncatedByLength != true, let text = host.attributedText,
                  !text.containsCharacterLimitedText(isOwn: { $0[.inlineBody] != nil }) else { return false }
            return !text.selectingInlineBodyOnly.stringWithoutTranslationMark.allSatisfy(\.isWhitespace)
        }
        guard !textLabel.isHidden, content.maximumLines == 0, !textLabel.isTruncatedByLength, !content.text.containsCharacterLimitedText(isOwn: { $0[.inlineChild] == nil }) else { return false }
        return !content.text.stringWithoutTranslationMark.allSatisfy(\.isWhitespace)
    }

    /// 本文を選べる状態にしたときと、やめたときに呼ぶ。置く側は、読み上げの要素を差し替える。
    var onTextSelectionChange: (() -> Void)?

    /// 本文を選べる状態にしている。
    var isSelectingText: Bool {
        selectionTextView != nil
    }

    /// 本文の上に重ねた選択可能なテキストビューの、自身の座標系でのフレーム。選んでいなければnil。
    var textSelectionFrame: CGRect? {
        guard let selectionTextView, let superview = selectionTextView.superview else { return nil }
        return superview.convert(selectionTextView.frame, to: self)
    }

    /// 本文のラベルを、同じ文字列を同じ位置に並べる選べるテキストビューに差し替え、全体を選ぶ。決まりはdocs/menus.mdの「本文の文字を選ぶ」にある。
    /// ラベルは並べ方の基準に使っているので外さず、透明にして残す。透明なラベルは選択も受けないため、リンクは開かない。
    /// サーバーが縮めて見せるURLは、先にラベルを元の文字に戻した本文にしてから差し替える。
    /// 本文をほかの文字のコンテナのインラインの子にしたときは、そのラベルを差し替え、本文の部分だけを選べるようにする。
    func beginTextSelection() {
        guard canSelectText, selectionTextView == nil, let content else { return }
        let label: EmojiLabel
        let text: NSAttributedString
        if let host = inlineBodyHost {
            selectionHost = (host, host.attributedText, (host as? LinkLabel)?.truncation)
            showExpandedHostText(host.attributedText?.expandingCopiedLinks, in: host)
            guard let hostText = host.textForTextKit else {
                endHostTextSelection()
                return
            }
            label = host
            text = hostText.selectingInlineBodyOnly
        } else {
            showExpandedText(content.text.expandingCopiedLinks)
            guard let bodyText = textLabel.textForTextKit else { return }
            label = textLabel
            text = bodyText
        }
        let view = SelectableTextView(text: text)
        if label === textLabel {
            addSubview(view)
        } else {
            (label.superview ?? self).insertSubview(view, aboveSubview: label)
        }
        view.touchableHeight = { [weak label] in label?.bounds.height }
        label.alpha = 0
        selectionTextView = view
        layoutIfNeeded()
        layoutTextSelection()
        view.beginSelectingAll()
        // 選び始めるときにテキストビューの選択が一度空になることがあるため、選んでから終わりを受け取る。
        view.onEnd = { [weak self] in self?.endTextSelection() }
        onTextSelectionChange?()
    }

    /// 選べるテキストビューを、差し替えたラベルの位置に置く。本文をほかの文字のコンテナのインラインの子にしたときは、そのラベルを置く側が、置いたあとに呼ぶ。
    func layoutTextSelection() {
        guard let selectionTextView, let superview = selectionTextView.superview else { return }
        let label = selectionHost?.label ?? textLabel
        let frame = label.superview === superview ? label.frame : label.convert(label.bounds, to: superview)
        selectionTextView.frame = CGRect(origin: frame.origin, size: CGSize(width: frame.width, height: selectionTextView.sizeThatFits(CGSize(width: frame.width, height: .greatestFiniteMagnitude)).height))
    }

    /// 本文を選べる状態をやめ、ラベルに戻す。
    func endTextSelection() {
        guard let view = selectionTextView else { return }
        selectionTextView = nil
        view.onEnd = nil
        view.removeFromSuperview()
        if selectionHost != nil {
            endHostTextSelection()
        } else {
            textLabel.alpha = 1
            if expandedText != nil, let content {
                expandedText = nil
                textLabel.attributedText = content.text
                textLabel.truncation = content.truncation
                textLabel.usePreparedLayout(content.preparedLayout)
                invalidateRowHeight()
            }
        }
        onTextSelectionChange?()
    }

    /// 本文を描いているほかの文字のコンテナのラベルを、選ぶ前の文字と切る決まりに戻す。
    private func endHostTextSelection() {
        guard let host = selectionHost else { return }
        selectionHost = nil
        host.label.alpha = 1
        guard expandedText != nil else { return }
        expandedText = nil
        host.label.attributedText = host.text
        (host.label as? LinkLabel)?.truncation = host.truncation
        invalidateRowHeight()
    }

    /// 縮めたURLを元の文字に戻した文字があれば、本文を描いているほかの文字のコンテナのラベルをその文字にして、行の高さを測り直させる。
    private func showExpandedHostText(_ expanded: NSAttributedString?, in label: EmojiLabel) {
        guard let expanded else { return }
        expandedText = expanded
        label.attributedText = expanded
        (label as? LinkLabel)?.truncation = nil
        invalidateRowHeight()
    }

    /// 本文を選んでいる間に、置く側が、本文を描いているほかの文字のコンテナのラベルに文字を入れ直したあとに呼ぶ。
    /// 同じ文字なら選んだままにし、違う文字になったか、選べなくなったときはやめる。本文を再描画するとき（`apply`）は自分で呼ぶので、置く側は、本文を再描画せずにラベルだけを再描画したとき（時刻の更新など）に呼ぶ。
    /// - Parameter labelsRedrawn: 配置側が本文を描くラベルを再描画したかどうか。falseのときは、ラベルがURLを展開したテキストのままなら再描画していないとみなして何もしない。
    func refreshHostTextSelection(statusChanged: Bool = false, labelsRedrawn: Bool = false) {
        guard let host = selectionHost else { return }
        // 時刻の更新で時刻だけを再描画したときは、本文を描くラベルは広げた文字のまま残る。
        if !labelsRedrawn, let expandedText, host.label.attributedText?.string == expandedText.string { return }
        let fresh = host.label.attributedText
        let expanded = fresh?.expandingCopiedLinks
        // 入れ直した文字に戻すため、選ぶ前の文字を今の文字にする。
        selectionHost = (host.label, fresh, (host.label as? LinkLabel)?.truncation)
        let unchanged = !statusChanged && fresh?.string == host.text?.string && expanded?.string == expandedText?.string
        guard unchanged, inlineBodyHost === host.label, canSelectText else {
            endTextSelection()
            return
        }
        showExpandedHostText(expanded, in: host.label)
        if let text = host.label.textForTextKit {
            selectionTextView?.replaceText(text.selectingInlineBodyOnly)
        }
    }

    /// 縮めたURLを元の文字に戻した本文があれば、ラベルをその本文にして、行の高さを測り直させる。
    /// 選べるのは切っていない本文だけなので、長い本文を切る決まりは外し、元の文字で伸びた分も切らずに出す。
    private func showExpandedText(_ expanded: NSAttributedString?) {
        guard let expanded else { return }
        expandedText = expanded
        textLabel.attributedText = expanded
        textLabel.truncation = nil
        textLabel.usePreparedLayout(nil)
        invalidateRowHeight()
    }

    /// 本文の高さが変わったので、置いているタイムラインの行に高さを測り直させる。行の上端は動かさず、下の行を動かす。
    private func invalidateRowHeight() {
        onContentSizeChange?()
        invalidateIntrinsicContentSize()
        var view: UIView? = self
        while let current = view, !(current is UICollectionViewCell) {
            view = current.superview
        }
        view?.invalidateIntrinsicContentSize()
    }

    /// 本文の文字を別の文章へ入れ替える前に呼ぶ。文字の動きはラベルが付ける。本文より下の部品は、次に並べるときに、前の位置から新しい位置へ動かす。
    func prepareTextReplacement(duration: TimeInterval, shiftDuration: TimeInterval, wordDuration: TimeInterval, fadeWidth: Double) {
        textLabel.prepareTextReplacement(duration: duration, shiftDuration: shiftDuration, wordDuration: wordDuration, fadeWidth: fadeWidth)
        guard window != nil, shiftDuration > 0, !UIAccessibility.isReduceMotionEnabled else { return }
        let below = subviews.filter { $0 !== textLabel && $0.frame.minY >= textLabel.frame.maxY - 1 }
        pendingBelowTextShift = (below.map { ($0, $0.frame.minY) }, shiftDuration)
        setNeedsLayout()
    }

    /// カードの本文を別の文章へ入れ替える前に呼ぶ。カードの中の動きはカードが付ける。カードより下の部品は、次に並べるときに、前の位置から新しい位置へ動かす。
    func prepareEmbedTextReplacement(shiftDuration: TimeInterval) {
        guard window != nil, shiftDuration > 0, !UIAccessibility.isReduceMotionEnabled, let embedView, !embedView.isHidden else { return }
        let below = subviews.filter { $0 !== embedView && $0.frame.minY >= embedView.frame.maxY - 1 }
        pendingBelowTextShift = (below.map { ($0, $0.frame.minY) }, shiftDuration)
        setNeedsLayout()
    }

    /// 本文より下の部品を、前の位置から今の位置へ動かす。段落の文字と、タイムラインの下の行と、同じ時刻に同じスプリングで動かす。
    private func startPendingBelowTextShift() {
        guard let (views, duration) = pendingBelowTextShift else { return }
        pendingBelowTextShift = nil
        for (view, oldMinY) in views {
            let shift = view.frame.minY - oldMinY
            guard view.superview === self, abs(shift) > 0.5 else { continue }
            let move = CASpringAnimation.rowSpring(keyPath: "position", duration: duration)
            move.isAdditive = true
            move.fromValue = CGPoint(x: 0, y: -shift)
            move.toValue = CGPoint.zero
            view.layer.add(move, forKey: Self.belowTextShiftName)
        }
    }

    /// 本文より下の部品を動かす動きの名前。
    static let belowTextShiftName = "belowTextShift"

    /// 同じ投稿の本文が編集で変わるなら、変わらない文字を前の位置から動かす準備をする。訳文との入れ替えは、先に呼ばれた`prepareTextReplacement`が動かす。
    private func prepareTextEditIfNeeded(from previous: PostBodyContent?, to content: PostBodyContent) {
        // 本文が出入りするとき（注意書きの開閉で、レイアウトから本文を外したり置いたりしたときなど）は、編集ではないので動かさない。
        guard animatesTextEdit, let previous, previous.statusID == content.statusID, previous.text.string != content.text.string,
              previous.text.length > 0, content.text.length > 0, !textLabel.isHidden, !textLabel.isPreparingTextReplacement else { return }
        textLabel.prepareTextEdit()
    }

    func apply(_ content: PostBodyContent) {
        let previous = self.content
        defer {
            // 同じ投稿の再描画（画像が届いた、数が変わったなど）では選んだままにし、別の投稿に替わったときと、本文が変わったか選べなくなったときにやめる。
            // 選んだままにするときも、絵文字の画像や絵文字そのものは替わりうるので、ラベルと同じ中身にそろえる。
            // 縮めたURLの隠した部分だけが編集されたときも、元のURLに戻して出している文字が変わり、選んだ範囲がずれるのでやめる。
            if isSelectingText, selectionHost != nil {
                refreshHostTextSelection(statusChanged: previous?.statusID != content.statusID, labelsRedrawn: true)
            } else if isSelectingText {
                let expanded = content.text.expandingCopiedLinks
                if previous?.statusID != content.statusID || previous?.text.string != content.text.string || expanded?.string != expandedText?.string || !canSelectText {
                    endTextSelection()
                } else {
                    showExpandedText(expanded)
                    if let text = textLabel.textForTextKit {
                        selectionTextView?.replaceText(text)
                    }
                }
            }
        }
        self.content = content
        // 同じ投稿の再描画で、画面に出ているときだけ、リアクションの変化を動かす。使い回したセルで別の投稿に替わったときは動かさない。
        animatesReactionChange = previous?.statusID != nil && previous?.statusID == content.statusID && window != nil
        if previous?.statusID != content.statusID {
            cancelReactionTransitions()
            textLabel.cancelTextReplacement()
            pendingBelowTextShift = nil
        }
        prepareTextEditIfNeeded(from: previous, to: content)
        textLabel.attributedText = Self.truncatingTail(content.text, when: content.maximumLines > 0)
        textLabel.hashtagAccount = content.hashtagAccount
        // 長い本文を切るときは、行数をラベルが幅から決める。
        if content.truncation == nil {
            textLabel.numberOfLines = content.isSingleLine ? 1 : content.maximumLines
        }
        textLabel.truncation = content.truncation
        textLabel.truncationEnding = content.truncationEnding
        textLabel.truncationFadeWidth = content.truncationFadeWidth
        // ベースラインを置く前に、先に並べた結果を渡す。渡さないと、ベースラインを置くために、ここで並べることになる。
        textLabel.usePreparedLayout(content.preparedLayout)
        let shownWarning = applyBox(content.filterWarning, to: content.filterWarning.map { _ in loadedFilterWarningView() } ?? filterWarningView)
        // 警告で折りたたんでいる間は、注意書きも出さない。
        let spoiler = content.filterWarning?.isCollapsed == true ? nil : content.spoiler
        _ = applyBox(spoiler, to: spoiler.map { _ in loadedSpoilerView() } ?? spoilerView)
        _ = shownWarning
        let isCollapsed = content.isCollapsed
        let poll = isCollapsed ? nil : content.poll
        let media = isCollapsed ? nil : content.media.flatMap { $0.aspectRatio == nil ? nil : $0 }
        let embed = isCollapsed ? nil : content.embed
        let card = isCollapsed || embed != nil ? nil : content.card
        textLabel.isHidden = isCollapsed || (content.text.length == 0 && (poll != nil || media != nil || card != nil || embed != nil || content.spoiler != nil || content.filterWarning != nil))
        translationMark.apply(
            pulses: textLabel.isHidden || !content.text.hasTranslationMark ? nil : content.translationMarkPulses,
            keepsPulse: previous?.statusID == content.statusID && previous?.translationMarkPulses == true
        )
        applyPoll(poll)
        applyMedia(media)
        let replacesCard = previous?.embed == nil && previous?.card != nil && content.statusID != nil && previous?.statusID == content.statusID
        let fadesInEmbed = embed.map { replacesCard && window != nil && $0.transitionDuration > 0 && !UIAccessibility.isReduceMotionEnabled } ?? false
        // 別の投稿に替わったときと、注意書きを折りたたんで投稿のカードを隠したときは、リンクカードのスナップショットを残さない。
        // 同じ投稿の再描画（画像が届いたなど）では、薄くし続ける。
        let isSameStatus = previous?.statusID == content.statusID
        if !isSameStatus || embed == nil {
            removeLeavingCardSnapshot()
        }
        // リンクカードは隠す前にスナップショットを取っておき、投稿のカードと入れ替えて薄くする。
        let leavingCard = fadesInEmbed ? leaveCard() : nil
        applyCard(card)
        // 同じ投稿のカードを再描画するだけなら、フェードインしている途中の不透明度を変えない。
        let keepsEmbedFade = isSameStatus && previous?.embed != nil && !(previous?.isCollapsed ?? false)
        applyEmbed(embed, fadesIn: fadesInEmbed, keepsFade: keepsEmbedFade, leavingCard: leavingCard)
        applyReactions(content.reactions, style: content.reactionsStyle)
        applyFilterNote(content.filterNote, spoken: content.untruncatedFilterNote ?? content.filterNote)
        applyActionBar(content.actionBar)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// リアクションの列に中身を入れる。注意書きで折りたたんでいても出す。リアクションは投稿に付くもので、中身を開かなくても見られるため。
    private func applyReactions(_ reactions: [ReactionChipsView.Reaction]?, style: ReactionChipsView.Style) {
        let duration = content?.reactionsTransitionDuration ?? 0
        guard let reactions, !reactions.isEmpty else {
            if let reactionsView, !reactionsView.isHidden {
                if animatesReactionChange {
                    fadeOutReactions(reactionsView, duration: duration)
                }
                // 次に付いたときに、どのボタンも新しく付いたものとしてフェードインさせるため、空にしておく。
                reactionsView.apply([], style: style)
                reactionsView.isHidden = true
            }
            return
        }
        let view = loadedReactionsView()
        view.isHidden = false
        view.animatedEmojis = emojiImagesByPart[.reactions]
        view.transitionDuration = duration
        view.apply(reactions, style: style, animated: animatesReactionChange)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !isPlacedByHost, let result = standaloneLayout(width: standaloneWidth ?? bounds.width) {
            // 投稿の行と同じく、上の端は中身の視覚上の上端（本文の字面など）にそろえる。ラベルの枠は、その分だけ上にはみ出す。
            place(result.frames.mapValues { $0.offsetBy(dx: 0, dy: -result.measure.visualTop) })
        }
        if selectionHost == nil {
            layoutTextSelection()
        }
        translationMark.layout(over: textLabel, in: self)
        startPendingReactionsFadeOut()
        startPendingBelowTextShift()
    }

    /// 注意書きか警告のボックスを`view`に出して返す。出さなければ`view`を隠してnilを返す。
    private func applyBox(_ spoiler: PostBodyContent.Spoiler?, to view: SpoilerView?) -> SpoilerView? {
        guard let spoiler, let spoilerView = view else {
            view?.isHidden = true
            return nil
        }
        spoilerView.isHidden = false
        spoilerView.apply(SpoilerView.Content(spoiler))
        return spoilerView
    }

    private func applyPoll(_ poll: PollView.Content?) {
        guard let poll else {
            pollView?.isHidden = true
            return
        }
        let pollView = loadedPollView()
        pollView.isHidden = false
        pollView.apply(poll)
    }

    private func applyMedia(_ media: MediaGridView.Content?) {
        guard let media else {
            mediaView?.isHidden = true
            return
        }
        let mediaView = loadedMediaView()
        mediaView.isHidden = false
        mediaView.apply(media)
    }

    private func applyCard(_ card: LinkCardView.Content?) {
        guard let card else {
            cardView?.isHidden = true
            return
        }
        let cardView = loadedCardView()
        cardView.isHidden = false
        cardView.apply(card)
    }

    /// カードに中身を入れる。
    /// - Parameter fadesIn: 同じ投稿のリンクカードから替わった（Xの投稿を読み終えた）。このときだけ、リンクカードのスナップショットを薄くしながら投稿のカードをフェードインさせる。
    ///   行が伸びる動きはタイムラインが付ける。使い回された行で別の投稿に替わったときは、動かさずに出す。
    /// - Parameter keepsFade: 同じ投稿のカードを再描画するだけ。フェードインしている途中なら、その不透明度のまま動かし続ける。
    private func applyEmbed(_ embed: EmbeddedPostView.Content?, fadesIn: Bool, keepsFade: Bool, leavingCard: UIView?) {
        guard let embed else {
            embedView?.isHidden = true
            return
        }
        let embedView = loadedEmbedView()
        embedView.isHidden = false
        embedView.apply(embed)
        // 動きの中で再描画されても、その動きに乗せず、すぐ消す。乗せると、濃い状態からフェードアウトする途中で
        // フェードインを始め、1フレームでカードが表示されてしまう。不透明度を上げている途中の行が別の投稿に使い回されたときも、その動きを止める。
        if fadesIn {
            embedView.stopFading(at: 0)
        } else if !keepsFade {
            embedView.stopFading(at: 1)
        }
        if fadesIn {
            let statusID = content?.statusID
            // タイムラインは動きを止めて再描画することがあり、その中ではUIView.animateが動かないため、再描画を終えてから動かす。
            DispatchQueue.main.async { [weak self] in
                guard let self, let embedView = self.embedView else { return }
                // 待つ間に同じ投稿のカードが再描画された（絵文字が届いたなど）だけなら、そのままフェードインさせる。
                guard self.content?.statusID == statusID, self.content?.embed != nil, self.embed != nil else {
                    embedView.stopFading(at: 1)
                    self.removeLeavingCardSnapshot()
                    return
                }
                self.animateEmbedArrival(embedView, leavingCard: leavingCard, duration: embed.transitionDuration)
            }
        }
    }

    /// 出しているリンクカードのスナップショットを、カードの位置に重ねて返す。カードを出していなければnil。
    private func leaveCard() -> UIView? {
        removeLeavingCardSnapshot()
        guard let cardView = Self.shown(cardView), let snapshot = cardView.snapshotView(afterScreenUpdates: false) else { return nil }
        // 動きの中で再描画されても、スナップショットの置き場所がその動きに乗って左上から動かないよう、動きの外で置く。
        UIView.performWithoutAnimation {
            snapshot.frame = cardView.frame
            snapshot.isUserInteractionEnabled = false
            addSubview(snapshot)
        }
        leavingCardSnapshot = snapshot
        return snapshot
    }

    /// リンクカードのスナップショットを先にフェードアウトさせ、投稿のカードを少し遅れてフェードインさせる。同時に入れ替えると、出だしで両方が濃いまま重なって読めないため（リンクカードの文字の入れ替えと同じ）。
    private func animateEmbedArrival(_ embedView: EmbeddedPostView, leavingCard: UIView?, duration: TimeInterval) {
        if let leavingCard {
            UIView.animateSpring(duration: duration * 0.4, in: leavingCard) {
                leavingCard.alpha = 0
            } completion: { [weak self] in
                guard let self, self.leavingCardSnapshot === leavingCard else { return }
                self.removeLeavingCardSnapshot()
            }
        }
        UIView.animateSpring(duration: duration * 0.6, delay: duration * 0.2, in: embedView) {
            embedView.alpha = 1
        }
    }

    private func removeLeavingCardSnapshot() {
        leavingCardSnapshot?.removeFromSuperview()
        leavingCardSnapshot = nil
    }

    private func applyFilterNote(_ note: NSAttributedString?, spoken: NSAttributedString?) {
        guard let note else {
            filterNoteLabel?.isHidden = true
            return
        }
        let filterNoteLabel = loadedFilterNoteLabel()
        filterNoteLabel.isHidden = false
        filterNoteLabel.attributedText = note
        // 先頭のアイコンは画像の文字なので、読み上げでは除く。
        filterNoteLabel.accessibilityLabel = (spoken ?? note).string.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FFFC}").union(.whitespaces))
    }

    /// アクションバーに中身を入れる。注意書きで折りたたんでいても出す。投稿への操作で、中身を開かなくても使えるため。
    private func applyActionBar(_ bar: PostActionBarContent?) {
        guard let bar else {
            actionBarView?.isHidden = true
            return
        }
        let view = loadedActionBarView()
        view.isHidden = false
        view.apply(bar)
    }

    /// 本文を先に並べるときに使う、本文のラベルの値と幅。本文を出していないとき、添付ファイルを本文の右に並べて幅を狭めているとき、幅が決まる前はnil。
    var bodyTextGeometry: BodyTextPreparer.Geometry? {
        guard !textLabel.isHidden, textLabel.bounds.width > 0, content?.media?.isStacked != true else { return nil }
        return BodyTextPreparer.Geometry(style: textLabel.textKitStyle, width: textLabel.bounds.width)
    }

    /// 長い本文を、今の幅で切っている。
    var isBodyTruncated: Bool {
        !textLabel.isHidden && textLabel.isTruncatedByLength
    }

    /// 読み上げで、切った本文を広げる操作。切っていなければnil。
    func readMoreAccessibilityAction() -> UIAccessibilityCustomAction? {
        guard isBodyTruncated, content?.truncationEnding == .readMore else { return nil }
        return UIAccessibilityCustomAction(name: ReadMoreButton.title) { [weak self] _ in
            self?.onExpandBody?()
            return true
        }
    }

    /// 読み上げで、警告と注意書きを開閉する操作。出しているボックスの分だけ返す。
    func spoilerAccessibilityActions() -> [UIAccessibilityCustomAction] {
        content?.shownBoxes.map { box in
            UIAccessibilityCustomAction(name: SpoilerView.toggleTitle(isCollapsed: box.isCollapsed, kind: box.kind)) { [weak self] _ in
                self?.onToggleSpoiler?(box.kind)
                return true
            }
        } ?? []
    }

    /// 読み上げる文。警告と注意書きがあれば先に読み、折りたたんでいる間は本文を読まない。フィルターの注記は別の要素なので含めない。
    var accessibilityText: String {
        guard let content else { return "" }
        let boxes = content.shownBoxes.flatMap { box in
            switch box.kind {
            case .contentWarning: [PostTexts.contentWarningLabel, box.text.stringSpeakingListSeparators]
            // ボックスの文字が「フィルター: 名前」なので、重ねて読まない。
            case .filter: [box.text.stringSpeakingListSeparators]
            }
        }
        let parts = boxes + (content.isCollapsed ? [] : [(content.untruncatedText ?? content.text).stringWithoutTranslationMark])
        return parts.filter { !$0.isEmpty }.joinedAsTextList
    }

    /// 行数で切る本文の末尾に、省略記号を出す。本文の段落は折り返しの指定を持ち、そのままでは最後の行が黙って切れるため。
    /// UILabelは、複数行のときの末尾の省略を折り返したうえで最後の行に当てる。
    private static func truncatingTail(_ text: NSAttributedString, when truncates: Bool) -> NSAttributedString {
        guard truncates else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, range, _ in
            guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.lineBreakMode = .byTruncatingTail
            result.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return result
    }

    /// 読み上げで、本文のリンクを開く操作。
    func linkAccessibilityActions() -> [UIAccessibilityCustomAction] {
        guard let text = content?.text, content?.isCollapsed != true else { return [] }
        return LinkLabel.links(in: text).map { text, destination in
            UIAccessibilityCustomAction(name: text) { [weak self] _ in
                self?.onOpenLink?(destination)
                return true
            }
        }
    }
}

// MARK: - 測って置く

extension PostBodyView {
    /// この部品が持つ、投稿の行のレイアウトの部品。
    static let ownedParts: Set<PostLayoutPart> = [.filterWarning, .spoiler, .body, .poll, .media, .linkCard, .quote, .reactions, .filterNote, .actionBar]

    /// 本文の右に小さく出す添付ファイルの一辺。出さなければnil。
    private var besideMediaSide: CGFloat? {
        guard let media = Self.shown(mediaView)?.content, case .stack(let side) = media.arrangement else { return nil }
        return side
    }

    /// 本文の右に小さく出す添付ファイルを、本文と一緒に置くか。本文を置かないレイアウトでは、添付ファイルの場所に置く。
    private var placesBesideMediaWithBody: Bool {
        (!isPlacedByHost || layoutPlacesBody) && content?.isSingleLine != true
    }

    /// 部品を`width`の中で測る。出さない部品はnil。決まりはdocs/post-layout.mdにある。
    func measure(_ part: PostLayoutPart, width: CGFloat) -> StackLayoutMeasure? {
        switch part {
        case .filterWarning: Self.shown(filterWarningView).map { Self.box($0, width: width) }
        case .spoiler: Self.shown(spoilerView).map { Self.box($0, width: width) }
        case .body: measureBody(width: width)
        case .poll: Self.shown(pollView).map { Self.box($0, width: width) }
        case .media: measureMedia(width: width)
        case .linkCard: Self.shown(cardView).map { StackLayoutMeasure(size: CGSize(width: width, height: $0.intrinsicContentSize.height)) }
        case .quote: Self.shown(embedView).map { Self.box($0, width: width) }
        case .reactions: measureReactions(width: width)
        case .filterNote: measureFilterNote(width: width)
        case .actionBar: Self.shown(actionBarView).map { StackLayoutMeasure(size: CGSize(width: width, height: $0.fittingHeight)) }
        case .contextSymbol, .contextAvatar, .contextText, .avatar, .name, .handle, .time, .visibility, .edited, .spoilerText, .attachmentSymbols, .translationMark: nil
        }
    }

    /// 中で制約を使う部品は、制約で高さを測る。
    private static func box(_ view: UIView, width: CGFloat) -> StackLayoutMeasure {
        let height = view.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return StackLayoutMeasure(size: CGSize(width: width, height: height))
    }

    /// 本文の幅`width`での、ラベルの高さと、ラベルの上下の端から字面までの距離。
    private func measureText(width: CGFloat) -> (height: CGFloat, top: CGFloat, bottom: CGFloat, baseline: CGFloat) {
        guard let content else { return (0, 0, 0, 0) }
        let height = textLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let baselines = textLabel.textKitBaselines(width: width)
        let isTruncated = content.maximumLines > 0
        let lines = textLabel.textKitLineRanges(of: content.text, width: width)
        let top = baselines.first - GlyphMetrics.textTopInset(of: content.text, width: width, firstLine: lines?.first)
        let bottom = baselines.lastFromBottom - GlyphMetrics.textBottomInset(of: content.text, isTruncated: isTruncated, width: width, lastLine: lines?.last)
        return (height, top, bottom, baselines.first)
    }

    /// 本文。本文の右に小さく出す添付ファイルは、本文と一緒に測る。サムネイルの上端は、本文の1行目の字面の上端にそろえる。
    /// 下の間隔は、本文の字面とサムネイルの下端のうち下にあるほうから取り、自分の下端は、本文のラベルとサムネイルの下端のうち下にあるほうにする。
    private func measureBody(width: CGFloat) -> StackLayoutMeasure? {
        if content?.isSingleLine == true {
            guard !textLabel.isHidden else { return nil }
            // 名前と同じく中身の幅で測り、はみ出させる。入りきらない分は、コンテナのはみ出しの扱いで決まる。
            let textWidth = ceil(textLabel.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width)
            let text = measureText(width: max(textWidth, 1))
            textGlyphsInsets = (text.top, text.bottom)
            return StackLayoutMeasure(size: CGSize(width: textWidth, height: text.height), visualTop: text.top, visualBottom: text.bottom, firstBaseline: text.baseline)
        }
        let side = placesBesideMediaWithBody ? besideMediaSide : nil
        guard !textLabel.isHidden || side != nil else { return nil }
        let textWidth = side.map { max(width - $0 - (content?.mediaSpacing ?? 0), 0) } ?? width
        let text = textLabel.isHidden ? (height: 0, top: 0, bottom: 0, baseline: 0) : measureText(width: textWidth)
        let baseline: CGFloat? = textLabel.isHidden ? nil : text.baseline
        textGlyphsInsets = (text.top, text.bottom)
        guard let side else {
            return StackLayoutMeasure(size: CGSize(width: width, height: text.height), visualTop: text.top, visualBottom: text.bottom, firstBaseline: baseline)
        }
        let mediaTop = textLabel.isHidden ? 0 : text.top
        let height = max(text.height, mediaTop + side)
        let partsBottom = max(textLabel.isHidden ? 0 : text.height - text.bottom, mediaTop + side)
        return StackLayoutMeasure(size: CGSize(width: width, height: height), visualTop: textLabel.isHidden ? 0 : text.top, visualBottom: height - partsBottom, firstBaseline: baseline)
    }

    private func measureMedia(width: CGFloat) -> StackLayoutMeasure? {
        guard let media = Self.shown(mediaView)?.content, let aspectRatio = media.aspectRatio else { return nil }
        switch media.arrangement {
        case .grid: return StackLayoutMeasure(size: CGSize(width: width, height: width / aspectRatio))
        case .strip(let side): return StackLayoutMeasure(size: CGSize(width: width, height: side))
        case .stack(let side):
            guard !placesBesideMediaWithBody else { return nil }
            return StackLayoutMeasure(size: CGSize(width: width, height: side))
        }
    }

    private func measureReactions(width: CGFloat) -> StackLayoutMeasure? {
        guard let view = Self.shown(reactionsView) else { return nil }
        view.widthHint = width
        return StackLayoutMeasure(size: CGSize(width: width, height: view.height(forWidth: width)))
    }

    /// フィルターの注記。上の間隔は字面から取り、自分の下端は最後の行の字面の下端にする。
    private func measureFilterNote(width: CGFloat) -> StackLayoutMeasure? {
        guard let label = Self.shown(filterNoteLabel), let note = label.attributedText, note.length > 0 else { return nil }
        let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let font = RichTextRenderer.textFont(in: note, range: NSRange(location: 0, length: note.length)) ?? label.font ?? .preferredFont(forTextStyle: .footnote)
        let firstBaseline = font.ascender
        let lastBaseline = size.height + font.descender
        filterNoteGlyphsTop = firstBaseline - GlyphMetrics.textTopInset(of: note)
        let height = lastBaseline + GlyphMetrics.textBottomInset(of: note)
        return StackLayoutMeasure(size: CGSize(width: width, height: height), visualTop: filterNoteGlyphsTop, firstBaseline: firstBaseline)
    }

    /// 部品を自身の座標系のフレームに配置する。フレームのない部品は動かさない。
    /// - Parameter bodyOverflow: 本文がコンテナの枠からはみ出したときの見せ方。本文のラベルの座標系で書く。
    func place(_ frames: [PostLayoutPart: CGRect], bodyOverflow: StackLayoutOverflow? = nil) {
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 1
        func aligned(_ rect: CGRect) -> CGRect {
            rect.pixelAligned(scale: scale)
        }
        let views: [(PostLayoutPart, UIView?)] = [
            (.filterWarning, filterWarningView), (.spoiler, spoilerView), (.poll, pollView), (.linkCard, cardView),
            (.quote, embedView), (.reactions, reactionsView), (.actionBar, actionBarView),
        ]
        for (part, view) in views {
            guard let view, !view.isHidden, let frame = frames[part] else { continue }
            view.frame = aligned(frame)
        }
        if let label = Self.shown(filterNoteLabel), let frame = frames[.filterNote] {
            let height = label.sizeThatFits(CGSize(width: frame.width, height: .greatestFiniteMagnitude)).height
            label.frame = aligned(CGRect(origin: frame.origin, size: CGSize(width: frame.width, height: height)))
        }
        if let frame = frames[.media], let mediaView = Self.shown(mediaView) {
            if let side = besideMediaSide {
                mediaView.frame = aligned(CGRect(x: frame.maxX - side, y: frame.minY, width: side, height: side))
            } else {
                mediaView.frame = aligned(frame)
            }
        }
        if let frame = frames[.body] {
            let side = placesBesideMediaWithBody ? besideMediaSide : nil
            let textWidth = side.map { max(frame.width - $0 - (content?.mediaSpacing ?? 0), 0) } ?? frame.width
            if !textLabel.isHidden {
                let height = textLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height
                textLabel.frame = aligned(CGRect(x: frame.minX, y: frame.minY, width: textWidth, height: height))
            }
            LayoutOverflowMask.apply(bodyOverflow, to: textLabel.layer, using: textOverflowMask)
            textLabel.visibleBounds = bodyOverflow?.visible
            if let side, let mediaView = Self.shown(mediaView) {
                let top = textLabel.isHidden ? 0 : textGlyphsInsets.top
                mediaView.frame = aligned(CGRect(x: frame.maxX - side, y: frame.minY + top, width: side, height: side))
            }
        }
    }

    /// 通知の行で、今の並べ方のまま中身を縦に並べる形（docs/notification-display.md）。間隔は中身が持つ値で取る。
    private var standaloneNode: StackLayoutNode<PostLayoutPart> {
        let content = content
        let boxSpacing = (content?.spoiler ?? content?.filterWarning)?.bodySpacing ?? 0
        typealias Child = StackLayoutChild<PostLayoutPart>
        return .stack(StackLayoutStack(axis: .vertical, children: [
            Child(.part(.filterWarning)),
            Child(.part(.spoiler), spacingBefore: content?.filterWarning?.bodySpacing ?? 0),
            Child(.stack(StackLayoutStack(axis: .vertical, children: [
                Child(.part(.body)),
                Child(.part(.poll), spacingBefore: content?.pollSpacing ?? 0),
                Child(.part(.media), spacingBefore: content?.mediaSpacing ?? 0),
                Child(.part(.linkCard), spacingBefore: content?.cardSpacing ?? 0),
                Child(.part(.quote), spacingBefore: content?.embedSpacing ?? 0),
            ])), spacingBefore: boxSpacing),
            Child(.part(.reactions), spacingBefore: content?.reactionsSpacing ?? 0),
            Child(.part(.filterNote), spacingBefore: content?.filterNoteSpacing ?? 0),
            Child(.part(.actionBar), spacingBefore: content?.actionBarSpacing ?? 0),
        ]))
    }

    private func standaloneLayout(width: CGFloat) -> StackLayoutResult<PostLayoutPart>? {
        StackLayout.layout(standaloneNode, width: width) { [self] part, width in measure(part, width: width) }
    }

    /// 自分で並べるときの、幅`width`での高さ。上の端は中身の視覚上の上端にする。
    private func standaloneHeight(width: CGFloat) -> CGFloat {
        guard let measure = standaloneLayout(width: width)?.measure else { return 0 }
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 1
        return ((measure.size.height - measure.visualTop) * scale).rounded() / scale
    }

    /// 投稿の行が並べるときは、行全体を覆って置かれるので、部品のない場所のタッチは行に渡す。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self && isPlacedByHost ? nil : hit
    }

    override var intrinsicContentSize: CGSize {
        guard !isPlacedByHost, let width = standaloneWidth else { return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }
        return CGSize(width: UIView.noIntrinsicMetric, height: standaloneHeight(width: width))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: standaloneHeight(width: standaloneWidth ?? size.width))
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority, verticalFittingPriority: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: standaloneHeight(width: targetSize.width))
    }
}

extension CGRect {
    /// 4辺をピクセル境界に揃えた矩形。制約で並べたときと同じく、端を近いピクセルに寄せる。
    func pixelAligned(scale: CGFloat) -> CGRect {
        let minX = (minX * scale).rounded() / scale
        let minY = (minY * scale).rounded() / scale
        let maxX = (maxX * scale).rounded() / scale
        let maxY = (maxY * scale).rounded() / scale
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
