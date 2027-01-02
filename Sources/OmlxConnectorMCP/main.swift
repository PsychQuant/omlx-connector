import Foundation
import MCP
import OmlxConnectorCore

let arguments = CommandLine.arguments

/// The options of this program. What follows `--call` belongs to the tool.
let options = arguments.prefix { $0 != "--call" }

if options.contains("--version") || options.contains("-v") {
    print(MCPIdentity.versionString)
    exit(0)
}

if options.contains("--help") || options.contains("-h") {
    print(MCPIdentity.helpMessage)
    exit(0)
}

/// Resolve configuration before anything else. A refused non-loopback host, a malformed
/// URL or an unusable API key is a startup error, not a per-call surprise — the operator should
/// learn about it when they configure the server, not when a tool call fails. One refusal comes
/// with the call on purpose: a key with an http address on another machine. A client shows a
/// server that ends only as a failed connection, and this setup used to start.
let baseURL: URL
let serverKey: ServerKey?
do {
    baseURL = try OmlxConfig.resolveBaseURL()
    serverKey = try OmlxConfig.serverKey(for: baseURL)
} catch {
    FileHandle.standardError.write(
        Data("\(MCPIdentity.name): \(describeForDisplay(error))\n".utf8))
    exit(2)
}

let client = OmlxClient(
    baseURL: baseURL, timeout: OmlxConfig.resolveTimeout(), authToken: serverKey?.value,
    keySource: serverKey?.source ?? .variable)

if options.contains("--ping") {
    do {
        let models = try await client.listModels()
        let loaded = models.filter(\.loaded).map(\.id)
        print("\(MCPIdentity.name) \(AppVersion.current)")
        print("server:  \(OmlxConfig.displayAddress(baseURL)) — reachable")
        print("models:  \(models.count) available")
        // Server-authored ids go through the terminal sanitizer; this line is the one place
        // that can tell a structural newline from one inside an id (hand-checked call site).
        let shown = loaded.map(sanitizedForTerminal).joined(separator: ", ")
        print("loaded:  \(loaded.isEmpty ? "none (first call will pay a cold start)" : shown)")
        if let configured = OmlxConfig.defaultModel() {
            print("default: \(configured) (from OMLX_MODEL)")
        }
        exit(0)
    } catch {
        FileHandle.standardError.write(
            Data("\(MCPIdentity.name): \(describeForDisplay(error))\n".utf8))
        exit(1)
    }
}

// One tool call without a client, for a check by hand (#19). It goes through the same code as a
// call over MCP, and prints the same JSON.
if let flag = arguments.firstIndex(of: "--call") {
    func stop(_ message: String, _ status: Int32) -> Never {
        FileHandle.standardError.write(Data("\(MCPIdentity.name): \(message)\n".utf8))
        exit(status)
    }
    let rest = arguments[(flag + 1)...]
    guard let tool = rest.first, rest.count <= 2 else {
        stop("--call takes the name of a tool and, if it has any, its arguments as one JSON object, or - to read them from the input", 2)
    }
    let json = rest.count < 2 ? Data("{}".utf8)
        : rest.last == "-" ? FileHandle.standardInput.readDataToEndOfFile() : Data((rest.last ?? "").utf8)
    guard let values = try? JSONDecoder().decode([String: Value].self, from: json) else {
        stop("the arguments of --call are not a JSON object", 2)
    }
    do {
        print(try await OmlxConnectorServer(client: client).executeToolCall(name: tool, arguments: values))
        exit(0)
    } catch { stop(describeForDisplay(error), 1) }
}

// Banner goes to stderr so it cannot corrupt the stdio JSON-RPC stream.
if ProcessInfo.processInfo.environment["OMLX_CONNECTOR_NO_BANNER"] == nil {
    FileHandle.standardError.write(
        Data("\(MCPIdentity.name) \(AppVersion.current) → \(OmlxConfig.displayAddress(baseURL))\n".utf8))
}

let server = await OmlxConnectorServer(client: client)
do {
    try await server.run()
} catch {
    // Input that cannot be read ends the server, for example one line over 16 MiB. An error that
    // leaves this file would be a crash with a report.
    FileHandle.standardError.write(
        Data("\(MCPIdentity.name): stopped reading input: \(describeForDisplay(error))\n".utf8))
    exit(1)
}
