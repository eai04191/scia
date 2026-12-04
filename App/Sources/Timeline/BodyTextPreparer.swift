import SciaCore
import TextKit2Label
import UIKit

/// タイムラインの投稿の本文を、画面に入る前に、メインスレッドの外で文字列にしてTextKit 2で並べておく。
/// 初めて画面に入る行で、本文のHTMLを読んで文字列にし、並べる処理が、長い本文ではフレームを落としていたため。
/// リンクカードの文字の書く方向の判定（`GuessedWritingDirection`）も、重いので一緒に先に済ませる。
/// 行を組み立てるときは、作っておいた文字列と並びを、今の描き方と同じときだけ使い、違えばその場で作る。
@MainActor
final class BodyTextPreparer {
    /// 作っておいた本文。
    struct Prepared {
        let text: NSAttributedString
        /// 並べた結果。本文の幅が分からないうちに作ったときはnil。
        let layout: PreparedTextLayout?
    }

    /// 本文の文字列を決める、投稿の中身。
    private struct Source: Equatable, Sendable {
        let content: String
        let mentions: [Mention]
        let tags: [Tag]
        let emojis: [CustomEmoji]
        let omissions: Status.BodyOmissions
        /// 自動翻訳の訳文。訳文で描かないならnil。
        let translation: RichText?

        init(_ status: Status, translation: RichText?) {
            content = status.content
            mentions = status.mentions
            tags = status.tags
            emojis = status.emojis
            omissions = status.bodyOmissions
            self.translation = translation
        }
    }

    /// メインスレッドの外へ渡す、1件の本文の材料。
    private struct Request: Sendable {
        let id: Status.ID
        let status: Status
        let source: Source
        /// カスタム絵文字の画像をコピーしたレンダラー。
        let renderer: RichTextRenderer
        let geometry: Geometry?
        let truncation: BodyTruncation?
        var guessesDirections = false
    }

    /// メインスレッドの外で行う仕事。
    private enum Work: Sendable {
        case body(Request)
        /// 投稿のリンクカードの文字の書く方向を判定しておく。カードを本文から探すのにHTMLを読むので、これもメインスレッドの外で行う。
        case writingDirections(Status)

        /// 同じ投稿の同じ種類の仕事を、新しく頼まれたもので置き換えるためのキー。
        var key: String {
            switch self {
            case .body(let request): "body \(request.id)"
            case .writingDirections(let status): "directions \(status.id)"
            }
        }
    }

    /// 本文のラベルの値と幅。
    struct Geometry: Equatable, Sendable {
        let style: TextKitLabelLayout.Style
        let width: CGFloat
    }

    private final class Entry {
        let source: Source
        let renderer: RichTextRenderer
        /// 本文に出てくるカスタム絵文字の画像のURLと、描いた高さのピクセル数。
        let emojiPixelHeights: [URL: Int]
        let text: NSAttributedString
        let layout: PreparedTextLayout?

        init(source: Source, renderer: RichTextRenderer, emojiPixelHeights: [URL: Int], text: NSAttributedString, layout: PreparedTextLayout?) {
            self.source = source
            self.renderer = renderer
            self.emojiPixelHeights = emojiPixelHeights
            self.text = text
            self.layout = layout
        }

        /// `status`の本文を`renderer`で描いたときと同じか。本文の中身、描き方、カスタム絵文字の画像の状態を比べる。
        /// 絵文字は描いた高さで求めるので、絵文字だけの本文のように大きく描く絵文字は、ここでその高さの再読み込みが始まる。
        @MainActor
        func isCurrent(for status: Status, translation: RichText?, renderer: RichTextRenderer) -> Bool {
            source == Source(status, translation: translation) && self.renderer.hasSameStyle(as: renderer)
                && emojiPixelHeights.allSatisfy { url, height in
                    renderer.emojiState(of: url, pixelHeight: height) == self.renderer.emojiState(of: url, pixelHeight: height)
                }
        }
    }

    /// 持っておく本文の数。画面の前後に先に作る分と、画面に出ている分が入る数にし、古いものから捨てる。
    private static let capacity = 120

