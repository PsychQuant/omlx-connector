import Foundation
import OmlxConnectorCore

// MARK: - Configuration

enum OmlxConfig {
    static let defaultBaseURL = "http://127.0.0.1:8000"
    static let defaultTimeout: TimeInterval = 120

    /// What `mcpb/manifest.json` puts in `OMLX_BASE_URL` before the host expands it.
    static let bundlePlaceholder = "${user_config.base_url}"
    /// The same for `OMLX_TOKEN` (#22).
    static let bundleKeyPlaceholder = "${user_config.api_key}"

    /// Resolved base URL, refusing non-loopback hosts unless explicitly permitted.
    ///
    /// The entire point of this server is that content does not leave the machine,
    /// so the loopback constraint is enforced in code rather than promised in a
    /// README. `OMLX_ALLOW_REMOTE=1` exists for the one legitimate case — an oMLX
    /// instance on another machine the user owns — and requires a deliberate act.
    static func resolveBaseURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> URL {
        // Blank counts as unset: the .mcpb bundle passes its base URL setting through
        // this variable, and a cleared setting may arrive as "" (#25). The bundle's own
        // unexpanded placeholder counts as unset too, in case a host passes the template
        // through for a cleared optional field. Only that exact text: any other `${...}`
        // is a configuration mistake and still stops the server at startup. Surrounding
        // whitespace from a pasted value is dropped before the gate below runs.
        let configured = environment["OMLX_BASE_URL"]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty || $0 == bundlePlaceholder ? nil : $0 }
        let raw = configured ?? defaultBaseURL
        guard let url = URL(string: raw), let host = LoopbackPolicy.writtenHost(of: url) else {
            // The value is not shown: it can hold a password that no parser has found.
            throw OmlxError.invalidConfiguration(
                "OMLX_BASE_URL is not a valid URL. It has to start with http:// or https://, "
                    + "followed by a host.")
        }
        guard ["http", "https"].contains(url.scheme?.lowercased()) else {
            throw OmlxError.invalidConfiguration(
                "OMLX_BASE_URL has to start with http:// or https://: \(displayAddress(url))")
        }
        // Requests go to fixed paths, so any other path was dropped without a word (#31). `/v1`
        // is what other programs want there. The path is not shown: it can hold a token.
        guard ["", "/", "/v1", "/v1/"].contains(url.path(percentEncoded: true)) else {
            throw OmlxError.invalidConfiguration(
                "OMLX_BASE_URL has a path. This server uses only the scheme, host and port: "
                    + "\(displayAddress(url)). An oMLX behind a path prefix cannot be reached.")
        }
        // Three verdicts, as the launcher reads them. The opt-in covers `.remote` only: an
        // ambiguous spelling is not a machine the operator can vouch for, since the address
        // checked and the address reached are decided by different parsers. Asking only
        // isLoopback let `OMLX_ALLOW_REMOTE=1` wave such an address through, and advised it.
        switch LoopbackPolicy.classify(host) {
        case .loopback:
            break
        case .remote:
            guard LoopbackPolicy.allowsRemote(environment: environment) else {
                throw OmlxError.nonLoopbackRefused(host: host)
            }
        case .nonCanonical:
            throw OmlxError.ambiguousAddress(host: host)
        }
        return url
    }

    /// Forwards to `LoopbackPolicy`, which both entry points share.
    ///
    /// The implementation moved to `OmlxConnectorCore` when `omlx-claude` turned out to
    /// have shipped without any loopback check at all. This name is kept because it is
    /// the vocabulary the rest of this file and its tests use.
    static func isLoopback(_ host: String) -> Bool { LoopbackPolicy.isLoopback(host) }

    /// Whether a redirect from the configured server to `target` may be followed.
    ///
    /// The gate above checks the configured URL once, at startup. `URLSession` follows a
    /// 307 or 308 on its own and resends the whole request body, prompt included, to
    /// wherever the `Location` header points (PR #28 verify report, row 2). So a redirect
    /// is followed only on the machine that was configured: from this machine to this machine,
    /// and with `OMLX_ALLOW_REMOTE=1` to the very host that was named. That setting means "the
    /// machine I named is mine", not "any machine that machine points to".
    ///
    /// From any other host it does not lead here. `127.0.0.1` in the answer of another machine
    /// means that machine, and a proxy set in the system could carry the request elsewhere. Nor
    /// does it lead from `https` to `http` there: the text would go out unencrypted (#66).
    static func permitsRedirect(to target: URL, base: URL) -> Bool {
        guard ["http", "https"].contains(target.scheme?.lowercased()),
            let host = LoopbackPolicy.writtenHost(of: target),
            let configuredHost = LoopbackPolicy.writtenHost(of: base)
        else { return false }
        if isLoopback(configuredHost) { return isLoopback(host) }
        return host.lowercased() == configuredHost.lowercased()
            && !givesUpEncryption(from: base, to: target)
    }

    private static func givesUpEncryption(from base: URL, to target: URL) -> Bool {
        base.scheme?.lowercased() == "https" && target.scheme?.lowercased() != "https"
    }

    /// Why a redirect to `target` was not followed. `target` is `nil` when it cannot be read.
    static func redirectRefusal(to target: URL?, base: URL, hiding key: String?) -> OmlxError {
        // Whatever the host: it can be another spelling of the same machine.
        if let target, givesUpEncryption(from: base, to: target) {
            return .unencryptedRedirectRefused(baseURL: displayAddress(base))
        }
        // Only the address: a login service can put the header it got into the query.
        return .redirectRefused(
            location: sanitizeErrorMessage(target.map(displayAddress) ?? "(unreadable)", hiding: key))
    }

    /// The API key for oMLX, from `OMLX_TOKEN` (#21), or `nil` when there is none.
    ///
    /// A value that is not visible ASCII cannot be sent in a header as it is. That stops
    /// the server at startup instead of failing every call later. The message must not
    /// show the value.
    static func resolveAuthToken(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> String? {
        guard
            let value = environment["OMLX_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines),
            !value.isEmpty, value != bundleKeyPlaceholder  // an empty field of the bundle
        else { return nil }
        guard value.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else {
            throw OmlxError.invalidConfiguration(
                "OMLX_TOKEN contains a space, a line break or another character that cannot be "
                    + "sent as an API key. Copy the key from oMLX again.")
        }
        return value
    }

    /// Whether the key may be sent to `url`: to this machine always, to another machine
    /// (which needs `OMLX_ALLOW_REMOTE=1` anyway) only encrypted. When it may not, the text
    /// stays here too (#66).
    static func permitsToken(to url: URL) -> Bool {
        url.scheme?.lowercased() == "https" || isLoopback(url.host ?? "")
    }

    /// Whether both URLs name the same scheme, host and port. The key belongs to one
    /// server: another port on this machine can be another program.
    static func isSameAddress(_ one: URL, _ other: URL) -> Bool {
        func address(_ url: URL) -> [String?] {
            let scheme = url.scheme?.lowercased()
            let port = url.port ?? (scheme == "https" ? 443 : 80)
            return [scheme, url.host?.lowercased(), String(port)]
        }
        return address(one) == address(other)
    }

    /// `url` as a message may show it: scheme, host and port. The rest can hold a password
    /// or, in a redirect, whatever the server put there.
    static func displayAddress(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return "(unreadable)" }
        parts.user = nil
        parts.password = nil
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        return parts.string ?? "(unreadable)"
    }

    static func sessionConfiguration(base: URL, timeout: TimeInterval) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        // Generous, because a cold start loads the weights from disk: a 15 GB
        // 4-bit model takes roughly 17s on Apple silicon, larger ones longer.
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        // An empty dictionary means "no proxy", `nil` means "as set in the system". The system
        // leaves this machine out of a manual proxy, but an automatic configuration can name
        // one for it, and that would carry the text and the key to another machine.
        if isLoopback(base.host ?? "") { config.connectionProxyDictionary = [:] }
        return config
    }

    static func resolveTimeout(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> TimeInterval {
        guard let raw = environment["OMLX_TIMEOUT"], let value = TimeInterval(raw), value > 0 else {
            return defaultTimeout
        }
        return value
    }

    static func defaultModel(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        guard let value = environment["OMLX_MODEL"], !value.isEmpty else { return nil }
        return value
    }
}

