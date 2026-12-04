import SciaCore
import SwiftUI
import UIKit

/// ホームの上に出す、アプリ内のSafariの高さを決めるシート。シートの上端そのものをスライダーにし、グラバーをドラッグして止めた位置を高さにする。
/// 上に空ける長さの刻み（`InAppBrowserHeight.step`）ごとにデテント（高さの段階）を並べ、ドラッグした位置にいちばん近いデテントで止める。いちばん下は最小化した高さ。
/// 全画面のデテントは並べない。並べると、iOS 26のシミュレーターではシートが画面の下と左右の端に付いた形になり、アプリ内のSafariと見え方が合わなくなったため。
/// 最初から全画面で開くかは、シートの中のスイッチで決める。
/// デテントはアプリ内のSafariと同じ式と同じ元の高さで決めるので、止めたシートの上に、リンクを開いたときと同じだけホームが見える。
/// 形はアプリ内のSafariのシートに寄せ、上部のバーにタイトルと完了ボタンを置く。
final class InAppBrowserHeightSheet: UIHostingController<InAppBrowserHeightChoices>, UISheetPresentationControllerDelegate {
    private let settings: AppSettings
    private let tuning: TuningStore
    /// 出したウィンドウ。アプリ内のSafariと同じく、デテントを決めるたびに、このウィンドウのセーフエリア内の高さから算出する。
    private weak var window: UIWindow?
    /// デテントとして並べた上部の余白長。ウィンドウで決められる範囲で決まり、ウィンドウサイズが変わったら再構成する。
    private var spaces: [Double] = []
    /// シートが画面の下から覆っている高さが変わったときに呼ぶ。表示時、デテント変更時、クローズ時（0）に呼ぶ。
    var onObscuredHeightChange: ((CGFloat) -> Void)? {
        didSet { reportObscuredHeight() }
    }

    /// - Parameters:
    ///   - window: 出すウィンドウ。アプリ内のSafariと同じく、ウィンドウのセーフエリア内の高さからデテントを決める。
    ///   - onClose: 完了ボタンを選択したときに呼ぶ。閉じる処理は呼び出し側で行う。
    init(settings: AppSettings, tuning: TuningStore = AppDependencies.tuning, window: UIWindow, onClose: @escaping () -> Void) {
        self.settings = settings
        self.tuning = tuning
        self.window = window
        super.init(rootView: InAppBrowserHeightChoices(settings: settings, onClose: onClose))
        modalPresentationStyle = .pageSheet
        // 閉じたあとに設定へ戻すので、スワイプで閉じさせず、完了のボタンを通す。
        isModalInPresentation = true
        if let sheet = sheetPresentationController {
            arrangeDetents(of: sheet)
            sheet.prefersGrabberVisible = true
            // コンテンツのスクロールでシートを拡大しない。拡大すると高さを決める操作になって保存した高さが変わるため、高さはグラバーをドラッグしたときだけ変える。
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
            sheet.delegate = self
        }
        followSelection()
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func identifier(of space: Double) -> UISheetPresentationController.Detent.Identifier {
        .init("net.mizle.scia.inAppBrowserHeight.\(Int(space))")
    }

    /// 最小化した高さ。ミディアムサイズの下限。
    private var minimum: Double {
        tuning.value(of: TuningCatalog.inAppBrowserCollapsedHeight)
    }

    /// ウィンドウで設定可能な長さごとにデテントを並べ、設定の高さのデテントを選ぶ。デテントは低い順に並べる仕様のため、上に空ける長さが長い順に並べる。
    private func arrangeDetents(of sheet: UISheetPresentationController) {
        guard let window else { return }
        spaces = InAppBrowserHeight.selectableSpaces(available: Double(window.safeAreaHeight), minimum: minimum)
        sheet.detents = spaces.reversed().map { space in
            .custom(identifier: Self.identifier(of: space)) { [weak self] context in
                self?.height(spaceAbove: space, in: context)
            }
        }
        sheet.selectedDetentIdentifier = Self.identifier(of: selectableHeight.spaceAbove)
        // アプリ内のSafariと同じく、後ろを暗くせず、ホームを触れるままにする。
        sheet.largestUndimmedDetentIdentifier = spaces.first.map(Self.identifier(of:))
    }

    /// デテントの高さ。再構成までの間にウィンドウサイズが変わって設定不能になったデテントはnilを返して除外する。
    private func height(spaceAbove space: Double, in context: any UISheetPresentationControllerDetentResolutionContext) -> CGFloat? {
        guard let window else { return nil }
        let available = Double(window.safeAreaHeight)
        guard InAppBrowserHeight.selectableSpaces(available: available, minimum: minimum).contains(space) else { return nil }
        return min(CGFloat(InAppBrowserHeight(spaceAbove: space).sheetHeight(available: available, minimum: minimum)), context.maximumDetentValue)
    }

    /// 設定された高さを、このウィンドウで設定可能な範囲にクランプしたもの。ほかの端末で決めた長さが、このウィンドウでは引ききれない場合に補正する。
    private var selectableHeight: InAppBrowserHeight {
        guard let window else { return settings.inAppBrowserHeight }
        return settings.inAppBrowserHeight.clamped(available: Double(window.safeAreaHeight), minimum: minimum)
    }

    /// 「標準に戻す」を選択したら、そのデテントへ動かす。
    private func followSelection() {
        withObservationTracking {
            _ = settings.inAppBrowserHeight
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor in
                guard let self, let sheet = self.sheetPresentationController else { return }
                let identifier = Self.identifier(of: self.selectableHeight.spaceAbove)
                if sheet.selectedDetentIdentifier != identifier {
                    sheet.animateChanges { sheet.selectedDetentIdentifier = identifier }
                    self.reportObscuredHeight()
                }
                self.followSelection()
            }
        }
    }

