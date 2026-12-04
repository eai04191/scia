import Observation
import SciaCore
import UIKit

/// タブに置いたプロフィールで、アイコンの代わりに出すその人のアバター。決まりはdocs/tabs.mdの「プロフィール」にある。
/// 読んだアバターをアカウントのIDごとに持ち、描くたびに、今のアバターの形の設定で切り抜く。
@MainActor
@Observable
final class ProfileTabIcons {
    struct Icon {
        /// タブバーと切り替えタブのアイコン。
        let tab: UIImage
        /// 選んでいるときのタブのアイコン。元の色のまま描く画像には選んだ色が付かないため、選んだ色の縁を付ける。
        let selectedTab: UIImage
        /// 見出しのメニューと、設定の並びのアイコン。
        let menu: UIImage
    }

    /// タブバーのアイコンの一辺。タブバーはアイコンを描く大きさを公開していないため、並ぶアイコンと大きさがそろって見える値にした。
    static let tabSide: CGFloat = 28
    /// 選んでいるときの縁の太さ。
    private static let ringWidth: CGFloat = 2

    /// 読むアバターの一辺。大きいほうに合わせて読み、小さいほうは縮めて描く。
    static var loadSide: CGFloat {
        max(tabSide, AvatarIcon.menuSide)
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var avatars: [String: UIImage] = [:]
    @ObservationIgnored private var sources: [String: URL] = [:]
    /// アバターが変わるたびに増える。設定の並びは、これが変わったら行を再描画する。
    private(set) var revision = 0
    /// アバターが変わったとき。届いたときと、アバターの形の設定を変えたとき。アクセントカラーで変わる縁は、タブバーが再選択を監視して再描画させる。
    @ObservationIgnored var onChange: (() -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
        observeAppearance()
    }

    func prepareAvatar(forAccountID id: String, source: URL?) {
        guard sources[id] != source else { return }
        sources[id] = source
        if avatars.removeValue(forKey: id) != nil { changed() }
    }

    func setAvatar(_ avatar: UIImage, forAccountID id: String) {
        avatars[id] = avatar
        changed()
    }

    /// 並びから外したプロフィールのアバターを捨てる。
    func removeAvatars(except accountIDs: Set<String>) {
        sources = sources.filter { accountIDs.contains($0.key) }
        let kept = avatars.filter { accountIDs.contains($0.key) }
        guard kept.count != avatars.count else { return }
        avatars = kept
        changed()
    }

    /// 項目のアバターを読んであるか。
    func hasAvatar(for item: TabItem) -> Bool {
        guard case .profile(let accountID, _, _) = item else { return false }
        return avatars[accountID] != nil
    }

    private func changed() {
        revision += 1
        onChange?()
    }

    /// 項目に出すアバター。プロフィールでないか、アバターをまだ読んでいなければnil。
    func icon(for item: TabItem) -> Icon? {
        guard case .profile(let accountID, _, _) = item, let avatar = avatars[accountID] else { return nil }
        let appearance = settings.global.avatar
        guard let tab = AvatarIcon.image(avatar, side: Self.tabSide, appearance: appearance),
              let selectedTab = Self.ringed(avatar, appearance: appearance, color: settings.accentColor.uiColor),
              let menu = AvatarIcon.image(avatar, side: AvatarIcon.menuSide, appearance: appearance) else { return nil }
        return Icon(tab: tab, selectedTab: selectedTab, menu: menu)
    }

    /// 縁の内側にアバターを縮めて置き、`color`の縁で囲む。大きさは選んでいないときと同じにし、選んでもタブの中身がずれないようにする。
    /// 画像に描き込むので、ビューのティントカラーを引き継ぐ`UIColor.tintColor`では描けない。アクセントカラーの設定の色を渡す。
    private static func ringed(_ avatar: UIImage, appearance: AvatarAppearance, color: UIColor) -> UIImage? {
        let shape = appearance.shape
        let gap = ringWidth * 2
        guard let inner = AvatarIcon.image(avatar, side: tabSide - gap * 2, appearance: appearance) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: tabSide, height: tabSide)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        // 縁はアバターと同じ角の曲線で描くため、レイヤーの枠線に描かせる（`AvatarIcon.shapeImage`）。
        let ring = CALayer()
        ring.bounds = bounds
        ring.borderWidth = ringWidth
        ring.borderColor = color.cgColor
        ring.cornerRadius = shape.cornerRadius(side: tabSide)
        ring.cornerCurve = .continuous
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
            inner.draw(at: CGPoint(x: gap, y: gap))
            ring.render(in: context.cgContext)
        }.withRenderingMode(.alwaysOriginal)
    }

    private func observeAppearance() {
        withObservationTracking {
            _ = settings.global.avatar
        } onChange: { [weak self] in
            Task(.withoutRequests) { @MainActor [weak self] in
                guard let self else { return }
                changed()
                observeAppearance()
            }
        }
    }
}
