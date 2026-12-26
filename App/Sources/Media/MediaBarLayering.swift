import QuartzCore
import SciaCore
import UIKit

/// ビューアの開閉で、画像の複製をタイムラインのバーの手前と奥に描き分ける。複製を動かすたびに、同じフレームで`apply`を呼ぶ。
///
/// 最前面の複製（ビューアや閉じるアニメーションのレイヤーに置く、バーより手前の複製）は、タイムラインのバーに隠れない範囲と、指定した重なり領域にだけ見せる。
/// バーの位置に見せると、バーの手前を通って貫通して見えるため。
/// バーの位置は、タイムラインの中に置いた同じ複製（`Underlay`）が埋める。タイムラインの中の複製にはバーの下のぼかしがかかるため、
/// サムネイルの位置でも、バーにかかる部分の見え方がサムネイルとそろう。
/// iOS 26のバーの下のぼかし（scroll edge effect）は、タイムラインの行（セル）の中身だけを取り込む。コレクションビューの直下に足したビューには
/// かからないため、複製はサムネイルを含むタイムラインの行の中に置く。
/// バーの`alpha`を下げて複製をバーより手前に見せる方法は使えない。UIKitがナビゲーションバーとタブバーの`alpha`を戻すため、
/// 開いているビューアの上にバーが透けて見えた。
/// バーの下のぼかしはバーの下端より少し下までなだらかにかかり、新着ボタンのようにタイムラインに重なるコンポーネントもあるため、
/// サムネイルに近い間は、バーに隠れない範囲でもタイムラインの中の複製を見せる（受け渡し）。
/// バーと重なる部分は、2枚の複製の不透明度を入れ替える。入れ替えの途中は、最前面の複製がバーの要素（タブバーのピルなど）の上に半透明で重なる。
/// 下地の穴をバーに隠れない範囲に限り、入れ替えを暗い下地の奥で済ませる方法も試したが、バーの位置にあたる画面幅いっぱいの領域が
/// 下地の不透明度で暗くなり、録画で見比べてこちらを選んだ。
@MainActor
final class MediaBarLayering {
    /// タイムラインの中に置き、最前面の複製と同じ位置と見え方で動かす複製。
    struct Underlay {
        let image: FocusCroppedImageView
        let decoration: MediaDecorationCopy?
    }

    private let morph: FocusCroppedImageView
    /// 複製のすぐ後ろに置く影。最前面の複製と同じ範囲で切り抜き、バーの手前に影だけが出ないようにする。
    private let shadow: UIView?
    private let shadowMask = CALayer()
    /// 最前面の複製に載せた、サムネイルに重ねた表示の複製。
    private let decoration: MediaDecorationCopy?
    private let backdrop: UIView
    /// nilなら、最前面の複製の見せる範囲を絞るだけにする。
    private let underlay: Underlay?
    private let window: UIWindow
    /// サムネイルを含むタイムラインの、バーに隠れない範囲（ウィンドウ座標）。見つかるまでは画面全体。
    private(set) var visibleRect: CGRect
    /// タイムラインの中の複製を載せる、サムネイルを含むタイムラインの行。
    private weak var underlayHost: UIView?
    /// 最前面の複製のマスク。不透明に見せる範囲と、重なりの枠を重ねる。
    private let morphMask = CALayer()
    private let clipMask = CALayer()
    private let overlapMask = CALayer()
    /// タイムラインの中の複製のマスク。最前面の複製を不透明に見せている範囲の外は不透明、内は受け渡しの度合いで不透明度を上げる。
    private let underlayMask = CALayer()
    private let underlayOutsideMask = CAShapeLayer()
    private let underlayInsideMask = CAShapeLayer()
    /// 下地のマスク。タイムラインの中の複製を描くとき、複製の枠に穴を開ける。
    private let backdropMask = CALayer()
    private let backdropOutsideMask = CAShapeLayer()
    /// 穴の中で、画像の透明な部分にだけ下地を残す。画像の透明度を反転した画像を、複製と同じ切り抜き方で描く。
    private let backdropHoleFill = CALayer()
    /// `backdropHoleFill`に描いている、反転の元にした画像。
    private weak var holeFillSource: UIImage?

