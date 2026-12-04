import Foundation
import Testing
@testable import SciaCore

struct MediaPreparationTests {
    private let mastodonLimits = MediaLimits(
        imageSizeLimit: 16_777_216,
        imageMatrixLimit: 33_177_600,
        videoSizeLimit: 103_809_024,
        videoMatrixLimit: 8_294_400,
        videoFrameRateLimit: 120
    )
    private let supported = ["image/jpeg", "image/png", "image/gif", "image/heic", "video/mp4"]
    private let quality = VideoPlan.Quality(bitRate1080p: 8_000_000, minimumBitRate1080p: 1_000_000, sizeLimitMargin: 0.95, audioBitRate: 128_000)

    private func imagePlan(
        _ width: Int, _ height: Int,
        bytes: Int = 3_000_000,
        mimeType: String = "image/heic",
        setting: ImageUploadSize = .long4096,
        limits: MediaLimits? = nil,
        supported: [String]?? = nil,
        unprocessable: Set<String> = [],
        writable: Set<String> = ["image/jpeg", "image/png", "image/heic", "image/avif"],
        hasAlpha: Bool = false
    ) throws -> ImagePlan? {
        try ImagePlan.make(
            size: PixelSize(width: width, height: height),
            byteCount: bytes,
            mimeType: mimeType,
            setting: setting,
            limits: limits ?? mastodonLimits,
            supportedMIMETypes: supported ?? self.supported,
            unprocessableMIMETypes: unprocessable,
            writableMIMETypes: writable,
            hasAlpha: hasAlpha
        )
    }

    // MARK: - 画像

    /// iPhoneの標準的な写真（12MP）は長辺4096pxに収まるため、再エンコードせずそのまま送信する。
    @Test func sendsTypicalPhotoAsIs() throws {
        #expect(try imagePlan(4032, 3024) == nil)
    }

    /// 「元のサイズ」を選択していてサーバー上限にも収まる場合は、大きい写真もそのまま送信する。
    @Test func originalSettingKeepsLargePhoto() throws {
        #expect(try imagePlan(5712, 4284, setting: .original) == nil)
    }

    /// 「元のサイズ」を選択していても、サーバーの画素数上限（33MP）を超える48MPの写真はリサイズする。
    @Test func originalSettingStillFitsTheMatrixLimit() throws {
        let plan = try #require(try imagePlan(8064, 6048, setting: .original))
        #expect(plan.size.pixels <= 33_177_600)
        #expect(plan.sizeBySetting == PixelSize(width: 8064, height: 6048))
    }

    /// 48MPの写真はアスペクト比を保って長辺4096pxに縮小し、サーバーが対応するHEIC形式で再エンコードする。
    @Test func shrinksLargePhotoToTheChosenLongSide() throws {
        let plan = try #require(try imagePlan(8064, 6048))
        #expect(plan.size == PixelSize(width: 4096, height: 3072))
        #expect(plan.sizeBySetting == plan.size)
        #expect(plan.mimeType == "image/heic")
    }

    /// サーバーの画素数上限によって、設定サイズよりさらに小さくリサイズされることがある。
    @Test func fitsTheServerMatrixLimit() throws {
        var limits = mastodonLimits
        limits.imageMatrixLimit = 4_000_000
        let plan = try #require(try imagePlan(4032, 3024, limits: limits))
        #expect(plan.size.pixels <= 4_000_000)
        #expect(plan.sizeBySetting == PixelSize(width: 4032, height: 3024))
    }

    /// 解像度は上限内でもファイルサイズだけが超過する場合は再エンコードする。
    @Test func reencodesWhenOnlyTheByteCountExceeds() throws {
        let plan = try #require(try imagePlan(4032, 3024, bytes: 20_000_000))
        #expect(plan.exceedsSizeLimit)
        #expect(plan.size == PixelSize(width: 4032, height: 3024))
    }

    /// 上限値を返さないサーバーでは、推測でリサイズしない。
    @Test func unknownLimitsDoNotShrink() throws {
        #expect(try imagePlan(4032, 3024, bytes: 50_000_000, setting: .original, limits: .unknown) == nil)
    }

    @Test func keepsPNGAsPNG() throws {
        let plan = try #require(try imagePlan(6000, 3000, mimeType: "image/png"))
        #expect(plan.mimeType == "image/png")
    }

    /// サーバーが処理できない形式と判明したHEICは使わず、JPEGで再エンコードする。
    @Test func avoidsUnprocessableHEIC() throws {
        let plan = try #require(try imagePlan(8064, 6048, unprocessable: ["image/heic"]))
        #expect(plan.mimeType == "image/jpeg")
    }

