public import Foundation
import UniformTypeIdentifiers

/// 添付ファイルのビューアと、その中の代替テキスト、動画の操作、共有や保存の確認に出す文言。
/// チップの文言は`Notice`（MediaNotices.swift）にある。
public enum MediaViewerTexts {
    public static let windowTitle = String(localized: "\(AppName.display) メディア", bundle: .module, comment: "Macのウィンドウのタイトル。AeroSpaceなどがタイムラインのウィンドウと見分けるために使う。")
    public static let close = String(localized: "閉じる", bundle: .module, comment: "閉じるキーコマンドの名前。")
    public static let moreActions = String(localized: "その他の操作", bundle: .module, comment: "右上のメニューのボタンの読み上げ。")
    public static let editAltText = String(localized: "代替テキストを編集", bundle: .module)
    public static let selectTextInImage = String(localized: "画像の文字を選択", bundle: .module)
    public static let playbackSpeed = String(localized: "再生速度", bundle: .module)
    public static let loop = String(localized: "ループ再生", bundle: .module)
    public static let openInBrowser = String(localized: "ブラウザで開く", bundle: .module)
    public static let imageLoadFailure = String(localized: "画像を読み込めませんでした", bundle: .module)
    public static let unsupportedFile = String(localized: "このファイルは\(AppName.display)で表示できません", bundle: .module)

    public static func unsupportedFile(mimeType: String?) -> String {
        guard let mimeType else { return unsupportedFile }
        if let fileExtension = UTType(mimeType: mimeType)?.preferredFilenameExtension {
            return String(localized: "\(fileExtension.uppercased())ファイルは\(AppName.display)で表示できません", bundle: .module, comment: "表示できない種類のファイル。`Content-Type`から拡張子が引ければ「PDFファイル」、引けなければMIMEタイプを添える（docs/unfetched-media.md）。")
        }
        return String(localized: "このファイル（\(mimeType)）は\(AppName.display)で表示できません", bundle: .module, comment: "表示できない種類のファイル。`Content-Type`から拡張子が引ければ「PDFファイル」、引けなければMIMEタイプを添える（docs/unfetched-media.md）。")
    }

    public static func notLoaded(from server: String) -> String {
        String(localized: "\(server)から読み込めませんでした", bundle: .module, comment: "自分のサーバーにない添付ファイルを、`server`から読めなかった。")
    }

    public static let notLoaded = String(localized: "読み込めませんでした", bundle: .module, comment: "自分のサーバーの`url`がなく、どこから読めなかったかを言えないとき。")

    public static func notLoaded(from ownServer: String, or originServer: String) -> String {
        String(localized: "\(ownServer)と\(originServer)のどちらからも読み込めませんでした", bundle: .module)
    }

    public static func load(from server: String) -> String {
        String(localized: "\(server)から読み込む", bundle: .module)
    }

    /// 元のサーバーから読み込むボタンのサブタイトル。種類と大きさ。
    public static func fileDetails(_ head: MediaFileHead, locale: Locale = .autoupdatingCurrent) -> String {
        let size = head.byteCount.map { $0.formatted(.byteCount(style: .file).locale(locale)) } ?? String(localized: "サイズ不明", bundle: .module)
        return [head.kind.displayName, size].joinedAsAttributes
    }

    public static func playbackFailure(of kind: MediaAttachment.Kind) -> String {
        switch kind {
        case .gifv:
            String(localized: "GIFを読み込めませんでした", bundle: .module, comment: "動画、GIF、音声を読み込めなかったときの文。画像の「画像を読み込めませんでした」と揃え、種類の名前で言う。")
        case .audio:
            String(localized: "音声を読み込めませんでした", bundle: .module, comment: "動画、GIF、音声を読み込めなかったときの文。画像の「画像を読み込めませんでした」と揃え、種類の名前で言う。")
        case .video, .image, .unknown:
            String(localized: "動画を読み込めませんでした", bundle: .module, comment: "動画、GIF、音声を読み込めなかったときの文。画像の「画像を読み込めませんでした」と揃え、種類の名前で言う。")
        }
    }

    /// 画面の下に出す代替テキストと、代替テキストの入力欄。
    public enum AltText {
        public static let title = String(localized: "代替テキスト", bundle: .module)
        public static let placeholder = String(localized: "代替テキストを追加", bundle: .module, comment: "書ける説明が空のときに出す文言と、入力欄のプレースホルダ。")
        public static let doneEditing = String(localized: "代替テキストを書き終える", bundle: .module)
        public static let editHint = String(localized: "代替テキストを編集します。", bundle: .module)
        public static let showFullTextHint = String(localized: "全文を表示します。", bundle: .module)
        public static let translate = String(localized: "翻訳", bundle: .module)

        public static func remainingCharacters(_ remaining: Int) -> String {
            String(localized: "残り\(remaining)文字", bundle: .module, comment: "残りの文字数の読み上げ。")
        }
    }

    /// 動画の再生の操作の読み上げ。
    public enum Video {
        public static func playButton(isPlaying: Bool) -> String {
            isPlaying ? String(localized: "一時停止", bundle: .module) : String(localized: "再生", bundle: .module)
        }

        public static func muteButton(isMuted: Bool) -> String {
            isMuted ? String(localized: "消音を解除", bundle: .module) : String(localized: "消音", bundle: .module)
        }

        public static let skipBackward = String(localized: "10秒戻る", bundle: .module)
        public static let skipForward = String(localized: "10秒進む", bundle: .module)
        public static let position = String(localized: "再生位置", bundle: .module)
        public static let doubleSpeed = String(localized: "2倍速", bundle: .module, comment: "長押しで2倍速にしている間に出す文言と、その読み上げ。")
    }

    /// 共有や保存のためにダウンロード中の処理に対するチップと確認アラートの文言。
    public enum Transfer {
        public static let downloading = String(localized: "ダウンロード中", bundle: .module)
        public static let showAllHint = String(localized: "操作の状況を開きます。", bundle: .module, comment: "ダウンロード中のチップを選択すると、操作の状況を開くときの読み上げのヒント。")
        public static let stopHint = String(localized: "ダウンロードを中止するか選べます。", bundle: .module, comment: "ダウンロード中のチップを選択すると、中止の確認を出すときの読み上げのヒント。")
        public static let stopConfirmationTitle = String(localized: "ダウンロードを中止しますか？", bundle: .module)
        public static let stop = String(localized: "中止", bundle: .module)
        public static let `continue` = String(localized: "続ける", bundle: .module)
    }

    /// 写真に保存できなかったときの文言。
    public enum PhotoLibrary {
        public static let notAuthorizedTitle = String(localized: "写真に保存できません", bundle: .module)
        public static let notAuthorizedMessage = String(localized: "写真への追加が許可されていません。設定で\(AppName.display)に写真の追加を許可してください。", bundle: .module)
        public static let openSettings = String(localized: "設定を開く", bundle: .module)
        public static let cancel = String(localized: "キャンセル", bundle: .module)
        public static let unsupportedFile = String(localized: "写真に追加できない形式のファイルです。", bundle: .module)
        public static let notEnoughSpace = String(localized: "ストレージの空き容量が足りません。", bundle: .module)
        public static let notAuthorized = String(localized: "写真への追加が許可されていません。", bundle: .module)
        public static let failure = String(localized: "写真に追加できませんでした。", bundle: .module)
    }
}
