public import Foundation

/// ビューアで出すチップの中身。カタログでも同じ文言を並べるため、ビューアの外に置く。
extension Notice {
    /// 写真に保存したこと。数秒で消える。
    public static let savedToPhotos = Notice(id: "media.saved", kind: .success, title: String(localized: "写真に保存しました", bundle: .module))

    /// 投稿欄から開いたビューアの、アップロードや代替テキストの送信の状態。済んでいればnil。
    /// 失敗したときだけ選択でき、選択すると理由と、再試行か削除を出す。
    /// - Parameter status: 投稿欄から開いていなければnil。
    /// - Parameter progress: 送信中の進捗。
    /// - Parameter reduction: サーバーの上限に合わせて縮小したときの前と後。済んでいれば、縮小したことと理由を出す。
    public static func draftStatus(
        _ status: ComposeAttachmentStatus?,
        progress: Double? = nil,
        reduction: MediaReduction? = nil,
        showFailure: @escaping @MainActor () -> Void
    ) -> Notice? {
        let failureAction = Action.disclosure(hint: String(localized: "理由と、再試行か削除を選べます。", bundle: .module), handler: showFailure)
        guard let status else { return nil }
        guard let title = status.title else { return reduction.map(mediaReducedDetail) }
        return switch status {
        case .ready: nil
        case .exporting, .uploading: Notice(id: "media.draft", kind: .progress, title: title, value: progress.flatMap(percentText(of:)), valueIsProgress: true)
        case .processing, .sendingDescription: Notice(id: "media.draft", kind: .progress, title: title)
        case .failed, .descriptionFailed: Notice(id: "media.draft", kind: .failure, title: title, action: failureAction)
        }
    }

    /// ビューアで、サーバーの上限に合わせて縮小した添付を開いたときに出す理由。サイズを変えたらサイズの、品質だけを下げたら容量の前と後を出す。
    public static func mediaReducedDetail(_ reduction: MediaReduction) -> Notice {
        // ビューアの幅に収まるよう、「サーバーの」を省き、矢印の前後に空白を入れない。投稿欄で添付したときのチップで、サーバーの上限のためと伝えている。
        let change = reduction.fromSize != reduction.toSize
            ? "\(reduction.fromSize)→\(reduction.toSize)"
            : "\(byteText(reduction.fromByteCount))→\(byteText(reduction.toByteCount))"
        return Notice(id: "media.draft", kind: .info, title: String(localized: "上限に合わせて縮小", bundle: .module), value: change)
    }

    /// 投稿欄で添付を、サーバーの上限に合わせて縮小した。使う人が選んでいない画質の変化なので、数秒で消えるチップで知らせる。
    public static func mediaReduced(_ kind: MediaAttachment.Kind) -> Notice {
        Notice(id: "compose.mediaReduced", kind: .info, title: kind == .video ? String(localized: "動画をサーバーの上限に合わせて縮小しました", bundle: .module) : String(localized: "画像をサーバーの上限に合わせて縮小しました", bundle: .module))
    }

    /// 投稿欄にペーストしたメディアのうち、添付の上限を超えて足さなかったもの。足した分は列に見えるので、足さなかった分だけを知らせる。
    public static func pastedMediaSkipped(_ kinds: [MediaAttachment.Kind]) -> Notice {
        let title = kinds.allSatisfy { $0 == .image }
            ? String(localized: "上限を超えたため、画像\(kinds.count)件を添付しませんでした", bundle: .module)
            : String(localized: "上限を超えたため、メディア\(kinds.count)件を添付しませんでした", bundle: .module)
        return Notice(id: "compose.pastedMediaSkipped", kind: .info, title: title)
    }

    /// 共有されたメディアのうち、共有拡張が受け取れなかったもの（iCloudから取得できなかった動画など）。受け取れた分は投稿欄の列に見えるので、欠けた分だけを知らせる。
    /// 受け取れなかったものは種類が分からないので「メディア」と書く。共有した直後に出るので、チップの幅に収まるよう「共有された」を省く。
    public static func sharedMediaUnreadable(count: Int) -> Notice {
        Notice(id: "compose.sharedMediaUnreadable", kind: .info, title: String(localized: "メディア\(count)件を受け取れませんでした", bundle: .module))
    }

