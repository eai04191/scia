public import Foundation

/// お気に入り、ブースト、ブックマーク、会話のミュート、プロフィールへの固定、絵文字のリアクションを付け外しする。サーバーの結果を待たずに表示へ反映し、失敗したら戻す。
@MainActor
public final class StatusInteractions {
    public enum Action: Hashable, Sendable {
        case favourite
        case reblog
        case bookmark
        /// 選択した投稿の会話をミュートする。サーバーは会話全体をミュートするが、投稿は会話のIDを持たないため、同じ会話のほかの投稿の`muted`は古いまま残る。
        /// 残った投稿でもう一度ミュートを選んでも、サーバーではミュートしたままで、その投稿の表示が正しくなるだけなので、会話のほかの投稿は再読み込みしない。
        case muteConversation
        case pin
        /// その絵文字の自分のリアクション。Fedibirdの拡張で、決まりはdocs/emoji-reaction.mdにある。
        case emojiReaction(ReactionEmoji)

        var isFavouriteOrEmojiReaction: Bool {
            switch self {
            case .favourite, .emojiReaction: true
            case .reblog, .bookmark, .muteConversation, .pin: false
            }
        }
    }

    /// サーバーが成功の応答を返したのに、リアクションを付けなかった。Fedibirdは、その投稿にまだ付いていないほかのサーバーのカスタム絵文字では、付けずに投稿を返す。
    public struct EmojiReactionNotApplied: LocalizedError, Equatable {
        public init() {}

        public var errorDescription: String? {
            String(localized: "サーバーがこの絵文字でのリアクションを受け付けませんでした。ほかのサーバーのカスタム絵文字は、その投稿にすでに付いているものだけを使えます。", bundle: .module)
        }
    }

    /// ほかのサーバーのカスタム絵文字ではリアクションできないサーバーで、その絵文字を付けようとした。
    /// Firefish系のサーバーは、ログインしているサーバーにない絵文字を既定の絵文字に置き換えて付けるので、送らずに止める。
    public struct RemoteEmojiReactionUnavailable: LocalizedError {
        public init() {}

        public var errorDescription: String? {
            String(localized: "このサーバーでは、ほかのサーバーのカスタム絵文字でリアクションできません。", bundle: .module)
        }
    }

    /// APIを呼び出すクロージャ群。テストでは差し替える。
    public struct Operations: Sendable {
        public var favourite: @Sendable (Status.ID) async throws -> Status
        public var unfavourite: @Sendable (Status.ID) async throws -> Status
        public var reblog: @Sendable (Status.ID, ReblogVisibility) async throws -> Status
        public var unreblog: @Sendable (Status.ID) async throws -> Status
        public var bookmark: @Sendable (Status.ID) async throws -> Status
        public var unbookmark: @Sendable (Status.ID) async throws -> Status
        public var muteConversation: @Sendable (Status.ID) async throws -> Status
        public var unmuteConversation: @Sendable (Status.ID) async throws -> Status
        public var pin: @Sendable (Status.ID) async throws -> Status
        public var unpin: @Sendable (Status.ID) async throws -> Status
        public var addEmojiReaction: @Sendable (Status.ID, ReactionEmoji, EmojiReactionStyle) async throws -> Status
        public var removeEmojiReaction: @Sendable (Status.ID, ReactionEmoji, EmojiReactionStyle) async throws -> Status

        public init(
            favourite: @escaping @Sendable (Status.ID) async throws -> Status,
            unfavourite: @escaping @Sendable (Status.ID) async throws -> Status,
            reblog: @escaping @Sendable (Status.ID, ReblogVisibility) async throws -> Status,
            unreblog: @escaping @Sendable (Status.ID) async throws -> Status,
            bookmark: @escaping @Sendable (Status.ID) async throws -> Status,
            unbookmark: @escaping @Sendable (Status.ID) async throws -> Status,
            muteConversation: @escaping @Sendable (Status.ID) async throws -> Status,
            unmuteConversation: @escaping @Sendable (Status.ID) async throws -> Status,
            pin: @escaping @Sendable (Status.ID) async throws -> Status,
            unpin: @escaping @Sendable (Status.ID) async throws -> Status,
            // 既定値は、絵文字のリアクションを使わないテストのためのもの。アプリは`init(client:)`で両方を渡す。
            addEmojiReaction: @escaping @Sendable (Status.ID, ReactionEmoji, EmojiReactionStyle) async throws -> Status = { _, _, _ in preconditionFailure("絵文字リアクションのハンドラーが渡されていません") },
            removeEmojiReaction: @escaping @Sendable (Status.ID, ReactionEmoji, EmojiReactionStyle) async throws -> Status = { _, _, _ in preconditionFailure("絵文字リアクションのハンドラーが渡されていません") }
        ) {
            self.favourite = favourite
            self.unfavourite = unfavourite
            self.reblog = reblog
            self.unreblog = unreblog
            self.bookmark = bookmark
            self.unbookmark = unbookmark
            self.muteConversation = muteConversation
            self.unmuteConversation = unmuteConversation
            self.pin = pin
            self.unpin = unpin
            self.addEmojiReaction = addEmojiReaction
            self.removeEmojiReaction = removeEmojiReaction
        }

