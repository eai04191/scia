import SciaCore
import UIKit

/// 投稿欄のカスタム絵文字パレット。シート（`PalettePickerSheet`）の中身にする。
///
/// 検索欄、グループごとのマス、グループのボタンは骨格（`PalettePickerView`）が受け持つ。ここでは、カスタム絵文字とUnicode絵文字の描画方法、
/// カスタム絵文字リストの状態セクション、肌の色、削除キー、長押しメニューを受け持つ。
final class EmojiPaletteView: PalettePickerView {
    /// カスタム絵文字のリストの状態。読み終えるまでと読めなかったときは、カスタム絵文字の場所にこの段を置き、Unicodeの絵文字はそのまま並べる。
    enum CustomEmojiStatus: Equatable {
        case loading
        /// 理由の文言を持つ。選択すると再読み込みする。
        case failed(ErrorPresentation)
    }

    enum Content: Equatable {
        case sections([EmojiPaletteSection], customStatus: CustomEmojiStatus?)
        /// 検索の結果。空なら見つからないことを出す。カスタム絵文字のリストがまだなければ、先頭に状態の段を置く。
        case searchResults([PaletteEmoji], customStatus: CustomEmojiStatus?)
    }

    var onSelect: (PaletteEmoji) -> Void = { _ in }
    var onDelete: () -> Void = {}
    /// カスタム絵文字を長押ししたときに、持ち上げたプレビュー画像の下に出すメニュー。nilならプレビュー画像だけを出す。
    var menu: ((ServerEmoji) -> UIMenu?)?
    /// 肌の色を変えられる絵文字に付けている既定の肌の色。検索欄の隣のボタンに出す。
    var defaultSkinTone: EmojiSkinTone = .none {
        didSet {
            guard defaultSkinTone != oldValue else { return }
            updateSkinToneButton()
        }
    }
    /// 検索欄の隣のボタンで、既定の肌の色を選んだ。
    var onDefaultSkinToneChange: (EmojiSkinTone) -> Void = { _ in }
    /// 長押しした2人の絵文字の、選んでいる途中の肌の色。メニューを出している間だけ持つ。
    private var pairSelection: (emoji: StandardEmoji, first: EmojiSkinTone, second: EmojiSkinTone)?
    /// 長押しで持ち上げて見せているUnicodeの絵文字。2人の絵文字で肌の色を選ぶたびに再描画する。
    private weak var glyphPreview: EmojiGlyphPreviewController?
    /// 長押ししたカスタム絵文字を持ち上げて見せるプレビュー画像の高さ。
    var previewHeight: CGFloat = TuningCatalog.composeEmojiPalettePreviewHeight.defaultValue
    /// 長押しで持ち上げて見せているプレビュー。大きいサイズで再読み込みした画像が届いたら再描画する。
    private weak var preview: EmojiPalettePreviewController?
    /// 削除のボタンを出すか。入力欄に入れずに絵文字を選ぶだけのとき（お知らせのリアクション）は出さない。
    var showsDeleteButton = true {
        didSet { deleteButton.isHidden = !showsDeleteButton }
    }
    var onRetry: () -> Void = {}

    /// 横長のカスタム絵文字に横に使わせるマスの数の上限。
    var maxSpan = Int(TuningCatalog.composeEmojiPaletteMaxSpan.defaultValue) {
        didSet {
            guard maxSpan != oldValue else { return }
            invalidateLayout()
        }
    }

    /// 横長のカスタム絵文字を、1マスの高さのどこまで縮小して描画してよいか。これより小さくなるなら、マスを横に足す。
    var minimumHeightFraction = TuningCatalog.composeEmojiPaletteMinimumHeightFraction.defaultValue {
        didSet {
            guard minimumHeightFraction != oldValue else { return }
            invalidateLayout()
        }
    }

    /// Unicode絵文字の描画に使うスタイル。本文と同じく、設定に合わせる。
    var emojiStyle: EmojiStyle = .system {
        didSet {
            guard emojiStyle != oldValue else { return }
            reconfigureAllCells()
            rebuildSectionButtons()
            updateSkinToneButton()
        }
    }

    /// 打った検索語。前後の空白と`:`は除く。
    override var query: String {
        super.query.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
    }

    /// 既定の肌の色を選ぶボタン。検索欄の隣に置く。
    private let skinToneButton = UIButton(configuration: .plain())
    private let deleteButton = UIButton(configuration: .plain())
    private(set) var content: Content = .sections([], customStatus: .loading)
    private var customStatus: CustomEmojiStatus?
    private var sections: [EmojiPaletteSection] = []
    let emojiImages: EmojiImageStore<UIImage>
    private let glyphImages: EmojiGlyphImageStore
    private let thumbnails: EmojiThumbnails
    private let glyphArchive: EmojiGlyphArchive
    /// 画面に出ている間、サムネイルをバックグラウンドで生成する処理を止めさせる。コンポーネントカタログやテストのように生成不要なパレットではnil。
    private let thumbnailBuilder: EmojiThumbnailBuilder?
    /// `thumbnailBuilder`に、画面に出ていると伝えたか。
    private var isCountedAsShown = false

    /// スクロールの記録に書く画面の名前。
    static let scrollScreenName = "emojiPalette"
    /// グループのボタンで移ったときの、スクロールの記録に書く画面の名前。指のスクロールと分けて読めるようにする。
    static let sectionJumpScreenName = "emojiPaletteSectionJump"

