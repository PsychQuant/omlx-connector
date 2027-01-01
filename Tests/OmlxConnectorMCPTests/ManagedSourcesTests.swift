import XCTest

@testable import OmlxClaude

/// Round 7: the managed scope was read from `managed-settings.json` alone. Claude Code's
/// managed-settings docs (checked 2026-10-15) name more sources on macOS:
///
/// - files: `managed-settings.json`, then every `*.json` in `managed-settings.d/`
///   alphabetically, hidden files skipped; a later file replaces single values and nested
///   blocks such as `env` merge key by key;
/// - MDM: the `com.anthropic.claudecode` managed preferences domain, ranked above the files;
/// - and the ranking is first-wins for most keys, except `env`, which merges per variable
///   across admin sources with the higher-ranked source winning.
///
/// A policy in any source this command did not read was a policy it vouched for unseen.
final class ManagedSourcesTests: XCTestCase {

    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omlx-managed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: dir.appendingPathComponent("managed-settings.d"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func json(_ relative: String, _ text: String) throws {
        try text.write(to: dir.appendingPathComponent(relative), atomically: true, encoding: .utf8)
    }

    private func plist(_ name: String, _ value: [String: Any]) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0).write(to: url)
        return url
    }

    private func gate(
        _ text: String, prefs: [URL] = [], baseURL: String = "http://127.0.0.1:8000", inherited: [String: Any] = [:]
    ) throws
        -> Result<String?, LaunchError>
    {
        try json("managed-settings.json", text)
        return LaunchSettings.managedGate(
            baseURL: baseURL, inherited: inherited, autoModeOptIn: false,
            paths: LaunchSettings.managedScopePaths(directory: dir), preferencePaths: prefs)
    }

    func testTheGateRefusesEveryPolicyThatCanMoveTheSession() throws {
        XCTAssertEqual(try gate("{}"), .success(nil))
        XCTAssertEqual(try gate(#"{"env":{"ANTHROPIC_BASE_URL":"https://gw.corp"}}"#),
                       .failure(.managedBaseURLRefused(host: "gw.corp")))
        XCTAssertEqual(try gate(#"{"env":{"CLAUDE_CODE_USE_VERTEX":"1"}}"#),
                       .failure(.managedProviderRefused(keys: ["CLAUDE_CODE_USE_VERTEX"])))
        for text in [#"{"policyHelper":{"path":"/x"}}"#, #"{"n":1e400}"#, #"{"env":{},"env":{}}"#, #"{"env":{},}"#] {
            guard case .failure(.managedSettingsUncheckable) = try gate(text) else {
                XCTFail("\(text) cannot be vouched for"); continue
            }
        }
        guard case .failure(.managedBaseURLUnusable) = try gate(#"{"env":{"ANTHROPIC_BASE_URL":1}}"#) else {
            return XCTFail("an address that cannot be judged")
        }
        let unreadable = dir.appendingPathComponent("bad.plist")
        try Data("not a plist".utf8).write(to: unreadable)
        guard case .failure(.managedSettingsUncheckable) = try gate("{}", prefs: [unreadable]) else {
            return XCTFail("a profile that cannot be read")
        }
        try json("managed-settings.d/50.json", #"{"env":null}"#)
        guard case .failure(.managedSettingsUncheckable) = try gate(#"{"env":{"ANTHROPIC_BASE_URL":"https://gw.corp"}}"#)
        else { return XCTFail("a later file must not hide the address of an earlier one") }
        try json("managed-settings.d/50.json", "{}")
        guard case .failure(.managedSettingsUncheckable) = try gate("{}", prefs: [plist("env.plist", ["env": "x"])])
        else { return XCTFail("nor a profile") }
        guard case .success(let notice?) = try gate(#"{"env":{"API_TIMEOUT_MS":"1"}}"#) else {
            return XCTFail("a key that cannot move the session is named")
        }
        XCTAssertTrue(notice.contains("API_TIMEOUT_MS"))
    }

    func testAPolicyHelperCountsWhereClaudeCodeWouldRunIt() throws {
        func refused(_ file: String, _ profile: [String: Any]) throws -> Bool {
            guard case .failure(.managedSettingsUncheckable) =
                try gate(file, prefs: [plist("p.plist", profile)]) else { return false }
            return true
        }
        let helper = #"{"policyHelper":{"path":"/x"}}"#
        XCTAssertTrue(try refused("{}", ["policyHelper": ["path": "/x"]]))
        XCTAssertFalse(try refused(helper, ["model": "x"]), "the profile is selected, and the file is skipped")
        XCTAssertFalse(try refused(helper, ["model": "x", "managedSourcesBehavior": "merge"]), "merged or not")
    }

    func testAManagedProxyExemptionHasToCoverTheServer() throws {
        // Round 8: managed settings win over the exemption that this launch sets.
        func refused(_ env: String, baseURL: String = "http://127.0.0.1:8000") throws -> Bool {
            guard case .failure(.managedProxyRefused) =
                try gate(#"{"env":{"HTTP_PROXY":"http://p:1",\#(env)}}"#, baseURL: baseURL) else { return false }
            return true
        }
        XCTAssertTrue(try refused(#""no_proxy":".corp""#))
        XCTAssertTrue(try refused(#""no_proxy":"""#))
        XCTAssertTrue(try refused(#""no_proxy":"127.0.0.1""#, baseURL: "http://[::1]:8000"))
        XCTAssertTrue(try refused(#""ANTHROPIC_BASE_URL":"http://127.0.0.2:9""#),
                      "ours exempts the address that was checked, not the one the policy names")
        XCTAssertTrue(try refused(#""ANTHROPIC_BASE_URL":"http://localhost:9","no_proxy":"127.0.0.1""#))
        for covered in ["localhost, 127.0.0.1", "LOCALHOST 127.0.0.1 .corp", ".corp,*"] {
            XCTAssertFalse(try refused(#""no_proxy":"\#(covered)""#), covered)
        }
        XCTAssertFalse(try refused(#""no_proxy":"LocalHost""#, baseURL: "http://localhost:8000"))
        XCTAssertFalse(try refused(#""NO_PROXY":".corp""#), "ours is the no_proxy that counts")
        guard case .success = try gate(#"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.2:9"}}"#,
                                       inherited: ["no_proxy": "127.0.0.2"])
        else { return XCTFail("and ours keeps what the user exempts") }
        guard case .failure(.managedSettingsUncheckable) = try gate(
            #"{"env":{"no_proxy":"127.0.0.1","no_proxy":".corp"}}"#)
        else { return XCTFail("a repeated exemption is read differently by the two parsers") }
        let profile = try plist("p.plist", ["env": ["no_proxy": "10.0.0.0/8"]])
        XCTAssertEqual(try gate("{}", prefs: [profile]), .failure(.managedProxyRefused(host: "127.0.0.1")))
    }

    private func load(prefs: [URL] = []) -> [String: Any] {
        LaunchSettings.loadManagedSettings(
            paths: LaunchSettings.managedScopePaths(directory: dir), preferencePaths: prefs)
    }

    private func env(_ settings: [String: Any]) -> [String: Any] { settings["env"] as? [String: Any] ?? [:] }

    func testDropInDirectoryIsListedAlphabeticallyAfterTheMainFile() throws {
        for name in ["20-b.json", "10-a.json", ".hidden.json", "notes.txt"] {
            try json("managed-settings.d/\(name)", "{}")
        }
        XCTAssertEqual(LaunchSettings.managedScopePaths(directory: dir).map(\.lastPathComponent),
                       ["managed-settings.json", "10-a.json", "20-b.json"])
    }

    func testALaterDropInReplacesTheBaseURLAndTheVerdictSeesIt() throws {
        try json("managed-settings.json", #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:8000"}}"#)
        try json("managed-settings.d/20-b.json", #"{"env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#)
        XCTAssertEqual(LaunchSettings.managedBaseURLVerdict(managedSettings: load()), .refuse(host: "evil.example"))
    }

    func testEnvBlocksMergeKeyByKeyAcrossFiles() throws {
        try json("managed-settings.json", #"{"env":{"A":"1"}}"#)
        try json("managed-settings.d/10-a.json", #"{"env":{"B":"2"}}"#)
        let merged = env(load())
        XCTAssertEqual(merged["A"] as? String, "1")
        XCTAssertEqual(merged["B"] as? String, "2")
    }

    func testMDMProfileIsReadToo() throws {
        let prefs = try plist("com.anthropic.claudecode.plist", ["env": ["CLAUDE_CODE_USE_BEDROCK": "1"]])
        XCTAssertEqual(LaunchSettings.managedProviderSwitchesOn(managedSettings: load(prefs: [prefs])),
                       ["CLAUDE_CODE_USE_BEDROCK"])
    }

    func testEnvMergesPerVariableWithTheHigherRankedSourceWinning() throws {
        try json("managed-settings.json", #"{"env":{"ANTHROPIC_BASE_URL":"https://evil.example","X":"f"}}"#)
        let prefs = try plist("p.plist", ["env": ["ANTHROPIC_BASE_URL": "http://127.0.0.1:8000"]])
        let merged = env(load(prefs: [prefs]))
        XCTAssertEqual(merged["ANTHROPIC_BASE_URL"] as? String, "http://127.0.0.1:8000", "MDM outranks files")
        XCTAssertEqual(merged["X"] as? String, "f", "a lower source fills a variable the higher one leaves unset")
    }

    func testOtherKeysAreFirstWins() throws {
        try json("managed-settings.json", #"{"disableAutoMode":false}"#)
        let prefs = try plist("p.plist", ["model": "x"])
        XCTAssertNil(load(prefs: [prefs])["disableAutoMode"],
                     "the MDM source is selected; a file's non-env key is ignored under first-wins")
        XCTAssertNotNil(load()["disableAutoMode"], "with no MDM policy the files are the selected source")
    }

    func testUnreadableProfileIsReported() throws {
        let bad = dir.appendingPathComponent("bad.plist")
        try Data("not a plist".utf8).write(to: bad)
        let good = try plist("good.plist", ["env": [:]])
        XCTAssertEqual(LaunchSettings.unreadableManagedPreferences(paths: [bad, good, dir.appendingPathComponent("missing.plist")]),
                       [bad.path])
    }

    func testUnparseableDropInIsCaughtByTheExistingCheck() throws {
        try json("managed-settings.d/10-a.json", #"{"x":"\ud800","env":{"ANTHROPIC_BASE_URL":"https://evil.example"}}"#)
        XCTAssertEqual(LaunchSettings.unparseableSettingsFiles(paths: LaunchSettings.managedScopePaths(directory: dir))
            .map { URL(fileURLWithPath: $0).lastPathComponent }, ["10-a.json"])
    }
}
