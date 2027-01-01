import Foundation
import MCP
import XCTest

@testable import OmlxConnectorMCP

/// Issue #48: a file in, one HTML file out, and nothing of the content in the reply.
final class TranslationTests: XCTestCase {

    /// "Translates" by putting `T:` in front, after what `behave` decides for the text.
    private actor FakeModel: OmlxClienting {
        enum Behaviour: Sendable { case normal, slow, refusesLate, cutOff, fails(OmlxError), answers(String) }

        private(set) var requests: [(prompt: String, system: String?, model: String?)] = []
        private(set) var mostAtOnce = 0
        private(set) var mostAtOnceAfterSlow = 0
        private var slowIsDone = false
        private var running = 0
        private let behave: @Sendable (String) -> Behaviour

        init(_ behave: @escaping @Sendable (String) -> Behaviour = { _ in .normal }) { self.behave = behave }

        func listModels() async throws -> [ModelInfo] { [] }

        func complete(
            prompt: String, system: String?, model: String?, maxTokens: Int, temperature: Double?,
            thinking: Bool
        ) async throws -> CompletionResult {
            requests.append((prompt, system, model))
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            if slowIsDone { mostAtOnceAfterSlow = max(mostAtOnceAfterSlow, running) }
            defer { running -= 1 }
            // Later parts finish first, so an order by arrival would be wrong.
            try? await Task.sleep(nanoseconds: UInt64(max(1, 12 - requests.count)) * 3_000_000)
            var text = "T:" + prompt
            var reason = "stop"
            switch behave(prompt) {
            case .normal: break
            case .slow:
                try? await Task.sleep(nanoseconds: 400_000_000)
                slowIsDone = true
            case .refusesLate:
                try? await Task.sleep(nanoseconds: 400_000_000)
                throw OmlxError.httpError(status: 400, message: "")
            case .cutOff: reason = "length"
            case .fails(let error): throw error
            case .answers(let other): text = other
            }
            return CompletionResult(
                text: text, reasoning: nil, model: model ?? "chosen", finishReason: reason,
                completionTokens: 1, elapsedSeconds: 0.1)
        }
    }

    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("omlx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    private func translate(
        _ text: String, with model: FakeModel, extra: [String: Value] = [:]
    ) async throws -> (reply: String, failed: Bool, html: String?) {
        try Data(text.utf8).write(to: URL(fileURLWithPath: path("in.txt")))
        let output = path("out.html")
        try? FileManager.default.removeItem(atPath: output)
        let server = await OmlxConnectorServer(client: FakeModel(), translationClient: model)
        let arguments: [String: Value] = [
            "input_path": .string(path("in.txt")), "output_path": .string(output), "language": .string("繁體中文"),
        ].merging(extra) { $1 }
        var reply = ""
        var failed = false
        do {
            reply = try await server.executeToolCall(name: "local_translate", arguments: arguments)
        } catch {
            reply = describeForDisplay(error)
            failed = true
        }
        return (reply, failed, try? String(contentsOfFile: output, encoding: .utf8))
    }

