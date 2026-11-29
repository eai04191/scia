import SciaCore
import UIKit

/// ビューアのページの中央に出す、読み込み中と見せられないことの表示（`MediaStatusView`）。
/// 読み込めないのは、通信の失敗やサーバーのファイルの欠けで起き、実物で出すのに手間がかかるため並べる。ビューアと同じく、画像の上に置く。
/// サムネイルから映像への切り替わりと、表示の出入りは動きなので、遅いサーバーを使った実物で見る。
enum MediaStatusCatalog {
    @MainActor
    static func states() -> [CatalogState] {
        [
            CatalogState(title: "読み込み中") { status(.loading) },
            CatalogState(title: "GIFを読み込めなかった") { status(.failed(PlayerPageController.failureText(of: .gifv))) },
            CatalogState(title: "動画を読み込めなかった") { status(.failed(PlayerPageController.failureText(of: .video))) },
            CatalogState(title: "画像を読み込めなかった") { status(.failed("画像を読み込めませんでした")) },
            CatalogState(title: "アプリで表示できない種類のファイル") { status(.failed("このファイルはアプリで表示できません")) },
            CatalogState(title: "自分のサーバーにないファイル（両方のサーバーの応答を待っている）") {
                status(.waiting, origin: (MediaViewerTexts.loadFromOrigin(nil), isWaiting: true, isEnabled: true))
            },
            CatalogState(title: "自分のサーバーにないファイル（元のサーバーが答えた）") {
                status(.waiting, origin: (MediaViewerTexts.loadFromOrigin(Self.videoHead), isWaiting: false, isEnabled: true))
            },
            CatalogState(title: "自分のサーバーにないファイル（自分のサーバーで読めず、元のサーバーから読める）") {
                status(.failed(MediaViewerTexts.notLoadedOnServer), origin: (MediaViewerTexts.loadFromOrigin(Self.videoHead), isWaiting: false, isEnabled: true))
            },
            CatalogState(title: "自分のサーバーにないファイル（どちらからも読めない）") {
                status(.failed(MediaViewerTexts.notLoadedOnServer), origin: (MediaViewerTexts.originLoadFailed, isWaiting: false, isEnabled: false))
            },
            CatalogState(title: "自分のサーバーにないファイル（設定オフで応答を待っている）") {
                status(.waiting)
            },
            CatalogState(title: "自分のサーバーにないファイル（文字を最大にしている）") {
                status(.failed(MediaViewerTexts.notLoadedOnServer), origin: (MediaViewerTexts.loadFromOrigin(Self.videoHead), isWaiting: false, isEnabled: true), contentSize: .accessibilityExtraExtraExtraLarge)
            },
            CatalogState(title: "投稿欄で選んだメディアを読み込めなかった（ブラウザで開くURLがない）") {
                status(.failed("画像を読み込めませんでした"), opens: false)
            },
            CatalogState(title: "読み込めなかった（文字を最大にしている）") {
                status(.failed(PlayerPageController.failureText(of: .video)), contentSize: .accessibilityExtraExtraExtraLarge)
            },
        ]
    }

    private static let videoHead = MediaFileHead(url: URL(filePath: "/"), kind: .video, byteCount: 180_000_000)

    @MainActor
    private static func status(_ state: MediaStatusView.State, opens: Bool = true, origin: (title: String, isWaiting: Bool, isEnabled: Bool)? = nil, contentSize: UIContentSizeCategory? = nil) -> UIView {
        let view = MediaStatusView()
        if opens {
            view.onOpen = {}
        }
        view.originButton = origin.map { MediaStatusView.OriginButton(title: $0.title, isWaiting: $0.isWaiting, isEnabled: $0.isEnabled) {} }
        // 自分のサーバーにないファイルのページと同じく、出しうる文言で大きさを固定する。応答の前後で大きさが変わらないことを並べて見る。
        if origin != nil || state == .waiting {
            let attachment = MediaAttachment(id: "catalog", type: .unknown("unknown"), url: nil, previewUrl: nil)
            view.reservedTexts = UnfetchedMediaState(attachment: attachment, asksOrigin: origin != nil).reservedTexts
        }
        view.setState(state, animated: false)
        if let contentSize {
            view.traitOverrides.preferredContentSizeCategory = contentSize
        }
        return CatalogBackdrop.image(view) { backdrop, view in
            [
                view.topAnchor.constraint(equalTo: backdrop.topAnchor),
                view.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                view.heightAnchor.constraint(equalToConstant: 240),
            ]
        }
    }
}
