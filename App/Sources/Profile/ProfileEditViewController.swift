import Observation
import os
import PhotosUI
import SciaCore
import UIKit
import UniformTypeIdentifiers

/// 自分のプロフィールの編集画面。シートで出す。
///
/// 入力欄、補完、キー操作を持つので、UIKitのテーブルで組む。補足情報の行は、テーブルの編集状態で削除したり並べ替えたりする。
/// 表示名、自己紹介、補足情報では、投稿欄と同じ補完と絵文字ピッカーでカスタム絵文字を入れられる。自己紹介と補足情報の内容では、サーバーがメンションとハッシュタグもリンクにするので、それも補完する。
@MainActor
final class ProfileEditViewController: UIViewController {
    /// 保存や写真の読み込みに失敗したら、アラートのタイトルと一緒に呼ぶ。書いたものはそのまま残る。
    var onError: (any Error, String) -> Void = { _, _ in }

    let editor: ProfileEditor
    private let textCompletion: TextInputCompletion
    /// 紹介しているユーザーの追加の行の補完。フォローしている人だけから探すため、ほかの入力欄と分ける。
    private let endorsementCompletion: TextInputCompletion
    private let mediaImages: MediaImageStore<UIImage>
    private let settings: AppSettings
    private let tuning: TuningStore
    /// 表を出す前に画像を待つ上限を数える。
    private let clock: any Clock<Duration>
    private let logger = SciaLog.logger(category: "profile")

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let loadingView = UIActivityIndicatorView(style: .medium)
    private let failureView = UIStackView()
    private let failureReason = FailureReasonStackView()
    private lazy var completionList = CompletionList(settings: settings)
    private var completionListTop: NSLayoutConstraint?
    private var completionListHeight: NSLayoutConstraint?
    private var isCompletionListShown = false
    /// 絵文字ピッカーを出している間、表の下端をピッカーの上端に留める。
    private var tableAboveSheet: NSLayoutConstraint?

    private let displayNameField = ProfileEditTextField()
    private let noteView = ProfileEditTextView()
    private let lockedSwitch = UISwitch()
    private let botSwitch = UISwitch()
    private let displayNameFooter = ProfileEditFooter()
    private let noteFooter = ProfileEditFooter()
    private let fieldsFooter = ProfileEditFooter()
    private let featuredTagsFooter = ProfileEditFooter()
    /// 注目のハッシュタグと紹介しているユーザーの追加の行の入力欄。補完で選んだものを、文字ではなく行として足す。
    private let featuredTagField = ProfileEditTextField()
    private let endorsementField = ProfileEditTextField()
    private lazy var featuredTagAddCell = ProfileEditInputCell(input: featuredTagField)
    private lazy var endorsementAddCell = ProfileEditInputCell(input: endorsementField)
    /// 注目のハッシュタグのセクションに、追加の行を出しているか。補足情報と同じく、出し入れしたときだけ変える。
    private var showsFeaturedTagAddRow = false
    /// テーブルに反映した注目のハッシュタグと紹介しているユーザーの読み込み状態。変わったら、そのセクションを作り直す。
    private var shownSectionStates: [Section: SectionState] = [:]
    private let imagesCell = ProfileEditImagesCell()
    private lazy var displayNameCell = ProfileEditInputCell(input: displayNameField)
    private lazy var noteCell = ProfileEditInputCell(input: noteView)
    /// 選んで切り抜いた画像。保存するまで、元の画像の代わりに見せる。
    private var replacedImages: [ProfileImage: UIImage] = [:]
    /// 最後に書いていた入力欄。絵文字ピッカーで選んだ絵文字をここに入れ、閉じたらキーボードを戻す。
    private weak var lastFocusedInput: (any UITextInput & UIView)?
    private lazy var emojiPalette: EmojiPaletteView = makeEmojiPalette()
    private var emojiSheet: PalettePickerSheet?
    private var paletteRecentKeys: [String] = []
    private var isObservingEmojiPalette = false
    private var lastKeyboardHeight: CGFloat = 0
    private var isConfirmingDiscard = false
    /// 補足情報のセクションに、追加の行を出しているか。テーブルに表示している行と食い違わないよう、出し入れしたときだけ変更する。
    /// 上限はあとから届いて変わることがあるため、上限から毎回求めない。
    private var showsAddFieldRow = false
    /// テーブルに下書きを反映済みかどうか。反映するまではセクションが存在しないため、行を出し入れしない。
    private var isTableLoaded = false
    /// 読み込み中の表示をフェードアウトさせながら、テーブルを表示している途中。
    private var isRevealingTable = false
    /// 絵文字ピッカーが閉じ終わったら行う操作。ピッカーを出している間は、編集画面にモーダルビューを出せず、閉じることもできないため。
    private var afterEmojiSheetCloses: (() -> Void)?
    #if DEBUG
    /// `scia-debug://profile-edit?note=`で渡した、読み込んだあとに置き換える自己紹介。
    var debugNote: String?
    /// `scia-debug://profile-edit?field=`で渡した、読み込んだあとに足す補足情報の内容。
    var debugField: String?
    /// `scia-debug://profile-edit?crop=`で渡した、読み込んだあとにダミーの画像で切り抜きを開く画像。写真を選ばずに切り抜きの画面を確かめるため。
    var debugCrop: ProfileImage?
    #endif

    private enum Section: Int, CaseIterable {
        case images
        case displayName
        case note
        case fields
        case featuredTags
        case endorsements
        case flags
    }

    /// 注目のハッシュタグと紹介しているユーザーのセクションの読み込み状態。
    private enum SectionState: Equatable {
        case loading
        case loaded
        case failed
    }

