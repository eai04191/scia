/// 好みで決まる値を、デバッグ用のチューニングパネルから実行中に変えられるようにするための定義。
public enum TuningItem: Sendable, Identifiable {
    case number(NumberTuning)
    case toggle(ToggleTuning)
    case choice(any AnyChoiceTuning)

    public var id: String {
        switch self {
        case .number(let tuning): tuning.id
        case .toggle(let tuning): tuning.id
        case .choice(let tuning): tuning.id
        }
    }
}

/// チューニングパネルで項目をまとめて見せるカテゴリ。
public struct TuningSection: Sendable, Identifiable {
    /// パネルの開閉状態の保存に使うキー。カテゴリごとに一意にする。
    public let id: String
    public let title: String
    public let items: [TuningItem]

    public init(id: String, title: String, items: [TuningItem]) {
        self.id = id
        self.title = title
        self.items = items
    }
}

/// スライダーで調整する数値。
public struct NumberTuning: Sendable, Identifiable {
    /// 保存に使うキー。項目ごとに一意にする。
    public let id: String
    public let title: String
    public let range: ClosedRange<Double>
    public let step: Double
    public let defaultValue: Double

    public init(id: String, title: String, range: ClosedRange<Double>, step: Double, defaultValue: Double) {
        precondition(range.contains(defaultValue), "\(id)の既定値が範囲外です")
        self.id = id
        self.title = title
        self.range = range
        self.step = step
        self.defaultValue = defaultValue
    }
}

/// スイッチで切り替える真偽値。
public struct ToggleTuning: Sendable, Identifiable {
    /// 保存に使うキー。項目ごとに一意にする。
    public let id: String
    public let title: String
    public let defaultValue: Bool

    public init(id: String, title: String, defaultValue: Bool) {
        self.id = id
        self.title = title
        self.defaultValue = defaultValue
    }
}

/// 選択肢から1つ選ぶ値の型。保存とパネルでは`rawValue`で扱う。
public protocol TuningChoice: CaseIterable, RawRepresentable, Sendable where RawValue == String {
    /// パネルに出す選択肢の名前。
    var tuningTitle: String { get }
}

/// 選択肢の型を問わずに、パネルと保存から扱う。
public protocol AnyChoiceTuning: Sendable {
    var id: String { get }
    var title: String { get }
    var defaultRawValue: String { get }
    /// 選択肢の`rawValue`と名前を、型の`allCases`の順に並べる。
    var options: [(rawValue: String, title: String)] { get }
}

/// 選択肢から1つ選ぶ値。
public struct ChoiceTuning<Choice: TuningChoice>: AnyChoiceTuning, Identifiable {
    /// 保存に使うキー。項目ごとに一意にする。
    public let id: String
    public let title: String
    public let defaultValue: Choice

    public init(id: String, title: String, defaultValue: Choice) {
        self.id = id
        self.title = title
        self.defaultValue = defaultValue
    }

    public var defaultRawValue: String { defaultValue.rawValue }

    public var options: [(rawValue: String, title: String)] {
        Choice.allCases.map { ($0.rawValue, $0.tuningTitle) }
    }
}

/// ハプティクスの種類。`UIImpactFeedbackGenerator`のスタイルと、`UISelectionFeedbackGenerator`の選択のハプティクス。
public enum HapticStyle: String, TuningChoice {
    case light
    case medium
    case heavy
    case soft
    case rigid
    case selection

    public var tuningTitle: String { rawValue }
}

/// アプリで使うチューニング項目のリスト。値を足すときは、ここに定義を追加してTuningStoreから読む。
public enum TuningCatalog {

    /// 行が押されている状態の背景の色の強さ。UIKitの既定の押されている状態の色に対する割合で、1なら既定のまま。
    public static let rowHighlightBackgroundStrength = NumberTuning(
        id: "timeline.rowHighlightBackgroundStrength",
        title: "行が押されている状態の背景の色の強さ",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.5
    )

    /// 行が押されている状態で、行の中身に押されている状態の色を混ぜる強さ。背景の色の強さより大きくすると、背景は重ねた分の色になる。
    public static let rowHighlightContentStrength = NumberTuning(
        id: "timeline.rowHighlightContentStrength",
        title: "行が押されている状態の中身に混ぜる色の強さ",
        range: 0...0.9,
        step: 0.05,
        defaultValue: 0.3
    )

    /// 投票したときに、結果の棒が伸びるスプリングの時間。割合と人数の数字も、この時間で入れ替える。0なら動かさない。
    public static let pollBarDuration = NumberTuning(
        id: "timeline.pollBarDuration",
        title: "投票の結果の棒が伸びる時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.5
    )

    /// 投票する形と結果の形を入れ替えるときの、割合をフェードインさせる時間と、選んだ選択肢のフチを移す時間。
    /// 割合は、この半分だけ待って、先頭のアイコンが消えかけてから出す。下の行のボタンは、この半分で前のボタンを消し、続く半分で新しいボタンを出す。0なら動かさない。
    public static let pollModeChangeDuration = NumberTuning(
        id: "timeline.pollModeChangeDuration",
        title: "投票の形を入れ替える時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.3
    )

    /// リンク先だけのカードに、サーバーのカードが届いたときの、差し替えのスプリングの時間。画像のないカードでは、サムネイルの枠を縮小して消す。
    public static let linkCardTransitionDuration = NumberTuning(
        id: "timeline.linkCardTransitionDuration",
        title: "リンクカードが届いたときの差し替えの時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.4
    )

    /// 自動翻訳の訳文で本文を置き換えるときの、高さの変わる分を下の投稿ごと動かしてつなぐ時間。
    public static let translationTransitionDuration = NumberTuning(
        id: "timeline.translationTransitionDuration",
        title: "自動翻訳の訳文に置き換える時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.4
    )

    /// 自動翻訳で、本文の文字を先頭から置き換える時間。
    public static let translationWipeDuration = NumberTuning(
        id: "timeline.translationWipeDuration",
        title: "自動翻訳の文字を先頭から置き換える時間（秒）",
        range: 0...3,
        step: 0.05,
        defaultValue: 0.8
    )

    public static let translationSectionID = "translation"

    /// 自動翻訳で、文字の不透明度を変える幅の、1行に対する割合。
    public static let translationFadeWidth = NumberTuning(
        id: "timeline.translationFadeWidth",
        title: "自動翻訳の文字の不透明度を変える幅（1行に対する割合）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.5
    )

    /// 自動翻訳で、語がフェードインするスプリングの時間。
    public static let translationWordDuration = NumberTuning(
        id: "timeline.translationWordDuration",
        title: "自動翻訳の語がフェードインするスプリングの時間（秒）",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.35
    )

