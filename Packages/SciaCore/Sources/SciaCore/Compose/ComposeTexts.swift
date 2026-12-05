import Foundation

/// 投稿欄の本文の上に出すラベル。返信なら返信先、引用なら引用元、編集なら編集していること（返信の編集なら返信先も）を書く。
/// 編集では返信先を変えられないので、返信先のラベルは出さず、編集のラベルにまとめる。返信、引用、編集で1つのラベルを使う。
public struct ComposeContextChip: Equatable, Sendable {
    public let title: String
    public let symbolName: String
    /// ラベルを選択すると何が起きるかの、読み上げのヒント。選択しても見せるものがなければ空。
    public let hint: String
    /// ラベルを外すボタンの名前。
    public let clearLabel: String
}

extension ComposeModel {
    /// 本文の上に出すラベル。新しい投稿を書いていればnil。
    public var contextChip: ComposeContextChip? {
        if let title = redraftChipTitle {
            // 削除したあとは、選択しても見せる元の投稿がない。
            let deleted = redraft?.mayHaveDeleted == true
            return ComposeContextChip(title: title, symbolName: "square.and.pencil", hint: deleted ? "" : String(localized: "タイムラインの元の投稿を表示します。", bundle: .module), clearLabel: String(localized: "再投稿をやめる", bundle: .module))
        }
        if let title = rewriteChipTitle {
            return ComposeContextChip(title: title, symbolName: "pencil", hint: String(localized: "予約投稿を表示します。", bundle: .module), clearLabel: String(localized: "再投稿をやめる", bundle: .module))
        }
        if let title = editChipTitle {
            return ComposeContextChip(title: title, symbolName: "pencil", hint: String(localized: "タイムライン上の編集中の投稿を表示します。", bundle: .module), clearLabel: String(localized: "編集をやめる", bundle: .module))
        }
        if let quoteTarget {
            let acct = "@\(quoteTarget.displayed.account.acct)"
            return ComposeContextChip(title: String(localized: "\(acct)の投稿を引用", bundle: .module), symbolName: "quote.bubble.fill", hint: String(localized: "タイムラインの引用元の投稿を表示します。", bundle: .module), clearLabel: String(localized: "引用をやめる", bundle: .module))
        }
        guard let replyTo else { return nil }
        return ComposeContextChip(title: ReplyLabel.toAccount(acct: replyTo.displayed.account.acct).title, symbolName: "arrowshape.turn.up.left.fill", hint: String(localized: "タイムラインの返信先の投稿を表示します。", bundle: .module), clearLabel: String(localized: "返信をやめる", bundle: .module))
    }

    public var sendButtonTitle: String {
        switch (isWaitingForMedia, scheduledAt != nil) {
        case (true, true): String(localized: "予約をやめる", bundle: .module, comment: "投稿ボタンの名前。予約している間は予約に、メディアの準備を待っている間は、選択すると待つのをやめることが分かる名前にする。")
        case (true, false): String(localized: "投稿をやめる", bundle: .module, comment: "投稿ボタンの名前。予約している間は予約に、メディアの準備を待っている間は、選択すると待つのをやめることが分かる名前にする。")
        case (false, true): String(localized: "予約", bundle: .module, comment: "投稿ボタンの名前。予約している間は予約に、メディアの準備を待っている間は、選択すると待つのをやめることが分かる名前にする。")
        case (false, false): String(localized: "投稿", bundle: .module, comment: "投稿ボタンの名前。予約している間は予約に、メディアの準備を待っている間は、選択すると待つのをやめることが分かる名前にする。")
        }
    }

    public var remainingCharactersLabel: String {
        String(localized: "残り\(remainingCharacters)文字", bundle: .module, comment: "残りの文字数の読み上げ。")
    }
}

