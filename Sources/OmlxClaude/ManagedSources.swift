import Foundation

/// Every managed (policy) source Claude Code reads on this machine, combined the way it
/// combines them — per Claude Code's managed-settings docs, checked 2026-10-15.
///
/// The first version read `managed-settings.json` and stopped. On macOS the docs name two
/// more places a policy can come from, and a policy this command did not read was one it
/// vouched for unseen:
///
/// - **files**: `managed-settings.json`, then every `*.json` in `managed-settings.d/`
///   alphabetically (hidden files skipped). A later file replaces single values; nested
///   blocks such as `env` merge key by key.
/// - **MDM**: the `com.anthropic.claudecode` managed preferences domain, ranked above the
///   files. The docs name the domain, not a path; this reads the store macOS writes managed
///   preferences to, device-wide and per user.
///
/// Sources rank server-managed, then MDM, then files, and by default the highest-ranked
/// source with a policy key is used for most keys ("first-wins") — except `env`, which merges
/// per variable across the admin sources, each variable from the highest-ranked source that
/// sets it. Server-managed settings are not readable from here; the docs say Claude Code does
/// not fetch them when ANTHROPIC_BASE_URL points somewhere other than Anthropic's API, which is
/// what this launch asserts. `--help` says so.
extension LaunchSettings {

    /// Everything the launch decides about managed settings: why it must not go ahead, or what
    /// to tell the user, if anything. They outrank the `--settings` this command passes, so a
    /// policy that would move the session is declined, not warned about.
    static func managedGate(
        baseURL: String,
        inherited: [String: Any],
        hasForwardedSettings: Bool = false,
        autoModeOptIn: Bool = autoModeOptIn(),
        crossSession: Bool = false,
        paths: [URL] = managedScopePaths(),
        preferencePaths: [URL] = managedPreferencePaths()
    ) -> Result<String?, LaunchError> {
        // First that all of it was read: the loader skips what it cannot parse, and Claude
        // Code's parser accepts inputs that this one rejects.
        let unparseable = unparseableSettingsFiles(paths: paths) + unreadableManagedPreferences(paths: preferencePaths)
        if !unparseable.isEmpty {
            return .failure(.managedSettingsUncheckable(reason: """
                \(unparseable.joined(separator: ", ")) may be read by Claude Code in another way \
                than by this command. Look for a comma before a closing bracket, or an "env" \
                that is not an object
                """))
        }
        let repeated = managedDuplicateKeys(paths: paths)
        if !repeated.isEmpty {
            return .failure(.managedSettingsUncheckable(reason: """
                a managed settings file repeats \(repeated.joined(separator: ", ")), and this \
                command keeps the first value while Claude Code keeps the last
                """))
        }
        let settings = loadManagedSettings(paths: paths, preferencePaths: preferencePaths)
        // Claude Code takes the helper from the selected source only, also when it merges them.
        if settings["policyHelper"] != nil {
            return .failure(.managedSettingsUncheckable(reason: """
                they name a policyHelper, a program whose output Claude Code uses as more managed \
                settings, and this command does not run it
                """))
        }

        switch managedBaseURLVerdict(managedSettings: settings) {
        case .proceed: break
        case .refuse(let host): return .failure(.managedBaseURLRefused(host: host))
        case .refuseUnusable(let reason): return .failure(.managedBaseURLUnusable(reason: reason))
        }
        let providers = managedProviderSwitchesOn(managedSettings: settings)
        if !providers.isEmpty { return .failure(.managedProviderRefused(keys: providers)) }

        let env = settings["env"] as? [String: Any] ?? [:]
        // The policy can name another address on this machine, and then that one is used.
        let host = bareHost(ofURL: env["ANTHROPIC_BASE_URL"] as? String ?? baseURL)
        // Measured: Claude Code goes by `no_proxy` where both are set, and this launch sets both.
        // A `--settings` of the user's replaces what this launch sets. `forwardedSettingsVerdict`
        // judges that one, and says what to add to it.
        let inForce = env["no_proxy"] ?? loopbackBypass(baseURL: baseURL, inherited: inherited)["no_proxy"] as Any
        let isJudgedLater = hasForwardedSettings && env["no_proxy"] == nil
        if !isJudgedLater, !bypassCovers(inForce, host: host) { return .failure(.managedProxyRefused(host: host)) }

        let conflicts = managedConflicts(
            managedSettings: settings, autoModeOptIn: autoModeOptIn, crossSession: crossSession,
            baseURL: baseURL, inherited: inherited)
        return .success(conflicts.isEmpty ? nil : managedConflictNotice(keys: conflicts))
    }

