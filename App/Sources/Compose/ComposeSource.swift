import SciaCore
import UIKit

/// 投稿欄で書くアカウントごとの、補完、上限と既定値、アバターの取得先。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
/// ウィンドウのアカウントも、ログインしているほかのアカウントも同じ形で持ち、使う側はどちらで書いているかで処理を分けない。
/// アカウントによる違いは、組み立てる`SessionController.composeSource(for:)`に閉じる。
@MainActor
struct ComposeSource {
    let credential: Credential
    var id: Credential.ID { credential.id }
    /// 補完とカスタム絵文字の取得先。呼ぶたびに作る。作るとそのサーバーのカスタム絵文字のキャッシュを読み始めるので、補完を切り替えるときだけ呼ぶ。
    let makeCompletionSources: @MainActor () -> CompletionModel.Sources
    /// 補完の候補とアバターを描く設定。
    let displaySettings: AppSettings
    /// 候補のハンドルの表記に使うアカウントのドメインを読み込む。読めていれば何もしない。ウィンドウのアカウントは`AccountSession`が読むのでnil。
    let loadDisplayDomain: (@MainActor () async -> Void)?
    /// サーバーの上限とアカウントの設定。読めなかった値はnil。
    let defaults: @MainActor () async -> (configuration: InstanceConfiguration?, preferences: ServerPreferences?)
    /// 読めているプロフィール。
    let profile: Account?
    /// プロフィールを読み終えるのを待つ。読めなければnil。
    let loadProfile: @MainActor () async -> Account?

    /// 読めているアバター。
    var avatarURL: URL? { avatarURL(of: profile) }

    func loadAvatarURL() async -> URL? {
        avatarURL(of: await loadProfile())
    }

    /// 「表示をカスタマイズ」で画像を変えていれば、変えた画像。
    /// 変えていなければ、表示（`UserDisplay`）のアバターではなく、読んだプロフィールのものにする。表示は端末で共有していて、別のサーバーが持つ同じ人の古いアバターを、あとから受け取っていることがあるため。
    private func avatarURL(of profile: Account?) -> URL? {
        profile.flatMap { displaySettings.userDisplays.display(of: $0, in: displaySettings).customAvatar ?? $0.avatarStatic }
    }
}
