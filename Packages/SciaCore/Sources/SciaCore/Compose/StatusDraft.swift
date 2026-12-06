public import Foundation

/// 投稿する内容。
public struct StatusDraft: Sendable, Equatable {
    public var text: String
    /// 空なら注意書きなしで投稿する。
    public var spoilerText: String
    /// 注意書きの欄を出している。注意書きが空でも、添付があれば添付を閲覧注意にする。注意書きがあれば、falseでも出しているものとして扱う。
    /// Mastodonのweb UIと同じく、閲覧注意を注意書きの欄で兼ねるため。決まりはdocs/compose.mdの「閲覧注意」にある。
    public var hasSpoiler: Bool
    public var visibility: Status.Visibility
    /// サークルやリストのように、公開範囲に付けて選ぶ送り先。送り先のない公開範囲ではnil（docs/custom-visibility.md）。
    public var destination: AudienceDestination?
    /// glitch-socとHometownの、ほかのサーバーへ配送しない投稿にするか。nilなら送らず、サーバーに任せる。
    public var localOnly: Bool?
    /// 公開範囲を選び直すまで送れない。どちらが狭いか決められない公開範囲どうしをまとめたときなど、Sciaが選ぶとどこかで範囲が広がるとき。
    public var needsVisibilityChoice: Bool
    public let inReplyToID: String?
    /// 引用する投稿のID。Mastodonは引用と添付・投票を一緒に付けられない。
    public let quotedStatusID: String?
    /// 添付するメディア。この順番で投稿に並ぶ。
    public var attachments: [DraftAttachment]
    /// 付ける投票。付けなければnil。Mastodonは投票と添付を一緒に付けられない。
    public var poll: PollDraft?
    /// 再送しても二重に投稿されないよう、下書きごとに決めてサーバーに渡す。
    public let idempotencyKey: String
    /// 自分の投稿の編集なら、元の投稿から引き継ぐもの。新しい投稿ならnil。
    public let editing: StatusEditTarget?
    /// 予約する日時。すぐ投稿するならnil。編集では予約できない。
    public var scheduledAt: Date?
    /// 投稿の言語のコード。nilなら送らず、サーバーに任せる。決まりはdocs/compose.mdの「投稿の言語」にある。
    public var language: String?
    /// この投稿を引用できる人。nilなら送らず、サーバーに任せる。決まりはdocs/quote.mdの「引用できる人を決める」にある。
    public var quotePolicy: QuotePolicy?

    public init(
        text: String = "",
        spoilerText: String = "",
        hasSpoiler: Bool = false,
        visibility: Status.Visibility = .public,
        destination: AudienceDestination? = nil,
        localOnly: Bool? = nil,
        needsVisibilityChoice: Bool = false,
        inReplyToID: String? = nil,
        quotedStatusID: String? = nil,
        attachments: [DraftAttachment] = [],
        poll: PollDraft? = nil,
        idempotencyKey: String = UUID().uuidString,
        editing: StatusEditTarget? = nil,
        scheduledAt: Date? = nil,
        language: String? = nil,
        quotePolicy: QuotePolicy? = nil
    ) {
        self.text = text
        self.spoilerText = spoilerText
        self.hasSpoiler = hasSpoiler
        self.visibility = visibility
        self.destination = destination
        self.localOnly = localOnly
        self.needsVisibilityChoice = needsVisibilityChoice
        self.inReplyToID = inReplyToID
        self.quotedStatusID = quotedStatusID
        self.attachments = attachments
        self.poll = poll
        self.idempotencyKey = idempotencyKey
        self.editing = editing
        self.scheduledAt = scheduledAt
        self.language = language
        self.quotePolicy = quotePolicy
    }

