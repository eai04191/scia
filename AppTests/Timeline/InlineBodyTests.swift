import SciaCore
import SciaTesting
import Testing
import TextKit2Label
import UIKit
@testable import Scia

/// 本文をほかの文字のコンテナのインラインの子にしたときの、テキストの選択とリンク。決まりはdocs/text-container.mdの「インラインの子」にある。
@Suite(.scratch, .failureState)
@MainActor
struct InlineBodyTests {
    private let content = #"<p>見て <a href="https://example.com/a">example.com/a</a></p>"#
    private let url = URL(string: "https://example.com/a")

    private let createdAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(content: String? = nil) throws -> Status {
        let base = try #require(StatusFactory.make(count: 1, startingAt: 100).first)
        return Status(id: base.id, createdAt: createdAt, account: base.account, content: content ?? self.content, spoilerText: "", url: nil)
    }

    /// 本文を`host`の末尾のインラインの子にした投稿の行。
    private func row(host: PostLayoutPart = .name, nameIsSingleLine: Bool, content: String? = nil, hostLimit: LayoutLineLimit = .none, opened: @escaping (RichText.LinkDestination) -> Void = { _ in }) throws -> (window: UIWindow, view: UIView) {
        let (window, view, _) = try rowWithController(host: host, nameIsSingleLine: nameIsSingleLine, content: content, hostLimit: hostLimit, opened: opened)
        return (window, view)
    }

