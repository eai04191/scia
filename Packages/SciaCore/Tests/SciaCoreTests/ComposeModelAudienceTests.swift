import Foundation
@testable import SciaCore
import Testing

/// 書いたものが残ったまま、返信先、引用元、書いているアカウントが替わったときの公開範囲。決まりはdocs/custom-visibility.mdの「書きかけの投稿欄」にある。
@MainActor
struct ComposeModelAudienceTests {
    /// 書いているアカウントのサーバー。選べる公開範囲が違う。
    enum Server: CaseIterable, Sendable {
        case mastodon, hometown, kmyblue, fedibird, hexadon, akkoma, pleroma

        var visibilities: CustomVisibilities {
            switch self {
            case .mastodon, .hometown: .none
            case .kmyblue: CustomVisibilities(dialect: .kmyblue, choices: [.localPublic, .loginOnly, .mutual, .circle], defaultChoices: [.localPublic, .loginOnly])
            case .fedibird: CustomVisibilities(dialect: .fedibird, choices: [.mutual, .circle, .personal], defaultChoices: [.mutual, .personal])
            case .hexadon: CustomVisibilities(dialect: .hexadon, choices: [.unleakable], defaultChoices: [])
            case .akkoma: CustomVisibilities(dialect: .akkoma, choices: [.local], defaultChoices: [])
            case .pleroma: CustomVisibilities(dialect: .pleroma, choices: [.local, .list], defaultChoices: [])
            }
        }
    }

    /// 投稿欄で選ぶ範囲。
    struct Audience: Sendable, CustomTestStringConvertible {
        let server: Server
        let visibility: Status.Visibility
        var destinationKind: AudienceDestination.Kind?
        var isLocalOnly = false

        var testDescription: String { "\(server)の\(visibility.rawValue)\(isLocalOnly ? "とローカル限定" : "")" }

        static let all: [Audience] = [.public, .unlisted, .private, .direct].map { Audience(server: .mastodon, visibility: $0) }
            + [.public, .unlisted].map { Audience(server: .hometown, visibility: $0, isLocalOnly: true) }
            + Server.allCases.flatMap { server in
                server.visibilities.choices.map { Audience(server: server, visibility: $0.visibility(in: server.visibilities.dialect), destinationKind: $0.destinationKind) }
            }
    }

    /// 返信先か引用元にする投稿。
    struct Target: Sendable, CustomTestStringConvertible {
        let isReply: Bool
        let visibility: Status.Visibility
        var isLocalOnly = false

        static func reply(_ visibility: Status.Visibility, isLocalOnly: Bool = false) -> Target { Target(isReply: true, visibility: visibility, isLocalOnly: isLocalOnly) }
        static func quote(_ visibility: Status.Visibility, isLocalOnly: Bool = false) -> Target { Target(isReply: false, visibility: visibility, isLocalOnly: isLocalOnly) }

        var testDescription: String { "\(visibility.rawValue)の投稿\(isReply ? "への返信" : "の引用")" }

        /// `server`が返す公開範囲の全部。限定投稿への返信だけは決まりが違うので、`replyToLimited…`で確かめる。
        static func all(on server: Server) -> [Target] {
            let custom = server.visibilities.choices.map { $0.visibility(in: server.visibilities.dialect) }.map { $0 == .custom(.circle) ? .custom(.limited) : $0 }
            let visibilities: [Status.Visibility] = [.public, .unlisted, .private, .direct] + custom
            return visibilities.map { .quote($0) } + visibilities.filter { $0 != .custom(.limited) }.map { .reply($0) }
        }
    }

    /// 投稿ボタンを選択したら送る範囲。選び直すまで送れなければnil。
    private struct Reach {
        let visibility: Status.Visibility
        let isLocalOnly: Bool

        @MainActor
        init?(_ model: ComposeModel) {
            guard model.canPost else { return nil }
            visibility = model.visibility
            isLocalOnly = model.isLocalOnly
        }

        /// `other`と同じか、それより狭い。比べられなければfalse。
        func isWithin(_ other: Reach) -> Bool {
            guard isLocalOnly || !other.isLocalOnly else { return false }
            return switch visibility.compareReach(to: other.visibility) {
            case .same, .narrower: true
            case .wider, .incomparable: false
            }
        }
    }

    /// 書いているアカウントが替わる操作。
    enum Move: CaseIterable, Sendable {
        /// 「投稿するアカウント」で選択する。返信先と引用元は、替えた先で見つけたものを付け直す。
        case choice
        /// 「@…で投稿」の行の×で、ウィンドウのアカウントに戻す。
        case closeButton
        /// 「別のアカウントで」から、返信、引用、メンションを始める。
        case startingAsOther
        /// 書いているアカウントからログアウトする。
        case logout
        /// ウィンドウのアカウントを切り替える。
        case window
    }

    private func account(_ id: String, _ server: Server) -> ComposeAccount<Never> {
        ComposeAccount(id: id, myAccountID: "me-\(id)", media: .unavailable, customVisibilities: { server.visibilities }, supportsLocalOnly: { server == .hometown }) { _ in }
    }

    /// `source`のアカウントで書いていて、`move`で`destination`のアカウントに替えられる下書き。
    private func makeModel(_ source: Server = .mastodon, movingBy move: Move = .choice, to destination: Server = .mastodon) -> ComposeModel {
        switch move {
        case .choice, .startingAsOther, .window:
            return ComposeModel(tasks: TaskScope(), home: account("source", source))
        case .closeButton, .logout:
            let model = ComposeModel(tasks: TaskScope(), home: account("destination", destination))
            model.switchAccount(to: account("source", source))
            return model
        }
    }

    /// `makeModel(_:movingBy:to:)`で作った下書きを、`destination`のアカウントに替える。
    /// - Parameter target: 替えた先で見つけて付け直すか、替えたあとに付ける返信先か引用元。
    /// - Parameter didMove: ログアウトしてから、返信先か引用元を見つけるまでの間に行うこと。
    private func move(_ model: ComposeModel, by move: Move, from source: Server = .mastodon, to destination: Server = .mastodon, target: Target? = nil, didMove: () -> Void = {}) {
        let account = account("destination", destination)
        let found = target.map { status("found", $0) }
        let reply = target?.isReply == true ? found : nil
        let quote = target?.isReply == false ? found : nil
        switch move {
        case .choice:
            #expect(model.finishAccountSwitch(model.beginAccountSwitch(), to: account, replyTo: reply, quoteTarget: quote))
        case .closeButton:
            #expect(model.finishAccountSwitch(model.beginAccountSwitch(), to: nil, replyTo: reply, quoteTarget: quote))
        case .startingAsOther:
            #expect(model.switchAccount(to: account))
            attach(target, "found", to: model)
        case .logout:
            #expect(model.rebind(home: account, writing: nil) == .returned(lost: nil))
            didMove()
            model.resolvePendingRetarget(found)
        case .window:
            if model.rebind(home: account, writing: self.account("source", source)) == .awaitingSwitch {
                #expect(model.finishAccountSwitch(model.beginAccountSwitch(), to: nil, replyTo: reply, quoteTarget: quote))
            }
        }
        #expect(model.writingAccountID == "destination")
    }