extension ComposeAttachmentStatus {
    public var title: String? {
        switch self {
        case .exporting: String(localized: "書き出し中", bundle: .module, comment: "添付の状態の文言。付けられる状態ではnil。ビューアのチップ（`Notice.draftStatus`）と同じ文言にする。")
        case .uploading: String(localized: "アップロード中", bundle: .module, comment: "添付の状態の文言。付けられる状態ではnil。ビューアのチップ（`Notice.draftStatus`）と同じ文言にする。")
        case .processing: String(localized: "サーバーで処理中", bundle: .module, comment: "添付の状態の文言。付けられる状態ではnil。ビューアのチップ（`Notice.draftStatus`）と同じ文言にする。")
        case .ready: nil
        case .sendingDescription: String(localized: "代替テキストを送信中", bundle: .module, comment: "添付の状態の文言。付けられる状態ではnil。ビューアのチップ（`Notice.draftStatus`）と同じ文言にする。")
        case .failed: String(localized: "アップロードできませんでした", bundle: .module, comment: "添付の状態の文言。付けられる状態ではnil。ビューアのチップ（`Notice.draftStatus`）と同じ文言にする。")
        case .descriptionFailed: String(localized: "代替テキストを送信できませんでした", bundle: .module, comment: "添付の状態の文言。付けられる状態ではnil。ビューアのチップ（`Notice.draftStatus`）と同じ文言にする。")
        }
    }

    /// 進捗を割合で出す状態か。
    public var showsProgress: Bool {
        self == .exporting || self == .uploading
    }

    /// 添付の読み上げの値。送信中は、進捗の割合を続ける。
    public func accessibilityValue(progress: Double?) -> String? {
        guard let title else { return nil }
        guard showsProgress, let percent = progress.flatMap(Notice.percentText(of:)) else { return title }
        return TextLists.joined([title, percent])
    }
}

/// 投稿欄と、投稿欄から開く画面（補完の候補、投票の欄、絵文字のパレット、画像の切り抜き、投稿の言語）の文言。
public enum ComposeTexts {
    public static func redraftDestinationLost(_ kind: AudienceDestination.Kind) -> String {
        let name = destinationName(kind)
        return String(localized: "サーバーが送り先の\(name)の情報を返していないため、再投稿には\(name)を選び直す必要があります。", bundle: .module, comment: "削除して再投稿で、送り先のサークルやリストを引き継げないときに、始める前の確認に足す文（docs/custom-visibility.mdの「削除して再投稿」）。")
    }

    public static let visibilityUnselected = String(localized: "公開範囲を選択", bundle: .module, comment: "公開範囲を選び直すまで送れないときの、公開範囲のボタンの名前。")
    public static let localOnly = String(localized: "ローカル限定", bundle: .module, comment: "glitch-socとHometownの、ほかのサーバーへ配送しない投稿にするオン・オフ。名前はglitch-socのweb UIに合わせる。")

    public static func destinationUnselected(_ kind: AudienceDestination.Kind) -> String {
        String(localized: "\(destinationName(kind))を選択", bundle: .module, comment: "サークルやリストを選ぶまで送れないときの、公開範囲のボタンの名前。")
    }

    public static func destinationsEmpty(_ kind: AudienceDestination.Kind) -> String {
        String(localized: "\(destinationName(kind))がありません", bundle: .module, comment: "サークルやリストが1つもないときの、メニューの項目。")
    }

    public static let destinationsLoadFailed = String(localized: "読み込めませんでした", bundle: .module, comment: "サークルやリストを読めなかったときの、メニューの項目。")

    public static func destinationName(_ kind: AudienceDestination.Kind) -> String {
        switch kind {
        case .circle: String(localized: "サークル", bundle: .module, comment: "サークルやリストの呼び方。")
        case .list: String(localized: "リスト", bundle: .module, comment: "サークルやリストの呼び方。")
        }
    }

    public static let cancel = String(localized: "キャンセル", bundle: .module)
    public static let done = String(localized: "完了", bundle: .module)
    public static let retry = String(localized: "再試行", bundle: .module)
    public static let delete = String(localized: "削除", bundle: .module)

