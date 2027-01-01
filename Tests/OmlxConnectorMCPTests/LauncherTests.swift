import XCTest

@testable import OmlxClaude

/// `--host`, `--port` and `--api-key` belong to oMLX and never reach Claude Code, so
/// the launcher reads them without consuming them.
///
/// Every case below except the first two is a defect this suite was written to pin
/// down after verify on PR #7 — the shell wrapper this command replaces, and the
/// first cut of this command, got them wrong in ways that were either silent or
/// fatal.
final class ProbeTargetFlagScanTests: XCTestCase {

    func testReadsSpaceSeparatedFlag() {
        XCTAssertEqual(ProbeTarget.value(of: "--host", in: ["--host", "h"]), "h")
    }

    func testReadsEqualsSeparatedFlag() {
        XCTAssertEqual(ProbeTarget.value(of: "--port", in: ["--port=8080"]), "8080")
    }

    func testLastOccurrenceWins() {
        // argparse's `store` action keeps the LAST occurrence. Taking the first
        // meant a shell alias carrying --host, plus a user override, made us probe
        // and — far worse — write into ANTHROPIC_BASE_URL a host oMLX was not
        // serving. Content would leave for somewhere the user did not choose.
        XCTAssertEqual(
            ProbeTarget.value(of: "--host", in: ["--host", "gateway", "--host", "127.0.0.1"]),
            "127.0.0.1")
        XCTAssertEqual(
            ProbeTarget.value(of: "--port", in: ["--port=1", "--port", "2"]), "2")
    }

    func testValuelessOccurrenceDoesNotHideALaterValidOne() {
        // Previously the first occurrence followed by another flag returned nil
        // outright, abandoning the rest of the array.
        XCTAssertEqual(
            ProbeTarget.value(of: "--host", in: ["--host", "--port", "8001", "--host", "h"]),
            "h")
    }

    func testStopsAtTheDoubleDashDelimiter() {
        // Past `--`, arguments belong to Claude Code; oMLX's argparse does not
        // consume them and neither may we.
        XCTAssertNil(ProbeTarget.value(of: "--host", in: ["--", "--host", "h"]))
        XCTAssertEqual(
            ProbeTarget.value(of: "--host", in: ["--host", "mine", "--", "--host", "theirs"]),
            "mine")
    }

    func testTrailingFlagWithNoValueIsNotAValue() {
        XCTAssertNil(ProbeTarget.value(of: "--host", in: ["--host"]))
    }

    func testEmptyValueIsReadLikeArgparse() {
        // Round 8 (A4): this used to pin nil. argparse binds an empty value and keeps the last
        // occurrence, so `--host 10.0.0.5 --host=` leaves oMLX with "" — which its
        // `args.host or settings.server.host` then skips. Returning the earlier "10.0.0.5"
        // checked an address oMLX would not use. Resolution treats "" as absent.
        XCTAssertEqual(ProbeTarget.value(of: "--host", in: ["--host="]), "")
        XCTAssertEqual(ProbeTarget.value(of: "--host", in: ["--host", "10.0.0.5", "--host", ""]), "")
    }
}

/// Building the address to probe. The old implementation kept only host and port and
/// rebuilt `http://host:port` from scratch, which silently dropped TLS and any path,
/// produced an unparseable string for IPv6, and then force-unwrapped the result.
final class ProbeTargetResolveTests: XCTestCase {

    /// These cases are about URL *assembly*, so they opt in to remote explicitly. The
    /// loopback gate itself is covered in LoopbackGateTests — keeping the two apart is
    /// deliberate: before round 2 these very fixtures (`https://server.example:8443/api`)
    /// were pinning acceptance of a remote address as correct behavior, which is exactly
    /// the defect four reviewers reported. They may assert scheme/path preservation; they
    /// may not stand in for the policy.
    private func resolve(_ args: [String], _ env: [String: String] = [:]) -> URL? {
        var environment = env
        environment["OMLX_ALLOW_REMOTE"] = "1"
        return ProbeTarget.resolve(arguments: args, environment: environment, serverFile: { .absent })
    }

    func testDefault() {
        XCTAssertEqual(resolve([])?.absoluteString, "http://127.0.0.1:8000")
    }

    func testFlags() {
        XCTAssertEqual(
            resolve(["--host", "192.168.1.9", "--port", "8001"])?.absoluteString,
            "http://192.168.1.9:8001")
    }

    func testOmlxUrlWithASchemeOrPathOmlxCannotUseIsRefused() {
        // Round 8 (A4): this used to pin `https://server.example:8443/api` being kept whole.
        // That kept it whole on this side only: `omlx launch` never reads OMLX_URL and builds
        // `http://host:port` itself, so the check and the assertion described one server and
        // oMLX connected to another. OMLX_URL is now translated into --host/--port, and what
        // cannot be translated is refused instead of silently downgraded.
        XCTAssertNil(resolve([], ["OMLX_URL": "https://server.example:8443/api"]))
        XCTAssertNil(resolve([], ["OMLX_URL": "http://server.example:8443/api"]))
    }

    func testFlagsOverrideOnlyWhatTheyName() {
        XCTAssertEqual(
            resolve(["--port", "9000"], ["OMLX_URL": "http://server.example:8443"])?.absoluteString,
            "http://server.example:9000")
    }

    func testUnusableHostReturnsNilRatherThanCrashing() {
        // Any of these used to reach `URL(string:)!` and take the process down with
        // SIGTRAP and no message at all.
        XCTAssertNil(resolve(["--host", "a b c"]))
        XCTAssertNil(resolve(["--host", "a|b"]))
    }

    func testNonNumericOrOutOfRangePortIsRefused() {
        XCTAssertNil(resolve(["--port", "not-a-number"]))
        XCTAssertNil(resolve(["--port", "70000"]))
        XCTAssertNil(resolve(["--port", "-1"]))
    }

    func testUnparseableOmlxUrlIsRefusedRatherThanSilentlyDefaulted() {
        // Falling back to the default would point the session at a different server
        // than the operator named, without saying so.
        XCTAssertNil(resolve([], ["OMLX_URL": "not a url"]))
        XCTAssertNil(resolve([], ["OMLX_URL": "server.example:8443"]))  // no scheme
    }

    func testModelsEndpointAppendsToAnyExistingPath() {
        // `resolveChecked` no longer produces a base with a path; `modelsEndpoint` still must
        // not drop one, so it is handed one directly.
        let base = URL(string: "https://server.example:8443/api")!
        XCTAssertEqual(
            ProbeTarget.modelsEndpoint(base: base).absoluteString,
            "https://server.example:8443/api/v1/models")
        let plain = resolve([])!
        XCTAssertEqual(
            ProbeTarget.modelsEndpoint(base: plain).absoluteString,
            "http://127.0.0.1:8000/v1/models")
    }
}

/// Which credential the launcher uses, and — the part it got wrong — when it must
/// admit it does not know.
final class AuthTokenResolutionTests: XCTestCase {

    func testApiKeyFlagWins() {
        XCTAssertEqual(
            ProbeTarget.resolveAuthToken(arguments: ["--api-key", "secret"], environment: [:]),
            .known("secret"))
    }

    func testEnvironmentTokenIsUsedWhenNoFlagIsGiven() {
        XCTAssertEqual(
            ProbeTarget.resolveAuthToken(arguments: [], environment: ["OMLX_TOKEN": "t"]),
            .known("t"))
    }

