public import Foundation
import os

/// 必須ではないオプショナルな機能。サーバーによっては実装されていないことがある。
public enum OptionalFeature: String, Sendable, CaseIterable {
    /// 既読位置の読み込みと保存。https://docs.joinmastodon.org/methods/markers/
    case markers
    /// アカウントの設定（投稿の公開範囲の既定値、注意書きを開いておくか）。https://docs.joinmastodon.org/methods/preferences/
    case preferences
    /// v2の`instance`。サーバーのバージョン、投稿欄の上限、機能の有無、ストリーミングの接続先に使う。https://docs.joinmastodon.org/methods/instance/#v2
    case instanceV2
    /// 複数の投稿をまとめて取得する。Mastodon 4.3から。リンクカードが付く前に受信した投稿のカードを再取得するのに使う。
    /// https://docs.joinmastodon.org/methods/statuses/#index
    case multipleStatuses
    /// 複数のアカウントをまとめて取得する。Mastodon 4.3から。メニューと投稿欄の補完で、メンションされたユーザーのアバターを表示するのに使う。
    /// https://docs.joinmastodon.org/methods/accounts/#index
    case multipleAccounts
    /// サーバー側でグループ化された通知を取得する（v2）。Mastodon 4.3から。使えなければv1で個別に取得する。
    /// https://docs.joinmastodon.org/methods/grouped_notifications/
    case groupedNotifications
    /// 通知フィルタリングの設定と保留中の通知。Mastodon 4.3から。使えなければ保留中の通知への導線を表示しない。
    /// https://docs.joinmastodon.org/methods/notifications/#get-policy
    case notificationFilter
}

/// 非対応と判明した機能をそのセッション中だけ無効化する。セッション内で共有する。
///
/// サーバーのアップデートで対応することがあるため、サーバー単位では永続化せず、次のセッション（次回起動時）に再試行する。
/// 無効化したら以後はリクエストを送らず`FeatureUnavailable`で失敗させ、非対応サーバーへ同じリクエストを送り続けない。
public actor FeatureAvailability {
    public struct Disabled: Sendable, Equatable {
        public let feature: OptionalFeature
        /// 非対応と判断したレスポンスのステータスコード。
        public let statusCode: Int
        public let date: Date
    }

    /// 無効化した機能。無効化した順。
    public private(set) var disabled: [Disabled] = []
    private let logger = SciaLog.logger(category: "network")
    private let now: @Sendable () -> Date

    /// - Parameter now: 無効化した日時として記録する現在日時。
    public init(now: @escaping @Sendable () -> Date = SystemTime.now) {
        self.now = now
    }

    /// 機能が非対応であることを示すステータスコード。IDを含まないエンドポイントでの404は機能自体が存在しないことを意味する。
    static func indicatesUnsupported(statusCode: Int) -> Bool {
        [404, 405, 410, 501].contains(statusCode)
    }

    func isDisabled(_ feature: OptionalFeature) -> Bool {
        disabled.contains { $0.feature == feature }
    }

    func check(_ feature: OptionalFeature) throws(FeatureUnavailable) {
        guard disabled.contains(where: { $0.feature == feature }) else { return }
        throw FeatureUnavailable(feature: feature)
    }

    func disable(_ feature: OptionalFeature, statusCode: Int) {
        guard !disabled.contains(where: { $0.feature == feature }) else { return }
        disabled.append(Disabled(feature: feature, statusCode: statusCode, date: now()))
        logger.info("feature disabled for session feature=\(feature.rawValue, privacy: .public) status=\(statusCode, privacy: .public)")
    }
}

/// このセッションで非対応と判明した機能を使用しようとしたエラー。
public struct FeatureUnavailable: Error, Equatable, LocalizedError {
    public let feature: OptionalFeature

    public var errorDescription: String? { String(localized: "このサーバーでは使えない機能です。", bundle: .module) }
}
