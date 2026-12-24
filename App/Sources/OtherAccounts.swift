import Foundation
import SciaCore

/// 投稿メニューの「別のアカウントで」に表示するログイン中の他アカウントを管理する。仕様はdocs/other-accounts.mdにある。
/// アカウントごとのクライアントや取得済み投稿はウィンドウ間で共有する`SignedInAccounts`から取得する。
/// このクラスではウィンドウごとに必要な状態（絵文字パレットのメニュー、リアクション用絵文字ピッカー、ハッシュタグ操作の通知先）のみを保持する。
/// 401を受信した場合はそのアカウントがログアウトされたとみなし、現在アカウントの再ログインバナーには連動させず操作失敗の理由として通知する。
@MainActor
final class OtherAccounts {
    private let current: Credential
    private let tasks: TaskScope
    private let shared: SignedInAccounts
    private let registry: @MainActor () -> AccountRegistry?
    private let defaults: UserDefaults
    /// このウィンドウで開いているアカウントの設定。別アカウント用のUIもウィンドウ側の外観設定で描画する。
    private let settings: AppSettings
    /// 絵文字パレットのカスタム絵文字メニューが使用するセッション単位のコンテキスト。
    var paletteMenu = EmojiPaletteMenuContext()
    /// ハッシュタグ変更の完了を、実行したアカウントを添えて通知する。
    var onHashtagDone: (OtherAccount, String) -> Void = { _, _ in }
    /// ハッシュタグ変更の失敗を、実行したアカウントを添えて通知する。
    var onHashtagFailure: (OtherAccount, String, any Error) -> Void = { _, _, _ in }

    /// - Parameters:
    ///   - current: このセッションのアカウント（一覧には含めない）。
    ///   - tasks: 再取得処理を実行するセッションのタスクスコープ。
    ///   - shared: ウィンドウ間で共有するアカウントごとの状態ストア。
    ///   - registry: ログイン済みアカウントのレジストリ。
    ///   - defaults: 最近使った絵文字の保存先。
    init(current: Credential, tasks: TaskScope, settings: AppSettings, shared: SignedInAccounts = AppDependencies.signedInAccounts, registry: @escaping @MainActor () -> AccountRegistry? = { try? AppDependencies.accounts.get() }, defaults: UserDefaults = .standard) {
        self.settings = settings
        self.registry = registry
        self.current = current
        self.tasks = tasks
        self.shared = shared
        self.defaults = defaults
    }

    private func signedIn(_ account: OtherAccount) -> SignedInAccount {
        shared.account(account.credential)
    }

    func displaySettings(for account: OtherAccount) -> AppSettings {
        signedIn(account).displaySettings
    }

    /// 現在ログインしている他のアカウント一覧。アカウント切り替えメニューと同じ順序で、開くたびに参照して追加・ログアウトを反映する。
    /// - Parameter loadsProfiles: 未取得のアバターとサーバー対応状況を再読み込みするか。メニューを開くときのみ読み込み、アクションバーのボタン有効化判定など非表示時には通信しない（スクロール時の不要な外部サーバー通信を防ぐため）。
    func list(loadsProfiles: Bool = true) -> [OtherAccount] {
        guard let registry = registry() else { return [] }
        let listed = registry.accounts.filter { $0.id != current.id }.map { shared.account($0).account }
        guard loadsProfiles else { return listed }
        // 読めていないアバターは、次に開いたときに出せるよう再読み込みする。
        for account in listed {
            account.loadProfile()
            // 「リアクション」を表示するかどうかをそのアカウントのサーバー機能から判定する（docs/emoji-reaction.md）。
            account.loadCapabilities()
        }
        return listed
    }

    /// 以前に取得済みの`status`と関連アカウントの関係性を、そのアカウントで再取得する。「別のアカウントで」メニュー表示時に呼び、次回以降の表示に反映する。
    /// - Parameters:
    ///   - people: 投稿者以外にメニューへ表示するアカウント。構成済みメニューの`otherAccountPeople`を渡す。
    ///   - relationIDs: 取得済み投稿において関係項目を表示するアカウントのID一覧。`otherAccountRelationIDs`を渡す。
    func refresh(_ status: Status, people: [Account], relationIDs: @escaping @MainActor (Status, OtherAccount) -> [String]) {
        for account in list(loadsProfiles: false) where account.known(status) != nil {
            tasks.run(.action) { await account.refresh(status, people: people, relationIDs: relationIDs) }
        }
    }

