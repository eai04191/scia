import SciaCore
import SwiftUI
import UIKit

/// 横のドラッグで値を連続的に変える（スクラブ）ジェスチャー。決まりはdocs/appearance.mdの「スクラブ」にある。
/// 動き始めが水平に近いときだけ始め、縦に近ければ失敗して、行を並べたリストのスクロールに任せる。決めるまでは、スクロールを待たせる。
struct ScrubGesture: UIGestureRecognizerRepresentable {
    let range: ClosedRange<Double>
    let step: Double
    let value: () -> Double
    /// 始めたとき。ボックスの図の辺から始めたら、その辺を選ぶのに使う。指を置いた場所を、ジェスチャーを付けたSwiftUIのビューの座標で渡す。
    var onBegin: (CGPoint) -> Void = { _ in }
    let onChange: (Double) -> Void
    var onEnd: () -> Void = {}
    var tuning: TuningStore = AppDependencies.tuning

    func makeUIGestureRecognizer(context: Context) -> ScrubGestureRecognizer {
        let recognizer = ScrubGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func updateUIGestureRecognizer(_ recognizer: ScrubGestureRecognizer, context: Context) {
        recognizer.minimumDistance = CGFloat(tuning.value(of: TuningCatalog.scrubStartDistance))
        recognizer.maximumAngle = CGFloat(tuning.value(of: TuningCatalog.scrubMaximumAngle))
    }

    func handleUIGestureRecognizerAction(_ recognizer: ScrubGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            onBegin(context.converter.convert(globalPoint: recognizer.touchDownInWindow))
            context.coordinator.scrub = NumberScrub(start: value(), range: range, step: step, pointsPerStep: CGFloat(tuning.value(of: TuningCatalog.scrubPointsPerStep)))
            context.coordinator.selection.prepare()
        case .changed:
            guard var scrub = context.coordinator.scrub else { return }
            let event = scrub.update(translation: recognizer.translation.x)
            context.coordinator.scrub = scrub
            switch event {
            case .step:
                onChange(scrub.value)
                context.coordinator.selection.selectionChanged()
            case .edge:
                onChange(scrub.value)
                context.coordinator.edge.impactOccurred()
            case nil:
                break
            }
        case .ended, .cancelled, .failed:
            if context.coordinator.scrub != nil {
                context.coordinator.scrub = nil
                onEnd()
            }
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var scrub: NumberScrub?
        let selection = UISelectionFeedbackGenerator()
        let edge = UIImpactFeedbackGenerator(style: .rigid)

        /// リストのスクロールは、横か縦かを決めるまで待たせる。待たせないと、縦に動かし始めた分がスクロールに取られ、横に動かしてもスクラブが始まらない。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer.view is UIScrollView
        }
    }
}

/// 動き始めの向きで、スクラブを始めるか、ほかのジェスチャーに任せるかを決める。
final class ScrubGestureRecognizer: UIGestureRecognizer {
    var minimumDistance: CGFloat = 12
    var maximumAngle: CGFloat = 30
    /// 指を置いた場所。ウィンドウの座標。
    private(set) var touchDownInWindow: CGPoint = .zero
    /// 指を置いてからの動き。
    private(set) var translation: CGPoint = .zero
    private var startInWindow: CGPoint = .zero

    /// 画面の左端からこの範囲に置いた指では始めない。戻るジェスチャーに委譲するため。
    private static let leadingEdgeInset: CGFloat = 24

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard touches.count == 1, let touch = touches.first, let window = view?.window else {
            state = .failed
            return
        }
        let point = touch.location(in: window)
        // 慣性で動いているリストに触れた指は、スクロールを止めるだけにする。
        if point.x < Self.leadingEdgeInset || enclosingScrollView?.isDecelerating == true {
            state = .failed
            return
        }
        startInWindow = point
        touchDownInWindow = point
        translation = .zero
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = touches.first, let window = view?.window else { return }
        let point = touch.location(in: window)
        translation = CGPoint(x: point.x - startInWindow.x, y: point.y - startInWindow.y)
        switch state {
        case .possible:
            switch NumberScrub.shouldBegin(translation: translation, minimumDistance: minimumDistance, maximumAngle: maximumAngle) {
            case true?:
                // 開始判定までに動いた距離は値に含めない。
                startInWindow = point
                translation = .zero
                state = .began
            case false?:
                state = .failed
            case nil:
                break
            }
        case .began, .changed:
            state = .changed
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        state = state == .began || state == .changed ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = state == .began || state == .changed ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        translation = .zero
    }

    private var enclosingScrollView: UIScrollView? {
        var current = view?.superview
        while let view = current {
            if let scroll = view as? UIScrollView { return scroll }
            current = view.superview
        }
        return nil
    }
}

/// 「外観」の「投稿」の画面の中の、見本の示し方に関わる状態。項目の行から画面へ伝える。
@MainActor
@Observable
final class AppearanceEditingState {
    /// 横のドラッグで値を変えている。見本を、ドラッグしている間は変えた項目の所へ動かさないため。
    var isScrubbing = false
    /// レイアウトの指定画面で、余白のボックス図や、コンテナの揃え方と間隔を操作し、見本にそのハイライトを表示している状態。ほかの項目を操作したら解除する。
    var showsLayoutBand = false
}

extension EnvironmentValues {
    @Entry var appearanceEditing: AppearanceEditingState?
}

/// 行の名前の側。行の空いている所から横にドラッグして値を変える。数値の欄とステッパーは、この外に置く。
struct ScrubArea<Content: View>: View {
    let range: ClosedRange<Double>
    var step: Double = 1
    let value: () -> Double
    let set: (Double) -> Void
    var onBegin: () -> Void = {}
    @ViewBuilder let content: Content
    @Environment(\.appearanceEditing) private var appearanceEditing

    var body: some View {
        HStack {
            content
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .gesture(ScrubGesture(
            range: range,
            step: step,
            value: value,
            onBegin: { _ in
                onBegin()
                appearanceEditing?.isScrubbing = true
            },
            onChange: set,
            onEnd: { appearanceEditing?.isScrubbing = false }
        ))
    }
}
