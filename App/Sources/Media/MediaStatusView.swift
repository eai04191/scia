import SciaCore
import UIKit

/// ビューアのページに出す、読み込み中と、表示できない場合の状態表示。動画とGIFの最初のフレームを描画するまでと、画像、動画、GIFを読み込めなかったとき、
/// アプリで表示できない種類のファイルで使う。表示できないときは、ブラウザで開けるなら「ブラウザで開く」を添える。
/// 自分のサーバーにないファイルは、ブラウザで開く代わりに元のサーバーから読み込むボタンを出すことがある（docs/unfetched-media.md）。
/// ページいっぱいに広げ、ボタン以外のタッチは受けずに、下の画像や映像に渡す。
///
/// 表示できない状態は、iOS標準の`UIContentUnavailableView`で出す。明るいサムネイルの上でも読めるよう、ページを半透明の黒で暗くする。
/// 暗くするのをぼかし（`UIVisualEffectView`）にしないのは、閉じ始めにビューアが撮るスナップショット（`snapshotView`）にぼかしが描かれず、背景だけが1フレームで消えるため。
final class MediaStatusView: UIView {
    enum State: Equatable {
        case hidden
        case loading
        /// 表示できない状態。値は表示する文言。
        case failed(String)
    }

    /// 「ブラウザで開く」の代わりに出すボタン。
    struct Button {
        var title: String
        /// ファイルの種類とサイズ。
        var subtitle: String?
        /// ボタンの中にスピナーを出す。
        var isWaiting: Bool
        var action: () -> Void
    }

    private(set) var state = State.hidden
    /// 表示できないときに「ブラウザで開く」で呼ぶ。nilならボタンを出さない。
    var onOpen: (() -> Void)? {
        didSet { applyContent() }
    }
    /// 表示できないときに「ブラウザで開く」の代わりに出すボタン。
    var button: Button? {
        didSet { applyContent() }
    }

    private let circle = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let dim = UIView()
    private let content = UIContentUnavailableView(configuration: .empty())

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        circle.alpha = 0
        circle.layer.cornerRadius = Self.circleDiameter / 2
        addSubview(circle)
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        circle.addSubview(spinner)
        for view in [dim, content] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.alpha = 0
            addSubview(view)
        }
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: Self.circleDiameter),
            circle.heightAnchor.constraint(equalToConstant: Self.circleDiameter),
            circle.centerXAnchor.constraint(equalTo: centerXAnchor),
            circle.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyContent()
    }

    private func applyContent() {
        guard case .failed(let text) = state else { return }
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.text = text
        if let button {
            configuration.button = buttonConfiguration(title: button.title, subtitle: button.subtitle, isWaiting: button.isWaiting)
            configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.button?.action() }
        } else if onOpen != nil {
            configuration.button = buttonConfiguration(title: MediaViewerTexts.openInBrowser, subtitle: nil, isWaiting: false)
            configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.onOpen?() }
        }
        content.configuration = configuration
    }

    private func buttonConfiguration(title: String, subtitle: String?, isWaiting: Bool) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.filled()
        let colors = TintFill.colors(for: self, on: .plain)
        configuration.baseBackgroundColor = colors.fill
        configuration.baseForegroundColor = colors.foreground
        configuration.cornerStyle = .capsule
        configuration.title = title
        configuration.subtitle = subtitle
        configuration.titleAlignment = .center
        configuration.showsActivityIndicator = isWaiting
        return configuration
    }

    /// ボタン以外のタッチは、下の画像や映像のタップ、ダブルタップ、長押しに渡す。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard case .failed = state, content.alpha > 0 else { return false }
        return buttons.contains { $0.point(inside: convert(point, to: $0), with: event) }
    }

    /// ボタンに触れているか。ページのジェスチャーに、そのタッチを渡さないために使う。
    func isButtonTouch(_ touch: UITouch) -> Bool {
        guard let view = touch.view else { return false }
        return buttons.contains { view.isDescendant(of: $0) }
    }

    private var buttons: [UIButton] {
        var found: [UIButton] = []
        var pending: [UIView] = [content]
        while let view = pending.popLast() {
            if let button = view as? UIButton {
                found.append(button)
            } else {
                pending.append(contentsOf: view.subviews)
            }
        }
        return found
    }

    /// 状態を更新する。`animated`がtrueなら、前の表示をフェードアウトさせ、新しい表示をフェードインさせる。
    func setState(_ state: State, animated: Bool) {
        guard state != self.state else { return }
        self.state = state
        applyContent()
        if state == .loading {
            spinner.startAnimating()
        }
        let isFailed = if case .failed = state { true } else { false }
        let changes = {
            self.circle.alpha = state == .loading ? 1 : 0
            self.dim.alpha = isFailed ? 1 : 0
            self.content.alpha = isFailed ? 1 : 0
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

    /// 動画コントロールの表示・非表示切り替え（`VideoControlsView.setControlsHidden`）と揃える。
    static let fadeDuration: TimeInterval = 0.2
    private static let circleDiameter: CGFloat = 48
}
