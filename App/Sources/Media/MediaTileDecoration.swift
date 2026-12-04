import SciaCore
import UIKit

/// サムネイルの上に重ねる装飾表示。実際のタイルでも、ビューアや投稿欄の開閉で動かす複製でも、この値を`MediaTileDecorationView`で描画する。
/// 描画経路を1つに統一して、複製にだけ表示が欠けることをなくす。表示を追加するときは、既定値を付けずにプロパティを追加し、値を作る箇所をコンパイラーに列挙させる。
struct MediaTileDecoration: Equatable {
    /// 動画の再生アイコン。
    var showsPlay: Bool
    /// 左下のバッジのラベル（ALT、GIF、HDR）。
    var badgeMarks: [MediaBadgeView.Mark]
    /// バッジを出すか。出さないときも、バッジがあった位置を示せるよう、大きさと位置は決める。
    var showsBadge: Bool
    /// 中央に出す記号（音声、種類の分からないファイル）。
    var symbol: Symbol?
    /// 残りの枚数。0なら出さない。
    var hiddenCount: Int

    struct Symbol: Equatable {
        let name: String
        /// 画像の上に重ねる。画像の上では白く影を付け、画像のない背景の上では本文に近い色にする。
        let isOverImage: Bool
    }

    static let none = MediaTileDecoration(showsPlay: false, badgeMarks: [], showsBadge: false, symbol: nil, hiddenCount: 0)
}

/// 再生アイコンや記号の大きさを、タイルの大きさから決めるチューニングの値。
struct MediaTileSymbolSizing: Equatable {
    let ratio: Double
    let range: ClosedRange<Double>

    @MainActor
    init(tuning: TuningStore) {
        ratio = tuning.value(of: TuningCatalog.mediaSymbolRatio)
        range = tuning.value(of: TuningCatalog.mediaSymbolMinSize)...tuning.value(of: TuningCatalog.mediaSymbolMaxSize)
    }

    init(ratio: Double, range: ClosedRange<Double>) {
        self.ratio = ratio
        self.range = range
    }

    func pointSize(tileSize: CGSize) -> CGFloat {
        MediaTileSymbol.pointSize(tileSize: tileSize, ratio: ratio, range: range)
    }
}

/// 複製を作るのに必要な、タイル上の装飾と、それを配置したタイルのサイズ。
struct MediaTileDecorationLayout: Equatable {
    let decoration: MediaTileDecoration
    let sizing: MediaTileSymbolSizing
    let size: CGSize

    /// 何も重ねていないタイル。
    static func undecorated(size: CGSize) -> Self {
        MediaTileDecorationLayout(decoration: .none, sizing: MediaTileSymbolSizing(ratio: 0, range: 0...0), size: size)
    }
}

/// `MediaTileDecoration`を描画する。実際のタイルではフレームサイズに合わせて再レイアウトし、複製では生成時のタイルサイズでレイアウトしたまま、
/// サイズが変わっても各パーツをタイルと同じ角からの位置に保つ（`init(frozen:)`）。
final class MediaTileDecorationView: UIView {
    /// 重ねるパーツ。開閉で動かす複製は、パーツごとに追従方法を決める。
    enum Part: CaseIterable {
        case symbol
        case play
        case more
        case badge
    }

    private let symbolView = UIImageView()
    /// 動画の再生アイコン。バッジと同じ背景の円に三角形を載せ、タイムラインのバッジとも、ビューアの丸い再生ボタンとも揃える。
    private let playView = UIView()
    private let playGlyphView = UIImageView(image: UIImage(systemName: "play.fill"))
    private let moreLabel = UILabel()
    private let badge = MediaBadgeView()
    /// 生成時のサイズでレイアウトしたまま、再レイアウトしない。
    private var isFrozen = false
    /// 現在アイコンに適用しているポイントサイズ。同じなら再設定しない。
    private var symbolPointSize: CGFloat?

    var decoration = MediaTileDecoration.none {
        didSet {
            guard decoration != oldValue else { return }
            apply()
        }
    }

