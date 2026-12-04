import SwiftSyntax

extension Rule {
    // セッションに所属するオブジェクト（各タイムライン、開いた画面、投稿欄）で始める処理は、所有者（TaskScope）経由で開始する。TaskScopeを通さないTaskは、ログアウト、アカウントの切り替え、
    // ウィンドウを閉じたときに止まらず、前のアカウントのトークンでリクエストを送り続けたり、不要になった処理が残り続けたりしていた。キャンセル処理を手動で管理しなくて済むよう、ここで制限する。
    // 変更通知のコールバックを受けてMainActorへ切り替えるだけの処理（`Task { @MainActor`）は通信を行わないため対象外にする
    /// - Parameter owners: セッションに所属するオブジェクトの型（`SessionOwnership.ownerTypes(in:)`）。
    static func sessionTaskOutsideScope(owners: Set<String>) -> Rule {
        Rule(
            id: "session_task_outside_scope",
            message: "セッションに所属するオブジェクトで始める処理は、所有者（TaskScope）のrunで始める。メインアクターへ戻るだけなら、アプリでは`Task(.withoutRequests) {`、SciaCoreでは`Task { @MainActor`と書く",
            appliesTo: { path in ["App/Sources/", "Packages/SciaCore/Sources/SciaCore/"].contains { path.hasPrefix($0) } },
            find: { tree in
                tree.taskStarts
                    .filter { start in
                        guard case .task = start.kind, let type = start.call.enclosingTypeName, owners.contains(type) else { return false }
                        return !start.isWithoutRequests && !start.hopsToMainActor
                    }
                    .map(\.call.positionAfterSkippingLeadingTrivia)
            }
        )
    }

    // 所有者（TaskScope）を通さずに始める処理は、開始箇所で通信の目的を指定する（docs/network.md）。目的が未指定のリクエストは通信レイヤーで送信せず失敗させるが、
    // task-localの値はコンパイラが検証できないため、指定漏れは実行時まで分からない。開始時の書き方をここで制限し、`Task(.action) {`のように目的を指定するか、
    // 通信しない処理は`Task(.withoutRequests) {`と記述させる。SwiftUIの`.task`も同様（`.task(.action) {`、`.task(.withoutRequests, id:) {`）。
    // SciaCoreのTaskは、目的を指定済みの処理内で引き継ぐために作るものが多いため対象外とし、同期APIのエントリーポイントから始めるものは引数で目的を受け取る
    static let taskWithoutRequestPurpose = Rule(
        id: "task_without_request_purpose",
        message: "処理を始めるところで通信の目的を名乗る。`Task(.action) {`、`Task(.display) {`のように書き、通信しない処理は`Task(.withoutRequests) {`（すぐ始めるなら`Task.immediate(.withoutRequests) {`）と書く。SwiftUIでは`.task(.action) {`と書く。`Task.detached`は使わない",
        appliesTo: { $0.hasPrefix("App/Sources/") && !$0.hasPrefix("App/Sources/Debug/") },
        find: { tree in
            let withoutPurpose = tree.taskStarts
                .filter { start in
                    switch start.kind {
                    case .task(nil), .task("immediate"), .modifier:
                        !start.namesPurpose
                    case .task:
                        // `Task.detached`と`Task.init`は、後続の`unnamedTaskFunctions`で参照箇所を検出する
                        false
                    }
                }
                .map(\.call.positionAfterSkippingLeadingTrivia)
            return (withoutPurpose + tree.unnamedTaskFunctions.map(\.positionAfterSkippingLeadingTrivia)).sorted()
        }
    )
}
