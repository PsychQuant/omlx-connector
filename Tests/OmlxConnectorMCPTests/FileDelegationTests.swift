import Foundation
import MCP
import XCTest

@testable import OmlxConnectorMCP

/// Issue #47: the caller is a cloud model. A call with file paths must not show it anything
/// of the input, of the result, or of what oMLX says about them.
final class FileDelegationTests: XCTestCase {

    /// Records the prompts, and can do something while it "works".
    private actor RecordingClient: OmlxClienting {
        private(set) var prompts: [String] = []
        private let finishReason: String
        private let whileWorking: @Sendable () -> Void

        init(finishReason: String = "stop", whileWorking: @escaping @Sendable () -> Void = {}) {
            self.finishReason = finishReason
            self.whileWorking = whileWorking
        }

        func listModels() async throws -> [ModelInfo] { [] }

        func complete(
            prompt: String, system: String?, model: String?, maxTokens: Int, temperature: Double?,
            thinking: Bool
        ) async throws -> CompletionResult {
            prompts.append(prompt)
            whileWorking()
            return CompletionResult(
                text: "SECRET-RESULT alpha", reasoning: "SECRET-THOUGHT", model: "stub",
                finishReason: finishReason, completionTokens: 3, elapsedSeconds: 0.1)
        }
    }

    private static let fileTools: [String: [String: Value]] = [
        "local_summarize": [:],
        "local_rewrite": ["instruction": .string("fix")],
        "local_classify": ["categories": .array([.string("alpha"), .string("beta")])],
        "local_complete": ["prompt": .string("Translate this."), "thinking": .bool(true)],
    ]

    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("omlx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    private func input(_ text: String = "SECRET-INPUT") throws -> String {
        try write(Data(text.utf8), "input.txt")
    }

    private func write(_ data: Data, _ name: String) throws -> String {
        try data.write(to: URL(fileURLWithPath: path(name)))
        return path(name)
    }

    /// The reply, or the message of the error, as the caller sees it.
    private func call(
        _ tool: String, _ arguments: [String: Value], client: any OmlxClienting
    ) async -> (text: String, failed: Bool) {
        let server = await OmlxConnectorServer(client: client)
        do {
            return (try await server.executeToolCall(name: tool, arguments: arguments), false)
        } catch {
            return (describeForDisplay(error), true)
        }
    }