    init(morph: FocusCroppedImageView, shadow: UIView? = nil, decoration: MediaDecorationCopy?, backdrop: UIView, underlay: Underlay?, window: UIWindow) {
        self.morph = morph
        self.shadow = shadow
        shadowMask.backgroundColor = UIColor.black.cgColor
        shadow?.layer.mask = shadowMask
        self.decoration = decoration
        self.backdrop = backdrop
        self.underlay = underlay
        self.window = window
        visibleRect = window.bounds
        clipMask.backgroundColor = UIColor.black.cgColor
        overlapMask.backgroundColor = UIColor.black.cgColor
        morphMask.addSublayer(clipMask)
        morphMask.addSublayer(overlapMask)
        morph.layer.mask = morphMask
        guard let underlay else { return }
        underlayOutsideMask.fillColor = UIColor.black.cgColor
        underlayOutsideMask.fillRule = .evenOdd
        underlayInsideMask.fillColor = UIColor.black.cgColor
        underlayMask.addSublayer(underlayOutsideMask)
        underlayMask.addSublayer(underlayInsideMask)
        underlay.image.layer.mask = underlayMask
        backdropOutsideMask.fillColor = UIColor.black.cgColor
        backdropOutsideMask.fillRule = .evenOdd
        // 見せる部分は`contentsRect`で切り抜くため、その部分を枠に合わせて引き伸ばす。
        backdropHoleFill.contentsGravity = .resize
        backdropHoleFill.masksToBounds = true
        backdropMask.addSublayer(backdropOutsideMask)
        backdropMask.addSublayer(backdropHoleFill)
        backdrop.layer.mask = backdropMask
    }

    /// タイムラインの中の複製を描けるか。サムネイルを含むタイムラインの行が見つかっていなければ描けない。
    var drawsUnderBars: Bool {
        underlay != nil && underlayHost != nil
    }

    /// サムネイルから、タイムラインの中の複製を載せる行と、タイムラインのバーに隠れない範囲を探し直す。
    func track(_ tile: any MediaViewerSource) {
        guard let (scrollView, row) = Self.enclosingRow(of: tile) else { return }
        underlayHost = row
        visibleRect = Self.visibleRect(of: scrollView, in: window)
    }

    /// `view`を含むタイムラインの、バーに隠れない範囲。ウィンドウ座標。タイムラインに含まれていなければnil。
    static func visibleRect(around view: UIView, in window: UIWindow) -> CGRect? {
        enclosingRow(of: view).map { scrollView, _ in visibleRect(of: scrollView, in: window) }
    }

    private static func visibleRect(of scrollView: UIScrollView, in window: UIWindow) -> CGRect {
        scrollView.convert(scrollView.bounds.inset(by: scrollView.adjustedContentInset), to: window)
    }

    /// 最前面の複製の今の位置と見え方に合わせて、2枚の複製と下地の穴を再描画する。最前面の複製の`alpha`は呼び出し側で決める。
    /// - Parameters:
    ///   - clipRect: 最前面の複製を不透明に見せる範囲。ウィンドウ座標。
    ///   - overlapRect: `clipRect`のほかに、最前面の複製を`swap.overlapOpacity`の不透明度で見せる枠。ウィンドウ座標。
    ///   - visibility: 複製の不透明度。戻り先を見失って薄くするときに1未満にする。
    func apply(clipRect: CGRect, overlapRect: CGRect, swap: MediaBarSwap, visibility: CGFloat) {
        guard morph.superview != nil else { return }
        // タイムラインで重ねた写真のように回した起点とのあいだでは複製も回すため、枠は回転を戻して測り、角度は別に持つ。
        let morphFrame = morph.unrotatedFrame(in: window)
        let rotation = morph.rotation(in: window)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(clipMask, at: clipRect, in: morph)
        if let shadow {
            place(shadowMask, at: clipRect, in: shadow)
        }
        place(overlapMask, at: overlapRect.intersection(window.bounds), in: morph)
        overlapMask.opacity = Float(swap.overlapOpacity)
        CATransaction.commit()
        updateUnderlay(morphFrame: morphFrame, rotation: rotation, clipRect: clipRect, handoff: swap.handoff, visibility: visibility)
        updateBackdropHole(morphFrame: morphFrame, rotation: rotation)
    }