    private var entries: [Status.ID: Entry] = [:]
    /// 作った順。古いものから捨てる。
    private var order: [Status.ID] = []
    /// これから行う仕事。新しく頼まれたものを先に行う。
    private var pending: [Work] = []
    private var worker: Task<Void, Never>?

    private struct WritingDirectionKey: Hashable {
        let id: Status.ID
        let card: URL?
    }

    /// リンクカードの文字の書く方向を判定するよう頼んだ投稿。持ちすぎないよう、上限を超えたら空にする。
    private var guessedDirections: Set<WritingDirectionKey> = [] {
        didSet {
            if guessedDirections.count > Self.capacity * 4 { guessedDirections = [] }
        }
    }

    isolated deinit {
        worker?.cancel()
    }

    /// `status`の本文を、作っておいた文字列と並びで返す。作っていないか、`renderer`の描き方や、カスタム絵文字の画像の状態が作ったときと違えばnil。
    func prepared(for status: Status, translation: RichText?, renderer: RichTextRenderer) -> Prepared? {
        guard let entry = entries[status.id], entry.isCurrent(for: status, translation: translation, renderer: renderer) else { return nil }
        return Prepared(text: entry.text, layout: entry.layout)
    }

    /// `statuses`の本文を、まだなければ作り始める。前に頼んでまだ作っていないものより先に作る。
    /// - Parameters:
    ///   - renderer: 投稿の本文のレンダラーを返す。行を組み立てるときと同じレンダラーにする。
    ///   - geometry: 本文のラベルの値と幅。分からなければnilにし、文字列だけを作る。
    ///   - truncation: 投稿の長い本文を切る決まりを返す。
    ///   - translation: 本文を訳文で描く投稿の、訳文を返す。
    ///   - guessesLinkCardDirections: リンクカードの文字の書く方向を判定しておく。カードを出さない設定ならfalse。
    func prepare(
        _ statuses: [Status],
        renderer: (Status, RichText?) -> RichTextRenderer,
        geometry: Geometry?,
        truncation: (Status) -> BodyTruncation?,
        translation: (Status) -> RichText?,
        guessesLinkCardDirections: Bool
    ) {
        var works: [Work] = []
        for status in statuses {
            let translated = translation(status)
            let made = renderer(status, translated)
            // カスタム絵文字の画像が届いたり読めなかったりして描き方が変わった本文は、作り直す。
            let isPrepared = entries[status.id].map { entry in
                entry.isCurrent(for: status, translation: translated, renderer: made)
                    && entry.layout.map { $0.style == geometry?.style && $0.width == geometry?.width } ?? (geometry == nil)
            } ?? false
            if !isPrepared {
                works.append(.body(Request(
                    id: status.id,
                    status: status,
                    source: Source(status, translation: translated),
                    renderer: made.withEmojiSnapshot(of: status.emojis.compactMap(made.imageURL(of:))),
                    geometry: geometry,
                    truncation: truncation(status)
                )))
            }
            // 同じ投稿は一度だけ判定する。サーバーのカードが後から届いたら、カードが変わるので判定し直す。
            let directionKey = WritingDirectionKey(id: status.id, card: status.card?.url)
            if guessesLinkCardDirections, !guessedDirections.contains(directionKey) {
                guessedDirections.insert(directionKey)
                works.append(.writingDirections(status))
            }
        }
        guard !works.isEmpty else { return }
        let requested = Set(works.map(\.key))
        pending = works + pending.filter { !requested.contains($0.key) }
        // 速く流すと、前に頼んだものは画面を過ぎていて要らなくなる。古いものは作らずに捨てる。
        if pending.count > Self.capacity / 2 {
            pending.removeLast(pending.count - Self.capacity / 2)
        }
        startWorkerIfNeeded()
    }

