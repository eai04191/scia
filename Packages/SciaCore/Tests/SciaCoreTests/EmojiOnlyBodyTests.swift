import Foundation
import Testing
@testable import SciaCore

struct EmojiOnlyBodyTests {
    private func url(_ string: String) throws -> URL {
        try #require(URL(string: string))
    }

    private func emoji(_ shortcode: String) throws -> CustomEmoji {
        CustomEmoji(
            shortcode: shortcode,
            url: try url("https://example.social/emoji/\(shortcode).gif"),
            staticUrl: try url("https://example.social/emoji/\(shortcode).png")
        )
    }

    private func mention() throws -> Mention {
        Mention(id: "2", username: "bob", url: try url("https://remote.example/@bob"), acct: "bob@remote.example")
    }

    /// 描画側のフォントに依存しない絵文字の判定方法。絵文字グリフとして描画する指定のある文字だけを絵文字とみなす。
    private func count(_ html: String, mentions: [Mention] = [], emojis: [CustomEmoji] = []) -> Int? {
        MastodonHTMLParser(mentions: mentions, tags: [], emojis: emojis).parse(html).emojiOnlyCount { cluster, _, _ in
            cluster.unicodeScalars.first?.properties.isEmojiPresentation == true || cluster.unicodeScalars.contains("\u{FE0F}")
        }
    }

    @Test func countsUnicodeAndCustomEmojisAlike() throws {
        #expect(count("<p>👍:blobcat:🎉</p>", emojis: [try emoji("blobcat")]) == 3)
    }

    /// 肌の色やZWJで結合した絵文字、国旗は、1つの絵文字として1個と数える。
    @Test func countsComposedEmojiAsOne() {
        #expect(count("<p>👍🏽👨‍👩‍👧🇯🇵</p>") == 3)
    }

    @Test func ignoresWhitespaceAndLineBreaks() {
        #expect(count("<p> 👍  🎉<br />✨</p><p>🌱</p>") == 4)
    }

    @Test func textMakesItNotEmojiOnly() {
        #expect(count("<p>👍 いいね</p>") == nil)
    }

    @Test func emptyBodyIsNotEmojiOnly() {
        #expect(count("") == nil)
        #expect(count("<p> </p>") == nil)
    }

    /// 返信の先頭に自動で入るメンションは除いて数える。
    @Test func skipsLeadingMentions() throws {
        let html = #"<p><span class="h-card"><a href="https://remote.example/@bob" class="u-url mention">@<span>bob</span></a></span> 👍</p>"#
        #expect(count(html, mentions: [try mention()]) == 1)
    }

    @Test func mentionAloneIsNotEmojiOnly() throws {
        let html = #"<p><span class="h-card"><a href="https://remote.example/@bob" class="u-url mention">@<span>bob</span></a></span></p>"#
        #expect(count(html, mentions: [try mention()]) == nil)
    }

    @Test func mentionAfterEmojiMakesItNotEmojiOnly() throws {
        let html = #"<p>👍 <span class="h-card"><a href="https://remote.example/@bob" class="u-url mention">@<span>bob</span></a></span></p>"#
        #expect(count(html, mentions: [try mention()]) == nil)
    }

    @Test func hashtagOrLinkMakesItNotEmojiOnly() {
        #expect(count(#"<p>🎉 <a href="https://example.social/tags/tag" class="mention hashtag" rel="tag">#<span>tag</span></a></p>"#) == nil)
        #expect(count(#"<p>🎉 <a href="https://example.com/">example.com</a></p>"#) == nil)
    }

    /// テキスト表現として描画する指定の付いた記号は、描画側が絵文字とみなさなければ、絵文字のみとはみなさない。
    @Test func followsTheGivenEmojiTest() {
        #expect(count("<p>©</p>") == nil)
    }

    /// リスト項目は番号や記号を描画するため、絵文字のみとはみなさない。
    @Test func listIsNotEmojiOnly() {
        #expect(count("<ol><li>👍</li></ol>") == nil)
        #expect(count("<ul><li>👍</li><li>🎉</li></ul>") == nil)
        #expect(count("<p>🎉</p><ul><li>👍</li></ul>") == nil)
    }

    /// 絵文字かどうかは、その文字を描画する書式と段落で判定する。
    @Test func passesStyleAndBlockOfEachCharacter() {
        var seen: [(String, RichText.Style, Bool)] = []
        _ = MastodonHTMLParser(mentions: [], tags: [], emojis: []).parse("<p><code>✈</code>😀</p><pre>🎉</pre>").emojiOnlyCount { cluster, style, block in
            seen.append((cluster, style, block.isCode))
            return true
        }
        #expect(seen.map(\.0) == ["✈", "😀", "🎉"])
        #expect(seen.map(\.1) == [.code, [], []])
        #expect(seen.map(\.2) == [false, false, true])
    }
}
