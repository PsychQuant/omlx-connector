import Foundation

// MARK: - Configuration

enum OmlxConfig {
    static let defaultBaseURL = "http://127.0.0.1:8000"
    static let defaultTimeout: TimeInterval = 120

    /// What `mcpb/manifest.json` puts in `OMLX_BASE_URL` before the host expands it.
    static let bundlePlaceholder = "${user_config.base_url}"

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
        guard let url = URL(string: raw), let host = url.host else {
            throw OmlxError.invalidConfiguration("OMLX_BASE_URL is not a valid URL: \(raw)")
        }
        let allowRemote = environment["OMLX_ALLOW_REMOTE"] == "1"
        if !isLoopback(host) && !allowRemote {
            throw OmlxError.nonLoopbackRefused(host: host)
        }
        return url
    }

    /// Whether `host` names this machine, in one of the spellings accepted here:
    /// an address in 127.0.0.0/8 written as four plain decimal numbers (`127.0.0.1`),
    /// `localhost`, or `::1` (with or without brackets).
    ///
    /// The test used to be `hasPrefix("127.")`, a text test. A DNS label may begin with
    /// a digit, so `127.evil.invalid` and `127.0.0.1.evil.invalid` are ordinary names
    /// that passed it, as did the typo `127.0.0.256` (PR #28 verify report, row 1).
    ///
    /// The spelling has to be canonical, not merely parseable as an address: `inet_pton`
    /// on BSD reads `0127.13.37.42` as 127.13.37.42 while `inet_aton` reads the leading
    /// zero as octal (87.13.37.42), so accepting whatever some parser takes as 127/8
    /// would let the next parser send the content elsewhere (row 9). Any spelling two
    /// parsers could read differently (leading zeros, hex, fewer than four parts, a
    /// trailing dot, `::ffff:127.0.0.1`) is refused. DNS is never consulted: a name is
    /// not this machine unless it is the literal `localhost`.
    ///
    /// `127.0.0.1` is preferred over `localhost` in the default because the latter
    /// can resolve to `::1` first, which a server bound only to IPv4 will refuse.
    static func isLoopback(_ host: String) -> Bool {
        let lowered = host.lowercased()
        if lowered == "localhost" || lowered == "::1" || lowered == "[::1]" { return true }
        guard let octets = canonicalIPv4(host) else { return false }
        return octets[0] == 127
    }

    /// The four octets of `text` if it is an IPv4 address in canonical dotted-decimal
    /// form: exactly four fields of ASCII digits, each 0...255, with no leading zero.
    static func canonicalIPv4(_ text: String) -> [UInt8]? {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 4 else { return nil }
        var octets: [UInt8] = []
        for field in fields {
            guard
                (1...3).contains(field.utf8.count),
                field.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                field == "0" || field.first != "0",
                let value = UInt8(field)
            else { return nil }
            octets.append(value)
        }
        return octets
    }

    /// Whether a redirect from the configured server to `target` may be followed.
    ///
    /// The gate above checks the configured URL once, at startup. `URLSession` follows a
    /// 307 or 308 on its own and resends the whole request body, prompt included, to
    /// wherever the `Location` header points (PR #28 verify report, row 2). So a redirect
    /// is followed only to a host the gate accepts without the opt-in, or to the very host
    /// that was configured: `OMLX_ALLOW_REMOTE=1` means "the machine I named is mine",
    /// not "any machine that machine points to".
    static func permitsRedirect(to target: URL, base: URL) -> Bool {
        guard let host = target.host else { return false }
        if isLoopback(host) { return true }
        guard let configuredHost = base.host else { return false }
        return host.lowercased() == configuredHost.lowercased()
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
            !value.isEmpty
        else { return nil }
        guard value.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else {
            throw OmlxError.invalidConfiguration(
                "OMLX_TOKEN contains a space, a line break or another character that cannot be "
                    + "sent as an API key. Copy the key from oMLX again.")
        }
        return value
    }

    /// Whether the key may be sent to `url`: to this machine always, to another machine
    /// (which needs `OMLX_ALLOW_REMOTE=1` anyway) only encrypted.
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
    case serverUnreachable(baseURL: String)
    case timedOut(baseURL: String, seconds: TimeInterval)
    case redirectRefused(location: String)
    case apiKeyRequired(baseURL: String, onThisMachine: Bool = true)
    case apiKeyRefused(baseURL: String)
    case apiKeyHeldBack(reason: String)
    case httpError(status: Int, message: String)
    case requestFailed(_ what: String)
    case emptyResponse
    case noModelsAvailable

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let detail):
            return detail
        case .nonLoopbackRefused(let host):
            return """
                Refusing to send content to non-loopback host '\(host)'. This server exists so \
                that content stays on this machine. If '\(host)' is a machine you own and you \
                intend to send content there, set OMLX_ALLOW_REMOTE=1.
                """
        case .serverUnreachable(let baseURL):
            return """
                No oMLX server responding at \(baseURL). Start it with `open -a oMLX` (or \
                `omlx start`), then retry. If it runs on a different port, set OMLX_BASE_URL.
                """
        case .timedOut(let baseURL, let seconds):
            return """
                oMLX at \(baseURL) did not answer within \(String(format: "%g", seconds)) seconds. \
                It may be busy, or a text too long for it. Set OMLX_TIMEOUT to a larger number of \
                seconds, or use a shorter text.
                """
        case .redirectRefused(let location):
            return """
                The oMLX address answered with a redirect to \(sanitizeErrorMessage(location)), \
                which this server does not follow: content goes only to the configured address \
                or another address on this machine. Check that OMLX_BASE_URL points at oMLX \
                itself, not at a proxy or another service.
                """
        case .apiKeyRequired(let baseURL, let onThisMachine):
            let skipHint =
                "Or the user can let oMLX skip the check for programs on this machine, in the "
                + "settings of the oMLX app."
            let httpsHint = "The key goes to another machine only over https."
            return """
                The oMLX server at \(baseURL) requires an API key, and this server has none to \
                send. Set OMLX_TOKEN to the API key of oMLX in the environment that starts this \
                server, then restart it. \(onThisMachine ? skipHint : httpsHint)
                """
        case .apiKeyRefused(let baseURL):
            return """
                The oMLX server at \(baseURL) refused the API key in OMLX_TOKEN. Set OMLX_TOKEN \
                to an API key of that server, then restart this server.
                """
        case .apiKeyHeldBack(let reason):
            return "The oMLX server requires an API key, but OMLX_TOKEN was not sent: \(reason)"
        case .httpError(let status, let message):
            return "oMLX returned HTTP \(status): \(message)"
        case .requestFailed(let what):
            return "The request to oMLX failed (\(what))."
        case .emptyResponse:
            return "oMLX returned no content. The model may have produced only reasoning output; try raising max_tokens."
        case .noModelsAvailable:
            return "The oMLX server reports no available models. Download one first, or set OMLX_MODEL."
        }
    }
}

