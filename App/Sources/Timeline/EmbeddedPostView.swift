import SciaCore
import TextKit2Label
import UIKit

/// 投稿の本文の下に置く、ほかの投稿のカード。Mastodonの引用と、fxtwitterから読んだXの投稿に使う。決まりは`docs/quote.md`、`docs/link-card.md`、`docs/quote-layout.md`。
///
/// 中のパーツ（アバター、名前、ハンドル、フィルターの警告、注意書き、本文、添付ファイル、補足の1行）は、引用のレイアウトに従って、レイアウトエンジンで並べる。
/// 引用元を出せないときは、アバター、名前、ハンドルを出さず、理由の1行だけを本文として出す。
/// 添付ファイルを重ねて出すときは、本文の右に置き、本文はその分をあけて折り返す。決まりは`docs/timeline-media.md`。
/// カードのどこかがタップされたら、置く側が決めた先を開く。アバター、注意書き、サムネイル、本文のリンク、有効な補足の行のタップは、並べた部品が受ける。
final class EmbeddedPostView: UIButton {
    struct Content: Equatable {
        /// 本文と添付ファイルの下に並べる1行。引用元の投票や、引用元がさらに引用していることを示す。
        struct Note: Equatable {
            var text: NSAttributedString
            /// 選択できる表示にし、選択をカードに渡さず受ける。
            var isPressable: Bool
        }

        /// 本文の自動翻訳の状態と、原文と訳文を置き換える動きの値。決まりはdocs/auto-translation.mdの「見せ方」にある。
        struct Translation: Equatable {
            /// 本文が訳文。falseなら、訳文を待っている原文。
            var isTranslated: Bool
            var wipeDuration: TimeInterval
            var shiftDuration: TimeInterval
            var wordDuration: TimeInterval
            var fadeWidth: Double
        }

        /// 中身を見分ける。リンクカードから替わったのが同じカードかを比べるのに使う。
        var id: String
        /// 作者のアバター。出さないか、出せない引用ではnil。
        var avatar: AvatarView.Content?
        /// 作者の名前とハンドル。出さないか、出せない引用ではnil。
        var name: NSAttributedString?
        var handle: NSAttributedString?
        /// 読み上げる名前、ハンドル、本文。ほかの文字のコンテナのインラインの子にしても、それぞれの部品として読むため、つなぐ前の文字を持つ。nilなら描く文字を読む。
        var spokenName: String?
        var spokenHandle: String?
        var spokenBody: String?
        /// 折り返して描く名前とハンドル（レイアウトの「折り返さない」を外したもの）。
        var wrappingParts: Set<QuoteLayoutPart> = []
        /// 名前とハンドルを切る行数。切らない部品は入れない。
        var textTruncations: [QuoteLayoutPart: BodyTruncation] = [:]
        /// 名前とハンドルを切った、最後の行の末尾の扱い。
        var textEndings: [QuoteLayoutPart: LayoutTextEnding] = [:]
        /// 名前とハンドルを「ぼかす」で切ったときの、最後の行の文字の末尾を薄くする幅。
        var textFadeWidths: [QuoteLayoutPart: CGFloat] = [:]
        /// アバターを選択してプロフィールを開けるか。
        var opensAccount = false
        var avatarSize: CGFloat
        /// フィルターの警告。折りたたんでいる間は、注意書き、本文、添付ファイル、補足の行を出さない。
        var filterWarning: SpoilerView.Content?
        /// 注意書き。折りたたんでいる間に本文から下を出すかは、レイアウトの「表示」で決める（docs/quote-layout.mdの「出すかどうか」）。
        var spoiler: SpoilerView.Content?
        /// フィルターの警告で、注意書きから下を折りたたんでいる。
        var isCollapsedByFilter: Bool {
            filterWarning?.isCollapsed == true
        }
        var text: NSAttributedString
        /// 翻訳のアイコンをボックスとして配置したときの大きさを決める、本文の書体と倍率。
        var translationMarkFont: UIFont?
        var translationMarkScale: CGFloat = 1
        /// 本文が訳文か、訳文を待っているなら、その状態。`text`の先頭の空き（`RichTextRenderer.marksTranslation`）に、翻訳のマークを重ねる。
        var translation: Translation?
        /// 長い本文を切って「続きを読む」を出す行数。nilなら切らない。
        var truncation: BodyTruncation?
        /// 切った本文の最後の行の末尾の扱い。「続きを読む」のときだけ、その場で広げられる。
        var truncationEnding = LayoutTextEnding.readMore
        /// 本文を「ぼかす」で切ったときの、最後の行の文字の末尾を薄くする幅。
        var truncationFadeWidth = CGFloat(LayoutOverflow.defaultFadeWidth)
        /// 添付ファイルがなければnil。
        var media: MediaGridView.Content?
        var notes: [Note] = []
        /// カードを選択して開けるか。開けなければ選択を受けず、行に渡す。
        var isPressable = true
        /// 読み上げで、カードを選択する操作の名前。
        var openActionName: String
        /// カードの内側の余白。
        var padding: NSDirectionalEdgeInsets
        /// 本文の右に出すサムネイルと本文のあいだと、補足の行どうしのあいだ。部品の中の間隔なので、レイアウトでは決めない。
        var innerSpacing: CGFloat
        /// 部品の並べ方（docs/quote-layout.md）。注意書きの開閉で出さない子は外してある。
        var layout: QuoteLayout
        /// レイアウトの間隔の段の長さ。
        var levelSpacing: [SpacingScale.Level: CGFloat]
        /// リンクカードから替わったときに、カードをフェードインさせる時間。
        var transitionDuration: TimeInterval

        /// エンジンで並べる形。
        var layoutNode: StackLayoutNode<QuoteLayoutPart> {
            layout.stackNode { levelSpacing[$0] ?? CGFloat($0.value()) }
        }
    }