    var sizing = MediaTileSymbolSizing(ratio: 0, range: 0...0) {
        didSet {
            guard sizing != oldValue else { return }
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        symbolView.contentMode = .center
        symbolView.layer.shadowColor = UIColor.black.cgColor
        symbolView.layer.shadowRadius = 4
        symbolView.layer.shadowOffset = .zero
        playView.backgroundColor = MediaBadgeView.backgroundColor
        playGlyphView.tintColor = .white
        playGlyphView.contentMode = .center
        playView.addSubview(playGlyphView)
        moreLabel.font = .preferredFont(forTextStyle: .title1).bold
        moreLabel.textColor = .white
        moreLabel.textAlignment = .center
        moreLabel.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        for part in Part.allCases {
            addSubview(view(for: part))
        }
        apply()
        // バッジはフォントサイズで幅が変わるため、再レイアウトする。
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.setNeedsLayout()
        }
    }

    /// `layout`のタイルと同じ見え方で配置した複製。サイズが変わっても再レイアウトせず、全体を覆う残りの枚数と中央の記号はサイズに合わせてリサイズし、
    /// 再生アイコンとバッジは同じサイズ・角からの位置を保つ。ビューアのサイズまで広がっても、三角形やラベルがぼやけない。
    convenience init(frozen layout: MediaTileDecorationLayout) {
        self.init(frame: CGRect(origin: .zero, size: layout.size))
        // イニシャライザー内で設定した値では`didSet`が呼ばれないので、ここで適用する。
        sizing = layout.sizing
        decoration = layout.decoration
        apply()
        layoutIfNeeded()
        isFrozen = true
        for part in Part.allCases {
            view(for: part).autoresizingMask = switch part {
            case .symbol, .more: [.flexibleWidth, .flexibleHeight]
            case .play: [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
            case .badge: [.flexibleRightMargin, .flexibleTopMargin]
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func view(for part: Part) -> UIView {
        switch part {
        case .symbol: symbolView
        case .play: playView
        case .more: moreLabel
        case .badge: badge
        }
    }

    /// 再生アイコンの三角形。開閉で動かす複製では、円とは別の倍率で拡大・縮小する。
    var playGlyph: UIView { playGlyphView }

    /// バッジのフレーム。非表示にしていれば、バッジがあった位置。表示するラベルがなければnil。
    func badgePreviewFrame(in space: UIView) -> CGRect? {
        guard !decoration.badgeMarks.isEmpty else { return nil }
        return badge.convert(badge.bounds, to: space)
    }

    private func apply() {
        symbolView.image = decoration.symbol.flatMap { UIImage(systemName: $0.name) }
        let isOverImage = decoration.symbol?.isOverImage ?? true
        symbolView.tintColor = isOverImage ? .white : .secondaryLabel
        symbolView.layer.shadowOpacity = isOverImage ? 0.4 : 0
        playView.isHidden = !decoration.showsPlay
        moreLabel.isHidden = decoration.hiddenCount == 0
        moreLabel.text = "+\(decoration.hiddenCount)"
        badge.marks = decoration.badgeMarks
        badge.isHidden = !decoration.showsBadge || decoration.badgeMarks.isEmpty
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isFrozen else { return }
        symbolView.frame = bounds
        let pointSize = sizing.pointSize(tileSize: bounds.size)
        if symbolPointSize != pointSize {
            symbolPointSize = pointSize
            symbolView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: pointSize)
            playGlyphView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: (pointSize * Self.playGlyphRatio).rounded())
        }
        playView.bounds.size = CGSize(width: pointSize, height: pointSize)
        playView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        playView.layer.cornerRadius = pointSize / 2
        // 三角は重心が左に寄って見えるため、丸の中で少し右へずらす。
        playGlyphView.frame = playView.bounds.offsetBy(dx: pointSize * Self.playGlyphOffsetRatio, dy: 0)
        moreLabel.frame = bounds
        // バッジをタイルの端から離す余白。狭いタイルでもすべてのラベルを出せるよう、タイルの短い辺に合わせて6ptから2ptまで縮める。
        let inset = min(max(min(bounds.width, bounds.height) / 10, 2), 6).rounded()
        let badgeSize = badge.sizeThatFits(CGSize(width: max(bounds.width - inset * 2, 0), height: bounds.height))
        badge.frame = CGRect(x: inset, y: bounds.maxY - inset - badgeSize.height, width: badgeSize.width, height: badgeSize.height)
    }

    /// 再生アイコンの丸の直径に対する、三角の大きさの比。
    private static let playGlyphRatio: CGFloat = 0.45
    /// 再生アイコンの三角を右へずらす量の、丸の直径に対する比。
    private static let playGlyphOffsetRatio: CGFloat = 0.04
}
