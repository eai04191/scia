import SciaCore
import UIKit

/// アカウントのアバター。大きさは制約で決め、届くまでは同じ形の灰色で埋める。URLがなければ灰色のままにする。
/// 画像が届いても大きさは変わらないため、行の高さも変わらない。
///
/// 灰色はこのビューの背景に敷き、画像は中のビューに描く。届いた画像は、中のビューの透明度だけを上げて灰色の上にフェードインさせる。
/// `UIView.transition`のクロスフェードは最後に画面に描いたものから始まるため、使い回したセルで灰色に戻した直後に画像が届くと、
/// 灰色が一度も描かれず、前に表示していた人のアバターから切り替わって見える。
final class AvatarView: UIView {
    struct Content: Equatable {
        /// サーバーが画像のURLを返さなかったときはnil。
        let url: URL?
        let shape: AvatarShape
        /// 縁に細い線を引く。
        let showsBorder: Bool
        let animates: Bool
        /// 色を抜いて描く。引っ越したアカウントのプロフィールで使う。色を抜くときは動かさない。
        let isGrayscale: Bool

        /// 形と縁取りは、アバターを描く部品が「全体」に従って読んだ値（`appearance`）から取る。`animates`は、画像が動くか、静止画で描くかを決めたあとの値。
        init(url: URL?, appearance: AvatarAppearance, animates: Bool, isGrayscale: Bool = false) {
            self.url = url
            shape = appearance.shape
            showsBorder = appearance.showsBorder
            self.animates = animates
            self.isGrayscale = isGrayscale
        }
    }

    private let store: AvatarImageStore<UIImage>
    private let playsAnimatedImages: () -> Bool
    private let imageView = UIImageView()
    private var content: Content?
    private(set) var loadingKey: AvatarImageKey?
    private var loadTask: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    /// 描く画像が変わったときに呼ぶ。2つ目は、読み込みを待って届いた画像か。端末に残っていた画像をすぐに描いたときと、画像を消したときはfalse。
    var onShowImage: ((UIImage?, _ arrived: Bool) -> Void)?
    /// 読み込んだ画像。色を抜いて描くときも、抜く前の画像を持つ。
    private var loadedImage: UIImage?

    /// - Parameter playsAnimatedImages: 端末の設定が動く画像を許すか。`content.animates`でも、許さなければ静止画で描く。
    init(store: AvatarImageStore<UIImage>, playsAnimatedImages: @escaping () -> Bool = { AnimatedImagePlayback.isAllowed }) {
        self.store = store
        self.playsAnimatedImages = playsAnimatedImages
        super.init(frame: .zero)
        imageView.contentMode = .scaleAspectFill
        imageView.frame = bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(imageView)
        clipsToBounds = true
        layer.cornerCurve = .continuous
        backgroundColor = .secondarySystemFill
        // 添付ファイルのサムネイルと同じく、明るい背景でも輪郭が分かるよう細い線を引く。
        layer.borderColor = UIColor.separator.cgColor
        layer.borderWidth = 1 / max(traitCollection.displayScale, 1)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]) { (view: AvatarView, _) in
            view.layer.borderColor = UIColor.separator.resolvedColor(with: view.traitCollection).cgColor
            view.updateBorderWidth()
            view.updateImage()
        }
        observers = AnimatedImagePlayback.changeNotifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateImage() }
            }
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(_ content: Content?) {
        guard content != self.content else { return }
        // 読む画像は同じでも描き方が変わるので、再読み込みして再描画する。
        if content?.isGrayscale != self.content?.isGrayscale { cancelLoad() }
        self.content = content
        updateBorderWidth()
        setNeedsLayout()
        updateImage()
    }

    private func updateBorderWidth() {
        layer.borderWidth = content?.showsBorder == false ? 0 : 1 / max(traitCollection.displayScale, 1)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        layer.cornerRadius = (content?.shape ?? .circle).cornerRadius(side: side)
        updateImage()
    }

    /// 今の大きさと内容で読む画像を決める。同じ画像を読んでいる途中なら、そのまま待つ。
    private func updateImage() {
        let scale = traitCollection.displayScale
        guard let content, let url = content.url, bounds.width > 0, scale > 0 else {
            cancelLoad()
            show(nil)
            return
        }
        let key = Self.key(url: url, animates: content.animates && !content.isGrayscale, side: bounds.width, scale: scale, playsAnimatedImages: playsAnimatedImages())
        guard key != loadingKey else { return }
        cancelLoad()
        loadingKey = key
        if let cached = store.cachedImage(for: key) {
            show(cached)
            return
        }
        show(nil)
        loadTask = Task(.display) { [weak self, store] in
            guard let image = await store.shownImage(for: key, while: { [weak self] in self?.loadingKey == key }, visible: { [weak self] in self?.isInVisibleHierarchy ?? false }), let self, !Task.isCancelled, self.loadingKey == key else { return }
            self.show(image, arrived: true)
            self.imageView.alpha = 0
            // フェードの間もプロフィールを開くタップを受け付ける。
            UIView.animate(withDuration: 0.15, delay: 0, options: [.allowUserInteraction]) {
                self.imageView.alpha = 1
            }
        }
    }

    /// `side`ポイント四方に描くときに読む画像。行を出す前に読み込んでおくときも、描くときと同じ画像を指すよう、これで決める。
    /// - Parameter playsAnimatedImages: 端末の設定が動く画像を許すか。許さなければ、`animates`でも静止画を読む。
    static func key(
        url: URL,
        animates: Bool,
        side: CGFloat,
        scale: CGFloat,
        playsAnimatedImages: Bool = AnimatedImagePlayback.isAllowed
    ) -> AvatarImageKey {
        AvatarImageKey(url: url, maxPixelSize: Int((side * scale).rounded(.up)), animates: animates && playsAnimatedImages)
    }

    /// 画像をすぐに描く。読み込み中のフェードの途中なら止める。
    private func show(_ image: UIImage?, arrived: Bool = false) {
        imageView.layer.removeAllAnimations()
        imageView.alpha = 1
        loadedImage = image
        let shown = content?.isGrayscale == true ? image?.grayscaled() : image
        imageView.image = shown
        onShowImage?(shown, arrived)
    }

    private func cancelLoad() {
        loadTask?.cancel()
        loadTask = nil
        loadingKey = nil
    }
}

/// プロフィールでは、アバターをタップしてビューアで大きく見る。
extension AvatarView: MediaViewerSource {
    var thumbnailImage: UIImage? { imageView.image }
    /// 色を抜いて描いていても、元の色の画像を返す。ビューアの仮表示にするため。
    var loadedThumbnail: UIImage? { loadedImage }

    var placeholderColor: UIColor? {
        backgroundColor?.resolvedColor(with: traitCollection)
    }

    var thumbnailFocus: MediaFocus? { nil }
    var overlappingViews: [UIView] { [] }
    var viewerLook: MediaViewerSourceLook { content?.isGrayscale == true ? .ownImage : .plain }

    func makeDecorationCopy() -> MediaDecorationCopy {
        emptyDecorationCopy()
    }

    func showsAttachment(_ id: MediaAttachment.ID) -> Bool { true }

    var isConcealedForViewer: Bool {
        get { layer.mask != nil }
        set { layer.mask = newValue ? CALayer() : nil }
    }
}

extension UIImage {
    /// 色を抜いた画像。動く画像は扱わない。
    func grayscaled() -> UIImage? {
        guard let cgImage, let gray = GrayscaleImage.make(from: cgImage) else { return nil }
        return UIImage(cgImage: gray, scale: scale, orientation: imageOrientation)
    }
}
