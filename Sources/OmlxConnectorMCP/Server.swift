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
    private let tools: [Tool]

    init(client: any OmlxClienting) async {
        self.client = client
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
        try await server.start(transport: transport)
        await server.waitUntilCompleted()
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
                            "description": .string(
                                "Candidate categories. At least two. In a language without spaces, "
                                    + "use words of two characters or more: one character is also "
                                    + "found inside other words.")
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
            do {
                let result = try await self.executeToolCall(
                    name: params.name, arguments: params.arguments ?? [:])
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
    func executeToolCall(name: String, arguments: [String: Value]) async throws -> String {
        switch name {
        case "local_summarize": return try await handleSummarize(arguments)
        case "local_rewrite": return try await handleRewrite(arguments)
        case "local_classify": return try await handleClassify(arguments)
        case "local_complete": return try await handleComplete(arguments)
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
    /// that names the options it rejects. A label that the reply denies is no answer either (see
    /// `isDenied`), so "not X, these are Ys" gives none, and not X.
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
        let mentions = found.flatMap { candidate in
            candidate.places.filter { place in
                !wholeWords.contains { isInside(place.range, $0) }
                    && (place.isWholeWord || wholeWords.contains { isInside($0, place.range) })
            }.map { (label: candidate.label, range: $0.range) }
        }
        let named = mentions.map(\.label)
        if Set(named.map { $0.lowercased() }).count == 1 {
            // One mention that is not denied is the answer: "Spam. Not just any spam, though."
            if mentions.allSatisfy({ isDenied($0.range, in: raw) }) { return nil }
            return named.first { raw.contains($0) } ?? named[0]  // the same label in two spellings
        }
        return nil
    }

    /// Whether the words next to the label say that it does not apply (#55, #56). Only what stands
    /// directly before or after it counts, with a few words that carry no meaning in between. In
    /// "It doesn't start, so bug" the denial is about something else, and that is more common.
    private static func isDenied(_ label: Range<String.Index>, in text: String) -> Bool {
        func has(_ pattern: String, _ part: Substring) -> Bool {
            part.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        return denialsBefore.contains { has($0, text[..<label.lowerBound]) }
            || denialsAfter.contains { has($0, text[label.upperBound...]) }
    }

    /// What can enclose the label: not "bug", 不是「錯誤」.
    private static let quotes = #"[\s"“”„«»'‘’`*_(（「『【]*"#

    private static let denialsBefore = [
        #"(?<![\p{L}\p{M}-])(?:not|no|never|neither|nor|hardly|without|cannot|\p{L}+n['’]t"#
            + "|nicht|kein(?:e|en|em|er|es)?|weder|niemals|ohne|pas|aucune?|jamais|ni|sans"
            + "|no|ningún|ninguna?|nunca|tampoco|sin|não|nem|nenhuma?)"
            + #"(?:\s+(?:a|an|the|any|really|exactly|to|be|as|in|of|about|this|that|it|is|are|was|think|believe"#
            + "|say|call|consider|belong|fit|look|seem|like|kind|type|category|class|label"
            + "|ein|eine|einen|um|zu|un|une|du|de|des|la|le|les|es|una|el|é|um|uma|o))*" + quotes + "$",
        "(?:不是|不算|不像|不太像|不屬於|不属于|並非|并非|絕非|绝非|沒有|没有|[不非沒没未無无])"
            + "(?:一?[封個个則则篇種种件]|任何|真的|所謂的|所谓的)?" + quotes + "$",
    ]

    private static let denialsAfter = [
        #"^["”’`*_)）」』】]*\s*[:：=]\s*(?:no|not|false|nein|non|否|不是|いいえ|아니요|아니오)\s*(?:$|[.。,，;；!！\n])"#,
        #"^["”’`*_)）」』】]*\s+(?:(?:is|are|was|ist|est|es|é)\s+(?:not|nicht|pas|no|não)|(?:is|are|was)n['’]t)\b(?!\s+(?:only|just|merely|nur))"#,
        // In Japanese and Korean the denial follows.
        #"^["”’`*_)）」』】]*(?:メール|カテゴリー?|分類)?(?:では|じゃ|で|には|に)?"#
            + "(?:ない|なく|なかった|ありません|ございません|無い|該当しな|該当しません|当たらな|当たりません|属しな|属しません)",
        #"^["”’`*_)）」』】]*\s*(?:메일|분류|카테고리)?(?:이|가|은|는|에|에는)?\s*(?:아니|아닙|아닌|아님|(?:해당|속)(?:하|되)지 않)"#,
    ]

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