    init(
        emojiImages: EmojiImageStore<UIImage>,
        glyphImages: EmojiGlyphImageStore = AppDependencies.emojiGlyphImages,
        thumbnails: EmojiThumbnails = AppDependencies.emojiThumbnails,
        glyphArchive: EmojiGlyphArchive = AppDependencies.emojiGlyphArchive,
        thumbnailBuilder: EmojiThumbnailBuilder? = AppDependencies.emojiThumbnailBuilder
    ) {
        self.emojiImages = emojiImages
        self.thumbnails = thumbnails
        self.glyphArchive = glyphArchive
        self.thumbnailBuilder = thumbnailBuilder
        // サムネイルをメモリにマップする。マップするだけで中身は読まないので、すぐ済む。
        thumbnails.load()
        self.glyphImages = glyphImages
        super.init(
            names: DiagnosticNames(view: "EmojiPaletteView", list: "EmojiPaletteCollectionView", scrollScreen: Self.scrollScreenName, sectionJumpScreen: Self.sectionJumpScreenName),
            searchAccessory: skinToneButton,
            bottomAccessory: deleteButton
        )
        configureViews()
        glyphImages.addListener(owner: self) { [weak self] request, image in
            self?.glyphDidLoad(request, image)
        }
        // 文字のまま描く絵文字の色は、外観モードで変わる。
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.reconfigureAllCells()
            self.updateSkinToneButton()
        }
        emojiImages.addListener(owner: self) { [weak self] urls in
            FrameWork.measure("EmojiPaletteView.imagesDidLoad") { self?.reconfigureVisibleCells(showing: urls) }
            self?.preview?.imagesDidLoad(urls)
        }
    }

    func setContent(_ content: Content) {
        guard content != self.content else { return }
        let previousPersonal = Self.personalEmojis(in: sections)
        self.content = content
        let statusSection = EmojiPaletteSection(kind: .customEmojiStatus, emojis: [])
        let statusText: String?
        let isSearchResults: Bool
        switch content {
        case .sections(let sections, let customStatus):
            self.customStatus = customStatus
            var sections = sections
            if customStatus != nil {
                // 最近使ったものの下、カスタム絵文字のグループが来る場所に置く。
                let index = sections.first?.kind == .recent ? 1 : 0
                sections.insert(statusSection, at: index)
            }
            self.sections = sections
            statusText = sections.isEmpty ? EmojiPaletteTexts.noEmojis : nil
            isSearchResults = false
        case .searchResults(let emojis, let customStatus):
            self.customStatus = customStatus
            sections = (customStatus == nil ? [] : [statusSection]) + (emojis.isEmpty ? [] : [EmojiPaletteSection(kind: .searchResults, emojis: emojis)])
            statusText = emojis.isEmpty ? EmojiPaletteTexts.noResults : nil
            isSearchResults = true
        }
        setSections(sections.map(pickerSection), statusText: statusText, isSearchResults: isSearchResults)
        reconfigureChangedPersonalEmojis(since: previousPersonal)
    }

    private func pickerSection(_ section: EmojiPaletteSection) -> Section {
        guard section.kind == .customEmojiStatus else {
            return Section(id: SectionID(section.kind), title: section.kind.title, itemKeys: section.emojis.map(\.recentKey))
        }
        // 読み込み中と失敗でキーを変え、状態が変わったら再描画させる。
        let key = switch customStatus { case .failed(let reason): "failed:\(FailureText.withoutLogIn(reason))"; case .loading, nil: "loading" }
        return Section(id: SectionID(section.kind), title: section.kind.title, itemKeys: [key])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Unicodeの絵文字のマスが画面に出る前から、描く大きさを渡す。閉じている間に、その大きさで画像を作らせるため。
        if window != nil {
            let side = CGSize(width: cellSize, height: cellSize)
            glyphArchive.use(EmojiPaletteCell.glyphGeometry(cellSize: side, scale: traitCollection.displayScale, style: emojiStyle))
        }
    }

    override func didMoveToWindow() {
        if (window != nil) != isCountedAsShown {
            isCountedAsShown = window != nil
            if isCountedAsShown {
                thumbnailBuilder?.paletteDidAppear()
            } else {
                thumbnailBuilder?.paletteDidDisappear()
            }
        }
        super.didMoveToWindow()
    }

    // MARK: - 組み立て

    private func configureViews() {
        searchField.placeholder = EmojiPaletteTexts.search
        searchField.accessibilityLabel = EmojiPaletteTexts.search
        skinToneButton.configuration?.contentInsets = .zero
        skinToneButton.accessibilityLabel = EmojiPaletteTexts.defaultSkinTone
        skinToneButton.showsMenuAsPrimaryAction = true
        updateSkinToneButton()

        collectionView.register(EmojiPaletteCell.self, forCellWithReuseIdentifier: EmojiPaletteCell.reuseIdentifier)
        collectionView.register(EmojiPaletteStatusCell.self, forCellWithReuseIdentifier: EmojiPaletteStatusCell.reuseIdentifier)

        deleteButton.configuration?.image = UIImage(systemName: "delete.backward")
        deleteButton.configuration?.baseForegroundColor = .label
        deleteButton.accessibilityLabel = EmojiPaletteTexts.delete
        deleteButton.addAction(UIAction { [weak self] _ in
            self?.playInputFeedback()
            self?.onDelete()
        }, for: .primaryActionTriggered)
    }

    override func cell(for item: Item, at indexPath: IndexPath, in collectionView: UICollectionView) -> UICollectionViewCell {
        if item.section == SectionID(EmojiPaletteSection.Kind.customEmojiStatus) {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EmojiPaletteStatusCell.reuseIdentifier, for: indexPath)
            if let cell = cell as? EmojiPaletteStatusCell, let customStatus {
                cell.configure(customStatus) { [weak self] in self?.onRetry() }
            }
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EmojiPaletteCell.reuseIdentifier, for: indexPath)
        configureCell(at: indexPath, cell)
        return cell
    }

    /// カスタム絵文字の状態の段は、横幅いっぱいの1行にする。
    override func isFullWidthRow(section index: Int) -> Bool {
        sections.indices.contains(index) && sections[index].kind == .customEmojiStatus
    }

    /// 横長のカスタム絵文字は、縦横比に合わせてマスを横に足す。Unicodeの絵文字と、縦横比の分からないカスタム絵文字は1マス。
    override func spans(inSection index: Int) -> [Int] {
        guard sections.indices.contains(index) else { return [] }
        return sections[index].emojis.map { emoji in
            guard case .custom(let custom) = emoji else { return 1 }
            return EmojiPaletteGrid.span(aspectRatio: custom.aspectRatio, maxSpan: maxSpan, minimumHeightFraction: minimumHeightFraction)
        }
    }

    override func sectionIcon(at index: Int) -> UIImage? {
        guard sections.indices.contains(index) else { return nil }
        return sectionIcon(for: sections[index])
    }

    override func willDisplay(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        // 同じ並べ直しの中で組み立てたばかりのセルは、組み立て直さない。遠くのグループへ移る間は毎フレーム見えているセルがすべて入れ替わり、組み立てが倍になるため。
        if let cell = cell as? EmojiPaletteCell, let emoji = emoji(at: indexPath), cell.isShowingFinalImage(of: emoji) { return }
        configureCell(at: indexPath, cell)
    }

    override func didSelectItem(at indexPath: IndexPath) {
        guard let emoji = emoji(at: indexPath) else { return }
        playInputFeedback()
        onSelect(emoji)
    }

    /// カスタム絵文字は、長押しで大きく見せてメニューを出す。Unicodeの絵文字では、肌の色を変えられるものにだけ肌の色を出す。決まりはdocs/menus.mdの「カスタム絵文字のメニュー」にある。
    override func contextMenuConfiguration(forItemAt indexPath: IndexPath) -> UIContextMenuConfiguration? {
        switch emoji(at: indexPath) {
        case .standard(let standard): skinToneMenuConfiguration(for: standard)
        case .custom(let custom): customEmojiMenuConfiguration(for: custom)
        case nil: nil
        }
    }

    override func contextMenuWillEnd() {
        pairSelection = nil
    }

    private func customEmojiMenuConfiguration(for emoji: ServerEmoji) -> UIContextMenuConfiguration {
        let store = emojiImages
        let height = previewHeight
        // 横長の絵文字も、パレットの幅に収める。
        let maxWidth = bounds.width - 64
        let menu = menu
        return UIContextMenuConfiguration(identifier: nil, previewProvider: { [weak self] in
            guard let self else { return nil }
            let preview = EmojiPalettePreviewController(emoji: emoji, store: store, requester: self, height: height, maxWidth: maxWidth)
            self.preview = preview
            return preview
        }, actionProvider: { _ in
            menu?(emoji)
        })
    }

    private func emoji(at indexPath: IndexPath) -> PaletteEmoji? {
        guard sections.indices.contains(indexPath.section), sections[indexPath.section].emojis.indices.contains(indexPath.item) else { return nil }
        return sections[indexPath.section].emojis[indexPath.item]
    }

    /// 個人セットのグループの絵文字。
    private static func personalEmojis(in sections: [EmojiPaletteSection]) -> [Item: PaletteEmoji] {
        var emojis: [Item: PaletteEmoji] = [:]
        for section in sections {
            guard case .personal = section.kind else { continue }
            for emoji in section.emojis {
                emojis[Item(section: SectionID(section.kind), key: emoji.recentKey)] = emoji
            }
        }
        return emojis
    }

    /// 個人セットは出している間に並べ直すので、同じ場所の絵文字の画像だけが変わることがある。項目はショートコードで見分けていて、
    /// 並べ直しではそのセルを再描画しないので、ここで再描画する。
    private func reconfigureChangedPersonalEmojis(since previous: [Item: PaletteEmoji]) {
        guard !previous.isEmpty else { return }
        reconfigureItems(Self.personalEmojis(in: sections).filter { item, emoji in previous[item].map { $0 != emoji } ?? false }.map(\.key))
    }

    /// セルの大きさやUnicode絵文字のスタイルのように、組み立てたセルすべてに関わる設定を変えたときは、グループのボタンのアイコンも再描画する。
    override func reconfigureAllCells() {
        super.reconfigureAllCells()
        updateSectionIcons(matching: nil)
    }

    /// 届いた画像の絵文字のうち、見えているセルだけを再描画する。
    /// 画面に入る前に組み立てたセルは、画面に入るときに再描画する（`willDisplay`）。組み立てたあとに画像が届いたセルを、空のまま画面に入れないため。
    /// 差分（`reconfigureItems`）では再描画しない。差分の計算は絵文字の数（数千個のサーバーがある）に比例し、スクロール中は画像が1秒に数十回届くため。
    private func reconfigureVisibleCells(showing urls: Set<URL>) {
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard case .custom(let custom)? = emoji(at: indexPath), custom.hasImage(in: urls) else { continue }
            configureCell(at: indexPath, collectionView.cellForItem(at: indexPath))
        }
        updateSectionIcons(matching: urls)
    }

    private func configureCell(at indexPath: IndexPath, _ cell: UICollectionViewCell?) {
        guard let cell = cell as? EmojiPaletteCell, let emoji = emoji(at: indexPath) else { return }
        #if DEBUG
        let start = AppDependencies.mediaTime()
        defer { debugRecordConfigureDuration(AppDependencies.mediaTime() - start) }
        #endif
        FrameWork.measure("EmojiPaletteCell.configure") { cell.configure(emoji, store: emojiImages, requester: self, thumbnails: thumbnails, glyphs: glyphImages, glyphArchive: glyphArchive, emojiStyle: emojiStyle) }
    }

    /// できたUnicodeの絵文字の画像を、それを待っているセルに入れる。
    private func glyphDidLoad(_ request: EmojiGlyphImageStore.Request, _ image: UIImage) {
        for case let cell as EmojiPaletteCell in collectionView.visibleCells {
            cell.showGlyph(image, for: request)
        }
    }

    // MARK: - グループのボタン

    /// グループのボタンの絵文字のアイコンの大きさ。
    private static let sectionIconSize: CGFloat = 22

    /// 最近使ったものは時計、検索の結果は虫めがね、カテゴリーはその先頭の絵文字の画像をアイコンにする。
    private func sectionIcon(for section: EmojiPaletteSection) -> UIImage? {
        switch section.kind {
        case .recent:
            return UIImage(systemName: "clock")
        case .searchResults:
            return UIImage(systemName: "magnifyingglass")
        case .customEmojiStatus:
            return UIImage(systemName: customStatus == .loading ? "hourglass" : "exclamationmark.triangle")
        case .personal:
            // 個人セットのカテゴリーは、Fedibirdで選んだ見出し（絵文字か、名前の先頭の1文字）をアイコンにする。
            switch section.heading {
            // scialint:disable:next fixed_font_size
            case .text(let text): return Self.icon(from: text, font: .systemFont(ofSize: Self.sectionIconSize * 0.8, weight: .medium)).withRenderingMode(.alwaysTemplate)
            // scialint:disable:next fixed_font_size
            case .emoji(.standard(let emoji)): return Self.icon(from: emoji.emoji, font: EmojiFont.font(.systemFont(ofSize: Self.sectionIconSize * 0.8), style: emojiStyle), color: UIColor.label.resolvedColor(with: traitCollection))
            case .emoji(.custom), nil: break
            }
            fallthrough
        case .uncategorized, .category:
            // 画像が届く前は空けておき、届いたら`updateSectionIcons`で入れる。
            // セルと同じ画像を読む。
            guard case .custom(let emoji) = Self.iconEmoji(of: section), let image = emojiImages.image(for: EmojiPaletteCell.choice(of: emojiImages).url(of: emoji)) else { return nil }
            return Self.icon(from: image)
        case .standard(let title):
            // Unicodeの絵文字のグループは、iOSの絵文字キーボードと同じく、SF Symbolsのアイコンにする。時計や虫めがねと同じ色で並ぶ。
            return UIImage(systemName: StandardEmojiGroup.symbolName(forTitle: title) ?? "square.grid.2x2")
        }
    }

    /// 縦横比を保って、アイコンの大きさの枠に収める。絵文字の色のまま描く。
    private static func icon(from image: UIImage) -> UIImage {
        let size = image.size
        let scale = sectionIconSize / max(size.width, size.height, 1)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: sectionIconSize, height: sectionIconSize))
        return renderer.image { _ in
            image.draw(in: CGRect(x: (sectionIconSize - fitted.width) / 2, y: (sectionIconSize - fitted.height) / 2, width: fitted.width, height: fitted.height))
        }.withRenderingMode(.alwaysOriginal)
    }

    /// アイコンにする絵文字。個人セットのカテゴリーは見出しの絵文字、ほかは先頭の絵文字。
    private static func iconEmoji(of section: EmojiPaletteSection) -> PaletteEmoji? {
        if case .emoji(let emoji) = section.heading { return emoji }
        return section.emojis.first
    }

    /// 文字を、アイコンの大きさの枠の中央に描く。グループのボタンは、Dynamic Typeによらず決まった大きさのアイコンを並べるので、
    /// `font`はその枠に合わせた大きさで渡す。
    /// - Parameter color: 絵文字グリフがなくテキストとして描かれる絵文字（Twemojiでの「©」など）の色。
    private static func icon(from string: String, font: UIFont, color: UIColor = .label) -> UIImage {
        let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: sectionIconSize, height: sectionIconSize))
        return renderer.image { _ in
            text.draw(at: CGPoint(x: (sectionIconSize - size.width) / 2, y: (sectionIconSize - size.height) / 2))
        }.withRenderingMode(.alwaysOriginal)
    }

    /// アイコンの画像が届いたグループのボタンに、アイコンを入れる。
    private func updateSectionIcons(matching urls: Set<URL>?) {
        for (index, section) in sections.enumerated() {
            // Unicodeの絵文字の見出しは、外観モードが変わったときに、文字で描かれる絵文字の色を合わせ直す。
            if urls == nil, case .emoji(.standard) = section.heading {
                reloadSectionIcon(at: index)
                continue
            }
            guard case .custom(let first) = Self.iconEmoji(of: section), section.kind != .recent, section.kind != .searchResults else { continue }
            if let urls, !first.hasImage(in: urls) { continue }
            reloadSectionIcon(at: index)
        }
    }
}


