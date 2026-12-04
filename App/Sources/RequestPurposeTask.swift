import SciaCore
import SwiftUI

// 裸の`.task`を止める規則（`task_without_request_purpose`）の代わりに使う入口なので、ここだけは裸の`.task`で書く。
// scialint:disable task_without_request_purpose

extension View {
    /// `.task`を、通信の目的を`purpose`として指定して開始する。所有者（`TaskScope`）を通らずに開始する処理は、裸の`.task`ではなくこれで開始する。
    func task(_ purpose: RequestPurpose, operation: @escaping @MainActor () async -> Void) -> some View {
        task {
            await RequestPurpose.$current.withValue(purpose) {
                await operation()
            }
        }
    }

    /// `id`が変わるたびに再開する`.task`を、通信の目的を`purpose`として指定して開始する。
    func task<ID: Equatable>(_ purpose: RequestPurpose, id: ID, operation: @escaping @MainActor () async -> Void) -> some View {
        task(id: id) {
            await RequestPurpose.$current.withValue(purpose) {
                await operation()
            }
        }
    }

    /// 通信を行わない`.task`を開始する。中で通信を行うと、目的が指定されていない通信として失敗する。
    func task(_: WithoutRequests, operation: @escaping @MainActor () async -> Void) -> some View {
        task {
            await RequestPurpose.$current.withValue(nil) {
                await operation()
            }
        }
    }

    /// `id`が変わるたびに始め直す、通信を送らない`.task`を始める。
    func task<ID: Equatable>(_: WithoutRequests, id: ID, operation: @escaping @MainActor () async -> Void) -> some View {
        task(id: id) {
            await RequestPurpose.$current.withValue(nil) {
                await operation()
            }
        }
    }
}

// scialint:enable task_without_request_purpose
