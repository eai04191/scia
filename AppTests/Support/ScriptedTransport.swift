import Foundation
import SciaCore
import Testing

/// 応答をクロージャで組み立てるHTTPTransport。
struct ScriptedTransport: HTTPTransport {
    let respond: @Sendable (URLRequest) async throws -> (Int, Data)

    init(_ respond: @escaping @Sendable (URLRequest) async throws -> (Int, Data)) {
        self.respond = respond
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (statusCode, body) = try await respond(request)
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil))
        return (body, response)
    }
}
