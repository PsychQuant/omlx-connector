import Foundation
import OmlxConnectorCore

/// Builds the `--settings` payload handed to Claude Code, and reports the keys we
/// cannot safely re-assert.
///
/// ## Why a settings file at all
///
/// `omlx launch claude` sets its configuration as **environment variables** and then
/// `os.execvpe`s Claude Code (`integrations/claude.py:95-159`). Claude Code ranks a
/// settings-file `env` block above inherited environment, so a user whose
/// `~/.claude/settings.json` sets any of those keys silently overrides the launcher —
/// jundot/omlx#2715. `--settings` is a CLI argument, which outranks the user, project
/// and local settings files, so re-asserting a key there wins the fight for that key.
///
/// **It does not outrank everything.** Claude Code's documented precedence puts managed
/// (MDM / policy) settings above command-line arguments. On a managed Mac whose policy
/// sets `env.ANTHROPIC_BASE_URL`, our value loses — #2715 is not worked around, and the
/// loopback gate will have verified an address the session does not use. That population
/// is not hypothetical: #2715's own trigger is "any gateway, proxy, or rate-limiting
/// plugin", which is the fleet-managed setup most likely to also carry policy settings.
/// So the managed sources are read first (`managedGate`): a policy that would take the session
/// off this machine is refused. Of its other keys, those that change what this launch or
/// oMLX sets are named.
///
/// ## Why not simply re-assert all of them
///
/// Twelve-odd variables are set by the launcher, but half of their *values* are
/// computed by oMLX from state we deliberately do not replicate: the chosen model
/// (`ANTHROPIC_DEFAULT_*_MODEL`, `CLAUDE_CODE_SUBAGENT_MODEL`), that model's
/// advertised window (`CLAUDE_CODE_MAX_CONTEXT_TOKENS`,
/// `CLAUDE_CODE_AUTO_COMPACT_WINDOW`), and — unless the operator hands it to us — the
/// configured API key.
///
/// Reproducing those would mean reimplementing oMLX's model selection here, and that
/// knowledge moves; it is the reason this launcher execs `omlx launch claude` instead
/// of talking to Claude Code directly. So the split is:
///
/// - **Override** what we can determine independently and correctly.
/// - **Detect and report** the rest, when the user's own settings would shadow it.
///
/// Silence on a key we cannot control is worse than a warning about it.
enum LaunchSettings {

    /// Keys we re-assert, with values we can compute without knowing which model oMLX
    /// will end up serving.
    ///
    /// Mirrors `integrations/claude.py` as of oMLX 0.8.10.dev2 — see
    /// `UpstreamWorkaround.lastVerifiedOmlxVersion`, which is what tells you when this
    /// list is worth re-reading.
    ///
    /// `inheritedEnv` is what would apply without us — the user scopes over the process
    /// environment — and is read only for the proxy bypass, which extends it rather than
    /// replacing it.
    static func overrides(
        baseURL: String, authToken: ProbeTarget.AuthToken,
        crossSession: Bool = false, inheritedEnv: [String: Any] = [:]
    ) -> [String: String] {
        var env = [
            // The ones the launcher sets and settings.json most often shadows.
            "ANTHROPIC_BASE_URL": baseURL,
            "ANTHROPIC_API_KEY": "",

            // Fixed by the launcher regardless of model. Each is a real hazard if a
            // user's settings shadow it: a normal API_TIMEOUT_MS aborts local
            // inference mid-generation, since a cold model load alone can outlast it.
            "API_TIMEOUT_MS": "3000000",
            "CLAUDE_CODE_ATTRIBUTION_HEADER": "0",
            // oMLX 0.8: in auto mode Claude Code can ask the server to review actions, and a
            // local server cannot. Claude Code 2.1.345 and later ignore the "0" from
            // 2027-02-16 on.
            "CLAUDE_CODE_AUTO_MODE_SERVER": "0",

            // Ours, not the launcher's. Correct for model IDs Claude Code recognizes;
            // inert for the ones oMLX serves, which are never recognized — so it does
            // NOT bound an oMLX session, and nothing here should be read as fixing
            // jundot/omlx#2716. Kept because it costs nothing and is right if a model
            // ever is recognized. Tracked in issue #6.
            "CLAUDE_CODE_DISABLE_1M_CONTEXT": "1",
        ]

        // Only assert the credential when the operator gave us one. oMLX otherwise
        // computes it from its own configuration, and a guess here replaces a working
        // credential with a broken one on every authenticated server.
        if case .known(let token) = authToken {
            env["ANTHROPIC_AUTH_TOKEN"] = token
        }

        // Asserted off. Any one of these sends the session to a cloud provider and ignores
        // ANTHROPIC_BASE_URL, so the loopback check would describe nothing the session does.
        // oMLX passes them through from the environment untouched.
        for key in providerSwitches { env[key] = "0" }

        // oMLX's two branches, mirrored (round 7, C). Without --cross-session it disables all
        // non-essential traffic. With it, it leaves that key UNSET — cross-session messaging
        // needs the traffic — and opts out of four services one by one instead. The key is
        // read for set-ness, so "0" would still disable: absent is the only way to match.
        if crossSession {
            for key in ["DISABLE_AUTOUPDATER", "DISABLE_ERROR_REPORTING", "DISABLE_FEEDBACK_COMMAND",
                        "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY"] {
                env[key] = "1"
            }
        } else {
            env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        }

        // The session is plaintext http to loopback. An HTTP(S)_PROXY from the shell or a
        // settings file would route it through the proxy — off the machine — unless loopback
        // is exempt. Both spellings, since clients disagree on which they read.
        env.merge(loopbackBypass(baseURL: baseURL, inherited: inheritedEnv)) { _, bypass in bypass }

        return env
    }

    static let proxyBypassKeys = ["NO_PROXY", "no_proxy"]

