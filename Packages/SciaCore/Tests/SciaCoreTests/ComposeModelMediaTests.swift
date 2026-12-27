import Foundation
import ImageIO
@_spi(FailureDisplay) @testable import SciaCore
import SciaTesting
import UniformTypeIdentifiers
import Testing

/// 投稿欄で選んだメディアのアップロードと、投稿の`media_ids[]`。
@Suite(.scratch)
@MainActor
struct ComposeModelMediaTests {
    private struct Failure: Error {}

    /// アップロードを保留しておき、テストから1件ずつ完了させる。
    @MainActor
    private final class FakeServer {
        var uploads: [MediaUpload] = []
        var waits: [String] = []
        private var pendingUploads: [(filename: String, continuation: CheckedContinuation<MediaAttachment, any Error>)] = []
        /// trueなら、アップロードを保留せずにすぐ完了させる。
        var completesImmediately = true
        var uploadResult: (MediaUpload) throws -> MediaAttachment = { upload in
            attachment(id: "m-\(upload.filename)", processed: true)
        }
        var waitResult: (String) throws -> MediaAttachment = { id in attachment(id: id, processed: true) }
        /// 処理できないと記録した画像の形式。
        var unprocessableImageTypes: [String] = []
        var descriptionUpdates: [(id: String, description: String)] = []
        var descriptionResult: (String, String) throws -> MediaAttachment = { id, description in
            attachment(id: id, processed: true, description: description)
        }
        /// trueなら、代替テキストの送信を保留しておき、テストから完了させる。
        var holdsDescriptionUpdates = false
        private var pendingDescriptionUpdates: [(id: String, description: String, continuation: CheckedContinuation<MediaAttachment, any Error>)] = []

        var service: ComposeMediaService {
            ComposeMediaService(
                upload: { [self] upload in
                    uploads.append(upload)
                    if completesImmediately { return try uploadResult(upload) }
                    return try await withCheckedThrowingContinuation { pendingUploads.append((upload.filename, $0)) }
                },
                waitUntilProcessed: { [self] id in
                    waits.append(id)
                    return try waitResult(id)
                },
                updateDescription: { [self] id, description in
                    descriptionUpdates.append((id, description))
                    if holdsDescriptionUpdates {
                        return try await withCheckedThrowingContinuation { pendingDescriptionUpdates.append((id, description, $0)) }
                    }
                    return try descriptionResult(id, description)
                },
                makeThumbnail: { _ in nil },
                unprocessableImageTypes: { [self] in Set(unprocessableImageTypes) },
                recordUnprocessableImageType: { [self] in unprocessableImageTypes.append($0) },
                preparation: { .keepsOriginal }
            )
        }

        func finishNextUpload(with result: Result<MediaAttachment, any Error>) {
            pendingUploads.removeFirst().continuation.resume(with: result)
        }

        /// 保留していたアップロードのうち、指定したファイル名のものを完了させる。2件を保留したときは到着順が決まっていないため、明示的に選ぶ。
        func finishUpload(named filename: String, with result: Result<MediaAttachment, any Error>) throws {
            let index = try #require(pendingUploads.firstIndex { $0.filename == filename }, "\(filename)のアップロードが止まっていません")
            pendingUploads.remove(at: index).continuation.resume(with: result)
        }

        var pendingCount: Int { pendingUploads.count }

        var pendingDescriptionCount: Int { pendingDescriptionUpdates.count }

        /// 保留していた代替テキストの送信を、送信した値で完了させる。
        func finishNextDescriptionUpdate() {
            let pending = pendingDescriptionUpdates.removeFirst()
            pending.continuation.resume(returning: attachment(id: pending.id, processed: true, description: pending.description))
        }

        /// 保留していた代替テキストの送信を失敗させる。
        func failNextDescriptionUpdate(with error: any Error) {
            pendingDescriptionUpdates.removeFirst().continuation.resume(throwing: error)
        }
    }

    private static func attachment(id: String, processed: Bool, description: String? = nil) -> MediaAttachment {
        MediaAttachment(id: id, type: .image, url: processed ? URL(string: "https://example.social/\(id).jpg") : nil, previewUrl: nil, description: description)
    }

    private func picked(_ id: String) throws -> PickedMedia {
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(id).jpg")
        // 送信前にサイズを読むため、読み込める画像にする。
        try writePhoto(width: 4, height: 3, to: url)
        return PickedMedia(assetIdentifier: id) { _ in LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }
    }

    /// ペーストしたメディア。`kind`は、上限を超えて追加しなかったときに通知する種類にだけ使う。
    private func pasted(_ name: String, kind: MediaAttachment.Kind = .image) throws -> PastedMedia {
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(name).jpg")
        try writePhoto(width: 4, height: 3, to: url)
        return PastedMedia(kind: kind) { LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }
    }

    private func makeModel(_ server: FakeServer, post: @escaping (StatusDraft) async throws -> Void = { _ in }) -> ComposeModel {
        let model = ComposeModel(tasks: TaskScope(), myAccountID: "1", media: server.service, post: post)
        model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        return model
    }

    /// 画像の再エンコードのような、別スレッドで時間のかかる処理が完了するまで待つ。
    private func settleSlowly(until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await waitUntil(condition, sourceLocation: sourceLocation)
    }

    /// 非同期のアップロードが進むまで待つ。
    private func settle(until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await waitUntil(condition, sourceLocation: sourceLocation)
    }

    private func isSettled(_ model: ComposeModel) -> Bool {
        model.attachments.allSatisfy { attachment in
            switch attachment.state {
            case .uploaded, .failed: true
            case .uploading, .processing: false
            }
        }
    }

