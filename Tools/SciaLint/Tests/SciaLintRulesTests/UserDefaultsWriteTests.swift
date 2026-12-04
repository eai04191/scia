@testable import SciaLintRules
import Testing

@Suite struct UserDefaultsWriteTests {
    private func violations(_ source: String, path: String = "Packages/SciaCore/Sources/SciaCore/Settings/Sample.swift", writers: Set<String> = []) -> Int {
        Linter.lint(source: source, path: path, rules: [.userDefaultsWriteOutsideWriter(writers: writers)]).count
    }

    /// `UserDefaultsWriter`を宣言していない型の中で書き込むと、レシーバの記述方法によらず違反とする。
    @Test func flagsWritesOutsideWriters() {
        #expect(violations("final class Model {\n    func save() { defaults.set(true, forKey: \"a\") }\n}") == 1)
        #expect(violations("final class Model {\n    func save() { UserDefaults.standard.set(1, forKey: key) }\n}") == 1)
        #expect(violations("final class Model {\n    func save() { store?.setValue(1, forKey: key) }\n}") == 1)
        #expect(violations("func save() { defaults.set(1, forKey: key) }", path: "App/Sources/Timeline/Sample.swift") == 1)
    }

    /// 宣言した型の中と、その型のextension内は書き込みを許可する。
    @Test func allowsWritesInsideWriters() {
        #expect(violations("final class History {\n    func save() { defaults.set([], forKey: key) }\n}", writers: ["History"]) == 0)
        #expect(violations("extension History {\n    func clear() { defaults.set(nil, forKey: key) }\n}", writers: ["History"]) == 0)
    }

    /// 読み取りや、キャッシュの`setValue(_:forKey:cost:)`は対象外とする。
    @Test func ignoresReadsAndOtherSignatures() {
        #expect(violations("final class Model {\n    func load() -> Bool { defaults.bool(forKey: key) }\n}") == 0)
        #expect(violations("final class Model {\n    func keep() { cache.setValue(image, forKey: key, cost: 1) }\n}") == 0)
        #expect(violations("final class Model {\n    func keep() { layer.setValue(1, forKeyPath: \"transform\") }\n}") == 0)
    }

    @Test func ignoresDebugOnlySources() {
        #expect(violations("func save() { window.setValue(title, forKey: \"title\") }", path: "App/Sources/Debug/MacWindowTitle.swift") == 0)
    }

    /// ネストされた型は、外側の型を含めた修飾名で照合する。宣言済みの型と同名でも、別の型にネストされた未宣言の型は許可しない。
    @Test func matchesNestedTypesByQualifiedName() {
        func violations(_ source: String, declaredIn declarations: String) -> Int {
            self.violations(source, writers: UserDefaultsWriters.types(in: [declarations, source]))
        }
        let nested = "enum Feature {\n    final class History {\n        func save() { defaults.set(true, forKey: key) }\n    }\n}"
        #expect(violations(nested, declaredIn: "final class History: UserDefaultsWriter {}") == 1)
        #expect(violations(nested, declaredIn: "extension Feature.History: UserDefaultsWriter {}") == 0)
        let qualifiedExtension = "extension Feature.History {\n    func save() { defaults.set(true, forKey: key) }\n}"
        #expect(violations(qualifiedExtension, declaredIn: "enum Feature {\n    final class History: UserDefaultsWriter {}\n}") == 0)
    }

    /// 書き込みを許可する型は、型宣言またはextensionで`UserDefaultsWriter`を宣言したもの。
    @Test func writersAreDeclaredByType() {
        let writers = UserDefaultsWriters.types(in: [
            "final class History: UserDefaultsWriter {}",
            "enum Storage: UserDefaultsWriter {}",
            "struct Later {}\nextension Later: UserDefaultsWriter {}",
            "final class Plain {}",
            "enum Feature {\n    final class Inner: UserDefaultsWriter {}\n}",
        ])
        #expect(writers == ["History", "Storage", "Later", "Feature.Inner"])
    }
}
