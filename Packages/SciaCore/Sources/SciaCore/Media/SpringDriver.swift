public import CoreGraphics
import Foundation

/// スプリングの進捗を、画面の再描画ごとに通知する。複製の位置と、マスクのようにUIKitのアニメーションで動かせない表示を、同じフレームに同期させるために使う。
@MainActor
public final class SpringDriver {
    private let spring: SpringCurve
    private let source: any FrameSource
    private let update: @MainActor (CGFloat) -> Void
    private let completion: @MainActor () -> Void
    private let longestElapsed: CFTimeInterval?
    /// アニメーション開始からの経過時間。
    private var time: CFTimeInterval = 0
    private var ticker: FrameTicker?

    /// - Parameters:
    ///   - source: 経過時間を通知するフレームソース。テストでは実時間に依存せずアニメーションを進めるため、手動で進めるソースを渡す。
    ///   - update: 進捗を受け取るクロージャ。0から始まり1に落ち着く。バウンスする場合は1を超えることがある。
    ///   - completion: 静止したときに呼ばれる。`stop`で停止したときは呼ばれない。
    ///   - longestElapsed: 1フレームで進める経過時間の上限。nilの場合は、フレーム遅延で間隔が空いても実時間で進め、所定の時間で完了させる。
    ///     上限を指定すると、間隔が空いたときに一度に大きく進まず、その分だけ完了が遅れる。
    public init(
        spring: SpringCurve,
        source: any FrameSource,
        longestElapsed: CFTimeInterval? = nil,
        update: @escaping @MainActor (CGFloat) -> Void,
        completion: @escaping @MainActor () -> Void
    ) {
        self.spring = spring
        self.source = source
        self.update = update
        self.completion = completion
        self.longestElapsed = longestElapsed
    }

    /// 初期進捗を即座に通知してから開始する。
    public func start() {
        ticker?.stop()
        time = 0
        // 上限が指定されていない場合、スプリングは所定の時間で完了するため、フレーム遅延で間隔が空いても経過時間を切り詰めず、描画時刻と同期させる。
        // 所有者が参照を手放しても完了または停止するまで動作し続けるよう、動作中はselfを強参照で保持する。停止時に`ticker`を解放して循環参照を解消する。
        let ticker = FrameTicker(source: source, longestElapsed: longestElapsed) { elapsed in
            self.step(elapsed: elapsed)
        }
        self.ticker = ticker
        ticker.start()
        update(0)
    }

    /// 停止した時点の表示状態のまま残す。
    public func stop() {
        ticker?.stop()
        ticker = nil
    }

    private func step(elapsed: CFTimeInterval) -> Bool {
        time += elapsed
        update(CGFloat(spring.value(at: time)))
        guard spring.isSettled(at: time) else { return true }
        stop()
        completion()
        return false
    }
}
