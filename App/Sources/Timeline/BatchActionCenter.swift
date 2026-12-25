import SciaCore
import UIKit

/// タイムラインで選んだ投稿のまとめてブーストや共有を、チップと「操作の状況」に出す。選んだタイムラインを離れても続くよう、セッションで持つ。
/// 送り方と止め方の決まりはdocs/batch-actions.mdにあり、`BatchReblog`と`BatchShare`が行う。
@MainActor
final class BatchActionCenter {
    private static let reblogActivityID = "batch.reblog"
    private static let downloadActivityID = "batch.download"

    private let batchReblog: BatchReblog
    private let batchShare: BatchShare
    private let notices: NoticeCenter
    private let operationStatus: OperationStatus
    private let describe: @MainActor (any Error) -> ErrorPresentation
    private var reblogStopConfirmation: UIAlertController?
    private var shareStopConfirmation: UIAlertController?

    init(session: AccountSession, interactions: StatusInteractions, notices: NoticeCenter, operationStatus: OperationStatus, fetch: @escaping MediaTransfers.Fetch, describe: @escaping @MainActor (any Error) -> ErrorPresentation) {
        batchReblog = BatchReblog(session: session, interactions: interactions)
        batchShare = BatchShare(tasks: session.tasks.child(), fetch: fetch)
        self.notices = notices
        self.operationStatus = operationStatus
        self.describe = describe
        batchReblog.onProgressChange = { [weak self] in self?.showReblogProgress($0) }
        batchReblog.onFailure = { [weak self] in self?.reblogDidFail($0) }
        batchShare.onProgressChange = { [weak self] in self?.showDownloadProgress($0) }
        batchShare.onFinish = { [weak self] in self?.shareDidFinish($0) }
    }

    // MARK: ブースト

    /// 選んだ順にブーストを始める。前のまとめてブーストを送っている間なら、そのあとに並ぶ。
    func reblog(_ statuses: [Status]) {
        batchReblog.start(statuses)
    }

    private func showReblogProgress(_ progress: BatchReblog.Progress?) {
        guard let progress else {
            operationStatus.end(Self.reblogActivityID)
            notices.setPersistent(nil, in: .batchReblog)
            reblogStopConfirmation?.dismiss(animated: true)
            reblogStopConfirmation = nil
            return
        }
        operationStatus.update(OperationStatus.Activity(id: Self.reblogActivityID, title: BatchActionTexts.reblogging, value: "\(progress.completed)/\(progress.total)", fraction: progress.fraction)) { [weak self] in
            self?.batchReblog.stop()
        }
        notices.setPersistent({ [weak self] _ in
            .batchReblog(completed: progress.completed, total: progress.total) { self?.confirmStoppingReblog() }
        }, in: .batchReblog)
    }

    /// 数秒で消えるチップで知らせる。選択すると理由と、続きが残っていれば「続きからブースト」を出す。
    private func reblogDidFail(_ failure: BatchReblog.Failure) {
        let reason = describe(failure.error)
        operationStatus.recordFailure(title: failure.title, reason: reason, subject: failure.subject)
        notices.showTransient(.interactionFailure(title: failure.title) { [weak self] in
            self?.presentReblogFailure(failure, reason: reason)
        }, duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
    }

    private func presentReblogFailure(_ failure: BatchReblog.Failure, reason: ErrorPresentation) {
        let resume = batchReblog.canResume(failure) ? [UIAlertAction(title: BatchActionTexts.resumeReblog, style: .default) { [weak self] _ in self?.batchReblog.resume(failure) }] : []
        present(UIAlertController.failure(title: failure.title, reason: reason, actions: resume, cancelTitle: BatchActionTexts.close))
    }

    private func confirmStoppingReblog() {
        guard batchReblog.progress != nil, reblogStopConfirmation == nil else { return }
        // チップから吹き出すシートでは「続ける」が省かれ、外をタップして続けることになるため、両方を並べるアラートにする。
        let alert = UIAlertController(title: BatchActionTexts.stopReblogTitle, message: BatchActionTexts.stopReblogMessage, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: MediaViewerTexts.Transfer.stop, style: .destructive) { [weak self] _ in
            self?.reblogStopConfirmation = nil
            self?.batchReblog.stop()
        })
        alert.addAction(UIAlertAction(title: MediaViewerTexts.Transfer.continue, style: .cancel) { [weak self] _ in self?.reblogStopConfirmation = nil })
        reblogStopConfirmation = alert
        present(alert)
    }

