public import Foundation
import os

/// 予約投稿タイムラインの状態。投稿がない場合の表示切り替えに使う。
public enum ScheduledStatusesContentState: Equatable, Sendable {
    case loading
    case loaded
    case failed(ErrorPresentation)
}

/// 予約投稿タイムライン画面への表示プロトコル。iOSでは`ScheduledStatusesViewController`が準拠する。
@MainActor
public protocol ScheduledStatusesDisplay: AnyObject {
    /// 行に表示する自身のアカウント情報。予約投稿の作成者は自分自身のため、通常投稿と同じく自分のアバターと名前を表示する。
    var account: Account? { get set }
    /// 予約投稿一覧を更新する。ソート順は画面側で決定する。
    /// - Parameter animatingChanges: ユーザー操作による変更（取り消し、日時変更）の場合は削除・移動アニメーションを付ける。再読み込み時はアニメーションしない。
    func setStatuses(_ statuses: [ScheduledStatus], animatingChanges: Bool)
    func setContentState(_ state: ScheduledStatusesContentState)
}

/// 予約投稿タイムラインの読み込みと、日時変更・取り消しのAPI通信を担当し、結果をタイムライン画面（`ScheduledStatusesDisplay`）へ通知する。仕様はdocs/tabs.mdの「予約投稿」にある。
///
/// ストリームがないため購読せず、画面を開くたび、および開いた状態でフォアグラウンドに復帰したときに再読み込みする。
@MainActor
public final class ScheduledStatusesModel {
    /// エラー通知対象の操作種別。
    public enum Operation: Sendable {
        case reschedule
        case cancel
    }

    /// 結果を通知するタイムライン画面。弱く持つ。読み始めたあとに入れると、今の予約と状態をその画面に伝える。
    public weak var display: (any ScheduledStatusesDisplay)? {
        didSet {
            guard let display, display !== oldValue, hasPresented else { return }
            display.account = account
            display.setStatuses(statuses, animatingChanges: false)
            display.setContentState(contentState)
        }
    }
    /// タイムライン全体の状態。
    public private(set) var contentState = ScheduledStatusesContentState.loading
    /// 状態を一度でも渡したか。渡す前につないだ画面には何も渡さない。
    private var hasPresented = false
    private var account: Account?
    /// 日時変更や取り消しに失敗したときに呼ぶ。エラーの表示方法は呼び出し元が決める。
    public var onFailure: (Operation, ErrorPresentation) -> Void = { _, _ in }
    /// 表示中の予約投稿一覧。
    public private(set) var statuses: [ScheduledStatus] = []
    private let client: MastodonClient
    /// 行に表示する自身のアカウント情報を、渡した目的の通信で読んで返す。セッションが取得済みの情報を再利用する。
    private let myAccount: (RequestPurpose) async throws -> Account
    /// 読み込みの所有者。このモデルが解放されたときにも止まる。
    private let tasks: TaskScope
    /// 日時の変更と取り消しを送る処理の所有者。トークンが無効と分かって読み込みを止めても閉じず、送れなかったことを伝える。
    private let sending: TaskScope
    private let logger = SciaLog.logger(category: "scheduled")
    /// 実行中の再読み込みタスク。重複読み込みを防ぐ。
    private var loading: Task<Void, Never>?
    private var hasStarted = false
    /// 読めた予約を並べたまま、最後の読み込みに失敗した理由。次に読めたら外す。
    private var reloadFailure: ErrorPresentation?
    /// ログアウトされて止まった理由。止まっていなければnil。
    private var loginRequired: ErrorPresentation?
    /// 読めた予約を並べた回数。pull to refreshが、待った読み込みで読めたかを、待つ前と比べて決める。頼んだ読み込みは、ログアウトされたと分かると、失敗も残さずに、走り出さないまま終わることがあるため。
    private var loadedCount = 0
    /// 初回読み込みが一度でも完了したかどうか。完了前に予約された投稿は再読み込み結果に含まれるため、手動追加しない。
    private var hasLoaded: Bool { loadedCount > 0 }
    /// タイムライン内容をローカルで変更した回数。読み込み中に予約追加・日時変更・取り消しが発生した場合、先行する読み込みのレスポンスは古いため破棄して再読み込みする。
    private var changeCount = 0
    /// 画面を開いて表示中かどうか。表示中にフォアグラウンドへ復帰した際に再読み込みする。
    private var isShown = false
    /// 実行中のタスク数。停止後に処理が走らないことをテストで確認するために使う。
    public var runningTaskCount: Int { tasks.runningCount + sending.runningCount }