    /// グラバーをドラッグしてデテントを切り替えたら、その高さを設定に反映する。
    func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ sheet: UISheetPresentationController) {
        if let space = spaces.first(where: { Self.identifier(of: $0) == sheet.selectedDetentIdentifier }) {
            settings.inAppBrowserHeight = InAppBrowserHeight(spaceAbove: space)
        }
        reportObscuredHeight()
    }

    /// 完了ボタンのほか、ほかの画面を開くためにまとめて閉じたときも、覆う高さが0になったことを通知する。
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onObscuredHeightChange?(0)
    }

    /// ウィンドウサイズが変わると設定可能な長さも変わるため、デテントを再構成し、覆う高さを再通知する。
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self, let sheet = sheetPresentationController else { return }
            sheet.animateChanges { self.arrangeDetents(of: sheet) }
            reportObscuredHeight()
        }
    }

    /// デテントの高さはセーフエリア内の高さであるため、アプリ内のSafariと同じく、下部のセーフエリア分を加算して通知する。
    private func reportObscuredHeight() {
        guard let window, !isBeingDismissed else { return }
        onObscuredHeightChange?(CGFloat(selectableHeight.sheetHeight(available: Double(window.safeAreaHeight), minimum: minimum)) + window.safeAreaInsets.bottom)
    }
}

/// シートの中身。高さはシートの上端で決めるので、中には今の値と、最初から全画面で開くスイッチ、標準に戻すボタン、説明を置く。
/// どれもシートの上から並べるので、シートの高さを変えても位置は動かない。
struct InAppBrowserHeightChoices: View {
    @Bindable var settings: AppSettings
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(SettingsTexts.InAppBrowserHeight.topInset, value: settings.inAppBrowserHeight.title)
                    Button(SettingsTexts.InAppBrowserHeight.reset) { settings.inAppBrowserHeight = .standard }
                        .disabled(settings.inAppBrowserHeight == .standard)
                } footer: {
                    Text(SettingsTexts.InAppBrowserHeight.footer)
                }
                Section {
                    Toggle(SettingsTexts.InAppBrowserHeight.opensFullScreen, isOn: $settings.opensInAppBrowserFullScreen)
                }
            }
            // アプリ内のSafariのシートと同じく、後ろのホームを透かさない。透けると、シートの上に見える量が分かりにくい。
            // シートの背景は塗り替えず、中身を塗る。背景を塗り替えると、シートのフチと影まで消え、白いリストに溶けてシートに見えないため。
            .background(Color(uiColor: .systemBackground))
            // アプリ内のSafariのシートと同じく、上部のバーとコンテンツの間に区切り線を引く。
            .safeAreaInset(edge: .top, spacing: 0) { Divider() }
            .navigationTitle(SettingsTexts.InAppBrowserHeight.title)
            .navigationBarTitleDisplayMode(.inline)
            .presetEditingSubtitle(settings)
            .toolbar {
                // ドラッグして決めた高さを確定して閉じるため、キャンセルの×ではなく、確定のチェックマークにする。
                ToolbarItem(placement: .confirmationAction) {
                    Button(SettingsTexts.done, systemImage: "checkmark", action: onClose)
                }
            }
        }
    }
}
