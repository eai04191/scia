/// 視覚的なgapの段階（S1 < S2 < S3 < S4）。関連が近い要素ほど狭くする。文字のgapは字面（em枠）基準で測る。
/// 「外観」の「投稿」および「通知」のgap既定値と固定余白は、役割に応じた段階から決定する。組み込みのプリセットでは、gapは段ごとの長さだけを変える。
public enum SpacingScale {
    /// 段階の基本単位。
    public static let unit: Double = 4

    public enum Level: Int, CaseIterable, Sendable, Hashable {
        /// 単一パーツ内の間隔、および並んだ同種の小パーツ（サムネイル、アバター、リアクションボタン）間の間隔。
        case s1 = 1
        /// 同一グループ内のパーツ間（名前行と本文、段落間、縦並びの選択肢など）およびカードの内側余白。
        case s2
        /// グループ間の間隔（本文とメディア、リンクカード、投票、アクションバーなど）。
        case s3
        /// 行の外周の余白。
        case s4

        /// 基本単位を`unit`としたときの長さ。
        public func value(unit: Double = SpacingScale.unit) -> Double {
            unit * Double(rawValue)
        }
    }

    public static let s1 = Level.s1.value()
    public static let s2 = Level.s2.value()
    public static let s3 = Level.s3.value()
    public static let s4 = Level.s4.value()
}