    /// 書いているアカウントの既定が届いた。
    private func applyDefault(_ visibility: Status.Visibility, localOnly: Bool = false, to model: ComposeModel) {
        let configuration = InstanceConfiguration(
            maxCharacters: 1000, charactersReservedPerURL: 23, maxMediaAttachments: 4, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown
        )
        model.apply(configuration: configuration, defaultVisibility: visibility, defaultSensitive: nil, defaultLocalOnly: localOnly, accountID: model.writingAccountID)
    }

    private func choose(_ audience: Audience, in model: ComposeModel) {
        model.choose(audience.visibility, destinationKind: audience.destinationKind)
        if let kind = audience.destinationKind {
            model.chooseDestination(AudienceDestination(kind: kind, id: "7", name: "友達"))
        }
        if audience.isLocalOnly {
            model.setLocalOnly(true)
        }
    }

    private func status(_ id: String, _ target: Target, author: String = "alice", spoilerText: String = "") -> Status {
        let author = Account(id: "id-\(author)", username: author, acct: author, displayName: author, avatar: nil)
        return Status(
            id: id, createdAt: Date(timeIntervalSince1970: 0), account: author, content: "", spoilerText: spoilerText, url: nil, visibility: target.visibility, localOnly: target.isLocalOnly
        )
    }

    /// 返信先か引用元を付ける。nilなら外す。
    private func attach(_ target: Target?, _ id: String = "10", to model: ComposeModel) {
        switch target?.isReply {
        case true: model.setReplyTarget(target.map { status(id, $0) })
        case false: model.setQuoteTarget(target.map { status(id, $0) })
        case nil:
            model.setReplyTarget(nil)
            model.setQuoteTarget(nil)
        }
    }

    // MARK: - 返信先と引用元が替わったとき

