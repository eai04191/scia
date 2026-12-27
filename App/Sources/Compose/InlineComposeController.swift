import Observation
import os
import PhotosUI
import SciaCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// タブバーの上に常に出しておく投稿欄。タイムラインを見たまま短い投稿や返信を書けるようにする。
///
/// 書いていないときは、タイムラインの閲覧を邪魔しないよう、タブバーのすぐ上に細いカプセルで下書きの1行だけを見せる。
/// 書くときは同じバーが広がり、キーボードの上へ上がる。タブバーのアクセサリー（`bottomAccessory`）は高さをシステムが決めていて細くできず、
/// キーボードにも隠れるため使わない。
@MainActor
final class InlineComposeController: NSObject, SessionOwned {
    /// 画面の更新に同期した時刻（CACurrentMediaTime）。テストでは差し替える。
    var mediaTime: () -> CFTimeInterval = AppDependencies.mediaTime
    /// 編集できるかを決める今の日付。テストでは決まった日付に差し替える。
    var now: () -> Date = AppDependencies.now
    let model: ComposeModel<UIImage>
    /// 本文と注意書きの補完とパレット。本文ではメンション、ハッシュタグ、カスタム絵文字を、注意書きではカスタム絵文字だけを補完する。
    /// サーバーは注意書きのメンションとハッシュタグを読まないため。
    private let textCompletion: TextInputCompletion
    var completion: CompletionModel { textCompletion.completion }
    /// 絵文字パレットのカスタム絵文字メニューが使うセッションのコンポーネント。
    var paletteMenu: EmojiPaletteMenuContext {
        get { textCompletion.paletteMenu }
        set { textCompletion.paletteMenu = newValue }
    }
    /// 編集を始めるときに呼ぶ。既定の公開範囲などをまだ読めていなければ読む。
    var onBeginEditing: () -> Void = {}
    /// 折りたたまない設定で、書き始める前から入力欄とボタンを出すときに呼ぶ。既定の公開範囲やメディアの上限などをまだ読めていなければ読む。
    /// 読めるまでは、書いていないときに選択できるボタン（メディアの添付など）が使えないため。
    var onOpenWithoutEditing: () -> Void = {}
    /// 書き終えてバーを細いカプセルに戻したときに呼ぶ。メディアを選ぶシートやビューアのためにキーボードを閉じたときは、書いている途中なので呼ばない。
    var onEndEditing: () -> Void = {}
    /// メディアを選ぶシートや絵文字ピッカーを重ねる画面を返す。アプリ内のSafariのシートを出している間は、その上に重ねる必要がある。
    /// ほかの画面を出している間はnilを返す。渡されなければ、何も重ねていないときだけ投稿欄の画面に重ねる。
    var presenterAboveInlineCompose: (() -> UIViewController?)?

    /// 失敗のアラートを重ねる画面。ほかの画面（シートやビューア）を出していても、いちばん上に重ねてすぐ知らせる。
    /// 閉じるまで待つと、その間は送れたものと思わせ、閉じたことを知る手立てのない画面もあるため。
    private var presenterForErrors: UIViewController? {
        host.map(topPresenter(from:))
    }
    /// 返信先のラベルを選択したときに呼ぶ。返信先の投稿を見せる。編集のラベルなら、編集している投稿を見せる。
    var onShowReplyTarget: (Status) -> Void = { _ in }
    /// 投稿できたあとに呼ぶ。
    var onPosted: () -> Void = {}
    /// 予約の再投稿のラベルを選択したときに呼ぶ。予約投稿のタイムラインを見せる。
    var onShowScheduledStatuses: () -> Void = {}
    /// 書いているほかのアカウントの、投稿欄に出す名前とアバター。決まりはdocs/compose.mdの「ほかのアカウントで書く」にある。
    struct WritingAccount: Equatable {
        /// `@`を付けない`username`。
        let username: String
        /// アバター。読めるまではnilで、アイコンを出す。
        let avatar: UIImage?
    }

    /// 書いているほかのアカウント。今のアカウントで書いていればnil。
    var writingAccount: WritingAccount? {
        didSet {
            guard writingAccount != oldValue else { return }
            applyWritingAccount()
        }
    }
    /// 書いているアカウントの行の×で、今のアカウントに戻す。
    var onSwitchToHomeAccount: () -> Void = {}

    /// ＋のメニューの「投稿するアカウント」で選べるアカウント。
    struct AccountChoice {
        /// `ComposeAccount.id`。今のアカウントならnil。
        let id: String?
        /// `@`を付けない`username`。
        let username: String
        /// サーバー名。同じ`username`のアカウントを見分けるため、サブタイトルに出す。
        let server: String
        /// 今書いているアカウントか。
        let isCurrent: Bool
        /// アバターの画像のURL。プロフィールをまだ読めていなければnil。
        let avatarURL: URL?
        /// プロフィールを読み終えるのを待ち、アバターの画像のURLを返す。`avatarURL`がnilのときに、メニューを開いている間に読む。
        let loadAvatarURL: @MainActor () async -> URL?
    }

    /// ＋のメニューの「投稿するアカウント」に並べるアカウント。ほかのアカウントでログインしていなければ空にし、項目を出さない。
    var writingAccountChoices: () -> [AccountChoice] = { [] }
    /// ほかのアカウントでログインしているか。いなければ「投稿するアカウント」を出さない。ボタンを並べ直すたびに読むので、通信を起こさないものを渡す。
    var hasOtherWritingAccounts: () -> Bool = { false }
    /// 「投稿するアカウント」の行に、開いている間に届いたアバターを差し替える。投稿のメニューの人のアバターと同じ仕組み。
    private let menuIcons = ContextMenuIconSwapper()
    /// アカウントのアバター画像の取得先。
    var avatarImages: AvatarImageStore<UIImage> = AppDependencies.avatarImages
    /// 「投稿するアカウント」で選んだ。今のアカウントならnil。
    var onChooseWritingAccount: (String?) -> Void = { _ in }
    /// 画面の下端から、投稿欄（書いているときはキーボードも）が覆っている高さが変わったときに呼ぶ。
    var onObscuredHeightChange: (CGFloat) -> Void = { _ in }
    /// リンクに付けるタイトルを読み始めたときと、付け終えたときに呼ぶ。読んでいる途中かは`isLoadingLinkTitle`で見る。
    var onLinkTitleLoadingChange: () -> Void = {}
    /// リンクにタイトルを付けられなかったときに、読んでいる途中の数を減らしてから呼ぶ。`onLinkTitleLoadingChange`は呼ばない。
    var onLinkTitleFailed: (LinkTitleFailure) -> Void = { _ in }

