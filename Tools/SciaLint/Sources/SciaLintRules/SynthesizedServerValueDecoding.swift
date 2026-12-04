import SwiftSyntax

extension Rule {
    // .swiftlint.ymlの`server_value_without_check`は、`decode(Int.self`や`decode(URL.self`と記述された呼び出しだけを検出する。
    // `init(from:)`を書かずにコンパイラが自動生成した型は、その呼び出しがソースにないまま整数やURLを直接デコードするため、構文木から検出する。
    // 手動で実装した`init(from:)`がある型は、内部のデコード処理を`server_value_without_check`が検査する
    static let synthesizedServerValueDecoding = Rule(
        id: "synthesized_server_value_decoding",
        message: "サーバーから来る整数とURLを、コンパイラーが作るDecodableで直接読まない。init(from:)を書き、件数ならdecodeCount、上限ならServerLimit、URLならdecodeURLかdecodeRequiredURLで読む",
        appliesTo: { path in
            guard path.hasPrefix(serverValueRoot) else { return false }
            let folder = path.dropFirst(serverValueRoot.count).prefix { $0 != "/" }
            return serverValueFolders.contains(String(folder))
        },
        find: { tree in
            let extensions = tree.all(ExtensionDeclSyntax.self)
            let types = tree.all(StructDeclSyntax.self).map(DecodedType.init)
                + tree.all(ClassDeclSyntax.self).map(DecodedType.init)
                + tree.all(ActorDeclSyntax.self).map(DecodedType.init)
            return types.flatMap { $0.uncheckedProperties(extensions: extensions) }
        }
    )
}

private let serverValueRoot = "Packages/SciaCore/Sources/SciaCore/"
private let serverValueFolders: Set<String> = ["Models", "Networking", "Streaming", "XPosts"]
private let uncheckedTypeNames: Set<String> = ["Int", "URL"]

/// ストアドプロパティを持てる型の宣言。enumは自動生成されるDecodableで整数やURLのプロパティを読まないため対象外とする
private struct DecodedType {
    let node: Syntax
    let inheritance: InheritanceClauseSyntax?
    let members: MemberBlockSyntax

    init(_ decl: StructDeclSyntax) {
        node = Syntax(decl)
        inheritance = decl.inheritanceClause
        members = decl.memberBlock
    }

    init(_ decl: ClassDeclSyntax) {
        node = Syntax(decl)
        inheritance = decl.inheritanceClause
        members = decl.memberBlock
    }

    init(_ decl: ActorDeclSyntax) {
        node = Syntax(decl)
        inheritance = decl.inheritanceClause
        members = decl.memberBlock
    }

    /// 自動生成される`init(from:)`でデコードされる、整数またはURLのストアドプロパティの位置
    func uncheckedProperties(extensions: [ExtensionDeclSyntax]) -> [AbsolutePosition] {
        let name = node.qualifiedTypeName
        let own = extensions.filter { $0.extendedType.trimmedDescription == name }
        let isDecodable = inheritance.isDecodable || own.contains { $0.inheritanceClause.isDecodable }
        let hasDecoderInit = members.hasDecoderInit || own.contains { $0.memberBlock.hasDecoderInit }
        guard isDecodable, !hasDecoderInit else { return [] }
        let keys = members.codingKeys
        return members.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .filter { !$0.isStatic }
            .flatMap { variable in
                variable.bindings.filter { binding in
                    guard binding.accessorBlock.isStored, let type = binding.typeAnnotation?.type,
                          // 初期値のある`let`は、自動生成される`init(from:)`ではデコードされない
                          !(variable.bindingSpecifier.tokenKind == .keyword(.let) && binding.initializer != nil),
                          let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                    else { return false }
                    return (keys?.contains(name) ?? true) && type.mentionsUncheckedType
                }
            }
            .map(\.positionAfterSkippingLeadingTrivia)
    }
}

private extension Optional<InheritanceClauseSyntax> {
    var isDecodable: Bool {
        guard let self else { return false }
        return self.inheritedTypes.contains { inherited in
            guard let name = inherited.type.identifierNames.last else { return false }
            return name == "Decodable" || name == "Codable"
        }
    }
}

private extension Optional<AccessorBlockSyntax> {
    /// ストアドプロパティか。`willSet`と`didSet`だけならストアドプロパティのまま
    var isStored: Bool {
        guard let self else { return true }
        guard case .accessors(let accessors) = self.accessors else { return false }
        return accessors.allSatisfy { ["willSet", "didSet"].contains($0.accessorSpecifier.text) }
    }
}

private extension MemberBlockSyntax {
    var hasDecoderInit: Bool {
        members.contains { member in
            guard let initializer = member.decl.as(InitializerDeclSyntax.self) else { return false }
            let parameters = initializer.signature.parameterClause.parameters
            return parameters.count == 1 && parameters.first?.firstName.text == "from"
        }
    }

    /// `CodingKeys`が定義されていれば、そのcaseの名前一覧。列挙された名前のプロパティだけがデコードされる
    var codingKeys: Set<String>? {
        let keys = members.compactMap { $0.decl.as(EnumDeclSyntax.self) }.first { $0.name.text == "CodingKeys" }
        guard let keys else { return nil }
        return Set(keys.all(EnumCaseElementSyntax.self).map(\.name.text))
    }
}

private extension VariableDeclSyntax {
    var isStatic: Bool {
        modifiers.contains { ["static", "class"].contains($0.name.text) }
    }
}

private extension TypeSyntax {
    /// `Int`、`URL?`、`[Int]`、`[String: URL]`、`Foundation.URL`のように、整数またはURLを含む型か
    var mentionsUncheckedType: Bool {
        all(IdentifierTypeSyntax.self).contains { uncheckedTypeNames.contains($0.name.text) }
            || all(MemberTypeSyntax.self).contains { uncheckedTypeNames.contains($0.name.text) }
    }
}

private extension Syntax {
    /// `Outer.Inner`のように、外側の型名を付与した修飾名。同一ファイル内のextensionとの照合に使う
    var qualifiedTypeName: String {
        ([self] + ancestors).reversed().compactMap { node -> String? in
            if let decl = node.as(StructDeclSyntax.self) { return decl.name.text }
            if let decl = node.as(ClassDeclSyntax.self) { return decl.name.text }
            if let decl = node.as(ActorDeclSyntax.self) { return decl.name.text }
            if let decl = node.as(EnumDeclSyntax.self) { return decl.name.text }
            if let decl = node.as(ExtensionDeclSyntax.self) { return decl.extendedType.trimmedDescription }
            return nil
        }.joined(separator: ".")
    }
}
