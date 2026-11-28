import os
import SciaCore
import UIKit

/// ピッカー（`PalettePickerView`）を載せるシート。低い段と全画面の2段で出す。
///
/// 低い段はメディアを選ぶシートと同じく、投稿欄のバーをシートの上端に留め、書いている本文を見せる。
/// 全画面になるのは、上の掴みを引き上げたときと、検索欄にキーボードを出したときだけにする。マスをスクロールして広がらないよう、
/// スクロールが端に届いても広げない。検索欄にキーボードを出すと、選んだ段にかかわらずUIKitがシートを全画面まで広げる（`scia-debug://sheet-keyboard`で確かめた）。
@MainActor
final class PalettePickerSheet: NSObject, TrackedSheet {
    /// 開閉。閉じることが決まったときのコールバック、閉じ終わりのコールバックもここで受ける。
    let lifecycle: SheetLifecycle

    private let controller = UIViewController()
    private let picker: PalettePickerView
    private static let lowDetent = UISheetPresentationController.Detent.Identifier("low")

    /// - Parameters:
    ///   - lowHeight: 低いときのシートの高さ。画面の下のセーフエリアは含まない。
    ///   - name: ログに出す名前。
    init(picker: PalettePickerView, lowHeight: CGFloat, name: String) {
        self.picker = picker
        lifecycle = SheetLifecycle(controller: controller, name: name)
        super.init()
        controller.view.backgroundColor = .clear
        picker.closeSheet = { [weak self] in self?.lifecycle.close(notifiesWillClose: false) }
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.removeFromSuperview()
        controller.view.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: controller.view.topAnchor),
            picker.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
            picker.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
        ])
        if let sheet = controller.sheetPresentationController {
            let low = UISheetPresentationController.Detent.custom(identifier: Self.lowDetent) { _ in lowHeight }
            sheet.detents = [low, .large()]
            sheet.selectedDetentIdentifier = Self.lowDetent
            sheet.largestUndimmedDetentIdentifier = Self.lowDetent
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            sheet.prefersGrabberVisible = true
            sheet.delegate = self
        }
    }

    /// シートの画面のタイトル。
    var title: String? {
        get { controller.title }
        set { controller.title = newValue }
    }

    /// - Parameter presented: 出すものが、開く先を持つ画面か、画面でないものか（`Presented`）。
    func present(from host: UIViewController, as presented: Presented) {
        lifecycle.present(from: host, as: presented)
    }

    /// 検索をやめて、キーボードを下げ、低い段に戻す。
    func endSearch() {
        picker.searchField.resignFirstResponder()
        controller.sheetPresentationController?.animateChanges {
            controller.sheetPresentationController?.selectedDetentIdentifier = Self.lowDetent
        }
    }
}

extension PalettePickerSheet: UISheetPresentationControllerDelegate {
    func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
        lifecycle.presentationControllerWillDismiss(presentationController)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        lifecycle.presentationControllerDidDismiss()
    }
}
