import SciaCore
import SwiftUI

/// 画面の読む型が持ち主に従って読む項目の行。今の値を出し、選択すると値を変える持ち主の画面へ進む（docs/appearance.mdの「設定の画面の作り方」）。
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