    private weak var host: UIViewController?
    /// 書いていないときに投稿欄を留める、タブバーの上までの枠。キーボードがないときに、投稿欄をどこまで伸ばせるかを測るのに使う。
    private weak var restingGuide: UILayoutGuide?
    private var isPollFoldingScheduled = false
    private let tuning: TuningStore
    private let settings: AppSettings
    /// キーボードの通知を受ける先。テストでは、端末の本物のキーボードの通知が混ざらないよう別のものを渡す。
    private let keyboardNotifications: NotificationCenter
    private let logger = SciaLog.logger(category: "compose")
    /// 書いていないときに見せる、下書きの1行。選択すると書き始める。
    private let restRow = UIControl()
    private let restContent = ComposeRestContent()
    /// 最後にバーを下へ引いて離したときの、指の速さ（pt/秒、下向きが正）と時刻。
    private var barFling: (velocity: CGFloat, time: CFTimeInterval)?
    /// 開閉で、カプセルのラベルのアイコンとサムネイルを、書いているときの同じものの位置へ動かす。
    private lazy var morphFlights: ComposeMorphFlights = {
        let flights = ComposeMorphFlights(container: bar.contentView)
        flights.mediaTime = { [unowned self] in mediaTime() }
        return flights
    }()
    /// 開閉で、本文の文字を、カプセルの1行と入力欄の同じ文字の位置のあいだで動かす。
    private lazy var textMorph: ComposeTextMorph = {
        let morph = ComposeTextMorph(container: bar.contentView)
        // 本文の上に並ぶ、文字のある行。ラベルのアイコンは写真と同じく別に動かすので、行ごと隠しても構わない。
        morph.rowsAboveText = { [unowned self] in [accountRow, replyRow, scheduleRow, spoilerRow] }
        return morph
    }()
    /// 本文を動かし始めたときの入力欄の本文。動いている途中に打ったとき、末尾に打ち足しただけかを見分ける。
    private var textMorphBaseText = ""
    /// カプセルの1行に出している本文の先頭が、本文の何文字目（UTF-16）か。「いまどうしてる？」を出していればnil。
    private var restTextStart: Int?
    /// 書き始めて行を隠すと、スタックビューが高さ0の制約を付ける。それと競合しないよう、必須より1つ下げる。
    private lazy var restRowHeight: NSLayoutConstraint = {
        let constraint = restRow.heightAnchor.constraint(equalToConstant: 0)
        constraint.priority = .required - 1
        return constraint
    }()
    private let bar = ComposeBarView(effect: InlineComposeController.interactiveGlass())
    /// 背景の付いたラベルにする。背景のない文字だけのボタンは、ガラスの上で単色に描かれることがあり、色合いの青が消えた。
    private lazy var replyButton = UIButton(configuration: .tinted(), primaryAction: UIAction { [weak self] _ in
        guard let self else { return }
        if model.rewritingSchedule != nil {
            onShowScheduledStatuses()
            return
        }
        // 削除したあとは、見せる元の投稿がない。
        if let redraft = model.redraft {
            guard !redraft.mayHaveDeleted else { return }
            onShowReplyTarget(redraft.status)
            return
        }
        guard let target = model.editedStatus ?? model.replyTo ?? model.quoteTarget else { return }
        onShowReplyTarget(target)
    })
    private lazy var replyRow = makeReplyRow()
    /// ラベルの右の×。返信なら返信先を、引用なら引用元を外して書いた本文を残し、編集なら編集をやめて空の投稿欄に戻す。
    private lazy var replyClearButton: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "xmark.circle.fill")
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero
        return UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            if model.editedStatus != nil {
                cancelStatusEdit()
            } else if model.redraft != nil {
                cancelRedrafting()
            } else if model.rewritingSchedule != nil {
                discardDraft()
            } else if model.quoteTarget != nil {
                model.setQuoteTarget(nil)
            } else {
                model.setReplyTarget(nil)
            }
        })
    }()
    /// 書いているほかのアカウントの行。ほかのアカウントで書いているときだけ、返信や編集のラベルの上に出す。
    private lazy var accountRow = makeAccountRow()
    private let accountAvatarView = UIImageView()
    /// 書いているアカウントの行の×。今のアカウントに戻す。編集、削除して再投稿、予約の再投稿の間は、そのアカウントの投稿を指していて戻せないので隠す。
    private lazy var accountClearButton: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "xmark.circle.fill")
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero
        let clear = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.onSwitchToHomeAccount() })
        clear.accessibilityLabel = ComposeTexts.switchToCurrentAccount
        clear.setContentHuggingPriority(.required, for: .horizontal)
        clear.setContentCompressionResistancePriority(.required, for: .horizontal)
        return clear
    }()
    private let accountLabel = UILabel()
    /// 予約の行。＋のメニューから足したときと、予約を再投稿しているときだけ、返信や編集のラベルの下に出す。
    private lazy var scheduleRow = makeScheduleRow()
    /// 予約の時計と日時。選択すると日時を選ぶシートを出す。時計は、開閉でカプセルの時計とのあいだで動かす。
    private lazy var scheduleDateButton = UIButton(configuration: .tinted(), primaryAction: UIAction { [weak self] _ in
        self?.presentScheduleDatePicker()
    })
    /// 予約の日時に続ける文（「に投稿」）。
    private let scheduleSuffixLabel = UILabel()
    /// 書いている途中に予約の日時を選ぶシートを開いてから、閉じるまでtrue。この間は、キーボードを閉じても書いている状態を解かない。
    private var isShowingScheduleDatePicker = false
    /// 書いている途中に言語を選ぶシートを開いてから、閉じるまでtrue。予約の日時のシートと同じ扱い。
    private var isShowingLanguagePicker = false
    /// 言語を選ぶシートに渡すもの。
    private let languages: PostingLanguageSource
    /// シートで選んだ言語の名前。端末が名前を知らない言語でも、メニューの副題とVoiceOverでサーバーの名前を出すため。
    private var chosenLanguageNames: [String: String] = [:]
    /// 既定と違う言語を選んでいて、言語の項目が＋の中にあるときに、＋の右上に付けるコードのバッジ。ツールバーの幅を変えないよう、＋に重ねる。
    private let languageBadge = TintBadgeLabel(surface: .glass)
    /// 既定と違う引用できる人を選んでいる間に付ける、引用符のバッジ。公開範囲の項目がツールバーにあればそのボタンの右上に、＋の中にあれば＋の右下に付ける。
    /// ＋の右上は言語のバッジが使うので、両方が出ても重ならないよう右下にする。決まりはdocs/quote.mdの「投稿欄で選ぶ」にある。
    private lazy var visibilityQuoteBadge = makeQuotePolicyBadge(on: visibilityButton, above: true)
    private lazy var addQuoteBadge = makeQuotePolicyBadge(on: addButton, above: false)
    /// 添付したメディアのサムネイルの列。書いていて、添付があるときだけ出す。
    let attachmentStrip = ComposeAttachmentStrip()
    /// 注意書きの入力欄。＋のメニューから足したときと、注意書きの付いた投稿へ返信したときだけ、本文の上に出す。
    private let spoilerField = ComposeLineField()
    private lazy var spoilerRow = makeSpoilerRow()
    /// 注意書きの欄を閉じるボタン。閲覧注意も一緒に外れる。
    private let spoilerClearButton = UIButton(type: .system)
    private let textView = ComposeTextView()
    /// 本文の行の増減で欄の高さを動かしている数。動かし終えるまで入力欄を切り抜く。
    private var textHeightAnimations = 0
    /// 本文の行の増減で欄の高さを変える動き。テストでは、動きの終わりの処理を呼ぶ時を決めるために差し替える。
    var animateTextHeight: @MainActor (_ duration: TimeInterval, _ root: UIView, _ changes: () -> Void, _ completion: @escaping @MainActor () -> Void) -> Void = { duration, root, changes, completion in
        UIView.animateSpring(duration: duration, in: root, changes: changes, completion: completion)
    }
    /// 投票の欄。＋のメニューから足したときだけ、本文の下に出す。
    private let pollEditor = ComposePollEditor()
    /// 最後にキーボードを出していた入力欄。シートやビューアを閉じたら、ここへキーボードを戻す。
    private weak var lastFocusedInput: UIView?
    /// 本文と注意書きの間でフォーカスを移している最中。移す前の入力欄の編集が終わっても、書き終えたとして扱わない。
    private var isMovingFocus = false
    /// 入力欄の「いまどうしてる？」。開閉でカプセルの同じ文字と行き来するので、入力欄と同じ描画方法のビューにする。
    private let placeholderLabel = TextLineView()
    /// 書き終えて入力欄を隠すと、スタックビューが高さ0の制約を付ける。それと競合しないよう、必須より1つ下げる。
    private lazy var textHeightLimit: NSLayoutConstraint = {
        let constraint = textView.heightAnchor.constraint(equalToConstant: maxTextHeight)
        constraint.priority = .required - 1
        return constraint
    }()
    /// 広げている間の本文の高さ。上端に届いたら、ツールバーより先にこれが負けて本文が縮み、中でスクロールする。
    private lazy var expandedTextHeight: NSLayoutConstraint = {
        let constraint = textView.heightAnchor.constraint(equalToConstant: maxTextHeight)
        constraint.priority = .defaultLow
        return constraint
    }()
    private let visibilityButton = UIButton(configuration: .plain())
    private lazy var expandButton = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in self?.toggleExpanded() })
    /// 展開ボタンで広げている。本文の5行の上限を外し、本文に合わせて上のセーフエリアの上端まで伸ばす。チューニングの最低の行数より短ければ、その行数の高さにする。
    private var isExpanded = false
    /// 広げている間だけ付ける、バーの上端を上のセーフエリアの上端より下に留める制約。
    private var expandedTop: NSLayoutConstraint?
    /// 広げた状態から戻す動きの間はtrue。この間は本文をスクロールできるままにし、高さだけを本文に合わせる。
    private var isCollapsingFromExpanded = false
    /// 次にカプセルから開くときに、広げた形で開く。共有で5行に収まらない本文を入れたときに立てる。
    /// 開いてから広げると、本文の文字を動かすかたまりが広げる前の欄の行へ着地し、本物と別の位置に行が重なって描かれたため、開く動きの中で広げる。
    private var opensExpanded = false
    /// 広げる・戻すたびに増やす。前の動きの終わりで、次の戻す動きの途中に本文のスクロールを切り替えないようにする。
    private var expansionGeneration = 0
    private let remainingLabel = UILabel()
    /// 添付の準備を待っている間に選択すると、待つのをやめる。決まりはdocs/compose.mdの「メディアの準備を待って送る」にある。
    private lazy var sendButton = TintFollowingButton(configuration: .filled(), primaryAction: UIAction { [weak self] _ in
        guard let self else { return }
        if model.isWaitingForMedia {
            model.cancelWaitingForMedia()
        } else {
            submit()
        }
    })
    private var isPresentingAlert = false
    /// ほかの画面が閉じ終えるのを待っている、やり直す操作（`canPresent(on:retrying:)`）。待っていなければnil。
    private var pendingPresentation: (@MainActor (InlineComposeController) -> Void)?
    /// 出し直す操作を待っている間に、閉じた画面がキーボードを戻すのを見送った。
    private var deferredRefocus = false
    /// 入力バーと、その下のタブバーやキーボードとの間の余白。切り替えタブを長押しして出すメニューも、下端を入力バーとそろえるのに使う。
    static let barSpacing: CGFloat = 8
    private var barSpacing: CGFloat { Self.barSpacing }
    /// ＋とツールボタンの幅。アイコンの幅で決めると、アイコンごとに幅が揃わず、公開範囲を切り替えるだけで幅が変わるので、HIGの推奨の当たり判定の44ptに揃え、間を空けずに並べる。
    private let toolButtonWidth: CGFloat = 44
    /// 残り文字数と送信の間隔。ツールバーの間隔は0にしているので、ここだけ空ける。
    private let sendSpacing: CGFloat = 4
    private var obscuredHeight: CGFloat = 0
    /// 書いていないときの、中身の上下の余白。
    private let restInset: CGFloat = 4
    /// 書いている。入力欄にフォーカスがあるか、書いている途中に開いたシートなどを出している。
    private var isEditing = false
    /// バーを広げて、入力欄とボタンを出す。書いているときと、設定で書いていないときも折りたたまないとき。
    private var isOpen: Bool {
        isEditing || settings.composeBarIdle == .open
    }
    /// 最後に並べたバーの形が、入力欄とボタンを出した形か。
    private var isLayoutOpen = false
    /// 設定で空の投稿欄を隠していて、今は隠している。画面の下の外に出し、触れず、タイムラインの下の余白にも数えない。
    private(set) var isBarHidden = false
    /// バーの下端をタブバーの上で止める制約。隠すときと、隠す設定でキーボードに付いて下まで動かすときは外す。
    private var restingFloor: NSLayoutConstraint?
    /// バーの下端をキーボードの上で止める制約。隠すときは、キーボードがまだ下がりきっていなくても画面の外へ出すので外す。
    /// 付けたままにすると、隠す制約とぶつかり、バーが縮められる。
    private var keyboardCeiling: NSLayoutConstraint?
    /// バーの下端をタブバーの上に寄せる制約。キーボードに付いて下まで動かすときは外す。
    private var restingBottom: NSLayoutConstraint?
    /// 隠す設定で書いている間、閉じきるまでバーをキーボードに付けて、タブバーの裏まで一緒に下げる制約。
    private var followKeyboard: NSLayoutConstraint?
    /// 隠している間、バーの上端を画面の下端より下に置く制約。
    private var hiddenTop: NSLayoutConstraint?
    /// ソフトウェアキーボードが出ている。出始めから、下がりきるまで。
    private var isSoftwareKeyboardShown = false
    /// 隠す設定で、書いている間にキーボードが下がり始めた。書き終える前から、キーボードと一緒に画面の外へ下げる。
    /// 指でキーボードを引き下ろしたときは、下がりきってから書き終えたことになるので、待つとキーボードが消えたあとにバーだけが遅れて下がるため。
    private var isSinkingWithKeyboard = false
    /// 画面の外へ下げている間、下げ始めたときの高さに留める制約。広げたまま下げると、上端をセーフエリアより下に留める制約を外すので、
    /// 留めないと、上端に届いて縮めていた本文が伸び、広げた形を保てないまま下がる。画面の外で書いていないときの形に戻すときに外す。
    private var offScreenHeight: NSLayoutConstraint?
    /// バーを出し入れするたびに増やす。前の動きの終わりで、あとから始まった動きの途中にバーの形を変えないようにする。
    private var barSlideGeneration = 0
    /// URLのタイトルのボタンを、VoiceOverのオンとオフに合わせる。
    private var linkTitleVoiceOverObservation: Task<Void, Never>?
    /// 最後に届いたキーボードの動きの時間と曲線。バーを出し入れする動きを、キーボードの動きに揃える。
    private var keyboardAnimation = (duration: 0.25, curve: UIView.AnimationCurve(rawValue: 7) ?? .easeInOut)
    /// 中身の上下の余白。書いていないときは細くするため詰める。
    private lazy var stackTop = stack.topAnchor.constraint(equalTo: dragArea.contentLayoutGuide.topAnchor)
    private lazy var stackBottom = stack.bottomAnchor.constraint(equalTo: dragArea.contentLayoutGuide.bottomAnchor)
    private let stack = UIStackView()
    private let tools = ComposeToolsView()
    /// 入力バーの中身を載せるスクロールビュー。バーを下へ引くと、キーボードが指に付いて下がる。
    private let dragArea = KeyboardDragArea()
    /// 添付などの要素を追加する項目をまとめたメニューのボタン。書いていないときや短い投稿のときに、欄をツールボタンで大きくしないため、1つにまとめる。
    private let addButton = MenuButton(configuration: .plain())
    /// 追加する項目のうち、設定でツールバーに常に出すもののボタン。行に入りきらなければ隠し、＋のメニューに回す。
    private lazy var toolButtons: [ComposeToolItem: UIButton] = Dictionary(uniqueKeysWithValues: ComposeToolItem.allCases.map { item in
        switch item {
        case .visibility: (item, visibilityButton)
        case .expand: (item, expandButton)
        case .media, .spoiler, .poll, .schedule, .language, .linkTitle, .customEmoji, .customize, .mention, .hashtag, .discardDraft, .account: (item, makeToolButton(item))
        }
    })
    /// 今のツールバーと＋のメニューへの振り分け。ツールバーの幅が決まるたびに決め直す。まだ一度も振り分けていなければnil。
    /// 全部を非表示にした振り分けは行も＋も空になるので、空の値を初期値にすると、最初の振り分けを済んだものとして飛ばしてしまう。
    private var toolPlacement: ComposeToolPlacement?
    private var isToolPlacementScheduled = false
    /// メディアを選ぶシート。出している間だけある。
    private var mediaPicker: MediaPickerSheet?
    /// Macで出すファイルの選択画面。出している間だけある。
    private var mediaFilePicker: MediaFilePicker?
    /// 最後に出したキーボードの、画面の下端からの高さ。メディアを選ぶシートをこの高さで出す。
    private var lastKeyboardHeight: CGFloat?
    /// メディアを選ぶシートやビューアを出している間、キーボードが閉じてもバーをシート（ビューアならキーボード）の上端の高さに留める。
    /// シートやビューアを閉じてキーボードが上がりきるまで付けておき、バーがタブバーの上に落ちないようにする。
    private var holdAboveKeyboard: NSLayoutConstraint?
    /// 今のキーボードの、画面の下端からの高さ。隠れていれば0。
    private var currentKeyboardHeight: CGFloat = 0
    /// キーボードの高さがこれ以下なら、ソフトウェアキーボードは出ていない。ハードウェアキーボードでは候補の段だけになる。
    private static let softwareKeyboardMinimumHeight: CGFloat = 100
    /// 添付のコンテキストメニューを出したときのキーボードの高さ。メニューの間はiOSがソフトウェアキーボードを隠すため、
    /// キーボードがこの高さまで戻るまでバーを今の位置に留める。留めていなければnil。
    private var keyboardHeightBeforeContextMenu: CGFloat?
    /// メニューを出してから、キーボードが隠れた通知を受けたか。メディアを選ぶシートを閉じたあとは、メニューを出すとすぐ、
    /// iOSが高さの変わらないキーボードの枠を知らせてくる。隠れる前のこの通知を、キーボードが戻ったと受け取らないために使う。
    private var didKeyboardHideForContextMenu = false
    /// コンテキストメニューを出したときの、キーボードに沿う枠（`keyboardLayoutGuide`）の高さ。
    /// メニューの間にキーボードが隠れても通知が届かないことがあり、通知から記録した高さでは、閉じ始めたときにキーボードが戻っているか分からないため、枠でも比べる。
    private var keyboardGuideHeightBeforeContextMenu: CGFloat = 0
    /// 画面に出ているキーボードに沿う枠の高さを測る。テストのウィンドウでは枠がキーボードの通知に追従しないので、テストから差し替える。
    var measureKeyboardGuideHeight: (UIView) -> CGFloat = { $0.keyboardLayoutGuide.layoutFrame.height }
    /// 1回のペーストで届いたメディア。項目ごとに届くので、まとめて添付に足し、上限を超えたことを伝えるのを1回にする。
    /// ファイルのURLの項目は、指す先を調べ終えるまでnilで場所を取り、ペーストした順に並べる。
    private var pendingPastedMedia: [PastedMedia?] = []
    /// 指す先を調べているファイルのURLの項目。なくなるまで、添付に足すのも投稿を送るのも待つ。
    private var resolvingPastedFiles: [UUID: Task<Void, Never>] = [:]
    /// URLを記録するために読んでいる、ペーストした文字。
    private var readingPastedTexts: [UUID: Task<Void, Never>] = [:]
    /// 添付を開いているビューア。閉じたら（閉じる動きの途中でも）nilにする。
    private weak var mediaViewer: MediaViewerController?
    /// ビューアを開いてから、閉じる動きを終えるまでtrue。この間は、キーボードを閉じても書いている状態を解かない。
    private var isShowingMediaViewer = false
    /// 書いている途中に並びを変える画面を開いてから、閉じるまでtrue。この間は、キーボードを閉じても書いている状態を解かない。
    private var isShowingToolLayoutSettings = false
    /// ビューアやメディアを選ぶシートを閉じて入力欄にキーボードを戻してから、最初のキーボードの高さの通知が届くまでtrue。
    /// 届いた高さがソフトウェアキーボードのものでなければ（ハードウェアキーボードなら）、上がりきった通知を待たずにバーを外す。
    private var isWaitingForKeyboardAfterClosing = false
    /// シートを出している間に、キーボードが上がりきった通知を見送った。キーボードを出したままシートを閉じると、閉じ始めに戻すフォーカスはもうあるので、
    /// 上がりきった通知がもう来ない。閉じ終わりで、キーボードに戻っていればその場でバーを外す。キーボードが下がれば、次に上がりきった通知が来るので下ろす。
    private var skippedKeyboardDidShowForSheet = false
    /// ビューアを開くたびに増やす。閉じる途中に別の添付を開いたら、前のビューアの閉じ終わりでキーボードを戻さないようにする。
    private var mediaViewerGeneration = 0
    /// 出しているアラートを閉じたら、入力欄にキーボードを戻す。シートやビューアの上に出したときはfalse。
    private var alertReturnsFocus = true
    var completionDisplaySettings: AppSettings? {
        didSet { completionList.userDisplaySettings = completionDisplaySettings }
    }
    /// 補完の候補のリスト。タイムラインに重ねて欄の上に出し、広げて欄の上に場所がなければ打っている行のすぐ下に重ねる。
    private lazy var completionList = CompletionList(settings: settings)
    /// 欄の上に出すときの、候補のリストの下端を欄の上端に付ける制約。
    private var completionListAboveBar: NSLayoutConstraint?
    /// 本文に重ねるときの、候補のリストの上端の位置。打っている行に合わせて決める。
    private var completionListTop: NSLayoutConstraint?
    private var completionListHeight: NSLayoutConstraint?
    /// 候補のリストを出している（消える動きの途中はfalse）。
    private var isCompletionListShown = false
    /// 補完している入力欄。本文か注意書き。
    private var completionInput: (any UITextInput)? { textCompletion.input }
    /// 候補のリストと欄や打っている行との間。
    private let completionListSpacing: CGFloat = 6

    /// 触れるとわずかに膨らんで明るくなるガラス。選択できるものだと指に伝える。
    private static func interactiveGlass() -> UIGlassEffect {
        let glass = UIGlassEffect()
        glass.isInteractive = true
        return glass
    }

    /// 入力欄がこれより高くなったら、伸ばさずに中でスクロールする。
    private var maxTextHeight: CGFloat {
        textHeight(lines: 5)
    }

    /// 広げたとき、本文がこれより短くても、この高さまで広げる。
    private var minExpandedTextHeight: CGFloat {
        textHeight(lines: tuning.value(of: TuningCatalog.composeExpandedMinLines))
    }

    private func textHeight(lines: Double) -> CGFloat {
        textView.height(ofLines: Int(lines.rounded()))
    }

    isolated deinit {
        linkTitleVoiceOverObservation?.cancel()
    }

    init(model: ComposeModel<UIImage>, completion: CompletionModel? = nil, recentEmojis: RecentEmojis? = nil, languages: PostingLanguageSource = .unavailable, tuning: TuningStore = AppDependencies.tuning, settings: AppSettings, keyboardNotifications: NotificationCenter = .default) {
        self.model = model
        textCompletion = TextInputCompletion(
            completion: completion ?? CompletionModel(sources: .unavailable, settings: TuningCatalog.completionSettings(in: tuning)),
            recentEmojis: recentEmojis,
            tuning: tuning,
            settings: settings
        )
        self.tuning = tuning
        self.settings = settings
        self.keyboardNotifications = keyboardNotifications
        self.languages = languages
        super.init()
        configureTextCompletion()
        model.onTargetResolved = { [weak self] in self?.update() }
        model.onPosted = { [weak self] in
            // シートの上に見えている投稿ボタンから送ったときは、入力欄はもうキーボードを出していないので、シートを閉じて書き終える。
            // 添付したメディアは、下書きと一緒にモデルが空にしている。
            guard let self else { return }
            bottomSheet?.close(notifiesWillClose: false)
            // 空にした本文が入力欄に届くのは少しあとなので、キーボードを閉じる前に入れておく。変換中の文字を残したまま閉じると、
            // 入力欄は変換中の文字を確定するか取り消して本文が変わったと知らせ、そのとき入力欄に残っていた本文が下書きに戻るため。
            // 欄の出し入れは`update()`に任せる。書き終える前に行うと、書いている間の動きで欄を折りたたみ、フォーカスも本文へ移すため。
            applyTexts()
            // カプセルの1行も、折りたたむ動きの行き先になるので、空にした下書きに合わせておく。送った本文のまま折りたたむと、送った本文へ向かって折りたたみ、
            // 着いたあとで「いまどうしてる？」に替わったため。
            applyRestContent(chip: chip, attachments: attachmentItems())
            resignInput()
            // 送っている間に添付のビューアを開いていると、入力欄はもうキーボードを出しておらず、書き終えたことにならない。
            // ビューアを閉じるのを待たずにここで書き終え、閉じたあとに空になった本文へキーボードを戻さないようにする。
            if isEditing, bottomSheet == nil {
                releaseHoldAboveKeyboard()
                setEditing(false)
                onEndEditing()
            }
            onPosted()
        }
    }

    /// 投稿欄を`host`の画面に置く。書いていないときはタブバーのすぐ上に、書いているときはキーボードのすぐ上に来る。
    ///
    /// 下端は「タブバーの上」と「キーボードの上」のうち高い方に揃える。キーボードを指で引き下ろしている間も、
    /// キーボードに付いて下がり、タブバーの上で止まる。
    func install(in host: UITabBarController) {
        self.host = host
        restingGuide = host.contentLayoutGuide
        configureBar()
        // タブバーの入れ物のすぐ奥に置く。隠すときに、タブバーの裏へ沈んで見えるようにするため。
        if let tabBarContainer = host.view.subviews.first(where: { host.tabBar.isDescendant(of: $0) }) {
            host.view.insertSubview(bar, belowSubview: tabBarContainer)
        } else {
            host.view.addSubview(bar)
        }
        let restingBottom = bar.bottomAnchor.constraint(equalTo: host.contentLayoutGuide.bottomAnchor, constant: -barSpacing)
        restingBottom.priority = .defaultHigh
        let restingFloor = bar.bottomAnchor.constraint(lessThanOrEqualTo: host.contentLayoutGuide.bottomAnchor, constant: -barSpacing)
        let keyboardCeiling = bar.bottomAnchor.constraint(lessThanOrEqualTo: host.view.keyboardLayoutGuide.topAnchor, constant: -barSpacing)
        let followKeyboard = bar.bottomAnchor.constraint(equalTo: host.view.keyboardLayoutGuide.topAnchor, constant: -barSpacing)
        followKeyboard.priority = .defaultHigh
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            restingFloor,
            keyboardCeiling,
            restingBottom,
        ])
        self.restingFloor = restingFloor
        self.keyboardCeiling = keyboardCeiling
        self.restingBottom = restingBottom
        self.followKeyboard = followKeyboard
        hiddenTop = bar.topAnchor.constraint(greaterThanOrEqualTo: host.view.bottomAnchor)
        holdAboveKeyboard = bar.bottomAnchor.constraint(lessThanOrEqualTo: host.view.bottomAnchor)
        expandedTop = bar.topAnchor.constraint(greaterThanOrEqualTo: host.view.safeAreaLayoutGuide.topAnchor)
        keyboardNotifications.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        keyboardNotifications.addObserver(self, selector: #selector(keyboardDidShow(_:)), name: UIResponder.keyboardDidShowNotification, object: nil)
        keyboardNotifications.addObserver(self, selector: #selector(keyboardDidChangeFrame(_:)), name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
        bar.onFrameChange = { [weak self] in
            self?.reportObscuredHeight()
            self?.layoutCompletionListIfShown()
        }
        installCompletionList(in: host)
        AppDependencies.stateDumps.register("composer", owner: self) { $0.stateDump() }
        applyEditingLayout()
        applyExpandedLayout()
        observeBarVisibility()
        observeModel()
        observeTuning()
        observeKeepsOpen()
        if isOpen {
            onOpenWithoutEditing()
        }
        observeToolLayout()
        observeCompletion()
    }

    /// バーを広げて、キーボードを出す。
    func beginEditing() {
        // Macでは、ほかのアプリが手前にあっても、右クリックのメニューなどから返信を選んで書き始められる。
        // Sciaが手前のアプリにならないままだと、打った文字が投稿欄に入らないため、書き始めるときにアプリを手前に出す。
        MacApplication.activate()
        expandForEditing()
        textView.becomeFirstResponder()
    }

    private func expandForEditing() {
        onBeginEditing()
        completion.prefetch()
        setEditing(true)
        // 書いていない間に下書きが変わっていても、出す前に高さを合わせる。
        bar.layoutIfNeeded()
        textDidChange()
    }

    /// キーボードを閉じて、バーを細いカプセルに戻す。
    func endEditing() {
        resignInput()
    }

    /// 書き始めて、投稿欄から開く画面を開く。外から頼まれた画面を開くとき（`AppDestination.compose`）に使う。
    func present(_ screen: AppDestination.ComposeScreen) {
        beginEditing()
        switch screen {
        case .tools: presentToolLayoutSettings()
        case .language: presentLanguagePicker()
        case .schedule:
            if model.scheduledAt == nil {
                toggleSchedule()
            }
            presentScheduleDatePicker()
        case .emoji: presentEmojiPalette()
        case .mediaPicker: presentMediaPicker()
        case .attachment(let index):
            if let id = attachmentID(at: index) {
                openAttachment(id)
            }
        case .altText(let index):
            // ビューアを開いていると、開き直さずに今の添付の代替テキストを書き始めてしまうため、開いていないときだけ行う。
            guard mediaViewer == nil else {
                logger.info("compose: alt text ignored while viewer is shown")
                return
            }
            if let id = attachmentID(at: index) {
                openAttachment(id)
                mediaViewer?.beginEditingDescription()
            }
        case .crop(let index):
            // GIFのように切り抜けない添付では、開いても結果を反映できない。ビューアのメニューと同じく出さない。
            if let id = attachmentID(at: index), model.canCrop(id) {
                presentCrop(id)
            }
        }
    }

    private func attachmentID(at index: Int) -> DraftAttachment.ID? {
        guard model.attachments.indices.contains(index) else {
            logger.error("compose: no attachment at index=\(index, privacy: .public)")
            return nil
        }
        return model.attachments[index].id
    }

    #if DEBUG
    /// 本文を`text`に置き換える。打ったときと同じ経路を通し、末尾の語の補完を出す。
    /// シミュレーターの日本語のキーボードでは半角の`#`や`@`を打ちにくいため、`scia-debug://compose?text=`で補完を出すところまで用意する。
    func replaceTextForDebug(_ text: String) {
        textView.text = text
        textViewDidChange(textView)
    }

    /// 投票の欄を出して、選択肢を`options`に置き換える。本文を書いていたら、フォーカスを本文に戻す。
    /// シミュレーターの日本語のキーボードでは選択肢を打つと変換されて崩れるため、`scia-debug://compose?poll=`で投票の欄を盛った状態を用意する。
    func replacePollForDebug(_ options: [String]) {
        let wasWritingText = textView.isFirstResponder
        if model.poll == nil {
            togglePoll()
        }
        for (index, option) in options.enumerated() {
            model.setPollOption(option, at: index)
        }
        // 前に入れた選択肢が多ければ、後ろから空にして詰める。残すと、少ない選択肢に置き換えられない。
        for index in (options.count..<(model.poll?.options.count ?? 0)).reversed() {
            model.setPollOption("", at: index)
        }
        pollOptionsDidChange()
        if wasWritingText {
            textView.becomeFirstResponder()
        }
    }
    #endif

    /// 投稿欄の入力欄。本文、注意書き、投票の選択肢。
    private var inputs: [UIResponder] { [textView, spoilerField] + pollEditor.fields }

    /// 本文か注意書きか投票の選択肢の入力欄が、キーボードを出している。
    private var isInputFocused: Bool { inputs.contains(where: \.isFirstResponder) }

    private func resignInput() {
        for input in inputs {
            input.resignFirstResponder()
        }
    }

    /// 最後に書いていた入力欄にキーボードを戻す。注意書きの欄や投票の欄を外していれば本文に戻す。
    private func focusLastInput() {
        if lastFocusedInput === spoilerField, model.showsSpoiler {
            spoilerField.becomeFirstResponder()
        } else if let field = lastFocusedInput as? ComposeLineField, model.poll != nil, pollEditor.fields.contains(where: { $0 === field }) {
            field.becomeFirstResponder()
        } else {
            textView.becomeFirstResponder()
        }
    }

    /// バーをキーボードに付けず、決めた位置に留めている。
    var isBarHeld: Bool { holdAboveKeyboard?.isActive ?? false }

    /// 違和感レポートに残す状態。行が重なっていれば、どの行かも書く。
    func stateDump() -> String {
        """
        editing: \(isEditing) open: \(isLayoutOpen) barHidden: \(isBarHidden) expanded: \(isExpanded) firstResponder: \(textView.isFirstResponder ? "text" : spoilerField.isFirstResponder ? "spoiler" : pollEditor.fields.firstIndex(where: \.isFirstResponder).map { "poll\($0 + 1)" } ?? "none") spoiler: \(model.showsSpoiler) poll: \(model.poll.map { "options=\($0.options.count) multiple=\($0.multiple) hidesTotals=\($0.hidesTotals) expiresIn=\($0.expiresIn) folded=\(pollEditor.isFolded)" } ?? "nil") sensitive: \(model.isSensitive) replyTo: \(model.replyTo?.id ?? "nil") quoteTarget: \(model.quoteTarget?.id ?? "nil") editedStatus: \(model.editedStatus?.id ?? "nil") scheduledAt: \(model.scheduledAt.map { "\($0)" } ?? "nil") rewritingSchedule: \(model.rewritingSchedule?.id ?? "nil") scheduleDatePicker: \(isShowingScheduleDatePicker) language: \(model.language ?? "nil") defaultLanguage: \(model.defaultLanguage ?? "nil") languagePicker: \(isShowingLanguagePicker)
        mediaPicker: \(mediaPicker.map { $0.isClosing ? "closing" : "shown" } ?? "nil") mediaViewer: \(mediaViewer != nil ? "shown" : isShowingMediaViewer ? "closing" : "nil") holdAboveKeyboard: \(holdAboveKeyboard?.isActive ?? false) lastKeyboardHeight: \(lastKeyboardHeight.map { "\($0)" } ?? "nil")
        attachments: \(model.attachments.map(\.state.dumpLabel).joined(separator: ", "))
        tools: row=\(toolPlacement.map { "\($0.row.map(\.rawValue))" } ?? "nil") menu=\(toolPlacement.map { "\($0.menu.map { $0.items.map(\.rawValue) })" } ?? "nil")
        bar.frame: \(bar.frame)
        rows: \(rowStates.map { "\($0.name) hidden=\($0.view.isHidden) frame=\($0.view.frame)" }.joined(separator: ", "))
        overlaps: \(overlappingRows.isEmpty ? "none" : overlappingRows.joined(separator: ", "))
        textScroll: enabled=\(textView.isScrollEnabled) clips=\(textView.clipsToBounds) contentOffset.y=\(textView.contentOffset.y) contentHeight=\(textView.contentSize.height) heightAnimations=\(textHeightAnimations)
        completion: input=\(completionInput === textView ? "text" : completionInput === spoilerField ? "spoiler" : "none") kind=\(completion.token?.kind.rawValue ?? "nil") content=\(textCompletion.contentSummary) shown=\(isCompletionListShown) list.frame=\(completionList.frame)
        replyChip: titleLength=\(replyButton.configuration?.title.map { "\($0.count)" } ?? "nil") frame=\(replyButton.frame) label=\(replyButton.titleLabel.map { "textLength=\($0.text.map { "\($0.count)" } ?? "nil") frame=\($0.frame) alpha=\($0.alpha) hidden=\($0.isHidden)" } ?? "nil")
        """
    }

    private var rowStates: [(name: String, view: UIView)] {
        [("rest", restRow), ("account", accountRow), ("reply", replyRow), ("schedule", scheduleRow), ("spoiler", spoilerRow), ("attachments", attachmentStrip), ("text", textView), ("poll", pollEditor), ("tools", tools)]
    }

    /// 表示しているのに高さを確保できていない行と、縦に重なっている行の組。
    /// スタックビューが行を隠したものとして扱うと、行は見えたまま高さが0になり、中身が下の行に重なって描かれる。
    var overlappingRows: [String] {
        let visible = rowStates.filter { !$0.view.isHidden && $0.view.alpha > 0 }
        let collapsed = visible.filter { $0.view.frame.height < 1 }.map { "\($0.name)(height 0)" }
        let overlapped = zip(visible, visible.dropFirst()).compactMap { upper, lower in
            upper.view.frame.maxY > lower.view.frame.minY + 0.5 ? "\(upper.name)/\(lower.name)" : nil
        }
        return collapsed + overlapped
    }

    /// 自分の投稿の編集を始める。今の下書きは捨てるので、捨ててよいかは呼ぶ側で確かめておく。
    /// 始められなければ（送っている途中、投票を再送できない）、下書きを変えずにfalseを返す。
    /// メディアのピッカーを開いていれば閉じる。開いたままだと、捨てた下書きの選択がピッカーに残り、次に選んだときに足し直されるため。
    /// - Parameter account: 投稿を書いたアカウント。今のアカウントならnil。投稿するアカウントをそのアカウントにしてから始める。
    @discardableResult
    func edit(_ status: Status, source: StatusSource, as account: ComposeAccount<UIImage>? = nil) -> Bool {
        let now = now()
        guard !model.isPosting, status.canBeEdited(now: now) else { return false }
        bottomSheet?.close(notifiesWillClose: true)
        guard model.beginEditing(status, source: source, now: now, as: account) else { return false }
        update()
        beginEditing()
        return true
    }

    /// 予約した投稿の再投稿を始める。今の下書きは捨てるので、捨ててよいかは呼ぶ側で確かめておく。送っている間は始めずfalseを返す。
    /// 開いているピッカーは、`edit(_:source:)`と同じ理由で閉じる。
    @discardableResult
    func rewrite(_ scheduled: ScheduledStatus) -> Bool {
        guard !model.isPosting else { return false }
        bottomSheet?.close(notifiesWillClose: true)
        guard model.beginRewriting(scheduled) else { return false }
        update()
        beginEditing()
        return true
    }

    /// 自分の投稿を削除して再投稿し始める。今の下書きは捨てるので、捨ててよいかは呼ぶ側で確かめておく。送っている間は始めずfalseを返す。
    /// 開いているピッカーは、`edit(_:source:)`と同じ理由で閉じる。
    /// - Parameter account: 投稿を書いたアカウント。今のアカウントならnil。投稿するアカウントをそのアカウントにしてから始める。
    /// - Parameter configuration: `account`のサーバーの上限。投票の締め切りを、そのサーバーで選べるものにする。
    @discardableResult
    func redraft(_ status: Status, source: StatusSource, as account: ComposeAccount<UIImage>? = nil, configuration: InstanceConfiguration? = nil) -> Bool {
        guard !model.isPosting else { return false }
        bottomSheet?.close(notifiesWillClose: true)
        guard model.beginRedrafting(status, source: source, as: account, configuration: configuration) else { return false }
        update()
        beginEditing()
        return true
    }

    /// 編集か削除して再投稿するのをやめて、空の投稿欄に戻す。送っている間はやめない。失敗したときに再送できるよう、下書きを残すため。
    /// 開いているピッカーは、`edit(_:source:)`と同じ理由で閉じる。
    @discardableResult
    func cancelStatusEdit() -> Bool {
        guard model.editedStatus != nil || model.redraft != nil || model.rewritingSchedule != nil, !model.isPosting else { return false }
        mediaPicker?.close(notifiesWillClose: true)
        model.reset()
        return true
    }

    /// 編集や再投稿をやめて空に戻すのをSciaCoreが行うとき、その直前に呼ぶ（`ComposeModel.statusWasDeleted(_:accountID:willReset:)`、`ComposeStarter`）。
    /// 開いているピッカーは、`edit(_:source:)`と同じ理由で閉じる。
    func willReset() {
        mediaPicker?.close(notifiesWillClose: true)
    }

    /// 下書きを捨てて、空の投稿欄に戻す。送っている間は捨てず、falseを返す。失敗したときに再送できるよう、下書きを残すため。
    /// 開いているピッカーは、`edit(_:source:)`と同じ理由で閉じる。
    @discardableResult
    func discardDraft() -> Bool {
        guard !model.isPosting else { return false }
        mediaPicker?.close(notifiesWillClose: true)
        model.reset()
        return true
    }

    /// 渡された下書きを入れて書き始める。足せないときと送っている間は、何もせずfalseを返す。決まりはdocs/compose.mdの「下書きを入れる」にある。
    /// 本文が上限の行数に収まらなければ広げる。入れた本文は自分で打ったものではないので、送る前に全体を見て確かめられるようにするため。
    /// 本文の上限は打っている途中にタイムラインを隠さないためのもので、別のアプリや別の画面から来たところでは当てはまらない。
    /// - Parameter replacing: 今の下書きを捨ててから入れる。開いているピッカーは、`discardDraft()`と同じく閉じる。
    func beginEditing(inserting incoming: StatusDraft, replacing: Bool) -> Bool {
        guard !model.isPosting else { return false }
        if replacing {
            mediaPicker?.close(notifiesWillClose: true)
        }
        guard model.insert(incoming, replacing: replacing) else { return false }
        // モデルの変更が画面に届くのは少しあとなので、本文の高さを測る前に、本文をここで入れておく。
        update()
        let overflows = !isExpanded && textView.bounds.width > 0
            && textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height > maxTextHeight
        // カプセルから開くなら、開く動きの中で広げる。書いている途中や、隠したバーを出すときのように、開く動きを通らなければ、開いてから広げる。
        opensExpanded = overflows
        beginEditing()
        if opensExpanded {
            opensExpanded = false
            toggleExpanded(byUser: false)
        }
        return true
    }

    /// 返信先を付けて書き始める。
    /// - Parameter account: 投稿するアカウント。nilなら今のアカウントで書く。返信先は、そのアカウントのサーバーの投稿を渡す。
    ///   ほかのアカウントで書いている途中に今のアカウントの投稿へ返信するときも、今のアカウントに戻す。返信先のIDがサーバーごとに違うため。
    func reply(to status: Status, as account: ComposeAccount<UIImage>? = nil) {
        guard model.switchAccount(to: account) else { return }
        model.setReplyTarget(status)
        // モデルの変更が画面に届くのは少しあとなので、ラベルの行を出す前に、ラベルの文字をここで入れておく。
        update()
        beginEditing()
    }

    /// 引用元を付けて書き始める。添付と投票は外す。外してよいかは、呼ぶ側が先に聞く。
    /// 開いているピッカーは、外した添付をピッカーの選択から足し直されないよう、`discardDraft()`と同じく閉じる。
    /// - Parameter account: 投稿するアカウント。nilなら今のアカウントで書く。引用元は、そのアカウントのサーバーの投稿を渡す。
    func quote(_ status: Status, as account: ComposeAccount<UIImage>? = nil) {
        guard model.switchAccount(to: account) else { return }
        if model.hasQuoteConflicts {
            mediaPicker?.close(notifiesWillClose: true)
        }
        model.setQuoteTarget(status)
        update()
        beginEditing()
    }

    /// 本文の5行の上限を外して、本文に合わせた高さまで広げる。広げていれば、本文の5行の上限がある高さに戻す。
    /// 本文がチューニングの最低の行数より短ければ、その行数の高さまで広げ、書き足す行の場所を先に取る。
    /// - Parameter byUser: 使う人が選択して広げたか。違和感レポートに残す操作の記録には、自動で広げたときを入れない。
    private func toggleExpanded(byUser: Bool = true) {
        isExpanded.toggle()
        if isExpanded, byUser {
            UserAction.expandCompose.record()
        }
        logger.info("compose: \(self.isExpanded ? "expand" : "collapse", privacy: .public)")
        let generation = beginExpansionChange()
        UIView.animate(withDuration: tuning.value(of: TuningCatalog.composeExpandDuration), delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.applyExpandedLayout()
            self.host?.view.layoutIfNeeded()
            // 5行の高さに戻すと、本文が先頭に戻ってカーソルが隠れることがあるため、カーソルの行を見せる。
            self.textView.scrollRangeToVisible(self.textView.selectedRange)
            // 補完の候補のリストも、同じ動きで、動いたあとの欄と打っている行の位置へ動かす（広げて欄の上に場所がなくなれば打っている行の下へ、戻すと欄の上へ）。
            // 動き終わってから置き直すと、動きの間、広げるときは欄の上端に付いて画面の外へ押し出され、戻すときは上端に取り残された。
            // 上で並べ直した時点で、欄と打っている行の位置は動いたあとの値になっている。
            // 候補のリストの指定は、上の並べ直しの途中（欄が動いたコールバック）で切り替わることがあり、その回の並べ直しには反映されない。
            // 決め直したうえで並べ直しをはっきり求め、この動きの中で候補のリストを動かす。
            self.layoutCompletionListIfShown()
            self.host?.view.setNeedsLayout()
            self.host?.view.layoutIfNeeded()
        } completion: { _ in
            self.endCollapse(generation: generation)
            // 戻したあとに本文の高さが決め直されると欄の高さも変わるので、置き直す。
            self.layoutCompletionListIfShown()
        }
    }

    /// 広げるか戻すかを決めたあと、動かす前に呼ぶ。戻すときは、動き終わるまで本文をスクロールできるままにする。
    private func beginExpansionChange() -> Int {
        expansionGeneration += 1
        isCollapsingFromExpanded = !isExpanded
        return expansionGeneration
    }

    /// 戻す動きが終わったら、本文の長さに合わせて、伸ばすかスクロールするかを決め直す。
    private func endCollapse(generation: Int) {
        guard generation == expansionGeneration, isCollapsingFromExpanded else { return }
        isCollapsingFromExpanded = false
        textDidChange()
    }

    /// 広げている間は、本文に合わせて上のセーフエリアの上端まで伸ばし、超えたら中でスクロールする。
    private func applyExpandedLayout() {
        expandedTop?.isActive = isExpanded || limitsBarTopForPoll
        expandButton.configuration?.image = UIImage(systemName: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        expandButton.accessibilityLabel = ComposeTexts.expandToggle(isExpanded: isExpanded)
        expandButton.largeContentTitle = expandButton.accessibilityLabel
        textDidChange()
    }

    /// ペーストか共有で入れたURLの後ろに文字が続いていれば、シートで改行を入れるか聞いてから送る。決まりはdocs/compose.mdの「URLの後ろに続いた文字」にある。
    private func submit() {
        // ペーストした文字を読み終える前に判定すると、URLの後ろに続いた文字を見逃すため、読み終えてから判定する。
        // 待っている間に下書きを捨てるか本文を入れ替えたら、選択したときの下書きはもうないので送らない。
        guard readingPastedTexts.isEmpty else {
            let token = model.insertedTextToken
            model.tasks.run(.action) { [weak self] in
                while let reading = self?.readingPastedTexts.values.first {
                    await reading.value
                }
                guard let self else { return }
                guard model.insertedTextToken == token else {
                    logger.info("compose: draft replaced while reading pasted text; not posting")
                    return
                }
                submit()
            }
            return
        }
        guard model.canPost, let prompt = ExtendedURLPrompt(model.extendedURLs, scheduling: model.scheduledAt != nil) else {
            send()
            return
        }
        guard !isPresentingAlert, let presenter = presenterForErrors, canPresent(on: presenter, retrying: { $0.submit() }) else { return }
        logger.info("compose: asking about extended urls (count=\(prompt.lines.count))")
        let sheet = ExtendedURLSheet(prompt: prompt, timing: ExtendedURLTiming(tuning: tuning)) { [weak self] choice in
            guard let self else { return }
            if choice == .separate {
                model.separateExtendedURLs()
                // 続いた文字を1文字ずつ数え直して上限を超えたら、送らずに書いている欄に戻す。
                guard model.canPost else {
                    logger.info("compose: separated urls exceed the limit")
                    return
                }
            }
            send()
        } onClose: { [weak self] in
            self?.alertDidClose()
        } onDismissed: { [weak self] in
            // 選択してすぐ送るので、送るのが閉じている途中に失敗すると、失敗のアラートを出せない。閉じ終えてから出し直す。
            self?.presentErrorIfNeeded()
        }
        sheet.measure(width: presenter.view.bounds.width)
        // 本物の投稿欄は見せなくてよいので、バーは留めず、キーボードと一緒に下げる。下がるキーボードと上がるシートが入れ替わって見えるようにするため。
        presentKeepingInput(sheet, from: presenter, holdsBar: false)
    }

    private func send() {
        model.tasks.run(.action) { [weak self] in
            // ペーストしたファイルを添付に回すか決まる前に送ると、画像のない投稿になるため、決まるのを待ってから送る。
            while let resolving = self?.resolvingPastedFiles.values.first {
                await resolving.value
            }
            guard let self else { return }
            addPendingPastedMedia()
            // 添付の準備を待つ間にシートで選び直せないよう、選択したらメディアを選ぶシートを閉じる。決まりはdocs/compose.mdの「メディアの準備を待って送る」にある。
            if model.canPost {
                mediaPicker?.close(notifiesWillClose: true)
            }
            await model.submit()
        }
    }

    // MARK: - ＋のメニュー

    /// ＋のメニューの項目。設定の区切り線で分けたグループごとに、区切って並べる。
    private func addMenuElements() -> [UIMenuElement] {
        (toolPlacement?.menu ?? []).map { UIMenu.group($0.items.map(menuAction(for:)), row: $0.row) }
    }

    /// 設定と同じ、投稿欄のボタンの並びを変える画面をモーダルビューで出す。書いている途中なら、閉じたあとにキーボードを戻す。
    /// 開いている間は、キーボードを閉じても書いている状態を解かない。添付のビューアと同じ扱い。
    private func presentToolLayoutSettings() {
        guard let host else { return }
        // ほかの画面が閉じていく途中は、その画面を出していた画面にまだ次のモーダルビューを出せず、出そうとしても出ない。
        // 開いた扱いだけが残ると、以後キーボードを閉じても欄がカプセルに戻らなくなるため、閉じ終えてから、そのときの状態で出し直す。
        let presenter = topPresenter(from: host)
        guard canPresent(on: presenter, retrying: { $0.presentToolLayoutSettings() }) else { return }
        let resumesEditing = isEditing
        logger.info("compose: present tool layout settings (editing=\(resumesEditing))")
        isShowingToolLayoutSettings = resumesEditing
        resignInput()
        let sheet = ComposeToolLayoutSheet(settings: settings) { [weak self] in
            self?.toolLayoutSettingsDidClose(resumesEditing: resumesEditing)
        }
        presenter.present(sheet, as: .screen(.compose(.tools)), animated: true)
        // それでも出せなかったら、開いた扱いを取り消してキーボードを戻す。
        guard presenter.presentedViewController !== sheet else { return }
        logger.error("compose: tool layout settings could not be presented")
        isShowingToolLayoutSettings = false
        if resumesEditing {
            focusLastInput()
        }
    }

    private func toolLayoutSettingsDidClose(resumesEditing: Bool) {
        logger.info("compose: tool layout settings closed")
        isShowingToolLayoutSettings = false
        // 開く途中や閉じる途中で、失敗を知らせられなかったら、ここで知らせる。
        defer { presentErrorIfNeeded() }
        guard resumesEditing, isEditing else { return }
        refocusAfterClosing()
    }

    private func menuAction(for item: ComposeToolItem) -> UIMenuElement {
        switch item {
        case .account:
            return accountMenu()
        case .visibility:
            // 選んでいる公開範囲が分かるよう、サブメニューの項目に今の値を添える。
            return visibilityMenu(title: item.title, subtitle: model.visibilityOption.title, image: UIImage(systemName: model.visibilityOption.symbolName))
        case .customize:
            return UIAction(title: item.title, image: UIImage(systemName: item.symbolName)) { [weak self] _ in
                self?.presentToolLayoutSettings()
            }
        case .expand:
            return UIAction(title: isExpanded ? ComposeTexts.collapse : item.title, image: UIImage(systemName: isExpanded ? "arrow.down.right.and.arrow.up.left" : item.symbolName)) { [weak self] _ in
                self?.toggleExpanded()
            }
        case .media:
            // シートを出している間は、同じ項目でシートを閉じてキーボードに戻れるようにする。
            let action = mediaPicker == nil
                ? UIAction(title: item.title, image: UIImage(systemName: item.symbolName)) { [weak self] _ in self?.toggleMediaPicker() }
                : UIAction(title: ComposeTexts.backToKeyboard, image: UIImage(systemName: "keyboard")) { [weak self] _ in self?.toggleMediaPicker() }
            if mediaPicker == nil, !model.canAttachMedia {
                action.attributes = .disabled
                if model.quoteTarget != nil {
                    action.subtitle = ComposeTexts.unavailableWithQuote
                } else if model.poll != nil {
                    action.subtitle = ComposeTexts.unavailableWithPoll
                }
            }
            return action
        case .poll:
            let action = UIAction(title: item.title, image: UIImage(systemName: item.symbolName), state: model.poll != nil ? .on : .off) { [weak self] _ in
                self?.togglePoll()
            }
            if model.poll == nil, !model.canAddPoll {
                action.attributes = .disabled
                action.subtitle = model.editedStatus != nil ? ComposeTexts.unavailableInEdit : model.quoteTarget != nil ? ComposeTexts.unavailableWithQuote : ComposeTexts.unavailableWithMedia
            }
            return action
        case .schedule:
            let action = UIAction(title: item.title, image: UIImage(systemName: item.symbolName), state: model.scheduledAt != nil ? .on : .off) { [weak self] _ in
                self?.toggleSchedule()
            }
            if model.scheduledAt == nil, !model.canSchedule {
                action.attributes = .disabled
                action.subtitle = ComposeTexts.unavailableInEdit
            }
            return action
        case .language:
            // 選んでいる言語が分かるよう、名前を添える。
            return UIAction(title: item.title, subtitle: languageName(model.language), image: UIImage(systemName: item.symbolName)) { [weak self] _ in
                self?.presentLanguagePicker()
            }
        case .spoiler:
            // 添付があれば、注意書きの欄を出すと閲覧注意にもなることを添える。
            let action = UIAction(title: item.title, image: UIImage(systemName: item.symbolName), state: model.showsSpoiler ? .on : .off) { [weak self] _ in
                self?.toggleSpoiler()
            }
            if !model.attachments.isEmpty {
                action.subtitle = ComposeTexts.spoilerMarksMediaSensitive
            }
            return action
        case .linkTitle:
            let actions = linkTitleActions()
            guard !actions.isEmpty else {
                // URLがなくても項目を消さず、無効で出す。選択しようとしている間に、メニューの並びがずれないようにするため。
                return UIAction(title: item.title, subtitle: ComposeTexts.noURLInText, image: UIImage(systemName: item.symbolName), attributes: .disabled) { _ in }
            }
            // VoiceOverでは、光るURLを探して選択するのが難しいため、URLをサブメニューで選ばせる。
            if UIAccessibility.isVoiceOverRunning {
                return UIMenu(title: item.title, image: UIImage(systemName: item.symbolName), children: actions)
            }
            return UIAction(title: item.title, image: UIImage(systemName: item.symbolName), state: linkTitleEffects.isSelecting ? .on : .off) { [weak self] _ in
                self?.toggleLinkSelection()
            }
        case .mention, .hashtag:
            return UIAction(title: item.title, image: UIImage(systemName: item.symbolName)) { [weak self] _ in
                self?.insertMark(item)
            }
        case .customEmoji:
            return emojiSheet != nil
                ? UIAction(title: ComposeTexts.backToKeyboard, image: UIImage(systemName: "keyboard")) { [weak self] _ in self?.toggleEmojiPalette() }
                : UIAction(title: item.title, image: UIImage(systemName: item.symbolName)) { [weak self] _ in self?.toggleEmojiPalette() }
        case .discardDraft:
            return UIAction(title: item.title, image: UIImage(systemName: item.symbolName), attributes: model.canDiscardDraft ? .destructive : [.destructive, .disabled]) { [weak self] _ in
                self?.confirmDiscardingDraft()
            }
        }
    }

    /// 編集では公開範囲を変えられないため、今の範囲にチェックマークを付けたまま、どれも無効にする。
    /// 編集中と、引用元より広い範囲は、選べない形で並べる。
    /// 引用できる人を選べるときは、選んでもメニューを閉じない。公開範囲と引用できる人を続けて選べるようにするため。
    /// サーバー独自の公開範囲は、Mastodonの4つの後ろに並べる。サークルやリストは、選ぶ送り先をサブメニューに並べる（docs/custom-visibility.md）。
    private func visibilityActions() -> [UIMenuElement] {
        let keepsPresented = model.shownQuotePolicy != nil
        let chosen = model.draft.needsVisibilityChoice ? nil : model.visibility
        let standard: [UIMenuElement] = VisibilityOption.choices.map { choice in
            var attributes: UIMenuElement.Attributes = model.canChoose(choice.visibility) ? [] : .disabled
            if keepsPresented { attributes.insert(.keepsMenuPresented) }
            return UIAction(title: choice.title, image: UIImage(systemName: choice.symbolName), attributes: attributes, state: choice.visibility == chosen ? .on : .off) { [weak self] _ in
                self?.model.choose(choice.visibility)
                self?.refreshVisibleVisibilityMenu()
            }
        }
        let custom = model.customVisibilities
        let extra: [UIMenuElement] = custom.choices.map { choice in
            let option = VisibilityOption(choice, dialect: custom.dialect)
            let isChosen = option.visibility == chosen
            if let kind = choice.destinationKind {
                return destinationMenu(kind: kind, option: option, isChosen: isChosen)
            }
            var attributes: UIMenuElement.Attributes = model.canChoose(option.visibility) ? [] : .disabled
            if keepsPresented { attributes.insert(.keepsMenuPresented) }
            return UIAction(title: option.title, image: UIImage(systemName: option.symbolName), attributes: attributes, state: isChosen ? .on : .off) { [weak self] _ in
                self?.model.choose(option.visibility)
                self?.refreshVisibleVisibilityMenu()
            }
        }
        return standard + extra
    }

    /// サークルやリストを選ぶサブメニュー。開いたときに、書いているアカウントのサーバーから読む。
    private func destinationMenu(kind: AudienceDestination.Kind, option: VisibilityOption, isChosen: Bool) -> UIMenu {
        let chosenID = isChosen ? model.draft.destination?.id : nil
        let canChoose = model.canChoose(option.visibility)
        let loader = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { return completion([]) }
            logger.info("compose: loading audience destinations")
            // サブメニューを開いた操作で読むので、使う人の操作として送る。
            let started = model.tasks.run(.action) { [weak self] in
                guard let self else { return completion([]) }
                let destinations: [AudienceDestination]
                do {
                    destinations = try await model.audienceDestinations(kind)
                } catch {
                    logger.error("compose: audience destinations load failed: \(SciaLog.describe(error), privacy: .public)")
                    return completion([UIAction(title: ComposeTexts.destinationsLoadFailed, attributes: .disabled) { _ in }])
                }
                logger.info("compose: audience destinations loaded: \(destinations.count, privacy: .public)")
                guard !destinations.isEmpty else {
                    return completion([UIAction(title: ComposeTexts.destinationsEmpty(kind), attributes: .disabled) { _ in }])
                }
                completion(destinations.map { destination in
                    UIAction(title: destination.name ?? "", attributes: canChoose ? [] : .disabled, state: destination.id == chosenID ? .on : .off) { [weak self] _ in
                        guard let self else { return }
                        model.choose(option.visibility, destinationKind: kind)
                        model.chooseDestination(destination)
                        update()
                    }
                })
            }
            if started == nil {
                logger.error("compose: audience destinations load not started")
                completion([UIAction(title: ComposeTexts.destinationsLoadFailed, attributes: .disabled) { _ in }])
            }
        }
        return UIMenu(title: option.title, subtitle: isChosen ? model.draft.destination?.name : nil, image: UIImage(systemName: option.symbolName), children: [loader])
    }

    /// 公開範囲のメニュー。公開範囲の下に、引用できる人を区切って並べる。決まりはdocs/quote.mdの「投稿欄で選ぶ」にある。
    private func visibilityMenu(title: String, subtitle: String? = nil, image: UIImage? = nil) -> UIMenu {
        let visibility = UIMenu(options: .displayInline, children: visibilityActions())
        let sections = [visibility] + [localOnlyMenu(), quotePolicyMenu()].compactMap(\.self)
        return UIMenu(title: title, subtitle: subtitle, image: image, identifier: Self.visibilityMenuIdentifier, children: sections)
    }

    /// ローカル限定のオン・オフ。受け付けるサーバーのアカウントでだけ、公開範囲の下に区切って並べる（docs/custom-visibility.mdの「ローカル限定」）。
    /// 公開範囲と組み合わせて選ぶので、選んでもメニューを閉じない。
    private func localOnlyMenu() -> UIMenu? {
        guard model.showsLocalOnly else { return nil }
        let isOn = model.isLocalOnly
        let attributes: UIMenuElement.Attributes = model.canChooseLocalOnly ? .keepsMenuPresented : .disabled
        let action = UIAction(title: ComposeTexts.localOnly, image: UIImage(systemName: VisibilityOption.localOnlySymbolName), attributes: attributes, state: isOn ? .on : .off) { [weak self] _ in
            self?.model.setLocalOnly(!isOn)
            self?.refreshVisibleVisibilityMenu()
        }
        return UIMenu(options: .displayInline, children: [action])
    }

    private static let visibilityMenuIdentifier = UIMenu.Identifier("net.mizle.scia.compose.visibility")

    /// 引用できる人の選択肢。引用に対応していないサーバーと、既定をまだ読めていない間はnilで、並べない。
    /// 公開範囲で「自分のみ」に決まっている間は、「自分のみ」を選んだ形で、選べなくして理由を添える。
    private func quotePolicyMenu() -> UIMenu? {
        guard let shown = model.shownQuotePolicy else { return nil }
        let attributes: UIMenuElement.Attributes = model.canChooseQuotePolicy ? .keepsMenuPresented : .disabled
        let actions = QuotePolicy.allCases.map { policy in
            UIAction(title: policy.title, image: UIImage(systemName: policy.symbolName), attributes: attributes, state: policy == shown ? .on : .off) { [weak self] _ in
                self?.model.choose(quotePolicy: policy)
                self?.refreshVisibleVisibilityMenu()
            }
        }
        // 理由は項目のサブタイトルにしない。開いたままのメニューで行の高さが変わると、メニューが伸びて下が投稿欄に隠れるため。
        return UIMenu(title: ComposeTexts.quotePolicyMenuTitle(isFixed: model.quotePolicyFixedReason != nil), options: .displayInline, children: actions)
    }

    /// 開いたままの公開範囲のメニューを、選んだあとの状態に再描画する。選んでも閉じないので、チェックマークと選べるかを開いたまま合わせる。
    private func refreshVisibleVisibilityMenu() {
        for button in [visibilityButton, addButton] {
            button.contextMenuInteraction?.updateVisibleMenu { [weak self] visible in
                guard let self, visible.identifier == Self.visibilityMenuIdentifier else { return visible }
                return visibilityMenu(title: visible.title, subtitle: visible.subtitle, image: visible.image)
            }
        }
    }

    /// 引用符のバッジを`button`に重ねる。選択してもボタンのメニューが開くよう、触れたものを受けない。
    /// - Parameter above: ボタンのアイコンの右上に置くならtrue、右下に置くならfalse。
    private func makeQuotePolicyBadge(on button: UIButton, above: Bool) -> TintSymbolBadge {
        let badge = TintSymbolBadge(symbolName: QuotePolicy.badgeSymbolName, surface: .glass)
        badge.isUserInteractionEnabled = false
        badge.isAccessibilityElement = false
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(badge)
        let center = button.imageView ?? button
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: button.centerXAnchor, constant: 2),
            above ? badge.bottomAnchor.constraint(equalTo: center.centerYAnchor, constant: -2) : badge.topAnchor.constraint(equalTo: center.centerYAnchor, constant: 2),
        ])
        return badge
    }

    /// 既定と違う引用できる人を選んでいる間、引用符のバッジを見せる。公開範囲の項目がツールバーにあればそのボタンに、＋の中にあれば＋に付ける。
    private func updateQuotePolicyIndicators() {
        let differs = model.choosesNonDefaultQuotePolicy
        let inRow = toolPlacement?.row.contains(.visibility) == true
        visibilityQuoteBadge.isHidden = !(differs && inRow)
        addQuoteBadge.isHidden = !(differs && !inRow && toolPlacement?.showsAddButton == true)
    }

    /// ＋に付ける言語と引用できる人のバッジを入れ直し、出しているバッジの分を＋の読み上げの値に並べる。
    /// 片方のバッジだけを入れ直すと、＋の読み上げの値からもう片方が落ちるため、＋の値はここでだけ入れる。
    private func updateAddButtonIndicators() {
        updateLanguageIndicators()
        updateQuotePolicyIndicators()
        let values = [
            languageBadge.isHidden ? nil : ComposeTexts.languageValue(languageName(model.language)),
            addQuoteBadge.isHidden ? nil : model.shownQuotePolicy.map { ComposeTexts.quotePolicyValue($0.title) },
        ].compactMap { $0 }
        addButton.accessibilityValue = values.isEmpty ? nil : values.joinedAsTextList
    }

    private func toggleSpoiler() {
        setSpoilerShown(!model.showsSpoiler)
    }

    /// 予約の行を出すか、外してすぐ投稿する下書きに戻す。
    private func toggleSchedule() {
        if model.scheduledAt != nil {
            logger.info("compose: schedule removed")
            model.removeSchedule()
        } else {
            guard model.canSchedule else { return }
            logger.info("compose: schedule added")
            model.addSchedule()
        }
        update()
    }

    /// 予約の日時を選ぶシートを重ねる。書いている途中なら、閉じたあとにキーボードを戻す。
    /// 開いている間は、キーボードを閉じても書いている状態を解かない。並びを変える画面と同じ扱い。
    private func presentScheduleDatePicker() {
        guard let host, let scheduledAt = model.scheduledAt, !model.isPosting else { return }
        // 並びを変える画面と同じく、ほかの画面が閉じていく途中は出せないので、閉じ終えてから出し直す。
        let presenter = topPresenter(from: host)
        guard canPresent(on: presenter, retrying: { $0.presentScheduleDatePicker() }) else { return }
        let resumesEditing = isEditing
        logger.info("compose: present schedule date picker (editing=\(resumesEditing))")
        isShowingScheduleDatePicker = resumesEditing
        resignInput()
        let sheet = ScheduleDateSheet(title: ComposeTexts.scheduleDate, date: scheduledAt, minimumDate: model.earliestScheduleDate, confirmTitle: ComposeTexts.done) { [weak self] date in
            self?.model.setScheduledDate(date)
        } onClose: { [weak self] in
            self?.scheduleDatePickerDidClose(resumesEditing: resumesEditing)
        }
        presenter.present(sheet, as: .screen(.compose(.schedule)), animated: true)
        guard presenter.presentedViewController !== sheet else { return }
        logger.error("compose: schedule date picker could not be presented")
        isShowingScheduleDatePicker = false
        if resumesEditing {
            focusLastInput()
        }
    }

    private func scheduleDatePickerDidClose(resumesEditing: Bool) {
        logger.info("compose: schedule date picker closed")
        isShowingScheduleDatePicker = false
        guard resumesEditing, isEditing else { return }
        refocusAfterClosing()
    }

    /// 言語を選ぶシートを重ねる。書いている途中なら、閉じたあとにキーボードを戻す。予約の日時のシートと同じ扱い。
    private func presentLanguagePicker() {
        guard let host, !model.isPosting else { return }
        let presenter = topPresenter(from: host)
        guard canPresent(on: presenter, retrying: { $0.presentLanguagePicker() }) else { return }
        let resumesEditing = isEditing
        logger.info("compose: present language picker (editing=\(resumesEditing))")
        isShowingLanguagePicker = resumesEditing
        resignInput()
        // 編集では「サーバーに任せる」を出さない。言語を送らなければ、サーバーは今の言語を残すので、選んだとおりにならないため。
        let picker = PostingLanguagePicker(defaultCode: model.defaultLanguage, selectedCode: model.language, recentCodes: languages.recent?.codes ?? [], offersServerDecision: model.editedStatus == nil, load: languages.load)
        let sheet = PostingLanguageSheet(picker: picker) { [weak self] row in
            guard let self else { return }
            logger.info("compose: language chosen")
            let code = row.code
            if let code {
                languages.recent?.record(code)
                chosenLanguageNames[code] = row.name
            }
            model.choose(language: code)
            update()
        } onClose: { [weak self] in
            self?.languagePickerDidClose(resumesEditing: resumesEditing)
        }
        presenter.present(sheet, as: .screen(.compose(.language)), animated: true)
        guard presenter.presentedViewController !== sheet else { return }
        logger.error("compose: language picker could not be presented")
        isShowingLanguagePicker = false
        if resumesEditing {
            focusLastInput()
        }
    }

    private func languagePickerDidClose(resumesEditing: Bool) {
        logger.info("compose: language picker closed")
        isShowingLanguagePicker = false
        guard resumesEditing, isEditing else { return }
        refocusAfterClosing()
    }

    /// 投票の欄を出して最初の選択肢を書き始めるか、外して本文に戻る。外すと書いた選択肢も捨てる。
    private func togglePoll() {
        guard model.poll == nil else {
            logger.info("compose: poll removed")
            model.removePoll()
            update()
            return
        }
        guard model.canAddPoll else { return }
        logger.info("compose: poll added")
        model.addPoll()
        // モデルの変更が画面に届くのは少しあとなので、欄を出してからフォーカスを移す。
        update()
        // 前に外した投票の欄を折りたたんだままだと、隠れた入力欄にはフォーカスを移せないため、開いておく。
        setPollFolded(false, animated: false)
        guard let first = pollEditor.fields.first else { return }
        lastFocusedInput = first
        if let bottomSheet {
            bottomSheet.close(notifiesWillClose: true)
        } else {
            first.becomeFirstResponder()
        }
    }

    /// 下書きの選択肢を書き換えたあとに呼ぶ。書くと欄が増えたり、後ろの空の欄が詰められたりする。
    /// 詰められる欄にフォーカスがあると、欄が画面から外れた時点で書き終えたとして投稿欄が閉じるため、詰める前に、残る最後の欄へフォーカスを移す。
    /// 絵文字ピッカーを出している間は欄がフォーカスを持たないが、シートで入れる先は最後に書いていた欄なので、それも残る最後の欄へ移す。
    /// 移さないと、詰めた欄がなくなったとして、入れる先が本文に替わる。
    private func pollOptionsDidChange() {
        let fields = pollEditor.fields
        let count = model.poll?.options.count ?? 0
        if count > 0 {
            if let focused = fields.firstIndex(where: \.isFirstResponder), focused >= count {
                fields[count - 1].becomeFirstResponder()
            }
            if let remembered = fields.firstIndex(where: { $0 === lastFocusedInput }), remembered >= count {
                lastFocusedInput = fields[count - 1]
            }
        }
        // フォーカスを移してから、画面の更新を待たずに欄の数を合わせる。待つと、書いてすぐReturnキーを入力したときに次の欄がまだなく、本文へ移ってしまった。
        applyPollEditorContent(animatesRows: true)
    }

    /// 投票の欄を、下書きの投票に合わせる。投票がなければ何もしない。
    /// `animatesRows`なら、選択肢の欄が増減したときに、投稿欄の高さを動きの中で変える。次の並べ直しに任せると、欄の上端が1行分一度に飛ぶため。
    private func applyPollEditorContent(animatesRows: Bool = false) {
        guard let poll = model.poll else { return }
        // 視差効果を減らす設定や、画面に出ていないときは、動かさずに次の並べ直しに任せる。
        let animates = animatesRows && !UIAccessibility.isReduceMotionEnabled && host?.view.window != nil
        let showsMotion = !UIAccessibility.isReduceMotionEnabled && host?.view.window != nil
        let changed = pollEditor.apply(ComposePollEditor.Content(
            poll: poll,
            expiryChoices: PollDraft.expiryChoices(within: model.pollLimits)
        ), animatesRows: animates, settingsDuration: showsMotion ? tuning.value(of: TuningCatalog.composePollSettingDuration) : 0)
        guard changed, animates, let host else { return }
        var leaving: [UIView] = []
        UIView.animateSpring(duration: tuning.value(of: TuningCatalog.composePollOptionDuration), in: host.view) {
            leaving = self.pollEditor.revealRowChanges()
            host.view.layoutIfNeeded()
            self.layoutCompletionListIfShown()
            host.view.layoutIfNeeded()
        } completion: {
            self.pollEditor.finishRowChanges(leaving)
        }
    }

    /// 投票の欄の入力欄とボタンを、下書きにつなぐ。入力欄は本文や注意書きと同じく、フォーカスと補完をここで扱う。
    private func configurePollEditor() {
        pollEditor.onMakeField = { [weak self] field in
            guard let self else { return }
            // 本文と同じく、自分の文で言語が分からないため、設定の字形で描く。
            field.followGlyphLanguage(of: settings)
            field.delegate = self
            field.onSubmit = { [weak self] in self?.submit() }
            field.completionKeys = completionKeys()
            field.addAction(UIAction { [weak self, weak field] _ in
                guard let self, let field, pollFieldIndex(of: field) != nil else { return }
                inputDidChange(field)
                textCompletion.textDidChange(in: field)
            }, for: .editingChanged)
        }
        // 送っている間は、送った下書きと食い違わないよう、文字と同じく設定も変えない。
        pollEditor.onSetExpiry = { [weak self] seconds in
            guard let self, !model.isPosting else { return }
            model.poll?.expiresIn = seconds
        }
        pollEditor.onSetMultiple = { [weak self] multiple in
            guard let self, !model.isPosting else { return }
            model.poll?.multiple = multiple
        }
        pollEditor.onSetHidesTotals = { [weak self] hides in
            guard let self, !model.isPosting else { return }
            model.poll?.hidesTotals = hides
        }
        pollEditor.onRemovePoll = { [weak self] in self?.togglePoll() }
        pollEditor.onUnfold = { [weak self] in self?.unfoldPoll() }
    }

    // MARK: - 投票の欄を折りたたむ

    /// 投票の欄を出して本文か注意書きを書いているとき、欄を全部出すと本文に最低の行数も残らないなら、選択肢の欄と設定の行を1行に折りたたむ。
    /// 選択肢の入力欄に移ったら開く。iPhone SEのような小さい画面で、返信先や予約の行と投票の欄を出すと、本文がほぼ0の高さまで潰れて打てなかったため。
    /// 今の高さではなく、開いたときに要る高さで決める。今の高さで決めると、たたむと収まって開き、開くと収まらずにたたむ、を繰り返すため。
    private func updatePollFolding() {
        guard isEditing, model.poll != nil else { return }
        if pollEditor.fields.contains(where: \.isFirstResponder) {
            setPollFolded(false, animated: true)
        } else if textView.isFirstResponder || spoilerField.isFirstResponder {
            setPollFolded(pollNeedsFolding(), animated: true)
        }
        // シートやビューアのためにキーボードを閉じている間は、今のままにする。戻ったときに欄が替わって見えないようにするため。
    }

    /// 並べ直しを終えてから、投票の欄を折りたたむかを決め直す。
    private func updatePollFoldingAfterLayout() {
        guard !isPollFoldingScheduled else { return }
        isPollFoldingScheduled = true
        Task(.withoutRequests) { @MainActor [weak self] in
            self?.isPollFoldingScheduled = false
            self?.updatePollFolding()
        }
    }

    /// 投票の欄を開いたまま本文に最低の行数を残すと、投稿欄が上のセーフエリアからキーボード（なければタブバー）の上までに収まらない。
    private func pollNeedsFolding() -> Bool {
        guard let host, let restingGuide else { return false }
        let width = stack.bounds.width
        guard width > 0 else { return false }
        let others = stack.arrangedSubviews.filter { !$0.isHidden && $0 !== textView && $0 !== pollEditor }
        let othersHeight = others.reduce(0) { $0 + Self.fittingHeight(of: $1, width: width) }
        let minBody = textHeight(lines: tuning.value(of: TuningCatalog.composePollFoldMinBodyLines))
        let needed = stackTop.constant - stackBottom.constant + othersHeight + stack.spacing * CGFloat(others.count + 1)
            + minBody + pollEditor.unfoldedHeight(width: width)
        let bottom = min(restingGuide.layoutFrame.maxY, host.view.bounds.maxY - currentKeyboardHeight) - barSpacing
        let available = bottom - host.view.safeAreaLayoutGuide.layoutFrame.minY
        return needed > available
    }

    private static func fittingHeight(of view: UIView, width: CGFloat) -> CGFloat {
        view.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
    }

    /// 投票の欄を折りたたむか開く。投稿欄の高さを、ほかの行の出し入れと同じく動きの中で変える。
    private func setPollFolded(_ folded: Bool, animated: Bool) {
        guard folded != pollEditor.isFolded else { return }
        logger.info("compose: poll \(folded ? "folded" : "unfolded", privacy: .public)")
        guard animated, let host, host.view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
            pollEditor.setFolded(folded)()
            return
        }
        var finish = {}
        UIView.animateSpring(duration: tuning.value(of: TuningCatalog.composePollFoldDuration), in: host.view) {
            finish = self.pollEditor.setFolded(folded)
            host.view.layoutIfNeeded()
            self.layoutCompletionListIfShown()
            host.view.layoutIfNeeded()
        } completion: {
            finish()
        }
    }

    /// 折りたたんだ1行を選択したら、開いて、まだ書いていない最初の選択肢（なければ最後の選択肢）に書き始める。
    private func unfoldPoll() {
        setPollFolded(false, animated: true)
        let fields = pollEditor.fields
        guard let field = fields.first(where: { ($0.text ?? "").isEmpty }) ?? fields.last else { return }
        field.becomeFirstResponder()
    }

    // MARK: - リンクにタイトルを付ける

    /// 本文のURLを、出てくる順に1つずつ選ぶ項目。URLがなければ空。VoiceOverで使う。選んだURLは、最初の1か所を置き換える。
    private func linkTitleActions() -> [UIMenuElement] {
        LinkTitling.urls(in: textView.text).map { url in
            UIAction(title: url) { [weak self] _ in
                guard let self, let occurrence = LinkTitling.occurrence(of: url, nearestTo: nil, in: textView.text) else { return }
                addLinkTitle(to: occurrence)
            }
        }
    }

    private lazy var linkTitleEffects: LinkTitleEffects = {
        let effects = LinkTitleEffects(textView: textView, tuning: tuning)
        effects.onSelect = { [weak self] occurrence in
            self?.linkTitleEffects.endSelecting(reason: "selected")
            self?.addLinkTitle(to: occurrence)
        }
        return effects
    }()

    /// 本文のURLをハイライトして選ばせる。ハイライトしている間に選択したら、やめる。URLが1つだけなら、選ばせずに読み始める。
    private func toggleLinkSelection() {
        guard !linkTitleEffects.isSelecting else {
            linkTitleEffects.endSelecting(reason: "toggled")
            return
        }
        let occurrences = LinkTitling.occurrences(in: textView.text)
        if occurrences.count == 1, let occurrence = occurrences.first {
            addLinkTitle(to: occurrence)
        } else {
            linkTitleEffects.beginSelecting(occurrences)
        }
    }

    /// 自分で本文を置き換えている間。入力欄のコールバックを、使う人が書き換えたものと取り違えないようにする。
    private var isReplacingLink = false

    /// タイトルを読んでいる途中のURLの数。
    private var linkTitleLoadCount = 0

    /// リンクに付けるタイトルを、どれか読んでいる途中か。
    var isLoadingLinkTitle: Bool { linkTitleLoadCount > 0 }

    /// `occurrence`のリンク先のタイトルを読み、本文のそのURLの前にタイトルを入れる。読んでいる間はURLの上にきらめきを流し、打つのは止めない。
    private func addLinkTitle(to occurrence: LinkOccurrence) {
        guard let target = URL(string: occurrence.url) else { return }
        logger.info("compose: link title requested")
        linkTitleLoadCount += 1
        onLinkTitleLoadingChange()
        let loadingID = linkTitleEffects.beginLoading(occurrence)
        let loader = PageTitleLoader(client: AppDependencies.http)
        model.tasks.run(.action) { [weak self] in
            let title: String?
            do {
                title = try await loader.title(of: target)
            } catch {
                _ = self?.linkTitleEffects.endLoading(loadingID)
                self?.linkTitleLoadCount -= 1
                // 失敗の説明には、失敗したURL（書いている投稿に貼ったリンク）が入るため、種類だけを残す。
                self?.logger.error("compose: link title failed: \(SciaLog.describe(error), privacy: .public)")
                self?.onLinkTitleFailed(.unreadable(error))
                return
            }
            guard let self else { return }
            let current = linkTitleEffects.endLoading(loadingID) ?? occurrence
            linkTitleLoadCount -= 1
            guard let title = LinkTitling.normalizedTitle(title) else {
                logger.info("compose: link title missing")
                onLinkTitleFailed(.noTitle)
                return
            }
            replaceLink(current, title: title)
            onLinkTitleLoadingChange()
        }
    }

    /// 読み終えた時点の本文で同じURLを探し直し、選択した場所にいちばん近いものを置き換える。読んでいる間にURLが消されたか、投稿を送り始めていれば何もしない。
    /// 入力欄の`replace`で入れ、取り消し（シェイクや⌘Z）で戻せるようにする。カーソルは、置き換えた範囲より後ろにあれば増えた分だけずらす。
    private func replaceLink(_ occurrence: LinkOccurrence, title: String) {
        guard !model.isPosting,
              let replacement = LinkTitling.replacement(of: occurrence.url, title: title, in: textView.text, nearestTo: occurrence.range.lowerBound)
        else {
            logger.info("compose: link title not applied (posting=\(self.model.isPosting))")
            return
        }
        linkTitleEffects.morph(replacement) { [weak self] in
            self?.applyLinkReplacement(replacement)
        }
    }

    /// ユーザーのメニューの「メンション」。書き始めて、カーソルの位置に`@acct`を入れる。下書きと返信先はそのまま残す。
    /// 送っている間は本文を変えられないため、何もしない。
    /// - Parameter account: 投稿するアカウント。nilなら今のアカウントで書く。`acct`は、そのアカウントのサーバーから見たハンドルを渡す。
    func mention(_ acct: String, as account: ComposeAccount<UIImage>? = nil) {
        guard model.prepareInsertion(as: account) else {
            logger.info("compose: mention not inserted")
            return
        }
        insert("@\(acct)")
    }

    /// ハッシュタグのメニューの「投稿欄に追加」。書き始めて、カーソルの位置に`#名前`を入れる。
    /// `#名前`はどのアカウントでも同じなので、ほかのアカウントで書いていても替えず、返信先や引用元も外さない。送っている間は何もしない。
    func addHashtag(_ name: String) {
        guard !model.isPosting else {
            logger.info("compose: hashtag not inserted while posting")
            return
        }
        insert("#\(name)")
    }

    /// 書き始めて、カーソルの位置に`word`（`@acct`や`#名前`）を入れる。下書き、返信先、編集中の本文はそのまま残す。
    private func insert(_ word: String) {
        beginEditing()
        let selection = textView.selectedRange
        let insertion = WordInsertion.insertion(of: word, in: textView.text, replacing: selection.location ..< selection.location + selection.length)
        let begin = textView.beginningOfDocument
        guard let start = textView.position(from: begin, offset: insertion.range.lowerBound),
              let end = textView.position(from: begin, offset: insertion.range.upperBound),
              let range = textView.textRange(from: start, to: end)
        else { return }
        textView.write(insertion.text, replacing: range)
        textView.selectedRange = NSRange(location: insertion.cursor, length: 0)
        logger.info("compose: word inserted")
        // 入力欄のコールバックが来なくても、下書きを入力欄に合わせる。
        inputDidChange(textView)
        textDidChange()
    }

    private func applyLinkReplacement(_ replacement: LinkTitleReplacement) {
        isReplacingLink = true
        defer { isReplacingLink = false }
        let begin = textView.beginningOfDocument
        guard let start = textView.position(from: begin, offset: replacement.range.lowerBound),
              let end = textView.position(from: begin, offset: replacement.range.upperBound),
              let range = textView.textRange(from: start, to: end)
        else { return }
        let selection = textView.selectedRange
        let delta = replacement.text.utf16.count - replacement.range.count
        textView.replace(range, withText: replacement.text)
        if selection.location >= replacement.range.upperBound {
            textView.selectedRange = NSRange(location: selection.location + delta, length: selection.length)
        } else if selection.location + selection.length <= replacement.range.lowerBound {
            textView.selectedRange = selection
        }
        logger.info("compose: link title applied")
        // 入力欄のコールバックが来なくても、下書きを入力欄に合わせる。
        inputDidChange(textView)
        textDidChange()
    }

    // MARK: - ツールバーに出すボタン

    /// 添付、注意書き、カスタマイズのボタン。公開範囲と展開は、＋を置く前からあるボタンをそのまま使う。
    private func makeToolButton(_ item: ComposeToolItem) -> UIButton {
        let button = MenuButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in
            switch item {
            case .media: self?.toggleMediaPicker()
            case .spoiler: self?.toggleSpoiler()
            case .poll: self?.togglePoll()
            case .schedule: self?.toggleSchedule()
            case .language: self?.presentLanguagePicker()
            case .customize: self?.presentToolLayoutSettings()
            case .linkTitle: self?.toggleLinkSelection()
            case .customEmoji: self?.toggleEmojiPalette()
            case .mention, .hashtag: self?.insertMark(item)
            case .discardDraft: self?.confirmDiscardingDraft()
            case .visibility, .expand, .account: break
            }
        })
        if item == .account {
            // 選択すると、＋のメニューの中と同じアカウントのリストを出す。開いている間に届いたアバターを差し替える。
            watchMenuIcons(of: button)
            button.showsMenuAsPrimaryAction = true
            button.menu = UIMenu(title: item.title, children: [UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.accountMenu().children ?? [])
            }])
        }
        if item == .linkTitle {
            // VoiceOverでは、選択した時点の本文のURLをメニューで選ばせる。URLがなければ、ないことだけを無効で出す。
            button.showsMenuAsPrimaryAction = UIAccessibility.isVoiceOverRunning
            button.menu = UIMenu(title: item.title, children: [UIDeferredMenuElement.uncached { [weak self] completion in
                let actions = self?.linkTitleActions() ?? []
                completion(actions.isEmpty ? [UIAction(title: ComposeTexts.noURLInText, attributes: .disabled) { _ in }] : actions)
            }])
            // 通知の列は終わらないため、投稿欄がなくなったら止める。止めないと、セッションを作り直すたびに待ち続けるTaskが残る。
            linkTitleVoiceOverObservation?.cancel()
            linkTitleVoiceOverObservation = model.tasks.run(.display) { [weak button] in
                for await _ in NotificationCenter.default.notifications(named: UIAccessibility.voiceOverStatusDidChangeNotification) {
                    button?.showsMenuAsPrimaryAction = UIAccessibility.isVoiceOverRunning
                }
            }
        }
        button.configuration?.image = UIImage(systemName: item.symbolName)
        button.configuration?.baseForegroundColor = .label
        button.accessibilityLabel = item.title
        button.isHidden = true
        return button
    }

    /// 「投稿するアカウント」のサブメニュー。今書いているアカウントにチェックを付け、サーバー名を添える。
    /// 送っている間と、編集、削除して再投稿、予約の再投稿の間は、どれも今のアカウントの投稿を指すので切り替えられない。
    private func accountMenu() -> UIMenu {
        let choices = writingAccountChoices()
        let current = choices.first(where: \.isCurrent)
        let locked = model.isPosting || model.editedStatus != nil || model.redraft != nil || model.rewritingSchedule != nil
        let actions = choices.map { choice in
            let action = UIAction(title: "@\(choice.username)", subtitle: choice.server, image: accountIcon(for: choice), state: choice.isCurrent ? .on : .off) { [weak self] _ in
                guard !choice.isCurrent else { return }
                self?.onChooseWritingAccount(choice.id)
            }
            if locked, !choice.isCurrent {
                action.attributes = .disabled
            }
            return action
        }
        let subtitle = locked && !model.isPosting ? ComposeTexts.accountLocked : current.map { "@\($0.username)" }
        return UIMenu(title: ComposeToolItem.account.title, subtitle: subtitle, image: UIImage(systemName: ComposeToolItem.account.symbolName), children: actions)
    }

    /// `button`のメニューを開いている間、届いたアバターを差し替える。
    private func watchMenuIcons(of button: MenuButton) {
        button.onMenuOpenChange = { [weak self, weak button] isOpen in
            if isOpen {
                self?.menuIcons.menuWillAppear(in: button?.window)
            } else {
                self?.menuIcons.menuWillEnd()
            }
        }
    }

    /// 「投稿するアカウント」の行のアバター。読み込み済みならそのアカウントのアバターを、タイムラインと同じ形に切り抜いて出す。
    /// まだならアイコンのプレースホルダーを出し、プロフィールと画像を読み終えたら、開いているメニューのまま差し替える。
    private func accountIcon(for choice: AccountChoice) -> UIImage {
        let side = AvatarIcon.menuSide
        let scale = bar.traitCollection.displayScale
        let appearance = settings.global.avatar
        if let url = choice.avatarURL,
           let cached = avatarImages.cachedImage(for: AvatarView.key(url: url, animates: false, side: side, scale: scale)),
           let icon = AvatarIcon.image(cached, side: side, appearance: appearance) {
            return icon
        }
        let placeholder = menuIcons.placeholder(symbolName: "person.crop.circle", side: side, traitCollection: bar.traitCollection)
        let avatarImages = avatarImages
        model.tasks.run(.display) { [weak self] in
            guard let url = await choice.loadAvatarURL(),
                  let image = try? await avatarImages.image(for: AvatarView.key(url: url, animates: false, side: side, scale: scale), retriesNow: true),
                  let icon = AvatarIcon.image(image, side: side, appearance: appearance)
            else { return }
            self?.menuIcons.setIcon(icon, for: placeholder)
        }
        return placeholder
    }

    /// ＋の右上に重ねる言語のコードのバッジ。＋のアイコンに少しかかる位置に置き、選択しても＋のメニューが開くよう、触れたものを受けない。
    private func configureLanguageBadge() {
        languageBadge.font = Self.languageCodeFont(for: addButton.traitCollection)
        languageBadge.layer.cornerRadius = languageBadge.font.lineHeight / 2
        languageBadge.layer.cornerCurve = .continuous
        languageBadge.clipsToBounds = true
        languageBadge.isUserInteractionEnabled = false
        languageBadge.isAccessibilityElement = false
        languageBadge.isHidden = true
        languageBadge.translatesAutoresizingMaskIntoConstraints = false
        addButton.addSubview(languageBadge)
        let center = addButton.imageView ?? addButton
        NSLayoutConstraint.activate([
            languageBadge.leadingAnchor.constraint(equalTo: addButton.centerXAnchor, constant: 2),
            languageBadge.bottomAnchor.constraint(equalTo: center.centerYAnchor, constant: -2),
        ])
    }

    private static func remainingFont(for traits: UITraitCollection) -> UIFont {
        .monospacedDigitFont(forTextStyle: .footnote, compatibleWith: traits)
    }

    /// 左右の余白をなくし、幅を`toolButtonWidth`以上にする。アイコンは中央に置く。
    /// 優先度は必須より下げる。行に入りきらずに隠したボタンには、スタックビューが必須の幅0の制約を付けるので、必須にするとぶつかり、幅0の制約のほうが外されて、隠したボタンが44ptのまま残った。
    private func fitToolButtonWidth(_ button: UIButton) {
        button.configuration?.contentInsets.leading = 0
        button.configuration?.contentInsets.trailing = 0
        let width = button.widthAnchor.constraint(greaterThanOrEqualToConstant: toolButtonWidth)
        width.priority = .required - 1
        width.isActive = true
    }

    /// オンとオフを切り替えるボタンの、オンのときの表示。ティントカラーで描く。
    /// アクセントカラーがモノトーンのときは、ティントカラーが本文の色と同じで、色だけではオフと見分けられないため、下地も付ける。
    private func showToolButton(_ button: UIButton, isOn: Bool) {
        let showsBackground = isOn && settings.accentColor.tintMatchesTextColor
        button.configuration?.baseForegroundColor = isOn ? .tintColor : .label
        button.configuration?.background.backgroundColor = showsBackground ? .tintColor.withAlphaComponent(0.22) : .clear
        button.configuration?.background.cornerRadius = 8
    }

    /// ボタンの状態を下書きに合わせる。注意書き、投票、予約は、付けている間だけ色を付ける。
    private func updateToolButtons() {
        if let media = toolButtons[.media] {
            media.isEnabled = model.canAttachMedia || mediaPicker != nil
        }
        if let spoiler = toolButtons[.spoiler] {
            showToolButton(spoiler, isOn: model.showsSpoiler)
            spoiler.accessibilityTraits = model.showsSpoiler ? [.button, .selected] : .button
            spoiler.accessibilityValue = model.isSensitive ? ComposeTexts.spoilerSensitiveValue : nil
        }
        if let poll = toolButtons[.poll] {
            showToolButton(poll, isOn: model.poll != nil)
            poll.accessibilityTraits = model.poll != nil ? [.button, .selected] : .button
            poll.isEnabled = model.poll != nil || model.canAddPoll
        }
        if let schedule = toolButtons[.schedule] {
            showToolButton(schedule, isOn: model.scheduledAt != nil)
            schedule.accessibilityTraits = model.scheduledAt != nil ? [.button, .selected] : .button
            schedule.isEnabled = model.scheduledAt != nil || model.canSchedule
        }
        toolButtons[.discardDraft]?.isEnabled = model.canDiscardDraft
        updateAddButtonIndicators()
    }

    /// 既定と違う言語を選んでいる間、言語のコードを見せる。項目がツールバーにあればアイコンの代わりにコードを、＋の中にあれば＋の右上にバッジを出す。
    private func updateLanguageIndicators() {
        let code = model.choosesNonDefaultLanguage ? model.language.map(PostingLanguage.badgeText(of:)) : nil
        if let button = toolButtons[.language] {
            button.configuration?.image = code == nil ? UIImage(systemName: ComposeToolItem.language.symbolName) : nil
            button.configuration?.attributedTitle = code.map { AttributedString($0, attributes: AttributeContainer([.font: Self.languageCodeFont(for: button.traitCollection)])) }
            button.configuration?.baseForegroundColor = code == nil ? .label : .tintColor
            button.accessibilityValue = languageName(model.language)
        }
        let showsBadge = code != nil && toolPlacement?.row.contains(.language) != true && toolPlacement?.showsAddButton == true
        languageBadge.text = code.map { " \($0) " }
        languageBadge.isHidden = !showsBadge
    }

    private static func languageCodeFont(for traits: UITraitCollection) -> UIFont {
        let font = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits)
        let descriptor = font.fontDescriptor.withDesign(.monospaced)?.withSymbolicTraits(.traitBold) ?? font.fontDescriptor
        return UIFont(descriptor: descriptor, size: 0)
    }

    /// 言語の名前。サーバーに任せているときは、そう書く。
    private func languageName(_ code: String?) -> String {
        guard let code else { return PostingLanguageTexts.serverDecides }
        return PostingLanguage.localizedName(of: code, in: .current) ?? chosenLanguageNames[code] ?? PostingLanguage.badgeText(of: code)
    }

    /// 設定の並びが変わったら、ボタンを並びの順に置き直し、振り分けを決め直す。
    private func observeToolLayout() {
        withObservationTracking {
            arrangeToolButtons(settings.composeToolLayout)
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeToolLayout() }
        }
    }

    private func arrangeToolButtons(_ layout: MenuLayout<ComposeToolItem>) {
        // ＋をいちばん左に置き、その後ろに項目のボタンを並びの順に置く。
        tools.insertArrangedSubview(addButton, at: 0)
        var index = 1
        for element in layout.elements {
            guard case .item(let item, _) = element, let button = toolButtons[item] else { continue }
            tools.insertArrangedSubview(button, at: index)
            index += 1
        }
        tools.setNeedsLayout()
        placeTools()
    }

    /// ツールバーに常に出す項目のうち、行に入りきらない分を＋のメニューへ回す。幅は文字の大きさや残り文字数の桁で変わるので、行を並べ直すたびに決め直す。
    private func placeTools() {
        // 書いていないときは行を隠していて幅が決まらないので、決め直さない。
        guard !tools.isHidden, tools.bounds.width > 0 else { return }
        let fixed = [remainingLabel, sendButton].map { $0.intrinsicContentSize.width }.reduce(0, +)
        // 項目と＋のボタンは間を空けずに並べるので、残り文字数と送信の間隔だけを引く。
        let available = tools.bounds.width - fixed - sendSpacing
        let placement = ComposeToolPlacement(
            layout: shownToolLayout(),
            available: available,
            addButtonWidth: max(addButton.intrinsicContentSize.width, toolButtonWidth),
            // 言語のボタンは、アイコンとコードのどちらを出していても幅を変えない。コードの長さで振り分けが変わらないようにするため。
            width: { [toolButtons, toolButtonWidth] item in item == .language ? toolButtonWidth : max(toolButtons[item]?.intrinsicContentSize.width ?? 0, toolButtonWidth) }
        )
        guard placement != toolPlacement else { return }
        logger.info("compose tools: row=\(placement.row.map(\.rawValue), privacy: .public) menu=\(placement.menu.map { $0.items.map(\.rawValue) }, privacy: .public) available=\(available)")
        toolPlacement = placement
        for (item, button) in toolButtons {
            setRowHidden(button, !placement.row.contains(item))
        }
        setRowHidden(addButton, !placement.showsAddButton)
        // 言語と公開範囲の項目が行と＋のどちらにあるかで、バッジの付け先が変わる。
        updateAddButtonIndicators()
    }

    /// 振り分ける並び。ほかのアカウントでログインしていなければ、「投稿するアカウント」を隠した並びにする。
    /// 振り分けたあとで除くと、その項目のために＋を出したり、行の幅を取ったりしたままになるため、振り分ける前に除く。
    private func shownToolLayout() -> MenuLayout<ComposeToolItem> {
        let layout = settings.composeToolLayout
        guard !hasOtherWritingAccounts() else { return layout }
        return MenuLayout(elements: layout.elements.map { element in
            if case .item(.account, _) = element { return .item(.account, isVisible: false) }
            return element
        })
    }

    /// 行を並べ終えてから振り分けを決め直す。並べている最中にボタンを出したり隠したりすると、スタックビューが別のボタンを幅0で並べ、出したボタンと重なった。
    private func placeToolsAfterLayout() {
        guard !isToolPlacementScheduled else { return }
        isToolPlacementScheduled = true
        Task(.withoutRequests) { @MainActor [weak self] in
            self?.isToolPlacementScheduled = false
            self?.placeTools()
        }
    }

    // MARK: - 絵文字のパレット

    /// シートに載せるカスタム絵文字のパレット。最初に出すときに作り、出すたびに同じものを載せる。
    private lazy var emojiPalette: EmojiPaletteView = {
        let palette = EmojiPaletteView(emojiImages: AppDependencies.emojiImages)
        palette.onSelect = { [weak self] emoji in
            guard let self else { return }
            textCompletion.insert(emoji, into: paletteInput)
        }
        palette.onDelete = { [weak self] in
            guard let self else { return }
            textCompletion.deleteBackward(in: paletteInput)
        }
        palette.onRetry = { [weak self] in self?.completion.loadEmojisIfNeeded() }
        palette.onQueryChange = { [weak self] in self?.updateEmojiPalette() }
        palette.onSearchSubmit = { [weak self] in
            guard let self else { return }
            emojiPalette.clearQuery()
            updateEmojiPalette()
            emojiSheet?.endSearch()
        }
        return palette
    }()
    /// パレットを載せたシート。出している間だけある。
    private var emojiSheet: PalettePickerSheet?
    private var isObservingEmojiPalette = false
    /// パレットを出したときの、最近使った絵文字。出している間に選んでも並びを変えない。選択しようとしている絵文字が指の下から動かないようにするため。
    /// システムの絵文字キーボードも、閉じて開き直すまで最近使った絵文字を並べ替えない。
    private var paletteRecentKeys: [String] = []
    /// 片方のシートを出している間にもう片方のボタンを選択したとき、出しているシートが閉じ終わったら出すシート。
    /// UIKitは前のシートが閉じ終わるまで次のシートを出せないため、閉じ終わりを待つ。待つ間も、投稿欄のバーは留めたままにする。
    private enum PendingSheet { case media, emoji }
    private var pendingSheet: PendingSheet?
    /// 出しているシート。メディアを選ぶシートか、絵文字ピッカー。どちらも出している間は、投稿欄のバーをシートの上端に留め、書いている状態を保つ。
    /// 閉じる途中のシートと、次に出したシートが同時にあるときは、閉じていないほうにする。閉じる途中のほうにすると、出したシートのバーの留めを外してしまう。
    private var bottomSheet: (any TrackedSheet)? {
        if let mediaPicker, !mediaPicker.isClosing { return mediaPicker }
        if let emojiSheet, !emojiSheet.isClosing { return emojiSheet }
        return mediaPicker ?? emojiSheet
    }

    /// 出していなければシートを出し、出していれば閉じてキーボードに戻る。
    private func toggleEmojiPalette() {
        if let emojiSheet {
            guard !emojiSheet.isClosing else { return }
            logger.info("emoji palette sheet: closing from compose button")
            emojiSheet.close(notifiesWillClose: true)
            return
        }
        // メディアを選ぶシートを出している間は、閉じ終わってから出す。
        if let mediaPicker {
            logger.info("emoji palette sheet: closing media picker first")
            pendingSheet = .emoji
            mediaPicker.close(notifiesWillClose: false)
            return
        }
        presentEmojiPalette()
    }

    /// ＋の「メンション」「ハッシュタグ」。本文のカーソルの位置に半角の記号を入れ、本文にキーボードを戻して補完を出す。
    /// 注意書きの欄や投票の選択肢を書いていても、サーバーがメンションとタグを読むのは本文だけなので、本文に入れる。
    private func insertMark(_ item: ComposeToolItem) {
        let kind: CompletionKind = item == .mention ? .mention : .hashtag
        logger.info("compose: insert mark \(kind.rawValue, privacy: .public)")
        if !isEditing {
            expandForEditing()
        }
        textView.becomeFirstResponder()
        textCompletion.insertMark(kind, into: textView)
    }

    /// メディアを選ぶシートと同じ高さのシートを出し、バーをその上端に留めたまま、書いている状態を保つ。
    private func presentEmojiPalette() {
        guard let host else { return }
        if !isEditing {
            expandForEditing()
        }
        paletteRecentKeys = textCompletion.recentKeys
        textCompletion.preparePalette()
        emojiPalette.clearQuery()
        updateEmojiPalette()
        observeEmojiPalette()
        let height = bottomSheetHeight
        setHoldAboveKeyboard(height: height - screenBottomGap(of: host.view))
        // 独自の高さはシートの下のセーフエリアを含まないので、その分を引く。
        let sheet = PalettePickerSheet(picker: emojiPalette, lowHeight: height - (host.view.window?.safeAreaInsets.bottom ?? 0), name: "emoji palette sheet")
        sheet.lifecycle.onWillClose = { [weak self] in self?.focusLastInput() }
        sheet.lifecycle.onDidClose = { [weak self] in self?.emojiPaletteDidClose() }
        sheet.lifecycle.onDidAppear = { [weak self] in self?.checkSheetInvariants() }
        emojiSheet = sheet
        updateToolButtons()
        logger.info("emoji palette sheet: presenting (height=\(height), keyboardHeight=\(self.lastKeyboardHeight ?? -1))")
        resignInput()
        sheet.present(from: presenterAboveInlineCompose?() ?? host, as: .screen(.compose(.emoji)))
    }

    private func emojiPaletteDidClose() {
        let disappearedWithoutDismissCallback = emojiSheet?.lifecycle.disappearedWithoutDismissCallback ?? false
        logger.info("emoji palette sheet: did close (firstResponder=\(self.isInputFocused), keyboardHeight=\(self.currentKeyboardHeight), withoutDismissCallback=\(disappearedWithoutDismissCallback))")
        emojiSheet = nil
        updateToolButtons()
        bottomSheetDidClose(disappearedWithoutDismissCallback: disappearedWithoutDismissCallback)
    }

    /// メディアを選ぶシートと絵文字ピッカーの閉じ終わりで、バーと入力欄をどうするかを決める。
    /// キーボードに戻らずに閉じたとき（シートの上の投稿ボタンから送ったときなど）は、書き終えたときと同じくバーを細いカプセルに戻す。
    private func bottomSheetDidClose(disappearedWithoutDismissCallback: Bool) {
        defer { checkSheetInvariants() }
        // 閉じ終わる前に、もう別のシートを出していれば、バーと入力欄はそのシートのものなので触らない。
        guard bottomSheet == nil, !presentPendingSheet() else { return }
        // シートを閉じる途中で知らせられなかった失敗は、ここで知らせる。アラートはキーボードに戻った入力欄を一度閉じるので、戻ったかは知らせる前に見る。
        let returnedToKeyboard = isInputFocused
        // ハードウェアキーボードではキーボードが上がらず、上がりきった通知も来ないので、待たずにバーをシートの上端から外す。
        // 閉じた通知が来ずにシートが消えたときは、キーボードを戻した直後に閉じ終わるので、まだどちらのキーボードかの通知が届いていない。
        // 届く前にハードウェアキーボードとみなしてバーを外すと、ソフトウェアキーボードが上がってくるまでの間、バーがタブバーの上へ落ちてから上がり直す（実機で起きた）。
        // ビューアを閉じたときと同じく、次に届いた高さで決める（`keyboardWillChangeFrame`）。
        if returnedToKeyboard, skippedKeyboardDidShowForSheet {
            releaseHoldAboveKeyboard()
        } else if returnedToKeyboard, currentKeyboardHeight <= Self.softwareKeyboardMinimumHeight {
            if disappearedWithoutDismissCallback {
                isWaitingForKeyboardAfterClosing = isBarHeld
            } else {
                releaseHoldAboveKeyboard()
            }
        }
        presentErrorIfNeeded()
        guard !returnedToKeyboard else { return }
        releaseHoldAboveKeyboard()
        setEditing(false)
        onEndEditing()
    }

    /// 閉じ終わるのを待っていたシートを出す。出したらtrueを返す。出せなかったら（メディアを添付できなくなったなど）、最後に書いていた入力欄にキーボードを戻し、閉じたあとのふつうの扱いにさせる。
    private func presentPendingSheet() -> Bool {
        guard let pending = pendingSheet else { return false }
        pendingSheet = nil
        switch pending {
        case .emoji:
            presentEmojiPalette()
        case .media:
            presentMediaPicker()
        }
        guard bottomSheet == nil else { return true }
        logger.info("compose: pending sheet could not be presented, returning to keyboard")
        focusLastInput()
        return false
    }

    private func observeEmojiPalette() {
        guard !isObservingEmojiPalette else { return }
        isObservingEmojiPalette = true
        withObservationTracking {
            updateEmojiPalette()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                self?.isObservingEmojiPalette = false
                guard self?.emojiSheet != nil else { return }
                self?.observeEmojiPalette()
            }
        }
    }

    private func updateEmojiPalette() {
        textCompletion.updatePalette(emojiPalette, recentKeys: paletteRecentKeys)
    }

    /// パレットで選んだ絵文字を入れる入力欄。最後に書いていたのが注意書きの欄か投票の選択肢ならそちら、それ以外は本文。
    /// シートを出している間は、どの入力欄もフォーカスを持たないので、最後に書いていた入力欄で決める。
    private var paletteInput: any UITextInput & UIView {
        if lastFocusedInput === spoilerField, model.showsSpoiler { return spoilerField }
        if let index = pollFieldIndex(of: lastFocusedInput) { return pollEditor.fields[index] }
        return textView
    }

    /// 下書きの、`input`に書いている欄。
    private func composeField(of input: any ComposeInput) -> ComposeField? {
        if input === textView { return .text }
        if input === spoilerField { return .spoiler }
        return pollFieldIndex(of: input).map { .pollOption($0) }
    }

    /// 出している投票の選択肢の入力欄なら、その位置。
    private func pollFieldIndex(of input: AnyObject?) -> Int? {
        guard let input, model.poll != nil else { return nil }
        return pollEditor.fields.firstIndex { $0 === input }
    }

    // MARK: - 注意書き

    /// 注意書きの欄を出して書き始めるか、外して本文に戻る。外しても書いた注意書きは残し、もう一度足すと戻る。投稿には付けない。
    /// 送っている間と、準備を待っている間は切り替えない。注意書きの欄を出すかで、添付を閲覧注意にするかが変わるため。
    private func setSpoilerShown(_ shown: Bool) {
        guard !model.isPosting else { return }
        logger.info("compose: spoiler \(shown ? "shown" : "hidden", privacy: .public)")
        if shown {
            model.showsSpoiler = true
            // モデルの変更が画面に届くのは少しあとなので、欄を出してからフォーカスを移す。
            update()
            // シートを出している間は、シートを閉じてから注意書きの欄にキーボードを出す。
            lastFocusedInput = spoilerField
            if let bottomSheet {
                bottomSheet.close(notifiesWillClose: true)
            } else {
                spoilerField.becomeFirstResponder()
            }
        } else {
            model.showsSpoiler = false
            update()
        }
    }

    /// 添付のメニューから閲覧注意を付け外しする。注意書きを書かせないよう、注意書きの欄にはフォーカスを移さない。
    private func setMediaSensitive(_ sensitive: Bool) {
        logger.info("compose: media sensitive \(sensitive, privacy: .public)")
        model.setMediaSensitive(sensitive)
        update()
    }

    // MARK: - メディアを選ぶシート

    /// 出していなければシートを出し、出していれば閉じてキーボードに戻る。
    /// スワイプして閉じられなくなったときの逃げ道も兼ねる。シートの上に見えている＋のメニューからは、いつでも閉じられる。
    private func toggleMediaPicker() {
        if let mediaPicker {
            // 閉じる途中に選択されたら、本来はシートを開き直したい。ただしUIKitは閉じ終わるまで次のシートを出せず、
            // 閉じ終わってから開き直すと、上がってきたキーボードがまた下がる往復になる。どちらが良いか決めていない試作なので、今は選択されたことだけを残す。
            guard !mediaPicker.isClosing else {
                logger.info("media picker: button tapped while closing, ignored")
                return
            }
            logger.info("media picker: closing from compose button")
            mediaPicker.close(notifiesWillClose: true)
            return
        }
        // 絵文字ピッカーを出している間は、閉じ終わってから出す。
        if let emojiSheet {
            logger.info("media picker: closing emoji palette sheet first")
            pendingSheet = .media
            emojiSheet.close(notifiesWillClose: false)
            return
        }
        presentMediaPicker()
    }

    /// 画面の下端から`view`の下端までの長さ。アプリ内のSafariを伏せている間は、画面が縮んだ分だけある。
    private func screenBottomGap(of view: UIView) -> CGFloat {
        guard let window = view.window else { return 0 }
        return window.bounds.maxY - view.convert(view.bounds, to: window).maxY
    }

    /// メディアを選ぶシートと絵文字ピッカーの、低いときの画面の下端からの高さ。最後に出ていたキーボードの高さにそろえる。
    /// 2つのシートを入れ替えたり、キーボードと切り替えたりしても、投稿欄のバーが上下に動かないようにするため。
    private var bottomSheetHeight: CGFloat {
        let fixedHeight = tuning.value(of: TuningCatalog.composePickerHeight)
        let matchesKeyboard = tuning.value(of: TuningCatalog.composePickerMatchesKeyboard)
        return matchesKeyboard ? (lastKeyboardHeight ?? fixedHeight) : fixedHeight
    }

    /// キーボードと同じ高さのシートを出し、バーをその上端に留めたまま、書いている状態を保つ。
    private func presentMediaPicker() {
        guard let host, isOpen, model.canAttachMedia else { return }
        // Macのファイルの選択画面は、バーを留めず、入力欄のフォーカスにも触れないので、書いている状態を変えずに出す。
        if ProcessInfo.processInfo.isiOSAppOnMac {
            presentMediaFilePicker(from: host)
            return
        }
        // 折りたたまない設定では、書いていないときもボタンを選択できる。絵文字のパレットと同じく、書いている状態にしてから出す。
        if !isEditing {
            expandForEditing()
        }
        let height = bottomSheetHeight
        setHoldAboveKeyboard(height: height - screenBottomGap(of: host.view))
        // 独自の高さはシートの下のセーフエリアを含まないので、その分を引く。
        let picker = MediaPickerSheet(
            selectedIDs: model.attachedAssetIdentifiers,
            selectionLimit: model.pickerSelectionLimit,
            lowHeight: height - (host.view.window?.safeAreaInsets.bottom ?? 0)
        )
        picker.onSelectionChange = { [weak self] results in
            self?.model.applyPickerSelection(results.compactMap { result in
                result.assetIdentifier.map { LocalMediaLoader.picked(assetIdentifier: $0, provider: result.itemProvider) }
            })
        }
        picker.lifecycle.onWillClose = { [weak self] in self?.focusLastInput() }
        picker.lifecycle.onDidClose = { [weak self] in self?.mediaPickerDidClose() }
        picker.lifecycle.onDidAppear = { [weak self] in self?.checkSheetInvariants() }
        mediaPicker = picker
        logger.info("media picker: presenting (height=\(height), keyboardHeight=\(self.lastKeyboardHeight ?? -1))")
        resignInput()
        picker.present(from: presenterAboveInlineCompose?() ?? host)
    }

    /// Macでは、写真のピッカーの代わりにファイルの選択画面を出す。シートではないので、バーは留めず、入力欄のフォーカスも外さない。
    /// 選んだファイルはペーストしたファイルと同じく後ろに足し、上限を超えた分は足さずに知らせる。
    private func presentMediaFilePicker(from host: UIViewController) {
        guard mediaFilePicker == nil else { return }
        let picker = MediaFilePicker()
        picker.onPick = { [weak self] urls in
            guard let self else { return }
            let files = urls.compactMap(LocalMediaLoader.startCopyingFile)
            // 選択画面が作ったコピーは、投稿欄の一時ディレクトリへコピーし終えたら消す。添付しなかったものも、ここで消す。
            // 端末の中のコピーで通信せず、途中で止めると選択画面のコピーが消されずに残るため、セッションを閉じても止めない。
            // swiftlint:disable:next session_task_outside_scope
            Task(.withoutRequests) {
                for file in files {
                    _ = try? await file.load()
                }
                for url in urls {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            guard !files.isEmpty else { return }
            guard model.canPasteMedia else {
                logger.info("media file picker: picked media dropped while attaching is unavailable (count=\(files.count))")
                for file in files {
                    file.discard()
                }
                return
            }
            model.addPastedMedia(files)
        }
        picker.onDidClose = { [weak self] in self?.mediaFilePicker = nil }
        mediaFilePicker = picker
        logger.info("media file picker: presenting")
        picker.present(from: presenterAboveInlineCompose?() ?? host)
    }

    private func mediaPickerDidClose() {
        let disappearedWithoutDismissCallback = mediaPicker?.lifecycle.disappearedWithoutDismissCallback ?? false
        logger.info("media picker: did close (firstResponder=\(self.isInputFocused), keyboardHeight=\(self.currentKeyboardHeight), withoutDismissCallback=\(disappearedWithoutDismissCallback))")
        mediaPicker = nil
        model.mediaPickerDidClose()
        bottomSheetDidClose(disappearedWithoutDismissCallback: disappearedWithoutDismissCallback)
    }

    private func setHoldAboveKeyboard(height: CGFloat) {
        guard let holdAboveKeyboard else { return }
        holdAboveKeyboard.constant = -(height + barSpacing)
        holdAboveKeyboard.isActive = true
        isWaitingForKeyboardAfterClosing = false
        animateBarPosition()
    }

    /// 外した場所をログに残す。シートを出しているのにバーがシートの裏に隠れたままになったことがあり（実機）、どこで外したかがログから分からなかったため。
    /// シートとバーの決まりを確かめ、破れていたらerrorのログに残す。状態が落ち着くはずの節目（シートを出し終えた、閉じ終えた、キーボードが上がりきった、下がりきった）で呼ぶ。
    /// UIKitの開閉のコールバックが来ない経路で、投稿欄の状態と画面がずれたことが何度もあったので、ずれたらその場で分かるようにする。デバッグビルドだけで確かめる。
    private func checkSheetInvariants(function: StaticString = #function) {
        #if DEBUG
        var violations: [String] = []
        if let bottomSheet, !bottomSheet.isClosing {
            if !bottomSheet.lifecycle.isPresentedOrPending {
                violations.append("sheet is not presented")
            }
            if !isBarHeld {
                violations.append("bar is not held above the sheet")
            }
        }
        let keyboardHidden = currentKeyboardHeight <= Self.softwareKeyboardMinimumHeight
        let hasReasonToHold = bottomSheet != nil || isShowingMediaViewer || isPresentingAlert || keyboardHeightBeforeContextMenu != nil || isWaitingForKeyboardAfterClosing
        if isBarHeld, keyboardHidden, !hasReasonToHold {
            violations.append("bar is held with nothing to hold it for")
        }
        guard !violations.isEmpty else { return }
        logger.error("compose: sheet invariant violated at \(String(describing: function), privacy: .public): \(violations.joined(separator: ", "), privacy: .public) (focused=\(self.isInputFocused), keyboardHeight=\(self.currentKeyboardHeight))")
        #endif
    }

    private func releaseHoldAboveKeyboard(function: StaticString = #function, line: UInt = #line) {
        isWaitingForKeyboardAfterClosing = false
        skippedKeyboardDidShowForSheet = false
        guard let holdAboveKeyboard, holdAboveKeyboard.isActive else { return }
        logger.info("compose: release bar hold (from=\(String(describing: function), privacy: .public):\(line) sheet=\(self.bottomSheet.map { $0.isClosing ? "closing" : "shown" } ?? "nil", privacy: .public) focused=\(self.isInputFocused))")
        holdAboveKeyboard.isActive = false
        animateBarPosition()
    }

    /// シートの高さとキーボードの高さが違うときに、バーが飛ばずに動くようにする。
    private func animateBarPosition() {
        UIView.animate(withDuration: tuning.value(of: TuningCatalog.composeMorphDuration), delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.host?.view.layoutIfNeeded()
        }
    }

    /// シートをキーボードと同じ高さで出せるよう、キーボードの高さを保持しておく。
    /// ハードウェアキーボードでは候補の段だけになるので、低すぎる高さは保持しない。
    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard let host, let window = host.view.window,
              let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        // 上端だけで測ると、大きさのない枠（原点が画面の左上）が届いたときに、画面の高さだけ上がったことになる。画面と重なる部分の高さで測る。
        let keyboardFrame = host.view.convert(window.convert(frame, from: nil), from: window)
        let height = host.view.bounds.intersection(keyboardFrame).height
        currentKeyboardHeight = height
        if height <= Self.softwareKeyboardMinimumHeight {
            skippedKeyboardDidShowForSheet = false
        }
        if let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double, duration > 0,
           let curve = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int).flatMap(UIView.AnimationCurve.init(rawValue:)) {
            keyboardAnimation = (duration, curve)
        }
        // 出始めで立て、下がりきった通知（`keyboardDidChangeFrame`）で下ろす。下がり始めで下ろすと、指で引き下ろして離したとき、
        // 書き終える前にバーがタブバーの上へ戻ってから隠れることがあるため。
        if height > Self.softwareKeyboardMinimumHeight, !isSoftwareKeyboardShown {
            isSoftwareKeyboardShown = true
            applyBarPlacement()
        }
        updateSinkingWithKeyboard(keyboardHeight: height)
        updatePollFolding()
        if let before = keyboardHeightBeforeContextMenu {
            if currentKeyboardHeight < before {
                didKeyboardHideForContextMenu = true
            } else if didKeyboardHideForContextMenu {
                releaseBarHeldForContextMenu()
            }
        }
        if isWaitingForKeyboardAfterClosing {
            isWaitingForKeyboardAfterClosing = false
            if height <= Self.softwareKeyboardMinimumHeight {
                logger.info("compose: no software keyboard after closing, releasing bar (keyboardHeight=\(height))")
                releaseHoldAboveKeyboard()
            }
        }
        // 絵文字ピッカーで検索している間は、シートの中の入力欄のキーボードなので、メディアを選ぶシートの高さに使わないよう保持しない。
        // シートが残っているかでは見分けない。閉じ始めに本文へ戻したキーボードは、シートが閉じ終わる前に上がるので、それまで捨てると、
        // 検索中にキーボードを切り替えて閉じたとき、本文のキーボードと違う高さでシートを出し直し、バーが上下に動いた。
        guard height > Self.softwareKeyboardMinimumHeight, !emojiPalette.searchField.isFirstResponder else { return }
        // シートは画面の下端から出るので、アプリ内のSafariを伏せて画面が縮んでいても、画面の下端から測る。
        lastKeyboardHeight = window.bounds.intersection(window.convert(frame, from: nil)).height
    }

    /// 添付のコンテキストメニューを出すと、iOSは入力欄のフォーカスを残したままソフトウェアキーボードを隠す。
    /// バーがキーボードについてタブバーの上まで下がり、メニューを閉じるかドラッグに移ると上がり直すため、メニューの間は今の位置に留める。
    private func holdBarForContextMenu() {
        guard let host, isInputFocused, bottomSheet == nil, !isShowingMediaViewer else { return }
        logger.info("attachment context menu: holding bar (keyboardHeight=\(self.currentKeyboardHeight))")
        keyboardHeightBeforeContextMenu = currentKeyboardHeight
        keyboardGuideHeightBeforeContextMenu = measureKeyboardGuideHeight(host.view)
        didKeyboardHideForContextMenu = false
        setHoldAboveKeyboard(height: host.view.bounds.maxY - bar.frame.maxY - barSpacing)
    }

    /// キーボードが隠れなかったとき（ハードウェアキーボードなど）や、もう戻っているときは、メニューを閉じ始めた時点で外す。
    /// 隠れたままなら、キーボードが戻ったときに外す。隠れたままで外すと、バーがキーボードに沿う枠について一度下がり、
    /// UIKitがその位置へ長押しした画像を戻そうとして、画像が上から下りてくるように見える。
    private func contextMenuWillEnd() {
        guard let host, let before = keyboardHeightBeforeContextMenu else { return }
        let guideHeight = measureKeyboardGuideHeight(host.view)
        guard currentKeyboardHeight < before || guideHeight < keyboardGuideHeightBeforeContextMenu else {
            releaseBarHeldForContextMenu()
            return
        }
        logger.info("attachment context menu: waiting for keyboard (keyboardHeight=\(self.currentKeyboardHeight), guideHeight=\(guideHeight))")
        // 隠れた通知が届いていなくても、戻った通知で外せるようにする。
        didKeyboardHideForContextMenu = true
    }

    private func releaseBarHeldForContextMenu() {
        guard keyboardHeightBeforeContextMenu != nil else { return }
        logger.info("attachment context menu: releasing bar")
        keyboardHeightBeforeContextMenu = nil
        releaseHoldAboveKeyboard()
    }

    /// キーボードが下がり始めたら、書き終えるのを待たずにバーも下げる。メディアを選ぶシートやビューアなどのためにキーボードを閉じたときは、
    /// 書いている途中でバーを留めるので下げない。下げている途中でキーボードが戻ったら、バーも戻す。
    private func updateSinkingWithKeyboard(keyboardHeight height: CGFloat) {
        let sinks = height <= Self.softwareKeyboardMinimumHeight && isSoftwareKeyboardShown && sinksWhenDone && isEditing
            && !isBarHeld && bottomSheet == nil && !isShowingMediaViewer && !isPresentingAlert && !isShowingToolLayoutSettings && !isShowingScheduleDatePicker && !isShowingLanguagePicker && !isMovingFocus
        guard sinks != isSinkingWithKeyboard else { return }
        isSinkingWithKeyboard = sinks
        logger.info("compose: bar \(sinks ? "sinking with" : "returning with", privacy: .public) keyboard")
        applyBarPlacement()
        slideBar {}
    }

    /// 画面一式を止めたときに呼ぶ。前の画面一式は外したあとも少しの間残るので、その間にキーボードが動いても、外した画面の制約を組み直さないようにする。
    func stop() {
        keyboardNotifications.removeObserver(self)
    }

    @objc private func keyboardDidChangeFrame(_ notification: Notification) {
        defer { checkSheetInvariants() }
        guard isSoftwareKeyboardShown, currentKeyboardHeight <= Self.softwareKeyboardMinimumHeight else { return }
        isSoftwareKeyboardShown = false
        applyBarPlacement()
    }

    /// シートを閉じてキーボードが上がりきったら、バーをキーボードに付ける。
    @objc private func keyboardDidShow(_ notification: Notification) {
        defer { checkSheetInvariants() }
        // 投稿の失敗のアラートは、シートを閉じて戻したキーボードが上がりきる前に出ることがあり、その通知がアラートを出したあとに届く。
        // アラートを出している間はキーボードが下がるので、バーはキーボードの高さに留めたままにする。
        guard isInputFocused, !isPresentingAlert else { return }
        // シートを閉じる途中に別のシートのボタンを選択すると、閉じ始めに戻したキーボードが上がりきる前に、次のシートを出してバーをその上端に留め直す。
        // キーボードが上がる途中だと、次のシートを出すときに入力欄のフォーカスを外しても外れず、そのあとに上がりきった通知が届く。
        // ここで外すと、バーが次のシートの裏に隠れたままになった（実機の違和感レポートで、出したシートが閉じていないまま外していた）。
        // 閉じていないシートを出している間は外さない。
        if let bottomSheet, !bottomSheet.isClosing {
            logger.info("compose: keyboard did show while a sheet is shown, keeping bar held")
            skippedKeyboardDidShowForSheet = true
            return
        }
        keyboardHeightBeforeContextMenu = nil
        releaseHoldAboveKeyboard()
    }

    /// バーの上端から画面の下端までを覆っている。書いていればキーボードも含む。バーが動くたびに測り直す。
    /// 広げても本文に合わせた高さまでしか伸ばさずタイムラインが見えたままのことがあるので、広げている間も知らせ、タイムラインの末尾が欄に隠れないようにする。
    private func reportObscuredHeight() {
        guard let host else { return }
        let height = isBarHidden ? 0 : max(0, host.view.bounds.maxY - bar.frame.minY + barSpacing)
        guard height != obscuredHeight else { return }
        obscuredHeight = height
        onObscuredHeightChange(height)
    }

    /// 書き始めと書き終わりで、バーの中身を入れ替える。高さの変化はキーボードの動きと並べて動かす。
    /// 書き終えたら（投稿したときも）、広げていても5行の上限がある高さに戻し、細いカプセルにする。
    private func setEditing(_ editing: Bool) {
        guard isEditing != editing else { return }
        isEditing = editing
        updateCompletionList()
        // 折りたたまない設定では、書き終えても形を変えないので、カプセルの写真も散らばらせない。
        if !editing, !isOpen {
            // バーを勢いよく下げて閉じたときだけ、カプセルの写真を散らばらせる。キーボードが下がりきるまで待つので、離してから少し間がある。
            // ほかの閉じ方（タップや投稿）では、正解の形に戻す。
            let fling = barFling.flatMap { mediaTime() - $0.time < 1.5 ? $0.velocity : nil } ?? 0
            barFling = nil
            logger.info("compose: end editing fling=\(Int(fling), privacy: .public)")
            restContent.thumbnails.scatter(velocity: Double(fling))
        }
        applyOpenState()
    }

    /// バーの形を、書いているか（`isOpen`）に合わせる。書き始めと書き終わりのほか、折りたたまない設定を切り替えたときにも呼ぶ。
    private func applyOpenState() {
        // 隠すときは、カプセルに変えずに書いていたときの形のまま下げ、画面の外に出てから形を戻す。
        if hidesBar {
            applyBarVisibility()
            return
        }
        // 隠していたバーを出すときは、形を画面の外で書くときのものに変えてから上げる。
        if isBarHidden {
            UIView.performWithoutAnimation {
                self.applyEditingLayout()
                self.host?.view.layoutIfNeeded()
            }
            applyBarVisibility()
            logOverlappingRows(after: "begin editing")
            return
        }
        let editing = isOpen
        guard editing != isLayoutOpen else { return }
        let collapses = !editing && isExpanded
        let expands = editing && opensExpanded && !isExpanded
        opensExpanded = false
        var generation: Int?
        if collapses {
            isExpanded = false
            generation = beginExpansionChange()
        }
        if expands {
            isExpanded = true
            // 広げた欄を閉じる途中なら、戻す途中のフラグを消し、戻す動きの終わりの処理も効かなくする。残すと、開く間の本文の高さを5行の上限のまま決める。
            _ = beginExpansionChange()
            logger.info("compose: open expanded")
        }
        // 視差効果を減らす設定では、写真とラベルを飛ばさず、行を薄くしながら入れ替えるだけにする。
        let animatesFlights = bar.window != nil && !UIAccessibility.isReduceMotionEnabled
        if animatesFlights {
            // カプセルで重ねているとおり、後ろの添付ほど下に、1枚目をその上に、ラベルのアイコンをいちばん上に重ねて動かす。
            let order = model.attachments.reversed().map { ComposeMorphFlights.Key.attachment($0.id) } + [.chip, .schedule]
            // 開くときはカプセルの写真のスタックの影から、閉じるときは影のない列の写真から動き始める。
            let stackShadow = editing ? ComposeRestThumbnails.stackShadowOpacity(in: tuning) : 0
            morphFlights.takeOff(from: morphEnds(editing: !editing), stackingOrder: order, stackShadowOpacity: stackShadow)
            if let side = textMorphSide(editing: !editing) {
                textMorph.takeOff(from: side, at: editing ? .a : .b)
            }
        }
        var textGeneration: Int?
        var flightGeneration: Int?
        let morphDuration = tuning.value(of: TuningCatalog.composeMorphDuration)
        let morphEnd = mediaTime() + morphDuration
        UIView.animateSpring(duration: morphDuration, beginsFromCurrentState: true, in: bar) {
            if collapses || expands {
                self.applyExpandedLayout()
            }
            self.applyEditingLayout()
            if animatesFlights {
                // 本文の文字は動かすかたまりが描くので、入力欄は薄くせず、動いている途中に打った文字とカーソルをすぐ見せる。
                UIView.performWithoutAnimation {
                    self.textView.alpha = 1
                }
            }
            self.host?.view.layoutIfNeeded()
            if editing {
                self.scrollCaretIntoViewForOpening()
            }
            if animatesFlights {
                if let side = self.textMorphSide(editing: editing) {
                    self.textMorphBaseText = self.textView.text
                    textGeneration = self.textMorph.land(on: side, duration: morphDuration, swap: .init(
                        outEnd: self.tuning.value(of: TuningCatalog.composeTextSwapOutEnd),
                        inEnd: self.tuning.value(of: TuningCatalog.composeTextSwapInEnd)
                    ))
                }
                // 3枚目より後ろは重ねた写真の下のほうにあるので、1枚ごとに遅らせて動かし、手前の写真とひと塊に見えないようにする。
                let stagger = self.tuning.value(of: TuningCatalog.composeStackStagger)
                let delays = Dictionary(uniqueKeysWithValues: self.model.attachments.enumerated().dropFirst(2).map { index, attachment in
                    (ComposeMorphFlights.Key.attachment(attachment.id), min(Double(index - 1) * stagger, morphDuration * 0.5))
                })
                let stackShadow = editing ? 0 : ComposeRestThumbnails.stackShadowOpacity(in: self.tuning)
                flightGeneration = self.morphFlights.land(on: self.morphEnds(editing: editing), delays: delays, stackShadowOpacity: stackShadow, duration: morphDuration) { delay, animations in
                    // 外側のアニメーションの中で呼ぶので、時間と曲線を受け継がないよう上書きする。受け継ぐと遅らせた分だけ着くのが遅れ、外側の終わりで複製が消えて本物の位置へ飛ぶ。
                    UIView.animate(springDuration: morphDuration - delay, bounce: 0, delay: delay, options: [.allowUserInteraction, .beginFromCurrentState, .overrideInheritedDuration, .overrideInheritedCurve], animations: animations)
                }
            }
        } completion: {
            if let generation {
                self.endCollapse(generation: generation)
            }
            if let textGeneration {
                self.textMorph.finish(generation: textGeneration)
            }
            if let flightGeneration {
                // 写真同士の影は、動いている間の複製が落とさないので、カプセルに着いてからフェードインさせる。
                if self.morphFlights.finish(generation: flightGeneration), !editing {
                    self.restContent.thumbnails.revealBetweenShadows(duration: 0.15)
                }
            }
            self.logOverlappingRows(after: editing ? "begin editing" : "end editing")
        }
        if let flightGeneration {
            // 行が次の実行ループで並べ直されたときは、複製の行き先を測り直す。残りの時間で、行の動きと同じ時刻に着かせる。
            // 行と同じく止まるところまで動かす。UIKitのまま打ち切ると、行が止まる前に複製だけが残りの分だけ飛ぶ。
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                morphFlights.retarget(on: morphEnds(editing: editing), generation: flightGeneration) { [bar] delay, animations in
                    UIView.animateSpring(duration: max(morphEnd - mediaTime() - delay, 0.05), delay: delay, beginsFromCurrentState: true, in: bar, changes: animations)
                }
                if let textGeneration, let side = textMorphSide(editing: editing) {
                    textMorph.retarget(on: side, generation: textGeneration) { [bar] animations in
                        UIView.animateSpring(duration: max(morphEnd - mediaTime(), 0.05), beginsFromCurrentState: true, in: bar, changes: animations)
                    }
                }
            }
        }
    }

    /// 開閉で動かすラベルのアイコンとサムネイルの、カプセルか書いているときの行の本物。行を出していなければ空にする。
    /// 列の1枚目から3枚目は、カプセルで重ねている同じ添付の写真と行き来する。4枚目より後ろは、カプセルでは3枚目の下に隠れて重なっているものとして、3枚目の写真の位置と行き来する。
    /// 出したばかりの行は中身がまだ並んでいないことがあるので、位置を読む前に並べる。
    /// 動かしている間は、本物を透明にして隠す。空のマスクで隠すと、ガラスのバーの上に、隠した部品の形の灰色の跡が残り、複製とは別に見えたため。
    /// 列のサムネイルは触れたものをセルで受けるので、透明にしても選択できなくはならない。
    private func morphEnds(editing: Bool) -> [ComposeMorphFlights.Key: ComposeMorphFlights.End] {
        var ends: [ComposeMorphFlights.Key: ComposeMorphFlights.End] = [:]
        let ids = model.attachments.map(\.id)
        if editing {
            if !replyRow.isHidden, let icon = replyButton.imageView, icon.image != nil {
                replyButton.layoutIfNeeded()
                ends[.chip] = .init(view: icon, content: .symbol(icon.image, tint: icon.tintColor)) { icon.alpha = $0 ? 0 : 1 }
            }
            if !scheduleRow.isHidden, let icon = scheduleDateButton.imageView, icon.image != nil {
                scheduleRow.layoutIfNeeded()
                scheduleDateButton.layoutIfNeeded()
                ends[.schedule] = .init(view: icon, content: .symbol(icon.image, tint: icon.tintColor)) { icon.alpha = $0 ? 0 : 1 }
            }
            for id in ids {
                guard let tile = attachmentStrip.tile(for: id) else { continue }
                tile.superview?.layoutIfNeeded()
                // 重ねた状態の表示も一緒に隠す。隠さないと、閉じ始めに空いた枠の位置に取り残され、開くときは写真が着く前から浮かぶ。
                let overlay = attachmentStrip.overlay(for: id)
                let thumbnail = ComposeMorphFlights.Thumbnail(
                    image: tile.thumbnailImage,
                    focus: tile.thumbnailFocus,
                    decoration: tile.decorationLayout,
                    cornerRadius: MediaGridView.cornerRadius,
                    border: 0,
                    status: overlay.map { .covering($0) },
                    betweenShadow: nil
                )
                ends[.attachment(id)] = .init(view: tile, content: .thumbnail(thumbnail)) { concealed in
                    tile.alpha = concealed ? 0 : 1
                    overlay?.alpha = concealed ? 0 : 1
                }
            }
        } else if !restRow.isHidden {
            restContent.layoutIfNeeded()
            let icon = restContent.chipIcon
            if !icon.isHidden, icon.image != nil {
                ends[.chip] = .init(view: icon, content: .symbol(icon.image, tint: icon.tintColor)) { icon.alpha = $0 ? 0 : 1 }
            }
            let schedule = restContent.scheduleIcon
            if !schedule.isHidden {
                ends[.schedule] = .init(view: schedule, content: .symbol(schedule.image, tint: schedule.tintColor)) { schedule.alpha = $0 ? 0 : 1 }
            }
            for (index, id) in ids.enumerated() {
                let thumbnails = restContent.thumbnails
                guard !thumbnails.isHidden, let photo = thumbnails.photo(for: id) ?? (index >= 3 ? thumbnails.photo(for: ids[2]) : nil) else { continue }
                // 4枚目より後ろは3枚目の写真の位置に重ねるので、描くのはその添付の画像にする。ローカルにない画像は、列に着くときに列の画像に替える。
                // 3枚目の下に隠れて重なっているので、重ねた表示、失敗のアイコン、写真同士の影は描かない。どれも3枚目の写真に付いているもの。
                let isOwnPhoto = index < 3
                let thumbnail = ComposeMorphFlights.Thumbnail(
                    image: isOwnPhoto ? photo.tile.thumbnailImage : model.localMedia[id]?.thumbnail,
                    focus: isOwnPhoto ? photo.tile.thumbnailFocus : nil,
                    decoration: isOwnPhoto ? photo.tile.decorationLayout : .undecorated(size: photo.tile.bounds.size),
                    cornerRadius: StackedPhotoView.cornerRadius,
                    border: StackedPhotoView.border,
                    status: isOwnPhoto ? .bottomTrailingCorner(photo.failureMarkView) : nil,
                    betweenShadow: isOwnPhoto ? photo.betweenShadowSnapshot() : nil
                )
                ends[.attachment(id)] = .init(view: photo, content: .thumbnail(thumbnail)) { concealed in
                    photo.alpha = concealed ? 0 : 1
                    thumbnails.setStackShadowConcealed(concealed)
                }
            }
        }
        return ends
    }

    /// 開閉で本文の文字を動かす、カプセルの1行（`editing`がfalse）か入力欄（true）の配置。行を出していなければnil。
    /// 座標はバーの中のもの。
    private func textMorphSide(editing: Bool) -> ComposeTextMorph.Side? {
        editing ? fieldTextSide() : restTextSide()
    }

    private func restTextSide() -> ComposeTextMorph.Side? {
        guard !restRow.isHidden else { return nil }
        // 書き終えて出し直した行は、中身がまだ前の高さで並んでいることがあるので、行から並べる。
        restRow.layoutIfNeeded()
        restContent.layoutIfNeeded()
        let label = restContent.label
        let container = bar.contentView
        let content: TextMorphContent = restTextStart == nil ? .placeholder : .body
        let start = restTextStart ?? 0
        let text = label.attributedText
        let origin = label.convert(label.baselineOrigin, to: container)
        let frame = label.convert(label.bounds, to: container)
        let line = TextMorphScene.Line(content: content, range: start ..< start + text.length, origin: origin, boundaries: label.boundaries, ascent: label.ascent, descent: label.descent)
        // 行末をぼかしているときは、カプセルと同じ幅でぼかす。入りきっているときは、文字の後ろで薄くし、文字にはかけない。
        let fadeWidth = TextLineView.fadeWidth
        let right = label.isTruncated ? frame.maxX : origin.x + label.textWidth + fadeWidth
        let left = frame.minX - Self.morphSideFade
        let vertical = Self.morphSideFade
        let window = CGRect(x: left, y: origin.y - label.ascent - vertical, width: right - left, height: label.ascent + label.descent + vertical * 2)
        return ComposeTextMorph.Side(
            scene: TextMorphScene(lines: [line], window: window, fade: TextMorphFade(top: vertical, left: Self.morphSideFade, bottom: vertical, right: fadeWidth)),
            field: textView.superview?.convert(textView.frame, to: container) ?? .zero,
            text: { key in
                guard key.content == content else { return nil }
                return text.attributedSubstring(from: NSRange(location: key.range.lowerBound - start, length: key.range.count))
            },
            conceal: { keys in
                label.concealedRanges = keys.filter { $0.content == content }.map { $0.range.lowerBound - start ..< $0.range.upperBound - start }
            }
        )
    }

    /// 開閉で動かす文字を、カプセルの行や入力欄の端で薄くする幅。
    private static let morphSideFade: CGFloat = 8

    private func fieldTextSide() -> ComposeTextMorph.Side? {
        guard !textView.isHidden, let layoutManager = textView.textLayoutManager, let contentManager = layoutManager.textContentManager else { return nil }
        let container = bar.contentView
        textView.layoutIfNeeded()
        let inset = textView.textContainerInset
        let padding = textView.textContainer.lineFragmentPadding
        let documentStart = layoutManager.documentRange.location
        // 開き始めは、入力欄がまだ幅の決まる前の高さ（0）で並んでいて、次の並べ直しで本来の高さになる。その高さで見る。
        let height = expectedTextHeight()
        let offset = textView.contentOffset.y
        var lines: [TextMorphScene.Line] = []
        layoutManager.enumerateTextLayoutFragments(from: documentStart, options: [.ensuresLayout]) { fragment in
            let paragraphStart = contentManager.offset(from: documentStart, to: fragment.rangeInElement.location)
            let frame = fragment.layoutFragmentFrame
            for line in fragment.textLineFragments {
                let local = line.characterRange
                guard local.length > 0 else { continue }
                let point = CGPoint(
                    x: inset.left + padding + frame.minX + line.typographicBounds.minX + line.locationForCharacter(at: local.location).x,
                    y: inset.top + frame.minY + line.typographicBounds.minY + line.glyphOrigin.y
                )
                lines.append(TextMorphScene.Line(
                    content: .body,
                    range: paragraphStart + local.location ..< paragraphStart + NSMaxRange(local),
                    origin: textView.convert(point, to: container),
                    boundaries: TextLineView.boundaries(of: line, in: local.location ..< NSMaxRange(local)),
                    ascent: line.glyphOrigin.y,
                    descent: line.typographicBounds.height - line.glyphOrigin.y
                ))
            }
            return true
        }
        if !placeholderLabel.isHidden {
            placeholderLabel.layoutIfNeeded()
            lines.append(TextMorphScene.Line(
                content: .placeholder,
                range: 0 ..< placeholderLabel.attributedText.length,
                origin: placeholderLabel.convert(placeholderLabel.baselineOrigin, to: container),
                boundaries: placeholderLabel.boundaries,
                ascent: placeholderLabel.ascent,
                descent: placeholderLabel.descent
            ))
        }
        // 入力欄は、スクロールして文字が枠の外へ続くときだけ枠で切る。切っている辺は、着いたときに本物と同じになるよう薄くしない。
        var frame = textView.convert(textView.bounds, to: container)
        frame.size.height = height
        let clipsTop = textView.clipsToBounds && textView.isScrollEnabled && offset > 0.5
        let clipsBottom = textView.clipsToBounds && textView.isScrollEnabled && textView.contentSize.height - offset - height > 0.5
        let side = Self.morphSideFade
        let window = CGRect(x: frame.minX - side, y: frame.minY, width: frame.width + side + 10, height: frame.height)
        let fade = TextMorphFade(top: clipsTop ? 0 : inset.top, left: side, bottom: clipsBottom ? 0 : inset.bottom, right: 10)
        let storage = textView.textStorage
        let placeholder = placeholderLabel.attributedText
        let textView = textView
        // 穴は、測った時点の入力欄の中の座標で決めておく。隠すのは行を入れ替えたあとで、入力欄の枠が変わっているため。
        // 横の範囲は、境目のいちばん左と右で決める。右から左へ書く文字では、先頭の文字の境目が右端になるため。
        let holes = lines.map { line in
            let left = line.boundaries.min() ?? 0
            let right = line.boundaries.max() ?? 0
            let rect = CGRect(x: line.origin.x + left - 1, y: line.origin.y - line.ascent - 2, width: right - left + 1.5, height: line.ascent + line.descent + 4)
            return textView.convert(rect, from: container)
        }
        return ComposeTextMorph.Side(
            scene: TextMorphScene(lines: lines, window: window, fade: fade),
            field: frame,
            text: { key in
                switch key.content {
                case .placeholder:
                    return placeholder
                case .body:
                    guard key.range.upperBound <= storage.length else { return nil }
                    return Self.drawableText(storage.attributedSubstring(from: NSRange(location: key.range.lowerBound, length: key.range.count)))
                }
            },
            conceal: { keys in
                // 今ある文字の行を、マスクの穴で隠す。打ち足した文字は穴の外に出るので、すぐ見える。
                guard !keys.isEmpty else {
                    textView.layer.mask = nil
                    return
                }
                let mask = CAShapeLayer()
                let area = textView.bounds.insetBy(dx: -2000, dy: -2000)
                mask.frame = area
                // 隣り合う行の穴は上下に広げた分が重なるので、まとめてから抜く。偶奇の規則で別々に抜くと、重なったところが描き戻されるため。
                var hidden = holes.reduce(CGPath(rect: .zero, transform: nil)) { $0.union(CGPath(rect: $1, transform: nil)) }
                // カーソルは隠さない。行末のカーソルは、最後の文字の穴にかかるため。
                if let selection = textView.selectedTextRange, selection.isEmpty {
                    hidden = hidden.subtracting(CGPath(rect: textView.caretRect(for: selection.start).insetBy(dx: -1, dy: -1), transform: nil))
                }
                var toMask = CGAffineTransform(translationX: -area.minX, y: -area.minY)
                mask.path = CGPath(rect: area, transform: &toMask).subtracting(hidden.copy(using: &toMask) ?? hidden)
                textView.layer.mask = mask
            }
        )
    }

    /// 書き始めるときに、カーソルの行が見える位置へ、動かさずに本文をスクロールしておく。
    /// UIKitもキーボードを出したあとにカーソルの行までスクロールするが、開く動きの文字の着地点はその前の位置（先頭）で測るので、
    /// 本文が入力欄の高さを超えていると、動き終わってから本文がカーソルの行まで1フレームで飛んだ。
    private func scrollCaretIntoViewForOpening() {
        guard textView.isScrollEnabled, let selection = textView.selectedTextRange else { return }
        textView.layoutIfNeeded()
        let height = expectedTextHeight()
        let caret = textView.caretRect(for: selection.end)
        guard height > 0, !caret.isNull, !caret.isInfinite else { return }
        let inset = textView.textContainerInset
        var offset = textView.contentOffset.y
        if caret.maxY + inset.bottom > offset + height {
            offset = caret.maxY + inset.bottom - height
        }
        if caret.minY - inset.top < offset {
            offset = caret.minY - inset.top
        }
        offset = min(max(offset, 0), max(textView.contentSize.height - height, 0))
        UIView.performWithoutAnimation {
            textView.contentOffset.y = offset
        }
    }

    /// 並べ終えたときの入力欄の高さ。スクロールしないときは文字に合わせた高さ、スクロールするときは高さの制約の値。
    private func expectedTextHeight() -> CGFloat {
        guard textView.bounds.height < 1 else { return textView.bounds.height }
        let fitting = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
        guard textView.isScrollEnabled else { return fitting }
        if textHeightLimit.isActive {
            return min(fitting, textHeightLimit.constant)
        }
        return expandedTextHeight.isActive ? expandedTextHeight.constant : min(fitting, maxTextHeight)
    }

    private func applyEditingLayout() {
        isLayoutOpen = isOpen
        setRowHidden(restRow, isOpen)
        restRow.alpha = isOpen ? 0 : 1
        for view in [textView, tools] {
            setRowHidden(view, !isOpen)
            view.alpha = isOpen ? 1 : 0
        }
        let showsAccount = isOpen && writingAccount != nil
        setRowHidden(accountRow, !showsAccount)
        accountRow.alpha = showsAccount ? 1 : 0
        let showsReply = isOpen && chip != nil
        setRowHidden(replyRow, !showsReply)
        replyRow.alpha = showsReply ? 1 : 0
        let showsSchedule = isOpen && model.scheduledAt != nil
        setRowHidden(scheduleRow, !showsSchedule)
        scheduleRow.alpha = showsSchedule ? 1 : 0
        let showsSpoiler = isOpen && model.showsSpoiler
        setRowHidden(spoilerRow, !showsSpoiler)
        spoilerRow.alpha = showsSpoiler ? 1 : 0
        let showsAttachments = isOpen && !model.attachments.isEmpty
        setRowHidden(attachmentStrip, !showsAttachments)
        attachmentStrip.alpha = showsAttachments ? 1 : 0
        let showsPoll = isOpen && model.poll != nil
        setRowHidden(pollEditor, !showsPoll)
        pollEditor.alpha = showsPoll ? 1 : 0
        applyPollTopLimit()
        stackTop.constant = isOpen ? 10 : restInset
        stackBottom.constant = isOpen ? -10 : -restInset
    }

    /// スタックビューの行は、値が変わるときだけ隠したり出したりする。同じ値を、特にアニメーションの途中に代入し直すと、
    /// スタックビューが行を隠したものとして高さ0で並べたまま、行は見えている状態になり、返信先のラベルが入力欄に重なって描かれた。
    private func setRowHidden(_ view: UIView, _ hidden: Bool) {
        guard view.isHidden != hidden else { return }
        view.isHidden = hidden
    }

    /// 行が重なっていたら、違和感レポートで追えるようログに残す。
    /// 画面に置いた直後は、まだ大きさが決まっておらず行の高さがどれも0なので見ない。
    private func logOverlappingRows(after event: String) {
        guard bar.window != nil, bar.bounds.height > 0 else { return }
        bar.layoutIfNeeded()
        let overlaps = overlappingRows
        guard !overlaps.isEmpty else { return }
        logger.error("rows overlap after \(event, privacy: .public): \(overlaps.joined(separator: ", "), privacy: .public)")
    }

    /// 隠す設定で、残すもの（自分で書いたもの、返信先、編集）がない。このときは、書き終えたら隠す。
    /// 残すものがあるときに隠すと、下書きが残っていることに気づけないため。
    private var sinksWhenDone: Bool {
        settings.hidesEmptyComposeBar && !model.hasWrittenContent && model.replyTo == nil && model.quoteTarget == nil
    }

    /// 監視していない`isEditing`は最後に読む。先に読むと、書いている間の評価で下書きを読まずに終わり、下書きが監視から外れる。
    /// そのあと書き終えてから下書きが空になっても（送っている間に閉じ、送り終えて空に戻したときなど）、隠せなくなる。
    private var hidesBar: Bool {
        yieldsToToolbar || sinksWhenDone && !isEditing
    }

    /// タイムラインで投稿を選んでいる間、まとめて行う操作のツールバーに場所を譲って隠す。書いている途中なら書くのをやめてから隠し、下書きは残す。
    /// 決まりはdocs/batch-actions.mdの「選んでいる間」にある。
    var yieldsToToolbar = false {
        didSet {
            guard yieldsToToolbar != oldValue else { return }
            if yieldsToToolbar, isEditing { endEditing() }
            applyBarVisibility()
        }
    }

    /// 設定と下書きが変わったら、バーを出すか隠すかと、どこに留めるかを決め直す。書き始めと書き終わりは`setEditing`で決め直す。
    private func observeBarVisibility() {
        withObservationTracking {
            applyBarVisibility()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeBarVisibility() }
        }
    }

    /// バーを、キーボードが去る方へ下げて画面の外に出す。出すときは、画面の下からキーボードと一緒に上げる。
    /// 隠し始めた時点で触れなくし、タイムラインの下の余白からも外す。
    private func applyBarVisibility() {
        let hidden = hidesBar
        applyBarPlacement()
        guard hidden != isBarHidden else { return }
        isBarHidden = hidden
        isSinkingWithKeyboard = false
        logger.info("compose: bar \(hidden ? "hidden" : "shown", privacy: .public)")
        bar.isUserInteractionEnabled = !hidden
        bar.accessibilityElementsHidden = hidden
        applyBarPlacement()
        reportObscuredHeight()
        barSlideGeneration += 1
        let generation = barSlideGeneration
        guard bar.window != nil else {
            if hidden { restRowsAfterHiding() }
            return
        }
        slideBar { [weak self] in
            guard let self, isBarHidden, generation == barSlideGeneration else { return }
            restRowsAfterHiding()
        }
    }

    /// バーを留める位置の制約を、今の状態に合わせる。
    /// 隠す設定で書いている間は、閉じきるまでキーボードに付けて下まで下げる。ハードウェアキーボードでは、キーボードが下にあるので、タブバーの上で止める。
    private func applyBarPlacement() {
        let offScreen = isBarHidden || isSinkingWithKeyboard
        if offScreen, isExpanded, offScreenHeight == nil {
            let height = bar.heightAnchor.constraint(equalToConstant: bar.bounds.height)
            height.isActive = true
            offScreenHeight = height
        } else if !offScreen {
            releaseOffScreenHeight()
        }
        let followsKeyboardDown = sinksWhenDone && isSoftwareKeyboardShown && !offScreen
        restingFloor?.isActive = !offScreen && !followsKeyboardDown
        keyboardCeiling?.isActive = !offScreen
        restingBottom?.isActive = !followsKeyboardDown
        followKeyboard?.isActive = followsKeyboardDown
        hiddenTop?.isActive = offScreen
        // 広げたまま隠すときは、上端をセーフエリアより下に留める制約を外し、下げている間の高さは`offScreenHeight`で保つ。画面の外で、広げる前の形に戻す。
        expandedTop?.isActive = (isExpanded || limitsBarTopForPoll) && !offScreen
    }

    /// 投票の欄を出して書いている。欄の分だけ投稿欄が高くなり、iPhone SEのような小さい画面では、本文が5行まで伸びると上にはみ出したため、
    /// 広げているときと同じく上端をセーフエリアで止め、足りない分は本文を縮めて中でスクロールさせる。
    private var limitsBarTopForPoll: Bool {
        isOpen && model.poll != nil && !isExpanded
    }

    /// 最後に当てた`limitsBarTopForPoll`。変わったときだけ、上端の制約と本文の高さを当て直す。
    private var appliedPollTopLimit = false

    private func applyPollTopLimit() {
        let limits = limitsBarTopForPoll
        guard limits != appliedPollTopLimit else { return }
        appliedPollTopLimit = limits
        applyBarPlacement()
        textDidChange()
    }

    /// キーボードが出入りする間は、キーボードと同じ時間と曲線で動かす。ハードウェアキーボードや、書いていないときに設定や下書きが変わったときは、決まった時間で動かす。
    private func slideBar(completion: @escaping () -> Void) {
        let duration = isInputFocused || isSoftwareKeyboardShown ? keyboardAnimation.duration : tuning.value(of: TuningCatalog.composeMorphDuration)
        let options = UIView.AnimationOptions(rawValue: UInt(keyboardAnimation.curve.rawValue) << 16).union([.allowUserInteraction, .beginFromCurrentState])
        UIView.animate(withDuration: duration, delay: 0, options: options) {
            self.host?.view.layoutIfNeeded()
        } completion: { _ in
            completion()
        }
    }

    private func releaseOffScreenHeight() {
        offScreenHeight?.isActive = false
        offScreenHeight = nil
    }

    /// 画面の外に出したバーを、書いていないときの形に戻す。広げていれば戻す。次に出すときは、書くときの形に変えてから上げる。
    private func restRowsAfterHiding() {
        releaseOffScreenHeight()
        UIView.performWithoutAnimation {
            if isExpanded {
                isExpanded = false
                endCollapse(generation: beginExpansionChange())
                applyExpandedLayout()
            }
            applyEditingLayout()
            host?.view.layoutIfNeeded()
        }
    }

    /// 書いていないときのバーの高さと、広げたときの最低の行数を、チューニングの値に揃える。
    private func observeTuning() {
        withObservationTracking {
            restRowHeight.constant = tuning.value(of: TuningCatalog.composeRestingHeight) - restInset * 2
            // 奥の1枚を回してはみ出す分を残して、1行の高さに収める。
            restContent.thumbnails.photoSide = max(restRowHeight.constant - 6, 12)
            _ = tuning.value(of: TuningCatalog.composeExpandedMinLines)
            textDidChange()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeTuning() }
        }
    }

    /// 折りたたまない設定を切り替えたら、書いていないときのバーの形を合わせる。
    private func observeKeepsOpen() {
        withObservationTracking {
            _ = settings.composeBarIdle
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                self?.keepsOpenDidChange()
                self?.observeKeepsOpen()
            }
        }
    }

    private func keepsOpenDidChange() {
        if isOpen, !isEditing {
            onOpenWithoutEditing()
        }
        // 隠している間は、出すときに形を変えないので、画面の外で今の設定の形にしておく。
        if isBarHidden {
            UIView.performWithoutAnimation {
                applyEditingLayout()
                host?.view.layoutIfNeeded()
            }
            return
        }
        applyOpenState()
    }

    // MARK: - モデルの反映

    private func observeModel() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeModel() }
        }
    }

    /// 下書きの本文と注意書きを入力欄に入れる。変換中の文字を消さないよう、入力欄から来た変更は書き戻さない。
    private func applyTexts() {
        if textView.text != model.text {
            textView.text = model.text
            textDidChange()
            // 投稿して空に戻したときや返信先を替えたときは、補完していた語がなくなる。
            textCompletion.textWasReplaced(in: textView)
        }
        placeholderLabel.isHidden = !model.text.isEmpty
        if spoilerField.text != model.spoilerText {
            spoilerField.text = model.spoilerText
            textCompletion.textWasReplaced(in: spoilerField)
        }
    }

    private func update() {
        applyTexts()
        // 返信先を外して引き継いだ注意書きが消えたときなども含め、欄を隠すときは、隠れた欄にキーボードを残さず本文へ移す。
        if !model.showsSpoiler {
            if spoilerField.isFirstResponder {
                textView.becomeFirstResponder()
            }
            if lastFocusedInput === spoilerField {
                lastFocusedInput = textView
            }
        }
        setRowShown(spoilerRow, isOpen && model.showsSpoiler)
        // 添付があると、空の注意書きでも閲覧注意になる。空のまま出している意味が分かるよう、プレースホルダーを変える。
        spoilerField.placeholder = ComposeTexts.spoilerPlaceholder(hasAttachments: !model.attachments.isEmpty)
        spoilerClearButton.accessibilityLabel = ComposeTexts.spoilerClearLabel(isSensitive: model.isSensitive)

        let chip = chip
        // ラベルを消すときは、薄くなる間も文字が残るよう、前の文字のままにする。
        // 返信先から引き継いだ注意書きは、注意書きの欄に見えているので、ラベルには書かない。
        if let chip {
            let previous = replyLabelSwitchSnapshot(to: chip)
            setReplyTitle(chip.title)
            replyButton.configuration?.image = Self.chipSymbol(chip.symbolName)
            placeChipIcon(in: replyButton)
            replyButton.accessibilityHint = chip.hint
            replyClearButton.accessibilityLabel = chip.clearLabel
            if let previous {
                crossfadeReplyLabel(from: previous)
            }
        }
        setRowShown(replyRow, isOpen && chip != nil)
        setRowShown(accountRow, isOpen && writingAccount != nil)
        // 編集、削除して再投稿、予約の再投稿の間は戻せないので、×を隠す。やめるのはそれぞれのラベルの×で、やめると今のアカウントに戻る。
        // 隠しても場所は空けたままにし、行の高さと名前の位置を変えない。
        accountClearButton.alpha = model.pointsToServerPost ? 0 : 1
        accountClearButton.isUserInteractionEnabled = accountClearButton.alpha > 0
        accountClearButton.isAccessibilityElement = accountClearButton.alpha > 0

        // 行を消すときは、薄くなる間も日時が残るよう、前の日時のままにする。
        if let scheduledAt = model.scheduledAt {
            let title = ScheduleDateText.title(for: scheduledAt, now: model.now(), calendar: model.calendar)
            if scheduleDateButton.configuration?.title != title {
                scheduleDateButton.configuration?.title = title
            }
            // 日時のラベルを行の先頭に置くので、日時の前の文は出さない。今の文言は日時から始まり、前の文はない。
            let row = ComposeTexts.scheduledPost(date: title)
            scheduleSuffixLabel.text = String(row.text[row.emphasis.upperBound...])
            scheduleDateButton.accessibilityLabel = ComposeTexts.scheduleDate
            scheduleDateButton.accessibilityValue = ScheduleDateText.spokenTitle(for: scheduledAt, now: model.now(), calendar: model.calendar)
        }
        setRowShown(scheduleRow, isOpen && model.scheduledAt != nil)

        let attachmentItems = attachmentItems()
        attachmentStrip.update(attachmentItems, isLocked: model.isPosting, sensitivityToggle: model.mediaSensitivityToggle)
        mediaViewer?.update(items: viewerItems())
        setRowShown(attachmentStrip, isOpen && !model.attachments.isEmpty)

        applyPollEditorContent()
        // 投票の欄を外したときや、選択肢を消したときは、隠れた入力欄にキーボードを残さず本文へ移す。
        let pollFields = model.poll == nil ? [] : pollEditor.fields
        if let field = lastFocusedInput as? ComposeLineField, field !== spoilerField, !pollFields.contains(where: { $0 === field }) {
            if field.isFirstResponder {
                textView.becomeFirstResponder()
            }
            lastFocusedInput = textView
        }
        setRowShown(pollEditor, isOpen && model.poll != nil)
        applyPollTopLimit()
        updatePollFolding()

        let option = model.visibilityOption
        visibilityButton.configuration?.image = UIImage(systemName: option.symbolName)
        visibilityButton.accessibilityLabel = ComposeToolItem.visibility.title
        visibilityButton.accessibilityValue = [option.title, model.showsLocalOnly && model.isLocalOnly ? ComposeTexts.localOnly : nil, model.shownQuotePolicy.map { ComposeTexts.quotePolicyValue($0.title) }].compactMap { $0 }.joinedAsTextList
        visibilityButton.largeContentTitle = option.title
        visibilityButton.menu = visibilityMenu(title: ComposeToolItem.visibility.title)

        updateToolButtons()

        remainingLabel.text = "\(model.remainingCharacters)"
        remainingLabel.textColor = model.remainingCharacters < 0 ? .systemRed : .secondaryLabel
        remainingLabel.accessibilityLabel = model.remainingCharactersLabel
        remainingLabel.largeContentTitle = remainingLabel.accessibilityLabel
        sendButton.isEnabled = model.canPost || model.isWaitingForMedia
        sendButton.configuration?.showsActivityIndicator = model.isPosting
        // 予約している間は、選択すると予約されることを、選択する前に分かるようにする。
        let sendSymbol = model.scheduledAt != nil ? "clock" : "arrow.up"
        if sendButton.configuration?.image != UIImage(systemName: sendSymbol) {
            sendButton.configuration?.image = UIImage(systemName: sendSymbol)
        }
        sendButton.accessibilityLabel = model.sendButtonTitle
        sendButton.largeContentTitle = sendButton.accessibilityLabel

        applyRestContent(chip: chip, attachments: attachmentItems)
        presentErrorIfNeeded()
        logOverlappingRows(after: "update")
    }

    private func attachmentItems() -> [ComposeAttachmentStrip.Item] {
        model.attachments.map { attachment in
            ComposeAttachmentStrip.Item(
                attachment: attachment,
                local: model.localMedia[attachment.id],
                status: model.attachmentStatus(of: attachment.id) ?? .uploading,
                progress: model.attachmentProgress(of: attachment.id),
                isSensitive: model.isSensitive
            )
        }
    }

    /// 書いていないときの1行を、今の下書きに合わせる。
    private func applyRestContent(chip: ComposeContextChip?, attachments: [ComposeAttachmentStrip.Item]) {
        restContent.configure(symbolName: chip?.symbolName, showsSchedule: model.scheduledAt != nil, attachments: attachments, text: restText(), isPosting: model.isPosting)
        restRow.accessibilityValue = restAccessibilityValue(chip: chip, attachments: attachments)
    }

    /// 書いている間にラベルやサムネイルの列を出したり消したりするときは、パッと切り替えず、行を薄くしながら縮める（広げる）。
    /// パッと切り替えると、バーの高さが一瞬で変わり、上端とタイムラインの下の余白が飛んで見える。
    /// 書いていないときは、バーの形を変える動きの中で行を出し入れするので、ここでは動かさない。
    private func setRowShown(_ row: UIView, _ shown: Bool) {
        guard row.isHidden == shown else { return }
        guard isOpen, bar.window != nil else {
            setRowHidden(row, !shown)
            row.alpha = shown ? 1 : 0
            return
        }
        if shown {
            row.alpha = 0
        }
        UIView.animate(withDuration: tuning.value(of: TuningCatalog.composeMorphDuration), delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.setRowHidden(row, !shown)
            row.alpha = shown ? 1 : 0
            self.host?.view.layoutIfNeeded()
        }
    }

    /// 出ているラベルの中身が替わるなら、替わる前のラベルのスナップショット。替わらないか、ラベルが見えていなければnil。
    private func replyLabelSwitchSnapshot(to chip: ComposeContextChip) -> UIView? {
        guard isOpen, bar.window != nil, !replyRow.isHidden, replyRow.alpha > 0, !UIAccessibility.isReduceMotionEnabled,
              replyButton.configuration?.title != chip.title || replyButton.configuration?.image != Self.chipSymbol(chip.symbolName)
        else { return nil }
        return replyButton.snapshotView(afterScreenUpdates: false)
    }

    /// 書いている間に返信先や引用元を替えたら、前のラベルを薄くしながら、新しいラベルを前の幅から新しい幅へ広げて（縮めて）フェードインさせる。
    /// 次の並べ直しに任せると、ラベルの幅と文字が1フレームで切り替わるため。
    private func crossfadeReplyLabel(from previous: UIView) {
        guard let host else { return }
        // 前の入れ替えの途中なら、ラベルは前の行き先の幅へ向かっている途中なので、行き先ではなく見えている形に置く。
        previous.frame = replyButton.layer.presentation()?.frame ?? replyButton.frame
        previous.isUserInteractionEnabled = false
        replyRow.addSubview(previous)
        replyButton.stopFading(at: 0)
        UIView.animateSpring(duration: tuning.value(of: TuningCatalog.composeReplyLabelSwitchDuration), in: host.view) {
            previous.alpha = 0
            self.replyButton.alpha = 1
            host.view.layoutIfNeeded()
        } completion: {
            previous.removeFromSuperview()
        }
    }

    /// ラベルの文字を入れ、ラベルの大きさを測り直させる。
    /// ラベルは文字のないアイコンだけの大きさで並べられたあと、文字を入れても大きさが変わらず、文字がカプセルの外に切れて見えなくなったことがある
    /// （投稿に返信したあと、同じ投稿のブーストを返信に選び直したとき、実機で起きた）。
    private func setReplyTitle(_ title: String?) {
        if replyButton.configuration?.title != title {
            replyButton.configuration?.title = title
        }
        replyButton.invalidateIntrinsicContentSize()
        replyRow.setNeedsLayout()
    }

    private var chip: ComposeContextChip? { model.contextChip }

    /// 書いていないときの1行に、ラベルのアイコンとサムネイルに続けて出す、自分で書いた本文。何も書いていなければ書き出しを促す。
    /// 改行は空白にし、前後の空白は外す。開閉で入力欄の同じ文字と行き来するので、文字の属性は入力欄の文字のものを使う。
    /// 先頭が本文の何文字目かを`restTextStart`に残す。
    private func restText() -> NSAttributedString {
        let typed = model.typedText
        // 自分で書いた本文は、返信の宛先などの後ろにある、本文の終わりの部分。
        let typedStart = (model.text as NSString).length - (typed as NSString).length
        let collapsed = typed.replacingOccurrences(of: "\n", with: " ")
        let leading = collapsed.prefix { $0.isWhitespace && !$0.isNewline }
        let body = collapsed.trimmingCharacters(in: .whitespaces)
        let storage = textView.textStorage
        let range = NSRange(location: typedStart + (String(leading) as NSString).length, length: (body as NSString).length)
        guard !body.isEmpty, storage.string == model.text, NSMaxRange(range) <= storage.length else {
            restTextStart = nil
            return Self.placeholderText()
        }
        restTextStart = range.location
        let text = NSMutableAttributedString(attributedString: Self.drawableText(storage.attributedSubstring(from: range)))
        (text.string as NSString).enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byComposedCharacterSequences) { substring, range, _, _ in
            if substring == "\n" {
                text.replaceCharacters(in: range, with: " ")
            }
        }
        return text
    }

    private static func placeholderText() -> NSAttributedString {
        NSAttributedString(string: ComposeTexts.textPlaceholder, attributes: [.font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.placeholderText])
    }

    /// 入力欄の文字を、入力欄の外で同じ見え方に描ける形にする。色は文字の色に揃える。入力欄の文字には、リンクにタイトルを付ける動きの間だけ
    /// 透明の色が付いていて、そのままコピーすると、カプセルの本文が次に下書きが変わるまで見えなくなるため。
    private static func drawableText(_ text: NSAttributedString) -> NSAttributedString {
        let drawable = NSMutableAttributedString(attributedString: text)
        drawable.addAttribute(.foregroundColor, value: UIColor.label, range: NSRange(location: 0, length: drawable.length))
        return drawable
    }

    /// 書いていないときの1行の読み上げ。
    private func restAccessibilityValue(chip: ComposeContextChip?, attachments: [ComposeAttachmentStrip.Item]) -> String {
        ComposeTexts.restAccessibilityValue(
            chipTitle: chip?.title,
            attachmentCount: attachments.count,
            onlyImages: attachments.allSatisfy { ($0.local?.displayKind ?? $0.attachedMedia?.type) == .image },
            hasFailedAttachment: attachments.contains(where: { $0.status == .failed || $0.status == .descriptionFailed }),
            scheduledDate: model.scheduledAt.map { ScheduleDateText.spokenTitle(for: $0, now: model.now(), calendar: model.calendar) },
            text: restText().string,
            isPosting: model.isPosting
        )
    }

    /// 画面を出し入れしている途中で出せなければ、出し入れを終えたときに呼び直して知らせる。
    private func presentErrorIfNeeded() {
        guard let reason = model.postError, !isPresentingAlert, let presenter = presenterForErrors, presenter.presentedViewController == nil else { return }
        logger.info("compose: presenting post error (focused=\(self.isInputFocused) editing=\(self.isEditing) picker=\(self.mediaPicker != nil))")
        let alert = UIAlertController.failure(title: ComposeTexts.postFailedTitle(isScheduled: model.scheduledAt != nil), reason: reason) { [weak self] in
            self?.model.postError = nil
            self?.alertDidClose()
        }
        presentKeepingInput(alert, from: presenter)
    }

    /// 削除して再投稿するのをやめる。元の投稿を削除した（かもしれない）なら、中身はもう下書きにしか残っていないので、捨ててよいか聞く。
    private func cancelRedrafting() {
        guard let confirmation = Confirmation.discardingRedraft(draft: model) else {
            cancelStatusEdit()
            return
        }
        guard !isPresentingAlert, let presenter = presenterForErrors, canPresent(on: presenter, retrying: { $0.cancelRedrafting() }) else { return }
        let alert = UIAlertController(confirmation, preferredStyle: .alert, onClose: { [weak self] in self?.alertDidClose() }) { [weak self] _ in
            self?.cancelStatusEdit()
        }
        presentKeepingInput(alert, from: presenter)
    }

    /// ＋の「下書きを破棄」。捨てると失われる書いたものがあれば、捨ててよいか聞く。
    /// 聞いている間に送り始めていたら、`discardDraft()`が捨てずに断る。
    private func confirmDiscardingDraft() {
        guard model.canDiscardDraft else { return }
        guard let confirmation = Confirmation.discardingDraft(draft: model) else {
            logger.info("compose: discard draft without confirmation")
            discardDraft()
            return
        }
        guard !isPresentingAlert, let presenter = presenterForErrors, canPresent(on: presenter, retrying: { $0.confirmDiscardingDraft() }) else { return }
        let alert = UIAlertController(confirmation, preferredStyle: .alert, onClose: { [weak self] in self?.alertDidClose() }) { [weak self] _ in
            self?.logger.info("compose: discard draft confirmed")
            self?.discardDraft()
        }
        presentKeepingInput(alert, from: presenter)
    }

    /// アラートやシートを、書いている状態を保ったまま出す。閉じたら`alertDidClose()`を呼ぶ。
    ///
    /// アラートは表示されるとファーストレスポンダーになるため、何もしないとキーボードが下がって投稿欄がカプセルに戻り、書いていたところから直せない。
    /// 添付のビューアと同じく、出す前に自分でキーボードを閉じ、バーをキーボードの高さに留め、閉じたら最後に書いていた入力欄にキーボードを戻す。
    /// シートやビューアの上に出したら、閉じても入力欄にキーボードを戻さない。戻すと、その画面の上にキーボードが出るため。
    /// - Parameter holdsBar: バーをキーボードの高さに留める。下から上がって投稿欄を隠すシートでは留めない。
    private func presentKeepingInput(_ alert: UIViewController, from presenter: UIViewController, holdsBar: Bool = true) {
        isPresentingAlert = true
        alertReturnsFocus = presenter === (presenterAboveInlineCompose?() ?? host)
        if bottomSheet == nil, isInputFocused {
            // ハードウェアキーボードでは、閉じたあとに上がりきった通知が来ず、留めると外れなくなる。ソフトウェアキーボードが出ているときだけ留める。
            if holdsBar, currentKeyboardHeight > Self.softwareKeyboardMinimumHeight {
                setHoldAboveKeyboard(height: currentKeyboardHeight)
            }
            resignInput()
        }
        presenter.present(alert, as: .transient, animated: true)
    }

    private func alertDidClose() {
        isPresentingAlert = false
        guard alertReturnsFocus, bottomSheet == nil, isEditing else { return }
        refocusAfterClosing()
    }

    // MARK: - 添付のビューア

    /// 添付を選択したら、タイムラインと同じビューアで開く。失敗したものも開き、上の中央の失敗の表示から理由と再送する操作を出す。
    ///
    /// ビューアは表示されるとファーストレスポンダーになるため、何もしないとキーボードが下がって投稿欄がカプセルに戻り、サムネイルの列が隠れて閉じる画像の戻り先がなくなる。
    /// 開く前に自分でキーボードを閉じ、バーをキーボードの高さに留め、開いている間は書いている状態を解かない。
    /// 入力欄をファーストレスポンダーのまま開くと、閉じた時点でUIKitが入力欄にキーボードを戻し、閉じ始めの画像が止まって見えたため、キーボードは閉じる動きが終わってから戻す。
    private func openAttachment(_ id: DraftAttachment.ID) {
        guard let host, isOpen, let index = model.attachments.firstIndex(where: { $0.id == id }) else { return }
        guard mediaViewer == nil else {
            logger.info("open attachment viewer ignored: viewer is still shown")
            return
        }
        logger.info("open attachment viewer index=\(index, privacy: .public) count=\(self.model.attachments.count, privacy: .public)")
        mediaViewerGeneration += 1
        let generation = mediaViewerGeneration
        isShowingMediaViewer = true
        // 前のビューアを閉じた直後に開き直したら、閉じたあとのキーボードの通知はもう待たない。待ったままだと、開き直すときに入力欄を閉じた通知で、ビューアを出している間にバーを外してしまう。
        isWaitingForKeyboardAfterClosing = false
        if bottomSheet == nil, isInputFocused {
            // ハードウェアキーボードでは、閉じたあとに上がりきった通知が来ず、留めると外れなくなる。ソフトウェアキーボードが出ているときだけ留める。
            if currentKeyboardHeight > Self.softwareKeyboardMinimumHeight {
                setHoldAboveKeyboard(height: currentKeyboardHeight)
            }
            resignInput()
        }
        let viewer = MediaViewerController(
            items: viewerItems(),
            startIndex: index,
            store: AppDependencies.mediaImages,
            dragToDismiss: TuningCatalog.dragToDismiss(in: tuning),
            // バーの奥と手前の描き分けは、タイムラインのバーのためのもので、投稿欄のサムネイルには使わない。
            timing: MediaViewerController.Timing(tuning: tuning, drawsUnderBars: false),
            editing: MediaViewerController.Editing(
                descriptionLimit: model.mediaDescriptionLimit,
                descriptionRemainingThreshold: Int(tuning.value(of: TuningCatalog.mediaDescriptionRemainingThreshold)),
                descriptionMaxLines: Int(tuning.value(of: TuningCatalog.mediaDescriptionMaxLines)),
                menuElements: { [weak self] itemID in self?.viewerMenuElements(for: itemID) ?? [] },
                commitDescription: { [weak self] itemID, text in
                    guard let id = UUID(uuidString: itemID) else { return }
                    self?.model.setDescription(text, of: id)
                },
                showFailure: { [weak self] itemID, presenter in
                    guard let id = UUID(uuidString: itemID) else { return }
                    self?.presentAttachmentFailure(id, from: presenter)
                },
                canEditDescription: { [weak self] in !(self?.model.isPosting ?? true) }
            ),
            settings: settings,
            sourceTile: { [weak self] itemID in
                UUID(uuidString: itemID).flatMap { self?.attachmentStrip.tile(for: $0) }
            }
        )
        // 閉じたビューアがすぐには解放されず、weakの参照がnilに戻るのを待つと、2回目からサムネイルを選択しても開けなかった（シミュレーターで確認）。
        // 解放されない原因は調べていない。開いているかの判断は解放に頼らず、閉じた時点で参照を外して決める。
        viewer.onDismiss = { [weak self] in self?.mediaViewer = nil }
        viewer.onCloseFinish = { [weak self] in self?.mediaViewerDidFinishClosing(generation: generation) }
        mediaViewer = viewer
        // Macで動かしていても別ウィンドウにはせず、その場で開く。別のシーンと下書きをつながずに済ませるため。
        // ピッカーのシートを出していれば、その上に開き、閉じるとシートと投稿欄はそのまま残る。
        topPresenter(from: host).present(viewer, as: .screen(.compose(.attachment(index: index))), animated: false)
    }

    /// 閉じる動きが終わったら、入力欄にキーボードを戻す。ピッカーのシートを出していれば、シートの上に戻ったのでキーボードは出さない。
    private func mediaViewerDidFinishClosing(generation: Int) {
        guard generation == mediaViewerGeneration else { return }
        logger.info("attachment viewer did finish closing (picker=\(self.mediaPicker != nil))")
        isShowingMediaViewer = false
        // 開く途中や閉じる途中で、失敗を知らせられなかったら、ここで知らせる。
        defer { presentErrorIfNeeded() }
        guard bottomSheet == nil, isEditing else { return }
        focusLastInput()
        // 開いている間にハードウェアキーボードに替わると、キーボードは上がらず、上がりきった通知も来ないので、留めたバーが外れなくなる。
        // 入力欄に戻した時点ではどちらのキーボードかの通知がまだ届いていないため、次に届いた高さで決める。
        isWaitingForKeyboardAfterClosing = isInputFocused && isBarHeld
    }

    /// ビューアのメニューで、「代替テキストを編集」に続けて出す項目。画像には「トリミング」を、音声のある動画には「GIFとして送る」を、失敗したものには「再試行」も出す。
    private func viewerMenuElements(for itemID: String) -> [UIMenuElement] {
        guard let id = UUID(uuidString: itemID), let status = model.attachmentStatus(of: id) else { return [] }
        var elements: [UIMenuElement] = []
        if model.canCrop(id) {
            elements.append(UIAction(title: ComposeTexts.crop, image: UIImage(systemName: "crop")) { [weak self] _ in
                self?.presentCrop(id)
            })
        }
        if !model.isPosting, let local = model.localMedia[id], local.hasAudio == true {
            // Mastodonは音声のない動画をGIFとして扱うので、「音声を消す」ではなく、送ったあとの姿で書く。
            let removesAudio = local.removesAudio
            elements.append(UIAction(title: ComposeTexts.sendAsGIF, image: UIImage(systemName: "speaker.slash"), state: removesAudio ? .on : .off) { [weak self] _ in
                self?.model.setRemovesAudio(!removesAudio, of: id)
            })
        }
        if status == .failed || status == .descriptionFailed {
            elements.append(UIAction(title: ComposeTexts.retry, image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                self?.model.retryAttachment(id)
            })
        }
        // 送っている間と、準備を待っている間は外さない。トリミングとGIFとして送るかも出さない。
        guard !model.isPosting else { return elements }
        elements.append(UIAction(title: ComposeTexts.delete, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.removeAttachment(id)
        })
        return elements
    }

    /// ビューアの上に、添付の画像を切り抜く画面を出す。前に切り抜いていれば、その範囲から始める。
    private func presentCrop(_ id: DraftAttachment.ID) {
        guard let host, let local = model.localMedia[id], let file = local.file, let size = ImageReencoder.size(of: file.url),
              let index = model.attachments.firstIndex(where: { $0.id == id }) else { return }
        logger.info("present crop (cropped=\(local.crop != nil, privacy: .public))")
        let crop = ImageCropViewController(file: file, originalSize: size, crop: local.crop)
        crop.onFinish = { [weak self] result, preview in
            self?.model.setCrop(result, preview: preview, of: id)
        }
        topPresenter(from: host).present(crop, as: .screen(.compose(.crop(index: index))), animated: true)
    }

    /// 失敗の理由と、再送するか外すかを、`presenter`の上に出す。
    private func presentAttachmentFailure(_ id: DraftAttachment.ID, from presenter: UIViewController) {
        guard let status = model.attachmentStatus(of: id), status == .failed || status == .descriptionFailed, let title = status.title else { return }
        let local = model.localMedia[id]
        let failure = status == .failed ? local?.failure : local?.descriptionFailure
        let actions = [
            UIAlertAction(title: ComposeTexts.retry, style: .default) { [weak self] _ in self?.model.retryAttachment(id) },
            UIAlertAction(title: ComposeTexts.delete, style: .destructive) { [weak self] _ in self?.removeAttachment(id) },
        ]
        guard let failure else {
            // 理由が残っていない（失敗を記録する前に消えた）ときは、操作だけを出す。
            let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
            actions.forEach(alert.addAction)
            alert.addAction(UIAlertAction(title: ComposeTexts.cancel, style: .cancel))
            presenter.present(alert, as: .transient, animated: true)
            return
        }
        presenter.present(UIAlertController.failure(title: title, reason: ErrorPresentation(failure), actions: actions, cancelTitle: ComposeTexts.cancel), as: .transient, animated: true)
    }

    /// 添付を外す。ピッカーを出していれば、その選択からも外す。
    /// ビューアから外すときは、先にビューアを閉じ始め、戻り先のサムネイルが消えたら画像はその場で薄くなる。列の長押しから外すときはビューアを開いていない。
    private func removeAttachment(_ id: DraftAttachment.ID) {
        mediaViewer?.close()
        if let assetIdentifier = model.localMedia[id]?.assetIdentifier {
            mediaPicker?.deselect([assetIdentifier])
        }
        model.removeAttachment(id, pickerIsOpen: mediaPicker != nil)
    }

    /// ビューアで見せる中身。種類はファイルを読み込むまで分からないため、それまでは画像として扱う。
    private func viewerItems() -> [MediaViewerItem] {
        model.attachments.map { attachment in
            let status = model.attachmentStatus(of: attachment.id) ?? .uploading
            let local = model.localMedia[attachment.id]
            // 編集している投稿に付いている添付と、予約から戻した添付は、端末にファイルがないので、サーバーのメディアを見せる。
            if attachment.isAttachedToStatus || local?.file == nil, case .uploaded(let media) = attachment.state {
                return MediaViewerItem(id: attachment.id.uuidString, attached: media, description: attachment.description, status: status)
            }
            return MediaViewerItem(
                id: attachment.id.uuidString,
                kind: local?.displayKind ?? .image,
                description: attachment.description,
                // リサイズしたら、投稿される中身を確かめられるよう、リサイズ後のファイルを出す。
                // 切り抜いたら、送るファイルを作り終えるまでは元のファイルを出さず、切り抜いたサムネイルを出す。
                file: local?.sending ?? (local?.crop == nil ? local?.file : nil),
                thumbnail: local?.thumbnail,
                status: status,
                progress: model.attachmentProgress(of: attachment.id),
                reduction: local?.reduction
            )
        }
    }

    /// `presenter`（`topPresenter(from:)`で得た画面）に、今すぐモーダルビューを出せるか。
    /// ほかの画面が閉じていく途中は、まだ重ねられない。選択した操作を失わないよう、閉じ終えてから`action`でやり直し、falseを返す。
    /// やり直すときは、出すかどうかと書いている状態の扱いを、そのときの状態で決め直す。
    /// 待っている間にまた選択されたら、最後に選択された操作だけをやり直す。選択した数だけやり直すと、同じモーダルビューを何度も出すため。
    /// ほかの画面を出している間と、閉じていく画面のない切り替えの最中（選択した画面が開く途中など）は、やり直さずにfalseを返す。
    private func canPresent(on presenter: UIViewController, retrying action: @escaping @MainActor (InlineComposeController) -> Void) -> Bool {
        guard let closing = presenter.presentedViewController else {
            return presenter.transitionCoordinator == nil
        }
        guard closing.isBeingDismissed else { return false }
        guard pendingPresentation == nil else {
            pendingPresentation = action
            return false
        }
        logger.info("compose: waiting for a closing screen before presenting")
        pendingPresentation = action
        let waits = closing.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self, let action = pendingPresentation else { return }
            pendingPresentation = nil
            action(self)
            // やり直した操作が画面を出していれば、その画面を閉じたときに戻すので、ここでは戻さない。戻すと、その画面の上にキーボードが出るため。
            guard deferredRefocus else { return }
            deferredRefocus = false
            guard isEditing, bottomSheet == nil, let host, topPresenter(from: host) === (presenterAboveInlineCompose?() ?? host) else { return }
            focusLastInput()
        } ?? false
        if !waits {
            logger.error("compose: could not wait for a closing screen")
            pendingPresentation = nil
        }
        return false
    }

    /// シートやアラートを閉じたあと、最後に書いていた入力欄にキーボードを戻す。
    /// 閉じ終えるのを待って出し直す画面があれば、戻さずに見送る。戻すと、すぐ次の画面のために閉じ、キーボードが出かけて戻るため。
    private func refocusAfterClosing() {
        guard pendingPresentation == nil else {
            deferredRefocus = true
            return
        }
        focusLastInput()
    }

    /// いちばん手前に出している画面。閉じている途中のものは除く。
    private func topPresenter(from host: UIViewController) -> UIViewController {
        var presenter = host
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        return presenter
    }

    /// 入力が長くなったら、決めた高さまでは伸ばし、超えたら中でスクロールする。
    /// 広げている間は、チューニングの最低の行数の高さを下限に本文に合わせて伸ばし、上のセーフエリアの上端に届いたら中でスクロールする。
    private func textDidChange() {
        // 幅が決まる前に測ると1文字ずつ折り返した高さになり、短い文でもスクロールに切り替わってしまう。
        guard textView.bounds.width > 0 else { return }
        let fitting = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
        if isCollapsingFromExpanded {
            // 戻す動きの途中でスクロールを止めると、バーが動きを待たずにほぼ戻した高さまで縮んで見えた（スクロールを止めると、UIKitが入力欄の高さを動きの外で決め直すためと見ている）。
            // 動き終わるまではスクロールできるまま、高さの制約で本文に合わせる。
            // 投票の欄を出しているときは、上端を止めたままなので、戻す途中も本文から縮むよう弱い制約にする。強い制約だと、選択肢やツールバーが先に潰れる。
            let usesWeakHeight = limitsBarTopForPoll
            expandedTextHeight.constant = min(fitting, maxTextHeight)
            expandedTextHeight.isActive = usesWeakHeight
            textHeightLimit.constant = min(fitting, maxTextHeight)
            textHeightLimit.isActive = !usesWeakHeight
            return
        }
        let scrolls: Bool
        if limitsBarTopForPoll {
            // 投票の欄を出している間は、本文の高さを、ほかの行より弱い制約で本文に合わせる（上限は広げていないときと同じ）。
            // 上端に届いたら、選択肢やツールバーより先に本文が縮み、中でスクロールする。
            expandedTextHeight.constant = min(fitting, maxTextHeight)
            expandedTextHeight.isActive = true
            textHeightLimit.isActive = false
            scrolls = true
        } else {
            // 上端に届くかどうかで切り替えずに済むよう、広げている間は常にスクロールできるようにしておく。
            expandedTextHeight.constant = max(fitting, minExpandedTextHeight)
            expandedTextHeight.isActive = isExpanded
            textHeightLimit.constant = maxTextHeight
            textHeightLimit.isActive = !isExpanded && fitting > maxTextHeight
            scrolls = isExpanded || fitting > maxTextHeight
        }
        if textView.isScrollEnabled != scrolls {
            textView.isScrollEnabled = scrolls
            // スクロールを止めても、入力欄は本来の高さを測り直さない。測り直させないと、5行から4行に減らしたときに入力欄が潰れ、下のツールバーに重なった。
            textView.invalidateIntrinsicContentSize()
        }
    }

    // MARK: - 補完

    private func installCompletionList(in host: UIViewController) {
        completionList.translatesAutoresizingMaskIntoConstraints = false
        completionList.alpha = 0
        completionList.isHidden = true
        completionList.onSelect = { [weak self] candidate in self?.textCompletion.complete(with: candidate) }
        completionList.onRetry = { [weak self] in self?.completion.retry() }
        // 投稿欄より手前に置く。広げて欄の上に場所がないときは、欄の中の本文に重ねるため。
        host.view.insertSubview(completionList, aboveSubview: bar)
        let height = completionList.heightAnchor.constraint(equalToConstant: 0)
        let aboveBar = completionList.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -completionListSpacing)
        NSLayoutConstraint.activate([
            completionList.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            completionList.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            height,
            aboveBar,
        ])
        completionListHeight = height
        completionListAboveBar = aboveBar
        completionListTop = completionList.topAnchor.constraint(equalTo: host.view.topAnchor)
    }

    private func observeCompletion() {
        withObservationTracking {
            updateCompletionList()
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in self?.observeCompletion() }
        }
    }

    private func configureTextCompletion() {
        textCompletion.kinds = { [weak self] input in input === self?.textView ? Set(CompletionKind.allCases) : [.emoji] }
        textCompletion.isLocked = { [weak self] in self?.model.isPosting ?? true }
        completion.replyParticipants = { [weak self] in
            guard let self, let replyTo = model.replyTo else { return [] }
            return LocalMention.replyParticipants(of: replyTo, myAccountID: model.myAccountID)
        }
        textCompletion.replace = { input, range, text in (input as? any ComposeInput)?.write(text, replacing: range) }
        // 入力欄のコールバックが来なくても、下書きを入力欄に合わせる。
        textCompletion.onApply = { [weak self] input in
            guard let self, let input = input as? any ComposeInput else { return }
            inputDidChange(input)
            if input === textView {
                textDidChange()
            }
        }
    }

    private func completionKeys() -> CompletionKeys {
        textCompletion.keys(
            isShown: { [weak self] in self?.isCompletionListShown == true },
            growsUpward: { [weak self] in self?.completionList.growsUpward == true }
        )
    }

    /// 補完の状態を候補のリストに映す。書いていて、補完している入力欄がキーボードを出しているときだけ出す。
    private func updateCompletionList() {
        let content = completion.content
        let shows = content != nil && isEditing && (completionInput as? UIResponder)?.isFirstResponder == true
        // 出たまま候補が入れ替わるときは、ガラスの枠を1つのまま候補の数に合わせて伸び縮みさせ、増えた候補と消えた候補だけを薄くして出し入れする。
        // 候補のリストの枠は出してよい場所いっぱいに置き、ガラスの高さはSwiftUIが決めるので、続けて打って途中で向きが変わっても、見えている高さから続ける。
        let duration = tuning.value(of: TuningCatalog.completionResizeDuration)
        let animation: Animation? = isCompletionListShown && shows && duration > 0 && !UIAccessibility.isReduceMotionEnabled ? .smooth(duration: duration) : nil
        completionList.rowFadeDuration = duration
        if let content, let kind = completion.token?.kind {
            completionList.update(content, kind: kind, selectedIndex: completion.selectedIndex, animation: animation)
        }
        if shows {
            layoutCompletionList()
        }
        setCompletionListShown(shows)
    }

    private func layoutCompletionListIfShown() {
        guard isCompletionListShown else { return }
        layoutCompletionList()
    }

    /// 欄の上に置く。欄の上に2行ぶんの場所も残っていなければ（広げたときや、小さい画面で欄が上端まで伸びたとき）、打っている行のすぐ下（入りきらなければ行の上）に欄の中身に重ねる。
    /// 候補のリストの枠は、選んだ場所いっぱいにする。ガラスの枠は、その中で候補の数に合わせ、打っている文字に近い端に寄せる。
    /// 入りきらない高さは、候補のリストの中でスクロールする。
    private func layoutCompletionList() {
        guard let host, let completionListHeight, let completionListAboveBar, let completionListTop else { return }
        let wanted = completionList.contentHeight
        let safeTop = host.view.safeAreaLayoutGuide.layoutFrame.minY
        let available = bar.frame.minY - completionListSpacing * 2 - safeTop
        // 欄の上に2行ぶんの場所がなければ、欄の中身に重ねる。欄の上に出すと、上のセーフエリアを越えて画面の外へはみ出し、選べなかったため。
        let fitsAboveBar = available >= min(wanted, CompletionList.rowHeight * 2)
        var height: CGFloat
        if !fitsAboveBar, let caret = textCompletion.caretRect(in: host.view) {
            let lower = tools.convert(tools.bounds, to: host.view).minY - completionListSpacing
            let upper = bar.frame.minY + completionListSpacing
            let below = lower - (caret.maxY + completionListSpacing)
            let above = caret.minY - completionListSpacing - upper
            let top: CGFloat
            // 下に全部入れば下、入らず上なら入るなら上、どちらにも入らなければ広い方に出して中でスクロールする。
            if below >= wanted || (above < wanted && below >= above) {
                height = max(below, 0)
                top = caret.maxY + completionListSpacing
                completionList.growsUpward = false
            } else {
                height = max(above, 0)
                top = caret.minY - completionListSpacing - height
                completionList.growsUpward = true
            }
            setConstant(completionListTop, top)
            completionListAboveBar.isActive = false
            completionListTop.isActive = true
        } else {
            height = max(available, min(wanted, CompletionList.rowHeight * 2))
            completionList.growsUpward = true
            completionListTop.isActive = false
            completionListAboveBar.isActive = true
        }
        setConstant(completionListHeight, height)
    }

    /// 同じ値を入れ直すと、欄が動くたびに測り直しが続くので、変わったときだけ入れる。
    private func setConstant(_ constraint: NSLayoutConstraint, _ value: CGFloat) {
        guard abs(constraint.constant - value) > 0.5 else { return }
        constraint.constant = value
    }

    /// 出し入れは薄くするだけにする。動きの途中でも、候補のリストを選択できるようにする。
    private func setCompletionListShown(_ shown: Bool) {
        guard shown != isCompletionListShown else { return }
        isCompletionListShown = shown
        let duration = tuning.value(of: TuningCatalog.completionFadeDuration)
        if shown {
            completionList.isHidden = false
            host?.view.layoutIfNeeded()
        }
        UIView.animate(withDuration: duration, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.completionList.alpha = shown ? 1 : 0
        } completion: { _ in
            guard !self.isCompletionListShown else { return }
            self.completionList.isHidden = true
        }
    }

    // MARK: - UIコンポーネント

    private func configureRestRow() {
        restContent.translatesAutoresizingMaskIntoConstraints = false
        restRow.addSubview(restContent)
        NSLayoutConstraint.activate([
            restContent.leadingAnchor.constraint(equalTo: restRow.leadingAnchor),
            restContent.trailingAnchor.constraint(equalTo: restRow.trailingAnchor),
            restContent.centerYAnchor.constraint(equalTo: restRow.centerYAnchor),
            restRowHeight,
        ])
        restRow.addAction(UIAction { [weak self] _ in self?.beginEditing() }, for: .touchUpInside)
        restRow.isAccessibilityElement = true
        restRow.accessibilityLabel = ComposeTexts.composerLabel
        restRow.accessibilityTraits = .button
    }

    private func makeReplyRow() -> UIView {
        replyButton.configuration?.preferredSymbolConfigurationForImage = Self.chipSymbolScale
        replyButton.configuration?.titleLineBreakMode = .byTruncatingTail
        replyButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .footnote)
            return attributes
        }
        replyButton.configuration?.cornerStyle = .capsule
        replyButton.configuration?.contentInsets = Self.chipInsets
        replyButton.contentHorizontalAlignment = .leading
        replyButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let clear = replyClearButton
        clear.setContentHuggingPriority(.required, for: .horizontal)
        // ラベルは宛先の長さに合わせ、余った幅はラベルと×の間に空ける。
        replyButton.setContentHuggingPriority(.required, for: .horizontal)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [replyButton, spacer, clear])
        row.alignment = .center
        row.spacing = 6
        Self.hangChipBackground(in: row)
        return row
    }

    /// 本文の上の行（書いているアカウント、返信先、予約、注意書き）の、アバターやアイコンを置く枠の幅。アイコンはそれぞれの大きさのまま、枠の中央に置く。
    /// どの行も、枠の右から`iconColumnGap`空けて文字を始め、文字の始まりを縦に揃える。
    private static var iconColumnWidth: CGFloat { UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 18) }
    private static let iconColumnGap: CGFloat = 4
    /// アイコンを置く枠の幅と高さの制約。文字の大きさが変わったら、`applyIconColumn`で今の幅に合わせる。
    private var iconColumnConstraints: [NSLayoutConstraint] = []

    /// 文字の大きさが変わったら、アイコンを置く枠の幅と、背景の付いたラベルのアイコンの大きさと余白を、今の文字の大きさに合わせ直す。
    /// 合わせ直さないと、作ったときの文字の大きさのまま残り、行ごとに文字の始まりがずれるため。
    private func applyIconColumn() {
        for constraint in iconColumnConstraints {
            constraint.constant = Self.iconColumnWidth
        }
        scheduleDateButton.configuration?.image = Self.chipSymbol("clock")
        placeChipIcon(in: scheduleDateButton)
        if let chip {
            replyButton.configuration?.image = Self.chipSymbol(chip.symbolName)
            placeChipIcon(in: replyButton)
        }
    }

    /// 背景の付いたラベル（返信先、予約の日時）のアイコンを、ほかの行と同じ幅の枠の中央に置く。ボタンの構成には画像の枠の幅を決める設定がないため、
    /// アイコンの幅から、背景の内側の余白と、アイコンと文字の間を決める。背景は行から内側の余白の分だけ左へはみ出している（`hangChipBackground`）。
    private func placeChipIcon(in button: UIButton) {
        guard let width = button.configuration?.image?.size.width else { return }
        let side = max(0, (Self.iconColumnWidth - width) / 2)
        button.configuration?.contentInsets.leading = Self.chipInsets.leading + side
        button.configuration?.imagePadding = side + Self.iconColumnGap
    }

    /// 背景の付いたラベルのアイコン。ほかの行のアイコンと同じく、ラベルの文字と同じ文字のスタイルの、標準の段階の大きさにする。
    /// ボタンはアイコンを、文字のスタイルや大きさの指定によらずボタンの文字の大きさで描き、段階（`scale`）だけを受け付け、指定しなければlargeにする。
    /// そのためボタンには段階だけを渡し（`chipSymbolScale`）、画像には、アイコンの幅を求めるのに使う同じ大きさを持たせる。
    private static func chipSymbol(_ name: String) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))
    }

    private static let chipSymbolScale = UIImage.SymbolConfiguration(scale: .medium)

    /// 背景の付いたラベルの背景の内側の余白。アイコンの枠の左端からの余白で、アイコンを枠の中央に置く分は`placeChipIcon`が足す。
    private static let chipInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 10)

    /// 背景の付いたラベルで始まる行の、背景を内側の余白の分だけ左へはみ出させ、中のアイコンを、ほかの行のアバターやアイコンと同じ左端から始める。
    private static func hangChipBackground(in row: UIStackView) {
        row.isLayoutMarginsRelativeArrangement = true
        row.insetsLayoutMarginsFromSafeArea = false
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: -chipInsets.leading, bottom: 0, trailing: 0)
    }

    /// 書いているほかのアカウントの行。アバター、「@usernameで投稿」、今のアカウントに戻す×を並べる。
    private func makeAccountRow() -> UIView {
        let side = Self.iconColumnWidth
        accountAvatarView.contentMode = .scaleAspectFit
        accountAvatarView.tintColor = .secondaryLabel
        accountAvatarView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        accountAvatarView.translatesAutoresizingMaskIntoConstraints = false
        let avatarSize = [
            accountAvatarView.widthAnchor.constraint(equalToConstant: side),
            accountAvatarView.heightAnchor.constraint(equalToConstant: side),
        ]
        // 行を隠すと、スタックビューが高さ0の制約を付ける。それと競合しないよう、必須より1つ下げる。
        // 必須のままだと、隠した行が高さを保ったまま本文の上にはみ出して並び、開閉で本文を動かす計算が行の位置を測り直し続けて、本文が出るのが遅れた。
        for constraint in avatarSize {
            constraint.priority = .required - 1
        }
        NSLayoutConstraint.activate(avatarSize)
        iconColumnConstraints += avatarSize
        accountAvatarView.isAccessibilityElement = false

        accountLabel.font = .preferredFont(forTextStyle: .footnote)
        accountLabel.adjustsFontForContentSizeCategory = true
        accountLabel.textColor = .secondaryLabel
        accountLabel.lineBreakMode = .byTruncatingTail
        accountLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [accountAvatarView, accountLabel, spacer, accountClearButton])
        row.alignment = .center
        row.spacing = Self.iconColumnGap
        return row
    }

    /// 書いているアカウントの行を、今のアカウントに合わせる。行を消すときは、薄くなる間も名前が残るよう、前の名前のままにする。
    private func applyWritingAccount() {
        if let writingAccount {
            accountLabel.text = ComposeTexts.writingAs(username: writingAccount.username)
            accountAvatarView.image = writingAccount.avatar ?? UIImage(systemName: "person.crop.circle")
            accountRow.accessibilityLabel = accountLabel.text
        }
        setRowShown(accountRow, isOpen && writingAccount != nil)
    }

    /// 予約の行。時計と日時、「に投稿」、外すボタンを並べる。時計と日時は返信先のラベルと同じ形で、選択すると日時を選ぶシートを出す。
    private func makeScheduleRow() -> UIView {
        scheduleDateButton.configuration?.image = Self.chipSymbol("clock")
        scheduleDateButton.configuration?.preferredSymbolConfigurationForImage = Self.chipSymbolScale
        scheduleDateButton.configuration?.titleLineBreakMode = .byTruncatingTail
        scheduleDateButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .footnote)
            return attributes
        }
        scheduleDateButton.configuration?.cornerStyle = .capsule
        scheduleDateButton.configuration?.contentInsets = Self.chipInsets
        placeChipIcon(in: scheduleDateButton)
        scheduleDateButton.setContentHuggingPriority(.required, for: .horizontal)
        scheduleDateButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let suffix = scheduleSuffixLabel
        suffix.font = .preferredFont(forTextStyle: .footnote)
        suffix.adjustsFontForContentSizeCategory = true
        suffix.textColor = .secondaryLabel
        suffix.setContentHuggingPriority(.required, for: .horizontal)
        suffix.setContentCompressionResistancePriority(.required, for: .horizontal)
        suffix.isAccessibilityElement = false

        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "xmark.circle.fill")
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero
        let clear = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.toggleSchedule() })
        clear.accessibilityLabel = ComposeTexts.cancelSchedule
        clear.setContentHuggingPriority(.required, for: .horizontal)
        clear.setContentCompressionResistancePriority(.required, for: .horizontal)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [scheduleDateButton, suffix, spacer, clear])
        row.alignment = .center
        row.spacing = 6
        row.setCustomSpacing(4, after: scheduleDateButton)
        Self.hangChipBackground(in: row)
        return row
    }

    /// 注意書きの行。アイコン、入力欄、外すボタンを並べ、下に線を引いて本文と分ける。
    private func makeSpoilerRow() -> UIView {
        let icon = UIImageView(image: UIImage(systemName: "exclamationmark.triangle"))
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        icon.contentMode = .center
        let iconWidth = icon.widthAnchor.constraint(equalToConstant: Self.iconColumnWidth)
        iconWidth.isActive = true
        iconColumnConstraints.append(iconWidth)
        icon.tintColor = .secondaryLabel
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.isAccessibilityElement = false

        spoilerField.font = .preferredFont(forTextStyle: .body)
        spoilerField.adjustsFontForContentSizeCategory = true
        // 本文と同じく、自分の文で言語が分からないため、設定の字形で描く。
        spoilerField.followGlyphLanguage(of: settings)
        spoilerField.placeholder = ComposeToolItem.spoiler.title
        spoilerField.accessibilityLabel = ComposeToolItem.spoiler.title
        spoilerField.returnKeyType = .next
        spoilerField.delegate = self
        spoilerField.onSubmit = { [weak self] in self?.submit() }
        spoilerField.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            inputDidChange(spoilerField)
            textCompletion.textDidChange(in: spoilerField)
        }, for: .editingChanged)
        spoilerField.completionKeys = completionKeys()

        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "xmark.circle.fill")
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero
        let clear = spoilerClearButton
        clear.configuration = configuration
        clear.addAction(UIAction { [weak self] _ in self?.setSpoilerShown(false) }, for: .primaryActionTriggered)
        clear.setContentHuggingPriority(.required, for: .horizontal)
        clear.setContentCompressionResistancePriority(.required, for: .horizontal)

        let content = UIStackView(arrangedSubviews: [icon, spoilerField, clear])
        content.alignment = .center
        content.spacing = Self.iconColumnGap
        content.translatesAutoresizingMaskIntoConstraints = false
        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        let row = UIView()
        row.addSubview(content)
        row.addSubview(separator)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            content.topAnchor.constraint(equalTo: row.topAnchor, constant: 6),
            content.bottomAnchor.constraint(equalTo: separator.topAnchor, constant: -6),
            separator.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),
        ])
        return row
    }

    private func configureBar() {
        bar.translatesAutoresizingMaskIntoConstraints = false
        // 書いていないときは細いカプセル、書いているときは角の丸い板にする。
        bar.cornerConfiguration = .capsule(maximumRadius: 24)
        configureRestRow()
        // キーボードを指に付いて動かせるのは、引いて閉じる設定のスクロールビューを引いたときだけなので、バーの中身をスクロールビューに載せる。
        // 中身は動かさず、指の動きだけをキーボードに伝える。
        dragArea.translatesAutoresizingMaskIntoConstraints = false
        dragArea.keyboardDismissMode = .interactive
        dragArea.alwaysBounceVertical = true
        dragArea.showsVerticalScrollIndicator = false
        dragArea.contentInsetAdjustmentBehavior = .never
        dragArea.delaysContentTouches = false
        dragArea.delegate = self

        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
        // 文字に加えて、画像と動画をペーストで受け付ける。届いた項目は`pasteDelegate`で、文字は本文に、メディアは添付に振り分ける。
        // 注意書きの欄にはメディアを付けられないので、文字だけのまま。
        let pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        pasteConfiguration.addAcceptableTypeIdentifiers(LocalMediaLoader.mediaTypes.map(\.identifier))
        textView.pasteConfiguration = pasteConfiguration
        textView.pasteDelegate = self
        textView.canPasteMedia = { [weak self] in
            (self?.model.canPasteMedia ?? false) && LocalMediaLoader.pasteboardHasMedia(.general)
        }
        textView.onSubmit = { [weak self] in self?.submit() }
        // 回転やウィンドウの幅の変化で折り返す行の数が変わると、広げている間の本文の高さが合わなくなるため、測り直す。
        // 折り返し直されるので、ハイライトしたURLの枠やきらめきも並べ直す。
        // 投票の欄を折りたたむかも、要る高さが変わるので決め直す。キーボードの通知が来ないこともあるため。
        // 通知の時点では、投票の欄はまだ前の幅と文字の大きさで並んでいるので、並べ終えてから決める。
        textView.onWidthChange = { [weak self] in
            self?.textDidChange()
            self?.linkTitleEffects.layoutDidChange()
            self?.updatePollFoldingAfterLayout()
        }
        // 文字の大きさが変わっても、行の高さが変わって広げている間の本文の高さが合わなくなるため、測り直す。
        // 本文の上の行の、アイコンを置く枠とアイコンの大きさも合わせ直す。
        textView.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { [weak self] (_: UITextView, _) in
            self?.applyIconColumn()
            self?.textDidChange()
            self?.linkTitleEffects.layoutDidChange()
            self?.updatePollFoldingAfterLayout()
        }
        textView.completionKeys = completionKeys()
        textView.overlayControl = { [weak self] point in self?.linkTitleEffects.highlight(at: point) }
        textView.accessibilityLabel = ComposeTexts.textLabel
        // 広げて上端に届いたときや、行が収まらない高さでは、本文から縮める。
        textView.setContentHuggingPriority(.defaultLow - 1, for: .vertical)
        textView.setContentCompressionResistancePriority(.defaultLow - 1, for: .vertical)
        // 書いている文字は自分の文で言語が分からないため、設定の字形で描く。
        textView.followGlyphLanguage(of: settings)

        placeholderLabel.attributedText = Self.placeholderText()
        placeholderLabel.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: TextLineView, _) in
            label.attributedText = Self.placeholderText()
        }
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        textView.addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: textView.textContainerInset.top),
        ])

        visibilityButton.configuration?.baseForegroundColor = .label
        visibilityButton.showsMenuAsPrimaryAction = true
        expandButton.configuration?.baseForegroundColor = .label

        // 行の文字の大きさの上限を効かせるため、アプリ全体の文字の大きさではなく、ラベルの置かれた場所の文字の大きさで決め、変わるたびに決め直す。
        // 残り文字数は1段下で止める。投稿の上限が1000文字以上のサーバーで4桁になっても、375pt幅の端末で＋と4項目を行に残すため。
        remainingLabel.maximumContentSizeCategory = .extraExtraLarge
        remainingLabel.showsLargeContentViewer = true
        remainingLabel.font = Self.remainingFont(for: remainingLabel.traitCollection)
        remainingLabel.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (label: UILabel, _) in
            label.font = Self.remainingFont(for: label.traitCollection)
        }
        remainingLabel.setContentHuggingPriority(.required, for: .horizontal)
        sendButton.configuration?.image = UIImage(systemName: "arrow.up")
        sendButton.configuration?.cornerStyle = .capsule
        // 投稿欄のガラスの中にあるので、モノトーンでは白い背景に黒いアイコンにできない。
        sendButton.followsGlassAccent(monochromeFill: .tertiarySystemFill)
        sendButton.accessibilityLabel = ComposeTexts.send
        sendButton.setContentHuggingPriority(.required, for: .horizontal)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addButton.configuration?.image = UIImage(systemName: "plus")
        addButton.configuration?.baseForegroundColor = .label
        addButton.accessibilityLabel = ComposeTexts.add
        addButton.showsMenuAsPrimaryAction = true
        // 「投稿するアカウント」の行に、開いている間に届いたアバターを差し替える。
        watchMenuIcons(of: addButton)
        configureLanguageBadge()
        // 開くたびに項目を作り直し、添付できるかやシートを出しているかを、その時点の状態で出す。
        addButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.addMenuElements() ?? [])
        }])
        tools.onLayout = { [weak self] in self?.placeToolsAfterLayout() }
        // 公開範囲、展開、添付などの項目のボタンと＋は、設定の並びに合わせて`arrangeToolButtons`が前に置く。
        for view in [spacer, remainingLabel, sendButton] {
            tools.addArrangedSubview(view)
        }
        for button in [addButton] + toolButtons.values {
            fitToolButtonWidth(button)
        }
        if let language = toolButtons[.language] {
            // コードは長さが言語で違う（`ZH-TW`、`MN-MONG`）ので、幅をアイコンのボタンと同じに留め、入りきらなければ縮める。
            language.widthAnchor.constraint(lessThanOrEqualToConstant: toolButtonWidth).isActive = true
            language.configuration?.titleLineBreakMode = .byClipping
            language.titleLabel?.adjustsFontSizeToFitWidth = true
            language.titleLabel?.minimumScaleFactor = 0.5
        }
        tools.alignment = .center
        tools.spacing = 0
        tools.setCustomSpacing(sendSpacing, after: remainingLabel)
        // 文字を大きくしても、アイコン、残り文字数、送信は標準の最大で止める。アクセシビリティの大きさまで大きくすると、402pt幅の端末でも行に＋と1項目しか出なかった。止めた分は、長押しの拡大表示で補う。
        tools.maximumContentSizeCategory = .extraExtraExtraLarge
        tools.addInteraction(UILargeContentViewerInteraction())
        // 公開範囲と展開の名前は状態で変わるので、名前を付けるところで拡大表示の名前も付ける。
        for button in [addButton, sendButton] + toolButtons.values {
            button.showsLargeContentViewer = true
            if button.largeContentTitle == nil {
                button.largeContentTitle = button.accessibilityLabel
            }
        }
        attachmentStrip.onSelect = { [weak self] id in self?.openAttachment(id) }
        attachmentStrip.onMove = { [weak self] id, index in self?.model.moveAttachment(id, to: index) }
        attachmentStrip.onRemove = { [weak self] id in self?.removeAttachment(id) }
        attachmentStrip.onSetSensitive = { [weak self] sensitive in self?.setMediaSensitive(sensitive) }
        attachmentStrip.onContextMenuWillShow = { [weak self] in self?.holdBarForContextMenu() }
        attachmentStrip.onContextMenuWillEnd = { [weak self] in self?.contextMenuWillEnd() }
        configurePollEditor()
        for view in [restRow, accountRow, replyRow, scheduleRow, spoilerRow, attachmentStrip, textView, pollEditor, tools] {
            stack.addArrangedSubview(view)
        }
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.contentView.addSubview(dragArea)
        dragArea.addSubview(stack)
        let content = dragArea.contentLayoutGuide
        let frame = dragArea.frameLayoutGuide
        NSLayoutConstraint.activate([
            dragArea.leadingAnchor.constraint(equalTo: bar.contentView.leadingAnchor),
            dragArea.trailingAnchor.constraint(equalTo: bar.contentView.trailingAnchor),
            dragArea.topAnchor.constraint(equalTo: bar.contentView.topAnchor),
            dragArea.bottomAnchor.constraint(equalTo: bar.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            stackTop,
            stackBottom,
            // 中身の大きさをバーの大きさに揃え、バーの高さは中身から決める。
            content.widthAnchor.constraint(equalTo: frame.widthAnchor),
            content.heightAnchor.constraint(equalTo: frame.heightAnchor),
        ])
    }
}

