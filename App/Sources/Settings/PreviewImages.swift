import AVFoundation
import ImageIO
import os
import SciaCore
import UIKit
import UniformTypeIdentifiers
import VideoToolbox

/// 設定の見本の投稿に出す画像。アプリのアイコン画像から作る。
/// 見本のアバターと絵文字には、ビルド時に書き出した余白のない正方形のアイコン画像と、その軌跡がうねる動画（Tools/run render-preview-avatar）を使う。
/// ホーム画面と同じ角丸で切り抜かれたアイコン画像（`AppIconPreview`）では、アバターの形と角丸の半径の設定で切り抜いたときに、角に透明な部分と縁の線が残るため。
/// 見本のアバターとカードは画像をURLから読み込むため、画像のPNGデータをメモリに保持し、このアプリ独自スキームのURLを渡す。
/// 画像ストアは、このURLをネットワーク経由で送信せずに`data(for:)`から読み込む。通信層はhttpとhttps以外を送らないため（docs/network.md）、ファイルに書いて`file:`のURLを渡すと読み込めない。
/// どの画像も起動している間に1回だけ読み込むか生成する。
@MainActor
enum PreviewImages {
    private static var images: [URL: Data] = [:]
    private static let logger = SciaLog.logger(category: "settings")
    private static let scheme = "scia-preview"
    /// リンクカードの画像で、灰色の四角の幅に対するアイコンの幅。
    private static let cardIconRatio: CGFloat = 0.8
    private static let animatedAvatarName = "avatar-animated"
    private static var animatedAvatarRender: Task<URL?, Never>?

    /// 見本の投稿者のアバター。角まで塗られた正方形の画像で、見本のアバター形状設定のみで角を切り抜かせる。読み込めなければnil。
    static func avatarURL() -> URL? {
        data(named: "avatar") {
            guard let url = Bundle.main.url(forResource: "AppIconSquarePreview", withExtension: "png"), let data = try? Data(contentsOf: url) else {
                logger.error("preview square app icon missing")
                return nil
            }
            return data
        }
    }

    /// 見本の投稿者のアバターと絵文字の、アニメーション版（`AnimatedPreviewAvatar`）。作り終えていなければ、作り始めてnilを返す。
    /// 作り終えるまでは、見本に静止画を出しておく。SE3では作るのに0.4秒ほどかかり、その間アニメーション版のURLを渡すと、アバターと絵文字が灰色や空白のままになるため。
    static func animatedAvatarURL() -> URL? {
        guard let url = URL(string: "\(scheme)://\(animatedAvatarName)") else { return nil }
        if images[url] != nil { return url }
        startAnimatedAvatarRender()
        return nil
    }

    /// アニメーション版を作り終えるのを待って、そのURLを返す。作れなければnil。
    static func animatedAvatarWhenReady() async -> URL? {
        startAnimatedAvatarRender()
        return await animatedAvatarRender?.value
    }

    private static func startAnimatedAvatarRender() {
        guard animatedAvatarRender == nil, let url = URL(string: "\(scheme)://\(animatedAvatarName)") else { return }
        guard let video = Bundle.main.url(forResource: "AppIconSquarePreviewAnimated", withExtension: "mp4") else {
            logger.error("preview animated avatar video missing")
            return
        }
        animatedAvatarRender = Task(.withoutRequests) {
            guard let data = await AnimatedPreviewAvatar.render(from: video) else { return nil }
            images[url] = data
            return url
        }
    }

    /// リンクカードの画像。灰色の四角の中央に、アイコンを小さく置く。灰色は外観モードに合わせる。作れなければnil。
    static func cardURL(for style: UIUserInterfaceStyle) -> URL? {
        image(named: "card-\(style == .dark ? "dark" : "light")") {
            guard let icon = appIcon() else { return nil }
            let side = icon.size.width / cardIconRatio
            return renderer(size: CGSize(width: side, height: side), scale: icon.scale).image { context in
                // ダークモードのsystemGray5はカードの背景とほぼ同じ色で、灰色の四角が見えなくなるため、1段階明るくする。
                let gray: UIColor = style == .dark ? .systemGray4 : .systemGray5
                gray.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                let inset = (side - icon.size.width) / 2
                icon.draw(in: CGRect(x: inset, y: inset, width: icon.size.width, height: icon.size.height))
            }
        }
    }

