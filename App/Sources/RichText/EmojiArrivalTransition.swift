import TextKit2Label
import UIKit

/// カスタム絵文字の画像が、読み込み中に空けていた場所に入るときの動き。
///
/// 届いた画像の幅が空けていた正方形と違うと、同じ行のあとの文字が横へずれ、折り返しが変われば次の行へ移る。
/// 新しい描画を1枚の画像にし、同じだけ動く文字のグループごとに切り出して、前の位置から新しい位置へ動かす。
/// 次の行へ移る文字は、行をまたいで動く。新しく入った絵文字は、新しい位置で薄い状態から不透明度を上げる。
/// 動かしている間は、ラベル自身の描画とアニメーション絵文字のレイヤーを隠し、切り出したスナップショットだけを見せる。
///
/// 1つの文字列の絵文字は、少しずつずれて届く。動いている途中に次の絵文字が届いたら、いま見えている位置と不透明度から、
/// 次の並びの位置へ動かし直す。打ち切って最後の位置へ飛ばすと、届くたびにアニメーションなしで動いて見えるため。
@MainActor
final class EmojiArrivalTransition {
    /// 文字が見えている位置と不透明度。
    struct Placement: Equatable {
        var frame: CGRect
        var opacity: Float
    }

    /// 切り出して動かす1グループ。
    struct Piece: Equatable {
        /// グループに入る文字の、先頭のUTF-16の位置。
        var indices: [Int]
        /// 新しい並びでの枠。ラベルの座標。
        var frame: CGRect
        /// 動き始める位置から新しい位置までの動き。
        var offset: CGPoint
        /// 動き始めるときの不透明度。新しく入った絵文字は0から不透明度を上げる。
        var startOpacity: Float
    }

    /// 動き始めるときの、文字ごとの見え方。キーは文字（書記素クラスタ）の先頭のUTF-16の位置。
    private let start: [Int: Placement]
    /// 動き始めるときの、引用の縦線の枠（`QuoteBars`）。
    private let startBars: [CGRect]
    private let duration: TimeInterval
    /// 動き始める見え方がない文字を、透明から不透明にする。編集で新しく入った文字に使う。
    private let fadesInNewCharacters: Bool
    /// 編集でなくなった文字。前の描画のスナップショットと、その大きさ、文字の枠（前の並びでの、ラベルの座標）。
    struct Leaving {
        let image: CGImage
        let size: CGSize
        let frames: [CGRect]
    }

    private let leaving: Leaving?
    private var overlay: CALayer?
    private var pieceLayers: [(piece: Piece, layer: CALayer)] = []
    /// 引用の縦線を切り出したレイヤー。
    private var barLayers: [CALayer] = []
    /// 新しい並びでの、文字ごとの枠。
    private var finalFrames: [Int: CGRect] = [:]
    private var hiddenLayers: [CALayer] = []
    private weak var label: EmojiLabel?

    /// 文字列を入れ替える前に呼ぶ。`start`は、動き始めるときの文字ごとの見え方、`startBars`は引用の縦線の枠。
    init(label: EmojiLabel, start: [Int: Placement], startBars: [CGRect], duration: TimeInterval, fadesInNewCharacters: Bool = false, newCharacterFadeDelay: Double = 0, leaving: Leaving? = nil, leavingFadeFraction: Double = 1) {
        self.label = label
        self.start = start
        self.startBars = startBars
        self.duration = duration
        self.fadesInNewCharacters = fadesInNewCharacters
        self.newCharacterFadeDelay = newCharacterFadeDelay
        self.leaving = leaving
        self.leavingFadeFraction = leavingFadeFraction
    }

    /// 編集で入った文字の不透明度を上げ始めるまでの、動きの時間に対する割合。
    private let newCharacterFadeDelay: Double
    /// 編集でなくなった文字を薄くし終えるまでの、動きの時間に対する割合。
    private let leavingFadeFraction: Double

