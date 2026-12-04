import Foundation
import os
import SciaCore

/// 「別のアカウントで」のハッシュタグメニュー用に、別アカウントでのフォロー、ミュート、プロフィールでの紹介状態の取得と変更を行う。仕様はdocs/other-accounts.mdにある。
/// 現在のアカウントと同様に、対象アカウントのハッシュタグ状態をキャッシュしてメニューを構成し、開くたびに再読み込みする。
/// 現在のアカウントのハッシュタグ・タブ・投稿欄の補完・プロフィールには影響を与えない。失敗時は現在セッションの再ログインバナーにつなげず、エラーとして通知する。
@MainActor
final class OtherAccountHashtags {
    private let client: MastodonClient
    private let tasks: TaskScope
    private let now: () -> Date
    private let followed: LatestValueCache<[Hashtag]>
    private let featured: LatestValueCache<[FeaturedTag]>
    private let filters: ServerFilterCache
    private let logger = SciaLog.logger(category: "otherAccountHashtags")

    /// 完了と失敗を通知するコールバック。文言の先頭には対象アカウント情報を含めない。
    /// 状態はウィンドウをまたいで共有するが、結果は操作したウィンドウに出すので、操作ごとに渡す。
    struct Report {
        var done: @MainActor (String) -> Void
        var failure: @MainActor (String, any Error) -> Void
    }

    /// - Parameter tasks: リクエストを実行する対象アカウントのタスクスコープ。ログアウト時にキャッシュの通信と一緒にキャンセルされる。
    init(client: MastodonClient, tasks: TaskScope, now: @escaping () -> Date = AppDependencies.now) {
        self.client = client
        self.tasks = tasks
        self.now = now
        let followed = LatestValueCache<[Hashtag]>(label: "otherAccountFollowedTags") { try await client.followedTags() }
        let featured = LatestValueCache<[FeaturedTag]>(label: "otherAccountFeaturedTags") { try await client.featuredTags() }
        let filters = ServerFilterCache(label: "otherAccountFilters") { try await client.filters() }
        self.followed = followed
        self.featured = featured
        self.filters = filters
        tasks.onClose { [weak followed, weak featured, weak filters] in
            followed?.close()
            featured?.close()
            filters?.close()
        }
    }

    /// 完了と失敗を`report`へ通知するアクション群を返す。
    func actions(report: Report) -> HashtagMenuActions {
        let followed = followed
        let featured = featured
        let filters = filters
        let now = now
        return HashtagMenuActions(
            mute: HashtagMuteActions(
                known: { name in filters.value.map { HashtagMute.find(name, in: $0, now: now()) != nil } },
                // 未取得の場合は開いたメニューがこの再読み込み完了を待つため、`.action`として送信する。
                refresh: { filters.refresh(purpose: .action) },
                load: { name in HashtagMute.find(name, in: try await filters.latest(), now: now()) != nil },
                mute: { [weak self] name, duration in self?.mute(name, duration: duration, report: report) },
                unmute: { [weak self] name in self?.unmute(name, report: report) }
            ),
            follow: HashtagToggleActions(
                known: { name in followed.value.map { $0.contains(named: name) } },
                refresh: { followed.refresh(purpose: .action) },
                load: { name in try await followed.latest().contains(named: name) },
                turnOn: { [weak self] name in self?.follow(name, report: report) },
                turnOff: { [weak self] name in self?.unfollow(name, report: report) }
            ),
            feature: HashtagToggleActions(
                known: { name in featured.value.map { $0.first(named: name) != nil } },
                refresh: { featured.refresh(purpose: .action) },
                load: { name in try await featured.latest().first(named: name) != nil },
                turnOn: { [weak self] name in self?.feature(name, report: report) },
                turnOff: { [weak self] name in self?.unfeature(name, report: report) }
            )
        )
    }

    private func follow(_ name: String, report: Report) {
        send(key: "follow:\(name)", done: HashtagChangeTexts.followed(name), failure: HashtagChangeTexts.followFailure, reloading: followed, report: report) { client in
            try await client.followTag(name)
        }
    }

    private func unfollow(_ name: String, report: Report) {
        send(key: "follow:\(name)", done: HashtagChangeTexts.unfollowed(name), failure: HashtagChangeTexts.unfollowFailure, reloading: followed, report: report) { client in
            try await client.unfollowTag(name)
        }
    }

    private func feature(_ name: String, report: Report) {
        send(key: "feature:\(name)", done: HashtagChangeTexts.featured(name), failure: HashtagChangeTexts.featureFailure, reloading: featured, report: report) { client in
            _ = try await client.featureTag(name)
        }
    }

    /// 解除対象のIDは解除時に再読み込みした結果から特定する。現在のアカウントと同様、別端末で再追加されたタグを古いIDで誤削除しないため。
    private func unfeature(_ name: String, report: Report) {
        let featured = featured
        send(key: "feature:\(name)", done: HashtagChangeTexts.unfeatured(name), failure: HashtagChangeTexts.featureFailure, reloading: featured, report: report) { client in
            featured.reload(purpose: .action)
            if let tag = try await featured.latest().first(named: name) {
                try await client.unfeatureTag(tag.id)
            }
        }
    }

    private func mute(_ name: String, duration: Duration?, report: Report) {
        send(key: "mute:\(name)", done: HashtagChangeTexts.muted(name), failure: HashtagChangeTexts.muteFailure, reloading: filters, report: report) { client in
            try await HashtagMute.mute(name, duration: duration, client: client)
        }
    }

    /// 解除対象のフィルター条件は解除時に再読み込みして特定する。現在のアカウントと同様、他所で追加された条件まで消さないため。
    private func unmute(_ name: String, report: Report) {
        let filters = filters
        let now = now
        send(key: "mute:\(name)", done: HashtagChangeTexts.unmuted(name), failure: HashtagChangeTexts.muteFailure, reloading: filters, report: report) { client in
            filters.reload(purpose: .action)
            if let muted = HashtagMute.find(name, in: try await filters.latest(), now: now()) {
                try await muted.unmute(client: client)
            }
        }
    }

    /// 送信完了前にメニューを開き直して再選択されても、同じリクエストを重複送信しない。成功・失敗にかかわらずキャッシュしているハッシュタグを再読み込みする。
    /// 失敗した場合でも、レスポンスが届かなかっただけでサーバー側では変更が反映されていることがあるため。
    private func send<Value>(key: String, done: String, failure: String, reloading cache: LatestValueCache<Value>, report: Report, _ operation: @escaping @MainActor (MastodonClient) async throws -> Void) {
        let client = client
        tasks.run(key: key, .skippingWhileRunning, .action) { [weak self] in
            do {
                try await operation(client)
                cache.reload(purpose: .action)
                report.done(done)
            } catch {
                cache.reload(purpose: .action)
                self?.logger.error("other account hashtag change failed: \(SciaLog.describe(error), privacy: .public)")
                report.failure(failure, error)
            }
        }
    }
}
