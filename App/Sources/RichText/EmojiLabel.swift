import CoreText
import SciaCore
import TextKit2Label
import UIKit

/// RichTextRendererで描いた文字列を表示するラベルの基底クラス。文字の中のアニメーションするカスタム絵文字を動かす。
/// 絵文字の位置は、`TextKitLabel`がUILabelと同じ位置に配置したTextKit 2のレイアウトから求める。
/// TextKit 2の行の位置は、UILabelの描画位置と一致することを確認している。
/// ラベルは文字の高さに合わせて置くため、UILabelが余った高さで文字を縦に中央へ寄せる分はずれとして扱わない。
///
/// 動かすのは、ラベルの中に収まっている絵文字だけにする。切られて見えない行にある絵文字と、行末で切られてはみ出す絵文字、薄くしている範囲（`obscuredTextRect`）の絵文字は、文字の中の静止画のまま描く。
/// 「…」で切るラベルが実際に切られているときは、最後の行のうち、「…」に置き換わるかもしれない絵文字も静止画にする。UILabelが末尾を「…」に置き換えた位置は、
/// TextKit 2のレイアウトからは分からず、アニメーションレイヤーだけが「…」の上に残るおそれがあるため。UILabelは折り返したあとで最後の行の末尾だけを置き換えるので、
/// 末尾で切るときは、絵文字の右端に「…」の幅を足しても行に収まる絵文字は、配置された位置のまま残る。それより行末に近い絵文字だけを止める。
/// 先頭や中ほどで切るとき、右から左に書く文字を含む段落、左寄せでないときは、置き換えで行の中の位置が動くので、最後の行の絵文字をすべて止める。
class EmojiLabel: TextKitLabel {
    /// アニメーションするカスタム絵文字を動かすときに、アニメーション版を読み込むストア。nilなら、絵文字は静止画のまま描く。
    var emojiImages: EmojiImageStore<UIImage>? {
        didSet {
            guard emojiImages !== oldValue else { return }
            animatedEmojis?.removeLayers()
            animatedEmojis = emojiImages.map { store in
                AnimatedEmojiOverlay(store: store) { [weak self] in self?.animatedEmojisDidChange() }
            }
            if animatedEmojis == nil, showsReplacedText {
                setDisplayedText(sourceText)
                invalidateTextLayout()
                showsReplacedText = false
            }
            applyAnimatedEmojis()
        }
    }

    /// ウィンドウに開いたアカウントの設定。ラベルは投稿の本文などの中で親から何階層も経て作られるので、ウィンドウから参照する。
    var settings: AppSettings { traitCollection.appSettings }
    /// リンクのタップで、タップと長押しの設定によらず、いつも開く。メニューも出さない。「外観」の「投稿」のプレビューで使う。
    var opensLinksOnTapOnly = false
    /// リンクがタップされたときと、メンションのメニューでプロフィールを、ハッシュタグのメニューでタイムラインを選んだときに、その行き先を渡して呼ぶ。
    var onTapLink: ((RichText.LinkDestination) -> Void)?
    /// ハッシュタグのメニューの「ユーザーの投稿」で開くユーザー。投稿の本文なら投稿した人、プロフィールならその人。nilなら項目を出さない。
    var hashtagAccount: Account?
    /// 表示範囲。ラベルの座標系で指定する。レイアウトでコンテナの境界からはみ出して切るかぼかした先のリンクを、ヒット領域から外す。nilなら制限しない。
    var visibleBounds: CGRect?
    /// リンクの外の文字へのタッチも受ける。ラベルに付けたタップのジェスチャーで、文字全体のタッチを受けるときに有効にする（通知の見出しなど）。
    var receivesTouchesOutsideLinks = false
    /// リンクの上のタッチだけを受ける、ラベルと同じ大きさの透明なビュー。`enableLinks()`で置く。
    /// MacのDesigned for iPadでは、アクティブでないウィンドウへの最初のクリックを、クリックした場所のビューが`UIControl`のときだけアプリに渡し、
    /// それ以外はウィンドウを前に出すだけで捨てる。ラベルにタップのジェスチャーを付けるだけだと、リンクをクリックしてもまずウィンドウが前に出るだけになるため、
    /// リンクの上でクリックしたビューが`UIControl`になるようにする。
    private var linkHitArea: LinkHitArea?

    /// 文字の中のリンクを有効にする。
    final func enableLinks() {
        guard linkHitArea == nil else { return }
        isUserInteractionEnabled = true
        let hitArea = LinkHitArea(label: self)
        hitArea.frame = bounds
        hitArea.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(hitArea)
        linkHitArea = hitArea
    }

