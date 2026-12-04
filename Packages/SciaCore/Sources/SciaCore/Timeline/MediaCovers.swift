/// タイムラインで添付ファイルをぼかす理由。ぼかし上に表示する文言を分けるために使う。
public enum MediaCover: Sendable, Equatable {
    /// 投稿者が閲覧注意か注意書きを付けた。
    case sensitive
    /// 閲覧注意のない投稿をユーザーが隠した。
    case hidden
    /// 添付ファイルをぼかすフィルターに一致した。一致したフィルターの名前を持つ。
    case filtered([String])
}

/// タイムラインで投稿の添付ファイルをぼかすかどうかを管理する。
///
/// 閲覧注意・注意書き付きの投稿と、メディアぼかしフィルターに一致した投稿は初期状態でぼかす。設定の「メディアの表示」（`MediaDisplay`）で、閲覧注意でも表示したり、通常投稿もぼかしたりできる。
/// ユーザーが開閉を選択した投稿は、閲覧注意の有無にかかわらずその選択に従う。
/// 選択状態は元の投稿IDで保持し、同じ投稿のブーストや通知行の表示も揃える（保持期間はアプリの起動中のみ）。
public struct MediaCovers: Sendable, Equatable {
    /// 投稿ごとのぼかし状態の選択（trueで隠す、falseで表示）。
    private var choices: [Status.ID: Bool] = [:]
    /// 一度ぼかしを解除した投稿。リンクカードの画像は一度表示したら再びぼかさないため、隠す選択とは分けて保持する。
    private var revealed: Set<Status.ID> = []

    public init() {}

    /// ぼかす場合はその理由、ぼかさない場合はnilを返す。ブーストの場合は元の投稿で判定する。
    /// 一度開いたあとに再び隠した投稿は、開く前と同じ理由にする。フィルター一致と閲覧注意が重なる場合はフィルター名を優先して表示する
    /// （閲覧注意は投稿者側が付けるものであり、ユーザーが自分で設定したフィルターのほうが理由を明確に示せるため）。
    /// - Parameters:
    ///   - filterTitles: 添付ファイルをぼかすフィルターのうち、一致したフィルター名の配列。
    ///   - display: ユーザーが選択していない投稿のデフォルト表示設定。フィルター一致時はこれによらずぼかす。
    public func cover(for status: Status, filterTitles: [String], display: MediaDisplay) -> MediaCover? {
        let shown = status.displayed
        return cover(forStatusID: shown.id, isSensitive: shown.sensitive || !shown.spoilerText.isEmpty, filterTitles: filterTitles, display: display)
    }

    /// 閲覧注意かどうかを外部から指定して判定する。編集履歴で、ローカルの投稿より新しいバージョンの閲覧注意フラグに応じてぼかすために使う。
    /// - Parameters:
    ///   - statusID: 元の投稿のID。ユーザーの開閉選択をこのIDで参照する。
    ///   - isSensitive: 閲覧注意または注意書きがあるかどうか。
    public func cover(forStatusID statusID: Status.ID, isSensitive: Bool, filterTitles: [String], display: MediaDisplay) -> MediaCover? {
        guard choices[statusID] ?? (display.covers(isSensitive: isSensitive) || !filterTitles.isEmpty) else { return nil }
        if !filterTitles.isEmpty { return .filtered(filterTitles) }
        return isSensitive ? .sensitive : .hidden
    }

    /// リンクカードの画像をぼかす場合は`.sensitive`、ぼかさない場合はnilを返す。画像がないカードやカードがない投稿ではnil。
    /// 閲覧注意または注意書きのある投稿は、添付ファイルと同様にぼかしを解除するまでぼかす（添付ファイルを隠す選択には連動しない）。
    /// 「メディアの表示」が常に表示ならぼかさない。常に隠す設定でも、閲覧注意のない投稿のカードはぼかさない（カードの画像は添付ファイルではないため）。
    /// カード付きの投稿に本文を変えず添付ファイルを追加して編集すると、Mastodonがカードを残すため、添付ファイルとカードの画像が同一投稿に並ぶことがある。
    public func linkCardImageCover(for status: Status, display: MediaDisplay) -> MediaCover? {
        let shown = status.displayed
        guard shown.card?.image != nil, shown.sensitive || !shown.spoilerText.isEmpty, display != .showsAll, !revealed.contains(shown.id) else { return nil }
        return .sensitive
    }

    /// ユーザーが手動で隠したかどうか。開いた投稿および未選択の投稿ではfalse。
    /// - Parameter statusID: 元の投稿のID。
    public func isHidden(statusID: Status.ID) -> Bool {
        choices[statusID] == true
    }

    public mutating func reveal(_ status: Status) {
        choices[status.displayed.id] = false
        revealed.insert(status.displayed.id)
    }

    public mutating func hide(_ status: Status) {
        choices[status.displayed.id] = true
    }
}