    /// `base`の後ろに`incoming`を足した下書き。1つの投稿にまとめられなければ、その理由を投げる。決まりはdocs/compose.mdの「下書きを入れる」にある。
    /// どの項目もここで1つずつ入れる。構造体の中の初期化子は、すべての項目を入れないとビルドできないので、項目を足したらまとめ方も決めることになる。
    /// 理由が複数あれば、編集の制約、組み合わせの制約、両方にあって違う項目の順に1つを投げる。
    /// - Parameter prefersIncoming: 両方にあって違う項目は、`incoming`のほうを使う。空に戻した下書きに入れるとき、既定の言語などを渡された値で置き換えるために使う。
    public init(appending incoming: StatusDraft, to base: StatusDraft, prefersIncoming: Bool = false) throws(DraftMergeObstacle) {
        precondition(incoming.editing == nil, "編集はComposeModel.beginEditingで始める")
        var differing: DraftMergeObstacle.Item?
        // 違う項目は、ほかの制約を先に確かめるため、ひとまず`base`のほうを使う。
        func combined<Value: Equatable>(_ base: Value?, _ incoming: Value?, _ item: DraftMergeObstacle.Item) -> Value? {
            guard let base, let incoming, base != incoming else { return base ?? incoming }
            if prefersIncoming { return incoming }
            if differing == nil { differing = item }
            return base
        }
        let spoilerText = combined(base.spoilerText.isEmpty ? nil : base.spoilerText, incoming.spoilerText.isEmpty ? nil : incoming.spoilerText, .spoilerText)
        let inReplyToID = combined(base.inReplyToID, incoming.inReplyToID, .inReplyTo)
        let quotedStatusID = combined(base.quotedStatusID, incoming.quotedStatusID, .quotedStatus)
        let poll = combined(base.poll, incoming.poll, .poll)
        let scheduledAt = combined(base.scheduledAt, incoming.scheduledAt, .scheduledAt)
        let language = combined(base.language, incoming.language, .language)
        let quotePolicy = combined(base.quotePolicy, incoming.quotePolicy, .quotePolicy)
        // どちらが狭いか決められなければ、選び直すまで送れなくする（docs/custom-visibility.mdの「届く範囲を比べる」）。
        let reach = base.visibility.compareReach(to: incoming.visibility)
        let visibility = reach == .wider ? incoming.visibility : base.visibility
        // 送り先は、選んだ公開範囲の側のものにする。同じ公開範囲で送り先が違えば、まとめられない。
        let destination: AudienceDestination? = switch reach {
        case .same: combined(base.destination, incoming.destination, .destination)
        case .wider: incoming.destination
        case .narrower, .incomparable: base.destination
        }
        let localOnly: Bool? = base.localOnly == true || incoming.localOnly == true ? true : base.localOnly ?? incoming.localOnly
        let attachments = base.attachments + incoming.attachments
        // 編集では、公開範囲、返信先、引用元を変えられず、予約もできない。投票は元の投票をそのまま再送するので（`StatusEditTarget.poll`）、足せない。
        if base.editing != nil {
            if visibility != base.visibility || reach == .incomparable { throw .editingVisibility }
            if (incoming.inReplyToID ?? base.inReplyToID) != base.inReplyToID || (incoming.quotedStatusID ?? base.quotedStatusID) != base.quotedStatusID {
                throw .editingTarget
            }
            if (incoming.poll ?? base.poll) != base.poll { throw .editingPoll }
            if scheduledAt != nil { throw .editingSchedule }
        }
        // Mastodonは、返信と引用、引用と添付・投票、添付と投票を一緒に付けられない。
        if inReplyToID != nil && quotedStatusID != nil { throw .replyAndQuote }
        if quotedStatusID != nil && (!attachments.isEmpty || poll != nil) { throw .quoteWithMediaOrPoll }
        if !attachments.isEmpty && poll != nil { throw .mediaAndPoll }
        if let differing { throw .differs(differing) }
        self.text = incoming.text.isEmpty ? base.text : SharedQuote.appending(incoming.text, to: base.text)
        self.spoilerText = spoilerText ?? ""
        self.hasSpoiler = base.hasSpoiler || incoming.hasSpoiler
        self.visibility = visibility
        self.destination = destination
        self.localOnly = localOnly
        self.needsVisibilityChoice = base.needsVisibilityChoice || incoming.needsVisibilityChoice || reach == .incomparable
        self.inReplyToID = inReplyToID
        self.quotedStatusID = quotedStatusID
        self.attachments = attachments
        self.poll = poll
        self.idempotencyKey = base.idempotencyKey
        self.editing = base.editing
        self.scheduledAt = scheduledAt
        self.language = language
        self.quotePolicy = quotePolicy
    }

