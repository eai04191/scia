import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct SymbolTileTests {
    /// 2/3で描くと描かれる形が一辺の2/3を超えるアイコンは、ちょうど2/3に収まるまで縮める。
    @Test(arguments: ["camera.fill", "photo.fill", "textformat.size", "externaldrive.fill"])
    func wideSymbolShrinksToTwoThirds(name: String) throws {
        let side: CGFloat = 28
        let ratio = try #require(SymbolTile.visualExtentRatio(of: name))
        try #require(ratio > 1)
        let size = SymbolTile.glyphPointSize(side: side, systemImage: name)
        #expect(abs(size * ratio - side * 2 / 3) < 0.01)
    }

    /// 2/3で描いても描かれる形が2/3に収まるアイコンは、大きくも小さくもしない。
    @Test func smallSymbolKeepsTwoThirds() throws {
        let side: CGFloat = 28
        let ratio = try #require(SymbolTile.visualExtentRatio(of: "hourglass"))
        try #require(ratio < 1)
        #expect(SymbolTile.glyphPointSize(side: side, systemImage: "hourglass") == side * 2 / 3)
    }

    /// アイコンがないときは、2/3の大きさで描く。
    @Test func missingSymbolKeepsTwoThirds() {
        let side: CGFloat = 28
        #expect(SymbolTile.glyphPointSize(side: side, systemImage: "no.such.symbol") == side * 2 / 3)
    }
}