// MARK: - Errors

enum OmlxError: LocalizedError {
    case invalidConfiguration(String)
    case nonLoopbackRefused(host: String)
    case ambiguousAddress(host: String)
    case serverUnreachable(baseURL: String)
    case timedOut(baseURL: String, seconds: TimeInterval)
    case redirectRefused(location: String)
    case apiKeyRequired(baseURL: String, onThisMachine: Bool = true)
    case apiKeyRefused(baseURL: String, source: ServerKey.Source = .variable)
    case apiKeyHeldBack(reason: String, source: ServerKey.Source = .variable)
    case unencryptedKeyRefused(baseURL: String)
    case unencryptedRedirectRefused(baseURL: String)
    case httpError(status: Int, message: String)
    case requestFailed(_ what: String)
    case emptyResponse
    case noModelsAvailable
    case noTextModel

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let detail):
            return detail
        case .nonLoopbackRefused(let host):
            return """
                Refusing to send content to non-loopback host '\(host)'. This server exists so \
                that content stays on this machine. If '\(host)' is a machine you own, forward a \
                port of this machine to it over SSH and use that address: the README says how, \
                under "Using an oMLX on another Mac you own". OMLX_ALLOW_REMOTE=1 permits the \
                host itself, but then the address has to start with https:// for the text and \
                the API key to be encrypted.
                """
        case .ambiguousAddress(let host):
            return """
                Refusing '\(host)': it is not written in canonical form, so this server and the \
                system resolver could read it as different machines (0127.0.0.1, for one, is \
                87.0.0.1 to the resolver). Spell the address canonically, such as 127.0.0.1, \
                and a name with letters outside ASCII in its xn-- form. \
                OMLX_ALLOW_REMOTE does not apply: it vouches for one machine, and this names two.
                """
        case .serverUnreachable(let baseURL):
            return """
                No oMLX server responding at \(baseURL). Start it with `open -a oMLX` (or \
                `omlx start`), then retry. If it runs on a different port, set OMLX_BASE_URL, or \
                "oMLX base URL" in the settings of the extension in Claude Desktop. If the port is \
                an SSH forward to another machine, check that the forward is running.
                """
        case .timedOut(let baseURL, let seconds):
            return """
                oMLX at \(baseURL) did not answer within \(shown(seconds)) seconds. \
                It may be busy, or a text too long for it. Set OMLX_TIMEOUT to a larger number of \
                seconds, or use a shorter text.
                """
        case .redirectRefused(let location):
            return """
                The oMLX address answered with a redirect to \(sanitizeErrorMessage(location)), \
                which this server does not follow: content goes only to the host in OMLX_BASE_URL, \
                or to another address of this machine if that host is one. Check that OMLX_BASE_URL points at oMLX \
                itself, not at a proxy or another service.
                """
        case .apiKeyRequired(let baseURL, let onThisMachine):
            let skipHint =
                "For an oMLX on this machine, a restart can be enough: its key is read at the start "
                + "when OMLX_BASE_URL is the address in its settings, such as http://127.0.0.1:8000. "
                + "Or the user can let oMLX skip the check for programs on this machine, in the "
                + "settings of the oMLX app."
            let httpsHint = "The key goes to another machine only over https."
            return """
                The oMLX server at \(baseURL) requires an API key, and this server has none to \
                send. Set OMLX_TOKEN to the API key of oMLX in the environment that starts this \
                server, then restart it. \(onThisMachine ? skipHint : httpsHint)
                """
        case .apiKeyRefused(let baseURL, .variable):
            return """
                The oMLX server at \(baseURL) refused the API key in OMLX_TOKEN. Set OMLX_TOKEN \
                to an API key of that server, then restart this server.
                """
        case .apiKeyRefused(let baseURL, .omlxSettings):
            return """
                The oMLX server at \(baseURL) refused the API key from the settings of oMLX on \
                this machine. If the key was changed in oMLX, restart this server. If the address \
                leads to an oMLX on another machine, or oMLX was started with another key, set \
                OMLX_TOKEN to that key, then restart this server.
                """
        case .apiKeyHeldBack(let reason, let source):
            let key = source == .variable ? "OMLX_TOKEN" : "the key from the settings of oMLX"
            return "The oMLX server requires an API key, but \(key) was not sent: \(reason)"
        case .unencryptedKeyRefused(let baseURL):
            return """
                Nothing was sent: http would send the text and the API key in OMLX_TOKEN \
                unencrypted to \(baseURL). Without the key, the text would still be unencrypted. \
                Use an https address, or an SSH forward to a port on this machine. If oMLX runs \
                on this machine, use http://127.0.0.1 with its port.
                """
        case .unencryptedRedirectRefused(let baseURL):
            return """
                The server at \(baseURL) answered with a redirect to an address without https. It \
                was not followed, because the text could go out unencrypted. Keep https in OMLX_BASE_URL, \
                and correct the redirect on that server.
                """
        case .httpError(let status, let message):
            return "oMLX returned HTTP \(status): \(message)"
        case .requestFailed(let what):
            return "The request to oMLX failed (\(what))."
        case .emptyResponse:
            return "oMLX returned no content. The model may have produced only reasoning output; try raising max_tokens."
        case .noModelsAvailable:
            return "The oMLX server reports no available models. Download one first, or set OMLX_MODEL."
        case .noTextModel:
            return "None of the models on the oMLX server looks like one for text: OCR, speech and hidden "
                + "models are not chosen. Name a model in the call, or set OMLX_MODEL."
        }
    }
}

