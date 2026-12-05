import Foundation

/// タイムラインを最上部からpull to refreshすると見える、ストリーミングとRESTでの補完の状態表示の文言。
public enum StreamingStatusTexts {
    public static let streamingColumn = String(localized: "ストリーミング", bundle: .module, comment: "列の見出し。")
    public static let restColumn = "REST"

    /// ストリーミングの状態。補足のある状態（ポーリング中、ログインが必要）は、補足を出す。
    public static func streaming(_ state: ConnectionDiagnostics.StreamingState?) -> String {
        ConnectionDiagnostics.StreamingState.note(of: state) ?? ConnectionDiagnostics.StreamingState.title(of: state)
    }

    public static func arrivalRate(perMinute: Int) -> String {
        String(localized: "\(perMinute)件 / 分", bundle: .module, comment: "つながっている間の、1分あたりに届いた新着の数。")
    }

    public static let notLoaded = String(localized: "読み込み前", bundle: .module, comment: "RESTでの補完の状態。")
    public static let upToDate = String(localized: "最新", bundle: .module)
    public static let loading = String(localized: "読み込み中", bundle: .module)
    public static let regenerating = String(localized: "作り直し待ち", bundle: .module)
    public static let paused = String(localized: "待機中", bundle: .module)
    public static let failed = String(localized: "失敗", bundle: .module)

    public static func readCount(_ count: Int) -> String {
        String(localized: "\(count)件", bundle: .module, comment: "補完で読んだ件数。")
    }

    public static func loadedUntil(_ time: String) -> String {
        String(localized: "\(time)まで", bundle: .module, comment: "止まっている間に、タイムラインがいつまでの投稿を出しているか。")
    }

    public static let regeneratingNote = String(localized: "サーバーがホームを作り直し中のため、時間をおいて再読み込みします。", bundle: .module, comment: "サーバーがホームを作り直しているときの、止まっている理由。")

    /// - Parameter reason: 失敗の理由の文。
    public static func failedNote(reason: String) -> String {
        String(localized: "\(reason)次につながったときに再読み込みします。", bundle: .module, comment: "補完に失敗したときの、止まっている理由。")
    }
}
