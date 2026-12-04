import SciaCore
import SwiftUI
import UIKit

/// 選択肢をメニューで選ぶ、UIKit標準のポップアップボタン。メニューを開いたことを`onOpen`で知らせる。
/// SwiftUIのPickerのメニューは中のボタンが選択を受けるため、開いたことを外から拾えない。
struct PopUpChoiceButton<Value: Hashable>: UIViewRepresentable {
    typealias UIViewType = PopUpChoiceButtonView

    @Binding var selection: Value
    let options: [(value: Value, title: String, subtitle: String?)]
    let onOpen: () -> Void
    var symbolPair: FavouriteIcon?
    var optionSymbols: [Value: String] = [:]
    /// 選んでいる値によらず、いちばん広い選択肢の幅を取る。選び直すたびに幅が変わって、隣の名前の折り返しと行の高さが変わらないようにする。
    var reservesWidestOption = false
    /// タップを受ける幅の下限。値は右に寄せたまま、ボタンをこの幅まで広げる。
    var minWidth: CGFloat = 0
    /// 値を寄せる側。名前と値を2行に分けた行では、名前と同じ左に寄せる。
    var alignment: UIControl.ContentHorizontalAlignment = .trailing
    /// 渡された幅に収め、入らない値は折り返す。名前と値を2行に分けた行で使う。
    var wrapsToProposedWidth = false
    /// 名前と値を2行に分けた行で、値の上に足すメニューを開く範囲。名前との間の半分を渡し、間を選択したときは近いほうに入るようにする。
    var hitExtensionAbove: CGFloat = 0
    let title: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PopUpChoiceButtonView {
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = .secondaryLabel
        // 余白を足すと、値の文字より行が高くなり、ほかの設定の行と高さが揃わない。
        configuration.contentInsets = .zero
        let view = PopUpChoiceButtonView(configuration: configuration)
        let button = view.button
        button.showsMenuAsPrimaryAction = true
        button.changesSelectionAsPrimaryAction = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak coordinator = context.coordinator] _ in coordinator?.onOpen?() }, for: .menuActionTriggered)
        return view
    }

    func updateUIView(_ view: PopUpChoiceButtonView, context: Context) {
        let button = view.button
        view.hitArea.stacksVertically = wrapsToProposedWidth
        view.hitArea.extensionAbove = hitExtensionAbove
        button.isEnabled = context.environment.isEnabled
        button.accessibilityLabel = title
        context.coordinator.onOpen = onOpen
        button.changesSelectionAsPrimaryAction = symbolPair == nil
        button.menu = UIMenu(children: options.map { option in
            UIAction(title: option.title, subtitle: option.subtitle, image: optionSymbols[option.value].flatMap { UIImage(systemName: $0) }, state: option.value == selection ? .on : .off) { _ in
                selection = option.value
            }
        })
        if let symbolPair {
            var configuration = button.configuration ?? .plain()
            configuration.indicator = .popup
            let label = NSMutableAttributedString()
            for name in [symbolPair.outline, symbolPair.fill] {
                if label.length > 0 { label.append(NSAttributedString(string: " ")) }
                if let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)) {
                    label.append(NSAttributedString(attachment: NSTextAttachment(image: image)))
                }
            }
            configuration.attributedTitle = AttributedString(label)
            button.configuration = configuration
        }
        button.accessibilityValue = symbolPair?.title ?? options.first { $0.value == selection }?.title
        button.contentHorizontalAlignment = alignment
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PopUpChoiceButtonView, context: Context) -> CGSize? {
        let uiView = view.button
        let size = uiView.intrinsicContentSize
        var width = size.width
        if reservesWidestOption, var configuration = uiView.configuration {
            configuration.indicator = .popup
            let widest = options.map { option in
                configuration.title = option.title
                return UIButton(configuration: configuration).intrinsicContentSize.width
            }.max() ?? size.width
            width = max(width, ceil(widest))
        }
        guard wrapsToProposedWidth, let proposed = proposal.width, proposed.isFinite, width > proposed else { return CGSize(width: max(width, minWidth), height: size.height) }
        let fitted = uiView.sizeThatFits(CGSize(width: proposed, height: .greatestFiniteMagnitude))
        return CGSize(width: proposed, height: max(size.height, fitted.height))
    }

    @MainActor
    final class Coordinator {
        var onOpen: (() -> Void)?
    }
}

