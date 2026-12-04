import SciaCore
import UIKit

/// タイムラインの行。スクロールの間に、行の大きさを測るのにかかった時間を、行の種類ごとに`FrameWork`へ渡す。
/// 行の大きさは、中身のビューではなくセルが測られるため、セルで測る。
final class TimelineCell: UICollectionViewListCell, SizingMeasurable {
    /// 行の高さを測るときに、スタックに残す行の種類と部品。測った時間に付ける名前にも使う。
    var sizingTrace = SizingTrace()
    /// 出している行。別の行を出し始めたかを見分ける。
    var itemID: TimelineViewController.ItemID?
    /// クラッシュの記録に使う、この行が描く投稿のID。投稿の行でなければnil。
    var crashMarkID: Status.ID?
    var crashGuard: PostCrashGuard?

    /// 押されている状態の色の強さを読むのに使う。
    var tuning = AppDependencies.tuning

    /// 押されている状態でコンテンツの手前に重ねるビュー。UIKitのハイライト色は背景に付くため、不透明な画像は元の色のまま残って目立つ。
    private(set) var highlightOverlay: UIView?

    var isShowingHighlightOverlay: Bool {
        highlightOverlay?.isHidden == false
    }

    private var isShowingHighlightBackground = false

    // `updateConfiguration(using:)`は上書きしない。上書きすると、中身が親を呼ぶだけでも、リアクションの数を入れ替える動きが始まらなくなる（`ReactionMotionTests`）。
    override var isHighlighted: Bool {
        didSet { updateHighlightAppearance() }
    }

    override var isSelected: Bool {
        didSet { updateHighlightAppearance() }
    }

    private func updateHighlightAppearance() {
        guard isHighlighted || isSelected else {
            highlightOverlay?.isHidden = true
            if isShowingHighlightBackground {
                isShowingHighlightBackground = false
                backgroundConfiguration = defaultBackgroundConfiguration().updated(for: configurationState)
            }
            return
        }
        var background = defaultBackgroundConfiguration().updated(for: configurationState)
        let color = background.resolvedBackgroundColor(for: tintColor)
        let contentAlpha = tuning.value(of: TuningCatalog.rowHighlightContentStrength)
        // 背景には手前のビューの色も重なるので、合わせてUIKitの色を`rowHighlightBackgroundStrength`の強さで出す分だけ、背景に残す。
        let backgroundAlpha = 1 - (1 - tuning.value(of: TuningCatalog.rowHighlightBackgroundStrength)) / (1 - contentAlpha)
        background.backgroundColor = color.withAlphaComponent(max(backgroundAlpha, 0))
        backgroundConfiguration = background
        isShowingHighlightBackground = true
        let overlay = highlightOverlay ?? makeHighlightOverlay()
        overlay.backgroundColor = color.withAlphaComponent(contentAlpha)
        // 縮小アニメーション中のスナップショットはセルの下端より下にも描画するため、セルサイズのビューでは覆いきれない。
        overlay.isHidden = shrinkSnapshot != nil
    }

    private func makeHighlightOverlay() -> UIView {
        let overlay = UIView(frame: bounds)
        overlay.isUserInteractionEnabled = false
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        insertSubview(overlay, aboveSubview: contentView)
        highlightOverlay = overlay
        return overlay
    }

    /// 縮小アニメーション中に重ねている縮小前のスナップショット。なくなったUIパーツの位置に表示する（`TimelineViewController.concealDownwardShrink`、`concealUpwardShrink`）。
    private var shrinkSnapshot: UIView?

    /// 縮小前のスナップショットを重ねているか。テストで閉じるアニメーションを確認するのに使う。
    var isShowingShrinkSnapshot: Bool {
        shrinkSnapshot != nil
    }

    /// 縮む前のスナップショットを重ねる。前に重ねていたスナップショットは外す。
    func showShrinkSnapshot(_ snapshot: UIView) {
        shrinkSnapshot?.removeFromSuperview()
        shrinkSnapshot = snapshot
        addSubview(snapshot)
        highlightOverlay?.isHidden = true
    }

    /// 縮み終えたらスナップショットを外す。途中で別のスナップショットに替わっていたら、そちらは外さない。
    func removeShrinkSnapshot(_ snapshot: UIView) {
        guard shrinkSnapshot === snapshot else { return }
        snapshot.removeFromSuperview()
        shrinkSnapshot = nil
        updateHighlightAppearance()
    }

    /// 縮む途中に中身を入れ直したら、スナップショットを外す。スナップショットは縮む前の中身なので、残すと新しい中身の手前に古い中身が見える。
    /// 縮む動きの途中で外れるので、まわりのアイテムがまだ動いていても、アクションバーはそのフレームで即座に消える。
    func discardShrinkSnapshot() {
        shrinkSnapshot?.removeFromSuperview()
        shrinkSnapshot = nil
        updateHighlightAppearance()
    }

    /// 縮む途中に別の投稿に使い回されたら、前の投稿のスナップショットを残さない。
    override func prepareForReuse() {
        super.prepareForReuse()
        discardShrinkSnapshot()
    }

