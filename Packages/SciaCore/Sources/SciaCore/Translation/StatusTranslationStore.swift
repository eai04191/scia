import Foundation
import MemoryCache
import os

/// 段落の翻訳を担うプロトコル。OSの翻訳機能とテスト用モックを差し替える境界。
public protocol StatusTranslating: Sendable {
    /// `parts`を`source`言語から`target`言語へ`strategy`の方式で翻訳する。言語モデルが未インストールの場合は`StatusTranslationError.notInstalled`を投げる。
    func translate(_ parts: [TranslationPart], from source: String, to target: String, strategy: TranslationStrategy) async throws -> [TranslationPart]
}

/// 自動翻訳の対象ソース。Mastodon投稿の本文またはX投稿の本文。
public struct TranslationSource: Sendable {
    public enum ID: Hashable, Sendable {
        case status(Status.ID)
        case xPost(String)
    }

    public let id: ID
    /// 本文の言語コード。不明な場合はnil。
    public let language: String?
    /// 投稿者の`acct`。Xの投稿ではnil。
    public let authorAcct: String?
    /// キャッシュ済み訳文が有効か比較するための本文文字列。変化していれば再翻訳する。空なら翻訳対象なし。
    let content: String
    /// 本文から除外する要素。同じ本文でも、引用や参照リンクの有無が変わると翻訳対象テキストが変わる。
    let omissions: Status.BodyOmissions?
    let richText: @Sendable () -> RichText

    /// 翻訳対象の本文。
    public var text: RichText {
        richText()
    }

    /// ブーストなら元の投稿を渡す。
    public init(_ status: Status) {
        id = .status(status.id)
        language = status.language
        authorAcct = status.account.acct
        content = status.content
        omissions = status.bodyOmissions
        richText = { .status(status) }
    }

    public init(_ post: XPost) {
        id = .xPost(post.id)
        language = post.language
        authorAcct = nil
        content = post.text.plainText
        omissions = nil
        richText = { post.text }
    }

    /// ログ出力用のID。
    var logID: String {
        switch id {
        case .status(let id): id
        case .xPost(let id): "x:\(id)"
        }
    }

    /// 言語、本文、除外要素のいずれかが変化すると別の値になる署名文字列。
    var signature: String {
        let omitted = omissions.map { "\($0.quoteLink ? "q" : "")\($0.referenceLink ? "r" : "")" } ?? ""
        return "\(language ?? "")\n\(omitted)\n\(content)"
    }
}

/// タイムラインの投稿本文、引用元本文、X投稿本文の自動翻訳を管理するストア。翻訳キューの順序、訳文キャッシュ、原文表示中の投稿を保持する。仕様はdocs/auto-translation.mdにある。
@MainActor
public final class StatusTranslationStore {
    /// 訳文が到着した、翻訳不可と判明した、または原文・訳文を切り替えた投稿のID集合を通知する。
    public var onChange: ((Set<TranslationSource.ID>) -> Void)?

    private struct Entry {
        /// 翻訳時点の署名（言語と本文等）。編集で変化した場合はこの訳文を使用しない。
        let source: String
        let richText: RichText
    }

    private let translator: any StatusTranslating
    private var targetLanguage: String
    private var strategy: TranslationStrategy
    /// 翻訳先や言語設定を変更するたびにインクリメントする世代番号。翻訳中に設定が変わった場合、元の設定に戻したとしても進行中の結果を破棄するため。
    private var targetGeneration = 0
    private let scope: TaskScope
    private let clock: any Clock<Duration>
    private let applyInterval: () -> Duration

    /// 翻訳対象の言語集合。地域やスクリプトを正規化した言語コード。
    private var languages: Set<String> = []

