import SciaTesting
import Testing
@testable import SciaCore

/// ハンドルが同じ人を指すかの比べ方。
@MainActor
struct HandleMatcherTests {
    /// サーバーのドメインを読んだ回数を数える、つなぐ先のサーバー。
    private final class Server {
        let domain: String?
        private(set) var loads = 0
        private(set) var known: String?

        init(domain: String?) {
            self.domain = domain
        }

        func load() -> String? {
            loads += 1
            known = domain
            return domain
        }
    }

    private func matcher(_ name: String = "home.example", server: Server = Server(domain: "home.example")) -> HandleMatcher {
        HandleMatcher(server: name, knownDomain: { server.known }, loadDomain: { server.load() })
    }

    /// 大文字と小文字、先頭の`@`、サーバー名のない同じサーバーの人を見分ける。似た名前の人や、別のサーバーの同じ名前の人は、別の人とする。
    @Test func comparesWholeHandle() async {
        let matcher = matcher()
        #expect(await matcher.matches("Alice@Example.Social", "@alice@example.social"))
        #expect(await matcher.matches("alice", "alice@home.example"))
        #expect(await matcher.matches("alice", "@alice"))
        #expect(await !matcher.matches("alice@other.example", "alice@example.social"))
        #expect(await !matcher.matches("alice_2@example.social", "alice@example.social"))
        #expect(await !matcher.matches("alice", "alice@example.social"))
        #expect(await !matcher.matches("alice", "bob@home.example"))
    }

    /// 国際化ドメインは2つの書き方をそろえ、ポートも含めて比べる。サーバー名でないものが付いていれば、別の人とする。
    @Test func normalizesServerNames() async {
        let matcher = matcher()
        #expect(await matcher.matches("alice@幼女.art", "alice@xn--vusz0j.art"))
        #expect(await matcher.matches("alice@xn--vusz0j.art", "alice@幼女.art"))
        #expect(await matcher.matches("alice@幼女.art:8443", "alice@xn--vusz0j.art:8443"))
        #expect(await !matcher.matches("alice@幼女.art", "alice@xn--vusz0j.social"))
        #expect(await !matcher.matches("alice@example.social:8443", "alice@example.social"))
        #expect(await !matcher.matches("alice@x@example.social", "alice@example.social"))
        #expect(await !matcher.matches("alice@example.social/x", "alice@example.social"))
    }

    /// ハンドルのサーバー名とログインに使ったサーバーの名前が違うサーバーでは、どちらで書いてあっても、同じサーバーの人とする。
    @Test(arguments: ["alice@example.com", "@Alice@Example.com", "alice@social.example.com"])
    func matchesLocalPersonByEitherName(written: String) async {
        let matcher = matcher("social.example.com", server: Server(domain: "example.com"))
        #expect(await matcher.matches("alice", written))
        #expect(await matcher.matches(written, "alice"))
    }

    /// ログインに使った名前で決まるときと、読んでも変わらないときは、サーバーのドメインを読まない。読めたら、次は通信をせずに決まる。
    @Test func loadsDomainOnlyWhenItMatters() async {
        let server = Server(domain: "example.com")
        let matcher = matcher("social.example.com", server: server)
        #expect(await matcher.matches("alice", "alice@social.example.com"))
        #expect(await !matcher.matches("alice", "bob@example.com"))
        #expect(await !matcher.matches("alice@remote.example", "alice@example.com"))
        #expect(server.loads == 0)

        #expect(!matcher.matchesByKnownNames("alice", "alice@example.com"))
        #expect(matcher.needsDomain("alice", "alice@example.com"))
        #expect(await matcher.matches("alice", "alice@example.com"))
        #expect(server.loads == 1)
        #expect(matcher.matchesByKnownNames("alice", "alice@example.com"))
        #expect(!matcher.needsDomain("alice", "alice@example.org"))
    }

    /// サーバーのドメインを読めなければ、ログインに使った名前だけで比べる。
    @Test func comparesByLoginNameWhenDomainIsUnavailable() async {
        let matcher = matcher("social.example.com", server: Server(domain: nil))
        #expect(await matcher.matches("alice", "alice@social.example.com"))
        #expect(await !matcher.matches("alice", "alice@example.com"))
    }
}
