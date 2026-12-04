import Testing
import UIKit
@testable import Scia

/// 1行テキストを入力欄と同じTextKit 2で描画するビューの、垂直方向の配置。
@MainActor
@Suite(.failureState)
struct TextLineViewTests {
    /// カプセルのように上下中央に配置したとき、UILabelを同様に配置したときと同じ高さにベースラインが揃う。
    /// TextKit 2の行の高さには、フォントの行間（leading）がベースラインの下に足されている。行の高さ基準で中央に置くと、その分だけ文字が上にずれる。
    @Test(arguments: ["いまどうしてる？", "abc"])
    func centeredBaselineMatchesLabel(text: String) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 200)
        let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
        let line = TextLineView()
        line.attributedText = attributed
        let label = UILabel()
        label.attributedText = attributed
        for (view, x) in [(line as UIView, 20.0), (label, 200.0)] {
            view.translatesAutoresizingMaskIntoConstraints = false
            window.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: window.leadingAnchor, constant: x),
                view.centerYAnchor.constraint(equalTo: window.topAnchor, constant: 61),
            ])
        }
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let lineBaseline = line.convert(line.baselineOrigin, to: window).y
        // UILabelは、文字の大きさに合わせた高さの上端からフォントのアセンダーの位置にベースラインを置く。
        let labelBaseline = label.frame.minY + UIFont.preferredFont(forTextStyle: .body).ascender
        #expect(abs(lineBaseline - labelBaseline) < 0.01, "TextLineViewは\(lineBaseline)、UILabelは\(labelBaseline)")
    }

    /// 本文のフォントで描く文字では、UILabelと同じ高さになる。
    @Test(arguments: ["いまどうしてる？", "abc"])
    func heightMatchesLabel(text: String) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
        let line = TextLineView()
        line.attributedText = attributed
        let label = UILabel()
        label.attributedText = attributed
        window.addSubview(line)
        window.addSubview(label)

        #expect(abs(line.intrinsicContentSize.height - label.intrinsicContentSize.height) < 0.01, "TextLineViewは\(line.intrinsicContentSize.height)、UILabelは\(label.intrinsicContentSize.height)")
    }

    /// 本文のフォントより背の高いフォールバックフォントのグリフ（ミャンマー文字の上部、タイ文字の下部に付く母音記号など）も描画領域に収まり、描画時にクリップされない。
    /// ミャンマー文字のグリフは、TextKit 2の行の上端を約0.9pt超える。
    @Test(arguments: ["မြန်မာ", "ฉันกำลังทำอะไรอยู่"])
    func tallGlyphsFitInDrawingRect(text: String) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .body)])
        let line = TextLineView()
        line.attributedText = attributed
        window.addSubview(line)
        line.frame = CGRect(origin: CGPoint(x: 20, y: 40), size: line.intrinsicContentSize)
        line.layoutIfNeeded()

        // グリフのバウンディングボックスは、ベースラインを原点として上向きを正とする。
        let ink = CTLineGetImageBounds(CTLineCreateWithAttributedString(attributed), nil)
        let baseline = line.baselineOrigin.y
        let drawing = line.drawingRect
        #expect(baseline - ink.maxY >= drawing.minY, "字形の上端が\(baseline - ink.maxY)pt、描く範囲の上端は\(drawing.minY)pt")
        #expect(baseline - ink.minY <= drawing.maxY, "字形の下端が\(baseline - ink.minY)pt、描く範囲の下端は\(drawing.maxY)pt")
    }

    /// 入力欄の「いまどうしてる？」のように上端揃えで配置したとき、入力欄の1行目と同様、上端からフォントのアセンダーの位置にベースラインが揃う。
    @Test func topAlignedBaselineMatchesTextView() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 200)
        let font = UIFont.preferredFont(forTextStyle: .body)
        let line = TextLineView()
        line.attributedText = NSAttributedString(string: "いまどうしてる？", attributes: [.font: font])
        window.addSubview(line)
        window.isHidden = false
        defer { window.isHidden = true }
        line.frame = CGRect(origin: CGPoint(x: 20, y: 40), size: line.intrinsicContentSize)

        #expect(abs(line.baselineOrigin.y - font.ascender) < 0.01, "ベースラインは\(line.baselineOrigin.y)")
    }
}