    /// 自動翻訳の訳文が届いてから、まとめて再描画するまでの間。
    public static let translationApplyInterval = NumberTuning(
        id: "timeline.translationApplyInterval",
        title: "自動翻訳の訳文をまとめて再描画する間隔（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 切った本文を「続きを読む」で広げるときに、行が伸びて下の行が動く時間。0なら動かさない。
    public static let longBodyExpandDuration = NumberTuning(
        id: "timeline.longBodyExpandDuration",
        title: "続きを読むで本文を広げる時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.1
    )

    /// アクションバーを開閉するときに、投稿が伸び縮みしてまわりのアイテムが動く時間。0なら動かさない。決まりはdocs/post-action-bar.mdの「開閉」にある。
    public static let actionBarDrawerDuration = NumberTuning(
        id: "timeline.actionBarDrawerDuration",
        title: "アクションバーを開閉する時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.1
    )

    /// アクションバーをタップで開閉したときのハプティクスを、開閉の動きが着いたとき（「アクションバーを開閉する時間」が過ぎたとき）に鳴らす。切ると、指を離したときに鳴らす。
    /// 実機で比べて、既定はオフにした。決まりはdocs/post-action-bar.mdの「開閉」にある。
    public static let actionBarDrawerHapticAtLanding = ToggleTuning(
        id: "timeline.actionBarDrawerHapticAtLanding",
        title: "アクションバーの開閉のハプティクスを動きが着いたときに鳴らす（オフで指を離したとき）",
        defaultValue: false
    )

    /// アクションバーをタップで開閉したときの、ハプティクスの種類。実機で比べて、既定は`soft`にした。決まりはdocs/post-action-bar.mdの「開閉」にある。
    public static let actionBarDrawerHapticStyle = ChoiceTuning(
        id: "timeline.actionBarDrawerHapticStyle",
        title: "アクションバーをタップで開閉したときのハプティクスの種類",
        defaultValue: HapticStyle.soft
    )

    /// アクションバーをタップで開閉したときの、ハプティクスの強さ。0なら出さない。種類が`selection`のときは強さを選べないので、0かどうかだけを見る。決まりはdocs/post-action-bar.mdの「開閉」にある。
    public static let actionBarDrawerHapticIntensity = NumberTuning(
        id: "timeline.actionBarDrawerHapticIntensity",
        title: "アクションバーをタップで開閉したときのハプティクスの強さ（0で出さない）",
        range: 0...1,
        step: 0.05,
        defaultValue: 1
    )

    /// アクションバーのボタンのヒット領域を、アイコンの左端から左へ広げる長さ。アイコンの大きさに対する割合で、0なら広げない。決まりはdocs/post-action-bar.mdにある。
    public static let actionBarLeadingHitReach = NumberTuning(
        id: "timeline.actionBarLeadingHitReach",
        title: "アクションバーのボタンのヒット領域を左へ広げる長さ（アイコンの大きさに対する割合）",
        range: 0...1.5,
        step: 0.1,
        defaultValue: 0.5
    )

    /// 本文が編集されたとき、新しく入った文字の不透明度を上げ始めるまでの、動きの時間に対する割合。前の文字が通り終える前に不透明度を上げると、同じ場所で重なって見える。
    public static let textEditNewCharacterFadeDelay = NumberTuning(
        id: "timeline.textEditNewCharacterFadeDelay",
        title: "本文の編集で入った文字の不透明度を上げ始めるまでの割合",
        range: 0...0.9,
        step: 0.05,
        defaultValue: 0.5
    )

    /// 本文が編集されたとき、なくなった文字を薄くし終えるまでの、動きの時間に対する割合。なくなった文字の場所へ、残った文字が動いてくる。
    public static let textEditLeavingFadeFraction = NumberTuning(
        id: "timeline.textEditLeavingFadeFraction",
        title: "本文の編集でなくなった文字を薄くし終えるまでの割合",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.25
    )

    /// カスタム絵文字の画像が届いたとき、同じ行のあとの文字を前の位置から新しい位置へ動かし、絵文字の不透明度を低い状態から上げる時間。0なら切り替える。
    public static let customEmojiArrivalDuration = NumberTuning(
        id: "timeline.customEmojiArrivalDuration",
        title: "カスタム絵文字が届いたときの動きの時間（秒）",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 絵文字のリアクションが付いた、なくなった、数が変わったときの、ボタンの出入りと数の入れ替わりと、行の高さが変わって下の行が動く時間。0なら切り替える。
    public static let reactionTransitionDuration = NumberTuning(
        id: "timeline.reactionTransitionDuration",
        title: "絵文字のリアクションが変わったときの動きの時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.35
    )

    /// アカウントを切り替えたとき、前のアカウントの画面から新しいアカウントの画面へのクロスフェードの時間。
    /// タイムラインが最初の読み込みで、読み込み中の表示から行を出すとき（起動したときも）のフェードにも使う。0なら切り替える。
    public static let accountSwitchDuration = NumberTuning(
        id: "timeline.accountSwitchDuration",
        title: "アカウントを切り替えたときのフェードの時間（秒）",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 編集履歴で、前のバージョンから変わっていない部分がこの割合に満たない場合は、書き直したものとして、前のバージョンをまるごと消し、新しいバージョンをまるごと足した形で出す。
    /// 0にすると、どれだけ書き直しても単語ごとの違いを重ねる。
    public static let editHistoryMinimumUnchangedRatio = NumberTuning(
        id: "editHistory.minimumUnchangedRatio",
        title: "編集履歴で書き直しとみなす、変わらない部分の割合",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.3
    )

    /// サムネイルの中央に置くアイコン（動画の再生など）の大きさの、タイルの短い辺に対する比。
    public static let mediaSymbolRatio = NumberTuning(
        id: "timeline.mediaSymbolRatio",
        title: "サムネイルの再生アイコンの大きさ（短い辺に対する比）",
        range: 0.1...0.9,
        step: 0.05,
        defaultValue: 0.4
    )

    /// サムネイルの中央に置くアイコンの大きさの下限。通知や投稿欄の小さなサムネイルで効く。
    /// 範囲を上限の範囲と重ねないことで、下限が上限を超えないようにする。
    public static let mediaSymbolMinSize = NumberTuning(
        id: "timeline.mediaSymbolMinSize",
        title: "サムネイルの再生アイコンの最小（pt）",
        range: 4...16,
        step: 1,
        defaultValue: 10
    )

    /// サムネイルの中央に置くアイコンの大きさの上限。タイムラインの大きなサムネイルで効く。
    public static let mediaSymbolMaxSize = NumberTuning(
        id: "timeline.mediaSymbolMaxSize",
        title: "サムネイルの再生アイコンの最大（pt）",
        range: 16...80,
        step: 2,
        defaultValue: 36
    )

    /// 本文の右に重ねた写真のうち、手前の1枚目を回す角度（度）。正の値で右回り。タイムラインの投稿は残り続けるので、投稿欄のカプセルより控えめにする。
    /// 写真は画面の中心より右にあるので、中心から外へ傾くよう、カプセルの重なりを左右反転させた向きにする。
    /// 0にすると、投稿ごとにばらつかせても、まっすぐのままになる。
    public static let mediaStackFrontRotation = NumberTuning(
        id: "timeline.stackFrontRotation",
        title: "本文の右の1枚目の写真の角度（度）",
        range: -15...15,
        step: 0.5,
        defaultValue: 1
    )

    /// 本文の右に重ねた写真のうち、1枚目の左下側からのぞかせる2枚目を回す角度（度）。正の値で右回り。
    public static let mediaStackBackRotation = NumberTuning(
        id: "timeline.stackBackRotation",
        title: "本文の右の2枚目の写真の角度（度）",
        range: -15...15,
        step: 0.5,
        defaultValue: -3
    )

    /// 本文の右に重ねた2枚目の写真の中心を、1枚目の中心から横にずらす量。写真の大きさを変えても同じ形になるよう、写真の一辺に対する割合で決める。初めの値は、投稿欄のカプセルのずらす量を写真の一辺（26pt）で割り、左右反転させたもの。
    public static let mediaStackBackOffsetX = NumberTuning(
        id: "timeline.stackBackOffsetX",
        title: "本文の右の2枚目の写真を横にずらす量（写真の一辺に対する割合、負で左）",
        range: -0.3...0.3,
        step: 0.005,
        defaultValue: -0.155
    )

    /// 本文の右に重ねた2枚目の写真の中心を、1枚目の中心から縦にずらす量。写真の一辺に対する割合。
    public static let mediaStackBackOffsetY = NumberTuning(
        id: "timeline.stackBackOffsetY",
        title: "本文の右の2枚目の写真を縦にずらす量（写真の一辺に対する割合、負で上）",
        range: -0.3...0.3,
        step: 0.005,
        defaultValue: 0.04
    )

    /// 本文の右に重ねた写真のうち、1枚目の右上側からのぞかせる3枚目を回す角度（度）。正の値で右回り。
    public static let mediaStackThirdRotation = NumberTuning(
        id: "timeline.stackThirdRotation",
        title: "本文の右の3枚目の写真の角度（度）",
        range: -15...15,
        step: 0.5,
        defaultValue: 3
    )

    /// 本文の右に重ねた3枚目の写真の中心を、1枚目の中心から横にずらす量。写真の一辺に対する割合。
    public static let mediaStackThirdOffsetX = NumberTuning(
        id: "timeline.stackThirdOffsetX",
        title: "本文の右の3枚目の写真を横にずらす量（写真の一辺に対する割合、負で左）",
        range: -0.3...0.3,
        step: 0.005,
        defaultValue: 0.115
    )

    /// 本文の右に重ねた3枚目の写真の中心を、1枚目の中心から縦にずらす量。写真の一辺に対する割合。
    public static let mediaStackThirdOffsetY = NumberTuning(
        id: "timeline.stackThirdOffsetY",
        title: "本文の右の3枚目の写真を縦にずらす量（写真の一辺に対する割合、負で上）",
        range: -0.3...0.3,
        step: 0.005,
        defaultValue: -0.04
    )

    /// 本文の右に重ねた写真のスタックが、タイムラインの背景に落とす影の不透明度。
    public static let mediaStackShadowOpacity = NumberTuning(
        id: "timeline.stackShadowOpacity",
        title: "本文の右の重ねた写真が背景に落とす影の不透明度",
        range: 0...0.6,
        step: 0.01,
        defaultValue: 0.15
    )

    /// 本文の右に重ねた写真のうち、上の写真が下の写真に落とす影の不透明度。
    public static let mediaStackBetweenShadowOpacity = NumberTuning(
        id: "timeline.stackBetweenShadowOpacity",
        title: "本文の右の重ねた写真同士の影の不透明度",
        range: 0...0.6,
        step: 0.01,
        defaultValue: 0.15
    )

    /// 「写真を傾ける」がオフのとき、本文の右に重ねた奥の写真を、1枚ごとに手前の写真の下端から下へのぞかせる幅（写真の一辺に対する割合）。
    public static let mediaStackStraightPeek = NumberTuning(
        id: "timeline.stackStraightPeek",
        title: "傾けないときに本文の右の奥の写真を1枚ごとに下へのぞかせる幅（写真の一辺に対する割合）",
        range: 0.02...0.2,
        step: 0.005,
        defaultValue: 0.04
    )

    /// 「写真を傾ける」がオフのとき、本文の右に重ねた奥の写真を、1枚ごとに小さくする割合。
    public static let mediaStackStraightShrink = NumberTuning(
        id: "timeline.stackStraightShrink",
        title: "傾けないときに本文の右の奥の写真を1枚ごとに小さくする割合",
        range: 0...0.25,
        step: 0.01,
        defaultValue: 0.08
    )

    /// 「写真を傾ける」がオフのとき、本文の右に重ねた奥の写真を、1枚ごとに暗くする度合い。白い縁が同じ白だと、帯の境目が影だけになり重なりを見分けにくいため。
    public static let mediaStackStraightDimming = NumberTuning(
        id: "timeline.stackStraightDimming",
        title: "傾けないときに本文の右の奥の写真を1枚ごとに暗くする度合い",
        range: 0...0.3,
        step: 0.01,
        defaultValue: 0.06
    )

    /// 本文の右に重ねた写真の角度を、投稿ごとにばらつかせる幅（度）。ばらつかせても回す向きは変えない。0で、どの投稿も同じ角度にする。
    public static let mediaStackRotationVariation = NumberTuning(
        id: "timeline.stackRotationVariation",
        title: "本文の右の写真の角度を投稿ごとにばらつかせる幅（度）",
        range: 0...5,
        step: 0.25,
        defaultValue: 1
    )

    /// 本文の右に重ねた写真のずらす量を、投稿ごとにばらつかせる幅（写真の一辺に対する割合）。ばらつかせてものぞかせる側は変えない。0で、どの投稿も同じ重なりにする。
    public static let mediaStackOffsetVariation = NumberTuning(
        id: "timeline.stackOffsetVariation",
        title: "本文の右の写真のずらす量を投稿ごとにばらつかせる幅（写真の一辺に対する割合）",
        range: 0...0.1,
        step: 0.005,
        defaultValue: 0.03
    )

    /// プロフィールを開いたあと、フォローのボタンの文字と最初の投稿のタイムラインを、読み込みが届いたときにフェードで入れる時間。フォローしたり外したりしてボタンが替わるときのクロスフェードにも使う。
    /// プロフィールの編集で、読み込み中の表示から入力欄を出すときと、アバターやヘッダー画像が後から届いたときのフェードにも使う。0なら切り替える。
    public static let profileRevealDuration = NumberTuning(
        id: "profile.revealDuration",
        title: "読み込みが届いたときのフェード（秒）",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.2
    )

    /// スレッドを開くとき、タイムラインの上に重ねて薄く出していく時間。選択した行はタイムラインで見えていた位置に置くので、ほかの行だけが入れ替わって見える。
    public static let threadOpenDuration = NumberTuning(
        id: "thread.openDuration",
        title: "開くときのフェード（秒）",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 読み込んだとき、選択した投稿の下の返信が画面の外にあれば、選択した投稿を上端まで動かして返信を見せる。
    /// オフなら、選択した投稿を選択した位置から動かさない。
    public static let threadRaisesFocusedPost = ToggleTuning(
        id: "thread.raisesFocusedPost",
        title: "返信が画面の外なら選択した投稿を上へ寄せる",
        defaultValue: false
    )

    /// プロフィールのヘッダー画像を上へ折り返して伸ばす部分の、ぼかしの強さ（pt）。
    public static let profileBannerReflectionBlur = NumberTuning(
        id: "profile.bannerReflectionBlur",
        title: "ヘッダー画像の上に伸ばす部分のぼかし（pt）",
        range: 0...40,
        step: 1,
        defaultValue: 10
    )

    /// プロフィールのヘッダー画像を上へ折り返して伸ばす部分を、どれだけ暗くするか。0なら暗くしない。
    public static let profileBannerReflectionDim = NumberTuning(
        id: "profile.bannerReflectionDim",
        title: "ヘッダー画像の上に伸ばす部分の暗さ",
        range: 0...0.8,
        step: 0.05,
        defaultValue: 0.1
    )

    /// プロフィールのヘッダー画像を上へ折り返して伸ばす部分で、画像の上端からぼかしが最も強くなるまでの長さ。上端の近くを弱くぼかし、画像となめらかにつなげる。
    public static let profileBannerReflectionSeam = NumberTuning(
        id: "profile.bannerReflectionSeam",
        title: "ヘッダー画像の上に伸ばす部分の、ぼかしが強くなるまでの長さ（pt）",
        range: 0...80,
        step: 4,
        defaultValue: 24
    )

    /// プロフィールの自己紹介を切っているときに、最後の行の右端に重ねる「さらに表示」の手前で、文字をぼかす幅。
    public static let profileNoteFadeWidth = NumberTuning(
        id: "profile.noteFadeWidth",
        title: "自己紹介の「さらに表示」の手前をぼかす幅（pt）",
        range: 0...80,
        step: 4,
        defaultValue: 32
    )

    /// プロフィールの自己紹介の「さらに表示」を選択して全文に広げるときに、下の内容を下げていく時間。0なら切り替える。
    public static let profileNoteExpandDuration = NumberTuning(
        id: "profile.noteExpandDuration",
        title: "自己紹介を「さらに表示」で広げる時間（秒）",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.35
    )

    /// ダークモードで、背景に敷くカードの色の明るさに掛ける倍率。暗い画面でカードの色がまぶしくならないようにする。
    public static let profileAccentDarkLightness = NumberTuning(
        id: "profile.accentDarkLightness",
        title: "ダークモードのカードの色の明るさの倍率",
        range: 0.5...1,
        step: 0.05,
        defaultValue: 0.85
    )

    /// ダークモードで、灰色のカードの明るさの上限。白い背景のアバターの人のカードが、黒い画面の中で明るいカードとして浮かないようにする。
    public static let profileAccentDarkNeutralMaxLightness = NumberTuning(
        id: "profile.accentDarkNeutralMaxLightness",
        title: "ダークモードの灰色のカードの明るさの上限",
        range: 0.25...0.9,
        step: 0.05,
        defaultValue: 0.45
    )

    /// アバターが届いて、プロフィールのカードの色が変わるときのクロスディゾルブの時間（秒）。
    public static let profileAccentFadeDuration = NumberTuning(
        id: "profile.accentFadeDuration",
        title: "カードの色が変わるときの時間（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.3
    )

    /// プロフィールのカードの、見出しや日付などの控えめな文字に、カードの色から作った色を使う。
    public static let profileAccentTintsText = ToggleTuning(
        id: "profile.accentTintsText",
        title: "カードの控えめな文字にカードの色を使う",
        defaultValue: true
    )

    /// プロフィールの最初の投稿のタイムラインを出す前に、行のアバターが読み込み終わるのを待つ上限。読み込み終われば上限を待たずに出す。0なら待たない。
    public static let profileAvatarWait = NumberTuning(
        id: "profile.avatarWait",
        title: "最初の投稿のアバターを待つ上限（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.15
    )

    /// プロフィールを開いてから、フォローの関係を待つ間のフォローのボタンにアクティビティインジケータを出すまでの時間。
    /// すぐ届いたときに、インジケータが一瞬だけ回らないようにする。
    public static let profileRelationshipActivityDelay = NumberTuning(
        id: "profile.relationshipActivityDelay",
        title: "フォローの関係を待つ間のインジケーターを出すまでの時間（秒）",
        range: 0...2,
        step: 0.1,
        defaultValue: 0.5
    )

    /// ストリーミングで届いた新着を、まとめてタイムラインに挿入する間隔。最初の新着が届いてからこの時間待つ。
    /// 0なら届いたらすぐ挿入する。指で触っている間やコンテキストメニューを出している間は、この値によらず操作が終わるまで待つ。
    public static let insertionInterval = NumberTuning(
        id: "streaming.insertionInterval",
        title: "新着をまとめて挿入する間隔（秒）",
        range: 0...10,
        step: 0.1,
        defaultValue: 0
    )

    /// 新着を挿入する前に、新着の行のアバターが読み込み終わるのを待つ上限。読み込み終われば上限を待たずに挿入する。
    /// 上限を過ぎたら待たずに挿入し、アバターは届いてから出す。0なら待たない。
    public static let arrivalAvatarWait = NumberTuning(
        id: "streaming.arrivalAvatarWait",
        title: "新着のアバターを待つ上限（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.3
    )

    /// 最上部にいるとき、新着を挿入しても最上部に留まり、新着が流れて見えるようにする。
    /// オフなら最上部でも読んでいる位置を保ち、新着件数を出す。
    public static let followsNewArrivalsAtTop = ToggleTuning(
        id: "streaming.followsNewArrivalsAtTop",
        title: "最上部では新着に追従する",
        defaultValue: true
    )

    /// 最上部で新着に追従しているとき、足した行の高さぶん下から最上部へ動かす時間。
    public static let insertionScrollDuration = NumberTuning(
        id: "timeline.insertionScrollDuration",
        title: "新着を挿入して最上部へ動かす時間（秒）",
        range: 0.1...1.5,
        step: 0.05,
        defaultValue: 0.1
    )

    /// 新着を挿入して最上部へ動かすときのバウンス。0で行き過ぎずに止まる。
    public static let insertionScrollBounce = NumberTuning(
        id: "timeline.insertionScrollBounce",
        title: "新着を挿入して最上部へ動かすバウンス",
        range: 0...0.4,
        step: 0.05,
        defaultValue: 0
    )

    /// 長押しにメニュー以外を選んだ対象を長押ししたときの、ハプティクスの強さ。スタイルは`medium`で、0なら出さない。決まりはdocs/object-actions.mdにある。
    public static let objectLongPressHapticIntensity = NumberTuning(
        id: "timeline.objectLongPressHapticIntensity",
        title: "長押しで操作を行うときのハプティクスの強さ（0で出さない）",
        range: 0...1,
        step: 0.05,
        defaultValue: 1
    )

    /// 新着ボタン、タブの選び直し、ステータスバーのタップで最上部へ戻る時間。どれだけ離れていても、この時間で戻る。
    public static let scrollToTopDuration = NumberTuning(
        id: "timeline.scrollToTopDuration",
        title: "最上部へ戻る時間（秒）",
        range: 0.1...1.5,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 最上部へ戻るときのバウンス。0で行き過ぎずに止まる。
    public static let scrollToTopBounce = NumberTuning(
        id: "timeline.scrollToTopBounce",
        title: "最上部へ戻るバウンス",
        range: 0...0.4,
        step: 0.05,
        defaultValue: 0
    )

    /// 新着ボタンを薄くして出し入れする時間と、件数の桁が変わったときに幅を変える時間。
    public static let newArrivalsButtonDuration = NumberTuning(
        id: "timeline.newArrivalsButtonDuration",
        title: "新着ボタンの出し入れの時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.2
    )

    /// 返信先のラベルや、アプリ内通知から、タイムラインの投稿へ動く時間。どれだけ離れていても、この時間で動く。
    public static let scrollToStatusDuration = NumberTuning(
        id: "timeline.scrollToStatusDuration",
        title: "タイムラインの投稿へ動く時間（秒）",
        range: 0.1...1.5,
        step: 0.05,
        defaultValue: 0.3
    )

    /// タイムラインの投稿へ動くときのバウンス。0で行き過ぎずに止まる。
    public static let scrollToStatusBounce = NumberTuning(
        id: "timeline.scrollToStatusBounce",
        title: "タイムラインの投稿へ動くバウンス",
        range: 0...0.4,
        step: 0.05,
        defaultValue: 0
    )

    /// 再接続したとき、切れていた間の投稿をローカルの投稿とつながるまで続けて読むページ数の上限。1ページは40件。
    /// 超えた分はギャップとして残り、近づいたときに読む。
    public static let fillPageLimit = NumberTuning(
        id: "streaming.fillPageLimit",
        title: "再接続で続けて読むページ数",
        range: 1...10,
        step: 1,
        defaultValue: 5
    )

    /// ユーザーのハッシュタグのタイムラインと、タブに置いたプロフィールを前に出している間、新着をRESTで読む間隔。
    /// 決まりはdocs/tabs.mdの「ユーザーのハッシュタグ」と「プロフィール」にある。ハッシュタグのストリームは公開の投稿しか運ばず、アカウントの投稿のストリームはないため。
    /// `id`は前に保存した値を読むため、ユーザーのハッシュタグだけに使っていたころのまま残す。
    public static let shownFeedPollingInterval = NumberTuning(
        id: "streaming.accountHashtagPollingInterval",
        title: "ユーザーのハッシュタグとプロフィールのタブを見ている間に新着を読む間隔（秒）",
        range: 15...300,
        step: 15,
        defaultValue: 30
    )

    /// 読み進めて既読位置が進んでから、操作が止まってこの時間だけ進まなければ、サーバーに保存する。
    /// 指のスクロールが止まったとき（`interactionDidSettle`）とバックグラウンドに入るときにも保存するので、それらが起きない読み進め方（マウスのホイール、新着のボタンで先頭へ戻るなど）のためのもの。
    public static let readPositionSaveDelay = NumberTuning(
        id: "streaming.readPositionSaveDelay",
        title: "読み進めてから既読位置を保存するまでの時間（秒）",
        range: 0.5...30,
        step: 0.5,
        defaultValue: 2
    )

    /// ストリーミングにつながらない間、切れていた間の新着をRESTで読む間隔。再接続はその間も続ける。
    public static let pollingInterval = NumberTuning(
        id: "streaming.pollingInterval",
        title: "つながらない間に新着を読む間隔（秒）",
        range: 15...300,
        step: 15,
        defaultValue: 60
    )

    /// 補完の読み込みに、サーバーがホームを作り直している最中だと返されたとき、再読み込みするまでの間隔。
    /// 作り直しが終わるまで、この間隔で再読み込みし続ける。
    public static let regeneratingRetryInterval = NumberTuning(
        id: "streaming.regeneratingRetryInterval",
        title: "ホームの作り直し中に再読み込みする間隔（秒）",
        range: 5...120,
        step: 5,
        defaultValue: 10
    )

    /// ストリーミングにつながらない状態がこれだけ続いたら、ナビゲーションバーに表示を出す。短い切断のたびには出さない。
    public static let outageNoticeDelay = NumberTuning(
        id: "streaming.outageNoticeDelay",
        title: "切れていると知らせるまでの時間（秒）",
        range: 0...120,
        step: 5,
        defaultValue: 30
    )

    /// ギャップが表示領域からこの距離（画面の高さの何倍か）まで近づいたら、タップを待たずに読み始める。
    public static let gapAutoLoadDistance = NumberTuning(
        id: "timeline.gapAutoLoadDistance",
        title: "ギャップを自動で読む距離（画面数）",
        range: 0...3,
        step: 0.5,
        defaultValue: 1
    )

    /// タイムラインのサムネイルで、サーバーが縮小したプレビュー画像を何倍まで引き伸ばして出してよいか。超えるなら元の画像を読む。
    /// 大きくするほど通信量は減るが、ぼやける。
    public static let mediaThumbnailUpscaleTolerance = NumberTuning(
        id: "timeline.mediaThumbnailUpscaleTolerance",
        title: "サムネイルのプレビュー画像を引き伸ばしてよい倍率",
        range: 1...3,
        step: 0.1,
        defaultValue: 1
    )

    /// ビューアを下へのスワイプで閉じる距離。画面の高さに対する割合。
    public static let mediaDismissDistance = NumberTuning(
        id: "media.dismissDistance",
        title: "ビューアを閉じる距離（画面の高さの割合）",
        range: 0.05...0.5,
        step: 0.01,
        defaultValue: 0.12
    )

    /// ビューアを下へのスワイプで閉じる速さ。毎秒何画面ぶんか。これより速くスワイプすれば、短い距離でも閉じる。
    public static let mediaDismissVelocity = NumberTuning(
        id: "media.dismissVelocity",
        title: "ビューアを閉じるスワイプの速さ（画面数／秒）",
        range: 0.2...3,
        step: 0.1,
        defaultValue: 0.8
    )

    /// ビューアを下へスワイプしている間、画面の高さぶん動かしたときの画像の倍率。
    public static let mediaDismissSmallestScale = NumberTuning(
        id: "media.dismissSmallestScale",
        title: "閉じる操作中に縮小する倍率",
        range: 0.3...1,
        step: 0.05,
        defaultValue: 0.6
    )

    /// ビューアを下へスワイプしている間、背景が透けきるまでに動かす距離。画面の高さに対する割合。
    public static let mediaDismissFadeDistance = NumberTuning(
        id: "media.dismissFadeDistance",
        title: "閉じる操作中に背景が透けきる距離（画面の高さの割合）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.5
    )

    /// ビューアを閉じずに離したとき、画像を元の位置へ戻す時間。
    public static let mediaDismissRestoreDuration = NumberTuning(
        id: "media.dismissRestoreDuration",
        title: "閉じずに離したとき戻す時間（秒）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.35
    )

    /// ビューアを開くとき、サムネイルから広げてビューアで表示し終えるまでの時間。
    public static let mediaOpenDuration = NumberTuning(
        id: "media.openDuration",
        title: "ビューアを開く時間（秒）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.2
    )

    /// タイムラインで重ねた写真とビューアの開閉で、写真の白いフチを細くしきる（閉じるときは太くし始める）動きの進捗。0から1。
    /// 動き全体で細くすると、広がった画像を細い線が囲んだまま残り、開ききったところで一度に消えて見えるため、前半で細くしきる。
    public static let mediaPaperBorderPortion = NumberTuning(
        id: "media.paperBorderPortion",
        title: "開閉で写真のフチを細くしきる動きの進捗",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.4
    )

    /// 一覧とビューアの明るさが違うときの開閉で、2つの明るさの画像を入れ替える終わりに、下の画像を薄くしてなくす区間。入れ替えの進捗の幅。0から1。
    /// 透明な部分のあるGIFのように、サムネイルの透明な部分から下のフレームが見えるときに、サムネイルを重ねて入れ替える終わりにも使う。
    /// 下の画像を最後まで残すと、透明な部分のある画像が不透明度の高いまま描かれて着き、複製を外したところで薄くなる。広げるほど、不透明な画像が途中で透けて見える。
    public static let mediaDynamicRangeUnderFadePortion = NumberTuning(
        id: "media.dynamicRangeUnderFadePortion",
        title: "開閉で画像を入れ替える終わりに、下の画像を薄くする区間",
        range: 0.01...1,
        step: 0.01,
        defaultValue: 0.1
    )

    /// ビューアを閉じるとき、サムネイルへ縮小して戻すまでの時間。
    public static let mediaCloseDuration = NumberTuning(
        id: "media.closeDuration",
        title: "ビューアを閉じる時間（秒）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.2
    )

    /// ビューアを下へスワイプして閉じるときのバウンス。0で行き過ぎずに止まる。
    /// 指で力を加えたときだけバウンスさせ、タップで開くときや、ボタンで閉じるときはバウンスさせない。
    public static let mediaDragCloseBounce = NumberTuning(
        id: "media.dragCloseBounce",
        title: "ビューアをスワイプして閉じるときのバウンス",
        range: 0...0.4,
        step: 0.05,
        defaultValue: 0.1
    )

    /// ビューアを開く途中で左右にめくったときに、途中の見え方（小さい画像と透けた背景）を薄くして、開ききった見え方へ移す時間。
    public static let mediaInterruptedOpenFadeDuration = NumberTuning(
        id: "media.interruptedOpenFadeDuration",
        title: "開く途中でめくったときに、途中の見え方を薄くする時間（秒）",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.2
    )

    /// ビューアで画像をダブルタップして拡大するときと、元の大きさへ戻すときの時間。
    public static let mediaDoubleTapZoomDuration = NumberTuning(
        id: "media.doubleTapZoomDuration",
        title: "ダブルタップで拡大・縮小する時間（秒）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.2
    )

    /// ビューアで元の大きさの分からない小さい画像が届いたときに、画面に収めた大きさから等倍へ縮小する時間。
    public static let mediaNaturalSizeDuration = NumberTuning(
        id: "media.naturalSizeDuration",
        title: "元の大きさが分かった画像を等倍へ縮小する時間（秒）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.3
    )

    /// ビューアでblurhashのぼかしを出していたところへ元の画像が届いたときに、薄くして入れ替える時間。タイムラインのサムネイルは0.15秒で入れ替えている。
    public static let mediaPlaceholderFadeDuration = NumberTuning(
        id: "media.placeholderFadeDuration",
        title: "ぼかしから元の画像へ入れ替える時間（秒）",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.15
    )

    /// 投稿欄から開いたビューアで代替テキストを書き始めるときと書き終えるときに、下の説明のバーと入力欄を薄くして入れ替える時間。
    public static let mediaDescriptionEditorFadeDuration = NumberTuning(
        id: "media.descriptionEditorFadeDuration",
        title: "代替テキストのバーと入力欄を入れ替える時間（秒）",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.2
    )

    /// ビューアを開閉するとき、画像のうちバーにかかる部分を、バーの奥にも描く。
    /// オフなら、開くときは複製をバーの手前にだけ描き、閉じるときはバーにかかる部分を着地へ近づくにつれて切り落とすだけにする。
    /// 開き始めにバーの下のサムネイルがバーの手前へ急に出て、閉じる着地の瞬間にバー越しのサムネイルが急に現れる。
    public static let mediaCloseDrawsUnderBars = ToggleTuning(
        id: "media.closeDrawsUnderBars",
        title: "ビューアを開閉するとき、バーにかかる部分をバーの奥に描く",
        defaultValue: true
    )

    /// バーの奥にも描くとき、タイムラインの中の複製から最前面の複製へ受け渡し終える、開く動きの進捗。0なら開き始めから最前面の複製にする。
    public static let mediaOpenHandoffEnd = NumberTuning(
        id: "media.openHandoffEnd",
        title: "開くとき、タイムラインの中の複製から受け渡し終える進捗",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.3
    )

    /// バーの奥にも描くとき、バーと重なる部分をタイムラインの中の複製からバーより手前の複製へ入れ替え始める、開く動きの進捗。
    /// 小さいほど早くバーの手前の見え方になり、大きいほど画像がバーの奥に長く残る。
    public static let mediaOpenBarOverlapFadeStart = NumberTuning(
        id: "media.openBarOverlapFadeStart",
        title: "開くとき、バーと重なる部分を手前へ入れ替え始める進捗",
        range: 0...0.95,
        step: 0.05,
        defaultValue: 0.7
    )

    /// バーの奥にも描くとき、最前面の複製を薄くしてタイムラインの中の複製へ受け渡し始める、閉じる動きの進捗。1なら着地の瞬間に切り替える。
    /// タイムラインの中の複製には、バーの下のぼかしやタイムラインに重なるボタンが正しくかかる。受け渡しが遅いほど、着地でそれらが急に現れる。
    public static let mediaCloseHandoffStart = NumberTuning(
        id: "media.closeHandoffStart",
        title: "閉じるとき、タイムラインの中の複製へ受け渡し始める進捗",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.7
    )

    /// バーの奥にも描くとき、閉じ始めにバーと重なっていた部分（縦長の画像や、下へスワイプしてタブバーにかかった画像）を、
    /// バーより手前の複製からタイムラインの中の複製へ入れ替え終える、閉じる動きの進捗。
    /// 小さいほど早くバーの奥の見え方になり、大きいほど閉じ始めの画像の端がバーの位置で長く手前に残る。
    public static let mediaCloseBarOverlapFadeEnd = NumberTuning(
        id: "media.closeBarOverlapFadeEnd",
        title: "閉じるとき、バーと重なっていた部分を奥へ入れ替え終える進捗",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.3
    )

    /// ビューアのメニューから写真に保存したときや、投稿のリンクをコピーしたとき、済んだことを知らせる表示を出しておく時間。
    public static let mediaSavedChipDuration = NumberTuning(
        id: "media.savedChipDuration",
        title: "保存やコピーを知らせる表示を出しておく時間（秒）",
        range: 0.5...4,
        step: 0.1,
        defaultValue: 1.5
    )

    /// 表示できない投稿があったことを伝えるチップを、起動してから出すまでの時間。
    public static let crashQuarantineChipDelay = NumberTuning(
        id: "notice.crashQuarantineChipDelay",
        title: "表示できない投稿のチップを起動してから出すまでの時間（秒）",
        range: 0...10,
        step: 0.5,
        defaultValue: 2
    )

    /// 表示できない投稿があったことを伝えるチップを出しておく時間。
    public static let crashQuarantineChipDuration = NumberTuning(
        id: "notice.crashQuarantineChipDuration",
        title: "表示できない投稿のチップを出しておく時間（秒）",
        range: 2...20,
        step: 0.5,
        defaultValue: 8
    )

    /// チップ（写真に保存しました、ダウンロード中など）が出入りし、並びを詰め直す時間。
    public static let noticeAnimationDuration = NumberTuning(
        id: "notice.animationDuration",
        title: "アプリ内通知のチップの出入りの時間（秒）",
        range: 0.05...2,
        step: 0.05,
        defaultValue: 0.2
    )

    /// チップを上へスワイプしてしまうとき、指を離した時点でこれより上へ動かしていたら、遅く離してもしまう。
    public static let noticeDismissDistance = NumberTuning(
        id: "notice.dismissDistance",
        title: "チップをしまうスワイプの距離（pt）",
        range: 4...80,
        step: 2,
        defaultValue: 24
    )

    /// チップを上へスワイプしてしまうとき、指を離した時点でこれより速く上へ動いていたら、距離が短くてもしまう。
    public static let noticeDismissVelocity = NumberTuning(
        id: "notice.dismissVelocity",
        title: "チップをしまうスワイプの速さ（pt/秒）",
        range: 50...1500,
        step: 50,
        defaultValue: 300
    )

    /// お気に入りやブーストの失敗など、もう一度選択すれば済む失敗を知らせるチップを出しておく時間。指が触れている間は数えない。
    public static let noticeFailureChipDuration = NumberTuning(
        id: "notice.failureChipDuration",
        title: "失敗を知らせるチップを出しておく時間（秒）",
        range: 1...10,
        step: 0.5,
        defaultValue: 4
    )

    /// 絵文字、アバター、添付ファイルの画像を、通信の失敗やサーバーの一時的な障害で読めなかったあと、再読み込みするまでの最初の間隔。続けて失敗するたびに倍にする。
    public static let imageRetryInitialDelay = NumberTuning(
        id: "images.retryInitialDelay",
        title: "読めなかった画像を再読み込みするまでの最初の間隔（秒）",
        range: 1...30,
        step: 1,
        defaultValue: 5
    )

    /// 読めなかった画像を再読み込みする間隔の上限。ストリーミングの再接続の上限と揃える。
    public static let imageRetryMaxDelay = NumberTuning(
        id: "images.retryMaxDelay",
        title: "読めなかった画像を再読み込みする間隔の上限（秒）",
        range: 10...600,
        step: 10,
        defaultValue: 60
    )

    /// 読めなかった画像が隠れている間に、見えるようになったかを確かめる間隔。見えてから再読み込みし始めるまでの遅れになる。
    public static let imageRetryHiddenRecheck = NumberTuning(
        id: "images.retryHiddenRecheck",
        title: "読めなかった画像が隠れている間に、見えたかを確かめる間隔（秒）",
        range: 0.2...10,
        step: 0.2,
        defaultValue: 1
    )

    /// プロフィールを開くときに、探し始めてから「取得中」のチップを出すまでの時間。すぐ見つかったときに、チップが一瞬だけ出入りしないようにする。
    /// 選択しても応答が届くまで画面が変わらないほかの操作（`SlowActivity`）の「取得中」と「削除中」のチップも、この時間で出す。
    public static let profileLookupChipDelay = NumberTuning(
        id: "notice.profileLookupChipDelay",
        title: "取得中と削除中のチップを出すまでの時間（秒）",
        range: 0...2,
        step: 0.1,
        defaultValue: 0.3
    )

    /// まとめてブーストで、1件ごとにあける間隔。ほかのサーバーは、ブーストを秒までの日時で並べるため、同じ1秒の中に送ると順番が入れ替わりうる。
    public static let batchReblogInterval = NumberTuning(
        id: "batch.reblogInterval",
        title: "まとめてブーストの1件ごとの間隔（秒）",
        range: 0...5,
        step: 0.1,
        defaultValue: 1.1
    )

    /// ステータスバーの場所に流す通知を、待っている通知がないときに出しておく時間。
    public static let statusBarTickerDuration = NumberTuning(
        id: "statusBarTicker.duration",
        title: "ステータスバーの通知を出しておく時間（秒）",
        range: 1...8,
        step: 0.1,
        defaultValue: 3
    )

    /// 待っている通知が多くても、1件を出しておく最短の時間。
    public static let statusBarTickerMinimumDuration = NumberTuning(
        id: "statusBarTicker.minimumDuration",
        title: "続けざまに流すときの最短の時間（秒）",
        range: 0.2...3,
        step: 0.1,
        defaultValue: 0.8
    )

    /// 待っている通知1件ごとに、出しておく時間に掛ける割合。小さいほど、溜まったときに速く流れる。
    public static let statusBarTickerShrink = NumberTuning(
        id: "statusBarTicker.shrink",
        title: "待っている1件ごとに時間に掛ける割合",
        range: 0.3...1,
        step: 0.05,
        defaultValue: 0.7
    )

    /// 待たせておく通知の上限。超えたら古いものから捨てる。
    public static let statusBarTickerCapacity = NumberTuning(
        id: "statusBarTicker.capacity",
        title: "待たせておく通知の上限（件）",
        range: 5...100,
        step: 5,
        defaultValue: 30
    )

    /// ステータスバーの通知で、何をされたかのアイコンを、名前の前に並べずアバターの右下に重ねる。名前の幅が広がる。
    /// ノッチの機種は左の場所が狭く、並べると名前が入らないため、この設定によらず重ねる。
    public static let statusBarTickerBadgesSymbol = ToggleTuning(
        id: "statusBarTicker.badgesSymbol",
        title: "アイコンをアバターに重ねる（アイランドと切り欠きなし）",
        defaultValue: false
    )

    /// ステータスバーの通知で、入りきらない名前と文頭の行末をぼかす幅。
    public static let statusBarTickerFadeWidth = NumberTuning(
        id: "statusBarTicker.fadeWidth",
        title: "ステータスバーの通知の行末をぼかす幅（pt）",
        range: 4...60,
        step: 2,
        defaultValue: 20
    )

    /// ステータスバーの通知が出入りする時間と、次の通知へ入れ替える時間。
    public static let statusBarTickerAnimationDuration = NumberTuning(
        id: "statusBarTicker.animationDuration",
        title: "ステータスバーの通知の出入りの時間（秒）",
        range: 0.05...1.5,
        step: 0.05,
        defaultValue: 0.35
    )

    /// 動画を再生している間、最後に触れてから操作の部品とボタンを隠すまでの時間。
    public static let mediaVideoControlsHideDelay = NumberTuning(
        id: "media.videoControlsHideDelay",
        title: "再生中に操作の部品を隠すまでの時間（秒）",
        range: 1...10,
        step: 0.5,
        defaultValue: 3
    )

    /// 動画をダブルタップして10秒戻ったか進んだことを知らせる表示を、出しておく時間。
    public static let mediaVideoSkipEffectDuration = NumberTuning(
        id: "media.videoSkipEffectDuration",
        title: "ダブルタップで飛んだことの表示を出しておく時間（秒）",
        range: 0.1...1.5,
        step: 0.05,
        defaultValue: 0.3
    )

    /// 動画とGIFの最初のフレームを描けないまま、読み込み中のインジケーターを出すまでの時間。すぐに描けたときに、インジケーターが一瞬だけ出ないようにする。
    public static let mediaVideoLoadingIndicatorDelay = NumberTuning(
        id: "media.videoLoadingIndicatorDelay",
        title: "動画の読み込み中のインジケーターを出すまでの時間（秒）",
        range: 0...3,
        step: 0.1,
        defaultValue: 0.5
    )

    /// 代替テキストを書いているとき、残りの文字数がこれ以下になったら残りを出す。
    public static let mediaDescriptionRemainingThreshold = NumberTuning(
        id: "media.descriptionRemainingThreshold",
        title: "代替テキストの残りの文字数を出し始める数",
        range: 0...1500,
        step: 10,
        defaultValue: 100
    )

    /// 代替テキストの入力欄を、書いた分だけ伸ばす最大の行数。超えたら伸ばさずに中でスクロールする。
    public static let mediaDescriptionMaxLines = NumberTuning(
        id: "media.descriptionMaxLines",
        title: "代替テキストの入力欄の最大の行数",
        range: 1...12,
        step: 1,
        defaultValue: 6
    )

    /// トリミングで枠のハンドルを離してから、枠を画面の中央いっぱいへ戻し始めるまでの時間（秒）。すぐ戻すと、続けて同じハンドルをつかみ直しにくい。
    public static let mediaCropRecenterDelay = NumberTuning(
        id: "media.cropRecenterDelay",
        title: "トリミングの枠を中央へ戻すまでの待ち（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.5
    )

    /// トリミングで、画像と枠を90度回す動きの時間（秒）。
    public static let mediaCropRotateDuration = NumberTuning(
        id: "media.cropRotateDuration",
        title: "トリミングで回す時間（秒）",
        range: 0.05...1.5,
        step: 0.05,
        defaultValue: 0.35
    )

    /// トリミングで、枠を画面の中央いっぱいへ戻す動きの時間（秒）。
    public static let mediaCropRecenterDuration = NumberTuning(
        id: "media.cropRecenterDuration",
        title: "トリミングの枠を中央へ戻す時間（秒）",
        range: 0.05...1.5,
        step: 0.05,
        defaultValue: 0.35
    )

    /// 書いていないときの投稿欄の高さ（pt）。細いほどタイムラインの閲覧を邪魔しない。
    public static let composeRestingHeight = NumberTuning(
        id: "compose.restingHeight",
        title: "書いていないときの投稿欄の高さ（pt）",
        range: 32...56,
        step: 1,
        defaultValue: 40
    )

    /// アプリ内のSafariのシートをいちばん下げたときの、画面の下端からの高さ（pt）。投稿欄で書いている間はこの高さまで下げる。
    /// 一時的に伏せておくために、グラバーで下げることもできる。中くらいの高さでタイムラインをスクロールする指がシートを引き下ろしても、
    /// いったんこの高さで止まるため、閉じにくくする役も持つ。
    /// 既定値は、シートの上端からSafariのナビバーの下端（区切り線の手前）まで。Safariは別のプロセスが描いていて、バーの高さを読むAPIがないので、iPhone 16 Proのシミュレーターで測った。
    public static let inAppBrowserCollapsedHeight = NumberTuning(
        id: "browser.collapsedHeight",
        title: "アプリ内のSafariを伏せたときの高さ（pt）",
        range: 40...200,
        step: 1,
        defaultValue: 66
    )

    /// ホームバーのある機種で、アプリ内のSafariの伏せた高さに足す長さ（pt）。足さないと、Safariの×とメニューのボタンが画面の丸い角とホームバーに当たる。
    public static let inAppBrowserCollapsedHomeIndicatorSpace = NumberTuning(
        id: "browser.collapsedHomeIndicatorSpace",
        title: "ホームバーのある機種でアプリ内のSafariの伏せた高さに足す長さ（pt）",
        range: 0...40,
        step: 1,
        defaultValue: 13
    )

    /// アプリ内のSafariのシートを引いている途中に、指を止めてスナップ点を作るまでの時間（秒）。
    public static let inAppBrowserSnapDwell = NumberTuning(
        id: "browser.snapDwell",
        title: "アプリ内のSafariのシートで指を止めてスナップ点を作るまでの時間（秒）",
        range: 0.1...2,
        step: 0.05,
        defaultValue: 0.4
    )

    /// アプリ内のSafariのシートを引いている途中に、指を止めたと見なす動きの幅（pt）。
    public static let inAppBrowserSnapTolerance = NumberTuning(
        id: "browser.snapTolerance",
        title: "アプリ内のSafariのシートで指を止めたと見なす動きの幅（pt）",
        range: 1...20,
        step: 1,
        defaultValue: 4
    )

    /// アプリ内のSafariのビューを、シートの上端から下げる長さ（pt）。Safariの×ボタンの上の余白を左の余白と揃える。
    public static let inAppBrowserSafariTopInset = NumberTuning(
        id: "browser.safariTopInset",
        title: "アプリ内のSafariのシートの上端からの空き（pt）",
        range: 0...40,
        step: 1,
        defaultValue: 13
    )

    /// iPadの幅などでの、アプリ内のSafariのシートの幅の上限（pt）。
    public static let inAppBrowserSheetMaximumWidth = NumberTuning(
        id: "browser.sheetMaximumWidth",
        title: "アプリ内のSafariのシートの幅の上限（pt）",
        range: 320...1000,
        step: 10,
        defaultValue: 540
    )

    /// アプリ内のSafariのシートを全画面に広げたときの、後ろの暗さ。
    public static let inAppBrowserSheetDimAlpha = NumberTuning(
        id: "browser.sheetDimAlpha",
        title: "アプリ内のSafariを全画面に広げたときの後ろの暗さ",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.3
    )

    /// アプリ内のSafariを伏せたときに、タブバーとカプセルを下げる長さ（pt）。縮小した後ろの画面を、見せる範囲よりこの長さだけ下へはみ出させる。
    public static let inAppBrowserDockContentOverhang = NumberTuning(
        id: "browser.dockContentOverhang",
        title: "アプリ内のSafariを伏せたときにタブバーを下げる長さ（pt）",
        range: 0...22,
        step: 1,
        defaultValue: 14
    )

    /// アプリ内のSafariを伏せたときの、縮小した後ろの画面の下の角のradius（pt）。
    public static let inAppBrowserDockCornerRadius = NumberTuning(
        id: "browser.dockCornerRadius",
        title: "アプリ内のSafariのシートと、縮小した後ろの画面の角のradius（pt）",
        range: 0...80,
        step: 1,
        defaultValue: 38
    )

    /// アプリ内のSafariを伏せたときと戻したときに、後ろの画面の大きさを変える時間（秒）。
    public static let inAppBrowserDockDuration = NumberTuning(
        id: "browser.dockDuration",
        title: "アプリ内のSafariのシートと後ろの画面が動く時間（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.35
    )

    /// アプリ内のSafariのシートの上端の、引いて高さを変えるハンドル領域の高さ（pt）。引ける範囲（`inAppBrowserBarGrabHeight`）の高さに足す。Safariのビューはシートの上端から広がるので、Safariの位置は変わらない。
    public static let inAppBrowserHandleHeight = NumberTuning(
        id: "browser.handleHeight",
        title: "アプリ内のSafariの上端のハンドル領域の高さ（pt）",
        range: 8...40,
        step: 2,
        defaultValue: 12
    )

    /// アプリ内のSafariのバーの上に重ねる、引いてシートの高さを変える範囲の高さ（pt）。上端のハンドル領域のすぐ下から数え、ハンドル領域の高さの分も範囲に含める。0で重ねない。
    /// Safariのバーはページをスクロールすると細くなり、アプリからは今の高さがわからない。細いバーより高くすると、そのときにページの上を覆い、覆ったところのリンクを選択できなくなる。
    public static let inAppBrowserBarGrabHeight = NumberTuning(
        id: "browser.barGrabHeight",
        title: "アプリ内のSafariのバーの上の、引ける範囲の高さ（pt）",
        range: 0...60,
        step: 2,
        defaultValue: 16
    )

    /// アプリ内のSafariのバーの上に重ねる、引ける範囲の左右の空き（pt）。左右のSafariのボタン（×とメニュー）を選択できるように空ける。
    public static let inAppBrowserBarGrabInset = NumberTuning(
        id: "browser.barGrabInset",
        title: "アプリ内のSafariのバーの上の、引ける範囲の左右の空き（pt）",
        range: 0...140,
        step: 4,
        defaultValue: 80
    )

    /// アプリ内のSafariのバーの上に重ねる引ける範囲を、半透明の赤で塗って見えるようにする。範囲を確かめるためのもの。
    public static let inAppBrowserShowsBarGrabArea = ToggleTuning(
        id: "browser.showsBarGrabArea",
        title: "アプリ内のSafariのバーの上の、引ける範囲に色を付ける",
        defaultValue: false
    )

    /// 指を離してからSafariの大きさを変えるまでの時間。
    /// 離した直後はシートの大きさが続けて変わり、そのたびにSafariの大きさを変えるとタップを受けなくなる（シミュレーターで確かめた）ので、この時間待って1回にまとめる。
    public static let inAppBrowserSafariResizeDelay = NumberTuning(
        id: "browser.safariResizeDelay",
        title: "指を離してからアプリ内のSafariの大きさを変えるまでの時間（秒）",
        range: 0...0.5,
        step: 0.01,
        defaultValue: 0.05
    )

    /// アプリ内のSafariを、伏せた高さで出してから中くらいの高さへ広げる。
    /// 実機では、中くらいの高さで直接出すと、ページを描く前の空のシートが上がってきて、手前で本物のシートに跳んで止まって見える。
    /// 小さく出して上がりきってから広げると、広げる動きはページを描いたシートで動き、跳ぶ動きが目立ちにくくなる。実機で比べて、こちらを既定にした。
    public static let inAppBrowserGrowsFromCollapsed = ToggleTuning(
        id: "browser.growsFromCollapsed",
        title: "アプリ内のSafariを伏せた高さから広げて出す",
        defaultValue: true
    )

    /// 投稿欄が、細いカプセルと書くときの形の間で形を変える時間（秒）。位置の動きはキーボードに合わせて別に動く。
    public static let composeMorphDuration = NumberTuning(
        id: "compose.morphDuration",
        title: "投稿欄が形を変える時間（秒）",
        range: 0.05...1.5,
        step: 0.05,
        defaultValue: 0.35
    )

    /// 投稿欄の開閉で、片方にしかない本文の文字を入れ替えるとき、出ていく文字を消し切る時点。形を変える時間に対する割合。
    /// 同じ場所に出入りする文字（宛先だけの返信の「いまどうしてる？」と宛先など）を、同時に見せないため。
    public static let composeTextSwapOutEnd = NumberTuning(
        id: "compose.textSwapOutEnd",
        title: "本文の入れ替えで消し切る時点（割合）",
        range: 0.05...0.9,
        step: 0.05,
        defaultValue: 0.2
    )

    /// 投稿欄の開閉で、片方にしかない本文の文字を入れ替えるとき、入ってくる文字がフェードインし終える時点。形を変える時間に対する割合。
    /// フェードインし始めるのは、消し切る時点から。
    public static let composeTextSwapInEnd = NumberTuning(
        id: "compose.textSwapInEnd",
        title: "本文の入れ替えでフェードインし終える時点（割合）",
        range: 0.1...1,
        step: 0.05,
        defaultValue: 0.5
    )

    /// 書いていない投稿欄のカプセルに重ねた写真のうち、手前の1枚目を回す角度（度）。正の値で右回り。
    public static let composeStackFrontRotation = NumberTuning(
        id: "compose.stackFrontRotation",
        title: "カプセルの1枚目の写真の角度（度）",
        range: -15...15,
        step: 0.5,
        defaultValue: -2
    )

    /// カプセルに重ねた写真のうち、2枚目を回す角度（度）。正の値で右回り。
    public static let composeStackBackRotation = NumberTuning(
        id: "compose.stackBackRotation",
        title: "カプセルの2枚目の写真の角度（度）",
        range: -15...15,
        step: 0.5,
        defaultValue: 7
    )

    /// カプセルの2枚目の写真の中心を、1枚目の中心から横にずらす量（pt）。負の値で左。
    public static let composeStackBackOffsetX = NumberTuning(
        id: "compose.stackBackOffsetX",
        title: "カプセルの2枚目の写真を横にずらす量（pt、負で左）",
        range: -8...8,
        step: 0.5,
        defaultValue: 4
    )

    /// カプセルの2枚目の写真の中心を、1枚目の中心から縦にずらす量（pt）。負の値で上。
    public static let composeStackBackOffsetY = NumberTuning(
        id: "compose.stackBackOffsetY",
        title: "カプセルの2枚目の写真を縦にずらす量（pt、負で上）",
        range: -8...8,
        step: 0.5,
        defaultValue: 1
    )

    /// カプセルに重ねた写真のうち、1枚目の左上側からのぞかせる3枚目を回す角度（度）。正の値で右回り。2枚目と逆の向きにして、スタックの左右の釣り合いを取る。
    public static let composeStackThirdRotation = NumberTuning(
        id: "compose.stackThirdAngle",
        title: "カプセルの3枚目の写真の角度（度）",
        range: -15...15,
        step: 0.5,
        defaultValue: -8
    )

    /// カプセルの3枚目の写真の中心を、1枚目の中心から横にずらす量（pt）。負の値で左。
    public static let composeStackThirdOffsetX = NumberTuning(
        id: "compose.stackThirdOffsetX",
        title: "カプセルの3枚目の写真を横にずらす量（pt、負で左）",
        range: -8...8,
        step: 0.5,
        defaultValue: -3
    )

    /// カプセルの3枚目の写真の中心を、1枚目の中心から縦にずらす量（pt）。負の値で上。
    public static let composeStackThirdOffsetY = NumberTuning(
        id: "compose.stackThirdOffsetY",
        title: "カプセルの3枚目の写真を縦にずらす量（pt、負で上）",
        range: -8...8,
        step: 0.5,
        defaultValue: -1
    )

    /// 投稿欄を勢いよく下げて閉じたときに、カプセルに重ねた写真を散らばらせる。オフなら、いつも正解の形に重ねる。
    public static let composeStackScatter = ToggleTuning(
        id: "compose.stackScatter",
        title: "投稿欄を勢いよく下げて閉じると、カプセルの写真を散らばらせる",
        defaultValue: true
    )

    /// 写真を散らばらせるときに、角度に足す乱数の最大（度）。閉じる速さが最大のときの幅。
    public static let composeStackScatterRotation = NumberTuning(
        id: "compose.stackScatterRotation",
        title: "カプセルの写真を散らばらせる角度の最大（度）",
        range: 0...20,
        step: 0.5,
        defaultValue: 6
    )

    /// 写真を散らばらせるときに、ずらしに足す乱数の最大（pt）。閉じる速さが最大のときの幅。
    public static let composeStackScatterOffset = NumberTuning(
        id: "compose.stackScatterOffset",
        title: "カプセルの写真を散らばらせるずらしの最大（pt）",
        range: 0...8,
        step: 0.5,
        defaultValue: 2.5
    )

    /// 写真を散らばらせ始める、投稿欄を下げる速さ（pt/秒）。これより遅ければ散らばらせない。
    public static let composeStackScatterMinVelocity = NumberTuning(
        id: "compose.stackScatterMinVelocity",
        title: "カプセルの写真を散らばらせ始める、下げる速さ（pt/秒）",
        range: 0...5000,
        step: 100,
        defaultValue: 500
    )

    /// 写真を最も大きく散らばらせる、投稿欄を下げる速さ（pt/秒）。
    public static let composeStackScatterMaxVelocity = NumberTuning(
        id: "compose.stackScatterMaxVelocity",
        title: "カプセルの写真を最も散らばらせる、下げる速さ（pt/秒）",
        range: 500...10000,
        step: 100,
        defaultValue: 2500
    )

    /// カプセルに重ねた写真のスタックが、カプセルに落とす影の不透明度。
    public static let composeStackShadowOpacity = NumberTuning(
        id: "compose.stackShadowOpacity",
        title: "カプセルの写真のスタックが背景に落とす影の不透明度",
        range: 0...0.6,
        step: 0.01,
        defaultValue: 0.15
    )

    /// カプセルに重ねた写真のうち、上の写真が下の写真に落とす影の不透明度。
    public static let composeStackBetweenShadowOpacity = NumberTuning(
        id: "compose.stackBetweenShadowOpacity",
        title: "カプセルの写真同士の影の不透明度",
        range: 0...0.6,
        step: 0.01,
        defaultValue: 0.15
    )

    /// 投稿欄の開閉で、3枚目より後ろの添付の写真を、1枚ごとに遅らせて動かす間隔（秒）。重ねた写真の下のほうにある写真が、手前の写真と一緒に動いてひと塊に見えないようにする。
    /// 遅らせた分だけ速く動かし、着く時刻は形を変える動きの終わりに揃える。
    public static let composeStackStagger = NumberTuning(
        id: "compose.stackStagger",
        title: "投稿欄の開閉で、3枚目より後ろの写真を遅らせる間隔（秒）",
        range: 0...0.15,
        step: 0.01,
        defaultValue: 0.04
    )

    /// リンクにタイトルを付けるとき、URLを次の行の位置へ動かし、タイトルをフェードインさせる動きの時間。0なら動かさずに置き換える。
    public static let linkTitleMorphDuration = NumberTuning(
        id: "compose.linkTitleMorphDuration",
        title: "リンクにタイトルを付けるときの変形の時間（秒）",
        range: 0...3,
        step: 0.05,
        defaultValue: 0.6
    )

    /// URLの後ろに続いた文字を知らせるシートで、URLの先頭を見せてからカメラが動き始めるまでの時間。決まりはdocs/compose.mdの「URLの後ろに続いた文字」にある。
    public static let extendedURLHeadHold = NumberTuning(
        id: "compose.extendedURLHeadHold",
        title: "URLの後ろの文字：URLの先頭を見せる時間（秒）",
        range: 0...3,
        step: 0.05,
        defaultValue: 0.5
    )

    /// カメラがURLの先頭から、文字がつながっているところまで動く時間。
    public static let extendedURLPanDuration = NumberTuning(
        id: "compose.extendedURLPanDuration",
        title: "URLの後ろの文字：カメラが動く時間（秒）",
        range: 0.1...4,
        step: 0.05,
        defaultValue: 0.9
    )

    /// カメラがつながっているところに着いてから、切る線が入り始めるまでの時間。つながっているのを見せる。
    public static let extendedURLJunctionHold = NumberTuning(
        id: "compose.extendedURLJunctionHold",
        title: "URLの後ろの文字：つながっているところを見せる時間（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.3
    )

    /// つながっているところに縦の線が入りきる時間。短いほど素早く切れる。
    public static let extendedURLCutDuration = NumberTuning(
        id: "compose.extendedURLCutDuration",
        title: "URLの後ろの文字：切る線が入る時間（秒）",
        range: 0.01...1,
        step: 0.01,
        defaultValue: 0.06
    )

    /// 切ったところが開く幅。
    public static let extendedURLCutGap = NumberTuning(
        id: "compose.extendedURLCutGap",
        title: "URLの後ろの文字：切ったところが開く幅（pt）",
        range: 0...20,
        step: 1,
        defaultValue: 6
    )

    /// 切ってから、切り離した文字が次の行へ動き始めるまでの時間。
    public static let extendedURLCutHold = NumberTuning(
        id: "compose.extendedURLCutHold",
        title: "URLの後ろの文字：切ってから動き始めるまでの時間（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.6
    )

    /// 切り離した文字が次の行の先頭へ動き、カメラが左へ戻る時間。横の動きとカメラは決まった時間で止まる曲線で動かし、下へ落ちる動きだけは、この0.45倍の長さのスプリングで動かす。
    public static let extendedURLDropDuration = NumberTuning(
        id: "compose.extendedURLDropDuration",
        title: "URLの後ろの文字：次の行へ動く時間（秒）",
        range: 0.1...3,
        step: 0.05,
        defaultValue: 0.8
    )

    /// 次の行へ着いた形を見せてから、薄くし始めるまでの時間。
    public static let extendedURLEndHold = NumberTuning(
        id: "compose.extendedURLEndHold",
        title: "URLの後ろの文字：着いた形を見せる時間（秒）",
        range: 0...5,
        step: 0.1,
        defaultValue: 1.4
    )

    /// 着いた形を薄くして消す時間と、最初の形をフェードインさせる時間。
    public static let extendedURLFadeDuration = NumberTuning(
        id: "compose.extendedURLFadeDuration",
        title: "URLの後ろの文字：薄くして繰り返す時間（秒）",
        range: 0.05...2,
        step: 0.05,
        defaultValue: 0.3
    )

    /// リンクにタイトルを付けるとき、読んでいるURLの上をきらめきが1回流れる時間。
    public static let linkTitleShimmerPeriod = NumberTuning(
        id: "compose.linkTitleShimmerPeriod",
        title: "タイトルを読んでいる間のきらめきが流れる時間（秒）",
        range: 0.3...4,
        step: 0.1,
        defaultValue: 1.2
    )

    /// リンクにタイトルを付けるとき、きらめきをフェードインさせたり、薄くして消したりする時間。読み終えたときと、読んでいる間にURLの折り返しが変わって入れ替えるときに使う。
    public static let linkTitleShimmerFadeDuration = NumberTuning(
        id: "compose.linkTitleShimmerFadeDuration",
        title: "きらめきを出し入れする時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.2
    )

    /// メニューの並びの設定で、横並びに入る項目が変わり、インデントが付いたり外れたりする時間。
    public static let menuLayoutIndentDuration = NumberTuning(
        id: "settings.menuLayoutIndentDuration",
        title: "メニューの並びの設定で、横並びのインデントが変わる時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 外観の設定のプレビューで、アバターと絵文字を静止画からアニメーション版に替えるときのクロスフェードの時間。
    /// カスタム絵文字は端末の時刻に合わせたフレームから再生するので、替えた瞬間に色が1フレームで飛ぶのを、混ぜてつなぐ。
    public static let appearancePreviewAnimatedAvatarFadeDuration = NumberTuning(
        id: "settings.appearancePreviewAnimatedAvatarFadeDuration",
        title: "外観の設定のプレビューで、アバターと絵文字をアニメーション版に切り替えるフェードの時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.3
    )

    /// レイアウトプレビューの拡大と移動（docs/appearance.mdの「拡大と移動」）で、指で縮小できる倍率の下限。
    public static let appearancePreviewMinimumZoom = NumberTuning(
        id: "settings.appearancePreviewMinimumZoom",
        title: "レイアウトプレビューの倍率の下限",
        range: 0.05...1,
        step: 0.05,
        defaultValue: 0.25
    )

    /// レイアウトプレビューで、指で広げられる倍率の上限。
    public static let appearancePreviewMaximumZoom = NumberTuning(
        id: "settings.appearancePreviewMaximumZoom",
        title: "レイアウトプレビューの倍率の上限",
        range: 2...20,
        step: 0.5,
        defaultValue: 8
    )

    /// レイアウトプレビューをダブルタップして拡大する倍率。
    public static let appearancePreviewDoubleTapZoom = NumberTuning(
        id: "settings.appearancePreviewDoubleTapZoom",
        title: "レイアウトプレビューをダブルタップして拡大する倍率",
        range: 1.5...8,
        step: 0.5,
        defaultValue: 2.5
    )

    /// レイアウトプレビューの領域を、グラバーで低くできる下限（pt）。隅のボタンが収まる高さ。
    public static let appearancePreviewMinimumHeight = NumberTuning(
        id: "settings.appearancePreviewMinimumHeight",
        title: "レイアウトプレビューの場所の高さの下限（pt）",
        range: 60...300,
        step: 4,
        defaultValue: 96
    )

    /// レイアウトプレビューの領域を、グラバーで高くしても、項目のリストに残す高さ（pt）。リストが数行見えるようにする。
    public static let appearancePreviewListMinimumHeight = NumberTuning(
        id: "settings.appearancePreviewListMinimumHeight",
        title: "レイアウトプレビューの場所を高くしても項目のリストに残す高さ（pt）",
        range: 80...500,
        step: 4,
        defaultValue: 200
    )

    /// レイアウトプレビューの方眼で、4ptのマスが画面上でこれより小さくなったら、16ptの線だけにする（pt）。
    public static let appearancePreviewFineGridThreshold = NumberTuning(
        id: "settings.appearancePreviewFineGridThreshold",
        title: "レイアウトプレビューの方眼で、細かいマスを消す画面上の大きさ（pt）",
        range: 1...20,
        step: 1,
        defaultValue: 6
    )

    /// レイアウトプレビューを開いて等倍で描いてから、全体の表示へ縮小し始めるまでの時間（秒）。
    public static let appearancePreviewFitDelay = NumberTuning(
        id: "settings.appearancePreviewFitDelay",
        title: "レイアウトプレビューを開いてから全体の表示へ縮小するまでの時間（秒）",
        range: 0...2,
        step: 0.05,
        defaultValue: 0.45
    )

    /// 外観の設定のアイテムの画面で、外観とレイアウトを分ける形（docs/appearance.mdの「アイテムの画面」）。
    public static let layoutItemPaneStyle = ChoiceTuning(
        id: "settings.layoutItemPaneStyle",
        title: "外観の設定のアイテムの画面で、外観とレイアウトを分ける形",
        defaultValue: LayoutItemPaneStyle.disclosure
    )

    /// 数値の行やボックスの図の辺を横にドラッグして値を変える（docs/appearance.mdの「スクラブ」）ときの、1刻み進める横の動き（pt）。
    public static let scrubPointsPerStep = NumberTuning(
        id: "settings.scrubPointsPerStep",
        title: "横のドラッグで値を1刻み変える動き（pt）",
        range: 1...30,
        step: 1,
        defaultValue: 6
    )

    /// 横のドラッグで値を変え始めるか、スクロールに任せるかを決めるまでの動き（pt）。
    public static let scrubStartDistance = NumberTuning(
        id: "settings.scrubStartDistance",
        title: "横のドラッグかスクロールかを決めるまでの動き（pt）",
        range: 4...40,
        step: 1,
        defaultValue: 12
    )

    /// 横のドラッグで値を変え始める、水平からの角度の上限（度）。これより縦に近い動きはスクロールにする。
    public static let scrubMaximumAngle = NumberTuning(
        id: "settings.scrubMaximumAngle",
        title: "横のドラッグで値を変え始める、水平からの角度の上限（度）",
        range: 5...60,
        step: 5,
        defaultValue: 30
    )

    /// 投稿欄を展開ボタンで本文に合わせた高さまで広げる時間と、5行の高さに戻す時間（秒）。
    public static let composeExpandDuration = NumberTuning(
        id: "compose.expandDuration",
        title: "投稿欄を広げる・戻す時間（秒）",
        range: 0.05...1.5,
        step: 0.05,
        defaultValue: 0.35
    )

    /// 改行や折り返しで本文の行が増減したときに、投稿欄の高さを変える時間。
    public static let composeTextGrowDuration = NumberTuning(
        id: "compose.textGrowDuration",
        title: "本文の行が増減したときに欄の高さを変える時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 投票の選択肢の欄が増減したときに、投稿欄の高さを変え、欄をフェードインさせる（薄くする）時間。
    public static let composePollOptionDuration = NumberTuning(
        id: "compose.pollOptionDuration",
        title: "投票の選択肢の欄が増減したときに欄の高さを変える時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 投票の設定（締め切り、選び方、結果を表示するか）を変えたときに、ボタンの中身を入れ替え、ボタンの幅と位置を変える時間。
    public static let composePollSettingDuration = NumberTuning(
        id: "compose.pollSettingDuration",
        title: "投票の設定を変えたときにボタンを入れ替える時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.3
    )

    /// 投票の欄を出して本文を書いているとき、本文に残す最低の行数。欄を全部出すと本文がこの高さより低くなるなら、選択肢の欄を1行に折りたたむ。
    public static let composePollFoldMinBodyLines = NumberTuning(
        id: "compose.pollFoldMinBodyLines",
        title: "投票の欄を折りたたんで本文に残す最低の行数",
        range: 1...10,
        step: 1,
        defaultValue: 3
    )

    /// 投票の選択肢の欄を折りたたむ、開くときに、投稿欄の高さを変え、中身を入れ替える時間。
    public static let composePollFoldDuration = NumberTuning(
        id: "compose.pollFoldDuration",
        title: "投票の選択肢の欄を折りたたむ、開く時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 書いている間に返信先や引用元を替えたときに、ラベルを入れ替え、幅を変える時間。
    public static let composeReplyLabelSwitchDuration = NumberTuning(
        id: "compose.replyLabelSwitchDuration",
        title: "返信先や引用元を替えたときにラベルを入れ替える時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.25
    )

    /// 投稿欄を展開ボタンで広げたときの、本文の最低の行数。本文がこれより短くても、この行数の高さまで広げて書き足す場所を先に取る。
    public static let composeExpandedMinLines = NumberTuning(
        id: "compose.expandedMinLines",
        title: "投稿欄を広げたときの最低の行数",
        range: 1...20,
        step: 1,
        defaultValue: 5
    )

    /// メディアを選ぶシートと絵文字ピッカーの低いときの高さを、最後に出したキーボードの高さに合わせる。
    /// 切ると、キーボードを一度も出していないときと同じく、決めた高さで出す。
    public static let composePickerMatchesKeyboard = ToggleTuning(
        id: "compose.pickerMatchesKeyboard",
        title: "メディアのシートと絵文字ピッカーをキーボードの高さに合わせる",
        defaultValue: true
    )

    /// メディアを選ぶシートと絵文字ピッカーの、低いときの画面の下端からの高さ（pt）。キーボードの高さが分からないときや、合わせないときに使う。
    /// 2つのシートは同じ高さにする。入れ替えても投稿欄のバーが上下に動かないようにするため。
    /// キーボードの高さは日本語入力の候補の段や他社のキーボードで変わり、ハードウェアキーボードでは0になる。
    public static let composePickerHeight = NumberTuning(
        id: "compose.pickerHeight",
        title: "メディアのシートと絵文字ピッカーの決めた高さ（pt）",
        range: 200...500,
        step: 2,
        defaultValue: 336
    )

    /// 絵文字ピッカーで、絵文字を並べた部分の上下の端の効果を、検索欄の下端と下の段の上端ではっきり区切る（`.hard`）。切ると、やわらかくぼかす（`.soft`）。
    /// 実機で見比べて、既定は`.soft`にした。
    public static let composeEmojiPaletteHardEdgeEffect = ToggleTuning(
        id: "compose.emojiPalette.hardEdgeEffect",
        title: "絵文字ピッカーの絵文字の並びの上下の端をはっきり区切る",
        defaultValue: false
    )

    /// 絵文字ピッカーで絵文字を入れたときと削除キーを押したときの、ハプティクスの強さ。スタイルは`light`で、0なら出さない。決まりはdocs/compose.mdの「入れ方」にある。
    public static let composeEmojiPaletteHapticIntensity = NumberTuning(
        id: "compose.emojiPalette.hapticIntensity",
        title: "絵文字ピッカーで入れたときのハプティクスの強さ（0で出さない）",
        range: 0...1,
        step: 0.05,
        defaultValue: 1
    )

    /// 絵文字ピッカーの下の段（グループのボタンと削除キー）の高さ（pt）。HIGの勧める44ptに届かなくても、選択できなくて困る操作ではないため、絵文字を並べた部分の広さと見比べて選ぶ。
    public static let composeEmojiPaletteBarHeight = NumberTuning(
        id: "compose.emojiPalette.barHeight",
        title: "絵文字ピッカーの下の段の高さ（pt）",
        range: 28...50,
        step: 1,
        defaultValue: 38
    )

    /// 絵文字のパレットの、絵文字1つの枠の大きさ（pt）。
    public static let composeEmojiPaletteCellSize = NumberTuning(
        id: "compose.emojiPalette.cellSize",
        title: "絵文字のパレットの絵文字の枠（pt）",
        range: 32...72,
        step: 2,
        defaultValue: 48
    )

    /// 絵文字のパレットでカスタム絵文字を長押ししたときに、持ち上げて見せる画像の高さ（pt）。
    public static let composeEmojiPalettePreviewHeight = NumberTuning(
        id: "compose.emojiPalette.previewHeight",
        title: "絵文字のパレットの長押しのプレビューの高さ（pt）",
        range: 64...240,
        step: 8,
        defaultValue: 120
    )

    /// 絵文字のパレットで、横長のカスタム絵文字に横に使わせるマスの数の上限。
    public static let composeEmojiPaletteMaxSpan = NumberTuning(
        id: "compose.emojiPalette.maxSpan",
        title: "絵文字のパレットの横長の絵文字のマスの上限",
        range: 1...6,
        step: 1,
        defaultValue: 3
    )

    /// 絵文字のパレットで、横長のカスタム絵文字を1マスの高さのどこまで縮小して描いてよいか。これより小さくなるなら、マスを横に足す。
    public static let composeEmojiPaletteMinimumHeightFraction = NumberTuning(
        id: "compose.emojiPalette.minimumHeightFraction",
        title: "絵文字のパレットの横長の絵文字を縮小してよい高さ（割合）",
        range: 0.3...1,
        step: 0.05,
        defaultValue: 0.7
    )

    /// 絵文字のパレットの先頭に出す、最近使った絵文字の数。
    public static let composeEmojiPaletteRecentLimit = NumberTuning(
        id: "compose.emojiPalette.recentLimit",
        title: "絵文字のパレットの最近使った絵文字の数",
        range: 0...60,
        step: 1,
        defaultValue: 24
    )

    /// アイコンのピッカーの先頭に出す、最近使ったアイコンの数。
    public static let symbolPickerRecentLimit = NumberTuning(
        id: "symbolPicker.recentLimit",
        title: "アイコンのピッカーの最近使ったアイコンの数",
        range: 0...60,
        step: 1,
        defaultValue: 24
    )

    /// 絵文字のパレットで、静止画が届くまでの間に描くサムネイルの高さのピクセル数（`EmojiThumbnails`）。
    /// 変えると、作ってあるものを捨てて作り直す。起動し直したときから効く。
    public static let composeEmojiPaletteThumbnailHeight = NumberTuning(
        id: "compose.emojiPalette.thumbnailHeight",
        title: "絵文字のパレットのサムネイルの高さ（px、起動し直すと効く）",
        range: 8...96,
        step: 4,
        defaultValue: 32
    )

    /// 送信前に縮小するとき、JPEGとHEICで作り直す品質。
    public static let mediaImageQuality = NumberTuning(
        id: "compose.media.imageQuality",
        title: "画像を作り直す品質",
        range: 0.5...1,
        step: 0.01,
        defaultValue: 0.85
    )

    /// 送信前に縮小するとき、1920×1080で書き出す動画のビットレート（Mbps）。ほかの大きさでは画素数に比例させる。
    public static let mediaVideoBitRate = NumberTuning(
        id: "compose.media.videoBitRate",
        title: "動画のビットレート（1080p、Mbps）",
        range: 2...20,
        step: 0.5,
        defaultValue: 8
    )

    /// サーバーの容量の上限に収めるとき、これより低いビットレートにしか収まらない動画は、解像度を下げる。解像度を下げても収まらなければ、送らない。
    /// 1920×1080のときの値（Mbps）で、ほかの大きさでは画素数に比例させる。
    public static let mediaVideoMinimumBitRate = NumberTuning(
        id: "compose.media.videoMinimumBitRate",
        title: "動画の見られる画質の下限（1080p、Mbps）",
        range: 0.3...4,
        step: 0.1,
        defaultValue: 1
    )

    /// サーバーの容量の上限に収めるとき、上限のどれだけまでを使うか。動画は書き出したあとに上限をわずかに超えることがあるため、余裕を残す。
    public static let mediaSizeLimitMargin = NumberTuning(
        id: "compose.media.sizeLimitMargin",
        title: "容量の上限のうち使う割合",
        range: 0.8...1,
        step: 0.01,
        defaultValue: 0.95
    )

    /// 端末で書き出してから送るとき、進捗の円のうち書き出しに割り振る割合。かかる時間は動画の長さ、容量、電波で変わり、予想できないので決め打ちする。
    public static let mediaExportProgressShare = NumberTuning(
        id: "compose.media.exportProgressShare",
        title: "進捗のうち書き出しの割合",
        range: 0.1...0.9,
        step: 0.05,
        defaultValue: 0.5
    )

    /// 動画の書き出しの好みの値。
    @MainActor
    public static func videoQuality(in store: TuningStore) -> VideoPlan.Quality {
        VideoPlan.Quality(
            bitRate1080p: Int(store.value(of: mediaVideoBitRate) * 1_000_000),
            minimumBitRate1080p: Int(store.value(of: mediaVideoMinimumBitRate) * 1_000_000),
            sizeLimitMargin: store.value(of: mediaSizeLimitMargin),
            audioBitRate: 128_000
        )
    }

    /// メンションとハッシュタグの補完で、打つのが止まってから問い合わせるまでの時間（秒）。
    public static let completionDebounce = NumberTuning(
        id: "compose.completion.debounce",
        title: "補完：問い合わせまでの待ち（秒）",
        range: 0...1,
        step: 0.05,
        defaultValue: 0.15
    )

    /// 補完の候補を出す数。
    public static let completionLimit = NumberTuning(
        id: "compose.completion.limit",
        title: "補完：候補の数",
        range: 1...10,
        step: 1,
        defaultValue: 5
    )

    /// メンションとハッシュタグで、記号のあとに何文字打ったらサーバーで探すか。届くまでは、ローカルの候補（自分のタグ、返信先の人、補完で選んだ人）だけを出す。
    /// web UIと同じく2文字にする。1文字で問い合わせると、stellaria.networkのアカウント検索は500を返した（2026年10月）。
    public static let completionMinimumQuery = NumberTuning(
        id: "compose.completion.minimumQuery",
        title: "補完：メンションとタグをサーバーで探す文字数",
        range: 1...4,
        step: 1,
        defaultValue: 2
    )

    /// カスタム絵文字で、`:`のあとに何文字打ったら候補を出すか。絵文字のリストはローカルにあり問い合わせないので、少なくてよい。
    /// 0にすると、「例:」のように日本語のすぐ後に`:`を打つたびに候補が出るため、既定は1にする。
    public static let completionEmojiMinimumQuery = NumberTuning(
        id: "compose.completion.emojiMinimumQuery",
        title: "補完：絵文字を出す文字数",
        range: 0...4,
        step: 1,
        defaultValue: 1
    )

    /// 補完の候補のリストを出し入れする時間（秒）。
    public static let completionFadeDuration = NumberTuning(
        id: "compose.completion.fadeDuration",
        title: "補完：候補のリストの出入りの時間（秒）",
        range: 0...0.6,
        step: 0.02,
        defaultValue: 0.12
    )

    /// 出ている補完の候補のリストで、候補の数が変わったときに、リストの高さを変えて中身を入れ替える時間（秒）。
    public static let completionResizeDuration = NumberTuning(
        id: "compose.completion.resizeDuration",
        title: "補完：候補の数が変わったときにリストの高さを変える時間（秒）",
        range: 0...0.6,
        step: 0.02,
        defaultValue: 0.25
    )

    @MainActor
    public static func completionSettings(in store: TuningStore) -> CompletionModel.Settings {
        CompletionModel.Settings(
            debounce: .milliseconds(Int(store.value(of: completionDebounce) * 1000)),
            limit: Int(store.value(of: completionLimit)),
            minimumSearchQueryLength: Int(store.value(of: completionMinimumQuery))
        )
    }

    /// 語にする文字数。メンションとハッシュタグは記号だけでも語にし、サーバーで探すかは`CompletionModel`が決める。
    @MainActor
    public static func completionMinimumQueryLength(in store: TuningStore) -> [CompletionKind: Int] {
        [.mention: 0, .hashtag: 0, .emoji: Int(store.value(of: completionEmojiMinimumQuery))]
    }

    /// 読めなかった画像を再読み込みする間隔。
    @MainActor
    public static func imageRetry(in store: TuningStore) -> RetrySchedule.Policy {
        RetrySchedule.Policy(
            initialDelay: .seconds(store.value(of: imageRetryInitialDelay)),
            maxDelay: .seconds(store.value(of: imageRetryMaxDelay)),
            jitter: .standard,
            hiddenRecheckInterval: .seconds(store.value(of: imageRetryHiddenRecheck))
        )
    }

    /// ストリーミングにつながらない間の、ポーリングと知らせるまでの時間。
    @MainActor
    public static func liveUpdates(in store: TuningStore) -> LiveUpdates.Policy {
        LiveUpdates.Policy(
            pollingInterval: .seconds(store.value(of: pollingInterval)),
            outageNoticeDelay: .seconds(store.value(of: outageNoticeDelay))
        )
    }

    /// ステータスバーの通知を流す間合い。
    @MainActor
    static func statusBarTickerTiming(in store: TuningStore) -> StatusBarTickerQueue<StatusBarTickerItem>.Timing {
        .init(
            duration: store.value(of: statusBarTickerDuration),
            minimumDuration: store.value(of: statusBarTickerMinimumDuration),
            shrink: store.value(of: statusBarTickerShrink),
            capacity: Int(store.value(of: statusBarTickerCapacity))
        )
    }

    /// ビューアの閉じる操作の判定。
    @MainActor
    public static func dragToDismiss(in store: TuningStore) -> DragToDismiss {
        DragToDismiss(
            distanceThreshold: store.value(of: mediaDismissDistance),
            velocityThreshold: store.value(of: mediaDismissVelocity),
            smallestScale: store.value(of: mediaDismissSmallestScale),
            fadeDistance: store.value(of: mediaDismissFadeDistance),
            restoreDuration: store.value(of: mediaDismissRestoreDuration)
        )
    }

    /// 光をHDRで描くときの倍率。にじみをSDRの白の何倍の明るさで描くかで、1ならSDRのまま描く。ライトでは1を超えると、照らされた背景を白より明るく描く。
    /// どこまで明るくなるかは、画面の明るさと周りの明るさで変わる。
    public static let reactionGlowHDRExposure = NumberTuning(
        id: "timeline.reactionGlowHDRExposure",
        title: "HDRの倍率（1でSDR）",
        range: 1...8,
        step: 0.5,
        defaultValue: 1.5
    )

    /// ライトモードでHDRで描くときの、照らす光の強さ。白い背景にこの強さで光を足す。1なら、光源のそばの白を最大で2倍の明るさにする。
    public static let reactionGlowLightIntensity = NumberTuning(
        id: "timeline.reactionGlowLightIntensity",
        title: "照らす光の強さ（ライト、HDR）",
        range: 0...4,
        step: 0.1,
        defaultValue: 1
    )

    /// ライトモードでHDRで描くときの、下の端のにじみの強さ。照らす光の強さの何倍にするか。
    public static let reactionGlowLightBloomIntensityRatio = NumberTuning(
        id: "timeline.reactionGlowLightBloomIntensityRatio",
        title: "にじみの強さ（照らす光の強さの何倍、ライト、HDR）",
        range: 0...4,
        step: 0.1,
        defaultValue: 2
    )

    /// ダークモードで、照らされた側をSDRの白の何倍の明るさで描くか。1ならSDRのまま描く。
    public static let reactionGlowDarkGlowHDRExposure = NumberTuning(
        id: "timeline.reactionGlowDarkGlowHDRExposure",
        title: "照らされた側のHDRの倍率（ダーク、1でSDR）",
        range: 1...8,
        step: 0.1,
        defaultValue: 1
    )

    /// 散らしたアイコンを、光源から遠いほど遅れて点け、早く消す強さ。0なら全部が一緒に点く。
    public static let reactionGlowIconRiseDelay = NumberTuning(
        id: "timeline.reactionGlowIconRiseDelay",
        title: "散らしたアイコンが下から順に点く遅れ",
        range: 0...8,
        step: 0.5,
        defaultValue: 3
    )

    /// ブーストとお気に入りの光の色を、真ん中でOKLabで混ぜる。オフなら光の強さ（線形）で混ぜる。
    public static let reactionGlowMixesInOKLab = ToggleTuning(
        id: "timeline.reactionGlowMixesInOKLab",
        title: "光の真ん中の色をOKLabで混ぜる（オフなら線形）",
        defaultValue: false
    )

    /// お気に入りやブーストをしたとき、取り消したときに、光を点けたり消したりする時間。
    public static let reactionGlowDuration = NumberTuning(
        id: "timeline.reactionGlowDuration",
        title: "光を点ける・消す時間（秒）",
        range: 0...1.5,
        step: 0.05,
        defaultValue: 0.35
    )

    public static let sections: [TuningSection] = [
        TuningSection(id: "timeline.scroll", title: "タイムライン：スクロール", items: [
            .number(scrollToTopDuration),
            .number(scrollToTopBounce),
            .number(scrollToStatusDuration),
            .number(scrollToStatusBounce),
        ]),
        TuningSection(id: "timeline.newArrivals", title: "タイムライン：新着", items: [
            .number(insertionInterval),
            .number(arrivalAvatarWait),
            .toggle(followsNewArrivalsAtTop),
            .number(insertionScrollDuration),
            .number(insertionScrollBounce),
            .number(newArrivalsButtonDuration),
        ]),
        TuningSection(id: "timeline.press", title: "タイムライン：押されている状態", items: [
            .number(rowHighlightBackgroundStrength),
            .number(rowHighlightContentStrength),
            .number(objectLongPressHapticIntensity),
        ]),
        TuningSection(id: "timeline.actionBar", title: "タイムライン：アクションバー", items: [
            .number(actionBarDrawerDuration),
            .toggle(actionBarDrawerHapticAtLanding),
            .choice(actionBarDrawerHapticStyle),
            .number(actionBarDrawerHapticIntensity),
            .number(actionBarLeadingHitReach),
        ]),
        TuningSection(id: "timeline.postChange", title: "タイムライン：投稿の中身の変化", items: [
            .number(longBodyExpandDuration),
            .number(linkCardTransitionDuration),
            .number(customEmojiArrivalDuration),
            .number(reactionTransitionDuration),
            .number(textEditNewCharacterFadeDelay),
            .number(textEditLeavingFadeFraction),
            .number(pollBarDuration),
            .number(pollModeChangeDuration),
        ]),
        TuningSection(id: translationSectionID, title: "タイムライン：自動翻訳の置き換え", items: [
            .number(translationWipeDuration),
            .number(translationFadeWidth),
            .number(translationWordDuration),
            .number(translationTransitionDuration),
            .number(translationApplyInterval),
        ]),
        TuningSection(id: "timeline.reactionGlow", title: "タイムライン：お気に入りとブーストの光", items: [
            .number(reactionGlowHDRExposure),
            .number(reactionGlowLightIntensity),
            .number(reactionGlowLightBloomIntensityRatio),
            .number(reactionGlowDarkGlowHDRExposure),
            .number(reactionGlowIconRiseDelay),
            .toggle(reactionGlowMixesInOKLab),
            .number(reactionGlowDuration),
        ]),
        TuningSection(id: "timeline.thumbnail", title: "タイムライン：サムネイル", items: [
            .number(mediaSymbolRatio),
            .number(mediaSymbolMinSize),
            .number(mediaSymbolMaxSize),
            .number(mediaThumbnailUpscaleTolerance),
        ]),
        TuningSection(id: "timeline.mediaStack", title: "タイムライン：本文の右の重ねた写真", items: [
            .number(mediaStackFrontRotation),
            .number(mediaStackBackRotation),
            .number(mediaStackBackOffsetX),
            .number(mediaStackBackOffsetY),
            .number(mediaStackThirdRotation),
            .number(mediaStackThirdOffsetX),
            .number(mediaStackThirdOffsetY),
            .number(mediaStackShadowOpacity),
            .number(mediaStackBetweenShadowOpacity),
            .number(mediaStackRotationVariation),
            .number(mediaStackOffsetVariation),
            .number(mediaStackStraightPeek),
            .number(mediaStackStraightShrink),
            .number(mediaStackStraightDimming),
        ]),
        TuningSection(id: "loading", title: "読み込みと再接続", items: [
            .number(fillPageLimit),
            .number(gapAutoLoadDistance),
            .number(pollingInterval),
            .number(shownFeedPollingInterval),
            .number(readPositionSaveDelay),
            .number(regeneratingRetryInterval),
            .number(outageNoticeDelay),
        ]),
        TuningSection(id: "imageRetry", title: "画像の再読み込み", items: [
            .number(imageRetryInitialDelay),
            .number(imageRetryMaxDelay),
            .number(imageRetryHiddenRecheck),
        ]),
        TuningSection(id: "accountSwitch", title: "アカウントの切り替え", items: [
            .number(accountSwitchDuration),
        ]),
        TuningSection(id: "thread", title: "スレッド", items: [
            .number(threadOpenDuration),
            .toggle(threadRaisesFocusedPost),
        ]),
        TuningSection(id: "profile", title: "プロフィール：読み込み", items: [
            .number(profileRevealDuration),
            .number(profileAvatarWait),
            .number(profileRelationshipActivityDelay),
        ]),
        TuningSection(id: "profile.banner", title: "プロフィール：ヘッダー画像", items: [
            .number(profileBannerReflectionBlur),
            .number(profileBannerReflectionDim),
            .number(profileBannerReflectionSeam),
        ]),
        TuningSection(id: "profile.note", title: "プロフィール：自己紹介", items: [
            .number(profileNoteFadeWidth),
            .number(profileNoteExpandDuration),
        ]),
        TuningSection(id: "profile.accent", title: "プロフィール：カードの色", items: [
            .number(profileAccentDarkLightness),
            .number(profileAccentDarkNeutralMaxLightness),
            .number(profileAccentFadeDuration),
            .toggle(profileAccentTintsText),
        ]),
        TuningSection(id: "editHistory", title: "編集履歴", items: [
            .number(editHistoryMinimumUnchangedRatio),
        ]),
        TuningSection(id: "compose", title: "投稿欄：形と高さ", items: [
            .number(composeRestingHeight),
            .number(composeMorphDuration),
            .number(composeTextSwapOutEnd),
            .number(composeTextSwapInEnd),
            .number(composeExpandDuration),
            .number(composeExpandedMinLines),
            .number(composeTextGrowDuration),
            .number(composeReplyLabelSwitchDuration),
        ]),
        TuningSection(id: "compose.stack", title: "投稿欄：カプセルの写真", items: [
            .number(composeStackStagger),
            .number(composeStackFrontRotation),
            .number(composeStackBackRotation),
            .number(composeStackBackOffsetX),
            .number(composeStackBackOffsetY),
            .number(composeStackThirdRotation),
            .number(composeStackThirdOffsetX),
            .number(composeStackThirdOffsetY),
            .toggle(composeStackScatter),
            .number(composeStackScatterRotation),
            .number(composeStackScatterOffset),
            .number(composeStackScatterMinVelocity),
            .number(composeStackScatterMaxVelocity),
            .number(composeStackShadowOpacity),
            .number(composeStackBetweenShadowOpacity),
        ]),
        TuningSection(id: "compose.poll", title: "投稿欄：投票", items: [
            .number(composePollOptionDuration),
            .number(composePollSettingDuration),
            .number(composePollFoldMinBodyLines),
            .number(composePollFoldDuration),
        ]),
        TuningSection(id: "compose.linkTitle", title: "投稿欄：リンクのタイトル", items: [
            .number(linkTitleMorphDuration),
            .number(linkTitleShimmerPeriod),
            .number(linkTitleShimmerFadeDuration),
        ]),
        TuningSection(id: "compose.extendedURL", title: "投稿欄：URLの後ろの文字", items: [
            .number(extendedURLHeadHold),
            .number(extendedURLPanDuration),
            .number(extendedURLJunctionHold),
            .number(extendedURLCutDuration),
            .number(extendedURLCutGap),
            .number(extendedURLCutHold),
            .number(extendedURLDropDuration),
            .number(extendedURLEndHold),
            .number(extendedURLFadeDuration),
        ]),
        TuningSection(id: "compose.picker", title: "投稿欄：メディアのシートと絵文字ピッカー", items: [
            .toggle(composePickerMatchesKeyboard),
            .number(composePickerHeight),
            .toggle(composeEmojiPaletteHardEdgeEffect),
            .number(composeEmojiPaletteHapticIntensity),
            .number(composeEmojiPaletteBarHeight),
            .number(composeEmojiPaletteCellSize),
            .number(composeEmojiPalettePreviewHeight),
            .number(composeEmojiPaletteMaxSpan),
            .number(composeEmojiPaletteMinimumHeightFraction),
            .number(composeEmojiPaletteRecentLimit),
            .number(composeEmojiPaletteThumbnailHeight),
        ]),
        TuningSection(id: "symbolPicker", title: "アイコンのピッカー", items: [
            .number(symbolPickerRecentLimit),
        ]),
        TuningSection(id: "compose.completion", title: "投稿欄：補完", items: [
            .number(completionDebounce),
            .number(completionLimit),
            .number(completionMinimumQuery),
            .number(completionEmojiMinimumQuery),
            .number(completionFadeDuration),
            .number(completionResizeDuration),
        ]),
        TuningSection(id: "compose.media", title: "投稿欄：送信前に縮小", items: [
            .number(mediaImageQuality),
            .number(mediaVideoBitRate),
            .number(mediaVideoMinimumBitRate),
            .number(mediaSizeLimitMargin),
            .number(mediaExportProgressShare),
        ]),
        TuningSection(id: "media.transition", title: "ビューア：開閉の動き", items: [
            .number(mediaOpenDuration),
            .number(mediaPaperBorderPortion),
            .number(mediaDynamicRangeUnderFadePortion),
            .number(mediaCloseDuration),
            .number(mediaDragCloseBounce),
            .number(mediaInterruptedOpenFadeDuration),
        ]),
        TuningSection(id: "media.bars", title: "ビューア：バーとの重なり", items: [
            .toggle(mediaCloseDrawsUnderBars),
            .number(mediaOpenHandoffEnd),
            .number(mediaOpenBarOverlapFadeStart),
            .number(mediaCloseHandoffStart),
            .number(mediaCloseBarOverlapFadeEnd),
        ]),
        TuningSection(id: "media.dismiss", title: "ビューア：閉じる操作", items: [
            .number(mediaDismissDistance),
            .number(mediaDismissVelocity),
            .number(mediaDismissSmallestScale),
            .number(mediaDismissFadeDistance),
            .number(mediaDismissRestoreDuration),
        ]),
        TuningSection(id: "media.zoom", title: "ビューア：拡大", items: [
            .number(mediaDoubleTapZoomDuration),
        ]),
        TuningSection(id: "media.loading", title: "ビューア：画像が届いたとき", items: [
            .number(mediaNaturalSizeDuration),
            .number(mediaPlaceholderFadeDuration),
        ]),
        TuningSection(id: "media.video", title: "ビューア：動画", items: [
            .number(mediaVideoControlsHideDelay),
            .number(mediaVideoSkipEffectDuration),
            .number(mediaVideoLoadingIndicatorDelay),
        ]),
        TuningSection(id: "media.description", title: "ビューア：代替テキスト", items: [
            .number(mediaDescriptionRemainingThreshold),
            .number(mediaDescriptionMaxLines),
            .number(mediaDescriptionEditorFadeDuration),
        ]),
        TuningSection(id: "media.crop", title: "ビューア：トリミング", items: [
            .number(mediaCropRecenterDelay),
            .number(mediaCropRecenterDuration),
            .number(mediaCropRotateDuration),
        ]),
        TuningSection(id: "media.menu", title: "ビューア：メニュー", items: [
            .number(mediaSavedChipDuration),
        ]),
        TuningSection(id: "browser.sheet", title: "アプリ内のSafari：シート", items: [
            .number(inAppBrowserSafariTopInset),
            .number(inAppBrowserSheetMaximumWidth),
            .number(inAppBrowserSheetDimAlpha),
            .number(inAppBrowserDockCornerRadius),
            .number(inAppBrowserDockDuration),
            .toggle(inAppBrowserGrowsFromCollapsed),
        ]),
        TuningSection(id: "browser.drag", title: "アプリ内のSafari：ドラッグ", items: [
            .number(inAppBrowserHandleHeight),
            .number(inAppBrowserBarGrabHeight),
            .number(inAppBrowserBarGrabInset),
            .toggle(inAppBrowserShowsBarGrabArea),
            .number(inAppBrowserSnapDwell),
            .number(inAppBrowserSnapTolerance),
            .number(inAppBrowserSafariResizeDelay),
        ]),
        TuningSection(id: "browser.collapsed", title: "アプリ内のSafari：伏せたとき", items: [
            .number(inAppBrowserCollapsedHeight),
            .number(inAppBrowserCollapsedHomeIndicatorSpace),
            .number(inAppBrowserDockContentOverhang),
        ]),
        TuningSection(id: "notice", title: "アプリ内通知", items: [
            .number(noticeAnimationDuration),
            .number(noticeFailureChipDuration),
            .number(profileLookupChipDelay),
            .number(crashQuarantineChipDelay),
            .number(crashQuarantineChipDuration),
            .number(noticeDismissDistance),
            .number(noticeDismissVelocity),
        ]),
        TuningSection(id: "statusBarTicker", title: "ステータスバーの通知", items: [
            .number(statusBarTickerDuration),
            .number(statusBarTickerMinimumDuration),
            .number(statusBarTickerShrink),
            .number(statusBarTickerCapacity),
            .number(statusBarTickerAnimationDuration),
            .toggle(statusBarTickerBadgesSymbol),
            .number(statusBarTickerFadeWidth),
        ]),
        TuningSection(id: "batch", title: "まとめて行う操作", items: [
            .number(batchReblogInterval),
        ]),
        TuningSection(id: "settings", title: "設定画面", items: [
            .number(menuLayoutIndentDuration),
            .number(appearancePreviewAnimatedAvatarFadeDuration),
            .number(appearancePreviewMinimumZoom),
            .number(appearancePreviewMaximumZoom),
            .number(appearancePreviewDoubleTapZoom),
            .number(appearancePreviewMinimumHeight),
            .number(appearancePreviewListMinimumHeight),
            .number(appearancePreviewFineGridThreshold),
            .number(appearancePreviewFitDelay),
            .choice(layoutItemPaneStyle),
            .number(scrubPointsPerStep),
            .number(scrubStartDistance),
            .number(scrubMaximumAngle),
        ]),
    ]
}