extension InlineComposeController: UITextViewDelegate {
    /// 変形の途中に本文をスクロールし始めたら、終わりの形にする。変形で動かしている複製は、置き換える前に見えていた範囲しかないため。
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === textView else { return }
        linkTitleEffects.finishMorph()
    }

    /// 入力バーを引いても中身は動かさない。入力欄も同じ通知を受けるため、バーのスクロールビューだけを止める。
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // 候補のリストを欄に重ねている間に本文をスクロールしたら、打っている行に付けた候補のリストも動かす。
        if scrollView === textView {
            layoutCompletionListIfShown()
            return
        }
        guard scrollView === dragArea, scrollView.contentOffset != .zero else { return }
        scrollView.contentOffset = .zero
    }

    /// バーを下へ引いて離したときの速さを記録しておく。キーボードが下がりきって書き終えたときに、カプセルの写真を散らばらせる強さに使う。
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard scrollView === dragArea else { return }
        barFling = (velocity: scrollView.panGestureRecognizer.velocity(in: scrollView).y, time: mediaTime())
    }

    /// 入力欄の文が変わったことを、下書きに伝える。
    private func inputDidChange(_ input: any ComposeInput) {
        guard let field = composeField(of: input) else { return }
        if input.isRewriting || isReplacingLink {
            // カーソルの位置は、書き換わったところと関係がない。
            model.inputDidChange(input.currentText, in: field)
        } else {
            model.inputDidChange(input.currentText, in: field, replacing: input.replacedSelection, caret: input.caret, by: input.undoStep, startsUndo: input.startsUndo)
        }
        input.replacedSelection = nil
        if case .pollOption = field {
            pollOptionsDidChange()
        }
    }

    func textViewDidChange(_ textView: UITextView) {
        inputDidChange(self.textView)
        if !isReplacingLink {
            linkTitleEffects.textDidChange(textView.text)
        }
        textDidChange()
        animateTextHeightChange()
        textCompletion.textDidChange(in: textView)
        followTextMorph()
    }

    /// 開く途中に打ったら、本文を動かすかたまりで本物を描き続けられるかを確かめる。測った行のまま末尾に打ち足しただけなら、そのまま動かし、
    /// 打ち足した文字とカーソルを見せる。行の途中に打ったり折り返しが変わったりしたら、かたまりを外して本物を見せる。
    /// 外すと、かたまりがあった位置から本物の位置へ文字が1フレームで移るが、打った文字を隠したまま、打つ前の文字を動かし続けるよりよいため。
    private func followTextMorph() {
        guard isEditing, textMorph.isMorphing else { return }
        textView.layoutIfNeeded()
        if textView.text.hasPrefix(textMorphBaseText), let side = fieldTextSide(), textMorph.keepsLines(of: side) {
            textMorph.refreshConcealment()
        } else {
            textMorph.finishNow()
        }
    }

    /// 改行や折り返しで本文の行が増減したら、欄の高さを動きの中で変える。入力欄が自分の高さを決め直すのを次の並べ直しに任せると、
    /// 欄の上端が1行分一度に飛ぶため。リンクのタイトルの変形の間は、変形の動きが並べ直すので行わない。
    private func animateTextHeightChange() {
        // 視差効果を減らす設定では、動かさずに次の並べ直しに任せる。
        guard !isReplacingLink, !textView.isScrollEnabled, !UIAccessibility.isReduceMotionEnabled, let host, host.view.window != nil else { return }
        let fitting = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
        guard abs(fitting - textView.bounds.height) > 0.5 else { return }
        // 入力欄は文字を切り抜かないため、伸ばす途中は、増えた行が下のツールバーに重なって見える。伸ばしている間だけ切り抜く。
        // ふだんは切り抜かない。入力欄の上に重ねるUIパーツ（ハイライトしたURLなど）が枠の外へ出ることがあるため。
        textHeightAnimations += 1
        textView.clipsToBounds = true
        animateTextHeight(tuning.value(of: TuningCatalog.composeTextGrowDuration), host.view) {
            host.view.layoutIfNeeded()
            self.layoutCompletionListIfShown()
            host.view.layoutIfNeeded()
        } _: {
            self.textHeightAnimations -= 1
            // 動きの途中に行が増えて中でスクロールするようになっていたら、切り抜いたままにする。スクロールしているときに外すと、枠の外の行が下のツールバーに重なった。
            if self.textHeightAnimations == 0 {
                self.textView.clipsToBounds = self.textView.isScrollEnabled
            }
        }
    }

    /// 作文ツールで文が全部替わっても、書いた文を直したものなので、消してから書いたものとして扱わせない。
    func textViewWritingToolsWillBegin(_ textView: UITextView) {
        self.textView.isRewriting = true
    }

    func textViewWritingToolsDidEnd(_ textView: UITextView) {
        self.textView.isRewriting = false
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        // ハイライトしている間に、ハイライトしていない場所を選択してカーソルを動かしたら、ハイライトするのをやめる。
        if !isReplacingLink {
            linkTitleEffects.endSelecting(reason: "selection")
        }
        textCompletion.selectionDidChange(in: textView)
        // 本文を動かしている途中は、本物を隠す範囲からカーソルを外し直す。
        textMorph.refreshConcealment()
    }

    /// 送っている間は、送っている下書きと食い違わないよう打った文字を受け付けない。
    /// 入力欄を止める（`isEditable`を外す）とキーボードが外れて書き終えたことになり、失敗したときに書いていたところへ戻れないため、フォーカスは残す。
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard !model.isPosting else { return false }
        self.textView.willReplace(range)
        // 変形の途中に打たれたら、打つ前に終わりの形にする。透明にしていた文字の色を、打った文字の位置がずれる前に戻すため。
        linkTitleEffects.finishMorph()
        return true
    }

    func textViewShouldBeginEditing(_ textView: UITextView) -> Bool {
        inputWillBeginEditing(from: inputs.filter { $0 !== textView })
        return true
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        inputDidBeginEditing(textView)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        linkTitleEffects.editingDidEnd()
        textCompletion.endEditing(in: textView)
        inputDidEndEditing()
    }

    /// 入力欄がキーボードを出す前に呼ぶ。UIKitは、次の入力欄に出してよいかを聞いてから、前の入力欄の編集を終える。
    /// 前の入力欄がキーボードを出していれば、フォーカスを移す途中として、前の入力欄の編集が終わっても書き終えたことにしない。
    private func inputWillBeginEditing(from others: [UIResponder]) {
        if others.contains(where: \.isFirstResponder) {
            isMovingFocus = true
        }
    }

    /// シートを出している間に入力欄に触れたら、シートを閉じてキーボードに戻る。
    private func inputDidBeginEditing(_ input: UIView) {
        isMovingFocus = false
        lastFocusedInput = input
        // 書いている途中にコントロールセンターを開いて閉じると、細いカプセルに戻ったまま、隠れた入力欄に文字が入り続けた。
        // iOSが入力欄のフォーカスを外して書き終えたことにしてから、フォーカスだけを戻すと起きるので、フォーカスが戻ったら書いている状態に戻す。
        if !isEditing {
            logger.info("compose: input began editing while collapsed, expanding")
            expandForEditing()
        }
        if let input = input as? any UITextInput {
            textCompletion.inputDidBeginEditing(input)
        }
        updatePollFolding()
        // シートを入れ替える途中なら、次のシートは出さない。閉じ終わってから出すと、戻したフォーカスがまた外れるため。
        pendingSheet = nil
        guard let bottomSheet, !bottomSheet.isClosing else { return }
        logger.info("compose: closing bottom sheet because an input began editing")
        bottomSheet.close(notifiesWillClose: false)
    }

    private func inputDidEndEditing() {
        // 本文と注意書きの間でフォーカスを移しているときは、書いている状態のままにする。
        // メディアを選ぶシートを出すためにキーボードを閉じたときも同じ。
        // 添付のビューアや、投稿の失敗のアラートを開くためにキーボードを閉じたときも同じ。閉じ終わったら入力欄にキーボードを戻す。
        // シートを閉じたあとに書き終えたときは、キーボードが上がりきった通知が来ずにバーを留めたままでも、カプセルに戻す。
        guard !isMovingFocus, bottomSheet == nil, !isShowingMediaViewer, !isShowingToolLayoutSettings, !isShowingScheduleDatePicker, !isShowingLanguagePicker, !isPresentingAlert else { return }
        releaseHoldAboveKeyboard()
        setEditing(false)
        onEndEditing()
    }
}

