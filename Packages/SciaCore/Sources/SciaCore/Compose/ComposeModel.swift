public import Foundation
public import Observation
import os

/// 投稿欄の下書きの状態。
/// `Thumbnail`は、添付のサムネイルとして描く画像の型。iOSでは`UIImage`にする。切り抜きのプレビューのように、向きを持った画像をそのまま渡すため、`CGImage`にはしない。
@MainActor
@Observable
public final class ComposeModel<Thumbnail: Sendable> {
    /// 投稿の中身。送るときは、この値を送る。返信先や編集の元から書き始めるときは、項目を1つずつ移さず値ごと入れ替える（`load(_:)`）。
    /// 注意書きの欄を隠している間の注意書きは、送らないので`hiddenSpoilerText`に持ち、ここには入れない。
    public private(set) var draft: StatusDraft {
        didSet { settleMediaWait() }
    }
    /// 注意書きの欄を隠している間も残す、書いた注意書き。欄を出し直したら戻す。
    private var hiddenSpoilerText = ""

    /// 本文。使う人が入力欄で変えたときは、ここに入れずに`inputDidChange(_:in:replacing:caret:by:startsUndo:)`で伝える。
    public var text: String {
        get { draft.text }
        set { inputDidChange(newValue, in: .text) }
    }

    /// 注意書きの欄の文。欄を隠している間は、隠す前に書いていた文。使う人が入力欄で変えたときは、`text`と同じ。
    public var spoilerText: String {
        get { draft.hasSpoiler ? draft.spoilerText : hiddenSpoilerText }
        set { inputDidChange(newValue, in: .spoiler) }
    }

    /// 注意書きの欄を出している。隠しているときは注意書きなしで投稿する。
    /// 出していれば、注意書きが空でも、添付を閲覧注意にする。
    public var showsSpoiler: Bool {
        get { draft.hasSpoiler }
        set {
            guard newValue != draft.hasSpoiler else { return }
            let written = spoilerText
            if newValue {
                draft.hasSpoiler = true
                draft.spoilerText = written
                hiddenSpoilerText = ""
            } else {
                edit {
                    draft.hasSpoiler = false
                    draft.spoilerText = ""
                    hiddenSpoilerText = written
                }
            }
        }
    }

    public private(set) var visibility: Status.Visibility {
        get { draft.visibility }
        set { draft.visibility = newValue }
    }
    /// 返信先。新しい投稿と、編集ならnil。
    public private(set) var replyTo: Status?
    /// 引用する投稿。引用しなければnil。返信先とは一緒に付けない。決まりはdocs/quote.mdの「引用して投稿する」にある。
    public private(set) var quoteTarget: Status?
    /// 編集している自分の投稿。編集でなければnil。公開範囲と返信先は変えられない。
    public private(set) var editedStatus: Status?
    public private(set) var maxCharacters = InstanceConfiguration.beforeLoading.maxCharacters
    public private(set) var charactersReservedPerURL = InstanceConfiguration.beforeLoading.charactersReservedPerURL
    public private(set) var maxMediaAttachments = InstanceConfiguration.beforeLoading.maxMediaAttachments
    /// 代替テキストの文字数の上限。
    public private(set) var mediaDescriptionLimit = InstanceConfiguration.beforeLoading.mediaDescriptionLimit
    /// サーバーが受け付けるメディアの大きさの上限。読めるまでは分からないものとして、縮小しない。
    @ObservationIgnored private var mediaLimits = InstanceConfiguration.beforeLoading.mediaLimits
    /// サーバーが受け付けると返した形式。返さないサーバーではnil。
    @ObservationIgnored private var supportedMediaTypes: [String]?
    /// 投稿ボタンを選択してから、送り終えるか、送るのをやめるまで。添付の準備を待っている間も含む。
    public private(set) var isPosting = false
    /// 投稿ボタンを選択したあと、添付の準備が済むのを待っている。決まりはdocs/compose.mdの「メディアの準備を待って送る」にある。
    public private(set) var isWaitingForMedia = false
    /// 送れなかった理由。投稿欄がアラートで出し、ログアウトされたアカウントがあればログインし直すボタンを添える。
    public var postError: ErrorPresentation?
    /// 添付したメディア。この順で投稿に並ぶ。
    public private(set) var attachments: [DraftAttachment] {
        get { draft.attachments }
        set { draft.attachments = newValue }
    }
    /// 付ける投票。投票の欄を出していなければnil。添付とは一緒に付けられないため、添付があるときは足せない。
    public var poll: PollDraft? {
        get { draft.poll }
        set { edit { draft.poll = newValue } }
    }
    /// サーバーが受け付ける投票の上限。読めるまではMastodonの既定値にする。
    public private(set) var pollLimits = InstanceConfiguration.beforeLoading.pollLimits
    /// 添付したメディアごとの、端末の側だけで持つもの。
    public private(set) var localMedia: [DraftAttachment.ID: LocalMedia<Thumbnail>] = [:] {
        didSet { settleMediaWait() }
    }
    /// 予約する日時。予約の行を出していなければnil。決まりはdocs/compose.mdの「予約投稿」にある。
    public private(set) var scheduledAt: Date? {
        get { draft.scheduledAt }
        set { draft.scheduledAt = newValue }
    }
    /// 再投稿している予約。送れたら`onScheduleRewritten`で取り消させる。決まりはdocs/compose.mdの「投稿欄に戻して再投稿する」にある。
    public private(set) var rewritingSchedule: ScheduledStatus?
    /// 削除して再投稿している自分の投稿。元の投稿は、送るときに削除する。決まりはdocs/compose.mdの「自分の投稿を削除して再投稿する」にある。
    public private(set) var redraft: StatusRedraft?
    /// 投稿の言語のコード。nilなら送らず、サーバーに任せる。決まりはdocs/compose.mdの「投稿の言語」にある。
    public private(set) var language: String? {
        get { draft.language }
        set { draft.language = newValue }
    }
    /// アカウントの既定の言語。決めていないか、まだ読めていなければnil。
    public private(set) var defaultLanguage: String?
    /// この投稿を引用できる人として選んでいる値。引用に対応していないサーバーか、まだ既定を読めていなければnilで、送らない。
    /// 公開範囲で決まる分は含めない。見せる値は`shownQuotePolicy`。決まりはdocs/quote.mdの「引用できる人を決める」にある。
    public private(set) var quotePolicy: QuotePolicy? {
        get { draft.quotePolicy }
        set { draft.quotePolicy = newValue }
    }
    /// アカウントの既定の引用できる人。引用に対応していないサーバーか、まだ読めていなければnil。
    public private(set) var defaultQuotePolicy: QuotePolicy?

    /// 返信先から自動で入れた宛先と注意書き。返信先を替えたとき、自分で書いた部分と見分けるために使う。
    @ObservationIgnored private var initialDraft: StatusDraft
    /// 公開範囲を自分で選んだ。後から既定値が届いても上書きしない。
    private var hasChosenVisibility = false
    /// 書いたものが残っているので、返信先か引用元か、書いているアカウントが替わる前から引き継いでいる範囲。
    @ObservationIgnored private var kept = KeptAudience()
    /// 本文と注意書きのうち、返信先から自動で入れて残っている文字。やめたか替えた返信先のものも含む。
    @ObservationIgnored private var prefilled: [ComposeField: PrefilledText]
    /// ローカル限定を自分で選んだか、下書きや予約で値を入れた。返信先や引用元から決め直すまで、上書きしない。
    @ObservationIgnored private var hasChosenLocalOnly = false
    /// アカウントの既定で、新しい投稿をローカル限定にするか（Hometownの`posting:default:federation`）。送らなかったときにサーバーが使う値。
    private var defaultLocalOnly = false
    /// `defaultLocalOnly`を、書いているアカウントのサーバーから読めた。
    @ObservationIgnored private var hasLoadedDefaultLocalOnly = false
    /// 言語を自分で選んだか、編集や予約の再投稿で元の言語を入れた。後から既定値が届いても上書きしない。
    @ObservationIgnored private var hasChosenLanguage = false
    /// 引用できる人を自分で選んだか、編集や再投稿で元の値を入れた。後から既定値が届いても上書きしない。
    @ObservationIgnored private var hasChosenQuotePolicy = false
    /// 既定の公開範囲を読み終えた、または読めなかった。読み終えるまでは、既定より広い範囲で投稿しないよう、選ばない限り投稿させない。
    private var hasResolvedDefaults = false
    @ObservationIgnored private var defaultVisibility: Status.Visibility?
    /// アカウントの「既定で閲覧注意にする」。最初の添付を足したときに、注意書きの欄を開く。
    @ObservationIgnored private var defaultSensitive = false
    /// サーバーの上限を読めた。読めるまでは、添付の枚数の上限が分からないのでメディアを選ばせない。
    private var hasLoadedConfiguration = false
    /// ペーストか共有で入れた文字にあったURL。決まりはdocs/compose.mdの「URLの後ろに続いた文字」にある。
    @ObservationIgnored private var insertedURLs: [String] = []
    /// `insertedURLs`を忘れるたびに進める。忘れる前に読み始めたペーストを、読み終えたあとに記録しないため。
    @ObservationIgnored private var insertedGeneration = 0
    /// 最後に送った内容。同じ内容を再送するときだけ同じIdempotency-Keyを使い、変えたら別の投稿として新しいキーにする。
    /// 応答だけが失われていた場合に、変えた内容が投稿されないまま成功扱いにならないようにするため。
    @ObservationIgnored private var lastSubmitted: StatusDraft?
    /// 書いているほかのアカウント。ウィンドウのアカウント（`homeAccount`）で書いていればnil。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
    public private(set) var otherAccount: ComposeAccount<Thumbnail>?
    /// ウィンドウに開いているアカウント。下書きはウィンドウが持ち、アカウントを替えて画面を作り直したら`rebind(home:writing:)`で替える。
    @ObservationIgnored public private(set) var homeAccount: ComposeAccount<Thumbnail>
    /// 書いていたアカウントからログアウトして外した返信先か引用元。書いているアカウントのサーバーで探し終えるまで投稿させない（`resolvePendingRetarget(_:)`）。
    /// 返信のつもりの投稿が、探している間に新しい投稿として送られないようにするため。探すのは`WritingAccountSwitcher`。
    public private(set) var pendingRetarget: Target?

    /// 返信先か引用元の投稿。
    public struct Target: Sendable {
        public let status: Status
        public let isReply: Bool
    }

    /// 付いているか、探している返信先か引用元。探している間にアカウントを替えても、付いているものと同じに扱う。
    var target: Target? {
        if let replyTo { return Target(status: replyTo, isReply: true) }
        if let quoteTarget { return Target(status: quoteTarget, isReply: false) }
        return pendingRetarget
    }

    /// 入れた下書き（`insert`）の返信先か引用元で、IDから投稿を読み込んでいるもの。読み終えるまで投稿させない（`resolveInsertedTarget(_:for:)`）。
    /// 読み込めるまでは、投稿欄にラベルが出ず、×で外せないため。読み込むのは`WritingAccountSwitcher`。
    public private(set) var pendingInsertedTarget: InsertedTarget?
    /// `pendingInsertedTarget`が新しく付いたら呼ぶ。`WritingAccountSwitcher`が読み込みを始めるのに使う。
    @ObservationIgnored var onTargetInserted: () -> Void = {}

    /// 「投稿するアカウント」で選び、替えた先のサーバーの機能を読み終えるのを待っている切り替え。待っている間は投稿させない（`finishAccountSwitch`）。
    /// 選んだアカウントで送るつもりの投稿が、読んでいる間に前のアカウントから送られないようにするため。
    /// 下書きを空にするか入れ替えるか、ほかの経路でアカウントを替えたら、待つのをやめる。
    public private(set) var pendingAccountSwitch: PendingAccountSwitch?
    @ObservationIgnored private var accountSwitchGeneration = 0

    /// 待っている、投稿するアカウントの切り替え。
    public struct PendingAccountSwitch: Equatable, Sendable {
        let generation: Int
    }

    /// 入れた下書きの、投稿を読み込む返信先か引用元。
    public struct InsertedTarget: Sendable, Equatable {
        public let id: String
        public let isReply: Bool
    }

