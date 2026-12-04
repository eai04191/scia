public import Foundation

/// 画面の再描画ごとに、前フレームからの経過時間を通知する。位置や速度を毎フレーム更新するアニメーションに使う。
///
/// `CADisplayLink`はターゲットを強参照するため、停止しない限り動作し続ける。
/// 所有者が先に解放されると停止できなくなるため、毎フレームのコールバックから継続可否を返し、不要になったら自身で停止する。
@MainActor
public final class FrameTicker {
    private let tick: @MainActor (CFTimeInterval) -> Bool
    private let source: any FrameSource
    private let longestElapsed: CFTimeInterval?
    public private(set) var isRunning = false

    /// - Parameters:
    ///   - source: 経過時間の送信元。テストでは実時間に依存せずアニメーションを進めるため、手動で送信するソースを渡す。
    ///   - longestElapsed: 1回に渡す経過時間の上限。フレーム落ちで間隔が空いた際に、一度に大きく進めてアニメーションが飛ぶのを防ぐ。
    ///     固定時間で完了するアニメーションのように実時間と同期させたい場合はnilにする。
    ///   - tick: 経過時間を受け取り、次フレームも継続するかを返す。所有者が解放されていればfalseを返す。
    public init(
        source: any FrameSource,
        longestElapsed: CFTimeInterval? = FrameTicker.defaultLongestElapsed,
        tick: @escaping @MainActor (CFTimeInterval) -> Bool
    ) {
        self.source = source
        self.longestElapsed = longestElapsed
        self.tick = tick
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        source.start(self)
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        source.stop(self)
    }

    /// 送信元から前フレームからの経過時間を受け取る。`longestElapsed`が指定されていればその値でクランプする。
    public func receive(elapsed: CFTimeInterval) {
        guard isRunning else { return }
        let positive = max(elapsed, 0)
        if !tick(longestElapsed.map { min(positive, $0) } ?? positive) {
            stop()
        }
    }

    /// デフォルトの1回あたりの経過時間上限（30fpsの1フレーム分）。
    public static let defaultLongestElapsed: CFTimeInterval = 1.0 / 30
}

/// `FrameTicker`に毎フレームの経過時間を送信するソース。
@MainActor
public protocol FrameSource: AnyObject {
    func start(_ ticker: FrameTicker)
    func stop(_ ticker: FrameTicker)
}
