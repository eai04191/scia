import SciaCore
import SwiftUI

/// 通報のシート。理由の種類、違反したルール、コメント、ほかのサーバーへの転送を1枚で選ぶ。決まりはdocs/menus.mdの「ユーザーのメニュー」にある。
struct ReportView: View {
    @Bindable var draft: ReportDraft
    /// 送れたあと、シートを閉じてから、送れたことのチップを渡す。
    let onSubmitted: @MainActor (Notice) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if draft.statusID != nil {
                    Section {
                        Toggle(ReportTexts.includesStatus, isOn: $draft.includesStatus)
                    }
                }
                Section(ReportTexts.categorySection) {
                    ForEach(ReportCategory.allCases, id: \.self) { category in
                        categoryRow(category)
                    }
                }
                if draft.category == .violation {
                    rulesSection
                }
                Section {
                    // 長く書いても文字数と後ろの項目が押し出されないよう、高さに上限を付けて中でスクロールさせる。
                    TextEditor(text: $draft.comment)
                        .frame(minHeight: 100, maxHeight: 240)
                } header: {
                    Text(ReportTexts.commentSection)
                } footer: {
                    // 上限はサーバーごとに違うので、分母は出さない。
                    // メモの欄の文字数と揃え、3桁の区切りを付けない。
                    Text(verbatim: ProfileTexts.characterCount(draft.commentLength))
                        .monospacedDigit()
                }
                if let domain = draft.remoteDomain {
                    // サーバー名は説明文に出す。スイッチの名前に入れると、長いサーバー名で「にも送る」が切れて見えなくなるため。
                    Section {
                        Toggle(ReportTexts.forward, isOn: $draft.forward)
                    } footer: {
                        Text(ReportTexts.forwardDetail(domain: domain))
                    }
                }
                if let error = draft.submitError {
                    Section {
                        FailureReason(reason: ErrorPresentation(error), lead: draft.submitFailureLead, includesCode: false)
                            .foregroundStyle(.red)
                    }
                }
            }
            // 送るのは選択した時点の内容なので、送っている間に書き換えたものが送られずに消えないよう、触れなくする。
            .disabled(draft.isSubmitting)
            .topEdgeEffectHiddenOnMac()
            // 相手は小見出しに出す。見出しに入れると、長いハンドルで「を通報」が切れて見えなくなるため。
            .navigationTitle(ReportTexts.title)
            .navigationSubtitle("@\(draft.acct)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ReportTexts.cancel, role: .cancel) { dismiss() }
                        .disabled(draft.isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if draft.isSubmitting {
                        ProgressView()
                    } else {
                        Button(ReportTexts.submit, action: submit)
                            .disabled(!draft.canSubmit)
                    }
                }
            }
            // 書いたものを、下にスワイプして閉じたときに失わないようにする。
            .interactiveDismissDisabled(draft.isSubmitting || !draft.comment.isEmpty)
            .task(.action) {
                await draft.loadRules()
            }
        }
    }

    private func categoryRow(_ category: ReportCategory) -> some View {
        Button {
            draft.category = category
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.title)
                    if let detail = category.detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if draft.category == category {
                    // 行の文字を普通の色にするため、ボタンのtintを変えている。チェックマークはアプリのアクセントの色で描く。
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        // Formの中のボタンは文字がすべてtintの色になるため、行は普通の文字の色で出す。
        .tint(.primary)
        .accessibilityAddTraits(draft.category == category ? .isSelected : [])
    }

    @ViewBuilder
    private var rulesSection: some View {
        Section {
            switch draft.rules {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
            case .failed(let error):
                VStack(alignment: .leading, spacing: 4) {
                    Text(ReportTexts.Rules.loadFailure)
                    FailureReason(reason: ErrorPresentation(error), includesCode: false)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button(ReportTexts.Rules.retry) {
                    Task(.action) { await draft.loadRules() }
                }
            case .loaded(let rules) where rules.isEmpty:
                Text(ReportTexts.Rules.empty)
                    .foregroundStyle(.secondary)
            case .loaded(let rules):
                ForEach(rules) { rule in
                    ruleRow(rule)
                }
            }
        } header: {
            Text(ReportTexts.Rules.section)
        }
    }

    private func ruleRow(_ rule: InstanceRule) -> some View {
        let isSelected = draft.selectedRuleIDs.contains(rule.id)
        return Button {
            draft.toggleRule(rule.id)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.text)
                    if let hint = rule.hint, !hint.isEmpty {
                        Text(hint)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func submit() {
        Task(.action) {
            guard let notice = await draft.submit() else { return }
            dismiss()
            onSubmitted(notice)
        }
    }
}

extension ReportView {
    /// UIKitの画面から出すシート。
    static func sheet(draft: ReportDraft, onSubmitted: @escaping @MainActor (Notice) -> Void) -> UIViewController {
        UIHostingController(rootView: ReportView(draft: draft, onSubmitted: onSubmitted))
    }
}