    /// 書いているアカウント。
    private var writingAccount: ComposeAccount<Thumbnail> { otherAccount ?? homeAccount }
    /// 書いているアカウントの`ComposeAccount.id`。
    public var writingAccountID: String { writingAccount.id }
    /// 書いているアカウントの、そのサーバーでの自分のアカウントのID。
    public var myAccountID: String { writingAccount.myAccountID }
    /// 投稿するアカウントを替えたあと、新しいサーバーの上限を読むまで、アップロードし直すのを待っている添付。上限に合わせて縮小し直すため。
    @ObservationIgnored private var awaitingReupload: Set<DraftAttachment.ID> = []
    /// 投稿するアカウントを替えた回数。替える前に始めたアップロードが、前のサーバーの結果を書き戻さないようにする。
    @ObservationIgnored private var accountGeneration = 0
    /// 予約の日時を決める今の日付。テストでは決まった日付に差し替える。
    @ObservationIgnored public var now: () -> Date = SystemTime.now
    /// 予約の日時を区切る暦。テストでは決まったタイムゾーンの暦に差し替える。
    @ObservationIgnored public var calendar = Calendar.autoupdatingCurrent
    private var media: ComposeMediaService<Thumbnail> { writingAccount.media }
    /// 下書きの送信とアップロードの所有者。ウィンドウの所有者の子で、ウィンドウを閉じると、送信中のものも止める。
    @ObservationIgnored public let tasks: TaskScope
    @ObservationIgnored private let backgroundTime: @MainActor (String) -> @MainActor () -> Void
    @ObservationIgnored private var uploadTasks: [DraftAttachment.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var thumbnailTasks: [DraftAttachment.ID: Task<Void, Never>] = [:]
    /// 削除した元の投稿から外れるのを待っている添付。投稿の可否が変わるので、変更を見張れるようにする。
    private var releaseTasks: [DraftAttachment.ID: Task<Void, Never>] = [:] {
        didSet { settleMediaWait() }
    }
    /// 書いているアカウントのサーバーで、削除して再投稿する元の投稿を削除するサービス。
    private var redraftService: ComposeRedraftService { writingAccount.redraft }
    /// 送っている間に、再投稿している元の投稿を「削除」で消した。送るのをやめられるところでやめ、送り終えたら空に戻す。
    @ObservationIgnored private var stopsRedraftingAfterSubmit = false
    /// 代替テキストを送っている添付。送っている間は、書き戻してサーバーの値と同じになっても、送り終えるまで投稿させない。
    /// 送り終えた後のサーバーの値が、書き戻した値と違うことがあるため。投稿の可否が変わるので、変更を見張れるようにする。
    private var descriptionTasks: [DraftAttachment.ID: Task<Void, Never>] = [:] {
        didSet { settleMediaWait() }
    }
    /// 添付の準備を待っている投稿の続き。待っていなければnil。
    @ObservationIgnored private var mediaWait: CheckedContinuation<MediaWaitOutcome, Never>?
    @ObservationIgnored private var pickerSelection = MediaPickerSelection()
    @ObservationIgnored private let logger = SciaLog.logger(category: "compose")
    /// 投稿できて、下書きを空に戻したあとに呼ぶ。どのアカウントで送ったときも呼ぶ。送った結果は、送ったアカウントの`ComposeAccount.onSubmitted`に渡る。
    @ObservationIgnored public var onPosted: () -> Void = {}
    /// サーバーの上限のために、設定で選んだより小さく、または低い画質にした。使う人が選んでいない画質の変化なので、知らせる。
    @ObservationIgnored public var onMediaReduced: (MediaAttachment.Kind) -> Void = { _ in }
    /// ペーストしたメディアのうち、添付の上限を超えて足さなかったものの種類。
    @ObservationIgnored public var onPastedMediaSkipped: ([MediaAttachment.Kind]) -> Void = { _ in }
    /// 投稿するアカウントを替えたあとに呼ぶ。今のアカウントに戻ったらnil。呼ぶ側は、そのアカウントのサーバーの上限と既定値を`apply`で入れる。
    @ObservationIgnored public var onAccountChange: (ComposeAccount<Thumbnail>?) -> Void = { _ in }
    /// `WritingAccountSwitcher`が、返信先か引用元を探した結果を下書きに入れたあと、同じ処理の中で呼ぶ。返信先が替わると`text`の宛先も替わるので、入力欄の文をここで入れ替える。
    /// `text`の変化を見張って次の処理で入れ替えると、その前に打った文字と一緒に、入力欄に残っている前の宛先が`text`へ書き戻される。
    @ObservationIgnored public var onTargetResolved: () -> Void = {}

    /// - Parameter backgroundTime: 送っている途中にバックグラウンドへ移っても、送り終えるまでアプリを止めないよう頼む。頼んで、終えるときに呼ぶものを返す。
    ///   OSがバックグラウンドでアプリを止めるUI（iOS）が渡す。止めないUI（macOS）では省き、頼まない。
    /// - Parameter home: ウィンドウのアカウント。`submit`は、ふつうは`AccountSession.submit(_:)`で、そのクライアントで受けた401はセッションへ知らせる。
    public init(
        tasks: TaskScope,
        replyTo: Status? = nil,
        home: ComposeAccount<Thumbnail>,
        backgroundTime: @escaping @MainActor (String) -> @MainActor () -> Void = { _ in {} }
    ) {
        self.tasks = tasks
        self.backgroundTime = backgroundTime
        let draft = replyTo.map { StatusDraft.reply(to: $0, myAccountID: home.myAccountID) } ?? StatusDraft()
        initialDraft = draft
        self.draft = Self.showingWrittenSpoiler(draft)
        prefilled = [.text: PrefilledText(draft.text), .spoiler: PrefilledText(draft.spoilerText)]
        self.replyTo = replyTo
        homeAccount = home
    }

    /// 今の公開範囲で投稿したときに付く、引用できる人。フォロワーのみとメンションした相手のみでは、選んだ値によらず「自分のみ」。
    public var shownQuotePolicy: QuotePolicy? {
        quotePolicy?.effective(for: visibility)
    }

    /// 引用できる人を選べない理由。選べるときと、引用に対応していないサーバーではnil。
    public var quotePolicyFixedReason: String? {
        quotePolicy == nil ? nil : QuotePolicy.fixedReason(for: visibility)
    }

    /// 引用できる人を選べる。公開範囲で「自分のみ」に決まっている間と、送っている間は選べない。
    public var canChooseQuotePolicy: Bool {
        !isPosting && quotePolicy != nil && !QuotePolicy.isFixed(by: visibility)
    }

    /// 既定と違う引用できる人を選んでいる。前の値のまま気づかずに送らないよう、バッジを見せる。公開範囲で決まっている間は、自分で選んだものではないので見せない。
    public var choosesNonDefaultQuotePolicy: Bool {
        quotePolicy != nil && quotePolicy != defaultQuotePolicy && !QuotePolicy.isFixed(by: visibility)
    }

    /// 引用できる人を選ぶ。
    public func choose(quotePolicy: QuotePolicy) {
        guard canChooseQuotePolicy else { return }
        self.quotePolicy = quotePolicy
        hasChosenQuotePolicy = true
    }

    /// 既定と違う言語を選んでいる。前の言語のまま気づかずに送らないよう、コードを見せる。サーバーに任せているときは既定のままとみなす。
    public var choosesNonDefaultLanguage: Bool {
        language != nil && language != defaultLanguage
    }

    /// 言語を選ぶ。nilなら送らずにサーバーに任せる。
    public func choose(language: String?) {
        guard !isPosting else { return }
        self.language = language
        hasChosenLanguage = true
    }

    /// 添付を閲覧注意にして投稿する。
    public var isSensitive: Bool {
        draft.sensitive
    }

    /// 添付のメニューの、閲覧注意を付け外しする項目。
    public var mediaSensitivityToggle: MediaSensitivityToggle {
        guard showsSpoiler else { return .mark }
        return spoilerText.isEmpty ? .unmark : .lockedBySpoiler
    }

    /// 添付のメニューから閲覧注意を付け外しする。付けるときは、閉じた欄に残した注意書きを戻さず、空の欄を開く。閲覧注意だけを付けるつもりで、注意書きまで送らないようにするため。
    /// 注意書きを書いているときは外さない。
    public func setMediaSensitive(_ sensitive: Bool) {
        guard !isPosting else { return }
        if sensitive {
            guard !showsSpoiler else { return }
            spoilerText = ""
            showsSpoiler = true
        } else if mediaSensitivityToggle == .unmark {
            showsSpoiler = false
        }
    }

    public var remainingCharacters: Int {
        maxCharacters - draft.length(charactersReservedPerURL: charactersReservedPerURL)
    }

    /// 投稿ボタンを選択できる。添付の準備が済んでいなくても、失敗したものがなければ選択でき、済むのを待ってから送る。
    public var canPost: Bool {
        !isPosting && pendingRetarget == nil && pendingInsertedTarget == nil && pendingAccountSwitch == nil && (hasResolvedDefaults || hasChosenVisibility || editedStatus != nil)
            && draft.canSubmit(maxCharacters: maxCharacters, charactersReservedPerURL: charactersReservedPerURL, maxMediaAttachments: maxMediaAttachments, pollLimits: pollLimits)
            && !attachments.contains { attachmentStatus(of: $0.id) == .descriptionFailed }
    }

    /// 添付のアップロードと代替テキストの送信が全部済み、待たずに送れる。
    public var isMediaReady: Bool {
        descriptionTasks.isEmpty && draft.mediaIDs != nil
    }

    /// メディアを選べる。枚数の上限をサーバーの値で読むまでは、ピッカーを開かない。
    /// 読めなかったときは、次に書き始めたときに再読み込みする。
    /// 編集している投稿の添付で上限まで埋まっていても開かない。ピッカーの上限の0は、選べないではなく上限なしを意味するため。
    /// 投票の欄を出している間と、引用している間も開かない。Mastodonは投票や引用と添付を一緒に付けられないため。
    public var canAttachMedia: Bool {
        !isPosting && hasLoadedConfiguration && pickerSelectionLimit > 0 && poll == nil && !isQuoting
    }

    /// メディアをペーストできる。ピッカーと違い、上限まで埋まっていても受け付け、入りきらない分を知らせる。
    /// 投票の欄を出している間と、引用している間は受け付けない。
    public var canPasteMedia: Bool {
        !isPosting && hasLoadedConfiguration && poll == nil && !isQuoting
    }

    /// 投票の欄を足せる。添付があるときと引用しているときは、Mastodonが一緒に付けられないため足せない。
    /// 編集では足せない。投票の付いた投稿の編集は、元の投票をそのまま再送する。決まりはdocs/compose.mdの「自分の投稿の編集」にある。
    public var canAddPoll: Bool {
        !isPosting && attachments.isEmpty && editedStatus == nil && !isQuoting
    }

    /// 引用している。再投稿している予約の引用は、引用元の投稿を持たずIDだけを持つ。入れた下書き（`insert`）の引用も、読み込み終えるまではIDだけを持つ。
    public var isQuoting: Bool {
        quoteTarget != nil || draft.quotedStatusID != nil
    }

    /// 返信している。再投稿している予約の返信は、返信先の投稿を持たずIDだけを持つ。入れた下書き（`insert`）の返信も、読み込み終えるまではIDだけを持つ。
    public var isReplying: Bool {
        replyTo != nil || draft.inReplyToID != nil
    }

    /// 予約の行を足せる。Mastodonは編集の予約を受け付けないため、編集では足せない。
    public var canSchedule: Bool {
        !isPosting && editedStatus == nil
    }

    /// 予約の行を出す。日時は1時間より先の、いちばん近い正時にする。足せないときは何もしない。
    public func addSchedule() {
        guard scheduledAt == nil, canSchedule else { return }
        scheduledAt = ScheduledPosting.defaultDate(now: now(), calendar: calendar)
    }

    /// 予約の日時を変える。予約の行を出していなければ何もしない。
    public func setScheduledDate(_ date: Date) {
        guard !isPosting, scheduledAt != nil else { return }
        scheduledAt = date
    }

    /// 予約の行を外し、すぐ投稿する下書きに戻す。
    public func removeSchedule() {
        guard !isPosting else { return }
        scheduledAt = nil
    }

    /// 予約の日時として選べる最も早い日時。
    public var earliestScheduleDate: Date {
        ScheduledPosting.earliestDate(now: now(), calendar: calendar)
    }

    /// 投票の欄を出す。足せないときは何もしない。
    public func addPoll() {
        guard poll == nil, canAddPoll else { return }
        // 締め切りは1日にする。サーバーの上限の外なら、選べるもののうち最初のもの。
        let choices = PollDraft.expiryChoices(within: pollLimits)
        poll = PollDraft(expiresIn: choices.contains(86_400) ? 86_400 : choices.first ?? pollLimits.expirationRange.lowerBound)
    }

    /// 選択肢を書き換える。最後の欄に書くと上限まで空の欄が増え、後ろに空の欄が並ぶと詰める。決まりは`PollDraft.setOption`にある。
    /// 使う人が入力欄で変えたときは、`text`と同じ。
    public func setPollOption(_ text: String, at index: Int) {
        inputDidChange(text, in: .pollOption(index))
    }

    /// 投票の欄を外す。書いた選択肢も捨てる。
    public func removePoll() {
        guard !isPosting else { return }
        poll = nil
    }

    /// 返信先か引用元と、既定値から決まる公開範囲。
    private var resolvedVisibility: Status.Visibility {
        resolvedAudience(from: defaultVisibility ?? .public).visibility
    }

    /// 返信先か引用元と`base`から決まる、公開範囲と、選び直すまで送れないか、ローカル限定。決め方は`StatusDraft.reply`と`StatusDraft.quote`にある。
    private func resolvedAudience(from base: Status.Visibility) -> (visibility: Status.Visibility, needsChoice: Bool, localOnly: Bool?) {
        let draft: StatusDraft? = if let replyTo {
            StatusDraft.reply(to: replyTo, myAccountID: myAccountID, defaultVisibility: base)
        } else if let quoteTarget {
            StatusDraft.quote(of: quoteTarget, defaultVisibility: base)
        } else {
            nil
        }
        guard let draft else { return (base, false, nil) }
        return (draft.visibility, draft.needsVisibilityChoice, draft.localOnly)
    }

    /// 選んでいない公開範囲とローカル限定を、返信先か引用元と、既定値から決め直す。引き継いだ範囲があれば、それと狭いほうにする。送り先は、引き継いだ範囲にしたときのほかは選び直す。
    private func applyResolvedAudience() {
        let audience = resolvedAudience(from: defaultVisibility ?? .public)
        if !hasChosenLocalOnly {
            draft.localOnly = kept.isLocalOnly ? true : audience.localOnly
        }
        guard !hasChosenVisibility else { return }
        draft.visibility = audience.visibility
        draft.needsVisibilityChoice = audience.needsChoice || kept.isUnselected
        draft.destination = nil
        guard let limit = kept.limit else { return }
        let reach = limit.visibility.compareReach(to: audience.visibility)
        if isReplying, audience.visibility == .custom(.limited) {
            // 限定投稿への返信の範囲は、公開範囲のメニューになく選び直せないので、比べられなくても返信先と同じ範囲にする。
            guard reach == .narrower else { return }
        } else if reach == .wider {
            return
        }
        // 比べられずに未選択にするときも、相手をやめたら戻せるよう、替わる前の範囲を入れておく。
        draft.visibility = limit.visibility
        draft.destination = limit.destination
        if reach == .incomparable || limit.isReplyOnly {
            draft.needsVisibilityChoice = true
        }
    }

    /// 書いたものがあれば、替わったあとに引き継ぐ、今の範囲。
    private var audienceToKeep: KeptAudience {
        guard hasContentToPost else { return KeptAudience() }
        return KeptAudience(
            // 公開より広い範囲はないので、公開なら保つものがない。既定が届く前の仮の公開も、これで保たない。
            limit: visibility == .public ? nil : KeptAudience.Limit(visibility: visibility, destination: draft.destination),
            // 替えた先のサーバーで使えずに未選択になった範囲は、相手を替えても、選び直すまで未選択のままにする。
            isUnselected: kept.isUnselected || (hasChosenVisibility && draft.needsVisibilityChoice),
            isLocalOnly: isLocalOnly
        )
    }

    /// 使う人が入力欄の文を変えたら呼ぶ。位置と範囲はUTF-16で数える。
    /// - Parameter selection: 選択していて、`text`に変わったときに置き換わった範囲。その文を消してから書いたものとして扱う（docs/custom-visibility.mdの「書きかけの投稿欄」）。
    ///   変換中の文字の変換、作文ツールの書き換え、取り消し、やり直しでは、選択した文を消して書き始めたのではないので渡さない。
    /// - Parameter caret: 変わったあとのカーソルの位置。変換中なら、変換中の文字の終わり。同じ文字が続くところでは、文を比べただけでは、自動で入れた文字と自分で書いた文字のどちらが消えたのかを決められないため。
    /// - Parameter step: 取り消しかやり直しで変わったなら、そのどちらか。戻った文字が、返信先から自動で入れたものか、同じ文字を自分で書いたものかを、文を比べただけでは決められないため。
    /// - Parameter startsUndo: この変更から、取り消しの新しい1回分が始まる。前の変更と一緒に1回の取り消しで戻るなら、falseにする。取り消しで戻った文と同じ文が、1回分の途中にもあることがあるため。
    public func inputDidChange(_ text: String, in field: ComposeField, replacing selection: Range<Int>? = nil, caret: Int? = nil, by step: ComposeUndoStep? = nil, startsUndo: Bool = true) {
        guard let old = self.text(in: field) else { return }
        // 送っている間は、送った投票と食い違わせない。
        if case .pollOption = field, isPosting { return }
        if let selection {
            var rest = Array(old.utf16)
            rest.removeSubrange(selection.clamped(to: rest.indices))
            edit { setText(String(decoding: rest, as: UTF16.self), in: field, caret: selection.lowerBound, by: nil, startsUndo: startsUndo) }
        }
        edit {
            setText(text, in: field, caret: caret, by: step, startsUndo: startsUndo && selection == nil)
            if case .pollOption(let index) = field {
                draft.poll?.setOption(text, at: index, limits: pollLimits)
            }
        }
    }

    /// 欄の今の文。外した投票の欄のように、その欄がなければnil。
    private func text(in field: ComposeField) -> String? {
        switch field {
        case .text: text
        case .spoiler: spoilerText
        case .pollOption(let index): poll.flatMap { $0.options.indices.contains(index) ? $0.options[index] : nil }
        }
    }

    private func setText(_ text: String, in field: ComposeField, caret: Int?, by step: ComposeUndoStep?, startsUndo: Bool) {
        prefilled[field]?.textDidChange(from: self.text(in: field) ?? "", to: text, caret: caret, by: step, startsUndo: startsUndo)
        switch field {
        case .text: draft.text = text
        case .spoiler where draft.hasSpoiler: draft.spoilerText = text
        case .spoiler: hiddenSpoilerText = text
        case .pollOption(let index): draft.poll?.options[index] = text
        }
    }

    /// 使う人が、書いたものを変える。全部なくなったら、引き継いだ範囲を忘れ、今の相手と既定から決め直す。次に書く投稿を、前の相手の範囲で始めないため。
    private func edit(_ change: () -> Void) {
        change()
        guard !kept.isEmpty, !hasContentToPost else { return }
        kept = KeptAudience()
        applyResolvedAudience()
    }

    /// 書いているアカウントのサーバーが、ローカル限定を受け付けるか（docs/custom-visibility.mdの「ローカル限定」）。
    public var showsLocalOnly: Bool {
        writingAccount.supportsLocalOnly()
    }

    /// 送るとローカル限定になるか。選んでいなければ、サーバーが決める値を出す。返信は返信先から、ほかはアカウントの既定から決まる。
    /// 編集では、元の投稿の値を出す。
    public var isLocalOnly: Bool {
        if let editedStatus { return editedStatus.localOnly == true }
        return draft.localOnly ?? (isReplying ? false : defaultLocalOnly)
    }

    /// ローカル限定を選べるか。編集では変えられない。
    public var canChooseLocalOnly: Bool {
        editedStatus == nil && !isPosting
    }

    /// 選んでいないときにサーバーが決めるローカル限定の値。返信は返信先から、ほかはアカウントの既定から決まる。分からなければnil。
    private var serverDecidedLocalOnly: Bool? {
        if let replyTo { return replyTo.localOnly == true }
        if isReplying { return nil }
        return hasLoadedDefaultLocalOnly ? defaultLocalOnly : nil
    }

    /// 送る下書き。ローカル限定を選んでいなくても、サーバーが決める値が分かれば、web UIと同じくその値をはっきり送る。
    /// 前に送った内容の再送では、前に送った値のままにする。送ったあとに既定が届いて値が変わると、別の投稿として新しいIdempotency-Keyで送り、前の投稿が届いていれば二重になるため。
    private var draftToSend: StatusDraft {
        var draft = self.draft
        if draft.localOnly == nil, editedStatus == nil, showsLocalOnly {
            draft.localOnly = lastSubmitted.map(\.localOnly) ?? serverDecidedLocalOnly
        }
        return draft
    }

    /// ローカル限定にするかを選ぶ。既定と同じ値でも、選んだ値を送る。
    public func setLocalOnly(_ isOn: Bool) {
        guard canChooseLocalOnly, showsLocalOnly else { return }
        draft.localOnly = isOn
        hasChosenLocalOnly = true
        kept.isLocalOnly = false
    }

    /// 書いているアカウントのサーバーで使える独自の公開範囲（docs/custom-visibility.md）。
    public var customVisibilities: CustomVisibilities {
        writingAccount.customVisibilities()
    }

    /// 書いているアカウントのサークルやリストを読む。
    public func audienceDestinations(_ kind: AudienceDestination.Kind) async throws -> [AudienceDestination] {
        try await writingAccount.loadAudienceDestinations(kind)
    }

    /// 公開範囲のボタンに出す、今の公開範囲の名前とアイコン。選び直すまで送れなければ、そう分かる名前にする。
    /// サークルやリストを選んでいれば、その名前にする。
    public var visibilityOption: VisibilityOption {
        if draft.needsVisibilityChoice {
            return VisibilityOption(visibility: visibility, title: ComposeTexts.visibilityUnselected, symbolName: "circle.dashed")
        }
        // 編集では元の投稿の中身で出す。kmyblueの限定投稿への返信は、サーバーが返信先と同じ相手に届ける範囲にする。
        let scope: Status.LimitedScope? = editedStatus?.displayedLimitedScope ?? (isReplying && visibility == .custom(.limited) ? .reply : nil)
        let option = VisibilityOption(visibility, limitedScope: scope, dialect: customVisibilities.dialect)
        guard let destination = draft.destination else { return option }
        let title = destination.name ?? (destination.id == nil ? ComposeTexts.destinationUnselected(destination.kind) : option.title)
        return VisibilityOption(visibility: visibility, title: title, symbolName: option.symbolName)
    }

    /// 選べる公開範囲。引用元がフォロワー限定なら、それより広い範囲は選べない。サーバーが受け付けないため。
    /// Akkomaのローカルの投稿は、ローカルでしか引用できない。
    public func canChoose(_ visibility: Status.Visibility) -> Bool {
        guard editedStatus == nil, !isPosting else { return false }
        guard let limit = quoteTarget.flatMap(StatusDraft.maxVisibility(quoting:)) else { return true }
        if limit == .custom(.local) { return visibility == limit }
        let reach = visibility.compareReach(to: limit)
        return reach == .same || reach == .narrower
    }

    /// インスタンスの上限と、ユーザーの既定の公開範囲、閲覧注意、言語、引用できる人を反映する。公開範囲、言語、引用できる人は、自分で選んでいたら変えない。
    /// 既定の閲覧注意は、この後に最初の添付を足したときから使う。
    /// - Parameter defaultLanguage: 既定の言語。読めなければnilで、今のままにする。既定を決めていなければ`.some(nil)`。
    /// - Parameter accountID: 値を読んだアカウントの`ComposeAccount.id`。nilならウィンドウのアカウント。読んでいる間に書いているアカウントを替えていたら、何もしない。
    ///   前のアカウントのサーバーの上限や既定値で、替えたアカウントの下書きを決めないため。
    /// - Parameter defaultQuotePolicy: 既定の引用できる人。読めなければnilで、今のままにする。引用に対応していないサーバーなら`.some(nil)`で、送らない。
    public func apply(
        configuration: InstanceConfiguration?,
        defaultVisibility: Status.Visibility?,
        defaultSensitive: Bool?,
        defaultLanguage: String?? = nil,
        defaultQuotePolicy: QuotePolicy?? = nil,
        defaultLocalOnly: Bool? = nil,
        accountID: String? = nil
    ) {
        guard (accountID ?? homeAccount.id) == writingAccount.id else { return }
        hasResolvedDefaults = true
        defer { startAwaitingReuploads() }
        if let defaultQuotePolicy {
            self.defaultQuotePolicy = defaultQuotePolicy
            // 対応していないサーバーには、選んでいても送らない。選んだことも忘れ、対応しているサーバーのアカウントに戻したら、その既定から選び直せるようにする。
            if defaultQuotePolicy == nil {
                hasChosenQuotePolicy = false
            }
            if !hasChosenQuotePolicy {
                quotePolicy = defaultQuotePolicy
            }
        }
        if let defaultLanguage {
            self.defaultLanguage = defaultLanguage
            if !hasChosenLanguage {
                language = defaultLanguage
            }
        }
        if let configuration {
            applyLimits(configuration)
            hasLoadedConfiguration = true
        }
        if let defaultSensitive {
            self.defaultSensitive = defaultSensitive
        }
        if let defaultLocalOnly {
            self.defaultLocalOnly = defaultLocalOnly
            hasLoadedDefaultLocalOnly = true
        }
        guard let defaultVisibility else { return }
        self.defaultVisibility = defaultVisibility
        guard !hasChosenVisibility, editedStatus == nil else { return }
        applyResolvedAudience()
    }

    private func applyLimits(_ configuration: InstanceConfiguration) {
        maxCharacters = configuration.maxCharacters
        charactersReservedPerURL = configuration.charactersReservedPerURL
        maxMediaAttachments = configuration.maxMediaAttachments
        mediaDescriptionLimit = configuration.mediaDescriptionLimit
        mediaLimits = configuration.mediaLimits
        pollLimits = configuration.pollLimits
        supportedMediaTypes = configuration.supportedMediaTypes
    }

    /// 編集では公開範囲を変えられないため、選んでも変えない。引用元より広い範囲も変えない。
    /// - Parameter destinationKind: サークルやリストのように、送り先を選ぶ公開範囲ならその種類。選んであった同じ種類の送り先は残し、ほかは選び直させる。
    public func choose(_ visibility: Status.Visibility, destinationKind: AudienceDestination.Kind? = nil) {
        guard canChoose(visibility) else { return }
        self.visibility = visibility
        draft.needsVisibilityChoice = false
        draft.destination = destinationKind.map { kind in
            draft.destination.flatMap { $0.kind == kind ? $0 : nil } ?? AudienceDestination(kind: kind)
        }
        hasChosenVisibility = true
        kept.forgetRange()
    }

    /// サークルやリストの送り先を選ぶ。選んでいる公開範囲の送り先と種類が違えば何もしない。
    public func chooseDestination(_ destination: AudienceDestination) {
        guard !isPosting, editedStatus == nil, draft.destination?.kind == destination.kind else { return }
        draft.destination = destination
    }

    /// 本文のうち、返信先から自動で入れた宛先を除いた、自分で書いた部分。宛先を書き換えていたら本文全体。
    /// 編集では、元の本文も自分で書いたものなので本文全体。
    public var typedText: String {
        guard editedStatus == nil, rewritingSchedule == nil, redraft == nil else { return text }
        return text.hasPrefix(initialDraft.text) ? String(text.dropFirst(initialDraft.text.count)) : text
    }

    public var editChipTitle: String? {
        guard let editedStatus else { return nil }
        guard editedStatus.inReplyToId != nil else { return String(localized: "投稿を編集中", bundle: .module, comment: "編集のラベルの文字。返信の編集なら、誰への返信かも書く。返信先はメンションの中から探し、見つからなければ相手を書かない。") }
        if editedStatus.inReplyToAccountId == myAccountID { return String(localized: "自分への返信を編集中", bundle: .module, comment: "編集のラベルの文字。返信の編集なら、誰への返信かも書く。返信先はメンションの中から探し、見つからなければ相手を書かない。") }
        guard let acct = editedStatus.mentions.first(where: { $0.id == editedStatus.inReplyToAccountId })?.acct else { return String(localized: "返信を編集中", bundle: .module, comment: "編集のラベルの文字。返信の編集なら、誰への返信かも書く。返信先はメンションの中から探し、見つからなければ相手を書かない。") }
        return String(localized: "@\(acct)への返信を編集中", bundle: .module, comment: "編集のラベルの文字。返信の編集なら、誰への返信かも書く。返信先はメンションの中から探し、見つからなければ相手を書かない。")
    }

    /// 返信先を付け替える。nilなら新しい投稿に戻す。
    /// 返信を始めるときは`ComposeStarter.reply(as:_:)`の`begin`の中で呼ぶ。通さずに呼ぶと、先に選択した引用などの応答があとから届き、書いている返信と入れ替わる。
    ///
    /// 自分で書いた本文は残し、前の返信先から自動で入れた宛先だけを入れ替える。宛先を書き換えていたら、本文はそのまま残して新しい宛先を前に足す。
    /// 注意書きも、前の返信先から引き継いだままなら入れ替え、自分で書き換えていれば残す。引き継いだ注意書きがないのに欄を出していれば、自分で開いた欄なので、空でも残す（添付の閲覧注意を外さないため）。
    /// 公開範囲は、新しい返信先と既定から決め直す。新しい投稿で選んだ公開範囲のまま、フォロワー限定の投稿へ公開で返信してしまわないため。
    /// 書いたものが残っていれば、今の公開範囲より広げず、ローカル限定も外さない。決まりはdocs/custom-visibility.mdの「書きかけの投稿欄」にある。
    ///
    /// 送信を待つ間は変えない。送っている下書きと食い違い、成功して空に戻すときに新しい返信先まで消してしまうため。
    /// 同じ投稿を選び直したときも変えない。失敗した投稿を同じIdempotency-Keyで再送できるようにするため。
    /// 返信と引用は一緒に付けないため、引用していれば外す。
    public func setReplyTarget(_ status: Status?) {
        guard !isPosting else { return }
        // 同じ投稿を元の投稿とブーストのように別の場所から選び直したときは、下書きを保ったまま、ラベルが指す先だけを選んだ方にする。
        if let status, status.displayed.id == replyTo?.displayed.id {
            replyTo = status
            return
        }
        guard status != nil || replyTo != nil else { return }
        retarget(to: status.map { StatusDraft.reply(to: $0, myAccountID: myAccountID) } ?? StatusDraft(), replyTo: status, quoteTarget: nil)
    }

    /// 引用元を付け替える。nilなら引用をやめる。返信と引用は一緒に付けないため、返信先があれば外す。
    /// 引用を始めるときは`ComposeStarter.quote(_:as:_:)`の`begin`の中で呼ぶ。引用できるかは、ここでは確かめない。
    /// 自分で書いた本文と注意書き、公開範囲の扱いは、返信先を付け替えるときと同じ。
    /// Mastodonは引用に添付と投票を付けられないため、付けるときは添付と投票を外す。外してよいかは、`ComposeStarter`が先に聞く。
    public func setQuoteTarget(_ status: Status?) {
        guard !isPosting else { return }
        if let status, status.displayed.id == quoteTarget?.displayed.id {
            quoteTarget = status
            return
        }
        guard status != nil || quoteTarget != nil else { return }
        if status != nil {
            removeAllAttachments()
            poll = nil
        }
        retarget(to: status.map { StatusDraft.quote(of: $0) } ?? StatusDraft(), replyTo: nil, quoteTarget: status)
    }

    /// 引用を付けると外れる、添付か投票がある。
    public var hasQuoteConflicts: Bool {
        !attachments.isEmpty || poll != nil
    }

    /// 返信先と引用元を入れ替え、前の返信先から自動で入れた宛先と注意書きだけを入れ替える。
    ///
    /// 予約の再投稿の間は、再投稿を続けたまま付け替える（docs/compose.mdの「投稿欄に戻して再投稿する」）。本文と注意書きは予約したもので、自動で入れたものではないので、丸ごと残す。
    /// 注意書きは、欄を隠していても、中身と出しているかを変えない。
    /// 公開範囲は、既定ではなく、今の範囲と新しい返信先や引用元の狭いほうにし、今の範囲より広げない。予約で選んだ範囲を黙って広げないため。
    /// 決まった範囲は選んだものとして扱い、あとから届く既定の公開範囲でも広げない。予約が公開範囲を送っておらず、既定もまだ届いていないときだけは、
    /// 保つ範囲がないので、届いた既定と新しい相手から決める。
    private func retarget(to draft: StatusDraft, replyTo: Status?, quoteTarget: Status?) {
        pendingRetarget = nil
        pendingInsertedTarget = nil
        let typed = typedText
        let isRewriting = rewritingSchedule != nil
        let kept = audienceToKeep
        let keepsSpoiler = isRewriting || (showsSpoiler && (spoilerText != initialDraft.spoilerText || initialDraft.spoilerText.isEmpty))
        let current = self.draft
        let mentionLength = current.text.utf16.count - typed.utf16.count
        initialDraft = draft
        self.replyTo = replyTo
        self.quoteTarget = quoteTarget
        // 返信先と引用元のID、Idempotency-Keyは新しい下書きのものにし、書いたものは今のまま残す。
        var next = draft
        next.text = draft.text + typed
        next.visibility = current.visibility
        next.destination = current.destination
        next.localOnly = current.localOnly
        next.needsVisibilityChoice = current.needsVisibilityChoice
        next.attachments = current.attachments
        next.poll = current.poll
        next.scheduledAt = current.scheduledAt
        next.language = current.language
        next.quotePolicy = current.quotePolicy
        prefilled[.text, default: PrefilledText()].replacePrefix(ofLength: mentionLength, withLength: draft.text.utf16.count)
        if keepsSpoiler {
            next.spoilerText = current.spoilerText
            next.hasSpoiler = current.hasSpoiler
            self.draft = next
        } else {
            prefilled[.spoiler] = PrefilledText(draft.spoilerText)
            load(next)
        }
        let currentVisibility = current.visibility
        lastSubmitted = nil
        if isRewriting {
            guard hasChosenVisibility || hasResolvedDefaults else { return }
            // 予約で選んだ範囲は広げない。どちらが狭いか決められなければ、選び直すまで送れなくする（docs/custom-visibility.md）。
            let resolved = resolvedAudience(from: currentVisibility)
            let reach = currentVisibility.compareReach(to: resolved.visibility)
            if resolved.needsChoice || reach == .incomparable {
                self.draft.needsVisibilityChoice = true
            } else if reach == .wider {
                visibility = resolved.visibility
                self.draft.destination = nil
            }
            if resolved.localOnly == true {
                self.draft.localOnly = true
            }
            hasChosenVisibility = true
        } else {
            hasChosenVisibility = false
            hasChosenLocalOnly = false
            self.kept = kept
            applyResolvedAudience()
        }
    }

    public var rewriteChipTitle: String? {
        guard rewritingSchedule != nil else { return nil }
        if let quoteTarget { return String(localized: "@\(quoteTarget.displayed.account.acct)の投稿の引用の予約を再投稿中", bundle: .module, comment: "予約の再投稿のラベルの文字。返信か引用の予約なら、そう書く。予約から戻した返信先と引用元は投稿を持たないので、相手は書かない。再投稿している間に付け替えた返信先と引用元は、投稿を持っているので、相手を書く。") }
        if let replyTo { return String(localized: "@\(replyTo.displayed.account.acct)への返信の予約を再投稿中", bundle: .module, comment: "予約の再投稿のラベルの文字。返信か引用の予約なら、そう書く。予約から戻した返信先と引用元は投稿を持たないので、相手は書かない。再投稿している間に付け替えた返信先と引用元は、投稿を持っているので、相手を書く。") }
        if initialDraft.quotedStatusID != nil { return String(localized: "予約した引用を再投稿中", bundle: .module, comment: "予約の再投稿のラベルの文字。返信か引用の予約なら、そう書く。予約から戻した返信先と引用元は投稿を持たないので、相手は書かない。再投稿している間に付け替えた返信先と引用元は、投稿を持っているので、相手を書く。") }
        if initialDraft.inReplyToID != nil { return String(localized: "予約した返信を再投稿中", bundle: .module, comment: "予約の再投稿のラベルの文字。返信か引用の予約なら、そう書く。予約から戻した返信先と引用元は投稿を持たないので、相手は書かない。再投稿している間に付け替えた返信先と引用元は、投稿を持っているので、相手を書く。") }
        return String(localized: "予約を再投稿中", bundle: .module, comment: "予約の再投稿のラベルの文字。返信か引用の予約なら、そう書く。予約から戻した返信先と引用元は投稿を持たないので、相手は書かない。再投稿している間に付け替えた返信先と引用元は、投稿を持っているので、相手を書く。")
    }

    public var redraftChipTitle: String? {
        guard let redraft else { return nil }
        if redraft.deletion == .done { return String(localized: "削除した投稿を再投稿中", bundle: .module, comment: "削除して再投稿のラベルの文字。返信か引用なら、そう書く。元の投稿を削除したあとは、もうないことが分かるように書く。返信先と引用元の投稿は持たないので、相手は書かない。") }
        if initialDraft.quotedStatusID != nil { return String(localized: "引用を削除して再投稿中", bundle: .module, comment: "削除して再投稿のラベルの文字。返信か引用なら、そう書く。元の投稿を削除したあとは、もうないことが分かるように書く。返信先と引用元の投稿は持たないので、相手は書かない。") }
        if initialDraft.inReplyToID != nil { return String(localized: "返信を削除して再投稿中", bundle: .module, comment: "削除して再投稿のラベルの文字。返信か引用なら、そう書く。元の投稿を削除したあとは、もうないことが分かるように書く。返信先と引用元の投稿は持たないので、相手は書かない。") }
        return String(localized: "削除して再投稿中", bundle: .module, comment: "削除して再投稿のラベルの文字。返信か引用なら、そう書く。元の投稿を削除したあとは、もうないことが分かるように書く。返信先と引用元の投稿は持たないので、相手は書かない。")
    }

    /// 捨てると失われる、自分で書いたものがある。編集と予約の再投稿は書き換えていなくても、始めたこと自体を失うものとして扱う。
    /// 返信先から自動で入れた宛先と注意書きは数えない。
    public var hasWrittenContent: Bool {
        hasContentBesideTexts
            || !typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (!spoilerText.isEmpty && spoilerText != initialDraft.spoilerText)
    }

    /// `hasWrittenContent`のうち、投稿に付くものがある。公開範囲を引き継ぐかを、これで決める。
    /// 返信先から自動で入れた宛先と注意書きは、一部を消したあとに残っているものも数えない。
    /// 欄を隠した注意書きも、投稿に付かず、見えてもいないので数えない。数えると、何も書いていないように見える投稿欄から、次の投稿が前の相手の範囲で始まる。
    private var hasContentToPost: Bool {
        hasContentBesideTexts
            || (!typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isWritten(text, in: .text))
            || (draft.hasSpoiler && draft.spoilerText != initialDraft.spoilerText && isWritten(draft.spoilerText, in: .spoiler))
    }

    /// 本文と注意書きのほかに、捨てると失われるものがある。
    private var hasContentBesideTexts: Bool {
        editedStatus != nil
            || rewritingSchedule != nil
            || redraft != nil
            || !attachments.isEmpty
            || !(poll?.filledOptions.isEmpty ?? true)
    }

    /// 欄の`text`に、自分で書いた文字がある。
    private func isWritten(_ text: String, in field: ComposeField) -> Bool {
        !(prefilled[field]?.removed(from: text) ?? text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 下書きを捨てて空の状態（`reset()`のあと）に戻せる。空の状態のときと、送っている間は戻せない。送れなかったときに再送できるよう、下書きを残すため。
    public var canDiscardDraft: Bool {
        guard !isPosting else { return false }
        return hasWrittenContent
            || !text.isEmpty
            || !spoilerText.isEmpty
            || isReplying
            || isQuoting
            || showsSpoiler
            || poll != nil
            || scheduledAt != nil
            || visibility != resolvedVisibility
            || draft.destination != nil
            // 言語のバッジの判定（`choosesNonDefaultLanguage`）は、サーバーに任せる（nil）を既定扱いにするため使わない。
            || language != defaultLanguage
            || quotePolicy != defaultQuotePolicy
    }

    /// ペーストを読み始めたときの下書き。読み終えたら`noteInsertedText(_:token:)`に渡す。
    public var insertedTextToken: InsertedTextToken {
        InsertedTextToken(generation: insertedGeneration)
    }

    /// ペーストか共有で入れた文字のURLを記録する。決まりはdocs/compose.mdの「URLの後ろに続いた文字」にある。
    /// - Parameter token: 読み始めたときの`insertedTextToken`。そのあと下書きを空に戻すか本文を入れ替えていたら、記録しない。
    public func noteInsertedText(_ inserted: String, token: InsertedTextToken? = nil) {
        guard token == nil || token == insertedTextToken else { return }
        for url in LinkTitling.urls(in: inserted) where !insertedURLs.contains(where: { $0.utf8.elementsEqual(url.utf8) }) {
            insertedURLs.append(url)
        }
    }

    /// 本文のURLのうち、ペーストか共有で入れたURLの後ろに文字が続いたもの。
    public var extendedURLs: [ExtendedURL] {
        ExtendedURL.find(in: text, inserted: insertedURLs)
    }

    /// 前の下書きにペーストした文字のURLと、返信先から自動で入れた文字を忘れる。
    private func forgetPreviousText() {
        insertedURLs = []
        insertedGeneration += 1
        prefilled = [:]
    }

    /// `extendedURLs`の続いた文字の前に改行を入れる。
    public func separateExtendedURLs() {
        text = ExtendedURL.separating(extendedURLs, in: text)
    }

    /// 自分の投稿の編集を始める。今の下書きは捨てる。送っている間は始めずfalseを返す。
    /// `ComposeStarter.edit(_:as:_:)`の`begin`の中で呼ぶ。今の下書きを捨ててよいかは、そこで聞く。
    /// 投票を再送できない投稿（締め切りまで5分を切った）でも、下書きを変えずにfalseを返す。
    /// 本文と注意書きは、HTMLの`content`ではなく、書いたときのソースから入れる。
    /// - Parameter account: 投稿を書いたアカウント。今のアカウントならnil。投稿するアカウントをそのアカウントにしてから始める。
    @discardableResult
    public func beginEditing(_ status: Status, source: StatusSource, now: Date = SystemTime.now(), as account: ComposeAccount<Thumbnail>? = nil) -> Bool {
        guard !isPosting, let draft = StatusDraft.edit(of: status, source: source, now: now) else { return false }
        enterAccount(account)
        removeAllAttachments()
        initialDraft = draft
        editedStatus = status
        replyTo = nil
        quoteTarget = nil
        load(draft)
        rewritingSchedule = nil
        redraft = nil
        hasChosenLanguage = true
        hasChosenQuotePolicy = true
        forgetPreviousText()
        lastSubmitted = nil
        hasChosenVisibility = false
        return true
    }

    /// 予約した投稿を再投稿し始める。今の下書きは捨てる。送っている間は始めずfalseを返す。
    /// `ComposeStarter.rewrite(_:)`の`begin`の中で呼ぶ。今の下書きを捨ててよいかは、そこで聞く。
    /// 予約したときの内容と日時を戻す。元の予約は、送れたあとに取り消させる。
    @discardableResult
    public func beginRewriting(_ scheduled: ScheduledStatus) -> Bool {
        guard !isPosting else { return false }
        leaveOtherAccount()
        // 公開範囲を送っていない予約は、既定の公開範囲にする。まだ届いていなければ、届いたときに`apply`が入れ直す。
        let draft = StatusDraft.rewrite(of: scheduled, defaultVisibility: defaultVisibility ?? .public, myAccountID: myAccountID)
        removeAllAttachments()
        initialDraft = draft
        editedStatus = nil
        replyTo = nil
        quoteTarget = nil
        load(draft)
        // 予約から戻した添付は端末にファイルがなく、サーバーのメディアで描く。代替テキストを送れなかったことは、ほかの添付と同じくここに持つ。
        // 再読み込みするファイルがないので、読み込みを再送することはない。
        for attachment in draft.attachments {
            localMedia[attachment.id] = LocalMedia(assetIdentifier: nil) { _ in throw CocoaError(.fileNoSuchFile) }
        }
        rewritingSchedule = scheduled
        redraft = nil
        // 言語を送っていない予約は、送らずにサーバーに任せたままにする。
        hasChosenLanguage = true
        // 引用できる人を送っていない予約は、既定にする。まだ届いていなければ、届いたときに`apply`が入れる。
        quotePolicy = draft.quotePolicy ?? defaultQuotePolicy
        hasChosenQuotePolicy = draft.quotePolicy != nil
        forgetPreviousText()
        lastSubmitted = nil
        // 予約したときの公開範囲を、あとから届く既定の公開範囲で上書きしない。公開範囲を送っていない予約は、既定の公開範囲が届くのを待つ。
        hasChosenVisibility = scheduled.params.visibility != nil
        return true
    }

    /// 自分の投稿を削除して再投稿し始める。今の下書きは捨てる。送っている間は始めずfalseを返す。
    /// `ComposeStarter.redraft(_:as:_:)`の`begin`の中で呼ぶ。今の下書きを捨ててよいかは、そこで聞く。
    /// 元の投稿は、送るときに削除する。本文と注意書きは、HTMLの`content`ではなく、書いたときのソースから入れる。
    /// - Parameter account: 投稿を書いたアカウント。今のアカウントならnil。投稿するアカウントをそのアカウントにしてから始める。
    /// - Parameter configuration: `account`のサーバーの上限。読めていれば渡す。投票の締め切りを、そのサーバーで選べるものにするため。
    ///   アカウントを替えると上限は読む前の値に戻り、あとから`apply`で読んでも、決めた締め切りは選び直さない。
    @discardableResult
    public func beginRedrafting(_ status: Status, source: StatusSource, as account: ComposeAccount<Thumbnail>? = nil, configuration: InstanceConfiguration? = nil) -> Bool {
        guard !isPosting else { return false }
        enterAccount(account)
        if let configuration {
            applyLimits(configuration)
            hasLoadedConfiguration = true
        }
        let draft = StatusDraft.redraft(of: status, source: source, pollLimits: pollLimits)
        removeAllAttachments()
        initialDraft = draft
        editedStatus = nil
        replyTo = nil
        quoteTarget = nil
        load(draft)
        // 元の投稿の添付は端末にファイルがなく、サーバーのメディアで描く。予約の再投稿と同じく、再読み込みするファイルはない。
        for attachment in draft.attachments {
            localMedia[attachment.id] = LocalMedia(assetIdentifier: nil) { _ in throw CancellationError() }
        }
        rewritingSchedule = nil
        redraft = StatusRedraft(status: status)
        hasChosenLanguage = true
        hasChosenQuotePolicy = true
        forgetPreviousText()
        lastSubmitted = nil
        // 元の投稿の公開範囲を、あとから届く既定の公開範囲で上書きしない。
        hasChosenVisibility = true
        return true
    }

    /// `incoming`を今の下書きの後ろに足せない理由。足せればnil。決まりはdocs/compose.mdの「下書きを入れる」にある。
    public func appendingObstacle(_ incoming: StatusDraft) -> DraftMergeObstacle? {
        do {
            _ = try StatusDraft(appending: incoming, to: draft)
            return nil
        } catch {
            return error
        }
    }

    /// `incoming`を下書きに入れる。決まりはdocs/compose.mdの「下書きを入れる」にある。送っている間と、足せないときは何もせずfalseを返す。
    /// `ComposeStarter.insert(_:write:cancel:)`の`write`の中で呼ぶ。足すか、今の下書きを捨てるかは、そこで聞く。
    /// 返信先と引用元はIDだけを受け取る。新しく付いたら`pendingInsertedTarget`に置き、`WritingAccountSwitcher`が投稿を読み込んで付けるまで投稿させない。
    /// - Parameter replacing: 今の下書きを捨ててから入れる。
    /// - Parameter media: `incoming`の添付の、端末の側で持つもの。アップロードが済んでいない添付は、これを読み込んで送る。
    @discardableResult
    public func insert(_ incoming: StatusDraft, media: [DraftAttachment.ID: LocalMedia<Thumbnail>] = [:], replacing: Bool) -> Bool {
        guard !isPosting else { return false }
        pendingAccountSwitch = nil
        if replacing {
            // 空の下書きにも入れられない下書きなら、今の下書きを捨てずに断る。
            guard (try? StatusDraft(appending: incoming, to: StatusDraft(), prefersIncoming: true)) != nil else { return false }
            reset()
        }
        guard let merged = try? StatusDraft(appending: incoming, to: draft, prefersIncoming: replacing) else { return false }
        let base = draft
        let previousVisibility = visibility
        let shown = Self.showingWrittenSpoiler(merged)
        if shown.hasSpoiler, !base.hasSpoiler {
            hiddenSpoilerText = ""
            prefilled[.spoiler] = nil
        }
        draft = shown
        for attachment in incoming.attachments {
            // 端末にファイルのない添付は、予約の再投稿と同じく、サーバーのメディアで描き、再読み込みしない。
            localMedia[attachment.id] = media[attachment.id] ?? LocalMedia(assetIdentifier: nil) { _ in throw CocoaError(.fileNoSuchFile) }
            switch attachment.state {
            case .uploading: startUpload(attachment.id)
            case .processing(let serverID): startAwaitingProcessing(attachment.id, serverID: serverID)
            case .uploaded: sendDescriptionIfNeeded(attachment.id)
            case .failed: break
            }
        }
        // 渡された公開範囲、言語、引用できる人を、あとから届く既定の値で上書きしない。
        // 公開の範囲は狭めないので、選んだものとして扱わない。
        if visibility != previousVisibility || incoming.visibility != .public {
            hasChosenVisibility = true
        }
        if incoming.language != nil {
            hasChosenLanguage = true
        }
        if incoming.quotePolicy != nil {
            hasChosenQuotePolicy = true
        }
        if let id = merged.inReplyToID, id != base.inReplyToID {
            pendingInsertedTarget = InsertedTarget(id: id, isReply: true)
        } else if let id = merged.quotedStatusID, id != base.quotedStatusID {
            pendingInsertedTarget = InsertedTarget(id: id, isReply: false)
        }
        noteInsertedText(incoming.text)
        // 返信先と引用元が変わっても、本文が同じなら前に送った内容を再送してしまう（`submission(of:)`）ので、前に送った内容を忘れる。
        lastSubmitted = nil
        if pendingInsertedTarget != nil {
            // ログアウトで外した返信先か引用元は、入れたものに替わるので、もう探さない。
            pendingRetarget = nil
            onTargetInserted()
        }
        return true
    }

    /// 入れた下書きの返信先か引用元を読み込み終えたら呼ぶ。読み込めた投稿を付け、読み込めなければ外して、投稿できるようにする。
    /// 読み込んでいる間に返信先を付け替えるか下書きを捨てていたら、もう待っていないので何もしない。
    /// - Parameter found: 書いているアカウントのサーバーで読み込んだ投稿。読み込めないか引用できなければnil。
    func resolveInsertedTarget(_ found: Status?, for target: InsertedTarget) {
        guard pendingInsertedTarget == target else { return }
        pendingInsertedTarget = nil
        if let found {
            if target.isReply {
                replyTo = found
            } else {
                quoteTarget = found
                if let limit = StatusDraft.maxVisibility(quoting: found), !canChoose(visibility) {
                    // どちらが狭いか決められなければ、勝手に変えずに選び直させる（docs/custom-visibility.mdの「届く範囲を比べる」）。
                    if visibility.compareReach(to: limit) == .incomparable {
                        // 引用をやめたら、入れた公開範囲に戻す。
                        kept.limit = audienceToKeep.limit
                        hasChosenVisibility = false
                        draft.needsVisibilityChoice = true
                    } else {
                        visibility = limit
                        draft.destination = nil
                    }
                }
                if found.localOnly == true {
                    draft.localOnly = true
                }
            }
            return
        }
        // 入れた公開範囲は、外したあとも広げない。書いて隠した注意書きも残す。
        let kept = hasChosenVisibility ? draft : nil
        let hidden = hiddenSpoilerText
        let prefilledSpoiler = prefilled[.spoiler]
        retarget(to: StatusDraft(), replyTo: nil, quoteTarget: nil)
        if let kept {
            visibility = kept.visibility
            draft.destination = kept.destination
            draft.needsVisibilityChoice = kept.needsVisibilityChoice
            hasChosenVisibility = true
        }
        if !showsSpoiler {
            hiddenSpoilerText = hidden
            prefilled[.spoiler] = prefilledSpoiler
        }
    }

    /// 下書きを値ごと入れ替える。項目を1つずつ移すと、`StatusDraft`に項目が足されたときに移し忘れるため。
    private func load(_ draft: StatusDraft) {
        pendingInsertedTarget = nil
        hiddenSpoilerText = ""
        self.draft = Self.showingWrittenSpoiler(draft)
        kept = KeptAudience()
        hasChosenLocalOnly = draft.localOnly != nil
    }

    /// 注意書きに文があれば、欄を出しているものにする（`StatusDraft.hasSpoiler`）。
    private static func showingWrittenSpoiler(_ draft: StatusDraft) -> StatusDraft {
        var draft = draft
        draft.hasSpoiler = draft.hasSpoiler || !draft.spoilerText.isEmpty
        return draft
    }

    /// 下書きを空にして、返信先のない新しい投稿に戻す。編集していれば、編集をやめる。
    /// ほかのアカウントで書いていれば、今のアカウントに戻す。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
    public func reset() {
        pendingRetarget = nil
        leaveOtherAccount()
        replyTo = nil
        quoteTarget = nil
        editedStatus = nil
        rewritingSchedule = nil
        redraft = nil
        removeAllAttachments()
        initialDraft = StatusDraft()
        load(initialDraft)
        forgetPreviousText()
        lastSubmitted = nil
        hasChosenVisibility = false
        applyResolvedAudience()
        // 選んだ言語を次の投稿に残さない。たまに英語で書いたあとの投稿まで、英語として送らないため。
        hasChosenLanguage = false
        language = defaultLanguage
        hasChosenQuotePolicy = false
        quotePolicy = defaultQuotePolicy
    }

    /// 投稿するアカウントを替える。nilなら今のアカウントに戻す。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
    /// 「投稿するアカウント」で選択したアカウントに替えるときは`WritingAccountSwitcher.choose(_:)`を使う。ここで替えると、返信先と引用元は新しいサーバーで探されずに外れる。
    /// 書いた本文、注意書き、投票、予約、言語は残す。返信先と引用元は、前のアカウントのサーバーでのIDなので外す。
    /// 添付は、新しいサーバーの上限を`apply`で読んでから、そのサーバーへアップロードし直す。
    /// 今の公開範囲かローカル限定を新しいサーバーで使えなければ、公開範囲を未選択にして、選び直すまで送らせない（docs/custom-visibility.mdの「書きかけの投稿欄」）。
    /// 送っている間と、編集、削除して再投稿、予約の再投稿の間は替えずにfalseを返す。どれも前のアカウントのサーバーの投稿を指すため。
    /// 予約の再投稿の間でも、同じアカウントのままならtrueを返す。返信先と引用元は付け替えられるため（`setReplyTarget`）。
    /// 編集と再投稿を、そのアカウントの投稿で始めるときは、`beginEditing`と`beginRedrafting`にアカウントを渡す。
    @discardableResult
    public func switchAccount(to account: ComposeAccount<Thumbnail>?) -> Bool {
        pendingAccountSwitch = nil
        guard !isPosting, editedStatus == nil, redraft == nil else { return false }
        guard account?.id != otherAccount?.id else { return true }
        guard canMoveToAnotherServer else { return false }
        moveToAnotherServer(account)
        return true
    }

    /// 「投稿するアカウント」で選んだアカウントへ、替えた先のサーバーの機能を読み終えてから替えるのを待ち始める。前に待っていたものはやめる。
    func beginAccountSwitch() -> PendingAccountSwitch {
        accountSwitchGeneration += 1
        let pending = PendingAccountSwitch(generation: accountSwitchGeneration)
        pendingAccountSwitch = pending
        return pending
    }

    /// 待っていた切り替えを、替えずにやめる。替えた先のサーバーの機能を読めなかったときなどに呼ぶ。ほかの切り替えを待っていれば何もしない。
    func cancelAccountSwitch(_ pending: PendingAccountSwitch) {
        guard pendingAccountSwitch == pending else { return }
        pendingAccountSwitch = nil
    }

    /// 待っていた切り替えで、`account`に替える。返信先か引用元を替えた先のサーバーで探し直していれば、`replyTo`か`quoteTarget`に渡して付け直す。
    /// 替えたらtrue。待つのをやめていたら（下書きを空にした、入れ替えた、ほかの経路でアカウントを替えた、選び直した）、何もせずfalseを返す。
    @discardableResult
    func finishAccountSwitch(_ pending: PendingAccountSwitch, to account: ComposeAccount<Thumbnail>?, replyTo: Status? = nil, quoteTarget: Status? = nil) -> Bool {
        guard pendingAccountSwitch == pending, switchAccount(to: account) else { return false }
        // 付け直すと公開範囲を返信先や引用元から決め直すので、替えた先で使えなかった公開範囲を選び直させるのを、付け直したあとも保つ。
        let needsChoice = hasChosenVisibility && draft.needsVisibilityChoice
        if let replyTo {
            setReplyTarget(replyTo)
        } else if let quoteTarget {
            setQuoteTarget(quoteTarget)
        }
        if needsChoice {
            draft.needsVisibilityChoice = true
            hasChosenVisibility = true
        }
        return true
    }

    /// 移す先のアカウントのサーバーで、今選んでいる公開範囲とローカル限定を使えるか（docs/custom-visibility.mdの「書きかけの投稿欄」）。
    /// - Parameter isWritten: falseなら、何も書いていないものとして答える。返信か引用の途中なら、移すと公開範囲を既定から決め直すので、使えるものとして扱う。
    private func audienceFits(_ account: ComposeAccount<Thumbnail>, isWritten: Bool) -> Bool {
        // 返信先や引用元を外して決め直すとローカル限定が外れるので、返信と引用の途中でも先に確かめる。
        // アカウントの既定でローカル限定になるだけの下書きも、自分で選んだときと同じく扱う。
        if isLocalOnly, isWritten || !kept.isLocalOnly, !account.supportsLocalOnly() { return false }
        guard isWritten || (!isReplying && !isQuoting && pendingRetarget == nil && !kept.hasRange) else { return true }
        // 限定投稿への返信の範囲は、替えた先で見つけた返信先から決め直す。
        return audienceToKeep.limit?.isReplyOnly == true || account.canUse(visibility)
    }

    /// 送っていない下書きで、ほかのサーバーへ移せるか。
    private var canMoveToAnotherServer: Bool {
        !isPosting && !pointsToServerPost
    }

    /// 書いているアカウントのサーバーにある投稿（編集、削除して再投稿、予約の再投稿）を指している。ほかのサーバーへは移せないので、
    /// 書いているアカウントからログアウトすると捨てる（`rebind(home:writing:)`）。
    public var pointsToServerPost: Bool {
        // 添付はみな、端末のファイルから選んだかペーストしたもの。編集や再投稿の添付は、サーバーにしかないので移せない。
        editedStatus != nil || redraft != nil || rewritingSchedule != nil || !attachments.allSatisfy { localMedia[$0.id] != nil }
    }

    /// 書いているアカウントを、ほかのサーバーのアカウントにする。返信先と引用元を外し、添付は新しいサーバーの上限を読んでからアップロードし直す。
    /// 今の公開範囲かローカル限定を新しいサーバーで使えなければ、公開範囲を未選択にして、選び直すまで送らせない。
    private func moveToAnotherServer(_ account: ComposeAccount<Thumbnail>?) {
        let destination = account ?? homeAccount
        let fits = audienceFits(destination, isWritten: hasContentToPost)
        let fitsWithoutWriting = audienceFits(destination, isWritten: false)
        // サークルやリストのIDはアカウントごとのものなので、持っていかずに選び直させる。
        if let kind = draft.destination?.kind {
            draft.destination = AudienceDestination(kind: kind)
        }
        let limit = audienceToKeep.limit
        if hasContentToPost, isLocalOnly, !hasChosenLocalOnly {
            // アカウントの既定でオンになっているだけのローカル限定も、既定を忘れたときに外さない。
            draft.localOnly = true
            kept.isLocalOnly = true
        }
        pendingRetarget = nil
        otherAccount = account
        if isReplying || isQuoting {
            retarget(to: StatusDraft(), replyTo: nil, quoteTarget: nil)
        }
        lastSubmitted = nil
        forgetServerDefaults()
        if !hasChosenVisibility {
            kept.limit = limit
            if hasContentToPost {
                // 返信先か引用元を外したときに、前のアカウントの既定で狭めた分を戻す。
                applyResolvedAudience()
            }
        }
        if !writingAccount.supportsLocalOnly() {
            draft.localOnly = nil
            hasChosenLocalOnly = false
            kept.isLocalOnly = false
        }
        for attachment in attachments {
            prepareReupload(attachment.id)
        }
        if !fits {
            draft.needsVisibilityChoice = true
            // あとから届く既定の公開範囲で、選び直すまで送れない状態を外さない。書いたもののためだけに未選択にしたなら、書いたものを消したら外す。
            if fitsWithoutWriting {
                kept.isUnselected = true
            } else {
                hasChosenVisibility = true
            }
        }
        onAccountChange(account)
    }

    /// `rebind(home:writing:)`で、下書きをどう扱ったか。
    enum Rebinding: Equatable {
        /// 書いていたアカウントのまま。探していた返信先か引用元があれば、呼ぶ側が探し直す。
        case kept
        /// ウィンドウのアカウントに付いていった。
        case followed
        /// ウィンドウのアカウントに付いていくには、新しいサーバーの機能を読み、返信先か引用元があれば探し直す必要がある。それまでは書いていたアカウントのまま残す。
        /// 今の公開範囲かローカル限定を使えるかも、読んでから決める。画面を作り直した直後は、新しいアカウントのサーバーの機能をまだ読んでいないため。
        /// 呼ぶ側が、「投稿するアカウント」でウィンドウのアカウントを選んだときと同じく替える。
        case awaitingSwitch
        /// 書いていたアカウントからログアウトしていたので、ウィンドウのアカウントに戻した。付いているか探していた返信先か引用元は`pendingRetarget`に残るので、呼ぶ側が探す。
        /// 入れた下書きの返信先か引用元で、まだ読み込めていなかったものは、ログアウトしたアカウントのサーバーのIDしか分からず、もう読めないので外して`lost`に入れる。
        case returned(lost: InsertedTarget?)
        /// 書いていたアカウントからログアウトしていて、ウィンドウのアカウントでは続けられない下書き（その投稿の編集や再投稿）なので捨てた。
        case discarded
    }

    /// アカウントを替えて画面を作り直したときに、新しい画面の、ウィンドウのアカウントと書いているアカウントに再接続する。決まりはdocs/compose.mdの「アカウントを変えるとき」にある。
    /// このあとに要る読み込みは、`WritingAccountSwitcher.rebind()`が行う。
    /// - Parameters:
    ///   - home: 新しい画面の、ウィンドウのアカウント。
    ///   - writing: 書いていたアカウントを、新しい画面で作り直したもの。そのアカウントからログアウトしていればnil。書いていたのが`home`と同じアカウントなら使わない。
    @discardableResult
    func rebind(home: ComposeAccount<Thumbnail>, writing: ComposeAccount<Thumbnail>?) -> Rebinding {
        // 画面を作り直すと、読んでいた処理は止まるので、待つのをやめる。
        pendingAccountSwitch = nil
        let writingID = writingAccount.id
        let followsHome = otherAccount == nil
        homeAccount = home
        if writingID == home.id {
            // 同じアカウントにログインし直したか、選んでいたアカウントにウィンドウを切り替えた。同じサーバーなので、添付も既定値もそのまま使う。
            if otherAccount != nil {
                otherAccount = nil
                onAccountChange(nil)
            }
            return .kept
        }
        guard let writing else {
            // 送っている途中なら、ログアウトしたアカウントの送り先は送らずに失敗するので、再送できるようウィンドウのアカウントへ移す。
            guard !pointsToServerPost else {
                reset()
                return .discarded
            }
            let lost = pendingInsertedTarget
            if let lost {
                resolveInsertedTarget(nil, for: lost)
            }
            let dropped = target
            // 添付の準備を待って送る途中なら、待つのをやめる。準備が済んだあとに、使う人が選んでいないウィンドウのアカウントで送らないため。
            cancelWaitingForMedia()
            moveToAnotherServer(nil)
            pendingRetarget = dropped
            return .returned(lost: lost)
        }
        otherAccount = writing
        guard followsHome, canMoveToAnotherServer else {
            onAccountChange(writing)
            return .kept
        }
        guard target == nil, pendingInsertedTarget == nil, audienceFits(homeAccount, isWritten: hasContentToPost) else {
            onAccountChange(writing)
            return .awaitingSwitch
        }
        moveToAnotherServer(nil)
        return .followed
    }

    /// ログアウトで外した返信先か引用元を探し終えたら呼ぶ。見つかった投稿を付け直し、見つからなければ外したままにして、投稿できるようにする。
    /// 探している間に返信先を付け直すか下書きを捨てていたら、もう探していないので何もしない。
    /// - Parameter found: 書いているアカウントのサーバーで見つけた投稿。見つからないか引用できなければnil。
    func resolvePendingRetarget(_ found: Status?) {
        guard let pending = pendingRetarget else { return }
        pendingRetarget = nil
        guard let found else { return }
        if pending.isReply {
            setReplyTarget(found)
        } else {
            setQuoteTarget(found)
        }
    }

    /// ユーザーのメニューの「メンション」で、本文に語を入れる前に、投稿するアカウントを`account`にする。入れてよければtrue。
    /// 同じアカウントのままなら替えないので、編集や再投稿の途中でも入れられる。送っている間はfalse。ほかのアカウントへ替えられるかは`switchAccount`の決まりに従う。
    public func prepareInsertion(as account: ComposeAccount<Thumbnail>?) -> Bool {
        guard !isPosting else { return false }
        guard account?.id != otherAccount?.id else {
            // 使う人がこのアカウントを選んだので、前に選んで待っていた切り替えはやめる。
            pendingAccountSwitch = nil
            return true
        }
        return switchAccount(to: account)
    }

    /// ほかのアカウントで書いていれば、今のアカウントに戻す。下書きを空にするときに呼ぶ。
    private func leaveOtherAccount() {
        enterAccount(nil)
    }

    /// 投稿するアカウントを`account`にする。編集や再投稿を始めるときと、下書きを空にするときに呼ぶ。
    /// どれも添付を捨てるので、`switchAccount`と違ってアップロードし直さない。
    private func enterAccount(_ account: ComposeAccount<Thumbnail>?) {
        pendingAccountSwitch = nil
        guard account?.id != otherAccount?.id else { return }
        otherAccount = account
        forgetServerDefaults()
        onAccountChange(account)
    }

    /// 前のアカウントのサーバーの上限と既定値を忘れ、読む前の値に戻す。新しいアカウントの値を`apply`で読むまで、既定より広い範囲で投稿させず、メディアを選ばせない。
    /// 読めなかったときも、前のサーバーの上限で本文の長さや添付の大きさを決めないため。
    private func forgetServerDefaults() {
        accountGeneration += 1
        hasResolvedDefaults = false
        hasLoadedConfiguration = false
        defaultVisibility = nil
        defaultLocalOnly = false
        hasLoadedDefaultLocalOnly = false
        applyLimits(.beforeLoading)
    }

    /// 新しいサーバーの上限で縮小し直してアップロードし直すまで待たせる。前のサーバーへのアップロードは止めずに、送る前と応答を受けたところで抜けさせる（`upload`）。
    /// 止めると、読み込んでいる途中のファイルや書き出している途中の動画を、止めた処理が消し、同じ読み込みや書き出し先を使う再送まで失敗するため。
    private func prepareReupload(_ id: DraftAttachment.ID) {
        descriptionTasks.removeValue(forKey: id)?.cancel()
        localMedia[id]?.failure = nil
        localMedia[id]?.descriptionFailure = nil
        localMedia[id]?.progress = 0
        setState(.uploading, of: id)
        awaitingReupload.insert(id)
    }

    /// 投稿するアカウントを替えたあと、新しいサーバーの上限を読んだら、待たせていた添付をアップロードし直す。読めなかったときも、読む前の上限のまま送る。
    /// 前のサーバーへの処理が抜けるのを待ってから、前の上限で作り直したファイルを捨てて、作り直す。
    private func startAwaitingReuploads() {
        let waiting = awaitingReupload
        awaitingReupload = []
        for attachment in attachments where waiting.contains(attachment.id) {
            let id = attachment.id
            let previous = uploadTasks[id]
            uploadTasks[id] = tasks.run(.action) { [weak self] in
                await previous?.value
                guard let self, !Task.isCancelled else { return }
                discardPreparedFile(of: id)
                await upload(id)
            }
        }
    }

    /// 前のサーバーの上限に合わせて作り直したファイルを捨てる。読み込んだファイルはそのまま使う。
    private func discardPreparedFile(of id: DraftAttachment.ID) {
        if let local = localMedia[id], let sending = local.sending, sending.url != local.file?.url {
            try? FileManager.default.removeItem(at: sending.url)
        }
        localMedia[id]?.sending = nil
        localMedia[id]?.sendingIsReencoded = false
        localMedia[id]?.reduction = nil
    }

    /// 編集には`Idempotency-Key`を付けないため、そのまま送る。同じ編集を再送しても、サーバーは変化がなければ編集として残さない。
    private func submission(of draft: StatusDraft) -> StatusDraft {
        guard draft.editing == nil, let lastSubmitted else { return draft }
        if lastSubmitted.text == draft.text, lastSubmitted.spoilerText == draft.spoilerText, lastSubmitted.sensitive == draft.sensitive,
           lastSubmitted.visibility == draft.visibility, lastSubmitted.destination == draft.destination, lastSubmitted.localOnly == draft.localOnly,
           lastSubmitted.mediaIDs == draft.mediaIDs, lastSubmitted.poll == draft.poll,
           lastSubmitted.scheduledAt == draft.scheduledAt, lastSubmitted.language == draft.language, lastSubmitted.quotePolicy == draft.quotePolicy {
            return lastSubmitted
        }
        return StatusDraft(text: draft.text, spoilerText: draft.spoilerText, hasSpoiler: draft.hasSpoiler, visibility: draft.visibility, destination: draft.destination, localOnly: draft.localOnly, inReplyToID: draft.inReplyToID, quotedStatusID: draft.quotedStatusID, attachments: draft.attachments, poll: draft.poll, scheduledAt: draft.scheduledAt, language: draft.language, quotePolicy: draft.quotePolicy)
    }

    /// 投稿し、成功したら下書きを空に戻す。失敗したら下書きを残し、同じ下書きで再送できるようにする。
    /// 予約の日時が今から5分より後でなければ送らずに知らせる。サーバーは過去の日時を断らずにすぐ投稿するため。
    /// 添付の準備が済んでいなければ、済むまで待ってから送る。待っている間に失敗したら送らずに知らせ、待つのをやめたら何もしない。
    /// 予約の日時は、選択したときと送る直前の両方で確かめる。待っている間に近づくことがあるため。
    public func submit() async {
        guard canPost, acceptsSchedule() else { return }
        UserAction.submitPost.record()
        isPosting = true
        let endBackgroundTime = backgroundTime("post status")
        defer {
            isPosting = false
            endBackgroundTime()
            if stopsRedraftingAfterSubmit {
                stopsRedraftingAfterSubmit = false
                reset()
            }
        }
        // 削除したあとに送れなかった再投稿では、元の投稿から外れたと分かっていない添付を、待ち直す。
        startReleasingRedraftMedia()
        guard await waitForMediaToPost(), acceptsSchedule(), !stopsRedraftingAfterSubmit else { return }
        // 削除して再投稿するときは、新しく足した添付の準備が済んでから元の投稿を削除し、元の投稿から外れた添付を付けて送る。
        // 準備に失敗して送れないまま、元の投稿だけが消えないようにするため。
        if let redraft, redraft.deletion != .done {
            guard await deleteRedraftedStatus(redraft.status.id), !stopsRedraftingAfterSubmit else { return }
            startReleasingRedraftMedia()
            guard await waitForMediaToPost(), acceptsSchedule() else { return }
        }
        let draft = submission(of: draftToSend)
        lastSubmitted = draft
        // 送っている間にウィンドウのアカウントを替えても、送り終えたときに知らせる先を、送ったアカウントに決めておく。
        let account = writingAccount
        do {
            let submitted = try await account.submit(draft)
            account.onSubmitted(submitted)
            let rewritten = rewritingSchedule?.id
            reset()
            onPosted()
            if let rewritten {
                account.onScheduleRewritten(rewritten)
            }
        } catch {
            // 編集は応答だけを失っても、代替テキストはサーバーに届いていることがある。元の値に戻して再送しても届くよう、送った添付に目印を付ける。
            let sentIDs = Set(draft.changedAttachedDescriptions.map(\.id))
            for index in attachments.indices where attachments[index].serverID.map(sentIDs.contains) ?? false {
                attachments[index].hasUnconfirmedDescription = true
            }
            postError = ErrorPresentation(error)
        }
    }

    /// 添付の準備が済むのを待ち、送れるならtrueを返す。失敗したらエラーを出し、待つのをやめたら何も出さない。
    private func waitForMediaToPost() async -> Bool {
        switch await waitForMedia() {
        case .ready:
            return true
        case .cancelled:
            logger.info("compose: stopped waiting for media")
            return false
        case .failed:
            logger.info("compose: media failed while waiting to post")
            let release = attachments.lazy.compactMap { [localMedia] attachment in
                attachment.isHeldByRedraftedStatus ? localMedia[attachment.id]?.failure : nil
            }.first
            postError = release.map { ErrorPresentation($0).leading(String(localized: "元の投稿を削除しましたが、投稿しませんでした。", bundle: .module)) }
                ?? ErrorPresentation(message: String(localized: "メディアを送信できなかったため、投稿しませんでした。", bundle: .module), code: nil)
            return false
        }
    }

    /// この端末の「削除」で自分の投稿を消せたときに呼ぶ。`ServerActions`に`ComposeModel`を渡していれば、そこから呼ばれる。
    /// 編集している投稿なら、編集をやめて空に戻す。送っている間は、再送できるよう下書きを残す。
    /// 削除して再投稿している元の投稿なら、添付も消え、新しい投稿に付けられないので、再投稿をやめる（`redraftedStatusWasDeleted(_:stopsRedrafting:accountID:)`）。
    /// - Parameters:
    ///   - accountID: 消えた投稿のアカウントの`ComposeAccount.id`。今のアカウントならnil。書いているアカウントと違えば、IDが同じでも別の投稿なので何もしない。
    ///   - willReset: 空に戻す直前に呼ぶ。開いているピッカーを閉じるなど、画面の側の片づけをする。
    public func statusWasDeleted(_ id: Status.ID, accountID: String? = nil, willReset: () -> Void = {}) {
        guard accountID == otherAccount?.id, editedStatus?.id == id || redraft?.status.id == id else { return }
        guard isPosting else {
            willReset()
            reset()
            return
        }
        redraftedStatusWasDeleted(id, stopsRedrafting: true, accountID: accountID)
    }

    /// 再投稿している元の投稿が、再投稿の外で削除されたと分かったときに呼ぶ（ストリーミングで知った、この端末の「削除」で消したなど）。
    /// 元の投稿はもうないので、やめる前に確かめ、送るときは削除せずに続ける。
    /// - Parameter stopsRedrafting: この端末の「削除」で消したならtrue。添付も消え、新しい投稿に付けられないので、再投稿をやめる。
    ///   送るのを待っている間なら、待つのをやめ、送るのをやめてから空に戻す。もう投稿を送り始めていれば、送り終えてから空に戻す。
    /// - Parameter accountID: 消えた投稿のアカウントの`ComposeAccount.id`。今のアカウントならnil。書いているアカウントと違えば、IDが同じでも別の投稿なので何もしない。
    public func redraftedStatusWasDeleted(_ id: Status.ID, stopsRedrafting: Bool, accountID: String? = nil) {
        guard accountID == otherAccount?.id, redraft?.status.id == id else { return }
        redraft?.deletion = .done
        guard stopsRedrafting else { return }
        guard isPosting else {
            reset()
            return
        }
        stopsRedraftingAfterSubmit = true
        cancelWaitingForMedia()
    }

    /// 削除が届かなかったと分かる失敗。サーバーが断った（5xxでない応答）か、ログアウトしたアカウントなので送らなかった。
    private static func deletionDidNotHappen(_ error: any Error) -> Bool {
        if let error = error as? MastodonAPIError { return error.statusCode < 500 }
        return error is RemovedAccount
    }

    /// 削除して再投稿する元の投稿を、添付を残して削除する。削除できたら（もう消えていたときを含む）trueを返す。
    /// サーバーが断ったら元の投稿は残っているので、再投稿を続けられる。応答を受け取れなかったら、届いたか分からないものとして、再送するときに削除から再送する。
    private func deleteRedraftedStatus(_ id: Status.ID) async -> Bool {
        logger.info("compose: deleting redrafted status")
        do {
            try await redraftService.deleteStatus(id)
        } catch let error as MastodonAPIError where error.statusCode == 404 {
            logger.info("compose: redrafted status already gone")
        } catch where Self.deletionDidNotHappen(error) {
            logger.error("compose: redrafted status delete refused: \(SciaLog.describe(error), privacy: .public)")
            postError = ErrorPresentation(error).leading(String(localized: "元の投稿を削除できなかったため、投稿しませんでした。", bundle: .module))
            return false
        } catch {
            // 5xxは、届いたか分からないものとして扱う。Mastodonは投稿を消してから応答を返すので、プロキシの502や504でも消えていることがあるため。
            logger.error("compose: redrafted status delete unknown: \(SciaLog.describe(error), privacy: .public)")
            // 待つ間にストリーミングで消えたと分かっていれば、それを残す。
            if redraft?.deletion != .done {
                redraft?.deletion = .uncertain
            }
            guard !(error is CancellationError) else { return false }
            postError = ErrorPresentation(error).leading(String(localized: "元の投稿を削除できたか分からないため、投稿しませんでした。もう一度投稿すると、元の投稿の削除からやり直します。", bundle: .module))
            return false
        }
        redraft?.deletion = .done
        writingAccount.onRedraftDeleted(id)
        return true
    }

    /// 元の投稿を削除したあと、まだ元の投稿に付いている添付が外れるのを待ち始める。外れたら、書き換えた代替テキストを送る。
    /// 削除する前と、もう待っている添付では何もしない。
    private func startReleasingRedraftMedia() {
        guard redraft?.deletion == .done else { return }
        for attachment in attachments where attachment.isHeldByRedraftedStatus && releaseTasks[attachment.id] == nil {
            guard let serverID = attachment.serverID else { continue }
            let id = attachment.id
            localMedia[id]?.failure = nil
            releaseTasks[id] = tasks.run(.action) { [weak self, redraftService] in
                do {
                    let released = try await redraftService.waitUntilReleased(serverID)
                    guard let self, !Task.isCancelled, let index = attachments.firstIndex(where: { $0.id == id }) else { return }
                    attachments[index].state = .uploaded(released)
                    attachments[index].isHeldByRedraftedStatus = false
                    releaseTasks[id] = nil
                    sendDescriptionIfNeeded(id)
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    logger.error("compose: redraft media not released: \(SciaLog.describe(error), privacy: .public)")
                    localMedia[id]?.failure = error
                    releaseTasks[id] = nil
                }
            }
        }
    }

    /// 予約していなければtrue。予約の日時が今から5分より後でなければ、知らせてfalseを返す。サーバーは過去の日時を断らずにすぐ投稿するため。
    private func acceptsSchedule() -> Bool {
        guard let scheduledAt, !ScheduledPosting.accepts(scheduledAt, now: now()) else { return true }
        logger.info("compose: schedule too soon")
        postError = ErrorPresentation(message: String(localized: "予約の日時は今から5分より後にしてください。", bundle: .module), code: nil)
        return false
    }

    /// 添付の準備を待つのをやめ、書ける状態に戻す。待っていなければ何もしない。サーバーに送り始めたあとは、取り消しても投稿されることがあるため。
    public func cancelWaitingForMedia() {
        guard isWaitingForMedia else { return }
        resumeMediaWait(.cancelled)
    }

    /// 添付の準備が済むか、失敗するか、待つのをやめるまで待つ。セッションを閉じて止められたときも、やめたものとする。
    private func waitForMedia() async -> MediaWaitOutcome {
        if let outcome = mediaWaitOutcome { return outcome }
        logger.info("compose: waiting for media before posting")
        isWaitingForMedia = true
        defer { isWaitingForMedia = false }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { mediaWait = $0 }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resumeMediaWait(.cancelled) }
        }
    }

    /// 待つのを終えられる状態なら、その結果。まだ済んでいない添付があればnil。
    private var mediaWaitOutcome: MediaWaitOutcome? {
        let failed = attachments.contains { attachment in
            let status = attachmentStatus(of: attachment.id)
            return status == .failed || status == .descriptionFailed
        }
        if failed { return .failed }
        return areAttachmentsPrepared ? .ready : nil
    }

    /// 送る前に済ませる添付の準備が済んでいる。削除して再投稿する元の投稿に付いている添付は、元の投稿を削除するまでは済んだものとし、
    /// 削除したあとは、元の投稿から外れて、書き換えた代替テキストを送るまで待つ。
    private var areAttachmentsPrepared: Bool {
        descriptionTasks.isEmpty && attachments.allSatisfy { attachment in
            attachment.isHeldByRedraftedStatus ? redraft?.deletion != .done : attachment.isReady
        }
    }

    /// 添付の状態が変わるたびに呼び、待っている投稿を終えられるなら続ける。
    private func settleMediaWait() {
        guard mediaWait != nil, let outcome = mediaWaitOutcome else { return }
        resumeMediaWait(outcome)
    }

    private func resumeMediaWait(_ outcome: MediaWaitOutcome) {
        guard let mediaWait else { return }
        self.mediaWait = nil
        mediaWait.resume(returning: outcome)
    }
}

/// 投稿ボタンを選択したあとに、添付の準備を待った結果。
private enum MediaWaitOutcome {
    /// 全部済んだので送る。
    case ready
    /// 失敗した添付があるので送らない。
    case failed
    /// 待つのをやめた。
    case cancelled
}

// MARK: - メディアの添付

/// 添付したメディア1つの、端末の側だけで持つもの。
public struct LocalMedia<Thumbnail> {
    /// ピッカーの`assetIdentifier`。開き直したときに前の選択として渡す。ペーストしたものはピッカーで選んでいないのでnil。
    public let assetIdentifier: String?
    /// 読み込みを再送するときに使う。前に選んだメディアはピッカーから再読み込みできないため、選んだときのものを持っておく。
    /// 引数のMIMEタイプの形式を避けて読み込む。
    public let load: @MainActor (_ avoiding: Set<String>) async throws -> LocalMediaFile
    /// 添付から外したときに呼ぶ。ペーストしたものは足す前から読み込んでいて、`file`に入る前に外すとファイルが残るため、それを消す。
    public var discardLoading: @MainActor () -> Void = {}
    /// 読み込んだファイル。読み込む前と、読み込みに失敗したときはnil。
    public var file: LocalMediaFile?
    public var thumbnail: Thumbnail?
    /// 失敗の理由。`DraftAttachment.State.failed`は理由を持たないため、ここに持つ。
    public var failure: (any Error)?
    /// 代替テキストを送れなかった理由。送れないと`needsDescriptionUpdate`のまま止まるため、再送する操作と表示に使う。
    public var descriptionFailure: (any Error)?
    /// 送信中の進捗。0から1。
    public var progress: Double = 0
    /// 端末での書き出し中と書き出し後の進捗。0から1。書き出さないならnil。
    public var exportProgress: Double?
    /// 送るファイル。縮小するために作り直したら、そのファイル。作り直さないなら読み込んだファイル。決める前はnil。
    public var sending: LocalMediaFile?
    /// サーバーの上限のために縮小したときの前と後。
    public var reduction: MediaReduction?
    /// 送るファイルを、縮小するために作り直した。位置情報だけを除いて作り直したときは、元と同じ中身なのでfalse。切り抜いたときはtrue。
    public var sendingIsReencoded = false
    /// 送る前に切り抜く範囲。`file`は元のまま残し、送るファイルを作るときに当てる。切り抜かないならnil。
    public var crop: ImageCrop?
    /// 切り抜く範囲を変えた回数。切り抜いたファイルの名前に入れる。
    public var cropCount = 0
    /// 動画に音声がある。読み込んで調べる前と、動画でないときはnil。
    public var hasAudio: Bool?
    /// 動画の音声を除いて、GIFとして送る。Mastodonは音声のない動画をGIF（`gifv`）として扱うため。
    public var removesAudio = false
    /// GIFとして送るかを切り替えた回数。作り直したファイルの名前に入れる。
    /// 止めた前のアップロードがまだ書いていることがあり、同じ名前だと切り替えるたびに書き合うため。
    public var audioSwitchCount = 0

