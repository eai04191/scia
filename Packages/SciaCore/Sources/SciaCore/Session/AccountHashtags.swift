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
/// ウィンドウのアカウントは`AccountSession.hashtags`、「別のアカウントで」と、投稿欄でほかのアカウントとして書くときは`SignedInAccount.hashtags`を使う。
/// 状態は最後に読めたものをキャッシュし、メニューをその場で組むのに使う。変更を送ったら、済んでも失敗しても再読み込みする。応答が届かなかっただけで、サーバーでは変わっていることがあるため。
///
/// 同じアカウントのものが、ウィンドウの数と「別のアカウントで」の分だけある。注目のハッシュタグを変えたことだけは、`SignedInAccounts`を通して、そのすべてに伝わる。このとき再読み込みするのは変えたものだけで、ほかは同じ結果を受け取る。
@MainActor
public final class AccountHashtags {
    /// 起きたこと。
    enum Event {
        /// サーバーが、`send(_:to:)`で送った変更を受け付けた。
        case changed(HashtagChange, String)
        /// フォローしているハッシュタグを再読み込みできた。前と同じでも届く。
        case followedLoaded([Hashtag])
        /// 自分の注目のハッシュタグを再読み込みできた。前と同じでも届く。
        case featuredLoaded([FeaturedTag])
        /// 自分の注目のハッシュタグを、このアプリのどこかで変えた。ほかのウィンドウ、「別のアカウントで」、プロフィールの編集で変えたときも届く。再読み込みは始めてあり、読めたら`featuredLoaded`が届く。
        case featuredChanged
    }

    private struct Listener {
        weak var owner: AnyObject?
        let receive: @MainActor (Event) -> Void
    }

    private let client: MastodonClient
    private let tasks: TaskScope
    private let closedReason: any Error
    /// ミュートしたハッシュタグの投稿を除く一覧。
    private let statuses: SessionStatuses?
    private let clock: any Clock<Duration>
    private let now: () -> Date
    private let followed: LatestValueCache<[Hashtag]>
    private let featured: LatestValueCache<[FeaturedTag]>
    private let filters: ServerFilterCache
    private var listeners: [Listener] = []
    /// 同じアカウントの、ほかのもの。`SignedInAccounts.connect(_:of:)`が入れる。
    var others: @MainActor () -> [AccountHashtags] = { [] }
    private let logger = SciaLog.logger(category: "hashtags")

    /// - Parameters:
    ///   - tasks: 変更を送る処理の所有者。閉じたら、走っている変更と再読み込みを止め、以後は何も送らない。
    ///   - closedReason: 閉じたあとに変えようとしたときの失敗の理由。
    ///   - statuses: ミュートしたハッシュタグの投稿を除く一覧。「別のアカウントで」では、今のアカウントの一覧を変えないのでnil。
    ///   - clock: 期限を付けたミュートが切れるのを待つ時計。
    init(
        client: MastodonClient,
        tasks: TaskScope,
        closedReason: any Error,
        statuses: SessionStatuses? = nil,
        clock: any Clock<Duration> = SystemTime.clock,
        now: @escaping () -> Date = SystemTime.now
    ) {
        self.client = client
        self.tasks = tasks
        self.closedReason = closedReason
        self.statuses = statuses
        self.clock = clock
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
        followed.onLoad = { [weak self] in self?.notify(.followedLoaded($0)) }
        featured.onLoad = { [weak self] in self?.notify(.featuredLoaded($0)) }
    }

    /// 起きたことを受け取る。`owner`が解放されたら呼ばれなくなる。
    func addListener(owner: AnyObject, _ receive: @escaping @MainActor (Event) -> Void) {
        listeners.removeAll { $0.owner == nil }
        listeners.append(Listener(owner: owner, receive: receive))
    }

    private func notify(_ event: Event) {
        for listener in listeners where listener.owner != nil {
            listener.receive(event)
        }
    }

    /// `name`（`#`を除いた名前）のハッシュタグを変え、結果を待つ。待っている側の`Task`が止まっても、送り始めた変更は最後まで送る。
    /// ウィンドウのアカウントでミュートしたら、タイムラインと通知の一覧から、そのハッシュタグの付いた投稿を除く。
    /// - Returns: 送ったか。同じハッシュタグの同じ状態を変えた結果を待っている間は、送らずにfalseを返す。メニューを開き直して選択し直したときに、二重に載せようとしてサーバーに断られることなどがあるため。
    public func send(_ change: HashtagChange, to name: String) async throws -> Bool {
        let sending = try tasks.startSending(key: "\(change.subject):\(name)", closedReason: closedReason) { [self] in
            logger.info("hashtag change: \(String(describing: change), privacy: .public)")
            do {
                try await apply(change, to: name)
            } catch {
                logger.error("hashtag change failed: \(SciaLog.describe(error), privacy: .public)")
                throw error
            }
            didApply(change, to: name)
        }
        guard let sending else { return false }
        try await sending.value()
        return true
    }