    init(editor: ProfileEditor, completion: TextInputCompletion, endorsementCompletion: TextInputCompletion? = nil, mediaImages: MediaImageStore<UIImage> = AppDependencies.mediaImages, settings: AppSettings, tuning: TuningStore = AppDependencies.tuning, clock: any Clock<Duration> = AppDependencies.clock) {
        self.editor = editor
        self.clock = clock
        textCompletion = completion
        self.endorsementCompletion = endorsementCompletion ?? TextInputCompletion(completion: CompletionModel(sources: .unavailable, settings: TuningCatalog.completionSettings(in: tuning)), recentEmojis: nil, settings: settings)
        self.mediaImages = mediaImages
        self.settings = settings
        self.tuning = tuning
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// ナビゲーションの中に入れてシートで出す画面を作る。
    func wrappedInNavigation() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.presentationController?.delegate = self
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.title = ProfileEditTexts.title
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() })
        let save = UIBarButtonItem(title: ProfileEditTexts.save, style: .prominent, target: nil, action: nil)
        save.primaryAction = UIAction(title: ProfileEditTexts.save) { [weak self] _ in self?.save() }
        navigationItem.rightBarButtonItem = save

        configureTable()
        configureInputs()
        configureStateViews()
        configureCompletion()
        observeEditor()
        AppDependencies.stateDumps.register("profileEdit", owner: self) { $0.stateDump() }
        Task(.action) { [self] in await load() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = view.keyboardLayoutGuide.layoutFrame.height
        if height > 100 {
            lastKeyboardHeight = height
        }
        layoutCompletionListIfShown()
    }

    private func load() async {
        // 注目のハッシュタグと紹介しているユーザーは、プロフィールの項目を待たせずに読み込み、読み込めたセクションから反映する。
        Task(.action) { [editor] in await editor.loadFeaturedTags() }
        Task(.action) { [editor] in await editor.loadEndorsements() }
        await editor.load()
        // プロフィールを開くときと同じく、アバターとヘッダー画像を上限時間まで待ってからテーブルを表示する。表示したあとに画像がアニメーションなしで急に入るのを防ぐため。
        if case .loaded(let source) = editor.source {
            imagesCell.apply(account: source.account, mediaImages: mediaImages, avatarShape: settings.global.avatar.shape)
            await imagesCell.waitForImages(within: .seconds(tuning.value(of: TuningCatalog.profileAvatarWait)), clock: clock)
        }
        showDraft()
        #if DEBUG
        // 読み込めなかったときは入れず、再試行で読めたときに入れる。
        guard editor.draft != nil else { return }
        if let debugNote {
            self.debugNote = nil
            noteView.text = debugNote
            noteView.updatePlaceholder()
            editor.draft?.note = debugNote
            noteView.becomeFirstResponder()
            // 打ったときと同じく、カーソルの位置の語を補完に渡す。
            textCompletion.textDidChange(in: noteView)
        }
        if let debugField, canAddField {
            self.debugField = nil
            editor.draft?.fields.append(ProfileFieldDraft(name: "", value: debugField))
            showDraft()
            let row = (editor.draft?.fields.count ?? 1) - 1
            let path = IndexPath(row: row, section: Section.fields.rawValue)
            tableView.scrollToRow(at: path, at: .middle, animated: false)
            if let input = (tableView.cellForRow(at: path) as? ProfileEditFieldCell)?.focusValue() {
                textCompletion.textDidChange(in: input)
            }
        }
        if let debugCrop {
            self.debugCrop = nil
            let size = debugCrop == .avatar ? CGSize(width: 800, height: 600) : CGSize(width: 1600, height: 900)
            if let image = DummyMedia.image(size: size, color: .systemBlue, label: debugCrop.rawValue).cgImage {
                presentCrop(image, for: debugCrop)
            }
        }
        #endif
    }

    /// 下書きを入力欄とテーブルに反映する。読み込んだあとと、カタログで下書きを外部から変更したあとに呼ぶ。
    func showDraft() {
        guard let draft = editor.draft else { return }
        displayNameField.text = draft.displayName
        noteView.text = draft.note
        noteView.updatePlaceholder()
        lockedSwitch.isOn = draft.locked
        botSwitch.isOn = draft.bot
        if case .loaded(let source) = editor.source {
            imagesCell.apply(account: source.account, mediaImages: mediaImages, avatarShape: settings.global.avatar.shape)
        }
        updateImages()
        showsAddFieldRow = canAddField
        showsFeaturedTagAddRow = canAddFeaturedTag
        shownSectionStates = currentSectionStates
        isTableLoaded = true
        updateFooters()
        tableView.reloadData()
        applyEditorState()
    }

    func stateDump() -> String {
        let source = switch editor.source {
        case .loading: "loading"
        case .loaded: "loaded"
        case .failed(let error): "failed(\(SciaLog.describe(error)))"
        }
        let draft = editor.draft
        return """
        source: \(source) saving: \(editor.isSaving) hasChanges: \(editor.hasChanges) canSave: \(editor.canSave) problems: \(editor.problems.count)
        featuredTags: \(Self.describe(editor.featuredTagsSource)) \(editor.featuredTagNames.count) endorsements: \(Self.describe(editor.endorsementsSource)) \(editor.endorsedAccounts.count)
        fields: \(draft?.fields.count ?? 0) avatar: \(Self.describe(draft?.avatar)) header: \(Self.describe(draft?.header))
        completion: input=\(textCompletion.input.map { String(describing: type(of: $0)) } ?? "none") content=\(textCompletion.contentSummary) shown=\(isCompletionListShown)
        emojiSheet: \(emojiSheet != nil)
        """
    }

    private static func describe<Value>(_ source: ProfileEditor.SectionSource<Value>) -> String {
        switch source {
        case .loading: "loading"
        case .loaded: "loaded"
        case .failed(let error): "failed(\(SciaLog.describe(error)))"
        }
    }

    private static func describe(_ change: ProfileImageChange?) -> String {
        switch change {
        case nil: "nil"
        case .keep: "keep"
        case .replace(let upload): "replace(\(upload.mimeType), \(upload.data.count)bytes)"
        case .remove: "remove"
        }
    }

    // MARK: - 状態の反映

    private func observeEditor() {
        withObservationTracking {
            applyEditorState()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeEditor() }
        }
    }

    private func applyEditorState() {
        // 下書きを読み終えても、テーブルに反映するまでは読み込み中の表示を続ける。画像を待つ間に空のテーブルを出さないため。
        let isLoaded = editor.draft != nil && isTableLoaded
        if tableView.isHidden, isLoaded {
            revealTable()
        }
        tableView.isHidden = !isLoaded
        switch editor.source {
        case .loading where !isLoaded:
            loadingView.startAnimating()
            failureView.isHidden = true
        case .failed(let error) where !isLoaded:
            loadingView.stopAnimating()
            failureReason.show(ErrorPresentation(error), lead: ProfileTexts.loadFailure)
            failureView.isHidden = false
        default:
            if !isLoaded {
                loadingView.startAnimating()
            } else if loadingView.isAnimating, !isRevealingTable {
                loadingView.stopAnimating()
            }
            failureView.isHidden = true
        }
        let saving = editor.isSaving
        navigationItem.rightBarButtonItem?.isEnabled = editor.canSave
        navigationItem.leftBarButtonItem?.isEnabled = !saving
        tableView.isUserInteractionEnabled = !saving
        if saving, !(navigationItem.rightBarButtonItem?.customView is UIActivityIndicatorView) {
            let indicator = UIActivityIndicatorView(style: .medium)
            indicator.startAnimating()
            navigationItem.rightBarButtonItem?.customView = indicator
        } else if !saving {
            navigationItem.rightBarButtonItem?.customView = nil
        }
        isModalInPresentation = editor.hasChanges || saving
        syncAddFieldRow()
        syncFeaturedSections()
        updateFooters()
    }

    /// 読み込み中の表示をフェードアウトさせながら、テーブルをフェードインさせる。
    private func revealTable() {
        let duration = tuning.value(of: TuningCatalog.profileRevealDuration)
        guard duration > 0, view.window != nil else { return }
        isRevealingTable = true
        tableView.alpha = 0
        UIView.animateSpring(duration: duration * 0.6, in: loadingView) {
            self.loadingView.alpha = 0
        } completion: {
            self.isRevealingTable = false
            self.loadingView.stopAnimating()
            self.loadingView.alpha = 1
        }
        UIView.animateSpring(duration: duration, in: tableView) {
            self.tableView.alpha = 1
        }
    }

    /// 文字数やエラー文言を更新する。行数が変わったら、テーブルを作り直さずに高さを再計算する。
    private func updateFooters() {
        guard let draft = editor.draft else { return }
        let footers = [displayNameFooter, noteFooter, fieldsFooter, featuredTagsFooter]
        let heights = footers.map(\.fittingHeight)
        defer {
            if isTableLoaded, footers.map(\.fittingHeight) != heights {
                UIView.performWithoutAnimation {
                    tableView.performBatchUpdates(nil)
                }
            }
        }
        let limits = editor.limits
        let problems = editor.problems
        displayNameFooter.setCount(draft.displayNameLength, limit: limits.displayName)
        noteFooter.setCount(draft.noteLength(charactersReservedPerURL: editor.charactersReservedPerURL), limit: limits.note)
        let fieldCount = draft.fields.count
        var fieldsText = "\(fieldCount) / \(limits.fields)"
        if problems.contains(where: { if case .fieldNameMissing = $0 { true } else { false } }) {
            fieldsText = ProfileEditTexts.Field.nameMissing
        } else if problems.contains(where: {
            switch $0 {
            case .fieldNameTooLong, .fieldValueTooLong: true
            default: false
            }
        }) {
            fieldsText = ProfileEditTexts.Field.tooLong(limit: limits.fieldName)
        }
        fieldsFooter.setText(fieldsText, isProblem: fieldsText != "\(fieldCount) / \(limits.fields)" || fieldCount > limits.fields)
        // 上限が返らなければ、数だけを出して止めない。
        let tagCount = editor.featuredTagNames.count
        // 読めるまでは数を出さない。
        let tagCountText = editor.featuredTagsSource.value == nil ? "" : limits.featuredTags.map { "\(tagCount) / \($0)" } ?? "\(tagCount)"
        featuredTagsFooter.setText(tagCountText, isProblem: editor.hasTooManyFeaturedTags)
    }

    // MARK: - 保存と取りやめ

    private func save() {
        guard closeEmojiSheet(then: { [weak self] in self?.save() }) else { return }
        view.endEditing(true)
        Task(.action) { [self] in
            do {
                _ = try await editor.save()
                logger.info("profile saved")
                dismiss(animated: true)
            } catch {
                logger.error("profile save failed: \(SciaLog.describe(error), privacy: .public)")
                showPartiallySavedDraft()
                onError(error, ProfileEditTexts.saveFailure)
            }
        }
    }

    /// 保存が途中で失敗したあと、テーブルを下書きから作り直す。
    /// 送信済みの項目を元の値に取り込むと下書きが再生成され、補足情報の行IDが替わり、選択した画像も元の値に戻る。
    /// テーブルが古いIDのままだと、その後の編集が下書きに反映されないため。
    private func showPartiallySavedDraft() {
        guard let draft = editor.draft else { return }
        if draft.avatar == .keep { replacedImages[.avatar] = nil }
        if draft.header == .keep { replacedImages[.header] = nil }
        showDraft()
    }

    private func cancel() {
        guard closeEmojiSheet(then: { [weak self] in self?.cancel() }) else { return }
        guard editor.hasChanges else {
            dismiss(animated: true)
            return
        }
        confirmDiscard()
    }

    /// 変えたものがあれば、捨ててよいか確かめる。
    private func confirmDiscard() {
        guard !isConfirmingDiscard, !editor.isSaving else { return }
        isConfirmingDiscard = true
        view.endEditing(true)
        let sheet = UIAlertController(title: nil, message: ProfileTexts.Discard.message, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: ProfileTexts.Discard.discard, style: .destructive) { [weak self] _ in
            self?.isConfirmingDiscard = false
            self?.dismiss(animated: true)
        })
        sheet.addAction(UIAlertAction(title: ProfileTexts.Discard.keepEditing, style: .cancel) { [weak self] _ in
            self?.isConfirmingDiscard = false
        })
        sheet.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(sheet, as: .transient, animated: true)
    }

    // MARK: - UI構成

    private func configureTable() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
        tableView.keyboardDismissMode = .interactive
        tableView.register(ProfileEditFieldCell.self, forCellReuseIdentifier: ProfileEditFieldCell.reuseIdentifier)
        tableView.register(ProfileEditAccountCell.self, forCellReuseIdentifier: ProfileEditAccountCell.reuseIdentifier)
        tableView.register(ProfileEditHeader.self, forHeaderFooterViewReuseIdentifier: ProfileEditHeader.reuseIdentifier)
        view.addSubview(tableView)
        // 既定のままだと、キーボードがないときにガイドの上端がセーフエリアの下端になり、表がホームインジケーターの手前で切れる。
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        let followsKeyboard = tableView.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor)
        let fillsBottom = tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        fillsBottom.priority = .defaultHigh
        let aboveSheet = tableView.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            followsKeyboard,
            fillsBottom,
        ])
        tableAboveSheet = aboveSheet
    }

    private func configureInputs() {
        displayNameField.placeholder = ProfileEditTexts.displayName
        displayNameField.accessibilityLabel = ProfileEditTexts.displayName
        displayNameField.followGlyphLanguage(of: settings)
        displayNameField.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            editor.draft?.displayName = displayNameField.text ?? ""
            textCompletion.textDidChange(in: displayNameField)
        }, for: .editingChanged)
        noteView.accessibilityLabel = ProfileEditTexts.note
        noteView.placeholder = ProfileEditTexts.note
        noteView.followGlyphLanguage(of: settings)
        for input in [displayNameField as any ProfileEditInput, noteView] {
            input.completionKeys = textCompletion.keys(
                isShown: { [weak self] in self?.isCompletionListShown == true },
                growsUpward: { [weak self] in self?.completionList.growsUpward == true }
            )
            input.inputAccessoryView = makeInputAccessory()
        }
        displayNameField.delegate = self
        noteView.delegate = self
        configureAddFields()
        lockedSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            editor.draft?.locked = lockedSwitch.isOn
        }, for: .valueChanged)
        botSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            editor.draft?.bot = botSwitch.isOn
        }, for: .valueChanged)
        imagesCell.imageFadeDuration = tuning.value(of: TuningCatalog.profileRevealDuration)
        imagesCell.onHeightChange = { [weak self] animated in
            guard let self, isTableLoaded else { return }
            // 待機時間の上限を過ぎて届いたヘッダー画像で枠の高さが変わったときは、下の欄ごとアニメーションで動かす。
            if animated, !UIAccessibility.isReduceMotionEnabled {
                UIView.animateSpring(duration: self.imagesCell.imageFadeDuration, in: self.tableView) {
                    self.tableView.performBatchUpdates(nil)
                    self.tableView.layoutIfNeeded()
                }
            } else {
                UIView.performWithoutAnimation {
                    self.tableView.performBatchUpdates(nil)
                }
            }
        }
        imagesCell.onPick = { [weak self] image in self?.pickImage(image) }
        imagesCell.onRemove = { [weak self] image in self?.setImage(image, .remove) }
        imagesCell.onRevert = { [weak self] image in self?.setImage(image, .keep) }
    }

    private func configureStateViews() {
        loadingView.translatesAutoresizingMaskIntoConstraints = false
        loadingView.hidesWhenStopped = true
        view.addSubview(loadingView)
        failureReason.label.textAlignment = .center
        failureReason.label.font = .preferredFont(forTextStyle: .body)
        failureReason.label.adjustsFontForContentSizeCategory = true
        failureReason.label.textColor = .secondaryLabel
        var retry = UIButton.Configuration.gray()
        retry.title = ProfileEditTexts.retry
        retry.cornerStyle = .capsule
        let retryButton = UIButton(configuration: retry, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            Task(.action) { await self.load() }
        })
        failureView.axis = .vertical
        failureView.alignment = .center
        failureView.spacing = 12
        failureView.addArrangedSubview(failureReason)
        failureView.addArrangedSubview(retryButton)
        failureView.translatesAutoresizingMaskIntoConstraints = false
        failureView.isHidden = true
        view.addSubview(failureView)
        NSLayoutConstraint.activate([
            loadingView.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            loadingView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            failureView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            failureView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            failureView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
        ])
    }

    /// キーボードの上に、絵文字ピッカーを開くボタンを置く。
    private func makeInputAccessory() -> UIView {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        let emoji = UIBarButtonItem(title: ProfileEditTexts.customEmoji, image: UIImage(systemName: "face.smiling"), primaryAction: UIAction { [weak self] _ in self?.presentEmojiPalette() })
        toolbar.items = [emoji, .flexibleSpace()]
        toolbar.sizeToFit()
        return toolbar
    }

    // MARK: - 画像

    private func pickImage(_ image: ProfileImage) {
        guard closeEmojiSheet(then: { [weak self] in self?.pickImage(image) }) else { return }
        view.endEditing(true)
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        pickingImage = image
        present(picker, as: .transient, animated: true)
    }

    private var pickingImage: ProfileImage?

    private func presentCrop(_ cgImage: CGImage, for image: ProfileImage) {
        let crop = ProfileImageCropViewController(image: cgImage, kind: image, avatarShape: settings.global.avatar.shape)
        let navigation = UINavigationController(rootViewController: crop)
        navigation.modalPresentationStyle = .fullScreen
        // 画像を見やすいよう黒い背景にし、バーの文字とボタンもダークモードに揃える。
        navigation.overrideUserInterfaceStyle = .dark
        crop.onCancel = { [weak navigation] in navigation?.dismiss(animated: true) }
        crop.onDone = { [weak self, weak navigation] upload, preview in
            self?.replaceImage(image, upload: upload, preview: preview)
            navigation?.dismiss(animated: true)
        }
        present(navigation, as: .transient, animated: true)
    }

    /// 切り抜いた画像に替える。保存するまで、元の画像の代わりに`preview`を見せる。
    func replaceImage(_ image: ProfileImage, upload: MediaUpload, preview: UIImage) {
        replacedImages[image] = preview
        setImage(image, .replace(upload))
    }

    private func setImage(_ image: ProfileImage, _ change: ProfileImageChange) {
        switch image {
        case .avatar: editor.draft?.avatar = change
        case .header: editor.draft?.header = change
        }
        if case .replace = change {} else {
            replacedImages[image] = nil
        }
        updateImages()
    }

    private func updateImages() {
        guard let draft = editor.draft, case .loaded(let source) = editor.source else { return }
        imagesCell.show(
            avatar: draft.avatar,
            header: draft.header,
            replaced: replacedImages,
            hasAvatar: source.hasAvatar,
            hasHeader: source.hasHeader
        )
    }

    // MARK: - 補足情報

    private var canAddField: Bool {
        (editor.draft?.fields.count ?? 0) < editor.limits.fields
    }

    private func fieldRowCount() -> Int {
        (editor.draft?.fields.count ?? 0) + (showsAddFieldRow ? 1 : 0)
    }

    private func addField() {
        guard canAddField else { return }
        let index = editor.draft?.fields.count ?? 0
        let section = Section.fields.rawValue
        tableView.performBatchUpdates {
            editor.draft?.fields.append(ProfileFieldDraft())
            tableView.insertRows(at: [IndexPath(row: index, section: section)], with: .automatic)
            // 上限に届いたら、追加の行を消す。消すのは足す前の位置の行。
            if showsAddFieldRow, !canAddField {
                showsAddFieldRow = false
                tableView.deleteRows(at: [IndexPath(row: index, section: section)], with: .automatic)
            }
        } completion: { [weak self] _ in
            (self?.tableView.cellForRow(at: IndexPath(row: index, section: section)) as? ProfileEditFieldCell)?.focusName()
        }
    }

    private func removeField(at row: Int) {
        guard let field = editor.draft?.fields[safe: row] else { return }
        let section = Section.fields.rawValue
        tableView.performBatchUpdates {
            editor.draft?.fields.removeAll { $0.id == field.id }
            tableView.deleteRows(at: [IndexPath(row: row, section: section)], with: .automatic)
            if !showsAddFieldRow, canAddField {
                showsAddFieldRow = true
                tableView.insertRows(at: [IndexPath(row: editor.draft?.fields.count ?? 0, section: section)], with: .automatic)
            }
        }
    }

    /// 上限値が後から届いて追加行の表示可否が変わったら、テーブルの行も出し入れする。
    private func syncAddFieldRow() {
        guard isTableLoaded, showsAddFieldRow != canAddField else { return }
        let path = IndexPath(row: editor.draft?.fields.count ?? 0, section: Section.fields.rawValue)
        showsAddFieldRow = canAddField
        if showsAddFieldRow {
            tableView.insertRows(at: [path], with: .automatic)
        } else {
            tableView.deleteRows(at: [path], with: .automatic)
        }
    }

    private func updateField(_ id: ProfileFieldDraft.ID, name: String? = nil, value: String? = nil) {
        guard let index = editor.draft?.fields.firstIndex(where: { $0.id == id }) else { return }
        if let name { editor.draft?.fields[index].name = name }
        if let value { editor.draft?.fields[index].value = value }
    }

    // MARK: - 注目のハッシュタグと紹介しているユーザー

    private var canAddFeaturedTag: Bool {
        guard editor.featuredTagsSource.value != nil else { return false }
        guard let limit = editor.limits.featuredTags else { return true }
        return editor.featuredTagNames.count < limit
    }

    private var currentSectionStates: [Section: SectionState] {
        func state<Value>(_ source: ProfileEditor.SectionSource<Value>) -> SectionState {
            switch source {
            case .loading: .loading
            case .loaded: .loaded
            case .failed: .failed
            }
        }
        return [.featuredTags: state(editor.featuredTagsSource), .endorsements: state(editor.endorsementsSource)]
    }

    /// 読み込み状態が変わったセクションを作り直す。上限値が後から届いて追加行の表示可否が変わったら、その行も出し入れする。
    private func syncFeaturedSections() {
        guard isTableLoaded else { return }
        let states = currentSectionStates
        let changed = Section.allCases.filter { states[$0] != nil && states[$0] != shownSectionStates[$0] }
        if !changed.isEmpty {
            // セクションごと作り直すと、見出しがほかのセクションと違う大きさで描かれるため、行だけを入れ替える。
            let oldCounts = changed.map { tableView.numberOfRows(inSection: $0.rawValue) }
            shownSectionStates = states
            showsFeaturedTagAddRow = canAddFeaturedTag
            tableView.performBatchUpdates {
                for (section, oldCount) in zip(changed, oldCounts) {
                    let newCount = self.tableView(tableView, numberOfRowsInSection: section.rawValue)
                    tableView.deleteRows(at: (0 ..< oldCount).map { IndexPath(row: $0, section: section.rawValue) }, with: .fade)
                    tableView.insertRows(at: (0 ..< newCount).map { IndexPath(row: $0, section: section.rawValue) }, with: .fade)
                }
            }
            return
        }
        guard editor.featuredTagsSource.value != nil, showsFeaturedTagAddRow != canAddFeaturedTag else { return }
        let path = IndexPath(row: editor.featuredTagNames.count, section: Section.featuredTags.rawValue)
        showsFeaturedTagAddRow = canAddFeaturedTag
        if showsFeaturedTagAddRow {
            tableView.insertRows(at: [path], with: .automatic)
        } else {
            tableView.deleteRows(at: [path], with: .automatic)
        }
    }

    private func configureAddFields() {
        featuredTagField.placeholder = ProfileEditTexts.AddField.featuredTagPlaceholder
        featuredTagField.accessibilityLabel = ProfileEditTexts.AddField.featuredTagAccessibilityLabel
        featuredTagField.completionKinds = [.hashtag]
        endorsementField.placeholder = ProfileEditTexts.AddField.endorsementPlaceholder
        endorsementField.accessibilityLabel = ProfileEditTexts.AddField.endorsementAccessibilityLabel
        for field in [featuredTagField, endorsementField] {
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.returnKeyType = .done
            field.clearButtonMode = .never
            field.delegate = self
            field.followGlyphLanguage(of: settings)
            field.completionKeys = completion(for: field).keys(
                isShown: { [weak self] in self?.isCompletionListShown == true },
                growsUpward: { [weak self] in self?.completionList.growsUpward == true }
            )
            field.addAction(UIAction { [weak self, weak field] _ in
                guard let self, let field else { return }
                completion(for: field).textDidChange(in: field)
            }, for: .editingChanged)
        }
    }

    /// 追加の行を書き始めたら、`#`か`@`を入れて補完を出す。補完は記号から語を読むため。ハッシュタグでは、記号だけで最近使ったタグが出る。
    private func addFieldDidBeginEditing(_ field: UITextField) {
        guard field === featuredTagField || field === endorsementField else { return }
        if field === featuredTagField {
            // 最近使ったタグとプロフィールに載せているタグを先に読み、記号だけで出せるようにする。
            textCompletion.completion.prefetch()
        }
        guard field.text?.isEmpty ?? true else { return }
        field.text = field === featuredTagField ? "#" : "@"
        completion(for: field).textDidChange(in: field)
    }

    /// 記号だけを残して書くのをやめたら、空に戻してプレースホルダーを見せる。
    private func addFieldDidEndEditing(_ field: UITextField) {
        guard field === featuredTagField || field === endorsementField, field.text == "#" || field.text == "@" else { return }
        field.text = ""
    }

    /// 追加の行で選んだか打ったタグを足す。足せなかった名前（空、すでにある）は捨てて、続けて足せるよう記号だけに戻す。
    private func addFeaturedTag(_ raw: String) {
        let section = Section.featuredTags.rawValue
        let before = editor.featuredTagNames.count
        tableView.performBatchUpdates {
            guard editor.addFeaturedTag(raw) else { return }
            tableView.insertRows(at: [IndexPath(row: before, section: section)], with: .automatic)
            // 上限に届いたら、追加の行を消す。消すのは足す前の位置の行。
            if showsFeaturedTagAddRow, !canAddFeaturedTag {
                showsFeaturedTagAddRow = false
                tableView.deleteRows(at: [IndexPath(row: before, section: section)], with: .automatic)
            }
        }
        guard showsFeaturedTagAddRow else { return }
        featuredTagField.text = "#"
        textCompletion.textDidChange(in: featuredTagField)
    }

    private func removeFeaturedTag(at row: Int) {
        let section = Section.featuredTags.rawValue
        tableView.performBatchUpdates {
            editor.removeFeaturedTag(at: row)
            tableView.deleteRows(at: [IndexPath(row: row, section: section)], with: .automatic)
            if !showsFeaturedTagAddRow, canAddFeaturedTag {
                showsFeaturedTagAddRow = true
                tableView.insertRows(at: [IndexPath(row: editor.featuredTagNames.count, section: section)], with: .automatic)
            }
        }
    }

    /// 追加の行で選んだ人を足し、続けて足せるよう記号だけに戻す。
    private func addEndorsement(_ account: Account) {
        let before = editor.endorsedAccounts.count
        if editor.addEndorsement(account) {
            tableView.insertRows(at: [IndexPath(row: before, section: Section.endorsements.rawValue)], with: .automatic)
        }
        endorsementField.text = "@"
        endorsementCompletion.textDidChange(in: endorsementField)
    }

    private func removeEndorsement(at row: Int) {
        editor.removeEndorsement(at: row)
        tableView.deleteRows(at: [IndexPath(row: row, section: Section.endorsements.rawValue)], with: .automatic)
    }

    private func sectionLoadingCell() -> UITableViewCell {
        let cell = UITableViewCell()
        var content = cell.defaultContentConfiguration()
        content.text = ProfileEditTexts.SectionLoad.loading
        content.textProperties.color = .secondaryLabel
        cell.contentConfiguration = content
        let indicator = UIActivityIndicatorView(style: .medium)
        indicator.startAnimating()
        cell.accessoryView = indicator
        cell.editingAccessoryView = indicator
        cell.selectionStyle = .none
        return cell
    }

    /// 読み込みに失敗したセクションの行。選択すると再読み込みする。
    private func sectionFailureCell(_ error: any Error) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.subtitleCell()
        content.text = ProfileEditTexts.SectionLoad.reload
        content.textProperties.color = .tintColor
        // 行を選択すると再読み込みするため、ボタンは並べられない。自分のプロフィールの読み込みなので、401なら再ログインの案内から対応できる。
        content.secondaryText = ProfileEditTexts.SectionLoad.failure(reason: FailureText.withoutLogIn(ErrorPresentation(error)))
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        cell.contentConfiguration = content
        return cell
    }

    // MARK: - 補完

    private func configureCompletion() {
        textCompletion.kinds = { [weak self] input in
            // サーバーは自己紹介と補足情報の内容を同じ整形にかけ、メンションとハッシュタグもリンクにする（`FormattingHelper#account_field_value_format`）。
            // 表示名と補足情報のラベルは、カスタム絵文字だけを読む。
            if input === self?.noteView { return Set(CompletionKind.allCases) }
            return (input as? ProfileEditTextField)?.completionKinds ?? [.emoji]
        }
        textCompletion.isLocked = { [weak self] in self?.editor.isSaving ?? true }
        textCompletion.onApply = { [weak self] input in self?.inputDidChange(input) }
        // 注目のハッシュタグの追加の行で選んだタグは、文字として入れずに行として足し、すでに足したタグは候補に出さない。
        textCompletion.onSelect = { [weak self] candidate, input in
            guard let self, input === featuredTagField else { return false }
            switch candidate {
            case .hashtag(let tag): addFeaturedTag(tag.name)
            case .ownHashtag(let tag): addFeaturedTag(tag.name)
            case .account, .localAccount, .emoji, .aliasEmoji, .standardEmoji: break
            }
            return true
        }
        textCompletion.completion.hidesCandidate = { [weak self] candidate in
            guard let self, textCompletion.input === featuredTagField else { return false }
            let name = switch candidate {
            case .hashtag(let tag): tag.name
            case .ownHashtag(let tag): tag.name
            case .account, .localAccount, .emoji, .aliasEmoji, .standardEmoji: String?.none
            }
            guard let name else { return false }
            return editor.featuredTagNames.contains { Hashtag.normalizedName($0) == Hashtag.normalizedName(name) }
        }
        endorsementCompletion.kinds = { _ in [.mention] }
        endorsementCompletion.isLocked = { [weak self] in self?.editor.isSaving ?? true }
        endorsementCompletion.onSelect = { [weak self] candidate, _ in
            if case .account(let account) = candidate {
                self?.addEndorsement(account)
            }
            return true
        }
        endorsementCompletion.completion.hidesCandidate = { [weak self] candidate in
            guard let self, case .account(let account) = candidate else { return false }
            return editor.endorsedAccounts.contains { $0.id == account.id }
        }
        completionList.translatesAutoresizingMaskIntoConstraints = false
        completionList.alpha = 0
        completionList.isHidden = true
        completionList.onSelect = { [weak self] candidate in self?.activeCompletion.complete(with: candidate) }
        completionList.onRetry = { [weak self] in self?.activeCompletion.completion.retry() }
        view.addSubview(completionList)
        let top = completionList.topAnchor.constraint(equalTo: view.topAnchor)
        let height = completionList.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            completionList.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            completionList.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            top,
            height,
        ])
        completionListTop = top
        completionListHeight = height
        observeCompletion()
    }

    /// 書いている入力欄の補完。紹介しているユーザーの追加の行だけ、フォローしている人から探す補完を使う。
    private var activeCompletion: TextInputCompletion {
        completion(for: lastFocusedInput)
    }

    private func completion(for input: (any UITextInput)?) -> TextInputCompletion {
        input === endorsementField ? endorsementCompletion : textCompletion
    }

    private func observeCompletion() {
        withObservationTracking {
            // 書いている入力欄が替わると見る補完も替わるので、両方の中身の変化を見る。
            for completion in [textCompletion.completion, endorsementCompletion.completion] {
                _ = completion.content
                _ = completion.selectedIndex
            }
            updateCompletionList()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeCompletion() }
        }
    }

    private func updateCompletionList() {
        let textCompletion = activeCompletion
        let completion = textCompletion.completion
        let content = completion.content
        if let content, let kind = completion.token?.kind {
            completionList.update(content, kind: kind, selectedIndex: completion.selectedIndex)
        }
        let shows = content != nil && (textCompletion.input as? UIResponder)?.isFirstResponder == true
        if shows {
            layoutCompletionList()
        }
        setCompletionListShown(shows)
    }

    private func layoutCompletionListIfShown() {
        guard isCompletionListShown else { return }
        layoutCompletionList()
    }

    /// 打っている行のすぐ下に置く。キーボードまでに入りきらなければ、行の上の広い方に置き、入りきらない分は候補のリストの中でスクロールする。
    private func layoutCompletionList() {
        guard let completionListTop, let completionListHeight, let caret = activeCompletion.caretRect(in: view) else { return }
        let spacing: CGFloat = 6
        let wanted = completionList.contentHeight
        let lower = min(view.keyboardLayoutGuide.layoutFrame.minY, view.safeAreaLayoutGuide.layoutFrame.maxY) - spacing
        let upper = view.safeAreaLayoutGuide.layoutFrame.minY + spacing
        let below = lower - (caret.maxY + spacing)
        let above = caret.minY - spacing - upper
        let height: CGFloat
        let top: CGFloat
        if below >= wanted || (above < wanted && below >= above) {
            height = min(wanted, max(below, 0))
            top = caret.maxY + spacing
            completionList.growsUpward = false
        } else {
            height = min(wanted, max(above, 0))
            top = caret.minY - spacing - height
            completionList.growsUpward = true
        }
        if abs(completionListTop.constant - top) > 0.5 { completionListTop.constant = top }
        if abs(completionListHeight.constant - height) > 0.5 { completionListHeight.constant = height }
    }

    private func setCompletionListShown(_ shown: Bool) {
        guard shown != isCompletionListShown else { return }
        isCompletionListShown = shown
        let duration = tuning.value(of: TuningCatalog.completionFadeDuration)
        if shown {
            completionList.isHidden = false
            view.layoutIfNeeded()
        }
        UIView.animate(withDuration: duration, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.completionList.alpha = shown ? 1 : 0
        } completion: { _ in
            guard !self.isCompletionListShown else { return }
            self.completionList.isHidden = true
        }
    }

    /// 入力欄のテキストを下書きに反映する。補完や絵文字パレットで入力したときは入力変更のコールバックが来ないため、ここで同期する。
    private func inputDidChange(_ input: any UITextInput) {
        if input === displayNameField {
            editor.draft?.displayName = displayNameField.text ?? ""
        } else if input === noteView {
            editor.draft?.note = noteView.text
            noteView.updatePlaceholder()
            noteDidChangeHeight()
        } else if let field = input as? ProfileEditTextField, let cell = field.fieldCell {
            cell.reportChange(of: field)
        }
    }

    /// 自己紹介の行の高さを本文に合わせる。セルを作り直さずに高さを再計算し、入力中のフォーカスを保つ。
    private func noteDidChangeHeight() {
        let height = noteView.sizeThatFits(CGSize(width: noteView.bounds.width, height: .greatestFiniteMagnitude)).height
        guard abs(height - noteView.bounds.height) > 0.5 else { return }
        UIView.performWithoutAnimation {
            tableView.performBatchUpdates(nil)
        }
        scrollToCaret()
    }

    private func scrollToCaret() {
        guard let input = lastFocusedInput, let range = input.selectedTextRange else { return }
        let caret = input.caretRect(for: range.end)
        guard !caret.isNull, !caret.isInfinite else { return }
        tableView.scrollRectToVisible(input.convert(caret, to: tableView).insetBy(dx: 0, dy: -12), animated: false)
    }

    fileprivate func inputDidBeginEditing(_ input: any UITextInput & UIView) {
        lastFocusedInput = input
        completion(for: input).inputDidBeginEditing(input)
        updateCompletionList()
        guard let emojiSheet, !emojiSheet.isClosing else { return }
        emojiSheet.close(notifiesWillClose: false)
    }

    // MARK: - 絵文字パレット

    private func makeEmojiPalette() -> EmojiPaletteView {
        let palette = EmojiPaletteView(emojiImages: AppDependencies.emojiImages)
        palette.onSelect = { [weak self] emoji in
            guard let self, let input = lastFocusedInput else { return }
            textCompletion.insert(emoji, into: input)
        }
        palette.onDelete = { [weak self] in
            guard let self, let input = lastFocusedInput else { return }
            textCompletion.deleteBackward(in: input)
        }
        palette.onRetry = { [weak self] in self?.textCompletion.completion.loadEmojisIfNeeded() }
        palette.onQueryChange = { [weak self] in self?.updateEmojiPalette() }
        palette.onSearchSubmit = { [weak self] in
            guard let self else { return }
            emojiPalette.clearQuery()
            updateEmojiPalette()
            emojiSheet?.endSearch()
        }
        return palette
    }

    /// キーボードと同じ高さのシートを出し、表の下端をシートの上端に留めて、書いている行を見せたままにする。
    private func presentEmojiPalette() {
        guard emojiSheet == nil, let input = lastFocusedInput else { return }
        let height = max(lastKeyboardHeight, 300)
        paletteRecentKeys = textCompletion.recentKeys
        textCompletion.preparePalette()
        emojiPalette.clearQuery()
        updateEmojiPalette()
        observeEmojiPalette()
        tableAboveSheet?.constant = -height
        tableAboveSheet?.isActive = true
        // 独自の高さはシートの下のセーフエリアを含まないので、その分を引く。
        let sheet = PalettePickerSheet(picker: emojiPalette, lowHeight: height - view.safeAreaInsets.bottom, name: "emoji palette sheet")
        sheet.lifecycle.onWillClose = { [weak input] in input?.becomeFirstResponder() }
        sheet.lifecycle.onDidClose = { [weak self] in self?.emojiPaletteDidClose() }
        emojiSheet = sheet
        logger.info("profile edit emoji palette: presenting (height=\(height))")
        input.resignFirstResponder()
        sheet.present(from: navigationController ?? self, as: .transient)
        scrollToCaret()
    }

    private func emojiPaletteDidClose() {
        emojiSheet = nil
        tableAboveSheet?.isActive = false
        let pending = afterEmojiSheetCloses
        afterEmojiSheetCloses = nil
        pending?()
    }

    /// 絵文字ピッカーを出していなければtrueを返す。出していれば閉じ、閉じ終わってから`action`を行ってfalseを返す。
    /// 絵文字ピッカーが低い位置にあるときは背後の保存やキャンセルボタンも選択できるが、ピッカーを表示したままでは確認ダイアログを出したり画面を閉じたりできないため。
    private func closeEmojiSheet(then action: @escaping () -> Void) -> Bool {
        guard let emojiSheet else { return true }
        afterEmojiSheetCloses = action
        if !emojiSheet.isClosing {
            emojiSheet.close(notifiesWillClose: false)
        }
        return false
    }

    private func observeEmojiPalette() {
        guard !isObservingEmojiPalette else { return }
        isObservingEmojiPalette = true
        withObservationTracking {
            updateEmojiPalette()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                self?.isObservingEmojiPalette = false
                guard self?.emojiSheet != nil else { return }
                self?.observeEmojiPalette()
            }
        }
    }

    private func updateEmojiPalette() {
        textCompletion.updatePalette(emojiPalette, recentKeys: paletteRecentKeys)
    }
}