    /// サムネイルがタップされたときに、何番目の添付ファイルかと、並べているビューを渡して呼ぶ。
    var onSelectMedia: ((Int, MediaGridView) -> Void)?
    /// 閲覧注意のぼかしが選択されたときに呼ぶ。
    var onRevealMedia: (() -> Void)?
    /// 本文のリンクがタップされたときに、その行き先を渡して呼ぶ。
    var onOpenLink: ((RichText.LinkDestination) -> Void)?
    /// 作者のアバターがタップされたときに呼ぶ。
    var onOpenAccount: (() -> Void)?
    /// 作者のアバターのタップと長押し。渡すと、タップは`onOpenAccount`の代わりにこれで行い、長押しではその人のユーザーのメニューか、選んだ操作を行う。
    /// 決まりはdocs/object-actions.mdにある。読み上げの操作は、`onOpenAccount`のまま。
    var accountTarget: (any ObjectActionTarget)? {
        didSet { accountInteraction?.target = accountTarget }
    }
    private var accountInteraction: ObjectInteraction?
    /// 注意書きかフィルターの警告が選択されたときに、選択したボックスの種類を渡して呼ぶ。開閉した状態を持つのは置く側で、適用し直すまで表示は変わらない。
    var onToggleSpoiler: ((PostBodyContent.Spoiler.Kind) -> Void)?
    /// 選択できる補足の行がタップされたときに、何番目の行かを渡して呼ぶ。
    var onSelectNote: ((Int) -> Void)?
    /// 切った本文の「続きを読む」が選択されたときに呼ぶ。広げた状態を持つのは置く側で、適用し直すまで表示は変わらない。
    var onExpandBody: (() -> Void)?
    /// 名前とハンドルの「続きを読む」がタップされたときに、部品を渡して呼ぶ。
    var onExpandText: ((QuoteLayoutPart) -> Void)?

    private let avatarView: AvatarView
    /// アバターを入れるコンテナビュー。コンテナからはみ出してクリッピングした部分を、ヒット領域からも外す。
    private let avatarOverflowView = LayoutOverflowView()
    private let nameLabel = LinkLabel()
    private let handleLabel = LinkLabel()
    private let filterWarningView = SpoilerView()
    private let spoilerView = SpoilerView()
    private let textLabel = LinkLabel()
    /// 本文を測るためのラベル。ウィンドウに載せない。描くラベルは、訳文との置き換えの動きを始めるまで前の文字列の大きさを返すため、新しい本文の高さはこちらで測る。
    private let measuringLabel = LinkLabel()
    /// 本文の先頭の空きに重ねる、翻訳のマーク。
    private let translationMark = TranslationMarkView()
    private let mediaView: MediaGridView
    private var noteViews: [NoteRow] = []
    private(set) var content: Content?
    private lazy var summaryElement = UIAccessibilityElement(accessibilityContainer: self)
    /// 最後に並べた幅と、その結果。同じ幅で測り直さない。
    private var cachedLayout: (width: CGFloat, result: StackLayoutResult<QuoteLayoutPart>?)?
    /// 最後に測った本文の、ラベルの上端から字面の上端までと、ラベルの下端から字面の下端まで。プレビューで本文の字面のフレームを示すのに使う。
    private var textGlyphsInsets: (top: CGFloat, bottom: CGFloat) = (0, 0)
    /// コンテナからはみ出した部品を切ったりぼかしたりするマスク。
    private let overflowMasks: [QuoteLayoutPart: CAGradientLayer] = Dictionary(uniqueKeysWithValues: QuoteLayoutPart.allCases.map { ($0, CAGradientLayer()) })

    /// 名前、注意書き、本文のアニメーションするカスタム絵文字を動かすときに、アニメーション版を読み込むストア。nilなら動かさない。
    var emojiImages: EmojiImageStore<UIImage>? {
        get { textLabel.emojiImages }
        set {
            textLabel.emojiImages = newValue
            nameLabel.emojiImages = newValue
            handleLabel.emojiImages = newValue
            spoilerView.emojiImages = newValue
        }
    }

    /// 表示中のサムネイル。ビューアの拡大と縮小の起点を探すときに使う。
    var mediaGrid: MediaGridView? {
        mediaView.isHidden ? nil : mediaView
    }

    /// 本文のリンクのタップで、タップと長押しの設定によらず、いつも開く（`LinkLabel.opensLinksOnTapOnly`）。
    var opensLinksOnTapOnly: Bool {
        get { textLabel.opensLinksOnTapOnly }
        set {
            for label in [textLabel, nameLabel, handleLabel] {
                label.opensLinksOnTapOnly = newValue
            }
        }
    }

