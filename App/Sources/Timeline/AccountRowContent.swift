import SciaCore
import UIKit

/// 人のリストの行の中身。左にアバター、右に表示名とハンドルを2行で並べる。アバターと文字の列は、投稿のセルと同じ位置に置く。
/// 保留中の通知の行では、ハンドルの下に、保留している通知の件数を3行目に足す。
struct AccountRowConfiguration: UIContentConfiguration {
    var avatar: AvatarView.Content
    var name: NSAttributedString
    var handle: NSAttributedString
    /// ハンドルの下に足す行。なければnil。
    var detail: NSAttributedString?
    var margins: NSDirectionalEdgeInsets
    var avatarSize: CGFloat
    /// アバターの列と、文字の列のあいだ。
    var avatarSpacing: CGFloat
    let avatarImages: AvatarImageStore<UIImage>
    /// 名前のアニメーションするカスタム絵文字を動かすときに、アニメーション版を読み込むストア。nilなら動かさない。
    var emojiImages: EmojiImageStore<UIImage>?

    func makeContentView() -> any UIView & UIContentView {
        AccountRowView(configuration: self)
    }

    func updated(for state: any UIConfigurationState) -> AccountRowConfiguration {
        self
    }
}

final class AccountRowView: UIView, UIContentView {
    private let avatarView: AvatarView
    private let nameLabel = FadingLabel()
    private let handleLabel = UILabel()
    private let detailLabel = UILabel()
    /// 名前とハンドルの2行を囲む枠。アバターの縦の中央に寄せるのに使う。
    private let textGuide = UILayoutGuide()
    private var current: AccountRowConfiguration
    /// 大きさで変わる制約。適用のたびに作り直す。
    private var variableConstraints: [NSLayoutConstraint] = []

    var configuration: any UIContentConfiguration {
        get { current }
        set {
            guard let configuration = newValue as? AccountRowConfiguration else { return }
            apply(configuration)
        }
    }

    init(configuration: AccountRowConfiguration) {
        current = configuration
        avatarView = AvatarView(store: configuration.avatarImages)
        super.init(frame: .zero)
        // 長い名前は投稿のセルと同じく行末をぼかし、ハンドルは末尾を省く。
        handleLabel.lineBreakMode = .byTruncatingTail
        detailLabel.lineBreakMode = .byTruncatingTail
        for view in [avatarView, nameLabel, handleLabel, detailLabel] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        addLayoutGuide(textGuide)
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply(configuration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 見本で示す、アバターの枠（docs/appearance.mdの「強調表示」）。
    var avatarPreviewFrame: [CGRect]? { avatarView.previewFrame(in: self) }

    /// 見本で示す、名前の文字のある部分の枠。ラベルは余った幅を受け持つので、文字の幅までにする。
    var namePreviewFrame: [CGRect]? {
        guard var frame = nameLabel.previewFrame(in: self)?.first else { return nil }
        frame.size.width = min(frame.width, ceil(nameLabel.intrinsicContentSize.width))
        return [frame]
    }

    private func apply(_ configuration: AccountRowConfiguration) {
        current = configuration
        avatarView.apply(configuration.avatar)
        nameLabel.emojiImages = configuration.emojiImages
        nameLabel.attributedText = configuration.name
        handleLabel.attributedText = configuration.handle
        detailLabel.attributedText = configuration.detail
        detailLabel.isHidden = configuration.detail == nil
        accessibilityLabel = [configuration.name.string, configuration.handle.string, configuration.detail?.string ?? ""]
            .map { $0.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joinedAsTextList

        NSLayoutConstraint.deactivate(variableConstraints)
        let margins = configuration.margins
        let textLeading = margins.leading + configuration.avatarSize + configuration.avatarSpacing
        // 人のリストは行の高さを画素に丸めるため、下の余白は少し縮められるようにしておく。
        let bottom = bottomAnchor.constraint(greaterThanOrEqualTo: avatarView.bottomAnchor, constant: margins.bottom)
        // 3行目があれば、文字の列の下端は3行目にする。
        let lastLabel = configuration.detail == nil ? handleLabel : detailLabel
        let textBottom = bottomAnchor.constraint(greaterThanOrEqualTo: lastLabel.bottomAnchor, constant: margins.bottom)
        let fit = bottomAnchor.constraint(equalTo: avatarView.bottomAnchor, constant: margins.bottom)
        fit.priority = .defaultLow
        let centered = textGuide.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor)
        centered.priority = .defaultHigh
        variableConstraints = [
            avatarView.topAnchor.constraint(equalTo: topAnchor, constant: margins.top),
            avatarView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margins.leading),
            avatarView.widthAnchor.constraint(equalToConstant: configuration.avatarSize),
            avatarView.heightAnchor.constraint(equalToConstant: configuration.avatarSize),
            // 2行の文字を、アバターの縦の中央に寄せる。文字がアバターより高いとき（大きな文字の設定など）は、上から並べて行を伸ばす。
            textGuide.topAnchor.constraint(equalTo: nameLabel.topAnchor),
            textGuide.bottomAnchor.constraint(equalTo: lastLabel.bottomAnchor),
            centered,
            nameLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: margins.top),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: textLeading),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margins.trailing),
            handleLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor),
            handleLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            handleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margins.trailing),
            detailLabel.topAnchor.constraint(equalTo: handleLabel.bottomAnchor),
            detailLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margins.trailing),
            bottom,
            textBottom,
            fit,
        ]
        NSLayoutConstraint.activate(variableConstraints)
    }
}

extension TimelineViewController {
    /// 人のリストの行。名前とハンドルは、「投稿の見た目」の項目ではなく、システムのリストの文字で描き、名前を太字にする。
    func accountConfiguration(for account: Account, base: UIListContentConfiguration) -> AccountRowConfiguration {
        let reads = renderValues.account
        let nameFont = base.textProperties.font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? base.textProperties.font
        let nameRenderer = RichTextRenderer(font: nameFont, textColor: base.textProperties.color, settings: settings, text: reads.text, emojiImages: emojiImages)
        let handle = NSAttributedString(string: "@\(account.acct)", attributes: [
            .font: base.secondaryTextProperties.font,
            .foregroundColor: UIColor.secondaryLabel,
        ])
        return AccountRowConfiguration(
            avatar: avatarContent(of: account, appearance: reads.avatar),
            name: nameRenderer.render(.plain(settings.userDisplays.display(of: account, in: settings).name, emojis: settings.userDisplays.display(of: account, in: settings).emojis)),
            handle: handle,
            margins: PostRenderSettings.Values.margins(reads.margins),
            avatarSize: reads.avatarSize,
            avatarSpacing: settings.layoutSpacing(.s2),
            avatarImages: avatarImages,
            emojiImages: reads.text.emojis.animatesCustom ? emojiImages : nil
        )
    }

    /// 保留中の通知の行。人のリストの行に、保留している通知の件数を足す。
    func notificationRequestConfiguration(for request: NotificationRequest, base: UIListContentConfiguration) -> AccountRowConfiguration {
        var configuration = accountConfiguration(for: request.account, base: base)
        configuration.detail = NSAttributedString(string: PostTexts.notificationRequestCount(request.notificationsCount), attributes: [
            .font: base.secondaryTextProperties.font,
            .foregroundColor: UIColor.secondaryLabel,
        ])
        return configuration
    }
}