    /// `session`の部品で作り、`session`に登録する。電波の回復などのやり直しと、トークンが無効と分かったときに止めるのを`session`から、投稿欄で予約した投稿を`session.statuses`から受け取る。
    /// - Parameter myAccount: 行に出す自分のアカウントを、渡した目的の通信で読んで返す。もう読めていれば、送らずにそれを返す。
    ///   このモデルがその目的で始めた処理の中で呼ぶので、待って読むだけなら、受け取った目的は使わなくてよい。別の`Task`で読むときだけ、その目的で始める。
    public convenience init(session: AccountSession, myAccount: @escaping (RequestPurpose) async throws -> Account) {
        self.init(client: session.client, tasks: session.tasks, myAccount: myAccount)
        session.register(self)
        session.statuses.register(self)
    }

    /// - Parameter tasks: このモデルが始める処理の、親の所有者。
    init(client: MastodonClient, tasks: TaskScope, myAccount: @escaping (RequestPurpose) async throws -> Account) {
        self.client = client
        self.myAccount = myAccount
        self.tasks = tasks.child()
        sending = tasks.child()
    }

    public func startIfNeeded() {
        guard !hasStarted else { return }
        reload(purpose: .action)
    }

    /// 画面が表示されるたびに呼ぶ。最新の予約を読む。`startIfNeeded()`で読み始めていれば、その読み込みに任せる。
    public func appear() {
        isShown = true
        // 初回表示時はユーザー操作として読み込む。読み込み済みのタイムラインを開き直したときは、最新状態を保つためのバックグラウンド読み込みにする。
        reload(purpose: hasLoaded ? .display : .action)
    }

    /// 画面が非表示になったときに呼ぶ。
    public func disappear() {
        isShown = false
    }

    /// タイムラインをpull to refreshしたときに再読み込みする。読み込み中なら、その読み込みが終わるのを待つ。
    public func refresh() async -> ActionFailure? {
        let countBefore = loadedCount
        await reload(purpose: .action)?.value
        guard loadedCount == countBefore else { return nil }
        guard let loginRequired else { return reloadFailure.map(ActionFailure.refresh) }
        // 止まったあとは、予約が並んでいなければ、同じ理由をタイムラインの場所に出している。
        return statuses.isEmpty ? nil : .refresh(loginRequired)
    }

    /// エラー表示の再試行が選択されたときに呼ぶ。
    public func retry() {
        reload(purpose: .action)
    }

    /// 再読み込みする。すでに読み込み中であれば、そのタスクをそのまま返す。
    /// - Parameter purpose: 再表示時やフォアグラウンド復帰時は`.display`。レート制限による一時停止中は送信しない。
    @discardableResult
    private func reload(purpose: RequestPurpose) -> Task<Void, Never>? {
        if let loading { return loading }
        hasStarted = true
        loading = tasks.run(purpose) { [weak self] in
            await self?.load(purpose: purpose)
            self?.loading = nil
        }
        return loading
    }

    /// アプリに戻ったときに呼ぶ。開いたままなら再読み込みする（docs/tabs.mdの「予約投稿」）。
    public func enterForeground() {
        guard isShown else { return }
        reload(purpose: .display)
    }

    /// 投稿欄で予約が完了したときに呼ぶ。読み込み済みのタイムラインであれば、再読み込みせず即座に追加する。
    public func didSchedule(_ scheduled: ScheduledStatus) {
        // 読み込み中であれば、そのレスポンスは予約前の状態なので再読み込みを促す。
        changeCount += 1
        guard hasLoaded else { return }
        setStatuses(statuses.filter { $0.id != scheduled.id } + [scheduled], animatingChanges: false)
    }

    /// 予約の再投稿を送信し、元の予約が取り消されたときに呼ぶ。
    public func didCancel(_ id: ScheduledStatus.ID) {
        changeCount += 1
        guard hasLoaded else { return }
        setStatuses(statuses.filter { $0.id != id }, animatingChanges: false)
    }

    private func setStatuses(_ statuses: [ScheduledStatus], animatingChanges: Bool) {
        self.statuses = statuses
        display?.setStatuses(statuses, animatingChanges: animatingChanges)
        // 止まる前に送った変更か読み込みが届いて最後の予約がなくなると、理由を出す場所が替わる。
        if loginRequired != nil { setContentState(contentState) }
    }

    /// ログアウトされて止まっていれば、`state`の代わりに、予約が並んでいるときはそのまま残し、1件もなければ、ログインし直すと読めることを出す。
    private func setContentState(_ state: ScheduledStatusesContentState) {
        hasPresented = true
        contentState = if let loginRequired { statuses.isEmpty ? .failed(loginRequired) : .loaded } else { state }
        display?.setContentState(contentState)
    }