    /// 「アカウントを管理」画面で、指定アカウント自身の情報をそのトークンで取得するクロージャーを返す。
    func ownAccount(of credential: Credential) -> @Sendable () async throws -> Account {
        shared.ownAccount(of: credential)
    }

    /// 他のアカウントでログインしているかどうか。プロフィール読み込みを発生させないため、投稿欄のボタン更新のたびに参照して問題ない。
    var hasOthers: Bool {
        guard let registry = registry() else { return false }
        return registry.accounts.contains { $0.id != current.id }
    }

    /// ログインしているほかのアカウントのうち、`Credential.id`が`id`のもの。ログアウトしていればnil。
    func account(id: String) -> OtherAccount? {
        guard id != current.id, let credential = registry()?.accounts.first(where: { $0.id == id }) else { return nil }
        return shared.account(credential).account
    }

    /// `account`で投稿する際のサーバー上限とアカウント設定を取得するクロージャーを返す。現在アカウントと同様に一度取得できたらキャッシュを使い回す。
    func composeDefaults(of account: OtherAccount) -> @MainActor () async -> (configuration: InstanceConfiguration?, preferences: ServerPreferences?) {
        let signedIn = signedIn(account)
        return { await signedIn.composeDefaults() }
    }

    /// 呼び出し時点の`account`の最新認証情報を使ってAPIクライアントを返すクロージャーを生成する。
    /// 投稿欄のようにライフサイクルの長い送信先に渡すことで、保持中に再ログインされた場合も新しいトークンで送信できる。
    /// ログアウト済みの場合は送信せずに失敗するクライアントを返す。クライアント側のログアウトではサーバー側のトークンが無効化されないため、古い認証情報のまま送信が通ってしまうのを防ぐ。
    func latestClient(for account: OtherAccount) -> @MainActor @Sendable () -> MastodonClient {
        let given = account.credential
        return { [registry, shared] in
            guard let credential = registry()?.accounts.first(where: { $0.id == given.id }) else {
                return MastodonClient(credential: given, transport: RemovedAccountTransport(handle: given.handle), isOtherAccount: true)
            }
            return shared.account(credential).client
        }
    }

    /// `account`としてハッシュタグのフォロー・ミュート・プロフィールでの紹介状態を取得および変更するアクション群を返す。完了と失敗はこのウィンドウに通知する。
    func hashtagActions(for account: OtherAccount) -> HashtagMenuActions {
        signedIn(account).hashtags.actions(report: .init(
            done: { [weak self, weak account] title in
                guard let account else { return }
                self?.onHashtagDone(account, title)
            },
            failure: { [weak self, weak account] title, error in
                guard let account else { return }
                self?.onHashtagFailure(account, title, error)
            }
        ))
    }

    /// アカウントごとのリアクション用絵文字ピッカー。対象サーバーのカスタム絵文字と最近使った絵文字を表示し、再ログイン時は作り直す。
    private var emojiReactionPickers: [Credential.ID: (credential: Credential, picker: EmojiReactionPicker)] = [:]

    /// `account`用のリアクション絵文字ピッカーを返す。
    func emojiReactionPicker(for account: OtherAccount) -> EmojiReactionPicker {
        let credential = account.credential
        if let known = emojiReactionPickers[credential.id], known.credential == credential {
            return known.picker
        }
        let client = client(for: account)
        let sources = CompletionModel.Sources(client: client).readingPersonalEmojiSet(with: client) { try await account.loadedCapabilities { try await client.serverCapabilities() } }
        let picker = EmojiReactionPicker(completion: TextInputCompletion(
            completion: CompletionModel(sources: sources, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)),
            recentEmojis: RecentEmojis(defaults: defaults, instance: credential.instance),
            settings: settings
        ))
        picker.paletteMenu = paletteMenu
        emojiReactionPickers[credential.id] = (credential, picker)
        return picker
    }

    /// `account`としてAPIを呼ぶクライアント。対象アカウントのシートに渡す。
    func client(for account: OtherAccount) -> MastodonClient {
        signedIn(account).client
    }

    /// 他アカウントのプロフィールを読み込み、「別のアカウントで」の行にアバターを表示できるようにする。取得失敗したアカウントは次回メニュー構築時に再読み込みする。
    func loadProfiles() {
        _ = list()
    }
}

/// この端末でログアウト済みのアカウント用のダミートランスポート。リクエストを送信せず失敗させる。
private struct RemovedAccountTransport: HTTPTransport {
    let handle: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw RemovedAccount(handle: handle)
    }
}
