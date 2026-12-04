import Observation
import SciaCore
import SwiftUI
import UIKit

/// 投稿欄の補完候補のリスト。投稿欄の上に重ね、広げているときは打っている行のすぐ下に重ねる。
///
/// 選択しても入力欄のフォーカスは動かさない。候補を選択したら`onSelect`、失敗の行を選択したら`onRetry`を呼ぶ。
/// ハードウェアキーボードで選んでいる候補は、行の背景で示す。
///
/// いちばん優先する候補を、打っている文字にいちばん近い端に置く。UIKitのメニューの`priority`の並び順と同じ考え方。
/// 入力の上に出すときは下から並べ、指と目の動きを短くし、あとから候補が足されても選択しようとしている候補を動かさない。
///
/// 中身はSwiftUIで描く。選んでいる行の背景を、候補のリストの角と同心に丸めるため（`ConcentricRectangle`）。
/// UIKitの`containerConcentric`は、候補のリストをスクロールしても丸めが付け替わらなかったが、SwiftUIでは追従した。
/// 置き場所の計算とハードウェアキーボードの操作は、投稿欄（UIKit）が受け持つ。
@MainActor
final class CompletionList: UIView {
    var userDisplaySettings: AppSettings? {
        get { model.userDisplaySettings }
        set { model.userDisplaySettings = newValue }
    }

    enum Row: Hashable {
        case candidate(CompletionCandidate)
        case loading
        case empty(CompletionKind)
        case failed(ErrorPresentation)
    }

    var onSelect: (CompletionCandidate) -> Void = { _ in }
    var onRetry: () -> Void = {}

    private let model = CompletionListModel()
    private lazy var hosting = UIHostingController(rootView: CompletionListView(model: model))
    static let verticalInset: CGFloat = 4

    var rows: [Row] { model.rows }

    /// 下から並べる。入力の上に出すときにtrue、打っている行の下に出すときにfalseにする。
    /// 並び（データの順）は優先する順のまま、表示だけを逆にする。VoiceOverは、いちばん優先する候補から読み上げる。
    var growsUpward: Bool {
        get { model.growsUpward }
        set { model.growsUpward = newValue }
    }

    /// 1行の高さ。Dynamic Typeの設定に合わせて伸ばす。
    static var rowHeight: CGFloat {
        UIFontMetrics(forTextStyle: .body).scaledValue(for: 48)
    }

    /// 行の高さ。失敗の行は、理由を3行まで読めるよう高くする。
    static func height(of row: Row) -> CGFloat {
        guard case .failed = row else { return rowHeight }
        return rowHeight + UIFont.preferredFont(forTextStyle: .footnote).lineHeight * 2
    }

    /// 行をすべて見せる高さ。
    var contentHeight: CGFloat {
        Self.contentHeight(of: model.rows)
    }

    static func contentHeight(of rows: [Row]) -> CGFloat {
        rows.map(height(of:)).reduce(0, +) + verticalInset * 2
    }

    init(settings: AppSettings, emojiImages: EmojiImageStore<UIImage> = AppDependencies.emojiImages) {
        super.init(frame: .zero)
        model.settings = settings
        model.emojiImages = emojiImages
        model.onSelect = { [weak self] candidate in self?.onSelect(candidate) }
        model.onRetry = { [weak self] in self?.onRetry() }
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        // 中身の大きさに合わせず、投稿欄が決めた表示領域いっぱいに広げる。ガラスの領域は、その中で候補の数に合わせる。
        hosting.sizingOptions = []
        addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// ガラスの領域の外の透明な部分ではタッチを受けず、下の入力欄やタイムラインへ通す。候補リストのフレームは、表示可能な領域いっぱいに広げているため。
    /// 入れ替えの途中は、まだ並べている前の行も選択できるよう、前と後の大きいほうの高さで受ける。
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let height = min(max(contentHeight, Self.contentHeight(of: model.displayedRows)), bounds.height)
        let glass = model.growsUpward
            ? CGRect(x: 0, y: bounds.maxY - height, width: bounds.width, height: height)
            : CGRect(x: 0, y: 0, width: bounds.width, height: height)
        return glass.contains(point)
    }