// MARK: - 肌の色

/// 肌の色の選び方。決まりはdocs/compose.mdの「絵文字の肌の色」にある。
extension EmojiPaletteView {
    /// メニューと検索欄の隣のボタンに置く絵文字の画像。メニューに文字色で塗られないよう、元の色のまま置く。
    private func glyphIcon(_ text: String, side: CGFloat) -> UIImage {
        EmojiGlyphImageStore.drawNow(EmojiGlyphImageStore.Request(
            text: text, pointSize: side * 0.8, style: emojiStyle, width: side, height: side,
            scale: traitCollection.displayScale, userInterfaceStyle: traitCollection.userInterfaceStyle
        )).withRenderingMode(.alwaysOriginal)
    }

    /// 既定の肌の色のボタン。今の既定の色の手の絵文字を出し、選択すると6色から選ぶ。
    fileprivate func updateSkinToneButton() {
        let hand = StandardEmoji(emoji: "✋", name: "", keywords: [], version: "", skinTones: .single(["✋🏻", "✋🏼", "✋🏽", "✋🏾", "✋🏿"]))
        skinToneButton.configuration?.image = glyphIcon(hand.withSkinTone(defaultSkinTone).emoji, side: 24)
        skinToneButton.accessibilityValue = defaultSkinTone.title
        skinToneButton.menu = Self.paletteMenu(EmojiSkinTone.allCases.map { tone in
            UIAction(title: tone.title, image: glyphIcon(hand.withSkinTone(tone).emoji, side: 28), state: tone == defaultSkinTone ? .on : .off) { [weak self] _ in
                self?.onDefaultSkinToneChange(tone)
            }
        })
    }

