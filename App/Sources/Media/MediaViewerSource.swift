import SciaCore
import UIKit

/// ビューアを開閉するときに、画像を広げ始め、縮めて戻す先のビュー。投稿の添付ファイルのサムネイルのほか、プロフィールのアイコンやヘッダー画像も対象になる。
/// ビューアは、このビューのフレームとradius（`layer.cornerRadius`と`layer.cornerCurve`）から、画像の複製を動かす。
@MainActor
protocol MediaViewerSource: UIView {
    /// 描いている画像。ビューアの開閉で、まだ画像を描いていないページの代わりに動かす。
    var thumbnailImage: UIImage? { get }
    /// 読み込み済みの画像。blurhashなどのプレースホルダーは含まない。ビューアで元の画像が届くまでの仮表示に使う。
    var loadedThumbnail: UIImage? { get }
    /// 投稿者が付けた焦点。このビューは焦点に合わせて切り抜いていて、ビューアの複製もこのビューの近くでは同じように切り抜く。
    var thumbnailFocus: MediaFocus? { get }
    /// 画像の背後に敷いている背景色。透過部分のある画像では、この色が透けて見える。
    var placeholderColor: UIColor? { get }
    /// 画像の上に重ねている表示の複製。ビューアが動かす画像の複製に載せて、このビューとのあいだを一緒に動かす。重ねた表示がなければ空のビューを返す。
    func makeDecorationCopy() -> MediaDecorationCopy
    /// ビューアがこのビューとのあいだで画像を動かしている間、見えなくする。
    /// 透明にすると触れても反応しなくなり、閉じる途中にタップし直しても開けないため、空のマスクで隠す。
    /// 隠す側が複数になることがあるので、直接書かず`ViewerConcealment`を通す。
    var isConcealedForViewer: Bool { get set }
    /// このビューの上に重なっているビュー。手前にあるものほど後ろに並べる。ビューアは画像の複製のさらに手前に、これらの複製を重ねる。
    var overlappingViews: [UIView] { get }
    /// `id`の添付ファイルを描いているか。タイムラインで重ねた写真は、何番目の添付ファイルでも手前の写真を開閉の起点にするため、起点が別の添付ファイルを描いていることがある。
    /// 描いていなければ、ビューアは起点のフレームとradiusだけを使い、画像、焦点、重ねた表示は使わない。
    func showsAttachment(_ id: MediaAttachment.ID) -> Bool
    /// 起点の見え方。ビューアは開閉で動かす画像を、起点の近くではこの見え方に近づける。
    var viewerLook: MediaViewerSourceLook { get }
}

// 起点の見え方を返すプロパティには、デフォルト実装を付けない。新しい起点で実装し忘れると、何もない見え方としてコンパイルが通り、開閉の両端で実際の表示と複製が食い違うため。

extension MediaViewerSource {
    /// 何も重ねていない起点の、重ねた表示の複製。
    func emptyDecorationCopy() -> MediaDecorationCopy {
        MediaDecorationCopy(frame: bounds, hasTransparentThumbnail: false)
    }
}

/// 画像の上に重ねている表示の複製。ビューアの開閉で動かす画像の複製に載せる。不透明度は、下の画像と合わせるため`FocusCroppedImageView.setDecorationAlpha(_:of:)`で変える。
final class MediaDecorationCopy: UIView {
    /// 透明な部分のあるサムネイルの画像も入っている。
    let hasTransparentThumbnail: Bool