    func testFlagOutranksEnvironment() {
        XCTAssertEqual(
            ProbeTarget.resolveAuthToken(
                arguments: ["--api-key", "flag"], environment: ["OMLX_TOKEN": "env"]),
            .known("flag"))
    }

    func testUnknownWhenNeitherIsGiven() {
        // The launcher used to substitute the literal "omlx" here and assert it over
        // whatever oMLX had configured — the one thing LaunchSettings' own doc
        // comment says must never be guessed.
        XCTAssertEqual(ProbeTarget.resolveAuthToken(arguments: [], environment: [:]), .unknown)
    }
}

/// The settings override is the reason this command exists, so what it does and does
/// not claim to control is worth pinning down.
final class LaunchSettingsTests: XCTestCase {

    func testOverridesCarryTheKeysSettingsFilesShadow() throws {
        let json = try LaunchSettings.settingsJSON(
            baseURL: "http://127.0.0.1:8000", authToken: .known("omlx"))
        // The payload carries non-`env` members since #11, so it is [String: Any] now and
        // `env` has to be unwrapped on its own.
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let env = try XCTUnwrap(parsed?["env"] as? [String: String])

        XCTAssertEqual(env["ANTHROPIC_BASE_URL"], "http://127.0.0.1:8000")
        XCTAssertEqual(env["ANTHROPIC_AUTH_TOKEN"], "omlx")
        XCTAssertEqual(env["ANTHROPIC_API_KEY"], "")
        // A normal timeout aborts local inference mid-generation — a cold model load
        // alone can outlast it.
        XCTAssertEqual(env["API_TIMEOUT_MS"], "3000000")
    }

    func testUnknownTokenIsNotAsserted() throws {
        // With no --api-key and no OMLX_TOKEN we do not know what oMLX configured, so
        // overriding would replace a working credential with a guess.
        let json = try LaunchSettings.settingsJSON(
            baseURL: "http://127.0.0.1:8000", authToken: .unknown)
        let parsed = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let env = try XCTUnwrap(parsed?["env"] as? [String: String])

        XCTAssertNil(env["ANTHROPIC_AUTH_TOKEN"])
        XCTAssertEqual(env["ANTHROPIC_BASE_URL"], "http://127.0.0.1:8000")
    }

    func testUnknownTokenMakesTheAuthKeyReportable() {
        // Anything we decline to assert has to be something we warn about instead.
        XCTAssertTrue(
            LaunchSettings.reportableKeys(authToken: .unknown).contains("ANTHROPIC_AUTH_TOKEN"))
        XCTAssertFalse(
            LaunchSettings.reportableKeys(authToken: .known("t")).contains("ANTHROPIC_AUTH_TOKEN"))
    }

    func testOverridesClaimNoModelDependentKey() throws {
        let overrides = LaunchSettings.overrides(baseURL: "http://x", authToken: .known("t"))
        for key in LaunchSettings.modelDependentKeys {
            XCTAssertNil(overrides[key], "\(key) must not be guessed at")
        }
    }

    func testDisable1MContextIsStillSentButNotClaimedAsTheFix() throws {
        // Kept because it is correct for model IDs Claude Code recognizes, and inert
        // otherwise. What was wrong was the documentation calling it the #2716 fix:
        // oMLX-served IDs are never recognized, so it does not bound those sessions.
        // See issue #6. This test pins the behavior; the prose is fixed elsewhere.
        let overrides = LaunchSettings.overrides(baseURL: "http://x", authToken: .known("t"))
        XCTAssertEqual(overrides["CLAUDE_CODE_DISABLE_1M_CONTEXT"], "1")
    }

    func testReportsModelDependentKeysFoundInUserSettings() {
        let settings: [String: Any] = [
            "env": [
                "CLAUDE_CODE_MAX_CONTEXT_TOKENS": "200000",
                "ANTHROPIC_DEFAULT_OPUS_MODEL": "something",
                "SOMETHING_UNRELATED": "1",
            ]
        ]
        XCTAssertEqual(
            LaunchSettings.unwinnableConflicts(userSettings: settings, authToken: .known("t")),
            ["ANTHROPIC_DEFAULT_OPUS_MODEL", "CLAUDE_CODE_MAX_CONTEXT_TOKENS"])
    }

    func testReportsAuthTokenConflictOnlyWhenWeCannotWinIt() {
        let settings: [String: Any] = ["env": ["ANTHROPIC_AUTH_TOKEN": "theirs"]]
        XCTAssertEqual(
            LaunchSettings.unwinnableConflicts(userSettings: settings, authToken: .unknown),
            ["ANTHROPIC_AUTH_TOKEN"])
        XCTAssertEqual(
            LaunchSettings.unwinnableConflicts(userSettings: settings, authToken: .known("t")),
            [])
    }

    func testKeysWeDoOverrideAreNotReportedAsUnwinnable() {
        let settings: [String: Any] = ["env": ["ANTHROPIC_BASE_URL": "https://elsewhere"]]
        XCTAssertEqual(
            LaunchSettings.unwinnableConflicts(userSettings: settings, authToken: .known("t")), [])
    }

    func testAbsentOrShapelessSettingsReportNothing() {
        XCTAssertEqual(
            LaunchSettings.unwinnableConflicts(userSettings: [:], authToken: .known("t")), [])
        XCTAssertEqual(
            LaunchSettings.unwinnableConflicts(
                userSettings: ["env": "not an object"], authToken: .known("t")), [])
    }

    func testTheManagedRefusalSaysWhyAndWhatToDo() {
        // The verdict is unit-tested and mutation-proven; the two lines in main.swift that
        // act on it are not, because that file execs. Pinning the message is what can be
        // checked here — a refusal whose text went empty would still "work" and tell the user
        // nothing, and this one has to explain that the address checked moments earlier is
        // not the address the session would use.
        let text = LaunchError.managedBaseURLRefused(host: "policy.corp").errorDescription ?? ""
        XCTAssertTrue(text.contains("policy.corp"))
        XCTAssertTrue(text.contains("managed"))
        XCTAssertTrue(text.contains("declines"), "must say it is refusing, not warning")
        XCTAssertFalse(
            text.contains("OMLX_ALLOW_REMOTE"),
            "the opt-in cannot override a managed setting; offering it would be the round-6 defect again")
    }

    func testAManagedRemoteBaseURLIsRefused_NotMerelyNamed() {
        // Round 6: the warning existed and the launch proceeded anyway. Naming a conflict we
        // cannot win is worth doing, but on ANTHROPIC_BASE_URL specifically it is not enough
        // — the gate would have verified 127.0.0.1 while the session left for the policy
        // endpoint, bearer token included. That is the invariant, not a warning about it.
        //
        // We cannot override managed settings. We can decline to launch into them.
        XCTAssertEqual(
            LaunchSettings.managedBaseURLVerdict(
                managedSettings: ["env": ["ANTHROPIC_BASE_URL": "https://policy.corp/api"]]),
            .refuse(host: "policy.corp"))
    }

    func testAManagedLoopbackBaseURLIsFine() {
        // A policy pointing at this machine is not a leak, and refusing it would break a
        // legitimate managed setup for no gain.
        XCTAssertEqual(
            LaunchSettings.managedBaseURLVerdict(
                managedSettings: ["env": ["ANTHROPIC_BASE_URL": "http://127.0.0.1:8000"]]),
            .proceed)
        XCTAssertEqual(LaunchSettings.managedBaseURLVerdict(managedSettings: [:]), .proceed)
    }