    /// Both variables: what the user exempts in each already, with loopback and the host in use
    /// added. One that is not set starts from the other, so that setting it hides nothing.
    static func loopbackBypass(baseURL: String, inherited: [String: Any]) -> [String: String] {
        let existing = proxyBypassKeys.map { bypassEntries(inherited[$0]) }
        let values = zip(existing, existing.reversed()).map { own, other -> String in
            var all = own.isEmpty ? other : own
            if all.contains("*") { return "*" }  // curl knows it only when it stands alone
            for name in ["127.0.0.1", "localhost", "::1", bareHost(ofURL: baseURL)]
            where !name.isEmpty && !all.contains(where: { $0.lowercased() == name }) {
                all.append(name)
            }
            return all.joined(separator: ",")
        }
        return Dictionary(uniqueKeysWithValues: zip(proxyBypassKeys, values))
    }

    /// Whether a `NO_PROXY` value surely exempts `host`: by an exact entry or `*`, which Claude
    /// Code 2.1.358 honours inside a list as well (measured). Ranges and suffixes do not count.
    static func bypassCovers(_ value: Any?, host: String) -> Bool {
        bypassEntries(value).contains { $0 == "*" || $0.lowercased() == host }
    }

    /// Claude Code takes commas and spaces between the entries.
    private static func bypassEntries(_ value: Any?) -> [String] {
        (value as? String ?? "").split { $0 == "," || $0.isWhitespace }.map(String.init)
    }

    static func bareHost(ofURL url: String) -> String {
        (URLComponents(string: url)?.host ?? "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
    }

    /// Claude Code's provider switches, from its env-var documentation (checked 2027-01-01).
    /// Each is an ordinary on/off variable: `0` turns it off.
    static let providerSwitches = [
        "CLAUDE_CODE_USE_ANTHROPIC_AWS",
        "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD",
        "CLAUDE_CODE_USE_BEDROCK",
        "CLAUDE_CODE_USE_FOUNDRY",
        "CLAUDE_CODE_USE_MANTLE",
        "CLAUDE_CODE_USE_VERTEX",
    ]

    /// Variables taken out of the environment before the exec, since oMLX passes on what it
    /// finds. With `CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST` set, which a host such as Claude
    /// Desktop does for the sessions it starts, Claude Code ignores the base URL and the
    /// provider switches in settings. The `"0"`s in our `--settings` would then do nothing and
    /// an inherited switch would take the session to a cloud provider.
    ///
    /// `ANTHROPIC_UNIX_SOCKET` sends every request to a local socket, whatever the base URL is.
    /// Measured with Claude Code 2.1.358: it works only from the environment, and a value in
    /// `--settings` does not undo it.
    static let environmentKeysToRemove =
        ["CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST", "ANTHROPIC_UNIX_SOCKET"] + providerSwitches

    /// Whether a provider switch's value turns it on — anything not recognisably off.
    ///
    /// Claude Code accepts a short list of truthy spellings, so this refuses some values it
    /// would ignore (`"2"`). The other direction is the one that matters: a value read as off
    /// here and on there is a session this command let through to a cloud provider.
    static func providerSwitchIsOn(_ value: Any) -> Bool {
        if let text = value as? String {
            let off: Set<String> = ["", "0", "false", "no", "off"]
            return !off.contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        if let number = value as? NSNumber { return number.doubleValue != 0 }
        return true
    }

    /// Keys whose value decides where a session goes. A repeat of one of these is read
    /// differently by JSONSerialization (first wins) and Claude Code (last wins); a repeat of
    /// anything else cannot move the endpoint.
    static let endpointKeys: Set<String> = Set(["env", "ANTHROPIC_BASE_URL"] + providerSwitches + proxyBypassKeys)

    /// Settings files that exist, hold something, and that this command cannot parse into an
    /// object.
    ///
    /// The loaders skip such a file, and the verdicts then judge the others as if it were not
    /// there. But "this command cannot parse it" is not "Claude Code cannot": measured
    /// 2026-10-15, a lone surrogate escape anywhere in the file, nesting past ~512 levels, or a
    /// number such as `1e400` makes JSONSerialization reject a file that JSON.parse reads —
    /// remote ANTHROPIC_BASE_URL and all. Empty and blank files are left out: neither parser
    /// gets anything from them.
    static func unparseableSettingsFiles(paths: [URL]) -> [String] {
        paths.compactMap { path in
            // Absent or unreadable: Claude Code runs as the same user and cannot read it either.
            guard let data = try? Data(contentsOf: path) else { return nil }
            if let text = String(data: data, encoding: .utf8),
                text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return nil
            }
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                hasReadableEnv(parsed), !hasTrailingComma(String(decoding: data, as: UTF8.self))
            else { return path.path }
            return nil
        }
    }

    /// An `env` that is not an object would hide the one of a lower source when they are merged.
    static func hasReadableEnv(_ settings: [String: Any]) -> Bool {
        settings["env"] == nil || settings["env"] is [String: Any]
    }

    /// Provider switches a managed policy turns on. Managed settings outrank ours, so the
    /// `"0"` this launch asserts loses to them.
    static func managedProviderSwitchesOn(managedSettings: [String: Any]) -> [String] {
        let env = managedSettings["env"] as? [String: Any] ?? [:]
        return providerSwitches.filter { env[$0].map(providerSwitchIsOn) ?? false }
    }

    /// Keys the launcher sets whose values depend on oMLX's model selection, which we
    /// do not replicate. If the user's own settings define one of these, oMLX loses
    /// and we cannot win it back on their behalf.
    static let modelDependentKeys = [
        "ANTHROPIC_MODEL",  // set by oMLX 0.7.0 whenever a model is chosen
        "ANTHROPIC_DEFAULT_OPUS_MODEL",
        "ANTHROPIC_DEFAULT_SONNET_MODEL",
        "ANTHROPIC_DEFAULT_HAIKU_MODEL",
        "CLAUDE_CODE_SUBAGENT_MODEL",
        "CLAUDE_CODE_MAX_CONTEXT_TOKENS",
        "CLAUDE_CODE_AUTO_COMPACT_WINDOW",
    ]

    /// Every key we decline to assert for this launch — the model-dependent set, plus
    /// the credential when the operator did not supply one.
    static func reportableKeys(authToken: ProbeTarget.AuthToken) -> [String] {
        var keys = modelDependentKeys
        if authToken == .unknown { keys.append("ANTHROPIC_AUTH_TOKEN") }
        return keys
    }

    /// Reportable keys present in the user's settings, sorted.
    ///
    /// These are named, not fixed. Naming them is the whole value: the failures they
    /// cause otherwise — a context window that disagrees with the server, a tier
    /// pointing at a model that is not loaded, a 401 from an authenticated server —
    /// surface far from their cause.
    static func unwinnableConflicts(
        userSettings: [String: Any], authToken: ProbeTarget.AuthToken
    ) -> [String] {
        guard let env = userSettings["env"] as? [String: Any] else { return [] }
        return reportableKeys(authToken: authToken).filter { env[$0] != nil }.sorted()
    }

    /// Whether the operator has explicitly asked for auto mode back.
    ///
    /// Accepts **only** the literal `1`, the same rule `LoopbackPolicy.allowsRemote` applies,
    /// for a related reason: a lenient parse silently restores the mode this launch exists to
    /// turn off, and the consequence shows up as the local model acting unreviewed rather
    /// than as an error anyone can trace back to a stray `true`.
    static func autoModeOptIn(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["OMLX_ALLOW_AUTO_MODE"] == "1"
    }

    /// The option tokens Claude Code itself will parse, in the order it sees them.
    ///
    /// `omlx launch` splits its argv at the first `--` **before** argparse runs and forwards
    /// the tail to Claude Code unchanged; tokens before the separator that oMLX does not
    /// recognise are forwarded too, ahead of that tail (oMLX 0.7.0 `cli.py`). So the argv
    /// Claude Code receives is: the pre-separator tokens oMLX did not consume, then every
    /// post-separator token. Claude Code stops reading options at *its* first `--`, which is
    /// the second one in what the operator typed.
    ///
    /// Until round 8 both scanners stopped at the operator's first `--`, which is exactly
    /// where oMLX starts handing tokens to Claude Code — so `omlx-claude -- --settings '{…}'`
    /// displaced the override with no refusal and no notice (round-7 A2, #11 FU-4).
    static func claudeCodeOptionTokens(forwarded arguments: [String]) -> [String] {
        var beforeSeparator: [String] = []
        var afterSeparator: [String] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "--" {
                afterSeparator = Array(arguments[(index + 1)...])
                break
            }
            let (option, inlineValue) = ProbeTarget.matchOption(argument)
            if let option {
                // oMLX consumes its own option, and its value unless it is a flag or inline.
                if inlineValue == nil, !ProbeTarget.omlxFlagOptions.contains(option),
                    index + 1 < arguments.count, ProbeTarget.looksLikeValue(arguments[index + 1])
                {
                    index += 1
                }
            } else {
                beforeSeparator.append(argument)
            }
            index += 1
        }
        let claudeArgv = beforeSeparator + afterSeparator
        if let end = claudeArgv.firstIndex(of: "--") { return Array(claudeArgv[..<end]) }
        return claudeArgv
    }