    /// 肌の色を変えられる絵文字の長押し。絵文字を持ち上げ、下に肌の色を並べる。変えられない絵文字では出さない。
    fileprivate func skinToneMenuConfiguration(for emoji: StandardEmoji) -> UIContextMenuConfiguration? {
        guard let skinTones = emoji.skinTones else { return nil }
        let current = emoji.currentSkinTones
        if skinTones.isPair {
            pairSelection = (emoji, current.first, current.second)
        }
        let style = emojiStyle
        let side = previewHeight
        return UIContextMenuConfiguration(identifier: nil, previewProvider: { [weak self] in
            let preview = EmojiGlyphPreviewController(text: emoji.emoji, style: style, side: side)
            self?.glyphPreview = preview
            return preview
        }, actionProvider: { [weak self] _ in
            guard let self else { return nil }
            return skinTones.isPair ? pairSkinToneMenu() : singleSkinToneMenu(for: emoji, current: current.first)
        })
    }

    /// 1人の絵文字。選択した色の絵文字を、その1回だけ入れる。既定の色は変えない。
    private func singleSkinToneMenu(for emoji: StandardEmoji, current: EmojiSkinTone) -> UIMenu {
        Self.paletteMenu(EmojiSkinTone.allCases.map { tone in
            let toned = emoji.withSkinTone(tone)
            return UIAction(title: tone.title, image: glyphIcon(toned.emoji, side: 28), state: tone == current ? .on : .off) { [weak self] _ in
                self?.insert(toned)
            }
        })
    }

