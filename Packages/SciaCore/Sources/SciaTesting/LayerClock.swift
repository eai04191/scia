public import QuartzCore
public import Testing
#if canImport(UIKit)
import UIKit
#endif

/// 層の中の動き（Core Animation）の時間を止め、テストが手で進める時計。
/// 動きの途中で状態を見たり次の操作を送ったりするテストで、実際の時間の代わりに使う。進めた分だけ動きが進み、終わった動きの終わりの処理もその時点で呼ばれる。
/// 止めるのは、動きがないとき（作った直後か`runUntilIdle()`のあと）にする。動いている途中に止めると、その動きの時間が飛ぶ。
@MainActor
public final class LayerClock {
    /// 1回に進める長さ。終わりの処理が次の動きを始めるとき、実際の動きと同じく、前の動きが終わったコマから始めさせる。
    public static let frame: TimeInterval = 1.0 / 60
    /// 終わった動きを外させるときに、時間を流す速さ。
    private static let deliverySpeed: Float = 1e-6
    /// 終わりを待つのは、今よりこれだけ前に終わった動きに限る。今ちょうどに終わる動きは、Core Animationが終わったとみなすかどうかが揺れ、
    /// 終わっていないとみなされると、外させようとしても外れないまま待ち続けて止まる（層を止めた時間に足した0.35秒の動きを、1コマずつ0.35まで進めたときに起きた）。
    /// そうした動きは、次のコマで確実に外れるので待たない。1コマより十分短くする。
    private static let endedMargin: TimeInterval = 1e-6

    private let layer: CALayer
    /// 最後に進めたコマで、RunLoopを流し終えたあとに数えた動き。続けて進めるときに、層を数え直さずに使う。
    private var census = Census()

    /// `layer`とその中の動きの時間を止める。
    public init(freezing layer: CALayer) {
        self.layer = layer
        layer.speed = 0
        layer.timeOffset = 0
        layer.beginTime = 0
        CATransaction.flush()
    }

    /// 止めてから進めた長さ。
    public var now: TimeInterval { layer.timeOffset }

    /// `seconds`だけ進める。動きが終わるコマごとに、そこまでに終わった動きの終わりの処理が呼ばれ終えるまで待つ。何も終わらないコマは飛ばす（`framesUntilNextEnd`）。
    public func advance(by seconds: TimeInterval) async throws {
        var remaining = seconds
        var first = true
        repeat {
            let length = min(Self.frame * Double(first ? 1 : framesUntilNextEnd(census)), remaining)
            first = false
            try await step(by: length)
            remaining -= length
        } while remaining > 1e-9
    }

    /// 今ある終わりのある動きのうち、最後に終わるもののコマの1つ手前まで進める。途中で終わる動きの終わりの処理は、`advance(by:)`と同じくそのコマで呼ばれる。
    /// 終わりの処理が次の動きを始めて最後の終わりが延びたら、延びた先の1つ手前まで進め直す。
    /// 動きがすべて終わって見え方が替わる直前のコマを、1コマずつ進めて描かずに見るのに使う。
    public func advanceToFrameBeforeLastEnd() async throws {
        // 足したばかりの動きは、コミットするまで始まりの時間（`beginTime`）が0のままで、終わりが分からない。今の時間で始めさせる。
        // コミットしたあとに0のままの動きは、時間0で始まった動きなので、そのまま終わりを測れる。
        CATransaction.flush()
        while let remaining = Self.timeUntilEnd(in: layer, at: now, root: layer, latest: true) {
            // 終わる時点ちょうどのコマも、Core Animationが終わったとみなすことがあるので、終わる時点より前のコマで止める。
            let frames = Int(((remaining - Self.endedMargin) / Self.frame).rounded(.up))
            guard frames > 1 else { return }
            try await advance(by: Self.frame * Double(frames - 1))
        }
    }