    public init(
        assetIdentifier: String?,
        load: @escaping @MainActor (_ avoiding: Set<String>) async throws -> LocalMediaFile,
        discardLoading: @escaping @MainActor () -> Void = {},
        file: LocalMediaFile? = nil,
        thumbnail: Thumbnail? = nil
    ) {
        self.assetIdentifier = assetIdentifier
        self.load = load
        self.discardLoading = discardLoading
        self.file = file
        self.thumbnail = thumbnail
    }

    /// GIFとして送るかと、切り替えた回数。
    public var audioChoice: AudioChoice {
        AudioChoice(removesAudio: removesAudio, switchCount: audioSwitchCount)
    }

    /// 投稿欄とビューアで見せる種類。GIFとして送る動画はGIFにする。読み込む前はnil。
    public var displayKind: MediaAttachment.Kind? {
        removesAudio ? .gifv : file?.kind
    }
}

/// 動画をGIFとして送るか（音声を除くか）と、切り替えた回数。切り替えた回数は、作り直したファイルの名前に入れる。
public struct AudioChoice {
    public var removesAudio = false
    public var switchCount = 0
}

/// 添付1つの、投稿欄とビューアで見せる状態。
public enum ComposeAttachmentStatus: Equatable {
    /// 送るために、端末で動画を書き出している。
    case exporting
    /// ファイルを読み込んで送っている。
    case uploading
    /// サーバーでの変換を待っている。
    case processing
    /// 投稿に付けられる。
    case ready
    /// 書いた代替テキストを送っている。
    case sendingDescription
    /// アップロードに失敗した。
    case failed
    /// 代替テキストを送れなかった。
    case descriptionFailed
}

/// 送信前に縮小するサイズ（設定）と、再エンコード時の調整値（チューニング）。
public struct MediaPreparationSettings: Sendable {
    public var imageSize: ImageUploadSize
    public var videoSize: VideoUploadSize
    public var imageQuality: Double
    public var videoQuality: VideoPlan.Quality
    /// 書き出してから送信するとき、進捗の円のうち書き出しに割り振る割合。
    public var exportProgressShare: Double

