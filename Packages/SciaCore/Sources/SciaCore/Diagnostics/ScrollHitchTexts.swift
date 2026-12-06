import Foundation

// デバッグメニュー（デバッグ版だけ）に出す文なので、カタログに入れない。
// scialint:disable unlocalized_text

public enum ScrollHitchTexts {
    public static let menuTitle = "スクロールのhitchを表示"
    public static let resetTitle = "hitchの計測をリセット"

    public static func summary(_ snapshot: ScrollHitchAccumulator.Snapshot) -> String {
        let rate = snapshot.millisecondsPerSecond.map { String(format: "%.1f", $0) } ?? "—"
        return String(format: "累積hitch %.1f ms\n%@ ms/s\n落ちたフレーム %d\nスクロール %.1f秒", snapshot.hitches.hitchTime * 1000, rate, snapshot.hitches.droppedFrames, snapshot.duration)
    }
}
