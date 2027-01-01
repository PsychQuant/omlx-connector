import Foundation
import OmlxConnectorCore
import MCP

/// Shared preamble. Local models are chattier than frontier models about what they
/// are doing, and a leading "Sure, here is the summary:" ruins the output for a
/// caller that will paste the result straight into a document.
private let outputOnlyRule =
    "Output only the requested result. No preamble, no explanation of what you did, "
    + "no meta-commentary, no markdown fences unless the result is itself code."

/// What the two forms of a call protect (#47). The caller is a cloud model, so a text in
/// a parameter has already left this machine.
private let confidentialityNote = """
    For text that must not reach a cloud model, give input_path and output_path instead of \
    the text, and read neither file: text that you pass or read has already been sent to the \
    model that you run on. The reply then holds no content, and the user opens the result.
    """

/// The text a tool works on, and the two paths when it came from a file.
private struct Source {
    struct Files {
        let input: String
        let output: String
    }

    let text: String
    let files: Files?
}

final class OmlxConnectorServer {
    private let server: Server
    private let transport: StdioTransport
    private let client: any OmlxClienting
    private let translationClient: any OmlxClienting
    private let tools: [Tool]

    /// `translationClient` talks to the same server and waits longer. It has no default, so
    /// that nobody loses the longer limit without noticing.
    init(client: any OmlxClienting, translationClient: any OmlxClienting) async {
        self.client = client
        self.translationClient = translationClient
        self.tools = Self.defineTools()

        server = Server(
            name: MCPIdentity.mcpServerName,
            version: AppVersion.current,
            capabilities: .init(tools: .init())
        )
        transport = StdioTransport()

        await registerHandlers()
    }

    func run() async throws {
        try await start(on: transport)
        await server.waitUntilCompleted()
    }

    func start(on transport: any Transport) async throws {
        try await server.start(transport: transport)
    }

    // MARK: - Tool definitions