    public init(imageSize: ImageUploadSize, videoSize: VideoUploadSize, imageQuality: Double, videoQuality: VideoPlan.Quality, exportProgressShare: Double) {
        self.imageSize = imageSize
        self.videoSize = videoSize
        self.imageQuality = imageQuality
        self.videoQuality = videoQuality
        self.exportProgressShare = exportProgressShare
    }

    /// 設定の送信前縮小設定と、チューニングの値から作る。
    @MainActor
    public init(settings: AppSettings, tuning: TuningStore) {
        self.init(
            imageSize: settings.imageUploadSize,
            videoSize: settings.videoUploadSize,
            imageQuality: tuning.value(of: TuningCatalog.mediaImageQuality),
            videoQuality: TuningCatalog.videoQuality(in: tuning),
            exportProgressShare: tuning.value(of: TuningCatalog.mediaExportProgressShare)
        )
    }

    /// 設定では縮小しない。サーバーの上限を超えるものだけを縮小する。メディアを添付しない画面とテストで使う。
    public static let keepsOriginal = MediaPreparationSettings(
        imageSize: .original,
        videoSize: .original,
        imageQuality: TuningCatalog.mediaImageQuality.defaultValue,
        videoQuality: VideoPlan.Quality(bitRate1080p: 8_000_000, minimumBitRate1080p: 1_000_000, sizeLimitMargin: 0.95, audioBitRate: 128_000),
        exportProgressShare: TuningCatalog.mediaExportProgressShare.defaultValue
    )
}

/// 投稿欄がメディアのアップロードに使うもの。
public struct ComposeMediaService<Thumbnail> {
    public var upload: (MediaUpload) async throws -> MediaAttachment
    public var waitUntilProcessed: (String) async throws -> MediaAttachment
    /// サーバーのIDと代替テキストを受け取り、`PUT /api/v1/media/:id`で送る。
    public var updateDescription: (String, String) async throws -> MediaAttachment
    public var makeThumbnail: (LocalMediaFile) async -> Thumbnail?
    /// 接続しているサーバーの現在のバージョンが処理できないと分かっている、画像形式のMIMEタイプ。
    public var unprocessableImageTypes: @MainActor () -> Set<String>
    /// 画像の形式を、接続しているサーバーの現在のバージョンでは処理できないと記録する。
    public var recordUnprocessableImageType: @MainActor (String) -> Void
    public var preparation: @MainActor () -> MediaPreparationSettings