    /// サーバーが処理できないと判明した形式は、サイズが上限内でも同じ解像度のJPEGで再エンコードする。
    /// ペーストされた画像はピッカーのように別形式（JPEG）で再取得できないため。
    @Test func reencodesUnprocessableFormatEvenWhenItFits() throws {
        let plan = try #require(try imagePlan(4032, 3024, unprocessable: ["image/heic"]))
        #expect(plan.mimeType == "image/jpeg")
        #expect(plan.size == PixelSize(width: 4032, height: 3024))
        #expect(plan.sizeBySetting == plan.size)
    }

    /// サーバーの対応形式リストにない形式は、サイズが上限内でも同じ解像度のJPEGで再エンコードする。
    /// HEIC非対応のサーバー（mstdn.maud.io）では、そのまま送信したHEICが422エラーで拒否されたため。
    @Test func reencodesFormatTheServerDoesNotList() throws {
        let plan = try #require(try imagePlan(4032, 3024, supported: ["image/jpeg", "image/png", "image/gif", "image/webp"]))
        #expect(plan.mimeType == "image/jpeg")
        #expect(plan.size == PixelSize(width: 4032, height: 3024))
        #expect(plan.sizeBySetting == plan.size)
    }

    /// 対応形式リストを返さないサーバーでは、受け付け可否が不明なため元のまま送信する。
    @Test func sendsAsIsWhenTheServerDoesNotListFormats() throws {
        #expect(try imagePlan(4032, 3024, supported: .some(nil)) == nil)
    }

    /// HEICもJPEGも対応形式にない場合は、AVIFで再エンコードする。
    @Test func fallsBackToAVIF() throws {
        let plan = try #require(try imagePlan(4032, 3024, supported: ["image/png", "image/avif", "image/webp"]))
        #expect(plan.mimeType == "image/avif")
    }

    /// 端末が書き出せない形式は選択しない。AVIFを書き出せない場合はPNGで再エンコードする。
    @Test func skipsFormatsTheDeviceCannotWrite() throws {
        let plan = try #require(try imagePlan(4032, 3024, supported: ["image/png", "image/avif"], writable: ["image/jpeg", "image/png"]))
        #expect(plan.mimeType == "image/png")
    }

    /// 透過情報を含むHEICは、HEIC非対応や処理不可のサーバーに送る場合でもJPEGにせずPNGで再エンコードする。
    @Test func keepsTransparencyWhenHEICIsUnavailable() throws {
        let unprocessable = try #require(try imagePlan(4032, 3024, unprocessable: ["image/heic", "image/heif", "image/avif"], hasAlpha: true))
        #expect(unprocessable.mimeType == "image/png")
        let unlisted = try #require(try imagePlan(4032, 3024, supported: ["image/jpeg", "image/png"], hasAlpha: true))
        #expect(unlisted.mimeType == "image/png")
    }