    /// リンクを有効にしたラベルは、リンクの外ではヒット対象にならず、タッチは後ろのビューに渡る。リンクの上では、重ねた`linkHitArea`がヒット対象になる。
    /// ラベル自身がヒット対象になると、Xの投稿のカードのようにボタンの中に置いたとき、リンクの外をタップしてもボタンが反応しない。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        guard linkHitArea != nil else { return view }
        return view === self && !receivesTouchesOutsideLinks ? nil : view
    }

    final func openLink(_ destination: RichText.LinkDestination) {
        onTapLink?(destination)
    }

    /// 呼び出し側が前回渡したものと中身が同じなら、入れ替えない。行を組み直すたびに文字列は作り直されるが、
    /// 入れ替えるとUILabelがベースラインや大きさを再計測し、長い本文では組み直しの大半をそこに使うため。
    override var attributedText: NSAttributedString? {
        get { super.attributedText }
        set {
            let isEdit = expectsTextEdit
            expectsTextEdit = false
            if let assignedText, Self.hasSameContent(assignedText, newValue) {
                // 入れ替えていれば、そこで読めなかったアニメーション版を再読み込みしていた。入れ替えなくても再読み込みする。
                animatedEmojis?.reloadMissingAnimations()
                return
            }
            // UILabelは受け取った文字列をコピーして持ち、絵文字の画像も同じものではなくなるため、呼び出し側が渡したもの同士で比べる。
            let filled = Self.filledEmojiIndices(from: assignedText, to: newValue)
            if !filled.isEmpty {
                prepareEmojiArrival(filling: filled)
            } else if isEdit, let newValue, prepareEditArrival(to: newValue) {
                // 編集の前後で変わらない文字を、前の位置から動かす。
            } else if assignedText?.string != newValue?.string {
                // 絵文字を入れている途中に、使い回された行で別の文字列に替わったら、前の文字列のスナップショットを重ねない。
                cancelEmojiArrival()
            }
            truncationCache = nil
            super.attributedText = newValue
            sourceText = attributedText
            hasCustomEmoji = sourceText.map(Self.containsCustomEmoji) ?? false
            showsReplacedText = false
            stillEmojiIndices = []
            applyAnimatedEmojis()
        }
    }

    /// 2つの文字列の、描いたときの中身が同じか。文字と属性を比べ、カスタム絵文字の添付は、画像が同じものかと大きさで比べる。
    /// 添付は再描画するたびに新しく作られ、`NSTextAttachment`同士は同一インスタンスでないと等しくならないため。
    static func hasSameContent(_ old: NSAttributedString?, _ new: NSAttributedString?) -> Bool {
        guard let old, let new else { return old == nil && new == nil }
        guard old !== new else { return true }
        guard old.length == new.length, old.string == new.string else { return false }
        var isSame = true
        old.enumerateAttributes(in: NSRange(location: 0, length: old.length)) { attributes, range, stop in
            var newRange = NSRange()
            let newAttributes = new.attributes(at: range.location, longestEffectiveRange: &newRange, in: range)
            guard newRange == range, attributes.count == newAttributes.count, attributes.allSatisfy({ key, value in
                newAttributes[key].map { Self.isSameAttribute(value, $0) } ?? false
            }) else {
                isSame = false
                stop.pointee = true
                return
            }
        }
        return isSame
    }

    private static func isSameAttribute(_ old: Any, _ new: Any) -> Bool {
        if let old = old as? NSTextAttachment, let new = new as? NSTextAttachment {
            return old === new || (old.image === new.image && old.bounds == new.bounds)
        }
        return (old as AnyObject).isEqual(new as AnyObject)
    }

    override var text: String? {
        didSet {
            cancelEmojiArrival()
            truncationCache = nil
            sourceText = nil
            hasCustomEmoji = false
            showsReplacedText = false
            stillEmojiIndices = []
            applyAnimatedEmojis()
        }
    }

    override var numberOfLines: Int {
        didSet { truncationCache = nil }
    }

    override var lineBreakMode: NSLineBreakMode {
        didSet { truncationCache = nil }
    }

    /// カスタム絵文字の画像が届いて、空けていた場所に入るときのアニメーション時間。0なら即座に切り替える。
    var emojiArrivalDuration: () -> TimeInterval = { AppDependencies.tuning.value(of: TuningCatalog.customEmojiArrivalDuration) }

    /// 同じ文字列のまま、読み込み中で空けていたカスタム絵文字の場所に画像が入った位置。入っていなければ空。
    static func filledEmojiIndices(from old: NSAttributedString?, to new: NSAttributedString?) -> Set<Int> {
        guard let old, let new, old.length == new.length, old.string == new.string else { return [] }
        var filled: Set<Int> = []
        old.enumerateAttribute(.attachment, in: NSRange(location: 0, length: old.length)) { value, range, _ in
            guard (value as? NSTextAttachment)?.image === RichTextRenderer.emojiPlaceholder,
                  let image = (new.attribute(.attachment, at: range.location, effectiveRange: nil) as? NSTextAttachment)?.image,
                  image !== RichTextRenderer.emojiPlaceholder
            else { return }
            filled.insert(range.location)
        }
        return filled
    }

    /// 絵文字の画像が入るときのトランジション。文字列を入れ替える前に変更前のレイアウトを計測しておき、レイアウト後の`layoutSubviews`で動かし始める。
    private(set) var emojiArrival: EmojiArrivalTransition?
    /// 変更前のレイアウトを計測済みで、まだアニメーションを開始していない。
    private var pendingEmojiArrival = false

    /// 文字列を入れ替える前に、動き始めるときの文字の見え方を測る。動いている途中なら、いま見えている位置と不透明度から動かし直す。
    private func prepareEmojiArrival(filling filled: Set<Int>) {
        cancelTextReplacement()
        let running = emojiArrival?.isRunning == true ? emojiArrival : nil
        let duration = emojiArrivalDuration()
        guard duration > 0, window != nil, bounds.width > 0, let shown = attributedText else {
            cancelEmojiArrival()
            return
        }
        // 視差効果を減らす設定では、文字を動かさず、前の描画から薄くして入れ替える。
        guard !UIAccessibility.isReduceMotionEnabled else {
            cancelEmojiArrival()
            let transition = CATransition()
            transition.type = .fade
            transition.duration = duration
            layer.add(transition, forKey: kCATransition)
            return
        }
        let start = running?.currentPlacements(filling: filled) ?? EmojiArrivalTransition.placements(of: shown, in: self, filling: filled)
        let startBars = running?.currentBars() ?? quoteBarFrames()
        // 前回のアニメーションレイヤーは、次のアニメーションを始めるまで残す。同じ再描画の中で入れ替わるので、その間のフレームは描かれない。
        let previous = emojiArrival
        emojiArrival = EmojiArrivalTransition(label: self, start: start, startBars: startBars, duration: duration)
        previous?.finish()
        pendingEmojiArrival = true
        setNeedsLayout()
    }

    /// 同じ投稿の本文が編集されたときのアニメーション時間。行の高さが変わる分を、タイムラインが下の行ごと動かす時間と同じにする。0なら即座に切り替える。
    var textEditDuration: () -> TimeInterval = { AppDependencies.tuning.value(of: TuningCatalog.linkCardTransitionDuration) }
    /// 次に入れる文字列は、同じ投稿の本文を編集したもの。
    private var expectsTextEdit = false

    /// 幅が変わる前の文字の配置。次にレイアウトしたときに幅が変わっていて、文字列も同じなら、編集で折り返しが変わるときと同じトランジションで、文字を前の位置から新しい折り返しの位置へ動かす。
    private var reflowStart: (width: CGFloat, text: String, placements: [Int: EmojiArrivalTransition.Placement], bars: [CGRect])?

    /// 行のレイアウトが変わる前に呼ぶ。幅が変わって折り返し直したときに、文字の配置をアニメーションなしで切り替えず、前の位置から動かす。
    func prepareReflow() {
        guard window != nil, bounds.width > 0, !isHidden, let shown = attributedText, shown.length > 0, textEditDuration() > 0, !UIAccessibility.isReduceMotionEnabled else { return }
        let running = emojiArrival?.isRunning == true ? emojiArrival : nil
        let placements = running?.currentPlacements(filling: []) ?? EmojiArrivalTransition.placements(of: shown, in: self, filling: [])
        reflowStart = (bounds.width, shown.string, placements, running?.currentBars() ?? quoteBarFrames())
    }

    private func startReflowIfNeeded() {
        guard let start = reflowStart else { return }
        reflowStart = nil
        guard abs(bounds.width - start.width) > 0.5, let attributedText, attributedText.string == start.text, !pendingEmojiArrival else { return }
        cancelTextReplacement()
        let previous = emojiArrival
        emojiArrival = makeEditTransition(start: start.placements, startBars: start.bars, leaving: nil)
        previous?.finish()
        emojiArrival?.start(newText: attributedText)
    }

    /// 本文が編集されたときと、幅が変わって折り返し直したときのトランジション。どちらも同じアニメーションにする。
    private func makeEditTransition(start: [Int: EmojiArrivalTransition.Placement], startBars: [CGRect], leaving: EmojiArrivalTransition.Leaving?) -> EmojiArrivalTransition {
        EmojiArrivalTransition(
            label: self,
            start: start,
            startBars: startBars,
            duration: textEditDuration(),
            fadesInNewCharacters: true,
            newCharacterFadeDelay: AppDependencies.tuning.value(of: TuningCatalog.textEditNewCharacterFadeDelay),
            leaving: leaving,
            leavingFadeFraction: AppDependencies.tuning.value(of: TuningCatalog.textEditLeavingFadeFraction)
        )
    }

    /// 同じ投稿の本文が、編集で別の文字列に替わる前に呼ぶ。次に入れる文字列で、前と変わらない先頭と末尾の文字と、そのあいだの変わらない行（カスタム絵文字のある行を除く）を、前の位置から新しい位置へ動かし、新しく入った文字を透明から不透明にする。
    /// なくなった文字は、前の位置で薄くして消す。
    func prepareTextEdit() {
        expectsTextEdit = true
    }

    /// 編集前の配置を計測し、変わらない文字を新しい文字列の位置に対応付けて、アニメーションの準備をする。動かさないときはfalse。
    private func prepareEditArrival(to new: NSAttributedString) -> Bool {
        let duration = textEditDuration()
        guard duration > 0, window != nil, bounds.width > 0, !UIAccessibility.isReduceMotionEnabled, let shown = attributedText, shown.string != new.string else { return false }
        cancelTextReplacement()
        let running = emojiArrival?.isRunning == true ? emojiArrival : nil
        let before = running?.currentPlacements(filling: []) ?? EmojiArrivalTransition.placements(of: shown, in: self, filling: [])
        let start = Self.remappingUnchanged(before, from: shown.string, to: new.string)
        let startBars = running?.currentBars() ?? quoteBarFrames()
        // なくなった文字は、前の描画のスナップショットから切り出して薄くする。前の位置を新しい位置に対応付けられなかった文字が、なくなった文字になる。
        let kept = Set(Self.remappingUnchanged(Dictionary(uniqueKeysWithValues: before.keys.map { ($0, $0) }), from: shown.string, to: new.string).values)
        let leavingFrames = before.filter { !kept.contains($0.key) }.map(\.value.frame)
        // 文字が動いている途中なら、フレームは動いている途中の位置なので、スナップショットも、いま見えている描画から取る。レイアウト後の描画から取ると、フレームとスナップショットがずれて、別の文字を切り出す。
        let image = leavingFrames.isEmpty ? nil : running == nil ? TextReplacementTransition.render(self) : TextReplacementTransition.shownImage(of: self)
        let leaving = image.map { EmojiArrivalTransition.Leaving(image: $0, size: bounds.size, frames: leavingFrames) }
        let previous = emojiArrival
        emojiArrival = makeEditTransition(start: start, startBars: startBars, leaving: leaving)
        previous?.finish()
        pendingEmojiArrival = true
        setNeedsLayout()
        return true
    }

    /// 文字の先頭の位置（UTF-16）をキーにした値を、編集のあとの文字列の位置に対応付ける。前後で変わらない先頭と末尾の文字と、そのあいだで変わらない行を残し、ほかの文字は除く。
    /// 先頭と末尾の変わらない範囲は、編集の前の文字列の、文字（書記素クラスタ）の切れ目に合わせる。
    static func remappingUnchanged<Value>(_ values: [Int: Value], from old: String, to new: String) -> [Int: Value] {
        let old = old as NSString
        let new = new as NSString
        let limit = min(old.length, new.length)
        var prefix = 0
        while prefix < limit, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        if prefix < old.length {
            prefix = old.rangeOfComposedCharacterSequence(at: prefix).location
        }
        var suffix = 0
        while suffix < limit - prefix, old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        var suffixStart = old.length - suffix
        if suffixStart < old.length {
            let cluster = old.rangeOfComposedCharacterSequence(at: suffixStart)
            if cluster.location < suffixStart { suffixStart = cluster.location + cluster.length }
        }
        let delta = new.length - old.length
        let lines = unchangedLines(
            from: old.substring(with: NSRange(location: prefix, length: suffixStart - prefix)),
            to: new.substring(with: NSRange(location: prefix, length: suffixStart + delta - prefix))
        )
        return values.reduce(into: [:]) { result, entry in
            if entry.key < prefix {
                result[entry.key] = entry.value
            } else if entry.key >= suffixStart {
                result[entry.key + delta] = entry.value
            } else if let line = lines.first(where: { NSLocationInRange(entry.key - prefix, $0.range) }) {
                result[entry.key + line.shift] = entry.value
            }
        }
    }

    /// 編集の前後で変わらない行の、前の文字列での範囲と、あとの文字列の位置までのずれ。空の行は数えない。
    /// 行は、UTF-16の並びで比べる。`String`で比べると、正規化すると同じになる行が、長さが違うのに同じとされ、位置がずれる。
    /// カスタム絵文字のある行は、変わらない行に数えない。どの絵文字も同じ文字（U+FFFC）で入っていて、別の絵文字に替わっても文字列では見分けられないため。
    private static func unchangedLines(from old: String, to new: String) -> [(range: NSRange, shift: Int)] {
        let oldLines = lineContents(of: old as NSString)
        let newLines = lineContents(of: new as NSString)
        guard !oldLines.isEmpty, !newLines.isEmpty else { return [] }
        let difference = newLines.map(\.units).difference(from: oldLines.map(\.units))
        var removed: Set<Int> = []
        var inserted: Set<Int> = []
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let keptOld = oldLines.indices.filter { !removed.contains($0) }
        let keptNew = newLines.indices.filter { !inserted.contains($0) }
        return zip(keptOld, keptNew).map { (oldLines[$0].range, newLines[$1].range.location - oldLines[$0].range.location) }
    }

    /// 行ごとの、改行を除いたUTF-16の並びと範囲。空の行と、カスタム絵文字のある行は除く。
    private static func lineContents(of text: NSString) -> [(units: [UInt16], range: NSRange)] {
        var lines: [(units: [UInt16], range: NSRange)] = []
        var location = 0
        while location < text.length {
            var start = 0
            var end = 0
            var contentsEnd = 0
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            let range = NSRange(location: location, length: contentsEnd - location)
            let units = Array(text.substring(with: range).utf16)
            if !units.isEmpty, !units.contains(0xFFFC) { lines.append((units, range)) }
            location = max(end, location + 1)
        }
        return lines
    }

    private func cancelEmojiArrival() {
        pendingEmojiArrival = false
        emojiArrival?.finish()
        emojiArrival = nil
    }

    /// 本文を別の文章へ置き換えるトランジション。文字列を入れ替える前に前の描画を残し、レイアウト後の`layoutSubviews`で動かし始める。
    private(set) var textReplacement: TextReplacementTransition?
    private var pendingTextReplacement = false
    /// 訳文との入れ替えの準備を終え、まだ動かし始めていない。
    var isPreparingTextReplacement: Bool { pendingTextReplacement }

    /// 文字列を入れ替える前に呼ぶ。`shiftDuration`は、まだ順番が来ていない段落を新しい位置へ動かす時間。
    func prepareTextReplacement(duration: TimeInterval, shiftDuration: TimeInterval, wordDuration: TimeInterval, fadeWidth: Double) {
        // 動いている途中なら、まだ出ていない語が一度に見えないよう、今見えている描画から始める。
        let currentImage = textReplacement?.currentImage()
        cancelTextReplacement()
        guard duration > 0, window != nil, bounds.width > 0, !UIAccessibility.isReduceMotionEnabled, let shown = attributedText else { return }
        textReplacement = TextReplacementTransition(label: self, text: shown, currentImage: currentImage, duration: duration, shiftDuration: shiftDuration, wordDuration: wordDuration, fadeWidth: fadeWidth)
        pendingTextReplacement = textReplacement != nil
        setNeedsLayout()
    }

    func cancelTextReplacement() {
        pendingTextReplacement = false
        textReplacement?.finish()
        textReplacement = nil
    }

    /// 呼び出し側が渡した文字列。アニメーションする絵文字を透明な画像に差し替える前のもの。
    private var sourceText: NSAttributedString?

    /// 呼び出し側が渡した文字列。描いている`attributedText`は、アニメーションする絵文字を透明な画像に差し替えたものなので、
    /// 色や下線を変えて書き戻すときはこちらを読む。差し替えたものを書き戻すと、動かすのをやめたときに静止画に戻せなくなる。
    var originalAttributedText: NSAttributedString? {
        sourceText ?? attributedText
    }
    /// `sourceText`にカスタム絵文字がある。なければ、再レイアウトせずに済ませる。
    private var hasCustomEmoji = false
    /// 描いているのが、絵文字を差し替えた文字列。
    private var showsReplacedText = false
    /// ウィンドウにない間に、アニメーション版が届いたか再読み込みできるようになった。ウィンドウに入ったら差し替え直す。
    private var needsAnimatedEmojiUpdate = false
    /// 動かさず、文字の中の静止画のまま描く絵文字の位置。レイアウトしてみるまで分からないため、`layoutSubviews`で決める。
    private var stillEmojiIndices: Set<Int> = []
    private var animatedEmojis: AnimatedEmojiOverlay?
    /// 「…」で切られているかを、調べたときの幅とともに持つ。
    private var truncationCache: (width: CGFloat, isTruncated: Bool)?
    /// 描いた文字を薄くしたり消したりしている範囲。ラベルの座標系。ここにかかる絵文字は、アニメーションレイヤーを重ねず、文字の中の静止画のまま描く。
    /// レイヤーは文字と一緒に薄くならないため。`layoutSubviews`より前に決める。
    var obscuredTextRect: CGRect? {
        didSet {
            guard obscuredTextRect != oldValue else { return }
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutAnimatedEmojis()
        startReflowIfNeeded()
        if pendingTextReplacement, let attributedText {
            pendingTextReplacement = false
            textReplacement?.start(newText: attributedText)
        } else if textReplacement?.isRunning == true {
            textReplacement?.hideLabelLayers()
        }
        if pendingEmojiArrival, let attributedText {
            pendingEmojiArrival = false
            emojiArrival?.start(newText: attributedText)
        } else if emojiArrival?.isRunning == true {
            emojiArrival?.hideLabelLayers()
        }
    }

    /// 呼び出し側が渡した文字列から、アニメーション版が届いている絵文字を透明な画像に差し替えて再描画する。
    /// 差し替えた画像は元と同じ大きさなので、ラベルの大きさは変わらない。
    /// ウィンドウにない間（ほかのタブ、モーダルビューの下）は、ウィンドウに入るまで待つ。
    /// ストアは、読めなかったアニメーション版を再読み込みできるようになったときにも通知し、再要求したラベルの分を読みに行くため（docs/network.md）。
    /// 隠したビュー（折りたたんだ注意書きの下、使い回しを待つセル）は待たない。隠すのを解くときに通知がないため、待つと、
    /// 読み終えたアニメーション版も、次に文字列が替わるまで動かない。これらは、隠れたまま再読み込みの通知を受けると読みに行く。
    private func animatedEmojisDidChange() {
        guard window != nil else {
            needsAnimatedEmojiUpdate = true
            return
        }
        applyAnimatedEmojis()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if needsAnimatedEmojiUpdate, window != nil {
            applyAnimatedEmojis()
        }
    }

    private func applyAnimatedEmojis() {
        needsAnimatedEmojiUpdate = false
        guard let animatedEmojis else { return }
        let shown = animatedEmojis.prepare(sourceText, keepingStill: stillEmojiIndices, displayScale: traitCollection.displayScale)
        let replaces = shown !== sourceText
        // 差し替えないときは、呼び出し側が渡した文字列をすでに描いている。前に差し替えていたら、元に戻す。
        if replaces || showsReplacedText {
            setDisplayedText(shown)
            invalidateTextLayout()
        }
        showsReplacedText = replaces
        setNeedsLayout()
    }

    /// アニメーションする絵文字のレイヤーを、文字の中の絵文字の位置に合わせる。
    private func layoutAnimatedEmojis() {
        guard let animatedEmojis else { return }
        guard let attributedText, hasCustomEmoji, bounds.width > 0 else {
            animatedEmojis.layout(in: layer, frames: [])
            return
        }
        let layout = textLayout(of: attributedText)
        // 差し替える前の文字列のすべての絵文字で決めるので、決めた結果で差し替え直しても変わらず、行き来しない。
        let stillIndices = stillEmojiIndices(in: layout)
        if stillIndices != stillEmojiIndices {
            stillEmojiIndices = stillIndices
            applyAnimatedEmojis()
            return
        }
        animatedEmojis.layout(in: layer, frames: animatedEmojis.entries.map { attachmentFrame(at: $0.index, in: layout) })
    }

    private static func containsCustomEmoji(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.customEmoji, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if value != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// 動かさない絵文字の位置。ラベルに収まらない絵文字と、「…」で切られているときに、最後の行で「…」に置き換わるかもしれない絵文字。
    private func stillEmojiIndices(in layout: TextLayout) -> Set<Int> {
        guard let sourceText else { return [] }
        let visible = bounds.insetBy(dx: -1, dy: -1)
        var indices: Set<Int> = []
        // 最大文字数で切って薄くする範囲にかかる絵文字も、レイヤーは文字と一緒に薄くならないので、静止画のまま描く。
        let fades = characterLimitFades(in: layout).map(\.rect)
        sourceText.enumerateAttribute(.customEmoji, in: NSRange(location: 0, length: sourceText.length)) { value, range, _ in
            guard value != nil else { return }
            for index in range.location..<NSMaxRange(range) {
                guard let frame = attachmentFrame(at: index, in: layout), visible.contains(frame), !(obscuredTextRect?.intersects(frame) ?? false), !fades.contains(where: { $0.intersects(frame) }) else {
                    indices.insert(index)
                    continue
                }
                if mayBeReplacedByEllipsis(frame, at: index, in: layout) {
                    indices.insert(index)
                }
            }
        }
        return indices
    }

    /// `index`の文字（配置フレームは`frame`）が、UILabelが末尾を「…」に置き換えた部分に入るかもしれないか。
    /// 「…」で切られていないときと、見える最後の行より上の文字はfalse。置き換えた部分の文字は描かれないので、アニメーションレイヤーを重ねない。
    /// 再レイアウトでも最後の行を「…」で切るので、置き換わった文字はふつう配置から外れるが、絵文字のレイヤーが「…」の上に残ると目立つため、位置の分からない行はまとめて止める。
    /// リンクの当たり判定には使わない。位置の分からない行で、見えているリンクまで選択できなくなるため。
    private func mayBeReplacedByEllipsis(_ frame: CGRect, at index: Int, in layout: TextLayout) -> Bool {
        guard let attributedText, isTruncatedWithEllipsis(), let lastLineMinY = lastVisibleLineMinY(in: layout), frame.midY >= lastLineMinY else { return false }
        return !staysBeforeEllipsis(frame, at: index, in: attributedText)
    }

    /// 最後の行の`index`の文字が、末尾を「…」に置き換えても、並べた位置のまま残るか。
    /// 末尾で切る左寄せの左から右へ書く行で、文字の右端に「…」の幅を足しても行に収まるとき。
    private func staysBeforeEllipsis(_ frame: CGRect, at index: Int, in text: NSAttributedString) -> Bool {
        guard effectiveUserInterfaceLayoutDirection == .leftToRight, !Self.containsRightToLeft(paragraphAt: index, in: text) else { return false }
        let style = text.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
        let mode = style?.lineBreakMode ?? lineBreakMode
        let alignment = style?.alignment ?? textAlignment
        guard mode == .byTruncatingTail, alignment == .left || alignment == .natural else { return false }
        return frame.maxX + ellipsisWidth(in: text) <= bounds.width
    }

    /// `index`を含む段落に、右から左へ書く文字があるか。画面が左から右でも、アラビア語やヘブライ語の段落は右から左に並び、「…」は左の端に入る。
    private static func containsRightToLeft(paragraphAt index: Int, in text: NSAttributedString) -> Bool {
        let range = (text.string as NSString).paragraphRange(for: NSRange(location: index, length: 0))
        let line = CTLineCreateWithAttributedString(text.attributedSubstring(from: range))
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        return runs.contains { CTRunGetStatus($0).contains(.rightToLeft) }
    }

    /// 「…」の幅。UILabelは「…」を、置き換えた位置のフォントサイズで描くが、その位置は分からないので、文字列の中でいちばん大きいフォントで測る。
    private func ellipsisWidth(in text: NSAttributedString) -> CGFloat {
        var fonts = [font].compactMap { $0 }
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let font = value as? UIFont { fonts.append(font) }
        }
        return fonts.map { ("…" as NSString).size(withAttributes: [.font: $0]).width }.max() ?? 0
    }

    /// 行数を限っていて、文字列がその行数に収まらず、末尾を「…」で切っているか。
    private func isTruncatedWithEllipsis() -> Bool {
        guard numberOfLines > 0, let sourceText, usesEllipsis(sourceText) else { return false }
        if let truncationCache, truncationCache.width == bounds.width {
            return truncationCache.isTruncated
        }
        let isTruncated = lineCount(of: sourceText) > numberOfLines
        truncationCache = (bounds.width, isTruncated)
        return isTruncated
    }

    /// ラベルか文字列の段落が、はみ出す分を「…」で切る。
    private func usesEllipsis(_ text: NSAttributedString) -> Bool {
        if TextKitLabelLayout.truncatingModes.contains(lineBreakMode) { return true }
        var found = false
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if let style = value as? NSParagraphStyle, TextKitLabelLayout.truncatingModes.contains(style.lineBreakMode) {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    /// 行数を限らずに、ラベルの幅で並べたときの行数。
    private func lineCount(of text: NSAttributedString) -> Int {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: bounds.width, height: 0))
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        contentStorage.attributedString = TextKitLabelLayout.wrappingInsteadOfTruncating(text)
        var count = 0
        layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
            count += fragment.textLineFragments.count
            return true
        }
        return count
    }

    /// 描いている文字列の`index`の文字に埋め込んだ画像の描画フレーム。ラベルの座標系で返す。レイアウト範囲の外ならnil。
    func attachmentFrame(at index: Int) -> CGRect? {
        guard let attributedText, index < attributedText.length, bounds.width > 0 else { return nil }
        return attachmentFrame(at: index, in: textLayout(of: attributedText))
    }

    /// `index`の文字に埋め込んだ画像の描画フレーム。ラベルの座標系で返す。レイアウト範囲の外ならnil。
    private func attachmentFrame(at index: Int, in layout: TextLayout) -> CGRect? {
        let contentStorage = layout.contentStorage
        guard let location = contentStorage.location(contentStorage.documentRange.location, offsetBy: index),
              let fragment = layout.layoutManager.textLayoutFragment(for: location)
        else { return nil }
        let frame = fragment.frameForTextAttachment(at: location)
        guard !frame.isEmpty else { return nil }
        return frame.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY)
    }

    /// ラベルの中に見える最後の行の上端。ラベルの座標系で返す。
    private func lastVisibleLineMinY(in layout: TextLayout) -> CGFloat? {
        var result: CGFloat?
        layout.layoutManager.enumerateTextLayoutFragments(from: layout.layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
            for line in fragment.textLineFragments {
                let minY = fragment.layoutFragmentFrame.minY + line.typographicBounds.minY
                guard minY < bounds.maxY else { return false }
                result = minY
            }
            return true
        }
        return result
    }

    /// 絵文字を透明な画像に差し替えて描いているときは、事前に構築したレイアウトで描かない。事前のレイアウトは、差し替える前の画像を描くため。
    override var canDrawPreparedLayout: Bool { !showsReplacedText }

    override func drawText(in rect: CGRect) {
        drawQuoteBars()
        super.drawText(in: rect)
        fadeCharacterLimitEnds()
    }

    /// 引用の段落の先頭の縦線を、文字の下に描く。文字と同じ描画の中で描くので、文字と一緒に薄くなり、「続きを読む」の手前でも文字と同じく消える。
    private func drawQuoteBars() {
        let frames = quoteBarFrames()
        guard !frames.isEmpty else { return }
        QuoteBars.color.setFill()
        frames.forEach { UIRectFill($0) }
    }

    /// 引用の縦線のフレーム。ラベルの座標系で返す。引用がなければ、文字を再レイアウトせずに空を返す。
    /// 絵文字が届くときのトランジションで線を切り出すのと、「外観」の「投稿」のプレビューで線の場所を示すのにも使う。
    final func quoteBarFrames() -> [CGRect] {
        guard let attributedText, attributedText.length > 0, bounds.width > 0, QuoteBars.appear(in: attributedText) else { return [] }
        return QuoteBars.frames(in: textLayout(of: attributedText), bounds: bounds)
    }

    /// カスタム絵文字の描画フレーム。ラベルの座標系で返す。「外観」の「投稿」のプレビューで、絵文字の場所を示すのに使う。
    final func previewCustomEmojiFrames() -> [CGRect] {
        guard let attributedText, attributedText.length > 0 else { return [] }
        let layout = textLayout(of: attributedText)
        var frames: [CGRect] = []
        attributedText.enumerateAttribute(.customEmoji, in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
            guard value != nil, let frame = attachmentFrame(at: range.location, in: layout) else { return }
            frames.append(frame)
        }
        return frames
    }

    /// Unicodeの絵文字のフレーム。ラベルの座標系で返す。「外観」の「投稿」のプレビューで、絵文字の場所を示すのに使う。
    /// 大きさを変えた属性（`scaledUnicodeEmoji`）は1倍では付かないので、描くときと同じ判定で絵文字を探す。
    /// 属性から探すと、既定の1倍で絵文字が見つからず、示す範囲が名前の行や本文の全体に替わってしまうため。
    final func previewUnicodeEmojiFrames() -> [CGRect] {
        guard let attributedText, attributedText.length > 0 else { return [] }
        let layout = textLayout(of: attributedText)
        let contentStorage = layout.contentStorage
        let start = contentStorage.documentRange.location
        let string = attributedText.string as NSString
        var frames: [CGRect] = []
        var location = 0
        while location < string.length {
            let cluster = string.rangeOfComposedCharacterSequence(at: location)
            location = NSMaxRange(cluster)
            let attributes = attributedText.attributes(at: cluster.location, effectiveRange: nil)
            guard let font = attributes[.font] as? UIFont,
                  RichTextRenderer.isUnicodeEmoji(string.substring(with: cluster), in: attributes[.scaledUnicodeEmoji] as? UIFont ?? font),
                  let from = contentStorage.location(start, offsetBy: cluster.location),
                  let to = contentStorage.location(start, offsetBy: NSMaxRange(cluster)),
                  let textRange = NSTextRange(location: from, end: to)
            else { continue }
            // 大きさを変えた絵文字を測る`RichTextRenderer.emojiExtent`と同じく、描画グリフのバウンディングボックスと下げた量から上下を求める。
            let offset = attributes[.baselineOffset] as? CGFloat ?? 0
            let glyph = EmojiFont.glyphBounds(of: string.substring(with: cluster), in: font)
            let above = glyph.maxY + offset
            let below = -(glyph.minY + offset)
            // 行末の絵文字では、同じ区切りが2回返る。1つの絵文字は行をまたがないので、区切りをまとめて1つのフレームにする。
            var emoji: CGRect?
            layout.layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, baseline, _ in
                let segment = CGRect(x: frame.minX, y: frame.minY + baseline - above, width: frame.width, height: above + below)
                emoji = emoji?.union(segment) ?? segment
                return true
            }
            if let emoji {
                frames.append(emoji)
            }
        }
        return frames
    }

    /// レイアウトした行ごとの、行のフレームと、段落の最初の行か、行のインデント。ラベルの座標系で返す。
    /// 「外観」の「投稿」のプレビューで、行間、段落のあいだ、インデントの場所を示すのに使う。
    final func previewLines() -> [(frame: CGRect, startsParagraph: Bool, indent: CGFloat)] {
        guard let attributedText, attributedText.length > 0 else { return [] }
        let layout = textLayout(of: attributedText)
        var lines: [(frame: CGRect, startsParagraph: Bool, indent: CGFloat)] = []
        layout.layoutManager.enumerateTextLayoutFragments(from: layout.layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
            let origin = fragment.layoutFragmentFrame.origin
            for (index, line) in fragment.textLineFragments.enumerated() {
                let style = line.attributedString.length > 0
                    ? line.attributedString.attribute(.paragraphStyle, at: line.characterRange.location, effectiveRange: nil) as? NSParagraphStyle
                    : nil
                let indent = index == 0 ? style?.firstLineHeadIndent ?? 0 : style?.headIndent ?? 0
                let bounds = line.typographicBounds.offsetBy(dx: origin.x, dy: origin.y)
                lines.append((bounds, index == 0, indent))
            }
            return true
        }
        return lines
    }


    /// TextKit 2で並べたときに、このラベルと同じ位置に文字が並ぶ文字列。「テキストを選択」で、ラベルの代わりに出すテキストビューに渡す。
    /// UILabelが自身のフォントや色で埋めたあとの文字列を使う。段落をつなぐ改行のようにフォントのない部分を、UITextViewは12ptの既定のフォントで並べ、
    /// 空行の高さが変わって下の行がずれるため。
    final var textForTextKit: NSAttributedString? {
        sourceText.map {
            // TextKit 2で描くときは、大きくした絵文字をプレースホルダーに置き換え、絵文字に合わせた行の高さを外して並べているので、同じ行の高さになるよう、同じくする。
            let placed = drawsWithTextKit ? TextKitLabelLayout.placingOverlaidGlyphs(TextKitLabelLayout.lineHeightsFromContent($0, style: textKitStyle)) : $0
            return TextKitLabelLayout.aligned(TextKitLabelLayout.wrappingInsteadOfTruncating(placed), direction: effectiveUserInterfaceLayoutDirection)
        }
    }
}