    private func startWorkerIfNeeded() {
        guard worker == nil else { return }
        // 作っている間は所有者を持たない。タイムラインが閉じられたら、作り終えたものは捨てて止まる。
        worker = Task(.withoutRequests) { [weak self] in
            await withTaskGroup(of: String.self) { group in
                var running: Set<String> = []
                while !Task.isCancelled {
                    while running.count < 4, let work = self?.nextWork(excluding: running) {
                        running.insert(work.key)
                        group.addTask(priority: .utility) { [weak self] in
                            switch work {
                            case .body(let request):
                                let entry = await Self.make(request)
                                if !Task.isCancelled { await self?.store(entry, for: request.id) }
                            case .writingDirections(let status):
                                await Self.guessLinkCardDirections(of: status)
                            }
                            return work.key
                        }
                    }
                    guard !running.isEmpty else { break }
                    if let key = await group.next() { running.remove(key) }
                }
                group.cancelAll()
            }
            self?.worker = nil
        }
    }

    private func nextWork(excluding running: Set<String>) -> Work? {
        guard let index = pending.firstIndex(where: { !running.contains($0.key) }) else { return nil }
        var work = pending.remove(at: index)
        if case .body(var request) = work,
           let directionIndex = pending.firstIndex(where: { $0.key == "directions \(request.id)" }) {
            pending.remove(at: directionIndex)
            request.guessesDirections = true
            work = .body(request)
        }
        return work
    }

    private func store(_ entry: sending Entry, for id: Status.ID) {
        if entries.updateValue(entry, forKey: id) != nil {
            order.removeAll { $0 == id }
        }
        order.append(id)
        if order.count > Self.capacity {
            let removed = order.removeFirst()
            entries[removed] = nil
        }
    }

    /// 本文を文字列にして並べる。メインスレッドの外で走らせ、作ったものは返したあとメインスレッドだけが触る。
    @concurrent
    private nonisolated static func make(_ request: Request) async -> sending Entry {
        let richText = request.source.translation ?? RichText.status(request.status)
        let text = request.renderer.render(richText)
        let layout = request.geometry.map {
            PreparedTextLayout(source: text, style: $0.style, width: $0.width, truncation: request.truncation)
        }
        if request.guessesDirections {
            await guessLinkCardDirections(of: request.status)
        }
        return Entry(
            source: request.source,
            renderer: request.renderer,
            emojiPixelHeights: emojiPixelHeights(in: text, urls: request.renderer.showsCustomEmojis ? request.renderer.emojiURLs(in: richText) : [], renderer: request.renderer),
            text: text,
            layout: layout
        )
    }

    /// 本文の絵文字画像のURLごとの、描いた高さのピクセル数。同じ絵文字を違う高さで描いていれば、高いほう。
    /// 画像を置かずに文字で描いた絵文字は、ストアの既定の高さにする。
    private nonisolated static func emojiPixelHeights(in text: NSAttributedString, urls: Set<URL>, renderer: RichTextRenderer) -> [URL: Int] {
        var heights = Dictionary(uniqueKeysWithValues: urls.map { ($0, EmojiImageStore<UIImage>.pixelHeight) })
        text.enumerateAttribute(.customEmoji, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let emoji = value as? CustomEmoji,
                  let url = renderer.imageURL(of: emoji),
                  let attachment = text.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment
            else { return }
            let height = RichTextRenderer.pixelHeight(of: attachment.bounds.height, scale: renderer.displayScale)
            heights[url] = max(heights[url] ?? 0, height)
        }
        return heights
    }

    /// 投稿のリンクカードの文字の書く方向を判定してキャッシュしておく。メインスレッドの外で走らせる。
    @concurrent
    private nonisolated static func guessLinkCardDirections(of status: Status) async {
        guard let card = LinkCard(status: status) else { return }
        let text = LinkCardView.text(of: card)
        for string in [text.site, text.title, text.description] {
            _ = GuessedWritingDirection.isRightToLeft(string)
        }
    }
}

extension PreparedTextLayout {
    /// `source`を`width`の幅に、行数を限らずに並べる。`truncation`で切る行数を超えていれば、切ったときの行数でも並べる。
    convenience init(source: NSAttributedString, style: TextKitLabelLayout.Style, width: CGFloat, truncation: BodyTruncation?) {
        self.init(source: source, style: style, width: width) { lineCount in
            truncation.flatMap { lineCount > $0.threshold ? $0.lineLimit(exceedsThreshold: true) : nil }
        }
    }
}
