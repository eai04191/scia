public import QuartzCore
public import Testing
#if canImport(UIKit)
import UIKit
#endif

/// レイヤー内のCore Animationの時間を停止し、テスト側から手動で進める時計。
/// アニメーションの途中で状態を確認したり次の操作を送信したりするテストで、実時間の代わりに使用する。進めた分だけアニメーションが進行し、完了したアニメーションの完了ハンドラーもその時点で呼ばれる。
/// 時間の停止はアニメーションがないタイミング（生成直後または`runUntilIdle()`の後）で行うこと。アニメーション実行中に停止すると、そのアニメーションの時間が飛ぶ。
@MainActor
public final class LayerClock {
    /// 1フレームあたりの進行時間。完了ハンドラーが次のアニメーションを開始する際、実動作と同じく前のアニメーションが終わったフレームから開始させる。
    public static let frame: TimeInterval = 1.0 / 60
    /// 完了済みアニメーションをレイヤーから削除させるために時間を流す極小の再生速度。
    private static let deliverySpeed: Float = 1e-6
    /// 完了を待機する対象は、現在時刻よりこのマージン以上前に終了したアニメーションに限る。ちょうど現在時刻に終了するアニメーションはCore Animation側で完了判定が揺らぎ、
    /// 未完了と判定されると削除を待ったままデッドロックする（レイヤーを停止した時刻に追加した0.35秒のアニメーションを1フレームずつ0.35秒まで進めた際に発生した）。
    /// そのようなアニメーションは次のフレームで確実に削除されるため、ここでは待たない。1フレームより十分短い値を指定する。
    private static let endedMargin: TimeInterval = 1e-6

    private let layer: CALayer
    /// 最後に進めたフレームで、RunLoopを回し終えたあとに集計したアニメーション状態。連続して進める際にレイヤーを再走査せず使う。
    private var census = Census()

    /// `layer`とその配下のアニメーションの時間を停止する。
    public init(freezing layer: CALayer) {
        self.layer = layer
        layer.speed = 0
        layer.timeOffset = 0
        layer.beginTime = 0
        CATransaction.flush()
    }

    /// 停止してから進めた経過時間。
    public var now: TimeInterval { layer.timeOffset }

    /// `seconds`だけ時間を進める。アニメーションが完了するフレームごとに、それまでに終了したアニメーションの完了ハンドラーが呼ばれ終えるまで待つ。何も完了しないフレームはスキップする（`framesUntilNextEnd`）。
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

    /// 現在存在する有限アニメーションのうち、最後に終了するものの1フレーム手前まで進める。途中で終了するアニメーションの完了ハンドラーは、`advance(by:)`と同様にそのフレームで呼ばれる。
    /// 完了ハンドラーが次のアニメーションを開始して最終終了時刻が延びた場合は、延びた先の1フレーム手前までさらに進める。
    /// すべてのアニメーションが終わって表示が切り替わる直前のフレームを、1フレームずつ描画せず確認するために使う。
    public func advanceToFrameBeforeLastEnd() async throws {
        // 追加直後のアニメーションはトランザクションをコミットするまで`beginTime`が0のままで終了時刻が分からないため、フラッシュして現在時刻から開始させる。
        // コミット後も`beginTime`が0のままのアニメーションは時刻0開始であるため、そのまま残り時間を計算できる。
        CATransaction.flush()
        while let remaining = Self.timeUntilEnd(in: layer, at: now, root: layer, latest: true) {
            // 終了時刻ちょうどのフレームもCore Animationが完了とみなすことがあるため、終了時刻より前のフレームで止める。
            let frames = Int(((remaining - Self.endedMargin) / Self.frame).rounded(.up))
            guard frames > 1 else { return }
            try await advance(by: Self.frame * Double(frames - 1))
        }
    }

