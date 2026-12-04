import SciaCore
import SwiftUI
import UIKit

/// 投稿言語を選択するシート。先頭に既定の言語、その下に最近使った言語とすべての言語を並べ、言語名で検索できる。仕様はdocs/compose.mdの「投稿の言語」にある。
/// 選択時は`onSelect`を呼んでから`close`でシートを閉じる。
struct PostingLanguageView: View {
    @Bindable var picker: PostingLanguagePicker
    let onSelect: @MainActor (PostingLanguageRow) -> Void
    let close: @MainActor () -> Void
    /// 選択用途。アカウントの既定言語を設定する場合は、タイトルと言語未指定行の文言を切り替える。
    var purpose = Purpose.post
    @Environment(\.locale) private var locale

    typealias Purpose = PostingLanguagePurpose
    /// 再試行時にインクリメントして読み込みを再実行させるカウンター。読み込みはシートの`task`で実行し、シートを閉じたらキャンセルされるようにする。
    @State private var loadGeneration = 0

    var body: some View {
        NavigationStack {
            List {
                ForEach(picker.sections(locale: locale), id: \.kind) { section in
                    Section {
                        if section.kind == .all {
                            allLanguagesStatus
                        }
                        ForEach(section.rows) { row in
                            languageRow(row)
                        }
                    } header: {
                        Text(purpose.sectionTitle(of: section.kind))
                    }
                }
            }
            .searchable(text: $picker.query, placement: .navigationBarDrawer(displayMode: .always), prompt: PostingLanguageTexts.searchPrompt)
            .topEdgeEffectHiddenOnMac()
            .navigationTitle(purpose.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(PostingLanguageTexts.cancel, role: .cancel) { close() }
                }
            }
            .task(.action, id: loadGeneration) {
                await picker.loadLanguages()
            }
        }
    }

    /// 「すべての言語」セクションにおける読み込み中・エラー時の表示。既定と最近使った言語は読み込み失敗時も選択できる。
    @ViewBuilder
    private var allLanguagesStatus: some View {
        switch picker.languages {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
        case .failed(let error):
            VStack(alignment: .leading, spacing: 4) {
                Text(PostingLanguageTexts.loadFailed)
                FailureReason(reason: ErrorPresentation(error), includesCode: false)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(PostingLanguageTexts.retry) {
                loadGeneration += 1
            }
        case .loaded:
            EmptyView()
        }
    }

    private func languageRow(_ row: PostingLanguageRow) -> some View {
        let isSelected = row.code == picker.selectedCode
        return Button {
            onSelect(row)
            close()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.code == nil ? PostingLanguageTexts.serverDecides : row.name)
                    if row.code == nil {
                        Text(purpose.serverDecidesNote)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if let code = row.code {
                    Text(PostingLanguage.badgeText(of: code))
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                }
                if isSelected {
                    // 行テキストを通常の文字色にするためボタンのtintを変更している。チェックマークはアプリのアクセントカラーで描画する。
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        // List内のボタンは文字全体がtint色になるため、行テキストは通常のプライマリカラーで表示する。
        .tint(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 投稿欄から言語選択シートへ渡すデータソース。
struct PostingLanguageSource {
    /// 選択した言語の履歴保存先。保存しない場合はnil。
    var recent: RecentPostingLanguages?
    /// サーバーがサポートする言語一覧を取得する処理。
    var load: @Sendable () async throws -> [PostingLanguage]

    /// 言語一覧を取得できない状態を表すダミーソース。テスト用。
    static let unavailable = PostingLanguageSource(recent: nil) { throw CancellationError() }
}

/// サーバーがサポートする言語一覧を初回取得後にキャッシュする。対応言語はサーバーのバージョンアップでしか変わらないため、シートを開くたびに再読み込みしない。
/// 取得失敗時はキャッシュせず、次回開いたときに再読み込みする。
@MainActor
final class PostingLanguageCache {
    private let fetch: @Sendable () async throws -> [PostingLanguage]
    private var loaded: [PostingLanguage]?

    init(fetch: @escaping @Sendable () async throws -> [PostingLanguage]) {
        self.fetch = fetch
    }

    func languages() async throws -> [PostingLanguage] {
        if let loaded { return loaded }
        let languages = try await fetch()
        loaded = languages
        return languages
    }
}

/// 投稿欄の「言語」項目から表示する言語選択シート。選択・キャンセル・下スワイプ・呼び出し元からの`dismissPresentedScreens`のいずれで閉じた場合も、完了後に`onClose`を1回だけ呼ぶ。
final class PostingLanguageSheet: UIHostingController<PostingLanguageView> {
    private let closeReporter: SheetCloseReporter

    init(picker: PostingLanguagePicker, onSelect: @escaping @MainActor (PostingLanguageRow) -> Void, onClose: @escaping () -> Void) {
        closeReporter = SheetCloseReporter(onClose: onClose)
        // 閉じるクロージャーがselfを参照するため、初期化完了後にrootViewを再設定する。
        super.init(rootView: PostingLanguageView(picker: picker, onSelect: onSelect, close: {}))
        rootView = PostingLanguageView(picker: picker, onSelect: onSelect) { [weak self] in self?.dismiss(animated: true) }
        // 選択肢が多いためハーフモーダルでも数行表示し、引き上げまたは検索時にフルサイズへ広げる。
        sheetPresentationController?.detents = [.medium(), .large()]
        sheetPresentationController?.prefersGrabberVisible = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        presentationController?.delegate = self
    }

    /// 選択・キャンセル・コードからのクローズ時、アニメーション完了後にクローズを通知する。
    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        super.dismiss(animated: flag, completion: closeReporter.completion(for: self, completion))
    }
}

extension PostingLanguageSheet: UIAdaptivePresentationControllerDelegate {
    /// 下スワイプや呼び出し元の`dismissPresentedScreens`で閉じられたときにクローズを通知する。
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        closeReporter.reportClosed()
    }
}