/// ボタンの配置をSwiftUIに渡し、セルの余白の入力をUIKitで受ける。
final class PopUpChoiceButtonView: UIView {
    let button: PopUpChoiceMenuButton
    let hitArea = PopUpChoiceHitArea()

    init(configuration: UIButton.Configuration) {
        button = PopUpChoiceMenuButton(configuration: configuration)
        super.init(frame: .zero)
        addSubview(button)
        hitArea.button = button
        button.hitArea = hitArea
        hitArea.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateHitArea()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = bounds
        updateHitArea()
    }

    private func updateHitArea() {
        guard window != nil else {
            hitArea.removeFromSuperview()
            return
        }
        var ancestor = superview
        while let view = ancestor, !(view is UICollectionViewCell) {
            ancestor = view.superview
        }
        guard let cell = ancestor as? UICollectionViewCell else {
            preconditionFailure("PopUpChoiceRow requires a List or Form cell")
        }
        // SwiftUIのホストによる枠外の再判定を避けるため、セル内で直接受ける。ボタンの配置とメニューの基準位置は変えない。
        if hitArea.superview !== cell.contentView {
            hitArea.removeFromSuperview()
            hitArea.frame = cell.contentView.bounds
            cell.contentView.addSubview(hitArea)
        }
    }
}

final class PopUpChoiceHitArea: UIView {
    weak var button: UIButton?
    var stacksVertically = false
    var extensionAbove: CGFloat = 0

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard bounds.contains(point), let button, button.window === window,
              button.isEnabled, !button.isHidden, button.alpha > 0 else { return false }
        let buttonFrame = button.convert(button.bounds, to: self)
        if stacksVertically {
            return point.y >= buttonFrame.minY - extensionAbove
        }
        // 値が長くて行の半分より内側へはみ出したときは、ボタンの端から受ける。
        return effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? point.x <= max(bounds.midX, buttonFrame.maxX)
            : point.x >= min(bounds.midX, buttonFrame.minX)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        self.point(inside: point, with: event) ? button : nil
    }
}

final class PopUpChoiceMenuButton: UIButton {
    weak var hitArea: PopUpChoiceHitArea?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let hitArea, hitArea.superview != nil else { return super.point(inside: point, with: event) }
        return hitArea.point(inside: convert(point, to: hitArea), with: event)
    }
}

private let popUpChoiceStackSpace = "PopUpChoiceRow.stack"

/// 名前と、選んでいる値のポップアップボタンを並べた行。
struct PopUpChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String, subtitle: String?)]
    var isModified = false
    /// メニューを開いたときに呼ぶ。
    let onOpen: () -> Void
    var symbolPair: FavouriteIcon?
    var optionSymbols: [Value: String] = [:]
    /// ボタンのほかの場所をタップしたときに呼ぶ。
    let onTapTitle: () -> Void
    /// ボタンに、いちばん広い選択肢の幅を取る（`PopUpChoiceButton.reservesWidestOption`）。
    var reservesWidestOption = false

    @State private var rowWidth: CGFloat = 0
    @State private var stackedTitleBottom: CGFloat = 0
    @State private var stackedValueTop: CGFloat = 0

    var body: some View {
        // 名前と値がそれぞれ1行のまま横に入らなければ、2行に分ける。UIKitの`valueCell`も、名前を折り返して横に並べず、2行に分ける。横に並べたまま値が幅を取ると、名前が押し潰されてタップできなくなる。
        ViewThatFits(in: .horizontal) {
            HStack {
                ModifiedTitle(title: title, isModified: isModified)
                // 行の右半分の上から下まででメニューを開く（`PopUpChoiceHitArea`）。左半分は名前のタップとして見本に示すのに使う。
                button(minWidth: 0, alignment: .trailing, wrapsToProposedWidth: false)
            }
            VStack(alignment: .leading) {
                ModifiedTitle(title: title, isModified: isModified)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(popUpChoiceStackSpace)).maxY } action: { stackedTitleBottom = $0 }
                // 値の行は、名前との間の真ん中から行の下の端まで、左右いっぱいでメニューを開く。名前の行は名前のタップとして見本に示すのに使う。
                button(minWidth: rowWidth, alignment: .leading, wrapsToProposedWidth: true, hitExtensionAbove: max(0, (stackedValueTop - stackedTitleBottom) / 2))
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(popUpChoiceStackSpace)).minY } action: { stackedValueTop = $0 }
            }
            .coordinateSpace(.named(popUpChoiceStackSpace))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
        // 数値の行と同じく、行のどこをタップしても示す。ボタンの上のタップはボタンが受ける。
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapTitle)
    }

    private func button(minWidth: CGFloat, alignment: UIControl.ContentHorizontalAlignment, wrapsToProposedWidth: Bool, hitExtensionAbove: CGFloat = 0) -> some View {
        PopUpChoiceButton(selection: $selection, options: options, onOpen: onOpen, symbolPair: symbolPair, optionSymbols: optionSymbols, reservesWidestOption: reservesWidestOption, minWidth: minWidth, alignment: alignment, wrapsToProposedWidth: wrapsToProposedWidth, hitExtensionAbove: hitExtensionAbove, title: title)
    }
}

