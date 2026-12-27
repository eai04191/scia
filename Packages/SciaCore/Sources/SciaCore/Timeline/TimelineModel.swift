/// 画面を開いたら読み始め、pull to refreshと再試行で再読み込みする一覧のモデル。始め方と再読み込みのしかたは、どの一覧でも同じ。
@MainActor
public protocol RefreshableModel: AnyObject {
    /// 画面を開くときに呼ぶ。まだ始めていなければ読み始める。何度呼んでもよい。
    func startIfNeeded()
    /// pull to refreshしたときに呼ぶ。読み終えるまで戻らないので、戻るまで更新コントロールを出しておく。引いた分として読むものがなければ、すぐ戻る。
    /// 新しい行は、戻る前に並ぶことがある。プロフィールは、ヘッダーの応答を待つ間に、届いた投稿を並べる。
    /// 最初の読み込みに失敗したままなら、それをやり直す。再読み込みに失敗したら、並んでいる行を残す。
    /// - Returns: 再読み込みに失敗したことを、一覧のどこにも出していないときの失敗。UIが出す。更新コントロールを閉じるだけだと、最新になったように見えるため。
    ///   ただし、待つ間に、引いた画面が手前に出ていなくなったら出さず、最近の失敗にも残さない。手前に出ている別の画面を読めなかったように見えるため。
    ///   中央か末尾に出した失敗と、オーバースクロールしたときに見える失敗（`StreamingStatusDisplay`）は渡さず、nilを返す。
    func refresh() async -> ActionFailure?
    /// 全体か末尾の失敗の表示で、再試行を選択したときに呼ぶ。失敗した読み込みをやり直す。
    func retry()
}

/// 投稿、通知、人、ハッシュタグを、画面（`TimelineDisplay`）に並べる一覧のモデル。
///
/// 画面を`display`に入れ、画面で起きたことをこの関数へ伝える。どの一覧でも全部つないでよい。ギャップや既読位置のない一覧では、伝えても何も起きない。
@MainActor
public protocol TimelineModel: RefreshableModel {
    /// 並びと状態を伝える画面。弱く持つ。
    /// 読み始めたあとに入れるか、別の画面に替えると、今の並びと状態をその画面に伝える。まだ始めていなければ、始めるまで何も伝えない。
    var display: (any TimelineDisplay)? { get set }
    /// 並べる投稿に当てるサーバーのフィルター。`FilterWarnings`に渡し、一致した投稿を警告で折りたたむ。当てない一覧ではnil。
    var filtering: StatusFiltering? { get }
    /// 末尾に近づいたときに呼ぶ。続きを読む。どこまで近づいたら呼ぶかは`TimelineLoadTrigger.isApproachingEnd(displaying:count:)`で決める。
    func approachEnd()
    /// ギャップの行を選択したときに呼ぶ。向きは`TimelineLoadTrigger.gapDirection(for:in:)`で決める。
    func selectGap(_ id: String, from direction: TimelineStore.GapDirection)
    /// 読み込み中でないギャップが表示領域に近づいたときに呼ぶ。スクロールするたびに呼んでよい。近づいただけで読むかは一覧による。
    /// どこまで近づいたら呼ぶかと向きは、`TimelineLoadTrigger.approachingGaps(_:in:scrollDirection:tuning:)`で決める。
    func approachGap(_ id: String, from direction: TimelineStore.GapDirection)
    /// 画面に出ている行が変わったときに、その行のIDをそのまま渡して呼ぶ。どの行を数え、どんな間は呼ばないかは`ReadVisibility`で決める。
    func markRead(_ rows: [TimelineEntry.ID])
    /// スクロールが止まったときと、行を選択する操作をやめたときに呼ぶ。操作の途中に届いた新着を入れ、既読位置を保存する。
    /// 行を選んでいる間は、スクロールが止まっても呼ばず、選ぶのをやめたときに呼ぶ。そのときにドラッグか慣性でまだスクロールしていれば、止まってから呼ぶ。指を置いただけなら、すぐ呼ぶ。
    func interactionDidSettle()
    /// 画面に出たときにtrue、見えなくなったときにfalseを渡して呼ぶ。見せている間だけ新着を読む一覧（ユーザーのハッシュタグなど）が使う。
    func setVisible(_ isVisible: Bool)
}

extension TimelineModel {
    public var filtering: StatusFiltering? { nil }
    public func selectGap(_ id: String, from direction: TimelineStore.GapDirection) {}
    public func approachGap(_ id: String, from direction: TimelineStore.GapDirection) {}
    public func markRead(_ rows: [TimelineEntry.ID]) {}
    public func interactionDidSettle() {}
    public func setVisible(_ isVisible: Bool) {}
}
