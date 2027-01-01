import XCTest

@testable import OmlxClaude
@testable import OmlxConnectorCore
@testable import OmlxConnectorMCP

/// The constraint `CLAUDE.md` calls "the one invariant that cannot regress".
///
/// Round 2 of verify found four reviewers independently reporting that `omlx-claude`
/// sat entirely outside it: a `grep` for the policy over `Sources/OmlxClaude/` returned
/// a single comment. The launcher would resolve any `OMLX_URL` and write it into
/// `ANTHROPIC_BASE_URL` at the highest precedence available, sending a whole session —
/// and the bearer token — anywhere it pointed, unwarned.
///
/// The policy now lives in `OmlxConnectorCore` so both entry points share **one**
/// implementation. Two copies of an invariant is one copy plus a future divergence.
final class LoopbackPolicyTests: XCTestCase {

    func testOnlyHttpAndHttpsAreAccepted() throws {
        for address in ["htps://gpu.lan:8000", "//gpu.lan:8000", "ftp://127.0.0.1:8000", "gpu.lan:8000", "localhost:8000",
                        "user:hunter2@gpu.lan:8000", "htps://user:hunter2@gpu.lan"] {
            XCTAssertThrowsError(
                try OmlxConfig.resolveBaseURL(
                    environment: ["OMLX_BASE_URL": address, "OMLX_ALLOW_REMOTE": "1"]), address
            ) {
                let message = describeForDisplay($0)
                XCTAssertTrue(message.contains("http:// or https://"), message)
                XCTAssertFalse(message.contains("hunter2"), message)
            }
        }
        XCTAssertNoThrow(try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": "HTTP://127.0.0.1:8000"]))
    }

    func testAcceptsEveryLoopbackForm() {
        for host in ["127.0.0.1", "127.1.2.3", "localhost", "LOCALHOST", "::1", "[::1]"] {
            XCTAssertTrue(LoopbackPolicy.isLoopback(host), "\(host) is loopback")
        }
    }

    func testRejectsRemoteAndNearMisses() {
        for host in ["api.openai.com", "192.168.0.10", "10.0.0.1", "127x.example.com",
                     "1270.0.0.1", "external.example"] {
            XCTAssertFalse(LoopbackPolicy.isLoopback(host), "\(host) is not loopback")
        }
    }

    func testRemoteOptInAcceptsOnlyTheLiteralOne() {
        XCTAssertTrue(LoopbackPolicy.allowsRemote(environment: ["OMLX_ALLOW_REMOTE": "1"]))
        for value in ["", "0", "true", "yes", "TRUE", " 1"] {
            XCTAssertFalse(
                LoopbackPolicy.allowsRemote(environment: ["OMLX_ALLOW_REMOTE": value]),
                "\(value) must not open the door")
        }
        XCTAssertFalse(LoopbackPolicy.allowsRemote(environment: [:]))
    }

    func testMCPRefusesAnAmbiguousSpellingEvenWithTheOptIn() {
        // Round 7: the MCP side asked only isLoopback, so with OMLX_ALLOW_REMOTE=1 an address
        // two parsers read differently (octal 0127.0.0.1 is 87.0.0.1 to the resolver) passed,
        // and the refusal without the opt-in advised setting it — the round-4 bypass the
        // launcher already closed. The opt-in means "this other machine is mine", which an
        // address that names two machines cannot be.
        let env = ["OMLX_BASE_URL": "http://0127.0.0.1:8000", "OMLX_ALLOW_REMOTE": "1"]
        XCTAssertThrowsError(try OmlxConfig.resolveBaseURL(environment: env)) { error in
            guard case OmlxError.ambiguousAddress(let host) = error else {
                return XCTFail("expected ambiguousAddress, got \(error)")
            }
            XCTAssertEqual(host, "0127.0.0.1")
            XCTAssertFalse((error.localizedDescription).contains("OMLX_ALLOW_REMOTE=1"),
                           "the opt-in must not be offered for an ambiguous address")
        }
        XCTAssertThrowsError(try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": "http://0127.0.0.1:8000"]))
    }

    func testMCPRemoteStillOpensWithTheOptIn() throws {
        // So the refusal above cannot pass by refusing everything.
        let url = try OmlxConfig.resolveBaseURL(
            environment: ["OMLX_BASE_URL": "http://gateway.corp:8000", "OMLX_ALLOW_REMOTE": "1"])
        XCTAssertEqual(url.host, "gateway.corp")
    }

    func testMCPServerStillUsesTheSamePolicy() {
        // The MCP side keeps its existing surface; it now forwards to Core rather than
        // carrying a second implementation. OmlxConnectorTests covers its behavior
        // unchanged — if that suite still passes, the forwarder is faithful.
        XCTAssertEqual(OmlxConfig.isLoopback("::1"), LoopbackPolicy.isLoopback("::1"))
        XCTAssertEqual(
            OmlxConfig.isLoopback("api.example.com"),
            LoopbackPolicy.isLoopback("api.example.com"))
    }
}

/// `omlx-claude` must refuse a non-loopback target exactly as the MCP server does.
final class LauncherLoopbackGateTests: XCTestCase {

    private func resolve(_ args: [String], _ env: [String: String] = [:]) -> Result<
        URL, LaunchError
    > {
        ProbeTarget.resolveChecked(arguments: args, environment: env, serverFile: { .absent })
    }

    func testDefaultIsAllowed() throws {
        XCTAssertEqual(try resolve([]).get().absoluteString, "http://127.0.0.1:8000")
    }

    func testRemoteOmlxUrlIsRefused() {
        // Reproduced live in round 2 before this gate existed:
        //   OMLX_URL=https://external.example/api omlx-claude
        // resolved, and would have been asserted into ANTHROPIC_BASE_URL.
        // Spelled as plain http since round 8: an https URL or a path is now refused before the
        // loopback question is asked (omlx launch cannot use either), which would make this
        // test pass for the wrong reason.
        guard case .failure(let error) = resolve([], ["OMLX_URL": "http://external.example:8000"])
        else { return XCTFail("a remote OMLX_URL must be refused") }
        guard case .nonLoopbackRefused(let host, _) = error else {
            return XCTFail("wrong error: \(error)")
        }
        XCTAssertEqual(host, "external.example")
    }

    func testRemoteHostFlagIsRefused() {
        guard case .failure = resolve(["--host", "gateway.corp"]) else {
            return XCTFail("a remote --host must be refused")
        }
    }

    func testRemoteIsPermittedWithTheExplicitOptIn() throws {
        let url = try resolve(
            ["--host", "gateway.corp"], ["OMLX_ALLOW_REMOTE": "1"]
        ).get()
        XCTAssertEqual(url.absoluteString, "http://gateway.corp:8000")
    }

    func testOptInAcceptsOnlyTheLiteralOne() {
        guard case .failure = resolve(["--host", "gateway.corp"], ["OMLX_ALLOW_REMOTE": "true"])
        else { return XCTFail("only \"1\" may open the door") }
    }

    func testHttpsOmlxUrlIsRefusedBecauseOmlxLaunchSpeaksHttpOnly() {
        // Round 8 (A4): this used to pin https loopback as allowed. The gate is still about
        // where content goes — but `omlx launch` builds http://host:port whatever OMLX_URL
        // says, so an https value would be checked here and replaced there.
        guard case .failure = resolve([], ["OMLX_URL": "https://127.0.0.1:8443"]) else {
            return XCTFail("an https OMLX_URL cannot be passed to omlx launch")
        }
    }
}

/// Round 1 fixed a SIGTRAP on `--host ::1` by bracketing anything containing a colon.
/// Round 2's adversarial pass showed that admitted garbage instead: `--host evil.com:9999`
/// became `http://[evil.com:9999]:8000` and the "unusable address" error became
/// unreachable. Bracketing now requires an actual IPv6 literal.
final class IPv6BracketingTests: XCTestCase {

    private func resolve(_ args: [String]) -> URL? {
        ProbeTarget.resolve(arguments: args, environment: ["OMLX_ALLOW_REMOTE": "1"], serverFile: { .absent })
    }

    func testRealIPv6LiteralsAreBracketed() {
        XCTAssertEqual(resolve(["--host", "::1"])?.absoluteString, "http://[::1]:8000")
        XCTAssertEqual(resolve(["--host", "[::1]"])?.absoluteString, "http://[::1]:8000")
        XCTAssertEqual(
            resolve(["--host", "2001:db8::1"])?.absoluteString, "http://[2001:db8::1]:8000")
    }

    func testColonBearingNonAddressesAreRefused() {
        // Each of these resolved to a usable-looking URL before this fix.
        for host in ["evil.com:9999", "x:y", "127.0.0.1:1", "host:80:80"] {
            XCTAssertNil(resolve(["--host", host]), "\(host) is not an address")
        }
    }

    func testZoneIdentifierIsPreserved() {
        // Link-local addresses legitimately carry a zone.
        XCTAssertEqual(
            resolve(["--host", "fe80::1%en0"])?.absoluteString, "http://[fe80::1%25en0]:8000")
    }
}

/// oMLX parses its flags with argparse, which accepts any unambiguous prefix. Round 2
/// proved — by running oMLX's own parser — that `--ho 127.0.0.1` is honoured there while
/// being invisible here, so a user who explicitly typed localhost could have the session
/// routed to whatever `OMLX_URL` held.
final class ArgparseAbbreviationTests: XCTestCase {

    func testUnambiguousPrefixesResolveLikeArgparse() {
        XCTAssertEqual(ProbeTarget.value(of: "--host", in: ["--ho", "h"]), "h")
        XCTAssertEqual(ProbeTarget.value(of: "--port", in: ["--po", "8001"]), "8001")
        XCTAssertEqual(ProbeTarget.value(of: "--port", in: ["--p", "8001"]), "8001")
        XCTAssertEqual(ProbeTarget.value(of: "--api-key", in: ["--ap", "k1"]), "k1")
        XCTAssertEqual(ProbeTarget.value(of: "--api-key", in: ["--a=k2"]), "k2")
    }

    func testAmbiguousPrefixesAreNotClaimed() {
        // `--h` could be --host or --haiku; argparse errors rather than guessing, and
        // we must not silently pick one.
        XCTAssertNil(ProbeTarget.value(of: "--host", in: ["--h", "h"]))
    }

    func testAPrefixOfAnotherOptionIsNotOurs() {
        XCTAssertNil(ProbeTarget.value(of: "--host", in: ["--ha", "some-model"]))
        XCTAssertNil(ProbeTarget.value(of: "--port", in: ["--opus", "m"]))
    }

    func testAbbreviationsObeyTheSameLastWinsAndDelimiterRules() {
        XCTAssertEqual(
            ProbeTarget.value(of: "--host", in: ["--host", "first", "--ho", "last"]), "last")
        XCTAssertNil(ProbeTarget.value(of: "--host", in: ["--", "--ho", "h"]))
    }

    func testExactSpellingStillWins() {
        XCTAssertEqual(ProbeTarget.value(of: "--host", in: ["--host", "h"]), "h")
    }
}

/// Round 3 found the gate was a string test, not an address test, and that the
/// near-miss fixtures above could not have caught it: every one of them breaks on the
/// character immediately after `127` (`x`, `0`), so none exercises a legitimate dot.
///
/// These cases are written to fail against `hasPrefix("127.")`. If a future change
/// makes them pass without also passing `testRejectsRemoteAndNearMisses`, the gate has
/// regressed to text matching again.
final class LoopbackIsAddressNotTextTests: XCTestCase {

    func testRegistrableNamesBeginningWith127AreNotLoopback() {
        // RFC 1123 permits a DNS label to start with a digit, so every one of these is
        // an ordinary hostname an attacker can register and point anywhere.
        for host in ["127.evil.example", "127.0.0.1.attacker.example",
                     "127.attacker.tld", "127.0.0.1.evil.com"] {
            XCTAssertFalse(LoopbackPolicy.isLoopback(host), "\(host) is a DNS name, not 127/8")
        }
    }

    func testEveryLoopbackAddressInThe127Block() {
        for host in ["127.0.0.1", "127.1.2.3", "127.255.255.254", "127.0.0.53"] {
            XCTAssertTrue(LoopbackPolicy.isLoopback(host), "\(host) is in 127/8")
        }
    }

    func testThisMachineInAnotherSpellingIsToldToBeWrittenPlainly() {
        // These were accepted until `main` (0.3.0) and this branch were merged: every parser
        // agrees on them, and refusing them as *remote* had sent users to OMLX_ALLOW_REMOTE.
        // `.nonCanonical` has neither problem, since its message says how to write the address.
        // One short list of spellings is easier to keep right than a list plus exceptions.
        XCTAssertEqual(LoopbackPolicy.classify("[::1]"), .loopback)
        for host in ["0:0:0:0:0:0:0:1", "0000:0000:0000:0000:0000:0000:0000:0001", "::0001",
                     "::ffff:127.0.0.1", "::1%lo0", "127.1", "2130706433", "0x7f.0.0.1",
                     "127.0.0.1.", "localhost.", "[127.0.0.1]", "[::1", "[[::1]]"] {
            XCTAssertEqual(LoopbackPolicy.classify(host), .nonCanonical, host)
        }
        XCTAssertEqual(LoopbackPolicy.classify("::ffff:8.8.8.8"), .remote)
        XCTAssertEqual(LoopbackPolicy.classify("fe80::1%en0"), .remote)
    }

    func testAPercentSignDoesNotTurnANameIntoAnAddress() {
        // Found in the review of PR #28: the zone id was cut off before the address was read,
        // for IPv4 too, so this name was 127.0.0.1 to the gate. A URL writes it as %25.
        for host in ["127.0.0.1%.evil.invalid", "127.0.0.1%evil.invalid", "localhost%.evil.invalid"] {
            XCTAssertEqual(LoopbackPolicy.classify(host), .nonCanonical, host)
        }
        XCTAssertThrowsError(try OmlxConfig.resolveBaseURL(
            environment: ["OMLX_BASE_URL": "http://127.0.0.1%25.evil.invalid:8000", "OMLX_ALLOW_REMOTE": "1"]))
    }

    func testTheOptInDoesNotBypassANonCanonicalSpelling() {
        // Round 6, from the adversarial reviewer: `--host 0127.0.0.1` was refused as a
        // "non-loopback host" and the message told the user to set OMLX_ALLOW_REMOTE=1.
        // Doing so let it through — so the remediation path walked the user straight back
        // into the round-4 octal defect, with a green preflight against the real local
        // server on the way.
        //
        // The opt-in exists for "this remote machine is mine". It cannot cover "this
        // spelling means different things to different parsers", because there the user
        // has not named a machine at all: content goes somewhere they did not choose.
        for host in ["0127.0.0.1", "0127.13.37.42", "::ffff:0127.0.0.1"] {
            XCTAssertEqual(
                LoopbackPolicy.classify(host), .nonCanonical,
                "\(host) is ambiguous, not remote — the opt-in must not cover it")
        }
    }

    func testRemoteAndNonCanonicalAreDifferentVerdicts() {
        // They need different messages: one is "set the opt-in if you meant it", the other
        // is "write the address canonically". Reporting the second as the first is what
        // produced the advice above.
        XCTAssertEqual(LoopbackPolicy.classify("api.example.com"), .remote)
        XCTAssertEqual(LoopbackPolicy.classify("8.8.8.8"), .remote)
        XCTAssertEqual(LoopbackPolicy.classify("127.0.0.1"), .loopback)
        XCTAssertEqual(LoopbackPolicy.classify("::1"), .loopback)
    }

    func testNonCanonicalIPv4SpellingsAreRefused() {
        // `inet_pton` on BSD reads a leading-zero field as decimal; the system resolver
        // and Claude Code's WHATWG URL parser read it as octal. So `0127.13.37.42`
        // passed this gate as 127.13.37.42 while `ping` and `new URL()` both resolve it
        // to 87.13.37.42 — routable space. Only the first octet was inspected, so all of
        // 87.0.0.0/8 was reachable, and the preflight (URLSession, which agrees with
        // inet_pton) reported a green light against the real local server on the way.
        //
        // The gate now demands the host already be its own canonical form, so any
        // spelling the two parsers could disagree about is refused outright rather than
        // resolved by whichever one we happened to call.
        for host in ["0127.0.0.1", "00127.0.0.1", "0127.13.37.42", "127.00.0.1",
                     "127.0.0.01", "0x7f.0.0.1", "2130706433", "127.1"] {
            XCTAssertFalse(
                LoopbackPolicy.isLoopback(host),
                "\(host) is not canonical — the resolver may read it differently than we do")
        }
    }

    func testCanonicalIPv4LoopbackStillWorks() {
        // The refusal above must not cost the spelling everyone actually uses.
        for host in ["127.0.0.1", "127.1.2.3", "127.255.255.254"] {
            XCTAssertTrue(LoopbackPolicy.isLoopback(host), "\(host) is canonical 127/8")
        }
    }

    func testOctalDoesNotSurviveTheIPv4MappedRoute() {
        // The v4 form was fixed and the v4-mapped-in-v6 form was not, because
        // parseCanonicalIPv6's "re-parse and compare bytes" guard is a tautology:
        // inet_pton(inet_ntop(x)) == x always holds, proved across 11 spellings. So v6 had
        // no canonicalization at all, and `::ffff:0127.13.37.42` reached
        // isIPv6Loopback with bytes 127.13.37.42 and was called loopback.
        //
        // Node rejects that URL today, which is *not* the reason it must be refused here:
        // relying on a downstream parser happening to reject an address is the same
        // reasoning that produced the original octal defect, where the preflight "worked"
        // only because URLSession happened to agree with inet_pton.
        for host in ["::ffff:0127.13.37.42", "::ffff:127.0.0.01", "::ffff:0127.0.0.1"] {
            XCTAssertFalse(
                LoopbackPolicy.isLoopback(host),
                "\(host) embeds a non-canonical IPv4 literal")
        }
    }

    func testNonLoopbackAddressesAndNamesStayRefused() {
        for host in ["128.0.0.1", "126.255.255.255", "0.0.0.0", "::",
                     "10.0.0.1", "api.openai.com", "localhost.evil.example"] {
            XCTAssertFalse(LoopbackPolicy.isLoopback(host), "\(host) must not be loopback")
        }
    }
}
