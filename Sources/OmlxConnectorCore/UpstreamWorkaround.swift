import Foundation

/// A version of oMLX, ordered the way oMLX numbers its own releases.
///
/// Not semver: `omlx --version` prints things like `0.6.0rc1`, where the
/// pre-release suffix is glued straight onto the last number with no separator.
public struct OmlxVersion: Sendable, Equatable {
    /// Numeric components, left to right. Missing trailing components are zero,
    /// so `0.6` and `0.6.0` are the same version.
    let components: [Int]

    /// Pre-release tag, if the string carried one (`rc1`, `dev2`). A version with
    /// a pre-release sorts *before* the same version without one: `0.6.0rc1` is
    /// what led up to `0.6.0`.
    let preRelease: PreRelease?

    /// oMLX numbers its releases by PEP 440, where `0.8.5.dev1` comes before `0.8.5rc1`.
    struct PreRelease: Sendable, Equatable {
        static let stages = ["dev", "a", "b", "rc"]
        let stage: Int
        let number: Int
    }

    /// Parses a version string, returning nil for anything unrecognizable.
    ///
    /// Nil is a real answer here, not an error. Every caller treats an unreadable
    /// version as "say nothing" — see `UpstreamWorkaround.stalenessNotice`.
    public static func parse(_ raw: String) -> OmlxVersion? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("v") { text.removeFirst() }
        guard !text.isEmpty else { return nil }

        // Split off a trailing alphabetic pre-release tag and its number, e.g. the
        // "rc1" of "0.6.0rc1". Anything before it must be dotted digits.
        var numericPart = text
        var preRelease: PreRelease?
        if let tagStart = text.firstIndex(where: { $0.isLetter }) {
            numericPart = String(text[text.startIndex..<tagStart])
            // `0.8.10.dev2` has a dot before its tag, `0.8.6rc1` has none.
            if numericPart.hasSuffix(".") { numericPart.removeLast() }
            let tag = text[tagStart...]
            let digits = tag.drop { $0.isLetter }
            guard let number = Int(digits),
                let stage = PreRelease.stages.firstIndex(of: String(tag.prefix { $0.isLetter }))
            else { return nil }
            preRelease = PreRelease(stage: stage, number: number)
        }

        let fields = numericPart.split(separator: ".", omittingEmptySubsequences: false)
        guard !fields.isEmpty else { return nil }
        var components: [Int] = []
        for field in fields {
            guard let value = Int(field) else { return nil }
            components.append(value)
        }
        return OmlxVersion(components: components, preRelease: preRelease)
    }

    /// Orders two version strings. Unparseable input compares `.orderedSame`, so a
    /// caller that only asks "is the installed one newer?" stays quiet on garbage.
    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        guard let a = parse(lhs), let b = parse(rhs) else { return .orderedSame }
        return a.compare(to: b)
    }

    func compare(to other: OmlxVersion) -> ComparisonResult {
        // Compare numerically, not as text: "0.10.0" is newer than "0.9.0" even
        // though it sorts earlier as a string. Getting this backwards would go
        // silent for exactly the releases most likely to carry the upstream fix.
        let width = max(components.count, other.components.count)
        for index in 0..<width {
            let mine = index < components.count ? components[index] : 0
            let theirs = index < other.components.count ? other.components[index] : 0
            if mine != theirs { return mine < theirs ? .orderedAscending : .orderedDescending }
        }
        switch (preRelease, other.preRelease) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedDescending   // release is newer than its rc
        case (_, nil): return .orderedAscending
        case let (mine?, theirs?):
            if mine == theirs { return .orderedSame }
            return (mine.stage, mine.number) < (theirs.stage, theirs.number)
                ? .orderedAscending : .orderedDescending
        }
    }
}

/// Why `omlx-claude` exists on top of `omlx launch claude`, and how it announces
/// that the ground may have moved.
///
/// One upstream bug is actually worked around here, and a second is only tracked:
///
/// - [jundot/omlx#2715](https://github.com/jundot/omlx/issues/2715) — **worked
///   around.** The launcher passes `ANTHROPIC_BASE_URL` and friends as environment
///   variables (`integrations/claude.py`, `os.execvpe`), but a settings-file `env`
///   block outranks inherited environment in Claude Code. Anyone whose settings set
///   those keys silently talks to the wrong endpoint. `--settings` outranks both, so
///   re-asserting there wins — except against managed/MDM policy settings, which outrank
///   even command-line arguments (see `LaunchSettings`).
/// - [jundot/omlx#2716](https://github.com/jundot/omlx/issues/2716) — **not fixed
///   here.** An auto-upgraded 1M context window puts a `[1m]` suffix on the model id,
///   after which `CLAUDE_CODE_MAX_CONTEXT_TOKENS` stops applying. This command sets
///   `CLAUDE_CODE_DISABLE_1M_CONTEXT`, which is correct for model ids Claude Code
///   recognizes — and oMLX-served ids never are, so it does not bound those sessions.
///   Claude Code says so itself at launch. Tracked in issue #6; do not describe the
///   key as the fix.
///
/// This command is **not** deleted when those are fixed: it also carries
/// distribution, a preflight that names the fix when no server answers, and a
/// wider settings override than the launcher's four keys. But it should not
/// quietly keep asserting a workaround against a version nobody checked.
///
/// The check deliberately runs backwards from the obvious design. "Has upstream
/// fixed it yet?" would need a fixed-in version constant, and that number does not
/// exist while the bugs are open — someone would have to come back and fill it in,
/// which is the act of remembering this mechanism exists to remove. Recording the
/// version we *did* verify needs no knowledge of the future: it speaks up as soon
/// as the ground moves.
public enum UpstreamWorkaround {

