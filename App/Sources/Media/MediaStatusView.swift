import SciaCore
import UIKit

/// ビューアのページの中央に出す、読み込み中と、見せられないことの表示。動画とGIFの最初のコマを描くまでと、画像、動画、GIFを読み込めなかったとき、
/// アプリで表示できない種類のファイルで使う。見せられないときは、ブラウザで開けるなら「ブラウザで開く」を添える。
/// 自分のサーバーにないファイルは、設定がオンなら「元のサーバーから読み込む」も添え、応答を待つ間は文の代わりにスピナーを出す（docs/unfetched-media.md）。
/// ページいっぱいに広げ、ボタンのほかのタッチは受けずに、下の画像や映像に渡す。
///
/// 明るいサムネイルの上でも読めるよう、半透明の黒の下地に白で描く。下地をぼかし（`UIVisualEffectView`）にしないのは、
/// 閉じ始めにビューアが描くスナップショット（`snapshotView`）にぼかしが描かれず、下地だけが一コマで消えるため。
final class MediaStatusView: UIView {
    enum State: Equatable {
        case hidden
        case loading
        /// 見せられない。値は出す文言。
        case failed(String)
        /// 見せられないときと同じ下地とボタンで、文の代わりにスピナーを出す。ボタンを選択できるまま応答を待つ。
        case waiting
    }

    /// 「元のサーバーから読み込む」のボタン。
    struct OriginButton {
        var title: String
        /// ボタンの中にスピナーを出す。
        var isWaiting: Bool
        var isEnabled: Bool
        var action: () -> Void
    }

    private(set) var state = State.hidden
    /// 見せられないときに「ブラウザで開く」で呼ぶ。nilならボタンを出さない。
    var onOpen: (() -> Void)? {
        didSet { openButton.isHidden = onOpen == nil }
    }
    /// 見せられないときと応答を待つ間に出す「元のサーバーから読み込む」。nilならボタンを出さない。
    var originButton: OriginButton? {
        didSet {
            loadButton.configuration?.title = originButton?.title
            loadButton.configuration?.showsActivityIndicator = originButton?.isWaiting ?? false
            loadButton.isEnabled = originButton?.isEnabled ?? false
            loadButton.isHidden = originButton == nil
        }
    }

    private let circle = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let capsule = UIView()
    private let failureLabel = UILabel()
    private let inlineSpinner = UIActivityIndicatorView(style: .medium)
    private let openButton = UIButton(configuration: .filled())
    private let loadButton = UIButton(configuration: .filled())