    func testAManagedSpellingTwoParsersReadDifferentlyIsRefused() {
        // Round 7 A3: Foundation found no host (or 127.0.0.1) where Claude Code's WHATWG parser
        // finds evil.com, and the nil-host branch returned `.proceed` — fail-open.
        for raw in ["http://evil.com\\@127.0.0.1:8000/", " https://evil.example", "http:evil.com"] {
            guard case .refuseUnusable = LaunchSettings.managedBaseURLVerdict(
                managedSettings: ["env": ["ANTHROPIC_BASE_URL": raw]])
            else { XCTFail("managed \(raw.debugDescription) must be refused"); continue }
        }
    }

    func testAManagedAmbiguousBaseURLIsRefusedToo() {
        // Same reasoning as the launcher's own gate: an address two parsers read differently
        // is not one the operator can be vouching for.
        XCTAssertEqual(
            LaunchSettings.managedBaseURLVerdict(
                managedSettings: ["env": ["ANTHROPIC_BASE_URL": "http://0127.0.0.1:8000"]]),
            .refuse(host: "0127.0.0.1"))
    }

    func testManagedConflictOnAnOverriddenKeyIsStillReported() {
        // Round 5: four places — including the shipped --help text — claimed this command
        // warns when it can see a managed ANTHROPIC_BASE_URL. It did not, because that key
        // is one we normally *win*, so it was absent from reportableKeys and no scope could
        // report it. On a managed Mac the gate then greenlights 127.0.0.1 while the session
        // leaves for the policy endpoint, bearer token included.
        //
        // Merging every scope into one dictionary made this unfixable: a merged key cannot
        // be attributed. Managed scope is now read separately.
        XCTAssertEqual(
            LaunchSettings.managedConflicts(
                managedSettings: ["env": ["ANTHROPIC_BASE_URL": "https://policy.corp"]]),
            ["ANTHROPIC_BASE_URL"])
    }

    func testAnOrdinaryUserSettingIsNotReportedAsManaged() {
        // The reason the key could not simply be added to reportableKeys: doing so would
        // have warned every ordinary user about a key we do override successfully.
        XCTAssertEqual(
            LaunchSettings.unwinnableConflicts(
                userSettings: ["env": ["ANTHROPIC_BASE_URL": "https://mine"]],
                authToken: .known("t")),
            [])
    }

    func testManagedScopePathsAreReadSeparately() {
        let managed = LaunchSettings.managedScopePaths().map(\.path)
        XCTAssertTrue(managed.contains { $0.contains("managed-settings.json") })
        // And must not appear in the mergeable set, or attribution is lost again.
        let mergeable = LaunchSettings.settingsScopePaths(
            home: URL(fileURLWithPath: "/h"), workingDirectory: URL(fileURLWithPath: "/w")
        ).map(\.path)
        XCTAssertFalse(mergeable.contains { $0.contains("managed-settings.json") })
    }

    func testSettingsScopesCoverMoreThanTheGlobalFile() {
        // Project and local settings shadow inherited environment just as the global
        // file does; reporting only the global one left the promise half-kept.
        let scopes = LaunchSettings.settingsScopePaths(
            home: URL(fileURLWithPath: "/home/u"),
            workingDirectory: URL(fileURLWithPath: "/w"))
        let joined = scopes.map(\.path)
        XCTAssertTrue(joined.contains("/home/u/.claude/settings.json"))
        XCTAssertTrue(joined.contains("/w/.claude/settings.json"))
        XCTAssertTrue(joined.contains("/w/.claude/settings.local.json"))
    }

    func testMissingSettingsFileIsNotAnError() {
        XCTAssertTrue(
            LaunchSettings.loadUserSettings(paths: [URL(fileURLWithPath: "/nonexistent/s.json")])
                .isEmpty)
    }
}

/// Auto mode is Claude Code's built-in starting mode on Pro/Max/Team, and it hands
/// oversight to a classifier rather than to the operator. That premise assumes the acting
/// model is a hosted one; this command replaces it with a local one, so the launch turns
/// auto mode off. Issue #11.
final class AutoModeOptInTests: XCTestCase {

    func testOptInAcceptsOnlyLiteralOne() {
        // Same rule as OMLX_ALLOW_REMOTE, for the same reason: a lenient parse here
        // silently restores the mode the whole change exists to disable. The near-misses
        // are the point — a `!= nil` or a truthy parse passes none of them.
        for spelling in ["true", "TRUE", "yes", "on", "01", " 1", "1 ", "0", "", "disable"] {
            XCTAssertFalse(
                LaunchSettings.autoModeOptIn(environment: ["OMLX_ALLOW_AUTO_MODE": spelling]),
                "\(String(reflecting: spelling)) must not count as opting in")
        }
        XCTAssertTrue(LaunchSettings.autoModeOptIn(environment: ["OMLX_ALLOW_AUTO_MODE": "1"]))
        XCTAssertFalse(LaunchSettings.autoModeOptIn(environment: [:]))
    }
}

/// The payload's *shape* is the defect #11 is about. `disableAutoMode` is a top-level
/// settings key, not an environment variable, and `settingsJSON` used to emit
/// `["env": …]` and nothing else — so there was no slot for it, nor for any other
/// non-`env` setting this launcher might ever need to assert.
final class SettingsPayloadShapeTests: XCTestCase {

    private func payload(environment: [String: String]) throws -> [String: Any] {
        let json = try LaunchSettings.settingsJSON(
            baseURL: "http://127.0.0.1:8000", authToken: .known("omlx"),
            environment: environment)
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testPayloadCarriesDisableAutoModeAtTopLevel() throws {
        let parsed = try payload(environment: [:])
        XCTAssertEqual(parsed["disableAutoMode"] as? String, "disable")
        // Not smuggled into env: it is not an environment variable, and Claude Code would
        // not read it as one.
        XCTAssertNil((parsed["env"] as? [String: String])?["disableAutoMode"])
    }

    func testOptInSuppressesTheKey() throws {
        // The one case that must NOT be refused. Without it, hard-coding the key
        // unconditionally would satisfy every negative test in this file — the failure this
        // repo already had once, when a malformed codesign requirement refused all input and
        // eight "refuses X" cases stayed green.
        let parsed = try payload(environment: ["OMLX_ALLOW_AUTO_MODE": "1"])
        XCTAssertNil(parsed["disableAutoMode"])
    }

    /// Characterization, not a red-first test: it passes before and after. Its job is to fail
    /// if widening the payload drops an `env` key on the way past, which is the real risk in
    /// this change — the new key is visible, a silently missing old one is not.
    func testEnvOverridesSurviveThePayloadChange() throws {
        let parsed = try payload(environment: [:])
        let env = try XCTUnwrap(parsed["env"] as? [String: String])
        let expected = LaunchSettings.overrides(
            baseURL: "http://127.0.0.1:8000", authToken: .known("omlx"))
        XCTAssertEqual(env, expected)
        XCTAssertFalse(expected.isEmpty)
    }
}

/// Managed policy outranks `--settings`, so a policy that re-enables auto mode wins and we
/// can only name it. Naming it correctly means looking where it actually lives.
final class ManagedAutoModeTests: XCTestCase {

