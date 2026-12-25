import Foundation
import os

/// 自分のハッシュタグの状態の変更。`AccountHashtags.send(_:to:)`で送る。
public enum HashtagChange: Hashable, Sendable {
    case follow
    case unfollow
    /// 自分のプロフィールの注目のハッシュタグに載せる。
    case feature
    /// 自分のプロフィールの注目のハッシュタグから外す。
    case unfeature
    /// ミュートする。nilなら解除するまで続ける。
    case mute(Duration?)
    case unmute

    /// 変える状態。
    enum Subject {
        case follow, feature, mute
    }

    var subject: Subject {
        switch self {
        case .follow, .unfollow: .follow
        case .feature, .unfeature: .feature
        case .mute, .unmute: .mute
        }
    }
}

/// アカウント1つ分の、ハッシュタグの状態（フォローしているもの、自分のプロフィールで紹介しているもの、ミュートに使うフィルター）と、それを変える手順。
/// 決まりはdocs/menus.mdの「ハッシュタグのメニュー」にある。
///
/// 状態は最後に読めたものをキャッシュし、メニューをその場で組むのに使う。変えたら、済んでも失敗しても再読み込みする。応答が届かなかっただけで、サーバーでは変わっていることがあるため。
@MainActor
public final class AccountHashtags {
    private let client: MastodonClient
    private let tasks: TaskScope
    private let closedReason: any Error
    private let now: () -> Date
    private let followed: LatestValueCache<[Hashtag]>
    private let featured: LatestValueCache<[FeaturedTag]>
    private let filters: ServerFilterCache
    private let logger = SciaLog.logger(category: "hashtags")

    /// - Parameters:
    ///   - tasks: 変更を送る処理の所有者。閉じたら、走っている変更と再読み込みを止め、以後は何も送らない。
    ///   - closedReason: 閉じたあとに変えようとしたときの失敗の理由。
    init(client: MastodonClient, tasks: TaskScope, closedReason: any Error, now: @escaping () -> Date = SystemTime.now) {
        self.client = client
        self.tasks = tasks
        self.closedReason = closedReason
        self.now = now
        let followed = LatestValueCache<[Hashtag]>(label: "followedTags") { try await client.followedTags() }
        let featured = LatestValueCache<[FeaturedTag]>(label: "featuredTags") { try await client.featuredTags() }
        let filters = ServerFilterCache(label: "filters") { try await client.filters() }
        self.followed = followed
        self.featured = featured
        self.filters = filters
        tasks.onClose { [weak followed, weak featured, weak filters] in
            followed?.close()
            featured?.close()
            filters?.close()
        }
    }

    /// `name`（`#`を除いた名前）のハッシュタグを変え、結果を待つ。待っている側の`Task`が止まっても、送り始めた変更は最後まで送る。
    /// - Returns: 送ったか。同じハッシュタグの同じ状態を変えた結果を待っている間は、送らずにfalseを返す。メニューを開き直して選択し直したときに、二重に載せようとしてサーバーに断られることなどがあるため。
    public func send(_ change: HashtagChange, to name: String) async throws -> Bool {
        guard !tasks.isClosed else { throw closedReason }
        logger.info("hashtag change: \(String(describing: change), privacy: .public)")
        let outcome = Outcome(closedReason)
        let sending = tasks.run(key: "\(change.subject):\(name)", .skippingWhileRunning, .action) { [self] in
            outcome.result = await Result { try await self.apply(change, to: name) }
            reload(change.subject)
        }
        guard let sending else { return false }
        await sending.value
        do {
            try outcome.result.get()
        } catch {
            logger.error("hashtag change failed: \(SciaLog.describe(error), privacy: .public)")
            throw tasks.isClosed ? closedReason : error
        }
        return true
    }

    /// 送った結果。送り始める前に止まったら、閉じた理由のままになる。
    private final class Outcome {
        var result: Result<Void, any Error>

        init(_ closedReason: any Error) {
            result = .failure(closedReason)
        }
    }

    private func apply(_ change: HashtagChange, to name: String) async throws {
        switch change {
        case .follow:
            try await client.followTag(name)
        case .unfollow:
            try await client.unfollowTag(name)
        case .feature:
            _ = try await client.featureTag(name)
        case .unfeature:
            // 外すIDは、再読み込みした注目のハッシュタグで決める。別の端末やwebで外して載せ直したタグを、メニューを組んだときの古いIDで外さないため。もう載っていなければ、外れているとする。
            featured.reload(purpose: .action)
            if let tag = try await featured.latest().first(named: name) {
                try await client.unfeatureTag(tag.id)
            }
        case .mute(let duration):
            try await HashtagMute.mute(name, duration: duration, client: client)
        case .unmute:
            // 消す条件は、再読み込みしたフィルターで決める。メニューを組んだあとに別の端末やwebで同じフィルターに足した条件まで、フィルターごと消さないため。もうミュートしていなければ、何も消さない。
            filters.reload(purpose: .action)
            if let muted = HashtagMute.find(name, in: try await filters.latest(), now: now()) {
                try await muted.unmute(client: client)
            }
        }
    }

    private func reload(_ subject: HashtagChange.Subject) {
        switch subject {
        case .follow: followed.reload(purpose: .action)
        case .feature: featured.reload(purpose: .action)
        case .mute: filters.reload(purpose: .action)
        }
    }

    /// ハッシュタグのメニューに渡す、今の状態の読み方と変え方。状態はキャッシュしたもので決め、メニューを開くたびに再読み込みして、次に開いたときから使う。
    /// - Parameters:
    ///   - addToCompose: 投稿欄にハッシュタグを入れる。nilなら「投稿欄に追加」を出さない。
    ///   - change: 項目が選択された。`send(_:to:)`で送り、済んだことと失敗を知らせる。
    public func menuActions(addToCompose: (@MainActor (String) -> Void)? = nil, change: @escaping @MainActor (HashtagChange, String) -> Void) -> HashtagMenuActions {
        let followed = followed
        let featured = featured
        let filters = filters
        let now = now
        // まだ読めていなければ、開いたメニューがこの再読み込みを待つので、操作として送る。
        return HashtagMenuActions(
            mute: HashtagMuteActions(
                known: { name in filters.value.map { HashtagMute.find(name, in: $0, now: now()) != nil } },
                refresh: { filters.refresh(purpose: .action) },
                load: { name in HashtagMute.find(name, in: try await filters.latest(), now: now()) != nil },
                mute: { name, duration in change(.mute(duration), name) },
                unmute: { name in change(.unmute, name) }
            ),
            follow: HashtagToggleActions(
                known: { name in followed.value.map { $0.contains(named: name) } },
                refresh: { followed.refresh(purpose: .action) },
                load: { name in try await followed.latest().contains(named: name) },
                turnOn: { name in change(.follow, name) },
                turnOff: { name in change(.unfollow, name) }
            ),
            feature: HashtagToggleActions(
                known: { name in featured.value.map { $0.first(named: name) != nil } },
                refresh: { featured.refresh(purpose: .action) },
                load: { name in try await featured.latest().first(named: name) != nil },
                turnOn: { name in change(.feature, name) },
                turnOff: { name in change(.unfeature, name) }
            ),
            addToCompose: addToCompose
        )
    }
}
