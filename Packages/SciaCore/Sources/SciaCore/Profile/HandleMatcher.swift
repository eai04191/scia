import Foundation

/// 2つのハンドルが同じ人を指すかを比べる。探した人が書かれたハンドルの人かを確かめるところは、どこでもこれを使う。`AccountSession.handles`と`OtherAccount`が、アカウントごとに持つ。
///
/// - 大文字と小文字は区別しない。先頭の`@`はあってもよい
/// - 同じサーバーの人の`acct`にはサーバー名が付かない。ハンドルのサーバー名（サーバーが返すドメイン）と、ログインに使ったサーバーの名前が違うサーバーがあり（`@alice@example.com`と`social.example.com`）、どちらで書いてあっても同じサーバーの人とする
/// - 国際化ドメインは、`acct`がUnicodeの形で返り、ハンドルは`xn--`の形で書かれることがあるので、ASCIIの形にそろえ、ポートも含めて比べる
/// - ほかのサーバーの人がウェブのサーバーの名前などで書かれていると見分けられず、別の人とする。別の人を開くより、見つからないと知らせるほうを選ぶ
@MainActor
public struct HandleMatcher {
    private let server: String
    private let knownDomain: @MainActor () -> String?
    private let loadDomain: @MainActor () async throws -> String

    /// - Parameters:
    ///   - server: ログインに使ったサーバーの名前（`Credential.server`）。
    ///   - knownDomain: もう読めている、サーバーのドメイン（`MastodonClient.accountDomain()`）。
    ///   - loadDomain: サーバーのドメインを読む。読めなければ理由を投げる。
    public init(server: String, knownDomain: @escaping @MainActor () -> String?, loadDomain: @escaping @MainActor () async throws -> String) {
        self.server = server
        self.knownDomain = knownDomain
        self.loadDomain = loadDomain
    }

    /// 同じ人を指すか。読めている名前だけで決まらなければ、サーバーのドメインを読んでから比べる。読めなければどちらとも決められないので、読めなかった理由を投げる。
    public func matches(_ acct: String, _ other: String) async throws -> Bool {
        if matchesByKnownNames(acct, other) { return true }
        guard needsDomain(acct, other) else { return false }
        return matches(acct, other, domain: try await loadDomain())
    }

    /// 通信をせずに、読めている名前だけで比べる。違うとしたときも、`needsDomain(_:_:)`がtrueなら、同じ人かもしれない。
    public func matchesByKnownNames(_ acct: String, _ other: String) -> Bool {
        matches(acct, other, domain: knownDomain())
    }

    /// まだ読んでいないサーバーのドメインが分かれば、同じ人だと分かるかもしれないか。
    public func needsDomain(_ acct: String, _ other: String) -> Bool {
        guard knownDomain() == nil, let person = Person(acct, localServers: [server]), let written = Person(other, localServers: [server]) else { return false }
        return person.username == written.username && (person.server == nil) != (written.server == nil)
    }

    /// ハンドルが`handle`の人を探すと、見つかった人と比べるのに、まだ読んでいないサーバーのドメインが要るかもしれないか。ログインに使ったサーバーの名前か、サーバー名なしで書かれていれば要らない。
    func mayNeedDomain(toFind handle: String) -> Bool {
        knownDomain() == nil && Person(handle, localServers: [server])?.server != nil
    }

    private func matches(_ acct: String, _ other: String, domain: String?) -> Bool {
        let localServers = [server, domain].compactMap(\.self)
        guard let person = Person(acct, localServers: localServers) else { return false }
        return person == Person(other, localServers: localServers)
    }

    /// 比べられる形にしたハンドル。
    private struct Person: Equatable {
        let username: String
        /// ログインしているサーバーの人ならnil。
        let server: String?

        /// サーバー名を読めなければnil。
        init?(_ acct: String, localServers: [String]) {
            let parts = acct.trimmingPrefix("@").split(separator: "@", maxSplits: 1).map(String.init)
            guard let username = parts.first else { return nil }
            self.username = username.lowercased()
            guard parts.count > 1 else {
                server = nil
                return
            }
            guard let server = Self.asciiServer(parts[1]) else { return nil }
            self.server = localServers.contains { Self.asciiServer($0) == server } ? nil : server
        }

        private static func asciiServer(_ server: String) -> String? {
            guard let url = URL(string: "https://\(server)"), let host = url.host(percentEncoded: false),
                  url.user == nil, url.password == nil, url.path().isEmpty, url.query() == nil, url.fragment() == nil else { return nil }
            return "\(host.lowercased()):\(url.port.map(String.init) ?? "")"
        }
    }
}