    /// 翻訳対象の言語が設定されているか。なければ、UIは先読みする翻訳候補を組み立てなくてよい。
    public var hasTranslationLanguages: Bool { !languages.isEmpty }
    /// 翻訳対象外とする投稿者。小文字化した`username@domain`。
    private var excludedAuthors: Set<String> = []
    /// ログイン中サーバーのホスト名。同一サーバーのユーザーの`acct`に補完する。
    private var localServer = ""
    private var entries = CostLimitedCache<TranslationSource.ID, Entry>(totalCostLimit: StatusTranslationStore.cacheCostLimit)
    private var originals: Set<TranslationSource.ID> = []
    /// 言語モデルが未インストールと判明した言語集合。翻訳に成功した時点で除外する。
    private var uninstalledLanguages: Set<String> = []
    /// 翻訳をスキップした投稿とその時点の署名。本文または翻訳対象言語が変わるまで再試行しない。
    private var skipped = CostLimitedCache<TranslationSource.ID, String>(totalCostLimit: StatusTranslationStore.cacheCostLimit)
    /// 翻訳済みハッシュタグと併記する訳の辞書（併記しない場合は空文字）。元の言語ごとに保持する。
    private var hashtagGlosses: [String: [String: String]] = [:]
    /// 翻訳待ちの投稿キュー。先頭から順に翻訳する。
    private var wanted: [TranslationSource] = []
    private var changed: Set<TranslationSource.ID> = []

    private nonisolated static let logger = SciaLog.logger(category: "translation")
    /// キャッシュする訳文コスト（原文UTF-8バイト数）の上限。
    private static let cacheCostLimit = 2_000_000
    /// 保持するハッシュタグ訳の上限数。超えたらすべてクリアして再翻訳する。
    private static let hashtagGlossLimit = 5_000

    /// - Parameters:
    ///   - targetLanguage: 翻訳先の言語。
    ///   - strategy: 翻訳方式。
    ///   - scope: 翻訳タスクのスコープ。
    ///   - applyInterval: 訳文が生成されてから画面へ通知するまでのバッチ待機時間。連続して完了した訳文をまとめて再描画するため。
    public init(
        translator: any StatusTranslating,
        targetLanguage: String,
        strategy: TranslationStrategy,
        scope: TaskScope,
        clock: any Clock<Duration> = SystemTime.clock,
        applyInterval: @escaping () -> Duration
    ) {
        self.translator = translator
        self.targetLanguage = targetLanguage
        self.strategy = strategy
        self.scope = scope
        self.clock = clock
        self.applyInterval = applyInterval
    }

    /// 翻訳対象の言語設定を置き換える。スキップ済み投稿は翻訳可能になっている可能性があるためクリアし、進行中の翻訳結果は破棄する。
    public func setLanguages(_ codes: some Sequence<String>) {
        languages = Set(codes.compactMap(Self.matchKey))
        targetGeneration += 1
        skipped = CostLimitedCache(totalCostLimit: Self.cacheCostLimit)
        uninstalledLanguages = []
    }

    /// 翻訳除外ユーザーを置き換える。訳文キャッシュは破棄せず、除外中のみ表示しない。
    /// - Parameters:
    ///   - handles: `username@domain`形式のハンドル一覧（大文字・小文字を区別しない）。
    ///   - localServer: ログイン中サーバーのホスト名。
    public func setExcludedAuthors(_ handles: some Sequence<String>, localServer: String) {
        excludedAuthors = Set(handles.map { $0.lowercased() })
        self.localServer = localServer
    }

    /// 翻訳先言語を変更する。キャッシュ済みの訳文を破棄して再翻訳する。
    public func setTargetLanguage(_ language: String) {
        guard language != targetLanguage else { return }
        targetLanguage = language
        discardTranslations()
    }

    /// 翻訳方式を変更する。キャッシュ済みの訳文を破棄して再翻訳する。
    public func setStrategy(_ strategy: TranslationStrategy) {
        guard strategy != self.strategy else { return }
        self.strategy = strategy
        discardTranslations()
    }

    /// キャッシュ済み訳文とスキップ済み投稿をクリアし、待機中のリクエストを取り下げる。進行中の翻訳結果も破棄する。
    private func discardTranslations() {
        targetGeneration += 1
        entries = CostLimitedCache(totalCostLimit: Self.cacheCostLimit)
        skipped = CostLimitedCache(totalCostLimit: Self.cacheCostLimit)
        uninstalledLanguages = []
        hashtagGlosses = [:]
        wanted = []
    }

