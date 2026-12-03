import SciaCore
import UIKit

/// グループに分けたマスから1つを選ばせるピッカーの骨格。絵文字ピッカー（`EmojiPaletteView`）とアイコンのピッカー（`SymbolPickerView`）が派生させる。
/// 決まりはdocs/symbol-picker.mdの「共通の骨格」にある。
///
/// 上に検索欄、真ん中にマス、下の段にグループへ飛ぶボタンを置く。下の段は、検索欄にキーボードを出している間だけキーボードに沿う枠に付け、キーボードの上に来る。
/// マスのリストは検索欄と下の段の裏まで伸ばし、重なった上下の端をシステムにぼかさせる。
/// キーボードを出していないときは、iOSのキーボードの地球儀の段と同じく、ホームインジケーターの場所まで下げる。
/// マスは、幅に入るだけの列に左から右、上から下へ並べて縦にスクロールし、グループごとに見出しを付ける。
///
/// マスに何を描くか、グループのボタンのアイコン、選んだときに何をするかは、派生させた側が、下の「派生させた側が決めること」のメソッドで決める。
class PalettePickerView: UIView, UIInputViewAudioFeedback {
    /// 骨格が並べるグループ。マスの中身は持たず、見分けるためのキーだけを持つ。
    struct Section {
        let id: SectionID
        let title: String
        /// マスごとに、そのグループの中で重ならないキー。
        let itemKeys: [String]
    }

    /// グループを見分ける値。派生させた側のグループの種類を包む。
    struct SectionID: Hashable, Sendable {
        private let value: any Hashable & Sendable

        init(_ value: some Hashable & Sendable) {
            self.value = value
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            AnyHashable(lhs.value) == AnyHashable(rhs.value)
        }

        func hash(into hasher: inout Hasher) {
            AnyHashable(value).hash(into: &hasher)
        }
    }

    struct Item: Hashable, Sendable {
        let section: SectionID
        let key: String
    }

    /// スクロールの記録と、処理の時間の計測に書く名前。
    struct DiagnosticNames {
        /// `FrameWork.measure`に書くピッカーの名前。
        let view: String
        /// `FrameWork.measure`に書く、マスのリストの名前。
        let list: String
        /// スクロールの記録に書く画面の名前。
        let scrollScreen: String
        /// グループのボタンで移ったときの、スクロールの記録に書く画面の名前。指のスクロールと分けて読めるようにする。
        let sectionJumpScreen: String
    }

    /// 検索語が変わった。
    var onQueryChange: () -> Void = {}
    /// 検索欄でReturnを押した。
    var onSearchSubmit: () -> Void = {}
    /// ピッカーを載せているシートを閉じる。メニューから、シートの上に重ねない画面（設定、ブラウザ）へ移るときに使う。載せたシートが入れる。
    var closeSheet: () -> Void = {}

    /// マスのリストの上下の端の効果を、検索欄の下端と下の段の上端ではっきり区切る（`.hard`）か、やわらかくぼかす（`.soft`）か。
    var hardEdgeEffect = false {
        didSet { updateEdgeEffectStyle() }
    }

    /// 下の段の高さ。HIGの勧める44ptに届かなくても、ヒット領域が狭くて困る操作ではないため、マスのリストの広さと見比べて決める。
    var barHeight: CGFloat = 38 {
        didSet {
            guard barHeight != oldValue else { return }
            sectionBarHeight.constant = barHeight
            bottomAccessoryHeight?.constant = barHeight
            updateBottomInset()
        }
    }

    /// 下の段と、シートの下端（キーボードを出していればキーボードの上端）との間。
    /// 下げすぎると、グループのボタンを横にスワイプする指がホームインジケーターの操作に取られ、横にスクロールできなかった。
    private let barBottomInset = CGFloat(SpacingScale.s3)

    var cellSize: CGFloat = 48 {
        didSet {
            guard cellSize != oldValue else { return }
            collectionView.collectionViewLayout.invalidateLayout()
            // マスの中身の大きさは、組み立てたときの枠で決まるので、新しい枠で組み立て直す。
            collectionView.layoutIfNeeded()
            reconfigureAllCells()
        }
    }

