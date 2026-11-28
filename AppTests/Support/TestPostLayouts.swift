import SciaCore
@testable import Scia

extension AppSettings {
    /// 今のレイアウトから部品を外す。部品を出さない状態を作る（docs/post-layout.mdの「出すかどうか」）。
    func removeFromLayout(_ parts: PostLayoutPart...) {
        postLayout = postLayout.removing(Set(parts))
    }

    /// 名前の行の部品（名前、ハンドル、時刻、公開範囲のアイコン、“*”）。
    static let nameRowParts: [PostLayoutPart] = [.name, .handle, .time, .visibility, .edited]

    /// 標準のレイアウトを、アバターの下を空けない並べ方や、名前とハンドルを2段に分ける並べ方にする。
    func useStandardLayout(wrapsBelowAvatar: Bool = false, stacksNames: Bool = false) {
        postLayout = .standard(wrapsBelowAvatar: wrapsBelowAvatar, stacksNames: stacksNames)
    }
}

extension PostLayout {
    /// `part`を直接の子に持つコンテナの中のすき間を`gap`にしたレイアウト。
    func settingGap(around part: PostLayoutPart, to gap: Spacing) -> PostLayout {
        PostLayout(name: name, root: Self.settingGap(around: part, to: gap, in: root))
    }

    private static func settingGap(around part: PostLayoutPart, to gap: Spacing, in node: Node) -> Node {
        if case .stack(var stack) = node, stack.children.contains(where: { $0.node == .part(part) }) {
            stack.gap = gap
            return .stack(stack)
        }
        return node.replacingChildren(node.children.map { child in
            var child = child
            child.node = settingGap(around: part, to: gap, in: child.node)
            return child
        })
    }
}