extension InlineComposeController: UITextPasteDelegate {
    /// ペーストした項目のうち、メディアは本文に入れずに添付に回す。文字はいつもどおり本文に入れる。
    func textPasteConfigurationSupporting(_ textPasteConfigurationSupporting: any UITextPasteConfigurationSupporting, transform item: any UITextPasteItem) {
        if LocalMediaLoader.hasFileURL(item.itemProvider) {
            transformPastedFile(item)
            return
        }
        guard let type = LocalMediaLoader.pastedMediaType(in: item.itemProvider) else {
            noteInsertedText(of: item.itemProvider)
            item.setDefaultResult()
            return
        }
        item.setNoResult()
        // サーバーの上限を読む前と投稿を送っている間は、メディアだけなら「ペースト」を出さない。文字と一緒にコピーしたメディアを
        // ⌘Vやメニューでペーストしたときだけここに来て、文字だけが入る。ピッカーも開けない間で、数秒で終わるため、無視したことを表示しない。
        guard model.canPasteMedia else {
            logger.info("paste: media ignored while attaching is unavailable")
            return
        }
        pendingPastedMedia.append(LocalMediaLoader.startLoadingPasted(from: item.itemProvider, type: type))
        addPendingPastedMediaLater()
    }

    /// ペーストした文字のURLを記録する。決まりはdocs/compose.mdの「URLの後ろに続いた文字」にある。
    /// 本文に入れるのは`setDefaultResult()`に任せ、ここでは同じ項目から文字を読むだけにする。読み終える前に投稿ボタンを選択したら、`submit()`が読み終えるのを待つ。
    /// 読んでいる間に下書きを空に戻すか本文を入れ替えたら、読み終えても記録しない。
    /// Safariの「リンクをコピー」のように、文字ではなくURLだけの項目は、URLを文字にして記録する。
    private func noteInsertedText(of provider: NSItemProvider) {
        let token = model.insertedTextToken
        let id = UUID()
        readingPastedTexts[id] = Task(.withoutRequests) { @MainActor [weak self] in
            let text = await Self.pastedText(of: provider)
            guard let self else { return }
            readingPastedTexts[id] = nil
            if let text {
                model.noteInsertedText(text, token: token)
            }
        }
    }

