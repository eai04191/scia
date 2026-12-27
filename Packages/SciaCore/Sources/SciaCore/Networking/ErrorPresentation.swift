import Foundation

/// 失敗を使う人に見せる形。種類ごとに決めた文言と、調べるときのために小さく添える補足（ステータスコードなど）に分ける。
///
/// HTMLのエラーページの本文や`DecodingError`の文は、使う人には意味がないため出さない。
/// アプリが自分で作った`LocalizedError`（「見つかりませんでした」など）は、その文言をそのまま出す。
///
/// 文言は、アプリの失敗を出すコンポーネント（`FailureDisplay`）だけが読めるよう、SPIにする。コンポーネントを通さずに文言だけを出すと、ログアウトされたときのログインし直すボタンが付かないため。
public struct ErrorPresentation: Hashable, Sendable {
    @_spi(FailureDisplay) public let message: String
    /// 小さく添える補足。「HTTP 503」「URLError -1009」など。
    @_spi(FailureDisplay) public let code: String?
    /// ログアウトされたアカウント。理由を見せるところは、そのアカウントでログインし直すボタンを添える。
    public let loggedOutAccount: RequestAccount?
    /// 待てば直る失敗か（`HTTPFailure.isTemporary`）。電波が戻ったときとレート制限が明けたときに、選択されなくても再読み込みするかを決めるのに使う。
    public private(set) var isTemporary = false

    public init(message: String, code: String?, loggedOutAccount: RequestAccount? = nil) {
        self.message = message
        self.code = code
        self.loggedOutAccount = loggedOutAccount
    }

    public init(_ error: any Error) {
        switch error {
        case let error as any HTTPStatusFailure:
            let apiError = error as? MastodonAPIError
            self = Self.presentation(statusCode: error.statusCode, serverMessage: apiError?.serverMessage, account: apiError?.account)
        case is ResponseTooLarge:
            self.init(message: String(localized: "サーバーから届いた内容が大きすぎるため、読むのをやめました。", bundle: .module), code: nil)
        case let error as URLError:
            self = Self.presentation(of: error)
        case let error as AutomaticRequestsPaused:
            // 再開の時刻になったら、失敗した読み込みはアプリがやり直す。
            self.init(message: String(localized: "短い間にリクエストが多すぎたため、サーバーに一時的に止められています。\(error.until.formatted(date: .omitted, time: .shortened))を過ぎたら自動で再読み込みします。", bundle: .module), code: nil)
        case is DecodingError:
            self.init(message: String(localized: "サーバーから届いた内容を読めませんでした。", bundle: .module), code: nil)
        default:
            self.init(message: error.localizedDescription, code: nil)
        }
        isTemporary = HTTPFailure(error)?.isTemporary ?? false
    }

    /// 何が起きたかの一文を、理由の前に置いたもの。ログアウトされたアカウントは残す。
    public func leading(_ lead: String) -> ErrorPresentation {
        var presentation = ErrorPresentation(message: "\(lead)\n\(text)", code: nil, loggedOutAccount: loggedOutAccount)
        presentation.isTemporary = isTemporary
        return presentation
    }

    /// ログアウトされていて一覧を読めない理由。SciaCoreの一覧のモデルは、止まったときに自分でこれを画面に渡す。
    public static func loginRequired(_ account: RequestAccount) -> ErrorPresentation {
        ErrorPresentation(message: SessionTexts.reauthenticationListMessage, code: nil, loggedOutAccount: account)
    }

    /// 一覧に出す理由。ログアウトされていて読めなかったなら、401の文と番号の代わりに、ログインし直すと読めることを出す。
    var askingToLogIn: ErrorPresentation {
        loggedOutAccount.map(Self.loginRequired) ?? self
    }

    @_spi(FailureDisplay) public var text: String {
        code.map { String(localized: "\(message)（\($0)）", bundle: .module, comment: "補足を括弧で添えて1行にしたもの。アラートなど、補足だけを小さく出せないところで使う。") } ?? message
    }

    /// - Parameter serverMessage: REST APIがJSONで返した理由。API以外の通信ではnil。
    /// - Parameter account: 通信を送ったアカウント。401なら、ログインし直すボタンのために持つ。「別のアカウントで」使うほかのアカウントなら、どのアカウントがログアウトされているかを出す。
    ///   今使っているアカウントなら、どのアカウントかは分かるので、ハンドルは出さない。
    private static func presentation(statusCode: Int, serverMessage: String?, account: RequestAccount?) -> Self {
        // MastodonのREST APIは、トークンが無効なときだけ401を返す（`AuthorizationCheck`）。
        // アカウントの付かない401（ログイン画面の通信、画像やファイルのホスト）は、ログアウトではないので、403と同じ文にする。
        if statusCode == 401, let account {
            let message = account.isOtherAccount ? String(localized: "\(account.handle)はログアウトされています。", bundle: .module) : String(localized: "ログアウトされています。", bundle: .module)
            return Self(message: message, code: "HTTP 401", loggedOutAccount: account)
        }
        let message = switch statusCode {
        case 401, 403: String(localized: "アクセスが拒否されました。", bundle: .module)
        case 404, 410, 501: String(localized: "見つからないか、このサーバーでは使えません。", bundle: .module)
        case 429: String(localized: "短い間にリクエストが多すぎたため、サーバーに一時的に止められています。しばらくしてからもう一度お試しください。", bundle: .module)
        case 500..<600: String(localized: "サーバーが一時的に応答できません。しばらくしてからもう一度お試しください。", bundle: .module)
        // 文字数の超過など、理由がJSONで返る失敗は、その理由がいちばん役に立つ。
        default: serverMessage ?? String(localized: "サーバーがリクエストを受け付けませんでした。", bundle: .module)
        }
        return Self(message: message, code: "HTTP \(statusCode)")
    }

    private static func presentation(of error: URLError) -> Self {
        let message = switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            String(localized: "インターネットに接続できません。", bundle: .module)
        case .timedOut:
            String(localized: "サーバーから時間内に応答がありませんでした。", bundle: .module)
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            String(localized: "サーバーに接続できませんでした。", bundle: .module)
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired:
            String(localized: "サーバーと安全に接続できませんでした。", bundle: .module)
        case .badServerResponse, .cannotParseResponse, .cannotDecodeContentData, .cannotDecodeRawData, .zeroByteResource:
            String(localized: "サーバーから届いた内容を読めませんでした。", bundle: .module)
        default:
            String(localized: "通信できませんでした。", bundle: .module)
        }
        return Self(message: message, code: "URLError \(error.code.rawValue)")
    }
}
