import os
import SciaCore
import SwiftUI
import UIKit

/// 重ねて出すものの種類。`scia://`で開ける画面か、画面でないものか（docs/app-url.mdの「開ける画面」）。
/// 画面を出す入口（UIKitの`present(_:as:)`、`presentOnFrontmost(_:as:)`、`push(_:as:)`と、SwiftUIの`sheet(isPresented:as:)`、`sheet(item:as:)`、`popover(isPresented:as:)`、
/// `NavigationLink(as:)`、`NavigationLink(page:)`、`navigationDestination(item:as:)`）はどれもこれか`Pushed`を既定値なしで受け取り、
/// UIKitとSwiftUIの出し方をじかに呼ぶことは`make lint`の`screen_presentation`が止める。
/// 画面を足すときに、開く先（`AppDestination`）を足し忘れないようにするため。
enum Presented {
    /// `scia://`で開ける画面。開く先を持つ。
    case screen(AppDestination)
    /// 画面でないもの。アラート、共有シート、ピッカー、ブラウザー、ビューア、選んだ画像の切り抜きのように、続けている操作の一部として出すもの。
    case transient
}

private let logger = SciaLog.logger(category: "screen")

extension UIViewController {
    /// `controller`をこの画面に重ねて出す。
    func present(_ controller: UIViewController, as presented: Presented, animated: Bool = true, completion: (() -> Void)? = nil) {
        if case .screen(let destination) = presented {
            logger.info("present screen \(destination.logDescription, privacy: .public)")
        }
        // scialint:disable:next screen_presentation
        present(controller, animated: animated, completion: completion)
    }
}

extension UINavigationController {
    /// `controller`をこのナビゲーションにプッシュする。プッシュするものは、どれも開く先を持つ画面。
    func push(_ controller: UIViewController, as destination: AppDestination, animated: Bool = true) {
        logger.info("push screen \(destination.logDescription, privacy: .public)")
        // scialint:disable:next screen_presentation
        pushViewController(controller, animated: animated)
    }

    /// 一番下の画面を`controller`に差し替える。ほかの画面は残す。
    func replaceRoot(with controller: UIViewController, as destination: AppDestination) {
        logger.info("replace root screen \(destination.logDescription, privacy: .public)")
        // scialint:disable:next screen_presentation
        setViewControllers([controller] + viewControllers.dropFirst(), animated: false)
    }
}

/// SwiftUIのナビゲーションにプッシュする画面の種類。
enum Pushed {
    /// `scia://`で開ける画面。開く先を持つ。
    case screen(AppDestination)
    /// 開いている画面が持つ状態（比べている2つのプリセット、ツリーを作るたびに振り直す番号など）で中身が決まり、URLで表すと別のものになるので、`scia://`では開かない画面。
    /// `reason`にその理由を書く。
    case withoutURL(reason: String)

    fileprivate var logMessage: String {
        switch self {
        case .screen(let destination): "push screen \(destination.logDescription)"
        case .withoutURL: "push screen without url"
        }
    }
}

private extension Presented {
    var logMessage: String? {
        switch self {
        case .screen(let destination): "present screen \(destination.logDescription)"
        case .transient: nil
        }
    }
}

/// SwiftUIで出した画面を、UIKitの入口と同じくinfoのログに書く。プッシュした画面に戻ったときにまた書かないよう、最初に出たときだけ書く。
struct ScreenLog: ViewModifier {
    fileprivate let message: String?
    @State private var isLogged = false

    func body(content: Content) -> some View {
        content.onAppear {
            guard !isLogged, let message else { return }
            isLogged = true
            logger.info("\(message, privacy: .public)")
        }
    }
}

extension NavigationLink {
    /// 選択すると`destination`をプッシュする行。
    @MainActor
    init<Content: View>(as pushed: Pushed, @ViewBuilder destination: () -> Content, @ViewBuilder label: () -> Label) where Destination == ModifiedContent<Content, ScreenLog> {
        let content = destination().modifier(ScreenLog(message: pushed.logMessage))
        self.init(destination: { content }, label: label)
    }
}

extension NavigationLink where Label == Text {
    @MainActor
    init<Content: View>(_ title: String, as pushed: Pushed, @ViewBuilder destination: () -> Content) where Destination == ModifiedContent<Content, ScreenLog> {
        self.init(as: pushed, destination: destination) { Text(title) }
    }
}

extension NavigationLink where Destination == Never {
    /// 選択すると設定の画面`page`をプッシュする行。プッシュする画面は設定の画面（`SettingsView`）が作るので、開く先は`.settings(page)`に決まる。
    init(page: SettingsPage, @ViewBuilder label: () -> Label) {
        self.init(value: page, label: label)
    }
}

extension NavigationLink where Destination == Never, Label == Text {
    init(_ title: String, page: SettingsPage) {
        self.init(title, value: page)
    }
}

extension View {
    func sheet<Content: View>(isPresented: Binding<Bool>, as presented: Presented, @ViewBuilder content: @escaping () -> Content) -> some View {
        // scialint:disable:next screen_presentation
        sheet(isPresented: isPresented) {
            content().modifier(ScreenLog(message: presented.logMessage))
        }
    }

    func sheet<Item: Identifiable, Content: View>(item: Binding<Item?>, as presented: @escaping (Item) -> Presented, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        // scialint:disable:next screen_presentation
        sheet(item: item) { item in
            content(item).modifier(ScreenLog(message: presented(item).logMessage))
        }
    }

    func popover<Content: View>(isPresented: Binding<Bool>, as presented: Presented, @ViewBuilder content: @escaping () -> Content) -> some View {
        // scialint:disable:next screen_presentation
        popover(isPresented: isPresented) {
            content().modifier(ScreenLog(message: presented.logMessage))
        }
    }

    func navigationDestination<Item: Hashable, Content: View>(item: Binding<Item?>, as pushed: @escaping (Item) -> Pushed, @ViewBuilder destination: @escaping (Item) -> Content) -> some View {
        // scialint:disable:next screen_presentation
        navigationDestination(item: item) { item in
            destination(item).modifier(ScreenLog(message: pushed(item).logMessage))
        }
    }

    /// 設定の画面（`SettingsView`）の`navigationDestination(for: SettingsPage.self)`がプッシュした画面を、ログに書く。
    func settingsPageLog(_ page: SettingsPage) -> some View {
        modifier(ScreenLog(message: Pushed.screen(.settings(page)).logMessage))
    }
}