    /// 有限アニメーションがすべてなくなるまで進める。無限に続くアニメーション（カーソルの点滅等）は待たない。
    /// 完了ハンドラーが直後に次のアニメーションを開始することがあるため、完了後ももう1フレーム進めて新規アニメーションが始まらないことを確認する。
    public func runUntilIdle(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let limit = now + 600
        var quietFrames = 0
        var first = true
        while quietFrames < 2 {
            guard now < limit else {
                Issue.record("アニメーションが終了しないままタイムアウト上限を過ぎました: \(Self.finiteAnimations(in: layer))", sourceLocation: sourceLocation)
                throw WaitHang()
            }
            try await step(by: Self.frame * Double(first ? 1 : framesUntilNextEnd(census)))
            first = false
            quietFrames = census.hasFinite ? 0 : quietFrames + 1
        }
    }

    /// `condition`を満たすまで時間を進める。画面の表示完了やクローズ完了など、アニメーション終了で変化する状態を待つために使う。
    /// `advance(by:)`と同様に何も完了しないフレームはスキップし（`framesUntilNextEnd`）、1フレームずつ進めたときと同じフレームで条件を評価する。
    public func advance(until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let limit = now + 600
        var first = true
        while !condition() {
            guard now < limit else {
                Issue.record("条件を満たさないままタイムアウト上限を過ぎました", sourceLocation: sourceLocation)
                throw WaitHang()
            }
            try await step(by: Self.frame * Double(first ? 1 : framesUntilNextEnd(Self.census(of: layer, at: now))))
            first = false
        }
    }

    /// 次にアニメーションが終了するフレームまでのフレーム数。終了するアニメーションがなければ1。
    /// 完了ハンドラー以外で停止時間中にフレーム単位で発生することはない（毎フレーム更新する処理は`ManualFrameSource`で進める）ため、
    /// 何も完了しないフレームはスキップできる。1フレームずつ進めると毎回RunLoopのアイドル待ちに実時間がかかり、長いアニメーションのテストほど遅くなるため。
    /// 到達先は、1フレームずつ進めた場合と同じく、現在からフレーム長の整数倍進んだ時点でアニメーションが`endedMargin`以上前に終了しているフレームにする。
    /// 呼び出し直後の最初のフレームはスキップしない。呼び出し前にメインキューへ入った処理は最初のフレームで実行されるまでアニメーションを開始しておらず、スキップすると開始時刻がずれるため。
    /// 追加直後のアニメーションは次のCATransactionコミット時点から開始され、それまで`beginTime`が0のままになる。
    /// そのままスキップすると開始時刻がスキップ先にずれるため、未開始アニメーションがある間は1フレームずつ進めた場合と同じく1フレームだけ進めて開始時刻を確定させる。
    private func framesUntilNextEnd(_ census: Census) -> Int {
        guard !census.hasUnstarted, let remaining = census.nextEnd else { return 1 }
        return max(1, Int(((remaining + Self.endedMargin) / Self.frame).rounded(.up)))
    }

    /// `time`（停止レイヤーの時刻）以降に終了する有限アニメーションのうち、最も早く終わるもの（`latest`がtrueなら最も遅く終わるもの）までの残り時間。完了を待たないアニメーション（`finiteAnimations`対象外）は無視する。
    /// 終了済みだが未削除のアニメーション（終了時刻が現在から`endedMargin`以内で削除を待たなかったもの）があれば0以下を返し、次のフレームで削除させる。完了後も残すアニメーション（`isRemovedOnCompletion`がfalse）は終了後に無視する。
    /// 停止レイヤーの時刻から各サブレイヤーのローカル時刻へは変換できる（`endedAnimations`と同様）が、逆変換は停止レイヤーの`speed == 0`による除算になるため、各レイヤーのローカル時刻で残り時間を計測する。
    /// 停止レイヤー配下のサブレイヤーは`speed`を変更していない前提で、その残り時間を停止レイヤー時間での長さとみなす。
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

    /// レイヤーの時間を通常再生に戻す。停止中に開始されたアニメーションは、戻した時点で完了まで進む。
    public func release() {
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
    }

