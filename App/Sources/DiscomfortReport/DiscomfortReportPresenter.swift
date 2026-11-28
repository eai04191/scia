import SciaCore
import SwiftUI
import UIKit

@MainActor
enum DiscomfortReportPresenter {
    /// 状態ダンプはシートを出す前、違和感を覚えた瞬間の状態を書き出す。
    /// モーダルビューを閉じている途中に開いても、状態は開いた時点で取り、閉じ終えるのを待つのはシートを出すところだけにする。
    /// - Parameter now: レポートを取った日時として残す今の日付。
    static func present(in window: UIWindow, now: Date = AppDependencies.now()) {
        guard let root = window.rootViewController, !(root.frontmostPresented is DiscomfortReportHostingController) else { return }
        let draft = DiscomfortReportDraft(
            capturedAt: now,
            logMarker: RecentLogReader.writeMarker(),
            stateDumps: [StateDump(name: "build", text: BuildInfo.current.text)] + AppDependencies.stateDumps.dumpAll()
        )
        root.withFrontmostPresented { top in
            guard !(top is DiscomfortReportHostingController) else { return }
            top.present(DiscomfortReportHostingController(draft: draft), as: .transient, animated: true)
        }
    }
}

private final class DiscomfortReportHostingController: UIHostingController<DiscomfortReportView> {
    init(draft: DiscomfortReportDraft) {
        super.init(rootView: DiscomfortReportView(draft: draft, store: AppDependencies.discomfortReports))
        isModalInPresentation = true
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
