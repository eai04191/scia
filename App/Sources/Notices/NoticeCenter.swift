import SciaCore
import UIKit

/// チップの表示内容を決める際に渡す、前面の画面の状態。文言は通知を出す側がこの状態を受け取って決める。仕様はdocs/notices.mdの「置き場所」にある。
struct NoticeContext {
    /// ビューアで表示中の情報。ビューアでなければnil。
    struct Viewer: Equatable {
        /// 現在表示している添付ファイルの、共有や保存でダウンロードするURL。対象がなければnil。
        var currentURL: URL?
    }

    var viewer: Viewer?
    /// チップを表示したウィンドウ。
    weak var window: UIWindow?

    /// チップを選択したときに出すアラートや「操作の状況」画面の表示元。選択時点のウィンドウで最前面にあるビューコントローラー。
    /// チップ表示時点のビューコントローラーを保持すると、その画面（停止確認など）が閉じた後に選択しても表示できなくなるため。
    @MainActor var presenter: UIViewController? {
        window?.rootViewController?.frontmostPresented
    }

    static let list = NoticeContext(viewer: nil)
}

/// 前面の画面がチップの列（`NoticeOverlay`）へ伝える配置情報。
struct NoticePlacement {
    /// 列の上端位置（ウィンドウ座標）。
    var top: CGFloat
    var viewer: NoticeContext.Viewer?
    /// その画面の中だけで意味のある常駐のアプリ内通知。画面を閉じると、画面と一緒にフェードアウトして消える。
    var screenNotice: Notice?
    /// 画面固有チップの不透明度。スワイプで閉じる途中は背景に合わせて下げる。
    var screenAlpha: CGFloat = 1
    /// ボタン類を非表示にしているかどうか。ユーザーが対処するまで残る通知（失敗通知、再ログインバナー）は、レイアウト上の場所を空けたまま非表示にする。
    var hidesChrome = false
}

/// チップの列の配置位置を自身で決定する画面。準拠しない画面では上部セーフエリアのすぐ下に配置する。
///
/// コンテナ（ナビゲーションやタブ）は問い合わせを最前面の子画面へ委譲する。ステータスバーのスタイルを子に決めさせる`childForStatusBarStyle`と同じ設計。
@MainActor
protocol NoticeScreen: UIViewController {
    /// - Parameter below: 背後の画面が指定する列の上端（ウィンドウ座標）。モーダル表示する画面（ビューア）が開閉途中の位置を計算するのに使う。
    func noticePlacement(below: CGFloat) -> NoticePlacement
}

/// モーダル表示された画面（SwiftUIのシートなど）の内部に配置され、チップの列の位置を決める画面。
/// モーダル画面自体が`NoticeScreen`に準拠していない場合、内部で表示されているこのプロトコル準拠画面に配置位置を問い合わせる。
@MainActor
protocol EmbeddedNoticeScreen: NoticeScreen {}

/// アプリ全体のアプリ内通知を管理するクラス。セッションごとに1つ持ち、ウィンドウごとのチップの列（`NoticeOverlay`）へ配信する。
///
/// 表示内容は「前面の画面状態を受け取って`Notice`を返すクロージャー」で受け取る。数秒で消える一時的な通知は表示時点で列ごとに一度だけ評価して固定し、
/// 常駐する通知は画面状態が変わるたびに再評価する。Macではウィンドウごとに列があり、アプリ全体の通知はすべてのウィンドウに表示する。
@MainActor
final class NoticeCenter {
    typealias Content = @MainActor (NoticeContext) -> Notice?

    /// 再ログインバナーの状態。トークンが無効と判明したときだけ表示する。
    struct Reauthentication {
        /// 対象のアカウント。複数アカウント対応のため、どのアカウントかを添える。
        var handle: String
        /// 再ログインを開始してから認可画面が表示されるまでの状態。
        var isInProgress = false
        var action: @MainActor () -> Void
    }

    var reauthentication: Reauthentication? {
        didSet {
            for overlay in overlays.allObjects {
                overlay.reauthenticationDidChange()
            }
        }
    }
    /// 「操作の状況」画面を、指定したビューコントローラーの上に開く。常駐のアプリ内通知が2件以上のときにチップから開く。nilなら開けない。
    var showOperationStatus: (@MainActor (UIViewController) -> Void)?
    /// 隔離した投稿について、開発者に送信する内容の画面を開く。ウィンドウごとに、その行のセッションで開くため、ここに保持する。
    var openCrashReport: (@MainActor (Status.ID) -> Void)?
    /// 隠した投稿のページ。報告の内容を読み込めなかったときも、ブラウザで開けるように保持する。IDはサーバーごとなので、セッションごとに保持する。
    var quarantinedPageURLs: [Status.ID: URL] = [:]
    private var persistent: [PersistentNotices.Slot: Content] = [:]
    private let overlays = NSHashTable<NoticeOverlay>.weakObjects()

    /// 常駐のアプリ内通知を表示するか、その内容生成クロージャーを更新する。nilを渡すと非表示にする。
    func setPersistent(_ content: Content?, in slot: PersistentNotices.Slot) {
        persistent[slot] = content
        persistentDidChange()
    }

    /// 常駐のアプリ内通知のソースが更新されたときに呼ぶ。列ごとに表示内容を再評価する。
    func persistentDidChange() {
        for overlay in overlays.allObjects {
            overlay.contentDidChange()
        }
    }

    /// 画面状態が`context`のときの、`slot`に対応する常駐のアプリ内通知を返す。
    func persistentNotice(in slot: PersistentNotices.Slot, context: NoticeContext) -> Notice? {
        persistent[slot]?(context)
    }

    /// 数秒で消える一時的なチップをすべての列に表示する。
    /// - Parameter slot: この通知によって`slot`の常駐チップが消える場合、同じ位置で置き換える（例: 「ダウンロード中」から「保存しました」への遷移）。
    func showTransient(duration: TimeInterval, replacing slot: PersistentNotices.Slot? = nil, _ content: @escaping @MainActor (NoticeContext) -> Notice) {
        for overlay in overlays.allObjects {
            overlay.showTransient(content, duration: duration, replacing: slot)
        }
    }

    func showTransient(_ notice: Notice, duration: TimeInterval) {
        showTransient(duration: duration) { _ in notice }
    }

    /// アラートの表示先となる、最前面ウィンドウの最前面のビューコントローラー。
    var presenter: UIViewController? {
        let all = overlays.allObjects
        let overlay = all.first { $0.window?.isKeyWindow == true } ?? all.first
        return overlay?.window?.rootViewController?.frontmostPresented
    }

    func register(_ overlay: NoticeOverlay) {
        overlays.add(overlay)
    }
}