    /// 2人の絵文字。2人それぞれの色を選んでから挿入する。色を選択してもメニューは閉じず、持ち上げたプレビュー画像を選んだ色に再描画する。
    private func pairSkinToneMenu() -> UIMenu? {
        guard let selection = pairSelection else { return nil }
        func row(_ title: String, current: EmojiSkinTone, choose: @escaping (EmojiSkinTone) -> Void) -> UIMenu {
            UIMenu(title: title, options: [.displayInline, .displayAsPalette], children: EmojiSkinTone.allCases.map { tone in
                UIAction(title: tone.title, image: glyphIcon(Self.swatch(tone), side: 28), attributes: .keepsMenuPresented, state: tone == current ? .on : .off) { _ in choose(tone) }
            })
        }
        let toned = selection.emoji.withSkinTones(selection.first, selection.second)
        return UIMenu(children: [
            row(EmojiPaletteTexts.firstPersonSkinTone, current: selection.first) { [weak self] tone in self?.choosePairTone(first: tone) },
            row(EmojiPaletteTexts.secondPersonSkinTone, current: selection.second) { [weak self] tone in self?.choosePairTone(second: tone) },
            UIAction(title: EmojiPaletteTexts.insertEmoji, image: glyphIcon(toned.emoji, side: 28)) { [weak self] _ in self?.insert(toned) },
        ])
    }

    /// 片方だけに肌の色を付けた並びはUnicodeにないので、片方を外したら2人とも外し、外れている相手には同じ色を付ける。
    private func choosePairTone(first: EmojiSkinTone? = nil, second: EmojiSkinTone? = nil) {
        guard var selection = pairSelection else { return }
        let chosen = first ?? second ?? .none
        if chosen == .none {
            selection.first = .none
            selection.second = .none
        } else {
            selection.first = first ?? (selection.first == .none ? chosen : selection.first)
            selection.second = second ?? (selection.second == .none ? chosen : selection.second)
        }
        pairSelection = selection
        glyphPreview?.text = selection.emoji.withSkinTones(selection.first, selection.second).emoji
        collectionView.contextMenuInteraction?.updateVisibleMenu { [weak self] menu in self?.pairSkinToneMenu() ?? menu }
    }

    /// 色を横に並べるだけのメニュー。並べる段はルートに置かず、ルートの中に入れる。
    /// Macでは、ルートを`.displayAsPalette`にしたメニューは表示されずに終わり、UIKitがそのメニューを閉じ終えていない扱いのまま残すため、
    /// アプリを終えるまでどのメニューも出なくなる。
    private static func paletteMenu(_ children: [UIMenuElement]) -> UIMenu {
        UIMenu(children: [UIMenu(options: [.displayInline, .displayAsPalette], children: children)])
    }

