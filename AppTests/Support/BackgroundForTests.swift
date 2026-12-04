import UIKit

/// テストで、アプリがバックグラウンドに移行した通知を送って`body`を実行し、終了後にフォアグラウンドへ戻る通知を送る。
///
/// バックグラウンド移行の通知を受けると、UIKitはSwiftUIスプリングを用いた`UIView.animate`を、フォアグラウンド復帰の通知が来るまで停止する（値も変化せず、完了ハンドラーも呼ばれない。バックグラウンド移行前にスプリングアニメーションを一度でも実行したプロセスで発生する。アプリテストで確認済み）。
/// テストは1つのプロセスで順次実行されるため、通知を送ったままにすると、後続テストのスプリングアニメーションがすべて完了しなくなる。
@MainActor
func whileInBackground(_ body: () throws -> Void) rethrows {
    // scialint:disable:next background_notification_in_test
    NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: UIApplication.shared)
    defer { NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: UIApplication.shared) }
    try body()
}