    /// 行を薄くして出し入れする時間。ガラスの伸び縮みと同じ時間。
    var rowFadeDuration: TimeInterval {
        get { model.rowFadeDuration }
        set { model.rowFadeDuration = newValue }
    }

    /// - Parameter animation: 出ている候補のリストで候補を入れ替えるときのアニメーション。nilなら、すぐ入れ替える。
    ///   前にも後にも同じ場所にある候補はその場に残し、消える候補をフェードアウトしきってから、ガラスの高さを伸縮させて、増えた候補をフェードインさせる。
    func update(_ content: CompletionModel.Content, kind: CompletionKind, selectedIndex: Int, animation: Animation? = nil) {
        let rows: [Row] = switch content {
        case .candidates(let candidates): candidates.map(Row.candidate)
        case .loading: [.loading]
        case .empty: [.empty(kind)]
        case .failed(let message): [.failed(message)]
        case .candidatesWithFailure(let candidates, let message): candidates.map(Row.candidate) + [.failed(message)]
        }
        if rows != model.rows {
            model.rows = rows
            model.show(rows, animated: animation != nil)
            // 語が変わって候補を入れ替えたら、スクロールを選んでいる候補（ふつうは端の候補）へ戻す。
            model.generation += 1
        } else if animation == nil, model.isSwapping {
            // 入れ替えの途中に閉じて、同じ候補で出し直したときは、途中の入れ替えを捨てて、すぐ並べる。
            model.show(rows, animated: false)
        }
        model.selectedIndex = selectedIndex
        // 選んでいる候補のハイライトは、確定する候補（出したい行の`selectedIndex`番目）と同じ行にだけ付ける。
        // 入れ替えの途中に並べている前の行には付けず、Return・Tabで入る候補と、ハイライトした候補が食い違わないようにする。
        model.selectedID = rows.indices.contains(selectedIndex) ? CompletionRowID(row: rows[selectedIndex], index: selectedIndex) : nil
    }
}

/// 行の識別子。中身と、打っている文字に近い端から何番目かの組で見分ける。前にも後にも同じ場所にある候補はその場に残し、
/// 場所が変わった候補は、ほかの行の上を滑らせずに、消してから新しい場所に出す。滑らせると、ほかの行と文字が重なって読めなかった。
private struct CompletionRowID: Hashable {
    let row: CompletionList.Row
    let index: Int

    static func ids(of rows: [CompletionList.Row]) -> [CompletionRowID] {
        rows.enumerated().map { CompletionRowID(row: $1, index: $0) }
    }
}

@MainActor
@Observable
private final class CompletionListModel {
    /// 出したい行。投稿欄が置き場所を決めるのに使う。
    @ObservationIgnored var rows: [CompletionList.Row] = []
    /// いま並べている行。入れ替えの途中は、消える候補をフェードアウトしきるまで、前の行のまま。
    var displayedRows: [CompletionList.Row] = []
    /// フェードアウト中の消える行。
    var fadingOut: Set<CompletionRowID> = []
    /// フェードアウト完了後に並べる行。フェードアウト中に再度入れ替わったら、ここだけを更新する。
    @ObservationIgnored private var pendingRows: [CompletionList.Row] = []
    /// フェードアウトによる入れ替え中か。
    @ObservationIgnored private(set) var isSwapping = false
    /// フェードアウトを開始した回数。前のフェードアウトの完了処理を無視するために使う。
    @ObservationIgnored private var fadeGeneration = 0

