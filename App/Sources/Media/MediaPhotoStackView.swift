import Observation
import SciaCore
import UIKit

/// タイムラインで本文の右に出す添付ファイル。投稿欄のカプセルと同じく紙焼きの写真に見立てて重ね、一辺の正方形の中に、回した写真の角まで収める。
/// 1つだけでも写真にする。傾けるときは3枚目まで、傾けないときは4枚目までを重ね、それより後ろはいちばん奥の写真の下に隠れているものとする。
/// 傾けないときは、手で置いた写真の見立てをやめ、`rectangle.stack`を上下逆にした形で重ねる。奥の写真は手前の写真の下に隠れているだけの写真として扱い、
/// 奥へ行くほど同じ割合ずつ小さくし、同じ幅ずつ下からのぞかせ、少しずつ暗くする。奥の写真は中身を描かず紙だけにし、のぞく部分に中身の色を出さない。
/// 左右にはずらさず、投稿ごとにばらつかせない。
/// 回す角度、ずらす量、影の不透明度はタイムラインのチューニングで決め、フチの太さ、radius、影の広がりは、写真の大きさによらずカプセルの写真と同じにする。
/// どこを選択しても1枚目から開き、メニューも1枚目のものを出す。奥の写真はほとんど隠れていて、1枚ずつ選択できないため。
///
/// 閲覧注意などでぼかすときは、写真のフチと重なりはそのまま見せ、中の画像を読まずにblurhashで描いて、リンクカードのサムネイルと同じ薄い素材を重ねる。
/// 写真は小さく文字が入りきらないため、手前の写真にだけ目のアイコンを出す。
@MainActor
final class MediaPhotoStackView: PhotoStackView {
    private let tuning: TuningStore
    /// チューニングで決めた基準の置き方。ずらす量は写真の一辺に対する割合。
    private var basePlacements: [PhotoStackPlacement] = []
    /// 投稿ごとにばらつかせる、角度（度）とずらす量（写真の一辺に対する割合）の幅。
    private var variation = (rotation: 0.0, offset: 0.0)
    /// ばらつきを決める投稿のID。nilならばらつかせない。
    private var seed: String?
    /// 写真を傾ける。falseなら、どの写真もまっすぐに置く。
    private var tilts = true
    /// 傾けないときの、1枚ごとに下へのぞかせる幅（写真の一辺に対する割合）、小さくする割合、暗くする度合い。
    private var straight = (peek: 0.0, shrink: 0.0, dimming: 0.0)
    /// この投稿の置き方。基準の置き方を、投稿のIDでばらつかせたもの。
    private var placements: [PhotoStackPlacement] = []
    /// いま写真に渡している置き方。ずらす量はpt。同じなら渡し直さず、並べ直しを繰り返さない。
    private var appliedPlacements: [PhotoStackPlacement] = []
    private var fit: PhotoStackFit?
    private var count = 0
    private var isCovered = false
    /// 写真ごとのぼかしの素材。初めてぼかすときに作る。
    private var covers: [UIVisualEffectView] = []
    /// ぼかしているときに読み上げる文。
    private var coverAccessibilityLabel = ""
    /// ぼかしが選択されたときに呼ぶ。読み上げで選択されたときも呼ぶ。
    var onReveal: (() -> Void)?

    /// 手前の1枚のサムネイル。選択したときの処理を受ける。
    var frontTile: MediaTileView { front.tile }

    /// 描く写真の数の上限。傾けるときは3枚目まで、傾けないときは4枚目まで。
    private var maximumShown: Int {
        tilts ? 3 : photos.count
    }

    /// `index`番目の添付ファイルを開閉する起点のサムネイル。描いていない添付ファイルは、いちばん奥に描いた写真のもの。写真を出していなければnil。
    func tile(at index: Int) -> MediaTileView? {
        let shown = photos.prefix { !$0.isHidden }.count
        guard shown > 0 else { return nil }
        return photos[min(index, shown - 1)].tile
    }

