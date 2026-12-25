import SciaCore
import UIKit

/// プロフィールの編集画面の入力欄。補完の候補を出している間は、ハードウェアキーボードで選べる。
@MainActor
protocol ProfileEditInput: UIView, UITextInput {
    var completionKeys: CompletionKeys { get set }
    var inputAccessoryView: UIView? { get set }
}

/// 1行の入力欄。表示名と、補足情報のラベルと内容に使う。
final class ProfileEditTextField: GlyphLanguageTextField, ProfileEditInput {
    var completionKeys = CompletionKeys()
    /// 補足情報の行の入力欄なら、その行。
    weak var fieldCell: ProfileEditFieldCell?
    /// 補完する語の種類。
    var completionKinds: Set<CompletionKind> = [.emoji]

    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .preferredFont(forTextStyle: .body)
        adjustsFontForContentSizeCategory = true
        clearButtonMode = .whileEditing
        returnKeyType = .next
    }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + completionKeys.commands(move: #selector(moveCompletion(_:)), confirm: #selector(confirmCompletion), dismiss: #selector(dismissCompletion))
    }

    @objc private func moveCompletion(_ command: UIKeyCommand) {
        completionKeys.move(command.input == UIKeyCommand.inputUpArrow ? -1 : 1)
    }

    @objc private func confirmCompletion() {
        completionKeys.confirm()
    }

    @objc private func dismissCompletion() {
        completionKeys.dismiss()
    }
}

/// 自己紹介の入力欄。スクロールせず、本文に合わせて行の高さを伸ばす。
final class ProfileEditTextView: GlyphLanguageTextView, ProfileEditInput {
    var completionKeys = CompletionKeys()
    private let placeholderLabel = UILabel()

    var placeholder: String? {
        get { placeholderLabel.text }
        set { placeholderLabel.text = newValue }
    }

