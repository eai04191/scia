import SwiftParser
import SwiftSyntax

/// セッションに所属するオブジェクトの型。`TaskScope`を持つ型と、`SessionOwned`を宣言した型。`session_task_outside_scope`は、この型の中で始める処理を調べる。
/// 型の宣言から決めるので、新しく所属する型を追加した場合も、`TaskScope`を持つか`SessionOwned`を宣言すれば調査対象に入る。
public enum SessionOwnership {
    public static func ownerTypes(in sources: [String]) -> Set<String> {
        var owners: Set<String> = []
        for source in sources {
            let tree = Parser.parse(source: source)
            for decl in tree.all(DeclSyntax.self) {
                guard let type = TypeDecl(decl) else { continue }
                if type.inherited.contains("SessionOwned") || type.storesTaskScope {
                    owners.insert(type.name)
                }
            }
        }
        return owners
    }
}

/// 型またはextensionの宣言。
struct TypeDecl {
    let name: String
    let inherited: [String]
    let members: MemberBlockItemListSyntax

    init?(_ decl: some SyntaxProtocol) {
        if let type = decl.as(ClassDeclSyntax.self) {
            self.init(name: type.name.text, inheritance: type.inheritanceClause, members: type.memberBlock.members)
        } else if let type = decl.as(StructDeclSyntax.self) {
            self.init(name: type.name.text, inheritance: type.inheritanceClause, members: type.memberBlock.members)
        } else if let type = decl.as(EnumDeclSyntax.self) {
            self.init(name: type.name.text, inheritance: type.inheritanceClause, members: type.memberBlock.members)
        } else if let type = decl.as(ActorDeclSyntax.self) {
            self.init(name: type.name.text, inheritance: type.inheritanceClause, members: type.memberBlock.members)
        } else if let type = decl.as(ExtensionDeclSyntax.self) {
            self.init(name: type.extendedType.trimmedDescription, inheritance: type.inheritanceClause, members: type.memberBlock.members)
        } else {
            return nil
        }
    }

    private init(name: String, inheritance: InheritanceClauseSyntax?, members: MemberBlockItemListSyntax) {
        self.name = name
        inherited = inheritance?.inheritedTypes.map(\.type.trimmedDescription) ?? []
        self.members = members
    }

    /// `TaskScope`型のプロパティを持つか。
    var storesTaskScope: Bool {
        members.contains { member in
            member.decl.as(VariableDeclSyntax.self)?.bindings.contains { binding in
                guard let type = binding.typeAnnotation?.type.trimmedDescription else { return false }
                return type == "TaskScope" || type == "TaskScope?"
            } == true
        }
    }
}

extension SyntaxProtocol {
    /// 最も内側の型またはextensionの名前。
    var enclosingTypeName: String? {
        var node = parent
        while let current = node {
            if let type = TypeDecl(current) { return type.name }
            node = current.parent
        }
        return nil
    }
}
