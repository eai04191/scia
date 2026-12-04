public import Foundation

/// 0から1へ向かうスプリングの進捗。UIKitの`UISpringTimingParameters(duration:bounce:initialVelocity:)`と同じ定義。
///
/// アニメーションの途中で目標位置が変わる動き（閉じる途中にタイムラインがスクロールされ、戻り先のサムネイルが移動するなど）は、
/// UIKitのアニメーションでは目標位置を再設定できないため、毎フレームこの進捗で始点と現在の目標位置の間を補間する。
public struct SpringCurve: Sendable, Equatable {
    /// バウンスしない場合に、おおむね目標へ到達するまでの時間。
    public let duration: TimeInterval
    /// 0でバウンスせずに停止し、値が大きいほどオーバーシュートしてから戻る。
    public let bounce: Double
    /// 開始時の進捗の速度（1秒あたり）。スワイプして指を離したときの速度を引き継ぐために使う。
    public let initialVelocity: Double

    public init(duration: TimeInterval, bounce: Double, initialVelocity: Double = 0) {
        precondition(duration > 0, "スプリングの時間は正の値にします")
        precondition((0..<1).contains(bounce), "bounceは0以上1未満にします")
        self.duration = duration
        self.bounce = bounce
        self.initialVelocity = initialVelocity
    }

    /// スワイプして指を離したときの速度（pt/秒）を、`start`から`target`へ向かう進捗の速度に変換する。
    ///
    /// 目標へ向かう方向の成分だけを使い、目標から離れる方向にスワイプした分は捨てる。離れる方向の速度を引き継ぐと、
    /// 一度目標と反対へ流れてから戻り、スワイプした方向と違う動きに見える。
    /// 速すぎるスワイプでは、バウンスしない設定でも目標を越えてしまうため、バウンスしないスプリングがオーバーシュートしない上限（角振動数）で抑える。
    public static func initialVelocity(
        releaseVelocity: (x: Double, y: Double),
        from start: (x: Double, y: Double),
        to target: (x: Double, y: Double),
        duration: TimeInterval
    ) -> Double {
        // ジェスチャーの速度はNaNや無限大になることがある（最後の移動と指を離した時刻が同じ場合、距離を0で割るため）。
        // NaNは下のクランプ処理をすり抜け、開始時から進捗をNaNにしてクラッシュさせるため、引き継がない。
        guard releaseVelocity.x.isFinite, releaseVelocity.y.isFinite else { return 0 }
        let distance = (x: target.x - start.x, y: target.y - start.y)
        let squaredLength = distance.x * distance.x + distance.y * distance.y
        guard squaredLength > 1 else { return 0 }
        let toward = (releaseVelocity.x * distance.x + releaseVelocity.y * distance.y) / squaredLength
        return min(max(toward, 0), 2 * Double.pi / duration)
    }

    /// 経過時間`time`での進捗。0から始まり、1に近づく。バウンスする場合は1を超えることがある。
    public func value(at time: TimeInterval) -> Double {
        guard time > 0 else { return 0 }
        let angularFrequency = 2 * Double.pi / duration
        let dampingRatio = 1 - bounce
        // 残りの割合（1から進捗を引いたもの）を、1から始まり初速が`-initialVelocity`のスプリングとして解く。
        if dampingRatio >= 1 {
            return 1 - exp(-angularFrequency * time) * (1 + (angularFrequency - initialVelocity) * time)
        }
        let decay = dampingRatio * angularFrequency
        let dampedFrequency = angularFrequency * (1 - dampingRatio * dampingRatio).squareRoot()
        return 1 - exp(-decay * time) * (cos(dampedFrequency * time) + (decay - initialVelocity) / dampedFrequency * sin(dampedFrequency * time))
    }

    /// 視覚的に区別できないほど1に近づき、アニメーションを終了してよいか。
    public func isSettled(at time: TimeInterval) -> Bool {
        time >= duration && abs(1 - value(at: time)) < 0.001
            || time >= duration * 4
    }
}
