import SwiftUI
import UIKit

/// 設定のメニューで選ぶ行（`PopUpChoiceRow`）の、名前と値の長さによる並び方。名前と値がそれぞれ1行で横に入らなければ2行に分ける。
/// 実物の設定の画面にない長さ（値が行の真ん中を越える、値が1行に入らない）を並べる。メニューで選んでも何も変わらない。
enum PopUpChoiceRowCatalog {
    @MainActor
    static func states() -> [CatalogState] {
        [
            state("名前も値も短い", title: "太さ", value: "レギュラー", isModified: true),
            state("値が行の真ん中を越える", title: "太さ", value: "アカウント設定に従う長めの値"),
            state("名前が長くて2行に分ける", title: "カスタム絵文字のアニメーションを再生する", value: "アカウント設定に従う"),
            state("値が1行に入らない", title: "太さ", value: "とても長い値がここに入ってこの行の幅にはどうやっても収まらない"),
        ]
    }

    @MainActor
    private static func state(_ name: String, title: String, value: String, isModified: Bool = false) -> CatalogState {
        CatalogState(title: name) {
            let controller = UIHostingController(rootView: Form {
                PopUpChoiceRow(title: title, selection: .constant(0), options: [(0, value, nil)], isModified: isModified, onOpen: {}, onTapTitle: {})
            })
            return CatalogControllerHost(controller, height: 170)
        }
    }
}