extension OmlxError: TrustedErrorMessage {}

/// A time limit as it was set: `%g` would write 1,000,001 as 1e+06.
private func shown(_ seconds: TimeInterval) -> String {
    Int(exactly: seconds).map(String.init) ?? String(seconds)
}

// MARK: - Wire types

private struct ChatRequest: Encodable {
    struct Message: Encodable {
        let role: String
        let content: String
    }
    struct TemplateKwargs: Encodable {
        let enable_thinking: Bool
    }

    let model: String
    let messages: [Message]
    let max_tokens: Int
    let temperature: Double?
    let chat_template_kwargs: TemplateKwargs?
}

/// Internal, not private: a test decodes it directly. The alternative was leaving the
/// served-model-id fix uncovered, which is how the defect it fixes got in.
struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
            /// Present only when the model produced reasoning AND thinking was enabled.
            /// oMLX omits the key entirely when thinking is off — a clean disable
            /// rather than post-hoc filtering.
            let reasoning_content: String?
        }
        let message: Message
        let finish_reason: String?
    }
    struct Usage: Decodable {
        let prompt_tokens: Int?
        let completion_tokens: Int?
        let total_time: Double?
    }

    let choices: [Choice]
    let usage: Usage?
    /// What the server says it actually served. Optional because oMLX is not required to
    /// echo it, and a missing key must not fail the whole call.
    ///
    /// Without this, `CompletionResult.model` was built from the *request*: an explicit
    /// `model` argument comes back out of `resolveModel(explicit:)` unchanged, so the
    /// requested and served ids were identical by construction. Issue #1 asks for the
    /// model id to be recorded with every result precisely so results are comparable; an
    /// echo of the request records nothing an alias, a server-side fallback, or a
    /// different quantization could contradict.
    let model: String?
}