    public init(
        upload: @escaping (MediaUpload) async throws -> MediaAttachment,
        waitUntilProcessed: @escaping (String) async throws -> MediaAttachment,
        updateDescription: @escaping (String, String) async throws -> MediaAttachment,
        makeThumbnail: @escaping (LocalMediaFile) async -> Thumbnail?,
        unprocessableImageTypes: @escaping @MainActor () -> Set<String>,
        recordUnprocessableImageType: @escaping @MainActor (String) -> Void,
        preparation: @escaping @MainActor () -> MediaPreparationSettings
    ) {
        self.upload = upload
        self.waitUntilProcessed = waitUntilProcessed
        self.updateDescription = updateDescription
        self.makeThumbnail = makeThumbnail
        self.unprocessableImageTypes = unprocessableImageTypes
        self.recordUnprocessableImageType = recordUnprocessableImageType
        self.preparation = preparation
    }

    /// `client`で送信するサービスを組む。
    /// - Parameters:
    ///   - formats: 処理できなかった画像の形式を、サーバーのバージョンごとに記録する先。今のアカウントなら`AccountSession.composeMediaService`が渡す。
    ///     nilなら記録せず、処理できなかったときにJPEGで再送するのを、送るたびに行う。
    ///   - serverVersion: 接続しているサーバーのバージョン。読めていなければnilを返し、バージョンの分からないサーバーとして記録する。
    public init(
        client: MastodonClient,
        settings: AppSettings,
        tuning: TuningStore,
        formats: UnprocessableMediaFormats? = nil,
        serverVersion: @escaping @MainActor () -> String? = { nil },
        makeThumbnail: @escaping (LocalMediaFile) async -> Thumbnail?
    ) {
        self.init(
            upload: { try await client.uploadMedia($0) },
            waitUntilProcessed: { try await client.waitUntilProcessed($0) },
            updateDescription: { try await client.updateMediaDescription($0, description: $1) },
            makeThumbnail: makeThumbnail,
            unprocessableImageTypes: { formats?.mimeTypes(serverVersion: serverVersion()) ?? [] },
            recordUnprocessableImageType: { formats?.record($0, serverVersion: serverVersion()) },
            preparation: { MediaPreparationSettings(settings: settings, tuning: tuning) }
        )
    }

