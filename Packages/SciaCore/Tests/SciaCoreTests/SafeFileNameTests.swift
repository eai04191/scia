import Foundation
import Testing
@testable import SciaCore

/// どのような文字列から作成したファイル名でも、結合先がフォルダー直下に収まることを確認する。
struct SafeFileNameTests {
    private let folder = URL(filePath: "/tmp/scia/folder/", directoryHint: .isDirectory)

    @Test(arguments: [
        "../../escaped.png", "..", ".", "", "/", "//", "/etc/hosts", "a/../../b", ".hidden", "...", "../", "a\0/../b",
        ".partial-x", "~/x", String(repeating: "あ", count: 300) + ".png", String(repeating: "a", count: 300), "a." + String(repeating: "b", count: 300),
    ])
    func staysDirectlyInsideTheFolder(raw: String) {
        let name = SafeFileName(raw)
        let url = folder.appending(fileName: name)

        #expect(url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL, "\(raw)が\(url.path)になりました")
        #expect(url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path))
        #expect(!name.value.isEmpty)
        #expect(!name.value.hasPrefix("."))
        #expect(!name.value.contains("/"))
        #expect(name.value.utf8.count <= SafeFileName.maxByteCount)
    }

    /// 通常のファイル名は共有先でそのままファイル名として見えるため変更せずに残す。
    @Test(arguments: ["a.mp4", "IMG_0001.HEIC", "写真 1.jpg", "a.b.c", "cropped-1-a.png"])
    func keepsOrdinaryNames(raw: String) {
        #expect(SafeFileName(raw).value == raw)
    }

    @Test func emptyNameUsesFallback() {
        #expect(SafeFileName("..", fallback: "media").value == "media")
    }

    /// フォールバック名も同じように検証する。検証せずに使うと、型を通してもディレクトリ外に出る名前を作れてしまう。
    @Test(arguments: ["../escape", "..", "", ".hidden", "/"])
    func fallbackIsAlsoMadeSafe(fallback: String) {
        let name = SafeFileName("..", fallback: fallback)

        #expect(folder.appending(fileName: name).deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(!name.value.isEmpty)
        #expect(!name.value.hasPrefix("."))
    }

    /// 1つの書記素だけで上限長を超える名前でも、切り詰めた結果が拡張子だけ（隠しファイル）にならないようにする。
    @Test func truncatingASingleLongGraphemeKeepsABaseName() {
        let name = SafeFileName("a" + String(repeating: "\u{301}", count: 128) + ".png")

        #expect(!name.value.hasPrefix("."))
        // 拡張子で画像かどうかを判定する箇所があるため、拡張子も残す。
        #expect(name.value.hasSuffix(".png"))
        #expect(name.value.utf8.count <= SafeFileName.maxByteCount)
    }

    /// 長すぎる名前は、拡張子を残して切り詰める。
    @Test func longNameKeepsItsExtension() {
        let name = SafeFileName(String(repeating: "あ", count: 300) + ".png")

        #expect(name.value.hasSuffix(".png"))
        #expect(name.value.utf8.count <= SafeFileName.maxByteCount)
    }
}