    init() {
        super.init(frame: .zero, textContainer: nil)
        font = .preferredFont(forTextStyle: .body)
        adjustsFontForContentSizeCategory = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textContainer.lineFragmentPadding = 0
        placeholderLabel.font = font
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 外部からテキストを設定したときは入力変更のコールバックが来ないため、設定後に呼ぶ。
    func updatePlaceholder() {
        placeholderLabel.isHidden = !text.isEmpty
    }

    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + completionKeys.commands(move: #selector(moveCompletion(_:)), confirm: #selector(confirmCompletion), dismiss: #selector(dismissCompletion))
    }

    @objc private func moveCompletion(_ command: UIKeyCommand) {
        completionKeys.move(command.input == UIKeyCommand.inputUpArrow ? -1 : 1)
    }

    @objc private func confirmCompletion() {
        completionKeys.confirm()
    }

    @objc private func dismissCompletion() {
        completionKeys.dismiss()
    }
}

/// 入力欄を1つだけ載せる行。行を作り直しても同じ入力欄を載せ直し、書いている文字とフォーカスを保つ。
final class ProfileEditInputCell: UITableViewCell {
    init(input: UIView) {
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        input.removeFromSuperview()
        input.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(input)
        NSLayoutConstraint.activate([
            input.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor, constant: input is UITextView ? -8 : 0),
            input.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor, constant: input is UITextView ? 8 : 0),
            input.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            input.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            input.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// 補足情報の1行。ラベルと内容の2つの入力欄を縦に並べる。
final class ProfileEditFieldCell: UITableViewCell, UITextFieldDelegate {
    static let reuseIdentifier = "ProfileEditFieldCell"

    var onChange: (ProfileFieldDraft.ID, String?, String?) -> Void = { _, _, _ in }
    var onTextChange: (any UITextInput) -> Void = { _ in }
    var onSelectionChange: (any UITextInput) -> Void = { _ in }
    var onBeginEditing: (any UITextInput & UIView) -> Void = { _ in }
    var onEndEditing: (any UITextInput) -> Void = { _ in }

    private let nameField = ProfileEditTextField()
    private let valueField = ProfileEditTextField()
    private var fieldID: ProfileFieldDraft.ID?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        nameField.placeholder = ProfileEditTexts.Field.namePlaceholder
        nameField.accessibilityLabel = ProfileEditTexts.Field.nameAccessibilityLabel
        nameField.font = .preferredFont(forTextStyle: .subheadline)
        valueField.placeholder = ProfileEditTexts.Field.valuePlaceholder
        valueField.completionKinds = Set(CompletionKind.allCases)
        valueField.accessibilityLabel = ProfileEditTexts.Field.valueAccessibilityLabel
        let divider = UIView()
        divider.backgroundColor = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1 / max(traitCollection.displayScale, 1)).isActive = true
        let stack = UIStackView(arrangedSubviews: [nameField, divider, valueField])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
        for field in [nameField, valueField] {
            field.fieldCell = self
            field.delegate = self
            field.addAction(UIAction { [weak self, weak field] _ in
                guard let self, let field else { return }
                reportChange(of: field)
                onTextChange(field)
            }, for: .editingChanged)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(field: ProfileFieldDraft, settings: AppSettings, accessory: () -> UIView, keys: CompletionKeys) {
        fieldID = field.id
        nameField.text = field.name
        valueField.text = field.value
        for input in [nameField, valueField] {
            input.followGlyphLanguage(of: settings)
            input.completionKeys = keys
            input.inputAccessoryView = accessory()
        }
    }

    func focusName() {
        nameField.becomeFirstResponder()
    }

    /// 内容の入力欄にフォーカスを当ててキーボードを出し、その入力欄を返す。
    @discardableResult
    func focusValue() -> ProfileEditTextField {
        valueField.becomeFirstResponder()
        return valueField
    }

    /// 入力欄の文字を下書きに入れる。
    func reportChange(of field: ProfileEditTextField) {
        guard let fieldID else { return }
        if field === nameField {
            onChange(fieldID, nameField.text ?? "", nil)
        } else {
            onChange(fieldID, nil, valueField.text ?? "")
        }
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        guard let field = textField as? ProfileEditTextField else { return }
        onBeginEditing(field)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        onEndEditing(textField)
    }

    func textFieldDidChangeSelection(_ textField: UITextField) {
        onSelectionChange(textField)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === nameField {
            valueField.becomeFirstResponder()
        } else {
            textField.resignFirstResponder()
        }
        return false
    }
}

/// セクションの見出し。小さい文字で表示する。
final class ProfileEditHeader: UITableViewHeaderFooterView {
    static let reuseIdentifier = "ProfileEditHeader"
    private let label = UILabel()

    var title: String? {
        get { label.text }
        set { label.text = newValue }
    }

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 0
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// セクションの下に出す文字数とエラー文言。右寄せにし、上限を超えたら赤くする。
/// 余白はテーブルビューが決める`contentView`の余白に合わせる。通常の`UIView`で余白を決めると、高さ計測時と配置時で幅が変わり、折り返した文言が切れるため。
final class ProfileEditFooter: UITableViewHeaderFooterView {
    private let label = UILabel()

    init() {
        super.init(reuseIdentifier: nil)
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            label.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    /// 現在の幅でテキストに必要な高さ。文字を変えたあとに、テーブルビューの高さを再計算するかの判断に使う。
    var fittingHeight: CGFloat {
        let width = label.bounds.width
        guard width > 0 else { return 0 }
        return label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setCount(_ count: Int, limit: Int) {
        setText("\(count) / \(limit)", isProblem: count > limit)
    }

    func setText(_ text: String, isProblem: Bool) {
        label.text = text
        label.textColor = isProblem ? .systemRed : .secondaryLabel
        label.font = .monospacedDigitFont(forTextStyle: .footnote)
    }
}

/// ヘッダー画像とアバターの行。プロフィール画面と同じく、ヘッダー画像の下端にアバターを重ねる。選択すると、選ぶ、削除、取り消しのメニューを出す。
final class ProfileEditImagesCell: UITableViewCell {
    var onPick: (ProfileImage) -> Void = { _ in }
    var onRemove: (ProfileImage) -> Void = { _ in }
    var onRevert: (ProfileImage) -> Void = { _ in }
    /// ヘッダー画像の表示領域の高さが変わったときのコールバック。テーブルビューに行の高さを再計算させる。後から届いた画像で変わったときは、アニメーション付きで変化させるため`true`を渡す。
    var onHeightChange: (_ animated: Bool) -> Void = { _ in }

    private let headerButton = UIButton(type: .custom)
    private let headerImageView = UIImageView()
    private let avatarButton = UIButton(type: .custom)
    private let avatarImageView = UIImageView()
    private let avatarRing = UIView()
    /// ヘッダー画像の高さ制約（幅に対する比率）。表示している画像のアスペクト比に合わせる。
    private var headerHeight: NSLayoutConstraint?
    private var originals: [ProfileImage: UIImage] = [:]
    private var loadTasks: [Task<Void, Never>] = []
    private var avatarShape: AvatarShape = .circle
    private static let avatarSize: CGFloat = 80
    private static let ring: CGFloat = 4

    init() {
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        backgroundColor = .clear
        backgroundConfiguration = .clear()

        headerImageView.contentMode = .scaleAspectFill
        headerImageView.clipsToBounds = true
        headerImageView.backgroundColor = .tertiarySystemFill
        headerImageView.layer.cornerRadius = 16
        headerImageView.layer.cornerCurve = .continuous
        headerImageView.isUserInteractionEnabled = false
        headerImageView.translatesAutoresizingMaskIntoConstraints = false
        headerButton.translatesAutoresizingMaskIntoConstraints = false
        headerButton.showsMenuAsPrimaryAction = true
        headerButton.accessibilityLabel = ProfileImage.header.title
        headerButton.addSubview(headerImageView)

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.backgroundColor = .tertiarySystemFill
        avatarImageView.tintColor = .secondaryLabel
        avatarImageView.isUserInteractionEnabled = false
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarRing.backgroundColor = .systemGroupedBackground
        avatarRing.isUserInteractionEnabled = false
        avatarRing.translatesAutoresizingMaskIntoConstraints = false
        avatarButton.translatesAutoresizingMaskIntoConstraints = false
        avatarButton.showsMenuAsPrimaryAction = true
        avatarButton.accessibilityLabel = ProfileImage.avatar.title
        avatarButton.addSubview(avatarRing)
        avatarButton.addSubview(avatarImageView)

        let headerBadge = Self.makeBadge()
        let avatarBadge = Self.makeBadge()
        headerButton.addSubview(headerBadge)
        avatarButton.addSubview(avatarBadge)
        contentView.addSubview(headerButton)
        contentView.addSubview(avatarButton)

        let size = Self.avatarSize
        let headerHeight = headerButton.heightAnchor.constraint(equalTo: headerButton.widthAnchor, multiplier: Self.headerHeightRatio(of: nil))
        self.headerHeight = headerHeight
        NSLayoutConstraint.activate([
            headerHeight,
            headerButton.topAnchor.constraint(equalTo: contentView.topAnchor),
            headerButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            headerButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            headerImageView.topAnchor.constraint(equalTo: headerButton.topAnchor),
            headerImageView.bottomAnchor.constraint(equalTo: headerButton.bottomAnchor),
            headerImageView.leadingAnchor.constraint(equalTo: headerButton.leadingAnchor),
            headerImageView.trailingAnchor.constraint(equalTo: headerButton.trailingAnchor),
            headerBadge.trailingAnchor.constraint(equalTo: headerButton.trailingAnchor, constant: -10),
            headerBadge.topAnchor.constraint(equalTo: headerButton.topAnchor, constant: 10),

            avatarButton.widthAnchor.constraint(equalToConstant: size + Self.ring * 2),
            avatarButton.heightAnchor.constraint(equalToConstant: size + Self.ring * 2),
            avatarButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16 - Self.ring),
            avatarButton.centerYAnchor.constraint(equalTo: headerButton.bottomAnchor),
            avatarButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            avatarRing.topAnchor.constraint(equalTo: avatarButton.topAnchor),
            avatarRing.bottomAnchor.constraint(equalTo: avatarButton.bottomAnchor),
            avatarRing.leadingAnchor.constraint(equalTo: avatarButton.leadingAnchor),
            avatarRing.trailingAnchor.constraint(equalTo: avatarButton.trailingAnchor),
            avatarImageView.centerXAnchor.constraint(equalTo: avatarButton.centerXAnchor),
            avatarImageView.centerYAnchor.constraint(equalTo: avatarButton.centerYAnchor),
            avatarImageView.widthAnchor.constraint(equalToConstant: size),
            avatarImageView.heightAnchor.constraint(equalToConstant: size),
            avatarBadge.trailingAnchor.constraint(equalTo: avatarButton.trailingAnchor),
            avatarBadge.bottomAnchor.constraint(equalTo: avatarButton.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// ヘッダー画像表示領域の、幅に対する高さの比率。画像のアスペクト比で表示し、3:1より横長のものと3:2より縦長のものはその比率でクリップする。
    /// 画像がなければ、Sciaが推奨する3:2の比率で表示する。
    private static func headerHeightRatio(of image: UIImage?) -> CGFloat {
        let standard = 1 / CGFloat(ProfileImageCrop.HeaderAspect.standard.ratio)
        guard let image, image.size.width > 0 else { return standard }
        let wide = 1 / CGFloat(ProfileImageCrop.HeaderAspect.wide.ratio)
        return min(max(image.size.height / image.size.width, wide), standard)
    }

    /// 選択できることを示す、鉛筆のアイコン。
    private static func makeBadge() -> UIView {
        let badge = UIImageView(image: UIImage(systemName: "pencil.circle.fill"))
        badge.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 26).applying(UIImage.SymbolConfiguration(paletteColors: [.white, .tintColor]))
        badge.isUserInteractionEnabled = false
        badge.translatesAutoresizingMaskIntoConstraints = false
        return badge
    }

    /// 現在の画像を読み込む。キャッシュ済みの画像はすぐ表示する。同じ画像URLで再呼び出しされたときは再読み込みしない。
    func apply(account: Account, mediaImages: MediaImageStore<UIImage>, avatarShape: AvatarShape) {
        self.avatarShape = avatarShape
        let scale = max(traitCollection.displayScale, 2)
        let requests = [(ProfileImage.avatar, account.avatarStatic, Int(Self.avatarSize * scale)), (.header, account.headerStatic, Int(402 * scale))]
        let urls = requests.map(\.1)
        guard urls != requestedURLs else {
            refresh()
            return
        }
        requestedURLs = urls
        loadTasks.forEach { $0.cancel() }
        pendingImages = []
        loadTasks = requests.compactMap { kind, url, size in
            guard let url else { return nil }
            if let cached = mediaImages.cachedImage(for: url, maxPixelSize: size) {
                originals[kind] = cached
                return nil
            }
            pendingImages.insert(kind)
            return Task(.display) { [weak self] in
                let image = try? await mediaImages.image(for: url, maxPixelSize: size, purpose: .display)
                guard let self, !Task.isCancelled else { return }
                self.pendingImages.remove(kind)
                if let image {
                    self.originals[kind] = image
                    self.refresh(fadesImages: true)
                }
                if self.pendingImages.isEmpty {
                    self.finishWaitingForImages()
                }
            }
        }
        refresh()
    }

    /// 読み込み中の画像が届くのを`timeout`まで待つ。テーブルを表示する前に呼び、表示後にアバターがプレースホルダーアイコンからアニメーションなしで急に切り替わるのを避ける。
    func waitForImages(within timeout: Duration, clock: any Clock<Duration>) async {
        guard !pendingImages.isEmpty, timeout > .zero else { return }
        finishWaitingForImages()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            imagesWaiter = continuation
            imagesWaitTimer = Task(.withoutRequests) { [weak self] in
                try? await clock.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.finishWaitingForImages()
            }
        }
    }

    private func finishWaitingForImages() {
        imagesWaitTimer?.cancel()
        imagesWaitTimer = nil
        imagesWaiter?.resume()
        imagesWaiter = nil
    }

    /// 後から届いた画像へ切り替えるクロスフェードの時間。0なら即座に切り替える。
    var imageFadeDuration: TimeInterval = 0
    private var requestedURLs: [URL?]?
    /// アバターに表示している画像。デフォルトの人物アイコンを表示しているときはnil。
    private var shownAvatar: UIImage?
    /// まだ届いていない画像。
    private var pendingImages: Set<ProfileImage> = []
    private var imagesWaiter: CheckedContinuation<Void, Never>?
    private var imagesWaitTimer: Task<Void, Never>?

    private var shown: (avatar: ProfileImageChange, header: ProfileImageChange, replaced: [ProfileImage: UIImage], hasAvatar: Bool, hasHeader: Bool)?

    /// 下書きに合わせて、見せる画像とメニューを変える。
    func show(avatar: ProfileImageChange, header: ProfileImageChange, replaced: [ProfileImage: UIImage], hasAvatar: Bool, hasHeader: Bool) {
        shown = (avatar, header, replaced, hasAvatar, hasHeader)
        refresh()
    }

    /// - Parameter fadesImages: 後から届いた画像を、前の表示からクロスフェードで入れるかどうか。ヘッダー画像の高さが変わるときは、テーブルビューにアニメーション付きで再計算させる。
    private func refresh(fadesImages: Bool = false) {
        guard let shown else { return }
        let fades = fadesImages && imageFadeDuration > 0 && window != nil
        avatarImageView.layer.cornerRadius = avatarShape.cornerRadius(side: Self.avatarSize)
        avatarImageView.layer.cornerCurve = .continuous
        avatarRing.layer.cornerRadius = avatarShape.cornerRadius(side: Self.avatarSize) + Self.ring
        avatarRing.layer.cornerCurve = .continuous
        let avatar = image(for: .avatar, change: shown.avatar, replaced: shown.replaced, has: shown.hasAvatar)
        let header = image(for: .header, change: shown.header, replaced: shown.replaced, has: shown.hasHeader)
        // 表示が変わるビューにだけクロスフェードをかける。アバターとヘッダー画像はほぼ同時に届くことがあり、
        // 変わらないビューにかけ直すと、進行中のクロスフェードが同じ画像同士の遷移に置き換わり、アニメーションなしで切り替わって見えるため。
        crossfade(avatarImageView, if: fades && avatar !== shownAvatar) {
            self.avatarImageView.image = avatar ?? UIImage(systemName: "person.fill")
            self.avatarImageView.contentMode = avatar == nil ? .center : .scaleAspectFill
        }
        shownAvatar = avatar
        crossfade(headerImageView, if: fades && header !== headerImageView.image) {
            self.headerImageView.image = header
        }
        let ratio = Self.headerHeightRatio(of: header)
        if let headerHeight, abs(headerHeight.multiplier - ratio) > 0.001 {
            headerHeight.isActive = false
            let replaced = headerButton.heightAnchor.constraint(equalTo: headerButton.widthAnchor, multiplier: ratio)
            replaced.isActive = true
            self.headerHeight = replaced
            onHeightChange(fades)
        }
        avatarButton.menu = menu(for: .avatar, change: shown.avatar, has: shown.hasAvatar)
        headerButton.menu = menu(for: .header, change: shown.header, has: shown.hasHeader)
        avatarButton.accessibilityValue = shown.avatar.accessibilityValue(isSet: shown.hasAvatar)
        headerButton.accessibilityValue = shown.header.accessibilityValue(isSet: shown.hasHeader)
    }

    /// 表示を変更する。`fades`なら、前の表示からクロスフェードで遷移させる。変わらなければアニメーションは起きない。
    private func crossfade(_ view: UIImageView, if fades: Bool, _ change: @escaping () -> Void) {
        guard fades else {
            change()
            return
        }
        UIView.transition(with: view, duration: imageFadeDuration, options: [.transitionCrossDissolve, .allowUserInteraction], animations: change)
    }

    private func image(for kind: ProfileImage, change: ProfileImageChange, replaced: [ProfileImage: UIImage], has: Bool) -> UIImage? {
        switch change {
        case .keep: has ? originals[kind] : nil
        case .replace: replaced[kind]
        case .remove: nil
        }
    }

    private func menu(for kind: ProfileImage, change: ProfileImageChange, has: Bool) -> UIMenu {
        var actions: [UIAction] = [
            UIAction(title: ProfileEditTexts.ImageMenu.pick, image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.onPick(kind) },
        ]
        if change != .keep {
            actions.append(UIAction(title: ProfileEditTexts.ImageMenu.revert, image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in self?.onRevert(kind) })
        }
        let isSet = switch change {
        case .keep: has
        case .replace: true
        case .remove: false
        }
        if isSet {
            actions.append(UIAction(title: ProfileEditTexts.ImageMenu.remove, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.onRemove(kind) })
        }
        return UIMenu(children: actions)
    }
}

/// 紹介しているユーザーの1行。アバターと、表示名とハンドルを並べる。
final class ProfileEditAccountCell: UITableViewCell {
    static let reuseIdentifier = "ProfileEditAccountCell"
    private static let avatarSide: CGFloat = 32

    private let avatarView = AvatarView(store: AppDependencies.avatarImages)
    private let nameLabel = EmojiLabel()
    private let handleLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        nameLabel.font = .preferredFont(forTextStyle: .body)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.lineBreakMode = .byTruncatingTail
        handleLabel.font = .preferredFont(forTextStyle: .footnote)
        handleLabel.adjustsFontForContentSizeCategory = true
        handleLabel.textColor = .secondaryLabel
        handleLabel.lineBreakMode = .byTruncatingMiddle
        let labels = UIStackView(arrangedSubviews: [nameLabel, handleLabel])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [avatarView, labels])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: Self.avatarSide),
            avatarView.heightAnchor.constraint(equalToConstant: Self.avatarSide),
            row.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// - Parameter display: 「表示をカスタマイズ」で変えた表示。nilなら、サーバーにある名前とアバターのまま出す。
    func configure(account: Account, display: UserDisplay?, avatar: AvatarAppearance, language: TextLanguages, settings: AppSettings) {
        let (name, emojis, avatarURL) = if let display {
            (display.name, display.emojis, display.avatarStatic)
        } else {
            (account.displayNameOrUsername, account.emojis, account.avatarStatic)
        }
        avatarView.apply(AvatarView.Content(url: avatarURL, appearance: avatar, animates: false))
        nameLabel.attributedText = RichTextRenderer(font: .preferredFont(forTextStyle: .body), textColor: .label, settings: settings, emojiImages: AppDependencies.emojiImages, animatesEmojis: false, language: language, emojiStyle: AccountLabelAppearance(AppearanceSource(settings: settings)).text.emojiStyle ?? .system)
            .render(.plain(name, emojis: emojis))
            .truncatingTail(alignment: .natural)
        handleLabel.text = "@\(account.acct)"
        // 人のリストの行と同じく、描いた名前を読ませる。カスタム絵文字の`:shortcode:`を読ませないため。
        accessibilityLabel = TextLists.account(name: nameLabel.attributedText?.string ?? name, acct: account.acct)
    }
}