    /// The oMLX release this workaround was last read against, source and all.
    ///
    /// Verified 2026-08-31 against
    /// `/Applications/oMLX.app/Contents/Resources/omlx/integrations/claude.py`
    /// (env assignment at lines 95-159) and `cli.py` (the `launch` separator split
    /// at lines 1446-1455). Bump this only after re-reading those, not merely after
    /// testing that a launch still works.
    ///
    /// 0.6.0rc1 -> 0.6.4 moved nothing that matters here. `integrations/claude.py`
    /// is byte-identical across those five releases, so #2715 and #2716 are both
    /// still live and the settings override is still load-bearing — this bump
    /// records that the ground was checked, not that it shifted. `cli.py` did
    /// change, in one place `launch` reaches: it now splits the `--` forwarding
    /// separator itself instead of leaving it to `parse_known_args`. That is
    /// invisible to address resolution, because neither the old parser nor the new
    /// one reads a flag after `--` as an oMLX option, which is what
    /// `ProbeTarget.resolve` already assumes when it stops there.
    ///
    /// 0.6.4 -> 0.7.0, re-read 2026-10-15 against `~/Developer/omlx` at v0.7.0
    /// (`integrations/claude.py`, `integrations/base.py`, `cli.py` launch_command,
    /// `settings.py` GlobalSettings.load), for PR #7 round 8. Four things moved, each now
    /// mirrored: `ANTHROPIC_MODEL` is set (model-dependent, so reported, not asserted);
    /// `--cross-session` leaves CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC unset in favour of
    /// four granular opt-outs; `useAutoModeDuringPlan:false` is passed as `--settings` only
    /// when the caller passes none, which this launch never does; and the address `launch`
    /// connects to comes from OMLX_HOST / OMLX_PORT and settings.json as well as the flags.
    /// Unchanged: `_scrubbed_env` still removes only the three Python keys, the credential is
    /// still reassigned every launch, and #2715 / #2716 are still open.
    ///
    /// 0.7.0 -> 0.8.10.dev2, read 2027-01-01 in the source at v0.8.10.dev2 (same files). The
    /// integration still passes its configuration as environment variables, so the override is
    /// still needed: **#2715 and #2716 were closed on 2026-11-02 by a bot, for having no
    /// activity, and nothing was fixed.** Three things moved, each now mirrored:
    /// `CLAUDE_CODE_AUTO_MODE_SERVER=0` is set; with `tls.enabled` in settings.json `launch`
    /// connects to 127.0.0.1 and ignores the host; and an IPv6 host is bracketed in the URL, so
    /// `--host ::1` now works there too. Not our concern: CLAUDE_CODE_AUTO_COMPACT_WINDOW is
    /// set only between 100k and 1M, and `_scrubbed_env` also removes PYTHONNOUSERSITE.
    public static let lastVerifiedOmlxVersion = "0.8.10.dev2"

    /// The Claude Code with which the rules for its settings were measured (#63). They are not
    /// documented: which `--settings` counts, which value makes it skip a file, where it writes.
    /// Only `scripts/tests/headed/claude-code.test.sh` reads this, and repeats the measurements.
    /// The launcher does not compare it: Claude Code changes so often that the notice would be
    /// there at every launch.
    public static let lastVerifiedClaudeCodeVersion = "2.1.358"

    /// What the launcher should say about the installed oMLX, if anything.
    public enum Staleness: Equatable {
        /// Same as, or older than, the version this was verified against.
        case quiet
        /// Newer — the ground may have moved under the workaround.
        case newerThanVerified(String)
        /// The version could not be read at all. Not the same as "nothing to say":
        /// an unreadable string most likely means the output format changed, which is
        /// itself a reason to go and re-read the integration.
        case unreadable(String)
    }

    /// The recorded decision was that this command keeps existing after upstream lands
    /// its fixes, but must **announce that itself** rather than rely on anyone
    /// remembering. Returning silence for an unparseable version broke that promise at
    /// the one moment it mattered: if `omlx --version` ever prints `omlx 0.7.0` instead
    /// of `0.7.0`, the mechanism would have disabled itself exactly when upstream had
    /// changed something.
    public static func staleness(installedOmlxVersion: String?) -> Staleness {
        guard let raw = installedOmlxVersion, !raw.isEmpty else {
            return .unreadable(
                """
                could not read the installed oMLX version, so this launcher cannot tell \
                whether its settings override is still current. It was last verified \
                against \(lastVerifiedOmlxVersion); re-read integrations/claude.py if \
                anything looks wrong.
                """)
        }
        guard let installed = OmlxVersion.parse(raw) else {
            return .unreadable(
                """
                oMLX reports its version as '\(raw)', which this launcher cannot parse. \
                That usually means the output format changed — which is itself a reason \
                to re-read integrations/claude.py. Last verified against \
                \(lastVerifiedOmlxVersion).
                """)
        }
        guard let verified = OmlxVersion.parse(lastVerifiedOmlxVersion),
            installed.compare(to: verified) == .orderedDescending
        else { return .quiet }
        return .newerThanVerified(notice(installed: raw))
    }

    /// Kept for callers that only want the newer-than case.
    public static func stalenessNotice(installedOmlxVersion: String) -> String? {
        guard case .newerThanVerified(let text) = staleness(installedOmlxVersion: installedOmlxVersion)
        else { return nil }
        return text
    }

    private static func notice(installed installedOmlxVersion: String) -> String {
        """
            note: oMLX \(installedOmlxVersion) is newer than \
            \(lastVerifiedOmlxVersion), which is what this launcher's settings \
            override was last checked against. The launch goes on. If something looks \
            wrong, look for a newer version of this command. What it works around is \
            jundot/omlx#2715 and #2716, which were closed there without a fix.
            """
    }
}