    static var managedDirectory: URL {
        #if DEBUG
            // For launcher.test.sh: the real folder belongs to root. Not in a release build.
            if let folder = ProcessInfo.processInfo.environment["OMLX_CLAUDE_TEST_MANAGED_DIR"] {
                return URL(fileURLWithPath: folder)
            }
        #endif
        #if os(macOS)
            return URL(fileURLWithPath: "/Library/Application Support/ClaudeCode")
        #else
            return URL(fileURLWithPath: "/etc/claude-code")
        #endif
    }

    /// `managed-settings.json`, then the drop-in files in the order Claude Code merges them.
    /// The main file is listed whether or not it exists; the loaders skip what is absent.
    static func managedScopePaths(directory: URL = managedDirectory) -> [URL] {
        let dropIn = directory.appendingPathComponent("managed-settings.d")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dropIn.path)) ?? []
        let files = names
            .filter { !$0.hasPrefix(".") && $0.hasSuffix(".json") }
            .sorted()
            .map { dropIn.appendingPathComponent($0) }
        return [directory.appendingPathComponent("managed-settings.json")] + files
    }

    static func managedPreferencePaths(user: String = NSUserName()) -> [URL] {
        let root = URL(fileURLWithPath: "/Library/Managed Preferences")
        return [
            root.appendingPathComponent("com.anthropic.claudecode.plist"),
            root.appendingPathComponent(user).appendingPathComponent("com.anthropic.claudecode.plist"),
        ]
    }

    /// The managed settings as Claude Code would apply them, kept apart from every other scope.
    ///
    /// A missing file is not an error: these paths are root-owned and absent on an unmanaged
    /// Mac, the common case. A present file this cannot read is not silently skipped either —
    /// `unparseableSettingsFiles` and `unreadableManagedPreferences` report those, and the
    /// launcher refuses before anything here is judged.
    static func loadManagedSettings(
        paths: [URL] = managedScopePaths(), preferencePaths: [URL] = managedPreferencePaths()
    ) -> [String: Any] {
        let files = paths.reduce(into: [String: Any]()) { merged, path in
            guard let data = try? Data(contentsOf: path),
                let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return }
            merged = mergeSettings(merged, parsed)
        }
        let mdm = preferencePaths.reduce(into: [String: Any]()) { merged, path in
            guard let parsed = readPreferences(path) else { return }
            merged = mergeSettings(merged, parsed)
        }

        // First-wins for everything but env: the MDM source is selected if it carries a
        // policy key. (Under `managedSourcesBehavior: "merge"` both apply, except for
        // policyHelper, the one key outside `env` that the gate refuses. The others only
        // produce notices.)
        let controlKeys: Set<String> = ["managedSourcesBehavior", "wslInheritsWindowsSettings"]
        var effective = mdm.keys.contains { !controlKeys.contains($0) } ? mdm : files

        // env, per variable, the higher-ranked source winning.
        let fileEnv = files["env"] as? [String: Any] ?? [:]
        let mdmEnv = mdm["env"] as? [String: Any] ?? [:]
        let env = fileEnv.merging(mdmEnv) { _, higher in higher }
        if !env.isEmpty { effective["env"] = env }
        return effective
    }

    /// Profiles that exist and cannot be read as a dictionary. Claude Code reads the domain
    /// through the system; this command reading it differently is a policy it cannot vouch for.
    static func unreadableManagedPreferences(paths: [URL] = managedPreferencePaths()) -> [String] {
        paths.compactMap { path in
            guard FileManager.default.fileExists(atPath: path.path) else { return nil }
            return readPreferences(path).map(hasReadableEnv) == true ? nil : path.path
        }
    }

    private static func readPreferences(_ path: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: path) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    /// The file merge: nested dictionaries merge key by key, anything else is replaced by the
    /// later value. The docs union lists; no key this command judges is a list, so replacing
    /// them here changes nothing it decides.
    static func mergeSettings(_ base: [String: Any], _ later: [String: Any]) -> [String: Any] {
        base.merging(later) { earlier, newer in
            if let a = earlier as? [String: Any], let b = newer as? [String: Any] {
                return mergeSettings(a, b)
            }
            return newer
        }
    }
}
