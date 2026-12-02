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
        limitedScope: Status.LimitedScope? = nil,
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
        #expect(Status.Visibility.custom(.publicUnlisted).compareReach(to: .public) == .narrower)
        #expect(Status.Visibility.private.compareReach(to: .custom(.publicUnlisted)) == .narrower)
        #expect(Status.Visibility.custom(.mutual).compareReach(to: .private) == .narrower)
        #expect(Status.Visibility.direct.compareReach(to: .custom(.unleakable)) == .narrower)
        #expect(Status.Visibility.custom(.circle).compareReach(to: .custom(.limited)) == .same)
        // どちらが狭いとも言えない組み合わせ。
        #expect(Status.Visibility.custom(.local).compareReach(to: .private) == .incomparable)
        #expect(Status.Visibility.custom(.login).compareReach(to: .unlisted) == .incomparable)
        #expect(Status.Visibility.custom(.limited).compareReach(to: .private) == .incomparable)
        #expect(Status.Visibility.unknown("something").compareReach(to: .direct) == .incomparable)
        #expect(Status.Visibility.unknown("something").compareReach(to: .unknown("something")) == .same)
        #expect(Status.Visibility.unknown("something").compareReach(to: .unknown("another")) == .incomparable)
    }

    /// 返信先と同じ相手に届ける値は、既定のほうが狭いときだけ既定にする。
    @Test func replyKeepsAudienceUnlessDefaultIsNarrower() {
        let local = status(visibility: .custom(.local))
        #expect(StatusDraft.reply(to: local, myAccountID: "1", defaultVisibility: .private).visibility == .custom(.local))
        #expect(StatusDraft.reply(to: local, myAccountID: "1", defaultVisibility: .direct).visibility == .direct)
        let kmyblueCircle = status(visibility: .custom(.limited), limitedScope: .circle)
        #expect(StatusDraft.reply(to: kmyblueCircle, myAccountID: "1").visibility == .custom(.limited))
    }

    /// ローカル公開とログインユーザーのみは、既定より広げず、比べられなければ選び直すまで送れない。
    @Test func replyToWideCustomVisibility() {
        let localPublic = status(visibility: .custom(.publicUnlisted))
        let toFollowers = StatusDraft.reply(to: localPublic, myAccountID: "1", defaultVisibility: .private)
        #expect(toFollowers.visibility == .private)
        #expect(!toFollowers.needsVisibilityChoice)
        #expect(StatusDraft.reply(to: localPublic, myAccountID: "1", defaultVisibility: .public).visibility == .custom(.publicUnlisted))
        let login = StatusDraft.reply(to: status(visibility: .custom(.login)), myAccountID: "1", defaultVisibility: .unlisted)
        #expect(login.needsVisibilityChoice)
        #expect(!login.hasChosenAudience)
    }

    @Test func replyToPleromaListIsDirect() {
        #expect(StatusDraft.reply(to: status(visibility: .custom(.list)), myAccountID: "1").visibility == .direct)
    }

    @Test func replyKeepsLocalOnly() {
        #expect(StatusDraft.reply(to: status(visibility: .public, localOnly: true), myAccountID: "1").localOnly == true)
        #expect(StatusDraft.reply(to: status(visibility: .public, localOnly: false), myAccountID: "1").localOnly == nil)
    }

    /// Akkomaのローカルの投稿は、ローカルでしか引用できない。ローカル限定の投稿の引用は、ローカル限定にする。
    @Test func quoteFollowsServerRestrictions() {
        #expect(StatusDraft.quote(of: status(visibility: .custom(.local)), defaultVisibility: .direct).visibility == .custom(.local))
        #expect(StatusDraft.quote(of: status(visibility: .public, localOnly: true)).localOnly == true)
        #expect(StatusDraft.quote(of: status(visibility: .custom(.login)), defaultVisibility: .public).visibility == .custom(.login))
    }

    @Test func mergingIncomparableVisibilitiesNeedsChoice() throws {
        let merged = try StatusDraft(appending: StatusDraft(text: "a", visibility: .private), to: StatusDraft(visibility: .custom(.local)))
        #expect(merged.needsVisibilityChoice)
        let narrowed = try StatusDraft(appending: StatusDraft(text: "a", visibility: .custom(.mutual)), to: StatusDraft(visibility: .private))
        #expect(narrowed.visibility == .custom(.mutual))
        #expect(!narrowed.needsVisibilityChoice)
    }

    @Test func mergingDifferentDestinationsIsRefused() {
        let circleA = StatusDraft(visibility: .custom(.circle), destination: AudienceDestination(kind: .circle, id: "a"))
        let circleB = StatusDraft(text: "b", visibility: .custom(.circle), destination: AudienceDestination(kind: .circle, id: "b"))
        #expect(throws: DraftMergeObstacle.differs(.destination)) { try StatusDraft(appending: circleB, to: circleA) }
    }

    @Test func redraftKmyblue() {
        let mutual = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.limited), limitedScope: .mutual), source: Self.source)
        #expect(mutual.visibility == .custom(.mutual))
        #expect(mutual.destination == nil)
        let circle = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.limited), limitedScope: .circle), source: Self.source)
        #expect(circle.visibility == .custom(.circle))
        #expect(circle.destination == AudienceDestination(kind: .circle))
        #expect(!circle.hasChosenAudience)
        let personal = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.limited), limitedScope: .personal), source: Self.source)
        #expect(personal.visibility == .direct)
        let reply = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.limited), limitedScope: .reply, inReplyToId: "5"), source: Self.source)
        #expect(reply.visibility == .custom(.limited))
        #expect(reply.destination == nil)
    }

    /// Fedibirdは相互フォローの投稿の`circle_id`に自分のアカウントのIDを入れ、サークルのIDは3日で消す。
    @Test func redraftFedibird() {
        let mutual = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.limited), circleID: .id("1")), source: Self.source)
        #expect(mutual.visibility == .custom(.mutual))
        let circle = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.limited), circleID: .id("42")), source: Self.source)
        #expect(circle.destination == AudienceDestination(kind: .circle, id: "42"))
        #expect(circle.sentCircleID == "42")
        let expired = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.limited), circleID: .unknown), source: Self.source)
        #expect(expired.destination == AudienceDestination(kind: .circle))
        #expect(!expired.hasChosenAudience)
    }

    @Test func redraftPleromaList() {
        let known = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.list), pleromaListID: "7"), source: Self.source)
        #expect(known.sentVisibility == .unknown("list:7"))
        let unknown = StatusDraft.redraft(of: status(by: Self.me, visibility: .custom(.list)), source: Self.source)
        #expect(!unknown.hasChosenAudience)
    }

    @Test func redraftKeepsUnknownValue() {
        #expect(StatusDraft.redraft(of: status(by: Self.me, visibility: .unknown("something")), source: Self.source).visibility == .unknown("something"))
    }

    @Test func rewritingPleromaListSchedule() {
        let scheduled = ScheduledStatus(id: "s", scheduledAt: Date(timeIntervalSince1970: 0), params: .init(text: "a", visibility: .unknown("list:3")))
        let draft = StatusDraft.rewrite(of: scheduled)
        #expect(draft.visibility == .custom(.list))
        #expect(draft.sentVisibility == .unknown("list:3"))
    }

    @Test func reblogPinAndQuotePolicyFollowServers() {
        #expect(status(visibility: .custom(.publicUnlisted)).canBeReblogged(by: "1"))
        #expect(status(visibility: .custom(.local)).canBeReblogged(by: "1"))
        #expect(!status(visibility: .custom(.limited), limitedScope: .circle).canBeReblogged(by: "1"))
        #expect(!status(visibility: .custom(.unleakable)).canBeReblogged(by: "1"))
        #expect(status(by: Self.me, visibility: .custom(.mutual)).canBePinned(by: "1"))
        #expect(!status(by: Self.me, visibility: .custom(.list)).canBePinned(by: "1"))
        #expect(!QuotePolicy.isFixed(by: .custom(.publicUnlisted)))
        #expect(QuotePolicy.isFixed(by: .custom(.login)))
        #expect(!QuotePolicy.isFixed(by: .unknown("something")))
    }

    /// Fedibirdは予約に、送られたサークル（相互フォローなら自分のアカウント）をオブジェクトのまま保存して返す。
    @Test func rewritingFedibirdScheduleKeepsAudience() throws {
        func scheduled(_ circle: String) throws -> ScheduledStatus {
            let json = #"{"id":"s","scheduled_at":"2026-01-01T00:00:00.000Z","params":{"text":"a","visibility":"limited","circle":"# + circle + #"},"media_attachments":[]}"#
            return try MastodonDecoder.make().decode(ScheduledStatus.self, from: Data(json.utf8))
        }
        let circle = StatusDraft.rewrite(of: try scheduled(#"{"id":42,"title":"友達"}"#), myAccountID: "1")
        #expect(circle.sentCircleID == "42")
        let mutual = StatusDraft.rewrite(of: try scheduled(#"{"id":1,"username":"me"}"#), myAccountID: "1")
        #expect(mutual.visibility == .custom(.mutual))
        #expect(mutual.sentCircleID == nil)
    }

    /// Fedibirdの相互フォローの投稿は、表示でも相互フォローとして出す。
    @Test func fedibirdMutualIsShownAsMutual() {
        let mutual = status(by: Self.me, visibility: .custom(.limited), circleID: .id("1"))
        #expect(VisibilityOption(mutual.visibility, limitedScope: mutual.displayedLimitedScope, dialect: .fedibird).title == "相互フォロー限定")
        let circle = status(by: Self.me, visibility: .custom(.limited), circleID: .id("42"))
        #expect(VisibilityOption(circle.visibility, limitedScope: circle.displayedLimitedScope, dialect: .fedibird).title == "サークル")
    }

    /// まとめて狭いほうの公開範囲にしたら、送り先もその側のものにする。
    @Test func mergingKeepsDestinationOfChosenVisibility() throws {
        let circle = StatusDraft(visibility: .custom(.circle), destination: AudienceDestination(kind: .circle, id: "a"))
        let merged = try StatusDraft(appending: StatusDraft(text: "b", visibility: .direct), to: circle)
        #expect(merged.visibility == .direct)
        #expect(merged.destination == nil)
        #expect(merged.hasChosenAudience)
        // 公開の下書きを足しても、サークルのまま送れる。
        let kept = try StatusDraft(appending: StatusDraft(text: "b"), to: circle)
        #expect(kept.visibility == .custom(.circle))
        #expect(kept.destination?.id == "a")
        #expect(kept.hasChosenAudience)
    }

    @Test func restrictedAudiencesAreNarrowerThanPublic() {
        #expect(Status.Visibility.custom(.limited).compareReach(to: .public) == .narrower)
        #expect(Status.Visibility.custom(.list).compareReach(to: .unlisted) == .narrower)
        #expect(Status.Visibility.custom(.unleakable).compareReach(to: .public) == .narrower)
        #expect(Status.Visibility.custom(.local).compareReach(to: .unlisted) == .incomparable)
    }
}
