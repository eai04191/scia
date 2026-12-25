public import Foundation

/// 編集履歴のリビジョンごとに、何を見せるかを決める。リビジョンの組み合わせ、添付ファイルをぼかす理由、見出し、変更の注記、メディアと投票の文言を、描画方法に依存しない値で返す。
/// 文字の書体や色、サムネイルの並べ方は、描く側が決める。
public enum EditHistoryPresentation {
    /// リビジョンごとの表示内容。
    public struct Entry: Equatable, Sendable {
        public let revision: StatusRevision
        public let editNumber: Int
        /// 「いまの投稿（2回目の編集）」のような見出し。
        public let title: String
        /// 本文や注意書きの違いでは見えない変更の注記（「閲覧注意を付けた」など）。
        public let notes: [String]
        public let spoiler: RichTextDiff?
        /// 本文。段落がなければnil。
        public let body: RichTextDiff?
        /// このリビジョンの添付ファイルをぼかす理由。ぼかさなければnil。
        public let mediaCover: MediaCover?
        public let mediaChanges: [MediaChange]
        /// 投票の選択肢。投票がなければnil。
        public let pollOptions: [PollOptionLine]?
    }

    /// 足した、外した、代替テキストを変えた添付ファイルの行。
    public struct MediaChange: Equatable, Sendable {
        public let attachment: MediaAttachment
        /// 「画像を追加」のような見出し。
        public let title: String
        /// 変えた代替テキストの違い。
        public let detail: RichTextDiff?
        public let isRemoved: Bool
        /// サムネイルをぼかす理由。ぼかさなければnil。
        public let cover: MediaCover?
    }

    /// 投票の選択肢の行。
    public struct PollOptionLine: Equatable, Sendable {
        /// 「・」を先頭に付けた選択肢。
        public let text: String
        public let change: DiffChange
        /// 読み上げ用テキスト。追加・削除された選択肢にはその旨を先頭に付ける。
        public let accessibilityText: String
    }

    /// URLのように、タイムラインを通らずに開く編集履歴で、`entries(for:latestCover:isHidden:filterTitles:revealedEditNumbers:display:)`に渡すフィルターの名前。場所がないので、スレッドと同じ場所のフィルターで決める。
    /// タイムラインのメニューから開くときは、これではなく、そのタイムラインの判定（`FilterWarnings.verdict(for:now:)`の`mediaTitles`）を渡す。
    public static func filterTitles(for status: Status, myAccountID: String, now: Date = SystemTime.now()) -> [String] {
        StatusFiltering(context: .thread, myAccountID: myAccountID).verdict(for: status, now: now).mediaTitles
    }

    /// 現在の投稿のリビジョンから順に並べる。
    /// - Parameters:
    ///   - latestCover: 現在のリビジョンの添付ファイルをぼかす理由。タイムラインと同じく、使う人が開いた・隠した選択に従う。ぼかさなければnil。
    ///   - isHidden: 使う人がタイムラインで添付ファイルを隠した。過去のリビジョンと外した添付ファイルも、閲覧注意がなくてもぼかす。
    ///     開いた選択は現在のリビジョンだけに適用する。過去のリビジョンには、開いた現在のリビジョンにない画像があるため。
    ///   - filterTitles: 添付ファイルをぼかすフィルターのうち、一致したものの名前。フィルターは今の内容に一致したものだが、
    ///     ぼかしたいのはこの投稿の添付ファイルなので、リビジョンごとに判定し直さず、過去のリビジョンと外した添付ファイルにも適用する。
    ///   - revealedEditNumbers: ぼかしを外したリビジョン。
    ///   - display: 過去のリビジョンと外した添付ファイルを、閲覧注意でぼかすか。
    public static func entries(
        for history: StatusEditHistory,
        latestCover: MediaCover?,
        isHidden: Bool,
        filterTitles: [String],
        revealedEditNumbers: Set<Int>,
        display: MediaDisplay
    ) -> [Entry] {
        history.entries.enumerated().map { index, entry in
            self.entry(
                for: entry,
                previous: history.entries.indices.contains(index + 1) ? history.entries[index + 1].revision : nil,
                isLatest: index == 0,
                latestCover: latestCover,
                isHidden: isHidden,
                filterTitles: filterTitles,
                isRevealed: revealedEditNumbers.contains(entry.editNumber),
                display: display
            )
        }
    }

