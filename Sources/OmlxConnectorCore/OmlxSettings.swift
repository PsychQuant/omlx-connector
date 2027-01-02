import Foundation

/// oMLX's own record of where it serves: `server.host` / `server.port` in its settings.json.
///
/// `omlx launch` reads this file when neither a flag nor `OMLX_HOST` / `OMLX_PORT` names the
/// address (oMLX 0.7.0, `settings.py` GlobalSettings.load). A launcher that skipped it checked
/// 127.0.0.1:8000 while oMLX connected wherever the file said (round 7, A4).
///
/// The file is read by Python's `json`, which accepts what JSONSerialization rejects (NaN,
/// `1e400`, lone surrogate escapes) and keeps the last of two equal keys where JSONSerialization
/// keeps the first. A file this command cannot read the way Python does is reported as
/// `uncheckable`, never treated as empty — the lesson of the 2026-10-15 security review.
///
/// Both programs read the file here: `omlx-claude` for the address, and the MCP server for the
/// API key too, which it may use only for that address (#76).
public enum OmlxSettings {

    public static let defaultHost = "127.0.0.1"
    public static let defaultPort = 8000

    public enum Server: Equatable, Sendable {
        /// No file, or one neither parser gets anything from: oMLX uses its defaults.
        case absent
        /// What the file sets; nil where it sets nothing.
        /// `tls` is whether oMLX's HTTPS listener is on, which decides the address too: see
        /// `resolveChecked`.
        case values(host: String?, port: Int?, tls: Bool = false)
        case uncheckable(path: String, reason: String)
    }

