import Foundation
import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 投票の表示モードを切り替えるときのアニメーション。仕様はdocs/poll.mdの「動き」にある。
@MainActor
@Suite(.failureState)
struct PollViewTests {
    private static let now = Date(timeIntervalSince1970: 1_000_000)
    private static let barDuration: TimeInterval = 0.5
    private static let modeChangeDuration: TimeInterval = 0.3

    private static func poll(id: String = "p1", votes: [Int] = [3, 1], voted: Bool = false, ownVotes: [Int] = []) -> Poll {
        Poll(
            id: id,
            expiresAt: now.addingTimeInterval(86_400),
            expired: false,
            multiple: false,
            votesCount: votes.reduce(0, +),
            options: votes.enumerated().map { Poll.Option(title: "選択肢\($0.offset)", votesCount: $0.element) },
            voted: voted,
            ownVotes: ownVotes
        )
    }

    private static func content(_ poll: Poll, choices: PollChoices = PollChoices(), modeChangeDuration: TimeInterval = modeChangeDuration) -> PollView.Content {
        let font = UIFont.preferredFont(forTextStyle: .body)
        return PollView.Content(
            pollID: poll.id,
            display: PollDisplay(poll: poll, choices: choices, now: now),
            titles: poll.options.map { NSAttributedString(string: $0.title) },
            titleFont: font,
            footerFont: .preferredFont(forTextStyle: .footnote),
            footerSpacing: 8,
            optionSpacing: 6,
            optionPadding: 8,
            barDuration: barDuration,
            modeChangeDuration: modeChangeDuration
        )
    }

    private static func revealed(_ poll: Poll) -> PollChoices {
        var choices = PollChoices()
        choices.reveal(poll.id)
        return choices
    }