    /// メディアを添付しない画面とテストで使う。
    public static var unavailable: ComposeMediaService<Thumbnail> {
        ComposeMediaService(
            upload: { _ in throw CancellationError() },
            waitUntilProcessed: { _ in throw CancellationError() },
            updateDescription: { _, _ in throw CancellationError() },
            makeThumbnail: { _ in nil },
            unprocessableImageTypes: { [] },
            recordUnprocessableImageType: { _ in },
            preparation: { .keepsOriginal }
        )
    }
}

extension ComposeModel {
    /// ピッカーに前の選択として渡すID。添付の並び順。
    public var attachedAssetIdentifiers: [String] {
        attachments.compactMap { localMedia[$0.id]?.assetIdentifier }
    }

    /// ピッカーで選べる枚数。編集している投稿に付いている添付とペーストした添付は、ピッカーの選択に入らないため、その分を除く。
    public var pickerSelectionLimit: Int {
        max(maxMediaAttachments - attachments.filter { localMedia[$0.id]?.assetIdentifier == nil }.count, 0)
    }

    /// ピッカーの今の選択を取り込む。外されたものは添付から外し、足されたものは後ろに足してアップロードを始める。
    /// 投稿を待つ間も取り込む。ピッカーは選択が変わったことを保持するので、捨てると投稿に失敗した後の下書きとピッカーの選択が食い違う。
    /// 送っている下書きは送る前にコピーしてあるので、ここで変えても影響しない。
    /// 添付の準備を待っている間に選択が変わったら、待つのをやめる。待ったあとに作る下書きが、選択した時点と違う添付になるため。
    /// 選択したときにシートは閉じるが、閉じ終わる前に選び直しが届くことがある。
    public func applyPickerSelection(_ selection: [PickedMedia]) {
        let changes = pickerSelection.changes(current: attachedAssetIdentifiers, selected: selection.map(\.assetIdentifier))
        if isWaitingForMedia, !changes.removed.isEmpty || !changes.added.isEmpty {
            logger.info("compose: picker selection changed while waiting for media")
            resumeMediaWait(.cancelled)
        }
        edit {
            let removed = Set(changes.removed)
            for attachment in attachments where localMedia[attachment.id]?.assetIdentifier.map(removed.contains) ?? false {
                discardAttachment(attachment.id)
            }
            let added = Set(changes.added)
            // Mastodonのweb UIと同じく、既定で閲覧注意にする人は、最初の添付を足したときに注意書きの欄を開く。開いた欄で閲覧注意が付いたと分かる。
            if attachments.isEmpty, defaultSensitive, selection.contains(where: { added.contains($0.assetIdentifier) }) {
                showsSpoiler = true
            }
            for picked in selection where added.contains(picked.assetIdentifier) {
                let attachment = DraftAttachment()
                attachments.append(attachment)
                localMedia[attachment.id] = LocalMedia(assetIdentifier: picked.assetIdentifier, load: picked.load)
                startUpload(attachment.id)
            }
        }
    }

