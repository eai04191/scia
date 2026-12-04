import SciaCore
import SwiftUI

/// この画面が参照する設定型のうち、所有者の設定に従って値を参照する項目の行。現在の値を表示し、選択すると値を変更できる所有者の画面へ遷移する（docs/appearance.mdの「設定の画面の作り方」）。
struct AppearanceFollowSection: View {
    let reads: any AppearanceReads.Type
    @Bindable var settings: AppSettings
    var header: String?

    var body: some View {
        let follows = AppearanceFollow.follows(of: reads)
        if !follows.isEmpty {
            Section {
                ForEach(follows, id: \.self) { follow in
                    NavigationLink(as: .screen(AppDestination(appearancePage: follow.owner))) {
                        AppearancePageEditorView(title: follow.owner.title, page: follow.owner, settings: settings) { EmptyView() }
                    } label: {
                        LabeledContent {
                            Text(follow.valueText(in: settings) ?? "")
                        } label: {
                            Text(follow.title)
                            let path = SettingsTexts.Appearance.followPath(follow.owner)
                            ChevronPathText(path)
                                .accessibilityLabel(path.accessibilityLabel)
                        }
                    }
                }
            } header: {
                if let header { Text(header) }
            }
        }
    }
}
