import SwiftSyntax

extension Rule {
    // バーのボタンを長押ししたときのLarge Content Viewerは、UIBarButtonItemのtitleとSwiftUIのボタンのタイトルを出し、
    // accessibilityLabelは使わない。アイコンだけでタイトルがないと、文字を大きくしている人にはアイコンしか出ない。
    // UIBarButtonItem(customView:)は、作ったあとにtitleを代入するかを文をまたいで追えないので調べない。
    static let toolbarItemWithoutTitle = Rule(
        id: "toolbar_item_without_title",
        message: "アイコンのバーのボタンには名前を渡す。UIBarButtonItemはtitle:を、SwiftUIのツールバーのButtonとMenuはButton(_:systemImage:)かLabelを使う。長押しで出るラージコンテンツビューアはaccessibilityLabelを使わない",
        appliesTo: { $0.hasPrefix("App/") || $0.hasPrefix("ShareExtension/") },
        find: { tree in
            tree.all(FunctionCallExprSyntax.self)
                .filter { $0.isBarButtonItemWithoutTitle || ($0.isImageOnlyControl && $0.isInToolbar) }
                .map { $0.calledExpression.positionAfterSkippingLeadingTrivia }
        }
    )
}

private extension FunctionCallExprSyntax {
    /// `title: nil`と`title: ""`は、名前を渡していないものとして数える
    var isBarButtonItemWithoutTitle: Bool {
        guard calledName == "UIBarButtonItem", hasArgument(labeled: "image") else { return false }
        guard let title = arguments.first(where: { $0.label?.text == "title" })?.expression else { return true }
        if title.is(NilLiteralExprSyntax.self) { return true }
        if let literal = title.as(StringLiteralExprSyntax.self) { return literal.segments.trimmedDescription.isEmpty }
        return false
    }

    /// ラベルが`Image`だけの`Button`か`Menu`
    var isImageOnlyControl: Bool {
        guard let name = controlName, ["Button", "Menu"].contains(name), let label = labelClosure else { return false }
        guard label.statements.count == 1, let expression = label.statements.first?.item.as(ExprSyntax.self) else { return false }
        return modifierRoot(of: expression) == "Image"
    }

    /// `Button`か`SwiftUI.Button`のように、ビューを作る呼び出しの名前
    private var controlName: String? {
        if let reference = calledExpression.as(DeclReferenceExprSyntax.self) { return reference.baseName.text }
        if let member = calledExpression.as(MemberAccessExprSyntax.self),
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "SwiftUI" {
            return member.declName.baseName.text
        }
        return nil
    }

    /// `label:`の閉包。`Button(action:)`と`Menu(content:)`では、後ろに置いた閉包がラベルになる
    private var labelClosure: ClosureExprSyntax? {
        if let labeled = additionalTrailingClosures.first(where: { $0.label.text == "label" }) { return labeled.closure }
        if let argument = arguments.first(where: { $0.label?.text == "label" }) { return argument.expression.as(ClosureExprSyntax.self) }
        if hasArgument(labeled: "action") || hasArgument(labeled: "content") { return trailingClosure }
        return nil
    }

    /// `.toolbar`か`ToolbarItem`に渡した中身にあるか。`Form { ... }.toolbar { ... }`の`Form`の中身は、
    /// `.toolbar`の呼び出しの`calledExpression`の側にあるので、ツールバーの中に数えない。
    /// ツールバーのボタンに付けた`.sheet { ... }`や`.contextMenu { ... }`のような修飾子に渡した中身は、別の画面かメニューに出るので、そこで止める
    var isInToolbar: Bool {
        var child = Syntax(self)
        for node in ancestors {
            defer { child = node }
            guard let call = node.as(FunctionCallExprSyntax.self), child.id != call.calledExpression.id else { continue }
            if ["toolbar", "ToolbarItem", "ToolbarItemGroup"].contains(call.calledName ?? "") { return true }
            // `SwiftUI.HStack { ... }`のように、モジュールで修飾して作るビューは修飾子ではない
            if let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base,
               base.as(DeclReferenceExprSyntax.self)?.baseName.text != "SwiftUI" { return false }
        }
        return false
    }
}
