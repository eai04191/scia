import CoreGraphics
import Foundation
import Testing
@testable import SciaCore

struct MediaFocusTests {
    /// 投稿者が設定したフォーカス位置（focus）を読み取る。未設定の添付ファイルではnilになる。
    @Test func decodesFocusFromMeta() throws {
        let url = try #require(Bundle.module.url(forResource: "status_with_media", withExtension: "json", subdirectory: "Fixtures"))
        let status = try MastodonDecoder.make().decode(Status.self, from: Data(contentsOf: url))
        #expect(status.mediaAttachments[0].meta?.focus == MediaFocus(x: -0.27, y: 0.51))
        #expect(status.mediaAttachments[1].meta?.focus == nil)
    }

    /// フォーカス位置がなければ中央を基準にクロップする。
    @Test func centersWithoutFocus() {
        let frame = MediaFocus.fillFrame(imageSize: CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100), focus: nil)
        #expect(frame == CGRect(x: -50, y: 0, width: 200, height: 100))
    }

    /// 横長画像を正方形にクロップする際、フォーカス位置がフレームの中央に来るよう横にオフセットする。縦方向はフレームに合わせる。
    @Test func movesFocusToCenter() {
        // フォーカス位置は左から3/8。フレーム中央（50）に合わせるため、画像の左端を 50 - 200 * 3/8 = -25 に配置する。
        let frame = MediaFocus.fillFrame(imageSize: CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100), focus: MediaFocus(x: -0.25, y: 0.9))
        #expect(frame == CGRect(x: -25, y: 0, width: 200, height: 100))
    }

    /// y座標は下から上へ増加する。上寄りのフォーカス位置では、画像を下へずらして上部を表示する。
    @Test func treatsPositiveYAsUp() {
        // フォーカス位置は上から1/4。フレーム中央（50）に合わせるため、画像の上端を 50 - 200 * 1/4 = 0 に配置する。
        let frame = MediaFocus.fillFrame(imageSize: CGSize(width: 100, height: 200), in: CGRect(x: 0, y: 0, width: 100, height: 100), focus: MediaFocus(x: 0, y: 0.5))
        #expect(frame == CGRect(x: 0, y: 0, width: 100, height: 200))
    }

    /// 端に近いフォーカス位置でも、フレーム内に余白（画像外領域）が生じないようにする。
    @Test func keepsImageCoveringBounds() {
        let size = CGSize(width: 200, height: 100)
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(MediaFocus.fillFrame(imageSize: size, in: bounds, focus: MediaFocus(x: -1, y: 0)) == CGRect(x: 0, y: 0, width: 200, height: 100))
        #expect(MediaFocus.fillFrame(imageSize: size, in: bounds, focus: MediaFocus(x: 1, y: 0)) == CGRect(x: -100, y: 0, width: 200, height: 100))
        // 範囲外の値も端としてクランプする。
        #expect(MediaFocus.fillFrame(imageSize: size, in: bounds, focus: MediaFocus(x: 3, y: 0)) == CGRect(x: -100, y: 0, width: 200, height: 100))
    }

    /// フレームの原点が(0, 0)以外でも、フレーム原点を基準に配置する。
    @Test func offsetsByBoundsOrigin() {
        let frame = MediaFocus.fillFrame(imageSize: CGSize(width: 200, height: 100), in: CGRect(x: 10, y: 20, width: 100, height: 100), focus: nil)
        #expect(frame == CGRect(x: -40, y: 20, width: 200, height: 100))
    }

    /// レイヤーの`contentsRect`は、フレーム内に表示される領域を画像全体の割合（0〜1）で表す。
    @Test func contentsRectSelectsVisiblePart() {
        let rect = MediaFocus.contentsRect(imageSize: CGSize(width: 200, height: 100), boundsSize: CGSize(width: 100, height: 100), focus: MediaFocus(x: -0.25, y: 0))
        #expect(rect == CGRect(x: 0.125, y: 0, width: 0.5, height: 1))
    }
}
