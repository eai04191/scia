import SciaCore
import UIKit

extension UIViewController {
    /// デバッグメニューのボタン。デバッグ版と、Releaseで`DeveloperMode`をオンにしたときに出す。
    /// ビルド情報、開発用の機能の順に並べ、そのあとに`extraSections`を区切って並べる。
    func makeDebugMenuButton(extraSections: [UIMenuElement] = []) -> UIBarButtonItem {
        // メニューの見出しはタップできないため、ビルド情報はコピーする項目として出す。
        // 1行にまとめると長いブランチ名でcommitが切れるため、commitは2行目に分ける
        let buildInfo = UIAction(
            title: BuildInfo.current.branch,
            subtitle: "\(BuildInfo.current.version) @ \(BuildInfo.current.commit)",
            image: UIImage(systemName: "doc.on.doc")
        ) { _ in
            UIPasteboard.general.string = BuildInfo.current.text
        }
        let tools: [UIMenuElement] = [
            UIAction(title: "チューニング", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
                self?.presentTuningPanel()
            },
            UIAction(title: "コンポーネントカタログ", image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
                self?.presentComponentCatalog()
            },
            UIAction(title: "ベンチマーク", image: UIImage(systemName: "speedometer")) { [weak self] _ in
                self?.presentBenchmarks()
            },
            // シミュレーターやUIテストからも開けるよう、シェイクと同じ処理をメニューにも置く。
            UIAction(title: "違和感レポート", image: UIImage(systemName: "exclamationmark.bubble")) { [weak self] _ in
                guard let window = self?.view.window else { return }
                DiscomfortReportPresenter.present(in: window)
            },
            // オンとオフのチェックマークを、開くたびに今の状態で出す。
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let scene = self?.view.window?.windowScene else {
                    completion([])
                    return
                }
                let isShown = HitAreaOverlay.isShown(in: scene)
                completion([
                    UIAction(
                        title: "当たり判定を表示",
                        image: UIImage(systemName: "hand.tap"),
                        state: isShown ? .on : .off
                    ) { _ in
                        HitAreaOverlay.setShown(!isShown, in: scene)
                    },
                ])
            },
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let window = self?.view.window else {
                    completion([])
                    return
                }
                let overlay = ScrollHitchOverlay.view(in: window)
                let shown = overlay.map { !$0.isHidden } ?? false
                completion([
                    UIAction(title: ScrollHitchTexts.menuTitle, image: UIImage(systemName: "waveform.path"), state: shown ? .on : .off) { [weak window] _ in
                        guard let window else { return }
                        ScrollHitchOverlay.setShown(!shown, in: window)
                    },
                    UIAction(title: ScrollHitchTexts.resetTitle, image: UIImage(systemName: "arrow.counterclockwise"), attributes: overlay == nil ? .disabled : []) { [weak window] _ in
                        guard let window else { return }
                        ScrollHitchOverlay.view(in: window)?.reset()
                    },
                ])
            },
            UIDeferredMenuElement.uncached { completion in
                let developerMode = AppDependencies.developerMode
                completion([
                    UIAction(
                        title: "HDRの余地を表示",
                        image: UIImage(systemName: "sun.max"),
                        state: developerMode.showsEDRHeadroom ? .on : .off
                    ) { _ in
                        developerMode.showsEDRHeadroom.toggle()
                    },
                ])
            },
        ]
        let sections: [UIMenuElement] = [
            UIMenu(options: .displayInline, children: [buildInfo]),
            UIMenu(options: .displayInline, children: tools),
        ] + extraSections
        let item = UIBarButtonItem(image: UIImage(systemName: "ladybug"), menu: UIMenu(children: sections))
        item.accessibilityLabel = "デバッグメニュー"
        return item
    }
}

#if DEBUG
extension UIViewController {
    /// デバッグ版のメニューだけに並べる、画面ごとの検証用の操作と、アプリ全体で起こす操作。
    /// - Parameter screenActions: 画面ごとの検証用の操作。「この画面」の見出しの下に並べる。
    /// - Parameter faults: 障害を起こす項目。セッションの再読み込みにつながる画面でだけ渡す。
    /// - Parameter handle: `scia-debug://`と同じ操作をセッションで実行する。渡した画面でだけ、処理中のチップを出す項目を並べる。
    func makeDebugOnlyMenuSections(screenActions: [UIMenuElement] = [], faults: UIMenu? = nil, handle: (@MainActor (DebugURL) -> Void)? = nil) -> [UIMenuElement] {
        let appWide: [UIMenuElement] = (handle.map { handle in
            [
                // チップの列の動き（画面遷移の途中、オーバースクロールの途中）を、実機でもダウンロードを用意せずに確かめるため。
                UIAction(title: "処理中のチップを1分出す", image: UIImage(systemName: "hourglass")) { _ in
                    handle(.progressNotice(seconds: 60, title: nil))
                },
                // 添付ファイルの列や送信前に縮小する流れを、ピッカーで写真を選ばずに確かめるため。サーバーにアップロードする。
                UIMenu(title: "投稿欄に画像を添付", image: UIImage(systemName: "photo.on.rectangle"), children: (1...4).map { count in
                    UIAction(title: "\(count)枚") { _ in
                        handle(.compose(text: nil, mediaCount: count))
                    }
                }),
                // オンとオフのチェックマークを、開くたびに今の状態で出す。
                UIDeferredMenuElement.uncached { completion in
                    let isOn = DebugFaults.isHoldingArrivals
                    completion([
                        UIAction(
                            title: "新着を溜める",
                            subtitle: isOn ? "選び直すと、溜まった新着を挿入する" : "ホームと通知",
                            image: UIImage(systemName: "tray.full"),
                            state: isOn ? .on : .off
                        ) { _ in
                            handle(.holdArrivals(!isOn))
                        },
                    ])
                },
            ]
        } ?? []) + (faults.map { [$0] } ?? [])
        return [
            UIMenu(title: "この画面", options: .displayInline, children: screenActions),
            UIMenu(title: "アプリ全体", options: .displayInline, children: appWide),
        ]
    }
}
#endif