    /// ペーストしたメディアを後ろに足し、アップロードを始める。上限を超えた分は足さずに知らせる。
    /// 入る分だけ足すのは、全部を断るより、入りきらない分を選び直すほうが手間が少ないため。
    /// - Returns: 足した件数。
    @discardableResult
    public func addPastedMedia(_ pasted: [PastedMedia]) -> Int {
        let room = max(maxMediaAttachments - attachments.count, 0)
        let added = pasted.prefix(room)
        if attachments.isEmpty, defaultSensitive, !added.isEmpty {
            showsSpoiler = true
        }
        for media in added {
            let load = media.load
            let attachment = DraftAttachment()
            attachments.append(attachment)
            var local = LocalMedia<Thumbnail>(assetIdentifier: nil) { _ in try await load() }
            local.discardLoading = media.discard
            localMedia[attachment.id] = local
            startUpload(attachment.id)
        }
        let skipped = pasted.dropFirst(room)
        guard !skipped.isEmpty else { return added.count }
        for media in skipped {
            media.discard()
        }
        logger.info("pasted media skipped over the limit (added=\(added.count) skipped=\(skipped.count))")
        onPastedMediaSkipped(skipped.map(\.kind))
        return added.count
    }

    public func mediaPickerDidClose() {
        pickerSelection.pickerDidClose()
    }

    /// 投稿欄から添付を外す。ピッカーを開いていれば、ピッカーがまだ選んだままの選択を送ってきても足し直さない。
    /// 編集している投稿に付いている添付とペーストした添付は、ピッカーで選んだものではないため、そのまま外す。
    /// 送っている間と、準備を待っている間は外さない。送る中身は選択した時点で決めるため。
    public func removeAttachment(_ id: DraftAttachment.ID, pickerIsOpen: Bool) {
        guard !isPosting, attachments.contains(where: { $0.id == id }) else { return }
        if let assetIdentifier = localMedia[id]?.assetIdentifier {
            pickerSelection.didRemoveInDraft(assetIdentifier, pickerIsOpen: pickerIsOpen)
        }
        edit { discardAttachment(id) }
    }

    /// 失敗した添付を再送する。サーバーが受け付けたあと、変換を待つ間の問い合わせが失敗したのなら、ファイルを再送せずに、サーバーに残っている同じIDで待ち直す。
    /// サーバーが変換に失敗したのなら、待ち直しても終わらないので、ファイルを再送する。
    /// 代替テキストだけを送れなかったなら、代替テキストだけを再送する。
    public func retryAttachment(_ id: DraftAttachment.ID) {
        guard let attachment = attachments.first(where: { $0.id == id }) else { return }
        // 削除した元の投稿から外れるのを待ちきれなかった添付は、待ち直す。
        if attachment.isHeldByRedraftedStatus {
            startReleasingRedraftMedia()
            return
        }
        switch attachment.state {
        case .failed(let serverID):
            if let serverID, !failedInProcessing(id) {
                startAwaitingProcessing(id, serverID: serverID)
            } else {
                startUpload(id)
            }
        case .uploaded:
            localMedia[id]?.descriptionFailure = nil
            sendDescriptionIfNeeded(id)
        case .uploading, .processing:
            return
        }
    }

    /// 動画をGIFとして送るか（音声を除くか）を切り替え、再送する。送り終えていても、サーバーの添付は使わずに再送する。
    /// 音声のない動画は、もとからGIFとして扱われるので切り替えない。
    public func setRemovesAudio(_ removesAudio: Bool, of id: DraftAttachment.ID) {
        guard !isPosting, let local = localMedia[id], local.hasAudio == true, local.removesAudio != removesAudio else { return }
        logger.info("attachment removesAudio=\(removesAudio, privacy: .public)")
        localMedia[id]?.removesAudio = removesAudio
        localMedia[id]?.audioSwitchCount += 1
        uploadTasks.removeValue(forKey: id)?.cancel()
        descriptionTasks.removeValue(forKey: id)?.cancel()
        // 作り直したファイルは、読み込んだファイルと同じディレクトリにあるので、添付を外せば一緒に消える。ここでは消さない。
        // 止めたアップロードが、まだ読んでいることがあるため。
        localMedia[id]?.sending = nil
        localMedia[id]?.reduction = nil
        localMedia[id]?.sendingIsReencoded = false
        localMedia[id]?.exportProgress = nil
        localMedia[id]?.progress = 0
        localMedia[id]?.failure = nil
        localMedia[id]?.descriptionFailure = nil
        setState(.uploading, of: id)
        startUpload(id)
    }

    /// 代替テキストを書き換える。アップロードが済んでいればすぐ送り、済む前ならアップロードと一緒に（間に合わなければ済んでから）送る。
    public func setDescription(_ description: String, of id: DraftAttachment.ID) {
        guard !isPosting, let index = attachments.firstIndex(where: { $0.id == id }), attachments[index].description != description else { return }
        attachments[index].description = description
        localMedia[id]?.descriptionFailure = nil
        sendDescriptionIfNeeded(id)
    }

    /// 切り抜ける添付。読み込み終えた画像で、編集している投稿にもう付いていないもの。GIFは動きを保ったまま切り抜けないので除く。
    /// 送っている間と、準備を待っている間は切り抜かない。
    public func canCrop(_ id: DraftAttachment.ID) -> Bool {
        guard !isPosting, let attachment = attachments.first(where: { $0.id == id }), !attachment.isAttachedToStatus,
              let file = localMedia[id]?.file
        else { return false }
        return file.kind == .image && file.mimeType != "image/gif"
    }

    /// 切り抜く範囲を変え、アップロードし直す。Mastodonには、アップロード済みのメディアのファイルを差し替えるAPIがないため。
    /// 前のアップロードと代替テキストの送信は止め、前のメディアはどの投稿にも付かないまま残す。代替テキストはアップロードし直すときに一緒に送る。
    /// - Parameters:
    ///   - crop: 切り抜く範囲。切り抜かずに元のまま送るならnil。
    ///   - preview: 切り抜いた画像。送るファイルを作り終えるまで、投稿欄のサムネイルとビューアに出す。
    public func setCrop(_ crop: ImageCrop?, preview: Thumbnail?, of id: DraftAttachment.ID) {
        guard canCrop(id), let local = localMedia[id], let file = local.file, let size = ImageReencoder.size(of: file.url),
              !ImageCrop.selectsSamePixels(local.crop, crop, in: size)
        else { return }
        // 全体を残す範囲は、切り抜かないのと同じなので、元のまま送る。
        let crop = crop.flatMap { $0.isIdentity(in: size) ? nil : $0 }
        logger.info("attachment crop changed turns=\(crop?.quarterTurns ?? 0, privacy: .public) rect=\(String(describing: crop?.rect), privacy: .public)")
        uploadTasks.removeValue(forKey: id)?.cancel()
        thumbnailTasks.removeValue(forKey: id)?.cancel()
        descriptionTasks.removeValue(forKey: id)?.cancel()
        // `setRemovesAudio`と同じ理由で、作り直したファイルはここでは消さない。
        localMedia[id]?.crop = crop
        localMedia[id]?.cropCount += 1
        localMedia[id]?.sending = nil
        localMedia[id]?.reduction = nil
        localMedia[id]?.sendingIsReencoded = false
        localMedia[id]?.failure = nil
        localMedia[id]?.descriptionFailure = nil
        localMedia[id]?.progress = 0
        localMedia[id]?.exportProgress = nil
        if let preview {
            localMedia[id]?.thumbnail = preview
        }
        setState(.uploading, of: id)
        startUpload(id)
    }

    /// 添付を`index`の位置へ移す。投稿の`media_ids[]`はこの順になる。
    public func moveAttachment(_ id: DraftAttachment.ID, to index: Int) {
        guard !isPosting, let from = attachments.firstIndex(where: { $0.id == id }) else { return }
        let attachment = attachments.remove(at: from)
        attachments.insert(attachment, at: min(max(index, 0), attachments.count))
    }

    /// 書き出しと送信の進捗を1つにまとめた値。0から1。どちらもしていなければnil。
    /// 書き出すときは、円の前半を書き出し、後半を送信に割り振る。段階ごとに円を出し直すと、満ちた円がまた0から始まって見えるため。
    public func attachmentProgress(of id: DraftAttachment.ID) -> Double? {
        guard let status = attachmentStatus(of: id), status == .exporting || status == .uploading, let local = localMedia[id] else { return nil }
        guard let export = local.exportProgress else { return local.progress }
        let share = media.preparation().exportProgressShare
        return share * export + (1 - share) * (status == .exporting ? 0 : local.progress)
    }

    /// 投稿欄とビューアで見せる状態。
    public func attachmentStatus(of id: DraftAttachment.ID) -> ComposeAttachmentStatus? {
        guard let attachment = attachments.first(where: { $0.id == id }) else { return nil }
        switch attachment.state {
        case .uploading:
            if let export = localMedia[id]?.exportProgress, export < 1, localMedia[id]?.sending == nil { return .exporting }
            return .uploading
        case .processing: return .processing
        case .failed: return .failed
        case .uploaded:
            if attachment.isHeldByRedraftedStatus {
                if releaseTasks[id] != nil { return .processing }
                return localMedia[id]?.failure == nil ? .ready : .failed
            }
            if descriptionTasks[id] != nil { return .sendingDescription }
            guard attachment.needsDescriptionUpdate else { return .ready }
            return localMedia[id]?.descriptionFailure == nil ? .sendingDescription : .descriptionFailed
        }
    }

    private func discardAttachment(_ id: DraftAttachment.ID) {
        uploadTasks.removeValue(forKey: id)?.cancel()
        releaseTasks.removeValue(forKey: id)?.cancel()
        thumbnailTasks.removeValue(forKey: id)?.cancel()
        descriptionTasks.removeValue(forKey: id)?.cancel()
        if let local = localMedia.removeValue(forKey: id) {
            local.file?.remove()
            local.discardLoading()
            // 作り直したファイルは、読み込んだファイルと同じディレクトリに置くので、上で一緒に消える。
            if let sending = local.sending, sending.url.deletingLastPathComponent() != local.file?.url.deletingLastPathComponent() {
                sending.remove()
            }
        }
        attachments.removeAll { $0.id == id }
    }

    public func removeAllAttachments() {
        for attachment in attachments {
            discardAttachment(attachment.id)
        }
        pickerSelection = MediaPickerSelection()
    }

    private func setState(_ state: DraftAttachment.State, of id: DraftAttachment.ID) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        attachments[index].state = state
    }

    private func startUpload(_ id: DraftAttachment.ID) {
        uploadTasks[id]?.cancel()
        uploadTasks[id] = tasks.run(.action) { [weak self] in await self?.upload(id) }
    }

    /// サーバーが変換そのものに失敗したか。
    private func failedInProcessing(_ id: DraftAttachment.ID) -> Bool {
        if case .processingFailed? = localMedia[id]?.failure as? MediaUploadError { true } else { false }
    }

    private func startAwaitingProcessing(_ id: DraftAttachment.ID, serverID: String) {
        uploadTasks[id]?.cancel()
        uploadTasks[id] = tasks.run(.action) { [weak self] in await self?.awaitProcessing(id, serverID: serverID) }
    }

    /// サーバーが受け付けた添付の変換を、同じIDで待ち直す。サーバーにもうなければ（404）、ファイルを再送する。
    private func awaitProcessing(_ id: DraftAttachment.ID, serverID: String) async {
        guard localMedia[id] != nil, attachments.contains(where: { $0.id == id }) else { return }
        let endBackgroundTime = backgroundTime("await attachment processing")
        defer { endBackgroundTime() }
        let generation = accountGeneration
        localMedia[id]?.failure = nil
        localMedia[id]?.descriptionFailure = nil
        setState(.processing(serverID: serverID), of: id)
        do {
            let processed = try await media.waitUntilProcessed(serverID)
            try Task.checkCancellation()
            guard generation == accountGeneration else { return }
            setState(.uploaded(processed), of: id)
            sendDescriptionIfNeeded(id)
        } catch let error as MastodonAPIError where error.statusCode == 404 {
            guard !Task.isCancelled, generation == accountGeneration else { return }
            await upload(id)
        } catch {
            guard !Task.isCancelled, localMedia[id] != nil, generation == accountGeneration else { return }
            logger.info("attachment processing wait failed error=\(SciaLog.describe(error), privacy: .public)")
            localMedia[id]?.failure = error
            setState(.failed(serverID: serverID), of: id)
        }
    }

