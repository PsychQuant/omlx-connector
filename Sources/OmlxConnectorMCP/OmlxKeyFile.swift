import Foundation
import OmlxConnectorCore

/// The API key and where it was found, because the advice after a refusal depends on it.
struct ServerKey: Equatable {
    enum Source { case variable, omlxSettings }
    let value: String
    let source: Source
}

/// The key that oMLX on this machine keeps in its own settings. Reading it there means that
/// nobody has to copy it into the settings of every program that starts this server (#76).
extension OmlxConfig {

    /// The key for `baseURL`: from `OMLX_TOKEN`, or else from the settings of oMLX.
    ///
    /// Nobody chose the address for the second one, so it is for the one address that oMLX
    /// itself connects to with those settings. Another port can be the near end of an SSH
    /// forward to an oMLX on another Mac, and another spelling of this machine, `localhost`
    /// or `[::1]`, can be another program on the same port.
    static func serverKey(
        for baseURL: URL, environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> ServerKey? {
        if let value = try resolveAuthToken(environment: environment) {
            return ServerKey(value: value, source: .variable)
        }
        guard baseURL.scheme?.lowercased() == "http", let host = LoopbackPolicy.writtenHost(of: baseURL),
            isLoopback(host),
            case .text(let text, let path) = OmlxSettings.contents(environment: environment),
            case .values(let servedHost, let servedPort, let tls) = OmlxSettings.server(in: text, path: path)
        else { return nil }

        // With its https turned on, oMLX offers http on 127.0.0.1 only.
        let served = tls ? OmlxSettings.defaultHost : OmlxSettings.connectHost(servedHost ?? OmlxSettings.defaultHost)
        let own = bare(served) == "localhost" ? OmlxSettings.defaultHost : bare(served)
        guard bare(host) == own,
            baseURL.port ?? 80 == servedPort ?? OmlxSettings.defaultPort
        else { return nil }

        // A key that cannot be sent is left out: oMLX then answers that it needs one.
        let key = try? resolveAuthToken(environment: ["OMLX_TOKEN": OmlxSettings.apiKey(in: text) ?? ""])
        return key.map { ServerKey(value: $0, source: .omlxSettings) }
    }

    private static func bare(_ host: String) -> String {
        host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
    }
}
