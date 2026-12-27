import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// 確認のアラートは、どう閉じても、答えを必ず1回渡す。答えを待っている側（`ComposeStarter`）が、答えられないまま待ち続けないようにするため。
@MainActor
@Suite(.serialized, .failureState)
struct AskingAlertTests {
    private let window: UIWindow
    private let root = UIViewController()

    init() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.makeKeyAndVisible()
    }

    private static let confirmation = Confirmation<DraftInsertionChoice>(
        title: "投稿欄に下書きがあります", message: nil,
        buttons: [.init("下書きに追加", role: .default, choice: .append), .cancel]
    )

    @Test(arguments: [(UIAlertAction.Style.default, DraftInsertionChoice?.some(.append)), (.cancel, nil)])
    func selectedButtonAnswersOnce(style: UIAlertAction.Style, choice: DraftInsertionChoice?) async throws {
        defer { window.isHidden = true }
        var answers: [DraftInsertionChoice?] = []
        weak var alert: UIAlertController?
        do {
            let asking = UIAlertController.asking(Self.confirmation) { answers.append($0) }
            try await root.presentForTesting(asking)
            try await asking.selectForTesting { $0.style == style }
            alert = asking
        }
        try await waitUntil { alert == nil }
        #expect(answers == [choice])
    }

    /// ほかのアプリからのURLで画面を開くときのように、ボタンを選択せずに閉じられても答える。答えを受けて出した次の確認も、閉じ終えた画面の上に出る。
    @Test func dismissalWithoutSelectionAnswers() async throws {
        defer { window.isHidden = true }
        var answers: [DraftInsertionChoice?] = []
        let next = UIAlertController(title: "次の確認", message: nil, preferredStyle: .alert)
        do {
            let asking = UIAlertController.asking(Self.confirmation) { [root] in
                answers.append($0)
                root.presentOnFrontmost(next, as: .transient, animated: false)
            }
            try await root.presentForTesting(asking)
            #expect(answers.isEmpty)
        }
        root.dismiss(animated: true)

        try await waitUntil { next.presentingViewController != nil && !next.isBeingPresented }
        #expect(answers == [nil])
        #expect(root.presentedViewController === next)
        try await next.dismissForTesting()
    }
}