    /// 肌の色の見本。肌の色の修飾だけを描くと、その色の四角になる。色なしは、絵文字の書体の既定の色に近い手で示す。
    private static func swatch(_ tone: EmojiSkinTone) -> String {
        switch tone {
        case .none: "✋"
        case .light: "✋🏻"
        case .mediumLight: "✋🏼"
        case .medium: "✋🏽"
        case .mediumDark: "✋🏾"
        case .dark: "✋🏿"
        }
    }

    private func insert(_ emoji: StandardEmoji) {
        playInputFeedback()
        onSelect(.standard(emoji))
    }

    /// 絵文字を入れたときと削除キーを選択したときに、入力音を鳴らしてハプティクスを返す。決まりはdocs/compose.mdの「入れ方」にある。
    private func playInputFeedback() {
        UIDevice.current.playInputClick()
        let intensity = AppDependencies.tuning.value(of: TuningCatalog.composeEmojiPaletteHapticIntensity)
        guard intensity > 0 else { return }
        UIImpactFeedbackGenerator(style: .light, view: self).impactOccurred(intensity: intensity)
    }
}

/// パレットで長押ししたUnicodeの絵文字を、大きく見せる。
final class EmojiGlyphPreviewController: UIViewController {
    var text: String {
        didSet { draw() }
    }

    private let style: EmojiStyle
    private let side: CGFloat
    private let imageView = UIImageView()
    private static let padding: CGFloat = 16

    init(text: String, style: EmojiStyle, side: CGFloat) {
        self.text = text
        self.style = style
        self.side = side
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: side + Self.padding * 2, height: side + Self.padding * 2)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        imageView.contentMode = .center
        view.addSubview(imageView)
        draw()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        imageView.frame = view.bounds
    }

    private func draw() {
        guard isViewLoaded else { return }
        imageView.image = EmojiGlyphImageStore.drawNow(EmojiGlyphImageStore.Request(
            text: text, pointSize: side * 0.8, style: style, width: side, height: side,
            scale: traitCollection.displayScale, userInterfaceStyle: traitCollection.userInterfaceStyle
        ))
    }
}

/// パレットで長押ししたカスタム絵文字を、大きく見せる。パレットと同じく、設定によらず動かす。
final class EmojiPalettePreviewController: UIViewController {
    private let emoji: ServerEmoji
    private let store: EmojiImageStore<UIImage>
    /// 大きいサイズで再読み込みし終えた通知を受け取る、ストアのコールバック先の所有者。パレットが受けて、このプレビューに渡す（`imagesDidLoad`）。
    private weak var requester: AnyObject?
    private let height: CGFloat
    private let maxWidth: CGFloat
    private let imageView = EmojiImageView(frame: .zero)
    private static let padding: CGFloat = 16

    init(emoji: ServerEmoji, store: EmojiImageStore<UIImage>, requester: AnyObject, height: CGFloat, maxWidth: CGFloat) {
        self.emoji = emoji
        self.store = store
        self.requester = requester
        self.height = height
        self.maxWidth = maxWidth
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        view.addSubview(imageView)
        // 使う人が長押しして開いたので、前に読めなかった画像も間隔を待たずに再読み込みする。
        loadImages(retriesNow: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        imageView.frame = view.bounds.insetBy(dx: Self.padding, dy: Self.padding)
    }

    func imagesDidLoad(_ urls: Set<URL>) {
        guard urls.contains(emoji.url) || urls.contains(emoji.staticUrl) else { return }
        loadImages(retriesNow: false)
    }

    /// 持っている画像で描き、描く高さに足りなければ再読み込みさせる。届いたら`imagesDidLoad`で再描画する。
    private func loadImages(retriesNow: Bool) {
        let choice = EmojiPaletteCell.choice(of: store)
        let url = choice.url(of: emoji)
        // 縦横比は、持っている画像から知る。まだなければサーバーが返したものを使い、どちらもなければ正方形にする。
        let known = store.image(for: url, retriesNow: retriesNow, requester: requester)
        let aspectRatio: CGFloat = if let size = known?.size, size.height > 0 {
            size.width / size.height
        } else {
            emoji.aspectRatio.map { CGFloat($0) } ?? 1
        }
        let size = Self.contentSize(aspectRatio: aspectRatio, height: height, maxWidth: maxWidth)
        // 横長の絵文字は幅に収めて縮小するので、縮小後の高さで読み込む。縮小前の高さで読み込むと、描画サイズの何倍もの画素を展開する。
        let pixelHeight = RichTextRenderer.pixelHeight(of: size.height - Self.padding * 2, scale: traitCollection.displayScale)
        imageView.stillImage = store.image(for: url, pixelHeight: pixelHeight, retriesNow: retriesNow, requester: requester)
        imageView.animation = choice.animationURL(of: emoji).flatMap { store.animation(for: $0, pixelHeight: pixelHeight, requester: requester) }
        preferredContentSize = size
    }

    /// 絵文字を`height`の高さで描くときのサイズ。幅が`maxWidth`を超える横長の絵文字は、幅を`maxWidth`に収めて高さを縮小する。
    static func contentSize(aspectRatio: CGFloat, height: CGFloat, maxWidth: CGFloat) -> CGSize {
        let width = height * aspectRatio
        let scale = min(1, max(1, maxWidth - padding * 2) / max(1, width))
        return CGSize(width: (width * scale).rounded() + padding * 2, height: (height * scale).rounded() + padding * 2)
    }
}

/// パレットの絵文字1つ。
final class EmojiPaletteCell: PalettePickerCell {
    static let reuseIdentifier = "EmojiPaletteCell"
    private let imageView = EmojiImageView(frame: .zero)
    /// Unicodeの絵文字を、文字として描いた画像で出す。
    private let glyphView = EmojiPaletteGlyphView()
    /// 画像ができるのを待っているUnicodeの絵文字。
    private var glyphRequest: EmojiGlyphImageStore.Request?
    /// 最後に組み立てた絵文字と枠の大きさ。届くのを待たずに、描く画像がそろっていたときだけ持つ（`isShowingFinalImage`）。
    private var finalImage: (emoji: PaletteEmoji, size: CGSize)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(imageView)
        contentView.addSubview(glyphView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = Self.imageInset(in: contentView.bounds.size)
        imageView.frame = contentView.bounds.insetBy(dx: inset, dy: inset)
        glyphView.frame = imageView.frame
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        finalImage = nil
    }