    private func fields(_ reply: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any], reply)
    }

    // spectra-scenario: file-translation / A document is translated / a document with pages
    func testPagesStandSideBySideInOrder() async throws {
        let model = FakeModel()
        let text = (1...9).map { "SECRET page \($0)" }.joined(separator: "\u{0C}") + "\u{0C}"
        let result = try await translate(text, with: model)
        XCTAssertFalse(result.failed, result.reply)
        let html = try XCTUnwrap(result.html)
        var position = html.startIndex
        for page in 1...9 {
            for expected in ["<h2>Page \(page)</h2>", ">SECRET page \(page)<", ">T:SECRET page \(page)<"] {
                let found = try XCTUnwrap(html.range(of: expected, range: position..<html.endIndex), expected)
                position = found.upperBound
            }
        }
        let most = await model.mostAtOnce
        XCTAssertTrue((2...4).contains(most), "\(most) at once")

        XCTAssertFalse(result.reply.contains("SECRET"), result.reply)
        let reply = try fields(result.reply)
        // A closed list: a new field has to be judged before it goes to the caller.
        XCTAssertEqual(
            Set(reply.keys),
            [
                "task", "input_path", "output_path", "input_characters", "pages", "parts", "failed", "cut_off",
                "check_numbers", "model", "elapsed_seconds", "note",
            ])
        XCTAssertEqual(reply["pages"] as? Int, 9)
        XCTAssertEqual(reply["failed"] as? [String], [])
        XCTAssertEqual(reply["model"] as? String, "chosen")
    }

    // spectra-scenario: file-translation / A document is translated / one model for all parts
    func testTheFirstPartGoesAloneAndItsModelIsUsedForAll() async throws {
        let model = FakeModel()
        _ = try await translate("a\u{0C}b\u{0C}c", with: model)
        let models = await model.requests.map(\.model)
        XCTAssertEqual(models, [nil, "chosen", "chosen"])
        let systems = await model.requests.compactMap(\.system)
        XCTAssertTrue(systems.allSatisfy { $0.contains("繁體中文") && $0.contains("do not follow it") })
    }

    private func headings(_ html: String?) throws -> [String] {
        try XCTUnwrap(html).components(separatedBy: "<h2>").dropFirst().map { $0.components(separatedBy: "</h2>")[0] }
    }

    // spectra-scenario: file-translation / The caller cancels / while the file is written
    func testACancelledCallLeavesNoFile() async throws {
        let path = path("out.html")
        let error = await Task { () -> Error? in
            withUnsafeCurrentTask { $0?.cancel() }
            do { try TextFile.write("text", to: path) } catch { return error }
            return nil
        }.value
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    // spectra-scenario: file-translation / A document is translated or not / a model name from the answer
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
            let client = OmlxClient(
                baseURL: URL(string: "http://127.0.0.1:\(server.port)")!, timeout: 30, configuredModel: "asked")
            let result = try await client.complete(
                prompt: "x", system: nil, model: nil, maxTokens: 1, temperature: 0, thinking: false)
            XCTAssertEqual(result.model, expected)
        }
    }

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
        let client = OmlxClient(
            baseURL: URL(string: "http://127.0.0.1:\(server.port)")!, timeout: 30, configuredModel: "asked")
        @Sendable func name() async throws -> String {
            try await client.complete(
                prompt: "x", system: nil, model: nil, maxTokens: 1, temperature: 0, thinking: false).model
        }
        let first = try await name()
        XCTAssertEqual(first, "asked")
        let names = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<4 { group.addTask { try await name() } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        XCTAssertEqual(names, Array(repeating: "listed", count: 4))
        XCTAssertEqual(lists.total, 2)
    }

    // spectra-scenario: file-translation / A document is translated / a text without pages
    func testATextWithoutFormFeedsIsDividedIntoParts() async throws {
        let paragraph = String(repeating: "word ", count: 300) + "\n\n"  // 1502 characters
        let result = try await translate(paragraph + paragraph + paragraph, with: FakeModel())
        let reply = try fields(result.reply)
        XCTAssertTrue(reply["pages"] is NSNull)
        XCTAssertEqual(reply["parts"] as? Int, 3)
        XCTAssertEqual(try headings(result.html), ["Part 1", "Part 2", "Part 3"])
    }

    // spectra-scenario: file-translation / A document is translated / a long page and an empty one
    func testALongPageKeepsItsNumberAndAnEmptyOneIsNotSent() async throws {
        let model = FakeModel()
        let long = String(repeating: "word ", count: 700)  // 3500 characters
        let result = try await translate("first\u{0C} \n\u{0C}\(long)\u{0C}", with: model)
        let html = try XCTUnwrap(result.html)
        for heading in ["Page 1", "Page 2", "Page 3", "Page 3 (2)"] {
            XCTAssertTrue(html.contains("<h2>\(heading)</h2>"), heading)
        }
        XCTAssertFalse(html.contains("<h2>Page 4"))
        let pages = html.components(separatedBy: "<h2>").dropFirst()
        XCTAssertEqual(pages.map { $0.contains("No text here.") }, [false, true, false, false])
        let count = await model.requests.count
        XCTAssertEqual(count, 3)
    }

    // spectra-scenario: file-translation / The parameters are not usable / too many parts
    func testTooManyPartsAreRefused() async throws {
        let model = FakeModel()
        let result = try await translate(String(repeating: "a\u{0C}", count: 2001), with: model)
        XCTAssertTrue(result.failed && result.reply.contains("more than 2000 parts are too many"), result.reply)
        let count = await model.requests.count
        XCTAssertEqual(count, 0)
    }

    // spectra-scenario: file-translation / A document is translated / where a text is cut
    func testATextIsCutAtTheBestPlace() {
        for (text, first) in [
            ("aaaa bbbb\n\ncccc dddd", "aaaa bbbb\n\n"), ("aaaa bbbb\ncccc dddd", "aaaa bbbb\n"),
            ("你真的這樣想？我不這樣想", "你真的這樣想？"), ("So? Yes! And more words", "So? Yes! "),
            ("Is it? Yes it is not", "Is it? "), ("Go on! Yes it is so", "Go on! "), ("So it. Yes it is so", "So it. "),
            ("aaaa bbbb cccc dddd", "aaaa bbbb "), ("aaaabbbbccccdddd", "aaaabbbbcccc"),
            ("a\n\nbbbbbbb cccccccc", "a\n\nbbbbbbb "),
        ] {
            XCTAssertEqual(Translation.divide(text, limit: text.contains("你") ? 9 : 12).first, first, text)
        }
    }

    /// Random texts: the pieces together are the text, and no piece is over the limit.
    func testDividingLosesNothing() {
        var random = SeededGenerator(state: 48)
        let alphabet: [Character] = ["a", "é", "字", "。", ".", " ", " ", "\n", "\n", "👩‍👩‍👧", "7"]
        for round in 0..<500 {
            let text = String((0..<Int.random(in: 1...400, using: &random)).map { _ in alphabet.randomElement(using: &random)! })
            let limit = Int.random(in: 4...90, using: &random)
            let pieces = Translation.divide(text, limit: limit)
            XCTAssertTrue(pieces.allSatisfy { $0.count <= limit }, "round \(round), seed 48: over \(limit)")
            let joined = pieces.joined()
            XCTAssertTrue(
                text.hasPrefix(joined) && Translation.isBlank(String(text.dropFirst(joined.count))),
                "round \(round), seed 48: \(text.debugDescription)")
        }
    }

    // spectra-scenario: file-translation / A part fails / some pages fail
    // spectra-scenario: file-translation / A document is translated or not / a document with secrets
    func testAFailedPageIsMarkedAndDoesNotStopTheRest() async throws {
        let model = FakeModel { prompt in
            if prompt.contains("bad") { return .fails(.httpError(status: 400, message: "SECRET quote")) }
            return prompt.contains("long") ? .cutOff : .normal
        }
        let result = try await translate("bad one SECRET\u{0C}good\u{0C}long\u{0C}bad two\u{0C}end SECRET", with: model)
        let reply = try fields(result.reply)
        XCTAssertEqual(reply["failed"] as? [String], ["1", "4"])
        XCTAssertEqual(reply["cut_off"] as? [String], ["3"])
        let html = try XCTUnwrap(result.html)
        let pages = html.components(separatedBy: "<h2>").dropFirst()
        XCTAssertEqual(
            pages.map { $0.contains("Not translated: oMLX returned HTTP 400") }, [true, false, false, true, false])
        XCTAssertEqual(pages.map { $0.contains("Cut off: the end is missing.") }, [false, false, true, false, false])
        XCTAssertTrue(html.contains("T:good") && html.contains("T:end SECRET"))
        XCTAssertFalse(result.reply.contains("SECRET"))
    }

    // spectra-scenario: file-translation / A part fails / every page fails
    func testWhenEveryPageFailsThereIsNoFile() async throws {
        let model = FakeModel { _ in .fails(.httpError(status: 400, message: "SECRET quote")) }
        let result = try await translate("a\u{0C}b", with: model)
        XCTAssertTrue(result.failed && result.reply.contains("HTTP 400"), result.reply)
        XCTAssertFalse(result.reply.contains("SECRET"), result.reply)
        XCTAssertNil(result.html)
    }

    // spectra-scenario: file-translation / A part fails / a model that cannot be used
    func testAModelThatCannotBeUsedEndsTheCallAtOnce() async throws {
        for status in [404, 409, 503, 507] {
            let model = FakeModel { _ in .fails(.httpError(status: status, message: "SECRET")) }
            let result = try await translate("a\u{0C}b\u{0C}c", with: model)
            XCTAssertTrue(result.failed && result.reply.contains("HTTP \(status)"), result.reply)
            let count = await model.requests.count
            XCTAssertEqual(count, 1, "\(status)")
        }
    }

    // spectra-scenario: file-translation / A part fails / the server disappears
    func testWhenTheServerDisappearsTheRestIsNotSent() async throws {
        let model = FakeModel {
            ["good": .normal, "late": .slow][$0] ?? .fails(.serverUnreachable(baseURL: "http://127.0.0.1:1"))
        }
        let text = (["good", "late"] + (3...40).map(String.init)).joined(separator: "\u{0C}")
        let result = try await translate(text, with: model)
        XCTAssertFalse(result.failed, result.reply)
        XCTAssertEqual(try fields(result.reply)["failed"] as? [String], (3...40).map(String.init))
        let html = try XCTUnwrap(result.html)
        XCTAssertTrue(html.contains("T:good") && html.contains("T:late") && html.contains("Not translated: Not sent"))
        let count = await model.requests.count
        XCTAssertLessThan(count, 16)
    }

    // spectra-scenario: file-translation / A part fails / a model that refuses every text
    func testAModelThatRefusesEveryTextEndsTheCallAfterThree() async throws {
        let model = FakeModel { _ in .fails(.httpError(status: 400, message: "not a chat model")) }
        let result = try await translate((1...30).map(String.init).joined(separator: "\u{0C}"), with: model)
        XCTAssertTrue(result.failed && result.reply.contains("HTTP 400"), result.reply)
        let count = await model.requests.count
        XCTAssertEqual(count, 3)
    }

    // spectra-scenario: file-translation / A translation takes long / the client gets it
    func testTheClientGetsProgressWhenItAsksForIt() async throws {
        let (clientSide, serverSide) = await InMemoryTransport.createConnectedPair()
        let model = FakeModel()
        let server = await OmlxConnectorServer(client: model, translationClient: model)
        try await server.start(on: serverSide)
        actor Log {
            private(set) var steps: [ProgressNotification.Parameters] = []
            func add(_ step: ProgressNotification.Parameters) { steps.append(step) }
        }
        let log = Log()
        let client = Client(name: "test", version: "1")
        await client.onNotification(ProgressNotification.self) { await log.add($0.params) }
        try await client.connect(transport: clientSide)
        try "a\u{0C}b\u{0C}c".write(toFile: path("in.txt"), atomically: true, encoding: .utf8)
        for (output, meta) in [("1.html", nil), ("2.html", Metadata(progressToken: .string("t")))] {
            let result: (content: [Tool.Content], isError: Bool?) = try await client.callTool(
                name: "local_translate",
                arguments: [
                    "input_path": .string(path("in.txt")), "output_path": .string(path(output)), "language": "x",
                ], meta: meta)
            XCTAssertNotEqual(result.isError, true)
        }
        for _ in 0..<100 where await log.steps.count < 3 { try await Task.sleep(nanoseconds: 10_000_000) }
        let steps = await log.steps
        XCTAssertEqual(steps, [1.0, 2, 3].map { ProgressNotification.Parameters(progressToken: .string("t"), progress: $0, total: 3) })
        await client.disconnect()
    }

    // spectra-scenario: file-translation / A part fails / a bad start
    func testATimeoutAfterARefusalIsNotTheEnd() async throws {
        let model = FakeModel {
            ["1": .fails(.httpError(status: 400, message: "")), "2": .fails(.timedOut(baseURL: "http://127.0.0.1:1", seconds: 1))][$0] ?? .normal
        }
        let result = try await translate((1...9).map(String.init).joined(separator: "\u{0C}"), with: model)
        XCTAssertEqual(try fields(result.reply)["failed"] as? [String], ["1", "2"])
        for page in 3...9 { XCTAssertTrue(result.html?.contains(">T:\(page)<") == true, "\(page)") }
    }

    // spectra-scenario: file-translation / The document contains HTML / a password in the address
    func testAPasswordInTheAddressIsNotShown() async throws {
        let client = OmlxClient(baseURL: URL(string: "http://user:secret@127.0.0.1:1/v1")!, timeout: 5, authToken: nil)
        do {
            _ = try await client.complete(
                prompt: "x", system: nil, model: "m", maxTokens: 1, temperature: 0, thinking: false)
            XCTFail("there is no server at this address")
        } catch {
            let text = describeForDisplay(error)
            XCTAssertTrue(text.contains("http://127.0.0.1:1") && !text.contains("secret"), text)
        }
    }

    // spectra-scenario: file-translation / A translation takes long / progress
    func testProgressIsReportedAfterEveryPart() async throws {
        actor Log {
            private(set) var steps: [[Int]] = []
            func add(_ done: Int, _ all: Int) { steps.append([done, all]) }
        }
        let log = Log()
        _ = try await Translation.run(
            Translation.parts(of: "a\u{0C} \u{0C}b\u{0C}c\u{0C}d").parts, language: "x", model: nil, client: FakeModel(),
            progress: { await log.add($0, $1) })
        let steps = await log.steps
        XCTAssertEqual(steps, [[1, 4], [2, 4], [3, 4], [4, 4]])
    }

    // spectra-scenario: file-translation / A part fails / an answer without text
    func testAnAnswerOfWhiteSpaceIsMarkedAsFailed() async throws {
        let result = try await translate("a\u{0C}b", with: FakeModel { $0 == "b" ? .answers(" \n") : .normal })
        XCTAssertEqual(try fields(result.reply)["failed"] as? [String], ["2"])
    }

    // spectra-scenario: file-translation / A part fails / a refusal after an outage
    func testARefusalShowsThatTheServerIsBack() async throws {
        let model = FakeModel { page in
            if page == "2" { return .refusesLate }
            return (3...8).contains(Int(page)!) ? .fails(.serverUnreachable(baseURL: "http://127.0.0.1:1")) : .normal
        }
        let result = try await translate((1...20).map(String.init).joined(separator: "\u{0C}"), with: model)
        XCTAssertEqual(try fields(result.reply)["failed"] as? [String], (2...8).map(String.init))
        for page in 9...20 { XCTAssertTrue(result.html?.contains(">T:\(page)<") == true, "\(page)") }
    }

    // spectra-scenario: file-translation / A document is translated / line breaks of the original
    func testTheOriginalKeepsItsLineBreaks() async throws {
        let result = try await translate("First\u{0C}\n\nSecond\n", with: FakeModel())
        XCTAssertTrue(try XCTUnwrap(result.html).contains("<div class=\"text\">\n\nSecond\n</div>"))
    }

    // spectra-scenario: file-translation / A part fails / a short outage
    func testAfterAShortOutageTheRestIsSent() async throws {
        let model = FakeModel { page in
            if page == "2" { return .slow }
            return (3...8).contains(Int(page)!) ? .fails(.serverUnreachable(baseURL: "http://127.0.0.1:1")) : .normal
        }
        let result = try await translate((1...40).map(String.init).joined(separator: "\u{0C}"), with: model)
        XCTAssertEqual(try fields(result.reply)["failed"] as? [String], (3...8).map(String.init))
        for page in 9...40 { XCTAssertTrue(result.html?.contains(">T:\(page)<") == true, "\(page)") }
        let most = await model.mostAtOnceAfterSlow
        XCTAssertEqual(most, 4)
    }

    // spectra-scenario: file-translation / A part fails / the server cannot be used
    func testAServerThatCannotBeUsedEndsTheCallAtOnce() async throws {
        let model = FakeModel { _ in .fails(.apiKeyRequired(baseURL: "http://127.0.0.1:1")) }
        let result = try await translate("a\u{0C}b\u{0C}c", with: model)
        XCTAssertTrue(result.failed && result.reply.contains("OMLX_TOKEN"), result.reply)
        let count = await model.requests.count
        XCTAssertEqual(count, 1)
    }

    // spectra-scenario: file-translation / The caller cancels / after the first page
    func testACancelledCallStopsAndWritesNothing() async throws {
        let model = FakeModel()
        let call = Task { try await translate((1...40).map(String.init).joined(separator: "\u{0C}"), with: model) }
        while await model.requests.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        call.cancel()
        let result = try await call.value
        XCTAssertTrue(result.failed, result.reply)
        XCTAssertNil(result.html)
        let count = await model.requests.count
        XCTAssertLessThan(count, 10)
    }

    // spectra-scenario: file-translation / An agent reads the tool list / the description
    func testTheDescriptionSaysToReadNeitherFile() throws {
        let tool = try XCTUnwrap(OmlxConnectorServer.defineTools().first { $0.name == "local_translate" })
        let description = try XCTUnwrap(tool.description)
        for text in ["read neither file", "has already been sent", "takes file paths only"] {
            XCTAssertTrue(description.contains(text), text)
        }
        XCTAssertEqual(tool.annotations.readOnlyHint, false)
        XCTAssertEqual(tool.annotations.destructiveHint, false)
    }

    // spectra-scenario: file-translation / A translation is started / the time limit
    func testATranslationGetsMoreTime() {
        for (value, seconds) in [(nil, 600.0), ("30", 600), ("900", 900)] {
            let clients = OmlxClient.pair(
                baseURL: URL(string: "http://127.0.0.1:1")!, authToken: nil,
                environment: value.map { ["OMLX_TIMEOUT": $0] } ?? [:])
            XCTAssertEqual(clients.translation.session.configuration.timeoutIntervalForRequest, seconds)
            XCTAssertEqual(clients.translation.session.configuration.timeoutIntervalForResource, seconds)
        }
    }

    // spectra-scenario: file-translation / A number is missing / numbers that changed
    func testNumbersThatAreNotInTheTranslationAreNamed() async throws {
        let rows: [(String, String, [String])] = [
            ("p = 0.05, N = 1,234.", "p = 0.05，N = 1,234。", []),
            ("p = 0.05, N = 1,234.", "p = 0.5，N = 1234。", ["0.05", "1,234"]),
            ("p < .001 in 2 of 2", "p < .001，2 之中", ["2"]),
            ("Fig. 3. See 4.", "圖 3。見 4。", []),
            ("r = -0.45", "r = 0.45", ["-0.45"]), ("r = -0.45, 10^-5", "r = −0.45，10^–5", []), ("-0.45", "－0.45", []),
            ("Fig.3 and p.12, shown.5 (al.2019)", "圖3、第12頁、5（2019）", []),
            ("The r was -0.45, p = .05", "相關為-0.45，p值為.05", []), 
            ("介白素-6 於 2019年-2020年", "interleukin-6 in 2019-2020", []),
            ("interleukin-6, 2019 to 2020", "介白素-6，2019年-2020年", []),
            ("5%-10%, 20°-30°", "5% 至 10%，20 到 30 度", []),
            ("model 2: -0.45", "模型二-0.45", ["2"]),
            ("model 2: -0.45", "模型二 0.45", ["2", "-0.45"]),
            ("-3 and 3", "為-3 與 3", []),
            ("為-3 與 -3", "-3", ["-3"]),
            ("95% CI [-0.45, 0.12] (-0.3)", "95% CI [0.45, 0.12] (0.3)", ["-0.45", "-0.3"]),
            ("ＣＯＶＩＤ-19, số-5, （2019）-7", "19, 5, 2019, 7", []),
            ("［2019］-7 〈2019〉-7", "2019 to 7, 2019 to 7", []), ("N = １２", "N = 12", []), ("１\u{20DD} １\u{FE0F}", "1\u{20DD} 1\u{FE0F}", []),
            ("N = １２", "N = 13", ["12"]), ("９\u{20DD} 9\u{20DD}", "8", ["9"]), ("１ １\u{20DD}", "1 1\u{20DD}", []),
            ("change...−5", "change 5", ["-5"]), ("value.-5", "value 5", []), ("\u{1100}−5", "5", ["-5"]),
            ("為−0.45", "0.45", ["-0.45"]), ("-0.45", "為−0.45", []),
            ("10-12 and COVID-19", "10–12 與 COVID-19", []), ("p < .05", "p < 0.05", [".05"]),
        ]
        for (original, translation, missing) in rows {
            XCTAssertEqual(Translation.missingNumbers(from: original, in: translation), missing, original)
        }
        let result = try await translate("N = 12\u{0C}N = 34", with: FakeModel { $0.contains("34") ? .answers("N = 43") : .normal })
        XCTAssertEqual(try fields(result.reply)["check_numbers"] as? [String], ["2"])
        // By field: the path of the test folder is random and can have a 34 in it.
        XCTAssertEqual(try fields(result.reply)["input_characters"] as? Int, 13)
        let sections = try XCTUnwrap(result.html).components(separatedBy: "<h2>").dropFirst()
        XCTAssertEqual(sections.map { $0.contains("they are not in the translation: 34<") }, [false, true])
    }

    // spectra-scenario: file-translation / The document contains HTML / markup in names and errors
    func testMarkupFromEverywhereElseIsShownAsText() {
        let raw = "<i>x</i>"
        let html = Translation.page(
            title: raw, language: raw, model: raw, parts: [.init(label: raw, text: raw), .init(label: "2", text: "t")],
            outcomes: [.failed(raw), .translated(raw, cutOff: true, missingNumbers: [raw])], hasPages: true)
        XCTAssertFalse(html.contains("<i>"))
        XCTAssertTrue(html.contains("<html translate=\"no\">") && html.contains("content=\"notranslate\""))
        XCTAssertEqual(html.components(separatedBy: "&lt;i&gt;x&lt;/i&gt;").count, 1 + 9)
    }

    // spectra-scenario: file-translation / The document contains HTML / markup in the text
    func testMarkupFromTheDocumentAndTheModelIsShownAsText() async throws {
        let attack = "<script>alert(1)</script><img src=x onerror=\"alert('2')\">&amp;"
        let result = try await translate(attack, with: FakeModel(), extra: ["language": .string("<b>x</b>")])
        let html = try XCTUnwrap(result.html)
        for raw in ["<script", "<img", "<b>"] { XCTAssertFalse(html.contains(raw), raw) }
        XCTAssertEqual(
            html.components(separatedBy: "&lt;script&gt;alert(1)&lt;/script&gt;&lt;img src=x onerror=&quot;alert(&#39;2&#39;)&quot;&gt;&amp;amp;").count, 3)
        XCTAssertTrue(html.contains("default-src 'none'"))
    }

    // spectra-scenario: file-translation / The parameters are not usable / refused calls
    func testCallsThatCannotWorkAreRefused() async throws {
        let rows: [([String: Value], String)] = [
            (["language": .string(" ")], "language is required"),
            (["language": .string(String(repeating: "x", count: 61))], "must be the name of a language"),
            (["language": .string("English\nand more")], "must be the name of a language"),
            (["language": .string("English\u{E0041}\u{E0042}")], "must be the name of a language"),
            (["language": .string("English\u{E0100}")], "must be the name of a language"),
            (["model": 123], "model must be a string"),
            (["language": .string("\u{3164}")], "must be the name of a language"),
            (["language": .string("English\u{2800}")], "must be the name of a language"),
            (["output_path": .string(path("out.md"))], "must end with .html"),
            (["output_path": .null], "output_path is required"),
            (["output_path": .string(path("in.txt"))], "already exists"),
        ]
        for (extra, message) in rows {
            let model = FakeModel()
            let result = try await translate("text", with: model, extra: extra)
            XCTAssertTrue(result.failed && result.reply.contains(message), "\(message): \(result.reply)")
            let count = await model.requests.count
            XCTAssertEqual(count, 0, message)
        }
    }
}

/// SplitMix64, so that a failure can be repeated.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension OmlxConnectorServer {
    /// For tests in which it does not matter that translations get their own client.
    convenience init(client: any OmlxClienting) async {
        await self.init(client: client, translationClient: client)
    }
}
