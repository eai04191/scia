import SwiftSyntax

extension Rule {
    // UIViewRepresentableで包むコンポーネントは、sizeThatFitsで大きさを決めないと
    // 中身が大きさの希望を変え続けて並べ直しが止まらなくなることがある
    static let uiViewRepresentableWithoutSizeThatFits = Rule(
        id: "uiview_representable_without_size_that_fits",
        message: "UIViewRepresentableで包むコンポーネントはsizeThatFits(_:uiView:context:)を実装して大きさを決める",
        appliesTo: { ($0.hasPrefix("App/Sources/") && !$0.hasPrefix("App/Sources/Debug/")) || $0.hasPrefix("ShareExtension/") },
        find: { tree in
            let visitor = UIViewRepresentableVisitor(viewMode: .sourceAccurate)
            visitor.walk(tree)
            return visitor.positions
        }
    )
}

private final class UIViewRepresentableVisitor: SyntaxVisitor {
    var positions: [AbsolutePosition] = []

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        check(inheritance: node.inheritanceClause, members: node.memberBlock.members, nameToken: node.name)
        return .visitChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        check(inheritance: node.inheritanceClause, members: node.memberBlock.members, nameToken: node.name)
        return .visitChildren
    }

    private func check(inheritance: InheritanceClauseSyntax?, members: MemberBlockItemListSyntax, nameToken: TokenSyntax) {
        guard let inheritance else { return }
        let conforms = inheritance.inheritedTypes.contains { item in
            let name = item.type.trimmedDescription
            return name == "UIViewRepresentable" || name == "SwiftUI.UIViewRepresentable"
        }
        guard conforms else { return }
        let hasSizeThatFits = members.contains { member in
            guard let fn = member.decl.as(FunctionDeclSyntax.self) else { return false }
            return fn.name.text == "sizeThatFits"
        }
        if !hasSizeThatFits {
            positions.append(nameToken.positionAfterSkippingLeadingTrivia)
        }
    }
}
