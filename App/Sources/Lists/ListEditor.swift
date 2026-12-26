import SciaCore
import UIKit

/// リストを作る、名前を変える、消すときに出すアラートと、リストのタイムラインの右上のメニュー。決まりはdocs/lists.mdにある。
/// 名前を入れるのはアラートで、作ったり名前を変えたりできなければ、理由を出してから、入れた名前を残したまま入力に戻す。
@MainActor
final class ListEditor {
    private let lists: AccountLists
    private let tasks: TaskScope
    /// アラートを出す画面。この上にモーダルビューがあれば、いちばん手前のものに出す。
    private weak var presenter: UIViewController?

    init(lists: AccountLists, tasks: TaskScope, presenter: UIViewController) {
        self.lists = lists
        self.tasks = tasks
        self.presenter = presenter
    }

    // MARK: - 作る、名前を変える、消す

    /// 名前を入れるアラートを出して、リストを作る。
    func presentCreate() {
        presentNameInput(title: ListTexts.create, actionTitle: ListTexts.createAction, failureTitle: ListTexts.createFailure(account: nil)) { [lists] title, completion in
            lists.create(title: title, completion: completion)
        }
    }

    /// 「リストに追加」のシートで、名前を入れるアラートを出してリストを作る。作ったリストはシートにも並ぶ。
    /// - Parameters:
    ///   - actor: 「別のアカウントで」から開いたシートの、そのアカウントの`@username`。
    ///   - onCreate: 作れたら呼ぶ。
    func presentCreate(in membership: ListMembershipModel, actor: String?, onCreate: @escaping @MainActor (MastodonList) -> Void) {
        presentNameInput(title: ListTexts.create, actionTitle: ListTexts.createAction, failureTitle: ListTexts.createFailure(account: actor)) { [tasks] title, completion in
            tasks.run(.action) {
                do {
                    onCreate(try await membership.create(title: title))
                    completion(nil)
                } catch is CancellationError {
                    return
                } catch {
                    completion(ErrorPresentation(error))
                }
            }
        }
    }

    private func presentRename(listID: String, currentTitle: String) {
        presentNameInput(title: ListTexts.name, text: currentTitle, actionTitle: ListTexts.saveName, failureTitle: ListTexts.renameFailure) { [lists] title, completion in
            lists.rename(listID, to: title, completion: completion)
        }
    }

    /// 確認してから削除する。
    func confirmDelete(listID: String, title: String) {
        let alert = UIAlertController(Confirmation.deletingList(title: title), preferredStyle: .alert) { [lists] _ in
            lists.delete(listID)
        }
        presenter?.presentOnFrontmost(alert, as: .transient)
    }

    // MARK: - タイムラインの右上のメニュー

    /// リストのタイムラインの右上に置くボタン。リストの設定は開いている間にも変わるので、メニューを開くたびに今の設定を見て中身を決める。
    /// - Parameter openMembers: 「メンバー」で、メンバーの画面を開く。
    func barItem(listID: String, fallbackTitle: String, openMembers: @escaping @MainActor (_ title: String) -> Void) -> UIBarButtonItem {
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { return completion([]) }
            completion(menuElements(listID: listID, fallbackTitle: fallbackTitle, openMembers: openMembers))
        }])
        // 右上に入り切らず「さらに表示」にまとめられたときも、何のボタンか分かるよう名前を付ける。
        return UIBarButtonItem(title: ListTexts.Menu.button, image: UIImage(systemName: "ellipsis"), menu: menu)
    }

    private func menuElements(listID: String, fallbackTitle: String, openMembers: @escaping @MainActor (_ title: String) -> Void) -> [UIMenuElement] {
        let list = lists.list(listID)
        let title = list?.title ?? fallbackTitle
        var main: [UIMenuElement] = [
            UIAction(title: ListTexts.Menu.rename, image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.presentRename(listID: listID, currentTitle: title)
            },
            UIAction(title: ListTexts.Menu.members, image: UIImage(systemName: "person.2")) { _ in
                openMembers(title)
            },
        ]
        // 設定項目はリストを取得できてから出す。取得前の値で選ばせると、送信する値が現在の設定とずれるため。
        if let list {
            main.append(UIMenu(title: ListTexts.Menu.repliesPolicy, subtitle: list.repliesPolicy?.title, image: UIImage(systemName: "arrowshape.turn.up.left"), children: ListRepliesPolicy.allCases.map { policy in
                UIAction(title: policy.title, state: list.repliesPolicy == policy ? .on : .off) { [lists] _ in
                    guard list.repliesPolicy != policy else { return }
                    lists.setRepliesPolicy(policy, of: list)
                }
            }))
            // 返さないサーバー（Mastodon 4.2より前）には、この設定がない。
            if let exclusive = list.exclusive {
                main.append(UIAction(title: ListTexts.Menu.exclusive, image: UIImage(systemName: "house.slash"), state: exclusive ? .on : .off) { [lists] _ in
                    lists.setExclusive(!exclusive, of: list)
                })
            }
        }
        let delete = UIAction(title: ListTexts.Menu.delete, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.confirmDelete(listID: listID, title: title)
        }
        return [UIMenu(options: .displayInline, children: main), UIMenu(options: .displayInline, children: [delete])]
    }

    // MARK: - 名前の入力

    /// 名前を入れるアラート。空では送れない。送れなければ理由のアラートを出し、閉じると入れた名前を残したまま、このアラートに戻す。
    /// - Parameter submit: 入れた名前を送る。送り終えたら、失敗した理由か、できていればnilを`completion`に渡す。
    private func presentNameInput(
        title: String, text: String = "", actionTitle: String, failureTitle: String,
        submit: @escaping @MainActor (_ name: String, _ completion: @escaping @MainActor (ErrorPresentation?) -> Void) -> Void
    ) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        let action = UIAlertAction(title: actionTitle, style: .default) { [weak self, weak alert] _ in
            let entered = alert?.textFields?.first?.text ?? ""
            submit(entered.trimmingCharacters(in: .whitespacesAndNewlines)) { [weak self] reason in
                guard let reason else { return }
                let failure = UIAlertController.failure(title: failureTitle, reason: reason) { [weak self] in
                    self?.presentNameInput(title: title, text: entered, actionTitle: actionTitle, failureTitle: failureTitle, submit: submit)
                }
                self?.presenter?.presentOnFrontmost(failure, as: .transient)
            }
        }
        alert.addTextField { [weak action] field in
            field.text = text
            field.placeholder = ListTexts.name
            field.clearButtonMode = .whileEditing
            field.smartInsertDeleteType = .offOnMac
            field.addAction(UIAction { [weak action, weak field] _ in
                action?.isEnabled = !(field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }, for: .editingChanged)
        }
        action.isEnabled = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        alert.addAction(UIAlertAction(title: ListTexts.cancel, style: .cancel))
        alert.addAction(action)
        alert.preferredAction = action
        presenter?.presentOnFrontmost(alert, as: .transient)
    }
}
