import SwiftParser
import SwiftSyntax

// docs/app-url.mdの「開ける画面」が、開ける画面をすべて書いているか（AGENTS.mdの「画面を足したら、AppDestinationに開く先を足し、docs/app-url.mdにも書く」）。
// URLの入口（`AppDestination.url(scheme:)`の行き先の名前）、設定の画面（`SettingsPage`の名前）、見た目のグループの画面（`unboundGroupIDs`）を、コードの宣言から集めて、docsに書いてあるかを見る。
// テストにしないのは、テストは`.md`だけを変えたときに走り直さず、テストを任せる別のMacへdocsを送らないため
public enum AppURLDocs {
    public static let id = "app_url_docs"

    /// docsに書いていない名前。
    /// - Parameter destination: `AppDestination.swift`の中身。`SettingsPage`も同じファイルにある。
    /// - Parameter groupSources: `unboundGroupIDs`を宣言したファイルの中身。
    public static func missingNames(destination: String, groupSources: [String], docs: String) -> [String] {
        let tree = Parser.parse(source: destination)
        let documented = names(in: docs)
        var missing: [String] = []
        for host in hosts(in: tree) where !docs.contains("scia://\(host)") {
            missing.append("scia://\(host)")
        }
        for page in settingsPages(in: tree) where !documented.contains(page) {
            missing.append("settings/\(page)")
        }
        for source in groupSources {
            for id in unboundGroupIDs(in: Parser.parse(source: source)) where !documented.contains(id) {
                missing.append(id)
            }
        }
        return missing
    }

    /// `url(scheme:)`が組む行き先の、最初の名前（`scia://<名前>`）。
    static func hosts(in tree: SourceFileSyntax) -> [String] {
        guard let function = tree.all(FunctionDeclSyntax.self).first(where: { $0.name.text == "url" }) else { return [] }
        var hosts: [String] = []
        for switchCase in function.all(SwitchCaseSyntax.self) {
            guard let tuple = switchCase.statements.first?.item.as(ExpressionStmtSyntax.self)?.expression.as(TupleExprSyntax.self)
                ?? switchCase.statements.first?.item.as(TupleExprSyntax.self),
                let first = tuple.elements.first?.expression.as(StringLiteralExprSyntax.self) else { continue }
            let host = first.segments.description
            if !hosts.contains(host) { hosts.append(host) }
        }
        return hosts
    }

    /// `SettingsPage`の、URLで開ける画面の名前。説明に「URLでは開かない」と書いた画面は除く。
    static func settingsPages(in tree: SourceFileSyntax) -> [String] {
        guard let settings = tree.all(EnumDeclSyntax.self).first(where: { $0.name.text == "SettingsPage" }) else { return [] }
        return settings.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }.flatMap { decl -> [String] in
            guard !decl.leadingTrivia.description.contains("URLでは開かない") else { return [] }
            return decl.elements.map { element in
                element.rawValue?.value.as(StringLiteralExprSyntax.self)?.segments.description ?? element.name.text
            }
        }
    }

    /// `unboundGroupIDs`に並べた分類の名前。
    static func unboundGroupIDs(in tree: SourceFileSyntax) -> [String] {
        tree.all(VariableDeclSyntax.self)
            .filter { $0.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "unboundGroupIDs" }
            .flatMap { $0.all(StringLiteralExprSyntax.self).map(\.segments.description) }
    }

    /// docsの`名前`と`settings/名前`、`<a|b>-actions`のようにまとめて書いた名前を、すべて開いて返す。
    static func names(in docs: String) -> Set<String> {
        var names: Set<String> = []
        for match in docs.matches(of: /`([^`]+)`/) {
            var text = String(match.1)
            for prefix in ["scia://settings/", "settings/"] where text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count))
            }
            text = String(text.prefix { $0 != "/" })
            if let group = text.firstMatch(of: /<([^>]+)>(.*)/) {
                for name in group.1.split(separator: "|") {
                    names.insert(String(name) + group.2)
                }
            } else {
                names.insert(text)
            }
        }
        return names
    }
}