    init(store: MediaImageStore<UIImage>, avatarImages: AvatarImageStore<UIImage>) {
        mediaView = MediaGridView(store: store)
        avatarView = AvatarView(store: avatarImages)
        super.init(frame: .zero)
        layer.cornerRadius = MediaGridView.cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        // 読み上げでは、カードそのものではなく、まとめた要素とサムネイル、選択できる補足の行を読む。
        isAccessibilityElement = false
        for (label, part) in [(nameLabel, QuoteLayoutPart.name), (handleLabel, .handle)] {
            // 本文と同じく、切った行の“…”と、文字の中の翻訳のアイコンの空きの位置を、並べた行数のまま描く。
            label.drawsWithTextKit = true
            label.onExpand = { [weak self] in self?.onExpandText?(part) }
            // 本文をインラインの子にしたときは、本文のリンクもこのラベルの中にある。リンクと「続きを読む」の外のタップは、カードのボタンが受ける。
            label.onTapLink = { [weak self] destination in self?.onOpenLink?(destination) }
        }
        // 投稿の本文と同じくTextKit 2で描き、大きくした絵文字の行を絵の高さにする。文字列を入れる前に切り替える。
        textLabel.drawsWithTextKit = true
        textLabel.numberOfLines = 0
        measuringLabel.drawsWithTextKit = true
        measuringLabel.numberOfLines = 0
        // 本文はリンクの上だけ選択を受ける。リンクの外の選択は、カードのボタンが受ける。
        textLabel.onTapLink = { [weak self] destination in self?.onOpenLink?(destination) }
        textLabel.onExpand = { [weak self] in self?.onExpandBody?() }
        avatarView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(avatarTapped)))
        accountInteraction = ObjectInteraction(on: avatarView, tapsSelf: false, lift: .shape)
        filterWarningView.addAction(UIAction { [weak self] _ in self?.onToggleSpoiler?(.filter) }, for: .touchUpInside)
        spoilerView.addAction(UIAction { [weak self] _ in self?.onToggleSpoiler?(.contentWarning) }, for: .touchUpInside)
        // 部品は、制約ではなくレイアウトのエンジンで並べる（docs/quote-layout.md）。
        avatarOverflowView.addSubview(avatarView)
        for view in [avatarOverflowView, nameLabel, handleLabel, filterWarningView, spoilerView, textLabel, mediaView] as [UIView] {
            addSubview(view)
        }
        addSubview(translationMark)
        mediaView.onSelect = { [weak self] index in
            guard let self else { return }
            self.onSelectMedia?(index, self.mediaView)
        }
        mediaView.onReveal = { [weak self] in self?.onRevealMedia?() }
        updateBorderColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self, UITraitDisplayScale.self]) { (self: Self, _) in
            self.updateBorderColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func avatarTapped(_ gesture: UITapGestureRecognizer) {
        guard let accountTarget, let view = gesture.view else {
            openAccount()
            return
        }
        accountTarget.perform(.tap, in: view, at: gesture.location(in: view))
    }

    private func openAccount() {
        onOpenAccount?()
    }

    func apply(_ content: Content) {
        guard content != self.content else { return }
        isApplying = true
        defer { isApplying = false }
        let previous = self.content
        self.content = content
        cachedLayout = nil
        let previousTranslation = previous?.id == content.id ? previous?.translation : nil
        // 原文と訳文を置き換える動きの値。置き換えなければnil。
        let replacement = previous?.id == content.id && (previousTranslation?.isTranslated ?? false) != (content.translation?.isTranslated ?? false)
            ? content.translation ?? previousTranslation : nil
        // 使い回されて別のカードに替わったら、前のカードの置き換えの動きを残さない。
        if previous?.id != content.id {
            textLabel.cancelTextReplacement()
            cancelShiftBelowText()
        }
        // 並べ直すと部品の位置が変わるので、その前に今の位置を記録する。
        if let replacement {
            prepareShiftBelowText(duration: replacement.shiftDuration)
        }
        if let avatar = content.avatar {
            avatarView.apply(avatar)
        }
        avatarView.isUserInteractionEnabled = content.opensAccount
        for (label, part, text) in [(nameLabel, QuoteLayoutPart.name, content.name), (handleLabel, .handle, content.handle)] {
            let wraps = content.wrappingParts.contains(part)
            label.numberOfLines = wraps ? 0 : 1
            label.truncationEnding = wraps ? content.textEndings[part] ?? .readMore : .clip
            label.truncationFadeWidth = content.textFadeWidths[part] ?? CGFloat(LayoutOverflow.defaultFadeWidth)
            label.truncation = wraps ? content.textTruncations[part] : nil
            label.attributedText = text
        }
        if let box = content.filterWarning {
            filterWarningView.apply(box)
        }
        if let box = content.spoiler {
            spoilerView.apply(box)
        }
        if let media = content.media {
            mediaView.apply(media)
        }
        if let replacement {
            textLabel.prepareTextReplacement(duration: replacement.wipeDuration, shiftDuration: replacement.shiftDuration, wordDuration: replacement.wordDuration, fadeWidth: replacement.fadeWidth)
        }
        textLabel.attributedText = content.text
        textLabel.truncation = content.truncation
        textLabel.truncationEnding = content.truncationEnding
        textLabel.truncationFadeWidth = content.truncationFadeWidth
        measuringLabel.attributedText = content.text
        measuringLabel.truncation = content.truncation
        measuringLabel.truncationEnding = content.truncationEnding
        measuringLabel.truncationFadeWidth = content.truncationFadeWidth
        while noteViews.count < content.notes.count {
            let row = NoteRow()
            let index = noteViews.count
            row.addAction(UIAction { [weak self] _ in self?.onSelectNote?(index) }, for: .touchUpInside)
            addSubview(row)
            noteViews.append(row)
        }
        for (index, row) in noteViews.enumerated() where content.notes.indices.contains(index) {
            row.apply(content.notes[index])
        }
        // 本文を出さないレイアウトでは、翻訳のマークも出さない。
        let showsBody = !content.isCollapsedByFilter && content.layout.parts.contains(.body)
        let marksText = (showsBody && content.text.hasTranslationMark) || content.name?.hasTranslationMark == true || content.handle?.hasTranslationMark == true
        let pulses: Bool? = !marksText && !placesTranslationMarkBox(content) ? nil : content.translation.map { !$0.isTranslated }
        translationMark.apply(pulses: pulses, keepsPulse: previousTranslation?.isTranslated == false)
        // 置き換えの動きの準備（`prepareTextReplacement`）は、ウィンドウに載っているとき並べ直しを起こし、前の本文で測った結果を残すので、当て終えてから捨てる。
        cachedLayout = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        updateAccessibility(for: content)
    }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? .systemFill : nil }
    }

    /// カードを選択できないときは、選択できる部品の外の選択を受けず、行に渡す。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self && content?.isPressable == false ? nil : view
    }

    /// 読み上げでは、作者、注意書き、本文を1つの要素として読み、カードを開く、プロフィール、注意書きの開閉、リンクを、その要素の操作にする。
    /// サムネイルと選択できる補足の行は、別の要素のまま残す。
    private func updateAccessibility(for content: Content) {
        // 読み上げるものは、画面に出す部品と同じにする。どれを出すかは、注意書きの開閉を当てたレイアウトと、フィルターの警告で決まる。
        let placed = Set(content.layout.parts)
        let readsBody = !content.isCollapsedByFilter && placed.contains(.body)
        let readsNotes = !content.isCollapsedByFilter && placed.contains(.note)
        let boxes = [content.filterWarning, content.isCollapsedByFilter ? nil : content.spoiler].compactMap(\.self)
        var parts = [content.spokenName ?? content.name?.string, content.spokenHandle ?? content.handle?.string]
        for box in boxes {
            parts += [box.kind == .contentWarning ? PostTexts.contentWarningLabel : nil, box.text.stringSpeakingListSeparators]
        }
        if readsBody {
            parts.append(content.spokenBody ?? content.text.stringWithoutTranslationMark)
        }
        if readsNotes {
            parts += content.notes.filter { !$0.isPressable }.map(\.text.string)
        }
        summaryElement.accessibilityLabel = parts.compactMap(\.self).filter { !$0.isEmpty }.joinedAsTextList
        var actions: [UIAccessibilityCustomAction] = []
        if content.isPressable {
            actions.append(UIAccessibilityCustomAction(name: content.openActionName) { [weak self] _ in
                self?.sendActions(for: .primaryActionTriggered)
                return true
            })
        }
        if let name = content.spokenName ?? content.name?.string, content.opensAccount {
            actions.append(UIAccessibilityCustomAction(name: PostTexts.openProfile(name: name)) { [weak self] _ in
                self?.openAccount()
                return true
            })
        }
        for box in boxes {
            actions.append(UIAccessibilityCustomAction(name: SpoilerView.toggleTitle(isCollapsed: box.isCollapsed, kind: box.kind)) { [weak self] _ in
                self?.onToggleSpoiler?(box.kind)
                return true
            })
        }
        if readsBody {
            actions += LinkLabel.links(in: content.text).map { text, destination in
                UIAccessibilityCustomAction(name: text) { [weak self] _ in
                    self?.onOpenLink?(destination)
                    return true
                }
            }
        }
        if !textLabel.isHidden, textLabel.isTruncatedByLength, textLabel.truncationEnding == .readMore {
            actions.append(UIAccessibilityCustomAction(name: ReadMoreButton.title) { [weak self] _ in
                self?.onExpandBody?()
                return true
            })
        }
        actions += [(nameLabel, QuoteLayoutPart.name), (handleLabel, .handle)].compactMap { label, part in
            label.readMoreAccessibilityAction(partTitle: QuoteLayoutEditorTexts.title(of: part))
        }
        // 本文を切っているかと、サムネイルと補足の行を出すかは並べるまで分からないので、並べたあとに変わったら作り直す（`layoutSubviews`）。
        accessibilityReflectsTruncation = !textLabel.isHidden && textLabel.isTruncatedByLength
        accessibilityReflectedTextTruncations = truncatedTextLabels
        summaryElement.accessibilityCustomActions = actions
        setNeedsLayout()
        let elements: [UIView] = [mediaGrid].compactMap(\.self) + noteViews.filter { !$0.isHidden && $0.isUserInteractionEnabled }
        accessibilityReflectedElements = elements.map(ObjectIdentifier.init)
        accessibilityElements = [summaryElement] + elements
    }

    /// 読み上げの要素を作ったときに並べた、サムネイルと有効な補足の行。並べ直して出入りしたら作り直す。
    private var accessibilityReflectedElements: [ObjectIdentifier] = []

    /// 今出している、読み上げの要素にするサムネイルと有効な補足の行。
    private var shownAccessibilityElements: [ObjectIdentifier] {
        ([mediaGrid].compactMap(\.self) + noteViews.filter { !$0.isHidden && $0.isUserInteractionEnabled }).map(ObjectIdentifier.init)
    }

    /// 読み上げの要素を作ったときに、本文を切っていたか。
    private var accessibilityReflectsTruncation = false
    /// 読み上げの要素を作ったときに、名前とハンドルのどれを切って「続きを読む」を出していたか。
    private var accessibilityReflectedTextTruncations: [Bool] = []

    /// 名前とハンドルを、切って「続きを読む」を出しているか。
    private var truncatedTextLabels: [Bool] {
        [nameLabel, handleLabel].map { $0.readMoreAccessibilityAction(partTitle: nil) != nil }
    }
    /// 最後に高さを求め直した幅。幅が変わったら、制約で置かれたときの高さを求め直させる。
    private var intrinsicWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        if intrinsicWidth != bounds.width {
            intrinsicWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
        let padding = content?.padding ?? .zero
        let result = layoutResult(width: bounds.width)
        let origin = CGPoint(x: padding.leading, y: padding.top - (result?.measure.visualTop ?? 0))
        place((result?.frames ?? [:]).mapValues { $0.offsetBy(dx: origin.x, dy: origin.y) }, overflows: result?.overflows ?? [:], origin: origin)
        if let content, (!textLabel.isHidden && textLabel.isTruncatedByLength != accessibilityReflectsTruncation) || shownAccessibilityElements != accessibilityReflectedElements
            || truncatedTextLabels != accessibilityReflectedTextTruncations {
            updateAccessibility(for: content)
        }
        summaryElement.accessibilityFrameInContainerSpace = bounds
        // 翻訳のアイコンは、ボックスとして配置していればそのフレームに、文字の中に置いていれば、その空きを持つラベルの上に重ねる。
        if let frame = result?.frames[.translationMark] {
            translationMark.frame = frame.offsetBy(dx: origin.x, dy: origin.y).pixelAligned(scale: displayScale)
        } else if let host = [textLabel, nameLabel, handleLabel].first(where: { !$0.isHidden && $0.attributedText?.hasTranslationMark == true }) {
            translationMark.layout(over: host, in: self)
        }
        // 中身を当てている途中の並べ直しでは、まだ前の中身で並べているので、待っている動きを始めない。
        if !isApplying {
            startPendingShiftBelowText()
        }
    }

    /// 中身を当てている途中。置き換えの動きの準備（`prepareTextReplacement`）が、その途中で並べ直しを起こす。
    private var isApplying = false

    /// 本文を入れ替える前の、本文より下の部品の位置とカードの高さ。次に並べたときに、そこから新しい位置と高さへ動かす。
    private var pendingShiftBelowText: (views: [(UIView, CGFloat)], height: CGFloat, duration: TimeInterval)?

    private func prepareShiftBelowText(duration: TimeInterval) {
        guard window != nil, duration > 0, !UIAccessibility.isReduceMotionEnabled, !textLabel.isHidden else { return }
        let below = subviews.filter { $0 !== textLabel && $0 !== translationMark && !$0.isHidden && $0.frame.minY >= textLabel.frame.maxY - 1 }
        pendingShiftBelowText = (below.map { ($0, $0.frame.minY) }, bounds.height, duration)
        setNeedsLayout()
    }

    /// 置き換えの動きに付けるキーの先頭。動きの途中にまた置き換わったら、前の動きに足し合わせるので、キーは動きごとに変える。
    private static let shiftKeyPrefix = "textReplacementShift"
    private var shiftCount = 0

    private func addShift(_ animation: CAAnimation, to layer: CALayer) {
        shiftCount += 1
        layer.add(animation, forKey: "\(Self.shiftKeyPrefix)\(shiftCount)")
    }

    private func cancelShiftBelowText() {
        pendingShiftBelowText = nil
        for layer in [layer] + subviews.map(\.layer) {
            for key in layer.animationKeys() ?? [] where key.hasPrefix(Self.shiftKeyPrefix) {
                layer.removeAnimation(forKey: key)
            }
        }
    }

    /// 本文より下の部品とカードの下端を、前の位置から今の位置へ動かす。本文の段落の文字と、カードより下の部品と、同じスプリングで動かす。
    private func startPendingShiftBelowText() {
        guard let (views, oldHeight, duration) = pendingShiftBelowText else { return }
        pendingShiftBelowText = nil
        for (view, oldMinY) in views {
            let shift = view.frame.minY - oldMinY
            guard !view.isHidden, abs(shift) > 0.5 else { continue }
            let move = CASpringAnimation.rowSpring(keyPath: "position", duration: duration)
            move.isAdditive = true
            move.fromValue = CGPoint(x: 0, y: -shift)
            move.toValue = CGPoint.zero
            addShift(move, to: view.layer)
        }
        let growth = bounds.height - oldHeight
        guard abs(growth) > 0.5 else { return }
        // カードは上端を保ったまま伸び縮みするので、高さと、高さの半分だけ動く中心を一緒に動かす。
        let resize = CASpringAnimation.rowSpring(keyPath: "bounds.size.height", duration: duration)
        resize.isAdditive = true
        resize.fromValue = -growth
        resize.toValue = 0
        addShift(resize, to: layer)
        let move = CASpringAnimation.rowSpring(keyPath: "position.y", duration: duration)
        move.isAdditive = true
        move.fromValue = -growth / 2
        move.toValue = 0
        addShift(move, to: layer)
    }

    /// 「外観」の「投稿」と「外観」の「引用」のプレビューで、UIパーツの場所を示すためのフレーム。`space`の座標で返す。
    func previewFrames(in space: UIView) -> AppearancePreviewFrames {
        var frames: AppearancePreviewFrames = [
            .xPost: previewFrame(in: space),
            .xPostAvatar: avatarOverflowView.isHidden ? nil : avatarView.previewFrame(in: space),
            .xPostName: glyphsFrame(of: nameLabel, in: space),
            .xPostHandle: glyphsFrame(of: handleLabel, in: space),
            .xPostBody: textGlyphsFrame(in: space),
            .xPostTranslationMark: translationMark.isHidden ? nil : [translationMark.convert(translationMark.bounds, to: space)],
        ].compactMapValues(\.self)
        // 本文の右に重ねたサムネイルには、本文とのあいだが横のgapとして効くので、別の部品として示す。
        if let grid = mediaGrid {
            frames[grid.content?.isStacked == true ? .xPostBesideMedia : .xPostMedia] = grid.previewFrame(in: space)
        }
        let header = [avatarOverflowView, nameLabel, handleLabel].filter { !$0.isHidden }.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        if !header.isNull {
            frames[.xPostHeader] = [convert(header, to: space)]
        }
        if let box = previewFrame(in: space)?.first {
            let padding = content?.padding ?? .zero
            frames[.xPostPaddingTop] = [CGRect(x: box.minX, y: box.minY, width: box.width, height: padding.top)]
            frames[.xPostPaddingBottom] = [CGRect(x: box.minX, y: box.maxY - padding.bottom, width: box.width, height: padding.bottom)]
            frames[.xPostPaddingLeading] = [CGRect(x: box.minX, y: box.minY, width: padding.leading, height: box.height)]
            frames[.xPostPaddingTrailing] = [CGRect(x: box.maxX - padding.trailing, y: box.minY, width: padding.trailing, height: box.height)]
        }
        return frames
    }

    /// 見本のガイド線（docs/appearance.mdの「ガイド線」）。カードの座標で返す。位置を付けたレイアウトで組んだ見本のほかでは空。
    var stackLayoutGuides: [AppearanceGuide] {
        guard let result = layoutResult(width: bounds.width), !result.guides.isEmpty else { return [] }
        let padding = content?.padding ?? .zero
        return result.guides.map { $0.namingParts().offsetBy(dx: padding.leading, dy: padding.top - result.measure.visualTop) }
    }

    /// 作者の名前かハンドルの、字面のフレーム。
    private func glyphsFrame(of label: LinkLabel, in space: UIView) -> [CGRect]? {
        guard !label.isHidden, (label.attributedText?.length ?? 0) > 0 else { return nil }
        let baselines = label.textKitBaselines(width: max(label.bounds.width, 1))
        let top = label.frame.minY + baselines.first - label.glyphsTopInset
        let bottom = label.frame.maxY - baselines.lastFromBottom + label.glyphsBottomInset
        return [convert(CGRect(x: label.frame.minX, y: top, width: label.frame.width, height: max(bottom - top, 0)), to: space)]
    }

    /// 本文の字面のフレーム。
    private func textGlyphsFrame(in space: UIView) -> [CGRect]? {
        guard !textLabel.isHidden else { return nil }
        let frame = textLabel.frame
        let rect = CGRect(x: frame.minX, y: frame.minY + textGlyphsInsets.top, width: frame.width, height: max(frame.height - textGlyphsInsets.top - textGlyphsInsets.bottom, 0))
        return [convert(rect, to: space)]
    }

    private func updateBorderColor() {
        layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
        layer.borderWidth = 1 / max(traitCollection.displayScale, 1)
    }
}

