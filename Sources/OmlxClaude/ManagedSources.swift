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

    static var managedDirectory: URL {
        #if os(macOS)
            URL(fileURLWithPath: "/Library/Application Support/ClaudeCode")
        #else
            URL(fileURLWithPath: "/etc/claude-code")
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
        // policy key. (Under `managedSourcesBehavior: "merge"` both apply; the keys judged
        // here from outside `env` only produce notices, so the narrower reading is the one
        // that cannot hide a refusal.)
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
            return readPreferences(path) == nil ? path.path : nil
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
