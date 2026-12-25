import SciaCore
import UIKit

/// タイムライン末尾の、古い投稿や通知の読み込み状態を出すフッター。
final class TimelineFooterView: UICollectionReusableView {
    /// 読み込めなかったときのボタンを選択したら、出している理由を渡して呼ぶ。
    var onRecover: ((ErrorPresentation) -> Void)?

    private var failure: ErrorPresentation?
    private let indicator = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()
    private lazy var retryButton = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in
        guard let self, let failure else { return }
        onRecover?(failure)
    })
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true

        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        [indicator, label, retryButton].forEach(stack.addArrangedSubview)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ state: TimelineViewController.FooterState, reachedEndText: String) {
        switch state {
        case .idle:
            indicator.stopAnimating()
            label.text = nil
            retryButton.isHidden = true
        case .loading:
            indicator.startAnimating()
            label.text = nil
            retryButton.isHidden = true
        case .failed(let presentation):
            indicator.stopAnimating()
            label.attributedText = presentation.attributedText(sentence: TimelineScreenTexts.footerFailure(reason:), textStyle: .footnote)
            failure = presentation
            retryButton.configuration?.title = TimelineScreenTexts.recovery(from: presentation)
            retryButton.isHidden = false
        case .reachedEnd:
            indicator.stopAnimating()
            label.text = reachedEndText
            retryButton.isHidden = true
        }
        label.isHidden = label.text == nil
    }
}
