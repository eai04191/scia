import Foundation

/// 「外観」の「通知」の項目のリスト。値は「外観」の「投稿」と同じく`AppSettings`が持ち、範囲の決め方も`AppearanceCatalog`に揃える。
///
/// 通知タイムラインに表示されるメンションなどの投稿は通常の投稿として扱い、投稿のコンポーネントは「外観」の「投稿」で決める。ここには通知固有のコンポーネント
/// （誰が何をしたかの行、種類のアイコン、まとめた通知のアバター、お気に入りやブーストで再掲する投稿の簡略表示）だけを置く。
/// アバターの列の幅は「外観」の「投稿」に従う。行の余白は、通知の行の値で決める。
/// 文字の大きさは、投稿の本文の文字との差で決める。
public enum NotificationAppearanceCatalog {
    // MARK: 行の余白
    // 既定値は、投稿の行の余白と同じにする。通知に出る投稿（メンションなど）の行は、投稿の行の余白を使う。

    public static let rowPaddingTop = AppearanceValue(id: "notification.rowPaddingTop", title: String(localized: "上の余白", bundle: .module), range: 0...100, step: 1, spacing: .s4)
    public static let rowPaddingBottom = AppearanceValue(id: "notification.rowPaddingBottom", title: String(localized: "下の余白", bundle: .module), range: 0...100, step: 1, spacing: .s4)
    public static let rowPaddingLeading = AppearanceValue(id: "notification.rowPaddingLeading", title: String(localized: "左の余白", bundle: .module), range: 0...100, step: 1, defaultValue: 16, role: .free)
    public static let rowPaddingTrailing = AppearanceValue(id: "notification.rowPaddingTrailing", title: String(localized: "右の余白", bundle: .module), range: 0...100, step: 1, defaultValue: 16, role: .free)
    /// 通知の行の余白の4辺。
    public static let rowPadding = AppearancePaddingBox(contentTitle: String(localized: "通知", bundle: .module), top: rowPaddingTop, leading: rowPaddingLeading, bottom: rowPaddingBottom, trailing: rowPaddingTrailing)
    public static let paddingBoxes = [rowPadding]

    // MARK: まとめた通知

    /// まとめた通知で、誰が何をしたかの行の上に並べるアバターの一辺。
    public static let groupAvatarSize = AppearanceValue(id: "notification.groupAvatarSize", title: String(localized: "アバターの大きさ", bundle: .module), range: 0...200, step: 1, defaultValue: 28, role: .free)
    /// まとめた通知で、並べるアバター同士の間隔。
    public static let groupAvatarSpacing = AppearanceValue(id: "notification.groupAvatarSpacing", title: String(localized: "アバター同士の間隔", bundle: .module), range: 0...100, step: 1, spacing: .s1)

    // MARK: 誰が何をしたかの行
    /// 名前の前に差し込むアバターの一辺。投稿のコンテキストのアバターと同じく、文字の大きさでは変えない。
    public static let headerAvatarSize = AppearanceValue(id: "notification.headerAvatarSize", title: String(localized: "名前の前のアバターの大きさ", bundle: .module), range: 0...200, step: 1, defaultValue: 18, role: .free)
    /// 名前の前に差し込むアバターと、名前の間隔。
    public static let headerAvatarNameSpacing = AppearanceValue(id: "notification.headerAvatarNameSpacing", title: String(localized: "名前の前のアバターと名前の間隔", bundle: .module), range: 0...100, step: 1, spacing: .s1)

    // MARK: 種類のアイコン

    /// 通知の種類を示すアイコンの大きさ。文字と同じく本文との差で持ち、iPhoneの文字サイズで一緒に大きくなる。メンションなどの通知のコンテキストのアイコンも同じ大きさにする。
    public static let symbolText = AppearanceValue(id: "notification.text.symbol", title: String(localized: "大きさ", bundle: .module), range: -40...40, step: 1, defaultValue: 2, unit: .textOffset)
    /// 通知の種類を示すアイコンとテキスト列の間隔。アイコンはアバター列の右端に揃えず、テキスト列からこの幅だけ離して配置する。
    /// メンションなどの通知のコンテキストのアイコンも同じ幅で置き、通知のタイムラインのアイコンを縦に揃える。
    public static let symbolSpacing = AppearanceValue(id: "notification.symbolSpacing", title: String(localized: "文字の列との間隔", bundle: .module), range: 0...100, step: 1, spacing: .s1)

    // MARK: 再掲する投稿
    /// 再掲する投稿の添付ファイルを1列に並べるサムネイルの一辺。行の幅に収まらない分は横にスクロールして見せる。
    public static let quotedThumbnailSize = AppearanceValue(id: "notification.quotedThumbnailSize", title: String(localized: "サムネイルの大きさ", bundle: .module), range: 0...200, step: 1, defaultValue: 40, role: .free)
    /// 1列に並べるサムネイル同士のgap。
    public static let quotedThumbnailSpacing = AppearanceValue(id: "notification.quotedThumbnailSpacing", title: String(localized: "サムネイル同士の間隔", bundle: .module), range: 0...100, step: 1, spacing: .s1)

    /// 通知の行の上から下への順で並べる。IDは`scia://settings/notification-appearance/<ID>`でグループの画面を開くときの名前。
    /// テキストの項目は`AppearanceTexts`の宣言から作り、ここには持たない。
    public static let groups: [AppearanceGroup] = [
        AppearanceGroup(id: "group", title: String(localized: "まとめた通知", bundle: .module), values: [groupAvatarSize, groupAvatarSpacing]),
        AppearanceGroup(id: "header", title: String(localized: "誰が何をしたかの行", bundle: .module), values: [headerAvatarSize, headerAvatarNameSpacing]),
        AppearanceGroup(id: "symbol", title: String(localized: "種類のアイコン", bundle: .module), values: [symbolText, symbolSpacing]),
        AppearanceGroup(id: "account", title: String(localized: "フォローなどのハンドル", bundle: .module), values: []),
        AppearanceGroup(id: "quoted", title: String(localized: "お気に入りやブーストで再掲する投稿", bundle: .module), values: [quotedThumbnailSize, quotedThumbnailSpacing]),
        AppearanceGroup(id: "context", title: String(localized: "メンションなどのコンテキスト", bundle: .module), values: []),
        AppearanceGroup(id: "row", title: String(localized: "余白", bundle: .module), values: [rowPaddingTop, rowPaddingBottom, rowPaddingLeading, rowPaddingTrailing]),
    ]

    /// 「外観」の「通知」の数値の項目。テキストの項目を含む。
    public static let values: [AppearanceValue] = AppearanceTexts.notification.flatMap(\.values) + groups.flatMap(\.values)
}
