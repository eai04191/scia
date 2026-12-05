public import Foundation
public import Observation

/// 「接続の状態」画面に表示する、セッションの接続状態を集約する。セッションごとに1つ持つ。
@MainActor
@Observable
public final class ConnectionDiagnostics {
    public enum StreamingState: Sendable, Equatable {
        case connected
        /// 接続を開始した、または切断後に再接続している状態。切断を通知するまでの短い間。
        case connecting
        /// 接続できない状態が続いている。再接続を続けながら、ポーリングでREST APIから新着を取得している。
        case polling
        /// バックグラウンド移行やログアウトにより、接続を停止している。
        case stopped
        /// トークンが無効になり、再ログインするまで接続を停止している。
        case loginRequired
    }

    /// サーバーが返したバージョン。まだ取得できていなければnil。
    public private(set) var serverVersion: String?
    /// ストリーミングの接続状態。まだ接続を開始していなければnil。
    public private(set) var streaming: StreamingState?
    /// その接続で購読しているストリーム。
    public private(set) var streamingSubscriptions: [StreamingSubscription] = []
    @ObservationIgnored private let rateLimit: RateLimitGate
    @ObservationIgnored private let features: FeatureAvailability
    @ObservationIgnored private let requestLog: RequestLog
    /// サーバーが処理できなかったため、送信を除外している画像形式。
    public let mediaFormats: UnprocessableMediaFormats

    public init(rateLimit: RateLimitGate, features: FeatureAvailability, requestLog: RequestLog, mediaFormats: UnprocessableMediaFormats) {
        self.rateLimit = rateLimit
        self.features = features
        self.requestLog = requestLog
        self.mediaFormats = mediaFormats
    }

    public func setServerVersion(_ version: String) {
        serverVersion = version
    }

    public func setStreaming(_ state: StreamingState, subscriptions: [StreamingSubscription]) {
        streaming = state
        streamingSubscriptions = subscriptions
    }

    /// ほかのコンポーネントが保持している状態を現時点で集約する。
    public func status() async -> Status {
        Status(
            pausedUntil: await rateLimit.pausedUntil,
            disabledFeatures: await features.disabled,
            recentFailures: requestLog.recentFailures,
            droppedCount: DecodingLog.droppedCount
        )
    }

    public struct Status: Sendable, Equatable {
        /// レート制限で自動通信を控えているときの再開時刻。
        public let pausedUntil: Date?
        public let disabledFeatures: [FeatureAvailability.Disabled]
        /// 新しい順。
        public let recentFailures: [RequestFailure]
        /// この起動中にデコードできず除外した、または表示できない行にした項目の数。
        public let droppedCount: Int
    }
}

extension ConnectionDiagnostics.StreamingState {
    public static func title(of state: Self?) -> String {
        switch state {
        case .connected: String(localized: "接続済み", bundle: .module, comment: "状態を表す文言。未取得（nil）の場合は未接続として表示する。")
        case .connecting, .polling: String(localized: "接続中", bundle: .module, comment: "状態を表す文言。未取得（nil）の場合は未接続として表示する。")
        case .stopped, .loginRequired, nil: String(localized: "未接続", bundle: .module, comment: "状態を表す文言。未取得（nil）の場合は未接続として表示する。")
        }
    }

    public static func note(of state: Self?) -> String? {
        switch state {
        case .polling: String(localized: "ポーリング中", bundle: .module, comment: "状態に添える補足。なければnil。")
        case .loginRequired: String(localized: "ログインが必要", bundle: .module, comment: "状態に添える補足。なければnil。")
        case .connected, .connecting, .stopped, nil: nil
        }
    }
}