    init(store: MediaImageStore<UIImage>, tuning: TuningStore = AppDependencies.tuning) {
        self.tuning = tuning
        super.init(store: store, photoCount: 4)
        front.isUserInteractionEnabled = true
        front.tile.isUserInteractionEnabled = true
        front.tile.isAccessibilityElement = true
        for (index, photo) in photos.enumerated() {
            // 描いていない添付ファイルは、いちばん奥に描いた写真の位置にあるものとして、その写真を開閉の起点にする。
            // どの写真がいちばん奥になるかは傾けるかと添付の数で変わるため、どの写真でも、描いている添付ファイルかを確かめさせる。
            photo.tile.standsInForOtherAttachments = true
            // ビューアが奥の写真とのあいだで画像を動かすとき、それより手前の写真を画像のさらに手前に重ねる。手前にあるものほど後ろに並べる。
            photo.tile.overlappingViews = Array(photos.prefix(index).reversed())
            // ビューアが画像を動かしている間は、サムネイルだけでなく写真のフチごと隠す。白い枠をタイムラインに残さないため。
            photo.tile.onConcealedForViewerChange = { [weak photo] concealed in photo?.isConcealed = concealed }
        }
        accessibilityTraits = .button
        followTuning()
    }

    /// 角度、ずらす量、影の不透明度を、チューニングの値に合わせ続ける。
    private func followTuning() {
        withObservationTracking {
            applyTuning()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.followTuning() }
        }
    }

    private func applyTuning() {
        basePlacements = [
            PhotoStackPlacement(rotation: tuning.value(of: TuningCatalog.mediaStackFrontRotation)),
            PhotoStackPlacement(
                rotation: tuning.value(of: TuningCatalog.mediaStackBackRotation),
                offsetX: tuning.value(of: TuningCatalog.mediaStackBackOffsetX),
                offsetY: tuning.value(of: TuningCatalog.mediaStackBackOffsetY)
            ),
            PhotoStackPlacement(
                rotation: tuning.value(of: TuningCatalog.mediaStackThirdRotation),
                offsetX: tuning.value(of: TuningCatalog.mediaStackThirdOffsetX),
                offsetY: tuning.value(of: TuningCatalog.mediaStackThirdOffsetY)
            ),
        ]
        variation = (tuning.value(of: TuningCatalog.mediaStackRotationVariation), tuning.value(of: TuningCatalog.mediaStackOffsetVariation))
        straight = (
            tuning.value(of: TuningCatalog.mediaStackStraightPeek),
            tuning.value(of: TuningCatalog.mediaStackStraightShrink),
            tuning.value(of: TuningCatalog.mediaStackStraightDimming)
        )
        setShadowOpacities(
            stack: Float(tuning.value(of: TuningCatalog.mediaStackShadowOpacity)),
            between: Float(tuning.value(of: TuningCatalog.mediaStackBetweenShadowOpacity))
        )
        updatePlacements()
    }

    /// 傾けるときは、基準の置き方を投稿のIDでばらつかせる。同じ投稿は、どの行で描いても同じ形になる。
    /// 傾けないときは、まっすぐに置き、奥へ行くほど同じ割合ずつ小さくして、手前の写真の下端から同じ幅ずつ下へのぞかせる。
    /// 縮小した写真の中心は、下端が1枚ごとに`peek`ずつ下がる位置に置く。等間隔を崩さないよう、ばらつかせない。
    private func updatePlacements() {
        if tilts {
            placements = seed.map {
                PhotoStackVariation.placements(basePlacements, seed: $0, maximumRotation: variation.rotation, maximumOffset: variation.offset)
            } ?? basePlacements
        } else {
            placements = photos.indices.map { index in
                let scale = max(1 - straight.shrink * Double(index), 0.1)
                return PhotoStackPlacement(rotation: 0, offsetY: straight.peek * Double(index) + (1 - scale) / 2, scale: scale)
            }
        }
        for (index, photo) in photos.enumerated() {
            photo.dimming = tilts ? 0 : CGFloat(min(straight.dimming * Double(index), 1))
            photo.showsContent = tilts || index == 0
        }
        setNeedsLayout()
    }

    /// - Parameter coverAccessibilityLabel: ぼかしているときに読み上げる文。
    func apply(_ content: MediaGridView.Content, coverAccessibilityLabel: String) {
        if content.stackSeed != seed || content.tiltsStack != tilts {
            seed = content.stackSeed
            tilts = content.tiltsStack
            updatePlacements()
        }
        let attachments = Array(content.attachments.prefix(maximumShown))
        count = attachments.count
        isCovered = content.isCovered
        for (index, photo) in photos.enumerated() {
            guard index < attachments.count else {
                photo.isHidden = true
                photo.tile.apply(nil, hiddenCount: 0, isCovered: false, policy: content.thumbnailPolicy)
                continue
            }
            photo.isHidden = false
            // 奥の写真のバッジは、隅からのぞいて手前の写真のものに見えるため出さない。
            photo.tile.hidesBadge = index > 0 || !content.showsBadges
            // 奥の写真の再生アイコンは、ビューアの開閉で手前の写真を隠している間だけ見えるため出さない。
            photo.tile.hidesPlay = index > 0
            // 中身を描かない写真（傾けないときの奥の写真）は、ぼかすときと同じく画像を読まず、blurhashだけを下地にする。見えない画像を通信しないため。
            photo.tile.apply(attachments[index], hiddenCount: 0, isCovered: content.isCovered || !photo.showsContent, policy: content.thumbnailPolicy)
        }
        if content.isCovered {
            loadCovers()
        }
        for (index, cover) in covers.enumerated() {
            cover.isHidden = !content.isCovered || index >= attachments.count
        }
        // ぼかしている間は、添付ファイルの説明を読まず、ぼかしている理由を読む。選択するとぼかしを外す。
        self.coverAccessibilityLabel = coverAccessibilityLabel
        isAccessibilityElement = content.isCovered
        front.tile.isAccessibilityElement = !content.isCovered
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var accessibilityLabel: String? {
        get { isCovered ? coverAccessibilityLabel : nil }
        set {}
    }

    override func accessibilityActivate() -> Bool {
        guard isCovered else { return false }
        onReveal?()
        return true
    }

    /// 写真ごとのぼかしを作る。サムネイルの中に入れ、写真と一緒に回る。目のアイコンは手前の写真にだけ出す。
    private func loadCovers() {
        guard covers.isEmpty else { return }
        covers = photos.map { photo in
            let effect = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            effect.isUserInteractionEnabled = false
            effect.frame = photo.tile.bounds
            effect.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            if photo === front {
                let symbol = UIImageView(image: UIImage(systemName: "eye.slash"))
                symbol.tintColor = .secondaryLabel
                symbol.contentMode = .center
                symbol.frame = effect.contentView.bounds
                symbol.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                effect.contentView.addSubview(symbol)
            }
            photo.tile.addSubview(effect)
            return effect
        }
    }

    /// 重なりのどこを選択しても、手前の1枚を選択したことにする。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, !front.isHidden, bounds.contains(point) else { return super.hitTest(point, with: event) }
        return front.tile
    }

    /// 正方形に収める写真の大きさと位置を決めてから、写真を置く。
    override func layoutSubviews() {
        let fit = PhotoStackFit(placements: placements, count: count, side: min(bounds.width, bounds.height))
        self.fit = fit
        photoSide = fit.photoSide
        let scaled = placements.map {
            PhotoStackPlacement(rotation: $0.rotation, offsetX: $0.offsetX * fit.photoSide, offsetY: $0.offsetY * fit.photoSide, scale: $0.scale)
        }
        if scaled != appliedPlacements {
            appliedPlacements = scaled
            setPlacements(scaled)
        }
        super.layoutSubviews()
    }

    override func frontCenter() -> CGPoint {
        fit?.frontCenter ?? CGPoint(x: bounds.midX, y: bounds.midY)
    }
}
