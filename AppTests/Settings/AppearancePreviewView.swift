import SciaCore
import UIKit
@testable import Scia

/// 「外観」の「投稿」と「通知」のサンプル行のコンテンツ構成。
protocol AppearancePreviewConfiguration: UIContentConfiguration {
    /// タイムラインと同じく、この行の下に区切り線を引くか。
    var drawsPreviewSeparatorBelow: Bool { get }
    @MainActor func makePreviewRow() -> any AppearancePreviewRow
}

/// サンプル行のビュー。コンポーネントのフレームを返す。
@MainActor
protocol AppearancePreviewRow: UIView, UIContentView {
    func previewFrames() -> AppearancePreviewFrames
}

/// サンプル行を、タイムラインと同じコンポーネントで縦に並べるビュー。テストで、サンプルのコンポーネントの位置とサンプルの高さを測り、行を画像としてレンダリングするのに使う。
/// アプリのプレビューはサンプルをタイムライン（`AppearanceTimelinePreviewController`）に並べるが、
/// テストでは行ごとのコンポーネントのフレームを行の座標系で読めるよう、行のビューを直接並べる。
final class AppearancePreviewView: UIView {
    private let stack = UIStackView()
    private var rows: [any AppearancePreviewRow] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemBackground
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// - Parameter showsSeparators: タイムラインと同じく、行のあいだに区切り線を引く。引かないときも、行の位置が変わらないよう、線を透明にして残す。
    func apply(_ configurations: [any AppearancePreviewConfiguration], showsSeparators: Bool = true) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows = configurations.map { $0.makePreviewRow() }
        for (index, row) in rows.enumerated() {
            stack.addArrangedSubview(row)
            // 投稿の行は制約ではなくレイアウトエンジンで配置するため、制約から高さが決まらない。タイムラインのセルと同じく、幅から測った高さを入れる。
            let height = row.systemLayoutSizeFitting(
                CGSize(width: bounds.width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
            row.heightAnchor.constraint(equalToConstant: height).isActive = true
            if index < rows.count - 1, configurations[index].drawsPreviewSeparatorBelow {
                let separator = UIView()
                separator.backgroundColor = .separator
                separator.alpha = showsSeparators ? 1 : 0
                separator.heightAnchor.constraint(equalToConstant: 1 / max(traitCollection.displayScale, 1)).isActive = true
                stack.addArrangedSubview(separator)
            }
        }
    }

    /// 並べたサンプルの高さ。
    var contentHeight: CGFloat {
        stack.frame.height
    }

    /// サンプルの行。行を画像として検証するときに使う。
    var rowViews: [any AppearancePreviewRow] {
        rows
    }

    /// サンプル行ごとのコンポーネントのフレーム。
    func rowFrames() -> [AppearancePreviewFrames] {
        rows.map { $0.previewFrames() }
    }
}

// 返信でつながった行は、線が切れて見えないよう区切り線を引かない。
extension PostContentConfiguration: AppearancePreviewConfiguration {
    var drawsPreviewSeparatorBelow: Bool {
        !replyConnection.below
    }

    func makePreviewRow() -> any AppearancePreviewRow {
        PostContentView(configuration: self)
    }
}

extension PostContentView: AppearancePreviewRow {}

extension NotificationContentConfiguration: AppearancePreviewConfiguration {
    var drawsPreviewSeparatorBelow: Bool {
        true
    }

    func makePreviewRow() -> any AppearancePreviewRow {
        NotificationContentView(configuration: self)
    }
}

extension NotificationContentView: AppearancePreviewRow {}
extension AccountRowView: AppearancePreviewRow {}