    init(frame: CGRect, hasTransparentThumbnail: Bool) {
        self.hasTransparentThumbnail = hasTransparentThumbnail
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension UIImage {
    /// 透明か半透明の画素があるか。Mastodonは、GIFのサムネイルを、透明な部分がなくても不透明度を持つ形式のPNGで作る。形式では決まらないので、画素を調べる。
    var hasTransparentPixels: Bool {
        guard let cgImage else { return false }
        switch cgImage.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            break
        }
        let width = cgImage.width, height = cgImage.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drew = alpha.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        // 開閉のたびにメインスレッドで調べる。`contains`で1画素ずつ比べると、サーバーが作るサムネイルの上限の640×640で、Debugビルドでは約20ミリ秒かかる。
        let opaque = [UInt8](repeating: .max, count: alpha.count)
        return drew && memcmp(alpha, opaque, alpha.count) != 0
    }
}

/// ビューアの開閉の起点の見え方。どの値にも既定値を付けず、起点ごとに書く。
struct MediaViewerSourceLook {
    /// 起点を囲む白いフチ（タイムラインで重ねた写真の紙）の幅と、フチの外側のradius。フチがなければnil。
    /// ビューアは開閉で動かす画像にもこのフチを付け、ビューアの画像の位置へ向かうにつれて細くしてなくす。
    var paperBorder: (width: CGFloat, cornerRadius: CGFloat)?
    /// 中身の不透明度。0なら紙だけを見せる。タイムラインで傾けずに重ねた奥の写真は、中身を描かない。
    var contentOpacity: CGFloat
    /// 暗くする度合い。タイムラインで傾けずに重ねた奥の写真は、暗くしている。
    var dimming: CGFloat
    /// 起点が背景に落としている影の不透明度。影を落とさなければ0。タイムラインで重ねた写真は、スタックの影を落としている。
    /// ビューアは開閉で動かす画像に同じ形の影を付け、起点の近くではこの不透明度にする。
    var shadowOpacity: Float
    /// 起点が、ビューアと違う画像を描いている。引っ越したアカウントのアバターとヘッダー画像は、色を抜いて描く。
    /// ビューアは開閉で動かす画像を、起点の近くでは起点の画像にし、ビューアの画像とのあいだでクロスフェードする。
    var drawsOwnImage: Bool

    // 省略できる引数にしないよう、イニシャライザーを書く（`var`のオプショナルは、自動で作るイニシャライザーでは省略できる）。
    init(paperBorder: (width: CGFloat, cornerRadius: CGFloat)?, contentOpacity: CGFloat, dimming: CGFloat, shadowOpacity: Float, drawsOwnImage: Bool) {
        self.paperBorder = paperBorder
        self.contentOpacity = contentOpacity
        self.dimming = dimming
        self.shadowOpacity = shadowOpacity
        self.drawsOwnImage = drawsOwnImage
    }

    /// フチも影もなく、画像をそのまま描く見え方。
    static let plain = MediaViewerSourceLook(paperBorder: nil, contentOpacity: 1, dimming: 0, shadowOpacity: 0, drawsOwnImage: false)
    /// フチも影もなく、ビューアと違う画像を描く見え方。
    static let ownImage = MediaViewerSourceLook(paperBorder: nil, contentOpacity: 1, dimming: 0, shadowOpacity: 0, drawsOwnImage: true)
}

/// 起点を隠している、隠す側1つ分のトークン。隠す側（開いているビューア、サムネイルへ戻る動き、持ち上げた画像）は、隠すときにこれを作って保持し、不要になったら`release()`で解放する。
/// 起点は、隠す側がすべて解放したときに再表示する。閉じる動きの途中に同じ起点から開き直すと、2つが同じ起点を隠し、先に終わった側が再表示すると、もう一方が動かしている複製と起点が二重に見えるため。
@MainActor
final class ViewerConcealment {
    /// 起点ごとの、隠しているトークン数。
    private final class Holders {
        weak var source: (any MediaViewerSource)?
        var count = 0

        init(source: any MediaViewerSource) {
            self.source = source
        }
    }

    /// 起点のビューを持たないよう、識別子で引く。解放されたビューと同じ識別子を新しいビューが使っても取り違えないよう、引いたあとでビューが同じかを確かめる。
    private static var holders: [ObjectIdentifier: Holders] = [:]

    private(set) weak var source: (any MediaViewerSource)?
    private let id: ObjectIdentifier
    private var holder: Holders?

