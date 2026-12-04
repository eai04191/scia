import SwiftUI
import UIKit

/// 現在のウィンドウにおけるタブバーの形状。設定の「タブ」行のアイコンを、現在の画面と同じ形状にするために使う。
struct TabBarShape: Equatable {
    /// ウィンドウが縦長かどうか。端末の向きではなくウィンドウサイズで決める。iPadでは横向きでもウィンドウを縦長にできるため。
    var isPortrait = true
    /// タブバーが上部に表示されているかどうか（横幅の広いiPadのタブバー）。
    var isAtTop = false

    init() {}

    init(windowSize: CGSize, traits: UITraitCollection) {
        isPortrait = windowSize.height >= windowSize.width
        isAtTop = Self.isAtTop(traits)
    }

    /// 横幅の広いiPadでは、タブバーが上部に表示されて横にスクロールする。
    static func isAtTop(_ traits: UITraitCollection) -> Bool {
        traits.userInterfaceIdiom == .pad && traits.horizontalSizeClass == .regular
    }

    /// ウィンドウの向きとバーの位置が、現在のタブバーと一致するアイコン。
    var symbolName: String {
        switch (isPortrait, isAtTop) {
        case (true, false): "rectangle.portrait.bottomthird.inset.filled"
        case (true, true): "rectangle.portrait.topthird.inset.filled"
        case (false, false): "rectangle.bottomthird.inset.filled"
        case (false, true): "rectangle.topthird.inset.filled"
        }
    }
}

/// 現在のタブバーの形状をSwiftUIの画面へ伝えるモデル。
@MainActor
@Observable
final class TabBarShapeModel {
    private(set) var shape = TabBarShape()

    func update(_ shape: TabBarShape) {
        guard shape != self.shape else { return }
        self.shape = shape
    }
}

/// 親ビューのサイズが変わるたびにコールバックを呼ぶ、描画を行わないビュー。ウィンドウサイズの変化はトレイトの変化では通知されないため。
@MainActor
final class LayoutObserverView: UIView {
    var onLayout: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onLayout()
    }
}
