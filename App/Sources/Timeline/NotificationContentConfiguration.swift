import SciaCore
import TextKit2Label
import UIKit

/// 誰が何をしたかの行を主役にする通知のセルの中身。左のアバターの列の右端に種類のアイコンを置き、本文の列に、誰が何をしたかの行と、
/// あれば対象の投稿の中身を並べる。
///
/// 投稿の中身は投稿のセルと同じコンポーネントで描き、どの部品をどう出すかは組み立てる側が決める。
/// 2人以上の通知をまとめた行では、誰が何をしたかの行の上に、通知を送った人のアバターを並べる。
struct NotificationContentConfiguration: UIContentConfiguration {
    var symbolName: String
    var symbolColor: UIColor
    /// 誰が何をしたかの行。名前の前に、文字と同じ高さのアバターを差し込んである。
    var header: NSAttributedString
    /// 誰が何をしたかの行を1行で描き、中身の幅で測る（レイアウトの「折り返さない」）。
    var headerIsSingleLine = false
    /// 誰が何をしたかの行を切る行数。切らないならnil。
    var headerTruncation: BodyTruncation?
    /// 誰が何をしたかの行を切った、最後の行の末尾の扱い。
    var headerTruncationEnding = LayoutTextEnding.readMore
    /// 見出しを「ぼかす」で切ったときの、最後の行の文字の末尾を薄くする幅。
    var headerTruncationFadeWidth = CGFloat(LayoutOverflow.defaultFadeWidth)
    /// 文字のコンテナの「続きを読む」がタップされたときに、部品を渡して呼ぶ。広げた状態を持つのは置く側。
    var onExpandText: ((NotificationLayoutPart) -> Void)?
    /// 見出しの代わりに読み上げる文。見出しにある画像の文字（カスタム絵文字）を、読める文字にして読むときに渡す。nilなら見出しの文字を読む。
    var headerAccessibilityText: String?
    /// まとめた行で、誰が何をしたかの行の上に並べるアバター。新しい人から。まとめない行では空。
    var groupAvatars: [AvatarView.Content] = []
    /// 通知のもとになる操作をした人の名前。VoiceOverの、プロフィールを開く操作の名前に使う。まとめた行では`groupAccountNames`を使う。
    var accountName: String?
    /// まとめた行で並べたアバターの人の名前。`groupAvatars`と同じ順。
    var groupAccountNames: [String] = []
    var body: PostBodyContent
    /// 本文の列に置いた中身の種類。「外観」の「通知」のプレビューで、本文の部品を通知の部品として示すのに使う。
    var bodyKind: BodyKind = .none
    var metrics: Metrics
    /// 部品の並べ方（docs/notification-layout.md）。段の間隔は長さにしてある。
    var layoutNode: StackLayoutNode<NotificationLayoutPart> = NotificationLayout.standard.stackNode { CGFloat($0.value()) }
    /// 再掲した投稿に、お気に入りやブーストをしたことを示す、行の下の端の光。
    var reactionGlow: ReactionGlow?
    let mediaImages: MediaImageStore<UIImage>
    let avatarImages: AvatarImageStore<UIImage>
    /// 見出し、注意書き、本文のアニメーションするカスタム絵文字を動かすときに、アニメーション版を読み込むストア。nilなら動かさない。
    var emojiImages: EmojiImageStore<UIImage>?
    /// サムネイルがタップされたときに、何番目の添付ファイルかと、並べているビューを渡して呼ぶ。
    var onSelectMedia: ((Int, MediaGridView) -> Void)?
    var onRevealMedia: (() -> Void)?
    /// 注意書きかフィルターの警告が選択されたときに、選択されたボックスの種類を渡して呼ぶ。
    var onToggleSpoiler: ((PostBodyContent.Spoiler.Kind) -> Void)?
    /// 本文が編集で変わったら、変わらない文字を前の位置から動かす（`PostContentConfiguration.animatesTextEdit`）。
    var animatesTextEdit = false
    /// 誰が何をしたかの行がタップされたときに呼ぶ。通知のもとになる操作をした人のプロフィールを開く。
    var onOpenAccount: (() -> Void)?
    /// 誰が何をしたかの行（「ほか3人」の文字の外）のタップと長押し。渡すと、タップは`onOpenAccount`の代わりにこれで行う。
    /// 決まりはdocs/object-actions.mdにある。読み上げの操作は、`onOpenAccount`のまま。
    var accountTarget: (any ObjectActionTarget)?
    /// まとめた行で並べたアバターの、タップと長押し。`groupAvatars`と同じ順に並べる。
    var groupAccountTargets: [any ObjectActionTarget] = []
    /// まとめた行で、並べたアバターがタップされたときに、何番目かを渡して呼ぶ。その人のプロフィールを開く。
    var onOpenGroupAccount: ((Int) -> Void)?
    /// まとめた行で、誰が何をしたかの行の`groupAccountsLink`の文字（「ほか3人」）がタップされたときに呼ぶ。人のリストを開く。
    var onOpenGroupAccounts: (() -> Void)?
    /// 本文のリンクがタップされたときに、その行き先を渡して呼ぶ。
    var onOpenLink: ((RichText.LinkDestination) -> Void)?

