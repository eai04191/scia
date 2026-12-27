import Foundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
@testable import Scia

/// お知らせのシートのリスト。決まりはdocs/announcements.mdにある。
@MainActor
@Suite(.failureState)
struct AnnouncementsViewControllerTests {
    nonisolated private static func announcement(_ id: String, at offset: TimeInterval, read: Bool = true) -> Announcement {
        let body = String(repeating: "お知らせ\(id)の本文を何行にもわたって書く。", count: 6)
        return Announcement(id: id, content: "<p>\(body)</p>", publishedAt: Date(timeIntervalSince1970: 1_800_000_000 + offset), read: read)
    }

    /// お知らせのリストを出したウィンドウ。
    private func show(_ model: AnnouncementsModel) throws -> (UIWindow, AnnouncementsViewController) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        let controller = AnnouncementsViewController(model: model, completion: TextInputCompletion(completion: CompletionModel(sources: .unavailable, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)), recentEmojis: nil, settings: AppDependencies.settings), settings: AppDependencies.settings)
        window.rootViewController = NoticeSheetNavigationController(rootViewController: controller)
        window.isHidden = false
        window.layoutIfNeeded()
        return (window, controller)
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView { return scrollView }
        return view.subviews.lazy.compactMap(scrollView(in:)).first
    }

    private static func entries(in view: UIView) -> [AnnouncementEntryView] {
        if let entry = view as? AnnouncementEntryView { return [entry] }
        return view.subviews.flatMap(entries(in:))
    }

    /// 単独のシートでは閉じるボタンを置く。アカウントの画面の中の1画面では戻るボタンで離れるので置かない。
    @Test func embeddedScreenHasNoCloseButton() {
        let operations = AnnouncementsModel.Operations(list: { AnnouncementList(announcements: []) }, dismiss: { _ in }, addReaction: { _, _ in }, removeReaction: { _, _ in })
        func controller(isEmbedded: Bool) -> AnnouncementsViewController {
            let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
            let completion = TextInputCompletion(completion: CompletionModel(sources: .unavailable, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)), recentEmojis: nil, settings: AppDependencies.settings)
            return AnnouncementsViewController(model: model, completion: completion, isEmbedded: isEmbedded, settings: AppDependencies.settings)
        }

        let standalone = controller(isEmbedded: false)
        standalone.loadViewIfNeeded()
        #expect(standalone.navigationItem.rightBarButtonItem != nil)

        let embedded = controller(isEmbedded: true)
        embedded.loadViewIfNeeded()
        #expect(embedded.navigationItem.rightBarButtonItem == nil)
    }

    /// お知らせの画面を閉じる道筋。
    enum Closing: CaseIterable {
        /// 単独のシートを閉じる。
        case sheet
        /// 絵文字ピッカーのようなシートを重ねたまま、下の画面からまとめて閉じる。
        case sheetUnderAnotherSheet
        /// アカウントの画面の中で、戻るボタンで離れる。
        case back
        /// アカウントの画面ごと閉じる。
        case enclosingScreen
    }

    /// どの閉じ方でも、閉じたことをモデルへ伝える。伝えないと、次に開いたときに再読み込みしない。
    @Test(arguments: Closing.allCases)
    func everyWayOfClosingIsReported(_ closing: Closing) async throws {
        let operations = AnnouncementsModel.Operations(list: { AnnouncementList(announcements: [Self.announcement("1", at: 0, read: false)]) }, dismiss: { _ in }, addReaction: { _, _ in }, removeReaction: { _, _ in })
        let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
        let isMarked = { model.items.contains { if case .announcement(_, showsUnreadMark: true) = $0 { true } else { false } } }
        let isEmbedded = closing == .back || closing == .enclosingScreen
        let completion = TextInputCompletion(completion: CompletionModel(sources: .unavailable, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)), recentEmojis: nil, settings: AppDependencies.settings)
        let controller = AnnouncementsViewController(model: model, completion: completion, isEmbedded: isEmbedded, settings: AppDependencies.settings)
        let root = UIViewController()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }

        let navigation = isEmbedded ? UINavigationController(rootViewController: UIViewController()) : NoticeSheetNavigationController(rootViewController: controller)
        try await root.presentForTesting(navigation)
        if isEmbedded {
            navigation.pushViewController(controller, animated: false)
        }
        try await waitUntil { isMarked() }

        switch closing {
        case .sheet: controller.dismiss(animated: false)
        case .sheetUnderAnotherSheet:
            let another = UIViewController()
            another.modalPresentationStyle = .pageSheet
            try await controller.presentForTesting(another)
            #expect(isMarked())
            root.dismiss(animated: false)
        case .back: navigation.popViewController(animated: false)
        case .enclosingScreen: root.dismiss(animated: false)
        }
        try await waitUntil { !isMarked() }
    }

    private func makeController(_ model: AnnouncementsModel, isEmbedded: Bool) -> AnnouncementsViewController {
        let completion = TextInputCompletion(completion: CompletionModel(sources: .unavailable, settings: TuningCatalog.completionSettings(in: AppDependencies.tuning)), recentEmojis: nil, settings: AppDependencies.settings)
        return AnnouncementsViewController(model: model, completion: completion, isEmbedded: isEmbedded, settings: AppDependencies.settings)
    }

    private static func showsUnreadMark(_ model: AnnouncementsModel) -> Bool {
        model.items.contains { if case .announcement(_, showsUnreadMark: true) = $0 { true } else { false } }
    }

    /// 単独のシートを閉じないまま、重ねたアカウントの画面でもお知らせへ進んだときも、開いたものとして再読み込みし、シートで読んだお知らせの未読の点を消す。
    @Test func openingOverOpenSheetReloads() async throws {
        let isRead = Mutex(false)
        let loads = Mutex(0)
        let operations = AnnouncementsModel.Operations(
            list: {
                loads.withLock { $0 += 1 }
                return AnnouncementList(announcements: [Self.announcement("1", at: 0, read: isRead.withLock { $0 })])
            },
            dismiss: { _ in isRead.withLock { $0 = true } }, addReaction: { _, _ in }, removeReaction: { _, _ in }
        )
        let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
        let (window, _) = try show(model)
        defer { window.isHidden = true }
        try await waitUntil { isRead.withLock { $0 } && model.runningTaskCount == 0 }
        #expect(Self.showsUnreadMark(model), "開いている間は、読んでも未読の点を残す")
        let loadsOnSheet = loads.withLock { $0 }

        let embedded = makeController(model, isEmbedded: true)
        embedded.loadViewIfNeeded()
        try await waitUntil { model.runningTaskCount == 0 }

        #expect(loads.withLock { $0 } == loadsOnSheet + 1)
        #expect(!Self.showsUnreadMark(model))
    }

    /// 前の画面が見えなくなったことが、もう一度開いたあとに届いても、新しい画面の未読の点を消さない。アカウントの画面の中で、前の画面へ戻る動きの途中にもう一度開いたときに、この順になりうる。
    @Test func leavingPreviousScreenKeepsUnreadMarks() async throws {
        let operations = AnnouncementsModel.Operations(list: { AnnouncementList(announcements: [Self.announcement("1", at: 0, read: false)]) }, dismiss: { _ in }, addReaction: { _, _ in }, removeReaction: { _, _ in })
        let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
        let previous = makeController(model, isEmbedded: true)
        previous.loadViewIfNeeded()
        try await waitUntil { Self.showsUnreadMark(model) }
        let next = makeController(model, isEmbedded: true)
        next.loadViewIfNeeded()

        previous.viewDidDisappear(false)
        #expect(Self.showsUnreadMark(model))

        next.viewDidDisappear(false)
        #expect(!Self.showsUnreadMark(model))
    }

    /// 下へ読み進めている間に、上へお知らせが届いても、読んでいる行を画面の同じ位置に保つ。
    @Test func keepsReadingRowWhenAnnouncementArrivesAbove() async throws {
        let rows = (0..<6).map { Self.announcement("\($0)", at: TimeInterval($0)) }
        let operations = AnnouncementsModel.Operations(list: { AnnouncementList(announcements: rows) }, dismiss: { _ in }, addReaction: { _, _ in }, removeReaction: { _, _ in })
        let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
        let (window, controller) = try show(model)
        try await waitUntil { model.contentState == .loaded }
        controller.view.layoutIfNeeded()
        let scrollView = try #require(Self.scrollView(in: controller.view))
        scrollView.contentOffset.y = 500
        let reading = try #require(Self.entries(in: scrollView).first { $0.convert($0.bounds, to: nil).maxY > 200 })
        let before = reading.convert(reading.bounds, to: nil).minY

        model.apply(.announcement(Self.announcement("new", at: 100)))
        controller.view.layoutIfNeeded()

        #expect(reading.convert(reading.bounds, to: nil).minY == before)
        window.isHidden = true
    }

    /// 下へ読み進めている間に、読んでいる行のすぐ上の行が取り下げられても、下に見えている行を動かさない。
    @Test func keepsReadingRowWhenTopRowIsDeleted() async throws {
        let rows = (0..<6).map { Self.announcement("\($0)", at: TimeInterval($0)) }
        let operations = AnnouncementsModel.Operations(list: { AnnouncementList(announcements: rows) }, dismiss: { _ in }, addReaction: { _, _ in }, removeReaction: { _, _ in })
        let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
        let (window, controller) = try show(model)
        try await waitUntil { model.contentState == .loaded }
        controller.view.layoutIfNeeded()
        let scrollView = try #require(Self.scrollView(in: controller.view))
        scrollView.contentOffset.y = 500
        let entries = Self.entries(in: scrollView).sorted { $0.frame.minY < $1.frame.minY }
        let topIndex = try #require(entries.firstIndex { $0.convert($0.bounds, to: nil).maxY > scrollView.convert(CGPoint(x: 0, y: scrollView.contentOffset.y + scrollView.adjustedContentInset.top), to: nil).y })
        let below = entries[topIndex + 1]
        let before = below.convert(below.bounds, to: nil).minY
        // 並びは新しい順なので、上からn番目の行のIDは5-n。
        model.apply(.announcementDelete(announcementID: "\(5 - topIndex)"))
        controller.view.layoutIfNeeded()

        #expect(below.convert(below.bounds, to: nil).minY == before)
        window.isHidden = true
    }

    /// 行を並べたまま再試行したら、応答を待つ間は、一番上の失敗の行の場所に読み込み中を出す。失敗を出していなければ、読み込み中でも行だけを並べる。
    @Test func retryReplacesFailureRowWithLoading() async throws {
        let responses = [Gate(), Gate()]
        let attempts = Mutex(0)
        let operations = AnnouncementsModel.Operations(
            list: {
                let attempt = attempts.withLock { attempts in
                    defer { attempts += 1 }
                    return attempts
                }
                try await responses[attempt].wait()
                if attempt == 0 { throw MastodonAPIError(statusCode: 403, message: "Forbidden") }
                return AnnouncementList(announcements: [Self.announcement("1", at: 0)])
            },
            dismiss: { _ in }, addReaction: { _, _ in }, removeReaction: { _, _ in }
        )
        let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
        model.apply(.announcement(Self.announcement("1", at: 0)))
        let (window, controller) = try show(model)
        defer { window.isHidden = true }
        let rows = try #require(Self.entries(in: controller.view).first?.superview as? UIStackView)
        let isEntryOnTop = { rows.arrangedSubviews.first is AnnouncementEntryView }
        #expect(model.contentState == .loading)
        #expect(isEntryOnTop())

        responses[0].open()
        try await waitUntil { model.runningTaskCount == 0 }
        let failureRow = try #require(rows.arrangedSubviews.first)
        let retry = try #require(Self.descendants(of: UIButton.self, in: failureRow).first)
        retry.performPrimaryAction()

        let retryingRow = try #require(rows.arrangedSubviews.first)
        #expect(retryingRow !== failureRow)
        #expect(Self.descendants(of: UIActivityIndicatorView.self, in: retryingRow).map(\.isAnimating) == [true])
        #expect(Self.entries(in: rows).count == 1)

        responses[1].open()
        try await waitUntil { model.runningTaskCount == 0 }
        #expect(isEntryOnTop())
    }

    private static func descendants<View: UIView>(of type: View.Type, in view: UIView) -> [View] {
        view.subviews.flatMap { subview in ((subview as? View).map { [$0] } ?? []) + descendants(of: type, in: subview) }
    }

    /// 再描画しても、同じリアクションのボタンは作り替えない。押されている状態のボタンのタップを取り消さないため。
    @Test func reusesReactionButtonsOnRedraw() {
        let view = ReactionChipsView()
        let reaction = ReactionChipsView.Reaction(name: "👍", emoji: NSAttributedString(string: "👍"), count: 1, isMine: false, spokenName: "👍")
        view.apply([reaction])
        let first = view.subviews.first { $0.accessibilityLabel == "👍 1件" }

        view.apply([ReactionChipsView.Reaction(name: "👍", emoji: NSAttributedString(string: "👍"), count: 2, isMine: true, spokenName: "👍")])

        #expect(first != nil)
        #expect(view.subviews.first { $0.accessibilityLabel == "👍 2件" } === first)
    }

    /// 既読の送信が失敗して未読に戻り、リストを再描画しても、行が画面の外から入ってくるまで再送しない。
    @Test func doesNotResendDismissOnRedraw() async throws {
        let dismissals = Mutex(0)
        let operations = AnnouncementsModel.Operations(
            list: { AnnouncementList(announcements: [Self.announcement("1", at: 0, read: false)]) },
            dismiss: { _ in
                dismissals.withLock { $0 += 1 }
                throw MastodonAPIError(statusCode: 500, message: "Internal Server Error")
            },
            addReaction: { _, _ in },
            removeReaction: { _, _ in }
        )
        let model = AnnouncementsModel(operations: operations, streamingHub: nil, tasks: TaskScope())
        let (window, controller) = try show(model)
        try await waitUntil { model.contentState == .loaded && dismissals.withLock { $0 } == 1 && model.unreadCount == 1 && model.runningTaskCount == 0 }

        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()

        #expect(model.runningTaskCount == 0)
        #expect(dismissals.withLock { $0 } == 1)
        window.isHidden = true
    }
}