    /// 打った検索語。前後の空白は除く。
    var query: String {
        (searchField.text ?? "").trimmingCharacters(in: .whitespaces)
    }

    let searchField = UISearchTextField()
    var mediaTime: () -> CFTimeInterval = AppDependencies.mediaTime
    private(set) lazy var collectionView: UICollectionView = PalettePickerCollectionView(frame: .zero, collectionViewLayout: makeLayout(), measureName: names.list)
    /// 並べているグループ。
    private(set) var pickerSections: [Section] = []
    private let names: DiagnosticNames
    /// スクロールの間に落ちたフレームと、そのフレームに使った処理を数える。違和感レポートで、ピッカーのスクロールの重さを読むため。
    private let scrollHitches = ScrollHitchMonitor()
    private var scrollStart: (offset: CGFloat, time: CFTimeInterval, screen: String)?
    #if DEBUG
    /// `scia-debug://emoji-palette/section`で動かした移動が終わったときに、落ちたフレームと、そのフレームに使った処理を渡す。
    private var debugJumpCompletion: ((HitchCounter.Summary, FrameWorkTally, (layouts: [Double], configures: [Double])) -> Void)?
    #endif
    private lazy var dataSource = makeDataSource()
    /// 検索欄の入れ物。マスのリストの上端に重ね、リストの端の効果を、検索欄の形に合わせて描かせる。
    private let topBar = UIView()
    /// 下の段の入れ物。マスのリストの下端に重ね、リストの端の効果を、この中のボタンの形に合わせて描かせる。
    private let bottomBar = UIView()
    private let sectionBar = UIScrollView()
    private let sectionStack = UIStackView()
    private var sectionButtons: [UIButton] = []
    private var selectedSectionIndex: Int?
    /// 検索欄の右に置く部品。
    private let searchAccessory: UIView?
    /// 下の段の右に置く部品。
    private let bottomAccessory: UIView?
    private lazy var sectionBarHeight = sectionBar.heightAnchor.constraint(equalToConstant: barHeight)
    private lazy var bottomAccessoryHeight = bottomAccessory?.heightAnchor.constraint(equalToConstant: barHeight)
    /// 角の半径に合わせて左右を内側に寄せた枠。
    private lazy var cornerAdaptedGuide = layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
    private lazy var sectionBarBottom = sectionBar.bottomAnchor.constraint(equalTo: keyboardEdge.topAnchor, constant: -barBottomInset)
    /// 下の段とマスのリストの下端を付ける枠。ふだんはシートの下端に置き、検索欄にキーボードを出している間だけキーボードに沿わせる。
    /// いつもキーボードに沿わせると、プロフィールの編集で入力欄のキーボードを下げながらシートを出したとき、キーボードに沿う枠の上端がシートの上がる間ずっと下端から約40pt上に残り、下がりきってから一度に下端へ移るので、下の段がマスのリストに重なってから落ちて見えた。
    private let keyboardEdge = UILayoutGuide()
    private lazy var keyboardEdgeAtBottom = keyboardEdge.topAnchor.constraint(equalTo: bottomAnchor)
    private lazy var keyboardEdgeAtKeyboard = keyboardEdge.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor)
    private let statusLabel = UILabel()

    /// 上下の部品の高さと間隔。
    /// シートの上端から検索欄の上端までの間。上の掴み（シートの上端から5ptほどの位置にある高さ5ptの棒）との間を数pt残す。
    private static let topInset: CGFloat = 15
    static let searchRowHeight: CGFloat = 36
    private static let gridSpacing: CGFloat = 6
    private static let headerHeight: CGFloat = 28
    private static let fallbackReuseIdentifier = "PalettePickerFallbackCell"

    /// - Parameters:
    ///   - searchAccessory: 検索欄の右に置く、高さと幅が検索欄の高さの部品。
    ///   - bottomAccessory: 下の段の右に置く、高さが下の段の部品。
    init(names: DiagnosticNames, searchAccessory: UIView? = nil, bottomAccessory: UIView? = nil) {
        self.names = names
        self.searchAccessory = searchAccessory
        self.bottomAccessory = bottomAccessory
        super.init(frame: .zero)
        configureViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// タップしたときに、システムのキーボードと同じクリック音を鳴らす。
    var enableInputClicksWhenVisible: Bool { true }

    // MARK: - 派生させた側が決めること

    /// マスのセル。派生させた側が登録したセルを組み立てて返す。
    func cell(for item: Item, at indexPath: IndexPath, in collectionView: UICollectionView) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: Self.fallbackReuseIdentifier, for: indexPath)
    }

    /// グループを、マスに分けず、横幅いっぱいの1行で並べるか。
    func isFullWidthRow(section index: Int) -> Bool {
        false
    }

    /// グループのマスごとに、横に使うマスの数。
    func spans(inSection index: Int) -> [Int] {
        guard pickerSections.indices.contains(index) else { return [] }
        return Array(repeating: 1, count: pickerSections[index].itemKeys.count)
    }

    /// グループのボタンのアイコン。
    func sectionIcon(at index: Int) -> UIImage? {
        nil
    }

    func didSelectItem(at indexPath: IndexPath) {}

    /// セルが画面に入る直前に呼ぶ。
    func willDisplay(_ cell: UICollectionViewCell, at indexPath: IndexPath) {}

    /// 長押しで出すメニュー。nilなら出さない。
    func contextMenuConfiguration(forItemAt indexPath: IndexPath) -> UIContextMenuConfiguration? {
        nil
    }

    func contextMenuWillEnd() {}

    /// すべてのマスを再描画する。枠の大きさのように、組み立てたセルすべてに関わる設定を変えたときに使う。
    func reconfigureAllCells() {
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - 派生させた側から使うもの

    /// 検索語を消して、グループごとの並びに戻す。
    func clearQuery() {
        searchField.text = ""
    }

    /// グループを並べ替える。セルを組み立てる前に、派生させた側の中身も新しいものにしておく。
    /// - Parameters:
    ///   - statusText: マスの代わりに、検索欄と下の段の間の真ん中に出す文言（空、見つからない）。nilなら出さない。
    ///   - isSearchResults: 検索の結果を並べるか。
    func setSections(_ sections: [Section], statusText: String?, isSearchResults: Bool) {
        let wasSearchResults = showsSearchResults
        showsSearchResults = isSearchResults
        pickerSections = sections
        statusLabel.text = statusText
        statusLabel.isHidden = statusText == nil
        applySnapshot()
        rebuildSectionButtons()
        // 打つたびに結果が変わるので、先頭に戻す。検索をやめてグループごとの並びに戻ったときも先頭から見せる。
        if isSearchResults || wasSearchResults {
            scrollToTop()
        }
    }

    private var showsSearchResults = false

    func reconfigureItems(_ items: [Item]) {
        guard !items.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// グループの並びを変えずに、マスの並べ方（横に使うマスの数）を変えたときに呼ぶ。
    func invalidateLayout() {
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// グループのボタンのアイコンを、`sectionIcon(at:)`から入れ直す。
    func reloadSectionIcon(at index: Int) {
        guard sectionButtons.indices.contains(index) else { return }
        let button = sectionButtons[index]
        button.configuration?.image = sectionIcon(at: index)
        button.largeContentImage = button.configuration?.image
    }

    // MARK: - 組み立て

    private func updateEdgeEffectStyle() {
        let style: UIScrollEdgeEffect.Style = hardEdgeEffect ? .hard : .soft
        collectionView.topEdgeEffect.style = style
        collectionView.bottomEdgeEffect.style = style
    }

    /// マスのリストの上に、検索欄の分の余白を足す。いちばん上の見出しが検索欄の下から始まるようにするため。
    private static let topContentInset = topInset + searchRowHeight + gridSpacing

    /// マスのリストの下に、下の段の分の余白を足す。いちばん下のマスも下の段より上まで送れるようにするため。
    private func updateBottomInset() {
        collectionView.contentInset.bottom = barHeight + barBottomInset
        collectionView.verticalScrollIndicatorInsets.bottom = barHeight + barBottomInset
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateSectionBarInsets()
    }

    /// シートに載せたときは、検索欄にキーボードを出していなければシートの下端に置く。前に検索したまま閉じても、ほかの入力欄のキーボードに付いて動かさないため。
    override func didMoveToWindow() {
        super.didMoveToWindow()
        // スクロールの途中でシートが閉じると、止まりの通知を受けずに終わる。
        guard window != nil else { return recordScroll() }
        setFollowsKeyboard(searchField.isFirstResponder)
    }

    @objc private func keyboardDidHide(_ notification: Notification) {
        guard !searchField.isFirstResponder else { return }
        setFollowsKeyboard(false)
    }

    private func setFollowsKeyboard(_ follows: Bool) {
        guard keyboardEdgeAtKeyboard.isActive != follows else { return }
        // 外してから付ける。両方を同時に有効にすると、満たせない制約になる。
        if follows {
            keyboardEdgeAtBottom.isActive = false
            keyboardEdgeAtKeyboard.isActive = true
        } else {
            keyboardEdgeAtKeyboard.isActive = false
            keyboardEdgeAtBottom.isActive = true
        }
    }

    /// 最初のグループのボタンを、角の半径に合わせて内側に寄せた位置に置く。左端にいるときは、余白が変わっても左端にとどめる。
    /// 下の段の右に部品を置かないときは、最後のボタンも同じく内側に寄せる。
    private func updateSectionBarInsets() {
        let trailingInset = bounds.maxX - cornerAdaptedGuide.layoutFrame.maxX + 8
        if bottomAccessory == nil, sectionBar.contentInset.right != trailingInset {
            sectionBar.contentInset.right = trailingInset
        }
        let inset = cornerAdaptedGuide.layoutFrame.minX + 8
        guard sectionBar.contentInset.left != inset else { return }
        let wasAtStart = sectionBar.contentOffset.x <= -sectionBar.contentInset.left
        sectionBar.contentInset.left = inset
        if wasAtStart {
            sectionBar.contentOffset.x = -inset
        }
    }

    private func configureViews() {
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.autocapitalizationType = .none
        searchField.autocorrectionType = .no
        searchField.spellCheckingType = .no
        searchField.smartInsertDeleteType = .offOnMac
        searchField.returnKeyType = .done
        searchField.delegate = self
        searchField.addAction(UIAction { [weak self] _ in self?.onQueryChange() }, for: .editingChanged)
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(searchField)
        if let searchAccessory {
            searchAccessory.translatesAutoresizingMaskIntoConstraints = false
            topBar.addSubview(searchAccessory)
        }

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: Self.fallbackReuseIdentifier)
        collectionView.register(PalettePickerHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: PalettePickerHeader.reuseIdentifier)
        addSubview(collectionView)
        // マスのリストを検索欄の裏まで伸ばし、下の段と同じく、重なった端をシステムにぼかさせる。
        let topEdgeInteraction = UIScrollEdgeElementContainerInteraction()
        topEdgeInteraction.scrollView = collectionView
        topEdgeInteraction.edge = .top
        topBar.addInteraction(topEdgeInteraction)
        addSubview(topBar)

        sectionBar.translatesAutoresizingMaskIntoConstraints = false
        sectionBar.showsHorizontalScrollIndicator = false
        sectionStack.translatesAutoresizingMaskIntoConstraints = false
        sectionStack.axis = .horizontal
        sectionStack.spacing = 2
        sectionBar.addSubview(sectionStack)
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(sectionBar)
        // マスのリストを下の段の裏まで伸ばし、重なった端をシステムにぼかさせる。iOS 26のバーの下をタイムラインが流れるときと同じ見え方にするため。
        let edgeInteraction = UIScrollEdgeElementContainerInteraction()
        edgeInteraction.scrollView = collectionView
        edgeInteraction.edge = .bottom
        bottomBar.addInteraction(edgeInteraction)
        addSubview(bottomBar)
        if let bottomAccessory {
            bottomAccessory.translatesAutoresizingMaskIntoConstraints = false
            bottomBar.addSubview(bottomAccessory)
        }

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true
        let status = UIStackView(arrangedSubviews: [statusLabel])
        status.translatesAutoresizingMaskIntoConstraints = false
        status.axis = .vertical
        status.alignment = .center
        status.spacing = 8
        addSubview(status)
        // 検索をやめてキーボードが下がりきったら、シートの下端に戻す。下がる間はキーボードに付いて動かす。
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidHide(_:)), name: UIResponder.keyboardDidHideNotification, object: nil)

        // キーボードを出していないとき、キーボードに沿う枠の上端を、下のセーフエリアの上ではなく下端にする。
        // セーフエリアの上に置くと、下の段の下にホームインジケーターの分（34pt）の空きができ、iOSのキーボードより高く見えたため。
        keyboardLayoutGuide.usesBottomSafeArea = false
        updateEdgeEffectStyle()
        collectionView.contentInset.top = Self.topContentInset
        collectionView.verticalScrollIndicatorInsets.top = Self.topContentInset
        updateBottomInset()
        // 検索欄と下の段の間。マスのリストの中身が見える場所で、空や見つからないことの文言をこの真ん中に置く。
        let visibleArea = UILayoutGuide()
        addLayoutGuide(visibleArea)
        addLayoutGuide(keyboardEdge)
        NSLayoutConstraint.activate([
            keyboardEdge.leadingAnchor.constraint(equalTo: leadingAnchor),
            keyboardEdge.trailingAnchor.constraint(equalTo: trailingAnchor),
            keyboardEdge.heightAnchor.constraint(equalToConstant: 0),
            keyboardEdgeAtBottom,
            topBar.topAnchor.constraint(equalTo: topAnchor),
            topBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            topBar.bottomAnchor.constraint(equalTo: searchField.bottomAnchor),
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: Self.topInset),
            searchField.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 16),
            searchField.heightAnchor.constraint(equalToConstant: Self.searchRowHeight),
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            // マスのリストと下の段の間は空けない。空けると、どちらにも当たらずにタップしても反応しない帯ができる。
            // マスのリストは下の段の裏まで伸ばす。下の段の分の余白を足し、いちばん下のマスも下の段より上まで送れるようにする。
            collectionView.bottomAnchor.constraint(equalTo: keyboardEdge.topAnchor),
            bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBar.topAnchor.constraint(equalTo: sectionBar.topAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: keyboardEdge.topAnchor),
            // グループのボタンは、シートの左端からスクロールさせる。角の半径に合わせた位置で切ると、送ったボタンがシートの端より手前でまっすぐ切れて見えたため。
            // 最初のボタンの位置は、中身の前の余白で角の半径に合わせる（`layoutSubviews`）。
            sectionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            // 検索欄にキーボードを出したら、その上に来る。出していなければ、iOSのキーボードの地球儀の段と同じく、ホームインジケーターの場所まで下げる。
            sectionBarBottom,
            sectionBarHeight,
            sectionStack.topAnchor.constraint(equalTo: sectionBar.contentLayoutGuide.topAnchor),
            sectionStack.bottomAnchor.constraint(equalTo: sectionBar.contentLayoutGuide.bottomAnchor),
            sectionStack.leadingAnchor.constraint(equalTo: sectionBar.contentLayoutGuide.leadingAnchor),
            sectionStack.trailingAnchor.constraint(equalTo: sectionBar.contentLayoutGuide.trailingAnchor),
            sectionStack.heightAnchor.constraint(equalTo: sectionBar.frameLayoutGuide.heightAnchor),
            visibleArea.topAnchor.constraint(equalTo: searchField.bottomAnchor),
            visibleArea.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            status.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: visibleArea.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 24),
            status.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -24),
            // 中央に揃えたスタックの中では、複数行の文言が短い幅で折り返されるので、幅を揃える。
            statusLabel.widthAnchor.constraint(equalTo: status.widthAnchor),
        ])
        if let searchAccessory {
            NSLayoutConstraint.activate([
                searchField.trailingAnchor.constraint(equalTo: searchAccessory.leadingAnchor, constant: -8),
                searchAccessory.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16),
                searchAccessory.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
                searchAccessory.widthAnchor.constraint(equalToConstant: Self.searchRowHeight),
                searchAccessory.heightAnchor.constraint(equalToConstant: Self.searchRowHeight),
            ])
        } else {
            searchField.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16).isActive = true
        }
        if let bottomAccessory, let bottomAccessoryHeight {
            // 下の段の部品はシートの角の丸い部分に近いので、角の半径に合わせて左右を内側に寄せた枠に付ける。
            NSLayoutConstraint.activate([
                sectionBar.trailingAnchor.constraint(equalTo: bottomAccessory.leadingAnchor, constant: -4),
                bottomAccessory.trailingAnchor.constraint(equalTo: cornerAdaptedGuide.trailingAnchor, constant: -8),
                bottomAccessory.centerYAnchor.constraint(equalTo: sectionBar.centerYAnchor),
                bottomAccessory.widthAnchor.constraint(equalToConstant: 52),
                bottomAccessoryHeight,
            ])
        } else {
            sectionBar.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        }
    }

    /// グループごとに、幅に入るだけの列に、左から右、上から下へ詰める。
    private func makeLayout() -> UICollectionViewLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 8
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            let size = self?.cellSize ?? 48
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(Self.headerHeight)),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            if let self, isFullWidthRow(section: index) {
                let row = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)), subitems: [row])
                let section = NSCollectionLayoutSection(group: group)
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
                section.boundarySupplementaryItems = [header]
                return section
            }
            let columns = max(1, Int((environment.container.effectiveContentSize.width - 16) / size))
            let placements = EmojiPaletteGrid.place(spans: self?.spans(inSection: index) ?? [], columns: columns)
            let rows = max((placements.last?.row ?? 0) + 1, 1)
            let group = NSCollectionLayoutGroup.custom(
                layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(size * CGFloat(columns)), heightDimension: .absolute(size * CGFloat(rows)))
            ) { _ in
                placements.map { placement in
                    NSCollectionLayoutGroupCustomItem(frame: CGRect(x: CGFloat(placement.column) * size, y: CGFloat(placement.row) * size, width: CGFloat(placement.span) * size, height: size))
                }
            }
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
            section.boundarySupplementaryItems = [header]
            return section
        }, configuration: configuration)
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<SectionID, Item> {
        let dataSource = UICollectionViewDiffableDataSource<SectionID, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            self?.cell(for: item, at: indexPath, in: collectionView)
                ?? collectionView.dequeueReusableCell(withReuseIdentifier: Self.fallbackReuseIdentifier, for: indexPath)
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: PalettePickerHeader.reuseIdentifier, for: indexPath)
            if let self, let header = header as? PalettePickerHeader, pickerSections.indices.contains(indexPath.section) {
                header.label.text = pickerSections[indexPath.section].title
            }
            return header
        }
        return dataSource
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<SectionID, Item>()
        for section in pickerSections {
            snapshot.appendSections([section.id])
            snapshot.appendItems(section.itemKeys.map { Item(section: section.id, key: $0) }, toSection: section.id)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - グループのボタン

    /// グループのボタン。アイコンを並べ、名前はVoiceOverと、長押しの拡大表示で出す。
    /// 名前の文字にすると、マスのリストの端の効果（`.soft`）でぼけたマスの上に重なって読みにくかった。iOSの絵文字キーボードの下の段もアイコンで並べる。
    func rebuildSectionButtons() {
        sectionButtons.forEach { $0.removeFromSuperview() }
        sectionButtons = pickerSections.enumerated().map { index, section in
            var configuration = UIButton.Configuration.plain()
            configuration.baseForegroundColor = .secondaryLabel
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
            configuration.cornerStyle = .capsule
            configuration.image = sectionIcon(at: index)
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.scrollToSection(index) })
            button.accessibilityLabel = section.title
            button.showsLargeContentViewer = true
            button.largeContentTitle = section.title
            button.largeContentImage = configuration.image
            button.addInteraction(UILargeContentViewerInteraction())
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.sectionButtonWidth).isActive = true
            return button
        }
        sectionButtons.forEach(sectionStack.addArrangedSubview)
        selectedSectionIndex = nil
        updateSelectedSection()
    }

    /// グループのボタンの幅。アイコンの大きさにかかわらず揃える。
    private static let sectionButtonWidth: CGFloat = 40

    private func scrollToTop() {
        // コードから位置を動かすと、慣性で動いている途中のスクロールは止まりの通知を受けずに終わる。
        recordScroll()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    /// グループの見出しがマスのリストの上端に来るまでスクロールする。下の端を越える分は、いちばん下までにする。
    private func scrollToSection(_ index: Int) {
        guard pickerSections.indices.contains(index), !pickerSections[index].itemKeys.isEmpty else { return }
        UIDevice.current.playInputClick()
        collectionView.layoutIfNeeded()
        let header = collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: index))
        let top = -collectionView.adjustedContentInset.top
        let bottom = max(top, collectionView.contentSize.height + collectionView.adjustedContentInset.bottom - collectionView.bounds.height)
        let y = min(max((header?.frame.minY ?? 0) + top, top), bottom)
        recordScroll()
        let start = collectionView.contentOffset.y
        collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        // 移る間の落ちたフレームも、指のスクロールと同じく数える。動かないときは、終わりの通知が来ない。
        if y != start {
            scrollStart = (start, mediaTime(), names.sectionJumpScreen)
            scrollHitches.start(in: collectionView.window)
        }
        setSelectedSection(index)
    }

    #if DEBUG
    /// グループのボタンを選択したのと同じく、`index`番目（負なら後ろから）のグループへ移り、移り終えたら落ちたフレームを渡す。動かなければすぐ空の結果を渡す。
    /// 並べ直し1回ごとの時間も、落ちなかったフレームの分まで渡す。
    func debugJump(toSection index: Int, completion: @escaping (HitchCounter.Summary, FrameWorkTally, (layouts: [Double], configures: [Double])) -> Void) {
        let resolved = index < 0 ? pickerSections.count + index : index
        // 前の移動の途中なら、その結果を渡さないよう先に終える。
        recordScroll()
        let list = collectionView as? PalettePickerCollectionView
        list?.debugLayoutDurations = []
        list?.debugConfigureDurations = []
        debugJumpCompletion = completion
        scrollToSection(resolved)
        guard scrollStart == nil, let completion = debugJumpCompletion else { return }
        debugJumpCompletion = nil
        list?.debugLayoutDurations = nil
        list?.debugConfigureDurations = nil
        completion(scrollHitches.finish().summary, FrameWorkTally(), ([], []))
    }

    /// セルの組み立て1回の時間を、`debugJump`の結果に足す。
    func debugRecordConfigureDuration(_ duration: Double) {
        (collectionView as? PalettePickerCollectionView)?.debugConfigureDurations?.append(duration)
    }
    #endif

    /// 上端に見えているグループのボタンに色を付ける。
    private func updateSelectedSection() {
        let probe = CGPoint(x: 16, y: collectionView.contentOffset.y + collectionView.adjustedContentInset.top + Self.headerHeight + cellSize / 2)
        let index = collectionView.indexPathForItem(at: probe)?.section
            ?? collectionView.indexPathsForVisibleItems.map(\.section).min()
            ?? (pickerSections.isEmpty ? nil : 0)
        setSelectedSection(index)
    }

    private func setSelectedSection(_ index: Int?) {
        guard index != selectedSectionIndex else { return }
        selectedSectionIndex = index
        // 選んでいるグループは、アイコンの後ろを薄く塗って示す。絵文字のアイコンは色を変えられないため。
        for (buttonIndex, button) in sectionButtons.enumerated() {
            let selected = buttonIndex == index
            button.configuration?.baseForegroundColor = selected ? .tintColor : .secondaryLabel
            button.configuration?.background.backgroundColor = selected ? .tertiarySystemFill : .clear
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        guard let index, sectionButtons.indices.contains(index) else { return }
        let button = sectionButtons[index]
        sectionBar.scrollRectToVisible(button.frame.insetBy(dx: -24, dy: 0), animated: true)
    }
}

