/// ウィンドウのアカウントで、自分の投稿を引用できる人を変え、自分の投稿への引用を取り消す。決まりはdocs/quote.mdの「投稿したあとに変える」と「引用を取り消す」にある。
/// サーバーが受け付けたら、セッションが持つどの一覧にも結果を当てる（`SessionStatuses.updateStatus(_:_:)`）。
@MainActor
final class QuoteControl {
    private let client: MastodonClient
    private let statuses: SessionStatuses
    /// 引用できる人の変更の応答を待っている投稿。
    private var changing: Set<Status.ID> = []
    /// 引用の取り消しの応答を待っている、引用した側の投稿。
    private var revoking: Set<Status.ID> = []

    init(client: MastodonClient, statuses: SessionStatuses) {
        self.client = client
        self.statuses = statuses
    }

    /// 引用できる人を変える。ブーストを渡せば、ブーストされた投稿を変える。変えられなければ、一覧に触れずに投げる。
    /// - Returns: 送ったか。同じ投稿の前の変更の応答を待っていれば、送らずにfalseを返す。
    func setPolicy(_ policy: QuotePolicy, of status: Status) async throws -> Bool {
        let id = status.displayed.id
        guard changing.insert(id).inserted else { return false }
        defer { changing.remove(id) }
        let updated = try await client.setQuotePolicy(policy, of: id)
        statuses.updateStatus(id) { $0.adoptingQuoteApproval(of: updated) }
        return true
    }

    /// `quoting`の投稿による、自分の投稿への引用を取り消す。ブーストを渡せば、ブーストされた投稿の引用を取り消す。
    /// 取り消せたら、その投稿の引用を取り消した状態にし、引用元の引用の数を1つ減らす。取り消せなければ、一覧に触れずに投げる。
    /// - Returns: 送ったか。引用元が分からない投稿と、同じ取り消しの応答を待っているときは、送らずにfalseを返す。
    func revoke(_ quoting: Status) async throws -> Bool {
        let shown = quoting.displayed
        guard let quotedID = shown.quote?.quotedStatusID, revoking.insert(shown.id).inserted else { return false }
        defer { revoking.remove(shown.id) }
        let revoked = try await client.revokeQuote(of: quotedID, by: shown.id)
        // 応答に引用がなければ、取り消した状態をクライアント側で作る。行を取り消す前のまま残さないため。
        let quote = revoked.quote ?? Quote(state: Quote.State.revoked.rawValue)
        statuses.updateStatus(shown.id) { $0.replacingQuote(quote) }
        statuses.quoteWasRevoked(by: shown.id)
        statuses.updateStatus(quotedID) { $0.adjustingQuotesCount(by: -1) }
        return true
    }
}
