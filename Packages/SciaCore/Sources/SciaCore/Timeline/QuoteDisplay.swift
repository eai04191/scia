/// 投稿内の引用をどのように表示するかを表す。仕様は`docs/quote.md`にある。
public enum QuoteDisplay: Equatable, Sendable {
    /// 引用元をカードとして表示する。
    case post(Status)
    /// 引用元を表示せず、表示できない理由を1行で表示する。
    case unavailable(Reason)
    /// ブロックまたはミュートしているユーザーの投稿。選択して開くまで内容を表示せず、理由を1行で表示する。
    case concealed(Reason, Status)
    /// 引用元がフィルターの「隠す」に一致した状態。外側の投稿は表示したまま、非表示にした旨を1行で表示する。
    case filtered

    /// 引用元を表示しない理由。
    public enum Reason: Equatable, Sendable {
        case pending
        /// 被引用者が引用を拒否したか、後から取り消した。
        case withdrawn
        case deleted
        case unauthorized
        case blockedAccount
        case blockedDomain
        case mutedAccount

        init(_ state: Quote.State) {
            self = switch state {
            case .pending: .pending
            case .rejected, .revoked: .withdrawn
            case .deleted: .deleted
            // 表示可能な`state`であっても引用元の投稿データが取得できていない場合は、閲覧不可として扱う。
            case .accepted, .unauthorized: .unauthorized
            case .blockedAccount: .blockedAccount
            case .blockedDomain: .blockedDomain
            case .mutedAccount: .mutedAccount
            }
        }
    }

    /// `status`の引用の表示方法。引用がなければnil。ブーストの場合はブーストされた投稿を渡す。
    /// - Parameters:
    ///   - isRevealed: ブロックまたはミュート対象ユーザーの引用元が選択して開かれたかどうか。
    ///   - verdict: 引用元投稿へのフィルター判定クロージャ。外側の投稿と同じタイムラインのコンテキストで判定する。
    public init?(quoting status: Status, isRevealed: Bool, verdict: (Status) -> FilterVerdict) {
        guard let quote = status.quote else { return nil }
        let reason = Reason(quote.state)
        guard let quoted = quote.quotedStatus else {
            self = .unavailable(reason)
            return
        }
        switch quote.state {
        case .accepted:
            break
        case .blockedAccount, .blockedDomain, .mutedAccount:
            guard isRevealed else {
                self = .concealed(reason, quoted)
                return
            }
        case .pending, .rejected, .revoked, .deleted, .unauthorized:
            // 投稿削除時のレスポンス等では、非表示の`state`でも引用元データが含まれることがあるため、`state`に従って表示しない。
            self = .unavailable(reason)
            return
        }
        self = verdict(quoted).isHidden ? .filtered : .post(quoted)
    }
}

/// カード内で引用元がさらに引用している投稿（ネストした引用）。カードは1段のみとし、引用していることを示す1行だけを表示する。
public enum NestedQuote: Equatable, Sendable {
    /// 選択するとこの投稿のスレッドを開く。
    case link(Status.ID)
    /// IDが取得できないため選択できず、表示できない理由を表示する。
    case unavailable(QuoteDisplay.Reason)

    /// 引用元投稿の`quote`（`ShallowQuote`）から生成する。引用がなければnil。
    /// IDが含まれるのは、`accepted`とブロック・ミュート系の`state`のみ。
    public init?(_ quote: Quote?) {
        guard let quote else { return nil }
        switch quote.state {
        case .accepted, .blockedAccount, .blockedDomain, .mutedAccount:
            if let id = quote.quotedStatusID {
                self = .link(id)
            } else {
                self = .unavailable(.unauthorized)
            }
        case .pending, .rejected, .revoked, .deleted, .unauthorized:
            self = .unavailable(QuoteDisplay.Reason(quote.state))
        }
    }
}

/// タイムライン上で、ブロックまたはミュート対象ユーザーの引用元のうち、選択して展開済みのものを管理する。
/// 引用元の親投稿IDで保持し、同じ投稿のブーストや通知行の表示も揃える（保持期間はアプリの起動中のみ）。
public struct QuoteReveals: Sendable, Equatable {
    private var revealed: Set<Status.ID> = []