    private func step(by seconds: TimeInterval) async throws {
        layer.timeOffset += seconds
        deliverEndedAnimations()
        // 完了ハンドラーとメインスレッドのキューに入った処理（キーボード通知、レイアウト後の処理等）を消化するため、最低1回RunLoopを回す。
        // 一定時間スリープして待機すると1フレームごとに実時間がかかるため、RunLoopがキュー内の処理を流し終えるまで待機する。
        // 削除を促してもRunLoop完了時点でまだレイヤーに残っているアニメーションは、再度削除を実行する。
        // 多くは少し遅れて外れるが、まれに残ったままタイムアウトまで待機してテストが落ちることがあった（投稿画面で写真ピッカーを表示する途中の0.2秒時点で、0.18秒に終わったアニメーションが残った）。
        // アプリテストでは、1回で外れないアニメーションが投稿画面のテストスイートだけで十数件あり、いずれも再実行で解消した。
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
            // 待機がタイムアウトしたときは、どのアニメーションが削除されなかったかを記録する。まれに発生するハングの原因を後から追跡できるようにするため。
            let stuck = Self.endedAnimations(in: layer, at: now)
            if !stuck.isEmpty {
                Issue.record("完了済みにもかかわらず削除されないアニメーションがあります（現在時刻 \(now)）: \(stuck)")
            }
            throw hang
        }
    }

    /// 時間を停止したままでは完了済みアニメーションが削除されず、完了ハンドラーも呼ばれない。極小の速度で時間を流して現時点までに終了したものを削除させ、即座に再停止する。
    /// 再生速度は実時間の100万分の1であるため、処理中に高負荷でブロックされても未完了のアニメーションはほとんど進まない（1秒停止しても1マイクロ秒）。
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

    /// 有限アニメーションの一覧を返す。カーソル点滅（`repeatCount == .greatestFiniteMagnitude`）、Liquid Glassの追従アニメーション（`duration`が無限）、
    /// 送信中のスピナー（`UIActivityIndicatorView`内の画像切り替えアニメーション）は終了しないため除外する。
    /// タイムラインの`UIRefreshControl`内のインジケーターも、時間停止中は不透明度アニメーションが再適用され続けて終わらないため除外する。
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

    /// レイヤー内のアニメーションを1回の走査で集計した結果。フレームごとに「完了済みで未削除のアニメーションがあるか」「有限アニメーションがあるか」「次の終了までの時間」を別々に走査せず一括で確認する。
    /// 各項目の判定基準は`endedAnimations`、`finiteAnimations`、`framesUntilNextEnd`、`timeUntilEnd`と同じ。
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

    /// `waitsForEnd`がfalseのレイヤー（`finiteAnimations`対象外のレイヤーおよびその配下）では、完了済みで未削除のアニメーションのみをカウントする。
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

    /// `time`（停止レイヤーの時刻）より`endedMargin`以上前に終了したにもかかわらず未削除のアニメーションと、その開始・終了時刻。完了ハンドラーが呼ばれると削除される。完了後も残すアニメーション（`isRemovedOnCompletion == false`）は含めない。
    private static func endedAnimations(in layer: CALayer, at time: TimeInterval, root: CALayer? = nil) -> [String] {
        let root = root ?? layer
        let local = layer.convertTime(time, from: root)
        let own = (layer.animationKeys() ?? []).compactMap { key -> String? in
            guard let animation = layer.animation(forKey: key), animation.isRemovedOnCompletion, isFinite(animation) else { return nil }
            let end = animation.beginTime + activeDuration(of: animation)
            guard end <= local - endedMargin else { return nil }
            return "\(ownerName(of: layer)).\(key)（\(type(of: animation))、開始\(animation.beginTime)、終了\(end)、レイヤー時刻\(local)）"
        }
        return own + (layer.sublayers ?? []).flatMap { endedAnimations(in: $0, at: time, root: root) }
    }

    /// アニメーション一覧の整形時に付与する、レイヤー所有者の型名。アニメーションを持つレイヤーに対してのみ生成する。
    /// 初めて型名を文字列化する際はプロトコル適合を全型から探索するため、フレームごとに全レイヤーに対して呼び出すと投稿画面の初回テストだけで0.2秒かかった。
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
