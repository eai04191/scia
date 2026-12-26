import SciaCore
import SwiftUI
import UIKit

/// アカウントの画面から開くもの。
enum AccountScreenItem: Hashable {
    case profile
    case bookmarks
    case favourites
    case followedTags
    case scheduled
    case list(id: String, title: String)
    case logOut
}

/// アカウントの画面に出すものと、選択したときの処理。セッションが作る。
struct AccountScreenContext {
    /// ログイン中のサーバーのドメイン。サーバーが出すもののセクションの見出しにする。
    let server: String
    /// 未読のお知らせの数。画面を出すたびに読む。
    let unreadAnnouncementCount: @MainActor () -> Int
    /// サーバーに通知のフィルタリングがないと分かっていればfalse。出している間に分かっても消えるよう、画面を描くたびに読む。
    let showsNotificationPolicy: @MainActor () -> Bool
    /// ダミーのアカウントではfalse。ログアウトすると、裏で選んだままの本物のアカウントが消えるため。
    let showsLogOut: Bool
    /// アカウントの画面（設定から開いていれば設定ごと）を閉じてから開く。
    let open: @MainActor (AccountScreenItem) -> Void
    /// 中に置く、お知らせの画面を作る。
    let makeAnnouncements: @MainActor () -> UIViewController
    /// 「フィルター」の画面に渡すもの。
    let filters: (model: FiltersModel, now: () -> Date)
    /// 「通知のフィルタリング」の画面に渡すもの。
    let notificationPolicy: NotificationPolicyModel
    /// 「投稿のデフォルト」の画面に渡すもの。
    let postingDefaults: (model: PostingDefaultsModel, languages: PostingLanguageSource)
    /// 「外観」の画面に渡すもの。
    let appearance: (model: AccountPreferencesModel, webURL: URL)
    /// ミュートしたユーザー、ブロックしたユーザー、ブロックしたドメインの画面に渡すもの。
    let moderation: ModerationScreenContext
    /// 自分のリスト。
    let lists: AccountLists
    /// 名前を入れるアラートを出して、リストを作る。
    let createList: @MainActor () -> Void
    /// 確かめてから、リストを消す。
    let deleteList: @MainActor (_ id: String, _ title: String) -> Void
}

/// アカウントの画面。サーバーにあるものの入口を並べる。決まりはdocs/account-screen.mdにある。
/// アカウントのメニューからはシートで開き、設定からは設定の画面に重ねるので、ナビゲーションは持たない。
struct AccountView: View {
    let settings: AppSettings
    /// ログイン中のアカウントのハンドル。
    let account: String
    let context: AccountScreenContext

    private var unreadAnnouncementCount: Int { context.unreadAnnouncementCount() }

