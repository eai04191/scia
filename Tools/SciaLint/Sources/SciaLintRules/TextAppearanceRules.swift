import SwiftSyntax

extension Rule {
    // フォントサイズを数値で固定するとDynamic Typeに従わない。テキストスタイル（preferredFont）を使うか、UIFontMetricsでスケーリングするフォントで作る。
    // preferredFontのpointSizeから作ったフォントも生成時のサイズで固定されるため、等幅数字を使う場合はmonospacedDigitFont(forTextStyle:)で作る。
    // 表示領域のサイズが固定されていて文字を大きくできない場所（ステータスバーなど）に限り、拡大表示（Large Content Viewer）を付けた上で理由を明記し、このルールを除外する
    static let fixedFontSize = Rule(
        id: "fixed_font_size",
        message: "文字の大きさを数字で決め打ちしない。書式で作るか、UIFontMetricsで大きさを変える。数字の幅を揃えるときはmonospacedDigitFont(forTextStyle:)で作る",
        appliesTo: isReleaseAppFile,
        find: { tree in
            tree.all(FunctionCallExprSyntax.self)
                .filter { $0.makesFixedSizeFont && !$0.isScaled }
                .map(\.positionAfterSkippingLeadingTrivia)
        }
    )

    // 半透明の白い文字は明るい画像の上で読みにくくなる。「コントラストを上げる」設定に対応するため、dimmedWhiteText(alpha:)で作る
    static let dimmedWhiteText = Rule(
        id: "dimmed_white_text",
        message: "半透明の白い文字はdimmedWhiteText(alpha:)で作り、コントラストを上げる設定で不透明度を上げる",
        appliesTo: isReleaseAppFile,
        find: { tree in
            tree.all(FunctionCallExprSyntax.self)
                .filter { ($0.makesTranslucentWhite && $0.isUsedAsTextColor) || $0.dimsWhiteForeground }
                .map(\.positionAfterSkippingLeadingTrivia)
        }
    )

    // 背景に.tintColorをそのまま塗って白い要素を載せると、モノトーンのダークモードで白い背景に白い前景になり、ガラス内では他のボタンより明るく描画される。
    // 要素を載せる背景はTintFillから色を取る（バッジはTintBadgeLabelとTintSymbolBadge）。上に何も載せない背景に限り、理由を明記してこのルールを除外する
    static let rawTintBackground = Rule(
        id: "raw_tint_background",
        message: "地に.tintColorを直接塗らない。中身を載せる地の色はTintFill.colors(for:on:)から取る。上に何も載せない地だけ、理由を書いてこの規則を外す",
        appliesTo: isReleaseAppFile,
        find: { tree in
            tree.all(SequenceExprSyntax.self).compactMap { sequence in
                let elements = Array(sequence.elements)
                guard elements.count == 3, elements[1].is(AssignmentExprSyntax.self),
                      let target = elements[0].nameChainLast, ["backgroundColor", "baseBackgroundColor"].contains(target),
                      elements[2].isBareTintColor else { return nil }
                return sequence.positionAfterSkippingLeadingTrivia
            }
        }
    )

    private static let isReleaseAppFile: @Sendable (String) -> Bool = { path in
        ["App/Sources/", "ShareExtension/", "Packages/TextKit2Label/Sources/"].contains { path.hasPrefix($0) } && !path.hasPrefix("App/Sources/Debug/")
    }
}

private extension FunctionCallExprSyntax {
    static let fixedSizeFontFunctions: Set = ["systemFont", "boldSystemFont", "italicSystemFont", "monospacedSystemFont", "monospacedDigitSystemFont"]

    /// `UIFont.systemFont(ofSize:)`やSwiftUIの`.system(size:)`のように、サイズを数値で指定してフォントを生成しているか
    var makesFixedSizeFont: Bool {
        guard let name = calledName, let firstLabel = arguments.first?.label?.text else { return false }
        if Self.fixedSizeFontFunctions.contains(name) { return firstLabel == "ofSize" }
        return name == "system" && calledExpression.is(MemberAccessExprSyntax.self) && firstLabel == "size"
    }

    /// `UIFontMetrics(...).scaledFont(for:)`に渡して、Dynamic Typeに合わせているか
    var isScaled: Bool {
        ancestorsInStatement.contains { node in
            guard let argument = node.as(LabeledExprSyntax.self), argument.label?.text == "for",
                  let call = argument.parent?.parent?.as(FunctionCallExprSyntax.self) else { return false }
            return call.calledName == "scaledFont"
        }
    }

    /// `.white.withAlphaComponent(0.6)`や`Color.white.opacity(0.6)`のように、半透明の白を生成しているか
    var makesTranslucentWhite: Bool {
        guard ["withAlphaComponent", "opacity"].contains(calledName),
              let base = calledExpression.as(MemberAccessExprSyntax.self)?.base else { return false }
        return base.identifierNames.contains("white")
    }

    static func isTextColorName(_ name: String) -> Bool {
        name.lowercased().hasSuffix("textcolor") || name == "foregroundColor" || name == "foregroundStyle"
    }

    /// 文字色として使っているか。`textColor =`や`placeholderTextColor =`への代入、`textColor:`引数、`.foregroundStyle(...)`や`.foregroundColor(...)`、
    /// NSAttributedString属性の`[.foregroundColor: ...]`や`addAttribute(.foregroundColor, value: ...)`を対象とする。一度変数に入れてから渡すケースは判別しない
    var isUsedAsTextColor: Bool {
        ancestorsInStatement.contains { node in
            if let argument = node.as(LabeledExprSyntax.self) {
                if let label = argument.label?.text, Self.isTextColorName(label) { return true }
                guard let call = argument.parent?.parent?.as(FunctionCallExprSyntax.self) else { return false }
                if let name = call.calledName, Self.isTextColorName(name) { return true }
                // 属性キーを別の引数で渡す呼び出し
                return call.arguments.contains { other in
                    other.id != argument.id && other.expression.identifierNames.contains(where: Self.isTextColorName)
                }
            }
            if let element = node.as(DictionaryElementSyntax.self) {
                return element.key.identifierNames.contains(where: Self.isTextColorName)
            }
            if let sequence = node.as(SequenceExprSyntax.self) {
                let elements = Array(sequence.elements)
                guard elements.count >= 3, elements[1].is(AssignmentExprSyntax.self) else { return false }
                return elements[0].identifierNames.last.map(Self.isTextColorName) ?? false
            }
            return false
        }
    }

    /// `Text(title).foregroundStyle(.white).opacity(0.6)`のように、白い文字のビューに透明度を適用しているか
    var dimsWhiteForeground: Bool {
        guard calledName == "opacity", var receiver = calledExpression.as(MemberAccessExprSyntax.self)?.base else { return false }
        while true {
            if let call = receiver.as(FunctionCallExprSyntax.self) {
                if let name = call.calledName, Self.isTextColorName(name),
                   call.arguments.contains(where: { $0.expression.identifierNames.contains("white") }) {
                    return true
                }
                receiver = call.calledExpression
            } else if let member = receiver.as(MemberAccessExprSyntax.self), let base = member.base {
                receiver = base
            } else {
                return false
            }
        }
    }
}

private extension ExprSyntax {
    /// `.tintColor`または`UIColor.tintColor`そのものか。`.tintColor.withAlphaComponent(0.1)`のように薄めた色は要素を載せる背景ではないため含めない
    var isBareTintColor: Bool {
        guard let member = self.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "tintColor" else { return false }
        guard let base = member.base else { return true }
        return base.as(DeclReferenceExprSyntax.self)?.baseName.text == "UIColor"
    }
}
