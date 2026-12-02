import Testing
@testable import SciaCore

/// サーバー独自の公開範囲を、実装の宣言から見分ける（docs/custom-visibility.md）。
struct CustomVisibilitiesTests {
    @Test func kmyblueReadsEachCapability() {
        let all = CustomVisibilities(
            fedibirdCapabilities: ["kmyblue_limited_scope", "kmyblue_visibility_public_unlisted", "kmyblue_visibility_login", "visibility_mutual", "visibility_limited", "kmyblue_circle_history"],
            pleromaFeatures: [], host: "kmy.example"
        )
        #expect(all.dialect == .kmyblue)
        #expect(all.choices == [.localPublic, .loginOnly, .mutual, .circle])
        #expect(all.defaultChoices == [.localPublic, .loginOnly])

        // ローカル公開はサーバーの設定で有効なときだけ宣言に入る。
        let withoutLocalPublic = CustomVisibilities(
            fedibirdCapabilities: ["kmyblue_limited_scope", "kmyblue_visibility_login", "visibility_mutual"],
            pleromaFeatures: [], host: "kmy.example"
        )
        #expect(withoutLocalPublic.choices == [.loginOnly, .mutual])
    }

    /// kmyblueもvisibility_limitedを返すので、Fedibirdと取り違えない。
    @Test func fedibirdIsNotKmyblue() {
        let fedibird = CustomVisibilities(
            fedibirdCapabilities: ["visibility_mutual", "visibility_limited", "visibility_personal", "emoji_reaction"],
            pleromaFeatures: [], host: "fedibird.com"
        )
        #expect(fedibird.dialect == .fedibird)
        #expect(fedibird.choices == [.mutual, .circle, .personal])
        #expect(fedibird.defaultChoices == [.mutual, .personal])
    }

    @Test func hexadonByHost() {
        #expect(CustomVisibilities(fedibirdCapabilities: [], pleromaFeatures: [], host: "hexadon.net").choices == [.unleakable])
        #expect(CustomVisibilities(fedibirdCapabilities: [], pleromaFeatures: [], host: "mastodon.social") == .none)
    }

    @Test func akkomaAndPleroma() {
        let akkoma = CustomVisibilities(fedibirdCapabilities: [], pleromaFeatures: ["pleroma_api", "akkoma_api"], host: "akko.example")
        #expect(akkoma.dialect == .akkoma)
        #expect(akkoma.choices == [.local])
        let pleroma = CustomVisibilities(fedibirdCapabilities: [], pleromaFeatures: ["pleroma_api"], host: "pl.example")
        #expect(pleroma.dialect == .pleroma)
        #expect(pleroma.choices == [.local, .list])
    }

    /// 同じ値でも、ログインしているサーバーの実装の名前で出す。
    @Test func namesFollowDialect() {
        #expect(VisibilityOption(.other("mutual"), dialect: .kmyblue).title == "相互 (投稿時点)")
        #expect(VisibilityOption(.other("mutual"), dialect: .fedibird).title == "相互フォロー限定")
        #expect(VisibilityOption(.other("local"), dialect: .akkoma).title == "ローカル")
        #expect(VisibilityOption(.other("local"), dialect: .pleroma).title == "連合なし")
        #expect(VisibilityOption(.other("limited"), dialect: .fedibird).title == "サークル")
        #expect(VisibilityOption(.other("limited"), limitedScope: "circle", dialect: .kmyblue).title == "サークル (投稿時点)")
        #expect(VisibilityOption(.other("limited"), limitedScope: "reply", dialect: .kmyblue).title == "限定投稿への返信")
        #expect(VisibilityOption(.other("limited"), limitedScope: "personal", dialect: .kmyblue).title == "自分限定")
        #expect(VisibilityOption(.other("limited"), dialect: .kmyblue).title == "限定投稿")
        #expect(VisibilityOption(.other("something"), dialect: .kmyblue).title == "something")
    }

    @Test func circleIsSentAsEachDialectAccepts() {
        #expect(CustomVisibilityChoice.circle.visibility(in: .kmyblue) == .other("circle"))
        #expect(CustomVisibilityChoice.circle.visibility(in: .fedibird) == .other("limited"))
    }
}