extension OmlxError: TrustedErrorMessage {}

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

private struct ChatResponse: Decodable {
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
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let configuredModel: String?
    private let authToken: String?
    nonisolated let timeout: TimeInterval

    /// The client of most tools, and the one of `local_translate`, which waits longer.
    static func pair(
        baseURL: URL, authToken: String?, environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> (OmlxClient, translation: OmlxClient) {
        (
            OmlxClient(
                baseURL: baseURL, timeout: OmlxConfig.resolveTimeout(environment: environment), authToken: authToken),
            OmlxClient(baseURL: baseURL, timeout: Translation.timeout(environment), authToken: authToken)
        )
    }

    /// Cached fallback model, so a burst of calls does not re-query /v1/models.
    private var cachedFallbackModel: String?

    init(
        baseURL: URL,
        timeout: TimeInterval = OmlxConfig.defaultTimeout,
        configuredModel: String? = OmlxConfig.defaultModel(),
        authToken: String? = nil
    ) {
        self.baseURL = baseURL
        self.configuredModel = configuredModel
        self.authToken = authToken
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
                type: row["model_type"] as? String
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
            model: resolvedModel,
            finishReason: choice.finish_reason,
            completionTokens: decoded.usage?.completion_tokens,
            elapsedSeconds: decoded.usage?.total_time
        )
    }

    // MARK: Internals

    private func resolveModel(explicit: String?) async throws -> String {
        if let explicit, !explicit.isEmpty { return explicit }
        if let configuredModel { return configuredModel }
        if let cachedFallbackModel { return cachedFallbackModel }

        let models = try await listModels()
        // Prefer a model already in memory — it avoids a cold start entirely.
        let choice = models.first(where: { $0.loaded }) ?? models.first
        guard let id = choice?.id else { throw OmlxError.noModelsAvailable }
        cachedFallbackModel = id
        return id
    }

    /// Single choke point for every HTTP call.
    private func request(method: String, path: String, body: Data?) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw OmlxError.invalidConfiguration("could not build URL for path \(path)")
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let authToken, OmlxConfig.permitsToken(to: baseURL) {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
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
            let target = URL(string: location, relativeTo: http.url ?? url)
            // Only the address: a login service can put the header it got into the query.
            throw OmlxError.redirectRefused(
                location: sanitizeErrorMessage(
                    target.map(OmlxConfig.displayAddress) ?? "(unreadable)", hiding: authToken))
        }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw refusal(from: http.url ?? url)
        default:
            let detail = (try? decoder.decode(ErrorEnvelope.self, from: data))?.error?.message
                ?? String(data: data, encoding: .utf8)
                ?? "no response body"
            throw OmlxError.httpError(
                status: http.statusCode, message: sanitizeErrorMessage(detail, hiding: authToken))
        }
    }

    /// Why `address` answered with 401, as far as this side can know.
    private func refusal(from address: URL) -> OmlxError {
        let configured = OmlxConfig.displayAddress(baseURL)
        guard authToken != nil else {
            return .apiKeyRequired(
                baseURL: configured, onThisMachine: OmlxConfig.isLoopback(baseURL.host ?? ""))
        }
        guard OmlxConfig.permitsToken(to: baseURL) else {
            return .apiKeyHeldBack(
                reason: "\(configured) is not this machine, and http would send the key "
                    + "unencrypted. Use an https address, or an SSH forward to a port on this machine.")
        }
        guard OmlxConfig.isSameAddress(address, baseURL) else {
            return .apiKeyHeldBack(
                reason: "the request was redirected to another address. Set OMLX_BASE_URL to the "
                    + "address of oMLX itself.")
        }
        return .apiKeyRefused(baseURL: configured)
    }
}

// MARK: - Redirects

/// Follows a redirect only where `OmlxConfig.permitsRedirect` allows it, and otherwise
/// hands the 3xx response back to `request()`, which reports it as `redirectRefused`.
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
