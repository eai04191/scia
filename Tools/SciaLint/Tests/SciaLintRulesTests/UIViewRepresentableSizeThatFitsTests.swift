import SciaLintRules
import Testing

struct UIViewRepresentableSizeThatFitsTests {
    @Test func flagsUIViewRepresentableWithoutSizeThatFits() {
        let source = """
        import SwiftUI

        struct WrappedView: UIViewRepresentable {
            func makeUIView(context: Context) -> UIView { UIView() }
            func updateUIView(_ uiView: UIView, context: Context) {}
        }
        """
        let violations = Linter.lint(source: source, path: "App/Sources/WrappedView.swift")
        #expect(violations.map(\.rule) == ["uiview_representable_without_size_that_fits"])
    }

    @Test func allowsUIViewRepresentableWithSizeThatFits() {
        let source = """
        import SwiftUI

        struct WrappedView: UIViewRepresentable {
            func makeUIView(context: Context) -> UIView { UIView() }
            func updateUIView(_ uiView: UIView, context: Context) {}
            func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? { nil }
        }
        """
        let violations = Linter.lint(source: source, path: "App/Sources/WrappedView.swift")
        #expect(violations.isEmpty)
    }
}
