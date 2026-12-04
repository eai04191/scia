import AppIntents
import SciaCore

// App Intentsの名前は、ビルド時に中身が解析されるため、文字列リテラルでここに書く。SciaCoreの値を渡すとショートカットアプリに名前が出ない。
// そのため、名前の行だけ`user_text_outside_core`から除外する。実行時の文言はSciaCoreから読み込む。

/// ショートカットで参照するプリセット。
struct PresetEntity: AppEntity {
    // scialint:disable:next user_text_outside_core
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "プリセット"
    static let defaultQuery = PresetQuery()

    /// `PresetID.token`。
    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct PresetQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PresetEntity] {
        await MainActor.run {
            let all = Self.all()
            return identifiers.compactMap { id in all.first { $0.id == id } }
        }
    }

    /// アプリ内の選択画面と同様、組み込みプリセットとユーザープリセットを見出し付きのセクションに分けて並べる。名前が重複しうるため、セクションで見分ける（docs/preset.md）。
    func suggestedEntities() async throws -> IntentItemCollection<PresetEntity> {
        let (builtIn, user, builtInHeader, userHeader) = await MainActor.run {
            (Self.builtIn(), Self.user(), SettingsTexts.Presets.builtInHeader, SettingsTexts.Presets.userHeader)
        }
        var sections = [IntentItemSection("\(builtInHeader)", items: builtIn)]
        if !user.isEmpty {
            sections.append(IntentItemSection("\(userHeader)", items: user))
        }
        return IntentItemCollection(sections: sections)
    }

    /// 組み込みプリセット、ユーザープリセットの順。
    @MainActor
    private static func all() -> [PresetEntity] {
        builtIn() + user()
    }

    @MainActor
    private static func builtIn() -> [PresetEntity] {
        entities(BuiltInPreset.allCases.map(PresetID.builtIn))
    }

    @MainActor
    private static func user() -> [PresetEntity] {
        entities(AppDependencies.settings.store.library.userPresets.map { PresetID.user($0.id) })
    }

    @MainActor
    private static func entities(_ ids: [PresetID]) -> [PresetEntity] {
        let library = AppDependencies.settings.store.library
        return ids.compactMap { id in
            library.name(of: id).map { PresetEntity(id: id.token, name: $0) }
        }
    }
}

/// ショートカットで参照するアカウント。
struct AccountEntity: AppEntity {
    // scialint:disable:next user_text_outside_core
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "アカウント"
    static let defaultQuery = AccountQuery()

    /// `Credential.handle`。
    let id: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(id)")
    }
}

struct AccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [AccountEntity] {
        try await MainActor.run {
            let handles = try Self.signedIn()
            return identifiers.filter(handles.contains).map(AccountEntity.init)
        }
    }

    func suggestedEntities() async throws -> [AccountEntity] {
        try await MainActor.run { try Self.signedIn().map(AccountEntity.init) }
    }

    /// ログイン中のアカウントのハンドル一覧。アカウント切り替えメニューと同じ順。
    /// アカウント一覧を読み込めないとき（Keychainにアクセスできない場合など）は、未ログイン扱いにはせずエラーを返す。
    @MainActor
    static func signedIn() throws -> [String] {
        try AppDependencies.accounts.get().accounts.map(\.handle)
    }
}

/// アプリのプリセットを切り替える。アプリをフォアグラウンドに出さずに切り替え、次回表示時に反映する（docs/preset.md）。
struct SelectAppPresetIntent: AppIntent {
    // scialint:disable:next user_text_outside_core
    static let title: LocalizedStringResource = "アプリのプリセットを設定"
    static let openAppWhenRun = false

    // scialint:disable:next user_text_outside_core
    @Parameter(title: "プリセット")
    var preset: PresetEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try PresetShortcut.apply(token: preset.id, for: .app)
        return .result()
    }
}

/// アカウントにプリセットを割り当てる。プリセットを選ばなければ、割り当てを外してアプリのプリセットに従わせる。
struct AssignAccountPresetIntent: AppIntent {
    // scialint:disable:next user_text_outside_core
    static let title: LocalizedStringResource = "アカウントのプリセットを設定"
    static let openAppWhenRun = false

    // scialint:disable:next user_text_outside_core
    @Parameter(title: "アカウント")
    var account: AccountEntity

    // scialint:disable:next user_text_outside_core
    @Parameter(title: "プリセット")
    var preset: PresetEntity?

    @MainActor
    func perform() async throws -> some IntentResult {
        try PresetShortcut.apply(token: preset?.id, for: .account(account.id))
        return .result()
    }
}

private enum PresetShortcut {
    @MainActor
    static func apply(token: String?, for scope: PresetScope) throws {
        var id: PresetID?
        if let token {
            guard let parsed = PresetID(token: token) else { throw ShortcutFailure(.presetNotFound) }
            id = parsed
        }
        // アプリのプリセットを切り替えるときはアカウントを指定しないため、アカウント一覧を読み込まない。
        let signedIn: [String] = if case .account = scope { try AccountQuery.signedIn() } else { [] }
        do {
            try AppDependencies.settings.store.applyShortcut(selecting: id, for: scope, signedInAccounts: signedIn)
        } catch {
            throw ShortcutFailure(error)
        }
    }
}

/// ショートカットアプリに表示するエラー理由。
private struct ShortcutFailure: Error, CustomLocalizedStringResourceConvertible {
    let reason: PresetError

    init(_ reason: PresetError) {
        self.reason = reason
    }

    var localizedStringResource: LocalizedStringResource {
        let text = switch reason {
        case .accountNotFound: PresetTexts.accountNotFound
        case .presetNotFound: PresetTexts.presetNotFound
        case .builtInIsReadOnly, .invalidValue, .nameTaken: preconditionFailure("プリセットを選ぶ操作は、値も名前も変えないので起きない")
        }
        return LocalizedStringResource(String.LocalizationValue(text))
    }
}