    override init(frame: CGRect) {
        super.init(frame: frame)
        for platter in [circle, capsule] {
            platter.translatesAutoresizingMaskIntoConstraints = false
            platter.backgroundColor = UIColor.black.withAlphaComponent(0.5)
            platter.alpha = 0
            addSubview(platter)
        }
        circle.layer.cornerRadius = Self.circleDiameter / 2
        capsule.layer.cornerRadius = Self.capsuleCornerRadius
        capsule.layer.cornerCurve = .continuous
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(spinner)
        Self.styleMessage(failureLabel)
        for button in [loadButton, openButton] {
            Self.style(button)
            button.isHidden = true
        }
        openButton.configuration?.title = MediaViewerTexts.openInBrowser
        openButton.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .primaryActionTriggered)
        loadButton.addAction(UIAction { [weak self] _ in self?.originButton?.action() }, for: .primaryActionTriggered)
        // UIKitは選択できないボタンの文字と地を暗い色にし、半透明の黒の下地の上では読めなくなる。白のまま薄くして、選択できないことを出す。
        loadButton.configurationUpdateHandler = { button in
            let isEnabled = button.isEnabled
            button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .preferredFont(forTextStyle: .subheadline)
                attributes.foregroundColor = isEnabled ? .white : .dimmedWhiteText(alpha: 0.6)
                return attributes
            }
            button.configuration?.background.backgroundColorTransformer = UIConfigurationColorTransformer { _ in
                UIColor.white.withAlphaComponent(isEnabled ? 0.2 : 0.1)
            }
        }
        inlineSpinner.color = .white
        inlineSpinner.isHidden = true
        messageSlot.translatesAutoresizingMaskIntoConstraints = false
        for view in [failureLabel, inlineSpinner] {
            place(view, in: messageSlot)
        }
        NSLayoutConstraint.activate([
            Self.hugging(messageSlot.widthAnchor.constraint(equalToConstant: 0)),
            Self.hugging(messageSlot.heightAnchor.constraint(equalToConstant: 0)),
        ])
        let stack = UIStackView(arrangedSubviews: [messageSlot, loadButton, openButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        capsule.addSubview(stack)
        let padding = Self.capsulePadding
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: Self.circleDiameter),
            circle.heightAnchor.constraint(equalToConstant: Self.circleDiameter),
            circle.centerXAnchor.constraint(equalTo: centerXAnchor),
            circle.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            capsule.centerXAnchor.constraint(equalTo: centerXAnchor),
            capsule.centerYAnchor.constraint(equalTo: centerYAnchor),
            capsule.leadingAnchor.constraint(greaterThanOrEqualTo: layoutMarginsGuide.leadingAnchor),
            stack.topAnchor.constraint(equalTo: capsule.topAnchor, constant: padding.top),
            stack.bottomAnchor.constraint(equalTo: capsule.bottomAnchor, constant: -padding.bottom),
            stack.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: padding.left),
            stack.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -padding.right),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 出しうる文と「元のサーバーから読み込む」の文言。透明な見本としてカプセルの中に置き、文を出す場所とボタンを、それぞれ一番大きい見本に合わせる。
    /// 応答が来てスピナーが文に替わったり、ボタンに大きさが足されたりしても、カプセルの大きさを変えないため。
    var reservedTexts = UnfetchedMediaState.ReservedTexts(messages: [], originTitles: []) {
        didSet {
            guard reservedTexts != oldValue else { return }
            reservations.forEach { $0.removeFromSuperview() }
            reservations = reservedTexts.messages.map { text in
                let label = UILabel()
                Self.styleMessage(label)
                label.text = text
                label.setContentCompressionResistancePriority(.required - 1, for: .horizontal)
                place(label, in: messageSlot)
                return label
            } + reservedTexts.originTitles.map { title in
                let button = UIButton(configuration: .filled())
                Self.style(button)
                button.configuration?.title = title
                button.configuration?.showsActivityIndicator = true
                // 見本は幅が決まっていないので、そのままでは折り返して幅を狭く見積もる。1行にし、画面に収まらない文字の大きさでは、本物のボタンが見本に合わせるのをやめて折り返す。
                button.configuration?.titleLineBreakMode = .byTruncatingTail
                button.setContentCompressionResistancePriority(.required - 1, for: .horizontal)
                button.translatesAutoresizingMaskIntoConstraints = false
                capsule.addSubview(button)
                NSLayoutConstraint.activate([
                    button.centerXAnchor.constraint(equalTo: loadButton.centerXAnchor),
                    button.centerYAnchor.constraint(equalTo: loadButton.centerYAnchor),
                    Self.yielding(loadButton.widthAnchor.constraint(greaterThanOrEqualTo: button.widthAnchor)),
                    Self.yielding(loadButton.heightAnchor.constraint(greaterThanOrEqualTo: button.heightAnchor)),
                ])
                return button
            }
            for view in reservations {
                view.alpha = 0
                view.isUserInteractionEnabled = false
                view.isAccessibilityElement = false
                view.accessibilityElementsHidden = true
            }
        }
    }

    private let messageSlot = UIView()
    private var reservations: [UIView] = []

    /// 文を出す場所の中央に置き、場所をこのビューより小さくしない。
    private func place(_ view: UIView, in slot: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        slot.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
            view.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            view.leadingAnchor.constraint(greaterThanOrEqualTo: slot.leadingAnchor),
            view.topAnchor.constraint(greaterThanOrEqualTo: slot.topAnchor),
        ])
    }

    private static func yielding(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
        constraint.priority = .required - 1
        return constraint
    }

    private static func hugging(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
        constraint.priority = .defaultLow
        return constraint
    }

    private static func styleMessage(_ label: UILabel) {
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
    }

    private static func style(_ button: UIButton) {
        button.configuration?.baseForegroundColor = .white
        // 半透明の黒の下地の上でボタンと分かるよう、下地より明るくする。
        button.configuration?.baseBackgroundColor = UIColor.white.withAlphaComponent(0.2)
        button.configuration?.cornerStyle = .capsule
        button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .subheadline)
            return attributes
        }
    }

    /// ボタンのほかは下の画像や映像のタップ、ダブルタップ、長押しに渡す。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard state.showsCapsule, capsule.alpha > 0 else { return false }
        return [loadButton, openButton].contains { !$0.isHidden && $0.point(inside: convert(point, to: $0), with: event) }
    }

    /// ボタンに触れているか。ページのジェスチャーに、そのタッチを渡さないために使う。
    func isButtonTouch(_ touch: UITouch) -> Bool {
        guard let view = touch.view else { return false }
        return view.isDescendant(of: openButton) || view.isDescendant(of: loadButton)
    }

    /// 出すものを替える。`animated`なら、前に出していたものを薄くして消し、新しく出すものをフェードインさせる。
    func setState(_ state: State, animated: Bool) {
        guard state != self.state else { return }
        self.state = state
        if case .failed(let text) = state {
            failureLabel.text = text
        }
        failureLabel.isHidden = state == .waiting
        inlineSpinner.isHidden = state != .waiting
        if state == .waiting {
            inlineSpinner.startAnimating()
        } else {
            inlineSpinner.stopAnimating()
        }
        if state == .loading {
            spinner.startAnimating()
        }
        let changes = {
            self.circle.alpha = state == .loading ? 1 : 0
            self.capsule.alpha = state.showsCapsule ? 1 : 0
        }
        let completion = { [weak self] in
            guard let self, self.state != .loading else { return }
            self.spinner.stopAnimating()
        }
        guard animated else {
            changes()
            completion()
            return
        }
        UIView.animateSpring(duration: Self.fadeDuration, in: self, changes: changes, completion: completion)
    }

    /// 出すものとボタンを一緒に替える。
    func update(state: State, originButton: OriginButton?, animated: Bool) {
        self.originButton = originButton
        setState(state, animated: animated)
    }

    /// 動画の操作の部品の出し入れ（`VideoControlsView.setControlsHidden`）と揃える。
    static let fadeDuration: TimeInterval = 0.2
    private static let circleDiameter: CGFloat = 48
    private static let capsuleCornerRadius: CGFloat = 12
    private static let capsulePadding = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
}

extension MediaStatusView.State {
    /// 文かスピナーを、ボタンと一緒に下地の上に出す。
    fileprivate var showsCapsule: Bool {
        switch self {
        case .failed, .waiting: true
        case .hidden, .loading: false
        }
    }
}
