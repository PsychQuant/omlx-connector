import XCTest

@testable import OmlxClaude

/// Round 7 A4: the launcher resolved its address one way and `omlx launch` another.
///
/// oMLX 0.7.0 (`cli.py` launch_command, `settings.py` GlobalSettings.load) reads
/// `--host`/`--port`, then `OMLX_HOST`/`OMLX_PORT`, then `server.host`/`server.port` in its
/// settings.json, then 127.0.0.1:8000 — and connects to the first entry of a comma list, with a
/// wildcard bind mapped to 127.0.0.1. It never reads `OMLX_URL`. The launcher read `OMLX_URL`
/// and nothing else, so with `OMLX_PORT=8100` it checked :8000 and asserted :8000 into
/// ANTHROPIC_BASE_URL while oMLX served :8100. These tests use oMLX's own rules as the oracle.
final class ProbeTargetParityTests: XCTestCase {

    private func resolve(
        _ args: [String], _ env: [String: String] = [:],
        file: ProbeTarget.OmlxServerFile = .absent
    ) -> Result<URL, LaunchError> {
        ProbeTarget.resolveChecked(arguments: args, environment: env, serverFile: { file })
    }

    private func url(
        _ args: [String], _ env: [String: String] = [:], file: ProbeTarget.OmlxServerFile = .absent
    ) -> String? {
        try? resolve(args, env, file: file).get().absoluteString
    }

    // MARK: precedence

    func testEnvironmentIsReadLikeOmlx() {
        XCTAssertEqual(url([], ["OMLX_PORT": "8100"]), "http://127.0.0.1:8100")
        XCTAssertEqual(url([], ["OMLX_HOST": "::1"]), "http://[::1]:8000")
    }

    func testSettingsFileIsReadLikeOmlx() {
        XCTAssertEqual(url([], file: .values(host: "127.0.0.1", port: 8123)), "http://127.0.0.1:8123")
    }

    func testPrecedenceFlagThenOmlxUrlThenEnvironmentThenFile() {
        let file = ProbeTarget.OmlxServerFile.values(host: nil, port: 8123)
        XCTAssertEqual(url([], ["OMLX_PORT": "8100"], file: file), "http://127.0.0.1:8100")
        XCTAssertEqual(url(["--port", "8001"], ["OMLX_PORT": "8100"], file: file), "http://127.0.0.1:8001")
        XCTAssertEqual(url([], ["OMLX_URL": "http://127.0.0.1:8200", "OMLX_PORT": "8100"], file: file),
                       "http://127.0.0.1:8200")
    }

    func testEmptyValuesFallThroughLikePythonsOr() {
        // `args.host or settings.server.host`: an empty --host is no --host.
        XCTAssertEqual(url(["--host=", "--port", "8001"], ["OMLX_HOST": "::1"]), "http://[::1]:8001")
        XCTAssertEqual(url([], ["OMLX_HOST": "", "OMLX_PORT": ""]), "http://127.0.0.1:8000")
        XCTAssertEqual(url(["--host", "10.0.0.5", "--host", ""]), "http://127.0.0.1:8000",
                       "argparse keeps the last occurrence, empty or not")
    }

    // MARK: what oMLX connects to

    func testWildcardBindConnectsToLoopback() {
        for host in ["0.0.0.0", "::", ""] {
            XCTAssertEqual(url([], file: .values(host: host, port: nil)), "http://127.0.0.1:8000", host)
        }
    }

    func testCommaListConnectsToItsFirstEntry() {
        XCTAssertEqual(url(["--host", "127.0.0.1,10.0.0.5"]), "http://127.0.0.1:8000")
        XCTAssertEqual(url([], file: .values(host: " , ::1, 10.0.0.5", port: nil)), "http://[::1]:8000")
        guard case .failure = resolve(["--host", "10.0.0.5,127.0.0.1"]) else {
            return XCTFail("the first entry is the one connected to, and it is remote")
        }
    }