    private static func pastedText(of provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            if provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    continuation.resume(returning: object as? String)
                }
            } else if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    continuation.resume(returning: url?.absoluteString)
                }
            } else {
                continuation.resume(returning: nil)
            }
        }
    }

    /// ファイルのURLの項目は、指す先がメディアなら、文字やアイコンより優先してそのファイルを添付する。それ以外のファイルなら、
    /// いつもどおり本文に入れる。
    private func transformPastedFile(_ item: any UITextPasteItem) {
        let index = pendingPastedMedia.count
        pendingPastedMedia.append(nil)
        let id = UUID()
        resolvingPastedFiles[id] = Task(.withoutRequests) { @MainActor [weak self] in
            let pasted = await LocalMediaLoader.startLoadingPastedFile(from: item.itemProvider)
            guard let self else { return }
            resolvingPastedFiles[id] = nil
            if let pasted {
                item.setNoResult()
                // 投稿を送っている間などは、ほかのメディアと同じく添付しない。ファイルのURLを本文に入れても役に立たないので、文字も入れない。
                if model.canPasteMedia {
                    pendingPastedMedia[index] = pasted
                } else {
                    logger.info("paste: media file ignored while attaching is unavailable")
                    pasted.discard()
                }
            } else {
                item.setDefaultResult()
            }
            addPendingPastedMediaLater()
        }
    }

    /// 1回のペーストの項目は続けて届くので、次の順番でまとめて足す。
    private func addPendingPastedMediaLater() {
        DispatchQueue.main.async { [weak self] in
            self?.addPendingPastedMedia()
        }
    }

    /// 指す先を調べているファイルがなくなっていれば、ペーストしたメディアを添付に足す。
    /// 調べている間に引用か投票を付けたり、送り始めたりしていたら、添付できないので足さずに捨てる。
    private func addPendingPastedMedia() {
        guard resolvingPastedFiles.isEmpty, !pendingPastedMedia.isEmpty else { return }
        let pasted = pendingPastedMedia.compactMap(\.self)
        pendingPastedMedia = []
        guard !pasted.isEmpty else { return }
        guard model.canPasteMedia else {
            logger.info("paste: pending media dropped while attaching is unavailable (count=\(pasted.count))")
            for media in pasted {
                media.discard()
            }
            return
        }
        logger.info("paste: adding media (count=\(pasted.count))")
        model.addPastedMedia(pasted)
    }
}

