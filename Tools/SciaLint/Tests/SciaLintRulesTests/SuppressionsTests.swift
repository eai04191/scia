@testable import SciaLintRules
import Testing

@Suite struct SuppressionsTests {
    private let path = "App/Sources/SessionController.swift"
    /// タスクを開始する行を、セッションに所属するオブジェクトの型`Owner`のメソッド内に配置する。行番号は`source`の行番号に2を足したものになる。
    private func lint(_ source: String) -> [Violation] {
        let wrapped = "extension Owner {\nfunc start() {\n\(source)\n}\n}"
        return Linter.lint(source: wrapped, path: path, rules: [.sessionTaskOutsideScope(owners: ["Owner"])])
    }

    @Test func disablesTheNextLine() {
        let source = """
        // scialint:disable:next session_task_outside_scope
        Task {}
        Task {}
        """
        #expect(lint(source).map(\.line) == [5])
    }

    @Test func disablesARegion() {
        let source = """
        // scialint:disable session_task_outside_scope
        Task {}
        // scialint:enable session_task_outside_scope
        Task {}
        """
        #expect(lint(source).map(\.line) == [6])
    }

    @Test func disablesTheSameLine() {
        let source = """
        Task {} // scialint:disable:this session_task_outside_scope
        """
        #expect(lint(source).isEmpty)
    }

    @Test func reportsUnknownRules() {
        let source = """
        // scialint:disable:next session_task_outside_scop
        Task {}
        """
        #expect(lint(source).map(\.rule) == ["scialint", "session_task_outside_scope"])
    }
}