// MARK: - 測って置く

extension EmbeddedPostView {
    private var displayScale: CGFloat {
        traitCollection.displayScale > 0 ? traitCollection.displayScale : 1
    }

    /// カードの幅`width`で並べた結果。パーツのフレームは、内側の余白の内側を原点にする。
    private func layoutResult(width: CGFloat) -> StackLayoutResult<QuoteLayoutPart>? {
        if let cachedLayout, cachedLayout.width == width { return cachedLayout.result }
        guard let content else { return nil }
        let result = StackLayout.layout(content.layoutNode, width: max(width - content.padding.leading - content.padding.trailing, 0)) { [self] part, width in
            measure(part, width: width)
        }
        cachedLayout = (width, result)
        return result
    }

    /// 幅`width`のカードの高さ。上下の余白は、中身の視覚上の上端と下端（作者の行や本文の字面など）から取る。
    func fittingHeight(width: CGFloat) -> CGFloat {
        guard let content else { return 0 }
        let measure = layoutResult(width: width)?.measure
        let height = (measure?.size.height ?? 0) - (measure?.visualTop ?? 0) - (measure?.visualBottom ?? 0)
        let scale = displayScale
        return ((content.padding.top + content.padding.bottom + max(height, 0)) * scale).rounded() / scale
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority, verticalFittingPriority: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: fittingHeight(width: targetSize.width))
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize) -> CGSize {
        CGSize(width: targetSize.width, height: fittingHeight(width: targetSize.width))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: fittingHeight(width: size.width))
    }

    /// 制約で置かれたときの高さ。幅が決まってから、その幅での高さを返す。
    override var intrinsicContentSize: CGSize {
        guard bounds.width > 0 else { return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }
        return CGSize(width: UIView.noIntrinsicMetric, height: fittingHeight(width: bounds.width))
    }

    /// 本文の右に重ねて出すサムネイルの一辺。本文を置いていて、重ねて出すときだけ。カードは投稿の本文より狭いので、本文の幅を残すよう、中身の幅の半分から間隔を引いた長さまでに縮小し、ピクセル単位に切り下げる。
    private func besideSide(width: CGFloat) -> CGFloat? {
        guard let content, !content.isCollapsedByFilter, content.layout.parts.contains(.body),
              let media = content.media, media.aspectRatio != nil, case .stack(let side) = media.arrangement else { return nil }
        let scale = displayScale
        return (max(min(side, width / 2 - content.innerSpacing), 0) * scale).rounded(.down) / scale
    }

    /// 部品を`width`の中で測る。出さない部品はnil。
    private func measure(_ part: QuoteLayoutPart, width: CGFloat) -> StackLayoutMeasure? {
        guard let content else { return nil }
        let collapsed = content.isCollapsedByFilter
        switch part {
        case .avatar:
            guard content.avatar != nil, content.avatarSize > 0 else { return nil }
            return StackLayoutMeasure(size: CGSize(width: content.avatarSize, height: content.avatarSize))
        case .name, .handle:
            let label = part == .name ? nameLabel : handleLabel
            return content.wrappingParts.contains(part) ? Self.measureWrapping(label, width: width) : Self.measureLine(label)
        case .filterWarning:
            return content.filterWarning == nil ? nil : Self.box(filterWarningView, width: width)
        case .spoiler:
            return content.spoiler == nil || collapsed ? nil : Self.box(spoilerView, width: width)
        case .body: return collapsed ? nil : measureBody(width: width)
        case .media: return collapsed ? nil : measureMedia(width: width)
        case .note: return collapsed ? nil : measureNotes(width: width)
        case .translationMark:
            guard placesTranslationMarkBox(content), let font = content.translationMarkFont else { return nil }
            let piece = RichTextRenderer.translationMarkPiece(font: font, scale: content.translationMarkScale)
            guard let attachment = piece.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment else { return nil }
            return StackLayoutMeasure(size: attachment.bounds.size, firstBaseline: attachment.bounds.maxY)
        }
    }

    /// 文字のコンテナ`part`の、インラインの間隔のフレーム。このビューの座標で返す。
    func inlineGapFrames(of part: QuoteLayoutPart) -> [CGRect] {
        let label: LinkLabel? = switch part {
        case .name: nameLabel
        case .handle: handleLabel
        case .body: textLabel
        default: nil
        }
        return label.map { label in label.inlineGapFrames().map { label.convert($0, to: self) } } ?? []
    }

    /// 翻訳のアイコンを、文字の中ではなくボックスとして配置していて、訳文か訳文を待っている本文を出しているか。
    private func placesTranslationMarkBox(_ content: Content) -> Bool {
        content.translation != nil && !content.isCollapsedByFilter && content.layout.parts.contains(.body)
            && content.layout.parts.contains(.translationMark) && !content.layout.placesInline(.translationMark)
    }

    /// 折り返す名前とハンドル。渡された幅で折り返し、幅は折り返した文字の幅にする。中身の幅で並べる子が、短い文字でも渡された幅をすべて取らないようにする。
    private static func measureWrapping(_ label: EmojiLabel, width: CGFloat) -> StackLayoutMeasure? {
        guard let text = label.attributedText, text.length > 0 else { return nil }
        let fitted = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let measuredWidth = min(ceil(fitted.width), width)
        let baselines = label.textKitBaselines(width: max(measuredWidth, 1))
        return StackLayoutMeasure(
            size: CGSize(width: measuredWidth, height: fitted.height),
            visualTop: baselines.first - label.glyphsTopInset,
            visualBottom: baselines.lastFromBottom - label.glyphsBottomInset,
            firstBaseline: baselines.first
        )
    }

    /// 1行の文字（名前、ハンドル）。中身の幅で測り、入りきらなければコンテナのはみ出しの扱いで決まる。
    private static func measureLine(_ label: EmojiLabel) -> StackLayoutMeasure? {
        guard let text = label.attributedText, text.length > 0 else { return nil }
        let size = label.intrinsicContentSize
        let baselines = label.textKitBaselines(width: max(size.width, 1))
        return StackLayoutMeasure(
            size: size,
            visualTop: baselines.first - label.glyphsTopInset,
            visualBottom: baselines.lastFromBottom - label.glyphsBottomInset,
            firstBaseline: baselines.first
        )
    }

    /// 中で制約を使う部品（注意書き）は、制約で高さを測る。
    private static func box(_ view: UIView, width: CGFloat) -> StackLayoutMeasure {
        let height = view.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return StackLayoutMeasure(size: CGSize(width: width, height: height))
    }

    /// 本文の字面の上下と高さ。`width`で並べた結果から、ラベルの上端から字面の上端まで、ラベルの下端から字面の下端までを、画素にそろえて決める。
    /// そろえないと、字面の上端から置くサムネイルが画素の途中に来て、正方形の高さが幅と1画素ずれる。
    private func measureText(width: CGFloat) -> (height: CGFloat, top: CGFloat, bottom: CGFloat, baseline: CGFloat) {
        guard let content else { return (0, 0, 0, 0) }
        let scale = displayScale
        let height = measuringLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let baselines = measuringLabel.textKitBaselines(width: max(width, 1))
        let lines = measuringLabel.textKitLineRanges(of: content.text, width: max(width, 1))
        let first = (baselines.first * scale).rounded() / scale
        let lastFromBottom = (baselines.lastFromBottom * scale).rounded() / scale
        let topInset = (GlyphMetrics.textTopInset(of: content.text, width: width, firstLine: lines?.first) * scale).rounded() / scale
        let bottomInset = (GlyphMetrics.textBottomInset(of: content.text, width: width, lastLine: lines?.last) * scale).rounded() / scale
        return (height, first - topInset, lastFromBottom - bottomInset, first)
    }

    /// 本文。本文の右にサムネイルを重ねて出すときは、その分をあけて折り返し、サムネイルも本文の部品の中に置く。
    /// 出せない引用では、理由の文を本文として出す。
    private func measureBody(width: CGFloat) -> StackLayoutMeasure? {
        guard let content else { return nil }
        let side = besideSide(width: width)
        let hasText = content.text.length > 0
        guard hasText || side != nil else { return nil }
        let textWidth = side.map { max(width - $0 - content.innerSpacing, 0) } ?? width
        let text = hasText ? measureText(width: textWidth) : (height: 0, top: 0, bottom: 0, baseline: 0)
        textGlyphsInsets = (text.top, text.bottom)
        let baseline: CGFloat? = hasText ? text.baseline : nil
        guard let side else {
            return StackLayoutMeasure(size: CGSize(width: width, height: text.height), visualTop: text.top, visualBottom: text.bottom, firstBaseline: baseline)
        }
        // サムネイルの上端は、本文の1行目の字面の上端にそろえる。本文がなければ、本文の部品の上端に置く。
        let mediaTop = hasText ? text.top : 0
        let height = max(text.height, mediaTop + side)
        let partsBottom = max(hasText ? text.height - text.bottom : 0, mediaTop + side)
        return StackLayoutMeasure(size: CGSize(width: width, height: height), visualTop: hasText ? text.top : 0, visualBottom: height - partsBottom, firstBaseline: baseline)
    }

    /// 添付ファイル。本文の右に重ねて出すときは、本文の部品の中に置くので、ここでは測らない。本文を置かないレイアウトでは、ここに重ねたサムネイルを置く。
    private func measureMedia(width: CGFloat) -> StackLayoutMeasure? {
        guard let content, let media = content.media, let aspectRatio = media.aspectRatio else { return nil }
        if case .stack(let side) = media.arrangement {
            guard besideSide(width: width) == nil else { return nil }
            let scale = displayScale
            let fitted = (max(min(side, width), 0) * scale).rounded(.down) / scale
            return StackLayoutMeasure(size: CGSize(width: width, height: fitted))
        }
        return StackLayoutMeasure(size: CGSize(width: width, height: width / aspectRatio))
    }

    /// 補足の行。行どうしのあいだは`innerSpacing`にし、字面から測る。
    private func measureNotes(width: CGFloat) -> StackLayoutMeasure? {
        guard let content, !content.notes.isEmpty else { return nil }
        var y: CGFloat = 0
        var visualTop: CGFloat = 0
        var visualBottom: CGFloat = 0
        var firstBaseline: CGFloat?
        for index in content.notes.indices {
            let row = noteViews[index]
            let height = row.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            let metrics = row.textMetrics(width: width)
            if index == 0 {
                visualTop = metrics.baseline - metrics.glyphsTop
                firstBaseline = metrics.baseline
            } else {
                // 前の行の字面の下端から、次の行の字面の上端までを`innerSpacing`にする。
                y += content.innerSpacing - visualBottom - (metrics.baseline - metrics.glyphsTop)
            }
            y += height
            visualBottom = height - metrics.lastBaseline - metrics.glyphsBottom
        }
        return StackLayoutMeasure(size: CGSize(width: width, height: y), visualTop: visualTop, visualBottom: max(visualBottom, 0), firstBaseline: firstBaseline)
    }

    /// パーツを、自分の座標のフレームに置く。フレームのないパーツは隠す。コンテナからはみ出したパーツには、コンテナのはみ出しの扱いをかける（docs/post-layout.mdの「並べ方」）。
    private func place(_ frames: [QuoteLayoutPart: CGRect], overflows: [QuoteLayoutPart: StackLayoutOverflow], origin: CGPoint) {
        guard let content else { return }
        let scale = displayScale
        func aligned(_ rect: CGRect) -> CGRect { rect.pixelAligned(scale: scale) }
        func overflow(of part: QuoteLayoutPart, in frame: CGRect) -> StackLayoutOverflow? {
            overflows[part]?.offsetBy(dx: origin.x - frame.minX, dy: origin.y - frame.minY)
        }
        func put(_ view: UIView, _ part: QuoteLayoutPart) {
            view.isHidden = frames[part] == nil
            if let frame = frames[part] {
                view.frame = aligned(frame)
            }
            if let mask = overflowMasks[part] {
                let shown = view.isHidden ? nil : overflow(of: part, in: view.frame)
                if let label = view as? EmojiLabel {
                    label.applyLayoutOverflow(shown, using: mask)
                } else {
                    LayoutOverflowMask.apply(shown, to: view.layer, using: mask)
                }
            }
        }
        put(avatarOverflowView, .avatar)
        avatarView.frame = avatarOverflowView.bounds
        avatarOverflowView.visibleBounds = avatarOverflowView.isHidden ? nil : overflow(of: .avatar, in: avatarOverflowView.frame)?.visible
        put(nameLabel, .name)
        put(handleLabel, .handle)
        put(filterWarningView, .filterWarning)
        put(spoilerView, .spoiler)
        let bodyFrame = frames[.body]
        textLabel.isHidden = bodyFrame == nil || content.text.length == 0
        mediaView.isHidden = true
        if let bodyFrame {
            let side = besideSide(width: bodyFrame.width)
            let textWidth = side.map { max(bodyFrame.width - $0 - content.innerSpacing, 0) } ?? bodyFrame.width
            if !textLabel.isHidden {
                let height = measuringLabel.sizeThatFits(CGSize(width: textWidth, height: .greatestFiniteMagnitude)).height
                textLabel.frame = aligned(CGRect(x: bodyFrame.minX, y: bodyFrame.minY, width: textWidth, height: height))
            }
            if let side {
                let top = textLabel.isHidden ? 0 : textGlyphsInsets.top
                mediaView.isHidden = false
                mediaView.frame = aligned(CGRect(x: bodyFrame.maxX - side, y: bodyFrame.minY + top, width: side, height: side))
            }
        }
        let bodyOverflow = textLabel.isHidden ? nil : overflow(of: .body, in: textLabel.frame)
        LayoutOverflowMask.apply(bodyOverflow, to: textLabel.layer, using: overflowMasks[.body] ?? CAGradientLayer())
        textLabel.visibleBounds = bodyOverflow?.visible
        if textLabel.isHidden, frames[.translationMark] == nil, !(nameLabel.attributedText?.hasTranslationMark ?? false), !(handleLabel.attributedText?.hasTranslationMark ?? false) {
            translationMark.isHidden = true
        }
        if let frame = frames[.media] {
            mediaView.isHidden = false
            if case .stack? = content.media?.arrangement {
                mediaView.frame = aligned(CGRect(x: frame.minX, y: frame.minY, width: frame.height, height: frame.height))
            } else {
                mediaView.frame = aligned(frame)
            }
        }
        // 本文の右に重ねたサムネイルは本文の部品の中に置くので、本文のはみ出しの扱いをかける。
        let mediaPart: QuoteLayoutPart = frames[.media] == nil ? .body : .media
        LayoutOverflowMask.apply(mediaView.isHidden ? nil : overflow(of: mediaPart, in: mediaView.frame), to: mediaView.layer, using: overflowMasks[.media] ?? CAGradientLayer())
        let noteFrame = frames[.note]
        var y = noteFrame?.minY ?? 0
        var previousBottom: CGFloat = 0
        for (index, row) in noteViews.enumerated() {
            guard let noteFrame, content.notes.indices.contains(index) else {
                row.isHidden = true
                continue
            }
            row.isHidden = false
            let height = row.sizeThatFits(CGSize(width: noteFrame.width, height: .greatestFiniteMagnitude)).height
            let metrics = row.textMetrics(width: noteFrame.width)
            if index > 0 {
                y += content.innerSpacing - previousBottom - (metrics.baseline - metrics.glyphsTop)
            }
            row.frame = aligned(CGRect(x: noteFrame.minX, y: y, width: noteFrame.width, height: height))
            row.applyOverflow(overflow(of: .note, in: row.frame))
            y += height
            previousBottom = height - metrics.lastBaseline - metrics.glyphsBottom
        }
    }
}