    static func defineTools() -> [Tool] {
        // openWorldHint is true throughout: every call reaches a separate process.
        let readOnlyLocal = Tool.Annotations(readOnlyHint: true, openWorldHint: true)
        // With `output_path` these create a file. They never replace one.
        let mayCreateFile = Tool.Annotations(
            readOnlyHint: false, destructiveHint: false, openWorldHint: true)
        let inputPath: Value = .object([
            "type": .string("string"),
            "description": .string(
                "Path of a UTF-8 text file to work on, instead of passing the text. Absolute, or "
                    + "starting with ~/. Needs output_path.")
        ])
        let outputPath: Value = .object([
            "type": .string("string"),
            "description": .string(
                "Path of a new file for the result. It must not exist yet. Only with input_path.")
        ])

        return [
            Tool(
                name: "local_summarize",
                description: """
                    Summarize text with a local model. \(confidentialityNote) \
                    Slower than summarizing directly (seconds, and up to a minute if the model \
                    has to load), so prefer it for content that requires it rather than for speed.
                    """,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "text": .object([
                            "type": .string("string"),
                            "description": .string("The text to summarize. Not together with input_path.")
                        ]),
                        "input_path": inputPath,
                        "output_path": outputPath,
                        "max_sentences": .object([
                            "type": .string("integer"),
                            "description": .string("Target length in sentences. Default 3.")
                        ]),
                        "focus": .object([
                            "type": .string("string"),
                            "description": .string(
                                "Optional aspect to emphasize, e.g. 'decisions made' or 'open questions'.")
                        ]),
                        "language": .object([
                            "type": .string("string"),
                            "description": .string(
                                "Output language, e.g. '繁體中文' or 'English'. Defaults to the language of the input.")
                        ]),
                        "model": .object([
                            "type": .string("string"),
                            "description": .string("Override the model id. Use local_models to see options.")
                        ])
                    ]),
                    "required": .array([])
                ]),
                annotations: mayCreateFile
            ),

            Tool(
                name: "local_rewrite",
                description: """
                    Rewrite text according to an instruction, with a local model. Suited to cleaning up ASR transcripts, fixing recognition errors, \
                    adjusting tone, or reformatting. \(confidentialityNote) Give the instruction \
                    in the same spirit you would give a human editor.
                    """,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "text": .object([
                            "type": .string("string"),
                            "description": .string("The text to rewrite. Not together with input_path.")
                        ]),
                        "input_path": inputPath,
                        "output_path": outputPath,
                        "instruction": .object([
                            "type": .string("string"),
                            "description": .string(
                                "What to do, e.g. 'fix speech-recognition errors, keep wording otherwise intact'.")
                        ]),
                        "language": .object([
                            "type": .string("string"),
                            "description": .string("Output language. Defaults to the language of the input.")
                        ]),
                        "model": .object([
                            "type": .string("string"),
                            "description": .string("Override the model id.")
                        ])
                    ]),
                    "required": .array([.string("instruction")])
                ]),
                annotations: mayCreateFile
            ),

            Tool(
                name: "local_classify",
                description: """
                    Assign text to one of a set of categories, with a local model: routing messages, tagging transcript segments, sorting records. \
                    \(confidentialityNote) With a file, the output file holds the category as JSON, and the \
                    reply does not name it.
                    """,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "text": .object([
                            "type": .string("string"),
                            "description": .string("The text to classify. Not together with input_path.")
                        ]),
                        "input_path": inputPath,
                        "output_path": outputPath,
                        "categories": .object([
                            "type": .string("array"),
                            "items": .object(["type": .string("string")]),
                            "description": .string("Candidate categories. At least two.")
                        ]),
                        "model": .object([
                            "type": .string("string"),
                            "description": .string("Override the model id.")
                        ])
                    ]),
                    "required": .array([.string("categories")])
                ]),
                annotations: mayCreateFile
            ),

            Tool(
                name: "local_complete",
                description: """
                    Send an arbitrary prompt to a local model. With \
                    input_path, the text of that file follows the prompt, and the answer goes to \
                    output_path. \(confidentialityNote) The escape \
                    hatch for local work that the task-specific tools do not cover; prefer \
                    local_summarize / local_rewrite / local_classify when they fit, since they \
                    carry better defaults. Reasoning is off by default because it costs several \
                    times the latency; enable it for problems that genuinely need working-out.
                    """,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "prompt": .object([
                            "type": .string("string"),
                            "description": .string(
                                "The user message. With input_path: what to do with the text of the file.")
                        ]),
                        "input_path": inputPath,
                        "output_path": outputPath,
                        "system": .object([
                            "type": .string("string"),
                            "description": .string("Optional system message.")
                        ]),
                        "thinking": .object([
                            "type": .string("boolean"),
                            "description": .string(
                                "Let the model reason before answering. Roughly 3-4x slower. Default false.")
                        ]),
                        "max_tokens": .object([
                            "type": .string("integer"),
                            "description": .string(
                                "Output cap. Default 1024. With thinking on, allow well above the expected answer length or the answer gets truncated by the reasoning.")
                        ]),
                        "temperature": .object([
                            "type": .string("number"),
                            "description": .string("Sampling temperature.")
                        ]),
                        "model": .object([
                            "type": .string("string"),
                            "description": .string("Override the model id.")
                        ])
                    ]),
                    "required": .array([.string("prompt")])
                ]),
                annotations: mayCreateFile
            ),

            Tool(
                name: "local_translate",
                description: """
                    Translate a text file with a model on the oMLX server of the user, and write an HTML \
                    file with the original and the translation side by side. Works page by page, \
                    so it suits long documents, and takes minutes for one. It takes file paths only. \
                    For a confidential document, read neither file: text that you read has \
                    already been sent to the model that you run on. The reply holds no content. It \
                    names the pages or parts that failed, were cut off, or have numbers to check. The user \
                    opens the result. The text of a PDF has to be extracted to a file first; \
                    pdftotext keeps the pages.
                    """,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([
                        "input_path": .object([
                            "type": .string("string"),
                            "description": .string(
                                "Path of a UTF-8 text or Markdown file. Absolute, or starting with ~/.")
                        ]),
                        "output_path": .object([
                            "type": .string("string"),
                            "description": .string(
                                "Path of a new file that ends with .html. It must not exist yet.")
                        ]),
                        "language": .object([
                            "type": .string("string"),
                            "description": .string("Language to translate into, e.g. '繁體中文' or 'English'.")
                        ]),
                        "model": .object([
                            "type": .array([.string("string"), .string("null")]),
                            "description": .string(
                                "Override the model id. A general model, not one for OCR or speech.")
                        ])
                    ]),
                    "required": .array([.string("input_path"), .string("output_path"), .string("language")])
                ]),
                annotations: mayCreateFile
            ),

            Tool(
                name: "local_models",
                description: """
                    List the models available on the user's oMLX server, with each one's context \
                    window and whether it is currently loaded in memory. An already-loaded model \
                    answers immediately; a cold one costs a load first.
                    """,
                inputSchema: .object([
                    "type": .string("object"),
                    "properties": .object([:])
                ]),
                annotations: readOnlyLocal
            )
        ]
    }

    // MARK: - Handlers

    private func registerHandlers() async {
        await server.withMethodHandler(ListTools.self) { [tools] _ in
            ListTools.Result(tools: tools)
        }

        await server.withMethodHandler(CallTool.self) { [weak self] params in
            guard let self else {
                return CallTool.Result(
                    content: [.text(text: "Server unavailable", annotations: nil, _meta: nil)],
                    isError: true)
            }
            // Claude Code gives up on a call after 30 minutes without an answer or progress.
            // Numbers only: this goes to the caller, too.
            let token = params._meta?.progressToken
            let progress: @Sendable (Int, Int) async -> Void = { [server = self.server] done, all in
                guard let token else { return }
                try? await server.notify(
                    ProgressNotification.message(
                        .init(progressToken: token, progress: Double(done), total: Double(all))))
            }
            do {
                let result = try await self.executeToolCall(
                    name: params.name, arguments: params.arguments ?? [:], progress: progress)
                return CallTool.Result(
                    content: [.text(text: result, annotations: nil, _meta: nil)])
            } catch {
                return CallTool.Result(
                    content: [
                        .text(
                            text: "Error: \(describeForDisplay(error))", annotations: nil,
                            _meta: nil)
                    ],
                    isError: true)
            }
        }
    }

    /// Internal, not private: tests assert that every declared tool name dispatches.
    /// `progress` is called with the finished and all steps of a call that takes long.
    func executeToolCall(
        name: String, arguments: [String: Value], progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> String {
        switch name {
        case "local_summarize": return try await handleSummarize(arguments)
        case "local_rewrite": return try await handleRewrite(arguments)
        case "local_classify": return try await handleClassify(arguments)
        case "local_complete": return try await handleComplete(arguments)
        case "local_translate": return try await handleTranslate(arguments, progress: progress)
        case "local_models": return try await handleModels(arguments)
        default: throw ToolError.unknownTool(name)
        }
    }

    /// The value of a parameter that has to be a non-empty string when it is there at all.
    /// A path of the wrong type must not be ignored: the call would then do something else
    /// than it says.
    private func path(_ name: String, in args: [String: Value]) throws -> String? {
        guard let value = args[name], !value.isNull else { return nil }
        guard let raw = value.stringValue, !raw.isEmpty else {
            throw ToolError.invalidParameter("\(name) must be a non-empty string")
        }
        return try TextFile.path(raw, parameter: name)
    }

    /// The two paths, checked, or `nil` when the call uses none.
    private func files(in args: [String: Value]) throws -> Source.Files? {
        let input = try path("input_path", in: args)
        let output = try path("output_path", in: args)
        switch (input, output) {
        case (nil, nil): return nil
        case (nil, _?): throw ToolError.invalidParameter("output_path goes only with input_path")
        case (_?, nil):
            throw ToolError.invalidParameter(
                "output_path is required with input_path: the result goes there and not into the reply")
        case (let input?, let output?):
            try TextFile.checkOutput(output)
            return .init(input: input, output: output)
        }
    }

    /// The text of a tool that takes either `text` or `input_path`.
    private func source(in args: [String: Value]) throws -> Source {
        let text = args["text"]?.stringValue ?? ""
        let hasText = args["text"].map { !$0.isNull && $0.stringValue != "" } ?? false
        guard let files = try files(in: args) else {
            guard !text.isEmpty else { throw ToolError.invalidParameter("text or input_path is required") }
            return Source(text: text, files: nil)
        }
        guard !hasText else {
            throw ToolError.invalidParameter("give either text or input_path, not both")
        }
        return Source(text: try TextFile.read(files.input), files: files)
    }

    /// Asks the model. When the text came from a file, no word of the answer of the server
    /// goes into an error: it can quote the request.
    private func complete(
        _ source: Source, prompt: String, system: String?, model: String?, maxTokens: Int,
        temperature: Double?, thinking: Bool = false
    ) async throws -> CompletionResult {
        do {
            return try await client.complete(
                prompt: prompt, system: system, model: model, maxTokens: maxTokens,
                temperature: temperature, thinking: thinking)
        } catch where source.files != nil {
            throw withoutServerText(error)
        }
    }

    /// Writes `result` to the output file, and returns a reply that says nothing about the
    /// content. That includes its size: the caller wrote the question, so the size of "yes"
    /// or "no" is the answer.
    private func finish(
        _ result: CompletionResult, output: String, task: String, source: Source,
        files: Source.Files, extra: [String: Any] = [:]
    ) throws -> String {
        try TextFile.write(output.hasSuffix("\n") ? output : output + "\n", to: files.output)
        var payload: [String: Any] = extra
        payload["task"] = task
        payload["input_path"] = files.input
        payload["output_path"] = files.output
        payload["input_characters"] = source.text.count
        let cutOff = result.finishReason == "length"
        payload["cut_off"] = cutOff
        payload["model"] = result.model
        payload["elapsed_seconds"] = result.elapsedSeconds ?? NSNull()
        payload["note"] = "If the content is confidential, read neither file. Tell the user where the result is."
            + (cutOff ? " Say that the end is missing." : "")
        return try formatJSON(payload)
    }

    private func handleSummarize(_ args: [String: Value]) async throws -> String {
        let source = try source(in: args)
        let sentences = args["max_sentences"]?.intValue ?? 3
        guard sentences > 0 else {
            throw ToolError.invalidParameter("max_sentences must be positive")
        }

        var instruction = "Summarize the following text in at most \(sentences) sentence(s)."
        if let focus = args["focus"]?.stringValue, !focus.isEmpty {
            instruction += " Emphasize: \(focus)."
        }
        if let language = args["language"]?.stringValue, !language.isEmpty {
            instruction += " Write the summary in \(language)."
        } else {
            instruction += " Write the summary in the same language as the input."
        }

        let result = try await complete(
            source,
            prompt: "\(instruction)\n\n---\n\(source.text)",
            system: outputOnlyRule,
            model: args["model"]?.stringValue,
            maxTokens: max(256, sentences * 120),
            temperature: nil
        )
        if let files = source.files {
            return try finish(result, output: result.text, task: "summarize", source: source, files: files)
        }
        return try render(result, extra: ["task": "summarize"])
    }

    private func handleRewrite(_ args: [String: Value]) async throws -> String {
        guard let instruction = args["instruction"]?.stringValue, !instruction.isEmpty else {
            throw ToolError.invalidParameter("instruction is required")
        }
        let source = try source(in: args)

        var directive = "Rewrite the text below. Instruction: \(instruction)"
        if let language = args["language"]?.stringValue, !language.isEmpty {
            directive += "\nWrite the result in \(language)."
        }

        // A rewrite is at least as long as the input, so the cap is derived from it
        // rather than fixed. Roughly 4 characters per token, doubled for headroom.
        let budget = min(8192, max(512, source.text.count / 2))

        let result = try await complete(
            source,
            prompt: "\(directive)\n\n---\n\(source.text)",
            system: outputOnlyRule,
            model: args["model"]?.stringValue,
            maxTokens: budget,
            temperature: nil
        )
        if let files = source.files {
            return try finish(result, output: result.text, task: "rewrite", source: source, files: files)
        }
        return try render(result, extra: ["task": "rewrite"])
    }

    /// Which of the caller's categories a reply names. An exact match — after trimming the
    /// punctuation, quotes and brackets small models wrap a label in — wins; a prefixed form
    /// such as "Category: X." is NOT exact and resolves through the next clause. Otherwise the
    /// UNIQUE category the reply contains, where a contained label that is itself a substring
    /// of another contained label does not count ("bug" inside "bug report"); otherwise none.
    ///
    /// The previous rule was `categories.first { raw.contains($0) }`: the first offered label
    /// appearing anywhere in the reply, in list order. "This is not a bug — it is a feature
    /// request" resolved to `bug`, so the eval harness's accuracy signal scored a wrong answer
    /// as correct (issue #1, round-4 verify). A reply that names two options has not chosen
    /// one: that is `matched: false`, which is also the right outcome for an honest refusal
    /// that names the options it rejects. What this still cannot do is read a "not": "not X; Y"
    /// yields an unmatched row, which is the safe direction, but "not X" alone, or with a Y in
    /// another form such as a plural, yields X.
    static func matchCategory(_ raw: String, in categories: [String]) -> String? {
        let decoration = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: ".。!！?？,，、:：;；\"'“”‘’`*_~「」『』（）()〔〕[]【】《》〈〉{}"))
        let reply = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // The closest reading first, so that "bug!" is not taken for "bug" when both are offered.
        let readings: [(String) -> String] = [
            { $0 }, { $0.trimmingCharacters(in: decoration) }, { $0.trimmingCharacters(in: decoration).lowercased() },
        ]
        for reading in readings where !reading(reply).isEmpty {
            // Two labels that only this reading makes equal, such as "yes" and "yes!", are told
            // apart below.
            let fitting = categories.filter { reading($0) == reading(reply) }
            if let exact = fitting.first, Set(fitting).count == 1 { return exact }
        }

        // A label counts only as a whole word: "I cannot say" does not name the label "no". And
        // it counts only where it is not part of a longer label: "bug report" does not name "bug",
        // and "valid, not invalid" names both of its labels. In "feature requests" it is open
        // which of "feature" and "feature request" is meant, so both count and there is no answer.
        let found = categories.map { (label: $0, places: places(of: $0, in: raw)) }
        func isInside(_ inner: Range<String.Index>, _ outer: Range<String.Index>) -> Bool {
            inner != outer && outer.lowerBound <= inner.lowerBound && inner.upperBound <= outer.upperBound
        }
        let wholeWords = found.flatMap(\.places).filter(\.isWholeWord).map(\.range)
        let named = found.filter { candidate in
            candidate.places.contains { place in
                !wholeWords.contains { isInside(place.range, $0) }
                    && (place.isWholeWord || wholeWords.contains { isInside($0, place.range) })
            }
        }.map(\.label)
        if Set(named.map { $0.lowercased() }).count == 1 {
            return named.first { raw.contains($0) } ?? named[0]  // the same label in two spellings
        }
        return nil
    }

    private static func places(of label: String, in text: String) -> [(range: Range<String.Index>, isWholeWord: Bool)] {
        func joinsWords(_ character: Character?) -> Bool {
            guard let character, character.isLetter || character.isNumber else { return false }
            // Han, kana, Thai, Lao, Khmer and Burmese are written without spaces, and Korean
            // adds its endings to the word. There a label only has to occur, so a short label
            // can be found inside another word.
            return !character.unicodeScalars.contains {
                switch $0.value {
                case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1100...0x11FF, 0x1780...0x17FF, 0x3040...0x30FF,
                     0x3130...0x318F, 0x3400...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x3FFFF: return true
                default: return false
                }
            }
        }
        var places: [(range: Range<String.Index>, isWholeWord: Bool)] = []
        var start = text.startIndex
        while let found = text.range(of: label, options: .caseInsensitive, range: start..<text.endIndex) {
            let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : nil
            let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
            let isPartOfAWord = joinsWords(before) && joinsWords(label.first)
                || joinsWords(after) && joinsWords(label.last)
            places.append((range: found, isWholeWord: !isPartOfAWord))
            start = text.index(after: found.lowerBound)
        }
        return places
    }

    private func handleClassify(_ args: [String: Value]) async throws -> String {
        guard let rawCategories = args["categories"]?.arrayValue else {
            throw ToolError.invalidParameter("categories is required")
        }
        let categories = try rawCategories.enumerated().map { index, value -> String in
            guard let name = value.stringValue, !name.isEmpty else {
                throw ToolError.invalidParameter("categories[\(index)] must be a non-empty string")
            }
            return name
        }
        guard categories.count >= 2 else {
            throw ToolError.invalidParameter("categories needs at least two entries")
        }
        let source = try source(in: args)

        let list = categories.map { "- \($0)" }.joined(separator: "\n")
        let prompt = """
            Classify the text below into exactly one of these categories:
            \(list)

            Reply with the category name alone, copied exactly as written above.

            ---
            \(source.text)
            """

        let result = try await complete(
            source,
            prompt: prompt,
            system: outputOnlyRule,
            model: args["model"]?.stringValue,
            maxTokens: 64,
            temperature: 0
        )

        // Local models sometimes decorate the answer ("Category: X", quotes, a
        // trailing period). Match back onto the caller's list so the return value is
        // always one of the strings they supplied, and say so when it is not.
        let raw = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = Self.matchCategory(raw, in: categories)

        let categoryValue: Any = matched ?? NSNull()
        let answer = try formatJSON([
            "task": "classify",
            "category": categoryValue,
            "matched": matched != nil,
            "raw_response": raw,
            "model": result.model,
            "elapsed_seconds": result.elapsedSeconds ?? NSNull()
        ])
        if let files = source.files {
            return try finish(
                result, output: answer, task: "classify", source: source, files: files,
                extra: ["matched": matched != nil])
        }
        return answer
    }

    private func handleComplete(_ args: [String: Value]) async throws -> String {
        guard let prompt = args["prompt"]?.stringValue, !prompt.isEmpty else {
            throw ToolError.invalidParameter("prompt is required")
        }
        let thinking = args["thinking"]?.boolValue ?? false
        let maxTokens = args["max_tokens"]?.intValue ?? 1024
        guard maxTokens > 0 else {
            throw ToolError.invalidParameter("max_tokens must be positive")
        }
        let files = try files(in: args)
        let source = Source(text: try files.map { try TextFile.read($0.input) } ?? prompt, files: files)

        let result = try await complete(
            source,
            prompt: files == nil ? prompt : "\(prompt)\n\n---\n\(source.text)",
            system: args["system"]?.stringValue,
            model: args["model"]?.stringValue,
            maxTokens: maxTokens,
            temperature: args["temperature"]?.doubleValue,
            thinking: thinking
        )
        if let files {
            return try finish(result, output: result.text, task: "complete", source: source, files: files)
        }
        return try render(result, extra: ["task": "complete"])
    }

    /// Line breaks and characters that a person who approves the call does not see.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        // The second one is an empty Braille pattern.
        if scalar.properties.isDefaultIgnorableCodePoint || scalar == "\u{2800}" { return true }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned: return true
        default: return false
        }
    }

    private func handleTranslate(
        _ args: [String: Value], progress: @escaping @Sendable (Int, Int) async -> Void
    ) async throws -> String {
        guard let language = args["language"]?.stringValue, !Translation.isBlank(language) else {
            throw ToolError.invalidParameter("language is required")
        }
        // Scalars, not characters: invisible ones hide inside a character.
        guard language.unicodeScalars.count <= Translation.maxLanguageCharacters,
            !language.unicodeScalars.contains(where: Self.isInvisible)
        else {
            throw ToolError.invalidParameter("language must be the name of a language")
        }
        guard let files = try files(in: args) else {
            throw ToolError.invalidParameter("input_path and output_path are required")
        }
        guard files.output.lowercased().hasSuffix(".html") else {
            throw ToolError.invalidParameter("output_path must end with .html")
        }
        // Not ignored: another model than the one that was asked for would get the text.
        if let value = args["model"], !value.isNull, value.stringValue == nil {
            throw ToolError.invalidParameter("model must be a string")
        }
        let text = try TextFile.read(files.input)
        let tooMany = ToolError.invalidParameter(
            "input_path: more than \(Translation.maxParts) parts are too many for one call. Divide the file.")
        // First the pages: 10 MB can hold 10 million empty ones.
        guard text.utf8.lazy.filter({ $0 == 0x0C }).count <= Translation.maxParts else { throw tooMany }
        let (parts, pages) = Translation.parts(of: text)
        guard parts.count <= Translation.maxParts else { throw tooMany }
        let start = Date()
        let outcomes: [Translation.Outcome]
        let model: String
        do {
            (outcomes, model) = try await Translation.run(
                parts, language: language, model: args["model"]?.stringValue, client: translationClient,
                progress: progress)
        } catch {
            throw withoutServerText(error)
        }
        let page = Translation.page(
            title: (files.input as NSString).lastPathComponent, language: language, model: model,
            parts: parts, outcomes: outcomes, hasPages: pages != nil)
        try TextFile.write(page, to: files.output)

        func labels(where matches: (Translation.Outcome) -> Bool) -> [String] {
            zip(parts, outcomes).filter { matches($0.1) }.map(\.0.label)
        }
        return try formatJSON([
            "task": "translate",
            "input_path": files.input,
            "output_path": files.output,
            "input_characters": text.count,
            "pages": pages.map { $0 as Any } ?? NSNull(),
            "parts": parts.count,
            "failed": labels { if case .failed = $0 { return true } else { return false } },
            "cut_off": labels { if case .translated(_, cutOff: true, _) = $0 { return true } else { return false } },
            "check_numbers": labels {
                if case .translated(_, _, let missing) = $0 { return !missing.isEmpty } else { return false }
            },
            "model": model,
            "elapsed_seconds": (Date().timeIntervalSince(start) * 10).rounded() / 10,
            "note": "If the content is confidential, read neither file. Tell the user where the result is, and which pages or parts failed, were cut off or have numbers to check."
        ])
    }

    private func handleModels(_ args: [String: Value]) async throws -> String {
        let models = try await client.listModels()
        let rows: [[String: Any]] = models.map { model in
            [
                "id": model.id,
                "context_window": model.contextWindow ?? NSNull(),
                "loaded": model.loaded,
                "type": model.type ?? NSNull()
            ]
        }
        return try formatJSON(["models": rows, "count": rows.count])
    }

    private func render(_ result: CompletionResult, extra: [String: Any]) throws -> String {
        var payload: [String: Any] = extra
        payload["text"] = result.text
        payload["model"] = result.model
        payload["elapsed_seconds"] = result.elapsedSeconds ?? NSNull()
        if let reasoning = result.reasoning, !reasoning.isEmpty {
            payload["reasoning"] = reasoning
        }
        // Surfaced so the caller can tell a real answer from one cut off mid-sentence.
        if let finish = result.finishReason, finish != "stop" {
            payload["finish_reason"] = finish
        }
        return try formatJSON(payload)
    }
}