    /// 返信の下書き。返信先の投稿者と、その投稿でメンションされた相手を宛先に入れる。自分は入れない。
    /// 公開範囲は、Mastodonのweb UIと同じく、返信先と`defaultVisibility`のうち届く範囲が狭い方にする。
    /// サーバー独自の公開範囲の決め方は`replyVisibility(to:defaultVisibility:)`にある。
    public static func reply(to status: Status, myAccountID: String, defaultVisibility: Status.Visibility = .public) -> StatusDraft {
        let target = status.displayed
        var seen: Set<String> = []
        let recipients = ([(target.account.id, target.account.acct)] + target.mentions.map { ($0.id, $0.acct) })
            .filter { id, acct in id != myAccountID && seen.insert(acct).inserted }
            .map { "@\($0.1)" }
        let visibility = replyVisibility(to: target, defaultVisibility: defaultVisibility)
        return StatusDraft(
            text: recipients.isEmpty ? "" : recipients.joined(separator: " ") + " ",
            spoilerText: target.spoilerText,
            visibility: visibility ?? defaultVisibility,
            localOnly: target.localOnly == true ? true : nil,
            needsVisibilityChoice: visibility == nil,
            inReplyToID: target.id
        )
    }

    /// 返信を始めるときの公開範囲。選び直すまで送れないならnil（docs/custom-visibility.mdの「返信」）。
    /// - 返信先と同じ相手に届けるための公開範囲（限定投稿、限定公開、ローカルなど）は、既定のほうが狭いときだけ既定にし、ほかは返信先の値のまま送る。
    ///   Mastodonの4つに置き換えると、返信先と違う相手に届くため。kmyblueの限定投稿は`limited`のまま送ると、サーバーが返信先と同じ相手に届ける
    /// - Pleromaのリスト宛ての投稿には、メンションした相手のみで返信する。Pleromaは返信で`list`を受け付けず、どのリストかは投稿した本人にしか返らないため
    /// - そのほかは、返信先と既定のうち狭いほう。どちらが狭いか決められなければnil
    static func replyVisibility(to target: Status, defaultVisibility: Status.Visibility) -> Status.Visibility? {
        if target.visibility == .custom(.list) { return .direct }
        let reach = defaultVisibility.compareReach(to: target.visibility)
        if target.visibility.keepsReplyAudience {
            return reach == .narrower ? defaultVisibility : target.visibility
        }
        switch reach {
        case .same, .narrower: return defaultVisibility
        case .wider: return target.visibility
        case .incomparable: return nil
        }
    }

    /// 引用の下書き。ブーストなら元の投稿を引用する。宛先と注意書きは入れない。
    /// 公開範囲は、返信と同じく、引用元と`defaultVisibility`のうち届く範囲が狭い方にする。
    /// 引用元がフォロワー限定より狭いかサーバー独自の公開範囲なら、`maxVisibility(quoting:)`のフォロワー限定までにする。
    public static func quote(of status: Status, defaultVisibility: Status.Visibility = .public) -> StatusDraft {
        let target = status.displayed
        let localOnly: Bool? = target.localOnly == true ? true : nil
        let ceiling = maxVisibility(quoting: target) ?? target.visibility
        // Akkomaは、ローカルの投稿の引用をローカルでしか受け付けない。
        if ceiling == .custom(.local) {
            return StatusDraft(visibility: ceiling, localOnly: localOnly, quotedStatusID: target.id)
        }
        // どちらが狭いか決められなければ、選び直すまで送れなくする（docs/custom-visibility.mdの「届く範囲を比べる」）。
        let reach = defaultVisibility.compareReach(to: ceiling)
        return StatusDraft(
            visibility: reach == .wider ? ceiling : defaultVisibility,
            localOnly: localOnly,
            needsVisibilityChoice: reach == .incomparable,
            quotedStatusID: target.id
        )
    }