    /// `emoji`を今の枠の大きさで、描く画像がそろった状態で組み立て済みか。サムネイルや読み込み中の画像で描いていれば、届いた画像で組み立て直すのでfalse。
    func isShowingFinalImage(of emoji: PaletteEmoji) -> Bool {
        finalImage.map { $0.emoji == emoji && $0.size == bounds.size } ?? false
    }

    /// 横長の絵文字はマスを横に足して幅が変わるので、余白は高さから決める。
    private static func imageInset(in size: CGSize) -> CGFloat {
        round(size.height * EmojiPaletteGrid.imageInsetFraction)
    }

    /// 絵文字を描く領域の高さ。
    private static func imageSide(in size: CGSize) -> CGFloat {
        size.height - imageInset(in: size) * 2
    }

    /// パレットが読む画像。設定によらず動かすので、元の画像を読む。
    /// 端末の設定が動く画像を許さないときも元の画像を読み、`EmojiImageView`が動かさずに描く。開いている間に端末の設定が変わったら、再読み込みせずに動かせる。
    static func choice(of store: EmojiImageStore<UIImage>) -> EmojiImageChoice {
        store.choice(animates: true)
    }

    /// カスタム絵文字は、「カスタム絵文字のアニメーションを再生する」の設定によらず動かす。
    /// 静止画がメモリになければ、届くまでサムネイルで描き、届いたら差し替える（`reconfigureVisibleCells`）。
    /// - Parameter requester: 大きいサイズで再読み込みし終えた通知を受け取る、ストアのコールバック先の所有者（パレット）。
    func configure(_ emoji: PaletteEmoji, store: EmojiImageStore<UIImage>, requester: AnyObject, thumbnails: EmojiThumbnails, glyphs: EmojiGlyphImageStore, glyphArchive: EmojiGlyphArchive, emojiStyle: EmojiStyle) {
        switch emoji {
        case .custom(let custom):
            glyphView.isHidden = true
            glyphView.image = nil
            glyphRequest = nil
            imageView.isHidden = false
            // 枠を大きくしたときは、描く高さで読む。既定の枠（48pt）は既定の高さの1.1倍以内なので、再読み込みしない。
            let pixelHeight = RichTextRenderer.pixelHeight(of: Self.imageSide(in: bounds.size), scale: traitCollection.displayScale)
            // アニメーション再生するため元の画像だけを読み込み、静止画の絵文字もその最初のフレームで描く。
            let choice = Self.choice(of: store)
            let url = choice.url(of: custom)
            let still = store.image(for: url, pixelHeight: pixelHeight, requester: requester)
            imageView.stillImage = still ?? thumbnails.image(for: url).map { UIImage(cgImage: $0) }
            let animationURL = choice.animationURL(of: custom)
            imageView.animation = animationURL.flatMap { store.animation(for: $0, pixelHeight: pixelHeight, requester: requester) }
            accessibilityLabel = custom.shortcode
            accessibilityValue = nil
            // 高く再読み込みしている途中の画像も、届いたら組み立て直すので、描く高さに足りているときだけそろったとみなす。
            let coversHeight = still.map { Double($0.size.height * $0.scale) * EmojiImageStore<UIImage>.upscaleTolerance >= Double(pixelHeight) } ?? false
            // アニメーションも、描画する高さに足りるフレームか、静止画と分かったときだけそろったとみなす。読めなかったときは、再読み込みのコールバックで組み立て直す。
            let animationIsFinal = animationURL.map { url in
                imageView.animation.map { Double($0.image.frameHeight) * EmojiImageStore<UIImage>.upscaleTolerance >= Double(pixelHeight) } ?? store.isKnownStill(url)
            } ?? true
            let isFinal = coversHeight && animationIsFinal
            finalImage = isFinal ? (emoji, bounds.size) : nil
        case .standard(let standard):
            imageView.isHidden = true
            imageView.stillImage = nil
            imageView.animation = nil
            glyphView.isHidden = false
            // 名前は肌の色を付けても同じなので、色違いを読み上げで区別できるよう、肌の色を値に置く。
            accessibilityLabel = standard.name
            accessibilityValue = standard.skinToneDescription
            let geometry = Self.glyphGeometry(cellSize: bounds.size, scale: traitCollection.displayScale, style: emojiStyle)
            let request = EmojiGlyphImageStore.Request(
                text: standard.emoji,
                pointSize: geometry.pointSize,
                style: geometry.style,
                width: geometry.width,
                height: geometry.height,
                scale: geometry.scale,
                userInterfaceStyle: traitCollection.userInterfaceStyle
            )
            guard request != glyphRequest || glyphView.image == nil else { break }
            glyphRequest = request
            let glyph = Self.glyphImage(for: request, glyphs: glyphs, archive: glyphArchive)
            glyphView.image = glyph.image
            finalImage = glyph.isFinal ? (emoji, bounds.size) : nil
        }
    }

