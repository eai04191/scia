@testable import SciaLintRules
import Testing

@Suite struct TaskWithoutRequestPurposeTests {
    private func violations(_ statement: String, path: String = "App/Sources/Foo.swift") -> Int {
        Linter.lint(source: statement, path: path, rules: [.taskWithoutRequestPurpose]).count
    }

    @Test(arguments: [
        "Task { await load() }",
        "Task(priority: .high) { await load() }",
        "Task<Void, Never> { await load() }",
        "Task.immediate { await load() }",
        "Task.detached { await load() }",
        "Task.detached(.action) { await load() }",
        "Task<Void, Never>.detached { await load() }",
        "Task.init { await load() }",
        "Task.immediateDetached { await load() }",
        "view.task { await load() }",
        "view.task(id: id) { await load() }",
        "_Concurrency.Task { await load() }",
        "_Concurrency.Task<Void, Never>.detached { await load() }",
        // 関数として取り出したところで止める
        "let start = Task<Void, Never>.detached",
        // 引数を複数行に分けても見つける
        """
        Task(
            priority: .high
        ) {
            await load()
        }
        """,
    ])
    func flagsTasksWithoutPurpose(_ statement: String) {
        #expect(violations(statement) == 1)
    }

    @Test(arguments: [
        "Task(.action) { await load() }",
        "Task(.withoutRequests) { await load() }",
        "Task(.action(.refresh), priority: .high) { await load() }",
        "Task<Void, Never>(.display) { await load() }",
        "Task.immediate(.withoutRequests) { await load() }",
        "view.task(.action) { await load() }",
        "view.task(.withoutRequests, id: id) { await load() }",
        "try await Task.sleep(for: .seconds(1))",
        "await Task.yield()",
        "if Task.isCancelled { return }",
        "let task: Task<Void, Never>? = nil",
        // 引数を複数行に分けても、目的を名乗っていれば止めない
        """
        Task(
            .action
        ) {
            await load()
        }
        """,
    ])
    func allowsTasksWithPurpose(_ statement: String) {
        #expect(violations(statement) == 0)
    }

    @Test func skipsDebugAndCore() {
        #expect(violations("Task { }", path: "App/Sources/Debug/Foo.swift") == 0)
        #expect(violations("Task { }", path: "Packages/SciaCore/Sources/SciaCore/Foo.swift") == 0)
    }
}

@Suite struct SessionTaskOutsideScopeTests {
    /// `statement`を、セッションの持ち物の型`Owner`の関数の中に置いて調べる。
    private func violations(_ statement: String, in type: String = "Owner", path: String = "App/Sources/Foo.swift") -> Int {
        let source = "final class \(type) {\n    func start() {\n        \(statement)\n    }\n}"
        return Linter.lint(source: source, path: path, rules: [.sessionTaskOutsideScope(owners: ["Owner"])]).count
    }

    @Test(arguments: [
        "Task { await load() }",
        "Task(.action) { await load() }",
        "Task(.withoutRequests, priority: .high) { await load() }",
        "Task.detached { await load() }",
        "Task.immediate(.action) { await load() }",
        "Task<Void, Never> { await load() }",
        "Task(.action) { @MainActor in await load() }",
        "_Concurrency.Task { await load() }",
    ])
    func flagsTasksOutsideTheScope(_ statement: String) {
        #expect(violations(statement) == 1)
    }

    @Test(arguments: [
        "Task(.withoutRequests) { await load() }",
        "Task { @MainActor in self.update() }",
        "Task { @MainActor [weak self] in self?.update() }",
        "scope.run(.action) { await load() }",
        "view.task { await load() }",
        "try await Task.sleep(for: .seconds(1))",
    ])
    func allowsScopedOrHoppingTasks(_ statement: String) {
        #expect(violations(statement) == 0)
    }

    /// 持ち物の型の中で始める処理だけを調べる。持ち物の型は、どのファイルにあっても、拡張の中でも調べる。
    @Test func checksOnlySessionOwnedTypes() {
        #expect(violations("Task { }", in: "Other") == 0)
        #expect(violations("Task { }", path: "Packages/SciaCore/Sources/SciaCore/Thread/ThreadModel.swift") == 1)
        let source = "extension Owner {\n    func more() { Task { } }\n}"
        #expect(Linter.lint(source: source, path: "App/Sources/Debug/Owner+Debug.swift", rules: [.sessionTaskOutsideScope(owners: ["Owner"])]).count == 1)
    }

    /// 持ち物の型は、`TaskScope`を持つ型と、`SessionOwned`を宣言した型。拡張で宣言してもよい。
    @Test func ownersAreDeclaredByType() {
        let owners = SessionOwnership.ownerTypes(in: [
            "final class Model {\n    private let tasks: TaskScope\n}",
            "final class Controller: NSObject, SessionOwned {}",
            "final class Later {}\nextension Later: SessionOwned {}",
            "final class Plain {\n    let name: String\n}",
        ])
        #expect(owners == ["Model", "Controller", "Later"])
    }
}
