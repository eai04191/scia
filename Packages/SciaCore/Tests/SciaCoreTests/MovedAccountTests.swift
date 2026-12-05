import CoreGraphics
import Foundation
import Testing
@testable import SciaCore

/// 引っ越したアカウント。決まりはdocs/profile.mdの「引っ越したアカウント」にある。
struct MovedAccountTests {
    private func decode(_ name: String) throws -> Account {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try MastodonDecoder.make().decode(Account.self, from: Data(contentsOf: url))
    }

    @Test func decodesMovedAccount() throws {
        let account = try decode("account_moved")

        let moved = try #require(account.moved)
        #expect(moved.id == "20")
        #expect(moved.acct == "alice@new.example")
        #expect(moved.moved == nil)
        #expect(try decode("account").moved == nil)
    }

    /// 引っ越し先がさらに引っ越していると分かっていれば、引っ越し元の応答を読んでも、キャッシュの引っ越し先からそれを消さない。
    /// Mastodonは、入れ子の引っ越し先に`moved`を付けない。
    @MainActor @Test func nestedDestinationKeepsKnownMoveInCache() throws {
        let sourceData = try Data(contentsOf: #require(Bundle.module.url(forResource: "account_moved", withExtension: "json", subdirectory: "Fixtures")))
        let sourceJSON = try #require(JSONSerialization.jsonObject(with: sourceData) as? [String: Any])
        var destinationJSON = try #require(sourceJSON["moved"] as? [String: Any])
        var finalJSON = destinationJSON
        finalJSON["id"] = "30"
        finalJSON["acct"] = "alice@final.example"
        destinationJSON["moved"] = finalJSON
        let destinationData = try JSONSerialization.data(withJSONObject: destinationJSON)
        let received = ReceivedAccounts()
        let cache = AccountCache(received: received) { _ in [] }
        let destination = try received.collect(order: received.nextOrder()) {
            try MastodonDecoder.make().decode(Account.self, from: destinationData)
        }

        _ = try received.collect(order: received.nextOrder()) {
            try MastodonDecoder.make().decode(Account.self, from: sourceData)
        }

        #expect(cache.latest(of: destination).moved?.id == "30")
    }

    /// 書き出して再読み込みしても、引っ越し先が残る。
    @Test func encodingKeepsMovedAccount() throws {
        let account = try decode("account_moved")
        let data = try JSONEncoder().encode(account)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate

        #expect(try decoder.decode(Account.self, from: data) == account)
    }

    private func image(_ colors: [CGColor]) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: colors.count, height: 1, bitsPerComponent: 8, bytesPerRow: colors.count * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for (x, color) in colors.enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: x, y: 0, width: 1, height: 1))
        }
        return try #require(context.makeImage())
    }

    private func pixels(of image: CGImage) throws -> [UInt8] {
        let data = try #require(image.dataProvider?.data as Data?)
        return Array(data)
    }

    /// 色を抜くと3色がそろい、明るさの順と透明度は残る。
    @Test func grayscaleKeepsLightnessAndAlpha() throws {
        let source = try image([
            CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
            CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1),
            CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0),
        ])
        let gray = try #require(GrayscaleImage.make(from: source))
        let result = try pixels(of: gray)

        let red = Array(result[0..<4])
        let green = Array(result[4..<8])
        let clear = Array(result[8..<12])
        #expect(red[0] == red[1] && red[1] == red[2] && red[3] == 255)
        #expect(green[0] == green[1] && green[1] == green[2] && green[3] == 255)
        #expect(green[0] > red[0])
        #expect(clear == [0, 0, 0, 0])
    }

    /// 色を抜いたアバターから作るカードの色は灰色になる。
    @Test func accentFromGrayscaleAvatarIsNeutral() throws {
        let colorful = try image(Array(repeating: CGColor(srgbRed: 0.9, green: 0.3, blue: 0.1, alpha: 1), count: 4))
        #expect(ProfileAccentColor(image: colorful)?.isNeutral == false)

        let gray = try #require(GrayscaleImage.make(from: colorful))
        let accent = try #require(ProfileAccentColor(image: gray))
        #expect(accent.isNeutral)
    }
}