    /// 行を入れ替える。アニメーションするときは2段階に分ける。消える行をフェードアウトしきってから、並べ直してガラスの高さを伸縮させ、増えた行をフェードインさせる。
    /// 同時に入れ替えると、消える行と増える行が同じ場所で重なり、文字が二重に見えるため。
    /// フェードアウト中に再度入れ替わったら、いま並べている行と比べ直し、見えている不透明度から続ける。消す行が同じならそのフェードアウトを続け、
    /// 完了した時点で最新の行を並べる。同じ値を入れ直しても新しいアニメーションにならず、完了処理がすぐ呼ばれてフェードアウト前に行が消えるため。
    func show(_ rows: [CompletionList.Row], animated: Bool) {
        pendingRows = rows
        guard animated, rowFadeDuration > 0 else {
            fadeGeneration += 1
            isSwapping = false
            fadingOut = []
            displayedRows = rows
            return
        }
        let removed = Set(CompletionRowID.ids(of: displayedRows)).subtracting(CompletionRowID.ids(of: rows))
        guard !removed.isEmpty else {
            fadeGeneration += 1
            isSwapping = false
            withAnimation(.smooth(duration: rowFadeDuration)) {
                fadingOut = []
                displayedRows = rows
            }
            return
        }
        if isSwapping, removed == fadingOut { return }
        fadeGeneration += 1
        let generation = fadeGeneration
        isSwapping = true
        withAnimation(.smooth(duration: rowFadeDuration * 0.4), completionCriteria: .logicallyComplete) {
            fadingOut = removed
        } completion: { [weak self] in
            guard let self, generation == self.fadeGeneration else { return }
            self.isSwapping = false
            withAnimation(.smooth(duration: self.rowFadeDuration)) {
                self.fadingOut = []
                self.displayedRows = self.pendingRows
            }
        }
    }

    var selectedIndex = 0
    /// 選んでいる候補の行。確定する候補と同じ行にだけハイライトを付ける。
    var selectedID: CompletionRowID?
    var growsUpward = false
    /// 候補を入れ替えた回数。スクロールを端に戻すのに使う。
    var generation = 0
    /// 行を薄くして出し入れする時間。ガラスの伸び縮みと同じ時間。
    @ObservationIgnored var rowFadeDuration: TimeInterval = 0.25
    var userDisplaySettings: AppSettings?
    @ObservationIgnored var settings = AppDependencies.settings
    /// 候補で参照する外観の項目（docs/appearance.mdの「設定の画面の作り方」）。
    var reads: AccountLabelAppearance {
        AccountLabelAppearance(AppearanceSource(settings: settings))
    }
    @ObservationIgnored var emojiImages = AppDependencies.emojiImages
    @ObservationIgnored var onSelect: (CompletionCandidate) -> Void = { _ in }
    @ObservationIgnored var onRetry: () -> Void = {}
}

private struct CompletionListView: View {
    let model: CompletionListModel

    /// 1行分。何番目かと、そのときの行の中身を一緒に持つ。
    private struct Item: Identifiable {
        let id: CompletionRowID
        let index: Int
        let row: CompletionList.Row
    }

    /// 下から並べるときは、表示だけを逆に並べる。
    ///
    /// 行には、番号ではなく、この時点でコピーした行の中身を渡す。番号だけを渡して描くときに`model.rows`を読むと、
    /// 候補が減った直後にSwiftUIが古い番号の行を再描画し、範囲外を読んで落ちた（実機で、自分のタグから検索の結果に入れ替わるとき）。
    private func items(_ rows: [CompletionList.Row]) -> [Item] {
        let all = rows.enumerated().map { index, row in
            Item(id: CompletionRowID(row: row, index: index), index: index, row: row)
        }
        return model.growsUpward ? all.reversed() : all
    }

    private var anchor: UnitPoint {
        model.growsUpward ? .bottom : .top
    }

