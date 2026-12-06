import Foundation
import OSLog

// 違和感レポート（デバッグ版だけの画面）で開発者が読む文なので、カタログに入れない。
// scialint:disable unlocalized_text

/// 違和感レポートで「直前に何をしたか」を組み立てるために、ログに残すユーザーの操作。
/// ログの本文は`名前 引数...`の形で書き、`OperationTimeline`が読み戻して文章にする。
public enum UserAction: Sendable, Equatable {
    case selectTab(String)
    /// 選んでいるタブをもう一度選択した。
    case reselectTab(String)
    /// 指でタイムラインを動かし、止まった。
    case scroll(ScrollRecord)
    /// ステータスバーを選択して最上部へ動かした。
    case scrollToTop(screen: String)
    case tapNewArrivals(screen: String)
    case tapGap(screen: String)
    /// メニューを出した。開き方（タップか長押しか）と対象（投稿、リンク、メディア、ユーザーなど）は記録しない。
    case openMenu(screen: String)
    case openViewer(count: Int, index: Int)
    case closeViewer(ViewerClose)
    case openProfile
    /// 人のリスト（お気に入りした人、ブーストした人、フォロー、フォロワー）を開いた。
    case openAccountList
    /// 投稿の行を選択して、スレッドを開いた。
    case openThread(screen: String)
    case reply
    /// 投稿のメニューで、投稿を引用して書き始めた。
    case quote
    /// ユーザーのメニューで、投稿欄にメンションを入れた。
    case mention
    /// ハッシュタグのメニューで、投稿欄にハッシュタグを入れた。
    case addHashtagToCompose
    case toggleFavourite
    case toggleReblog
    case dismissNotification
    case togglePin
    case toggleConversationMute
    case toggleBookmark
    /// まとめて行う操作のために、タイムラインで投稿を選び始めた。
    case beginPostSelection(screen: String)
    /// 選んだ投稿のまとめてブーストを始めた。
    case batchReblog
    /// 選んだ投稿のまとめて共有を始めた。
    case batchShare
    case vote
    case refreshPoll
    case openEditHistory
    case editStatus
    case deleteStatus
    /// 投稿を引用した投稿のタイムラインを開いた。
    case openQuotes
    /// 自分の投稿を引用できる人を変えた。
    case setQuotePolicy
    /// 自分の投稿への引用を取り消した。
    case revokeQuote
    case redraftStatus
    case expandCompose
    case submitPost
    case enterForeground
    case enterBackground

    public enum ViewerClose: String, Sendable {
        case drag
        case button
    }

    public static let logCategory = "action"

    public var logMessage: String {
        switch self {
        case .selectTab(let tab): "tab.select \(tab)"
        case .reselectTab(let tab): "tab.reselect \(tab)"
        case .scroll(let record):
            "scroll \(record.screen) \(record.direction.rawValue) \(Self.number(record.pages)) \(Self.number(record.duration)) \(record.hitches.droppedFrames) \(Self.number(record.hitches.hitchTime, digits: 3))"
        case .scrollToTop(let screen): "scroll.top \(screen)"
        case .tapNewArrivals(let screen): "newArrivals.tap \(screen)"
        case .tapGap(let screen): "gap.tap \(screen)"
        case .openMenu(let screen): "menu.open \(screen)"
        case .openViewer(let count, let index): "viewer.open \(count) \(index)"
        case .closeViewer(let method): "viewer.close \(method.rawValue)"
        case .openProfile: "profile.open"
        case .openAccountList: "accountList.open"
        case .openThread(let screen): "thread.open \(screen)"
        case .reply: "status.reply"
        case .quote: "status.quote"
        case .mention: "user.mention"
        case .addHashtagToCompose: "hashtag.addToCompose"
        case .toggleFavourite: "status.favourite"
        case .toggleReblog: "status.reblog"
        case .dismissNotification: "notification.dismiss"
        case .togglePin: "status.pin"
        case .toggleConversationMute: "status.muteConversation"
        case .toggleBookmark: "status.bookmark"
        case .beginPostSelection(let screen): "selection.begin \(screen)"
        case .batchReblog: "selection.reblog"
        case .batchShare: "selection.share"
        case .vote: "poll.vote"
        case .refreshPoll: "poll.refresh"
        case .openEditHistory: "status.editHistory"
        case .editStatus: "status.edit"
        case .deleteStatus: "status.delete"
        case .openQuotes: "status.quotes.open"
        case .setQuotePolicy: "status.quotePolicy.set"
        case .revokeQuote: "status.quote.revoke"
        case .redraftStatus: "status.redraft"
        case .expandCompose: "compose.expand"
        case .submitPost: "compose.submit"
        case .enterForeground: "app.foreground"
        case .enterBackground: "app.background"
        }
    }