extension InlineComposeController: UITextFieldDelegate {
    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
        inputWillBeginEditing(from: inputs.filter { $0 !== textField })
        return true
    }

    /// 本文と同じく、送っている間はフォーカスを残したまま、打った文字を受け付けない。
    /// 投票の選択肢は、サーバーの文字数の上限を超えて打てないようにする。変換中の文字は確定するまで数えない。
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        guard !model.isPosting else { return false }
        (textField as? any ComposeInput)?.willReplace(range)
        guard textField !== spoilerField, textField.markedTextRange == nil,
              let current = textField.text, let swapped = Range(range, in: current) else { return true }
        let result = current.replacingCharacters(in: swapped, with: string)
        return result.count <= model.pollLimits.maxCharactersPerOption || result.count < current.count
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        inputDidBeginEditing(textField)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        textCompletion.endEditing(in: textField)
        inputDidEndEditing()
    }

    func textFieldDidChangeSelection(_ textField: UITextField) {
        textCompletion.selectionDidChange(in: textField)
    }

    /// 注意書きを書き終えたら、Returnで本文へ移る。投票の選択肢では次の選択肢へ移り、最後の選択肢なら本文へ戻る。
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let fields = pollEditor.fields
        if let index = fields.firstIndex(where: { $0 === textField }), index + 1 < fields.count {
            fields[index + 1].becomeFirstResponder()
        } else {
            textView.becomeFirstResponder()
        }
        return false
    }
}

