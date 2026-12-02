import Foundation
import Testing
@testable import SciaCore

/// サーバー独自の公開範囲を、置き換えられた`visibility`ではなく本当の値で読む（docs/custom-visibility.md）。
struct StatusCustomVisibilityDecodingTests {
    private func statusJSON(_ extra: String) -> String {
        """
        {"id": "1", "created_at": "2026-01-01T00:00:00.000Z", "content": "", "spoiler_text": "", "sensitive": false,
         "account": {"id": "10", "username": "alice", "acct": "alice", "display_name": "", "note": "", "locked": false, "bot": false, "url": "https://example.com/@alice",
                     "avatar": "https://example.com/a.png", "avatar_static": "https://example.com/a.png", "header": "", "header_static": "",
                     "followers_count": 0, "following_count": 0, "statuses_count": 0, "created_at": "2026-01-01T00:00:00.000Z", "emojis": [], "fields": []},
         "mentions": [], "tags": [], "emojis": [], "media_attachments": [] \(extra)}
        """
    }

    private func decode(_ extra: String) throws -> Status {
        try MastodonDecoder.make().decode(Status.self, from: Data(statusJSON(extra).utf8))
    }

    @Test func kmyblueCircleReadsVisibilityExAndScope() throws {
        let status = try decode(#", "visibility": "private", "visibility_ex": "limited", "limited_scope": "circle""#)
        #expect(status.visibility == .other("limited"))
        #expect(status.limitedScope == "circle")
    }

    @Test func kmyblueLocalPublicIsNotReadAsPublic() throws {
        let status = try decode(#", "visibility": "public", "visibility_ex": "public_unlisted""#)
        #expect(status.visibility == .other("public_unlisted"))
    }

    @Test func standardVisibilityWithoutExtension() throws {
        let status = try decode(#", "visibility": "unlisted""#)
        #expect(status.visibility == .unlisted)
        #expect(status.limitedScope == nil)
        #expect(status.localOnly == nil)
        #expect(status.circleID == nil)
        #expect(status.pleromaListID == nil)
    }

    @Test func fedibirdCircleIDDistinguishesNullFromAbsent() throws {
        let known = try decode(#", "visibility": "private", "visibility_ex": "limited", "circle_id": "42""#)
        #expect(known.circleID == .id("42"))
        let expired = try decode(#", "visibility": "private", "visibility_ex": "limited", "circle_id": null"#)
        #expect(expired.circleID == .unknown)
        let absent = try decode(#", "visibility": "private", "visibility_ex": "limited""#)
        #expect(absent.circleID == nil)
    }

    @Test func glitchLocalOnly() throws {
        let status = try decode(#", "visibility": "public", "local_only": true"#)
        #expect(status.visibility == .public)
        #expect(status.localOnly == true)
    }

    @Test func pleromaListID() throws {
        let status = try decode(#", "visibility": "list", "pleroma": {"list_id": 7}"#)
        #expect(status.visibility == .other("list"))
        #expect(status.pleromaListID == "7")
    }

    /// 手元で書き出して読み戻しても、付随の値を失わない。タイムラインの見本やテストのサーバーが投稿を書き出して使うため。
    @Test func roundTripKeepsExtensions() throws {
        let status = try decode(
            #", "visibility": "private", "visibility_ex": "limited", "limited_scope": "mutual", "local_only": false, "circle_id": null, "pleroma": {"list_id": "3"}"#
        )
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        let decoded = try MastodonDecoder.make().decode(Status.self, from: encoder.encode(status))
        #expect(decoded.visibility == .other("limited"))
        #expect(decoded.limitedScope == "mutual")
        #expect(decoded.localOnly == false)
        #expect(decoded.circleID == .unknown)
        #expect(decoded.pleromaListID == "3")
    }
}