    /// 引用するときに選べる、いちばん広い公開範囲。制限がなければnil。
    /// Mastodonは、フォロワー限定の投稿の引用を、フォロワー限定（かそれより狭い範囲）でしか受け付けない。
    /// サーバー独自の公開範囲の投稿も、どこまで届くか分からないため、同じくフォロワー限定までにする。
    /// kmyblueのローカル公開とログインユーザーのみは、kmyblueがフォロワー限定の投稿の引用だけを狭めるので、制限しない。
    /// Akkomaのローカルの投稿は、ローカルでしか引用できない。
    /// https://docs.joinmastodon.org/client/quotes/#new-parameters-to-existing-endpoints
    public static func maxVisibility(quoting status: Status) -> Status.Visibility? {
        switch status.displayed.visibility {
        case .public, .unlisted: nil
        case .private, .direct, .unknown: .private
        case .custom(let custom):
            switch custom {
            case .publicUnlisted, .login: nil
            case .local: .custom(.local)
            case .mutual, .circle, .limited, .personal, .external, .unleakable, .list: .private
            }
        }
    }

    /// 送る`quote_approval_policy`。選んでいなければnilで、送らない。
    /// 公式のWebクライアントと同じく、サーバーがいつも`nobody`にする公開範囲では`nobody`を送る。
    public var sentQuotePolicy: QuotePolicy? {
        quotePolicy?.effective(for: visibility)
    }

    /// 添付を閲覧注意にする。注意書きの欄を出していて、添付があるとき。
    /// 添付のない投稿に付けても、Mastodonは何も隠さないので付けない（注意書きがあれば、サーバーが投稿を閲覧注意にする）。
    public var sensitive: Bool {
        (hasSpoiler || !spoilerText.isEmpty) && !attachments.isEmpty
    }

    /// サーバーと同じ数え方での文字数。
    public func length(charactersReservedPerURL: Int) -> Int {
        StatusLength.count(text: text, spoilerText: spoilerText, charactersReservedPerURL: charactersReservedPerURL)
    }

    /// 投稿の`media_ids[]`に並べるサーバー側のID。添付ファイルが1つでも済んでいなければnil。
    public var mediaIDs: [String]? {
        var ids: [String] = []
        for attachment in attachments {
            guard attachment.isReady, let serverID = attachment.serverID else { return nil }
            ids.append(serverID)
        }
        return ids
    }

    /// 予約した投稿を再投稿する下書き。予約したときに送った内容を戻す。決まりはdocs/compose.mdの「投稿欄に戻して再投稿する」にある。
    /// 添付は、アップロードの済んだ添付として並べる。元の予約に付いたまま新しい投稿に付け直せるので、元の予約は送れたあとに取り消す。
    /// 公開範囲を送っていない予約では、`defaultVisibility`にする。
    /// - Parameter myAccountID: 予約したアカウントのID。Fedibirdは相互フォローの予約のサークルに、自分のアカウントを入れて返す。
    public static func rewrite(of scheduled: ScheduledStatus, defaultVisibility: Status.Visibility = .public, myAccountID: String? = nil) -> StatusDraft {
        let params = scheduled.params
        // Pleromaは、リスト宛ての予約を送ったときの`list:<ID>`のまま返す。
        let listID = params.visibility.flatMap { visibility -> String? in
            guard case .unknown(let rawValue) = visibility, rawValue.hasPrefix("list:") else { return nil }
            return String(rawValue.dropFirst("list:".count))
        }
        let isMutual = params.circleID != nil && params.circleID == myAccountID
        let attachments = scheduled.mediaAttachments.map { attachment in
            DraftAttachment(state: .uploaded(attachment), description: attachment.description ?? "")
        }
        return StatusDraft(
            text: params.text,
            spoilerText: params.spoilerText,
            hasSpoiler: !params.spoilerText.isEmpty || (params.sensitive && !attachments.isEmpty),
            visibility: listID.map { _ in .custom(.list) } ?? (isMutual ? .custom(.mutual) : nil) ?? params.visibility ?? defaultVisibility,
            destination: listID.map { AudienceDestination(kind: .list, id: $0) } ?? (isMutual ? nil : params.circleID.map { AudienceDestination(kind: .circle, id: $0) }),
            localOnly: params.localOnly,
            inReplyToID: params.inReplyToID,
            quotedStatusID: params.quotedStatusID,
            attachments: attachments,
            poll: params.poll,
            scheduledAt: scheduled.scheduledAt,
            language: params.language,
            quotePolicy: params.quotePolicy
        )
    }

