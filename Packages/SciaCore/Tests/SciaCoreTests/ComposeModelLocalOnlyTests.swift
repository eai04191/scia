import Foundation
@testable import SciaCore
import Synchronization
import Testing

/// glitch-socとHometownのローカル限定を、投稿欄で選ぶ。決まりはdocs/custom-visibility.mdの「ローカル限定」にある。
@MainActor
struct ComposeModelLocalOnlyTests {
    private let configuration = InstanceConfiguration(maxCharacters: 1000, charactersReservedPerURL: 23, maxMediaAttachments: 4, mediaDescriptionLimit: 1500, supportedMediaTypes: nil, mediaLimits: .unknown)

    /// 送った下書きの`localOnly`を記録する。
    private final class Sent: Sendable {
        let localOnly = Mutex<[Bool?]>([])
    }

    private func account(_ id: String, supportsLocalOnly: Bool, sent: Sent? = nil) -> ComposeAccount<Never> {
        ComposeAccount(id: id, myAccountID: "1", media: .unavailable, supportsLocalOnly: { supportsLocalOnly }) { draft in
            sent?.localOnly.withLock { $0.append(draft.localOnly) }
        }
    }

    private func status(id: String, localOnly: Bool?) -> Status {
        let author = Account(id: "2", username: "alice", acct: "alice", displayName: "Alice", avatar: nil)
        return Status(id: id, createdAt: Date(timeIntervalSince1970: 0), account: author, content: "", spoilerText: "", url: nil, localOnly: localOnly)
    }

    /// ローカル限定を受け付けるサーバーのアカウントでだけ出す。
    @Test func showsOnlyForSupportingServers() {
        #expect(ComposeModel(tasks: TaskScope(), home: account("glitch", supportsLocalOnly: true)).showsLocalOnly)
        #expect(!ComposeModel(tasks: TaskScope(), home: account("mastodon", supportsLocalOnly: false)).showsLocalOnly)
    }

    /// 選ばなければ送らず、サーバーの既定に任せる。表示はその既定（Hometownの`posting:default:federation`）に合わせる。
    /// 既定と逆を選んだら、その値をはっきり送る。送らないと、サーバーが既定で決めるため。
    @Test func choosingSendsExplicitValueAgainstDefault() {
        let model = ComposeModel(tasks: TaskScope(), home: account("hometown", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: true)
        #expect(model.isLocalOnly)
        #expect(model.draft.localOnly == nil)

        model.setLocalOnly(false)
        #expect(!model.isLocalOnly)
        #expect(model.draft.localOnly == false)

        model.setLocalOnly(true)
        #expect(model.draft.localOnly == true)
    }

    /// 選んでいなくても、サーバーが決める値が分かれば、web UIと同じくその値をはっきり送る。返信は返信先から、ほかはアカウントの既定から決まる。
    /// 既定を読めていなければ送らず、サーバーに任せる。ローカル限定を受け付けないサーバーには送らない。
    @Test func sendsKnownValueWithoutChoice() async {
        let sent = Sent()
        let hometown = ComposeModel(tasks: TaskScope(), home: account("hometown", supportsLocalOnly: true, sent: sent))
        hometown.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: true)
        hometown.text = "既定"
        await hometown.submit()
        hometown.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: true)
        hometown.setReplyTarget(status(id: "10", localOnly: false))
        hometown.text += "返信"
        await hometown.submit()

        let unknown = ComposeModel(tasks: TaskScope(), home: account("glitch", supportsLocalOnly: true, sent: sent))
        unknown.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        unknown.text = "読めていない"
        await unknown.submit()

