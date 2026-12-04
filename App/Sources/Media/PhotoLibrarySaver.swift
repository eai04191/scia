import Foundation
import Photos
import SciaCore
import UniformTypeIdentifiers

/// 画像や動画を写真に保存する。テストで写真ライブラリに触れずに保存の結果を確かめられるよう、差し替えられるようにする。
struct PhotoLibrarySaver: Sendable {
    /// 元のファイルを、形式を変えずに写真ライブラリへ追加する。許可されていなければ`NotAuthorized`を投げる。
    let save: @MainActor @Sendable (URL) async throws -> Void

    /// 写真への追加が許可されていない。
    struct NotAuthorized: Error {}

    /// 写真ライブラリに保存できない形式のファイル。
    struct UnsupportedFile: Error {}

    /// 写真への追加だけの許可を求めて保存する。UIImageから保存すると形式がJPEGなどに変わるため、ファイルをそのまま追加する。
    static let photoLibrary = PhotoLibrarySaver { file in
        try await addToPhotoLibrary(file)
    }

    /// 保存できなかった理由を、使う人に見せる形にする。システムの説明文は出さず、種類ごとに決めた文言にする。
    /// 許可がないときは設定を開く案内が要るため、呼ぶ側で別に扱う。
    static func failurePresentation(of error: any Error) -> ErrorPresentation {
        if error is UnsupportedFile {
            return ErrorPresentation(message: MediaViewerTexts.PhotoLibrary.unsupportedFile, code: nil)
        }
        if let error = error as? PHPhotosError {
            let message = switch error.code {
            case .notEnoughSpace: MediaViewerTexts.PhotoLibrary.notEnoughSpace
            case .invalidResource: MediaViewerTexts.PhotoLibrary.unsupportedFile
            case .accessRestricted, .accessUserDenied: MediaViewerTexts.PhotoLibrary.notAuthorized
            default: MediaViewerTexts.PhotoLibrary.failure
            }
            return ErrorPresentation(message: message, code: "PHPhotosError \(error.code.rawValue)")
        }
        let nsError = error as NSError
        return ErrorPresentation(message: MediaViewerTexts.PhotoLibrary.failure, code: "\(nsError.domain) \(nsError.code)")
    }

    /// ファイルを写真ライブラリに追加する際のリソース種別。拡張子から判定する。GIFの添付ファイルは実体がmp4のため、動画として扱う。
    static func resourceType(of file: URL) -> PHAssetResourceType? {
        guard let type = UTType(filenameExtension: file.pathExtension) else { return nil }
        if type.conforms(to: .image) { return .photo }
        if type.conforms(to: .movie) { return .video }
        return nil
    }

    /// PHPhotoLibraryは変更用クロージャを独自のキューで実行する。`@MainActor`内で定義するとクロージャも`@MainActor`隔離となり、
    /// 実行時のアクター隔離チェックでクラッシュするため、`nonisolated`で定義する。
    private nonisolated static func addToPhotoLibrary(_ file: URL) async throws {
        guard let resourceType = resourceType(of: file) else { throw UnsupportedFile() }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw NotAuthorized() }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: resourceType, fileURL: file, options: nil)
        }
    }
}