    /// 文字の枠を、同じ行で続いているものどうしでまとめる。
    static func lineRuns(of frames: [CGRect]) -> [CGRect] {
        frames.sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }.reduce(into: []) { runs, frame in
            if let last = runs.last, abs(last.minY - frame.minY) < 0.5, frame.minX - last.maxX < 0.5 {
                runs[runs.count - 1] = last.union(frame)
            } else {
                runs.append(frame)
            }
        }
    }

    /// 動かしている途中。
    var isRunning: Bool { overlay != nil }

    /// 前の文字列を`label`の幅で並べたときの、文字ごとの見え方。`filled`は、これから画像が入る、空けていた絵文字の位置で、不透明度を0にする。
    static func placements(of text: NSAttributedString, in label: EmojiLabel, filling filled: Set<Int>) -> [Int: Placement] {
        characterFrames(of: text, in: label).reduce(into: [:]) { result, entry in
            result[entry.key] = Placement(frame: entry.value, opacity: filled.contains(entry.key) ? 0 : 1)
        }
    }

    /// 動いている途中の、いま見えている文字ごとの位置と不透明度。動いている途中に次の絵文字が届いたとき、そこから動かし直すのに使う。
    /// `filled`は、これから画像が入る、空けていた絵文字の位置で、不透明度を0にする。
    func currentPlacements(filling filled: Set<Int>) -> [Int: Placement] {
        var result: [Int: Placement] = [:]
        for (piece, layer) in pieceLayers {
            let presentation = layer.presentation()
            let position = presentation?.position ?? layer.position
            let dx = position.x - layer.position.x
            let dy = position.y - layer.position.y
            let opacity = presentation?.opacity ?? layer.opacity
            for index in piece.indices {
                guard let frame = finalFrames[index] else { continue }
                result[index] = Placement(frame: frame.offsetBy(dx: dx, dy: dy), opacity: filled.contains(index) ? 0 : opacity)
            }
        }
        return result
    }

    /// 動いている途中の、いま見えている引用の縦線の枠。動いている途中に次の絵文字が届いたとき、そこから動かし直すのに使う。
    func currentBars() -> [CGRect] {
        barLayers.map { $0.presentation()?.frame ?? $0.frame }
    }

    /// 新しい文字列を並べ終えたあとに呼び、動き始める見え方から新しい位置へ動かす。
    func start(newText: NSAttributedString) {
        guard let label, label.bounds.width > 0, label.bounds.height > 0 else { return }
        finalFrames = Self.characterFrames(of: newText, in: label)
        let pieces = Self.pieces(start: start, final: finalFrames, newOpacity: fadesInNewCharacters ? 0 : 1)
        guard !pieces.isEmpty else { return }
        label.layer.setNeedsDisplay()
        label.layer.displayIfNeeded()
        let bounds = label.bounds
        let format = UIGraphicsImageRendererFormat(for: label.traitCollection)
        // 行末をぼかすラベル（`FadingLabel`）のマスクは、スナップショットに焼き込まない。スナップショットはラベルのレイヤーの中に置くので、マスクは表示のときに一度だけかかる。
        let mask = label.layer.mask
        label.layer.mask = nil
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            label.layer.render(in: context.cgContext)
        }.cgImage
        label.layer.mask = mask
        guard let image else { return }

        let overlay = CALayer()
        overlay.frame = bounds
        // 行数を限るラベルでは、並べた範囲の外の文字まで切り出すことがあるため、ラベルの外へはみ出させない。
        // 限らないラベルでは切らない。折り返しが減ってラベルが低くなると、前の最後の行から上がってくる文字が、新しい枠の外から動き始めるため。
        overlay.masksToBounds = label.numberOfLines > 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for piece in pieces {
            let layer = CALayer()
            layer.contents = image
            layer.contentsScale = format.scale
            layer.contentsRect = CGRect(
                x: piece.frame.minX / bounds.width,
                y: piece.frame.minY / bounds.height,
                width: piece.frame.width / bounds.width,
                height: piece.frame.height / bounds.height
            )
            layer.frame = piece.frame
            overlay.addSublayer(layer)
            pieceLayers.append((piece, layer))
            if piece.startOpacity < 1 {
                if fadesInNewCharacters {
                    // 編集で入った文字の場所は、前の文字が通ってから空く。通り終えるまで透明のままにし、残りの時間で不透明度を上げる。
                    // 始めから不透明度を上げると、動いている前の文字と、同じ場所で重なって見える。
                    let fade = CAKeyframeAnimation(keyPath: "opacity")
                    fade.values = [piece.startOpacity, piece.startOpacity, 1]
                    fade.keyTimes = [0, NSNumber(value: newCharacterFadeDelay), 1]
                    fade.duration = duration
                    layer.add(fade, forKey: "fadeIn")
                } else {
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = piece.startOpacity
                    fade.toValue = 1
                    fade.duration = duration
                    fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    layer.add(fade, forKey: "fadeIn")
                }
            }
            if piece.offset != .zero {
                // 下の行を動かすタイムラインの動き（`TimelineViewController.reconfigureShiftingRowsBelow`）と同じスプリングにし、行と文字の動きをそろえる。
                let move = CASpringAnimation.rowSpring(keyPath: "position", duration: duration)
                move.fromValue = CGPoint(x: layer.position.x - piece.offset.x, y: layer.position.y - piece.offset.y)
                move.toValue = layer.position
                layer.add(move, forKey: "move")
            }
        }
        // 編集でなくなった文字は、前の描画のスナップショットから切り出して前の位置に置き、薄くして消す。
        if let leaving, leaving.size.width > 0, leaving.size.height > 0 {
            for run in Self.lineRuns(of: leaving.frames) {
                let layer = CALayer()
                layer.contents = leaving.image
                layer.contentsScale = format.scale
                layer.contentsRect = CGRect(
                    x: run.minX / leaving.size.width,
                    y: run.minY / leaving.size.height,
                    width: run.width / leaving.size.width,
                    height: run.height / leaving.size.height
                )
                layer.frame = run
                layer.opacity = 0
                overlay.addSublayer(layer)
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.duration = duration * leavingFadeFraction
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(fade, forKey: "fadeOut")
            }
        }
        // 引用の縦線は、文字の枠の外（インデントの中）にあるので、文字とは別に切り出す。ラベル自身の描画を隠すため、切り出さないと動きの間だけ消える。
        // 折り返しが変わって行数が変われば、線の長さも変わるので、文字と同じスプリングで前の枠から伸び縮みさせる。線は一色なので、スナップショットを伸ばしてよい。
        let bars = label.quoteBarFrames()
        for (index, bar) in bars.enumerated() where !bar.isEmpty {
            let layer = CALayer()
            layer.contents = image
            layer.contentsScale = format.scale
            layer.contentsRect = CGRect(x: bar.minX / bounds.width, y: bar.minY / bounds.height, width: bar.width / bounds.width, height: bar.height / bounds.height)
            layer.frame = bar
            overlay.addSublayer(layer)
            barLayers.append(layer)
            guard startBars.count == bars.count, startBars[index] != bar else { continue }
            let from = startBars[index]
            let resize = CASpringAnimation.rowSpring(keyPath: "bounds", duration: duration)
            resize.fromValue = CGRect(origin: .zero, size: from.size)
            resize.toValue = layer.bounds
            let move = CASpringAnimation.rowSpring(keyPath: "position", duration: duration)
            move.fromValue = CGPoint(x: from.midX, y: from.midY)
            move.toValue = layer.position
            layer.add(resize, forKey: "resize")
            layer.add(move, forKey: "move")
        }
        // どのグループも同じ時間で動くので、時間を測るためだけの動きを足し、その終わりで外す。スプリングが止まるまで待つ。
        // 外側の再描画の中で始めるため、CATransactionの完了は動きの終わりを待たずに呼ばれる（シミュレーターで確かめた）。
        let timer = CABasicAnimation(keyPath: "opacity")
        timer.fromValue = 1
        timer.toValue = 1
        timer.duration = CASpringAnimation.rowSpring(keyPath: "position", duration: duration).settlingDuration
        timer.delegate = Completion { [weak self, weak overlay] finished in
            guard let self, let overlay, self.overlay === overlay else { return }
            self.finish()
        }
        overlay.add(timer, forKey: "duration")
        // ラベル自身の描画（文字の中の静止画を含む）と、アニメーション絵文字のレイヤーを隠す。スナップショットに描き込んであるため。
        label.layer.contentsRect = .zero
        label.layer.addSublayer(overlay)
        self.overlay = overlay
        hideLabelLayers()
        CATransaction.commit()
    }

    /// ラベルのレイヤーのサブレイヤーのうち、スナップショット以外を隠す。動いている途中にアニメーション絵文字が届くと、ラベルが再レイアウトしてレイヤーを出し直すため、
    /// 並べ直すたびに呼ぶ。
    func hideLabelLayers() {
        guard let overlay, let label else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in label.layer.sublayers ?? [] where layer !== overlay && !layer.isHidden {
            layer.isHidden = true
            hiddenLayers.append(layer)
        }
        CATransaction.commit()
    }

    /// 動きを終え、ラベル自身の描画に戻す。使い回された行で別の文字列に替わったときも呼ぶ。
    func finish() {
        guard let overlay else { return }
        self.overlay = nil
        pieceLayers = []
        barLayers = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.removeFromSuperlayer()
        hiddenLayers.forEach { $0.isHidden = false }
        hiddenLayers = []
        label?.layer.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        CATransaction.commit()
    }

    /// 動きの終わりを受け取る。
    @MainActor
    private final class Completion: NSObject, @MainActor CAAnimationDelegate {
        private let handler: (Bool) -> Void

        init(_ handler: @escaping (Bool) -> Void) {
            self.handler = handler
        }

        func animationDidStop(_ animation: CAAnimation, finished: Bool) {
            handler(finished)
        }
    }

    /// 文字を、同じ行に並び、同じだけ動き、同じ不透明度から始まる、続いた文字のグループに分ける。動き始める見え方がない文字（並べた範囲の外）は動かさない。
    /// - Parameter newOpacity: 動き始める見え方がない文字の、動き始めるときの不透明度。
    static func pieces(start: [Int: Placement], final: [Int: CGRect], newOpacity: Float = 1) -> [Piece] {
        var pieces: [Piece] = []
        var current: Piece?
        for index in final.keys.sorted() {
            guard let frame = final[index] else { continue }
            let from = start[index]
            let offset = from.map { CGPoint(x: frame.minX - $0.frame.minX, y: frame.minY - $0.frame.minY) } ?? .zero
            let opacity = from?.opacity ?? newOpacity
            if var piece = current, piece.startOpacity == opacity,
               abs(piece.offset.x - offset.x) < 0.5, abs(piece.offset.y - offset.y) < 0.5,
               abs(piece.frame.minY - frame.minY) < 0.5 {
                piece.frame = piece.frame.union(frame)
                piece.indices.append(index)
                current = piece
                continue
            }
            if let current { pieces.append(current) }
            current = Piece(indices: [index], frame: frame, offset: offset, startOpacity: opacity)
        }
        if let current { pieces.append(current) }
        return pieces
    }

    /// 文字ごとの、`label`の幅で並べたときの枠。
    static func characterFrames(of text: NSAttributedString, in label: EmojiLabel) -> [Int: CGRect] {
        let layout = label.textLayout(of: text)
        let string = text.string as NSString
        var frames: [Int: CGRect] = [:]
        var index = 0
        while index < string.length {
            let cluster = string.rangeOfComposedCharacterSequence(at: index)
            if let frame = label.characterFrame(at: index, in: text, contentStorage: layout.contentStorage, layoutManager: layout.layoutManager), !frame.isEmpty {
                frames[index] = frame
            }
            index = cluster.location + cluster.length
        }
        return frames
    }
}
