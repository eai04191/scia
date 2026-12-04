import Foundation
import Testing
@testable import SciaCore

/// 投稿内の引用を`state`とフィルターに従ってどう表示するかを検証する。仕様は`docs/quote.md`を参照。
struct QuoteDisplayTests {
    private let bob = Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: URL(string: "https://example.social/a.png"))

    private func status(_ id: String, content: String = "<p>本文</p>", quote: Quote? = nil, filtered: [FilterResult] = [], editedAt: Date? = nil, reblog: Status? = nil) -> Status {
        Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: bob, content: content, spoilerText: "", url: nil, quote: quote, filtered: filtered, editedAt: editedAt, reblog: reblog)
    }

    private func display(_ status: Status, isRevealed: Bool = false, verdict: (Status) -> FilterVerdict = { _ in .none }) -> QuoteDisplay? {
        QuoteDisplay(quoting: status, isRevealed: isRevealed, verdict: verdict)
    }

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    /// 引用元は`Quote`で投稿ごと届き、引用元の中の引用は`ShallowQuote`でIDだけが届く。
    @Test func decodesQuotedStatusAndShallowQuote() throws {
        let status = try MastodonDecoder.make().decode(Status.self, from: try fixture("status_with_quote"))
        let quote = try #require(status.quote)
        let quoted = try #require(quote.quotedStatus)

        #expect(quote.state == .accepted)
        #expect(quoted.id == "200")
        #expect(quote.quotedStatusID == "200")
        #expect(quoted.quote?.state == .accepted)
        #expect(quoted.quote?.quotedStatus == nil)
        #expect(quoted.quote?.quotedStatusID == "150")
    }

    /// Fedibirdは、`quote`に引用元の投稿そのものを入れ、`state`を持たない。引用元の中の引用は、`quote_id`だけが届く。
    @Test func decodesFedibirdQuote() throws {
        let status = try MastodonDecoder.make().decode(Status.self, from: try fixture("fedibird_status_with_quote"))
        let quote = try #require(status.quote)
        let quoted = try #require(quote.quotedStatus)

        #expect(quote.state == .accepted)
        #expect(quoted.id == "200")
        #expect(display(status) == .post(quoted))
        #expect(NestedQuote(quoted.quote) == .link("150"))
    }

    /// Pleromaは引用元を`quote`ではなく`pleroma.quote`に入れ、`state`を持たない。引用元の中の引用は、`pleroma.quote_id`だけが届く。
    @Test func decodesPleromaQuote() throws {
        let status = try MastodonDecoder.make().decode(Status.self, from: try fixture("pleroma_status_with_quote"))
        let quote = try #require(status.quote)
        let quoted = try #require(quote.quotedStatus)

        #expect(quote.state == .accepted)
        #expect(quoted.id == "BD2E0QJFTRVY3bPfg8")
        #expect(display(status) == .post(quoted))
        #expect(NestedQuote(quoted.quote) == .link("BD2DzgahSE8QGPDxUe"))
        #expect(RichText.status(status).plainText == "引用した本文")
    }

    /// Fedibirdの`quote_muted`は、引用元のアカウントをミュートまたはブロックしていることを表す。選択して開くまで隠す。
    @Test func concealsFedibirdQuoteOfMutedAccount() throws {
        var json = try #require(JSONSerialization.jsonObject(with: try fixture("fedibird_status_with_quote")) as? [String: Any])
        var quoted = try #require(json["quote"] as? [String: Any])
        quoted["quote_muted"] = true
        json["quote"] = quoted
        let status = try MastodonDecoder.make().decode(Status.self, from: JSONSerialization.data(withJSONObject: json))

        #expect(display(status) == .concealed(.mutedAccount, try #require(status.quote?.quotedStatus)))
    }

    /// FedibirdとMisskeyは、引用元へのリンクを本文末尾に`span`で付加する。内側のリンクが含む`span`で閉じタグを取り違えない。
    @Test func dropsQuoteInlineSpanFromQuotingStatus() throws {
        let status = try MastodonDecoder.make().decode(Status.self, from: try fixture("fedibird_status_with_quote"))

        #expect(RichText.status(status).plainText == "引用した本文")
    }

    /// Fedibirdが本文に付加する参照ページへのリンクは、参照先が引用元の1件だけのときに除去する。ほかの参照もある場合は、参照一覧への導線として残す。
    @Test func dropsReferenceLinkOnlyWhenQuoteIsTheOnlyReference() throws {
        let content = #"<p>本文<br><br><span class="quote-inline">RE: <a href="https://example.social/@bob/10">example.social/@bob/10</a></span><span class="reference-link-inline"> <a href="https://example.social/@bob/1/references">[参照]</a></span></p>"#
        let quote = Quote(state: "accepted", quotedStatus: status("10"))
        func text(referenceIDs: [String], quote: Quote?) -> String {
            RichText.status(Status(id: "1", createdAt: Date(timeIntervalSince1970: 0), account: bob, content: content, spoilerText: "", url: nil, quote: quote, referenceIDs: referenceIDs)).plainText
        }

        #expect(text(referenceIDs: ["10"], quote: quote) == "本文")
        #expect(text(referenceIDs: ["10", "11"], quote: quote) == "本文\n\n [参照]")
        #expect(text(referenceIDs: ["11"], quote: nil).hasSuffix("[参照]"))
    }

    /// 参照のIDは投稿をencodeしてdecodeしても保持される。欠落すると、除去したリンクがdecode後に表示されてしまう。
    @Test func referenceIDsSurviveReencoding() throws {
        let status = try MastodonDecoder.make().decode(Status.self, from: try fixture("fedibird_status_with_quote"))
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        let restored = try MastodonDecoder.make().decode(Status.self, from: encoder.encode(status))

        #expect(restored.referenceIDs == ["200"])
        #expect(RichText.status(restored).plainText == "引用した本文")
    }

    /// 同じ本文でも、参照が増えてリンクを残すようになった場合は、翻訳をやり直す。
    @Test func translationIsRedoneWhenOmissionsChange() {
        let content = #"<p>本文<span class="reference-link-inline"> <a href="https://example.social/@bob/1/references">[参照]</a></span></p>"#
        let quote = Quote(state: "accepted", quotedStatus: status("10"))
        func source(_ referenceIDs: [String]) -> TranslationSource {
            TranslationSource(Status(id: "1", createdAt: Date(timeIntervalSince1970: 0), account: bob, content: content, spoilerText: "", url: nil, quote: quote, referenceIDs: referenceIDs))
        }

        #expect(source(["10"]).signature != source(["10", "11"]).signature)
        #expect(source(["10"]).signature == source(["10"]).signature)
    }

    /// `span`のあとに続く本文は残す。
    @Test func keepsTextAfterQuoteInlineSpan() {
        let content = #"<p>前<span class="quote-inline"><br/>RE: <a href="https://example.social/@bob/1"><span class="invisible">https://</span><span>example.social/@bob/1</span></a></span> 後</p>"#

        #expect(RichText.status(status("1", content: content, quote: Quote(state: "accepted", quotedStatus: status("10")))).plainText == "前 後")
        #expect(RichText.status(status("1", content: content)).plainText.contains("RE: "))
    }

    /// 引用のある投稿では、サーバーが互換性のために付加する`RE: <リンク>`の段落を本文から除く。
    @Test func dropsQuoteInlineFromQuotingStatus() throws {
        let status = try MastodonDecoder.make().decode(Status.self, from: try fixture("status_with_quote"))

        #expect(RichText.status(status).plainText == "引用した本文")
    }

    /// 引用のない投稿では同じクラスの段落も投稿者の本文として残す。
    @Test func keepsQuoteInlineWithoutQuote() {
        let content = #"<p class="quote-inline">RE: <a href="https://example.social/@bob/1">example.social/@bob/1</a></p><p>本文</p>"#

        #expect(RichText.status(status("1", content: content)).plainText.hasPrefix("RE: "))
    }

    /// 表示できない`state`でも、`quote`があれば除去する。引用カードの代わりに、表示できない理由を1行で表示するため。
    @Test func dropsQuoteInlineWhenQuoteIsUnavailable() {
        let content = #"<p class="quote-inline">RE: <a href="https://example.social/@bob/1">example.social/@bob/1</a></p><p>本文</p>"#

        #expect(RichText.status(status("1", content: content, quote: Quote(state: "pending"))).plainText == "本文")
    }

    @Test func showsAcceptedQuote() {
        let quoted = status("10")

        #expect(display(status("1", quote: Quote(state: "accepted", quotedStatus: quoted))) == .post(quoted))
        #expect(display(status("1")) == nil)
    }

    /// 未知の`state`は、仕様に従って`unauthorized`として扱う。
    @Test func unavailableStatesShowReason() {
        #expect(display(status("1", quote: Quote(state: "pending"))) == .unavailable(.pending))
        #expect(display(status("1", quote: Quote(state: "rejected"))) == .unavailable(.withdrawn))
        #expect(display(status("1", quote: Quote(state: "revoked"))) == .unavailable(.withdrawn))
        #expect(display(status("1", quote: Quote(state: "deleted"))) == .unavailable(.deleted))
        #expect(display(status("1", quote: Quote(state: "unauthorized"))) == .unavailable(.unauthorized))
        #expect(display(status("1", quote: Quote(state: "a_future_state"))) == .unavailable(.unauthorized))
    }

    /// 表示可能な`state`なのに引用元が取得できなかったときは、閲覧不可として表示する。
    @Test func acceptedWithoutQuotedStatusIsUnauthorized() {
        #expect(display(status("1", quote: Quote(state: "accepted"))) == .unavailable(.unauthorized))
    }

    /// 投稿削除のレスポンスなどでは、表示できない`state`でも引用元が含まれることがある。`state`に従って表示しない。
    @Test func unavailableStateIgnoresQuotedStatus() {
        #expect(display(status("1", quote: Quote(state: "revoked", quotedStatus: status("10")))) == .unavailable(.withdrawn))
    }

    /// ブロックまたはミュートしているアカウントの引用元は、選択して開くまで非表示にする。
    @Test func blockedAndMutedAreConcealedUntilRevealed() {
        let quoted = status("10")

        #expect(display(status("1", quote: Quote(state: "blocked_account", quotedStatus: quoted))) == .concealed(.blockedAccount, quoted))
        #expect(display(status("1", quote: Quote(state: "blocked_domain", quotedStatus: quoted))) == .concealed(.blockedDomain, quoted))
        #expect(display(status("1", quote: Quote(state: "muted_account", quotedStatus: quoted))) == .concealed(.mutedAccount, quoted))
        #expect(display(status("1", quote: Quote(state: "muted_account", quotedStatus: quoted)), isRevealed: true) == .post(quoted))
    }

    /// 引用元がフィルターの「隠す」に一致したら、外側の投稿は出したまま、隠したことを示す。
    @Test func hiddenByFilterShowsFilteredLine() {
        let quoted = status("10")
        let hidden = FilterVerdict(isHidden: true, warningTitles: [], mediaTitles: [], ownMatchTitles: [])

        #expect(display(status("1", quote: Quote(state: "accepted", quotedStatus: quoted))) { $0.id == "10" ? hidden : .none } == .filtered)
    }

    /// フィルターの判定には、外側の投稿ではなく引用元の投稿を渡す。
    @Test func filterVerdictIsForQuotedStatus() {
        let hide = FilterResult(filter: FilterResult.Filter(id: "f", title: "隠す", context: [.home], filterAction: .hide), keywordMatches: ["x"])
        let quoted = status("10", filtered: [hide])
        let filtering = StatusFiltering(context: .home, myAccountID: "1")

        #expect(display(status("1", quote: Quote(state: "accepted", quotedStatus: quoted))) { filtering.verdict(for: $0) } == .filtered)
    }

    /// 引用カードは1階層のみとし、引用元の中の引用はIDが取得できる場合のみ選択可能な1行として表示する。
    @Test func nestedQuoteLinksOnlyWithID() {
        #expect(NestedQuote(Quote(state: "accepted", quotedStatusID: "5")) == .link("5"))
        #expect(NestedQuote(Quote(state: "muted_account", quotedStatusID: "5")) == .link("5"))
        #expect(NestedQuote(Quote(state: "accepted")) == .unavailable(.unauthorized))
        #expect(NestedQuote(Quote(state: "pending")) == .unavailable(.pending))
        #expect(NestedQuote(Quote(state: "deleted")) == .unavailable(.deleted))
        #expect(NestedQuote(nil) == nil)
    }

    /// 開いた状態は引用した投稿（元投稿）単位で保持し、そのブースト行でも同じ状態にする。
    @Test func revealsApplyToBoostsOfSameStatus() {
        let original = status("1")
        var reveals = QuoteReveals()
        reveals.reveal(original)

        #expect(reveals.isRevealed(status("2", reblog: original)))
        #expect(!reveals.isRevealed(status("3")))
    }

    /// 引用元が編集された場合は、カード内の引用元を新しい内容に差し替える。
    @Test func sourceChangesApplyEdits() {
        var changes = QuoteSourceChanges()
        let status = status("1", quote: Quote(state: "accepted", quotedStatus: status("10", content: "<p>前</p>")))
        changes.edit(self.status("10", content: "<p>後</p>", editedAt: Date(timeIntervalSince1970: 10)))

        #expect(changes.applying(to: status).quote?.quotedStatus?.content == "<p>後</p>")
        #expect(changes.applying(to: self.status("2")).quote == nil)
    }

    /// 引用元が削除された場合は、削除済みの表示（1行）に切り替える。引用元の中の引用が削除された場合も、ネストした1行を削除済みの表示にする。
    @Test func sourceChangesApplyDeletes() {
        var changes = QuoteSourceChanges()
        let nested = status("10", quote: Quote(state: "accepted", quotedStatusID: "5"))
        changes.delete("5")
        #expect(NestedQuote(changes.applying(to: status("1", quote: Quote(state: "accepted", quotedStatus: nested))).quote?.quotedStatus?.quote) == .unavailable(.deleted))

        changes.delete("10")
        let applied = changes.applying(to: status("1", quote: Quote(state: "accepted", quotedStatus: nested)))
        #expect(display(applied) == .unavailable(.deleted))
    }

    /// 読み込み後にミュートまたはブロックしたアカウントの引用元は、選択して開くまで非表示にし、解除したら元に戻す。
    @Test func sourceChangesConcealMutedAccountsUntilUnmuted() {
        var changes = QuoteSourceChanges()
        let quoted = status("10")
        let quoting = status("1", quote: Quote(state: "accepted", quotedStatus: quoted))

        changes.setAccount(bob.id, concealedAs: .mutedAccount)
        #expect(display(changes.applying(to: quoting)) == .concealed(.mutedAccount, quoted))
        #expect(display(changes.applying(to: quoting), isRevealed: true) == .post(quoted))
        changes.setAccount(bob.id, concealedAs: .blockedAccount)
        #expect(display(changes.applying(to: quoting)) == .concealed(.blockedAccount, quoted))

        changes.setAccount(bob.id, concealedAs: nil)
        #expect(display(changes.applying(to: quoting)) == .post(quoted))
    }

    /// 受信した編集イベントより新しいバージョンを再読み込みした引用元は、再読み込みしたバージョンのまま表示する。
    @Test func sourceChangesKeepNewerFetchedVersion() {
        var changes = QuoteSourceChanges()
        changes.edit(status("10", content: "<p>1回目の編集</p>", editedAt: Date(timeIntervalSince1970: 10)))
        let refetched = status("10", content: "<p>2回目の編集</p>", editedAt: Date(timeIntervalSince1970: 20))

        #expect(changes.applying(to: status("1", quote: Quote(state: "accepted", quotedStatus: refetched))).quote?.quotedStatus?.content == "<p>2回目の編集</p>")
    }

    /// ミュートしている間に読んだ引用は、サーバーが`muted_account`で返す。解除したら、その引用も出す。
    @Test func sourceChangesRevealServerConcealedQuoteAfterUnmuting() {
        var changes = QuoteSourceChanges()
        let quoted = status("10")
        let quoting = status("1", quote: Quote(state: "muted_account", quotedStatus: quoted))
        #expect(display(changes.applying(to: quoting)) == .concealed(.mutedAccount, quoted))

        changes.setAccount(bob.id, concealedAs: .blockedAccount)
        #expect(display(changes.applying(to: quoting)) == .concealed(.blockedAccount, quoted))
        changes.setAccount(bob.id, concealedAs: nil)
        #expect(display(changes.applying(to: quoting)) == .post(quoted))
    }
}
