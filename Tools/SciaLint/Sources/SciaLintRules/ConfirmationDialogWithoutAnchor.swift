import SwiftSyntax

extension Rule {
    // confirmationDialogは、付けたビューからポップオーバーで出る。画面やFormに付けると、選択したボタンから離れた画面の中央に出る
    static let confirmationDialogWithoutAnchor = Rule(
        id: "confirmation_dialog_without_anchor",
        message: "confirmationDialogは、操作するButton、Picker、Menu、Toggleに付け、操作したものから出す。画面やFormに付けない",
        appliesTo: { $0.hasPrefix("App/") || $0.hasPrefix("ShareExtension/") },
        find: { tree in
            tree.all(FunctionCallExprSyntax.self)
                .compactMap { call -> AbsolutePosition? in
                    guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                          member.declName.baseName.text == "confirmationDialog",
                          let base = member.base else { return nil }
                    return anchorControls.contains(modifierRoot(of: base) ?? "") ? nil : member.declName.positionAfterSkippingLeadingTrivia
                }
        }
    )
}

private let anchorControls: Set<String> = ["Button", "Picker", "Menu", "Toggle"]
