import Foundation
import os
import SciaCore

/// アカウント一覧（お気に入りしたユーザー、ブーストしたユーザー、フォロワー、フォロー中、リストメンバー）の読み込みと`TimelineViewController`の表示を仲介するコントローラー。
/// 画面はプロフィールやスレッドと同様にプッシュ遷移で開く。仕様はdocs/account-list.mdにある。リストメンバー画面ではメンバーの追加・削除も行える（docs/lists.mdの「メンバー」）。
/// ミュート・ブロック一覧では行から解除でき、解除すると行を削除する（docs/moderation-lists.md）。
@MainActor
final class AccountListController {
    /// 1ページあたりの取得件数。APIの上限は80件。
    private static let pageSize = 40

    private weak var viewController: TimelineViewController?
    private let store: AccountListStore
    private let logger = SciaLog.logger(category: "accountList")
    /// この画面が開始するタスクのスコープ。セッションのタスクスコープの子であり、セッション終了時または画面クローズによるコントローラー解放時にキャンセルされる。
    private let tasks: TaskScope
    private let client: MastodonClient
    private let kind: AccountListKind
    /// ミュート・ブロック一覧で行から解除するときに呼ぶコールバック。関係変更のリクエストはセッション側が送る。成功すると`observe(_:)`で渡した`AccountRelationships`から届くので、そのときに行を削除する。
    var onChangeRelation: ((UserRelationChange, Account) -> Void)?
    /// リストメンバー一覧を表示している場合のリストID。
    private let listID: String?
    /// リストメンバーの追加・削除に失敗したときに呼ぶコールバック。エラーの表示方法はセッション側が決定する。
    var onMemberFailure: ((_ title: String, _ error: any Error) -> Void)?
    /// 一覧に表示中のアカウントID集合。リストメンバー画面から追加画面を開いた際、登録済み判定に使う。
    var accountIDs: Set<String> { Set(store.accounts.map(\.id)) }
    /// 一覧の読み込み状態が変わったときに呼ぶコールバック。リストメンバー画面では読み込み完了まで追加画面を開けないようにする。
    /// 読み込み前に開くと、登録済みのユーザーを未登録として表示し、選択時に重複追加してしまうため。
    var onLoadedChange: ((Bool) -> Void)?

    /// - Parameter emojiReactionStyle: リアクションしたユーザー一覧を取得する際のAPI形式。他の種別のリストでは使用しない。
    static func make(
        kind: AccountListKind, client: MastodonClient, settings: AppSettings, tasks: TaskScope,
        emojiReactionStyle: @escaping @MainActor @Sendable () async throws -> EmojiReactionStyle = { .fedibird }
    ) -> (AccountListController, TimelineViewController) {
        // ViewController生成時点ではコントローラーがまだ存在しないため、生成後にweak参照を設定する。
        weak var owner: AccountListController?
        let viewController = TimelineViewController(texts: .accountList(kind), settings: settings) { await owner?.refresh() }
        let controller = AccountListController(kind: kind, client: client, viewController: viewController, tasks: tasks, emojiReactionStyle: emojiReactionStyle)
        viewController.lifetimeOwner = controller
        owner = controller
        return (controller, viewController)
    }

