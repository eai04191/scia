import Foundation

/// 新着が届く経路の状態（ストリーミングの接続、補完、新着の速さ）を持ち、表示先（`StreamingStatusDisplay`）に渡す。
/// あとからつないだ表示先にも、今の状態を渡す。
@MainActor
final class StreamingStatusPresenter {
    weak var display: (any StreamingStatusDisplay)? {
        didSet {
            guard let display, display !== oldValue else { return }
            display.setState(connection)
            display.setCatchUp(catchUp)
            display.setArrivalRate(arrivalRate)
        }
    }
    private var connection: ConnectionDiagnostics.StreamingState?
    /// 切断中の行を取得する補完の状態。
    private(set) var catchUp = CatchUpStatus()
    /// ストリーミングで届く新着の受信レート。
    private var arrivalRate = ArrivalRate()

    func setConnection(_ state: ConnectionDiagnostics.StreamingState?) {
        connection = state
        display?.setState(state)
    }

    func updateCatchUp(_ change: (inout CatchUpStatus) -> Void) {
        change(&catchUp)
        display?.setCatchUp(catchUp)
    }

    func recordArrival(at date: Date) {
        arrivalRate.record(at: date)
        display?.setArrivalRate(arrivalRate)
    }
}
