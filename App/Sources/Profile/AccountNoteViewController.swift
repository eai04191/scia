import Observation
import os
import SciaCore
import UIKit

/// 相手のプロフィールに記入するプライベートメモの編集シート。仕様はdocs/profile.mdの「メモ」にある。
/// サーバーはメモを整形しないので、補完と絵文字ピッカーは付けない。
final class AccountNoteViewController: UIViewController {
    /// 保存できたら、シートを閉じる前に呼ぶ。
    var onSaved: (Relationship) -> Void = { _ in }
    /// 保存失敗時にアラートのタイトルと一緒に呼ぶコールバック。入力内容はそのまま維持される。
    var onError: (any Error, String) -> Void = { _, _ in }

    let editor: AccountNoteEditor
    private let acct: String
    /// 保存タスクのスコープ。セッションのタスクスコープの子であり、ログアウトやアカウント切り替え時にキャンセルされ、前のアカウントのトークンで送信し続けないようにする。
    private let tasks: TaskScope
    private let settings: AppSettings
    private let logger = SciaLog.logger(category: "profile")

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let textView = ProfileEditTextView()
    private lazy var inputCell = ProfileEditInputCell(input: textView)
    /// 入力中の文字数表示。文字数上限はクライアント側で固定しないため、上限値の分母や超過時の赤色表示は行わない。
    private let footer = ProfileEditFooter()
    private var isConfirmingDiscard = false

    init(editor: AccountNoteEditor, acct: String, tasks: TaskScope, settings: AppSettings) {
        self.editor = editor
        self.acct = acct
        self.tasks = tasks
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// `UINavigationController`でラップしてシート表示用の画面を生成する。
    func wrappedInNavigation() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.presentationController?.delegate = self
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.title = AccountNoteTexts.title
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() })
        let save = UIBarButtonItem(title: AccountNoteTexts.save, style: .prominent, target: nil, action: nil)
        save.primaryAction = UIAction(title: AccountNoteTexts.save) { [weak self] _ in self?.save() }
        navigationItem.rightBarButtonItem = save

        textView.text = editor.text
        textView.placeholder = AccountNoteTexts.placeholder
        textView.accessibilityLabel = AccountNoteTexts.title
        textView.followGlyphLanguage(of: settings)
        textView.delegate = self
        textView.updatePlaceholder()

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .interactive
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        observeEditor()
        AppDependencies.stateDumps.register("accountNote", owner: self) { $0.stateDump() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        textView.becomeFirstResponder()
    }

    func stateDump() -> String {
        "saving: \(editor.isSaving) hasChanges: \(editor.hasChanges) canSave: \(editor.canSave) length: \(editor.length)"
    }

    private func observeEditor() {
        withObservationTracking {
            applyEditorState()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeEditor() }
        }
    }

    private func applyEditorState() {
        let saving = editor.isSaving
        navigationItem.rightBarButtonItem?.isEnabled = editor.canSave
        navigationItem.leftBarButtonItem?.isEnabled = !saving
        textView.isEditable = !saving
        if saving, !(navigationItem.rightBarButtonItem?.customView is UIActivityIndicatorView) {
            let indicator = UIActivityIndicatorView(style: .medium)
            indicator.startAnimating()
            navigationItem.rightBarButtonItem?.customView = indicator
        } else if !saving {
            navigationItem.rightBarButtonItem?.customView = nil
        }
        isModalInPresentation = editor.hasChanges || saving
        footer.setText(ProfileTexts.characterCount(editor.length), isProblem: false)
    }

    // MARK: - 保存・キャンセル

    private func save() {
        guard editor.canSave else { return }
        tasks.run(key: "save", .skippingWhileRunning, .action) { [weak self] in
            guard let self else { return }
            do {
                let saved = try await editor.save()
                logger.info("account note saved (empty: \(saved.note.isEmpty, privacy: .public))")
                onSaved(saved)
                dismiss(animated: true)
            } catch where HTTPFailure(error) == nil {
                // ログアウトやアカウント切り替えでキャンセルされた場合（通信中なら`URLError(.cancelled)`になる）。シートもセッション終了とともに閉じるためエラーは表示しない。
            } catch {
                logger.error("account note save failed: \(SciaLog.describe(error), privacy: .public)")
                onError(error, AccountNoteTexts.saveFailure)
            }
        }
    }

    private func cancel() {
        guard editor.hasChanges else {
            dismiss(animated: true)
            return
        }
        confirmDiscard()
    }

    /// 未保存の変更がある場合に破棄確認のアクションシートを表示する。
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
}

extension AccountNoteViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        1
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        inputCell
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        AccountNoteTexts.header(acct: acct)
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        footer
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        false
    }
}

extension AccountNoteViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        editor.text = textView.text
        self.textView.updatePlaceholder()
        // 行数が増えたらテーブルセルの高さを再計算させる。
        UIView.performWithoutAnimation {
            tableView.performBatchUpdates(nil)
        }
    }
}

extension AccountNoteViewController: UIAdaptivePresentationControllerDelegate {
    /// 未保存の変更がある状態で下スワイプで閉じようとした場合、破棄確認を表示する。
    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        confirmDiscard()
    }
}
