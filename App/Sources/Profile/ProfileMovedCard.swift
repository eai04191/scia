import SciaCore
import UIKit

/// 引っ越したアカウントのプロフィールで、名前の下に置く引っ越し先のカード。決まりはdocs/profile.mdの「引っ越したアカウント」にある。
final class ProfileMovedCard: UIControl {
    struct Content: Equatable {
        /// 引っ越し先。
        let account: Account
        let avatar: AvatarAppearance
        let animatesCustomEmojis: Bool
        let text: TextAppearance
        let display: UserDisplay.Snapshot
        let emojiDisplays: CustomEmojiDisplays
    }

    private static let avatarSide: CGFloat = 40

    private let messageLabel = UILabel()
    private let avatarView: AvatarView
    private let nameLabel = EmojiLabel()
    private let handleLabel = UILabel()
    private let chevron = UIImageView()
    private let emojiImages: EmojiImageStore<UIImage>
    private let settings: AppSettings
    private(set) var content: Content?
    /// カードが選択された。引っ越し先を渡す。
    var onOpen: ((Account) -> Void)?

    init(emojiImages: EmojiImageStore<UIImage>, avatarImages: AvatarImageStore<UIImage>, settings: AppSettings) {
        self.emojiImages = emojiImages
        self.settings = settings
        avatarView = AvatarView(store: avatarImages)
        super.init(frame: .zero)
        backgroundColor = .secondarySystemFill
        layer.cornerRadius = ProfileCardMetrics.cornerRadius
        layer.cornerCurve = .continuous

        messageLabel.text = ProfileTexts.Header.moved
        messageLabel.font = .preferredFont(forTextStyle: .subheadline)
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 0
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        handleLabel.font = .preferredFont(forTextStyle: .footnote)
        handleLabel.adjustsFontForContentSizeCategory = true
        handleLabel.textColor = .secondaryLabel
        handleLabel.lineBreakMode = .byTruncatingTail
        chevron.image = UIImage(systemName: "chevron.forward", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .default).applying(UIImage.SymbolConfiguration(weight: .semibold)))
        chevron.tintColor = .secondaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        let names = UIStackView(arrangedSubviews: [nameLabel, handleLabel])
        names.axis = .vertical
        names.spacing = 2
        let row = UIStackView(arrangedSubviews: [avatarView, names, chevron])
        row.alignment = .center
        row.spacing = 10
        let stack = UIStackView(arrangedSubviews: [messageLabel, row])
        stack.axis = .vertical
        stack.spacing = 10
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let inset = ProfileCardMetrics.contentInset
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: Self.avatarSide),
            avatarView.heightAnchor.constraint(equalToConstant: Self.avatarSide),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in self?.open() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ content: Content) {
        guard content != self.content else { return }
        self.content = content
        redraw()
    }

    /// 名前を再描画する。表示名のカスタム絵文字が読み込まれたときに呼ぶ。
    func redraw() {
        guard let content else { return }
        let account = content.account
        let display = settings.userDisplays.display(of: account, in: settings)
        let avatar = display.avatar(animates: content.avatar.animates)
        avatarView.apply(AvatarView.Content(url: avatar.url, appearance: content.avatar, animates: avatar.animates))
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let bold = font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? font
        nameLabel.emojiImages = content.animatesCustomEmojis ? emojiImages : nil
        nameLabel.attributedText = RichTextRenderer(font: bold, textColor: .label, settings: settings, text: content.text, emojiImages: emojiImages)
            .render(.plain(display.name, emojis: display.emojis))
            .truncatingTail(alignment: .natural)
        handleLabel.text = "@\(account.acct)"
        // 描いた名前を読ませる。カスタム絵文字の`:shortcode:`を読ませないため。
        accessibilityLabel = ProfileTexts.Header.movedAccessibilityLabel(name: nameLabel.attributedText?.string ?? display.name, acct: account.acct)
    }

    /// 表示名に、`urls`のどれかのカスタム絵文字を使っている。
    func uses(emojiURLs urls: Set<URL>) -> Bool {
        guard let account = content?.account else { return false }
        return settings.userDisplays.display(of: account, in: settings).emojis.hasImage(in: urls)
    }

    private func open() {
        guard let account = content?.account else { return }
        onOpen?(account)
    }

    /// 読み上げでダブルタップしたときも開く。`UIControl`はタップで`touchUpInside`を送るが、読み上げの操作では送らないため。
    override func accessibilityActivate() -> Bool {
        open()
        return true
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
}
