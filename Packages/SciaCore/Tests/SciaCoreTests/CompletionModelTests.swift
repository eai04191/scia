import Foundation
import SciaTesting
import Synchronization
import Testing
@_spi(FailureDisplay) @testable import SciaCore

@Suite(.scratch)
@MainActor
struct CompletionModelTests {
    /// 問い合わせを記録し、語ごとに決めた応答を返す。`held`の語は、`release`するまで応答を返さない（取り消されても返さない）。
    actor Server {
        private(set) var queries: [String] = []
        private(set) var emojiRequests = 0
        var failingQueries: Set<String> = []
        var failsEmojis = false
        var failsOwnTags = false
        private(set) var ownTagRequests = 0
        private(set) var hashtagQueries: [String] = []
        private var held: Set<String> = []
        private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

        func hold(_ query: String) { held.insert(query) }

        /// これから受ける問い合わせは止めない。もう止めている応答は、`release`するまで返さない。
        func stopHolding(_ query: String) { held.remove(query) }

        func release(_ query: String) {
            held.remove(query)
            for continuation in waiting.removeValue(forKey: query) ?? [] {
                continuation.resume()
            }
        }

        func setFailing(_ queries: Set<String>) { failingQueries = queries }
        func setFailsEmojis(_ fails: Bool) { failsEmojis = fails }
        func setFailsOwnTags(_ fails: Bool) { failsOwnTags = fails }
        private var failingHashtags: Set<String> = []
        func setFailingHashtags(_ queries: Set<String>) { failingHashtags = queries }

        private(set) var hashtagLimits: [Int] = []
        private var hashtagResponses: [String: [Hashtag]] = [:]
        func setHashtags(_ tags: [Hashtag], for query: String) { hashtagResponses[query] = tags }

        func hashtags(_ query: String, limit: Int) async throws -> [Hashtag] {
            hashtagQueries.append(query)
            hashtagLimits.append(limit)
            if held.contains(query) {
                await withCheckedContinuation { waiting[query, default: []].append($0) }
            }
            if failingHashtags.contains(query) {
                throw MastodonAPIError.from(statusCode: 502, body: Data())
            }
            return hashtagResponses[query] ?? [Hashtag(name: query), Hashtag(name: "\(query)写真"), Hashtag(name: "\(query)2")]
        }

        func featured() throws -> [FeaturedTag] {
            ownTagRequests += 1
            if failsOwnTags {
                throw URLError(.notConnectedToInternet)
            }
            return [FeaturedTag(id: "1", name: "猫写真", statusesCount: 10), FeaturedTag(id: "2", name: "今日の猫", statusesCount: 300)]
        }

        private(set) var recentTagRequests = 0
        /// `hold`に渡すと、よく使うタグを`release`するまで返さない。
        static let recentTagsKey = "recentTags"
        private var recentTagResponse = [Hashtag(name: "猫"), Hashtag(name: "猫写真"), Hashtag(name: "犬")]
        func setRecentTags(_ tags: [Hashtag]) { recentTagResponse = tags }

        func recent() async -> [Hashtag] {
            recentTagRequests += 1
            // 応答が遅れて届いても、中身は問い合わせを受けたときのもの。
            let response = recentTagResponse
            if held.contains(Self.recentTagsKey) {
                await withCheckedContinuation { waiting[Self.recentTagsKey, default: []].append($0) }
            }
            return response
        }

        private(set) var statusTagRequests = 0
        var failsStatusTags = false
        func setFailsStatusTags(_ fails: Bool) { failsStatusTags = fails }
        /// `hold`に渡すと、最近の投稿のタグを`release`するまで返さない。
        static let statusTagsKey = "statusTags"
        /// 最近の投稿のタグ。ほかのテストの候補を変えないよう、既定では空にする。
        private var statusTagResponse: [Hashtag] = []
        func setStatusTags(_ tags: [Hashtag]) { statusTagResponse = tags }

        func statusTags() async throws -> [Hashtag] {
            statusTagRequests += 1
            if held.contains(Self.statusTagsKey) {
                await withCheckedContinuation { waiting[Self.statusTagsKey, default: []].append($0) }
            }
            if failsStatusTags {
                throw URLError(.notConnectedToInternet)
            }
            return statusTagResponse
        }

        func accounts(_ query: String, limit: Int) async throws -> [Account] {
            queries.append(query)
            if held.contains(query) {
                await withCheckedContinuation { waiting[query, default: []].append($0) }
            }
            if failingQueries.contains(query) {
                throw MastodonAPIError.from(statusCode: 502, body: Data())
            }
            return (1 ... 3).map { Account.stub(id: "\(query)-\($0)", acct: "\(query)\($0)") }
        }

        private(set) var accountRequests: [[String]] = []

        func accounts(_ ids: [String]) -> [Account] {
            accountRequests.append(ids)
            return ids.map { Account(id: $0, username: $0, acct: $0, displayName: "\($0)の表示名", avatar: URL(string: "https://example.social/\($0).png")) }
        }

        func emojis() throws -> [ServerEmoji] {
            emojiRequests += 1
            if failsEmojis {
                throw URLError(.notConnectedToInternet)
            }
            return [
                ServerEmoji.stub("blobcat_heart"),
                ServerEmoji.stub("blobcat"),
                ServerEmoji.stub("hidden_blobcat", visible: false),
                ServerEmoji.stub("ablob"),
                ServerEmoji.stub("taiyaki"),
            ]
        }
    }

    private let server = Server()

    /// プロフィールに載せているタグを変えられるサーバー。
    private final class FeaturedServer: Sendable {
        struct Tag {
            let id: String
            let name: String
            var statusesCount = 1
        }

        private let state: Mutex<(tags: [Tag], isDown: Bool, reads: Int)>

        init(_ tags: [Tag]) {
            state = Mutex((tags, false, 0))
        }

        var reads: Int { state.withLock { $0.reads } }
        func setDown(_ isDown: Bool) { state.withLock { $0.isDown = isDown } }
        func setTags(_ tags: [Tag]) { state.withLock { $0.tags = tags } }

        @MainActor
        func session() -> AccountSession {
            .testing(transport: RoutedTransport { [self] request in
                state.withLock { state in
                    let path = request.url?.path() ?? ""
                    if request.httpMethod == "DELETE" {
                        state.tags.removeAll { path.hasSuffix("/\($0.id)") }
                        return (200, Data("{}".utf8))
                    }
                    state.reads += 1
                    let rows = state.tags.map { #"{"id":"\#($0.id)","name":"\#($0.name)","statuses_count":\#($0.statusesCount)}"# }
                    return state.isDown ? (500, Data()) : (200, Data("[\(rows.joined(separator: ","))]".utf8))
                }
            })
        }
    }

