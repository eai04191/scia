import SwiftSyntax

extension Rule {
    // バックグラウンドに移行した通知を送ったままにすると、UIKitがSwiftUIのスプリングアニメーションを止めたままにし、あとに走るテストのアニメーションが終わらなくなる。
    static let backgroundNotificationInTest = Rule(
        id: "background_notification_in_test",
        message: "テストでバックグラウンド状態を作るときは、whileInBackgroundで囲み、終えたら戻った通知を投げさせる",
        appliesTo: { $0.hasPrefix("AppTests/") },
        find: { tree in
            tree.all(MemberAccessExprSyntax.self)
                .filter { $0.declName.baseName.text == "didEnterBackgroundNotification" }
                .map(\.positionAfterSkippingLeadingTrivia)
        }
    )
}
