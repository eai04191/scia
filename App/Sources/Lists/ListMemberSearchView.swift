import SciaCore
import SwiftUI
import UIKit

/// リストのメンバーの画面の＋で開くシート。フォローしている人を探し、選択するとリストに足す。もう入っている人を選択すると外す。
/// 決まりはdocs/lists.mdの「メンバー」にある。
struct ListMemberSearchView: View {
    let search: @MainActor (String) async throws -> [Account]
    /// 開いたときにリストに入っている人。
    let initialMemberIDs: Set<String>
    /// メンバーを追加または削除する。送信はメンバー画面の所有者の子タスクで行い、失敗時はメンバー画面がチップで通知する。完了後、サーバーに受け付けられたかを渡す。
    let change: @MainActor (_ account: Account, _ adds: Bool, _ completion: @escaping @MainActor (Bool) -> Void) -> Void
    let settings: AppSettings
    let dismiss: () -> Void

    @State private var query = ""
    @State private var results: [Account] = []
    @State private var searchFailure: ErrorPresentation?
    @State private var memberIDs: Set<String> = []
    /// 送っている途中の人。選択し直しで二重に送らない。
    @State private var pendingIDs: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                if let searchFailure {
                    FailureReason(reason: searchFailure)
                        .foregroundStyle(.secondary)
                } else if trimmedQuery.isEmpty {
                    Text(ListTexts.MemberSearch.hint)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(results) { account in
                        row(account)
                    }
                }
            }
            .overlay {
                if !trimmedQuery.isEmpty, searchFailure == nil, results.isEmpty {
                    ContentUnavailableView.search(text: trimmedQuery)
                }
            }
            // 検索欄の閉じるボタンは、検索語を空にする変更をアニメーション付きで流す。そのままだと、結果の行・案内の行・結果なし表示が検索バーの戻る動きのあいだに入れ替わりながら重なり、案内の行がずれた位置から飛んで戻る。
            .animation(nil, value: trimmedQuery)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: ListTexts.MemberSearch.prompt)
            .navigationTitle(ListTexts.MemberSearch.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(ListTexts.MemberSearch.done, action: dismiss)
                }
            }
        }
        .onAppear { memberIDs = initialMemberIDs }
        // 打つたびに探し直し、前の問い合わせは取り消す。
        .task(.action, id: trimmedQuery) {
            await runSearch(trimmedQuery)
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runSearch(_ text: String) async {
        guard !text.isEmpty else {
            results = []
            searchFailure = nil
            return
        }
        do {
            let found = try await search(text)
            guard !Task.isCancelled else { return }
            results = found
            searchFailure = nil
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            searchFailure = ErrorPresentation(error)
        }
    }

    /// 行は、検索の候補の人の行と同じコンポーネントで描く。
    private func row(_ account: Account) -> some View {
        let display = settings.userDisplays.display(of: account, in: settings)
        let reads = AccountLabelAppearance(AppearanceSource(settings: settings))
        let isMember = memberIDs.contains(account.id)
        let emojiImages = AppDependencies.emojiImages
        return Button {
            toggle(account)
        } label: {
            CandidateRowLayout {
                AvatarImage(url: display.avatarStatic, appearance: reads.avatar)
            } title: {
                RichTextLabel(numberOfLines: 1, emojiImages: emojiImages, animatesEmojis: reads.text.emojis.animatesCustom, fadesTail: true) {
                    RichTextRenderer(font: .preferredFont(forTextStyle: .subheadline), textColor: .label, settings: settings, text: reads.text, emojiImages: emojiImages)
                        .render(.plain(display.name, emojis: display.emojis))
                }
            } subtitle: {
                Text("@\(account.acct)").fadingTail(of: account.acct)
            } trailing: {
                if pendingIDs.contains(account.id) {
                    ProgressView()
                } else if isMember {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .fontWeight(.semibold)
                }
            }
        }
        // 標準では文字が色付きになるので、検索の候補と同じく通常の色にする。
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TextLists.account(name: display.name, acct: account.acct))
        .accessibilityAddTraits(isMember ? [.isButton, .isSelected] : .isButton)
        .disabled(pendingIDs.contains(account.id))
    }

    private func toggle(_ account: Account) {
        let isMember = memberIDs.contains(account.id)
        pendingIDs.insert(account.id)
        change(account, !isMember) { accepted in
            pendingIDs.remove(account.id)
            guard accepted else { return }
            if isMember {
                memberIDs.remove(account.id)
            } else {
                memberIDs.insert(account.id)
            }
        }
    }
}

extension ListMemberSearchView {
    /// シートで出す画面。
    static func sheet(
        search: @escaping @MainActor (String) async throws -> [Account],
        initialMemberIDs: Set<String>,
        settings: AppSettings,
        change: @escaping @MainActor (_ account: Account, _ adds: Bool, _ completion: @escaping @MainActor (Bool) -> Void) -> Void
    ) -> UIViewController {
        weak var presented: UIViewController?
        let controller = UIHostingController(rootView: ListMemberSearchView(
            search: search,
            initialMemberIDs: initialMemberIDs,
            change: change,
            settings: settings
        ) {
            presented?.dismiss(animated: true)
        })
        presented = controller
        return controller
    }
}
