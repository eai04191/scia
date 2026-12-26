import SciaCore
import UIKit

/// アプリ内通知のチップの列（`NoticeColumnView`）の状態。ガラスの効果を見られるよう、ビューアのように画像の上に置く。
/// 本物の数秒で消えるチップはすぐ消えるため、カタログでは1時間出したままにする。選択しても何も起きない。
/// タイムラインの新着のボタンとの重なりは、「タイムラインの上に重ねる表示」に並べる。
enum NoticeCatalog {
    private static let url = URL(string: "https://x.example/video.mp4") ?? URL(filePath: "/")

    @MainActor private static let disclosure = Notice.Action.disclosure(hint: "続きを見られます。") {}

    /// 何を伝えるチップか。1枚ずつ出す。
    @MainActor
    static func kindStates() -> [CatalogState] {
        [
            CatalogState(title: "写真に保存しました（数秒で消える）") { stack(transient: .savedToPhotos) },
            CatalogState(title: "ダウンロード中（大きさが分かる前）") { stack(persistent: .download(of: url, fraction: 0) {}) },
            CatalogState(title: "ダウンロード中（タップすると止めるかの確認）") { stack(persistent: .download(of: url, fraction: 0.42) {}) },
            CatalogState(title: "ダウンロードを終えて保存している間（無効）") { stack(persistent: .download(of: url, fraction: 1, onStop: nil)) },
            CatalogState(title: "ダウンロード中（ほかの添付ファイルも落としている。タップすると操作の状況のリスト）") {
                var notice = Notice.download(of: url, fraction: 0.42) {}
                notice.additionalCount = 2
                notice.action = disclosure
                return stack(persistent: notice)
            },
            CatalogState(title: "ダウンロード中（見ている添付ファイルにはなく、件数だけ）") { stack(persistent: .downloads(count: 1, action: disclosure)) },
            CatalogState(title: "ダウンロード中（件数が多い）") { stack(persistent: .downloads(count: 12, action: disclosure)) },
            CatalogState(title: "見ている添付ファイルを落とせなかった（数秒で消える、タップすると理由）") {
                stack(transient: .transferFailure(title: Notice.currentTransferFailureTitle(.download(URLError(.notConnectedToInternet)))) {})
            },
            CatalogState(title: "見ている添付ファイルを写真に足せなかった") {
                stack(transient: .transferFailure(title: Notice.currentTransferFailureTitle(.save(CocoaError(.fileWriteOutOfSpace)))) {})
            },
            CatalogState(title: "ほかの添付ファイルの失敗（種類で示す）") {
                stack(persistent: .download(of: url, fraction: 0.42) {}, transient: .transferFailure(title: Notice.transferFailureTitle(of: .gifv, purpose: .share)) {})
            },
            CatalogState(title: "共有を中止しました（数秒で消える）") { stack(transient: .shareStopped) },
            // タップや長押しに選んだ項目が使えない。文言は項目の名前で長くなり、無効の理由はその状態の投稿がないと出せない。
            CatalogState(title: "タップに選んだ項目が使えない、名前が長い（数秒で消える）") {
                stack(transient: .objectActionUnavailable(itemTitle: StatusMenuItem.mentionedUsers.title, reason: nil))
            },
            CatalogState(title: "タップに選んだ操作を実行できない理由（数秒で消える）") {
                stack(transient: .objectActionUnavailable(itemTitle: StatusMenuItem.edit.title, reason: "締め切りまで5分を切った投票は編集できません"))
            },
            CatalogState(title: "プロフィールを取得中") { stack(persistent: .profileLookup) },
            CatalogState(title: "始めた操作の応答が長引いている（スレッド、編集、引用など）") { stack(persistent: .slowFetch) },
            CatalogState(title: "投稿の削除の応答が長引いている") { stack(persistent: .slowDeletion) },
            // まとめて行う操作。件数で長さが変わり、失敗は実物では起こしにくい。
            CatalogState(title: "まとめてブースト中（件数が多い）") { stack(persistent: .batchReblog(completed: 12, total: 120) {}) },
            CatalogState(title: "まとめてブーストが途中で失敗した（数秒で消える、タップすると理由）") {
                stack(transient: .interactionFailure(title: Notice.batchReblogFailureTitle(index: 11)) {})
            },
            CatalogState(title: "まとめて共有するメディアをダウンロード中") { stack(persistent: .batchDownload(completed: 3, total: 14) {}) },
            CatalogState(title: "まとめて共有するメディアを落とせなかった（数秒で消える、タップすると理由）") {
                stack(transient: .interactionFailure(title: Notice.batchShareFailureTitle) {})
            },
            CatalogState(title: "書き出し中（23%）") { stack(persistent: Notice.draftStatus(.exporting, progress: 0.23) {}) },
            CatalogState(title: "アップロード中") { stack(persistent: draft(.uploading)) },
            CatalogState(title: "アップロード中（67%）") { stack(persistent: Notice.draftStatus(.uploading, progress: 0.67) {}) },
            CatalogState(title: "サーバーの上限に合わせて縮小した（サイズ、容量）") {
                stack(persistent: Notice.draftStatus(.ready, reduction: MediaReduction(
                    fromSize: PixelSize(width: 8064, height: 6048), toSize: PixelSize(width: 6640, height: 4980), fromByteCount: 24_000_000, toByteCount: 15_800_000
                )) {})
            },
            CatalogState(title: "品質だけを下げて縮小した（容量）") {
                stack(persistent: Notice.draftStatus(.ready, reduction: MediaReduction(
                    fromSize: PixelSize(width: 4032, height: 3024), toSize: PixelSize(width: 4032, height: 3024), fromByteCount: 18_200_000, toByteCount: 15_100_000
                )) {})
            },
            CatalogState(title: "画像をサーバーの上限に合わせて縮小しました（数秒で消える）") { stack(transient: .mediaReduced(.image)) },
            CatalogState(title: "動画をサーバーの上限に合わせて縮小しました（数秒で消える）") { stack(transient: .mediaReduced(.video)) },
            CatalogState(title: "ペーストした画像が上限を超えた（数秒で消える）") { stack(transient: .pastedMediaSkipped([.image])) },
            CatalogState(title: "ペーストした動画を含むメディアが上限を超えた、件数が2桁（数秒で消える）") {
                stack(transient: .pastedMediaSkipped([.video] + Array(repeating: .image, count: 11)))
            },
            CatalogState(title: "共有されたメディアの一部を受け取れなかった（数秒で消える）") { stack(transient: .sharedMediaUnreadable(count: 1)) },
            CatalogState(title: "共有されたメディアを受け取れなかった、件数が2桁（数秒で消える）") { stack(transient: .sharedMediaUnreadable(count: 12)) },
            CatalogState(title: "リンクのタイトルを読み込めなかった（数秒で消える、タップすると理由）") { stack(transient: .linkTitleFailed(.unreadable(URLError(.timedOut))) {}) },
            CatalogState(title: "リンク先にタイトルがなかった（数秒で消える）") { stack(transient: .linkTitleFailed(.noTitle) {}) },
            CatalogState(title: "サーバーで処理中") { stack(persistent: draft(.processing)) },
            CatalogState(title: "代替テキストを送信中") { stack(persistent: draft(.sendingDescription)) },
            CatalogState(title: "アップロードできませんでした（タップすると理由）") { stack(persistent: draft(.failed)) },
            CatalogState(title: "代替テキストを送信できませんでした（タップすると理由）") { stack(persistent: draft(.descriptionFailed)) },
        ]
    }

