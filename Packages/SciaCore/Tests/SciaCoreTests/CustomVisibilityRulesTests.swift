import Foundation
import Testing
@testable import SciaCore

/// サーバー独自の公開範囲の、返信、引用、まとめ、削除して再投稿の決まり（docs/custom-visibility.md）。
struct CustomVisibilityRulesTests {
    private static let me = Account(id: "1", username: "me", acct: "me", displayName: "", avatar: URL(string: "https://example.social/a.png"))
    private static let alice = Account(id: "2", username: "alice", acct: "alice", displayName: "", avatar: URL(string: "https://example.social/a.png"))
    private static let source = StatusSource(id: "10", text: "本文", spoilerText: "")

    private func status(
        by account: Account = alice,
        visibility: Status.Visibility,
        limitedScope: String? = nil,
        localOnly: Bool? = nil,
        circleID: Status.CircleID? = nil,
        pleromaListID: String? = nil,
        inReplyToId: String? = nil
    ) -> Status {
        Status(
            id: "10", createdAt: Date(timeIntervalSince1970: 0), account: account, content: "", spoilerText: "", url: nil,
            visibility: visibility, limitedScope: limitedScope, localOnly: localOnly, circleID: circleID, pleromaListID: pleromaListID,
            inReplyToId: inReplyToId
        )
    }

    @Test func reachComparison() {
        #expect(Status.Visibility.other("public_unlisted").compareReach(to: .public) == .narrower)
        #expect(Status.Visibility.private.compareReach(to: .other("public_unlisted")) == .narrower)
        #expect(Status.Visibility.other("mutual").compareReach(to: .private) == .narrower)
        #expect(Status.Visibility.direct.compareReach(to: .other("unleakable")) == .narrower)
        #expect(Status.Visibility.other("circle").compareReach(to: .other("limited")) == .same)
        // どちらが狭いとも言えない組み合わせ。
        #expect(Status.Visibility.other("local").compareReach(to: .private) == .incomparable)
        #expect(Status.Visibility.other("login").compareReach(to: .unlisted) == .incomparable)
        #expect(Status.Visibility.other("limited").compareReach(to: .private) == .incomparable)
        #expect(Status.Visibility.other("something").compareReach(to: .direct) == .incomparable)
    }

    /// 返信先と同じ相手に届ける値は、既定のほうが狭いときだけ既定にする。
    @Test func replyKeepsAudienceUnlessDefaultIsNarrower() {
        let local = status(visibility: .other("local"))
        #expect(StatusDraft.reply(to: local, myAccountID: "1", defaultVisibility: .private).visibility == .other("local"))
        #expect(StatusDraft.reply(to: local, myAccountID: "1", defaultVisibility: .direct).visibility == .direct)
        let kmyblueCircle = status(visibility: .other("limited"), limitedScope: "circle")
        #expect(StatusDraft.reply(to: kmyblueCircle, myAccountID: "1").visibility == .other("limited"))
    }

    /// ローカル公開とログインユーザーのみは、既定より広げず、比べられなければ選び直すまで送れない。
    @Test func replyToWideCustomVisibility() {
        let localPublic = status(visibility: .other("public_unlisted"))
        let toFollowers = StatusDraft.reply(to: localPublic, myAccountID: "1", defaultVisibility: .private)
        #expect(toFollowers.visibility == .private)
        #expect(!toFollowers.needsVisibilityChoice)
        #expect(StatusDraft.reply(to: localPublic, myAccountID: "1", defaultVisibility: .public).visibility == .other("public_unlisted"))
        let login = StatusDraft.reply(to: status(visibility: .other("login")), myAccountID: "1", defaultVisibility: .unlisted)
        #expect(login.needsVisibilityChoice)
        #expect(!login.hasChosenAudience)
    }

    @Test func replyToPleromaListIsDirect() {
        #expect(StatusDraft.reply(to: status(visibility: .other("list")), myAccountID: "1").visibility == .direct)
    }

    @Test func replyKeepsLocalOnly() {
        #expect(StatusDraft.reply(to: status(visibility: .public, localOnly: true), myAccountID: "1").localOnly == true)
        #expect(StatusDraft.reply(to: status(visibility: .public, localOnly: false), myAccountID: "1").localOnly == nil)
    }

    /// Akkomaのローカルの投稿は、ローカルでしか引用できない。ローカル限定の投稿の引用は、ローカル限定にする。
    @Test func quoteFollowsServerRestrictions() {
        #expect(StatusDraft.quote(of: status(visibility: .other("local")), defaultVisibility: .direct).visibility == .other("local"))
        #expect(StatusDraft.quote(of: status(visibility: .public, localOnly: true)).localOnly == true)
        #expect(StatusDraft.quote(of: status(visibility: .other("login")), defaultVisibility: .public).visibility == .other("login"))
    }

