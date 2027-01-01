import OmlxConnectorCore
import XCTest

@testable import OmlxClaude

/// Re-reading oMLX 0.7.0's `integrations/claude.py` against the payload (round 7, C and the
/// 0.7.0 re-verification), plus the loopback proxy bypass.
final class PayloadParityTests: XCTestCase {

    private func env(
        crossSession: Bool = false, inherited: [String: Any] = [:],
        baseURL: String = "http://127.0.0.1:8000"
    ) -> [String: String] {
        LaunchSettings.overrides(
            baseURL: baseURL, authToken: .unknown, crossSession: crossSession, inheritedEnv: inherited)
    }

    // MARK: --cross-session (C)

    func testNonessentialTrafficIsLeftUnsetUnderCrossSession() {
        // oMLX leaves it unset with --cross-session, because cross-session messaging needs the
        // traffic it disables. It is a set-ness variable: "0" would still disable, so the key
        // has to be absent, and the granular opt-outs oMLX sets instead are asserted.
        XCTAssertEqual(env()["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"], "1")
        let cross = env(crossSession: true)
        XCTAssertNil(cross["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"])
        for key in ["DISABLE_AUTOUPDATER", "DISABLE_ERROR_REPORTING", "DISABLE_FEEDBACK_COMMAND",
                    "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY"] {
            XCTAssertEqual(cross[key], "1", key)
        }
    }

    func testCrossSessionIsReadLikeArgparse() {
        XCTAssertTrue(ProbeTarget.flagPresent("--cross-session", in: ["--cross-session"]))
        XCTAssertTrue(ProbeTarget.flagPresent("--cross-session", in: ["--model", "m", "--cross"]),
                      "an unambiguous prefix is the flag to argparse")
        XCTAssertFalse(ProbeTarget.flagPresent("--cross-session", in: ["--", "--cross-session"]),
                       "past `--` it belongs to Claude Code")
        XCTAssertFalse(ProbeTarget.flagPresent("--cross-session", in: ["--model", "m"]))
    }

    // MARK: NO_PROXY

    func testLoopbackBypassesAnyProxy() {
        // An HTTP(S)_PROXY inherited from the shell or set in settings would otherwise carry
        // the plaintext loopback session off the machine.
        XCTAssertEqual(env()["NO_PROXY"], "127.0.0.1,localhost,::1")
        XCTAssertEqual(env()["no_proxy"], "127.0.0.1,localhost,::1")
    }

    func testExistingNoProxyIsKeptAndOnlyTheMissingEntriesAdded() {
        func both(_ inherited: [String: Any]) -> [String?] {
            let e = env(inherited: inherited)
            return [e["NO_PROXY"], e["no_proxy"]]
        }
        let extended = "corp.internal,localhost,127.0.0.1,::1"
        XCTAssertEqual(both(["NO_PROXY": "corp.internal, localhost"]), [extended, extended],
                       "one spelling must not hide what the other exempts")
        XCTAssertEqual(both(["NO_PROXY": "a", "no_proxy": "b"]), ["a,127.0.0.1,localhost,::1", "b,127.0.0.1,localhost,::1"])
        XCTAssertEqual(both(["NO_PROXY": "*", "no_proxy": "b"]), ["*", "b,127.0.0.1,localhost,::1"])
        XCTAssertEqual(both(["NO_PROXY": "a", "no_proxy": " "]), Array(repeating: "a,127.0.0.1,localhost,::1", count: 2))
        XCTAssertEqual(both(["NO_PROXY": "*"]), ["*", "*"], "curl knows the star only when it stands alone")
    }

    func testTheResolvedHostIsBypassedWhateverItIs() {
        XCTAssertEqual(env(baseURL: "http://127.0.0.2:8000")["NO_PROXY"], "127.0.0.1,localhost,::1,127.0.0.2")
        XCTAssertEqual(env(baseURL: "http://[::1]:8000")["NO_PROXY"], "127.0.0.1,localhost,::1")
    }

    func testPayloadInheritsUserScopeOverTheProcessEnvironment() {
        // Ours outranks both, so what we extend is whichever would otherwise have won.
        func noProxy(_ environment: [String: String], _ user: [String: Any]) -> String? {
            (LaunchSettings.settingsPayload(
                baseURL: "http://127.0.0.1:8000", authToken: .unknown, environment: environment,
                userEnv: user)["env"] as? [String: String])?["NO_PROXY"]
        }
        XCTAssertEqual(noProxy(["NO_PROXY": "proc"], ["NO_PROXY": "user"]), "user,127.0.0.1,localhost,::1")
        XCTAssertEqual(noProxy(["NO_PROXY": "proc"], [:]), "proc,127.0.0.1,localhost,::1")
    }

    // MARK: 0.7.0 re-verification

    func testPlanModeKeepsManualApprovalSinceOursDisplacesOmlxs() throws {
        // oMLX passes --settings '{"useAutoModeDuringPlan":false}' only when the caller passes
        // no --settings. This launch always passes one, so the setting was silently dropped.
        let json = try LaunchSettings.settingsJSON(
            baseURL: "http://127.0.0.1:8000", authToken: .unknown, environment: [:])
        XCTAssertTrue(json.contains(#""useAutoModeDuringPlan":false"#), json)
    }

    func testAnthropicModelIsModelDependent() {
        XCTAssertTrue(LaunchSettings.modelDependentKeys.contains("ANTHROPIC_MODEL"))
    }

    func testBaselineIsTheVersionReadHere() {
        XCTAssertEqual(UpstreamWorkaround.lastVerifiedOmlxVersion, "0.8.10.dev2")
    }

    func testAutoModeServerIsOffAsInOmlx() {
        // Added in oMLX after 0.7.0: an auto-mode session would otherwise ask the server, here
        // the local one, to review actions, which it cannot do.
        XCTAssertEqual(env()["CLAUDE_CODE_AUTO_MODE_SERVER"], "0")
    }

    func testNothingInheritedCanPutTheProviderChoiceBack() {
        // With CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST set, Claude Code ignores the provider
        // switches and the base URL in settings, so the "0"s in --settings would do nothing and
        // a switch in the inherited environment would win. Both are removed before the exec.
        let removed = LaunchSettings.environmentKeysToRemove
        XCTAssertTrue(removed.contains("CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST"))
        XCTAssertTrue(removed.contains("ANTHROPIC_UNIX_SOCKET"), "it takes every request off the base URL")
        for key in LaunchSettings.providerSwitches { XCTAssertTrue(removed.contains(key), key) }
    }

    func testDisplacementNoticeNamesEveryPayloadKey() {
        for key in ["NO_PROXY", "no_proxy", "useAutoModeDuringPlan", "disableAutoMode"] {
            XCTAssertTrue(LaunchSettings.overrideKeyNames.contains(key), key)
        }
    }
}
