public import Observation
import os

/// 相手のプロフィールに書く、自分にしか見えないメモの編集状態。`AccountSession.noteEditor(for:as:)`で作る。仕様はdocs/profile.mdの「メモ」にある。
/// 文字数上限はクライアント側で固定しない。Mastodon APIが上限を返さず、サーバーはソースを変えて上限を変えられるため。超えたらサーバーが拒否して理由を返す。
@MainActor
@Observable
public final class AccountNoteEditor {
    typealias Save = @Sendable (_ accountID: String, _ comment: String) async throws -> Relationship

    public let accountID: String
    /// 開いたときのメモ。保存したら、保存したメモにする。
    public private(set) var original: String
    public var text: String
    public private(set) var isSaving = false
    private let account: ActingAccount
    private let saveNote: Save
    private let didSave: (Relationship) -> Void
    private let logger = SciaLog.logger(category: "profile")

    /// - Parameters:
    ///   - account: どのアカウントとして書くか。結果の文に、そのアカウントの名前を付ける。
    ///   - didSave: 保存して変わった関係を、結果を返す前に受け取る。
    init(accountID: String, note: String, account: ActingAccount, save: @escaping Save, didSave: @escaping (Relationship) -> Void) {
        self.accountID = accountID
        original = note
        text = note
        self.account = account
        saveNote = save
        self.didSave = didSave
    }

    /// 書いた文字数。Mastodonと同じく、コードポイントで数える。断られたときに削る量の目安として見せる。
    public var length: Int { text.unicodeScalars.count }
    public var hasChanges: Bool { text != original }
    public var canSave: Bool { hasChanges && !isSaving }

    /// 保存する。空なら削除する。結果は、メニューで選択した操作と同じ出し方で伝える。
    /// - Returns: `done`なら、シートを閉じる。`failed`なら、入力内容は残っているので、シートを閉じない。
    ///   保存中に重ねて呼んだときと、ログアウトやアカウントの切り替えで止まったときはnilで、何も伝えない。
    public func save() async -> ServerAction.Outcome? {
        guard !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await saveNote(accountID, text)
            original = saved.note
            text = saved.note
            logger.info("account note saved (empty: \(saved.note.isEmpty, privacy: .public))")
            didSave(saved)
            let title = saved.note.isEmpty ? SessionTexts.noteDeleted : SessionTexts.noteSaved
            return .done(Notice(id: "user.noteSaved", kind: .success, title: account.naming(title)))
        } catch where HTTPFailure(error) == nil {
            return nil
        } catch {
            logger.error("account note save failed: \(SciaLog.describe(error), privacy: .public)")
            return .failed(ActionFailure(title: account.naming(AccountNoteTexts.saveFailure), reason: ErrorPresentation(error), style: .alert))
        }
    }
}
