import SciaCore
import UIKit

/// アプリ内通知のチップを、常駐通知を上に1枚、一時通知をその下に1枚縦に並べるビュー。1枚のみの場合は上に詰める。
/// 表示仕様はdocs/notices.mdの「チップ」と「置き場所」にある。
///
/// 親側は幅と上端のみを指定する。高さは内容にかかわらず常に2枚分を確保し、チップのない領域はタッチを背後へ透過させる。
final class NoticeStackView: UIView {
    /// 出現・消去およびレイアウト更新のアニメーション時間。
    var animationDuration: TimeInterval = 0.2
    private let spacing: CGFloat = 8
    private var persistentChip: NoticeChip?
    private var transientChip: NoticeChip?
    /// 消去アニメーション中のチップ。レイアウト計算からは除外し、アニメーション完了後に取り除く。
    private var removingChips: [NoticeChip] = []
    /// 一時チップを消去するまでの残り時間。タイマーを一時停止している間だけ使う。
    private var transientRemaining: Duration = .zero
    /// 一時チップのタイマーを開始してからの経過時間計測用ストップウォッチ。停止中はnil。
    private var transientElapsed: (@Sendable () -> Duration)?
    /// 一時チップの自動消去用クロック。テストでは手動で進められるクロックに差し替える。
    var clock: any Clock<Duration> = AppDependencies.clock
    private var hideTask: Task<Void, Never>?
    private var isChromeHidden = false
    /// 常駐チップが前面画面固有のものかどうか。画面と一緒にフェードさせるために使う。
    private var persistentBelongsToScreen = false
    /// 画面固有チップの不透明度。スワイプで閉じる途中は背景に合わせて下げる。呼び出し側のアニメーションに委ねて変更する。
    var screenAlpha: CGFloat = 1 {
        didSet {
            guard screenAlpha != oldValue, let chip = persistentChip, persistentBelongsToScreen else { return }
            chip.alpha = targetAlpha(of: chip)
        }
    }
    /// 固有サイズ計測用の非表示チップ。
    private let sizingChip = NoticeChip()