    /// 待ち時間を検証しないテストでは、入力の停止を待たずに問い合わせる。続けて入力した語は、問い合わせる前にキャンセルされるので、最後の語だけを問い合わせる。
    private func makeCompletion(
        limit: Int = 5,
        minimumSearch: Int = 1,
        recentMentions: RecentMentions? = nil,
        hashtags: AccountHashtags? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in try Task.checkCancellation() }
    ) -> CompletionModel {
        let server = server
        let sources = CompletionModel.Sources(
            searchAccounts: { try await server.accounts($0, limit: $1) },
            searchHashtags: { try await server.hashtags($0, limit: $1) },
            customEmojis: { try await server.emojis() },
            featuredTags: { try await server.featured() },
            recentTags: { await server.recent() },
            statusTags: { try await server.statusTags() },
            accounts: { await server.accounts($0) }
        )
        return CompletionModel(
            sources: hashtags.map(sources.sharingFeaturedTags(with:)) ?? sources,
            settings: CompletionModel.Settings(debounce: .milliseconds(30), limit: limit, minimumSearchQueryLength: minimumSearch),
            recentMentions: recentMentions,
            sleep: sleep
        )
    }

    private func mention(_ query: String, at start: Int = 0) -> CompletionToken {
        CompletionToken(kind: .mention, range: start ..< start + 1 + query.utf16.count, query: query, needsLeadingSpace: false)
    }

    private func emoji(_ query: String) -> CompletionToken {
        CompletionToken(kind: .emoji, range: 0 ..< 1 + query.utf16.count, query: query, needsLeadingSpace: false)
    }

    private func accts(_ content: CompletionModel.Content?) -> [String] {
        guard case .candidates(let candidates) = content else { return [] }
        return candidates.map(\.completion)
    }

    /// 連続して入力している間は問い合わせず、入力が止まってから最後の語だけを問い合わせる。
    @Test func debouncesWhileTyping() async throws {
        let clock = TestClock()
        let completion = makeCompletion(sleep: clock.sleep)
        for query in ["b", "bo", "bob"] {
            completion.textDidChange(mention(query))
            try await waitUntil { clock.sleeperCount(remaining: .milliseconds(30)) >= 1 }
        }
        #expect(completion.content == .loading)
        clock.advance(by: .milliseconds(29))
        #expect(clock.sleeperCount == 1)
        #expect(await server.queries.isEmpty)
        clock.advance(by: .milliseconds(1))
        try await waitUntil { !completion.isLoading }
        #expect(await server.queries == ["bob"])
        #expect(accts(completion.content) == ["@bob1", "@bob2", "@bob3"])
    }

    /// 語が変わる前に始まった問い合わせの応答は、遅れて届いても反映しない。
    @Test func discardsStaleResponse() async throws {
        let completion = makeCompletion()
        await server.hold("bo")
        completion.textDidChange(mention("bo"))
        try await waitUntil { await server.queries == ["bo"] }
        completion.textDidChange(mention("bob"))
        try await waitUntil { !completion.isLoading }
        await server.release("bo")
        try await waitUntil { completion.finishedSearchCount == 2 }
        #expect(accts(completion.content) == ["@bob1", "@bob2", "@bob3"])
    }

    /// 前の語の候補は、新しい語の応答が届くまで出したままにする。種類が変われば消す。
    @Test func keepsPreviousCandidatesWhileLoading() async throws {
        let completion = makeCompletion()
        completion.textDidChange(mention("bo"))
        try await waitUntil { !completion.isLoading }
        completion.textDidChange(mention("bob"))
        #expect(completion.isLoading)
        #expect(accts(completion.content) == ["@bo1", "@bo2", "@bo3"])
        completion.textDidChange(CompletionToken(kind: .hashtag, range: 0 ..< 3, query: "ca", needsLeadingSpace: false))
        #expect(completion.content == .loading)
    }

    /// 一度検索した語はキャッシュしておき、消して入力し直したときは問い合わせない。
    @Test func cachesResults() async throws {
        let completion = makeCompletion()
        completion.textDidChange(mention("bob"))
        try await waitUntil { !completion.isLoading }
        completion.textDidChange(mention("bo"))
        try await waitUntil { !completion.isLoading }
        completion.textDidChange(mention("Bob"))
        #expect(!completion.isLoading)
        #expect(accts(completion.content) == ["@bob1", "@bob2", "@bob3"])
        #expect(await server.queries == ["bob", "bo"])
    }

    /// エラーは候補欄に表示し、再試行で再び問い合わせる。
    @Test func showsFailureAndRetries() async throws {
        let completion = makeCompletion()
        await server.setFailing(["bob"])
        completion.textDidChange(mention("bob"))
        try await waitUntil { !completion.isLoading }
        guard case .failed = completion.content else {
            Issue.record("失敗を出していません: \(String(describing: completion.content))")
            return
        }
        await server.setFailing([])
        completion.retry()
        #expect(completion.content == .loading)
        try await waitUntil { !completion.isLoading }
        #expect(accts(completion.content).count == 3)
        #expect(await server.queries == ["bob", "bob"])
    }

    /// 絵文字はリストを一度だけ取得し、ローカルで絞り込む。ピッカーに出さない絵文字は除く。
    @Test func filtersEmojisLocally() async throws {
        let completion = makeCompletion()
        completion.prefetch()
        try await waitUntil { completion.emojis != nil }
        #expect(await server.emojiRequests == 1)
        completion.textDidChange(emoji("blob"))
        #expect(accts(completion.content) == [":blobcat:", ":blobcat_heart:", ":ablob:"])
        completion.textDidChange(emoji("taiy"))
        #expect(accts(completion.content) == [":taiyaki:"])
        // 0文字なら、短い順に並べる。
        completion.textDidChange(emoji(""))
        #expect(accts(completion.content) == [":ablob:", ":blobcat:", ":taiyaki:", ":blobcat_heart:"])
        completion.textDidChange(emoji("zz"))
        #expect(completion.content == .empty)
        #expect(await server.emojiRequests == 1)
    }

    /// 絵文字のリストを読み込む前に入力したら、読み込み完了後に表示する。読み込めなければ失敗を表示し、再試行で再読み込みする。
    @Test func loadsEmojisOnDemandAndRetries() async throws {
        let completion = makeCompletion()
        await server.setFailsEmojis(true)
        completion.textDidChange(emoji("blob"))
        #expect(completion.content == .loading)
        try await waitUntil { !completion.isLoading }
        guard case .failed = completion.content else {
            Issue.record("失敗を出していません")
            return
        }
        await server.setFailsEmojis(false)
        completion.retry()
        try await waitUntil { !completion.isLoading }
        #expect(accts(completion.content).first == ":blobcat:")
    }