    /// Where oMLX looks: `OMLX_BASE_PATH`, then the macOS app's bootstrap file, then `~/.omlx`
    /// (`settings.py` resolve_default_base_path). Nil for `~name`, the folder of another user,
    /// which Python looks up and this does not.
    public static func path(environment: [String: String], home: URL, bootstrap: String?) -> URL? {
        func expand(_ raw: String) -> URL? {
            if raw == "~" { return home }
            if raw.hasPrefix("~/") { return home.appendingPathComponent(String(raw.dropFirst(2))) }
            if raw.hasPrefix("~") { return nil }
            return URL(fileURLWithPath: raw)
        }
        // Python tests the variable for truthiness and does not strip it; the bootstrap file
        // is stripped.
        if let raw = environment["OMLX_BASE_PATH"], !raw.isEmpty {
            return expand(raw)?.appendingPathComponent("settings.json")
        }
        if let raw = bootstrap?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return expand(raw)?.appendingPathComponent("settings.json")
        }
        return home.appendingPathComponent(".omlx/settings.json")
    }

    public enum Contents: Equatable, Sendable {
        case absent
        case text(String, path: String)
        case uncheckable(path: String, reason: String)
    }

    public static func contents(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Contents {
        // Python's Path.home() prefers $HOME.
        let homePath = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        let home = URL(fileURLWithPath: homePath)
        let bootstrapFile = home.appendingPathComponent("Library/Application Support/oMLX/base-path")
        let bootstrap = isSmallFile(bootstrapFile) == true
            ? try? String(contentsOf: bootstrapFile, encoding: .utf8) : nil
        guard let path = path(environment: environment, home: home, bootstrap: bootstrap) else {
            return .uncheckable(path: "settings.json", reason: "oMLX's folder is given as ~name; write the full path")
        }

        // oMLX logs an OSError and carries on with its defaults; so does this.
        guard let isSmall = isSmallFile(path) else { return .absent }
        guard isSmall else {
            return .uncheckable(path: path.path, reason: "it is a pipe, or it is larger than 16 MB")
        }
        guard let data = try? Data(contentsOf: path) else { return .absent }
        guard String(data: data, encoding: .utf8) != nil else {
            return .uncheckable(path: path.path, reason: "it is not UTF-8")
        }
        // UTF-16 without a mark passes as UTF-8. JSONSerialization recognizes it, Python does not.
        guard !data.contains(0) else {
            return .uncheckable(path: path.path, reason: "it has a null character, which Python refuses")
        }
        // Not that string: it has lost the byte order mark.
        return .text(String(decoding: data, as: UTF8.self), path: path.path)
    }

    /// Whether reading it ends soon: a pipe can wait for a writer. Nil when there is nothing
    /// that can be read as a file.
    private static func isSmallFile(_ url: URL) -> Bool? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
            let type = attributes[.type] as? FileAttributeType
        else { return nil }
        switch type {
        case .typeRegular: return (attributes[.size] as? Int ?? .max) <= 16 << 20
        // A link here leads nowhere. oMLX gets nothing from any of these and uses its defaults.
        case .typeDirectory, .typeSymbolicLink, .typeCharacterSpecial, .typeBlockSpecial, .typeSocket: return nil
        default: return false
        }
    }

    public static func server(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Server {
        switch contents(environment: environment) {
        case .absent: return .absent
        case .uncheckable(let path, let reason): return .uncheckable(path: path, reason: reason)
        case .text(let text, let path): return server(in: text, path: path)
        }
    }

    /// The main API key, or nil when the file has none that is sure: of two, Python takes the
    /// other one. Check the address with `server(in:path:)` first.
    public static func apiKey(in text: String) -> String? {
        guard JSONText.duplicateKeys(in: text).allSatisfy({ !["auth", "api_key"].contains($0) }),
            let root = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        else { return nil }
        return (root["auth"] as? [String: Any])?["api_key"] as? String
    }

    /// The host that oMLX itself connects to (`cli.py`): the first entry of a comma list, and
    /// 127.0.0.1 for a wildcard bind.
    public static func connectHost(_ host: String) -> String {
        let first = host.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        return ["", "0.0.0.0", "::"].contains(first) ? defaultHost : first
    }

    /// `ServerSettings.from_dict`, for the two keys that decide the address.
    public static func server(in text: String, path: String) -> Server {
        func uncheckable(_ reason: String) -> Server { .uncheckable(path: path, reason: reason) }

        // Python's json rejects a blank file too, and oMLX then falls back to its defaults.
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .absent }
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else {
            return uncheckable("it could not be parsed here, though Python's json may accept it")
        }
        // The other way round: these parse here and not in Python, where oMLX then uses its defaults.
        if text.hasPrefix("\u{FEFF}") || JSONText.hasTrailingComma(text) {
            return uncheckable("it has a byte order mark or a comma before a closing bracket, which Python refuses")
        }
        let addressKeys: Set<String> = ["server", "host", "bind_address", "port", "tls", "enabled"]
        let repeated = JSONText.duplicateKeys(in: text).filter(addressKeys.contains)
        if !repeated.isEmpty {
            return uncheckable("""
                it repeats \(repeated.joined(separator: ", ")), and Python keeps the last value \
                while this command keeps the first
                """)
        }
        guard let root = object as? [String: Any] else { return uncheckable("its top level is not an object") }

        // `data.get("enabled", False)`, then `if tls_enabled`: any value Python calls true.
        var tls = false
        if let rawTLS = root["tls"] {
            guard let settings = rawTLS as? [String: Any] else { return uncheckable("its tls entry is not an object") }
            tls = settings["enabled"].map(isTrueInPython) ?? false
        }
        guard let rawServer = root["server"] else { return .values(host: nil, port: nil, tls: tls) }
        guard let server = rawServer as? [String: Any] else { return uncheckable("its server entry is not an object") }

        // `data.get("host", data.get("bind_address", ...))`: a present host wins even when null.
        var host: String?
        if let rawHost = server["host"] ?? server["bind_address"] {
            if let text = rawHost as? String {
                host = text
            } else if let list = rawHost as? [String] {
                host = list.joined(separator: ", ")
            } else {
                return uncheckable("its server host is neither a string nor a list of strings")
            }
        }

        // Python formats the port into the URL as it finds it, so an integer and a string of
        // digits both work there; a bool, a float or null would not.
        var port: Int?
        if let rawPort = server["port"] {
            if let number = rawPort as? NSNumber,
                ["q", "l", "i", "s", "Q", "L", "I", "S"].contains(String(cString: number.objCType))
            {
                port = number.intValue
            } else if let text = rawPort as? String, !text.isEmpty,
                text.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }), let parsed = Int(text)
            {
                port = parsed
            } else {
                return uncheckable("its server port is not a whole number")
            }
        }
        return .values(host: host, port: port, tls: tls)
    }

    private static func isTrueInPython(_ value: Any) -> Bool {
        switch value {
        case let text as String: return !text.isEmpty
        case let number as NSNumber: return number.doubleValue != 0
        case let list as [Any]: return !list.isEmpty
        case let object as [String: Any]: return !object.isEmpty
        default: return false  // null
        }
    }
}
