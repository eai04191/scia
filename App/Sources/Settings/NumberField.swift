import SciaCore
import SwiftUI
import UIKit

/// 数値の値の欄。数字を直接打つ欄と単位に、＋−（`Stepper`）を添える。＋−では遠い値まで届きにくいため。
/// 打った数は、閉じたときに範囲に収めて値にする。数でなければ元のままにする。
struct NumberField: View {
    let title: String
    @Binding var value: Double
    /// ＋−で動かせる範囲。今の値が範囲の外なら、今の値まで広げる。
    let range: ClosedRange<Double>
    /// 打った数を収める範囲。nilなら`range`に収める。
    var inputRange: ClosedRange<Double>?
    var step: Double = 1
    /// 打っていない間に欄に出す数。
    let text: String
    var unit: String?
    var isHighlighted = false
    /// 打った数から値を作る。欄に出す数と値の数え方が違う項目で使う。
    var valueFromInput: (Double) -> Double = { $0 }
    /// ＋−の読み上げる値。nilなら`value`をそのまま読む。%で表示する項目は、保存している割合ではなく、欄と同じ数を読ませる。
    var stepperValueText: String?
    var onBeginEditing: () -> Void = {}
    @FocusState private var isEditing: Bool
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 2) {
            TextField(title, text: Binding { isEditing ? draft : text } set: { draft = $0 })
                // 小数のキーボードには「−」がないので、負の値を取る欄では記号も打てるキーボードにする。
                .keyboardType((inputRange ?? range).lowerBound < 0 ? .numbersAndPunctuation : .decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .foregroundStyle(isHighlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 52)
                .focused($isEditing)
                .accessibilityLabel(title)
                .onChange(of: isEditing) { _, editing in
                    if editing {
                        draft = text
                        onBeginEditing()
                    } else {
                        commit()
                    }
                }
                // 打っている途中に欄が消えたら（余白の図で辺を選び直したときなど）、打った値をこの欄の値に確定する。
                .onDisappear {
                    if isEditing { commit() }
                }
            if let unit {
                Text(unit)
                    .foregroundStyle(.secondary)
            }
        }
        Stepper(title, value: $value, in: range.including(value), step: step)
            .labelsHidden()
            .modifier(StepperValueText(text: stepperValueText))
    }

    private func commit() {
        // 打ち直さずに閉じたときは、値を書かない。範囲に収めると、範囲の外に保存した値を変えてしまうため。
        guard draft != text else { return }
        let input = draft.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        guard let number = Double(input), number.isFinite else { return }
        let limit = inputRange ?? range
        let newValue = min(max(valueFromInput(number), limit.lowerBound), limit.upperBound)
        guard newValue != value else { return }
        value = newValue
    }
}

/// ＋−の読み上げる値を差し替える。Stepperは、そのままでは保存している値を読む。
private struct StepperValueText: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text {
            content.accessibilityValue(text)
        } else {
            content
        }
    }
}

extension View {
    /// `NumberField`を置く画面に付ける。数字のキーボードには確定のキーがないため、閉じて打った値を確定するボタンを置く。
    func numberFieldDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(SettingsTexts.done) {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}

extension ClosedRange<Double> {
    /// `value`まで広げた範囲。保存した値が＋−やドラッグの範囲の外にあるとき、動かし始めに範囲の端へ飛ばないようにする。
    func including(_ value: Double) -> ClosedRange<Double> {
        Swift.min(lowerBound, value)...Swift.max(upperBound, value)
    }
}
