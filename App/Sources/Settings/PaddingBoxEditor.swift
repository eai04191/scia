import SciaCore
import SwiftUI

/// 上、左、下、右の4辺の余白を決めるボックスの図と、選んだ辺の値の行。決まりはdocs/appearance.mdの「余白のボックスの図」にある。
/// 外側の四角が余白領域、内側の四角がコンテンツ領域で、4辺の領域にそれぞれの辺の値を置く。辺を選択するか、辺から横にドラッグすると、その辺を選ぶ。
struct PaddingBoxEditor: View {
    enum Side: CaseIterable, Hashable {
        case top
        case leading
        case bottom
        case trailing

        var title: String {
            switch self {
            case .top: PostLayoutEditorTexts.paddingTop
            case .leading: PostLayoutEditorTexts.paddingLeading
            case .bottom: PostLayoutEditorTexts.paddingBottom
            case .trailing: PostLayoutEditorTexts.paddingTrailing
            }
        }
    }

    /// セクションの見出しの行の名前。
    var title = PostLayoutEditorTexts.padding
    /// 内側の四角に書く、中身の名前。
    let contentTitle: String
    let range: ClosedRange<Double>
    /// 入力値を収める範囲。nilなら`range`に収める。
    var inputRange: ClosedRange<Double>?
    var step: Double = 1
    let value: (Side) -> Double
    let set: (Side, Double) -> Void
    @Binding var selection: Side
    /// 辺を選んだときと、値を変え始めたときに呼ぶ。見本でその辺を示すため。
    var onFocus: (Side) -> Void = { _ in }
    var isModified: (Side) -> Bool = { _ in false }
    /// その辺を親のプリセットの値に従わせる。nilなら、長押しのメニューを出さない（親のプリセットのレイアウトにない子の余白は、戻す先がないため）。
    var onReset: ((Side) -> Void)?
    var parentName = ""
    /// 辺を選んだら、見本でその辺の余白をハイライト表示する（レイアウトの子の余白）。
    var marksPaddingBand = false
    /// 横のドラッグで変えている辺。ドラッグを始めた場所で決め、ドラッグしている間は変えない。
    @State private var scrubbing = ScrubbingSide()
    @Environment(\.appearanceEditing) private var appearanceEditing
    /// 図を開いているか。画面を開いたときは、どれかの辺が0でなければ開く。保存しない（docs/appearance.mdの「余白のボックスの図」）。
    @State private var isExpanded: Bool?