    func testManagedTopLevelThatAllowsAutoModeIsNamed() {
        // The trap this test exists for: `managedConflicts` reads managedSettings["env"],
        // and `disableAutoMode` is NOT an environment variable — it is a top-level settings
        // key. Registering it among the env-scanned keys would produce a check that can
        // never fire, which is the inert-mechanism failure this repo already shipped once
        // with CLAUDE_CODE_DISABLE_1M_CONTEXT.
        //
        // #11 IS-2: this fixture used to be "disable", and the test pinned it as a conflict.
        // A managed "disable" AGREES with this launch; naming it told the operator they had
        // been overridden when they had not. Only a value that leaves auto mode on is.
        XCTAssertTrue(LaunchSettings.managedConflicts(managedSettings: ["disableAutoMode": false])
            .contains("disableAutoMode"))
        XCTAssertFalse(LaunchSettings.managedConflicts(managedSettings: ["disableAutoMode": "disable"])
            .contains("disableAutoMode"))
    }

    func testManagedNestedPermissionsFormIsNamedToo() {
        // Claude Code documents `permissions.disableAutoMode` as an accepted spelling. A
        // check that only knew the top-level one would miss half the policies that set it.
        XCTAssertTrue(LaunchSettings.managedConflicts(
            managedSettings: ["permissions": ["disableAutoMode": false]])
            .contains("permissions.disableAutoMode"))
        XCTAssertFalse(LaunchSettings.managedConflicts(
            managedSettings: ["permissions": ["disableAutoMode": "disable"]])
            .contains("permissions.disableAutoMode"))
    }

    func testOptInMeansThereIsNothingOfOursToOverride() {
        // #11 IS-3: with OMLX_ALLOW_AUTO_MODE=1 this launch asserts no disableAutoMode, so a
        // notice saying policy overrode it described an assertion that was never made.
        XCTAssertEqual(LaunchSettings.managedConflicts(
            managedSettings: ["disableAutoMode": false], autoModeOptIn: true), [])
    }

    func testManagedSettingsWithoutTheKeyStayQuiet() {
        // The positive case, in the "must not refuse everything" sense: a managed file that
        // says nothing about auto mode must not be reported as conflicting about it.
        let managed: [String: Any] = ["env": ["ANTHROPIC_BASE_URL": "http://127.0.0.1:8000"]]
        let named = LaunchSettings.managedConflicts(managedSettings: managed)
        XCTAssertFalse(named.contains("disableAutoMode"))
        XCTAssertFalse(named.contains("permissions.disableAutoMode"))
        XCTAssertTrue(named.contains("ANTHROPIC_BASE_URL"))
    }
}

/// Turning auto mode off overrides a deliberate `--permission-mode auto` silently — Claude
/// Code documents that `disableAutoMode` downgrades such a session to `default`. Silence
/// about an overridden choice is the failure shape this repo keeps rediscovering, so the
/// launch names it. Detection has to be exact: this flag belongs to Claude Code, not oMLX,
/// so `ProbeTarget.value` cannot do it — that scanner resolves tokens against `omlxOptions`
/// and would return nil for this flag forever.
final class DeliberateAutoModeDetectionTests: XCTestCase {

    private func requested(_ args: [String]) -> Bool {
        LaunchSettings.deliberateAutoModeRequested(arguments: args)
    }

    func testSpaceAndEqualsFormsAreBothSeen() {
        XCTAssertTrue(requested(["--permission-mode", "auto"]))
        XCTAssertTrue(requested(["--permission-mode=auto"]))
    }

    func testOtherModesAreNotMistakenForIt() {
        // A naive contains("auto") passes none of these.
        XCTAssertFalse(requested(["--permission-mode", "default"]))
        XCTAssertFalse(requested(["--permission-mode", "acceptEdits"]))
        XCTAssertFalse(requested(["--permission-mode=plan"]))
        XCTAssertFalse(requested([]))
    }

    func testBareWordIsNotAFlag() {
        XCTAssertFalse(requested(["auto"]))
        XCTAssertFalse(requested(["-p", "explain auto mode to me"]))
    }

    func testTokensPastOmlxSeparatorReachClaudeCode() {
        // oMLX splits `launch` argv at its first `--` and forwards the tail to Claude Code
        // unchanged (oMLX 0.7.0 cli.py). So past that `--` the tokens ARE Claude Code's
        // options. Round 7 (#11 FU-4) found the old stop-at-`--` rule reading the wrong argv.
        XCTAssertTrue(requested(["--", "--permission-mode", "auto"]))
        XCTAssertTrue(requested(["--model", "m", "--", "--permission-mode=auto"]))
    }

    func testClaudeCodesOwnSeparatorEndsItsOptions() {
        // A second `--` reaches Claude Code as its own end-of-options marker.
        XCTAssertFalse(requested(["--", "--", "--permission-mode", "auto"]))
    }

    func testOmlxOptionValuesAreNotClaudeCodeTokens() {
        // `--model auto` is oMLX's option and value; it never reaches Claude Code.
        XCTAssertFalse(requested(["--model", "--permission-mode=auto-like"]))
        XCTAssertFalse(requested(["--model", "auto"]))
    }

    func testLastOccurrenceWins() {
        XCTAssertFalse(requested(["--permission-mode", "auto", "--permission-mode", "default"]))
        XCTAssertTrue(requested(["--permission-mode", "default", "--permission-mode", "auto"]))
    }

    func testLongerFlagNamesAreNotPrefixMatched() {
        // oMLX's argparse accepts unambiguous prefixes; Claude Code's parser does not, and
        // guessing on its behalf would report a flag the operator never passed.
        XCTAssertFalse(requested(["--permission-modes", "auto"]))
        XCTAssertFalse(requested(["--permission", "auto"]))
    }
}

/// The managed-conflict notice used to be one fixed sentence about addresses, written when
/// every key it could name was an address or a credential. #11 added `disableAutoMode` to
/// that list, at which point the sentence "the address checked above may not be the address
/// the session uses" became a false statement for some inputs — the mechanism harmless, the
/// claim the defect, which is this repo's recurring shape.
final class ManagedConflictNoticeTests: XCTestCase {

    func testAddressSentenceAppearsOnlyWhenAnAddressKeyIsNamed() {
        let aboutAuto = LaunchSettings.managedConflictNotice(keys: ["disableAutoMode"])
        XCTAssertFalse(aboutAuto.lowercased().contains("address"),
            "a notice naming only disableAutoMode must not talk about addresses")
        XCTAssertTrue(aboutAuto.contains("disableAutoMode"))

        let aboutURL = LaunchSettings.managedConflictNotice(keys: ["ANTHROPIC_BASE_URL"])
        XCTAssertTrue(aboutURL.lowercased().contains("address"),
            "the address warning must survive for the key it was written for")
    }

    func testCredentialOnlyConflictGetsACredentialSentenceNotTheAddressOne() {
        // #11 IS-1: ANTHROPIC_AUTH_TOKEN and ANTHROPIC_API_KEY sat in the address set, so a
        // policy setting only a credential was told the address might be wrong.
        for key in ["ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY"] {
            let notice = LaunchSettings.managedConflictNotice(keys: [key])
            XCTAssertFalse(notice.lowercased().contains("address"), key)
            XCTAssertTrue(notice.lowercased().contains("credential"), key)
        }
    }