// MARK: - テーブル

extension ProfileEditViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        editor.draft == nil ? 0 : Section.allCases.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .images, .displayName, .note: 1
        case .fields: fieldRowCount()
        case .featuredTags:
            switch editor.featuredTagsSource {
            case .loading, .failed: 1
            case .loaded: editor.featuredTagNames.count + (showsFeaturedTagAddRow ? 1 : 0)
            }
        case .endorsements:
            switch editor.endorsementsSource {
            case .loading, .failed: 1
            case .loaded: editor.endorsedAccounts.count + 1
            }
        case .flags: 2
        case nil: 0
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section(rawValue: indexPath.section) {
        case .images:
            return imagesCell
        case .displayName:
            return displayNameCell
        case .note:
            return noteCell
        case .fields:
            guard let field = editor.draft?.fields[safe: indexPath.row] else {
                let cell = UITableViewCell()
                var content = cell.defaultContentConfiguration()
                content.text = ProfileEditTexts.Field.add
                content.textProperties.color = .tintColor
                cell.contentConfiguration = content
                return cell
            }
            let cell = tableView.dequeueReusableCell(withIdentifier: ProfileEditFieldCell.reuseIdentifier, for: indexPath)
            if let cell = cell as? ProfileEditFieldCell {
                cell.configure(field: field, settings: settings, accessory: { [weak self] in self?.makeInputAccessory() ?? UIView() }, keys: textCompletion.keys(
                    isShown: { [weak self] in self?.isCompletionListShown == true },
                    growsUpward: { [weak self] in self?.completionList.growsUpward == true }
                ))
                cell.onChange = { [weak self] id, name, value in self?.updateField(id, name: name, value: value) }
                cell.onTextChange = { [weak self] input in self?.textCompletion.textDidChange(in: input) }
                cell.onSelectionChange = { [weak self] input in self?.textCompletion.selectionDidChange(in: input) }
                cell.onBeginEditing = { [weak self] input in self?.inputDidBeginEditing(input) }
                cell.onEndEditing = { [weak self] input in self?.textCompletion.endEditing(in: input) }
            }
            return cell
        case .featuredTags:
            if case .failed(let error) = editor.featuredTagsSource {
                return sectionFailureCell(error)
            }
            guard editor.featuredTagsSource.value != nil else { return sectionLoadingCell() }
            guard let name = editor.featuredTagNames[safe: indexPath.row] else { return featuredTagAddCell }
            let cell = UITableViewCell()
            var content = cell.defaultContentConfiguration()
            content.text = "#\(name)"
            cell.contentConfiguration = content
            cell.selectionStyle = .none
            return cell
        case .endorsements:
            if case .failed(let error) = editor.endorsementsSource {
                return sectionFailureCell(error)
            }
            guard editor.endorsementsSource.value != nil else { return sectionLoadingCell() }
            guard let account = editor.endorsedAccounts[safe: indexPath.row] else { return endorsementAddCell }
            let cell = tableView.dequeueReusableCell(withIdentifier: ProfileEditAccountCell.reuseIdentifier, for: indexPath)
            (cell as? ProfileEditAccountCell)?.configure(account: account, display: settings.userDisplays.display(of: account, in: settings), avatar: settings.global.avatar, language: settings.global.textLanguages(), settings: settings)
            return cell
        case .flags:
            let cell = UITableViewCell()
            // 説明はスイッチごとに、名前の下に小さく出す。
            var content = UIListContentConfiguration.subtitleCell()
            let toggle = indexPath.row == 0 ? lockedSwitch : botSwitch
            content.text = indexPath.row == 0 ? ProfileEditTexts.Flag.locked : ProfileEditTexts.Flag.bot
            content.secondaryText = indexPath.row == 0 ? ProfileEditTexts.Flag.lockedDetail : ProfileEditTexts.Flag.botDetail
            content.secondaryTextProperties.color = .secondaryLabel
            // 説明はセクションフッターと同じ小さい文字にする。`subtitleCell`の既定はそれより一回り大きい。
            content.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
            content.textToSecondaryTextVerticalPadding = 2
            cell.contentConfiguration = content
            cell.editingAccessoryView = toggle
            cell.accessoryView = toggle
            cell.selectionStyle = .none
            return cell
        case nil:
            return UITableViewCell()
        }
    }

    private func headerTitle(of section: Int) -> String? {
        switch Section(rawValue: section) {
        case .displayName: ProfileEditTexts.Section.displayName
        case .note: ProfileEditTexts.Section.note
        case .fields: ProfileEditTexts.Section.fields
        case .featuredTags: ProfileEditTexts.Section.featuredTags
        case .endorsements: ProfileEditTexts.Section.endorsements
        default: nil
        }
    }

    /// セクション見出しはすべて同じコンポーネントで描画する。文字列だけを返すと、UIKitが後から追加したセクションの見出しをほかより大きい太字で描画することがあるため。
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = headerTitle(of: section) else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: ProfileEditHeader.reuseIdentifier) as? ProfileEditHeader ?? ProfileEditHeader(reuseIdentifier: ProfileEditHeader.reuseIdentifier)
        header.title = title
        return header
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        switch Section(rawValue: section) {
        case .displayName: displayNameFooter
        case .note: noteFooter
        case .fields: fieldsFooter
        case .featuredTags: featuredTagsFooter
        default: nil
        }
    }

    func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        switch Section(rawValue: indexPath.section) {
        case .fields: indexPath.row < (editor.draft?.fields.count ?? 0) ? .delete : .insert
        case .featuredTags: editor.featuredTagsSource.value != nil && indexPath.row < editor.featuredTagNames.count ? .delete : .none
        case .endorsements: editor.endorsementsSource.value != nil && indexPath.row < editor.endorsedAccounts.count ? .delete : .none
        default: .none
        }
    }

    func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        switch Section(rawValue: indexPath.section) {
        case .fields: true
        case .featuredTags, .endorsements: self.tableView(tableView, editingStyleForRowAt: indexPath) == .delete
        default: false
        }
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        switch (Section(rawValue: indexPath.section), editingStyle) {
        case (.fields, .delete): removeField(at: indexPath.row)
        case (.fields, .insert): addField()
        case (.featuredTags, .delete): removeFeaturedTag(at: indexPath.row)
        case (.endorsements, .delete): removeEndorsement(at: indexPath.row)
        default: break
        }
    }

    func tableView(_ tableView: UITableView, titleForDeleteConfirmationButtonForRowAt indexPath: IndexPath) -> String? {
        ProfileEditTexts.delete
    }

    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        Section(rawValue: indexPath.section) == .fields && indexPath.row < (editor.draft?.fields.count ?? 0)
    }

    /// 補足情報の行の範囲内だけで移動させる。追加行より下や、ほかのセクションへは移動させない。
    func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath, toProposedIndexPath proposedDestinationIndexPath: IndexPath) -> IndexPath {
        let section = Section.fields.rawValue
        let last = max((editor.draft?.fields.count ?? 1) - 1, 0)
        if proposedDestinationIndexPath.section < section { return IndexPath(row: 0, section: section) }
        if proposedDestinationIndexPath.section > section { return IndexPath(row: last, section: section) }
        return IndexPath(row: min(proposedDestinationIndexPath.row, last), section: section)
    }

    func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        guard var fields = editor.draft?.fields, fields.indices.contains(sourceIndexPath.row) else { return }
        let moved = fields.remove(at: sourceIndexPath.row)
        fields.insert(moved, at: min(destinationIndexPath.row, fields.count))
        editor.draft?.fields = fields
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        switch Section(rawValue: indexPath.section) {
        case .fields: indexPath.row == (editor.draft?.fields.count ?? 0)
        case .featuredTags: if case .failed = editor.featuredTagsSource { true } else { false }
        case .endorsements: if case .failed = editor.endorsementsSource { true } else { false }
        default: false
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section) {
        case .fields:
            guard indexPath.row == (editor.draft?.fields.count ?? 0) else { return }
            addField()
        case .featuredTags:
            guard case .failed = editor.featuredTagsSource else { return }
            Task(.action) { [editor] in await editor.loadFeaturedTags() }
        case .endorsements:
            guard case .failed = editor.endorsementsSource else { return }
            Task(.action) { [editor] in await editor.loadEndorsements() }
        default:
            return
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        layoutCompletionListIfShown()
    }
}

