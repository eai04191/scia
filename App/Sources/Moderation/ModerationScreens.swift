import os
import SciaCore
import UIKit

/// ブロックしたドメインのリストと、ドメインを入れてブロックするアラート。セッションが1つ持つ。決まりはdocs/moderation-lists.mdにある。
@MainActor
final class ModerationScreens {
    let domainBlocks: DomainBlocksModel
    private let logger = SciaLog.logger(category: "moderation")

    init(session: AccountSession) {
        domainBlocks = DomainBlocksModel(session: session)
    }

    /// ドメインを入れてブロックするアラートを出す。誤って選択して、そのドメインのフォロワーを外さないよう、ユーザーのメニューと同じ説明を添え、赤いボタンで送る。
    /// ブロックできなければ、理由を出してから、入れたドメインを残したまま入力に戻す。
    /// - Parameter text: アラートを出し直すときに残す、前に入れた文字。
    func presentBlockDomain(on presenter: UIViewController, text: String = "") {
        let alert = UIAlertController(title: ModerationTexts.blockDomain, message: ModerationTexts.blockDomainMessage, preferredStyle: .alert)
        let action = UIAlertAction(title: ModerationTexts.block, style: .destructive) { [weak self, weak alert, weak presenter] _ in
            let entered = alert?.textFields?.first?.text ?? ""
            self?.domainBlocks.block(entered) { [weak self, weak presenter] failure in
                guard let failure, let self, let presenter else { return }
                logger.error("domain block failed")
                presenter.presentOnFrontmost(UIAlertController.failure(title: ModerationTexts.blockFailed, reason: failure) { [weak self, weak presenter] in
                    guard let presenter else { return }
                    self?.presentBlockDomain(on: presenter, text: entered)
                }, as: .transient)
            }
        }
        alert.addTextField { [weak action] field in
            field.text = text
            field.placeholder = ModerationTexts.domainPlaceholder
            field.clearButtonMode = .whileEditing
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.smartInsertDeleteType = .offOnMac
            field.addAction(UIAction { [weak action, weak field] _ in
                action?.isEnabled = !DomainInput.normalize(field?.text ?? "").isEmpty
            }, for: .editingChanged)
        }
        action.isEnabled = !DomainInput.normalize(text).isEmpty
        alert.addAction(UIAlertAction(title: SettingsTexts.cancel, style: .cancel))
        alert.addAction(action)
        presenter.presentOnFrontmost(alert, as: .transient)
    }
}

extension UserRelationChange {
    /// 人のリストの行から解除するボタンのアイコン。ユーザーのメニューの同じ操作に揃える。
    var symbolName: String {
        switch self {
        case .unmute: "speaker.wave.2"
        case .unblock: "hand.raised.slash"
        default: "person.badge.minus"
        }
    }
}