/// 名前とスイッチを並べた行。スイッチのほかの場所をタップしても切り替えず、`onTapTitle`を呼ぶ。
struct TitledToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var isModified = false
    let onTapTitle: () -> Void

    var body: some View {
        HStack {
            ModifiedTitle(title: title, isModified: isModified)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
        }
        // 数値の行と同じく、行のどこをタップしても示す。スイッチの上のタップはスイッチが受ける。
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapTitle)
    }
}

/// 名前とテキスト入力欄を並べた行。入力のたびに`onEdit`を呼ぶ。
struct TitledTextFieldRow: View {
    let title: String
    @Binding var text: String
    var settings: AppSettings
    var isModified = false
    let onEdit: () -> Void
    let onTapTitle: () -> Void

    var body: some View {
        HStack {
            ModifiedTitle(title: title, isModified: isModified)
            GlyphLanguageField(placeholder: "", text: $text, settings: settings, corrects: false, alignment: .right)
                .accessibilityLabel(title)
                .onChange(of: text) { onEdit() }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapTitle)
    }
}

/// 名前と、選んでいるアイコンを並べた行。選択すると`onPick`を呼び、アイコンのピッカーを開く。
struct TitledSymbolRow: View {
    let title: String
    let symbolName: String
    var isModified = false
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            HStack {
                ModifiedTitle(title: title, isModified: isModified)
                Spacer()
                Image(systemName: symbolName)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityLabel(title)
        .accessibilityValue(symbolName)
    }
}

/// 部品の左に置く名前。既定値から変えていれば、インジケーターを添える。
private struct ModifiedTitle: View {
    let title: String
    let isModified: Bool

    var body: some View {
        // インジケーターの幅は変えていなくても取っておく。変えてインジケーターが出たときに名前が折り返すと、行が高くなり、押されている状態の部品が指の下から動くため。
        HStack(spacing: 6) {
            // 名前は部品が読み上げるので、VoiceOverで同じ名前を2回たどらせない。
            Text(title)
                .accessibilityHidden(true)
            ModifiedIndicator(isModified: isModified)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 既定値から変えた項目に添えるインジケーター。変えていなくても幅を取る。
struct ModifiedIndicator: View {
    /// ドットの直径。UIKitのセルのアクセサリーに置くドット（`PostLayoutEditorView`）も、この大きさで描く。
    static let diameter: CGFloat = 6

    let isModified: Bool

    var body: some View {
        Circle()
            .fill(.tint)
            .frame(width: Self.diameter, height: Self.diameter)
            .opacity(isModified ? 1 : 0)
            // スイッチのラベルに置くと、隠した要素の名前もスイッチの名前にまとめられるので、変えていなければ名前も空にする。
            .accessibilityLabel(isModified ? SettingsTexts.Appearance.modified : "")
            .accessibilityHidden(!isModified)
    }
}
