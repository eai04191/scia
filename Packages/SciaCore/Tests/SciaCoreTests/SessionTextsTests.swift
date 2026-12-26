import Foundation
import Testing
@testable import SciaCore

/// アカウントの画面一式の文言のうち、値を埋める位置や条件で文が変わるもの。
struct SessionTextsTests {
    private let actor = Account(id: "2", username: "bob", acct: "bob@example.social", displayName: "Bob", avatar: nil)

    /// 保留している人がいなければ、バッジも人数の読み上げも出さない。サーバーは100で止めるので、100ならもっといるかもしれないことを出す。
    @Test(arguments: [(0, nil, "保留中の通知"), (99, "99", "保留中の通知、99人"), (100, "100+", "保留中の通知、100+人")] as [(Int, String?, String)])
    func pendingRequestsShowsCount(count: Int, badge: String?, label: String) {
        #expect(SessionTexts.pendingRequestsBadge(count: count) == badge)
        #expect(SessionTexts.pendingRequests(count: count) == label)
    }

    @Test func cannotSeeNamesReplyTargetOrQuotedPost() {
        #expect(SessionTexts.cannotSee(username: "alice", isReply: true) == "@aliceからは返信先の投稿を表示できません。")
        #expect(SessionTexts.cannotSee(username: "alice", isReply: false) == "@aliceからは引用元の投稿を表示できません。")
    }

    @Test func autoTranslationSaysWhetherExcluded() {
        #expect(SessionTexts.autoTranslation(handle: "@alice", isExcluded: true) == "@aliceを自動翻訳しません")
        #expect(SessionTexts.autoTranslation(handle: "@alice", isExcluded: false) == "@aliceを自動翻訳します")
    }

    @Test func logOutMessageAddsDraftOnlyWhenWritten() {
        let base = "アカウントの情報はこのデバイスから削除されます。もう一度使うにはログインし直す必要があります。"
        #expect(AccountSwitchTexts.LoggingOut.message(discardsDraft: false) == base)
        #expect(AccountSwitchTexts.LoggingOut.message(discardsDraft: true) == base + "書きかけの投稿も破棄されます。")
    }

    @Test func differentAccountPutsActualFirst() {
        #expect(AccountSwitchTexts.differentAccountLoggedIn(expected: "@a@x", actual: "@b@y") == "@b@yでログインされました。@a@xでログインし直してください。")
    }

    @Test func tickerReadsActionAndSubject() {
        let image = MediaAttachment(id: "1", type: .image, url: URL(string: "https://example.social/1.png"), previewUrl: URL(string: "https://example.social/1-small.png"))
        func label(_ kind: MastodonNotification.Kind, _ subject: StatusBarTickerItem.Subject, emoji: ReactionEmoji? = nil) -> String {
            StatusBarTickerItem(id: "1", kind: kind, account: actor, subject: subject, reactionEmoji: emoji).accessibilityLabel
        }

        #expect(label(.favourite, .text(RichText.plain("本文", emojis: []))) == "Bobがお気に入りに登録しました。本文")
        #expect(label(.favourite, .media(image, isSensitive: false, isImageOnly: true)) == "Bobがお気に入りに登録しました。画像だけの投稿")
        #expect(label(.favourite, .media(image, isSensitive: false, isImageOnly: false)) == "Bobがお気に入りに登録しました。メディアだけの投稿")
        #expect(label(.follow, .handle("@bob@example.social")) == "Bobにフォローされました。@bob@example.social")
        #expect(label(.poll, .none) == "投票が終了しました")
        #expect(label(.quotedUpdate, .none) == "引用した投稿をBobが編集しました")
        #expect(label(.emojiReaction, .none, emoji: ReactionEmoji(name: "🎉")) == "Bobが🎉でリアクションしました")
        #expect(label(.emojiReaction, .none, emoji: ReactionEmoji(name: "party_parrot")) == "Bobが:party_parrot:でリアクションしました")
    }
}