    /// 公開範囲と、要るなら送り先を選んである。
    public var hasChosenAudience: Bool {
        !needsVisibilityChoice && (destination.map { $0.id != nil } ?? true)
    }

    /// 送る`visibility`。Pleromaのリストは`list:<ID>`で送る。
    public var sentVisibility: Status.Visibility {
        if visibility == .custom(.list), let id = destination?.id { return .unknown("list:\(id)") }
        return visibility
    }

    /// 送る`circle_id`。kmyblueもFedibirdも、サークルはこの名前で受け付ける。
    public var sentCircleID: String? {
        destination?.kind == .circle ? destination?.id : nil
    }

    /// 送れる内容になっている。`canSubmit`に加え、全部の添付のアップロードと代替テキストの送信が済んでいる。
    public func canPost(maxCharacters: Int, charactersReservedPerURL: Int, maxMediaAttachments: Int, pollLimits: PollLimits = .mastodonDefault) -> Bool {
        canSubmit(maxCharacters: maxCharacters, charactersReservedPerURL: charactersReservedPerURL, maxMediaAttachments: maxMediaAttachments, pollLimits: pollLimits)
            && mediaIDs != nil
    }

    /// 添付の準備が済むのを待てば送れる内容になっている。決まりはdocs/compose.mdの「メディアの準備を待って送る」にある。
    /// 本文が空白だけでも、メディアを添付しているか引用していれば送れる（Mastodonは`media_ids`か引用があれば`status`を省ける）。投票では省けない。
    /// 添付ファイルは、上限の数以内で、失敗したものがないときだけ送れる。送っている途中と変換を待っている途中のものは、済むのを待てばよい。
    /// 投票は、サーバーが受け付ける内容で、添付と一緒でないときだけ送れる。
    /// 引用は、添付も投票もないときだけ送れる。
    public func canSubmit(maxCharacters: Int, charactersReservedPerURL: Int, maxMediaAttachments: Int, pollLimits: PollLimits = .mastodonDefault) -> Bool {
        hasChosenAudience
            && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || quotedStatusID != nil)
            && (quotedStatusID == nil || (attachments.isEmpty && poll == nil))
            && length(charactersReservedPerURL: charactersReservedPerURL) <= maxCharacters
            && attachments.count <= maxMediaAttachments
            && !attachments.contains { if case .failed = $0.state { true } else { false } }
            && poll.map { $0.isValid(limits: pollLimits) && attachments.isEmpty } ?? true
    }
}

/// Mastodonの`StatusLengthValidator`と同じく、注意書きと本文を合わせた書記素クラスタの数を数える。
/// 本文中のURLは決まった文字数、`@user@domain`のメンションは`@user`の分だけ数える。
///
/// サーバーはtwitter-textでURLとメンションを抜き出すが、ここでは正規表現で近似する。URLの末尾の句読点や括弧の扱いなど、
/// twitter-textの細かい規則とずれる場合は、上限の付近で数え方が数文字違うことがある。超えた分はサーバーが422で拒むため、
/// 規則を移植する手間に見合わないと判断している。
/// https://github.com/mastodon/mastodon/blob/main/app/validators/status_length_validator.rb
public enum StatusLength {
    public static func count(text: String, spoilerText: String, charactersReservedPerURL: Int) -> Int {
        spoilerText.count + countable(text, charactersReservedPerURL: charactersReservedPerURL).count
    }

