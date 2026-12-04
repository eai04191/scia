import SciaCore
import UIKit

/// セクション分けされたセルから1つを選ぶピッカーの基底ビュー。絵文字ピッカー（`EmojiPaletteView`）とアイコンピッカー（`SymbolPickerView`）が継承する。
/// 仕様はdocs/symbol-picker.mdの「共通の骨格」にある。
///
/// 上部に検索欄、中央にセルのグリッド、下部にセクションへジャンプするバーを配置する。下部バーは検索欄にキーボードが出ている間だけ`keyboardLayoutGuide`に追従し、キーボードの上に来る。
/// セル一覧のコレクションビューは検索欄と下部バーの背面まで伸ばし、上下の重なり部分をシステムにぼかさせる。
/// キーボード非表示時は、iOSキーボードの地球儀ボタンの列と同様にホームインジケーター領域まで下げる。
/// セルは幅に収まる列数で左から右・上から下へ並べて縦スクロールし、セクションごとにヘッダーを付ける。
///
/// セルの描画内容、セクションボタンのアイコン、選択時の動作は、サブクラスが下の「サブクラスでオーバーライドするメソッド」を実装して定義する。
class PalettePickerView: UIView, UIInputViewAudioFeedback {
    /// ピッカーに並べるセクション定義。セルの実データは持たず、識別用のキーのみを持つ。
    struct Section {
        let id: SectionID
        let title: String
        /// 各セルの、同一セクション内で重複しないキー。
        let itemKeys: [String]
    }

    /// セクションを識別する値。サブクラス側のセクション種別をラップする。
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

    /// スクロールログと処理時間計測に記録する診断用の名称。
    struct DiagnosticNames {
        /// `FrameWork.measure`に記録するピッカー名。
        let view: String
        /// `FrameWork.measure`に記録するコレクションビュー名。
        let list: String
        /// スクロールログに記録する画面名。
        let scrollScreen: String
        /// セクションボタンでジャンプした際のスクロールログに記録する画面名。手動スクロールと区別して集計できるようにする。
        let sectionJumpScreen: String
    }

    /// 検索クエリが変更されたときのコールバック。
    var onQueryChange: () -> Void = {}
    /// 検索欄でReturnを押したときのコールバック。
    var onSearchSubmit: () -> Void = {}
    /// ピッカーを表示しているシートを閉じるクロージャー。メニューから設定やブラウザなどシート外へ遷移する際に使用し、表示元のシートが設定する。
    var closeSheet: () -> Void = {}

    /// コレクションビュー上下端のスクロールエッジ効果を、検索欄下端・下部バー上端でくっきり区切る（`.hard`）か、柔らかくぼかす（`.soft`）かを指定する。
    var hardEdgeEffect = false {
        didSet { updateEdgeEffectStyle() }
    }

    /// 下部バーの高さ。HIG推奨の44pt未満でもヒット領域の狭さが問題にならない操作のため、グリッドの表示領域とのバランスで調整する。
    var barHeight: CGFloat = 38 {
        didSet {
            guard barHeight != oldValue else { return }
            sectionBarHeight.constant = barHeight
            bottomAccessoryHeight?.constant = barHeight
            updateBottomInset()
        }
    }

    /// 下部バーとシート下端（キーボード表示中はキーボード上端）との余白。
    /// 下げすぎると、セクションバーを横スワイプした際にホームインジケーターのジェスチャーに奪われて横スクロールできなくなる。
    private let barBottomInset = CGFloat(SpacingScale.s3)

    var cellSize: CGFloat = 48 {
        didSet {
            guard cellSize != oldValue else { return }
            collectionView.collectionViewLayout.invalidateLayout()
            // セルの内部サイズは設定時のフレームで決まるため、新しいフレームで再構成する。
            collectionView.layoutIfNeeded()
            reconfigureAllCells()
        }
    }

    /// 入力された検索クエリ（前後の空白を除去済み）。
    var query: String {
        (searchField.text ?? "").trimmingCharacters(in: .whitespaces)
    }