    /// - Parameters:
    ///   - previous: 1つ前のリビジョン。最初の投稿ではnil。
    ///   - latestCover: 現在のリビジョンの添付ファイルをぼかす理由。過去のリビジョンでは使わない。
    ///   - isRevealed: このリビジョンでぼかしを外した。過去のリビジョンの添付ファイルと、このリビジョンで外した添付ファイルのぼかしに使う。
    private static func entry(
        for entry: StatusEditHistory.Entry,
        previous: StatusRevision?,
        isLatest: Bool,
        latestCover: MediaCover?,
        isHidden: Bool,
        filterTitles: [String],
        isRevealed: Bool,
        display: MediaDisplay
    ) -> Entry {
        let revision = entry.revision
        // 過去のリビジョンは、「メディアの表示」で閲覧注意をぼかすか、使う人が隠したか、フィルターに一致していれば、タップするまで添付ファイルをぼかす。
        // 理由はタイムラインと同じく、フィルター、閲覧注意、隠した、の順に出す。
        func cover(of revision: StatusRevision?) -> MediaCover? {
            guard let revision, !isRevealed else { return nil }
            let isSensitive = revision.sensitive || !revision.spoilerText.isEmpty
            if !filterTitles.isEmpty { return .filtered(filterTitles) }
            guard display.covers(isSensitive: isSensitive) || isHidden else { return nil }
            return isSensitive ? .sensitive : .hidden
        }
        let revisionCover = isLatest ? latestCover : cover(of: revision)
        let title = entry.isOriginal ? String(localized: "最初の投稿", bundle: .module) : String(localized: "\(entry.editNumber)回目の編集", bundle: .module)
        return Entry(
            revision: revision,
            editNumber: entry.editNumber,
            title: isLatest ? String(localized: "いまの投稿（\(title)）", bundle: .module) : title,
            notes: (changesFirstBlockLayout(entry.body) ? [String(localized: "段落の形を変えた", bundle: .module)] : []) + entry.changes.compactMap { note(for: $0, in: revision) },
            spoiler: entry.spoiler,
            body: entry.body.blocks.isEmpty ? nil : entry.body,
            mediaCover: revisionCover,
            mediaChanges: entry.changes.compactMap { change in
                // 外した添付ファイルは、外す前のリビジョンにあったものなので、そのリビジョンの閲覧注意でぼかす。
                // このリビジョンで閲覧注意を外していても、外す前にぼかしていた画像を、開いただけで見せない。
                let thumbnailCover = if case .mediaRemoved = change { cover(of: previous) } else { revisionCover }
                return mediaChange(for: change, cover: thumbnailCover)
            },
            pollOptions: pollOptions(of: entry)
        )
    }

    /// 先頭の段落の形（引用かどうかなど）だけを変えた。2つ目からの段落は、区切りに足した改行の記号で示せるが、先頭には記号を置く場所がないため、テキストで示す。
    private static func changesFirstBlockLayout(_ body: RichTextDiff) -> Bool {
        guard let first = body.blocks.first else { return false }
        return first.breakChange == .inserted && first.pieces.first?.change != .inserted
    }

    private static func note(for change: StatusEditHistory.Change, in revision: StatusRevision) -> String? {
        switch change {
        case .sensitiveAdded: String(localized: "閲覧注意を付けた", bundle: .module)
        case .sensitiveRemoved: String(localized: "閲覧注意を外した", bundle: .module)
        case .mediaReordered:
            revision.mediaAttachments.allSatisfy { $0.type == .image } ? String(localized: "画像の並びを変えた", bundle: .module) : String(localized: "メディアの並びを変えた", bundle: .module)
        case .mediaAdded, .mediaRemoved, .mediaDescriptionChanged, .pollOptions: nil
        }
    }

    private static func mediaChange(for change: StatusEditHistory.Change, cover: MediaCover?) -> MediaChange? {
        switch change {
        case .mediaAdded(let attachment):
            MediaChange(attachment: attachment, title: String(localized: "\(attachment.type.displayName)を追加", bundle: .module), detail: nil, isRemoved: false, cover: cover)
        case .mediaRemoved(let attachment):
            MediaChange(attachment: attachment, title: String(localized: "\(attachment.type.displayName)を削除", bundle: .module), detail: nil, isRemoved: true, cover: cover)
        case .mediaDescriptionChanged(let attachment, let description):
            MediaChange(attachment: attachment, title: String(localized: "代替テキストを変更", bundle: .module), detail: description, isRemoved: false, cover: cover)
        case .sensitiveAdded, .sensitiveRemoved, .mediaReordered, .pollOptions:
            nil
        }
    }

    /// 選択肢が変わったリビジョンでは差分を表示し、変わっていないリビジョンではそのリビジョンの選択肢をそのまま並べる。
    private static func pollOptions(of entry: StatusEditHistory.Entry) -> [PollOptionLine]? {
        let options: [StatusEditHistory.PollOption]? = entry.changes.lazy.compactMap { change in
            if case .pollOptions(let options) = change { options } else { nil }
        }.first ?? entry.revision.pollOptions?.map { StatusEditHistory.PollOption($0, .unchanged) }
        guard let options, !options.isEmpty else { return nil }
        return options.map { option in
            let accessibilityText = switch option.change {
            case .unchanged: option.title
            case .inserted: String(localized: "追加：\(option.title)", bundle: .module)
            case .removed: String(localized: "削除：\(option.title)", bundle: .module)
            }
            return PollOptionLine(text: String(localized: "・\(option.title)", bundle: .module), change: option.change, accessibilityText: accessibilityText)
        }
    }
}

extension MediaAttachment.Kind {
    public var displayName: String {
        switch self {
        case .image: String(localized: "画像", bundle: .module, comment: "使う人に見せる種類の名前。「画像」「動画」など。")
        case .gifv: "GIF"
        case .video: String(localized: "動画", bundle: .module, comment: "使う人に見せる種類の名前。「画像」「動画」など。")
        case .audio: String(localized: "音声", bundle: .module, comment: "使う人に見せる種類の名前。「画像」「動画」など。")
        case .unknown: String(localized: "ファイル", bundle: .module, comment: "使う人に見せる種類の名前。「画像」「動画」など。")
        }
    }
}