    private init(
        kind: AccountListKind, client: MastodonClient, viewController: TimelineViewController, tasks: TaskScope,
        emojiReactionStyle: @escaping @MainActor @Sendable () async throws -> EmojiReactionStyle
    ) {
        self.tasks = tasks
        self.client = client
        self.kind = kind
        if case .listMembers(let listID) = kind {
            self.listID = listID
        } else {
            listID = nil
        }
        // リストメンバーは追加画面で登録済み判定ができるよう、全件を一度に取得する（`limit=0`）。
        // メンバーはフォロー中のユーザーに限られるため、ページネーションなしで取得できる件数に収まる。
        let pageSize = listID == nil ? Self.pageSize : 0
        store = AccountListStore(kind: kind) { maxID in
            // API形式を取得するのはリアクションユーザー一覧のみ。他のリストがサーバー機能確認の通信で待たされないようにする。
            guard case .emojiReactionedBy = kind else { return try await client.accounts(in: kind, maxID: maxID, limit: pageSize) }
            return try await client.accounts(in: kind, maxID: maxID, limit: pageSize, emojiReactionStyle: emojiReactionStyle())
        }
        self.viewController = viewController
        viewController.onApproachingEnd = { [weak self] in self?.loadOlder(purpose: .display) }
        viewController.onRetry = { [weak self] in self?.retry() }
        if listID != nil {
            viewController.onRemoveAccount = { [weak self] account in self?.removeMember(account) }
        } else if let change = kind.removalChange, let title = kind.removalTitle {
            viewController.accountRemoval = (title, change.symbolName)
            viewController.onRemoveAccount = { [weak self] account in self?.onChangeRelation?(change, account) }
        }
    }

    /// ミュート・ブロック一覧で、どの画面で解除しても行を削除できるよう、関係性の変更を受け取る。
    func observe(_ relationships: AccountRelationships) {
        relationships.addListener(owner: self) { [weak self] event in
            guard case .hiddenChanged(let relationship, let byUser) = event else { return }
            self?.removeIfUnlisted(relationship, byUser: byUser)
        }
    }

    /// 関係性の変更によりこのリストに該当しなくなったアカウントの行を削除する。ユーザー操作（スワイプや長押しメニュー）による削除は、標準の削除アニメーションで閉じる。期限付きミュートの期限切れでは、表示位置を動かさない。
    /// まだ行として表示されていなくても、読み込み中のレスポンスに含まれていた場合に除外できるようストアへも通知する。
    private func removeIfUnlisted(_ relationship: Relationship, byUser: Bool) {
        guard kind.contains(relationship) == false else { return }
        let isShown = store.accounts.contains { $0.id == relationship.id }
        store.remove(accountID: relationship.id)
        guard isShown else { return }
        showMemberChange(cause: byUser ? .userAction : .background)
        logger.info("accountList removed by relation change")
    }

    /// リストからメンバーを外す。サーバーが受理したら標準の削除アニメーションで行を閉じ、失敗したら行を残す。
    private func removeMember(_ account: Account) {
        changeMember(account, adds: false) { _ in }
    }

    /// メンバーをリストに追加して一覧の先頭へ挿入、またはリストから削除する。メンバー追加画面からも利用する。
    /// 画面のタスクスコープで実行するため、ログアウトやアカウント切り替え時にキャンセルされる。失敗時は`onMemberFailure`で通知する。
    /// - Parameter completion: サーバー側で処理が成功したかどうかを渡す。
    func changeMember(_ account: Account, adds: Bool, completion: @escaping @MainActor (Bool) -> Void) {
        guard let listID else { return }
        let client = client
        run(.action) { controller in
            do {
                if adds {
                    try await client.addAccounts([account.id], toList: listID)
                    controller.store.prepend(account)
                    controller.showMemberChange(cause: .background)
                } else {
                    try await client.removeAccounts([account.id], fromList: listID)
                    controller.store.remove(accountID: account.id)
                    controller.showMemberChange(cause: .userAction)
                }
                controller.logger.info("accountList member \(adds ? "added" : "removed", privacy: .public) list=\(listID, privacy: .public)")
                completion(true)
            } catch {
                controller.handle(error, during: adds ? "addMember" : "removeMember") { _ in }
                controller.onMemberFailure?((adds ? ListMembershipModel.Operation.add : .remove).failureTitle, error)
                completion(false)
            }
        }
    }

