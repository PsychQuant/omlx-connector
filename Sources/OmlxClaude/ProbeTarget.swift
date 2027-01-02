import Foundation
import OmlxConnectorCore

#if canImport(Darwin)
    import Darwin
#endif

/// What the launcher can work out about the oMLX server before handing over.
///
/// `--host`, `--port` and `--api-key` belong to oMLX, not to Claude Code: `omlx launch`
/// parses them itself and they never reach the `claude` binary. We therefore **read them
/// without consuming them** — they stay in the list we forward, and we need their values
/// only so that the preflight checks the server the launcher is actually about to use,
/// and so the settings override names that same address.
///
/// Getting this wrong is not cosmetic. The resolved address is written into
/// `ANTHROPIC_BASE_URL` through `--settings`, which outranks every settings file a user
/// writes (though not a managed/MDM policy — see `LaunchSettings`) — so an address we
/// resolve differently from oMLX is an address content leaves for while oMLX serves
/// somewhere else. Two rounds of review found two separate
/// ways that happened; both are now covered by tests that use oMLX's own semantics as
/// the oracle rather than our idea of them.
enum ProbeTarget {

    static let defaultHost = "127.0.0.1"
    static let defaultPort = 8000

    /// Every option `omlx launch` defines, from its own `--help`.
    ///
    /// Needed in full because argparse accepts **any unambiguous prefix**: `--ho` is
    /// `--host`, `--p` is `--port`. Knowing only the options we care about is not enough
    /// — we must also know the ones we do not, or `--ha` (haiku) would be mistaken for a
    /// prefix of `--host`.
    static let omlxOptions = [
        "--api-key", "--cross-session", "--haiku", "--host", "--model",
        "--opus", "--port", "--sonnet", "--tools-profile",
    ]

    /// Options that take no value; a following token is not theirs to swallow.
    static let omlxFlagOptions: Set<String> = ["--cross-session"]

    /// The credential to talk to oMLX with, or an admission that we do not know it.
    ///
    /// The distinction matters: oMLX reads its own configuration for the API key, and a
    /// launcher that substitutes a guess would replace a working credential with a
    /// broken one. When we cannot determine it, we say so and decline to assert it.
    enum AuthToken: Equatable {
        case known(String)
        case unknown
    }

    /// Base URL of the oMLX server, or nil if the inputs cannot form one.
    ///
    /// Prefer `resolveChecked` — it also applies the loopback policy. This entry point
    /// exists for tests and for callers that have already decided about remoteness.
    static func resolve(
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        serverFile: (() -> OmlxServerFile)? = nil
    ) -> URL? {
        guard case .success(let url) = resolveChecked(
            arguments: arguments, environment: environment, serverFile: serverFile)
        else { return nil }
        return url
    }