    enum BodyKind {
        /// 本文の列に何も置かない（まとめた行）。
        case none
        /// フォローなどで、誰が何をしたかの行の下に添えたハンドル。
        case account
        /// お気に入りやブーストで再掲する投稿。
        case quotedPost
    }

    /// 大きさと文字の書体。
    struct Metrics {
        var margins: NSDirectionalEdgeInsets
        /// 投稿のセルのアバターの一辺。本文の列の左端を投稿のセルと揃えるため、同じ幅の列を空ける。
        var avatarSize: CGFloat
        var headerFont: UIFont
        /// 種類のアイコンの大きさを決める書体。
        var symbolFont: UIFont
        /// アイコンと、誰が何をしたかの行の文字との間隔。
        var symbolSpacing: CGFloat
        /// アバターの列と、文字の列のあいだ。
        var avatarSpacing: CGFloat
        /// まとめた行で並べるアバターの一辺。
        var groupAvatarSize: CGFloat = 0
        /// まとめた行で並べるアバター同士の間隔。
        var groupAvatarSpacing: CGFloat = 0
    }

    func makeContentView() -> any UIView & UIContentView {
        NotificationContentView(configuration: self)
    }

    func updated(for state: any UIConfigurationState) -> NotificationContentConfiguration {
        self
    }
}

extension NSAttributedString.Key {
    /// まとめた通知の、誰が何をしたかの行で、選択すると人のリストを開く文字（「ほか3人」）。
    static let groupAccountsLink = NSAttributedString.Key("net.mizle.scia.groupAccountsLink")
}

final class NotificationContentView: UIView, UIContentView {

    private let symbolView = UIImageView()
    /// まとめた行で、誰が何をしたかの行の上に並べるアバター。
    private let groupAvatarStack = UIStackView()
    /// 並べたアバターが行の幅に収まらないとき、行の右余白の手前でクリッピングするコンテナ。アバターのサイズは設定どおりに保つ。
    private let groupAvatarClip = UIView()
    private var groupAvatarViews: [AvatarView] = []
    /// 並べたアバターの、メニューと長押しの操作。`groupAvatarViews`と同じ順に並べる。
    private var groupAvatarInteractions: [ObjectInteraction] = []
    /// 誰が何をしたかの行の、メニューと長押しの操作。
    private var headerInteraction: ObjectInteraction?
    private let headerLabel = LinkLabel()
    private let bodyView: PostBodyView
    let reactionGlowView = ReactionGlowView()
    private var current: NotificationContentConfiguration
    /// 最後に並べた行の幅と、その結果。同じ幅で測り直さない。
    private var cachedLayout: (width: CGFloat, result: StackLayoutResult<NotificationLayoutPart>?)?
    /// まとめた行で並べるアバターの一辺。
    private var groupAvatarSizeConstraints: [NSLayoutConstraint] = []
    /// コンテナからはみ出した部品を切ったりぼかしたりするマスク。
    private let symbolOverflowMask = CAGradientLayer()
    private let groupAvatarOverflowMask = CAGradientLayer()
    private let headerOverflowMask = CAGradientLayer()
    /// 誰が何をしたかの行の、ラベルの上端から最初のベースラインまでと、最後のベースラインから下端まで。プレビューで、行の字面の上端と下端を測るのに使う。
    private var headerBaselines: (first: CGFloat, lastFromBottom: CGFloat) = (0, 0)

    /// 行の下の余白。中身の下の端から行の下の端まで。
    var rowBottomMargin: CGFloat { current.metrics.margins.bottom }