    /// `logMessage`から読み戻す。知らない名前や引数の数が合わないものはnilにする。
    public init?(logMessage: String) {
        let parts = logMessage.split(separator: " ").map(String.init)
        guard let name = parts.first else { return nil }
        let args = Array(parts.dropFirst())
        switch (name, args.count) {
        case ("tab.select", 1): self = .selectTab(args[0])
        case ("tab.reselect", 1): self = .reselectTab(args[0])
        case ("scroll", 6):
            guard let direction = ScrollRecord.Direction(rawValue: args[1]),
                  let pages = Double(args[2]),
                  let duration = Double(args[3]),
                  let droppedFrames = Int(args[4]),
                  let hitchTime = Double(args[5])
            else { return nil }
            self = .scroll(ScrollRecord(
                screen: args[0],
                direction: direction,
                pages: pages,
                duration: duration,
                hitches: HitchCounter.Summary(droppedFrames: droppedFrames, hitchTime: hitchTime)
            ))
        case ("scroll.top", 1): self = .scrollToTop(screen: args[0])
        case ("newArrivals.tap", 1): self = .tapNewArrivals(screen: args[0])
        case ("gap.tap", 1): self = .tapGap(screen: args[0])
        case ("menu.open", 1): self = .openMenu(screen: args[0])
        case ("viewer.open", 2):
            guard let count = Int(args[0]), let index = Int(args[1]) else { return nil }
            self = .openViewer(count: count, index: index)
        case ("viewer.close", 1):
            guard let method = ViewerClose(rawValue: args[0]) else { return nil }
            self = .closeViewer(method)
        case ("profile.open", 0): self = .openProfile
        case ("accountList.open", 0): self = .openAccountList
        case ("thread.open", 1): self = .openThread(screen: args[0])
        case ("status.reply", 0): self = .reply
        case ("status.quote", 0): self = .quote
        case ("user.mention", 0): self = .mention
        case ("hashtag.addToCompose", 0): self = .addHashtagToCompose
        case ("status.favourite", 0): self = .toggleFavourite
        case ("status.reblog", 0): self = .toggleReblog
        case ("notification.dismiss", 0): self = .dismissNotification
        case ("status.pin", 0): self = .togglePin
        case ("status.muteConversation", 0): self = .toggleConversationMute
        case ("status.bookmark", 0): self = .toggleBookmark
        case ("selection.begin", 1): self = .beginPostSelection(screen: args[0])
        case ("selection.reblog", 0): self = .batchReblog
        case ("selection.share", 0): self = .batchShare
        case ("poll.vote", 0): self = .vote
        case ("poll.refresh", 0): self = .refreshPoll
        case ("status.editHistory", 0): self = .openEditHistory
        case ("status.edit", 0): self = .editStatus
        case ("status.delete", 0): self = .deleteStatus
        case ("status.quotes.open", 0): self = .openQuotes
        case ("status.quotePolicy.set", 0): self = .setQuotePolicy
        case ("status.quote.revoke", 0): self = .revokeQuote
        case ("status.redraft", 0): self = .redraftStatus
        case ("compose.expand", 0): self = .expandCompose
        case ("compose.submit", 0): self = .submitPost
        case ("app.foreground", 0): self = .enterForeground
        case ("app.background", 0): self = .enterBackground
        default: return nil
        }
    }

    /// 違和感レポートに残すため、infoレベルで書く。
    public func record() {
        Logger(subsystem: SciaLog.subsystem, category: Self.logCategory).info("\(logMessage, privacy: .public)")
    }