    @Test func mergingIncomparableVisibilitiesNeedsChoice() throws {
        let merged = try StatusDraft(appending: StatusDraft(text: "a", visibility: .private), to: StatusDraft(visibility: .other("local")))
        #expect(merged.needsVisibilityChoice)
        let narrowed = try StatusDraft(appending: StatusDraft(text: "a", visibility: .other("mutual")), to: StatusDraft(visibility: .private))
        #expect(narrowed.visibility == .other("mutual"))
        #expect(!narrowed.needsVisibilityChoice)
    }

    @Test func mergingDifferentDestinationsIsRefused() {
        let circleA = StatusDraft(visibility: .other("circle"), destination: AudienceDestination(kind: .circle, id: "a"))
        let circleB = StatusDraft(text: "b", visibility: .other("circle"), destination: AudienceDestination(kind: .circle, id: "b"))
        #expect(throws: DraftMergeObstacle.differs(.destination)) { try StatusDraft(appending: circleB, to: circleA) }
    }

    @Test func redraftKmyblue() {
        let mutual = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("limited"), limitedScope: "mutual"), source: Self.source)
        #expect(mutual.visibility == .other("mutual"))
        #expect(mutual.destination == nil)
        let circle = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("limited"), limitedScope: "circle"), source: Self.source)
        #expect(circle.visibility == .other("circle"))
        #expect(circle.destination == AudienceDestination(kind: .circle))
        #expect(!circle.hasChosenAudience)
        let personal = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("limited"), limitedScope: "personal"), source: Self.source)
        #expect(personal.visibility == .direct)
        let reply = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("limited"), limitedScope: "reply", inReplyToId: "5"), source: Self.source)
        #expect(reply.visibility == .other("limited"))
        #expect(reply.destination == nil)
    }

    /// Fedibirdは相互フォローの投稿の`circle_id`に自分のアカウントのIDを入れ、サークルのIDは3日で消す。
    @Test func redraftFedibird() {
        let mutual = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("limited"), circleID: .id("1")), source: Self.source)
        #expect(mutual.visibility == .other("mutual"))
        let circle = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("limited"), circleID: .id("42")), source: Self.source)
        #expect(circle.destination == AudienceDestination(kind: .circle, id: "42"))
        #expect(circle.sentCircleID == "42")
        let expired = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("limited"), circleID: .unknown), source: Self.source)
        #expect(expired.destination == AudienceDestination(kind: .circle))
        #expect(!expired.hasChosenAudience)
    }

    @Test func redraftPleromaList() {
        let known = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("list"), pleromaListID: "7"), source: Self.source)
        #expect(known.sentVisibility == .other("list:7"))
        let unknown = StatusDraft.redraft(of: status(by: Self.me, visibility: .other("list")), source: Self.source)
        #expect(!unknown.hasChosenAudience)
    }

    @Test func redraftKeepsUnknownValue() {
        #expect(StatusDraft.redraft(of: status(by: Self.me, visibility: .other("something")), source: Self.source).visibility == .other("something"))
    }

    @Test func rewritingPleromaListSchedule() {
        let scheduled = ScheduledStatus(id: "s", scheduledAt: Date(timeIntervalSince1970: 0), params: .init(text: "a", visibility: .other("list:3")))
        let draft = StatusDraft.rewrite(of: scheduled)
        #expect(draft.visibility == .other("list"))
        #expect(draft.sentVisibility == .other("list:3"))
    }

    @Test func reblogPinAndQuotePolicyFollowServers() {
        #expect(status(visibility: .other("public_unlisted")).canBeReblogged(by: "1"))
        #expect(status(visibility: .other("local")).canBeReblogged(by: "1"))
        #expect(!status(visibility: .other("limited"), limitedScope: "circle").canBeReblogged(by: "1"))
        #expect(!status(visibility: .other("unleakable")).canBeReblogged(by: "1"))
        #expect(status(by: Self.me, visibility: .other("mutual")).canBePinned(by: "1"))
        #expect(!status(by: Self.me, visibility: .other("list")).canBePinned(by: "1"))
        #expect(!QuotePolicy.isFixed(by: .other("public_unlisted")))
        #expect(QuotePolicy.isFixed(by: .other("login")))
        #expect(!QuotePolicy.isFixed(by: .other("something")))
    }
}