extension PalettePickerView: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        willDisplay(cell, at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        didSelectItem(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, indexPaths.count == 1 else { return nil }
        return contextMenuConfiguration(forItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
        contextMenuWillEnd()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, scrollView.isTracking || scrollView.isDecelerating else { return }
        FrameWork.measure("\(names.view).scrollViewDidScroll") { updateSelectedSection() }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        // 慣性で動いている途中で触れると、前のスクロールは止まりの通知を受けずに終わるため、ここで記録する。
        recordScroll()
        scrollStart = (scrollView.contentOffset.y, mediaTime(), names.scrollScreen)
        scrollHitches.start(in: collectionView.window)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === collectionView, !decelerate else { return }
        recordScroll()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        recordScroll()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        recordScroll()
    }

    private func recordScroll() {
        guard let start = scrollStart else { return }
        scrollStart = nil
        let (hitches, work) = scrollHitches.finish()
        #if DEBUG
        if let completion = debugJumpCompletion {
            debugJumpCompletion = nil
            let list = collectionView as? PalettePickerCollectionView
            let durations = (layouts: list?.debugLayoutDurations ?? [], configures: list?.debugConfigureDurations ?? [])
            list?.debugLayoutDurations = nil
            list?.debugConfigureDurations = nil
            completion(hitches, work, durations)
        }
        #endif
        FrameWorkLog.record(work, screen: start.screen)
        UserAction.scroll(ScrollRecord(
            screen: start.screen,
            startOffset: start.offset,
            endOffset: collectionView.contentOffset.y,
            viewportHeight: collectionView.bounds.inset(by: collectionView.adjustedContentInset).height,
            duration: mediaTime() - start.time,
            hitches: hitches
        )).record()
    }
}

extension PalettePickerView: UITextFieldDelegate {
    func textFieldDidBeginEditing(_ textField: UITextField) {
        setFollowsKeyboard(true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        onSearchSubmit()
        return false
    }
}

/// 並べ直しにかかった時間を、スクロールの記録に渡す。
final class PalettePickerCollectionView: UICollectionView {
    #if DEBUG
    /// `scia-debug://emoji-palette/section`で移る間の、並べ直し1回ごとの時間（秒）。落ちなかったフレームも含めて、1フレームの重さを読むため。
    var debugLayoutDurations: [Double]?
    /// 同じ間の、セルの組み立て1回ごとの時間（秒）。
    var debugConfigureDurations: [Double]?
    #endif
    private let measureName: String

    init(frame: CGRect, collectionViewLayout layout: UICollectionViewLayout, measureName: String) {
        self.measureName = "\(measureName).layoutSubviews"
        super.init(frame: frame, collectionViewLayout: layout)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        #if DEBUG
        let start = AppDependencies.mediaTime()
        defer { debugLayoutDurations?.append(AppDependencies.mediaTime() - start) }
        #endif
        FrameWork.measure(measureName) { super.layoutSubviews() }
    }
}

/// ピッカーのマス1つの入れ物。押されている状態では、システムの絵文字キーボードのように背景を付ける。中身は派生させたセルが、`contentView`に足す。
class PalettePickerCell: UICollectionViewCell {
    private let highlight = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlight.backgroundColor = .tertiarySystemFill
        highlight.layer.cornerRadius = 8
        highlight.layer.cornerCurve = .continuous
        highlight.isHidden = true
        contentView.addSubview(highlight)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlight.frame = contentView.bounds.insetBy(dx: 2, dy: 2)
    }

    override var isHighlighted: Bool {
        didSet { highlight.isHidden = !isHighlighted }
    }
}

/// グループの見出し。
private final class PalettePickerHeader: UICollectionReusableView {
    static let reuseIdentifier = "PalettePickerHeader"
    let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .preferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var accessibilityLabel: String? {
        get { label.text }
        set { label.text = newValue }
    }
}
