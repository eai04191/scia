import SwiftUI
import UIKit

/// 「操作の状況」で投稿を選択したときに、閉じずに残す画面。`UIHostingController`で出すSwiftUIの画面にも付ける。
/// 決めるか送るまで反映しないものを、選んだり書いたりしている途中の画面で、閉じるとそれを失う。
/// 書きかけがあって`isModalInPresentation`を立てている画面と、検索の文字を打っている画面は、付けなくても残る。
/// 失うものがある間だけ残すSwiftUIの画面には、代わりに`staysForSelectedStatus(while:)`を付ける。
protocol StaysForSelectedStatus {}

extension UIHostingController: StaysForSelectedStatus where Content: StaysForSelectedStatus {}

extension ScheduleDateSheet: StaysForSelectedStatus {}

/// コメントを書くまでは`isModalInPresentation`を立てないが、閉じると選んだ理由とルールを失う。
extension ReportView: StaysForSelectedStatus {}

extension PostCrashReportView: StaysForSelectedStatus {}

/// 投稿する前に答えを待っている。閉じると、投稿をやめたことになる。
extension ExtendedURLView: StaysForSelectedStatus {}

/// 追加の行に打ちかけたハッシュタグは、足すまで`isModalInPresentation`に入らない。
extension ProfileEditViewController: StaysForSelectedStatus {}

/// 共有先の画面で書いているものは、アプリからは見えない。
extension UIActivityViewController: StaysForSelectedStatus {}

extension View {
    /// `hasSomethingToLose`の間だけ、「操作の状況」で投稿を選択したときに、このビューのある画面を閉じずに残す。
    /// `interactiveDismissDisabled`と違い、下へのスワイプでは閉じられ、共有で投稿欄に入れるときも閉じる。
    func staysForSelectedStatus(while hasSomethingToLose: Bool) -> some View {
        background(SelectedStatusStay(isActive: hasSomethingToLose))
    }
}

// 中身を持たない背景用UIViewで、親の提案サイズに従うためsizeThatFitsは不要
// scialint:disable:next uiview_representable_without_size_that_fits
private struct SelectedStatusStay: UIViewRepresentable {
    final class Marker: UIView {
        var isActive = false
    }

    let isActive: Bool

    func makeUIView(context: Context) -> Marker {
        let marker = Marker()
        marker.isUserInteractionEnabled = false
        return marker
    }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.isActive = isActive
    }
}

extension UIViewController {
    /// 「操作の状況」で投稿を選択したときに残す画面のうち、いちばん手前のもの。なければnil。
    /// タブのすぐ上から続けて重なっている、後ろの画面を触りながら使うシートも残す。投稿欄の絵文字ピッカーとメディアを選ぶシートは、閉じると、書いている途中の投稿欄も折りたたまれるため。
    var frontmostStayingForSelectedStatus: UIViewController? {
        let screens = presentedScreens
        let companion = screens.prefix { $0.isUsedWithScreenBehind }.last
        return screens.last { $0 === companion || $0.staysForSelectedStatus }
    }

    /// 後ろの画面を暗くせず、触れるままにしているシートか。高さの狭い画面（iPhoneの横向き）では、どの段でも全画面で出るので違う。
    var leavesScreenBehindUndimmed: Bool {
        guard traitCollection.verticalSizeClass != .compact, let sheet = sheetPresentationController, let undimmed = sheet.largestUndimmedDetentIdentifier else { return false }
        return sheet.selectedDetentIdentifier == undimmed
    }

    /// 後ろの画面を触りながら使うシートか。広げて後ろを隠している間も含める。
    private var isUsedWithScreenBehind: Bool {
        self is InAppBrowserSheet || sheetPresentationController?.largestUndimmedDetentIdentifier != nil
    }

    private var staysForSelectedStatus: Bool {
        self is any StaysForSelectedStatus || isModalInPresentation || viewIfLoaded?.hasUnappliedInput == true || children.contains { $0.staysForSelectedStatus }
    }
}

private extension UIView {
    /// 打った文字の残っている検索欄か、`staysForSelectedStatus(while:)`で残すと示したビューがあるか。
    var hasUnappliedInput: Bool {
        (self as? UISearchTextField)?.hasText == true || (self as? SelectedStatusStay.Marker)?.isActive == true || subviews.contains { $0.hasUnappliedInput }
    }
}
