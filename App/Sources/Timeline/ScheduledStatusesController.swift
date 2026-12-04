import Foundation
import SciaCore
import UIKit

/// 予約した投稿の画面を組み立て、読み込みと操作を受け持つ`ScheduledStatusesModel`と`ScheduledStatusesViewController`をつなぐ。決まりはdocs/tabs.mdの「予約投稿」にある。
/// 日時を選ぶシート、取り消しの確認、失敗のアラートはここで出す。
@MainActor
final class ScheduledStatusesController {
    let viewController: ScheduledStatusesViewController
    /// 読み込みと、日時の変更や取り消しの通信を受け持つ。
    let model: ScheduledStatusesModel
    /// 選べる日時と、行の日時の書き方を決める今の日付。テストでは決まった日付に差し替える。
    var now: () -> Date = AppDependencies.now {
        didSet { viewController.now = now }
    }
    private let calendar = Calendar.autoupdatingCurrent
    /// 「投稿欄に戻して再投稿」を選んだときに呼ぶ。下書きを捨ててよいか聞くのも、投稿欄に戻すのも、呼ぶ側。
    var onRewrite: (ScheduledStatus) -> Void = { _ in }
    /// 実行中のタスク数。停止後に何も起きないことをテストで確認するために使う。
    var runningTaskCount: Int { model.runningTaskCount }

    init(client: MastodonClient, tasks: TaskScope, settings: AppSettings, myAccount: @escaping () async throws -> Account) {
        model = ScheduledStatusesModel(client: client, tasks: tasks, myAccount: myAccount)
        viewController = ScheduledStatusesViewController(now: AppDependencies.now, calendar: calendar)
        viewController.listStyle = PostListStyle(settings: settings, tuning: AppDependencies.tuning, network: AppDependencies.network)
        model.display = viewController
        model.onFailure = { [weak self] operation, error in
            self?.presentFailure(title: operation.failureTitle, reason: error)
        }
        viewController.onAppearing = { [weak model] in model?.appear() }
        viewController.onDisappearing = { [weak model] in model?.disappear() }
        viewController.onRefresh = { [weak model] in await model?.reload(purpose: .action)?.value }
        viewController.onRetry = { [weak model] in model?.reload(purpose: .action) }
        viewController.onReschedule = { [weak self] scheduled in self?.presentReschedule(scheduled) }
        viewController.onRewrite = { [weak self] scheduled in self?.onRewrite(scheduled) }
        viewController.onCancel = { [weak self] scheduled in self?.confirmCancel(scheduled) }
    }

    /// 再読み込みする。読んでいる途中なら、その読み込みに任せる。
    @discardableResult
    func reload(purpose: RequestPurpose) -> Task<Void, Never>? {
        model.reload(purpose: purpose)
    }

    func enterForeground() {
        model.enterForeground()
    }

    /// 予約投稿の再投稿を送信し、元の予約を取り消したときに呼ぶ。
    func didCancel(_ id: ScheduledStatus.ID) {
        model.didCancel(id)
    }

    // MARK: - 日時を変える

    private func presentReschedule(_ scheduled: ScheduledStatus) {
        let sheet = ScheduleDateSheet(
            title: ScheduledStatusTexts.rescheduleSheetTitle,
            date: scheduled.scheduledAt,
            minimumDate: ScheduledPosting.earliestDate(now: now(), calendar: calendar),
            confirmTitle: ScheduledStatusTexts.rescheduleConfirm
        ) { [weak self] date in
            self?.reschedule(scheduled, to: date)
        } onClose: {}
        viewController.present(sheet, as: .transient, animated: true)
    }

    private func reschedule(_ scheduled: ScheduledStatus, to date: Date) {
        guard date != scheduled.scheduledAt else { return }
        // 選択してから確定するまでの間に残り5分を切ったら、送信せずに通知する。サーバーが拒否するため。
        guard ScheduledPosting.accepts(date, now: now()) else {
            presentFailure(title: ScheduledStatusesModel.Operation.reschedule.failureTitle, reason: ErrorPresentation(message: ScheduledStatusTexts.tooSoon, code: nil))
            return
        }
        model.reschedule(scheduled, to: date)
    }

    // MARK: - 取り消す

    private func confirmCancel(_ scheduled: ScheduledStatus) {
        let alert = UIAlertController(Confirmation.cancelingSchedule, preferredStyle: .alert) { [weak model] _ in
            model?.cancel(scheduled)
        }
        viewController.present(alert, as: .transient, animated: true)
    }

    private func presentFailure(title: String, reason: ErrorPresentation) {
        viewController.presentOnFrontmost(UIAlertController.failure(title: title, reason: reason), as: .transient)
    }
}

extension ScheduledStatusesViewController: ScheduledStatusesDisplay {}