    // spectra-scenario: file-delegation / The result goes to the output file / every file tool
    // spectra-scenario: file-delegation / The call succeeds / nothing of the input, the result or the reasoning
    func testEveryFileToolWorksFromFileToFileAndRepliesWithoutContent() async throws {
        let input = try input()
        for (tool, extra) in Self.fileTools {
            let client = RecordingClient()
            let output = path("\(tool).out")
            let arguments = extra.merging(
                ["input_path": .string(input), "output_path": .string(output)]) { $1 }
            let reply = await call(tool, arguments, client: client)

            XCTAssertFalse(reply.failed, "\(tool): \(reply.text)")
            let prompts = await client.prompts
            XCTAssertEqual(prompts.count, 1, tool)
            XCTAssertTrue(prompts.first?.contains("SECRET-INPUT") ?? false, tool)
            XCTAssertTrue(try String(contentsOfFile: output, encoding: .utf8).contains("SECRET-RESULT"), tool)

            XCTAssertFalse(reply.text.contains("SECRET"), "\(tool): \(reply.text)")
            XCTAssertFalse(reply.text.contains("alpha"), "\(tool): \(reply.text)")
            // A closed list: a new field has to be judged before it goes to the caller.
            let fields = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(reply.text.utf8)) as? [String: Any])
            // The size of the output is not in it: it would tell a "yes" from a "no".
            XCTAssertEqual(
                Set(fields.keys).subtracting(tool == "local_classify" ? ["matched"] : []),
                [
                    "task", "input_path", "output_path", "input_characters", "cut_off", "model",
                    "elapsed_seconds", "note",
                ], tool)
            XCTAssertEqual(fields["input_characters"] as? Int, 12, tool)
        }
    }

    // spectra-scenario: file-delegation / The parameters do not fit together / refused combinations
    func testCallsThatMixTheFormsAreRefused() async throws {
        let input = try input()
        let output = path("out.txt")
        let rows: [(arguments: [String: Value], message: String)] = [
            (["text": .string("x"), "input_path": .string(input), "output_path": .string(output)], "not both"),
            (["text": .int(3), "input_path": .string(input), "output_path": .string(output)], "not both"),
            ([:], "text or input_path is required"),
            (["input_path": .string(input)], "output_path is required"),
            (["text": .string("x"), "output_path": .string(output)], "output_path goes only with input_path"),
            (["input_path": .int(3), "output_path": .string(output)], "input_path must be a non-empty string"),
            (["input_path": .string("notes.txt"), "output_path": .string(output)], "input_path must be an absolute path"),
        ]
        for tool in ["local_summarize", "local_rewrite", "local_classify"] {
            for row in rows {
                let client = RecordingClient()
                let reply = await call(
                    tool, (Self.fileTools[tool] ?? [:]).merging(row.arguments) { $1 }, client: client)
                XCTAssertTrue(reply.failed, "\(tool) \(row.message)")
                XCTAssertTrue(reply.text.contains(row.message), "\(tool): \(reply.text)")
                let prompts = await client.prompts
                XCTAssertTrue(prompts.isEmpty, "\(tool): the model must not be asked")
            }
        }
        // local_complete always has a prompt, so only the pairing of the paths applies.
        for row in rows where row.message.contains("output_path") {
            let arguments = row.arguments.filter { $0.key != "text" }.merging(["prompt": .string("p")]) { $1 }
            let client = RecordingClient()
            let reply = await call("local_complete", arguments, client: client)
            XCTAssertTrue(reply.failed && reply.text.contains(row.message), reply.text)
            let prompts = await client.prompts
            XCTAssertTrue(prompts.isEmpty, row.message)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output))
    }

    // spectra-scenario: file-delegation / The call succeeds / a result that was cut off
    func testAResultThatWasCutOffIsReported() async throws {
        let input = try input()
        for (reason, expected) in [("length", "\"cut_off\" : true"), ("stop", "\"cut_off\" : false")] {
            let reply = await call(
                "local_rewrite",
                [
                    "instruction": .string("fix"), "input_path": .string(input),
                    "output_path": .string(path("\(reason).txt")),
                ], client: RecordingClient(finishReason: reason))
            XCTAssertEqual(reply.text.contains("Say that the end is missing."), reason == "length", reply.text)
            XCTAssertTrue(reply.text.contains(expected), reply.text)
        }
    }

    // spectra-scenario: file-delegation / The request to oMLX fails / an error that quotes the request
    // spectra-scenario: file-delegation / The request to oMLX fails / the text form still shows it
    func testAnErrorOfOmlxIsNotRepeatedForAFile() async throws {
        let omlx = try FakeHTTPServer { _ in
            .init(status: 400, body: #"{"error":{"message":"cannot parse: SECRET-INPUT"}}"#)
        }
        defer { omlx.stop() }
        let client = OmlxClient(
            baseURL: URL(string: "http://127.0.0.1:\(omlx.port)")!, timeout: 30, configuredModel: "m")
        let output = path("out.txt")

        let fromFile = await call(
            "local_summarize", ["input_path": .string(try input()), "output_path": .string(output)],
            client: client)
        XCTAssertTrue(fromFile.text.contains("HTTP 400"), fromFile.text)
        XCTAssertFalse(fromFile.text.contains("SECRET"), fromFile.text)
        XCTAssertFalse(fromFile.text.contains("cannot parse"), fromFile.text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output))

        let fromText = await call("local_summarize", ["text": .string("x")], client: client)
        XCTAssertTrue(fromText.text.contains("cannot parse"), fromText.text)
    }

    func testOtherErrorsLoseTheTextOfTheServerToo() {
        let redirect = describeForDisplay(withoutServerText(OmlxError.redirectRefused(location: "http://x/SECRET")))
        XCTAssertFalse(redirect.contains("SECRET"), redirect)
        let system = describeForDisplay(
            withoutServerText(NSError(domain: "D", code: 7, userInfo: [NSLocalizedDescriptionKey: "SECRET"])))
        XCTAssertFalse(system.contains("SECRET"), system)
        XCTAssertTrue(system.contains("D 7"), system)
        // Our own messages stay useful.
        let ours = describeForDisplay(withoutServerText(OmlxError.apiKeyRequired(baseURL: "http://127.0.0.1:1")))
        XCTAssertTrue(ours.contains("OMLX_TOKEN"), ours)
    }

    // spectra-scenario: file-delegation / The input cannot be used / refused inputs
    func testInputsThatAreNotTextAreRefused() async throws {
        XCTAssertEqual(mkfifo(path("pipe"), 0o600), 0)
        let rows: [(path: String, message: String)] = [
            (path("missing"), "No such file"),
            (folder.path, "not a regular file"),
            (path("pipe"), "not a regular file"),
            (try write(Data(count: TextFile.maxInputBytes + 1), "large"), "larger than 10 MB"),
            (try write(Data([0xFF, 0xFE, 0x00, 0x41]), "utf16"), "not a UTF-8 text file"),
            (try write(Data("SECRET\0".utf8), "zero"), "not a UTF-8 text file"),
            (try write(Data("  \n".utf8), "blank"), "no text in the file"),
        ]
        for row in rows {
            let client = RecordingClient()
            let reply = await call(
                "local_summarize",
                ["input_path": .string(row.path), "output_path": .string(path("out.txt"))], client: client)
            XCTAssertTrue(reply.failed && reply.text.contains(row.message), "\(row.message): \(reply.text)")
            XCTAssertTrue(reply.text.contains(row.path), reply.text)
            XCTAssertFalse(reply.text.contains("SECRET"), reply.text)
            let prompts = await client.prompts
            XCTAssertTrue(prompts.isEmpty, row.message)
        }
    }

    func testAByteOrderMarkIsDroppedAndTildeIsTheHomeFolder() throws {
        let file = try write(Data([0xEF, 0xBB, 0xBF]) + Data("甲".utf8), "bom")
        XCTAssertEqual(try TextFile.read(file), "甲")
        XCTAssertEqual(try TextFile.path("~/a.txt", parameter: "input_path"), NSHomeDirectory() + "/a.txt")
    }

    // spectra-scenario: file-delegation / The output path cannot be used / refused outputs
    func testAnOutputPathThatExistsIsRefusedBeforeTheModelIsAsked() async throws {
        let existing = try write(Data("keep".utf8), "existing.txt")
        try FileManager.default.createSymbolicLink(atPath: path("link"), withDestinationPath: path("nowhere"))
        for folder in ["locked", ".hidden"] {
            try FileManager.default.createDirectory(atPath: path(folder), withIntermediateDirectories: false)
        }
        try FileManager.default.createSymbolicLink(atPath: path("shown"), withDestinationPath: path(".hidden"))
        XCTAssertEqual(chmod(path("locked"), 0o500), 0)
        defer { chmod(path("locked"), 0o700) }
        let rows = [
            (path("locked/out.txt"), "no permission to write"),
            (path(".profile"), "hidden files"), (path(".hidden/out.txt"), "hidden files"),
            (path("shown/out.txt"), "hidden files"),
            (existing, "already exists"), (path("link"), "already exists"),
            (path("no/such/out.txt"), "the folder does not exist"),
            (path("new") + "/", "has to name a file"),
            (path(String(repeating: "x", count: 300)), "File name too long"),
        ]
        for (output, message) in rows {
            let client = RecordingClient()
            let reply = await call(
                "local_summarize", ["input_path": .string(try input()), "output_path": .string(output)],
                client: client)
            XCTAssertTrue(reply.failed && reply.text.contains(message), "\(message): \(reply.text)")
            let prompts = await client.prompts
            XCTAssertTrue(prompts.isEmpty, message)
        }
        XCTAssertEqual(try String(contentsOfFile: existing, encoding: .utf8), "keep")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("nowhere")))

        // Only the check, so that a mistake does not leave a file in the real folder.
        let home = NSHomeDirectory()
        for place in ["\(home)/Library", "\(home)/library/Preferences", "/System/Volumes/Data\(home)/Library"] {
            XCTAssertThrowsError(try TextFile.checkOutput(place + "/omlx-test.txt"), place) {
                XCTAssertTrue(describeForDisplay($0).contains("~/Library are refused"), describeForDisplay($0))
            }
        }
        let cloud = "\(home)/Library/CloudStorage"
        if access(cloud, W_OK) == 0 { XCTAssertNoThrow(try TextFile.checkOutput(cloud + "/omlx-test.txt")) }
    }

    // spectra-scenario: file-delegation / The output path cannot be used / a file that appears while the model works
    func testAFileThatAppearsMeanwhileIsNotReplaced() async throws {
        let output = path("late.txt")
        let client = RecordingClient {
            FileManager.default.createFile(atPath: output, contents: Data("other".utf8))
        }
        let reply = await call(
            "local_summarize", ["input_path": .string(try input()), "output_path": .string(output)],
            client: client)
        XCTAssertTrue(reply.failed && reply.text.contains("already exists"), reply.text)
        XCTAssertEqual(try String(contentsOfFile: output, encoding: .utf8), "other")
    }

    // spectra-scenario: file-delegation / The output file is created / access rights
    func testOnlyTheUserCanReadTheOutput() async throws {
        let output = path("private.txt")
        _ = await call(
            "local_summarize", ["input_path": .string(try input()), "output_path": .string(output)],
            client: RecordingClient())
        let attributes = try FileManager.default.attributesOfItem(atPath: output)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    // spectra-scenario: file-delegation / The output file is created / a folder that shares its files
    func testTheAccessListOfTheFolderIsNotTakenOver() async throws {
        func run(_ tool: String, _ arguments: [String]) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = pipe
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let input = try input()
        _ = try run("/bin/chmod", ["+a", "everyone allow read,file_inherit", folder.path])
        let plain = try write(Data("x".utf8), "plain.txt")
        XCTAssertTrue(try run("/bin/ls", ["-le", plain]).contains("inherited allow read"), "the test needs this")

        let output = path("private.txt")
        let reply = await call(
            "local_summarize", ["input_path": .string(input), "output_path": .string(output)],
            client: RecordingClient())
        XCTAssertFalse(reply.failed, reply.text)
        let empty = path("empty.txt")
        // Before anything is written, too, and in the moment in which it is created.
        close(try TextFile.create(empty) { name, options, access in
            let descriptor = openx_np(name, options, access)
            XCTAssertNil(acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED), "it had the list of its folder")
            return descriptor
        })
        for file in [output, empty] {
            let listing = try run("/bin/ls", ["-le", file])
            XCTAssertTrue(listing.hasPrefix("-rw-------"), listing)
            XCTAssertFalse(listing.contains("allow"), listing)
        }
    }

    // spectra-scenario: file-delegation / The output file is created / a disk without access lists
    func testADiskThatRefusesAccessListsWorks() throws {
        // What openx_np does on exFAT and FAT. Mounting such a disk here takes half a minute.
        func refuse(_: String, _: Int32, _: filesec_t) -> Int32 {
            errno = EINVAL
            return -1
        }
        let output = path("out.txt")
        close(try TextFile.create(output, openWithAccess: refuse))
        XCTAssertTrue(FileManager.default.fileExists(atPath: output))

        // If the file took over a list after all, it is not used.
        let process = try Process.run(
            URL(fileURLWithPath: "/bin/chmod"), arguments: ["+a", "everyone allow read,file_inherit", folder.path])
        process.waitUntilExit()
        XCTAssertThrowsError(try TextFile.create(path("shared.txt"), openWithAccess: refuse))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("shared.txt")))
    }

    // spectra-scenario: file-delegation / The result goes to the output file / what the files hold
    func testWhatTheOutputFileHolds() async throws {
        let input = try input()
        for tool in ["local_rewrite", "local_classify"] {
            _ = await call(
                tool,
                (Self.fileTools[tool] ?? [:]).merging(  // An empty text counts as not given.
                    ["text": .string(""), "input_path": .string(input), "output_path": .string(path(tool))]) { $1 },
                client: RecordingClient())
        }
        XCTAssertEqual(try String(contentsOfFile: path("local_rewrite"), encoding: .utf8), "SECRET-RESULT alpha\n")
        let answer = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path("local_classify"))))
                as? [String: Any])
        XCTAssertEqual(answer["category"] as? String, "alpha")
        XCTAssertEqual(answer["matched"] as? Bool, true)
        XCTAssertEqual(answer["raw_response"] as? String, "SECRET-RESULT alpha")
    }

    // spectra-scenario: file-delegation / The caller cancels / while the file is written
    func testACancelledCallLeavesNoFile() async throws {
        let path = path("out.txt")
        let error = await Task { () -> Error? in
            withUnsafeCurrentTask { $0?.cancel() }
            do { try TextFile.write("text", to: path) } catch { return error }
            return nil
        }.value
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    // spectra-scenario: file-delegation / An answer names a model / a model name from the answer
    func testOnlyAKnownModelNameIsPassedOn() async throws {
        for (answered, expected) in [("SECRET sentence", "asked"), ("listed", "listed"), ("asked", "asked")] {
            let server = try FakeHTTPServer { request in
                request.path.contains("status")
                    ? .init(status: 200, body: #"{"models":[{"id":"listed"}]}"#)
                    : .init(
                        status: 200,
                        body: #"{"model":"\#(answered)","choices":[{"message":{"content":"x"},"finish_reason":"stop"}]}"#)
            }
            defer { server.stop() }
            let result = try await complete(port: server.port)
            XCTAssertEqual(result, expected)
        }
    }

    // spectra-scenario: file-delegation / An answer names a model / the list of models
    func testTheListOfModelsIsAskedForOnceAndAgainAfterAnError() async throws {
        final class Lists: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
            var total: Int { lock.withLock { count } }
        }
        let lists = Lists()
        let server = try FakeHTTPServer { request in
            guard request.path.contains("status") else {
                return .init(
                    status: 200,
                    body: #"{"model":"listed","choices":[{"message":{"content":"x"},"finish_reason":"stop"}]}"#)
            }
            guard lists.next() > 1 else { return .init(status: 503, body: "") }
            Thread.sleep(forTimeInterval: 0.2)  // Long enough for the other answers to arrive.
            return .init(status: 200, body: #"{"models":[{"id":"listed"}]}"#)
        }
        defer { server.stop() }
        let client = client(port: server.port)
        let first = try await complete(client)
        XCTAssertEqual(first, "asked")
        let names = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<4 { group.addTask { try await self.complete(client) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(names, Array(repeating: "listed", count: 4))
        XCTAssertEqual(lists.total, 2)
    }

    private func client(port: UInt16) -> OmlxClient {
        OmlxClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!, timeout: 30, configuredModel: "asked")
    }

    private func complete(port: UInt16) async throws -> String { try await complete(client(port: port)) }

    /// The name of the model in the result.
    private func complete(_ client: OmlxClient) async throws -> String {
        try await client.complete(
            prompt: "x", system: nil, model: nil, maxTokens: 1, temperature: 0, thinking: false).model
    }

    // spectra-scenario: file-delegation / The output path cannot be used / a disk that is full
    func testHalfAFileIsRemoved() throws {
        let output = path("half.txt")
        XCTAssertThrowsError(try withFileSizeLimit { try TextFile.write(String(repeating: "x", count: 100_000), to: output) }) {
            XCTAssertTrue(describeForDisplay($0).contains("was removed"), describeForDisplay($0))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output))
    }

    /// Lets every write beyond 4,096 bytes fail, as on a full disk.
    private func withFileSizeLimit(_ body: () throws -> Void) throws {
        var old = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &old), 0)
        let handler = signal(SIGXFSZ, SIG_IGN)
        var small = rlimit(rlim_cur: 4096, rlim_max: old.rlim_max)
        XCTAssertEqual(setrlimit(RLIMIT_FSIZE, &small), 0)
        defer {
            setrlimit(RLIMIT_FSIZE, &old)
            signal(SIGXFSZ, handler)
        }
        try body()
    }

    // spectra-scenario: file-delegation / The output path cannot be used / a folder that refuses to delete
    func testHalfAFileThatCannotBeRemovedIsEmptied() throws {
        let locked = path("keep")
        try FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: false)
        func rule(_ change: String) throws {
            let process = try Process.run(
                URL(fileURLWithPath: "/bin/chmod"), arguments: [change, "everyone deny delete_child", locked])
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        try rule("+a")
        defer { try? rule("-a") }
        let output = locked + "/half.txt"
        XCTAssertThrowsError(try withFileSizeLimit { try TextFile.write(String(repeating: "x", count: 100_000), to: output) }) {
            XCTAssertTrue(describeForDisplay($0).contains("is empty now"), describeForDisplay($0))
        }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: output)).count, 0)
    }

    // spectra-scenario: file-delegation / The output path cannot be used / closing fails
    func testWhatIsSaidAfterAFailedClose() throws {
        struct Failed: Error {}
        /// Closes, as the system can do although it reports an error, and then fails.
        func closeAndFail(_ handle: FileHandle) throws { try handle.close(); throw Failed() }

        let output = path("closed.txt")
        XCTAssertThrowsError(try TextFile.write("secret", to: output, close: closeAndFail)) {
            XCTAssertTrue(describeForDisplay($0).contains("was removed"), describeForDisplay($0))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output))

        // A file that got the number of the closed one is left alone, and so is one at the same path.
        let other = path("other.txt")
        var reused: Int32 = -1
        XCTAssertThrowsError(try TextFile.write("secret", to: output) { handle in
            let number = handle.fileDescriptor
            try handle.close()
            XCTAssertEqual(rename(output, path("moved.txt")), 0)
            try Data("theirs".utf8).write(to: URL(fileURLWithPath: output))
            try Data("keep".utf8).write(to: URL(fileURLWithPath: other))
            reused = open(other, O_RDWR)
            if reused != number { XCTAssertEqual(dup2(reused, number), number); close(reused); reused = number }
            throw Failed()
        }) { XCTAssertTrue(describeForDisplay($0).contains("another file is there now"), describeForDisplay($0)) }
        close(reused)
        XCTAssertEqual(try String(contentsOfFile: other, encoding: .utf8), "keep")
        XCTAssertEqual(try String(contentsOfFile: output, encoding: .utf8), "theirs")
    }

    // spectra-scenario: file-delegation / The output path cannot be used / a call that is cancelled at the end
    func testACallThatIsCancelledAtTheEndLeavesNoFile() async throws {
        let output = path("late.txt")
        let call = Task {
            try TextFile.write("text", to: output) { try $0.close(); withUnsafeCurrentTask { $0?.cancel() } }
        }
        let result = await call.result
        guard case .failure(let error) = result, error is CancellationError else { return XCTFail("\(result)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output))
    }

    // spectra-scenario: file-delegation / A request takes too long / the time limit
    func testARequestThatTakesTooLongIsReportedAsThat() async throws {
        let slow = try FakeHTTPServer { _ in
            Thread.sleep(forTimeInterval: 1.3)
            return .init(status: 200, body: "{}")
        }
        defer { slow.stop() }
        let client = OmlxClient(
            baseURL: URL(string: "http://127.0.0.1:\(slow.port)")!, timeout: 0.5, configuredModel: "m")
        for arguments: [String: Value] in [
            ["text": .string("x")],
            ["input_path": .string(try input()), "output_path": .string(path("late.txt"))],
        ] {
            let reply = await call("local_summarize", arguments, client: client)
            XCTAssertTrue(reply.failed && reply.text.contains("did not answer within 0.5 seconds"), reply.text)
            XCTAssertTrue(reply.text.contains("OMLX_TIMEOUT"), reply.text)
            XCTAssertTrue(reply.text.contains("http://127.0.0.1:\(slow.port)"), reply.text)
        }
    }

    /// The model can be on another Mac of the user's: the address can be the near end of an SSH
    /// forward, which this server cannot see (#26).
    func testNoDescriptionSaysWhereTheModelRuns() throws {
        for tool in OmlxConnectorServer.defineTools() {
            // With the descriptions of the parameters.
            let schema = String(decoding: try JSONEncoder().encode(tool.inputSchema), as: UTF8.self)
            let text = try XCTUnwrap(tool.description) + schema
            for claim in ["this machine", "this Mac", "this computer", "stays on", "never leaves"] {
                XCTAssertFalse(text.contains(claim), "\(tool.name): \(claim)")
            }
        }
        let help = MCPIdentity.helpMessage.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertFalse(help.contains("running on this machine"))
        XCTAssertTrue(help.contains("or one on another Mac you own"))
    }

    // spectra-scenario: file-delegation / An agent reads the tool list / the tool list
    func testDescriptionsSayWhatTheTextFormDoesNotProtect() throws {
        let tools = OmlxConnectorServer.defineTools().filter { Self.fileTools.keys.contains($0.name) }
        XCTAssertEqual(tools.count, 4)
        for tool in tools {
            let description = try XCTUnwrap(tool.description)
            XCTAssertTrue(description.contains("input_path"), tool.name)
            XCTAssertTrue(description.contains("has already been sent"), tool.name)
            for promise in ["never sent", "never leaves"] {
                XCTAssertFalse(description.contains(promise), "\(tool.name): \(promise)")
            }
            XCTAssertEqual(tool.annotations.readOnlyHint, false, tool.name)
            XCTAssertEqual(tool.annotations.destructiveHint, false, tool.name)
        }
    }
}
