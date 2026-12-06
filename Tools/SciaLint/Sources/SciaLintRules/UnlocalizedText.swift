import SwiftSyntax

// 使う人に見える文言は、`String(localized:bundle:)`でString Catalog（Localizable.xcstrings）から引く。日本語の文字を含む文字列リテラルを、カタログを通さずに書いたら止める。
// 表示に使わない文字列は見ない。止める理由やログ（`isOutsideUI`）、`#if DEBUG`の枝、パターン、辞書のキー、比べる相手、文字列の検索に渡すもの。
// ほかに表示に使わないもの（入力の記号の対応表、伏せ字の文字など）は、`// scialint:disable:next unlocalized_text`で外す
extension Rule {
    static let unlocalizedText = Rule(
        id: "unlocalized_text",
        message: "使う人に見える文言は`String(localized: \"…\", bundle: .module)`で書き、カタログ（Localizable.xcstrings）から引く。文の一部を返してつなげず、文を丸ごと1つの文言にする。表示に使わない文字列なら`// scialint:disable:next unlocalized_text`で外す",
        appliesTo: { path in
            path.hasPrefix("Packages/SciaCore/Sources/SciaCore/")
                && !path.hasPrefix("Packages/SciaCore/Sources/SciaCore/Tuning/")
                && !path.hasSuffix(".generated.swift")
        },
        find: { tree in
            tree.all(StringLiteralExprSyntax.self)
                .filter { $0.containsJapanese && !$0.isOutsideUI && !$0.isInDebugOnlyBranch && !$0.isLocalizedText && !$0.isNotDisplayed }
                .map(\.positionAfterSkippingLeadingTrivia)
        }
    )
}

extension StringLiteralExprSyntax {
    /// `String(localized:)`のキーか、その`defaultValue:`か`comment:`か
    var isLocalizedText: Bool {
        localizedStringArgument.map { ["localized", "defaultValue", "comment"].contains($0) } ?? false
    }

    /// 画面に出さず、文字の並びを比べたり探したりするのに使う文字列か。`case "："`のパターン、辞書のキー、`==`で比べる相手、`hasPrefix`などの検索に渡すもの
    var isNotDisplayed: Bool {
        guard let parent else { return false }
        if parent.is(ExpressionPatternSyntax.self) { return true }
        if let element = parent.as(DictionaryElementSyntax.self) { return element.key.id == id }
        if let sequence = parent.as(ExprListSyntax.self) {
            let elements = Array(sequence)
            guard let index = elements.firstIndex(where: { $0.id == id }) else { return false }
            return [index - 1, index + 1].filter(elements.indices.contains).contains { neighbor in
                ["==", "!=", "~="].contains(elements[neighbor].as(BinaryOperatorExprSyntax.self)?.operator.text)
            }
        }
        if let argument = parent.as(LabeledExprSyntax.self),
           let name = argument.parent?.parent?.as(FunctionCallExprSyntax.self)?.calledName {
            return Self.searchFunctions.contains(name)
        }
        return false
    }

    private static let searchFunctions: Set = ["contains", "hasPrefix", "hasSuffix", "range", "firstRange", "firstIndex", "replacingOccurrences", "split", "components", "starts", "trimmingPrefix"]
}