    /// `sources`を指定された順で翻訳キューにセットする。前回の未処理リクエストは取り下げる。
    public func request(_ sources: [TranslationSource]) {
        wanted = sources.filter(needsTranslation)
        guard !wanted.isEmpty else { return }
        scope.run(key: "translate", .skippingWhileRunning, .display) { [weak self] in
            await self?.translateWanted()
        }
    }

    /// `source`の本文を訳文で表示すべき場合は、その訳文を返す。
    public func translation(for source: TranslationSource) -> RichText? {
        guard !originals.contains(source.id) else { return nil }
        return currentEntry(for: source)?.richText
    }

    /// `source`の訳文をキャッシュしているかどうか。原文表示に切り替え中でも、キャッシュがあればtrue。
    public func hasTranslation(of source: TranslationSource) -> Bool {
        currentEntry(for: source) != nil
    }

    /// `source`が翻訳待ち（翻訳中）かどうか。本文が空なら翻訳対象がないためfalse。
    public func isTranslating(_ source: TranslationSource) -> Bool {
        guard needsTranslation(source), !originals.contains(source.id) else { return false }
        return !uninstalledLanguages.contains(source.language.flatMap(Self.matchKey) ?? "")
    }

    public func isShowingOriginal(_ source: TranslationSource) -> Bool {
        originals.contains(source.id)
    }

    /// 原文と訳文を切り替える。
    public func toggleOriginal(of source: TranslationSource) {
        if originals.remove(source.id) == nil {
            originals.insert(source.id)
        }
        onChange?([source.id])
    }

    private func currentEntry(for source: TranslationSource) -> Entry? {
        guard isTranslatable(source), let entry = entries.value(forKey: source.id), entry.source == source.signature else { return nil }
        return entry
    }

    private func isTranslatable(_ source: TranslationSource) -> Bool {
        guard hasTranslationLanguages else { return false }
        guard let code = source.language.flatMap(Self.matchKey), languages.contains(code) else { return false }
        if !excludedAuthors.isEmpty, let acct = source.authorAcct, excludedAuthors.contains(UserHandle(acct: acct, localServer: localServer).fullAcct.lowercased()) {
            return false
        }
        return source.language.flatMap(Self.languageCode) != Self.languageCode(targetLanguage)
    }

    private func needsTranslation(_ source: TranslationSource) -> Bool {
        !source.content.isEmpty && isTranslatable(source) && currentEntry(for: source) == nil && skipped.value(forKey: source.id) != source.signature
    }

    /// 投稿の言語と翻訳対象言語を比較するための正規化キー。`zh`と`zh-CN`のような同一系統は同じキーになり、`zh`と`zh-TW`、`en`と`en-GB`は別キーになる。
    private static func matchKey(_ identifier: String) -> String? {
        Locale.Language(identifier: identifier).maximalIdentifier
    }

    private static func languageCode(_ identifier: String) -> String? {
        Locale.Language(identifier: identifier).languageCode?.identifier
    }

    private func translateWanted() async {
        while !Task.isCancelled, let source = nextWanted(), let language = source.language {
            let generation = targetGeneration
            do {
                let known = hashtagGlosses[language] ?? [:]
                let (richText, glosses) = try await Self.translate(source, language: language, translator: translator, target: targetLanguage, strategy: strategy, knownGlosses: known)
                guard !Task.isCancelled else { return }
                guard generation == targetGeneration else { continue }
                rememberGlosses(glosses, language: language)
                if let richText {
                    if let code = Self.matchKey(language) { uninstalledLanguages.remove(code) }
                    _ = entries.setValue(Entry(source: source.signature, richText: richText), forKey: source.id, cost: source.content.utf8.count)
                    noteChange([source.id])
                } else {
                    skip(source)
                }
            } catch StatusTranslationError.notInstalled {
                guard generation == targetGeneration else { continue }
                // 同一言語の後続タスクは試行しない。言語モデルのダウンロード完了後に翻訳できるよう、次回のリクエスト時には再試行する。
                let code = Self.matchKey(language)
                let sameLanguage = wanted.filter { $0.language.flatMap(Self.matchKey) == code }
                wanted.removeAll { $0.language.flatMap(Self.matchKey) == code }
                if let code, uninstalledLanguages.insert(code).inserted {
                    noteChange(Set(sameLanguage.map(\.id)).union([source.id]))
                }
            } catch is CancellationError {
                return
            } catch {
                // `SciaLog.describe`は型名のみを出力し`StatusTranslationError`のどのケースか判別できないため、ケース名も出力する。
                let reason = (error as? StatusTranslationError).map { "StatusTranslationError.\($0)" } ?? SciaLog.describe(error)
                Self.logger.error("translation skipped id=\(source.logID, privacy: .public): \(reason, privacy: .public)")
                guard generation == targetGeneration else { continue }
                skip(source)
            }
        }
    }