    private func apply(_ change: HashtagChange, to name: String) async throws {
        switch change {
        case .follow:
            try await sendThenReload(.follow) { try await client.followTag(name) }
        case .unfollow:
            try await sendThenReload(.follow) { try await client.unfollowTag(name) }
        case .feature:
            try await sendThenReload(.feature) { _ = try await client.featureTag(name) }
        case .unfeature:
            try await sendThenReload(.feature) {
                // 外すIDは、再読み込みした注目のハッシュタグで決める。別の端末やwebで外して載せ直したタグを、メニューを組んだときの古いIDで外さないため。もう載っていなければ、外れているとする。
                featured.reload(purpose: .action)
                if let tag = try await featured.latest().first(named: name) {
                    try await client.unfeatureTag(tag.id)
                }
            }
        case .mute(let duration):
            try await sendThenReload(.mute) { try await HashtagMute.mute(name, duration: duration, client: client) }
        case .unmute:
            // 消す条件は、再読み込みしたフィルターで決める。メニューを組んだあとに別の端末やwebで同じフィルターに足した条件まで、フィルターごと消さないため。
            // もうミュートしていないか、フィルターを読めなければ、何も送っていないので、続けてもう一度は読まない。
            filters.reload(purpose: .action)
            guard let muted = HashtagMute.find(name, in: try await filters.latest(), now: now()) else { return }
            try await sendThenReload(.mute) { try await muted.unmute(client: client) }
        }
    }

    private func sendThenReload(_ subject: HashtagChange.Subject, _ request: @MainActor () async throws -> Void) async throws {
        defer { reload(subject) }
        try await request()
    }

    private func didApply(_ change: HashtagChange, to name: String) {
        switch change {
        case .follow, .unfollow:
            break
        case .feature, .unfeature:
            announceFeaturedChange()
        case .mute(let duration):
            statuses?.setTag(name, excluded: true)
            if let duration {
                includeAfterMuteExpires(name, duration: duration)
            }
        case .unmute:
            statuses?.setTag(name, excluded: false)
        }
        notify(.changed(change, name))
    }

    private func reload(_ subject: HashtagChange.Subject) {
        switch subject {
        case .follow: followed.reload(purpose: .action)
        case .feature: featured.reload(purpose: .action)
        case .mute: filters.reload(purpose: .action)
        }
    }

    /// 期限を付けたミュートが切れたら、フィルターを再読み込みし、もうミュートしていなければ、一覧にまた足すようにする。ユーザーのミュートと同じく、期限から1分おいて読む。
    private func includeAfterMuteExpires(_ name: String, duration: Duration) {
        guard let statuses else { return }
        // またミュートしたら、前の期限を待つのをやめる。
        tasks.run(key: "muteExpiry:\(name)", .replacing, .display) { [weak self, clock] in
            do {
                try await clock.sleep(for: duration + .seconds(60))
                guard let self else { return }
                // 次に開くメニューでも、ミュートが明けたことが分かるようにする。
                filters.reload(purpose: .display)
                guard HashtagMute.find(name, in: try await filters.latest(), now: now()) == nil else { return }
                statuses.setTag(name, excluded: false)
            } catch is CancellationError {
                // セッションを止めたか、またミュートした。
            } catch {
                self?.logger.error("filters reload after hashtag mute expired failed: \(SciaLog.describe(error), privacy: .public)")
            }
        }
    }

    /// 自分の注目のハッシュタグを、`send(_:to:)`を通さずに変えたあとに、`ProfileEditor`が呼ぶ。
    func featuredDidChange() {
        reload(.feature)
        announceFeaturedChange()
    }

    /// 自分の注目のハッシュタグを変え、再読み込みを始めたあとに呼ぶ。
    /// 同じアカウントのほかのウィンドウと「別のアカウントで」にも伝え、始めた再読み込みの結果を渡す。外したタグが、投稿欄の補完に残らないようにするため。
    private func announceFeaturedChange() {
        notify(.featuredChanged)
        for hashtags in others() {
            hashtags.featured.reload(from: featured, purpose: .action)
            hashtags.notify(.featuredChanged)
        }
    }

    /// 自分のフィルターを、フィルターの画面のように、`send(_:to:)`を通さずに変えたあとに呼ぶ。メニューに出すミュートの状態を合わせる。
    public func filtersDidChange() {
        reload(.mute)
    }

    /// フォローしているハッシュタグを、呼び出し側が名乗った目的で再読み込みして返す。読んでいる間にほかで再読み込みを始めたら、いちばん新しいものを返す。
    func reloadFollowed() async throws -> [Hashtag] {
        followed.reload(purpose: try RequestPurpose.declared())
        return try await followed.latest()
    }

    /// 投稿欄の補完に出す、自分の注目のハッシュタグ。呼ぶたびに再読み込みする。
    func featuredForCompletion() async throws -> [FeaturedTag] {
        featured.refresh(purpose: .display)
        return try await featured.latest()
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
