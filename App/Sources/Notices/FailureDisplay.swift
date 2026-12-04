import os
@_spi(FailureDisplay) import SciaCore
import SwiftUI
import UIKit

// 失敗理由を表示するコンポーネント。理由（`ErrorPresentation`）の文言はSPIで、このファイルからしか参照できない。
// 理由を表示する箇所はどこでもこのコンポーネントを通るため、ログアウトされたアカウントがあれば常に「ログインし直す」ボタンが付く。
// ほかのファイルでSPIをimportする書き方は、`make lint`の`failure_reason_outside_display`で検出して禁止している。

/// ログアウトされたアカウントでログインし直す。ウィンドウを持つ`SceneDelegate`が実装する。
@MainActor
protocol AccountReauthenticating: AnyObject {
    func reauthenticate(_ account: RequestAccount)
}

/// 「ログインし直す」を選択したコンポーネントが属するウィンドウのシーンに再ログインを依頼する。複数ウィンドウがあっても、操作したウィンドウ上で認可画面を出すため。
@MainActor
private func logIn(_ account: RequestAccount, in scene: UIWindowScene?) {
    guard let reauthenticating = scene?.delegate as? any AccountReauthenticating else {
        failureDisplayLogger.error("log in again ignored without scene")
        return
    }
    reauthenticating.reauthenticate(account)
}

private let failureDisplayLogger = SciaLog.logger(category: "failureDisplay")

/// 失敗理由表示コンポーネントの外から、ログアウトされたアカウントにログインし直す。テキストしか置けないメニューに追加した「ログインし直す」項目から呼ぶ。
enum FailureRecovery {
    /// `view`が属するウィンドウのシーンで、`account`にログインし直す。
    @MainActor
    static func logIn(_ account: RequestAccount, from view: UIView?) {
        Scia.logIn(account, in: view?.window?.windowScene)
    }
}

/// コンポーネントが属するウィンドウのシーンを記録する非表示のビュー。アラートのボタンハンドラーが呼ばれるときにはアラートがすでにウィンドウから外れているため、表示中に記録しておく。
private final class SceneTracker: UIView {
    private(set) weak var scene: UIWindowScene?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let windowScene = window?.windowScene {
            scene = windowScene
        }
    }
}

/// SwiftUIのコンポーネントが属するウィンドウのシーンを`SceneTracker`で記録するためのラッパー。
@MainActor
private final class SceneBox {
    let tracker = SceneTracker()
    var scene: UIWindowScene? { tracker.scene }
}

private struct SceneTrackerView: UIViewRepresentable {
    let box: SceneBox

    func makeUIView(context: Context) -> UIView { box.tracker }
    func updateUIView(_ uiView: UIView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? { .zero }
}

private let logInTitle = NoticeTexts.logIn

extension UIAlertController {
    /// 失敗理由を表示するアラート。理由にログアウトされたアカウントがあれば、「ログインし直す」ボタンを添える。
    /// - Parameters:
    ///   - actions: 理由のほかに選択させる操作（再試行など）。「ログインし直す」の後、閉じるボタンの前に並べる。
    ///   - cancelTitle: 閉じるボタンのタイトル。
    ///   - onClose: どのボタンで閉じた場合も呼ばれるコールバック。
    static func failure(
        title: String,
        reason: ErrorPresentation,
        actions: [UIAlertAction] = [],
        cancelTitle: String = "OK",
        onClose: (@MainActor () -> Void)? = nil
    ) -> UIAlertController {
        let alert = UIAlertController(title: title, message: reason.text, preferredStyle: .alert)
        if let account = reason.loggedOutAccount {
            let tracker = SceneTracker()
            tracker.isHidden = true
            alert.view.addSubview(tracker)
            alert.addAction(UIAlertAction(title: logInTitle, style: .default) { [tracker] _ in
                onClose?()
                logIn(account, in: tracker.scene)
            })
        }
        for action in actions {
            alert.addAction(action)
        }
        alert.addAction(UIAlertAction(title: cancelTitle, style: .cancel) { _ in onClose?() })
        return alert
    }
}

/// UIKitの画面内に表示する失敗理由のビュー。理由のテキストと、ログアウトされたアカウントがあれば「ログインし直す」ボタンを縦に並べる。
final class FailureReasonStackView: UIStackView {
    let label = UILabel()
    private lazy var logInButton: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.title = logInTitle
        return UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            guard let self, let account = loggedOutAccount else { return }
            logIn(account, in: window?.windowScene)
        })
    }()
    private var loggedOutAccount: RequestAccount?

    init() {
        super.init(frame: .zero)
        axis = .vertical
        alignment = .center
        spacing = 4
        label.numberOfLines = 0
        addArrangedSubview(label)
        addArrangedSubview(logInButton)
        logInButton.isHidden = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// `reason`を表示する。`lead`は何に失敗したかを示す一文で、理由の前の行に置く。
    func show(_ reason: ErrorPresentation, lead: String? = nil) {
        label.text = [lead, reason.text].compactMap(\.self).joined(separator: "\n")
        loggedOutAccount = reason.loggedOutAccount
        logInButton.isHidden = reason.loggedOutAccount == nil
    }
}

