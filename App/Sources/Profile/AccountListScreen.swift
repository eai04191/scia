import SciaCore

extension TimelineViewController {
    /// 人のリストの画面。プロフィールやスレッドと同じくpushで開く。決まりはdocs/account-list.mdにある。
    /// 画面が`model`を持つ。閉じて画面が捨てられたら、`model`も捨てられて読み込みが止まる。
    static func accountList(_ model: AccountListModel, settings: AppSettings) -> TimelineViewController {
        let viewController = TimelineViewController(texts: .accountList(model.kind), settings: settings) { [weak model] in await model?.refresh() }
        viewController.lifetimeOwner = model
        viewController.connect(to: model)
        if let change = model.kind.removalChange, let title = model.kind.removalTitle {
            viewController.accountRemoval = (title, change.symbolName)
        }
        return viewController
    }
}