    /// 透過情報を含む画像は、サーバーがJPEGしか受け付けない場合、透過を破棄して送信せずエラーにする。
    @Test func refusesToDropTransparency() throws {
        #expect(throws: MediaReencodingError.noSupportedFormat) {
            try imagePlan(1000, 1000, mimeType: "image/png", supported: ["image/jpeg"], hasAlpha: true)
        }
    }

    /// 元画像がPNGでも、サーバーがPNGに対応していなければ、対応している形式で再エンコードする。
    @Test func reencodesPNGTheServerDoesNotList() throws {
        let plan = try #require(try imagePlan(1000, 1000, mimeType: "image/png", supported: ["image/jpeg"]))
        #expect(plan.mimeType == "image/jpeg")
    }

    /// サーバーが受け付け可能かつ端末が書き出し可能な形式がなければ、送信前にエラーを返す。
    @Test func failsWhenNoFormatCanBeSent() {
        #expect(throws: MediaReencodingError.noSupportedFormat) {
            try imagePlan(4032, 3024, supported: ["image/webp", "image/gif"])
        }
    }

    /// アニメーションを保持したままリサイズできないため、GIFは再エンコードしない。
    @Test func leavesGIFAlone() throws {
        #expect(try imagePlan(8000, 8000, mimeType: "image/gif") == nil)
    }

    // MARK: - 動画

    private func videoPlan(
        _ width: Int, _ height: Int,
        duration: Double = 30,
        frameRate: Double = 30,
        bytes: Int = 50_000_000,
        setting: VideoUploadSize = .p1080,
        limits: MediaLimits? = nil,
        hasAudio: Bool = true
    ) -> VideoPlan {
        VideoPlan.make(
            size: PixelSize(width: width, height: height),
            duration: duration,
            frameRate: frameRate,
            hasAudio: hasAudio,
            byteCount: bytes,
            setting: setting,
            limits: limits ?? mastodonLimits,
            quality: quality
        )
    }

    /// iPhoneの標準撮影設定（1080p）の動画は、そのまま送信する。
    @Test func sendsTypical1080pVideoAsIs() {
        #expect(videoPlan(1920, 1080) == .original)
        #expect(videoPlan(1080, 1920) == .original)
    }

    /// 4K動画は短辺1080pxにリサイズし、設定どおりのビットレートで書き出す。ユーザー設定による縮小のため、`reducedByServer`はfalseにする。
    @Test func shrinks4KVideoToTheChosenSize() {
        #expect(videoPlan(3840, 2160, bytes: 90_000_000) == .export(size: PixelSize(width: 1920, height: 1080), frameRate: nil, bitRate: 8_000_000, reducedByServer: false))
    }

    /// サイズ上限を超える長い動画は、再生時間から上限に収まるビットレートへ下げ、サーバー制約による縮小フラグ（`reducedByServer`）を立てる。
    @Test func lowersBitRateToFitTheSizeLimit() throws {
        guard case .export(let size, _, let bitRate, let reduced) = videoPlan(1920, 1080, duration: 300, bytes: 300_000_000) else {
            Issue.record("書き出すはず")
            return
        }
        #expect(size == PixelSize(width: 1920, height: 1080))
        #expect(bitRate < 8_000_000)
        #expect(bitRate >= 1_000_000)
        #expect(reduced)
        // 音声の分と余裕を見込んで、上限に収まる。
        #expect(Double(bitRate + 128_000) * 300 / 8 <= 103_809_024)
    }

    /// ビットレートが下限を割るほど長ければ、解像度を下げる。
    @Test func lowersResolutionWhenBitRateWouldBeTooLow() throws {
        guard case .export(let size, _, let bitRate, let reduced) = videoPlan(1920, 1080, duration: 1200, bytes: 1_000_000_000) else {
            Issue.record("書き出すはず")
            return
        }
        #expect(size.shortSide < 1080)
        #expect(bitRate >= quality.minimumBitRate(for: size))
        #expect(reduced)
    }

    /// 解像度を下げても実用的なビットレートを確保できないほど長い動画は、書き出さず`.tooLong`エラーにする。
    @Test func refusesVideoTooLongToFit() {
        #expect(videoPlan(1920, 1080, duration: 3 * 3600, bytes: 5_000_000_000) == .tooLong)
    }

    /// 「元のサイズ」を選択していても、ファイルサイズ上限を超える場合は元の解像度のままビットレートを下げて収める。
    @Test func originalSettingStillFitsTheSizeLimit() throws {
        guard case .export(let size, _, _, let reduced) = videoPlan(1920, 1080, duration: 300, bytes: 300_000_000, setting: .original) else {
            Issue.record("書き出すはず")
            return
        }
        #expect(size == PixelSize(width: 1920, height: 1080))
        #expect(reduced)
    }

    /// 音声トラックのない動画は、音声ビットレート分を差し引かずに映像へ容量を割り当てる。
    @Test func silentVideoUsesTheWholeBudgetForVideo() {
        var limits = mastodonLimits
        limits.videoSizeLimit = 5_000_000
        guard case .export(let size, _, let bitRate, _) = videoPlan(1920, 1080, duration: 180, bytes: 50_000_000, limits: limits, hasAudio: false) else {
            Issue.record("書き出すはず")
            return
        }
        // 5MBを180秒に配ると約211kbpsで、短辺360の下限（約111kbps）より高いので収まる。
        #expect(bitRate > 200_000)
        #expect(size.shortSide >= 360)
    }

    /// 0.75倍ずつの縮小ステップで短辺360pxをまたいだ場合でも、短辺360pxで収まるなら失敗させず360pxで書き出す。
    @Test func triesTheMinimumShortSideBeforeGivingUp() {
        var limits = mastodonLimits
        limits.videoSizeLimit = 7_000_000
        guard case .export(let size, _, _, _) = videoPlan(1920, 1080, duration: 180, bytes: 50_000_000, limits: limits) else {
            Issue.record("短辺360なら収まるはず")
            return
        }
        #expect(size.shortSide == 360)
    }

    @Test func capsTheFrameRate() {
        var limits = mastodonLimits
        limits.videoFrameRateLimit = 60
        #expect(videoPlan(1920, 1080, frameRate: 120, limits: limits) == .export(size: PixelSize(width: 1920, height: 1080), frameRate: 60, bitRate: 8_000_000, reducedByServer: true))
    }

    /// H.264は幅と高さが偶数でないと書き出せない。
    @Test func keepsVideoSidesEven() {
        guard case .export(let size, _, _, _) = videoPlan(3841, 2161, bytes: 90_000_000) else {
            Issue.record("書き出すはず")
            return
        }
        #expect(size.width.isMultiple(of: 2))
        #expect(size.height.isMultiple(of: 2))
    }
}