    var body: some View {
        Form {
            Section {
                // タブの画面に開くものがないので、アカウントの画面を閉じずに、この中で進む。リンクを選択したときだけ、閉じてから開く。
                NavigationLink(as: .screen(.announcements)) {
                    EmbeddedViewController(make: context.makeAnnouncements)
                        .ignoresSafeArea()
                        .showsNoticesAboveSheet()
                        .navigationTitle(SettingsTexts.Account.announcements)
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    if unreadAnnouncementCount > 0 {
                        LabeledContent(SettingsTexts.Account.announcements, value: SettingsTexts.Account.unreadAnnouncements(count: unreadAnnouncementCount))
                    } else {
                        Text(SettingsTexts.Account.announcements)
                    }
                }
            } header: {
                Text(context.server)
            }
            Section {
                row(SettingsTexts.Account.profile, opens: .profile)
                row(TabItem.bookmarks.title, opens: .bookmarks)
                row(TabItem.favourites.title, opens: .favourites)
                row(TabItem.followedTags.title, opens: .followedTags)
                row(TabItem.scheduled.title, opens: .scheduled)
                NavigationLink(SettingsTexts.Account.lists, as: .screen(.lists)) {
                    AccountListsView(context: context)
                }
            } header: {
                Text(account)
            }
            Section {
                // このセクションの画面は投稿やリンクを出さないので、アカウントの画面を閉じずに、この中で進む。
                // Mastodonのウェブの設定と同じ順に並べる。
                NavigationLink(SettingsTexts.AccountAppearance.title, as: .screen(.accountAppearance)) {
                    AccountAppearanceView(model: context.appearance.model, webURL: context.appearance.webURL)
                }
                NavigationLink(SettingsTexts.PostingDefaults.title, as: .screen(.postingDefaults)) {
                    PostingDefaultsView(model: context.postingDefaults.model, languages: context.postingDefaults.languages)
                }
                NavigationLink(SettingsTexts.Filters.title, as: .screen(.filters)) {
                    FiltersView(model: context.filters.model, now: context.filters.now, settings: settings)
                }
                ModerationLinks(context: context.moderation)
                if context.showsNotificationPolicy() {
                    NavigationLink(SettingsTexts.NotificationFiltering.title, as: .screen(.notificationPolicy)) {
                        NotificationPolicyView(model: context.notificationPolicy)
                    }
                }
            }
            if context.showsLogOut {
                Section {
                    Button(SettingsTexts.Account.logOut, role: .destructive) { context.open(.logOut) }
                }
            }
        }
        .topEdgeEffectHiddenOnMac()
        .navigationTitle(SettingsPage.account.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, value: String? = nil, opens item: AccountScreenItem) -> some View {
        AccountScreenRow(title: title, value: value) { context.open(item) }
    }
}

/// アカウントの画面を閉じてほかの画面を開く行。ほかの画面へ入る行に揃え、シェブロンを付ける。
private struct AccountScreenRow: View {
    let title: String
    var value: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let value {
                    LabeledContent(title, value: value)
                } else {
                    Text(title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .tint(.primary)
    }
}

/// 自分のリストを並べる。選択するとそのタイムラインを開き、右上の＋で作り、左へスワイプして消す。
private struct AccountListsView: View {
    let context: AccountScreenContext

    var body: some View {
        content
            .topEdgeEffectHiddenOnMac()
            .navigationTitle(SettingsTexts.Account.lists)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(SettingsTexts.createList, systemImage: "plus", action: context.createList)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch context.lists.content {
        case .loaded(let lists):
            List {
                ForEach(lists) { list in
                    AccountScreenRow(title: list.title) { context.open(.list(id: list.id, title: list.title)) }
                        .swipeActions {
                            // 確かめてから消すので、スワイプしきっても行は残し、消せたら並びから外れる。
                            Button(SettingsTexts.delete) { context.deleteList(list.id, list.title) }
                                .tint(.red)
                        }
                }
            }
            .overlay {
                if lists.isEmpty {
                    ContentUnavailableView(SettingsTexts.Account.noLists, systemImage: "list.bullet")
                }
            }
        case .failed(let failure):
            ContentUnavailableView {
                Label(SettingsTexts.loadFailed, systemImage: "exclamationmark.triangle")
            } description: {
                FailureReason(reason: failure)
            } actions: {
                Button(SettingsTexts.reload) { context.lists.reload(purpose: .action) }
            }
        case .loading:
            ProgressView()
        }
    }
}

/// `scia://lists`で開く、リストの画面の単独のシート。アカウントの画面からは、その中で進むので使わない。
private struct AccountListsSheet: View {
    let context: AccountScreenContext
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AccountListsView(context: context)
                .toolbar {
                    // 右上は「リストを作成」に使うので、閉じるボタンは左に置く。
                    ToolbarItem(placement: .cancellationAction) {
                        Button(SettingsTexts.done) { dismiss() }
                    }
                }
        }
    }
}

extension UIViewController {
    /// リストの画面を、いちばん手前の画面にシートで重ねて出す。
    func presentAccountLists(_ context: AccountScreenContext) {
        presentOnFrontmost(UIHostingController(rootView: AccountListsSheet(context: context)), as: .screen(.lists))
    }

    /// アカウントの画面を、いちばん手前の画面にシートで重ねて出す。
    func presentAccountScreen(settings: AppSettings, account: String, context: AccountScreenContext) {
        let hosting = UIHostingController(rootView: AccountSheet(settings: settings, account: account, context: context))
        presentOnFrontmost(hosting, as: .screen(.account))
    }
}

private struct AccountSheet: View {
    let settings: AppSettings
    let account: String
    let context: AccountScreenContext
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AccountView(settings: settings, account: account, context: context)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(SettingsTexts.done) { dismiss() }
                    }
                }
        }
    }
}