    /// 見本の投稿に添付する写真のURL。アプリに同梱した写真を読む。読めなければnil。
    static func photoURL(_ photo: PreviewPhoto) -> URL? {
        data(named: photo.rawValue) {
            guard let url = Bundle.main.url(forResource: photo.rawValue, withExtension: "avif"), let data = try? Data(contentsOf: url) else {
                logger.error("preview photo missing name=\(photo.rawValue, privacy: .public)")
                return nil
            }
            return data
        }
    }

    /// 見本の投稿（`AppearancePreviewSamples`）に渡す画像の場所。
    static func sampleSources() -> PreviewSampleSources {
        PreviewSampleSources(
            avatar: avatarURL(),
            animatedAvatar: animatedAvatarURL(),
            darkCard: cardURL(for: .dark),
            lightCard: cardURL(for: .light),
            photos: photoURLs(PreviewPhoto.allCases),
            linkCardURL: AppInfo.repository
        )
    }

    /// 見本の通知（`NotificationAppearancePreviewSamples`）に渡す画像の場所。通知の見本が使うアバターと写真だけを用意し、動くアバターとリンクカードの画像は作らない。
    static func notificationSampleSources() -> PreviewSampleSources {
        PreviewSampleSources(avatar: avatarURL(), animatedAvatar: nil, darkCard: nil, lightCard: nil, photos: photoURLs(NotificationAppearancePreviewSamples.photos), linkCardURL: nil)
    }

    private static func photoURLs(_ photos: [PreviewPhoto]) -> [PreviewPhoto: URL] {
        var urls: [PreviewPhoto: URL] = [:]
        for photo in photos {
            urls[photo] = photoURL(photo)
        }
        return urls
    }

    /// 見本の画像のURLなら、その画像のデータ。ほかのURLならnil。
    static func data(for url: URL) -> Data? {
        url.scheme == scheme ? images[url] : nil
    }

    private static func image(named name: String, make: () -> UIImage?) -> URL? {
        data(named: name) {
            guard let image = make() else { return nil }
            guard let data = image.pngData() else {
                logger.error("preview image encode failed name=\(name, privacy: .public)")
                return nil
            }
            return data
        }
    }

    private static func data(named name: String, make: () -> Data?) -> URL? {
        guard let url = URL(string: "\(scheme)://\(name)") else { return nil }
        if images[url] != nil { return url }
        guard let data = make() else { return nil }
        images[url] = data
        return url
    }

    private static func appIcon() -> UIImage? {
        guard let icon = UIImage(named: "AppIconPreview") else {
            logger.error("preview app icon missing")
            return nil
        }
        return icon
    }

    private static func renderer(size: CGSize, scale: CGFloat) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format)
    }
}

/// 見本の投稿者のアバターと絵文字のアニメーション版。アプリに同梱した動画（Tools/run render-preview-avatar）をフレームに展開し、APNGにまとめる。
/// 見本の画像は、タイムラインのアバターと絵文字と同じ画像ストアで描画するため、アニメーション画像データにする必要がある。APNGのままアプリに同梱すると約4MBになるため、動画として同梱する。
/// SE3では展開に0.04秒、APNGへのエンコードに0.36秒ほどかかるため、メインスレッド以外で生成する。
enum AnimatedPreviewAvatar {
    private static let logger = SciaLog.logger(category: "settings")

    @concurrent
    static func render(from video: URL) async -> Data? {
        do {
            return try apng(await frames(of: video))
        } catch {
            logger.error("preview animated avatar render failed error=\(SciaLog.describe(error), privacy: .public)")
            return nil
        }
    }

    /// 動画の各フレームと、そのフレームの表示時間。長さは次のフレームの表示時刻までで、最後のフレームは動画の終わりまで。
    private static func frames(of url: URL) async throws -> [(image: CGImage, duration: CMTime)] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
        let end = try await asset.load(.duration)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var images: [(image: CGImage, time: CMTime)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            var image: CGImage?
            VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
            guard let image else { throw CocoaError(.fileReadCorruptFile) }
            images.append((image, CMSampleBufferGetPresentationTimeStamp(sample)))
        }
        guard reader.status == .completed, !images.isEmpty else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }
        return images.indices.map { index in
            let next = index + 1 < images.count ? images[index + 1].time : end
            return (images[index].image, next - images[index].time)
        }
    }

    private static func apng(_ frames: [(image: CGImage, duration: CMTime)]) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, frames.count, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let loop = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]]
        CGImageDestinationSetProperties(destination, loop as CFDictionary)
        for frame in frames {
            let delay = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: frame.duration.seconds]]
            CGImageDestinationAddImage(destination, frame.image, delay as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }
}