    /// 塗りつぶした画像。`noise`がtrueなら、縮小時に容量が減るよう、4ピクセル四方ごとにランダムな色にする。
    private func image(width: Int, height: Int, noise: Bool = false) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if noise {
            for y in stride(from: 0, to: height, by: 4) {
                for x in stride(from: 0, to: width, by: 4) {
                    context.setFillColor(CGColor(red: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 1))
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
        return try #require(context.makeImage())
    }

    /// 写真をJPEGで書き出す。`noise`がtrueなら、縮小時に容量が減るよう、ピクセルごとにランダムな色にする。
    private func writePhoto(width: Int, height: Int, noise: Bool = false, to url: URL) throws {
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try image(width: width, height: height, noise: noise), [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// 対応形式として返しながらHEICを処理できないサーバーでは、同じ写真のJPEGで1回だけ再送し、その形式を記録する。
    @Test func resendsUnprocessableHEICAsJPEGOnce() async throws {
        let server = FakeServer()
        server.uploadResult = { upload in
            guard upload.mimeType != "image/heic" else {
                throw MediaUploadError.processingFailed(MastodonAPIError(statusCode: 500, message: "Error processing thumbnail for uploaded media"))
            }
            return Self.attachment(id: "m-\(upload.filename)", processed: true)
        }
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // ピッカーから読み込むたびに別のディレクトリへコピーするのと同じく、HEICとJPEGを別のディレクトリに置く。再送するときはHEICをディレクトリごと消すため。
        let jpegFolder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: jpegFolder, withIntermediateDirectories: true)
        let heic = folder.appending(path: "a.heic")
        let jpeg = jpegFolder.appending(path: "a.jpg")
        try writePhoto(width: 40, height: 30, to: heic)
        try writePhoto(width: 40, height: 30, to: jpeg)
        var avoided: [Set<String>] = []
        let picked = PickedMedia(assetIdentifier: "a") { avoiding in
            avoided.append(avoiding)
            return avoiding.contains("image/heic")
                ? LocalMediaFile(url: jpeg, mimeType: "image/jpeg", kind: .image)
                : LocalMediaFile(url: heic, mimeType: "image/heic", kind: .image)
        }
        let model = makeModel(server)

        model.applyPickerSelection([picked])
        try await settleSlowly { isSettled(model) }

        #expect(server.uploads.map(\.mimeType) == ["image/heic", "image/jpeg"])
        #expect(server.unprocessableImageTypes == ["image/heic"])
        #expect(avoided == [[], ["image/heic"]])
        #expect(model.attachmentStatus(of: try #require(model.attachments.first?.id)) == .ready)
    }

    /// 元のまま送る写真でも、撮影場所の位置情報は削除して送る。サーバーが削除するかはAPIで分からないため。
    @Test func removesLocationBeforeSending() async throws {
        let server = FakeServer()
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "located.jpg")
        let image = try image(width: 40, height: 30)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.68, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let model = makeModel(server)

        model.applyPickerSelection([PickedMedia(assetIdentifier: "a") { _ in LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }])
        try await settleSlowly { isSettled(model) }

        let upload = try #require(server.uploads.first)
        let source = try #require(CGImageSourceCreateWithData(upload.data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(upload.mimeType == "image/jpeg")
    }

    /// 位置情報のあるHEICは、位置情報だけを除いて送る。それを処理できないとして500が返ったら、再エンコードしたものではないので、ピッカーから同じ写真のJPEGを再取得して送る。
    @Test func resendsLocatedHEICAsJPEGFromPicker() async throws {
        let server = FakeServer()
        server.uploadResult = { upload in
            guard upload.mimeType != "image/heic" else {
                throw MediaUploadError.processingFailed(MastodonAPIError(statusCode: 500, message: "Error processing thumbnail for uploaded media"))
            }
            return Self.attachment(id: "m-\(upload.filename)", processed: true)
        }
        func folder() throws -> URL {
            let url = TestScratch.url("ComposeModelMediaTests")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let heic = try folder().appending(path: "a.heic")
        let jpeg = try folder().appending(path: "a.jpg")
        let image = try image(width: 40, height: 30)
        let destination = try #require(CGImageDestinationCreateWithURL(heic as CFURL, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.68, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        try writePhoto(width: 40, height: 30, to: jpeg)
        let picked = PickedMedia(assetIdentifier: "a") { avoiding in
            avoiding.contains("image/heic")
                ? LocalMediaFile(url: jpeg, mimeType: "image/jpeg", kind: .image)
                : LocalMediaFile(url: heic, mimeType: "image/heic", kind: .image)
        }
        let model = makeModel(server)

        model.applyPickerSelection([picked])
        try await settleSlowly { isSettled(model) }

        #expect(server.uploads.map(\.mimeType) == ["image/heic", "image/jpeg"])
        #expect(model.attachmentStatus(of: try #require(model.attachments.first?.id)) == .ready)
    }

    /// サーバーの容量上限を超える画像は、収まるまで縮小して送り、ユーザーが選んでいない変更なので通知する。
    @Test func shrinksImageToFitTheServerSizeLimitAndTells() async throws {
        let server = FakeServer()
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "large.jpg")
        try writePhoto(width: 800, height: 600, noise: true, to: url)
        let byteCount = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        let model = ComposeModel(tasks: TaskScope(), myAccountID: "1", media: server.service) { _ in }
        model.apply(
            configuration: InstanceConfiguration(
                maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 4,
                mediaDescriptionLimit: 1500, supportedMediaTypes: ["image/jpeg"],
                mediaLimits: MediaLimits(imageSizeLimit: byteCount / 2, imageMatrixLimit: nil, videoSizeLimit: nil, videoMatrixLimit: nil, videoFrameRateLimit: nil)
            ),
            defaultVisibility: .public,
            defaultSensitive: nil
        )
        var reduced: [MediaAttachment.Kind] = []
        model.onMediaReduced = { reduced.append($0) }

        model.applyPickerSelection([PickedMedia(assetIdentifier: "a") { _ in LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }])
        try await settleSlowly { isSettled(model) }

        let upload = try #require(server.uploads.first)
        #expect(upload.data.count <= byteCount / 2)
        #expect(upload.mimeType == "image/jpeg")
        #expect(reduced == [.image])
        let id = try #require(model.attachments.first?.id)
        #expect(model.localMedia[id]?.reduction?.fromSize == PixelSize(width: 800, height: 600))
    }

    /// 切り抜くと、送り終えた添付も、切り抜いた画像で代替テキストと一緒に再送し、投稿には新しいメディアを付ける。元のファイルは残す。
    @Test func croppingResendsCroppedImageWithDescription() async throws {
        let server = FakeServer()
        var uploadCount = 0
        server.uploadResult = { upload in
            uploadCount += 1
            return Self.attachment(id: "m\(uploadCount)", processed: true, description: upload.description)
        }
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "photo.jpg")
        try writePhoto(width: 400, height: 300, to: url)
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.applyPickerSelection([PickedMedia(assetIdentifier: "a") { _ in LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }])
        try await settleSlowly { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        model.setDescription("猫", of: id)
        try await settle { model.attachments.first?.isReady == true }
        #expect(model.canCrop(id))

        // 時計回りに90度回転して、回転後の上半分を残す。
        model.setCrop(ImageCrop(quarterTurns: 1, rect: CGRect(x: 0, y: 0, width: 1, height: 0.5)), preview: nil, of: id)
        #expect(model.attachmentStatus(of: id) == .uploading)
        #expect(!model.isMediaReady)
        try await settleSlowly { isSettled(model) }
        #expect(model.localMedia[id]?.file?.url == url)
        await model.submit()

        #expect(server.uploads.count == 2)
        let upload = try #require(server.uploads.last)
        #expect(upload.description == "猫")
        let source = try #require(CGImageSourceCreateWithData(upload.data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 300)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == 200)
        #expect(sent.first?.mediaIDs == ["m2"])
    }

    /// 同じ範囲を選び直しても再送しない。範囲を外すと、元のまま再送する。
    @Test func clearingCropResendsOriginal() async throws {
        let server = FakeServer()
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "photo.jpg")
        try writePhoto(width: 40, height: 30, to: url)
        let model = makeModel(server)
        model.applyPickerSelection([PickedMedia(assetIdentifier: "a") { _ in LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }])
        try await settleSlowly { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        let crop = ImageCrop(quarterTurns: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1))

        model.setCrop(crop, preview: nil, of: id)
        try await settleSlowly { isSettled(model) && server.uploads.count == 2 }
        model.setCrop(crop, preview: nil, of: id)
        model.setCrop(nil, preview: nil, of: id)
        try await settleSlowly { isSettled(model) && server.uploads.count == 3 }

        let sizes = try server.uploads.map { upload in
            let source = try #require(CGImageSourceCreateWithData(upload.data as CFData, nil))
            return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])[kCGImagePropertyPixelWidth] as? Int
        }
        #expect(sizes == [40, 20, 40])
    }

    /// 送信中に切り抜いたとき、キャンセルした前のアップロードに処理できない形式のエラーが届いても、JPEGで再送せず、元のファイルを消さない。
    /// 再送する経路は、ピッカーから再取得する前に元のファイルを消すため、キャンセル済みであることを確認せずに進むと、切り抜き直せなくなる。
    @Test func cancelledUploadDoesNotDeleteOriginalWhenCropping() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "photo.heic")
        try writePhoto(width: 40, height: 30, to: url)
        var loads = 0
        let model = makeModel(server)
        model.applyPickerSelection([PickedMedia(assetIdentifier: "a") { _ in
            loads += 1
            return LocalMediaFile(url: url, mimeType: "image/heic", kind: .image)
        }])
        try await settle { server.pendingCount == 1 }
        let id = try #require(model.attachments.first?.id)

        model.setCrop(ImageCrop(quarterTurns: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)), preview: nil, of: id)
        server.finishNextUpload(with: .failure(MediaUploadError.processingFailed(MastodonAPIError(statusCode: 500, message: "Error processing thumbnail for uploaded media"))))
        try await settleSlowly { server.pendingCount == 1 }

        #expect(loads == 1)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(model.canCrop(id))
    }

    /// 開き直して動かさずに完了したときのように、割合が丸め誤差でずれても、同じピクセル範囲を選んでいれば再送しない。
    @Test func cropSelectingSamePixelsDoesNotResend() async throws {
        let server = FakeServer()
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "photo.jpg")
        try writePhoto(width: 40, height: 30, to: url)
        let model = makeModel(server)
        model.applyPickerSelection([PickedMedia(assetIdentifier: "a") { _ in LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }])
        try await settleSlowly { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        model.setCrop(ImageCrop(quarterTurns: 0, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)), preview: nil, of: id)
        try await settleSlowly { isSettled(model) && server.uploads.count == 2 }

        model.setCrop(ImageCrop(quarterTurns: 0, rect: CGRect(x: 0.000_001, y: 0, width: 0.499_998, height: 0.999_999)), preview: nil, of: id)
        // 全体を選んだ範囲は、切り抜かないのと同じ。
        model.setCrop(nil, preview: nil, of: id)
        try await settleSlowly { isSettled(model) && server.uploads.count == 3 }
        model.setCrop(ImageCrop(quarterTurns: 0, rect: CGRect(x: 0.000_001, y: 0, width: 0.999_998, height: 1)), preview: nil, of: id)

        #expect(model.attachmentStatus(of: id) == .ready)
        #expect(server.uploads.count == 3)
    }

    /// 動画は切り抜かない。
    @Test func cannotCropVideo() async throws {
        let server = FakeServer()
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "clip.mov")
        try Data([0]).write(to: url)
        server.completesImmediately = false
        let model = makeModel(server)
        model.applyPickerSelection([PickedMedia(assetIdentifier: "v") { _ in LocalMediaFile(url: url, mimeType: "video/quicktime", kind: .video) }])
        try await settle { model.localMedia.values.first?.file != nil }
        #expect(!model.canCrop(try #require(model.attachments.first?.id)))
    }

    @Test func postsMediaIDsInPickerOrderWithEmptyText() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }

        model.applyPickerSelection([try picked("b"), try picked("a")])
        try await settle { isSettled(model) }
        await model.submit()

        #expect(sent.first?.mediaIDs == ["m-b.jpg", "m-a.jpg"])
        #expect(model.attachments.isEmpty)
    }

    /// 注意書きの欄を空のまま出して添付付きで送ると、注意書きなしで閲覧注意だけを付ける。欄を閉じれば付けない。
    @Test func emptySpoilerFieldMarksMediaSensitive() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.showsSpoiler = true
        #expect(!model.isSensitive)

        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        #expect(model.isSensitive)
        await model.submit()
        #expect(sent.last?.sensitive == true)
        #expect(sent.last?.spoilerText == "")

        model.applyPickerSelection([try picked("b")])
        try await settle { isSettled(model) }
        #expect(!model.isSensitive)
        await model.submit()
        #expect(sent.last?.sensitive == false)
    }

    /// 添付のメニューの閲覧注意の項目は、欄を閉じていれば付ける、空の欄なら外す、注意書きを書いていれば外せない。
    @Test func mediaSensitivityToggleFollowsSpoilerField() async throws {
        let model = makeModel(FakeServer())
        model.applyPickerSelection([try picked("a")])
        #expect(model.mediaSensitivityToggle == .mark)
        #expect(!model.isSensitive)

        model.showsSpoiler = true
        #expect(model.mediaSensitivityToggle == .unmark)
        #expect(model.isSensitive)

        model.spoilerText = "ネタバレ"
        #expect(model.mediaSensitivityToggle == .lockedBySpoiler)
        #expect(model.isSensitive)

        model.spoilerText = ""
        #expect(model.mediaSensitivityToggle == .unmark)
    }

    /// 添付のメニューから閲覧注意にすると、閉じた欄に残した注意書きは戻さず、空の欄を開く。外すと欄を閉じる。
    @Test func markingMediaSensitiveOpensEmptySpoiler() async throws {
        let model = makeModel(FakeServer())
        model.applyPickerSelection([try picked("a")])
        model.showsSpoiler = true
        model.spoilerText = "ネタバレ"
        model.showsSpoiler = false

        model.setMediaSensitive(true)
        #expect(model.showsSpoiler)
        #expect(model.spoilerText == "")
        #expect(model.mediaSensitivityToggle == .unmark)

        model.setMediaSensitive(false)
        #expect(!model.showsSpoiler)
        #expect(!model.isSensitive)
    }

    /// 既定で閲覧注意にする設定では、最初の添付を追加したときに注意書きの欄が開く。閉じたあとに追加しても、開き直さない。
    @Test func defaultSensitiveOpensSpoilerOnFirstAttachment() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        model.apply(configuration: nil, defaultVisibility: nil, defaultSensitive: true)
        #expect(!model.showsSpoiler)

        model.applyPickerSelection([try picked("a")])
        #expect(model.showsSpoiler)
        #expect(model.isSensitive)

        model.showsSpoiler = false
        model.applyPickerSelection([try picked("a"), try picked("b")])
        #expect(!model.showsSpoiler)
        #expect(!model.isSensitive)
    }

    /// ログアウトなどで投稿欄の所有者を閉じたら、読み込みやアップロード途中の添付もキャンセルし、要求したバックグラウンド実行時間を解放する。
    @Test func closingSessionCancelsUpload() async throws {
        let server = FakeServer()
        let background = BackgroundTimeRecorder()
        let session = TaskScope()
        let model = ComposeModel(tasks: session.child(), myAccountID: "1", media: server.service, backgroundTime: background.request) { _ in }
        model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        let photo = try picked("a")
        let loading = Gate()
        model.applyPickerSelection([
            PickedMedia(assetIdentifier: photo.assetIdentifier) { avoiding in
                try await loading.wait()
                return try await photo.load(avoiding)
            },
        ])
        try await settle { loading.waiterCount == 1 }
        #expect(background.requestedNames == ["upload attachment"])
        #expect(background.heldCount == 1)

        session.close()
        try await settle { session.runningCount == 0 }

        #expect(loading.waiterCount == 0)
        #expect(server.uploads.isEmpty)
        #expect(background.heldCount == 0)
    }

    /// 送信中の添付があっても投稿ボタンは有効だが、すべて完了するまでは送信待ちになる。
    @Test func mediaIsNotReadyUntilEveryUploadFinishes() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        let model = makeModel(server)
        model.text = "見て"

        // 2枚は別々に読み込んで送るので、サーバーに届く順は決まっていない。後ろの1枚が先に届いても、選んだ1枚目の完了を待つ。
        let first = try picked("a")
        let arrivesLate = Gate()
        model.applyPickerSelection([
            PickedMedia(assetIdentifier: first.assetIdentifier) { avoiding in
                try await arrivesLate.wait()
                return try await first.load(avoiding)
            },
            try picked("b"),
        ])
        try await settle { server.pendingCount == 1 }
        arrivesLate.open()
        try await settle { server.pendingCount == 2 }
        #expect(model.canPost)
        #expect(!model.isMediaReady)

        try server.finishUpload(named: "a.jpg", with: .success(Self.attachment(id: "1", processed: true)))
        try await settle { model.attachments.first?.serverID == "1" }
        #expect(!model.isMediaReady)

        try server.finishUpload(named: "b.jpg", with: .success(Self.attachment(id: "2", processed: true)))
        try await settle { isSettled(model) }
        #expect(model.isMediaReady)
    }

    /// アップロード中に投稿を選択したら、完了を待ってから、アップロード済みの添付で投稿する。
    @Test func postsAfterPendingUploadFinishes() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.text = "見て"
        model.applyPickerSelection([try picked("a")])
        try await settle { server.pendingCount == 1 }

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        #expect(model.isPosting)
        #expect(sent.isEmpty)

        server.finishNextUpload(with: .success(Self.attachment(id: "1", processed: true)))
        await posting.value

        #expect(sent.map(\.mediaIDs) == [["1"]])
        #expect(!model.isWaitingForMedia)
        #expect(!model.isPosting)
        #expect(model.attachments.isEmpty)
    }

    /// 代替テキストの送信中に投稿を選択したら、完了を待ってから投稿する。
    @Test func postsAfterPendingDescriptionReachesServer() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        server.holdsDescriptionUpdates = true
        model.setDescription("猫", of: id)
        try await settle { server.pendingDescriptionCount == 1 }

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        #expect(sent.isEmpty)

        server.finishNextDescriptionUpdate()
        await posting.value

        #expect(sent.map(\.mediaIDs) == [["m-a.jpg"]])
    }

    /// 待機中にアップロードが失敗したら、投稿せずにエラーを表示し、下書きを残す。
    @Test func failureWhileWaitingKeepsDraftWithoutPosting() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.text = "見て"
        model.applyPickerSelection([try picked("a")])
        try await settle { server.pendingCount == 1 }

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        server.finishNextUpload(with: .failure(Failure()))
        await posting.value

        #expect(sent.isEmpty)
        #expect(model.postError?.text == "メディアを送信できなかったため、投稿しませんでした。")
        #expect(model.text == "見て")
        #expect(model.attachments.first?.state == .failed(serverID: nil))
        #expect(!model.isPosting)
        #expect(!model.canPost)
    }

    /// 待機中に代替テキストの送信が失敗したときも、投稿せずにエラーを表示する。
    @Test func descriptionFailureWhileWaitingKeepsDraftWithoutPosting() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        server.holdsDescriptionUpdates = true
        model.setDescription("猫", of: id)
        try await settle { server.pendingDescriptionCount == 1 }

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        server.failNextDescriptionUpdate(with: MastodonAPIError(statusCode: 500, message: ""))
        await posting.value

        #expect(sent.isEmpty)
        #expect(model.postError?.text == "メディアを送信できなかったため、投稿しませんでした。")
        #expect(model.attachmentStatus(of: id) == .descriptionFailed)
    }

    /// 待機をキャンセルしたら、そのあと準備が完了しても投稿せず、編集できる状態に戻る。
    @Test func cancellingWaitKeepsDraftWithoutPosting() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.text = "見て"
        model.applyPickerSelection([try picked("a")])
        try await settle { server.pendingCount == 1 }

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        model.cancelWaitingForMedia()
        await posting.value
        #expect(!model.isPosting)
        #expect(model.postError == nil)

        server.finishNextUpload(with: .success(Self.attachment(id: "1", processed: true)))
        try await settle { isSettled(model) }

        #expect(sent.isEmpty)
        #expect(model.text == "見て")
        #expect(model.isMediaReady)
    }

    /// 待機中は、送信内容を選択時点のものに固定し、添付の削除、並べ替え、代替テキストの編集を受け付けない。
    @Test func attachmentsAreFixedWhileWaiting() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.applyPickerSelection([try picked("a"), try picked("b")])
        try await settle { server.pendingCount == 2 }
        let ids = model.attachments.map(\.id)

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        model.moveAttachment(ids[1], to: 0)
        model.setDescription("猫", of: ids[0])
        model.removeAttachment(ids[1], pickerIsOpen: false)
        #expect(!model.canCrop(ids[0]))
        #expect(model.attachments.map(\.id) == ids)

        try server.finishUpload(named: "a.jpg", with: .success(Self.attachment(id: "1", processed: true)))
        try server.finishUpload(named: "b.jpg", with: .success(Self.attachment(id: "2", processed: true)))
        await posting.value

        #expect(sent.map(\.mediaIDs) == [["1", "2"]])
        #expect(server.descriptionUpdates.isEmpty)
    }

    /// 待機中にピッカーで選び直したら、待機をキャンセルして編集できる状態に戻る。選択時点の添付と違うものを送らないため。
    @Test func pickerChangeWhileWaitingStopsWaiting() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.text = "見て"
        model.applyPickerSelection([try picked("a")])
        try await settle { server.pendingCount == 1 }

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        model.applyPickerSelection([])
        await posting.value

        #expect(sent.isEmpty)
        #expect(!model.isPosting)
        #expect(model.text == "見て")
        #expect(model.attachments.isEmpty)
    }

    /// 代替テキストを書き戻して再送する途中に選択したら、再送が済むまで待つ。
    /// 前の送信の応答を受け取った時点では、まだ書き戻した値を送っていないため。
    @Test func waitsForResentDescriptionAfterRevert() async throws {
        let server = FakeServer()
        server.uploadResult = { _ in Self.attachment(id: "1", processed: true, description: "猫") }
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.applyPickerSelection([try picked("a")])
        let id = try #require(model.attachments.first?.id)
        model.setDescription("猫", of: id)
        try await settle { model.attachments.first?.isReady == true }
        server.holdsDescriptionUpdates = true
        model.setDescription("黒猫", of: id)
        try await settle { server.pendingDescriptionCount == 1 }
        model.setDescription("猫", of: id)

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        server.finishNextDescriptionUpdate()
        try await settle { server.pendingDescriptionCount == 1 }
        #expect(sent.isEmpty)
        #expect(model.isWaitingForMedia)

        server.finishNextDescriptionUpdate()
        await posting.value
        #expect(sent.map(\.mediaIDs) == [["1"]])
    }

    /// 予約日時は投稿直前にも検証する。待機中に現在時刻から5分以内になったら、予約せずにエラーを表示する。
    @Test func scheduleThatBecameTooSoonWhileWaitingIsNotSent() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        model.now = { now }
        model.calendar = Calendar(identifier: .gregorian)
        model.addSchedule()
        let scheduledAt = try #require(model.scheduledAt)
        model.applyPickerSelection([try picked("a")])
        try await settle { server.pendingCount == 1 }

        let posting = Task { await model.submit() }
        try await settle { model.isWaitingForMedia }
        now = scheduledAt.addingTimeInterval(-60)
        server.finishNextUpload(with: .success(Self.attachment(id: "1", processed: true)))
        await posting.value

        #expect(sent.isEmpty)
        #expect(model.postError?.text == "予約の日時は今から5分より後にしてください。")
    }

    /// 待機中にセッションを閉じたら、投稿せずに待機を中止する。
    @Test func closingSessionStopsWaiting() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        let session = TaskScope()
        var sent: [StatusDraft] = []
        let model = ComposeModel(tasks: session.child(), myAccountID: "1", media: server.service) { sent.append($0) }
        model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        model.applyPickerSelection([try picked("a")])
        try await settle { server.pendingCount == 1 }

        model.tasks.run(.action) { await model.submit() }
        try await settle { model.isWaitingForMedia }
        session.close()
        try await settle { !model.isPosting }
        // 保留しておいたアップロードはキャンセルされても完了しないため、ここで返して、投稿しないまま終わることを確認する。
        server.finishNextUpload(with: .success(Self.attachment(id: "1", processed: true)))
        try await settle { session.runningCount == 0 }

        #expect(sent.isEmpty)
        #expect(!model.isWaitingForMedia)
    }

    /// 動画や大きな画像は、受け付けられた後にサーバーでの変換を待つ。
    @Test func waitsForProcessingWhenURLIsMissing() async throws {
        let server = FakeServer()
        server.uploadResult = { _ in Self.attachment(id: "v1", processed: false) }
        let model = makeModel(server)

        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }

        #expect(server.waits == ["v1"])
        #expect(model.attachments.first?.isReady == true)
    }

    /// ピッカーで選んだ1秒の動画。
    private func pickedVideo(_ id: String, withAudio: Bool) async throws -> PickedMedia {
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(id).mov")
        try await TestVideo.write(width: 64, height: 36, withAudio: withAudio, to: url)
        return PickedMedia(assetIdentifier: id) { _ in LocalMediaFile(url: url, mimeType: "video/quicktime", kind: .video) }
    }

    /// 送った動画に音声があるか。
    private func hasAudio(_ upload: MediaUpload) async throws -> Bool {
        let url = TestScratch.url("ComposeModelMediaTests", pathExtension: "mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try upload.data.write(to: url)
        return try #require(await VideoReencoder.info(of: url)).hasAudio
    }

    /// 音声のある動画をGIFとして送るよう切り替えると、送り終えたあとでも、音声を除いて再送し、再送した添付を投稿に付ける。
    /// 戻すと、また音声付きで再送する。
    @Test func switchingVideoToGIFResendsWithoutAudio() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.applyPickerSelection([try await pickedVideo("a", withAudio: true)])
        try await settleSlowly { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        #expect(model.localMedia[id]?.hasAudio == true)
        #expect(model.localMedia[id]?.displayKind == .video)
        #expect(try await hasAudio(try #require(server.uploads.last)))

        model.setRemovesAudio(true, of: id)
        #expect(model.attachmentStatus(of: id) == .uploading)
        #expect(model.localMedia[id]?.displayKind == .gifv)
        try await settleSlowly { isSettled(model) && server.uploads.count == 2 }
        #expect(try await !hasAudio(try #require(server.uploads.last)))
        await model.submit()
        #expect(sent.last?.mediaIDs == ["m-audio-1-a.mov"])

        model.applyPickerSelection([try await pickedVideo("b", withAudio: true)])
        try await settleSlowly { isSettled(model) && server.uploads.count == 3 }
        let second = try #require(model.attachments.first?.id)
        model.setRemovesAudio(true, of: second)
        try await settleSlowly { isSettled(model) && server.uploads.count == 4 }
        model.setRemovesAudio(false, of: second)
        try await settleSlowly { isSettled(model) && server.uploads.count == 5 }
        #expect(try await hasAudio(try #require(server.uploads.last)))
        #expect(model.localMedia[second]?.displayKind == .video)
    }

    /// 送信完了前に続けて切り替えても、キャンセルした前の書き出しと競合せずに、最後に選んだほうで送信する。
    @Test func switchingRepeatedlySendsTheLastChoice() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        model.applyPickerSelection([try await pickedVideo("a", withAudio: true)])
        try await settleSlowly { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        model.setRemovesAudio(true, of: id)
        model.setRemovesAudio(false, of: id)
        model.setRemovesAudio(true, of: id)
        try await settleSlowly { isSettled(model) && model.localMedia[id]?.sending != nil }

        #expect(model.attachmentStatus(of: id) == .ready)
        let upload = try #require(server.uploads.last)
        #expect(upload.filename == "audio-3-a.mov")
        #expect(try await !hasAudio(upload))
    }

    /// 音声のない動画は、もとからGIFとして扱われるので、切り替えても再送しない。
    @Test func videoWithoutAudioIsNotResent() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        model.applyPickerSelection([try await pickedVideo("a", withAudio: false)])
        try await settleSlowly { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        model.setRemovesAudio(true, of: id)

        #expect(model.localMedia[id]?.hasAudio == false)
        #expect(model.localMedia[id]?.removesAudio == false)
        #expect(model.attachmentStatus(of: id) == .ready)
        #expect(server.uploads.count == 1)
    }

    @Test func deselectingInPickerRemovesAttachmentAndFile() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        let a = try picked("a")
        let b = try picked("b")

        model.applyPickerSelection([a, b])
        try await settle { isSettled(model) }
        let file = try #require(model.attachments.first.flatMap { model.localMedia[$0.id]?.file })
        model.applyPickerSelection([b])

        #expect(model.attachedAssetIdentifiers == ["b"])
        #expect(!FileManager.default.fileExists(atPath: file.url.path()))
    }

    /// 投稿欄で外したものは、ピッカーが選んだままの選択を再送してきても足し直さない。
    @Test func removedAttachmentIsNotReAddedByOpenPicker() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        let a = try picked("a")

        model.applyPickerSelection([a])
        try await settle { isSettled(model) }
        try model.removeAttachment(#require(model.attachments.first).id, pickerIsOpen: true)
        model.applyPickerSelection([a, try picked("b")])

        #expect(model.attachedAssetIdentifiers == ["b"])
    }

    /// ペーストしたメディアは、ピッカーで選んだものの後ろに足して送る。ピッカーの選択には入れない。
    @Test func pastedMediaIsAppendedAndUploaded() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }

        model.applyPickerSelection([try picked("a")])
        model.addPastedMedia([try pasted("p")])
        try await settle { isSettled(model) }
        await model.submit()

        #expect(sent.first?.mediaIDs == ["m-a.jpg", "m-p.jpg"])
    }

    /// 引用すると添付を外す。Mastodonが一緒に付けられないため。
    @Test func quotingRemovesAttachments() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        model.addPastedMedia([try pasted("p")])
        #expect(model.hasQuoteConflicts)

        model.setQuoteTarget(Status(id: "10", createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil), content: "", spoilerText: "", url: nil))

        #expect(model.attachments.isEmpty)
        #expect(!model.hasQuoteConflicts)
        #expect(!model.canPasteMedia)
    }

    /// ピッカーの選択が変わっても、ペーストしたメディアは外さない。ペーストした分だけ、ピッカーで選べる枚数を減らす。
    @Test func pastedMediaStaysWhenPickerSelectionChanges() async throws {
        let server = FakeServer()
        let model = makeModel(server)

        model.addPastedMedia([try pasted("p")])
        #expect(model.pickerSelectionLimit == 3)
        model.applyPickerSelection([try picked("a")])
        model.applyPickerSelection([])
        try await settle { isSettled(model) }

        #expect(model.attachments.count == 1)
        #expect(model.attachedAssetIdentifiers.isEmpty)
        #expect(model.pickerSelectionLimit == 3)
    }

    @Test func pastedMediaCanBeRemoved() async throws {
        let server = FakeServer()
        let model = makeModel(server)

        model.addPastedMedia([try pasted("p")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        let file = try #require(model.localMedia[id]?.file)
        model.removeAttachment(id, pickerIsOpen: false)

        #expect(model.attachments.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.url.path()))
    }

    /// ペーストしたものは足す前から読み込んでいるので、アップロードが始まる前に外しても、読み込んだファイルを消す。
    @Test func removingPastedMediaBeforeUploadStartsDiscardsIt() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        var discarded = false
        var media = try pasted("p")
        media.discard = { discarded = true }

        model.addPastedMedia([media])
        model.removeAttachment(try #require(model.attachments.first?.id), pickerIsOpen: false)

        #expect(model.attachments.isEmpty)
        #expect(discarded)
    }

    /// 上限を超えた分は追加せず、読み込んだファイルを削除して、追加しなかったメディアの種類を通知する。
    @Test func pastingBeyondTheLimitAddsWhatFitsAndTellsTheRest() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        var skipped: [[MediaAttachment.Kind]] = []
        model.onPastedMediaSkipped = { skipped.append($0) }
        var discarded: [String] = []
        func discardable(_ name: String, kind: MediaAttachment.Kind = .image) throws -> PastedMedia {
            var media = try pasted(name, kind: kind)
            media.discard = { discarded.append(name) }
            return media
        }

        model.applyPickerSelection([try picked("a"), try picked("b"), try picked("c")])
        let addedCount = model.addPastedMedia([try discardable("p"), try discardable("q", kind: .video), try discardable("r")])
        #expect(addedCount == 1)
        try await settle { isSettled(model) }

        #expect(model.attachments.count == 4)
        #expect(server.uploads.map(\.filename).sorted() == ["a.jpg", "b.jpg", "c.jpg", "p.jpg"])
        #expect(skipped == [[.video, .image]])
        #expect(discarded == ["q", "r"])
    }

    /// ピッカーは上限まで埋まると開けないが、ペーストは受け付けて、入りきらない分を通知する。サーバーの上限を読み込むまではどちらもできない。
    @Test func pasteIsAvailableEvenWhenAttachmentsAreFull() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        #expect(!model.canPasteMedia)
        model.apply(
            configuration: InstanceConfiguration(
                maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 1,
                mediaDescriptionLimit: 1500, supportedMediaTypes: ["image/jpeg"], mediaLimits: .unknown
            ),
            defaultVisibility: .public,
            defaultSensitive: nil
        )

        model.addPastedMedia([try pasted("p")])

        #expect(!model.canAttachMedia)
        #expect(model.canPasteMedia)
    }

    /// ペーストしたHEICを処理できないと500が返ったら、クリップボードから再度読み込まず、コピーしたファイルからJPEGを作って再送する。
    @Test func resendsPastedHEICAsJPEGWithoutReloading() async throws {
        let server = FakeServer()
        server.uploadResult = { upload in
            guard upload.mimeType != "image/heic" else {
                throw MediaUploadError.processingFailed(MastodonAPIError(statusCode: 500, message: "Error processing thumbnail for uploaded media"))
            }
            return Self.attachment(id: "m-\(upload.filename)", processed: true)
        }
        let folder = TestScratch.url("ComposeModelMediaTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let heic = folder.appending(path: "p.heic")
        let image = try image(width: 40, height: 30)
        let destination = try #require(CGImageDestinationCreateWithURL(heic as CFURL, UTType.heic.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        var loads = 0
        let pasted = PastedMedia(kind: .image) {
            loads += 1
            return LocalMediaFile(url: heic, mimeType: "image/heic", kind: .image)
        }
        let model = makeModel(server)
        var reduced: [MediaAttachment.Kind] = []
        model.onMediaReduced = { reduced.append($0) }

        model.addPastedMedia([pasted])
        try await settleSlowly { isSettled(model) }

        #expect(server.uploads.map(\.mimeType) == ["image/heic", "image/jpeg"])
        #expect(loads == 1)
        // 大きさを変えずに形式だけを変えたので、`onMediaReduced`を呼ばない。
        #expect(reduced.isEmpty)
        #expect(model.attachmentStatus(of: try #require(model.attachments.first?.id)) == .ready)
    }

    @Test func failedUploadKeepsReasonAndCanBeRetried() async throws {
        let server = FakeServer()
        server.uploadResult = { _ in throw MediaUploadError.rejected(MastodonAPIError(statusCode: 422, message: "")) }
        let model = makeModel(server)
        model.text = "見て"

        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        #expect(model.attachments.first?.state == .failed(serverID: nil))
        #expect(model.localMedia[id]?.failure != nil)
        #expect(!model.canPost)

        server.uploadResult = { _ in Self.attachment(id: "1", processed: true) }
        model.retryAttachment(id)
        try await settle { isSettled(model) && model.attachments.first?.serverID == "1" }

        #expect(server.uploads.count == 2)
        #expect(model.localMedia[id]?.failure == nil)
        #expect(model.canPost)
    }

    /// サーバーが変換に失敗したら、同じ添付ファイルを待ち直しても終わらないので、再試行では再送する。
    @Test func retryAfterProcessingFailureUploadsAgain() async throws {
        let server = FakeServer()
        server.uploadResult = { _ in Self.attachment(id: "v1", processed: false) }
        server.waitResult = { _ in throw MediaUploadError.processingFailed(MastodonAPIError(statusCode: 422, message: "Error processing", serverMessage: "Error processing")) }
        let model = makeModel(server)

        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        server.uploadResult = { _ in Self.attachment(id: "v2", processed: true) }
        model.retryAttachment(id)
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.uploads.count == 2)
        #expect(server.waits == ["v1"])
    }

    /// 変換を待つ間の問い合わせが失敗しても、ファイルはサーバーに届いているので、再試行では再送せずに同じ添付ファイルの変換を待ち直す。
    @Test func retryAfterFailedProcessingCheckWaitsForSameMediaWithoutUploadingAgain() async throws {
        let server = FakeServer()
        server.uploadResult = { _ in Self.attachment(id: "v1", processed: false) }
        server.waitResult = { _ in throw URLError(.networkConnectionLost) }
        let model = makeModel(server)

        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)
        #expect(model.attachments.first?.state == .failed(serverID: "v1"))

        server.waitResult = { id in Self.attachment(id: id, processed: true) }
        model.retryAttachment(id)
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.uploads.count == 1, "サーバーに届いているファイルを再送信しました")
        #expect(server.waits == ["v1", "v1"])
        #expect(model.attachments.first?.serverID == "v1")
        #expect(model.localMedia[id]?.failure == nil)
    }

    /// 待ち直そうとした添付ファイルがサーバーにもうなければ、ファイルを再送する。
    @Test func retryUploadsAgainWhenServerNoLongerHasTheMedia() async throws {
        let server = FakeServer()
        server.uploadResult = { _ in Self.attachment(id: "v1", processed: false) }
        server.waitResult = { _ in throw URLError(.networkConnectionLost) }
        let model = makeModel(server)

        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        server.waitResult = { _ in throw MastodonAPIError(statusCode: 404, message: "Record not found") }
        server.uploadResult = { _ in Self.attachment(id: "v2", processed: true) }
        model.retryAttachment(id)
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.uploads.count == 2)
        #expect(server.waits == ["v1", "v1"])
        #expect(model.attachments.first?.serverID == "v2")
    }

    /// 投稿を待つ間にピッカーで外したものは、投稿に失敗した後の下書きからも外れている。
    @Test func selectionChangedWhilePostingIsKept() async throws {
        let server = FakeServer()
        var release: CheckedContinuation<Void, Never>?
        let model = makeModel(server) { _ in
            await withCheckedContinuation { release = $0 }
            throw Failure()
        }
        let a = try picked("a")
        let b = try picked("b")
        model.applyPickerSelection([a, b])
        try await settle { isSettled(model) }

        let posting = Task { await model.submit() }
        try await settle { release != nil }
        model.applyPickerSelection([b])
        release?.resume()
        await posting.value

        #expect(model.attachedAssetIdentifiers == ["b"])
    }

    /// 投稿に失敗しても添付は残し、同じ添付のまま再送すると同じIdempotency-Keyを使う。
    @Test func failedPostKeepsAttachmentsAndKey() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { draft in
            sent.append(draft)
            throw Failure()
        }

        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        await model.submit()
        await model.submit()
        model.applyPickerSelection([try picked("a"), try picked("b")])
        try await settle { isSettled(model) }
        await model.submit()

        #expect(model.attachments.count == 2)
        #expect(sent.count == 3)
        #expect(sent[0].idempotencyKey == sent[1].idempotencyKey)
        #expect(sent[1].idempotencyKey != sent[2].idempotencyKey)
        #expect(sent[2].mediaIDs == ["m-a.jpg", "m-b.jpg"])
    }

    /// アップロードの前に書いた代替テキストは、アップロードと一緒に送る。
    @Test func descriptionWrittenBeforeUploadIsSentWithUpload() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        let model = makeModel(server)
        model.applyPickerSelection([try picked("a")])
        let id = try #require(model.attachments.first?.id)
        model.setDescription("猫", of: id)
        try await settle { server.pendingCount == 1 }
        server.finishNextUpload(with: .success(Self.attachment(id: "1", processed: true, description: "猫")))
        try await settle { isSettled(model) }

        #expect(server.uploads.first?.description == "猫")
        #expect(server.descriptionUpdates.isEmpty)
        #expect(model.attachments.first?.isReady == true)
    }

    /// アップロードの途中に書いた代替テキストは、済んでから送る。済むまで投稿できない。
    @Test func descriptionWrittenDuringUploadIsSentAfterUpload() async throws {
        let server = FakeServer()
        server.completesImmediately = false
        let model = makeModel(server)
        model.applyPickerSelection([try picked("a")])
        try await settle { server.pendingCount == 1 }
        let id = try #require(model.attachments.first?.id)

        model.setDescription("猫", of: id)
        server.finishNextUpload(with: .success(Self.attachment(id: "1", processed: true)))
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.uploads.first?.description == "")
        #expect(server.descriptionUpdates.map(\.description) == ["猫"])
        #expect(model.canPost)
    }

    @Test func descriptionWrittenAfterUploadIsSentAndKeepsMediaPendingUntilDone() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        model.setDescription("猫", of: id)
        #expect(!model.isMediaReady)
        #expect(model.attachmentStatus(of: id) == .sendingDescription)
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.descriptionUpdates.map(\.id) == ["m-a.jpg"])
        #expect(model.attachmentStatus(of: id) == .ready)
        #expect(model.isMediaReady)
    }

    /// 代替テキストを送れなかったら理由を残し、再試行で再送する。ファイルは再送しない。
    @Test func failedDescriptionUpdateCanBeRetried() async throws {
        let server = FakeServer()
        server.descriptionResult = { _, _ in throw MastodonAPIError(statusCode: 500, message: "") }
        let model = makeModel(server)
        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        model.setDescription("猫", of: id)
        try await settle { model.attachmentStatus(of: id) == .descriptionFailed }
        #expect(model.localMedia[id]?.descriptionFailure != nil)
        #expect(!model.canPost)

        server.descriptionResult = { id, description in Self.attachment(id: id, processed: true, description: description) }
        model.retryAttachment(id)
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.uploads.count == 1)
        #expect(server.descriptionUpdates.count == 2)
        #expect(model.localMedia[id]?.descriptionFailure == nil)
    }

    /// 送っている間に書き直したら、送り終えてから書き直した値を送る。
    @Test func descriptionChangedWhileSendingIsSentAgain() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        model.setDescription("猫", of: id)
        model.setDescription("黒猫", of: id)
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.descriptionUpdates.last?.description == "黒猫")
        #expect(model.attachments.first?.description == "黒猫")
    }

    /// 送っている間に元の値へ書き戻しても、送り終えるまでは待たずに送れない。送り終えたら、書き戻した値を再送する。
    @Test func descriptionRevertedWhileSendingKeepsMediaPendingUntilResent() async throws {
        let server = FakeServer()
        server.uploadResult = { _ in Self.attachment(id: "1", processed: true, description: "猫") }
        let model = makeModel(server)
        model.applyPickerSelection([try picked("a")])
        let id = try #require(model.attachments.first?.id)
        model.setDescription("猫", of: id)
        try await settle { model.attachments.first?.isReady == true }
        server.holdsDescriptionUpdates = true

        model.setDescription("黒猫", of: id)
        try await settle { server.pendingDescriptionCount == 1 }
        model.setDescription("猫", of: id)

        #expect(model.attachmentStatus(of: id) == .sendingDescription)
        #expect(!model.isMediaReady)

        server.finishNextDescriptionUpdate()
        try await settle { server.pendingDescriptionCount == 1 }
        server.finishNextDescriptionUpdate()
        try await settle { model.attachmentStatus(of: id) == .ready }

        #expect(server.descriptionUpdates.map(\.description) == ["黒猫", "猫"])
        #expect(model.isMediaReady)
    }

    /// サーバーが代替テキストを整えて返しても、書き直していなければ、返った値で済んだとみなして送り続けない。
    @Test func normalizedDescriptionFromServerIsAccepted() async throws {
        let server = FakeServer()
        server.descriptionResult = { id, description in
            Self.attachment(id: id, processed: true, description: description.trimmingCharacters(in: .whitespaces))
        }
        let model = makeModel(server)
        model.applyPickerSelection([try picked("a")])
        try await settle { isSettled(model) }
        let id = try #require(model.attachments.first?.id)

        model.setDescription("猫 ", of: id)
        try await settle { model.attachments.first?.isReady == true }

        #expect(server.descriptionUpdates.count == 1)
        #expect(model.attachments.first?.description == "猫")
    }

    /// 並べ替えた順で投稿する。
    @Test func movedAttachmentsArePostedInNewOrder() async throws {
        let server = FakeServer()
        var sent: [StatusDraft] = []
        let model = makeModel(server) { sent.append($0) }
        model.applyPickerSelection([try picked("a"), try picked("b"), try picked("c")])
        try await settle { isSettled(model) }

        try model.moveAttachment(#require(model.attachments.last).id, to: 0)
        try model.moveAttachment(#require(model.attachments.last).id, to: 1)
        await model.submit()

        #expect(sent.first?.mediaIDs == ["m-c.jpg", "m-b.jpg", "m-a.jpg"])
    }

    /// 並べ替えた後にピッカーで足したものは後ろに付き、並べ替えた順は保たれる。
    @Test func pickerSelectionKeepsMovedOrder() async throws {
        let server = FakeServer()
        let model = makeModel(server)
        let a = try picked("a")
        let b = try picked("b")
        model.applyPickerSelection([a, b])
        try model.moveAttachment(#require(model.attachments.last).id, to: 0)

        model.applyPickerSelection([a, b, try picked("c")])

        #expect(model.attachedAssetIdentifiers == ["b", "a", "c"])
    }

    /// 枚数の上限を読み込めるまでは、メディアを選択できない。読み込めなかったときも、既定の4枚にはフォールバックしない。
    @Test func pickerUsesServerAttachmentLimit() throws {
        let model = ComposeModel(tasks: TaskScope(), myAccountID: "1") { _ in }
        #expect(!model.canAttachMedia)
        model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        #expect(!model.canAttachMedia)

        model.apply(configuration: InstanceConfiguration(maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 16, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown), defaultVisibility: nil, defaultSensitive: nil)

        #expect(model.canAttachMedia)
        #expect(model.maxMediaAttachments == 16)
    }
}
