import SciaCore
import UIKit

/// 読み込みとストリーミングを受け持つ側（`FeedTimelineModel`など）からの命令を受ける。
extension TimelineViewController: TimelineDisplay {
    func prefetchAvatars(of entries: [TimelineEntry]) {
        prefetchAvatars(for: entries)
    }

    func currentAnchorID() -> ItemID? {
        currentAnchor()?.id
    }
}

extension TimelineViewController {
    /// この画面と一覧のモデルをつなぐ。画面で起きたことをモデルへ伝え、並びと状態をモデルから受け取る。
    /// モデルは弱く持つ。いつ読み始めるかと、pull to refreshは、画面を作る側が決める。
    func connect(to model: some TimelineModel) {
        filterWarnings = FilterWarnings(filtering: model.filtering)
        onApproachingEnd = { [weak model] in model?.approachEnd() }
        onRetry = { [weak model] in model?.retry() }
        onGapSelect = { [weak model] id, direction in model?.selectGap(id, from: direction) }
        onGapApproach = { [weak model] id, direction in model?.approachGap(id, from: direction) }
        onVisibleStatusesChange = { [weak model] ids in model?.markRead(ids.map(TimelineEntry.ID.status)) }
        onVisibleNotificationsChange = { [weak model] ids in model?.markRead(ids.map(TimelineEntry.ID.notification)) }
        onInteractionSettle = { [weak model] in model?.interactionDidSettle() }
        onVisibilityChange = { [weak model] isVisible in model?.setVisible(isVisible) }
        model.display = self
    }
}

extension StreamingStatusPullView: StreamingStatusDisplay {}