    private static func byteText(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    public static let downloadIDPrefix = "media.download."

    /// `url`をダウンロード中のチップのid。
    public static func downloadID(of url: URL) -> String {
        downloadIDPrefix + url.absoluteString
    }

    /// 共有や保存のためにダウンロード中。選択すると中止するかの確認を出す。全体のサイズが分かるまでは`fraction`が0のため、割合を出さない。
    /// - Parameter onStop: nilなら無効。ダウンロードを終えて保存している間など、中止できないとき。
    public static func download(of url: URL, fraction: Double, onStop: (@MainActor () -> Void)?) -> Notice {
        Notice(
            id: downloadID(of: url),
            kind: .progress,
            title: String(localized: "ダウンロード中", bundle: .module),
            value: percentText(of: fraction),
            action: onStop.map { .disclosure(hint: String(localized: "ダウンロードを中止するか選べます。", bundle: .module), handler: $0) } ?? .none,
            valueIsProgress: true
        )
    }

    /// 進捗の割合。全体のサイズが分かるまでは0のため、nilにして出さない。
    public static func percentText(of fraction: Double) -> String? {
        let percent = Int((fraction * 100).rounded(.down))
        return percent > 0 ? "\(percent)%" : nil
    }

    /// ダウンロード中のものを、個別の進捗は出さずに件数で出す。ビューアでいま見ている添付ファイルのものがないときと、ビューアを閉じたあとに2件以上あるとき。
    public static func downloads(count: Int, action: Action) -> Notice {
        Notice(id: "media.downloads", kind: .progress, title: String(localized: "ダウンロード中", bundle: .module), value: String(localized: "\(count)件", bundle: .module), action: action)
    }

    /// ビューアを閉じたか、ダウンロードの途中でキャッシュを消したため、共有を中止した。数秒で消える。
    public static let shareStopped = Notice(id: "media.shareStopped", kind: .info, title: String(localized: "共有を中止しました", bundle: .module))

    /// 共有や保存の失敗。数秒で消え、選択すると理由が出る。
    public static func transferFailure(title: String, showReason: @escaping @MainActor () -> Void) -> Notice {
        Notice(id: "media.transferFailure", kind: .failure, title: title, action: .disclosure(hint: String(localized: "理由を見られます。", bundle: .module), handler: showReason))
    }

    public static func currentTransferFailureTitle(_ failure: MediaTransfers.Failure) -> String {
        switch failure {
        case .download: String(localized: "ダウンロードできませんでした", bundle: .module, comment: "ビューアでいま見ている添付ファイルの、共有や保存の失敗の文言。何の失敗かは見ているもので分かるため、何ができなかったかだけを言う。")
        case .save: String(localized: "写真に保存できませんでした", bundle: .module, comment: "ビューアでいま見ている添付ファイルの、共有や保存の失敗の文言。何の失敗かは見ているもので分かるため、何ができなかったかだけを言う。")
        }
    }

    public static func transferFailureTitle(of kind: MediaAttachment.Kind, purpose: MediaTransfers.Purpose) -> String {
        let name = switch kind {
        case .image: String(localized: "画像", bundle: .module)
        case .video: String(localized: "動画", bundle: .module)
        case .gifv: "GIF"
        case .audio: String(localized: "音声", bundle: .module)
        case .unknown: String(localized: "ファイル", bundle: .module)
        }
        return switch purpose {
        case .save: String(localized: "\(name)を保存できませんでした", bundle: .module, comment: "いま見ていない添付ファイルと、ビューアを閉じたあとの、共有や保存の失敗の文言。どれの失敗か分かるよう、種類で示す。動画などの投稿は添付ファイルが1つのため、何枚目かより種類のほうが分かりやすい。")
        case .share: String(localized: "\(name)を共有できませんでした", bundle: .module, comment: "いま見ていない添付ファイルと、ビューアを閉じたあとの、共有や保存の失敗の文言。どれの失敗か分かるよう、種類で示す。動画などの投稿は添付ファイルが1つのため、何枚目かより種類のほうが分かりやすい。")
        }
    }
}
