import Foundation

/// ユーザーのメニューのコピーの項目で、ハンドルのどの部分をコピーするか。決まりはdocs/menus.mdの「ユーザーのメニュー」にある。
public enum UserHandlePart: Sendable, Equatable {
    /// `@username@domain`。
    case handle
    /// `@`を付けない`username`。
    case username
    /// `domain`。
    case server
}

/// `acct`を、ユーザー名とサーバーに分けたもの。
/// Mastodonの`acct`は、同じサーバーのユーザーではサーバー名を含まないため、ログインしているサーバーの名前を補う。
public struct UserHandle: Equatable, Sendable {
    public let username: String
    public let server: String

    /// - Parameter localServer: ログインしているサーバーの名前。`acct`にサーバー名がないときに使う。
    public init(acct: String, localServer: String) {
        let parts = acct.split(separator: "@", maxSplits: 1)
        username = parts.first.map(String.init) ?? acct
        server = parts.count > 1 ? String(parts[1]) : localServer
    }

    /// `acct`のサーバーの部分。同じサーバーのユーザーの`acct`にはないのでnil。
    public static func domain(ofAcct acct: String) -> String? {
        let parts = acct.split(separator: "@", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : nil
    }

    /// 2つのドメインが、同じサーバーかもしれないか。忘れすぎてよいところ（保持している関係を忘れるなど）で使う。
    /// Mastodonは国際化ドメインを、`acct`ではUnicode（`Account#pretty_acct`）、ドメインのブロックではPunycodeで書くので、文字のままでは比べられない。
    /// Punycodeに直さず、どちらも国際化ドメインなら同じかもしれないとみなす。
    public static func mayBeSameDomain(_ a: String, _ b: String) -> Bool {
        a.lowercased() == b.lowercased() || (isInternationalized(a) && isInternationalized(b))
    }

    private static func isInternationalized(_ domain: String) -> Bool {
        !domain.unicodeScalars.allSatisfy(\.isASCII) || domain.lowercased().split(separator: ".").contains { $0.hasPrefix("xn--") }
    }

    /// `@username@domain`の形。
    public var handle: String { "@\(username)@\(server)" }

    /// `username@domain`の形。ログインしているアカウントによらず、同じ人を同じ文字で指す。
    public var fullAcct: String { "\(username)@\(server)" }

    public func text(of part: UserHandlePart) -> String {
        switch part {
        case .handle: handle
        case .username: username
        case .server: server
        }
    }
}