    /// 増えた行は薄い状態から出す。消える行は、外す前に薄くしきっているので、そのまま外す。
    private var rowTransition: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .identity)
    }

    /// 行を、打っている文字に近い端からの距離で置き、出してよい場所いっぱいの、大きさの変わらない入れ物に入れる。
    /// ガラスの形と、中身を切り抜く形だけを、候補の数に合わせた高さで動かす。行は、ガラスがどう伸び縮みしてもその場から動かない。
    /// 行をガラスのコンテナの中に入れてコンテナごと高さを動かすと、行がガラスの端に引きずられて動いたため。
    private func anchoredRows(_ items: [Item], rows: [CompletionList.Row]) -> some View {
        let edge: Alignment = model.growsUpward ? .bottom : .top
        let paddedEdge: Edge.Set = model.growsUpward ? .bottom : .top
        var distances: [CGFloat] = []
        var distance = CompletionList.verticalInset
        for row in rows {
            distances.append(distance)
            distance += CompletionList.height(of: row)
        }
        let glassHeight = CompletionList.contentHeight(of: rows)
        return ZStack(alignment: edge) {
            ForEach(items) { item in
                CompletionRowView(model: model, index: item.index, row: item.row, rowCount: rows.count)
                    .frame(height: CompletionList.height(of: item.row))
                    .opacity(model.fadingOut.contains(item.id) ? 0 : 1)
                    // 端からの距離は`offset`ではなく余白で置く。`offset`はレイアウト上の位置を変えないので、
                    // 行の背景の`ConcentricRectangle`が、どの行も打っている文字に近い端に接しているものとして丸まり、反対の端の行が同心にならなかったため。
                    .padding(paddedEdge, distances[item.index])
                    .transition(rowTransition)
            }
        }
        .frame(maxWidth: .infinity)
        // 行の背景（`ConcentricRectangle`）を、ガラスの形と同心に丸める。形はガラスと同じ高さのフレームに付ける。
        // 表示可能な領域いっぱいのフレームに付けると、打っている文字から遠い端がガラスの端と離れ、そちらの端の行が同心に丸まらなかったため。
        .frame(height: glassHeight, alignment: edge)
        .containerShape(.rect(cornerRadius: Self.cornerRadius))
        .frame(maxWidth: .infinity, idealHeight: glassHeight, maxHeight: .infinity, alignment: edge)
        .mask(alignment: edge) {
            RoundedRectangle(cornerRadius: Self.cornerRadius).frame(height: glassHeight)
        }
        .background(alignment: edge) {
            Color.clear
                .frame(height: glassHeight)
                .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
        }
    }

    private static let cornerRadius: CGFloat = 20

    private func scrollToSelection(_ proxy: ScrollViewProxy, items: [Item]) {
        let selected = items.first { $0.id == model.selectedID } ?? items.first { $0.index == 0 }
        if let selected {
            proxy.scrollTo(selected.id, anchor: selected.index == 0 ? anchor : nil)
        }
    }

    private func rowStack(_ items: [Item], rowCount: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                CompletionRowView(model: model, index: item.index, row: item.row, rowCount: rowCount)
                    .frame(height: CompletionList.height(of: item.row))
                    .opacity(model.fadingOut.contains(item.id) ? 0 : 1)
                    .transition(rowTransition)
            }
        }
        .padding(.vertical, CompletionList.verticalInset)
    }

    /// ガラスの領域は、候補の数に合わせた高さにし、打っている文字に近い端に寄せる。候補の数が変わると、反対側の端が伸縮する。
    /// 入りきるときはスクロールさせない。入りきらないときだけ、出してよい場所いっぱいのガラスの中でスクロールする。
    /// 中身はガラスの形で切り抜き、伸び縮みの途中に行がガラスの外に描かれないようにする。
    var body: some View {
        let rows = model.displayedRows
        let items = items(rows)
        ViewThatFits(in: .vertical) {
            anchoredRows(items, rows: rows)
            ScrollViewReader { proxy in
                ScrollView {
                    rowStack(items, rowCount: rows.count)
                }
                .scrollBounceBehavior(.basedOnSize)
                // 候補のリストを引いても、入力欄のキーボードを閉じない。閉じると書き終えたことになり、候補のリストも消える。
                .scrollDismissesKeyboard(.never)
                .defaultScrollAnchor(anchor, for: .initialOffset)
                .defaultScrollAnchor(anchor, for: .sizeChanges)
                .defaultScrollAnchor(anchor, for: .alignment)
                // 出したときと、語が変わって候補を入れ替えたら、選んでいる候補（ふつうは端の候補）が見えるよう送る。
                .onAppear {
                    scrollToSelection(proxy, items: items)
                }
                .onChange(of: model.generation) {
                    scrollToSelection(proxy, items: items)
                }
                // ハードウェアキーボードで選んだ候補が見えていなければ、見える位置まで送る。
                .onChange(of: model.selectedIndex) { _, index in
                    if let item = items.first(where: { $0.index == index }) {
                        proxy.scrollTo(item.id)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: Self.cornerRadius))
            .containerShape(.rect(cornerRadius: Self.cornerRadius))
            .glassEffect(.regular, in: .rect(cornerRadius: Self.cornerRadius))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(CompletionTexts.listLabel)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: anchor == .bottom ? .bottom : .top)
    }
}

