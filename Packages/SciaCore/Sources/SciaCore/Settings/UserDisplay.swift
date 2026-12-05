import Foundation

public struct UserDisplayRule: Codable, Equatable, Sendable {
    public var name: String?
    public var avatarFile: String?
    public var stopsAnimation: Bool

    public init(name: String? = nil, avatarFile: String? = nil, stopsAnimation: Bool = false) {
        self.name = name
        self.avatarFile = avatarFile
        self.stopsAnimation = stopsAnimation
    }

    public var isEmpty: Bool { name == nil && avatarFile == nil && !stopsAnimation }
}

extension AppSettings {
    public var userDisplayDomain: String? {
        emojiLocalServer.flatMap { store.userDisplayDomains[$0.lowercased()] }
    }

    public func setUserDisplayDomain(_ domain: String) {
        guard let server = emojiLocalServer else { return }
        store.userDisplayDomains[server.lowercased()] = domain.lowercased()
        userDisplays.reconcileDomains()
    }

    public func userDisplayKey(acct: String) -> String? {
        if acct.contains("@") { return acct.lowercased() }
        guard let server = userDisplayDomain else { return nil }
        return UserHandle(acct: acct, localServer: server).fullAcct.lowercased()
    }

}

public enum UserDisplayError: Error { case missingServer }

public enum UserDisplayTexts {
    public static let empty = String(localized: "表示を変更したユーザーはいません", bundle: .module)
    public static let title = String(localized: "表示のカスタマイズ", bundle: .module)
    public static let edit = String(localized: "表示をカスタマイズ", bundle: .module)
    public static func edit(acct: String) -> String { String(localized: "@\(acct)の表示をカスタマイズ", bundle: .module) }
    public static func customizationWarning(for rule: UserDisplayRule) -> String? {
        let identity: String? = switch (rule.name != nil, rule.avatarFile != nil) {
        case (true, true): String(localized: "表示名とアバターを変更しています", bundle: .module)
        case (true, false): String(localized: "表示名を変更しています", bundle: .module)
        case (false, true): String(localized: "アバターの表示を変更しています", bundle: .module)
        case (false, false): nil
        }
        let animation = rule.stopsAnimation ? String(localized: "アバターのアニメーションを停止しています", bundle: .module) : nil
        let messages = [identity, animation].compactMap { $0 }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }
    public static let original = String(localized: "元のプロフィール", bundle: .module)
    public static let name = String(localized: "表示名", bundle: .module)
    public static let avatar = String(localized: "アバター", bundle: .module)
    public static let chooseSymbol = String(localized: "アイコンを選択", bundle: .module)
    public static let symbol = String(localized: "アイコン", bundle: .module)
    public static let backgroundColor = String(localized: "背景色", bundle: .module)
    public static let imageCreationFailure = String(localized: "アバターを作成できませんでした", bundle: .module)
    public static let chooseImage = String(localized: "画像を選択", bundle: .module)
    public static let resetName = String(localized: "元の表示名を使用", bundle: .module)
    public static let resetAvatar = String(localized: "元のアバターを使用", bundle: .module)
    public static let scope = String(localized: "変更はこのデバイスの\(AppName.display)にのみ適用されます。", bundle: .module)
    public static let stopsAnimation = String(localized: "アバターのアニメーションを停止", bundle: .module)
    public static let save = String(localized: "保存", bundle: .module)
    public static let saveFailure = String(localized: "変更を保存できませんでした", bundle: .module)
}