    public static let composerLabel = String(localized: "投稿欄", bundle: .module, comment: "書いていないときの1行の読み上げのラベル。")
    public static let textPlaceholder = String(localized: "いまどうしてる？", bundle: .module, comment: "本文の入力欄のプレースホルダー。")
    public static let textLabel = String(localized: "本文", bundle: .module)
    public static let send = String(localized: "投稿", bundle: .module)
    public static let add = String(localized: "追加", bundle: .module, comment: "ボタンの並びに入らない項目を出す＋のボタン。")
    public static let collapse = String(localized: "元の大きさに戻す", bundle: .module)
    public static let backToKeyboard = String(localized: "キーボードに戻る", bundle: .module, comment: "絵文字のパレットやメディアのピッカーを出している間に、同じ項目の代わりに出す、閉じてキーボードに戻る項目。")
    public static let crop = String(localized: "トリミング", bundle: .module)
    public static let sendAsGIF = String(localized: "GIFとして送る", bundle: .module, comment: "音声のある動画の音声を消して送る項目。Mastodonは音声のない動画をGIFとして扱うので、「音声を消す」ではなく、送ったあとの姿で書く。")

    /// 広げるボタンの名前。
    public static func expandToggle(isExpanded: Bool) -> String {
        isExpanded ? collapse : ComposeToolItem.expand.title
    }

    public static let switchToCurrentAccount = String(localized: "今のアカウントで投稿する", bundle: .module, comment: "書いているほかのアカウントの行を消して、今のアカウントに戻すボタン。")
    public static let accountLocked = String(localized: "編集や再投稿中は変更できません", bundle: .module, comment: "編集や再投稿中に、投稿するアカウントのメニューに添える、変更できない理由。")

    public static func writingAs(username: String) -> String {
        String(localized: "@\(username)で投稿", bundle: .module, comment: "書いているほかのアカウントの行。")
    }

    public static let unavailableWithQuote = String(localized: "引用とは同時に付けられません", bundle: .module, comment: "無効の項目に添える理由。")
    public static let unavailableWithPoll = String(localized: "投票とは同時に付けられません", bundle: .module)
    public static let unavailableWithMedia = String(localized: "メディアとは同時に付けられません", bundle: .module)
    public static let unavailableInEdit = String(localized: "編集では付けられません", bundle: .module)
    public static let noURLInText = String(localized: "本文にURLがありません", bundle: .module, comment: "リンクにタイトルを付ける項目の、本文にURLがないときの理由。")

    public static let spoilerMarksMediaSensitive = String(localized: "添付も閲覧注意にします", bundle: .module, comment: "添付があるときに、注意書きの項目に添える説明。")
    public static let spoilerSensitiveValue = String(localized: "添付も閲覧注意", bundle: .module, comment: "閲覧注意にしているときの、注意書きのボタンの読み上げの値。")

    public static func spoilerPlaceholder(hasAttachments: Bool) -> String {
        hasAttachments ? String(localized: "注意書き（空なら閲覧注意だけ）", bundle: .module, comment: "注意書きの欄のプレースホルダー。添付があると、空の注意書きでも閲覧注意になるので、空のまま出している意味が分かるよう、プレースホルダーを変える。") : ComposeToolItem.spoiler.title
    }

    public static func spoilerClearLabel(isSensitive: Bool) -> String {
        isSensitive ? String(localized: "注意書きと閲覧注意を外す", bundle: .module, comment: "注意書きの欄を外すボタン。") : String(localized: "注意書きを外す", bundle: .module, comment: "注意書きの欄を外すボタン。")
    }

    public static func quotePolicyMenuTitle(isFixed: Bool) -> String {
        isFixed ? String(localized: "引用できる人（この公開範囲では選べません）", bundle: .module, comment: "公開範囲のメニューの中の、引用できる人の見出し。公開範囲で決まっていて選べなければ、そう添える。") : String(localized: "引用できる人", bundle: .module, comment: "公開範囲のメニューの中の、引用できる人の見出し。公開範囲で決まっていて選べなければ、そう添える。")
    }

    public static func quotePolicyValue(_ title: String) -> String {
        String(localized: "引用できる人: \(title)", bundle: .module, comment: "公開範囲や＋のボタンの読み上げの値に続ける、引用できる人。")
    }

    public static func languageValue(_ name: String) -> String {
        String(localized: "言語: \(name)", bundle: .module, comment: "＋のボタンの読み上げの値に入れる、選んでいる言語。")
    }

