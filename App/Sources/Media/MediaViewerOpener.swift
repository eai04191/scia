import os
import SciaCore
import UIKit

/// Macでは別のウィンドウで、iPhoneでは同じウィンドウの全画面に重ねて開く。
@MainActor
struct MediaViewerOpener {
    let store: MediaImageStore<UIImage>
    let tuning: TuningStore
    let transfers: MediaTransferCenter?
    /// アプリ全体のアプリ内通知。Macのビューアのウィンドウにもチップの列を重ねる。
    let notices: NoticeCenter?

    /// - Parameters:
    ///   - subject: 添付ファイルの投稿。共有や保存の失敗を「最近の失敗」に残すときに添える。プロフィールの画像ならnil。
    ///   - presenter: ビューアを重ねる画面。手前に重ねている画面（アプリ内のSafariのシートなど）があれば、その上に重ねる。
    ///   - sourceTile: 開閉の起点にするビューを返す。見つからなければnilを返し、画像を動かさずに薄くして開閉する。
    ///   - onDismiss: 同じウィンドウで開いたビューアを閉じ終えたときに呼ぶ。Macの別のウィンドウでは呼ばない。
    ///   - originServer: 添付ファイルの付いた投稿の投稿者のハンドルのサーバー。自分のサーバーにない添付ファイルを元のサーバーから読むときに名前を出す。
    ///   - openURL: メニューの開く項目で、ファイルのURLを開く。ビューアを閉じ終えてから呼ぶ。nilなら開く項目を出さない。
    ///     既定値を置かないのは、ビューアを開く画面が渡し忘れて、開く項目の出ないビューアを黙って作らないため。
    func open(
        _ attachments: [MediaAttachment],
        at index: Int,
        subject: OperationStatus.Subject?,
        from presenter: UIViewController,
        sourceTile: @escaping @MainActor (MediaAttachment.ID) -> (any MediaViewerSource)?,
        onDismiss: @escaping @MainActor () -> Void = {},
        openURL: (@MainActor (URL, LinkBrowser) -> Void)?,
        originServer: String? = nil
    ) {
        UserAction.openViewer(count: attachments.count, index: index).record()
        SciaLog.logger(category: "media").info("open viewer count=\(attachments.count, privacy: .public) index=\(index, privacy: .public)")
        let timing = MediaViewerController.Timing(tuning: tuning)
        let dragToDismiss = TuningCatalog.dragToDismiss(in: tuning)
        if MediaWindow.isAvailable {
            let request = MediaWindow.Request(
                attachments: attachments,
                startIndex: index,
                store: store,
                dragToDismiss: dragToDismiss,
                timing: timing,
                transfers: transfers,
                notices: notices,
                subject: subject,
                originServer: originServer,
                openURL: openURL,
                settings: presenter.traitCollection.appSettings
            )
            MediaWindow.open(request, from: presenter.view.window?.windowScene)
            return
        }
        presenter.withFrontmostPresented { [store, transfers] front in
            MediaViewerController.present(
                attachments: attachments,
                startIndex: index,
                store: store,
                dragToDismiss: dragToDismiss,
                timing: timing,
                from: front,
                transfers: transfers,
                subject: subject,
                sourceTile: sourceTile,
                onDismiss: onDismiss,
                openURL: openURL,
                originServer: originServer
            )
        }
    }
}
