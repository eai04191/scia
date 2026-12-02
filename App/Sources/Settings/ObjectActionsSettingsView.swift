import SciaCore
import SwiftUI

/// 1つの対象の操作の画面。タップと長押しの操作を選び、その対象のメニューの並びの画面を開く。決まりはdocs/object-actions.mdの「設定画面」にある。
/// 選択は、先頭の欄に既定の「メニューを開く」とタップの既定の項目を、次の欄に残りのメニューの項目を、既定の並びの順で、メニューと同じ名前とアイコンで並べる。
/// 項目が多いため、選ぶときは別のリストで選ぶ。
struct ObjectActionsSettingsView<Item: MenuItemKind & MenuItemPresentable>: View {
    /// 何を並べるか。`ObjectActionsScreen`にある。
    let screen: ObjectActionsScreen
    @Bindable var settings: AppSettings
    @Binding var actions: ObjectActions<Item>
    /// タップの既定の項目。長いリストに埋もれないよう、「メニューを開く」と並べて先頭の欄に出す。
    let primary: Item

    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        Form {
            Section {
                picker(ObjectActionsScreen.tapTitle, selection: selection(of: .tap), trigger: .tap)
                picker(ObjectActionsScreen.longPressTitle, selection: selection(of: .longPress), trigger: .longPress)
            } footer: {
                if !actions.opensMenu {
                    Text(screen.noMenuFooter())
                }
            }
            if screen.menu != nil || screen.actionBar != nil {
                Section {
                    ForEach([screen.menu, screen.actionBar].compactMap(\.self), id: \.self) { page in
                        NavigationLink(page: page) {
                            ModifiedLabel(title: page.rowTitle, isModified: settings.isModified(page))
                        }
                        .contextMenu { ResetButton(parentName: settings.parentPresetName, isModified: settings.isModified(page)) { settings.reset(page) } }
                    }
                }
            }
            if !screen.swipes.isEmpty {
                Section {
                    ForEach(screen.swipes, id: \.self) { side in
                        swipeRow(side)
                    }
                }
            }
            if !screen.toggles.isEmpty {
                Section {
                    ForEach(screen.toggles, id: \.self) { toggle in
                        Toggle(isOn: binding(of: toggle)) {
                            ModifiedLabel(title: toggle.title, isModified: settings.isModified(toggle))
                        }
                        .contextMenu { ResetButton(parentName: settings.parentPresetName, isModified: settings.isModified(toggle)) { settings.reset(toggle) } }
                    }
                } header: {
                    Text(ObjectActionsScreen.toggleHeader)
                }
            }
        }
        .navigationTitle(screen.page.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 選んだ操作は、親から受け継いだものと同じでも、このプリセットの値として書く（docs/preset.md）。
    private func selection(of trigger: ObjectTrigger) -> Binding<ObjectAction<Item>> {
        Binding {
            actions[trigger]
        } set: { action in
            settings.select(action, for: trigger, on: screen.page)
        }
    }

    private func binding(of toggle: ObjectActionsScreen.Toggle) -> Binding<Bool> {
        switch toggle {
        case .actionBarItemsInMenu: $settings.showsActionBarItemsInMenu
        case .actionBarLongPressItemsInMenu: $settings.showsActionBarLongPressItemsInMenu
        }
    }

    /// 行の右端の今の値は、iPhoneの設定アプリと同じく、アイコンを付けない灰色の名前だけにする。アイコンは選ぶリストにだけ出す。
    /// 新しいバージョンが足した操作が割り当ててあれば、「このバージョンでは使えない値」を選ばれた状態で出す。ほかの操作を選び直せる（docs/settings-storage.md）。
    private func picker(_ label: String, selection: Binding<ObjectAction<Item>>, trigger: ObjectTrigger) -> some View {
        let isUnavailable = settings.hasUnavailableValue(trigger, on: screen.page)
        return Picker(selection: Binding<ObjectAction<Item>?> {
            isUnavailable ? nil : selection.wrappedValue
        } set: { action in
            if let action { selection.wrappedValue = action }
        }) {
            Section {
                if isUnavailable {
                    Label {
                        Text(SettingsTexts.unavailableValue)
                    } icon: {
                        Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                    }
                    .tag(ObjectAction<Item>?.none)
                }
                Label(ObjectActionsScreen.openMenuTitle, systemImage: ObjectActionsScreen.openMenuSymbolName).tag(ObjectAction<Item>?.some(.menu))
                option(primary)
                if screen.actionBar != nil {
                    Label(ObjectAction<Item>.openActionBarTitle, systemImage: ObjectAction<Item>.openActionBarSymbolName).tag(ObjectAction<Item>?.some(.actionBar))
                }
            }
            Section {
                ForEach(items.filter { $0 != primary }, id: \.self) { item in
                    option(item)
                }
            }
        } label: {
            ModifiedLabel(title: label, isModified: settings.isModified(trigger, on: screen.page))
        } currentValueLabel: {
            Text(isUnavailable ? SettingsTexts.unavailableValue : name(of: selection.wrappedValue))
                .foregroundStyle(.secondary)
        }
        .pickerStyle(.navigationLink)
        .contextMenu { ResetButton(parentName: settings.parentPresetName, isModified: settings.isModified(trigger, on: screen.page)) { settings.reset(trigger, on: screen.page) } }
    }

    /// iOSの設定アプリと同じく、名前と今の値を並べ、シェブロンで並びの画面へ入る。
    private func swipeRow(_ side: PostSwipeSide) -> some View {
        NavigationLink(page: side.page) {
            // 値が長くても、名前の右の1行に収めて末尾を省く。`LabeledContent`は値が長いと名前の下へ回すため、並べて組む。
            HStack {
                ModifiedLabel(title: side.title(isRightToLeft: layoutDirection == .rightToLeft), isModified: settings.isModified(side.page))
                    .layoutPriority(1)
                Spacer()
                ItemListText(list: side.layout(in: settings).swipeSummary, textStyle: .body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contextMenu { ResetButton(parentName: settings.parentPresetName, isModified: settings.isModified(side.page)) { settings.reset(side.page) } }
    }

    private func option(_ item: Item) -> some View {
        Label(item.title, systemImage: item.symbolName(favouriteIcon: settings.global.favouriteIcon)).tag(ObjectAction<Item>?.some(.item(item)))
    }

    private func name(of action: ObjectAction<Item>) -> String {
        switch action {
        case .menu: ObjectActionsScreen.openMenuTitle
        case .item(let item): item.title
        case .actionBar: ObjectAction<Item>.openActionBarTitle
        }
    }

    /// メニューの既定の並びの順。メニューで隠しているかによらず、すべて並べる。
    private var items: [Item] {
        Item.defaultLayout.elements.compactMap { element in
            guard case .item(let item, _) = element else { return nil }
            return item
        }
    }
}

@MainActor
extension ObjectEntity {
    func actions(in settings: AppSettings) -> Binding<ObjectActions<Item>> {
        let actions = actions
        return Binding(get: { settings[keyPath: actions] }, set: { settings[keyPath: actions] = $0 })
    }
}

extension ObjectActionsSettingsView where Item: ObjectActionItem {
    /// 対象の操作の画面でない`entity`を渡すと、何も並べない。
    init?(entity: ObjectEntity<Item>, settings: AppSettings) {
        guard let screen = ObjectActionsScreen(entity.page) else { return nil }
        self.init(screen: screen, settings: settings, actions: entity.actions(in: settings), primary: Item.primaryItem)
    }
}
