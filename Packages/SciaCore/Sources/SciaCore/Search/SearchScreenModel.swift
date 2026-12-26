import Foundation

/// 検索の画面。検索欄の下の1つのリストに、打っている間は候補と最近の検索を、確定したらその語の結果を並べる。決まりはdocs/search.mdにある。
///
/// リストは、ほかの一覧と同じく`TimelineModel`の関数でつなぐ。候補と結果のどちらを並べるか、確定したときに候補を残すか、前の検索をいつ止めるかは、ここが決める。
/// 検索欄で起きたことは`beginEditing(_:)`、`update(_:isComposing:)`、`submit(_:)`、`returnToResults()`で伝える。URLで語を渡されたときも`submit(_:)`を呼ぶ。
/// 画面と一緒に手放せば、探すのをやめる。
@MainActor
public final class SearchScreenModel: TimelineModel {
    /// 行を選択したときに開くもの。
    public enum Destination: Equatable, Sendable {
        /// ハッシュタグのタイムライン。`name`は`#`を除いた名前。
        case hashtag(name: String)
        /// 1つの種類だけの結果のリスト。`SearchModel(input:category:session:)`で作る。
        case results(SearchInput, SearchCategory)
    }

    public weak var display: (any TimelineDisplay)? {
        didSet { connectDisplay() }
    }
    /// 確定した語の結果を並べているか。falseなら、候補と最近の検索を並べている。
    public private(set) var isShowingResults = false
    /// 並べるものがあるか。falseの間はリストを隠す。行のないリストは、探しても見つからなかったように見えるため。
    public private(set) var showsList = false {
        didSet {
            if showsList != oldValue { onShowsListChange?(showsList) }
        }
    }
    public var onShowsListChange: ((Bool) -> Void)?
    /// 語を確定したときに、結果を並べ始める直前に呼ぶ。検索欄の語をこの語に替え、フォーカスを外す。
    public var onSubmit: ((String) -> Void)?
    /// 並べている結果を候補に替える直前に呼ぶ。`returnToResults()`で結果に戻したときに置き直せるよう、読んでいた行（`holdsReadingPosition`がtrueの行のうち、見えている一番上の行）と、その行の画面の上での高さを記録しておく。
    /// 打ち直している間に、読めなかった種類が読めて上に入ることがあるので、スクロール位置だけでは戻せない。
    public var onLeaveResults: (() -> Void)?
    /// 確定したURLかハンドルが、投稿か人の1つに決まったときに呼ぶ。検索の画面がいちばん手前に見えていれば、それを開く。
    /// 見るのは決まった時点の状態だけにする。待つ間に離れても、決まる前に検索の結果へ戻っていれば開く。検索欄で打ち直している間に決まったら、呼ばない。
    public var onFound: ((SearchModel.Found) -> Void)?

    private let session: AccountSession
    /// この画面が始める処理の所有者。
    private let tasks: TaskScope
    /// 走り終えていない処理の数。手放すか止めたあとに何も起きないことを、テストが確かめるのに使う。
    var runningTaskCount: Int { tasks.runningCount }
    private let suggestions: SearchSuggestions
    /// 候補と最近の検索の並びを、リストに渡す。
    private let candidates = TimelinePresenter()
    /// 最後に確定した語と、その結果。候補を並べている間も、読み込みを続ける。
    private var submission: (text: String, results: SearchModel)?
    /// 並べている結果。候補を並べていればnil。
    private var shownResults: SearchModel? { isShowingResults ? submission?.results : nil }

    /// - Parameter recents: `session`のアカウントの、最近の検索。
    public init(recents: RecentSearches, session: AccountSession) {
        self.session = session
        tasks = session.tasks.child()
        suggestions = SearchSuggestions(
            client: session.client, recents: recents, settings: TuningCatalog.completionSettings(in: session.tuning), clock: session.clock, tasks: tasks.child()
        )
        suggestions.onChange = { [weak self] _ in self?.showSuggestions() }
    }

    // MARK: - 検索欄

    /// 検索欄にフォーカスが入ったときに、欄の語を渡して呼ぶ。結果を並べていれば、欄の語と違う結果が見えないよう候補に替え、一番上から見せる。
    /// 結果を並べている間（`isShowingResults`）に、使う人が欄の文字を変えたときにも呼ぶ。消すボタンのように、フォーカスを入れずに変わることもあるため。渡した語の候補も探すので、続けて`update(_:isComposing:)`を呼ばなくてよい。
    public func beginEditing(_ text: String) {
        suggestions.update(text)
        guard isShowingResults else { return }
        onLeaveResults?()
        isShowingResults = false
        showSuggestions(fromTop: true)
        connectDisplay()
    }