    /// Whether the forwarded arguments ask for auto mode outright.
    ///
    /// `disableAutoMode` downgrades such a session to `default` without saying so, and an
    /// overridden deliberate choice is exactly what this launcher names elsewhere rather than
    /// swallowing (`unwinnableConflicts`, `managedConflicts`).
    ///
    /// **`ProbeTarget.value` cannot be reused here**, though it looks like the right tool.
    /// It resolves tokens through `matchOption`, which only recognizes `omlxOptions`;
    /// `--permission-mode` belongs to Claude Code, so that scanner would return nil for it
    /// forever — a detector that can never fire. It scans `claudeCodeOptionTokens`: accept the
    /// `=` form, last occurrence wins. Matching is exact, because Claude Code's parser does
    /// not take argparse-style prefixes and inventing that would report a flag the operator
    /// never passed.
    static func deliberateAutoModeRequested(arguments forwarded: [String]) -> Bool {
        let arguments = claudeCodeOptionTokens(forwarded: forwarded)
        var requested = false
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]

            if argument == "--permission-mode", index + 1 < arguments.count {
                requested = arguments[index + 1] == "auto"
                index += 1
            } else if argument.hasPrefix("--permission-mode=") {
                requested = argument.dropFirst("--permission-mode=".count) == "auto"
            }
            index += 1
        }
        return requested
    }

    /// What a `--settings` in the forwarded arguments does to ours.
    ///
    /// **Last one wins, and the earlier is discarded rather than merged.** Measured against
    /// Claude Code 2.1.252 with a nonexistent path as a marker for "this was consumed":
    /// `--settings '{}' --settings /nope.json` errors, `--settings /nope.json --settings '{}'`
    /// does not. `main.swift` puts ours first and the operator's argv after, so theirs replaces
    /// the **entire** payload.
    ///
    /// For every key that theirs leaves out, Claude Code then asks its other settings. Rounds 7
    /// and 8 tried to read those too, and each review found one more place: the project's files,
    /// `CLAUDE_CONFIG_DIR`, the root of the repository. So this no longer looks. Theirs has to
    /// set each key that decides where the session goes, and is refused when one is missing.
    enum ForwardedSettingsVerdict: Equatable {
        /// The operator passed none. Ours stands.
        case absent
        /// Theirs replaces ours, and keeps the session at the address that was checked or on
        /// this machine.
        case displaces(value: String)
        /// Theirs sets an `ANTHROPIC_BASE_URL` on another machine.
        case refuse(host: String)
        /// Theirs holds something that this launcher and Claude Code could read differently, such
        /// as a key that appears twice, or that could make Claude Code skip the file.
        case refuseUnusable(reason: String)
        /// Theirs turns on a provider switch.
        case refuseProvider(keys: [String])
        /// Theirs leaves out keys that decide where the session goes. `example` is JSON that
        /// sets them.
        case incomplete(missing: [String], example: String)
        /// Theirs could not be read or parsed.
        case unreadable(value: String, reason: String)
    }

    /// What the launcher does about a verdict. Kept here rather than in `main.swift` because
    /// that file has no unit tests, and the choice between refusing and launching is the part
    /// worth pinning.
    enum ForwardedSettingsOutcome: Equatable {
        case silent
        case notice(String)
        case refuse(LaunchError)
    }

    static func forwardedSettingsOutcome(_ verdict: ForwardedSettingsVerdict) -> ForwardedSettingsOutcome {
        switch verdict {
        case .absent:
            return .silent
        case .displaces(let value):
            return .notice(forwardedSettingsNotice(value: value))
        case .refuse(let host):
            return .refuse(.forwardedSettingsRefused(host: host))
        case .refuseUnusable(let reason):
            return .refuse(.forwardedSettingsUnusable(reason: reason))
        case .refuseProvider(let keys):
            return .refuse(.forwardedProviderRefused(keys: keys))
        case .incomplete(let missing, let example):
            return .refuse(.forwardedSettingsIncomplete(missing: missing, example: example))
        case .unreadable(let value, let reason):
            return .refuse(.forwardedSettingsUnreadable(value: displayValue(value), reason: reason))
        }
    }

    /// How a forwarded `--settings` value may appear in output. Inline JSON can carry a
    /// credential (`ANTHROPIC_AUTH_TOKEN`), and the notice used to print it verbatim to stderr,
    /// where it reaches scrollback and pasted bug reports. A path is not a secret.
    static func displayValue(_ value: String) -> String {
        guard value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") else { return value }
        return "inline JSON (\(value.count) characters, not shown: it can carry credentials)"
    }

    /// What a raw `ANTHROPIC_BASE_URL` points at, judged so that this launcher and Claude Code
    /// cannot disagree.
    ///
    /// Claude Code parses the value with the WHATWG URL parser; Foundation's `URLComponents`
    /// does not. Round 7 measured spellings where the two differ — `http://evil.com\@127.0.0.1/`
    /// is 127.0.0.1 to Foundation and evil.com to WHATWG, and a leading space or a missing
    /// slash gives Foundation no host at all while WHATWG repairs it to a remote one. The old
    /// checks treated "no host" as "nothing to object to", which is fail-open.
    ///
    /// So anything outside the plain `http(s)://host[:port][/path]` shape is **unusable**, not
    /// judged: whitespace, control characters, a backslash, userinfo, another scheme, no
    /// readable host, or one that does not look like a host (`name%40host`). That rejects some strings WHATWG would accept; the cost is a refusal
    /// with a reason, the alternative is content leaving the machine.
    enum BaseURLJudgement: Equatable {
        case loopback
        case notLoopback(host: String)
        case unusable(reason: String)
    }

    static func judgeBaseURL(_ raw: String) -> BaseURLJudgement {
        if raw.isEmpty { return .unusable(reason: "it is empty") }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        if raw.unicodeScalars.contains(where: forbidden.contains) {
            return .unusable(reason: "it contains whitespace or a control character")
        }
        if raw.contains("\\") { return .unusable(reason: "it contains a backslash") }

        let lowered = raw.lowercased()
        let schemeLength: Int
        if lowered.hasPrefix("http://") {
            schemeLength = "http://".count
        } else if lowered.hasPrefix("https://") {
            schemeLength = "https://".count
        } else {
            return .unusable(reason: "it is not an http:// or https:// URL")
        }
        let authority = raw.dropFirst(schemeLength).prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        if authority.contains("@") { return .unusable(reason: "it carries a user name or password") }

        guard let url = URL(string: raw), let host = LoopbackPolicy.writtenHost(of: url) else {
            return .unusable(reason: "no host could be read from it")
        }
        // A message names the host that is not loopback, and `name%40host` can hold a password.
        guard ProbeTarget.looksLikeHost(host) else {
            return .unusable(reason: "its host is not a host name or an IP address")
        }
        return LoopbackPolicy.classify(host) == .loopback ? .loopback : .notLoopback(host: host)
    }

    /// A comma before a closing bracket: JSONSerialization lets it pass, and neither JSON.parse
    /// nor Python's json does.
    static func hasTrailingComma(_ text: String) -> Bool {
        text.replacingOccurrences(of: #""(\\.|[^"\\])*""#, with: "0", options: .regularExpression)
            .range(of: #",\s*[}\]]"#, options: .regularExpression) != nil
    }

    /// Object keys that appear more than once in the same JSON object, decoded.
    ///
    /// `JSONSerialization` keeps the **first** of two equal keys; JavaScript's `JSON.parse`,
    /// which Claude Code uses, keeps the **last**. Measured in round 7: a forwarded file with two
    /// `ANTHROPIC_BASE_URL`s was judged loopback here and connected remote there. Keys are
    /// decoded before comparison, so `"ANTHROPIC_BASE_URL"` is the same key.
    static func duplicateKeys(inJSON text: String) -> [String] {
        struct Container { var isObject: Bool; var keys: Set<String> }
        var stack: [Container] = []
        var duplicates = Set<String>()
        var expectingKey = false
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            switch scalars[index] {
            case "{":
                stack.append(Container(isObject: true, keys: []))
                expectingKey = true
            case "[":
                stack.append(Container(isObject: false, keys: []))
                expectingKey = false
            case "}", "]":
                if !stack.isEmpty { stack.removeLast() }
                expectingKey = false
            case ",":
                expectingKey = stack.last?.isObject ?? false
            case ":":
                expectingKey = false
            case "\"":
                var end = index + 1
                var escaped = false
                while end < scalars.count {
                    let scalar = scalars[end]
                    if escaped {
                        escaped = false
                    } else if scalar == "\\" {
                        escaped = true
                    } else if scalar == "\"" {
                        break
                    }
                    end += 1
                }
                if expectingKey, !stack.isEmpty, end < scalars.count {
                    var token = String.UnicodeScalarView()
                    token.append(contentsOf: scalars[index...end])
                    if let key = try? JSONSerialization.jsonObject(
                        with: Data(String(token).utf8), options: .fragmentsAllowed) as? String
                    {
                        if stack[stack.count - 1].keys.contains(key) {
                            duplicates.insert(key)
                        } else {
                            stack[stack.count - 1].keys.insert(key)
                        }
                    }
                }
                expectingKey = false
                index = end
            default:
                break
            }
            index += 1
        }
        return duplicates.sorted()
    }

    /// The last `--settings` value in the forwarded arguments, or nil.
    ///
    /// Matching is **exact**, for the reason `deliberateAutoModeRequested` already records:
    /// `--settings` belongs to Claude Code, whose parser takes no argparse-style prefixes, so
    /// accepting `--sett` would report a flag nobody passed. Scans `claudeCodeOptionTokens` —
    /// the argv Claude Code actually receives, including what follows oMLX's `--`; last
    /// occurrence wins, which mirrors what Claude Code itself does.
    static func forwardedSettingsValue(arguments forwarded: [String]) -> String? {
        let arguments = claudeCodeOptionTokens(forwarded: forwarded)
        var found: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]

            if argument == "--settings", index + 1 < arguments.count {
                found = arguments[index + 1]
                index += 1
            } else if argument.hasPrefix("--settings=") {
                found = String(argument.dropFirst("--settings=".count))
            }
            index += 1
        }
        return found
    }

    /// Judge a forwarded `--settings`. `baseURL` is the address this launch has checked, and
    /// `managedAddress` the one that managed settings name, which wins over theirs.
    /// `readFile` is injected so this stays testable without touching the filesystem.
    static func forwardedSettingsVerdict(
        arguments: [String],
        baseURL: String,
        managedAddress: String? = nil,
        readFile: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }
    ) -> ForwardedSettingsVerdict {
        guard let value = forwardedSettingsValue(arguments: arguments) else { return .absent }

        // `--settings` takes either a literal JSON object or a path to one. Distinguish the
        // same way Claude Code's error message implies: a leading `{` is the literal form.
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        if trimmed.hasPrefix("{") {
            text = trimmed
        } else if let contents = readFile(value) {
            text = contents
        } else {
            return .unreadable(value: value, reason: "no such file, or it could not be read")
        }

        let duplicates = duplicateKeys(inJSON: text)
        if !duplicates.isEmpty {
            return .refuseUnusable(reason: """
                it repeats the key \(duplicates.joined(separator: ", ")), and this command keeps \
                the first value while Claude Code keeps the last
                """)
        }
        guard let data = text.data(using: .utf8),
            let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return .unreadable(value: value, reason: "not a JSON object")
        }
        if hasTrailingComma(text) {
            return .refuseUnusable(reason: "it has a comma before a closing bracket")
        }
        let env = parsed["env"] as? [String: Any] ?? [:]

        var address = baseURL
        if let rawValue = env["ANTHROPIC_BASE_URL"] {
            guard let raw = rawValue as? String else {
                return .refuseUnusable(reason: "its ANTHROPIC_BASE_URL is not a string")
            }
            switch judgeBaseURL(raw) {
            case .loopback:
                break
            case .notLoopback(let host):
                // With OMLX_ALLOW_REMOTE=1 the checked address can be another machine.
                guard raw == baseURL else { return .refuse(host: host) }
            case .unusable(let reason):
                return .refuseUnusable(reason: "its ANTHROPIC_BASE_URL cannot be checked: \(reason)")
            }
            address = raw
        }

        let on = providerSwitches.filter { env[$0].map(providerSwitchIsOn) ?? false }
        if !on.isEmpty { return .refuseProvider(keys: on) }

        // Measured with Claude Code 2.1.358: one value of the wrong type outside `env`, such as
        // `"cleanupPeriodDays": "30"`, makes it skip the whole file, and the session took its
        // address from the user's settings. Inside `env` a wrong type does no such thing. What
        // this launch writes itself is known to be accepted, and so is a `$schema` in text.
        func encoded(_ value: Any) -> Data? {  // as an NSNumber, 0 equals false
            try? JSONSerialization.data(withJSONObject: [value])
        }
        let ours = settingsPayload(baseURL: baseURL, authToken: .unknown, environment: [:])
        let others = parsed.filter { key, value in
            switch key {
            case "env": return false
            case "$schema": return !(value is String)
            default: return ours[key].map { encoded(value) != encoded($0) } ?? true
            }
        }.keys.sorted()
        if !others.isEmpty {
            return .refuseUnusable(reason: """
                it sets \(others.joined(separator: ", ")) next to "env". Claude Code skips the \
                whole file, the address included, when it does not accept one such value, and \
                this command cannot tell which values it accepts. Put those keys in your user or \
                project settings, and leave out --settings when nothing else is left
                """)
        }

        address = managedAddress ?? address
        let host = bareHost(ofURL: address)
        let missing = forwardedKeysRequired.filter {
            proxyBypassKeys.contains($0) ? !bypassCovers(env[$0], host: host) : env[$0] == nil
        }
        guard missing.isEmpty else {
            let wanted = overrides(baseURL: address, authToken: .unknown, inheritedEnv: env)
                .filter { missing.contains($0.key) }
            let json = try? JSONSerialization.data(
                withJSONObject: ["env": wanted], options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
            return .incomplete(missing: missing, example: json.map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
        return .displaces(value: value)
    }

    /// What to say about a forwarded `--settings` that displaces ours and keeps the session where
    /// the check looked. It names what is lost, not the keys that the file had to set.
    static func forwardedSettingsNotice(value: String) -> String {
        let lost = overrideKeyNames.filter { !forwardedKeysRequired.contains($0) }
        return """
            a --settings you passed replaces this launch's own: Claude Code reads only the last \
            one and does not merge them. Unless yours sets them, these are lost: \
            \(lost.joined(separator: ", ")), a key in OMLX_TOKEN, which oMLX does not \
            read, and one in --api-key when your other settings name another. Value: \
            \(displayValue(value))
            """
    }

    /// What a forwarded `--settings` has to set in `env`: everything that decides the destination.
    static let forwardedKeysRequired = ["ANTHROPIC_BASE_URL"] + providerSwitches + proxyBypassKeys

    /// The keys a forwarded `--settings` would displace. Derived from the real payload rather
    /// than hand-listed, so a key added to `overrides` cannot go unnamed here.
    static var overrideKeyNames: [String] {
        // From the whole payload, not just `env`: the top-level keys (disableAutoMode,
        // useAutoModeDuringPlan) are displaced along with the rest.
        let payload = settingsPayload(
            baseURL: "http://127.0.0.1:8000", authToken: .unknown, environment: [:])
        let env = payload["env"] as? [String: String] ?? [:]
        return (Array(env.keys) + payload.keys.filter { $0 != "env" }).sorted()
    }

    /// What would apply without us: the user's settings outrank the process environment.
    static func inheritedEnv(
        environment: [String: String] = ProcessInfo.processInfo.environment, userEnv: [String: Any]
    ) -> [String: Any] {
        (environment as [String: Any]).merging(userEnv) { _, user in user }
    }

    /// Everything the `--settings` argument asserts, `env` being one member of it.
    ///
    /// This used to *be* the `env` dictionary, and that shape was the defect behind #11:
    /// `disableAutoMode` is a top-level settings key rather than an environment variable, so
    /// there was nowhere to put it — and nowhere for any other non-`env` setting either.
    ///
    /// It also adds a third category to the split described at the top of this file. Besides
    /// keys we override and keys we only report, there are now keys we set *on the operator's
    /// behalf*: defaults that are right for a local model driving the session, which the
    /// operator can take back explicitly.
    static func settingsPayload(
        baseURL: String,
        authToken: ProbeTarget.AuthToken,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userEnv: [String: Any] = [:],
        crossSession: Bool = false
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "env": overrides(baseURL: baseURL, authToken: authToken,
                             crossSession: crossSession,
                             inheritedEnv: inheritedEnv(environment: environment, userEnv: userEnv)),
            // oMLX 0.7.0 passes this only when the caller passes no --settings, and this
            // launch always passes one. Local prefill can outlast the plan classifier's
            // deadline, so planning keeps manual approval.
            "useAutoModeDuringPlan": false,
        ]

        // Auto mode hands review to a classifier on the assumption that the acting model is
        // a hosted one. This command replaces the acting model, so the assumption does not
        // hold and the launch turns it off — unless the operator says otherwise.
        if !autoModeOptIn(environment: environment) {
            payload["disableAutoMode"] = "disable"
        }

        return payload
    }

    /// The `--settings` JSON value. Claude Code accepts a literal JSON string here, so
    /// nothing is written to disk and the user's own config is never touched.
    static func settingsJSON(
        baseURL: String,
        authToken: ProbeTarget.AuthToken,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userEnv: [String: Any] = [:],
        crossSession: Bool = false
    ) throws -> String {
        let payload = settingsPayload(
            baseURL: baseURL, authToken: authToken, environment: environment,
            userEnv: userEnv, crossSession: crossSession)
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard let text = String(data: data, encoding: .utf8) else {
            throw LaunchError.settingsEncodingFailed
        }
        return text
    }

    /// Claude Code's folder for the user's settings.
    static func userConfigDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let directory = ProbeTarget.nonEmpty(environment["CLAUDE_CONFIG_DIR"]) {
            return URL(fileURLWithPath: directory)
        }
        let home = ProbeTarget.nonEmpty(environment["HOME"]) ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(".claude")
    }

    /// Settings files that `--settings` **beats**, weakest first. They are read for two things
    /// only: to name keys that outrank what oMLX passes, and to keep the user's `NO_PROXY`. So
    /// this list does not have to be complete, and no check of the address may rest on it:
    /// Claude Code also reads the root of the repository, for one.
    static func settingsScopePaths(
        userDirectory: URL = userConfigDirectory(),
        workingDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    ) -> [URL] {
        [
            userDirectory.appendingPathComponent("settings.json"),
            workingDirectory.appendingPathComponent(".claude/settings.json"),
            workingDirectory.appendingPathComponent(".claude/settings.local.json"),
        ]
    }

    /// Keys a managed policy sets that we cannot override — **including the ones we
    /// normally win**, which is the whole point of reading this scope separately.
    ///
    /// `ANTHROPIC_BASE_URL` is the one that matters. Four places (this file, README,
    /// CLAUDE.md, and the shipped `--help`) claimed this warning existed while it did not,
    /// and CLAUDE.md spelled out the consequence: on a managed Mac the loopback gate
    /// verifies an address the session does not use. The gate says 127.0.0.1, the session
    /// leaves for the policy endpoint, and the bearer token goes with it.
    static func managedConflicts(
        managedSettings: [String: Any], autoModeOptIn: Bool = false, crossSession: Bool = false,
        baseURL: String = "", inherited: [String: Any] = [:]
    ) -> [String] {
        let env = managedSettings["env"] as? [String: Any] ?? [:]
        // From the payload, so that a key added there cannot go unnamed here. One that agrees
        // with us is no conflict. The provider switches are judged by themselves. What
        // --cross-session leaves out counts too: a policy that sets it undoes the flag.
        let ours = overrides(
            baseURL: baseURL, authToken: .unknown, crossSession: crossSession, inheritedEnv: inherited)
        let withoutTheFlag = overrides(baseURL: baseURL, authToken: .unknown)
        let fromEnv = Set(Array(ours.keys) + Array(withoutTheFlag.keys) + reportableKeys(authToken: .unknown))
            .subtracting(providerSwitches)
            .filter { env[$0] != nil && (ours[$0] == nil || env[$0] as? String != ours[$0]) }

        // `disableAutoMode` is **not** an environment variable, so scanning `env` for it
        // would be a check that can never fire — the inert-mechanism shape this repo already
        // shipped once. It sits at the top level of a settings file, and Claude Code
        // documents `permissions.disableAutoMode` as a second accepted spelling; a policy
        // using the one we did not look for would go unnamed.
        //
        // Named only when the policy's value turns auto mode back ON (#11 IS-2): a managed
        // "disable" agrees with this launch, and naming it said we had been overridden when we
        // had not. And not at all under OMLX_ALLOW_AUTO_MODE=1 (IS-3), when this launch
        // asserts no disableAutoMode for policy to override.
        var fromTopLevel: [String] = []
        if let planning = managedSettings["useAutoModeDuringPlan"], planning as? Bool != false {
            fromTopLevel.append("useAutoModeDuringPlan")
        }
        func allowsAutoMode(_ value: Any?) -> Bool {
            guard let value else { return false }
            return (value as? String) != "disable"
        }
        if !autoModeOptIn {
            if allowsAutoMode(managedSettings["disableAutoMode"]) { fromTopLevel.append("disableAutoMode") }
            if let permissions = managedSettings["permissions"] as? [String: Any],
                allowsAutoMode(permissions["disableAutoMode"])
            {
                fromTopLevel.append("permissions.disableAutoMode")
            }
        }

        return (fromEnv + fromTopLevel).sorted()
    }

    /// What to say about keys a managed policy has taken away from us.
    ///
    /// This lives here rather than in `main.swift` for the reason CLAUDE.md gives about that
    /// file: only a run of the whole binary reaches it. The
    /// text is the whole product of this path, so it is the part worth pinning.
    ///
    /// Each sentence after the first is about one kind of key, and appears only when a key of
    /// that kind is named. The address sentence used to fire for any key in a set that also
    /// held the two credentials, so a policy setting only a credential was told its address
    /// might be wrong (#11 IS-1).
    ///
    /// The first sentence makes no claim about who set the value being overridden. It once
    /// said "what this launch asserts", which was never true for the model-dependent keys —
    /// oMLX sets those and this launch asserts nothing for them — long before #11 added a key
    /// (IS-4). The values win over whatever this launch or oMLX passes; that is the claim.
    static func managedConflictNotice(keys: [String]) -> String {
        let named = keys.joined(separator: ", ")
        var text = """
            managed (MDM/policy) settings on this Mac set \(named), which outrank even the \
            --settings this command passes. Those values win over whatever this launch or \
            oMLX passes for them.
            """

        if keys.contains("ANTHROPIC_BASE_URL") {
            text += """
                 The address checked a moment ago may therefore not be the address the \
                session uses. Ask whoever manages this Mac before relying on the loopback \
                guarantee here.
                """
        }
        if keys.contains("ANTHROPIC_AUTH_TOKEN") || keys.contains("ANTHROPIC_API_KEY") {
            text += """
                 The session will present the policy's credential, not the one meant for \
                this oMLX server; if the server rejects it, that is why.
                """
        }

        return text
    }

    /// Whether a managed `ANTHROPIC_BASE_URL` permits launching at all.
    ///
    /// Naming an unwinnable conflict is the right response for most keys. For this one it is
    /// not sufficient, and round 6 said so: the warning fired and the launch proceeded, so
    /// the gate verified 127.0.0.1 while the session left for the policy endpoint with the
    /// bearer token. A warning about the invariant is not the invariant.
    ///
    /// Managed settings cannot be overridden. They can be declined: this command exists so
    /// that content stays on the machine, and launching into a policy that sends it elsewhere
    /// would be doing the opposite while printing a notice about it.
    ///
    /// The address is judged by the same `LoopbackPolicy` the launcher applies to its own
    /// inputs — including the ambiguous case, for the same reason.
    enum ManagedBaseURLVerdict: Equatable {
        case proceed
        case refuse(host: String)
        /// A value this command and Claude Code could read differently (`judgeBaseURL`). The
        /// round-6 version returned `.proceed` whenever Foundation found no host — fail-open on
        /// exactly the spellings WHATWG repairs into a remote address.
        case refuseUnusable(reason: String)
    }

    static func managedBaseURLVerdict(managedSettings: [String: Any]) -> ManagedBaseURLVerdict {
        guard let env = managedSettings["env"] as? [String: Any],
            let rawValue = env["ANTHROPIC_BASE_URL"]
        else { return .proceed }
        guard let raw = rawValue as? String else { return .refuseUnusable(reason: "it is not a string") }

        switch judgeBaseURL(raw) {
        case .loopback: return .proceed
        case .notLoopback(let host): return .refuse(host: host)
        case .unusable(let reason): return .refuseUnusable(reason: reason)
        }
    }

    /// Endpoint keys repeated within one object in any managed settings file. The parse below
    /// keeps the first value and Claude Code keeps the last, so a repeated `env`, base URL or
    /// provider switch in policy is a value this command cannot vouch for. Other repeats cannot
    /// move the session and are not grounds to refuse every launch on the Mac.
    static func managedDuplicateKeys(paths: [URL] = managedScopePaths()) -> [String] {
        let repeated = paths.flatMap { path -> [String] in
            guard let text = try? String(contentsOf: path, encoding: .utf8) else { return [] }
            return duplicateKeys(inJSON: text)
        }
        return Array(Set(repeated.filter(endpointKeys.contains))).sorted()
    }

    /// Merged `env` blocks from every scope, later scopes winning.
    ///
    /// A malformed or missing settings file is skipped rather than fatal: Claude Code
    /// will complain about it itself, and refusing to launch here would just be a
    /// second, less informative complaint.
    static func loadUserSettings(paths: [URL] = settingsScopePaths()) -> [String: Any] {
        var mergedEnv: [String: Any] = [:]
        for path in paths {
            guard let data = try? Data(contentsOf: path),
                let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let env = parsed["env"] as? [String: Any]
            else { continue }
            mergedEnv.merge(env) { _, newer in newer }
        }
        return mergedEnv.isEmpty ? [:] : ["env": mergedEnv]
    }
}