    /// 終わりのある動きがなくなるまで進める。止まらない動き（カーソルの点滅など）は待たない。
    /// 終わりの処理がすぐ次の動きを始めることがあるので、そのあともう1コマ進めて、動きが始まらないことを確かめる。
    public func runUntilIdle(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let limit = now + 600
        var quietFrames = 0
        var first = true
        while quietFrames < 2 {
            guard now < limit else {
                Issue.record("動きが止まらないまま、固まったとみなす上限を過ぎました: \(Self.finiteAnimations(in: layer))", sourceLocation: sourceLocation)
                throw WaitHang()
            }
            try await step(by: Self.frame * Double(first ? 1 : framesUntilNextEnd(census)))
            first = false
            quietFrames = census.hasFinite ? 0 : quietFrames + 1
        }
    }

    /// `condition`を満たすまで進める。画面を出し終える、閉じ終えるのように、動きの終わりで変わる状態を待つのに使う。
    /// `advance(by:)`と同じく、何も終わらないコマは飛ばし（`framesUntilNextEnd`）、1コマずつ進めたときと同じコマで条件を確かめる。
    public func advance(until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let limit = now + 600
        var first = true
        while !condition() {
            guard now < limit else {
                Issue.record("条件を満たさないまま、固まったとみなす上限を過ぎました", sourceLocation: sourceLocation)
                throw WaitHang()
            }
            try await step(by: Self.frame * Double(first ? 1 : framesUntilNextEnd(Self.census(of: layer, at: now))))
            first = false
        }
    }

    /// 次に動きが終わるコマまでのコマ数。終わる動きがなければ1。
    /// 動きの終わりの処理のほかには、止めた時間の中でコマごとに起きることはない（毎フレーム進める動きは`ManualFrameSource`で進める）ので、
    /// 何も終わらないコマは飛ばしてよい。1コマずつ進めると、コマごとにRunLoopが手すきになるのを待つ実際の時間がかかり、動きの長いテストほど遅くなるため。
    /// 着くのは、1コマずつ進めたときと同じく、今からコマの長さの倍数だけ進んだ時点で、動きが`endedMargin`以上前に終わったコマにする。
    /// 呼び出しの最初のコマは飛ばさない。呼ぶ前にメインキューに入った処理は、最初のコマで流れるまで動きを始めておらず、飛ばすと始まりがずれるため。
    /// 足したばかりの動きは、次にCATransactionをコミットした時点から始まり、それまで始まりの時間（`beginTime`）が0のままになる。
    /// そのまま飛ばすと、動きの始まりが飛んだ先にずれるので、始まりの決まっていない動きがあるうちは、1コマずつ進めたときと同じく1コマだけ進めて始まりを決める。
    private func framesUntilNextEnd(_ census: Census) -> Int {
        guard !census.hasUnstarted, let remaining = census.nextEnd else { return 1 }
        return max(1, Int(((remaining + Self.endedMargin) / Self.frame).rounded(.up)))
    }

    /// `time`（止めた層の時間）のあとに終わる、終わりのある動きのうち、いちばん早く終わるもの（`latest`なら、いちばん遅く終わるもの）までの長さ。終わるのを待たない動き（`finiteAnimations`に含めないもの）は見ない。
    /// 終わったのにまだ外れていない動き（終わりが今からendedMargin以内で、外させなかったもの）があれば、0以下を返して次のコマで外させる。終わっても残す動き（`isRemovedOnCompletion`がfalse）は、終わったら見ない。
    /// 止めた層の時間から各層の時間へは直せる（`endedAnimations`と同じ）が、逆向きは止めた層の速さ0で割ることになるので、各層の時間で残りの長さを測る。
    /// 止めた層の中の層は速さを変えていない前提で、その長さを止めた層の時間の長さとみなす。
    private static func timeUntilEnd(in layer: CALayer, at time: TimeInterval, root: CALayer, latest: Bool) -> TimeInterval? {
        #if canImport(UIKit)
        if layer.delegate is UIActivityIndicatorView || layer.delegate is UIRefreshControl { return nil }
        #endif
        let local = layer.convertTime(time, from: root)
        let own = (layer.animationKeys() ?? []).compactMap { key -> TimeInterval? in
            guard let animation = layer.animation(forKey: key), isFinite(animation) else { return nil }
            let remaining = animation.beginTime + activeDuration(of: animation) - local
            return remaining > 0 || animation.isRemovedOnCompletion ? remaining : nil
        }
        let nested = (layer.sublayers ?? []).compactMap { timeUntilEnd(in: $0, at: time, root: root, latest: latest) }
        return latest ? (own + nested).max() : (own + nested).min()
    }