    func testTLSMakesOmlxConnectToLoopbackWhateverTheHostIs() {
        // oMLX 0.8 (`cli.py` _connect_host): with its HTTPS listener on, `launch` uses the plain
        // listener on 127.0.0.1 and ignores the host, a --host flag included.
        let tls = ProbeTarget.OmlxServerFile.values(host: "10.0.0.5", port: 8123, tls: true)
        XCTAssertEqual(url([], file: tls), "http://127.0.0.1:8123")
        XCTAssertEqual(url(["--host", "10.0.0.5", "--port", "8001"], file: tls), "http://127.0.0.1:8001")
        guard case .failure = resolve(["--host", "10.0.0.5", "--port", "8001"]) else {
            return XCTFail("without TLS the same host is remote")
        }
    }

    func testAnUnreadableFileMattersWheneverTLSCouldChangeTheHost() {
        let bad = ProbeTarget.OmlxServerFile.uncheckable(path: "/b/settings.json", reason: "x")
        guard case .failure = resolve(["--host", "::1", "--port", "8001"], file: bad) else {
            return XCTFail("the file may turn TLS on, and then oMLX connects to 127.0.0.1")
        }
    }

    // MARK: inputs this command reads differently from Python

    func testOmlxPortThatPythonMightReadDifferentlyRefuses() {
        // Python's int() accepts "8_100", " 8100 " and non-ASCII digits; refusing is the safe
        // side of not knowing which port oMLX will use.
        for raw in ["8_100", "abc", "٨١٠٠", "70000", "0"] {
            guard case .failure = resolve([], ["OMLX_PORT": raw]) else {
                return XCTFail("OMLX_PORT=\(raw) must not be guessed at")
            }
        }
        XCTAssertEqual(url([], ["OMLX_PORT": " 8100 "]), "http://127.0.0.1:8100")
    }

    func testUncheckableSettingsFileRefusesOnlyWhenItDecidesSomething() {
        let bad = ProbeTarget.OmlxServerFile.uncheckable(path: "/b/settings.json", reason: "x")
        guard case .failure(let error) = resolve([], file: bad) else {
            return XCTFail("a file that decides the address but cannot be read may hold any address")
        }
        XCTAssertTrue((error.errorDescription ?? "").contains("/b/settings.json"))
        XCTAssertEqual(url(["--host", "127.0.0.1", "--port", "8001"], file: bad), "http://127.0.0.1:8001",
                       "flags that settle both host and port leave the file nothing to decide")
    }

    func testFileIsNotReadWhenFlagsSettleEverything() throws {
        let result = ProbeTarget.resolveChecked(
            arguments: ["--host", "127.0.0.1", "--port", "8001"], environment: [:],
            serverFile: { XCTFail("should not be consulted"); return .absent })
        XCTAssertEqual(try result.get().absoluteString, "http://127.0.0.1:8001")
    }

    // MARK: OMLX_URL, which oMLX never reads

    func testAnEmptyOMLXURLIsNoValue() {
        XCTAssertEqual(url([], ["OMLX_URL": "", "OMLX_PORT": "8100"]), "http://127.0.0.1:8100")
        XCTAssertEqual(ProbeTarget.omlxLaunchArguments(arguments: [], environment: ["OMLX_URL": ""]), [])
    }

    func testUnclearSpellingsInOMLXURLAreRefused() {
        // The opt-in does not cover them, as in the MCP server (#35).
        for optIn in [[:], ["OMLX_ALLOW_REMOTE": "1"]] {
            func refusal(_ host: String) -> LaunchError? {
                let environment = optIn.merging(["OMLX_URL": "http://\(host):8000"]) { $1 }
                guard case .failure(let error) = resolve([], environment) else { return nil }
                return error
            }
            guard case .ambiguousAddress = refusal("[127.0.0.1]") else { return XCTFail("[127.0.0.1]") }
            // Refused without repeating it: what is encoded can be a password (#75).
            guard case .unusableAddress = refusal("127%2E0%2E0%2E1") else { return XCTFail("127%2E0%2E0%2E1") }
        }
        XCTAssertEqual(url([], ["OMLX_URL": "http://[::1]:8000"]), "http://[::1]:8000")
        guard case .failure = resolve(["--host", "[127.0.0.1]"], [:]) else { return XCTFail("nor by --host") }
        XCTAssertEqual(url(["--host", "[::1]"], [:]), "http://[::1]:8000")
    }

