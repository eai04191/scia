import Foundation
import SciaCore
import SciaTesting
import Testing

/// 人との関係を出す画面を、別のUIが自分で作るときの使い方。公開しているAPIだけで作れることも確かめるので、`@testable`を付けない。決まりはdocs/other-ui.mdの「アカウント1つ分」にある。
@MainActor
@Suite(.scratch)
struct RelationshipScreenTests {
    /// 1人ずつにフォローのボタンを出す、人のリスト。
    @MainActor
    private final class PeopleList {
        struct FollowButton: Equatable {
            let isFollowing: Bool
            let isEnabled: Bool
        }

        private(set) var buttons: [String: FollowButton] = [:]
        private var known: [String: Relationship] = [:]
        private let ids: [String]
        private let relationships: AccountRelationships

        init(_ ids: [String], _ relationships: AccountRelationships) {
            self.ids = ids
            self.relationships = relationships
            relationships.addListener(owner: self, showing: { [weak self] in self?.ids ?? [] }) { [weak self] event in
                switch event {
                case .updated(let relationship):
                    self?.known[relationship.id] = relationship
                    self?.draw(relationship.id)
                case .sendingChanged(let id):
                    self?.draw(id)
                case .followChanged, .settled, .endorsementsChanged, .domainChanged:
                    break
                }
            }
            ids.forEach(draw)
        }

        private func draw(_ id: String) {
            guard ids.contains(id) else { return }
            buttons[id] = FollowButton(
                isFollowing: known[id]?.following == true,
                isEnabled: !relationships.changesBeingSent(to: id).contains(where: \.changesFollow)
            )
        }
    }

    /// ほかの画面で選択したフォローの応答を待つ間は、リストに並べたその人のボタンも選択できなくなる。断られても、応答が届いたら、また選択できるようになる。
    @Test(arguments: [true, false])
    func followButtonWaitsForChangeFromElsewhere(isAccepted: Bool) async throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let followed = try encoder.encode(Relationship(id: "2", following: true))
        let gate = Gate()
        let session = AccountSession.testing(transport: RoutedTransport { _ in
            try await gate.wait()
            return isAccepted ? (200, followed) : (422, Data(#"{"error":"断る理由"}"#.utf8))
        })
        defer { session.close() }
        let list = PeopleList(["2", "3"], session.relationships)
        let idle = PeopleList.FollowButton(isFollowing: false, isEnabled: true)
        #expect(list.buttons == ["2": idle, "3": idle])

        let change = Task { try await session.relationships.send(.follow, to: "2") }
        try await waitUntil { gate.waiterCount == 1 }
        #expect(list.buttons == ["2": PeopleList.FollowButton(isFollowing: false, isEnabled: false), "3": idle])
        gate.open()
        let isSent = (try? await change.value) != nil

        #expect(isSent == isAccepted)
        #expect(list.buttons == ["2": PeopleList.FollowButton(isFollowing: isAccepted, isEnabled: true), "3": idle])
    }
}