    /// - Parameter purpose: ユーザーが画面を開いた・再試行を選択したときは`.action`、通信回復などでの自動再試行は`.display`。レート制限中は送信しない。
    @discardableResult
    func start(purpose: RequestPurpose) -> Task<Void, Never>? {
        viewController?.setContentState(.loading)
        onLoadedChange?(false)
        return run(purpose) { controller in
            do {
                guard let accounts = try await controller.store.loadInitial() else { return }
                controller.showEntries(cause: .background, footer: .loaded(reachedEnd: controller.store.reachedEnd))
                controller.viewController?.setContentState(.loaded)
                controller.onLoadedChange?(true)
                controller.logger.info("accountList loadInitial done count=\(accounts.count, privacy: .public)")
            } catch {
                controller.handle(error, during: "loadInitial") { controller.viewController?.setContentState(.failed($0)) }
            }
        }
    }

    /// pull to refresh時に先頭ページから再読み込みして一覧を置き換える。アカウント一覧は新しい項目が先頭に並ぶとは限らず、先頭への追記ができないため。
    /// 取得に失敗した場合は既存の一覧を維持する。初回読み込みに失敗したままの状態なら、初回読み込みをやり直す。
    private func refresh() async {
        logger.info("accountList refresh")
        if case .failed = viewController?.contentState {
            await start(purpose: .action)?.value
            return
        }
        do {
            guard let accounts = try await store.loadInitial() else { return }
            showEntries(cause: .background, footer: .loaded(reachedEnd: store.reachedEnd))
            logger.info("accountList refresh done count=\(accounts.count, privacy: .public)")
        } catch {
            handle(error, during: "refresh") { _ in }
        }
    }

    private func retry() {
        if store.accounts.isEmpty {
            start(purpose: .action)
        } else {
            loadOlder(purpose: .action)
        }
    }

    private func loadOlder(purpose: RequestPurpose) {
        guard !store.isLoading, !store.reachedEnd, !store.accounts.isEmpty else { return }
        viewController?.setFooterState(.loading)
        run(purpose) { controller in
            do {
                guard let added = try await controller.store.loadOlder() else { return }
                controller.showEntries(cause: .background, footer: .loaded(reachedEnd: controller.store.reachedEnd))
                controller.logger.info("accountList loadOlder done added=\(added.count, privacy: .public)")
            } catch {
                controller.handle(error, during: "loadOlder") { controller.viewController?.setFooterState(.failed($0)) }
            }
        }
    }

    @discardableResult
    private func run(_ purpose: RequestPurpose, _ operation: @escaping @MainActor (AccountListController) async -> Void) -> Task<Void, Never>? {
        tasks.run(purpose) { [weak self] in
            guard let self else { return }
            await operation(self)
        }
    }

    /// メンバー追加・削除後に表示を更新する。空状態メッセージ（「メンバーはいません」等）の出し分けも反映するため状態を更新する。
    /// 続きを読んでいる途中か、続きを読めなかったままなら、フッターはそのまま残す。
    private func showMemberChange(cause: TimelineChangeCause) {
        guard let viewController else { return }
        let footer = switch viewController.footerState {
        case .loading, .failed: viewController.footerState
        case .idle, .reachedEnd: TimelineFooterState.loaded(reachedEnd: store.reachedEnd)
        }
        showEntries(cause: cause, footer: footer)
        viewController.setContentState(.loaded)
    }

    /// 画面は並びを渡された中で続きを頼み、フッターを読み込み中にすることがあるので、フッターは並びを渡す前に替えておき、渡したあとは今の状態をもう一度渡すだけにする。
    private func showEntries(cause: TimelineChangeCause, footer: TimelineFooterState) {
        guard let viewController else { return }
        viewController.setFooterState(footer)
        viewController.setEntries(store.accounts.map(TimelineEntry.account), cause: cause)
        viewController.setFooterState(viewController.footerState)
    }

    private func handle(_ error: any Error, during operation: String, show: (ErrorPresentation) -> Void) {
        guard !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        logger.error("accountList \(operation, privacy: .public) failed: \(SciaLog.describe(error), privacy: .public)")
        show(ErrorPresentation(error))
    }
}
