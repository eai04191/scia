/// ユーザーがアカウントの設定で決めた、クライアントをまたいで使う設定のうち、Sciaが使うもの。
/// https://docs.joinmastodon.org/methods/preferences/
public struct ServerPreferences: Sendable, Equatable {
    /// 新しく投稿するときの公開範囲の既定値。
    public var defaultVisibility: Status.Visibility
    /// 添付のある投稿を、既定で閲覧注意にするか。
    public var defaultSensitive: Bool
    /// 注意書き（CW）のある投稿を、最初から開いておくか。
    public var expandsSpoilers: Bool
    /// 添付ファイルを、開く前にぼかすか（「メディアの表示」）。
    public var mediaDisplay: MediaDisplay
    /// 新しく投稿するときの言語のコード。決めていなければnil。
    public var defaultLanguage: String?
    /// アバターやカスタム絵文字などのアニメーションを自動で再生するか（「アニメーションGIFを自動再生する」）。
    public var autoplaysAnimations: Bool
    /// 新しく投稿するときの、引用できる人の既定値。引用に対応していないサーバーではnil。
    public var defaultQuotePolicy: QuotePolicy?
    /// 新しく投稿するときに、ローカル限定にするか。Hometownで既定を連合しない設定（`posting:default:federation`がfalse）ならtrue。返さないサーバーではfalse。
    public var defaultLocalOnly: Bool

    public init(defaultVisibility: Status.Visibility, defaultSensitive: Bool, expandsSpoilers: Bool, mediaDisplay: MediaDisplay = .hidesSensitive, defaultLanguage: String? = nil, autoplaysAnimations: Bool = false, defaultQuotePolicy: QuotePolicy? = nil, defaultLocalOnly: Bool = false) {
        self.defaultVisibility = defaultVisibility
        self.defaultSensitive = defaultSensitive
        self.expandsSpoilers = expandsSpoilers
        self.mediaDisplay = mediaDisplay
        self.defaultLanguage = defaultLanguage
        self.autoplaysAnimations = autoplaysAnimations
        self.defaultQuotePolicy = defaultQuotePolicy
        self.defaultLocalOnly = defaultLocalOnly
    }
}
