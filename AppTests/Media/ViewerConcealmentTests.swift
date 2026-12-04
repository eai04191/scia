import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 起点を隠すトークンは、保持している側がすべて解放したときだけ起点を見せる。
@Suite(.scratch, .failureState)
@MainActor
struct ViewerConcealmentTests {
    /// 2つが隠していれば、片方が解放しても隠したままにし、両方が解放したら見せる。
    @Test func showsOnlyAfterEveryHolderReleases() {
        let tile = MediaTileView(store: .offline)
        let closing = ViewerConcealment(tile)
        let reopened = ViewerConcealment(tile)

        closing.release()
        #expect(tile.isConcealedForViewer, "片方が解放しただけで表示されました")

        reopened.release()
        #expect(!tile.isConcealedForViewer)
    }

    /// 解放しないまま所有者が手放しても、隠したままにならない。
    @Test func releasesWhenDroppedWithoutRelease() {
        let tile = MediaTileView(store: .offline)
        var concealment: ViewerConcealment? = ViewerConcealment(tile)
        #expect(tile.isConcealedForViewer)

        concealment = nil
        #expect(concealment == nil)
        #expect(!tile.isConcealedForViewer, "解放せずに手放したトークンのせいで、隠したままです")
    }

    /// 2回解放しても、ほかの所有者の分まで解放しない。
    @Test func releasingTwiceKeepsOtherHolder() {
        let tile = MediaTileView(store: .offline)
        let first = ViewerConcealment(tile)
        let second = ViewerConcealment(tile)

        first.release()
        first.release()
        #expect(tile.isConcealedForViewer, "2回解放すると、ほかの所有者の分まで解放しました")
        second.release()
        #expect(!tile.isConcealedForViewer)
    }
}
