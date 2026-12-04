import SciaCore
import UIKit

/// アプリ内通知を1件表示するガラス効果のカプセルビュー。配置と自動消去のタイマーは`NoticeStackView`が管理する。
///
/// UIButtonの構成では先頭の処理中インジケーターと末尾の「›」を両立できず、文言の省略時に件数と「›」を残せないため、独自に実装している。
final class NoticeChip: UIControl {
    /// ヒット領域の最小サイズ。描画上のフレームがこれより小さければ外側へ広げる。
    static let minimumHitSize: CGFloat = 44

    /// 出現時の不透明度とスケールをアニメーションさせるためのコンテナビュー。`UIVisualEffectView`自体の不透明度を変更してもアニメーションにならないため。
    private let appearanceView = UIView()
    private let effectView = UIVisualEffectView(effect: UIGlassEffect())
    private let iconView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let disclosureView = UIImageView(image: UIImage(systemName: "chevron.right"))
    private(set) var notice: Notice?

    /// タッチ中か、VoiceOverフォーカスが当たっているか。
    private(set) var isHeld = false
    private var isTouching = false {
        didSet { updateHeld() }
    }
    private var isAccessibilityFocused = false {
        didSet { updateHeld() }
    }
    /// 上方向のスワイプで閉じる操作の途中かどうか。ドラッグ中もホールド状態として扱う。
    var isPanning = false {
        didSet { updateHeld() }
    }
    /// スワイプ開始時点でチップが上下にオフセットされていた量。元の位置へ戻る途中に再ドラッグされた場合、見えている位置から指に追従させる。
    var panStartOffset: CGFloat = 0
    /// `isHeld`が変わったときに呼ぶ。
    var onHoldChange: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        effectView.cornerConfiguration = .capsule()
        effectView.isUserInteractionEnabled = false
        // 文言の切り替えとリサイズのアニメーション中に、新旧の文言がガラス領域の外にはみ出さないよう、コンテンツをガラスの形状でクリップする。
        effectView.contentView.clipsToBounds = true
        effectView.contentView.layer.cornerCurve = .continuous
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .medium)
        iconView.tintColor = .label
        spinner.hidesWhenStopped = true
        // 進捗の数値が変わるたびに幅がガタつかないよう、等幅数字を使う。
        titleLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .monospacedDigitSystemFont(ofSize: 15, weight: .regular))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        // 長い文言は2行まで折り返し、それでも収まらない場合は2行目の末尾を省略する。
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        countLabel.font = .preferredFont(forTextStyle: .subheadline)
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = .secondaryLabel
        disclosureView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
            .applying(UIImage.SymbolConfiguration(weight: .semibold))
        disclosureView.tintColor = .secondaryLabel
        // 文言が長い場合でも件数と「›」は残し、文言のみを省略する。
        for view in [iconView, spinner, countLabel, disclosureView] as [UIView] {
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
            view.setContentHuggingPriority(.required, for: .horizontal)
        }
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = UIStackView(arrangedSubviews: [iconView, spinner, titleLabel, countLabel, disclosureView])
        stack.spacing = 6
        stack.alignment = .center
        stack.setCustomSpacing(4, after: countLabel)
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.contentView.addSubview(stack)
        appearanceView.isUserInteractionEnabled = false
        appearanceView.translatesAutoresizingMaskIntoConstraints = false
        appearanceView.addSubview(effectView)
        addSubview(appearanceView)
        NSLayoutConstraint.activate([
            appearanceView.topAnchor.constraint(equalTo: topAnchor),
            appearanceView.leadingAnchor.constraint(equalTo: leadingAnchor),
            appearanceView.trailingAnchor.constraint(equalTo: trailingAnchor),
            appearanceView.bottomAnchor.constraint(equalTo: bottomAnchor),
            effectView.topAnchor.constraint(equalTo: appearanceView.topAnchor),
            effectView.leadingAnchor.constraint(equalTo: appearanceView.leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: appearanceView.trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: appearanceView.bottomAnchor),
            stack.topAnchor.constraint(equalTo: effectView.contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: effectView.contentView.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: effectView.contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: effectView.contentView.trailingAnchor, constant: -16),
        ])
        isAccessibilityElement = true
        addAction(UIAction { [weak self] _ in self?.perform() }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 1行に収まる場合はその幅を、収まらない場合は`maxWidth`を上限として2行まで折り返した高さを返す。
    /// 複数行ラベルは1行時の幅と指定幅での折り返しを自動計算できないため、まず1行で計測し、収まらない場合のみ本文に使える幅を指定して再計測する。
    func fittingSize(maxWidth: CGFloat) -> CGSize {
        titleLabel.numberOfLines = 1
        titleLabel.preferredMaxLayoutWidth = 0
        let oneLine = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let oneLineTitleWidth = titleLabel.intrinsicContentSize.width
        titleLabel.numberOfLines = 2
        guard oneLine.width > maxWidth else { return oneLine }
        // アイコン、件数、「›」、余白の幅は1行のときと変わらない。
        let otherWidth = oneLine.width - oneLineTitleWidth
        titleLabel.preferredMaxLayoutWidth = max(maxWidth - otherWidth, 0)
        let wrapped = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: maxWidth, height: wrapped.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // ガラスのカプセルと同じ角のradiusでクリップする。サイズ変更のアニメーション中に呼ばれれば、角のradiusも追従する。
        effectView.contentView.layer.cornerRadius = bounds.height / 2
    }

    /// 薄い透明かつ少し縮小した状態から出現する。チップ自体の不透明度とtransformはスタック側がスワイプや非表示制御に使うため、`appearanceView`に適用して動かす。
    /// チップ自体に適用すると、出現途中にタッチされた際、指に追従するtransformで出現アニメーションが中断され、サイズや不透明度が1フレームで切り替わってしまうため。
    func animateAppearance(duration: TimeInterval) {
        appearanceView.alpha = 0
        // 「視差効果を減らす」が有効な場合は、サイズを変えずにフェードインのみ行う。
        if !UIAccessibility.isReduceMotionEnabled {
            appearanceView.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        }
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.appearanceView.alpha = 1
            self.appearanceView.transform = .identity
        }
    }

    /// 古い文言をフェードアウトさせながら新しい文言へクロスフェードする。チップ全体ではなくガラス内部のコンテンツのみを切り替え、ガラス領域の外には描画しない。
    func crossfade(to notice: Notice, duration: TimeInterval) {
        UIView.transition(with: effectView.contentView, duration: duration, options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]) {
            self.apply(notice)
        }
    }

    /// 表示内容を更新する。VoiceOverの読み上げはスタック側が`announce`で行う。
    func apply(_ notice: Notice) {
        self.notice = notice
        titleLabel.text = notice.text
        switch notice.kind {
        case .progress:
            iconView.isHidden = true
            spinner.isHidden = false
            spinner.startAnimating()
        case .success, .failure:
            spinner.stopAnimating()
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = UIImage(systemName: notice.kind == .success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
        case .info:
            // 成功でも失敗でもないため、どちらのアイコンとも取り違えないようアイコンを付けず、文言だけで伝える。
            spinner.stopAnimating()
            spinner.isHidden = true
            iconView.isHidden = true
        }
        countLabel.text = notice.additionalCount > 0 ? NoticeTexts.additionalCount(notice.additionalCount) : nil
        countLabel.isHidden = notice.additionalCount == 0
        let hint: String?
        switch notice.action {
        case .none:
            hint = nil
            disclosureView.isHidden = true
        case .disclosure(let text, _):
            hint = text
            disclosureView.isHidden = false
        case .immediate(let text, _):
            hint = text
            disclosureView.isHidden = true
        }
        // 「›」は読ませず、選択すると何が起きるかをヒントで伝える。
        accessibilityLabel = notice.additionalCount > 0 ? NoticeTexts.accessibilityLabel(title: notice.title, additionalCount: notice.additionalCount) : notice.title
        accessibilityValue = notice.value
        accessibilityHint = hint
        var traits: UIAccessibilityTraits = notice.isActionable ? .button : .staticText
        if notice.kind == .progress {
            traits.insert(.updatesFrequently)
        }
        accessibilityTraits = traits
    }

    /// 初回表示時と、文言・種類・件数のいずれかが変わったときにVoiceOverで読み上げる。進捗が変わっただけでは読み上げない。
    func announce(changingFrom previous: Notice?) {
        guard let notice else { return }
        guard previous == nil || previous?.title != notice.title || previous?.kind != notice.kind || previous?.additionalCount != notice.additionalCount else { return }
        UIAccessibility.post(notification: .announcement, argument: accessibilityLabel)
    }

    private func perform() {
        switch notice?.action {
        case .some(.disclosure(_, let handler)), .some(.immediate(_, let handler)): handler()
        case .some(.none), nil: break
        }
    }

    override func accessibilityActivate() -> Bool {
        guard notice?.isActionable == true else { return false }
        perform()
        return true
    }

    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        isAccessibilityFocused = true
    }

    override func accessibilityElementDidLoseFocus() {
        super.accessibilityElementDidLoseFocus()
        isAccessibilityFocused = false
    }

    // MARK: タッチ状態

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        isTouching = true
        return super.beginTracking(touch, with: event)
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        super.endTracking(touch, with: event)
        let isInside = touch.map { point(inside: $0.location(in: self), with: event) } ?? false
        isTouching = false
        if isInside {
            sendActions(for: .primaryActionTriggered)
        }
    }

    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        isTouching = false
    }

    /// アクションを持たないチップも上スワイプで閉じられるようタッチイベントを受け付ける。押されている状態で半透明にするのはアクションが有効なときだけ。
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue, notice?.isActionable == true || !isHighlighted else { return }
            UIView.animate(withDuration: isHighlighted ? 0 : 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.effectView.contentView.alpha = self.isHighlighted ? 0.5 : 1
            }
        }
    }

    private func updateHeld() {
        let held = isTouching || isAccessibilityFocused || isPanning
        guard held != isHeld else { return }
        isHeld = held
        onHoldChange?()
    }

    /// 描画サイズが44ptに満たない場合でも、44pt四方まではヒット領域として扱う。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let dx = max(0, (Self.minimumHitSize - bounds.width) / 2)
        let dy = max(0, (Self.minimumHitSize - bounds.height) / 2)
        return bounds.insetBy(dx: -dx, dy: -dy).contains(point)
    }
}
