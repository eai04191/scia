import SwiftSyntax

// 見た目の値を読む口（AppearanceSource）は、読む型（AppearanceReads）のinitにだけ渡す（docs/appearance.mdの「設定の画面の作り方」）。
// 作った口から値をじかに読むと、読んだ項目が読む型の宣言に現れず、設定の画面と強調表示が描画とずれる。
// 値を変える設定の画面（App/Sources/Settings）の中の描く部品も見る。デバッグ版だけに入るもの（App/Sources/Debug）は見ない
extension Rule {
    static let appearanceSourceOutsideReads = Rule(
        id: "appearance_source_outside_reads",
        message: "見た目の値を読む口（AppearanceSource）からじかに読まず、読む型（AppearanceReads）に渡して、そのプロパティから読む（docs/appearance.mdの「設定の画面の作り方」）",
        appliesTo: { path in
            (path.hasPrefix("App/Sources/") || path.hasPrefix("ShareExtension/")) && !path.hasPrefix("App/Sources/Debug/")
        },
        find: { tree in
            tree.all(MemberAccessExprSyntax.self)
                .filter { $0.base?.as(FunctionCallExprSyntax.self)?.calledName == "AppearanceSource" }
                .map(\.positionAfterSkippingLeadingTrivia)
        }
    )
}
