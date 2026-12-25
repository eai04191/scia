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
            CatalogState(title: "音声を読み込めなかった") { status(.failed(PlayerPageController.failureText(of: .audio))) },
            CatalogState(title: "動画を読み込めず、操作コントロールを出している") { failedWithControls() },
            CatalogState(title: "動画を読み込めず、操作コントロールを出している（文字を最大にしている）") {
                failedWithControls(contentSize: .accessibilityExtraExtraExtraLarge)
            },
            CatalogState(title: "画像を読み込めなかった") { status(.failed(MediaViewerTexts.imageLoadFailure)) },
            CatalogState(title: "アプリで表示できない種類のファイル") { status(.failed(MediaViewerTexts.unsupportedFile)) },
            CatalogState(title: "自分のサーバーにないファイル（自分のサーバーで表示できない種類）") { unfetched(own: .undisplayable(mimeType: "application/pdf")) },
            CatalogState(title: "自分のサーバーにないファイル（種類の名前が分からない）") { unfetched(own: .undisplayable(mimeType: "application/octet-stream")) },
            CatalogState(title: "自分のサーバーにないファイル（元のサーバーのファイルが上限を超える）") { unfetched(own: .unreachable, origin: .displayable(Self.largeVideo)) },
            CatalogState(title: "自分のサーバーにないファイル（元のサーバーが大きさを返さない）") { unfetched(own: .unreachable, origin: .displayable(Self.unknownSizeImage)) },
            CatalogState(title: "自分のサーバーにないファイル（どちらからも読めない）") { unfetched(own: .unreachable, origin: .unreachable) },
            CatalogState(title: "自分のサーバーにないファイル（設定オフで、自分のサーバーで読めない）") { unfetched(asksOrigin: false, own: .unreachable) },
            CatalogState(title: "自分のサーバーにないファイル（ボタンを選択して応答を待っている）") { unfetched(asksOrigin: false, own: .unreachable, selects: true) },
            CatalogState(title: "自分のサーバーにないファイル（文字を最大にしている）") {
                unfetched(own: .unreachable, origin: .displayable(Self.largeVideo), contentSize: .accessibilityExtraExtraExtraLarge)
            },
            CatalogState(title: "投稿欄で選んだメディアを読み込めなかった（ブラウザで開くURLがない）") {
                status(.failed(MediaViewerTexts.imageLoadFailure), opens: false)
            },
            CatalogState(title: "読み込めなかった（文字を最大にしている）") {
                status(.failed(PlayerPageController.failureText(of: .video)), contentSize: .accessibilityExtraExtraExtraLarge)
            },
        ]
    }

    /// ビューアと同じ重なりで、読み込めなかったことの表示に操作コントロールを重ねる。中央のボタンが出ないことと、下のコントロールが表示と重ならないことを見る。
    @MainActor
    private static func failedWithControls(contentSize: UIContentSizeCategory? = nil) -> UIView {
        let status = MediaStatusView()
        status.onOpen = {}
        status.setState(.failed(PlayerPageController.failureText(of: .video)), animated: false)
        let controls = VideoControlsView()
        controls.setUnplayable(true, animated: false)
        controls.overrideUserInterfaceStyle = .dark
        let page = UIView()
        for view in [status, controls] {
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            page.addSubview(view)
        }
        if let contentSize {
            page.traitOverrides.preferredContentSizeCategory = contentSize
        }
        return CatalogBackdrop.image(page) { backdrop, page in
            [
                page.topAnchor.constraint(equalTo: backdrop.topAnchor),
                page.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
                page.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                page.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                // iPhoneの縦の画面に近い高さにする。低くすると、文字を最大にしたときに、実物では重ならない「ブラウザで開く」とシークバーが重なる。
                page.heightAnchor.constraint(equalToConstant: 640),
            ]
        }
    }

    private static let largeVideo = MediaFileHead(url: URL(filePath: "/"), kind: .video, byteCount: 180_000_000)
    private static let unknownSizeImage = MediaFileHead(url: URL(filePath: "/"), kind: .image, byteCount: nil)

    /// 自分のサーバーにないファイルのページと同じく、問い合わせの応答から出すものを決める。
    @MainActor
    private static func unfetched(
        asksOrigin: Bool = true,
        own: UnfetchedMediaResolver.Probe,
        origin: UnfetchedMediaResolver.Probe? = nil,
        selects: Bool = false,
        contentSize: UIContentSizeCategory? = nil
    ) -> UIView {
        let attachment = MediaAttachment(id: "catalog", type: .unknown("unknown"), url: URL(string: "https://stellaria.network/media_proxy/1/original"), previewUrl: nil, remoteUrl: URL(string: "https://files.mastodon.social/1.jpg"))
        var state = UnfetchedMediaState(attachment: attachment, asksOrigin: asksOrigin, originServerName: "mastodon.social")
        state.receiveOwnServerInfo(UnfetchedMediaServer(name: "stellaria.network", imageSizeLimit: 16_777_216, videoSizeLimit: 103_809_024))
        state.receiveOwnServer(own)
        if selects {
            _ = state.selectOriginButton()
        }
        if let origin {
            state.receiveOrigin(origin)
        }
        guard case .status(let presented) = state.presentation else { return status(.loading) }
        let button = switch presented.button.action {
        case .openInBrowser: nil as MediaStatusView.Button?
        case .loadFromOrigin: MediaStatusView.Button(title: presented.button.title, subtitle: presented.button.subtitle, isWaiting: presented.button.isWaiting) {}
        }
        return status(.failed(presented.message), button: button, contentSize: contentSize)
    }

    @MainActor
    private static func status(_ state: MediaStatusView.State, opens: Bool = true, button: MediaStatusView.Button? = nil, contentSize: UIContentSizeCategory? = nil) -> UIView {
        let view = MediaStatusView()
        if opens {
            view.onOpen = {}
        }
        view.button = button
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