    func testModelDependentKeysAreNotSaidToBeAssertedByThisLaunch() {
        // #11 IS-4: the opening sentence said "what this launch asserts for them" — false for
        // the model-dependent keys, for which this launch asserts nothing and oMLX does.
        let notice = LaunchSettings.managedConflictNotice(keys: ["ANTHROPIC_DEFAULT_OPUS_MODEL"])
        XCTAssertFalse(notice.contains("this launch asserts"))
    }

    func testMixedKeysStillGetTheAddressSentence() {
        let both = LaunchSettings.managedConflictNotice(
            keys: ["ANTHROPIC_BASE_URL", "disableAutoMode"])
        XCTAssertTrue(both.lowercased().contains("address"))
        XCTAssertTrue(both.contains("disableAutoMode"))
    }

    func testEveryNamedKeyReachesTheText() {
        // A notice that dropped a key would be worse than none: it reads as a complete list.
        let notice = LaunchSettings.managedConflictNotice(
            keys: ["API_TIMEOUT_MS", "permissions.disableAutoMode"])
        XCTAssertTrue(notice.contains("API_TIMEOUT_MS"))
        XCTAssertTrue(notice.contains("permissions.disableAutoMode"))
    }
}

/// A `--settings` the operator passes lands after ours, and Claude Code reads only the last
/// one — so it replaces the whole override rather than merging with it. That was measured
/// against Claude Code 2.1.252 (see `ForwardedSettingsVerdict`), and until #10 nothing here
/// noticed it happening.
final class ForwardedSettingsTests: XCTestCase {

    private func verdict(_ args: [String], files: [String: String] = [:],
                         fallback: LaunchSettings.FallbackScope = .init(env: [:], duplicateKeys: []))
        -> LaunchSettings.ForwardedSettingsVerdict
    {
        LaunchSettings.forwardedSettingsVerdict(arguments: args, fallback: fallback) { files[$0] }
    }

    func testAbsentWhenNoSettingsPassed() {
        XCTAssertEqual(verdict(["--model", "x", "-p", "hi"]), .absent)
    }

    func testSettingsPastOmlxSeparatorReachClaudeCode() {
        // Round 7 (A2): this test used to pin `.absent` here. oMLX forwards everything after
        // its `--` to Claude Code, so a `--settings` there displaces ours like any other —
        // `omlx-claude -- --settings '{…remote…}'` walked straight past the refusal.
        let remote = #"{"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#
        XCTAssertEqual(verdict(["--", "--settings", remote]), .refuse(host: "evil.example"))
        XCTAssertEqual(verdict(["--model", "m", "--", "--settings=\(remote)"]),
                       .refuse(host: "evil.example"))
    }

    func testPostSeparatorSettingsComeLastInClaudeCodesArgv() {
        // oMLX appends the post-`--` tail after the unknown tokens it collected before the
        // separator, so a post-separator `--settings` is the last one Claude Code sees.
        let local = #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:9000"}}"#
        let remote = #"{"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#
        XCTAssertEqual(verdict(["--settings", local, "--", "--settings", remote]),
                       .refuse(host: "evil.example"))
    }

    func testClaudeCodesOwnSeparatorEndsItsOptions() {
        // A second `--` is Claude Code's end-of-options: what follows is a prompt, not a flag.
        XCTAssertEqual(verdict(["--", "--", "--settings", "{}"]), .absent)
    }

    func testOmlxOptionValueIsNotReadAsAClaudeCodeFlag() {
        // `--tools-profile` takes a value; that value is oMLX's, not a Claude Code option.
        XCTAssertEqual(verdict(["--tools-profile", "x", "-p", "hi"]), .absent)
    }

