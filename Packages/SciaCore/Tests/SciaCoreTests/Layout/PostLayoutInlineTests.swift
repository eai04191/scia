import Foundation
import SciaTesting
import Testing
@testable import SciaCore

/// 文字のコンテナの指定とインラインの子（docs/text-container.md）。
struct PostLayoutInlineTests {
    private static let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, gap: .level(.s2), children: [
        .part(.name, isSingleLine: true),
        PostLayout.Child(
            .part(.body), lineLimit: LayoutLineLimit(threshold: 10, truncatedLines: 4, ending: .fade), inlineGap: .length(3),
            leadingInline: [.part(.translationMark), .part(.handle, lineLimit: LayoutLineLimit(threshold: 1, truncatedLines: 1, ending: .clip))],
            trailingInline: [.part(.time)]
        ),
    ])))

    /// 指定とインラインの子は、ファイルに書いて読み戻しても変わらない。
    @Test func inlineChildrenSurviveWritingAndReading() throws {
        #expect(try PostLayoutFile.read(PostLayoutFile.write(Self.layout)).get() == Self.layout)
    }

    /// 組み込みのレイアウトは、どれもファイルに書いて読み戻しても変わらない。
    @Test func standardLayoutsSurviveWritingAndReading() throws {
        #expect(try PostLayoutFile.read(PostLayoutFile.write(PostLayout.standard)).get() == .standard)
        #expect(try PostLayoutFile.read(PostLayoutFile.write(QuoteLayout.standard), as: QuoteLayoutPart.self).get() == .standard)
        #expect(try PostLayoutFile.read(PostLayoutFile.write(NotificationLayout.standard), as: NotificationLayoutPart.self).get() == .standard)
    }

    /// インラインの子に、文字の行に並ばない部品が書いてあれば読み飛ばす。文字のコンテナでない子のインラインの子も読み飛ばす。
    @Test func partsThatCannotBeInlineAreSkipped() throws {
        let json = #"""
        {"version": 2, "root": {"stack": {"axis": "vertical", "children": [
            {"part": "body", "leading": [{"part": "media"}, {"part": "visibility"}]},
            {"part": "poll", "leading": [{"part": "name"}]}
        ]}}}
        """#
        let layout = try PostLayoutFile.read(Data(json.utf8)).get()
        #expect(layout.parts == [.visibility, .body, .poll])
        #expect(layout.child(of: .body)?.leadingInline == [.part(.visibility, length: .fill)])
    }

    /// 置いた部品には、インラインの子も並びの順に入る。
    @Test func partsIncludeInlineChildren() {
        #expect(Self.layout.parts == [.name, .translationMark, .handle, .body, .time])
    }

    /// インラインの子として置いた文字のコンテナの行数は効かず、外側の文字のコンテナの決まりに従う。
    @Test func inlineTextContainerDoesNotTruncate() {
        #expect(Self.layout.lineLimit(of: .body) == LayoutLineLimit(threshold: 10, truncatedLines: 4, ending: .fade))
        #expect(Self.layout.lineLimit(of: .handle) == .none)
        #expect(Self.layout.placesInline(.handle))
        #expect(!Self.layout.placesInline(.body))
    }

    /// 「表示」を満たさないインラインの子は、文字のコンテナを残したまま外れる。
    @Test func hiddenInlineChildIsRemoved() throws {
        var body = try #require(Self.layout.child(of: .body))
        body.leadingInline[0].visibility = .actionBarOpened
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [body])))
        #expect(layout.showing(spoilerOpened: true, actionBarOpened: false).parts == [.handle, .body, .time])
        #expect(layout.showing(spoilerOpened: true, actionBarOpened: true).parts == [.translationMark, .handle, .body, .time])
    }

    /// インラインの子の前に差し込むときは、それを持つ文字のコンテナの前に置く。
    @Test func ensuringBeforeInlineChildInsertsBeforeContainer() {
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.name, leadingInline: [.part(.body)]),
        ])))
        #expect(layout.ensuringFilterWarning().parts == [.filterWarning, .body, .name])
    }

    /// 切ったときの行数が切り始める行数より多ければ、切り始める行数まで描く。
    @Test func drawnLinesNeverExceedThreshold() {
        #expect(LayoutLineLimit(threshold: 5, truncatedLines: 8, ending: .fade).drawnLines == 5)
        #expect(LayoutLineLimit.standardBody.drawnLines == 15)
    }
}

/// 編集画面のツリーの、インラインの子（docs/text-container.mdの「編集画面」）。
struct PostLayoutTreeInlineTests {
    private static let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
        .part(.name, isSingleLine: true),
        .part(.body, lineLimit: .standardBody, inlineGap: .level(.s1), leadingInline: [.part(.translationMark)]),
        .part(.media),
    ])))

    /// ツリーにしてレイアウトに戻しても、インラインの子と指定は変わらない。
    @Test func treeKeepsInlineChildren() {
        #expect(PostLayoutTree(Self.layout).layout == Self.layout)
        #expect(PostLayoutTree(PostLayout.standard).layout == .standard)
    }

    /// 文字のコンテナは、自分の文字の行を子に持ち、その前が先頭、後ろが末尾のインラインの子になる。
    @Test func movingIntoTextContainerAfterOwnTextMakesTrailingChild() throws {
        let tree = PostLayoutTree(Self.layout)
        let moved = try #require(tree.moving(.part(.time), into: .part(.body), at: 2))
        #expect(moved.layout.child(of: .body)?.trailingInline.map(\.node) == [.part(.time)])
        #expect(moved.layout.child(of: .body)?.leadingInline.map(\.node) == [.part(.translationMark)])
    }

    /// 文字の行に並ばない部品とコンテナは、インラインに置けない。自分の文字の行は動かせない。
    @Test func onlyInlineablePartsMoveIntoTextContainer() {
        let tree = PostLayoutTree(Self.layout)
        #expect(tree.moving(.part(.media), into: .part(.body), at: 0) == nil)
        #expect(tree.moving(.text(.body), into: .part(.name), at: 0) == nil)
        #expect(tree.moving(.part(.poll), into: .part(.media), at: 0) == nil)
    }

    /// 文字のコンテナを、自分のインラインの子の中へは入れられない。
    @Test func textContainerCannotMoveIntoItsOwnInlineChild() throws {
        let tree = try #require(PostLayoutTree(Self.layout).moving(.part(.name), into: .part(.body), at: 0))
        #expect(tree.moving(.part(.body), into: .part(.name), at: 0) == nil)
    }

    /// インラインの子を外へ出すと、文字のコンテナのすぐ後ろに並ぶ。
    @Test func movingOutOfTextContainerPlacesAfterIt() throws {
        let tree = try #require(PostLayoutTree(Self.layout).movingOut(.part(.translationMark)))
        #expect(tree.layout.parts == [.name, .body, .translationMark, .media])
        #expect(tree.layout.child(of: .body)?.leadingInline.isEmpty == true)
    }

    /// ドラッグで並べ替えたあとも、自分の文字の行を境に先頭と末尾を分ける。自分の文字の行が抜けた並びは受け付けない。
    @Test func rearrangingKeepsOwnTextAsBoundary() throws {
        let tree = PostLayoutTree(Self.layout)
        let root = tree.root.id
        let rearranged = try #require(tree.rearranged { id in
            switch id {
            case root: [.part(.name), .part(.body), .part(.media)]
            case .part(.body): [.text(.body), .part(.translationMark)]
            default: tree.item(id)?.children.map(\.id) ?? []
            }
        })
        #expect(rearranged.layout.child(of: .body)?.trailingInline.map(\.node) == [.part(.translationMark)])
        #expect(tree.rearranged { id in
            switch id {
            case root: [.part(.name), .part(.body), .part(.media)]
            case .part(.body): [.part(.translationMark)]
            default: tree.item(id)?.children.map(\.id) ?? []
            }
        } == nil)
    }

    /// 文字のコンテナの行数とインラインの間隔は、文字のコンテナでだけ変えられる。
    @Test func lineLimitIsSetOnlyOnTextContainers() throws {
        let tree = PostLayoutTree(Self.layout)
        let limit = LayoutLineLimit(threshold: 3, truncatedLines: 2, ending: .ellipsis)
        let changed = try #require(tree.setting(lineLimit: limit, inlineGap: .none, of: .part(.name)))
        #expect(changed.layout.child(of: .name)?.lineLimit == limit)
        #expect(tree.setting(lineLimit: limit, inlineGap: .none, of: .part(.media)) == nil)
    }

    /// 最大文字数と、切ったときの末尾、ぼかす幅は、ファイルに書いて読み戻しても変わらない。既定のままなら書かない。
    @Test func characterLimitSurvivesWritingAndReading() throws {
        let limit = LayoutLineLimit(threshold: 0, truncatedLines: 0, ending: .fade, maximumCharacters: 12, characterEnding: .fade, fadeWidth: 24)
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            PostLayout.Child(.part(.body), trailingInline: [.part(.name, lineLimit: limit)]),
        ])))
        #expect(try PostLayoutFile.read(PostLayoutFile.write(layout)).get() == layout)
        let plain = try #require(String(data: PostLayoutFile.write(Self.layout), encoding: .utf8))
        #expect(!plain.contains("maximumCharacters") && !plain.contains("characterEnding") && !plain.contains("fadeWidth"))
    }

    /// 最大文字数で切ったところの扱いに「続きを読む」は書けない。
    @Test func characterEndingRejectsReadMore() {
        let json = #"{"version":2,"root":{"stack":{"axis":"vertical","children":[{"part":"name","lineLimit":{"threshold":0,"truncated":0,"ending":"fade","maximumCharacters":3,"characterEnding":"readMore"}}]}}}"#
        #expect(PostLayoutFile.read(Data(json.utf8)) == .failure(.malformed))
    }

    /// 最大文字数は、行数と違い、インラインの子として置いた部品にも効く（docs/text-container.mdの「インラインの子」）。
    @Test func characterLimitAppliesToInlineChildren() {
        let limit = LayoutLineLimit(threshold: 1, truncatedLines: 1, ending: .clip, maximumCharacters: 5)
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [
            PostLayout.Child(.part(.body), trailingInline: [.part(.name, lineLimit: limit)]),
        ])))
        #expect(layout.lineLimit(of: .name) == .none)
        #expect(layout.characterLimit(of: .name) == limit)
        #expect(layout.characterLimit(of: .handle) == .none)
    }

    /// 編集画面から入れた数は、範囲に収めずに持ち、描くときに収める。「続きを読む」は既定の末尾に替える。
    @Test func settingCharacterLimitKeepsNumbersAndClampsWhenDrawn() throws {
        let tree = PostLayoutTree(Self.layout)
        let limit = LayoutLineLimit(threshold: 0, truncatedLines: 0, ending: .fade, maximumCharacters: 5000, characterEnding: .readMore, fadeWidth: -3)
        let changed = try #require(tree.setting(lineLimit: limit, inlineGap: .none, of: .part(.name)))
        let stored = try #require(changed.layout.child(of: .name)?.lineLimit)
        #expect(stored.maximumCharacters == 5000)
        #expect(stored.characterEnding == .ellipsis)
        #expect(stored.fadeWidth == -3)
        #expect(changed.layout.characterLimit(of: .name).fadeWidth == 0)
    }
}

/// グリッドの中の文字のコンテナと、編集画面とファイルの上限（docs/text-container.mdの「インラインの子」、docs/post-layout.mdの「保存の形」）。
@Suite(.scratch)
@MainActor
struct PostLayoutInlineEdgeTests {
    /// 置いていなかった文字のコンテナをドラッグで置いても、自分の文字の行を持ち、インラインの子を入れられる。
    @Test func placedTextContainerGetsOwnText() throws {
        let original = PostLayoutTree(PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.body)]))))
        let placed = try #require(original.rearranged { id in
            id == original.root.id ? [.part(.body), .part(.name)] : original.item(id)?.children.map(\.id) ?? []
        })
        #expect(placed.item(.part(.name))?.children.map(\.id) == [.text(.name)])
        let moved = try #require(placed.moving(.part(.time), into: .part(.name), at: 0))
        #expect(moved.layout.child(of: .name)?.leadingInline.map(\.node) == [.part(.time)])
    }

    /// グリッドの直接の子を表示で外して空白にするときは、インラインの子も外す。
    @Test func hiddenGridChildDropsInlineChildren() throws {
        let layout = PostLayout(root: .grid(PostLayout.Grid(columns: [.fill], children: [
            .part(.body, visibility: .actionBarOpened, leadingInline: [.part(.name)]),
            .part(.media),
        ])))
        let hidden = layout.showing(spoilerOpened: true, actionBarOpened: false)
        #expect(hidden.parts == [.media])
        #expect(try PostLayoutFile.read(PostLayoutFile.write(hidden)).get() == hidden)
    }

    /// グリッドの直接の子の前にフィルターの警告を差し込んでも、その子のインラインの子と行数の指定は残る。インラインの子の前に差し込むときは、それを持つ子ごと残す。
    @Test func filterWarningKeepsGridChildWhole() throws {
        let body = PostLayout.Child.part(.body, lineLimit: .standardBody, leadingInline: [.part(.name)])
        let ensured = PostLayout(root: .grid(PostLayout.Grid(columns: [.fill], children: [body, .part(.media)]))).ensuringFilterWarning()
        #expect(ensured.parts == [.filterWarning, .name, .body, .media])
        #expect(ensured.child(of: .body) == body.withLength(.fit))
        let host = PostLayout(root: .grid(PostLayout.Grid(columns: [.fill], children: [
            .part(.name, leadingInline: [.part(.body, lineLimit: .standardBody)]),
            .part(.media),
        ]))).ensuringFilterWarning()
        #expect(host.parts == [.filterWarning, .body, .name, .media])
        #expect(try PostLayoutFile.read(PostLayoutFile.write(host)).get() == host)
    }

    /// 編集画面で受け付けた深さのレイアウトは、保存して読み戻せる。インラインの子の並びは、コンテナと同じく1段に数える。
    @Test func depthAcceptedByEditorCanBeReadBack() throws {
        var tree = PostLayoutTree(PostLayout(name: "深さ", root: .stack(PostLayout.Stack(axis: .vertical, children: [
            .part(.body, leadingInline: [.part(.translationMark)]),
        ]))))
        while let wrapped = tree.wrapping(.part(.body), in: .vertical) {
            tree = wrapped
        }
        #expect(try PostLayoutFile.read(PostLayoutFile.write(tree.layout)).get() == tree.layout)
        let settings = AppSettings(defaults: TestScratch.defaults("PostLayoutInlineEdgeTests.depth"))
        settings.postLayout = tree.layout
        #expect(settings.postLayout.name == "深さ")
    }
}

private extension PostLayout.Child {
    func withLength(_ length: PostLayout.Length) -> PostLayout.Child {
        var child = self
        child.length = length
        return child
    }
}
