import SciaCore
import UIKit
@testable import Scia

/// テストで、行の余白や文字の列の位置を、タイムラインと同じ読む型を通して求める。
extension AppSettings {
    private var renderValues: PostRenderSettings.Values { PostRenderSettings(settings: self).read() }

    var rowMargins: NSDirectionalEdgeInsets { renderValues.rowMargins }
    var textColumnLeading: CGFloat { renderValues.textColumnLeading }
    var postSeparatorLeading: CGFloat { renderValues.postSeparatorLeading }
}
