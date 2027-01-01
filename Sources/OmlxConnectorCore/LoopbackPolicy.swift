import Foundation

#if canImport(Darwin)
    import Darwin
#endif

/// Whether content is allowed to leave this machine.
///
/// This is the project's load-bearing invariant, stated in `CLAUDE.md` as the one that
/// cannot regress: the entire premise is that content stays on the hardware you own.
/// It is enforced in code rather than promised in a README, because a privacy property
/// that depends on nobody mis-editing a config file is not a privacy property.
///
/// It lives in the shared library because **both** entry points need it and neither may
/// have its own copy. The MCP server had it; `omlx-claude` shipped without it, and four
/// independent reviewers found that gap in one pass — a second implementation would
/// merely have moved the divergence somewhere harder to see.
public enum LoopbackPolicy {

    /// Whether `host` names this machine.
    ///
    /// ## Two spelling defects, and why the second one is instructive
    ///
    /// The first version ended in `normalized.hasPrefix("127.")` — a **text** test. RFC
    /// 1123 permits a DNS label to begin with a digit, so `127.evil.example` is an
    /// ordinary registrable hostname that satisfied it, demonstrated passing on both
    /// binaries. Its tests could not have caught that: every near-miss fixture broke on
    /// the character right after `127` (`127x.`, `1270.`), so none put a legitimate dot
    /// there.
    ///
    /// The replacement parsed with `inet_pton` — and the doc comment here then claimed
    /// that "address parsing removes the whole class". **It did not.** BSD's `inet_pton`
    /// reads a leading-zero field as decimal while the resolver and Claude Code's URL
    /// parser read it as octal, so `0127.13.37.42` passed as 127.13.37.42 and everything
    /// downstream sent content to 87.13.37.42. One spelling-sensitive parser had been
    /// swapped for another, and the sentence asserting otherwise is what made the second
    /// defect harder to see than the first.
    ///
    /// What holds is narrower and checkable: this machine has **three** spellings here, an
    /// address in 127.0.0.0/8 as four plain decimal numbers, `localhost`, and `::1`. Any
    /// other way to write it is refused with the advice to write it plainly, so the gate
    /// never has to predict which parser runs later. That includes spellings every parser
    /// agrees on (`0:0:0:0:0:0:0:1`, `::ffff:127.0.0.1`): accepting them needs a longer
    /// argument than refusing them, and the plain spelling costs the user nothing.
    ///
    /// **DNS is deliberately not consulted.** Resolving the name would make the answer
    /// depend on a lookup that can differ between this check and the connection that
    /// follows — a TOCTOU the gate cannot win. A name is not this machine unless it is
    /// the literal `localhost`.
    /// What kind of destination `host` names.
    ///
    /// `remote` and `nonCanonical` are deliberately separate, because they call for opposite
    /// advice and conflating them produced a message that walked users into a defect. Round
    /// 6: `--host 0127.0.0.1` was refused as a *non-loopback host*, and the refusal told the
    /// user to set `OMLX_ALLOW_REMOTE=1`. Doing so let it through — restoring the round-4
    /// octal bypass, with a green preflight against the real local server on the way past.
    public enum Verdict: Equatable {
        /// This machine. Proceed.
        case loopback
        /// Another machine, named unambiguously. `OMLX_ALLOW_REMOTE=1` covers this.
        case remote
        /// A spelling that two parsers read differently. **The opt-in does not cover this**,
        /// and that is the whole point: the opt-in means "this other machine is mine", which
        /// the user cannot be asserting here, because they have not named one machine. The
        /// gate would send content wherever the *next* parser decides.
        case nonCanonical
    }

