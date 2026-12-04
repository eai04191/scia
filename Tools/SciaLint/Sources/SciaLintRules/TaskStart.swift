import SwiftSyntax

/// タスクを開始する呼び出し（`Task { }`、`Task<Value, Failure>.detached { }`、SwiftUIの`.task { }`など）
struct TaskStart {
    enum Kind: Equatable {
        /// `Task`のイニシャライザや型メソッドの呼び出し。メソッド名は`detached`、`immediate`など。`Task { }`と`Task(...) { }`はnil
        case task(String?)
        /// SwiftUIの`.task`
        case modifier
    }

    static let taskFunctions: Set = ["init", "detached", "immediate", "immediateDetached"]
    /// 通信の目的を指定する引数を持たない関数
    static let unnamedFunctions: Set = ["init", "detached", "immediateDetached"]

    let kind: Kind
    let call: FunctionCallExprSyntax

    init?(_ call: FunctionCallExprSyntax) {
        let called = call.calledExpression
        if called.isTaskType {
            kind = .task(nil)
        } else if let member = called.as(MemberAccessExprSyntax.self) {
            let name = member.declName.baseName.text
            if let base = member.base, base.isTaskType, Self.taskFunctions.contains(name) {
                kind = .task(name)
            } else if name == "task" {
                kind = .modifier
            } else {
                return nil
            }
        } else {
            return nil
        }
        self.call = call
    }

    /// 最初の引数が`.action`のように`.`で始まるラベルなしの値か
    var namesPurpose: Bool {
        guard let first = call.arguments.first, first.label == nil else { return false }
        return first.expression.isLeadingDotMember
    }

    /// 引数が`.withoutRequests`だけか
    var isWithoutRequests: Bool {
        call.arguments.count == 1 && call.arguments.first.map { $0.label == nil && $0.expression.leadingDotMemberName == "withoutRequests" } == true
    }

    /// 引数がなく、クロージャが`{ @MainActor in`で始まるか
    var hopsToMainActor: Bool {
        guard call.arguments.isEmpty, let closure = call.trailingClosure else { return false }
        return closure.signature?.attributes.contains { attribute in
            attribute.as(AttributeSyntax.self)?.attributeName.as(IdentifierTypeSyntax.self)?.name.text == "MainActor"
        } ?? false
    }
}

private extension ExprSyntax {
    /// `Task`または`Task<Value, Failure>`か（`_Concurrency.Task`のようなモジュール修飾も含む）
    var isTaskType: Bool {
        if isStandardType("Task") { return true }
        if let specialized = self.as(GenericSpecializationExprSyntax.self) { return specialized.expression.isTaskType }
        return false
    }
}

extension SourceFileSyntax {
    var taskStarts: [TaskStart] {
        all(FunctionCallExprSyntax.self).compactMap(TaskStart.init)
    }

    /// `Task.detached`のように、目的を指定できない関数を参照する式。直接呼び出さずに関数として取り出す書き方も含む
    var unnamedTaskFunctions: [MemberAccessExprSyntax] {
        all(MemberAccessExprSyntax.self).filter { member in
            guard let base = member.base, base.isTaskType else { return false }
            return TaskStart.unnamedFunctions.contains(member.declName.baseName.text)
        }
    }
}
