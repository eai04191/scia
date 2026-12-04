public import Foundation

/// HTTPリクエストを送るプロトコル。アプリでは`URLSessionTransport`が実装し、テストではstubに差し替える。
/// 再開時刻、再送、サイズ上限といった決まりは、このプロトコルではなく、これを包む`HTTPClient`が担う。
public protocol HTTPTransport: Sendable {
    /// レスポンスをボディまで一括で受け取る。
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// レスポンスヘッダーを受信したら返し、ボディは届いたチャンク単位で渡す。ボディの読み取りを中断したら通信も止める。
    /// ボディが`limit`バイトを超えたら、超えた分を受け取った時点で停止し、ストリームを`ResponseTooLarge`で終える。読み取り側が追いつかなくても、上限より多くは溜めない。
    func open(_ request: URLRequest, limit: Int) async throws -> (HTTPResponseBody, HTTPURLResponse)
    /// ボディを一時ファイルへダウンロードする。`limit`バイトを超えたら停止して`ResponseTooLarge`をスローする。返したファイルは、呼び出し側が移動または削除する。
    /// - Parameter progress: 0から1の進捗。
    func download(_ request: URLRequest, limit: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, HTTPURLResponse)
}

/// 受信したチャンクごとのレスポンスボディストリーム。
public typealias HTTPResponseBody = AsyncThrowingStream<Data, any Error>

extension HTTPTransport {
    /// ボディを一括受信してからストリームとして返す。テスト用の差し替え実装など、逐次配信が不要な場合に使う。
    public func open(_ request: URLRequest, limit: Int) async throws -> (HTTPResponseBody, HTTPURLResponse) {
        let (data, response) = try await send(request)
        return (HTTPResponseBody { continuation in
            continuation.yield(data)
            continuation.finish(throwing: data.count > limit ? ResponseTooLarge(limit: limit) : nil)
        }, response)
    }

    /// ボディを一括受信してから、一時ファイルに書き出す。テスト用の差し替え実装など、逐次ダウンロードが不要な場合に使う。
    public func download(_ request: URLRequest, limit: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, HTTPURLResponse) {
        let (data, response) = try await send(request)
        guard data.count <= limit else { throw ResponseTooLarge(limit: limit) }
        let file = URL.temporaryDirectory.appending(path: "Download-\(UUID().uuidString)")
        try data.write(to: file)
        progress(1)
        return (file, response)
    }
}

/// リクエストボディの送信割合を受け取るコールバック。アップロードの進捗を表示するために、送信呼び出しをラップして値を入れる。
/// 呼び出しの形を変えずに、間の`MastodonClient`や`FaultInjectingTransport`を経由して`URLSessionTransport`まで届けるため、タスクローカルにする。
public enum UploadProgress {
    /// 0から1。再送したときは、また0から届く。
    @TaskLocal public static var report: (@Sendable (Double) -> Void)?
}

/// レスポンスをネットワーク通信で受け取ったか、キャッシュ（URLCache）から読み込んだか。
public enum ResponseSource: Sendable {
    case network
    case cache
    /// 通信層を通さず、アプリがローカルに保存したファイルから読み込んだ（`StoredImageFetch`）。
    case file

    /// 取得元を受け取るコールバック。再読み込みが通信になっているかを計測するため、読み込み呼び出しをラップして値を入れる。`UploadProgress`と同じ理由でタスクローカルにする。
    @TaskLocal public static var report: (@Sendable (ResponseSource) -> Void)?
}
