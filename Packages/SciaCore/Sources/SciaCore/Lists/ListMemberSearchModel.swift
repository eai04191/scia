import Foundation
public import Observation
import os

/// リストに足す人を、フォローしている人の中から探す。決まりはdocs/lists.mdの「メンバー」にある。
///
/// 検索欄の文字が変わるたびと、変換を確定したときに`update(_:isComposing:)`を呼び、検索欄の下に`content`を出す。見つかった人の行には`isMember(_:)`と`isChanging(_:)`を示し、選択されたら`toggle(_:)`を呼ぶ。
@MainActor
@Observable
public final class ListMemberSearchModel {
    /// 検索欄の下に出すもの。
    public enum Content: Equatable {
        /// 何も打っていない。探し方の案内を出す。
        case hint
        /// 打ち始めてから最初の応答を待っている。見つからなかったように見せないため、何も並べない。
        case waiting
        /// 見つかった人。打ち直しても、次の応答が届くまでは前の語で見つかった人のまま。
        case found([Account])
        /// `query`では誰も見つからなかった。打ち直しても、次の応答が届くまでは前に探した語のまま。
        case notFound(query: String)
        /// 探せなかった。理由と、`retry()`を呼ぶボタンを出す。打ち直すか`retry()`を呼んでも、次の応答が届くまではこのままなので、`isSearching`の間はボタンの代わりに読み込み中を出す。
        case failed(ErrorPresentation)
    }

    /// 1回に探す人数。
    private static let limit = 20
    private static let searchKey = "search"

    /// 探している語。変換している途中の文字は入らない。
    public private(set) var query = ""
    /// `query`で探した応答を待っているか。
    public private(set) var isSearching = false
    /// 最後に届いた応答から決めた、検索欄の下に出すもの。打ち直しても、次の応答が届くまで残す。検索欄を空にしたらなくす。
    private var answer: Content?

    private let members: AccountListModel
    private let client: MastodonClient
    private let debounce: Duration
    private let clock: any Clock<Duration>
    private let tasks: TaskScope
    private let logger = SciaLog.logger(category: "lists")

    /// - Parameter members: 足す先のリストの、メンバーの画面のモデル（`AccountListKind.listMembers`）。もう入っている人を見分けられるよう、読み終えてから（`isLoaded`）渡す。
    public convenience init(members: AccountListModel, session: AccountSession) {
        self.init(members: members, client: session.client, debounce: TuningCatalog.completionSettings(in: session.tuning).debounce, clock: session.clock, tasks: session.tasks)
    }

    /// - Parameters:
    ///   - debounce: 打つのが止まってから探し始めるまでの待ち。
    ///   - tasks: このモデルが始める処理の、親の所有者。
    init(members: AccountListModel, client: MastodonClient, debounce: Duration, clock: any Clock<Duration>, tasks: TaskScope) {
        self.members = members
        self.client = client
        self.debounce = debounce
        self.clock = clock
        self.tasks = tasks.child()
    }

    public var content: Content {
        query.isEmpty ? .hint : answer ?? .waiting
    }

    // MARK: - 探す

    /// 検索欄の文字が変わったときに呼ぶ。打つのが止まってから探し、前の語の応答は捨てる。
    /// - Parameter isComposing: 日本語などを変換している途中か（iOSでは`UITextInput.markedTextRange`がnilでない）。変換の途中の文字では探さないので、文字が変わらなくても、確定したらfalseでもう一度呼ぶ。
    public func update(_ text: String, isComposing: Bool) {
        guard !isComposing else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query else { return }
        query = text
        guard !text.isEmpty else {
            tasks.cancel(key: Self.searchKey)
            isSearching = false
            answer = nil
            return
        }
        search(after: debounce)
    }

    /// 探せなかった語で、もう一度探す。
    public func retry() {
        guard case .failed = answer, !isSearching else { return }
        search(after: .zero)
    }

    private func search(after delay: Duration) {
        isSearching = true
        tasks.run(key: Self.searchKey, .replacing, .action) { [weak self, client, clock, query] in
            let found: Result<[Account], any Error>
            do {
                try await clock.sleep(for: delay)
                found = .success(try await client.searchFollowedAccounts(query, limit: Self.limit))
            } catch {
                found = .failure(error)
            }
            // 打ち直したあとに届いた応答は、もう今の語のものではない。
            guard let self, !Task.isCancelled else { return }
            isSearching = false
            switch found {
            case .success(let accounts):
                answer = accounts.isEmpty ? .notFound(query: query) : .found(accounts)
            case .failure(let error):
                logger.error("list member search failed: \(SciaLog.describe(error), privacy: .public)")
                answer = .failed(ErrorPresentation(error))
            }
        }
    }

    // MARK: - 足す、外す

    /// リストにもう入っているか。
    public func isMember(_ account: Account) -> Bool {
        members.accountIDs.contains(account.id)
    }

    /// 足すか外すのを送っている途中か。
    public func isChanging(_ account: Account) -> Bool {
        members.changingAccountIDs.contains(account.id)
    }

    /// 入っていなければ足し、入っていれば外す。サーバーが受け付けたら`isMember(_:)`が変わり、受け付けられなければ`AccountListModel.onMemberFailure`に届く。
    public func toggle(_ account: Account) {
        members.changeMember(account, adds: !isMember(account))
    }
}