    func testFilesAndFoldersThatPythonReadsDifferentlyAreNotJudged() {
        for text in [#"{"server":{"port":9,}}"#, #"{"server":{"port":9},"x":[1, ]}"#, "\u{FEFF}{}"] {
            guard case .uncheckable = ProbeTarget.parseOmlxServerFile(text, path: "s") else {
                XCTFail("Python refuses \(text)"); continue
            }
        }
        XCTAssertEqual(ProbeTarget.parseOmlxServerFile(#"{"x":"a,}\"b,]","server":{"port":9}}"#, path: "s"),
                       .values(host: nil, port: 9))
    }

    func testReadingFromDiskLosesNoneOfThat() throws {
        // `String(data:encoding:)` takes the byte order mark off, so the check never saw one.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try (Data([0xEF, 0xBB, 0xBF]) + Data(#"{"server":{"port":9}}"#.utf8))
            .write(to: home.appendingPathComponent("settings.json"))
        for folder in [home.path, "~root/x"] {
            guard case .uncheckable = ProbeTarget.readOmlxServerFile(
                environment: ["OMLX_BASE_PATH": folder, "HOME": home.path])
            else { XCTFail("\(folder) must not be judged"); continue }
        }
    }

    func testOmlxUrlIsTranslatedIntoFlagsOmlxLaunchWillRead() {
        let env = ["OMLX_URL": "http://127.0.0.1:8200"]
        XCTAssertEqual(ProbeTarget.omlxLaunchArguments(arguments: [], environment: env),
                       ["--host", "127.0.0.1", "--port", "8200"])
        XCTAssertEqual(ProbeTarget.omlxLaunchArguments(arguments: ["--port", "9000"], environment: env),
                       ["--host", "127.0.0.1"], "a flag the operator gave is theirs to keep")
        XCTAssertEqual(ProbeTarget.omlxLaunchArguments(arguments: [], environment: [:]), [])
    }

    func testTranslatedFlagsGoBeforeTheSeparatorAndAfterTheOperatorsOwn() {
        // Before `--` or oMLX hands them to Claude Code; after the operator's tokens because
        // argparse keeps the last occurrence, and an empty `--host ""` of theirs must not win
        // over the address this command checked.
        XCTAssertEqual(ProbeTarget.launchArguments(forwarded: ["--model", "m", "--", "-p", "hi"],
                                                   extra: ["--host", "h"]),
                       ["--model", "m", "--host", "h", "--", "-p", "hi"])
        XCTAssertEqual(ProbeTarget.launchArguments(forwarded: ["--model", "m"], extra: ["--port", "1"]),
                       ["--model", "m", "--port", "1"])
        XCTAssertEqual(ProbeTarget.omlxLaunchArguments(arguments: ["--host", ""],
                                                       environment: ["OMLX_URL": "http://127.0.0.1:8200"]),
                       ["--host", "127.0.0.1", "--port", "8200"])
    }

    func testOmlxUrlWithoutAPortMeansPortEighty() {
        XCTAssertEqual(url([], ["OMLX_URL": "http://127.0.0.1"]), "http://127.0.0.1:80")
        XCTAssertEqual(ProbeTarget.omlxLaunchArguments(arguments: [], environment: ["OMLX_URL": "http://127.0.0.1/"]),
                       ["--host", "127.0.0.1", "--port", "80"])
    }

    func testOmlxUrlThatOmlxLaunchCannotHonourIsRefused() {
        // `omlx launch` builds http://host:port and nothing else, so a scheme, path, query or
        // credential in OMLX_URL would be checked here and dropped there.
        for raw in ["https://127.0.0.1:8443", "http://127.0.0.1:8000/api", "http://127.0.0.1:8000?x=1",
                    "http://u:p@127.0.0.1:8000", "not a url", "server.example:8443"] {
            guard case .failure = resolve([], ["OMLX_URL": raw]) else {
                return XCTFail("\(raw) cannot be passed to omlx launch")
            }
        }
    }
}

/// Reading oMLX's settings.json the way Python's `json.load` and `ServerSettings.from_dict` do,
/// and saying so when this command cannot.
final class OmlxServerFileTests: XCTestCase {

