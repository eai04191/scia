import QuartzCore
import UIKit

/// UIKitの`UIView.animate(withDuration:delay:usingSpringWithDamping:initialSpringVelocity:)`が内部で生成するスプリング。
/// 各係数（mass・stiffness・damping）は、UIKit自身に一度アニメーションを作成させて読み取る。UIKitがdurationと減衰比から係数を算出する計算式は非公開のため。
/// 同じ係数の進捗曲線を自前で計算してキーフレームアニメーションにすることで、UIKitでは直接アニメーションできない値（背景に追従するコンテンツ位置など）にも同じ動きを適用する。
/// 追従対象のアニメーションをSwiftUIのスプリングへ置き換える場合は、この計算も合わせて置き換えること。片方だけ変更すると追従する値がずれる。
struct UIKitSpring: Equatable {
    let mass: Double
    let stiffness: Double
    let damping: Double
    /// UIKitが算出したアニメーションの継続時間。スプリングはこの時間でおおむね落ち着く。
    let duration: TimeInterval

    /// `duration`と`dampingRatio`からUIKitが生成するスプリングを取得する。取得できなければクラッシュさせ、UIKitの仕様変更にすぐ気づけるようにする。
    @MainActor
    static func make(duration: TimeInterval, dampingRatio: CGFloat) -> UIKitSpring {
        let key = Key(duration: duration, dampingRatio: dampingRatio)
        if let cached = cache[key] { return cached }
        let probe = UIView()
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: dampingRatio, initialSpringVelocity: 0, options: []) {
            probe.alpha = 0.5
        }
        guard let animation = probe.layer.animation(forKey: "opacity") as? CASpringAnimation else {
            preconditionFailure("UIKitのスプリングのアニメーションを読めません")
        }
        let spring = UIKitSpring(mass: animation.mass, stiffness: animation.stiffness, damping: animation.damping, duration: animation.duration)
        probe.layer.removeAllAnimations()
        cache[key] = spring
        return spring
    }

    private struct Key: Hashable {
        let duration: TimeInterval
        let dampingRatio: CGFloat
    }

    @MainActor private static var cache: [Key: UIKitSpring] = [:]

    /// 経過時間`time`における進捗（0から始まり1に落ち着く、バウンス時は1を超えることがある）。
    /// 初速0で、残りの割合を1から0へ向かう減衰振動として解く（`CASpringAnimation`と同じ運動方程式）。
    func progress(at time: TimeInterval) -> Double {
        guard time > 0 else { return 0 }
        guard time < duration else { return 1 }
        let naturalFrequency = (stiffness / mass).squareRoot()
        let ratio = damping / (2 * (stiffness * mass).squareRoot())
        let remaining: Double
        if ratio < 1 {
            let dampedFrequency = naturalFrequency * (1 - ratio * ratio).squareRoot()
            remaining = exp(-ratio * naturalFrequency * time)
                * (cos(dampedFrequency * time) + ratio * naturalFrequency / dampedFrequency * sin(dampedFrequency * time))
        } else if ratio == 1 {
            remaining = exp(-naturalFrequency * time) * (1 + naturalFrequency * time)
        } else {
            let root = (ratio * ratio - 1).squareRoot()
            let fast = -naturalFrequency * (ratio + root)
            let slow = -naturalFrequency * (ratio - root)
            remaining = (fast * exp(slow * time) - slow * exp(fast * time)) / (fast - slow)
        }
        return 1 - remaining
    }
}
