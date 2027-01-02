import XCTest

@testable import OmlxClaude

/// The folder of one `omlx-claude` session, and the arguments that belong to this command.
final class SessionFolderTests: XCTestCase {

    private let files = FileManager.default
    private var home: URL!
    private var parent: URL { home.appendingPathComponent("Library/Caches/omlx-claude") }
    private var environment: [String: String] { ["HOME": home.path] }

    override func setUpWithError() throws {
        home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try files.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() { try? files.removeItem(at: home) }

    private func put(_ text: String, _ path: String) throws {
        let file = home.appendingPathComponent(path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func read(_ path: String) -> String? {
        files.contents(atPath: home.appendingPathComponent(path).path).map { String(decoding: $0, as: UTF8.self) }
    }

    private func session(process: Int32 = getpid()) throws -> SessionFolder {
        try SessionFolder.create(in: parent, process: process, claudeFolder: home.appendingPathComponent(".claude"))
    }

    // spectra-scenario: session-files / The key is not on a command line / who can read the files
    func testOnlyTheUserCanReadTheFiles() throws {
        let session = try session()
        try SessionFolder.write(Data("key".utf8), to: session.payload)
        _ = try session.makeOmlxSettings(key: "k", environment: environment)
        func mode(_ url: URL) throws -> Int? { try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        for folder in [parent, session.url, session.omlx] { XCTAssertEqual(try mode(folder), 0o700, folder.path) }
        for file in [session.payload, session.omlx.appendingPathComponent("settings.json")] {
            XCTAssertEqual(try mode(file), 0o600, file.path)
        }
    }

    // spectra-scenario: session-files / oMLX asks for its models / which settings oMLX gets
    func testOmlxGetsItsSettingsWithTheOtherKey() throws {
        func settings(_ key: String) throws -> [String: Any]? {
            let session = try session()
            defer { session.remove() }
            guard let folder = try session.makeOmlxSettings(key: key, environment: environment) else { return nil }
            return try JSONSerialization.jsonObject(
                with: Data(contentsOf: folder.appendingPathComponent("settings.json"))) as? [String: Any]
        }
        XCTAssertEqual((try settings("new")?["auth"] as? [String: Any])?["api_key"] as? String, "new", "oMLX has no settings")
        try put(#"{"server":{"port":9000},"auth":{"api_key":"old","skip":true}}"#, ".omlx/settings.json")
        let changed = try XCTUnwrap(settings("new"))
        XCTAssertEqual((changed["auth"] as? [String: Any])?["api_key"] as? String, "new")
        XCTAssertEqual((changed["auth"] as? [String: Any])?["skip"] as? Bool, true)
        XCTAssertEqual((changed["server"] as? [String: Any])?["port"] as? Int, 9000)
        XCTAssertNil(try settings("old"), "it has the key already")
        try put("{not json", ".omlx/settings.json")
        XCTAssertNil(try settings("new"), "nothing changes for settings that cannot be read here")
    }

    func testWithoutClaudeCodeThereIsNoStarter() throws {
        XCTAssertNil(try session().makeStarter(environment: ["HOME": home.path, "PATH": home.path]))
        try put("", ".claude/local/claude")
        let program = home.appendingPathComponent(".claude/local/claude")
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try files.createDirectory(at: home.appendingPathComponent("folders/claude"), withIntermediateDirectories: true)
        let path = home.appendingPathComponent("folders").path  // a folder with that name is no program
        let bin = try XCTUnwrap(session().makeStarter(environment: ["HOME": home.path, "PATH": path]))
        let script = try String(contentsOf: bin.appendingPathComponent("claude"), encoding: .utf8)
        XCTAssertTrue(script.contains("exec '\(program.path)'"), script)
    }

    /// A process that has ended.
    private func endedProcess() throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        return process.processIdentifier
    }

    // spectra-scenario: session-files / The Mac stops in the middle of a session / the next launch
    func testFoldersThatNothingUsesAreRemoved() throws {
        let running = try session()
        let ended = try session(process: endedProcess())
        let reused = parent.appendingPathComponent("\(getpid())-1")  // the number belongs to another process now
        try files.createDirectory(at: reused, withIntermediateDirectories: true)
        try put("theirs", "Library/Caches/omlx-claude/notes.txt")
        SessionFolder.removeUnused(in: parent)
        XCTAssertTrue(files.fileExists(atPath: running.url.path))
        XCTAssertFalse(files.fileExists(atPath: ended.url.path))
        XCTAssertFalse(files.fileExists(atPath: reused.path))
        XCTAssertEqual(read("Library/Caches/omlx-claude/notes.txt"), "theirs")
    }

    // spectra-scenario: session-files / A background session goes on / its record names the file
    func testAFolderThatABackgroundSessionNamesStays() throws {
        for record in [".claude/jobs/1a/state.json", ".claude/daemon/roster.json"] {
            let session = try session(process: endedProcess())
            try put(#"{"args":["--settings","\#(session.payload.path)"]}"#, record)
            SessionFolder.removeUnused(in: parent)
            XCTAssertTrue(files.fileExists(atPath: session.url.path), record)
            try files.removeItem(at: home.appendingPathComponent(record))
            SessionFolder.removeUnused(in: parent)
            XCTAssertFalse(files.fileExists(atPath: session.url.path), record)
        }
    }

    func testAFolderThatAnotherProcessNamesStays() throws {
        let session = try session(process: endedProcess())
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sh")
        other.arguments = ["-c", "read x", session.payload.path]
        other.standardInput = Pipe()
        try other.run()
        SessionFolder.removeUnused(in: parent)
        XCTAssertTrue(files.fileExists(atPath: session.url.path))
        other.terminate()
        other.waitUntilExit()
        SessionFolder.removeUnused(in: parent)
        XCTAssertFalse(files.fileExists(atPath: session.url.path))
    }

    func testAProcessThatItsParentHasNotAskedAboutHasEnded() throws {
        var child: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("true"), nil]
        defer { free(arguments[0]) }
        XCTAssertEqual(posix_spawn(&child, "/usr/bin/true", nil, nil, &arguments, nil), 0)
        defer { waitpid(child, nil, 0) }
        var info = siginfo_t()
        waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT)
        XCTAssertTrue(SessionFolder.hasEnded(process: child, started: 1_700_000_000))
        XCTAssertEqual(SessionFolder.startTime(of: child), 0)
    }

    func testAProcessThatCannotBeExaminedHasNotEnded() {
        XCTAssertNil(SessionFolder.startTime(of: 1))  // launchd, which belongs to root
        XCTAssertFalse(SessionFolder.hasEnded(process: 1, started: 1))
        XCTAssertTrue(SessionFolder.hasEnded(process: 99_999_999, started: 1))
    }

    func testOnlyItsOwnFoldersAreNamed() {
        for name in ["", "12", "12-", "-12", "12-3-4", "a-1", "0-1", "finishing-1"] { XCTAssertNil(SessionFolder.owner(of: name), name) }
        XCTAssertEqual(SessionFolder.owner(of: "12-34")?.process, 12)
        XCTAssertNotNil(SessionFolder.startTime(of: getpid()))
        XCTAssertNil(SessionFolder.startTime(of: 99_999_999))
    }

    // spectra-scenario: session-files / An argument belongs to Claude Code / options after the separator
    func testOnlyOptionsBeforeTheSeparatorAreOurs() {
        func asks(_ arguments: String...) -> Bool { LaunchSettings.asksFor(["--version", "-v"], arguments: arguments) }
        XCTAssertTrue(asks("-v"))
        XCTAssertTrue(asks("--model", "m", "--version"))
        XCTAssertTrue(asks("--cross-session", "-v"))
        XCTAssertFalse(asks("--", "-v"))
        XCTAssertFalse(asks("--model", "-v"))
        XCTAssertFalse(asks())
    }

    // spectra-scenario: session-files / A separator can be a value / a settings option behind it
    func testASettingsOptionBehindAValueIsRefused() {
        func verdict(_ arguments: String...) -> LaunchSettings.ForwardedSettingsVerdict {
            LaunchSettings.forwardedSettingsVerdict(arguments: arguments, baseURL: "http://127.0.0.1:8000")
        }
        guard case .refuseUnusable(let reason) = verdict("--", "--append-system-prompt", "--", "--settings", "{}") else {
            return XCTFail("Claude Code can read that --settings")
        }
        XCTAssertTrue(reason.contains("--append-system-prompt"), reason)
        XCTAssertEqual(verdict("--", "-p", "hi", "--", "--settings"), .absent, "the -- follows a value")
        XCTAssertEqual(verdict("--", "-p", "--", "explain --settings"), .absent)
        XCTAssertEqual(verdict("--", "--append-system-prompt=x", "--", "--settings", "{}"), .absent)
    }
}