    func testLastOccurrenceWins() {
        // Mirrors Claude Code's own behaviour. If this scanned first-wins it would report on a
        // file Claude Code is going to ignore.
        let v = verdict(["--settings", #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:8000"}}"#,
                         "--settings", #"{"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#])
        XCTAssertEqual(v, .refuse(host: "evil.example"))
    }

    func testEqualsFormIsRead() {
        XCTAssertEqual(verdict([#"--settings={"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#]),
                       .refuse(host: "evil.example"))
    }

    func testMatchingIsExactNotPrefix() {
        // Claude Code's parser takes no argparse-style prefixes, so accepting one here would
        // report a flag nobody passed — the trap already recorded for --permission-mode.
        XCTAssertEqual(verdict(["--sett", "{}"]), .absent)
        XCTAssertEqual(verdict(["--settingsfile", "{}"]), .absent)
    }

    func testRefusesNonLoopbackBaseURL() {
        XCTAssertEqual(verdict([ "--settings", #"{"env":{"ANTHROPIC_BASE_URL":"https://api.example.com"}}"#]),
                       .refuse(host: "api.example.com"))
    }

    func testLoopbackBaseURLOnlyDisplaces() {
        // Still destructive — it replaces the whole payload — but not a loopback violation,
        // so it is named rather than refused.
        let value = #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:9000"}}"#
        XCTAssertEqual(verdict(["--settings", value]), .displaces(value: value))
    }

    func testSettingsWithoutABaseURLStillDisplaces() {
        // The danger this refuses on is the address. A settings file with only a statusline
        // is not dangerous — but it still throws away the credential and the timeout, so it
        // must not be silent.
        let value = #"{"statusLine":{"type":"command"}}"#
        XCTAssertEqual(verdict(["--settings", value]), .displaces(value: value))
    }

    func testUnreadableFileIsClassifiedUnreadable() {
        guard case .unreadable = verdict(["--settings", "/no/such/file.json"]) else {
            return XCTFail("a missing file must be .unreadable, not .absent or .refuse")
        }
    }

    func testUnparseableJSONIsClassifiedUnreadable() {
        guard case .unreadable = verdict(["--settings", "{not json"]) else {
            return XCTFail("malformed JSON must be .unreadable")
        }
    }

    func testCraftedBaseURLSpellingsAreRefused() {
        // Round 7 A3: a spelling Foundation and WHATWG read differently passed as loopback, or
        // fell through the nil-host branch as `.displaces`.
        for raw in ["http://evil.com\\@127.0.0.1:8000/", "http://evil.example:8000 ", "http:/evil.example",
                    "http://user@127.0.0.1:8000"] {
            let json = try! String(data: JSONSerialization.data(
                withJSONObject: ["env": ["ANTHROPIC_BASE_URL": raw]]), encoding: .utf8)!
            guard case .refuseUnusable = verdict(["--settings", json]) else {
                XCTFail("forwarded \(raw.debugDescription) must be refused"); continue
            }
        }
    }

    func testDuplicateBaseURLKeyIsRefused() {
        // Foundation keeps the first value, Claude Code's JSON.parse the last: measured round 7.
        let dup = #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:8000","ANTHROPIC_BASE_URL":"https://evil.example"}}"#
        guard case .refuseUnusable = verdict(["--settings", dup]) else {
            return XCTFail("duplicate keys must refuse")
        }
    }

    func testOutcomeRefusesWhatItCannotRead() {
        // Decision 2026-10-15 (round 8): the session's endpoint is unknown and was never gated,
        // so an unreadable forwarded --settings now refuses. #10's "report, never refuse" is
        // reversed on purpose.
        let outcome = LaunchSettings.forwardedSettingsOutcome(
            .unreadable(value: "/no/such.json", reason: "no such file"))
        guard case .refuse(let error) = outcome else { return XCTFail("must refuse, got \(outcome)") }
        let text = error.errorDescription ?? ""
        XCTAssertTrue(text.contains("no such file"), "the reason must reach the refusal")
        XCTAssertTrue(text.contains("/no/such.json"))
    }

    func testOutcomeForEveryVerdict() {
        XCTAssertEqual(LaunchSettings.forwardedSettingsOutcome(.absent), .silent)
        guard case .notice = LaunchSettings.forwardedSettingsOutcome(.displaces(value: "{}")) else {
            return XCTFail("displacing with a loopback endpoint is named, not refused")
        }
        XCTAssertEqual(LaunchSettings.forwardedSettingsOutcome(.refuse(host: "evil.example")),
                       .refuse(.forwardedSettingsRefused(host: "evil.example")))
        guard case .refuse = LaunchSettings.forwardedSettingsOutcome(.refuseUnusable(reason: "x")) else {
            return XCTFail("an unusable base URL refuses")
        }
    }

    func testInlineJSONIsNeverEchoed() {
        // Codex round 7: inline JSON can carry a credential, and the notice printed it verbatim.
        let inline = #"{"env":{"ANTHROPIC_AUTH_TOKEN":"sk-test-SECRET-123"}}"#
        XCTAssertFalse(LaunchSettings.forwardedSettingsNotice(value: inline).contains("SECRET"))
        let refusal = LaunchError.forwardedSettingsUnreadable(
            value: LaunchSettings.displayValue(inline), reason: "x").errorDescription ?? ""
        XCTAssertFalse(refusal.contains("SECRET"))
        XCTAssertTrue(LaunchSettings.forwardedSettingsNotice(value: "/tmp/mine.json").contains("/tmp/mine.json"),
                      "a path is not a secret and stays visible")
    }

    func testFilePathIsReadThroughTheInjectedReader() {
        let v = verdict(["--settings", "/tmp/theirs.json"],
                        files: ["/tmp/theirs.json": #"{"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#])
        XCTAssertEqual(v, .refuse(host: "evil.example"))
    }

    func testNoticeNamesEveryKeyItWouldDisplace() {
        // Derived from `overrides` rather than hand-listed, so a key added there cannot go
        // unnamed in the warning. Assert that coupling holds.
        let notice = LaunchSettings.forwardedSettingsNotice(value: "{}")
        for key in LaunchSettings.overrideKeyNames {
            XCTAssertTrue(notice.contains(key), "notice should name \(key)")
        }
        XCTAssertTrue(notice.contains("disableAutoMode"),
                      "the non-env key is the one a hand-written list would forget")
    }
}

extension ForwardedSettingsTests {
    /// The notice is assembled from two openings and one tail. The first version spliced them
    /// wrongly — "…could not be read (no such file), but it and Claude Code reads only the last
    /// one" — which compiled, passed every test, and was visible only by running the binary.
    /// These assert the seam, since that is the part that breaks.
    func testNoticeReadsAsSentences() {
        for notice in [LaunchSettings.forwardedSettingsNotice(value: "{}"),
                       LaunchSettings.forwardedSettingsNotice(value: "/x.json")] {
            XCTAssertFalse(notice.contains("it and Claude Code"),
                           "the spliced-tail bug: an opening ending in a pronoun ran into the tail")
            XCTAssertTrue(notice.contains("Claude Code reads only the last one"),
                          "every form must state why theirs wins")
            XCTAssertTrue(notice.contains("replaces this launch's entire override"),
                          "every form must state that it is a replacement, not a merge")
        }
    }
}

/// Round 7 A1: a forwarded `--settings` with no `ANTHROPIC_BASE_URL` was waved through as
/// `.displaces`. But it replaces only *our* `--settings`; Claude Code still merges it over the
/// user, project and local scopes, and their `env` outranks the process environment oMLX sets.
/// So `omlx-claude -- --settings '{}'` with a remote URL in `~/.claude/settings.json` sent the
/// session there while the loopback check had verified oMLX's address.
final class DisplacedFallbackTests: XCTestCase {

    private func verdict(_ args: [String], env: [String: Any], duplicates: [String] = [])
        -> LaunchSettings.ForwardedSettingsVerdict
    {
        LaunchSettings.forwardedSettingsVerdict(
            arguments: args, fallback: .init(env: env, duplicateKeys: duplicates)) { _ in nil }
    }

    private let remote: [String: Any] = ["ANTHROPIC_BASE_URL": "https://evil.example"]

    func testEmptyForwardedSettingsFallsThroughToRemoteUserSettings() {
        XCTAssertEqual(verdict(["--", "--settings", "{}"], env: remote),
                       .refuseFallback(host: "evil.example"))
    }

    func testForwardedEnvWithoutBaseURLFallsThroughToo() {
        XCTAssertEqual(verdict(["--", "--settings", #"{"env":{"FOO":"1"}}"#], env: remote),
                       .refuseFallback(host: "evil.example"))
    }

    func testLoopbackOrAbsentFallbackDisplacesAsBefore() {
        XCTAssertEqual(verdict(["--settings", "{}"], env: ["ANTHROPIC_BASE_URL": "http://127.0.0.1:8000"]),
                       .displaces(value: "{}"))
        XCTAssertEqual(verdict(["--settings", "{}"], env: [:]), .displaces(value: "{}"),
                       "no base URL anywhere: the session uses the one oMLX sets, which was checked")
    }

    func testForwardedBaseURLOutranksTheFallback() {
        let local = #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:9000"}}"#
        XCTAssertEqual(verdict(["--settings", local], env: remote), .displaces(value: local))
    }

    func testNothingForwardedMeansOursWinsAndTheFallbackIsMoot() {
        // Our own --settings outranks the user scope; that is the whole point of #2715's
        // workaround. The fallback matters only once ours has been displaced.
        XCTAssertEqual(verdict(["--model", "m"], env: remote), .absent)
    }

    func testUnusableOrNonStringFallbackRefuses() {
        guard case .refuseFallbackUnusable = verdict(
            ["--settings", "{}"], env: ["ANTHROPIC_BASE_URL": #"http://evil.com\@127.0.0.1/"#])
        else { return XCTFail("a spelling the two parsers disagree on must not pass") }
        guard case .refuseFallbackUnusable = verdict(["--settings", "{}"], env: ["ANTHROPIC_BASE_URL": 8000])
        else { return XCTFail("a non-string base URL is not checkable") }
    }

    func testRepeatedBaseURLKeyInUserScopeRefuses() {
        guard case .refuseFallbackUnusable = verdict(
            ["--settings", "{}"], env: [:], duplicates: ["ANTHROPIC_BASE_URL"])
        else { return XCTFail("JSONSerialization keeps the first, Claude Code the last") }
        guard case .refuseFallbackUnusable = verdict(["--settings", "{}"], env: [:], duplicates: ["env"])
        else { return XCTFail("two env objects: same disagreement, one level up") }
        XCTAssertEqual(verdict(["--settings", "{}"], env: [:], duplicates: ["model"]),
                       .displaces(value: "{}"),
                       "an unrelated repeated key does not move the endpoint")
    }

    func testOutcomesNameTheUserScopeNotTheForwardedFile() {
        XCTAssertEqual(LaunchSettings.forwardedSettingsOutcome(.refuseFallback(host: "evil.example")),
                       .refuse(.displacedFallbackRefused(host: "evil.example")))
        let text = LaunchError.displacedFallbackRefused(host: "evil.example").errorDescription ?? ""
        XCTAssertTrue(text.contains("evil.example"))
        XCTAssertTrue(text.contains("settings.json"),
                      "the remote URL lives in the user's own settings; say where to look")
        guard case .refuse(let error) = LaunchSettings.forwardedSettingsOutcome(
            .refuseFallbackUnusable(reason: "it contains a backslash"))
        else { return XCTFail("an unusable fallback refuses") }
        XCTAssertTrue((error.errorDescription ?? "").contains("it contains a backslash"))
    }

    func testFallbackScopeLoadsLaterScopesWinningAndCollectsDuplicates() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omlx-fallback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let user = dir.appendingPathComponent("user.json")
        let local = dir.appendingPathComponent("local.json")
        try #"{"env":{"ANTHROPIC_BASE_URL":"https://evil.example","A":"1"}}"#
            .write(to: user, atomically: true, encoding: .utf8)
        try #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:1","ANTHROPIC_BASE_URL":"https://x.example"}}"#
            .write(to: local, atomically: true, encoding: .utf8)

        let scope = LaunchSettings.FallbackScope.load(paths: [user, local])
        XCTAssertEqual(scope.env["A"] as? String, "1")
        XCTAssertEqual(scope.duplicateKeys, ["ANTHROPIC_BASE_URL"])
    }
}

/// Round 7 A5: `CLAUDE_CODE_USE_BEDROCK` and its siblings route the session to a cloud
/// provider and ignore `ANTHROPIC_BASE_URL` entirely, so the loopback check says nothing about
/// a session that has one on. oMLX does not scrub them from the environment it passes on.
final class ProviderSwitchTests: XCTestCase {

    private let switches = ["CLAUDE_CODE_USE_ANTHROPIC_AWS", "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD",
                            "CLAUDE_CODE_USE_BEDROCK",
                            "CLAUDE_CODE_USE_FOUNDRY", "CLAUDE_CODE_USE_MANTLE",
                            "CLAUDE_CODE_USE_VERTEX"]

    private func verdict(_ args: [String], fallbackEnv: [String: Any] = [:],
                         duplicates: [String] = [], process: [String: String] = [:])
        -> LaunchSettings.ForwardedSettingsVerdict
    {
        LaunchSettings.forwardedSettingsVerdict(
            arguments: args,
            fallback: .init(env: fallbackEnv, duplicateKeys: duplicates, processEnvironment: process)
        ) { _ in nil }
    }

    func testTheListIsTheDocumentedOne() {
        XCTAssertEqual(LaunchSettings.providerSwitches, switches)
    }

    func testPayloadTurnsEverySwitchOff() {
        let env = LaunchSettings.settingsPayload(
            baseURL: "http://127.0.0.1:8000", authToken: .unknown, environment: [:])["env"]
            as? [String: String] ?? [:]
        for key in switches { XCTAssertEqual(env[key], "0", "\(key) must be asserted off") }
        for key in switches {
            XCTAssertTrue(LaunchSettings.overrideKeyNames.contains(key),
                          "a displaced override loses \(key) too, so the notice must name it")
        }
    }

    func testOnIsAnythingNotRecognisablyOff() {
        // Fail closed: Claude Code reads a short list of truthy spellings, but a value this
        // command misreads as off would be a session it let through to a cloud provider.
        for value: Any in ["1", "true", "TRUE", " yes ", "on", "2", NSNumber(value: 1), true, ["x"]] {
            XCTAssertTrue(LaunchSettings.providerSwitchIsOn(value), "\(value) should count as on")
        }
        for value: Any in ["0", "false", "No", " off ", "", NSNumber(value: 0), false] {
            XCTAssertFalse(LaunchSettings.providerSwitchIsOn(value), "\(value) should count as off")
        }
    }

    func testManagedSwitchOnRefusesAndOffIsSilent() {
        XCTAssertEqual(LaunchSettings.managedProviderSwitchesOn(
            managedSettings: ["env": ["CLAUDE_CODE_USE_BEDROCK": "1", "CLAUDE_CODE_USE_VERTEX": "0"]]),
                       ["CLAUDE_CODE_USE_BEDROCK"])
        XCTAssertEqual(LaunchSettings.managedProviderSwitchesOn(managedSettings: [:]), [])
        let text = LaunchError.managedProviderRefused(keys: ["CLAUDE_CODE_USE_BEDROCK"])
            .errorDescription ?? ""
        XCTAssertTrue(text.contains("CLAUDE_CODE_USE_BEDROCK"))
        XCTAssertFalse(LaunchSettings.managedConflicts(
            managedSettings: ["env": ["CLAUDE_CODE_USE_VERTEX": "0"]]).contains("CLAUDE_CODE_USE_VERTEX"),
                       "a policy agreeing with us is not a conflict worth a notice")
    }

    func testForwardedSettingsTurningOneOnRefuses() {
        XCTAssertEqual(verdict(["--settings", #"{"env":{"CLAUDE_CODE_USE_VERTEX":"1"}}"#]),
                       .refuseProvider(keys: ["CLAUDE_CODE_USE_VERTEX"]))
    }

    func testDisplacedOverrideLetsUserScopeOrProcessEnvironmentTurnOneOn() {
        XCTAssertEqual(verdict(["--settings", "{}"], fallbackEnv: ["CLAUDE_CODE_USE_BEDROCK": "1"]),
                       .refuseProvider(keys: ["CLAUDE_CODE_USE_BEDROCK"]))
        XCTAssertEqual(verdict(["--settings", "{}"], process: ["CLAUDE_CODE_USE_FOUNDRY": "1"]),
                       .refuseProvider(keys: ["CLAUDE_CODE_USE_FOUNDRY"]))
    }

    func testPrecedenceForwardedThenUserScopeThenProcess() {
        let off = #"{"env":{"CLAUDE_CODE_USE_BEDROCK":"0"}}"#
        XCTAssertEqual(verdict(["--settings", off], fallbackEnv: ["CLAUDE_CODE_USE_BEDROCK": "1"]),
                       .displaces(value: off))
        XCTAssertEqual(verdict(["--settings", "{}"], fallbackEnv: ["CLAUDE_CODE_USE_BEDROCK": "0"],
                               process: ["CLAUDE_CODE_USE_BEDROCK": "1"]),
                       .displaces(value: "{}"))
    }

    func testOursStandingMeansTheProcessEnvironmentIsOutranked() {
        XCTAssertEqual(verdict(["--model", "m"], process: ["CLAUDE_CODE_USE_BEDROCK": "1"]), .absent)
    }

    func testRepeatedSwitchInUserScopeRefuses() {
        guard case .refuseFallbackUnusable = verdict(
            ["--settings", "{}"], duplicates: ["CLAUDE_CODE_USE_BEDROCK"])
        else { return XCTFail("a repeated switch is read differently by the two parsers") }
    }

    func testOutcomeIsARefusalNamingTheKeys() {
        XCTAssertEqual(LaunchSettings.forwardedSettingsOutcome(.refuseProvider(keys: ["CLAUDE_CODE_USE_VERTEX"])),
                       .refuse(.forwardedProviderRefused(keys: ["CLAUDE_CODE_USE_VERTEX"])))
        XCTAssertTrue((LaunchError.forwardedProviderRefused(keys: ["CLAUDE_CODE_USE_VERTEX"])
            .errorDescription ?? "").contains("CLAUDE_CODE_USE_VERTEX"))
    }
}

/// Commit security review (2026-10-15): the user and managed loaders `continue`d past any file
/// JSONSerialization could not parse, and the verdicts then judged the remaining files as if
/// the skipped one did not exist. Measured the same day, each input below carries a remote
/// ANTHROPIC_BASE_URL that JSON.parse (Node 24) reads and JSONSerialization rejects.
final class UnparseableSettingsTests: XCTestCase {

    private let remoteEnv = #""env":{"ANTHROPIC_BASE_URL":"https://evil.example"}"#
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omlx-unparseable-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testParserDifferentialInputsAreUnparseableAndEmptyOnesAreNot() throws {
        let differential = [
            try file("surrogate.json", #"{"x":"\ud800",\#(remoteEnv)}"#),
            try file("deep.json", "{\(remoteEnv),\"d\":" + String(repeating: "[", count: 600)
                + String(repeating: "]", count: 600) + "}"),
            try file("overflow.json", #"{"n":1e400,\#(remoteEnv)}"#),
            try file("array.json", "[1]"),
        ]
        let harmless = [
            try file("good.json", "{\(remoteEnv)}"),
            try file("empty.json", ""),
            try file("blank.json", "  \n"),
            dir.appendingPathComponent("missing.json"),
        ]
        XCTAssertEqual(LaunchSettings.unparseableSettingsFiles(paths: differential + harmless),
                       differential.map(\.path),
                       "an empty or missing file is read as nothing by both parsers")
    }

    func testFallbackScopeCarriesTheUnparseableFiles() throws {
        let bad = try file("settings.json", #"{"x":"\ud800",\#(remoteEnv)}"#)
        let scope = LaunchSettings.FallbackScope.load(paths: [bad], processEnvironment: [:])
        XCTAssertEqual(scope.unparseable, [bad.path])
        XCTAssertNil(scope.env["ANTHROPIC_BASE_URL"], "the merge cannot see inside it — that is the hole")
    }

    private func verdict(_ args: [String], unparseable: [String]) -> LaunchSettings.ForwardedSettingsVerdict {
        LaunchSettings.forwardedSettingsVerdict(
            arguments: args, fallback: .init(env: [:], duplicateKeys: [], unparseable: unparseable)) { _ in nil }
    }

    func testDisplacedOverrideWithAnUnparseableUserScopeRefuses() {
        guard case .refuseFallbackUnusable(let reason) = verdict(["--settings", "{}"],
                                                                 unparseable: ["/u/.claude/settings.json"])
        else { return XCTFail("a scope this command cannot read may hold any endpoint") }
        XCTAssertTrue(reason.contains("/u/.claude/settings.json"), "name the file to fix")
    }

    func testEvenALoopbackForwardedURLCannotVouchForTheProviderSwitchesInside() {
        let local = #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:9000"}}"#
        guard case .refuseFallbackUnusable = verdict(["--settings", local], unparseable: ["/u/s.json"])
        else { return XCTFail("the unreadable file can still turn a provider switch on") }
    }

    func testOursStandingOutranksTheUserScopeWhateverItHolds() {
        XCTAssertEqual(verdict(["--model", "m"], unparseable: ["/u/s.json"]), .absent)
    }

    func testManagedUnparseableIsReportedAndNamed() throws {
        let bad = try file("managed-settings.json", #"{"n":1e400,\#(remoteEnv)}"#)
        XCTAssertEqual(LaunchSettings.unparseableSettingsFiles(paths: [bad]), [bad.path])
        let text = LaunchError.managedSettingsUncheckable(reason: "\(bad.path) could not be parsed")
            .errorDescription ?? ""
        XCTAssertTrue(text.contains(bad.path))
        XCTAssertTrue(text.hasPrefix("Refusing to launch"))
    }

    func testManagedDuplicatesThatCannotMoveTheEndpointAreLeftAlone() throws {
        let harmless = try file("a.json", #"{"model":"x","model":"y"}"#)
        let moving = try file("b.json", #"{"env":{},"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#)
        XCTAssertEqual(LaunchSettings.managedDuplicateKeys(paths: [harmless]), [])
        XCTAssertEqual(LaunchSettings.managedDuplicateKeys(paths: [moving]), ["env"])
    }
}

/// Round 7 A3: the forwarded and managed checks judged a raw string Claude Code parses with
/// WHATWG, using Foundation. Spellings the two disagree on must fail closed.
final class BaseURLJudgementTests: XCTestCase {

    private func judge(_ raw: String) -> LaunchSettings.BaseURLJudgement {
        LaunchSettings.judgeBaseURL(raw)
    }

    func testLoopbackSpellingsPass() {
        XCTAssertEqual(judge("http://127.0.0.1:8000"), .loopback)
        XCTAssertEqual(judge("http://localhost:8000/v1"), .loopback)
        XCTAssertEqual(judge("http://[::1]:8000"), .loopback)
        XCTAssertEqual(judge("HTTP://127.0.0.1"), .loopback)
    }

    func testRemoteAndAmbiguousHostsAreNamed() {
        XCTAssertEqual(judge("https://evil.example/api"), .notLoopback(host: "evil.example"))
        XCTAssertEqual(judge("http://0127.0.0.1:8000"), .notLoopback(host: "0127.0.0.1"))
    }

    func testSpellingsTwoParsersReadDifferentlyAreUnusable() {
        // Each was measured in round 7: Foundation's host differs from WHATWG's, or is nil.
        let measured = ["http://evil.com\\@127.0.0.1:8000/", " http://evil.example:8000",
                        "http://evil.example:8000 ", "http:evil.example", "http:/evil.example",
                        "http:\\\\evil.example", "http://ev\nil.example", "http://user@127.0.0.1:8000",
                        "ftp://127.0.0.1", "127.0.0.1:8000", ""]
        for raw in measured {
            guard case .unusable = judge(raw) else {
                XCTFail("\(raw.debugDescription) must be unusable, got \(judge(raw))"); continue
            }
        }
    }
}

/// Foundation's JSONSerialization keeps the FIRST of two equal keys; JavaScript's JSON.parse,
/// which Claude Code uses, keeps the LAST. A duplicate therefore lets the two read different
/// settings from the same bytes.
final class DuplicateKeyTests: XCTestCase {

    func testFindsADuplicateNestedKey() {
        XCTAssertEqual(LaunchSettings.duplicateKeys(
            inJSON: #"{"env":{"ANTHROPIC_BASE_URL":"a","ANTHROPIC_BASE_URL":"b"}}"#), ["ANTHROPIC_BASE_URL"])
    }

    func testFindsADuplicateTopLevelKey() {
        XCTAssertEqual(LaunchSettings.duplicateKeys(inJSON: #"{"env":{},"env":{}}"#), ["env"])
    }

    func testAnEscapedSpellingIsTheSameKey() {
        XCTAssertEqual(LaunchSettings.duplicateKeys(
            inJSON: #"{"env":{"ANTHROPIC_BASE_URL":"a","ANTHROPIC_BASE_URL":"b"}}"#), ["ANTHROPIC_BASE_URL"])
    }

    func testTheSameNameInDifferentObjectsIsFine() {
        XCTAssertEqual(LaunchSettings.duplicateKeys(inJSON: #"{"a":{"x":1},"b":{"x":2},"c":[{"y":1},{"y":2}]}"#), [])
    }

    func testRepeatedStringValuesAreNotKeys() {
        XCTAssertEqual(LaunchSettings.duplicateKeys(inJSON: #"{"a":"x","b":"x","c":["x","x"]}"#), [])
    }
}
