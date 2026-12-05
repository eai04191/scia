import Foundation
@testable import SciaCore
import SciaTesting
import Testing

/// 共有された文やクラッシュの報告のように、渡された下書きを投稿欄に入れる。決まりはdocs/compose.mdの「下書きを入れる」にある。
@MainActor
struct ComposeDraftInsertionTests {
    private func makeModel() -> ComposeModel {
        let model = ComposeModel(tasks: TaskScope(), myAccountID: "1") { _ in }
        model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil, defaultLanguage: "ja")
        return model
    }

    private let report = StatusDraft(text: "@dev\n\n報告", visibility: .direct)

    private func choices(_ decision: ConfirmationDecision<DraftInsertionChoice>) -> [DraftInsertionChoice?]? {
        guard case .confirm(let confirmation) = decision else { return nil }
        return confirmation.buttons.map(\.choice)
    }

    /// 空の下書きに入れると、渡した下書きのとおりになる。どの項目も落とさない。
    @Test func emptyDraftTakesEveryItem() throws {
        let incoming = StatusDraft(
            text: "本文",
            spoilerText: "注意",
            hasSpoiler: true,
            visibility: .private,
            inReplyToID: "10",
            poll: PollDraft(options: ["a", "b"]),
            scheduledAt: Date(timeIntervalSince1970: 1_800_000_000),
            language: "en",
            quotePolicy: .nobody
        )
        let base = StatusDraft(language: "ja", quotePolicy: .public)
        let merged = try StatusDraft(appending: incoming, to: base, prefersIncoming: true)
        #expect(merged == StatusDraft(
            text: incoming.text, spoilerText: incoming.spoilerText, hasSpoiler: incoming.hasSpoiler, visibility: incoming.visibility,
            inReplyToID: incoming.inReplyToID, quotedStatusID: incoming.quotedStatusID, attachments: incoming.attachments, poll: incoming.poll,
            idempotencyKey: base.idempotencyKey, editing: nil, scheduledAt: incoming.scheduledAt, language: incoming.language, quotePolicy: incoming.quotePolicy
        ))
    }

    /// 空の状態なら、聞かずに入れる。
    @Test func insertsWithoutAskingIntoEmptyDraft() {
        let model = makeModel()
        #expect(Confirmation.inserting(report, into: model) == .proceed)
        #expect(model.insert(report, replacing: false))
        #expect(model.text == report.text)
        #expect(model.visibility == .direct)
    }

    /// 前の報告を送らずに次の報告を入れるときも、書きかけとして聞き、捨てて入れ直せる。
    @Test func secondReportReplacesFirstAfterAsking() {
        let model = makeModel()
        model.insert(report, replacing: false)
        let second = StatusDraft(text: "@dev\n\n次の報告", visibility: .direct)
        #expect(choices(Confirmation.inserting(second, into: model)) == [.append, .discardAndWrite, .cancel])
        #expect(model.insert(second, replacing: true))
        #expect(model.text == second.text)
        #expect(model.visibility == .direct)
    }

    /// 足すと、本文は次の行から続き、公開範囲は狭いほうになる。あとから既定の公開範囲が届いても広げない。
    @Test func appendingNarrowsVisibility() {
        let model = makeModel()
        model.text = "書きかけ"
        #expect(model.insert(report, replacing: false))
        #expect(model.text == "書きかけ\n@dev\n\n報告")
        #expect(model.visibility == .direct)
        model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        #expect(model.visibility == .direct)
    }

    /// 書いたものがなくても、空の状態と違えば（選んだ公開範囲など）、捨てずに足すかを聞く。
    @Test func asksWhenDraftIsNotEmptyWithoutText() {
        let model = makeModel()
        model.choose(.private)
        #expect(choices(Confirmation.inserting(StatusDraft(text: "共有"), into: model)) == [.append, .discardAndWrite, .cancel])
    }

    /// 1つの投稿にまとめられないときは、足すことを選ばせず、理由を添えて、捨てて入れることだけを聞く。
    @Test(arguments: ["language", "poll", "reply"])
    func asksOnlyToDiscardWhenItemsConflict(conflict: String) throws {
        let model = makeModel()
        let incoming: StatusDraft
        let expected: DraftMergeObstacle
        switch conflict {
        case "language":
            incoming = StatusDraft(text: "英語", language: "en")
            expected = .differs(.language)
        case "poll":
            model.addPoll()
            incoming = StatusDraft(poll: PollDraft(options: ["x", "y"]))
            expected = .differs(.poll)
        default:
            incoming = StatusDraft(text: "返信", inReplyToID: "10", quotedStatusID: "11")
            expected = .replyAndQuote
        }
        #expect(model.appendingObstacle(incoming) == expected)
        let decision = Confirmation.inserting(incoming, into: model)
        #expect(choices(decision) == [.discardAndWrite, .cancel])
        guard case .confirm(let confirmation) = decision else { return }
        #expect(try #require(confirmation.message).hasPrefix(expected.reason(isEditing: false)))
        #expect(!model.insert(incoming, replacing: false))
    }

    /// 理由が複数あれば、編集の制約、組み合わせの制約、違う項目の順に1つを出す。
    @Test func obstaclePriority() {
        let editing = StatusDraft(editing: StatusEditTarget(statusID: "1", poll: nil), language: "ja")
        #expect(throws: DraftMergeObstacle.editingVisibility) {
            try StatusDraft(appending: StatusDraft(visibility: .direct, inReplyToID: "10", quotedStatusID: "11", language: "en"), to: editing)
        }
        #expect(throws: DraftMergeObstacle.replyAndQuote) {
            try StatusDraft(appending: StatusDraft(inReplyToID: "10", quotedStatusID: "11", language: "en"), to: StatusDraft(language: "ja"))
        }
    }

    /// 捨てて入れるときは、既定の言語より渡した言語を使う。
    @Test func replacingPrefersIncomingItems() {
        let model = makeModel()
        model.text = "書きかけ"
        #expect(model.insert(StatusDraft(text: "英語", language: "en"), replacing: true))
        #expect(model.text == "英語")
        #expect(model.language == "en")
    }

    /// 空の下書きにも入れられない下書きで捨てて入れようとしても、今の下書きを捨てない。
    @Test func invalidIncomingKeepsCurrentDraft() {
        let model = makeModel()
        model.text = "書きかけ"
        #expect(!model.insert(StatusDraft(text: "返信", inReplyToID: "10", quotedStatusID: "11"), replacing: true))
        #expect(model.text == "書きかけ")
    }

    /// 注意書きに文があれば、欄を出しているものとして入れる。
    @Test func writtenSpoilerIsShown() {
        let model = makeModel()
        #expect(model.insert(StatusDraft(spoilerText: "注意"), replacing: false))
        #expect(model.showsSpoiler)
        #expect(model.spoilerText == "注意")
    }

    /// 入れた返信先は、投稿を読み込み終えるまで送らせず、読み込めたらラベルの投稿として付ける。
    @Test func insertedReplyWaitsForLoadedStatus() {
        let model = makeModel()
        #expect(model.insert(StatusDraft(text: "返信", inReplyToID: "10"), replacing: false))
        let target = ComposeModel.InsertedTarget(id: "10", isReply: true)
        #expect(model.pendingInsertedTarget == target)
        #expect(!model.canPost)
        model.resolveInsertedTarget(status(id: "10"), for: target)
        #expect(model.replyTo?.id == "10")
        #expect(model.text == "返信")
        #expect(model.canPost)
    }

    /// 入れた返信先を読み込めなければ外し、入れた公開範囲は広げない。
    @Test func unloadableReplyIsDropped() {
        let model = makeModel()
        #expect(model.insert(StatusDraft(text: "返信", visibility: .direct, inReplyToID: "10"), replacing: false))
        let target = ComposeModel.InsertedTarget(id: "10", isReply: true)
        model.resolveInsertedTarget(nil, for: target)
        #expect(!model.isReplying)
        #expect(model.text == "返信")
        #expect(model.visibility == .direct)
        #expect(model.canPost)
    }

    /// 入れた返信先を読み込めずに外しても、書いて隠した注意書きは残す。
    @Test func droppingInsertedTargetKeepsHiddenSpoiler() {
        let model = makeModel()
        model.showsSpoiler = true
        model.spoilerText = "残す注意書き"
        model.showsSpoiler = false
        #expect(model.insert(StatusDraft(text: "返信", inReplyToID: "10"), replacing: false))
        model.resolveInsertedTarget(nil, for: ComposeModel.InsertedTarget(id: "10", isReply: true))
        model.showsSpoiler = true
        #expect(model.spoilerText == "残す注意書き")
    }

    /// 読み込んでいる間に下書きを捨てていたら、読み込めた投稿を付けない。
    @Test func staleInsertedTargetIsIgnored() {
        let model = makeModel()
        #expect(model.insert(StatusDraft(text: "返信", inReplyToID: "10"), replacing: false))
        model.reset()
        model.resolveInsertedTarget(status(id: "10"), for: ComposeModel.InsertedTarget(id: "10", isReply: true))
        #expect(model.replyTo == nil)
        #expect(!model.isReplying)
    }

    private func status(id: String) -> Status {
        Status(
            id: id,
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: URL(string: "https://example.social/a.png")),
            content: "",
            spoilerText: "",
            url: nil,
            visibility: .public
        )
    }

    /// 入れた引用のIDは、引用しているものとして扱い、投票を足せなくする。
    @Test func insertedQuoteBlocksPoll() {
        let model = makeModel()
        #expect(model.insert(StatusDraft(quotedStatusID: "11"), replacing: false))
        #expect(model.isQuoting)
        #expect(!model.canAddPoll)
    }

    /// 今と同じ公開範囲を入れても、あとから届く既定の公開範囲で広げない。
    @Test func insertedVisibilitySurvivesLateDefaults() {
        let model = ComposeModel(tasks: TaskScope(), myAccountID: "1") { _ in }
        model.apply(configuration: nil, defaultVisibility: .private, defaultSensitive: nil)
        #expect(model.insert(StatusDraft(text: "フォロワーへ", visibility: .private), replacing: false))
        model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        #expect(model.visibility == .private)
    }

    /// 編集中は、元の投票を再送するので、投票を足せない。
    @Test func editingRejectsPoll() {
        let base = StatusDraft(editing: StatusEditTarget(statusID: "1", poll: nil))
        #expect(throws: DraftMergeObstacle.editingPoll) {
            try StatusDraft(appending: StatusDraft(poll: PollDraft(options: ["a", "b"])), to: base)
        }
    }
}