    /// 2件あるとき、文言が長いとき、ログインし直しやほかのチップと並ぶときのレイアウト。
    @MainActor
    static func layoutStates() -> [CatalogState] {
        [
            CatalogState(title: "出たままのチップが2件（処理の途中、タップすると操作の状況のリスト）") {
                var notices = PersistentNotices()
                notices.set(.download(of: url, fraction: 0.42) {}, in: .download)
                notices.set(Notice(id: "other", kind: .progress, title: "アップロード中"), in: .screen)
                return stack(persistent: notices.chipNotice {})
            },
            CatalogState(title: "出たままのチップが2件（失敗を優先する）") {
                var notices = PersistentNotices()
                notices.set(draft(.failed), in: .screen)
                notices.set(.download(of: url, fraction: 0.42) {}, in: .download)
                return stack(persistent: notices.chipNotice {})
            },
            CatalogState(title: "長い文言") {
                stack(transient: Notice(id: "long", kind: .success, title: "長い文言のときに幅がどこまで広がるかを確かめるための文"))
            },
            CatalogState(title: "長い文言でも件数と「›」を残す") {
                stack(persistent: Notice(id: "long", kind: .failure, title: "長い文言のときに件数と「›」が残るかを確かめるための文", additionalCount: 12, action: disclosure))
            },
            CatalogState(title: "1行に収まらない文言を2行に折り返す（数秒で消える）") {
                stack(transient: Notice(id: "wrap", kind: .info, title: "この投稿では「メンションされたユーザー」を使えません"))
            },
            CatalogState(title: "1行に収まらない英語の文言を2行に折り返す（数秒で消える、タップすると理由）") {
                stack(transient: .interactionFailure(title: "\u{201C}Mentioned users\u{201D} isn\u{2019}t available for this post") {})
            },
            CatalogState(title: "2行にも収まらない文言は2行目の末尾で切り、件数と「›」を残す") {
                stack(persistent: Notice(
                    id: "overflow", kind: .failure,
                    title: "2行にも収まらないほど長い文言のときに、2行目の末尾で切れて、件数と「›」が残るかを確かめるための文",
                    additionalCount: 12, action: disclosure
                ))
            },
            CatalogState(title: "2行の出たままと、1行の数秒で消えるものを並べる") {
                stack(persistent: draft(.failed).map { notice in
                    var notice = notice
                    notice.title = "代替テキストを送信できませんでした。タップすると理由を確かめられます"
                    return notice
                }, transient: .savedToPhotos)
            },
            CatalogState(title: "1行の出たままと、2行の数秒で消えるものを並べる") {
                stack(persistent: .download(of: url, fraction: 0.42) {}, transient: Notice(id: "wrap", kind: .info, title: "この投稿では「メンションされたユーザー」を使えません"))
            },
            CatalogState(title: "2行のものを2枚並べる") {
                stack(
                    persistent: Notice(id: "wrap1", kind: .failure, title: "長い文言の出たままの失敗が、2行に折り返したときの並びを確かめるための文", action: disclosure),
                    transient: .interactionFailure(title: "\u{201C}Mentioned users\u{201D} isn\u{2019}t available for this post") {}
                )
            },
            CatalogState(title: "出たままと数秒で消えるものを並べる") {
                stack(persistent: .download(of: url, fraction: 0.42) {}, transient: .savedToPhotos)
            },
            CatalogState(title: "画面をタップしてボタン類を隠したとき（失敗は場所を空けて薄くする）") {
                stack(persistent: draft(.failed), transient: .savedToPhotos, chromeHidden: true)
            },
            CatalogState(title: "画面だけのチップ（アップロード中）とアプリ全体のダウンロード中が重なる（タップすると操作の状況のリスト）") {
                var notices = PersistentNotices()
                notices.set(.download(of: url, fraction: 0.42) {}, in: .download)
                notices.set(draft(.uploading), in: .screen)
                return stack(persistent: notices.chipNotice {}, belongsToScreen: notices.chosenSlot == .screen)
            },
            CatalogState(title: "画面だけのチップをスワイプして閉じる途中（背景に合わせて薄くし、アプリ全体のものは残す）") {
                stack(persistent: draft(.failed), transient: .savedToPhotos, belongsToScreen: true, screenAlpha: 0.3)
            },
            CatalogState(title: "ログインし直し") { column(reauthentication: reauthentication(Self.shortHandle)) },
            CatalogState(title: "ログインし直し（長いアカウント名は真ん中を省く）") { column(reauthentication: reauthentication(Self.longHandle)) },
            CatalogState(title: "ログインし直しを始めた（読み込み中）") {
                column(reauthentication: reauthentication(Self.shortHandle, isInProgress: true))
            },
            CatalogState(title: "ログインし直しと、ダウンロード中と写真に保存しました") {
                column(reauthentication: reauthentication(Self.shortHandle), persistent: .download(of: url, fraction: 0.42) {}, transient: .savedToPhotos)
            },
            CatalogState(title: "ログインし直しと長い文言の失敗") {
                column(reauthentication: reauthentication(Self.longHandle), transient: .interactionFailure(title: "長い文言のときにチップがどこまで広がり、どこで切れて「›」が残るかを確かめるための失敗") {})
            },
            CatalogState(title: "ビューアでボタン類を隠したとき（ログインし直しと出たままの失敗を、場所を空けて薄くする）") {
                column(reauthentication: reauthentication(Self.shortHandle), persistent: draft(.failed), transient: .savedToPhotos, chromeHidden: true)
            },
        ]
    }