        public init(client: MastodonClient) {
            self.init(
                favourite: { try await client.favourite($0) },
                unfavourite: { try await client.unfavourite($0) },
                reblog: { try await client.reblog($0, visibility: $1) },
                unreblog: { try await client.unreblog($0) },
                bookmark: { try await client.bookmark($0) },
                unbookmark: { try await client.unbookmark($0) },
                muteConversation: { try await client.muteConversation($0) },
                unmuteConversation: { try await client.unmuteConversation($0) },
                pin: { try await client.pin($0) },
                unpin: { try await client.unpin($0) },
                addEmojiReaction: { try await client.addEmojiReaction($0, emoji: $1, style: $2) },
                removeEmojiReaction: { try await client.removeEmojiReaction($0, emoji: $1, style: $2) }
            )
        }
    }

    /// 投稿のIDと変換を受け取り、表示しているすべてのタイムラインで、その投稿とそれをブーストした投稿を変える。
    public typealias Update = @MainActor (Status.ID, (Status) -> Status) -> Void

    private let operations: Operations
    private let update: Update
    /// サーバーの絵文字リアクションAPIの形式。サーバーの機能を取得できたときに設定する。リアクションは取得後しか表示しないため、付け外し時には設定済み。
    public var emojiReactionStyle = EmojiReactionStyle.fedibird
    /// 結果を待っている操作。同じ投稿への同じ操作を重ねて送らない。
    private(set) var inFlight: Set<Key> = []

    struct Key: Hashable, Sendable {
        let statusID: Status.ID
        let action: Action
    }

    /// サーバーが操作を受け付けたとき。操作と、結果を反映した投稿（ブーストなら元の投稿）を渡す。
    /// ブックマークやお気に入りのタイムラインに付けた投稿を入れるのと、自分のプロフィールの固定した投稿を再読み込みするのに使う。失敗して戻したときは呼ばない。
    /// 同じ投稿へのほかの操作の結果を待っている間に選択した操作の状態も、渡す投稿に含める。
    var onSettle: (@MainActor (Action, Status) -> Void)?
    /// 結果を待っている操作がある投稿の最新状態。あとから選択した操作には、先に選択した操作の見込みの状態が入っているため、選択したときの投稿で置き換え、受け付けた結果と戻した状態を重ねる。
    /// `onSettle`に、先に選択した操作の開始時点の古い状態を渡さないため。
    private var latest: [Status.ID: Status] = [:]
    /// 結果を待っている間に、ストリーミングでサーバーの数が届いた絵文字のリアクション。届いた数は選択した結果をローカルで増減した分を含まないので、
    /// 失敗したときは数を変えずに、自分がしたかだけを戻す。サーバーのお知らせのリアクションの`countIncludesChange`と同じ考え方。
    private var streamedReactions: Set<Key> = []
    /// サーバーが受け付けた、投稿ごとの最後のブーストの状態。まとめてブーストで、選んだときの投稿より新しい状態を知るために使う。
    private var settledReblogs: [Status.ID: Bool] = [:]

    init(operations: Operations, update: @escaping Update) {
        self.operations = operations
        self.update = update
    }

    /// ウィンドウのアカウントとしての付け外し。変わった投稿と、サーバーが受け付けたことは、`session.statuses`から開いている一覧に伝わる。
    public convenience init(session: AccountSession) {
        let statuses = session.statuses
        self.init(operations: Operations(client: session.client)) { id, transform in
            statuses.updateStatus(id, transform)
        }
        onSettle = { action, status in
            statuses.statusDidSettle(action, status)
        }
    }