enum LaunchError: LocalizedError, Equatable {
    case settingsEncodingFailed
    case unusableAddress(detail: String)
    case nonLoopbackRefused(host: String, url: String)
    case ambiguousAddress(host: String)
    case managedBaseURLRefused(host: String)
    case managedBaseURLUnusable(reason: String)
    case forwardedSettingsRefused(host: String)
    case forwardedSettingsUnusable(reason: String)
    case forwardedSettingsUnreadable(value: String, reason: String)
    case forwardedSettingsIncomplete(missing: [String], example: String)
    case managedProxyRefused(host: String)
    case managedProviderRefused(keys: [String])
    case managedSettingsUncheckable(reason: String)
    case forwardedProviderRefused(keys: [String])
    case serverUnreachable(url: String)
    case serverRequiresAuth(url: String)
    case credentialRejected(url: String)
    case omlxNotInstalled

    var errorDescription: String? {
        switch self {
        case .settingsEncodingFailed:
            return "could not encode the settings payload"
        case .unusableAddress(let detail):
            return """
                \(detail)
                --host must be a host name or IP (an IPv6 literal may be given bare or
                bracketed); --port must be 1-65535.
                """
        case .nonLoopbackRefused(let host, let url):
            return """
                Refusing to run a session against non-loopback host '\(host)' (\(url)).
                This command exists so that content stays on this machine, and the
                address resolved here is asserted into ANTHROPIC_BASE_URL above every
                settings file you write — so the whole session, and the API token, would
                go there.
                If '\(host)' is a machine you own and you intend that, set
                OMLX_ALLOW_REMOTE=1.
                """
        case .ambiguousAddress(let host):
            // Deliberately does NOT mention OMLX_ALLOW_REMOTE. The old message did, for this
            // case as well as for genuinely remote hosts, and following that advice restored
            // the octal bypass this check exists to close.
            return """
                Refusing '\(host)': it is written in a form that different parsers read
                differently. This one reads it as one address; the system resolver and
                Claude Code's URL parser may read it as another, so content
                would leave for a machine you did not name — and the preflight would report
                success against the machine you meant.
                Write the address in its canonical form (for example 127.0.0.1, not
                0127.0.0.1), and a name with letters outside ASCII in its xn-- form.
                OMLX_ALLOW_REMOTE does not apply here: it means "this other machine is mine",
                which cannot be asserted about an address that names two.
                """
        case .managedBaseURLRefused(let host):
            return """
                Refusing to launch: managed (MDM/policy) settings on this Mac set
                ANTHROPIC_BASE_URL to '\(host)', which is not this machine.
                Managed settings outrank the --settings this command passes, so the session
                would go there — with everything you type and the API token — no matter what
                address was checked a moment ago. This command exists to prevent exactly that,
                so it declines rather than launching and warning.
                Ask whoever manages this Mac to remove that key, or use plain `claude` if you
                intend to talk to the managed endpoint.
                """
        case .managedBaseURLUnusable(let reason):
            return """
                Refusing to launch: managed (MDM/policy) settings on this Mac carry an
                ANTHROPIC_BASE_URL this command cannot check (\(reason)).
                Managed settings outrank the --settings this command passes, so Claude Code
                would decide where the session goes, and this command cannot tell where that is.
                It declines rather than launching unchecked. Ask whoever manages this Mac to
                correct the value.
                """
        case .forwardedSettingsUnusable(let reason):
            return """
                a --settings you passed cannot be checked: \(reason). Claude Code reads only the \
                LAST --settings, and yours comes after this launch's, so it would decide where \
                the session goes. Refusing rather than launching unchecked.
                """
        case .forwardedSettingsUnreadable(let value, let reason):
            return """
                a --settings you passed (\(value)) could not be read: \(reason). Claude Code reads \
                only the LAST --settings and would read this one itself, so the address the \
                session uses was never checked. Refusing rather than launching unchecked.
                """
        case .managedSettingsUncheckable(let reason):
            return """
                Refusing to launch: managed (MDM/policy) settings on this Mac cannot be checked: \
                \(reason). Managed settings outrank the --settings this command passes, so they \
                decide where the session goes, and this command cannot tell where that is. Ask \
                whoever manages this Mac to correct the file.
                """
        case .managedProviderRefused(let keys):
            return """
                Refusing to launch: managed (MDM/policy) settings on this Mac turn on \
                \(keys.joined(separator: ", ")). That sends the session to a cloud provider and \
                ignores ANTHROPIC_BASE_URL, and managed settings outrank the --settings this \
                command passes, so the local model would not be the one answering. Ask whoever \
                manages this Mac, or use plain `claude` if that provider is what you want.
                """
        case .forwardedProviderRefused(let keys):
            return """
                a --settings you passed turns on \(keys.joined(separator: ", ")). That sends the \
                session to a cloud provider and ignores ANTHROPIC_BASE_URL, so the local model \
                would not be the one answering. Refusing. Set the switch to "0" in those settings.
                """
        case .forwardedSettingsIncomplete(let missing, let example):
            return """
                a --settings you passed replaces this launch's own, and it does not set \
                \(missing.joined(separator: ", ")), or sets a NO_PROXY without the server's \
                address. The session could then go to another machine, through your other \
                settings, the environment or a proxy, and this command does not check those \
                places. Refusing. The settings you pass need these values, merged into the "env" \
                that is there:
                \(example)
                """
        case .managedProxyRefused(let host):
            return """
                Refusing to launch: with the managed (MDM/policy) settings on this Mac, the \
                session would use the address '\(host)' and a no_proxy that does not name it. \
                With a proxy set, the session could go to the proxy. Ask whoever manages this \
                Mac to add \(host) to no_proxy. If they do not set no_proxy, it is enough to \
                add it to your own.
                """
        case .forwardedSettingsRefused(let host):
            return """
                a --settings you passed sets ANTHROPIC_BASE_URL to '\(host)', which is not \
                loopback. Claude Code reads only the LAST --settings, and yours comes after \
                this launch's — so it replaces the whole override and the session would talk \
                to that host, while the loopback check this command just ran verified an \
                address the session never uses. Refusing rather than warning: content leaving \
                the machine is the one thing this command exists to prevent. Set it to this \
                launch's own address. Or, if that machine is yours, set OMLX_ALLOW_REMOTE=1 and \
                start this launch with its --host and --port; the address in your settings then \
                has to read http://<host>:<port> with the same two.
                """
        case .serverUnreachable(let url):
            return """
                No oMLX server responding at \(url)
                Start it with: open -a oMLX   (or: omlx start)
                """
        case .serverRequiresAuth(let url):
            return """
                The oMLX server at \(url) refused the request (401).
                It expects an API key. Pass it with --api-key <key>, or set OMLX_TOKEN.
                """
        case .credentialRejected(let url):
            return """
                The oMLX server at \(url) rejected the API key you provided (401).
                Check the value passed to --api-key, or OMLX_TOKEN if that is where it
                came from.
                """
        case .omlxNotInstalled:
            return """
                oMLX is not installed, or `omlx` is not on PATH.
                Install it from https://github.com/jundot/omlx — this command is a
                thin layer over `omlx launch claude` and cannot run without it.
                """
        }
    }
}