    private static let shortHandle = "@eai@stellaria.network"
    private static let longHandle = "@a_rather_long_username_here@social.example-instance.com"

    @MainActor
    static func reauthentication(_ handle: String, isInProgress: Bool = false) -> NoticeCenter.Reauthentication {
        NoticeCenter.Reauthentication(handle: handle, isInProgress: isInProgress) {}
    }

    /// ログインし直しの段も含めた列を、ビューアのように画像の上に置く。
    @MainActor
    private static func column(
        reauthentication: NoticeCenter.Reauthentication?,
        persistent: Notice? = nil,
        transient: Notice? = nil,
        chromeHidden: Bool = false
    ) -> UIView {
        let column = makeColumn(reauthentication: reauthentication, persistent: persistent, transient: transient)
        column.setChromeHidden(chromeHidden, animated: false)
        let height = column.height(forWidth: 320)
        return CatalogBackdrop.image(column) { backdrop, column in
            [
                column.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 24),
                column.heightAnchor.constraint(equalToConstant: height),
                column.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: -24),
                column.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 16),
                column.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -16),
            ]
        }
    }

    /// 状態を入れた列。置き場所は呼んだ側が決める。
    @MainActor
    static func makeColumn(reauthentication: NoticeCenter.Reauthentication?, persistent: Notice? = nil, transient: Notice? = nil) -> NoticeColumnView {
        let column = NoticeColumnView()
        column.animationDuration = 0
        column.setReauthentication(reauthentication, animated: false)
        column.stack.setPersistent(persistent)
        if let transient {
            column.stack.showTransient(transient, duration: 3600)
        }
        return column
    }

    @MainActor
    private static func draft(_ status: ComposeAttachmentStatus) -> Notice? {
        Notice.draftStatus(status) {}
    }

    @MainActor
    private static func stack(persistent: Notice? = nil, transient: Notice? = nil, chromeHidden: Bool = false, belongsToScreen: Bool = false, screenAlpha: CGFloat = 1) -> UIView {
        let stack = NoticeStackView()
        stack.animationDuration = 0
        stack.setPersistent(persistent, belongsToScreen: belongsToScreen)
        stack.screenAlpha = screenAlpha
        if let transient {
            stack.showTransient(transient, duration: 3600)
        }
        stack.setChromeHidden(chromeHidden, animated: false)
        return CatalogBackdrop.image(stack) { backdrop, stack in
            [
                stack.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 24),
                stack.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: -24),
                // ビューアと同じく、左右に16ずつ空ける。
                stack.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -16),
            ]
        }
    }
}