    var configuration: any UIContentConfiguration {
        get { current }
        set {
            guard let configuration = newValue as? NotificationContentConfiguration else { return }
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

    init(configuration: NotificationContentConfiguration) {
        current = configuration
        bodyView = PostBodyView(mediaImages: configuration.mediaImages, avatarImages: configuration.avatarImages)
        super.init(frame: .zero)
        symbolView.contentMode = .scaleAspectFit
        headerLabel.numberOfLines = 0
        groupAvatarStack.axis = .horizontal
        groupAvatarStack.alignment = .center
        // 部品は制約ではなくレイアウトエンジンで配置する（docs/notification-layout.md）。
        for view in [symbolView, groupAvatarClip, headerLabel, bodyView] as [UIView] {
            addSubview(view)
        }
        groupAvatarClip.clipsToBounds = true
        groupAvatarStack.translatesAutoresizingMaskIntoConstraints = false
        groupAvatarClip.addSubview(groupAvatarStack)
        NSLayoutConstraint.activate([
            groupAvatarStack.topAnchor.constraint(equalTo: groupAvatarClip.topAnchor),
            groupAvatarStack.bottomAnchor.constraint(equalTo: groupAvatarClip.bottomAnchor),
            groupAvatarStack.leadingAnchor.constraint(equalTo: groupAvatarClip.leadingAnchor),
        ])
        reactionGlowView.install(in: self)
        bodyView.isPlacedByHost = true
        bodyView.layoutPlacesBody = true
        bodyView.onContentSizeChange = { [weak self] in
            self?.cachedLayout = nil
            self?.invalidateIntrinsicContentSize()
            self?.setNeedsLayout()
        }
        bodyView.onSelectMedia = { [weak self] index, grid in self?.current.onSelectMedia?(index, grid) }
        bodyView.onRevealMedia = { [weak self] in self?.current.onRevealMedia?() }
        bodyView.onToggleSpoiler = { [weak self] kind in self?.current.onToggleSpoiler?(kind) }
        bodyView.onOpenLink = { [weak self] destination in self?.current.onOpenLink?(destination) }
        bodyView.onExpandBody = { [weak self] in
            guard let self else { return }
            current.onExpandText?(current.bodyKind == .account ? .handle : .body)
        }
        headerLabel.onExpand = { [weak self] in self?.current.onExpandText?(.header) }
        bodyView.inlineBodyHosts = { [weak self] in [self?.headerLabel].compactMap(\.self) }
        bodyView.onTextSelectionChange = { [weak self] in
            guard let self else { return }
            updateAccessibility(for: current)
            if let textView = bodyView.selectionTextView {
                UIAccessibility.post(notification: .layoutChanged, argument: textView)
            }
        }
        headerLabel.isUserInteractionEnabled = true
        headerLabel.receivesTouchesOutsideLinks = true
        // 本文を見出しのインラインの子にしたときは、本文のリンクも見出しの中にある。
        headerLabel.onTapLink = { [weak self] destination in self?.current.onOpenLink?(destination) }
        let headerTap = UITapGestureRecognizer(target: self, action: #selector(headerTapped))
        headerTap.delegate = self
        headerLabel.addGestureRecognizer(headerTap)
        headerInteraction = ObjectInteraction(on: headerLabel, tapsSelf: false)
        apply(configuration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 「ほか3人」の文字なら人のリストを、ほかの場所なら通知のもとになる操作をした人のプロフィールを開く。
    @objc private func headerTapped(_ gesture: UITapGestureRecognizer) {
        if let index = headerLabel.characterIndex(at: gesture.location(in: headerLabel)),
           headerLabel.attributedText?.attribute(.groupAccountsLink, at: index, effectiveRange: nil) != nil {
            current.onOpenGroupAccounts?()
        } else if let target = current.accountTarget {
            target.perform(.tap, in: headerLabel, at: gesture.location(in: headerLabel))
        } else {
            current.onOpenAccount?()
        }
    }

    @objc private func groupAvatarTapped(_ gesture: UITapGestureRecognizer) {
        guard let view = gesture.view as? AvatarView, let index = groupAvatarViews.firstIndex(of: view) else { return }
        if current.groupAccountTargets.indices.contains(index) {
            current.groupAccountTargets[index].perform(.tap, in: view, at: gesture.location(in: view))
        } else {
            current.onOpenGroupAccount?(index)
        }
    }

    /// 並べるアバターの数に合わせてビューを足し引きし、中身を当てる。
    private func applyGroupAvatars(_ contents: [AvatarView.Content], metrics: NotificationContentConfiguration.Metrics) {
        while groupAvatarViews.count < contents.count {
            let view = AvatarView(store: current.avatarImages)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.isUserInteractionEnabled = true
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(groupAvatarTapped)))
            groupAvatarInteractions.append(ObjectInteraction(on: view, tapsSelf: false, lift: .shape))
            groupAvatarViews.append(view)
            groupAvatarStack.addArrangedSubview(view)
        }
        while groupAvatarViews.count > contents.count {
            groupAvatarViews.removeLast().removeFromSuperview()
            groupAvatarInteractions.removeLast()
        }
        for (index, interaction) in groupAvatarInteractions.enumerated() {
            interaction.target = current.groupAccountTargets.indices.contains(index) ? current.groupAccountTargets[index] : nil
        }
        groupAvatarStack.spacing = metrics.groupAvatarSpacing
        NSLayoutConstraint.deactivate(groupAvatarSizeConstraints)
        groupAvatarSizeConstraints = groupAvatarViews.flatMap { view in
            [view.widthAnchor.constraint(equalToConstant: metrics.groupAvatarSize), view.heightAnchor.constraint(equalToConstant: metrics.groupAvatarSize)]
        }
        NSLayoutConstraint.activate(groupAvatarSizeConstraints)
        for (view, content) in zip(groupAvatarViews, contents) {
            view.apply(content)
        }
        groupAvatarClip.isHidden = contents.isEmpty
    }

    private func apply(_ configuration: NotificationContentConfiguration) {
        current = configuration
        headerInteraction?.target = configuration.accountTarget
        let metrics = configuration.metrics
        // ベースラインの位置を参照するため、シンボル構成を画像そのものに適用しておく。
        symbolView.image = UIImage(systemName: configuration.symbolName, withConfiguration: UIImage.SymbolConfiguration(font: metrics.symbolFont))
        symbolView.tintColor = configuration.symbolColor
        headerLabel.emojiImages = configuration.emojiImages
        headerLabel.numberOfLines = configuration.headerIsSingleLine ? 1 : 0
        headerLabel.truncationEnding = configuration.headerTruncationEnding
        headerLabel.truncationFadeWidth = configuration.headerTruncationFadeWidth
        headerLabel.truncation = configuration.headerIsSingleLine ? nil : configuration.headerTruncation
        headerLabel.setText(containingInlineBody: configuration.header)
        applyGroupAvatars(configuration.groupAvatars, metrics: metrics)
        bodyView.emojiImages = configuration.emojiImages
        bodyView.animatesTextEdit = configuration.animatesTextEdit
        bodyView.apply(configuration.body)
        reactionGlowView.apply(configuration.reactionGlow)

        bodyView.layoutPlacesBody = configuration.bodyKind != .none
        cachedLayout = nil
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        updateAccessibility(for: configuration)
    }

    /// 読み上げでは、誰が何をしたかの行と本文を1つの要素として読む。サムネイルは別の要素のまま残す。
    private func updateAccessibility(for configuration: NotificationContentConfiguration) {
        textAccessibilityElement.accessibilityLabel = [configuration.headerAccessibilityText ?? configuration.header.string, bodyView.accessibilityText, configuration.reactionGlow?.accessibilityText ?? ""]
            // 名前の前に差し込んだアバターの文字は読まない。
            .map { $0.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joinedAsTextList
        // まとめた行の「ほか3人」は文字の中にあり、読み上げでは選択できないため、操作として足す。
        let groupAccountsAction = configuration.onOpenGroupAccounts.map { open in
            UIAccessibilityCustomAction(name: PostTexts.openGroupAccounts) { _ in
                open()
                return true
            }
        }
        textAccessibilityElement.accessibilityCustomActions = [groupAccountsAction].compactMap(\.self) + bodyView.spoilerAccessibilityActions()
            + readMoreAccessibilityActions(for: configuration) + bodyView.linkAccessibilityActions() + profileAccessibilityActions(for: configuration)
        accessibilityReflectedTruncations = truncatedParts
        // フレームはlayoutSubviewsで決める。サイズの変わらない再描画（絵文字の画像が届いたときなど）では再レイアウトが起きないため、フレームを空にせず、再レイアウトを要求する。
        // 空にすると、次に並べ直すまで、VoiceOverで指でなぞってもこの行に止まらない。
        setNeedsLayout()
        // 「テキストを選択」で本文を選んでいる間は、選べるテキストビューを本文の要素の後ろに置き、読み上げでも選べるようにする。
        accessibilityElements = [textAccessibilityElement] + [bodyView.selectionTextView].compactMap(\.self) + (bodyView.poll?.accessibilityParts ?? []) + [bodyView.mediaGrid, bodyView.linkCard].compactMap(\.self)
    }

    private lazy var textAccessibilityElement = UIAccessibilityElement(accessibilityContainer: self)
    /// 読み上げの要素を作ったときに、切って「続きを読む」を出していた部品。
    private var accessibilityReflectedTruncations: Set<NotificationLayoutPart> = []

    /// 切り詰めているかは配置するまで分からないため、配置後に状態が変わったらアクセシビリティ要素を作り直す。
    private var truncatedParts: Set<NotificationLayoutPart> {
        var parts: Set<NotificationLayoutPart> = []
        if headerLabel.readMoreAccessibilityAction(partTitle: nil) != nil { parts.insert(.header) }
        if bodyView.readMoreAccessibilityAction() != nil { parts.insert(current.bodyKind == .account ? .handle : .body) }
        return parts
    }

    /// 読み上げで、誰が何をしたかの行と、本文かハンドルの「続きを読む」を選択する操作。
    private func readMoreAccessibilityActions(for configuration: NotificationContentConfiguration) -> [UIAccessibilityCustomAction] {
        let body = configuration.bodyKind == .account
            ? bodyView.readMoreAccessibilityAction().map { action in
                UIAccessibilityCustomAction(name: PostTexts.readMore(of: NotificationLayoutEditorTexts.title(of: .handle)), actionHandler: action.actionHandler ?? { _ in false })
            }
            : bodyView.readMoreAccessibilityAction()
        return [headerLabel.readMoreAccessibilityAction(partTitle: NotificationLayoutEditorTexts.title(of: .header)), body].compactMap(\.self)
    }

    /// 誰が何をしたかの行と、まとめた行のアバターのタップで開くプロフィールを、VoiceOverでは操作として開く。
    /// まとめた行では、並べたアバターの人ごとに出す。行のタップで開く人は、アバターの先頭の人と同じなので重ねない。
    private func profileAccessibilityActions(for configuration: NotificationContentConfiguration) -> [UIAccessibilityCustomAction] {
        if let open = configuration.onOpenGroupAccount, !configuration.groupAccountNames.isEmpty {
            return configuration.groupAccountNames.enumerated().map { index, name in
                UIAccessibilityCustomAction(name: PostTexts.openProfile(name: name)) { _ in
                    open(index)
                    return true
                }
            }
        }
        guard let open = configuration.onOpenAccount, let name = configuration.accountName else { return [] }
        return [UIAccessibilityCustomAction(name: PostTexts.openProfile(name: name)) { _ in
            open()
            return true
        }]
    }

    /// 行の高さを測る前に呼ばれる。部品はレイアウトエンジンで配置し、計測時に幅を渡すので、事前に渡すものはない。
    func prepareForFitting(width: CGFloat) {}

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority, verticalFittingPriority: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: fittingHeight(width: targetSize.width))
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize) -> CGSize {
        CGSize(width: targetSize.width, height: fittingHeight(width: targetSize.width))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        CGSize(width: size.width, height: fittingHeight(width: size.width))
    }

    override func layoutSubviews() {
        FrameWork.measure("NotificationContentView.layoutSubviews") { layoutContents() }
    }

    private func layoutContents() {
        super.layoutSubviews()
        reactionGlowView.layout(in: bounds, bottomMargin: current.metrics.margins.bottom)
        let margins = current.metrics.margins
        let result = layoutResult(width: bounds.width)
        let origin = CGPoint(x: margins.leading, y: margins.top - (result?.measure.visualTop ?? 0))
        place((result?.frames ?? [:]).mapValues { $0.offsetBy(dx: origin.x, dy: origin.y) }, overflows: result?.overflows ?? [:], origin: origin)
        bodyView.layoutTextSelection()
        if truncatedParts != accessibilityReflectedTruncations {
            updateAccessibility(for: current)
        }
        let bodyTextFrame = bodyView.convert(bodyView.textFrame, to: self)
        textAccessibilityElement.accessibilityFrameInContainerSpace = headerLabel.frame.union(bodyTextFrame).union(symbolView.frame)
    }
}

// MARK: - 測って置く

extension NotificationContentView {
    private var displayScale: CGFloat {
        traitCollection.displayScale > 0 ? traitCollection.displayScale : 1
    }

    /// 行の幅`width`で配置した結果。部品のフレームは、行の左右と上の余白の内側を原点にする。
    private func layoutResult(width: CGFloat) -> StackLayoutResult<NotificationLayoutPart>? {
        if let cachedLayout, cachedLayout.width == width { return cachedLayout.result }
        let margins = current.metrics.margins
        let result = StackLayout.layout(current.layoutNode, width: max(width - margins.leading - margins.trailing, 0)) { [self] part, width in
            measure(part, width: width)
        }
        cachedLayout = (width, result)
        return result
    }

    /// 幅`width`の行の高さ。上の余白は中身の視覚上の上端（誰が何をしたかの行の字面など）から取る。
    func fittingHeight(width: CGFloat) -> CGFloat {
        let margins = current.metrics.margins
        let measure = layoutResult(width: width)?.measure
        let content = (measure?.size.height ?? 0) - (measure?.visualTop ?? 0)
        let scale = displayScale
        return ((margins.top + content + margins.bottom) * scale).rounded() / scale
    }

    /// 見本のガイド線（docs/appearance.mdの「ガイド線」）。行の座標で返す。位置を付けたレイアウトで組んだ見本の行のほかでは空。
    var stackLayoutGuides: [AppearanceGuide] {
        guard let result = layoutResult(width: bounds.width), !result.guides.isEmpty else { return [] }
        let margins = current.metrics.margins
        return result.guides.map { $0.namingParts().offsetBy(dx: margins.leading, dy: margins.top - result.measure.visualTop) }
    }

    /// 投稿の中身の部品のうち、通知の部品に当たるもの。
    private func bodyPart(of part: NotificationLayoutPart) -> PostLayoutPart? {
        switch (part, current.bodyKind) {
        case (.handle, .account): .body
        case (.spoiler, .quotedPost): .spoiler
        case (.body, .quotedPost): .body
        case (.thumbnails, .quotedPost): .media
        case (.quoteNote, .quotedPost): .filterNote
        default: nil
        }
    }

    /// 文字のコンテナ`part`のインライン間隔のフレーム。このビューの座標系で返す。
    func inlineGapFrames(of part: NotificationLayoutPart) -> [CGRect] {
        switch part {
        case .header: headerLabel.inlineGapFrames().map { headerLabel.convert($0, to: self) }
        case .handle, .body: bodyView.inlineGapFrames(in: self)
        case .symbol, .groupAvatars, .spoiler, .thumbnails, .quoteNote: []
        }
    }

    /// 部品を`width`の中で測る。出さない部品はnil。
    private func measure(_ part: NotificationLayoutPart, width: CGFloat) -> StackLayoutMeasure? {
        switch part {
        case .symbol: measureSymbol()
        case .groupAvatars: measureGroupAvatars(width: width)
        case .header: measureHeader(width: width)
        case .handle, .spoiler, .body, .thumbnails, .quoteNote: bodyPart(of: part).flatMap { bodyView.measure($0, width: width) }
        }
    }

    /// 種類のアイコン。投稿の行のアバターの列と同じ幅を取り、アイコンは列の右端から「文字の列との間隔」だけ離して描く（docs/notification-layout.mdの「部品」）。
    /// アイコンは、画像の余白を除いた矩形（alignmentRect）で測る。アイコンのベースラインを、隣の文字のベースラインに揃えられるよう返す。
    private func measureSymbol() -> StackLayoutMeasure? {
        guard let image = symbolView.image else { return nil }
        let metrics = current.metrics
        let insets = image.alignmentRectInsets
        let height = image.size.height - insets.top - insets.bottom
        let baseline = image.size.height - (image.baselineOffsetFromBottom ?? 0) - insets.top
        // アイコンの下端は、隣の文字の字面の下端より下に出ても、下の部品とのあいだに数えない。下の部品は、誰が何をしたかの行の字面の下端から測って置くため。
        let visualBottom = max(height - baseline - metrics.headerFont.pointSize * GlyphMetrics.emBoxDescent, 0)
        return StackLayoutMeasure(size: CGSize(width: metrics.avatarSize + metrics.avatarSpacing, height: height), visualBottom: visualBottom, firstBaseline: baseline)
    }

    /// まとめた行のアバターの列。行の幅に収まらなければ、幅で切る。
    private func measureGroupAvatars(width: CGFloat) -> StackLayoutMeasure? {
        let count = CGFloat(groupAvatarViews.count)
        guard count > 0 else { return nil }
        let metrics = current.metrics
        let full = metrics.groupAvatarSize * count + metrics.groupAvatarSpacing * (count - 1)
        return StackLayoutMeasure(size: CGSize(width: min(full, width), height: metrics.groupAvatarSize))
    }

    /// 誰が何をしたかの行。折り返して、視覚上の上端と下端は字面で測る。
    private func measureHeader(width: CGFloat) -> StackLayoutMeasure? {
        guard let text = headerLabel.attributedText, text.length > 0 else { return nil }
        // 1行で描くときは、投稿の行の名前と同じく中身の幅で測り、入りきらない分はコンテナのはみ出しの扱いに任せる。
        let measuredWidth = current.headerIsSingleLine ? ceil(headerLabel.intrinsicContentSize.width) : width
        let height = headerLabel.sizeThatFits(CGSize(width: measuredWidth, height: .greatestFiniteMagnitude)).height
        let baselines = headerLabel.textKitBaselines(width: max(measuredWidth, 1))
        return StackLayoutMeasure(
            size: CGSize(width: measuredWidth, height: height),
            visualTop: baselines.first - headerLabel.glyphsTopInset,
            visualBottom: baselines.lastFromBottom - current.metrics.headerFont.pointSize * GlyphMetrics.emBoxDescent,
            firstBaseline: baselines.first
        )
    }

    /// 部品を自分の座標系のフレームに配置する。フレームのない部品は非表示にする。コンテナからはみ出した部品には、コンテナのはみ出し表示を適用する（docs/post-layout.mdの「並べ方」）。
    /// - Parameter overflows: レイアウトエンジンが返した部品ごとのはみ出し表示。配置した中身の座標系で表されており、`origin`がその原点。
    private func place(_ frames: [NotificationLayoutPart: CGRect], overflows: [NotificationLayoutPart: StackLayoutOverflow], origin: CGPoint) {
        let scale = displayScale
        func aligned(_ rect: CGRect) -> CGRect { rect.pixelAligned(scale: scale) }
        /// `part`のはみ出し表示を、`frame`に配置したビューの座標系へ変換したもの。
        func overflow(of part: NotificationLayoutPart, in frame: CGRect) -> StackLayoutOverflow? {
            overflows[part]?.offsetBy(dx: origin.x - frame.minX, dy: origin.y - frame.minY)
        }
        symbolView.isHidden = frames[.symbol] == nil
        if let frame = frames[.symbol], let image = symbolView.image {
            // alignmentRectの右端を文字の列との間隔だけ離して配置し、画像の余白分を加えたフレームにする。
            let insets = image.alignmentRectInsets
            let alignmentWidth = image.size.width - insets.left - insets.right
            let x = frame.maxX - current.metrics.symbolSpacing - alignmentWidth - insets.left
            symbolView.frame = aligned(CGRect(x: x, y: frame.minY - insets.top, width: image.size.width, height: image.size.height))
        }
        LayoutOverflowMask.apply(symbolView.isHidden ? nil : overflow(of: .symbol, in: symbolView.frame), to: symbolView.layer, using: symbolOverflowMask)
        groupAvatarClip.isHidden = frames[.groupAvatars] == nil
        if let frame = frames[.groupAvatars] {
            groupAvatarClip.frame = aligned(frame)
        }
        LayoutOverflowMask.apply(groupAvatarClip.isHidden ? nil : overflow(of: .groupAvatars, in: groupAvatarClip.frame), to: groupAvatarClip.layer, using: groupAvatarOverflowMask)
        headerLabel.isHidden = frames[.header] == nil
        if let frame = frames[.header] {
            headerLabel.frame = aligned(frame)
            headerBaselines = headerLabel.textKitBaselines(width: max(frame.width, 1))
        }
        LayoutOverflowMask.apply(headerLabel.isHidden ? nil : overflow(of: .header, in: headerLabel.frame), to: headerLabel.layer, using: headerOverflowMask)
        var bodyFrames: [PostLayoutPart: CGRect] = [:]
        for (part, frame) in frames {
            guard let bodyPart = bodyPart(of: part) else { continue }
            bodyFrames[bodyPart] = bodyView.convert(frame, from: self)
        }
        bodyView.frame = bounds
        // 本文のビューは自分と同じ枠に置くので、本文の部品の枠はそのまま本文のラベルの位置になる。
        let textPart: NotificationLayoutPart = current.bodyKind == .account ? .handle : .body
        bodyView.place(bodyFrames, bodyOverflow: frames[textPart].flatMap { overflow(of: textPart, in: aligned($0)) })
    }
}

extension NotificationContentView {
    /// 「外観」の「通知」のプレビューで示す部品ごとのフレーム。本文の列の部品は、置いた中身の種類で通知の部品に読み替える。
    func previewFrames() -> AppearancePreviewFrames {
        let margins = current.metrics.margins
        var frames: AppearancePreviewFrames = [
            .notificationRowPaddingTop: [CGRect(x: 0, y: 0, width: bounds.width, height: margins.top)],
            .notificationRowPaddingBottom: [CGRect(x: 0, y: bounds.height - margins.bottom, width: bounds.width, height: margins.bottom)],
            .notificationRowPaddingLeading: [CGRect(x: 0, y: 0, width: margins.leading, height: bounds.height)],
            .notificationRowPaddingTrailing: [CGRect(x: bounds.width - margins.trailing, y: 0, width: margins.trailing, height: bounds.height)],
            .notificationSymbol: symbolView.image == nil ? nil : symbolView.previewAlignmentFrame(in: self),
            .notificationHeader: headerLabel.previewFrame(in: self),
            .notificationHeaderGlyphs: headerGlyphsFrame(),
        ].compactMapValues(\.self)
        frames.merge(headerAvatarPreviewFrames()) { $1 }
        frames.merge(groupAvatarPreviewFrames()) { $1 }
        let body = bodyView.previewFrames(in: self)
        switch current.bodyKind {
        case .none:
            break
        case .account:
            frames[.notificationAccount] = body[.bodyText]
            frames[.notificationAccountGlyphs] = body[.bodyGlyphs]
        case .quotedPost:
            let parts: [AppearancePreviewPart: AppearancePreviewPart] = [
                .spoiler: .quotedSpoiler,
                .bodyText: .quotedBodyText,
                .bodyGlyphs: .quotedBodyGlyphs,
                .media: .quotedMedia,
                .filterNote: .quotedNote,
            ]
            for (part, quoted) in parts {
                frames[quoted] = body[part]
            }
            if let tiles = bodyView.mediaGrid?.tilePreviewFrames(in: self), !tiles.isEmpty {
                frames[.quotedThumbnails] = tiles
                if tiles.count > 1 {
                    frames[.quotedThumbnailGaps] = Self.gaps(inRow: tiles)
                }
            }
        }
        return frames
    }

    /// 誰が何をしたかの行の字面。上端は最初のベースラインから、下端は最後のベースラインから、emボックスで測る。上下の間隔は、この上端と下端から測るため。
    private func headerGlyphsFrame() -> [CGRect]? {
        guard let label = headerLabel.previewFrame(in: self)?.first else { return nil }
        let top = headerLabel.frame.minY + headerBaselines.first - headerLabel.glyphsTopInset
        let bottom = headerLabel.frame.maxY - headerBaselines.lastFromBottom + current.metrics.headerFont.pointSize * GlyphMetrics.emBoxDescent
        return [CGRect(x: label.minX, y: top, width: label.width, height: max(bottom - top, 0))]
    }

    /// 名前の前に差し込んだアバターと、アバターと名前の間隔。アバターを差し込んでいなければ空。
    private func headerAvatarPreviewFrames() -> AppearancePreviewFrames {
        guard let text = headerLabel.attributedText, !headerLabel.isHidden else { return [:] }
        var index: Int?
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, stop in
            guard value != nil else { return }
            index = range.location
            stop.pointee = true
        }
        guard let index else { return [:] }
        let layout = headerLabel.textLayout(of: text)
        func frame(at index: Int) -> CGRect? {
            guard index < text.length else { return nil }
            return headerLabel.characterFrame(at: index, in: text, contentStorage: layout.contentStorage, layoutManager: layout.layoutManager)
                .map { headerLabel.convert($0, to: self) }
        }
        guard let avatar = frame(at: index) else { return [:] }
        var frames: AppearancePreviewFrames = [.notificationHeaderAvatar: [avatar]]
        // 間隔は、アバターの後ろの空白の幅と、その字送りの和。TextKit 2で空白の後ろの文字の位置を測ると、空白の字送りがUILabelの描く位置どおりに入らない（字送りを20増やしても6.5しか動かなかった）ため、文字の属性から求める。
        if index + 1 < text.length, let font = text.attribute(.font, at: index + 1, effectiveRange: nil) as? UIFont {
            let space = (" " as NSString).size(withAttributes: [.font: font]).width
            let kern = text.attribute(.kern, at: index + 1, effectiveRange: nil) as? CGFloat ?? 0
            frames[.notificationHeaderAvatarGap] = [CGRect(x: avatar.maxX, y: avatar.minY, width: max(space + kern, 0), height: avatar.height)]
        }
        return frames
    }

    /// まとめた行で並べたアバターと、アバター同士のあいだ。行の幅で切れた分は、見えている部分だけにする。
    private func groupAvatarPreviewFrames() -> AppearancePreviewFrames {
        guard !groupAvatarClip.isHidden, !groupAvatarViews.isEmpty else { return [:] }
        let clip = groupAvatarClip.convert(groupAvatarClip.bounds, to: self)
        let avatars = groupAvatarViews.compactMap { view -> CGRect? in
            let frame = view.convert(view.bounds, to: self)
            // サイズ0のアバターも位置を示せるよう、クリッピング領域と重ならないときだけ除く。
            guard frame.minX < clip.maxX || frame.width == 0 else { return nil }
            return CGRect(x: frame.minX, y: frame.minY, width: max(min(frame.maxX, clip.maxX) - frame.minX, 0), height: frame.height)
        }
        var frames: AppearancePreviewFrames = [.groupAvatars: avatars]
        if avatars.count > 1 {
            frames[.groupAvatarGaps] = Self.gaps(inRow: avatars)
        }
        return frames
    }

    /// 1列に並べたフレーム間の間隔。`AppearanceHighlight.gaps(between:)`は縦の重なりで隣を探すため、
    /// サイズを0にして高さがなくなったフレームでは隣が見つからず、ハイライトのバーが表示されなくなる。1列と分かっているので、左から順に隣とみなす。
    private static func gaps(inRow frames: [CGRect]) -> [CGRect] {
        let sorted = frames.sorted { $0.minX < $1.minX }
        return zip(sorted, sorted.dropFirst()).map { left, right in
            CGRect(x: left.maxX, y: left.minY, width: max(right.minX - left.maxX, 0), height: left.height)
        }
    }
}

extension NotificationContentView: ReactionGlowHosting {
    var isShowingReactionGlow: Bool { reactionGlowView.isShowing }
    func setReactionGlowSeparator(leading: CGFloat?) { reactionGlowView.setSeparator(leading: leading) }
    var reactionGlowSeparatorFrame: CGRect? { reactionGlowView.separatorLineFrame }
}

extension NotificationContentView: UIGestureRecognizerDelegate {
    /// 誰が何をしたかの行のタップは、「続きを読む」の上では受けない。
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIControl)
    }
}