    // MARK: 共有

    /// 選んだ順の本文とメディアを、共有のシートに1回で渡す。メディアはダウンロードしてから渡す。
    /// 共有のシートは、いちばん手前の画面から出す。選び終えるとツールバーは消え、落としている間に画面遷移することもあるため。
    func share(_ statuses: [Status]) {
        batchShare.start(statuses)
    }

    private func showDownloadProgress(_ progress: BatchShare.Progress?) {
        guard let progress else {
            operationStatus.end(Self.downloadActivityID)
            notices.setPersistent(nil, in: .batchShare)
            return
        }
        operationStatus.update(OperationStatus.Activity(id: Self.downloadActivityID, title: BatchActionTexts.downloading, value: "\(progress.completed)/\(progress.total)", fraction: progress.fraction)) { [weak self] in
            self?.batchShare.stop()
        }
        notices.setPersistent({ [weak self] _ in
            .batchDownload(completed: progress.completed, total: progress.total) { self?.confirmStoppingShare() }
        }, in: .batchShare)
    }

    /// 止めるかの確認を開いていれば、閉じ終えてから共有のシートを出す。確認の上から出すと、確認を閉じるときに一緒に閉じられるか、出せずに終わるため。
    private func shareDidFinish(_ outcome: BatchShare.Outcome) {
        let confirmation = shareStopConfirmation
        shareStopConfirmation = nil
        switch outcome {
        case .ready(let items):
            guard let confirmation, confirmation.presentingViewController != nil else {
                presentShareSheet(items)
                return
            }
            confirmation.dismiss(animated: true) { [weak self] in self?.presentShareSheet(items) }
        case .stopped:
            confirmation?.dismiss(animated: true)
            notices.showTransient(.shareStopped, duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
        case .failed(let error):
            confirmation?.dismiss(animated: true)
            let title = Notice.batchShareFailureTitle
            let reason = describe(error)
            operationStatus.recordFailure(title: title, reason: reason)
            notices.showTransient(.interactionFailure(title: title) { [weak self] in
                self?.present(UIAlertController.failure(title: title, reason: reason))
            }, duration: AppDependencies.tuning.value(of: TuningCatalog.noticeFailureChipDuration))
        }
    }

    private func confirmStoppingShare() {
        guard batchShare.progress != nil, shareStopConfirmation == nil else { return }
        let alert = UIAlertController(title: MediaViewerTexts.Transfer.stopConfirmationTitle, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: MediaViewerTexts.Transfer.stop, style: .destructive) { [weak self] _ in
            self?.shareStopConfirmation = nil
            self?.batchShare.stop()
        })
        alert.addAction(UIAlertAction(title: MediaViewerTexts.Transfer.continue, style: .cancel) { [weak self] _ in self?.shareStopConfirmation = nil })
        shareStopConfirmation = alert
        present(alert)
    }

    private func presentShareSheet(_ shared: BatchShare.Items) {
        let items: [Any] = (shared.text.map { [$0] } ?? []) + shared.files
        guard !items.isEmpty else { return }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // 添付ファイルの画像を連絡先の写真にすることはまずないため、出さない。メディアの共有と同じ。
        activity.excludedActivityTypes = [.assignToContact]
        notices.presenter?.withFrontmostPresented { presenter in
            if let popover = activity.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
                popover.permittedArrowDirections = []
            }
            presenter.present(activity, as: .transient, animated: true)
        }
    }

    private func present(_ alert: UIAlertController) {
        notices.presenter?.presentOnFrontmost(alert, as: .transient)
    }
}
