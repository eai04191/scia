import SwiftSyntax

// ユーザーに表示する文言はSciaCoreに置く。iOSアプリ側に書くと、SciaCoreだけを共有する別のUI（AppKitのMac版など）が同じ文言を使えず、UIごとに言い回しがずれる。
// 日本語の文字を含む文字列リテラルをユーザー表示用文言として検出する。内部向け文字列（preconditionFailureなどの理由やログ）と、
// デバッグビルド専用コード（App/Sources/Debug、違和感レポート、`#if DEBUG`ブロック）、`Config/app-info.json`から生成されたファイルは対象外とする
extension Rule {
    static let userTextOutsideCore = Rule(
        id: "user_text_outside_core",
        message: "使う人に見える文言はSciaCoreに置き、ここでは読むだけにする。値を埋める文言は、埋める値を受け取って文を丸ごと返す関数にする（AGENTS.mdの「文言の判断基準」）",
        appliesTo: { path in
            path.hasPrefix("App/Sources/")
                && !["App/Sources/Debug/", "App/Sources/DiscomfortReport/"].contains { path.hasPrefix($0) }
                && !path.hasSuffix(".generated.swift")
        },
        find: { tree in
            tree.all(StringLiteralExprSyntax.self)
                .filter { $0.containsJapanese && !$0.isOutsideUI && !$0.isInDebugOnlyBranch }
                .map(\.positionAfterSkippingLeadingTrivia)
        }
    )
}

extension StringLiteralExprSyntax {
    /// ひらがな、カタカナ、漢字、日本語の句読点（「、」「。」「・」など）、全角の記号（「（」「：」など）のどれかを含むか。
    /// 句読点や全角記号だけでも値を日本語の文として結合する書き方（`"\(名前)、\(ハンドル)"`）になり得るため検出対象とする
    var containsJapanese: Bool {
        literalText.unicodeScalars.contains { scalar in
            [0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xFF01...0xFF60].contains { $0.contains(scalar.value) }
        }
    }
}