    private func rowWithController(host: PostLayoutPart = .name, nameIsSingleLine: Bool, content: String? = nil, hostLimit: LayoutLineLimit = .none, opened: @escaping (RichText.LinkDestination) -> Void = { _ in }) throws -> (window: UIWindow, view: UIView, controller: TimelineViewController) {
        let settings = AppSettings.isolated()
        settings.postLayout = PostLayout(root: .stack(PostLayout.Stack(axis: .horizontal, gap: .level(.s2), children: [
            .part(.avatar, length: .fit),
            // 時刻を本文の外に置くときも、時刻の更新を確かめられるよう、箱として置く。
            .stack(.vertical, [PostLayout.Child(.part(host), length: .fit, isSingleLine: nameIsSingleLine, lineLimit: hostLimit, inlineGap: .level(.s1), trailingInline: [.part(.body)])]
                + (host == .time ? [] : [.part(.time, length: .fit)])),
        ])))
        let controller = TimelineViewController(settings: settings, refresh: {}, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
        var configuration = controller.contentConfiguration(for: try status(content: content), base: .cell())
        configuration.onOpenLink = opened
        let view = configuration.makeContentView()
        // 時刻を相対の表記で出すよう、書いた少しあとを今にして再描画する。
        let post = try #require(view as? PostContentView)
        post.now = { [createdAt] in createdAt.addingTimeInterval(30) }
        post.configuration = configuration
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 852)
        window.makeKeyAndVisible()
        window.addSubview(view)
        let size = view.systemLayoutSizeFitting(CGSize(width: 402, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        view.frame = CGRect(origin: CGPoint(x: 0, y: 100), size: size)
        view.layoutIfNeeded()
        return (window, view, controller)
    }

    private func subviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { subview in [subview as? T].compactMap(\.self) + subviews(of: type, in: subview) }
    }

    /// 本文を描いている名前のラベル。
    private func nameLabel(in view: UIView) throws -> EmojiLabel {
        try #require(subviews(of: EmojiLabel.self, in: view).first { !$0.isHidden && $0.attributedText?.string.contains("example.com/a") == true })
    }

    /// `label`の中の文字`substring`の、最初の行の区間の中央。ラベルの座標で返す。
    private func center(of substring: String, in label: EmojiLabel) throws -> CGPoint {
        let text = try #require(label.attributedText)
        let range = (text.string as NSString).range(of: substring)
        let layout = label.textLayout(of: text)
        let storage = layout.contentStorage
        let start = try #require(storage.location(storage.documentRange.location, offsetBy: range.location))
        let end = try #require(storage.location(start, offsetBy: range.length))
        var segment: CGRect?
        layout.layoutManager.enumerateTextSegments(in: try #require(NSTextRange(location: start, end: end)), type: .standard, options: []) { _, frame, _, _ in
            segment = frame
            return false
        }
        let frame = try #require(segment)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// 名前の中の本文のリンクは、名前を1行で描いても、折り返して描いても選択できる。リンクの外の名前の選択は、今までどおり行に渡す。
    @Test(arguments: [true, false])
    func linkInBodyInNameOpens(nameIsSingleLine: Bool) throws {
        var opened: [RichText.LinkDestination] = []
        let (window, view) = try row(nameIsSingleLine: nameIsSingleLine) { opened.append($0) }
        defer { window.isHidden = true }
        let label = try nameLabel(in: view)
        let link = try center(of: "example.com/a", in: label)

        let hit = view.hitTest(label.convert(link, to: view), with: nil)
        #expect(hit is LinkHitArea)
        #expect(hit?.superview === label)
        let destination = try #require(label.link(at: link))
        label.openLink(destination)
        #expect(opened == [.url(try #require(url))])

        let plain = label.convert(try center(of: "見て", in: label), to: view)
        #expect(!(view.hitTest(plain, with: nil) is LinkHitArea))
        #expect(view.hitTest(plain, with: nil)?.isDescendant(of: label) != true)
    }

    /// 折り返す名前の中の本文は、本文の部分だけを選ぶ。名前は選んだ範囲にも、コピーにも、読み上げにも入れない。やめたら名前のラベルに戻す。
    @Test func selectingBodyInNameSelectsOnlyBody() throws {
        let (window, view) = try row(nameIsSingleLine: false)
        defer { window.isHidden = true }
        let body = try #require(subviews(of: PostBodyView.self, in: view).first)
        let label = try nameLabel(in: view)
        let shown = label.attributedText

        #expect(body.canSelectText)
        body.beginTextSelection()
        let textView = try #require(body.selectionTextView)
        let selected = textView.attributedText.attributedSubstring(from: textView.selectedRange).copiedPlainText
        #expect(selected == "見て example.com/a")
        #expect(textView.accessibilityValue == "見て example.com/a")
        #expect(label.alpha == 0)
        let textFrame = textView.convert(textView.bounds, to: view)
        #expect(abs(textFrame.minX - label.convert(label.bounds, to: view).minX) < 0.001)
        #expect(body.textSelectionFrame.map { body.convert($0, to: view) } == textFrame)

        body.endTextSelection()
        #expect(body.selectionTextView == nil)
        #expect(textView.superview == nil)
        #expect(label.alpha == 1)
        #expect(label.attributedText?.isEqual(to: shown ?? NSAttributedString()) == true)
    }

    /// 1行で描く名前の中の本文は、入りきらない分を見せずにはみ出させるので、切った本文と同じく選べない。
    @Test func bodyInSingleLineNameCannotBeSelected() throws {
        let (window, view) = try row(nameIsSingleLine: true)
        defer { window.isHidden = true }
        let body = try #require(subviews(of: PostBodyView.self, in: view).first)

        #expect(!body.canSelectText)
    }

    /// 時刻の中の本文を選んでいる間に、時刻の文字が替わったら、選ぶのをやめてラベルに戻す。時刻は行を組み直さずに再描画するため。
    @Test func refreshingTimeEndsSelectionOfBodyInTime() throws {
        let (window, view) = try row(host: .time, nameIsSingleLine: false)
        defer { window.isHidden = true }
        let post = try #require(view as? PostContentView)
        let body = try #require(subviews(of: PostBodyView.self, in: view).first)
        let label = try nameLabel(in: view)
        body.beginTextSelection()
        #expect(body.isSelectingText)

        _ = post.refreshTime(now: createdAt.addingTimeInterval(60 * 60 * 3))

        #expect(!body.isSelectingText)
        #expect(label.alpha == 1)
    }

    /// 名前の中の縮めたURLを元のURLに広げて選んでいる間に、時刻だけを再描画しても、名前は再描画しないので、選んだまま広げたままにする。
    @Test func refreshingTimeKeepsSelectionOfBodyInName() throws {
        let html = #"<p>見て <a href="https://example.com/a/very/long/path/to/some/page"><span class="invisible">https://</span><span class="ellipsis">example.com/a/very/long/path/</span><span class="invisible">to/some/page</span></a></p>"#
        let (window, view) = try row(nameIsSingleLine: false, content: html)
        defer { window.isHidden = true }
        let post = try #require(view as? PostContentView)
        let body = try #require(subviews(of: PostBodyView.self, in: view).first)
        body.beginTextSelection()
        let textView = try #require(body.selectionTextView)
        #expect(textView.attributedText.copiedPlainText.hasSuffix("https://example.com/a/very/long/path/to/some/page"))

        _ = post.refreshTime(now: createdAt.addingTimeInterval(60 * 60 * 3))

        #expect(body.selectionTextView === textView)
        let label = try #require(subviews(of: EmojiLabel.self, in: view).first { !$0.isHidden && $0.attributedText?.string.contains("to/some/page") == true })
        #expect(label.alpha == 0)
    }

    /// 名前の中の縮めたURLを広げて選んでいる間に、本文が編集されて、広げた文字と同じ文字になっても、再描画した文字として選び直す。やめたときに、前の縮めた文字へ戻さない。
    @Test func editedBodyMatchingExpandedTextIsNotRevertedOnEnd() throws {
        let short = #"<p>見て <a href="https://example.com/a/very/long/path/to/some/page"><span class="invisible">https://</span><span class="ellipsis">example.com/a/very/long/path/</span><span class="invisible">to/some/page</span></a></p>"#
        let whole = "<p>見て https://example.com/a/very/long/path/to/some/page</p>"
        let (window, view, controller) = try rowWithController(nameIsSingleLine: false, content: short)
        defer { window.isHidden = true }
        let post = try #require(view as? PostContentView)
        let body = try #require(subviews(of: PostBodyView.self, in: view).first)
        body.beginTextSelection()

        post.configuration = controller.contentConfiguration(for: try status(content: whole), base: .cell())
        body.endTextSelection()

        let label = try #require(subviews(of: EmojiLabel.self, in: view).first { !$0.isHidden && $0.attributedText?.string.contains("見て") == true })
        #expect(label.attributedText?.string.contains("https://example.com/a/very/long/path/to/some/page") == true)
    }

    /// 名前を最大文字数で切っても、後ろにつないだ本文は切らない。読み上げでは、名前も切る前の全文を読む。
    @Test func characterLimitCutsOnlyOwnText() throws {
        let limit = LayoutLineLimit(threshold: 0, truncatedLines: 0, ending: .fade, maximumCharacters: 2, characterEnding: .ellipsis)
        let (window, view) = try row(nameIsSingleLine: false, hostLimit: limit)
        defer { window.isHidden = true }
        let post = try #require(view as? PostContentView)
        let configuration = try #require(post.configuration as? PostContentConfiguration)
        let name = try #require(configuration.name?.string)
        let label = try nameLabel(in: view)
        let shown = try #require(label.attributedText?.string)

        #expect(name.count > 2)
        #expect(shown.hasPrefix(String(name.prefix(2)) + "…"))
        #expect(shown.contains("見て example.com/a"))
        let spoken = try #require((view.accessibilityElements?.first as? UIAccessibilityElement)?.accessibilityLabel)
        #expect(spoken.contains(name))
    }
}
