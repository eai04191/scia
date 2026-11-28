@testable import SciaLintRules
import Testing

@Suite struct AppURLDocsTests {
    private let destination = """
    public enum SettingsPage: String {
        case display
        case globalAppearance = "global-appearance"
        case statusActions = "status-actions"
        /// 選ばずに中身を変える画面。どのプリセットかは画面が持つので、URLでは開かない。
        case presetEditor = "preset-editor"
    }
    extension AppDestination {
        func url(scheme: String) -> URL? {
            let (host, path, query): (String, String?, [(String, String)]) = switch self {
            case .settings(let page): ("settings", page?.rawValue, [])
            case .userDisplay(let acct): ("user-display", nil, [("acct", acct)])
            }
            return nil
        }
    }
    """
    private let groups = #"public static let unboundGroupIDs: [AppearanceGroup.ID] = ["row", "reactionGlow"]"#

    @Test func passesWhenEveryNameIsListed() {
        let docs = "`scia://settings`、`settings/display`、`global-appearance`、`<status|user>-actions`、`scia://user-display?acct=<ハンドル>`、`row`、`reactionGlow`"
        #expect(AppURLDocs.missingNames(destination: destination, groupSources: [groups], docs: docs).isEmpty)
    }

    /// 書き漏れた行き先、設定の画面、分類を挙げる。URLでは開かない画面は求めない。
    @Test func listsMissingNames() {
        let docs = "`scia://settings`、`display`"
        #expect(AppURLDocs.missingNames(destination: destination, groupSources: [groups], docs: docs) == [
            "scia://user-display", "settings/global-appearance", "settings/status-actions", "row", "reactionGlow",
        ])
    }
}