    /// 違和感レポートの操作のリストに出す、人が読む説明。
    public var summary: String {
        switch self {
        case .selectTab(let tab): "\(Self.screenName(tab))のタブを選んだ"
        case .reselectTab(let tab): "\(Self.screenName(tab))のタブをもう一度選んだ"
        case .scroll(let record): Self.summary(of: record)
        case .scrollToTop(let screen): "ステータスバーをタップして\(Self.screenName(screen))の最上部へ戻った"
        case .tapNewArrivals(let screen): "\(Self.screenName(screen))の新着ボタンをタップした"
        case .tapGap(let screen): "\(Self.screenName(screen))の読み込んでいない部分をタップした"
        case .openMenu(let screen): "\(Self.screenName(screen))でメニューを開いた"
        case .openViewer(let count, let index): count == 1 ? "メディアをビューアで開いた" : "\(count)件のメディアの\(index + 1)件目をビューアで開いた"
        case .closeViewer(.drag): "ビューアをドラッグして閉じた"
        case .closeViewer(.button): "ビューアを閉じた"
        case .openProfile: "プロフィールを開いた"
        case .openAccountList: "人のリストを開いた"
        case .openThread(let screen): "\(Self.screenName(screen))で投稿をタップしてスレッドを開いた"
        case .reply: "投稿への返信を書き始めた"
        case .quote: "投稿を引用して書き始めた"
        case .mention: "投稿欄にメンションを入れた"
        case .addHashtagToCompose: "投稿欄にハッシュタグを入れた"
        // 投稿への操作と投稿は通信の前に記録するため、失敗した場合や応答を待つ間もあるので、成功したとは書かない。
        case .toggleFavourite: "投稿のお気に入りをタップした"
        case .toggleReblog: "投稿のブーストをタップした"
        case .dismissNotification: "通知の削除を選んだ"
        case .togglePin: "投稿のプロフィールへの固定をタップした"
        case .toggleConversationMute: "投稿の会話のミュートをタップした"
        case .toggleBookmark: "投稿のブックマークをタップした"
        case .beginPostSelection(let screen): "\(Self.screenName(screen))で投稿を選び始めた"
        case .batchReblog: "選んだ投稿のまとめてブーストを始めた"
        case .batchShare: "選んだ投稿のまとめて共有を始めた"
        case .vote: "投票の「投票」をタップした"
        case .refreshPoll: "投票の「更新」をタップした"
        case .openEditHistory: "投稿の編集履歴を開いた"
        case .editStatus: "自分の投稿の編集を選んだ"
        case .deleteStatus: "自分の投稿の削除を決めた"
        case .openQuotes: "投稿を引用した投稿のタイムラインを開いた"
        case .setQuotePolicy: "自分の投稿を引用できる人を変えた"
        case .revokeQuote: "自分の投稿への引用の取り消しを決めた"
        case .redraftStatus: "自分の投稿の削除して再投稿を選んだ"
        case .expandCompose: "投稿欄を広げた"
        case .submitPost: "投稿を送った"
        case .enterForeground: "アプリに戻った"
        case .enterBackground: "アプリを離れた"
        }
    }

    private static func summary(of record: ScrollRecord) -> String {
        let direction = record.direction == .down ? "下" : "上"
        var details = [String(format: "%.1f秒", record.duration)]
        if record.hitches.droppedFrames > 0 {
            details.append("落ちたフレーム\(record.hitches.droppedFrames)・計\(Int((record.hitches.hitchTime * 1000).rounded()))ms")
        }
        return "\(screenName(record.screen))を\(direction)へ\(String(format: "%.1f", record.pages))画面分スクロールした（\(details.joined(separator: "、"))）"
    }

    /// ログの本文に書く数値。端末の地域の設定で小数点が変わらないよう、`String(format:)`で書く。
    private static func number(_ value: Double, digits: Int = 2) -> String {
        String(format: "%.\(digits)f", value)
    }

    private static func screenName(_ id: String) -> String {
        switch id {
        case "home", "timeline": "ホーム"
        case "notifications": "通知"
        case "profile": "プロフィール"
        case "thread": "スレッド"
        case "emojiPalette": "絵文字のパレット"
        case "symbolPicker": "アイコンのピッカー"
        default: id
        }
    }
}
