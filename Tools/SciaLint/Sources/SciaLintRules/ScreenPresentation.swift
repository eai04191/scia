import SwiftSyntax

// 画面を足すときに、`scia://`で開く先（AppDestination）を足し忘れないよう、画面は開く先か「画面でない」ことを受け取る入口（App/Sources/Navigation/ScreenPresentation.swift）
// からだけ出す（AGENTS.mdの「シミュレーター」、docs/app-url.md）。UIKitの`present(_:animated:)`、`pushViewController(_:animated:)`、`setViewControllers(_:animated:)`と、
// SwiftUIの`NavigationLink`、`sheet`、`popover`、`fullScreenCover`、`navigationDestination`をじかに使うことを止める。
// 親のクラスの実装を呼ぶ`super.`と、デバッグ版だけに入るもの（App/Sources/Debug）は見ない
extension Rule {
    static let screenPresentation = Rule(
        id: "screen_presentation",
        message: "画面は開く先（AppDestination）か`.transient`を受け取る入口で出す。UIKitは`present(_:as:)`、`presentOnFrontmost(_:as:)`、`push(_:as:)`、SwiftUIは`NavigationLink(as:)`、`NavigationLink(page:)`、`sheet(isPresented:as:)`、`sheet(item:as:)`、`popover(isPresented:as:)`、`navigationDestination(item:as:)`。UIKitの`present(_:animated:)`、`pushViewController`、`setViewControllers`と、SwiftUIの`NavigationLink`、`sheet`、`popover`、`fullScreenCover`、`navigationDestination`をじかに使わない。入口のない形が要るときは、App/Sources/Navigation/ScreenPresentation.swiftに足す",
        appliesTo: { path in
            (path.hasPrefix("App/Sources/") || path.hasPrefix("ShareExtension/")) && !path.hasPrefix("App/Sources/Debug/")
        },
        find: { tree in
            tree.all(FunctionCallExprSyntax.self)
                .filter(\.presentsWithoutDestination)
                // 修飾子をつないだ式は、呼び出しの始まりがつないだ先頭になるので、`// scialint:disable:next`を書く行に合わせ、名前の位置で知らせる
                .map { $0.calledExpression.as(MemberAccessExprSyntax.self)?.declName.positionAfterSkippingLeadingTrivia ?? $0.positionAfterSkippingLeadingTrivia }
        }
    )
}

private extension FunctionCallExprSyntax {
    var presentsWithoutDestination: Bool {
        guard calledExpression.as(MemberAccessExprSyntax.self)?.base?.is(SuperExprSyntax.self) != true else { return false }
        switch calledName {
        case "pushViewController":
            return true
        case "setViewControllers":
            // ページの切り替え（`UIPageViewController`の`direction:`付き）は、画面を出すものではない
            return !hasArgument(labeled: "direction")
        case "present":
            return hasArgument(labeled: "animated") && !hasArgument(labeled: "as")
        case "NavigationLink":
            return calledExpression.is(DeclReferenceExprSyntax.self) && !hasArgument(labeled: "as") && !hasArgument(labeled: "page")
        case "sheet", "popover", "fullScreenCover":
            // `ReportView.sheet(draft:)`のような、シートを作る関数は見ない。SwiftUIの修飾子は、出すかを`isPresented:`か`item:`で受け取る
            return (hasArgument(labeled: "isPresented") || hasArgument(labeled: "item")) && !hasArgument(labeled: "as")
        case "navigationDestination":
            return !hasArgument(labeled: "as")
        default:
            return false
        }
    }
}
