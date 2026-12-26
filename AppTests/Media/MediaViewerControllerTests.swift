import AVFoundation
import SciaCore
import SciaTesting
import Synchronization
import Testing
import UIKit
import VisionKit
@testable import Scia

/// 閉じるボタンを置かないため、ほかの閉じ方とメニューが使えることを確かめる。
@MainActor
@Suite(.scratch, .serialized, .failureState)
struct MediaViewerControllerTests {
    /// アプリ全体のアプリ内通知。ハーネスのウィンドウに重ねた通知列と、ダウンロード処理の両方に渡す。
    private let notices = NoticeCenter()
    /// メニューの並びなどを、テストを走らせる端末のアプリの設定に左右させないよう、テストごとの保存先を使う。
    private let settings: AppSettings
    private let drag = DragToDismiss(distanceThreshold: 0.12, velocityThreshold: 0.8, smallestScale: 0.6, fadeDistance: 0.5, restoreDuration: 0.35)

    private let timing = MediaViewerController.Timing(openDuration: 0.5, closeDuration: 0.5, dragCloseBounce: 0, drawsUnderBars: true, openHandoffEnd: 0.3, openBarOverlapFadeStart: 0.7, handoffStart: 0.7, barOverlapFadeEnd: 0.3, savedChipDuration: 1.5, videoControlsHideDelay: 3, videoSkipEffectDuration: 0.3, doubleTapZoomDuration: 0.2, paperBorderPortion: 0.4)

    init() throws {
        let defaults = TestScratch.defaults("MediaViewerControllerTests")
        settings = AppSettings(defaults: defaults)
        settings.useMenuFixtures()
    }

    private func makeViewer(attachments: [MediaAttachment]) -> MediaViewerController {
        MediaViewerController(attachments: attachments, startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, settings: settings, sourceTile: { _ in nil })
    }

    private func image(_ id: String, url: URL?) -> MediaAttachment {
        MediaAttachment(id: id, type: .image, url: url, previewUrl: nil)
    }

    /// 開いている間は、違和感レポートに表示中の画像の倍率と取得元が残る。画像が極端に小さく表示される不具合の調査に使う。
    @Test func stateDumpIncludesZoomOfCurrentImage() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = makeViewer(attachments: [image("1", url: URL(string: "https://x.example/1.png"))])
        try await harness.viewController.presentForTesting(viewer)
        defer { viewer.dismiss(animated: false) }