private struct CompletionRowView: View {
    let model: CompletionListModel
    let index: Int
    let row: CompletionList.Row
    let rowCount: Int

    var body: some View {
        Group {
            switch row {
            case .candidate(let candidate):
                Button {
                    model.onSelect(candidate)
                } label: {
                    candidateLabel(candidate)
                }
                .buttonStyle(RowButtonStyle(isSelected: CompletionRowID(row: row, index: index) == model.selectedID))
            case .failed(let reason):
                FailureRowButton(reason: reason, retry: { model.onRetry() }, style: RowButtonStyle(isSelected: false)) { message, logsIn in
                    CandidateRowLayout(subtitleLines: 3) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                    } title: {
                        Text(CompletionTexts.failed)
                    } subtitle: {
                        Text(message)
                    } trailing: {
                        Image(systemName: logsIn ? "person.crop.circle.badge.exclamationmark" : "arrow.clockwise").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(CompletionTexts.failedAccessibilityLabel(message: message))
                }
            case .loading:
                CandidateRowLayout {
                    ProgressView()
                } title: {
                    Text(CompletionTexts.loading).foregroundStyle(.secondary)
                }
            case .empty(let kind):
                CandidateRowLayout {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                } title: {
                    Text(kind.emptyTitle).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 4)
        // 表示が下からでも、いちばん優先する候補から読み上げる。
        .accessibilitySortPriority(Double(rowCount - index))
    }

    @ViewBuilder
    private func candidateLabel(_ candidate: CompletionCandidate) -> some View {
        switch candidate {
        case .account(let account):
            CandidateRowLayout {
                AvatarImage(url: (model.userDisplaySettings ?? model.settings).userDisplays.display(of: account, in: (model.userDisplaySettings ?? model.settings)).avatarStatic, appearance: model.reads.avatar)
            } title: {
                RichTextLabel(numberOfLines: 1, emojiImages: model.emojiImages, animatesEmojis: model.reads.text.emojis.animatesCustom, fadesTail: true) { [model] in
                    RichTextRenderer(font: .preferredFont(forTextStyle: .subheadline), textColor: .label, settings: model.settings, text: model.reads.text, emojiImages: model.emojiImages)
                        .render(.plain((model.userDisplaySettings ?? model.settings).userDisplays.display(of: account, in: (model.userDisplaySettings ?? model.settings)).name, emojis: (model.userDisplaySettings ?? model.settings).userDisplays.display(of: account, in: (model.userDisplaySettings ?? model.settings)).emojis))
                }
            } subtitle: {
                Text("@\(account.acct)").fadingTail(of: account.acct)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(TextLists.account(name: (model.userDisplaySettings ?? model.settings).userDisplays.display(of: account, in: (model.userDisplaySettings ?? model.settings)).name, acct: account.acct))
        case .localAccount(let mention, let source):
            // 検索の結果より上に出る理由が分かるよう、どこから出した人かを添える。
            let subtitle = CompletionTexts.localAccountSubtitle(acct: mention.acct, source: source)
            CandidateRowLayout {
                AvatarImage(url: (model.userDisplaySettings ?? model.settings).userDisplays.display(of: mention, in: (model.userDisplaySettings ?? model.settings)).avatarStatic, appearance: model.reads.avatar)
            } title: {
                RichTextLabel(numberOfLines: 1, emojiImages: model.emojiImages, animatesEmojis: model.reads.text.emojis.animatesCustom, fadesTail: true) { [model] in
                    RichTextRenderer(font: .preferredFont(forTextStyle: .subheadline), textColor: .label, settings: model.settings, text: model.reads.text, emojiImages: model.emojiImages)
                        .render(.plain((model.userDisplaySettings ?? model.settings).userDisplays.display(of: mention, in: (model.userDisplaySettings ?? model.settings)).name, emojis: (model.userDisplaySettings ?? model.settings).userDisplays.display(of: mention, in: (model.userDisplaySettings ?? model.settings)).emojis))
                }
            } subtitle: {
                // 長いハンドルでも、どこから出した人かは切らずに見せる。
                HStack(spacing: 0) {
                    Text(subtitle.text[..<subtitle.emphasis.upperBound]).fadingTail(of: mention.acct)
                    Text(subtitle.text[subtitle.emphasis.upperBound...]).layoutPriority(1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(TextLists.joined([TextLists.account(name: (model.userDisplaySettings ?? model.settings).userDisplays.display(of: mention, in: (model.userDisplaySettings ?? model.settings)).name, acct: mention.acct), source.title]))
        case .hashtag(let hashtag):
            CandidateRowLayout {
                Image(systemName: "number").foregroundStyle(.secondary)
            } title: {
                Text(hashtag.name).fadingTail(of: hashtag.name)
            } subtitle: {
                if hashtag.recentUses > 0 {
                    Text(CompletionTexts.recentUses(hashtag.recentUses))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CompletionTexts.hashtagAccessibilityLabel(name: hashtag.name))
        case .ownHashtag(let hashtag):
            let note = hashtag.source.title
            // 検索の結果より上に出る理由が分かるよう、自分のタグであることを添える。
            CandidateRowLayout {
                Image(systemName: "number").foregroundStyle(.secondary)
            } title: {
                Text(hashtag.name).fadingTail(of: hashtag.name)
            } subtitle: {
                Text(note)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CompletionTexts.hashtagAccessibilityLabel(name: hashtag.name, note: note))
        case .emoji(let emoji):
            CandidateRowLayout {
                EmojiImage(emoji, choice: model.emojiImages.choice(animates: model.reads.text.emojis.animatesCustom), store: model.emojiImages)
            } title: {
                Text(":\(emoji.shortcode):").fadingTail(of: emoji.shortcode)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CompletionTexts.emojiAccessibilityLabel(name: emoji.shortcode))
        case .aliasEmoji(let emoji, let alias):
            // ショートコードと打った語が違うので、なぜ出てきたかが分かるよう、合ったエイリアスを名前の位置に置く。
            CandidateRowLayout {
                EmojiImage(emoji, choice: model.emojiImages.choice(animates: model.reads.text.emojis.animatesCustom), store: model.emojiImages)
            } title: {
                Text(alias).fadingTail(of: alias)
            } subtitle: {
                Text(":\(emoji.shortcode):").fadingTail(of: emoji.shortcode)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CompletionTexts.emojiAccessibilityLabel(alias: alias, shortcode: emoji.shortcode))
        case .standardEmoji(let emoji):
            // 本文と同じ設定の絵文字グリフ（OSの絵文字かtwemoji）で、カスタム絵文字の画像と同じくらいの大きさに描く。
            // 文字ではなく画像と並べるアイコンなので、端末のDynamic Typeの設定ではなくフレームの大きさで決める。
            CandidateRowLayout {
                // scialint:disable:next fixed_font_size
                Text(emoji.emoji).font(Font(EmojiFont.font(.systemFont(ofSize: 24), style: model.reads.text.emojiStyle ?? .system)))
            } title: {
                Text(emoji.name).fadingTail(of: emoji.name)
            } subtitle: {
                Text(emoji.englishName).fadingTail(of: emoji.englishName)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CompletionTexts.emojiAccessibilityLabel(name: emoji.name))
        }
    }
}

/// 選択中の行とハイライト状態の行に背景を付ける。候補のリストの端に接する角はリストの角と同心に、離れた角は12ptに丸める。
private struct RowButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .background {
                if isSelected || configuration.isPressed {
                    ConcentricRectangle(corners: .concentric(minimum: .fixed(12)), isUniform: false)
                        .fill(Color(uiColor: .tertiarySystemFill))
                }
            }
    }
}