/// Returnは改行と変換の確定に使うため、送信はボタンと、ハードウェアキーボードの⌘Returnだけにする。
/// 補完の候補を出している間だけ、Tab・Returnで確定、↑↓で選ぶ候補を移し、Escで閉じる（web UIと同じ）。
private final class ComposeTextView: GlyphLanguageTextView, ComposeInput {
    var currentText: String { text }
    var isRewriting = false
    var replacedSelection: Range<Int>?
    var onSubmit: () -> Void = {}
    /// 幅が変わったときに知らせる。折り返す行の数が変わるので、本文の高さを測り直せるようにする。
    /// スクロールでも`bounds`は変わるため、幅が変わったときだけ知らせる。
    var onWidthChange: () -> Void = {}

    override var bounds: CGRect {
        didSet {
            guard bounds.width != oldValue.width else { return }
            onWidthChange()
        }
    }
    var completionKeys = CompletionKeys()
    /// 入力欄の中の座標にある、入力欄の上に重ねて選択させているUIパーツ（ハイライトしたURLなど）。
    var overlayControl: (CGPoint) -> UIView? = { _ in nil }
    /// クリップボードのメディアを添付できるか。
    var canPasteMedia: () -> Bool = { false }

    /// 重ねたUIパーツを、文字を描くビューより先に選択させる。入力欄は文字を描くビューを子のビューの前へ並べ直すため、重ねたUIパーツの上を選択しても、文字を描くビューが受け取っていた。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        overlayControl(point) ?? super.hitTest(point, with: event)
    }

    /// 重ねたUIパーツの上では、カーソルを動かすなどの入力欄のジェスチャーを始めさせない。始めさせると、UIパーツより先に選択の操作を受け取り、UIパーツが選択されなかった。
    /// スクロールは止めない。ハイライトしたURLが欄を埋めていても、欄の外のURLへスクロールして選べるようにするため。
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGestureRecognizer || overlayControl(gestureRecognizer.location(in: self)) == nil else { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// クリップボードにメディアしかなくても、「ペースト」を出す。UITextViewは、`pasteConfiguration`に画像と動画を足しても、
    /// 文字のないときは「ペースト」を出さない（シミュレーターで確かめた）。選択したあとは、標準のペーストが`pasteDelegate`に項目を渡す。
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let canPerform = super.canPerformAction(action, withSender: sender)
        guard action == #selector(paste(_:)), !canPerform else { return canPerform }
        return canPasteMedia()
    }

    override var keyCommands: [UIKeyCommand]? {
        let submit = UIKeyCommand(title: ComposeTexts.send, action: #selector(submitFromKeyboard), input: "\r", modifierFlags: .command)
        return (super.keyCommands ?? []) + [submit] + completionKeys.commands(
            move: #selector(moveCompletion(_:)), confirm: #selector(confirmCompletion), dismiss: #selector(dismissCompletion)
        )
    }

    override func replace(_ range: UITextRange, withText text: String) {
        replacedSelection = nil
        super.replace(range, withText: text)
    }

    func write(_ text: String, replacing range: UITextRange) {
        willReplace(range)
        super.replace(range, withText: text)
    }

    @objc private func submitFromKeyboard() {
        onSubmit()
    }

    @objc private func moveCompletion(_ command: UIKeyCommand) {
        completionKeys.move(command.input == UIKeyCommand.inputUpArrow ? -1 : 1)
    }

    @objc private func confirmCompletion() {
        completionKeys.confirm()
    }

    @objc private func dismissCompletion() {
        completionKeys.dismiss()
    }
}