    override func layoutSubviews() {
        // 中身のビューのレイアウトは、このあとに続く。
        crashGuard?.mark(crashMarkID)
        super.layoutSubviews()
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        crashGuard?.mark(crashMarkID)
        return FrameWork.measure("\(sizingTrace.row.rawValue).sizing") { sizingTrace.run(on: self, layoutAttributes) }
    }

    func measureSizing(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // 投稿の行は、制約ではなくレイアウトエンジンで並べるので、エンジンで高さを測る（docs/post-layout.md）。
        if let post = contentView as? PostContentView {
            let measured = attributes.copy() as? UICollectionViewLayoutAttributes ?? attributes
            measured.size.height = post.fittingHeight(width: attributes.size.width)
            return measured
        }
        (contentView as? NotificationContentView)?.prepareForFitting(width: attributes.size.width)
        return super.preferredLayoutAttributesFitting(attributes)
    }

    /// 高さを測るときにスタックに残す部品を、今の中身に合わせる。
    func updateSizingParts(from configuration: (any UIContentConfiguration)?) {
        sizingTrace.parts = (configuration as? any SizingTraceable)?.sizingParts ?? []
    }

    /// まとめて行う操作のために投稿を選んでいる間に、行の右上に出す丸。決まりはdocs/batch-actions.mdの「選んでいる間」にある。
    enum SelectionMark: Equatable {
        case unselected
        /// 選んだ順の番号。1から数える。
        case selected(Int)
    }

    private var selectionMarkView: SelectionMarkView?
    private var selectionTintView: UIView?

    /// 丸を出し、選んだ行の背景に薄く色を付ける。nilなら外す。
    /// 丸を出している間は、行内のUIパーツ（本文のリンク、添付ファイル、アバターなど）へのタッチを届かせず、行のタップによる選択・解除だけを受け付ける。
    func setSelectionMark(_ mark: SelectionMark?) {
        contentView.isUserInteractionEnabled = mark == nil
        guard let mark else {
            selectionMarkView?.isHidden = true
            selectionTintView?.isHidden = true
            return
        }
        let markView = selectionMarkView ?? makeSelectionMarkView()
        let tintView = selectionTintView ?? makeSelectionTintView()
        markView.isHidden = false
        markView.mark = mark
        bringSubviewToFront(markView)
        tintView.isHidden = mark == .unselected
    }

    private func makeSelectionMarkView() -> SelectionMarkView {
        let view = SelectionMarkView()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            view.topAnchor.constraint(equalTo: topAnchor, constant: 6),
        ])
        selectionMarkView = view
        return view
    }

    private func makeSelectionTintView() -> UIView {
        let view = UIView()
        view.backgroundColor = .tintColor.withAlphaComponent(0.1)
        view.isUserInteractionEnabled = false
        view.frame = bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        insertSubview(view, belowSubview: contentView)
        selectionTintView = view
        return view
    }
}

/// 選んでいる間の行の丸。選んでいない行は白い丸のフチだけ、選んだ行はアクセントカラーの丸に番号を出す。写真のピッカーで順番を付けて選ぶときと同じ見せ方にする。
private final class SelectionMarkView: UIView {
    private static let side: CGFloat = 24
    private let label = UILabel()

    var mark: TimelineCell.SelectionMark = .unselected {
        didSet { apply() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = Self.side / 2
        layer.borderWidth = 1.5
        label.translatesAutoresizingMaskIntoConstraints = false
        label.textAlignment = .center
        // 丸のサイズは決まっているので、Dynamic Typeで文字が大きい場合や3桁の番号では、丸に収まるまで縮小する。
        let font = UIFont.monospacedDigitFont(forTextStyle: .footnote)
        label.font = font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? font
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.4
        label.baselineAdjustment = .alignCenters
        addSubview(label)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side),
            heightAnchor.constraint(equalToConstant: Self.side),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -4),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SelectionMarkView, _) in view.apply() }
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        apply()
    }

    private func apply() {
        switch mark {
        case .unselected:
            backgroundColor = UIColor.black.withAlphaComponent(0.15)
            layer.borderColor = UIColor.white.cgColor
            label.text = nil
        case .selected(let number):
            // 番号の色は背景色から決める。白に固定すると、モノトーンのダークモードで白い背景に白い番号になってしまうため。
            let colors = TintFill.colors(for: self, on: .plain)
            backgroundColor = colors.fill
            label.textColor = colors.foreground
            // フチは、モノトーンのライトモードでも黒い背景から浮かないよう、番号と同じ色にする。
            layer.borderColor = colors.foreground.resolvedColor(with: traitCollection).cgColor
            label.text = "\(number)"
        }
    }
}

extension TimelineEntry {
    /// `FrameWork`で測った時間に付ける名前と、高さを測るときにスタックに残す名前に使う、行の種類。
    var rowKind: TimelineRowKind {
        switch self {
        case .status: .status
        case .pinned: .pinned
        case .gap: .gap
        case .notification: .notification
        case .unreadable: .unreadable
        case .account: .account
        case .notificationRequest: .notificationRequest
        case .search: .search
        }
    }
}