private struct ErrorEnvelope: Decodable {
    struct Payload: Decodable { let message: String? }
    let error: Payload?
}

struct ModelInfo: Sendable {
    let id: String
    let contextWindow: Int?
    let loaded: Bool
    let type: String?
    /// The `model_type` in the files of the model, such as `glm_ocr`.
    var configType: String?
    /// The user marked it in oMLX, as a favorite or to stay loaded.
    var isMarked = false
    var isHidden = false
    /// It only speeds up another model, and answers nothing useful itself.
    var isHelper = false
    /// oMLX lists GGUF files although it can only run them with another program.
    var isGGUF = false

    /// Whether a text can be given to it without being asked to. `type` tells speech models
    /// apart, but an OCR model is a `vlm`, as is a general model that also reads images (#50).
    var isForText: Bool {
        // `olmOCR-2` and `dots.ocr`, but not `SocraticLM`.
        func saysOCR(_ name: String) -> Bool {
            name.range(of: "ocr(?![a-z])", options: [.regularExpression, .caseInsensitive]) != nil
        }
        return !isHidden && !isHelper && (loaded || !isGGUF) && ["llm", "vlm", nil].contains(type)
            && !saysOCR(configType ?? "") && !saysOCR(id)
    }

    /// The model for a call that names none: one that the user marked, and above all one that is
    /// in memory, because loading takes time. Else the first one.
    static func choice(from models: [ModelInfo]) -> ModelInfo? {
        let usable = models.filter(\.isForText)
        return usable.first { $0.loaded && $0.isMarked } ?? usable.first(where: \.loaded)
            ?? usable.first(where: \.isMarked) ?? usable.first
    }
}

