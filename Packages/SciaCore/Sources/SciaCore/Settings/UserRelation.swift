import Foundation

/// ユーザーのメニューの、相手との関係で中身が変わる項目（フォロー、フォローの設定、プロフィールで紹介、メモ、ミュート、ブロック、ドメインのブロック）。決まりはdocs/menus.mdの「ユーザーのメニュー」にある。
extension UserMenuItem {
    public var isRelation: Bool {
        switch self {
        case .follow, .showReblogs, .notify, .endorse, .note, .mute, .block, .blockDomain, .report: true
        case .profile, .mention, .copyHandle, .copyUsername, .copyServer, .copyLink, .share, .openInBrowser, .openInDefaultBrowser, .openInAppSafari, .addToList, .autoTranslation, .editDisplay, .otherAccounts, .customize: false
        }
    }
}

/// 関係の項目を組むときの相手。
public struct UserRelation: Sendable {
    public let accountID: String
    public let acct: String
    public let relationship: Relationship

    public init(accountID: String, acct: String, relationship: Relationship) {
        self.accountID = accountID
        self.acct = acct
        self.relationship = relationship
    }
}

/// 関係の項目で選んだ変更。`AccountRelationships.send(_:to:)`で送る。
public enum UserRelationChange: Hashable, Sendable {
    case follow
    case unfollow
    case cancelFollowRequest
    case showReblogs(Bool)
    case notify(Bool)
    /// 自分のプロフィールで紹介するか。
    case endorse(Bool)
    /// nilなら解除するまで続ける。
    case mute(Duration?)
    case unmute
    case block
    case unblock
    /// 相手のサーバーのドメインをブロックする。値はドメイン。
    case blockDomain(String)
    case unblockDomain(String)

    public static func blockDomainTitle(_ domain: String) -> String {
        String(localized: "\(domain)をブロック", bundle: .module, comment: "ユーザーのメニューの、ドメインをブロックする項目の名前。")
    }

    public static func unblockDomainTitle(_ domain: String) -> String {
        String(localized: "\(domain)のブロックを解除", bundle: .module, comment: "ユーザーのメニューの、ドメインのブロックを解除する項目の名前。")
    }

    /// ミュートの期間の選択肢。Mastodonのwebと同じ並び。
    public static let muteDurations: [(title: String, duration: Duration?)] = [
        (String(localized: "無期限", bundle: .module), nil),
        (String(localized: "5分", bundle: .module), .seconds(5 * 60)),
        (String(localized: "30分", bundle: .module), .seconds(30 * 60)),
        (String(localized: "1時間", bundle: .module), .seconds(60 * 60)),
        (String(localized: "6時間", bundle: .module), .seconds(6 * 60 * 60)),
        (String(localized: "1日", bundle: .module), .seconds(24 * 60 * 60)),
        (String(localized: "3日", bundle: .module), .seconds(3 * 24 * 60 * 60)),
        (String(localized: "7日", bundle: .module), .seconds(7 * 24 * 60 * 60)),
    ]
}

extension UserRelationChange {
    /// ドメインのブロックを変えるなら、そのドメイン。
    public var domain: String? {
        switch self {
        case .blockDomain(let domain), .unblockDomain(let domain): domain
        case .follow, .unfollow, .cancelFollowRequest, .showReblogs, .notify, .endorse, .mute, .unmute, .block, .unblock: nil
        }
    }

    /// フォローそのものを変える。フォロワー数が変わるため、開いているプロフィールのアカウントを再読み込みする。
    public var changesFollow: Bool {
        switch self {
        // Mastodonはドメインをブロックすると、APIのドキュメントと違い、そのドメインの人への自分のフォローも外す（`AfterBlockDomainFromAccountService#remove_follows!`）。
        case .follow, .unfollow, .cancelFollowRequest, .block, .blockDomain: true
        case .showReblogs, .notify, .endorse, .mute, .unmute, .unblock, .unblockDomain: false
        }
    }

    /// 自分がプロフィールで紹介している人が変わりうる。サーバーは、フォローが外れた人の紹介も消す。
    /// - Parameter wasEndorsed: 変える前に、相手を紹介していたか。分からなければnil。
    func changesEndorsements(wasEndorsed: Bool?) -> Bool {
        switch self {
        case .endorse, .blockDomain: true
        case .unfollow, .block: wasEndorsed != false
        case .follow, .cancelFollowRequest, .showReblogs, .notify, .mute, .unmute, .unblock, .unblockDomain: false
        }
    }

    /// 相手の投稿や通知を一覧に並べるかが変わる。ドメインのブロックでは、ホームと通知のタイムラインから除かない（docs/moderation-lists.md）。
    var changesHidden: Bool {
        switch self {
        case .mute, .unmute, .block, .unblock: true
        case .follow, .unfollow, .cancelFollowRequest, .showReblogs, .notify, .endorse, .blockDomain, .unblockDomain: false
        }
    }

    /// 変えるもの。同じものを変える変更は、最後に選んだものが勝つ。
    enum Subject {
        case follow, showReblogs, notify, endorse, mute, block, domain
    }

    var subject: Subject {
        switch self {
        case .follow, .unfollow, .cancelFollowRequest: .follow
        case .showReblogs: .showReblogs
        case .notify: .notify
        case .endorse: .endorse
        case .mute, .unmute: .mute
        case .block, .unblock: .block
        case .blockDomain, .unblockDomain: .domain
        }
    }

