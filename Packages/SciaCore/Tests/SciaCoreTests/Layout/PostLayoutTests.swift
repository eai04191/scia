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

    /// 組み込みのプリセットのレイアウトと、今の作りで選べた並べ方を書いたレイアウト。
    static let shapes: [PostLayout] = [.standard, .compact] + [(true, false), (false, true), (true, true)].map {
        PostLayoutShape.layout(wrapsBelowAvatar: $0.0, stacksNames: $0.1, placesActionBar: true)
    }

    @Test(arguments: shapes)
    func layoutSurvivesWritingAndReading(layout: PostLayout) throws {
        let read = try PostLayoutFile.read(PostLayoutFile.write(layout)).get()
        #expect(read == layout)
    }

    /// 標準のレイアウトは、1行に並べるための部品（注意書きの文字、添付の記号）のほかを1つずつ置く。コンパクトは、さらにアクションバーを置かない。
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

    @Test func emptyStacksAreDropped() throws {
        let data = try Self.file(root: Self.stack([Self.stack([["part": "sparkles"]]), ["part": "body"]]))
        let layout = try PostLayoutFile.read(data).get()
        guard case .stack(let root) = layout.root else {
            Issue.record("コンテナが読めていない")
            return
        }
        #expect(root.children.count == 1)
    }

    @Test func layoutWithoutKnownPartsIsRejected() throws {
        let data = try Self.file(root: Self.stack([["part": "sparkles"]]))
        #expect(PostLayoutFile.read(data) == .failure(.noParts))
    }

    @Test func newerVersionIsRejected() throws {
        let data = try Self.file(root: ["part": "body"], version: PostLayoutFile.version + 1)
        #expect(PostLayoutFile.read(data) == .failure(.unsupportedVersion(PostLayoutFile.version + 1)))
        // 子ごとに前とのすき間を持っていた版1は読まない。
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
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "length": {"fixed": -1}}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "length": {"fixed": true}}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "length": {"fixed": 1e300}}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "gap": {"level": 9}, "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "gap": 4, "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "padding": {"top": -1}}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "padding": 4}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "overflow": "hidden", "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "overflow": {"fade": -1}, "children": [{"part": "body"}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "priority": 100000}]}}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "vertical", "children": [{"part": "body", "priority": -9223372036854775808}]}}}"#,
        #"{"version": 2, "root": {"neither": true}}"#,
        #"{"version": 2, "root": {"stack": {"axis": "horizontal", "justify": "around", "children": [{"part": "body"}]}}}"#,
    ])
    func malformedFileIsRejected(text: String) {
        #expect(PostLayoutFile.read(Data(text.utf8)) == .failure(.malformed))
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

    /// 大きすぎるファイルは、JSONとして展開する前に断る。
    @Test func tooLargeFileIsRejected() throws {
        let name = String(repeating: "あ", count: PostLayoutFile.maximumBytes / 3 + 1)
        let data = try Self.data(["version": PostLayoutFile.version, "name": name, "root": ["part": "body"]])
        #expect(PostLayoutFile.read(data) == .failure(.tooLarge))
    }

    @Test func nameIsTrimmed() throws {
        let data = try Self.data(["version": PostLayoutFile.version, "name": "  1行  \n", "root": ["part": "body"]])
        #expect(try PostLayoutFile.read(data).get().name == "1行")
    }

    /// 標準のレイアウトを並べると、今の行と同じく、アイコンの上端は名前の字面の上端に揃い、前置きはその上に、時刻は右端に来る。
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

    /// 公開範囲の記号と“*”が出ない投稿（公開で、編集していない）でも、名前と時刻のあいだを取る。記号と“*”が出る投稿では、記号、“*”、時刻のあいだも取る。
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

    /// アイコンを横並びの最初に置いたときだけ、アイコンを文字の左に置いたと見る。右に置けば、文字は行の左の余白から始まる。
    @Test func avatarLeadsTextOnlyWhenPlacedFirst() {
        #expect(PostLayout.standard.placesAvatarBeforeText)
        let right = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: [
            .stack(.vertical, gap: .level(.s2), [.part(.name), .part(.body)]),
            .part(.avatar, length: .fit),
        ])))
        #expect(right.leavesSpaceBelowAvatar)
        #expect(!right.placesAvatarBeforeText)
        #expect(!PostLayoutShape.layout(wrapsBelowAvatar: true, stacksNames: false, placesActionBar: true).placesAvatarBeforeText)
        // 前置きは出ない投稿が多いので、アイコンより前に置いても、文字の列より前にアイコンがあれば左に置いたと見る。
        let contextFirst = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: [
            .part(.contextText, length: .fit),
            .part(.avatar, length: .fit),
            .stack(.vertical, gap: .level(.s2), [.part(.name), .part(.body)]),
        ])))
        #expect(contextFirst.placesAvatarBeforeText)
    }

    /// フィルターの警告を置いていないレイアウトでは、警告で隠す部品のうち最初のものの前に置く。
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

    /// 隠す部品1つだけのレイアウトでも、その前に警告を置く。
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

    /// 前置きと名前の行のあいだだけを変え、名前の行と本文のあいだは変えない。
    /// アイコンの下を空けない並べ方では、グリッドの行のすき間を変えるので、名前の行と本文のあいだも変わる。その並べ方は組み込みのプリセットにないので、ここでは確かめない。
    @Test(arguments: shapes.filter(\.leavesSpaceBelowAvatar))
    func gapAfterContextChangesOnlyThatPair(layout: PostLayout) throws {
        let changed = layout.settingGap(after: .contextText, to: .length(3))
        let node = changed.stackNode { _ in 100 }
        let result = try #require(StackLayout.layout(node, width: 300) { part, width in
            [.contextText, .name, .body].contains(part) ? StackLayoutMeasure(size: CGSize(width: min(width, 50), height: 20)) : nil
        })
        let context = try #require(result.frames[.contextText])
        let name = try #require(result.frames[.name])
        let body = try #require(result.frames[.body])
        #expect(name.minY - context.maxY == 3)
        #expect(body.minY - name.maxY == 100)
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

    /// アイコンをコンテナで包んでも、部品の位置が同じなら、アイコンの下を空けているかと、文字の左に置いているかは変わらない。
    @Test(arguments: [PostLayout.BoxKind.horizontal, .vertical, .grid])
    func wrappingTheAvatarKeepsTheSpaceBelowIt(axis: PostLayout.BoxKind) throws {
        let changed = try #require(PostLayoutTree(.standard).wrapping(.part(.avatar), in: axis)).layout
        let before = try #require(StackLayout.layout(PostLayout.standard.stackNode { _ in 8 }, width: 300, measure: Self.measure))
        let after = try #require(StackLayout.layout(changed.stackNode { _ in 8 }, width: 300, measure: Self.measure))
        #expect(before.frames == after.frames)
        #expect(changed.leavesSpaceBelowAvatar)
        #expect(changed.placesAvatarBeforeText)
    }

    /// 横並びで前置きと次の子のあいだを変えても、ほかの子の幅の割り当ては変えない。
    @Test func gapAfterContextKeepsOtherSlotsInARow() throws {
        let original = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .length(8), children: [
            .part(.contextText, length: .fixed(50)),
            .part(.name, length: .fit),
            .part(.time, length: .fit),
        ])))
        let changed = original.settingGap(after: .contextText, to: .length(8))
        let before = try #require(StackLayout.layout(original.stackNode { _ in 8 }, width: 300, measure: Self.measure))
        let after = try #require(StackLayout.layout(changed.stackNode { _ in 8 }, width: 300, measure: Self.measure))
        #expect(before.frames == after.frames)
    }

    /// コンテナのはみ出しの扱いは、書き出して読み戻しても変わらない。書いていなければ既定（表示する）にする。
    @Test(arguments: [PostLayout.Overflow.clip, .visible, .fade(8), .standard])
    func overflowSurvivesWritingAndReading(overflow: PostLayout.Overflow) throws {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, overflow: overflow, children: [.part(.body)])))
        #expect(try PostLayoutFile.read(PostLayoutFile.write(layout)).get() == layout)
        let unwritten = try PostLayoutFile.read(Self.file(root: Self.stack([["part": "body"]]))).get()
        guard case .stack(let stack) = unwritten.root else { Issue.record("コンテナがない"); return }
        #expect(stack.overflow == .visible)
    }
}