    /// 検索欄の文字が変わったときに呼び、候補を探す。
    /// 結果を並べている間は何もしない。語を確定したときや検索欄を閉じたときに、UIが欄の語を替えたことで呼ばれても、結果を並べたままにするため。使う人が文字を変えたときは、`beginEditing(_:)`を呼ぶ。
    /// - Parameter isComposing: 日本語などを変換している途中か（iOSでは`UITextInput.markedTextRange`がnilでない）。変換の途中の文字では探さないので、文字が変わらなくても、確定したときにもう一度呼ぶ。
    public func update(_ text: String, isComposing: Bool) {
        guard !isComposing, !isShowingResults else { return }
        suggestions.update(text)
    }

    /// 語を確定し、その結果を一番上から見せる。空の語では何もしない。
    /// 使う人が打った語を確定したときは、候補のユーザーとハッシュタグを、その種類の結果が届くまで残す。URLなどで違う語を渡されたときは残さない。
    public func submit(_ text: String) {
        guard let input = SearchInput(text) else { return }
        if !suggestions.content.recents.isEmpty {
            // 最近の検索を全部閉じる動きで消すと、薄くなっていく行に中央の読み込み中が重なって見えるので、その語を打ったときと同じ行に、先に替えておく。
            update(text, isComposing: false)
        }
        isShowingResults = true
        suggestions.submit(text)
        submission?.results.stop()
        let results = SearchModel(input: input, carriedAccounts: suggestions.content.accounts, carriedHashtags: suggestions.content.hashtags, session: session, tasks: tasks)
        results.onFound = { [weak self] found in
            // 打ち直している間は、前の語で決まっても開かない。欄の語と違うものが開くため。
            guard let self, isShowingResults else { return }
            onFound?(found)
        }
        submission = (text, results)
        showsList = true
        onSubmit?(text)
        connectDisplay()
        results.startIfNeeded()
    }

    /// 検索欄を閉じたときに呼ぶ。確定した語があれば、候補をやめてその結果に戻す。
    /// 戻したら、`onLeaveResults`で記録した行を同じ高さに置く。その行がなくなっていれば同じスクロール位置に、最上部にいたなら最上部に戻す。
    /// 最初の結果がそろう前なら、この関数が戻る前に、その時点の並びが`transition(to:fromTop:)`で、スクロール位置を保つ指定で届く。行を元の高さへ置き直すのは、この関数が戻ってからにする。先に置き直すと、あとから届いた並びでずれる。
    /// - Returns: 結果に戻したら、その語。閉じたあとも語を出しておく検索欄では、この語に替える。結果を並べているか、確定した語がなければnil。
    @discardableResult
    public func returnToResults() -> String? {
        guard !isShowingResults, let submission else { return nil }
        isShowingResults = true
        showsList = true
        connectDisplay()
        return submission.text
    }

    // MARK: - 行

    /// 投稿と人のほかの行（`TimelineEntry.search`）を選択したときに呼ぶ。
    /// - Returns: 開くもの。確定や再試行のように、ここで済むものではnil。
    public func select(_ row: SearchRow) -> Destination? {
        switch row {
        case .action(.search(let text)), .recent(let text):
            submit(text)
        case .action(.openURL(let url)):
            submit(url.absoluteString)
        case .action(.openHandle(let acct)):
            submit("@\(acct)")
        case .action(.openHashtag(let name)):
            suggestions.submit("#\(name)")
            return .hashtag(name: name)
        case .hashtag(let hashtag):
            return .hashtag(name: hashtag.name)
        case .showAll(let category):
            return shownResults.map { .results($0.input, category) }
        case .failed(let category, _):
            shownResults?.retry(category)
        case .heading, .recentsHeading:
            break
        }
        return nil
    }

    /// 最近の検索から1つ消す。
    public func removeRecent(_ query: String) {
        suggestions.removeRecent(query)
    }

    /// 最近の検索をすべて消す。
    public func removeAllRecents() {
        suggestions.removeAllRecents()
    }

    // MARK: - リスト

    /// 画面を開くたびに呼んでよい。何も打っていなければ、ほかのウィンドウで確定した語も最近の検索に出す。
    public func startIfNeeded() {
        guard suggestions.content.actions.isEmpty else { return }
        suggestions.update("")
    }

    /// 結果を並べていれば、同じ語でもう一度探す。候補を並べている間は何もしない。
    public func refresh() async -> ActionFailure? {
        await shownResults?.refresh()
    }

    public func retry() {
        shownResults?.retry()
    }

    public func approachEnd() {
        shownResults?.approachEnd()
    }

    /// 候補と結果のうち、並べているほうだけをリストにつなぐ。もう片方に届いた分は、並べるときに渡す。
    private func connectDisplay() {
        candidates.display = isShowingResults ? nil : display
        submission?.results.display = isShowingResults ? display : nil
    }

    private func showSuggestions(fromTop: Bool = false) {
        guard !isShowingResults else { return }
        let entries = suggestions.content.entries
        // 打つたびに中身が入れ替わるので、行を基準にせず、スクロール位置をそのまま保つ。
        candidates.show(entries, placingAtTop: fromTop ? entries.first?.id : nil, keepsOffset: true, cause: .background)
        candidates.setContentState(.loaded)
        candidates.setFooterState(.idle)
        showsList = !entries.isEmpty
    }
}
