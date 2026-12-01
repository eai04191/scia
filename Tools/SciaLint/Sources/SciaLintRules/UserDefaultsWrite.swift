import SwiftParser
import SwiftSyntax

// 使う人が選んだ設定は、保存先のドキュメントに書く（docs/settings-storage.md）。UserDefaultsに直接書くと、ほかのビルドで読み書きしたときに残す決まりの外に置かれ、知らないうちに失われる。
// 直接書いてよいのは、`UserDefaultsWriter`を宣言した型（保存先そのものと、docsの「対象」が外した、アプリが保持しておくだけの値を書く型）だけにする。
// 書き込みは呼び出しの形（`set(_:forKey:)`、`setValue(_:forKey:)`）で見つける。構文だけでは受け手の型が分からないので、KVCで別のオブジェクトに書く呼び出しも当たる。
// 読み取りは見ない。書かなければ値は残らないため。デバッグ版だけに入るもの（App/Sources/Debug）は見ない
extension Rule {
    static func userDefaultsWriteOutsideWriter(writers: Set<String>) -> Rule {
        Rule(
            id: "user_defaults_write_outside_writer",
            message: "使う人が選んだ設定はUserDefaultsに直接書かず、保存先のドキュメントに書く（docs/settings-storage.md）。アプリが保持しておくだけの値なら、書く型にUserDefaultsWriterを宣言する",
            appliesTo: { path in
                (path.hasPrefix("App/Sources/") || path.hasPrefix("ShareExtension/") || path.hasPrefix("Packages/SciaCore/Sources/SciaCore/"))
                    && !path.hasPrefix("App/Sources/Debug/")
            },
            find: { tree in
                tree.all(FunctionCallExprSyntax.self)
                    .filter { call in call.isKeyedWrite && !(call.enclosingQualifiedTypeName.map(writers.contains) ?? false) }
                    .map(\.positionAfterSkippingLeadingTrivia)
            }
        )
    }
}

/// `UserDefaultsWriter`を宣言した型の、入れ子の外側を含めた名前（`Feature.History`）。拡張で宣言してもよく、宣言した型の拡張の中も書いてよい。
/// 末尾の名前だけで突き合わせると、宣言した型と同じ名前の、宣言していない入れ子の型も通してしまう。
public enum UserDefaultsWriters {
    public static func types(in sources: [String]) -> Set<String> {
        var writers: Set<String> = []
        for source in sources {
            for decl in Parser.parse(source: source).all(DeclSyntax.self) {
                guard let type = TypeDecl(decl), type.inherited.contains("UserDefaultsWriter"), let name = decl.qualifiedTypeName else { continue }
                writers.insert(name)
            }
        }
        return writers
    }
}

private extension SyntaxProtocol {
    /// 型か型の拡張の宣言なら、外側の型の名前を`.`でつないだ名前。拡張の名前は書いたとおり（`extension Feature.History`なら`Feature.History`）。
    var qualifiedTypeName: String? {
        guard let type = TypeDecl(self) else { return nil }
        return [parent?.enclosingQualifiedTypeName, type.name].compactMap(\.self).joined(separator: ".")
    }

    /// いちばん内側の、型か型の拡張の`qualifiedTypeName`。
    var enclosingQualifiedTypeName: String? {
        var node: Syntax? = Syntax(self)
        while let current = node {
            if let name = current.qualifiedTypeName { return name }
            node = current.parent
        }
        return nil
    }
}

private extension FunctionCallExprSyntax {
    /// `x.set(値, forKey: キー)`か`x.setValue(値, forKey: キー)`。キャッシュの`setValue(_:forKey:cost:)`のように引数がほかにあるものは当てない
    var isKeyedWrite: Bool {
        guard let name = calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text, ["set", "setValue"].contains(name) else { return false }
        let labels = arguments.map { $0.label?.text }
        return labels == [nil, "forKey"]
    }
}
