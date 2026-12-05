public import Foundation

/// 指定されたハンドルのアカウントが、サーバーで見つからなかった。
public struct ProfileNotFound: LocalizedError, Equatable {
    public let acct: String

    public init(acct: String) {
        self.acct = acct
    }

    public var errorDescription: String? { String(localized: "@\(acct)が見つかりませんでした。", bundle: .module) }
}
