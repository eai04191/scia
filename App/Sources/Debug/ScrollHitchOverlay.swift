import SciaCore
import UIKit

@MainActor
enum ScrollHitchOverlay {
    static func view(in window: UIWindow) -> ScrollHitchOverlayView? {
        window.subviews.compactMap { $0 as? ScrollHitchOverlayView }.first
    }

    static func setShown(_ shown: Bool, in window: UIWindow) {
        if !shown {
            view(in: window)?.pause()
            view(in: window)?.isHidden = true
        } else if let overlay = view(in: window) {
            overlay.isHidden = false
        } else {
            let overlay = ScrollHitchOverlayView()
            overlay.translatesAutoresizingMaskIntoConstraints = false
            window.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.topAnchor.constraint(equalTo: window.safeAreaLayoutGuide.topAnchor, constant: 52),
                overlay.trailingAnchor.constraint(equalTo: window.safeAreaLayoutGuide.trailingAnchor, constant: -8),
                overlay.leadingAnchor.constraint(greaterThanOrEqualTo: window.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            ])
        }
    }

    static func hideAll() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                setShown(false, in: window)
            }
        }
    }
}

final class ScrollHitchOverlayView: UIView {
    private let label = UILabel()
    private var lastUpdate: Double?
    private var source: ObjectIdentifier?
    private var accumulator = ScrollHitchAccumulator()
    private let now: () -> Double

    var snapshot: ScrollHitchAccumulator.Snapshot { accumulator.snapshot(at: now()) }

    var displayedText: String? { label.text }

    init(now: @escaping () -> Double = AppDependencies.mediaTime) {
        self.now = now
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = UIColor.black.withAlphaComponent(0.8)
        layer.cornerRadius = 8
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.numberOfLines = 4
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.text = ScrollHitchTexts.summary(accumulator.snapshot(at: now()))
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func begin(_ monitor: ScrollHitchMonitor) {
        guard !isHidden else { return }
        source = ObjectIdentifier(monitor)
        accumulator.start(at: now())
        lastUpdate = nil
        show()
    }

    func update(timestamp: Double, targetTimestamp: Double, from monitor: ScrollHitchMonitor) {
        guard source == ObjectIdentifier(monitor) else { return }
        accumulator.record(timestamp: timestamp, targetTimestamp: targetTimestamp)
        // 数値の描画自体が計測に加わるので、表示だけを毎秒4回までに抑える。
        guard lastUpdate.map({ timestamp - $0 >= 0.25 }) ?? true else { return }
        lastUpdate = timestamp
        show()
    }

    func finish(from monitor: ScrollHitchMonitor) {
        guard source == ObjectIdentifier(monitor) else { return }
        pause()
    }

    func pause() {
        accumulator.finish(at: now())
        source = nil
        show()
    }

    func reset() {
        accumulator.reset(at: now())
        lastUpdate = nil
        show()
    }

    private func show() {
        let text = ScrollHitchTexts.summary(snapshot)
        if label.text != text { label.text = text }
        window?.bringSubviewToFront(self)
    }
}