    public static let scheduleDate = String(localized: "予約の日時", bundle: .module)
    public static let cancelSchedule = String(localized: "予約をやめる", bundle: .module)

    /// 予約の行。日時を選択できるラベルにし、続く文を添えるので、日時の範囲を添える。
    public static func scheduledPost(date: String) -> PostTexts.EmphasizedText {
        let text = String(localized: "\(date)に投稿", bundle: .module)
        let start = text.range(of: date)?.lowerBound ?? text.startIndex
        return PostTexts.EmphasizedText(text: text, emphasis: start..<text.index(start, offsetBy: date.count))
    }

    public static func postFailedTitle(isScheduled: Bool) -> String {
        isScheduled ? String(localized: "予約できませんでした", bundle: .module, comment: "送れなかったときのアラートのタイトル。") : String(localized: "投稿できませんでした", bundle: .module, comment: "送れなかったときのアラートのタイトル。")
    }

    /// - Parameters:
    ///   - chipTitle: 本文の上のラベル（返信先など）。
    ///   - onlyImages: 添付がどれも画像か。
    ///   - hasFailedAttachment: 送れなかった添付があるか。
    ///   - scheduledDate: 予約している日時の読み上げ。予約していなければnil。
    ///   - text: 本文。
    public static func restAccessibilityValue(chipTitle: String?, attachmentCount: Int, onlyImages: Bool, hasFailedAttachment: Bool, scheduledDate: String?, text: String, isPosting: Bool) -> String {
        var parts: [String] = []
        if let chipTitle {
            parts.append(chipTitle)
        }
        if attachmentCount > 0 {
            parts.append(onlyImages ? String(localized: "画像\(attachmentCount)枚を添付", bundle: .module, comment: "書いていないときの1行の読み上げの値。ラベルとサムネイルは文字を出さないので、書いているときのラベルと同じ文と、添付の数を読む。") : String(localized: "メディア\(attachmentCount)件を添付", bundle: .module, comment: "書いていないときの1行の読み上げの値。ラベルとサムネイルは文字を出さないので、書いているときのラベルと同じ文と、添付の数を読む。"))
            if hasFailedAttachment {
                parts.append(String(localized: "送信できなかった添付があります", bundle: .module, comment: "書いていないときの1行の読み上げの値。ラベルとサムネイルは文字を出さないので、書いているときのラベルと同じ文と、添付の数を読む。"))
            }
        }
        if let scheduledDate {
            parts.append(String(localized: "\(scheduledDate)に予約", bundle: .module, comment: "書いていないときの1行の読み上げの値。ラベルとサムネイルは文字を出さないので、書いているときのラベルと同じ文と、添付の数を読む。"))
        }
        parts.append(text)
        if isPosting {
            parts.append(scheduledDate != nil ? String(localized: "予約中", bundle: .module, comment: "書いていないときの1行の読み上げの値。ラベルとサムネイルは文字を出さないので、書いているときのラベルと同じ文と、添付の数を読む。") : String(localized: "投稿中", bundle: .module, comment: "書いていないときの1行の読み上げの値。ラベルとサムネイルは文字を出さないので、書いているときのラベルと同じ文と、添付の数を読む。"))
        }
        return parts.joinedAsTextList
    }

    /// 添付バーのサムネイルの操作と読み上げ。
    public enum Attachment {
        public static let moveToFirst = String(localized: "先頭へ移動", bundle: .module)
        public static let moveBackward = String(localized: "前へ移動", bundle: .module)
        public static let moveForward = String(localized: "後ろへ移動", bundle: .module)
        public static let moveToLast = String(localized: "末尾へ移動", bundle: .module)
        public static let editHint = String(localized: "開いて代替テキストを編集できます。", bundle: .module)
        public static let markSensitive = String(localized: "閲覧注意にする", bundle: .module)
        public static let unmarkSensitive = String(localized: "閲覧注意を外す", bundle: .module)
        public static let sensitiveLockedBySpoiler = String(localized: "注意書きがあると外せません", bundle: .module, comment: "注意書きを書いているときの、閲覧注意を外す項目に添える理由。")

