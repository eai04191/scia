/// タップおよび長押しの操作を設定できる対象。設定画面のタイトルと選択された操作設定を一元管理する。
/// どのUIパーツがどの対象に対応するかはdocs/object-actions.mdの「対象」を参照。主な操作（タップの既定値）は項目種別の`primaryItem`で決まる。
public struct ObjectEntity<Item: ObjectActionItem & MenuItemPresentable> {
    /// この対象の操作設定画面。
    public let page: SettingsPage
    public let actions: ReferenceWritableKeyPath<AppSettings, ObjectActions<Item>>

    /// 設定画面に表示する対象名。
    public var title: String { page.title }

    /// `trigger`に主な操作が割り当てられているか。主な操作は呼び出し側が通常のタップ処理として実行する。
    @MainActor
    public func performsPrimary(_ trigger: ObjectTrigger, settings: AppSettings) -> Bool {
        settings[keyPath: actions].performsPrimary(trigger)
    }
}

@MainActor
extension ObjectEntity where Item == StatusMenuItem {
    /// タイムラインの投稿。
    public static var status: Self { ObjectEntity(page: .statusActions, actions: \.statusActions) }
    /// 引用カード。アクションバーを持たないため、投稿とは別に対象を分ける。
    public static var quotedStatus: Self { ObjectEntity(page: .quotedStatusActions, actions: \.quotedStatusActions) }
    public static var notification: Self { ObjectEntity(page: .notificationActions, actions: \.notificationActions) }
}

@MainActor
extension ObjectEntity where Item == UserMenuItem {
    public static var user: Self { ObjectEntity(page: .userActions, actions: \.userActions) }
}

@MainActor
extension ObjectEntity where Item == LinkMenuItem {
    public static var link: Self { ObjectEntity(page: .linkActions, actions: \.linkActions) }
}

/// Xの投稿カードなど、Mastodon外部サービスの投稿。
@MainActor
extension ObjectEntity where Item == ExternalPostMenuItem {
    public static var externalPost: Self { ObjectEntity(page: .externalPostActions, actions: \.externalPostActions) }
}

@MainActor
extension ObjectEntity where Item == HashtagMenuItem {
    public static var hashtag: Self { ObjectEntity(page: .hashtagActions, actions: \.hashtagActions) }
}

@MainActor
extension ObjectEntity where Item == ReactionMenuItem {
    public static var reaction: Self { ObjectEntity(page: .reactionActions, actions: \.reactionActions) }
}

@MainActor
extension ObjectEntity where Item == MediaMenuItem {
    public static var media: Self { ObjectEntity(page: .mediaActions, actions: \.mediaActions) }
}
