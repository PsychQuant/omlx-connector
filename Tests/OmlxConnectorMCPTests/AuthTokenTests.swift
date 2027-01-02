import Foundation
import OmlxConnectorCore
import XCTest

@testable import OmlxConnectorMCP

/// Issue #21: oMLX can require an API key, and the server had no way to send one.
/// The key comes from `OMLX_TOKEN`, goes only to the configured address, and never
/// appears in a message.
final class AuthTokenConfigTests: XCTestCase {

    // spectra-scenario: server-credential / OMLX_TOKEN has a value / whitespace and blank values
    func testTheKeyIsTheTrimmedValueAndBlankMeansNone() throws {
        let rows: [(value: String?, key: String?)] = [
            (nil, nil), ("", nil), ("  \n", nil), ("secret", "secret"), (" secret\n", "secret"),
        ]
        for row in rows {
            let environment = row.value.map { ["OMLX_TOKEN": $0] } ?? [:]
            XCTAssertEqual(
                try OmlxConfig.resolveAuthToken(environment: environment), row.key,
                "\(String(describing: row.value))")
        }
    }

    // spectra-scenario: server-credential / OMLX_TOKEN is not set / when the key of oMLX is used
    func testTheKeyOfOmlxOnThisMachineIsUsedForItsOwnAddressOnly() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("omlx-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        func write(_ text: String, _ folder: String) throws {
            let folder = home.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: folder.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        }
        func key(_ address: String, _ environment: [String: String] = [:]) throws -> String? {
            let environment = ["HOME": home.path].merging(environment) { $1 }
            return try OmlxConfig.serverKey(for: URL(string: address)!, environment: environment)?.value
        }
        let local = "http://127.0.0.1:8000"
        XCTAssertNil(try key(local), "no file")