    private func parse(_ text: String) -> ProbeTarget.OmlxServerFile {
        ProbeTarget.parseOmlxServerFile(text, path: "/s.json")
    }

    func testReadsHostPortAndTheBindAddressAlias() {
        XCTAssertEqual(parse(#"{"server":{"host":"127.0.0.1","port":8123}}"#), .values(host: "127.0.0.1", port: 8123))
        XCTAssertEqual(parse(#"{"server":{"bind_address":"0.0.0.0"}}"#), .values(host: "0.0.0.0", port: nil))
        XCTAssertEqual(parse(#"{"server":{"host":"::1","bind_address":"0.0.0.0"}}"#), .values(host: "::1", port: nil),
                       "host wins over bind_address")
        XCTAssertEqual(parse(#"{"server":{"host":["127.0.0.1","10.0.0.5"]}}"#),
                       .values(host: "127.0.0.1, 10.0.0.5", port: nil), "a list is joined with \", \"")
        XCTAssertEqual(parse(#"{"server":{"port":"8123"}}"#), .values(host: nil, port: 8123),
                       "Python formats a string port into the URL as is")
        XCTAssertEqual(parse(#"{"version":"1.0"}"#), .values(host: nil, port: nil))
    }

    func testTLSIsReadWithPythonsTruthiness() {
        func tls(_ value: String) -> ProbeTarget.OmlxServerFile { parse(#"{"tls":{"enabled":\#(value)}}"#) }
        for on in ["true", "1", #""false""#, "[0]"] {
            XCTAssertEqual(tls(on), .values(host: nil, port: nil, tls: true), on)
        }
        for off in ["false", "0", #""""#, "null", "[]", "{}"] {
            XCTAssertEqual(tls(off), .values(host: nil, port: nil, tls: false), off)
        }
        XCTAssertEqual(parse(#"{"tls":{"port":8443}}"#), .values(host: nil, port: nil))
        guard case .uncheckable = parse(#"{"tls":true}"#) else { return XCTFail("oMLX stops on this") }
    }

    func testBlankFileIsAbsentBecauseOmlxFallsBackToDefaults() {
        XCTAssertEqual(parse(""), .absent)
        XCTAssertEqual(parse(" \n"), .absent)
    }

    func testValuesThatCannotBecomeAnAddressAreUncheckable() {
        for text in [#"{"server":{"port":true}}"#, #"{"server":{"port":8123.5}}"#,
                     #"{"server":{"host":null}}"#, #"{"server":{"host":127}}"#, #"{"server":"x"}"#] {
            guard case .uncheckable = parse(text) else { return XCTFail("\(text) must not be guessed at") }
        }
    }

    func testPythonAcceptsWhatJSONSerializationRejects() {
        // Python's json accepts NaN, 1e400 and lone surrogates; a file it reads and this
        // command cannot is one whose address is unknown here.
        for text in [#"{"x":NaN,"server":{"port":9}}"#, #"{"x":1e400,"server":{"port":9}}"#,
                     #"{"x":"\ud800","server":{"port":9}}"#] {
            guard case .uncheckable = parse(text) else { return XCTFail("\(text) must be uncheckable") }
        }
    }

    func testRepeatedAddressKeyIsUncheckable() {
        // Python keeps the last of two equal keys, JSONSerialization the first.
        guard case .uncheckable = parse(#"{"server":{"port":8000,"port":9999}}"#) else {
            return XCTFail("two ports, two answers")
        }
        XCTAssertEqual(parse(#"{"log_level":"a","log_level":"b","server":{"port":8123}}"#),
                       .values(host: nil, port: 8123), "a repeat that cannot move the address is left alone")
    }

    func testSettingsPathFollowsOmlxsBasePathOrder() {
        let home = URL(fileURLWithPath: "/Users/u")
        XCTAssertEqual(ProbeTarget.omlxSettingsPath(environment: ["OMLX_BASE_PATH": "/x"], home: home,
                                                    bootstrap: "/y")?.path, "/x/settings.json")
        XCTAssertEqual(ProbeTarget.omlxSettingsPath(environment: ["OMLX_BASE_PATH": ""], home: home,
                                                    bootstrap: "  /y \n")?.path, "/y/settings.json")
        XCTAssertEqual(ProbeTarget.omlxSettingsPath(environment: [:], home: home, bootstrap: "~/z")?.path,
                       "/Users/u/z/settings.json")
        XCTAssertEqual(ProbeTarget.omlxSettingsPath(environment: [:], home: home, bootstrap: nil)?.path,
                       "/Users/u/.omlx/settings.json")
    }
}

/// A refused address can hold a password, and a message reaches scrollback and bug reports (#75).
final class RefusedAddressMessageTests: XCTestCase {

    private func message(
        _ arguments: [String] = [], _ environment: [String: String] = [:],
        file: ProbeTarget.OmlxServerFile = .absent, line: UInt = #line
    ) -> String {
        switch ProbeTarget.resolveChecked(
            arguments: arguments, environment: environment, serverFile: { file })
        {
        case .success(let url):
            XCTFail("expected a refusal, got \(url)", line: line)
            return ""
        case .failure(let error):
            return error.errorDescription ?? ""
        }
    }

    /// The last lines of every such message name --host and --port, so only the first counts.
    private func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first.map(String.init) ?? ""
    }

    func testAPasswordInARefusedAddressIsNotRepeated() {
        let addresses = [
            "http://u:hunter2@127.0.0.1:8000", "https://u:hunter2@gpu.lan", "u:hunter2@gpu.lan:8000",
            "hunter2@gpu.lan", "http://127.0.0.1:8000/?token=hunter2", "http://127.0.0.1:8000/#hunter2",
            "http://127.0.0.1:8000/hunter2", "u:hunter2,x@gpu.lan", "u:hunter2",
            "http://u%3Ahunter2%40gpu.lan:8000", "http://hunter2%40127.0.0.1:8000", "hunter2%40gpu.lan",
            "u:hunter2@\u{FE0F}gpu.lan", "hunter2@\u{301}gpu.lan", "u:hunter2\u{FF20}gpu.lan",
            #"u:hunter2\gpu.lan"#, "127.0.0.1;token=hunter2", "127.0.0.1&token=hunter2",
            "http://127.0.0.1;token=hunter2", "hunter2://127.0.0.1",
            "::1%40hunter2", "ab::%40hunter2",
        ]
        for address in addresses {
            for remote in [[:], ["OMLX_ALLOW_REMOTE": "1"]] {
                let messages = [
                    ("OMLX_URL", message([], remote.merging(["OMLX_URL": address]) { $1 })),
                    ("OMLX_PORT", message([], remote.merging(["OMLX_PORT": address]) { $1 })),
                    ("--port", message(["--port", address], remote)),
                    ("OMLX_HOST", message([], remote.merging(["OMLX_HOST": address]) { $1 })),
                    ("--host", message(["--host", address], remote)),
                    ("settings.json", message([], remote, file: .values(host: address, port: 8000, tls: false))),
                ]
                for (name, text) in messages {
                    XCTAssertFalse(text.contains("hunter2"), "\(address): \(text)")
                    XCTAssertTrue(firstLine(text).contains(name), "\(address) does not name \(name): \(text)")
                    XCTAssertFalse(text.contains("OMLX_ALLOW_REMOTE"), "\(address): \(text)")
                }
            }
        }
    }

    func testAnOrdinaryMistakeIsStillShown() {
        for host in ["evil.com:9999", "gpu.lan", "0127.0.0.1", "gp\u{FC}.lan", "[gpu.lan]", "192.168.0.10"] {
            XCTAssertTrue(firstLine(message(["--host", host])).contains(host.trimmingCharacters(in: ["[", "]"])), host)
        }
        XCTAssertTrue(message(["--port", "80800"]).contains("80800"))
        XCTAssertTrue(message([], ["OMLX_PORT": "8_100"]).contains("8_100"))
    }

    func testTheMessageSaysWhatTheURLCarries() {
        XCTAssertTrue(message([], ["OMLX_URL": "http://u:p@127.0.0.1"]).contains("a user name or password"))
        XCTAssertTrue(message([], ["OMLX_URL": "http://127.0.0.1/v1"]).contains("a path"))
        XCTAssertTrue(message([], ["OMLX_URL": "http://127.0.0.1?x=1"]).contains("a query"))
        XCTAssertTrue(message([], ["OMLX_URL": "http://127.0.0.1#x"]).contains("a fragment"))
        XCTAssertTrue(message([], ["OMLX_URL": "https://127.0.0.1"]).contains("and this is https"))
    }

    /// oMLX uses the first entry of a list and, with TLS, no host at all. What it does not use
    /// decides nothing here either.
    func testOnlyTheHostThatIsUsedDecides() {
        func url(_ host: String, tls: Bool = false) -> String? {
            try? ProbeTarget.resolveChecked(
                arguments: [], environment: [:],
                serverFile: { .values(host: host, port: 8000, tls: tls) }).get().absoluteString
        }
        XCTAssertEqual(url("127.0.0.1,10.0.0.0/8"), "http://127.0.0.1:8000")
        XCTAssertEqual(url("0.0.0.0, admin@example"), "http://127.0.0.1:8000")
        XCTAssertEqual(url("u:hunter2@gpu.lan", tls: true), "http://127.0.0.1:8000")
    }

    func testAnEncodedPasswordInASettingsAddressIsNotNamed() {
        for host in ["hunter2%40gpu.lan", "gpu.lan;token=hunter2"] {
            guard case .unusable(let reason) = LaunchSettings.judgeBaseURL("http://\(host):8000") else {
                XCTFail(host); continue
            }
            XCTAssertFalse(reason.contains("hunter2"), reason)
        }
        XCTAssertEqual(LaunchSettings.judgeBaseURL("http://gpu.lan:8000"), .notLoopback(host: "gpu.lan"))
        XCTAssertEqual(LaunchSettings.judgeBaseURL("http://127.0.0.1:8000"), .loopback)
        XCTAssertEqual(LaunchSettings.judgeBaseURL("http://[::1]:8000"), .loopback)
    }

    func testTheRestOfAListIsNotRepeatedEither() {
        let text = message(["--host", "gpu.lan:12345,x@h"])
        XCTAssertFalse(text.contains("12345"), text)
        XCTAssertTrue(firstLine(text).contains("--host"), text)
        XCTAssertTrue(firstLine(text).contains("another entry of the list"), text)
    }

    func testADigitsOnlyPasswordIsNotShown() {
        XCTAssertFalse(message(["--host", "admin:12345678"]).contains("12345678"))
    }

    func testTheZoneOfAnIPv6AddressIsPartOfTheHost() {
        for host in ["fe80::1%en0", "fe80::1%br-lan", "fe80::1%eth0.100", "fe80::1%vlan_1", "fe80::1%4",
                     "[fe80::1%25en0]", "[fe80::1%25abcdefghijklmno]:8000", "::1", "[::1]:8000"] {
            XCTAssertTrue(ProbeTarget.looksLikeHost(host), host)
        }
    }

    /// One expression for the whole list doubled its time with each entry. The first list took it
    /// about 8 seconds, so that it fails here; the others would not have ended.
    func testALongListIsReadAtOnce() {
        let first = Date()
        XCTAssertFalse(ProbeTarget.looksLikeHost(String(repeating: "1:2:3:4:5:6:7:8,", count: 20) + "@"))
        guard Date().timeIntervalSince(first) < 2 else { return XCTFail("the time grows with each entry") }
        let lists = [
            String(repeating: " ,", count: 16) + "@", String(repeating: "1:2:3:4:5:6:7:8,", count: 24) + "@",
            String(repeating: "1:2:3:4:5:6:7:8,", count: 2000) + "@", String(repeating: " ", count: 5000) + "@",
            String(repeating: "1:", count: 5000) + "@", String(repeating: "a", count: 5000) + "@",
        ]
        let start = Date()
        for list in lists { XCTAssertFalse(ProbeTarget.looksLikeHost(list)) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
