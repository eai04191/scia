import SciaCore
import Testing

struct MediaBarSwapTests {
    /// 閉じ始めはすべて手前に表示し、完了時にはすべてタイムライン内の複製に切り替える。
    @Test func closingStartsInFrontAndLandsBehindBars() {
        let start = MediaBarSwap.closing(progress: 0, handoffStart: 0.7, overlapFadeEnd: 0.3)
        #expect(start == .front)
        let end = MediaBarSwap.closing(progress: 1, handoffStart: 0.7, overlapFadeEnd: 0.3)
        #expect(end == MediaBarSwap(handoff: 1, overlapOpacity: 0))
    }

    /// バーと重なる部分は受け渡し開始の進捗までに背面へ移し、受け渡しはそれより前には開始しない。
    @Test func closingSwapsOverlapBeforeHandoff() {
        let middle = MediaBarSwap.closing(progress: 0.5, handoffStart: 0.7, overlapFadeEnd: 0.3)
        #expect(middle == MediaBarSwap(handoff: 0, overlapOpacity: 0))
    }

    /// 開くアニメーションの途中で閉じた場合は、その時点の不透明度からフェードアウトさせる。
    @Test func closingStartsFromGivenOverlapOpacity() {
        let start = MediaBarSwap.closing(progress: 0, handoffStart: 0.7, overlapFadeEnd: 0.3, startOverlapOpacity: 0.4)
        #expect(start.overlapOpacity == 0.4)
    }

    /// 受け渡し開始位置が1なら、完了の瞬間に切り替える。
    @Test func closingHandsOffAtLandingWhenStartIsOne() {
        #expect(MediaBarSwap.closing(progress: 0.99, handoffStart: 1, overlapFadeEnd: 0.3).handoff == 0)
        #expect(MediaBarSwap.closing(progress: 1, handoffStart: 1, overlapFadeEnd: 0.3).handoff == 1)
    }

    /// 開き始めはサムネイルと同じくすべてタイムライン内の複製として表示し、開ききるとすべて手前に表示する。
    @Test func openingStartsBehindBarsAndEndsInFront() {
        let start = MediaBarSwap.opening(progress: 0, handoffEnd: 0.3, overlapFadeStart: 0.7)
        #expect(start == MediaBarSwap(handoff: 1, overlapOpacity: 0))
        let end = MediaBarSwap.opening(progress: 1, handoffEnd: 0.3, overlapFadeStart: 0.7)
        #expect(end == .front)
    }

    /// 受け渡しを完了してから、バーと重なる部分を手前へ切り替える。
    @Test func openingHandsOffBeforeSwappingOverlap() {
        let middle = MediaBarSwap.opening(progress: 0.5, handoffEnd: 0.3, overlapFadeStart: 0.7)
        #expect(middle == MediaBarSwap(handoff: 0, overlapOpacity: 0))
    }

    /// バウンスして1を超えても、手前に見せたままにする。
    @Test func openingStaysInFrontWhileOvershooting() {
        #expect(MediaBarSwap.opening(progress: 1.05, handoffEnd: 0.3, overlapFadeStart: 0.7) == .front)
    }

    /// 受け渡し完了の進捗が0なら、開き始めから手前に表示する。
    @Test func openingWithoutHandoff() {
        #expect(MediaBarSwap.opening(progress: 0, handoffEnd: 0, overlapFadeStart: 0.7).handoff == 0)
    }

    /// ドラッグでつかんだ後は、その時点の状態からすべて手前へ遷移させる。
    @Test func convergingToFront() {
        let swap = MediaBarSwap(handoff: 0.75, overlapOpacity: 0.25)
        #expect(swap.converging(toFront: 0) == swap)
        #expect(swap.converging(toFront: 0.5) == MediaBarSwap(handoff: 0.375, overlapOpacity: 0.625))
        #expect(swap.converging(toFront: 1) == .front)
    }
}