    /// 書いてから返信先か引用元を付け、別の投稿に替え、外す。どの時点でも、選び直さないまま、それまでより広い範囲や、比べられない範囲で送れない。
    @Test(arguments: Audience.all)
    func changingTargetDoesNotWiden(audience: Audience) throws {
        let targets = Target.all(on: audience.server)
        for defaultVisibility in [Status.Visibility.public, .private] {
            for first in targets {
                for second in targets {
                    let model = makeModel(audience.server)
                    applyDefault(defaultVisibility, to: model)
                    model.text = "内緒の話"
                    choose(audience, in: model)
                    var reach = try #require(Reach(model))
                    for (id, target) in [("10", first), ("11", second), ("", nil)] {
                        attach(target, id, to: model)
                        #expect(model.text.hasSuffix("内緒の話"))
                        guard let next = Reach(model) else { continue }
                        #expect(
                            next.isWithin(reach),
                            "既定が\(defaultVisibility.rawValue)で、\(first.testDescription)、\(second.testDescription)の順に付けて外すと、\(reach.visibility.rawValue)から\(next.visibility.rawValue)になる"
                        )
                        reach = next
                    }
                }
            }
        }
    }

    /// 標準の公開範囲は、公開の投稿への返信や引用にしても、やめても、そのまま残る。サーバーが引用を断るかもしれない「メンションした相手のみ」も、引用で変えない（docs/quote.md）。
    @Test(arguments: [Status.Visibility.unlisted, .private, .direct])
    func keepsChosenReach(chosen: Status.Visibility) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.text = "内緒の話"
        model.choose(chosen)
        for (id, target) in [("10", Target.reply(.public)), ("11", .quote(.public)), ("", nil)] {
            attach(target, id, to: model)
            #expect(model.visibility == chosen)
            #expect(model.canPost)
        }
    }

    /// 返信先に合わせて狭くなっていた範囲も、自分で選んだ範囲と同じく残す。
    @Test(arguments: [Status.Visibility.unlisted, .private, .direct])
    func keepsReachOfPreviousTarget(previous: Status.Visibility) {
        let model = makeModel()
        applyDefault(.public, to: model)
        attach(.reply(previous), to: model)
        model.text += "内緒の話"
        for (id, target) in [("11", Target.quote(.public)), ("", nil)] {
            attach(target, id, to: model)
            #expect(model.visibility == previous)
            #expect(model.canPost)
        }
    }

    /// 新しい相手か既定のほうが狭ければ、自分で選んだ範囲でも、狭いほうにする。
    @Test(arguments: [Target.reply(.private), .quote(.private)], [Status.Visibility.public, .private])
    func narrowsToTargetAndDefault(target: Target, defaultVisibility: Status.Visibility) {
        let model = makeModel()
        applyDefault(defaultVisibility, to: model)
        model.text = "本文"
        model.choose(.public)
        attach(defaultVisibility == .public ? target : Target(isReply: target.isReply, visibility: .public), to: model)
        #expect(model.visibility == .private)
        #expect(model.canPost)
    }

    /// 比べられなければ、選ぶまで送らせない。相手をやめるか替えて比べられるようになれば、それまでの範囲に戻す。
    @Test(arguments: [nil, Target.reply(.public)])
    func incomparableTargetNeedsChoiceUntilRemoved(next: Target?) {
        let model = makeModel(.akkoma)
        applyDefault(.public, to: model)
        model.text = "内緒の話"
        model.choose(.private)

        attach(.reply(.custom(.local)), to: model)
        #expect(model.draft.needsVisibilityChoice)
        #expect(!model.canPost)

        attach(next, "11", to: model)
        #expect(model.visibility == .private)
        #expect(model.canPost)
    }

    /// 公開より広い範囲はないので、公開で書いていれば、Sciaが知らない公開範囲の投稿への返信も、返信先と同じ範囲にする。
    @Test func replyToUnknownVisibilityFollowsTarget() {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.text = "本文"
        attach(.reply(.unknown("new")), to: model)
        #expect(model.visibility == .unknown("new"))
        #expect(model.canPost)
    }

    /// 本文、添付、注意書き、投票の、どれか1つでも書いてあれば残す。何も書いていなければ、新しい相手と既定から決める。
    /// 返信先から自動で入れた宛先と注意書きは、書いたものに数えない。
    @Test(arguments: ["text", "attachment", "spoiler", "poll", "nothing"])
    func keepsReachOnlyWhenSomethingIsWritten(content: String) {
        let model = makeModel()
        applyDefault(.public, to: model)
        let target = Status(
            id: "10", createdAt: Date(timeIntervalSince1970: 0), account: Account(id: "2", username: "alice", acct: "alice", displayName: "Alice", avatar: nil), content: "",
            spoilerText: "引き継ぐ注意書き", url: nil, visibility: .private
        )
        model.setReplyTarget(target)
        switch content {
        case "text": model.text += "内緒の話"
        case "attachment": #expect(model.insert(StatusDraft(attachments: [DraftAttachment(state: .uploaded(MediaAttachment(id: "1", type: .image, url: nil, previewUrl: nil)))]), replacing: false))
        case "spoiler": model.spoilerText = "自分で書いた注意書き"
        case "poll":
            model.addPoll()
            model.poll?.options[0] = "はい"
        default: break
        }

        model.setReplyTarget(nil)

        #expect(model.visibility == (content == "nothing" ? .public : .private))
    }

    /// 書いたものを消したら、前の範囲を次の相手に引き継がない。
    @Test func erasingTextForgetsReach() {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.text = "内緒の話"
        model.choose(.private)
        attach(.reply(.public), to: model)
        #expect(model.visibility == .private)

        model.text = ""
        attach(.reply(.public), "11", to: model)
        #expect(model.visibility == .public)
    }

    /// 残した範囲から選び直したら、それより広い範囲でも送る。あとから届いた既定でも変えない。
    @Test func choosingReplacesKeptReach() {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.text = "内緒の話"
        model.choose(.private)
        attach(.reply(.public), to: model)

        model.choose(.public)
        applyDefault(.unlisted, to: model)
        #expect(model.visibility == .public)
        #expect(model.canPost)
    }

    /// 下書きを空にするか入れ替えたら、前の下書きの範囲を引き継がない。
    @Test(arguments: ["reset", "insert", "rewrite"])
    func newDraftDoesNotInheritReach(start: String) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.text = "内緒の話"
        model.choose(.private)
        attach(.reply(.public), to: model)
        switch start {
        case "insert": #expect(model.insert(StatusDraft(text: "次の本文"), replacing: true))
        case "rewrite": #expect(model.beginRewriting(ScheduledStatus(id: "70", scheduledAt: Date(timeIntervalSince1970: 0), params: ScheduledStatus.Params(text: "予約した本文"))))
        default: model.reset()
        }

        applyDefault(.public, to: model)
        #expect(model.visibility == .public)
        #expect(!model.draft.needsVisibilityChoice)
    }

    // MARK: - 書いたものを全部消したとき

    /// 下書きに書くもの。
    enum Writing: CaseIterable, Sendable {
        case text, attachment, spoiler, poll
    }

    private func write(_ writing: Writing, in model: ComposeModel) {
        switch writing {
        case .text: model.text += "内緒の話"
        case .attachment: #expect(model.insert(StatusDraft(attachments: [DraftAttachment(state: .uploaded(MediaAttachment(id: "1", type: .image, url: nil, previewUrl: nil)))]), replacing: false))
        case .spoiler:
            model.showsSpoiler = true
            model.spoilerText = "自分で書いた注意書き"
        case .poll:
            model.addPoll()
            model.setPollOption("はい", at: 0)
        }
    }

    private func erase(_ writing: Writing, in model: ComposeModel) {
        switch writing {
        case .text: model.text = String(model.text.dropLast("内緒の話".count))
        case .attachment: model.attachments.forEach { model.removeAttachment($0.id, pickerIsOpen: false) }
        case .spoiler: model.spoilerText = ""
        case .poll: model.setPollOption("", at: 0)
        }
    }

    /// 次に書く投稿が始まる範囲。
    private struct NextReach: Equatable, CustomTestStringConvertible {
        /// 未選択ならnil。
        let visibility: Status.Visibility?
        let destination: AudienceDestination?
        let isLocalOnly: Bool

        @MainActor
        init(_ model: ComposeModel) {
            visibility = model.draft.needsVisibilityChoice ? nil : model.visibility
            destination = model.draft.needsVisibilityChoice ? nil : model.draft.destination
            isLocalOnly = model.isLocalOnly
        }

        var testDescription: String { "\(visibility?.rawValue ?? "未選択")\(isLocalOnly ? "とローカル限定" : "")" }
    }

    /// 返信先や引用元を替えるか外したあとに、書いたものを全部消したら、何も書かずに同じ操作をしたときと同じ範囲になる。前の相手の範囲で、次に書く投稿が始まらない。
    @Test(arguments: Audience.all)
    func erasingWritingForgetsReachOfPreviousTarget(audience: Audience) {
        let targets = [nil] + Target.all(on: audience.server).map(Optional.some)
        for defaultVisibility in [Status.Visibility.public, .private] {
            for first in targets {
                for second in targets {
                    let ends = [true, false].map { isWritten in
                        let model = makeModel(audience.server)
                        applyDefault(defaultVisibility, to: model)
                        attach(first, to: model)
                        if isWritten { write(.text, in: model) }
                        choose(audience, in: model)
                        attach(second, "11", to: model)
                        if isWritten { erase(.text, in: model) }
                        #expect(!model.hasWrittenContent)
                        return NextReach(model)
                    }
                    #expect(
                        ends[0] == ends[1],
                        "既定が\(defaultVisibility.rawValue)で、\(first?.testDescription ?? "新しい投稿")から\(second?.testDescription ?? "新しい投稿")に替えて消すと、\(ends[1].testDescription)ではなく\(ends[0].testDescription)で始まる"
                    )
                }
            }
        }
    }

    /// 本文のほかに、添付、注意書き、投票だけを書いていたときも同じ。2つ書いてあれば、両方消すまで残す。
    @Test(arguments: Writing.allCases)
    func erasingAnyWritingForgetsReach(last: Writing) {
        for other in [nil] + Writing.allCases.map(Optional.some) where other != last && ![other, last].allSatisfy({ $0 == .attachment || $0 == .poll }) {
            let model = makeModel()
            applyDefault(.public, to: model)
            attach(.reply(.private), to: model)
            write(last, in: model)
            if let other { write(other, in: model) }
            attach(nil, to: model)
            if let other { erase(other, in: model) }
            #expect(model.visibility == .private)
            erase(last, in: model)
            #expect(model.visibility == .public)
        }
    }

    /// 投票の欄を外して、書いたものがなくなったときも同じ。
    @Test func removingPollForgetsReach() {
        let model = makeModel()
        applyDefault(.public, to: model)
        attach(.reply(.private), to: model)
        write(.poll, in: model)
        attach(nil, to: model)
        #expect(model.visibility == .private)
        model.removePoll()
        #expect(model.visibility == .public)
    }

    /// 注意書きの欄を外して、投稿に付くものがなくなったときも同じ。何も書いていないように見える投稿欄で、次の投稿を前の相手の範囲で始めないため。
    /// 欄をもう一度出して文が戻っても、範囲は変えない。
    @Test(arguments: [true, false])
    func hidingSpoilerForgetsReach(hidesFirst: Bool) {
        let model = makeModel(.hometown)
        applyDefault(.public, to: model)
        attach(.reply(.private, isLocalOnly: true), to: model)
        write(.text, in: model)
        write(.spoiler, in: model)
        attach(nil, to: model)
        if hidesFirst { model.showsSpoiler = false } else { erase(.text, in: model) }
        #expect(model.visibility == .private)
        #expect(model.isLocalOnly)

        if hidesFirst { erase(.text, in: model) } else { model.showsSpoiler = false }
        #expect(model.visibility == .public)
        #expect(!model.isLocalOnly)

        model.showsSpoiler = true
        #expect(model.spoilerText == "自分で書いた注意書き")
        #expect(model.visibility == .public)
        #expect(!model.isLocalOnly)
    }

    /// 欄を外した注意書きは投稿に付かないので、それだけを書いていても、相手やアカウントが替わったら、何も書いていないときと同じ範囲で始める。
    @Test(arguments: [nil, Target.reply(.private), .quote(.private)], [nil] + Move.allCases.map(Optional.some))
    func hiddenSpoilerDoesNotKeepReach(target: Target?, by move: Move?) {
        let ends = [true, false].map { isWritten in
            let model = makeModel(movingBy: move ?? .choice)
            applyDefault(.private, to: model)
            attach(target, to: model)
            if isWritten {
                write(.spoiler, in: model)
                model.showsSpoiler = false
            }
            if let move {
                self.move(model, by: move)
                applyDefault(.public, to: model)
            } else {
                applyDefault(.public, to: model)
                attach(.reply(.public), "11", to: model)
            }
            return NextReach(model)
        }
        #expect(ends[0] == ends[1])
        #expect(ends[1].visibility == .public)
    }

    /// `names`の人が宛先に入る投稿。先頭の人が書いたもの。
    private func status(_ id: String, by names: [String], _ visibility: Status.Visibility = .public) -> Status {
        let author = Account(id: "id-\(names[0])", username: names[0], acct: names[0], displayName: names[0], avatar: nil)
        let mentions = names.dropFirst().map { Mention(id: "id-\($0)", username: $0, url: nil, acct: $0) }
        return Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: author, content: "", spoilerText: "", url: nil, mentions: mentions, visibility: visibility)
    }

    /// フォロワー限定の投稿への返信に「内緒の話」と書いてから、`names`の人が宛先に入る公開の投稿への返信に替えた下書き。範囲はフォロワー限定のまま残る。
    private func makeReattachedReply(to names: [String]) -> ComposeModel {
        let model = makeModel()
        applyDefault(.public, to: model)
        attach(.reply(.private), to: model)
        write(.text, in: model)
        model.setReplyTarget(status("11", by: names))
        #expect(model.text == names.map { "@\($0) " }.joined() + "内緒の話")
        #expect(model.visibility == .private)
        return model
    }

    /// 返信先から自動で入れた宛先を一部だけ消した本文も、自分の文を全部消したら、何も書いていないものとして扱う。
    @Test(arguments: [
        (["carol", "dave"], "@dave "), (["carol", "dave"], "@carol "), (["carol", "dave"], "@carol @dave"), (["carol", "dave"], "@car"), (["carol", "dave"], "dave "),
        (["carol"], "@carol"), (["carol"], "@"), (["carol"], "carol "),
    ], [true, false])
    func erasingWritingBesideRemainingMentionsForgetsReach(target: (names: [String], rest: String), atOnce: Bool) {
        let model = makeReattachedReply(to: target.names)
        // 宛先の一部を消してから、自分の文を消す。
        for text in atOnce ? ["内緒の話"] : ["内緒の話", "内緒の", "内緒", "内"] {
            model.text = target.rest + text
            #expect(model.visibility == .private)
        }
        model.text = target.rest
        #expect(model.visibility == .public)

        // 次に書く文も、新しい相手の範囲で始まる。
        model.text += "新しい返信"
        #expect(model.visibility == .public)
    }

    /// 消した宛先を取り消しで戻したら、戻った宛先も自動で入れたものなので、そのあとに別の宛先と自分の文を消したら、何も書いていないものとして扱う。
    /// 返信をやめて宛先の一部だけが残った本文でも同じ。
    @Test(arguments: [false, true])
    func mentionsRestoredByUndoDoNotKeepReach(detaches: Bool) {
        let model = makeReattachedReply(to: ["carol", "dave", "erin"])
        model.text = "@dave @erin 内緒の話"
        if detaches { attach(nil, to: model) }
        for (text, step) in [("@erin 内緒の話", nil), ("@dave @erin 内緒の話", .undo), ("@dave 内緒の話", nil)] as [(String, ComposeUndoStep?)] {
            model.inputDidChange(text, in: .text, by: step)
            #expect(model.visibility == .private)
        }
        model.text = "@dave "
        #expect(model.visibility == .public)
    }

    /// 自動で入れた宛先が一部だけ残った本文は、返信をやめるか、別の投稿への返信や引用に替えても、書いたものとして範囲を引き継がない。
    @Test(arguments: [nil, Target.reply(.public), .quote(.public)], ["@dave ", "@carol @dave", "@car"])
    func remainingMentionsDoNotKeepReach(next: Target?, rest: String) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(status("10", by: ["carol", "dave"], .private))
        model.text = rest
        #expect(model.visibility == .private)
        attach(next, "11", to: model)
        #expect(model.text.hasSuffix(rest))
        #expect(model.visibility == .public)
    }

    /// 宛先を入れ替える、宛先の間に書く、同じ人へのメンションを自分で足すのは、自分で書いた文なので、ほかの文を消しても範囲を残す。
    @Test(arguments: [
        ["@dave 内緒の話", "@dave @carol 内緒の話", "@dave @carol "],
        ["@carol ねえ @dave 内緒の話", "@carol ねえ @dave "],
        ["@carol @dave @carol 内緒の話", "@carol @dave @carol "],
        ["@carol @dave @erin 内緒の話", "@carol @dave @erin "],
    ])
    func mentionsWrittenByHandKeepReach(states: [String]) {
        let model = makeReattachedReply(to: ["carol", "dave"])
        for text in states {
            model.text = text
            #expect(model.visibility == .private, "「\(text)」にしたとき")
        }
    }

    /// 自動で入れた宛先と同じ文字を続けて書いていたら、カーソルの位置から、どちらが消えたのかを見分ける。
    @Test(arguments: [(6, Status.Visibility.public), (1, .private)])
    func caretTellsWhetherMentionRemains(caret: Int, expected: Status.Visibility) {
        let model = makeReattachedReply(to: ["carol", "dave"])
        for text in ["@dave 内緒の話", "@dave dave "] { model.text = text }
        #expect(model.visibility == .private)
        model.inputDidChange("@dave ", in: .text, caret: caret)
        #expect(model.visibility == expected)
    }

    /// 空白だけの注意書きと、返信先から自動で入れた注意書きの一部だけが残ったものも、書いたものに数えない。
    @Test(arguments: ["  ", "ネタ", "バレ"])
    func remainingSpoilerDoesNotKeepReach(rest: String) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(status("10", .reply(.private), spoilerText: "ネタバレ"))
        model.spoilerText = rest
        #expect(model.visibility == .private)
        attach(nil, to: model)
        #expect(model.spoilerText == rest)
        #expect(model.visibility == .public)
    }

    /// 自動で入れた宛先か注意書きを消してから、同じ文字を自分で書いたら、書いたものとして範囲を残す。書いた文字を消してから、取り消しで戻したときも同じ。
    @Test(arguments: [ComposeField.text, .spoiler], [false, true])
    func retypingErasedPrefillKeepsReach(field: ComposeField, undoes: Bool) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(status("10", .reply(.private), spoilerText: "ネタバレ"))
        let inserted = field == .text ? model.text : model.spoilerText
        func change(toLength length: Int, by step: ComposeUndoStep? = nil) {
            model.inputDidChange(String(inserted.prefix(length)), in: field, caret: length, by: step)
        }
        for length in Array((0..<inserted.count).reversed()) + [1, 2] { change(toLength: length) }
        if undoes {
            for length in [1, 0] { change(toLength: length) }
            change(toLength: 2, by: .undo)
        }
        attach(nil, to: model)
        #expect((field == .text ? model.text : model.spoilerText) == inserted.prefix(2))
        #expect(model.visibility == .private)
    }

    /// 自分の文から自動で入れた宛先か注意書きまで1文字ずつ消し、取り消しで一度に戻したら、戻った宛先と注意書きは書いたものに数えない。取り消しが自分の文のどこまで戻しても同じ。
    /// 消したあとに自分で同じ文を書いていたら、取り消しで戻っても、書いたものに数える。
    /// やり直しでまた一度に消してから、もう一度取り消しても同じ。
    @Test(arguments: [ComposeField.text, .spoiler], [(1, false, false), (3, false, false), (3, true, false), (3, false, true), (3, true, true)])
    func prefillErasedAlongWithWritingIsRestoredByUndo(field: ComposeField, undo: (restoredLength: Int, retypes: Bool, redoes: Bool)) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(field == .text ? status("10", by: ["carol", "dave"], .private) : status("10", .reply(.private), spoilerText: "ネタバレ"))
        let inserted = field == .text ? model.text : model.spoilerText
        func change(to text: some StringProtocol, by step: ComposeUndoStep? = nil) {
            model.inputDidChange(String(text), in: field, caret: text.utf16.count, by: step)
        }
        let written = inserted + "あいう"
        for _ in 0..<(undo.retypes ? 2 : 1) {
            change(to: written)
            for length in (0..<written.count).reversed() { change(to: written.prefix(length)) }
        }
        change(to: written.prefix(inserted.count + undo.restoredLength), by: .undo)
        if undo.redoes {
            change(to: "", by: .redo)
            change(to: written.prefix(inserted.count + undo.restoredLength), by: .undo)
        }

        // 自動で入れたものの一部だけを消して返信をやめてから、自分の文を消す。
        let rest = String(inserted.dropFirst())
        model.inputDidChange(rest + "あいう".prefix(undo.restoredLength), in: field, caret: 0)
        attach(nil, to: model)
        #expect(model.visibility == .private)
        change(to: rest)
        #expect((field == .text ? model.text : model.spoilerText) == rest)
        #expect(model.visibility == (undo.retypes ? .private : .public))
    }

    /// 自動で入れた注意書きの終わりを消し、同じ文字を打ち直した（`changes`が3なら、また消した）分が、1回の取り消しでまとめて戻ったら、戻った文字は書いたものに数えない。
    /// やり直したら、打ち直した文字は書いたものに戻る。
    @Test(arguments: [
        (2, [ComposeUndoStep.undo], false), (3, [.undo], false),
        (2, [.undo, .redo], true), (2, [.undo, .redo, .undo], false), (3, [.undo, .redo, .undo], false),
    ])
    func prefillRetypedWithinOneUndoIsRestored(changes: Int, steps: [ComposeUndoStep], keepsWriting: Bool) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(status("10", .reply(.private), spoilerText: "www"))
        func change(to text: String, by step: ComposeUndoStep? = nil, startsUndo: Bool = true) {
            model.inputDidChange(text, in: .spoiler, caret: text.count, by: step, startsUndo: startsUndo)
        }
        for (index, text) in ["ww", "www", "ww"].prefix(changes).enumerated() {
            change(to: text, startsUndo: index == 0)
        }
        let changed = model.spoilerText
        for step in steps { change(to: step == .undo ? "www" : changed, by: step) }
        #expect(model.spoilerText == "www")

        change(to: "wwwあ")
        attach(nil, to: model)
        #expect(model.visibility == .private)
        change(to: "www")
        #expect(model.visibility == (keepsWriting ? .private : .public))
    }

    /// 同じ文に戻っても、自動で入れた文字がどこに残っているかは、取り消した回数とやり直した回数で決まる。何度取り消してやり直しても同じ。
    /// 注意書きの「www」の前に「w」を書き、終わりの「w」を消したところでは、自分で書いた「w」が1つ残っている。
    @Test(arguments: [([ComposeUndoStep.undo, .undo], false), ([.undo, .undo, .redo, .redo], true), ([.undo, .undo, .redo, .redo, .undo, .undo], false), ([.undo], true)])
    func sameTextKeepsPrefillOfItsOwnTurn(steps: [ComposeUndoStep], keepsWriting: Bool) {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(status("10", .reply(.private), spoilerText: "www"))
        model.inputDidChange("wwww", in: .spoiler, caret: 1)
        model.inputDidChange("www", in: .spoiler, caret: 3)
        var text = "www"
        for step in steps {
            text = text == "www" ? "wwww" : "www"
            model.inputDidChange(text, in: .spoiler, caret: text.count, by: step)
        }
        // 書き足してから返信をやめる。自動で入れたときのままの注意書きは、返信をやめると一緒に消えるため。
        model.inputDidChange(text + "あ", in: .spoiler, caret: text.count + 1)
        attach(nil, to: model)
        #expect(model.visibility == .private)
        model.inputDidChange(text, in: .spoiler, caret: text.count)
        #expect(model.spoilerText == text)
        #expect(model.visibility == (keepsWriting ? .private : .public))
    }

    /// 濁点を分けた文字が、作文ツールなどでまとめた文字に替わったら、自動で入れた文字の範囲も詰める。詰めないと、自分で書いた文字まで自動で入れたものに数える。
    @Test func composingDecomposedPrefillKeepsWriting() {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(status("10", .reply(.private), spoilerText: "か\u{3099}"))
        model.inputDidChange("か\u{3099}あ", in: .spoiler, caret: 3)
        attach(nil, to: model)
        #expect(model.visibility == .private)
        model.inputDidChange("\u{304C}あ", in: .spoiler)
        #expect(model.spoilerText.utf16.count == 2)
        #expect(model.visibility == .private)
    }

    /// 返信先から自動で入れた注意書きの欄を外したあとに、共有などで入れた注意書きは、自分で書いたものとして数える。
    @Test func insertedSpoilerReplacingHiddenOneKeepsReach() {
        let model = makeModel()
        applyDefault(.public, to: model)
        model.setReplyTarget(status("10", .reply(.private), spoilerText: "ネタバレ"))
        model.showsSpoiler = false
        #expect(model.insert(StatusDraft(spoilerText: "ネタ"), replacing: false))
        attach(nil, to: model)
        #expect(model.spoilerText == "ネタ")
        #expect(model.visibility == .private)
    }

    /// 書いているアカウントが替わったあとに、書いたものを全部消したときも同じ。
    @Test(arguments: Audience.all, Move.allCases)
    func erasingWritingForgetsReachOfPreviousAccount(audience: Audience, by move: Move) {
        for destination in [Server.mastodon, audience.server] {
            for target in [nil, Target.reply(.public), .quote(.public), .reply(.private)] {
                for isChosen in [true, false] {
                    let ends = [true, false].map { isWritten in
                        let model = makeModel(audience.server, movingBy: move, to: destination)
                        applyDefault(isChosen ? .public : .private, localOnly: !isChosen && audience.isLocalOnly, to: model)
                        attach(target, to: model)
                        if isWritten { write(.text, in: model) }
                        if isChosen { choose(audience, in: model) }
                        self.move(model, by: move, from: audience.server, to: destination, target: target)
                        applyDefault(.unlisted, to: model)
                        if isWritten { erase(.text, in: model) }
                        return NextReach(model)
                    }
                    #expect(
                        ends[0] == ends[1],
                        "\(isChosen ? "選んだ範囲" : "既定")の\(target?.testDescription ?? "新しい投稿")を\(destination)に移して消すと、\(ends[1].testDescription)ではなく\(ends[0].testDescription)で始まる"
                    )
                }
            }
        }
    }

    /// 既定が届く前に消しても、届いた既定で始める。
    @Test func erasingBeforeDefaultArrivesFollowsDefault() {
        let model = makeModel()
        attach(.reply(.private), to: model)
        model.text += "内緒の話"
        attach(nil, to: model)
        model.text = ""
        applyDefault(.unlisted, to: model)
        #expect(model.visibility == .unlisted)
    }

    /// 新しい投稿で自分で選んだ範囲とローカル限定は、書いたものを消しても残す。返信をやめたあとに選び直したものも同じ。
    @Test func erasingWritingKeepsChosenReach() {
        let model = makeModel(.hometown)
        applyDefault(.public, to: model)
        attach(.reply(.private, isLocalOnly: true), to: model)
        model.text += "内緒の話"
        attach(nil, to: model)
        model.choose(.unlisted)
        model.setLocalOnly(true)

        model.text = ""
        #expect(model.visibility == .unlisted)
        #expect(model.isLocalOnly)
    }

    /// フォロワー限定の投稿への返信の`field`の欄に「内緒の話」と書いてから返信をやめ、範囲とローカル限定が残っている下書き。
    private func makeDetachedReply(writingIn field: ComposeField = .text) -> ComposeModel {
        let model = makeModel(.hometown)
        applyDefault(.public, to: model)
        attach(.reply(.private, isLocalOnly: true), to: model)
        switch field {
        case .text: model.text += "内緒の話"
        case .spoiler:
            model.showsSpoiler = true
            model.spoilerText = "内緒の話"
        case .pollOption(let index):
            model.addPoll()
            model.setPollOption("内緒の話", at: index)
        }
        attach(nil, to: model)
        #expect(model.visibility == .private)
        #expect(model.isLocalOnly)
        return model
    }

    /// 文の全部を選択して別の文に置き換えたら、文字数にも欄にもよらず、消してから書いたものとして扱う。
    @Test(arguments: [ComposeField.text, .spoiler, .pollOption(0)], ["あ", "新しい投稿", "内緒の話ではない", "内緒の話"])
    func replacingAllTextForgetsReach(field: ComposeField, new: String) {
        let model = makeDetachedReply(writingIn: field)
        model.inputDidChange(new, in: field, replacing: 0..<4)
        let text: String? = switch field {
        case .text: model.text
        case .spoiler: model.spoilerText
        case .pollOption(let index): model.poll?.options[index]
        }
        #expect(text == new)
        #expect(model.visibility == .public)
        #expect(!model.isLocalOnly)
    }

    /// 宛先を残して自分の文だけを全部置き換えたときも、宛先ごと置き換えたときも同じ。ほかの欄に書いたものが残っていれば、範囲を残す。
    @Test(arguments: [true, false], [true, false])
    func replacingAllTextOfReplyForgetsReach(keepsMention: Bool, hasPoll: Bool) {
        let model = makeReattachedReply(to: ["carol"])
        if hasPoll { write(.poll, in: model) }
        model.inputDidChange((keepsMention ? "@carol " : "") + "新しい返信", in: .text, replacing: (keepsMention ? 7 : 0)..<11)
        #expect(model.visibility == (hasPoll ? .private : .public))
    }

    /// 文の一部だけを置き換えたときは、前の文が残っているので範囲を残す。作文ツールのように、選択した範囲を伝えずに全部を書き換えたときも残す。
    @Test(arguments: [("内緒の文", 2..<4), ("書き換えた文", nil)] as [(String, Range<Int>?)])
    func changingTextWithoutReplacingAllKeepsReach(new: String, selection: Range<Int>?) {
        let model = makeDetachedReply()
        model.inputDidChange(new, in: .text, replacing: selection)
        #expect(model.text == new)
        #expect(model.visibility == .private)
    }

    /// 途中に空の欄が並ぶ投票で、最後の選択肢を全部選択して置き換えても、置き換える途中で欄を詰めず、新しい文字を失わない。
    @Test func replacingLastPollOptionKeepsEmptyFieldsBeforeIt() {
        let model = makeModel()
        model.addPoll()
        for (index, option) in ["はい", "いいえ", "たぶん", "わからない"].enumerated() { model.setPollOption(option, at: index) }
        for index in [1, 2] { model.setPollOption("", at: index) }
        model.inputDidChange("保留", in: .pollOption(3), replacing: 0..<5)
        #expect(model.poll?.options == ["はい", "", "", "保留"])
    }

    // MARK: - 既定が届く前

    /// 既定が届く前の公開は仮のものなので、残さない。相手に合わせて狭くなった範囲は、届く前でも残す。
    @Test(arguments: [Status.Visibility.public, .private])
    func keepsReachOfTargetBeforeDefaultArrives(previous: Status.Visibility) {
        let model = makeModel()
        attach(.reply(previous), to: model)
        model.text += "内緒の話"
        attach(.quote(.public), "11", to: model)
        #expect(model.visibility == previous)
        #expect(!model.canPost)

        applyDefault(previous == .public ? .unlisted : .public, to: model)
        #expect(model.visibility == (previous == .public ? .unlisted : .private))
        #expect(model.canPost)
    }

    // MARK: - ローカル限定

    /// ローカル限定は、返信先や引用元が替わっても外さない。アカウントの既定でオンになっているだけのものも同じ。
    @Test(arguments: [true, false])
    func keepsLocalOnly(isChosen: Bool) {
        let model = makeModel(.hometown)
        applyDefault(.public, localOnly: !isChosen, to: model)
        model.text = "内緒の話"
        if isChosen {
            model.setLocalOnly(true)
        }
        for (id, target) in [("10", Target.reply(.public)), ("11", .quote(.public)), ("", nil)] {
            attach(target, id, to: model)
            #expect(model.isLocalOnly)
        }
    }

    /// ローカル限定の投稿への返信か引用は、書いたものが残っていて、前に自分でオフにしていても、ローカル限定にする。
    @Test(arguments: [Target.reply(.public, isLocalOnly: true), .quote(.public, isLocalOnly: true)])
    func localOnlyTargetTurnsOnLocalOnly(target: Target) {
        let model = makeModel(.hometown)
        applyDefault(.public, to: model)
        model.text = "本文"
        model.setLocalOnly(false)
        attach(target, to: model)
        #expect(model.isLocalOnly)
    }

    // MARK: - 限定投稿への返信

    /// 限定投稿への返信の範囲は公開範囲のメニューになく、選び直せない。書いていた範囲と比べられなくても、返信先と同じ範囲にする。
    /// 書いていた範囲のほうが狭ければ、そのまま。
    @Test(arguments: [Status.Visibility.public, .private, .custom(.circle), .direct])
    func replyToLimitedPostFollowsTarget(chosen: Status.Visibility) {
        let model = makeModel(.kmyblue)
        applyDefault(.public, to: model)
        model.text = "本文"
        choose(Audience(server: .kmyblue, visibility: chosen, destinationKind: chosen == .custom(.circle) ? .circle : nil), in: model)

        attach(.reply(.custom(.limited)), to: model)

        #expect(model.visibility == (chosen == .direct ? .direct : .custom(.limited)))
        #expect(model.draft.destination == nil)
        #expect(model.canPost)
    }

    /// 限定投稿への返信の範囲は、返信先と組でだけ使える。返信先を外すか替えたら、選ぶまで送らせない。
    /// 替えた先の投稿のほうが狭ければその範囲にし、限定投稿への返信に戻せば元の範囲に戻す。
    @Test func reachOfReplyToLimitedPostNeedsTarget() {
        let model = makeModel(.kmyblue)
        applyDefault(.public, to: model)
        attach(.reply(.custom(.limited)), to: model)
        model.text += "内緒の話"

        for (id, target) in [("", nil), ("11", Target.reply(.public)), ("12", .quote(.public))] {
            attach(target, id, to: model)
            #expect(model.draft.needsVisibilityChoice)
            #expect(!model.canPost)
        }

        attach(.reply(.custom(.limited)), "13", to: model)
        #expect(model.visibility == .custom(.limited))
        #expect(model.canPost)

        attach(.reply(.direct), "14", to: model)
        #expect(model.visibility == .direct)
        #expect(model.canPost)
    }

    // MARK: - 入れた下書きの返信先と引用元

    /// 入れた公開範囲と引用元を比べられず未選択になっても、引用をやめたら、入れた公開範囲に戻す。
    @Test func removingIncomparableInsertedQuoteRestoresReach() {
        let model = makeModel(.akkoma)
        applyDefault(.public, to: model)
        #expect(model.insert(StatusDraft(text: "本文", visibility: .custom(.local), quotedStatusID: "10"), replacing: false))
        model.resolveInsertedTarget(status("10", .quote(.private)), for: ComposeModel.InsertedTarget(id: "10", isReply: false))
        #expect(model.draft.needsVisibilityChoice)
        applyDefault(.public, to: model)
        #expect(model.draft.needsVisibilityChoice)

        attach(nil, to: model)
        #expect(model.visibility == .custom(.local))
        #expect(model.canPost)
    }

    /// 入れた返信先を読み込めずに外しても、選んでいたサークルは残す。
    @Test func droppingInsertedReplyKeepsDestination() {
        let model = makeModel(.kmyblue)
        applyDefault(.public, to: model)
        model.text = "本文"
        choose(Audience(server: .kmyblue, visibility: .custom(.circle), destinationKind: .circle), in: model)
        #expect(model.insert(StatusDraft(text: "返信", inReplyToID: "10"), replacing: false))
        model.resolveInsertedTarget(nil, for: ComposeModel.InsertedTarget(id: "10", isReply: true))
        #expect(model.visibility == .custom(.circle))
        #expect(model.draft.destination?.id == "7")
        #expect(model.canPost)
    }

    // MARK: - 書いているアカウントが替わったとき

    /// どの操作でアカウントが替わっても、選び直さないまま、それまでより広い範囲や、比べられない範囲で送れない。
    @Test(arguments: Audience.all, Move.allCases)
    func changingAccountDoesNotWiden(audience: Audience, by move: Move) throws {
        for destination in [Server.mastodon, audience.server] {
            for target in [nil, Target.reply(.public), .quote(.public)] {
                let model = makeModel(audience.server, movingBy: move, to: destination)
                applyDefault(.public, to: model)
                attach(target, to: model)
                model.text += "内緒の話"
                choose(audience, in: model)
                let before = try #require(Reach(model))

                self.move(model, by: move, from: audience.server, to: destination, target: target)
                applyDefault(.public, to: model)

                #expect(model.text.hasSuffix("内緒の話"))
                if let after = Reach(model) {
                    #expect(after.isWithin(before), "\(destination)に替えると、\(target?.testDescription ?? "新しい投稿")が\(after.visibility.rawValue)になる")
                }
            }
        }
    }

    /// 標準の公開範囲はどのサーバーでも使えるので、書いたものがあれば、「投稿のデフォルト」のままの範囲も、自分で選んだ範囲も残す。
    /// 既定のままの範囲は選んだものとしては扱わず、替えた先の既定が届くまで送らせない。
    @Test(arguments: [nil, Target.reply(.public), .quote(.public)], Move.allCases)
    func keepsReachAcrossAccounts(target: Target?, by move: Move) {
        for isChosen in [true, false] {
            let model = makeModel(movingBy: move)
            applyDefault(isChosen ? .public : .private, to: model)
            attach(target, to: model)
            model.text += "内緒の話"
            if isChosen {
                model.choose(.private)
            }

            self.move(model, by: move, target: target)
            #expect(model.visibility == .private)
            #expect(model.canPost == (isChosen && target == nil))
            applyDefault(.public, to: model)
            #expect(model.visibility == .private)
            #expect(model.canPost)
        }
    }

    /// 何も書いていなければ、替えた先の既定で始める。新しい投稿の公開範囲のボタンは、既定が届くまで替えない。
    @Test(arguments: [nil, Target.reply(.public), .quote(.public)], Move.allCases)
    func emptyDraftStartsFromNewDefault(target: Target?, by move: Move) {
        let model = makeModel(movingBy: move)
        applyDefault(.private, to: model)
        attach(target, to: model)
        self.move(model, by: move, target: target)
        if target == nil {
            #expect(model.visibility == .private)
        }
        applyDefault(.unlisted, to: model)
        #expect(model.visibility == .unlisted)
        #expect(!model.draft.needsVisibilityChoice)
    }

    /// 返信でも引用でもない投稿で自分で選んだ範囲は、書いたものがなくても、替えた先の既定が狭くても、比べられなくても、そのまま残す。
    @Test(arguments: [Status.Visibility.public, .private, .custom(.login)], [true, false])
    func chosenReachOfNewPostSurvives(newDefault: Status.Visibility, isWritten: Bool) {
        let model = makeModel(to: .kmyblue)
        applyDefault(.public, to: model)
        if isWritten {
            model.text = "本文"
        }
        model.choose(.unlisted)
        move(model, by: .choice, to: .kmyblue)
        applyDefault(newDefault, to: model)
        #expect(model.visibility == .unlisted)
        #expect(!model.draft.needsVisibilityChoice)
    }

    /// 既定のまま書いた範囲と、替えた先の既定を比べられなければ、選ぶまで送らせない。
    @Test func incomparableNewDefaultNeedsChoice() {
        let model = makeModel()
        applyDefault(.unlisted, to: model)
        model.text = "本文"
        move(model, by: .choice, to: .kmyblue)
        applyDefault(.custom(.login), to: model)
        #expect(model.draft.needsVisibilityChoice)
        #expect(!model.canPost)
    }

    /// 返信か引用の途中なら、替えた先の既定のほうが狭ければそこまで狭める。元のアカウントの既定では狭めない。
    @Test(arguments: [Target.reply(.public), .quote(.public)], Move.allCases)
    func usesOnlyNewDefault(target: Target, by move: Move) {
        for newDefault in [Status.Visibility.public, .unlisted] {
            let model = makeModel(movingBy: move)
            applyDefault(.private, to: model)
            attach(target, to: model)
            model.text += "本文"
            model.choose(.public)
            self.move(model, by: move, target: target)
            applyDefault(newDefault, to: model)
            #expect(model.visibility == newDefault)
            #expect(model.canPost)
        }
    }

    /// 替えた先のサーバーで使えない公開範囲とローカル限定は、返信か引用の途中でも未選択にし、返信先や引用元を付けても、選ぶまで送らせない。
    /// ログアウトでは、返信先を見つける前に、替えた先の既定が届くこともある。
    @Test(arguments: [Target.reply(.public), .quote(.public)], Move.allCases)
    func unusableReachNeedsChoiceAfterAttaching(target: Target, by move: Move) {
        for audience in [Audience(server: .fedibird, visibility: .custom(.mutual)), Audience(server: .hometown, visibility: .public, isLocalOnly: true)] {
            for wasAttached in [true, false] {
                let model = makeModel(audience.server, movingBy: move)
                applyDefault(.public, to: model)
                attach(wasAttached ? target : nil, to: model)
                model.text += "内緒の話"
                choose(audience, in: model)

                self.move(model, by: move, from: audience.server, target: wasAttached ? target : nil) { applyDefault(.public, to: model) }
                applyDefault(.public, to: model)
                attach(target, "20", to: model)
                #expect(model.draft.needsVisibilityChoice)
                #expect(!model.canPost)

                model.choose(.unlisted)
                #expect(model.canPost)
            }
        }
    }

    /// 何も書いていなければ、替えた先で使えない公開範囲を選んでいても、返信先か引用元を付けたら、そこから決め直す。
    @Test(arguments: [Target.reply(.public), .quote(.public)], Move.allCases)
    func unusableReachIsForgottenByEmptyDraft(target: Target, by move: Move) {
        for wasAttached in [true, false] {
            let model = makeModel(.fedibird, movingBy: move)
            applyDefault(.public, to: model)
            attach(wasAttached ? target : nil, to: model)
            choose(Audience(server: .fedibird, visibility: .custom(.mutual)), in: model)

            self.move(model, by: move, from: .fedibird, target: wasAttached ? target : nil)
            applyDefault(.public, to: model)
            #expect(model.draft.needsVisibilityChoice != wasAttached)
            attach(target, "20", to: model)
            #expect(model.visibility == .public)
            #expect(!model.draft.needsVisibilityChoice)
        }
    }

    /// 替えた先で使えずに未選択になったら、使えるサーバーに戻っても、選ぶまで送らせない。
    @Test func unusableReachStaysUnselectedAfterReturning() {
        let model = makeModel(.fedibird)
        applyDefault(.public, to: model)
        model.text = "内緒の話"
        model.choose(.custom(.mutual))
        move(model, by: .choice, from: .fedibird)
        #expect(model.finishAccountSwitch(model.beginAccountSwitch(), to: nil))
        applyDefault(.public, to: model)
        #expect(model.draft.needsVisibilityChoice)
        #expect(!model.canPost)
    }

    /// サークルのIDはアカウントごとのものなので、替えた先の既定が届いたあとも、元のアカウントのIDに戻さず、選び直させる。
    @Test(arguments: [nil, Target.reply(.public)], Move.allCases)
    func circleIsChosenAgain(target: Target?, by move: Move) {
        let model = makeModel(.kmyblue, movingBy: move, to: .kmyblue)
        applyDefault(.public, to: model)
        attach(target, to: model)
        model.text += "内緒の話"
        choose(Audience(server: .kmyblue, visibility: .custom(.circle), destinationKind: .circle), in: model)

        self.move(model, by: move, from: .kmyblue, to: .kmyblue, target: target)
        applyDefault(.public, to: model)
        #expect(model.visibility == .custom(.circle))
        #expect(model.draft.destination == AudienceDestination(kind: .circle))
        #expect(!model.canPost)
    }

    /// 既定でオンになっているだけのローカル限定も、替えた先が受け付けるなら残す。
    @Test(arguments: [nil, Target.reply(.public), .quote(.public)], Move.allCases)
    func keepsLocalOnlyAcrossAccounts(target: Target?, by move: Move) {
        for isChosen in [true, false] {
            let model = makeModel(.hometown, movingBy: move, to: .hometown)
            applyDefault(.public, localOnly: !isChosen, to: model)
            attach(target, to: model)
            model.text += "内緒の話"
            if isChosen {
                model.setLocalOnly(true)
            }
            let wasLocalOnly = model.isLocalOnly

            self.move(model, by: move, from: .hometown, to: .hometown, target: target)
            applyDefault(.public, to: model)
            #expect(model.isLocalOnly == wasLocalOnly)
            #expect(model.canPost)
        }
    }

    /// 何も書いていなければ、既定でオンになっていたローカル限定は、替えた先の既定に合わせる。
    @Test(arguments: [nil, Target.reply(.public), .quote(.public)], Move.allCases)
    func emptyDraftFollowsNewDefaultOfLocalOnly(target: Target?, by move: Move) {
        let model = makeModel(.hometown, movingBy: move, to: .hometown)
        applyDefault(.public, localOnly: true, to: model)
        attach(target, to: model)
        self.move(model, by: move, from: .hometown, to: .hometown, target: target)
        applyDefault(.public, to: model)
        #expect(!model.isLocalOnly)
    }

    /// 限定投稿への返信の途中で替えたら、替えた先で見つけた返信先が限定投稿のときだけ、返信先と同じ範囲にする。違う範囲で返ってきたか、見つからなければ、選ぶまで送らせない。
    @Test(arguments: [Move.choice, .closeButton, .logout, .window])
    func replyToLimitedPostAcrossAccounts(by move: Move) {
        for (destination, found) in [(Server.kmyblue, Target.reply(.custom(.limited))), (.mastodon, .reply(.private)), (.kmyblue, nil)] {
            let model = makeModel(.kmyblue, movingBy: move, to: destination)
            applyDefault(.public, to: model)
            attach(.reply(.custom(.limited)), to: model)
            model.text += "内緒の話"

            self.move(model, by: move, from: .kmyblue, to: destination, target: found)
            applyDefault(.public, to: model)
            let isLimited = found?.visibility == .custom(.limited)
            #expect(model.canPost == isLimited)
            #expect(model.draft.needsVisibilityChoice != isLimited)
        }
    }
}
