import Foundation

/// ミュートしたユーザー、ブロックしたユーザー、ブロックしたドメインの画面の文言。決まりはdocs/moderation-lists.mdにある。
public enum ModerationTexts {
    public static let mutedAccounts = String(localized: "ミュートしたユーザー", bundle: .module)
    public static let blockedAccounts = String(localized: "ブロックしたユーザー", bundle: .module)
    public static let blockedDomains = String(localized: "ブロックしたドメイン", bundle: .module)

    public static let noBlockedDomains = String(localized: "ブロックしているドメインはありません", bundle: .module)
    public static let blockDomain = String(localized: "ドメインをブロック", bundle: .module, comment: "ドメインを入れてブロックするアラートの見出しと、右上のボタンの名前。")
    public static let blockDomainMessage = String(localized: "このサーバーの人の投稿と通知が表示されなくなり、このサーバーの人とのお互いのフォローが外れます。", bundle: .module, comment: "ドメインをブロックする前に確かめる本文。ユーザーのメニューと、ドメインを入れるアラートで同じ文言を使う。")
    public static let domainPlaceholder = String(localized: "ドメイン", bundle: .module)
    public static let block = String(localized: "ブロック", bundle: .module)
    public static let unblock = String(localized: "ブロックを解除", bundle: .module)
    public static let blockFailed = String(localized: "ドメインをブロックできませんでした", bundle: .module)
    public static let unblockFailed = String(localized: "ドメインのブロックを解除できませんでした", bundle: .module)
    public static let loadMoreFailed = String(localized: "続きを読み込めませんでした", bundle: .module)
}

extension AccountListKind {
    public var removalTitle: String? {
        switch self {
        case .listMembers: TimelineScreenTexts.removeAccount
        case .mutes: String(localized: "ミュートを解除", bundle: .module, comment: "行を左へスワイプして出す、リストから外す操作の名前。外せないリストではnil。")
        case .blocks: ModerationTexts.unblock
        case .favouritedBy, .rebloggedBy, .emojiReactionedBy, .followers, .following, .endorsements: nil
        }
    }

    /// 行を外すときに送る、相手との関係の変更。関係で決まらないリストではnil。
    public var removalChange: UserRelationChange? {
        switch self {
        case .mutes: .unmute
        case .blocks: .unblock
        case .favouritedBy, .rebloggedBy, .emojiReactionedBy, .followers, .following, .listMembers, .endorsements: nil
        }
    }

    /// 関係が変わったあとに、その人がまだこのリストに入るか。関係で決まらないリストではnil。
    /// スワイプでもユーザーのメニューでも、解除したら行を消すために使う。
    public func contains(_ relationship: Relationship) -> Bool? {
        switch self {
        case .mutes: relationship.muting
        case .blocks: relationship.blocking
        case .favouritedBy, .rebloggedBy, .emojiReactionedBy, .followers, .following, .listMembers, .endorsements: nil
        }
    }
}