    /// `status`（ブーストなら元の投稿）の状態を反転する。同じ操作の結果を待っている間は何もせずfalseを返す。
    /// 失敗したら表示を戻してから投げる。
    /// - Parameter reblogVisibility: ブーストするときの公開範囲。ほかの操作と、ブーストを取り消すときは使わない。
    @discardableResult
    func toggle(_ action: Action, on status: Status, reblogVisibility: ReblogVisibility = .accountDefault) async throws -> Bool {
        try await set(action, to: !Self.isOn(action, in: status.displayed), on: status, reblogVisibility: reblogVisibility)
    }

    /// `status`（ブーストなら元の投稿）の状態を`turningOn`にする。今の状態によらず、その向きの操作を送る。同じ操作の結果を待っている間は何もせずfalseを返す。
    /// まとめてブーストで、取り消してから付け直すのに使う。失敗したら表示を戻してから投げる。
    /// - Parameter reblogVisibility: ブーストするときの公開範囲。ほかの操作と、ブーストを取り消すときは使わない。
    @discardableResult
    func set(_ action: Action, to turningOn: Bool, on status: Status, reblogVisibility: ReblogVisibility = .accountDefault) async throws -> Bool {
        let target = status.displayed
        let key = Key(statusID: target.id, action: action)
        // 結果を応答から丸ごと取り込むサーバーでは、その投稿のお気に入りかリアクションの結果を待っている間は、ほかのお気に入りとリアクションを送らない。
        // 並べて送ると、応答が前後したときに、先に送った操作の古い一覧で、あとから成功した操作の結果を消すため。
        if emojiReactionStyle.settlesFromResponse, action.isFavouriteOrEmojiReaction,
           inFlight.contains(where: { $0.statusID == target.id && $0.action.isFavouriteOrEmojiReaction }) {
            return false
        }
        guard !inFlight.contains(key) else { return false }
        if case .emojiReaction(let emoji) = action, turningOn, emojiReactionStyle.refusesRemoteEmojis, emoji.isRemote {
            throw RemoteEmojiReactionUnavailable()
        }
        inFlight.insert(key)
        defer {
            inFlight.remove(key)
            streamedReactions.remove(key)
            if !inFlight.contains(where: { $0.statusID == target.id }) {
                latest[target.id] = nil
            }
        }

        let wasOn = Self.isOn(action, in: target)
        latest[target.id] = Self.setting(action, turningOn, on: target)
        update(target.id) { Self.setting(action, turningOn, on: $0) }
        do {
            let result = try await call(action, turningOn, target.id, reblogVisibility: reblogVisibility)
            // 形式は応答が返った時点のものを使う。お気に入りはサーバーの機能を取得する前にも選択できるため。
            let style = emojiReactionStyle
            // 結果を応答から丸ごと取り込むサーバーでは、付けた絵文字が返った一覧になくても失敗にしない。Sharkeyなどは、付けられない絵文字を既定の絵文字に置き換えて付ける。
            if case .emojiReaction(let emoji) = action, turningOn, !style.settlesFromResponse, !result.displayed.hasEmojiReaction(emoji) {
                throw EmojiReactionNotApplied()
            }
            // 投稿全体を置き換えると、待っている間に届いた編集や、並行して成功した別の操作を古い内容で戻すため、この操作の結果だけを反映する。
            update(target.id) { Self.adopting(action, of: result, on: $0, style: style) }
            let settled = Self.adopting(action, of: result, on: latest[target.id] ?? target, style: style)
            latest[target.id] = settled
            if action == .reblog { settledReblogs[target.id] = settled.reblogged }
            onSettle?(action, settled)
            // リアクションでお気に入りの状態も変わるサーバー（Sharkeyなど）があるので、お気に入りのタイムラインにも伝える。
            if case .emojiReaction = action, style.settlesFromResponse {
                onSettle?(.favourite, settled)
            }
        } catch {
            let revert: (Status) -> Status = if case .emojiReaction(let emoji) = action, streamedReactions.contains(key) {
                { $0.settingEmojiReactionMe(emoji, wasOn) }
            } else {
                { Self.setting(action, wasOn, on: $0) }
            }
            update(target.id, revert)
            latest[target.id] = latest[target.id].map(revert)
            throw error
        }
        return true
    }