        public static func accessibilityLabel(kind: MediaAttachment.Kind?, isSensitive: Bool, description: String) -> String {
            [kind?.displayName ?? String(localized: "メディア", bundle: .module, comment: "サムネイルの読み上げ。種類、閲覧注意か、代替テキストの順に、空でないものを読む。種類が分からなければ「メディア」と読む。"), isSensitive ? MediaCover.title(of: .sensitive) : "", description].filter { !$0.isEmpty }.joinedAsTextList
        }
    }

    /// 投稿欄の投票の欄。
    public enum Poll {
        public static let optionsLabel = String(localized: "投票の選択肢", bundle: .module)
        public static let optionsHint = String(localized: "開いて選択肢を書きます。", bundle: .module)
        public static let writeOptions = String(localized: "選択肢を書く", bundle: .module, comment: "選択肢を1つも書いていないときに、折りたたんだ1行に出す案内。")
        public static let noOptionsValue = String(localized: "まだ書いていません", bundle: .module, comment: "選択肢を1つも書いていないときの、折りたたんだ1行の読み上げの値。")

        public static func optionPlaceholder(index: Int) -> String {
            index < 2 ? optionLabel(index: index) : String(localized: "選択肢を追加", bundle: .module, comment: "選択肢の欄のプレースホルダー。`index`は0から数える。3つ目からは、書くと次の欄が増えることが分かるよう、追加の欄として示す。")
        }

        public static func optionLabel(index: Int) -> String {
            String(localized: "選択肢\(index + 1)", bundle: .module, comment: "選択肢の欄の読み上げ。`index`は0から数える。")
        }

        public static let expiry = String(localized: "締め切り", bundle: .module)
        public static let choiceLabel = String(localized: "選び方", bundle: .module)
        public static let resultsLabel = String(localized: "結果", bundle: .module)
        public static let remove = String(localized: "投票を外す", bundle: .module)

        public static func multipleTitle(_ multiple: Bool, short: Bool = false) -> String {
            switch (multiple, short) {
            case (false, false): String(localized: "1つ選ぶ", bundle: .module, comment: "選び方のボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            case (true, false): String(localized: "複数選ぶ", bundle: .module, comment: "選び方のボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            case (false, true): String(localized: "1つ", bundle: .module, comment: "選び方のボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            case (true, true): String(localized: "複数", bundle: .module, comment: "選び方のボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            }
        }

        public static func hidesTotalsTitle(_ hidesTotals: Bool, short: Bool = false) -> String {
            switch (hidesTotals, short) {
            case (false, false): String(localized: "結果を表示", bundle: .module, comment: "結果を表示するかのボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            case (true, false): String(localized: "結果を隠す", bundle: .module, comment: "結果を表示するかのボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            case (false, true): String(localized: "表示", bundle: .module, comment: "結果を表示するかのボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            case (true, true): String(localized: "隠す", bundle: .module, comment: "結果を表示するかのボタンの文言。`short`なら、設定の行の幅に合わせて短縮した文言にする。")
            }
        }

        public static func hidesTotalsHint(_ hidesTotals: Bool) -> String {
            hidesTotals ? String(localized: "投票した人に票数を表示します。", bundle: .module, comment: "結果を見せるかのボタンを選択すると何が起きるかの、読み上げのヒント。") : String(localized: "締め切るまで票数を隠します。", bundle: .module, comment: "結果を見せるかのボタンを選択すると何が起きるかの、読み上げのヒント。")
        }
    }
}

extension ComposeTexts {
    /// 添付の画像を切り抜く画面。
    public enum Crop {
        public static let cropArea = String(localized: "切り抜く範囲", bundle: .module)
        public static let rotate = String(localized: "回転", bundle: .module)
        public static let reset = String(localized: "リセット", bundle: .module)
        public static let aspect = String(localized: "縦横比", bundle: .module)
        public static let freeAspect = String(localized: "自由", bundle: .module, comment: "縦横比を決めない選び方。")
        public static let originalAspect = String(localized: "元の比率", bundle: .module, comment: "回したあとの画像の比率の選び方。")
    }
}
