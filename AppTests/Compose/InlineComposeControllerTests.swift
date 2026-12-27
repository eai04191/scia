import PhotosUI
@testable import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 投稿欄を実際のウィンドウに載せ、開閉や返信先の付け替えで行が崩れないことを確かめる。
@MainActor
@Suite(.scratch, .serialized, .failureState)
final class InlineComposeControllerTests {
    private let window: UIWindow
    private let drawer = HierarchyDrawer()
    private let composer: InlineComposeController
    private let settings: AppSettings
    private let tuning = TuningStore(defaults: nil)
    /// ウィンドウ内のアニメーション時間。実時間では進まず、テストが進めた分だけ進む。
    private let clock: LayerClock

    /// Swift Testingはテスト終了後のスイートインスタンスをメインスレッド外で解放する。保持しているウィンドウやビューもそこで解放され、UIKitの解放がバックグラウンドで走ると、
    /// 後続テストの描画と競合して解放中のウィンドウへのweak参照や解放済みビューにアクセスしクラッシュする。メインスレッドで解放させる。
    isolated deinit {}

    init() throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "テストのホストアプリにウィンドウシーンがありません"
        )
        let tabBarController = UITabBarController(tabs: [UITab(title: "ホーム", image: nil, identifier: "home") { _ in UIViewController() }])
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = tabBarController
        window.makeKeyAndVisible()
        let defaults = TestScratch.defaults("InlineComposeControllerTests")
        settings = AppSettings(defaults: defaults)
        // アニメーション完了を待つだけのテストが本来の時間を待たずに済むよう、変形・展開アニメーションを短くする。
        // 途中で状態を確認するテストや次の操作を送るテストはタイミングをアプリの既定時間に合わせて決めているため、useDefaultAnimationDurations()で戻す。
        tuning.setValue(0.05, for: TuningCatalog.composeMorphDuration)
        tuning.setValue(0.05, for: TuningCatalog.composeExpandDuration)
        composer = InlineComposeController(model: ComposeModel<UIImage>(tasks: TaskScope(), myAccountID: "1", backgroundTime: { _ in {} }) { _ in }, tuning: tuning, settings: settings)
        composer.install(in: tabBarController)
        window.layoutIfNeeded()
        clock = LayerClock(freezing: window.layer)
        useLayerClock(in: composer)
        hideSoftwareKeyboard()
    }

    /// 開閉アニメーションは、次のRunLoopで目標位置を再計測し、残り時間で方向転換する。残りを実時間で測ると、再計測までにかかった実時間の分だけ
    /// 方向転換の時間が短くなり、途中フレームの位置が実行ごとに変わる（10ミリ秒で宛先グループの位置が0.15ptほど変わった）。停止させたレイヤーの時計で計測させる。
    private func useLayerClock(in composer: InlineComposeController) {
        composer.mediaTime = { [clock] in clock.now }
    }

    /// 実物のキーボードを出さない。シミュレーターのハードウェアキーボードが外れていても、結果が変わらないようにする。キーボードの動きは、テストが通知で送る。
    private func hideSoftwareKeyboard() {
        for textView in textViews(in: window) { textView.inputView = UIView(frame: .zero) }
    }

    private func status(id: String) throws -> Status {
        Status(
            id: id,
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: URL(string: "https://example.social/a.png")),
            content: "",
            spoilerText: "",
            url: nil
        )
    }

    /// 開閉のアニメーションの途中で、返信先の変更が反映されても、返信先のラベルの行と入力欄が重ならない。
    @Test func replyRowKeepsItsSpaceAcrossRepeatedReplies() async throws {
        defer { window.isHidden = true }
        for round in 0..<4 {
            composer.reply(to: try status(id: "\(10 + round)"))
            try await waitUntilSettled()
            window.layoutIfNeeded()
            #expect(composer.overlappingRows.isEmpty, "\(round)回目に返信を始めたとき、行が重なりました\n\(composer.stateDump())")

            composer.endEditing()
            try await waitUntilSettled()
            window.layoutIfNeeded()
            #expect(composer.overlappingRows.isEmpty, "\(round)回目に閉じたとき、行が重なりました\n\(composer.stateDump())")
        }
    }

    /// 書いている途中で別の投稿へ返信し直したり、閉じる途中やラベルを外した直後に返信を始めたりしても、行が重ならない。
    /// 待ち時間を変えて、アニメーションのさまざまなタイミングに次の操作を送る。
    @Test(arguments: [0, 30, 120, 250])
    func replyRowKeepsItsSpaceWhenInterrupted(waitMilliseconds: Int) async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        let wait = TimeInterval(waitMilliseconds) / 1000
        composer.reply(to: try status(id: "10"))
        try await clock.advance(by: wait)
        composer.reply(to: try status(id: "11"))
        try await clock.advance(by: wait)
        composer.endEditing()
        try await clock.advance(by: wait)
        composer.reply(to: try status(id: "12"))
        try await clock.advance(by: wait)
        composer.model.setReplyTarget(nil)
        try await clock.advance(by: wait)
        composer.reply(to: try status(id: "13"))
        try await waitUntilSettled()
        window.layoutIfNeeded()

        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")
    }

    /// 投稿へ返信したあと、同じ投稿のブーストを返信に選び直しても、ラベルが縮まずに宛先の文字が収まる。
    @Test func replyChipKeepsWidthWhenReselectingBoostOfSameStatus() async throws {
        defer { window.isHidden = true }
        let original = try status(id: "10")
        let booster = Account(id: "3", username: "carol", acct: "carol", displayName: "Carol", avatar: URL(string: "https://example.social/c.png"))
        let boost = Status(id: "20", createdAt: Date(timeIntervalSince1970: 0), account: booster, content: "", spoilerText: "", url: nil, reblog: original)

        composer.reply(to: original)
        try await waitUntilSettled()
        composer.reply(to: boost)
        try await waitUntilSettled()
        window.layoutIfNeeded()

        let button = try #require(buttons(in: window).first { $0.configuration?.title?.hasSuffix("への返信") == true })
        #expect(button.configuration?.title == "@bobへの返信")
        expectChipFitsTitle(button)
    }

    /// 返信先を外すと、行はフェードアウトしながら縮み、完了後に非表示になる。消えていく途中もラベルの文字は残る。
    @Test func clearingReplyFadesOutRow() async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        composer.reply(to: try status(id: "10"))
        try await waitUntilSettled()
        let button = try #require(buttons(in: window).first { $0.configuration?.title?.hasSuffix("への返信") == true })

        composer.model.setReplyTarget(nil)
        try await clock.advance(by: 0.08)
        let presentation = try #require(button.superview?.layer.presentation())
        #expect(presentation.opacity > 0 && presentation.opacity < 1, "ラベルがパッと消えました: opacity=\(presentation.opacity)")
        #expect(button.configuration?.title?.hasSuffix("への返信") == true, "消えていく途中でラベルの文字が消えました")

        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(button.superview?.isHidden == true)
        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")
    }

    /// ラベルが消えていく途中に別の投稿の返信を選んでも、ラベルは出たままで崩れない。
    @Test func replyingWhileReplyRowFadesOut() async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        composer.reply(to: try status(id: "10"))
        try await waitUntilSettled()

        composer.model.setReplyTarget(nil)
        try await clock.advance(by: 0.10)
        composer.reply(to: try status(id: "11"))
        try await waitUntilSettled()
        window.layoutIfNeeded()

        let button = try #require(buttons(in: window).first { $0.configuration?.title?.hasSuffix("への返信") == true })
        let row = try #require(button.superview)
        #expect(!row.isHidden && row.alpha == 1, "ラベルが出ていません: hidden=\(row.isHidden) alpha=\(row.alpha)")
        expectChipFitsTitle(button)
        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")
    }

    /// 添付の長押しでメニューを出すと、iOSがソフトウェアキーボードを隠す。その間もバーを現在位置に固定し、キーボードが戻ったら固定を外す。
    @Test func contextMenuHoldsBarUntilKeyboardReturns() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        postKeyboardFrame(height: 336)

        showContextMenu()
        #expect(composer.isBarHeld, "メニューを出しても、バーを留めていません\n\(composer.stateDump())")
        postKeyboardFrame(height: 0)
        endContextMenu()
        #expect(composer.isBarHeld, "キーボードが戻る前に、バーを外しました\n\(composer.stateDump())")
        postKeyboardFrame(height: 336)
        #expect(!composer.isBarHeld, "キーボードが戻っても、バーを留めたままです\n\(composer.stateDump())")
    }

    /// メディア選択シートを閉じた後は、メニューを出すとすぐ、iOSが高さの変わらないキーボードのフレームを通知してくる。
    /// それをキーボードが戻ったと解釈すると、メニューを出した瞬間にバーの固定を外し、隠れるキーボードに追従して下げてしまう。
    @Test func contextMenuKeepsBarHeldWhenKeyboardFrameRepeats() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        postKeyboardFrame(height: 336)

        showContextMenu()
        postKeyboardFrame(height: 336)
        #expect(composer.isBarHeld, "キーボードが隠れる前に、バーを外しました\n\(composer.stateDump())")
    }

    /// メニュー表示中にキーボードが隠れても、通知が届かないことがある。閉じ始めたときにキーボードがまだ隠れていれば、バーの固定を外さない。
    /// 外すと、バーがキーボードのレイアウトガイドに追従して一度下がり、選択した画像が上から降りてくるように戻ってしまう。
    @Test func contextMenuKeepsBarHeldWhenKeyboardHidWithoutNotification() async throws {
        defer { window.isHidden = true }
        var guideHeight: CGFloat = 336
        composer.measureKeyboardGuideHeight = { _ in guideHeight }
        composer.beginEditing()
        try await waitUntilSettled()
        postKeyboardFrame(height: 336)

        showContextMenu()
        guideHeight = 34
        endContextMenu()
        #expect(composer.isBarHeld, "キーボードが隠れたまま、バーを外しました\n\(composer.stateDump())")
        guideHeight = 336
        postKeyboardFrame(height: 336)
        #expect(!composer.isBarHeld, "キーボードが戻っても、バーを留めたままです\n\(composer.stateDump())")
    }

    /// ハードウェアキーボードのようにキーボードが隠れなければ、メニューを閉じた時点でバーの固定を外す。
    @Test func contextMenuReleasesBarWhenKeyboardStayed() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        postKeyboardFrame(height: 336)

        showContextMenu()
        endContextMenu()
        #expect(!composer.isBarHeld, "メニューを閉じても、バーを留めたままです\n\(composer.stateDump())")
    }

    /// サイズが空のキーボードフレームが届いても、画面上端までキーボードが上がったとは解釈しない。
    /// 解釈すると、メディア選択シートを画面全体の高さで表示し、バーを画面外に固定してしまう。
    @Test func emptyKeyboardFrameIsNotRememberedAsKeyboardHeight() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [UIResponder.keyboardFrameEndUserInfoKey: CGRect.zero])
        #expect(composer.stateDump().contains("lastKeyboardHeight: nil"), "大きさのない枠を、キーボードの高さとして記録しました\n\(composer.stateDump())")
    }

    /// アプリ内Safariを閉じて画面が縮んでいても、メディア選択シートに使うキーボードの高さは、画面の下端から計測する。
    /// 縮んだ画面との重なり分で測ると、シートがキーボードより低くなる。
    @Test func rememberedKeyboardHeightIsMeasuredFromScreenBottom() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        let host = try #require(window.rootViewController)
        host.view.frame.size.height = window.bounds.height - 100
        let keyboard = CGRect(x: 0, y: window.bounds.height - 336, width: window.bounds.width, height: 336)
        NotificationCenter.default.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [UIResponder.keyboardFrameEndUserInfoKey: keyboard])
        #expect(composer.stateDump().contains("lastKeyboardHeight: 336.0"), "\(composer.stateDump())")
    }

    /// ハードウェアキーボード接続時はキーボードが上がらず、表示完了通知も来ない。メディア選択シートを閉じて入力欄に戻ったら、
    /// その時点でバーをシート上端の固定から外し、入力欄に追従させる。
    @Test func closingMediaPickerWithoutSoftwareKeyboardReleasesBar() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        composer.model.apply(configuration: InstanceConfiguration(maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 4, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown), defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        postKeyboardFrame(height: 0)
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let mediaButton = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeToolItem.media.title })

        mediaButton.sendActions(for: .primaryActionTriggered)
        try await clock.advance { window.rootViewController?.presentedViewController is PHPickerViewController }
        #expect(window.rootViewController?.presentedViewController is PHPickerViewController, "シートが表示されませんでした: \(String(describing: window.rootViewController?.presentedViewController))")
        #expect(composer.stateDump().contains("mediaPicker: shown"), "シートが開きませんでした\n\(composer.stateDump())")
        #expect(composer.isBarHeld, "シートを開いても、バーを留めていません\n\(composer.stateDump())")

        mediaButton.sendActions(for: .primaryActionTriggered)
        try await clock.advance { composer.stateDump().contains("mediaPicker: nil") }
        #expect(composer.stateDump().contains("mediaPicker: nil"), "シートが閉じませんでした\n\(composer.stateDump())")
        #expect(composer.stateDump().contains("editing: true"), "シートを閉じると書き終えたことになりました\n\(composer.stateDump())")
        #expect(!composer.isBarHeld, "キーボードが上がらないのに、バーをシートの上端に留めたままです\n\(composer.stateDump())")
    }

    /// メディア選択シートを出したまま投稿ボタンを選択したら、添付のアップロード完了を待つ前にシートを閉じる。待機中にシートで選び直せないようにするため。
    @Test func submittingWhileMediaPickerIsShownClosesIt() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let uploading = Gate()
        let media = ComposeMediaService<UIImage>(
            upload: { upload in
                try await uploading.wait()
                return MediaAttachment(id: "m-\(upload.filename)", type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil)
            },
            waitUntilProcessed: { id in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            updateDescription: { id, _ in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            makeThumbnail: { _ in nil },
            unprocessableImageTypes: { [] },
            recordUnprocessableImageType: { _ in },
            preparation: { .keepsOriginal }
        )
        var sent: [StatusDraft] = []
        let composer = try installComposer(media: media) { sent.append($0) }
        composer.model.apply(configuration: InstanceConfiguration(maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 4, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown), defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        try await waitUntilSettled()
        let mediaButton = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeToolItem.media.title })
        mediaButton.sendActions(for: .primaryActionTriggered)
        try await clock.advance { window.rootViewController?.presentedViewController is PHPickerViewController }
        composer.model.applyPickerSelection([try pickedImage()])
        try await waitUntil { uploading.waiterCount == 1 }

        let send = try #require(buttons(in: window).first { $0.accessibilityLabel == "投稿" })
        send.sendActions(for: .primaryActionTriggered)
        try await waitUntil { composer.model.isWaitingForMedia }
        try await clock.advance { composer.stateDump().contains("mediaPicker: nil") }
        #expect(composer.stateDump().contains("mediaPicker: nil"), "シートが閉じませんでした\n\(composer.stateDump())")
        #expect(sent.isEmpty)

        uploading.open()
        try await waitUntil { !composer.model.isPosting }
        #expect(sent.map(\.mediaIDs) == [["m-a.jpg"]])
    }

    /// 予約の再投稿中に返信を選ぶと、何も起きないのではなく、再投稿を続けたまま返信先を付け替える。
    @Test func replyingWhileRewritingScheduleSwapsTarget() async throws {
        defer { window.isHidden = true }
        let scheduled = ScheduledStatus(id: "70", scheduledAt: Date(timeIntervalSince1970: 2_000_000_000), params: ScheduledStatus.Params(text: "予約した本文"))
        #expect(composer.model.beginRewriting(scheduled))
        let target = try status(id: "9")

        composer.reply(to: target)
        try await waitUntilSettled()

        #expect(composer.model.rewritingSchedule == scheduled)
        #expect(composer.model.replyTo?.id == "9")
        #expect(composer.model.rewriteChipTitle == "@\(target.account.acct)への返信の予約を再投稿中")
        #expect(composer.stateDump().contains("editing: true"))
    }

    /// 書いているアカウントのサーバーの投稿を指していて、今のアカウントに戻せない書きかけ。
    enum FixedAccountDraft: CaseIterable {
        case editing, redrafting, rewritingSchedule
    }

    /// 書いているほかのアカウントの行の×は、今のアカウントに戻せない間は隠す。選択しても何も起きないため。
    @Test(arguments: FixedAccountDraft.allCases)
    func accountClearButtonHidesWhileAccountIsFixed(draft: FixedAccountDraft) async throws {
        defer { window.isHidden = true }
        composer.writingAccount = InlineComposeController.WritingAccount(username: "bob", avatar: nil)
        composer.beginEditing()
        try await waitUntilSettled()
        let clear = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeTexts.switchToCurrentAccount })
        #expect(clear.alpha == 1)

        let source = StatusSource(id: "10", text: "前の本文", spoilerText: "")
        let started = switch draft {
        case .editing: composer.model.beginEditing(try status(id: "10"), source: source)
        case .redrafting: composer.model.beginRedrafting(try status(id: "10"), source: source)
        case .rewritingSchedule: composer.model.beginRewriting(ScheduledStatus(id: "70", scheduledAt: Date(timeIntervalSince1970: 2_000_000_000), params: ScheduledStatus.Params(text: "予約した本文")))
        }
        #expect(started)
        try await waitUntilSettled()

        #expect(clear.alpha == 0)
        #expect(!clear.isUserInteractionEnabled)
        #expect(!clear.isAccessibilityElement)
    }

    /// メディア選択シートを出したまま投稿ボタンで送信したら、シートが閉じた時点で編集終了を通知する。
    /// 通知しないと、編集開始時に閉じたアプリ内Safariが、次の編集終了まで戻らない。
    @Test func postingFromAboveSheetReportsEndOfEditing() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        var sent: [StatusDraft] = []
        let composer = try installComposer { sent.append($0) }
        var endedEditing = 0
        composer.onEndEditing = { endedEditing += 1 }
        composer.model.apply(configuration: InstanceConfiguration(maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 4, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown), defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        try await waitUntilSettled()
        composer.model.text = "本文"
        let mediaButton = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeToolItem.media.title })
        mediaButton.sendActions(for: .primaryActionTriggered)
        try await clock.advance { window.rootViewController?.presentedViewController is PHPickerViewController }

        let send = try #require(buttons(in: window).first { $0.accessibilityLabel == "投稿" })
        send.sendActions(for: .primaryActionTriggered)
        try await waitUntil { sent.count >= 1 && !composer.model.isPosting }
        try await clock.advance { composer.stateDump().contains("mediaPicker: nil") }

        #expect(composer.stateDump().contains("editing: false"), "送っても書いている状態のままです\n\(composer.stateDump())")
        #expect(endedEditing == 1)
    }

    /// 入力欄の中でスクロールするほど書いてから行を消して収まる長さに戻すと、入力欄は書いた行の高さまで縮み、潰れない。
    @Test(arguments: [5, 6])
    func textViewKeepsHeightWhenShrinkingBelowScrollLimit(lines: Int) async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        composer.model.text = (1...lines).map { "\($0)" }.joined(separator: "\n")
        try await waitUntilSettled()
        window.layoutIfNeeded()

        composer.model.text = (1...4).map { "\($0)" }.joined(separator: "\n")
        try await waitUntilSettled()
        window.layoutIfNeeded()

        let textView = try #require(textViews(in: window).first)
        let fitting = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
        #expect(textView.bounds.height >= fitting - 0.5, "入力欄が4行の高さより縮みました: \(textView.bounds.height) / \(fitting)\n\(composer.stateDump())")
        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")
    }

    /// 注意書きの欄を出す途中で外したり、外す途中で出し直したりしても、行が重ならず、最後の状態で止まる。
    /// 待ち時間を変えて、アニメーションのさまざまなタイミングに次の操作を送る。
    @Test(arguments: [0, 30, 120, 250])
    func spoilerRowKeepsItsSpaceWhenToggledDuringAnimation(waitMilliseconds: Int) async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        let wait = TimeInterval(waitMilliseconds) / 1000
        composer.beginEditing()
        try await waitUntilSettled()
        for shows in [true, false, true, false, true] {
            composer.model.showsSpoiler = shows
            try await clock.advance(by: wait)
        }
        try await waitUntilSettled()
        window.layoutIfNeeded()

        let row = try #require(textFields(in: window).first?.superview?.superview)
        #expect(!row.isHidden && row.alpha == 1, "注意書きの欄が出ていません: hidden=\(row.isHidden) alpha=\(row.alpha)")
        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")
    }

    /// 英字の後ろに記号をペーストしたとき、本文と注意書きの欄は、iOS標準の入力欄と同じ文字になる。
    /// iOSのスマート挿入は設定のスマート句読点に従うので、端末の設定がどちらでも、標準の入力欄と比べる。
    @Test func pasteMatchesStandardTextInput() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        composer.model.showsSpoiler = true
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        let spoilerField = try #require(textFields(in: window).first { $0.placeholder?.hasPrefix("注意書き") == true })
        let standardView = UITextView()
        let standardField = UITextField()
        for view in [standardView, standardField] as [UIView] {
            view.frame = CGRect(x: 0, y: 0, width: 200, height: 44)
            window.addSubview(view)
        }
        defer {
            standardView.removeFromSuperview()
            standardField.removeFromSuperview()
        }

        var viewTexts: [String] = []
        for view in [standardView, textView] {
            view.becomeFirstResponder()
            view.insertText("abc")
            view.paste(itemProviders: [NSItemProvider(object: "─" as NSString)])
            try await waitUntil { view.text != "abc" }
            viewTexts.append(view.text)
        }
        #expect(viewTexts[1] == viewTexts[0], "本文が標準の入力欄と違います: \(viewTexts)")

        var fieldTexts: [String] = []
        for field in [standardField, spoilerField] {
            field.becomeFirstResponder()
            field.insertText("abc")
            field.paste(itemProviders: [NSItemProvider(object: "─" as NSString)])
            try await waitUntil { field.text != "abc" }
            fieldTexts.append(field.text ?? "")
        }
        #expect(fieldTexts[1] == fieldTexts[0], "注意書きが標準の入力欄と違います: \(fieldTexts)")
    }

    /// 投稿欄の、文字を書く欄。
    enum WritingField: CaseIterable {
        case text, spoiler, poll
    }

    /// フォロワー限定の投稿への返信を`field`の欄に書いてから返信をやめ、範囲が残っている投稿欄。書いた欄を返す。
    private func writeDetachedReply(in field: WritingField) async throws -> any UITextInput & UIView {
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.model.setReplyTarget(Status(
            id: "10", createdAt: Date(timeIntervalSince1970: 0), account: try status(id: "10").account, content: "", spoilerText: "", url: nil, visibility: .private
        ))
        composer.beginEditing()
        switch field {
        case .text: break
        case .spoiler: composer.model.showsSpoiler = true
        case .poll: composer.model.addPoll()
        }
        try await waitUntilSettled()
        let input: any UITextInput & UIView = switch field {
        case .text: try #require(textViews(in: window).first)
        case .spoiler: try #require(textFields(in: window).first { $0.placeholder?.hasPrefix("注意書き") == true })
        case .poll: try #require(textFields(in: window).first { $0.placeholder?.hasPrefix("注意書き") != true })
        }
        input.becomeFirstResponder()
        input.insertText("内緒の話")
        composer.model.setReplyTarget(nil)
        try await waitUntilSettled()
        #expect(composer.model.visibility == .private)
        return input
    }

    private func selectAll(in input: any UITextInput) {
        input.selectedTextRange = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument)
    }

    private func text(in input: any UITextInput) -> String {
        input.textRange(from: input.beginningOfDocument, to: input.endOfDocument).flatMap(input.text(in:)) ?? ""
    }

    /// 全部なくなった文を戻す方法。
    enum Restoring {
        case undo, paste
        /// 外した注意書きの欄を、もう一度出す。
        case showingSpoiler
    }

    /// 書いたものが全部なくなったあとに文が戻っても、公開範囲は変えない。
    @Test(arguments: [(WritingField.text, Restoring.undo), (.spoiler, .undo), (.poll, .undo), (.text, .paste), (.spoiler, .paste), (.poll, .paste), (.spoiler, .showingSpoiler)])
    func returningTextKeepsReach(field: WritingField, way: Restoring) async throws {
        defer { window.isHidden = true }
        let input = try await writeDetachedReply(in: field)
        if way == .showingSpoiler {
            composer.model.showsSpoiler = false
            try await waitUntilSettled()
        } else {
            selectAll(in: input)
            input.deleteBackward()
            #expect(!input.hasText)
        }
        #expect(composer.model.visibility == .public)

        switch way {
        case .undo: input.undoManager?.undo()
        case .paste: (input as UIView).paste(itemProviders: [NSItemProvider(object: "内緒の話" as NSString)])
        case .showingSpoiler: composer.model.showsSpoiler = true
        }
        try await waitUntil { text(in: input) == "内緒の話" }
        try await waitUntilSettled()
        #expect(composer.model.visibility == .public)
    }

    /// 選択した文字を別の文字に置き換える方法。
    enum Replacement {
        /// キーボードから1文字を打つ。
        case character
        /// 変換候補の選択などで、キーボードから2文字以上が一度に入る。
        case word
        case paste
        /// ユーザーのメニューの「メンション」で、カーソルの位置に入れる。入るのは本文だけ。
        case mention
        case emoji
    }

    /// キーボードから打ったときと同じく、`input`の`range`を変えてよいかを聞く。テストから入れた文字では、UIKitが聞かない。
    private func askToReplace(_ range: UITextRange, of input: any UITextInput, with replacement: String) {
        let range = NSRange(location: input.offset(from: input.beginningOfDocument, to: range.start), length: input.offset(from: range.start, to: range.end))
        if let textView = input as? UITextView {
            #expect(textView.delegate?.textView?(textView, shouldChangeTextIn: range, replacementText: replacement) == true)
        } else if let field = input as? UITextField {
            #expect(field.delegate?.textField?(field, shouldChangeCharactersIn: range, replacementString: replacement) == true)
        }
    }

    /// `input`の選択した文字を、`way`で置き換える。
    private func replaceSelection(of input: any UITextInput & UIView, by way: Replacement) async throws {
        let before = text(in: input)
        switch way {
        case .character, .word:
            let replacement = way == .character ? "あ" : "書き換えた文"
            askToReplace(try #require(input.selectedTextRange), of: input, with: replacement)
            // キーボードから打つと、聞かれてから文字が変わるまでの間に、下書きの変更が入力欄に反映される。
            try await waitUntilSettled()
            input.insertText(replacement)
        case .paste:
            (input as UIView).paste(itemProviders: [NSItemProvider(object: "ペーストした文" as NSString)])
        case .mention:
            composer.mention("carol")
        case .emoji:
            let button = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeToolItem.customEmoji.title })
            button.sendActions(for: .primaryActionTriggered)
            try await clock.advance { window.rootViewController?.presentedViewController?.isBeingPresented == false }
            let palette = try #require(window.rootViewController?.presentedViewController?.view.descendants(of: EmojiPaletteView.self).first)
            palette.onSelect(.standard(StandardEmoji(emoji: "😀", name: "", keywords: [], version: "")))
        }
        try await waitUntil { text(in: input) != before }
        try await waitUntilSettled()
    }

    /// 残った文を全部選択して置き換えたら、欄、文字数、入れ方によらず、消してから書いたものとして扱う。前の相手の範囲で、新しく書いた文を送らない。
    @Test(arguments: [
        (WritingField.text, Replacement.character), (.text, .word), (.text, .paste), (.text, .mention), (.text, .emoji),
        (.spoiler, .character), (.spoiler, .word), (.spoiler, .paste), (.spoiler, .emoji),
        (.poll, .character), (.poll, .word), (.poll, .paste), (.poll, .emoji),
    ])
    func replacingAllTextForgetsReach(field: WritingField, way: Replacement) async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let input = try await writeDetachedReply(in: field)
        selectAll(in: input)
        try await replaceSelection(of: input, by: way)
        #expect(!text(in: input).contains("内緒の話"))
        #expect(composer.model.visibility == .public)
    }

    /// 全部選択して打ち替えてから取り消したら、前の文が戻る。公開範囲は、打ち替えたあとのまま変えない。
    @Test(arguments: [Replacement.character, .word])
    func undoingReplacementRestoresText(way: Replacement) async throws {
        defer { window.isHidden = true }
        let textView = try #require(try await writeDetachedReply(in: .text) as? UITextView)
        selectAll(in: textView)
        try await replaceSelection(of: textView, by: way)
        #expect(composer.model.visibility == .public)

        textView.undoManager?.undo()
        #expect(composer.model.text == "内緒の話")
        #expect(composer.model.visibility == .public)
    }

    /// 自動で入れた宛先と注意書きは、消したあとに取り消しで戻しても、自動で入れたものとして扱う。同じ文字を自分で打ったら、書いたものとして範囲を残す。
    @Test(arguments: [WritingField.text, .spoiler], [true, false])
    func tellsUndonePrefillFromRetypedOne(field: WritingField, undoes: Bool) async throws {
        defer { window.isHidden = true }
        _ = try await writeDetachedReply(in: .poll)
        composer.model.setReplyTarget(Status(
            id: "11", createdAt: Date(timeIntervalSince1970: 0), account: try status(id: "11").account, content: "", spoilerText: "ネタバレ", url: nil
        ))
        try await waitUntilSettled()
        let input: any UITextInput & UIView = field == .text
            ? try #require(textViews(in: window).first)
            : try #require(textFields(in: window).first { $0.placeholder?.hasPrefix("注意書き") == true })
        input.becomeFirstResponder()
        input.selectedTextRange = input.textRange(from: input.endOfDocument, to: input.endOfDocument)

        // 終わりの1文字を消してから、残りを全部置き換え、置き換えたところだけを戻す。
        input.deleteBackward()
        let rest = text(in: input)
        #expect(rest == (field == .text ? "@bob" : "ネタバ"))
        try await waitUntilSettled()
        selectAll(in: input)
        try await replaceSelection(of: input, by: .character)
        if undoes {
            input.undoManager?.undo()
        } else {
            input.deleteBackward()
            input.insertText(rest)
        }
        #expect(text(in: input) == rest)

        composer.model.removePoll()
        try await waitUntilSettled()
        #expect(composer.model.visibility == (undoes ? .public : .private))
    }

    /// 自動で入れた宛先と注意書きは、そのあとに書いた文から続けて1文字ずつ消し、1回の取り消しで全部戻しても、自動で入れたものとして扱う。
    /// 返信をやめて自分の文を消し、残ったのがそれだけになったら、範囲を残さない。
    @Test(arguments: [WritingField.text, .spoiler])
    func prefillErasedAlongWithWritingIsRestoredByUndo(field: WritingField) async throws {
        defer { window.isHidden = true }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.model.setReplyTarget(Status(
            id: "10", createdAt: Date(timeIntervalSince1970: 0), account: try status(id: "10").account, content: "", spoilerText: "ネタバレ", url: nil,
            mentions: [Mention(id: "3", username: "carol", url: nil, acct: "carol")], visibility: .private
        ))
        composer.beginEditing()
        try await waitUntilSettled()
        let input: any UITextInput & UIView = field == .text
            ? try #require(textViews(in: window).first)
            : try #require(textFields(in: window).first { $0.placeholder?.hasPrefix("注意書き") == true })
        input.becomeFirstResponder()
        let prefill = text(in: input)
        #expect(prefill == (field == .text ? "@bob @carol " : "ネタバレ"))
        func moveCaretToEnd() {
            input.selectedTextRange = input.textRange(from: input.endOfDocument, to: input.endOfDocument)
        }
        moveCaretToEnd()
        // ペーストすると、続けて消す分と取り消しの単位が分かれる。打った文字だと、続けて消した分とまとまる。
        (input as UIView).paste(itemProviders: [NSItemProvider(object: "あいう" as NSString)])
        try await waitUntil { text(in: input) != prefill }
        try await waitUntilSettled()
        #expect(text(in: input) == prefill + "あいう")

        while input.hasText {
            input.deleteBackward()
            try await waitUntilSettled()
        }
        input.undoManager?.undo()
        try #require(text(in: input) == prefill + "あいう", "続けて消した文字が、1回の取り消しで全部は戻りませんでした")

        if field == .text {
            input.selectedTextRange = input.position(from: input.beginningOfDocument, offset: 5).flatMap { input.textRange(from: input.beginningOfDocument, to: $0) }
            input.deleteBackward()
            #expect(text(in: input) == "@carol あいう")
        }
        composer.model.setReplyTarget(nil)
        try await waitUntilSettled()
        #expect(composer.model.visibility == .private)
        moveCaretToEnd()
        for _ in "あいう" { input.deleteBackward() }
        #expect(text(in: input) == (field == .text ? "@carol " : prefill))
        #expect(composer.model.visibility == .public)
    }

    /// 自動で入れた宛先か注意書きと同じ文字を自分でも書き、自動で入れたほうを消してから2回取り消したら、戻った宛先と注意書きは自動で入れたものとして扱う。
    /// 途中で同じ文になった、自動で入れた文字の残り方が違うところとは取り違えない。
    @Test(arguments: [WritingField.text, .spoiler])
    func prefillErasedBesideSameWritingIsRestoredByUndoingTwice(field: WritingField) async throws {
        defer { window.isHidden = true }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.model.setReplyTarget(Status(
            id: "10", createdAt: Date(timeIntervalSince1970: 0), account: try status(id: "10").account, content: "", spoilerText: "www", url: nil,
            mentions: [Mention(id: "3", username: "amy", url: nil, acct: "amy")], visibility: .private
        ))
        composer.beginEditing()
        try await waitUntilSettled()
        let input: any UITextInput & UIView = field == .text
            ? try #require(textViews(in: window).first)
            : try #require(textFields(in: window).first { $0.placeholder?.hasPrefix("注意書き") == true })
        input.becomeFirstResponder()
        let prefill = text(in: input)
        #expect(prefill == (field == .text ? "@bob @amy " : "www"))
        func moveCaret(to offset: Int) throws {
            let caret = try #require(input.position(from: input.beginningOfDocument, offset: offset))
            input.selectedTextRange = input.textRange(from: caret, to: caret)
        }
        func erase(_ count: Int) async throws {
            for _ in 0 ..< count { input.deleteBackward() }
            try await waitUntilSettled()
        }

        // 本文では後ろに、注意書きでは前に同じ文字を書いてから、自動で入れたほうを1つ消す。
        // 選択してから消すかペーストすると、UIKitが前後の空白まで変えて、同じ文にならない。
        let addition = field == .text ? "@amy " : "w"
        try moveCaret(to: field == .text ? prefill.count : 0)
        input.insertText(addition)
        try await waitUntilSettled()
        let added = text(in: input)
        #expect(added == (field == .text ? "@bob @amy @amy " : "wwww"))
        try moveCaret(to: field == .text ? 10 : 4)
        try await erase(addition.count)
        #expect(text(in: input) == prefill)
        for expected in [added, prefill] {
            input.undoManager?.undo()
            try await waitUntilSettled()
            try #require(text(in: input) == expected)
        }

        // 自動で入れたものの一部と自分の文だけにして返信をやめてから、自分の文を消す。
        if field == .text {
            try moveCaret(to: 5)
            try await erase(5)
        }
        let rest = text(in: input)
        #expect(rest == (field == .text ? "@amy " : "www"))
        try moveCaret(to: rest.count)
        input.insertText("あ")
        composer.model.setReplyTarget(nil)
        try await waitUntilSettled()
        #expect(composer.model.visibility == .private)
        try moveCaret(to: rest.count + 1)
        try await erase(1)
        #expect(text(in: input) == rest)
        #expect(composer.model.visibility == .public)
    }

    /// 自動で入れた宛先か注意書きの終わりを消し、同じ文字を打ち直したあと、1回の取り消しで元の文に戻したら、戻った文字は自動で入れたものとして扱う。打ち直してからまた消していても同じ。
    /// UIKitは続けて消して打った分を、1回の取り消しにまとめる。
    @Test(arguments: [WritingField.text, .spoiler], [false, true])
    func prefillErasedAndRetypedIsRestoredByOneUndo(field: WritingField, erasesAgain: Bool) async throws {
        defer { window.isHidden = true }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.model.setReplyTarget(Status(
            id: "10", createdAt: Date(timeIntervalSince1970: 0), account: try status(id: "10").account, content: "", spoilerText: "www", url: nil,
            mentions: [Mention(id: "3", username: "amy", url: nil, acct: "amy")], visibility: .private
        ))
        composer.beginEditing()
        try await waitUntilSettled()
        let input: any UITextInput & UIView = field == .text
            ? try #require(textViews(in: window).first)
            : try #require(textFields(in: window).first { $0.placeholder?.hasPrefix("注意書き") == true })
        input.becomeFirstResponder()
        let prefill = text(in: input)
        #expect(prefill == (field == .text ? "@bob @amy " : "www"))
        func moveCaret(to offset: Int) throws {
            let caret = try #require(input.position(from: input.beginningOfDocument, offset: offset))
            input.selectedTextRange = input.textRange(from: caret, to: caret)
        }
        func erase(_ count: Int) async throws {
            for _ in 0 ..< count {
                input.deleteBackward()
                try await waitUntilSettled()
            }
        }

        // 宛先の終わりの空白は書いたものに数えないので、その前の文字まで打ち直す。
        let retyped = prefill.suffix(field == .text ? 2 : 1)
        try moveCaret(to: prefill.count)
        try await erase(retyped.count)
        for character in retyped {
            input.insertText(String(character))
            try await waitUntilSettled()
        }
        #expect(text(in: input) == prefill)
        if erasesAgain { try await erase(retyped.count) }
        input.undoManager?.undo()
        try await waitUntilSettled()
        try #require(text(in: input) == prefill, "続けて消して打った文字が、1回の取り消しで元の文に戻りませんでした")
        #expect(input.undoManager?.canUndo == false)

        // 自動で入れたものの一部と自分の文だけにして返信をやめてから、自分の文を消す。
        if field == .text {
            try moveCaret(to: 5)
            try await erase(5)
        }
        let rest = text(in: input)
        #expect(rest == (field == .text ? "@amy " : "www"))
        try moveCaret(to: rest.count)
        input.insertText("あ")
        composer.model.setReplyTarget(nil)
        try await waitUntilSettled()
        #expect(composer.model.visibility == .private)
        try moveCaret(to: rest.count + 1)
        try await erase(1)
        #expect(text(in: input) == rest)
        #expect(composer.model.visibility == .public)
    }

    /// 一部だけを置き換えたら、残りの文があるので範囲を残す。
    @Test(arguments: [Replacement.character, .word, .paste])
    func replacingPartOfTextKeepsReach(way: Replacement) async throws {
        defer { window.isHidden = true }
        let textView = try #require(try await writeDetachedReply(in: .text) as? UITextView)
        textView.selectedRange = NSRange(location: 1, length: 3)
        try await replaceSelection(of: textView, by: way)
        #expect(composer.model.text.hasPrefix("内"))
        #expect(composer.model.visibility == .private)
    }

    /// 別の投稿への返信に替えて残った文は、宛先を残して自分の文だけを全部置き換えたときも、消してから書いたものとして扱う。
    @Test(arguments: [Replacement.character, .word])
    func replacingAllTextAfterMentionForgetsReach(way: Replacement) async throws {
        defer { window.isHidden = true }
        let textView = try #require(try await writeDetachedReply(in: .text) as? UITextView)
        composer.model.setReplyTarget(try status(id: "11"))
        try await waitUntilSettled()
        #expect(textView.text == "@bob 内緒の話")
        #expect(composer.model.visibility == .private)

        textView.selectedRange = NSRange(location: 5, length: 4)
        try await replaceSelection(of: textView, by: way)
        #expect(composer.model.text.hasPrefix("@bob ") && !composer.model.text.contains("内緒の話"))
        #expect(composer.model.visibility == .public)
    }

    /// 全部選択した文を変換しながら打ち替えたら、変換の途中から確定まで、新しく書いた文の範囲にする。
    @Test(arguments: WritingField.allCases)
    func composingOverAllTextForgetsReach(field: WritingField) async throws {
        defer { window.isHidden = true }
        let input = try await writeDetachedReply(in: field)
        selectAll(in: input)
        for marked in ["k", "か", "かk", "かき", "柿"] {
            askToReplace(try #require(input.markedTextRange ?? input.selectedTextRange), of: input, with: marked)
            input.setMarkedText(marked, selectedRange: NSRange(location: marked.utf16.count, length: 0))
            #expect(composer.model.visibility == .public, "「\(marked)」を変換しているとき")
        }
        input.unmarkText()
        try await waitUntilSettled()
        #expect(!text(in: input).contains("内緒の話"))
        #expect(composer.model.visibility == .public)
    }

    /// 作文ツールが文を全部書き換えても、前の文を書き換えたものなので範囲を残す。作文ツールを使い終えてから全部置き換えたら、消してから書いたものとして扱う。
    @Test(arguments: WritingField.allCases)
    func rewritingAllTextWithWritingToolsKeepsReach(field: WritingField) async throws {
        defer { window.isHidden = true }
        let input = try await writeDetachedReply(in: field)
        for (isRewriting, way, expected) in [(true, Replacement.word, Status.Visibility.private), (false, .character, .public)] {
            // UIKitは、本文ではデリゲートに、1行の欄では欄そのものに、作文ツールが書き換えを始めるときと終えたときを知らせる。
            if let textView = input as? UITextView {
                isRewriting ? textView.delegate?.textViewWritingToolsWillBegin?(textView) : textView.delegate?.textViewWritingToolsDidEnd?(textView)
            } else {
                isRewriting ? input.willPresentWritingTools?() : input.didDismissWritingTools?()
            }
            selectAll(in: input)
            try await replaceSelection(of: input, by: way)
            #expect(composer.model.visibility == expected)
        }
    }

    /// つづりの候補、自動修正の取り消し、翻訳で全部替わっても、前の文を直したものなので範囲を残す。
    /// UIKitはどれも`replace(_:withText:)`で替える。キーボードはその前に、替えてよいかを聞く。
    @Test(arguments: WritingField.allCases, [true, false])
    func correctingAllTextKeepsReach(field: WritingField, asks: Bool) async throws {
        defer { window.isHidden = true }
        let input = try await writeDetachedReply(in: field)
        selectAll(in: input)
        let range = try #require(input.selectedTextRange)
        if asks {
            askToReplace(range, of: input, with: "直した文")
        }
        input.replace(range, withText: "直した文")
        try await waitUntilSettled()
        let written: String? = switch field {
        case .text: composer.model.text
        case .spoiler: composer.model.spoilerText
        case .poll: composer.model.poll?.options.first
        }
        #expect(written == "直した文")
        #expect(composer.model.visibility == .private)
    }

    /// 作文ツールの書き換えを取り消しても、やり直しても、範囲を残す。
    @Test func undoingRewriteKeepsReach() async throws {
        defer { window.isHidden = true }
        let textView = try #require(try await writeDetachedReply(in: .text) as? UITextView)
        textView.delegate?.textViewWritingToolsWillBegin?(textView)
        selectAll(in: textView)
        try await replaceSelection(of: textView, by: .word)
        textView.delegate?.textViewWritingToolsDidEnd?(textView)

        for (isRedo, expected) in [(false, "内緒の話"), (true, "書き換えた文")] {
            // 作文ツールは書き換えた文を、取り消しは戻した文を選択したままにする。
            selectAll(in: textView)
            isRedo ? textView.undoManager?.redo() : textView.undoManager?.undo()
            #expect(composer.model.text == expected)
            #expect(composer.model.visibility == .private)
        }
    }

    /// 投稿欄の外から、返信先の宛先が替わるとき。
    enum MentionChange: CaseIterable {
        /// 「投稿するアカウント」を替え終えて、替えた先のサーバーで見つけた返信先を付け直した。
        case switchingAccount
        /// 書いていたアカウントからログアウトして外れた返信先を、ウィンドウのアカウントのサーバーで見つけて付け直した。
        case reattaching
    }

    /// 返信先の宛先が替わった直後に打っても、替わる前の本文に戻さず、替わった宛先を残して打った文字を足す。
    @Test(arguments: MentionChange.allCases)
    func typingRightAfterMentionChangesKeepsNewMention(change: MentionChange) async throws {
        defer { window.isHidden = true }
        func post(by acct: String) -> Status {
            let author = Account(id: acct, username: "alice", acct: acct, displayName: "Alice", avatar: nil)
            return Status(id: "10", createdAt: Date(timeIntervalSince1970: 0), account: author, content: "", spoilerText: "", url: nil)
        }
        let home = composer.model.homeAccount
        let other = ComposeAccount<UIImage>(id: "other", myAccountID: "9", media: .unavailable) { .stub(for: $0) }
        composer.reply(to: post(by: "alice@remote.example"), as: change == .reattaching ? other : nil)
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.insertText("こんにちは")
        #expect(composer.model.text == "@alice@remote.example こんにちは")

        switch change {
        case .switchingAccount:
            let pending = composer.model.beginAccountSwitch()
            try await waitUntilSettled()
            #expect(composer.model.finishAccountSwitch(pending, to: other, replyTo: post(by: "alice")))
            composer.model.onTargetResolved()
        case .reattaching:
            composer.model.rebind(home: home, writing: nil)
            try await waitUntilSettled()
            #expect(textView.text == "こんにちは")
            composer.model.resolvePendingRetarget(post(by: "alice"))
            composer.model.onTargetResolved()
        }
        textView.insertText("。")
        #expect(composer.model.text == "@alice こんにちは。")
        try await waitUntilSettled()
        #expect(textView.text == "@alice こんにちは。")
    }

    /// 投票欄を出して本文を書いているとき、すべて表示すると本文に最小行数も残らないなら、選択肢欄を1行に折りたたむ。
    /// 折りたたみ行を選択すると展開して選択肢にフォーカスが移り、本文に戻ると再び折りたたむ。スペースが足りていれば、本文を書いていても開いたままにする。
    @Test func pollFoldsWhileWritingTextOnlyWhenItDoesNotFit() async throws {
        defer { window.isHidden = true }
        // 選択肢の欄にフォーカスが移ると端末の実際のキーボードが上がる。その通知が混ざらないよう、テストから送った通知だけを受けさせる。
        let keyboard = NotificationCenter()
        let composer = try installComposer(keyboardNotifications: keyboard) { _ in }
        composer.beginEditing()
        composer.model.addPoll()
        for (index, option) in ["a", "b", "c", "d"].enumerated() {
            composer.model.setPollOption(option, at: index)
        }
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        postKeyboardFrame(height: 0, to: keyboard)
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("folded=false"), "場所が足りているのに折りたたみました\n\(composer.stateDump())")

        // 画面の高さの半分以上をキーボードが占め、投票欄をすべて表示すると本文のスペースが残らない。
        postKeyboardFrame(height: 500, to: keyboard)
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("folded=true"), "場所が足りないのに折りたたんでいません\n\(composer.stateDump())")

        let summary = try #require(buttons(in: window).first { $0.accessibilityLabel == "投票の選択肢" })
        summary.sendActions(for: .primaryActionTriggered)
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("firstResponder: poll"), "1行をタップしても、選択肢に書き始めていません\n\(composer.stateDump())")
        #expect(composer.stateDump().contains("folded=false"), "選択肢を書いているのに折りたたんだままです\n\(composer.stateDump())")

        textView.becomeFirstResponder()
        try await waitUntilSettled()
        // キーボードのフレーム変更通知が続いても、展開し直さない。
        postKeyboardFrame(height: 500, to: keyboard)
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("folded=true"), "本文に戻っても折りたたんでいません\n\(composer.stateDump())")
        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")
    }

    /// 本文を書いたまま文字サイズを大きくすると、キーボードの通知が来なくても、折りたたむかを再判定する。
    @Test func pollFoldingFollowsContentSizeChange() async throws {
        defer {
            window.traitOverrides.preferredContentSizeCategory = .large
            window.isHidden = true
        }
        composer.beginEditing()
        composer.model.addPoll()
        for (index, option) in ["a", "b", "c", "d"].enumerated() {
            composer.model.setPollOption(option, at: index)
        }
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        postKeyboardFrame(height: 300)
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("folded=false"), "場所が足りているのに折りたたみました\n\(composer.stateDump())")

        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("folded=true"), "文字を大きくして場所が足りなくなったのに折りたたんでいません\n\(composer.stateDump())")
    }

    /// 本文と注意書きの間でフォーカスを移しても、編集終了にならず、投稿欄はカプセルに戻らない。
    @Test func movingFocusBetweenSpoilerAndTextKeepsEditing() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        composer.model.showsSpoiler = true
        try await waitUntilSettled()
        let field = try #require(textFields(in: window).first)
        let textView = try #require(textViews(in: window).first)
        #expect(textView.isFirstResponder)

        field.becomeFirstResponder()
        try await waitUntilSettled()
        #expect(field.isFirstResponder)
        #expect(composer.stateDump().contains("editing: true"), "注意書きへ移ると、書き終えたことになりました\n\(composer.stateDump())")

        textView.becomeFirstResponder()
        try await waitUntilSettled()
        #expect(textView.isFirstResponder)
        #expect(composer.stateDump().contains("editing: true"), "本文へ戻ると、書き終えたことになりました\n\(composer.stateDump())")

        composer.endEditing()
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("editing: false"), "閉じても書いている状態のままです\n\(composer.stateDump())")
    }

    /// 書いている途中にコントロールセンターを開くなどで、iOSが入力欄のフォーカスを外してから戻しても、投稿欄は広げたままにする。
    /// フォーカスが戻ったのに細いカプセルのままだと、隠れた入力欄に文字が入り続ける。
    @Test func focusRestoredBySystemResumesEditing() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        #expect(textView.isFirstResponder)

        textView.resignFirstResponder()
        try await clock.advance(by: 0.10)
        textView.becomeFirstResponder()
        try await waitUntilSettled()
        window.layoutIfNeeded()

        #expect(textView.isFirstResponder)
        #expect(composer.stateDump().contains("editing: true"), "フォーカスが戻ったのに、投稿欄が閉じたままです\n\(composer.stateDump())")
        #expect(!textView.isHidden, "フォーカスが戻ったのに、入力欄が隠れたままです")
        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")
    }

    /// 注意書き付きの投稿への返信で、引き継いだ注意書き欄にフォーカスを置いたまま返信をやめると、欄が隠れ、フォーカスは本文に移る。
    /// 隠れた欄にフォーカスが残ると、入力した文字が投稿されない注意書きに入ってしまう。
    @Test func clearingReplyWithInheritedSpoilerMovesFocusToText() async throws {
        defer { window.isHidden = true }
        let target = Status(
            id: "10",
            createdAt: Date(timeIntervalSince1970: 0),
            account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: URL(string: "https://example.social/a.png")),
            content: "",
            spoilerText: "ネタバレ",
            url: nil
        )
        composer.reply(to: target)
        try await waitUntilSettled()
        let field = try #require(textFields(in: window).first)
        let textView = try #require(textViews(in: window).first)
        #expect(field.text == "ネタバレ")
        field.becomeFirstResponder()
        try await waitUntilSettled()

        composer.model.setReplyTarget(nil)
        try await waitUntilSettled()
        #expect(!composer.model.showsSpoiler)
        #expect(!field.isFirstResponder, "隠れた注意書きの欄にキーボードが残っています\n\(composer.stateDump())")
        #expect(textView.isFirstResponder)
        #expect(composer.stateDump().contains("editing: true"), "返信をやめると書き終えたことになりました\n\(composer.stateDump())")
    }

    /// 編集中に設定でボタンの並びを変えると、即座にツールバーと＋メニューが新しい並びに追従する。行内のボタンが重ならない。
    @Test func toolButtonsFollowLayoutChangedWhileEditing() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        let add = try #require(buttons(in: window).first { $0.accessibilityLabel == "追加" })
        let media = try #require(buttons(in: window).first { $0.accessibilityLabel == "メディアを添付" })
        let spoiler = try #require(buttons(in: window).first { $0.accessibilityLabel == "注意書き" })
        expectShown([add, media], hidden: [spoiler])

        // カスタマイズ、リンクにタイトルを付ける、予約、投票、言語、メンション、ハッシュタグは、並びに書かなければ既定どおり差し込まれるので、隠して＋を空にする。
        settings.composeToolLayout = MenuLayout(elements: [.item(.customize, isVisible: false), .item(.linkTitle, isVisible: false), .item(.schedule, isVisible: false), .item(.poll, isVisible: false), .item(.language, isVisible: false), .item(.mention, isVisible: false), .item(.hashtag, isVisible: false), .more, .item(.visibility, isVisible: true), .item(.media, isVisible: true), .item(.expand, isVisible: true), .item(.spoiler, isVisible: true)])
        try await waitUntilSettled()
        window.layoutIfNeeded()
        expectShown([media, spoiler], hidden: [add])

        settings.composeToolLayout = ComposeToolItem.defaultLayout
        try await waitUntilSettled()
        window.layoutIfNeeded()
        expectShown([add, media], hidden: [spoiler])
    }

    /// ＋メニュー内の言語と引用許可設定の両方を既定から変えている間は、並びが変わって言語バッジを入れ直しても、＋ボタンのアクセシビリティ値に両方を残す。
    @Test func addButtonValueKeepsQuotePolicyAcrossPlacementChange() async throws {
        defer { window.isHidden = true }
        settings.composeToolLayout = MenuLayout(elements: [.item(.visibility, isVisible: true), .item(.language, isVisible: true), .item(.spoiler, isVisible: true), .more, .item(.media, isVisible: true)])
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: false, defaultLanguage: "ja", defaultQuotePolicy: .public)
        composer.beginEditing()
        composer.model.choose(language: "en")
        composer.model.choose(quotePolicy: .followers)
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let add = try #require(buttons(in: window).first { $0.accessibilityLabel == "追加" })
        let spoiler = try #require(buttons(in: window).first { $0.accessibilityLabel == "注意書き" })
        let language = try #require(PostingLanguage.localizedName(of: "en", in: .current))
        let expected = [ComposeTexts.languageValue(language), ComposeTexts.quotePolicyValue(QuotePolicy.followers.title)].joinedAsTextList
        // 下書きの変化は、次のRunLoopでボタンに反映される。
        try await waitUntil { add.accessibilityValue != nil }
        #expect(add.accessibilityValue == expected)

        // 注意書きを行へ出して、＋に入る項目の振り分けを変える。
        settings.composeToolLayout = MenuLayout(elements: [.item(.visibility, isVisible: true), .item(.language, isVisible: true), .more, .item(.media, isVisible: true), .item(.spoiler, isVisible: true)])
        try await waitUntil { !spoiler.isHidden }
        window.layoutIfNeeded()
        #expect(add.accessibilityValue == expected)
    }

    /// 公開範囲と展開も、＋の中に入れれば行から隠れる。
    @Test func visibilityAndExpandMoveIntoMenu() async throws {
        defer { window.isHidden = true }
        settings.composeToolLayout = MenuLayout(elements: [.item(.visibility, isVisible: true), .item(.expand, isVisible: true), .item(.spoiler, isVisible: true), .more, .item(.media, isVisible: true)])
        composer.beginEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let add = try #require(buttons(in: window).first { $0.accessibilityLabel == "追加" })
        let media = try #require(buttons(in: window).first { $0.accessibilityLabel == "メディアを添付" })
        let visibility = try #require(buttons(in: window).first { $0.accessibilityLabel == "公開範囲" })
        let expand = try #require(buttons(in: window).first { $0.accessibilityLabel == "広げて書く" })
        expectShown([add, media], hidden: [visibility, expand])
    }

    /// すべての項目を非表示にして書き始めると、項目のボタンも＋も出さない。
    @Test func hidesEverythingWhenAllItemsHidden() async throws {
        defer { window.isHidden = true }
        settings.composeToolLayout = MenuLayout(elements: ComposeToolItem.allCases.map { .item($0, isVisible: false) } + [.more])
        composer.beginEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let labels = ["追加", "公開範囲", "メディアを添付", "広げて書く", "注意書き"]
        let hidden = try labels.map { label in try #require(buttons(in: window).first { $0.accessibilityLabel == label }) }
        expectShown([], hidden: hidden)
    }

    /// 編集途中でカスタマイズを開いても編集中の状態のままで、閉じたらフォーカスが本文に戻る。
    @Test func customizeKeepsEditingAndReturnsKeyboard() async throws {
        defer { window.isHidden = true }
        settings.composeToolLayout = MenuLayout(elements: [.more, .item(.customize, isVisible: true)])
        composer.beginEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let customize = try #require(buttons(in: window).first { $0.accessibilityLabel == "カスタマイズ" })
        customize.sendActions(for: .primaryActionTriggered)
        try await waitUntilSettled()
        let sheet = try #require(window.rootViewController?.presentedViewController as? ComposeToolLayoutSheet)
        #expect(composer.stateDump().contains("editing: true"), "開くと書き終えたことになりました\n\(composer.stateDump())")

        sheet.dismiss(animated: true)
        let textView = try #require(textViews(in: window).first)
        try await clock.advance { textView.isFirstResponder }
        #expect(textView.isFirstResponder, "閉じてもキーボードが戻りません\n\(composer.stateDump())")
    }

    /// 予約日時、言語、ボタンの並びのシートを、表示元の画面から`dismissPresentedScreens`でまとめて閉じても（デバッグのリセットなど）、閉じた扱いになり、キーボードを閉じれば編集終了になる。
    /// シート自身の`dismiss`を通らない閉じ方なので、閉じた扱いにならないと、以後キーボードを閉じても欄がカプセルに戻らない。
    @Test(arguments: [ComposeToolItem.schedule, .language, .customize])
    func sheetClosedByPresenterEndsShowing(item: ComposeToolItem) async throws {
        defer { window.isHidden = true }
        settings.composeToolLayout = MenuLayout(elements: [.more, .item(item, isVisible: true)])
        composer.beginEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let tool = try #require(buttons(in: window).first { $0.accessibilityLabel == item.title })
        tool.sendActions(for: .primaryActionTriggered)
        try await waitUntilSettled()
        if item == .schedule {
            window.layoutIfNeeded()
            let date = try #require(buttons(in: window).first { $0.accessibilityLabel == "予約の日時" })
            date.sendActions(for: .primaryActionTriggered)
            try await waitUntilSettled()
        }
        let host = try #require(window.rootViewController)
        let sheet = try #require(host.presentedViewController)
        #expect(sheet is ScheduleDateSheet || sheet is PostingLanguageSheet || sheet is ComposeToolLayoutSheet)

        host.dismissPresentedScreens(animated: true)
        try await clock.advance { host.presentedViewController == nil }
        try await waitUntilSettled()
        composer.endEditing()
        try await waitUntilSettled()

        #expect(composer.stateDump().contains("editing: false"), "閉じたシートを出したままの扱いです\n\(composer.stateDump())")
    }

    /// 共有エクステンション等から投稿欄へ遷移する際、メディア選択シートと絵文字ピッカーをまとめて閉じても、閉じた扱いになり、バーのシート上端固定を外して編集終了になる。
    /// 閉じた扱いにならないと、バーがシートのあった高さに固定されたままになり、ボタンで閉じ直すこともできない。
    @Test(arguments: [ComposeToolItem.media, .customEmoji])
    func bottomSheetClosedByPresenterReleasesBar(item: ComposeToolItem) async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        settings.composeToolLayout = MenuLayout(elements: [.more, .item(item, isVisible: true)])
        composer.model.apply(configuration: InstanceConfiguration(maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 4, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown), defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let tool = try #require(buttons(in: window).first { $0.accessibilityLabel == item.title })
        tool.sendActions(for: .primaryActionTriggered)
        let host = try #require(window.rootViewController)
        try await clock.advance { host.presentedViewController != nil && host.presentedViewController?.isBeingPresented == false }
        #expect(composer.isBarHeld, "シートを開いても、バーを留めていません\n\(composer.stateDump())")

        var closed = false
        host.closeScreensForSharedContent { closed = true }
        try await clock.advance { closed }
        try await waitUntilSettled()

        #expect(!composer.isBarHeld, "閉じたシートの上端にバーを留めたままです\n\(composer.stateDump())")
        #expect(composer.stateDump().contains("mediaPicker: nil"), "閉じたシートを出したままの扱いです\n\(composer.stateDump())")
        #expect(composer.stateDump().contains("editing: false"), "閉じたシートを出したままの扱いです\n\(composer.stateDump())")
    }

    /// 予約日時シートを「完了」で閉じると、日時を確定通知してからクローズ通知を送る。投稿欄が日時を反映してからキーボードを戻すため。
    @Test func scheduleSheetConfirmsBeforeClosing() async throws {
        defer { window.isHidden = true }
        var events: [String] = []
        let sheet = ScheduleDateSheet(title: "予約の日時", date: Date(timeIntervalSince1970: 1_800_000_000), minimumDate: Date(timeIntervalSince1970: 1_700_000_000), confirmTitle: "完了") { _ in
            events.append("confirm")
        } onClose: {
            events.append("close")
        }
        let host = try #require(window.rootViewController)
        try await host.presentForTesting(sheet, advancing: clock)

        let confirm = try #require(sheet.topViewController?.navigationItem.rightBarButtonItem?.primaryAction)
        confirm.performWithSender(nil, target: nil)
        try await clock.advance { events.count == 2 }

        #expect(events == ["confirm", "close"])
    }

    /// 予約日時、言語、ボタンの並びのシート上に開いたモーダルビュー（時刻のポップオーバーやメニューなど）を閉じても、シート自体は閉じた扱いにならない。その後シートを閉じれば、1回だけ閉じた扱いになる。
    /// シート上のモーダルビューを閉じるときも、UIKitはシートの`dismiss`を呼ぶ。閉じた扱いになると、シートが残ったまま投稿欄がキーボードを戻し、シートの中身が隠れてしまう。
    @Test(arguments: [ComposeToolItem.schedule, .language, .customize])
    func sheetStaysOpenWhenModalOverItCloses(item: ComposeToolItem) async throws {
        defer { window.isHidden = true }
        var closeCount = 0
        let onClose = { closeCount += 1 }
        let sheet: UIViewController = switch item {
        case .schedule:
            ScheduleDateSheet(title: "予約の日時", date: Date(timeIntervalSince1970: 1_800_000_000), minimumDate: Date(timeIntervalSince1970: 1_700_000_000), confirmTitle: "完了", onConfirm: { _ in }, onClose: onClose)
        case .language:
            PostingLanguageSheet(picker: PostingLanguagePicker(defaultCode: nil, selectedCode: nil, recentCodes: []) { [] }, onSelect: { _ in }, onClose: onClose)
        default:
            ComposeToolLayoutSheet(settings: settings, onClose: onClose)
        }
        let host = try #require(window.rootViewController)
        try await host.presentForTesting(sheet, advancing: clock)
        try await sheet.presentForTesting(UIViewController(), advancing: clock)

        sheet.dismiss(animated: true)
        try await clock.advance { sheet.presentedViewController == nil }
        try await waitUntilSettled()
        #expect(closeCount == 0, "シートの上のモーダルビューを閉じただけで、シートを閉じたことにしました")
        #expect(host.presentedViewController === sheet)

        sheet.dismiss(animated: true)
        try await clock.advance { host.presentedViewController == nil }
        try await waitUntilSettled()
        #expect(closeCount == 1)
    }

    /// ほかの画面が閉じる途中にカスタマイズを選択すると、その瞬間はモーダルビューを表示できないため、閉じ終えてから表示する。選択操作を失わないため。
    /// 表示できないまま開いた状態フラグだけが残ると、以後キーボードを閉じても欄がカプセルに戻らなくなるので、表示した画面を閉じた後に戻ることも確認する。
    @Test func customizeWhileAnotherSheetClosingOpensAfterItCloses() async throws {
        defer { window.isHidden = true }
        settings.composeToolLayout = MenuLayout(elements: [.more, .item(.customize, isVisible: true)])
        composer.beginEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let host = try #require(window.rootViewController)
        try await host.presentForTesting(UIViewController(), advancing: clock)
        host.dismiss(animated: true)

        let customize = try #require(buttons(in: window).first { $0.accessibilityLabel == "カスタマイズ" })
        // 待っている間にもう一度選択しても、同じ画面を2枚重ねない。
        customize.sendActions(for: .primaryActionTriggered)
        customize.sendActions(for: .primaryActionTriggered)
        #expect(!(host.presentedViewController is ComposeToolLayoutSheet))
        try await clock.advance { host.presentedViewController is ComposeToolLayoutSheet }
        try await waitUntilSettled()
        #expect(host.presentedViewController?.presentedViewController == nil)

        host.dismissPresentedScreens(animated: true)
        try await clock.advance { host.presentedViewController == nil }
        try await waitUntilSettled()
        composer.endEditing()
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("editing: false"), "キーボードを閉じても書いている状態のままです\n\(composer.stateDump())")
    }

    /// 未確定文字（marked text）を残したまま投稿しても、送信完了後に本文を空に戻す。
    /// 編集を終えてキーボードを閉じると、入力欄は未確定文字を確定またはキャンセルしてテキスト変更を通知する。
    /// 空にした本文をまだ入力欄に反映していないと、その時点で入力欄に残っていた本文が下書きに戻ってしまうため。
    @Test func postingWithMarkedTextClearsDraft() async throws {
        defer { window.isHidden = true }
        let composer = try installComposer { _ in }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText("本文")
        // キーボードは、テストが入力欄へ直接設定した未確定文字を認識せず、あとで空の未確定文字で上書きして消すことがある（全テスト実行時にまれに発生した）。
        // 消えても、閉じた際に入力欄に残っていた本文が下書きに戻るかは検証できるため、未確定文字の残存自体は要求しない。
        textView.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0))
        try await waitUntilSettled()
        #expect(composer.model.text.hasPrefix("本文"))
        // ハードウェアキーボードでの日本語入力は、キーボードを閉じると未確定文字をキャンセルしてテキスト変更を通知する。
        // テストの入力欄は閉じても未確定文字を処理しないため、終了時に通知を送って同じ順序を再現する。
        let observer = NotificationCenter.default.addObserver(forName: UITextView.textDidEndEditingNotification, object: textView, queue: nil) { _ in
            MainActor.assumeIsolated {
                textView.delegate?.textViewDidChange?(textView)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await composer.model.submit()
        try await waitUntilSettled()
        #expect(composer.model.text.isEmpty, "送り終えたのに本文が残りました: \(composer.model.text)")
        #expect(textView.text.isEmpty, "送り終えたのに入力欄に本文が残りました: \(textView.text ?? "")")
    }

    /// 注意書き欄で未確定文字を残したまま投稿しても、送信完了後に注意書きを空に戻し、フォーカスを本文へ移さずに編集を終える。
    @Test func postingWithMarkedSpoilerClearsDraft() async throws {
        defer { window.isHidden = true }
        let composer = try installComposer { _ in }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        composer.model.showsSpoiler = true
        composer.model.text = "本文"
        try await waitUntilSettled()
        let field = try #require(textFields(in: window).first)
        let textView = try #require(textViews(in: window).first)
        field.becomeFirstResponder()
        field.insertText("注意")
        // テストの注意書き欄は、未確定文字を設定してもテキストとして返さない。閉じたときに残っていた文字が書き戻されないことを確認する。
        field.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0))
        try await waitUntilSettled()
        #expect(composer.model.spoilerText.hasPrefix("注意"))
        // `postingWithMarkedTextClearsDraft`と同様、終了時に変更通知を送って日本語入力と同じ順序にする。
        let observer = NotificationCenter.default.addObserver(forName: UITextField.textDidEndEditingNotification, object: field, queue: nil) { _ in
            MainActor.assumeIsolated {
                field.sendActions(for: .editingChanged)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        var textViewBeganEditing = false
        let began = NotificationCenter.default.addObserver(forName: UITextView.textDidBeginEditingNotification, object: textView, queue: nil) { _ in
            MainActor.assumeIsolated { textViewBeganEditing = true }
        }
        defer { NotificationCenter.default.removeObserver(began) }

        await composer.model.submit()
        try await waitUntilSettled()
        #expect(composer.model.spoilerText.isEmpty, "送り終えたのに注意書きが残りました: \(composer.model.spoilerText)")
        #expect(composer.model.text.isEmpty)
        #expect(!textViewBeganEditing, "送り終えるときにフォーカスが本文へ移りました")
        #expect(composer.stateDump().contains("editing: false"), "投稿したのに書いている状態のままです\n\(composer.stateDump())")
    }

    private func expectShown(_ shown: [UIButton], hidden: [UIButton], sourceLocation: SourceLocation = #_sourceLocation) {
        for button in shown {
            let row = (button.superview as? UIStackView)?.arrangedSubviews.map { "\(type(of: $0)) \($0.accessibilityLabel ?? "") hidden=\($0.isHidden) frame=\($0.frame) constraints=\($0.constraints.map(\.description))" }.joined(separator: "\n") ?? ""
            #expect(!button.isHidden && button.bounds.width > 0, "\(button.accessibilityLabel ?? "")のボタンが出ていません: frame=\(button.frame)\n\(row)", sourceLocation: sourceLocation)
        }
        for button in hidden {
            #expect(button.isHidden, "\(button.accessibilityLabel ?? "")のボタンが隠れていません\n\(composer.stateDump())", sourceLocation: sourceLocation)
        }
        let frames = shown.map(\.frame).sorted { $0.minX < $1.minX }
        for (left, right) in zip(frames, frames.dropFirst()) {
            #expect(left.maxX <= right.minX + 0.5, "ボタンが重なっています: \(left) / \(right)", sourceLocation: sourceLocation)
        }
    }

    /// 本文・注意書きのどちらから送信しても、送信中はキーボードと編集状態を維持し、入力を受け付けない。
    /// 成功したら、従来どおり編集を終えてカプセルに戻る。
    @Test(arguments: [false, true])
    func postingKeepsEditingUntilPosted(fromSpoiler: Bool) async throws {
        defer { window.isHidden = true }
        let gate = PostGate()
        let composer = try installComposer { _ in await gate.wait() }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        composer.model.showsSpoiler = true
        try await waitUntilSettled()
        let field = try #require(textFields(in: window).first)
        let textView = try #require(textViews(in: window).first)
        let input: UIResponder = fromSpoiler ? field : textView
        input.becomeFirstResponder()
        composer.model.text = "本文"
        composer.model.spoilerText = "注意書き"
        try await waitUntilSettled()

        let posting = Task { await composer.model.submit() }
        try await waitUntilSettled()
        #expect(composer.model.isPosting)
        #expect(input.isFirstResponder, "送っている間にキーボードが外れました\n\(composer.stateDump())")
        #expect(composer.stateDump().contains("editing: true"), "送っている間に書き終えたことになりました\n\(composer.stateDump())")
        #expect(textView.delegate?.textView?(textView, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementText: "あ") == false)
        #expect(field.delegate?.textField?(field, shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: "あ") == false)
        // 注意書きの欄の×でも外さない。外すと、選択した時点で付いていた閲覧注意が外れて送られるため。
        let clear = try #require(buttons(in: window).first { $0.accessibilityLabel == "注意書きを外す" })
        clear.sendActions(for: .primaryActionTriggered)
        #expect(composer.model.showsSpoiler)

        gate.open()
        await posting.value
        try await waitUntilSettled()
        #expect(!input.isFirstResponder)
        #expect(composer.stateDump().contains("editing: false"), "投稿したのに書いている状態のままです\n\(composer.stateDump())")
    }

    /// 投稿して折りたたむときは、空にした下書きの「いまどうしてる？」のカプセルへ戻す。送った本文をカプセルの行に描いて、そこへ折りたたまない。
    @Test func postingCollapsesToEmptyCapsule() async throws {
        defer { window.isHidden = true }
        let composer = try installComposer { _ in }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText("送った本文")
        try await waitUntilSettled()
        useDefaultAnimationDurations()

        await composer.model.submit()
        let rest = try #require(restContents(in: window).first)
        let drawsPosted = { self.textLines(in: self.window).contains { $0.attributedText.string.contains("送った本文") } }
        #expect(!drawsPosted(), "折りたたみ始めに、送った本文を描いています")
        #expect(rest.label.attributedText.string == "いまどうしてる？")
        try await clock.advance(by: 0.1)
        #expect(!drawsPosted(), "折りたたむ途中に、送った本文を描いています")
        try await waitUntilSettled()
        #expect(!drawsPosted(), "折りたたんだあとに、送った本文を描いています")
        #expect(rest.label.concealedRanges.isEmpty, "折りたたんだあとも、カプセルの文字を隠しています")
    }

    /// 送信に失敗してアラートを表示している間も、編集終了にせず、バーをキーボードの高さに固定して展開状態を保つ。
    /// アラートを閉じた後にキーボードが戻ることは、ユニットテストではアラートのボタンを選択できないためシミュレーターで確認する。
    @Test func failedPostKeepsEditingWhileShowingError() async throws {
        defer { window.isHidden = true }
        struct Failure: Error {}
        // 編集開始時に届く端末の実際のキーボード通知は、高負荷時にテストから送った通知より遅れて届き、ソフトウェアキーボードが非表示扱いになるため、テスト用の通知センターだけを受けさせる。
        let keyboard = NotificationCenter()
        let composer = try installComposer(keyboardNotifications: keyboard) { _ in throw Failure() }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        composer.model.text = "本文"
        postKeyboardFrame(height: 300, to: keyboard)

        await composer.model.submit()
        // ウィンドウ全体のアニメーション停止を待つと、アラート内の多数のUIパーツとバーのアニメーションの合計を待つことになり、高負荷時にタイムアウトする。
        // 確認したい状態はアラート表示完了までに決まるため、表示完了のみを待つ。
        try await clock.advance {
            guard let alert = window.rootViewController?.presentedViewController as? UIAlertController else { return false }
            return !alert.isBeingPresented
        }
        // アラートがファーストレスポンダーになり、ソフトウェアキーボードが下がった通知。
        postKeyboardFrame(height: 0, to: keyboard)
        #expect(composer.stateDump().contains("editing: true"), "失敗のアラートを出すと書き終えたことになりました\n\(composer.stateDump())")
        #expect(composer.isBarHeld, "失敗のアラートを出すとバーがキーボードの高さから外れました\n\(composer.stateDump())")
        window.rootViewController?.dismiss(animated: false)
    }

    /// 送信中に添付メディアのビューアを開いたまま投稿が完了したら、ビューアが閉じるのを待たずに編集を終了し、空になった本文へキーボードを戻さない。
    @Test func postingWhileViewerIsOpenEndsEditing() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let gate = PostGate()
        let media = ComposeMediaService<UIImage>(
            upload: { upload in MediaAttachment(id: "m-\(upload.filename)", type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            waitUntilProcessed: { id in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            updateDescription: { id, _ in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            makeThumbnail: { _ in nil },
            unprocessableImageTypes: { [] },
            recordUnprocessableImageType: { _ in },
            preparation: { .keepsOriginal }
        )
        let composer = try installComposer(media: media) { _ in await gate.wait() }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        composer.model.applyPickerSelection([try pickedImage()])
        composer.model.text = "本文"
        try await waitUntil { composer.model.canPost }
        try await waitUntilSettled()
        let id = try #require(composer.model.attachments.first?.id)
        let strip = try #require(attachmentStrips(in: window).first)

        let posting = Task { await composer.model.submit() }
        try await waitUntilSettled()
        strip.onSelect(id)
        try await waitUntilSettled()
        #expect(window.rootViewController?.presentedViewController != nil, "添付のビューアが開きませんでした")

        gate.open()
        await posting.value
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("editing: false"), "ビューアを開いたまま投稿すると、書いている状態のままです\n\(composer.stateDump())")
        #expect(!composer.isBarHeld, "ビューアを開いたまま投稿すると、バーがキーボードの高さに留まったままです\n\(composer.stateDump())")
    }

    /// 投稿欄外の画面（タイムラインのメディアビューアなど）を表示中に投稿が失敗したら、その画面が閉じるのを待たずに上にエラーアラートを出す。
    @Test func failedPostWhileOtherScreenIsShownShowsErrorAboveIt() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        struct Failure: Error {}
        let gate = PostGate()
        let composer = try installComposer { _ in
            await gate.wait()
            throw Failure()
        }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        composer.model.text = "本文"
        let posting = Task { await composer.model.submit() }
        try await waitUntilSettled()
        let other = UIViewController()
        other.modalPresentationStyle = .overFullScreen
        try await #require(window.rootViewController).presentForTesting(other, advancing: clock)

        gate.open()
        await posting.value
        try await clock.advance {
            guard let alert = other.presentedViewController as? UIAlertController else { return false }
            return !alert.isBeingPresented
        }
        #expect(other.presentedViewController is UIAlertController, "外の画面を出している間に、投稿の失敗を知らせません\n\(composer.stateDump())")
    }

    /// 送信中に添付メディアのビューアを開いたまま投稿が失敗したら、ビューアが閉じるのを待たずにビューアの上にエラーアラートを出す。
    @Test func failedPostWhileViewerIsOpenShowsErrorAboveIt() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        struct Failure: Error {}
        let gate = PostGate()
        let media = ComposeMediaService<UIImage>(
            upload: { upload in MediaAttachment(id: "m-\(upload.filename)", type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            waitUntilProcessed: { id in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            updateDescription: { id, _ in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            makeThumbnail: { _ in nil },
            unprocessableImageTypes: { [] },
            recordUnprocessableImageType: { _ in },
            preparation: { .keepsOriginal }
        )
        let composer = try installComposer(media: media) { _ in
            await gate.wait()
            throw Failure()
        }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        composer.model.applyPickerSelection([try pickedImage()])
        composer.model.text = "本文"
        try await waitUntil { composer.model.canPost }
        try await waitUntilSettled()
        let id = try #require(composer.model.attachments.first?.id)
        let strip = try #require(attachmentStrips(in: window).first)

        let posting = Task { await composer.model.submit() }
        try await waitUntilSettled()
        strip.onSelect(id)
        try await waitUntilSettled()
        let viewer = try #require(window.rootViewController?.presentedViewController as? MediaViewerController, "添付のビューアが開きませんでした")

        gate.open()
        await posting.value
        try await clock.advance {
            guard let alert = viewer.presentedViewController as? UIAlertController else { return false }
            return !alert.isBeingPresented
        }
        #expect(viewer.presentedViewController is UIAlertController, "ビューアを開いている間に、投稿の失敗を知らせません\n\(composer.stateDump())")
    }

    /// ソフトウェアキーボード表示中に開いたビューアを閉じる間にハードウェアキーボードへ切り替わると、キーボードは上がらず表示完了通知も来ない。
    /// 閉じて入力欄に戻した後に届いたキーボードの高さがソフトウェアキーボードのものでなければ、その時点でバーの固定を外す。
    /// ソフトウェアキーボードが上がってくるなら、上がりきるまで固定したままにする。通知が届く前に別の添付を開き直したら、開き直したビューアの表示中も固定を保つ。
    @Test(arguments: [ViewerCloseFollowUp.softwareKeyboard, .hardwareKeyboard, .reopenBeforeKeyboard])
    func closingViewerReleasesBarOnlyWithoutSoftwareKeyboard(followUp: ViewerCloseFollowUp) async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        let media = ComposeMediaService<UIImage>(
            upload: { upload in MediaAttachment(id: "m-\(upload.filename)", type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            waitUntilProcessed: { id in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            updateDescription: { id, _ in MediaAttachment(id: id, type: .image, url: URL(string: "https://example.social/m.jpg"), previewUrl: nil, description: nil) },
            makeThumbnail: { _ in nil },
            unprocessableImageTypes: { [] },
            recordUnprocessableImageType: { _ in },
            preparation: { .keepsOriginal }
        )
        // 入力欄に戻した際に届く端末の実際のキーボード通知が混ざると、どちらの分岐になるかが端末設定やタイミングで変わるため、テストから送った通知だけを受けさせる。
        let keyboard = NotificationCenter()
        let composer = try installComposer(media: media, keyboardNotifications: keyboard) { _ in }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        composer.model.applyPickerSelection([try pickedImage()])
        try await waitUntilSettled()
        postKeyboardFrame(height: 300, to: keyboard)
        let id = try #require(composer.model.attachments.first?.id)
        let strip = try #require(attachmentStrips(in: window).first)

        strip.onSelect(id)
        try await waitUntilSettled()
        let viewer = try #require(window.rootViewController?.presentedViewController as? MediaViewerController, "添付のビューアが開きませんでした")
        #expect(composer.isBarHeld, "ビューアを開いても、バーをキーボードの高さに留めていません\n\(composer.stateDump())")
        postKeyboardFrame(height: 0, to: keyboard)

        viewer.close()
        try await clock.advance { composer.stateDump().contains("mediaViewer: nil") }
        #expect(composer.stateDump().contains("mediaViewer: nil"), "ビューアが閉じませんでした\n\(composer.stateDump())")
        #expect(composer.stateDump().contains("editing: true"), "ビューアを閉じると書き終えたことになりました\n\(composer.stateDump())")
        #expect(composer.isBarHeld, "キーボードの通知が届く前に、バーを外しました\n\(composer.stateDump())")

        // 入力欄に戻したあとに、どちらのキーボードかが分かる高さの通知が届く。
        switch followUp {
        case .softwareKeyboard:
            postKeyboardFrame(height: 300, to: keyboard)
            #expect(composer.isBarHeld, "ソフトウェアキーボードが上がりきる前に、バーを外しました\n\(composer.stateDump())")
        case .hardwareKeyboard:
            postKeyboardFrame(height: 0, to: keyboard)
            #expect(!composer.isBarHeld, "キーボードが上がらないのに、バーをキーボードの高さに留めたままです\n\(composer.stateDump())")
        case .reopenBeforeKeyboard:
            strip.onSelect(id)
            try await waitUntilSettled()
            #expect(window.rootViewController?.presentedViewController is MediaViewerController, "添付のビューアを開き直せませんでした")
            // 開き直すときに入力欄を閉じた通知。
            postKeyboardFrame(height: 0, to: keyboard)
            #expect(composer.isBarHeld, "開き直したビューアを出している間に、バーを外しました\n\(composer.stateDump())")
        }
    }

    /// 絵文字ピッカーがクローズコールバックなしに消えても、投稿欄はシートを閉じたものとして扱い、メディアボタンでメディア選択シートを開ける。
    /// クローズコールバックだけを待っていると、シートが開いたままの扱いになり、メディアボタンが絵文字ピッカーの終了を待ち続けてしまった（実機で発生）。
    @Test func emojiSheetDisappearingWithoutCallbackLetsMediaPickerOpen() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        // 端末の実際のキーボード通知が混ざらないよう、テストから送った通知だけを受けさせる。
        let keyboard = NotificationCenter()
        let composer = try installComposer(keyboardNotifications: keyboard) { _ in }
        composer.model.apply(configuration: InstanceConfiguration(maxCharacters: 500, charactersReservedPerURL: 23, maxMediaAttachments: 4, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown), defaultVisibility: .public, defaultSensitive: nil)
        composer.beginEditing()
        try await waitUntilSettled()
        postKeyboardFrame(height: 300, to: keyboard)
        window.layoutIfNeeded()
        let emojiButton = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeToolItem.customEmoji.title })
        let mediaButton = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeToolItem.media.title })
        emojiButton.sendActions(for: .primaryActionTriggered)
        try await clock.advance { window.rootViewController?.presentedViewController?.isBeingPresented == false }
        let emojiSheet = try #require(window.rootViewController?.presentedViewController)

        // プログラム側から閉じると、UIKitはクローズコールバックを呼ばない。コールバックなしに消える状況をこれで再現する。
        emojiSheet.dismiss(animated: false)
        try await clock.advance { window.rootViewController?.presentedViewController == nil }
        try await waitUntilSettled()

        mediaButton.sendActions(for: .primaryActionTriggered)
        try await clock.advance { window.rootViewController?.presentedViewController is PHPickerViewController }
        #expect(window.rootViewController?.presentedViewController is PHPickerViewController, "メディアを選ぶシートが開きませんでした\n\(composer.stateDump())")
        #expect(composer.isBarHeld, "メディアを選ぶシートを出しても、バーを留めていません\n\(composer.stateDump())")
    }

    /// 絵文字ピッカーがクローズコールバックなしに消えると、入力欄にフォーカスを戻した直後に閉じ終わるため、まだどちらのキーボードかの通知が届いていない。
    /// 通知が届く前にハードウェアキーボードとみなしてバーの固定を外さず、届いた高さで判定する。外すと、ソフトウェアキーボードが上がるまでの間、バーが一度下へ落ちてから上がり直してしまう。
    @Test func emojiSheetDisappearingWithoutCallbackWaitsForKeyboard() async throws {
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        // 端末の実際のキーボード通知が混ざらないよう、テストから送った通知だけを受けさせる。
        let keyboard = NotificationCenter()
        let composer = try installComposer(keyboardNotifications: keyboard) { _ in }
        composer.beginEditing()
        try await waitUntilSettled()
        postKeyboardFrame(height: 300, to: keyboard)
        window.layoutIfNeeded()
        let emojiButton = try #require(buttons(in: window).first { $0.accessibilityLabel == ComposeToolItem.customEmoji.title })
        emojiButton.sendActions(for: .primaryActionTriggered)
        try await clock.advance { window.rootViewController?.presentedViewController?.isBeingPresented == false }
        let emojiSheet = try #require(window.rootViewController?.presentedViewController)
        // シートを出すときに入力欄を閉じた通知。
        postKeyboardFrame(height: 0, to: keyboard)

        // プログラム側から閉じると、UIKitはクローズコールバックを呼ばない。コールバックなしに消える状況をこれで再現する。
        emojiSheet.dismiss(animated: false)
        try await clock.advance { window.rootViewController?.presentedViewController == nil }
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("firstResponder: text"), "入力欄にキーボードを戻していません\n\(composer.stateDump())")
        #expect(composer.isBarHeld, "キーボードの通知が届く前に、バーを外しました\n\(composer.stateDump())")

        postKeyboardFrame(height: 300, to: keyboard)
        #expect(composer.isBarHeld, "ソフトウェアキーボードが上がりきる前に、バーを外しました\n\(composer.stateDump())")
        keyboard.post(name: UIResponder.keyboardDidShowNotification, object: nil)
        #expect(!composer.isBarHeld, "キーボードが上がりきっても、バーを外していません\n\(composer.stateDump())")
    }

    enum ViewerCloseFollowUp: CustomTestStringConvertible {
        /// ソフトウェアキーボードが上がってくる。
        case softwareKeyboard
        /// 開いている間にハードウェアキーボードに替わり、キーボードが上がらない。
        case hardwareKeyboard
        /// キーボードの通知が届く前に、別の添付を開き直す。
        case reopenBeforeKeyboard

        var testDescription: String {
            switch self {
            case .softwareKeyboard: "ソフトウェアキーボードが上がる"
            case .hardwareKeyboard: "ハードウェアキーボードに替わった"
            case .reopenBeforeKeyboard: "通知の前に開き直す"
            }
        }
    }

    /// GIF付き投稿の編集を開始した際、投稿欄の展開中に動かすサムネイルのコピーにもGIFバッジを載せる。
    /// 載せないと、展開完了後に実物のサムネイルへ切り替わったフレームでバッジが突然表示される。
    @Test func editingStatusCarriesMediaBadgeWhileExpanding() async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        let gif = MediaAttachment(id: "100", type: .gifv, url: URL(string: "https://example.social/m.mp4"), previewUrl: URL(string: "https://example.social/m.png"))
        let base = try status(id: "10")
        let status = Status(id: base.id, createdAt: base.createdAt, account: base.account, content: "<p>本文</p>", spoilerText: "", url: nil, mediaAttachments: [gif])
        #expect(composer.edit(status, source: StatusSource(id: "10", text: "本文", spoilerText: "")))
        try await clock.advance(by: 0.02)

        let strip = try #require(attachmentStrips(in: window).first)
        let badge = try #require(badges(in: strip).first, "添付のサムネイルにバッジがありません")
        #expect(!badge.isHidden)
        // 複製に載せたバッジは、本物と同じコンポーネントで、本物と同じラベルを描く。
        let carried = badges(in: window).filter { !$0.isDescendant(of: strip) && !$0.isHidden && $0.marks == badge.marks }
        #expect(!carried.isEmpty, "広がる間に動かす複製に、バッジを載せていません")
    }

    /// 開閉時に動かす添付メディアのコピーは、開始フレームと着地フレームで実物の写真と同じ見え方になる（オーバーレイ、再生アイコン、バッジを含む）。
    /// 開始時は実物を隠したフレーム、着地時は実物に替えたフレームなので、一致しないと再生アイコンやバッジがちらついて見える。
    /// コピーに何を載せるかは両端の写真ごとに指定するため、片方で渡し忘れてもアニメーション自体は崩れず、ここで描画を比較しないと気づけない。
    /// 動画とGIFは実際のコーデックで書き出して読み込むため、ハング時に停止できるよう`.stallLimit`を付ける。
    @Test(.stallLimit, arguments: [MediaAttachment.Kind.image, .video, .gifv], [true, false])
    func attachmentMorphMatchesRealAtBothEnds(kind: MediaAttachment.Kind, opening: Bool) async throws {
        try await expectAttachmentMorphMatchesReal(kind: kind, failing: false, opening: opening)
    }

    /// 送信失敗した添付メディアも、開始・終了のフレームで実物と同じに見える。カプセル写真の右下の失敗アイコンは写真の外にはみ出すため、はみ出す領域も含めて比較する。
    /// 動画の場合は、失敗アイコンと再生アイコンの両方を載せる。
    @Test(.stallLimit, arguments: [MediaAttachment.Kind.image, .video], [true, false])
    func failedAttachmentMorphMatchesRealAtBothEnds(kind: MediaAttachment.Kind, opening: Bool) async throws {
        try await expectAttachmentMorphMatchesReal(kind: kind, failing: true, opening: opening)
    }

    private func expectAttachmentMorphMatchesReal(kind: MediaAttachment.Kind, failing: Bool, opening: Bool) async throws {
        defer { window.isHidden = true }
        let progress = StallProgress.current
        let composer = try installComposer(media: .localOnly(kind: kind, failing: failing)) { _ in }
        composer.model.apply(configuration: nil, defaultVisibility: .public, defaultSensitive: nil)
        if !opening {
            composer.beginEditing()
        }
        composer.model.applyPickerSelection([try await pickedMedia(kind: kind)])
        progress.note("添付のファイルを書き出した")
        try await waitUntil {
            composer.model.attachments.first.map {
                switch $0.state {
                case .uploaded: !failing
                case .failed: failing
                case .uploading, .processing: false
                }
            } ?? false
        }
        progress.note("添付の送信を終えた")
        try await waitUntilSettled()
        let id = try #require(composer.model.attachments.first?.id)
        useDefaultAnimationDurations()
        let strip = { try #require(self.attachmentStrips(in: self.window).first?.tile(for: id)) }
        let capsule = { try #require(self.restContents(in: self.window).first?.thumbnails.photo(for: id)) }
        let source: UIView = try opening ? capsule() : strip()

        let sourceRect = compared(source, failing: failing)
        let sourceGlyph = playGlyphRegion(of: source)
        let before = try drawWindow()
        if opening {
            composer.beginEditing()
        } else {
            composer.endEditing()
        }
        try await clock.advance(by: 0)
        #expect(source.alpha == 0, "動き始めのコマで、本物を隠していません")
        try expectSameDrawing(drawWindow(), before, in: sourceRect, playGlyph: sourceGlyph, "動き始めのコマの複製が、起点の本物と違って見えます")
        progress.note("動き始めのコマを比べた")

        // 実物を隠している間は、コピーが動いている。表示を戻す直前のフレームを着地フレームとして記録し、実物に替えた最初のフレームと比較する。
        // カプセルの写真同士の影のように実物に替えてからフェードインさせる要素があるため、完全停止後の画面とは比較しない。
        var landing: (image: CGImage, at: TimeInterval)?
        var target: UIView?
        var revealed: CGImage?
        while clock.now < 5 {
            let current: UIView = try opening ? strip() : capsule()
            guard current.alpha == 0 else {
                revealed = try drawWindow()
                break
            }
            target = current
            // 実物に替えるのはアニメーション完了時なので、全アニメーション終了直前のフレームだけを描画する。
            try await clock.advanceToFrameBeforeLastEnd()
            // 最終アニメーションより前に実物に替わると、替わった後のフレームを着地として比較してしまうため、その場合はテストを失敗させる。
            try #require(current.alpha == 0, "動きがすべて終わる前に、行き先の本物に替わりました（\(clock.now)秒）")
            landing = (try drawWindow(), clock.now)
            try await clock.advance(by: LayerClock.frame)
        }
        let landed = try #require(target, "動かす間、行き先の本物を隠していません")
        let last = try #require(landing)
        let first = try #require(revealed, "動き終えても、行き先の本物を隠したままです")
        try expectSameDrawing(last.image, first, in: compared(landed, failing: failing), playGlyph: playGlyphRegion(of: landed), "着地のコマ（\(last.at)秒）の複製が、行き先の本物と違って見えます")
        try await waitUntilSettled()
    }

    /// 開始・終了フレームで比較する、`end`（ストリップのサムネイルまたはカプセルの写真）のウィンドウ内領域。カプセル写真の失敗アイコンは写真の外にはみ出すため、アイコン領域まで含める。
    private func compared(_ end: UIView, failing: Bool) -> CGRect {
        guard failing, let photo = end as? StackedPhotoView else { return region(of: end) }
        return region(of: photo).union(region(of: photo.failureMarkView))
    }

    /// `end`（ストリップのサムネイルまたはカプセルの写真）に表示されている再生アイコンの三角形を囲む、ウィンドウ内領域。再生アイコンがなければnil。
    private func playGlyphRegion(of end: UIView) -> CGRect? {
        func decorations(in view: UIView) -> [MediaTileDecorationView] {
            (view as? MediaTileDecorationView).map { [$0] } ?? view.subviews.flatMap(decorations(in:))
        }
        guard let decoration = decorations(in: end).first(where: { $0.decoration.showsPlay && $0.view(for: .play).alpha > 0 }) else { return nil }
        // 三角は入れ物の真ん中に、記号の大きさで描かれる。
        let glyph = decoration.playGlyph
        let size = glyph.intrinsicContentSize
        let drawn = CGRect(x: glyph.bounds.midX - size.width / 2, y: glyph.bounds.midY - size.height / 2, width: size.width, height: size.height)
        return [CGPoint(x: drawn.minX, y: drawn.minY), CGPoint(x: drawn.maxX, y: drawn.minY), CGPoint(x: drawn.minX, y: drawn.maxY), CGPoint(x: drawn.maxX, y: drawn.maxY)]
            .map { CGRect(origin: glyph.convert($0, to: window), size: .zero) }
            .reduce(CGRect.null) { $0.union($1) }
    }

    /// 画面に表示されている見え方のままウィンドウを描画する。アニメーション途中のフレームも、停止中の時刻の状態で描画される。
    private func drawWindow(sourceLocation: SourceLocation = #_sourceLocation) throws -> CGImage {
        try #require(drawer.image(of: window, sourceLocation: sourceLocation).cgImage, sourceLocation: sourceLocation)
    }

    /// `view`を囲むウィンドウ内領域。傾けた写真も四隅まで含める。
    private func region(of view: UIView) -> CGRect {
        let bounds = view.bounds
        return [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.maxY), CGPoint(x: bounds.maxX, y: bounds.maxY)]
            .map { CGRect(origin: view.convert($0, to: window), size: .zero) }
            .reduce(CGRect.null) { $0.union($1) }
    }

    /// `rect`（ウィンドウ座標）の中で、2枚の画像が同じに見えるかを確かめる。
    /// 傾けた写真の縁や記号の輪郭は、複製と本物で画素の境目への載り方が1画素に満たない幅だけ違い、縁の画素の色の混ざり方が変わる。目で見て分からないこの違いは許すため、
    /// `actual`の画素の色が、`expected`の同じ位置の周囲3×3の画素の色の範囲（成分ごと）に入っていれば、同じとみなす。`playGlyph`（再生アイコンの三角を囲む範囲）の中は、周囲5×5で見る。
    /// 縁の混ざった色は両側の色のあいだに入る。再生アイコンやバッジの有無、角の丸さの違いは、一様な色の中に別の色として現れるので、範囲に入らない。
    /// 複製の三角は、列の大きな記号を縮めて描き、カプセルの本物は小さな記号をそのまま描く。記号は大きさごとに形が比例しないので、頂点の形が1画素ほど違い、
    /// カプセルの写真が画素の境目に載る位置（端末によって1画素に満たない幅だけ変わる）によっては、頂点の画素が周囲3×3の範囲を外れる。
    /// どこでも5×5で見ると、カプセルの写真の角の丸さの違いが範囲に入ってしまうので、三角の中だけ広げる。
    private func expectSameDrawing(_ actual: CGImage, _ expected: CGImage, in rect: CGRect, playGlyph: CGRect?, _ message: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let scale = window.screen.scale
        let pixelRect = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
        let (a, width, height) = try pixels(of: actual, in: pixelRect, sourceLocation: sourceLocation)
        // 範囲の端の画素も、範囲の外のまわりの画素と比べられるよう、まわりの分だけ広く切り出す。
        let margin = 2
        let (b, expectedWidth, expectedHeight) = try pixels(of: expected, in: pixelRect.insetBy(dx: -CGFloat(margin), dy: -CGFloat(margin)), sourceLocation: sourceLocation)
        try #require(width + margin * 2 == expectedWidth && height + margin * 2 == expectedHeight, "範囲がウィンドウの端にかかっています", sourceLocation: sourceLocation)
        // 三角を囲む範囲の、切り出した範囲の左上からの画素。
        let glyphPixels = playGlyph.map { CGRect(x: $0.minX * scale - pixelRect.minX, y: $0.minY * scale - pixelRect.minY, width: $0.width * scale, height: $0.height * scale) }
        var differing = 0
        // 外れた画素の位置（範囲の左上からの画素）と、色と、許した色の範囲。範囲の端の画素は範囲の外の画素とも比べるので、残す画像だけでは読めない。
        var samples: [String] = []
        func allowed(x: Int, y: Int, channel: Int) -> (low: Int, high: Int) {
            let reach = glyphPixels?.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) == true ? 2 : 1
            var low = 255
            var high = 0
            for ny in y + margin - reach ... y + margin + reach {
                for nx in x + margin - reach ... x + margin + reach {
                    let value = Int(b[(ny * expectedWidth + nx) * 4 + channel])
                    low = min(low, value)
                    high = max(high, value)
                }
            }
            return (low, high)
        }
        for y in 0 ..< height {
            for x in 0 ..< width {
                let index = (y * width + x) * 4
                // まわりの画素に同じ位置の画素も入るので、同じ位置の画素と余裕の中で一致すれば、範囲に入る。ほとんどの画素はこれで済み、まわりを見ずに済む。
                let center = ((y + margin) * expectedWidth + x + margin) * 4
                if abs(Int(a[index]) - Int(b[center])) <= Self.drawingTolerance,
                   abs(Int(a[index + 1]) - Int(b[center + 1])) <= Self.drawingTolerance,
                   abs(Int(a[index + 2]) - Int(b[center + 2])) <= Self.drawingTolerance {
                    continue
                }
                let inRange = (0 ..< 3).allSatisfy { channel in
                    let range = allowed(x: x, y: y, channel: channel)
                    let value = Int(a[index + channel])
                    return value >= range.low - Self.drawingTolerance && value <= range.high + Self.drawingTolerance
                }
                guard !inRange else { continue }
                differing += 1
                if samples.count < 5 {
                    let ranges = (0 ..< 3).map { channel in
                        let range = allowed(x: x, y: y, channel: channel)
                        return "\(a[index + channel]) in \(range.low)...\(range.high)"
                    }
                    samples.append("(\(x), \(y)) \(ranges.joined(separator: ", "))")
                }
            }
        }
        #expect(differing == 0, "\(message): \(differing)画素が違います（範囲\(width)×\(height)画素。\(samples.joined(separator: "; "))）", sourceLocation: sourceLocation)
        if differing > 0 {
            // どこが違うかを見られるよう、比べた範囲の2枚を残す。
            for (image, name) in [(actual, "actual"), (expected, "expected")] {
                if let cropped = image.cropping(to: pixelRect), let png = UIImage(cgImage: cropped).pngData() {
                    Attachment.record(png, named: "drawing-\(name).png", sourceLocation: sourceLocation)
                }
            }
        }
    }

    /// 色の範囲に足す余裕（成分ごと、0から255）。
    private static let drawingTolerance = 16

    /// `rect`（画像の画素の座標）を切り出した画素。画像の外にかかる分は切り落とすので、幅と高さも返す。
    private func pixels(of image: CGImage, in rect: CGRect, sourceLocation: SourceLocation) throws -> (pixels: [UInt8], width: Int, height: Int) {
        let cropped = try #require(image.cropping(to: rect), sourceLocation: sourceLocation)
        let width = cropped.width
        let height = cropped.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return (pixels, width, height)
    }

    /// ローカルファイルの添付。送信前に中身を読み込むため、有効なファイルを用意する。サムネイルは`ComposeMediaService.localOnly`の`makeThumbnail`で生成する。
    private func pickedMedia(kind: MediaAttachment.Kind) async throws -> PickedMedia {
        let folder = TestScratch.url("InlineComposeControllerTests").appending(path: "attachment-\(kind)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file: LocalMediaFile
        switch kind {
        case .video, .gifv:
            let url = folder.appending(path: "m.mp4")
            try FileManager.default.copyItem(at: try #require(Bundle(for: Self.self).url(forResource: "attachment", withExtension: "mp4")), to: url)
            file = LocalMediaFile(url: url, mimeType: "video/mp4", kind: kind)
        default:
            let url = folder.appending(path: "m.jpg")
            try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).jpegData(withCompressionQuality: 0.8) { context in
                UIColor.systemBlue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
            } as Data?).write(to: url)
            file = LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image)
        }
        return PickedMedia(assetIdentifier: "m") { _ in file }
    }

    private func badges(in view: UIView) -> [MediaBadgeView] {
        (view as? MediaBadgeView).map { [$0] } ?? view.subviews.flatMap(badges(in:))
    }

    /// 送信を待機させるComposeModelで投稿欄を再構築する。
    private func installComposer(media: ComposeMediaService<UIImage> = .unavailable, keyboardNotifications: NotificationCenter = .default, post: @escaping (StatusDraft) async throws -> Void) throws -> InlineComposeController {
        let tabBarController = UITabBarController(tabs: [UITab(title: "ホーム", image: nil, identifier: "home") { _ in UIViewController() }])
        window.rootViewController = tabBarController
        let composer = InlineComposeController(model: ComposeModel<UIImage>(tasks: TaskScope(), myAccountID: "1", media: media, backgroundTime: { _ in {} }, post: post), tuning: tuning, settings: settings, keyboardNotifications: keyboardNotifications)
        composer.install(in: tabBarController)
        window.layoutIfNeeded()
        useLayerClock(in: composer)
        hideSoftwareKeyboard()
        return composer
    }

    private func pickedImage() throws -> PickedMedia {
        let folder = TestScratch.url("InlineComposeControllerTests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "a.jpg")
        // 送信前にサイズを読み込むため、有効な画像を用意する。
        try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
        } as Data?).write(to: url)
        return PickedMedia(assetIdentifier: "a") { _ in LocalMediaFile(url: url, mimeType: "image/jpeg", kind: .image) }
    }

    private func attachmentStrips(in view: UIView) -> [ComposeAttachmentStrip] {
        (view as? ComposeAttachmentStrip).map { [$0] } ?? view.subviews.flatMap(attachmentStrips(in:))
    }

    private func textFields(in view: UIView) -> [UITextField] {
        (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
    }

    private func textViews(in view: UIView) -> [UITextView] {
        (view as? UITextView).map { [$0] } ?? view.subviews.flatMap(textViews(in:))
    }

    private func showContextMenu() {
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        composer.attachmentStrip.collectionView(collectionView, willDisplayContextMenu: UIContextMenuConfiguration(), animator: nil)
    }

    private func endContextMenu() {
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        composer.attachmentStrip.collectionView(collectionView, willEndContextMenuInteraction: UIContextMenuConfiguration(), animator: nil)
    }

    /// 画面の下端から`height`だけキーボードが上がった、という通知を送る。0なら隠れた。
    private func postKeyboardFrame(height: CGFloat, to center: NotificationCenter = .default) {
        let frame = CGRect(x: 0, y: window.bounds.maxY - height, width: window.bounds.width, height: height)
        center.post(name: UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [UIResponder.keyboardFrameEndUserInfoKey: frame])
    }

    /// ラベルの文字が省略も切り取りもされずに収まっている。UILabelが本来の幅を確保し、ボタンがその文字を囲んでいる。
    private func expectChipFitsTitle(_ button: UIButton, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let label = button.titleLabel else {
            Issue.record("ラベルのボタンにUILabelがありません", sourceLocation: sourceLocation)
            return
        }
        #expect(label.bounds.width >= label.intrinsicContentSize.width - 0.5, "ラベルの文字が縮んでいます: \(label.bounds.width) / \(label.intrinsicContentSize.width)\n\(composer.stateDump())", sourceLocation: sourceLocation)
        #expect(button.bounds.width >= label.frame.maxX, "ラベルが文字より狭くなりました\n\(composer.stateDump())", sourceLocation: sourceLocation)
    }

    /// 非表示設定を有効にすると、空の投稿欄は未編集時のみ隠れ、タイムライン下部の余白にも含めない。書き始めると表示され、空のまま閉じると再び隠れる。
    @Test func hidesEmptyBarOnlyWhileNotEditing() async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        var obscured: CGFloat = -1
        composer.onObscuredHeightChange = { obscured = $0 }
        settings.hidesEmptyComposeBar = true
        try await clock.advance(by: 0.10)
        #expect(composer.isBarHidden, "設定で隠しても、空の投稿欄が隠れません\n\(composer.stateDump())")
        #expect(obscured == 0, "隠しているのに、タイムラインの下の余白に数えています: \(obscured)")

        composer.beginEditing()
        try await clock.advance(by: 0.10)
        #expect(!composer.isBarHidden, "書き始めても、投稿欄が隠れたままです\n\(composer.stateDump())")
        #expect(obscured > 0)

        composer.endEditing()
        try await clock.advance(by: 0.08)
        #expect(composer.isBarHidden, "空のまま閉じても、投稿欄が隠れません\n\(composer.stateDump())")
        let bar = try composerBar()
        let moving = try #require(bar.layer.presentation()).frame
        #expect(moving.minY < window.bounds.maxY, "投稿欄が下がらずに消えました: \(moving)")
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(bar.frame.minY >= window.bounds.maxY, "隠したのに、投稿欄が画面の外に出ていません: \(bar.frame)")
        #expect(bar.frame.height >= 30, "画面の外に出すときに、投稿欄が縮められました: \(bar.frame)")

        settings.hidesEmptyComposeBar = false
        try await clock.advance(by: 0.10)
        #expect(!composer.isBarHidden, "設定を戻しても、投稿欄が隠れたままです\n\(composer.stateDump())")
    }

    /// 折りたたまない設定では、未編集時も入力欄とツールバーを表示しておき、編集開始・終了時にボタンの位置を動かさない。
    /// 投稿欄を選択して展開されると、その位置にボタンが移動してきて、連続で選択したときにボタンを誤って選択してしまうため。
    @Test func keepsBarOpenWhileNotEditing() async throws {
        defer { window.isHidden = true }
        settings.keepsComposeBarOpen = true
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let textView = try #require(textViews(in: window).first)
        #expect(!textView.isHidden, "折りたたまない設定なのに、書いていないときに入力欄が隠れています\n\(composer.stateDump())")
        #expect(composer.stateDump().contains("editing: false open: true"), "折りたたまない設定なのに、カプセルに折りたたんでいます\n\(composer.stateDump())")
        let bar = try composerBar()
        let resting = bar.frame

        composer.beginEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(bar.frame == resting, "書き始めると、投稿欄の形が変わりました: \(resting) → \(bar.frame)")

        composer.endEditing()
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(composer.stateDump().contains("editing: false open: true"), "書き終えると、カプセルに折りたたみました\n\(composer.stateDump())")
        #expect(bar.frame == resting, "書き終えると、投稿欄の形が変わりました: \(resting) → \(bar.frame)")
        #expect(composer.overlappingRows.isEmpty, "行が重なりました\n\(composer.stateDump())")

        settings.keepsComposeBarOpen = false
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(composer.stateDump().contains("open: false"), "設定を戻しても、カプセルに折りたたみません\n\(composer.stateDump())")
        #expect(bar.frame.height < resting.height, "設定を戻しても、投稿欄が細くなりません: \(bar.frame)")
    }

    /// 折りたたまない設定を有効にしたら、編集開始前から有効になるボタン（メディア添付など）のために、既定値を読み込ませる。
    @Test func loadsDefaultsWhenOpeningWithoutEditing() async throws {
        defer { window.isHidden = true }
        var loads = 0
        composer.onOpenWithoutEditing = { loads += 1 }
        settings.keepsComposeBarOpen = true
        try await waitUntilSettled()
        #expect(loads == 1, "折りたたまない設定にしても、既定の値を読ませていません")
    }

    /// 空の投稿欄を非表示にしている間に折りたたまない設定を有効にしても、再表示時はカプセルではなく展開状態で表示する。
    @Test func showsOpenBarAfterKeepingOpenWhileHidden() async throws {
        defer { window.isHidden = true }
        settings.hidesEmptyComposeBar = true
        try await waitUntilSettled()
        #expect(composer.isBarHidden)

        settings.keepsComposeBarOpen = true
        try await waitUntilSettled()
        settings.hidesEmptyComposeBar = false
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(!composer.isBarHidden)
        #expect(composer.stateDump().contains("editing: false open: true"), "隠している間に折りたたまない設定にしたのに、カプセルで出しました\n\(composer.stateDump())")
        let textView = try #require(textViews(in: window).first)
        #expect(!textView.isHidden, "隠している間に折りたたまない設定にしたのに、入力欄を出していません")
    }

    /// 書きかけの本文や返信先があるときは、閉じても隠さない。残っていることに気づけるようにする。
    @Test func keepsBarShownWhileDraftRemains() async throws {
        defer { window.isHidden = true }
        settings.hidesEmptyComposeBar = true
        composer.beginEditing()
        composer.model.text = "書きかけ"
        composer.endEditing()
        try await clock.advance(by: 0.10)
        #expect(!composer.isBarHidden, "書きかけの本文があるのに、投稿欄を隠しました\n\(composer.stateDump())")

        composer.model.text = ""
        try await clock.advance(by: 0.10)
        #expect(composer.isBarHidden, "本文を消しても、投稿欄が隠れません\n\(composer.stateDump())")

        composer.reply(to: try status(id: "10"))
        composer.endEditing()
        try await clock.advance(by: 0.10)
        #expect(!composer.isBarHidden, "返信先があるのに、投稿欄を隠しました\n\(composer.stateDump())")
    }

    /// 編集途中で下書きが変更された後、閉じてから下書きが空になっても（送信中に閉じ、送信完了後に空へ戻った場合など）、非表示にする。
    @Test func hidesBarWhenDraftEmptiesAfterEndingEditing() async throws {
        defer { window.isHidden = true }
        settings.hidesEmptyComposeBar = true
        composer.beginEditing()
        try await clock.advance(by: 0.05)
        composer.model.text = "書きかけ"
        try await clock.advance(by: 0.05)
        composer.endEditing()
        try await clock.advance(by: 0.05)
        #expect(!composer.isBarHidden)

        composer.model.text = ""
        try await clock.advance(by: 0.10)
        #expect(composer.isBarHidden, "閉じたあとに下書きが空になっても、投稿欄が隠れません\n\(composer.stateDump())")
    }

    /// 非表示設定の状態で編集中にキーボードが閉じ始めたら、編集終了を待たずにバーも画面外へ下げる。
    /// キーボードが戻ったら、バーもキーボードの上に戻す。
    @Test func sinksWithKeyboardBeforeEndingEditing() async throws {
        defer { window.isHidden = true }
        settings.hidesEmptyComposeBar = true
        composer.beginEditing()
        try await clock.advance(by: 0.10)
        postKeyboardFrame(height: 336)
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let bar = try composerBar()
        // テストで送るキーボードの通知では`keyboardLayoutGuide`が動かないので、キーボードの上にあるかではなく、画面内にあるかで判定する。
        #expect(bar.frame.maxY <= window.bounds.maxY, "書き始めても、投稿欄が画面の中にありません: \(bar.frame)")

        postKeyboardFrame(height: 0)
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(composer.stateDump().contains("editing: true"))
        #expect(bar.frame.minY >= window.bounds.maxY, "キーボードが下がっても、投稿欄が画面の外に出ていません: \(bar.frame)")

        postKeyboardFrame(height: 336)
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(bar.frame.maxY <= window.bounds.maxY, "キーボードが戻っても、投稿欄が画面の中に戻りません: \(bar.frame)")
    }

    /// 表示アニメーションの途中で閉じても、表示アニメーションの終了時に、下降中のバーを未編集時の形状へ切り替えない。画面外へ出てから切り替える。
    @Test func interruptedShowKeepsEditingShapeWhileSlidingOut() async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        tuning.setValue(1.0, for: TuningCatalog.composeMorphDuration)
        settings.hidesEmptyComposeBar = true
        try await waitUntilSettled()
        composer.beginEditing()
        try await clock.advance(by: 0.30)
        composer.endEditing()
        // 下降中に何度か確認し、未編集時の形状になっていれば、すでに画面外で停止していることを検証する。
        let bar = try composerBar()
        for _ in 0..<30 {
            try await clock.advance(by: 0.05)
            guard composer.stateDump().contains("rest hidden=false") else { continue }
            let moving = (bar.layer.animationKeys() ?? []).filter { $0.hasPrefix("position") }
            #expect(moving.isEmpty && bar.frame.minY >= window.bounds.maxY, "下がっている途中で、書いていないときの形に変えました: \(moving) \(bar.frame)\n\(composer.stateDump())")
            break
        }
        try await waitUntilSettled()
        #expect(composer.stateDump().contains("rest hidden=false"), "画面の外に出ても、書いていないときの形に戻していません\n\(composer.stateDump())")
    }

    /// 展開したまま閉じても、画面外に出るまでは展開状態の形状のまま下げる。
    @Test func expandedBarKeepsHeightWhileSlidingOut() async throws {
        defer { window.isHidden = true }
        useDefaultAnimationDurations()
        settings.hidesEmptyComposeBar = true
        composer.beginEditing()
        try await waitUntilSettled()
        let expand = try #require(buttons(in: window).first { $0.accessibilityLabel == "広げて書く" })
        expand.sendActions(for: .primaryActionTriggered)
        try await waitUntilSettled()
        window.layoutIfNeeded()
        let bar = try composerBar()
        let expandedHeight = bar.bounds.height

        composer.endEditing()
        try await clock.advance(by: 0.05)
        window.layoutIfNeeded()
        #expect(abs(bar.bounds.height - expandedHeight) < 1, "下げ始めたときに、広げた高さを保っていません: \(bar.bounds.height) / \(expandedHeight)")
        try await waitUntilSettled()
        window.layoutIfNeeded()
        #expect(bar.frame.minY >= window.bounds.maxY)
        #expect(bar.bounds.height < expandedHeight, "画面の外に出ても、広げる前の形に戻していません\n\(composer.stateDump())")
    }

    /// 開閉アニメーションで本文テキストを移動させるブロックは、開始時と着地時で、実物のテキストと同じピクセル位置に同じグリフと色で描画する。
    /// 開始時は実物を隠したフレーム、着地時は実物に切り替えたフレームなので、ずれると文字が1フレームで跳んだり、太さや色が急変したりする。
    /// 返信時は、入力欄の同じ行に宛先が並び、本文は行の途中（ピクセル境界からサブピクセル単位でずれた位置）から始まる。
    @Test(arguments: [true, false], [false, true])
    func textMorphMatchesRealTextAtBothEnds(opening: Bool, replying: Bool) async throws {
        defer { window.isHidden = true }
        let body = "きょうはいい天気"
        if replying {
            composer.reply(to: try status(id: "10"))
        } else {
            composer.beginEditing()
        }
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText(body)
        try await waitUntilSettled()
        let typedStart = (textView.text as NSString).length - (body as NSString).length
        if opening {
            composer.endEditing()
            try await waitUntilSettled()
        }
        useDefaultAnimationDurations()
        let label = try #require(restContents(in: window).first?.label)
        // 位置はバー内の座標で比べる。開閉ではバー全体が動き、移動用ブロックも実物もバーと一緒に動くため。
        let bar = try composerBar()
        // 実物と移動用ブロックは、それぞれ描画した先頭文字のインク重心で比べる。描画ピクセルで比べないと、ピクセル境界へのスナップによるずれを検出できないため。
        let capsule = { try self.ink(of: label, glyphs: self.firstGlyph(of: label), in: bar) }
        let field = {
            let start = try #require(textView.position(from: textView.beginningOfDocument, offset: typedStart))
            let range = try #require(textView.textRange(from: start, to: textView.position(from: start, offset: 1) ?? start))
            return try self.ink(of: textView, glyphs: textView.firstRect(for: range).insetBy(dx: 0, dy: -8), in: bar)
        }
        // 本物は、動かす前と動き終えたあとに描く。動いている途中は、行を入れ替えて並べ直しているため。
        let source = try opening ? capsule() : field()
        let chunks = { self.textLines(in: self.window).filter { $0.overhang > 0 && $0.attributedText.string == body } }
        // 表示されている移動用ブロック。開始・終了の両端に合わせて描画した2つの行を重ねて運び、途中で切り替える。
        let shown = { chunks().max { ($0.layer.presentation()?.opacity ?? 0) < ($1.layer.presentation()?.opacity ?? 0) } }

        if opening {
            composer.beginEditing()
        } else {
            composer.endEditing()
        }
        try await clock.advance(by: 0)
        let first = try #require(shown(), "本文を動かすかたまりがありません\n\(composer.stateDump())")
        #expect(first.layer.presentation()?.opacity == 1)
        #expect(chunks().filter { $0 !== first }.allSatisfy { ($0.layer.presentation()?.opacity ?? 0) == 0 }, "動き始めのコマで、行き先の端に合わせた行も見えています")
        expectSameLook(first.attributedText, label.attributedText)
        expectSameLook(first.attributedText, textView.textStorage)
        expectClose(try glyphInk(of: first, in: bar), source, "動き始めのかたまりが、本物の文字と同じ画素にありません")

        // 移動用ブロックを外す直前のフレームにおける、表示中の行の位置。
        var landing: (line: TextLineView, ink: CGPoint)?
        while let line = shown() {
            #expect(clock.now < 5, "動き終えても、かたまりが残っています")
            guard clock.now < 5 else { break }
            landing = (line, try glyphInk(of: line, in: bar))
            try await clock.advance(by: LayerClock.frame)
        }
        try await waitUntilSettled()
        let last = try #require(landing)
        #expect(last.line.layer.presentation()?.opacity ?? last.line.layer.opacity == 1)
        expectClose(last.ink, try opening ? field() : capsule(), "着地のコマのかたまりが、本物の文字と同じ画素にありません")
        #expect(label.concealedRanges.isEmpty, "動き終えても、カプセルの文字を隠しています")
        #expect(textView.layer.mask == nil, "動き終えても、入力欄の文字を隠しています")
    }

    /// 返信の宛先だけを含む下書きを開くと、宛先は入力欄の実物の文字と同じ位置でフェードインする。
    /// カプセル状態では非表示の入力欄の高さが0なので、その場で出し入れするコンテナは高さ0から伸びる。コンテナの中身をそのサイズに合わせて伸縮させていたため、
    /// アニメーション途中で引き返すと中身の高さがずれ、宛先が欄の高さ分だけ下（ツールバーの上）に描かれ、終了後に本文の行へ飛んでいた。
    @Test func openingReplyDraftShowsMentionOnTextLine() async throws {
        defer { window.isHidden = true }
        composer.reply(to: try status(id: "10"))
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        let mention = textView.text ?? ""
        try #require(mention.hasPrefix("@"), "返信の宛先が入っていません: \(mention)")
        composer.endEditing()
        try await waitUntilSettled()
        useDefaultAnimationDurations()
        let bar = try composerBar()
        let chunk = { self.textLines(in: self.window).first { $0.overhang > 0 && mention.hasPrefix($0.attributedText.string) && !$0.attributedText.string.isEmpty } }

        composer.beginEditing()
        try await clock.advance(by: 0)
        let start = clock.now
        var landing: CGPoint?
        // ブロックを外すまでのフレームごとの記録。失敗時に、どのフレームで何が起きて外れたかを確認する。
        var frames: [String] = []
        while let line = chunk() {
            #expect(clock.now < 5, "動き終えても、かたまりが残っています")
            guard clock.now < 5 else { break }
            let opacity = line.layer.presentation()?.opacity ?? 0
            let ink = try glyphInk(of: line, in: bar)
            if opacity > 0.5 {
                landing = ink
            }
            frames.append(String(format: "%.3f 不透明度%.2f y=%.3f ", clock.now - start, opacity, ink.y) + surroundings(of: textView))
            try await clock.advance(by: LayerClock.frame)
        }
        let removed = "かたまりが外れたコマ: " + String(format: "%.3f ", clock.now - start) + surroundings(of: textView)
        try await waitUntilSettled()
        let last = try #require(landing, "宛先をフェードインさせるかたまりがありません\n\(composer.stateDump())")
        let range = try #require(textView.textRange(from: textView.beginningOfDocument, to: textView.position(from: textView.beginningOfDocument, offset: 1) ?? textView.beginningOfDocument))
        expectClose(last, try ink(of: textView, glyphs: textView.firstRect(for: range).insetBy(dx: 0, dy: -8), in: bar), """
        着地のコマの宛先が、入力欄の本物の文字と同じ位置にありません
        \(removed)
        \(frames.joined(separator: "\n"))
        \(composer.stateDump())
        """)
    }

    /// アニメーション途中でブロックが外れる原因を追うための周辺状態。残っている有限アニメーション数、入力欄のフォーカス、ウィンドウ・シーン・アプリの状態を記録する。
    /// 2026-11-10に、開き始めてから0.3秒ほど（通常は0.87秒ほど）でブロックが外れ、着地の0.87pt手前の位置を最後に読んで失敗した。
    /// 途中でフォーカスを外すと着地の手前で止まるが、閉じるアニメーションの分だけ長くかかり、短く終わった失敗回とは一致しない。
    /// 他ウィンドウの前面表示、キーボード通知の送信、入力欄の変更通知では着地は変わらなかった。
    private func surroundings(of textView: UITextView) -> String {
        let scene = window.windowScene
        return "動き\(LayerClock.finiteAnimations(in: window.layer).count) フォーカス\(textView.isFirstResponder) キー\(window.isKeyWindow) 隠れ\(window.isHidden) シーン\(scene.map { "\($0.activationState.rawValue)" } ?? "なし") アプリ\(UIApplication.shared.applicationState.rawValue)"
    }

    /// 開閉で本文を動かす間、移動用ブロックの文字は実物と同じサイズで描画する。
    /// 文字を描画するビューのフレームが開閉アニメーション内で初めて決まると、サイズ0から拡大するアニメーションになり、描画した文字がそのフレームに合わせて縮小して見えていた。
    /// 開き始めはフレームがほぼ0なので、カプセルの文字が消えたように見えた。
    @Test(arguments: [true, false])
    func textMorphKeepsGlyphSizeWhileMoving(opening: Bool) async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText((1...8).map { "\($0)行目" }.joined(separator: "\n"))
        try await waitUntilSettled()
        if opening {
            composer.endEditing()
            try await waitUntilSettled()
        }
        useDefaultAnimationDurations()

        if opening {
            composer.beginEditing()
        } else {
            composer.endEditing()
        }
        try await clock.advance(by: 0)
        var checked = 0
        while case let chunks = textLines(in: window).filter({ $0.overhang > 0 }), !chunks.isEmpty, clock.now < 5 {
            for chunk in chunks {
                // 文字を描画するビュー（行ビュー内の1枚）のフレームを、開閉アニメーションで動かしていないか確認する。描画内容がフレームに合わせて伸縮してしまうため。
                let canvas = try #require(chunk.subviews.first)
                let moving = (canvas.layer.animationKeys() ?? []).filter { $0.contains("bounds") || $0.contains("position") }
                #expect(moving.isEmpty, "文字を描くビューの枠が動いています: \(moving) \(chunk.attributedText.string)")
                checked += 1
            }
            try await clock.advance(by: LayerClock.frame)
        }
        #expect(checked > 0, "本文を動かすかたまりがありません")
    }

    /// 行が増えて入力欄を伸ばすアニメーション中に上限行数を超えて内部スクロールに移行しても、完了後に本文をboundsでクリップする。
    /// 完了時にクリップを解除していたため、スクロールしているのに枠外の行が見え、下のツールバーに重なっていた。
    @Test func growingPastLimitWhileGrowingKeepsTextClipped() async throws {
        defer { window.isHidden = true }
        // 完了ハンドラの呼び出しタイミングを制御するため、レイアウト変更のみ実行し、完了ハンドラは後でまとめて呼ぶ。
        var completions: [@MainActor () -> Void] = []
        // 完了ハンドラは投稿欄を保持し、投稿欄は差し替えたクロージャ経由でこの配列を保持するため、テスト終了時に空にして循環参照を切る。
        defer { completions = [] }
        composer.animateTextHeight = { _, _, changes, completion in
            changes()
            completions.append(completion)
        }
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText("1行目\n2行目\n3行目")
        for completion in completions { completion() }
        completions = []
        try await waitUntilSettled()

        textView.insertText("\n4行目")
        #expect(completions.count == 1, "4行目に改行しても、欄の高さを変える動きが始まりません")
        textView.insertText("\n5行目\n6行目\n7行目")
        for completion in completions { completion() }
        try await waitUntilSettled()

        #expect(textView.isScrollEnabled && textView.clipsToBounds, "スクロールしているのに、本文を枠で切っていません\n\(composer.stateDump())")
    }

    /// 上限の5行ちょうどの本文は、スクロールさせずにすべて表示する。
    /// 日本語のグリフでは、TextKitが行をフォントの`lineHeight`より高く配置する。上限を`lineHeight`の5倍にしていたため、5行目でスクロールに切り替わり、1行目の上部が欄外に隠れていた。
    @Test func fiveLinesFitWithoutScrolling() async throws {
        defer { window.isHidden = true }
        settings.appearance.glyphLanguage = .japanese
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText((1...5).map { "\($0)行目" }.joined(separator: "\n"))
        try await waitUntilSettled()

        #expect(!textView.isScrollEnabled && textView.contentOffset.y == 0, "5行の本文が欄に収まっていません\n\(composer.stateDump())")
    }

    /// 共有で挿入した本文が5行に収まれば、展開せずに編集を始める。
    /// 共有された本文は末尾に改行を付けるため、4行の本文とカーソル行で5行になる。上限を低く見積もっていたため、収まるのに展開してしまい、開くアニメーションと広げるアニメーションが競合して行が重なっていた。
    @Test func sharedTextFittingFiveLinesDoesNotExpand() async throws {
        defer { window.isHidden = true }
        settings.appearance.glyphLanguage = .japanese
        _ = composer.beginEditing(inserting: StatusDraft(text: (1...4).map { "\($0)行目" }.joined(separator: "\n") + "\n"), replacing: false)
        try await waitUntilSettled()

        #expect(buttons(in: window).contains { $0.accessibilityLabel == "広げて書く" }, "5行に収まる共有の本文で広げています\n\(composer.stateDump())")
    }

    /// 5行に収まらない本文を共有で挿入すると、展開状態で開き、本文テキストを動かすブロックは展開後の入力欄の実物の文字位置に着地する。
    /// 開き始めてから展開していたため、下書きを破棄して編集を始めると、このテストでは展開されないまま終わり、シミュレーターではブロックが展開前の行に着地して完了まで実物と別位置に二重描画されていた。
    @Test func sharedTextPastFiveLinesOpensExpanded() async throws {
        defer { window.isHidden = true }
        settings.appearance.glyphLanguage = .japanese
        useDefaultAnimationDurations()
        let bar = try composerBar()
        let lines = (1...8).map { "\($0)行目" }
        let firstLine = lines[0]
        let shown = {
            self.textLines(in: self.window)
                .filter { $0.overhang > 0 && $0.attributedText.string.hasPrefix(firstLine) }
                .max { ($0.layer.presentation()?.opacity ?? 0) < ($1.layer.presentation()?.opacity ?? 0) }
        }

        // 共有で、書きかけの下書きを捨てて新しく書くときと同じく、カプセルに下書きを出してから捨てる。
        composer.model.text = "下書き"
        try await waitUntilSettled()
        composer.discardDraft()
        _ = composer.beginEditing(inserting: StatusDraft(text: lines.joined(separator: "\n") + "\n"), replacing: false)
        try await clock.advance(by: 0)
        // ブロックを外す直前のフレームにおける、最初の行の位置。
        var landing: CGPoint?
        while let line = shown() {
            #expect(clock.now < 5, "動き終えても、かたまりが残っています")
            guard clock.now < 5 else { break }
            landing = try glyphInk(of: line, in: bar)
            try await clock.advance(by: LayerClock.frame)
        }
        try await waitUntilSettled()

        // 展開されていなければ、最初の行は欄外にあって計測できないため、ここで停止する。
        try #require(buttons(in: window).contains { $0.accessibilityLabel == "元の大きさに戻す" }, "5行に収まらない共有の本文で広げていません\n\(composer.stateDump())")
        let textView = try #require(textViews(in: window).first)
        let range = try #require(textView.textRange(from: textView.beginningOfDocument, to: textView.position(from: textView.beginningOfDocument, offset: 1) ?? textView.beginningOfDocument))
        let field = try ink(of: textView, glyphs: textView.firstRect(for: range), in: bar)
        expectClose(try #require(landing, "最初の行を動かすかたまりがありません"), field, "着地のコマのかたまりが、広げた欄の本物の文字と同じ画素にありません")
    }

    /// 展開した投稿欄を閉じる途中に、5行に収まらない本文を共有で挿入しても、本文テキストを動かすブロックは展開後の入力欄の実物の文字位置に着地する。
    /// 開くアニメーション内で展開する際に、元の高さへ戻す途中のフラグをクリアしていなかったため、開く間は本文の高さが5行上限のまま計算され、ブロックがその行に着地していた。
    @Test func sharedTextPastFiveLinesWhileCollapsingLandsOnExpandedField() async throws {
        defer { window.isHidden = true }
        settings.appearance.glyphLanguage = .japanese
        composer.beginEditing()
        try await waitUntilSettled()
        let expand = try #require(buttons(in: window).first { $0.accessibilityLabel == "広げて書く" })
        expand.sendActions(for: .primaryActionTriggered)
        try await waitUntilSettled()
        useDefaultAnimationDurations()
        let bar = try composerBar()
        let lines = (1...8).map { "\($0)行目" }
        let firstLine = lines[0]
        let shown = {
            self.textLines(in: self.window)
                .filter { $0.overhang > 0 && $0.attributedText.string.hasPrefix(firstLine) }
                .max { ($0.layer.presentation()?.opacity ?? 0) < ($1.layer.presentation()?.opacity ?? 0) }
        }

        composer.endEditing()
        try await clock.advance(by: LayerClock.frame * 3)
        _ = composer.beginEditing(inserting: StatusDraft(text: lines.joined(separator: "\n") + "\n"), replacing: false)
        try await clock.advance(by: 0)
        // ブロックを外す直前のフレームにおける、最初の行の位置。
        var landing: CGPoint?
        while let line = shown() {
            #expect(clock.now < 5, "動き終えても、かたまりが残っています")
            guard clock.now < 5 else { break }
            landing = try glyphInk(of: line, in: bar)
            try await clock.advance(by: LayerClock.frame)
        }
        try await waitUntilSettled()

        let textView = try #require(textViews(in: window).first)
        try #require(textView.bounds.height >= textView.contentSize.height - 1, "広げた欄に本文が収まっていません\n\(composer.stateDump())")
        let range = try #require(textView.textRange(from: textView.beginningOfDocument, to: textView.position(from: textView.beginningOfDocument, offset: 1) ?? textView.beginningOfDocument))
        let field = try ink(of: textView, glyphs: textView.firstRect(for: range), in: bar)
        expectClose(try #require(landing, "最初の行を動かすかたまりがありません"), field, "着地のコマのかたまりが、広げた欄の本物の文字と同じ画素にありません")
    }

    /// 入力欄内でスクロールするほど書き、末尾にカーソルを置いたまま閉じて開き直すと、本文テキストを動かすブロックはカーソル行までスクロールした実物の文字位置に着地する。
    /// ブロックの着地点をカーソル行へスクロールする前の位置（先頭）で計測していたため、アニメーション完了後に本文が1フレームで飛んでいた。
    @Test func reopeningLandsTextMorphOnCaretLine() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        let lines = (1...8).map { "\($0)行目" }
        let lastLine = lines[lines.count - 1]
        textView.insertText(lines.joined(separator: "\n"))
        try await waitUntilSettled()
        composer.endEditing()
        try await waitUntilSettled()
        useDefaultAnimationDurations()
        let bar = try composerBar()
        let shown = {
            self.textLines(in: self.window)
                .filter { $0.overhang > 0 && $0.attributedText.string == lastLine }
                .max { ($0.layer.presentation()?.opacity ?? 0) < ($1.layer.presentation()?.opacity ?? 0) }
        }

        composer.beginEditing()
        try await clock.advance(by: 0)
        // ブロックを外す直前のフレームにおける、最後の行の位置。
        var landing: CGPoint?
        while let line = shown() {
            #expect(clock.now < 5, "動き終えても、かたまりが残っています")
            guard clock.now < 5 else { break }
            landing = try glyphInk(of: line, in: bar)
            try await clock.advance(by: LayerClock.frame)
        }
        try await waitUntilSettled()

        #expect(textView.isScrollEnabled && textView.contentOffset.y > 0, "本文がカーソルの行までスクロールしていません\n\(composer.stateDump())")
        let start = try #require(textView.position(from: textView.endOfDocument, offset: -(lastLine as NSString).length))
        let range = try #require(textView.textRange(from: start, to: textView.position(from: start, offset: 1) ?? start))
        // 上下に広げて計測すると上の行の文字のインクまで拾うため、行のフレームのまま計測する。
        let field = try ink(of: textView, glyphs: textView.firstRect(for: range), in: bar)
        expectClose(try #require(landing, "最後の行を動かすかたまりがありません"), field, "着地のコマのかたまりが、スクロールした本物の文字と同じ画素にありません")
    }

    /// 開く途中で末尾に入力した場合は本文を動かし続け、追加した文字とカーソルを隠さない。行の途中に挿入した場合はブロックを外して実物を表示する。
    /// 実物はアニメーション開始時に計測した行位置でマスクしているため、行の途中に挿入すると入力した文字が隠れ、ブロックは入力前の文字列のまま残っていた。
    @Test func typingWhileOpeningShowsTypedText() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText("きょうはいい天気")
        try await waitUntilSettled()
        composer.endEditing()
        try await waitUntilSettled()
        useDefaultAnimationDurations()
        let isMorphing = { self.textLines(in: self.window).contains { $0.overhang > 0 } }

        composer.beginEditing()
        try await clock.advance(by: 0.05)
        #expect(isMorphing())
        let caret = { textView.caretRect(for: textView.selectedTextRange?.start ?? textView.endOfDocument) }
        #expect(isCaretShown(caret(), in: textView), "開く途中に、カーソルを隠しています")

        textView.insertText("だ")
        let lastStart = try #require(textView.position(from: textView.endOfDocument, offset: -1))
        let typed = try #require(textView.textRange(from: lastStart, to: textView.endOfDocument))
        let typedRect = textView.firstRect(for: typed)
        #expect(isMorphing(), "末尾に打ち足しただけで、本文を動かすのをやめました")
        #expect(isShown(CGPoint(x: typedRect.midX, y: typedRect.midY), in: textView), "打ち足した文字を隠しています")
        #expect(isCaretShown(caret(), in: textView), "打ち足したあとのカーソルを隠しています")

        textView.selectedRange = NSRange(location: 2, length: 0)
        textView.insertText("う")
        #expect(!isMorphing(), "行の途中に打っても、かたまりで打つ前の文字を描き続けています")
        #expect(textView.layer.mask == nil, "行の途中に打っても、入力欄の文字を隠しています")
        try await waitUntilSettled()
    }

    /// 実物の文字を隠すマスクの穴は、隣接する行の間も隠す。穴は上下に広げてあり隣の行の穴と重なるため、重なった部分を描き戻すと、
    /// 動いている間、行の境界に実物の文字の端が見えていた。
    @Test func concealsBetweenAdjacentLines() async throws {
        defer { window.isHidden = true }
        composer.beginEditing()
        try await waitUntilSettled()
        let textView = try #require(textViews(in: window).first)
        textView.becomeFirstResponder()
        textView.insertText(String(repeating: "あいうえおかきくけこ", count: 4))
        try await waitUntilSettled()
        composer.endEditing()
        try await waitUntilSettled()
        useDefaultAnimationDurations()

        composer.beginEditing()
        try await clock.advance(by: 0.05)
        let lines = try #require(textView.textLayoutManager).textLayoutFragments(in: textView)
        #expect(lines.count >= 2, "本文が2行に折り返していません")
        // 2行目の先頭文字の上端の、すぐ上とすぐ下。
        let start = try #require(textView.position(from: textView.beginningOfDocument, offset: lines[1]))
        let rect = textView.firstRect(for: try #require(textView.textRange(from: start, to: textView.position(from: start, offset: 1) ?? start)))
        #expect(!isShown(CGPoint(x: rect.midX, y: rect.minY - 1), in: textView), "行の境目の上を隠していません")
        #expect(!isShown(CGPoint(x: rect.midX, y: rect.minY + 1), in: textView), "行の境目の下を隠していません")
        try await waitUntilSettled()
    }

    /// カーソルの左端から右端まで、隠れていないか。行末のカーソルは、最後の文字の穴に半分かかることがある。
    private func isCaretShown(_ caret: CGRect, in textView: UITextView) -> Bool {
        [caret.minX + 0.25, caret.midX, caret.maxX - 0.25].allSatisfy { isShown(CGPoint(x: $0, y: caret.midY), in: textView) }
    }

    /// 入力欄の`point`（入力欄内の座標）が、実物を隠すマスクで隠れていないか。
    private func isShown(_ point: CGPoint, in textView: UITextView) -> Bool {
        guard let mask = textView.layer.mask as? CAShapeLayer, let path = mask.path else { return true }
        return path.contains(CGPoint(x: point.x - mask.frame.minX, y: point.y - mask.frame.minY))
    }

    private func restContents(in view: UIView) -> [ComposeRestContent] {
        (view as? ComposeRestContent).map { [$0] } ?? view.subviews.flatMap(restContents(in:))
    }

    private func textLines(in view: UIView) -> [TextLineView] {
        ((view as? TextLineView).map { [$0] } ?? []) + view.subviews.flatMap(textLines(in:))
    }

    /// ブロックの先頭文字のインク重心。ブロックとコンテナの移動中における、`view`内での表示座標。
    private func glyphInk(of chunk: TextLineView, in view: UIView) throws -> CGPoint {
        let local = try ink(of: chunk, glyphs: firstGlyph(of: chunk), in: chunk)
        guard let layer = chunk.layer.presentation(), let target = view.layer.presentation() else {
            return chunk.convert(local, to: view)
        }
        return layer.convert(local, to: target)
    }

    /// `view`の先頭文字の領域。`view`内の座標。
    private func firstGlyph(of view: TextLineView) -> CGRect {
        let boundaries = view.boundaries
        return CGRect(x: view.baselineOrigin.x, y: view.bounds.minY, width: boundaries.count > 1 ? boundaries[1] : view.bounds.width, height: view.bounds.height)
    }

    /// `view`を画面と同じスケールで描画し、`glyphs`（`view`内の座標）内のインク重心を`target`内の座標で返す。
    private func ink(of view: UIView, glyphs: CGRect, in target: UIView, sourceLocation: SourceLocation = #_sourceLocation) throws -> CGPoint {
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        format.opaque = false
        // ブロックはフェード途中でもモデル層の不透明度（目標値）で描画されないよう、中身を直接描画する。
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            if let line = view as? TextLineView {
                line.drawText(in: context.cgContext)
            } else {
                view.layer.render(in: context.cgContext)
            }
        }
        let cgImage = try #require(image.cgImage, sourceLocation: sourceLocation)
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let scale = format.scale
        let area = glyphs.offsetBy(dx: -view.bounds.minX, dy: -view.bounds.minY)
        var sum = (x: 0.0, y: 0.0, weight: 0.0)
        for y in max(Int(area.minY * scale), 0) ..< min(Int(area.maxY * scale), height) {
            for x in max(Int(area.minX * scale), 0) ..< min(Int(area.maxX * scale), width) {
                let alpha = Double(pixels[(y * width + x) * 4 + 3])
                sum = (sum.x + (Double(x) + 0.5) * alpha, sum.y + (Double(y) + 0.5) * alpha, sum.weight + alpha)
            }
        }
        #expect(sum.weight > 0, "文字のインクが見つかりません", sourceLocation: sourceLocation)
        let point = CGPoint(x: sum.x / max(sum.weight, 1) / scale + view.bounds.minX, y: sum.y / max(sum.weight, 1) / scale + view.bounds.minY)
        return view.convert(point, to: target)
    }

    /// 1ピクセル（1/3pt）より十分小さい誤差のみを許容する。
    private func expectClose(_ actual: CGPoint, _ expected: CGPoint, _ message: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let tolerance: CGFloat = 0.05
        #expect(abs(actual.x - expected.x) <= tolerance && abs(actual.y - expected.y) <= tolerance, "\(message): \(actual) / \(expected)", sourceLocation: sourceLocation)
    }

    /// 先頭文字のフォントと色が一致するか。
    private func expectSameLook(_ actual: NSAttributedString, _ expected: NSAttributedString, sourceLocation: SourceLocation = #_sourceLocation) {
        let font = { (text: NSAttributedString) in text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont }
        let color = { (text: NSAttributedString) in (text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor)?.resolvedColor(with: self.window.traitCollection) }
        #expect(font(actual) == font(expected), "字形が違います: \(String(describing: font(actual))) / \(String(describing: font(expected)))", sourceLocation: sourceLocation)
        #expect(color(actual) == color(expected), "色が違います: \(String(describing: color(actual))) / \(String(describing: color(expected)))", sourceLocation: sourceLocation)
    }

    /// 変形と展開のアニメーション時間をアプリの既定値に戻す。
    private func useDefaultAnimationDurations() {
        tuning.reset(.number(TuningCatalog.composeMorphDuration))
        tuning.reset(.number(TuningCatalog.composeExpandDuration))
    }

    /// ウィンドウ内のアニメーションがすべて終わるまで時計を進める。
    private func waitUntilSettled(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await clock.runUntilIdle(sourceLocation: sourceLocation)
    }

    private func composerBar() throws -> UIView {
        try #require(window.rootViewController?.view.subviews.first { String(describing: type(of: $0)) == "ComposeBarView" })
    }

    private func buttons(in view: UIView) -> [UIButton] {
        (view as? UIButton).map { [$0] } ?? view.subviews.flatMap(buttons(in:))
    }
}