// MARK: - 入力欄

extension ProfileEditViewController: UITextFieldDelegate, UITextViewDelegate {
    func textFieldDidBeginEditing(_ textField: UITextField) {
        guard let field = textField as? ProfileEditTextField else { return }
        inputDidBeginEditing(field)
        addFieldDidBeginEditing(field)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        completion(for: textField).endEditing(in: textField)
        addFieldDidEndEditing(textField)
    }

    func textFieldDidChangeSelection(_ textField: UITextField) {
        completion(for: textField).selectionDidChange(in: textField)
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        !editor.isSaving
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField === featuredTagField {
            // 候補を選ばずに確定しても、打った名前で足す。
            addFeaturedTag(textField.text ?? "")
            return false
        }
        if textField === endorsementField {
            // サーバーはフォローしている人しか受け付けないので、候補から選んだときだけ足す。
            if let candidate = endorsementCompletion.completion.selectedCandidate {
                endorsementCompletion.complete(with: candidate)
            }
            return false
        }
        noteView.becomeFirstResponder()
        return false
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        inputDidBeginEditing(noteView)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        textCompletion.endEditing(in: textView)
    }

    func textViewDidChange(_ textView: UITextView) {
        editor.draft?.note = textView.text
        noteView.updatePlaceholder()
        noteDidChangeHeight()
        textCompletion.textDidChange(in: textView)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        textCompletion.selectionDidChange(in: textView)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        !editor.isSaving
    }
}

