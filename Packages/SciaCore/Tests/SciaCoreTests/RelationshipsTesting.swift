import SciaTesting
import Synchronization
@testable import SciaCore

/// 自分とほかの人との関係を持つサーバー。応答の中身は届いた時点の関係で作り、門で遅らせるのは返すのだけ。
final class RelationshipServer: Sendable {
    struct Failure: Error {}

    private struct State {
        var relationships: [String: Relationship] = [:]
        /// 関係を返さない人（凍結など）。
        var missing: Set<String> = []
        /// フォローするとリクエストになる人。
        var locked: Set<String> = []
        /// 変更の応答を、開くまで止める門。変更の種類ごと。
        var sendGates: [UserRelationChange: Gate] = [:]
        var loadGate: Gate?
        var refused: Set<UserRelationChange> = []
        /// 変更は受け付けて、そのあとの関係の読み込みに失敗する。
        var failsReadingBack = false
        /// 失敗させる、残りの読み込みの回数。
        var failingLoads = 0
        var log: [String] = []
    }

    private let state = Mutex(State())

    init(_ relationships: Relationship...) {
        relationships.forEach(relate)
    }

    /// 変更が届いた（`→`）のと、応答を返した（`←`）のを、起きた順に並べたもの。関係の読み込みは、まとめて求められた人を書く。
    var log: [String] { state.withLock { $0.log } }
    var loads: [String] { log.filter { $0.hasPrefix("読む") } }
    var sent: [String] { log.filter { $0.hasPrefix("→") } }

    func relate(_ relationship: Relationship) { state.withLock { $0.relationships[relationship.id] = relationship } }
    func hide(_ id: String) { state.withLock { _ = $0.missing.insert(id) } }
    func lock(_ id: String) { state.withLock { _ = $0.locked.insert(id) } }
    func hold(_ change: UserRelationChange, _ gate: Gate) { state.withLock { $0.sendGates[change] = gate } }
    func holdLoads(_ gate: Gate?) { state.withLock { $0.loadGate = gate } }
    func refuse(_ change: UserRelationChange) { state.withLock { _ = $0.refused.insert(change) } }
    func failReadingBack() { state.withLock { $0.failsReadingBack = true } }
    func failLoads(times: Int = .max) { state.withLock { $0.failingLoads = times } }

    var api: AccountRelationships.API {
        AccountRelationships.API(load: { try await self.load($0) }, send: { try await self.send($0, to: $1) })
    }

    private func load(_ ids: [String]) async throws -> [Relationship] {
        let (gate, loaded, fails) = state.withLock { state in
            state.log.append("読む \(ids.joined(separator: ","))")
            let fails = state.failingLoads > 0
            if fails { state.failingLoads -= 1 }
            return (state.loadGate, ids.filter { !state.missing.contains($0) }.map { state.relationships[$0] ?? Relationship(id: $0) }, fails)
        }
        try await gate?.wait()
        if fails { throw Failure() }
        return loaded
    }

    private func send(_ change: UserRelationChange, to id: String) async throws -> Relationship {
        let (gate, result): (Gate?, Result<Relationship, any Error>) = state.withLock { state in
            state.log.append("→\(change) \(id)")
            guard !state.refused.contains(change) else { return (state.sendGates[change], .failure(Failure())) }
            let changed = Self.applying(change, to: state.relationships[id] ?? Relationship(id: id), isLocked: state.locked.contains(id))
            state.relationships[id] = changed
            return (state.sendGates[change], state.failsReadingBack ? .failure(RelationChangeAppliedError(underlying: Failure())) : .success(changed))
        }
        try await gate?.wait()
        state.withLock { $0.log.append("←\(change) \(id)") }
        return try result.get()
    }

    private static func applying(_ change: UserRelationChange, to old: Relationship, isLocked: Bool) -> Relationship {
        let (following, requested): (Bool, Bool) = switch change {
        case .follow: (!isLocked, isLocked)
        case .unfollow, .cancelFollowRequest, .block, .blockDomain: (false, false)
        default: (old.following, old.requested)
        }
        let muting: Bool = switch change {
        case .mute: true
        case .unmute: false
        default: old.muting
        }
        let blocking: Bool = switch change {
        case .block: true
        case .unblock: false
        default: old.blocking
        }
        let domainBlocking: Bool = switch change {
        case .blockDomain: true
        case .unblockDomain: false
        default: old.domainBlocking
        }
        return Relationship(id: old.id, following: following, requested: requested, blocking: blocking, muting: muting, mutingNotifications: muting, domainBlocking: domainBlocking)
    }
}