    private func load(purpose: RequestPurpose) async {
        if !hasLoaded {
            setContentState(.loading)
        }
        logger.info("scheduled load start")
        do {
            // 各行は自分のアバターと名前で描画するため、アカウント取得に失敗した場合はタイムライン全体の読み込み失敗とする。
            let account = try await myAccount(purpose)
            guard !tasks.isClosed else { return }
            self.account = account
            display?.account = account
            var statuses: [ScheduledStatus]
            repeat {
                let changesBefore = changeCount
                statuses = try await client.scheduledStatuses()
                guard !tasks.isClosed else { return }
                // 読み込み中にローカルで変更が加わった場合、古いレスポンスで上書きしないよう再読み込みする。
                if changeCount == changesBefore { break }
                logger.info("scheduled load restart after local change")
            } while true
            loadedCount += 1
            reloadFailure = nil
            // 再読み込みによる行の増減はユーザー操作によらない変化のため、アニメーションさせない。
            setStatuses(statuses, animatingChanges: false)
            setContentState(.loaded)
            logger.info("scheduled load done count=\(statuses.count, privacy: .public)")
        } catch {
            guard !tasks.isClosed, !(error is CancellationError) else { return }
            logger.error("scheduled load failed: \(SciaLog.describe(error), privacy: .public)")
            // すでに表示中のタイムラインは消さず、pull to refreshした側へ渡す。初回読み込みがまだならタイムライン領域にエラーを表示する。
            if hasLoaded {
                reloadFailure = ErrorPresentation(error)
            } else {
                setContentState(.failed(ErrorPresentation(error)))
            }
        }
    }

    // MARK: - 日時変更

    /// 予約投稿の日時を変更する。指定日時のバリデーションは呼び出し元で行う。
    public func reschedule(_ scheduled: ScheduledStatus, to date: Date) {
        logger.info("scheduled reschedule start")
        // 送り終える前に画面を閉じても、最後まで送るよう、送り終えるまでモデルを手放さない。
        sending.run(.action) { [self] in
            do {
                let moved = try await client.rescheduleStatus(scheduled.id, to: date)
                guard !sending.isClosed else { return }
                logger.info("scheduled reschedule done")
                changeCount += 1
                // ユーザー操作の結果として並び順が変わるため、アニメーションで行の移動先を見せる。
                setStatuses(statuses.map { $0.id == moved.id ? moved : $0 }, animatingChanges: true)
            } catch {
                guard !sending.isClosed, !(error is CancellationError) else { return }
                logger.error("scheduled reschedule failed: \(SciaLog.describe(error), privacy: .public)")
                onFailure(.reschedule, ErrorPresentation(error))
            }
        }
    }

    // MARK: - 取り消し

    /// 予約投稿を取り消す。確認ダイアログの表示は呼び出し元で行う。
    public func cancel(_ scheduled: ScheduledStatus) {
        logger.info("scheduled cancel start")
        // 送り終える前に画面を閉じても、最後まで送るよう、送り終えるまでモデルを手放さない。
        sending.run(.action) { [self] in
            do {
                try await client.cancelScheduledStatus(scheduled.id)
            } catch let error as MastodonAPIError where error.statusCode == 404 {
                // すでに投稿済みか、他端末で取り消されている。予約からなくなる点は同じなので行を削除する。
                logger.info("scheduled cancel found nothing")
            } catch {
                guard !sending.isClosed, !(error is CancellationError) else { return }
                logger.error("scheduled cancel failed: \(SciaLog.describe(error), privacy: .public)")
                onFailure(.cancel, ErrorPresentation(error))
                return
            }
            guard !sending.isClosed else { return }
            logger.info("scheduled cancel done")
            changeCount += 1
            // ユーザー操作の結果として行が消えるため、標準の削除アニメーションで閉じる。
            setStatuses(statuses.filter { $0.id != scheduled.id }, animatingChanges: true)
        }
    }
}

extension ScheduledStatusesModel: RefreshableModel {}

extension ScheduledStatusesModel: SessionList {
    /// 最初の読み込みに失敗したままで、待てば直る失敗なら、再読み込みする。
    public func recover() {
        guard case .failed(let reason) = contentState, reason.isTemporary else { return }
        reload(purpose: .display)
    }

    /// トークンが無効と分かったときに、セッションが呼ぶ。読めた予約は残し、1件もなければ、ログインし直すと読めることを出す。走っている読み込みは続け、読めたら並べる。
    public func stopUntilLogin(as account: RequestAccount) {
        guard tasks.isAccepting else { return }
        tasks.stopAccepting()
        loginRequired = .loginRequired(account)
        setContentState(contentState)
    }
}
