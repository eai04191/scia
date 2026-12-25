import AVFoundation
import Foundation
import ImageIO
import SciaTesting
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import SciaCore

/// 画像と動画をAVFoundationとImageIOで実際に書き出して検証する。
/// ハングした場合はテスト全体の実行を止めずに失敗させる。テスト全体の経過時間では判定しない。他のビルドと重なるとシミュレーターのコーデックが通常の100倍以上遅くなり、
/// ハングしていないのに1分を超えたことがあるため。動画のテストではフレーム処理や書き出しの進捗を通知する。
/// シリアル実行にする。GitHub ActionsのReleaseビルドのテストで、動画書き出し3件が同時に`copyNextSampleBuffer`から戻らなくなり、協調スレッド3本をすべて占有して他のテストまで停止させたため。
@Suite(.scratch, .stallLimit, .serialized)
struct MediaReencoderTests {
    private func makeDirectory() throws -> URL {
        let directory = TestScratch.url("MediaReencoderTests")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// 単色塗りつぶしの画像を書き出す。`orientation`や位置情報も付与できる。
    /// - Parameter noise: 単色ではなくピクセルごとにランダムな色を設定する。縮小でファイルサイズが変わる画像を作るため。
    private func writeImage(width: Int, height: Int, type: UTType, alpha: Bool = false, noise: Bool = false, orientation: Int = 1, gps: Bool = false, to url: URL) throws {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: alpha ? 0.5 : 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if noise, let data = context.data {
            let bytes = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
            var generator = SystemRandomNumberGenerator()
            for index in 0..<(context.bytesPerRow * height) {
                bytes[index] = UInt8.random(in: 0...255, using: &generator)
            }
        }
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        if gps {
            properties[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 35.68, kCGImagePropertyGPSLatitudeRef: "N"]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func properties(of url: URL) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    /// 90度回転の向きを持つ写真は、表示上の幅と高さでサイズを取得し、向きをピクセルデータに反映してリサイズする。位置情報は削除する。
    @Test func shrinksRotatedPhotoAndDropsLocation() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "rotated.jpg")
        try writeImage(width: 400, height: 300, type: .jpeg, orientation: 6, gps: true, to: source)
        let size = try #require(ImageReencoder.size(of: source))
        #expect(size == PixelSize(width: 300, height: 400))

        let plan = ImagePlan(mimeType: "image/jpeg", size: PixelSize(width: 150, height: 200), sizeBySetting: PixelSize(width: 150, height: 200), exceedsSizeLimit: false)
        let prepared = try await ImageReencoder.reencode(source, plan: plan, originalSize: size, sizeLimit: nil, quality: 0.85, destination: directory.appending(path: "out"))

        #expect(prepared.size == PixelSize(width: 150, height: 200))
        #expect(prepared.reduction == nil)
        let output = try properties(of: prepared.url)
        #expect(output[kCGImagePropertyPixelWidth] as? Int == 150)
        #expect(output[kCGImagePropertyPixelHeight] as? Int == 200)
        #expect((output[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        #expect(output[kCGImagePropertyGPSDictionary] == nil)
    }

    /// 透過情報を持つHEICをHEIC非対応サーバー向けに再エンコードすると、透過を保持したPNGになる。
    @Test func keepsTransparencyOfHEICForServersWithoutHEIC() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "transparent.heic")
        try writeImage(width: 400, height: 300, type: .heic, alpha: true, to: source)
        #expect(ImageReencoder.hasAlpha(source))
        let size = try #require(ImageReencoder.size(of: source))

