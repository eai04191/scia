import SciaCore
import SwiftUI

/// 表示方法を既定から変更したカスタム絵文字の一覧。決まりはdocs/animated-custom-emoji.mdの「絵文字ごとの描き方」にある。
struct CustomEmojiDisplaySettingsView: View {
    @Bindable var settings: AppSettings
    /// 詳細画面で開いている絵文字。表示方法を選び直すと行が別のセクションへ移ったり一覧から外れたりするため、行の遷移に持たせず、一覧と別に保持する。
    @State private var opened: CustomEmojiDisplayRule?

    /// - Parameter id: 画面を開いたときに詳細画面をプッシュで開く絵文字。表示方法を変えていない絵文字なら、一覧だけを出す。
    init(settings: AppSettings, opening id: CustomEmojiID? = nil) {
        self.settings = settings
        _opened = State(initialValue: id.flatMap { id in settings.customEmojiDisplayRules.first { $0.id == id } })
    }

    var body: some View {
        Form {
            // 画面のどの値もプリセットに含まれないので、セクションごとの情報ボタンではなく、一覧の上に1行で書く。
            Text(SettingsTexts.Presets.notInPreset)
                .foregroundStyle(.secondary)
            if settings.customEmojiDisplayRules.isEmpty, settings.unavailableCustomEmojiDisplays.isEmpty {
                Text(SettingsTexts.CustomEmojis.empty)
                    .foregroundStyle(.secondary)
            } else {
                // 新しいバージョンで追加された表示方法の絵文字。選び直せるように表示し、削除操作は出さない（docs/settings-storage.md）。
                if !unavailableRules.isEmpty {
                    Section {
                        ForEach(unavailableRules) { rule in
                            Button {
                                opened = rule
                            } label: {
                                CustomEmojiDisplayRow(rule: rule, choice: choice)
                            }
                            .foregroundStyle(.primary)
                        }
                    } header: {
                        Text(SettingsTexts.unavailableValue)
                    }
                }
                // 行はショートコードとサーバー名の2行を使うため、選択中の表示方法は行に置かず、表示方法ごとのセクション見出しにする。
                ForEach(displaySections, id: \.display) { section in
                    Section {
                        ForEach(section.rules) { rule in
                            Button {
                                opened = rule
                            } label: {
                                CustomEmojiDisplayRow(rule: rule, choice: choice)
                            }
                            .foregroundStyle(.primary)
                        }
                        .onDelete { offsets in
                            let ids = Set(offsets.map { section.rules[$0].id })
                            settings.customEmojiDisplayRules.removeAll { ids.contains($0.id) }
                        }
                    } header: {
                        Text(section.display.title)
                    }
                }
            }
        }
        .navigationDestination(item: $opened, as: { .screen(.customEmojiDisplay($0.id)) }) { rule in
            CustomEmojiDisplayDetailView(settings: settings, rule: rule, choice: choice)
        }
        .navigationTitle(SettingsPage.customEmojis.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 新しいバージョンで追加された表示方法の絵文字を、詳細画面に渡すためのルールに変換したもの。表示方法は詳細画面が設定から読み込むため、何を指定してもよい。
    private var unavailableRules: [CustomEmojiDisplayRule] {
        settings.unavailableCustomEmojiDisplays.compactMap { emoji in
            emoji.domain.map { CustomEmojiDisplayRule(id: CustomEmojiID(shortcode: emoji.shortcode, domain: $0), display: .plays, url: emoji.url, staticUrl: emoji.staticUrl) }
        }
    }

    /// 表示方法ごとのセクション。選択肢の順に並べ、セクション内は表示方法を変えた順に並べる。該当する絵文字がないセクションは出さない。
    private var displaySections: [(display: CustomEmojiDisplay, rules: [CustomEmojiDisplayRule])] {
        let rules = settings.customEmojiDisplayRules
        return CustomEmojiDisplay.allCases.compactMap { display in
            let matching = rules.filter { $0.display == display }
            return matching.isEmpty ? nil : (display, matching)
        }
    }

    /// 一覧の画像は、選択中の表示方法によらず、ほかの絵文字と同じく設定に従って描画する。端末の設定でアニメーションを止めるかは、画像のビューが従う。
    private var choice: EmojiImageChoice {
        AppDependencies.emojiImages.choice(animates: settings.global.animatesCustomEmojis)
    }
}

/// 一覧の行。ショートコードとサーバー名はどちらも長くなりうるため、1行ずつ使う。長ければ中央で省略し、全体は行を選択して開く詳細画面で確認する（HIGの「リストとテーブル」）。
private struct CustomEmojiDisplayRow: View {
    let rule: CustomEmojiDisplayRule
    let choice: EmojiImageChoice

    var body: some View {
        HStack(spacing: 12) {
            EmojiImage(rule.emoji, choice: choice, store: AppDependencies.emojiImages)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: ":\(rule.id.shortcode):")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: rule.id.domain)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// 1つの絵文字の詳細。ショートコードとサーバー名を省略せずに表示し、表示方法を選び直す。
private struct CustomEmojiDisplayDetailView: View {
    @Bindable var settings: AppSettings
    let rule: CustomEmojiDisplayRule
    let choice: EmojiImageChoice
    @State private var still = KnownStill()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    EmojiImage(rule.emoji, choice: choice, store: AppDependencies.emojiImages)
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: ":\(rule.id.shortcode):")
                        Text(verbatim: rule.id.domain)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                if isUnavailable {
                    HStack {
                        Text(SettingsTexts.unavailableValue)
                        Spacer()
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isSelected)
                }
                ForEach(CustomEmojiDisplay.choices(isKnownStill: still.isKnownStill, current: current), id: \.self) { display in
                    Button {
                        settings.setCustomEmojiDisplay(display, of: rule.emoji)
                    } label: {
                        HStack {
                            Text(display.title)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if display == current, !isUnavailable {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .accessibilityAddTraits(display == current && !isUnavailable ? .isSelected : [])
                }
            }
        }
        .navigationTitle(Text(verbatim: ":\(rule.id.shortcode):"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { still.watch(rule.url, in: AppDependencies.emojiImages) }
    }

    /// 新しいバージョンで追加された表示方法が選択されているか。
    private var isUnavailable: Bool {
        !settings.customEmojiDisplayRules.contains { $0.id == rule.id } && settings.unavailableCustomEmojiDisplays.contains { $0.shortcode == rule.id.shortcode && $0.domain == rule.id.domain }
    }

    /// 「表示する」を選ぶと一覧から外れるため、一覧になければ既定の表示方法。
    private var current: CustomEmojiDisplay {
        settings.customEmojiDisplayRules.first { $0.id == rule.id }?.display ?? .plays
    }
}

/// 元画像を読み込んだ結果、アニメーションしない静止画だと判明したか。画面を開いたあとで判明した場合も、選択肢を更新する。
@MainActor
@Observable
private final class KnownStill {
    private(set) var isKnownStill = false
    @ObservationIgnored private var isWatching = false

    func watch(_ url: URL, in store: EmojiImageStore<UIImage>) {
        isKnownStill = store.isKnownStill(url)
        guard !isWatching else { return }
        isWatching = true
        store.addStillListener(owner: self) { [weak self] urls in
            if urls.contains(url) { self?.isKnownStill = true }
        }
    }
}