/// 投稿欄のツールバー。レイアウトのたびに通知し、行に入りきらないツールボタンを＋へ回せるようにする。
private final class ComposeToolsView: UIStackView {
    var onLayout: () -> Void = {}

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout()
    }
}

/// 投稿欄の1行の入力欄（注意書き、投票の選択肢）。本文と同じく、⌘Returnで投稿し、補完の候補をキーボードで選べる。
final class ComposeLineField: GlyphLanguageTextField, ComposeInput {
    var currentText: String { text ?? "" }
    var isRewriting = false
    var replacedSelection: Range<Int>?
    var onSubmit: () -> Void = {}
    var completionKeys = CompletionKeys()

    /// 書いたときの高さを、同じ書体で測るための入力欄。画面には置かない。
    private static let filledHeightProbe: UITextField = {
        // swiftlint:disable:next direct_uitext_init
        let field = UITextField()
        field.text = " "
        return field
    }()

    /// 空のときも、書いたときと同じ高さを取る。UITextFieldは、空のときの高さを今の書体ではなく既定の大きさの書体から出す。
    /// Dynamic Typeが既定と違うと、書き始めたときと消したときに、欄と投稿欄の高さが変わっていた。
    override var intrinsicContentSize: CGSize {
        var size = super.intrinsicContentSize
        guard text?.isEmpty ?? true, let font else { return size }
        Self.filledHeightProbe.font = font
        size.height = Self.filledHeightProbe.intrinsicContentSize.height
        return size
    }

    /// 本文の`textViewWritingToolsWillBegin(_:)`にあたるもの。UITextFieldは実装していないので、`super`を呼ぶとクラッシュする。
    override func willPresentWritingTools() {
        isRewriting = true
    }

    override func didDismissWritingTools() {
        isRewriting = false
    }

    override var keyCommands: [UIKeyCommand]? {
        let submit = UIKeyCommand(title: ComposeTexts.send, action: #selector(submitFromKeyboard), input: "\r", modifierFlags: .command)
        return (super.keyCommands ?? []) + [submit] + completionKeys.commands(
            move: #selector(moveCompletion(_:)), confirm: #selector(confirmCompletion), dismiss: #selector(dismissCompletion)
        )
    }

    override func replace(_ range: UITextRange, withText text: String) {
        replacedSelection = nil
        super.replace(range, withText: text)
    }

    func write(_ text: String, replacing range: UITextRange) {
        willReplace(range)
        super.replace(range, withText: text)
    }

    @objc private func submitFromKeyboard() {
        onSubmit()
    }

    @objc private func moveCompletion(_ command: UIKeyCommand) {
        completionKeys.move(command.input == UIKeyCommand.inputUpArrow ? -1 : 1)
    }

    @objc private func confirmCompletion() {
        completionKeys.confirm()
    }

    @objc private func dismissCompletion() {
        completionKeys.dismiss()
    }
}

/// 入力バーの中身を載せるスクロールビュー。ボタンや入力欄の上から引き始めても、キーボードを引けるようにする。
private final class KeyboardDragArea: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }
}

/// 投稿欄のバー。キーボードに付いて動いたときや高さが変わったときに知らせ、覆っている高さを測り直せるようにする。
private final class ComposeBarView: UIVisualEffectView {
    var onFrameChange: () -> Void = {}

    override var center: CGPoint {
        didSet { onFrameChange() }
    }

    override var bounds: CGRect {
        didSet { onFrameChange() }
    }
}