    /// `cellSize`のマスに、Unicodeの絵文字を描く大きさ。
    static func glyphGeometry(cellSize: CGSize, scale: CGFloat, style: EmojiStyle) -> EmojiGlyphArchive.Geometry {
        EmojiGlyphArchive.Geometry(
            // 絵文字のフォントサイズは、枠いっぱいの画像と同じくらいに見えるよう、枠の高さより少し小さくする。
            // テキストではなくカスタム絵文字の画像と並べる画像として描くため、Dynamic Typeではなく枠の大きさで決める。
            pointSize: max(cellSize.height, 32) * 0.58,
            width: cellSize.width - imageInset(in: cellSize) * 2,
            height: imageSide(in: cellSize),
            scale: scale,
            style: style,
            systemVersion: EmojiGlyphArchive.systemVersion
        )
    }

    /// Unicodeの絵文字の画像。端末に置いた描く大きさの画像があればそれを、なければメモリの画像を使い、どちらもなければ、
    /// メモリの画像を作らせて、届くまで端末に置いた小さい画像で描く（docs/animated-custom-emoji.mdの「Unicodeの絵文字の画像」）。
    /// 端末に置いた画像のうち形だけのものは、テンプレートの画像にして、今のモードの文字の色で描く（`EmojiPaletteGlyphView`）。
    /// `isFinal`は、描く大きさの画像か。端末に置いた小さい画像で描いているか、まだ画像がなければfalse。
    private static func glyphImage(for request: EmojiGlyphImageStore.Request, glyphs: EmojiGlyphImageStore, archive: EmojiGlyphArchive) -> (image: UIImage?, isFinal: Bool) {
        let geometry = EmojiGlyphArchive.Geometry(
            pointSize: request.pointSize, width: request.width, height: request.height, scale: request.scale, style: request.style, systemVersion: EmojiGlyphArchive.systemVersion
        )
        archive.use(geometry)
        let stored = archive.glyph(for: request.text, geometry: geometry)
        func image(_ glyph: EmojiGlyphArchive.Glyph) -> UIImage {
            // 小さい画像も、描く大きさの画像と同じポイントの大きさで描く。
            let image = UIImage(cgImage: glyph.image, scale: CGFloat(glyph.image.height) / request.height, orientation: .up)
            return glyph.isShape ? image.withRenderingMode(.alwaysTemplate) : image
        }
        if let stored, stored.isFull {
            return (image(stored), true)
        }
        if let rendered = glyphs.image(for: request) {
            return (rendered, true)
        }
        return (stored.map(image), false)
    }

    func showGlyph(_ image: UIImage, for request: EmojiGlyphImageStore.Request) {
        guard request == glyphRequest else { return }
        glyphView.image = image
    }
}

/// パレットのUnicodeの絵文字の画像を、枠の中央に元の大きさで描く。テンプレートの画像は、今のモードの文字の色で塗る。
/// `UIImageView`は画像を入れるたびに、ビューの特性に合わせた画像を作り直す（`imageWithConfiguration`）ので、グループのボタンで遠くへ移る間に毎フレーム50個ほど入れ替えると、
/// それだけでSE3の1フレームの数msを使っていた。レイヤーに画像を直接設定して、作り直しを避ける。
final class EmojiPaletteGlyphView: UIView {
    var image: UIImage? {
        didSet {
            guard image !== oldValue else { return }
            update()
        }
    }

    /// テンプレート画像のマスク形状。背景を文字の色で塗り、この形で切り抜く。
    private let shape = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.contentsGravity = .center
        shape.layer.contentsGravity = .center
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shape.frame = bounds
    }

    private func update() {
        let isTemplate = image?.renderingMode == .alwaysTemplate
        let target = isTemplate ? shape.layer : layer
        let other = isTemplate ? layer : shape.layer
        other.contents = nil
        target.contents = image?.cgImage
        target.contentsScale = image?.scale ?? 1
        backgroundColor = isTemplate ? .label : nil
        mask = isTemplate ? shape : nil
    }
}


/// カスタム絵文字のリストを読んでいる間か、読めなかったときに、カスタム絵文字の場所に置く段。読めなかったときは、文言の下に、選択すると再読み込みするボタンを添える。
private final class EmojiPaletteStatusCell: UICollectionViewCell {
    static let reuseIdentifier = "EmojiPaletteStatusCell"
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()
    private let retryButton = UIButton(configuration: .tinted())
    private var onRetry: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.textAlignment = .center
        retryButton.configuration?.title = EmojiPaletteTexts.retry
        retryButton.addAction(UIAction { [weak self] _ in self?.onRetry() }, for: .primaryActionTriggered)
        // 読み込み中はインジケーターと文言を横に、失敗は文言の下に再読み込みするボタンを置く。カスタム絵文字の中身の代わりに出すので、タイムラインが空のときやタイムラインの失敗と同じく中央にそろえる。
        let message = UIStackView(arrangedSubviews: [spinner, label])
        message.alignment = .center
        message.spacing = 8
        let stack = UIStackView(arrangedSubviews: [message, retryButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            // 縦に並べると、行の幅に合わせて文言を折り返す。
            message.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(_ status: EmojiPaletteView.CustomEmojiStatus, onRetry: @escaping () -> Void) {
        self.onRetry = onRetry
        switch status {
        case .loading:
            spinner.startAnimating()
            spinner.isHidden = false
            label.text = EmojiPaletteTexts.loadingCustomEmojis
            retryButton.isHidden = true
        case .failed(let reason):
            spinner.stopAnimating()
            spinner.isHidden = true
            // カスタム絵文字のリスト（`api/v1/custom_emojis`）はログインなしで読めるので、401にはならない。
            label.text = FailureText.withoutLogIn(reason)
            retryButton.isHidden = false
        }
    }
}