    private func skip(_ source: TranslationSource) {
        _ = skipped.setValue(source.signature, forKey: source.id, cost: source.content.utf8.count)
        noteChange([source.id])
    }

    private func nextWanted() -> TranslationSource? {
        while !wanted.isEmpty {
            let source = wanted.removeFirst()
            if needsTranslation(source) { return source }
        }
        return nil
    }

    private func rememberGlosses(_ glosses: [String: String], language: String) {
        guard !glosses.isEmpty else { return }
        if hashtagGlosses.values.reduce(glosses.count, { $0 + $1.count }) > Self.hashtagGlossLimit {
            hashtagGlosses = [:]
        }
        hashtagGlosses[language, default: [:]].merge(glosses) { _, new in new }
    }

    /// 訳文と新規に翻訳したハッシュタグの訳を返す。翻訳対象の段落も併記する訳もなければ訳文はnil。本文の解析処理が重いためメインスレッド外で実行する。
    /// - Parameter knownGlosses: 翻訳済みのハッシュタグ訳キャッシュ。ここに含まれるものは再翻訳しない。
    @concurrent
    private nonisolated static func translate(
        _ source: TranslationSource,
        language: String,
        translator: any StatusTranslating,
        target: String,
        strategy: TranslationStrategy,
        knownGlosses: [String: String]
    ) async throws -> (richText: RichText?, glosses: [String: String]) {
        guard let plan = RichTextTranslationPlan(source.richText()) else { return (nil, [:]) }
        var translated: [[TranslationPart]] = []
        for paragraph in plan.paragraphs {
            translated.append(try await translator.translate(paragraph, from: language, to: target, strategy: strategy))
        }
        var newGlosses: [String: String] = [:]
        var suffixes: [String: String] = [:]
        for name in plan.hashtags {
            var gloss = knownGlosses[name]
            if gloss == nil, let words = HashtagGloss.words(of: name) {
                do {
                    let parts = try await translator.translate([.text(words)], from: language, to: target, strategy: strategy)
                    let text = parts.map { part in
                        switch part {
                        case .text(let text), .preserved(let text, _): text
                        }
                    }.joined()
                    gloss = HashtagGloss.gloss(translated: text, name: name) ?? ""
                    newGlosses[name] = gloss
                } catch let error where !(error is CancellationError) && error as? StatusTranslationError != .notInstalled {
                    // ハッシュタグの翻訳だけが失敗しても、本文の訳文は採用する。キャッシュしないため、次回出現時に再翻訳する。
                    logger.error("hashtag gloss skipped id=\(source.logID, privacy: .public): \(SciaLog.describe(error), privacy: .public)")
                }
            }
            if let gloss, !gloss.isEmpty {
                suffixes[name] = HashtagGloss.suffix(gloss, target: target)
            }
        }
        guard !plan.paragraphs.isEmpty || !suffixes.isEmpty else { return (nil, newGlosses) }
        return (try plan.applying(translated, hashtagSuffixes: suffixes), newGlosses)
    }

    private func noteChange(_ ids: Set<TranslationSource.ID>) {
        changed.formUnion(ids)
        let interval = applyInterval()
        scope.run(key: "apply", .skippingWhileRunning, .display) { [weak self, clock] in
            do {
                try await clock.sleep(for: interval)
            } catch {
                return
            }
            self?.deliverChanges()
        }
    }

    private func deliverChanges() {
        let ids = changed
        changed = []
        guard !ids.isEmpty else { return }
        onChange?(ids)
    }
}