    /// 別の画面が今回の起動で読み終えた絵文字のリストを残していれば、初期化時から保持し、再読み込みしない。ピッカーに出さない絵文字は除く。
    /// 絵文字のパレットを開いたときに、読み込み中の表示を挟まずに並べるため。
    @Test func startsWithEmojisLoadedElsewhere() async throws {
        let server = server
        let cache = CustomEmojiCaches(directory: TestScratch.url("CompletionModelTests-loaded-elsewhere"), clock: TestClock()).cache(for: URL(string: "https://example.social")!)
        cache.remember(try await server.emojis(), loadStartedAt: cache.generation)
        let completion = CompletionModel(
            sources: CompletionModel.Sources(searchAccounts: { _, _ in [] }, searchHashtags: { _, _ in [] }, customEmojis: { try await server.emojis() })
                .remembering(customEmojisIn: cache),
            settings: CompletionModel.Settings(debounce: .milliseconds(30), limit: 5)
        )
        #expect(completion.emojis?.map(\.shortcode) == ["blobcat_heart", "blobcat", "ablob", "taiyaki"])
        completion.loadEmojisIfNeeded()
        completion.prefetch()
        completion.textDidChange(emoji("blob"))
        #expect(accts(completion.content) == [":blobcat:", ":blobcat_heart:", ":ablob:"])
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.emojiRequests == 1)
    }

    /// 取得元にキャッシュさせると、読み込めた絵文字のリストをキャッシュし、次の画面の補完に渡せる。読み込めなかったときは、前回読み込めたリストを残す。
    @Test func remembersLoadedEmojisInCache() async throws {
        let server = server
        let cache = CustomEmojiCaches(directory: TestScratch.url("CompletionModelTests-emojis"), clock: TestClock()).cache(for: URL(string: "https://example.social")!)
        let sources = CompletionModel.Sources(searchAccounts: { _, _ in [] }, searchHashtags: { _, _ in [] }, customEmojis: { try await server.emojis() })
            .remembering(customEmojisIn: cache)
        #expect(cache.emojis == nil)
        let completion = CompletionModel(sources: sources, settings: CompletionModel.Settings(debounce: .milliseconds(30), limit: 5))
        completion.loadEmojisIfNeeded()
        try await waitUntil { cache.emojis != nil }
        #expect(cache.emojis?.count == 5)
        await server.setFailsEmojis(true)
        await #expect(throws: URLError.self) { try await sources.customEmojis() }
        #expect(cache.emojis?.count == 5)
    }

    private let standardGroups = [StandardEmojiGroup(key: .animalsAndNature, emojis: [
        StandardEmoji(emoji: "🐱", name: "ネコの顔", englishName: "cat face", keywords: ["ネコ"], shortcodes: ["cat"], version: "0.6"),
        StandardEmoji(emoji: "😺", name: "笑うネコ", englishName: "grinning cat", keywords: ["blob"], version: "0.6"),
        StandardEmoji(emoji: "👍", name: "サムズアップ", englishName: "thumbs up", keywords: ["いいね"], shortcodes: ["+1", "thumbsup"], version: "0.6"),
    ])]

    private func emoji(_ query: String, mayBeProse: Bool) -> CompletionToken {
        CompletionToken(kind: .emoji, range: 0 ..< 1 + query.utf16.count, query: query, needsLeadingSpace: false, mayBeProse: mayBeProse)
    }

    /// Unicodeの絵文字は、名前と一致するものだけを語で始まるカスタム絵文字より上に、ほかは語で始まるカスタム絵文字と語を含むカスタム絵文字の間に混ぜる。
    @Test func mixesStandardEmojis() async throws {
        let completion = makeCompletion(limit: 10, minimumSearch: 9)
        completion.standardEmojiGroups = { [standardGroups] in standardGroups }
        completion.prefetch()
        try await waitUntil { completion.emojis != nil }
        completion.textDidChange(emoji("cat"))
        #expect(accts(completion.content) == ["🐱", "😺", ":blobcat:", ":blobcat_heart:"])
        completion.textDidChange(emoji("blob"))
        #expect(accts(completion.content) == [":blobcat:", ":blobcat_heart:", "😺", ":ablob:"])
        completion.textDidChange(emoji("+1"))
        #expect(accts(completion.content) == ["👍"])
    }

    /// カスタム絵文字のリストを読み込んでいる間も、読み込めなかったときも、Unicodeの絵文字は表示する。
    @Test func showsStandardEmojisWithoutCustomEmojis() async throws {
        let completion = makeCompletion()
        completion.standardEmojiGroups = { [standardGroups] in standardGroups }
        await server.setFailsEmojis(true)
        completion.textDidChange(emoji("thumbs"))
        #expect(accts(completion.content) == ["👍"])
        try await waitUntil { !completion.isLoading }
        guard case .candidatesWithFailure(let candidates, _) = completion.content else {
            Issue.record("Unicodeの絵文字と失敗を出していません")
            return
        }
        #expect(candidates.map(\.completion) == ["👍"])
    }

    /// 日本語の文中の`：`かもしれない語は、一致するものがなければ「一致なし」も読み込み中も失敗も表示しない。一致すれば表示する。
    @Test func hidesUnmatchedProse() async throws {
        let completion = makeCompletion()
        completion.standardEmojiGroups = { [standardGroups] in standardGroups }
        await server.setFailsEmojis(true)
        completion.textDidChange(emoji("東京", mayBeProse: true))
        #expect(completion.content == nil)
        try await waitUntil { !completion.isLoading }
        #expect(completion.content == nil)
        completion.textDidChange(emoji("いいね", mayBeProse: true))
        try await waitUntil { !completion.isLoading }
        guard case .candidatesWithFailure(let candidates, _) = completion.content else {
            Issue.record("合う絵文字を出していません")
            return
        }
        #expect(candidates.map(\.completion) == ["👍"])
    }

    /// 日本語の文中の`：`かもしれない語になる位置へカーソルだけを動かしたら閉じる。表示したままの候補を、改行のつもりのReturnで確定しないため。
    @Test func closesWhenCursorMovesIntoProse() throws {
        let completion = makeCompletion()
        completion.standardEmojiGroups = { [standardGroups] in standardGroups }
        let text = ":catです"
        let typed = try #require(CompletionTokenizer.token(in: text, selection: 4 ..< 4))
        completion.textDidChange(typed)
        #expect(accts(completion.content).first == "🐱")
        let moved = try #require(CompletionTokenizer.token(in: text, selection: 6 ..< 6))
        #expect(moved.mayBeProse)
        completion.selectionDidChange(moved)
        #expect(completion.content == nil)
        #expect(completion.selectedCandidate == nil)
    }

    /// Unicodeの絵文字は、サーバーが読むための空白を足さずに、語と置き換える。カスタム絵文字は空白を足す。
    @Test func insertsStandardEmojiWithoutSpaces() throws {
        let thumbsUp = try #require(standardGroups.first?.emojis.last)
        let token = CompletionToken(kind: .emoji, range: 3 ..< 6, query: "いいね", needsLeadingSpace: true, mayBeProse: true)
        #expect(CompletionCandidate.standardEmoji(thumbsUp).insertion(replacing: token, in: "最高!:いいね") == CompletionInsertion(range: 3 ..< 6, text: "👍", cursor: 5))
        let custom = CompletionCandidate.emoji(ServerEmoji.stub("blobcat"))
        #expect(custom.insertion(replacing: token, in: "最高!:いいね") == CompletionInsertion(range: 3 ..< 6, text: " :blobcat: ", cursor: 14))
    }

    /// Escで閉じたら、語の位置がずれても表示しない。語が変われば再表示する。
    @Test func dismissHidesUntilQueryChanges() async throws {
        let completion = makeCompletion()
        completion.textDidChange(mention("bob"))
        completion.dismiss()
        #expect(completion.content == nil)
        completion.textDidChange(mention("bob", at: 4))
        #expect(completion.content == nil)
        completion.textDidChange(mention("bobb", at: 4))
        #expect(completion.content != nil)
    }

    /// カーソルが語の外へ出たら閉じる。同じ語の中で動いても閉じない。
    @Test func selectionOutsideTokenCloses() {
        let completion = makeCompletion()
        completion.textDidChange(mention("bob"))
        completion.selectionDidChange(mention("bob"))
        #expect(completion.content != nil)
        completion.selectionDidChange(nil)
        #expect(completion.content == nil)
        #expect(completion.token == nil)
    }

    /// UIKitは入力した文字を挿入すると、本文変更のコールバックより先にカーソル移動のコールバックを送る。その順序でも新しい語を問い合わせる。
    @Test func selectionBeforeTextChangeStillLoads() async throws {
        let completion = makeCompletion()
        completion.textDidChange(mention("bo"))
        completion.selectionDidChange(mention("bob"))
        completion.textDidChange(mention("bob"))
        try await waitUntil { !completion.isLoading }
        #expect(await server.queries == ["bob"])
    }

    /// ↑↓で選択中の候補を移動し、端で止める。語が変われば先頭に戻す。
    @Test func movesSelection() async throws {
        let completion = makeCompletion()
        completion.textDidChange(mention("bob"))
        try await waitUntil { !completion.isLoading }
        completion.moveSelection(by: -1)
        #expect(completion.selectedIndex == 0)
        completion.moveSelection(by: 1)
        completion.moveSelection(by: 5)
        #expect(completion.selectedIndex == 2)
        #expect(completion.selectedCandidate?.completion == "@bob3")
        completion.textDidChange(mention("bo"))
        #expect(completion.selectedIndex == 0)
    }

    /// 止められている間は、補完では自動で再読み込みしないので、選択すれば読み込めると伝える。
    @Test func pausedMessageSaysTapToRetry() {
        let message = CompletionModel.failure(for: AutomaticRequestsPaused(until: Date(timeIntervalSince1970: 1_800_000_000))).text
        #expect(message.contains(deviceWording("タップして再読み込みできます")))
        #expect(!message.contains("自動で"))
    }

    /// 送ったアカウントがログアウトされていたら、その理由のまま、ログインし直すアカウントを持つ。
    @Test func failureKeepsLoggedOutAccount() {
        let sender = RequestAccount(id: "https://fedibird.com#9004", handle: "@Eai@fedibird.com")

        #expect(CompletionModel.failure(for: MastodonAPIError(statusCode: 401, message: "", account: sender)).loggedOutAccount == sender)
    }

    private func hashtag(_ query: String) -> CompletionToken {
        CompletionToken(kind: .hashtag, range: 0 ..< 1 + query.utf16.count, query: query, needsLeadingSpace: false)
    }

    /// 自分のタグは、先頭一致を部分一致より先に、同じ一致の中ではプロフィールのタグ（投稿の多い順）を最近使ったタグより先に並べる。
    @Test func ordersOwnHashtags() {
        let tags = OwnHashtag.list(
            featured: [FeaturedTag(id: "3", name: "猫写真", statusesCount: 10), FeaturedTag(id: "4", name: "今日の猫", statusesCount: 300), FeaturedTag(id: "5", name: "猫鍋", statusesCount: 50)],
            recent: [Hashtag(name: "猫"), Hashtag(name: "猫写真"), Hashtag(name: "犬")]
        )
        #expect(OwnHashtag.matching("猫", in: tags).map(\.name) == ["猫鍋", "猫写真", "猫", "今日の猫"])
        #expect(OwnHashtag.matching("猫写真", in: tags).map(\.source) == [.featured(statusesCount: 10)])
        #expect(OwnHashtag.matching("NEKO", in: [OwnHashtag(name: "neko", source: .recent)]).count == 1)
    }

    /// 一致する自分のタグは検索を待たずに表示し、届いた検索結果を重複を除いてその後ろに続ける。
    @Test func showsOwnHashtagsFirst() async throws {
        let completion = makeCompletion()
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.ownTagRequests == 1)
        completion.textDidChange(hashtag("猫"))
        #expect(completion.isLoading)
        #expect(accts(completion.content) == ["#猫写真", "#猫", "#今日の猫"])
        try await waitUntil { !completion.isLoading }
        #expect(accts(completion.content) == ["#猫写真", "#猫", "#今日の猫", "#猫2"])
        guard case .candidates(let candidates) = completion.content, case .ownHashtag(let first) = candidates[0] else {
            Issue.record("自分のタグが先頭にありません")
            return
        }
        #expect(first.source == .featured(statusesCount: 10))
    }

    /// 検索結果が届いたあとに自分のタグを読み込めたら、統合し直す。
    @Test func mergesOwnHashtagsLoadedLater() async throws {
        let completion = makeCompletion()
        completion.textDidChange(hashtag("犬"))
        try await waitUntil { !completion.isLoading }
        #expect(accts(completion.content) == ["#犬", "#犬写真", "#犬2"])
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.ownTagRequests == 1)
        guard case .candidates(let candidates) = completion.content, case .ownHashtag = candidates[0] else {
            Issue.record("自分のタグを混ぜ直していません")
            return
        }
        #expect(accts(completion.content) == ["#犬", "#犬写真", "#犬2"])
    }

    /// 自分のタグを読み込めなくてもエラーを出さず、検索結果だけを表示する。次に書き始めたときに再読み込みする。
    @Test func ownHashtagFailureIsSilent() async throws {
        let completion = makeCompletion()
        await server.setFailsOwnTags(true)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.ownTagRequests == 1)
        completion.textDidChange(hashtag("猫"))
        try await waitUntil { !completion.isLoading }
        #expect(accts(completion.content) == ["#猫", "#猫写真", "#猫2"])
        await server.setFailsOwnTags(false)
        completion.prefetch()
        try await waitUntil { await server.ownTagRequests == 2 }
    }

    /// 出している候補のうち、プロフィールに載せているタグ。
    private func featuredNames(_ completion: CompletionModel) -> [String] {
        guard case .candidates(let candidates) = completion.content else { return [] }
        return candidates.compactMap {
            if case .ownHashtag(let tag) = $0, case .featured = tag.source { tag.name } else { nil }
        }
    }

    private static let catPhotos = FeaturedServer.Tag(id: "1", name: "猫写真")
    private static let todaysCat = FeaturedServer.Tag(id: "2", name: "今日の猫")

    /// 書いている途中にプロフィールに載せるタグを変えたら、変えたものだけが候補から替わり、変えていないものは、再読み込みを待つ間も候補に残る。
    /// サーバーはよく使うタグからプロフィールのタグを除いて返すので、よく使うタグは次に書き始めたときに再読み込みする。最近の投稿のタグと、投稿で使ったタグは変わらない。
    @Test(.requestPurpose(.action)) func keepsOwnTagsWhileFeaturedTagsChange() async throws {
        await server.setStatusTags([Hashtag(name: "猫鍋")])
        let session = FeaturedServer([Self.catPhotos, Self.todaysCat]).session()
        defer { session.close() }
        let completion = makeCompletion(limit: 10, minimumSearch: 9, hashtags: session.hashtags)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        completion.didUse([Tag(name: "猫缶", url: nil)])
        completion.textDidChange(hashtag("猫"))
        #expect(accts(completion.content) == ["#猫写真", "#猫缶", "#猫鍋", "#猫", "#今日の猫"])

        #expect(try await session.hashtags.send(.unfeature, to: "今日の猫"))
        #expect(featuredNames(completion).contains("猫写真"))
        try await waitUntil { featuredNames(completion) == ["猫写真"] }
        #expect(accts(completion.content) == ["#猫写真", "#猫缶", "#猫鍋", "#猫"])
        #expect(await server.recentTagRequests == 1)

        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.recentTagRequests == 2)
        #expect(await server.statusTagRequests == 1)
        completion.prefetch()
        #expect(!completion.isLoadingOwnTags)
    }

    /// 最近の投稿のタグがまだ届いていなくても、プロフィールに載せるタグを外したら、次に書き始めたときに、よく使うタグをすぐ再読み込みする。
    /// 外したタグは、よく使うタグにしか出てこないため。最近の投稿のタグは、読んでいるものを待ち、もう一度は読まない。
    @Test(.requestPurpose(.action)) func reloadsRecentTagsWhileStatusTagsAreLoading() async throws {
        await server.hold(Server.statusTagsKey)
        let session = FeaturedServer([Self.catPhotos, Self.todaysCat]).session()
        defer { session.close() }
        let completion = makeCompletion(limit: 10, minimumSearch: 9, hashtags: session.hashtags)
        completion.prefetch()
        completion.textDidChange(hashtag("猫"))
        try await waitUntil { accts(completion.content) == ["#猫写真", "#猫", "#今日の猫"] }

        #expect(try await session.hashtags.send(.unfeature, to: "今日の猫"))
        try await waitUntil { accts(completion.content) == ["#猫写真", "#猫"] }
        await server.setRecentTags([Hashtag(name: "猫"), Hashtag(name: "今日の猫")])
        completion.prefetch()
        try await waitUntil { accts(completion.content) == ["#猫写真", "#猫", "#今日の猫"] }
        #expect(await server.recentTagRequests == 2)

        await server.release(Server.statusTagsKey)
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.statusTagRequests == 1)
    }

    /// よく使うタグを読んでいる間に、プロフィールに載せるタグを外したら、次に書き始めたときに再読み込みし、先に始めた読み込みの応答が遅れて届いても使わない。
    @Test(.requestPurpose(.action)) func ignoresRecentTagsRequestedBeforeChange() async throws {
        await server.hold(Server.recentTagsKey)
        let session = FeaturedServer([Self.catPhotos, Self.todaysCat]).session()
        defer { session.close() }
        let completion = makeCompletion(limit: 10, minimumSearch: 9, hashtags: session.hashtags)
        completion.prefetch()
        completion.textDidChange(hashtag("猫"))
        try await waitUntil { accts(completion.content) == ["#猫写真", "#今日の猫"] }

        #expect(try await session.hashtags.send(.unfeature, to: "今日の猫"))
        try await waitUntil { accts(completion.content) == ["#猫写真"] }
        await server.setRecentTags([Hashtag(name: "猫"), Hashtag(name: "今日の猫")])
        await server.stopHolding(Server.recentTagsKey)
        completion.prefetch()
        try await waitUntil { accts(completion.content) == ["#猫写真", "#猫", "#今日の猫"] }

        await server.release(Server.recentTagsKey)
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(accts(completion.content) == ["#猫写真", "#猫", "#今日の猫"])
        #expect(await server.recentTagRequests == 2)
    }

    /// 別の端末で変えたことが、ハッシュタグのメニューを開いたときの再読み込みで分かったら、候補も変える。投稿の数だけが変わったのなら、よく使うタグは再読み込みしない。
    @Test(.requestPurpose(.action), arguments: [true, false])
    func followsFeaturedTagsReadByMenu(isRemoved: Bool) async throws {
        let featured = FeaturedServer([Self.catPhotos, Self.todaysCat])
        let session = featured.session()
        defer { session.close() }
        let completion = makeCompletion(limit: 10, minimumSearch: 9, hashtags: session.hashtags)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        completion.textDidChange(hashtag("猫"))
        #expect(featuredNames(completion) == ["猫写真", "今日の猫"])

        featured.setTags(isRemoved ? [Self.todaysCat] : [Self.catPhotos, FeaturedServer.Tag(id: "2", name: "今日の猫", statusesCount: 5)])
        session.hashtags.menuActions { _, _ in }.feature?.refresh()
        try await waitUntil {
            guard case .candidates(let candidates) = completion.content else { return false }
            return candidates.contains(.ownHashtag(OwnHashtag(name: "今日の猫", source: .featured(statusesCount: isRemoved ? 1 : 5)))) && featuredNames(completion).contains("猫写真") == !isRemoved
        }

        completion.prefetch()
        #expect(completion.isLoadingOwnTags == isRemoved)
    }

    /// 変えたあとの再読み込みに失敗したら、持っているタグを出したままにし、次に書き始めたときに再読み込みする。
    @Test(.requestPurpose(.action)) func reloadsFeaturedTagsOnNextWritingAfterFailure() async throws {
        let featured = FeaturedServer([Self.catPhotos, Self.todaysCat])
        let session = featured.session()
        defer { session.close() }
        let completion = makeCompletion(limit: 10, minimumSearch: 9, hashtags: session.hashtags)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        completion.textDidChange(hashtag("猫"))
        featured.setTags([Self.catPhotos])
        featured.setDown(true)
        let reads = featured.reads
        session.hashtags.featuredDidChange()
        try await waitUntil { featured.reads > reads }

        featured.setDown(false)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }

        #expect(featuredNames(completion) == ["猫写真"])
    }

    /// ほかのアカウントとして書いている間は、そのアカウントのタグを出しているので、前のアカウントのタグが変わっても替えない。そのアカウントのタグが変われば替える。
    @Test(.requestPurpose(.action)) func followsOnlyWritingAccount() async throws {
        let window = FeaturedServer([Self.catPhotos, Self.todaysCat])
        let windowSession = window.session()
        let otherSession = FeaturedServer([FeaturedServer.Tag(id: "1", name: "猫の手"), FeaturedServer.Tag(id: "2", name: "猫の目")]).session()
        defer { windowSession.close(); otherSession.close() }
        let completion = makeCompletion(limit: 10, minimumSearch: 9, hashtags: windowSession.hashtags)
        completion.switchSources(CompletionModel.Sources.unavailable.sharingFeaturedTags(with: otherSession.hashtags), recentMentions: nil)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        completion.textDidChange(hashtag("猫"))
        #expect(featuredNames(completion) == ["猫の手", "猫の目"])

        #expect(try await windowSession.hashtags.send(.unfeature, to: "猫写真"))
        try await waitUntil { windowSession.hashtags.menuActions { _, _ in }.feature?.known("猫写真") == false }
        #expect(featuredNames(completion) == ["猫の手", "猫の目"])

        #expect(try await otherSession.hashtags.send(.unfeature, to: "猫の手"))
        try await waitUntil { featuredNames(completion) == ["猫の目"] }
    }

    /// 非表示にする候補は、表示対象からも、Tab・Returnで確定する候補からも除く。
    @Test func hiddenCandidatesAreNotShownOrSelected() async throws {
        let completion = makeCompletion()
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        completion.hidesCandidate = { candidate in
            if case .ownHashtag(let tag) = candidate { return tag.name == "猫写真" }
            return false
        }

        completion.textDidChange(hashtag("猫"))
        try await waitUntil { !completion.isLoading }

        #expect(accts(completion.content) == ["#猫", "#今日の猫", "#猫2"])
        #expect(completion.selectedCandidate?.id == "hashtag:猫")
    }

    /// 非表示にする候補しかなければ、「一致しない」を出さずに候補リスト自体を表示しない。選択位置は、表示する候補の範囲内に収める。
    @Test func hiddenOnlyCandidatesShowNothingAndSelectionStaysInside() async throws {
        let completion = makeCompletion()
        completion.textDidChange(hashtag("猫"))
        try await waitUntil { !completion.isLoading }
        completion.moveSelection(by: 2)
        #expect(completion.selectedCandidate?.id == "hashtag:猫2")

        completion.hidesCandidate = { $0.id != "hashtag:猫" }
        completion.textDidChange(hashtag("猫"))
        #expect(completion.selectedCandidate?.id == "hashtag:猫")

        completion.hidesCandidate = { _ in true }
        completion.textDidChange(hashtag("猫"))
        #expect(completion.content == nil)
    }

    /// 非表示にする候補しかなくても、検索に失敗したことは表示し、選択して再読み込みできるようにする。
    @Test func hiddenOnlyCandidatesStillShowFailure() async throws {
        let completion = makeCompletion()
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        await server.setFailingHashtags(["猫"])
        completion.hidesCandidate = { _ in true }

        completion.textDidChange(hashtag("猫"))
        try await waitUntil { !completion.isLoading }

        guard case .failed = completion.content else {
            Issue.record("失敗を知らせていません: \(String(describing: completion.content))")
            return
        }
    }

    /// 前の語の候補で下の方を選んでいる間に、件数の少ない自分のタグが届いても、選択位置を候補の範囲内に収める。
    @Test func clampsSelectionWhenOwnHashtagsArrive() async throws {
        let completion = makeCompletion()
        completion.textDidChange(hashtag("犬"))
        try await waitUntil { !completion.isLoading }
        await server.hold("今日")
        completion.textDidChange(hashtag("今日"))
        completion.moveSelection(by: 2)
        #expect(completion.selectedIndex == 2)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(completion.selectedCandidate != nil)
        await server.release("今日")
    }

    /// 投稿に付いていたタグを、新しい投稿のものから、投稿の中の順に、サーバーが同じタグとして扱うものを除いて並べる。
    @Test func collectsTagsUsedInStatuses() {
        func status(_ id: String, _ tags: [String]) -> Status {
            Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: Account.stub(id: "me", acct: "me"), content: "", spoilerText: "", url: nil, tags: tags.map { Tag(name: $0, url: nil) })
        }
        let tags = Hashtag.used(in: [status("3", ["猫", "Cafe"]), status("2", []), status("1", ["café", "犬", "猫"])])
        #expect(tags.map(\.name) == ["猫", "Cafe", "犬"])
    }

    /// 最近使ったタグは、投稿の応答のタグ、最近の投稿のタグ、よく使うタグの順に、同じタグを除いて並べる。プロフィールのタグはその前に置く。
    @Test func ordersRecentlyUsedHashtagsByRecency() async throws {
        await server.setStatusTags([Hashtag(name: "猫鍋"), Hashtag(name: "猫写真")])
        let completion = makeCompletion(limit: 10, minimumSearch: 9)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.statusTagRequests == 1)
        completion.didUse([Tag(name: "猫", url: nil)])
        completion.didUse([Tag(name: "猫缶", url: nil), Tag(name: "猫写真", url: nil)])
        completion.textDidChange(hashtag("猫"))
        #expect(accts(completion.content) == ["#猫写真", "#猫缶", "#猫", "#猫鍋", "#今日の猫"])
    }

    /// 最近の投稿のタグを読み込めなくてもエラーを出さず、ほかの自分のタグは表示する。次に書き始めたときに再読み込みする。
    @Test func statusTagFailureIsSilentAndRetried() async throws {
        await server.setStatusTags([Hashtag(name: "猫鍋"), Hashtag(name: "猫写真")])
        await server.setFailsStatusTags(true)
        let completion = makeCompletion(limit: 10, minimumSearch: 9)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        completion.textDidChange(hashtag("猫"))
        #expect(accts(completion.content) == ["#猫写真", "#猫", "#今日の猫"])
        await server.setFailsStatusTags(false)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.statusTagRequests == 2)
        // プロフィールのタグとよく使うタグは読めているので、再読み込みしない。
        #expect(await server.ownTagRequests == 1)
        #expect(accts(completion.content) == ["#猫写真", "#猫鍋", "#猫", "#今日の猫"])
    }

    /// 最近の投稿のタグが遅くても、先に読み込めたプロフィールのタグとよく使うタグは待たずに表示する。
    @Test func showsOwnTagsBeforeSlowStatusTags() async throws {
        await server.setStatusTags([Hashtag(name: "猫鍋"), Hashtag(name: "猫写真")])
        await server.hold(Server.statusTagsKey)
        let completion = makeCompletion(limit: 10, minimumSearch: 9)
        completion.prefetch()
        completion.textDidChange(hashtag("猫"))
        try await waitUntil { accts(completion.content) == ["#猫写真", "#猫", "#今日の猫"] }
        #expect(completion.isLoadingOwnTags)
        await server.release(Server.statusTagsKey)
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(accts(completion.content) == ["#猫写真", "#猫鍋", "#猫", "#今日の猫"])
    }

    /// 検索の結果は、最後に使われた日が新しい順、同じ日の中ではその日に使われた数が多い順に並べる。
    /// 入力した語と同じ名前のタグは先頭に置き、日ごとの数がないタグはサーバーの並びのまま後ろに置く。
    @Test func ordersSearchedHashtagsByRecentUse() {
        func tag(_ name: String, _ uses: [Int]) -> Hashtag {
            Hashtag(name: name, history: uses.map { Hashtag.History(uses: $0, accounts: $0) })
        }
        let tags = [
            tag("猫a", [0, 0, 0]),
            tag("猫b", [0, 3, 0]),
            tag("猫", [0, 0, 1]),
            tag("猫c", [1, 0, 0]),
            tag("猫d", []),
            tag("猫e", [0, 9, 0]),
            tag("猫f", [5, 0, 0]),
        ]
        #expect(Hashtag.orderedByRecentUse(tags, query: "猫").map(\.name) == ["猫", "猫f", "猫c", "猫e", "猫b", "猫a", "猫d"])
        #expect(Hashtag.orderedByRecentUse(tags, query: "ねこ").map(\.name) == ["猫f", "猫c", "猫e", "猫b", "猫", "猫a", "猫d"])
    }

    /// 補完は、上限より多く検索して並べ直し、上限数で切り詰める。
    @Test func showsSearchedHashtagsByRecentUse() async throws {
        let completion = makeCompletion(limit: 2)
        await server.setHashtags([
            Hashtag(name: "ra", history: [Hashtag.History(uses: 0, accounts: 0), Hashtag.History(uses: 1, accounts: 1)]),
            Hashtag(name: "raw", history: [Hashtag.History(uses: 0, accounts: 0)]),
            Hashtag(name: "rain", history: [Hashtag.History(uses: 2, accounts: 1)]),
        ], for: "ra")
        completion.textDidChange(hashtag("ra"))
        try await waitUntil { !completion.isLoading }
        #expect(accts(completion.content) == ["#ra", "#rain"])
        #expect(await server.hashtagLimits == [CompletionModel.hashtagSearchLimit])
    }

    /// サーバーが同じタグとして扱う表記（アクセント、全角、大文字）は、自分のタグの方だけを残す。
    @Test func deduplicatesByServerNormalization() {
        #expect(Hashtag.normalizedName("Café") == Hashtag.normalizedName("cafe"))
        #expect(Hashtag.normalizedName("ＮＥＫＯ") == "neko")
        #expect(Hashtag.normalizedName("ガ") != Hashtag.normalizedName("カ"))
        #expect(CompletionCandidate.ownHashtag(OwnHashtag(name: "café", source: .recent)).id == CompletionCandidate.hashtag(Hashtag(name: "cafe")).id)
        #expect(OwnHashtag.matching("cafe", in: [OwnHashtag(name: "Café", source: .recent)]).count == 1)
    }

    /// 検索が失敗しても、一致する自分のタグは選べるまま残し、その下にエラーを表示する。
    @Test func searchFailureKeepsOwnHashtags() async throws {
        let completion = makeCompletion()
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.ownTagRequests == 1)
        await server.setFailingHashtags(["猫"])
        completion.textDidChange(hashtag("猫"))
        try await waitUntil { !completion.isLoading }
        guard case .candidatesWithFailure(let candidates, _) = completion.content else {
            Issue.record("自分のタグと失敗を出していません: \(String(describing: completion.content))")
            return
        }
        #expect(candidates.map(\.completion) == ["#猫写真", "#猫", "#今日の猫"])
        #expect(completion.selectedCandidate?.completion == "#猫写真")
    }

    /// メンションには自分のタグを混ぜない。
    @Test func ownHashtagsOnlyForHashtags() async throws {
        let completion = makeCompletion()
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        #expect(await server.ownTagRequests == 1)
        completion.textDidChange(mention("猫"))
        try await waitUntil { !completion.isLoading }
        #expect(accts(completion.content) == ["@猫1", "@猫2", "@猫3"])
    }

    // MARK: - ローカル候補

    private func makeRecentMentions() throws -> RecentMentions {
        let defaults = TestScratch.defaults("CompletionModelTests")
        return RecentMentions(defaults: defaults, account: "@me@example.social")
    }

    /// 記号だけの時点では、問い合わせずに自分のタグを全部並べる。
    @Test func markAloneShowsOwnHashtags() async throws {
        let completion = makeCompletion(minimumSearch: 2)
        completion.prefetch()
        try await waitUntil { !completion.isLoadingOwnTags }
        completion.textDidChange(hashtag(""))
        #expect(accts(completion.content) == ["#今日の猫", "#猫写真", "#猫", "#犬"])
        // 問い合わせるときは、語を受け取ったその場で読み込み中になる。
        #expect(!completion.isLoading)
    }

    /// 記号だけの時点では、返信先の人、補完で選んだことのある人の順に並べ、同じ人は一度だけ出す。
    @Test func markAloneShowsReplyParticipantsThenRecent() async throws {
        let recent = try makeRecentMentions()
        recent.record(LocalMention(account: .stub(id: "2", acct: "bob")))
        recent.record(LocalMention(account: .stub(id: "3", acct: "carol@remote.example")))
        let completion = makeCompletion(minimumSearch: 2, recentMentions: recent)
        completion.replyParticipants = { [LocalMention(account: .stub(id: "1", acct: "alice")), LocalMention(mention: Mention(id: "2", username: "bob", url: nil, acct: "bob"))] }
        completion.textDidChange(mention(""))
        #expect(accts(completion.content) == ["@alice", "@bob", "@carol@remote.example"])
        #expect(!completion.isLoading)
    }

    /// ローカルに候補がなければ、記号だけの時点では何も出さない。
    @Test func markAloneWithoutLocalCandidatesShowsNothing() async throws {
        let completion = makeCompletion(minimumSearch: 2, recentMentions: try makeRecentMentions())
        completion.textDidChange(mention(""))
        #expect(completion.content == nil)
        #expect(!completion.isLoading)
    }

    /// サーバー検索の最小文字数に達するまではローカル候補を絞り込んで表示し、達したら検索結果をローカル候補の後ろに続ける。
    @Test func filtersLocalMentionsUntilSearchLength() async throws {
        let recent = try makeRecentMentions()
        recent.record(LocalMention(account: .stub(id: "9", acct: "zed")))
        recent.record(LocalMention(account: .stub(id: "1", acct: "bob")))
        let completion = makeCompletion(minimumSearch: 2, recentMentions: recent)
        completion.textDidChange(mention("b"))
        #expect(accts(completion.content) == ["@bob"])
        #expect(!completion.isLoading)
        completion.textDidChange(mention("bo"))
        try await waitUntil { !completion.isLoading }
        #expect(await server.queries == ["bo"])
        #expect(accts(completion.content) == ["@bob", "@bo1", "@bo2", "@bo3"])
    }

    /// 返信先でメンションされた人は表示名とアバターを持たないので、保持している同じ人の情報で出し、表示名でも探せるようにする。
    /// 返信先として出すことは変えない。
    @Test func replyParticipantUsesRememberedProfile() async throws {
        let recent = try makeRecentMentions()
        let alice = Account(id: "alice-id", username: "alice", acct: "alice", displayName: "Zoe", avatar: URL(string: "https://example.social/alice.png"))
        recent.record(LocalMention(account: alice))
        let completion = makeCompletion(minimumSearch: 2, recentMentions: recent)
        completion.replyParticipants = { [LocalMention(mention: Mention(id: "alice-id", username: "alice", url: nil, acct: "alice"))] }
        completion.textDidChange(mention("z"))
        #expect(completion.candidates == [.localAccount(LocalMention(account: alice), .reply)])
    }

    /// 表示名とアバターを持たない返信先の人を選んでも、保持している同じ人の情報を消さない。
    @Test func recordingMentionWithoutProfileKeepsRememberedProfile() throws {
        let recent = try makeRecentMentions()
        let alice = Account(id: "alice-id", username: "alice", acct: "alice", displayName: "Zoe", avatar: URL(string: "https://example.social/alice.png"))
        recent.record(LocalMention(account: alice))
        recent.record(LocalMention(account: .stub(id: "bob", acct: "bob")))
        recent.record(LocalMention(mention: Mention(id: "alice-id", username: "alice", url: nil, acct: "alice")))
        #expect(recent.mentions == [LocalMention(account: alice), LocalMention(account: .stub(id: "bob", acct: "bob"))])
    }

    /// 返信先でメンションされた人は、アカウントをまとめて取得してアバターと表示名を表示する。取得は一度だけで、届いたら表示中の候補を再描画する。
    @Test func loadsMentionedReplyParticipants() async throws {
        let completion = makeCompletion(minimumSearch: 2, recentMentions: try makeRecentMentions())
        completion.replyParticipants = {
            [
                LocalMention(account: .stub(id: "author", acct: "author")),
                LocalMention(mention: Mention(id: "bob", username: "bob", url: nil, acct: "bob")),
                LocalMention(mention: Mention(id: "carol", username: "carol", url: nil, acct: "carol")),
            ]
        }
        completion.prefetch()
        completion.textDidChange(mention(""))
        try await waitUntil {
            completion.candidates.contains(.localAccount(LocalMention(account: Account(id: "bob", username: "bob", acct: "bob", displayName: "bobの表示名", avatar: URL(string: "https://example.social/bob.png"))), .reply))
        }
        completion.textDidChange(mention("b"))
        completion.prefetch()
        #expect(completion.replyParticipantLoadCount == 1)
        #expect(await server.accountRequests == [["bob", "carol"]])
        #expect(accts(completion.content) == ["@bob"])
    }

    /// 補完で選んだアカウントを、新しい順に保存する。
    @Test func recordsSelectedMention() async throws {
        let recent = try makeRecentMentions()
        let completion = makeCompletion(recentMentions: recent)
        completion.textDidChange(mention("bob"))
        try await waitUntil { !completion.isLoading }
        completion.didComplete(.account(.stub(id: "bob-2", acct: "bob2")))
        completion.textDidChange(mention("al"))
        completion.didComplete(.hashtag(Hashtag(name: "猫")))
        #expect(recent.mentions.map(\.acct) == ["bob2"])
        recent.record(LocalMention(account: .stub(id: "x", acct: "x")))
        recent.record(LocalMention(account: .stub(id: "bob-2", acct: "bob2")))
        #expect(recent.mentions.map(\.acct) == ["bob2", "x"])
    }

    /// 返信先の人は、投稿した人とメンションされた人から自分を除き、同じ人を一度だけ並べる。
    @Test func replyParticipantsExcludeMe() {
        let status = Status(
            id: "100", createdAt: Date(timeIntervalSince1970: 0), account: .stub(id: "1", acct: "alice"), content: "", spoilerText: "", url: nil,
            mentions: [Mention(id: "me", username: "me", url: nil, acct: "me"), Mention(id: "1", username: "alice", url: nil, acct: "alice"), Mention(id: "2", username: "bob", url: nil, acct: "bob@remote.example")]
        )
        #expect(LocalMention.replyParticipants(of: status, myAccountID: "me").map(\.acct) == ["alice", "bob@remote.example"])
    }

    @Test func didCompleteCloses() async throws {
        let clock = TestClock()
        let completion = makeCompletion(sleep: clock.sleep)
        completion.textDidChange(mention("bob"))
        try await waitUntil { clock.sleeperCount == 1 }
        completion.didComplete()
        #expect(completion.content == nil)
        try await waitUntil { completion.finishedSearchCount == 1 }
        clock.advance(by: .milliseconds(30))
        #expect(await server.queries.isEmpty)
    }

    /// 投稿するアカウントを切り替えたら、切り替え先のサーバーの絵文字を再読み込みする。切り替える前に読み始めた応答は使わない。
    @Test func switchingSourcesForgetsEmojisOfPreviousServer() async throws {
        let gate = Gate()
        let home = CompletionModel.Sources(searchAccounts: { _, _ in [] }, searchHashtags: { _, _ in [] }, customEmojis: {
            try await gate.wait()
            return [.stub("home")]
        })
        let other = CompletionModel.Sources(searchAccounts: { _, _ in [] }, searchHashtags: { _, _ in [] }, customEmojis: { [.stub("other")] })
        let completion = CompletionModel(sources: home, settings: CompletionModel.Settings(debounce: .milliseconds(30), limit: 5))

        completion.loadEmojisIfNeeded()
        completion.switchSources(other, recentMentions: nil)
        gate.open()
        completion.loadEmojisIfNeeded()
        try await waitUntil { completion.emojis != nil }

        #expect(completion.emojis?.map { $0.shortcode } == ["other"])
    }

    /// 個人セットは、絵文字のパレットを開くたびに再読み込みする。再読み込みできなかったときは、前に読んだものを残す。
    @Test func reloadsPersonalEmojiSetAndKeepsItOnFailure() async throws {
        let responses = PersonalSetResponses([.success(.stub("first")), .failure(URLError(.timedOut)), .success(.stub("second"))])
        var sources = CompletionModel.Sources.unavailable
        sources.personalEmojiSet = { try await responses.next() }
        let completion = CompletionModel(sources: sources, settings: CompletionModel.Settings(debounce: .milliseconds(30), limit: 5))

        completion.loadEmojisIfNeeded()
        try await waitUntil { await responses.served >= 1 && completion.personalEmojiSet != nil }
        #expect(completion.personalEmojiSet == .stub("first"))

        completion.loadEmojisIfNeeded()
        try await waitUntil { await responses.finished >= 2 }
        #expect(completion.personalEmojiSet == .stub("first"))

        completion.loadEmojisIfNeeded()
        try await waitUntil { completion.personalEmojiSet == .stub("second") }
    }

    /// 投稿するアカウントを切り替えたら、前のアカウントの個人セットを破棄する。切り替える前に読み始めた応答は使わない。
    @Test func switchingSourcesForgetsPersonalEmojiSet() async throws {
        let gate = Gate()
        var home = CompletionModel.Sources.unavailable
        home.personalEmojiSet = {
            try await gate.wait()
            return .stub("home")
        }
        var other = CompletionModel.Sources.unavailable
        other.personalEmojiSet = { .stub("other") }
        let completion = CompletionModel(sources: home, settings: CompletionModel.Settings(debounce: .milliseconds(30), limit: 5))

        completion.loadEmojisIfNeeded()
        completion.switchSources(other, recentMentions: nil)
        #expect(completion.personalEmojiSet == nil)
        gate.open()
        completion.loadEmojisIfNeeded()
        try await waitUntil { completion.personalEmojiSet != nil }

        #expect(completion.personalEmojiSet == .stub("other"))
    }
}

private actor PersonalSetResponses {
    private var responses: [Result<PersonalEmojiSet, any Error>]
    private(set) var served = 0
    /// 返し終えて、補完が結果を受け取れるようになった数。
    private(set) var finished = 0

    init(_ responses: [Result<PersonalEmojiSet, any Error>]) {
        self.responses = responses
    }

    func next() throws -> PersonalEmojiSet? {
        served += 1
        defer { finished += 1 }
        return try responses.removeFirst().get()
    }
}

private extension PersonalEmojiSet {
    static func stub(_ id: String) -> PersonalEmojiSet {
        PersonalEmojiSet(categories: [.init(id: id, name: id, entries: [.init(emoji: .standard(StandardEmoji(emoji: "👍", name: "", keywords: [], version: "")))])])
    }
}

private extension Account {
    static func stub(id: String, acct: String) -> Account {
        Account(id: id, username: acct, acct: acct, displayName: acct, avatar: nil)
    }
}

private extension ServerEmoji {
    static func stub(_ shortcode: String, visible: Bool = true) -> ServerEmoji {
        let url = URL(filePath: "/emoji/\(shortcode).png")
        return ServerEmoji(shortcode: shortcode, url: url, staticUrl: url, visibleInPicker: visible)
    }
}