/// 画面内に表示する失敗理由のビュー（SwiftUI）。理由にログアウトされたアカウントがあれば「ログインし直す」ボタンを添える。
struct FailureReason: View {
    let reason: ErrorPresentation
    @State private var box = SceneBox()
    /// 何に失敗したかを示す一文。理由の前に置く。
    var lead: String?
    /// 補足情報（「HTTP 401」など）も表示するか。スペースの狭い場所では表示しない。
    var includesCode = true

    var body: some View {
        let shown = includesCode ? reason.text : reason.message
        // ウィンドウを記録するビューは理由のテキストに付ける。ボタンに付けると、Formの行幅いっぱいがヒット領域にならなくなるため。
        Text(lead.map { "\($0)\n\(shown)" } ?? shown)
            .background(SceneTrackerView(box: box))
        if let account = reason.loggedOutAccount {
            // 理由のテキストに付けた色（失敗の赤など）を引き継がず、選択可能な行としてアクセントカラーで表示する。
            Button(logInTitle) { logIn(account, in: box.scene) }
                .foregroundStyle(.tint)
        }
    }
}

/// 行全体がボタンになっている箇所（選択すると再読み込みする補完候補の取得失敗など）に置く、失敗理由の行。
/// ログアウトされている場合は、選択時に再読み込みする代わりにそのアカウントでログインし直す。ログインし直さないと再読み込みしても同じ失敗になるため。
struct FailureRowButton<Label: View, Style: ButtonStyle>: View {
    let reason: ErrorPresentation
    let retry: () -> Void
    let style: Style
    /// 理由のテキストと、選択時にログインし直すかどうかのフラグを受け取り、行の内容を構築する。
    @ViewBuilder let label: (_ reason: String, _ logsIn: Bool) -> Label
    @State private var box = SceneBox()

    var body: some View {
        let logsIn = reason.loggedOutAccount != nil
        Button {
            if let account = reason.loggedOutAccount {
                logIn(account, in: box.scene)
            } else {
                retry()
            }
        } label: {
            label(reason.text, logsIn)
        }
        .buttonStyle(style)
        .background(SceneTrackerView(box: box))
        .accessibilityHint(logsIn ? NoticeTexts.logInHint : NoticeTexts.reloadHint)
    }
}

extension View {
    /// 失敗理由を表示するアラート（SwiftUI）。`reason`がnilでなくなったら表示し、閉じたらnilに戻す。ログアウトされたアカウントがあれば「ログインし直す」ボタンを添える。
    func failureAlert(_ title: String, reason: Binding<ErrorPresentation?>) -> some View {
        modifier(FailureAlertModifier(title: title, reason: reason))
    }
}

private struct FailureAlertModifier: ViewModifier {
    let title: String
    @Binding var reason: ErrorPresentation?
    @State private var box = SceneBox()

    func body(content: Content) -> some View {
        content
            .background(SceneTrackerView(box: box))
            .alert(title, isPresented: Binding { reason != nil } set: { if !$0 { reason = nil } }, presenting: reason) { shown in
                if let account = shown.loggedOutAccount {
                    Button(logInTitle) { logIn(account, in: box.scene) }
                }
                Button("OK", role: .cancel) {}
            } message: { shown in
                Text(shown.text)
            }
    }
}

enum FailureText {
    /// ボタンを配置できない箇所（選択すると再読み込みする行の説明など）に出す理由のテキスト。「ログインし直す」ボタンは付かないため、
    /// 401にならない通信か、401になり得るのが現在のアカウントのみで再認証バナーから対処できる箇所に限って使う。
    static func withoutLogIn(_ reason: ErrorPresentation) -> String {
        reason.text
    }
}

extension ErrorPresentation {
    /// 文言の下に補足（ステータスコードなど）を一段小さく薄い色で添える。補足は調査用のため、読まなくても内容が分かるようにする。
    /// 「ログインし直す」ボタンは付かないため、`FailureText.withoutLogIn`と同じくボタンを配置できない箇所だけで使う。
    /// タイムラインの読み込み失敗のように、401時に再試行ボタンがログインし直しに切り替わる箇所（`SessionController.showReauthenticationPrompt`）が該当する。
    /// - Parameter sentence: 理由の文言から表示する文全体を生成するクロージャー。理由を別の文に埋め込む箇所で渡す。
    func attributedText(sentence: (String) -> String = { $0 }, textStyle: UIFont.TextStyle, color: UIColor = .secondaryLabel) -> NSAttributedString {
        let result = NSMutableAttributedString(string: sentence(message), attributes: [
            .font: UIFont.preferredFont(forTextStyle: textStyle),
            .foregroundColor: color,
        ])
        if let code {
            result.append(NSAttributedString(string: "\n" + code, attributes: [
                .font: UIFont.preferredFont(forTextStyle: .caption2),
                .foregroundColor: UIColor.tertiaryLabel,
            ]))
        }
        return result
    }
}