    /// 時間を戻す。止めている間に始めた動きは、戻したとたんに終わりまで進む。
    public func release() {
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
    }

    private func step(by seconds: TimeInterval) async throws {
        layer.timeOffset += seconds
        deliverEndedAnimations()
        // 終わりの処理と、メインスレッドのキューに入った処理（キーボードの通知、レイアウトのあとの処理など）を流す。少なくとも1回はRunLoopを回す。
        // 時間を置いて流れるのを待つと、1コマごとに実際の時間がかかるので、RunLoopがキューに入った処理を流し終えるところまで回す。
        // 外させても、RunLoopを流し終えた時点で外れていない動きは、もう一度外させる。
        // 多くはあとから少し遅れて外れるが、ときどき外れないまま残り、やり直さないと固まったとみなす上限まで待って落ちた（投稿欄で写真のピッカーを出す途中の0.2秒で、0.18秒に終わった動きが残った）。
        // アプリのテストでは、1回で外れない動きが投稿欄のスイートだけで十数回あり、どれもやり直すと外れた。
        do {
            try await waitUntil {
                try await waitUntilMainRunLoopIsIdle()
                let census = Self.census(of: layer, at: now)
                guard census.hasEnded else {
                    self.census = census
                    return true
                }
                deliverEndedAnimations()
                return false
            }
        } catch let hang as WaitHang {
            // 待つのを打ち切ったときは、どの動きが外れなかったかを残す。たまに起きる止まり方の原因を、次に起きたときに追えるようにする。
            let stuck = Self.endedAnimations(in: layer, at: now)
            if !stuck.isEmpty {
                Issue.record("終わったはずなのに外れない動きがあります（今の時間\(now)）: \(stuck)")
            }
            throw hang
        }
    }

    /// 止めたままでは、終わった動きが外れず、終わりの処理も呼ばれない。ごく遅く時間を流して、今の時点までに終わったものを外させ、すぐ止め直す。
    /// 流す速さは実際の時間の100万分の1なので、流している間に負荷で止められても、まだ終わっていない動きはほとんど進まない（1秒止められて1マイクロ秒）。
    private func deliverEndedAnimations() {
        let target = layer.timeOffset
        layer.speed = Self.deliverySpeed
        layer.beginTime = layer.superlayer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()
        layer.timeOffset = target
        CATransaction.flush()
        layer.speed = 0
        layer.beginTime = 0
        layer.timeOffset = target
        CATransaction.flush()
    }

    /// 終わりのある動きの名前。入力欄のカーソルの点滅（`repeatCount`が`greatestFiniteMagnitude`）、Liquid Glassがほかの層に合わせ続ける動き（`duration`が無限）、
    /// 送信中のくるくる（`UIActivityIndicatorView`の中の絵の差し替え）は、待っても終わらないので含めない。
    /// タイムラインの更新コントロール（`UIRefreshControl`）の中のインジケーターも、時間を止めている間は不透明度の動きを掛け直し続けて終わらないので含めない。
    public static func finiteAnimations(in layer: CALayer) -> [String] {
        #if canImport(UIKit)
        if layer.delegate is UIActivityIndicatorView || layer.delegate is UIRefreshControl { return [] }
        #endif
        let own = (layer.animationKeys() ?? []).filter { key in
            guard let animation = layer.animation(forKey: key) else { return false }
            return isFinite(animation)
        }
        return own.map { "\(ownerName(of: layer)).\($0)" } + (layer.sublayers ?? []).flatMap(finiteAnimations(in:))
    }