/// 開けるまで投稿の送信を待たせる。
@MainActor
private final class PostGate {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuations.append($0) }
    }

    func open() {
        isOpen = true
        continuations.forEach { $0.resume() }
        continuations = []
    }
}

private extension NSTextLayoutManager {
    /// 入力欄の行の先頭文字の位置（UTF-16）。
    @MainActor
    func textLayoutFragments(in textView: UITextView) -> [Int] {
        guard let content = textContentManager else { return [] }
        var starts: [Int] = []
        enumerateTextLayoutFragments(from: documentRange.location, options: [.ensuresLayout]) { fragment in
            let paragraph = content.offset(from: self.documentRange.location, to: fragment.rangeInElement.location)
            starts += fragment.textLineFragments.map { paragraph + $0.characterRange.location }
            return true
        }
        return starts
    }
}

private extension ComposeMediaService<UIImage> {
    /// 通信せずに、すぐ変換まで済ませる。サムネイルは、左右で色の違う横長の画像にする（切り抜きの位置がずれると分かるように）。
    /// `failing`なら、ファイルの送信に失敗する。
    static func localOnly(kind: MediaAttachment.Kind, failing: Bool = false) -> Self {
        let attachment = { (id: String) in MediaAttachment(id: id, type: kind, url: URL(string: "https://example.social/m"), previewUrl: nil, description: nil) }
        return ComposeMediaService(
            upload: { upload in
                if failing { throw URLError(.notConnectedToInternet) }
                return attachment("m-\(upload.filename)")
            },
            waitUntilProcessed: { id in attachment(id) },
            updateDescription: { id, _ in attachment(id) },
            makeThumbnail: { _ in
                await MainActor.run {
                    UIGraphicsImageRenderer(size: CGSize(width: 120, height: 80)).image { context in
                        UIColor.systemOrange.setFill()
                        context.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
                        UIColor.systemTeal.setFill()
                        context.fill(CGRect(x: 60, y: 0, width: 60, height: 80))
                    }
                }
            },
            unprocessableImageTypes: { [] },
            recordUnprocessableImageType: { _ in },
            preparation: { .keepsOriginal }
        )
    }
}
