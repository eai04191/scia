import CoreGraphics
import Foundation
import Testing
@testable import SciaCore

struct PostLayoutTests {
    private static func data(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private static func file(root: [String: Any], version: Int = PostLayoutFile.version) throws -> Data {
        try data(["version": version, "root": root])
    }

    private static func stack(_ children: [[String: Any]], axis: String = "vertical") -> [String: Any] {
        ["stack": ["axis": axis, "children": children]]
    }

    /// 組み込みプリセットのレイアウトと、選択可能な構成で作成したレイアウト。
    static let shapes: [PostLayout] = [.standard, .compact] + [(true, false), (false, true), (true, true)].map {
        PostLayoutShape.layout(wrapsBelowAvatar: $0.0, stacksNames: $0.1, placesActionBar: true)
    }

    @Test(arguments: shapes)
    func layoutSurvivesWritingAndReading(layout: PostLayout) throws {
        let read = try PostLayoutFile.read(PostLayoutFile.write(layout)).get()
        #expect(read == layout)
    }

    /// 標準のレイアウトは、1行表示用の部品（注意書きの文字、添付のアイコン）以外の各部品を1つずつ配置する。コンパクトは、さらにアクションバーを置かない。
    @Test func builtInLayoutsPlaceEveryPartOnce() {
        let standard = PostLayout.standard.parts
        let compactOnly: Set<PostLayoutPart> = [.spoilerText, .attachmentSymbols]
        #expect(standard.count == Set(standard).count)
        #expect(Set(standard) == Set(PostLayoutPart.allCases).subtracting(compactOnly))
        #expect(Set(PostLayout.compact.parts) == Set(PostLayoutPart.allCases).subtracting(compactOnly).subtracting([.actionBar]))
    }

    @Test func unknownPartsAreSkipped() throws {
        let data = try Self.file(root: Self.stack([["part": "sparkles"], ["part": "body"]]))
        let layout = try PostLayoutFile.read(data).get()
        #expect(layout.parts == [.body])
    }

    @Test func repeatedPartKeepsTheFirst() throws {
        let data = try Self.file(root: Self.stack([
            ["part": "time", "length": "fit"],
            Self.stack([["part": "time"], ["part": "body"]], axis: "horizontal"),
        ]))
        let layout = try PostLayoutFile.read(data).get()
        #expect(layout.parts == [.time, .body])
        guard case .stack(let root) = layout.root else {
            Issue.record("コンテナが読めていない")
            return
        }
        #expect(root.children.first?.length == .fit)
    }

    /// 部品のないコンテナも捨てずに読み込む。空のレイアウトは、中身のない縦並びコンテナをルートにして保存するため。
    /// 未知の部品は、新しいバージョンで追加されたものとして保存された形のまま保持し、部品には数えない（docs/settings-storage.md）。
    @Test func emptyStacksAreKept() throws {
        let data = try Self.file(root: Self.stack([Self.stack([["part": "sparkles"]]), ["part": "body"]]))
        let layout = try PostLayoutFile.read(data).get()
        guard case .stack(let root) = layout.root, case .stack(let inner) = root.children.first?.node else {
            Issue.record("コンテナが読めていない")
            return
        }
        #expect(root.children.count == 2)
        #expect(inner.children.map(\.node.isUnavailable) == [true])
        #expect(layout.parts == [.body])
    }

    /// 空のレイアウトは、すべての部品が非表示のときと同じく、レイアウトエンジンが何も配置しない。行は余白のみで描画する。
    @Test func emptyLayoutLaysOutNothing() {
        let empty = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [])))
        let node = empty.stackNode { CGFloat($0.value()) }
        #expect(StackLayout.layout(node, width: 300) { _, width in StackLayoutMeasure(size: CGSize(width: width, height: 20)) } == nil)
    }

    /// 既知の部品を含まないファイルは、部品のないレイアウトとして読み込む。ルート自体が未知の部品やノードであっても、元の形のまま保持する。
    @Test func layoutWithoutKnownPartsHasNoParts() throws {
        let empty = try PostLayoutFile.read(Self.file(root: Self.stack([["part": "sparkles"]]))).get()
        #expect(empty.parts.isEmpty)
        let unknownRoot = try PostLayoutFile.read(Self.file(root: ["part": "sparkles"])).get()
        #expect(unknownRoot.root.isUnavailable)
        #expect(String(decoding: PostLayoutFile.write(unknownRoot), as: UTF8.self).contains("sparkles"))
    }

    /// 部品、空白、コンテナのどれでもないノードは、新しいバージョンで追加された種類として、書き出しても元の形のまま残す。
    @Test func unknownNodeKindIsKeptAsWritten() throws {
        let data = try Self.file(root: Self.stack([["part": "body"], ["overlay": ["children": []], "key": "x"]]))
        let layout = try PostLayoutFile.read(data).get()
        guard case .stack(let root) = layout.root else {
            Issue.record("コンテナが読めていない")
            return
        }
        #expect(root.children.map(\.node.isUnavailable) == [false, true])
        let written = try PostLayoutFile.read(PostLayoutFile.write(layout)).get()
        #expect(written == layout)
    }

    @Test func newerVersionIsRejected() throws {
        let data = try Self.file(root: ["part": "body"], version: PostLayoutFile.version + 1)
        #expect(PostLayoutFile.read(data) == .failure(.unsupportedVersion(PostLayoutFile.version + 1)))
        // 子要素ごとに前の要素との間隔を持っていたバージョン1は読み込まない。
        let first = try Self.file(root: ["part": "body"], version: 1)
        #expect(PostLayoutFile.read(first) == .failure(.unsupportedVersion(1)))
    }

    @Test(arguments: [
        "not json",
        "[]",
        #"{"root": {"part": "body"}}"#,
        #"{"version": 2}"#,
        #"{"version": 2, "root": {"stack": {"axis": "diagonal", "children": []}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "alignment": "middle", "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "length": {"fixed": true}}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "gap": {"level": 9}, "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "gap": 4, "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "padding": 4}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "overflow": "hidden", "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "priority": -9223372036854775808}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "horizontal", "justify": "around", "children": [{"part": "body"}]}}}"#,
    ])
    func malformedFileIsRejected(text: String) {
        #expect(PostLayoutFile.read(Data(text.utf8)) == .failure(.malformed))
    }

    /// 数値は範囲チェックをせずに読み込み、書き戻しても変更しない。新しいバージョンで範囲が拡張された値を読めるようにするため（docs/settings-storage.md）。描画時は有効な長さに収める。
    @Test func numbersOutsideEditorRangeAreReadAndClampedWhenDrawn() throws {
        let text = #"{"version": 2, "root": {"stack": {"axis": "vertical", "overflow": {"fade": -1}, "children": [{"part": "body", "length": {"fixed": 1e300}, "padding": {"top": -1}, "priority": 100000, "lineLimit": {"threshold": 5000, "truncated": -2, "maximumCharacters": 99999, "fadeWidth": 20000}}]}}}"#
        let layout = try PostLayoutFile.read(Data(text.utf8)).get()
        let child = try #require(layout.child(of: .body))
        #expect(child.length == .fixed(1e300))
        #expect(child.padding.top == -1)
        #expect(child.priority == 100000)
        #expect(child.lineLimit.threshold == 5000)
        #expect(child.lineLimit.truncatedLines == -2)
        #expect(child.lineLimit.maximumCharacters == 99999)
        #expect(try PostLayoutFile.read(PostLayoutFile.write(layout)).get() == layout)

        #expect(layout.lineLimit(of: .body).fadeWidth == PostLayoutFile.maximumDrawnLength)
        guard case .stack(let stack) = layout.stackNode(spacing: { _ in 0 }) else {
            Issue.record("縦並びとして描いていない")
            return
        }
        #expect(stack.overflow == .fade(0))
        guard case .fixed(let length)? = stack.children.first?.length else {
            Issue.record("固定の長さとして描いていない")
            return
        }
        #expect(length == CGFloat(PostLayoutFile.maximumDrawnLength))
        #expect(stack.children.first?.padding.top == 0)
    }

    @Test func tooDeepNestingIsRejected() throws {
        var node: [String: Any] = ["part": "body"]
        for _ in 0...PostLayoutFile.maximumDepth {
            node = Self.stack([node])
        }
        #expect(PostLayoutFile.read(try Self.file(root: node)) == .failure(.tooDeep))
    }

    @Test func tooManyNodesAreRejected() throws {
        let children = Array(repeating: ["part": "sparkles"] as [String: Any], count: PostLayoutFile.maximumNodes) + [["part": "body"]]
        #expect(PostLayoutFile.read(try Self.file(root: Self.stack(children))) == .failure(.tooManyNodes))
    }

    /// サイズが大きすぎるファイルは、JSONとしてパースする前に拒否する。
    @Test func tooLargeFileIsRejected() throws {
        let name = String(repeating: "あ", count: PostLayoutFile.maximumBytes / 3 + 1)
        let data = try Self.data(["version": PostLayoutFile.version, "name": name, "root": ["part": "body"]])
        #expect(PostLayoutFile.read(data) == .failure(.tooLarge))
    }

    @Test func nameIsTrimmed() throws {
        let data = try Self.data(["version": PostLayoutFile.version, "name": "  1行  \n", "root": ["part": "body"]])
        #expect(try PostLayoutFile.read(data).get().name == "1行")
    }

    /// 標準のレイアウトを配置すると、従来の行と同じく、アバターの上端は名前の字面の上端に揃い、投稿のコンテキストはその上に、時刻は右端に来る。
    @Test func standardLayoutMatchesTheCurrentHeader() throws {
        let node = PostLayout.standard.stackNode { $0 == .s1 ? 4 : $0 == .s2 ? 8 : 12 }
        let shown: Set<PostLayoutPart> = [.contextText, .avatar, .name, .handle, .time, .body]
        let result = try #require(StackLayout.layout(node, width: 361) { part, width in
            guard shown.contains(part) else { return nil }
            return switch part {
            case .avatar: StackLayoutMeasure(size: CGSize(width: 40, height: 40))
            case .time: StackLayoutMeasure(size: CGSize(width: 30, height: 16), visualTop: 2, visualBottom: 3, firstBaseline: 13)
            case .name, .handle: StackLayoutMeasure(size: CGSize(width: min(60, width), height: 20), visualTop: 3, visualBottom: 4, firstBaseline: 16)
            default: StackLayoutMeasure(size: CGSize(width: width, height: 18), visualTop: 2, visualBottom: 3, firstBaseline: 14)
            }
        })
        let avatar = try #require(result.frames[.avatar])
        let context = try #require(result.frames[.contextText])
        let name = try #require(result.frames[.name])
        let handle = try #require(result.frames[.handle])
        let time = try #require(result.frames[.time])
        let body = try #require(result.frames[.body])
        #expect(avatar.minY == name.minY + 3)
        #expect(context.minY == 0)
        #expect(context.minX == avatar.maxX + 8)
        #expect(name.minY + 3 - (context.maxY - 3) == 8)
        #expect(time.maxX == 361)
        #expect(name.minY + 16 == time.minY + 13)
        #expect(handle.minX == name.maxX + 4)
        #expect(body.minY + 2 - (name.maxY - 4) == 8)
        #expect(body.minX == name.minX)
    }

    /// 公開範囲のアイコンと“*”が出ない投稿（公開で未編集）でも、名前と時刻の間隔を空ける。アイコンと“*”が出る投稿では、アイコン、“*”、時刻の間も空ける。
    @Test(arguments: shapes, [Set<PostLayoutPart>(), [.visibility], [.edited], [.visibility, .edited]])
    func timeKeepsItsSpacingWhateverMarksAreShown(layout: PostLayout, marks: Set<PostLayoutPart>) throws {
        let node = layout.stackNode { $0 == .s1 ? 4 : $0 == .s2 ? 8 : 12 }
        let shown: Set<PostLayoutPart> = Set([.name, .time]).union(marks)
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            guard shown.contains(part) else { return nil }
            return StackLayoutMeasure(size: CGSize(width: min(part == .name ? 1_000 : 10, width), height: 20), firstBaseline: 16)
        })
        let name = try #require(result.frames[.name])
        let time = try #require(result.frames[.time])
        #expect(time.maxX == 300)
        let first = marks.contains(.visibility) ? try #require(result.frames[.visibility]) : marks.contains(.edited) ? try #require(result.frames[.edited]) : time
        #expect(first.minX - name.maxX == 8)
        if marks.contains(.visibility) {
            let visibility = try #require(result.frames[.visibility])
            let next = marks.contains(.edited) ? try #require(result.frames[.edited]) : time
            #expect(next.minX - visibility.maxX == 4)
        }
        if marks.contains(.edited) {
            let edited = try #require(result.frames[.edited])
            #expect(time.minX - edited.maxX == 4)
        }
    }

    @Test func namesShareARowUnlessStacked() {
        #expect(PostLayout.standard.sharesRow(.name, .handle))
        #expect(!PostLayoutShape.layout(wrapsBelowAvatar: false, stacksNames: true, placesActionBar: true).sharesRow(.name, .handle))
        #expect(!PostLayout(root: .part(.name)).sharesRow(.name, .handle))
    }

    @Test func leavesSpaceBelowAvatarOnlyWhenTheAvatarRowHoldsEverything() {
        #expect(PostLayout.standard.leavesSpaceBelowAvatar)
        #expect(!PostLayoutShape.layout(wrapsBelowAvatar: true, stacksNames: false, placesActionBar: true).leavesSpaceBelowAvatar)
        #expect(!PostLayout(root: .part(.body)).leavesSpaceBelowAvatar)
    }

    /// 本文の左端は、アバターをテキストの左に置けばアバターと間隔の右、右に置けば行の左余白、アバターの下を空けなければ行の左余白になる。
    @Test func textColumnLeadingFollowsTheAvatarPlacement() {
        func leading(_ layout: PostLayout) -> CGFloat {
            layout.textColumnLeading(avatarSide: 40, width: 300) { _ in 8 }
        }
        #expect(leading(.standard) == 48)
        let right = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: [
            .stack(.vertical, gap: .level(.s2), [.part(.name), .part(.body)]),
            .part(.avatar, length: .fit),
        ])))
        #expect(leading(right) == 0)
        #expect(leading(PostLayoutShape.layout(wrapsBelowAvatar: true, stacksNames: false, placesActionBar: true)) == 0)
        // 本文を置かなければ、ほかの部品のうち最も左のものになる。
        #expect(leading(PostLayout.standard.removing([.body])) == 48)
    }

    /// フィルターの警告が配置されていないレイアウトでは、警告で隠す部品のうち最初の要素の前に挿入する。
    @Test func filterWarningIsInsertedBeforeTheFirstCoveredPart() throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.name),
            .stack(.vertical, gap: .level(.s2), [.part(.media), .part(.body)]),
        ])))
        let ensured = layout.ensuringFilterWarning()
        #expect(ensured.parts == [.name, .filterWarning, .media, .body])
        guard case .stack(let root) = ensured.root, case .stack(let inner) = root.children[1].node else {
            Issue.record("コンテナが崩れている")
            return
        }
        #expect(inner.children[0] == .part(.filterWarning, length: .fit))
        #expect(inner.gap == .level(.s2))
        #expect(PostLayout.standard.ensuringFilterWarning() == .standard)
    }

    /// 隠す部品が1つだけのレイアウトでも、その前に警告を挿入する。
    @Test func filterWarningIsInsertedBeforeASinglePartRoot() {
        let ensured = PostLayout(root: .part(.body)).ensuringFilterWarning()
        #expect(ensured.parts == [.filterWarning, .body])
    }

    @Test func actionBarIsAppendedAtTheBottom() {
        #expect(PostLayout.compact.appendingActionBar().parts.last == .actionBar)
        #expect(PostLayout.standard.appendingActionBar() == .standard)
    }

    @Test func removingPartsDropsEmptyStacks() {
        let layout = PostLayout.standard.removing([.name, .handle, .time, .visibility, .edited])
        #expect(Set(layout.parts) == Set(PostLayout.standard.parts).subtracting([.name, .handle, .time, .visibility, .edited]))
        #expect(PostLayout.standard.removing([.actionBar]) == .compact)
    }

    private static func measure(_ part: PostLayoutPart, _ width: CGFloat) -> StackLayoutMeasure? {
        switch part {
        case .avatar: StackLayoutMeasure(size: CGSize(width: min(width, 40), height: 40))
        case .contextText: StackLayoutMeasure(size: CGSize(width: width, height: 20))
        case .name: StackLayoutMeasure(size: CGSize(width: min(width, 50), height: 20))
        case .time: StackLayoutMeasure(size: CGSize(width: min(width, 30), height: 20))
        case .body: StackLayoutMeasure(size: CGSize(width: width, height: 100))
        default: nil
        }
    }

    /// アバターをコンテナで包んでも、部品の位置が同じであれば、アバターの下を空けているか、およびテキストの左に置いているかの判定は変わらない。
    @Test(arguments: [PostLayout.BoxKind.horizontal, .vertical, .grid])
    func wrappingTheAvatarKeepsTheSpaceBelowIt(axis: PostLayout.BoxKind) throws {
        let changed = try #require(PostLayoutTree(.standard).wrapping(.part(.avatar), in: axis)).layout
        let before = try #require(StackLayout.layout(PostLayout.standard.stackNode { _ in 8 }, width: 300, measure: Self.measure))
        let after = try #require(StackLayout.layout(changed.stackNode { _ in 8 }, width: 300, measure: Self.measure))
        #expect(before.frames == after.frames)
        #expect(changed.leavesSpaceBelowAvatar)
        #expect(changed.textColumnLeading(avatarSide: 40, width: 300) { _ in 8 } == PostLayout.standard.textColumnLeading(avatarSide: 40, width: 300) { _ in 8 })
    }

    /// コンテナのオーバーフロー設定は、書き出して読み戻しても変わらない。指定がなければ既定値（表示する）にする。
    @Test(arguments: [PostLayout.Overflow.clip, .visible, .fade(8), .standard])
    func overflowSurvivesWritingAndReading(overflow: PostLayout.Overflow) throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, overflow: overflow, children: [.part(.body)])))
        #expect(try PostLayoutFile.read(PostLayoutFile.write(layout)).get() == layout)
        let unwritten = try PostLayoutFile.read(Self.file(root: Self.stack([["part": "body"]]))).get()
        guard case .stack(let stack) = unwritten.root else { Issue.record("コンテナがない"); return }
        #expect(stack.overflow == .visible)
    }
}