    var persistentNotice: Notice? { persistentChip?.notice }
    var transientNotice: Notice? { transientChip?.notice }
    /// 上から順に表示中のチップ一覧。消去アニメーション中のものは含まない。
    var chips: [NoticeChip] { [persistentChip, transientChip].compactMap(\.self) }
    /// いずれかのチップがタッチ中かVoiceOverフォーカス中か。親側はこの間このビューを移動させない。
    var isHeld: Bool { chips.contains(where: \.isHeld) }
    /// `isHeld`が変化した可能性があるときに呼ぶコールバック。
    var onHoldChange: (() -> Void)?
    /// 指を離した時点でこれ以上上へドラッグされていればチップを閉じる。
    var dismissDistance: CGFloat = 24
    /// 指を離した時点でこれより速く上方向へフリックされていれば、距離が短くてもチップを閉じる（pt/秒）。
    var dismissVelocity: CGFloat = 300
    /// 常駐チップが上スワイプで閉じられたときに呼ばれる。閉じた通知を渡し、再表示するかどうかは親側が判断する。
    var onDismissPersistent: ((Notice) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // 処理中インジケーターは他のアイコンより背が高い。
        // 2行折り返しのチップが2枚並んでも収まる高さを確保するため、2行分のサンプル文言で計測する。
        sizingChip.apply(Notice(id: "sizing", kind: .progress, title: NoticeTexts.sizingSample))
        // Dynamic Typeが変わったら高さを再計測する。
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.invalidateIntrinsicContentSize()
            self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: 表示・消去

    /// 常駐チップを表示または更新する。nilを渡すと消去する。表示内容が同じなら再描画せずアクションのみ差し替える。
    /// - Parameter belongsToScreen: 前面画面固有の通知なら`screenAlpha`に合わせて不透明度を下げる。
    func setPersistent(_ notice: Notice?, belongsToScreen: Bool = false) {
        let belongsChanged = persistentBelongsToScreen != belongsToScreen
        persistentBelongsToScreen = belongsToScreen
        if let notice, let chip = persistentChip, let shown = chip.notice, shown.looksSame(as: notice) {
            chip.apply(notice)
            // 内容適用時にインタラクション可否が再設定されるため、ボタン類と一緒に非表示にしている間は無効のまま保つ。
            chip.isUserInteractionEnabled = !isHiddenWithChrome(chip)
            if belongsChanged {
                chip.alpha = targetAlpha(of: chip)
            }
            return
        }
        guard let notice else {
            if let chip = persistentChip {
                persistentChip = nil
                remove(chip)
                relayout()
            }
            return
        }
        if let chip = persistentChip {
            update(chip, with: notice)
        } else {
            let chip = makeChip(notice)
            persistentChip = chip
            appear(chip)
        }
        updateChromeVisibility(animated: true)
    }

    /// 一時チップを表示する。すでに表示中なら差し替え、消去タイマーをリセットする。
    /// - Parameter persistentID: 常駐チップがこのIDと一致する場合、そのチップを消して同じ位置で入れ替える（例: 「ダウンロード中」から「保存しました」への遷移）。
    func showTransient(_ notice: Notice, duration: TimeInterval, replacingPersistent persistentID: String? = nil) {
        if let persistentID, let chip = persistentChip, chip.notice?.id == persistentID {
            if let old = transientChip {
                remove(old)
            }
            persistentChip = nil
            transientChip = chip
            update(chip, with: notice)
            relayout()
        } else if let chip = transientChip {
            update(chip, with: notice)
        } else {
            let chip = makeChip(notice)
            transientChip = chip
            appear(chip)
        }
        updateChromeVisibility(animated: true)
        hideTask?.cancel()
        transientRemaining = .seconds(duration)
        transientElapsed = nil
        resumeTransientClock()
    }

    /// 画面タップでボタン類を隠した・再表示したときに呼ぶ。ユーザーが対処するまで残る通知（失敗通知）だけを、場所を空けたまま非表示にする。
    func setChromeHidden(_ hidden: Bool, animated: Bool) {
        isChromeHidden = hidden
        updateChromeVisibility(animated: animated)
    }

    private func makeChip(_ notice: Notice) -> NoticeChip {
        let chip = NoticeChip()
        chip.apply(notice)
        chip.announce(changingFrom: nil)
        chip.onHoldChange = { [weak self, weak chip] in
            guard let self, let chip else { return }
            self.holdDidChange(chip)
        }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))
        pan.delegate = self
        chip.addGestureRecognizer(pan)
        chip.accessibilityCustomActions = [UIAccessibilityCustomAction(name: NoticeTexts.close) { [weak self, weak chip] _ in
            guard let self, let chip else { return false }
            return self.dismiss(chip)
        }]
        addSubview(chip)
        return chip
    }

    /// スタックに追加したチップをその位置で出現アニメーションさせ、他のチップは新しい配置へ移動する。
    private func appear(_ chip: NoticeChip) {
        UIView.performWithoutAnimation {
            chip.frame = frame(for: chip, at: targetOrigins()[ObjectIdentifier(chip)] ?? 0)
            chip.alpha = targetAlpha(of: chip)
            chip.layoutIfNeeded()
        }
        chip.animateAppearance(duration: animationDuration)
        relayout()
    }

    private func update(_ chip: NoticeChip, with notice: Notice) {
        let previous = chip.notice
        defer { chip.announce(changingFrom: previous) }
        // 文言や種類が変わったとき、および値・件数・「›」の有無や値の桁数が変わったときは、中身をクロスフェードしつつサイズ変更もアニメーションする。
        // 値が付くだけの変化（「処理中」→「処理中 1%」など）や桁増加（8%→10%）で即時リサイズすると、ガラス背景がアニメーションなしで広がってしまうため。
        // 等幅数字を使っているため、桁数が同じまま数値だけが変わる場合は幅が変化せず、そのまま再描画する。
        if Self.changesShape(from: chip.notice, to: notice) {
            chip.crossfade(to: notice, duration: animationDuration)
            relayout(growingWithAnimation: chip)
        } else {
            chip.apply(notice)
            relayout()
        }
    }

    private static func changesShape(from previous: Notice?, to notice: Notice) -> Bool {
        guard let previous else { return true }
        return previous.title != notice.title || previous.kind != notice.kind || previous.value?.count != notice.value?.count
            || previous.additionalCount != notice.additionalCount || showsDisclosure(previous) != showsDisclosure(notice)
    }

    private static func showsDisclosure(_ notice: Notice) -> Bool {
        if case .disclosure = notice.action { true } else { false }
    }

    private func remove(_ chip: NoticeChip) {
        removingChips.append(chip)
        chip.isUserInteractionEnabled = false
        chip.onHoldChange = nil
        UIView.animate(withDuration: animationDuration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            chip.alpha = 0
        } completion: { _ in
            // 途中でレイアウトアニメーションが競合すると完了コールバックが早期に呼ばれることがあるため、完全に透明になりきっていなくても取り除く。
            chip.removeFromSuperview()
            self.removingChips.removeAll { $0 === chip }
        }
        // タッチ中に消去されるとタッチ終了イベントが届かないため、この時点でホールド変化を通知する。
        if chip.isHeld {
            onHoldChange?()
        }
    }

    private func removeTransient() {
        guard let chip = transientChip else { return }
        transientChip = nil
        transientElapsed = nil
        remove(chip)
        relayout()
    }

    // MARK: スワイプで閉じる

    /// 指に追従して上方向へ移動する。下方向へは閉じられないことが分かるようわずかに動かすだけにし、上へ動かすほど薄くする。
    @objc private func handleDismissPan(_ pan: UIPanGestureRecognizer) {
        guard let chip = pan.view as? NoticeChip, chips.contains(where: { $0 === chip }) else { return }
        let translation = pan.translation(in: self).y
        switch pan.state {
        case .began:
            beginFollowingFinger(chip)
            followFinger(chip, translation: translation)
        case .changed:
            followFinger(chip, translation: translation)
        case .ended:
            chip.isPanning = false
            let velocity = pan.velocity(in: self).y
            let offset = chip.panStartOffset + translation
            if -offset > dismissDistance || velocity < -dismissVelocity {
                dismiss(chip)
            } else {
                settle(chip)
            }
        case .cancelled, .failed:
            chip.isPanning = false
            settle(chip)
        default:
            break
        }
    }

    /// 元に戻るアニメーションを停止し、現在見えている位置から指に追従させる。出現アニメーションは`appearanceView`に付いているため止めずに継続する。
    func beginFollowingFinger(_ chip: NoticeChip) {
        // 戻り中でなければ現在のtransformから開始する。静止中の`presentation()`は前回描画確定時の古い位置を返すことがあるため。
        let isReturning = chip.layer.animation(forKey: "transform") != nil
        chip.panStartOffset = isReturning ? chip.layer.presentation()?.affineTransform().ty ?? chip.transform.ty : chip.transform.ty
        chip.layer.removeAnimation(forKey: "transform")
        // 戻り中の不透明度アニメーションも停止する。残すとドラッグ中の不透明度指定が無視され、アニメーション終了フレームで急に不透明度が変わってしまうため。
        chip.layer.removeAnimation(forKey: "opacity")
        chip.isPanning = true
    }

    private func followFinger(_ chip: NoticeChip, translation: CGFloat) {
        let moved = chip.panStartOffset + translation
        let offset = moved < 0 ? moved : moved / 4
        chip.transform = CGAffineTransform(translationX: 0, y: offset)
        chip.alpha = targetAlpha(of: chip) * max(0.3, 1 + min(offset, 0) / 120)
    }

    /// 閉じるしきい値に達せず指を離した場合、元の位置へ戻す。
    private func settle(_ chip: NoticeChip) {
        UIView.animate(withDuration: animationDuration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            chip.transform = .identity
            chip.alpha = self.targetAlpha(of: chip)
        }
    }

    /// チップを上方向へ移動しながらフェードアウトさせて削除する。一時通知はそのまま消去し、常駐通知は親側へ通知する。
    /// 「視差効果を減らす」が有効な場合は移動させずフェードアウトのみ行う。
    @discardableResult
    private func dismiss(_ chip: NoticeChip) -> Bool {
        if chip === transientChip {
            transientChip = nil
            transientElapsed = nil
            hideTask?.cancel()
            hideTask = nil
        } else if chip === persistentChip {
            persistentChip = nil
            if let notice = chip.notice {
                onDismissPersistent?(notice)
            }
        } else {
            return false
        }
        removingChips.append(chip)
        chip.isUserInteractionEnabled = false
        chip.onHoldChange = nil
        // 静止位置から列の上端外まで移動させる。上方向へスワイプ中の場合も、現在位置からさらに上へ抜けるようにする。
        let restingTop = chip.center.y - chip.bounds.height / 2
        let offset = min(-(restingTop + chip.bounds.height + 16), chip.transform.ty - 16)
        UIView.animate(withDuration: animationDuration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            if !UIAccessibility.isReduceMotionEnabled {
                chip.transform = CGAffineTransform(translationX: 0, y: offset)
            }
            chip.alpha = 0
        } completion: { _ in
            chip.removeFromSuperview()
            self.removingChips.removeAll { $0 === chip }
        }
        relayout()
        onHoldChange?()
        return true
    }

    // MARK: 自動消去タイマー

    /// アクション付きの一時チップは、タッチ中およびVoiceOverフォーカス中は消去タイマーを一時停止する。
    private var isTransientClockPaused: Bool {
        guard let chip = transientChip else { return false }
        return chip.isHeld && chip.notice?.isActionable == true
    }

    private func resumeTransientClock() {
        guard transientChip != nil, transientElapsed == nil, !isTransientClockPaused else { return }
        let remaining = transientRemaining
        let clock = clock
        transientElapsed = stopwatch(on: clock)
        hideTask = Task(.withoutRequests) { [weak self] in
            try? await clock.sleep(for: remaining)
            guard let self, !Task.isCancelled else { return }
            self.removeTransient()
        }
    }

    private func pauseTransientClock() {
        guard let elapsed = transientElapsed else { return }
        hideTask?.cancel()
        hideTask = nil
        transientRemaining = max(.zero, transientRemaining - elapsed())
        transientElapsed = nil
    }

    private func holdDidChange(_ chip: NoticeChip) {
        if chip === transientChip {
            if isTransientClockPaused {
                pauseTransientClock()
            } else {
                resumeTransientClock()
            }
        }
        // ホールド中に保留していたレイアウト更新を、離したあとに実行する。
        if !chip.isHeld {
            relayout()
        }
        onHoldChange?()
    }

    // MARK: レイアウト

    /// 上から順に並べたときの各チップの上端Y座標を計算する。
    /// ホールド中のチップはタップしようとしている対象が動いて逃げないよう現在位置に留め、他のチップはそれと重ならない位置に配置する。
    /// 指を離したら通常の並びに戻す。
    private func targetOrigins() -> [ObjectIdentifier: CGFloat] {
        let heldRanges = chips.filter(\.isHeld).map { chip in
            let top = chip.center.y - chip.bounds.height / 2
            return (top: top, bottom: top + chip.bounds.height)
        }
        var origins: [ObjectIdentifier: CGFloat] = [:]
        var y: CGFloat = 0
        for chip in chips {
            if chip.isHeld {
                origins[ObjectIdentifier(chip)] = chip.center.y - chip.bounds.height / 2
                continue
            }
            let height = chipSize(chip).height
            while let held = heldRanges.first(where: { y < $0.bottom + spacing && $0.top < y + height + spacing }) {
                y = held.bottom + spacing
            }
            origins[ObjectIdentifier(chip)] = y
            y += height + spacing
        }
        return origins
    }

    private func chipSize(_ chip: NoticeChip) -> CGSize {
        chip.fittingSize(maxWidth: bounds.width)
    }

    private func frame(for chip: NoticeChip, at y: CGFloat) -> CGRect {
        let size = chipSize(chip)
        return CGRect(x: (bounds.width - size.width) / 2, y: y, width: size.width, height: size.height)
    }

    /// 拡大時はアニメーションに遅れて文言が切れないよう即座にサイズを広げ、縮小時は中身が収まったまま縮められるためアニメーションに委ねる。
    /// - Parameter growingChip: クロスフェードで文言を入れ替え中のチップ。新しい文言はフェードインしながら現れるため、ガラスの拡大に合わせて表示されても途切れて見えず、ガラスだけが1フレームで大きくならないよう拡大時もアニメーションさせる。
    private func placeChips(growingWithAnimation growingChip: NoticeChip? = nil) {
        let origins = targetOrigins()
        for chip in chips {
            let y = origins[ObjectIdentifier(chip)] ?? 0
            let target = frame(for: chip, at: y)
            if chip !== growingChip, target.width > chip.bounds.width || target.height > chip.bounds.height {
                // レイアウトのスプリングアニメーション中であっても、サイズ拡張アニメーションを止めて即座に広げる。
                UIView.removeAnimations(of: ["bounds", "position"], in: chip)
                UIView.performWithoutAnimation {
                    chip.bounds.size = CGSize(width: max(target.width, chip.bounds.width), height: max(target.height, chip.bounds.height))
                    chip.layoutIfNeeded()
                }
            }
            if chip.bounds.size != target.size || chip.center != CGPoint(x: target.midX, y: target.midY) {
                chip.bounds.size = target.size
                chip.center = CGPoint(x: target.midX, y: target.midY)
            }
        }
    }

    private func relayout(growingWithAnimation growingChip: NoticeChip? = nil) {
        // 「視差効果を減らす」が有効な場合はアニメーションなしで再配置する。
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else {
            placeChips()
            return
        }
        UIView.animateSpring(duration: animationDuration, in: self) {
            self.placeChips(growingWithAnimation: growingChip)
            self.layoutIfNeeded()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeChips()
    }

    /// 内容に応じて高さを変えると親側のレイアウト更新がチップのアニメーション途中に割り込み上下にガタつくため、常に2行チップ2枚分の高さを確保する。
    override var intrinsicContentSize: CGSize {
        let chipHeight = sizingChip.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        return CGSize(width: UIView.noIntrinsicMetric, height: chipHeight * 2 + spacing)
    }

    // MARK: ボタン類を隠したとき

    private func isHiddenWithChrome(_ chip: NoticeChip) -> Bool {
        isChromeHidden && chip === persistentChip && chip.notice?.kind == .failure
    }

    private func targetAlpha(of chip: NoticeChip) -> CGFloat {
        if isHiddenWithChrome(chip) { return 0 }
        return chip === persistentChip && persistentBelongsToScreen ? screenAlpha : 1
    }

    private func updateChromeVisibility(animated: Bool) {
        let apply = {
            for chip in self.chips {
                chip.alpha = self.targetAlpha(of: chip)
            }
        }
        for chip in chips {
            // タップアクションを持たないチップも上スワイプで閉じられるようタッチを受け付ける。
            chip.isUserInteractionEnabled = !isHiddenWithChrome(chip)
        }
        if animated {
            UIView.animate(withDuration: animationDuration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    // MARK: ヒットテスト

    /// チップ上のタッチのみを受け付け、それ以外は背後の画面へ透過させる。チップは44pt四方までヒット領域を外側へ広げるため、自身のbounds外でも判定する。
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled else { return nil }
        for chip in chips.reversed() where chip.isUserInteractionEnabled {
            if chip.point(inside: convert(point, to: chip), with: event) {
                return chip
            }
        }
        return nil
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        hitTest(point, with: event) != nil
    }
}

extension NoticeStackView: UIGestureRecognizerDelegate {
    /// 縦方向にドラッグし始めた場合のみ、閉じるスワイプジェスチャーとして認識する。
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan.view is NoticeChip else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = pan.velocity(in: self)
        return abs(velocity.y) > abs(velocity.x)
    }
}
