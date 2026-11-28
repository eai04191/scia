import SwiftSyntax

// 見た目の項目は、コンポーネントが受け取る読む型（AppearanceReads）を通してだけ読む（docs/appearance.mdの「設定の画面の作り方」）。
// 設定からじかに読むと、設定の画面に並ぶ項目（読む型が読んだ項目から求める）と、描画が読む項目がずれ、強調表示にも出ない。
// 値を変える設定の画面（App/Sources/Settings）と、デバッグ版だけに入るもの（App/Sources/Debug）は見ない
extension Rule {
    static let appearanceReadOutsideReads = Rule(
        id: "appearance_read_outside_reads",
        message: "見た目の項目は設定からじかに読まず、読む型（AppearanceReads）のプロパティから読む。投稿の外にも効く項目は`settings.global`から読む（docs/appearance.mdの「設定の画面の作り方」）",
        appliesTo: { path in
            (path.hasPrefix("App/Sources/") || path.hasPrefix("ShareExtension/"))
                && !["App/Sources/Settings/", "App/Sources/Debug/"].contains { path.hasPrefix($0) }
        },
        find: { tree in
            let values = tree.all(FunctionCallExprSyntax.self)
                .filter(\.readsAppearanceValue)
                .map(\.positionAfterSkippingLeadingTrivia)
            let choices = tree.all(MemberAccessExprSyntax.self)
                .filter(\.readsAppearanceChoice)
                .map(\.positionAfterSkippingLeadingTrivia)
            return values + choices
        }
    )
}

private extension FunctionCallExprSyntax {
    static let catalogs: Set = ["AppearanceCatalog", "NotificationAppearanceCatalog", "AppearanceTexts"]

    /// `settings.value(of: AppearanceCatalog.avatarSize)`のように、見た目の数値の項目を設定から読むか
    var readsAppearanceValue: Bool {
        guard calledName == "value", let argument = arguments.first, argument.label?.text == "of" else { return false }
        return !Self.catalogs.isDisjoint(with: argument.expression.identifierNames)
    }
}

private extension MemberAccessExprSyntax {
    /// 選んで決める項目を設定から読むか。`settings.appearance.emojiStyle`と、選ぶまでサーバーの設定に従う項目（`settings.mediaDisplay`など）。
    /// 項目でない選択（`revealsAllPartsInThread`はレイアウトの設定）は見ない
    var readsAppearanceChoice: Bool {
        let name = declName.baseName.text
        guard let base = base?.unwrapped else { return false }
        if ["mediaDisplay", "animatesAvatars", "animatesCustomEmojis"].contains(name) {
            return base.nameChainLast?.lowercased().hasSuffix("settings") == true && !isAssigned
        }
        guard let appearance = base.as(MemberAccessExprSyntax.self), appearance.declName.baseName.text == "appearance",
              appearance.base?.nameChainLast?.lowercased().hasSuffix("settings") == true else { return false }
        return !["revealsAllPartsInThread", "revealingAllParts"].contains(name) && !isAssigned
    }

    /// 値を入れる側（`settings.appearance.x = ...`）か。設定を変えるのは読むことではないので見ない
    var isAssigned: Bool {
        // 列の要素は`ExprListSyntax`に入るので、その親が代入の列か見る
        guard let sequence = parent?.as(ExprListSyntax.self)?.parent?.as(SequenceExprSyntax.self) else { return false }
        let elements = Array(sequence.elements)
        return elements.count == 3 && elements[1].is(AssignmentExprSyntax.self) && elements[0].id == id
    }
}
