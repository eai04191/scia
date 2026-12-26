import SciaCore
import SwiftUI
import UIKit

/// リストのメンバーの画面の＋で開くシート。フォローしている人を探し、選択するとリストに足す。もう入っている人を選択すると外す。
/// 決まりはdocs/lists.mdの「メンバー」にある。
struct ListMemberSearchView: View {
    let model: ListMemberSearchModel
    let settings: AppSettings
    let dismiss: () -> Void

    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                switch model.content {
                case .hint:
                    Text(ListTexts.MemberSearch.hint)
                        .foregroundStyle(.secondary)
                case .waiting, .notFound:
                    EmptyView()
                case .found(let accounts):
                    ForEach(accounts) { account in
                        row(account)
                    }
                case .failed(let failure):
                    FailureReason(reason: failure)
                        .foregroundStyle(.secondary)
                    if model.isSearching {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Button(ListTexts.MemberSearch.retry, action: model.retry)
                    }
                }
            }
            .overlay {
                if case .notFound(let query) = model.content {
                    ContentUnavailableView.search(text: query)
                }
            }
            // 検索欄の閉じるボタンは、検索語を空にする変更をアニメーション付きで流す。そのままだと、結果の行・案内の行・結果なし表示が検索バーの戻る動きのあいだに入れ替わりながら重なり、案内の行がずれた位置から飛んで戻る。
            .animation(nil, value: model.query)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: ListTexts.MemberSearch.prompt)
            .navigationTitle(ListTexts.MemberSearch.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(ListTexts.MemberSearch.done, action: dismiss)
                }
            }
        }
        // 打った文字は`ListMemberSearchController`が検索欄から受け取る。閉じるボタンで空になったことは、ここで受け取る。
        .onChange(of: query) {
            if query.isEmpty { model.update("", isComposing: false) }
        }
    }

    /// 行は、検索の候補の人の行と同じコンポーネントで描く。
    private func row(_ account: Account) -> some View {
        let display = settings.userDisplays.display(of: account, in: settings)
        let reads = AccountLabelAppearance(AppearanceSource(settings: settings))
        let isMember = model.isMember(account)
        let isChanging = model.isChanging(account)
        let emojiImages = AppDependencies.emojiImages
        return Button {
            model.toggle(account)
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
                if isChanging {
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
        .disabled(isChanging)
    }
}

/// シートで出す画面。
///
/// 検索欄に打った文字を`UITextField`から受け取り、変換の途中かと一緒にモデルへ渡す。`.searchable`が渡す文字からは変換の途中か分からず、変換を確定しても、文字が同じなら何も届かないため。
final class ListMemberSearchController: UIHostingController<ListMemberSearchView> {
    private let model: ListMemberSearchModel

    init(model: ListMemberSearchModel, settings: AppSettings) {
        self.model = model
        weak var presented: UIViewController?
        super.init(rootView: ListMemberSearchView(model: model, settings: settings) { presented?.dismiss(animated: true) })
        presented = self
        NotificationCenter.default.addObserver(self, selector: #selector(textDidChange(_:)), name: UITextField.textDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func textDidChange(_ notification: Notification) {
        // ほかのウィンドウの検索欄からも届く。
        guard let field = notification.object as? UISearchTextField, isViewLoaded, field.isDescendant(of: view) else { return }
        model.update(field.text ?? "", isComposing: field.markedTextRange != nil)
    }
}
