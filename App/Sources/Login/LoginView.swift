import SciaCore
import SwiftUI

struct LoginView: View {
    @Bindable var model: LoginModel
    /// 認可画面を出すウィンドウ。SwiftUIの外から渡す。
    let makeAuthenticator: @MainActor () -> WebAuthenticator?
    /// アカウントを追加するためにシートで出したときに、閉じるボタンで呼ぶ。nilなら閉じるボタンを出さない。
    var onCancel: (@MainActor () -> Void)?
    /// デバッグビルドで、ログインせずにダミーのデータで入るボタンを選択したとき。nilならボタンを出さない。
    var onDummySession: (@MainActor () -> Void)?

    /// 最初の起動で出すログイン画面か。アカウントの追加のシートでは、アプリの名前を出さない。
    private var isFirstLogin: Bool { onCancel == nil }

    private var canLogin: Bool {
        !model.isLoggingIn && !model.instanceInput.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if isFirstLogin {
                    Section {
                        AppHeader()
                            // 行の既定の上下の余白を除き、アイコンと名前を入力欄の上にまとめて見せる
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "globe")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        InstanceTextField(placeholder: "mastodon.social", text: $model.instanceInput, onSubmit: login)
                    }
                    .disabled(model.isLoggingIn)
                } header: {
                    Text(LoginTexts.serverHeader)
                } footer: {
                    if let errorMessage = model.errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else {
                        Text(LoginTexts.serverFooter)
                    }
                }
                let suggestions = model.suggestions
                if !suggestions.isEmpty {
                    Section {
                        ForEach(suggestions, id: \.self) { domain in
                            Button {
                                model.instanceInput = domain
                            } label: {
                                SuggestionLabel(domain: domain, input: model.instanceInput)
                            }
                            // ログインボタンより目立たせないため、操作の色ではなく本文の色にする。
                            .tint(.primary)
                        }
                    } footer: {
                        // サーバーのリストを無償で使わせてもらっている感謝を込めて、キラキラを添える。
                        Text("\(Text(LocalizedStringKey(LoginTexts.serverListCredit))) \(Text(Image(systemName: "sparkles")).foregroundStyle(.yellow))")
                    }
                    .disabled(model.isLoggingIn)
                }
                #if DEBUG
                if let onDummySession {
                    Section {
                        // デバッグビルドだけの文言なので、String Catalogに入れない。
                        Button { onDummySession() } label: { Text(verbatim: "ダミーのデータで入る") }
                    } footer: {
                        Text(verbatim: "デバッグビルドだけ。通信せず、ダミーの投稿と通知でホームと通知の画面に入ります。")
                    }
                }
                #endif
            }
            .topEdgeEffectHiddenOnMac()
            // ログインボタンはサーバーのリストの外の下端に固定する。候補がいくつ並んでも押し出されず、キーボードが出ればその上に乗る。
            // サーバーのリストを最後までスクロールしたときに、末尾のクレジットがボタンに詰まらないよう、間をあける。
            .safeAreaBar(edge: .bottom, spacing: 16) {
                // 長押しで、Safariのログイン状態を使わないプライベートのログインを選べる。iOSの戻るボタンの長押しと同じ作り。
                Menu {
                    // メニューの幅が狭く「プライベートでログイン」は途中で折り返すため、名前を短くして説明をサブタイトルに回す。
                    Button { login(isPrivate: true) } label: {
                        Image(systemName: "hand.raised")
                        Text(LoginTexts.privateLogin)
                        Text(LoginTexts.privateLoginSubtitle)
                    }
                } label: {
                    ZStack {
                        Text(LoginTexts.logIn)
                            .opacity(model.isLoggingIn ? 0 : 1)
                        if model.isLoggingIn {
                            // ボタンの.controlSize(.large)が届くと、スピナーが大きい版になり、ボタンが縦に伸びるため戻す
                            ProgressView()
                                .controlSize(.regular)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    // 待っている間は文字を透明にするので、そのままでは名前が読まれなくなる
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(LoginTexts.logIn)
                    .accessibilityValue(model.isLoggingIn ? LoginTexts.loggingInValue : "")
                } primaryAction: {
                    login()
                }
                .accentProminentGlassButtonStyle(AppDependencies.settings.accentColor)
                .controlSize(.large)
                .disabled(!canLogin)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            // セクションの間の既定の間隔は広く、アイコンと名前が入力欄から離れて見えるため詰める
            .listSectionSpacing(.compact)
            .navigationTitle(isFirstLogin ? "" : LoginTexts.addAccountTitle)
            // 最初の起動の画面はタイトルもキャンセルのボタンもなく、空のバーが高さだけ取るので隠す
            .toolbar(isFirstLogin ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if let onCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(LoginTexts.cancel, role: .cancel) { onCancel() }
                    }
                }
            }
        }
        // 最初の起動の画面にはバーがないので、サーバーの応答が長引いたときだけ、バーのボタンの位置に重ねて出す。
        // バーを出すと、アイコンから下がバーの高さだけ下へ飛ぶ。
        .overlay(alignment: .topLeading) {
            if isFirstLogin, model.offersCancel {
                Button(role: .cancel) {
                    model.cancelLogin()
                } label: {
                    // バーのボタンと同じ高さにする。
                    Text(LoginTexts.cancel).padding(.vertical, 4).padding(.horizontal, 2)
                }
                .buttonStyle(.glass)
                .padding(.leading, 16)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.smooth, value: model.offersCancel)
    }

    private func login() {
        login(isPrivate: false)
    }

    private func login(isPrivate: Bool) {
        guard let authenticator = makeAuthenticator() else { return }
        model.startLogin { url in
            try await authenticator.authenticate(url: url, callbackScheme: AppDependencies.oauthCallbackScheme, isPrivate: isPrivate)
        }
    }
}

/// 最初の起動のログイン画面の一番上に出す、アプリのアイコンと名前。
/// 開くとすぐキーボードが出るので、候補を押し下げすぎないよう小さめにする。
private struct AppHeader: View {
    private let iconSize: CGFloat = 72

    var body: some View {
        VStack(spacing: 8) {
            if let image = AppDependencies.appIcon.current.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: iconSize, height: iconSize)
                    // 白地のアイコンは背景に溶けて輪郭が見えないため、設定のアイコンを選ぶ行と同じく縁を引く。radiusは60ptで13.5ptの割合
                    .overlay {
                        RoundedRectangle(cornerRadius: iconSize * 13.5 / 60, style: .continuous)
                            .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
                    }
                    .accessibilityHidden(true)
            }
            Text("Scia")
                .font(.largeTitle.bold())
        }
        .frame(maxWidth: .infinity)
    }
}

/// 候補の行。打った部分を太字にして、なぜその候補が出たかを見せる。
private struct SuggestionLabel: View {
    let domain: String
    let input: String

    var body: some View {
        text
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var text: Text {
        guard let range = ServerSuggestions.matchedRange(of: input, in: domain) else { return Text(verbatim: domain) }
        let before = String(domain[..<range.lowerBound])
        let matched = String(domain[range])
        let after = String(domain[range.upperBound...])
        return Text("\(before)\(Text(verbatim: matched).bold())\(after)")
    }
}