// MARK: - シート

extension ProfileEditViewController: UIAdaptivePresentationControllerDelegate {
    /// 変えたものがあるのに下へスワイプして閉じようとしたら、捨ててよいか確かめる。
    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        confirmDiscard()
    }
}

extension ProfileEditViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let image = pickingImage
        pickingImage = nil
        guard let image, let provider = results.first?.itemProvider, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
            picker.dismiss(animated: true)
            return
        }
        // GIFは、動きを残すよう切り抜かずにそのまま送る。web版も同じく切り抜きを飛ばす。アバターはサーバーが中央で正方形に切り抜く。
        let isGIF = provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier)
        let type = isGIF ? UTType.gif : UTType.image
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { [weak self] data, error in
            Task(.withoutRequests) { @MainActor in
                let decoded = if let data { await ProfileImageCropViewController.decode(data) } else { CGImage?.none }
                guard let self else { return }
                picker.dismiss(animated: true) {
                    guard let data, let decoded else {
                        self.logger.error("profile image load failed: \(error.map(SciaLog.describe) ?? "decode", privacy: .public)")
                        self.onError(ProfileImageLoadError(), ProfileEditTexts.imageLoadFailure)
                        return
                    }
                    guard isGIF else {
                        self.presentCrop(decoded, for: image)
                        return
                    }
                    self.logger.info("profile image gif kind=\(image.rawValue, privacy: .public) bytes=\(data.count)")
                    self.replaceImage(image, upload: MediaUpload(data: data, filename: "\(image.rawValue).gif", mimeType: "image/gif"), preview: UIImage(cgImage: decoded))
                }
            }
        }
    }
}

/// 選んだ写真を読めなかった。
struct ProfileImageLoadError: LocalizedError {
    var errorDescription: String? { ProfileEditTexts.imageUnreadable }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