    /// ウィンドウに配置した投票ビュー。ウィンドウのレイヤーの時間を止めて、テスト側から進める。
    private static func pollInWindow(_ content: PollView.Content) throws -> (view: PollView, window: UIWindow, clock: LayerClock) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        let clock = LayerClock(freezing: window.layer)
        let view = PollView(frame: CGRect(x: 20, y: 100, width: 330, height: 300))
        window.addSubview(view)
        window.isHidden = false
        view.apply(content)
        view.layoutIfNeeded()
        CATransaction.flush()
        return (view, window, clock)
    }

    private static func height(of view: PollView) -> CGFloat {
        view.systemLayoutSizeFitting(CGSize(width: 330, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
    }

    /// 幅だけ固定したコンテナに投票ビューをAuto Layout制約で配置する。高さは内容に応じて決まる。
    private static func constrainedPoll(_ content: PollView.Content, width: CGFloat) throws -> (view: PollView, host: UIView, window: UIWindow) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        let host = UIView(frame: CGRect(x: 20, y: 100, width: width, height: 400))
        let view = PollView()
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        window.addSubview(host)
        window.isHidden = false
        view.apply(content)
        host.layoutIfNeeded()
        return (view, host, window)
    }

    /// 一度ボタンしか入らない幅でレイアウトした後に幅が広がっても、「結果を見る」と「投票」が並ぶレイアウトの票数・締め切り表示は1行に収まり、フッター行の高さは「投票」ボタンの高さのままになる。
    @Test func summaryStaysOnOneLineAfterNarrowLayout() throws {
        let content = Self.content(Self.poll())
        let (view, host, window) = try Self.constrainedPoll(content, width: 170)
        defer { window.isHidden = true }

        host.frame.size.width = 330
        host.layoutIfNeeded()

        let summary = try #require(view.summaryPreviewFrame(in: view)?.first)
        let footer = try #require(view.footerPreviewFrame(in: view)?.first)
        #expect(summary.height <= ceil(content.footerFont.lineHeight), "票数と締め切りが1行に収まっていません")
        let textWidth = ceil((content.display.summary as NSString).size(withAttributes: [.font: content.footerFont]).width)
        #expect(abs(summary.width - textWidth) <= 1, "「外観」の「投稿」のプレビュー枠が文字の幅になっていません")
        #expect(abs(footer.height - view.footerButtons.vote.bounds.height) < 0.5, "下の行が「投票」のボタンより高くなりました")
    }

    /// 横に収まらない幅では、ボタンの左側の残り幅いっぱいで折り返し、計測した高さと実際のレイアウト高さを一致させる。
    @Test func summaryWrapsInRemainingWidthWhenNarrow() throws {
        let content = Self.content(Self.poll())
        let width: CGFloat = 190
        let (view, _, window) = try Self.constrainedPoll(content, width: width)
        defer { window.isHidden = true }

        let measured = view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let summary = try #require(view.summaryPreviewFrame(in: view)?.first)
        let footer = try #require(view.footerPreviewFrame(in: view)?.first)
        let oneLine = ceil(content.footerFont.lineHeight)
        #expect(summary.height > oneLine, "この幅では折り返すはずです")
        #expect(summary.height <= oneLine * 3, "1文字ずつ折り返しています")
        #expect(footer.height >= summary.height)
        #expect(abs(view.bounds.height - measured) < 0.5, "測った高さと並べた高さがずれています")
    }

    /// 結果表示に切り替えると、投票全体を一括でクロスフェードせず、要素ごとにアニメーションさせる。切り替え前のボタンは複製を消し終えてから新しいボタンを出し、
    /// 割合は0%から数字を入れ替え、先頭のアイコンは消えるアニメーションの間も隠さない。アニメーション完了後は、ボタンも割合も通常どおり表示される。
    @Test func revealingResultsMovesEachElement() async throws {
        let poll = Self.poll()
        let (view, window, clock) = try Self.pollInWindow(Self.content(poll))
        defer { window.isHidden = true }

        view.apply(Self.content(poll, choices: Self.revealed(poll)))
        view.layoutIfNeeded()

        #expect(view.layer.animation(forKey: "modeChange") == nil, "投票全体を重ねて切り替えました")
        #expect(view.leavingButtonCount == 2, "「結果を見る」と「投票」の複製を残していません")
        #expect(view.footerButtons.secondary.alpha == 0, "新しいボタンを、替える前のボタンと重ねて出しました")
        let first = try #require(view.optionRows.first)
        #expect(first.showsIndicator, "先頭のアイコンを、消えるアニメーションの前に隠しました")
        #expect(first.percentTextView.text == "75%")
        #expect(first.percentTextView.alpha == 0)

        try await clock.runUntilIdle()

        #expect(first.percentTextView.lastTransition == Self.barDuration, "割合の数字を入れ替えていません")
        #expect(view.leavingButtonCount == 0)
        #expect(view.footerButtons.secondary.alpha == 1)
        #expect(first.percentTextView.alpha == 1)
        #expect(first.showsBar)
    }

    /// フェードイン前の透明なボタンも選択できる。結果表示に切り替えた直後に「投票に戻る」を選択しても反応するようにするため。
    @Test func incomingButtonReceivesTouchesWhileTransparent() throws {
        let poll = Self.poll()
        let (view, window, _) = try Self.pollInWindow(Self.content(poll))
        defer { window.isHidden = true }

        view.apply(Self.content(poll, choices: Self.revealed(poll)))
        view.layoutIfNeeded()

        let button = view.footerButtons.secondary
        #expect(button.alpha == 0)
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: view)
        #expect(view.hitTest(center, with: nil) === button, "フェードイン前の「投票に戻る」にタッチイベントを渡していません")
    }

    /// 投票フォームに戻ると、バーを縮小して割合表示を消し終えたあと、先頭のアイコンを表示したままにする。
    @Test func returningToVotingShrinksBarsAndHidesPercent() async throws {
        let poll = Self.poll()
        let (view, window, clock) = try Self.pollInWindow(Self.content(poll, choices: Self.revealed(poll)))
        defer { window.isHidden = true }
        let first = try #require(view.optionRows.first)
        #expect(first.showsBar)

        view.apply(Self.content(poll))
        view.layoutIfNeeded()

        #expect(first.showsBar, "バーを縮小する前に隠しました")
        #expect(!first.percentTextView.isHidden, "割合を消す前に隠しました")
        #expect(view.leavingButtonCount == 1, "「投票に戻る」の複製を残していません")

        try await clock.runUntilIdle()

        #expect(!first.showsBar)
        #expect(first.percentTextView.isHidden)
        #expect(first.showsIndicator)
        #expect(view.leavingButtonCount == 0)
        #expect(view.footerButtons.secondary.alpha == 1)
        #expect(view.footerButtons.vote.alpha == 1)
    }

    /// 結果表示への遷移途中で投票に戻っても、投票モードの状態で完了する。退場中のボタン複製も、消去中の割合表示も残さない。
    @Test func returningWhileRevealingEndsInVotingForm() async throws {
        let poll = Self.poll()
        let (view, window, clock) = try Self.pollInWindow(Self.content(poll))
        defer { window.isHidden = true }

        view.apply(Self.content(poll, choices: Self.revealed(poll)))
        view.layoutIfNeeded()
        try await clock.advance(by: Self.modeChangeDuration / 2)
        view.apply(Self.content(poll))
        view.layoutIfNeeded()
        try await clock.runUntilIdle()

        for option in view.optionRows {
            #expect(!option.showsBar)
            #expect(option.percentTextView.isHidden)
            #expect(option.showsIndicator)
        }
        #expect(view.leavingButtonCount == 0)
        #expect(view.footerButtons.secondary.alpha == 1)
        #expect(view.footerButtons.vote.alpha == 1)
    }

    /// 再利用された行で別の投票に切り替わったときはアニメーションしない。ボタンの複製を作らず、割合もアニメーションなしで表示する。
    @Test func reusedRowForOtherPollDoesNotAnimate() throws {
        let (view, window, _) = try Self.pollInWindow(Self.content(Self.poll(id: "a")))
        defer { window.isHidden = true }

        let other = Self.poll(id: "b", voted: true, ownVotes: [0])
        view.apply(Self.content(other))
        view.layoutIfNeeded()

        #expect(view.leavingButtonCount == 0)
        #expect(view.footerButtons.secondary.alpha == 1)
        let first = try #require(view.optionRows.first)
        #expect(!first.showsIndicator)
        #expect(first.percentTextView.alpha == 1)
        #expect(first.percentTextView.lastTransition == nil)
        #expect(view.summaryTextView.lastTransition == nil)
    }

    /// 同じ投票で投票数が変わったら、フッターの数字をアニメーションで更新する。別の投票に切り替わったときはアニメーションしない。
    @Test func summaryNumbersChangeOnlyForSamePoll() async throws {
        let (view, window, clock) = try Self.pollInWindow(Self.content(Self.poll(votes: [3, 1])))
        defer { window.isHidden = true }

        view.apply(Self.content(Self.poll(votes: [4, 1])))
        view.layoutIfNeeded()
        try await clock.runUntilIdle()
        #expect(view.summaryTextView.text == "5票・残り1日")
        #expect(view.summaryTextView.lastTransition == Self.barDuration)

        view.apply(Self.content(Self.poll(id: "other", votes: [6, 1])))
        #expect(view.summaryTextView.text == "7票・残り1日")
        #expect(view.summaryTextView.lastTransition == nil)
    }

    /// バーが伸びている途中で投票に戻しても、キャンセルされた伸長アニメーションの完了時にバーを隠さず、現在の長さから縮小する。
    @Test func returningWhileBarsGrowShrinksFromCurrentLength() async throws {
        let poll = Self.poll()
        let (view, window, clock) = try Self.pollInWindow(Self.content(poll))
        defer { window.isHidden = true }
        let first = try #require(view.optionRows.first)

        view.apply(Self.content(poll, choices: Self.revealed(poll)))
        view.layoutIfNeeded()
        try await clock.advance(by: Self.barDuration / 3)
        view.apply(Self.content(poll))
        view.layoutIfNeeded()
        try await clock.advance(by: LayerClock.frame * 2)

        #expect(first.showsBar, "縮小する前にバーを隠しました")
        try await clock.runUntilIdle()
        #expect(!first.showsBar)
    }

    /// アニメーション開始前に表示モードを連続で切り替えても、切り替え前のボタンの複製を残さない。
    @Test func consecutiveModeChangesBeforeStartLeaveNoButtonCopies() async throws {
        let poll = Self.poll()
        let (view, window, clock) = try Self.pollInWindow(Self.content(poll))
        defer { window.isHidden = true }

        view.apply(Self.content(poll, choices: Self.revealed(poll)))
        view.apply(Self.content(poll))
        view.layoutIfNeeded()
        try await clock.runUntilIdle()

        #expect(view.leavingButtonCount == 0, "替える前のボタンの複製が残っています")
    }

    /// モード切り替え時間を0にして投票に戻ったときも、消えるアニメーションをかけていた先頭のアイコンを元に戻す。
    @Test func returningWithoutModeChangeMotionRestoresIndicator() async throws {
        let poll = Self.poll()
        let (view, window, clock) = try Self.pollInWindow(Self.content(poll))
        defer { window.isHidden = true }
        let first = try #require(view.optionRows.first)

        view.apply(Self.content(poll, choices: Self.revealed(poll)))
        view.layoutIfNeeded()
        try await clock.runUntilIdle()
        #expect(first.indicatorIsDisappeared)

        view.apply(Self.content(poll, modeChangeDuration: 0))
        view.layoutIfNeeded()
        try await clock.runUntilIdle()
        #expect(first.showsIndicator)
        #expect(!first.indicatorIsDisappeared, "先頭のアイコンが、消えるアニメーション状態のままです")
    }

    /// 選択肢がない投票は、投票の存在と選択肢がない旨をテキストで表示し、「投票」ボタンを出さない。
    @Test func pollWithoutOptionsSaysSo() {
        let view = PollView(frame: CGRect(x: 0, y: 0, width: 330, height: 300))

        view.apply(Self.content(Self.poll(votes: [])))
        #expect(view.emptyMessage == "選択肢がありません")
        #expect(view.footerButtons.vote.isHidden)

        view.apply(Self.content(Self.poll()))
        #expect(view.emptyMessage == nil, "行を再利用して選択肢のある投票に切り替わったのに、テキストが残っています")
    }

    /// 表示モードを切り替えても、投票ビューの高さは変えない。読んでいる位置をずらさないため。
    @Test func modeChangeKeepsHeight() throws {
        let poll = Self.poll()
        let (view, window, _) = try Self.pollInWindow(Self.content(poll))
        defer { window.isHidden = true }
        let voting = Self.height(of: view)

        view.apply(Self.content(poll, choices: Self.revealed(poll)))
        #expect(Self.height(of: view) == voting)
    }
}