        let mastodon = ComposeModel(tasks: TaskScope(), home: account("mastodon", supportsLocalOnly: false, sent: sent))
        mastodon.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: false)
        mastodon.setReplyTarget(status(id: "11", localOnly: false))
        mastodon.text += "返信"
        await mastodon.submit()

        #expect(sent.localOnly.withLock { $0 } == [true, false, nil, nil])
    }

    /// 送ったあとに既定が届いても、内容を変えていない再送では最初に送った値のまま送る。値が変わると別の投稿として新しいIdempotency-Keyで送り、最初の投稿が届いていれば二重になるため。
    @Test func resendKeepsFirstSentValueWhenDefaultsArriveLater() async {
        let keys = Mutex<[String]>([])
        let fails = Mutex(true)
        let glitch = ComposeAccount<Never>(id: "glitch", myAccountID: "1", media: .unavailable, supportsLocalOnly: { true }) { draft in
            keys.withLock { $0.append(draft.idempotencyKey) }
            if fails.withLock({ $0 }) { throw URLError(.timedOut) }
        }
        let model = ComposeModel(tasks: TaskScope(), home: glitch)
        model.choose(.public)
        model.text = "本文"
        await model.submit()
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: false)
        fails.withLock { $0 = false }
        model.postError = nil
        await model.submit()
        #expect(Set(keys.withLock { $0 }).count == 1)
    }

    /// ローカル限定の投稿を引用していても、使う人は外せる。web UIと同じく止めない。外して送ればサーバーが断り、下書きは残る。
    @Test func quotingLocalOnlyCanTurnOff() {
        let model = ComposeModel(tasks: TaskScope(), home: account("hometown", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        model.setQuoteTarget(status(id: "10", localOnly: true))
        #expect(model.isLocalOnly)
        model.setLocalOnly(false)
        #expect(model.draft.localOnly == false)
    }

    /// 選んだあとに既定が届いても、選んだ値を変えない。
    @Test func defaultsArrivingLaterKeepChoice() {
        let model = ComposeModel(tasks: TaskScope(), home: account("glitch", supportsLocalOnly: true))
        model.setLocalOnly(true)
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: false)
        #expect(model.isLocalOnly)
        #expect(model.draft.localOnly == true)
    }

    /// ローカル限定の投稿への返信は、ローカル限定で始める。返信の既定は返信先から決まり、アカウントの既定は使わない。
    @Test func replyStartsFromTarget() {
        let model = ComposeModel(tasks: TaskScope(), home: account("hometown", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: true)
        model.setReplyTarget(status(id: "10", localOnly: false))
        #expect(!model.isLocalOnly)
        model.setReplyTarget(status(id: "11", localOnly: true))
        #expect(model.isLocalOnly)
        #expect(model.draft.localOnly == true)
    }

    /// ローカル限定にした下書きを、ローカル限定を受け付けないサーバーのアカウントへ移すと、ローカル限定を外して公開範囲を選び直すまで送らせない。
    /// 選び直さずに送ると、ほかのサーバーへ配送されるため。受け付けるサーバーへは、ローカル限定のまま移す。
    @Test func switchingToUnsupportingServerDropsLocalOnlyAndNeedsChoice() {
        let model = ComposeModel(tasks: TaskScope(), home: account("glitch", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        model.text = "本文"
        model.setLocalOnly(true)
        #expect(model.switchAccount(to: account("hometown", supportsLocalOnly: true)))
        #expect(model.draft.localOnly == true)
        #expect(!model.draft.needsVisibilityChoice)

        #expect(model.switchAccount(to: account("mastodon", supportsLocalOnly: false)))
        #expect(model.otherAccount?.id == "mastodon")
        #expect(model.draft.localOnly == nil)
        #expect(model.draft.needsVisibilityChoice)
        #expect(!model.canPost)
    }

    /// アカウントの既定でローカル限定になる下書きも、自分で選んだときと同じく、受け付けないサーバーへ移すと選び直させる。
    @Test func switchingDefaultLocalOnlyDraftToUnsupportingServerNeedsChoice() {
        let model = ComposeModel(tasks: TaskScope(), home: account("hometown", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, defaultLocalOnly: true)
        #expect(model.isLocalOnly)
        #expect(model.switchAccount(to: account("mastodon", supportsLocalOnly: false)))
        #expect(model.draft.needsVisibilityChoice)
    }

    /// 返信や引用の途中でも、ローカル限定の下書きを受け付けないサーバーへ移すと選び直させる。移すと返信先を外して決め直し、ローカル限定が外れるため。
    @Test func switchingWhileReplyingWithLocalOnlyNeedsChoice() {
        let model = ComposeModel(tasks: TaskScope(), home: account("glitch", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        model.setReplyTarget(status(id: "10", localOnly: false))
        model.setLocalOnly(true)
        #expect(model.switchAccount(to: account("mastodon", supportsLocalOnly: false)))
        #expect(model.draft.localOnly == nil)
        #expect(model.draft.needsVisibilityChoice)
    }

    /// 「投稿するアカウント」で返信先を付け直して替えても、ローカル限定を外したことで選び直させるのを保つ。付け直すと公開範囲を返信先から決め直すため。
    @Test func finishingSwitchWithReplyKeepsChoiceNeeded() {
        let model = ComposeModel(tasks: TaskScope(), home: account("glitch", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        model.text = "本文"
        model.setReplyTarget(status(id: "10", localOnly: false))
        model.setLocalOnly(true)

        let pending = model.beginAccountSwitch()
        #expect(model.finishAccountSwitch(pending, to: account("mastodon", supportsLocalOnly: false), replyTo: status(id: "20", localOnly: false)))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, accountID: "mastodon")
        #expect(model.replyTo?.id == "20")
        #expect(model.draft.localOnly == nil)
        #expect(model.draft.needsVisibilityChoice)
        #expect(!model.canPost)
    }

    /// ローカル限定を外すと選んでいた下書きは、受け付けないサーバーへ移すと`local_only`を持っていかない。
    @Test func switchingToUnsupportingServerDropsExplicitOff() {
        let model = ComposeModel(tasks: TaskScope(), home: account("glitch", supportsLocalOnly: true))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        model.setLocalOnly(false)
        #expect(model.switchAccount(to: account("mastodon", supportsLocalOnly: false)))
        #expect(model.draft.localOnly == nil)
        #expect(!model.showsLocalOnly)
    }

    /// 書いていたアカウントからログアウトして、ウィンドウのアカウントのサーバーがローカル限定を受け付けなければ、外して公開範囲を選び直すまで送らせない。
    @Test func loggingOutToUnsupportingServerNeedsChoice() {
        let home = account("mastodon", supportsLocalOnly: false)
        let model = ComposeModel(tasks: TaskScope(), home: home)
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        #expect(model.switchAccount(to: account("glitch", supportsLocalOnly: true)))
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil, accountID: "glitch")
        model.text = "本文"
        model.setLocalOnly(true)

        model.rebind(home: home, writing: nil)
        model.apply(configuration: configuration, defaultVisibility: .public, defaultSensitive: nil)
        #expect(model.draft.localOnly == nil)
        #expect(model.draft.needsVisibilityChoice)
    }
}
