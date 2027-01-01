import Foundation
import XCTest

@testable import OmlxConnectorMCP

/// PR #28 verify report, rows 1 and 9: the gate used to accept any host that started
/// with the text `127.`, so `127.evil.invalid` (a legal DNS name, since a label may
/// begin with a digit) and the typo `127.0.0.256` passed without `OMLX_ALLOW_REMOTE`.
/// Only canonical spellings of this machine are accepted now, and a spelling that two
/// parsers could read as different addresses (`0127.13.37.42`, octal to some, decimal
/// to others) stays refused.
final class LoopbackSpellingTests: XCTestCase {

    func testCanonicalLoopbackSpellingsAreAccepted() {
        for host in [
            "127.0.0.1", "127.1.2.3", "127.0.0.0", "127.255.255.255", "127.10.200.3",
            "localhost", "LOCALHOST", "LocalHost",
            "::1", "[::1]",
        ] {
            XCTAssertTrue(OmlxConfig.isLoopback(host), "\(host) is this machine")
        }
    }

    func testHostsThatOnlyStartWith127AreRefused() {
        for host in [
            "127.evil.invalid",
            "127.0.0.1.evil.invalid",
            "127.0.0.256",
            "127.256.0.1",
            "127.0.0",
            "127.1",
            "127.",
            "127",
            "127.0.0.1.",
            "127..0.1",
            "127.0.0.-1",
            "127.0.0.+1",
            "127.0.0.1 ",
            " 127.0.0.1",
            "127.0.0.1:8000",
            "127.0.0.4294967297",
        ] {
            XCTAssertFalse(OmlxConfig.isLoopback(host), "\(host) is not a canonical loopback address")
        }
    }

    func testAmbiguousSpellingsOfALoopbackAddressAreRefused() {
        // Report row 9: a plain `inet_pton` fix would start to accept the first of these,
        // which BSD's `inet_pton` reads as 127.13.37.42 and `inet_aton` as 87.13.37.42.
        for host in [
            "0127.13.37.42",
            "0127.0.0.1",
            "127.0.0.01",
            "127.000.000.001",
            "0x7f.0.0.1",
            "0x7f000001",
            "2130706433",
            "127.0.1",
            "１２７.0.0.1",  // full-width digits
            "localhost.",
            "localhost.evil.invalid",
            "::ffff:127.0.0.1",
            "0:0:0:0:0:0:0:1",
            "::01",
            "::1%lo0",
            "[::1",
            "::1]",
            "[[::1]]",
            "",
        ] {
            XCTAssertFalse(OmlxConfig.isLoopback(host), "\(host) is not accepted as loopback")
        }
    }

    func testResolveRefusesLookalikeHosts() {
        for raw in [
            "http://127.evil.invalid",
            "http://127.0.0.1.evil.invalid:8000",
            "http://127.0.0.256",
        ] {
            XCTAssertThrowsError(
                try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": raw]),
                "\(raw) must not pass the gate"
            ) { error in
                guard case OmlxError.nonLoopbackRefused = error else {
                    return XCTFail("expected nonLoopbackRefused for \(raw), got \(error)")
                }
            }
        }
    }

    func testResolveRefusesAnUnclearSpellingAsWrittenInTheURL() {
        // `URL.host` decodes percent signs and drops brackets, so the check has to look at the
        // host as written (#35). None of these gets the advice to set OMLX_ALLOW_REMOTE.
        for raw in [
            "http://0127.13.37.42:8000", "http://127.1:8000", "http://127%2E0%2E0%2E1:8000",
            "http://%6cocalhost:8000", "http://[127.0.0.1]:8000", "http://[::ffff:127.0.0.1]:8000",
        ] {
            XCTAssertThrowsError(
                try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": raw, "OMLX_ALLOW_REMOTE": "1"]),
                "\(raw) must not pass the gate"
            )
        }
    }

    func testResolveAcceptsCanonicalLoopbackURLs() throws {
        for raw in ["http://127.0.0.1:8000", "http://127.9.8.7:8000", "http://localhost:8000", "http://[::1]:8000"] {
            XCTAssertNoThrow(
                try OmlxConfig.resolveBaseURL(environment: ["OMLX_BASE_URL": raw]),
                "\(raw) is this machine")
        }
    }

    func testOptInStillAdmitsANamedRemoteMachine() throws {
        // Unchanged by the stricter spelling: the opt-in still covers another machine.
        let url = try OmlxConfig.resolveBaseURL(environment: [
            "OMLX_BASE_URL": "http://127.evil.invalid:8000",
            "OMLX_ALLOW_REMOTE": "1",
        ])
        XCTAssertEqual(url.host, "127.evil.invalid")
    }
}