    /// ストリーミングで届いた絵文字のリアクションの数を、表示しているすべてのタイムラインに反映する。
    /// 自分がしたかは、リアクションした人に`myAccountID`があるかで決める。その絵文字の結果を待っている間は、選択した状態を残す。
    public func apply(_ reactionUpdate: EmojiReactionUpdate, myAccountID: Account.ID) {
        let key = Key(statusID: reactionUpdate.statusID, action: .emojiReaction(reactionUpdate.emoji))
        let pending = inFlight.contains(key)
        if pending {
            streamedReactions.insert(key)
        }
        let reported = reactionUpdate.accountIDs.contains(myAccountID)
        update(reactionUpdate.statusID) { status in
            let me = pending ? status.displayed.hasEmojiReaction(reactionUpdate.emoji) : reported
            return status.applyingEmojiReactionUpdate(reactionUpdate, me: me)
        }
    }

    /// `status`（ブーストなら元の投稿）がブースト済みかもしれないか。結果を待っている操作の見込み、受け付けた結果、渡した投稿のどれかがブースト済みならtrue。
    /// 迷ったときにブースト済みとみなすのは、まとめてブーストで、ブーストしていない投稿を取り消しても何も起きないが、
    /// ブースト済みの投稿を取り消さずにブーストすると、前のブーストが返って選んだ順に並ばないため。
    func mayBeReblogged(_ status: Status) -> Bool {
        let target = status.displayed
        return latest[target.id]?.reblogged ?? (settledReblogs[target.id] == true || target.reblogged)
    }

    static func isOn(_ action: Action, in status: Status) -> Bool {
        switch action {
        case .favourite: status.favourited
        case .reblog: status.reblogged
        case .bookmark: status.bookmarked
        case .muteConversation: status.muted
        case .pin: status.pinned
        case .emojiReaction(let emoji): status.hasEmojiReaction(emoji)
        }
    }

    private static func setting(_ action: Action, _ isOn: Bool, on status: Status) -> Status {
        switch action {
        case .favourite: status.settingFavourited(isOn)
        case .reblog: status.settingReblogged(isOn)
        case .bookmark: status.settingBookmarked(isOn)
        case .muteConversation: status.settingMuted(isOn)
        case .pin: status.settingPinned(isOn)
        case .emojiReaction(let emoji): status.settingEmojiReaction(emoji, isOn)
        }
    }

    private static func adopting(_ action: Action, of result: Status, on status: Status, style: EmojiReactionStyle) -> Status {
        if style.settlesFromResponse, action.isFavouriteOrEmojiReaction {
            return status.adoptingFavouriteAndEmojiReactions(of: result.displayed)
        }
        return switch action {
        case .favourite: status.adoptingFavourite(of: result)
        case .reblog: status.adoptingReblog(of: result)
        case .bookmark: status.adoptingBookmark(of: result)
        case .muteConversation: status.settingMuted(result.muted)
        case .pin: status.settingPinned(result.pinned)
        case .emojiReaction(let emoji): status.adoptingEmojiReaction(emoji, of: result.displayed)
        }
    }

    private func call(_ action: Action, _ turningOn: Bool, _ id: Status.ID, reblogVisibility: ReblogVisibility) async throws -> Status {
        switch (action, turningOn) {
        case (.favourite, true): try await operations.favourite(id)
        case (.favourite, false): try await operations.unfavourite(id)
        case (.reblog, true): try await operations.reblog(id, reblogVisibility)
        case (.reblog, false): try await operations.unreblog(id)
        case (.bookmark, true): try await operations.bookmark(id)
        case (.bookmark, false): try await operations.unbookmark(id)
        case (.muteConversation, true): try await operations.muteConversation(id)
        case (.muteConversation, false): try await operations.unmuteConversation(id)
        case (.pin, true): try await operations.pin(id)
        case (.pin, false): try await operations.unpin(id)
        case (.emojiReaction(let emoji), true): try await operations.addEmojiReaction(id, emoji, emojiReactionStyle)
        case (.emojiReaction(let emoji), false): try await operations.removeEmojiReaction(id, emoji, emojiReactionStyle)
        }
    }
}