    /// MastodonのAccount::MENTION_REと同じ形。
    private static let mentionPattern = regex(#"(?<![=/\w])@([a-z0-9_]+(?:[a-z0-9_.-]+[a-z0-9_]+)?)(?:@[\w.-]+\w+)?"#, options: [.caseInsensitive])

    private static func countable(_ text: String, charactersReservedPerURL: Int) -> String {
        let placeholder = String(repeating: "x", count: charactersReservedPerURL)
        var result = text
        for range in StatusURLs.ranges(in: text).reversed() {
            result.replaceSubrange(range, with: placeholder)
        }
        let mentions = mentionPattern.matches(in: result, range: NSRange(result.startIndex..., in: result))
        for match in mentions.reversed() {
            guard let range = Range(match.range, in: result), let username = Range(match.range(at: 1), in: result) else { continue }
            result.replaceSubrange(range, with: "@" + result[username])
        }
        return result
    }
}

/// 本文の中のURL。サーバーはtwitter-textでURLを抜き出すが、`StatusLength`と同じ理由で正規表現で近似する。
public enum StatusURLs {
    private static let pattern = regex(#"https?://[^\s<>"]+"#)

    /// 本文に出てくる順の、URLの範囲。文末の句読点はURLに含めない。
    /// MastodonのUTS #58と同じく、URLの中に対になる開き括弧のない閉じ括弧が来たら、その前でURLを終える。`「URL」`と書いたときに、閉じ括弧から後ろをURLにしないため。
    /// 閉じ括弧で切ったときは、切ったところから探し直す。`「URL」「URL」`のように空白なしで並べた後ろのURLも見つけるため。
    public static func ranges(in text: String) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let match = pattern.firstMatch(in: text, range: NSRange(searchStart..., in: text)),
              let matched = Range(match.range, in: text) {
            let end = closingBracketEnd(of: text[matched])
            let range = matched.lowerBound ..< end
            let trailing = text[range].reversed().prefix { ".,:;!?".contains($0) }.count
            result.append(range.lowerBound..<text.index(range.upperBound, offsetBy: -trailing))
            // 切ったなら閉じ括弧から、切らなければマッチの終わりから探す。閉じ括弧はURLの先頭にならないので、同じところで止まらない。
            searchStart = end < matched.upperBound ? end : matched.upperBound
        }
        return result
    }

    // 本文の文字を調べるための対応表で、画面に出す文言ではない。
    // scialint:disable unlocalized_text
    /// 閉じ括弧から、対になる開き括弧。UnicodeのBidi_Paired_Bracketのうち、本文で使いそうなもの。
    private static let openingBrackets: [Character: Character] = [
        ")": "(", "]": "[", "}": "{", "）": "（", "］": "［", "｝": "｛", "｠": "｟",
        "」": "「", "』": "『", "】": "【", "〕": "〔", "〗": "〖", "〙": "〘", "〛": "〚", "〉": "〈", "》": "《",
    ]
    // scialint:enable unlocalized_text
    private static let openings = Set(openingBrackets.values)

    /// 対になる開き括弧のない閉じ括弧の位置。なければ終わり。
    private static func closingBracketEnd(of url: Substring) -> String.Index {
        var stack: [Character] = []
        for index in url.indices {
            let character = url[index]
            if openings.contains(character) {
                stack.append(character)
            } else if let opening = openingBrackets[character] {
                guard stack.last == opening else { return index }
                stack.removeLast()
            }
        }
        return url.endIndex
    }
}

// パターンは固定の文字列で、組み立てに失敗するのは書き間違えたときだけなので、起動時に止める。
private func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
    do {
        return try NSRegularExpression(pattern: pattern, options: options)
    } catch {
        preconditionFailure("正規表現が不正です: \(pattern)")
    }
}

/// 2つの下書きを1つの投稿にまとめられない理由（`StatusDraft.init(appending:to:prefersIncoming:)`）。
public enum DraftMergeObstacle: Error, Equatable, Sendable {
    /// 編集している投稿の公開範囲が変わる。
    case editingVisibility
    /// 編集している投稿の返信先か引用元が変わる。
    case editingTarget
    /// 編集している投稿に投票を足す。
    case editingPoll
    /// 編集している投稿を予約する。
    case editingSchedule
    case replyAndQuote
    case quoteWithMediaOrPoll
    case mediaAndPoll
    /// 両方にあって違う項目。
    case differs(Item)

    /// 両方にあると、1つにまとめられない項目。
    public enum Item: Equatable, Sendable {
        case spoilerText, inReplyTo, quotedStatus, poll, scheduledAt, language, quotePolicy, destination
    }
}