    /// ファイルを読み込み、アップロードし、サーバーでの変換が済むまで待つ。途中で添付から外されたら、何も書き戻さない。
    private func upload(_ id: DraftAttachment.ID) async {
        guard let local = localMedia[id], attachments.contains(where: { $0.id == id }) else { return }
        let endBackgroundTime = backgroundTime("upload attachment")
        defer { endBackgroundTime() }
        // 投稿するアカウントを替えたら、送る前と応答を受けたところで抜ける。再送は`startAwaitingReuploads`が、この処理が抜けるのを待って始める。
        let generation = accountGeneration
        let isStale = { [unowned self] in generation != accountGeneration }
        localMedia[id]?.failure = nil
        localMedia[id]?.descriptionFailure = nil
        var sentDescription: String?
        do {
            let processed: MediaAttachment
            setState(.uploading, of: id)
            let file = try await loadFile(id, local: local)
            // GIFとして送るかは、始めた時点の値で決める。待っている間に切り替わると、止めたこの処理が新しい処理と同じファイルに書くため。
            let sending = try await prepare(file, of: id, audio: local.audioChoice)
            guard !isStale() else { return }
            let accepted: MediaAttachment
            do {
                accepted = try await send(sending, of: id, sentDescription: &sentDescription)
            } catch let error where UnprocessableMediaFormats.shouldReplaceWithJPEG(mimeType: sending.mimeType, error: error) {
                // 切り抜き直して止めたアップロードには、止める前に届いたエラーがそのまま返る。再送すると元のファイルを消すので、先に止まったかを確かめる。
                try Task.checkCancellation()
                // 対応形式として返しているのに処理できないサーバーがある。
                // 同じ写真のJPEGで1回だけ再送し、このサーバーのこのバージョンではその形式を送らないと記録する。
                logger.info("attachment format unprocessable, resending as jpeg mime=\(sending.mimeType, privacy: .public) reencoded=\(sending != file, privacy: .public)")
                media.recordUnprocessableImageType(sending.mimeType)
                let replacement: LocalMediaFile
                if localMedia[id]?.sendingIsReencoded == true {
                    // 縮小するために作り直したファイルなら、元から作り直す。JPEGに決めて作り直す。
                    try? FileManager.default.removeItem(at: sending.url)
                    localMedia[id]?.sending = nil
                    replacement = try await prepare(file, of: id, forcingJPEG: true)
                } else if local.assetIdentifier == nil {
                    // ペーストしたものは、クリップボードの中身が変わっているかもしれず再読み込みできないので、読み込んだファイルからJPEGを作る。
                    // 位置情報だけを除いて書き直したファイルは、作り直すファイルと同じ場所を使うので、先に消す。
                    if sending != file {
                        try? FileManager.default.removeItem(at: sending.url)
                    }
                    localMedia[id]?.sending = nil
                    replacement = try await prepare(file, of: id, forcingJPEG: true)
                } else {
                    // 元のまま、または位置情報だけを除いて送ったファイルなら、ピッカーから同じ写真のJPEGを受け取り直す。
                    replacement = try await prepare(try await reloadFile(id, local: local, avoiding: file), of: id, forcingJPEG: true)
                }
                accepted = try await send(replacement, of: id, sentDescription: &sentDescription)
            }
            try Task.checkCancellation()
            guard !isStale() else { return }
            if accepted.url == nil {
                setState(.processing(serverID: accepted.id), of: id)
                processed = try await media.waitUntilProcessed(accepted.id)
            } else {
                processed = accepted
            }
            try Task.checkCancellation()
            guard !isStale() else { return }
            setState(.uploaded(processed), of: id)
            if let sentDescription {
                acceptServerDescription(of: id, sent: sentDescription, returned: processed)
            }
            sendDescriptionIfNeeded(id)
        } catch {
            guard !Task.isCancelled, localMedia[id] != nil, !isStale() else { return }
            logger.info("attachment upload failed error=\(SciaLog.describe(error), privacy: .public)")
            localMedia[id]?.failure = error
            setState(.failed(serverID: attachments.first { $0.id == id }?.serverID), of: id)
        }
    }

    /// ファイルを送る。読み込む間に書いた代替テキストも一緒に送れるよう、送る直前の値を読み、送った値を`sentDescription`に入れる。
    private func send(_ file: LocalMediaFile, of id: DraftAttachment.ID, sentDescription: inout String?) async throws -> MediaAttachment {
        let description = attachments.first { $0.id == id }?.description ?? ""
        sentDescription = description
        localMedia[id]?.progress = 0
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in self?.setProgress(fraction, of: id) }
        }
        let upload = try await file.upload(description: description)
        return try await UploadProgress.$report.withValue(report) {
            try await media.upload(upload)
        }
    }

    /// 送った割合を進捗にする。URLSessionは細かく知らせてくるので、表示の変わらない差では再描画しない。
    /// コールバックはメインスレッドへ順に回すとは限らないので、戻る向きには動かさない。
    private func setProgress(_ fraction: Double, of id: DraftAttachment.ID) {
        guard let current = localMedia[id]?.progress, fraction - current >= 0.01 || (fraction >= 1 && current < 1) else { return }
        localMedia[id]?.progress = fraction
    }

    /// 送るファイルを決める。設定で選んだ大きさとサーバーの上限に収まれば、読み込んだファイルのまま送る。位置情報があれば、それだけを除いたファイルにする。
    /// 収まらなければ作り直し、サーバーの上限のために設定より小さくしたら知らせる。再送するときは、前に決めたファイルを使う。
    /// - Parameter forcingJPEG: JPEGで再送するので、縮小して作り直すときもHEICなどにしない。記録したのは処理できなかった形式（HEIFなど）だけで、
    ///   HEICは記録していないことがあり、同じサーバーがHEICも処理できないことが多いため。
    /// - Parameter audio: 動画をGIFとして送るかと、切り替えた回数。
    private func prepare(_ file: LocalMediaFile, of id: DraftAttachment.ID, audio: AudioChoice = AudioChoice(), forcingJPEG: Bool = false) async throws -> LocalMediaFile {
        if let sending = localMedia[id]?.sending { return sending }
        let settings = media.preparation()
        let byteCount = ImageReencoder.byteCount(of: file.url)
        let prepared: PreparedMedia?
        var reencoded = false
        switch file.kind {
        case .image:
            guard let originalSize = ImageReencoder.size(of: file.url) else { throw MediaReencodingError.imageFailed }
            let crop = localMedia[id]?.crop
            // 切り抜くなら、切り抜いた大きさに設定とサーバーの上限を当てはめ、縮小と1回で作り直す。
            let size = crop?.outputSize(of: originalSize) ?? originalSize
            let plan = try ImagePlan.make(
                size: size, byteCount: byteCount, mimeType: file.mimeType, setting: settings.imageSize, limits: mediaLimits,
                supportedMIMETypes: supportedMediaTypes,
                unprocessableMIMETypes: media.unprocessableImageTypes().union(forcingJPEG ? UnprocessableMediaFormats.replaceableMIMETypes : []),
                hasAlpha: ImageReencoder.hasAlpha(file.url),
                cropping: crop != nil
            )
            reencoded = plan != nil
            prepared = if let plan {
                try await ImageReencoder.reencode(
                    file.url, plan: plan, crop: crop, originalSize: size, sizeLimit: mediaLimits.imageSizeLimit, quality: settings.imageQuality,
                    destination: Self.preparedURL(for: file, cropCount: crop != nil ? localMedia[id]?.cropCount : nil)
                )
            } else {
                try await LocationRemover.removingLocation(fromImage: file.url, destination: Self.preparedURL(for: file))
                    .map { PreparedMedia(url: $0, mimeType: file.mimeType, size: size, reduction: nil) }
            }
        case .video:
            (prepared, reencoded) = try await prepareVideo(file, of: id, audio: audio, byteCount: byteCount, settings: settings)
        case .gifv, .audio, .unknown:
            prepared = nil
        }
        try Task.checkCancellation()
        guard localMedia[id] != nil else {
            if let prepared { try? FileManager.default.removeItem(at: prepared.url) }
            throw CancellationError()
        }
        let sending = prepared.map { LocalMediaFile(url: $0.url, mimeType: $0.mimeType, kind: file.kind) } ?? file
        localMedia[id]?.sending = sending
        localMedia[id]?.reduction = prepared?.reduction
        localMedia[id]?.sendingIsReencoded = reencoded
        if let prepared {
            logger.info("attachment prepared kind=\(String(describing: file.kind), privacy: .public) mime=\(prepared.mimeType, privacy: .public) size=\(prepared.size.description, privacy: .public) reducedByServer=\(prepared.reduction != nil, privacy: .public)")
        }
        if prepared?.reduction != nil {
            onMediaReduced(file.kind)
        }
        return sending
    }

    /// 動画を、設定で選んだ大きさとサーバーの上限に収まるよう書き出す。収まっていれば、位置情報があるときだけ除いて書き直す。どちらもしなければnil。
    /// - Returns: 書き出したか書き直したファイルと、縮小するために書き出したか。
    private func prepareVideo(
        _ file: LocalMediaFile,
        of id: DraftAttachment.ID,
        audio: AudioChoice,
        byteCount: Int,
        settings: MediaPreparationSettings
    ) async throws -> (PreparedMedia?, reencoded: Bool) {
        guard let info = await VideoReencoder.info(of: file.url) else { throw MediaReencodingError.videoFailed }
        localMedia[id]?.hasAudio = info.hasAudio
        let removesAudio = info.hasAudio && audio.removesAudio
        let preparedURL = Self.preparedURL(for: file, audioSwitchCount: audio.switchCount > 0 ? audio.switchCount : nil)
        let plan = VideoPlan.make(
            size: info.size, duration: info.duration, frameRate: info.frameRate, hasAudio: info.hasAudio && !removesAudio, byteCount: byteCount,
            setting: settings.videoSize, limits: mediaLimits, quality: settings.videoQuality
        )
        switch plan {
        case .original where removesAudio:
            // 組み直すとメタデータは付いてこないので、位置情報も一緒に除かれる。
            let destination = preparedURL
            try await AudioRemover.removingAudio(fromVideo: file.url, destination: destination)
            return (PreparedMedia(url: destination, mimeType: file.mimeType, size: info.size, reduction: nil), false)
        case .original:
            // 書き出す動画には位置情報を書かないので、元のまま送るときだけ除く。
            let cleaned = try await LocationRemover.removingLocation(fromVideo: file.url, destination: preparedURL)
            return (cleaned.map { PreparedMedia(url: $0, mimeType: file.mimeType, size: info.size, reduction: nil) }, false)
        case .tooLong:
            throw MediaReencodingError.videoTooLong
        case .export(let size, let frameRate, let bitRate, let reducedByServer):
            localMedia[id]?.exportProgress = 0
            let destination = preparedURL.deletingPathExtension().appendingPathExtension("mp4")
            let report: @Sendable (Double) -> Void = { [weak self] fraction in
                Task { @MainActor in self?.setExportProgress(fraction, of: id) }
            }
            try await VideoReencoder.export(
                file.url, size: size, frameRate: frameRate, bitRate: bitRate, audioBitRate: settings.videoQuality.audioBitRate,
                removesAudio: removesAudio, destination: destination, progress: report
            )
            let exportedByteCount = ImageReencoder.byteCount(of: destination)
            if let limit = mediaLimits.videoSizeLimit, exportedByteCount > limit {
                try? FileManager.default.removeItem(at: destination)
                throw MediaReencodingError.cannotFitSizeLimit
            }
            let reduction = reducedByServer ? MediaReduction(fromSize: info.size, toSize: size, fromByteCount: byteCount, toByteCount: exportedByteCount) : nil
            return (PreparedMedia(url: destination, mimeType: "video/mp4", size: size, reduction: reduction), true)
        }
    }

    /// 作り直したファイルの置き場所。読み込んだファイルと同じディレクトリに、名前を変えて置く。
    /// 切り抜いたファイルは、切り抜くたびに名前を変える。切り抜き直して止めたアップロードが、同じファイルに書き続けていることがあるため。
    /// - Parameters:
    ///   - cropCount: 切り抜くなら、切り抜く範囲を変えた回数。
    ///   - audioSwitchCount: GIFとして送るかを切り替えた動画なら、切り替えた回数。
    private static func preparedURL(for file: LocalMediaFile, cropCount: Int? = nil, audioSwitchCount: Int? = nil) -> URL {
        let prefix = cropCount.map { "cropped-\($0)-" } ?? audioSwitchCount.map { "audio-\($0)-" } ?? "prepared-"
        return file.url.deletingLastPathComponent().appending(fileName: SafeFileName(prefix + file.url.lastPathComponent))
    }

    /// 書き出した割合を進捗にする。送った割合と同じく、表示の変わらない差では再描画せず、戻る向きには動かさない。
    private func setExportProgress(_ fraction: Double, of id: DraftAttachment.ID) {
        guard let current = localMedia[id]?.exportProgress, fraction - current >= 0.01 || (fraction >= 1 && current < 1) else { return }
        localMedia[id]?.exportProgress = fraction
    }

    /// サーバーが処理できなかったファイルを捨て、その形式を避けて再読み込みする。サムネイルは同じ写真なので作り直さない。
    private func reloadFile(_ id: DraftAttachment.ID, local: LocalMedia<Thumbnail>, avoiding rejected: LocalMediaFile) async throws -> LocalMediaFile {
        rejected.remove()
        localMedia[id]?.file = nil
        localMedia[id]?.sending = nil
        let file = try await local.load(media.unprocessableImageTypes().union([rejected.mimeType]))
        guard localMedia[id] != nil, !Task.isCancelled else {
            file.remove()
            throw CancellationError()
        }
        localMedia[id]?.file = file
        return file
    }

    /// 読み込み済みならそのファイルを使う。初めて読み込んだら、サムネイルも作り始める。
    private func loadFile(_ id: DraftAttachment.ID, local: LocalMedia<Thumbnail>) async throws -> LocalMediaFile {
        if let file = local.file { return file }
        let file = try await local.load(media.unprocessableImageTypes())
        guard localMedia[id] != nil, !Task.isCancelled else {
            file.remove()
            throw CancellationError()
        }
        localMedia[id]?.file = file
        thumbnailTasks[id] = tasks.run(.action) { [weak self, media] in
            let thumbnail = await media.makeThumbnail(file)
            guard !Task.isCancelled else { return }
            self?.localMedia[id]?.thumbnail = thumbnail
        }
        return file
    }

    /// 書いた代替テキストがサーバーの値と違えば送る。送っている間に書き直されたら、送り終えてから書き直した値を送る。
    private func sendDescriptionIfNeeded(_ id: DraftAttachment.ID) {
        guard descriptionTasks[id] == nil, localMedia[id]?.descriptionFailure == nil,
              let attachment = attachments.first(where: { $0.id == id }), attachment.needsDescriptionUpdate,
              let serverID = attachment.serverID
        else { return }
        let description = attachment.description
        descriptionTasks[id] = tasks.run(.action) { [weak self, media] in
            do {
                let updated = try await media.updateDescription(serverID, description)
                guard let self, !Task.isCancelled else { return }
                // 応答を反映してから送り終えたことにする。先に外すと、投稿を待つ側が、書き戻した値と前のサーバーの値が同じなのを見て、再送する前に済んだと判断するため。
                self.setState(.uploaded(updated), of: id)
                self.acceptServerDescription(of: id, sent: description, returned: updated)
                self.descriptionTasks[id] = nil
                self.sendDescriptionIfNeeded(id)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.descriptionTasks[id] = nil
                self.localMedia[id]?.descriptionFailure = error
            }
        }
    }

    /// 送ったあと書き直していなければ、サーバーが返した代替テキストを下書きの値にする。
    /// 前後の空白を除くなど、サーバーが整えて返す実装でも、送った値との違いで送り続けないようにする（Mastodonは整えない）。
    private func acceptServerDescription(of id: DraftAttachment.ID, sent: String, returned: MediaAttachment) {
        guard let index = attachments.firstIndex(where: { $0.id == id }), attachments[index].description == sent else { return }
        attachments[index].description = returned.description ?? ""
    }
}

/// 投稿欄の添付のメニューの、閲覧注意を付け外しする項目。閲覧注意は注意書きの欄で兼ねるので、欄を開け閉めする。
public enum MediaSensitivityToggle: Equatable, Sendable {
    /// 空の注意書きの欄を開いて、閲覧注意にする。
    case mark
    /// 空の注意書きの欄を閉じて、閲覧注意を外す。
    case unmark
    /// 注意書きを書いているので外せない。サーバーは注意書きのある投稿を必ず閲覧注意にし、欄を閉じると書いた注意書きも投稿から外れるため。
    case lockedBySpoiler
}