        // 登録先はアプリ全体で1つで、並列に走るほかのテストのビューアも登録されているため、このビューアのものを探す。
        let dump = viewer.stateDump()
        #expect(AppDependencies.stateDumps.dumpAll().contains { $0.name == "mediaViewer" && $0.text == dump })
        #expect(dump.contains("imageSource: none"))
        #expect(dump.contains("zoomScale:"))
    }

    /// VoiceOverの2本指のZで閉じる。
    @Test func accessibilityEscapeDismisses() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = makeViewer(attachments: [image("1", url: URL(string: "https://x.example/1.png"))])
        try await harness.viewController.presentForTesting(viewer)
        #expect(harness.viewController.presentedViewController === viewer)

        #expect(viewer.accessibilityPerformEscape())

        try await waitUntil { harness.viewController.presentedViewController == nil }
    }

    /// キーボードのEscで閉じられる。
    @Test func escapeKeyCommandIsOffered() {
        let viewer = makeViewer(attachments: [image("1", url: nil)])

        #expect(viewer.canBecomeFirstResponder)
        #expect(viewer.keyCommands?.contains { $0.input == UIKeyCommand.inputEscape } == true)
    }

    private func pngData() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return try #require(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }.pngData())
    }

    /// 元の画像を読み込むビューアを、タイムラインの上に開いて表示し終えるまで待つ。共有や保存時に元のファイルがキャッシュから消えていたときは、`download`でダウンロードし直す。
    /// - Parameter arrival: 開くまで元の画像を届けない。届く前の状態を確かめるテストは、閉じたGateを渡して自分で開く。
    private func presentLoadingViewer(
        on harness: TimelineHarness,
        data: Data,
        arrival: Gate = Gate(isOpen: true),
        description: String? = nil,
        files: MediaFileCache = .temporary(),
        photoSaver: PhotoLibrarySaver = PhotoLibrarySaver { _ in },
        download: @escaping MediaDownloads.Download = { _, _, _ in throw URLError(.notConnectedToInternet) }
    ) async throws -> MediaViewerController {
        let store = MediaImageStore(files: files) { _, _ in
            try await arrival.wait()
            return data
        }
        let transfers = makeTransfers(downloads: makeDownloads(files: files, download: download), photoSaver: photoSaver)
        let attachment = MediaAttachment(id: "1", type: .image, url: URL(string: "https://x.example/original/1"), previewUrl: nil, description: description)
        let viewer = MediaViewerController(attachments: [attachment], startIndex: 0, store: store, dragToDismiss: drag, timing: timing, transfers: transfers, settings: settings, sourceTile: { _ in nil })
        try await harness.viewController.presentForTesting(viewer)
        return viewer
    }

    private func menuAction(_ title: String, in viewer: MediaViewerController) -> UIAction? {
        topLevelActions(of: viewer).first { $0.title == title }
    }

    /// メニューの最初の階層に並ぶ項目。区切り線で分けたグループの中も含め、「その他」などのサブメニューの中は含めない。
    private func topLevelActions(of viewer: MediaViewerController) -> [UIAction] {
        viewer.menuElements().flatMap { element -> [UIAction] in
            if let action = element as? UIAction { return [action] }
            guard let group = element as? UIMenu, group.options.contains(.displayInline) else { return [] }
            return group.children.compactMap { $0 as? UIAction }
        }
    }

    private func topLevelTitles(of viewer: MediaViewerController) -> [String] {
        topLevelActions(of: viewer).map(\.title)
    }

    /// 画像は、元のファイルが届いてからメニューで共有と保存ができる。届く前にURLを共有しないよう、それまでは選べない。
    @Test func imageCanBeSharedAndSavedOnlyAfterOriginalArrives() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let data = try pngData()
        let arrival = Gate()
        let viewer = try await presentLoadingViewer(on: harness, data: data, arrival: arrival)
        defer { viewer.dismiss(animated: false) }

        #expect(topLevelTitles(of: viewer) == ["共有", "写真に保存", "リンクをコピー"])
        #expect(try #require(menuAction("共有", in: viewer)).attributes.contains(.disabled))
        #expect(try #require(menuAction("写真に保存", in: viewer)).attributes.contains(.disabled))

        arrival.open()
        try await waitUntil { menuAction("共有", in: viewer)?.attributes.contains(.disabled) == false }
        #expect(try #require(menuAction("写真に保存", in: viewer)).attributes.isEmpty)
    }

    /// 前に開いて元のファイルがキャッシュに残っていれば、表示のための読み込みを待たずに共有と保存を選べる。
    @Test func cachedOriginalEnablesSharingBeforeImageLoads() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let files = MediaFileCache.temporary()
        let url = try #require(URL(string: "https://x.example/original/1"))
        _ = try await files.store(try pngData(), named: "1.png", for: url, generation: 0)
        // 表示のための読み込みは、取り消されるまで届かない。
        let store = MediaImageStore(files: files) { _, _ in
            try await Gate().wait()
            throw URLError(.timedOut)
        }
        let attachment = MediaAttachment(id: "1", type: .image, url: url, previewUrl: nil)
        let transfers = makeTransfers(downloads: makeDownloads(files: files) { _, _, _ in throw URLError(.notConnectedToInternet) })
        let viewer = MediaViewerController(attachments: [attachment], startIndex: 0, store: store, dragToDismiss: drag, timing: timing, transfers: transfers, settings: settings, sourceTile: { _ in nil })
        try await harness.viewController.presentForTesting(viewer)
        defer { viewer.dismiss(animated: false) }

        try await waitUntil { menuAction("共有", in: viewer)?.attributes.contains(.disabled) == false }
        #expect(try #require(menuAction("写真に保存", in: viewer)).attributes.isEmpty)
    }

    /// 写真アプリには元のファイルのコピーを形式と名前を変えずに渡し、完了したらメニューボタンの下にチップを出して通知する。
    @Test func savingToPhotosPassesOriginalFileAndShowsChip() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let data = try pngData()
        let saved = SavedFiles()
        let files = MediaFileCache.temporary()
        let viewer = try await presentLoadingViewer(on: harness, data: data, files: files, photoSaver: PhotoLibrarySaver { saved.files.append($0) })
        defer { viewer.dismiss(animated: false) }
        try await waitUntil { menuAction("写真に保存", in: viewer)?.attributes.isEmpty == true }

        viewer.saveToPhotos()

        try await waitUntil { viewer.statusChipText != nil }
        #expect(viewer.statusChipText == "写真に保存しました")
        let file = try #require(saved.files.first)
        #expect(file.lastPathComponent == "1.png")
        #expect(file.path.hasPrefix(files.sharingDirectory.path))
        #expect(try Data(contentsOf: file) == data)
    }

    /// 開いている間に元のファイルがキャッシュから消えていても、保存を選べばダウンロードし直して保存する。選択できるのに失敗するのを防ぐため。
    @Test func savingRefetchesOriginalRemovedFromCache() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let data = try pngData()
        let saved = SavedFiles()
        let files = MediaFileCache.temporary()
        let viewer = try await presentLoadingViewer(on: harness, data: data, files: files, photoSaver: PhotoLibrarySaver { saved.files.append($0) }) { url, folder, onProgress in
            onProgress(0.5)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "\(url.lastPathComponent).png")
            try data.write(to: file)
            return file
        }
        defer { viewer.dismiss(animated: false) }
        try await waitUntil { menuAction("写真に保存", in: viewer)?.attributes.isEmpty == true }
        try FileManager.default.removeItem(at: files.directory)

        viewer.saveToPhotos()

        try await waitUntil { viewer.statusChipText != nil }
        let file = try #require(saved.files.first)
        #expect(try Data(contentsOf: file) == data)
    }

    /// アプリ全体のチップは、ビューアを開くとメニューボタンの行の下へ動き、閉じるとタイムラインの位置へ戻る。消えずに同じチップのまま残る。
    @Test func appWideChipMovesBetweenListAndViewer() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        notices.showTransient(.linkCopied, duration: 60)
        let column = harness.overlay.column
        harness.window.layoutIfNeeded()
        let onList = column.frame.minY
        let chip = try #require(column.stack.chips.first)

        let viewer = makeViewer(attachments: [image("1", url: nil)])
        viewer.frameSource = harness.frames
        try await harness.viewController.presentForTesting(viewer)
        harness.frames.runUntilStopped()
        #expect(!viewer.isMoving)
        #expect(abs(column.frame.minY - viewer.noticePlacement(below: onList).top) < 1)
        #expect(harness.window.subviews.last === harness.overlay)
        #expect(column.stack.chips.first === chip)

        #expect(viewer.accessibilityPerformEscape())
        try await waitUntil { harness.viewController.presentedViewController == nil }
        #expect(column.frame.minY == onList)
        #expect(column.stack.chips.first === chip)
        harness.frames.runUntilStopped()
    }

    /// シートの上でビューアを開いて閉じたら、チップの列をルートの画面のすぐ上に戻し、残ったシートが列を覆うようにする。
    @Test func closingViewerOverSheetReturnsOverlayBelowSheet() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let sheet = UIViewController()
        try await harness.viewController.presentForTesting(sheet)
        defer { sheet.dismiss(animated: false) }
        let viewer = makeViewer(attachments: [image("1", url: nil)])
        viewer.frameSource = harness.frames
        try await sheet.presentForTesting(viewer)
        harness.frames.runUntilStopped()
        #expect(!viewer.isMoving)
        #expect(harness.window.subviews.last === harness.overlay)

        #expect(viewer.accessibilityPerformEscape())
        try await waitUntil { sheet.presentedViewController == nil }
        let sheetContainer = try #require(harness.window.subviews.first { sheet.view.isDescendant(of: $0) })
        harness.frames.runUntilStopped()
        let order = harness.window.subviews
        #expect((order.firstIndex(of: harness.overlay) ?? 0) < (order.firstIndex(of: sheetContainer) ?? 0))
    }

    /// 写真への追加が許可されていなければ、チップではなくアラートで理由を表示し、設定へ案内する。
    @Test func savingWithoutPermissionOffersSettings() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentLoadingViewer(on: harness, data: try pngData(), photoSaver: PhotoLibrarySaver { _ in throw PhotoLibrarySaver.NotAuthorized() })
        defer { viewer.dismiss(animated: false) }
        try await waitUntil { menuAction("写真に保存", in: viewer)?.attributes.isEmpty == true }

        viewer.saveToPhotos()

        try await waitUntil { viewer.presentedViewController is UIAlertController }
        let alert = try #require(viewer.presentedViewController as? UIAlertController)
        #expect(alert.actions.map(\.title) == ["設定を開く", "キャンセル"])
        #expect(viewer.statusChipText == nil)
        alert.dismiss(animated: false)
    }

    /// 投稿欄から開いたときの操作を受け取る。
    @MainActor
    private final class DraftActions {
        var commits: [(id: String, text: String)] = []
        var failures: [String] = []

        var editing: MediaViewerController.Editing {
            MediaViewerController.Editing(
                descriptionLimit: 20,
                descriptionRemainingThreshold: 5,
                descriptionMaxLines: 3,
                menuElements: { _ in [UIAction(title: "削除", attributes: .destructive) { _ in }] },
                commitDescription: { [self] id, text in commits.append((id, text)) },
                showFailure: { [self] id, _ in failures.append(id) }
            )
        }
    }

    private func draftItem(_ id: String, description: String = "", status: ComposeAttachmentStatus = .ready) -> MediaViewerItem {
        MediaViewerItem(id: id, kind: .image, description: description, file: nil, thumbnail: nil, status: status)
    }

    private func presentDraftViewer(on harness: TimelineHarness, items: [MediaViewerItem], actions: DraftActions) async throws -> MediaViewerController {
        let viewer = MediaViewerController(items: items, startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, editing: actions.editing, settings: settings, sourceTile: { _ in nil })
        try await harness.viewController.presentForTesting(viewer)
        viewer.view.layoutIfNeeded()
        return viewer
    }

    /// 投稿欄から開いたとき、代替テキストが空でも下部のキャプションに「代替テキストを追加」と表示し、選択するとキーボードの上の入力欄で編集を始める。
    /// 入力した値は投稿欄に渡し、反映が届く前からキャプションに表示する。
    @Test func draftCaptionStartsEditingDescription() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let actions = DraftActions()
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a")], actions: actions)
        defer { viewer.dismiss(animated: false) }

        #expect(!viewer.captionView.isHidden)
        #expect(viewer.captionView.accessibilityLabel == "代替テキストを追加")
        #expect(viewer.captionView.accessibilityActivate())
        #expect(viewer.isEditingDescription)
        // キャプションをフェードアウトさせ、入力欄を不透明度0からフェードインさせる。1フレームで入れ替えない。
        #expect(!viewer.descriptionEditor.isHidden && viewer.descriptionEditor.alpha == 1)
        #expect(!viewer.captionView.isHidden && viewer.captionView.alpha == 0)

        viewer.descriptionEditor.text = "黒猫"
        viewer.endEditingDescription()

        #expect(!viewer.isEditingDescription)
        #expect(actions.commits.map(\.text) == ["黒猫"])
        #expect(actions.commits.map(\.id) == ["a"])
        #expect(viewer.captionView.accessibilityLabel == "黒猫")
        // 入力欄はフェードアウトさせてから隠し、キャプションはフェードインさせる。
        #expect(!viewer.descriptionEditor.isHidden && viewer.descriptionEditor.alpha == 0)
        #expect(!viewer.captionView.isHidden && viewer.captionView.alpha == 1)
    }

    /// 残り文字数を表示し始めるしきい値と入力欄の最大行数は、投稿欄から渡した値を使う。
    @Test func draftEditingUsesGivenEditorTuning() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a")], actions: DraftActions())
        defer { viewer.dismiss(animated: false) }

        #expect(viewer.descriptionEditor.remainingThreshold == 5)
        #expect(viewer.descriptionEditor.maxLines == 3)
    }

    /// 投稿欄から開いたときのメニューは、代替テキストの編集に、投稿欄から渡した項目を続ける。共有や保存は出さない。
    @Test func draftMenuOffersEditingAndGivenItems() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a")], actions: DraftActions())
        defer { viewer.dismiss(animated: false) }

        #expect(viewer.menuElements().compactMap { ($0 as? UIAction)?.title } == ["代替テキストを編集", "削除"])
    }

    /// 書いている途中に左右へ切り替え始めたら、その時点の内容で、切り替える前の添付の代替テキストを確定する。
    @Test func switchingPageWhileEditingCommitsDescription() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let actions = DraftActions()
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a"), draftItem("b")], actions: actions)
        defer { viewer.dismiss(animated: false) }
        viewer.beginEditingDescription()
        viewer.descriptionEditor.text = "猫"

        viewer.pageViewController(UIPageViewController(), willTransitionTo: [])

        #expect(!viewer.isEditingDescription)
        #expect(actions.commits.map(\.id) == ["a"])
        #expect(actions.commits.map(\.text) == ["猫"])
    }

    /// 入力欄の右端のボタンを選択したら、その時点の内容で書き終える。
    @Test func doneButtonCommitsDescription() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let actions = DraftActions()
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a")], actions: actions)
        defer { viewer.dismiss(animated: false) }
        viewer.beginEditingDescription()
        viewer.descriptionEditor.text = "猫"

        viewer.descriptionEditor.doneButton.sendActions(for: .primaryActionTriggered)

        #expect(!viewer.isEditingDescription)
        #expect(actions.commits.map(\.text) == ["猫"])
    }

    /// 書いている間に閉じる操作をしたら、書き終えてから閉じる。
    @Test func closingWhileEditingCommitsDescription() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let actions = DraftActions()
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a", description: "猫")], actions: actions)
        viewer.beginEditingDescription()
        viewer.descriptionEditor.text = "三毛猫"

        #expect(viewer.accessibilityPerformEscape())

        #expect(actions.commits.map(\.text) == ["三毛猫"])
        try await waitUntil { harness.viewController.presentedViewController == nil }
    }

    /// アップロードの状態は上部中央に常駐するチップで表示し、開いている間に変化したら再描画する。失敗したときだけ選択でき、エラー理由を表示する操作を投稿欄に依頼する。
    @Test func draftStatusFollowsUpdates() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let actions = DraftActions()
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a", status: .uploading)], actions: actions)
        defer { viewer.dismiss(animated: false) }

        // この画面だけのチップは、ビューアが画面に載ってからチップの列に表示する。
        try await waitUntil { viewer.noticeStack?.chips.first != nil }
        let uploading = try #require(viewer.noticeStack?.chips.first)
        #expect(viewer.noticeStack?.persistentNotice?.text == "アップロード中")
        #expect(!uploading.accessibilityTraits.contains(.button))

        viewer.update(items: [draftItem("a", status: .failed)])
        let failed = try #require(viewer.noticeStack?.chips.first)
        #expect(failed === uploading)
        #expect(viewer.noticeStack?.persistentNotice?.text == "アップロードできませんでした")
        #expect(failed.accessibilityTraits.contains(.button))
        failed.sendActions(for: .primaryActionTriggered)
        #expect(actions.failures == ["a"])

        viewer.update(items: [draftItem("a", description: "猫", status: .ready)])
        #expect(viewer.noticeStack?.persistentNotice == nil)
        #expect(viewer.captionView.accessibilityLabel == "猫")
    }

    /// 編集している間は、画像を入力欄より上の範囲に収まるまで縮小し、その範囲の中央に置く。上はボタンと重ねてよいので画面の上端から数える。
    @Test(arguments: [
        CGRect(x: 0, y: 200, width: 400, height: 225),  // 横長
        CGRect(x: 0, y: 112, width: 400, height: 400),  // 正方形
        CGRect(x: 50, y: 0, width: 300, height: 800),  // 縦長
        CGRect(x: 100, y: 300, width: 200, height: 100),  // 小さい
    ])
    func editingTransformFitsContentAboveEditor(content: CGRect) {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 800)
        let available = CGRect(x: 0, y: 0, width: 400, height: 450)
        let transform = MediaViewerController.fittingTransform(content: content, into: available, in: bounds)

        // 変形は`bounds`の中央を軸にかかる。
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let moved = content.offsetBy(dx: -center.x, dy: -center.y).applying(transform).offsetBy(dx: center.x, dy: center.y)
        #expect(moved.minX >= available.minX - 0.5 && moved.maxX <= available.maxX + 0.5)
        #expect(moved.minY >= available.minY - 0.5 && moved.maxY <= available.maxY + 0.5)
        #expect(abs(moved.midX - available.midX) < 0.5 && abs(moved.midY - available.midY) < 0.5)
        #expect(moved.width <= content.width + 0.5)
        // 縮小するなら、どちらかの辺が範囲いっぱいになるまでにとどめる。
        if moved.width < content.width - 0.5 {
            #expect(abs(moved.width - available.width) < 0.5 || abs(moved.height - available.height) < 0.5)
        }
    }

    /// 拡大して画面からはみ出していれば、見えている部分（画面いっぱい）を収める。はみ出した画像全体に合わせて縮小しすぎない。
    @Test func editingTransformFitsVisiblePartOfZoomedContent() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 800)
        let available = CGRect(x: 0, y: 0, width: 400, height: 400)
        let zoomed = CGRect(x: -800, y: -1600, width: 2000, height: 4000)

        let transform = MediaViewerController.fittingTransform(content: zoomed, into: available, in: bounds)

        #expect(transform == MediaViewerController.fittingTransform(content: bounds, into: available, in: bounds))
        #expect(abs(transform.a - 0.5) < 0.001)
    }

    /// 読み込む前は種類が分からず画像として開くため、読み込んで動画と分かったら、表示中のページを動画のページに作り直す。
    @Test func pageIsRebuiltWhenLoadedMediaTurnsOutToBeVideo() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a", status: .uploading)], actions: DraftActions())
        defer { viewer.dismiss(animated: false) }
        #expect(viewer.currentImagePage != nil)

        let file = LocalMediaFile(url: URL(filePath: "/tmp/a.mov"), mimeType: "video/quicktime", kind: .video)
        viewer.update(items: [MediaViewerItem(id: "a", kind: .video, description: "", file: file, thumbnail: nil, status: .uploading)])

        #expect(viewer.currentImagePage == nil)
        #expect(viewer.currentItem.kind == .video)
    }

    /// 投稿欄で動画をGIFとして送るよう切り替えたら、同じプレイヤーのページでも作り直し、GIFのループ再生にする。戻したら動画のページに戻す。
    @Test func pageIsRebuiltWhenVideoIsSwitchedToGIF() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let file = LocalMediaFile(url: URL(filePath: "/tmp/a.mov"), mimeType: "video/quicktime", kind: .video)
        let video = MediaViewerItem(id: "a", kind: .video, description: "", file: file, thumbnail: nil, status: .ready)
        let viewer = try await presentDraftViewer(on: harness, items: [video], actions: DraftActions())
        defer { viewer.dismiss(animated: false) }
        let videoPage = try #require(viewer.displayedPage as? PlayerPageController)
        #expect(!videoPage.isLooping)

        viewer.update(items: [MediaViewerItem(id: "a", kind: .gifv, description: "", file: file, thumbnail: nil, status: .uploading)])

        let gifPage = try #require(viewer.displayedPage as? PlayerPageController)
        #expect(gifPage !== videoPage)
        #expect(gifPage.isLooping)

        viewer.update(items: [video])

        #expect((viewer.displayedPage as? PlayerPageController)?.isLooping == false)
    }

    /// 横にスワイプしている途中で切り替え先が動画と分かったら、切り替えを終えた時点で、残っていた画像のページを動画のページに差し替える。
    @Test func pendingPageIsRebuiltAfterTransitionWhenLoadedMediaTurnsOutToBeVideo() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentDraftViewer(on: harness, items: [draftItem("a"), draftItem("b", status: .uploading)], actions: DraftActions())
        defer { viewer.dismiss(animated: false) }
        let swiping = UIPageViewController()
        let current = try #require(viewer.displayedPage)
        let pending = try #require(viewer.pageViewController(swiping, viewControllerAfter: current))
        #expect(pending is ImagePageController)

        let file = LocalMediaFile(url: URL(filePath: "/tmp/b.mov"), mimeType: "video/quicktime", kind: .video)
        viewer.update(items: [draftItem("a"), MediaViewerItem(id: "b", kind: .video, description: "", file: file, thumbnail: nil, status: .uploading)])
        swiping.setViewControllers([pending], direction: .forward, animated: false)
        viewer.pageViewController(swiping, didFinishAnimating: true, previousViewControllers: [current], transitionCompleted: true)

        #expect(viewer.currentIndex == 1)
        try await waitUntil { viewer.displayedPage is PlayerPageController }
    }

    /// 画面下の説明は1行で見せ、全文はそこからシートで読む。VoiceOverではスワイプできないため、実行しても開く。
    @Test func captionOpensAltTextSheet() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentLoadingViewer(on: harness, data: try pngData(), description: "夕焼けの海辺")
        defer { viewer.dismiss(animated: false) }

        #expect(viewer.captionView.accessibilityLabel == "夕焼けの海辺")
        #expect(viewer.captionView.accessibilityActivate())

        try await waitUntil { viewer.presentedViewController is UINavigationController }
        let sheet = try #require(viewer.presentedViewController as? UINavigationController)
        #expect((sheet.viewControllers.first as? AltTextViewController)?.text == "夕焼けの海辺")
        sheet.dismiss(animated: false)
    }

    /// 代替テキストのシートの左上から、全文をシステムの翻訳シートで訳せる。
    @Test func altTextSheetOffersTranslation() throws {
        let sheet = AltTextViewController.sheet(text: "A sunset over the sea", settings: AppDependencies.settings)
        let altText = try #require(sheet.viewControllers.first as? AltTextViewController)
        altText.loadViewIfNeeded()

        #expect(altText.navigationItem.leftBarButtonItem?.title == "翻訳")
        #expect(!altText.isTranslationPresented)
        altText.translate()
        #expect(altText.isTranslationPresented)
    }

    /// 画像から文字を読み取れたら、メニューからその全文を翻訳できる。文字のない画像では出さない。
    @Test(.enabled(if: ImageAnalyzer.isSupported, "Live Textに対応していない環境では解析しない"))
    func menuOffersTranslationOfRecognizedText() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let textImage = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
            ("Hello World" as NSString).draw(at: CGPoint(x: 40, y: 140), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 96), .foregroundColor: UIColor.black])
        }
        let viewer = try await presentLoadingViewer(on: harness, data: try #require(textImage.pngData()))
        try await waitUntil { menuAction("画像の文字を翻訳", in: viewer) != nil }
        viewer.dismiss(animated: false)

        let plain = try await presentLoadingViewer(on: harness, data: try pngData())
        defer { plain.dismiss(animated: false) }
        try await waitUntil { plain.currentImagePage?.hasFinishedAnalysis == true }
        #expect(menuAction("画像の文字を翻訳", in: plain) == nil)
    }

    /// 画像の文字のない場所を長押しすると、メニューボタンと同じメニューを出す。出すものがなければ出さない。
    @Test func longPressOnImageWithoutTextOffersMenu() throws {
        let page = ImagePageController(item: MediaViewerItem(image("1", url: nil)), store: .offline, preview: nil)
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        page.view.layoutIfNeeded()
        let interaction = try #require(contextMenuInteraction(in: page.view))
        let center = CGPoint(x: 195, y: 422)

        #expect(page.contextMenuInteraction(interaction, configurationForMenuAtLocation: center) == nil)
        page.menuElements = { [UIAction(title: "共有") { _ in }] }
        #expect(page.contextMenuInteraction(interaction, configurationForMenuAtLocation: center) != nil)
    }

    /// ボタンと説明を隠したまま、まだ作っていない動画のページへ移ったら、作った時点で再生コントロールも隠す。
    /// 隠している間はコントロールの上でもタッチを受けず、下の動画のタップに通す。
    @Test func videoControlsStartHiddenWhenChromeIsHidden() throws {
        let file = LocalMediaFile(url: URL(filePath: "/tmp/v.mov"), mimeType: "video/quicktime", kind: .video)
        let page = PlayerPageController(item: MediaViewerItem(id: "v", kind: .video, description: "", file: file, thumbnail: nil, status: .ready))
        page.setChromeHidden(true, animated: false)
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        page.view.layoutIfNeeded()
        let controls = try #require(page.view.subviews.lazy.compactMap { $0 as? VideoControlsView }.first)
        let playButton = CGPoint(x: 195, y: 422)

        #expect(!controls.point(inside: playButton, with: nil))
        page.setChromeHidden(false, animated: false)
        #expect(controls.point(inside: playButton, with: nil))
    }

    /// 投稿欄で動画を書き出し終えたら、開いているページも書き出したファイルに替え、投稿される中身を確かめられるようにする。
    /// プレイヤーは作り直さず、再生する項目だけを替える。表示中に`AVPlayerViewController`のプレイヤーを作り直すと、映像が描画されなくなるため。
    /// GIFとして送る動画も、音声を除き終えたら同じく替える。
    @Test(arguments: [MediaAttachment.Kind.video, .gifv])
    func playerSwitchesToTheExportedFile(kind: MediaAttachment.Kind) throws {
        let original = LocalMediaFile(url: URL(filePath: "/tmp/original.mov"), mimeType: "video/quicktime", kind: .video)
        let exported = LocalMediaFile(url: URL(filePath: "/tmp/prepared-original.mp4"), mimeType: "video/mp4", kind: .video)
        let page = PlayerPageController(item: MediaViewerItem(id: "v", kind: kind, description: "", file: original, thumbnail: nil, status: .exporting, progress: 0.3))
        page.loadViewIfNeeded()
        #expect(page.playingURL == original.url)
        let player = try #require(page.player)

        page.update(MediaViewerItem(id: "v", kind: kind, description: "", file: exported, thumbnail: nil, status: .uploading, progress: 0.6))
        #expect(page.playingURL == exported.url)
        #expect(page.player === player)
    }

    /// 動画の長押しは2倍速に使うため、メニューを出さない。メニューは右上のボタンから開く。
    @Test func longPressOnVideoDoesNotOfferMenu() {
        let file = LocalMediaFile(url: URL(filePath: "/tmp/v.mov"), mimeType: "video/quicktime", kind: .video)
        let page = PlayerPageController(item: MediaViewerItem(id: "v", kind: .video, description: "", file: file, thumbnail: nil, status: .ready))
        page.loadViewIfNeeded()

        // 標準の再生画面は内部に自前のメニューの仕組みを持つことがあるため、ページが付けたものだけを見る。
        #expect(!allContextMenuInteractions(in: page.view).contains { $0.delegate === page })
        #expect(page.view.gestureRecognizers?.contains { $0 is UILongPressGestureRecognizer } == true)
    }

    /// 再生中でコントロールを表示しているときだけ自動で隠す。一時停止中、シークバーの操作中、メニュー表示中、VoiceOverの動作中は隠さない。
    @Test func videoControlsHideAutomaticallyOnlyWhilePlayingWithoutVoiceOver() {
        #expect(PlayerPageController.hidesAutomatically(isPlaying: true, isShown: true, isInteracting: false, isVoiceOverRunning: false))
        #expect(!PlayerPageController.hidesAutomatically(isPlaying: true, isShown: true, isInteracting: false, isVoiceOverRunning: true))
        #expect(!PlayerPageController.hidesAutomatically(isPlaying: false, isShown: true, isInteracting: false, isVoiceOverRunning: false))
        #expect(!PlayerPageController.hidesAutomatically(isPlaying: true, isShown: true, isInteracting: true, isVoiceOverRunning: false))
        #expect(!PlayerPageController.hidesAutomatically(isPlaying: true, isShown: false, isInteracting: false, isVoiceOverRunning: false))
    }

    /// 動画の左の3分の1をダブルタップすると10秒戻り、右の3分の1で10秒進む。真ん中では動かさない。
    @Test(arguments: [(CGFloat(10), -10.0 as Double?), (130, -10), (135, nil), (200, nil), (265, nil), (270, 10), (390, 10)])
    func doubleTapSkipsByRegion(x: CGFloat, expected: Double?) {
        #expect(PlayerPageController.skipSeconds(forDoubleTapAt: x, width: 402) == expected)
    }

    /// 操作コントロールを隠している間に左右をダブルタップしたら、10秒動かしたことを短く出す。読み込めなかった動画では動かす先がなく、そのことの表示とも重なるので、コントロールを隠していてもいなくても出さない。
    @Test(arguments: [true, false], [true, false])
    func doubleTapShowsSkipOnlyWhenPlayable(hasFailed: Bool, isChromeHidden: Bool) throws {
        let source = MediaAttachment(id: "1", type: .video, url: nil, previewUrl: nil)
        let item = hasFailed ? MediaViewerItem(source) : MediaViewerItem(id: "v", kind: .video, description: "", file: nil, thumbnail: nil, status: .ready)
        let page = PlayerPageController(item: item)
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        page.setChromeHidden(isChromeHidden, animated: false)
        #expect((page.shownFailure != nil) == hasFailed)
        let controls = try #require(page.view.subviews.lazy.compactMap { $0 as? VideoControlsView }.first)
        let shown = { controls.subviews.filter { $0.alpha > 0 }.count }
        let count = shown()

        page.doubleTapped(atX: 10)
        page.doubleTapped(atX: 390)
        #expect(shown() - count == (isChromeHidden && !hasFailed ? 2 : 0))
    }

    /// 10秒の矢印は、回っている途中で続けて回しても、元の向き（1回転の倍数）で止まる。少なくとも半回転は回して、回ったと分かるようにする。
    @Test(arguments: [0, 0.5, 1.2, 2 * Double.pi, 2 * Double.pi + 0.3])
    func skipArrowAlwaysStopsUpright(current: Double) {
        let turn = 2 * Double.pi
        let forward = SkipArrowSpin.target(from: current, forward: true)
        let backward = SkipArrowSpin.target(from: current, forward: false)
        #expect(abs(forward.remainder(dividingBy: turn)) < 1e-9)
        #expect(abs(backward.remainder(dividingBy: turn)) < 1e-9)
        #expect(forward - current >= Double.pi)
        #expect(current - backward >= Double.pi)
    }

    /// ループ再生は、その動画を見ている間だけ切り替える。初期状態はオフで、オンにしたらメニューにチェックマークを付け、最後まで再生したら先頭から繰り返す。
    @Test func loopPlaybackTogglesPerVideo() throws {
        let file = LocalMediaFile(url: URL(filePath: "/tmp/v.mov"), mimeType: "video/quicktime", kind: .video)
        let page = PlayerPageController(item: MediaViewerItem(id: "v", kind: .video, description: "", file: file, thumbnail: nil, status: .ready))
        page.loadViewIfNeeded()
        #expect(page.loopMenuAction().title == "ループ再生")
        #expect(page.loopMenuAction().state == .off)

        page.setLooping(true)
        #expect(page.loopMenuAction().state == .on)
        #expect(page.isLooping)

        let another = PlayerPageController(item: MediaViewerItem(id: "w", kind: .video, description: "", file: file, thumbnail: nil, status: .ready))
        another.loadViewIfNeeded()
        #expect(another.loopMenuAction().state == .off)
    }

    /// GIFは、ループ再生を入れた状態で始める。動画と同じ項目で切れる。
    @Test func gifLoopsUntilTurnedOff() {
        let file = LocalMediaFile(url: URL(filePath: "/tmp/g.mp4"), mimeType: "video/mp4", kind: .gifv)
        let page = PlayerPageController(item: MediaViewerItem(id: "g", kind: .gifv, description: "", file: file, thumbnail: nil, status: .ready))
        page.loadViewIfNeeded()
        #expect(page.isLooping)
        #expect(page.loopMenuAction().state == .on)
        #expect(page.player?.actionAtItemEnd == AVPlayer.ActionAtItemEnd.none)

        page.setLooping(false)
        #expect(page.loopMenuAction().state == .off)
        #expect(page.player?.actionAtItemEnd == .pause)
    }

    /// 動画とGIFは、最初のフレームを描画したら、ピンチで拡大できる。拡大している間は下へのスワイプで閉じず、映像のフレームは拡大した大きさになる。
    @Test(arguments: [MediaAttachment.Kind.video, .gifv])
    func playerZoomsAfterFirstFrame(kind: MediaAttachment.Kind) throws {
        // ローカルのファイルを読み込み終える前の添付にして、最初のフレームを待っている状態から始める。
        let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 80)).image { _ in }
        let page = PlayerPageController(item: MediaViewerItem(id: "v", kind: kind, description: "", file: nil, thumbnail: thumbnail, status: .ready))
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        page.view.layoutIfNeeded()
        let fitted = CGRect(x: 0, y: 240, width: 320, height: 160)
        #expect(page.contentFrame == fitted)
        // 描画前は、下のサムネイルが拡大に追従しないため、拡大させない。
        #expect(page.zoomScroll.maximumZoomScale == 1)

        page.displayDidBecomeReady()
        page.zoomScroll.zoomScale = 2
        page.zoomScroll.layoutIfNeeded()

        #expect(page.isZoomedIn)
        #expect(!page.allowsInteractiveDismiss)
        #expect(page.contentFrame.size == CGSize(width: 640, height: 320))

        page.zoomScroll.zoomScale = 1
        #expect(page.allowsInteractiveDismiss)
        #expect(page.contentFrame == fitted)
    }

    /// 音声には拡大する映像がない。
    @Test func audioDoesNotZoom() {
        let page = PlayerPageController(item: MediaViewerItem(id: "a", kind: .audio, description: "", file: nil, thumbnail: nil, status: .ready))
        page.loadViewIfNeeded()
        page.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        page.view.layoutIfNeeded()
        #expect(page.zoomScroll.maximumZoomScale == 1)
    }

    /// 動画とGIFは、最初のフレームを描画できるまでサムネイルを表示し、黒い背景だけにしない。少し待っても描画できなければ、読み込み中のインジケーターを回す。
    /// 描画できたら、サムネイルを外してインジケーターを止める。
    @Test(arguments: [MediaAttachment.Kind.video, .gifv])
    func posterAndLoadingIndicatorUntilFirstFrame(kind: MediaAttachment.Kind) async throws {
        let clock = TestClock()
        // ローカルのファイルを読み込み終える前のページ。プレイヤーを作らないため、映像を描画せずに待ち続ける。
        let page = PlayerPageController(item: MediaViewerItem(id: "v", kind: kind, description: "", file: nil, thumbnail: nil, status: .ready), preview: UIImage(systemName: "photo"))
        page.clock = clock
        page.loadingIndicatorDelay = 0.5
        page.setChromeHidden(true, animated: false)
        page.loadViewIfNeeded()

        #expect(page.isShowingPoster)
        try await clock.advance(by: .milliseconds(499), afterSleeping: .milliseconds(500))
        // 進めただけでは、起きた処理はまだ走っていない。早く回さないことは、待ちが残っていることで確かめる。
        #expect(clock.sleeperCount(remaining: .milliseconds(1)) >= 1, "待つ時間より早くインジケーターを回しました")
        #expect(!page.isShowingLoadingIndicator)
        clock.advance(by: .milliseconds(1))
        try await waitUntil { page.isShowingLoadingIndicator }

        page.displayDidBecomeReady()
        #expect(!page.isShowingPoster)
        #expect(!page.isShowingLoadingIndicator)
    }

    /// 待機時間内に最初のフレームが届けば、インジケーターは回さない。
    @Test func loadingIndicatorIsNotShownWhenFirstFrameArrivesInTime() async throws {
        let clock = TestClock()
        let page = PlayerPageController(item: MediaViewerItem(id: "g", kind: .gifv, description: "", file: nil, thumbnail: nil, status: .ready), preview: UIImage(systemName: "photo"))
        page.clock = clock
        page.loadViewIfNeeded()
        try await waitUntil { clock.sleeperCount(remaining: .seconds(0.5)) >= 1 }

        page.displayDidBecomeReady()
        clock.advance(by: .seconds(10))
        #expect(!page.isShowingLoadingIndicator)
        #expect(!page.isWaitingForDisplay)
    }

    /// 読み込めなかったら、インジケーターを回さずに待つのをやめ、読み込めなかったことを出す。サムネイルは出したままにする。
    @Test func failedPlaybackShowsFailureAndKeepsPoster() async throws {
        let clock = TestClock()
        let missing = LocalMediaFile(url: URL(filePath: "/tmp/scia-missing-\(UUID().uuidString).mp4"), mimeType: "video/mp4", kind: .gifv)
        let page = PlayerPageController(item: MediaViewerItem(id: "g", kind: .gifv, description: "", file: missing, thumbnail: nil, status: .ready), preview: UIImage(systemName: "photo"))
        page.clock = clock
        page.loadViewIfNeeded()

        try await waitUntil { !page.isWaitingForDisplay }
        clock.advance(by: .seconds(10))
        #expect(!page.isShowingLoadingIndicator)
        #expect(page.shownFailure == "GIFを読み込めませんでした")
        #expect(page.isShowingPoster)
    }

    /// 動画のコントロールを表示している間は、中央の再生ボタンと重ならないよう、インジケーターを隠す。
    @Test func loadingIndicatorHidesWhileVideoControlsAreShown() async throws {
        let clock = TestClock()
        let page = PlayerPageController(item: MediaViewerItem(id: "v", kind: .video, description: "", file: nil, thumbnail: nil, status: .ready))
        page.clock = clock
        page.loadingIndicatorDelay = 0
        page.setChromeHidden(true, animated: false)
        page.loadViewIfNeeded()
        try await waitUntil { page.isShowingLoadingIndicator }

        page.setChromeHidden(false, animated: false)
        #expect(!page.isShowingLoadingIndicator)
        #expect(centerButtonAlphas(in: try #require(page.view.subviews.lazy.compactMap { $0 as? VideoControlsView }.first)) == [1, 1, 1])
        page.setChromeHidden(true, animated: false)
        #expect(page.isShowingLoadingIndicator)
    }

    /// サーバーの添付ファイルに再生するURLがなければ、描けるときは来ないので、インジケーターを回さずに、読み込めなかったことを出す。
    @Test func serverAttachmentWithoutURLShowsFailure() {
        let page = PlayerPageController(item: MediaViewerItem(MediaAttachment(id: "1", type: .video, url: nil, previewUrl: nil)), preview: UIImage(systemName: "photo"))
        page.loadViewIfNeeded()
        #expect(!page.isWaitingForDisplay)
        #expect(page.shownFailure == "動画を読み込めませんでした")
        #expect(page.isShowingPoster)
    }

    /// 操作コントロールを出していても、読み込めなかったことは隠さない。選択しても始まらず、その表示とも重なる中央のボタンのほうを出さない。
    /// 開閉の間にビューアがフェードできるよう、一緒に見えている表示とコントロールの両方を渡す。
    @Test(arguments: [MediaAttachment.Kind.video, .gifv, .audio])
    func failureStaysVisibleWhileControlsAreShown(kind: MediaAttachment.Kind) throws {
        let page = PlayerPageController(item: MediaViewerItem(MediaAttachment(id: "1", type: kind, url: nil, previewUrl: nil)))
        page.loadViewIfNeeded()
        let controls = try #require(page.view.subviews.lazy.compactMap { $0 as? VideoControlsView }.first)

        #expect(controls.isShowingControls)
        #expect(page.shownFailure != nil)
        #expect(centerButtonAlphas(in: controls) == [0, 0, 0])
        #expect(page.transitionOverlays.count == 2)

        page.setChromeHidden(true, animated: false)
        #expect(page.shownFailure != nil)
        page.setChromeHidden(false, animated: false)
        #expect(page.shownFailure != nil)
        #expect(centerButtonAlphas(in: controls) == [0, 0, 0])
    }

    /// 中央の、10秒戻る、再生、10秒進むのボタンの不透明度。
    private func centerButtonAlphas(in controls: VideoControlsView) -> [CGFloat] {
        let labels = [MediaViewerTexts.Video.skipBackward, MediaViewerTexts.Video.playButton(isPlaying: false), MediaViewerTexts.Video.skipForward]
        return labels.compactMap { label in
            controls.subviews.flatMap(\.subviews).first { $0.accessibilityLabel == label }?.alpha
        }
    }

    /// インジケーターを表示している間に閉じ始めたら、ビューアがフェードアウトできるよう、トランジションオーバーレイとしてインジケーターを渡す。
    @Test func loadingIndicatorIsHandedToTransition() async throws {
        let clock = TestClock()
        let page = PlayerPageController(item: MediaViewerItem(id: "g", kind: .gifv, description: "", file: nil, thumbnail: nil, status: .ready))
        page.clock = clock
        page.loadingIndicatorDelay = 0
        // コントロールを表示している間は読み込み中のインジケーターを隠すため、非表示にして確認する。
        page.setChromeHidden(true, animated: false)
        page.loadViewIfNeeded()
        #expect(page.transitionOverlays.isEmpty)
        try await waitUntil { page.isShowingLoadingIndicator }
        #expect(page.transitionOverlays.count == 1)
    }

    /// 投稿の動画を読み込めなかったら、「ブラウザで開く」を添え、選択すると元のサーバーのURLを開く。自分のサーバーのコピーが読めなくても、元のファイルなら見られることがあるため。
    @Test func failedServerVideoOpensRemoteURLInBrowser() async throws {
        let missing = URL(filePath: "/tmp/scia-missing-\(UUID().uuidString).mp4")
        let remote = try #require(URL(string: "https://remote.example/1.gif"))
        let page = PlayerPageController(item: MediaViewerItem(MediaAttachment(id: "1", type: .gifv, url: missing, previewUrl: nil, remoteUrl: remote)))
        var opened: [URL] = []
        page.onOpenInBrowser = { opened.append($0) }
        page.loadViewIfNeeded()
        try await waitUntil { page.shownFailure != nil }
        #expect(page.offersBrowserFallback)

        try #require(button(titled: "ブラウザで開く", in: page.view)).sendActions(for: .primaryActionTriggered)
        #expect(opened == [remote])
    }

    /// 投稿欄で選んだメディアは、ブラウザで開くURLがないので、「ブラウザで開く」を添えない。
    @Test func failedLocalMediaDoesNotOfferBrowser() async throws {
        let missing = LocalMediaFile(url: URL(filePath: "/tmp/scia-missing-\(UUID().uuidString).mp4"), mimeType: "video/mp4", kind: .gifv)
        let page = PlayerPageController(item: MediaViewerItem(id: "g", kind: .gifv, description: "", file: missing, thumbnail: nil, status: .ready))
        page.onOpenInBrowser = { _ in }
        page.loadViewIfNeeded()
        try await waitUntil { page.shownFailure != nil }
        #expect(!page.offersBrowserFallback)
    }

    /// 画像を読み込めなかったら、サムネイルを出せていても読み込めなかったことを出し、「ブラウザで開く」を添える。
    @Test func failedImageShowsFailureWithBrowser() async throws {
        let store = MediaImageStore<UIImage>(files: .temporary()) { _, _ in throw URLError(.notConnectedToInternet) }
        let attachment = MediaAttachment(id: "1", type: .image, url: URL(string: "https://x.example/original/1.png"), previewUrl: nil)
        let page = ImagePageController(item: MediaViewerItem(attachment), store: store, preview: UIImage(systemName: "photo"))
        page.onOpenInBrowser = { _ in }
        page.loadViewIfNeeded()
        try await waitUntil { page.shownFailure != nil }
        #expect(page.shownFailure == "画像を読み込めませんでした")
        #expect(page.offersBrowserFallback)
    }

    /// 画像の読み込み失敗を表示している間に閉じ始めたら、ビューアがフェードアウトできるよう、トランジションオーバーレイとして失敗表示を渡す。
    @Test func imageFailureIsHandedToTransition() async throws {
        let store = MediaImageStore<UIImage>(files: .temporary()) { _, _ in throw URLError(.notConnectedToInternet) }
        let attachment = MediaAttachment(id: "1", type: .image, url: URL(string: "https://x.example/original/1.png"), previewUrl: nil)
        let page = ImagePageController(item: MediaViewerItem(attachment), store: store, preview: UIImage(systemName: "photo"))
        page.loadViewIfNeeded()
        #expect(page.transitionOverlays.isEmpty)
        try await waitUntil { page.shownFailure != nil }
        #expect(!page.transitionOverlays.isEmpty)
    }

    /// アプリで表示できない種類のファイルも、読み込めなかったときと同じ表示で、ブラウザで開けるようにする。
    @Test func unsupportedFileOffersBrowser() throws {
        let remote = try #require(URL(string: "https://remote.example/1.bin"))
        let page = UnsupportedPageController(item: MediaViewerItem(MediaAttachment(id: "1", type: .unknown("unknown"), url: nil, previewUrl: nil, remoteUrl: remote)), store: .offline)
        var opened: [URL] = []
        page.onOpenInBrowser = { opened.append($0) }
        page.loadViewIfNeeded()
        try #require(button(titled: "ブラウザで開く", in: page.view)).sendActions(for: .primaryActionTriggered)
        #expect(opened == [remote])
    }

    /// 自分のサーバーがダウンロードし直せたファイルは、ボタンを待たずに、分かった種類のページへ作り直させる。
    @Test func unfetchedFileOpensFromOwnServer() async throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let transport = HeadTransport([proxy: (200, "audio/mpeg")])
        let page = UnsupportedPageController(item: MediaViewerItem(Self.unfetched(url: proxy)), store: .offline, resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), asksOrigin: false)
        var resolved: [UnfetchedMediaFile] = []
        page.onResolve = { _, file in resolved.append(file) }
        page.loadViewIfNeeded()
        try await waitUntil { !resolved.isEmpty }
        #expect(resolved.map(\.head.kind) == [.audio])
        #expect(resolved.map(\.source) == [.ownServer])
        #expect(transport.requestedURLs == [proxy])
    }

    /// 設定がオンで、元のサーバーのファイルが自分のサーバーの上限以下なら、何も聞かずに元のサーバーのURLで作り直させる。画像は上限で読み込みを打ち切らせる。
    @Test func unfetchedFileOpensFromOriginWithinLimit() async throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let origin = try #require(URL(string: "https://files.origin.example/1.png"))
        let transport = HeadTransport([proxy: (404, "text/html"), origin: (200, "image/png")], lengths: [origin: 2_000])
        let page = UnsupportedPageController(item: MediaViewerItem(Self.unfetched(url: proxy, remote: origin)), store: .offline, resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), asksOrigin: true, originServerName: "origin.example")
        var resolved: [(UnfetchedMediaFile, Int?)] = []
        page.onResolve = { _, file in resolved.append((file, file.readLimit)) }
        page.loadViewIfNeeded()
        try await waitUntil { !resolved.isEmpty }
        #expect(resolved.map(\.0.head.url) == [origin])
        #expect(resolved.map(\.1) == [16_777_216])
    }

    /// 大きさが分からなければ、投稿者のサーバーの名前と、種類とサイズ不明を添えたボタンで聞き、選択されたら元のサーバーのURLで作り直させる。
    @Test func unfetchedFileAsksWhenSizeIsUnknown() async throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let origin = try #require(URL(string: "https://files.origin.example/1.mp3"))
        let transport = HeadTransport([proxy: (404, "text/html"), origin: (200, "audio/mpeg")])
        let page = UnsupportedPageController(item: MediaViewerItem(Self.unfetched(url: proxy, remote: origin)), store: .offline, resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), asksOrigin: true, originServerName: "origin.example")
        var resolved: [UnfetchedMediaFile] = []
        page.onResolve = { _, file in resolved.append(file) }
        page.loadViewIfNeeded()
        let load = "origin.exampleから読み込む"
        try await waitUntil { self.button(titled: load, in: page.view)?.configuration?.subtitle == "音声・サイズ不明" }
        #expect(resolved.isEmpty)
        try #require(button(titled: load, in: page.view)).sendActions(for: .primaryActionTriggered)
        #expect(resolved.map(\.head.url) == [origin])
        #expect(resolved.map(\.source) == [.origin])
    }

    /// 設定がオフなら、ボタンを選択するまで元のサーバーへ通信しない。
    @Test func unfetchedFileAsksOriginOnlyAfterSelecting() async throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let origin = try #require(URL(string: "https://files.origin.example/1.png"))
        let transport = HeadTransport([proxy: (404, "text/html"), origin: (200, "image/png")], lengths: [origin: 2_000])
        let page = UnsupportedPageController(item: MediaViewerItem(Self.unfetched(url: proxy, remote: origin)), store: .offline, resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), asksOrigin: false, originServerName: "origin.example")
        var resolved: [UnfetchedMediaFile] = []
        page.onResolve = { _, file in resolved.append(file) }
        page.loadViewIfNeeded()
        let load = "origin.exampleから読み込む"
        try await waitUntil { self.button(titled: load, in: page.view) != nil }
        #expect(transport.requestedURLs == [proxy])
        try #require(button(titled: load, in: page.view)).sendActions(for: .primaryActionTriggered)
        try await waitUntil { !resolved.isEmpty }
        #expect(transport.requestedURLs == [proxy, origin])
    }

    /// 前に読めた先を記録していれば、もう一度開いたときは問い合わせずにその種類のページで開く。元のサーバーから読めた先は、設定がオフなら使わない。
    @Test(arguments: [(true, MediaAttachment.Kind.audio), (false, .unknown("unknown"))])
    func rememberedUnfetchedFileOpensDirectly(asksOrigin: Bool, expected: MediaAttachment.Kind) throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let origin = try #require(URL(string: "https://origin.example/1.mp3"))
        let attachment = Self.unfetched(url: proxy, remote: origin)
        let memory = UnfetchedMediaMemory()
        memory.remember(UnfetchedMediaFile(head: MediaFileHead(url: origin, kind: .audio, byteCount: nil), source: .origin), for: attachment)
        settings.loadsUnfetchedMediaFromOrigin = asksOrigin
        let viewer = MediaViewerController(attachments: [attachment], startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, settings: settings, unfetchedMemory: memory, sourceTile: { _ in nil })
        #expect(viewer.currentItem.kind == expected)
    }

    /// 記録した読み先で読めなかったら、記録を消して問い合わせのページに戻す。問い合わせて読めた先でも読めなければ、失敗の表示のままにして問い合わせをくり返さない。
    @Test func failedRememberedFileAsksAgain() async throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let cached = try #require(URL(string: "https://home.example/cache/1.png"))
        let attachment = Self.unfetched(url: proxy)
        let memory = UnfetchedMediaMemory()
        let head = MediaFileHead(url: cached, kind: .image, byteCount: nil)
        memory.remember(UnfetchedMediaFile(head: head, source: .ownServer), for: attachment)
        let store = MediaImageStore<UIImage>(files: .temporary()) { _, _ in throw URLError(.fileDoesNotExist) }
        let transport = HeadTransport([proxy: (200, "image/png")])
        let viewer = MediaViewerController(attachments: [attachment], startIndex: 0, store: store, dragToDismiss: drag, timing: timing, settings: settings, unfetchedMemory: memory, unfetchedMedia: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), sourceTile: { _ in nil })
        viewer.loadViewIfNeeded()
        #expect(viewer.currentItem.serverAttachment?.url == cached)
        // 記録した先で読めず、問い合わせて読めた先（自分のサーバーの`url`）で開き直し、そこでも読めずに失敗の表示で止まる。
        try await waitUntil { viewer.currentItem.serverAttachment?.url == proxy && viewer.currentImagePage?.shownFailure != nil }
        #expect(memory.resolving(attachment, asksOrigin: false).url == proxy)
        #expect(transport.requestedURLs == [proxy])
    }

    /// 音声は最初のフレームを待たないが、記録した読み先で読めなければ同じく問い合わせのページに戻す。
    @Test func failedRememberedAudioAsksAgain() async throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let attachment = Self.unfetched(url: proxy)
        let memory = UnfetchedMediaMemory()
        let missing = URL(filePath: "/nonexistent/\(UUID().uuidString).mp3")
        memory.remember(UnfetchedMediaFile(head: MediaFileHead(url: missing, kind: .audio, byteCount: nil), source: .ownServer), for: attachment)
        let transport = HeadTransport([proxy: (404, "text/html")])
        let viewer = MediaViewerController(attachments: [attachment], startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, settings: settings, unfetchedMemory: memory, unfetchedMedia: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), sourceTile: { _ in nil })
        viewer.loadViewIfNeeded()
        #expect(viewer.currentItem.kind == .audio)
        try await waitUntil { viewer.currentItem.kind == .unknown("unknown") && transport.requestedURLs == [proxy] }
        #expect(memory.resolving(attachment, asksOrigin: false) == attachment)
    }

    /// 投稿欄から開いた添付ファイルは、項目のIDが下書き用で解決しても一致しないため、問い合わせない。
    @Test func draftAttachmentIsNotResolved() throws {
        let proxy = try #require(URL(string: "https://home.example/media_proxy/1/original"))
        let transport = HeadTransport([proxy: (200, "audio/mpeg")])
        let item = MediaViewerItem(id: "draft", attached: Self.unfetched(url: proxy), description: "", status: .ready)
        let page = UnsupportedPageController(item: item, store: .offline, resolver: UnfetchedMediaResolver(client: HTTPClient(transport: transport)), asksOrigin: true)
        page.loadViewIfNeeded()
        #expect(button(titled: "ブラウザで開く", in: page.view) != nil)
        #expect(transport.requestedURLs.isEmpty)
    }

    private static func unfetched(url: URL, remote: URL? = nil) -> MediaAttachment {
        MediaAttachment(id: "1", type: .unknown("unknown"), url: url, previewUrl: nil, remoteUrl: remote)
    }

    private func button(titled title: String, in view: UIView) -> UIButton? {
        if let button = view as? UIButton, button.configuration?.title == title { return button }
        return view.subviews.lazy.compactMap { button(titled: title, in: $0) }.first
    }

    /// 音声は映像を描画しないため、最初のフレームを待たない。
    @Test func audioDoesNotWaitForFirstFrame() {
        let page = PlayerPageController(item: MediaViewerItem(id: "a", kind: .audio, description: "", file: nil, thumbnail: nil, status: .ready))
        page.loadViewIfNeeded()
        #expect(!page.isWaitingForDisplay)
    }

    private func allContextMenuInteractions(in view: UIView) -> [UIContextMenuInteraction] {
        view.interactions.compactMap { $0 as? UIContextMenuInteraction } + view.subviews.flatMap { allContextMenuInteractions(in: $0) }
    }

    private func contextMenuInteraction(in view: UIView) -> UIContextMenuInteraction? {
        if let interaction = view.interactions.lazy.compactMap({ $0 as? UIContextMenuInteraction }).first {
            return interaction
        }
        return view.subviews.lazy.compactMap { contextMenuInteraction(in: $0) }.first
    }

    /// 保存を待つ間に代替テキストのシートを開いても、保存の失敗はそのシートの上にアラートで知らせる。
    @Test func saveFailureIsShownAboveSheetOpenedWhileSaving() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let saving = Gate()
        let viewer = try await presentLoadingViewer(on: harness, data: try pngData(), description: "夕焼けの海辺", photoSaver: PhotoLibrarySaver { _ in
            try await saving.wait()
            throw PhotoLibrarySaver.NotAuthorized()
        })
        defer { viewer.dismiss(animated: false) }
        try await waitUntil { menuAction("写真に保存", in: viewer)?.attributes.isEmpty == true }

        viewer.saveToPhotos()
        viewer.showAltText()
        try await waitUntil { (viewer.presentedViewController as? UINavigationController)?.isBeingPresented == false }

        let sheet = try #require(viewer.presentedViewController)
        saving.open()
        try await waitUntil { sheet.presentedViewController is UIAlertController }
    }

    /// 代替テキストが付いていれば、メニューから全文をシートで出せる。
    @Test func altTextIsOfferedOnlyWhenPresent() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentLoadingViewer(on: harness, data: try pngData(), description: "夕焼けの海辺")
        defer { viewer.dismiss(animated: false) }
        let plain = makeViewer(attachments: [image("2", url: URL(string: "https://x.example/2.png"))])

        #expect(menuAction("代替テキスト", in: viewer) != nil)
        #expect(menuAction("代替テキスト", in: plain) == nil)

        viewer.showAltText()

        try await waitUntil { viewer.presentedViewController is UINavigationController }
        let sheet = try #require(viewer.presentedViewController as? UINavigationController)
        #expect((sheet.viewControllers.first as? AltTextViewController)?.text == "夕焼けの海辺")
        sheet.dismiss(animated: false)
    }

    private func makeDownloads(files: MediaFileCache = .temporary(), download: @escaping MediaDownloads.Download) -> MediaDownloads {
        MediaDownloads(files: files, stagingDirectory: TestScratch.url("MediaViewerControllerTests"), localImageDirectory: nil, download: download)
    }

    private func makeTransfers(
        downloads: MediaDownloads,
        photoSaver: PhotoLibrarySaver = PhotoLibrarySaver { _ in },
        operationStatus: OperationStatus = OperationStatus()
    ) -> MediaTransferCenter {
        MediaTransferCenter(operationStatus: operationStatus, notices: notices, downloads: downloads, photoSaver: photoSaver)
    }

    /// 動画のビューアを、ダウンロード処理を差し替えてタイムラインの上に開く。
    private func presentVideoViewer(
        on harness: TimelineHarness,
        type: MediaAttachment.Kind = .video,
        photoSaver: PhotoLibrarySaver = PhotoLibrarySaver { _ in },
        transfers: MediaTransferCenter? = nil,
        download: @escaping MediaDownloads.Download
    ) async throws -> MediaViewerController {
        let transfers = transfers ?? makeTransfers(downloads: makeDownloads(download: download), photoSaver: photoSaver)
        let attachment = MediaAttachment(id: "1", type: type, url: URL(string: "https://x.example/original/1.mp4"), previewUrl: nil)
        let viewer = MediaViewerController(attachments: [attachment], startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, transfers: transfers, settings: settings, sourceTile: { _ in nil })
        try await harness.viewController.presentForTesting(viewer)
        return viewer
    }

    /// 進捗を半分まで通知し、`release`が開くまでダウンロードを完了させない。
    private static func gatedDownload(_ data: Data, release: Gate) -> MediaDownloads.Download {
        { url, folder, onProgress in
            onProgress(0.5)
            try await release.wait()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try data.write(to: file)
            return file
        }
    }

    /// キャンセルされるまでダウンロードし続ける。キャンセルされたら`stopped`を立てる。
    private static func endlessDownload(stopped: Flag) -> MediaDownloads.Download {
        { _, _, onProgress in
            onProgress(0.5)
            do {
                try await Gate().wait()
            } catch {
                stopped.set()
                throw error
            }
            throw URLError(.timedOut)
        }
    }

    /// 動画は保存を選んでからダウンロードし、ダウンロード中は進捗を表示する。完了したら写真アプリに保存して通知する。
    @Test func savingVideoDownloadsItFirstAndShowsProgress() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let data = Data("movie".utf8)
        let saved = SavedFiles()
        let release = Gate()
        let viewer = try await presentVideoViewer(on: harness, photoSaver: PhotoLibrarySaver { saved.files.append($0) }, download: Self.gatedDownload(data, release: release))
        defer { viewer.dismiss(animated: false) }
        #expect(topLevelTitles(of: viewer) == ["共有", "写真に保存", "リンクをコピー", "ループ再生"])
        #expect(try #require(menuAction("写真に保存", in: viewer)).attributes.isEmpty)

        viewer.saveToPhotos()

        try await waitUntil { viewer.downloadProgressText == "ダウンロード中 50%" }
        release.open()
        try await waitUntil { viewer.statusChipText != nil }
        #expect(viewer.statusChipText == "写真に保存しました")
        #expect(viewer.downloadProgressText == nil)
        let file = try #require(saved.files.first)
        #expect(file.lastPathComponent == "1.mp4")
        #expect(try Data(contentsOf: file) == data)
    }

    /// ダウンロード中のチップを選択すると中止するか確認し、確認中にダウンロードが完了したら、確認アラートを閉じて保存する。
    @Test func tappingDownloadChipConfirmsStopAndClosesWhenDone() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let saved = SavedFiles()
        let release = Gate()
        let viewer = try await presentVideoViewer(on: harness, photoSaver: PhotoLibrarySaver { saved.files.append($0) }, download: Self.gatedDownload(Data("movie".utf8), release: release))
        defer { viewer.dismiss(animated: false) }

        viewer.saveToPhotos()
        try await waitUntil { viewer.downloadProgressText == "ダウンロード中 50%" }
        let chip = try #require(viewer.noticeStack?.chips.first)
        #expect(chip.isUserInteractionEnabled)
        #expect(chip.accessibilityHint == "ダウンロードを中止するか選べます。")
        chip.sendActions(for: .primaryActionTriggered)

        let alert = try #require(viewer.presentedViewController as? UIAlertController)
        #expect(alert.title == "ダウンロードを中止しますか？")
        #expect(alert.actions.map(\.title) == ["中止", "続ける"])
        try await waitUntil { !alert.isBeingPresented }
        #expect(saved.files.isEmpty)

        release.open()
        try await waitUntil { saved.files.count >= 1 }
        #expect(saved.files.count == 1)
        try await waitUntil { viewer.presentedViewController == nil }
        try await waitUntil { viewer.statusChipText == "写真に保存しました" }
        // ダウンロード中のチップがあった場所で、保存したことに入れ替える。
        #expect(viewer.noticeStack?.chips.first === chip)
        #expect(viewer.downloadProgressText == nil)
    }

    /// 中止の確認アラートが出る途中にダウンロードに失敗したら、確認を閉じて失敗を一時的なチップで通知し、「最近の失敗」に残す。
    @Test func downloadFailureWhileConfirmationAppearsClosesItAndShowsChip() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let recent = OperationStatus()
        let failure = Gate()
        let transfers = makeTransfers(downloads: makeDownloads { _, _, onProgress in
            onProgress(0.5)
            try await failure.wait()
            throw URLError(.networkConnectionLost)
        }, operationStatus: recent)
        let viewer = try await presentVideoViewer(on: harness, transfers: transfers) { _, _, _ in throw URLError(.unknown) }
        defer { viewer.dismiss(animated: false) }

        viewer.saveToPhotos()
        try await waitUntil { viewer.downloadProgressText != nil }
        try #require(viewer.noticeStack?.chips.first).sendActions(for: .primaryActionTriggered)
        let confirmation = try #require(viewer.presentedViewController as? UIAlertController)
        #expect(confirmation.isBeingPresented)
        failure.open()

        try await waitUntil { viewer.statusChipText == "ダウンロードできませんでした" }
        try await waitUntil { viewer.presentedViewController == nil }
        #expect(recent.failures.map(\.title) == ["動画を保存できませんでした"])
        #expect(recent.activities.isEmpty)
    }

    /// ダウンロード中の項目は「操作の状況」の「進行中」に並び、行から中止したら通信を止めて保存しない。
    @Test func stoppingFromOperationStatusStopsDownloadWithoutSaving() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let saved = SavedFiles()
        let stopped = Flag()
        let recent = OperationStatus()
        let transfers = makeTransfers(downloads: makeDownloads(download: Self.endlessDownload(stopped: stopped)), photoSaver: PhotoLibrarySaver { saved.files.append($0) }, operationStatus: recent)
        let viewer = try await presentVideoViewer(on: harness, transfers: transfers) { _, _, _ in throw URLError(.unknown) }
        defer { viewer.dismiss(animated: false) }

        viewer.saveToPhotos()
        try await waitUntil { recent.activities.first?.value == "50%" }
        let activity = try #require(recent.activities.first)
        #expect(activity.title == "ダウンロード中")
        #expect(activity.fraction == 0.5)
        #expect(activity.isStoppable)
        recent.stop(activity.id)

        #expect(viewer.downloadProgressText == nil)
        #expect(recent.activities.isEmpty)
        try await waitUntil { stopped.isSet }
        // キャンセルを受けて終了するまで待つ。終了後は保存もせず、チップも出さない。
        try await waitUntil { transfers.transfers.runningCount == 0 }
        #expect(saved.files.isEmpty)
        #expect(viewer.statusChipText == nil)
        #expect(recent.failures.isEmpty)
    }

    /// 全体のサイズが分からず進捗が0のままの項目は、「操作の状況」の「進行中」で0%固定のリングではなく不定の進捗として並ぶ。
    @Test func downloadWithUnknownSizeIsListedWithoutFraction() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let stopped = Flag()
        let recent = OperationStatus()
        let download: MediaDownloads.Download = { _, _, _ in
            do {
                try await Gate().wait()
            } catch {
                stopped.set()
                throw error
            }
            throw URLError(.timedOut)
        }
        let transfers = makeTransfers(downloads: makeDownloads(download: download), photoSaver: PhotoLibrarySaver { _ in }, operationStatus: recent)
        let viewer = try await presentVideoViewer(on: harness, transfers: transfers) { _, _, _ in throw URLError(.unknown) }
        defer { viewer.dismiss(animated: false) }

        viewer.saveToPhotos()
        try await waitUntil { !recent.activities.isEmpty }
        let activity = try #require(recent.activities.first)
        #expect(activity.fraction == nil)
        #expect(activity.isStoppable)
        recent.stop(activity.id)
        try await waitUntil { stopped.isSet }
    }

    /// ページを`index`の添付ファイルへ切り替える。スワイプで切り替え終えたときと同じデリゲートメソッドを、ビューアに呼ぶ。
    private func showPage(_ index: Int, in viewer: MediaViewerController) throws {
        let pageViewController = try #require(viewer.children.lazy.compactMap { $0 as? UIPageViewController }.first)
        let current = try #require(pageViewController.viewControllers?.first)
        let next = index > viewer.currentIndex
            ? viewer.pageViewController(pageViewController, viewControllerAfter: current)
            : viewer.pageViewController(pageViewController, viewControllerBefore: current)
        pageViewController.setViewControllers([try #require(next)], direction: .forward, animated: false)
        viewer.pageViewController(pageViewController, didFinishAnimating: true, previousViewControllers: [current], transitionCompleted: true)
        #expect(viewer.currentIndex == index)
    }

    /// 2つの動画をダウンロードする。`gated`に含まれる名前のファイルは、`release`が開くまでダウンロードを完了させない。
    private func makeTwoVideoViewer(
        on harness: TimelineHarness,
        gated: Set<String> = ["slow.mp4"],
        transfers: (MediaDownloads) -> MediaTransferCenter,
        release: Gate
    ) async throws -> MediaViewerController {
        let downloads = makeDownloads { url, folder, onProgress in
            onProgress(0.25)
            if gated.contains(url.lastPathComponent) {
                try await release.wait()
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("movie".utf8).write(to: file)
            return file
        }
        let attachments = ["slow", "fast"].map { MediaAttachment(id: $0, type: .video, url: URL(string: "https://x.example/original/\($0).mp4"), previewUrl: nil) }
        let viewer = MediaViewerController(attachments: attachments, startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, transfers: transfers(downloads), settings: settings, sourceTile: { _ in nil })
        try await harness.viewController.presentForTesting(viewer)
        return viewer
    }

    /// 保存は並列でダウンロードし、完了した順に通知する。チップには現在表示中の添付ファイルのものを出し、ほかは件数を添える。
    @Test func savesDownloadInParallelAndChipFollowsCurrentPage() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let saved = SavedFiles()
        let release = Gate()
        let viewer = try await makeTwoVideoViewer(on: harness, transfers: { makeTransfers(downloads: $0, photoSaver: PhotoLibrarySaver { saved.files.append($0) }) }, release: release)
        defer { viewer.dismiss(animated: false) }

        viewer.saveToPhotos()
        try await waitUntil { viewer.downloadProgressText == "ダウンロード中 25%" }
        try showPage(1, in: viewer)
        // いま見ている添付ファイルにはないため、件数だけを出す。
        #expect(viewer.downloadProgressText == "ダウンロード中 1件")
        viewer.saveToPhotos()

        try await waitUntil { saved.files.map(\.lastPathComponent) == ["fast.mp4"] }
        try await waitUntil { viewer.statusChipText == "写真に保存しました" }
        #expect(viewer.downloadProgressText == "ダウンロード中 1件")
        try showPage(0, in: viewer)
        #expect(viewer.downloadProgressText == "ダウンロード中 25%")

        release.open()
        try await waitUntil { saved.files.count >= 2 }
        #expect(saved.files.count == 2)
        #expect(saved.files.map(\.lastPathComponent) == ["fast.mp4", "slow.mp4"])
        try await waitUntil { viewer.downloadProgressText == nil }
    }

    /// 表示中の添付ファイルをダウンロードしている途中にほかのファイルもダウンロードしていれば、件数を添え、選択すると「操作の状況」画面を開く。
    @Test func chipWithOtherDownloadsOpensOperationStatus() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let release = Gate()
        defer { release.open() }
        let opened = OpenedLists()
        let viewer = try await makeTwoVideoViewer(on: harness, gated: ["slow.mp4", "fast.mp4"], transfers: { downloads in
            let center = makeTransfers(downloads: downloads)
            center.notices.showOperationStatus = { opened.presenters.append($0) }
            return center
        }, release: release)
        defer { viewer.dismiss(animated: false) }

        viewer.saveToPhotos()
        try showPage(1, in: viewer)
        viewer.saveToPhotos()
        try await waitUntil { viewer.noticeStack?.persistentNotice?.value == "25%" }

        let notice = try #require(viewer.noticeStack?.persistentNotice)
        #expect(notice.additionalCount == 1)
        let chip = try #require(viewer.noticeStack?.chips.first)
        #expect(chip.accessibilityHint == "操作の状況を開きます。")
        chip.sendActions(for: .primaryActionTriggered)
        #expect(opened.presenters.first === viewer)
    }

    /// ビューアを閉じても保存用のダウンロードは継続し、完了したらタイムラインのチップの位置でダウンロード中のチップと入れ替えて通知する。
    @Test func closingViewerKeepsSavingAndReportsOnTimeline() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let saved = SavedFiles()
        let stack = harness.overlay.column.stack
        let release = Gate()
        let transfers = makeTransfers(downloads: makeDownloads(download: Self.gatedDownload(Data("movie".utf8), release: release)), photoSaver: PhotoLibrarySaver { saved.files.append($0) })
        let viewer = try await presentVideoViewer(on: harness, transfers: transfers) { _, _, _ in throw URLError(.unknown) }

        viewer.saveToPhotos()
        try await waitUntil { stack.persistentNotice?.text == "ダウンロード中 50%" }
        let chip = try #require(stack.chips.first)
        viewer.dismiss(animated: false)
        // 閉じたあとも、同じチップがそのままタイムラインの位置に残る。
        #expect(stack.chips.first === chip)
        #expect(stack.persistentNotice?.text == "ダウンロード中 50%")

        release.open()
        try await waitUntil { saved.files.count >= 1 }
        #expect(saved.files.count == 1)
        try await waitUntil { stack.transientNotice?.text == "写真に保存しました" }
        #expect(stack.chips.first === chip)
        #expect(stack.persistentNotice == nil)
    }

    /// 共有用のダウンロード中にビューアを閉じたら中止し、中止したことをタイムラインに数秒間表示する。保存用は継続する。
    @Test func closingViewerStopsSharingAndReportsOnTimeline() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let stopped = Flag()
        let stack = harness.overlay.column.stack
        let transfers = makeTransfers(downloads: makeDownloads(download: Self.endlessDownload(stopped: stopped)))
        let viewer = try await presentVideoViewer(on: harness, transfers: transfers) { _, _, _ in throw URLError(.unknown) }

        try #require(menuAction("共有", in: viewer)).performWithSender(nil, target: nil)
        try await waitUntil { viewer.downloadProgressText != nil }
        viewer.dismiss(animated: false)

        try await waitUntil { stopped.isSet }
        #expect(stack.transientNotice?.text == "共有を中止しました")
        #expect(stack.persistentNotice == nil)
        #expect(transfers.transfers.transfers.isEmpty)
    }

    /// Macではビューアを別々のウィンドウで開くため、ほかのビューアを開いたり閉じたりしても、共有は始めたビューアに届け、そのビューアを閉じたときだけ止める。
    @Test func sharingBelongsToViewerThatStartedIt() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let release = Gate()
        let stack = harness.overlay.column.stack
        let transfers = makeTransfers(downloads: makeDownloads { url, folder, onProgress in
            onProgress(0.5)
            try await release.wait()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("movie".utf8).write(to: file)
            return file
        })
        let first = try await presentVideoViewer(on: harness, transfers: transfers) { _, _, _ in throw URLError(.unknown) }
        try #require(menuAction("共有", in: first)).performWithSender(nil, target: nil)
        try await waitUntil { first.downloadProgressText != nil }

        let second = MediaViewerController(attachments: [MediaAttachment(id: "2", type: .video, url: URL(string: "https://x.example/original/2.mp4"), previewUrl: nil)], startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, transfers: transfers, settings: settings, sourceTile: { _ in nil })
        try await first.presentForTesting(second)
        // ほかのビューアでは、見ている添付ファイルのものではないため件数だけを出す。
        try await waitUntil { second.downloadProgressText == "ダウンロード中 1件" }
        // 閉じ終えるまで待つ。閉じる途中にダウンロードが終わると、閉じる途中の画面を出している最初のビューアの上には共有シートを出せず、UIKitが破棄する。
        try await second.dismissForTesting()
        // 閉じたビューアで始めたものではないため、止めずに続ける。止めるなら、閉じる処理の中でダウンロード中のリストから外れている。
        #expect(first.downloadProgressText != nil)
        #expect(stack.transientNotice == nil)

        release.open()
        try await waitUntil { first.presentedViewController is UIActivityViewController }
        first.presentedViewController?.dismiss(animated: false)
        first.dismiss(animated: false)
    }

    /// 見ていない添付ファイルの失敗は、どれの失敗か分かるよう種類で示す。
    @Test func failureOfOtherAttachmentNamesItsKind() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let fail = Gate()
        let downloads = makeDownloads { url, _, onProgress in
            onProgress(0.25)
            try await fail.wait()
            throw URLError(.networkConnectionLost)
        }
        let attachments = [
            MediaAttachment(id: "gif", type: .gifv, url: URL(string: "https://x.example/original/a.mp4"), previewUrl: nil),
            MediaAttachment(id: "video", type: .video, url: URL(string: "https://x.example/original/b.mp4"), previewUrl: nil),
        ]
        let viewer = MediaViewerController(attachments: attachments, startIndex: 0, store: .offline, dragToDismiss: drag, timing: timing, transfers: makeTransfers(downloads: downloads), settings: settings, sourceTile: { _ in nil })
        try await harness.viewController.presentForTesting(viewer)
        defer { viewer.dismiss(animated: false) }

        try #require(menuAction("共有", in: viewer)).performWithSender(nil, target: nil)
        try await waitUntil { viewer.downloadProgressText != nil }
        try showPage(1, in: viewer)
        fail.open()

        try await waitUntil { viewer.statusChipText == "GIFを共有できませんでした" }
        let chip = try #require(viewer.noticeStack?.chips.first)
        #expect(chip.accessibilityHint == "理由を見られます。")
    }

    /// 表示中の添付ファイルをダウンロードできなかったら、失敗した内容だけを一時的なチップで出し、選択すると理由を表示する。
    @Test func downloadFailureIsShown() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentVideoViewer(on: harness) { _, _, _ in throw URLError(.notConnectedToInternet) }
        defer { viewer.dismiss(animated: false) }

        viewer.saveToPhotos()

        try await waitUntil { viewer.statusChipText == "ダウンロードできませんでした" }
        #expect(viewer.downloadProgressText == nil)
        try #require(viewer.noticeStack?.chips.first).sendActions(for: .primaryActionTriggered)
        try await waitUntil { viewer.presentedViewController is UIAlertController }
        #expect((viewer.presentedViewController as? UIAlertController)?.title == "ダウンロードできませんでした")
        viewer.presentedViewController?.dismiss(animated: false)
    }

    /// 音声は写真に入らないため、保存は出さない。
    @Test func audioOffersOnlySharing() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let viewer = try await presentVideoViewer(on: harness, type: .audio, download: Self.gatedDownload(Data(), release: Gate()))
        defer { viewer.dismiss(animated: false) }

        #expect(topLevelTitles(of: viewer) == ["共有", "リンクをコピー", "ループ再生"])
        #expect(try #require(menuAction("共有", in: viewer)).attributes.isEmpty)
    }

    /// 処理中でURLのない添付ファイルは、共有するものがないため選べない。
    @Test func menuDisablesShareWhenThereIsNothingToShare() throws {
        let processing = makeViewer(attachments: [image("2", url: nil)])

        let unavailable = try #require(topLevelActions(of: processing).first)
        #expect(unavailable.attributes.contains(.disabled))
    }

    /// Macの別のウィンドウで開いたビューアにも開く項目を出し、選ぶとビューアを閉じてから、ビューアを開いたタイムラインの処理でURLを開く。
    @Test func separateWindowViewerOpensFileURLAfterClosing() async throws {
        let url = try #require(URL(string: "https://x.example/1.png"))
        var opened: [URL] = []
        var closed = false
        let request = MediaWindow.Request(
            attachments: [image("1", url: url)],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            transfers: nil,
            notices: nil,
            subject: nil,
            originServer: nil,
            openURL: { url, _ in opened.append(url) },
            settings: settings
        )
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let windowSettings = WindowSettings(window: window, followsTint: false)
        windowSettings.use(settings)
        let root = MediaWindowRootController(request: request) { closed = true }
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        try await waitUntil { (root.presentedViewController as? MediaViewerController)?.isBeingPresented == false }
        let viewer = try #require(root.presentedViewController as? MediaViewerController)

        try #require(menuAction("ブラウザで開く", in: viewer)).performWithSender(nil, target: nil)

        try await waitUntil { root.presentedViewController == nil }
        #expect(closed)
        #expect(opened == [url])
    }

    /// タイムラインから開いたビューアの開く項目は、開いた画面が解放されたあとも、その画面に渡されたセッションの開く処理で開く。
    /// Macでは別のウィンドウのビューアを残したまま、元のウィンドウでプロフィールなどの画面を閉じられるため。
    @Test func viewerOpensURLAfterSourceTimelineIsReleased() async throws {
        let url = try #require(URL(string: "https://x.example/1.png"))
        var opened: [URL] = []
        weak var released: TimelineViewController?
        var openURL: (@MainActor (URL, LinkBrowser) -> Void)?
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        do {
            let timeline = TimelineViewController(settings: settings, refresh: { nil }, tuning: TuningStore(defaults: nil), emojiImages: .offline, avatarImages: .offline)
            timeline.onOpenURL = { url, _ in opened.append(url) }
            window.rootViewController = timeline
            timeline.openMedia([image("1", url: url)], at: 0, subject: nil) { _ in nil }
            let viewer = try #require(timeline.presentedViewController as? MediaViewerController)
            openURL = viewer.onOpenURL
            viewer.dismiss(animated: false)
            window.rootViewController = nil
            released = timeline
        }
        try await waitUntil { released == nil }

        let open = try #require(openURL)
        open(url, .external)
        #expect(opened == [url])
    }

    @Test func editHistoryViewerOpensFileURLAfterClosing() async throws {
        let url = try #require(URL(string: "https://x.example/1.png"))
        var opened: [URL] = []
        let account = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil)
        let status = Status(id: "1", createdAt: Date(timeIntervalSince1970: 0), account: account, content: "<p>a</p>", spoilerText: "", url: nil)
        let revision = StatusRevision(content: "<p>a</p>", createdAt: Date(timeIntervalSince1970: 0), account: account, mediaAttachments: [image("1", url: url)])
        let history = EditHistoryViewController(status: status, settings: settings, fetch: { [revision] }, emojiImages: .offline, mediaImages: .offline)
        history.onOpenURL = { url, _ in opened.append(url) }
        let window = try showInWindow(history)
        defer { window.isHidden = true }
        try await waitUntil { firstSubview(EditHistoryEntryView.self, in: history.view) != nil }
        let entry = try #require(firstSubview(EditHistoryEntryView.self, in: history.view))
        let selectMedia = try #require(entry.onSelectMedia)

        selectMedia(revision.mediaAttachments, 0, .revision)
        try await chooseOpenInBrowser(in: history)

        #expect(opened == [url])
    }

    @Test func scheduledStatusesViewerOpensFileURLAfterClosing() async throws {
        let url = try #require(URL(string: "https://x.example/1.png"))
        var opened: [URL] = []
        let list = ScheduledStatusesViewController(now: { Date(timeIntervalSince1970: 0) }, calendar: Calendar(identifier: .gregorian))
        // 一覧は指定しなければアプリ全体の設定で行を描き、ほかのテストと同じハンドルの表示を記録してしまうため、テストの設定で描く。
        list.listStyle = PostListStyle(settings: settings, tuning: TuningStore(defaults: nil), network: AppDependencies.network)
        list.account = Account(id: "1", username: "alice", acct: "alice", displayName: "Alice", avatar: nil)
        list.onOpenURL = { url, _ in opened.append(url) }
        let window = try showInWindow(list)
        defer { window.isHidden = true }
        let scheduled = ScheduledStatus(id: "1", scheduledAt: Date(timeIntervalSince1970: 1_900_000_000), params: ScheduledStatus.Params(text: "予約"), mediaAttachments: [image("1", url: url)])
        list.setStatuses([scheduled], animatingChanges: false)
        list.collectionView.layoutIfNeeded()
        let cell = try #require(list.collectionView.cellForItem(at: IndexPath(item: 0, section: 0)))
        let configuration = try #require(cell.contentConfiguration as? PostContentConfiguration)
        let grid = try #require(firstSubview(MediaGridView.self, in: cell.contentView))
        let selectMedia = try #require(configuration.onSelectMedia)

        selectMedia(0, grid)
        try await chooseOpenInBrowser(in: list)

        #expect(opened == [url])
    }

    private func showInWindow(_ root: UIViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        // ビューアは開いた画面の設定でメニューを組むため、テストの設定を当てる。
        WindowSettings(window: window, followsTint: false).use(settings)
        window.rootViewController = root
        window.isHidden = false
        return window
    }

    private func chooseOpenInBrowser(in presenter: UIViewController) async throws {
        try await waitUntil { (presenter.presentedViewController as? MediaViewerController)?.isBeingPresented == false }
        let viewer = try #require(presenter.presentedViewController as? MediaViewerController)
        try #require(menuAction("ブラウザで開く", in: viewer)).performWithSender(nil, target: nil)
        try await waitUntil { presenter.presentedViewController == nil }
    }

    private func firstSubview<View: UIView>(_ type: View.Type, in view: UIView) -> View? {
        if let match = view as? View { return match }
        return view.subviews.lazy.compactMap { self.firstSubview(type, in: $0) }.first
    }

    /// ビューアはタイムラインを残したまま覆うため、開いている間はタイムラインの投稿を見たと報告せず、閉じ終わったら報告する。
    @Test func timelineReportsVisibleStatusesOnlyAfterViewerCloses() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 5, startingAt: 1_000)
        harness.setStatuses(statuses)
        var reported: [Status.ID] = []
        harness.viewController.onVisibleStatusesChange = { reported = $0 }
        MediaViewerController.present(
            attachments: [image("1", url: nil)],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in nil },
            onDismiss: { harness.viewController.reportVisibleItems() }
        )
        let presented = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { !presented.isBeingPresented }

        harness.viewController.reportVisibleItems()
        #expect(reported.isEmpty, "ビューアで覆っている間に報告しました: \(reported.prefix(3))")

        presented.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        #expect(reported.contains(statuses[0].id), "閉じたあとに報告しませんでした")
    }

    /// 開閉の間はサムネイルとビューアの画像を隠して複製を動かし、開ききったら両方とも元どおり見せる。閉じる動きの間もタイムラインを操作でき、戻り終えたらサムネイルを見せる。
    @Test func transitionRestoresThumbnailAndContentAfterOpeningAndClosing() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 200, width: 160, height: 90)
        harness.viewController.view.addSubview(tile)
        // 通信せずにビューアとサムネイルの両方へ画像を出すため、blurhashのぼかしを使う。
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        // 開く動きは画面に入るときに始まるため、複製が出るのを待つ。複製を出さなければ時間切れで失敗する。
        try await waitUntil { viewer.isContentHiddenForTransition }
        #expect(tile.isConcealedForViewer, "開いている間にサムネイルを隠していません")
        harness.frames.runUntilStopped()
        #expect(!viewer.isMoving)

        #expect(!tile.isConcealedForViewer)
        #expect(!viewer.isContentHiddenForTransition)

        viewer.close()

        // 閉じると決めた時点でビューアを閉じ、サムネイルへ戻る動きの途中でもタイムラインを操作できるようにする。
        // ビューアを残したまま動かすと、閉じた直後に別の画像を選択しても届かない。
        // ビューアを外すのは次の描画の機会になるため、それを待つ。複製が戻り終えるより先に外れていなければ失敗する。
        try await waitUntil { harness.viewController.presentedViewController == nil }
        let window = try #require(tile.window)
        let tapPoint = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: window)
        let hit = window.hitTest(tapPoint, with: nil)
        #expect(hit === tile || hit?.isDescendant(of: tile) == true, "閉じる動きの間、サムネイルをタップしても届きません: \(String(describing: hit))")
        #expect(tile.isConcealedForViewer, "戻り終える前にサムネイルを見せています")

        harness.frames.runUntilStopped()
        #expect(!tile.isConcealedForViewer)
        #expect(viewer.view.superview == nil)
    }

    /// 閉じる動きの途中に同じサムネイルを選択して開き直したら、前の閉じる動きが着地しても、開き直したビューアが開き終えるまでサムネイルを隠したままにする。
    /// 見せると、開く途中の複製とタイムラインのサムネイルが二重に見える。
    @Test func reopeningSameTileWhileClosingKeepsTileConcealedUntilOpened() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 200, width: 160, height: 90)
        harness.viewController.view.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        func open() async throws -> MediaViewerController {
            MediaViewerController.present(
                attachments: [attachment],
                startIndex: 0,
                store: .offline,
                dragToDismiss: drag,
                timing: timing,
                from: harness.viewController,
                sourceTile: { _ in tile },
                onDismiss: {},
                frameSource: harness.frames
            )
            let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
            try await waitUntil { viewer.isContentHiddenForTransition }
            return viewer
        }
        let first = try await open()
        harness.frames.runUntilStopped()
        first.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        // 閉じる動きの半ばで開き直す。前の閉じる動きは、開き直したビューアが開き終えるより先に着地する。
        harness.frames.advance(by: timing.closeDuration / 2)
        #expect(tile.isConcealedForViewer)

        let second = try await open()
        var exposedWhileOpening = false
        for _ in 0..<120 where second.isMoving {
            harness.frames.advance(by: 1.0 / 60)
            if second.isMoving, !tile.isConcealedForViewer {
                exposedWhileOpening = true
            }
        }
        #expect(!exposedWhileOpening, "開き直したビューアが開いている途中に、前の閉じる動きがサムネイルを見せました")
        harness.frames.runUntilStopped()
        #expect(!tile.isConcealedForViewer)
    }

    /// 一覧とビューアで明るさの設定が違っても、開き始めと閉じ終わりは一覧の明るさ、開ききったところはビューアの明るさで描き、途中は2つを重ねて移す。
    /// 明るさの幅は3段で途中の値を指定できないため、どちらかの端で1フレームで切り替えると、サムネイルとの受け渡しで明るさが跳ぶ。
    @Test func transitionBlendsDynamicRangeBetweenListAndViewer() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        harness.window.traitOverrides.mediaDynamicRange = .standard
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 100, y: 200, width: 120, height: 120)
        harness.viewController.view.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        let viewerRange = viewer.traitCollection.mediaDynamicRange.rawValue
        let listRange = UIImage.DynamicRange.standard.rawValue
        try #require(viewerRange != listRange, "ビューアの明るさが一覧と同じなので確かめられません")
        #expect(viewer.morphDynamicRanges == [listRange], "開き始めが一覧の明るさではありません: \(viewer.morphDynamicRanges)")
        var sawBlend = false
        var last: Set<Int> = []
        while viewer.isMoving {
            harness.frames.step()
            guard viewer.isMoving else { break }
            last = viewer.morphDynamicRanges
            if last == [listRange, viewerRange] { sawBlend = true }
        }
        #expect(sawBlend, "開く途中で2つの明るさを重ねていません")
        #expect(last == [viewerRange], "開き終わりがビューアの明るさではありません: \(last)")

        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
        #expect(viewer.morphDynamicRanges == [listRange], "閉じ終わりが一覧の明るさではありません: \(viewer.morphDynamicRanges)")
    }

    /// 動画とGIFの複製は、開閉の途中では、サムネイルの下にビューアで描いていたフレームも見せる。
    /// サムネイルに透明な部分があれば、開き始めと閉じ終わりにはフレームを見せない。残すと、透明な部分からフレームが見えたまま着き、着いたところで急に消えるため。
    /// 透明な部分がなければ、両端でもフレームを残す。薄くすると、重ねる途中のサムネイルから、奥に敷いた背景の色が透けるため。
    @Test(arguments: [true, false])
    func transitionHidesFrameAtTileOnlyUnderTransparentThumbnail(isTransparent: Bool) async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let list = UIScrollView(frame: harness.viewController.view.bounds)
        harness.viewController.view.addSubview(list)
        let row = UIView(frame: CGRect(x: 0, y: 200, width: list.bounds.width, height: 90))
        list.addSubview(row)
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 0, width: 160, height: 90)
        row.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .gifv,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        let thumbnail = UIGraphicsImageRenderer(size: tile.bounds.size).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: isTransparent ? 80 : 160, height: 90))
        }
        tile.applyLocal(thumbnail: thumbnail, kind: .gifv, description: "")
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        #expect(viewer.morphDynamicRanges.isEmpty == isTransparent, "開き始めの、サムネイルの下のフレームの見え方が違います")
        var showsFrame = false
        while viewer.isMoving {
            harness.frames.step()
            if viewer.isMoving, !viewer.morphDynamicRanges.isEmpty { showsFrame = true }
        }
        #expect(showsFrame, "開く途中にフレームが見えません")

        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        let underlay = try #require(row.subviews.compactMap { $0 as? FocusCroppedImageView }.first, "タイムラインの行の中へ複製を置いていません")
        harness.frames.runUntilStopped()
        #expect(viewer.morphDynamicRanges.isEmpty == isTransparent, "閉じ終わりの、サムネイルの下のフレームの見え方が違います")
        #expect(underlay.visibleDynamicRanges.allSatisfy { $0.alpha < 0.01 } == isTransparent, "閉じ終わりの、タイムラインの行の中の複製での、フレームの見え方が違います: \(underlay.visibleDynamicRanges)")
    }

    /// タイムラインで重ねた写真のように回して置いた起点からは、同じ角度と大きさから回しながら開き、開ききったらまっすぐにする。
    /// 閉じるときは、起点の角度と大きさまで回しながら戻す。外側に接する四角へ戻すと、閉じ終わりにまっすぐな四角から回した写真へ切り替わって見えるため。
    /// 写真の白いフチも、フチを含めた写真の枠から始めて開くにつれて細くしてなくし、閉じるときは元の太さに戻す。
    /// 写真が落とす影も、開き始めは同じ不透明度から薄くしてなくし、閉じ終わりには同じ不透明度に戻す。
    @Test func transitionFollowsRotationOfSource() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let rotation = 10 * CGFloat.pi / 180
        let border: CGFloat = 10
        let photo = UIView(frame: CGRect(x: 100, y: 200, width: 120, height: 120))
        photo.overrideUserInterfaceStyle = .light
        photo.transform = CGAffineTransform(rotationAngle: rotation)
        harness.viewController.view.addSubview(photo)
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: border, y: border, width: 100, height: 100)
        tile.viewerLook.paperBorder = (border, 12)
        tile.viewerLook.shadowOpacity = 0.2
        photo.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        #expect(abs(viewer.morphPlacement.shadowOpacity - 0.2) < 0.001, "開き始めの影が起点と違います: \(viewer.morphPlacement.shadowOpacity)")
        let window = try #require(tile.window)
        let source = tile.unrotatedFrame(in: window).insetBy(dx: -border, dy: -border)
        let startWidth = viewer.morphPlacement.unrotatedFrame.width
        let opening = viewer.morphPlacement
        // 開く間の複製は、ビューアの画面に載せている。
        let openingFrame = viewer.view.convert(opening.unrotatedFrame, to: window)
        #expect(abs(opening.rotation - rotation) < 0.001, "開き始めの角度が起点と違います: \(opening.rotation)")
        #expect(abs(opening.border - border) < 0.001, "開き始めに写真のフチを付けていません: \(opening.border)")
        // ビューアは常にダークだが、紙の色はライトの起点に合わせて白にする。
        let lightPaper = PhotoPaper.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        #expect(viewer.morphPaperColor == lightPaper, "ライトの起点なのに紙の色が白ではありません: \(viewer.morphPaperColor)")
        #expect(abs(openingFrame.width - source.width) < 0.5 && abs(openingFrame.midX - source.midX) < 0.5 && abs(openingFrame.midY - source.midY) < 0.5, "開き始めの枠が起点と違います: \(openingFrame) \(source)")
        // 画像が大きくなってからも細い線が残らないよう、前半で細くしきる。大きさの進捗が6割を超えたら、フチは残っていない。
        let targetWidth = viewer.view.bounds.width
        var sawThinning = false
        while viewer.isMoving {
            let placement = viewer.morphPlacement
            let grown = (placement.unrotatedFrame.width - startWidth) / (targetWidth - startWidth)
            if placement.border > 0, placement.border < border { sawThinning = true }
            #expect(grown < 0.6 || placement.border == 0, "広がってからもフチが残っています: 大きさ\(grown) フチ\(placement.border)")
            harness.frames.step()
        }
        #expect(sawThinning, "フチを細くしていく途中がありません")
        #expect(abs(viewer.morphPlacement.rotation) < 0.001, "開ききってもまっすぐになっていません")
        #expect(viewer.morphPlacement.border < 0.1, "開ききってもフチが残っています: \(viewer.morphPlacement.border)")
        #expect(viewer.morphPlacement.shadowOpacity == 0, "開ききっても影が残っています")

        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
        let closed = viewer.morphPlacement
        #expect(abs(closed.rotation - rotation) < 0.001, "閉じ終わりの角度が起点と違います: \(closed.rotation)")
        #expect(abs(closed.border - border) < 0.1, "閉じ終わりのフチの太さが写真と違います: \(closed.border)")
        #expect(abs(closed.shadowOpacity - 0.2) < 0.01, "閉じ終わりの影が起点と違います: \(closed.shadowOpacity)")
        #expect(abs(closed.unrotatedFrame.width - source.width) < 0.5 && abs(closed.unrotatedFrame.midX - source.midX) < 0.5 && abs(closed.unrotatedFrame.midY - source.midY) < 0.5, "閉じ終わりの枠が起点と違います: \(closed.unrotatedFrame) \(source)")
    }

    /// 開く途中でつかんだら、ボタン類はつかんだときの不透明度から薄くする。開いている度合いと指の位置から不透明度を決め直すと、
    /// 半分ほど開いたところでつかんだ瞬間に、ボタン類が一度に消える。
    @Test func grabbingWhileOpeningKeepsChromeAlpha() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 200, width: 160, height: 90)
        harness.viewController.view.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            description: "説明",
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        while viewer.chromeAlpha < 0.5 {
            harness.frames.step()
        }
        let before = viewer.chromeAlpha
        #expect(before < 0.95, "開く途中で止められていません: \(before)")

        viewer.beginDragging(at: CGPoint(x: 100, y: 300))
        viewer.updateDragging(translation: CGPoint(x: 0, y: 1))
        #expect(abs(viewer.chromeAlpha - before) < 0.05, "つかんだ瞬間にボタン類の不透明度が飛びました: \(before) → \(viewer.chromeAlpha)")
        viewer.updateDragging(translation: CGPoint(x: 0, y: viewer.view.bounds.height * 0.3))
        #expect(viewer.chromeAlpha == 0, "背景が半分透けてもボタン類が残っています: \(viewer.chromeAlpha)")

        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
    }

    /// 開く途中で左右にめくり始めたら、開ききった見え方に移しつつ、途中の見え方のスナップショットを手前に残してフェードアウトする。
    /// スナップショットを残さないと、半分開いた小さい画像と透けた背景が、画面いっぱいの画像と黒い背景に1フレームで替わる。
    @Test func pagingWhileOpeningFadesOutInterruptedMotion() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 200, width: 160, height: 90)
        harness.viewController.view.addSubview(tile)
        let attachments = ["1", "2"].map { id in
            MediaAttachment(
                id: id,
                type: .image,
                url: nil,
                previewUrl: nil,
                meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
                blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
            )
        }
        tile.apply(attachments[0], hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: attachments,
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        harness.frames.step()
        harness.frames.step()
        #expect(viewer.isMoving)

        viewer.pageViewController(UIPageViewController(), willTransitionTo: [])
        #expect(!viewer.isMoving, "めくり始めても開く動きが残っています")
        let copy = try #require(viewer.interruptedMotionCopy, "途中の見え方を残していません")
        #expect(copy.window === viewer.view.window && copy.frame == viewer.view.window?.bounds)
        #expect(!copy.isUserInteractionEnabled, "めくる指をスナップショットが受けます")

        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
    }

    /// 起点がほかの添付ファイルを描いていても（タイムラインで重ねた3枚目の写真が4枚目の起点になるとき）、起点の上に重なっている写真は複製の手前に重ねる。
    /// 画像を使わないことと、重なっているビューを重ねないことは別で、重ねないと戻る画像が手前の写真を覆う。
    @Test func sourceOverlapIsKeptWhenSourceShowsOtherAttachment() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 200, width: 100, height: 100)
        harness.viewController.view.addSubview(tile)
        let above = UIView(frame: CGRect(x: 60, y: 240, width: 100, height: 100))
        above.backgroundColor = .white
        harness.viewController.view.addSubview(above)
        let attachments = ["3", "4"].map { id in
            MediaAttachment(
                id: id,
                type: .image,
                url: nil,
                previewUrl: nil,
                meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
                blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
            )
        }
        tile.apply(attachments[0], hiddenCount: 0, isCovered: false, policy: .offline)
        tile.standsInForOtherAttachments = true
        tile.overlappingViews = [above]
        MediaViewerController.present(
            attachments: attachments,
            startIndex: 1,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        #expect(viewer.showsSourceOverlap, "起点の上に重なっている写真を重ねていません")
        harness.frames.runUntilStopped()
        viewer.dismiss(animated: false)
    }

    /// 縮めて置いた起点（タイムラインで傾けずに重ねた奥の写真）へは、縮めた大きさと、同じ倍率で細くしたフチへ閉じる。
    /// 起点が中身を描かず暗くしていれば、着くまでにその見え方へ移す。着いたところで画像の領域が急に紙に替わらないようにする。
    @Test func closingFollowsScaleOfSource() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let scale: CGFloat = 0.8
        let border: CGFloat = 10
        let photo = UIView(frame: CGRect(x: 100, y: 200, width: 120, height: 120))
        photo.transform = CGAffineTransform(scaleX: scale, y: scale)
        harness.viewController.view.addSubview(photo)
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: border, y: border, width: 100, height: 100)
        tile.viewerLook.paperBorder = (border, 12)
        photo.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        harness.frames.runUntilStopped()
        tile.viewerLook.contentOpacity = 0
        tile.viewerLook.dimming = 0.12
        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
        let window = try #require(tile.window)
        let expected = tile.convert(tile.bounds, to: window).insetBy(dx: -border * scale, dy: -border * scale)
        let closed = viewer.morphPlacement
        #expect(abs(closed.unrotatedFrame.width - expected.width) < 0.5 && abs(closed.unrotatedFrame.midY - expected.midY) < 0.5, "閉じ終わりの枠が縮めた写真と違います: \(closed.unrotatedFrame) \(expected)")
        #expect(abs(closed.border - border * scale) < 0.1, "閉じ終わりのフチが縮めた太さと違います: \(closed.border)")
        #expect(closed.contentOpacity < 0.01, "閉じ終わりに中身が残っています: \(closed.contentOpacity)")
        #expect(abs(closed.dimming - 0.12) < 0.01, "閉じ終わりの暗さが起点と違います: \(closed.dimming)")
    }

    /// 開く途中は、バーの下のサムネイルと同じ見え方から始めるため、サムネイルを含むタイムラインの行の中にも複製を置く。開ききったら外し、最前面の複製のマスクも外す。
    @Test func openingDrawsUnderBarsUntilOpened() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        // 下端をバーに見立てたタイムライン。サムネイルの下半分がバーに隠れる。
        let list = UIScrollView(frame: harness.viewController.view.bounds)
        list.contentInsetAdjustmentBehavior = .never
        list.contentInset.bottom = 100
        harness.viewController.view.addSubview(list)
        let row = UIView(frame: CGRect(x: 0, y: list.bounds.height - 145, width: list.bounds.width, height: 90))
        list.addSubview(row)
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 0, width: 160, height: 90)
        tile.viewerLook.paperBorder = (2, 3)
        tile.viewerLook.shadowOpacity = 0.2
        row.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 1_600, height: 900)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        #expect(row.subviews.contains { $0 !== tile }, "開く途中にタイムラインの行の中へ複製を置いていません")
        // バーの奥に描き分ける間は動かす複製を薄くするが、影は起点と同じ不透明度で残す。
        harness.frames.step()
        #expect(viewer.morphPlacement.shadowOpacity > 0.15, "バーの奥に描き分ける開き始めに影が消えています: \(viewer.morphPlacement.shadowOpacity)")

        harness.frames.runUntilStopped()
        #expect(!viewer.isMoving)
        #expect(row.subviews.allSatisfy { $0 === tile }, "開ききったあともタイムラインの行の中に複製が残っています")
        viewer.dismiss(animated: false)
    }

    /// 動画の回転情報から、再生中のフレームを表示と同じ向きにする回転方法を決定する。端末を縦にして撮った動画は右へ90°回転させる。
    @Test func frameOrientationFollowsVideoRotation() {
        #expect(PlayerPageController.orientation(of: .identity) == .up)
        #expect(PlayerPageController.orientation(of: CGAffineTransform(rotationAngle: .pi / 2)) == .right)
        #expect(PlayerPageController.orientation(of: CGAffineTransform(rotationAngle: .pi)) == .down)
        #expect(PlayerPageController.orientation(of: CGAffineTransform(rotationAngle: -.pi / 2)) == .left)
        // 回転のほかに平行移動を含んでいても、向きだけで決める。
        #expect(PlayerPageController.orientation(of: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1_080, ty: 0)) == .right)
    }

    /// ローカルにプレビューもぼかしもない画像でも、開く途中に元の画像が届いたら、複製をその画像に差し替える。
    @Test func morphFollowsImageThatArrivesWhileOpening() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let arriving = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36), format: format).image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        let data = try #require(arriving.pngData())
        let arrival = Gate()
        let store = MediaImageStore(files: .temporary()) { _, _ in
            try await arrival.wait()
            return data
        }
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 200, width: 160, height: 90)
        harness.viewController.view.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: URL(string: "https://files.example.social/original/1.png"),
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 64, height: 36))
        )
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: store,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: {},
            // 開く途中に届いたことを確かめるため、フレームを進めずに開く途中のまま止めておく。
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        arrival.open()

        try await waitUntil { viewer.morphImage?.size == arriving.size }
        #expect(viewer.isMoving, "複製を差し替える前に開き終わりました")
        // 動かさずに閉じると、止めておいた開く動きが残るので、開く動きを止める閉じ方で閉じる。
        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
    }

    /// タイムラインのサムネイルが読めずにblurhashのぼかしから開いた画像は、元の画像が届いたら、ページも開く途中の複製も、ぼかしから薄くして入れ替える。
    @Test func originalReplacesBlurhashWithCrossfade() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let arriving = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36), format: format).image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        let data = try #require(arriving.pngData())
        let arrival = Gate()
        let store = MediaImageStore(files: .temporary()) { _, _ in
            try await arrival.wait()
            return data
        }
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 200, width: 160, height: 90)
        harness.viewController.view.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: URL(string: "https://files.example.social/original/1.png"),
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 64, height: 36)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: store,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in nil },
            onDismiss: {},
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        harness.frames.runUntilStopped()
        // 起点がないので薄くして開き、つかんで複製を出してから届ける。
        viewer.beginDragging(at: CGPoint(x: 100, y: 300))
        #expect(viewer.isContentHiddenForTransition)
        arrival.open()

        try await waitUntil { viewer.morphImage?.size == arriving.size }
        #expect(viewer.morphImageCrossfadeDuration == timing.placeholderFadeDuration, "複製をぼかしから1フレームで差し替えています")
        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
    }

    /// ビューアはタイムラインを残したまま上に重ねるため、開いている間も閉じたあとも、タイムラインの読んでいる位置を動かさない。
    @Test func timelineKeepsPositionWhileViewerOpensAndCloses() async throws {
        let harness = try TimelineHarness(notices: notices)
        defer { harness.tearDown() }
        let statuses = StatusFactory.make(count: 60, startingAt: 1_000)
        harness.setStatuses(statuses)
        harness.scroll(toFraction: 0.5)
        let offset = harness.collectionView.contentOffset
        let anchor = try #require(harness.viewController.displayedItemIDs.first { harness.windowMinY(of: $0) != nil })
        let anchorY = try #require(harness.windowMinY(of: anchor))
        let tile = MediaTileView(store: .offline)
        tile.frame = CGRect(x: 20, y: 300, width: 160, height: 90)
        harness.viewController.view.addSubview(tile)
        let attachment = MediaAttachment(
            id: "1",
            type: .image,
            url: nil,
            previewUrl: nil,
            meta: MediaAttachment.Meta(original: MediaAttachment.Size(width: 900, height: 1_600)),
            blurhash: "LEHV6nWB2yk8pyo0adR*.7kCMdnj"
        )
        tile.apply(attachment, hiddenCount: 0, isCovered: false, policy: .offline)
        MediaViewerController.present(
            attachments: [attachment],
            startIndex: 0,
            store: .offline,
            dragToDismiss: drag,
            timing: timing,
            from: harness.viewController,
            sourceTile: { _ in tile },
            onDismiss: { harness.viewController.reportVisibleItems() },
            frameSource: harness.frames
        )
        let viewer = try #require(harness.viewController.presentedViewController as? MediaViewerController)
        try await waitUntil { viewer.isContentHiddenForTransition }
        harness.frames.runUntilStopped()
        #expect(!viewer.isMoving)
        harness.viewController.view.window?.layoutIfNeeded()

        #expect(harness.collectionView.contentOffset == offset, "開いている間にタイムラインが動きました")
        #expect(harness.windowMinY(of: anchor) == anchorY)

        viewer.close()
        try await waitUntil { harness.viewController.presentedViewController == nil }
        harness.frames.runUntilStopped()
        #expect(!tile.isConcealedForViewer)
        harness.viewController.view.window?.layoutIfNeeded()

        #expect(harness.collectionView.contentOffset == offset, "閉じたあとにタイムラインが動きました")
        #expect(harness.windowMinY(of: anchor) == anchorY)
    }
}