/// カードの補足の1行。選択できる行は、選択を受けて薄くなる。選択できない行は選択をカードに渡す。
private final class NoteRow: UIControl {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.numberOfLines = 0
        label.isUserInteractionEnabled = false
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        label.sizeThatFits(size)
    }

    private let overflowMask = CAGradientLayer()

    /// コンテナからはみ出したときの見せ方をかける。タッチも見せる範囲だけで受ける。
    func applyOverflow(_ overflow: StackLayoutOverflow?) {
        LayoutOverflowMask.apply(overflow, to: layer, using: overflowMask)
        visibleBounds = overflow?.visible
    }

    /// タッチを受ける範囲。nilならビュー全体。
    private var visibleBounds: CGRect?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let visibleBounds else { return super.point(inside: point, with: event) }
        return visibleBounds.contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds
    }

    /// 幅`width`で並べたときの、上端から最初のベースラインまで、最後のベースラインまで、ベースラインから字面の上端と下端まで。カードは、補足の行を字面で測って並べる。
    func textMetrics(width: CGFloat) -> (baseline: CGFloat, lastBaseline: CGFloat, glyphsTop: CGFloat, glyphsBottom: CGFloat) {
        let font = label.font ?? UIFont.preferredFont(forTextStyle: .body)
        let height = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        // UILabelは1行目の上端から書体のascenderでベースラインを置き、最後の行の下端からdescenderの分だけ上に最後のベースラインを置く。
        let attributedFont = (label.attributedText?.length ?? 0) > 0 ? label.attributedText?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil
        let usedFont = attributedFont ?? font
        return (usedFont.ascender, height + usedFont.descender, label.glyphsTopInset, label.glyphsBottomInset)
    }

    func apply(_ note: EmbeddedPostView.Content.Note) {
        label.attributedText = note.text
        isUserInteractionEnabled = note.isPressable
        // 先頭のアイコンは画像アタッチメント文字なので、読み上げでは除く。
        accessibilityLabel = note.text.string.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FFFC}").union(.whitespaces))
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.5 : 1 }
    }
}
