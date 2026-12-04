import Testing
import UIKit
@testable import Scia

@MainActor
@Suite(.failureState)
struct SymbolTileTests {
    /// 一辺の2/3のサイズで描画するとシルエットが一辺の2/3を超えるアイコンは、ちょうど2/3に収まるまで縮小する。
    @Test(arguments: ["camera.fill", "photo.fill", "textformat.size", "externaldrive.fill"])
    func wideSymbolShrinksToTwoThirds(name: String) throws {
        let side: CGFloat = 28
        let ratio = try #require(SymbolTile.visualExtentRatio(of: name))
        try #require(ratio > 1)
        let size = SymbolTile.glyphPointSize(side: side, systemImage: name)
        #expect(abs(size * ratio - side * 2 / 3) < 0.01)
    }

    /// 一辺の2/3のサイズで描画してもシルエットが2/3以内に収まるアイコンは、拡大も縮小もしない。
    @Test func smallSymbolKeepsTwoThirds() throws {
        let side: CGFloat = 28
        let ratio = try #require(SymbolTile.visualExtentRatio(of: "hourglass"))
        try #require(ratio < 1)
        #expect(SymbolTile.glyphPointSize(side: side, systemImage: "hourglass") == side * 2 / 3)
    }

    /// アイコンが見つからないときは、一辺の2/3のサイズで描画する。
    @Test func missingSymbolKeepsTwoThirds() {
        let side: CGFloat = 28
        #expect(SymbolTile.glyphPointSize(side: side, systemImage: "no.such.symbol") == side * 2 / 3)
    }
}