/// テストの写真の保存先が受け取ったファイル。
@MainActor
private final class SavedFiles {
    var files: [URL] = []
}

/// ダウンロード処理とテストの間で受け渡すフラグ。
private final class Flag: Sendable {
    private let value = Mutex(false)

    var isSet: Bool { value.withLock { $0 } }

    func set() {
        value.withLock { $0 = true }
    }
}

@MainActor
private final class OpenedLists {
    var presenters: [UIViewController] = []
}

/// URLごとに決めたステータスと`Content-Type`を、本文なしで返す。自分のサーバーの名前と上限を読む`api/v2/instance`には、ホストの名前と上限を返し、通信の記録に入れない。
private final class HeadTransport: HTTPTransport {
    private let responses: [URL: (Int, String)]
    private let lengths: [URL: Int]
    private let requested = Mutex<[URL]>([])

    var requestedURLs: [URL] { requested.withLock { $0 } }

    init(_ responses: [URL: (Int, String)], lengths: [URL: Int] = [:]) {
        self.responses = responses
        self.lengths = lengths
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        if url.path() == "/api/v2/instance" {
            let body = Data(#"{"domain":"\#(url.host() ?? "")","configuration":{"media_attachments":{"image_size_limit":16777216,"video_size_limit":103809024}}}"#.utf8)
            return (body, try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])))
        }
        requested.withLock { $0.append(url) }
        let (status, type) = try #require(responses[url], "想定していないURLへの通信: \(url)")
        var headers = ["Content-Type": type]
        headers["Content-Length"] = lengths[url].map(String.init)
        return (Data(), try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)))
    }
}