    public init() {}

    /// ブーストの場合はブーストされた投稿で判定する。
    public func isRevealed(_ status: Status) -> Bool {
        revealed.contains(status.displayed.id)
    }

    public mutating func reveal(_ status: Status) {
        revealed.insert(status.displayed.id)
    }
}

/// 引用元投稿の取得後の変更（編集・削除イベント、および読み込み後のミュート・ブロック）を管理する。全タイムラインのカードに反映するため、セッション単位で1つ保持する。
/// タイムラインが保持する投稿内の引用元自体は書き換えず、カード描画時に適用する（ミュートやブロックを解除した際に元の引用元を復元できるようにするため）。
/// 保持期間はアプリの起動中のみ。
public struct QuoteSourceChanges: Sendable, Equatable {
    /// 編集イベントで受信した投稿。どの投稿が引用されているかはイベントから判別できないため、受信した編集をすべて保持する（編集イベントは少ないため破棄しない）。
    private var edited: [Status.ID: Status] = [:]
    private var deletedIDs: Set<Status.ID> = []
    /// 読み込み後にミュートまたはブロックしたアカウントと、その引用元を隠す`state`。nilは両方解除されたことを示す。
    /// 解除状態も保持するのは、ミュートやブロック中に読み込んだ引用ではサーバーが`state`を`muted_account`等として返すため。
    private var accountStates: [String: Quote.State?] = [:]

    public init() {}

    /// 投稿の編集が届いた。
    public mutating func edit(_ status: Status) {
        edited[status.id] = status
    }

    /// 投稿が削除された。
    public mutating func delete(_ id: Status.ID) {
        deletedIDs.insert(id)
        edited[id] = nil
    }

    /// アカウントをミュートまたはブロックした（`state`は`.mutedAccount`か`.blockedAccount`）、あるいは両方解除した（nil）ことを記録する。
    public mutating func setAccount(_ id: String, concealedAs state: Quote.State?) {
        accountStates[id] = .some(state)
    }

    /// 変更を適用した表示用の投稿を返す。ブーストの場合はブーストされた投稿を渡す。引用がなければそのまま返す。
    public func applying(to status: Status) -> Status {
        guard let quote = status.quote else { return status }
        return status.replacingQuote(applying(to: quote))
    }

    private func applying(to quote: Quote) -> Quote {
        guard let id = quote.quotedStatusID ?? quote.quotedStatus?.id else { return quote }
        if deletedIDs.contains(id) {
            return Quote(state: "deleted")
        }
        guard let quoted = quote.quotedStatus else { return quote }
        // 受信した編集より新しいバージョンを再読み込み済みであれば、再読み込みしたバージョンを使う（切断中の編集を取りこぼした古いイベントで新しいバージョンを上書きしないため）。
        var source = edited[id].flatMap { Self.isNewer($0, than: quoted) ? $0 : nil } ?? quoted
        // ネストした引用元はIDのみで届くため、削除状態だけを反映する。
        if let nested = source.quote, let nestedID = nested.quotedStatusID, deletedIDs.contains(nestedID) {
            source = source.replacingQuote(Quote(state: "deleted"))
        }
        switch (quote.state, accountStates[source.account.id]) {
        case (.accepted, .some(.some(let state))), (.mutedAccount, .some(.some(let state))), (.blockedAccount, .some(.some(let state))):
            return Quote(state: state.rawValue, quotedStatus: source)
        case (.mutedAccount, .some(nil)), (.blockedAccount, .some(nil)):
            return Quote(state: Quote.State.accepted.rawValue, quotedStatus: source)
        default:
            return Quote(state: quote.rawState, quotedStatus: source)
        }
    }

    /// `edited`が`other`より新しいバージョンかどうか。未編集の投稿はどの編集版よりも古いとみなす。
    private static func isNewer(_ edited: Status, than other: Status) -> Bool {
        guard let editedAt = edited.editedAt else { return false }
        guard let otherEditedAt = other.editedAt else { return true }
        return editedAt > otherEditedAt
    }
}