/// Outcome of a completion, with reasoning kept separate from the answer.
struct CompletionResult: Sendable {
    let text: String
    let reasoning: String?
    let model: String
    let finishReason: String?
    let completionTokens: Int?
    let elapsedSeconds: Double?
}

// MARK: - Client

protocol OmlxClienting: Sendable {
    func listModels() async throws -> [ModelInfo]
    func complete(
        prompt: String,
        system: String?,
        model: String?,
        maxTokens: Int,
        temperature: Double?,
        thinking: Bool
    ) async throws -> CompletionResult
}

actor OmlxClient: OmlxClienting {
    private let baseURL: URL
    nonisolated let session: URLSession
    private let decoder = JSONDecoder()
    private let configuredModel: String?
    private let authToken: String?
    private let keySource: ServerKey.Source
    private let timeout: TimeInterval

    /// Cached fallback model, so a burst of calls does not re-query /v1/models.
    private var cachedFallbackModel: String?
    private var listedModels: Task<Set<String>, Error>?

    init(
        baseURL: URL,
        timeout: TimeInterval = OmlxConfig.defaultTimeout,
        configuredModel: String? = OmlxConfig.defaultModel(),
        authToken: String? = nil,
        keySource: ServerKey.Source = .variable
    ) {
        self.baseURL = baseURL
        self.configuredModel = configuredModel
        self.authToken = authToken
        self.keySource = keySource
        self.timeout = timeout

        // The delegate is what keeps a redirect from carrying the prompt past the gate.
        self.session = URLSession(
            configuration: OmlxConfig.sessionConfiguration(base: baseURL, timeout: timeout),
            delegate: RedirectGate(base: baseURL), delegateQueue: nil)
    }

    deinit {
        // A session retains its delegate until invalidated.
        session.finishTasksAndInvalidate()
    }

    // MARK: Public API

    func listModels() async throws -> [ModelInfo] {
        let data = try await request(method: "GET", path: "/v1/models/status", body: nil)
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rows = root["models"] as? [[String: Any]]
        else {
            throw OmlxError.emptyResponse
        }
        return rows.compactMap { row in
            guard let id = row["id"] as? String else { return nil }
            return ModelInfo(
                id: id,
                contextWindow: row["max_context_window"] as? Int,
                loaded: (row["loaded"] as? Bool) ?? false,
                type: row["model_type"] as? String,
                configType: row["config_model_type"] as? String,
                isMarked: row["is_favorite"] as? Bool == true || row["pinned"] as? Bool == true,
                isHidden: row["is_hidden"] as? Bool == true,
                isHelper: row["is_helper"] as? Bool == true,
                isGGUF: row["model_format"] as? String == "gguf"
            )
        }
    }

    func complete(
        prompt: String,
        system: String?,
        model: String?,
        maxTokens: Int,
        temperature: Double?,
        thinking: Bool
    ) async throws -> CompletionResult {
        let resolvedModel = try await resolveModel(explicit: model)

        var messages: [ChatRequest.Message] = []
        if let system, !system.isEmpty {
            messages.append(.init(role: "system", content: system))
        }
        messages.append(.init(role: "user", content: prompt))

        let payload = ChatRequest(
            model: resolvedModel,
            messages: messages,
            max_tokens: maxTokens,
            temperature: temperature,
            // Only send the kwarg when disabling: leaving it absent preserves each
            // model's own default for callers that do want reasoning.
            chat_template_kwargs: thinking ? nil : .init(enable_thinking: false)
        )

        let body = try JSONEncoder().encode(payload)
        let data = try await request(method: "POST", path: "/v1/chat/completions", body: body)
        let decoded = try decoder.decode(ChatResponse.self, from: data)

        guard let choice = decoded.choices.first else { throw OmlxError.emptyResponse }
        let text = choice.message.content ?? ""
        guard !text.isEmpty else { throw OmlxError.emptyResponse }

        return CompletionResult(
            text: text,
            reasoning: choice.message.reasoning_content,
            model: await knownModel(
                Self.servedModel(reported: decoded.model, requested: resolvedModel), requested: resolvedModel),
            finishReason: choice.finish_reason,
            completionTokens: decoded.usage?.completion_tokens,
            elapsedSeconds: decoded.usage?.total_time
        )
    }

    // MARK: Internals

    /// Which model id to record: what the server says it served, falling back to what we
    /// asked for. They usually agree; the times they do not are exactly the times the
    /// recorded id matters, which is why issue #1 asks for it with every result.
    ///
    /// Internal and static so it can be tested. The previous form was an inline
    /// `decoded.model ?? resolvedModel` at the call site, and reverting it to plain
    /// `resolvedModel` left the entire suite green — the decode was covered, the line using
    /// it was not.
    static func servedModel(reported: String?, requested: String) -> String {
        // `.whitespacesAndNewlines`, not `.whitespaces`: the latter has no LF, so a server
        // echoing `"model": "\n"` passed this guard and erased the requested id (round 4).
        guard let reported, !reported.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return requested
        }
        return reported
    }

    /// The name goes into the reply, which a cloud model reads. So it has to be one that was
    /// asked for or that the server lists: an answer is made from the text and could hold any.
    private func knownModel(_ reported: String, requested: String) async -> String {
        guard reported != requested else { return requested }
        // The request itself is kept, so answers that arrive together share one. A list that
        // could not be read is not kept.
        let list = listedModels ?? Task { Set(try await listModels().map(\.id)) }
        listedModels = list
        guard let listed = try? await list.value else {
            if listedModels == list { listedModels = nil }
            return requested
        }
        return listed.contains(reported) ? reported : requested
    }

    private func resolveModel(explicit: String?) async throws -> String {
        if let explicit, !explicit.isEmpty { return explicit }
        if let configuredModel { return configuredModel }
        if let cachedFallbackModel { return cachedFallbackModel }

        let models = try await listModels()
        guard !models.isEmpty else { throw OmlxError.noModelsAvailable }
        guard let id = ModelInfo.choice(from: models)?.id else { throw OmlxError.noTextModel }
        cachedFallbackModel = id
        return id
    }

    /// Single choke point for every HTTP call.
    private func request(method: String, path: String, body: Data?) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw OmlxError.invalidConfiguration("could not build URL for path \(path)")
        }
        // Before the request, not only before the header: without the key oMLX would refuse
        // it, after the text has crossed the network unencrypted (#66).
        guard authToken == nil || OmlxConfig.permitsToken(to: baseURL) else {
            throw OmlxError.unencryptedKeyRefused(baseURL: OmlxConfig.displayAddress(baseURL))
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let authToken {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.answer(to: req)
        } catch is NoAnswer {
            throw OmlxError.requestFailed("the system reported neither an answer nor an error")
        } catch let urlError as URLError {
            // The overwhelmingly common failure is "the server isn't running", and
            // URLError's own message does not say so. Translate before it reaches
            // the user, who would otherwise see "Could not connect to the server."
            switch urlError.code {
            case .timedOut:
                throw OmlxError.timedOut(
                    baseURL: OmlxConfig.displayAddress(baseURL), seconds: timeout)
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost:
                throw OmlxError.serverUnreachable(baseURL: OmlxConfig.displayAddress(baseURL))
            default:
                throw urlError
            }
        }

        guard let http = response as? HTTPURLResponse else {
            throw OmlxError.emptyResponse
        }

        // `URLSession` follows these on its own, so one that arrives here was refused by
        // `RedirectGate`. It never follows any other 3xx (300, 304, 305): those, and a
        // redirect without a target, are reported by their status below.
        if [301, 302, 303, 307, 308].contains(http.statusCode),
            let location = http.value(forHTTPHeaderField: "Location"), !location.isEmpty
        {
            throw OmlxConfig.redirectRefusal(
                to: URL(string: location, relativeTo: http.url ?? url), base: baseURL,
                hiding: authToken)
        }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw refusal(from: http.url ?? url)
        default:
            throw OmlxError.httpError(status: http.statusCode, message: errorText(of: data))
        }
    }

    /// What an error answer says, as far as it can be read.
    func errorText(of data: Data) -> String {
        let named = (try? decoder.decode(ErrorEnvelope.self, from: data))?.error?.message
        // Without a text in the usual place, the whole answer can still say something.
        for detail in [named, String(decoding: data, as: UTF8.self)].compactMap({ $0 }) {
            let message = sanitizeErrorMessage(detail, hiding: authToken)
            if !message.allSatisfy(\.isWhitespace) { return message }
        }
        return "no response body"
    }

    /// Why `address` answered with 401, as far as this side can know.
    private func refusal(from address: URL) -> OmlxError {
        let configured = OmlxConfig.displayAddress(baseURL)
        guard authToken != nil else {
            return .apiKeyRequired(
                baseURL: configured, onThisMachine: OmlxConfig.isLoopback(baseURL.host ?? ""))
        }
        guard OmlxConfig.isSameAddress(address, baseURL) else {
            return .apiKeyHeldBack(
                reason: "the request was redirected to another address. Set OMLX_BASE_URL to the "
                    + "address of oMLX itself.", source: keySource)
        }
        return .apiKeyRefused(baseURL: configured, source: keySource)
    }
}

// MARK: - Redirects

/// Follows a redirect only where `OmlxConfig.permitsRedirect` allows it, and otherwise
/// hands the 3xx response back to `request()`, which reports why (`redirectRefusal`).
/// The key stays with the configured address: `URLSession` copies headers to the new
/// request, and which ones it drops is up to the system, so both cases are set here.
final class RedirectGate: NSObject, URLSessionTaskDelegate, Sendable {
    private let base: URL

    init(base: URL) {
        self.base = base
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        if let target = request.url, OmlxConfig.permitsRedirect(to: target, base: base) {
            var next = request
            next.setValue(
                OmlxConfig.isSameAddress(target, base)
                    ? task.originalRequest?.value(forHTTPHeaderField: "Authorization") : nil,
                forHTTPHeaderField: "Authorization")
            completionHandler(next)
        } else {
            completionHandler(nil)
        }
    }
}
