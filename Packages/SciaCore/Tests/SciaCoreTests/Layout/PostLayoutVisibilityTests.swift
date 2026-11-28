import Foundation
import Testing
@testable import SciaCore

/// 子の「表示」と「折り返さない」。決まりはdocs/post-layout.mdの「表示」と「並べ方」にある。
struct PostLayoutVisibilityTests {
    private static let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: [
        .part(.handle),
        .part(.spoilerText),
        .part(.body, visibility: .spoilerOpened),
        .part(.time, visibility: .actionBarOpened),
    ])))

    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func childrenFollowTheirVisibility(spoilerOpened: Bool, actionBarOpened: Bool) {
        let parts = Self.layout.showing(spoilerOpened: spoilerOpened, actionBarOpened: actionBarOpened).parts
        var expected: [PostLayoutPart] = [.handle, .spoilerText]
        if spoilerOpened { expected.append(.body) }
        if actionBarOpened { expected.append(.time) }
        #expect(parts == expected)
    }

    /// グリッドの子は、外さずに空白にする。後ろの子の詰まるマスをずらさないため。
    @Test func hiddenGridChildKeepsItsCell() throws {
        let layout = PostLayout(root: .grid(PostLayout.Grid(columns: [.fit, .fill], columnGap: .none, rowGap: .none, children: [
            .part(.avatar, visibility: .spoilerOpened),
            .part(.name),
            .part(.body),
        ])))
        let shown = layout.showing(spoilerOpened: false, actionBarOpened: false)
        guard case .grid(let grid) = shown.root, case .grid(let original) = layout.root else { Issue.record("グリッドでない"); return }
        #expect(grid.children.map(\.node) == [.spacer, .part(.name), .part(.body)])
        #expect(grid.cells == original.cells)
    }

    /// コンテナに付けた表示は、中の子をまとめて出し入れする。
    @Test func boxVisibilityHidesItsChildren() {
        var box = PostLayout.Child.stack(.horizontal, [.part(.time), .part(.edited)])
        box.visibility = .actionBarOpened
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.body), box])))
        #expect(layout.showing(spoilerOpened: true, actionBarOpened: false).parts == [.body])
        #expect(layout.showing(spoilerOpened: true, actionBarOpened: true).parts == [.body, .time, .edited])
    }

    /// 組み込みのレイアウトは、注意書きを閉じている間、本文と、その下の中身（投票、メディア、リンクカード、引用）を出さない。
    @Test func standardLayoutHidesContentUntilTheSpoilerOpens() {
        let closed = Set(PostLayout.standard.showing(spoilerOpened: false, actionBarOpened: false).parts)
        #expect(Set(PostLayout.standard.parts).subtracting(closed) == [.body, .poll, .media, .linkCard, .quote])
        #expect(PostLayout.standard.showing(spoilerOpened: true, actionBarOpened: false) == .standard)
    }

    @Test func actionBarOpensWhenNotPlacedOrWhenSomethingWaitsForIt() {
        #expect(!PostLayout.standard.opensActionBar)
        #expect(PostLayout.compact.opensActionBar)
        let waiting = PostLayout(root: .stack(PostLayout.Stack(axis: .vertical, children: [.part(.body), .part(.actionBar, visibility: .actionBarOpened)])))
        #expect(waiting.opensActionBar)
    }

    @Test func visibilityAndSingleLineSurviveWritingAndReading() throws {
        var body = PostLayout.Child.part(.body, visibility: .spoilerOpened)
        body.isSingleLine = true
        let layout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, children: [body, .part(.actionBar, visibility: .actionBarOpened)])))
        let read = try PostLayoutFile.read(PostLayoutFile.write(layout)).get()
        #expect(read == layout)
        #expect(read.singleLineParts == [.body])
    }

    @Test func unknownVisibilityIsRejected() throws {
        let data = try JSONSerialization.data(withJSONObject: ["version": PostLayoutFile.version, "root": ["stack": ["axis": "vertical", "children": [["part": "body", "visibility": "sometimes"]]]]])
        #expect(throws: (any Error).self) { try PostLayoutFile.read(data).get() }
    }

    /// 折り返さないは、本文と注意書きの文字にだけ付けられる。
    @Test func singleLineIsOnlyForTextParts() throws {
        let tree = PostLayoutTree(Self.layout)
        #expect(tree.setting(visibility: .always, isSingleLine: true, of: .part(.body)) != nil)
        #expect(tree.setting(visibility: .always, isSingleLine: true, of: .part(.spoilerText)) != nil)
        #expect(tree.setting(visibility: .always, isSingleLine: true, of: .part(.handle)) == nil)
    }

    /// 囲んでも解除しても、子の表示と折り返さないかは変わらない。
    @Test func wrappingKeepsVisibility() throws {
        var tree = try #require(PostLayoutTree(Self.layout).setting(visibility: .spoilerOpened, isSingleLine: true, of: .part(.spoilerText)))
        tree = try #require(tree.wrapping(.part(.spoilerText), in: .horizontal))
        let box = try #require(tree.location(of: .part(.spoilerText))?.parent)
        tree = try #require(tree.unwrapping(box))
        let item = try #require(tree.item(.part(.spoilerText)))
        #expect(item.visibility == .spoilerOpened)
        #expect(item.isSingleLine)
    }
}

struct AttachmentSymbolTests {
    /// 種類ごとに1つずつ、メディア（画像、動画とGIF、音声）、投票の順に並べる。知らない種類は並べない。
    @Test func symbolsFollowTheKindOrderOncePerKind() throws {
        let media = [MediaAttachment.Kind.gifv, .image, .unknown("model"), .image, .video].enumerated().map { index, kind in
            MediaAttachment(id: String(index), type: kind, url: nil, previewUrl: nil)
        }
        let base = try TimelineModelFixtures.status(1)
        let status = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: base.content, spoilerText: "", url: nil, mediaAttachments: media)
        #expect(AttachmentSymbol.symbols(of: status) == [.image, .video])
        #expect(AttachmentSymbol.symbols(of: base).isEmpty)
    }
}