    /// The address `omlx launch` will connect to, refusing a non-loopback one unless the
    /// operator opted in.
    ///
    /// Resolved the way oMLX 0.8 resolves it (`cli.py` launch_command), strongest first:
    /// `--host` / `--port`; then `OMLX_URL`, which oMLX never reads and which
    /// `omlxLaunchArguments` therefore hands it as flags; then `OMLX_HOST` / `OMLX_PORT`; then
    /// `server.host` / `server.port` in oMLX's settings.json; then 127.0.0.1:8000. An empty
    /// value at any step is no value, as Python's `or` makes it. oMLX connects to the first
    /// entry of a comma list, and to 127.0.0.1 for a wildcard bind. With `tls.enabled` in
    /// settings.json it connects to 127.0.0.1 whatever the host is, a `--host` flag included.
    ///
    /// Round 7 found the launcher reading only `OMLX_URL` and the flags, so `OMLX_PORT=8100`
    /// had this check :8000 and assert :8000 while oMLX served :8100.
    ///
    /// The loopback check is the same `LoopbackPolicy` the MCP server uses. `omlx-claude`
    /// originally shipped without one, which four reviewers independently reported: the
    /// launcher would resolve any `OMLX_URL` and assert it into `ANTHROPIC_BASE_URL`,
    /// sending a whole session and its bearer token wherever that pointed.
    ///
    /// `serverFile` is read unless the earlier steps settle the port and a host that TLS
    /// cannot change; nil reads the real file.
    static func resolveChecked(
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment,
        serverFile: (() -> OmlxServerFile)? = nil
    ) -> Result<URL, LaunchError> {
        var host = nonEmpty(value(of: "--host", in: arguments))
        var hostSource = "--host"
        var port: Int?
        if let flagPort = nonEmpty(value(of: "--port", in: arguments)) {
            guard let parsed = Int(flagPort), (1...65535).contains(parsed) else {
                return .failure(.unusableAddress(detail: "--port must be 1-65535, got \(shownPort(flagPort))"))
            }
            port = parsed
        }

        switch omlxURLAddress(environment: environment) {
        case .failure(let error):
            return .failure(error)
        case .success(let address?):
            if host == nil { (host, hostSource) = (address.host, "OMLX_URL") }
            port = port ?? address.port
        case .success(nil):
            break
        }

        if host == nil { (host, hostSource) = (nonEmpty(environment["OMLX_HOST"]), "OMLX_HOST") }
        if port == nil, let raw = nonEmpty(environment["OMLX_PORT"]) {
            // Python's int() also takes "8_100" and non-ASCII digits; refuse what this might
            // read differently rather than guess which port oMLX will use.
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }),
                let parsed = Int(trimmed), (1...65535).contains(parsed)
            else {
                return .failure(.unusableAddress(detail: """
                    OMLX_PORT must be a plain port number 1-65535, got \(shownPort(raw))
                    """))
            }
            port = parsed
        }

        var tls = false
        if port == nil || host.map(connectHost) != defaultHost {
            switch (serverFile ?? { readOmlxServerFile(environment: environment) })() {
            case .absent:
                break
            case .values(let fileHost, let filePort, let fileTLS):
                tls = fileTLS
                if host == nil { (host, hostSource) = (fileHost, "the server settings of oMLX's settings.json") }
                if port == nil, let filePort {
                    guard (1...65535).contains(filePort) else {
                        return .failure(.unusableAddress(detail: """
                            oMLX's settings.json sets server.port to \(filePort), which is not 1-65535
                            """))
                    }
                    port = filePort
                }
            case .uncheckable(let path, let reason):
                return .failure(.unusableAddress(detail: """
                    oMLX's settings file \(path) decides the address omlx launch connects to, and \
                    it cannot be checked: \(reason). Fix the file, or name the address with \
                    --host 127.0.0.1 and --port.
                    """))
            }
        }

        var components = URLComponents()
        components.scheme = "http"
        components.port = port ?? defaultPort
        let rawHost = tls ? defaultHost : connectHost(host ?? defaultHost)
        // The messages below repeat the host, and the one of the loopback check advises the
        // opt-in for it. A host that does not look like one may hold a password (#75). The rest of
        // a comma list counts for the message only, since oMLX uses the first entry.
        let withheld = LaunchError.unusableAddress(detail: """
            The host in \(hostSource) is not a host name or an IP address. It is not shown, because \
            it can hold a password. Give only the name or the address, without http://, a user name \
            or a path.
            """)
        func refusal(_ error: LaunchError) -> Result<URL, LaunchError> {
            guard !tls, let host, !looksLikeHost(host) else { return .failure(error) }
            return .failure(.unusableAddress(detail: """
                The host in \(hostSource) is refused. It is not shown, because another entry of the \
                list can hold a password. Give one host only.
                """))
        }
        guard looksLikeHost(rawHost) else { return .failure(withheld) }

        // Bracket IPv6 literals, and *only* those. Round 1 bracketed anything containing
        // a colon, which turned `--host evil.com:9999` into a usable-looking
        // `http://[evil.com:9999]:8000` and made the unusable-address error unreachable.
        let bare = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        components.host = bare
        if bare.contains(":") {
            guard isIPv6Literal(bare) else {
                return refusal(.unusableAddress(detail: "'\(rawHost)' is not a valid host."))
            }
            components.host = "[\(bare)]"
        } else if bare != rawHost {
            return refusal(.unusableAddress(detail: "'\(rawHost)': brackets are for IPv6 addresses."))
        }

        // The opt-in covers `.remote` and deliberately does not cover `.nonCanonical`. An
        // ambiguous spelling is not a machine the operator can be vouching for: the address
        // they typed and the address content reaches are decided by different parsers. The
        // previous message reported both as "non-loopback" and offered the opt-in for both,
        // so following its advice restored the round-4 octal bypass.
        switch LoopbackPolicy.classify(bare) {
        case .loopback:
            break
        case .remote:
            guard LoopbackPolicy.allowsRemote(environment: environment) else {
                return refusal(
                    .nonLoopbackRefused(host: bare, url: components.url?.absoluteString ?? bare))
            }
        case .nonCanonical:
            return refusal(.ambiguousAddress(host: bare))
        }

        guard let url = components.url else {
            return refusal(.unusableAddress(detail: "'\(rawHost)' is not a valid host."))
        }
        return .success(url)
    }

    /// Whether a value, or each entry of a comma list, looks like a host name or an IP address,
    /// with or without a port. It asks for what a host may be made of. A list of what a password
    /// may be next to (`@`, then `%40`, a full-width `＠`, `;`) is never complete (#75).
    ///
    /// Letters outside ASCII are in, so that the message about them can name the host. A single
    /// colon needs a port after it: `user:word` is no host. A `%` is for the zone of an IPv6
    /// address (`fe80::1%en0`, `%25en0` in a URL) only.
    ///
    /// The list is split first. One expression for the whole list had two ways to read an entry,
    /// and then a list of 16 entries took more than 20 seconds.
    static func looksLikeHost(_ value: String) -> Bool {
        let name = #"[\p{L}\p{N}._-]*"#
        let port = "(?::[0-9]{0,5})?"
        let zone = "(?:%(?:25)?(?:[A-Za-z][A-Za-z0-9._-]{0,15}|[0-9]{1,5}))?"
        let ipv6 = "[0-9A-Fa-f.]*(?::[0-9A-Fa-f.]*){2,}" + zone
        let entry = #"\A(?:\#(name)\#(port)|\[\#(name)\]\#(port)|\#(ipv6)|\[\#(ipv6)\]\#(port))\z"#
        return value.split(separator: ",", omittingEmptySubsequences: false).allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
                .range(of: entry, options: .regularExpression) != nil
        }
    }

    /// A refused port as a message may repeat it: only one that looks like a number.
    static func shownPort(_ value: String) -> String {
        value.range(of: #"\A[0-9\s._+-]{1,20}\z"#, options: .regularExpression) != nil
            ? "'\(value)'" : "something else"
    }

    /// An empty value is no value: oMLX's `args.host or settings.server.host` skips it.
    static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    /// What `omlx launch` connects to for a bind address: the first non-empty entry of a comma
    /// list, with a wildcard (`0.0.0.0`, `::`, or nothing) replaced by 127.0.0.1.
    static func connectHost(_ host: String) -> String { OmlxSettings.connectHost(host) }

    /// `OMLX_URL` as the host and port `omlx launch` can be given, or nil when it is unset.
    ///
    /// oMLX builds `http://host:port` itself, so anything else in the URL — https, a path, a
    /// query, credentials — would be checked here and dropped there. That is refused, not
    /// downgraded. A URL without a port means port 80, as it does to every other client.
    static func omlxURLAddress(
        environment: [String: String]
    ) -> Result<(host: String, port: Int)?, LaunchError> {
        guard let raw = nonEmpty(environment["OMLX_URL"]) else { return .success(nil) }
        guard let parsed = URLComponents(string: raw), let scheme = parsed.scheme?.lowercased(),
            let host = parsed.url.flatMap(LoopbackPolicy.writtenHost)
        else {
            // Silently falling back to the default would point us at a different server than
            // the operator asked for, which is the failure class this type exists to prevent.
            return .failure(.unusableAddress(detail: "OMLX_URL must be http://host:port, and it does not have that form."))
        }
        guard scheme == "http" else {
            return .failure(.unusableAddress(detail: """
                OMLX_URL must be http://host:port — omlx launch connects over plain http and \
                cannot be told otherwise, and this is \(scheme == "https" ? "https" : "another scheme")
                """))
        }
        // Named, not repeated: each of these can hold a password or a token.
        let extras = [
            parsed.user != nil || parsed.password != nil ? "a user name or password" : nil,
            parsed.path.isEmpty || parsed.path == "/" ? nil : "a path",
            parsed.query != nil ? "a query" : nil,
            parsed.fragment != nil ? "a fragment" : nil,
        ].compactMap { $0 }
        guard extras.isEmpty else {
            return .failure(.unusableAddress(detail: """
                OMLX_URL must be http://host:port — omlx launch takes only a host and a port, and \
                this carries more: \(extras.joined(separator: ", "))
                """))
        }
        guard looksLikeHost(host) else {
            return .failure(.unusableAddress(detail: """
                OMLX_URL must be http://host:port, and its host is not a host name or an IP address. \
                It is not shown, because it can hold a password.
                """))
        }
        guard LoopbackPolicy.classify(host) != .nonCanonical else { return .failure(.ambiguousAddress(host: host)) }
        let port = parsed.port ?? 80
        guard (1...65535).contains(port) else {
            return .failure(.unusableAddress(detail: "OMLX_URL's port must be 1-65535, got \(port)"))
        }
        return .success((host: host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), port: port))
    }

    /// `--host` / `--port` for `omlx launch`, carrying `OMLX_URL` where the operator's own flags
    /// leave it open. oMLX does not read `OMLX_URL`, so without these the address this command
    /// checked and the one oMLX connected to were different variables.
    static func omlxLaunchArguments(
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String] {
        guard case .success(let address?) = omlxURLAddress(environment: environment) else { return [] }
        var extra: [String] = []
        if nonEmpty(value(of: "--host", in: arguments)) == nil { extra += ["--host", address.host] }
        if nonEmpty(value(of: "--port", in: arguments)) == nil { extra += ["--port", String(address.port)] }
        return extra
    }

    /// The arguments after `omlx launch claude --settings …`: the operator's, with `extra`
    /// placed before the first `--` (past it, oMLX hands tokens to Claude Code) and after
    /// everything else (argparse keeps the last occurrence, so an empty `--host ""` of theirs
    /// cannot undo the address this command checked).
    static func launchArguments(forwarded: [String], extra: [String]) -> [String] {
        let split = forwarded.firstIndex(of: "--") ?? forwarded.endIndex
        return Array(forwarded[..<split]) + extra + Array(forwarded[split...])
    }

    /// Whether a string is an IPv6 address literal, optionally carrying a zone id.
    ///
    /// Uses the system resolver rather than a regex: getting this wrong in the lenient
    /// direction is what admitted arbitrary hosts in round 1.
    static func isIPv6Literal(_ candidate: String) -> Bool {
        let address = candidate.split(separator: "%", maxSplits: 1).first.map(String.init) ?? ""
        guard !address.isEmpty else { return false }
        var buffer = in6_addr()
        return address.withCString { inet_pton(AF_INET6, $0, &buffer) == 1 }
    }

    /// `/v1/models` under the resolved base, preserving any path the base already has.
    static func modelsEndpoint(base: URL) -> URL {
        base.appendingPathComponent("v1").appendingPathComponent("models")
    }

    /// The oMLX credential, from `--api-key` then `OMLX_TOKEN`.
    ///
    /// No default. The first version fell back to the literal `"omlx"` and asserted it
    /// over whatever oMLX had configured, which broke every authenticated server.
    static func resolveAuthToken(
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AuthToken {
        if let flag = nonEmpty(value(of: "--api-key", in: arguments)) { return .known(flag) }
        // A whitespace-only token is not a credential; treating it as `.known` would
        // assert garbage at the highest precedence *and* suppress the warning that
        // should have fired for not knowing.
        if let env = nonEmpty(environment["OMLX_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return .known(env)
        }
        return .unknown
    }

    /// Value of `flag`, matching oMLX's argparse: **the last occurrence wins**, any
    /// unambiguous prefix counts, and nothing past a `--` delimiter is ours to read.
    ///
    /// The abbreviation handling is not optional politeness. An earlier version
    /// dismissed it in a comment — "the cost of missing one is a preflight against the
    /// wrong port, an error message, not silent misbehavior" — and both halves were
    /// false: oMLX honours `--ho 127.0.0.1` while we did not see it, so a user who
    /// explicitly typed localhost could have the session asserted onto whatever
    /// `OMLX_URL` held, with the preflight happily reaching that remote server.
    static func value(of flag: String, in arguments: [String]) -> String? {
        var found: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" { break }  // everything after belongs to Claude Code

            let (matched, inlineValue) = matchOption(argument)
            if matched == flag {
                // An empty value counts: argparse binds it and keeps the last occurrence.
                // Callers that mean "set" go through `nonEmpty`.
                if let inlineValue {
                    found = inlineValue
                } else if index + 1 < arguments.count, looksLikeValue(arguments[index + 1]) {
                    found = arguments[index + 1]
                    index += 1
                }
            }
            index += 1
        }
        return found
    }

    /// Whether a value-less oMLX flag such as `--cross-session` is given, argparse-style: any
    /// unambiguous prefix counts, and nothing past the `--` separator is oMLX's.
    static func flagPresent(_ flag: String, in arguments: [String]) -> Bool {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" { return false }
            let (matched, inlineValue) = matchOption(argument)
            if matched == flag { return true }
            // Step over the value of an option that takes one, so `--model --cross` style
            // inputs are read the way argparse reads them.
            if let matched, inlineValue == nil, !omlxFlagOptions.contains(matched),
                index + 1 < arguments.count, looksLikeValue(arguments[index + 1])
            {
                index += 1
            }
            index += 1
        }
        return false
    }

    /// Resolves one argv token to the oMLX option it names, argparse-style.
    ///
    /// Returns the canonical option and, for `--opt=value` form, the inline value.
    /// An ambiguous prefix resolves to nothing: argparse errors on those, and quietly
    /// picking one of the candidates would be worse than not reading it.
    static func matchOption(_ token: String) -> (option: String?, inlineValue: String?) {
        guard token.hasPrefix("--"), token != "--" else { return (nil, nil) }
        let body = String(token.dropFirst(2))
        let name: String
        let inline: String?
        if let equals = body.firstIndex(of: "=") {
            name = String(body[body.startIndex..<equals])
            inline = String(body[body.index(after: equals)...])
        } else {
            name = body
            inline = nil
        }
        guard !name.isEmpty else { return (nil, nil) }

        let full = "--" + name
        if omlxOptions.contains(full) { return (full, inline) }

        let candidates = omlxOptions.filter { $0.hasPrefix(full) }
        guard candidates.count == 1 else { return (nil, nil) }  // 0 = not ours, >1 = ambiguous
        return (candidates[0], inline)
    }

    /// Whether a token following a flag is that flag's value rather than the next flag.
    ///
    /// Mirrors argparse's rule, negative numbers included: `--port -1` binds `-1` as the
    /// value, which we then refuse on range. Treating it as "no value given" would
    /// silently fall back to the default port.
    static func looksLikeValue(_ token: String) -> Bool {
        // argparse takes an empty string as a value, not as "no value".
        if token.isEmpty { return true }
        if !token.hasPrefix("-") { return true }
        return token.range(of: #"^-\d+(\.\d+)?$"#, options: .regularExpression) != nil
    }

    // The reader is shared with the MCP server; these are the names this file and its tests use.
    typealias OmlxServerFile = OmlxSettings.Server

    static func readOmlxServerFile(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> OmlxServerFile { OmlxSettings.server(environment: environment) }

    static func parseOmlxServerFile(_ text: String, path: String) -> OmlxServerFile {
        OmlxSettings.server(in: text, path: path)
    }

    static func omlxSettingsPath(environment: [String: String], home: URL, bootstrap: String?) -> URL? {
        OmlxSettings.path(environment: environment, home: home, bootstrap: bootstrap)
    }
}