        try write(#"{"server":{"host":"127.0.0.1","port":8000},"auth":{"api_key":"from-file"}}"#, ".omlx")
        XCTAssertEqual(try key(local), "from-file")
        XCTAssertEqual(try key(local, ["OMLX_TOKEN": " "]), "from-file")
        XCTAssertEqual(try key(local, ["OMLX_TOKEN": "set"]), "set")
        for other in [
            "http://127.0.0.1:8001", "http://127.0.0.1", "https://127.0.0.1:8000", "http://localhost:8000",
            "http://[::1]:8000", "http://127.0.0.2:8000", "http://gpu.lan:8000", "https://gpu.lan:8000",
        ] {
            XCTAssertNil(try key(other), other)
        }

        // The address in the settings, and the one address that it stands for.
        for (server, address, expected) in [
            (#""host":"0.0.0.0""#, local, "k"), (#""host":"127.0.0.1, 192.168.0.9""#, local, "k"),
            (#""host":"localhost""#, local, "k"), (#""host":"localhost""#, "http://localhost:8000", nil),
            (#""host":"Localhost""#, local, "k"), (#""host":"Localhost""#, "http://localhost:8000", nil),
            (#""host":"::1""#, "http://[::1]:8000", "k"), (#""host":"::1""#, local, nil),
            (#""host":"192.168.0.9""#, local, nil), (#""host":"192.168.0.9""#, "http://192.168.0.9:8000", nil),
            (#""host":7"#, local, nil), (#""port":80"#, "http://127.0.0.1", "k"),
            (#""port":"8000""#, local, "k"), (#""port":9000"#, local, nil), (#""port":null"#, local, nil),
            (#""port":true"#, "http://127.0.0.1:1", nil), (#""port":8000.0"#, local, nil),
            (#""port":8000,"port":9000"#, local, nil),
        ] as [(String, String, String?)] {
            try write(#"{"server":{\#(server)},"auth":{"api_key":"k"}}"#, ".omlx")
            XCTAssertEqual(try key(address), expected, "\(server) \(address)")
        }
        try write(#"{"server":{"host":"192.168.0.9"},"tls":{"enabled":true},"auth":{"api_key":"k"}}"#, ".omlx")
        XCTAssertEqual(try key(local), "k", "with https on, http is on 127.0.0.1")

        for (text, expected) in [
            (#"{"auth":{"api_key":"k"}}"#, "k"), (#"{"server":[],"auth":{"api_key":"k"}}"#, nil),
            (#"{"auth":{"api_key":""}}"#, nil), (#"{"auth":{"api_key":"a b"}}"#, nil), (#"{"auth":{"api_key":7}}"#, nil),
            (#"{"auth":{"api_key":"old","api_key":"new"}}"#, nil),
            (#"{"auth":{"api_key":"old"},"auth":{"api_key":"new"}}"#, nil), (#"{"auth":{"api_key":"k"},}"#, nil),
            ("{}", nil), ("not json", nil), ("", nil),
        ] as [(String, String?)] {
            try write(text, ".omlx")
            XCTAssertEqual(try key(local), expected, text)
        }

        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian] {
            let data = try XCTUnwrap(#"{"auth":{"api_key":"k"}}"#.data(using: encoding))
            try data.write(to: home.appendingPathComponent(".omlx/settings.json"))
            XCTAssertNil(try key(local), "\(encoding)")
        }

        // The folder can be elsewhere.
        try write(#"{"auth":{"api_key":"moved"}}"#, "models")
        try write(#"{"auth":{"api_key":"written"}}"#, "disk")
        try write(#"{"auth":{"api_key":"home"}}"#, ".")
        XCTAssertEqual(try key(local, ["OMLX_BASE_PATH": "~/models"]), "moved")
        XCTAssertEqual(try key(local, ["OMLX_BASE_PATH": home.path + "/models"]), "moved")
        XCTAssertEqual(try key(local, ["OMLX_BASE_PATH": "~"]), "home")
        XCTAssertNil(try key(local, ["OMLX_BASE_PATH": "~somebody/models"]))
        let app = home.appendingPathComponent("Library/Application Support/oMLX")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try (home.path + "/disk\n").write(to: app.appendingPathComponent("base-path"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try key(local), "written")
        XCTAssertEqual(try key(local, ["OMLX_BASE_PATH": ""]), "written")
        XCTAssertEqual(try key(local, ["OMLX_BASE_PATH": "~/models"]), "moved")
    }

    func testSettingsThatAreNoOrdinaryFileDoNotHoldUpTheStart() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("omlx-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".omlx/settings.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let environment = ["HOME": home.path]
        XCTAssertEqual(OmlxSettings.contents(environment: environment), .absent, "a folder")
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)
        guard case .uncheckable = OmlxSettings.contents(environment: environment) else { return XCTFail("a pipe") }
        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 17 << 20)
        try handle.close()
        guard case .uncheckable = OmlxSettings.contents(environment: environment) else { return XCTFail("17 MB") }
        XCTAssertNil(try OmlxConfig.serverKey(for: URL(string: "http://127.0.0.1:8000")!, environment: environment))

        // A link is followed, and one that leads nowhere is no file.
        let elsewhere = home.appendingPathComponent("elsewhere.json")
        for (target, expected) in [
            (elsewhere.path, OmlxSettings.Contents.text("{}", path: file.path)), ("/nowhere/settings.json", .absent),
            (file.path, .absent), ("/dev/null", .absent),
        ] {
            try "{}".write(to: elsewhere, atomically: true, encoding: .utf8)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: target)
            XCTAssertEqual(OmlxSettings.contents(environment: environment), expected, target)
        }

        // The file of the app that names the folder is checked in the same way.
        let app = home.appendingPathComponent("Library/Application Support/oMLX")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let named = app.appendingPathComponent("base-path")
        try "{}".write(to: home.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        try "~".write(to: named, atomically: true, encoding: .utf8)
        let found = OmlxSettings.contents(environment: environment)
        guard case .text("{}", _) = found else { return XCTFail("\(found)") }
        try ("~" + String(repeating: "\n", count: 17 << 20)).write(to: named, atomically: true, encoding: .utf8)
        XCTAssertEqual(OmlxSettings.contents(environment: environment), .absent)
    }

    func testTheAdviceAfterARefusalDependsOnWhereTheKeyIsFrom() {
        func text(_ error: OmlxError) -> String { error.errorDescription ?? "" }
        let variable = text(.apiKeyRefused(baseURL: "http://127.0.0.1:8000", source: .variable))
        XCTAssertTrue(variable.contains("refused the API key in OMLX_TOKEN"), variable)
        let settings = text(.apiKeyRefused(baseURL: "http://127.0.0.1:8000", source: .omlxSettings))
        XCTAssertTrue(settings.contains("from the settings of oMLX") && settings.contains("set OMLX_TOKEN"), settings)
        XCTAssertFalse(settings.contains("in OMLX_TOKEN"), settings)
        let held = text(.apiKeyHeldBack(reason: "r", source: .omlxSettings))
        XCTAssertFalse(held.contains("OMLX_TOKEN"), held)
    }

    // spectra-scenario: server-credential / OMLX_TOKEN is not set / the key reaches the request
    func testTheProgramUsesTheKeyOfOmlx() throws {
        let server = try FakeHTTPServer { _ in .init(status: 200, body: #"{"models":[]}"#) }
        defer { server.stop() }
        let (status, output) = try pingWithTheKeyOfOmlx(server)
        XCTAssertEqual(status, 0, output)
        XCTAssertEqual(server.received.map { $0.headers["authorization"] }, ["Bearer secret-7f3a"])
        XCTAssertFalse(output.contains("secret-7f3a"), output)
    }

    // spectra-scenario: server-credential / oMLX answers with 401 / the key of oMLX is wrong
    func testTheProgramSaysThatTheRefusedKeyIsFromTheSettings() throws {
        let server = try FakeHTTPServer { _ in .init(status: 401, body: "{}") }
        defer { server.stop() }
        let (status, output) = try pingWithTheKeyOfOmlx(server)
        XCTAssertNotEqual(status, 0, output)
        XCTAssertTrue(output.contains("refused the API key from the settings of oMLX"), output)
        XCTAssertFalse(output.contains("secret-7f3a"), output)

        let other = try FakeHTTPServer { _ in .init(status: 401, body: "{}") }
        defer { other.stop() }
        let redirecting = try FakeHTTPServer { _ in
            .init(status: 307, body: "", headers: ["Location": "http://127.0.0.1:\(other.port)/v1/models"])
        }
        defer { redirecting.stop() }
        let held = try pingWithTheKeyOfOmlx(redirecting).output
        XCTAssertTrue(held.contains("the key from the settings of oMLX was not sent"), held)
        XCTAssertEqual(other.received.map { $0.headers["authorization"] }, [nil])
    }

    /// Runs the built program without `OMLX_TOKEN`, with settings of oMLX that name `server`.
    private func pingWithTheKeyOfOmlx(_ server: FakeHTTPServer) throws -> (status: Int32, output: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("omlx-base-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try #"{"server":{"port":\#(server.port)},"auth":{"api_key":"secret-7f3a"}}"#.write(
            to: folder.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        let process = Process(), pipe = Pipe()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("OmlxConnectorMCP")
        process.arguments = ["--ping"]
        process.environment = ["OMLX_BASE_URL": "http://127.0.0.1:\(server.port)", "OMLX_BASE_PATH": folder.path]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }

    // spectra-scenario: server-credential / The value cannot be sent in a header / the message does not show the value
    func testAValueThatCannotBeSentStopsTheServerWithoutBeingShown() {
        for value in ["sec\nret", "sec ret", "secrét", "sec\u{0}ret", "sec\u{7F}ret"] {
            XCTAssertThrowsError(try OmlxConfig.resolveAuthToken(environment: ["OMLX_TOKEN": value])) { error in
                guard case OmlxError.invalidConfiguration = error else {
                    return XCTFail("expected invalidConfiguration, got \(error)")
                }
                let message = describeForDisplay(error)
                XCTAssertTrue(message.contains("OMLX_TOKEN"), message)
                XCTAssertFalse(message.contains(value), message)
                XCTAssertFalse(message.contains("ret"), message)
            }
        }
    }

    // spectra-scenario: server-credential / oMLX runs on another machine / where the key may go
    func testTheKeyIsNotSentInTheClearToAnotherMachine() {
        let rows: [(address: String, sent: Bool)] = [
            ("http://127.0.0.1:8000", true), ("http://localhost:8000", true), ("http://[::1]:8000", true),
            ("https://gpu.lan", true), ("HTTPS://gpu.lan", true), ("http://gpu.lan:8000", false),
        ]
        for row in rows {
            XCTAssertEqual(OmlxConfig.permitsToken(to: URL(string: row.address)!), row.sent, row.address)
        }
    }

    func testTheAddressIsSchemeHostAndPort() {
        let base = URL(string: "http://127.0.0.1:8000/x")!
        XCTAssertTrue(OmlxConfig.isSameAddress(URL(string: "HTTP://127.0.0.1:8000/v1/models")!, base))
        for other in ["https://127.0.0.1:8000/x", "http://127.0.0.1:8001/x", "http://localhost:8000/x", "http://127.0.0.1/x"] {
            XCTAssertFalse(OmlxConfig.isSameAddress(URL(string: other)!, base), other)
        }
        XCTAssertTrue(OmlxConfig.isSameAddress(URL(string: "https://gpu.lan")!, URL(string: "https://GPU.lan:443/x")!))
        XCTAssertTrue(OmlxConfig.isSameAddress(URL(string: "http://localhost")!, URL(string: "http://localhost:80")!))
    }
}

/// End to end, against real sockets on 127.0.0.1.
final class AuthTokenRequestTests: XCTestCase {

    private static let key = "secret-7f3a"
    private static let bearer = "Bearer secret-7f3a"

    private static func ok(_ request: FakeHTTPServer.Request) -> FakeHTTPServer.Response {
        request.method == "GET"
            ? .init(status: 200, body: #"{"models":[{"id":"m","loaded":true}]}"#)
            : .init(status: 200, body: #"{"choices":[{"message":{"content":"done"},"finish_reason":"stop"}]}"#)
    }

    private static let refusal = FakeHTTPServer.Response(
        status: 401, body: #"{"error":{"message":"API key required"}}"#)

    /// Runs the built program, as an MCP client starts it.
    private func run(
        token: String?, address: String, extra: [String: String] = [:]
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("OmlxConnectorMCP")
        process.arguments = ["--ping"]
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("OMLX_") }
        environment["OMLX_BASE_URL"] = address
        environment["OMLX_TOKEN"] = token
        environment.merge(extra) { $1 }
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }

    // spectra-scenario: server-credential / The program starts / the variable reaches the request
    func testTheProgramSendsTheKeyFromItsEnvironment() throws {
        let server = try FakeHTTPServer(respond: Self.ok)
        defer { server.stop() }
        let result = try run(token: Self.key, address: "http://127.0.0.1:\(server.port)")
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertEqual(server.received.map { $0.headers["authorization"] }, [Self.bearer])
        XCTAssertFalse(result.output.contains(Self.key), result.output)
    }

    // spectra-scenario: server-credential / The value cannot be sent in a header / the program ends
    func testTheProgramEndsWhenTheValueCannotBeSent() throws {
        let server = try FakeHTTPServer(respond: Self.ok)
        defer { server.stop() }
        let result = try run(token: "sec\nret", address: "http://127.0.0.1:\(server.port)")
        XCTAssertEqual(result.status, 2, result.output)
        XCTAssertTrue(result.output.contains("OMLX_TOKEN"), result.output)
        XCTAssertFalse(result.output.contains("ret"), result.output)
        XCTAssertTrue(server.received.isEmpty)
    }

    // spectra-scenario: server-credential / A proxy is set in the system / the settings of a connection
    func testRequestsToThisMachineUseNoProxy() {
        for (address, direct) in [("http://127.0.0.1:8000", true), ("http://localhost:1", true), ("https://gpu.lan", false)] {
            let config = OmlxConfig.sessionConfiguration(base: URL(string: address)!, timeout: 5)
            XCTAssertEqual(config.connectionProxyDictionary?.isEmpty, direct ? true : nil, address)
            let used = OmlxClient(baseURL: URL(string: address)!, timeout: 5).session.configuration
            XCTAssertEqual(used.connectionProxyDictionary?.isEmpty, direct ? true : nil, "the client, \(address)")
        }
    }

    // spectra-scenario: server-credential / oMLX repeats the key in an error / a redirect that repeats the key
    func testARefusedRedirectShowsOnlyTheAddress() async throws {
        let server = try FakeHTTPServer { _ in
            .init(status: 302, body: "", headers: ["Location": "http://u:p@sso.example:81/in?t=\(Self.key)#\(Self.key)"])
        }
        defer { server.stop() }
        let message = await failure(client(for: server))
        XCTAssertTrue(message.contains("http://sso.example:81,"), message)
        for hidden in [Self.key, "u:p", "/in"] { XCTAssertFalse(message.contains(hidden), message) }
    }

    func testHidingTheKeyTakesNoTimeOnAnyText() {
        // `\\n` in raw JSON is a line break or a backslash before the first character of this key.
        let start = Date()
        for key in ["nnn\"k", "bbfr", "x"] {
            _ = sanitizeErrorMessage(String(repeating: #"\n\b"#, count: 20_000) + "nn", hiding: key)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertEqual(sanitizeErrorMessage(#"a \nnk z"#, hiding: "nk"), #"a \n[API key] z"#)
    }

    // spectra-scenario: server-credential / oMLX repeats the key in an error / other spellings of the key
    func testOtherSpellingsOfTheKeyAreCleaned() async throws {
        let key = #"se"c\r/et"#
        let bodies = [
            #"{"error":{"message":"bad se\"c\u0001\\r/et"}}"#,  // a control character inside
            #"{"detail":"bad se\"c\\r/et"}"#, #"{"detail":"bad se\"c\\r\/et"}"#,  // shown as raw JSON
            #"{"detail":"bad se\"c\\\u0007r/et"}"#, #"{"detail":"bad \u0073e\u0022c\u005Cr\u002fet"}"#,
            #"{"detail":"bad se\"c\\r/et"# + "\u{301}" + #""}"#,  // a combining mark after it
        ]
        for body in bodies {
            let server = try FakeHTTPServer { _ in .init(status: 500, body: body) }
            defer { server.stop() }
            let message = await failure(client(for: server, key: key))
            XCTAssertTrue(message.contains("bad [API key"), message)
        }
    }

    // spectra-scenario: server-credential / oMLX answers with 401 / no key for another machine
    func testTheAdviceForAnotherMachineIsHttps() async throws {
        let server = try FakeHTTPServer { _ in Self.refusal }
        defer { server.stop() }
        let message = await failure(client(for: server, key: nil, host: "127.1"))
        XCTAssertTrue(message.contains("Set OMLX_TOKEN") && message.contains("only over https"), message)
        XCTAssertFalse(message.contains("skip"), message)
    }

    // spectra-scenario: server-credential / oMLX repeats the key in an error / a password in the address
    func testAPasswordInTheAddressIsNotShown() async throws {
        let server = try FakeHTTPServer { _ in Self.refusal }
        defer { server.stop() }
        for (key, host) in [(nil, "127.0.0.1"), (Self.key, "127.0.0.1"), (Self.key, "127.1")] {
            let message = await failure(client(for: server, key: key, host: "user:pass@\(host)"))
            XCTAssertTrue(message.contains("http://\(host):\(server.port)"), message)
            XCTAssertFalse(message.contains("pass@"), message)
        }
    }

    // spectra-scenario: server-credential / oMLX repeats the key in an error / a server that is not there
    func testAPasswordInAnAddressWithoutAServerIsNotShown() async {
        let message = await failure(
            OmlxClient(baseURL: URL(string: "http://user:secret@127.0.0.1:1/v1")!, timeout: 5))
        XCTAssertTrue(message.contains("http://127.0.0.1:1"), message)
        XCTAssertFalse(message.contains("secret"), message)
    }

    /// `host: "127.1"` stands in for another machine, as in the redirect tests: the gate
    /// does not take it for this one, and a connection to it still arrives here.
    private func client(
        for server: FakeHTTPServer, key: String? = AuthTokenRequestTests.key, host: String = "127.0.0.1"
    ) -> OmlxClient {
        OmlxClient(
            baseURL: URL(string: "http://\(host):\(server.port)")!, timeout: 30, configuredModel: "m",
            authToken: key)
    }

    private func complete(_ client: OmlxClient) async throws {
        _ = try await client.complete(
            prompt: "p", system: nil, model: nil, maxTokens: 8, temperature: nil, thinking: true)
    }

    /// The message a caller would see for a failing `listModels`.
    private func failure(_ client: OmlxClient, file: StaticString = #filePath, line: UInt = #line) async -> String {
        do {
            _ = try await client.listModels()
            XCTFail("expected an error", file: file, line: line)
            return ""
        } catch {
            return describeForDisplay(error)
        }
    }

    // spectra-scenario: server-credential / oMLX runs on this machine / both kinds of request carry the key
    func testEveryRequestCarriesTheKey() async throws {
        let server = try FakeHTTPServer(respond: Self.ok)
        defer { server.stop() }
        let client = client(for: server)
        _ = try await client.listModels()
        try await complete(client)
        XCTAssertEqual(server.received.map { $0.headers["authorization"] }, [Self.bearer, Self.bearer])
    }

    // spectra-scenario: server-credential / oMLX runs on this machine / no key, no header
    func testWithoutAKeyThereIsNoHeader() async throws {
        let server = try FakeHTTPServer(respond: Self.ok)
        defer { server.stop() }
        try await complete(client(for: server, key: nil))
        XCTAssertEqual(server.received.count, 1)
        XCTAssertNil(server.received.first?.headers["authorization"])
    }

    // spectra-scenario: server-credential / The server answers with a redirect / another port on this machine
    func testARedirectToAnotherPortDoesNotCarryTheKey() async throws {
        let target = try FakeHTTPServer(respond: Self.ok)
        defer { target.stop() }
        let origin = try FakeHTTPServer { _ in
            .init(status: 307, body: "", headers: ["Location": "http://127.0.0.1:\(target.port)/v1/chat/completions"])
        }
        defer { origin.stop() }
        try await complete(client(for: origin))
        XCTAssertEqual(origin.received.first?.headers["authorization"], Self.bearer)
        XCTAssertEqual(target.received.count, 1, "the redirect itself is still followed")
        XCTAssertNil(target.received.first?.headers["authorization"])
    }

    // spectra-scenario: server-credential / The server answers with a redirect / the same address
    func testARedirectOnTheSameAddressKeepsTheKey() async throws {
        let server = try FakeHTTPServer { request in
            request.path == "/moved"
                ? Self.ok(request) : .init(status: 307, body: "", headers: ["Location": "/moved"])
        }
        defer { server.stop() }
        try await complete(client(for: server))
        XCTAssertEqual(server.received.map(\.path), ["/v1/chat/completions", "/moved"])
        XCTAssertEqual(server.received.map { $0.headers["authorization"] }, [Self.bearer, Self.bearer])
    }

    // spectra-scenario: server-credential / oMLX answers with 401 / no key is set
    func testARefusalWithoutAKeySaysHowToSetOne() async throws {
        let server = try FakeHTTPServer { _ in Self.refusal }
        defer { server.stop() }
        let message = await failure(client(for: server, key: nil))
        XCTAssertTrue(message.contains("requires an API key"), message)
        XCTAssertTrue(message.contains("Set OMLX_TOKEN"), message)
        XCTAssertTrue(message.contains("skip"), "names the alternative in oMLX: \(message)")
    }

    // spectra-scenario: server-credential / oMLX answers with 401 / the key is wrong
    func testARefusedKeyIsReportedAsRefused() async throws {
        let server = try FakeHTTPServer { _ in Self.refusal }
        defer { server.stop() }
        let message = await failure(client(for: server))
        XCTAssertTrue(message.contains("refused the API key in OMLX_TOKEN"), message)
        XCTAssertFalse(message.contains(Self.key), message)
    }

    // spectra-scenario: server-credential / The key would travel unencrypted / no request leaves
    func testNothingIsSentWhereTheKeyMayNotGo() async throws {
        let server = try FakeHTTPServer(respond: Self.ok)
        defer { server.stop() }
        let client = client(for: server, host: "127.1")
        let listing = await failure(client)
        var completing = ""
        do { try await complete(client) } catch { completing = describeForDisplay(error) }
        XCTAssertTrue(server.received.isEmpty, "\(server.received)")
        for message in [listing, completing] {
            XCTAssertTrue(message.contains("Nothing was sent"), message)
            XCTAssertTrue(message.contains("OMLX_TOKEN") && message.contains("https"), message)
            XCTAssertTrue(message.contains("SSH forward"), message)
            XCTAssertTrue(message.contains("Without the key, the text would still be unencrypted"), message)
            XCTAssertFalse(message.contains(Self.key), message)
        }
    }

    // spectra-scenario: server-credential / The key would travel unencrypted / there is no key
    func testWithoutAKeyTheOptInStillCoversHttp() async throws {
        let server = try FakeHTTPServer(respond: Self.ok)
        defer { server.stop() }
        try await complete(client(for: server, key: nil, host: "127.1"))
        XCTAssertEqual(server.received.count, 1)
    }

    // spectra-scenario: server-credential / The key would travel unencrypted / the program stops the call
    func testTheProgramSendsNothingWhereTheKeyMayNotGo() throws {
        // A name that stands for another machine and is not looked up: a request would end
        // with another message.
        let result = try run(
            token: Self.key, address: "http://gpu.invalid:8000", extra: ["OMLX_ALLOW_REMOTE": "1"])
        XCTAssertEqual(result.status, 1, result.output)
        XCTAssertTrue(result.output.contains("Nothing was sent"), result.output)
        XCTAssertFalse(result.output.contains(Self.key), result.output)
    }

    // spectra-scenario: server-credential / oMLX answers with 401 / the redirect target wants a key
    func testARefusalAfterARedirectSaysTheKeyStayedBehind() async throws {
        let target = try FakeHTTPServer { _ in Self.refusal }
        defer { target.stop() }
        let origin = try FakeHTTPServer { _ in
            .init(status: 307, body: "", headers: ["Location": "http://127.0.0.1:\(target.port)/v1/models/status"])
        }
        defer { origin.stop() }
        let message = await failure(client(for: origin))
        XCTAssertTrue(message.contains("OMLX_TOKEN was not sent"), message)
        XCTAssertTrue(message.contains("redirect"), message)
        XCTAssertFalse(message.contains(Self.key), message)
    }

    // spectra-scenario: server-credential / oMLX repeats the key in an error / an error that repeats the header
    func testAnErrorThatRepeatsTheKeyIsCleaned() async throws {
        // The second answer puts the key across the length limit of the sanitizer: cleaning
        // after the cut would leave the first half of the key.
        let padding = String(repeating: "x", count: 495)
        for text in ["bad header: \(Self.bearer)", padding + Self.key] {
            let server = try FakeHTTPServer { _ in .init(status: 500, body: #"{"error":{"message":"\#(text)"}}"#) }
            defer { server.stop() }
            let message = await failure(client(for: server))
            XCTAssertFalse(message.contains("secre"), message)
            XCTAssertTrue(message.contains(text.hasPrefix("bad") ? "bad header: Bearer [API key]" : padding), message)
        }
    }
}
