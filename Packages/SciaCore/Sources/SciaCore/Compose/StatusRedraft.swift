import Foundation

/// 削除して再投稿している自分の投稿。元の投稿は、再投稿を送るときに削除する。
/// 決まりはdocs/compose.mdの「自分の投稿を削除して再投稿する」にある。
public struct StatusRedraft: Sendable, Equatable {
    /// 再投稿している元の投稿。ブーストではなく、元の投稿そのもの。
    public let status: Status
    public internal(set) var deletion: Deletion

    public init(status: Status, deletion: Deletion = .pending) {
        self.status = status
        self.deletion = deletion
    }

    /// 元の投稿を削除したか。
    public enum Deletion: Sendable, Equatable {
        /// まだ削除していない。再投稿をやめても、元の投稿は残る。
        case pending
        /// 削除を送ったが、応答を受け取れず、届いたか分からない。再送するときは削除から再送する。
        case uncertain
        /// 削除した（ほかの端末で消してあったときを含む）。中身はもう下書きにしか残っていない。
        case done
    }

    /// 元の投稿がもうないかもしれない。再投稿をやめると中身を失うので、やめる前に確かめる。
    public var mayHaveDeleted: Bool {
        deletion != .pending
    }
}

/// 削除して再投稿する投稿を送るときに使うもの。
public struct ComposeRedraftService {
    /// 元の投稿を、添付を残して削除する。
    public var deleteStatus: (Status.ID) async throws -> Void
    /// 削除した投稿の添付が、新しい投稿に付けられるようになるまで待つ。サーバーのIDを受け取る。
    public var waitUntilReleased: (String) async throws -> MediaAttachment

    public init(
        deleteStatus: @escaping (Status.ID) async throws -> Void,
        waitUntilReleased: @escaping (String) async throws -> MediaAttachment
    ) {
        self.deleteStatus = deleteStatus
        self.waitUntilReleased = waitUntilReleased
    }

    /// `client`で送る口を組む。新しい投稿に付け直すので、添付は残して削除する。
    public init(client: @escaping @MainActor @Sendable () -> MastodonClient) {
        self.init(
            deleteStatus: { try await client().deleteStatus($0, deleteMedia: false) },
            waitUntilReleased: { try await client().waitUntilReleased($0) }
        )
    }

    /// 削除して再投稿しない画面とテストで使う。
    public static var unavailable: ComposeRedraftService {
        ComposeRedraftService(deleteStatus: { _ in throw CancellationError() }, waitUntilReleased: { _ in throw CancellationError() })
    }
}

extension StatusDraft {
    /// 自分の投稿を削除して再投稿する下書き。本文と注意書きは、HTMLの`content`ではなく、書いたときのソースから入れる。
    /// 添付は、元の投稿に付いたままの、アップロードの済んだ添付として並べる。元の投稿を削除してから、新しい投稿に付け直す。
    /// 投票は新しい投稿の投票になるので、締め切りは元の投票の長さにいちばん近い選択肢にする。
    /// サーバー独自の公開範囲の引き継ぎ方は`redraftedAudience(of:)`にある。
    public static func redraft(of status: Status, source: StatusSource, pollLimits: PollLimits = .mastodonDefault) -> StatusDraft {
        let attachments = status.mediaAttachments.map { attachment in
            DraftAttachment(state: .uploaded(attachment), description: attachment.description ?? "", isHeldByRedraftedStatus: true)
        }
        let audience = redraftedAudience(of: status)
        return StatusDraft(
            text: source.text,
            spoilerText: source.spoilerText,
            hasSpoiler: !source.spoilerText.isEmpty || (status.sensitive && !attachments.isEmpty),
            visibility: audience.visibility,
            destination: audience.destination,
            localOnly: status.localOnly,
            inReplyToID: status.inReplyToId,
            quotedStatusID: status.quote?.quotedStatusID,
            attachments: attachments,
            poll: status.poll.map { PollDraft(redrafting: $0, postedAt: status.createdAt, limits: pollLimits) },
            language: status.language,
            quotePolicy: status.quoteApproval?.policy
        )
    }
}

extension StatusDraft {
    /// 削除して再投稿するときの公開範囲と送り先（docs/custom-visibility.mdの「削除して再投稿」）。
    /// 送り先を引き継げないサークル投稿とリスト宛ての投稿は、送り先を未選択にし、選び直すまで送れなくする。
    static func redraftedAudience(of status: Status) -> (visibility: Status.Visibility, destination: AudienceDestination?) {
        guard case .custom(let custom) = status.visibility else { return (status.visibility, nil) }
        switch custom {
        case .limited:
            // 返信の範囲の投稿は、返信先を付けて`limited`を送れば、サーバーが返信先と同じ相手に届ける。
            if status.inReplyToId != nil, status.limitedScope == nil || status.limitedScope == .reply {
                return (status.visibility, nil)
            }
            if let scope = status.limitedScope {
                // kmyblue。相互フォローは`mutual`で、サークルは`circle`とサークルのIDで送る。投稿のデータにサークルのIDは入らない。
                // 自分限定は作り直す方法がないので、メンションのないメンションした相手のみにして、本人にだけ届ける。
                switch scope {
                case .mutual: return (.custom(.mutual), nil)
                case .personal: return (.direct, nil)
                case .circle, .reply, .unknown: return (.custom(.circle), AudienceDestination(kind: .circle))
                }
            }
            // Fedibird。相互フォローの投稿は、`circle_id`に自分のアカウントのIDが入る。
            switch status.circleID {
            case .id(let id) where id == status.account.id: return (.custom(.mutual), nil)
            case .id(let id): return (status.visibility, AudienceDestination(kind: .circle, id: id))
            case .unknown, nil: return (status.visibility, AudienceDestination(kind: .circle))
            }
        case .list:
            return (status.visibility, AudienceDestination(kind: .list, id: status.pleromaListID))
        case .publicUnlisted, .login, .mutual, .circle, .personal, .external, .unleakable, .local:
            return (status.visibility, nil)
        }
    }
}

extension PollDraft {
    /// 削除して再投稿する投稿の投票。選択肢、複数選べるか、締め切るまで票数を隠すかを戻す。
    /// 票数を隠すかはPoll entityが返さないので、締め切る前の投票で票数がnullかで見分ける（`Poll#show_totals_now?`）。
    /// 締め切った投票は見分けられないので、隠さないにする。
    /// 締め切りは、元の投票の長さ（投稿してから締め切りまで）にいちばん近い選択肢にする。締め切りが分からなければ1日にする。
    init(redrafting poll: Poll, postedAt: Date, limits: PollLimits) {
        let choices = Self.expiryChoices(within: limits)
        let fallback = choices.contains(86_400) ? 86_400 : choices.first ?? limits.expirationRange.lowerBound
        let expiresIn = poll.expiresAt.map { expiresAt in
            let duration = expiresAt.timeIntervalSince(postedAt)
            return choices.min { abs(Double($0) - duration) < abs(Double($1) - duration) } ?? fallback
        } ?? fallback
        self.init(
            options: Self.editingOptions(poll.options.map(\.title), maxOptions: limits.maxOptions),
            multiple: poll.multiple,
            hidesTotals: !poll.expired && poll.options.contains { $0.votesCount == nil },
            expiresIn: expiresIn
        )
    }
}