        let plan = try #require(try ImagePlan.make(
            size: size, byteCount: ImageReencoder.byteCount(of: source), mimeType: "image/heic", setting: .original, limits: .unknown,
            supportedMIMETypes: ["image/jpeg", "image/png"], unprocessableMIMETypes: [], hasAlpha: ImageReencoder.hasAlpha(source)
        ))
        let prepared = try await ImageReencoder.reencode(source, plan: plan, originalSize: size, sizeLimit: nil, quality: 0.85, destination: directory.appending(path: "out"))

        #expect(prepared.mimeType == "image/png")
        #expect(ImageReencoder.hasAlpha(prepared.url))
    }

    /// サーバーが対応している場合は、HEICで再エンコードする。
    @Test func reencodesAsHEIC() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "photo.jpg")
        try writeImage(width: 800, height: 600, type: .jpeg, noise: true, to: source)
        let plan = ImagePlan(mimeType: "image/heic", size: PixelSize(width: 400, height: 300), sizeBySetting: PixelSize(width: 400, height: 300), exceedsSizeLimit: false)
        let prepared = try await ImageReencoder.reencode(source, plan: plan, originalSize: PixelSize(width: 800, height: 600), sizeLimit: nil, quality: 0.85, destination: directory.appending(path: "out"))
        #expect(prepared.url.pathExtension == "heic")
        let imageSource = try #require(CGImageSourceCreateWithURL(prepared.url as CFURL, nil))
        #expect(CGImageSourceGetType(imageSource) as String? == UTType.heic.identifier)
        #expect(prepared.size == PixelSize(width: 400, height: 300))
    }

    /// サーバーが処理できない形式を、解像度を変えずにJPEGへ変換しただけの場合は、縮小記録（`reduction`）を残さない。
    @Test func formatOnlyConversionIsNotAReduction() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "photo.heic")
        try writeImage(width: 400, height: 300, type: .heic, to: source)
        let original = PixelSize(width: 400, height: 300)
        let plan = ImagePlan(mimeType: "image/jpeg", size: original, sizeBySetting: original, exceedsSizeLimit: false)
        let prepared = try await ImageReencoder.reencode(source, plan: plan, originalSize: original, sizeLimit: nil, quality: 0.85, destination: directory.appending(path: "out"))
        #expect(prepared.url.pathExtension == "jpeg")
        #expect(prepared.size == original)
        #expect(prepared.reduction == nil)
    }

    /// 画像のピクセルデータを向きを反映せずに読み取る。
    private func pixels(of url: URL) throws -> Data {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try #require(image.dataProvider?.data as Data?)
    }

    /// 再エンコードせずそのまま送信する写真から、位置情報だけを削除する。向きとピクセルデータは変更しない。
    @Test(arguments: [UTType.jpeg, UTType.heic])
    func removesLocationKeepingOrientationAndPixels(type: UTType) async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "photo.\(type.preferredFilenameExtension ?? "img")")
        try writeImage(width: 320, height: 240, type: type, noise: true, orientation: 6, gps: true, to: source)
        #expect(try properties(of: source)[kCGImagePropertyGPSDictionary] != nil)

        let output = try #require(await LocationRemover.removingLocation(fromImage: source, destination: directory.appending(path: "clean.\(type.preferredFilenameExtension ?? "img")")))

        let cleaned = try properties(of: output)
        #expect(cleaned[kCGImagePropertyGPSDictionary] == nil)
        #expect(cleaned[kCGImagePropertyOrientation] as? Int == 6)
        #expect(try pixels(of: output) == pixels(of: source))
    }

    private func metadataTag(_ path: String, in url: URL) throws -> CGImageMetadataTag? {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let metadata = try #require(CGImageSourceCopyMetadataAtIndex(source, 0, nil))
        return CGImageMetadataCopyTagWithPath(metadata, nil, path as CFString)
    }

    /// EXIFのGPSだけでなく、XMPやIPTCに記録された撮影地名も削除する。EXIFのGPS情報が存在しない場合でも削除する。
    @Test func removesLocationNamesInXMPAndIPTC() async throws {
        let directory = try makeDirectory()
        let plain = directory.appending(path: "plain.jpg")
        try writeImage(width: 32, height: 24, type: .jpeg, to: plain)
        let source = directory.appending(path: "named.jpg")
        let imageSource = try #require(CGImageSourceCreateWithURL(plain as CFURL, nil))
        let metadata = CGImageMetadataCreateMutable()
        #expect(CGImageMetadataSetValueWithPath(metadata, nil, "photoshop:City" as CFString, "千代田区" as CFString))
        #expect(CGImageMetadataSetValueWithPath(metadata, nil, "Iptc4xmpCore:Location" as CFString, "東京駅" as CFString))
        let destination = try #require(CGImageDestinationCreateWithURL(source as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        #expect(CGImageDestinationCopyImageSource(destination, imageSource, [kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: true] as CFDictionary, nil))
        #expect(try metadataTag("photoshop:City", in: source) != nil)

        let output = try #require(await LocationRemover.removingLocation(fromImage: source, destination: directory.appending(path: "clean.jpg")))

        #expect(try metadataTag("photoshop:City", in: output) == nil)
        #expect(try metadataTag("Iptc4xmpCore:Location", in: output) == nil)
    }

    /// 位置情報を含まない画像は再書き出ししない。
    @Test func leavesImageWithoutLocationAlone() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "photo.jpg")
        try writeImage(width: 32, height: 24, type: .jpeg, to: source)
        #expect(try await LocationRemover.removingLocation(fromImage: source, destination: directory.appending(path: "clean.jpg")) == nil)
    }

    /// PNGはPNG形式のままリサイズし、透過情報を保持する。
    @Test func keepsPNGTransparency() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "clear.png")
        try writeImage(width: 400, height: 400, type: .png, alpha: true, to: source)
        let plan = ImagePlan(mimeType: "image/png", size: PixelSize(width: 200, height: 200), sizeBySetting: PixelSize(width: 200, height: 200), exceedsSizeLimit: false)
        let prepared = try await ImageReencoder.reencode(source, plan: plan, originalSize: PixelSize(width: 400, height: 400), sizeLimit: nil, quality: 0.85, destination: directory.appending(path: "out"))
        #expect(prepared.url.pathExtension == "png")
        #expect(try properties(of: prepared.url)[kCGImagePropertyHasAlpha] as? Bool == true)
    }

    /// ファイルサイズ上限に収まらない場合はさらに縮小し、サーバー制約により縮小したことを記録する。
    @Test func shrinksFurtherToFitTheSizeLimit() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "large.png")
        try writeImage(width: 500, height: 500, type: .png, noise: true, to: source)
        let original = PixelSize(width: 500, height: 500)
        let plan = ImagePlan(mimeType: "image/png", size: original, sizeBySetting: original, exceedsSizeLimit: true)
        let first = try await ImageReencoder.reencode(source, plan: plan, originalSize: original, sizeLimit: nil, quality: 0.85, destination: directory.appending(path: "unlimited"))
        let firstByteCount = try #require(try first.url.resourceValues(forKeys: [.fileSizeKey]).fileSize)

        let prepared = try await ImageReencoder.reencode(source, plan: plan, originalSize: original, sizeLimit: firstByteCount / 2, quality: 0.85, destination: directory.appending(path: "limited"))
        let reduction = try #require(prepared.reduction)
        #expect(reduction.toSize.longSide < 500)
        #expect(reduction.toByteCount <= firstByteCount / 2)
    }

    // MARK: - 動画

    enum VideoLocation {
        case none
        /// iPhoneのカメラと同様に、撮影場所の座標を動画全体のQuickTimeメタデータに書き込む。
        case coordinates
        /// 場所名だけを書き込む。共通キー（commonKey）を持たない。
        case name
        /// 座標を映像トラックのメタデータのみに書き込む。
        case trackCoordinates
    }

    private func metadataItem(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return item
    }

    /// 書き出しの進捗をハング検出に通知する。
    private func noteExport() -> @Sendable (Double) -> Void {
        let progress = StallProgress.current
        return { progress.note("書き出しが\(Int($0 * 100))%まで進んだ") }
    }

    /// 1秒間の単色テスト動画を書き出す。
    private func writeVideo(width: Int, height: Int, frameRate: Int = 30, location: VideoLocation = .none, to url: URL) async throws {
        let progress = StallProgress.current
        let writer = try AVAssetWriter(outputURL: url, fileType: url.pathExtension == "mov" ? .mov : .mp4)
        switch location {
        case .none, .trackCoordinates: break
        case .coordinates: writer.metadata = [metadataItem(.quickTimeMetadataLocationISO6709, "+35.6812+139.7671/")]
        case .name: writer.metadata = [metadataItem(.quickTimeMetadataLocationName, "東京駅")]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        if location == .trackCoordinates {
            input.metadata = [metadataItem(.quickTimeMetadataLocationISO6709, "+35.6812+139.7671/")]
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frameRate {
            try await waitUntil { input.isReadyForMoreMediaData }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixelBuffer = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            memset(CVPixelBufferGetBaseAddress(pixelBuffer), Int32(frame * 8), CVPixelBufferGetDataSize(pixelBuffer))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            #expect(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(frameRate))))
            progress.note("テスト動画のフレーム\(frame)を追加した")
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        progress.note("テスト動画を書き終えた")
    }

    @Test func exportsSmallerH264KeepingTheDuration() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "source.mp4")
        try await writeVideo(width: 640, height: 360, to: source)
        let sourceInfo = try #require(await VideoReencoder.info(of: source))
        #expect(sourceInfo.size == PixelSize(width: 640, height: 360))

        let output = directory.appending(path: "out.mp4")
        let lastProgress = LockedValue(0.0)
        let note = noteExport()
        try await VideoReencoder.export(
            source, size: PixelSize(width: 320, height: 180), frameRate: nil, bitRate: 300_000, audioBitRate: 128_000, destination: output
        ) { fraction in
            lastProgress.set(fraction)
            note(fraction)
        }

        let info = try #require(await VideoReencoder.info(of: output))
        #expect(info.size == PixelSize(width: 320, height: 180))
        #expect(abs(info.duration - sourceInfo.duration) < 0.1)
        #expect(lastProgress.get() == 1)
        #expect(!info.hasAudio)
    }

    /// 動画全体または各トラックのメタデータに位置情報が含まれているか確認する。
    private func hasLocation(_ url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        var items = try await asset.load(.metadata)
        for track in try await asset.load(.tracks) {
            items += try await track.load(.metadata)
        }
        return items.contains { $0.identifier == .quickTimeMetadataLocationISO6709 || $0.identifier == .quickTimeMetadataLocationName }
    }

    /// そのまま送信する動画から、映像を再エンコードせずに位置情報を削除する。場所名のみの場合やトラック単位に記録されている場合も削除する。
    @Test(arguments: [VideoLocation.coordinates, .name, .trackCoordinates])
    func removesLocationFromVideoWithoutReencoding(location: VideoLocation) async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "clip.mov")
        try await writeVideo(width: 320, height: 180, location: location, to: source)
        #expect(try await hasLocation(source))

        let output = try #require(await LocationRemover.removingLocation(fromVideo: source, destination: directory.appending(path: "clean.mov")))

        #expect(try await !hasLocation(output))
        let info = try #require(await VideoReencoder.info(of: output))
        #expect(info.size == PixelSize(width: 320, height: 180))
        // 再エンコードしていないため、ファイルサイズはほとんど変わらない。
        let ratio = Double(ImageReencoder.byteCount(of: output)) / Double(ImageReencoder.byteCount(of: source))
        #expect(ratio > 0.9 && ratio < 1.1)
    }

    /// GIFとして送信する動画から、映像を再エンコードせずに音声トラックを削除する。位置情報も残さない。
    @Test func removesAudioFromVideoWithoutReencoding() async throws {
        let directory = try makeDirectory()
        let video = directory.appending(path: "video.mov")
        try await writeVideo(width: 320, height: 180, location: .coordinates, to: video)
        let source = directory.appending(path: "clip.mp4")
        try await TestVideo.addingSilentAudio(to: video, destination: source)
        #expect(try #require(await VideoReencoder.info(of: source)).hasAudio)

        let output = directory.appending(path: "silent.mov")
        try await AudioRemover.removingAudio(fromVideo: source, destination: output)

        let info = try #require(await VideoReencoder.info(of: output))
        #expect(!info.hasAudio)
        #expect(info.size == PixelSize(width: 320, height: 180))
        #expect(abs(info.duration - 1) < 0.1)
        #expect(try await !hasLocation(output))
    }

    /// リサイズして書き出す際も、GIFとして送るなら音声を書き出さない。音声を残す指定なら音声も書き出す。
    @Test(arguments: [false, true])
    func exportWritesAudioUnlessRemoved(removesAudio: Bool) async throws {
        let directory = try makeDirectory()
        let source = try await makeVideoWithAudio(in: directory)
        let output = directory.appending(path: "small.mp4")
        // ほかのビルドと重なるとコーデックが100倍以上遅くなるので、読み始めの上限には長い値を渡し、遅さで失敗にしない。
        try await VideoReencoder.export(
            source, size: PixelSize(width: 160, height: 90), frameRate: nil, bitRate: 200_000, audioBitRate: 128_000, removesAudio: removesAudio,
            destination: output, readingStart: VideoReadingStart(audioLimit: .seconds(3600)), progress: noteExport()
        )
        #expect(try #require(await VideoReencoder.info(of: output)).hasAudio == !removesAudio)
    }

    /// 音声の処理が応答せず読み始めが戻らないときは、上限まで待って失敗にする。あとから戻ったら読み出しをやめ、ファイルを残さない。
    @Test func failsWhenReadingDoesNotStartWithinTheLimit() async throws {
        let directory = try makeDirectory()
        let source = try await makeVideoWithAudio(in: directory)
        let output = directory.appending(path: "small.mp4")
        let clock = TestClock()
        let start = HeldReadingStart()
        defer { start.release() }
        let export = Task {
            try await VideoReencoder.export(
                source, size: PixelSize(width: 160, height: 90), frameRate: nil, bitRate: 200_000, audioBitRate: 128_000, destination: output,
                clock: clock, readingStart: VideoReadingStart(startReading: start.run), progress: { _ in }
            )
        }
        try await waitUntil { start.isHeld }

        try await clock.advance(afterSleeping: ResponseWait.limit)
        await #expect(throws: MediaReencodingError.videoFailed) { try await export.value }

        start.release()
        try await waitUntil { start.readerStatus == .cancelled }
        #expect(!FileManager.default.fileExists(atPath: output.path(percentEncoded: false)))
    }

    /// 読み始めが戻るのを待っている間に添付を外したら、戻るのを待たずに終わる。
    @Test func cancellingEndsWithoutWaitingForReadingToStart() async throws {
        let directory = try makeDirectory()
        let source = try await makeVideoWithAudio(in: directory)
        let output = directory.appending(path: "small.mp4")
        let start = HeldReadingStart()
        defer { start.release() }
        let export = Task {
            try await VideoReencoder.export(
                source, size: PixelSize(width: 160, height: 90), frameRate: nil, bitRate: 200_000, audioBitRate: 128_000, destination: output,
                clock: TestClock(), readingStart: VideoReadingStart(startReading: start.run), progress: { _ in }
            )
        }
        try await waitUntil { start.isHeld }

        export.cancel()
        await #expect(throws: CancellationError.self) { try await export.value }

        start.release()
        try await waitUntil { start.readerStatus == .cancelled }
        #expect(!FileManager.default.fileExists(atPath: output.path(percentEncoded: false)))
    }

    private func makeVideoWithAudio(in directory: URL) async throws -> URL {
        let video = directory.appending(path: "video.mov")
        try await writeVideo(width: 320, height: 180, to: video)
        let source = directory.appending(path: "clip.mp4")
        try await TestVideo.addingSilentAudio(to: video, destination: source)
        return source
    }

    /// リサイズして書き出した動画には位置情報を書き込まない。
    @Test func exportedVideoHasNoLocation() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "clip.mov")
        try await writeVideo(width: 320, height: 180, location: .coordinates, to: source)
        let output = directory.appending(path: "small.mp4")
        try await VideoReencoder.export(source, size: PixelSize(width: 160, height: 90), frameRate: nil, bitRate: 200_000, audioBitRate: 128_000, destination: output, progress: noteExport())
        #expect(try await !hasLocation(output))
    }

    /// 上限フレームレートを指定した場合、元フレームのタイムスタンプに従わず、指定されたフレームレートで書き出す。
    @Test func capsTheFrameRateOfASingleTrack() async throws {
        let directory = try makeDirectory()
        let source = directory.appending(path: "fast.mp4")
        try await writeVideo(width: 320, height: 180, frameRate: 60, to: source)
        #expect(try #require(await VideoReencoder.info(of: source)).frameRate > 55)

        let output = directory.appending(path: "capped.mp4")
        try await VideoReencoder.export(
            source, size: PixelSize(width: 320, height: 180), frameRate: 30, bitRate: 300_000, audioBitRate: 128_000, destination: output, progress: noteExport()
        )
        let info = try #require(await VideoReencoder.info(of: output))
        #expect(info.frameRate <= 31)
    }

    /// HLGテスト動画の左から並んだグレーバーの信号値。HLGの0.75はBT.2408の参照白（203 nit）に対応する。
    private static let hlgLevels: [Double] = [0.25, 0.5, 0.75, 0.9, 1.0]

    /// iPhoneのHDR動画と同じBT.2020・HLG 10bit HEVC形式で、グレーバーを並べたテスト動画を書き出す。
    private func writeHLGVideo(width: Int, height: Int, to url: URL) async throws {
        let progress = StallProgress.current
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
            AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            try await waitUntil { input.isReadyForMoreMediaData }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, nil, &buffer)
            let pixelBuffer = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            // 10bitのvideo rangeで、16bitの上位10bitに入れる。灰色なので、色差は中央の512。
            let luma = try #require(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)).assumingMemoryBound(to: UInt16.self)
            let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0) / 2
            for row in 0..<height {
                for column in 0..<width {
                    let level = Self.hlgLevels[column * Self.hlgLevels.count / width]
                    luma[row * lumaStride + column] = UInt16((64 + 876 * level).rounded()) << 6
                }
            }
            let chroma = try #require(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1)).assumingMemoryBound(to: UInt16.self)
            let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1) / 2
            for index in 0..<(chromaStride * height / 2) {
                chroma[index] = 512 << 6
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
            #expect(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
            progress.note("HLGテスト動画のフレーム\(frame)を追加した")
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        progress.note("テスト動画を書き終えた")
    }

    /// SDR動画の先頭フレームから、各カラーバー中央の輝度を0（黒）〜1（白）で読み取る。
    private func bandLuma(of url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        reader.add(output)
        #expect(reader.startReading())
        let sample = try #require(output.copyNextSampleBuffer())
        let pixelBuffer = try #require(CMSampleBufferGetImageBuffer(sample))
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let row = CVPixelBufferGetHeight(pixelBuffer) / 2
        let luma = try #require(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        return Self.hlgLevels.indices.map { band in
            let column = (2 * band + 1) * width / (2 * Self.hlgLevels.count)
            return (Double(luma[row * stride + column]) - 16) / 219
        }
    }

    /// HDRの動画は、トーンマッピングしてSDRに書き出す。HLGの値をそのままBT.709の値として書かない。
    ///
    /// 期待される変換結果はApple標準のSDR変換とする。AVAssetExportSessionのH.264プリセットで同一のテスト動画から書き出したものと比較する。
    /// macOS 27では、この変換はHLGの0.25、0.5、0.75、0.9、1.0を、BT.709の0.22、0.38、0.60、0.81、1.00にする。参照白を6割ほどに抑え、その上の明るさの差を残す。
    /// VTPixelTransferSessionで出力の色をBT.709にしたときも同じ値になる。CIToneMapHeadroom（元のヘッドルーム4.93、目標1）は0.75、0.92、1.00で、参照白を明るく残す代わりに、ハイライトの差が小さくなる。
    /// 色を変えずにHLGの値を素通しすると、0.75、0.90、1.00がそのまま出て、全体が明るく白っぽくなる。
    @Test func tonemapsHLGVideoToSDR() async throws {
        let progress = StallProgress.current
        let directory = try makeDirectory()
        let source = directory.appending(path: "hlg.mov")
        try await writeHLGVideo(width: 320, height: 180, to: source)

        let reference = directory.appending(path: "reference.mp4")
        let session = try #require(AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPreset1280x720))
        try await session.export(to: reference, as: .mp4)
        progress.note("比較用の動画を書き出した")
        let expected = try await bandLuma(of: reference)
        progress.note("比較用の動画を読んだ")
        // 比べる基準が素通しになっていないこと。
        #expect(expected[2] < 0.7)

        let output = directory.appending(path: "sdr.mp4")
        try await VideoReencoder.export(source, size: PixelSize(width: 320, height: 180), frameRate: nil, bitRate: 1_000_000, audioBitRate: 128_000, destination: output, progress: noteExport())
        let actual = try await bandLuma(of: output)
        progress.note("書き出した動画を読んだ")
        for (actualLuma, expectedLuma) in zip(actual, expected) {
            #expect(abs(actualLuma - expectedLuma) < 0.03, "書き出した明るさ \(actual)、Appleの変換 \(expected)")
        }
    }
}

/// `release()`を呼ぶまで戻らない読み始め。応答しない音声の処理の代わりにする。
private final class HeldReadingStart: Sendable {
    private struct State {
        nonisolated(unsafe) var reader: AVAssetReader?
        var isReleased = false
    }

    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)

    /// 読み始めが呼ばれ、戻らずに止まっている。
    var isHeld: Bool { state.withLock { $0.reader != nil && !$0.isReleased } }

    var readerStatus: AVAssetReader.Status? { state.withLock { $0.reader?.status } }

    @Sendable func run(_ reader: AVAssetReader) -> Bool {
        nonisolated(unsafe) let reader = reader
        state.withLock { $0.reader = reader }
        gate.wait()
        return reader.startReading()
    }

    func release() {
        let isFirst = state.withLock { state in
            defer { state.isReleased = true }
            return !state.isReleased
        }
        if isFirst { gate.signal() }
    }
}

/// 別のスレッドから書く値。
private final class LockedValue<Value: Sendable>: Sendable {
    private let value: Mutex<Value>

    init(_ value: Value) {
        self.value = Mutex(value)
    }

    func get() -> Value { value.withLock { $0 } }
    func set(_ newValue: Value) { value.withLock { $0 = newValue } }
}