    let searchField = UISearchTextField()
    var mediaTime: () -> CFTimeInterval = AppDependencies.mediaTime
    private(set) lazy var collectionView: UICollectionView = PalettePickerCollectionView(frame: .zero, collectionViewLayout: makeLayout(), measureName: names.list)
    /// 表示中のセクション一覧。
    private(set) var pickerSections: [Section] = []
    private let names: DiagnosticNames
    /// スクロール中のフレーム落ちと処理負荷を計測するモニター。違和感レポートでピッカーのスクロール性能を確認するために使う。
    private let scrollHitches = ScrollHitchMonitor()
    private var scrollStart: (offset: CGFloat, time: CFTimeInterval, screen: String)?
    #if DEBUG
    /// `scia-debug://emoji-palette/section`によるセクション移動の完了時に、フレーム落ちと処理負荷の計測結果を返すコールバック。
    private var debugJumpCompletion: ((HitchCounter.Summary, FrameWorkTally, (layouts: [Double], configures: [Double])) -> Void)?
    #endif
    private lazy var dataSource = makeDataSource()
    /// 検索欄のコンテナビュー。コレクションビュー上端に重ね、エッジ効果を検索欄の形状に合わせて描画させる。
    private let topBar = UIView()
    /// 下部バーのコンテナビュー。コレクションビュー下端に重ね、エッジ効果を内部のボタン形状に合わせて描画させる。
    private let bottomBar = UIView()
    private let sectionBar = UIScrollView()
    private let sectionStack = UIStackView()
    private var sectionButtons: [UIButton] = []
    private var selectedSectionIndex: Int?
    /// 検索欄の右側に配置するアクセサリービュー。
    private let searchAccessory: UIView?
    /// 下部バーの右側に配置するアクセサリービュー。
    private let bottomAccessory: UIView?
    private lazy var sectionBarHeight = sectionBar.heightAnchor.constraint(equalToConstant: barHeight)
    private lazy var bottomAccessoryHeight = bottomAccessory?.heightAnchor.constraint(equalToConstant: barHeight)
    /// 角のradiusに合わせて左右をインセットしたレイアウトガイド。
    private lazy var cornerAdaptedGuide = layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
    private lazy var sectionBarBottom = sectionBar.bottomAnchor.constraint(equalTo: keyboardEdge.topAnchor, constant: -barBottomInset)
    /// 下部バーとコレクションビューの下端を固定するレイアウトガイド。通常はシート下端に固定し、検索欄でキーボード表示中のみ`keyboardLayoutGuide`に追従させる。
    /// 常時`keyboardLayoutGuide`に追従させると、プロフィール編集などで別入力欄のキーボードを閉じながらシートを開いた際、シート上昇中にガイド上端が下端から約40pt浮いた位置に残り、キーボードが下がりきってから一気に下端へ落ちて下部バーがグリッドに重なって見えてしまう。
    private let keyboardEdge = UILayoutGuide()
    private lazy var keyboardEdgeAtBottom = keyboardEdge.topAnchor.constraint(equalTo: bottomAnchor)
    private lazy var keyboardEdgeAtKeyboard = keyboardEdge.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor)
    private let statusLabel = UILabel()

    /// 上下バーのレイアウト定数。
    /// シート上端から検索欄上端までの余白。上部のグラバー（シート上端から約5ptの位置にある高さ5ptのバー）との間に数ptの間隔を残す。
    private static let topInset: CGFloat = 15
    static let searchRowHeight: CGFloat = 36
    private static let gridSpacing: CGFloat = 6
    private static let headerHeight: CGFloat = 28
    private static let fallbackReuseIdentifier = "PalettePickerFallbackCell"

    /// - Parameters:
    ///   - searchAccessory: 検索欄の右に置く正方形のアクセサリービュー（一辺は検索欄の高さと同じ）。
    ///   - bottomAccessory: 下部バーの右に置くアクセサリービュー（高さは下部バーと同じ）。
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

    // MARK: - サブクラスでオーバーライドするメソッド

    /// 指定位置のセルを返す。サブクラス側で登録したセルをデキューして構成する。
    func cell(for item: Item, at indexPath: IndexPath, in collectionView: UICollectionView) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: Self.fallbackReuseIdentifier, for: indexPath)
    }

    /// セクションをグリッド分割せず、横幅いっぱいの1行レイアウトにするかどうか。
    func isFullWidthRow(section index: Int) -> Bool {
        false
    }

    /// セクション内の各セルが横に占有する列数（スパン）。
    func spans(inSection index: Int) -> [Int] {
        guard pickerSections.indices.contains(index) else { return [] }
        return Array(repeating: 1, count: pickerSections[index].itemKeys.count)
    }

    /// セクションバーのボタンに表示するアイコン。
    func sectionIcon(at index: Int) -> UIImage? {
        nil
    }

    func didSelectItem(at indexPath: IndexPath) {}

    /// セルが画面に表示される直前に呼ばれる。
    func willDisplay(_ cell: UICollectionViewCell, at indexPath: IndexPath) {}

    /// 長押し時のコンテキストメニュー設定を返す。nilなら表示しない。
    func contextMenuConfiguration(forItemAt indexPath: IndexPath) -> UIContextMenuConfiguration? {
        nil
    }

    func contextMenuWillEnd() {}

    /// すべてのセルを再構成する。セルサイズなど、全セルのレイアウトに関わる設定を変更したときに呼ぶ。
    func reconfigureAllCells() {
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - サブクラス向けヘルパー

    /// 検索クエリをクリアしてセクション別の通常表示に戻す。
    func clearQuery() {
        searchField.text = ""
    }

    /// セクション一覧を更新する。セルがデキューされる前に、サブクラス側のデータソースも最新化しておくこと。
    /// - Parameters:
    ///   - statusText: セルの代わりに検索欄と下部バーの中央に表示する状態メッセージ（「空」「見つからない」など）。nilなら非表示。
    ///   - isSearchResults: 検索結果としての表示かどうか。
    func setSections(_ sections: [Section], statusText: String?, isSearchResults: Bool) {
        let wasSearchResults = showsSearchResults
        showsSearchResults = isSearchResults
        pickerSections = sections
        statusLabel.text = statusText
        statusLabel.isHidden = statusText == nil
        applySnapshot()
        rebuildSectionButtons()
        // 入力のたびに結果が変わるため先頭へスクロールする。検索を終了して通常表示に戻った際も先頭から表示する。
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

    /// セクション構成を変えずにセルのスパン配置だけを変更したときに呼ぶ。
    func invalidateLayout() {
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// 指定インデックスのセクションボタンのアイコンを`sectionIcon(at:)`で再設定する。
    func reloadSectionIcon(at index: Int) {
        guard sectionButtons.indices.contains(index) else { return }
        let button = sectionButtons[index]
        button.configuration?.image = sectionIcon(at: index)
        button.largeContentImage = button.configuration?.image
    }

    // MARK: - ビュー構成

    private func updateEdgeEffectStyle() {
        let style: UIScrollEdgeEffect.Style = hardEdgeEffect ? .hard : .soft
        collectionView.topEdgeEffect.style = style
        collectionView.bottomEdgeEffect.style = style
    }

    /// コレクションビュー上部に検索欄分の`contentInset`を確保し、先頭セクションヘッダーが検索欄の下から始まるようにする。
    private static let topContentInset = topInset + searchRowHeight + gridSpacing

    /// コレクションビュー下部に下部バー分の`contentInset`を確保し、最下部のセルも下部バーより上までスクロールできるようにする。
    private func updateBottomInset() {
        collectionView.contentInset.bottom = barHeight + barBottomInset
        collectionView.verticalScrollIndicatorInsets.bottom = barHeight + barBottomInset
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateSectionBarInsets()
    }

    /// ウィンドウに追加された際、検索欄にフォーカスがなければ下部バーをシート下端に固定する。前回検索したまま閉じても、他の入力欄のキーボードに追従させないため。
    override func didMoveToWindow() {
        super.didMoveToWindow()
        // スクロール途中でシートが閉じられると停止通知が来ないため、ここで記録を確定する。
        guard window != nil else { return recordScroll() }
        setFollowsKeyboard(searchField.isFirstResponder)
    }

    @objc private func keyboardDidHide(_ notification: Notification) {
        guard !searchField.isFirstResponder else { return }
        setFollowsKeyboard(false)
    }

    private func setFollowsKeyboard(_ follows: Bool) {
        guard keyboardEdgeAtKeyboard.isActive != follows else { return }
        // 先に既存の制約を無効化してから新しい制約を有効化する（同時有効化による制約競合を防ぐため）。
        if follows {
            keyboardEdgeAtBottom.isActive = false
            keyboardEdgeAtKeyboard.isActive = true
        } else {
            keyboardEdgeAtKeyboard.isActive = false
            keyboardEdgeAtBottom.isActive = true
        }
    }

    /// 先頭のセクションボタンをシート角のradiusに合わせてインセットした位置に配置する。左端にスクロールしている場合はインセット変更後も左端を維持する。
    /// 下部バー右側にアクセサリービューがない場合は、末尾のボタン側も同様にインセットする。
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
        // コレクションビューを検索欄の背面まで伸ばし、下部バーと同様に重なり部分のエッジ効果をシステムに描画させる。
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
        // コレクションビューを下部バーの背面まで伸ばし、重なり部分のエッジ効果をシステムに描画させる。iOS 26のバーの下をタイムラインが通過する際と同じ見え方にするため。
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
        // 検索終了後にキーボードが完全に下がったらシート下端へ戻す。下降中はキーボードに追従させる。
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardDidHide(_:)), name: UIResponder.keyboardDidHideNotification, object: nil)

        // キーボード非表示時、keyboardLayoutGuideの上端をセーフエリア上ではなくビュー下端に揃える。
        // セーフエリア基準にすると下部バーの下にホームインジケーター分（34pt）の余白が二重にでき、iOS標準キーボードより浮いて見えてしまうため。
        keyboardLayoutGuide.usesBottomSafeArea = false
        updateEdgeEffectStyle()
        collectionView.contentInset.top = Self.topContentInset
        collectionView.verticalScrollIndicatorInsets.top = Self.topContentInset
        updateBottomInset()
        // 検索欄と下部バーの間の可視領域。空状態や検索結果なしのメッセージをこの領域の中央に表示する。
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
            // コレクションビューと下部バーの間に空きを作らない。空きがあるとどちらにもヒットせずタップに反応しない帯ができてしまう。
            // コレクションビューは下部バーの背面まで伸ばし、下部バー分のcontentInsetを確保して最下部セルも上までスクロールできるようにする。
            collectionView.bottomAnchor.constraint(equalTo: keyboardEdge.topAnchor),
            bottomBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBar.topAnchor.constraint(equalTo: sectionBar.topAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: keyboardEdge.topAnchor),
            // セクションバー自体はシート左端からスクロールさせる。角のradiusに合わせた位置でクリップすると、スクロール中のボタンがシート端より手前で直線的に切れて見えてしまうため。
            // 先頭ボタンの位置合わせは`layoutSubviews`内のcontentInsetで行う。
            sectionBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            // 検索欄のキーボード表示中はその上に配置し、非表示時はiOSキーボードの地球儀ボタン列と同様にホームインジケーター領域まで下げる。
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
            // 中央揃えスタック内では複数行テキストが狭い幅で折り返されるため、幅をスタックに合わせる。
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
            // 下部バーのアクセサリービューはシートの角丸部分に近いため、角のradiusに合わせてインセットしたレイアウトガイドに配置する。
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

    /// セクションごとに、幅に収まる列数で左から右・上から下へセルを並べるレイアウトを生成する。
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

    // MARK: - セクションバー

    /// セクションボタンを構築する。アイコンのみ並べ、名称はVoiceOverと長押し拡大表示（Large Content Viewer）で提供する。
    /// テキスト表示にすると`.soft`エッジ効果でぼけた背後セルと重なって視認性が落ちるため。iOS標準の絵文字キーボード下部もアイコン配列になっている。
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

    /// セクションボタンの最小幅。アイコンサイズにかかわらず揃える。
    private static let sectionButtonWidth: CGFloat = 40

    private func scrollToTop() {
        // プログラムからスクロール位置を変更すると、慣性スクロール中の停止通知が呼ばれないため、ここで記録を確定する。
        recordScroll()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    /// 指定セクションのヘッダーがコレクションビュー上端に来るようスクロールする。下端を超える場合は最下部で止める。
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
        // スクロールアニメーション中のフレーム落ちも手動スクロールと同様に計測する。位置が変わらない場合は終了通知が来ないため計測を開始しない。
        if y != start {
            scrollStart = (start, mediaTime(), names.sectionJumpScreen)
            scrollHitches.start(in: collectionView.window)
        }
        setSelectedSection(index)
    }

    #if DEBUG
    /// セクションボタン選択と同様に`index`番目（負数なら末尾から）のセクションへ移動し、完了時にフレーム落ち計測結果を渡す。スクロール不要なら即座に空の結果を返す。
    /// フレーム落ちしなかったフレームも含め、1回ごとのレイアウト時間も渡す。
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

    /// セル構成1回あたりの所要時間を`debugJump`の結果へ追加する。
    func debugRecordConfigureDuration(_ duration: Double) {
        (collectionView as? PalettePickerCollectionView)?.debugConfigureDurations?.append(duration)
    }
    #endif

    /// 上端に表示されているセクションに対応するボタンを選択状態にする。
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
        // 選択中のセクションはアイコン背後の背景色で示す。絵文字アイコンはティントカラーを変更できないため。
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
        // 慣性スクロール中にタッチされると前回のスクロール停止通知が来ないため、ここで記録を確定する。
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

/// レイアウト所要時間を計測し、スクロール診断ログへ提供するコレクションビュー。
final class PalettePickerCollectionView: UICollectionView {
    #if DEBUG
    /// `scia-debug://emoji-palette/section`での移動中における、`layoutSubviews`1回ごとの所要時間（秒）。フレーム落ちしていないフレームも含め1フレームの負荷を確認するため。
    var debugLayoutDurations: [Double]?
    /// 同じ移動中におけるセル構成1回ごとの所要時間（秒）。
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

/// ピッカーのセル基底クラス。押されている状態ではシステム絵文字キーボードのように背景ハイライトを表示する。具体的な中身はサブクラスが`contentView`に追加する。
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

/// セクションヘッダービュー。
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