    var body: some View {
        DisclosureGroup(isExpanded: Binding { isExpanded ?? hasPadding } set: { isExpanded = $0 }) {
            box
                .frame(maxWidth: 320)
                .frame(maxWidth: .infinity)
            HStack {
                ScrubArea(range: range.including(value(selection)), step: step, value: { value(selection) }, set: { set(selection, $0) }, onBegin: { focus(selection) }) {
                    HStack(spacing: 6) {
                        Text(selection.title)
                        ModifiedIndicator(isModified: isModified(selection))
                    }
                }
                sideField(selection)
                    // 辺ごとに別の入力欄にする。入力中に辺を選び直しても、入力値を元の辺に反映するため（`NumberField`は消えるときに確定する）。
                    .id(selection)
            }
            .contextMenu { resetButton(selection) }
        } label: {
            HStack {
                Text(title)
                Spacer()
                if !(isExpanded ?? hasPadding) {
                    ItemListText(list: SettingsTexts.Appearance.paddingSummary(Side.allCases.map { ($0.title, value($0)) }), textStyle: .body)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        // 開いているかは画面を開いたときに値で決め、そのあとは値を変えても変えない。0にした途端に閉じないようにするため。
        .onAppear {
            if isExpanded == nil { isExpanded = hasPadding }
        }
    }

    private var hasPadding: Bool {
        Side.allCases.contains { value($0) != 0 }
    }

    private func sideField(_ side: Side) -> some View {
        NumberField(
            title: side.title,
            value: Binding { value(side) } set: { newValue in
                // 入力中に辺を選び直すと、消える欄が元の辺の値を確定する。そのときは、選び直した辺の強調を変えない。
                if side == selection { focus(side) }
                set(side, newValue)
            },
            range: range,
            inputRange: inputRange,
            step: step,
            text: AppearanceValue.numberText(value(side)),
            unit: AppearanceValue.Unit.point.title,
            onBeginEditing: { focus(side) }
        )
    }

    @ViewBuilder
    private func resetButton(_ side: Side) -> some View {
        if let onReset {
            Button(SettingsTexts.Appearance.followParent(name: parentName), systemImage: "arrow.uturn.backward") {
                onReset(side)
                focus(side)
            }
            .disabled(!isModified(side))
        }
    }

    private var box: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                RoundedRectangle(cornerRadius: 7)
                    .fill(.quaternary)
                    .overlay {
                        Text(contentTitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, Self.verticalBand)
                    .padding(.horizontal, Self.horizontalBand)
                ForEach(Side.allCases, id: \.self) { side in
                    sideButton(side)
                        .position(position(of: side, in: size))
                }
            }
            .contentShape(Rectangle())
            .gesture(ScrubGesture(
                range: Side.allCases.reduce(range) { $0.including(value($1)) },
                step: step,
                value: { value(scrubbing.side ?? selection) },
                onBegin: { point in
                    let side = Self.side(at: point, in: size)
                    scrubbing.side = side
                    selection = side
                    focus(side)
                    appearanceEditing?.isScrubbing = true
                },
                onChange: { set(scrubbing.side ?? selection, $0) },
                onEnd: {
                    scrubbing.side = nil
                    appearanceEditing?.isScrubbing = false
                }
            ))
        }
        .frame(height: 150)
        .padding(.vertical, 4)
    }

    /// 辺の値。選択するとその辺を選ぶ。図の横のドラッグを受けるため、`Button`ではなく、選択したときの処理とボタンの読み上げを付けた表示にする。
    private func sideButton(_ side: Side) -> some View {
        let isSelected = side == selection
        return Text(AppearanceValue.numberText(value(side)))
            .monospacedDigit()
            .fontWeight(isSelected ? .semibold : .regular)
            .frame(minWidth: 44, minHeight: 34)
            .padding(.horizontal, 4)
            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .background(
                // 選択できると分かるよう、未選択の辺にも背景色を付ける。選択中の辺はティントカラーの背景にする。
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.fill.tertiary))
            )
            .contentShape(Rectangle())
            .onTapGesture { select(side) }
            .contextMenu { resetButton(side) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SettingsTexts.Appearance.paddingSide(side.title, value: value(side)))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { select(side) }
    }

    private func focus(_ side: Side) {
        if marksPaddingBand { appearanceEditing?.showsLayoutBand = true }
        onFocus(side)
    }

    private func select(_ side: Side) {
        selection = side
        focus(side)
    }

    /// 4辺の領域の太さ。内側の四角は、この分だけ外側の四角の内側に置く。
    private static let verticalBand: CGFloat = 44
    private static let horizontalBand: CGFloat = 64

    private func position(of side: Side, in size: CGSize) -> CGPoint {
        switch side {
        case .top: CGPoint(x: size.width / 2, y: Self.verticalBand / 2)
        case .bottom: CGPoint(x: size.width / 2, y: size.height - Self.verticalBand / 2)
        case .leading: CGPoint(x: Self.horizontalBand / 2, y: size.height / 2)
        case .trailing: CGPoint(x: size.width - Self.horizontalBand / 2, y: size.height / 2)
        }
    }

    /// 図の中の`point`にいちばん近い辺。
    private static func side(at point: CGPoint, in size: CGSize) -> Side {
        let distances: [(Side, CGFloat)] = [
            (.top, point.y / verticalBand),
            (.bottom, (size.height - point.y) / verticalBand),
            (.leading, point.x / horizontalBand),
            (.trailing, (size.width - point.x) / horizontalBand),
        ]
        return distances.min { $0.1 < $1.1 }?.0 ?? .top
    }
}

/// 横のドラッグで変えている辺。ジェスチャーの呼び出しのあいだで読み書きするので、再描画を起こさない参照で持つ。
@MainActor
private final class ScrubbingSide {
    var side: PaddingBoxEditor.Side?
}