    init(_ source: any MediaViewerSource) {
        self.source = source
        let id = ObjectIdentifier(source)
        self.id = id
        let holder = Self.holders[id].flatMap { $0.source === source ? $0 : nil } ?? Holders(source: source)
        Self.holders[id] = holder
        holder.count += 1
        self.holder = holder
        source.isConcealedForViewer = true
    }

    /// 解放しないまま所有者が解放されても、起点が隠れたままにならないよう解放する。
    isolated deinit {
        release()
    }

    /// 解放する。2回目からは何もしない。
    func release() {
        guard let holder else { return }
        self.holder = nil
        holder.count -= 1
        guard holder.count == 0 else { return }
        // 起点のビューが先に解放されていても、テーブルに残さない。
        if Self.holders[id] === holder {
            Self.holders[id] = nil
        }
        holder.source?.isConcealedForViewer = false
    }
}

extension UIView {
    /// `space`から見た、このビューの回転の角度（ラジアン）。祖先のビューの回転も含める。
    /// タイムラインで重ねた写真のように回して置いた起点から、ビューアが画像を回しながら動かすときに使う。
    func rotation(in space: UIView) -> CGFloat {
        let origin = convert(CGPoint.zero, to: space)
        let unitX = convert(CGPoint(x: 1, y: 0), to: space)
        return atan2(unitX.y - origin.y, unitX.x - origin.x)
    }

    /// `space`から見た、このビューの大きさの倍率。祖先のビューの縮小も含める。縦横は同じ倍率で縮めているものとする。
    /// タイムラインで傾けずに重ねた奥の写真のように、縮めて置いた起点へビューアが画像を戻すときに使う。
    func scale(in space: UIView) -> CGFloat {
        let origin = convert(CGPoint.zero, to: space)
        let unitX = convert(CGPoint(x: 1, y: 0), to: space)
        return hypot(unitX.x - origin.x, unitX.y - origin.y)
    }

    /// `space`の座標で、回転を戻したときのフレーム。中心はこのビューの中心のまま、大きさは`bounds`の大きさに`scale(in:)`を掛けたもの。
    /// 回したビューを`convert(bounds, to:)`で変換すると、外接矩形（bounding box）になるため。
    func unrotatedFrame(in space: UIView) -> CGRect {
        let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: space)
        let scale = scale(in: space)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    /// 親ビューの座標で、回転を戻したときのフレーム。回したビューの`frame`は外接矩形になり、再配置にも使えないため、中心と大きさから求める。
    var unrotatedFrame: CGRect {
        CGRect(x: center.x - bounds.width / 2, y: center.y - bounds.height / 2, width: bounds.width, height: bounds.height)
    }

    /// 今の回転を保ったまま、回転を戻したときのフレームが`frame`（親ビューの座標）になるよう配置する。
    func setUnrotatedFrame(_ frame: CGRect) {
        bounds.size = frame.size
        center = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// 回転を戻したときのフレームを`frame`（親ビューの座標）にし、`rotation`（ラジアン）だけ回転させて配置する。
    func place(unrotatedFrame frame: CGRect, rotation: CGFloat) {
        setUnrotatedFrame(frame)
        transform = rotation == 0 ? .identity : CGAffineTransform(rotationAngle: rotation)
    }

    /// 自分の`transform`の回転の角度（ラジアン）。
    var transformRotation: CGFloat {
        atan2(transform.b, transform.a)
    }
}

/// 単一の画像を描画するビュー（プロフィールのヘッダー画像、リンクカードの画像）向けのデフォルト実装。
extension MediaViewerSource where Self: UIImageView {
    var thumbnailImage: UIImage? { image }
    var loadedThumbnail: UIImage? { image }

    var placeholderColor: UIColor? {
        backgroundColor?.resolvedColor(with: traitCollection)
    }

    var isConcealedForViewer: Bool {
        get { layer.mask != nil }
        set { layer.mask = newValue ? CALayer() : nil }
    }
}
