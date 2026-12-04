import SciaCore
import TextKit2Label
import UIKit

/// `LinkLabel`の文字に埋め込んだカスタム絵文字のうち、アニメーションするものを動かす。
/// UILabelは埋め込んだ画像をアニメーションさせられないため、文字の中の絵文字は同じ大きさの透明な画像に差し替えてスペースだけ確保し、
/// その位置に、Core Animationでフレームを進めるレイヤーを重ねる。フレーム更新はレンダーサーバーが受け持つため、画面外やバックグラウンドに移行したラベルでは描画されない。
/// レイヤーには全フレームを並べた1枚の画像を1度だけ渡し、表示する範囲（`contentsRect`）だけを切り替えてフレームを進める。
/// 同じ長さのアニメーションは、ラベルをまたいでも同じフレームが表示されるよう、時刻で揃えて開始する。
/// 端末の設定が動く画像を許さなければ動かさず、静止画のまま描く。
@MainActor
final class AnimatedEmojiOverlay {
    /// 動かす絵文字。`index`は文字列の中の位置。
    struct Entry {
        let index: Int
        /// レイヤーが使用している間、同じインスタンスを返せるよう参照ごと保持する。
        let animation: EmojiAnimation
        /// アニメーションするレイヤーの上に重ねる色。編集履歴で追加した絵文字を示す。
        let tint: UIColor?
        /// 再生速度の、元の速度に対する倍率。
        let rate: Double

        /// 同じ位置に同じアニメーションを同じ色と速さで描く。
        func isSame(as other: Entry) -> Bool {
            index == other.index && animation === other.animation && tint == other.tint && rate == other.rate
        }
    }

    private let store: EmojiImageStore<UIImage>
    /// アニメーション版が届いたときと、設定が変わったときに、文字を差し替え直す。
    private let onChange: @MainActor () -> Void
    /// 今の文字列にある絵文字の、元の画像のURL。届いたアニメーションがこのラベルのものかを見分ける。
    private var emojiURLs: Set<URL> = []
    /// `emojiURLs`のうち、`prepare`のときにアニメーション版が届いていたもの。
    private var animatedURLs: Set<URL> = []
    /// `emojiURLs`の絵文字を描く高さのピクセル数。再読み込みするときも、この高さで求める。
    private var pixelHeights: [URL: Int] = [:]
    private(set) var entries: [Entry] = []
    private var layers: [CALayer] = []
    /// レイヤーを作成したときの`entries`。変わっていなければ、レイヤーを作り直さずに位置だけを合わせる。
    private var layersGeneration = 0
    private var entriesGeneration = 0
    private var observers: [any NSObjectProtocol] = []

