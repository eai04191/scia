import SciaCore
import UIKit

extension UIAlertController {
    /// SciaCoreの確認を、アラートかアクションシートに描く。選択されたボタンが選んだものを`onChoice`に渡す。キャンセルでは呼ばない。
    /// `onClose`は、キャンセルを含めてどのボタンで閉じても、`onChoice`より先に呼ぶ。
    convenience init<Choice>(_ confirmation: Confirmation<Choice>, preferredStyle: Style, onClose: @escaping () -> Void = {}, onChoice: @escaping (Choice) -> Void) {
        self.init(confirmation, preferredStyle: preferredStyle, onSelect: { choice in
            onClose()
            if let choice {
                onChoice(choice)
            }
        })
    }

    /// SciaCoreの確認を、アラートに描く。閉じたら、選択されたボタンが選んだものを`onAnswer`に必ず1回渡す。
    /// キャンセルと、ボタンを選択せずに閉じられたとき（ほかのアプリからのURLで画面を開いたときなど）は、nilを渡す。
    static func asking<Choice>(_ confirmation: Confirmation<Choice>, onAnswer: @escaping (Choice?) -> Void) -> UIAlertController {
        let answer = Answer(onAnswer)
        return UIAlertController(confirmation, preferredStyle: .alert, onSelect: answer.give)
    }

    /// - Parameter onSelect: 選択されたボタンが選んだものを渡す。選ばずに閉じるボタンではnil。
    private convenience init<Choice>(_ confirmation: Confirmation<Choice>, preferredStyle: Style, onSelect: @escaping (Choice?) -> Void) {
        self.init(title: confirmation.title, message: confirmation.message, preferredStyle: preferredStyle)
        for button in confirmation.buttons {
            let style: UIAlertAction.Style = switch button.role {
            case .cancel: .cancel
            case .destructive: .destructive
            case .default: .default
            }
            addAction(UIAlertAction(title: button.title, style: style) { _ in onSelect(button.choice) })
        }
    }

    /// 確認への答えを1回だけ渡す。アラートのボタンだけが持つので、どのボタンも選択されないままアラートが解放されたら、選ばれなかったことを渡す。
    @MainActor
    private final class Answer<Choice> {
        private var onAnswer: ((Choice?) -> Void)?

        init(_ onAnswer: @escaping (Choice?) -> Void) {
            self.onAnswer = onAnswer
        }

        isolated deinit {
            give(nil)
        }

        func give(_ choice: Choice?) {
            let onAnswer = onAnswer
            self.onAnswer = nil
            onAnswer?(choice)
        }
    }
}