    /// `view`のマスクの中で、ウィンドウ座標の`rect`を覆うよう`layer`を置く。`view`が回っていれば、逆に回して画面の上下左右にそろえる。
    private func place(_ layer: CALayer, at rect: CGRect, in view: UIView) {
        guard !rect.isNull else {
            layer.setAffineTransform(.identity)
            layer.frame = .zero
            return
        }
        layer.setAffineTransform(.identity)
        layer.bounds = CGRect(origin: .zero, size: rect.size)
        layer.position = view.convert(CGPoint(x: rect.midX, y: rect.midY), from: window)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: -view.rotation(in: window)))
    }

    /// マスクとタイムラインの中の複製を外し、最前面の複製をどこでも見せる状態に戻す。
    func tearDown() {
        if morph.layer.mask === morphMask {
            morph.layer.mask = nil
        }
        if let shadow, shadow.layer.mask === shadowMask {
            shadow.layer.mask = nil
        }
        if backdrop.layer.mask === backdropMask {
            backdrop.layer.mask = nil
        }
        underlay?.image.removeFromSuperview()
    }

    /// タイムラインの中の複製を、最前面の複製と同じ位置と見え方にそろえる。
    /// 複製は行からはみ出すため、行をほかの行より手前に描く。`zPosition`を上げるとバーの下のぼかしより手前に出てしまうため、
    /// 同じ`zPosition`の行どうしの並び順で手前に出す。タイムラインは行を足すときに並び順を変えるため、毎フレーム出し直す。
    /// 最前面の複製を不透明に見せている範囲では、受け渡しの度合いで不透明度を上げ、半透明の画像で2枚の複製が重なって不透明度が上がらないようにする。
    /// 重なり領域では不透明のままにする。そこでは最前面の複製の不透明度で入れ替えるため、半透明の画像はその間だけ不透明度が上がって見える。
    /// 受け渡しの間は2枚を重ねる。不透明な画像は、下の複製を不透明にしないと重ねた結果が薄くなる（上を1-h、下をhの不透明度にすると1-h+h²）。
    /// そのため下の複製は受け渡しの度合いが小さいうちに不透明にし、不透明な画像が薄く見えるのを数%に抑える。
    /// 代わりに半透明の画像では、受け渡しの間（既定で開閉の時間の3割）だけ半透明の部分の不透明度が上がって見える。添付の多くは不透明な写真なので、こちらを受け入れる。
    private func updateUnderlay(morphFrame: CGRect, rotation: CGFloat, clipRect: CGRect, handoff: CGFloat, visibility: CGFloat) {
        guard let underlay, let host = underlayHost else { return }
        if let list = host.superview, list.subviews.last !== host {
            list.bringSubviewToFront(host)
        }
        let image = underlay.image
        if image.superview !== host {
            host.addSubview(image)
        } else if host.subviews.last !== image {
            host.bringSubviewToFront(image)
        }
        if image.image !== morph.image {
            image.showImage(of: morph)
        }
        image.focus = morph.focus
        image.paperColor = morph.paperColor
        image.paperBorder = morph.paperBorder
        image.dynamicRangeUnderFadePortion = morph.dynamicRangeUnderFadePortion
        image.blendDynamicRange(morph.blendedDynamicRange, amount: morph.dynamicRangeBlend)
        image.contentOpacity = morph.contentOpacity
        image.dimming = morph.dimming
        image.place(unrotatedFrame: host.convert(morphFrame, from: window), rotation: rotation - host.rotation(in: window))
        image.layer.cornerRadius = morph.layer.cornerRadius
        image.layer.maskedCorners = morph.layer.maskedCorners
        image.alpha = visibility
        image.setDecorationAlpha(decoration?.alpha ?? 0, of: underlay.decoration)
        underlay.decoration?.frame = image.bounds.insetBy(dx: image.paperBorder, dy: image.paperBorder)
        image.backgroundColor = morph.backgroundColor
        let bounds = image.bounds
        // 複製が回っていると、画面の上下左右にそろった範囲は複製の中では回った四角になるため、角を移して形を作る。
        let inside = Self.polygon(of: clipRect, from: window, in: image)
        let outside = UIBezierPath(rect: bounds)
        if let inside {
            outside.append(inside)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        underlayMask.frame = bounds
        underlayOutsideMask.frame = bounds
        underlayOutsideMask.path = outside.cgPath
        underlayInsideMask.frame = bounds
        underlayInsideMask.path = inside?.cgPath
        underlayInsideMask.opacity = Float(min(handoff / Self.underlayFadeInPortion, 1))
        CATransaction.commit()
    }

    /// 下地のうち複製のある部分に穴を開ける。タイムラインの中の複製は下地の奥にあるため、穴がないと、
    /// 最前面の複製と入れ替えた部分（バーと重なる部分や、受け渡しの間）だけが暗く見え、境目ができる。
    /// 複製はビューアの画像として下地より手前にあるものなので、どちらの複製を見せていても暗くしない。
    /// 画像の透明な部分は、開いている間も下地の上に描いていたため、そこには下地を残す。
    /// 透明な部分には複製の背景の色（サムネイルの背景）も敷いている。最前面の複製では背景の色が下地の手前に、タイムラインの中の複製では奥にあるため、
    /// 残す下地を背景の色の不透明度の分だけ薄くし、下地による暗さを2枚の複製でそろえる。背景の色そのものの明るさには
    /// 下地の不透明度と背景の色の不透明度の積ほどの差が残るが、背景の色は薄く、下地は開閉しながら不透明度が変わるため、受け入れる。
    private func updateBackdropHole(morphFrame: CGRect, rotation: CGFloat) {
        guard underlay != nil else { return }
        let hole = backdrop.convert(morphFrame, from: window)
        let holeRotation = rotation - backdrop.rotation(in: window)
        let radius = morph.layer.cornerRadius
        let path = UIBezierPath(rect: backdrop.bounds)
        let holePath = UIBezierPath(roundedRect: hole, byRoundingCorners: Self.rectCorners(of: morph.layer.maskedCorners), cornerRadii: CGSize(width: radius, height: radius))
        holePath.apply(CGAffineTransform(translationX: -hole.midX, y: -hole.midY).concatenating(CGAffineTransform(rotationAngle: holeRotation)).concatenating(CGAffineTransform(translationX: hole.midX, y: hole.midY)))
        path.append(holePath)
        if morph.image !== holeFillSource {
            holeFillSource = morph.image
            backdropHoleFill.contents = morph.image.flatMap(Self.inverseAlphaImage)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropMask.frame = backdrop.bounds
        backdropOutsideMask.frame = backdrop.bounds
        backdropOutsideMask.path = path.cgPath
        // 画像は白いフチ（不透明）の内側に描くので、透明な部分に下地を残す範囲も、フチの内側の枠にする。中心は同じなので、同じ角度で回す。
        let border = morph.paperBorder
        let imageFrame = hole.insetBy(dx: border, dy: border)
        // 穴の縁と下地を残す範囲の縁はどちらもアンチエイリアスで半透明になり、重ねても縁の下地が薄くなる。透明な部分の多い画像ではそこからタイムラインが細い線で透けるため、
        // 残す範囲を穴より外側まで広げ、広げた部分には画像の縁の画素を引き延ばして使う（範囲の外を指す`contentsRect`は縁の画素を引き延ばす）。画像の中の位置の対応は変えない。
        // 白いフチがあれば、不透明なフチが穴の縁を覆うので広げない。広げるとフチの内側に下地が重なる。
        let fill = Self.holeFill(imageFrame: imageFrame, border: border, imageSize: morph.image?.size, focus: morph.focus)
        backdropHoleFill.setAffineTransform(.identity)
        backdropHoleFill.frame = fill.frame
        backdropHoleFill.setAffineTransform(CGAffineTransform(rotationAngle: holeRotation))
        backdropHoleFill.contentsRect = fill.contentsRect
        backdropHoleFill.cornerRadius = max(radius - border, 0) + fill.outset
        backdropHoleFill.cornerCurve = morph.layer.cornerCurve
        backdropHoleFill.maskedCorners = morph.layer.maskedCorners
        backdropHoleFill.opacity = Float(1 - (morph.backgroundColor?.cgColor.alpha ?? 0))
        CATransaction.commit()
    }

    /// 下地を残す範囲を、穴より外側へ広げる幅。
    static let holeFillOutset: CGFloat = 1

    /// 下地を残すレイヤーのフレームと、レイヤーに描く画像の範囲（`contentsRect`）。画像を描く枠`imageFrame`と画像の中の位置の対応は保ったまま、白いフチがなければ外側へ広げる。
    static func holeFill(imageFrame: CGRect, border: CGFloat, imageSize: CGSize?, focus: MediaFocus?) -> (frame: CGRect, contentsRect: CGRect, outset: CGFloat) {
        let outset = border > 0 ? 0 : holeFillOutset
        let frame = imageFrame.insetBy(dx: -outset, dy: -outset)
        guard let imageSize else { return (frame, CGRect(x: 0, y: 0, width: 1, height: 1), outset) }
        let shown = MediaFocus.contentsRect(imageSize: imageSize, boundsSize: imageFrame.size, focus: focus)
        guard imageFrame.width > 0, imageFrame.height > 0 else { return (frame, shown, outset) }
        let contentsRect = shown.insetBy(dx: -outset * shown.width / imageFrame.width, dy: -outset * shown.height / imageFrame.height)
        return (frame, contentsRect, outset)
    }

    /// ウィンドウ座標の`rect`を、`view`の座標に移した形。`view`が回っていれば回った四角になる。`rect`が空ならnil。
    private static func polygon(of rect: CGRect, from window: UIWindow, in view: UIView) -> UIBezierPath? {
        guard !rect.isNull, !rect.isEmpty else { return nil }
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ].map { view.convert($0, from: window) }
        let path = UIBezierPath()
        path.move(to: corners[0])
        corners.dropFirst().forEach(path.addLine(to:))
        path.close()
        return path
    }

    /// レイヤーの丸める角を、パスの丸める角に置き換える。どちらも左上を原点にした座標で、Yの小さい側が上になる。
    private static func rectCorners(of mask: CACornerMask) -> UIRectCorner {
        var corners: UIRectCorner = []
        if mask.contains(.layerMinXMinYCorner) { corners.insert(.topLeft) }
        if mask.contains(.layerMaxXMinYCorner) { corners.insert(.topRight) }
        if mask.contains(.layerMinXMaxYCorner) { corners.insert(.bottomLeft) }
        if mask.contains(.layerMaxXMaxYCorner) { corners.insert(.bottomRight) }
        return corners
    }

    /// 透明度を反転した画像。不透明な部分が透明に、透明な部分が不透明になる。透明度を持たない画像ならnilで、穴を開けきる。
    /// マスクに使うだけなので、長辺を512pxに縮小して作る。
    static func inverseAlphaImage(of image: UIImage) -> CGImage? {
        guard let alpha = image.cgImage?.alphaInfo else { return nil }
        switch alpha {
        case .none, .noneSkipFirst, .noneSkipLast:
            return nil
        default:
            break
        }
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(512 / longest, 1)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size), blendMode: .destinationOut, alpha: 1)
        }.cgImage
    }

    /// 受け渡しの度合いのうち、最前面の複製を見せている範囲でタイムラインの中の複製を不透明にし終えるまでの割合。
    private static let underlayFadeInPortion: CGFloat = 0.15

    /// サムネイルを含むタイムラインと、そのタイムラインの直下にある行。行の中で横にスクロールするサムネイルの入れ物は、タイムラインとみなさない。
    private static func enclosingRow(of view: UIView) -> (UIScrollView, UIView)? {
        var row = view
        while let parent = row.superview {
            if let scrollView = parent as? UIScrollView, !(scrollView is RowContentScrollView) {
                return (scrollView, row)
            }
            row = parent
        }
        return nil
    }
}