    public static func classify(_ host: String) -> Verdict {
        let text = host.lowercased()
        if text.isEmpty { return .remote }
        if text == "localhost" || text == "::1" || text == "[::1]" { return .loopback }
        if let octets = canonicalIPv4(text) { return octets[0] == 127 ? .loopback : .remote }

        // One balanced pair of brackets is how a URL writes an IPv6 address.
        var bare = text
        if text.hasPrefix("["), text.hasSuffix("]") { bare = String(text.dropFirst().dropLast()) }

        // A zone id (`fe80::1%en0`) belongs to IPv6 only. Cutting at `%` before looking at the
        // address read `127.0.0.1%.evil.invalid`, a name, as 127.0.0.1.
        let parts = bare.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
        if let bytes = ipv6(String(parts[0])), parts.count == 1 || !parts[1].isEmpty {
            return namesThisMachineOrEmbedsAnUnclearIPv4(bytes, text: String(parts[0]))
                ? .nonCanonical : .remote
        }

        // Not an address in plain form. What is left is a name, unless some parser could still
        // take it for an address: `0127.0.0.1`, `127.1`, `0x7f.1`, `127.0.0.1.`, `[127.0.0.1]`.
        let strays = CharacterSet(charactersIn: "[]%:")
        if text.rangeOfCharacter(from: strays) != nil || !text.utf8.allSatisfy({ $0 < 0x80 }) {
            return .nonCanonical  // non-ASCII too: a resolver can map full-width digits to 127.0.0.1
        }
        let undotted = text.hasSuffix(".") ? String(text.dropLast()) : text
        var address = in_addr()
        if undotted == "localhost" || undotted.withCString({ inet_aton($0, &address) }) == 1 {
            return .nonCanonical
        }
        return .remote
    }

    /// Whether `host` names this machine. Retained because both entry points and their tests
    /// ask exactly this; `classify` is for callers that must also explain a refusal.
    public static func isLoopback(_ host: String) -> Bool {
        classify(host) == .loopback
    }

    /// The deliberate opt-out, for the one legitimate case: an oMLX instance on another
    /// machine the operator owns.
    ///
    /// Accepts **only** the literal `1`. A stray `true` or `yes` does not open the door —
    /// this is checked by test, because the failure mode of a lenient parse here is
    /// content silently leaving the machine.
    public static func allowsRemote(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment["OMLX_ALLOW_REMOTE"] == "1"
    }

    /// The host of `url` as it is written there. `URL.host` decodes percent signs and drops
    /// brackets, so a check on it would read `http://127%2E0%2E0%2E1` and `http://[127.0.0.1]`
    /// as the plain 127.0.0.1, while the connection gets the original text (#35).
    public static func writtenHost(of url: URL) -> String? {
        guard let host = url.host(percentEncoded: true), !host.isEmpty else { return nil }
        // Foundation drops the brackets here as well; only the URL text still shows them.
        let text = url.absoluteString
        return text.contains("[" + host + "]") ? "[" + host + "]" : host
    }

    // MARK: - Address parsing

    /// The four octets of `text` if it is four plain decimal numbers, each 0...255, with no
    /// leading zero. Written out rather than left to `inet_pton`, which on BSD takes a leading
    /// zero as decimal while the system resolver and Claude Code's URL parser take it as octal:
    /// `0127.13.37.42` passed here as 127.13.37.42 and everything downstream went to
    /// 87.13.37.42.
    private static func canonicalIPv4(_ text: String) -> [UInt8]? {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 4 else { return nil }
        var octets: [UInt8] = []
        for field in fields {
            guard (1...3).contains(field.utf8.count),
                field.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                field == "0" || field.first != "0",
                let value = UInt8(field)
            else { return nil }
            octets.append(value)
        }
        return octets
    }

    private static func ipv6(_ text: String) -> [UInt8]? {
        var address = in6_addr()
        guard text.withCString({ inet_pton(AF_INET6, $0, &address) }) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    /// Whether an IPv6 address other than the plain `::1` is this machine after all, or holds
    /// an IPv4 address that two parsers could read differently (`::ffff:0127.0.0.1`).
    private static func namesThisMachineOrEmbedsAnUnclearIPv4(_ bytes: [UInt8], text: String) -> Bool {
        if bytes[0..<15].allSatisfy({ $0 == 0 }), bytes[15] == 1 { return true }
        let mapped = bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff
        if mapped, bytes[12] == 127 { return true }
        guard let tail = text.split(separator: ":").last, tail.contains(".") else { return false }
        return canonicalIPv4(String(tail)) == nil
    }
}