    init(store: EmojiImageStore<UIImage>, onChange: @escaping @MainActor () -> Void) {
        self.store = store
        self.onChange = onChange
        store.addListener(owner: self) { [weak self] urls in
            guard let self, !urls.isDisjoint(with: emojiURLs) else { return }
            self.onChange()
        }
        let center = NotificationCenter.default
        observers = (AnimatedImagePlayback.changeNotifications + [UIApplication.willEnterForegroundNotification]).map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // バックグラウンドから復帰したときは、バックグラウンド状態の間にレンダーサーバーがアニメーションを破棄していることがあるため、レイヤーを外して作り直させる。
                    // 同じ絵文字なら既存のレイヤーを使い続けるため、外しておかないと作り直されない。
                    if name == UIApplication.willEnterForegroundNotification {
                        self?.removeLayers()
                    }
                    // 動く画像を許すかの設定が変わったときは、動かすかどうかを決め直す。
                    self?.onChange()
                }
            }
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// `text`の、アニメーション版が届いている絵文字を透明な画像に差し替えた文字列。差し替えるものがなければ`text`をそのまま返す。
    /// まだ届いていない絵文字は読み込みを始め、届いたら`onChange`を呼ぶ。
    /// - Parameters:
    ///   - stillIndices: 動かさず、文字の中の静止画のまま描く絵文字の位置。
    ///   - displayScale: 描画先画面の1ptあたりのピクセル数。絵文字を描画する高さから、読み込むフレームの高さを決める。
    func prepare(_ text: NSAttributedString?, keepingStill stillIndices: Set<Int> = [], displayScale: CGFloat) -> NSAttributedString? {
        // 組み終えるまで前の`entries`を持っておく。先に手放すと、ストアから捨てられたアニメーションの最後の参照が切れ、再読み込みすることになるため。
        var entries: [Entry] = []
        defer {
            // セルを再描画するたびにレイヤーを作り直さないよう、同じ絵文字を同じ位置に描く場合は現在のレイヤーを使い続ける。
            if entries.count != self.entries.count || !zip(entries, self.entries).allSatisfy({ $0.isSame(as: $1) }) {
                entriesGeneration += 1
            }
            self.entries = entries
        }
        emojiURLs = []
        animatedURLs = []
        pixelHeights = [:]
        guard let text, text.length > 0, AnimatedImagePlayback.isAllowed else { return text }
        var result: NSMutableAttributedString?
        text.enumerateAttribute(.customEmoji, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let emoji = value as? CustomEmoji else { return }
            // 絵文字ごとに動かさないと選んだ絵文字は、ほかの場所で読んだアニメーションがあっても重ねない。
            let rate = text.attribute(.emojiPlaybackRate, at: range.location, effectiveRange: nil) as? Double ?? 1
            guard rate > 0 else { return }
            emojiURLs.insert(emoji.url)
            // 同じ絵文字を違う大きさで描くこともあるので、一番大きいものに合わせる。
            for index in range.location..<NSMaxRange(range) {
                guard let attachment = text.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment else { continue }
                let pixelHeight = RichTextRenderer.pixelHeight(of: attachment.bounds.height, scale: displayScale)
                pixelHeights[emoji.url] = max(pixelHeights[emoji.url] ?? 0, pixelHeight)
            }
            guard let animation = store.animation(for: emoji.url, pixelHeight: pixelHeights[emoji.url] ?? EmojiImageStore<UIImage>.pixelHeight) else { return }
            animatedURLs.insert(emoji.url)
            // 同じ絵文字が続くと1つの範囲にまとまるため、1文字ずつ差し替える。
            for index in range.location..<NSMaxRange(range) where !stillIndices.contains(index) {
                guard let attachment = text.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment else { continue }
                let placeholder = LineFittingAttachment.placeholder(replacing: attachment, image: Self.clearImage)
                let mutable = result ?? NSMutableAttributedString(attributedString: text)
                mutable.addAttribute(.attachment, value: placeholder, range: NSRange(location: index, length: 1))
                result = mutable
                entries.append(Entry(index: index, animation: animation, tint: text.attribute(.emojiTint, at: index, effectiveRange: nil) as? UIColor, rate: rate))
            }
        }
        return result ?? text
    }

    /// 今の文字列の絵文字のうち、アニメーション版が届いていないものを再読み込みする。届いていれば`onChange`を呼ぶ。
    /// 同じ中身の文字列を入れ直したときに、文字列を組み直さずに、`prepare`と同じく読めなかったアニメーション版を再読み込みするのに使う。
    func reloadMissingAnimations() {
        for url in emojiURLs.subtracting(animatedURLs) where store.animation(for: url, pixelHeight: pixelHeights[url] ?? EmojiImageStore<UIImage>.pixelHeight) != nil {
            onChange()
            return
        }
    }

    /// `entries`の絵文字を、`frames`（`entries`と同じ順の、ラベルの座標の枠）に重ねる。枠がnilの絵文字は出さない。
    func layout(in host: CALayer, frames: [CGRect?]) {
        if layersGeneration != entriesGeneration {
            rebuildLayers(in: host)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, frame) in zip(layers, frames) {
            if let frame {
                layer.frame = frame
                layer.sublayers?.forEach { tint in
                    tint.frame = layer.bounds
                    tint.mask?.frame = tint.bounds
                }
                layer.isHidden = false
            } else {
                layer.isHidden = true
            }
        }
        CATransaction.commit()
    }

    /// レイヤーを取り外す。次の`layout`で作り直す。
    func removeLayers() {
        layers.forEach { $0.removeFromSuperlayer() }
        layers = []
        layersGeneration = -1
    }

    private func rebuildLayers(in host: CALayer) {
        removeLayers()
        let scale = host.contentsScale
        layers = entries.map { entry in
            let layer = Self.makeLayer(entry.animation.image, scale: scale, rate: entry.rate)
            if let tint = entry.tint {
                let tintLayer = CALayer()
                // レイヤーはラベルのレイアウト中に作成するため、`current`はラベルのトレイトになる。作成後にライト/ダークを切り替えても、同じ絵文字ならレイヤーを使い続けるため色は前のままになるが、
                // 追加箇所の緑色は両方でほぼ同じ色なので、そのために作り直さない。
                tintLayer.backgroundColor = tint.resolvedColor(with: UITraitCollection.current).cgColor
                // 絵文字の描かれているピクセルにだけ重ねる。透明な部分にも重ねると、ラベルが塗った背景と重なって、そこだけ色が濃くなるため。
                // マスクも同じ時刻で開始するため、絵文字と同期してフレームを進める。
                tintLayer.mask = Self.makeLayer(entry.animation.image, scale: scale, rate: entry.rate)
                layer.addSublayer(tintLayer)
            }
            host.addSublayer(layer)
            return layer
        }
        layersGeneration = entriesGeneration
    }

    /// `image`をアニメーション表示するレイヤー。フレームいっぱいにアスペクト比を保って描画する。
    /// - Parameter rate: 再生速度の、元の速度に対する倍率。
    static func makeLayer(_ image: AnimatedImage, scale: CGFloat, rate: Double = 1) -> CALayer {
        let layer = CALayer()
        layer.contentsGravity = .resizeAspect
        layer.contentsScale = scale
        layer.contents = image.sheet
        layer.contentsRect = image.contentsRect(ofFrame: 0)
        layer.add(frameAnimation(of: image, rate: rate), forKey: "frames")
        return layer
    }

    /// フレームを進めるアニメーション。スプライトシート画像内の表示範囲を切り替える。
    /// 開始オフセットを現在時刻を1ループの長さで割った余りにし、同じ長さのアニメーションを同期させる。
    /// - Parameters:
    ///   - rate: 再生速度の、元の速度に対する倍率。1ループの長さをこの倍率で割る。
    ///   - mediaTime: レイヤーの時計（Core Animation時間）での現在時刻。
    static func frameAnimation(of image: AnimatedImage, rate: Double = 1, mediaTime: CFTimeInterval = AppDependencies.mediaTime()) -> CAKeyframeAnimation {
        var keyTimes: [NSNumber] = [0]
        var elapsed = 0.0
        for duration in image.durations {
            elapsed += duration
            keyTimes.append(NSNumber(value: elapsed / image.duration))
        }
        let total = image.duration / rate
        let animation = CAKeyframeAnimation(keyPath: "contentsRect")
        animation.values = (0..<image.frameCount).map { NSValue(cgRect: image.contentsRect(ofFrame: $0)) }
        // ステップごとに切り替える離散補間では、`keyTimes`の要素数をフレーム数より1つ多くし、最後を1にする。
        animation.keyTimes = keyTimes
        animation.calculationMode = .discrete
        animation.duration = total
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.timeOffset = mediaTime.truncatingRemainder(dividingBy: total)
        return animation
    }

    private static let clearImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
}
