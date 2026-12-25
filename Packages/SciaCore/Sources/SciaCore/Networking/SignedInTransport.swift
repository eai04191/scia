import Foundation

/// ログインしているアカウントとしてAPIへ送る入口。送るたびに（再送も含む）、まだログインしているかを確かめ、今のトークンを付けて送る。
///
/// ログアウトはサーバーのトークンを取り消さないので、ログアウトする前に作ったクライアントで送ると通ってしまう。確認のアラート、絵文字ピッカー、シート、メニューは、
/// 出している間にほかのウィンドウでログアウトされることがあり、送る側がそれぞれ確かめる形だと、1つ忘れても気づけない。クライアントが必ず通るここだけで確かめる。
/// 決まりはdocs/other-accounts.mdの「共通」にある。
struct SignedInTransport: HTTPTransport {
    /// 送るアカウント。トークンは使わない。
    let account: Credential
    let base: any HTTPTransport
    /// そのIDのアカウントの、今の認証情報。ログアウトしていればnil。
    let current: @MainActor @Sendable (Credential.ID) -> Credential?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await base.send(try await signed(request))
    }

    func open(_ request: URLRequest, limit: Int) async throws -> (HTTPResponseBody, HTTPURLResponse) {
        try await base.open(try await signed(request), limit: limit)
    }

    func download(_ request: URLRequest, limit: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> (URL, HTTPURLResponse) {
        try await base.download(try await signed(request), limit: limit, progress: progress)
    }

    private func signed(_ request: URLRequest) async throws -> URLRequest {
        guard let credential = await current(account.id) else { throw RemovedAccount(handle: account.handle) }
        var request = request
        request.setValue("Bearer \(credential.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }
}
