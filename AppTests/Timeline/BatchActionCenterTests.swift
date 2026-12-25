import Foundation
import SciaCore
import SciaTesting
import Testing
import UIKit
@testable import Scia

/// まとめて共有のダウンロードが終わったときに出すチップと、「最近の失敗」に残すか。決まりはdocs/batch-actions.mdの「共有」にある。
@MainActor
@Suite(.serialized, .failureState, .scratch)
struct BatchActionCenterTests {
    /// ダウンロードの途中でキャッシュを消したら、失敗ではなく共有を中止したことを知らせ、「最近の失敗」に残さない。止めるかの確認を開いていれば閉じる。
    @Test(arguments: [false, true])
    func removingCacheWhileDownloadingIsShownAsStopped(isConfirming: Bool) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let notices = NoticeCenter()
        let chips = NoticeOverlay.install(in: window, center: notices, tuning: TuningStore(defaults: nil))
        let stack = try #require(chips.descendants(of: NoticeStackView.self).first)

        let files = MediaFileCache.temporary()
        let gate = Gate()
        let downloads = MediaDownloads(files: files, stagingDirectory: TestScratch.url("BatchActionCenterTests"), localImageDirectory: nil) { url, folder, _ in
            try await gate.wait()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: url.lastPathComponent)
            try Data("image".utf8).write(to: file)
            return file
        }
        let sessions = TestAccountSessions()
        let session = try sessions.make(transport: ScriptedTransport { _ in (200, Data("{}".utf8)) })
        let operationStatus = OperationStatus()
        let center = BatchActionCenter(
            session: session, interactions: StatusInteractions(session: session), notices: notices, operationStatus: operationStatus, fetch: downloads.fileForSharing, describe: ErrorPresentation.init
        )

        center.share([Self.status])
        try await waitUntil { gate.waiterCount >= 1 }
        if isConfirming {
            try #require(stack.chips.first).sendActions(for: .primaryActionTriggered)
            try await waitUntil { root.presentedViewController?.isBeingPresented == false }
        }
        try await files.removeCachedFiles()
        gate.open()

        try await waitUntil { stack.transientNotice != nil }
        #expect(stack.transientNotice?.id == Notice.shareStopped.id)
        #expect(operationStatus.failures.isEmpty)
        #expect(operationStatus.activities.isEmpty)
        try await waitUntil { root.presentedViewController == nil }
    }

    private static let status = Status(
        id: "1",
        createdAt: Date(timeIntervalSince1970: 0),
        account: Account(id: "2", username: "bob", acct: "bob", displayName: "Bob", avatar: nil),
        content: "<p>本文</p>",
        spoilerText: "",
        url: nil,
        mediaAttachments: [MediaAttachment(id: "3", type: .image, url: URL(string: "https://files.example.social/a.png"), previewUrl: nil)]
    )
}
