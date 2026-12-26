import SciaCore
import UIKit

/// 検索の画面。上に検索欄を置き、その下のリストに、打っている途中の候補と最近の検索、確定した語の結果を入れ替えて並べる。何を並べるかは`SearchScreenModel`が決める。
/// 検索のタブの一番下の画面にするほか、検索を無効にしているときは、開いているタブにプッシュする。
///
/// リストを`UISearchController`の結果の画面には載せない。結果の画面はナビゲーションの外に出るため、候補からプロフィールなどをプッシュできないため。
@MainActor
final class SearchViewController: UIViewController, UISearchBarDelegate, UISearchControllerDelegate, UISearchResultsUpdating, UIGestureRecognizerDelegate {
    /// 画面を読み込む前に入れる。
    var model: SearchScreenModel?
    /// 候補と結果を並べるリストを作る。画面を読み込むときに1度だけ呼ぶ。
    var makeList: (() -> TimelineViewController)?
    /// ほかの画面を開く行を選択したときに呼ぶ。
    var onOpen: ((SearchScreenModel.Destination, UIViewController) -> Void)?
    private let searchController = UISearchController(searchResultsController: nil)
    /// 候補と結果を並べるリスト。
    private var list: TimelineViewController?
    /// 打ち直す前に結果を見ていたスクロール位置。打ち直してから検索欄を閉じ、結果に戻すときに置き直す。
    private var resultsOffset: CGFloat?
    /// 開いたときに検索欄へフォーカスを入れるか。最初に見せるときだけにし、語を渡して開いたときは入れない。
    var focusesOnAppear = true

    /// 見えているリスト。候補も結果もなくリストを隠していればnil。
    var shownList: TimelineViewController? {
        list.flatMap { $0.view.isHidden ? nil : $0 }
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        title = TabItem.search.title
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        searchController.delegate = self
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        // リストをスクロールしても、ナビゲーションバーを隠さず、検索欄を残す。
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.delegate = self
        searchController.searchBar.placeholder = SearchScreenTexts.placeholder
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.smartInsertDeleteType = .offOnMac
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.preferredSearchBarPlacement = .stacked
        definesPresentationContext = true
        if let list = makeList?() {
            addChild(list)
            list.view.frame = view.bounds
            list.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(list.view)
            list.didMove(toParent: self)
            // ナビゲーションバーと検索欄の下を流れるリストとして、端の効果とラージタイトルの縮小をリストに合わせる。
            setContentScrollView(list.collectionView)
            self.list = list
            if let model {
                connect(list, to: model)
            }
        }
        // キーボードがタブバーを覆うので、行のないところをタップしたらキーボードだけを閉じ、ほかのタブへ移れるようにする。
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        view.addGestureRecognizer(dismissTap)
    }

    private func connect(_ list: TimelineViewController, to model: SearchScreenModel) {
        list.onSearchRowSelect = { [weak self] row in
            guard let self, let destination = self.model?.select(row) else { return }
            onOpen?(destination, self)
        }
        list.onRemoveRecentSearch = { [weak model] query in model?.removeRecent(query) }
        list.onRemoveAllRecentSearches = { [weak model] in model?.removeAllRecents() }
        model.onSubmit = { [weak self] text in self?.didSubmit(text) }
        model.onLeaveResults = { [weak self, weak list] in self?.resultsOffset = list?.collectionView.contentOffset.y }
        model.onShowsListChange = { [weak list] showsList in list?.view.isHidden = !showsList }
        list.view.isHidden = !model.showsList
        list.connect(to: model)
        model.startIfNeeded()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        dismissesKeyboard(touching: touch.view)
    }

    /// タップしたところでキーボードを閉じるか。検索欄にフォーカスがある間に、タップしても何も起きないところ（行のない空き、見出しの行）をタップしたときだけ閉じる。
    /// ボタンと、選択すると開く行では閉じない。
    func dismissesKeyboard(touching touchedView: UIView?) -> Bool {
        guard searchController.searchBar.searchTextField.isFirstResponder else { return false }
        var ancestor = touchedView
        while let current = ancestor, current !== view {
            if current is UIControl { return false }
            if let cell = current as? UICollectionViewCell { return isHeading(cell) }
            ancestor = current.superview
        }
        return true
    }

    private func isHeading(_ cell: UICollectionViewCell) -> Bool {
        guard let list, let indexPath = list.collectionView.indexPath(for: cell), let id = list.itemIdentifier(at: indexPath),
              case .search(let row) = list.entry(for: id) else { return false }
        return row.isHeading
    }

    /// キーボードだけを閉じる。検索欄は開いたままにし、打った語と候補を残す。
    @objc func dismissKeyboard() {
        searchController.searchBar.searchTextField.resignFirstResponder()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 検索欄が空なら、開いてすぐ打てるようにする。
        guard focusesOnAppear, searchController.searchBar.text?.isEmpty ?? true else { return }
        focusesOnAppear = false
        // `isActive`を立てるだけでは、検索欄は開いてもフォーカスが入らない。
        focusSearchField()
    }

    /// 検索欄にフォーカスを入れる。開いたときと、検索のタブをもう一度選択したときに呼ぶ。検索欄を閉じていれば、選択したときと同じく開く。
    /// 検索欄を閉じるアニメーションの途中では、フォーカスを入れても閉じ終えたときに外れるので、閉じ終えてから入れる。
    func focusSearchField() {
        guard let coordinator = searchController.transitionCoordinator else {
            searchController.searchBar.becomeFirstResponder()
            return
        }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.searchController.searchBar.becomeFirstResponder()
        }
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        guard model?.returnToResults() != nil, let collectionView = list?.collectionView, let resultsOffset else { return }
        collectionView.layoutIfNeeded()
        let inset = collectionView.adjustedContentInset
        let maxOffset = max(collectionView.contentSize.height + inset.bottom - collectionView.bounds.height, -inset.top)
        collectionView.contentOffset.y = min(resultsOffset, maxOffset)
    }

    func updateSearchResults(for searchController: UISearchController) {
        let field = searchController.searchBar.searchTextField
        model?.update(field.text ?? "", isComposing: field.markedTextRange != nil)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        // 確定したあとに打ち直したら、また候補を出す。
        guard model?.isShowingResults == true else { return }
        model?.beginEditing(searchText)
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        model?.beginEditing(searchBar.text ?? "")
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        model?.submit(searchBar.text ?? "")
    }

    /// 語を渡して開くときに呼ぶ。その語を確定する。
    func submit(_ text: String) {
        loadViewIfNeeded()
        model?.submit(text)
    }

    private func didSubmit(_ text: String) {
        focusesOnAppear = false
        resultsOffset = nil
        searchController.searchBar.text = text
        searchController.searchBar.resignFirstResponder()
    }
}

extension TimelineViewController {
    /// 画面に見えているタイムライン。検索の画面では、候補か結果を並べているリスト。タイムラインのない画面ではnil。
    static func shown(in viewController: UIViewController?) -> TimelineViewController? {
        (viewController as? TimelineViewController) ?? (viewController as? SearchViewController)?.shownList
    }
}