    /// サーバーが受け付けたときのチップの文言。
    /// - Parameter relationship: 変わったあとの関係。ドメインのブロックを変えたあとに読めなかったときはnil。
    func doneTitle(_ relationship: Relationship?) -> String {
        switch self {
        case .follow: relationship?.requested == true ? String(localized: "フォローをリクエストしました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。") : String(localized: "フォローしました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .unfollow: String(localized: "フォローを外しました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .cancelFollowRequest: String(localized: "リクエストを取り消しました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .showReblogs(let shows): shows ? String(localized: "ブーストを表示します", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。") : String(localized: "ブーストを表示しません", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .notify(let notifies): notifies ? String(localized: "投稿を通知します", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。") : String(localized: "投稿を通知しません", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .endorse(let endorses): endorses ? String(localized: "プロフィールで紹介しました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。") : String(localized: "プロフィールから外しました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .mute: String(localized: "ミュートしました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .unmute: String(localized: "ミュートを解除しました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .block: String(localized: "ブロックしました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .unblock: String(localized: "ブロックを解除しました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .blockDomain(let domain): String(localized: "\(domain)をブロックしました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        case .unblockDomain(let domain): String(localized: "\(domain)のブロックを解除しました", bundle: .module, comment: "送れたときのチップ。メニューを閉じると変わったことが見えないため知らせる。承認制アカウントのフォローは、リクエストになったことを伝える。")
        }
    }

    public var failureTitle: String {
        switch self {
        case .follow, .unfollow, .cancelFollowRequest: String(localized: "フォローを変更できませんでした", bundle: .module)
        case .showReblogs, .notify: String(localized: "フォローの設定を変更できませんでした", bundle: .module)
        case .endorse: String(localized: "プロフィールでの紹介を変更できませんでした", bundle: .module)
        case .mute, .unmute: String(localized: "ミュートを変更できませんでした", bundle: .module)
        case .block, .unblock: String(localized: "ブロックを変更できませんでした", bundle: .module)
        case .blockDomain, .unblockDomain: String(localized: "ドメインのブロックを変更できませんでした", bundle: .module)
        }
    }
}

/// ユーザーのメニューの相手のIDと`acct`。
public struct UserIdentity: Sendable {
    public let id: String
    public let acct: String

    public init(id: String, acct: String) {
        self.id = id
        self.acct = acct
    }
}

/// メニューを1回開く間、相手を1度だけ探し、相手との関係を1度だけ読む。項目ごとに探したり読んだりしないよう、同じユーザーの項目で分け合う。
/// 関係をキャッシュしていない相手にだけ使う。キャッシュしている相手は、`UserMenuActions.knownRelation`の関係でその場で組む。
@MainActor
public final class UserRelationLoad {
    private let resolve: @MainActor () async throws -> UserIdentity
    private let load: @MainActor (UserIdentity) async throws -> UserRelation?
    private var identityTask: Task<UserIdentity, any Error>?
    private var relationTask: Task<UserRelation?, any Error>?

    public init(resolve: @escaping @MainActor () async throws -> UserIdentity, load: @escaping @MainActor (UserIdentity) async throws -> UserRelation?) {
        self.resolve = resolve
        self.load = load
    }

    /// 相手のIDと`acct`。リンクのメンションのように、プロフィールのURLから探す相手もある。
    public var identity: UserIdentity {
        get async throws {
            let task = identityTask ?? Task { try await resolve() }
            identityTask = task
            return try await task.value
        }
    }

    /// 相手との関係。自分との関係も読む。
    public var value: UserRelation? {
        get async throws {
            let task = relationTask ?? Task { try await load(try await identity) }
            relationTask = task
            return try await task.value
        }
    }
}

/// 関係の項目を組むときに、ローカルで分かっている相手との関係。
public enum KnownRelation: Sendable {
    /// 自分。関係の項目のうちメモだけを出す。自分との関係をキャッシュしていなければnil。
    case myself(UserRelation?)
    case relation(UserRelation)
}

/// 読めなかったことを知らせる項目。項目ごとに同じ失敗の行が並ばないよう、失敗の種類ごとに1か所にだけ出す。
public struct RelationFailureSlots: Equatable, Sendable {
    /// 相手は分かって、関係だけ読めなかったときに知らせる項目。最初に出る、関係で中身が変わる項目。
    public let relation: UserMenuItem?
    /// 相手を探せなかったときに知らせる項目。最初に出る、相手を探すのを待つ項目。
    public let resolve: UserMenuItem?

    public init(relation: UserMenuItem?, resolve: UserMenuItem?) {
        self.relation = relation
        self.resolve = resolve
    }
}

extension MenuLayout<UserMenuItem>.Groups {
    /// 読めなかったことを知らせる項目。
    /// - Parameter waitsForReport: 通報も、相手を探すのを待って出す。相手のIDが分かっていれば、通報は待たずに出すので、知らせる場所にしない。
    public func relationFailureSlots(waitsForReport: Bool) -> RelationFailureSlots {
        let items = (main + more).flatMap(\.items)
        let relation = items.first(where: \.dependsOnRelationship)
        return RelationFailureSlots(relation: relation, resolve: waitsForReport ? items.first { $0.dependsOnRelationship || $0 == .report } : relation)
    }
}
