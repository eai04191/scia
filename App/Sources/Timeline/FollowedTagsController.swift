import SciaCore

/// 「フォロー中のハッシュタグ」の画面を組み立て、読み込みを受け持つ`FollowedTagsModel`とTimelineViewControllerをつなぐ。決まりはdocs/tabs.mdの「フォロー中のハッシュタグ」にある。
/// 行を選択したときと長押ししたときの動きは、画面を組むセッションが決める。
@MainActor
final class FollowedTagsController: SessionOwned {
    private(set) lazy var viewController = TimelineViewController(texts: .followedTags, settings: settings) { [weak model] in await model?.refresh() }
    /// 読み込みを受け持つ。
    let model: FollowedTagsModel
    private let settings: AppSettings

    init(session: AccountSession) {
        settings = session.settings
        model = FollowedTagsModel(session: session)
        viewController.connect(to: model)
    }
}