    /// 層の中の動きを1回たどって数えたもの。コマごとに、終わったのに外れていない動きがあるか、終わりのある動きがあるか、次の終わりまでの長さを、別々にたどらずに見る。
    /// 終わったかは`endedAnimations`、終わりのある動きは`finiteAnimations`、始まりの決まっていない動きは`framesUntilNextEnd`、次の終わりは`timeUntilEnd`と同じ決まりで数える。
    private struct Census {
        var hasEnded = false
        var hasFinite = false
        var hasUnstarted = false
        var nextEnd: TimeInterval?
    }

    private static func census(of layer: CALayer, at time: TimeInterval) -> Census {
        var census = Census()
        count(layer, at: time, root: layer, waitsForEnd: true, into: &census)
        return census
    }

    /// `waitsForEnd`がfalseの層（`finiteAnimations`に含めない層とその中）では、終わったのに外れていない動きだけを数える。
    private static func count(_ layer: CALayer, at time: TimeInterval, root: CALayer, waitsForEnd: Bool, into census: inout Census) {
        var waitsForEnd = waitsForEnd
        #if canImport(UIKit)
        if layer.delegate is UIActivityIndicatorView || layer.delegate is UIRefreshControl { waitsForEnd = false }
        #endif
        let local = layer.convertTime(time, from: root)
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key), isFinite(animation) else { continue }
            let end = animation.beginTime + activeDuration(of: animation)
            if animation.isRemovedOnCompletion, end <= local - endedMargin { census.hasEnded = true }
            guard waitsForEnd else { continue }
            census.hasFinite = true
            if animation.beginTime == 0 { census.hasUnstarted = true }
            let remaining = end - local
            if remaining > 0 || animation.isRemovedOnCompletion { census.nextEnd = min(census.nextEnd ?? remaining, remaining) }
        }
        for sublayer in layer.sublayers ?? [] { count(sublayer, at: time, root: root, waitsForEnd: waitsForEnd, into: &census) }
    }

    /// `time`（止めた層の時間）より`endedMargin`以上前に終わったのに、まだ外れていない動きと、その始まりと終わりの時間。終わりの処理が呼ばれると外れる。終わっても残す動き（`isRemovedOnCompletion`がfalse）は含めない。
    private static func endedAnimations(in layer: CALayer, at time: TimeInterval, root: CALayer? = nil) -> [String] {
        let root = root ?? layer
        let local = layer.convertTime(time, from: root)
        let own = (layer.animationKeys() ?? []).compactMap { key -> String? in
            guard let animation = layer.animation(forKey: key), animation.isRemovedOnCompletion, isFinite(animation) else { return nil }
            let end = animation.beginTime + activeDuration(of: animation)
            guard end <= local - endedMargin else { return nil }
            return "\(ownerName(of: layer)).\(key)（\(type(of: animation))、始まり\(animation.beginTime)、終わり\(end)、層の時間\(local)）"
        }
        return own + (layer.sublayers ?? []).flatMap { endedAnimations(in: $0, at: time, root: root) }
    }

    /// 動きを並べるときに添える、層の持ち主の型の名前。動きのある層でだけ作る。
    /// 型の名前を初めて文字列にするときは、プロトコルへの適合をすべての型から探すので、コマごとにすべての層で作ると、投稿欄の最初のテストで0.2秒かかった。
    private static func ownerName(of layer: CALayer) -> String {
        layer.delegate.map { String(describing: type(of: $0)) } ?? String(describing: type(of: layer))
    }

    private static func isFinite(_ animation: CAAnimation) -> Bool {
        animation.duration.isFinite && animation.repeatCount < .greatestFiniteMagnitude && animation.repeatDuration.isFinite
    }

    private static func activeDuration(of animation: CAAnimation) -> TimeInterval {
        let once = animation.duration * (animation.autoreverses ? 2 : 1)
        if animation.repeatDuration > 0 { return animation.repeatDuration }
        return once * Double(max(animation.repeatCount, 1))
    }
}
