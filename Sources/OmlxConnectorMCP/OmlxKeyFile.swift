import Foundation

/// The key that oMLX on this machine keeps in its own settings. Reading it there means that
/// nobody has to copy it into the settings of every program that starts this server.
extension OmlxConfig {
    static let defaultPort = 8000

    /// The key for `baseURL`: from `OMLX_TOKEN`, or else from the settings of oMLX.
    static func authToken(
        for baseURL: URL, environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) throws -> String? {
        if let key = try resolveAuthToken(environment: environment) { return key }
        guard isLoopback(baseURL.host ?? "") else { return nil }
        guard let file = settingsFile(environment: environment, home: home),
            let data = try? Data(contentsOf: file),
            let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        // Another port on this machine can be the near end of an SSH forward to an oMLX on
        // another Mac. That one has another key, and this one must not go there.
        let server = settings["server"] as? [String: Any]
        let port = server?["port"].map { ($0 as? Int) ?? Int("\($0)") } ?? defaultPort
        guard let port, port == baseURL.port ?? (baseURL.scheme?.lowercased() == "https" ? 443 : 80) else { return nil }
        // A key that cannot be sent is left out: oMLX then answers that it needs one.
        let key = (settings["auth"] as? [String: Any])?["api_key"] as? String
        return try? resolveAuthToken(environment: ["OMLX_TOKEN": key ?? ""])
    }

    /// Where oMLX looks for its settings: `OMLX_BASE_PATH`, then the folder that the Mac app
    /// wrote down, then `~/.omlx`. `nil` for `~name`, the folder of another user.
    private static func settingsFile(environment: [String: String], home: URL) -> URL? {
        let written = try? String(
            contentsOf: home.appendingPathComponent("Library/Application Support/oMLX/base-path"), encoding: .utf8)
        let named = [environment["OMLX_BASE_PATH"], written?.trimmingCharacters(in: .whitespacesAndNewlines)]
        let folder = named.compactMap { $0 }.first { !$0.isEmpty } ?? "~/.omlx"
        if folder == "~" { return home.appendingPathComponent("settings.json") }
        if folder.hasPrefix("~/") {
            return home.appendingPathComponent(String(folder.dropFirst(2))).appendingPathComponent("settings.json")
        }
        return folder.hasPrefix("~") ? nil : URL(fileURLWithPath: folder).appendingPathComponent("settings.json")
    }
}
